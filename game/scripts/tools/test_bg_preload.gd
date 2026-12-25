## Headless toets voor het achtergrond-laden in het hoofdmenu (Data, README "Switch: laden", 19-10-2026): het echte
## hoofdmenu, na --start-after s (standaard 4) een run starten (Fox, Forest, tier 1), wachten tot de stage gebouwd is
## en de speler speelt, dan nog 2 s spelen. PASS = de stage is binnen 90 s gebouwd en de speler speelt (geen
## vastlopen); met --wait-bg (eerst wachten tot het achtergrondwerk klaar is, max. 120 s) ook: het werd klaar; met
## --no-preload: het stond uit. SCRIPT ERROR ziet deze toets niet zelf: zoek dat in de uitvoer.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_bg_preload.gd -- --no-save [--start-after 0.1] [--wait-bg] [--no-preload] [--bundles]
## Ook (19-10): Data herkent het hoofdmenu als main_scene een uid:// is, de lijst scripts van de eerste stage bevat geen
## testscripts (test_*.gd, *_test.gd, mappen test en tests), en main_menu.gd zet '[nx] boost 0' (veld _boost_off) pas
## als de menuvensters vooraf gebouwd zijn (_prebuild leeg) of na 10 s echte tijd (main_menu.gd _t0_us, 21-10: niet de
## som van de delta's). En (21-10) met --wait-bg: de item-scripts van Unlocks en de ItemData-lijst zijn vooraf geladen.
## Uitvoer: "[bg-preload] Stage gebouwd X ms" (vergelijk met --no-preload: dat is de tijd zonder achtergrond-laden).
## Exit 0 = PASS, 1 = FAIL. Draait ~10-20 s.
extends SceneTree

const MENU := "res://scenes/menu/main_menu.tscn"

var _after := 4.0
var _fails := 0
var _boost_logged := false


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var i := args.find("--start-after")
	if i >= 0 and i + 1 < args.size():
		_after = float(args[i + 1])
	change_scene_to_file(MENU)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		_fails += 1
	print("[bg-preload] %s %s" % ["ok  " if ok else "FAIL", msg])


## Data: hoofdmenu herkennen (res://-pad en uid://) en geen testscripts in de lijst van de eerste stage.
func _check_data(data: Node) -> void:
	var menu_path: String = current_scene.scene_file_path
	_check(bool(data.call("_is_menu", menu_path)), "Data herkent het hoofdmenu (res://-pad)")
	_check(not bool(data.call("_is_menu", "res://scenes/niet_het_menu.tscn")) and not bool(data.call("_is_menu", "")),
		"Data herkent een andere scène en een lege naam niet als menu")
	var orig_scene: String = data.get("_menu_scene")
	var orig_uid: String = data.get("_menu_uid")
	var id := ResourceUID.create_id()                  # alleen in het geheugen, niets naar schijf
	ResourceUID.add_id(id, menu_path)
	var uid := ResourceUID.id_to_text(id)
	data.call("_set_menu_scene", uid)
	_check(str(data.get("_menu_scene")) == menu_path and str(data.get("_menu_uid")) == uid and bool(data.call("_is_menu", menu_path)),
		"main_scene als %s wordt het menu-pad" % uid)
	data.call("_set_menu_scene", "uid://zzzzzzzzzzzz")  # een uid die niet bestaat: geen menu, geen fout
	_check(str(data.get("_menu_scene")) == "" and not bool(data.call("_is_menu", menu_path)), "een onbekende uid geeft geen menu")
	ResourceUID.remove_id(id)
	data.call("_set_menu_scene", orig_scene if orig_uid == "" else orig_uid)
	_check(bool(data.call("_is_menu", menu_path)), "menu weer hersteld")
	var names := ["test_ui.gd", "fx_test.gd", "res://scripts/fx/fx_test.gd", "formula_test.gd"]
	var ok_names := ["unity_fx.gd", "contest.gd", "latest_fx.gd", "main_menu.gd", "res://scripts/ui/main_menu.gd"]
	var bad := ""
	for n in names:
		if not bool(data.call("is_test_script", n)):
			bad += " " + n
	for n in ok_names:
		if bool(data.call("is_test_script", n)):
			bad += " !" + n
	_check(bad == "", "is_test_script: test_*.gd en *_test.gd wel, andere niet%s" % bad)
	var list := PackedStringArray()
	data.call("_scripts_under", "res://scripts", list)
	var tests := PackedStringArray()
	for p in list:
		var f := p.get_file()
		if f.begins_with("test_") or f.get_basename().ends_with("_test") or p.contains("/test/") or p.contains("/tests/") 				or p.begins_with("res://scripts/tools"):
			tests.append(p)
	_check(list.has("res://scripts/ui/main_menu.gd") and list.size() > 50, "scriptlijst zonder manifest: %d scripts" % list.size())
	# build_bundles._skip_script (lijsten van de opname) en Data._scripts_under zijn dezelfde regel: elk script hetzelfde
	var bb: GDScript = load("res://scripts/tools/build_bundles.gd")
	var all := PackedStringArray()
	_gd_files("res://scripts", all)
	var differ := PackedStringArray()
	for p in all:
		var data_skips: bool = p.begins_with("res://scripts/tools/") or p.contains("/test/") or p.contains("/tests/") or bool(data.call("is_test_script", p))
		if bool(bb.call("_skip_script", p)) != data_skips or (data_skips and list.has(p)) or (not data_skips and not list.has(p)):
			differ.append(p)
	_check(bool(bb.call("_skip_script", "res://scripts/fx/fx_test.gd")) and not bool(bb.call("_skip_script", "res://scripts/fx/unity_fx.gd")),
		"build_bundles slaat fx_test.gd over (test_*.gd en *_test.gd)")
	_check(differ.is_empty(), "build_bundles en Data kiezen dezelfde scripts (%d bekeken)%s" % [all.size(), "" if differ.is_empty() else ": " + ", ".join(differ)])
	_check(tests.is_empty(), "geen testscript in de scriptlijst van de eerste stage%s" % ("" if tests.is_empty() else ": " + ", ".join(tests)))


func _gd_files(dir: String, out: PackedStringArray) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.get_extension() == "gd":
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_gd_files(dir.path_join(d), out)


## Het hoofdmenu zet '[nx] boost 0' (veld _boost_off) pas als _prebuild leeg is of na 10 s. Elk beeld: is hij uit, dan was
## de wachtrij leeg (of 10 s om); is de wachtrij 3 beelden leeg, dan is hij uit. Geeft het aantal beelden met lege wachtrij.
## De tijd is echte tijd sinds het menu, zoals main_menu.gd hem rekent (_t0_us); een ouder menu zonder dat veld: _t.
func _watch_boost(empty_frames: int) -> int:
	var m := current_scene
	if m == null or m.get("_boost_off") == null:
		return empty_frames
	var queue: Array = m.get("_prebuild")
	var off: bool = m.get("_boost_off")
	var t0_us: Variant = m.get("_t0_us")
	var t: float = (Time.get_ticks_usec() - int(t0_us)) / 1000000.0 if t0_us != null and int(t0_us) > 0 else float(m.get("_t"))
	if off and not queue.is_empty() and t < 10.0:
		_check(false, "boost 0 gezet terwijl er nog %d vensterstappen wachten (t=%.1f s)" % [queue.size(), t])
	empty_frames = empty_frames + 1 if queue.is_empty() else 0
	if empty_frames >= 3 and not off:
		_check(false, "wachtrij leeg maar boost 0 niet gezet")
		empty_frames = -1000000
	if off and not _boost_logged:
		_boost_logged = true
		_check(true, "boost 0 gezet na %.1f s, wachtrij %d" % [t, queue.size()])
	return empty_frames


func _run() -> void:
	var data := root.get_node("Data")
	var run := root.get_node("Run")
	var no_pre := "--no-preload" in OS.get_cmdline_user_args()
	for f in 1200:
		await process_frame
		if current_scene != null and current_scene.scene_file_path == MENU:
			break
	if current_scene == null or current_scene.scene_file_path != MENU:
		_check(false, "het hoofdmenu kwam niet")
		_finish()
		return
	_check_data(data)
	var t_menu := Time.get_ticks_msec()
	var empty_frames := 0
	while Time.get_ticks_msec() - t_menu < int(_after * 1000.0):
		await process_frame
		empty_frames = _watch_boost(empty_frames)
	var st: Variant = data.call("preload_state") if data.has_method("preload_state") else {}
	print("[bg-preload] start na %.1f s menu; achtergrond: %s" % [_after, st])
	if "--wait-bg" in OS.get_cmdline_user_args() and not no_pre and st is Dictionary and not (st as Dictionary).is_empty():
		var tw := Time.get_ticks_msec()
		while int(st["state"]) != 3 and Time.get_ticks_msec() - tw < 120000:
			await process_frame
			st = data.call("preload_state")
		_check(int(st["state"]) == 3, "achtergrond-laden klaar na %.1f s menu (%d scripts, bundel %s)" % [
			(Time.get_ticks_msec() - t_menu) / 1000.0, int(st["held"]), str(st["bundle_ready"])])
		# Unlocks: de item-scripts (compileren kostte de eerste beschrijving 195 ms op de pc) en de ItemData-lijst vooraf
		var items := ["res://scripts/progression/item_registry.gd", "res://scripts/progression/items/items_stat.gd",
			"res://scripts/progression/items/items_onhit.gd", "res://scripts/progression/items/items_events.gd"]
		var missing := PackedStringArray()
		for p in items:
			if not ResourceLoader.has_cached(p):
				missing.append(p.get_file())
		_check(missing.is_empty() and bool((st as Dictionary).get("item_data", false)),
			"Unlocks vooraf: item-scripts geladen en ItemData-lijst gevuld%s" % ("" if missing.is_empty() else " (ontbreekt: " + ", ".join(missing) + ")"))
		var uw: GDScript = load("res://scripts/ui/unlocks_window.gd")     # het venster zelf bouwt het menu al vooraf
		var t_desc := Time.get_ticks_usec()
		var desc := str(uw.call("description", data.call("so", "ItemData", "Battery")))
		var desc_ms := (Time.get_ticks_usec() - t_desc) / 1000.0
		print("[bg-preload] eerste item-beschrijving (Unlocks, Battery) %.1f ms" % desc_ms)
		_check(desc != "" and desc_ms < 50.0, "eerste item-beschrijving zonder compileren (%.1f ms)" % desc_ms)
	if no_pre and st is Dictionary and not (st as Dictionary).is_empty():
		_check(int(st["state"]) == 0, "achtergrond-laden staat uit met --no-preload")
	run.set("autotest", true)                # level-up en kisten kiezen zelf (encounter_windows.gd)
	var t_start := Time.get_ticks_msec()
	current_scene.call("_start", "Fox", "MapForest", 0)
	var stage: Node = null
	while Time.get_ticks_msec() - t_start < 90000:
		await process_frame
		var s: Variant = run.get("stage")
		if s is Node and is_instance_valid(s):
			stage = s
			break
	_check(stage != null, "de stage is binnen 90 s gebouwd")
	if stage == null:
		_finish()
		return
	await process_frame                      # _ready is klaar (stage.gd zet build_ms aan het eind)
	var built: Variant = stage.get("build_ms")
	var t_built := Time.get_ticks_msec() - t_start
	var playing := false
	var tp := Time.get_ticks_msec()
	while Time.get_ticks_msec() - tp < 20000:
		await process_frame
		var pl: Variant = stage.get("player") if is_instance_valid(stage) else null
		if pl is Node and is_instance_valid(pl) and bool((pl as Node).get("playing")):
			playing = true
			break
	_check(playing, "de speler speelt")
	var t2 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t2 < 2000:
		await process_frame
	var st2: Variant = data.call("preload_state") if data.has_method("preload_state") else {}
	print("[bg-preload] Stage gebouwd %s ms (van de start tot gebouwd %d ms); achtergrond nu: %s" % [
		str(built) if built != null else "?", t_built, st2])
	_finish()


func _finish() -> void:
	print("[bg-preload] %s start-after=%.1f%s (%d failed)" % ["PASS" if _fails == 0 else "FAIL", _after,
		" no-preload" if "--no-preload" in OS.get_cmdline_user_args() else "", _fails])
	quit(0 if _fails == 0 else 1)
