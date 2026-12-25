// De lucht van Megabonk: een cubemap die in het origineel is gemeten (megabonk/re/meter, scenario lucht, stap skycube).
// De meting bevat alles wat de shader "Skybox/Cubemap Extended" van het spel doet (belichting, draaiing, verschuiving,
// mist naar de horizon) en staat al in Godot-assen, dus hier alleen opzoeken. Scherp (Point) zoals het origineel.
shader_type sky;

uniform samplerCube sky_tex : source_color, filter_nearest;

void sky() {
	COLOR = texture(sky_tex, EYEDIR).rgb;
}
