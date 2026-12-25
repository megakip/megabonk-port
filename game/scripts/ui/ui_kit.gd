extends RefCounted
## Gedeelde bouwstenen voor het menu en alle schermen: lettertype, kleuren, kaders, knoppen, iconen.
## Gebruik: const K := preload("res://scripts/ui/ui_kit.gd") en dan K.label(...).
## Alle maten zijn in "Unity-pixels" van het canvas 1920x1080 (CanvasScaler van GameUI, match 0,5);
## de lagen worden met scale_layer() naar het echte venster geschaald.

const SFX := preload("res://scripts/audio/sfx.gd")

const REF_W := 1920.0
const REF_H := 1080.0
const FONT_PATH := "res://assets/mb/fonts/alagard @128.ttf"      # alagard: het lettertype van de HUD (doc: TMP-fontasset "alagard SDF")
const SPRITE_DIRS := ["res://assets/mb/sprites/", "res://assets/mb/textures/"]

# Zeldzaamheidskleuren: MyColorUtility.cctor (ColorUtility.TryParseHtmlString-teksten), [B].
const C_NEW := Color("ffffff")
const C_COMMON := Color("4dff97")
const C_UNCOMMON := Color("0ca7fa")
const C_RARE := Color("ff00f4")
const C_EPIC := Color("ff2929")
const C_LEGENDARY := Color("ffe300")

const C_GOLD := Color("fff600")        # T_Gold in de HUD-scene
const C_SILVER := Color("c5e6ec")      # T_Silver
const C_XP := Color("00deff")          # T_Xp
const C_WINDOW_BG := Color("141614")   # Content van de vensters
const C_WINDOW_FRAME := Color("282e2a")
const C_HEADER_BG := Color("2a483d")
const C_FOOTER_BG := Color("1c2220")
const C_BTN_BANISH := Color("ff4c4c")
const C_BTN_SKIP := Color("3cbe5c")
const C_BTN_REFRESH := Color("3fa2f3")
const C_BTN_TAKE := Color("00a0ff")
const C_BTN_NEUTRAL := Color("898989")

static var _font: Font = null
static var _index: Dictionary = {}      # naam (zonder " @id") -> res://-pad
static var _cache: Dictionary = {}      # pad -> Texture2D
static var _icon_cache: Dictionary = {}


# ---------------------------------------------------------------- lettertype en tekst

static func font() -> Font:
	if _font == null:
		_font = load(FONT_PATH) as Font
		if _font == null:
			_font = ThemeDB.fallback_font
	return _font


## Een label met het spelletterytpe, een zwarte rand en vaste kleur (TMP-stijl).
static func label(text: String, size: int = 28, color: Color = Color.WHITE, align: int = HORIZONTAL_ALIGNMENT_LEFT,
		outline: int = 4) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = align as HorizontalAlignment
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	style_label(l, size, color, outline)
	return l


static func style_label(l: Control, size: int, color: Color, outline: int = 4) -> void:
	l.add_theme_font_override("font", font())
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	l.add_theme_constant_override("outline_size", outline)


## RichTextLabel met BBCode (de beschrijvingen van upgrades gebruiken kleurtags).
static func rich(text: String, size: int = 24, color: Color = Color.WHITE, align: int = HORIZONTAL_ALIGNMENT_LEFT) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.add_theme_font_override("normal_font", font())
	r.add_theme_font_override("bold_font", font())
	r.add_theme_font_size_override("normal_font_size", size)
	r.add_theme_font_size_override("bold_font_size", size)
	r.add_theme_color_override("default_color", color)
	r.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	r.add_theme_constant_override("outline_size", maxi(2, int(size / 8.0)))
	r.add_theme_constant_override("line_separation", 2)
	r.horizontal_alignment = align as HorizontalAlignment
	r.text = tmp_to_bbcode(text)
	return r


## TextMeshPro-tags naar BBCode: <color=#rrggbb>..</color> blijft kleur, <size=..>/<sprite ..> verdwijnen.
static func tmp_to_bbcode(s: String) -> String:
	var out := s
	var rx := RegEx.new()
	rx.compile("<color=(#[0-9a-fA-F]{6,8})>")
	out = rx.sub(out, "[color=$1]", true)
	out = out.replace("</color>", "[/color]")
	var rx2 := RegEx.new()
	rx2.compile("<[^>]*>")
	out = rx2.sub(out, "", true)
	return out


## Zelfde tekst zonder tags (voor gewone Labels).
static func strip_tags(s: String) -> String:
	var rx := RegEx.new()
	rx.compile("<[^>]*>|\\[/?color[^\\]]*\\]")
	return rx.sub(s, "", true)


const STAT_NAME_COLOR := "#ffe88a"        # stat-link in beschrijvingen (StatUtility) [B]


## "Damage +12%" / "Crit Chance 5% -> 8%" naar BBCode: de statnaam in #ffe88a, bij een pijl de nieuwe waarde groen.
## [B] StatUtility-opmaak (naam in link-kleur, nieuw in groen), tekstvorm [A]
static func style_stat_line(line: String) -> String:
	var s := tmp_to_bbcode(line)
	if s.contains("[color"):
		return s
	var rx := RegEx.new()
	rx.compile("^(.*?)\\s+([^\\s]+)\\s*->\\s*(\\S+)$")
	var m := rx.search(s)
	if m:
		return "[color=%s]%s[/color]: %s [color=#ffffff99]>[/color] [color=#4dff4d]%s[/color]" % [STAT_NAME_COLOR, m.get_string(1), m.get_string(2), m.get_string(3)]
	var rx2 := RegEx.new()
	rx2.compile("^(.*?)\\s+([+\\-x][^\\s]*)$")
	var m2 := rx2.search(s)
	if m2:
		return "[color=%s]%s[/color]: %s" % [STAT_NAME_COLOR, m2.get_string(1), m2.get_string(2)]
	return s


# ---------------------------------------------------------------- kleuren

## Zeldzaamheidskleur. kind == "item" gebruikt EItemRarity (Common, Rare, Epic, Legendary), de rest ERarity.
## GetItemRarityColor: Common = groen, Rare = blauw (uncommon), Epic = roze (rare), Legendary = geel. [B]
static func rarity_color(rarity: String, kind: String = "") -> Color:
	if kind == "item":
		match rarity:
			"Common": return C_COMMON
			"Rare": return C_UNCOMMON
			"Epic": return C_RARE
			"Legendary": return C_LEGENDARY
			"Corrupted": return Color(1, 0, 0)
			"Quest": return Color(1, 1, 1)
		return Color(0.5, 0.5, 0.5)
	match rarity:
		"New": return C_NEW
		"Common": return C_COMMON
		"Uncommon": return C_UNCOMMON
		"Rare": return C_RARE
		"Epic": return C_EPIC
		"Legendary": return C_LEGENDARY
	return C_COMMON


## GetRarityColorBackground: (0 - c) x 0,8 + c = c x 0,2 per kanaal; alfa naar 1. [B]
static func rarity_bg(c: Color) -> Color:
	return Color(c.r * 0.2, c.g * 0.2, c.b * 0.2, 1.0)


static func rarity_text(rarity: String) -> String:
	return Data.text("Rarities/" + rarity, rarity)


# ---------------------------------------------------------------- tekstuur-zoeker

static func _build_index() -> void:
	if not _index.is_empty():
		return
	# eerste map wint: sprites (UI-kaders) gaan voor textures
	for dir in SPRITE_DIRS:
		# in een export staan hier alleen .import-bestanden; ResourceLoader geeft dan de echte namen
		for f in Data.list_dir(dir):
			if not f.ends_with(".png"):
				continue
			var base := f.get_basename()
			var at := base.rfind(" @")
			var key := base.substr(0, at) if at >= 0 else base
			if not _index.has(key):
				_index[key] = dir + f


## UI-sprite of -tekstuur op naam, bv. tex("BorderWindow"). null als hij niet bestaat.
static func tex(name: String) -> Texture2D:
	_build_index()
	var path: String = _index.get(name, "")
	if path == "":
		push_warning("UiKit: tekstuur '%s' niet gevonden" % name)
		return null
	return load_tex(path)


static func load_tex(path: String) -> Texture2D:
	if path == "":
		return null
	if _cache.has(path):
		return _cache[path]
	var t: Texture2D = null
	if ResourceLoader.exists(path):
		t = load(path) as Texture2D
	_cache[path] = t
	return t


## Icoon uit een speldata-verwijzing ("Texture2D:Fox@sharedassets1.assets#1385") of een res://-pad.
static func icon(ref: Variant) -> Texture2D:
	if typeof(ref) != TYPE_STRING or ref == "":
		return null
	var s: String = ref
	if s.begins_with("res://"):
		return load_tex(s)
	if _icon_cache.has(s):
		return _icon_cache[s]
	var t := load_tex(Data.asset(s))
	_icon_cache[s] = t
	return t


# ---------------------------------------------------------------- stijlen en kaders

## 9-delig kader of vulling uit een sprite (Unity "Sliced" Image).
static func sbox(sprite: String, margin: int, tint: Color = Color.WHITE, draw_center: bool = true,
		margin_bottom: int = -1) -> StyleBoxTexture:
	var sb := StyleBoxTexture.new()
	sb.texture = tex(sprite)
	sb.texture_margin_left = margin
	sb.texture_margin_right = margin
	sb.texture_margin_top = margin
	sb.texture_margin_bottom = margin if margin_bottom < 0 else margin_bottom
	sb.modulate_color = tint
	sb.draw_center = draw_center
	return sb


## Eenvoudige effen vlak (RawImage met kleur).
static func flat(color: Color, radius: int = 0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	return sb


static func rect(color: Color) -> ColorRect:
	var r := ColorRect.new()
	r.color = color
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


static func tex_rect(t: Texture2D, size: Vector2 = Vector2.ZERO, tint: Color = Color.WHITE) -> TextureRect:
	var r := TextureRect.new()
	r.texture = t
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.modulate = tint
	if size != Vector2.ZERO:
		r.custom_minimum_size = size
		r.size = size
	return r


## Het spelkader: gekleurde vulling + sierrand (Image MyButtonOverlay + Image BorderWindow in de originele vensters).
static func frame(bg: Color = C_WINDOW_FRAME, pad: int = 0, border: String = "BorderWindow") -> Control:
	var fp: PanelContainer = load("res://scripts/ui/frame_panel.gd").new()
	fp.set("bg_color", bg)
	fp.set("border_sprite", border)
	fp.set("pad", pad)
	return fp


## Knop in Megabonk-stijl (MyButtonNew getint, hover lichter, ingedrukt donkerder).
static func button(text: String, color: Color = C_BTN_NEUTRAL, size: int = 26, min_size: Vector2 = Vector2(220, 60),
		hover_color: Color = Color(-1, -1, -1)) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = min_size
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_font_override("font", font())
	b.add_theme_font_size_override("font_size", size)
	b.add_theme_color_override("font_color", Color.WHITE)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.add_theme_color_override("font_focus_color", Color.WHITE)
	b.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.45))
	b.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	b.add_theme_constant_override("outline_size", maxi(3, int(size / 7.0)))
	b.add_theme_stylebox_override("normal", sbox("MyButtonNew", 9, color, true, 12))
	var hov := color.lightened(0.25) if hover_color.r < 0.0 else hover_color
	b.add_theme_stylebox_override("hover", sbox("MyButtonNew", 9, hov, true, 12))
	b.add_theme_stylebox_override("pressed", sbox("MyButtonNew", 9, color.darkened(0.25), true, 12))
	b.add_theme_stylebox_override("focus", sbox("MyButtonNew", 9, hov, true, 12))
	b.add_theme_stylebox_override("disabled", sbox("MyButtonNew", 9, color.darkened(0.55), true, 12))
	wire_button(b)
	return b


## Hover- en klikgeluid en schaal bij hover van een knop (MyButton: hoverScale 1,05, uiSelect "Select" 0,5 en uiClick "Enter5" 0,75). [B]
## De schaal loopt via een tween om het midden van de knop.
static func wire_button(b: BaseButton, hover_scale: float = 1.05, sounds: bool = true) -> void:
	b.resized.connect(func() -> void: b.pivot_offset = b.size * 0.5)
	var enter := func() -> void:
		if b.disabled:
			return
		if sounds:
			SFX.play_lin("Select", 0.5 * randf_range(0.85, 1.15), 1.0, 0.03, 0.06)   # RandomSfx UiSelect: volume x (1 +-0,15) [B]
		_scale_to(b, hover_scale)
	var leave := func() -> void: _scale_to(b, 1.0)
	b.mouse_entered.connect(enter)
	b.mouse_exited.connect(leave)
	b.focus_entered.connect(func() -> void: _scale_to(b, hover_scale))
	b.focus_exited.connect(leave)
	if sounds:
		b.pressed.connect(func() -> void: SFX.play_lin("Enter5", 0.75 * randf_range(0.9, 1.1), 1.0, 0.02, 0.06))   # RandomSfx UiClick +-0,1 [B]


static func _scale_to(c: Control, s: float) -> void:
	if not c.is_inside_tree():
		return
	var key := "_hover_tw"
	if c.has_meta(key):
		var old: Tween = c.get_meta(key)
		if old and old.is_valid():
			old.kill()
	var tw := c.create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(c, "scale", Vector2(s, s), 0.08)
	c.set_meta(key, tw)


## Doorzichtige knop die alleen een gebied klikbaar maakt (de kaarten van het level-up-scherm).
static func invisible_button() -> Button:
	var b := Button.new()
	b.flat = true
	b.focus_mode = Control.FOCUS_ALL
	var empty := StyleBoxEmpty.new()
	for s in ["normal", "hover", "pressed", "focus", "disabled"]:
		b.add_theme_stylebox_override(s, empty)
	return b


## Zet een Control midden in zijn ouder met vaste grootte (anchors midden, offsets +-halve grootte).
static func center(c: Control, sz: Vector2) -> void:
	c.set_anchors_preset(Control.PRESET_CENTER)
	c.offset_left = -sz.x * 0.5
	c.offset_right = sz.x * 0.5
	c.offset_top = -sz.y * 0.5
	c.offset_bottom = sz.y * 0.5
	c.grow_horizontal = Control.GROW_DIRECTION_BOTH
	c.grow_vertical = Control.GROW_DIRECTION_BOTH


# ---------------------------------------------------------------- opmaak

## 1:23, 12:05 (GameTimer: minuten:seconden, naar beneden afgerond; minuten niet gevuld). [B] doc 3 §1.2
static func fmt_clock(seconds: float) -> String:
	var s := maxi(0, int(floor(seconds)))
	return "%d:%02d" % [s / 60, s % 60]


static func fmt_int(v: float) -> String:
	return str(int(round(v)))


## Gehele getallen met duizendtallen zoals .NET "N0" in het Engels: 12,345. [B] (HUD en eindscherm gebruiken N0)
static func fmt_big(v: float) -> String:
	var s := str(int(floor(v + 0.0001))) if v >= 0.0 else str(int(ceil(v - 0.0001)))
	var neg := s.begins_with("-")
	if neg:
		s = s.substr(1)
	var out := ""
	var n := s.length()
	for i in n:
		out += s[i]
		var left := n - i - 1
		if left > 0 and left % 3 == 0:
			out += ","
	return ("-" if neg else "") + out


## DamageNumbers.FormatDamageNumber: onder 10000 met duizendtallen; daarboven K, M, B, T, Q... met één decimaal. [B]
static func fmt_damage(v: float) -> String:
	if v < 10000.0:
		return fmt_big(v)
	var suffixes := ["", "K", "M", "B", "T", "Q", "Qi", "Sx", "Sp", "Oc", "No", "Dc", "Ud"]
	var i := 0
	while v >= 1000.0 and i < suffixes.size() - 1:
		v /= 1000.0
		i += 1
	var s := "%.1f" % v
	if s.ends_with(".0"):
		s = s.trim_suffix(".0")
	return s + suffixes[i]


# ---------------------------------------------------------------- schaling

## Zet de laag op de schaal van het Unity-canvas (1920x1080, match 0,5) en geeft de grootte van het canvas terug.
static func scale_layer(layer: CanvasLayer, viewport: Viewport) -> Vector2:
	var vs: Vector2 = viewport.get_visible_rect().size
	var s: float = sqrt((vs.x / REF_W) * (vs.y / REF_H))     # log-gemiddelde bij match 0,5
	layer.scale = Vector2(s, s)
	return vs / s


# ---------------------------------------------------------------- inventaris-hulp

## Wapens, tomes of items uit Run.inventory als lijst van {id, level, icon, name, rarity}, ongeacht de vorm.
## Ondersteunt: Dictionary (id -> level of Dictionary), Array van Dictionary/Node/String.
static func inventory_entries(container: Variant, cls: String) -> Array:
	var out: Array = []
	if container == null:
		return out
	if typeof(container) == TYPE_DICTIONARY:
		for k in container:
			var v: Variant = container[k]
			var e := _entry(str(k), v, cls)
			if not e.is_empty():
				out.append(e)
	elif typeof(container) == TYPE_ARRAY or typeof(container) == TYPE_PACKED_STRING_ARRAY:
		for v in container:
			var e := _entry("", v, cls)
			if not e.is_empty():
				out.append(e)
	return out


## Eigenschap of methode van een object (de inventaris-klassen gebruiken beide: .level of .icon()).
static func _ov(o: Object, n: String) -> Variant:
	if n in o:
		return o.get(n)
	if o.has_method(n):
		return o.call(n)
	return null


static func _entry(key: String, v: Variant, cls: String) -> Dictionary:
	var id := key
	var level := 1
	var amount := 1
	var disp := ""
	var ic: Texture2D = null
	var src: Variant = v
	match typeof(v):
		TYPE_INT, TYPE_FLOAT:
			level = int(v)
			amount = int(v)
		TYPE_STRING:
			if id == "":
				id = v
		TYPE_DICTIONARY:
			if id == "":
				id = str(v.get("id", v.get("name", v.get("data_name", ""))))
			level = int(v.get("level", v.get("amount", 1)))
			amount = int(v.get("amount", level))
			disp = str(v.get("name", ""))
			if v.get("icon") is Texture2D:
				ic = v.get("icon")
		TYPE_OBJECT:
			if v == null or not is_instance_valid(v):
				return {}
			var o: Object = v
			for f in ["id", "data_name", "name"]:
				if id == "":
					var got: Variant = _ov(o, f)
					if got != null and str(got) != "":
						id = str(got)
			var lv: Variant = _ov(o, "level")
			if lv != null:
				level = int(lv)
			var am: Variant = _ov(o, "amount")
			if am == null:
				am = _ov(o, "count")
			if am != null:
				amount = int(am)
			var dn: Variant = _ov(o, "display_name")
			if dn != null:
				disp = str(dn)
			var icv: Variant = _ov(o, "icon")
			if icv is Texture2D:
				ic = icv
			elif typeof(icv) == TYPE_STRING:
				ic = icon(icv)
	if id == "":
		return {}
	# naam van speldata opzoeken (WeaponData-X, TomeData-X, ItemData-X)
	var d: Dictionary = Data.so(cls, id)
	if d.is_empty():
		# sommige bronnen gebruiken de korte naam ("Anvil" voor ItemAnvil)
		d = Data.so(cls, _data_name(cls, cls.trim_suffix("Data") + id))
	if d.is_empty() and cls == "ItemData":
		# het bestand heet soms anders dan het eItem ("Golden Glove", "Moldy Cheese", "Beefy Ring"): zoek op eItem
		d = ItemRegistry.data_for(id)
	if ic == null:
		ic = icon(d.get("icon"))
	if disp == "":
		disp = str(d.get("localizedName", id))
	return {"id": id, "level": level, "amount": amount, "data": d, "icon": ic, "name": disp, "src": src}


## De echte bestandsnaam uit de data-index, zonder op hoofdletters te letten. EWeapon heet "Flamewalker" en
## "Frostwalker", de bestanden WeaponFlameWalker.json en WeaponFrostWalker.json [B] data/WeaponData. Windows opent
## ze toch (met een waarschuwing), de Switch (datapakket, hoofdlettergevoelig) niet.
static func _data_name(cls: String, name: String) -> String:
	var low := name.to_lower()
	for n in Data._index.get(cls, []):
		if String(n).to_lower() == low:
			return String(n)
	return name
