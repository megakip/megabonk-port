## Kaartkeuze met pad en pijltjes (Switch-test 4, punt c, MapSelectionUi), headless:
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_pad_map.gd -- --no-save --unlock-all
## Controleert: de selectie begint op de gekozen kaart; op een kaart staan is nog niet kiezen; vaste buren (kaarten
## op/neer, de eerste omhoog = B_Back, B_Back omlaag = de eerste kaart, tiers op/neer, de laatste tier omlaag = CONFIRM,
## CONFIRM omhoog = de laatste tier, links vanaf een tier = de gekozen kaart, rechts vanaf een kaart = niets); A op de
## gekozen kaart -> de tier, A op de gekozen tier -> CONFIRM; de selectiepijl om de selectie; Graveyard (1 tier); de
## pijltjestoetsen doen hetzelfde. Exitcode 0 = PASS.
extends SceneTree

const MENU := "res://scenes/menu/main_menu.tscn"

var _fails := 0


func _initialize() -> void:
	change_scene_to_file(MENU)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		_fails += 1
	print("[pad-map] %s %s" % ["ok  " if ok else "FAIL", msg])


func _run() -> void:
	var menu: Node = null
	for i in 900:
		await process_frame
		var f := root.gui_get_focus_owner()
		if f and str(f.name) == "B_Play":
			menu = current_scene
			break
	if menu == null:
		_check(false, "het hoofdmenu gaf B_Play nooit de focus")
		quit(1)
		return
	menu.call("_show", "map")
	await _frames(5)
	var ms: Control = menu.get("_screen_map")
	var maps: Dictionary = ms.get("_map_buttons")
	var rows: Array = ms.get("_tier_rows")
	var confirm: Control = ms.get("_confirm")
	var back: Control = ms.get("_back")
	var arrow: Control = ms.get("_arrow")
	var forest: Control = maps["MapForest"]
	var desert: Control = maps["MapDesert"]
	var grave: Control = maps["MapGraveyard"]
	_check(ms.visible and _focus() == forest, "openen: selectie op de gekozen kaart Forest (%s)" % _fname())
	_check(arrow != null and arrow.visible and arrow.get_global_rect().encloses(forest.get_global_rect()), "selectiepijl om Forest")

	await _press(JOY_BUTTON_DPAD_DOWN)
	_check(_focus() == desert and str(ms.get("_selected_map")) == "MapForest", "omlaag -> Desert; nog niet gekozen (Forest blijft)")
	_check(arrow.get_global_rect().encloses(desert.get_global_rect()), "selectiepijl volgt naar Desert")
	await _press(JOY_BUTTON_DPAD_DOWN)
	await _press(JOY_BUTTON_DPAD_DOWN)
	_check(_focus() == grave, "omlaag tot de laatste kaart, daar blijft hij (%s)" % _fname())
	await _press(JOY_BUTTON_DPAD_RIGHT)
	_check(_focus() == grave, "rechts vanaf een kaart: niets (%s)" % _fname())
	for k in 3:
		await _press(JOY_BUTTON_DPAD_UP)
	_check(_focus() == back, "de eerste kaart omhoog -> B_Back (%s)" % _fname())
	await _press(JOY_BUTTON_DPAD_DOWN)
	_check(_focus() == forest, "B_Back omlaag -> de eerste kaart (%s)" % _fname())

	# A op de gekozen kaart -> tier; A op de gekozen tier -> CONFIRM
	var tier := int(ms.get("_tier"))
	await _press(JOY_BUTTON_A)
	_check(_focus() == rows[tier]["btn"], "A op de gekozen kaart -> de gekozen tier %d (%s)" % [tier + 1, _fname()])
	await _press(JOY_BUTTON_A)
	_check(_focus() == confirm, "A op de gekozen tier -> CONFIRM (%s)" % _fname())
	await _press(JOY_BUTTON_DPAD_UP)
	_check(_focus() == rows[2]["btn"], "CONFIRM omhoog -> de laatste tier (%s)" % _fname())
	await _press(JOY_BUTTON_DPAD_DOWN)
	_check(_focus() == confirm, "de laatste tier omlaag -> CONFIRM")
	await _press(JOY_BUTTON_DPAD_LEFT)
	_check(_focus() == confirm, "links vanaf CONFIRM: niets (B_Confirm Left = null)")
	(rows[0]["btn"] as Control).grab_focus()
	await _frames(2)
	await _press(JOY_BUTTON_DPAD_UP)
	_check(_focus() == rows[0]["btn"], "tier 1 omhoog: niets")
	await _press(JOY_BUTTON_DPAD_LEFT)
	_check(_focus() == forest, "links vanaf een tier -> de gekozen kaart Forest (%s)" % _fname())

	# een andere kaart kiezen: A (Desert), dan links vanaf een tier = Desert; een andere tier met A kiezen
	desert.grab_focus()
	await _frames(2)
	await _press(JOY_BUTTON_A)
	_check(str(ms.get("_selected_map")) == "MapDesert" and _focus() == desert, "A op Desert -> gekozen, selectie blijft")
	(rows[1]["btn"] as Control).grab_focus()
	await _frames(2)
	var t_before := int(ms.get("_tier"))
	await _press(JOY_BUTTON_A)
	var t_after := int(ms.get("_tier"))
	_check(t_after == 1 or (t_before == 1 and _focus() == confirm), "A op tier 2 -> tier 2 gekozen (%d -> %d)" % [t_before, t_after])
	(rows[1]["btn"] as Control).grab_focus()
	await _frames(2)
	await _press(JOY_BUTTON_DPAD_LEFT)
	_check(_focus() == desert, "links vanaf een tier -> nu Desert (%s)" % _fname())

	# Graveyard: 1 tier -> omlaag = CONFIRM
	grave.grab_focus()
	await _frames(2)
	await _press(JOY_BUTTON_A)
	await _frames(1)
	await _press(JOY_BUTTON_A)
	_check(_focus() == rows[0]["btn"] and not (rows[1]["btn"] as Control).visible, "Graveyard: A A -> tier 1 (de enige)")
	await _press(JOY_BUTTON_DPAD_DOWN)
	_check(_focus() == confirm, "Graveyard: tier 1 omlaag -> CONFIRM (%s)" % _fname())
	await _press(JOY_BUTTON_DPAD_UP)
	_check(_focus() == rows[0]["btn"], "Graveyard: CONFIRM omhoog -> tier 1")

	# pijltjestoetsen
	forest.grab_focus()
	await _frames(2)
	await _key(KEY_DOWN)
	var k1 := _focus()
	await _key(KEY_UP)
	await _key(KEY_UP)
	_check(k1 == desert and _focus() == back, "pijltjes: omlaag -> Desert, 2x omhoog -> B_Back")
	await _key(KEY_DOWN)
	await _key(KEY_ENTER)
	_check(str(ms.get("_selected_map")) == "MapForest", "Enter op Forest -> Forest gekozen")

	# B terug naar de personagekeuze
	await _press(JOY_BUTTON_B)
	await _frames(3)
	_check(not ms.visible and (menu.get("_screen_char") as Control).visible, "B -> personagekeuze")

	print("[pad-map] %s (%d failed)" % ["PASS" if _fails == 0 else "FAIL", _fails])
	quit(0 if _fails == 0 else 1)


func _focus() -> Control:
	return root.gui_get_focus_owner()


func _fname() -> String:
	var f := root.gui_get_focus_owner()
	return str(f.name) if f else "<geen>"


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _press(b: JoyButton) -> void:
	_btn(b, true)
	await _frames(2)
	_btn(b, false)
	await _frames(2)


func _btn(b: JoyButton, pressed: bool) -> void:
	var ev := InputEventJoypadButton.new()
	ev.device = 0
	ev.button_index = b
	ev.pressed = pressed
	ev.pressure = 1.0 if pressed else 0.0
	Input.parse_input_event(ev)


func _key(k: Key) -> void:
	for pressed in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = k
		ev.physical_keycode = k
		ev.pressed = pressed
		Input.parse_input_event(ev)
		await _frames(2)
