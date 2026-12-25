## Headless check of the Switch test report items 1.3 (menu sounds), 1.4 (debug overlay), 1.5 (Unlock everything),
## 1.6 (quick reset on the pad) and 1.10 (no PC window settings). Run it twice: as the Switch and as the PC.
## Switch test 4 (19-10): the hold proof (q) - holding the D-pad on a slider speeds up like MyButtonSetting.Update and at
## the edge plays no sound and saves nothing (own deviation, megakip) - the Debug row (C2) and the pad trigger defaults
## (aim = LT, map_overlay = RT). Only the hold proof: "-- --only=hold".
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . res://scenes/tools/test_switch_settings.tscn -- --low-end
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . res://scenes/tools/test_switch_settings.tscn -- --no-low-end
## Exit code 0 = everything PASS. A scene on the command line keeps Progress and Settings volatile (nothing is written).
extends Node

const SFX := preload("res://scripts/audio/sfx.gd")
const QUALITY := preload("res://scripts/core/quality.gd")
const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")

var _fails := 0
var _log: Array = []


func _ready() -> void:
	_run()


func _ok(what: String, cond: bool, detail := "") -> void:
	print("[switch-test] %s %s%s" % ["PASS" if cond else "FAIL", what, "" if detail == "" else "  (" + detail + ")"])
	if not cond:
		_fails += 1


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _run() -> void:
	var nx := QUALITY.low_end()
	print("[switch-test] mode: %s" % ("Switch (low_end)" if nx else "PC"))
	await _frames(3)
	var only := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.substr(7)
	if only in ["", "sounds"]:
		await _sounds()
	if only in ["", "overlay"]:
		await _overlay()
	if only in ["", "window"]:
		await _window(nx)
	if only in ["", "reset"]:
		await _quick_reset(nx)
	if only in ["", "hold"]:
		await _hold()
	SFX.log_cb = Callable()                  # anders houdt de statische variabele dit script vast bij het afsluiten (crash)
	print("[switch-test] %s" % ("ALL PASS" if _fails == 0 else "%d FAILED" % _fails))
	get_tree().quit(0 if _fails == 0 else 1)


# ---------------------------------------------------------------- 1.3

func _sounds() -> void:
	SFX.ensure(get_tree())
	await _frames(3)
	SFX.log_cb = func(path: String, vol: float, pitch: float) -> void: _log.append([path.get_file(), vol, pitch])
	SFX.ui_select()
	SFX.ui_select()
	await _frames(3)
	_ok("select: one sound, Select at about 0.5", _log.size() == 1 and str(_log[0][0]).begins_with("Select ") and absf(_log[0][1] - 0.5) <= 0.5 * 0.15 + 0.001 \
		and absf(_log[0][2] - 1.0) <= 0.031, str(_log))
	_log.clear()
	await get_tree().create_timer(0.12).timeout
	SFX.ui_select()
	SFX.ui_click()
	await _frames(3)
	_ok("click wins over select in one frame: Enter5 at about 0.75", _log.size() == 1 and str(_log[0][0]).begins_with("Enter5") and absf(_log[0][1] - 0.75) <= 0.75 * 0.1 + 0.001, str(_log))
	_log.clear()
	SFX.ui_select()
	await _frames(3)
	_ok("select right after a click is skipped (0.06 s)", _log.is_empty(), str(_log))
	await get_tree().create_timer(0.12).timeout
	SFX.ui_abort()
	SFX.ui_set_input()
	await _frames(1)
	_ok("abort and set-input: ButtonImpact1 about 0.8, ButtonImpact4 about 0.9",
		_log.size() == 2 and str(_log[0][0]).begins_with("ButtonImpact1") and absf(_log[0][1] - 0.8) <= 0.081 and str(_log[1][0]).begins_with("ButtonImpact4") and absf(_log[1][1] - 0.9) <= 0.091, str(_log))
	_ok("all four on the UI bus", SFX.bus_for("Select") == SFX.bus_for("Enter5") and SFX.bus_for("ButtonImpact1") == SFX.bus_for("ButtonImpact4") \
		and (AudioServer.get_bus_index(&"MbUI") < 0 or SFX.bus_for("Enter5") == &"MbUI"))
	_log.clear()


# ---------------------------------------------------------------- 1.4

func _overlay() -> void:
	var dbg: Node = get_tree().root.get_node_or_null("Settings/DebugOverlay")
	_ok("overlay exists under Settings", dbg != null)
	if dbg == null:
		return
	_ok("overlay hidden and idle by default", not dbg.t_fps.visible and not dbg.t_speed.visible and not dbg.t_ram.visible and not dbg.is_processing())
	Settings.set_value("debug_fps", 1)
	Settings.set_value("debug_speed", 1)
	Settings.set_value("debug_ram", 1)
	_ok("all three lines shown", dbg.t_fps.visible and dbg.t_speed.visible and dbg.t_ram.visible and dbg.is_processing())
	# een stage met een speler die 12,34 m/s loopt
	var gs := GDScript.new()
	gs.source_code = "extends Node\nvar player: Node\nfunc get_speed_horizontal() -> float:\n\treturn 12.34\n"
	gs.reload()
	var stage := Node.new()
	stage.set_script(gs)
	var pl := Node.new()
	pl.set_script(gs)
	stage.set("player", pl)
	Run.stage = stage
	await get_tree().create_timer(0.8).timeout
	var re_fps := RegEx.create_from_string("^FPS: (\\d+)$")
	var m := re_fps.search(dbg.t_fps.text)
	_ok("FPS line: '%s'" % dbg.t_fps.text, m != null and int(m.get_string(1)) > 0)
	_ok("SPD line: '%s'" % dbg.t_speed.text, dbg.t_speed.text == "SPD: 12.3")
	var re_ram := RegEx.create_from_string("^RAM: [\\d,]+ MB \\(\\d+%\\)$")
	_ok("RAM line: '%s' (source %s)" % [dbg.t_ram.text, dbg.ram_source], re_ram.search(dbg.t_ram.text) != null and dbg.ram_source != "")
	Run.stage = null
	await get_tree().create_timer(0.3).timeout
	_ok("SPD without a player: '%s'" % dbg.t_speed.text, dbg.t_speed.text == "SPD: 0")
	# plek: linksonder, 10 van links en 10 van onder (in canvas-eenheden)
	var box: Control = dbg._box
	var rt: Control = dbg._root
	_ok("layout: left 10, bottom 10 (box %s, canvas %s)" % [box.get_rect(), rt.size], is_equal_approx(box.position.x, 10.0) \
		and is_equal_approx(rt.size.y - (box.position.y + box.size.y), 10.0) and dbg.layer > 100)
	Settings.set_value("debug_fps", 0)
	Settings.set_value("debug_speed", 0)
	Settings.set_value("debug_ram", 0)
	_ok("switching off hides the lines and stops the overlay", not dbg.t_fps.visible and not dbg.t_ram.visible and not dbg.is_processing())
	stage.free()
	pl.free()


# ---------------------------------------------------------------- 1.5 en 1.10, 1.3 in het scherm

func _row_text(win: Control, name: String) -> String:
	var row: Dictionary = win.call("row_of", name)
	if row.is_empty():
		return "<no row>"
	var c: Control = (row.made as Dictionary).get("Content/Left/Text (TMP)")
	var l := UNITY_UI.label_in(c) if c else null
	if l == null:
		return ""
	return (l as Label).text if l is Label else (l as RichTextLabel).get_parsed_text()


func _accept() -> InputEventAction:
	var ev := InputEventAction.new()
	ev.action = &"ui_accept"
	ev.pressed = true
	return ev


func _window(nx: bool) -> void:
	var win: Control = load("res://scripts/ui/settings_window.gd").new()
	win.call("setup", "menu")
	get_tree().root.add_child(win)
	await _frames(2)
	win.call("open", 1)
	await _frames(2)
	var video_hidden: bool = win.call("row_of", "fullscreen_mode").is_empty() and win.call("row_of", "resolution").is_empty() and win.call("row_of", "target_monitor").is_empty()
	var video_kept: bool = not win.call("row_of", "vsync").is_empty() and not win.call("row_of", "fps_limit").is_empty() and not win.call("row_of", "fov").is_empty()
	_ok("1.10 Video tab: window rows %s, vsync/fps/fov kept" % ("hidden" if nx else "shown"), video_hidden == nx and video_kept)
	# 1.6 de tekst bij Quick Reset
	win.call("select_tab", 0)
	await _frames(1)
	Settings.set_value("show_advanced_settings", 1)
	await _frames(1)
	var qr := _row_text(win, "quick_reset")
	var sq := _row_text(win, "super_quick_resets")
	_ok("1.6 Quick Reset text: '%s' / '%s'" % [qr, sq], (qr.contains("(hold Minus)") and sq.contains("(hold Minus)")) == nx and qr.begins_with("Quick Reset"))
	# A op een schuif: op de Switch geen typveld
	var rd: Dictionary = win.call("row_of", "input_delay")
	win.call("_on_row_input", _accept(), rd)
	var typing: bool = win.get("_edit") != null
	_ok("A on a slider: %s" % ("nothing on the Switch" if nx else "typing field opens"), typing == (not nx))
	if typing:
		win.call("_end_edit", false)
	# 1.5 Unlock everything
	win.call("select_tab", 5)
	await _frames(1)
	var ur: Dictionary = win.call("row_of", "unlock_all")
	_ok("1.5 Other tab: Unlock everything row %s" % ("present" if nx else "absent (PC shows the original)"), ur.is_empty() == (not nx))
	var sync_row: Dictionary = win.call("row_of", "sync")
	_ok("Other tab: 'Use Steam Achievements to recover lost progress' row %s" % ("absent (no Steam on the Switch)" if nx else "present (PC shows the original)"),
		sync_row.is_empty() == nx)
	var gate: Node = get_tree().root.get_node_or_null("BenchGate")
	var want_debug := (nx or "--debug-menu" in OS.get_cmdline_user_args()) and gate != null and gate.has_method("open_menu")
	_ok("C2 Other tab: Debug row %s (BenchGate %s)" % ["present" if want_debug else "absent", "there" if gate else "missing"],
		win.call("row_of", "debug_menu").is_empty() == (not want_debug))
	if gate == null:
		# met een nep-BenchGate (zelfde naam, open_menu): de rij staat er op de Switch en A roept open_menu aan
		var gs := GDScript.new()
		gs.source_code = "extends Node\nvar opened := 0\nfunc open_menu() -> void:\n\topened += 1\n"
		gs.reload()
		var fake := Node.new()
		fake.set_script(gs)
		fake.name = "BenchGate"
		get_tree().root.add_child(fake)
		win.call("select_tab", 4)
		win.call("select_tab", 5)
		await _frames(1)
		var dr: Dictionary = win.call("row_of", "debug_menu")
		var want2 := nx or "--debug-menu" in OS.get_cmdline_user_args()
		if not dr.is_empty():
			win.call("_on_row_input", _accept(), dr)
		_ok("C2 with a BenchGate: Debug row %s, A -> open_menu (%d), text '%s'" % ["present" if want2 else "absent", int(fake.get("opened")),
			_row_text(win, "debug_menu")], dr.is_empty() == (not want2) and int(fake.get("opened")) == (1 if want2 else 0)
			and (not want2 or _row_text(win, "debug_menu") == "Debug"))
		get_tree().root.remove_child(fake)
		fake.free()
		win.call("select_tab", 4)
		win.call("select_tab", 5)
		await _frames(1)
		ur = win.call("row_of", "unlock_all")       # de rijen zijn opnieuw gebouwd
	if nx:
		_ok("1.5 row text: '%s'" % _row_text(win, "unlock_all"), _row_text(win, "unlock_all") == "Unlock everything (characters, items, maps, shop): Off")
		win.call("_on_row_input", _accept(), ur)
		await _frames(1)
		Progress.volatile = false            # zoals test_ui: de testmodus negeert de instelling
		var on: bool = Progress.unlock_all and Progress.tier_selectable("MapForest", 2) and Progress.menu_unlocked("Shop") \
			and Progress.is_unlocked(Data.so("CharacterData", "Megachad"))
		Progress.volatile = true
		_ok("1.5 A toggles it on: setting 1, text '%s', content open" % _row_text(win, "unlock_all"),
			int(Settings.get_value("unlock_all")) == 1 and _row_text(win, "unlock_all").ends_with(": On") and on)
		win.call("_on_row_input", _accept(), ur)
		Progress.volatile = false
		var off: bool = not Progress.unlock_all and not Progress.menu_unlocked("Shop")
		Progress.volatile = true
		_ok("1.5 A again: off and back to the saved progress", int(Settings.get_value("unlock_all")) == 0 and off)
	# Mods (eigen toevoeging, megakips wens): de zevende tab, op de Switch en op de pc; de zes tabs van het origineel blijven
	var mtabs: Array = win.get("_tabs")
	win.call("select_tab", mtabs.size() - 1)
	await _frames(1)
	var mkinds: Array = (win.call("rows") as Array).map(func(r: Dictionary) -> String: return str(r.kind))
	_ok("Mods tab (own addition): tab %d, rows %s" % [mtabs.size(), str(mkinds)], mtabs.size() == Settings.TABS.size() + 1
		and bool((mtabs.back() as Dictionary).get("mods", false)) and not mkinds.is_empty() and mkinds[0] == "header"
		and ("mod" in mkinds or "mod_info" in mkinds))
	win.call("select_tab", 5)
	await _frames(1)
	Settings.set_value("show_advanced_settings", 0)
	# 1.3 geluiden in het scherm
	_log.clear()
	await get_tree().create_timer(0.12).timeout
	win.call("select_tab", 0, true)           # een tabknop ingedrukt
	await _frames(3)
	_ok("tab press: Enter5", _log.size() == 1 and str(_log[0][0]).begins_with("Enter5"), str(_log))
	_log.clear()
	await get_tree().create_timer(0.12).timeout
	var row0: Dictionary = (win.call("rows") as Array)[0]
	win.call("_on_row_focus", row0)           # selectie naar een rij
	await _frames(3)
	_ok("row selected: Select", _log.size() == 1 and str(_log[0][0]).begins_with("Select "), str(_log))
	_log.clear()
	await get_tree().create_timer(0.12).timeout
	var cs: Dictionary = win.call("row_of", "camera_shake")
	win.call("_step", cs, -1)                 # een keuze een stap
	await _frames(3)
	_ok("option step: Select", _log.size() == 1 and str(_log[0][0]).begins_with("Select "), str(_log))
	Settings.set_value("camera_shake", 1)
	win.queue_free()
	await _frames(2)


# ---------------------------------------------------------------- 1.6

func _quick_reset(nx: bool) -> void:
	var has_back := false
	for e in InputMap.action_get_events("quick_reset"):
		if e is InputEventJoypadButton and (e as InputEventJoypadButton).button_index == JOY_BUTTON_BACK:
			has_back = true
	_ok("quick_reset has the pad button Back/Minus by default", has_back)
	var ev := InputEventJoypadButton.new()
	ev.device = 0
	ev.button_index = JOY_BUTTON_BACK
	ev.pressed = true
	Input.parse_input_event(ev)
	await _frames(2)
	var held := Input.is_action_pressed("quick_reset")
	var rel := InputEventJoypadButton.new()
	rel.device = 0
	rel.button_index = JOY_BUTTON_BACK
	rel.pressed = false
	Input.parse_input_event(rel)
	await _frames(2)
	_ok("pad Back/Minus held = action quick_reset held, released = gone", held and not Input.is_action_pressed("quick_reset"))
	var other := InputEventJoypadButton.new()
	other.button_index = JOY_BUTTON_Y
	_ok("no other action uses Back/Minus", _actions_with(JOY_BUTTON_BACK) == ["quick_reset"], str(_actions_with(JOY_BUTTON_BACK)))
	Settings.reset_controls()
	var still := false
	for e in InputMap.action_get_events("quick_reset"):
		still = still or (e is InputEventJoypadButton and (e as InputEventJoypadButton).button_index == JOY_BUTTON_BACK)
	_ok("Reset Controls keeps the default pad button", still)
	_ok("hint text: '%s'" % Settings.quick_reset_hint(), (Settings.quick_reset_hint() == " (hold Minus)") == nx)
	var win: Control = load("res://scripts/ui/settings_window.gd").new()
	win.call("setup", "menu")
	get_tree().root.add_child(win)
	await _frames(2)
	_ok("Controls tab glyph for Back/Minus exists", win.call("_glyph_for", rel) != null)
	# C5: Aim = LT (element 11) en MapOverlay = RT (element 13) als as, drempel 0,5 [B]; glyphs left/right_trigger
	var aim_lt := _has_trigger("aim", JOY_AXIS_TRIGGER_LEFT)
	var map_rt := _has_trigger("map_overlay", JOY_AXIS_TRIGGER_RIGHT)
	var lt := InputEventJoypadMotion.new()
	lt.axis = JOY_AXIS_TRIGGER_LEFT
	lt.axis_value = 1.0
	_ok("pad defaults: aim = LT axis, map_overlay = RT axis (deadzone %.2f / %.2f), LT glyph" % [InputMap.action_get_deadzone("aim"),
		InputMap.action_get_deadzone("map_overlay")], aim_lt and map_rt and is_equal_approx(InputMap.action_get_deadzone("aim"), 0.5)
		and win.call("_glyph_for", lt) != null and Settings.binding_events("controller_aim").any(func(e: InputEvent) -> bool: return e is InputEventJoypadMotion))
	win.queue_free()
	await _frames(1)


func _has_trigger(act: String, axis: JoyAxis) -> bool:
	for e in InputMap.action_get_events(act):
		if e is InputEventJoypadMotion and (e as InputEventJoypadMotion).axis == axis and (e as InputEventJoypadMotion).axis_value > 0.0:
			return true
	return false


# ---------------------------------------------------------------- q: vasthouden (Switch-test 4)

func _pad(button: JoyButton, pressed: bool) -> void:
	var ev := InputEventJoypadButton.new()
	ev.device = 0
	ev.button_index = button
	ev.pressed = pressed
	ev.pressure = 1.0 if pressed else 0.0
	Input.parse_input_event(ev)


static func _now() -> float:
	return Time.get_ticks_usec() / 1000000.0


## MyButtonSetting.Update [B]: D-pad links vasthouden op Particle Opacity (1,0): eerste stap meteen, dan 0,3 s, 0,18 s,
## 0,108 s ... (x 0,6, min 0,01), stap x 1,015 per stap; 1,0 -> 0 veel sneller dan de oude 7,2 s. Aan de rand (eigen
## afwijking, megakip): 0 klanken, 0 opslagen, geen setting_changed; tijdens vasthouden hoogstens elke 0,25 s opslaan.
func _hold() -> void:
	SFX.ensure(get_tree())
	SFX.log_cb = func(path: String, vol: float, pitch: float) -> void: _log.append([path.get_file(), vol, pitch])
	var win: Control = load("res://scripts/ui/settings_window.gd").new()
	win.call("setup", "menu")
	get_tree().root.add_child(win)
	await _frames(2)
	win.call("open", 0)
	await _frames(2)
	var row: Dictionary = {}
	for i in (win.get("_tabs") as Array).size():
		win.call("select_tab", i, false)
		await _frames(1)
		row = win.call("row_of", "particle_opacity")
		if not row.is_empty():
			break
	if row.is_empty():
		_ok("hold: row particle_opacity found", false)
		win.queue_free()
		return
	Settings.set_value("particle_opacity", 1.0)
	(row.root as Control).grab_focus()
	await get_tree().create_timer(0.35, true, false, true).timeout     # canUseHorizontalTime 0,2 s
	var changes: Array = []
	var cb := func(n: String, v: Variant, _o: Variant) -> void:
		if n == "particle_opacity":
			changes.append([_now(), float(v)])
	Settings.setting_changed.connect(cb)
	_log.clear()
	var saves0: int = Settings.save_count
	var t0 := _now()
	_pad(JOY_BUTTON_DPAD_LEFT, true)
	var t_zero := -1.0
	while _now() - t0 < 6.0:
		await get_tree().process_frame
		if float(Settings.get_value("particle_opacity")) <= 0.0:
			t_zero = _now() - t0
			break
	var steps := changes.size()
	var sounds := _log.size()
	var saves_hold: int = Settings.save_count - saves0
	var gaps: Array = []
	for i in range(1, mini(changes.size(), 5)):
		gaps.append(snappedf(changes[i][0] - changes[i - 1][0], 0.001))
	# rand: nog even laten uitlopen (een uitgestelde opslag van de laatste stap), dan 1 s vasthouden op 0
	await get_tree().create_timer(0.35, true, false, true).timeout
	_log.clear()
	var saves_edge0: int = Settings.save_count
	var changes_edge0 := changes.size()
	await get_tree().create_timer(1.0, true, false, true).timeout
	var edge_sounds := _log.size()
	var edge_saves: int = Settings.save_count - saves_edge0
	var edge_changes := changes.size() - changes_edge0
	_pad(JOY_BUTTON_DPAD_LEFT, false)
	await _frames(3)
	Settings.setting_changed.disconnect(cb)
	var accel := gaps.size() >= 3 and absf(float(gaps[0]) - 0.3) < 0.08 and float(gaps[1]) < float(gaps[0]) and float(gaps[2]) < float(gaps[1])
	_ok("q hold left 1.0 -> 0: %d steps in %.2f s (was 7.2 s), first gaps %s s (0.3, 0.18, 0.108 ...)" % [steps, t_zero, gaps],
		t_zero > 0.0 and t_zero < 3.0 and accel)
	_ok("q hold: sounds while stepping %d, saves while holding %d (at most every 0.25 s)" % [sounds, saves_hold],
		sounds > 0 and saves_hold >= 1 and saves_hold <= ceili(t_zero / 0.25) + 2)
	_ok("q edge (own deviation): 0 sounds, 0 saves, 0 changes while held at 0 (%d, %d, %d)" % [edge_sounds, edge_saves, edge_changes],
		edge_sounds == 0 and edge_saves == 0 and edge_changes == 0)
	# keuze (enum) aan de rand: Camera Shake staat op On (1); rechts vasthouden = stil, niets bewaard
	var tab_game := 0
	win.call("select_tab", tab_game, false)
	await _frames(1)
	Settings.set_value("camera_shake", 1)
	var cs: Dictionary = win.call("row_of", "camera_shake")
	(cs.root as Control).grab_focus()
	await get_tree().create_timer(0.35, true, false, true).timeout
	_log.clear()
	var s0: int = Settings.save_count
	_pad(JOY_BUTTON_DPAD_RIGHT, true)
	await get_tree().create_timer(0.8, true, false, true).timeout
	_pad(JOY_BUTTON_DPAD_RIGHT, false)
	await _frames(3)
	_ok("q enum at the edge (Camera Shake On, right held 0.8 s): %d sounds, %d saves" % [_log.size(), Settings.save_count - s0],
		_log.is_empty() and Settings.save_count == s0 and int(Settings.get_value("camera_shake")) == 1)
	Settings.set_value("particle_opacity", 1.0)
	win.queue_free()
	await _frames(2)


func _actions_with(button: JoyButton) -> Array:
	var out := []
	for act in InputMap.get_actions():
		if str(act).begins_with("ui_") or str(act).begins_with("spatial_editor"):
			continue
		for e in InputMap.action_get_events(act):
			if e is InputEventJoypadButton and (e as InputEventJoypadButton).button_index == button:
				out.append(str(act))
	return out
