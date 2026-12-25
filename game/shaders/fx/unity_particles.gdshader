// Unity ParticleSystem (Shuriken) als Godot-deeltjesshader. Eén ShaderMaterial per uitstoot-node (gewone stroom of
// één burst); scripts/fx/unity_fx.gd vult de uniforms uit assets/mb/fx/*.json (megabonk/scripts/mb_fx_export.py).
// Volgorde per beeld zoals Unity: zwaartekracht, kracht, weerstand/limiet (Limit Velocity), dan positie +=
// (snelheid + geanimeerde snelheid) × speedModifier × dt; grootte, draaiing, kleur en frame over de levensduur.
// Labels: [B] zoals de Unity-data/code, [A] afgeleid/benaderd, [O] onbekend (keuze).
// Teken-encodering (unity_particle_draw.gdshader): TRANSFORM[3] = positie; billboards: kolom 0/1 = grootte x/y,
// kolom 2 = snelheid (voor stretched); mesh: echte draaiing × grootte. CUSTOM = (rol, leeftijd s, frame, flip-random).
shader_type particles;
render_mode disable_velocity, disable_force;

// MinMaxCurve-slots: (modus, a, b, rij). Modus 0 constante a, 1 willekeurig tussen a en b, 2 curve (rij), 3 willekeurig
// tussen twee curves (rij = min, rij + 1 = max). Curves: 33 punten op t = 0..1 in de textuur curves.
const int S_LIFE = 0;
const int S_SPEED = 1;
const int S_SIZE = 2;
const int S_ROT = 5;
const int S_GRAV = 8;
const int S_SOL = 9;
const int S_ROL = 12;
const int S_VEL = 15;
const int S_ORB = 18;
const int S_OFF = 21;
const int S_RAD = 24;
const int S_SPDMOD = 25;
const int S_LIM = 26;
const int S_DRAG = 29;
const int S_FORCE = 30;
const int S_INH = 33;
const int S_NOISE = 34;
const int S_NPOS = 37;
const int S_FRAME = 40;
const int S_SFRAME = 41;
const int S_NSCROLL = 44;
const int S_DELAYED = 45;

const int F_SIZE3D = 1;
const int F_ROT3D = 2;
const int F_SOL = 4;
const int F_SOL3 = 8;
const int F_ROL = 16;
const int F_ROL3 = 32;
const int F_VEL = 64;
const int F_VEL_WORLD = 128;
const int F_LIM = 256;
const int F_LIM_SEP = 512;
const int F_LIM_WORLD = 1024;
const int F_FORCE = 2048;
const int F_FORCE_WORLD = 4096;
const int F_INH = 8192;
const int F_NOISE = 16384;
const int F_NOISE3 = 32768;
const int F_COL = 65536;
const int F_SHEET = 131072;
const int F_WORLD = 262144;
const int F_ORBITAL = 524288;
const int F_SHAPE = 1048576;
const int F_SHAPE_SCALE_ONLY = 2097152;
const int F_LOCAL_ALIGN = 4194304;
const int F_SHEET_RANDOM_ROW = 8388608;

uniform int flags = 0;
uniform vec4 mmc[48];
uniform sampler2D curves : filter_linear, repeat_disable;
uniform float curve_rows = 1.0;
// kleuren: (modus, rij of index) voor startkleur (xy) en kleur over de levensduur (zw).
// modus 0 kleur, 1 willekeurig tussen twee kleuren, 2 gradiënt, 3 willekeurig tussen twee gradiënten, 4 willekeurig punt
uniform vec4 col_mode = vec4(0.0);
uniform vec4 col_const[4];
uniform sampler2D grads : filter_linear, repeat_disable;
uniform float grad_rows = 1.0;
// uitstoot: x = genormaliseerde starttijd in de duur (-1: uit NUMBER en de stroom), y = stroom (per s, simulatietijd),
// z = duur D, w = burst-index-modulus (BurstSpread)
uniform vec4 emit = vec4(-1.0, 10.0, 1.0, 1.0);
// stroom over afstand [A]: x = stroom per s (echte tijd), y = per meter, z = maximum (per s, echte tijd), w = aan (1)
uniform vec4 emit_d = vec4(0.0);
// hoogste geloofwaardige snelheid van de uitstoter (m/s); daarboven is het een sprong (pool, teleport): negeren
uniform float emit_vmax = 75.0;
// vorm: a = (straal, dikte, hoek rad, boog rad); b = (lengte, boog-modus, donut-straal, type); c = (random richting,
// bolrichting, random positie, -)
uniform vec4 shape_a = vec4(1.0, 1.0, 0.4363, 6.2832);
uniform vec4 shape_b = vec4(5.0, 0.0, 0.2, -1.0);
uniform vec4 shape_c = vec4(0.0);
uniform mat4 shape_xform = mat4(1.0);
uniform vec4 limit_p = vec4(0.0);      // x = dampen
uniform vec4 noise_p = vec4(1.0, 1.0, 0.5, 2.0);   // frequentie, octaven, octaaf-mult, octaaf-schaal
uniform vec4 sheet_p = vec4(1.0, 1.0, 0.0, 0.0);   // tegels x, y, type (0 heel blad, 1 rij), rij
uniform vec4 sheet_q = vec4(1.0, 0.0, 30.0, 0.0);  // cycli, tijdmodus (0 leeftijd, 2 fps), fps, -
uniform float gravity = 19.62;         // [B] data/_settings/PhysicsManager: Physics.gravity -19,62

uint hash_u(uint x) {
	x ^= x >> 16u;
	x *= 0x7feb352du;
	x ^= x >> 15u;
	x *= 0x846ca68bu;
	x ^= x >> 16u;
	return x;
}

float rnd(uint seed, uint k) {
	return float(hash_u(seed ^ (k * 0x9e3779b9u)) & 0x00ffffffu) / 16777216.0;
}

float curve_at(float row, float t) {
	float x = (clamp(t, 0.0, 1.0) * 32.0 + 0.5) / 33.0;
	return textureLod(curves, vec2(x, (row + 0.5) / curve_rows), 0.0).r;
}

float ev(int s, float t, float r) {
	vec4 m = mmc[s];
	if (m.x < 0.5) {
		return m.y;
	}
	if (m.x < 1.5) {
		return mix(m.y, m.z, r);
	}
	float v = curve_at(m.w, t);
	if (m.x < 2.5) {
		return v;
	}
	return mix(v, curve_at(m.w + 1.0, t), r);
}

vec4 grad_at(float row, float t) {
	float x = (clamp(t, 0.0, 1.0) * 32.0 + 0.5) / 33.0;
	return textureLod(grads, vec2(x, (row + 0.5) / grad_rows), 0.0);
}

vec4 evc(float mode, float idx, float t, float r) {
	if (mode < 0.5) {
		return col_const[int(idx)];
	}
	if (mode < 1.5) {
		return mix(col_const[int(idx)], col_const[int(idx) + 1], r);
	}
	if (mode < 2.5) {
		return grad_at(idx, t);
	}
	if (mode < 3.5) {
		return mix(grad_at(idx, t), grad_at(idx + 1.0, t), r);
	}
	return grad_at(idx, r);
}

vec3 rand_dir(uint seed, uint k) {
	float z = rnd(seed, k) * 2.0 - 1.0;
	float a = rnd(seed, k + 1u) * 6.2831853;
	float s = sqrt(max(0.0, 1.0 - z * z));
	return vec3(cos(a) * s, sin(a) * s, z);
}

// Unity-vorm (ShapeModule) in Unity-coördinaten; daarna X gespiegeld. [B] typen, [A] verdeling binnen de vorm.
void shape_sample(uint seed, uint n, out vec3 p, out vec3 d) {
	float radius = shape_a.x;
	float thick = shape_a.y;
	float angle = shape_a.z;
	float arc = shape_a.w;
	int t = int(shape_b.w);
	float r1 = rnd(seed, 10u);
	float r2 = rnd(seed, 11u);
	float r3 = rnd(seed, 12u);
	float phi = arc * r1;
	int am = int(shape_b.y);
	if (am == 3) {
		// BurstSpread: gelijk verdeeld over de burst
		phi = arc * float(n % uint(max(emit.w, 1.0))) / max(emit.w, 1.0);
	}
	p = vec3(0.0);
	d = vec3(0.0, 0.0, 1.0);
	if (t == 0 || t == 1 || t == 2 || t == 3) {
		// bol / halve bol (+Z)
		float z = (t >= 2) ? r2 : r2 * 2.0 - 1.0;
		float s = sqrt(max(0.0, 1.0 - z * z));
		vec3 dir = vec3(cos(phi) * s, sin(phi) * s, z);
		float rr = (t == 1 || t == 3) ? 1.0 : mix(1.0, pow(r3, 1.0 / 3.0), thick);
		p = dir * radius * rr;
		d = dir;
	} else if (t == 4 || t == 7 || t == 8 || t == 9) {
		// kegel langs +Z: de richting kantelt naar buiten met de plek op de voet [A]
		float rr = (t == 7 || t == 9) ? 1.0 : sqrt(mix((1.0 - thick) * (1.0 - thick), 1.0, r3));
		vec2 cs = vec2(cos(phi), sin(phi));
		float ta = tan(clamp(angle, 0.0, 1.5697));
		d = normalize(vec3(cs * rr * ta, 1.0));
		p = vec3(cs * rr * radius, 0.0);
		if (t == 8 || t == 9) {
			p += d * shape_b.x * r2;
		}
	} else if (t == 5 || t == 15 || t == 16) {
		p = vec3(r1, r2, r3) - 0.5;
		d = vec3(0.0, 0.0, 1.0);
	} else if (t == 10 || t == 11) {
		// cirkel in het XY-vlak, naar buiten
		float rr = (t == 11) ? 1.0 : sqrt(mix((1.0 - thick) * (1.0 - thick), 1.0, r3));
		vec2 cs = vec2(cos(phi), sin(phi));
		p = vec3(cs * rr * radius, 0.0);
		d = vec3(cs, 0.0);
	} else if (t == 12) {
		p = vec3((r1 * 2.0 - 1.0) * radius, 0.0, 0.0);
		d = vec3(0.0, 1.0, 0.0);
	} else if (t == 17) {
		vec2 cs = vec2(cos(phi), sin(phi));
		float b = r2 * 6.2831853;
		vec3 tube = vec3(cs * cos(b), sin(b));
		p = vec3(cs * radius, 0.0) + tube * shape_b.z * sqrt(mix((1.0 - thick) * (1.0 - thick), 1.0, r3));
		d = tube;
	} else if (t == 18) {
		p = vec3(r1 - 0.5, r2 - 0.5, 0.0);
		d = vec3(0.0, 0.0, 1.0);
	} else if (t == 6 || t == 13 || t == 14) {
		// mesh-vorm: benaderd als bol met straal 0,5 [O]
		vec3 dir = rand_dir(seed, 13u);
		p = dir * 0.5 * pow(r3, 1.0 / 3.0);
		d = dir;
	}
	if (shape_c.y > 0.0 && length(p) > 1e-5) {
		d = normalize(mix(d, normalize(p), shape_c.y));
	}
	if (shape_c.x > 0.0) {
		d = normalize(mix(d, rand_dir(seed, 20u), shape_c.x));
	}
	if (shape_c.z > 0.0) {
		p += rand_dir(seed, 22u) * shape_c.z * rnd(seed, 24u);
	}
	// Unity -> Godot: X spiegelen, dan de vorm-transform (al omgezet)
	p.x = -p.x;
	d.x = -d.x;
	p = (shape_xform * vec4(p, 1.0)).xyz;
	d = normalize(mat3(shape_xform) * d);
}

mat3 euler_yxz(vec3 r) {
	float cx = cos(r.x), sx = sin(r.x);
	float cy = cos(r.y), sy = sin(r.y);
	float cz = cos(r.z), sz = sin(r.z);
	mat3 rx = mat3(vec3(1.0, 0.0, 0.0), vec3(0.0, cx, sx), vec3(0.0, -sx, cx));
	mat3 ry = mat3(vec3(cy, 0.0, -sy), vec3(0.0, 1.0, 0.0), vec3(sy, 0.0, cy));
	mat3 rz = mat3(vec3(cz, sz, 0.0), vec3(-sz, cz, 0.0), vec3(0.0, 0.0, 1.0));
	return ry * rx * rz;
}

vec4 quat_from_mat(mat3 m) {
	float tr = m[0][0] + m[1][1] + m[2][2];
	vec4 q;
	if (tr > 0.0) {
		float s = sqrt(tr + 1.0) * 2.0;
		q = vec4((m[1][2] - m[2][1]) / s, (m[2][0] - m[0][2]) / s, (m[0][1] - m[1][0]) / s, 0.25 * s);
	} else if (m[0][0] > m[1][1] && m[0][0] > m[2][2]) {
		float s = sqrt(1.0 + m[0][0] - m[1][1] - m[2][2]) * 2.0;
		q = vec4(0.25 * s, (m[1][0] + m[0][1]) / s, (m[2][0] + m[0][2]) / s, (m[1][2] - m[2][1]) / s);
	} else if (m[1][1] > m[2][2]) {
		float s = sqrt(1.0 + m[1][1] - m[0][0] - m[2][2]) * 2.0;
		q = vec4((m[1][0] + m[0][1]) / s, 0.25 * s, (m[2][1] + m[1][2]) / s, (m[2][0] - m[0][2]) / s);
	} else {
		float s = sqrt(1.0 + m[2][2] - m[0][0] - m[1][1]) * 2.0;
		q = vec4((m[2][0] + m[0][2]) / s, (m[2][1] + m[1][2]) / s, 0.25 * s, (m[0][1] - m[1][0]) / s);
	}
	return normalize(q);
}

mat3 mat_from_quat(vec4 q) {
	float x = q.x, y = q.y, z = q.z, w = q.w;
	return mat3(vec3(1.0 - 2.0 * (y * y + z * z), 2.0 * (x * y + z * w), 2.0 * (x * z - y * w)),
			vec3(2.0 * (x * y - z * w), 1.0 - 2.0 * (x * x + z * z), 2.0 * (y * z + x * w)),
			vec3(2.0 * (x * z + y * w), 2.0 * (y * z - x * w), 1.0 - 2.0 * (x * x + y * y)));
}

vec3 rotate_axis(vec3 v, vec3 axis, float a) {
	float c = cos(a), s = sin(a);
	return v * c + cross(axis, v) * s + axis * dot(axis, v) * (1.0 - c);
}

float vnoise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float n = 0.0;
	for (int k = 0; k < 8; k++) {
		vec3 o = vec3(float(k & 1), float((k >> 1) & 1), float((k >> 2) & 1));
		vec3 c = i + o;
		uint h = hash_u(uint(int(c.x) * 73856093) ^ uint(int(c.y) * 19349663) ^ uint(int(c.z) * 83492791));
		float v = float(h & 0xffffu) / 65535.0 * 2.0 - 1.0;
		vec3 w = mix(1.0 - f, f, o);
		n += v * w.x * w.y * w.z;
	}
	return n;
}

void start() {
	uint seed = hash_u(NUMBER * 747796405u + RANDOM_SEED * 2891336453u + INDEX * 277803737u + 1u);
	USERDATA2.w = uintBitsToFloat(seed);
	// tijd in de duur van het systeem (voor start-curves)
	float tn = emit.x;
	if (tn < 0.0) {
		tn = fract(float(NUMBER) / max(emit.y * emit.z, 0.0001));
	}
	bool ok = true;
	if (emit_d.w > 0.5) {
		// stroom over afstand [A]: aandeel van de maximale stroom, gelijkmatig verdeeld op NUMBER
		float v = length(EMITTER_VELOCITY);
		if (v > emit_vmax) {
			v = 0.0;
		}
		float p = clamp((emit_d.x + emit_d.y * v) / max(emit_d.z, 0.0001), 0.0, 1.0);
		float n0 = floor(float(NUMBER) * p);
		float n1 = floor(float(NUMBER + 1u) * p);
		ok = n1 > n0;
	}
	if (!ok) {
		ACTIVE = false;
		CUSTOM = vec4(0.0, 1e9, 0.0, 0.0);
		USERDATA3 = vec4(0.0);
		TRANSFORM = mat4(vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0, -10000.0, 0.0, 1.0));
	} else {
		float life = max(ev(S_LIFE, tn, rnd(seed, 1u)), 0.0001);
		float speed = ev(S_SPEED, tn, rnd(seed, 2u));
		vec3 size;
		float rs = rnd(seed, 3u);
		if ((flags & F_SIZE3D) != 0) {
			size = vec3(ev(S_SIZE, tn, rs), ev(S_SIZE + 1, tn, rnd(seed, 4u)), ev(S_SIZE + 2, tn, rnd(seed, 5u)));
		} else {
			size = vec3(ev(S_SIZE, tn, rs));
		}
		vec3 rot;
		if ((flags & F_ROT3D) != 0) {
			rot = vec3(ev(S_ROT, tn, rnd(seed, 6u)), ev(S_ROT + 1, tn, rnd(seed, 7u)), ev(S_ROT + 2, tn, rnd(seed, 8u)));
		} else {
			rot = vec3(0.0, 0.0, ev(S_ROT + 2, tn, rnd(seed, 8u)));
		}
		vec4 col = evc(col_mode.x, col_mode.y, tn, rnd(seed, 9u));
		vec3 p = vec3(0.0);
		vec3 d = vec3(0.0, 0.0, 1.0);
		if ((flags & F_SHAPE) != 0) {
			shape_sample(seed, NUMBER, p, d);
		}
		vec3 v = d * speed;
		mat4 em = EMISSION_TRANSFORM;
		if ((flags & F_WORLD) != 0) {
			p = (em * vec4(p, 1.0)).xyz;
			if ((flags & F_SHAPE_SCALE_ONLY) != 0) {
				v = mat3(normalize(em[0].xyz), normalize(em[1].xyz), normalize(em[2].xyz)) * v;
			} else {
				v = mat3(em) * v;    // [M] snelheden schalen mee met de wereldschaal (psdump: Sparks 10-20 × 1,5)
			}
			if ((flags & F_INH) != 0 && length(EMITTER_VELOCITY) <= emit_vmax) {
				v += EMITTER_VELOCITY * ev(S_INH, 0.0, rnd(seed, 14u));   // InheritVelocity Initial [A]
			}
		}
		TRANSFORM = mat4(vec4(size.x, 0.0, 0.0, 0.0), vec4(0.0, size.y, 0.0, 0.0), vec4(0.0, 0.0, size.z, 0.0), vec4(p, 1.0));
		VELOCITY = v;
		COLOR = col;
		USERDATA1 = col;
		USERDATA2.xyz = size;
		USERDATA3 = vec4(rot, life);
		USERDATA4 = vec4(rnd(seed, 30u), rnd(seed, 31u), rnd(seed, 32u), rnd(seed, 33u));
		float sf = ((flags & F_SHEET) != 0) ? ev(S_SFRAME, tn, rnd(seed, 34u)) : 0.0;
		float row = ((flags & F_SHEET_RANDOM_ROW) != 0) ? floor(rnd(seed, 35u) * sheet_p.y) : sheet_p.w;
		USERDATA5 = vec4(sf, row, tn, ev(S_GRAV, tn, rnd(seed, 36u)));
		// draaiing van de uitstoter bij geboorte (Local-uitlijning in wereldruimte) [A]
		USERDATA6 = ((flags & F_WORLD) != 0) ? quat_from_mat(mat3(normalize(em[0].xyz), normalize(em[1].xyz), normalize(em[2].xyz))) : vec4(0.0, 0.0, 0.0, 1.0);
		CUSTOM = vec4(rot.z, 0.0, 0.0, rnd(seed, 40u));
	}
}

void process() {
	float life = USERDATA3.w;
	float age = CUSTOM.y + DELTA;
	if (life <= 0.0 || age >= life) {
		ACTIVE = false;
		CUSTOM.y = age;
	} else {
		CUSTOM.y = age;
		float a = age / life;
		vec4 r = USERDATA4;
		bool world = (flags & F_WORLD) != 0;
		mat4 em = EMISSION_TRANSFORM;
		mat3 eb = world ? mat3(normalize(em[0].xyz), normalize(em[1].xyz), normalize(em[2].xyz)) : mat3(1.0);
		vec3 v = VELOCITY;
		vec3 p = TRANSFORM[3].xyz;
		if (world && CUSTOM.y - DELTA <= 0.0 && length(EMITTER_VELOCITY) <= emit_vmax) {
			// eerste beeld: het deeltje is binnen dit beeld geboren (fract_delta: DELTA = tijd sinds de geboorte); de
			// uitstoter was toen nog EMITTER_VELOCITY × DELTA terug -> een snelle uitstoter laat een doorlopend spoor
			// achter, zoals Unity de uitstoot over het beeld verdeelt [A]
			p -= EMITTER_VELOCITY * DELTA;
		}
		// zwaartekracht (Physics.gravity × gravityModifier) [B]; in Local-simulatie langs lokaal -Y [A]
		v.y -= gravity * USERDATA5.w * DELTA;
		if ((flags & F_FORCE) != 0) {
			vec3 f = vec3(ev(S_FORCE, a, r.w), ev(S_FORCE + 1, a, r.w), ev(S_FORCE + 2, a, r.w));
			if (world && (flags & F_FORCE_WORLD) == 0) {
				f = eb * f;
			}
			v += f * DELTA;
		}
		if ((flags & F_LIM) != 0) {
			float drag = ev(S_DRAG, a, r.w);
			if (drag > 0.0) {
				v *= max(0.0, 1.0 - drag * DELTA);
			}
			// Limit Velocity: het deel boven de grens neemt af met 1 - (1 - dampen)^(dt × 30) [M] psdump van het origineel:
			// Fire (dampen 0,15, sim-dt 1/30) × 0,85 per beeld, Sparks (sim-dt 1/60) × 0,927 ≈ 0,85^0,5
			float k = 1.0 - pow(max(1.0 - limit_p.x, 0.0), DELTA * 30.0);
			if ((flags & F_LIM_SEP) != 0) {
				vec3 lim = abs(vec3(ev(S_LIM, a, r.w), ev(S_LIM + 1, a, r.w), ev(S_LIM + 2, a, r.w)));
				vec3 lv = (world && (flags & F_LIM_WORLD) == 0) ? transpose(eb) * v : v;
				vec3 ex = max(abs(lv) - lim, vec3(0.0));
				lv -= sign(lv) * ex * k;
				v = (world && (flags & F_LIM_WORLD) == 0) ? eb * lv : lv;
			} else {
				float lim = ev(S_LIM, a, r.w);
				float sp = length(v);
				if (sp > lim && sp > 0.0) {
					v *= (sp - (sp - lim) * k) / sp;
				}
			}
		}
		VELOCITY = v;
		vec3 vol = vec3(0.0);
		float sm = 1.0;
		if ((flags & F_VEL) != 0) {
			vol = vec3(ev(S_VEL, a, r.z), ev(S_VEL + 1, a, r.z), ev(S_VEL + 2, a, r.z));
			if (world && (flags & F_VEL_WORLD) == 0) {
				vol = eb * vol;
			}
			sm = ev(S_SPDMOD, a, r.z);
			vec3 center = (world ? em[3].xyz : vec3(0.0)) + eb * vec3(ev(S_OFF, a, r.z), ev(S_OFF + 1, a, r.z), ev(S_OFF + 2, a, r.z));
			if ((flags & F_ORBITAL) != 0) {
				vec3 w = vec3(ev(S_ORB, a, r.z), ev(S_ORB + 1, a, r.z), ev(S_ORB + 2, a, r.z)) * DELTA * sm;
				vec3 rel = p - center;
				rel = rotate_axis(rel, eb[0], w.x);
				rel = rotate_axis(rel, eb[1], w.y);
				rel = rotate_axis(rel, eb[2], w.z);
				p = center + rel;
			}
			float rad = ev(S_RAD, a, r.z);
			if (rad != 0.0 && length(p - center) > 1e-5) {
				vol += normalize(p - center) * rad;
			}
		}
		vec3 vt = (v + vol) * sm;
		p += vt * DELTA;
		if ((flags & F_NOISE) != 0) {
			// Noise: zachte 3D-ruis als extra snelheid [A] (Unity: curl-ruis, positionAmount × strength)
			float fq = noise_p.x;
			float st = ev(S_NOISE, a, r.w) * ev(S_NPOS, a, r.w);
			vec3 sv = vec3(st);
			if ((flags & F_NOISE3) != 0) {
				sv = vec3(ev(S_NOISE, a, r.w), ev(S_NOISE + 1, a, r.w), ev(S_NOISE + 2, a, r.w)) * ev(S_NPOS, a, r.w);
			}
			vec3 q = p * fq + vec3(r.x, r.y, r.z) * 37.0 + vec3(TIME * ev(S_NSCROLL, a, r.w));
			vec3 nv = vec3(vnoise(q), vnoise(q + vec3(31.4, 17.1, 5.9)), vnoise(q + vec3(-11.3, 41.7, 23.2)));
			p += nv * sv * DELTA;
		}
		// grootte; Hierarchy: × de huidige wereldschaal van de uitstoter, zoals Unity bij het tekenen doet [M] psdump
		// (startSize blijft 0,7 bij lossyScale 2)
		vec3 size = USERDATA2.xyz;
		if (world && (flags & F_SHAPE_SCALE_ONLY) == 0) {
			size *= length(em[0].xyz);
		}
		if ((flags & F_SOL) != 0) {
			if ((flags & F_SOL3) != 0) {
				size *= vec3(ev(S_SOL, a, r.x), ev(S_SOL + 1, a, r.x), ev(S_SOL + 2, a, r.x));
			} else {
				size *= ev(S_SOL, a, r.x);
			}
		}
		// draaiing (rad/s)
		vec3 rot = USERDATA3.xyz;
		if ((flags & F_ROL) != 0) {
			if ((flags & F_ROL3) != 0) {
				rot += vec3(ev(S_ROL, a, r.y), ev(S_ROL + 1, a, r.y), ev(S_ROL + 2, a, r.y)) * DELTA;
			} else {
				rot.z += ev(S_ROL + 2, a, r.y) * DELTA;
			}
			USERDATA3.xyz = rot;
		}
		// kleur
		vec4 col = USERDATA1;
		if ((flags & F_COL) != 0) {
			col *= evc(col_mode.z, col_mode.w, a, r.x);
		}
		COLOR = col;
		// frame (Texture Sheet Animation) [B] frameOverTime × frames × cycli, + startFrame
		float frame = 0.0;
		if ((flags & F_SHEET) != 0) {
			float frames = sheet_p.z > 0.5 ? sheet_p.x : sheet_p.x * sheet_p.y;
			float ft;
			if (sheet_q.y > 1.5) {
				ft = age * sheet_q.z / frames;
			} else {
				ft = ev(S_FRAME, fract(a * sheet_q.x), r.y);
			}
			frame = floor(clamp(ft + USERDATA5.x, 0.0, 0.99999) * frames);
			if (sheet_p.z > 0.5) {
				frame += USERDATA5.y * sheet_p.x;
			}
		}
		mat3 b;
		// teken-encodering
		if ((flags & F_LOCAL_ALIGN) != 0) {
			// Unity: Quaternion.Euler(x, y, z) (ZXY); na de X-spiegeling (export x, -y, -z) dezelfde volgorde [A]
			// (Aura: x = -90° zet de cilinder rechtop; de sikkel van het zwaard volgt de kijkrichting van het model)
			b = euler_yxz(rot) * mat3(vec3(size.x, 0.0, 0.0), vec3(0.0, size.y, 0.0), vec3(0.0, 0.0, size.z));
			if (world) {
				b = mat_from_quat(USERDATA6) * b;
			}
		} else {
			b = mat3(vec3(size.x, 0.0, 0.0), vec3(0.0, size.y, 0.0), vt);
		}
		TRANSFORM = mat4(vec4(b[0], 0.0), vec4(b[1], 0.0), vec4(b[2], 0.0), vec4(p, 1.0));
		CUSTOM.x = rot.z;
		CUSTOM.z = frame;
	}
}
