//! Versie 5 (Switch-test 6, 24-10): drie dingen die de wapens per tik vaak vragen, nu in de kern. Elk is een kopie
//! regel voor regel van de GDScript-functie met dezelfde naam, met dezelfde afronding (f64 waar GDScript een float heeft,
//! f32 waar het in een Vector3 rekent; geen FMA) en dezelfde volgorde:
//!
//! - de gedeelde scan-cache van `Combat.scan` / `Combat.scan_any` (combat.gd; EnemyScanContainer [B]): binnen 2 m,
//!   0,04 s en bereik ±1 dezelfde lijst (alleen de levende), anders een nieuwe query_sphere die onthouden wordt. Zolang
//!   GDScript de kern 'aanhaakt' (`scan_attach`, na een `build_grid` van de kern op de echte arrays) staat de cache hier;
//!   anders in Combat (`scan_cache_get` / `scan_cache_set` bij het wisselen).
//! - één stap van een recht projectiel (`ProjectileBase.step_movement`, projectile_base.gd): de overlap (Combat.overlap
//!   met de cache), de veeg (`sweep_enemy`) en de straal tegen Ground + Object (`ray`, dezelfde vraag aan Jolt); de kern
//!   geeft terug wat GDScript daarna doet: een vijand raken, een muur raken of alleen verplaatsen.
//! - de doelkeuze van `EnemyTargeting.get_enemy` voor smart en closest (enemy_targeting.gd): dezelfde score en dezelfde
//!   keuze. GDScript loopt de lijst op volgorde af en vraagt de zicht-straal alleen bij een nieuwe beste; dat geeft de
//!   eerste zichtbare met de hoogste score. De kern sorteert op (score, volgorde) en vraagt de stralen in die volgorde
//!   tot de eerste zichtbare: hetzelfde antwoord, minder stralen (een straal verandert niets).
//!
//! Wat in GDScript blijft: de treffer zelf (check_enemy, hit_other: schade, effecten, stuiteren), de willekeurige
//! doelkeuze (randi() van GDScript) en alles van projectielen met een eigen step_movement.

use super::*;
use godot::classes::PhysicsRayQueryParameters3D;

const L_FREE: u8 = 0;
/// ProjectileBase.GROUND_MASK en EnemyTargeting.VISION_MASK: Unity-lagen Ground 8 + Object 12 (4352).
const RAY_MASK: u32 = (1 << 8) | (1 << 12);
/// Soort projectiel (GDScript `_rs_kind`): K_BASE = check_enemy van ProjectileBase (niet het vorige doel, niet in
/// hit_enemies, levend); K_ANY = de eerste vijand van de overlap (Exploding, Dice, Rocket).
const K_ANY: i64 = 1;
/// Uitkomst van proj_step (>= 0: dit id raken).
const R_MOVE: i64 = -1;
const R_WALL: i64 = -2;
const R_NO: i64 = -3;

/// Werkgeheugen van versie 5 (alleen in deze module gebruikt).
#[derive(Default)]
pub(super) struct V5 {
    /// GDScript heeft de kern aangehaakt (scan_attach): het raster is van de kern, op de echte arrays.
    qs_on: bool,
    // de scan-cache (Combat._scan_pos, _scan_t, _scan_r, _scan_ids)
    sc_valid: bool,
    sc_pos: V3,
    sc_t: f64,
    sc_r: f64,
    sc_ids: Vec<i32>,
    ov: Vec<i32>,
    cand: Vec<i32>,
    sorted: Vec<(f64, usize, V3)>,
    /// bovengrens voor de zoekmarge van de veeg (>= max_radius() van GDScript voor alles wat query_sphere kan vinden)
    max_r: f64,
    space: Option<Gd<PhysicsDirectSpaceState3D>>,
    ray: Option<Gd<PhysicsRayQueryParameters3D>>,
    normal: V3,
    sweep_n: i64,
}

#[inline(always)]
fn sub(a: V3, b: V3) -> V3 {
    V3 { x: a.x - b.x, y: a.y - b.y, z: a.z - b.z }
}
#[inline(always)]
fn add(a: V3, b: V3) -> V3 {
    V3 { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z }
}
/// Vector3.dot (float32, van links naar rechts)
#[inline(always)]
fn dot32(a: V3, b: V3) -> f32 {
    let xx = a.x * b.x;
    let yy = a.y * b.y;
    let zz = a.z * b.z;
    xx + yy + zz
}

impl MbEnemyCore {
    /// Na build_grid (alive is dan net nagekeken): de zoekmarge van de veeg = de grootste straal van alle bezette slots
    /// (ook stervende), zoals EnemyManager.max_radius(); note_radius houdt hem bij voor wie daarna nog spawnt.
    pub(super) fn v5_after_grid(&mut self) {
        let mut m = 0.0f64;
        for k in 0..self.alive.len() {
            let r = self.radius.get(self.alive.get(k) as usize) as f64;
            if r > m {
                m = r;
            }
        }
        self.v5.max_r = m;
    }

    /// Kloppen de maten van de arrays die versie 5 leest?
    fn v5_lens(&self) -> bool {
        let n = self.pos.len();
        if n == 0 || self.k.gw <= 0 {
            return false;
        }
        let ncell = (self.k.gw * self.k.gw) as usize;
        self.life.len() >= n
            && self.state.len() >= n
            && self.height.len() >= n
            && self.radius.len() >= n
            && self.cc_y.len() >= n
            && self.cell_next.len() >= n
            && self.slot_gen.len() >= n
            && self.flags.len() >= n
            && self.cell_head.len() == ncell
    }

    /// Mag versie 5 nu lezen? Aangehaakt, het raster van de kern, en de arrays nagekeken (zoals query_sphere: de vraag
    /// komt van buiten de vaste stap). Zonder `gen`: alive wordt hier niet gelezen.
    fn v5_ready(&mut self) -> bool {
        if !self.v5.qs_on || !self.bound || !self.grid_ok {
            return false;
        }
        let _ = self.life.revalidate()
            | self.state.revalidate()
            | self.pos.revalidate()
            | self.height.revalidate()
            | self.radius.revalidate()
            | self.cc_y.revalidate()
            | self.cell_head.revalidate()
            | self.cell_next.revalidate()
            | self.slot_gen.revalidate()
            | self.flags.revalidate();
        self.v5_lens()
    }

    fn v5_space_ok(&self) -> bool {
        matches!(&self.v5.space, Some(s) if s.is_instance_valid())
    }

    /// query_sphere (de lus van de #[func] in enemy.rs): de ids in `out`, zelfde volgorde.
    pub(super) fn qs_fill(&self, cx: f64, cy: f64, cz: f64, r: f64, out: &mut Vec<i32>) {
        let gw = self.k.gw;
        let cell = self.k.cell;
        let reach = r + self.k.small_radius;
        let mut cx0 = gd_int(((cx - reach - self.grid_ox) / cell).floor());
        let mut cx1 = gd_int(((cx + reach - self.grid_ox) / cell).floor());
        let mut cz0 = gd_int(((cz - reach - self.grid_oz) / cell).floor());
        let mut cz1 = gd_int(((cz + reach - self.grid_oz) / cell).floor());
        if !(cx1 < 0 || cz1 < 0 || cx0 >= gw || cz0 >= gw) {
            cx0 = maxi(cx0, 0);
            cz0 = maxi(cz0, 0);
            cx1 = mini(cx1, gw - 1);
            cz1 = mini(cz1, gw - 1);
            let mut z = cz0;
            while z <= cz1 {
                let mut x = cx0;
                while x <= cx1 {
                    let mut i = self.cell_head.get((z * gw + x) as usize);
                    while i >= 0 {
                        if self.sphere_hits(i as usize, cx, cy, cz, r) {
                            out.push(self.slot_id(i as usize));
                        }
                        i = self.cell_next.get(i as usize);
                    }
                    x += 1;
                }
                z += 1;
            }
        }
        for k in 0..self.far_list.len() {
            let i = self.far_list[k] as usize;
            if self.sphere_hits(i, cx, cy, cz, r) {
                out.push(self.slot_id(i));
            }
        }
        for k in 0..self.big_list.len() {
            let i = self.big_list[k] as usize;
            if self.sphere_hits(i, cx, cy, cz, r) {
                out.push(self.slot_id(i));
            }
        }
    }

    /// id_to_slot: slot of -1 (vrij, andere generatie, buiten de pool).
    #[inline(always)]
    fn id_slot(&self, id: i64) -> i64 {
        if id < 0 {
            return -1;
        }
        let bits = self.k.slot_bits;
        let s = id & ((1i64 << bits) - 1);
        if s >= self.pos.len() as i64 {
            return -1;
        }
        let su = s as usize;
        if (((self.slot_gen.get(su) as i64) << bits) | s) != id || self.life.get(su) == L_FREE {
            return -1;
        }
        s
    }

    /// EnemyManager.is_alive
    #[inline(always)]
    fn alive_id(&self, id: i64) -> bool {
        let s = self.id_slot(id);
        s >= 0 && self.life.get(s as usize) == L_ALIVE
    }

    /// De cache-regel van Combat.scan: zelfde EnemyManager (deze kern), afstand² < 4, |f32(t - t0)| < 0,04, |r0 - r| < 1.
    fn scan_hit(&self, c: V3, r: f64, t: f64) -> bool {
        let v = &self.v5;
        if !v.sc_valid {
            return false;
        }
        // center.distance_squared_to(_scan_pos) = (_scan_pos - center).length_squared()
        (len_sq32(sub(v.sc_pos, c)) as f64) < 4.0
            && ((((t - v.sc_t) as f32).abs()) as f64) < 0.04
            && (v.sc_r - r).abs() < 1.0
    }

    /// Combat.scan: de uitkomst in self.v5.ov.
    fn scan_into(&mut self, c: V3, r: f64, t: f64) {
        let mut out = std::mem::take(&mut self.v5.ov);
        out.clear();
        if self.scan_hit(c, r, t) {
            for k in 0..self.v5.sc_ids.len() {
                let id = self.v5.sc_ids[k];
                if self.alive_id(id as i64) {
                    out.push(id);
                }
            }
        } else {
            self.qs_fill(c.x as f64, c.y as f64, c.z as f64, r, &mut out);
            self.v5.sc_valid = true;
            self.v5.sc_pos = c;
            self.v5.sc_t = t;
            self.v5.sc_r = r;
            self.v5.sc_ids.clear();
            self.v5.sc_ids.extend_from_slice(&out);
        }
        self.v5.ov = out;
    }

    /// ProjectileBase.ray / EnemyTargeting.visible: één vraag aan Jolt (van, naar, masker 4352, alleen lichamen, niet
    /// van binnenuit). Some((plek, normaal)) bij een treffer. Alleen met een geldige ruimte (v5_space_ok).
    fn ray_hit(&mut self, from: V3, to: V3) -> Option<(V3, V3)> {
        let mut sp = self.v5.space.take()?;
        if self.v5.ray.is_none() {
            let mut q = PhysicsRayQueryParameters3D::new_gd();
            q.set_collision_mask(RAY_MASK);
            q.set_hit_from_inside(false);
            self.v5.ray = Some(q);
        }
        let q = self.v5.ray.as_mut().unwrap();
        q.set_from(gv(from));
        q.set_to(gv(to));
        let res = sp.intersect_ray(&*q);
        self.v5.space = Some(sp);
        if res.is_empty() {
            return None;
        }
        let p = res.get("position").and_then(|v| v.try_to::<Vector3>().ok()).unwrap_or(Vector3::ZERO);
        let n = res.get("normal").and_then(|v| v.try_to::<Vector3>().ok()).unwrap_or(Vector3::ZERO);
        Some((rv(p), rv(n)))
    }

    /// ProjectileBase.sweep_enemy (A1): eerste vijand langs het pad binnen straal + vijandstraal (kleinste t, bij gelijke t
    /// de eerste). De zoekmarge is max_r (>= max_radius() van GDScript: een grotere bol geeft dezelfde kandidaten in
    /// dezelfde volgorde plus vijanden die de toets niet halen, dus dezelfde keuze).
    fn sweep(&mut self, from: V3, dir: V3, dist: f64, radius: f64, last_hit: i64, hs: &[i32]) -> i64 {
        let half = mul32(mul32(dir, dist), 0.5); // dir * dist * 0.5
        let mid = add(from, half);
        let qr = dist * 0.5 + radius + self.v5.max_r;
        let mut cand = std::mem::take(&mut self.v5.cand);
        cand.clear();
        self.qs_fill(mid.x as f64, mid.y as f64, mid.z as f64, qr, &mut cand);
        self.v5.sweep_n += cand.len() as i64;
        let bits = self.k.slot_bits;
        let mask = (1i64 << bits) - 1;
        let mut best = -1i64;
        let mut best_t = f64::INFINITY;
        for &id32 in cand.iter() {
            let id = id32 as i64;
            if id == last_hit || hs.contains(&id32) {
                continue;
            }
            let s = (id & mask) as usize;
            if self.life.get(s) != L_ALIVE || (((self.slot_gen.get(s) as i64) << bits) | s as i64) != id {
                continue;
            }
            let c = self.pos.get(s);
            let t = clampf(dot32(sub(c, from), dir) as f64, 0.0, dist);
            let closest = add(from, mul32(dir, t));
            if (len32(sub(c, closest)) as f64) <= radius + self.radius.get(s) as f64 && t < best_t {
                best_t = t;
                best = id;
            }
        }
        self.v5.cand = cand;
        best
    }

    /// EnemyTargeting smart (mode 0) en closest (anders) op de lijst in self.v5.ov.
    fn pick_from(&mut self, p: V3, mode: i64, use_vision: bool, except_id: i64, fwd: V3) -> i64 {
        let ids = std::mem::take(&mut self.v5.ov);
        let mut list = std::mem::take(&mut self.v5.sorted);
        list.clear();
        for (j, &id32) in ids.iter().enumerate() {
            let id = id32 as i64;
            if id == except_id {
                continue;
            }
            let s = self.id_slot(id);
            let c = if s >= 0 { self.pos.get(s as usize) } else { V3::default() };
            if mode == 0 {
                // _smart_k: 0,2 × max(0; vooruit·richting) + 1/(afstand + 1) + 2 (dichtbij en opzij) + 0,5 (baas)
                let d = sub(c, p);
                let dist = len32(d) as f64;
                if dist * dist < 0.001 {
                    continue;
                }
                let df = dist as f32;
                let dn = V3 { x: d.x / df, y: d.y / df, z: d.z / df }; // d / dist
                let dot = maxf(0.0, dot32(fwd, dn) as f64);
                let mut score = 0.2 * dot + 1.0 / (dist + 1.0);
                if dot < 0.2 && dist < 6.0 {
                    score += 2.0;
                }
                if s >= 0 && (self.flags.get(s as usize) & 54) != 0 {
                    score += 0.5;
                }
                // GDScript: score > best_score (begint op -INF): NaN of -INF wordt nooit gekozen
                if score > f64::NEG_INFINITY {
                    list.push((-score, j, c));
                }
            } else {
                // _closest_k: kleinste pos.distance_squared_to(c); met zicht alleen als d2 >= 0,000001
                let d2 = len_sq32(sub(c, p)) as f64;
                if !(d2 < f64::INFINITY) || (use_vision && !(d2 >= 0.000001)) {
                    continue;
                }
                list.push((d2, j, c));
            }
        }
        // oplopend op sleutel, bij gelijke sleutel de eerste in de lijst
        list.sort_by(|a, b| a.0.partial_cmp(&b.0).unwrap_or(std::cmp::Ordering::Equal).then(a.1.cmp(&b.1)));
        let mut res = -1i64;
        for k in 0..list.len() {
            let (_, j, c) = list[k];
            if !use_vision || self.ray_hit(p, c).is_none() {
                res = ids[j] as i64;
                break;
            }
        }
        self.v5.sorted = list;
        self.v5.ov = ids;
        res
    }
}

#[godot_api(secondary)]
impl MbEnemyCore {
    /// GDScript haakt de kern aan (true: Combat.scan, de projectiel-stap en de doelkeuze mogen in de kern) of af.
    #[func]
    fn scan_attach(&mut self, on: bool) {
        self.v5.qs_on = on;
    }

    /// De ruimte voor de stralen (per tik, uit EnemyManager._physics_process; null = geen).
    #[func]
    fn proj_space(&mut self, space: Option<Gd<PhysicsDirectSpaceState3D>>) {
        self.v5.space = space;
    }

    /// spawn_slot: de straal van een nieuwe vijand (de zoekmarge van de veeg groeit mee; build_grid telt opnieuw).
    #[func]
    fn note_radius(&mut self, r: f64) {
        if r > self.v5.max_r {
            self.v5.max_r = r;
        }
    }

    /// De scan-cache: [geldig, plek, tijd, bereik, ids].
    #[func]
    fn scan_cache_get(&self) -> VarArray {
        let v = &self.v5;
        let mut a = VarArray::new();
        a.push(&v.sc_valid.to_variant());
        a.push(&gv(v.sc_pos).to_variant());
        a.push(&v.sc_t.to_variant());
        a.push(&v.sc_r.to_variant());
        a.push(&PackedInt32Array::from(v.sc_ids.as_slice()).to_variant());
        a
    }

    #[func]
    fn scan_cache_set(&mut self, valid: bool, pos: Vector3, t: f64, r: f64, ids: PackedInt32Array) {
        let v = &mut self.v5;
        v.sc_valid = valid;
        v.sc_pos = rv(pos);
        v.sc_t = t;
        v.sc_r = r;
        v.sc_ids.clear();
        v.sc_ids.extend_from_slice(ids.as_slice());
    }

    /// Combat.scan(center, r) met MyTime.time = t. [-1] = de kern kan nu niet (dan rekent GDScript, zonder dat de cache
    /// hier veranderd is).
    #[func]
    fn scan(&mut self, center: Vector3, r: f64, t: f64) -> PackedInt32Array {
        if !self.v5_ready() {
            return PackedInt32Array::from(&[-1i32][..]);
        }
        self.scan_into(rv(center), r, t);
        PackedInt32Array::from(self.v5.ov.as_slice())
    }

    /// Combat.scan_any: 1 = er is een levende vijand, 0 = niet, -1 = de kern kan nu niet.
    #[func]
    fn scan_any(&mut self, center: Vector3, r: f64, t: f64) -> i64 {
        if !self.v5_ready() {
            return -1;
        }
        let c = rv(center);
        if self.scan_hit(c, r, t) {
            for k in 0..self.v5.sc_ids.len() {
                if self.alive_id(self.v5.sc_ids[k] as i64) {
                    return 1;
                }
            }
            return 0;
        }
        let mut ids = std::mem::take(&mut self.v5.sc_ids);
        ids.clear();
        self.qs_fill(c.x as f64, c.y as f64, c.z as f64, r, &mut ids);
        let any = !ids.is_empty();
        self.v5.sc_ids = ids;
        self.v5.sc_valid = true;
        self.v5.sc_pos = c;
        self.v5.sc_t = t;
        self.v5.sc_r = r;
        if any {
            1
        } else {
            0
        }
    }

    /// Eén ProjectileBase.step_movement tot aan de treffer: gp = global_position, dir = get_movement_direction(),
    /// hits = de ids van hit_enemies, kind = K_BASE of K_ANY, t = MyTime.time. Geeft:
    ///   >= 0: dit id raken (check_enemy; uit de overlap of de veeg), daarna in GDScript de richting opnieuw en verplaatsen;
    ///   -1: geen treffer, verplaatsen; -2: muur (proj_normal), hit_other en verplaatsen; -3: de kern kan niet (GDScript
    ///   doet de hele stap; er is dan niets veranderd).
    #[func]
    fn proj_step(
        &mut self,
        gp: Vector3,
        dir: Vector3,
        speed: f64,
        radius: f64,
        last_hit: i64,
        hits: PackedInt32Array,
        kind: i64,
        t: f64,
    ) -> i64 {
        if !self.v5_ready() || !self.v5_space_ok() {
            return R_NO;
        }
        let g = rv(gp);
        let hs = hits.as_slice();
        // for id in Combat.overlap(global_position, radius): if check_enemy(id): break
        self.scan_into(g, radius, t);
        for k in 0..self.v5.ov.len() {
            let id32 = self.v5.ov[k];
            let id = id32 as i64;
            if kind == K_ANY || (id != last_hit && !hs.contains(&id32)) {
                return id;
            }
        }
        if !(speed > 0.0) {
            return R_MOVE;
        }
        let d = rv(dir);
        let best = self.sweep(g, d, speed, radius, last_hit, hs);
        let to = add(g, mul32(d, speed + radius)); // gp + dir * (speed + radius)
        let wall = self.ray_hit(g, to);
        if best >= 0 {
            match wall {
                None => return best,
                Some((wp, _)) => {
                    let s = self.id_slot(best);
                    let ep = if s >= 0 { self.pos.get(s as usize) } else { V3::default() };
                    // gp.distance_to(Combat.enemy_pos(id)) < gp.distance_to(wall.position)
                    if len32(sub(ep, g)) < len32(sub(wp, g)) {
                        return best;
                    }
                }
            }
        }
        if let Some((_, n)) = wall {
            self.v5.normal = n;
            return R_WALL;
        }
        R_MOVE
    }

    /// De normaal van de laatste muur (proj_step -2).
    #[func]
    fn proj_normal(&self) -> Vector3 {
        gv(self.v5.normal)
    }

    /// Kandidaten van de veeg sinds de vorige aanroep (de teller 'sweep' van [perf sys]).
    #[func]
    fn take_sweep(&mut self) -> i64 {
        let n = self.v5.sweep_n;
        self.v5.sweep_n = 0;
        n
    }

    /// EnemyTargeting.get_enemy voor smart (mode 0) en closest (mode 1), niet de willekeurige: Combat.scan(pos, rng)
    /// met de cache, dan de keuze. -1 = geen doel, -2 = de kern kan nu niet (er is dan niets veranderd).
    #[func]
    fn pick(&mut self, pos: Vector3, rng: f64, t: f64, mode: i64, use_vision: bool, except_id: i64, fwd: Vector3) -> i64 {
        if !self.v5_ready() || (use_vision && !self.v5_space_ok()) {
            return -2;
        }
        let p = rv(pos);
        self.scan_into(p, rng, t);
        if self.v5.ov.is_empty() {
            return -1;
        }
        self.pick_from(p, mode, use_vision, except_id, rv(fwd))
    }
}
