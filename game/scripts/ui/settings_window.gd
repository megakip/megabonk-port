extends Control
## Het instellingenvenster (W_Settings met de klasse Settings, C/_global/Settings.c) [B], uit het hoofdmenu
## (MainMenu.GoToSettings) en uit het pauzemenu (PauseUi.GoToOptions).
## Opbouw uit UI-dumps van het origineel [M] (MbMeter, scenario beeld_instellingen; een dump per tab):
##   hoofdmenu: res://data/ui/instellingen_<tab>.json, canvas UI, Tabs/W_Settings (1100 x 850)
##   pauze:     res://data/ui/pauze_instellingen_<tab>.json, canvas GameUI, PauseUI/W_Settings (1000 x 800)
## Het raam (schaduw, rand, kop "Settings", kruisje, tabknoppen) komt 1:1 uit de dump. De rijen worden zoals in
## Settings.CreateGenericSettings per veld van de klasse gemaakt (Settings.CLASSES, in de volgorde van de C#-klasse),
## met de kop vóór de index uit GetHeaders, en met een sjabloon uit de dump per soort rij (=HEADER=, EnumSetting,
## SliderSetting, LanguageSetting, DropSetting, ControlSettingNew, SelectedController, B_ResetControls,
## B_SyncProgress). De plek volgt de VerticalLayoutGroup van <Tab>_Content: links 40, boven 20, onder 20, afstand 10
## (dump: kop 307 -> eerste rij 357) [M]. Met een schuifbalk is de inhoud 55 smaller (1102 -> 1047) [M]; de breedte
## van een rij is de inhoud min 80. De hoogte van de greep = zichtbaar / inhoud x 680 (306 bij 1510) [M].
## Keuzes: pijl links/rechts (EnumSetting.UpdateValue, niet rondgaand) [B], met de stippen
## "<size=45%><sprite name="CircleFilled|CircleHollow">" (twee spaties ertussen) [B] EnumSetting.ShowValue.
## Schuiven: slepen of pijltjes; de tekst "{0:N0}" of "{0:F2}" [B]; klikken op het getal = typen.
## Vasthouden (pijltjes, D-pad, stick) zoals MyButtonSetting.Update [B]: pas 0,2 s nadat de rij gekozen werd; een nieuwe
## richting stapt meteen, daarna na 0,3 s, en elke wachttijd is 0,6 x de vorige (0,01-0,35 s); de stap groeit per stap
## x 1,015 (ControllerInputDir(dir, multiplier); de stap zelf [A]). Echte tijd. Eigen afwijking (megakip 19-10): aan de
## rand geen klank en geen opslag meer (het origineel speelt de select-klank bij elke stap [B]); tijdens vasthouden
## schrijft Settings hoogstens elke 0,25 s (Settings.hold_saves).
## Tabs met LB/LT en RB/RT (ControllerShoulderTabs, acties ui_tab_prev/ui_tab_next uit pad_ui_actions.gd): stopt aan de
## rand, niet tijdens het vastleggen van een toets [B].
## Toetsen: klik op een vak, druk een toets ("Press any key for {action}", Esc = None) [B] SettingsUi-teksten; de
## plaatjes uit de Rewired-glyphs (data/SpriteGlyphSet/Keyboard, Mouse, DualAnalogGamepad) [B].
## EIGEN TOEVOEGING (megakips wens, mods): een zevende tab "Mods" rechts naast Other (een kopie van B_Other, de zes knoppen
## van het origineel blijven op hun plek), als scripts/core/mods.gd er is (afspraak C7). Rijen: kop MODS, per mod een
## keuze-rij Off/On (pijlen, links/rechts, A wisselt) met de uitleg eronder; zonder mods of met --no-mods "No mods found"
## (scripts/ui/mods_tab.gd). Aan/uit in het hoofdmenu: set_on, save, reapply en het signaal mods_changed (main_menu.gd
## bouwt dan opnieuw); in het pauzemenu verandert de tab niets. Settings.TABS (en de tests op de zes tabs) blijven gelijk.

signal closed
signal mods_changed                      # eigen toevoeging: een mod ging aan of uit (hoofdmenu)

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const META := preload("res://scripts/ui/meta_ui.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const QUALITY := preload("res://scripts/core/quality.gd")   # Switch: de rij "Unlock everything", geen typveld bij A

const MODES := {
	"menu": {"prefix": "instellingen_", "canvas": "UI", "root": "Tabs/W_Settings"},
	"pause": {"prefix": "pauze_instellingen_", "canvas": "GameUI", "root": "PauseUI/W_Settings"},
}
const TAB_FILES := ["game", "video", "controls", "audio", "effects", "other"]
const W := "W_Settings"
const MASK := W + "/WindowLayers/Content/Settings/SettingsMask"
const BUTTONS := W + "/WindowLayers/TabButtons/ButtonGroups/"
const BACK := W + "/Header/Header/B_Back"
const PAD_LEFT := 40.0           # VerticalLayoutGroup <Tab>_Content [M]
const PAD_TOP := 20.0
const PAD_BOTTOM := 20.0
const SPACING := 10.0
const SCROLLBAR_SPACE := 55.0    # 1102 - 1047 [M]
const WHEEL_STEP := 60.0         # [O] ScrollRect.scrollSensitivity is niet gedumpt
const SELECTION_GROW := 15.0     # zoals het hoofdmenu [M]
const DOT_PX_PER_SIZE := 8.0 / 24.0   # <size=45%> met de CircleFilled-sprite: 8 px bij maat 24 (schermafbeelding) [M]
const TAB_SELECTED_A := 1.0      # MyButtonTabs selectedColor (0,157, 0,18, 0,165, 1) / defaultColor alfa 0 [B]
# MyButtonSetting.Update [B]
const HOLD_DELAY := 0.2          # canUseHorizontalTime: zo lang na het kiezen van de rij
const HOLD_FIRST := 0.3          # cooldownTimer na een nieuwe richting
const HOLD_FACTOR := 0.6         # cooldown x 0,6 per stap ...
const HOLD_MIN := 0.01           # ... tussen 0,01
const HOLD_MAX := 0.35           # ... en 0,35 s
const HOLD_MULT := 1.015         # multiplier per stap
const HOLD_AXIS := 0.5           # UIHorizontal > 0,5 of < -0,5
const DEBUG_ROW_TEXT := "Debug"  # eigen rij (C2): het debug-/testmenu van BenchGate
## Eigen rijen (megakip 24-10): Debug-run = zelf spelen vanaf deze stage met een sterke start (BenchGate.start_debug_run)
const DEBUG_RUNS := {"debug_run_1": [0, "Debug-run: stage 1"], "debug_run_2": [1, "Debug-run: stage 2"],
	"debug_run_3": [2, "Debug-run: stage 3"], "debug_run_final": ["final", "Debug-run: eindbaas-arena"]}
const MODS_ENTRY := "res://scripts/core/mods.gd"      # eigen toevoeging: de tab Mods alleen als het mod-systeem er is
const MODS_TAB := "res://scripts/ui/mods_tab.gd"
const MODS_TAB_TEXT := "Mods"
const MODS_BUTTON_W := 106.51    # breedte van de knop "Mods": zoals "Game" (ContentSizeFitter, 4 letters) [A]
const MOD_INFO_H := 46.0         # hoogte van een uitleg-regel onder een mod [A]
const MOD_INFO_COLOR := [0.8, 0.8, 0.8, 1.0]          # uitleg iets grijzer dan de naam [A]

## Rewired-glyph: Godot-toets -> naam in de SpriteGlyphSet "Keyboard" [B] namen uit data/SpriteGlyphSet/Keyboard.json.
const KEY_NAMES := {
	KEY_SPACE: "space", KEY_BACKSPACE: "backspace", KEY_TAB: "tab", KEY_ENTER: "return", KEY_ESCAPE: "escape",
	KEY_PAUSE: "pause", KEY_APOSTROPHE: "quote", KEY_COMMA: "comma", KEY_MINUS: "minus", KEY_PERIOD: "period",
	KEY_SLASH: "slash", KEY_SEMICOLON: "semicolon", KEY_EQUAL: "equals", KEY_BRACKETLEFT: "left_bracket",
	KEY_BACKSLASH: "backslash", KEY_BRACKETRIGHT: "right_bracket", KEY_QUOTELEFT: "back_quote", KEY_DELETE: "delete",
	KEY_UP: "up_arrow", KEY_DOWN: "down_arrow", KEY_RIGHT: "right_arrow", KEY_LEFT: "left_arrow", KEY_INSERT: "insert",
	KEY_HOME: "home", KEY_END: "end", KEY_PAGEUP: "page_up", KEY_PAGEDOWN: "page_down", KEY_NUMLOCK: "num_lock",
	KEY_CAPSLOCK: "caps_lock", KEY_SCROLLLOCK: "scroll_lock", KEY_MENU: "menu", KEY_PRINT: "print_screen",
	KEY_KP_PERIOD: "keypad_period", KEY_KP_DIVIDE: "keypad_slash", KEY_KP_MULTIPLY: "keypad_asterisk",
	KEY_KP_SUBTRACT: "keypad_minus", KEY_KP_ADD: "keypad_plus", KEY_KP_ENTER: "keypad_enter",
}
## [A] Godot-knop -> Rewired gamepad-sjabloon (A = action/bottom_row_1 enz.).
const PAD_NAMES := {
	JOY_BUTTON_A: "action/bottom_row_1", JOY_BUTTON_B: "action/bottom_row_2", JOY_BUTTON_X: "action/top_row_1",
	JOY_BUTTON_Y: "action/top_row_2", JOY_BUTTON_BACK: "center_button_1", JOY_BUTTON_START: "center_button_2",
	JOY_BUTTON_GUIDE: "center_button_3", JOY_BUTTON_LEFT_STICK: "left_stick/button",
	JOY_BUTTON_RIGHT_STICK: "right_stick/button", JOY_BUTTON_LEFT_SHOULDER: "left_shoulder",
	JOY_BUTTON_RIGHT_SHOULDER: "right_shoulder", JOY_BUTTON_DPAD_UP: "dpad/up", JOY_BUTTON_DPAD_DOWN: "dpad/down",
	JOY_BUTTON_DPAD_LEFT: "dpad/left", JOY_BUTTON_DPAD_RIGHT: "dpad/right",
}

var mode := "menu"
var current_tab := 0
var _canvas := "UI"
var _dumps: Array = []           # per tab: de dump met paden vanaf W_Settings
var _ui := {}                    # het raam
var _tpl := {}                   # soort -> sjabloon (Array van onderdelen, paden ten opzichte van de rij)
var _tpl_text := {}              # soort -> {rel: text-dict}
var _tabs: Array = []            # per tab: {button, bg, box, content, scroll, max_scroll, view_h, bar, handle, line}
var _rows: Array = []            # rijen van de open tab: {name, kind, made, root, h}
var _arrow: Control
var _cash: Control
var _listen := {}                # {row, slot} terwijl een toets wordt gekozen
var _listen_box: Control
var _listen_label: Label
var _edit: LineEdit
var _drag := {}                  # {row} terwijl een schuif wordt gesleept
var _glyphs := {}                # glyph-sleutel -> Texture2D
var _built := false
var _listen_frame := -1          # beeld waarin een toets vastgelegd werd (die knop wisselt dan geen tab)
var _has_tab_actions := false    # ui_tab_prev/ui_tab_next bestaan (autoload PadUiActions)
# vasthouden (MyButtonSetting): de rij met de selectie en zijn klok, in echte tijd
var _hold_row: Dictionary = {}
var _hold_dir := 0
var _hold_next := 0.0
var _hold_cool := HOLD_FIRST
var _hold_mult := 1.0
var _hold_can := 0.0


func setup(which: String) -> void:
	mode = which if MODES.has(which) else "menu"


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()
	Settings.setting_changed.connect(_on_setting_changed)
	_has_tab_actions = InputMap.has_action(&"ui_tab_prev") and InputMap.has_action(&"ui_tab_next")
	# _process (tabs en vasthouden) alleen als het venster te zien is
	set_process(false)
	visibility_changed.connect(func() -> void:
		var on := is_visible_in_tree()
		set_process(on)
		if not on:
			_hold_end())


# ---------------------------------------------------------------- opbouw

## De onderdelen onder `root` (bv. "PauseUI/W_Settings") met paden vanaf de laatste naam ("W_Settings/...").
static func _reroot(dump: Dictionary, canvas: String, root: String) -> Dictionary:
	var cut := root.get_base_dir().length() + 1 if "/" in root else 0
	var nodes: Array = []
	for cv in dump.get("canvases", []):
		if cv.get("name") != canvas:
			continue
		for n in cv.get("nodes", []):
			var p: String = n.path
			if p == root or p.begins_with(root + "/"):
				var m: Dictionary = n.duplicate()
				m["path"] = p.substr(cut)
				nodes.append(m)
	return {"screen": dump.get("screen", ""), "canvases": [{"name": "W", "nodes": nodes}]}


static func _node(dump: Dictionary, path: String, nth := 0) -> Dictionary:
	var count := 0
	for cv in dump.get("canvases", []):
		for n in cv.get("nodes", []):
			if n.path == path:
				if count == nth:
					return n
				count += 1
	return {}


func _build() -> void:
	if _built:
		return
	_built = true
	var m: Dictionary = MODES[mode]
	_canvas = m.canvas
	var raw_game := UNITY_UI.load_dump(m.prefix + "game")
	for f in TAB_FILES:
		_dumps.append(_reroot(UNITY_UI.load_dump(m.prefix + f), m.canvas, m.root))
	var game: Dictionary = _dumps[0]
	# het raam; de inhoud van de tabs komt hieronder apart
	_ui = UNITY_UI.build(game, "W", self, func(path: String) -> bool: return path.begins_with(MASK + "/"))
	for k in _ui:
		if not (_ui[k] as Control).get_meta("unity_button", false):
			(_ui[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	# zilver rechtsboven en het versienummer (alleen in het menu; zelfde canvas) [M]
	if mode == "menu":
		var extra := UNITY_UI.build(raw_game, m.canvas, self, func(path: String) -> bool:
			return not (path == "Cash" or path == "Cash/Text (TMP)" or path.begins_with("Cash/Text (TMP)/") or path == "Version (1)"))
		_cash = extra.get("Cash/Text (TMP)")
		for k in extra:
			(extra[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	_make_templates()
	_make_tabs()
	# selectiepijl (SelectionArrowNEW, canvas "Canvas") om wat de focus heeft
	_arrow = UNITY_UI.make_node(raw_game, "Canvas", "SelectionArrowNEW/Mask/Arrow")
	if _arrow:
		_arrow.visible = false
		_arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_arrow)
	var back: Control = _ui.get(BACK)
	if back:
		_hook(back, close)
	_make_listener()


## Een sjabloon per soort rij, uit de tab waar die rij voorkomt (eerste exemplaar; voor de schuif de FPS-rij met
## DisabledOverlay, voor controller-toetsen de eerste rij met DisabledOverlay).
func _make_templates() -> void:
	var c := func(tab: int) -> String:
		var t: String = Settings.TABS[tab].content
		return MASK + "/%s/%s_Content/" % [t, t]
	var spec := {
		"header": [0, "=HEADER=(Clone)", 0], "enum": [0, "EnumSetting(Clone)", 0],
		"slider": [1, "SliderSetting(Clone)", 0], "language": [0, "LanguageSetting(Clone)", 0],
		"resolution": [1, "DropSetting(Clone)", 0], "control": [2, "ControlSettingNew(Clone)", 0],
		"control_pad": [2, "ControlSettingNew(Clone)", 10], "controller": [2, "SelectedController(Clone)", 0],
		"reset_controls": [2, "B_ResetControls", 0], "sync": [5, "B_SyncProgress", 0],
		"unlock": [5, "B_SyncProgress", 0],         # eigen rij (Switch): zelfde knop als "recover lost progress"
		"debug": [5, "B_SyncProgress", 0],          # eigen rij (C2): het debug-/testmenu (BenchGate.open_menu)
		"debug_run": [5, "B_SyncProgress", 0],      # eigen rijen: Debug-run stage 1/2/3/arena
	}
	for kind in spec:
		var s: Array = spec[kind]
		var nodes := UNITY_UI.template(_dumps[s[0]], "W", c.call(s[0]) + s[1], s[2])
		if nodes.is_empty():
			push_warning("settings_window: geen sjabloon %s" % kind)
		_tpl[kind] = nodes
		var texts := {}
		for n in nodes:
			if n.has("text"):
				texts[n.path] = n.text
		_tpl_text[kind] = texts


func _make_tabs() -> void:
	var mask: Control = _ui.get(MASK, self)
	var mask_pos := _pos(_dumps[0], MASK)
	var game_tab: String = MASK + "/" + str(Settings.TABS[0].content)
	var sb_nodes := UNITY_UI.template(_dumps[0], "W", game_tab + "/Scrollbar", 0)
	var sb_off := _pos(_dumps[0], game_tab + "/Scrollbar") - _pos(_dumps[0], game_tab)
	for i in Settings.TABS.size():
		var t: Dictionary = Settings.TABS[i]
		var d: Dictionary = _dumps[i]
		var tab_path: String = MASK + "/" + str(t.content)
		var tn := _node(d, tab_path)
		var box := Control.new()
		box.name = str(t.content)
		box.clip_contents = true                         # RectMask2D [B]
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.position = Vector2(float(tn.get("x", mask_pos.x)), float(tn.get("y", mask_pos.y))) - mask_pos
		box.size = Vector2(float(tn.get("w", 1102)), float(tn.get("h", 680)))
		box.visible = false
		mask.add_child(box)
		var content := Control.new()
		content.name = str(t.content) + "_Content"
		content.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(content)
		var bar := Control.new()
		bar.name = "Scrollbar"
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.position = sb_off
		box.add_child(bar)
		var sb := UNITY_UI.build_template(sb_nodes, bar)
		var handle: Control = sb.get("Sliding Area/Handle")
		var area: Control = sb.get("Sliding Area")
		if handle:
			handle.mouse_filter = Control.MOUSE_FILTER_STOP
			handle.gui_input.connect(_on_handle_input.bind(i))
		var btn: Control = _ui.get(BUTTONS + str(t.button))
		var bg: CanvasItem = null
		if btn:
			for ch in btn.get_children():
				if ch is ColorRect:
					bg = ch
			var tab_index := i
			_hook(btn, func() -> void: select_tab(tab_index, true))
		_tabs.append({"button": btn, "bg": bg, "box": box, "content": content, "scroll": 0.0, "max_scroll": 0.0,
			"view_h": box.size.y, "bar": bar, "handle": handle, "area": area, "content_h": 0.0})
	if ResourceLoader.exists(MODS_ENTRY):
		_add_mods_tab(mask, sb_nodes, sb_off)


## Eigen toevoeging (mods): de tab Mods. Knop = kopie van B_Other met de tekst "Mods", rechts ernaast; het vlak en de
## schuifbalk zoals de tab Other.
func _add_mods_tab(mask: Control, sb_nodes: Array, sb_off: Vector2) -> void:
	var other: Control = _ui.get(BUTTONS + "B_Other")
	var last: Dictionary = _tabs.back() if not _tabs.is_empty() else {}
	if other == null or last.is_empty() or not (other.get_parent() is Control):
		return
	var tpl: Array = []
	for n in UNITY_UI.template(_dumps[5], "W", BUTTONS + "B_Other", 0):
		var m: Dictionary = (n as Dictionary).duplicate(true)
		m["w"] = MODS_BUTTON_W
		if m.has("image"):
			(m["image"] as Dictionary)["color"] = [0.157, 0.18, 0.165, 0]   # niet gekozen (defaultColor alfa 0) [B]
		if m.has("text"):
			(m["text"] as Dictionary)["t"] = MODS_TAB_TEXT
		tpl.append(m)
	var made := UNITY_UI.build_template(tpl, other.get_parent() as Control)
	var btn: Control = made.get("")
	if btn == null:
		return
	btn.name = "B_Mods"
	btn.position = other.position + Vector2(other.size.x, 0.0)
	for k in made:
		if k != "":
			(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg: CanvasItem = null
	for ch in btn.get_children():
		if ch is ColorRect:
			bg = ch
	var idx := _tabs.size()
	_hook(btn, func() -> void: select_tab(idx, true))
	var src: Control = last.box
	var box := Control.new()
	box.name = "Mods"
	box.clip_contents = true
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.position = src.position
	box.size = src.size
	box.visible = false
	mask.add_child(box)
	var content := Control.new()
	content.name = "Mods_Content"
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(content)
	var bar := Control.new()
	bar.name = "Scrollbar"
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.position = sb_off
	box.add_child(bar)
	var sb := UNITY_UI.build_template(sb_nodes, bar)
	var handle: Control = sb.get("Sliding Area/Handle")
	if handle:
		handle.mouse_filter = Control.MOUSE_FILTER_STOP
		handle.gui_input.connect(_on_handle_input.bind(idx))
	_tabs.append({"button": btn, "bg": bg, "box": box, "content": content, "scroll": 0.0, "max_scroll": 0.0,
		"view_h": box.size.y, "bar": bar, "handle": handle, "area": sb.get("Sliding Area"), "content_h": 0.0, "mods": true})


## De rijen van de tab Mods: [soort, naam]; een mod-rij draagt de mod mee (_mod_entries: "mod:<id>" -> mod).
var _mod_entries: Dictionary = {}


func _mods_items() -> Array:
	var mt: GDScript = load(MODS_TAB) if ResourceLoader.exists(MODS_TAB) else null
	var c: Dictionary = mt.get_script_constant_map() if mt else {}
	var items: Array = [["header", str(c.get("HEADER", "MODS"))]]
	_mod_entries.clear()
	var list: Array = mt.call("entries") if mt else []
	if list.is_empty():
		items.append(["mod_info", str(c.get("NONE_TEXT", "No mods found"))])
		return items
	if mode != "menu":
		items.append(["mod_info", str(c.get("PAUSE_TEXT", ""))])
	for e: Dictionary in list:
		var key := "mod:" + str(e.get("id", ""))
		_mod_entries[key] = e
		items.append(["mod", key])
		var info := str(mt.call("info_text", e))
		if info != "":
			items.append(["mod_info", info])
	return items


static func _pos(dump: Dictionary, path: String) -> Vector2:
	var n := _node(dump, path)
	return Vector2(float(n.get("x", 0.0)), float(n.get("y", 0.0)))


## Een sjabloon breder of smaller maken: de rechterkant (vanaf de breedte van Content/Left) schuift mee, wat over de
## grens loopt of tot vlak ervoor reikt (Left, de naam) rekt mee.
static func _adapt(tpl: Array, width: float) -> Array:
	if tpl.is_empty():
		return tpl
	var w0 := float(tpl[0].w)
	var dw := width - w0
	var split := w0 - 450.0
	for n in tpl:
		if n.path == "Content/Left":
			split = float(n.w)
	var out: Array = []
	for n in tpl:
		var m: Dictionary = n.duplicate()
		var x := float(n.x)
		var r := x + float(n.w)
		if absf(dw) > 0.01:
			if x >= split - 0.5:
				m["x"] = x + dw
			elif r > split + 0.5 or r >= split - 25.0:
				m["w"] = float(n.w) + dw
		out.append(m)
	return out


# ---------------------------------------------------------------- openen, sluiten, tabs

func open(tab := 0) -> void:
	visible = true
	_cancel_listen()
	if _cash:
		META.set_cash(_cash)
	select_tab(tab, false)
	var b: Control = _tabs[current_tab].button
	if b:
		b.grab_focus.call_deferred()


## BackEscape / kruisje: dicht; Settings.OnDisable bewaart (al gedaan bij elke wijziging) [B].
func close() -> void:
	if not visible:
		return
	_cancel_listen()
	_end_edit(false)
	SFX.ui_click()
	visible = false
	if _arrow:
		_arrow.visible = false
	closed.emit()


## ButtonNavigationSelectionOnly.ButtonPressed: oude tab Deselect (inhoud uit, kleur defaultColor), nieuwe Select
## (inhoud aan, kleur selectedColor) [B].
func select_tab(i: int, sound := false) -> void:
	i = clampi(i, 0, _tabs.size() - 1)
	if sound:
		SFX.ui_click()
	current_tab = i
	for k in _tabs.size():
		var t: Dictionary = _tabs[k]
		(t.box as Control).visible = k == i
		if t.bg:
			(t.bg as CanvasItem).modulate.a = 1.0
			var cr := t.bg as ColorRect
			if cr:
				cr.color.a = TAB_SELECTED_A if k == i else 0.0
	_layout_tab(i)
	# de selectie blijft op de tabknop (ButtonNavigationSelectionOnly); stond hij op een rij die nu weg is: terug
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	var b: Control = _tabs[i].button
	if b and (f == null or not is_instance_valid(f) or not f.is_visible_in_tree() or f.is_queued_for_deletion() or not is_ancestor_of(f)):
		if visible:
			b.grab_focus()
		_place_arrow(b)


## Settings.CreateGenericSettings voor één tab: kop vóór index (GetHeaders), dan elk zichtbaar veld.
func _layout_tab(i: int) -> void:
	var t: Dictionary = _tabs[i]
	var content: Control = t.content
	for ch in content.get_children():
		content.remove_child(ch)
		ch.queue_free()
	_rows.clear()
	var cls: String = Settings.TABS[i]["class"] if i < Settings.TABS.size() else ""
	var items: Array = _mods_items() if bool(t.get("mods", false)) else []         # [kind, name]
	var headers: Dictionary = Settings.HEADERS.get(cls, {})
	var idx := 0
	for key in Settings.CLASSES.get(cls, {}):
		if headers.has(idx):
			var h: String = headers[idx]
			if h != "ADVANCED" or int(Settings.get_value("show_advanced_settings")) == 1:
				items.append(["header", h])
		if Settings.is_visible_setting(key):
			var kind := Settings.kind_of(key)
			if kind == "control" and Settings.PAD_ACTIONS.has(key):
				kind = "control_pad"
			items.append([kind, key])
		idx += 1
	if cls == "cfControlSettings":
		items.append(["reset_controls", "reset_controls"])      # b_resetControls achteraan [B] Settings.UpdateSettings
	elif cls == "cfOtherSettings":
		if QUALITY.low_end():
			# Switch: geen Steam om prestaties van terug te halen, dus geen rij "Use Steam Achievements to recover lost
			# progress" (die doet daar niets; megakip 19-10); wel één knop die alles open zet (Progress.unlock_all)
			items.append(["unlock", "unlock_all"])
		else:
			items.append(["sync", "sync"])
		if debug_row_allowed():
			items.append(["debug", "debug_menu"])
			if not Run.in_run:                     # alleen vanuit het hoofdmenu (een nieuwe run, geen run in een run)
				for k in DEBUG_RUNS:
					items.append(["debug_run", k])
	# hoogte eerst, dan de breedte (met of zonder schuifbalk)
	var total := PAD_TOP + PAD_BOTTOM
	for it in items:
		total += _tpl_height(it[0]) + SPACING
	total -= SPACING if not items.is_empty() else 0.0
	var view: Control = t.box
	var scrolls := total > view.size.y + 0.5
	var content_w := view.size.x - (SCROLLBAR_SPACE if scrolls else 0.0)
	content.size = Vector2(content_w, maxf(total, view.size.y))
	t["content_h"] = total
	t["max_scroll"] = maxf(total - view.size.y, 0.0)
	t["scroll"] = clampf(float(t.scroll), 0.0, float(t.max_scroll))
	(t.bar as Control).visible = scrolls
	var y := PAD_TOP
	var row_w := content_w - 2.0 * PAD_LEFT
	for it in items:
		var row := _make_row(it[0], it[1], row_w, content)
		(row.holder as Control).position = Vector2(PAD_LEFT, y)
		y += float(row.h) + SPACING
		_rows.append(row)
	_link_focus(i)
	_apply_scroll(i)
	for row in _rows:
		_show_row(row)


func _tpl_height(kind: String) -> float:
	if kind == "mod_info":
		return MOD_INFO_H
	var tpl: Array = _tpl.get("enum" if kind == "mod" else kind, [])
	return float(tpl[0].h) if not tpl.is_empty() else 50.0


func _make_row(kind: String, setting_name: String, width: float, parent: Control) -> Dictionary:
	var holder := Control.new()
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.name = setting_name.validate_node_name() if kind == "mod_info" else setting_name
	parent.add_child(holder)
	if kind == "mod_info":
		return _make_info_row(setting_name, width, holder)
	var made := UNITY_UI.build_template(_adapt(_tpl.get("enum" if kind == "mod" else kind, []), width), holder)
	var root: Control = made.get("", holder)
	var row := {"name": setting_name, "kind": kind, "made": made, "root": root, "holder": holder,
		"h": _tpl_height(kind), "glyphs": []}
	if kind == "mod":
		row["mod"] = _mod_entries.get(setting_name, {})
	for rel in made:
		var c: Control = made[rel]
		if rel != "" and not c.get_meta("unity_button", false):
			c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if kind == "header":
		root.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return row
	# de rij is een knop: muis erop = selectie (BetterSetting.OnMouseEnter), pijltjes = ControllerInputDir
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	root.focus_mode = Control.FOCUS_ALL
	root.mouse_entered.connect(func() -> void:
		if _listen.is_empty() and _edit == null:
			root.grab_focus())
	root.focus_entered.connect(_on_row_focus.bind(row))
	root.gui_input.connect(_on_row_input.bind(row))
	match kind:
		"enum", "mod":
			var l: Control = made.get("Content/Right/InteractSetting/B_Left")
			var r: Control = made.get("Content/Right/InteractSetting/B_Right")
			for pair in [[l, -1, 90.0], [r, 1, 270.0]]:
				var b: Control = pair[0]
				if b == null:
					continue
				b.mouse_filter = Control.MOUSE_FILTER_STOP
				var dir: int = pair[1]
				b.gui_input.connect(func(ev: InputEvent) -> void:
					if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
						root.grab_focus()
						_step(row, dir)
						b.accept_event())
				# psd_arrow gedraaid (rot 90 links, 270 rechts in de dump); unity_ui draait niet [M]
				var icon: Control = made.get(_rel_of(made, b) + "/Icon")
				if icon:
					icon.pivot_offset = icon.size * 0.5
					icon.rotation_degrees = -float(pair[2])
		"slider":
			var s: Control = made.get("Content/Right/InteractSetting/Center/Slider")
			if s:
				s.mouse_filter = Control.MOUSE_FILTER_STOP
				s.gui_input.connect(_on_slider_input.bind(row, s))
			var f: Control = made.get("Content/Right/InteractSetting/InputField")
			if f:
				f.mouse_filter = Control.MOUSE_FILTER_STOP
				f.gui_input.connect(func(ev: InputEvent) -> void:
					if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
						root.grab_focus()
						_begin_edit(row)
						f.accept_event())
			var ov: Control = made.get("Content/Right/DisabledOverlay")
			if ov:
				ov.mouse_filter = Control.MOUSE_FILTER_STOP     # niets aanpassen zolang uitgeschakeld
		"control", "control_pad":
			for slot in 2:
				var cont: Control = made.get("Content/Right/InteractSetting/GlyphContainer1" + ("" if slot == 0 else " (1)"))
				if cont == null:
					continue
				var g: Control = made.get(_rel_of(made, cont) + "/Glyph")
				if g:
					g.visible = false
				var tex := TextureRect.new()
				tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
				tex.size = Vector2(60, 60)                     # Glyph 60 x 60, midden in het vak [M]
				tex.position = (cont.size - tex.size) * 0.5
				cont.add_child(tex)
				var lab := Label.new()
				lab.mouse_filter = Control.MOUSE_FILTER_IGNORE
				var td: Dictionary = (_tpl_text.get(kind, {}) as Dictionary).get("Content/Left/Text (TMP)", {}).duplicate()
				td["align"] = 514
				UNITY_UI.apply_text_style(lab, td, float(td.get("size", 24)))
				lab.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
				cont.add_child(lab)
				(row.glyphs as Array).append({"tex": tex, "label": lab})
				cont.mouse_filter = Control.MOUSE_FILTER_STOP
				var sl := slot
				cont.gui_input.connect(func(ev: InputEvent) -> void:
					if ev is InputEventMouseButton and not ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT and _listen.is_empty():
						root.grab_focus()
						_begin_listen(row, sl)
						cont.accept_event())
			var ov2: Control = made.get("DisabledOverlay")
			if ov2:
				ov2.mouse_filter = Control.MOUSE_FILTER_STOP
	return row


## Eigen toevoeging (mods): een regel tekst (uitleg onder een mod, "No mods found"), niet te kiezen. Tekststijl van de
## naam van een keuze-rij, kleiner en grijzer [A].
func _make_info_row(txt: String, width: float, holder: Control) -> Dictionary:
	var td: Dictionary = ((_tpl_text.get("enum", {}) as Dictionary).get("Content/Left/Text (TMP)", {}) as Dictionary).duplicate()
	td["t"] = txt
	td["size"] = 22.0
	td["auto"] = false
	td["align"] = 513
	td["wrap"] = 1
	td["color"] = MOD_INFO_COLOR
	var made := UNITY_UI.build_template([{"path": "", "x": 20, "y": 0, "w": width - 40.0, "h": MOD_INFO_H, "text": td}], holder)
	var root: Control = made.get("", holder)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var lab := UNITY_UI.label_in(root)
	if lab is Label:
		(lab as Label).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		(lab as Label).text = txt
	return {"name": txt, "kind": "mod_info", "made": made, "root": root, "holder": holder, "h": MOD_INFO_H, "glyphs": []}


static func _rel_of(made: Dictionary, c: Control) -> String:
	for k in made:
		if made[k] == c:
			return k
	return ""


## Boven/onder tussen tabknoppen en rijen; links/rechts op een rij verandert de waarde.
func _link_focus(i: int) -> void:
	var focusable: Array[Control] = []
	for row in _rows:
		if (row.root as Control).focus_mode != Control.FOCUS_NONE:
			focusable.append(row.root)
	var tab_btn: Control = _tabs[i].button
	for k in focusable.size():
		var c := focusable[k]
		c.focus_neighbor_top = c.get_path_to(focusable[k - 1]) if k > 0 else (c.get_path_to(tab_btn) if tab_btn else NodePath())
		c.focus_neighbor_bottom = c.get_path_to(focusable[k + 1]) if k + 1 < focusable.size() else c.get_path_to(c)
		c.focus_neighbor_left = c.get_path_to(c)
		c.focus_neighbor_right = c.get_path_to(c)
	for t in _tabs:
		var b: Control = t.button
		if b and not focusable.is_empty():
			b.focus_neighbor_bottom = b.get_path_to(focusable[0])


# ---------------------------------------------------------------- waarden tonen

func _on_setting_changed(n: String, _v: Variant, _o: Variant) -> void:
	if not visible:
		return
	if n == "show_advanced_settings":
		# rijen erbij of eraf (BetterSetting.CheckVisibility); de selectie blijft op deze rij
		_layout_tab(current_tab)
		var r := row_of(n)
		if not r.is_empty():
			(r.root as Control).grab_focus.call_deferred()
		return
	for row in _rows:
		_show_row(row)


func _show_row(row: Dictionary) -> void:
	var made: Dictionary = row.made
	var kind: String = row.kind
	var n: String = row.name
	match kind:
		"header":
			_put(row, "Content/Text (TMP)", Data.text("SettingsHeaders/" + n, n.capitalize()))
			return
		"reset_controls":
			_put(row, "Content/Left/Text (TMP)", Data.text("SettingsUi/RESET_CONTROLS", "Reset Controls"))
			return
		"sync":
			_put(row, "Content/Left/Text (TMP)", Data.text("SettingsUi/SYNC_ACH", "Use Steam Achievements to recover lost progress"))
			return
		"unlock":
			_put(row, "Content/Left/Text (TMP)", "Unlock everything (characters, items, maps, shop): %s" % Settings.option_text(Settings.BOOL_OPTIONS[clampi(int(Settings.get_value("unlock_all")), 0, 1)]))
			return
		"debug":
			_put(row, "Content/Left/Text (TMP)", DEBUG_ROW_TEXT)
			return
		"debug_run":
			_put(row, "Content/Left/Text (TMP)", str(DEBUG_RUNS.get(n, [0, n])[1]))
			return
		"mod":
			_show_mod_row(row)
			return
		"mod_info":
			return
	var label := Settings.label_of(n)
	if n == "quick_reset" or n == "super_quick_resets":
		label += Settings.quick_reset_hint()           # Switch: welke knop je vasthoudt
	_put(row, "Content/Left/Text (TMP)", label)
	match kind:
		"enum":
			var opts: Array = Settings.options(n)
			var v := clampi(int(Settings.get_value(n)), 0, maxi(opts.size() - 1, 0))
			if n == "target_monitor":
				v = clampi(int(Settings.get_value(n)), 0, opts.size() - 1)
			var shown := Settings.option_text(str(opts[v])) if not opts.is_empty() else ""
			if n == "target_monitor":
				shown = str(opts[v])
			var dots: Array = []
			for k in opts.size():
				dots.append("<sprite name=\"CircleFilled\">" if k == v else "<sprite name=\"CircleHollow\">")
			_put(row, "Content/Right/InteractSetting/Center/StatusText", shown + "\n<size=45%>" + "  ".join(dots))
		"slider":
			var r := Settings.slider_range(n)
			var v := float(Settings.get_value(n))
			var t := clampf((v - float(r[0])) / maxf(float(r[1]) - float(r[0]), 0.0001), 0.0, 1.0)
			var area: Control = made.get("Content/Right/InteractSetting/Center/Slider/Fill Area")
			var fill: Control = made.get("Content/Right/InteractSetting/Center/Slider/Fill Area/Fill")
			if area and fill:
				# Unity-Slider: Fill loopt tot de waarde, 5 voorbij beide kanten van Fill Area (dump: 113,3 bij 2/6) [M]
				fill.position.x = -5.0
				fill.size.x = t * area.size.x + 10.0
			var hs: Control = made.get("Content/Right/InteractSetting/Center/Slider/Handle Slide Area")
			var h: Control = made.get("Content/Right/InteractSetting/Center/Slider/Handle Slide Area/Handle")
			if hs and h:
				h.position.x = t * hs.size.x - h.size.x * 0.5
			_put(row, "Content/Right/InteractSetting/InputField/Text Area/Text", Settings.slider_text(n, v))
			var ov: Control = made.get("Content/Right/DisabledOverlay")
			if ov:
				var dt := Settings.disabled_text(n)
				ov.visible = dt != ""
				if dt != "":
					_put(row, "Content/Right/DisabledOverlay/Text (TMP)", dt)
		"language":
			_put(row, "Content/Right/InteractSetting/Center/T_Text", str(Settings.options("language")[0]))
		"resolution":
			var names: Array = Settings.resolution_names()
			_put(row, "Content/Right/InteractSetting/Center/T_Text", str(names[Settings.resolution_index()]) if not names.is_empty() else "")
		"controller":
			_put(row, "Content/Right/Text (TMP)", str(Settings.controller_names()[0]))
		"control", "control_pad":
			var evs := Settings.binding_events(n)
			var glyphs: Array = row.glyphs
			# zonder controller heeft Rewired geen controller-kaart: de vakken blijven leeg, de rij grijs [M] dump
			var no_pad := kind == "control_pad" and Input.get_connected_joypads().is_empty()
			for k in glyphs.size():
				var e: InputEvent = evs[k] if k < evs.size() and not no_pad else null
				var tex := _glyph_for(e)
				(glyphs[k].tex as TextureRect).texture = tex
				(glyphs[k].label as Label).text = "" if tex != null or e == null else e.as_text()
			var ov: Control = made.get("DisabledOverlay")
			if ov:
				ov.visible = kind == "control_pad" and Input.get_connected_joypads().is_empty()


## Eigen toevoeging (mods): naam links, Off/On rechts met de stippen, zoals een EnumSetting.
func _show_mod_row(row: Dictionary) -> void:
	var e: Dictionary = row.get("mod", {})
	_put(row, "Content/Left/Text (TMP)", str(e.get("name", row.name)))
	var v := 1 if bool(e.get("on", false)) else 0
	var opts: Array = Settings.BOOL_OPTIONS
	var dots: Array = []
	for k in opts.size():
		dots.append("<sprite name=\"CircleFilled\">" if k == v else "<sprite name=\"CircleHollow\">")
	_put(row, "Content/Right/InteractSetting/Center/StatusText", Settings.option_text(str(opts[clampi(v, 0, opts.size() - 1)]))
		+ "\n<size=45%>" + "  ".join(dots))


## Eigen toevoeging (mods): links = uit, rechts = aan (niet rondgaand, zoals een EnumSetting); alleen in het hoofdmenu.
func _mod_step(row: Dictionary, dir: int) -> void:
	var e: Dictionary = row.get("mod", {})
	var want := dir > 0
	if mode != "menu" or e.is_empty() or bool(e.get("on", false)) == want or not ResourceLoader.exists(MODS_TAB):
		return
	if not bool((load(MODS_TAB) as GDScript).call("set_on", e, want)):
		return
	SFX.ui_select()
	_show_row(row)
	mods_changed.emit()


## Tekst zetten met de TMP-instellingen uit het sjabloon; de stippen op hun gemeten maat (unity_ui tekent een sprite op
## de volle maat, ook binnen <size=45%>).
func _put(row: Dictionary, rel: String, txt: String) -> void:
	var c: Control = (row.made as Dictionary).get(rel)
	if c == null:
		return
	var td: Dictionary = (_tpl_text.get(row.kind, {}) as Dictionary).get(rel, {})
	var size := float(td.get("size", 24))
	var lab := UNITY_UI.label_in(c)
	if lab == null or (txt.contains("<") and not (lab is RichTextLabel)):
		# het sjabloon had geen tags: een RichTextLabel maken met dezelfde stijl
		for ch in c.get_children():
			if ch is Label or ch is RichTextLabel:
				ch.queue_free()
		var t2 := td.duplicate()
		t2["t"] = txt if txt.contains("<") else txt
		var made := UNITY_UI.build_template([{"path": "", "x": 0, "y": 0, "w": c.size.x, "h": c.size.y, "text": t2}], c)
		lab = UNITY_UI.label_in(made.get(""))
		if lab == null:
			return
	if bool(td.get("auto", false)):
		size = UNITY_UI.fit_size(td, txt, c.size)
		UNITY_UI.apply_text_style(lab, td, size)
	UNITY_UI.set_text(lab, txt, int(td.get("style", 0)), size)
	# TMP breekt af op de breedte van het vak (wordWrapping 1, overflow 0), ook als het vak maar één regel hoog is;
	# unity_ui zet afbreken uit bij een lage box. Past de tekst niet op één regel: wel afbreken (bv. "Use Horizontal
	# movement keys to navigate Chest opening buttons", 477 breed) [B] dump wrap 1.
	# (niet bij koppen: die tekst krijgt in het origineel de breedte van de tekst, 61,5 bij "Game" [M])
	if lab is Label and int(td.get("wrap", 0)) == 1 and row.kind != "header":
		var l := lab as Label
		var f := l.get_theme_font("font")
		var w := f.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x if f else 0.0
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if w > c.size.x + 0.5 else TextServer.AUTOWRAP_OFF
		l.grow_vertical = Control.GROW_DIRECTION_BOTH       # twee regels rond het midden, zoals TMP
	if lab is RichTextLabel and txt.contains("<sprite"):
		var px := int(roundf(size))
		var small := int(roundf(size * DOT_PX_PER_SIZE))
		var rl := lab as RichTextLabel
		rl.text = rl.text.replace("[img width=%d height=%d" % [px, px], "[img width=%d height=%d" % [small, small])


func _glyph_for(e: InputEvent) -> Texture2D:
	if e == null:
		return null
	var key := ""
	var sheet := ""
	if e is InputEventKey:
		var k := e as InputEventKey
		var code: int = k.physical_keycode if k.physical_keycode != 0 else k.keycode
		sheet = "Keyboard"
		key = _key_name(code, k.location)
	elif e is InputEventMouseButton:
		sheet = "Mouse"
		key = {MOUSE_BUTTON_LEFT: "left_button", MOUSE_BUTTON_RIGHT: "right_button", MOUSE_BUTTON_MIDDLE: "middle_button",
			MOUSE_BUTTON_XBUTTON1: "button_4", MOUSE_BUTTON_XBUTTON2: "button_5"}.get((e as InputEventMouseButton).button_index, "")
	elif e is InputEventJoypadButton:
		sheet = "DualAnalogGamepad"
		key = PAD_NAMES.get((e as InputEventJoypadButton).button_index, "")
	elif e is InputEventJoypadMotion:
		# trigger als knop (Aim = LT, MapOverlay = RT) [B] Rewired-glyphs left_trigger/right_trigger
		sheet = "DualAnalogGamepad"
		key = {JOY_AXIS_TRIGGER_LEFT: "left_trigger", JOY_AXIS_TRIGGER_RIGHT: "right_trigger"}.get((e as InputEventJoypadMotion).axis, "")
	if key == "":
		return null
	var id := sheet + ":" + key
	if _glyphs.has(id):
		return _glyphs[id]
	var tex: Texture2D = null
	var d: Variant = Data.json_copy("res://data/SpriteGlyphSet/%s.json" % sheet)
	if d is Dictionary:
		for g in d.get("_glyphs", []):
			if str(g.get("_key", "")) == key:
				var mm := RegEx.create_from_string("^Sprite:(.+)@[^#]+#(\\d+)$").search(str(g.get("_value", "")))
				if mm:
					var p := "res://assets/mb/sprites/%s @%s.png" % [mm.get_string(1), mm.get_string(2)]
					if ResourceLoader.exists(p):
						tex = load(p) as Texture2D
				break
	_glyphs[id] = tex
	return tex


static func _key_name(code: int, location: int) -> String:
	if code >= KEY_A and code <= KEY_Z:
		return char(code).to_lower()
	if code >= KEY_0 and code <= KEY_9:
		return "alpha_%d" % (code - KEY_0)
	if code >= KEY_KP_0 and code <= KEY_KP_9:
		return "keypad_%d" % (code - KEY_KP_0)
	if code >= KEY_F1 and code <= KEY_F15:
		return "f%d" % (code - KEY_F1 + 1)
	var side := "right_" if location == KEY_LOCATION_RIGHT else "left_"
	match code:
		KEY_SHIFT: return side + "shift"
		KEY_CTRL: return side + "control"
		KEY_ALT: return side + "alt"
		KEY_META: return side + "windows"
	return KEY_NAMES.get(code, "")


# ---------------------------------------------------------------- invoer

func _hook(c: Control, on_press: Callable) -> void:
	UNITY_UI.hook_button(c, func() -> void:
		if _listen.is_empty():
			on_press.call(), _on_focus)


## MyButton.OnSelect: de knop of rij krijgt de selectie (muis erop, pijl omhoog/omlaag, schouderknoppen) = uiSelect [B]
func _on_focus(c: Control) -> void:
	SFX.ui_select()
	_place_arrow(c)


func _on_row_focus(row: Dictionary) -> void:
	SFX.ui_select()
	_ensure_visible(row)
	_place_arrow(row.root)
	_hold_start(row)


## MyButtonSetting.StartHover [B]: multiplier 1, cooldown 0,3, de klok nu, links/rechts pas na 0,2 s.
func _hold_start(row: Dictionary) -> void:
	_hold_end()
	if not (row.kind in ["enum", "slider", "mod"]):
		return
	var now := _now()
	_hold_row = row
	_hold_dir = 0
	_hold_mult = 1.0
	_hold_cool = HOLD_FIRST
	_hold_next = now
	_hold_can = now + HOLD_DELAY


## StopHover / venster dicht: niets meer vasthouden, de laatste waarde meteen bewaren.
func _hold_end() -> void:
	_hold_row = {}
	_hold_dir = 0
	Settings.hold_saves(false)


## MyButtonSetting.Update [B] voor de rij met de selectie: richting uit ui_left/ui_right (pijltjes, D-pad, stick;
## ruwe sterkte > 0,5), een nieuwe richting begint opnieuw (multiplier 1, cooldown 0,3, nu); bij elke tik van de klok:
## volgende tik na cooldown, multiplier x 1,015, cooldown x 0,6 (0,01-0,35), en als er een richting is een stap.
func _hold_update() -> void:
	if _hold_row.is_empty():
		return
	var root: Variant = _hold_row.get("root")
	if not is_instance_valid(root) or not (root as Control).has_focus() or not _listen.is_empty() or _edit != null:
		_hold_end()
		return
	if Settings.disabled_text(_hold_row.name) != "":
		_hold_dir = 0
		Settings.hold_saves(false)
		return
	var now := _now()
	if now < _hold_can:
		return
	var ax := Input.get_action_raw_strength(&"ui_right") - Input.get_action_raw_strength(&"ui_left")
	var d := 1 if ax > HOLD_AXIS else (-1 if ax < -HOLD_AXIS else 0)
	if d != _hold_dir:
		_hold_mult = 1.0
		_hold_cool = HOLD_FIRST
		_hold_next = now
	_hold_dir = d
	Settings.hold_saves(d != 0)
	if _hold_next <= now:
		_hold_next = now + _hold_cool
		_hold_mult *= HOLD_MULT
		_hold_cool = clampf(_hold_cool * HOLD_FACTOR, HOLD_MIN, HOLD_MAX)
		if d != 0:
			_step(_hold_row, d, _hold_mult)


static func _now() -> float:
	return Time.get_ticks_usec() / 1000000.0


func _process(_delta: float) -> void:
	if not visible:
		return
	_shoulder_tabs()
	_hold_update()


## ControllerShoulderTabs.Update/ShoulderNav [B]: LB/LT = vorige tab, RB/RT = volgende; aan de rand niets (niet rondgaan);
## de nieuwe tab zonder klik-klank (ButtonPressed(.., false)), dan de selectie op de tabknop (ForceHoverButton). Niet
## tijdens het vastleggen van een toets (KeyListener.IsListening) en niet in het beeld waarin die knop vastgelegd werd.
func _shoulder_tabs() -> void:
	if not _has_tab_actions or not _listen.is_empty() or _edit != null or Engine.get_process_frames() == _listen_frame:
		return
	var d := 0
	if Input.is_action_just_pressed(&"ui_tab_prev"):
		d = -1
	elif Input.is_action_just_pressed(&"ui_tab_next"):
		d = 1
	var i := current_tab + d
	if d == 0 or i < 0 or i >= _tabs.size():
		return
	select_tab(i, false)
	var b: Control = _tabs[i].button
	if b:
		b.grab_focus()


## Eigen rij (C2): alleen op de Switch (de Switch-stand) of met "-- --debug-menu", en alleen als BenchGate er is.
func debug_row_allowed() -> bool:
	if not (QUALITY.low_end() or "--debug-menu" in OS.get_cmdline_user_args()):
		return false
	return _bench_gate() != null


func _bench_gate() -> Node:
	var g: Node = get_node_or_null("/root/BenchGate") if is_inside_tree() else null
	return g if g != null and g.has_method("open_menu") else null


func _place_arrow(c: Control) -> void:
	if _arrow == null or c == null:
		return
	_arrow.visible = true
	var r := c.get_global_rect()
	var inv := get_global_transform().affine_inverse()
	var tl := inv * r.position
	var br := inv * (r.position + r.size)
	_arrow.position = tl - Vector2(SELECTION_GROW, SELECTION_GROW)
	_arrow.size = (br - tl) + Vector2(SELECTION_GROW, SELECTION_GROW) * 2.0


func _on_row_input(ev: InputEvent, row: Dictionary) -> void:
	if not _listen.is_empty():
		return
	var kind: String = row.kind
	if ev.is_action_pressed("ui_left", true) or ev.is_action_pressed("ui_right", true):
		# links/rechts verstellen doet _hold_update (MyButtonSetting.Update, met versnelling); hier alleen de focus
		# laten staan, ook bij de herhaling van pad_ui_actions.gd en de toetsherhaling van het toetsenbord
		(row.root as Control).accept_event()
		return
	var click: bool = ev is InputEventMouseButton and not ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT
	if click or ev.is_action_pressed("ui_accept"):
		match kind:
			"resolution":
				# [O] het origineel opent hier een lijst (resolutionWindow, niet gedumpt): klikken = volgende maat
				var n := Settings.resolutions().size()
				if n > 0:
					SFX.ui_click()
					Settings.set_value("resolution", (Settings.resolution_index() + 1) % n)
			"reset_controls":
				SFX.ui_click()
				SFX.ui_abort()                      # Settings.ResetControls: uiAbort [B]
				Settings.reset_controls()
			"unlock":
				SFX.ui_click()
				Settings.set_value("unlock_all", 1 - int(Settings.get_value("unlock_all")))
			"mod":
				_mod_step(row, -1 if bool((row.get("mod", {}) as Dictionary).get("on", false)) else 1)   # A wisselt
			"debug":
				var gate := _bench_gate()
				if gate:
					SFX.ui_click()
					gate.call("open_menu")
			"debug_run":
				var gate2 := _bench_gate()
				if gate2 and gate2.has_method("start_debug_run") and DEBUG_RUNS.has(String(row.name)):
					SFX.ui_click()
					gate2.call("start_debug_run", DEBUG_RUNS[String(row.name)][0])
			"control", "control_pad":
				if ev.is_action_pressed("ui_accept"):
					_begin_listen(row, 0)
			"slider":
				# een getal typen kan niet zonder toetsenbord: op de Switch doet A hier niets (links/rechts verstelt)
				if ev.is_action_pressed("ui_accept") and not QUALITY.low_end():
					_begin_edit(row)
		(row.root as Control).accept_event()


## EnumSetting.UpdateValue(dir) / SliderSetting.ControllerInputDir(dir, multiplier): alleen binnen de grenzen [B]; de
## schuif-stap = slider_step x multiplier [A]. Eigen afwijking (megakip 19-10): verandert de waarde niet (aan de rand),
## dan geen klank en geen opslag; het origineel speelt de select-klank bij elke stap [B].
func _step(row: Dictionary, dir: int, multiplier := 1.0) -> void:
	if row.kind == "mod":
		_mod_step(row, dir)
		return
	var n: String = row.name
	if Settings.disabled_text(n) != "":
		return
	if row.kind == "enum":
		var v := int(Settings.get_value(n)) + dir
		if v < 0 or v >= Settings.options(n).size():
			return
		SFX.ui_select()                                 # MyButtonSetting.Update: na een stap queueSelect [B]
		Settings.set_value(n, v)
	elif row.kind == "slider":
		var r := Settings.slider_range(n)
		var cur := float(Settings.get_value(n))
		var v := clampf(cur + dir * Settings.slider_step(n) * multiplier, float(r[0]), float(r[1]))
		if Settings.is_whole(n):
			v = clampf(roundf(v), float(r[0]), float(r[1]))
		elif n in Settings.INCREMENT_001:
			v = clampf(roundf(v * 100.0) / 100.0, float(r[0]), float(r[1]))     # GetSliderIncrement 0,01 [B]
		if is_equal_approx(v, cur):
			return                                      # aan de rand: stil en niets bewaren (eigen afwijking)
		SFX.ui_select()
		Settings.set_value(n, v)


func _on_slider_input(ev: InputEvent, row: Dictionary, s: Control) -> void:
	if Settings.disabled_text(row.name) != "":
		return
	if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT:
		if ev.pressed:
			(row.root as Control).grab_focus()
			_drag = {"row": row, "slider": s}
			_slide_to(row, s, (ev as InputEventMouseButton).position)
		else:
			_drag = {}
		s.accept_event()
	elif ev is InputEventMouseMotion and not _drag.is_empty() and _drag.row == row:
		_slide_to(row, s, (ev as InputEventMouseMotion).position)
		s.accept_event()


## Unity-Slider: de waarde volgt de muis binnen Handle Slide Area (10 binnen de schuif, 310 breed) [M].
func _slide_to(row: Dictionary, s: Control, local: Vector2) -> void:
	var n: String = row.name
	var hs: Control = (row.made as Dictionary).get("Content/Right/InteractSetting/Center/Slider/Handle Slide Area")
	var x0 := hs.position.x if hs else 0.0
	var w := hs.size.x if hs else s.size.x
	var t := clampf((local.x - x0) / maxf(w, 1.0), 0.0, 1.0)
	var r := Settings.slider_range(n)
	var v := float(r[0]) + t * (float(r[1]) - float(r[0]))
	if n in Settings.INCREMENT_001:
		v = roundf(v * 100.0) / 100.0
	Settings.set_value(n, v)


## Het getal van een schuif typen (TMP_InputField; UpdateValueInputField).
func _begin_edit(row: Dictionary) -> void:
	_end_edit(false)
	var area: Control = (row.made as Dictionary).get("Content/Right/InteractSetting/InputField/Text Area")
	if area == null or Settings.disabled_text(row.name) != "":
		return
	_edit = LineEdit.new()
	_edit.text = Settings.slider_text(row.name, float(Settings.get_value(row.name)))
	_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_edit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_edit.add_theme_font_override("font", UNITY_UI.font("alagard SDF"))
	_edit.add_theme_font_size_override("font_size", 24)
	_edit.set_meta("row", row)
	area.add_child(_edit)
	_edit.text_submitted.connect(func(_t: String) -> void: _end_edit(true))
	_edit.focus_exited.connect(func() -> void: _end_edit(true))
	_edit.grab_focus()
	_edit.select_all()


func _end_edit(apply: bool) -> void:
	if _edit == null:
		return
	var e := _edit
	_edit = null
	var row: Dictionary = e.get_meta("row", {})
	if apply and e.text.strip_edges().is_valid_float() and not row.is_empty():
		Settings.set_value(row.name, float(e.text.strip_edges()))
	e.queue_free()
	if not row.is_empty() and is_instance_valid(row.root):
		(row.root as Control).grab_focus.call_deferred()


# ---------------------------------------------------------------- scrollen

func _apply_scroll(i: int) -> void:
	var t: Dictionary = _tabs[i]
	(t.content as Control).position = Vector2(0, -float(t.scroll))
	var handle: Control = t.handle
	var area: Control = t.area
	if handle and area:
		var view_h := (t.box as Control).size.y
		var total := maxf(float(t.content_h), view_h)
		var hh := area.size.y * view_h / total
		handle.size = Vector2(handle.size.x, hh)
		var frac := 0.0 if float(t.max_scroll) <= 0.0 else float(t.scroll) / float(t.max_scroll)
		handle.position.y = frac * (area.size.y - hh)


func scroll_by(dy: float) -> void:
	var t: Dictionary = _tabs[current_tab]
	t["scroll"] = clampf(float(t.scroll) + dy, 0.0, float(t.max_scroll))
	_apply_scroll(current_tab)
	var f := get_viewport().gui_get_focus_owner()
	if f and _arrow and _arrow.visible:
		_place_arrow(f)


## AutoScrollRect: de geselecteerde rij in beeld houden.
func _ensure_visible(row: Dictionary) -> void:
	var t: Dictionary = _tabs[current_tab]
	var top := (row.holder as Control).position.y
	var bottom := top + float(row.h)
	var view_h := (t.box as Control).size.y
	var s := float(t.scroll)
	if top - PAD_TOP < s:
		s = top - PAD_TOP
	elif bottom + PAD_BOTTOM > s + view_h:
		s = bottom + PAD_BOTTOM - view_h
	t["scroll"] = clampf(s, 0.0, float(t.max_scroll))
	_apply_scroll(current_tab)


func _on_handle_input(ev: InputEvent, i: int) -> void:
	var t: Dictionary = _tabs[i]
	if ev is InputEventMouseMotion and (ev as InputEventMouseMotion).button_mask & MOUSE_BUTTON_MASK_LEFT:
		var area: Control = t.area
		var handle: Control = t.handle
		var free := maxf(area.size.y - handle.size.y, 1.0)
		scroll_by((ev as InputEventMouseMotion).relative.y / free * float(t.max_scroll))


# ---------------------------------------------------------------- toets kiezen (W_InputListener)

func _make_listener() -> void:
	_listen_box = Control.new()
	_listen_box.name = "InputListener"
	_listen_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_listen_box.mouse_filter = Control.MOUSE_FILTER_STOP
	_listen_box.visible = false
	add_child(_listen_box)
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.85)          # [O] W_InputListener is niet gedumpt
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_listen_box.add_child(bg)
	_listen_label = Label.new()
	_listen_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_listen_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_listen_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_listen_label.add_theme_font_override("font", UNITY_UI.font("alagard SDF"))
	_listen_label.add_theme_font_size_override("font_size", 40)
	_listen_label.add_theme_color_override("font_shadow_color", Color.BLACK)
	_listen_label.add_theme_constant_override("shadow_offset_x", 2)
	_listen_label.add_theme_constant_override("shadow_offset_y", 2)
	_listen_box.add_child(_listen_label)


func _begin_listen(row: Dictionary, slot: int) -> void:
	if row.kind == "control_pad" and Input.get_connected_joypads().is_empty():
		return
	SFX.ui_click()
	_listen = {"row": row, "slot": slot}
	var act := Settings.label_of(row.name)
	_listen_label.text = Data.text("SettingsUi/INPUT_LISTENER", "Press any key for {action}").replace("{action}", act) + \
		"\n\n" + Data.text("SettingsUi/INPUT_LISTENER_ESCAPE", "[ESC] to set None")
	_listen_box.visible = true


func _cancel_listen() -> void:
	_listen = {}
	if _listen_box:
		_listen_box.visible = false


func _finish_listen(ev: InputEvent) -> void:
	var row: Dictionary = _listen.row
	var slot: int = _listen.slot
	_cancel_listen()
	_listen_frame = Engine.get_process_frames()
	Settings.set_binding(row.name, slot, ev)
	SFX.ui_set_input()                                  # KeyListener: uiInputSet [B]
	if is_instance_valid(row.root):
		(row.root as Control).grab_focus.call_deferred()


func _input(ev: InputEvent) -> void:
	if not visible:
		return
	if not _listen.is_empty():
		var pad: bool = _listen.row.kind == "control_pad"
		if ev is InputEventKey and ev.pressed and not ev.echo:
			var k := ev as InputEventKey
			if k.keycode == KEY_ESCAPE or k.physical_keycode == KEY_ESCAPE:
				_finish_listen(null)
			elif not pad:
				var ne := InputEventKey.new()
				ne.physical_keycode = k.physical_keycode if k.physical_keycode != 0 else k.keycode
				ne.location = k.location
				_finish_listen(ne)
		elif ev is InputEventMouseButton and ev.pressed and not pad:
			var mb := ev as InputEventMouseButton
			if mb.button_index not in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
				var nm := InputEventMouseButton.new()
				nm.button_index = mb.button_index
				_finish_listen(nm)
		elif ev is InputEventJoypadButton and ev.pressed and pad:
			var nj := InputEventJoypadButton.new()
			nj.button_index = (ev as InputEventJoypadButton).button_index
			nj.device = -1
			_finish_listen(nj)
		elif ev is InputEventJoypadMotion and pad and Settings._is_trigger(ev) and absf((ev as InputEventJoypadMotion).axis_value) >= 0.5:
			# een trigger (LT/RT) als knop, zoals Aim en MapOverlay in Rewired [B]
			var nm2 := InputEventJoypadMotion.new()
			nm2.axis = (ev as InputEventJoypadMotion).axis
			nm2.axis_value = 1.0
			nm2.device = -1
			_finish_listen(nm2)
		get_viewport().set_input_as_handled()
		return
	if _edit != null:
		if ev is InputEventKey and ev.pressed and (ev as InputEventKey).keycode == KEY_ESCAPE:
			_end_edit(false)
			get_viewport().set_input_as_handled()
		return
	if ev is InputEventMouseButton and ev.pressed:
		var mb := ev as InputEventMouseButton
		if mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var box: Control = _tabs[current_tab].box
			if box.get_global_rect().has_point(mb.global_position):
				scroll_by(WHEEL_STEP * (-1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0) * maxf(mb.factor, 1.0))
				get_viewport().set_input_as_handled()
			return
	if ev is InputEventMouseButton and not ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
		_drag = {}
	# ControllerShoulderTabs (LB/LT, RB/RT): _shoulder_tabs in _process
	# BackEscape [B]
	if ev.is_action_pressed("pause") or ev.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- voor testen en de meter

## De rij van een instelling in de open tab ({} = niet zichtbaar).
func row_of(setting_name: String) -> Dictionary:
	for row in _rows:
		if row.name == setting_name:
			return row
	return {}


func rows() -> Array:
	return _rows
