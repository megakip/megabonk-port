// Hoogtekaart van de minimap: "Custom/MinimapHeightColorGradient" (materiaal m_meshHeight; megabonk/re/shaders/
// Custom_MinimapHeightColorGradient, ps b0047) [B]: t = (wereld-y - _MinDistance) / (_MaxDistance - _MinDistance),
// kleur = mix(_Color, _MaxColor, t), belicht (diffuus + omgevingslicht). Alleen de minimap-camera ziet dit (laag 20).
// Pass-staat van het origineel: Queue Background, ZWrite Off, Cull Back [B] (Shader.m_ParsedForm): het terrein komt als
// eerste en schrijft geen diepte, dus de pictogrammen (AlphaTest) liggen er altijd heel bovenop. Met diepte schrijven
// bedekte een hogere helling een stuk van een pictogram, en dat stuk wisselde per beeld (geflikker). map.gd zet
// render_priority = RENDER_PRIORITY_MIN (Background), maar Godot tekent ondoorzichtige dingen niet zeker in die
// volgorde (gemeten: beeld_minimap, pictogrammen nog langs tegelranden afgesneden). Daarom zakt het terrein hier
// 2000 m: de minimap- en kaartcamera kijken recht omlaag en orthografisch, dus het beeld blijft gelijk, maar elk
// pictogram ligt er voor de diepte-toets boven, in welke volgorde ook (binnen far 9999). De hoogtekleur gebruikt de
// echte hoogte. (POSITION in de clip-ruimte op het verste vlak zetten liet Godot soms beelden overslaan.)
shader_type spatial;
render_mode diffuse_lambert, specular_disabled, fog_disabled, cull_back, depth_draw_never;

uniform vec4 min_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform vec4 max_color : source_color = vec4(0.114543, 0.132412, 0.169811, 1.0);
uniform float min_distance = -150.0;
uniform float max_distance = 150.0;

const float SINK = 2000.0;       // m omlaag, onder alle pictogrammen (terrein -150..150 m)

varying float v_y;

void vertex() {
	v_y = (MODEL_MATRIX * vec4(VERTEX, 1.0)).y;
	VERTEX += inverse(mat3(MODEL_MATRIX)) * vec3(0.0, -SINK, 0.0);
}

void fragment() {
	float t = (v_y - min_distance) / (max_distance - min_distance);
	ALBEDO = mix(min_color.rgb, max_color.rgb, t);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
