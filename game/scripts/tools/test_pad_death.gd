## Headless toets voor de Switch-meldingen 3.2 en 3.3 (18-10-2026): de echte dood-flow met de pad.
## Events.game_over(false) -> "you ded" -> [Tier Victory] -> [NEW RECORD] -> statistieken -> zwarte overgang -> menu,
## alles met Input.parse_input_event (zoals de Switch-lader). PASS = het overzicht is precies een keer gebouwd,
## `confirmed` van "you ded" kwam een keer, de focus kwam na de eerste A nooit meer op de "you ded"-knop, Tier Victory
## ligt boven het sterfscherm, en de laatste A brengt het spel naar het hoofdmenu.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_pad_death.gd -- --no-save --case=<naam>
## Namen: plain | record | victory | record_dbl (tweede A 150 ms na de eerste) | victory_dbl (tweede A 1 s na de eerste)
##        | dpad (Tier Victory en NEW RECORD; op elk scherm de D-pad alle kanten op, dan A tot het menu)
## Exit 0 = PASS, 1 = FAIL. Draait ~15 s per naam.
extends SceneTree

const DIRS := [JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]

var ui: Node
var death: Control
var _case := "plain"
var _confirmed := 0
var _stage_ids: Array = []
var _presses := 0
var _fails := 0
var _first_a := false                    # de eerste A op "you ded" is gegeven
var _on_ded_after := 0                   # zo vaak kreeg de "you ded"-knop daarna nog de focus


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--case="):
			_case = a.substr(7)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		_fails += 1
	print("[pad-death] %s %s" % ["ok  " if ok else "FAIL", msg])


func _secs(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000)
	while Time.get_ticks_msec() < end:
		await process_frame
		_note_stage()


func _note_stage() -> void:
	if not is_instance_valid(death):
		return
	var sb: Variant = death.get("_stage_box")
	if sb != null and is_instance_valid(sb):
		var id := (sb as Object).get_instance_id()
		if _stage_ids.is_empty() or _stage_ids.back() != id:
			_stage_ids.append(id)


func _press(b: JoyButton) -> void:
	for pressed in [true, false]:
		var ev := InputEventJoypadButton.new()
		ev.device = 0
		ev.button_index = b
		ev.pressed = pressed
		ev.pressure = 1.0 if pressed else 0.0
		Input.parse_input_event(ev)
		for i in 3:
			await process_frame
			_note_stage()


func _press_a() -> void:
	_presses += 1
	await _press(JOY_BUTTON_A)


## De D-pad alle kanten op (met pauzes langer dan de 0,5 s van het vangnet in pad_ui_actions.gd).
func _wiggle(label: String) -> void:
	for b in DIRS:
		await _secs(0.6)
		await _press(b)
	print("[pad-death] D-pad op %s: focus %s" % [label, _focus_desc()])


func _focus_desc() -> String:
	var f := root.gui_get_focus_owner()
	if f == null:
		return "<niets>"
	var parts := str(f.get_path()).split("/")
	return "/".join(parts.slice(maxi(parts.size() - 3, 0)))


func _focus_in(screen: Control) -> bool:
	var f := root.gui_get_focus_owner()
	return f != null and f.is_visible_in_tree() and screen.is_ancestor_of(f)


## Wacht (max. t s) tot een zichtbare knop onder `screen` de focus heeft.
func _wait_focus_in(screen: Control, t: float) -> bool:
	var end := Time.get_ticks_msec() + int(t * 1000)
	while Time.get_ticks_msec() < end:
		await process_frame
		_note_stage()
		if _focus_in(screen):
			return true
	return false


func _run() -> void:
	var D: GDScript = load("res://scripts/ui/ui_data.gd")
	var K: GDScript = load("res://scripts/ui/ui_kit.gd")
	D.set("fake", {"level": 12, "gold": 428.0, "silver": 69, "kills": 1337, "run_timer": 455.0,
		"weapons": K.call("inventory_entries", {"WeaponFireStaff": 8, "WeaponSword": 3}, "WeaponData"),
		"tomes": K.call("inventory_entries", {"TomeDamage": 4}, "TomeData"),
		"items": K.call("inventory_entries", {"Anvil": 1}, "ItemData")})
	ui = (load("res://scenes/ui/ui.tscn") as PackedScene).instantiate()
	ui.set("_test_mode", true)
	root.add_child(ui)
	death = ui.get("death")
	for i in 3:
		await process_frame
	death.connect("confirmed", func() -> void: _confirmed += 1)
	root.gui_focus_changed.connect(func(c: Control) -> void:
		if _first_a and is_instance_valid(death) and c == death.get("_confirm"):
			_on_ded_after += 1)
	var victory := _case.begins_with("victory") or _case == "dpad"
	var record := _case.begins_with("record") or _case == "dpad"
	if victory:
		ui.set("_tier_victory", true)
	root.get_node("Run").set("in_run", true)
	root.get_node("Events").emit_signal("game_over", false)
	if record:
		ui.set("_new_record", {"new_record": true, "rank": 1, "total": 1})
	# 1. wachten tot CONFIRM van "you ded" zichtbaar is en de focus heeft
	for i in 3000:
		await process_frame
		var c: Control = death.get("_confirm")
		if c and c.visible and c.has_focus():
			break
	await _secs(0.5)
	# Tier Victory moet boven het sterfscherm liggen (volgorde van de kinderen van DeathScreen in het origineel)
	_check((ui.get("victory") as Control).get_index() > death.get_index(), "TierVictoryScreen ligt boven DeathScreen")
	# 2. eerste A op "you ded"; eventueel een tweede A kort daarna
	await _press_a()
	_first_a = true
	if _case == "record_dbl":
		await _secs(0.15)
		await _press_a()
	elif _case == "victory_dbl":
		await _secs(1.0)
		await _press_a()
	elif _case == "dpad":
		await _wiggle("de wachttijd na \"you ded\"")
		var vic: Control = ui.get("victory")
		_check(await _wait_focus_in(vic, 6.0), "Tier Victory: CONFIRM krijgt de focus (%s)" % _focus_desc())
		await _wiggle("Tier Victory")
		_check(_focus_in(vic), "Tier Victory: de focus blijft op dat scherm (%s)" % _focus_desc())
		await _press_a()
		var nr: Control = ui.get("new_record")
		_check(await _wait_focus_in(nr, 3.0), "NEW RECORD: Confirm krijgt de focus (%s)" % _focus_desc())
		await _wiggle("NEW RECORD")
		_check(_focus_in(nr), "NEW RECORD: de focus blijft op dat scherm (%s)" % _focus_desc())
		await _press_a()
		await _secs(1.0)
		await _wiggle("de statistieken")
	# 3. verder A drukken tot het menu er is (wachten op de focus-overdrachten: NEW RECORD 0,5 s, Tier Victory 2,75 s)
	for step in 8:
		await _secs(3.5)
		if current_scene != null:
			break
		await _press_a()
		await _secs(0.3)
		if current_scene != null:
			break
	await _secs(2.0)
	_check(_confirmed == 1, "\"you ded\"-CONFIRM gaf `confirmed` %d keer (verwacht 1)" % _confirmed)
	_check(_stage_ids.size() == 1, "overzicht (Damage/Summary/Quests) %d keer gebouwd (verwacht 1)" % _stage_ids.size())
	_check(_on_ded_after == 0, "na de eerste A kreeg de verborgen \"you ded\"-knop %d keer de focus (verwacht 0)" % _on_ded_after)
	_check(current_scene != null and current_scene.scene_file_path.ends_with("main_menu.tscn"),
		"na de laatste A staat het hoofdmenu er (%d keer A gedrukt)" % _presses)
	print("[pad-death] %s case=%s (%d failed)" % ["PASS" if _fails == 0 else "FAIL", _case, _fails])
	quit(0 if _fails == 0 else 1)
