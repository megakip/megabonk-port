// Vulling van de interactie-outline (Quick Outline "Custom/Outline Fill" van Megabonk, megabonk/re/shaders/
// Custom_Outline_Fill, vs b0001) [B]: de mesh met gladde normalen (UV3 in Unity; hier de normaal van de kopie die
// interact_outline.gd maakt) in kijkruimte naar buiten: positie += normalize(IT_MV x normaal) x -z x _OutlineWidth
// x 0,001. Dus een vaste dikte op het scherm (breedte 5: 0,005 x afstand). Kleur _OutlineColor, zonder mist en licht.
// Render-staat (mode OutlineVisible): ZTest LessEqual (achter iets anders niet te zien), Cull Off, ZWrite Off,
// Blend SrcAlpha OneMinusSrcAlpha, stencil: alleen waar het masker geen 1 schreef, wachtrij Transparent+110.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, shadows_disabled, fog_disabled;
stencil_mode read, compare_not_equal, 1;

uniform vec4 outline_color : source_color = vec4(1.0);
uniform float outline_width = 5.0;

void vertex() {
	vec3 vp = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 vn = normalize(MODELVIEW_NORMAL_MATRIX * NORMAL);
	vp += vn * (-vp.z) * outline_width * 0.001;
	POSITION = PROJECTION_MATRIX * vec4(vp, 1.0);
}

void fragment() {
	ALBEDO = outline_color.rgb;
	ALPHA = outline_color.a;
}
