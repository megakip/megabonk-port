// Teken-shader voor Unity-deeltjes (ParticleSystemRenderer) en hun materialen. scripts/fx/unity_fx.gd maakt per
// variant de kop: render_mode (blend), #define TEX_FILTER/TEX_REPEAT en één KIND_*:
//   KIND_GLOW         Archanor VFX/Retro Arsenal/BasicGlow (en BasicGlowUI, TextGlow) [B] DXBC re/shaders:
//                     rgb = vertexkleur × _ExtraGlow × _Tint × textuur, alfa = textuur.a × vertexkleur.a, mist erover
//   KIND_DISINTEGRATE Retro Arsenal/Disintegrate [B]: kleur als GLOW, alfa = smoothstep van (tex.a × v.a − tex.a ×
//                     (1 − ramp)) / (1 − tex.a × (1 − ramp))
//   KIND_BEAM         Retro Arsenal/Beam en BeamDouble [B]: rollende textuur(en) (_ScrollSpeed × _Time.y)
//   KIND_UNLIT        Particles/Standard Unlit, Sprites/Default, Legacy Particles: textuur × _Color × vertexkleur
// Deeltjes-encodering: zie unity_particles.gdshader. draw_mode: 0 billboard (camera-vlak), 1 stretched,
// 2 horizontaal, 3 verticaal, 4 mesh/eigen draaiing, 5 naar de camera (Facing), 6 vaste mesh (geen deeltjes).
render_mode unshaded, cull_disabled, depth_draw_never, skip_vertex_transform, BLEND_MODE;

uniform sampler2D tex : source_color, TEX_FILTER, TEX_REPEAT;
uniform sampler2D tex2 : source_color, TEX_FILTER, repeat_enable;
uniform vec4 tex_st = vec4(1.0, 1.0, 0.0, 0.0);
uniform vec4 tex2_st = vec4(1.0, 1.0, 0.0, 0.0);
uniform vec4 tint : source_color = vec4(1.0);
uniform float glow = 1.0;
uniform vec4 scroll = vec4(0.0);          // Beam: xy = _ScrollSpeed, zw = _ScrollSpeed2
uniform float color_mult = 1.0;           // Legacy Particles: 2
uniform int draw_mode = 0;
uniform vec4 sheet = vec4(1.0, 1.0, 0.0, 0.0);      // tegels x, y, aan
uniform vec4 rparams = vec4(2.0, 0.0, 0.0, 0.5);   // lengthScale, velocityScale, minParticleSize, maxParticleSize
uniform vec4 flip = vec4(0.0);            // flip U, flip V (aandeel deeltjes)
uniform vec3 pivot = vec3(0.0);
uniform vec4 stretch = vec4(0.0);        // Trails als streep: x = 1 achter het deeltje, y = breedte × (widthOverTrail)
uniform bool vertex_srgb = true;          // ParticleSystemRenderer.m_ApplyActiveColorSpace
uniform bool use_fog = true;
global uniform vec4 mb_fog_color : source_color;
global uniform float mb_fog_density;

varying vec4 vcol;
varying vec2 vuv;
varying vec2 vuv2;

vec3 srgb_to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

void vertex() {
	vec3 center = MODEL_MATRIX[3].xyz;
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	vec2 uv = UV;
	float fl = INSTANCE_CUSTOM.w;
	if (fl < flip.x) {
		uv.x = 1.0 - uv.x;
	}
	if (fract(fl * 7.31 + 0.13) < flip.y) {
		uv.y = 1.0 - uv.y;
	}
	vec3 wpos;
	if (draw_mode == 4 || draw_mode == 6) {
		wpos = (MODEL_MATRIX * vec4(VERTEX + pivot, 1.0)).xyz;
		NORMAL = normalize((VIEW_MATRIX * vec4(mat3(MODEL_MATRIX) * NORMAL, 0.0)).xyz);
	} else {
		float sx = length(MODEL_MATRIX[0].xyz);
		float sy = length(MODEL_MATRIX[1].xyz);
		// Max/Min Particle Size: deel van de schermhoogte [B] renderer, [A] maat = grootste zijde
		float depth = max(-(VIEW_MATRIX * vec4(center, 1.0)).z, 0.001);
		float frac = max(sx, sy) * PROJECTION_MATRIX[1][1] * 0.5 / depth;
		float k = 1.0;
		if (rparams.w > 0.0 && frac > rparams.w) {
			k = rparams.w / frac;
		} else if (rparams.z > 0.0 && frac < rparams.z && frac > 0.0) {
			k = rparams.z / frac;
		}
		sx *= k;
		sy *= k;
		vec2 c = VERTEX.xy + pivot.xy;
		vec3 right;
		vec3 up;
		if (draw_mode == 1) {
			vec3 vel = MODEL_MATRIX[2].xyz;
			float sp = length(vel);
			// ook een heel kleine snelheid geeft de richting (TreasureCircleRays: 0,0001 met Limit Velocity 0 [B])
			vec3 dir = sp > 1e-12 ? vel / sp : INV_VIEW_MATRIX[1].xyz;
			vec3 tocam = normalize(cam - center);
			vec3 side = cross(dir, tocam);
			if (length(side) < 1e-4) {
				side = INV_VIEW_MATRIX[0].xyz;
			}
			side = normalize(side);
			if (stretch.x > 0.0) {
				// Trails als streep achter het deeltje, nooit langer dan het stuk dat het al vloog (leeftijd x
				// snelheid) [A]; textuur: v langs de beweging (kop = boven), u dwars
				float len = sx * rparams.x + sp * min(rparams.y, INSTANCE_CUSTOM.y);
				right = side * sy * (stretch.y > 0.0 ? stretch.y : 1.0);
				up = dir * len;
				vec3 mid = center - dir * len * 0.5;
				wpos = mid + right * c.x + up * c.y;
			} else {
				// Stretched Billboard [M] RenderDoc kist_rd180 (TreasureCircleRays, 12 stralen): textuur-u langs de
				// snelheid, v dwars (beeld-onder = rechts van de richting op het scherm); lengte = size.y x lengthScale
				// + snelheid x velocityScale, breedte = size.x; het vlak loopt van u = 0 op (-2 x pivot.y) x lengte
				// tot u = 1 op (1 - 2 x pivot.y) x lengte langs de snelheid (pivot.y 0,013: de kop 0,026 x lengte
				// achter het deeltje, bij alle 12 stralen). BeamupSharpBlue (pivot.y 0,5): de streep hangt onder het
				// stijgende deeltje, zoals op de foto's kist_o046/o060 [M].
				float len = sy * rparams.x + sp * rparams.y;
				vec2 q = vec2(VERTEX.x + 0.5, 0.5 - VERTEX.y);
				wpos = center + dir * len * (q.x - 2.0 * pivot.y) + side * sx * (q.y - 0.5 + pivot.x);
			}
		} else {
			if (draw_mode == 2) {
				right = vec3(-1.0, 0.0, 0.0);
				up = vec3(0.0, 0.0, 1.0);
			} else if (draw_mode == 3) {
				vec3 f = cam - center;
				f.y = 0.0;
				f = length(f) > 1e-5 ? normalize(f) : vec3(0.0, 0.0, 1.0);
				up = vec3(0.0, 1.0, 0.0);
				right = normalize(cross(up, f));
			} else if (draw_mode == 5) {
				vec3 f = normalize(cam - center);
				vec3 u0 = abs(f.y) > 0.999 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
				right = normalize(cross(u0, f));
				up = cross(f, right);
			} else {
				right = normalize(INV_VIEW_MATRIX[0].xyz);
				up = normalize(INV_VIEW_MATRIX[1].xyz);
			}
			// rol: tegen de klok in voor positieve waarden (de export draait het Unity-teken om) [A]
			float a = INSTANCE_CUSTOM.x;
			vec2 rc = vec2(c.x * cos(a) - c.y * sin(a), c.x * sin(a) + c.y * cos(a));
			wpos = center + right * rc.x * sx + up * rc.y * sy;
		}
		NORMAL = normalize((VIEW_MATRIX * vec4(cam - center, 0.0)).xyz);
	}
	VERTEX = (VIEW_MATRIX * vec4(wpos, 1.0)).xyz;
	vcol = COLOR;
	if (sheet.z > 0.5) {
		float f = INSTANCE_CUSTOM.z;
		float col = mod(f, sheet.x);
		float row = floor(f / sheet.x);
		uv = (vec2(col, row) + uv) / sheet.xy;
	}
	// Unity _ST (schaal, verschuiving) in Unity-UV (v omhoog) -> Godot-UV (v omlaag)
	vuv = vec2(uv.x * tex_st.x + tex_st.z, 1.0 - ((1.0 - uv.y) * tex_st.y + tex_st.w));
	vuv2 = vec2(uv.x * tex2_st.x + tex2_st.z, 1.0 - ((1.0 - uv.y) * tex2_st.y + tex2_st.w));
}

void fragment() {
	vec4 vc = vcol;
	if (vertex_srgb) {
		vc.rgb = srgb_to_linear(clamp(vc.rgb, 0.0, 1.0));
	}
	vec3 rgb;
	float a;
#if defined(KIND_GLOW)
	vec4 t = texture(tex, vuv);
	rgb = vc.rgb * glow * tint.rgb * t.rgb;
	a = t.a * vc.a;
#elif defined(KIND_DISINTEGRATE)
	vec4 t = texture(tex, vuv);
	float ramp = texture(tex2, vuv2).r;
	float inv = 1.0 - ramp;
	float x = clamp((t.a * vc.a - t.a * inv) / max(1.0 - t.a * inv, 0.0001), 0.0, 1.0);
	a = min(x * x * (3.0 - 2.0 * x), 1.0);
	rgb = vc.rgb * glow * tint.rgb * t.rgb;
#elif defined(KIND_BEAM)
	vec4 t = texture(tex, vuv + TIME * scroll.xy);
	rgb = vc.rgb * glow * tint.rgb * t.rgb;
	a = clamp(t.a * vc.a, 0.0, 1.0);
#elif defined(KIND_BEAM2)
	vec4 t = texture(tex, vuv + TIME * scroll.xy);
	vec4 t2 = texture(tex2, vuv2 + TIME * 1.25 * scroll.zw);
	rgb = vc.rgb * glow * tint.rgb * t.rgb * t2.rgb;
	a = clamp(t.a * t2.a * vc.a, 0.0, 1.0);
#else
	vec4 t = texture(tex, vuv);
	vec4 c = t * tint * vc * color_mult;
	rgb = c.rgb;
	a = clamp(c.a, 0.0, 1.0);
#endif
#if defined(PREMUL)
	rgb *= a;
#endif
#if defined(ADD_ONE)
	// Unity "Blend One One": alfa telt niet mee (Godot blend_add = dst + ALBEDO × ALPHA)
	a = 1.0;
#endif
	ALBEDO = rgb;
	ALPHA = a;
	if (use_fog) {
		FOG = vec4(FOG_COLOR, 1.0 - exp(-pow(mb_fog_density * -VERTEX.z, 2.0)));
	}
}
