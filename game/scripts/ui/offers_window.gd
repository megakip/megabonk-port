extends Control
## Keuzescherm met kaarten voor Levelup, Moai en Shady Guy (LevelupScreen, C/LevelupScreen.c) [B].
## Reageert op Events.encounter_opened; roept Run.inventory.encounters.choose(i) / skip() / banish(i) / refresh() aan.
## Opbouw uit de scène EncounterWindows > LevelupScreen > New > W_Offers:
##   kop 70 hoog (titel 30 in hoofdletters, #2a483d, BorderWindow), inhoud (#141614, marges 60/15/60/40, tussenruimte 20) met
##   de kaarten onder elkaar, voet 70 hoog (#1c2220) met Banish (#ff4c4c), Skip (#3cbe5c), Refresh (#3fa2f3) en Leave (#898989).
## Openen: schaal 0 -> 1 in 0,5 s (ScaleOnAwake, InOutCirc); geluid Levelup4 (0,3) of bij de Shady Guy Money (0,3);
## kaarten pas na 0,5 s klikbaar; toets 1-5 kiest een kaart vanaf 0,15 s. Moai/Shady tonen een regel boven de kaarten.
## Een knop met aantal < 1 of te weinig goud krijgt een donker laagje; klikken toont "Can't afford". [B]

signal closed

const K := preload("res://scripts/ui/ui_kit.gd")
const D := preload("res://scripts/ui/ui_data.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const CARD := preload("res://scripts/ui/offer_card.gd")
const INV_OVERLAY := preload("res://scripts/ui/inventory_overlay.gd")
const LEVELUP_FX := preload("res://scripts/ui/levelup_fx.gd")

const WIN_W := 750.0             # W_Offers 750 x 760 op (585, 160) (UI-dump spel_levelup2) [M]
const HEADER_H := 70.0
const FOOTER_H := 105.0
const OPEN_TIME := 0.5            # ScaleOnAwake.scaleTime [B]
const KEY_DELAY := 0.15           # toetsen pas na 0,15 s [B]
const SELECT_SFX_AT := 0.52       # MyButton.OnSelect van de eerste kaart: Select (~0,5) 0,52 s na het openen [M] scenario geluid (log_audio)
const PRICE_COLOR := Color("fbff00")
const COUNT_KEY := {"banish": "banishes", "skip": "skips", "refresh": "refreshes"}

var _overlay: Control
var _fx: Control
var kind := ""
var payload: Dictionary = {}
var _banish_mode := false
var _cards: Array = []
var _title: Label
var _desc: Label
var _cards_box: VBoxContainer
var _tools: Dictionary = {}              # id -> {btn, amount, price_box, price, dis}
var _enc_override: Object = null         # testscène
var _window: Control
var _banish_dim: ColorRect
var _ambience: AudioStreamPlayer
var _opened_at := 0.0
var _select_t := -1.0              # tijd sinds openen tot het Select-geluid (-1 = al gespeeld of niet nodig)
var _popup_lbl: Label
var _open_tween: Tween
var _scale_t := 1.0
var _scale_parts: Array = []        # [Control, pivot] van de InventoryOverlay (_scale_overlay), één keer opgezocht


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()


func _build() -> void:
	# donker laagje over het spel; in banish-modus rood (BanishOverlay #710000d9)
	# geen donker laagje: in het origineel blijft het spel gewoon zichtbaar achter de vensters (spel_levelup2.png) [M]
	var dim := K.rect(Color(0, 0, 0, 0.0))
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	_banish_dim = K.rect(Color("710000d9"))
	_banish_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_banish_dim.visible = false
	add_child(_banish_dim)
	# links Inventory, rechts Stats (EncounterWindows/InventoryOverlay) [M]
	_overlay = INV_OVERLAY.new()
	add_child(_overlay)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var frame: PanelContainer = K.frame(K.C_WINDOW_FRAME, 0)
	frame.set("shadow", true)
	frame.custom_minimum_size = Vector2(WIN_W, 0)
	center.add_child(frame)
	_window = frame

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(col)

	# --- kop
	var header := _band(K.C_HEADER_BG, HEADER_H)
	col.add_child(header)
	_title = K.label("", 30, Color.WHITE, HORIZONTAL_ALIGNMENT_LEFT, 5)
	_title.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_title.offset_left = 28
	header.add_child(_title)

	# --- inhoud
	var content_bg := PanelContainer.new()
	content_bg.add_theme_stylebox_override("panel", K.flat(K.C_WINDOW_BG))
	content_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(content_bg)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 60)
	margin.add_theme_constant_override("margin_right", 60)
	# Content 590 hoog: kaarten vanaf 37,5 onder de kop, 62,5 ruimte onder de laatste; de voet ligt 5 over Content
	# heen (W_Offers 760 = 70 + 590 + 105 - 5) [M] spel_levelup2
	margin.add_theme_constant_override("margin_top", 38)
	margin.add_theme_constant_override("margin_bottom", 57)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content_bg.add_child(margin)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 20)
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(content)
	_desc = K.label("", 25, Color("e0e0e0"), HORIZONTAL_ALIGNMENT_CENTER, 4)
	_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_desc.custom_minimum_size = Vector2(WIN_W - 120, 0)
	content.add_child(_desc)
	_cards_box = VBoxContainer.new()
	_cards_box.add_theme_constant_override("separation", 20)
	_cards_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(_cards_box)

	# --- voet met knoppen: Banish, Skip, Refresh, Leave
	var footer := _band(K.C_FOOTER_BG, FOOTER_H)
	col.add_child(footer)
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 30)
	row.offset_top = 8
	row.offset_bottom = -8
	footer.add_child(row)
	_make_tool(row, "banish", Data.text("Game_Ui/ENCOUNTER_BANISH", "Banish"), K.C_BTN_BANISH)
	_make_tool(row, "skip", Data.text("Game_Ui/ENCOUNTER_SKIP", "Skip"), K.C_BTN_SKIP)
	_make_tool(row, "refresh", Data.text("Game_Ui/ENCOUNTER_REFRESH", "Refresh"), K.C_BTN_REFRESH)
	_make_tool(row, "leave", Data.text("Game_Ui/ENCOUNTER_LEAVE", "Leave"), K.C_BTN_NEUTRAL)

	_popup_lbl = K.label("", 30, Color("bd2222"), HORIZONTAL_ALIGNMENT_CENTER, 6)
	_popup_lbl.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_popup_lbl.offset_left = -300
	_popup_lbl.offset_right = 300
	_popup_lbl.offset_top = -200
	_popup_lbl.offset_bottom = -150
	_popup_lbl.visible = false
	add_child(_popup_lbl)
	# level-up-effect (stralen en kristallen), Particles_UI/Levelup [B]; ui_root.gd hangt het in laag 9, achter de HUD en
	# de vensters, zoals in GameUI
	_fx = LEVELUP_FX.new()
	add_child(_fx)


func _band(color: Color, h: float) -> Control:
	var p := Control.new()
	p.custom_minimum_size = Vector2(0, h)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := Panel.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.add_theme_stylebox_override("panel", K.sbox("MyButtonOverlay", 12, color))
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(bg)
	var br := Panel.new()
	br.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	br.add_theme_stylebox_override("panel", K.sbox("BorderWindow", 14, Color.WHITE, false))
	br.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(br)
	return p


## Gereedschapsknop: T_Text (26) + T_Amount (24) + T_Price ("<goud> prijs", 24, #fbff00) + DisabledOverlay (#000000d9).
## Knop in de voet (B_Banish / B_Skip / B_Refresh, UI-dump spel_levelup2): MyButtonNew 64 hoog, zo breed als de
## tekst (26, hoofdletters) + 48; het aantal (24) staat erboven, de prijs (24, geel) eronder. [M]
func _make_tool(parent: Control, id: String, text: String, color: Color) -> void:
	const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
	var up := text.to_upper()
	var tw := UNITY_UI.font("alagard SDF").get_string_size(up, HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x
	var b := K.button("", color, 26, Vector2(tw + 48.0, 64), Color(color.r * 0.8, color.g * 0.8, color.b * 0.8))
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	parent.add_child(b)
	var t := K.label(up, 26, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 5)
	t.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(t)
	var amount := K.label("0", 24, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 4)
	amount.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	amount.offset_top = -26
	amount.offset_bottom = -2
	amount.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(amount)
	var pbox := HBoxContainer.new()
	pbox.add_theme_constant_override("separation", 4)
	pbox.alignment = BoxContainer.ALIGNMENT_CENTER
	pbox.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	pbox.offset_top = 2
	pbox.offset_bottom = 28
	pbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pbox.add_child(K.tex_rect(K.tex("Gold"), Vector2(24, 24)))
	var price := K.label("", 24, PRICE_COLOR, HORIZONTAL_ALIGNMENT_LEFT, 4)
	pbox.add_child(price)
	b.add_child(pbox)
	var dis := K.rect(Color("000000d9"))
	dis.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dis.visible = false
	b.add_child(dis)
	b.pressed.connect(_on_tool.bind(id))
	_tools[id] = {"btn": b, "amount": amount, "price_box": pbox, "price": price, "dis": dis}


func _enc() -> Object:
	if _enc_override:
		return _enc_override
	return D.encounters()


## Test: eigen wachtrij-object in plaats van Run.inventory.encounters.
func set_encounters(o: Object) -> void:
	_enc_override = o


# ---------------------------------------------------------------- openen en sluiten

func open(p_kind: String, p_payload: Dictionary) -> void:
	var reopen := visible and p_kind == kind
	kind = p_kind
	payload = p_payload
	_banish_mode = false
	_banish_dim.visible = false
	var title: String = str(payload.get("title", ""))
	if title == "":
		match kind:
			"Moai": title = Data.text("Game_Ui/HEADER_MOAI", "Item Offers")
			"ShadyGuy": title = Data.text("Game_Ui/HEADER_SHADY", "Shady Guy Shop")
			_: title = Data.text("Game_Ui/HEADER_LEVELUP", "Upgrade Offers")
	_title.text = title.to_upper()
	_desc.text = _top_line()
	_desc.visible = _desc.text != ""
	_fill_cards()
	_update_tools()
	if _overlay and _overlay.has_method('refresh'):
		_overlay.refresh()
	if reopen:
		return                       # refresh: nieuwe kaarten, geen nieuwe animatie of geluid
	_opened_at = Time.get_ticks_msec() / 1000.0
	_window.scale = Vector2.ZERO
	visible = true
	if _fx:
		if kind == "Levelup" or kind == "" or not ["Moai", "ShadyGuy"].has(kind):
			_fx.play()
		else:
			_fx.stop()
	_open_anim.call_deferred()
	if kind == "ShadyGuy":
		SFX.play_lin("Money", 0.3)
	else:
		SFX.play_lin("Levelup4", 0.3)
		_start_ambience()
	if not _cards.is_empty():
		(_cards[0] as Control).call_deferred("focus_card")
		_select_t = 0.0


## ScaleOnAwake: elk beeld t += dt / 0,5 en schaal = lerp(schaal, 1, InOutCirc(t)) vanaf 0 (dus na ~0,33 s vrijwel 1)
## [B] C/ScaleOnAwake.c [M] beeld_kist (0,296 na 9 beelden).
func _open_anim() -> void:
	_window.pivot_offset = _window.size * 0.5
	if _open_tween:
		_open_tween.kill()
		_open_tween = null
	_scale_t = 0.0
	_scale_overlay(0.0)


func _process(delta: float) -> void:
	if visible and _select_t >= 0.0:
		_select_t += delta
		if _select_t + 1e-5 >= SELECT_SFX_AT:
			_select_t = -1.0
			SFX.play_lin("Select", 0.5 * randf_range(0.85, 1.15), 1.0, 0.03, 0.0)
	if not visible or _scale_t >= 1.0:
		return
	_scale_t += delta / OPEN_TIME
	var t := clampf(_scale_t, 0.0, 1.0)
	var k := (1.0 - sqrt(1.0 - 4.0 * t * t)) * 0.5 if t < 0.5 else (sqrt(maxf(1.0 - pow(-2.0 * t + 2.0, 2.0), 0.0)) + 1.0) * 0.5
	var sc := lerpf(_window.scale.x, 1.0, k)
	_window.scale = Vector2(sc, sc)
	_scale_overlay(sc)


## InventoryOverlay: W_Inventory schaalt om zijn linkerrand, W_Stats (1) om zijn rechterrand, met dezelfde ScaleOnAwake
## als het venster (kist_a014: het linkerpaneel 150 breed op x 5, het rechter tot x 1913) [M].
func _scale_overlay(s: float) -> void:
	if _overlay == null:
		return
	if _scale_parts.is_empty():
		# vaste onderdelen: niet elk beeld van de open-animatie opnieuw door de boom zoeken (find_child)
		_scale_parts = [[_overlay.find_child("W_Inventory", true, false), Vector2(0, 540)], [_overlay.get("_slots"), Vector2(0, 540)],
			[_overlay.find_child("W_Stats (1)", true, false), Vector2(1920, 540)], [_overlay.get("_stats"), Vector2(1920, 540)]]
	for pair in _scale_parts:
		var c := pair[0] as Control
		if c:
			var top_left: Vector2 = c.position + ((c.get_parent() as CanvasItem).get_global_transform().origin if c.get_parent() is CanvasItem else Vector2.ZERO)
			c.pivot_offset = (pair[1] as Vector2) - top_left
			c.scale = Vector2(s, s)


func close() -> void:
	if not visible:
		return
	visible = false
	_banish_mode = false
	_banish_dim.visible = false
	if _fx:
		_fx.stop()
	_stop_ambience()
	closed.emit()


## LevelupAmbience (volume 0,35, lus) speelt zolang het level-up-effect aan staat [B].
func _start_ambience() -> void:
	if _ambience == null:
		_ambience = AudioStreamPlayer.new()
		var st: AudioStream = SFX.stream(SFX.clip_path("LevelupAmbience"))
		if st and "loop" in st:
			st.set("loop", true)
		_ambience.stream = st
		_ambience.volume_db = linear_to_db(0.35) + SFX.SFX_DB
		_ambience.bus = SFX.bus_for("LevelupAmbience")   # Particles_UI/Levelup/Particles: mixergroep GameSFX [B]
		add_child(_ambience)
	if _ambience.stream:
		_ambience.play()
		SFX.log_play(SFX.clip_path("LevelupAmbience"), linear_to_db(0.35), 1.0)


func _stop_ambience() -> void:
	if _ambience and _ambience.playing:
		_ambience.stop()


## De regel boven de kaarten: Moai (Game_Moai/MOAI_{modus}_{0..2}) en Shady Guy (SHADY_GUY_0..13); bij een level-up leeg.
func _top_line() -> String:
	var d: String = str(payload.get("description", ""))
	if d != "":
		return d
	if kind == "Moai":
		var mode := clampi(int(payload.get("mode", 1)), 0, 3)
		return Data.text("Game_Moai/MOAI_%d_%d" % [mode, randi() % 3], "")
	if kind == "ShadyGuy":
		return Data.text("Game_ShadyGuy/SHADY_GUY_%d" % (randi() % 14), "")
	return ""


## De kaarten worden hergebruikt (19-10, O-4): een kaart bouwt zijn sjabloon één keer, setup zet alleen kleuren, icoon
## en teksten; overtollige kaarten staan verborgen (de VBox slaat ze over). Eerst bij elke opening 3 nieuwe kaarten.
var _card_pool: Array = []


func _fill_cards() -> void:
	_cards.clear()
	var offers: Array = payload.get("offers", [])
	var compact := true
	for o in offers:
		if str(o.get("icon", "")) != "":
			compact = false
	for i in offers.size():
		var card: Control = null
		if i < _card_pool.size():
			card = _card_pool[i]
		else:
			card = CARD.new()
			_cards_box.add_child(card)
			card.connect("picked", _on_picked)
			_card_pool.append(card)
		card.visible = true
		card.call("setup", i, offers[i], kind, compact)
		_cards.append(card)
	for i in range(offers.size(), _card_pool.size()):
		(_card_pool[i] as Control).visible = false


## Zichtbaarheid per soort (LevelupScreen.Open): Levelup toont Refresh, Skip en Banish; Moai geen Banish;
## Shady Guy alleen Leave. Andere soorten tonen een knop alleen als de payload hem toestaat.
func _update_tools() -> void:
	var vis := {"banish": false, "skip": false, "refresh": false, "leave": false}
	match kind:
		"Levelup":
			vis["banish"] = true
			vis["skip"] = true
			vis["refresh"] = true
		"Moai":
			vis["skip"] = true
			vis["refresh"] = true
		"ShadyGuy":
			vis["leave"] = true
		_:
			vis["banish"] = bool(payload.get("can_banish", false))
			vis["skip"] = bool(payload.get("can_skip", false))
			vis["refresh"] = bool(payload.get("can_refresh", false))
	var gold := D.gold()
	for id in ["banish", "skip", "refresh"]:
		var t: Dictionary = _tools[id]
		(t["btn"] as Control).visible = vis[id]
		var count := int(payload.get(COUNT_KEY[id], 0))
		var price := int(payload.get(id + "_price", 0))
		(t["amount"] as Label).text = str(count)
		(t["price_box"] as Control).visible = price >= 1 and count > 0
		(t["price"] as Label).text = str(price)
		(t["dis"] as Control).visible = count < 1 or gold < price
		(t["btn"] as Button).modulate = Color(1.0, 0.7, 0.7) if (id == "banish" and _banish_mode) else Color.WHITE
	var lv: Dictionary = _tools["leave"]
	(lv["btn"] as Control).visible = vis["leave"]
	(lv["amount"] as Label).visible = false
	(lv["price_box"] as Control).visible = false
	for c in _cards:
		c.call("set_banish_mode", _banish_mode)


# ---------------------------------------------------------------- invoer

func _popup(text: String) -> void:
	_popup_lbl.text = text
	_popup_lbl.visible = true
	_popup_lbl.modulate.a = 1.0
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_interval(0.7)
	tw.tween_property(_popup_lbl, "modulate:a", 0.0, 0.4)
	tw.tween_callback(func() -> void: _popup_lbl.visible = false)


func _on_picked(index: int) -> void:
	var e := _enc()
	if e == null:
		return
	if _banish_mode:
		# banish: het gekozen aanbod voor de rest van de run uit de pool halen; het scherm sluit (LevelupScreen.Banish, doc 3 §4.4)
		_banish_mode = false
		_banish_dim.visible = false
		e.call("banish", index)
		_update_tools()
	else:
		e.call("choose", index)


func _on_tool(id: String) -> void:
	var e := _enc()
	if e == null:
		return
	var t: Dictionary = _tools.get(id, {})
	if id != "leave" and not t.is_empty() and (t["dis"] as Control).visible:
		# geen aantal over of te weinig goud
		var count := int(payload.get(COUNT_KEY[id], 0))
		if count < 1:
			if id == "banish":
				_popup(Data.text("PopupText/NO_BANISHES", "No banishes left"))
		else:
			_popup(Data.text("PopupText/CANT_AFFORD", "Can't afford"))
			SFX.play_lin("Error2", 0.45, 0.75)
		return
	match id:
		"banish":
			_banish_mode = not _banish_mode
			_banish_dim.visible = _banish_mode
			_update_tools()
		"skip", "leave":
			e.call("skip")
		"refresh":
			e.call("refresh")


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("pause") and _banish_mode:
		# UICancel verlaat de banish-modus (UpgradePicker.Update) [B]
		_banish_mode = false
		_banish_dim.visible = false
		_update_tools()
		get_viewport().set_input_as_handled()
		return
	var ek := event as InputEventKey
	if ek == null or not ek.pressed or ek.echo:
		return
	# 1-5 kiest een kaart, vanaf 0,15 s na het openen [B] UpgradePicker.KeyboardInput
	if Time.get_ticks_msec() / 1000.0 - _opened_at < KEY_DELAY:
		return
	# Controls > Select Upgrades With Number Keys (standaard 1): bij 0 doen de cijfertoetsen niets [B]
	if Settings and int(Settings.get_value("select_upgrades_with_number_keys")) != 1:
		return
	if ek.keycode >= KEY_1 and ek.keycode <= KEY_5:
		var i := ek.keycode - KEY_1
		if i < _cards.size():
			_on_picked(i)
			get_viewport().set_input_as_handled()
