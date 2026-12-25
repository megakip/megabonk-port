## Tabs met LB/LT en RB/RT (ControllerShoulderTabs, Switch-test 4 punt g), headless:
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_pad_tabs.gd -- --no-save --unlock-all
## Unlocks, Quests en Settings: LB/LT een tab terug, RB/RT een verder (UIShoulderLeft = LB+LT, UIShoulderRight = RB+RT
## [B]); aan de rand niets (niet rondgaan); de selectie op de tabknop; een analoge trigger telt een keer; vasthouden
## herhaalt niet; Settings niet tijdens het vastleggen van een toets; de Shop heeft geen tabs. Exitcode 0 = PASS.
extends SceneTree

const MENU := "res://scenes/menu/main_menu.tscn"

var _fails := 0


func _initialize() -> void:
	change_scene_to_file(MENU)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		_fails += 1
	print("[pad-tabs] %s %s" % ["ok  " if ok else "FAIL", msg])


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
	_check(InputMap.has_action(&"ui_tab_prev") and InputMap.has_action(&"ui_tab_next"), "acties ui_tab_prev/ui_tab_next bestaan")

	for which in ["unlocks", "quests"]:
		menu.call("_show", which)
		await _frames(5)
		var w: Control = (menu.get("_screens") as Dictionary).get(which)
		await _shoulders(w, which)
		await _press(JOY_BUTTON_B)
		await _frames(4)
		_check(not w.visible, "%s: B dicht" % which)

	menu.call("_show", "settings")
	await _frames(5)
	var st: Control = menu.get("_screen_settings")
	await _shoulders(st, "settings")
	# niet tijdens het vastleggen van een toets (KeyListener.IsListening)
	st.call("select_tab", 2, false)
	await _frames(2)
	var row: Dictionary = st.call("row_of", "keyboard_jump")
	st.call("_begin_listen", row, 0)
	await _frames(1)
	await _press(JOY_BUTTON_RIGHT_SHOULDER)
	var during := int(st.get("current_tab"))
	st.call("_cancel_listen")
	await _frames(1)
	_check(during == 2, "settings: RB tijdens het vastleggen van een toets: tab blijft 2 (%d)" % during)
	await _press(JOY_BUTTON_B)
	await _frames(4)

	# Shop: geen tabs, RB doet niets (en geen fout)
	menu.call("_show", "shop")
	await _frames(5)
	var sh: Control = (menu.get("_screens") as Dictionary).get("shop")
	await _press(JOY_BUTTON_RIGHT_SHOULDER)
	_check(sh.visible and not sh.has_method("select_tab"), "shop: geen tabs, RB doet niets")
	await _press(JOY_BUTTON_B)
	await _frames(4)

	print("[pad-tabs] %s (%d failed)" % ["PASS" if _fails == 0 else "FAIL", _fails])
	quit(0 if _fails == 0 else 1)


## RB, RT, LB, LT; LB aan de rand; RB tot de laatste en nog een keer; analoge trigger; RB vasthouden.
func _shoulders(w: Control, which: String) -> void:
	var tabs: Array = w.get("_tabs")
	var n := tabs.size()
	w.call("select_tab", 0, false)
	await _frames(2)
	await _press(JOY_BUTTON_LEFT_SHOULDER)
	_check(int(w.get("current_tab")) == 0, "%s: tab 1 + LB: blijft op tab 1 (niet rondgaan)" % which)
	await _press(JOY_BUTTON_RIGHT_SHOULDER)
	var t1 := int(w.get("current_tab"))
	await _axis_tap(JOY_AXIS_TRIGGER_RIGHT)
	var t2 := int(w.get("current_tab"))
	await _press(JOY_BUTTON_LEFT_SHOULDER)
	var t3 := int(w.get("current_tab"))
	await _axis_tap(JOY_AXIS_TRIGGER_LEFT)
	var t4 := int(w.get("current_tab"))
	var want := [mini(1, n - 1), mini(2, n - 1), mini(1, n - 1), 0]
	_check([t1, t2, t3, t4] == want, "%s: RB, RT, LB, LT -> %s (verwacht %s)" % [which, [t1, t2, t3, t4], want])
	var b: Variant = (tabs[t4] as Dictionary).get("button")
	_check(b is Control and _focus() == b, "%s: selectie op de tabknop (%s)" % [which, _fname()])
	w.call("select_tab", n - 1, false)
	await _frames(2)
	await _press(JOY_BUTTON_RIGHT_SHOULDER)
	_check(int(w.get("current_tab")) == n - 1, "%s: laatste tab + RB: blijft (%d)" % [which, w.get("current_tab")])
	w.call("select_tab", 0, false)
	await _frames(2)
	for v in [0.3, 0.6, 0.8, 1.0, 0.8, 0.0]:
		_axis(JOY_AXIS_TRIGGER_RIGHT, v)
		await _frames(2)
	_check(int(w.get("current_tab")) == mini(1, n - 1), "%s: analoge RT 0,3..1..0 = een tab" % which)
	w.call("select_tab", 0, false)
	await _frames(2)
	_btn(JOY_BUTTON_RIGHT_SHOULDER, true)
	await _secs(1.0)
	_btn(JOY_BUTTON_RIGHT_SHOULDER, false)
	await _frames(2)
	_check(int(w.get("current_tab")) == mini(1, n - 1), "%s: RB 1 s vasthouden = een tab" % which)


func _focus() -> Control:
	return root.gui_get_focus_owner()


func _fname() -> String:
	var f := root.gui_get_focus_owner()
	return str(f.name) if f else "<geen>"


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _secs(t: float) -> void:
	await create_timer(t, true, false, true).timeout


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


func _axis(ax: JoyAxis, v: float) -> void:
	var ev := InputEventJoypadMotion.new()
	ev.device = 0
	ev.axis = ax
	ev.axis_value = v
	Input.parse_input_event(ev)


func _axis_tap(ax: JoyAxis) -> void:
	_axis(ax, 1.0)
	await _frames(2)
	_axis(ax, 0.0)
	await _frames(2)
