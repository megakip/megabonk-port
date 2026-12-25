## Headless check for the Switch report items 1.2, 1.8 and 1.9 (18-10-2026) in the main menu. The pad goes through
## Input.parse_input_event, like the Switch loader (so Input knows what is held), touch as InputEventScreenTouch.
##  1.9  right on every button of the left list (Settings .. Exit) leaves the list, left on PLAY goes into it,
##       up/down in the list still go to the button above/below.
##  1.2  holding the D-pad (down) or the stick (up) keeps moving: at once, again after 0.4 s, then every 1/16 s
##       (RewiredStandaloneInputModule m_RepeatDelay 0.4, m_InputActionsPerSecond 16); nothing after letting go.
##  1.8  Play -> back three times each with B, Start and a touch tap on the cross, a touch tap on the background in
##       between: the main menu has the focus every time and the D-pad moves it. Focus taken away -> after 0.5 s
##       a D-pad press brings PLAY back.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_pad_nav.gd -- --no-save
## Exit code 0 = PASS, 1 = FAIL. "--no-save" keeps the run volatile (Progress/Settings never write).
extends SceneTree

const MENU := "res://scenes/menu/main_menu.tscn"
const MAIN := "Tabs/Menu/Content/Main"
const LIST := ["B_Settings", "B_Language", "B_Discord", "B_Credits", "B_Exit"]
const CHAR_BACK := "Tabs/Character/W_Character/Header/Header/B_Back"

var _fails := 0
var _changes: Array = []                   # [time s, name] per focus change


func _initialize() -> void:
	root.gui_focus_changed.connect(func(c: Control) -> void:
		_changes.append([Time.get_ticks_usec() / 1000000.0, str(c.name)]))
	change_scene_to_file(MENU)
	_run.call_deferred()


func _run() -> void:
	var menu: Node = null
	for i in 600:
		await process_frame
		var f := root.gui_get_focus_owner()
		if f and str(f.name) == "B_Play":
			menu = current_scene
			break
	if menu == null:
		_check(false, "main menu never gave B_Play the focus")
		quit(1)
		return
	var ui: Dictionary = menu.get("_ui")
	var play: Control = ui[MAIN + "/Buttons/B_Play"]

	# 1.9 -------------------------------------------------------------------------------------------------------------
	for n in LIST:
		var b: Control = ui[MAIN + "/ExtraButtons/" + n]
		b.grab_focus()
		await _press(JOY_BUTTON_DPAD_RIGHT)
		var f := _focus_name()
		_check(f != "" and not (f in LIST), "1.9 right on %s -> %s (out of the list)" % [n, f])
	play.grab_focus()
	await _press(JOY_BUTTON_DPAD_LEFT)
	_check(_focus_name() in LIST, "1.9 left on B_Play -> %s (into the list)" % _focus_name())
	(ui[MAIN + "/ExtraButtons/B_Discord"] as Control).grab_focus()
	await _press(JOY_BUTTON_DPAD_DOWN)
	_check(_focus_name() == "B_Credits", "1.9 down on B_Discord -> %s" % _focus_name())
	await _press(JOY_BUTTON_DPAD_UP)
	await _press(JOY_BUTTON_DPAD_UP)
	_check(_focus_name() == "B_Language", "1.9 up twice from B_Credits -> %s" % _focus_name())

	# 1.2 -------------------------------------------------------------------------------------------------------------
	(ui[MAIN + "/ExtraButtons/B_Settings"] as Control).grab_focus()
	await _frames(2)
	_changes.clear()
	_btn(JOY_BUTTON_DPAD_DOWN, true)
	await _secs(1.0)
	_btn(JOY_BUTTON_DPAD_DOWN, false)
	await _secs(0.3)
	_check_repeat("1.2 D-pad down held 1 s", ["B_Language", "B_Discord", "B_Credits", "B_Exit"])
	_changes.clear()
	_axis(JOY_AXIS_LEFT_Y, -1.0)
	await _secs(1.0)
	_axis(JOY_AXIS_LEFT_Y, 0.0)
	await _secs(0.3)
	_check_repeat("1.2 stick up held 1 s", ["B_Credits", "B_Discord", "B_Language", "B_Settings"])

	# 1.8 -------------------------------------------------------------------------------------------------------------
	for round in 3:
		for how in ["B", "Start", "touch"]:
			play.grab_focus()
			await _press(JOY_BUTTON_A)
			await _frames(5)
			var ch: Control = menu.get("_screen_char")
			if not ch.visible:
				_check(false, "1.8 round %d: A on PLAY did not open the character screen" % round)
				continue
			if how == "B":
				await _press(JOY_BUTTON_B)
			elif how == "Start":
				await _press(JOY_BUTTON_START)
			else:
				var back: Control = (ch.get("_ui") as Dictionary).get(CHAR_BACK)
				await _tap(back)
			await _frames(5)
			var main: Control = menu.get("_screen_main")
			var f := _focus_name()
			var ok := main.visible and f == "B_Play"
			await _tap_at(Vector2(1500, 150))          # background of the main menu (camp), no button
			await _frames(3)
			var after_tap := _focus_name()
			await _press(JOY_BUTTON_DPAD_LEFT)
			var moved := _focus_name()
			_check(ok and after_tap == "B_Play" and moved in LIST,
				"1.8 round %d back with %s: main=%s focus=%s, after background tap=%s, D-pad left -> %s" % [
				round + 1, how, main.visible, f, after_tap, moved])

	# 1.8 fallback: nothing focused -> after 0.5 s a D-pad press selects PLAY (Window.Update)
	root.gui_release_focus()
	await _secs(0.6)
	await _press(JOY_BUTTON_DPAD_DOWN)
	var first := _focus_name()
	await _press(JOY_BUTTON_DPAD_LEFT)
	_check(first == "B_Play" and _focus_name() in LIST,
		"1.8 focus gone: D-pad -> %s, then left -> %s" % [first, _focus_name()])

	print("[pad-nav] %s (%d failed)" % ["PASS" if _fails == 0 else "FAIL", _fails])
	quit(0 if _fails == 0 else 1)


## Moves seen in _changes: the names in order, the second ~0.4 s after the first, the next ~1/16 s later.
func _check_repeat(what: String, want: Array) -> void:
	var names := []
	for c in _changes:
		names.append(c[1])
	var ok := names == want
	var gaps := []
	for i in range(1, _changes.size()):
		gaps.append(snappedf(_changes[i][0] - _changes[i - 1][0], 0.001))
	if ok and gaps.size() >= 2:
		ok = gaps[0] > 0.35 and gaps[0] < 0.5 and gaps[1] > 0.04 and gaps[1] < 0.12
	_check(ok, "%s: %s, gaps %s s" % [what, names, gaps])


func _check(ok: bool, msg: String) -> void:
	if not ok:
		_fails += 1
	print("[pad-nav] %s %s" % ["ok  " if ok else "FAIL", msg])


func _focus_name() -> String:
	var f := root.gui_get_focus_owner()
	return str(f.name) if f else ""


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


func _tap(c: Control) -> void:
	if c == null:
		_check(false, "no control to tap")
		return
	await _tap_at(c.get_global_transform_with_canvas() * (c.size * 0.5))


## A one-finger tap at viewport point `p` (Godot turns it into mouse events, as on the Switch).
func _tap_at(p: Vector2) -> void:
	var w := root.get_final_transform() * p
	for pressed in [true, false]:
		var ev := InputEventScreenTouch.new()
		ev.index = 0
		ev.position = w
		ev.pressed = pressed
		Input.parse_input_event(ev)
		await _frames(2)
