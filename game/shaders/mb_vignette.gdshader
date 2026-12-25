// Vignet van het spel (PostProcess-profiel PP, Vignette: Classic, kleur zwart, intensity 0,261, smoothness 0,164,
// roundness 1, rounded uit; megabonk/data/Vignette/Vignette @3034.json) [B]. PPv2-formule (Uber-shader):
//   d = |uv - 0,5| x intensity x 3;  f = (1 - d.d)^(smoothness x 5);  kleur x f   (lineair)
// Hier als vermenigvuldiging over het 3D-beeld (onder de HUD). 2D mengt lineair (rendering/viewport/hdr_2d), dus f zelf.
shader_type canvas_item;
render_mode blend_mul;

uniform float intensity = 0.261;
uniform float smoothness = 0.164;

void fragment() {
	vec2 d = abs(UV - vec2(0.5)) * intensity * 3.0;
	float f = pow(clamp(1.0 - dot(d, d), 0.0, 1.0), smoothness * 5.0);
	COLOR = vec4(vec3(f), 1.0);
}
