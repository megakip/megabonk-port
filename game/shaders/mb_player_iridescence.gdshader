// De statuskleur van de speler (PlayerRenderer.RefreshStatusEffectColor: MK Toon "Iridescence" op de spelermaterialen,
// kopieën van m_player_preset met _MK_IRIDESCENCE_DEFAULT, _IridescenceSize 0,18, _IridescenceSmoothness 0,5, geen ramp =
// "white") [B]. Uit de echte shader (megabonk/re/shaders/MK_Toon_Built-in_Standard_Simple_+_Outline, s0p0_pass_ps_b1271):
//   f = pow(1 - verzadigd(V.N), _IridescenceSize); t = smoothstep(0,5 - S/2 - fw, 0,5 + S/2 + fw, f) (fw = fwidth(f))
//   kleur = lerp(kleur, t x _IridescenceColor.rgb, t x _IridescenceColor.a)
// Dat is gewoon alfa-mengen van (t x kleur, t x alfa) over het lichaam, dus hier als tweede laag over dezelfde mesh
// (player_outline.gd), net vóór de rest van het doorzichtige werk. De Unity-mist komt in het origineel ná het mengen;
// mist is lineair, dus de mist op deze laag zelf geeft hetzelfde.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled, fog_disabled;

uniform vec4 iridescence_color : source_color = vec4(0.0);
uniform float iridescence_size = 0.18;
uniform float iridescence_smoothness = 0.5;
// zoals het lichaam (mb_toon.gdshader): weggeknipte stukken krijgen ook geen kleur
uniform sampler2D albedo_tex : source_color, filter_nearest_mipmap, repeat_enable, hint_default_white;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform float alpha_cutoff = 0.0;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
global uniform vec4 mb_fog_color : source_color;
global uniform float mb_fog_density;

void vertex() {
	// dezelfde plek op het scherm, een fractie dichter bij de camera: geen gespikkel tegen de diepte van het lichaam
	vec4 vp = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vp.xyz *= 0.9995;
	POSITION = PROJECTION_MATRIX * vp;
}

void fragment() {
	if (alpha_cutoff > 0.0 && (texture(albedo_tex, UV * uv_scale + uv_offset) * albedo_color).a < alpha_cutoff) {
		discard;
	}
	float f = pow(1.0 - clamp(dot(normalize(VIEW), normalize(NORMAL)), 0.0, 1.0), iridescence_size);
	float fw = fwidth(f);
	float t = smoothstep(0.5 - iridescence_smoothness * 0.5 - fw, 0.5 + iridescence_smoothness * 0.5 + fw, f);
	vec3 c = t * iridescence_color.rgb;
	ALBEDO = mix(c, mb_fog_color.rgb, 1.0 - exp(-pow(mb_fog_density * -VERTEX.z, 2.0)));
	ALPHA = t * iridescence_color.a;
}
