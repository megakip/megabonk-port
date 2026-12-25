extends RefCounted
## Schermfoto zoals op het scherm. Het project mengt 2D lineair (rendering/viewport/hdr_2d, zoals Unity in lineaire
## kleur), dus het beeld van de viewport is lineair (RGBAH). Deze functie zet het om naar sRGB (RGBA8), net als de
## laatste stap naar het scherm. Gebruik: SHOT.image(get_viewport()) in plaats van get_viewport().get_texture().get_image().

static var _lut := PackedByteArray()        # 16-bit lineaire waarde -> sRGB-byte


static func image(vp: Viewport) -> Image:
	var img := vp.get_texture().get_image()
	if img == null or img.is_empty():
		return img
	if img.get_format() not in [Image.FORMAT_RGBAH, Image.FORMAT_RGBAF, Image.FORMAT_RGBH, Image.FORMAT_RGBF]:
		return img                              # al sRGB (8 bit)
	if _lut.is_empty():
		_lut.resize(65536)
		for i in 65536:
			var c := i / 65535.0
			var s := c * 12.92 if c < 0.0031308 else 1.055 * pow(c, 1.0 / 2.4) - 0.055
			_lut[i] = clampi(int(s * 255.0 + 0.5), 0, 255)
	img.convert(Image.FORMAT_RGBAF)
	var f := img.get_data().to_float32_array()
	var out := PackedByteArray()
	out.resize(f.size())
	for i in range(0, f.size(), 4):
		out[i] = _lut[clampi(int(f[i] * 65535.0 + 0.5), 0, 65535)]
		out[i + 1] = _lut[clampi(int(f[i + 1] * 65535.0 + 0.5), 0, 65535)]
		out[i + 2] = _lut[clampi(int(f[i + 2] * 65535.0 + 0.5), 0, 65535)]
		out[i + 3] = clampi(int(f[i + 3] * 255.0 + 0.5), 0, 255)      # alfa blijft lineair
	return Image.create_from_data(img.get_width(), img.get_height(), false, Image.FORMAT_RGBA8, out)
