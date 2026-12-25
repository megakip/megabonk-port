// Draaiende blauwe portaalschijf (PortalBlue). In het origineel deeltjes ("Center", "Sparks");
// die zijn niet omgezet, dus een eenvoudige namaak [A].
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

global uniform vec4 mb_fog_color : source_color;
global uniform float mb_fog_density;
uniform vec4 color_inner : source_color = vec4(0.25, 0.6, 1.0, 1.0);
uniform vec4 color_outer : source_color = vec4(0.05, 0.2, 1.0, 1.0);
uniform float strength = 1.0;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	if (r > 1.0) {
		discard;
	}
	float a = atan(p.y, p.x);
	float swirl = 0.5 + 0.5 * sin(a * 5.0 + r * 9.0 - TIME * 4.0);
	vec3 c = mix(color_inner.rgb, color_outer.rgb, r) * (0.6 + 0.6 * swirl);
	float edge = smoothstep(1.0, 0.85, r);
	float fogf = 1.0 - exp(-pow(mb_fog_density * -VERTEX.z, 2.0));
	ALBEDO = c * strength * edge * (1.0 - fogf);
	ALPHA = edge;
}
