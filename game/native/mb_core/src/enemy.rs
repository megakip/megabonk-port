//! MbEnemyCore: de natuurkunde-stap van EnemyManager (scripts/enemies/enemy_manager.gd) in Rust.
//!
//! Elke functie hier is een regel-voor-regel kopie van de GDScript-functie met dezelfde naam (_integrate,
//! _build_grid, _separate, _contact_player, _apply_vc_now, _solve_contacts, _hold_still, en sinds versie 3 het gewone
//! pad van _enemy_fixed_update met _find_next_position, _get_speed en _enemy_get_speed, _frame_animations,
//! query_sphere met _sphere_hits, en enemy_obstacles.resolve):
//! zelfde volgorde van de vijanden, de cellen en de paren, en dezelfde afronding. In GDScript is een `float` 64-bit;
//! een Vector3, een PackedFloat32Array en `Vector3 * float` zijn 32-bit (de float wordt eerst naar f32 afgerond). Hier
//! staat dus `f64` waar GDScript een float-variabele heeft en `as f32` op elke plek waar GDScript in een Vector3 of
//! Float32-array schrijft. Geen `mul_add`: Rust maakt nooit zelf een FMA, net als de GDScript-VM (elke bewerking apart).
//! Functies van Godot zelf waarin de C++-compiler een FMA mag maken (lerp_angle, Vector3.lerp; libgodot_android.so
//! heeft ~2100 fmadd/fmla), pow, en atan2 (op de pc een andere libm dan Rust) vraagt de kern aan Godot, zodat de
//! uitkomst op elk platform die van GDScript is; alleen atan2 op Android neemt de kern uit libm (de lader geeft Godot en
//! de kern dezelfde functie).
//!
//! Wat in GDScript blijft (tussen de stappen in, zie enemy_manager.gd `_rs_*`): climb_hit (enemy_obstacles.gd),
//! `_target_position`, de schade aan de speler (damage_player), die midden in de lus van _contact_player valt
//! (contact_begin/contact_next geven dan het slot terug en gaan daarna verder waar ze waren), en in _enemy_fixed_update
//! de uitzonderingen (fixed_begin/fixed_next geven het slot terug): een aanval-controller, teleporteren, despawn,
//! zwart gat, wegrennen, nieuwe debuffs, de BoomerSpider die ontploft en een vijand onder de kaart; in
//! _frame_animations (frame_begin/frame_next) _teleport_arrive, _spider_frame en _pending_release.
//!
//! Versie 4 (Switch-test 4): het raster van de obstakels (enemy_obstacles.gd, "Raster van de obstakels"; hier `OGrid`,
//! `og_near`): een vraag aan Jolt (resolve, climb_hit) voor een vijand ver van elk object slaat de kern over, want Jolt zou
//! niets vinden. Zelfde uitkomst; GDScript bouwt en onderhoudt het raster, de kern leest het alleen (obst_grid per stap).
//!
//! Versie 5 (Switch-test 6, src/proj.rs): de scan-cache van Combat.scan/scan_any, één stap van een recht projectiel
//! (ProjectileBase.step_movement tot aan de treffer) en de doelkeuze smart/closest van EnemyTargeting, op het raster van de
//! kern en dezelfde arrays (alleen lezen); query_sphere gebruikt sindsdien dezelfde lus (qs_fill).
//!
//! De gegevens blijven van GDScript: `bind` krijgt de arrays één keer (gedeeld, zie shared.rs). GDScript telt elke
//! maatwijziging (`_rs_gen`: alive bij spawn en release) en geeft die teller aan elke aanroep mee; alleen bij een andere
//! teller haalt de kern de lengte en pointer van alive opnieuw. Eén keer per tik (`prepare`) kijkt hij of geen enkele
//! buffer verplaatst of gedeeld is (copy-on-write, zie shared.rs `valid`).

use crate::ground::{gd_int, Ground};
use crate::shared::{Shared, V3};
use godot::builtin::inner::InnerVector3;
use godot::classes::{CollisionObject3D, PhysicsDirectSpaceState3D, PhysicsShapeQueryParameters3D};
use godot::prelude::*;

/// Versie 5: scan-cache, projectiel-stap en doelkeuze (src/proj.rs, een deel van deze module).
#[path = "proj.rs"]
mod proj;

const L_ALIVE: u8 = 1;
const L_DYING: u8 = 2;
const L_DESPAWN: u8 = 3;
const L_EXPLODE: u8 = 4;
const ST_DEFAULT: u8 = 0;
const ST_TELEPORTING: u8 = 1;
const ST_IDLE: u8 = 2;
const ST_FOLLOW: u8 = 3;
/// Aantal arrays in bind (volgorde zie enemy_manager.gd `_rs_arrays`).
const N_ARRAYS: usize = 72;

/// maxf / minf van GDScript: (a > b) ? a : b en (a < b) ? a : b (NaN en -0 zoals daar)
#[inline(always)]
fn maxf(a: f64, b: f64) -> f64 {
    if a > b {
        a
    } else {
        b
    }
}
#[inline(always)]
fn minf(a: f64, b: f64) -> f64 {
    if a < b {
        a
    } else {
        b
    }
}
#[inline(always)]
fn maxi(a: i64, b: i64) -> i64 {
    if a > b {
        a
    } else {
        b
    }
}
#[inline(always)]
fn mini(a: i64, b: i64) -> i64 {
    if a < b {
        a
    } else {
        b
    }
}
/// clampf (Math::clamp): a < lo ? lo : (a > hi ? hi : a)
#[inline(always)]
fn clampf(a: f64, lo: f64, hi: f64) -> f64 {
    if a < lo {
        lo
    } else if a > hi {
        hi
    } else {
        a
    }
}
/// fposmod (Math::fposmod): fmod, dan + y als het teken niet klopt, dan + 0,0 (-0 wordt 0). fmod is exact.
#[inline(always)]
fn fposmod(x: f64, y: f64) -> f64 {
    let mut v = x % y;
    if (v < 0.0 && y > 0.0) || (v > 0.0 && y < 0.0) {
        v += y;
    }
    v + 0.0
}
/// rad_to_deg (Math::rad_to_deg): y * (180 / PI)
#[inline(always)]
fn rad_to_deg(y: f64) -> f64 {
    y * (180.0 / std::f64::consts::PI)
}
/// U.in_out_quad (enemy_util.gd): clampf(t, 0, 1); t < 0,5: 2·t·t; anders 1 - pow(-2·t + 2, 2) / 2 (pow van Godot zelf).
#[inline(always)]
fn in_out_quad(t: f64) -> f64 {
    let t = clampf(t, 0.0, 1.0);
    if t < 0.5 {
        return 2.0 * t * t;
    }
    1.0 - godot::global::pow(-2.0 * t + 2.0, 2.0) / 2.0
}
/// atan2 zoals GDScript: op Android (Switch-lader) dezelfde libm-functie als Godot (de lader geeft beide `atan2`);
/// elders aan Godot gevraagd (op Windows rekent Godot met een andere libm dan Rust).
#[inline(always)]
fn gd_atan2(y: f64, x: f64) -> f64 {
    #[cfg(target_os = "android")]
    {
        y.atan2(x)
    }
    #[cfg(not(target_os = "android"))]
    {
        godot::global::atan2(y, x)
    }
}
#[inline(always)]
fn v3(x: f64, y: f64, z: f64) -> V3 {
    V3 { x: x as f32, y: y as f32, z: z as f32 }
}
/// Vector3.length() (float32: (x² + y²) + z², sqrtf)
#[inline(always)]
fn len32(v: V3) -> f32 {
    let x2 = v.x * v.x;
    let y2 = v.y * v.y;
    let z2 = v.z * v.z;
    (x2 + y2 + z2).sqrt()
}
/// Vector3.length_squared() (float32)
#[inline(always)]
fn len_sq32(v: V3) -> f32 {
    let x2 = v.x * v.x;
    let y2 = v.y * v.y;
    let z2 = v.z * v.z;
    x2 + y2 + z2
}
/// Vector3.normalized() (float32: 0 bij lengte 0, anders delen door sqrtf(lengte²))
#[inline(always)]
fn normalized32(v: V3) -> V3 {
    let l2 = len_sq32(v);
    if l2 == 0.0 {
        V3::default()
    } else {
        let l = l2.sqrt();
        V3 { x: v.x / l, y: v.y / l, z: v.z / l }
    }
}
/// Vector3 * float (de float eerst naar f32)
#[inline(always)]
fn mul32(v: V3, s: f64) -> V3 {
    let f = s as f32;
    V3 { x: v.x * f, y: v.y * f, z: v.z * f }
}

/// De constanten van enemy_manager.gd (setup geeft ze mee, zodat een wijziging daar ook hier geldt).
#[derive(Default, Clone)]
struct Consts {
    gw: i64,
    cell: f64,
    small_radius: f64,
    gravity: f64,
    climb_speed: f64,
    player_mass: f64,
    contact_skin: f64,
    contact_offset: f64,
    contact_offset_many: f64,
    spec_reach: f64,
    max_depen: f64,
    contact_depen: f64,
    contact_cooldown: f64,
    sep_full_max: usize,
    pgs_pos_iterations: usize,
    vel_iterations_many: usize,
    pair_offset: f64,
    // _enemy_fixed_update (versie 3)
    knockback_reset: f64,
    db_stun: i32,
    db_freeze: i32,
    flag_challenge: i32,
    // enemy_obstacles.gd (resolve)
    obj_mask: u32,
    obj_iterations: usize,
    obj_max_results: i32,
    // _frame_animations
    dissolve_time: f64,
    despawn_sink_time: f64,
    /// SLOT_BITS van enemy_manager.gd: id = (gen << SLOT_BITS) | slot (via setup, zodat hij niet ongemerkt verschilt)
    slot_bits: i64,
}

/// Tussenstand van _integrate per vijand (tussen de stappen a, c en e).
#[derive(Default, Clone, Copy)]
struct Ent {
    i: usize,
    flying: bool,
    wall: bool,
    p: V3,
    v: V3,
    sx: f64,
    sz: f64,
    nx: f64,
    nz: f64,
    ro: f64,
    ny: f64,
    gf: f64,
    g: f64,
    step: f64,
    vyy: f64,
}

/// Wat _enemy_fixed_update deze tik voor alle vijanden gelijk heeft (GDScript geeft het mee).
#[derive(Default, Clone, Copy)]
struct FixArgs {
    now: f64,
    dt: f64,
    frozen: bool,
    pc: V3,
    speed_factor: f64,
    max_speed: f64,
    dead_y: f64,
    has_player: bool,
    time_scale: f64,
    final_swarm_timer: f64,
}

/// De velden die het gewone pad van _enemy_fixed_update voor één vijand schrijft (eerst de oude waarden).
#[derive(Default, Clone, Copy, PartialEq)]
struct FixOut {
    next_tp_check: f64,
    next_step: f64,
    dist: f32,
    des_vel: V3,
    des_yaw: f32,
    can_rotate: u8,
    stored_speed: f32,
    next_speed: f64,
    kb: V3,
    fly_knock: f32,
    vel: V3,
    yaw: f32,
    next_verify: f64,
}

/// De velden die _frame_animations voor één vijand schrijft (eerst de oude waarden).
#[derive(Default, Clone, Copy, PartialEq)]
struct FrOut {
    tp_t: f32,
    sink: f32,
    tp_phase: u8,
    state: u8,
    life_t: f32,
    dissolve: f32,
}
const FR_ARRIVE: i64 = 0; // GDScript: _teleport_arrive, dan verder met dezelfde vijand (opkomen)
const FR_SPIDER: i64 = 1; // GDScript: _spider_frame (de hele stap)
const FR_RELEASE: i64 = 2; // alles gedaan; GDScript: _pending_release.append

/// Uitkomst van het gewone pad voor één vijand.
const FX_DONE: i64 = -1; // alles gedaan
const FX_GD: i64 = 0; // uitzondering: de hele stap in GDScript (_enemy_fixed_update of _frozen_update), niets geschreven
const FX_EXPLODE: i64 = 1; // beweging gedaan; GDScript: _spider_explode
const FX_RELEASE: i64 = 2; // alles gedaan; GDScript: _pending_release.append

/// Het raster van de obstakels (enemy_obstacles.gd og_cnt/og_box/og_par), alleen tijdens één integrate-stap
/// (obst_grid .. integrate_e). De kern houdt de PackedArrays vast (geen kopie) en leest via de pointers van dat moment;
/// schrijft GDScript erin terwijl de kern ze heeft, dan krijgt GDScript een eigen kopie (copy-on-write) en blijven deze
/// geldig. Daarom laat de kern ze aan het eind van de stap meteen los.
struct OGrid {
    _cnt: PackedInt32Array,
    _boxes: PackedFloat32Array,
    cnt: *const i32,
    boxes: *const f32,
    ox: f64,
    oz: f64,
    cs: f64,
    w: i64,
    h: i64,
    inf: bool,
    check: bool,
    pad: f64,
}

#[derive(GodotClass)]
#[class(init, base = RefCounted)]
pub struct MbEnemyCore {
    k: Consts,
    ready: bool,
    bound: bool,
    gen: i64,
    ground: Option<Ground>,
    cos_t: Vec<f64>,
    sin_t: Vec<f64>,
    // per soort (EnemyTypes.types[idx])
    t_speed: Vec<f64>,
    t_tp_cooldown: Vec<f64>,
    t_ghost_king: Vec<u8>,
    // gedeelde arrays (bind)
    alive: Shared<i32>,
    life: Shared<u8>,
    state: Shared<u8>,
    pos: Shared<V3>,
    prev_pos: Shared<V3>,
    vel: Shared<V3>,
    vy: Shared<f32>,
    root_off: Shared<f32>,
    cc_y: Shared<f32>,
    radius: Shared<f32>,
    height: Shared<f32>,
    mass: Shared<f32>,
    flying: Shared<u8>,
    climbing: Shared<u8>,
    next_climb: Shared<f64>,
    random_offset: Shared<f32>,
    on_obj: Shared<u8>,
    contact_seen: Shared<i32>,
    contact_next: Shared<f64>,
    sep_x: Shared<f32>,
    sep_z: Shared<f32>,
    vc_x: Shared<f32>,
    vc_z: Shared<f32>,
    vc_t: Shared<i32>,
    cell_head: Shared<i32>,
    cell_next: Shared<i32>,
    cell_rmax: Shared<f32>,
    rq_i: Shared<i32>,
    rq_c: Shared<V3>,
    rq_cap: Shared<f64>,
    rq_cnt: Shared<i32>,
    rq_push: Shared<V3>,
    rq_up: Shared<f64>,
    rq_down: Shared<f64>,
    // _enemy_fixed_update (34 ..)
    next_tp_check: Shared<f64>,
    tp_interval: Shared<f32>,
    hp: Shared<f64>,
    tp_threshold: Shared<f32>,
    last_tp_time: Shared<f64>,
    despawn_at: Shared<f64>,
    sucked: Shared<u8>,
    next_step: Shared<f64>,
    dist: Shared<f32>,
    offset_bias: Shared<V3>,
    stored_speed: Shared<f32>,
    next_speed: Shared<f64>,
    speed_mult: Shared<f32>,
    min_stay: Shared<f32>,
    max_stay: Shared<f32>,
    flags: Shared<i32>,
    debuff_mask: Shared<i32>,
    des_vel: Shared<V3>,
    des_yaw: Shared<f32>,
    can_rotate: Shared<u8>,
    kb: Shared<V3>,
    fly_knock: Shared<f32>,
    yaw: Shared<f32>,
    is_spider: Shared<u8>,
    next_verify: Shared<f64>,
    has_queue: Shared<u8>,
    allow_attacks: Shared<u8>,
    runs: Shared<u8>,
    tidx: Shared<i32>,
    has_ctrl: Shared<u8>,
    obj_shape_id: Shared<i64>,
    // _frame_animations (65 ..)
    tp_phase: Shared<u8>,
    tp_time: Shared<f32>,
    tp_t: Shared<f32>,
    sink: Shared<f32>,
    life_t: Shared<f32>,
    dissolve: Shared<f32>,
    // query_sphere (71): de generatie per slot (enemy_manager.gd `gen`)
    slot_gen: Shared<i32>,
    // eigen werkgeheugen (alleen binnen een tik; de GDScript-versies heten _px, _pz, ...)
    n: usize,
    px: Vec<f32>,
    pz: Vec<f32>,
    py: Vec<f32>,
    hh: Vec<f32>,
    kin: Vec<u8>,
    vx: Vec<f32>,
    vz: Vec<f32>,
    occupied: Vec<i32>,
    far_list: Vec<i32>,
    big_list: Vec<i32>,
    pairs: Vec<i32>,
    vpairs: Vec<i32>,
    vnorm: Vec<f32>,
    vallow: Vec<f32>,
    vallow_v: Vec<f32>,
    vlam: Vec<f64>,
    vm_x: Vec<f32>,
    vm_z: Vec<f32>,
    pc_i: Vec<i32>,
    pc_n: Vec<f32>,
    pc_b: Vec<f32>,
    pc_v: Vec<f32>,
    pc_lam: Vec<f64>,
    push_pos: V3,
    out_push_pos: V3,
    out_push_vel: V3,
    grid_ox: f64,
    grid_oz: f64,
    grid_full: bool,
    grid_ok: bool,
    ents: Vec<Ent>,
    // vormvragen (enemy_obstacles.resolve), alleen binnen één tik
    space: Option<Gd<PhysicsDirectSpaceState3D>>,
    query: Option<Gd<PhysicsShapeQueryParameters3D>>,
    // raster van de obstakels (versie 4), alleen binnen één tik; tellers: vragen, overgeslagen, (check) zou overslaan,
    // (check) gemist, klimvragen overgeslagen
    og: Option<OGrid>,
    og_n: [i64; 5],
    // de bewaakte lichamen (obst_watch_set) en hun stand bij het inschrijven; alleen lezen in obst_watch_tick
    og_wb: Vec<Option<Gd<CollisionObject3D>>>,
    og_wr: Vec<f64>,
    // _contact_player, tussen twee aanroepen (schade aan de speler in GDScript)
    c_cand: Vec<i32>,
    c_k: usize,
    c_tick: i64,
    c_now: f64,
    c_dt: f64,
    c_pc: V3,
    c_pvel: V3,
    c_prad: f64,
    c_phh: f64,
    c_frozen: bool,
    c_immediate: bool,
    c_push: V3,
    c_p: V3,
    // _enemy_fixed_update, tussen twee aanroepen (uitzonderingen in GDScript)
    fa: FixArgs,
    f_k: usize,
    f_n: usize,
    // --rust-check: wat de kern voor één vijand zou doen (fixed_probe)
    probe_i: i64,
    probe_code: i64,
    probe_out: FixOut,
    // _frame_animations, tussen twee aanroepen (en de proef met --rust-check)
    fr_dt: f64,
    fr_k: usize,
    fr_n: usize,
    fr_after: bool,
    frp_i: i64,
    frp_code: i64,
    frp_out: FrOut,
    // versie 5 (proj.rs): scan-cache, projectiel-stap, doelkeuze
    v5: proj::V5,
}

/// Alle gedeelde arrays: $m wordt per array aangeroepen.
macro_rules! each_array {
    ($s:ident, $m:ident) => {
        $s.alive.$m();
        $s.life.$m();
        $s.state.$m();
        $s.pos.$m();
        $s.prev_pos.$m();
        $s.vel.$m();
        $s.vy.$m();
        $s.root_off.$m();
        $s.cc_y.$m();
        $s.radius.$m();
        $s.height.$m();
        $s.mass.$m();
        $s.flying.$m();
        $s.climbing.$m();
        $s.next_climb.$m();
        $s.random_offset.$m();
        $s.on_obj.$m();
        $s.contact_seen.$m();
        $s.contact_next.$m();
        $s.sep_x.$m();
        $s.sep_z.$m();
        $s.vc_x.$m();
        $s.vc_z.$m();
        $s.vc_t.$m();
        $s.cell_head.$m();
        $s.cell_next.$m();
        $s.cell_rmax.$m();
        $s.rq_i.$m();
        $s.rq_c.$m();
        $s.rq_cap.$m();
        $s.rq_cnt.$m();
        $s.rq_push.$m();
        $s.rq_up.$m();
        $s.rq_down.$m();
        $s.next_tp_check.$m();
        $s.tp_interval.$m();
        $s.hp.$m();
        $s.tp_threshold.$m();
        $s.last_tp_time.$m();
        $s.despawn_at.$m();
        $s.sucked.$m();
        $s.next_step.$m();
        $s.dist.$m();
        $s.offset_bias.$m();
        $s.stored_speed.$m();
        $s.next_speed.$m();
        $s.speed_mult.$m();
        $s.min_stay.$m();
        $s.max_stay.$m();
        $s.flags.$m();
        $s.debuff_mask.$m();
        $s.des_vel.$m();
        $s.des_yaw.$m();
        $s.can_rotate.$m();
        $s.kb.$m();
        $s.fly_knock.$m();
        $s.yaw.$m();
        $s.is_spider.$m();
        $s.next_verify.$m();
        $s.has_queue.$m();
        $s.allow_attacks.$m();
        $s.runs.$m();
        $s.tidx.$m();
        $s.has_ctrl.$m();
        $s.obj_shape_id.$m();
        $s.tp_phase.$m();
        $s.tp_time.$m();
        $s.tp_t.$m();
        $s.sink.$m();
        $s.life_t.$m();
        $s.dissolve.$m();
        $s.slot_gen.$m();
    };
}

impl MbEnemyCore {
    /// Andere maat-teller dan bij de vorige aanroep: alive opnieuw (de andere arrays veranderen niet van maat).
    #[inline(always)]
    fn sync(&mut self, gen: i64) {
        if gen != self.gen {
            self.gen = gen;
            self.alive.refresh();
            self.ready = self.bound && self.check();
        }
    }

    /// Kloppen alle maten? (anders doet de kern niets en meldt bind false: dan rekent GDScript)
    fn check(&self) -> bool {
        let n = self.pos.len();
        if n == 0 || self.k.gw <= 0 {
            return false;
        }
        let per_slot = [
            self.life.len(),
            self.state.len(),
            self.prev_pos.len(),
            self.vel.len(),
            self.vy.len(),
            self.root_off.len(),
            self.cc_y.len(),
            self.radius.len(),
            self.height.len(),
            self.mass.len(),
            self.flying.len(),
            self.climbing.len(),
            self.next_climb.len(),
            self.random_offset.len(),
            self.on_obj.len(),
            self.contact_seen.len(),
            self.contact_next.len(),
            self.sep_x.len(),
            self.sep_z.len(),
            self.vc_x.len(),
            self.vc_z.len(),
            self.vc_t.len(),
            self.cell_next.len(),
            self.rq_i.len(),
            self.rq_c.len(),
            self.rq_cap.len(),
            self.rq_cnt.len(),
            self.rq_push.len(),
            self.rq_up.len(),
            self.rq_down.len(),
            self.next_tp_check.len(),
            self.tp_interval.len(),
            self.hp.len(),
            self.tp_threshold.len(),
            self.last_tp_time.len(),
            self.despawn_at.len(),
            self.sucked.len(),
            self.next_step.len(),
            self.dist.len(),
            self.offset_bias.len(),
            self.stored_speed.len(),
            self.next_speed.len(),
            self.speed_mult.len(),
            self.min_stay.len(),
            self.max_stay.len(),
            self.flags.len(),
            self.debuff_mask.len(),
            self.des_vel.len(),
            self.des_yaw.len(),
            self.can_rotate.len(),
            self.kb.len(),
            self.fly_knock.len(),
            self.yaw.len(),
            self.is_spider.len(),
            self.next_verify.len(),
            self.has_queue.len(),
            self.allow_attacks.len(),
            self.runs.len(),
            self.tidx.len(),
            self.has_ctrl.len(),
            self.obj_shape_id.len(),
            self.tp_phase.len(),
            self.tp_time.len(),
            self.tp_t.len(),
            self.sink.len(),
            self.life_t.len(),
            self.dissolve.len(),
            self.slot_gen.len(),
        ];
        if per_slot.iter().any(|&l| l < n) {
            return false;
        }
        let ncell = (self.k.gw * self.k.gw) as usize;
        if self.cell_head.len() != ncell || self.cell_rmax.len() != ncell {
            return false;
        }
        if self.alive.len() > n {
            return false;
        }
        self.alive.slice().iter().all(|&s| s >= 0 && (s as usize) < n)
    }

    fn alloc(&mut self) {
        let n = self.pos.len();
        if self.n != n {
            self.n = n;
            self.px = vec![0.0; n];
            self.pz = vec![0.0; n];
            self.py = vec![0.0; n];
            self.hh = vec![0.0; n];
            self.kin = vec![0; n];
            self.vx = vec![0.0; n];
            self.vz = vec![0.0; n];
            self.vm_x = vec![0.0; n];
            self.vm_z = vec![0.0; n];
        }
    }

    #[inline(always)]
    fn gh(&self, x: f64, z: f64) -> f64 {
        match &self.ground {
            Some(g) => g.at(x, z),
            None => 0.0,
        }
    }

    /// _apply_vc_now(i, dt)
    fn apply_vc_now(&mut self, i: usize, dt: f64, sep_tick: i64) {
        if self.vc_t.get(i) as i64 != sep_tick {
            return;
        }
        self.vc_t.set(i, -1000000);
        let cx = self.vc_x.get(i) as f64;
        let cz = self.vc_z.get(i) as f64;
        if cx == 0.0 && cz == 0.0 {
            return;
        }
        let p = self.pos.get(i);
        let nx = p.x as f64 + cx * dt;
        let nz = p.z as f64 + cz * dt;
        let g = self.gh(nx, nz);
        if g.is_nan() || g > p.y as f64 - self.root_off.get(i) as f64 + self.radius.get(i) as f64 * 0.5 {
            return;
        }
        self.pos.set(i, V3 { x: nx as f32, y: p.y, z: nz as f32 });
    }

    /// De lus van _contact_player vanaf kandidaat c_k; geeft het slot terug als de speler schade krijgt (GDScript
    /// doet damage_player en roept contact_next aan), of -1 aan het eind.
    fn contact_run(&mut self) -> i64 {
        let pc = self.c_pc;
        let pcx = pc.x as f64;
        let pcy = pc.y as f64;
        let pcz = pc.z as f64;
        let prad = self.c_prad;
        let phh = self.c_phh;
        let dt = self.c_dt;
        let skin = self.k.contact_skin;
        let reach_s = self.k.spec_reach;
        let offset = self.k.contact_offset;
        let offset_many = self.k.contact_offset_many;
        let maxd = self.k.max_depen;
        let pm = self.k.player_mass;
        let pvx = self.c_pvel.x as f64;
        let pvz = self.c_pvel.z as f64;
        while self.c_k < self.c_cand.len() {
            let i = self.c_cand[self.c_k] as usize;
            self.c_k += 1;
            if self.life.get(i) != L_ALIVE || self.state.get(i) == ST_TELEPORTING {
                continue;
            }
            let p = self.pos.get(i);
            let ey = p.y as f64 + self.cc_y.get(i) as f64;
            let er = self.radius.get(i) as f64;
            let ehh = maxf(0.0, self.height.get(i) as f64 * 0.5 - er);
            let dx = p.x as f64 - pcx;
            let dz = p.z as f64 - pcz;
            let dxz2 = dx * dx + dz * dz;
            let gap = maxf(0.0, (ey - pcy).abs() - ehh - phh);
            let rs = prad + er + skin;
            let near = dxz2 < (rs + reach_s) * (rs + reach_s);
            let mut pen = 0.0;
            let mut nx = 1.0;
            let mut nz = 0.0;
            let mut gap0 = 0.0;
            if near {
                let dd = dxz2.sqrt();
                pen = (prad + er) - dd;
                if dd > 1e-4 {
                    nx = dx / dd;
                    nz = dz / dd;
                }
                if self.c_immediate {
                    let vi = self.vel.get(i);
                    let a = (pvx - vi.x as f64) * nx + (pvz - vi.z as f64) * nz;
                    gap0 = -pen + a * dt;
                }
            }
            if gap == 0.0 && (self.state.get(i) != ST_IDLE || self.c_frozen) && near {
                if self.c_immediate {
                    if gap0 < offset {
                        self.pc_i.push(i as i32);
                        self.pc_n.push(nx as f32);
                        self.pc_n.push(nz as f32);
                        if gap0 >= 0.0 {
                            self.pc_b.push((gap0 / dt) as f32);
                            self.pc_v.push((gap0 / dt) as f32);
                        } else {
                            self.pc_b.push((-minf(-gap0 * self.k.contact_depen, maxd) / dt) as f32);
                            self.pc_v.push(0.0);
                        }
                        self.pc_lam.push(0.0);
                    }
                } else {
                    if pen > 0.0 {
                        let push = minf(pen, maxd);
                        let me = self.mass.get(i) as f64;
                        let kin = self.kin[i] != 0;
                        let share_p = if kin { 1.0 } else { me / (me + pm) };
                        let g =
                            self.gh(p.x as f64 + nx * push * (1.0 - share_p), p.z as f64 + nz * push * (1.0 - share_p));
                        if !g.is_nan() && !kin {
                            self.pos.set(
                                i,
                                V3 {
                                    x: (p.x as f64 + nx * push * (1.0 - share_p)) as f32,
                                    y: p.y,
                                    z: (p.z as f64 + nz * push * (1.0 - share_p)) as f32,
                                },
                            );
                        }
                        // push_pos -= Vector3(nx, 0.0, nz) * push * share_p (float32)
                        let pf = push as f32;
                        let sf = share_p as f32;
                        let tx = (nx as f32 * pf) * sf;
                        let ty = (0.0f32 * pf) * sf;
                        let tz = (nz as f32 * pf) * sf;
                        self.c_push = V3 { x: self.c_push.x - tx, y: self.c_push.y - ty, z: self.c_push.z - tz };
                    }
                    if pen > -offset_many {
                        self.pc_i.push(i as i32);
                        self.pc_n.push(nx as f32);
                        self.pc_n.push(nz as f32);
                        self.pc_b.push((maxf(-pen, 0.0) / dt) as f32);
                        self.pc_v.push((maxf(-pen, 0.0) / dt) as f32);
                        self.pc_lam.push(0.0);
                    }
                }
            }
            // aanraking (OnCollisionStay): tot SEP_FULL_MAX vijanden de opening aan het begin van de stap (zie GDScript)
            if self.c_immediate {
                if !near {
                    continue;
                }
                if gap == 0.0 {
                    if gap0 >= offset {
                        continue;
                    }
                } else {
                    let hz = maxf(gap0 + prad + er, 0.0);
                    let r0 = prad + er + offset;
                    if hz * hz + gap * gap >= r0 * r0 {
                        continue;
                    }
                }
            } else if dxz2 + gap * gap >= rs * rs {
                continue;
            }
            let stay = self.contact_seen.get(i) as i64 == self.c_tick - 1;
            self.contact_seen.set(i, self.c_tick as i32);
            if !stay || self.c_now < self.contact_next.get(i) {
                continue;
            }
            self.contact_next.set(i, self.c_now + self.k.contact_cooldown);
            self.c_p = p;
            return i as i64;
        }
        self.push_pos = self.c_push;
        -1
    }

    // -----------------------------------------------------------------------------------------------------------------
    // _integrate (stap a, c, e) en enemy_obstacles.resolve

    /// _integrate, deel 1: tot en met de klim-beslissing. Vijanden die climb_hit nodig hebben staan daarna in
    /// _rq_i[0 .. n) (n = de uitkomst); GDScript zet voor hen climbing[i].
    fn integrate_a_impl(&mut self, dt: f64, now: f64, sep_tick: i64) -> i64 {
        self.ents.clear();
        if !self.ready {
            return 0;
        }
        let maxd = self.k.max_depen;
        let mut nclimb = 0usize;
        for k in 0..self.alive.len() {
            let i = self.alive.get(k) as usize;
            let p = self.pos.get(i);
            self.prev_pos.set(i, p);
            if self.life.get(i) != L_ALIVE {
                continue;
            }
            let st = self.state.get(i);
            if st != ST_DEFAULT && st != ST_FOLLOW {
                continue;
            }
            let mut v = self.vel.get(i);
            if sep_tick - self.vc_t.get(i) as i64 <= 1 {
                v = V3 {
                    x: (v.x as f64 + self.vc_x.get(i) as f64) as f32,
                    y: v.y,
                    z: (v.z as f64 + self.vc_z.get(i) as f64) as f32,
                };
            }
            let mut sx = self.sep_x.get(i) as f64;
            let mut sz = self.sep_z.get(i) as f64;
            if sx != 0.0 || sz != 0.0 {
                self.sep_x.set(i, 0.0);
                self.sep_z.set(i, 0.0);
                let l = (sx * sx + sz * sz).sqrt();
                if l > maxd {
                    sx *= maxd / l;
                    sz *= maxd / l;
                }
            }
            let mut nx = p.x as f64 + v.x as f64 * dt + sx;
            let mut nz = p.z as f64 + v.z as f64 * dt + sz;
            let ro = self.root_off.get(i) as f64;
            let mut e = Ent { i, p, v, sx, sz, ro, ..Default::default() };
            if self.flying.get(i) != 0 {
                let mut ny = p.y as f64 + v.y as f64 * dt;
                let mut gf = self.gh(nx, nz);
                if gf.is_nan() {
                    nx = p.x as f64;
                    nz = p.z as f64;
                    gf = self.gh(nx, nz);
                }
                if !gf.is_nan() && ny < gf + ro {
                    ny = gf + ro;
                }
                e.flying = true;
                e.nx = nx;
                e.nz = nz;
                e.ny = ny;
                e.gf = gf;
                self.ents.push(e);
                continue;
            }
            let g = self.gh(nx, nz);
            let bottom = p.y as f64 - ro;
            let step = self.radius.get(i) as f64 * 0.5;
            let vyy = self.vy.get(i) as f64;
            let wall = g.is_nan() || g > bottom + step;
            if wall {
                nx = p.x as f64;
                nz = p.z as f64;
            }
            if self.climbing.get(i) != 0 || now >= self.next_climb.get(i) {
                if self.climbing.get(i) == 0 {
                    self.next_climb.set(i, now + 1.0 + self.random_offset.get(i) as f64);
                }
                let hit = wall && !g.is_nan();
                if hit {
                    self.climbing.set(i, 1);
                } else if self.og_climb_skip(i, p) {
                    // raster (versie 4): geen object binnen bereik, dus climb_hit zou false geven
                    self.climbing.set(i, 0);
                    self.og_n[4] += 1;
                } else {
                    // climb_hit in GDScript (straal of bol naar het doel)
                    self.rq_i.set(nclimb, i as i32);
                    nclimb += 1;
                }
            }
            e.wall = wall;
            e.nx = nx;
            e.nz = nz;
            e.g = g;
            e.step = step;
            e.vyy = vyy;
            self.ents.push(e);
        }
        nclimb as i64
    }

    /// _integrate, deel 2: klimmen, vallen, en de vormvragen voor resolve: per vraag q het slot (_rq_i), het midden
    /// van de capsule (_rq_c) en de grootste duw (_rq_cap). Geeft het aantal vragen; _rq_cnt[q] staat op 0.
    fn integrate_c_impl(&mut self, dt: f64) -> i64 {
        if !self.ready {
            self.ents.clear();
            return 0;
        }
        let maxd = self.k.max_depen;
        let climb_speed = self.k.climb_speed;
        let gravity = self.k.gravity;
        for q in 0..self.ents.len() {
            let mut e = self.ents[q];
            let i = e.i;
            let center;
            let cap;
            if e.flying {
                center = v3(e.nx, e.ny + self.cc_y.get(i) as f64, e.nz);
                cap = maxd + len32(e.v) as f64 * dt;
            } else {
                let climbing = self.climbing.get(i) != 0;
                if climbing {
                    e.vyy = climb_speed;
                }
                if e.wall {
                    e.g = self.gh(e.nx, e.nz);
                }
                let ny2;
                if climbing {
                    ny2 = e.p.y as f64 + e.vyy * dt;
                } else {
                    e.vyy -= gravity * dt;
                    ny2 = e.p.y as f64 + e.vyy * dt;
                }
                e.ny = ny2;
                let vx = e.v.x as f64;
                let vz = e.v.z as f64;
                center = v3(e.nx, ny2 + self.cc_y.get(i) as f64, e.nz);
                cap = maxd + (vx * vx + vz * vz + e.vyy * e.vyy).sqrt() * dt + (e.sx * e.sx + e.sz * e.sz).sqrt();
                self.ents[q] = e;
            }
            self.rq_i.set(q, i as i32);
            self.rq_c.set(q, center);
            self.rq_cap.set(q, cap);
            self.rq_cnt.set(q, 0);
        }
        self.ents.len() as i64
    }

    /// enemy_obstacles.resolve voor elke vraag van integrate_c (dezelfde vormvraag aan Jolt via
    /// PhysicsDirectSpaceState3D.collide_shape, dezelfde rekensom; zie resolve_list in enemy_obstacles.gd). De uitkomst
    /// alleen bij contacts > 0 in _rq_cnt/_rq_push/_rq_up/_rq_down. false = geen ruimte (geen objecten: alles 0).
    fn resolve_impl(&mut self, nrq: usize) -> bool {
        let Some(mut space) = self.space.take() else {
            return false;
        };
        let mut q = match self.query.take() {
            Some(q) => q,
            None => {
                let mut q = PhysicsShapeQueryParameters3D::new_gd();
                q.set_collision_mask(self.k.obj_mask);
                q.set_collide_with_areas(false);
                q.set_collide_with_bodies(true);
                q.set_margin(0.0);
                q
            }
        };
        let iters = self.k.obj_iterations;
        let maxr = self.k.obj_max_results;
        for qi in 0..nrq {
            let slot = self.rq_i.get(qi) as usize;
            let c = self.rq_c.get(qi);
            // raster (versie 4): geen object binnen de straal van de capsule, dan geeft Jolt niets (zoals resolve() in
            // enemy_obstacles.gd); met --obst-check toch vragen en tellen
            let mut far = false;
            if let Some(g) = self.og.as_ref() {
                if !Self::og_near(g, c.x as f64, c.z as f64, self.radius.get(slot) as f64 + g.pad) {
                    if !g.check {
                        self.og_n[1] += 1;
                        continue;
                    }
                    far = true;
                }
            }
            self.og_n[0] += 1;
            q.set_shape_rid(Rid::new(self.obj_shape_id.get(slot) as u64));
            let mut pv = V3::default();
            let mut un = 0.0f64;
            let mut dn = 0.0f64;
            let mut nc = 0i32;
            let mut left = self.rq_cap.get(qi);
            for _it in 0..iters {
                // Transform3D(Basis.IDENTITY, c + pv)
                let o = V3 { x: c.x + pv.x, y: c.y + pv.y, z: c.z + pv.z };
                q.set_transform(Transform3D::new(Basis::IDENTITY, Vector3::new(o.x, o.y, o.z)));
                let res = space.collide_shape_ex(&q).max_results(maxr).done();
                let rn = res.len();
                if rn == 0 {
                    break;
                }
                // het diepste contact eerst (Jolt: b − a = de verplaatsing die de vraagvorm vrijmaakt)
                let mut best = V3::default();
                let mut bd = 0.0f64;
                let mut k = 0usize;
                while k + 1 < rn {
                    let (Some(a), Some(b)) = (res.get(k), res.get(k + 1)) else {
                        break;
                    };
                    let d = V3 { x: b.x - a.x, y: b.y - a.y, z: b.z - a.z };
                    let l = len_sq32(d) as f64;
                    if l > bd {
                        bd = l;
                        best = d;
                    }
                    k += 2;
                }
                if bd < 1e-12 {
                    break;
                }
                nc += 1;
                let depth = bd.sqrt();
                let df = depth as f32;
                let nrm = V3 { x: best.x / df, y: best.y / df, z: best.z / df };
                un = maxf(un, nrm.y as f64);
                dn = minf(dn, nrm.y as f64);
                let step = minf(depth, left);
                let st = mul32(nrm, step);
                pv = V3 { x: pv.x + st.x, y: pv.y + st.y, z: pv.z + st.z };
                left -= step;
                if left <= 1e-5 {
                    break;
                }
            }
            if far {
                self.og_n[2] += 1;
                if nc > 0 {
                    self.og_n[3] += 1;
                }
            }
            if nc > 0 {
                self.rq_cnt.set(qi, nc);
                self.rq_push.set(qi, pv);
                self.rq_up.set(qi, un);
                self.rq_down.set(qi, dn);
            }
        }
        self.query = Some(q);
        true
    }

    /// enemy_obstacles.gd near(): ligt binnen `reach` van (x, z) een doos van een object? Zelfde rekensom (f64, de
    /// dozen als f32 opgeslagen); bij een oneindige vorm of een plek die geen getal is: ja (vragen).
    fn og_near(g: &OGrid, x: f64, z: f64, reach: f64) -> bool {
        if g.inf || !x.is_finite() || !z.is_finite() {
            return true;
        }
        let wm = (g.w - 1) as f64;
        let hm = (g.h - 1) as f64;
        let x0 = ((x - reach - g.ox) / g.cs).floor().clamp(0.0, wm) as i64;
        let x1 = ((x + reach - g.ox) / g.cs).floor().clamp(0.0, wm) as i64;
        let z0 = ((z - reach - g.oz) / g.cs).floor().clamp(0.0, hm) as i64;
        let z1 = ((z + reach - g.oz) / g.cs).floor().clamp(0.0, hm) as i64;
        let lx = x - reach;
        let hx = x + reach;
        let lz = z - reach;
        let hz = z + reach;
        for cz in z0..=z1 {
            let mut k = (cz * g.w + x0) as usize;
            for _cx in x0..=x1 {
                // SAFETY: k < w * h (x0..x1 en z0..z1 liggen binnen het raster); obst_grid controleerde de lengtes
                unsafe {
                    if *g.cnt.add(k) > 0 {
                        let b = g.boxes.add(k * 4);
                        if (*b as f64) <= hx
                            && (*b.add(2) as f64) >= lx
                            && (*b.add(1) as f64) <= hz
                            && (*b.add(3) as f64) >= lz
                        {
                            return true;
                        }
                    }
                }
                k += 1;
            }
        }
        false
    }

    /// Klimvraag overslaan? Alleen met het raster (niet --obst-check), niet bij een vijand in een zwart gat (daar zet
    /// _target_position in GDScript ook suck_target), en als geen doos binnen climb_reach(r) van p ligt.
    fn og_climb_skip(&self, i: usize, p: V3) -> bool {
        let Some(g) = self.og.as_ref() else {
            return false;
        };
        if g.check || self.sucked.get(i) != 0 {
            return false;
        }
        // enemy_obstacles.gd climb_reach: 1,75 r + 1 + OG_PAD
        let reach = 1.75 * self.radius.get(i) as f64 + 1.0 + g.pad;
        !Self::og_near(g, p.x as f64, p.z as f64, reach)
    }

    /// _integrate, deel 3: de uitkomst van resolve (_rq_cnt, _rq_push, _rq_up, _rq_down; contacts = false: geen
    /// objecten, alles 0) verwerken en de nieuwe plek schrijven.
    fn integrate_e_impl(&mut self, contacts: bool) {
        self.og = None; // het raster alleen binnen deze stap (zie OGrid)
        if !self.ready {
            self.ents.clear();
            return;
        }
        for q in 0..self.ents.len() {
            let e = self.ents[q];
            let i = e.i;
            let ro = e.ro;
            let cnt = if contacts { self.rq_cnt.get(q) } else { 0 };
            let mut nx = e.nx;
            let mut nz = e.nz;
            if e.flying {
                let mut ny = e.ny;
                let mut gf = e.gf;
                if cnt > 0 {
                    let pf = self.rq_push.get(q);
                    let gp = self.gh(nx + pf.x as f64, nz + pf.z as f64);
                    if !gp.is_nan() {
                        nx += pf.x as f64;
                        nz += pf.z as f64;
                        gf = gp;
                    }
                    ny += pf.y as f64;
                    if !gf.is_nan() && ny < gf + ro {
                        ny = gf + ro;
                    }
                }
                self.pos.set(i, v3(nx, ny, nz));
                continue;
            }
            let climbing = self.climbing.get(i) != 0;
            let p = e.p;
            let mut g = e.g;
            let mut vyy = e.vyy;
            let mut ny2 = e.ny;
            let mut on = 0u8;
            if cnt > 0 {
                let ps = self.rq_push.get(q);
                let gq = self.gh(nx + ps.x as f64, nz + ps.z as f64);
                if gq.is_nan() || gq > ny2 + ps.y as f64 - ro + e.step {
                    nx = p.x as f64;
                    nz = p.z as f64;
                    g = self.gh(nx, nz);
                } else {
                    nx += ps.x as f64;
                    nz += ps.z as f64;
                    g = gq;
                }
                ny2 += ps.y as f64;
                if self.rq_up.get(q) > 0.5 {
                    on = 1;
                    if vyy < 0.0 {
                        vyy = 0.0;
                    }
                } else if self.rq_down.get(q) < -0.5 && vyy > 0.0 && !climbing {
                    vyy = 0.0;
                }
            }
            self.on_obj.set(i, on);
            if !g.is_nan() {
                let rest = g + ro;
                if ny2 <= rest || (vyy <= 0.0 && ny2 - rest < 0.35 && !climbing && on == 0) {
                    ny2 = rest;
                    vyy = 0.0;
                }
            }
            self.pos.set(i, v3(nx, ny2, nz));
            self.vy.set(i, vyy as f32);
        }
        self.ents.clear();
    }

    /// integrate_c, resolve (in de kern) en integrate_e achter elkaar.
    fn integrate_rest_impl(&mut self, dt: f64) {
        let nrq = self.integrate_c_impl(dt);
        let contacts = if self.ready { self.resolve_impl(nrq as usize) } else { false };
        self.space = None;
        self.integrate_e_impl(contacts);
    }

    // -----------------------------------------------------------------------------------------------------------------
    // _enemy_fixed_update: het gewone pad (zonder uitzonderingen)

    /// De velden van vijand i zoals ze nu zijn.
    fn fix_load(&self, i: usize) -> FixOut {
        FixOut {
            next_tp_check: self.next_tp_check.get(i),
            next_step: self.next_step.get(i),
            dist: self.dist.get(i),
            des_vel: self.des_vel.get(i),
            des_yaw: self.des_yaw.get(i),
            can_rotate: self.can_rotate.get(i),
            stored_speed: self.stored_speed.get(i),
            next_speed: self.next_speed.get(i),
            kb: self.kb.get(i),
            fly_knock: self.fly_knock.get(i),
            vel: self.vel.get(i),
            yaw: self.yaw.get(i),
            next_verify: self.next_verify.get(i),
        }
    }

    fn fix_store(&mut self, i: usize, o: &FixOut) {
        self.next_tp_check.set(i, o.next_tp_check);
        self.next_step.set(i, o.next_step);
        self.dist.set(i, o.dist);
        self.des_vel.set(i, o.des_vel);
        self.des_yaw.set(i, o.des_yaw);
        self.can_rotate.set(i, o.can_rotate);
        self.stored_speed.set(i, o.stored_speed);
        self.next_speed.set(i, o.next_speed);
        self.kb.set(i, o.kb);
        self.fly_knock.set(i, o.fly_knock);
        self.vel.set(i, o.vel);
        self.yaw.set(i, o.yaw);
        self.next_verify.set(i, o.next_verify);
    }

    /// Enemy.GetSpeed (_enemy_get_speed); d = dist[i] (net bijgewerkt).
    fn enemy_get_speed(&self, i: usize, a: &FixArgs, d: f32, t: usize) -> f64 {
        let ms = self.min_stay.get(i) as f64;
        let d = d as f64;
        if ms > 0.0 && d > ms && d < self.max_stay.get(i) as f64 {
            return 0.0;
        }
        let tsp = self.t_speed[t];
        let sp = if self.t_ghost_king[t] != 0 { tsp } else { clampf(tsp * a.speed_factor, 0.0, a.max_speed) };
        let f = if self.flags.get(i) & self.k.flag_challenge != 0 { 1.1 } else { 1.0 };
        sp * f * self.speed_mult.get(i) as f64
    }

    /// _find_next_position (doel = de speler: sucked en runs zijn uitzonderingen), met _get_speed.
    fn find_next(&self, i: usize, a: &FixArgs, t: usize, o: &mut FixOut) {
        let p = self.pos.get(i);
        let tgt = a.pc;
        // d = p.distance_to(tgt) = (tgt - p).length() (float32)
        let d32 = len32(V3 { x: tgt.x - p.x, y: tgt.y - p.y, z: tgt.z - p.z });
        let d = d32 as f64;
        o.dist = d32;
        let mut delay = 0.0;
        if d >= 20.0 && a.final_swarm_timer <= 60.0 {
            if d < 40.0 {
                delay = 0.2;
            } else if d < 80.0 {
                delay = 0.5;
            } else if d < 150.0 {
                delay = 1.0;
            } else if d < 300.0 {
                delay = 3.0;
            } else {
                delay = 5.0;
            }
        }
        o.next_step = a.now + delay;
        let off = if d >= 20.0 { minf(d * 0.4, 50.0) } else { 0.0 };
        // tp = tgt + offset_bias[i] * off
        let ob = mul32(self.offset_bias.get(i), off);
        let tp = V3 { x: tgt.x + ob.x, y: tgt.y + ob.y, z: tgt.z + ob.z };
        let dir = if self.flying.get(i) != 0 {
            // (tp + Vector3(0.0, 2.6, 0.0) - p).normalized()
            let w = V3 { x: tp.x + 0.0f32, y: tp.y + 2.6f64 as f32, z: tp.z + 0.0f32 };
            normalized32(V3 { x: w.x - p.x, y: w.y - p.y, z: w.z - p.z })
        } else {
            normalized32(v3(tp.x as f64 - p.x as f64, 0.0, tp.z as f64 - p.z as f64))
        };
        // _get_speed: Enemy.GetSpeed hoogstens elke 2 s (sucked is een uitzondering)
        if o.next_speed <= a.now {
            o.next_speed = a.now + 2.0;
            o.stored_speed = self.enemy_get_speed(i, a, d32, t) as f32;
        }
        let mut v = mul32(dir, o.stored_speed as f64);
        let dm = self.debuff_mask.get(i);
        if dm & self.k.db_stun != 0 {
            v = V3::default();
        } else if dm & self.k.db_freeze != 0 {
            v = mul32(v, 0.3);
        }
        o.des_vel = mul32(v, a.time_scale);
        let fx = tp.x as f64 - p.x as f64;
        let fz = tp.z as f64 - p.z as f64;
        if fx * fx + fz * fz > 1e-10 {
            o.des_yaw = gd_atan2(fx, fz) as f32;
        }
        o.can_rotate = if dm & self.k.db_stun != 0 { 0 } else { 1 };
    }

    /// Het gewone pad van _enemy_fixed_update (of _frozen_update) voor een levende vijand i: (uitkomst, nieuwe velden).
    /// FX_GD = een uitzondering; dan rekent de kern niets en doet GDScript de hele stap.
    fn fix_one(&self, i: usize, a: &FixArgs) -> (i64, FixOut) {
        let mut o = self.fix_load(i);
        if a.frozen {
            if self.has_queue.get(i) != 0 {
                return (FX_GD, o);
            }
            o.vel = V3::default();
            return (FX_DONE, o);
        }
        let t = self.tidx.get(i);
        if t < 0 || t as usize >= self.t_speed.len() {
            return (FX_GD, o);
        }
        let t = t as usize;
        // uitzonderingen: aanval-tik, zwart gat, wegrennen, nieuwe debuffs
        if (self.has_ctrl.get(i) != 0 && self.allow_attacks.get(i) != 0)
            || self.sucked.get(i) != 0
            || self.runs.get(i) != 0
            || self.has_queue.get(i) != 0
        {
            return (FX_GD, o);
        }
        let st = self.state.get(i);
        let can_move = st == ST_DEFAULT || st == ST_FOLLOW;
        let tp_due = can_move && a.now >= o.next_tp_check;
        if tp_due {
            // _try_teleport tot de echte poging (die is een uitzondering)
            let tpc = self.t_tp_cooldown[t];
            // GDScript: `if hp[i] <= 0.0 or _player == null: return`; zo ook bij hp = NaN (dan wel een poging)
            let tries = !(self.hp.get(i) <= 0.0)
                && a.has_player
                && !((o.dist as f64) < self.tp_threshold.get(i) as f64
                    || tpc <= 0.0
                    || a.now < tpc + self.last_tp_time.get(i));
            if tries {
                return (FX_GD, o);
            }
        }
        let da = self.despawn_at.get(i);
        if da > 0.0 && a.now > da && st != ST_TELEPORTING {
            return (FX_GD, o);
        }
        if tp_due {
            o.next_tp_check = a.now + self.tp_interval.get(i) as f64;
        }
        // EnemyMovementRb.MyFixedUpdate (alleen als CanMove)
        if can_move {
            if o.next_step <= a.now {
                self.find_next(i, a, t, &mut o);
            }
            let mut k = o.kb;
            if k.x != 0.0 || k.y != 0.0 || k.z != 0.0 {
                // k.lerp(Vector3.ZERO, clampf(fixed_delta * KNOCKBACK_RESET, 0.0, 1.0)): Vector3.lerp van Godot zelf
                let w = clampf(a.dt * self.k.knockback_reset, 0.0, 1.0);
                let r = InnerVector3::from_outer(&Vector3::new(k.x, k.y, k.z)).lerp(Vector3::ZERO, w);
                k = V3 { x: r.x, y: r.y, z: r.z };
                if len_sq32(k) <= 1.0 {
                    k = V3::default();
                }
                o.kb = k;
            }
            let dv = o.des_vel;
            let mut vyy = self.vy.get(i) as f64;
            if self.flying.get(i) != 0 {
                vyy = dv.y as f64;
                let fk = o.fly_knock as f64;
                if fk > 0.0 {
                    vyy += fk;
                    o.fly_knock = (fk - self.k.gravity * a.dt) as f32;
                }
            }
            o.vel = v3(k.x as f64 + dv.x as f64, vyy, dv.z as f64 + k.z as f64);
            if o.can_rotate != 0 {
                let cur = fposmod(rad_to_deg(o.yaw as f64), 360.0);
                let want = fposmod(rad_to_deg(o.des_yaw as f64), 360.0);
                if (want - cur).abs() > 8.0 {
                    let w = clampf(a.dt * 10.0 * a.time_scale, 0.0, 1.0);
                    o.yaw = godot::global::lerp_angle(o.yaw as f64, o.des_yaw as f64, w) as f32;
                }
            }
        }
        // EnemyBehaviour.FixedUpdate: BoomerSpider ontploft op < 5 m (in GDScript)
        if self.is_spider.get(i) != 0 && (o.dist as f64) < 5.0 {
            return (FX_EXPLODE, o);
        }
        // VerifyPosition elke 5 s
        if a.now >= o.next_verify {
            o.next_verify = a.now + 5.0;
            if (self.pos.get(i).y as f64) <= a.dead_y {
                return (FX_RELEASE, o);
            }
        }
        (FX_DONE, o)
    }

    /// De lus van _enemy_fixed_update vanaf f_k: geeft slot × 4 + uitkomst terug als GDScript iets moet doen
    /// (FX_GD, FX_EXPLODE, FX_RELEASE), -1 aan het eind, of -2 - k als de kern niet verder kan (maten kloppen niet
    /// meer): dan doet GDScript de lus vanaf k zelf.
    fn fix_run(&mut self) -> i64 {
        if !self.ready {
            return -2 - self.f_k as i64;
        }
        let a = self.fa;
        while self.f_k < self.f_n {
            let k = self.f_k;
            self.f_k += 1;
            if k >= self.alive.len() {
                break;
            }
            let i = self.alive.get(k) as usize;
            if self.life.get(i) != L_ALIVE {
                continue;
            }
            let (code, o) = self.fix_one(i, &a);
            if code == FX_GD {
                return (i as i64) * 4 + FX_GD;
            }
            self.fix_store(i, &o);
            if code != FX_DONE {
                return (i as i64) * 4 + code;
            }
        }
        self.f_k = self.f_n;
        -1
    }
}

impl MbEnemyCore {
    // -----------------------------------------------------------------------------------------------------------------
    // _frame_animations (per beeld): teleport (zakken, opkomen), oplossen, wegzakken

    fn fr_load(&self, i: usize) -> FrOut {
        FrOut {
            tp_t: self.tp_t.get(i),
            sink: self.sink.get(i),
            tp_phase: self.tp_phase.get(i),
            state: self.state.get(i),
            life_t: self.life_t.get(i),
            dissolve: self.dissolve.get(i),
        }
    }

    fn fr_store(&mut self, i: usize, o: &FrOut) {
        self.tp_t.set(i, o.tp_t);
        self.sink.set(i, o.sink);
        self.tp_phase.set(i, o.tp_phase);
        self.state.set(i, o.state);
        self.life_t.set(i, o.life_t);
        self.dissolve.set(i, o.dissolve);
    }

    /// slot_to_id: (gen[s] << SLOT_BITS) | s
    #[inline(always)]
    fn slot_id(&self, i: usize) -> i32 {
        (((self.slot_gen.get(i) as i64) << self.k.slot_bits) | i as i64) as i32
    }

    /// _sphere_hits: levend, niet aan het teleporteren, en de capsule (midden pos + cc_y, halve as max(0, h/2 - r))
    /// raakt de bol (c, r).
    #[inline(always)]
    fn sphere_hits(&self, i: usize, cx: f64, cy: f64, cz: f64, r: f64) -> bool {
        if self.life.get(i) != L_ALIVE || self.state.get(i) == ST_TELEPORTING {
            return false;
        }
        let p = self.pos.get(i);
        let er = self.radius.get(i) as f64;
        let half = maxf(0.0, self.height.get(i) as f64 * 0.5 - er);
        let ey = p.y as f64 + self.cc_y.get(i) as f64;
        let y = clampf(cy, ey - half, ey + half);
        let dx = cx - p.x as f64;
        let dy = cy - y;
        let dz = cz - p.z as f64;
        let rr = r + er;
        dx * dx + dy * dy + dz * dz <= rr * rr
    }

    /// Het opkomen (na het zakken of na een spawn): tp_t omhoog, sink van dh naar 0, aan het eind state Default.
    fn fr_rise(o: &mut FrOut, inc: f32, dh: f64) {
        if (o.tp_t as f64) < 1.0 {
            let tr = (inc as f64 + o.tp_t as f64) as f32;
            o.tp_t = tr;
            o.sink = (dh + (0.0 - dh) * in_out_quad(minf(tr as f64, 1.0))) as f32;
        } else {
            o.sink = 0.0;
            o.tp_phase = 0;
            o.state = ST_DEFAULT;
        }
    }

    /// inc = U.f32(U.f32(dt) / maxf(tp_time, 0.0001)) en dh = -1.25 × height van vijand i.
    fn fr_inc(&self, i: usize, dt: f64) -> (f32, f64) {
        let inc = (((dt as f32) as f64) / maxf(self.tp_time.get(i) as f64, 0.0001)) as f32;
        (inc, -1.25 * self.height.get(i) as f64)
    }

    /// De stap van _frame_animations voor vijand i. after_arrive: verder na _teleport_arrive (GDScript) met het
    /// opkomen in dezelfde stap. (uitkomst, nieuwe velden); FR_ARRIVE en FR_SPIDER schrijven niets.
    fn fr_one(&self, i: usize, dt: f64, after_arrive: bool) -> (i64, FrOut) {
        let mut o = self.fr_load(i);
        let lf = self.life.get(i);
        if lf == L_ALIVE {
            let ph = o.tp_phase;
            if ph == 0 && !after_arrive {
                return (FX_DONE, o);
            }
            let (inc, dh) = self.fr_inc(i, dt);
            if ph == 1 && !after_arrive {
                if (o.tp_t as f64) < 1.0 {
                    let ts = (inc as f64 + o.tp_t as f64) as f32;
                    o.tp_t = ts;
                    o.sink = (dh * in_out_quad(minf(ts as f64, 1.0))) as f32;
                    return (FX_DONE, o);
                }
                return (FR_ARRIVE, o);
            }
            Self::fr_rise(&mut o, inc, dh);
        } else if lf == L_DYING {
            let td = o.life_t as f64 + dt;
            o.life_t = td as f32;
            o.dissolve = clampf(td / self.k.dissolve_time, 0.0, 1.0) as f32;
            if td >= self.k.dissolve_time {
                return (FR_RELEASE, o);
            }
        } else if lf == L_DESPAWN {
            let ts = o.life_t as f64 + dt;
            o.life_t = ts as f32;
            o.sink = (-(self.height.get(i) as f64) * clampf(ts / self.k.despawn_sink_time, 0.0, 1.0)) as f32;
            if ts >= self.k.despawn_sink_time {
                return (FR_RELEASE, o);
            }
        } else if lf == L_EXPLODE {
            return (FR_SPIDER, o);
        }
        (FX_DONE, o)
    }

    /// De lus van _frame_animations vanaf fr_k: slot × 4 + uitkomst als GDScript iets moet doen, -1 aan het eind,
    /// -2 - k als de kern niet verder kan (dan doet GDScript de lus vanaf k).
    fn fr_run(&mut self) -> i64 {
        if !self.ready {
            return -2 - self.fr_k as i64;
        }
        let dt = self.fr_dt;
        while self.fr_k < self.fr_n {
            let k = self.fr_k;
            if k >= self.alive.len() {
                break;
            }
            let i = self.alive.get(k) as usize;
            let after = self.fr_after;
            self.fr_after = false;
            let (code, o) = self.fr_one(i, dt, after);
            if code == FR_ARRIVE {
                self.fr_after = true; // dezelfde vijand nog eens, na _teleport_arrive
                return (i as i64) * 4 + FR_ARRIVE;
            }
            self.fr_k += 1;
            if code == FR_SPIDER {
                return (i as i64) * 4 + FR_SPIDER;
            }
            self.fr_store(i, &o);
            if code == FR_RELEASE {
                return (i as i64) * 4 + FR_RELEASE;
            }
        }
        self.fr_k = self.fr_n;
        -1
    }
}

fn get_f(d: &Dictionary<Variant, Variant>, key: &str, ok: &mut bool) -> f64 {
    match d.get(key) {
        Some(v) => match v.get_type() {
            VariantType::FLOAT => v.to::<f64>(),
            VariantType::INT => v.to::<i64>() as f64,
            _ => {
                *ok = false;
                0.0
            }
        },
        None => {
            *ok = false;
            0.0
        }
    }
}

fn gv(v: V3) -> Vector3 {
    Vector3::new(v.x, v.y, v.z)
}
fn rv(v: Vector3) -> V3 {
    V3 { x: v.x, y: v.y, z: v.z }
}

/// Eerste verschil tussen twee FixOut-velden (bits), voor --rust-check.
fn fix_diff(r: &FixOut, g: &FixOut) -> String {
    let mut s = String::new();
    macro_rules! cmp {
        ($f:ident, $bits:expr) => {
            if $bits(r.$f) != $bits(g.$f) {
                s.push_str(&format!(" {}: rust={:?} gd={:?}", stringify!($f), r.$f, g.$f));
            }
        };
    }
    let b64 = |x: f64| x.to_bits();
    let b32 = |x: f32| x.to_bits();
    let bv = |v: V3| (v.x.to_bits(), v.y.to_bits(), v.z.to_bits());
    let bu = |x: u8| x;
    cmp!(next_tp_check, b64);
    cmp!(next_step, b64);
    cmp!(dist, b32);
    cmp!(des_vel, bv);
    cmp!(des_yaw, b32);
    cmp!(can_rotate, bu);
    cmp!(stored_speed, b32);
    cmp!(next_speed, b64);
    cmp!(kb, bv);
    cmp!(fly_knock, b32);
    cmp!(vel, bv);
    cmp!(yaw, b32);
    cmp!(next_verify, b64);
    s
}

#[godot_api]
impl MbEnemyCore {
    /// Versie van de kern (enemy_manager.gd controleert hem).
    #[func]
    fn version(&self) -> i64 {
        5
    }

    /// De constanten van enemy_manager.gd en de tabel cos/sin(k * 0,01), k = 0..627 (uitgerekend in GDScript, zodat
    /// de waarden precies die van Godot zijn). Geeft false als er iets ontbreekt.
    #[func]
    fn setup(&mut self, c: Dictionary<Variant, Variant>, cos_t: PackedFloat64Array, sin_t: PackedFloat64Array) -> bool {
        let mut ok = true;
        let k = Consts {
            gw: get_f(&c, "GW", &mut ok) as i64,
            cell: get_f(&c, "CELL", &mut ok),
            small_radius: get_f(&c, "SMALL_RADIUS", &mut ok),
            gravity: get_f(&c, "GRAVITY", &mut ok),
            climb_speed: get_f(&c, "CLIMB_SPEED", &mut ok),
            player_mass: get_f(&c, "PLAYER_MASS", &mut ok),
            contact_skin: get_f(&c, "CONTACT_SKIN", &mut ok),
            contact_offset: get_f(&c, "CONTACT_OFFSET", &mut ok),
            contact_offset_many: get_f(&c, "CONTACT_OFFSET_MANY", &mut ok),
            spec_reach: get_f(&c, "SPEC_REACH", &mut ok),
            max_depen: get_f(&c, "MAX_DEPENETRATION", &mut ok),
            contact_depen: get_f(&c, "CONTACT_DEPENETRATE", &mut ok),
            contact_cooldown: get_f(&c, "CONTACT_COOLDOWN", &mut ok),
            sep_full_max: get_f(&c, "SEP_FULL_MAX", &mut ok) as usize,
            pgs_pos_iterations: get_f(&c, "PGS_POS_ITERATIONS", &mut ok) as usize,
            vel_iterations_many: get_f(&c, "VEL_ITERATIONS_MANY", &mut ok) as usize,
            pair_offset: get_f(&c, "PAIR_OFFSET", &mut ok),
            knockback_reset: get_f(&c, "KNOCKBACK_RESET", &mut ok),
            db_stun: get_f(&c, "DB_STUN", &mut ok) as i32,
            db_freeze: get_f(&c, "DB_FREEZE", &mut ok) as i32,
            flag_challenge: get_f(&c, "FLAG_CHALLENGE", &mut ok) as i32,
            obj_mask: get_f(&c, "MASK_OBJECT", &mut ok) as u32,
            obj_iterations: get_f(&c, "OBJ_ITERATIONS", &mut ok) as usize,
            obj_max_results: get_f(&c, "OBJ_MAX_RESULTS", &mut ok) as i32,
            dissolve_time: get_f(&c, "DISSOLVE_TIME", &mut ok),
            despawn_sink_time: get_f(&c, "DESPAWN_SINK_TIME", &mut ok),
            slot_bits: get_f(&c, "SLOT_BITS", &mut ok) as i64,
        };
        self.k = k;
        self.cos_t = cos_t.as_slice().to_vec();
        self.sin_t = sin_t.as_slice().to_vec();
        self.query = None;
        ok && self.cos_t.len() >= 628 && self.sin_t.len() >= 628 && (1..=24).contains(&self.k.slot_bits)
    }

    /// Per soort (EnemyTypes.types[idx]): speed, tp_cooldown en of het de GhostKing is (vaste snelheid). Eén keer.
    #[func]
    fn setup_types(
        &mut self,
        speed: PackedFloat64Array,
        tp_cooldown: PackedFloat64Array,
        ghost_king: PackedByteArray,
    ) -> bool {
        let n = speed.len();
        if tp_cooldown.len() != n || ghost_king.len() != n {
            self.t_speed.clear();
            return false;
        }
        self.t_speed = speed.as_slice().to_vec();
        self.t_tp_cooldown = tp_cooldown.as_slice().to_vec();
        self.t_ghost_king = ghost_king.as_slice().to_vec();
        true
    }

    /// De arrays van EnemyManager (volgorde zie enemy_manager.gd `_rs_arrays`), met de maat-teller van GDScript.
    /// false = maten kloppen niet.
    #[func]
    fn bind(&mut self, a: VarArray, gen: i64) -> bool {
        if a.len() != N_ARRAYS {
            self.ready = false;
            self.bound = false;
            return false;
        }
        let g = |k: usize| a.at(k);
        self.alive = Shared::new(g(0));
        self.life = Shared::new(g(1));
        self.state = Shared::new(g(2));
        self.pos = Shared::new(g(3));
        self.prev_pos = Shared::new(g(4));
        self.vel = Shared::new(g(5));
        self.vy = Shared::new(g(6));
        self.root_off = Shared::new(g(7));
        self.cc_y = Shared::new(g(8));
        self.radius = Shared::new(g(9));
        self.height = Shared::new(g(10));
        self.mass = Shared::new(g(11));
        self.flying = Shared::new(g(12));
        self.climbing = Shared::new(g(13));
        self.next_climb = Shared::new(g(14));
        self.random_offset = Shared::new(g(15));
        self.on_obj = Shared::new(g(16));
        self.contact_seen = Shared::new(g(17));
        self.contact_next = Shared::new(g(18));
        self.sep_x = Shared::new(g(19));
        self.sep_z = Shared::new(g(20));
        self.vc_x = Shared::new(g(21));
        self.vc_z = Shared::new(g(22));
        self.vc_t = Shared::new(g(23));
        self.cell_head = Shared::new(g(24));
        self.cell_next = Shared::new(g(25));
        self.cell_rmax = Shared::new(g(26));
        self.rq_i = Shared::new(g(27));
        self.rq_c = Shared::new(g(28));
        self.rq_cap = Shared::new(g(29));
        self.rq_cnt = Shared::new(g(30));
        self.rq_push = Shared::new(g(31));
        self.rq_up = Shared::new(g(32));
        self.rq_down = Shared::new(g(33));
        self.next_tp_check = Shared::new(g(34));
        self.tp_interval = Shared::new(g(35));
        self.hp = Shared::new(g(36));
        self.tp_threshold = Shared::new(g(37));
        self.last_tp_time = Shared::new(g(38));
        self.despawn_at = Shared::new(g(39));
        self.sucked = Shared::new(g(40));
        self.next_step = Shared::new(g(41));
        self.dist = Shared::new(g(42));
        self.offset_bias = Shared::new(g(43));
        self.stored_speed = Shared::new(g(44));
        self.next_speed = Shared::new(g(45));
        self.speed_mult = Shared::new(g(46));
        self.min_stay = Shared::new(g(47));
        self.max_stay = Shared::new(g(48));
        self.flags = Shared::new(g(49));
        self.debuff_mask = Shared::new(g(50));
        self.des_vel = Shared::new(g(51));
        self.des_yaw = Shared::new(g(52));
        self.can_rotate = Shared::new(g(53));
        self.kb = Shared::new(g(54));
        self.fly_knock = Shared::new(g(55));
        self.yaw = Shared::new(g(56));
        self.is_spider = Shared::new(g(57));
        self.next_verify = Shared::new(g(58));
        self.has_queue = Shared::new(g(59));
        self.allow_attacks = Shared::new(g(60));
        self.runs = Shared::new(g(61));
        self.tidx = Shared::new(g(62));
        self.has_ctrl = Shared::new(g(63));
        self.obj_shape_id = Shared::new(g(64));
        self.tp_phase = Shared::new(g(65));
        self.tp_time = Shared::new(g(66));
        self.tp_t = Shared::new(g(67));
        self.sink = Shared::new(g(68));
        self.life_t = Shared::new(g(69));
        self.dissolve = Shared::new(g(70));
        self.slot_gen = Shared::new(g(71));
        self.grid_ok = false;
        self.gen = gen;
        self.bound = true;
        self.ready = self.check();
        if self.ready {
            self.alloc();
        }
        self.ready
    }

    /// Begin van een tik (na bind): wijst elke array nog naar zijn eigen buffer (geen copy-on-write of duplicate()
    /// sinds de vorige tik)? Anders die array opnieuw. alive altijd opnieuw. false = de kern kan deze tik niet (dan
    /// GDScript).
    #[func]
    fn prepare(&mut self, gen: i64) -> bool {
        if !self.bound {
            return false;
        }
        each_array!(self, revalidate);
        self.alive.refresh();
        self.gen = gen;
        self.ready = self.check();
        self.ready
    }

    /// Begin van _frame_animations (per beeld, ook zonder vaste stap): alleen de arrays die het gebruikt nakijken.
    #[func]
    fn prepare_frame(&mut self, gen: i64) -> bool {
        if !self.bound {
            return false;
        }
        self.life.revalidate();
        self.state.revalidate();
        self.height.revalidate();
        self.tp_phase.revalidate();
        self.tp_time.revalidate();
        self.tp_t.revalidate();
        self.sink.revalidate();
        self.life_t.revalidate();
        self.dissolve.revalidate();
        self.alive.refresh();
        self.gen = gen;
        self.ready = self.check();
        self.ready
    }

    /// _frame_animations(dt) voor alle vijanden (zie fr_run): slot × 4 + uitkomst (0: _teleport_arrive, dan
    /// frame_next voor dezelfde vijand; 1: _spider_frame; 2: _pending_release.append), -1 = klaar.
    #[func]
    fn frame_begin(&mut self, gen: i64, dt: f64) -> i64 {
        self.sync(gen);
        self.fr_dt = dt;
        self.fr_k = 0;
        self.fr_n = self.alive.len();
        self.fr_after = false;
        self.fr_run()
    }

    #[func]
    fn frame_next(&mut self, gen: i64) -> i64 {
        self.sync(gen);
        self.fr_run()
    }

    /// --rust-check: wat de kern in _frame_animations voor vijand i zou doen (niets schrijven); een teleport-aankomst
    /// rekent hij na zoals _teleport_arrive (tp_phase 2, tp_t 0) en dan het opkomen. Daarna frame_probe_check.
    #[func]
    fn frame_probe(&mut self, gen: i64, i: i64, dt: f64) -> i64 {
        self.sync(gen);
        self.frp_i = -1;
        if !self.ready || i < 0 || i as usize >= self.n {
            return -2;
        }
        let iu = i as usize;
        let (code, mut o) = self.fr_one(iu, dt, false);
        if code == FR_ARRIVE {
            // _teleport_arrive: tp_phase 2, tp_t 0, sink -1,25 × hoogte; dan het opkomen in dezelfde stap
            let (inc, dh) = self.fr_inc(iu, dt);
            o.tp_phase = 2;
            o.tp_t = 0.0;
            o.sink = dh as f32;
            Self::fr_rise(&mut o, inc, dh);
        }
        self.frp_i = i;
        self.frp_code = code;
        self.frp_out = o;
        code
    }

    /// --rust-check: na de GDScript-stap van vijand i in _frame_animations. released = hij staat achteraan in
    /// _pending_release. "" = gelijk (een ontploffende BoomerSpider wordt overgeslagen).
    #[func]
    fn frame_probe_check(&mut self, gen: i64, i: i64, released: bool) -> GString {
        self.sync(gen);
        if self.frp_i != i || !self.ready {
            return GString::from("probe ontbreekt");
        }
        self.frp_i = -1;
        if self.frp_code == FR_SPIDER {
            return GString::new();
        }
        let mut s = String::new();
        if released != (self.frp_code == FR_RELEASE) {
            s.push_str(&format!(" vrijgegeven: rust={} gd={}", self.frp_code == FR_RELEASE, released));
        }
        let g = self.fr_load(i as usize);
        let r = self.frp_out;
        if r.tp_t.to_bits() != g.tp_t.to_bits() {
            s.push_str(&format!(" tp_t: rust={:?} gd={:?}", r.tp_t, g.tp_t));
        }
        if r.sink.to_bits() != g.sink.to_bits() {
            s.push_str(&format!(" sink: rust={:?} gd={:?}", r.sink, g.sink));
        }
        if r.tp_phase != g.tp_phase {
            s.push_str(&format!(" tp_phase: rust={} gd={}", r.tp_phase, g.tp_phase));
        }
        if r.state != g.state {
            s.push_str(&format!(" state: rust={} gd={}", r.state, g.state));
        }
        if r.life_t.to_bits() != g.life_t.to_bits() {
            s.push_str(&format!(" life_t: rust={:?} gd={:?}", r.life_t, g.life_t));
        }
        if r.dissolve.to_bits() != g.dissolve.to_bits() {
            s.push_str(&format!(" dissolve: rust={:?} gd={:?}", r.dissolve, g.dissolve));
        }
        GString::from(s.as_str())
    }

    /// Geen kaart: grond 0.
    #[func]
    fn ground_zero(&mut self) {
        self.ground = Some(Ground::Zero);
    }

    /// MapGrid (map.gd), zoals EnemyManager._gh.
    #[func]
    fn ground_tiles(
        &mut self,
        n: i64,
        w: i64,
        th: i64,
        sc: i64,
        c0: f64,
        tile_h: PackedInt32Array,
        dir_x: PackedInt32Array,
        dir_z: PackedInt32Array,
    ) -> bool {
        let nn = (n * n) as usize;
        if n <= 0 || w == 0 || tile_h.len() < nn || dir_x.len() < nn || dir_z.len() < nn {
            self.ground = None;
            return false;
        }
        self.ground = Some(Ground::Tiles {
            n,
            w,
            th,
            sc,
            c0,
            tile_h: tile_h.as_slice().to_vec(),
            dir_x: dir_x.as_slice().to_vec(),
            dir_z: dir_z.as_slice().to_vec(),
        });
        true
    }

    /// Hoogteveld van final_boss_map.gd (n punten per zijde, oorsprong, celgrootte, hoogtes; NAN = geen terrein).
    #[func]
    fn ground_heights(&mut self, n: i64, origin: Vector2, cell: f64, h: PackedFloat32Array) -> bool {
        if n < 0 || (n > 0 && h.len() < (n * n) as usize) || cell == 0.0 {
            self.ground = None;
            return false;
        }
        self.ground = Some(Ground::Heights { n, ox: origin.x, oz: origin.y, cell, h: h.as_slice().to_vec() });
        true
    }

    /// test_map.gd: vlak, NAN buiten |x| of |z| > half, plateaus (Rect2: x, z, breedte, diepte) met hun hoogte.
    #[func]
    fn ground_rects(&mut self, half: f64, rects: PackedFloat32Array, heights: PackedFloat64Array) -> bool {
        let r = rects.as_slice();
        let h = heights.as_slice();
        if r.len() != h.len() * 4 {
            self.ground = None;
            return false;
        }
        self.ground = Some(Ground::Rects {
            half,
            rects: r.chunks(4).map(|c| [c[0], c[1], c[2], c[3]]).collect(),
            hs: h.to_vec(),
        });
        true
    }

    /// Ground voor een test: dezelfde functie als de kern gebruikt.
    #[func]
    fn ground_at(&self, x: f64, z: f64) -> f64 {
        self.gh(x, z)
    }

    /// _enemy_fixed_update voor alle levende vijanden (de lus van _physics_process, frozen: _frozen_update), met wat
    /// voor alle vijanden deze tik gelijk is. Geeft slot × 4 + uitkomst als GDScript iets moet doen (0: de hele stap,
    /// 1: _spider_explode, 2: _pending_release.append), dan fixed_next; -1 = klaar.
    #[func]
    fn fixed_begin(
        &mut self,
        gen: i64,
        now: f64,
        dt: f64,
        frozen: bool,
        pc: Vector3,
        speed_factor: f64,
        max_speed: f64,
        dead_y: f64,
        has_player: bool,
        time_scale: f64,
        final_swarm_timer: f64,
    ) -> i64 {
        self.sync(gen);
        self.fa = FixArgs {
            now,
            dt,
            frozen,
            pc: rv(pc),
            speed_factor,
            max_speed,
            dead_y,
            has_player,
            time_scale,
            final_swarm_timer,
        };
        self.f_k = 0;
        self.f_n = self.alive.len();
        self.fix_run()
    }

    /// Verder na wat GDScript deed (zie fixed_begin). time_scale en final_swarm_timer opnieuw (GDScript leest ze per
    /// vijand).
    #[func]
    fn fixed_next(&mut self, gen: i64, time_scale: f64, final_swarm_timer: f64) -> i64 {
        self.sync(gen);
        self.fa.time_scale = time_scale;
        self.fa.final_swarm_timer = final_swarm_timer;
        self.fix_run()
    }

    /// --rust-check: wat de kern voor vijand i zou doen (niets schrijven), vóór GDScript de stap echt doet; daarna
    /// fixed_probe_check. De gedeelde waarden zoals bij fixed_begin.
    #[func]
    fn fixed_probe(
        &mut self,
        gen: i64,
        i: i64,
        now: f64,
        dt: f64,
        frozen: bool,
        pc: Vector3,
        speed_factor: f64,
        max_speed: f64,
        dead_y: f64,
        has_player: bool,
        time_scale: f64,
        final_swarm_timer: f64,
    ) -> i64 {
        self.sync(gen);
        self.probe_i = -1;
        if !self.ready || i < 0 || i as usize >= self.n {
            return -2;
        }
        let a = FixArgs {
            now,
            dt,
            frozen,
            pc: rv(pc),
            speed_factor,
            max_speed,
            dead_y,
            has_player,
            time_scale,
            final_swarm_timer,
        };
        let (code, o) = self.fix_one(i as usize, &a);
        self.probe_i = i;
        self.probe_code = code;
        self.probe_out = o;
        code
    }

    /// --rust-check: na de GDScript-stap van vijand i: zelfde velden als de kern zou schrijven? exploded = de vijand
    /// ontplofte (L_EXPLODE), released = hij staat achteraan in _pending_release. "" = gelijk.
    #[func]
    fn fixed_probe_check(&mut self, gen: i64, i: i64, exploded: bool, released: bool) -> GString {
        self.sync(gen);
        if self.probe_i != i || !self.ready {
            return GString::from("probe ontbreekt");
        }
        self.probe_i = -1;
        let code = self.probe_code;
        if code == FX_GD {
            return GString::new();
        }
        let mut s = String::new();
        if exploded != (code == FX_EXPLODE) {
            s.push_str(&format!(" ontploft: rust={} gd={}", code == FX_EXPLODE, exploded));
        }
        if released != (code == FX_RELEASE) {
            s.push_str(&format!(" vrijgegeven: rust={} gd={}", code == FX_RELEASE, released));
        }
        let mut g = self.fix_load(i as usize);
        let mut r = self.probe_out;
        if code == FX_EXPLODE {
            // _spider_explode -> _enemy_died zet vel op 0 (in beide wegen na de beweging)
            g.vel = V3::default();
            r.vel = V3::default();
        }
        s.push_str(&fix_diff(&r, &g));
        GString::from(s.as_str())
    }

    /// _hold_still
    #[func]
    fn hold_still(&mut self, gen: i64) {
        self.sync(gen);
        if !self.ready {
            return;
        }
        for k in 0..self.alive.len() {
            let i = self.alive.get(k) as usize;
            self.prev_pos.set(i, self.pos.get(i));
        }
    }

    /// _integrate, deel 1 (zie integrate_a_impl). Geeft het aantal vijanden dat climb_hit nodig heeft (in _rq_i): dan
    /// zet GDScript climbing[i] en roept integrate_rest aan. 0 = de kern deed ook de rest al (integrate_c, de
    /// vormvragen aan `space` en integrate_e). space null = geen objecten.
    #[func]
    fn integrate(
        &mut self,
        gen: i64,
        dt: f64,
        now: f64,
        sep_tick: i64,
        space: Option<Gd<PhysicsDirectSpaceState3D>>,
    ) -> i64 {
        self.sync(gen);
        let nclimb = self.integrate_a_impl(dt, now, sep_tick);
        self.space = space;
        if nclimb > 0 {
            return nclimb;
        }
        self.integrate_rest_impl(dt);
        0
    }

    /// Na de climb_hit-vragen van GDScript: integrate_c, de vormvragen en integrate_e.
    #[func]
    fn integrate_rest(&mut self, gen: i64, dt: f64) {
        self.sync(gen);
        self.integrate_rest_impl(dt);
    }

    /// _integrate, deel 1 met de vormvragen in GDScript (resolve_list; alleen om te vergelijken: -- --rs-gd-resolve).
    #[func]
    fn integrate_a(&mut self, gen: i64, dt: f64, now: f64, sep_tick: i64) -> i64 {
        self.sync(gen);
        self.space = None;
        self.integrate_a_impl(dt, now, sep_tick)
    }

    /// _integrate, deel 2 (zie integrate_c_impl).
    #[func]
    fn integrate_c(&mut self, gen: i64, dt: f64) -> i64 {
        self.sync(gen);
        self.integrate_c_impl(dt)
    }

    /// _integrate, deel 3 (zie integrate_e_impl).
    #[func]
    fn integrate_e(&mut self, gen: i64, contacts: bool) {
        self.sync(gen);
        self.integrate_e_impl(contacts);
    }

    /// Het raster van de obstakels voor de volgende integrate-stap (versie 4; enemy_obstacles.gd og_cnt, og_box, og_par =
    /// ox, oz, cel, w, h, oneindig, check, pad). Klopt er iets niet, dan geen raster (elke vraag gaat naar Jolt).
    #[func]
    fn obst_grid(&mut self, cnt: PackedInt32Array, boxes: PackedFloat32Array, par: PackedFloat64Array) {
        self.og = None;
        let p = par.as_slice();
        if p.len() < 8 {
            return;
        }
        let w = p[3] as i64;
        let h = p[4] as i64;
        if w < 1 || h < 1 || !(p[2] > 0.0) || cnt.len() != (w * h) as usize || boxes.len() != (w * h * 4) as usize {
            return;
        }
        let cp = cnt.as_slice().as_ptr();
        let bp = boxes.as_slice().as_ptr();
        self.og = Some(OGrid {
            _cnt: cnt,
            _boxes: boxes,
            cnt: cp,
            boxes: bp,
            ox: p[0],
            oz: p[1],
            cs: p[2],
            w,
            h,
            inf: p[5] > 0.0,
            check: p[6] > 0.0,
            pad: p[7],
        });
    }

    /// Tellers van het raster sinds het begin: [vragen aan Jolt, overgeslagen, (check) zou overslaan, (check) daarvan
    /// gemist, klimvragen overgeslagen].
    #[func]
    fn obst_counts(&self) -> PackedInt64Array {
        PackedInt64Array::from(&self.og_n[..])
    }

    /// enemy_obstacles.gd _og_watch_build: de bewaakte lichamen (bodies, Array van CollisionObject3D) en hun stand bij het
    /// inschrijven in refs = per lichaam [oorsprong x, y, z, |basis|², speling², n eigenaars, dan per eigenaar zijn id en 12
    /// getallen van zijn transform (basis.x, basis.y, basis.z, origin)]. Eén keer als de lijst verandert; obst_watch_tick
    /// gebruikt ze elke tik zonder het lichaam opnieuw op te zoeken (instance-id + type-controle kostte ~1,5 µs per lichaam).
    #[func]
    fn obst_watch_set(&mut self, bodies: VarArray, refs: PackedFloat64Array) {
        self.og_wb.clear();
        for v in bodies.iter_shared() {
            self.og_wb.push(v.try_to::<Gd<CollisionObject3D>>().ok());
        }
        self.og_wr.clear();
        self.og_wr.extend_from_slice(refs.as_slice());
    }

    /// enemy_obstacles.gd _og_check_watch, de nakijk-ronde over de lijst van obst_watch_set. Geeft de indexen van wie
    /// opnieuw moet: weg, de oorsprong verder dan de speling, de basis groter, of een andere transform van een botsvorm.
    /// Alleen lezen.
    #[func]
    fn obst_watch_tick(&self) -> PackedInt32Array {
        let mut out = PackedInt32Array::new();
        let r = &self.og_wr[..];
        let mut j = 0usize;
        for (k, b) in self.og_wb.iter().enumerate() {
            if j + 6 > r.len() {
                out.push(k as i32);
                continue;
            }
            let next = j + 6 + r[j + 5] as usize * 13;
            let ok = next <= r.len() && matches!(b, Some(g) if g.is_instance_valid());
            if !ok || Self::og_watch_moved(b.as_ref().unwrap(), &r[j..next]) {
                out.push(k as i32);
            }
            j = next;
        }
        out
    }

    /// Een bewaakt lichaam tegen zijn stand bij het inschrijven (r: zijn deel van refs, zie obst_watch_set).
    fn og_watch_moved(body: &Gd<CollisionObject3D>, r: &[f64]) -> bool {
        let g = body.get_global_transform();
        let (o, ax, ay, az) = (g.origin, g.basis.col_a(), g.basis.col_b(), g.basis.col_c());
        let (dx, dy, dz) = (o.x as f64 - r[0], o.y as f64 - r[1], o.z as f64 - r[2]);
        let sq = |v: Vector3| v.x as f64 * v.x as f64 + v.y as f64 * v.y as f64 + v.z as f64 * v.z as f64;
        if dx * dx + dy * dy + dz * dz > r[4] || sq(ax) + sq(ay) + sq(az) > r[3] {
            return true;
        }
        let mut q = 6;
        while q + 13 <= r.len() {
            let t = body.shape_owner_get_transform(r[q] as u32);
            let v = [t.basis.col_a(), t.basis.col_b(), t.basis.col_c(), t.origin];
            for (m, c) in v.iter().enumerate() {
                let b = q + 1 + m * 3;
                if c.x as f64 != r[b] || c.y as f64 != r[b + 1] || c.z as f64 != r[b + 2] {
                    return true;
                }
            }
            q += 13;
        }
        false
    }

    /// _build_grid (grid_ox/grid_oz rekent GDScript uit). prev_occ = occupied van de vorige _build_grid (van GDScript of
    /// van de kern): alleen die cellen staan in cell_head niet op -1, dus alleen die leegmaken (zelfde uitkomst als
    /// fill(-1) over alle cellen). Daarna occupied(), far_list(), big_list().
    #[func]
    fn build_grid(&mut self, gen: i64, ox: f64, oz: f64, frozen: bool, prev_occ: PackedInt32Array) {
        self.sync(gen);
        self.occupied.clear();
        self.far_list.clear();
        self.big_list.clear();
        self.grid_ox = ox;
        self.grid_oz = oz;
        self.grid_ok = false;
        if !self.ready {
            self.grid_full = true;
            return;
        }
        let ncell = self.cell_head.len();
        if self.grid_full {
            self.cell_head.slice_mut().fill(-1);
            self.grid_full = false;
        } else {
            let head = self.cell_head.slice_mut();
            for &c in prev_occ.as_slice() {
                if c >= 0 && (c as usize) < ncell {
                    head[c as usize] = -1;
                }
            }
        }
        let gw = self.k.gw;
        let cell = self.k.cell;
        let small = self.k.small_radius;
        for k in 0..self.alive.len() {
            let i = self.alive.get(k) as usize;
            let st = self.state.get(i);
            if self.life.get(i) != L_ALIVE || st == ST_TELEPORTING {
                continue;
            }
            let p = self.pos.get(i);
            self.px[i] = p.x;
            self.pz[i] = p.z;
            self.py[i] = (p.y as f64 + self.cc_y.get(i) as f64) as f32;
            self.hh[i] = (self.height.get(i) as f64 * 0.5) as f32;
            self.kin[i] = if st == ST_IDLE || frozen { 1 } else { 0 };
            let r = self.radius.get(i);
            if r as f64 > small {
                self.big_list.push(i as i32);
                continue;
            }
            let cx = gd_int(((p.x as f64 - ox) / cell).floor());
            let cz = gd_int(((p.z as f64 - oz) / cell).floor());
            if cx < 0 || cz < 0 || cx >= gw || cz >= gw {
                self.far_list.push(i as i32);
                continue;
            }
            let c = (cz * gw + cx) as usize;
            let h = self.cell_head.get(c);
            if h < 0 {
                self.occupied.push(c as i32);
                self.cell_rmax.set(c, r);
            } else if r > self.cell_rmax.get(c) {
                self.cell_rmax.set(c, r);
            }
            self.cell_next.set(i, h);
            self.cell_head.set(c, i as i32);
        }
        self.grid_ok = true;
        self.v5_after_grid();
    }

    /// query_sphere van enemy_manager.gd (met _sphere_hits): alle vijanden waarvan de capsule de bol raakt, als ids, in
    /// dezelfde volgorde (cellen z dan x en elke cel als lijst, dan far_list, dan big_list), op het raster van de laatste
    /// build_grid. Alleen lezen. [-1] = de kern kan niet (dan rekent GDScript).
    #[func]
    fn query_sphere(&mut self, gen: i64, center: Vector3, r: f64) -> PackedInt32Array {
        self.sync(gen);
        // de vraag komt van buiten de vaste stap (wapens, items): de arrays die hij leest nakijken
        let moved = self.life.revalidate()
            | self.state.revalidate()
            | self.pos.revalidate()
            | self.height.revalidate()
            | self.radius.revalidate()
            | self.cc_y.revalidate()
            | self.cell_head.revalidate()
            | self.cell_next.revalidate()
            | self.slot_gen.revalidate();
        if moved {
            self.ready = self.bound && self.check();
        }
        if !self.ready || !self.grid_ok {
            return PackedInt32Array::from(&[-1i32][..]);
        }
        let mut out: Vec<i32> = Vec::new();
        // de lus staat sinds versie 5 in proj.rs (qs_fill): Combat.scan en de projectiel-veeg gebruiken hem ook
        self.qs_fill(center.x as f64, center.y as f64, center.z as f64, r, &mut out);
        PackedInt32Array::from(out.as_slice())
    }

    #[func]
    fn occupied(&self) -> PackedInt32Array {
        PackedInt32Array::from(self.occupied.as_slice())
    }
    #[func]
    fn far_list(&self) -> PackedInt32Array {
        PackedInt32Array::from(self.far_list.as_slice())
    }
    #[func]
    fn big_list(&self) -> PackedInt32Array {
        PackedInt32Array::from(self.big_list.as_slice())
    }
    /// Aantal vijanden in far_list + big_list (0: GDScript hoeft ze niet op te halen).
    #[func]
    fn extra_count(&self) -> i64 {
        (self.far_list.len() + self.big_list.len()) as i64
    }

    /// _separate (GDScript heeft _sep_parity en _sep_tick al opgehoogd). Geeft resolve_count.
    #[func]
    fn separate(&mut self, gen: i64, sep_tick: i64, parity: i64, dt: f64) -> i64 {
        self.sync(gen);
        self.pairs.clear();
        self.vpairs.clear();
        self.vnorm.clear();
        self.vallow.clear();
        self.vallow_v.clear();
        self.vlam.clear();
        if !self.ready {
            return 0;
        }
        let gw = self.k.gw;
        let gwu = gw as usize;
        let cell = self.k.cell;
        let small = self.k.small_radius;
        let sep_step: usize = if self.alive.len() <= self.k.sep_full_max { 1 } else { 2 };
        let immediate = sep_step == 1;
        let reach = if immediate { self.k.spec_reach } else { 0.0 };
        let ox = self.grid_ox;
        let oz = self.grid_oz;
        {
            let px = &self.px;
            let pz = &self.pz;
            let rad = self.radius.slice();
            let nxt = self.cell_next.slice();
            let head = self.cell_head.slice();
            let rm = self.cell_rmax.slice();
            let pairs = &mut self.pairs;
            let start = if sep_step == 1 { 0 } else { parity as usize };
            let mut oi = start;
            while oi < self.occupied.len() {
                let c = self.occupied[oi] as usize;
                oi += sep_step;
                let cx = c % gwu;
                let cz = c / gwu;
                let right = cx + 1 < gwu;
                let down = cz + 1 < gwu;
                let left = cx > 0;
                let ex = ox + (cx as i64 + 1) as f64 * cell;
                let wx = ex - cell;
                let ez = oz + (cz as i64 + 1) as f64 * cell;
                let mut i = head[c];
                while i >= 0 {
                    let iu = i as usize;
                    let xi = px[iu] as f64;
                    let zi = pz[iu] as f64;
                    let ri = rad[iu] as f64;
                    let mut j = nxt[iu];
                    while j >= 0 {
                        let ju = j as usize;
                        let dx = px[ju] as f64 - xi;
                        let dz = pz[ju] as f64 - zi;
                        let rs = ri + rad[ju] as f64 + reach;
                        if dx * dx + dz * dz < rs * rs {
                            pairs.push(i);
                            pairs.push(j);
                        }
                        j = nxt[ju];
                    }
                    let gx = ex - xi;
                    if right && gx < ri + rm[c + 1] as f64 + reach {
                        j = head[c + 1];
                        while j >= 0 {
                            let ju = j as usize;
                            let dx = px[ju] as f64 - xi;
                            let dz = pz[ju] as f64 - zi;
                            let rs = ri + rad[ju] as f64 + reach;
                            if dx * dx + dz * dz < rs * rs {
                                pairs.push(i);
                                pairs.push(j);
                            }
                            j = nxt[ju];
                        }
                    }
                    if down {
                        let base = c + gwu;
                        let gz = ez - zi;
                        if left {
                            let gl = xi - wx;
                            let rl = ri + rm[base - 1] as f64 + reach;
                            if gl * gl + gz * gz < rl * rl {
                                j = head[base - 1];
                                while j >= 0 {
                                    let ju = j as usize;
                                    let dx = px[ju] as f64 - xi;
                                    let dz = pz[ju] as f64 - zi;
                                    let rs = ri + rad[ju] as f64 + reach;
                                    if dx * dx + dz * dz < rs * rs {
                                        pairs.push(i);
                                        pairs.push(j);
                                    }
                                    j = nxt[ju];
                                }
                            }
                        }
                        if gz < ri + rm[base] as f64 + reach {
                            j = head[base];
                            while j >= 0 {
                                let ju = j as usize;
                                let dx = px[ju] as f64 - xi;
                                let dz = pz[ju] as f64 - zi;
                                let rs = ri + rad[ju] as f64 + reach;
                                if dx * dx + dz * dz < rs * rs {
                                    pairs.push(i);
                                    pairs.push(j);
                                }
                                j = nxt[ju];
                            }
                        }
                        if right {
                            let rr = ri + rm[base + 1] as f64 + reach;
                            if gx * gx + gz * gz < rr * rr {
                                j = head[base + 1];
                                while j >= 0 {
                                    let ju = j as usize;
                                    let dx = px[ju] as f64 - xi;
                                    let dz = pz[ju] as f64 - zi;
                                    let rs = ri + rad[ju] as f64 + reach;
                                    if dx * dx + dz * dz < rs * rs {
                                        pairs.push(i);
                                        pairs.push(j);
                                    }
                                    j = nxt[ju];
                                }
                            }
                        }
                    }
                    i = nxt[iu];
                }
            }
            // grote vijanden tegen hun buren
            for &b in self.big_list.iter() {
                let bu = b as usize;
                let rb = rad[bu] as f64 + small + reach;
                let pxb = px[bu] as f64;
                let pzb = pz[bu] as f64;
                let bx0 = maxi(gd_int(((pxb - rb - ox) / cell).floor()), 0);
                let bx1 = mini(gd_int(((pxb + rb - ox) / cell).floor()), gw - 1);
                let bz0 = maxi(gd_int(((pzb - rb - oz) / cell).floor()), 0);
                let bz1 = mini(gd_int(((pzb + rb - oz) / cell).floor()), gw - 1);
                let mut cz2 = bz0;
                while cz2 <= bz1 {
                    let mut cx2 = bx0;
                    while cx2 <= bx1 {
                        let mut j2 = head[(cz2 * gw + cx2) as usize];
                        while j2 >= 0 {
                            let ju = j2 as usize;
                            let dx = px[ju] as f64 - pxb;
                            let dz = pz[ju] as f64 - pzb;
                            let rs = rad[bu] as f64 + rad[ju] as f64 + reach;
                            if dx * dx + dz * dz < rs * rs {
                                pairs.push(b);
                                pairs.push(j2);
                            }
                            j2 = nxt[ju];
                        }
                        cx2 += 1;
                    }
                    cz2 += 1;
                }
            }
            let nb = self.big_list.len();
            for a in 0..nb {
                for bb in a + 1..nb {
                    let ia = self.big_list[a];
                    let ib = self.big_list[bb];
                    let (au, bu) = (ia as usize, ib as usize);
                    let dx = px[bu] as f64 - px[au] as f64;
                    let dz = pz[bu] as f64 - pz[au] as f64;
                    let rs = rad[au] as f64 + rad[bu] as f64 + reach;
                    if dx * dx + dz * dz < rs * rs {
                        pairs.push(ia);
                        pairs.push(ib);
                    }
                }
            }
        }
        // overlappende paren afhandelen
        let np = self.pairs.len();
        let pair_offset = self.k.pair_offset;
        let depen = self.k.contact_depen;
        let maxd = self.k.max_depen;
        let mut q = 0;
        while q < np {
            let i3 = self.pairs[q] as usize;
            let j3 = self.pairs[q + 1] as usize;
            q += 2;
            if (self.py[i3] as f64 - self.py[j3] as f64).abs() > self.hh[i3] as f64 + self.hh[j3] as f64 {
                continue;
            }
            let ki = self.kin[i3] != 0;
            let kj = self.kin[j3] != 0;
            if ki && kj {
                continue;
            }
            let dxp = self.px[j3] as f64 - self.px[i3] as f64;
            let dzp = self.pz[j3] as f64 - self.pz[i3] as f64;
            let mut d = (dxp * dxp + dzp * dzp).sqrt();
            let nxp;
            let nzp;
            if d < 1e-4 {
                let ka = ((i3 as i64 * 7919 + j3 as i64 * 104729) % 628) as usize;
                nxp = self.cos_t[ka];
                nzp = self.sin_t[ka];
                d = 0.0;
            } else {
                nxp = dxp / d;
                nzp = dzp / d;
            }
            let pen = self.radius.get(i3) as f64 + self.radius.get(j3) as f64 - d;
            let mut allow = 0.0;
            let mut allow_v = 0.0;
            if immediate {
                let vi = self.vel.get(i3);
                let vj = self.vel.get(j3);
                let a = (vi.x as f64 - vj.x as f64) * nxp + (vi.z as f64 - vj.z as f64) * nzp;
                let gap0 = -pen + a * dt;
                if gap0 >= pair_offset {
                    continue;
                }
                if gap0 >= 0.0 {
                    allow = gap0 / dt;
                    allow_v = allow;
                } else {
                    allow = -minf(-gap0 * depen, maxd) / dt;
                }
            } else {
                if pen <= 0.0 {
                    continue;
                }
                let mut wi = 0.0;
                let mut wj = 0.0;
                if ki {
                    wj = pen;
                } else if kj {
                    wi = pen;
                } else {
                    let mi = self.mass.get(i3) as f64;
                    let mj = self.mass.get(j3) as f64;
                    let inv = pen / (mi + mj);
                    wi = mj * inv;
                    wj = mi * inv;
                }
                self.sep_x.set(i3, (self.sep_x.get(i3) as f64 - nxp * wi) as f32);
                self.sep_z.set(i3, (self.sep_z.get(i3) as f64 - nzp * wi) as f32);
                self.sep_x.set(j3, (self.sep_x.get(j3) as f64 + nxp * wj) as f32);
                self.sep_z.set(j3, (self.sep_z.get(j3) as f64 + nzp * wj) as f32);
            }
            if self.vc_t.get(i3) as i64 != sep_tick {
                self.vc_t.set(i3, sep_tick as i32);
                self.vc_x.set(i3, 0.0);
                self.vc_z.set(i3, 0.0);
            }
            if self.vc_t.get(j3) as i64 != sep_tick {
                self.vc_t.set(j3, sep_tick as i32);
                self.vc_x.set(j3, 0.0);
                self.vc_z.set(j3, 0.0);
            }
            self.vpairs.push(i3 as i32);
            self.vpairs.push(j3 as i32);
            self.vnorm.push(nxp as f32);
            self.vnorm.push(nzp as f32);
            self.vallow.push(allow as f32);
            self.vallow_v.push(allow_v as f32);
            self.vlam.push(0.0);
        }
        let rc = (np / 2) as i64;
        self.pairs.clear();
        rc
    }

    /// _contact_player, vanaf de kandidaten (GDScript heeft _contact_tick opgehoogd en _player/is_teleporting
    /// bekeken). Geeft het slot van een vijand die nu schade doet (GDScript: damage_player met de plek van
    /// contact_p(), dan contact_next()), of -1 als de lus klaar is.
    #[func]
    fn contact_begin(
        &mut self,
        gen: i64,
        tick: i64,
        now: f64,
        dt: f64,
        pc: Vector3,
        pvel: Vector3,
        prad: f64,
        phgt: f64,
        frozen: bool,
    ) -> i64 {
        self.sync(gen);
        self.c_cand.clear();
        self.c_k = 0;
        self.c_push = V3::default();
        if !self.ready {
            self.push_pos = V3::default();
            return -1;
        }
        let gw = self.k.gw;
        let cell = self.k.cell;
        self.c_tick = tick;
        self.c_now = now;
        self.c_dt = dt;
        self.c_pc = rv(pc);
        self.c_pvel = rv(pvel);
        self.c_prad = prad;
        self.c_phh = phgt * 0.5 - prad;
        self.c_frozen = frozen;
        self.c_immediate = self.alive.len() <= self.k.sep_full_max;
        let reach = prad + self.k.small_radius + self.k.contact_skin + self.k.spec_reach;
        let pcx = pc.x as f64;
        let pcz = pc.z as f64;
        let cx0 = maxi(gd_int(((pcx - reach - self.grid_ox) / cell).floor()), 0);
        let cx1 = mini(gd_int(((pcx + reach - self.grid_ox) / cell).floor()), gw - 1);
        let cz0 = maxi(gd_int(((pcz - reach - self.grid_oz) / cell).floor()), 0);
        let cz1 = mini(gd_int(((pcz + reach - self.grid_oz) / cell).floor()), gw - 1);
        let mut cz = cz0;
        while cz <= cz1 {
            let mut cx = cx0;
            while cx <= cx1 {
                let mut i = self.cell_head.get((cz * gw + cx) as usize);
                while i >= 0 {
                    self.c_cand.push(i);
                    i = self.cell_next.get(i as usize);
                }
                cx += 1;
            }
            cz += 1;
        }
        self.c_cand.extend_from_slice(&self.big_list);
        self.contact_run()
    }

    /// Verder na damage_player (zie contact_begin).
    #[func]
    fn contact_next(&mut self, gen: i64) -> i64 {
        self.sync(gen);
        if !self.ready {
            self.push_pos = self.c_push;
            return -1;
        }
        self.contact_run()
    }

    /// De plek van de vijand die net schade deed, van vóór een duw in deze lus (de `p` van _contact_player).
    #[func]
    fn contact_p(&self) -> Vector3 {
        gv(self.c_p)
    }

    /// Lijst van de speler-contacten (voor de vergelijking: aantal).
    #[func]
    fn player_contacts(&self) -> i64 {
        self.pc_i.len() as i64
    }

    /// _solve_contacts (zonder de aanroep van contact_push: die doet GDScript met push_pos() en push_vel()).
    /// Tot SEP_FULL_MAX vijanden PGS (plaats-rondes met terugduwen, dan 1 snelheid-ronde), daarboven de eenvoudige
    /// solver; zie enemy_manager.gd. Geeft true als push_pos of push_vel niet nul is.
    #[func]
    fn solve(&mut self, gen: i64, sep_tick: i64, dt: f64, pvel: Vector3) -> bool {
        self.sync(gen);
        let pv = rv(pvel);
        let mut vpx = pv.x as f64;
        let mut vpz = pv.z as f64;
        let mut mpx = vpx;
        let mut mpz = vpz;
        let pgs = self.alive.len() <= self.k.sep_full_max;
        if self.ready {
            let nvp = self.vpairs.len();
            let npc = self.pc_i.len();
            let pm = self.k.player_mass;
            let inv_p = 1.0 / pm;
            for k in 0..npc {
                let i0 = self.pc_i[k] as usize;
                if self.vc_t.get(i0) as i64 != sep_tick {
                    self.vc_t.set(i0, sep_tick as i32);
                    self.vc_x.set(i0, 0.0);
                    self.vc_z.set(i0, 0.0);
                }
            }
            let nalive = self.alive.len();
            if nvp > 0 || npc > 0 {
                for k0 in 0..nalive {
                    let s0 = self.alive.get(k0) as usize;
                    let v0 = self.vel.get(s0);
                    self.vx[s0] = v0.x;
                    self.vz[s0] = v0.z;
                }
                let np2 = nvp / 2;
                let npos = self.k.pgs_pos_iterations;
                let n_it = if pgs { npos + 1 } else { self.k.vel_iterations_many };
                let vx = &self.vx;
                let vz = &self.vz;
                let kin = &self.kin;
                let mass = self.mass.slice();
                let vpairs = &self.vpairs;
                let vnorm = &self.vnorm;
                let vallow = &self.vallow;
                let vallow_v = &self.vallow_v;
                let vlam = &mut self.vlam;
                let vm_x = &mut self.vm_x;
                let vm_z = &mut self.vm_z;
                let pc_i = &self.pc_i;
                let pc_n = &self.pc_n;
                let pc_b = &self.pc_b;
                let pc_v = &self.pc_v;
                let pc_lam = &mut self.pc_lam;
                let vcx = self.vc_x.slice_mut();
                let vcz = self.vc_z.slice_mut();
                let mut it = 0;
                while it < n_it {
                    let vel_pass = pgs && it == npos;
                    if vel_pass {
                        for q0 in 0..nvp {
                            let s1 = vpairs[q0] as usize;
                            vm_x[s1] = vcx[s1];
                            vm_z[s1] = vcz[s1];
                        }
                        for k1 in 0..npc {
                            let s2 = pc_i[k1] as usize;
                            vm_x[s2] = vcx[s2];
                            vm_z[s2] = vcz[s2];
                        }
                        mpx = vpx;
                        mpz = vpz;
                    }
                    let al = if vel_pass { vallow_v } else { vallow };
                    let pb = if vel_pass { pc_v } else { pc_b };
                    let mut changed = false;
                    for qq in 0..np2 {
                        let q2 = qq * 2;
                        let a2 = vpairs[q2] as usize;
                        let b2 = vpairs[q2 + 1] as usize;
                        let nx2 = vnorm[q2] as f64;
                        let nz2 = vnorm[q2 + 1] as f64;
                        let vn = (vx[b2] as f64 + vcx[b2] as f64 - vx[a2] as f64 - vcx[a2] as f64) * nx2
                            + (vz[b2] as f64 + vcz[b2] as f64 - vz[a2] as f64 - vcz[a2] as f64) * nz2
                            + al[qq] as f64;
                        let dd;
                        if pgs {
                            let lam = vlam[qq];
                            let nl = maxf(lam - vn, 0.0);
                            dd = nl - lam;
                            if dd == 0.0 {
                                continue;
                            }
                            vlam[qq] = nl;
                        } else {
                            if vn >= 0.0 {
                                continue;
                            }
                            dd = -vn;
                        }
                        changed = true;
                        let ka = kin[a2] != 0;
                        let kb = kin[b2] != 0;
                        let mut ca = 0.0;
                        let mut cb = 0.0;
                        if ka {
                            cb = dd;
                        } else if kb {
                            ca = dd;
                        } else {
                            let ma = mass[a2] as f64;
                            let mb = mass[b2] as f64;
                            ca = dd * mb / (ma + mb);
                            cb = dd * ma / (ma + mb);
                        }
                        vcx[a2] = (vcx[a2] as f64 - nx2 * ca) as f32;
                        vcz[a2] = (vcz[a2] as f64 - nz2 * ca) as f32;
                        vcx[b2] = (vcx[b2] as f64 + nx2 * cb) as f32;
                        vcz[b2] = (vcz[b2] as f64 + nz2 * cb) as f32;
                    }
                    for k in 0..npc {
                        let e = pc_i[k] as usize;
                        let nx = pc_n[2 * k] as f64;
                        let nz = pc_n[2 * k + 1] as f64;
                        let close = (vpx - vx[e] as f64 - vcx[e] as f64) * nx
                            + (vpz - vz[e] as f64 - vcz[e] as f64) * nz
                            - pb[k] as f64;
                        let dl0;
                        if pgs {
                            let lam2 = pc_lam[k];
                            let nl2 = maxf(lam2 + close, 0.0);
                            dl0 = nl2 - lam2;
                            if dl0 == 0.0 {
                                continue;
                            }
                            pc_lam[k] = nl2;
                        } else {
                            if close <= 0.0 {
                                continue;
                            }
                            dl0 = close;
                        }
                        changed = true;
                        if kin[e] != 0 {
                            vpx -= nx * dl0;
                            vpz -= nz * dl0;
                            continue;
                        }
                        let inv_e = 1.0 / maxf(mass[e] as f64, 0.001);
                        let dl = dl0 / (inv_p + inv_e);
                        vpx -= nx * dl * inv_p;
                        vpz -= nz * dl * inv_p;
                        vcx[e] = (vcx[e] as f64 + nx * dl * inv_e) as f32;
                        vcz[e] = (vcz[e] as f64 + nz * dl * inv_e) as f32;
                    }
                    if !changed && !vel_pass {
                        if !pgs {
                            break;
                        }
                        it = npos;
                    } else {
                        it += 1;
                    }
                }
                if pgs {
                    for q3 in 0..nvp {
                        let s3 = vpairs[q3] as usize;
                        vcx[s3] = vm_x[s3];
                        vcz[s3] = vm_z[s3];
                    }
                    for k3 in 0..npc {
                        let s4 = pc_i[k3] as usize;
                        vcx[s4] = vm_x[s4];
                        vcz[s4] = vm_z[s4];
                    }
                } else {
                    mpx = vpx;
                    mpz = vpz;
                }
            }
            if pgs {
                for q4 in 0..nvp {
                    let i4 = self.vpairs[q4] as usize;
                    if self.vc_t.get(i4) as i64 == sep_tick {
                        self.apply_vc_now(i4, dt, sep_tick);
                    }
                }
                for k4 in 0..npc {
                    let e = self.pc_i[k4] as usize;
                    self.apply_vc_now(e, dt, sep_tick);
                }
            }
        }
        self.vpairs.clear();
        self.vnorm.clear();
        self.vallow.clear();
        self.vallow_v.clear();
        self.vlam.clear();
        self.pc_i.clear();
        self.pc_n.clear();
        self.pc_b.clear();
        self.pc_v.clear();
        self.pc_lam.clear();
        // push_vel = Vector3(vpx - _pvel.x, 0.0, vpz - _pvel.z)
        // push_pos = _push_pos + Vector3(mpx - _pvel.x, 0.0, mpz - _pvel.z) * dt (float32)
        let push_vel = v3(vpx - pv.x as f64, 0.0, vpz - pv.z as f64);
        let motion = v3(mpx - pv.x as f64, 0.0, mpz - pv.z as f64);
        let df = dt as f32;
        let pp = V3 {
            x: self.push_pos.x + motion.x * df,
            y: self.push_pos.y + motion.y * df,
            z: self.push_pos.z + motion.z * df,
        };
        self.out_push_vel = push_vel;
        self.out_push_pos = pp;
        self.push_pos = V3::default();
        let z = V3::default();
        pp != z || push_vel != z
    }

    /// Uitkomst van solve: verplaatsing en snelheidswinst van de speler (contact_push).
    #[func]
    fn push_pos(&self) -> Vector3 {
        gv(self.out_push_pos)
    }
    #[func]
    fn push_vel(&self) -> Vector3 {
        gv(self.out_push_vel)
    }
}
