extends SceneTree
## Debug-menu in een lopende run (eigen toevoeging, megakip 19-10 punt t): F9 (of LB+RB+Y) tijdens het spelen opent eerst
## het pauzemenu en dan het debug-menu -> TOEPASSEN: het scenario gaat in de lopende stage, het pauzemenu sluit, de
## meting loopt en de save blijft beschermd. Daarna: het menu is modaal (B sluit alleen het debug-menu, niet de pauze).
##   Godot --headless --path . --fixed-fps 60 --script res://scripts/tools/test_bench_inrun.gd -- --no-save
## (BenchGate.allow_override: het menu mag hier ook zonder Switch of --debug-menu.)
var fails := 0
var results := []


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


func ok(what: String, cond: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if cond else "FAIL", what, detail])
	if not cond:
		fails += 1


func key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = true
	root.push_input(ev)
	var up := InputEventKey.new()
	up.keycode = code
	up.physical_keycode = code
	up.pressed = false
	root.push_input(up)


func _go() -> void:
	var G: Script = load("res://scripts/tools/bench_gate.gd")
	var gate: Node = root.get_node("BenchGate")
	var bench: Node = gate.call("get_bench")
	var run: Node = root.get_node("Run")
	var mt: Node = root.get_node("MyTime")
	var tmp := OS.get_environment("TEMP").replace("\\", "/")
	root.get_node("Progress").set("volatile", false)
	root.get_node("Progress").set("save_dir", tmp + "/mb_bench_test_save2")
	G.set("map_seed", 11)
	G.set("allow_override", true)
	G.set("dir_override", tmp + "/mb_bench_test_save2_bench")
	run.call("start_new_run", "Fox", "MapForest", 0)
	var n := 0
	while n < 60 * 40:
		await process_frame
		n += 1
		var st: Variant = run.get("stage")
		if st is Node and is_instance_valid(st) and st.get("player") != null and bool(st.player.get("playing")) and not st.is_holding():
			break
	var st2: Node = run.get("stage")
	ok("run loopt en de speler speelt", st2 != null and bool(st2.player.get("playing")))
	for i in 30:
		await process_frame
	ok("de run staat nog niet op pauze", not bool(mt.get("paused")))
	# F9 tijdens het spelen: eerst het pauzemenu, dan het debug-menu
	key(KEY_F9)
	await process_frame
	await process_frame
	var m: Variant = bench.get("menu")
	ok("F9 tijdens het spelen opent het debug-menu", m is Node and is_instance_valid(m))
	ok("en de run staat op pauze (pauzemenu)", bool(mt.get("paused")))
	ok("menu weet dat het in een run is", m is Node and bool(m.get("in_run")))
	if m is Node:
		# modaal: B sluit het debug-menu, het pauzemenu blijft open
		key(KEY_ESCAPE)
		await process_frame
		await process_frame
		ok("B sluit alleen het debug-menu", bench.get("menu") == null or not is_instance_valid(bench.get("menu")))
		ok("het pauzemenu (en de pauze) blijft", bool(mt.get("paused")))
		key(KEY_F9)
		await process_frame
		await process_frame
		m = bench.get("menu")
		ok("F9 in het pauzemenu opent het debug-menu weer", m is Node and is_instance_valid(m))
	if m is Node and is_instance_valid(m):
		var s: Dictionary = m.get("scn")
		s.secs = 3.0
		s.warmup = 1.0
		s.window = 3.0
		s.enemies = [{"type": "GoblinWeak", "n": 120}]
		s.weapons = {"Bow": 5}
		s.level = 12
		s.natural = false
		s.out = tmp + "/mb_bench_test_save2_out"
		var done := {"res": null}
		bench.connect("finished", func(r: Dictionary) -> void: done.res = r, CONNECT_ONE_SHOT)
		m.call("_start")
		await process_frame
		ok("TOEPASSEN: pauzemenu dicht en de klok loopt weer", not bool(mt.get("paused")))
		ok("save beschermd tijdens de meting", bool(root.get_node("Progress").get("volatile")))
		var f := 0
		while done.res == null and f < 60 * 60:
			await process_frame
			f += 1
		ok("meting klaar", done.res is Dictionary)
		if done.res is Dictionary:
			var r: Dictionary = done.res
			ok("120 vijanden toegepast in de lopende stage", float(r.enemies_avg) > 90.0, "gem=%.0f" % float(r.enemies_avg))
			ok("wapen Bow toegevoegd (naast het startwapen)", str(r.weapons).contains("Bow5"), str(r.weapons))
			ok("level 12", int(r.level) == 12)
			ok("unlock_all aan tijdens de meting", int(r.get("unlock_all", 0)) == 1)
	G.set("allow_override", false)
	G.set("dir_override", "")
	print("TEST_BENCH_INRUN fails=%d" % fails)
	quit(0 if fails == 0 else 1)
