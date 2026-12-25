// Outline van MK Toon zoals Megabonk hem gebruikt (pass 3 van "MK/Toon/Built-in/Standard/Simple + Outline",
// megabonk/re/shaders/MK_Toon_Built-in_Standard_Simple_+_Outline: s0p3_pass_vs_b3366 / b3368 / b3372, ps b3444) [B].
// Gemaakt door mb_godot_export.py. Een "romp": dezelfde mesh met de achterkant naar voren, naar buiten geschoven.
//   _MK_OUTLINE_HULL_CLIP (bijna alles): in clip-ruimte, xy += normalize(VP x wereldnormaal).xy / scherm x 2 x
//     _OutlineSize x (1,7778 / beeldverhouding) x schermbreedte x 0,00026, zonder x w: ongeveer 25/afstand pixels
//     bij _OutlineSize 50 (dichtbij dik, ver weg dun)
//   zonder dat keyword: in objectruimte, positie += normaal x _OutlineSize x 0,0005
//   _MK_OUTLINE_NOISE: grootte x (1 + _OutlineNoise x (h - 1)), h = hash van de richting van het hoekpunt
//   kleur _OutlineColor, met Unity-mist; bij _MK_ALPHA_CLIPPING dezelfde alpha-cutoff als het materiaal
shader_type spatial;
render_mode unshaded, cull_front, depth_draw_opaque;

uniform float outline_size = 50.0;
uniform vec4 outline_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform bool clip_space = true;
uniform float outline_noise = 0.0;
uniform sampler2D albedo_tex : source_color, filter_nearest_mipmap, repeat_enable, hint_default_white;
uniform float alpha_cutoff = 0.0;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
global uniform vec4 mb_fog_color : source_color;
global uniform float mb_fog_density;

varying float v_depth;

void vertex() {
	float size = outline_size;
	if (outline_noise != 0.0) {
		vec3 d = normalize(vec3(-VERTEX.x, VERTEX.y, VERTEX.z));
		float h = fract(sin(dot(d, vec3(26246.861328, 88296.117188, 8913.5625))) * 987654.5625);
		size = size * (1.0 + outline_noise * (h - 1.0));
	}
	if (clip_space) {
		vec4 view = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
		vec4 clip = PROJECTION_MATRIX * view;
		vec3 nw = normalize(MODEL_NORMAL_MATRIX * NORMAL);
		vec3 nc = normalize(mat3(PROJECTION_MATRIX) * (mat3(VIEW_MATRIX) * nw));
		float aspect = VIEWPORT_SIZE.x / VIEWPORT_SIZE.y;
		clip.xy += nc.xy / VIEWPORT_SIZE * (2.0 * size) * (1.777778 / aspect) * (VIEWPORT_SIZE.x * 0.00026);
		POSITION = clip;
		v_depth = -view.z;
	} else {
		VERTEX += normalize(NORMAL) * size * 0.0005;
		v_depth = -(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).z;
	}
}

void fragment() {
	if (alpha_cutoff > 0.0 && texture(albedo_tex, UV * uv_scale + uv_offset).a < alpha_cutoff) {
		discard;
	}
	ALBEDO = mix(mb_fog_color.rgb, outline_color.rgb, exp(-pow(mb_fog_density * v_depth, 2.0)));
}
