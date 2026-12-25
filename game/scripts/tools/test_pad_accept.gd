## Headless check for the Switch report "D-pad works in the menus, A does nothing" (17-10-2026).
## Opens the main menu, waits until B_Play has the focus, then sends controller A (JoyButton 0, what the Switch loader
## sends for the Switch A button) as press + release to the viewport, like a real pad. PASS = the character screen
## opened. Also prints which events ui_accept / ui_cancel hold.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_pad_accept.gd -- --no-save
## Exit code 0 = PASS, 1 = FAIL. "--no-save" keeps the run volatile (Progress/Settings never write).
extends SceneTree

const MENU := "res://scenes/menu/main_menu.tscn"
const MAX_WAIT := 600                      # frames to wait for the menu to give B_Play the focus

var _frame := 0
var _pressed_at := -1


func _initialize() -> void:
	for act in [&"ui_accept", &"ui_cancel"]:
		var names := []
		for e in InputMap.action_get_events(act):
			names.append(e.as_text())
		print("[pad-test] %s = %s" % [act, names])
	change_scene_to_file(MENU)


func _process(_delta: float) -> bool:
	_frame += 1
	if _pressed_at < 0:
		var focus := root.gui_get_focus_owner()
		if focus and str(focus.name) == "B_Play":
			print("[pad-test] focus on %s after %d frames; sending JoyButton A" % [focus.get_path(), _frame])
			_send(true)
			_pressed_at = _frame
		elif _frame > MAX_WAIT:
			print("[pad-test] FAIL: B_Play never got the focus (focus = %s)" % [focus])
			quit(1)
		return false
	if _frame == _pressed_at + 1:
		_send(false)
	elif _frame >= _pressed_at + 10:
		var menu := current_scene
		var char_screen: Control = menu.get("_screen_char") if menu else null
		var ok := char_screen != null and char_screen.visible
		print("[pad-test] %s: character screen %s after controller A" % ["PASS" if ok else "FAIL",
			"opened" if ok else "did not open"])
		quit(0 if ok else 1)
	return false


func _send(pressed: bool) -> void:
	var ev := InputEventJoypadButton.new()
	ev.device = 0
	ev.button_index = JOY_BUTTON_A
	ev.pressed = pressed
	ev.pressure = 1.0 if pressed else 0.0
	root.push_input(ev)
