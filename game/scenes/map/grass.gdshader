// Gras van de map (GrassChunkManager, materiaal GrassMaterial<Stage>), nagebouwd uit de echte shader
// Custom/GrassShaderOptimized (megabonk/re/shaders/Custom_GrassShaderOptimized, 003_vs + 008_ps) [B]:
//   - geen licht: kleur = textuur.rgb x mix(_BottomColor, _TopColor, y) met y = hoogte van het hoekpunt in de mesh
//     (GrassQuads: 0 .. 1,51, dus de toppen worden lichter dan _TopColor), daarna Unity-mist
//   - wind: wereld-xz += sin(x * freq + t * speed) * cos(z * freq + t * speed) * strength * smoothstep(0,3; 1; y)
//   - verder dan _RenderDistance (xz) van _PlayerPos: niet getekend
//   - textuur sprite_0001 (32 x 32) scherp (Point), zonder mipmaps; alpha-cutoff _Cutoff
// Waarden: megabonk/data/_unity/Material/GrassMaterial*.json. Unity-x is in Godot gespiegeld.
shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D albedo_tex : source_color, filter_nearest, repeat_disable;
uniform vec4 top_color : source_color = vec4(0.219608, 0.317647, 0.14902, 1.0);
uniform vec4 bottom_color : source_color = vec4(0.196078, 0.258824, 0.12549, 1.0);
uniform float cutoff = 0.5;
uniform float wind_frequency = 1.5;
uniform float wind_speed = 0.4;
uniform float wind_strength = 0.75;
uniform float render_distance = 100.0;
uniform vec3 player_pos = vec3(0.0);

// Mist zoals Unity in Megabonk (ExponentialSquared); gezet door stage.gd.
global uniform vec4 mb_fog_color : source_color;
global uniform float mb_fog_density;

varying float v_y;

void vertex() {
	v_y = VERTEX.y;
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (distance(world.xz, player_pos.xz) > render_distance) {
		VERTEX = vec3(0.0, -100000.0, 0.0);
	} else {
		vec2 u = vec2(-world.x, world.z);                       // Unity-wereld-xz
		vec2 ph = u * wind_frequency + vec2(TIME * wind_speed);
		float sway = sin(ph.x) * cos(ph.y) * wind_strength * smoothstep(0.3, 1.0, VERTEX.y);
		world += vec3(-sway, 0.0, sway);                        // Unity (+sway, +sway) -> Godot (-x, +z)
		VERTEX = (inverse(MODEL_MATRIX) * vec4(world, 1.0)).xyz;
	}
}

void fragment() {
	FOG = vec4(mb_fog_color.rgb, 1.0 - exp(-pow(mb_fog_density * -VERTEX.z, 2.0)));
	vec4 t = texture(albedo_tex, UV);
	if (t.a < cutoff) {
		discard;
	}
	ALBEDO = t.rgb * mix(bottom_color.rgb, top_color.rgb, v_y);
}
