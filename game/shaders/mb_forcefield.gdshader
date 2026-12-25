// Krachtveld-bol van Megabonk: "Kaima/Depth/ForceField" (megabonk/re/shaders/Kaima_Depth_ForceField, ps b0006) [B]:
// rand = 1 - |dot(normaal, kijkrichting)| x _RimPower, snijlijn = (1 - (scènediepte - diepte)) x _IntersectionPower,
// kleur = max(snijlijn, rand) x _MainColor; blend SrcAlpha/OneMinusSrcAlpha (RenderDoc rd_objecten, rd_shrine_laden) [B].
// _IntersectionPower is 0 in alle 9 materialen (data/_unity/Material/Forcefield_*, WarningField) [B]: de snijlijn
// valt weg, dus geen dieptetextuur. Beide kanten (abs in de rand) [A]: cull uit, geen diepte schrijven.
// Gemaakt door mb_godot_export.py.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec4 main_color : source_color = vec4(1.0);
uniform float rim_power = 1.0;

void fragment() {
	float rim = 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))) * rim_power;
	vec4 c = main_color * rim;
	ALBEDO = c.rgb;
	ALPHA = clamp(c.a, 0.0, 1.0);
}
