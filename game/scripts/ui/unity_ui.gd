extends RefCounted
## Bouwt een scherm uit een UI-dump van het origineel (MbMeter `uidump`, re/meter/src/Interop/UiDump.cs;
## gekopieerd naar res://data/ui/<naam>.json). Elk zichtbaar UI-onderdeel van het echte spel wordt een Control op
## dezelfde plek (canvas 1920 x 1080, oorsprong linksboven, y omlaag), met hetzelfde plaatje en dezelfde tekst:
##   Image Simple/Sliced/Tiled/Filled -> TextureRect / NinePatchRect / TextureProgressBar; zonder sprite een ColorRect
##   RawImage -> TextureRect (uvRect als AtlasTexture)
##   TextMeshProUGUI -> Label (of RichTextLabel bij tags): alagard/NotoSans, style 16 = hoofdletters,
##       UNDERLAY_ON = harde schaduw (offset × GradientScale × grootte / pointSize), OUTLINE = rand
##   CanvasGroup.alpha -> modulate, Mask/RectMask2D -> clip_contents
## Alfa en kleuren gaan 1:1 over: het project mengt 2D in lineaire kleur (rendering/viewport/hdr_2d), net als Unity in
## lineaire kleur. Zo wordt zwart 75 % over wit 137 (in sRGB mengen: 64) [M].
## Gebruik: var ui = UNITY_UI.build(UNITY_UI.load_dump("menu_hoofd"), "UI", root) -> {pad: Control}
## Het pad is het Unity-pad onder het canvas (bv. "Tabs/Menu/Content/Main/Buttons/B_Play").

const FONTS := {
	"alagard SDF": "res://assets/mb/fonts/alagard @128.ttf",
	"NotoSans-Bold SDF": "res://assets/mb/fonts/NotoSans-Bold @132.ttf",
}
const REF_PPU := 100.0          # CanvasScaler.referencePixelsPerUnit (standaard 100) [A]
const TMP_SHADER := "res://shaders/tmp_sdf.gdshader"
## TMP-materialen met een _FaceTex: textuur, _FaceUVSpeedX/Y (data/_unity/Material/<naam>.json) en of de
## textuur bilineair is (true) of Point (Gradient5) (data/_unity/texture_settings.json) [B].
## Alle TMP-materialen: _WeightNormal 0, _WeightBold 0,75, _OutlineSoftness 0, _Sharpness 0 [B].
const TMP_FACE := {
	"alagard SDF Material": ["Gradient5 @75", Vector2.ZERO],
	"alagard_AlwaysOnTop": ["Gradient5 @75", Vector2.ZERO],
	"Alagard_MainMenu": ["Gradient5 @75", Vector2.ZERO],
	"alagard Shine": ["FontShine @932", Vector2(0, 1.25), true],
	"PixterGranularUnderlayShine": ["FontShine2 @118", Vector2(0, 1.0), true],
}

static var _index: Dictionary = {}        # naam -> Array[pad]  (sprites en texturen)
static var _fonts: Dictionary = {}
static var _tex_cache: Dictionary = {}
static var _tmp_assets: Dictionary = {}   # TMP-fontnaam -> TMP_FontAsset-json
static var _tmp_atlases: Dictionary = {}  # TMP-fontnaam -> {img, w, h, oy, ah}
static var _tmp_mats: Dictionary = {}     # sleutel -> ShaderMaterial (tmp_sdf)


static func load_dump(screen: String) -> Dictionary:
	var path := "res://data/ui/%s.json" % screen
	var d: Variant = Data.json_copy(path)
	if d == null and not Data.file_exists(path):
		push_error("unity_ui: geen dump " + path)
		return {}
	return d if d is Dictionary else {}


## Alle onderdelen van één canvas uit de dump onder `root`. `skip(path) -> bool` laat onderdelen (en hun kinderen) weg.
static func build(dump: Dictionary, canvas_name: String, root: Control, skip: Callable = Callable()) -> Dictionary:
	var made := {}
	var skipped := {}
	var pos := {}                      # pad -> Vector2 (canvas)
	for cv in dump.get("canvases", []):
		if cv.get("name") != canvas_name:
			continue
		for n in cv.get("nodes", []):
			var path: String = n.path
			var parent_path := path.get_base_dir() if "/" in path else ""
			if skipped.has(parent_path) or (skip.is_valid() and skip.call(path)):
				skipped[path] = true
				continue
			if parent_path != "" and not made.has(parent_path):
				continue
			var parent: Control = made.get(parent_path, root)
			var c := _make(n)
			c.name = String(path.get_file()).validate_node_name()
			var origin: Vector2 = pos.get(parent_path, Vector2.ZERO)
			c.position = Vector2(float(n.x), float(n.y)) - origin
			c.size = Vector2(maxf(float(n.w), 0.0), maxf(float(n.h), 0.0))
			parent.add_child(c)
			made[path] = c
			pos[path] = Vector2(float(n.x), float(n.y))
	return made


static func _make(n: Dictionary) -> Control:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if n.has("alpha"):
		c.modulate.a = float(n.alpha)
	if n.get("mask", false):
		c.clip_contents = true
	if n.has("image"):
		var im := _image(n.image, n)
		if im:
			c.add_child(im)
	if n.has("raw"):
		var r := _raw(n.raw)
		if r:
			c.add_child(r)
	if n.has("text"):
		# TMP-grootte is in lokale eenheden: maal de schaal van het onderdeel (bv. de ondertitel onder het logo, 0,4)
		var td: Dictionary = n.text
		var sc := float(n.get("s", 1.0))
		if not is_equal_approx(sc, 1.0):
			td = td.duplicate()
			for k in ["size", "min", "max"]:
				if td.has(k):
					td[k] = float(td[k]) * sc
		var t := _text(td, Vector2(float(n.w), float(n.h)))
		if t:
			c.add_child(t)
	if n.get("button", false):
		c.mouse_filter = Control.MOUSE_FILTER_STOP
		c.set_meta("unity_button", true)
	return c


static func _col(a: Variant) -> Color:
	if a is Array and a.size() >= 4:
		return Color(float(a[0]), float(a[1]), float(a[2]), float(a[3]))
	return Color.WHITE


static func _full(ctrl: Control) -> Control:
	ctrl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return ctrl


# ------------------------------------------------------------------------------------------------ plaatjes
static func _scan() -> void:
	if not _index.is_empty():
		return
	for dir in ["res://assets/mb/sprites", "res://assets/mb/textures"]:
		# in een export staan hier alleen .import-bestanden; ResourceLoader geeft dan de echte namen
		for f in Data.list_dir(dir):
			if not f.ends_with(".png"):
				continue
			var base := f.get_basename()
			var at := base.rfind(" @")
			var key := base.substr(0, at) if at >= 0 else base
			if not _index.has(key):
				_index[key] = []
			_index[key].append(dir.path_join(f))


## Texture bij naam; bij meerdere met dezelfde naam die met de goede maat (sprite-rechthoek).
static func find_texture(tex_name: String, want := Vector2.ZERO) -> Texture2D:
	_scan()
	var paths: Array = _index.get(tex_name, [])
	if paths.is_empty():
		return null
	var best: Texture2D = null
	for p in paths:
		var t: Texture2D = _tex_cache.get(p)
		if t == null:
			t = load(p) as Texture2D
			_tex_cache[p] = t
		if t == null:
			continue
		if best == null:
			best = t
		if want != Vector2.ZERO and t.get_size().is_equal_approx(want):
			return t
	return best


static func _image(im: Dictionary, n: Dictionary) -> Control:
	var color := _col(im.get("color"))
	var sprite := str(im.get("sprite", ""))
	if sprite == "":
		var cr := ColorRect.new()
		cr.color = color
		return _full(cr)
	var sr: Array = im.get("srect", [0, 0, 0, 0])
	var tex := find_texture(sprite, Vector2(float(sr[2]), float(sr[3])))
	if tex == null:
		return null
	var typ := int(im.get("type", 0))
	var ppu := float(im.get("ppu", 100.0))
	var mul := maxf(float(im.get("ppuMul", 1.0)), 0.0001)
	match typ:
		1:   # Sliced: randen in sprite-pixels × (100 / ppu) / ppuMul
			var k := (REF_PPU / maxf(ppu, 0.0001)) / mul
			var b: Array = im.get("border", [0, 0, 0, 0])
			var np := NinePatchRect.new()
			np.texture = tex
			np.patch_margin_left = int(b[0])
			np.patch_margin_bottom = int(b[1])
			np.patch_margin_right = int(b[2])
			np.patch_margin_top = int(b[3])
			np.self_modulate = color
			np.mouse_filter = Control.MOUSE_FILTER_IGNORE
			# de NinePatchRect tekent randen 1:1; schaal hem met k en maak hem 1/k zo groot. Passen de randen niet in
			# het vak, dan maakt Unity ze per as kleiner (Image.GetAdjustedBorders) [B]
			var holder := Control.new()
			holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_full(holder)
			var fit := func(sz: Vector2) -> Vector2:
				var kv := Vector2(k, k)
				var bx := float(b[0]) + float(b[2])
				var by := float(b[1]) + float(b[3])
				if bx * k > sz.x and bx > 0.0 and sz.x > 0.0:
					kv.x = sz.x / bx
				if by * k > sz.y and by > 0.0 and sz.y > 0.0:
					kv.y = sz.y / by
				return kv
			var kv0: Vector2 = fit.call(Vector2(float(n.w), float(n.h)))
			np.scale = kv0
			np.size = Vector2(float(n.w), float(n.h)) / kv0
			holder.resized.connect(func() -> void:
				var kv: Vector2 = fit.call(holder.size)
				np.scale = kv
				np.size = holder.size / kv)
			holder.add_child(np)
			return holder
		3:   # Filled
			var pb := TextureProgressBar.new()
			pb.texture_progress = tex
			pb.nine_patch_stretch = true
			pb.min_value = 0.0
			pb.max_value = 1.0
			pb.step = 0.0
			pb.value = float(im.get("fill", 1.0))
			pb.tint_progress = color
			var fm := int(im.get("fillMethod", 0))
			var fo := int(im.get("fillOrigin", 0))
			if fm == 0:      # Horizontal: 0 = links, 1 = rechts
				pb.fill_mode = TextureProgressBar.FILL_LEFT_TO_RIGHT if fo == 0 else TextureProgressBar.FILL_RIGHT_TO_LEFT
			elif fm == 1:    # Vertical: 0 = onder, 1 = boven
				pb.fill_mode = TextureProgressBar.FILL_BOTTOM_TO_TOP if fo == 0 else TextureProgressBar.FILL_TOP_TO_BOTTOM
			else:
				pb.fill_mode = TextureProgressBar.FILL_CLOCKWISE
			return _full(pb)
		_:
			var tr := TextureRect.new()
			tr.texture = tex
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			if typ == 2:
				tr.stretch_mode = TextureRect.STRETCH_TILE
			elif im.get("preserveAspect", false):
				tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			else:
				tr.stretch_mode = TextureRect.STRETCH_SCALE
			tr.self_modulate = color
			return _full(tr)


static func _raw(r: Dictionary) -> Control:
	var name := str(r.get("tex", ""))
	if name == "":
		# RawImage zonder texture tekent een wit vlak met de kleur (voortgangsbalken, achtergronden)
		var cr := ColorRect.new()
		cr.color = _col(r.get("color"))
		return _full(cr)
	var tex := find_texture(name, Vector2(float(r.get("texw", 0)), float(r.get("texh", 0))))
	if tex == null:
		return null
	var uv: Array = r.get("uv", [0, 0, 1, 1])
	if not (is_equal_approx(float(uv[0]), 0.0) and is_equal_approx(float(uv[1]), 0.0)
			and is_equal_approx(float(uv[2]), 1.0) and is_equal_approx(float(uv[3]), 1.0)):
		var at := AtlasTexture.new()
		at.atlas = tex
		var s := tex.get_size()
		# Unity-uv: oorsprong linksonder
		at.region = Rect2(float(uv[0]) * s.x, (1.0 - float(uv[1]) - float(uv[3])) * s.y, float(uv[2]) * s.x, float(uv[3]) * s.y)
		tex = at
	var tr := TextureRect.new()
	tr.texture = tex
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.self_modulate = _col(r.get("color"))
	return _full(tr)


# ------------------------------------------------------------------------------------------------ tekst
## Het lettertype van een TMP-font. Heeft het spel er een SDF-atlas van (res://data/TMP_FontAsset/<naam>.json), dan
## die atlas (tmp_font): dezelfde tekenvormen, maten en plekken als TextMeshPro. Anders de .ttf uit FONTS.
## `pad` = rand om elk teken in texels (TMP GetPadding; hangt af van het materiaal), `k` = schaal voor een maat die geen
## heel getal is (Godot kent alleen hele lettergroottes: maat 59 met k = 58,8 / 59 tekent als 58,8), `spacing` = TMP
## characterSpacing omgerekend naar font-eenheden (extra voortgang per teken, zie apply_text_style).
static func font(font_name: String, pad := 1.25, k := 1.0, spacing := 0.0) -> Font:
	var key := "%s|%.3f|%.5f|%.3f" % [font_name, pad, k, spacing]
	if _fonts.has(key):
		return _fonts[key]
	var f: Font = tmp_font(font_name, pad, k, spacing)
	if f == null and FONTS.has(font_name):
		f = load(FONTS[font_name]) as Font
	if f == null:
		f = load(FONTS["NotoSans-Bold SDF"]) as Font
	_fonts[key] = f
	return f


## TMP_FontAsset-json (gecachet; leeg als het spel de font niet heeft).
static func _tmp_asset(font_name: String) -> Dictionary:
	if _tmp_assets.has(font_name):
		return _tmp_assets[font_name]
	var d: Dictionary = {}
	var v: Variant = Data.json_copy("res://data/TMP_FontAsset/%s.json" % font_name)
	if v is Dictionary:
		d = v
	_tmp_assets[font_name] = d
	return d


## Alle atlassen van een TMP-font onder elkaar in één beeld met één kanaal (L8 = de afstand = de alfa van de atlas),
## plus één lege rij onderaan: aan die maat herkent de shader de tekens. {img, w, h, oy: [y per atlas], ah: [hoogte]}
static func _tmp_atlas(font_name: String) -> Dictionary:
	if _tmp_atlases.has(font_name):
		return _tmp_atlases[font_name]
	var out := {}
	var srcs: Array[Image] = []
	for ref in _tmp_asset(font_name).get("m_AtlasTextures", []):
		var m := RegEx.create_from_string("^Texture2D:(.+)@[^#]+#(\\d+)$").search(str(ref))
		var tex := load("res://assets/mb/textures/%s @%s.png" % [m.get_string(1), m.get_string(2)]) as Texture2D if m else null
		if tex == null:
			srcs.clear()
			break
		var im := tex.get_image()
		if im.is_compressed():
			im.decompress()
		im.convert(Image.FORMAT_RGBA8)
		srcs.append(im)
	if not srcs.is_empty():
		var w := 0
		var h := 1
		for im in srcs:
			w = maxi(w, im.get_width())
			h += im.get_height()
		var all := Image.create(w, h, false, Image.FORMAT_RGBA8)
		var oy: Array[int] = []
		var ah: Array[int] = []
		var y := 0
		for im in srcs:
			all.blit_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(0, y))
			oy.append(y)
			ah.append(im.get_height())
			y += im.get_height()
		# RGBA (wit, alfa = afstand) -> LA8 [L, A] -> één byte opschuiven -> [A, L] -> L8 = afstand
		all.convert(Image.FORMAT_LA8)
		var b := all.get_data().slice(1)
		b.append(0)
		var l8 := Image.create_from_data(w, h, false, Image.FORMAT_LA8, b)
		l8.convert(Image.FORMAT_L8)
		out = {"img": l8, "w": w, "h": h, "oy": oy, "ah": ah}
	_tmp_atlases[font_name] = out
	return out


## Een TMP-lettertype uit zijn SDF-atlas als Godot-MSDF-font (zelfde afstand in R, G en B: Godot kan hem ook zelf
## tekenen). Met het materiaal van apply_text_style (shaders/tmp_sdf.gdshader) tekent hij zoals TMP. Per teken uit
## m_CharacterTable/m_GlyphTable (TMP_Text.GenerateTextMesh): rechthoek = metrics (bearing, breedte, hoogte) met `pad`
## texels rondom, uv = m_GlyphRect met dezelfde rand. Unity meet de rechthoeken in de atlas van onder; de PNG staat rechtop.
static func tmp_font(font_name: String, pad := 1.25, k := 1.0, spacing := 0.0) -> Font:
	var d := _tmp_asset(font_name)
	if d.is_empty():
		return null
	var at := _tmp_atlas(font_name)
	if at.is_empty():
		return null
	var fi: Dictionary = d.get("m_FaceInfo", {})
	var pt := int(fi.get("m_PointSize", 64))
	var ff := FontFile.new()
	ff.multichannel_signed_distance_field = true
	ff.msdf_pixel_range = 2 * (int(d.get("m_AtlasPadding", 4)) + 1)   # afstand +-_GradientScale (= rand + 1) over 0..1
	ff.msdf_size = pt
	var sz := Vector2i(pt, 0)
	ff.set_texture_image(0, sz, 0, at.img)
	ff.set_cache_ascent(0, pt, float(fi.get("m_AscentLine", pt * 0.8)) * k)
	ff.set_cache_descent(0, pt, -float(fi.get("m_DescentLine", -pt * 0.2)) * k)
	ff.set_cache_underline_position(0, pt, -float(fi.get("m_UnderlineOffset", -pt * 0.1)) * k)
	ff.set_cache_underline_thickness(0, pt, float(fi.get("m_UnderlineThickness", pt * 0.05)) * k)
	var glyphs := {}
	for g in d.get("m_GlyphTable", []):
		glyphs[int(g["m_Index"])] = g
	var oy: Array = at.oy
	var ah: Array = at.ah
	for ch in d.get("m_CharacterTable", []):
		var g: Dictionary = glyphs.get(int(ch["m_GlyphIndex"]), {})
		if g.is_empty():
			continue
		var u := int(ch["m_Unicode"])
		var mt: Dictionary = g["m_Metrics"]
		var r: Dictionary = g["m_GlyphRect"]
		var ai := clampi(int(g.get("m_AtlasIndex", 0)), 0, oy.size() - 1)
		var top := float(oy[ai]) + float(ah[ai]) - (float(r["m_Y"]) + float(r["m_Height"]))
		ff.set_glyph_advance(0, pt, u, Vector2((float(mt["m_HorizontalAdvance"]) + spacing) * k, 0))
		ff.set_glyph_offset(0, sz, u, Vector2(float(mt["m_HorizontalBearingX"]) - pad, -float(mt["m_HorizontalBearingY"]) - pad) * k)
		ff.set_glyph_size(0, sz, u, Vector2(float(mt["m_Width"]) + 2 * pad, float(mt["m_Height"]) + 2 * pad) * k)
		ff.set_glyph_uv_rect(0, sz, u, Rect2(float(r["m_X"]) - pad, top - pad, float(r["m_Width"]) + 2 * pad, float(r["m_Height"]) + 2 * pad))
		ff.set_glyph_texture_idx(0, sz, u, 0)
	# TMP-sprites (<sprite name=..>) als tekens, uit hun eigen blad (textuur 1, 2, ..), per maat uit SPRITE_SCALES een eigen
	# teken (<size=110%> om de sprite: geen [font_size]-stuk, dat zou de regel hoger maken). TMP (sprite-asset zonder
	# faceInfo): schaal = ascentLine van de font / hoogte van de sprite, geen rand, basislijn van de font. characterSpacing
	# na een sprite wel (kist en munt in de kistprijs), maar gemeten: staat er een spatie na de sprite, dan telt TMP bij
	# de sprite en die spatie samen geen spacing op (klok "0:10": 3,25 px) [M]. Daarom per sprite ook een teken "met spatie
	# erna": voortgang min één keer de spacing van de spatie (de spatie zelf blijft een gewone spatie).
	_load_tmp_sprites()
	var asc := float(fi.get("m_AscentLine", pt * 0.8))
	for si in _tmp_sheets.size():
		var st := load(_tmp_sheets[si]) as Texture2D
		var sim := st.get_image() if st else null
		if sim == null:
			continue
		if sim.is_compressed():
			sim.decompress()
		ff.set_texture_image(0, sz, 1 + si, sim)
	for sname in _tmp_sprites:
		var sp: Array = _tmp_sprites[sname]
		var info: Dictionary = sp[2]
		var mt: Dictionary = info.metrics
		for j in SPRITE_SCALES.size():
			var q := asc / maxf(float(mt["m_Height"]), 1.0) * float(info.scale) * k * float(SPRITE_SCALES[j])
			for before_space in [false, true]:
				var u := _sprite_code(int(info.index), j, before_space)
				var sp_adv := -spacing * k if before_space else spacing * k * float(SPRITE_SCALES[j])
				ff.set_glyph_advance(0, pt, u, Vector2(float(mt["m_HorizontalAdvance"]) * q + sp_adv, 0))
				ff.set_glyph_offset(0, sz, u, Vector2(float(mt["m_HorizontalBearingX"]), -float(mt["m_HorizontalBearingY"])) * q)
				ff.set_glyph_size(0, sz, u, Vector2(float(mt["m_Width"]), float(mt["m_Height"])) * q)
				ff.set_glyph_uv_rect(0, sz, u, sp[1])
				ff.set_glyph_texture_idx(0, sz, u, 1 + int(info.sheet))
	# Geen reserve-font: Godot neemt de hoogte van de hoogste reserve-font als minimale hoogte van een Label (NotoSans:
	# 82 in plaats van 55 px bij PLAY) en dan schuift de tekst. De teksten van het spel staan allemaal in de atlas
	# (alleen U+200B niet: breedte 0, Godot tekent hem niet).
	return ff


static var _tmp_sprites: Dictionary = {}    # naam -> [pad, Rect2, {code, index, sheet, metrics, scale}]
static var _tmp_sheets: Array[String] = []   # sprite-bladen (pad), index = textuur 1 + i in een TMP-font
const SPRITE_CODE := 0xE000                  # TMP-sprites als tekens in een TMP-font, zie _sprite_code
const SPRITE_SCALES := [1.0, 0.45, 1.1, 1.15, 1.2, 0.9, 0.8, 1.25, 1.3, 1.5]   # <size=..%> om sprites in het spel


## Teken voor sprite `index` op maat SPRITE_SCALES[scale_index]; `before_space`: er volgt een spatie (zie tmp_font).
static func _sprite_code(index: int, scale_index: int, before_space := false) -> int:
	return SPRITE_CODE + (index * SPRITE_SCALES.size() + scale_index) * 2 + (1 if before_space else 0)


## TMP_SpriteAsset (data/TMP_SpriteAsset/*.json): naam -> plek in het sprite-blad (Unity-y van onder omgerekend), plus
## de maten van de sprite (m_Metrics, m_Scale) en een eigen teken (SPRITE_CODE + n) voor tmp_font.
static func _load_tmp_sprites() -> void:
	if not _tmp_sprites.is_empty():
		return
	for f in ["EmojiOne", "EmojiOne2"]:
		var p := "res://data/TMP_SpriteAsset/%s.json" % f
		if not Data.file_exists(p):
			continue
		var d: Dictionary = Data.json_copy(p)
		var sheet := str(d.get("spriteSheet", ""))          # "Texture2D:psd_EmojiOne@resources.assets#23"
		var m := RegEx.create_from_string("Texture2D:(.+)@.+#([0-9]+)").search(sheet)
		if m == null:
			continue
		var path := "res://assets/mb/textures/%s @%s.png" % [m.get_string(1), m.get_string(2)]
		var tex := load(path) as Texture2D
		if tex == null:
			continue
		var si := _tmp_sheets.size()
		_tmp_sheets.append(path)
		var th := tex.get_size().y
		var glyphs := {}
		for g in d.get("m_GlyphTable", []):
			glyphs[int(g.m_Index)] = g
		for ch in d.get("m_SpriteCharacterTable", []):
			var g: Dictionary = glyphs.get(int(ch.m_GlyphIndex), {})
			if g.is_empty() or _tmp_sprites.has(ch.m_Name):
				continue
			var gr: Dictionary = g.m_GlyphRect
			var r := Rect2(float(gr.m_X), th - float(gr.m_Y) - float(gr.m_Height), float(gr.m_Width), float(gr.m_Height))
			var info := {"code": _sprite_code(_tmp_sprites.size(), 0), "index": _tmp_sprites.size(), "sheet": si, "metrics": g.m_Metrics,
				"scale": float(ch.get("m_Scale", 1.0)) * float(g.get("m_Scale", 1.0))}
			_tmp_sprites[str(ch.m_Name)] = [path, r, info]


## <sprite> en <size> samen omzetten: sprites worden tekens (met de maat van het <size>-stuk erin, SPRITE_SCALES), tekst
## in een <size>-stuk krijgt [font_size] (per stuk tekst, zodat de sprites erbuiten staan). Volgt er (na eventuele
## <size>-tags) een spatie, dan het sprite-teken "met spatie erna". Andere tags blijven staan voor tmp_to_bbcode.
static func _tmp_sprite_runs(t: String, size: float, base_px: float, asc_px := -1.0) -> String:
	var re := RegEx.create_from_string("<(/?)size(?:=([0-9.]+)(%?))?>|<sprite name=\"?([A-Za-z0-9_]+)\"?[^>]*>")
	var lead := RegEx.create_from_string("^(?:</?size[^>]*>)*")
	var out := ""
	var stack: Array[float] = []
	var pos := 0
	for m in re.search_all(t):
		var seg := t.substr(pos, m.get_start() - pos)
		pos = m.get_end()
		var f: float = stack.back() if not stack.is_empty() else 1.0
		if seg != "":
			out += seg if is_equal_approx(f, 1.0) else "[font_size=%d]%s[/font_size]" % [int(round(base_px * f)), seg]
		if m.get_string(4) != "":
			var sp: Array = _tmp_sprites.get(m.get_string(4), [])
			if sp.is_empty():
				continue
			var j := -1
			for i in SPRITE_SCALES.size():
				if absf(float(SPRITE_SCALES[i]) - f) < 0.001:
					j = i
			var next := lead.sub(t.substr(pos), "")
			# <sprite .. color=#..>: TMP kleurt de sprite; een teken uit een kleuren-font kan Godot niet kleuren, dus dan
			# een [img] met color, zo hoog als het teken (ascender x <size>) [A] ("Weapon Purchased!" met groen vinkje)
			var cm := RegEx.create_from_string("color=\"?(#[0-9a-fA-F]{6,8})").search(m.get_string(0))
			if cm:
				var r: Rect2 = sp[1]
				var hpx := int(round((asc_px if asc_px > 0.0 else base_px * 0.75) * f))
				var wpx := int(round(hpx * r.size.x / maxf(r.size.y, 1.0)))
				out += "[img width=%d height=%d color=%s]%s[/img]" % [wpx, hpx, cm.get_string(1), _sprite_cutout(m.get_string(4))]
				continue
			var c := char(_sprite_code(int(sp[2].index), maxi(j, 0), next.begins_with(" ")))
			out += c if j >= 0 else "[font_size=%d]%s[/font_size]" % [int(round(base_px * f)), c]
		elif m.get_string(1) == "/":
			if not stack.is_empty():
				stack.pop_back()
		else:
			var v := float(m.get_string(2))
			stack.append(v / 100.0 if m.get_string(3) == "%" else v / maxf(size, 1.0))
	var rest := t.substr(pos)
	var f2: float = stack.back() if not stack.is_empty() else 1.0
	out += rest if is_equal_approx(f2, 1.0) or rest == "" else "[font_size=%d]%s[/font_size]" % [int(round(base_px * f2)), rest]
	return out


## Eén sprite los uit het sprite-blad als eigen textuur, onder een eigen pad in de ResourceCache (zodat [img] hem laadt).
## tmp_sdf kleurt plaatjes van het sprite-blad niet (TMP: sprites wit); een losse textuur heeft een andere maat en krijgt
## wel de kleur van [img color] (TMP <sprite color=..>).
static var _cutouts := {}
static func _sprite_cutout(sprite_name: String) -> String:
	var path := "res://__mb_sprite_cutout/%s.res" % sprite_name.to_lower()
	if _cutouts.has(path):
		return path
	var sp: Array = _tmp_sprites.get(sprite_name, [])
	var sheet := load(str(sp[0])) as Texture2D if not sp.is_empty() else null
	if sheet == null:
		return str(sp[0]) if not sp.is_empty() else ""
	var r: Rect2 = sp[1]
	var full := sheet.get_image()
	if full.is_compressed():
		full.decompress()
	var img := full.get_region(Rect2i(r))
	var tex := ImageTexture.create_from_image(img)
	tex.take_over_path(path)
	_cutouts[path] = tex               # vasthouden: anders verdwijnt hij uit de cache
	return path


## TMP-tags naar BBCode (de meest gebruikte); zonder tags gewoon tekst. `sprite_chars`: <sprite> wordt het eigen teken
## uit tmp_font (maat en plek zoals TMP: hoogte = ascender van de font maal <size>, zie tmp_font), anders een [img] van
## `size` px. `base_px` = de lettergrootte van het tekstvak in Godot (voor <size=..%>; -1 = `size`).
static func tmp_to_bbcode(t: String, size: float, sprite_chars := false, base_px := -1.0, asc_px := -1.0) -> String:
	_load_tmp_sprites()
	var out := t
	if sprite_chars:
		out = _tmp_sprite_runs(t, size, base_px if base_px > 0.0 else size, asc_px)
	for m in RegEx.create_from_string("<sprite name=\"?([A-Za-z0-9_]+)\"?[^>]*>").search_all(out):
		var sp: Array = _tmp_sprites.get(m.get_string(1), [])
		var px := int(round(size))
		var cm := RegEx.create_from_string("color=\"?(#[0-9a-fA-F]{6,8})").search(m.get_string(0))
		var tint := (" color=" + cm.get_string(1)) if cm else ""
		var rep := "" if sp.is_empty() else "[img width=%d height=%d%s region=%d,%d,%d,%d]%s[/img]" % [
			px, px, tint, int(sp[1].position.x), int(sp[1].position.y), int(sp[1].size.x), int(sp[1].size.y), sp[0]]
		out = out.replace(m.get_string(0), rep)
	if base_px > 0.0:
		size = base_px
	var re := RegEx.create_from_string("<size=([0-9.]+)(%?)>")
	t = out
	for m in re.search_all(t):
		var v := float(m.get_string(1))
		var px := int(round(v * size / 100.0)) if m.get_string(2) == "%" else int(round(v))
		out = out.replace(m.get_string(0), "[font_size=%d]" % px)
	out = out.replace("</size>", "[/font_size]")
	out = RegEx.create_from_string("<color=(#[0-9a-fA-F]+)>").sub(out, "[color=$1]", true)
	out = RegEx.create_from_string("<color=\"?([a-z]+)\"?>").sub(out, "[color=$1]", true)
	out = out.replace("</color>", "[/color]").replace("<b>", "[b]").replace("</b>", "[/b]")
	out = out.replace("<i>", "[i]").replace("</i>", "[/i]").replace("<br>", "\n")
	# <alpha=#88>: de rest van de tekst doorzichtiger
	var am := RegEx.create_from_string("<alpha=#([0-9a-fA-F]{2})>").search(out)
	if am:
		out = out.replace(am.get_string(0), "[color=#ffffff%s]" % am.get_string(1)) + "[/color]"
	out = RegEx.create_from_string("<[^>]+>").sub(out, "", true)     # overige tags (sprite, align, ...) weg
	return _nest_bbcode(out)


## TMP laat tags open en mag ze kruisen ("<size=45%><alpha=#88>..." zonder sluittag, of <color> binnen een <size>-stuk
## rond een sprite); Godot-BBCode moet netjes genest zijn, anders staat "[/font_size]" als tekst in beeld (megakips
## melding 17-10: "you ded" en "Weapon Purchased!"). Sluit een tag die niet bovenaan staat: eerst de tags erboven
## sluiten, dan heropenen. Sluittags zonder opening vallen weg, open tags worden aan het eind gesloten. [img]..[/img]
## blijft zoals het is.
static func _nest_bbcode(s: String) -> String:
	if not s.contains("[/"):
		return s
	var tag_re := RegEx.create_from_string("\\[(/?)([a-z_]+)((?:=| )[^\\]]*)?\\]")
	var known := ["font_size", "color", "b", "i", "u", "s", "outline_size", "outline_color", "font", "bgcolor", "fgcolor"]
	var out := ""
	var stack: Array = []             # [naam, openingstekst]
	var pos := 0
	while true:
		var m := tag_re.search(s, pos)
		if m == null:
			break
		out += s.substr(pos, m.get_start() - pos)
		pos = m.get_end()
		var tag_name := m.get_string(2)
		if tag_name == "img" and m.get_string(1) == "":
			var e := s.find("[/img]", pos)
			e = s.length() if e < 0 else e + 6
			out += m.get_string(0) + s.substr(pos, e - pos)
			pos = e
			continue
		if not tag_name in known:
			out += m.get_string(0)
			continue
		if m.get_string(1) == "":
			stack.append([tag_name, m.get_string(0)])
			out += m.get_string(0)
			continue
		var at := -1
		for i in range(stack.size() - 1, -1, -1):
			if stack[i][0] == tag_name:
				at = i
				break
		if at < 0:
			continue
		var above: Array = stack.slice(at + 1)
		for i in range(above.size() - 1, -1, -1):
			out += "[/%s]" % above[i][0]
		out += "[/%s]" % tag_name
		stack.resize(at)
		for a in above:
			out += a[1]
			stack.append(a)
	out += s.substr(pos)
	for i in range(stack.size() - 1, -1, -1):
		out += "[/%s]" % stack[i][0]
	# lege paren ("[color=#ffffff88][/color]") weg: een leeg stuk op de basisgrootte maakt de regel anders zo hoog als
	# die grootte (de tweede regel van "you ded" werd 62 hoog in plaats van 28)
	var empty := RegEx.create_from_string("\\[(%s)(?:=[^\\]]*)?\\]\\[/\\1\\]" % "|".join(known))
	var prev := ""
	while prev != out:
		prev = out
		out = empty.sub(out, "", true)
	return out


static func _text(t: Dictionary, box := Vector2.ZERO) -> Control:
	var txt := str(t.get("t", ""))
	var style := int(t.get("style", 0))
	var size := float(t.get("size", 24))
	if t.get("auto", false) and box != Vector2.ZERO:
		size = fit_size(t, txt, box)
	# TMP breekt af op de exacte breedte; Godot meet iets ruimer. Alleen afbreken als het vak meer dan één regel hoog is.
	var multi := box.y > size * 1.6
	if not multi:
		t = t.duplicate()
		t["wrap"] = 0
	var has_tags := txt.contains("<")
	var lab: Control
	if has_tags:
		var rl := RichTextLabel.new()
		rl.bbcode_enabled = true
		rl.scroll_active = false
		rl.fit_content = false
		rl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if int(t.get("wrap", 0)) == 1 else TextServer.AUTOWRAP_OFF
		lab = rl
	else:
		var l := Label.new()
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if int(t.get("wrap", 0)) == 1 else TextServer.AUTOWRAP_OFF
		if int(t.get("overflow", 0)) == 1:
			l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.clip_text = int(t.get("overflow", 0)) in [2, 3]
		lab = l
	apply_text_style(lab, t, size)
	set_text(lab, txt, style, size)
	return _full(lab)


## TMP enableAutoSizing: de grootste maat (tussen min en max) waarbij de tekst in het vak past.
static func fit_size(t: Dictionary, txt: String, box: Vector2) -> float:
	var f := font(str(t.get("font", "")), 1.25, 1.0, _tmp_spacing(t))
	var plain := RegEx.create_from_string("<[^>]+>").sub(txt, "", true)
	if int(t.get("style", 0)) & 48:
		plain = plain.to_upper()
	var hi := float(t.get("max", t.get("size", 24)))
	var lo := float(t.get("min", 10))
	# afbreken mag als het vak meer dan één regel hoog is (zelfde regel als in _text) en TMP afbreekt (wrap 1)
	var wraps := int(t.get("wrap", 0)) == 1 and box.y > hi * 1.6
	var s := hi
	while s > lo:
		if wraps:
			var ms := f.get_multiline_string_size(plain, HORIZONTAL_ALIGNMENT_LEFT, box.x, int(s))
			if ms.y <= box.y * 1.05:
				break
		else:
			var sz := f.get_string_size(plain, HORIZONTAL_ALIGNMENT_LEFT, -1, int(s))
			if sz.x <= box.x and sz.y <= box.y * 1.3:
				break
		s -= 1.0
	return maxf(s, lo)


## TMP characterSpacing (in honderdsten van de lettergrootte, ook na het laatste teken; TMP telt die laatste niet mee
## bij het uitlijnen) in font-eenheden: m_characterSpacing * 0,01 * fontSize = spacing * 0,01 * pointSize / faceInfo.scale
## eenheden (de font tekent met fontSize * scale / pointSize px per eenheid).
static func _tmp_spacing(t: Dictionary) -> float:
	return float(t.get("spacing", 0.0)) * 0.01 * float(t.get("fpt", 90.0)) / maxf(float(t.get("fscale", 1.0)), 0.01)


## Wat TextMeshPro uit de materiaalwaarden afleidt (TMP ShaderUtilities.UpdateShaderRatios en GetPadding):
## ratioA/ratioC, het gewicht en de rand om elk teken (texels). De dump geeft de waarden van het materiaal.
static func _tmp_style(t: Dictionary) -> Dictionary:
	var gs := maxf(float(t.get("_GradientScale", 0.0)), 1.0)
	var kw := str(t.get("keywords", ""))
	var ratios := not kw.contains("RATIOS_OFF")
	var fd := float(t.get("_FaceDilate", 0.0))
	var ow := float(t.get("_OutlineWidth", 0.0))
	var osoft := 0.0                      # _OutlineSoftness (niet in de dump; 0 in alle TMP-materialen)
	var wn := 0.0                         # _WeightNormal
	var wb := 0.75                        # _WeightBold
	var w := maxf(wn, wb) / 4.0
	var ra := (gs - 1.0) / (gs * maxf(1.0, w + fd + ow + osoft)) if ratios else 1.0
	var ux := float(t.get("_UnderlayOffsetX", 0.0))
	var uy := float(t.get("_UnderlayOffsetY", 0.0))
	var ud := float(t.get("_UnderlayDilate", 0.0))
	var us := float(t.get("_UnderlaySoftness", 0.0))
	var rc := maxf(0.0, gs - 1.0 - (w + fd) * (gs - 1.0)) / (gs * maxf(1.0, maxf(absf(ux), absf(uy)) + ud + us)) if ratios else 1.0
	var ul := kw.contains("UNDERLAY_ON")
	var fdp := fd * ra
	var uni := ow * ra + osoft * ra + fdp
	var side := [0.0, 0.0, 0.0, 0.0]
	if ul:
		var base := fdp + (ud + us) * rc
		side = [base - ux * rc, base - uy * rc, base + ux * rc, base + uy * rc]
	var m := 0.0
	for s in side:
		m = maxf(m, minf(maxf(s, uni), 1.0))
	return {"gs": gs, "ra": ra, "rc": rc, "weight": (wn / 4.0 + fd) * ra * 0.5, "ul": ul, "pad": m * gs + 1.25,
		"ow": ow, "osoft": osoft, "ux": ux, "uy": uy, "ud": ud, "us": us}


## Het TMP-materiaal als ShaderMaterial (shaders/tmp_sdf.gdshader); gedeeld tussen teksten met dezelfde waarden.
static func _tmp_material(font_name: String, t: Dictionary, st: Dictionary) -> ShaderMaterial:
	var at := _tmp_atlas(font_name)
	var mat_name := str(t.get("mat", ""))
	var face: Array = TMP_FACE.get(mat_name, [])
	var fcol := _col(t.get("_FaceColor", [1, 1, 1, 1]))
	var ocol := _col(t.get("_OutlineColor", [0, 0, 0, 1]))
	var ucol := _col(t.get("_UnderlayColor", [0, 0, 0, 1]))
	var key := "%s|%s|%s|%s|%s|%s" % [font_name, mat_name, str(st), fcol, ocol, ucol]
	if _tmp_mats.has(key):
		return _tmp_mats[key]
	var sm := ShaderMaterial.new()
	sm.shader = load(TMP_SHADER) as Shader
	sm.set_shader_parameter("atlas_size", Vector2(float(at.w), float(at.h)))
	sm.set_shader_parameter("gradient_scale", st.gs)
	sm.set_shader_parameter("ratio_a", st.ra)
	sm.set_shader_parameter("ratio_c", st.rc)
	sm.set_shader_parameter("weight", st.weight)
	sm.set_shader_parameter("outline_width", st.ow)
	sm.set_shader_parameter("outline_softness", st.osoft)
	# Unity zet materiaalkleuren in lineaire kleur om (het spel tekent lineair, de namaak ook: hdr_2d)
	sm.set_shader_parameter("face_color", fcol.srgb_to_linear())
	sm.set_shader_parameter("outline_color", ocol.srgb_to_linear())
	sm.set_shader_parameter("underlay", st.ul)
	sm.set_shader_parameter("underlay_color", ucol.srgb_to_linear())
	sm.set_shader_parameter("underlay_offset", Vector2(st.ux, st.uy))
	sm.set_shader_parameter("underlay_dilate", st.ud)
	sm.set_shader_parameter("underlay_softness", st.us)
	if not face.is_empty():
		var ft := load("res://assets/mb/textures/%s.png" % face[0]) as Texture2D
		if ft:
			sm.set_shader_parameter("use_face_tex", true)
			sm.set_shader_parameter("face_linear", face.size() > 2 and face[2])
			sm.set_shader_parameter("face_tex_linear" if face.size() > 2 and face[2] else "face_tex", ft)
			sm.set_shader_parameter("face_speed", face[1])
	_tmp_mats[key] = sm
	return sm


## Lettertype, kleur, uitlijning en schaduw van een TMP-tekst op een Label/RichTextLabel. Een font met TMP-atlas tekent
## met het TMP-materiaal (tmp_sdf: gezicht, _FaceTex, rand, underlay zoals TextMeshPro); anders .ttf met Godot-schaduw.
static func apply_text_style(lab: Control, t: Dictionary, size: float) -> void:
	var fname := str(t.get("font", ""))
	var col := _col(t.get("color"))
	var face := _col(t.get("_FaceColor", [1, 1, 1, 1]))
	var fpt := maxf(float(t.get("fpt", 90.0)), 1.0)
	var gs := float(t.get("_GradientScale", 0.0))
	var kw := str(t.get("keywords", ""))
	var px_per_sdf := gs * size / fpt          # 1 SDF-eenheid in schermpixels
	# faceInfo.scale van de TMP-font (NotoSans-Bold SDF: 0,75): TMP tekent de letters zoveel kleiner [M]
	size *= float(t.get("fscale", 1.0))
	var isz := maxi(int(round(size)), 1)
	var tmp := not _tmp_atlas(fname).is_empty()
	var st := {}
	var f: Font
	if tmp:
		st = _tmp_style(t)
		f = font(fname, st.pad, size / isz if absf(size - isz) > 0.001 else 1.0, _tmp_spacing(t))
	else:
		f = font(fname)
		col = Color(col.r * face.r, col.g * face.g, col.b * face.b, col.a * face.a)
	var al := int(t.get("align", 257))
	var h := al & 0xFF
	var v := al & 0xFF00
	if lab is Label:
		var l := lab as Label
		l.add_theme_font_override("font", f)
		l.add_theme_font_size_override("font_size", isz)
		l.add_theme_color_override("font_color", col)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if h in [2, 32] else (HORIZONTAL_ALIGNMENT_RIGHT if h == 4 else (HORIZONTAL_ALIGNMENT_FILL if h == 8 else HORIZONTAL_ALIGNMENT_LEFT))
		l.vertical_alignment = VERTICAL_ALIGNMENT_TOP if v == 256 else (VERTICAL_ALIGNMENT_BOTTOM if v == 1024 else VERTICAL_ALIGNMENT_CENTER)
		l.add_theme_constant_override("line_spacing", _line_gap(f, t, size, fpt))
	else:
		var rl := lab as RichTextLabel
		rl.add_theme_font_override("normal_font", f)
		rl.add_theme_font_override("bold_font", f)
		rl.add_theme_font_size_override("normal_font_size", isz)
		rl.add_theme_font_size_override("bold_font_size", isz)
		rl.add_theme_color_override("default_color", col)
		rl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if h in [2, 32] else (HORIZONTAL_ALIGNMENT_RIGHT if h == 4 else HORIZONTAL_ALIGNMENT_LEFT)
		rl.vertical_alignment = VERTICAL_ALIGNMENT_TOP if v == 256 else (VERTICAL_ALIGNMENT_BOTTOM if v == 1024 else VERTICAL_ALIGNMENT_CENTER)
		rl.add_theme_constant_override("line_separation", _line_gap(f, t, size, fpt))
	# Is de tekst groter dan het vak (Godot rondt de minimale maat naar boven af), dan groeit het Label vanuit de kant
	# waarop het uitlijnt: TMP laat de tekst op die plek staan en buiten het vak lopen.
	lab.grow_horizontal = Control.GROW_DIRECTION_BOTH if h in [2, 32] else (Control.GROW_DIRECTION_BEGIN if h == 4 else Control.GROW_DIRECTION_END)
	lab.grow_vertical = Control.GROW_DIRECTION_END if v == 256 else (Control.GROW_DIRECTION_BEGIN if v == 1024 else Control.GROW_DIRECTION_BOTH)
	if tmp:
		# schaduw en rand zitten in het materiaal (TMP-underlay); geen Godot-schaduw of -rand erbovenop
		lab.material = _tmp_material(fname, t, st)
		for c in ["font_shadow_color", "font_outline_color"]:
			lab.remove_theme_color_override(c)
		for c in ["shadow_offset_x", "shadow_offset_y", "shadow_outline_size", "outline_size"]:
			lab.remove_theme_constant_override(c)
		# TMP-plek van de eerste regel: ascender/descender van de font en de regelstap (zelfde als _line_gap)
		var fl := float(t.get("fline", 0.0))
		var step := (fl / fpt * size if fl > 0.0 else f.get_height(isz)) + float(t.get("line", 0.0)) * size / 100.0
		lab.set_meta("tmp_place", {"h": h, "v": v, "a": float(t.get("fasc", fpt * 0.75)) * size / fpt,
			"d": float(t.get("fdesc", -fpt * 0.2)) * size / fpt, "step": step,
			"extra": _tmp_spacing(t) * size / fpt, "size": isz})
		if not lab.has_meta("tmp_place_hooked"):
			lab.set_meta("tmp_place_hooked", true)
			if lab is Label:
				lab.draw.connect(_tmp_shift.bind(lab))
			else:
				lab.draw.connect(_tmp_shift_rich.bind(lab))
		return
	if kw.contains("UNDERLAY_ON"):
		var uc := _col(t.get("_UnderlayColor", [0, 0, 0, 1]))
		lab.add_theme_color_override("font_shadow_color", uc)
		lab.add_theme_constant_override("shadow_offset_x", int(round(float(t.get("_UnderlayOffsetX", 0.0)) * px_per_sdf * 0.5)))
		lab.add_theme_constant_override("shadow_offset_y", int(round(-float(t.get("_UnderlayOffsetY", 0.0)) * px_per_sdf * 0.5)))
		lab.add_theme_constant_override("shadow_outline_size", int(round(float(t.get("_UnderlayDilate", 0.0)) * px_per_sdf * 0.5)))
	var ow := float(t.get("_OutlineWidth", 0.0))
	if ow > 0.0:
		lab.add_theme_color_override("font_outline_color", _col(t.get("_OutlineColor", [0, 0, 0, 1])))
		lab.add_theme_constant_override("outline_size", int(round(ow * px_per_sdf)))


## Extra ruimte tussen regels zodat de stap gelijk is aan TMP: lineHeight van de font (fline / fpt * size) plus
## lineSpacing (in honderdsten van de maat). Godot zet regels op ascent + descent van de font.
static func _line_gap(f: Font, t: Dictionary, size: float, fpt: float) -> int:
	var h := f.get_height(int(round(size)))
	var fline := float(t.get("fline", 0.0))
	var step := (fline / fpt * size if fline > 0.0 else h) + float(t.get("line", 0.0)) * size / 100.0
	return int(round(step - h))


## Bij elke keer tekenen van een TMP-Label: hoeveel (een deel van een pixel) de tekst moet schuiven om op de plek te
## staan waar TMP hem zet. Godot zet Controls op hele pixels (gui/common/snap_controls_to_pixels) en centreert met
## hele pixels; TMP rekent zonder afronden (pen = vak + (breedte - regelbreedte) / 2, regeltop = vak + (hoogte -
## blok) / 2 met blok = ascender - descender + (regels - 1) * regelstap). Gaat naar de shader (text_shift).
static func _tmp_shift(lab: Label) -> void:
	var m: Dictionary = lab.get_meta("tmp_place", {})
	var shift := Vector2.ZERO
	var n := lab.text.length()
	var gx := lab.get_global_transform()
	if not m.is_empty() and n > 0 and gx.get_scale().is_equal_approx(Vector2.ONE) and is_zero_approx(gx.get_rotation()):
		var b0 := lab.get_character_bounds(0)
		if b0.size.y > 0.0:
			var x_end := b0.end.x
			for i in range(1, mini(n, 400)):
				var b := lab.get_character_bounds(i)
				if b.size.y <= 0.0:
					continue
				if not is_equal_approx(b.position.y, b0.position.y):
					break
				x_end = maxf(x_end, b.end.x)
			var w := x_end - b0.position.x - float(m.get("extra", 0.0))   # TMP: zonder de spacing na het laatste teken
			var r := _plain_rect(lab)
			var block := float(m.a) - float(m.d) + (lab.get_line_count() - 1) * float(m.step)
			var hh := int(m.h)
			var vv := int(m.v)
			var ex := r.position.x + ((r.size.x - w) * 0.5 if hh in [2, 32] else (r.size.x - w if hh == 4 else 0.0))
			var ey := r.position.y + (0.0 if vv == 256 else (r.size.y - block if vv == 1024 else (r.size.y - block) * 0.5))
			shift = Vector2(ex, ey) - (gx.origin.round() + b0.position)
			if shift.length() > 3.0:          # iets anders aan de hand (andere regelval, animatie): niet schuiven
				shift = Vector2.ZERO
	lab.set_instance_shader_parameter("text_shift", shift)


## Zelfde voor een RichTextLabel (heeft geen get_character_bounds): het afronden van de plek op hele pixels, de
## spacing na het laatste teken (Godot telt die mee bij centreren/rechts uitlijnen) en, bij één regel, de naar boven
## afgeronde regelhoogte (Godot: blok = ceil(ascent + descent), TMP: ascender - descender). Regelbreedte: de getekende
## tekst (sprites zijn tekens) gevormd met de font; Godot lijnt uit met de afgeronde breedte (get_line_width).
static func _tmp_shift_rich(rl: RichTextLabel) -> void:
	var m: Dictionary = rl.get_meta("tmp_place", {})
	var shift := Vector2.ZERO
	var gx := rl.get_global_transform()
	if not m.is_empty() and rl.get_line_count() > 0 and gx.get_scale().is_equal_approx(Vector2.ONE) and is_zero_approx(gx.get_rotation()):
		var r := _plain_rect(rl)
		var g := gx.origin.round()
		var hh := int(m.h)
		var vv := int(m.v)
		var extra := float(m.get("extra", 0.0))
		var lw := float(rl.get_line_width(0))
		var f := rl.get_theme_font("normal_font")
		var range0 := rl.get_line_range(0)
		var line_txt := rl.get_parsed_text().substr(range0.x, range0.y - range0.x).strip_edges(false, true)
		if f and line_txt != "" and not rl.text.contains("[font_size"):
			var ts := TextServerManager.get_primary_interface()
			var sid := ts.create_shaped_text()
			ts.shaped_text_add_string(sid, line_txt, f.get_rids(), int(m.get("size", 16)))
			lw = ts.shaped_text_get_width(sid)
			ts.free_rid(sid)
		var gl := float(rl.get_line_width(0))          # waarmee Godot uitlijnt
		var dx := r.position.x - g.x
		if hh in [2, 32]:
			dx = (r.position.x + (r.size.x - (lw - extra)) * 0.5) - (g.x + (rl.size.x - gl) * 0.5)
		elif hh == 4:
			dx = (r.end.x - (lw - extra)) - (g.x + rl.size.x - gl)
		var dy := r.position.y - g.y
		if rl.get_line_count() == 1 and vv != 256:
			var hl := float(m.a) - float(m.d)
			var hg := ceilf(hl)
			dy = ((r.position.y + (r.size.y - hl) * 0.5) - (g.y + (rl.size.y - hg) * 0.5)) if vv != 1024 				else ((r.end.y - hl) - (g.y + rl.size.y - hg))
		shift = Vector2(dx, dy)
		if shift.length() > 3.0:
			shift = Vector2.ZERO
	rl.set_instance_shader_parameter("text_shift", shift)


## Rechthoek van een Control op het scherm zonder het afronden op hele pixels en zonder groeien om de minimale maat:
## uit de ankers en offsets van de Control en zijn ouders.
static func _plain_rect(c: Control) -> Rect2:
	var p := c.get_parent() as Control
	if p == null or c.top_level:
		return Rect2(c.get_global_transform().origin, c.size)
	var pr := _plain_rect(p)
	var x0 := pr.position.x + c.anchor_left * pr.size.x + c.offset_left
	var x1 := pr.position.x + c.anchor_right * pr.size.x + c.offset_right
	var y0 := pr.position.y + c.anchor_top * pr.size.y + c.offset_top
	var y1 := pr.position.y + c.anchor_bottom * pr.size.y + c.offset_bottom
	return Rect2(x0, y0, x1 - x0, y1 - y0)


## Tekst zetten met de TMP-stijl (16 = hoofdletters, 8 = kleine letters, 32 = small caps ~ hoofdletters).
static func set_text(lab: Control, txt: String, style: int, size: float) -> void:
	while txt.ends_with("\n"):
		txt = txt.substr(0, txt.length() - 1)      # TMP telt een laatste lege regel niet mee bij het uitlijnen [M]
	var up := style & 16 or style & 32
	var low := style & 8
	if lab is RichTextLabel:
		# een TMP-font (tmp_font) heeft de sprites als tekens: dan maat en plek zoals TMP
		var rl0 := lab as RichTextLabel
		var nf := rl0.get_theme_font("normal_font")
		_load_tmp_sprites()
		var tmp_chars := nf != null and nf.has_char(SPRITE_CODE)
		var nsz := rl0.get_theme_font_size("normal_font_size")
		var bb := tmp_to_bbcode(txt, size, tmp_chars, float(nsz) if tmp_chars else -1.0,
			nf.get_ascent(nsz) if tmp_chars and nf else -1.0)
		# Eén regel (niet afbreken, geen regeleinde): geen regelafstand. Godot telt die bij het centreren mee (de tekst
		# komt dan line_separation / 2 te hoog), TMP niet.
		if tmp_chars and rl0.autowrap_mode == TextServer.AUTOWRAP_OFF and not bb.contains("\n"):
			rl0.add_theme_constant_override("line_separation", 0)
		if up or low:
			# alleen de tekst buiten [tags] omzetten
			# alleen de tekst buiten [tags] en buiten [img]pad[/img] omzetten
			var out := ""
			var in_tag := false
			var in_img := false
			for i in bb.length():
				var ch := bb[i]
				if ch == "[":
					in_tag = true
					if bb.substr(i, 4) == "[img":
						in_img = true
					elif bb.substr(i, 6) == "[/img]":
						in_img = false
				if in_tag or in_img:
					out += ch
				else:
					out += ch.to_upper() if up else ch.to_lower()
				if ch == "]":
					in_tag = false
			bb = out
		(lab as RichTextLabel).text = bb
	elif lab is Label:
		# een Label (sjabloon zonder tags) kan toch een <sprite> krijgen: in een TMP-font is dat een teken; andere tags weg
		if txt.contains("<"):
			var lf := (lab as Label).get_theme_font("font")
			_load_tmp_sprites()
			var chars := lf != null and lf.has_char(SPRITE_CODE)
			for m in RegEx.create_from_string("<sprite name=\"?([A-Za-z0-9_]+)\"?[^>]*>").search_all(txt):
				var sp: Array = _tmp_sprites.get(m.get_string(1), [])
				var rep := ""
				if chars and sp.size() > 2:
					var after := m.get_end()
					rep = String.chr(_sprite_code(int(sp[2].index), 0, after < txt.length() and txt[after] == " "))
				txt = txt.replace(m.get_string(0), rep)
			txt = RegEx.create_from_string("<[^>]+>").sub(txt, "", true)
		(lab as Label).text = txt.to_upper() if up else (txt.to_lower() if low else txt)


## Een knop uit de dump klikbaar maken: muis erop = focus (hover), klik of Enter = on_press.
static func hook_button(c: Control, on_press: Callable, on_focus: Callable = Callable()) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	c.focus_mode = Control.FOCUS_ALL
	c.mouse_entered.connect(c.grab_focus)
	if on_focus.is_valid():
		c.focus_entered.connect(on_focus.bind(c))
	c.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and not ev.pressed:
			on_press.call()
		elif ev.is_action_pressed("ui_accept"):
			on_press.call())


## Eén exemplaar van een herhaald onderdeel (een prefab in een lijst, bv. de tweede "CharacterPrefabUI(Clone)") als
## sjabloon: de onderdelen in volgorde, met paden ten opzichte van het exemplaar ("" = het exemplaar zelf) en plekken
## ten opzichte van zijn linkerbovenhoek. nth telt de exemplaren met precies dit pad (0 = het eerste).
static func template(dump: Dictionary, canvas_name: String, path: String, nth := 0) -> Array:
	var out: Array = []
	var count := -1
	var inside := false
	var origin := Vector2.ZERO
	for cv in dump.get("canvases", []):
		if cv.get("name") != canvas_name:
			continue
		for n in cv.get("nodes", []):
			var p: String = n.path
			if p == path:
				count += 1
				inside = count == nth
				if inside:
					origin = Vector2(float(n.x), float(n.y))
			elif inside and not p.begins_with(path + "/"):
				inside = false
				if count >= nth:
					return out
			if inside:
				var m: Dictionary = n.duplicate()
				m["path"] = p.substr(path.length()).trim_prefix("/")
				m["x"] = float(n.x) - origin.x
				m["y"] = float(n.y) - origin.y
				out.append(m)
	return out


## Een sjabloon (template()) bouwen onder `root`: pad -> Control ("" = het exemplaar zelf, op (0, 0) van root).
static func build_template(nodes: Array, root: Control) -> Dictionary:
	var made := {}
	var pos := {}
	for n in nodes:
		var rel: String = n.path
		var parent: Control = root
		var origin := Vector2.ZERO
		if rel != "":
			var pp := rel.get_base_dir() if "/" in rel else ""
			if not made.has(pp):
				continue
			parent = made[pp]
			origin = pos[pp]
		var c := _make(n)
		c.name = String(rel.get_file() if rel != "" else "Root").validate_node_name()
		c.position = Vector2(float(n.x), float(n.y)) - origin
		c.size = Vector2(maxf(float(n.w), 0.0), maxf(float(n.h), 0.0))
		parent.add_child(c)
		made[rel] = c
		pos[rel] = Vector2(float(n.x), float(n.y))
	return made


## De tekst (Label/RichTextLabel) en het plaatje (TextureRect) in een gebouwd onderdeel.
static func label_in(c: Node) -> Control:
	while c != null and not (c is Label or c is RichTextLabel):
		c = c.get_child(0) if c.get_child_count() > 0 else null
	return c as Control


static func texture_in(c: Node) -> TextureRect:
	if c == null:
		return null
	if c is TextureRect:
		return c
	for ch in c.get_children():
		if ch is TextureRect:
			return ch
	return null


## Eén onderdeel uit de dump (zonder kinderen), bv. de selectiepijl "SelectionArrowNEW/Mask/Arrow" van canvas "Canvas".
static func make_node(dump: Dictionary, canvas_name: String, path: String) -> Control:
	for cv in dump.get("canvases", []):
		if cv.get("name") != canvas_name:
			continue
		for n in cv.get("nodes", []):
			if n.path == path:
				var c := _make(n)
				c.size = Vector2(float(n.w), float(n.h))
				return c
	return null
