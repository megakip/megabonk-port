// Vijand-shader: dezelfde toon-look als res://shaders/mb_toon.gdshader (MK Toon in het origineel),
// plus per-exemplaar gegevens uit de MultiMesh:
//   COLOR (instance color)      = debuff-kleur (EnemyRenderer: Freeze/Stun/Echo albedo), rgb vermenigvuldigt de albedo
//   INSTANCE_CUSTOM.x           = witte flits bij een treffer (Enemy.Damage → whiteMaterial, 0,08 s)
//   INSTANCE_CUSTOM.y           = oplossen bij de dood (EnemyDissolve, 0 → 1 in 0,3 s): het materiaal m_disintegration,
//                                 shader Custom/DissolveInstanced_Cutout [B] (megabonk/re/shaders): egaal _Color (wit),
//                                 zonder licht en mist; weg waar DissolveNoise.r < voortgang; hoekpunten langs de normaal
//                                 sin(10 y + 20 a) x _DisplacementStrength (EnemyDissolve: 0,15 x a). Eerder groen met
//                                 korrelige gaatjes: in het origineel is een goblin het beeld na de dood wit en na ~8
//                                 beelden weg [M] beeld_fx_sterven
//   INSTANCE_CUSTOM.z           = debuff-'specular'-kleur als index (0 geen, 1 Freeze, 2 Stun, 3 Echo)
shader_type spatial;
render_mode diffuse_toon, specular_disabled, cull_back;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform sampler2D emission_tex : source_color, filter_linear_mipmap, repeat_enable, hint_default_black;
uniform vec4 emission_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform sampler2D dissolve_noise : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;   // sRGB zoals Unity (lineaire kleurruimte) [A]
uniform vec4 dissolve_color : source_color = vec4(1.0);

global uniform vec4 mb_fog_color : source_color;
global uniform float mb_fog_density;
varying vec4 v_custom;
varying vec3 v_tint;

// EnemyRenderer ctor: specular-kleuren Freeze #009A9A, Stun #918200, Echo #00D182
const vec3 SPEC_FREEZE = vec3(0.0, 0.604, 0.604);
const vec3 SPEC_STUN = vec3(0.569, 0.510, 0.0);
const vec3 SPEC_ECHO = vec3(0.0, 0.820, 0.510);

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void vertex() {
	v_custom = INSTANCE_CUSTOM;
	v_tint = COLOR.rgb;
	if (INSTANCE_CUSTOM.y > 0.0) {
		float a = INSTANCE_CUSTOM.y;
		VERTEX += NORMAL * (sin(VERTEX.y * 10.0 + a * 20.0) * (0.15 * a));
	}
}

void fragment() {
	vec4 c = texture(albedo_tex, UV) * albedo_color;
	if (v_custom.y > 0.0) {
		if (texture(dissolve_noise, UV).r - v_custom.y < 0.0) {
			discard;
		}
	}
	vec3 alb = c.rgb * v_tint;
	vec3 spec = vec3(0.0);
	if (v_custom.z > 0.5 && v_custom.z < 1.5) { spec = SPEC_FREEZE; }
	else if (v_custom.z > 1.5 && v_custom.z < 2.5) { spec = SPEC_STUN; }
	else if (v_custom.z > 2.5) { spec = SPEC_ECHO; }
	ALBEDO = mix(alb, vec3(1.0), v_custom.x);
	EMISSION = texture(emission_tex, UV).rgb * emission_color.rgb + spec * 0.35 + vec3(v_custom.x * 0.5);
	ROUGHNESS = 1.0;
	// Unity ExponentialSquared-mist (globale uniforms van stage.gd, zoals mb_toon)
	FOG = vec4(mb_fog_color.rgb, 1.0 - exp(-pow(mb_fog_density * -VERTEX.z, 2.0)));
	if (v_custom.y > 0.0) {
		// oplos-materiaal: alleen _Color, geen licht en geen mist [B]
		ALBEDO = vec3(0.0);
		EMISSION = dissolve_color.rgb;
		FOG = vec4(0.0);
	}
}
