extends SceneTree
## Debug-run (eigen toevoeging, megakip 24-10): Instellingen > Other > "Debug-run: stage N" start een run vanaf die stage met
## een sterke start (Bench.PLAY_LOADOUTS). megakip speelt zelf: geen bot, geen meting, gewone vijanden, god-modus; de save
## blijft zoals hij was en terug in het menu laat de Bench alles los.
##   Godot --headless --path . --fixed-fps 60 --script res://scripts/tools/test_debug_run.gd -- --no-save
var fails := 0


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


func ok(what: String, cond: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if cond else "FAIL", what, detail])
	if not cond:
		fails += 1


func _wait(cond: Callable, max_frames: int) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await process_frame
	return bool(cond.call())


func _go() -> void:
	var G: Script = load("res://scripts/tools/bench_gate.gd")
	var gate: Node = root.get_node("BenchGate")
	var bench: Node = gate.call("get_bench")
	var run: Node = root.get_node("Run")
	var prog: Node = root.get_node("Progress")
	var tmp := OS.get_environment("TEMP").replace("\\", "/")
	prog.set("volatile", false)
	prog.set("save_dir", tmp + "/mb_debug_run_test_save")
	G.set("allow_override", true)
	G.set("dir_override", tmp + "/mb_debug_run_test_bench")
	# map_progress() maakt bij het eerste lezen een lege regel voor de kaart (het menu leest hem altijd); die hoort niet bij de run
	prog.call("map_progress", "Forest")
	var snap_prog := _norm(prog.get("progression"))
	var snap_stats := _norm(prog.get("stats"))
	run.set("character", "Fox")
	for stage in [1, "final"]:
		gate.call("start_debug_run", stage)
		var started: bool = await _wait(func() -> bool: return int(bench.get("_state")) == 5, 60 * 60)
		ok("stage %s: de run is opgebouwd (Bench-stand 5, geen meting)" % str(stage), started)
		if not started:
			continue
		var scn: Dictionary = bench.get("scn")
		var inv: Node = run.get("inventory")
		var want_idx := 2 if str(stage) == "final" else int(stage)
		ok("stage %s: stage-index %d" % [str(stage), want_idx], int(run.get("stage_index")) == want_idx, "(is %d)" % int(run.get("stage_index")))
		ok("stage %s: geen bot, geen XP-blokkade, god-modus, gewone vijanden" % str(stage),
			str(scn.bot) == "still" and not bool(scn.block_xp) and bool(scn.god) and bool(scn.natural) and not bool(scn.hold)
			and not Input.is_action_pressed("move_forward"))
		var wt := str(bench.call("_weapon_text", inv))
		ok("stage %s: uitrusting (level %d, wapens %s)" % [str(stage), int(inv.get("level")), wt],
			int(inv.get("level")) == int(scn.level) and wt.contains("Bow") and wt.contains("FireStaff"))
		ok("stage %s: save beschermd" % str(stage), bool(prog.get("volatile")))
		for i in 60 * 6:
			await process_frame
		var em: Node = (run.get("stage") as Node).get("enemies") if run.get("stage") != null else null
		ok("stage %s: vijanden komen vanzelf" % str(stage), em != null and int(em.call("alive_count")) > 0,
			"(%d)" % (int(em.call("alive_count")) if em != null else -1))
		run.call("go_to_menu")
		var back: bool = await _wait(func() -> bool: return run.get("stage") == null and not bool(run.get("in_run")), 60 * 30)
		for i in 10:
			await process_frame
		ok("stage %s: terug in het menu, de Bench stuurt niet meer en de save is vrij" % str(stage),
			back and int(bench.get("_state")) == 0 and not bool(prog.get("volatile")))
	var same_prog := _norm(prog.get("progression")) == snap_prog
	var same_stats := _norm(prog.get("stats")) == snap_stats
	if not same_prog or not same_stats:
		_diff("progression", JSON.parse_string(snap_prog), prog.get("progression"))
		_diff("stats", JSON.parse_string(snap_stats), prog.get("stats"))
	ok("de echte voortgang is niet veranderd", same_prog and same_stats)
	print("DEBUGRUN %s (%d fout)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)


func _diff(what: String, a: Variant, b: Variant) -> void:
	if not (a is Dictionary and b is Dictionary):
		print("  verschil %s: %s -> %s" % [what, str(a).left(200), str(b).left(200)])
		return
	for k in a:
		if not b.has(k):
			print("  %s.%s weg" % [what, k])
		elif JSON.stringify(a[k], "", true) != JSON.stringify(b[k], "", true):
			print("  %s.%s: %s -> %s" % [what, k, JSON.stringify(a[k]).left(200), JSON.stringify(b[k]).left(200)])
	for k in b:
		if not a.has(k):
			print("  %s.%s nieuw: %s" % [what, k, JSON.stringify(b[k]).left(200)])


## Zelfde tekst voor 0 en 0.0 (JSON kent geen verschil; de save schrijft ze ook gelijk).
func _norm(v: Variant) -> String:
	return JSON.stringify(JSON.parse_string(JSON.stringify(v)), "", true)
