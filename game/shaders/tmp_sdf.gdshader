shader_type canvas_item;
render_mode blend_premul_alpha;

// TextMeshPro "TextMeshPro/Distance Field" (TMP_SDF.shader) voor Label/RichTextLabel met een TMP-atlasfont
// (scripts/ui/unity_ui.gd: tmp_font, apply_text_style). Zelfde rekenwerk als het origineel:
//   scale = (1 / |pixelSize|) * xScale * _GradientScale * (_Sharpness + 1)   (1/|pixelSize| = sqrt(2) * pixels per eenheid)
//   gezicht: sd = (bias - c) * scale, GetColor (rand/outline), _FaceTex op de lettertekenrechthoek (uv2 0..1)
//   underlay (schaduw): zelfde atlas, verschoven met _UnderlayOffset * ratioC * _GradientScale texels, verdikt met dilate
// De atlas is de originele TMP-atlas (één kanaal, afstand 0,5 + d / (2 * _GradientScale) per texel). Alleen tekens uit
// die atlas (herkend aan de maat van de textuur: alle atlassen onder elkaar + 1 rij) krijgen dit; TMP-sprites (tekens
// uit het sprite-blad) en plaatjes in de tekst ([img]) worden gewoon getekend.

uniform vec2 atlas_size = vec2(1024.0, 1025.0);
uniform float gradient_scale = 13.0;
uniform float sharpness = 0.0;
uniform float ratio_a = 1.0;
uniform float ratio_c = 1.0;
uniform float weight = 0.0;              // (_WeightNormal / 4 + _FaceDilate) * ratioA * 0.5
uniform float outline_width = 0.0;
uniform float outline_softness = 0.0;
uniform vec4 face_color = vec4(1.0);     // lineair, zoals Unity het materiaal doorgeeft
uniform vec4 outline_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform bool underlay = false;
uniform vec4 underlay_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform vec2 underlay_offset = vec2(0.0); // _UnderlayOffsetX / Y (Unity: y omhoog)
uniform float underlay_dilate = 0.0;
uniform float underlay_softness = 0.0;
uniform bool use_face_tex = false;
// Unity: Point-filter met mipmaps (Gradient5: filter 0, mips): bij kleine of smalle tekens een kleinere mip, de
// dichtstbijzijnde (floor(lod + 0,5)); textureLod met een heel getal geeft precies die mip
uniform sampler2D face_tex : source_color, filter_nearest_mipmap, repeat_disable;
// FontShine/FontShine2 (alagard Shine, PixterGranularUnderlayShine): Bilinear met mips, Repeat (texture_settings) [B]
uniform bool face_linear = false;
uniform sampler2D face_tex_linear : source_color, filter_linear_mipmap, repeat_enable;
uniform vec2 face_speed = vec2(0.0);     // _FaceUVSpeedX / Y
uniform vec2 sprite_sheet_size = vec2(512.0, 512.0);   // EmojiOne-bladen (psd_EmojiOne/2: 512 x 512)
// Godot zet Controls op hele pixels en rondt het centreren af; TMP niet. unity_ui.gd (_tmp_shift) rekent per Label
// uit hoeveel de tekst moet schuiven om op de TMP-plek te staan (een deel van een pixel).
instance uniform vec2 text_shift = vec2(0.0);

varying vec4 vert_color;
varying vec2 local_uv;

// bilineair zoals de GPU, maar zelf (de tekst-node staat op 'nearest', de projectstandaard); TEXTURE kan niet als
// argument naar een functie, daarom een macro
#define SDF_AT(OUT, UVP) { \
	vec2 p_ = (UVP) * atlas_size - 0.5; \
	vec2 i_ = floor(p_); \
	vec2 f_ = p_ - i_; \
	ivec2 a_ = ivec2(i_); \
	ivec2 m_ = ivec2(atlas_size) - ivec2(1); \
	float s00_ = texelFetch(TEXTURE, clamp(a_, ivec2(0), m_), 0).r; \
	float s10_ = texelFetch(TEXTURE, clamp(a_ + ivec2(1, 0), ivec2(0), m_), 0).r; \
	float s01_ = texelFetch(TEXTURE, clamp(a_ + ivec2(0, 1), ivec2(0), m_), 0).r; \
	float s11_ = texelFetch(TEXTURE, clamp(a_ + ivec2(1, 1), ivec2(0), m_), 0).r; \
	OUT = mix(mix(s00_, s10_, f_.x), mix(s01_, s11_, f_.x), f_.y); \
}

void vertex() {
	VERTEX += text_shift;
	vert_color = COLOR;
	// hoek van de rechthoek (Godot tekent een teken als rechthoek met hoeken (0,0) (0,1) (1,1) (1,0))
	int vid = VERTEX_ID % 4;
	local_uv = vec2((vid == 2 || vid == 3) ? 1.0 : 0.0, (vid == 1 || vid == 2) ? 1.0 : 0.0);
}

void fragment() {
	if (textureSize(TEXTURE, 0) == ivec2(atlas_size)) {
		vec2 tp = UV * atlas_size;
		// texels per schermpixel; TMP: 1/|pixelSize| = sqrt(2) * pixels per eenheid, xScale = eenheden per texel
		float tpp = 0.5 * (length(dFdx(tp)) + length(dFdy(tp)));
		float scale = 1.41421356 * gradient_scale * (sharpness + 1.0) / max(tpp, 1e-6);
		float bias = (0.5 - weight) + 0.5 / scale;
		float c;
		SDF_AT(c, UV)
		float sd = (bias - c) * scale;
		float outline = outline_width * ratio_a * scale;
		float softness = outline_softness * ratio_a * scale;

		vec4 fc = face_color;
		fc.rgb *= vert_color.rgb;
		if (use_face_tex) {
			vec2 fuv = local_uv + vec2(face_speed.x, -face_speed.y) * TIME;
			if (face_linear) {
				fc *= texture(face_tex_linear, fuv);
			} else {
				vec2 fts = vec2(textureSize(face_tex, 0));
				float rho = max(length(dFdx(local_uv) * fts), length(dFdy(local_uv) * fts));
				float lod = max(floor(log2(max(rho, 1e-6)) + 0.5), 0.0);
				fc *= textureLod(face_tex, fuv, lod);
			}
		}
		vec4 oc = outline_color;
		// TMPro.cginc GetColor
		float face_alpha = 1.0 - clamp((sd - outline * 0.5 + softness * 0.5) / (1.0 + softness), 0.0, 1.0);
		float outline_alpha = clamp(sd + outline * 0.5, 0.0, 1.0) * sqrt(min(1.0, outline));
		fc.rgb *= fc.a;
		oc.rgb *= oc.a;
		fc = mix(fc, oc, outline_alpha);
		fc *= face_alpha;

		if (underlay) {
			float b_scale = scale / (1.0 + underlay_softness * ratio_c * scale);
			float b_bias = (0.5 - weight) * b_scale - 0.5 - underlay_dilate * ratio_c * 0.5 * b_scale;
			// Unity: uv - offset (v omhoog); hier v omlaag
			vec2 off = vec2(-underlay_offset.x, underlay_offset.y) * ratio_c * gradient_scale / atlas_size;
			float d;
			SDF_AT(d, UV + off)
			d *= b_scale;
			vec4 uc = underlay_color;
			uc.rgb *= uc.a;
			fc += uc * clamp(d - b_bias, 0.0, 1.0) * (1.0 - fc.a);
		}
		COLOR = fc * vert_color.a;
	} else {
		// geen teken uit de atlas: zelf de textuur nemen (Godot rekent hier anders de MSDF-alfa van het font uit).
		// TMP-sprites (tekens uit het sprite-blad, tmp_font) krijgen geen tekstkleur, alleen de alfa (TMP: wit).
		vec4 tx = texture(TEXTURE, UV);
		if (textureSize(TEXTURE, 0) == ivec2(sprite_sheet_size)) {
			// teken uit een MSDF-font: Godot leest de textuur zonder sRGB-omzetting; zelf naar lineair (zoals Unity)
			tx.rgb = mix(tx.rgb / 12.92, pow((tx.rgb + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), tx.rgb));
			COLOR = tx * vec4(1.0, 1.0, 1.0, vert_color.a);
		} else {
			COLOR = tx * vert_color;
		}
		COLOR.rgb *= COLOR.a;
	}
}
