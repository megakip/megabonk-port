//! MbEnemyRender: stap 1-3 van enemy_render.gd `update_render` (tellen per bak, beginposities, de buffer schrijven)
//! in Rust, met dezelfde afronding. Stap 4 (per bak multimesh_set_buffer) en `_cache_slot` (eigenschappen van de
//! soort) blijven in GDScript.
//!
//! cos en sin komen van Godot zelf (godot::global): de libm van Rust geeft op Windows in ~20 % van de gevallen 1 ulp
//! verschil met die van de Godot-build [M] (18-10-2026: 100.818 van 500.000 waarden, getest met een tijdelijke
//! testfunctie). Zo heeft de bibliotheek ook geen cos/sin uit libm nodig.

use crate::ground::gd_int;
use crate::shared::{Shared, V3};
use godot::prelude::*;

const STRIDE: usize = 20;
const MAX_FRAMES: i64 = 32;

#[derive(GodotClass)]
#[class(init, base = RefCounted)]
pub struct MbEnemyRender {
    ready: bool,
    alive: Shared<i32>,
    life: Shared<u8>,
    tidx: Shared<i32>,
    pos: Shared<V3>,
    ppos: Shared<V3>,
    yaw: Shared<f32>,
    scl: Shared<f32>,
    sink: Shared<f32>,
    anim0: Shared<f64>,
    flash: Shared<f64>,
    dissolve: Shared<f32>,
    dmask: Shared<i32>,
    flags: Shared<i32>,
    height: Shared<f32>,
    c_ti: Shared<i32>,
    c_scl: Shared<f32>,
    c_nf: Shared<i32>,
    c_fps: Shared<f64>,
    c_bx: Shared<V3>,
    c_by: Shared<V3>,
    c_bz: Shared<V3>,
    c_lx: Shared<f64>,
    c_lz: Shared<f64>,
    c_ly: Shared<f64>,
    count: Shared<i32>,
    offset: Shared<i32>,
    fill: Shared<i32>,
    scratch: Shared<f32>,
    used: Vec<i32>,
    ebucket: Vec<i32>,
    eslot: Vec<i32>,
    icon_e: Vec<f32>,
    icon_b: Vec<f32>,
    ie: usize,
    ib: usize,
}

#[inline(always)]
fn lerp32(a: f32, b: f32, w: f32) -> f32 {
    a + (b - a) * w
}

fn write_icon(buf: &mut [f32], idx: usize, x: f64, y: f64, z: f64) {
    let w = idx * 12;
    buf[w] = 1.0;
    buf[w + 1] = 0.0;
    buf[w + 2] = 0.0;
    buf[w + 3] = x as f32;
    buf[w + 4] = 0.0;
    buf[w + 5] = 1.0;
    buf[w + 6] = 0.0;
    buf[w + 7] = y as f32;
    buf[w + 8] = 0.0;
    buf[w + 9] = 0.0;
    buf[w + 10] = 1.0;
    buf[w + 11] = z as f32;
}

impl MbEnemyRender {
    /// Tussen bind en fill doet GDScript alleen _cache_slot (elementen schrijven, geen resize): alleen een array
    /// waarvan de buffer verplaatst is (copy-on-write) opnieuw, alive altijd. Zelfde uitkomst als refresh [A].
    fn revalidate(&mut self) {
        self.life.revalidate();
        self.tidx.revalidate();
        self.pos.revalidate();
        self.ppos.revalidate();
        self.yaw.revalidate();
        self.scl.revalidate();
        self.sink.revalidate();
        self.anim0.revalidate();
        self.flash.revalidate();
        self.dissolve.revalidate();
        self.dmask.revalidate();
        self.flags.revalidate();
        self.height.revalidate();
        self.c_ti.revalidate();
        self.c_scl.revalidate();
        self.c_nf.revalidate();
        self.c_fps.revalidate();
        self.c_bx.revalidate();
        self.c_by.revalidate();
        self.c_bz.revalidate();
        self.c_lx.revalidate();
        self.c_lz.revalidate();
        self.c_ly.revalidate();
        self.count.revalidate();
        self.offset.revalidate();
        self.fill.revalidate();
        self.scratch.revalidate();
        self.alive.refresh();
        self.check_ready();
    }

    fn check_ready(&mut self) {
        let n = self.pos.len();
        let per_slot = [
            self.life.len(),
            self.tidx.len(),
            self.ppos.len(),
            self.yaw.len(),
            self.scl.len(),
            self.sink.len(),
            self.anim0.len(),
            self.flash.len(),
            self.dissolve.len(),
            self.dmask.len(),
            self.flags.len(),
            self.height.len(),
            self.c_ti.len(),
            self.c_scl.len(),
            self.c_nf.len(),
            self.c_fps.len(),
            self.c_bx.len(),
            self.c_by.len(),
            self.c_bz.len(),
            self.c_lx.len(),
            self.c_lz.len(),
            self.c_ly.len(),
        ];
        let nb = self.count.len();
        self.ready = n > 0
            && per_slot.iter().all(|&l| l >= n)
            && self.alive.len() <= n
            && self.scratch.len() >= n * STRIDE
            && self.offset.len() >= nb
            && self.fill.len() >= nb
            && self.alive.slice().iter().all(|&s| s >= 0 && (s as usize) < n);
        if self.ready {
            // de bak van elk slot moet in _count passen
            for &s in self.alive.slice() {
                let ti = self.tidx.get(s as usize) as i64;
                if ti < 0 || ((ti + 1) * MAX_FRAMES) as usize > nb {
                    self.ready = false;
                    break;
                }
            }
        }
    }
}

#[godot_api]
impl MbEnemyRender {
    /// Elk beeld: de arrays (volgorde zie enemy_render.gd `_rs_arrays`). false = maten kloppen niet (dan GDScript).
    #[func]
    fn bind(&mut self, a: VarArray) -> bool {
        if a.len() != 28 {
            self.ready = false;
            return false;
        }
        let g = |k: usize| a.at(k);
        self.alive = Shared::new(g(0));
        self.life = Shared::new(g(1));
        self.tidx = Shared::new(g(2));
        self.pos = Shared::new(g(3));
        self.ppos = Shared::new(g(4));
        self.yaw = Shared::new(g(5));
        self.scl = Shared::new(g(6));
        self.sink = Shared::new(g(7));
        self.anim0 = Shared::new(g(8));
        self.flash = Shared::new(g(9));
        self.dissolve = Shared::new(g(10));
        self.dmask = Shared::new(g(11));
        self.flags = Shared::new(g(12));
        self.height = Shared::new(g(13));
        self.c_ti = Shared::new(g(14));
        self.c_scl = Shared::new(g(15));
        self.c_nf = Shared::new(g(16));
        self.c_fps = Shared::new(g(17));
        self.c_bx = Shared::new(g(18));
        self.c_by = Shared::new(g(19));
        self.c_bz = Shared::new(g(20));
        self.c_lx = Shared::new(g(21));
        self.c_lz = Shared::new(g(22));
        self.c_ly = Shared::new(g(23));
        self.count = Shared::new(g(24));
        self.offset = Shared::new(g(25));
        self.fill = Shared::new(g(26));
        self.scratch = Shared::new(g(27));
        self.check_ready(); // Shared::new haalt lengte en pointer al op
        let n = self.pos.len();
        if self.ebucket.len() < n {
            self.ebucket.resize(n, 0);
            self.eslot.resize(n, 0);
        }
        self.ready
    }

    /// Slots waarvan de vaste delen (_c_*) niet meer bij soort of schaal passen: GDScript doet _cache_slot.
    #[func]
    fn stale(&mut self) -> PackedInt32Array {
        self.revalidate();
        let mut out: Vec<i32> = Vec::new();
        if !self.ready {
            return PackedInt32Array::new();
        }
        for k in 0..self.alive.len() {
            let i = self.alive.get(k) as usize;
            if self.life.get(i) == 0 {
                continue;
            }
            if self.c_ti.get(i) != self.tidx.get(i) || self.c_scl.get(i) != self.scl.get(i) {
                out.push(i as i32);
            }
        }
        PackedInt32Array::from(out.as_slice())
    }

    /// Stap 1-3 van update_render: _count, _offset, _fill en _scratch (gedeeld), daarna used(), icons(k).
    #[func]
    fn fill(&mut self, now: f64, aclock: f64, frac: f64) -> bool {
        self.revalidate();
        self.used.clear();
        self.ie = 0;
        self.ib = 0;
        if !self.ready {
            return false;
        }
        // 1. tellen per bak
        self.count.slice_mut().fill(0);
        let mut nvis = 0usize;
        let mut n_elite = 0usize;
        let mut n_boss = 0usize;
        for k in 0..self.alive.len() {
            let i = self.alive.get(k) as usize;
            let lf = self.life.get(i);
            if lf == 0 {
                continue;
            }
            let ti = self.tidx.get(i) as i64;
            let nf = self.c_nf.get(i) as i64;
            let fps = self.c_fps.get(i);
            let mut fr: i64 = 0;
            if nf > 1 && fps > 0.0 {
                let kk = gd_int(((aclock - self.anim0.get(i)) * fps).floor());
                if kk > 0 {
                    fr = (kk - 1) % nf;
                }
            }
            let b = (ti * MAX_FRAMES + if fr < MAX_FRAMES - 1 { fr } else { MAX_FRAMES - 1 }) as usize;
            if self.count.get(b) == 0 {
                self.used.push(b as i32);
            }
            self.count.set(b, self.count.get(b) + 1);
            self.ebucket[nvis] = b as i32;
            self.eslot[nvis] = i as i32;
            nvis += 1;
            let f = self.flags.get(i);
            if lf == 1 {
                if f & 0x36 != 0 {
                    n_boss += 1;
                } else if f & 1 != 0 {
                    n_elite += 1;
                }
            }
        }
        // 2. beginposities
        let mut off = 0i32;
        for k in 0..self.used.len() {
            let b = self.used[k] as usize;
            self.offset.set(b, off);
            self.fill.set(b, 0);
            off += self.count.get(b);
        }
        // 3. schrijven
        self.icon_e.clear();
        self.icon_e.resize(n_elite.max(1) * 12, 0.0);
        self.icon_b.clear();
        self.icon_b.resize(n_boss.max(1) * 12, 0.0);
        let w32 = frac as f32;
        for v in 0..nvis {
            let i = self.eslot[v] as usize;
            let b = self.ebucket[v] as usize;
            let w = (self.offset.get(b) + self.fill.get(b)) as usize * STRIDE;
            self.fill.set(b, self.fill.get(b) + 1);
            let a = self.ppos.get(i);
            let t = self.pos.get(i);
            let p = V3 { x: lerp32(a.x, t.x, w32), y: lerp32(a.y, t.y, w32), z: lerp32(a.z, t.z, w32) };
            let yaw = self.yaw.get(i) as f64;
            let c = godot::global::cos(yaw);
            let sn = godot::global::sin(yaw);
            let bx = self.c_bx.get(i);
            let by = self.c_by.get(i);
            let bz = self.c_bz.get(i);
            let lx = self.c_lx.get(i);
            let ly = self.c_ly.get(i) + self.sink.get(i) as f64;
            let lz = self.c_lz.get(i);
            let (px, py, pz) = (p.x as f64, p.y as f64, p.z as f64);
            let s = &mut self.scratch.slice_mut()[w..w + STRIDE];
            s[0] = (c * bx.x as f64 + sn * bx.z as f64) as f32;
            s[1] = (c * by.x as f64 + sn * by.z as f64) as f32;
            s[2] = (c * bz.x as f64 + sn * bz.z as f64) as f32;
            s[3] = (px + c * lx + sn * lz) as f32;
            s[4] = bx.y;
            s[5] = by.y;
            s[6] = bz.y;
            s[7] = (py + ly) as f32;
            s[8] = (-sn * bx.x as f64 + c * bx.z as f64) as f32;
            s[9] = (-sn * by.x as f64 + c * by.z as f64) as f32;
            s[10] = (-sn * bz.x as f64 + c * bz.z as f64) as f32;
            s[11] = (pz - sn * lx + c * lz) as f32;
            // kleur: debuff-albedo (Stun > Freeze > Echo)
            let dm = self.dmask.get(i);
            let mut cr = 1.0f64;
            let cg = 1.0f64;
            let mut cb = 1.0f64;
            let mut spec = 0.0f64;
            if dm & 8 != 0 {
                cb = 0.533;
                spec = 2.0;
            } else if dm & 2 != 0 {
                cr = 0.659;
                spec = 1.0;
            } else if dm & 16 != 0 {
                cr = 0.58;
                cb = 0.804;
                spec = 3.0;
            }
            s[12] = cr as f32;
            s[13] = cg as f32;
            s[14] = cb as f32;
            s[15] = 1.0;
            s[16] = if self.flash.get(i) > now { 1.0 } else { 0.0 };
            s[17] = self.dissolve.get(i);
            s[18] = spec as f32;
            s[19] = 0.0;
            if self.life.get(i) == 1 {
                let f = self.flags.get(i);
                if f & 0x37 != 0 {
                    let hy = py + self.height.get(i) as f64 * 0.5 + 0.5 + self.sink.get(i) as f64;
                    if f & 0x36 != 0 {
                        write_icon(&mut self.icon_b, self.ib, px, hy, pz);
                        self.ib += 1;
                    } else {
                        write_icon(&mut self.icon_e, self.ie, px, hy, pz);
                        self.ie += 1;
                    }
                }
            }
        }
        true
    }

    /// De bakken in de volgorde van stap 1 (_used).
    #[func]
    fn used(&self) -> PackedInt32Array {
        PackedInt32Array::from(self.used.as_slice())
    }

    /// Aantal pictogrammen (0 = elite, 1 = baas).
    #[func]
    fn icon_count(&self, k: i64) -> i64 {
        if k == 0 {
            self.ie as i64
        } else {
            self.ib as i64
        }
    }

    /// De pictogram-buffer (12 per stuk, lengte max(n, 1) x 12 zoals _icon_e / _icon_b).
    #[func]
    fn icons(&self, k: i64) -> PackedFloat32Array {
        PackedFloat32Array::from(if k == 0 { self.icon_e.as_slice() } else { self.icon_b.as_slice() })
    }
}
