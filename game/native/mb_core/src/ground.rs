//! Grondhoogte zoals de kaarten hem in GDScript uitrekenen (zelfde rekensom, zelfde types):
//! - Tiles: EnemyManager._gh (MapGrid van map.gd: w, n, th, sc gehele getallen, c0 float);
//! - Heights: final_boss_map.gd ground_height (hoogteveld, bilineair, rand: de hoogste geldige buur);
//! - Rects: test_map.gd ground_height (vlak, NAN buiten |x|,|z| > half, plateaus als Rect2);
//! - Zero: geen kaart (0,0).
//! GDScript `float` = f64; Vector2/Rect2/PackedFloat32Array = f32.

pub enum Ground {
    Zero,
    Tiles { n: i64, w: i64, th: i64, sc: i64, c0: f64, tile_h: Vec<i32>, dir_x: Vec<i32>, dir_z: Vec<i32> },
    Heights { n: i64, ox: f32, oz: f32, cell: f64, h: Vec<f32> },
    Rects { half: f64, rects: Vec<[f32; 4]>, hs: Vec<f64> },
}

/// GDScript `int(x)` voor een float: afkappen; NaN of buiten bereik geeft op x86-64 INT64_MIN (cvttsd2si), op arm64
/// verzadigen (fcvtzs, NaN -> 0), net als Rust `as`.
#[inline(always)]
pub fn gd_int(x: f64) -> i64 {
    #[cfg(target_arch = "x86_64")]
    {
        if x.is_nan() || x >= 9223372036854775808.0 || x < -9223372036854775808.0 {
            return i64::MIN;
        }
    }
    x as i64
}

impl Ground {
    #[inline]
    pub fn at(&self, x: f64, z: f64) -> f64 {
        match self {
            Ground::Zero => 0.0,
            Ground::Tiles { n, w, th, sc, c0, tile_h, dir_x, dir_z } => {
                let (n, w, th, sc, c0) = (*n, *w, *th, *sc, *c0);
                let ux = -x;
                let fi = (ux - c0 + w as f64 * 0.5) / w as f64;
                let fj = (z - c0 + w as f64 * 0.5) / w as f64;
                if fi < 0.0 || fj < 0.0 || fi >= n as f64 || fj >= n as f64 {
                    return f64::NAN;
                }
                let i = gd_int(fi);
                let j = gd_int(fj);
                let k = (i * n + j) as usize;
                let base = (tile_h[k] as i64 * th) as f64;
                let dx = dir_x[k] as i64;
                let dz = dir_z[k] as i64;
                if dx == 0 && dz == 0 {
                    return base;
                }
                let t = ((-x - (c0 + (i * w) as f64)) * dx as f64 + (z - (c0 + (j * w) as f64)) * dz as f64)
                    / (2.0 * sc as f64)
                    + 0.5;
                base + sc as f64 * t
            }
            Ground::Heights { n, ox, oz, cell, h } => {
                let n = *n;
                if n == 0 {
                    return f64::NAN;
                }
                let fx = (x - *ox as f64) / *cell;
                let fz = (z - *oz as f64) / *cell;
                let gx = gd_int(fx.floor());
                let gz = gd_int(fz.floor());
                let tx = fx - gx as f64;
                let tz = fz - gz as f64;
                let hh = |a: i64, b: i64| -> f64 {
                    if a < 0 || b < 0 || a >= n || b >= n {
                        f64::NAN
                    } else {
                        h[(b * n + a) as usize] as f64
                    }
                };
                let h00 = hh(gx, gz);
                let h10 = hh(gx + 1, gz);
                let h01 = hh(gx, gz + 1);
                let h11 = hh(gx + 1, gz + 1);
                if !(h00.is_nan() || h10.is_nan() || h01.is_nan() || h11.is_nan()) {
                    return lerp(lerp(h00, h10, tx), lerp(h01, h11, tx), tz);
                }
                // rand van het terrein: de hoogste geldige buur
                let mut best = f64::NAN;
                for v in [h00, h10, h01, h11] {
                    if !v.is_nan() && (best.is_nan() || v > best) {
                        best = v;
                    }
                }
                best
            }
            Ground::Rects { half, rects, hs } => {
                if x.abs() > *half || z.abs() > *half {
                    return f64::NAN;
                }
                // Rect2.has_point(Vector2(x, z)): alles in float32
                let px = x as f32;
                let pz = z as f32;
                for (r, hv) in rects.iter().zip(hs.iter()) {
                    if px < r[0] || pz < r[1] || px >= r[0] + r[2] || pz >= r[1] + r[3] {
                        continue;
                    }
                    return *hv;
                }
                0.0
            }
        }
    }
}

/// lerpf (Math::lerp): a + (b - a) * t
#[inline(always)]
pub fn lerp(a: f64, b: f64, t: f64) -> f64 {
    a + (b - a) * t
}
