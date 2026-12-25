// Pictogrammen van de minimap en boven shrines: "Custom/MinimapIconInstancedCutoutColor" en
// "Custom/WorldIconInstancedCutoutColor" (megabonk/re/shaders/Custom_MinimapIconInstancedCutoutColor, ps b0006) [B]:
// geen licht, geen mist; kleur = textuur x _Color, weg onder _Cutoff. Gemaakt door mb_godot_export.py.
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

uniform sampler2D albedo_tex : source_color, filter_nearest, repeat_disable, hint_default_white;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform float alpha_cutoff = 0.5;

void fragment() {
	vec4 c = texture(albedo_tex, UV) * albedo_color;
	if (c.a < alpha_cutoff) {
		discard;
	}
	ALBEDO = c.rgb;
}
