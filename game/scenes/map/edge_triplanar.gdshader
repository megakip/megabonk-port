// Rand van de kaart (MapEdges: WorldEdgeBot / WorldEdgeTop) met StageData.triplanarMaterial (m_TerrainForestEdge).
// Waarden uit data/_unity/Material/m_TerrainForestEdge.json: _MainTex ForestTopTexture (boven),
// _MainTexSide Cliffs (zijkant), _Scale 0.015, _SideScale 0.015, _TopSpread 0.82.
// [A] De Unity-shader (triplanar met ruis en vuil) is niet uitgepakt: hier een eenvoudige triplanar-menging
// in wereldcoördinaten met de toon-belichting van de andere materialen.
shader_type spatial;
render_mode diffuse_toon, specular_disabled, cull_back;

uniform sampler2D top_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D side_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform float top_scale = 0.015;
uniform float side_scale = 0.015;
uniform float top_spread = 0.82;

varying vec3 w_pos;
varying vec3 w_nrm;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// Mist zoals Unity in Megabonk (ExponentialSquared); gezet door stage.gd.
global uniform vec4 mb_fog_color : source_color;
global uniform float mb_fog_density;

void fragment() {
	FOG = vec4(mb_fog_color.rgb, 1.0 - exp(-pow(mb_fog_density * -VERTEX.z, 2.0)));
	vec3 n = normalize(w_nrm);
	vec3 side_x = texture(side_tex, w_pos.zy * side_scale).rgb;
	vec3 side_z = texture(side_tex, w_pos.xy * side_scale).rgb;
	vec3 top = texture(top_tex, w_pos.xz * top_scale).rgb;
	float wx = abs(n.x);
	float wz = abs(n.z);
	vec3 side = (side_x * wx + side_z * wz) / max(wx + wz, 0.0001);
	float t = smoothstep(top_spread - 0.1, top_spread + 0.05, n.y);
	ALBEDO = mix(side, top, t) * albedo_color.rgb;
	ROUGHNESS = 1.0;
}
