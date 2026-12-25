// Toon-shader voor de materialen van Megabonk. Gemaakt door mb_godot_export.py.
// Nagebouwd uit de echte shader "MK/Toon/Built-in/Standard/Simple + Outline", ForwardBase-pass, variant
// _MK_LIGHT_CEL _MK_WRAPPED_DIFFUSE (+ _MK_SPECULAR_ISOTROPIC, _MK_RIM_DEFAULT) DIRECTIONAL FOG_EXP2
// (megabonk/re/shaders/MK_Toon_Built-in_Standard_Simple_+_Outline: s0p0_pass_ps_b1596, b1601, b1606) [B]:
//   w = verzadigd(N.L) x 0,5 + 0,5; k = smoothstep(T - S/2 - fw, T + S/2 + fw, w^2)   (T _LightThreshold,
//   S _DiffuseSmoothness, fw = fwidth(w^2): een zachte rand van 1 pixel)
//   direct = lichtkleur x (albedo + glans) x mix(_GoochDarkColor, _GoochBrightColor, k)
//   indirect = albedo x omgevingslicht x mix(helderheid(direct), 1, _IndirectFade)
//   glans: pow(N.H, 2^(_Smoothness x 10 + 1)), cel op 0,5 (_SpecularSmoothness), x _SpecularColor x _SpecularIntensity
//   rand: pow(1 - N.V, _RimSize), cel op 0,5 (_RimSmoothness), mix naar _RimColor met _RimColor.a
//   daarna Unity-mist ExponentialSquared. Het licht komt per lamp uit light() (zon, en puntlichten zoals de
//   ForwardAdd-pass); het omgevingslicht telt Godot op (Environment.ambient_light), x AO (SSAO + _IndirectFade).
// Niet-MK-materialen (Unity Standard e.d.): cel = false -> gewoon Lambert.
shader_type spatial;
render_mode cull_back, blend_premul_alpha, depth_draw_opaque;

uniform sampler2D albedo_tex : source_color, filter_nearest_mipmap, repeat_enable, hint_default_white;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform sampler2D emission_tex : source_color, filter_nearest_mipmap, repeat_enable, hint_default_black;
uniform vec4 emission_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform bool emission_map_on = true;
uniform float alpha_cutoff = 0.0;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
uniform bool cel = true;
uniform bool wrapped = true;
uniform float light_threshold = 0.5;
uniform float diffuse_smoothness = 0.0;
uniform vec4 gooch_dark : source_color = vec4(0.501961, 0.501961, 0.501961, 1.0);
uniform vec4 gooch_bright : source_color = vec4(1.0);
uniform float indirect_fade = 1.0;
uniform bool specular_on = false;
uniform float smoothness = 0.0;
uniform float specular_smoothness = 0.0;
uniform vec4 specular_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float specular_intensity = 1.0;
uniform bool rim_on = false;
uniform float rim_size = 1.0;
uniform float rim_smoothness = 0.5;
uniform vec4 rim_color : source_color = vec4(1.0);
// Mist zoals Unity's RenderSettings in Megabonk: ExponentialSquared, f = exp(-(dichtheid x diepte)^2).
global uniform vec4 mb_fog_color : source_color;
global uniform float mb_fog_density;
// Het zonlicht (_WorldSpaceLightPos0 / _LightColor0) en het platte omgevingslicht (RenderSettings.ambientLight).
global uniform vec3 mb_light_dir;
global uniform vec4 mb_light_color : source_color;
global uniform float mb_light_energy;
global uniform vec4 mb_ambient_color : source_color;

float cel_step(float v, float edge, float soft) {
	float fw = fwidth(v);
	float lo = edge - soft * 0.5 - fw;
	float hi = max(edge + soft * 0.5 + fw, lo + 0.00001);
	return smoothstep(lo, hi, v);
}

// MK-cel per licht: geeft (diffuus, glans) zonder albedo
vec3 mk_diffuse(vec3 n, vec3 l, float ndl) {
	if (!cel) {
		return vec3(ndl);
	}
	float w = wrapped ? ndl * 0.5 + 0.5 : ndl;
	float k = cel_step(wrapped ? w * w : w, light_threshold, diffuse_smoothness);
	return mix(gooch_dark.rgb, gooch_bright.rgb, k);
}

float mk_specular(vec3 n, vec3 l, vec3 v) {
	float ndh = clamp(dot(n, normalize(l + v)), 0.0, 1.0);
	return cel_step(pow(ndh, exp2(smoothness * 10.0 + 1.0)), 0.5, specular_smoothness);
}

void fragment() {
	vec2 uv = UV * uv_scale + uv_offset;
	vec4 c = texture(albedo_tex, uv) * albedo_color;
	if (alpha_cutoff > 0.0 && c.a < alpha_cutoff) {
		discard;
	}
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	// _IndirectFade: het omgevingslicht x mix(helderheid(direct zonlicht), 1, fade); via AO, want Godot telt het
	// omgevingslicht (ambient_light, x albedo) zelf op. Het zonlicht zelf komt uit light().
	vec3 l = normalize((VIEW_MATRIX * vec4(mb_light_dir, 0.0)).xyz);
	float ndl = clamp(dot(n, l), 0.0, 1.0);
	vec3 g = mk_diffuse(n, l, ndl);
	vec3 spec = (cel && specular_on) ? specular_color.rgb * specular_intensity * mk_specular(n, l, v) * PI : vec3(0.0);
	vec3 direct = mb_light_color.rgb * mb_light_energy * (c.rgb + spec) * g;
	AO = mix(dot(direct, vec3(0.2126, 0.7152, 0.0722)), 1.0, indirect_fade);
	AO_LIGHT_AFFECT = 0.0;
	vec3 albedo = c.rgb;
	vec3 emit = (emission_map_on ? texture(emission_tex, uv).rgb : vec3(1.0)) * emission_color.rgb;
	if (rim_on) {
		float r = cel_step(pow(1.0 - clamp(dot(v, n), 0.0, 1.0), rim_size), 0.5, rim_smoothness) * rim_color.a;
		albedo *= 1.0 - r;
		emit += rim_color.rgb * r;
	}
	ALBEDO = albedo;
	EMISSION = emit;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.0;
	FOG = vec4(mb_fog_color.rgb, 1.0 - exp(-pow(mb_fog_density * -VERTEX.z, 2.0)));
	ALBEDO *= 0.96 * c.a;
	ALPHA = 0.04 + 0.96 * c.a;
}

void light() {
	// LIGHT_COLOR = kleur x sterkte x PI in Godot; Unity: _LightColor0 (zonder PI)
	vec3 lc = LIGHT_COLOR / PI;
	float atten = LIGHT_IS_DIRECTIONAL ? 1.0 : ATTENUATION;
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	DIFFUSE_LIGHT += lc * mk_diffuse(NORMAL, LIGHT, ndl) * atten;
	if (cel && specular_on) {
		SPECULAR_LIGHT += lc * specular_color.rgb * specular_intensity * mk_specular(NORMAL, LIGHT, VIEW) * PI
			* mk_diffuse(NORMAL, LIGHT, ndl) * atten;
	}
}
