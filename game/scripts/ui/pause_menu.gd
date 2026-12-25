extends Control
## Pauzemenu (PauseUi, scène GameUI > PauseUI): donkerblauwe achtergrond (#003543F2) met vignet, in het midden de titel
## "PAUSED" (80), de kaart/tier/zilver-regels (RunConfigUi) en de knoppen RESUME / RESTART / EXIT zonder paneel erachter;
## links het Inventory-venster, rechts het Stats-venster (StatsUi). Bron: doc 4 §4.2 en C/PauseUi.c, [B].
## SETTINGS opent het instellingenvenster (PauseUi.GoToOptions -> GoToWindow(options): Main uit, W_Settings aan; de
## achtergrond blijft) [B] C/PauseUi.c; scripts/ui/settings_window.gd met de dumps pauze_instellingen_* [M].
## MAP opent het kaartvenster W_Map (PauseUi.GoToMap): Main uit, het venster "MAP" (900 x 970) met de kaart (880 x 890)
## en N/S/W/E eromheen; het kruisje B_Back (BackEscape, dus ook Esc) = GoToMain [B] Button-data B_Map/B_Back; plekken
## uit de dump spel_kaart (scenario beeld_kaart) [M]. De kaart zelf (camera en mist) is scripts/ui/full_map.gd.
## Tab (MapOverlay) in de pauze: indrukken = GoToWindow(map), loslaten = GoToMain, alleen als Main of de kaart open is
## en er geen vraagvenster open staat (PauseUi.Update) [B].
## Weggelaten omdat het in deze fase niet bestaat: Shrine Logs.
## Het openen/sluiten en het pauzeren zelf doet ui_root.gd (MyTime.pause()/unpause()).

signal resume_requested

const K := preload("res://scripts/ui/ui_kit.gd")
const D := preload("res://scripts/ui/ui_data.gd")
const SP := preload("res://scripts/ui/stats_panel.gd")
const SETTINGS_WINDOW := preload("res://scripts/ui/settings_window.gd")
const SFX := preload("res://scripts/audio/sfx.gd")

# Tierkleuren (MyColorUtility.cctor): T1 #3EBE71, T2 #177FFF, T3 #FF8100 [B]
const TIER_COLORS := [Color("3ebe71"), Color("177fff"), Color("ff8100")]
const TIER_SILVER := [1.0, 1.1, 1.2]           # RunConfig.tierSilverMultipliers [B] doc 4 §2
const BTN_TINT := Color("767676")              # B_Resume.. tint [B]
const BTN_HOVER := Color("565656")

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const DUMP := "spel_pauze2"
const P := "PauseUI"
const P_BTN := "PauseUI/Main/Pause and Buttons/Buttons"
const P_MAP := "PauseUI/Main/Pause and Buttons/NameAndChallenge/Content"
const P_INV := "PauseUI/Main/Inventory/W_Inventory/Shadow/Border/Background/WindowLayers/Content"
const P_STATS := "PauseUI/Main/W_Stats/Shadow/Border/Background/WindowLayers/Content"
const P_W_INV := "PauseUI/Main/Inventory/W_Inventory"
const P_SHRINE := "PauseUI/Main/Inventory/ShrineLog"
## Het Items-raster groeit mee zoals in de InventoryOverlay (GridLayoutGroup: vakjes 60, tussenruimte 5, 7 per rij;
## ContentSizeFitter op W_Inventory en de lagen eronder) [M] spel_microwave. Main/Inventory is een VerticalLayoutGroup
## die W_Inventory (273) en ShrineLog (474) met 10 ertussen in het midden houdt: samen 757 hoog op y 161,5 =
## (1080 - 757) / 2 [M] spel_pauze2, [A] midden. Met n rijen items: W_Inventory 65n - 5 hoger en de hele kolom blijft in
## het midden (W_Inventory de helft omhoog, ShrineLog de helft omlaag). Vroeger bleef het kader 273 hoog en hingen de
## items eronder, over "Shrine Logs" (Switch-test 1.1).
const ITEM_COLS := 7
const ITEM_ROW := 65.0
const GROW := [P_W_INV, P_W_INV + "/Shadow", P_W_INV + "/Shadow/Border", P_W_INV + "/Shadow/Border/Background",
	P_W_INV + "/Shadow/Border/Background/WindowLayers", P_INV, P_INV + "/ItemsContainerItems",
	P_INV + "/ItemsContainerItems/ItemGrid"]
const SELECTION_GROW := 15.0
const DUMP_MAP := "spel_kaart"
const W_MAP := "W_Map"                                           # PauseUI/W_Map, paden vanaf W_Map
const W_MAP_UI := W_MAP + "/WindowLayers/Content/FullMapUi"
const W_MAP_BACK := W_MAP + "/Header/Header/B_Back"

var _ui := {}
var _slot_text := {}
var _stat_text := {}
var _arrow: Control
var _confirm_box: Control
var _confirm_head: Label
var _confirm_text: Label
var _confirm_yes: Button
var _confirm_action := ""
var _inv_box: Control
var _grow: Array = []                    # [Control, hoogte uit de dump] (GROW)
var _inv_window: Control                 # W_Inventory
var _inv_y := 0.0
var _shrine: Control                     # ShrineLog
var _shrine_y := 0.0
var _stats_box: Control
var _btn_resume: Control
var _buttons: Control
var _settings: Control
var _btn_settings: Control
var _btn_map: Control
var _map_win: Control                    # PauseUI/W_Map
var _map_ui := {}
var _map_back: Control
var _map_display: Control
var _saved_btn: Control                  # Window.savedBtn van Main: de laatst aangewezen knop


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()


func _build() -> void:
	# alles op de plek van het origineel: UI-dump spel_pauze2 (MbMeter, scenario beeld_pauze), canvas GameUI [M].
	# Dynamisch: de vakjes van wapens/tomes/items en de stat-regels.
	var dump := UNITY_UI.load_dump(DUMP)
	var dyn := [P_INV + "/ItemsContainerWeapons/ItemGrid", P_INV + "/ItemsContainerTomes/ItemGrid",
		P_INV + "/ItemsContainerItems/ItemGrid", P_STATS + "/Stats/StatsContent", P + "/Main/Inventory/ShrineLog/ContentMask/ContentLayout"]
	_ui = UNITY_UI.build(dump, "GameUI", self, func(path: String) -> bool:
		if not (path == P or path.begins_with(P + "/")):
			return true
		for d in dyn:
			if path.begins_with(d + "/"):
				return true
		return false)
	for k in _ui:
		if not (_ui[k] as Control).get_meta("unity_button", false):
			(_ui[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for p in GROW:
		var g: Control = _ui.get(p)
		if g:
			_grow.append([g, g.size.y])
	_inv_window = _ui.get(P_W_INV)
	if _inv_window:
		_inv_y = _inv_window.position.y
	_shrine = _ui.get(P_SHRINE)
	if _shrine:
		_shrine_y = _shrine.position.y
	_slot_text = _node(dump, P_INV + "/ItemsContainerWeapons/ItemGrid/ItemContainer(Clone)/T_Level").get("text", {})
	_stat_text = _node(dump, P_STATS + "/Stats/StatsContent/StatEntry(Clone)/t_stat").get("text", {})
	# knoppen
	_btn_resume = _ui.get(P_BTN + "/B_Resume", Control.new())
	UNITY_UI.hook_button(_btn_resume, _on_resume, _on_focus)
	var b_restart: Control = _ui.get(P_BTN + "/B_Restart", Control.new())
	UNITY_UI.hook_button(b_restart, func() -> void: _ask("restart", Data.text("Game_PauseUi/RESTART", "Restart"),
		Data.text("DynamicWindows/RESTART", "Do you want to restart?")), _on_focus)
	var b_exit: Control = _ui.get(P_BTN + "/B_Exit", Control.new())
	UNITY_UI.hook_button(b_exit, func() -> void: _ask("exit", Data.text("Main Menu/MENU_BUTTON_EXIT_GAME", "Exit"),
		Data.text("DynamicWindows/EXIT_RUN", "Are you sure you want to end your run and go to the menu?")), _on_focus)
	# MAP: PauseUi.GoToMap [B]
	_btn_map = _ui.get(P_BTN + "/B_Map")
	if _btn_map:
		UNITY_UI.hook_button(_btn_map, func() -> void:
			SFX.ui_click()
			go_to_map(), _on_focus)
	_btn_settings = _ui.get(P_BTN + "/B_Settings")
	if _btn_settings:
		UNITY_UI.hook_button(_btn_settings, open_settings, _on_focus)
	_buttons = _ui.get(P_BTN, Control.new())
	# selectiepijl om de knop met focus (zoals het hoofdmenu)
	_arrow = UNITY_UI.make_node(UNITY_UI.load_dump("menu_hoofd"), "Canvas", "SelectionArrowNEW/Mask/Arrow")
	if _arrow:
		_arrow.visible = false
		_arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_arrow)
	# dynamische vakken
	_inv_box = Control.new()
	_inv_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_inv_box)
	_stats_box = Control.new()
	_stats_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sc: Dictionary = _node(dump, P_STATS + "/Stats/StatsContent")
	_stats_box.position = Vector2(float(sc.get("x", 1526)) + 20.0, float(sc.get("y", 202)) + 20.0)
	add_child(_stats_box)

	# instellingen (PauseUi.options = W_Settings)
	_settings = SETTINGS_WINDOW.new()
	_settings.call("setup", "pause")
	_settings.connect("closed", _on_settings_closed)
	add_child(_settings)

	# kaartvenster (PauseUi.map = W_Map); MapRender komt van full_map.gd (bij het eerste openen)
	_map_win = Control.new()
	_map_win.name = "W_Map"
	_map_win.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_map_win.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_map_win.visible = false
	add_child(_map_win)
	if _arrow:
		move_child(_arrow, -1)            # de selectiepijl ook boven het kaartvenster (rond het kruisje)
	var md: Dictionary = SETTINGS_WINDOW._reroot(UNITY_UI.load_dump(DUMP_MAP), "GameUI", "PauseUI/" + W_MAP)
	_map_ui = UNITY_UI.build(md, "W", _map_win, func(path: String) -> bool: return path == W_MAP_UI + "/MapRender")
	_map_back = _map_ui.get(W_MAP_BACK)
	if _map_back:
		UNITY_UI.hook_button(_map_back, func() -> void:
			SFX.ui_click()
			go_to_main(), _on_focus)

	# bevestiging (DynamicWindowPrompt: kop 30, tekst 26, Yes #3D9BE2, No #E24B3D, 24, tussenruimte 50)
	_confirm_box = VBoxContainer.new()
	_confirm_box.add_theme_constant_override("separation", 14)
	_confirm_box.visible = false
	_confirm_box.position = Vector2(660, 480)
	_confirm_box.size = Vector2(600, 300)
	add_child(_confirm_box)
	_confirm_head = K.label("", 30, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 5)
	_confirm_box.add_child(_confirm_head)
	_confirm_text = K.label("", 26, Color("e0e0e0"), HORIZONTAL_ALIGNMENT_CENTER, 4)
	_confirm_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_text.custom_minimum_size = Vector2(600, 0)
	_confirm_box.add_child(_confirm_text)
	var yn := HBoxContainer.new()
	yn.alignment = BoxContainer.ALIGNMENT_CENTER
	yn.add_theme_constant_override("separation", 50)
	_confirm_box.add_child(yn)
	_confirm_yes = K.button(Data.text("Main Menu/MENU_BUTTON_YES", "Yes").to_upper(), Color("3d9be2"), 24, Vector2(180, 56))
	_confirm_yes.pressed.connect(_on_confirm_yes)
	yn.add_child(_confirm_yes)
	var no := K.button(Data.text("Main Menu/MENU_BUTTON_NO", "No").to_upper(), Color("e24b3d"), 24, Vector2(180, 56))
	no.pressed.connect(_on_confirm_no)
	yn.add_child(no)


static func _node(dump: Dictionary, path: String) -> Dictionary:
	for cv in dump.get("canvases", []):
		for n in cv.get("nodes", []):
			if n.path == path:
				return n
	return {}


func _on_focus(b: Control) -> void:
	if _buttons and _buttons.is_ancestor_of(b):
		_saved_btn = b                    # Window.OnButtonHover: savedBtn
	SFX.ui_select()                   # MyButton.OnSelect: UiSelect (Select 0,5) [B]
	if _arrow == null:
		return
	_arrow.visible = true
	var r := b.get_global_rect()
	var inv := get_global_transform().affine_inverse()
	var tl := inv * r.position
	var br := inv * (r.position + r.size)
	_arrow.position = tl - Vector2(SELECTION_GROW, SELECTION_GROW)
	_arrow.size = (br - tl) + Vector2(SELECTION_GROW, SELECTION_GROW) * 2.0


func open() -> void:
	_confirm_box.visible = false
	_buttons.visible = true
	if _settings:
		_settings.visible = false
	_hide_map()
	_show_main(true)
	_fill_config()
	_fill_inventory()
	_fill_stats()
	visible = true
	_btn_resume.grab_focus.call_deferred()
	_on_focus.call_deferred(_btn_resume)


func close() -> void:
	visible = false
	_confirm_box.visible = false
	if _settings and _settings.visible:
		_settings.visible = false
		_show_main(true)
	if _hide_map():
		_show_main(true)


## PauseUi.GoToMap / GoToWindow(map): Main weg, W_Map aan (FullMapUi.OnEnable -> FullMap.OnMapToggle(true));
## Window.startBtn = B_Back krijgt de selectie [B] Window-data W_Map.
func go_to_map() -> void:
	if _map_win == null or _map_win.visible:
		return
	if _settings and _settings.visible:
		return
	_show_main(false)
	var fm := _full_map()
	if _map_display == null and fm:
		var holder: Control = _map_ui.get(W_MAP_UI)
		if holder:
			_map_display = fm.call("make_display")
			_map_display.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			holder.add_child(_map_display)
	_map_win.visible = true
	if fm:
		fm.call("map_toggle", true)
	if _map_back:
		_map_back.grab_focus.call_deferred()
		_on_focus.call_deferred(_map_back)


## PauseUi.GoToMain: W_Map weg, Main terug. Window.DelayedButtonFocus: de laatst aangewezen knop (savedBtn; met de
## muis is dat MAP), anders startBtn RESUME [B] C/_global/Window.c; [M] beeld_kaart (klik zonder muis: RESUME).
func go_to_main() -> void:
	if not _hide_map():
		return
	_show_main(true)
	var b := _saved_btn if _saved_btn and is_instance_valid(_saved_btn) else _btn_resume
	b.grab_focus.call_deferred()
	_on_focus.call_deferred(b)


func map_open() -> bool:
	return _map_win != null and _map_win.visible


## W_Map dicht (FullMapUi.OnDisable -> OnMapToggle(false)); waar als hij open was.
func _hide_map() -> bool:
	if _map_win == null or not _map_win.visible:
		return false
	_map_win.visible = false
	var fm := _full_map()
	if fm:
		fm.call("map_toggle", false)
	return true


func _full_map() -> Control:
	return get_tree().get_first_node_in_group("full_map") as Control if is_inside_tree() else null


## Esc op het kaartvenster = B_Back (BackEscape); Tab = PauseUi.Update (MapOverlay down/up). Tab mag hier ook niet
## de focus verspringen (Godot gebruikt Tab daar standaard voor).
## B (ui_cancel, ook Esc) [B] UiManager.Update: pauze actief en UICancel -> PauseUi.Toggle; staat het hoofddeel open,
## dan hervat het spel. In de Ja/Nee-vraag = "No" (B_Back met BackEscape [B]; of het origineel daarbij ook hervat is
## [O]). Staat Settings open, dan sluit dat venster zelf (het ligt erboven en krijgt de invoer eerst).
## Tussenstuk (afspraak C8): zolang player.gd de meta "mb_cutscene" op de SceneTree zet (teleport_next_stage), opent
## Start/Esc de pauze niet: PauseUi.Toggle/Pause/CanPause stoppen bij GameManager.cutscene [B]. Dit venster krijgt de
## toets eerder dan ui_root._unhandled_input en slikt hem dan in. Sluiten blijft kunnen: Toggle kijkt alleen bij
## openen naar cutscene [B] (zo kan de pauze nooit open blijven hangen).
func _input(ev: InputEvent) -> void:
	if not visible:
		if ev.is_action_pressed("pause") and bool(get_tree().get_meta("mb_cutscene", false)):
			get_viewport().set_input_as_handled()
		return
	if map_open() and (ev.is_action_pressed("pause") or ev.is_action_pressed("ui_cancel")):
		SFX.ui_click()
		go_to_main()
		get_viewport().set_input_as_handled()
		return
	if ev.is_action_pressed("ui_cancel") and not ev.is_echo():
		var main: Control = _ui.get(P + "/Main")
		var root := get_tree().get_first_node_in_group("ui_root")
		if root != null and bool(root.get("_leaving")):
			get_viewport().set_input_as_handled()      # Exit > Yes: de overgang naar het menu loopt, niets meer
			return
		if _confirm_box.visible:
			_on_confirm_no()
			get_viewport().set_input_as_handled()
			return
		if main != null and main.visible and not settings_open() and not map_open():
			SFX.ui_click()
			resume_requested.emit()
			get_viewport().set_input_as_handled()
			return
	if ev.is_action("map_overlay") and not ev.is_echo():
		var main: Control = _ui.get(P + "/Main")
		var main_on := main != null and main.visible and not _confirm_box.visible
		if main_on or map_open():
			if ev.is_pressed():
				go_to_map()
			else:
				go_to_main()
			get_viewport().set_input_as_handled()


## PauseUi.GoToOptions: het hoofddeel (titel, knoppen, inventaris, stats) weg, het instellingenvenster open.
func open_settings() -> void:
	SFX.ui_click()
	_show_main(false)
	_settings.call("open", 0)


func settings_open() -> bool:
	return _settings != null and _settings.visible


func _on_settings_closed() -> void:
	_show_main(true)
	if _btn_settings:
		_btn_settings.grab_focus.call_deferred()


func _show_main(on: bool) -> void:
	var main: Control = _ui.get(P + "/Main")
	if main:
		main.visible = on
	_inv_box.visible = on
	_stats_box.visible = on
	if _arrow and not on:
		_arrow.visible = false


## RunConfigUi: kaartnaam 40 en "Tier N" 30 in de tierkleur, en de zilververmenigvuldiger (38); de rand van het vak in
## de tierkleur.
func _fill_config() -> void:
	var tier := clampi(Run.tier, 0, 2)
	var col: Color = TIER_COLORS[tier]
	var labels: Array = []
	var c: Node = _ui.get(P_MAP + "/MapAndTier/Content")
	if c:
		for ch in c.get_children():
			var l := UNITY_UI.label_in(ch)
			if l:
				labels.append(l)
	var t: String = Data.text("Other/TIER_SMART", "Tier {tier}").replace("{tier}", str(tier + 1))
	var texts := [str(Run.map_data().get("localizedName", "")), t]
	for i in mini(labels.size(), 2):
		UNITY_UI.set_text(labels[i], texts[i], 0, 40.0 if i == 0 else 30.0)
		(labels[i] as Control).add_theme_color_override("font_color" if labels[i] is Label else "default_color", col)
	var outline: Control = _ui.get(P_MAP + "/MapAndTier/Outline")
	if outline:
		for ch in outline.get_children():
			ch.queue_free()
		var fr := ReferenceRect.new()
		fr.border_color = col
		fr.border_width = 2.0
		fr.editor_only = false
		fr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		fr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		outline.add_child(fr)
	var sl := UNITY_UI.label_in(_ui.get(P_MAP + "/T_SilverMultiplier"))
	if sl:
		var m: float = TIER_SILVER[tier]
		var ms := str(int(m)) if m == floorf(m) else "%.1f" % m
		UNITY_UI.set_text(sl, "<sprite name=silver> <size=90%>" + ms + "x", 0, 38.0)


## UpgradeInventoryUI: per rij 4 plekken van 60 x 60 om de 65 px (wapens op y 255,5, tomes 325,5, items 395,5); de
## eerste plekken open (weapon_slots / tome_slots), de rest met een zwart slot. [M] Items 7 per rij om de 65 px, het
## kader groeit mee (GROW), ook "x1" (InventoryItemPrefabUI.SetItem: "x" + aantal als het aantal >= 1) [B].
func _fill_inventory() -> void:
	for c in _inv_box.get_children():
		c.queue_free()
	var inv := D.inv()
	var wopen := 2
	var topen := 2
	if D.fake.is_empty() and inv:
		if inv.has_method("weapon_slots"):
			wopen = int(inv.call("weapon_slots"))
		if inv.has_method("tome_slots"):
			topen = int(inv.call("tome_slots"))
	var items: Array = D.items()
	var rows := ceili(float(items.size()) / ITEM_COLS)
	var grow := rows * ITEM_ROW - (5.0 if rows > 0 else 0.0)
	for g in _grow:
		(g[0] as Control).size.y = float(g[1]) + grow
	if _inv_window:
		_inv_window.position.y = _inv_y - grow * 0.5
	if _shrine:
		_shrine.position.y = _shrine_y + grow * 0.5
	var dy := -grow * 0.5
	SP.slot_row(_inv_box, Vector2(74, 255.5 + dy), D.weapons(), 4, wopen, _slot_text, true)
	SP.slot_row(_inv_box, Vector2(74, 325.5 + dy), D.tomes(), 4, topen, _slot_text, true)
	for r in rows:
		SP.slot_row(_inv_box, Vector2(74, 395.5 + dy + ITEM_ROW * r), items.slice(r * ITEM_COLS, (r + 1) * ITEM_COLS), 0, 99,
			_slot_text, false, ITEM_COLS, 0.251, true)


func _fill_stats() -> void:
	for c in _stats_box.get_children():
		c.queue_free()
	_stats_box.add_child(SP.stat_list(_stat_text))


func _ask(action: String, head: String, text: String) -> void:
	SFX.ui_click()
	_confirm_action = action
	_confirm_head.text = head
	_confirm_text.text = text
	_confirm_box.visible = true
	_buttons.visible = false
	_confirm_yes.grab_focus.call_deferred()


## "No" in de Ja/Nee-vraag (ook B): de vraag dicht, de knoppen terug, de selectie op RESUME.
func _on_confirm_no() -> void:
	SFX.ui_click()
	_confirm_box.visible = false
	_buttons.visible = true
	_btn_resume.grab_focus()


func _on_confirm_yes() -> void:
	SFX.ui_click()
	var root := get_tree().get_first_node_in_group("ui_root")
	if root == null:
		return
	match _confirm_action:
		"restart": root.call("restart_run")
		"exit": root.call("to_main_menu")


func _on_resume() -> void:
	SFX.ui_click()
	resume_requested.emit()
