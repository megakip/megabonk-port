// Waarschuwingsbol (CircleWarning, prefab WarningSphere met materiaal WarningField).
// Het origineel is een eigen rand/doorsnijdings-shader: _MainColor (1; 0,047; 0; 0,5), _RimPower 0,808
// (D/_unity/Material/WarningField.json). De omzetting heeft die shader niet; dit is een namaak [A]:
// doorzichtig rood, feller aan de rand en waar de bol de grond snijdt (dieptebuffer).
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled;

uniform vec4 main_color : source_color = vec4(1.0, 0.047, 0.0, 0.5);
uniform float rim_power = 0.808;
uniform float intersection_width = 0.6;
global uniform vec4 mb_fog_color : source_color;
global uniform float mb_fog_density;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;

void fragment() {
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float rim = pow(1.0 - ndv, 1.0 / max(rim_power, 0.05));
	float depth = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vec4 view_pos = INV_PROJECTION_MATRIX * ndc;
	view_pos.xyz /= view_pos.w;
	float scene_depth = -view_pos.z;
	float frag_depth = -VERTEX.z;
	float inter = 1.0 - clamp((scene_depth - frag_depth) / intersection_width, 0.0, 1.0);
	ALBEDO = main_color.rgb;
	ALPHA = clamp(main_color.a * 0.45 + rim * 0.45 + inter * 0.75, 0.0, 0.95);
	FOG = vec4(mb_fog_color.rgb, 1.0 - exp(-pow(mb_fog_density * -VERTEX.z, 2.0)));
}
