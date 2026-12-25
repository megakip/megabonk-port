// Masker van de interactie-outline (Quick Outline "Custom/Outline Mask" van Megabonk, megabonk/re/shaders/
// Custom_Outline_Mask) [B]: tekent niets (ColorMask 0), schrijft stencil 1 waar het object is, ZTest Always
// (mode OutlineVisible: Outline.UpdateMaterialProperties zet _ZTest 8), Cull Off, ZWrite Off, wachtrij Transparent+100.
// Zo komt de vulling (mb_interact_outline_fill) alleen buiten het silhouet. Gebruikt door interact_outline.gd.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, blend_mix, shadows_disabled, fog_disabled;
stencil_mode write, compare_always, 1;

void fragment() {
	ALBEDO = vec3(0.0);
	ALPHA = 0.0;
}
