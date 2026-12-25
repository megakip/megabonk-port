extends Control
## Shrine-scherm (EncounterUi, GameUI/EncounterWindows/EncounterWindow/EncounterWindowNew) voor de Charge shrine
## ("RandomStats"/"ChargeShrine") en de andere vensters zonder kaarten (Balance shrine, Greed altar) [B] C/EncounterUi.c,
## C/EncounterButton.c. Opgebouwd uit de UI-dump van het origineel (spel_shrine, MbMeter scenario beeld_shrine) [M]:
##   het venster staat in het midden (960, 540) en is zo breed als de breedste aanbiedingstekst (ContentSizeFitter op elk
##   niveau, TextSizer MaxSize 1000): knop = tekst + 2 x 25, Content = knop + 2 x 100; hoogte = kop 70 + beschrijving 60 +
##   Content (25 boven, 15 tussen de knoppen, 50 onder) [M];
##   aanbieding (EncounterButton): BorderWindow, Background (MyButtonOverlay, GetRarityColorBackground), SelectedOverlay
##   (#0000008c, alleen bij hover), RarityContainer (25, 20) in RarityToColor met Outline (2 px binnen, kleur x 0,2),
##   Vignette (Vignette2, #000000b2) en T_Rarity (24, wit, gecentreerd), daaronder (10 lager) T_Description (28,
##   auto 18-28): "Gain <b><color=#24ff36>waarde</color></b> <color=#ffe88a>stat</color>" [M];
##   de laatste knop SetDeclineOffer: geen RarityContainer, achtergrond negativeColor x 0,2 (#2d0a0a), "Ignore Offers" [B].
##   Hover = schaal 1,03 (prefab hoverScale); knoppen 0,5 s uitgeschakeld (TimeoutButton); toets 1-5 vanaf 0,15 s.
## Openen [B]: ScaleOnAwake 0,5 s (schaal = lerp(schaal, 1, InOutCirc(t)) elk beeld), EncounterWindowOpen (0,6),
##   Particles_UI/Encounter aan (encounter_fx.gd: runen achter de HUD en de vensters, geen zichtbare stralen [M]) en
##   LevelupAmbience (0,35, lus); bij sluiten weer uit. Vroeger brede paarse stralen over alles heen (benaderd naar de
##   meetfoto shrine_a074, waar MbMeter ze wel en vóór alles tekent): megakip 17-10, "klopt niet".

signal closed

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const K := preload("res://scripts/ui/ui_kit.gd")
const D := preload("res://scripts/ui/ui_data.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const INV_OVERLAY := preload("res://scripts/ui/inventory_overlay.gd")
const ENCOUNTER_FX := preload("res://scripts/ui/encounter_fx.gd")

const DUMP := "spel_shrine"
const EWN := "GameUI/EncounterWindows/EncounterWindow/EncounterWindowNew"
const SBB := EWN + "/Shadow/Border/Background"
const LAYERS := SBB + "/WindowLayers"
const CONTENT := LAYERS + "/Content"
const OPEN_TIME := 0.5
const CLICK_DELAY := 0.5                 # EncounterButton.TimeoutButton / InvokeDelayed("EnableButton", 0.5) [B]
const KEY_DELAY := 0.15                  # EncounterUi.KeyboardInput: openedAtTime + 0,15 [B]
const HOVER_SCALE := 1.03                # EncounterButton prefab hoverScale [B]
const HEADER_H := 70.0
const DESC_H := 60.0
const PAD_TOP := 25.0
const PAD_BOTTOM := 50.0
const PAD_SIDE := 100.0
const SPACING := 15.0
const BTN_PAD := 25.0                    # links/rechts in de knop
const BTN_PAD_V := 20.0                  # boven/onder in de knop
const RARITY_H := 32.5                   # RarityContainer (Outline 28,5 + 2 x 2)
const RARITY_GAP := 10.0
const SHADOW := 19.0                     # DropShadow rond de rand
const OUTLINE_REF := 116.51              # Outline-breedte bij "Common" (24 px) [M]: tekstbreedte + 2 x opvulling
const NEGATIVE_BG := Color(0.178, 0.038, 0.038)   # negativeColorString x 0,2 [M]

var kind := ""
var payload: Dictionary = {}
var _dump: Dictionary = {}
var _tpl_btn: Array = []                 # EncounterButton(Clone) (niet gehoverd) met RarityContainer
var _tpl_ignore: Array = []              # de laatste: Ignore Offers
var _tpl_hover: Array = []               # de gehoverde eerste knop (SelectedOverlay met plaatje)
var _tpl_nodes := {}                     # pad -> node (kop, beschrijving, randen)
var _root: Control
var _window: Control
var _overlay: Control
var _fx: Control                         # Particles_UI/Encounter (ui_root.gd hangt het in laag 9, achter HUD en vensters)
var _ambience: AudioStreamPlayer
var _buttons: Array = []
var _enc_override: Object = null
var _opened_at := 0.0
var _interactable := false
var _scale_t := 1.0
var _desc_lbl: Control
var _title_lbl: Control


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()


func set_encounters(o: Object) -> void:
	_enc_override = o


func _enc() -> Object:
	return _enc_override if _enc_override else D.encounters()


func _build() -> void:
	_dump = UNITY_UI.load_dump(DUMP)
	var clone_n := 0
	for cv in _dump.get("canvases", []):
		for n in cv.get("nodes", []):
			var p: String = n.path
			if p.begins_with(EWN) and not p.contains("EncounterButton"):
				_tpl_nodes[p] = n
			if p == CONTENT + "/EncounterButton(Clone)":
				clone_n += 1
	# het tweede exemplaar (niet gehoverd, met zeldzaamheid) en het laatste (Ignore Offers)
	_tpl_btn = UNITY_UI.template(_dump, "GameUI", CONTENT + "/EncounterButton(Clone)", 0)
	_tpl_ignore = UNITY_UI.template(_dump, "GameUI", CONTENT + "/EncounterButton(Clone)", maxi(clone_n - 1, 0))
	_tpl_hover = UNITY_UI.template(_dump, "GameUI", CONTENT + "/EncounterButton", 0)
	# Particles_UI/Encounter: runen (CrystalBlueFountain); eerst, dus achter het venster en de InventoryOverlay
	_fx = ENCOUNTER_FX.new()
	add_child(_fx)
	_overlay = INV_OVERLAY.new()
	add_child(_overlay)
	_root = Control.new()
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.size = Vector2(1920, 1080)
	_root.pivot_offset = Vector2(960, 540)
	add_child(_root)
	_window = Control.new()
	_window.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_window)
	_ambience = AudioStreamPlayer.new()
	add_child(_ambience)


## Eén onderdeel uit de dump op een eigen plek en maat (plaatje, kleur en tekststijl uit de dump).
func _node(n: Dictionary, parent: Control, rect: Rect2) -> Control:
	if n.is_empty():
		var c0 := Control.new()
		c0.mouse_filter = Control.MOUSE_FILTER_IGNORE
		parent.add_child(c0)
		c0.position = rect.position
		c0.size = rect.size
		return c0
	var m: Dictionary = n.duplicate()
	m["path"] = ""
	m["x"] = 0.0
	m["y"] = 0.0
	m["w"] = rect.size.x
	m["h"] = rect.size.y
	m["s"] = 1.0
	var made := UNITY_UI.build_template([m], parent)
	var c: Control = made.get("")
	c.position = rect.position
	c.size = rect.size
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


func _tpl(nodes: Array, rel: String) -> Dictionary:
	for n in nodes:
		if str(n.get("path", "")) == rel:
			return n
	return {}


## TMP characterSpacing (em/100) als FontVariation.spacing_glyph.
func _spacing(c: Control, em100: float, size: float) -> void:
	var lab := UNITY_UI.label_in(c)
	if lab == null:
		return
	var fv := FontVariation.new()
	fv.base_font = UNITY_UI.font("alagard SDF")
	fv.spacing_glyph = int(round(em100 / 100.0 * size))
	if lab is Label:
		lab.add_theme_font_override("font", fv)
	else:
		lab.add_theme_font_override("normal_font", fv)


func _set_label(c: Control, txt: String, size_override := 0.0) -> void:
	var lab := UNITY_UI.label_in(c)
	if lab == null:
		return
	UNITY_UI.set_text(lab, txt, 0, size_override if size_override > 0.0 else 28.0)


# ---------------------------------------------------------------- openen

func open(p_kind: String, p_payload: Dictionary) -> void:
	var reopen := visible and p_kind == kind
	kind = p_kind
	payload = p_payload
	_layout()
	if _overlay and _overlay.has_method("refresh"):
		_overlay.refresh()
	if reopen:
		return
	_opened_at = Time.get_ticks_msec() / 1000.0
	_interactable = false
	get_tree().create_timer(CLICK_DELAY, true, false, true).timeout.connect(func() -> void: _interactable = true)
	_root.scale = Vector2.ZERO
	_scale_t = 0.0
	_scale_overlay(0.0)
	visible = true
	SFX.play_lin("EncounterWindowOpen", 0.6)
	_fx.play()
	var st: AudioStream = SFX.stream(SFX.clip_path("LevelupAmbience"))
	if st:
		st = st.duplicate()
		if "loop" in st:
			st.set("loop", true)
		_ambience.stream = st
		_ambience.volume_db = linear_to_db(0.35) + SFX.SFX_DB
		_ambience.play()
	if not _buttons.is_empty():
		(_buttons[0] as Control).call_deferred("grab_focus")


func close() -> void:
	if not visible:
		return
	visible = false
	_fx.stop()
	_ambience.stop()
	closed.emit()


func _process(delta: float) -> void:
	if not visible or _scale_t >= 1.0:
		return
	_scale_t += delta / OPEN_TIME
	var t := clampf(_scale_t, 0.0, 1.0)
	var k := (1.0 - sqrt(1.0 - 4.0 * t * t)) * 0.5 if t < 0.5 else (sqrt(maxf(1.0 - pow(-2.0 * t + 2.0, 2.0), 0.0)) + 1.0) * 0.5
	var s := lerpf(_root.scale.x, 1.0, k)
	_root.scale = Vector2(s, s)
	_scale_overlay(s)


## InventoryOverlay: W_Inventory schaalt om zijn linkerrand, W_Stats (1) om zijn rechterrand, met dezelfde ScaleOnAwake
## als het venster (kist_a014: het linkerpaneel 150 breed op x 5, het rechter tot x 1913) [M].
func _scale_overlay(s: float) -> void:
	if _overlay == null:
		return
	var parts := [[_overlay.find_child("W_Inventory", true, false), Vector2(0, 540)], [_overlay.get("_slots"), Vector2(0, 540)],
		[_overlay.find_child("W_Stats (1)", true, false), Vector2(1920, 540)], [_overlay.get("_stats"), Vector2(1920, 540)]]
	for pair in parts:
		var c := pair[0] as Control
		if c:
			var top_left: Vector2 = c.position + ((c.get_parent() as CanvasItem).get_global_transform().origin if c.get_parent() is CanvasItem else Vector2.ZERO)
			c.pivot_offset = (pair[1] as Vector2) - top_left
			c.scale = Vector2(s, s)


# ---------------------------------------------------------------- opbouw per aanbod (ContentSizeFitter-lay-out)

## "Gain <b><color=#24ff36>15%</color></b> <color=#ffe88a>Elite Spawn Increase</color>" (EncounterOffer.GetEffectsDescription) [M].
func _offer_text(o: Dictionary) -> String:
	var mods: Array = o.get("mods", [])
	if mods.size() == 1 and kind in ["RandomStats", "ChargeShrine"]:
		var m: Dictionary = mods[0]
		var v := StatText.value_string(str(m.get("stat", "")), str(m.get("modifyType", "Flat")), float(m.get("modification", 0.0)))
		return "Gain <b><color=#24ff36>%s</color></b> <color=#ffe88a>%s</color>" % [v.trim_prefix("+"), StatText.stat_name(str(m.get("stat", "")))]
	var lines: Array = []
	for l in o.get("lines", []):
		lines.append(str(l))
	if lines.is_empty():
		return str(o.get("description", o.get("name", "")))
	return "\n".join(lines)


## Voorkeursbreedte en -hoogte van een tekst zoals TMP hem zou zetten (zonder afbreken, max 1000 breed).
func _measure(td: Dictionary, txt: String, size: float) -> Vector2:
	var rl := RichTextLabel.new()
	rl.bbcode_enabled = true
	rl.fit_content = true
	rl.autowrap_mode = TextServer.AUTOWRAP_OFF
	rl.scroll_active = false
	rl.size = Vector2(1000, 10)
	add_child(rl)
	UNITY_UI.apply_text_style(rl, td, size)
	UNITY_UI.set_text(rl, txt, 0, size)
	var w := rl.get_content_width()
	var h := float(rl.get_content_height())
	remove_child(rl)
	rl.free()
	return Vector2(minf(w, 1000.0), h)


func _layout() -> void:
	for c in _window.get_children():
		_window.remove_child(c)
		c.queue_free()
	_buttons.clear()
	var offers: Array = payload.get("offers", [])
	var with_rarity := kind in ["RandomStats", "ChargeShrine"]
	var desc_td: Dictionary = _tpl(_tpl_btn, "Background/SelectedOverlay/T_Description").get("text", {})
	var rar_td: Dictionary = _tpl(_tpl_btn, "Background/SelectedOverlay/RarityContainer/Outline/Vignette/T_Rarity").get("text", {})
	var texts: Array = []
	var text_w := 0.0
	for o in offers:
		var t := _offer_text(o)
		texts.append(t)
		text_w = maxf(text_w, _measure(desc_td, t, 28.0).x)
	var ignore_txt := Data.text("Game_Ui/IGNORE_OFFERS", "Ignore Offers")
	var can_skip := bool(payload.get("can_skip", true))
	if can_skip:
		text_w = maxf(text_w, _measure(desc_td, ignore_txt, 28.0).x)
	text_w = ceilf(text_w)
	var line_h := 28.0                                # TMP-voorkeurshoogte van één regel op 28 [M]
	var btn_w := text_w + 2.0 * BTN_PAD
	var w := btn_w + 2.0 * PAD_SIDE
	var heights: Array = []
	for i in offers.size():
		var lines := maxi(1, str(texts[i]).count("\n") + 1)
		heights.append(BTN_PAD_V * 2.0 + (RARITY_H + RARITY_GAP if with_rarity else 0.0) + line_h * lines)
	var content_h := PAD_TOP + PAD_BOTTOM
	for h in heights:
		content_h += float(h) + SPACING
	if can_skip:
		content_h += BTN_PAD_V * 2.0 + line_h
	elif not heights.is_empty():
		content_h -= SPACING
	var h_total := HEADER_H + DESC_H + content_h
	var org := Vector2(960.0 - w * 0.5, 540.0 - h_total * 0.5)
	# schaduw, rand, achtergrond
	_node(_tpl_nodes.get(EWN + "/Shadow", {}), _window, Rect2(org - Vector2(SHADOW, SHADOW), Vector2(w, h_total) + Vector2(SHADOW, SHADOW) * 2.0))
	_node(_tpl_nodes.get(EWN + "/Shadow/Border", {}), _window, Rect2(org, Vector2(w, h_total)))
	_node(_tpl_nodes.get(SBB, {}), _window, Rect2(org, Vector2(w, h_total)))
	# kop
	_node(_tpl_nodes.get(LAYERS + "/Header/Background", {}), _window, Rect2(org, Vector2(w, HEADER_H)))
	_node(_tpl_nodes.get(LAYERS + "/Header/Border", {}), _window, Rect2(org, Vector2(w, HEADER_H)))
	var title := str(payload.get("title", ""))
	if title == "":
		title = Data.text("Game_Ui/SHRINE_CHARGE_NAME", "Charge Shrine")
	_title_lbl = _node(_tpl_nodes.get(LAYERS + "/Header/T_Title", {}), _window, Rect2(org + Vector2(40, 3), Vector2(w - 40, HEADER_H - 3)))
	_set_label(_title_lbl, title, 30.0)
	_spacing(_title_lbl, 5.0, 30.0)                 # T_Title characterSpacing 5 [M]
	# beschrijving
	var d := str(payload.get("description", ""))
	if d == "":
		d = Data.text("Game_Ui/SHRINE_CHARGE_DESC", "The shrine offers you a reward:")
	_node(_tpl_nodes.get(LAYERS + "/Description/Background", {}), _window, Rect2(org + Vector2(0, HEADER_H), Vector2(w, DESC_H)))
	_desc_lbl = _node(_tpl_nodes.get(LAYERS + "/Description/Background/Text (TMP)", {}), _window,
		Rect2(org + Vector2(45, HEADER_H), Vector2(w - 111, DESC_H)))
	_set_label(_desc_lbl, d, 20.0)
	# knoppen
	var y := org.y + HEADER_H + DESC_H + PAD_TOP
	var x := org.x + PAD_SIDE
	var pad_x := (OUTLINE_REF - _measure(rar_td, "Common", 24.0).x) * 0.5
	for i in offers.size():
		var b := _offer_button(i, offers[i], texts[i], Rect2(x, y, btn_w, float(heights[i])), with_rarity, rar_td, pad_x)
		_buttons.append(b)
		y += float(heights[i]) + SPACING
	if can_skip:
		var ig := _ignore_button(ignore_txt, Rect2(x, y, btn_w, BTN_PAD_V * 2.0 + line_h))
		_buttons.append(ig)


func _button_base(tpl: Array, rect: Rect2, bg: Color) -> Array:
	var holder := Control.new()
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.position = rect.position
	holder.size = rect.size
	holder.pivot_offset = rect.size * 0.5
	_window.add_child(holder)
	var local := Rect2(Vector2.ZERO, rect.size)
	_node(_tpl(tpl, ""), holder, local)
	var back := _node(_tpl(tpl, "Background"), holder, local)
	_tint(back, bg)
	var sel := _node(_tpl(_tpl_btn_hover(), "Background/SelectedOverlay"), holder, local)
	sel.visible = false
	var b := K.invisible_button()
	b.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	holder.add_child(b)
	return [holder, b, sel]


## De gehoverde eerste knop (SelectedOverlay heeft daar het plaatje #0000008c).
func _tpl_btn_hover() -> Array:
	return _tpl_hover


func _tint(c: Control, col: Color) -> void:
	if c == null:
		return
	for ch in c.get_children():
		if ch is NinePatchRect or ch is TextureRect:
			(ch as CanvasItem).self_modulate = col
			return
		if ch is ColorRect:
			(ch as ColorRect).color = col
			return
		if ch.get_child_count() > 0 and ch.get_child(0) is NinePatchRect:
			(ch.get_child(0) as CanvasItem).self_modulate = col
			return


func _offer_button(i: int, offer: Dictionary, txt: String, rect: Rect2, with_rarity: bool, rar_td: Dictionary, pad_x: float) -> Button:
	var rarity := str(offer.get("rarity", "Common"))
	var col := K.rarity_color(rarity, "stat")
	var parts := _button_base(_tpl_btn, rect, K.rarity_bg(col))
	var holder: Control = parts[0]
	var b: Button = parts[1]
	var sel: Control = parts[2]
	var ty := BTN_PAD_V
	if with_rarity:
		var rtxt := K.rarity_text(rarity)
		var ow := ceilf(_measure(rar_td, rtxt, 24.0).x + pad_x * 2.0)
		var rc := _node(_tpl(_tpl_btn, "Background/SelectedOverlay/RarityContainer"), holder, Rect2(BTN_PAD, BTN_PAD_V, ow + 4.0, RARITY_H))
		_tint(rc, col)
		var ol := _node(_tpl(_tpl_btn, "Background/SelectedOverlay/RarityContainer/Outline"), holder, Rect2(BTN_PAD + 2.0, BTN_PAD_V + 2.0, ow, RARITY_H - 4.0))
		_tint(ol, K.rarity_bg(col))
		_node(_tpl(_tpl_btn, "Background/SelectedOverlay/RarityContainer/Outline/Vignette"), holder, Rect2(BTN_PAD + 2.0, BTN_PAD_V + 2.0, ow, RARITY_H - 4.0))
		var rl := _node(_tpl(_tpl_btn, "Background/SelectedOverlay/RarityContainer/Outline/Vignette/T_Rarity"), holder, Rect2(BTN_PAD + 2.0, BTN_PAD_V + 2.0, ow, RARITY_H - 4.0))
		_set_label(rl, rtxt, 24.0)
		ty += RARITY_H + RARITY_GAP
	var dl := _node(_tpl(_tpl_btn, "Background/SelectedOverlay/T_Description"), holder, Rect2(BTN_PAD, ty, rect.size.x - 2.0 * BTN_PAD, rect.size.y - ty - BTN_PAD_V))
	_set_label(dl, txt, 28.0)
	_wire(b, holder, sel)
	b.pressed.connect(func() -> void:
		if _interactable and _enc():
			_enc().call("choose", i))
	return b


func _ignore_button(txt: String, rect: Rect2) -> Button:
	var parts := _button_base(_tpl_ignore, rect, NEGATIVE_BG)
	var holder: Control = parts[0]
	var b: Button = parts[1]
	var dl := _node(_tpl(_tpl_ignore, "Background/SelectedOverlay/T_Description"), holder, Rect2(BTN_PAD, BTN_PAD_V, rect.size.x - 2.0 * BTN_PAD, rect.size.y - 2.0 * BTN_PAD_V))
	_set_label(dl, txt, 28.0)
	_wire(b, holder, parts[2])
	b.pressed.connect(func() -> void:
		if _interactable and _enc():
			_enc().call("skip"))
	return b


func _wire(b: Button, holder: Control, sel: Control) -> void:
	K.wire_button(b, 1.0, true)
	var on := func() -> void:
		sel.visible = true
		holder.scale = Vector2(HOVER_SCALE, HOVER_SCALE)
	var off := func() -> void:
		sel.visible = false
		holder.scale = Vector2.ONE
	b.mouse_entered.connect(b.grab_focus)
	b.focus_entered.connect(on)
	b.focus_exited.connect(off)


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	var ek := event as InputEventKey
	if ek == null or not ek.pressed or ek.echo:
		return
	if Time.get_ticks_msec() / 1000.0 - _opened_at < KEY_DELAY:
		return
	var n_offers := (payload.get("offers", []) as Array).size()
	if ek.keycode >= KEY_1 and ek.keycode <= KEY_5:
		var i := ek.keycode - KEY_1
		if i < n_offers and _enc():
			_enc().call("choose", i)
			get_viewport().set_input_as_handled()
