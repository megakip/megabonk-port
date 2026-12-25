extends Control
## Eén keuzekaart (UpgradeButton, C/UpgradeButton.c SetUpgrade/SetItem/SetItemPriced) [B], opgebouwd uit de UI-dump van
## het level-upscherm (spel_levelup2, sjabloon "UpgradeButton (2)", niet gehoverd) [M]:
##   630 x 150; BorderWindow; Background (MyButtonOverlay, GetRarityColorBackground); Overlay (#0000008c) alleen tijdens
##   hover; IconContainer 100 x 100 op (23,3; 35) in de zeldzaamheidskleur, met Background, Shine, Vignette en Icon 90 x 90;
##   t_Name (158,7; 27) 341 x 50 auto 18-36; t_Rarity gecentreerd boven het icoon, auto 16-26; t_Description
##   (158,3; 67,5) 432,6 x 55 auto 14-28, letterafstand 5, regelafstand 5, onderste marge -15,78 (de tekst mag dus
##   15,78 lager doorlopen); t_Level rechtsboven (470; 20) 130 x 27 auto 24-30, onderste marge -15,78 [B] data/_components.
## TMP enableAutoSizing: de grootste maat tussen min en max waarbij de tekst (met afbreken) in het vak past.
## Hover = schaal 1,03 (hoverScale); 0,5 s na het openen pas klikbaar (EnableButton); in banish-modus "BANISH".
## Hergebruik (19-10, Switch-test 4, O-4): het sjabloon (nodes, knop, lagen) wordt één keer per kaart gebouwd; een nieuwe
## setup zet alleen de kleuren, het icoon en de teksten. De auto-size-maat van een tekst wordt onthouden (zelfde vak en
## tekst = zelfde maat), dan één opmaak in plaats van de lus. Openen van het level-up-venster eerst ~15-18 ms (pc).

signal picked(index: int)

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const K := preload("res://scripts/ui/ui_kit.gd")
const D := preload("res://scripts/ui/ui_data.gd")

const DUMP := "spel_levelup2"
const CARDS := "GameUI/EncounterWindows/LevelupScreen/New/W_Offers/WindowLayers/Content/"
const TEMPLATE := CARDS + "UpgradeButton (2)"
const HOVERED := CARDS + "UpgradeButton"        # het gehoverde exemplaar: Background/Overlay heeft daar een plaatje
const HOVER_SCALE := 1.03                        # UpgradeButton.hoverScale [B] (prefab)
const CLICK_DELAY := 0.5                         # Invoke("EnableButton", 0.5) [B]
const TMP_MARGIN := {"t_Description": [0.0, 0.0, 0.0, -15.779], "t_Level": [0.0, 0.0, 0.0, -15.779]}   # m_margin [B]
const TMP_SPACING := {"t_Description": 5.0}      # m_characterSpacing (em/100) [B]

static var _tpl: Array = []
static var _overlay_node: Dictionary = {}
static var _tpl_text: Dictionary = {}       # "Background/<sleutel>" -> tekstinstellingen uit het sjabloon
static var _fit_size: Dictionary = {}       # "<sleutel>|<tekst>" -> de gevonden auto-size-maat
static var _fv_cache: Dictionary = {}       # [font, letterafstand] -> FontVariation

var index := 0
var offer: Dictionary = {}
var compact := false
var disabled := false
var banish_mode := false
var interactable := false
var _hover := false
var _btn: Button
var _hover_overlay: Control
var _banish_overlay: Control
var _cant_afford: Control
var _tween: Tween
var _made: Dictionary = {}
var _icon_rect: TextureRect = null
var _gen := 0                     # telt setup(): de klik-vertraging van een eerdere opening telt niet meer


static func _load_template() -> void:
	if not _tpl.is_empty():
		return
	var dump := UNITY_UI.load_dump(DUMP)
	_tpl = UNITY_UI.template(dump, "GameUI", TEMPLATE)
	for n in UNITY_UI.template(dump, "GameUI", HOVERED):
		if str(n.get("path", "")) == "Background/Overlay":
			_overlay_node = n
	for n in _tpl:
		_tpl_text[str(n.get("path", ""))] = n.get("text", {})


func setup(i: int, p_offer: Dictionary, p_kind: String, p_compact: bool = false) -> void:
	index = i
	offer = p_offer
	compact = p_compact
	_load_template()
	custom_minimum_size = Vector2(630, 150)
	size = custom_minimum_size
	mouse_filter = Control.MOUSE_FILTER_PASS
	if _made.is_empty():
		_build_once()
	# terug naar de rust-stand (hergebruikte kaart): geen hover, schaal 1
	_hover = false
	if _tween:
		_tween.kill()
		_tween = null
	scale = Vector2.ONE
	if _hover_overlay:
		_hover_overlay.visible = false
	if _banish_overlay:
		_banish_overlay.visible = false
	_build(p_kind)
	interactable = false
	_gen += 1
	var g := _gen
	get_tree().create_timer(CLICK_DELAY, true, false, true).timeout.connect(func() -> void:
		if g == _gen:
			interactable = true)


## Het sjabloon, de klikknop en de lagen: één keer per kaart (O-4).
func _build_once() -> void:
	_made = UNITY_UI.build_template(_tpl, self)
	var root: Control = _made.get("")
	if root:
		root.position = Vector2.ZERO
	for k in _made:
		(_made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	var icon_holder: Control = _made.get("Background/IconContainer/Icon")
	if icon_holder:
		for c in icon_holder.get_children():
			icon_holder.remove_child(c)
			c.queue_free()
		var tr := TextureRect.new()
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_SCALE
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon_holder.add_child(tr)
		_icon_rect = tr
	# hover-laag (Overlay, #0000008c) uit het gehoverde exemplaar
	var ov: Control = _made.get("Background/Overlay")
	if ov and not _overlay_node.is_empty():
		var n: Dictionary = _overlay_node.duplicate()
		n["path"] = ""
		n["s"] = 1.0
		var tmp := UNITY_UI.build_template([n], ov)
		_hover_overlay = tmp.get("")
		if _hover_overlay:
			_hover_overlay.position = Vector2.ZERO
			_hover_overlay.size = ov.size
			_hover_overlay.visible = false
	# onzichtbare klikknop over de hele kaart
	_btn = K.invisible_button()
	_btn.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_btn.mouse_entered.connect(_on_hover.bind(true))
	_btn.mouse_exited.connect(_on_hover.bind(false))
	_btn.focus_entered.connect(_on_hover.bind(true))
	_btn.focus_exited.connect(_on_hover.bind(false))
	_btn.pressed.connect(func() -> void:
		if not disabled and interactable:
			picked.emit(index))
	add_child(_btn)

	# kan-ik-het-betalen-overlay (OverlayCantAfford #000000a6) voor kaarten met een prijs
	_cant_afford = K.rect(Color("000000a6"))
	_cant_afford.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_cant_afford.visible = false
	_cant_afford.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_cant_afford)

	# banish-overlay (#630000f2): "BANISH" (52) en daaronder "This item will no longer appear"
	_banish_overlay = Panel.new()
	_banish_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_banish_overlay.add_theme_stylebox_override("panel", K.sbox("MyButtonOverlay", 12, Color("630000f2")))
	_banish_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bv := VBoxContainer.new()
	bv.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bv.alignment = BoxContainer.ALIGNMENT_CENTER
	bv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bv.add_child(K.label(Data.text("Game_Ui/ENCOUNTER_BANISH", "Banish").to_upper(), 52, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 7))
	bv.add_child(K.label("This item will no longer appear", 26, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 5))
	_banish_overlay.add_child(bv)
	_banish_overlay.visible = false
	add_child(_banish_overlay)

	pivot_offset = size * 0.5


## Kleuren, icoon en teksten van dit aanbod (SetUpgrade/SetItem/SetItemPriced) op het gebouwde sjabloon.
func _build(kind_hint: String) -> void:
	var okind: String = str(offer.get("kind", kind_hint))
	var rarity: String = str(offer.get("rarity", "Common"))
	var col := K.rarity_color(rarity, okind)
	# kleuren (SetUpgrade/SetItem): achtergrond = kleur x 0,2, IconContainer en zijn Background = de kleur [B]
	_tint("Background", K.rarity_bg(col))
	_tint_raw("Background/IconContainer", col)
	_tint_raw("Background/IconContainer/Background", col)
	if _icon_rect:
		_icon_rect.texture = K.icon(offer.get("icon", ""))
	# teksten
	_fit("t_Name", str(offer.get("name", "")))
	var rar_txt := rarity
	if okind == "item":
		rar_txt = rarity                         # SetItem: EItemRarity.ToString() [B]
	_fit("t_Rarity", rar_txt, col)
	_fit("t_Description", _description(rarity))
	var lvl_txt := ""
	if okind in ["weapon", "tome"]:
		var lvl := int(offer.get("level", 0))
		lvl_txt = "NEW" if lvl < 1 else "LVL %d" % lvl
	elif offer.has("price"):
		lvl_txt = "<color=white><sprite name=gold> %s" % K.fmt_int(float(offer["price"]))   # SetItemPriced [B]
	_fit("t_Level", lvl_txt)
	if _cant_afford:
		_cant_afford.visible = false
	_update_afford()


## De beschrijving: de stat-regels (SetUpgrade), of de itembeschrijving (SetItem: ItemData.GetDescription) [B].
func _description(rarity: String) -> String:
	var lines: Array = []
	for l in offer.get("lines", []):
		var ls := str(l)
		if ls.strip_edges() == "" or (rarity == "New" and ls.strip_edges().to_lower() == "new"):
			continue
		lines.append(_tmp_line(ls))
	var desc := str(offer.get("description", ""))
	if str(offer.get("kind", "")) == "item" and desc != "":
		return desc
	if lines.is_empty():
		return desc
	return "\n".join(lines)


## Een stat-regel in de TMP-vorm van het origineel (dump spel_levelup2): '<color=#ffe88a>Naam</color>: oud <sprite
## name=arrow> <color=green>nieuw</color>' of '<color=#ffe88a>Naam</color>: +waarde' [M].
static func _tmp_line(line: String) -> String:
	if line.contains("<"):
		return line
	var m := RegEx.create_from_string("^(.*?)\\s+([^\\s]+)\\s*->\\s*(\\S+)$").search(line)
	if m:
		return "<color=#ffe88a>%s</color>: %s <sprite name=arrow> <color=green>%s</color>" % [m.get_string(1), m.get_string(2), m.get_string(3)]
	var m2 := RegEx.create_from_string("^(.*?)\\s+([+\\-x][^\\s]*)$").search(line)
	if m2:
		return "<color=#ffe88a>%s</color>: %s" % [m2.get_string(1), m2.get_string(2)]
	return line


func _tint(path: String, c: Color) -> void:
	var n: Control = _made.get(path)
	if n == null:
		return
	for ch in n.get_children():
		if ch is Control and not (ch is Label or ch is RichTextLabel):
			if ch is NinePatchRect or ch is TextureRect or ch is ColorRect:
				ch.self_modulate = c
			elif ch.get_child_count() > 0 and ch.get_child(0) is NinePatchRect:
				(ch.get_child(0) as CanvasItem).self_modulate = c
			break


func _tint_raw(path: String, c: Color) -> void:
	var n: Control = _made.get(path)
	if n == null:
		return
	for ch in n.get_children():
		if ch is ColorRect:
			(ch as ColorRect).color = c
			return
		if ch is TextureRect:
			(ch as TextureRect).self_modulate = c
			return


## Een TMP-tekst van het sjabloon opnieuw zetten met auto-size (TMP enableAutoSizing), tags (BBCode), letter- en
## regelafstand en de TMP-marges. De maat zakt in stappen van 1 tot de tekst in het vak past (min..max) [B]/[A].
func _fit(key: String, txt: String, col: Variant = null) -> void:
	var holder: Control = _made.get("Background/" + key)
	if holder == null:
		return
	var td: Dictionary = (_tpl_text.get("Background/" + key, {}) as Dictionary).duplicate()
	# de tekst-node van een vorige setup hergebruiken (zelfde sleutel = zelfde instellingen; de opmaak zet alles opnieuw)
	var rl: RichTextLabel = holder.get_child(0) as RichTextLabel if holder.get_child_count() > 0 else null
	if txt == "":
		if rl:
			rl.visible = false
			rl.text = ""
		return
	if col is Color:
		td["color"] = [col.r, col.g, col.b, col.a]
	var m: Array = TMP_MARGIN.get(key, [0.0, 0.0, 0.0, 0.0])
	if rl == null:
		for c in holder.get_children():
			holder.remove_child(c)
			c.queue_free()
		rl = RichTextLabel.new()
		rl.bbcode_enabled = true
		rl.scroll_active = false
		rl.fit_content = false
		rl.clip_contents = false
		rl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if int(td.get("wrap", 1)) == 1 else TextServer.AUTOWRAP_OFF
		rl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		rl.offset_left = m[0]
		rl.offset_top = m[1]
		rl.offset_right = -m[2]
		rl.offset_bottom = -m[3]
		holder.add_child(rl)
	rl.visible = true
	var box := Vector2(holder.size.x - m[0] - m[2], holder.size.y - m[1] - m[3])
	var hi := float(td.get("max", td.get("size", 24))) if bool(td.get("auto", false)) else float(td.get("size", 24))
	var lo := float(td.get("min", 10)) if bool(td.get("auto", false)) else hi
	var font := UNITY_UI.font(str(td.get("font", "")))
	var spacing := float(TMP_SPACING.get(key, float(td.get("spacing", 0.0))))
	var ck := key + "|" + txt
	var s: float = float(_fit_size.get(ck, -1.0))
	if s > 0.0:
		# al eens gepast (zelfde vak, zelfde tekst): meteen die maat
		_style(rl, td, s, font, spacing)
		UNITY_UI.set_text(rl, txt, int(td.get("style", 0)), s)
	else:
		s = hi
		while true:
			_style(rl, td, s, font, spacing)
			UNITY_UI.set_text(rl, txt, int(td.get("style", 0)), s)
			if s <= lo or _fits(rl, box, s):
				break
			s -= 1.0
		_fit_size[ck] = s
	rl.set_meta("font_size", s)


func _style(rl: RichTextLabel, td: Dictionary, s: float, font: Font, spacing: float) -> void:
	UNITY_UI.apply_text_style(rl, td, s)
	if spacing != 0.0:
		var sg := int(round(spacing / 100.0 * s))
		var fk := [font, sg]
		var fv: FontVariation = _fv_cache.get(fk)
		if fv == null:
			fv = FontVariation.new()
			fv.base_font = font
			fv.spacing_glyph = sg
			_fv_cache[fk] = fv
		rl.add_theme_font_override("normal_font", fv)
		rl.add_theme_font_override("bold_font", fv)


func _fits(rl: RichTextLabel, box: Vector2, s: float) -> bool:
	# breedte: geen regel mag breder zijn dan het vak (één woord dat niet past -> kleiner, zoals TMP)
	var h := rl.get_content_height()
	if h > box.y + 0.5:
		return false
	var w := rl.get_content_width()
	return w <= box.x + 0.5


func _update_afford() -> void:
	if _cant_afford == null:
		return
	if offer.has("price"):
		_cant_afford.visible = float(offer["price"]) > D.gold()


func set_banish_mode(on: bool) -> void:
	banish_mode = on
	if _banish_overlay:
		_banish_overlay.visible = on and _hover


func set_disabled(v: bool) -> void:
	disabled = v
	modulate = Color(0.55, 0.55, 0.55) if v else Color.WHITE


func focus_card() -> void:
	if _btn:
		_btn.grab_focus()


func _on_hover(on: bool) -> void:
	_hover = on
	if _tween:
		_tween.kill()
	_tween = create_tween()
	_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	var s := HOVER_SCALE if (on and not disabled) else 1.0
	_tween.tween_property(self, "scale", Vector2(s, s), 0.06)
	if _hover_overlay:
		_hover_overlay.visible = on
	if _banish_overlay:
		_banish_overlay.visible = on and banish_mode
