//! Gedeelde PackedArrays: Rust schrijft in dezelfde array als GDScript (geen kopie).
//!
//! Een PackedArray in een Variant is in Godot 4 een gedeeld object (PackedArrayRef): `var b := a` in GDScript wijst naar
//! dezelfde array. Rust krijgt zo'n Variant (via `bind`) en haalt met `variant_get_ptr_internal_getter` één keer het
//! adres van de Vector binnen dat gedeelde object (dat adres blijft gelijk zolang de Variant leeft). `operator_index`
//! daarop geeft een schrijfbare pointer naar de data; is de buffer gedeeld met een C++-kopie, dan maakt Godot eerst zelf
//! een eigen kopie (copy-on-write), net als bij `a[i] = x` in GDScript. Schrijven hier is dus precies hetzelfde als
//! schrijven in GDScript.
//! De data-pointer geldt tot een resize of een copy-on-write in GDScript. Daarom (versie 3, 19-10):
//! - `refresh()` haalt lengte en pointer opnieuw: 2 aanroepen aan Godot (eerder ~8: een Variant-kopie voor de lengte,
//!   de getter opzoeken, index);
//! - `valid()` kijkt met één aanroep of de buffer nog dezelfde is. Dat is de schrijfbare index (net als `refresh`): is
//!   de buffer intussen gedeeld (een `duplicate()` in GDScript, een C++-kopie), dan maakt Godot eerst een eigen kopie
//!   en verschilt de pointer. Zo schrijft de kern nooit in een gedeelde buffer (dan zou de kopie meeveranderen, en na
//!   de eerste schrijfactie van GDScript zouden de schrijfacties van de kern verloren gaan) [M: proef 19-10].

use godot::prelude::*;
use godot::sys;
use godot::sys::GodotFfi;
use std::ffi::c_void;
use std::sync::atomic::{AtomicUsize, Ordering};

#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct V3 {
    pub x: f32,
    pub y: f32,
    pub z: f32,
}

/// De hash van `size()` van alle PackedArrays in extension_api.json (4.7).
const SIZE_HASH: i64 = 3173160232;

type SizeFn =
    unsafe extern "C" fn(sys::GDExtensionTypePtr, *const sys::GDExtensionConstTypePtr, sys::GDExtensionTypePtr, i32);
type GetterFn = unsafe extern "C" fn(sys::GDExtensionVariantPtr) -> *mut c_void;

/// De getter en `size()` van een PackedArray-type, één keer opgezocht (atomics: geen slot, geen extra imports).
pub struct Fns {
    getter: AtomicUsize,
    size: AtomicUsize,
}

impl Fns {
    pub const fn new() -> Self {
        Self { getter: AtomicUsize::new(0), size: AtomicUsize::new(0) }
    }

    fn load(&self, vt: VariantType) -> (Option<GetterFn>, Option<SizeFn>) {
        let mut g = self.getter.load(Ordering::Relaxed);
        let mut s = self.size.load(Ordering::Relaxed);
        if g == 0 || s == 0 {
            unsafe {
                g = sys::interface_fn!(variant_get_ptr_internal_getter)(vt.sys()).map_or(0, |f| f as usize);
                let name = StringName::from("size");
                s = sys::interface_fn!(variant_get_ptr_builtin_method)(vt.sys(), name.string_sys(), SIZE_HASH)
                    .map_or(0, |f| f as usize);
            }
            self.getter.store(g, Ordering::Relaxed);
            self.size.store(s, Ordering::Relaxed);
        }
        unsafe {
            (
                if g == 0 { None } else { Some(std::mem::transmute::<usize, GetterFn>(g)) },
                if s == 0 { None } else { Some(std::mem::transmute::<usize, SizeFn>(s)) },
            )
        }
    }
}

pub trait Elem: Copy + Default {
    const VT: VariantType;
    fn fns() -> &'static Fns;
    /// Schrijfbare pointer naar element 0 (copy-on-write als de buffer gedeeld is), null bij een lege array.
    unsafe fn index0(vec: sys::GDExtensionTypePtr) -> *mut Self;
}

macro_rules! elem {
    ($t:ty, $vt:ident, $idx:ident) => {
        impl Elem for $t {
            const VT: VariantType = VariantType::$vt;
            fn fns() -> &'static Fns {
                static F: Fns = Fns::new();
                &F
            }
            unsafe fn index0(vec: sys::GDExtensionTypePtr) -> *mut Self {
                unsafe { sys::interface_fn!($idx)(vec, 0) as *mut Self }
            }
        }
    };
}

elem!(u8, PACKED_BYTE_ARRAY, packed_byte_array_operator_index);
elem!(i32, PACKED_INT32_ARRAY, packed_int32_array_operator_index);
elem!(i64, PACKED_INT64_ARRAY, packed_int64_array_operator_index);
elem!(f32, PACKED_FLOAT32_ARRAY, packed_float32_array_operator_index);
elem!(f64, PACKED_FLOAT64_ARRAY, packed_float64_array_operator_index);
elem!(V3, PACKED_VECTOR3_ARRAY, packed_vector3_array_operator_index);

pub struct Shared<T: Elem> {
    var: Variant,
    vec: sys::GDExtensionTypePtr,
    size_fn: Option<SizeFn>,
    ptr: *mut T,
    len: usize,
}

impl<T: Elem> Default for Shared<T> {
    fn default() -> Self {
        Self { var: Variant::nil(), vec: std::ptr::null_mut(), size_fn: None, ptr: std::ptr::null_mut(), len: 0 }
    }
}

impl<T: Elem> Shared<T> {
    pub fn new(var: Variant) -> Self {
        let mut s = Self { var, ..Default::default() };
        if s.var.get_type() == T::VT {
            let (getter, size) = T::fns().load(T::VT);
            if let (Some(g), Some(_)) = (getter, size) {
                s.vec = unsafe { g(s.var.sys() as sys::GDExtensionVariantPtr) } as sys::GDExtensionTypePtr;
                s.size_fn = size;
            }
        }
        s.refresh();
        s
    }

    /// Opnieuw de lengte en de data-pointer ophalen (na een resize of een copy-on-write in GDScript).
    pub fn refresh(&mut self) {
        self.ptr = std::ptr::null_mut();
        self.len = 0;
        let Some(f) = self.size_fn else { return };
        if self.vec.is_null() {
            return;
        }
        let mut n: i64 = 0;
        unsafe { f(self.vec, std::ptr::null(), &mut n as *mut i64 as sys::GDExtensionTypePtr, 0) };
        if n <= 0 {
            return;
        }
        let p = unsafe { T::index0(self.vec) };
        if !p.is_null() {
            self.ptr = p;
            self.len = n as usize;
        }
    }

    /// Wijst de pointer nog naar de buffer van de array? Eén aanroep: de schrijfbare index, dus een gedeelde buffer
    /// wordt eerst losgemaakt (copy-on-write, zie boven) en geeft dan een andere pointer. Een lege array telt als niet
    /// geldig (hij kan intussen gegroeid zijn); een array met een ander type (ok() false) als geldig.
    pub fn valid(&self) -> bool {
        if self.vec.is_null() {
            return true;
        }
        if self.len == 0 {
            return false;
        }
        unsafe { T::index0(self.vec) == self.ptr }
    }

    /// refresh() alleen als valid() niet klopt. Geeft true als er ververst is.
    pub fn revalidate(&mut self) -> bool {
        if self.valid() {
            return false;
        }
        self.refresh();
        true
    }

    #[inline(always)]
    pub fn len(&self) -> usize {
        self.len
    }

    #[inline(always)]
    pub fn get(&self, i: usize) -> T {
        debug_assert!(i < self.len);
        unsafe { *self.ptr.add(i) }
    }

    #[inline(always)]
    pub fn set(&mut self, i: usize, v: T) {
        debug_assert!(i < self.len);
        unsafe { *self.ptr.add(i) = v }
    }

    pub fn slice(&self) -> &[T] {
        if self.len == 0 {
            &[]
        } else {
            unsafe { std::slice::from_raw_parts(self.ptr, self.len) }
        }
    }

    pub fn slice_mut(&mut self) -> &mut [T] {
        if self.len == 0 {
            &mut []
        } else {
            unsafe { std::slice::from_raw_parts_mut(self.ptr, self.len) }
        }
    }
}

#[allow(dead_code)]
fn _assert_layout() {
    let _: [u8; 12] = unsafe { std::mem::transmute(V3::default()) };
    let _ = std::mem::size_of::<*mut c_void>();
}
