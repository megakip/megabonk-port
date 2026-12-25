## Headless toets voor punt 1.3 van het Switch-rapport (menuklanken buiten Settings): elke menuknop speelt de twee
## klanken van het origineel, UiSelect (Select) bij selecteren en UiClick (Enter5) bij indrukken (MyButton.OnSelect /
## PlaySfx, alle MyButtons hebben customSfx null [B]). Nergens meer de harde MenuClick (0,67 s).
## Getoetst op klanknaam, niet op volume (dat is willekeurig: rand 0,1 en 0,15). Pad via Input.parse_input_event.
##  1  hoofdmenu: D-pad -> Select; A op Language, PLAY, Unlocks, Quests, Shop en Settings -> Enter5.
##  2  pauzemenu (testscène ui.tscn): D-pad -> Select; A op Resume -> Enter5.
##  3  sterfscherm: A op CONFIRM van "you ded" -> Enter5.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_menu_sounds.gd -- --no-save
## Exit 0 = PASS, 1 = FAIL.
extends SceneTree

const MENU := "res://scenes/menu/main_menu.tscn"
const MAIN := "Tabs/Menu/Content/Main"

var _log: Array = []                     # klanknamen sinds de laatste _take()
var _all: Array = []                     # alle klanknamen van de hele toets
var _fails := 0
var _sfx: GDScript


func _initialize() -> void:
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
		_check(false, "hoofdmenu gaf B_Play nooit de focus")
		_end()
		return
	root.get_node("Progress").set("unlock_all", true)    # alle menuknoppen zichtbaar (nieuw profiel)
	menu.call("refresh_meta")
	_sfx = load("res://scripts/audio/sfx.gd")
	_sfx.log_cb = func(path: String, _vol: float, _pitch: float) -> void:
		var n := path.get_file().get_basename().get_slice(" @", 0)
		_log.append(n)
		_all.append(n)
	await _secs(0.5)
	var ui: Dictionary = menu.get("_ui")
	# 1. hoofdmenu
	(ui[MAIN + "/ExtraButtons/B_Settings"] as Control).grab_focus()
	await _secs(0.3)
	_take()
	await _press(JOY_BUTTON_DPAD_DOWN)
	await _secs(0.2)
	_expect("hoofdmenu: D-pad omlaag", "Select")
	await _press(JOY_BUTTON_A)               # B_Language (doet niets)
	await _secs(0.2)
	_expect("hoofdmenu: A op Language", "Enter5")
	(ui[MAIN + "/Buttons/B_Play"] as Control).grab_focus()
	await _secs(0.3)
	_take()
	await _press(JOY_BUTTON_A)
	await _secs(0.3)
	_expect("hoofdmenu: A op PLAY", "Enter5")
	await _press(JOY_BUTTON_B)
	await _secs(0.4)
	for p in ["Buttons/B_Unlocks", "Buttons/B_Quests", "Buttons/B_Shop", "ExtraButtons/B_Settings"]:
		var b: Control = ui.get(MAIN + "/" + p)
		if b == null or not b.is_visible_in_tree():
			_check(false, "knop %s niet zichtbaar" % p)
			continue
		b.grab_focus()
		await _secs(0.3)
		_take()
		await _press(JOY_BUTTON_A)
		await _secs(0.4)
		_expect("hoofdmenu: A op %s" % p.get_slice("/", 1), "Enter5")
		await _press(JOY_BUTTON_B)
		await _secs(0.4)
	# 2. pauzemenu en 3. sterfscherm in de testscène van de UI
	unload_current_scene()
	await _secs(0.3)
	var D: GDScript = load("res://scripts/ui/ui_data.gd")
	var K: GDScript = load("res://scripts/ui/ui_kit.gd")
	D.set("fake", {"level": 12, "gold": 428.0, "silver": 69, "kills": 1337, "run_timer": 455.0,
		"weapons": K.call("inventory_entries", {"WeaponFireStaff": 8}, "WeaponData"), "tomes": [], "items": []})
	var gui: Node = (load("res://scenes/ui/ui.tscn") as PackedScene).instantiate()
	gui.set("_test_mode", true)
	root.add_child(gui)
	await _frames(5)
	root.get_node("Run").set("in_run", true)
	gui.call("toggle_pause_menu")
	await _secs(0.6)
	_take()
	await _press(JOY_BUTTON_DPAD_DOWN)
	await _secs(0.2)
	_expect("pauzemenu: D-pad omlaag", "Select")
	var resume: Control = (gui.get("pause_menu") as Control).get("_btn_resume")
	if resume:
		resume.grab_focus()
	await _secs(0.3)
	_take()
	await _press(JOY_BUTTON_A)
	await _secs(0.3)
	_expect("pauzemenu: A op Resume", "Enter5")
	var death: Control = gui.get("death")
	root.get_node("Events").emit_signal("game_over", false)
	var ok := false
	for i in 3000:
		await process_frame
		var c: Control = death.get("_confirm")
		if c and c.visible and c.has_focus():
			ok = true
			break
	await _secs(0.6)
	_take()
	_check(ok, "sterfscherm: CONFIRM van \"you ded\" heeft de focus")
	await _press(JOY_BUTTON_A)
	await _secs(0.3)
	_expect("sterfscherm: A op CONFIRM", "Enter5")
	_check(not "MenuClick" in _all, "nergens MenuClick (%d klanken gehoord)" % _all.size())
	gui.queue_free()
	_end()


func _end() -> void:
	if _sfx:
		_sfx.log_cb = Callable()             # geen verwijzing naar deze toets meer bij het afsluiten
	print("[menu-sounds] %s (%d failed)" % ["PASS" if _fails == 0 else "FAIL", _fails])
	quit(0 if _fails == 0 else 1)


func _check(ok: bool, msg: String) -> void:
	if not ok:
		_fails += 1
	print("[menu-sounds] %s %s" % ["ok  " if ok else "FAIL", msg])


## De klanken sinds de vorige keer: `want` moet erbij zijn, MenuClick niet.
func _expect(what: String, want: String) -> void:
	var got := _take()
	_check(want in got and not "MenuClick" in got, "%-30s -> %s (verwacht %s)" % [what, got, want])


func _take() -> Array:
	var out := _log.duplicate()
	_log.clear()
	return out


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _secs(t: float) -> void:
	await create_timer(t, true, false, true).timeout


func _press(b: JoyButton) -> void:
	for pressed in [true, false]:
		var ev := InputEventJoypadButton.new()
		ev.device = 0
		ev.button_index = b
		ev.pressed = pressed
		ev.pressure = 1.0 if pressed else 0.0
		Input.parse_input_event(ev)
		await _frames(2)
