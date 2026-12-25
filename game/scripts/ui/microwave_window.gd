extends Control
## Microwave-venster (GameUI/EncounterWindows/MicrowaveWindow: MicrowaveUi + MicrowaveItemButton) [B] C/MicrowaveUi.c,
## C/MicrowaveItemButton.c. Opgebouwd uit de UI-dump van het origineel (spel_microwave, MbMeter scenario beeld_microwave) [M]:
##   W_Offers 750 x 755 op (585; 162,5): kop 70 met T_Title "MICROWAVE" (30, hoofdletters), Content (#141614, 585 hoog,
##   VerticalLayoutGroup 60/60/15/40, midden, tussenruimte 20) met Instructions (t_description1 "Choose an Item to clone."
##   28 grijswit, t_description2 "This uses a random Item of the same tier." 22 rood), ItemGrid (#00000080, GridLayoutGroup
##   20 rondom, vakjes 75 met 10 ertussen, bovenaan gecentreerd, zoveel per rij als past) met per item een ItemContainer
##   (Border2_Gray, icoon 65) en T_Price (goud + prijs, InteractableMicrowave.GetPrice); voet 100 met alleen B_Leave [M].
##   Hover/focus: icoon x 1,05 (MicrowaveItemButton.hoverScale) en de selectiehoeken (SelectionArrowNEW, 17,82 rondom) [M].
## Geen deeltjes: MicrowaveUi zet geen Particles_UI aan [B]. Vroeger toonde de namaak hier het kaartenvenster met de
## level-up-stralen en kristallen (offers_window.gd): fout, megakip 17-10 (melding 06).
## Openen: ScaleOnAwake 0,5 s (InOutCirc), geluid MicrowaveEncounter 0,75 (PlaySfxOnEnable) [B]. Klik op een item:
## choose(i) (MicrowaveHandler kookt het); Leave en Escape (MicrowaveUi.Update: UICancel): skip() [B].
## Verschil: het origineel toont alle items van de rang (een vol item geeft bij klikken "Max .."); de namaak-handler
## (microwave.gd) laat volle items weg [A].

signal closed

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const K := preload("res://scripts/ui/ui_kit.gd")
const D := preload("res://scripts/ui/ui_data.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const INV_OVERLAY := preload("res://scripts/ui/inventory_overlay.gd")

const DUMP := "spel_microwave"
const MW := "GameUI/EncounterWindows/MicrowaveWindow"
const CONTENT := MW + "/W_Offers/WindowLayers/Content"
const GRID := CONTENT + "/ItemGrid"
const ITEM := GRID + "/ItemContainer (1)(Clone)"     # een niet-gehoverd vakje (icoon 65 op 5, 5)
const OPEN_TIME := 0.5                   # ScaleOnAwake.scaleTime [B]
const HOVER_SCALE := 1.05                # MicrowaveItemButton.hoverScale (op het icoon) [B]
const ARROW_PAD := 17.82                 # selectiehoeken rond het vakje (mw_open: 777,18 rond 795) [M]
const CONTENT_H := 585.0
const PAD_TOP := 15.0                    # VerticalLayoutGroup van Content [B]
const PAD_BOTTOM := 40.0
const SPACING := 20.0
const GRID_PAD := 20.0                   # GridLayoutGroup van ItemGrid [B]
const CELL := 75.0
const CELL_GAP := 10.0

var kind := ""
var payload: Dictionary = {}
var _dump: Dictionary = {}
var _made: Dictionary = {}
var _tpl_item: Array = []
var _root: Control
var _overlay: Control
var _arrow: Control
var _grid: Control
var _items: Control                      # de vakjes (in ItemGrid)
var _buttons: Array = []
var _enc_override: Object = null
var _scale_t := 1.0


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
	_overlay = INV_OVERLAY.new()
	add_child(_overlay)
	_root = Control.new()
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.size = Vector2(1920, 1080)
	_root.pivot_offset = Vector2(960, 540)
	add_child(_root)
	# het venster uit de dump, zonder de vakjes (die komen per item uit het sjabloon)
	_made = UNITY_UI.build(_dump, "GameUI", _root, func(p: String) -> bool:
		if not (MW.begins_with(p) or p.begins_with(MW)):
			return true
		return p.begins_with(GRID + "/"))
	for k in _made:
		(_made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tpl_item = UNITY_UI.template(_dump, "GameUI", ITEM, 0)
	_grid = _made.get(GRID)
	_items = Control.new()
	_items.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _grid:
		_grid.add_child(_items)
	var leave: Control = _made.get(MW + "/W_Offers/Header/Footer/Buttons/B_Leave")
	if leave:
		var b := K.invisible_button()
		b.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		leave.add_child(b)
		K.wire_button(b, 1.0, true)
		b.mouse_entered.connect(b.grab_focus)
		b.focus_entered.connect(func() -> void: _point_at(leave))
		b.pressed.connect(_leave)
		_set_label(MW + "/W_Offers/Header/Footer/Buttons/B_Leave/T_Text", Data.text("Game_Ui/ENCOUNTER_LEAVE", "Leave"))
	# selectiehoeken (canvas "Canvas")
	_arrow = UNITY_UI.make_node(_dump, "Canvas", "SelectionArrowNEW/Mask/Arrow")
	if _arrow:
		_arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_arrow.visible = false
		_root.add_child(_arrow)


## Tekst van een onderdeel uit de dump zetten, met zijn TMP-stijl (16 = hoofdletters) en grootte.
func _set_label(path: String, txt: String) -> void:
	var lab := UNITY_UI.label_in(_made.get(path))
	if lab == null:
		return
	var td: Dictionary = _text_of(path)
	UNITY_UI.set_text(lab, txt, int(td.get("style", 0)), float(td.get("size", 28.0)))


func _text_of(path: String) -> Dictionary:
	for cv in _dump.get("canvases", []):
		if cv.get("name") != "GameUI":
			continue
		for n in cv.get("nodes", []):
			if n.path == path:
				return n.get("text", {})
	return {}


# ---------------------------------------------------------------- openen

func open(p_kind: String, p_payload: Dictionary) -> void:
	var reopen := visible
	kind = p_kind
	payload = p_payload
	_texts()
	_layout(payload.get("offers", []))
	if _overlay and _overlay.has_method("refresh"):
		_overlay.refresh()
	if reopen:
		return
	_root.scale = Vector2.ZERO
	_scale_t = 0.0
	_scale_overlay(0.0)
	visible = true
	SFX.play_lin("MicrowaveEncounter", 0.75)
	if not _buttons.is_empty():
		(_buttons[0] as Control).call_deferred("grab_focus")


func close() -> void:
	if not visible:
		return
	visible = false
	if _arrow:
		_arrow.visible = false
	closed.emit()


func _texts() -> void:
	var title := str(payload.get("title", ""))
	_set_label(MW + "/W_Offers/Header/Header/T_Title", title if title != "" else Data.text("Game_Interactables/MICROWAVE_NAME", "Microwave"))
	_set_label(CONTENT + "/Instructions/t_description1", Data.text("Game_Interactables/MICROWAVE_INSTRUCTIONS_1", "Choose an Item to clone. "))
	_set_label(CONTENT + "/Instructions/t_description2", Data.text("Game_Interactables/MICROWAVE_INSTRUCTIONS_2", "This uses a random Item of the same tier."))
	_set_label(CONTENT + "/T_Price", "<size=110%%><sprite name=gold></size> %d" % MoneyUtility.microwave_price())


## Content (VerticalLayoutGroup, midden): Instructions, ItemGrid (hoogte = rijen) en T_Price onder elkaar, samen in het
## midden van Content; de vakjes in rijen van zoveel als passen, het blok bovenaan gecentreerd (GridLayoutGroup) [B]/[M].
func _layout(offers: Array) -> void:
	for c in _items.get_children():
		_items.remove_child(c)
		c.queue_free()
	_buttons.clear()
	var instr: Control = _made.get(CONTENT + "/Instructions")
	var price: Control = _made.get(CONTENT + "/T_Price")
	if instr == null or price == null or _grid == null:
		return
	var n := offers.size()
	var cols := maxi(1, int(floorf((_grid.size.x - 2.0 * GRID_PAD + CELL_GAP) / (CELL + CELL_GAP))))
	var rows := ceili(float(n) / float(cols))
	var grid_h := 2.0 * GRID_PAD + rows * CELL + maxi(rows - 1, 0) * CELL_GAP
	var total := instr.size.y + SPACING + grid_h + SPACING + price.size.y
	var y := PAD_TOP + (CONTENT_H - PAD_TOP - PAD_BOTTOM - total) * 0.5
	instr.position.y = y
	_grid.position.y = y + instr.size.y + SPACING
	_grid.size.y = grid_h
	price.position.y = _grid.position.y + grid_h + SPACING
	var block_w := mini(n, cols) * (CELL + CELL_GAP) - CELL_GAP
	var x0 := (_grid.size.x - block_w) * 0.5
	for i in n:
		var holder := Control.new()
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		holder.position = Vector2(x0 + (i % cols) * (CELL + CELL_GAP), GRID_PAD + (i / cols) * (CELL + CELL_GAP))
		holder.size = Vector2(CELL, CELL)
		_items.add_child(holder)
		var made := UNITY_UI.build_template(_tpl_item, holder)
		var icon: Control = made.get("Icon")
		if icon:
			icon.pivot_offset = icon.size * 0.5
			var tr := UNITY_UI.texture_in(icon)
			if tr:
				tr.texture = K.icon((offers[i] as Dictionary).get("icon", ""))
		var b := K.invisible_button()
		b.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		holder.add_child(b)
		K.wire_button(b, 1.0, true)
		b.mouse_entered.connect(b.grab_focus)
		b.focus_entered.connect(func() -> void:
			if icon:
				icon.scale = Vector2(HOVER_SCALE, HOVER_SCALE)
			_point_at(holder))
		b.focus_exited.connect(func() -> void:
			if icon:
				icon.scale = Vector2.ONE)
		var idx := i
		b.pressed.connect(func() -> void:
			if _enc():
				_enc().call("choose", idx))
		_buttons.append(b)


func _point_at(box: Control) -> void:
	if _arrow == null:
		return
	_arrow.visible = true
	_arrow.position = _root.get_global_transform().affine_inverse() * box.get_global_transform().origin - Vector2(ARROW_PAD, ARROW_PAD)
	_arrow.size = box.size + Vector2(ARROW_PAD, ARROW_PAD) * 2.0


func _leave() -> void:
	if _enc():
		_enc().call("skip")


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
## als het venster (zoals shrine_window.gd) [M].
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


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel"):
		_leave()
		get_viewport().set_input_as_handled()
