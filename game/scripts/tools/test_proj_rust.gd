extends SceneTree
## R1/R2 (Switch-test 6, Rust-kern versie 5): de scan-cache van Combat, de stap van rechte projectielen en de doelkeuze in de
## kern, naast GDScript. Headless, vanuit game/:
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --fixed-fps 60 --script res://scripts/tools/test_proj_rust.gd -- --no-save
## 1. welke klassen hun stap in de kern mogen doen (ProjectileBase.CLS_RS_BASE / CLS_RS_ANY) en welke in GDScript blijven;
## 2. drie korte Bench-scenario's (alleswapens: alle wapens; wapens: Bone, Revolver, FireStaff, Sword; stage3_kluit: een kluit)
##    met elke vraag aan de kern ook in GDScript, zoals `-- --rs-proj-check` (Combat.rpc_*): elke soort vraag (scan, scan_any,
##    projectiel-stap, doelkeuze) komt voor en geeft 0 verschillen, en de kern was aangehaakt;
## 3. de cache gaat mee bij af- en aanhaken (Combat.rs_detach / rs_attach): een vraag vlak na het wisselen geeft de onthouden lijst;
## 4. met een kern van versie 4 (oude dll): de kern haakt niet aan (alles in GDScript) en deel 2 en 3 vallen weg (SKIP).
## De save is beschermd zoals in test_bench (eigen map, de Bench zet Progress.volatile). Exitcode 0 = alles PASS.
## Let op: geen klassenamen van het spel (Combat, ProjectileBase, Run, ...) in dit script: met --script worden ze dan gecompileerd
## vóór de autoloads bestaan en blijven ze kapot (MyTime onbekend). Alles via load() en get/set/call.

var passed := 0
var failed := 0
var C: Script = null          # res://scripts/combat/combat.gd (Combat)
const CLS_RS_BASE := 4        # ProjectileBase.CLS_RS_BASE
const CLS_RS_ANY := 8         # ProjectileBase.CLS_RS_ANY


func check(name_: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name_, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


func _kind(cls: Variant) -> int:
	var p: Node = cls.new()
	var f: int = p.call("_class_flags")
	p.free()
	if f & CLS_RS_BASE:
		return 0
	if f & CLS_RS_ANY:
		return 1
	return -1


func _go() -> void:
	C = load("res://scripts/combat/combat.gd")
	# ---- 1. klassen
	var basic: Dictionary = (load("res://scripts/combat/projectiles/basic.gd") as GDScript).get_script_constant_map()
	var special: Dictionary = (load("res://scripts/combat/projectiles/special.gd") as GDScript).get_script_constant_map()
	var melee: Dictionary = (load("res://scripts/combat/projectiles/melee.gd") as GDScript).get_script_constant_map()
	var want := {"Basic": [basic, 0], "Bone": [basic, 0], "Revolver": [basic, 0], "Exploding": [basic, 1], "Dice": [basic, 1],
		"Arrow": [special, 0], "Rocket": [special, -1], "Axe": [special, -1], "Banana": [special, -1], "Bluetooth": [special, -1],
		"Whirlwind": [special, -1], "Zone": [melee, -1], "Melee": [melee, -1]}
	for nm in want:
		var src: Dictionary = want[nm][0]
		if not src.has(nm):
			check("klasse %s bestaat" % nm, false)
			continue
		var k := _kind(src[nm])
		check("klasse %s: stap %s" % [nm, ["in GDScript", "in de kern (ProjectileBase-treffer)", "in de kern (eerste uit de overlap)"][int(want[nm][1]) + 1]],
			k == int(want[nm][1]), "kreeg %d" % k)

	var v5 := false
	if ClassDB.class_exists("MbEnemyCore"):
		var core: Object = ClassDB.instantiate("MbEnemyCore")
		v5 = int(core.call("version")) >= 5 and core.has_method("proj_step")
	print("kern: %s" % ("versie 5 (scan, proj_step, pick)" if v5 else "geen versie 5: alles in GDScript"))

	# ---- 2. Bench-scenario's met de vergelijking aan
	var gate: Node = root.get_node_or_null("BenchGate")
	var bench: Node = gate.call("get_bench") if gate else null
	check("Bench bereikbaar (BenchGate.get_bench)", bench != null)
	if bench == null:
		_end()
		return
	var B: Script = load("res://scripts/tools/bench.gd")
	var prog: Node = root.get_node("Progress")
	var scratch := OS.get_environment("TEMP").replace("\\", "/") + "/mb_proj_rust_test_save"
	if DirAccess.dir_exists_absolute(scratch):
		for f in DirAccess.get_files_at(scratch):
			DirAccess.remove_absolute(scratch + "/" + f)
	var GT: Script = load("res://scripts/tools/bench_gate.gd")
	GT.set("dir_override", scratch + "_bench")
	prog.set("save_dir", scratch)
	C.set("_rpc", 1 if v5 else 0)
	C.set("rpc_n", PackedInt64Array([0, 0, 0, 0]))
	C.set("rpc_bad", PackedInt64Array([0, 0, 0, 0]))
	var specs: Array = []
	for id in ["alleswapens", "wapens", "stage3_kluit"]:
		var s: Dictionary = B.call("make_scenario", id)
		s.secs = 4.0
		s.warmup = 2.0
		s.window = 2.0
		s.quit = false
		s.census = false
		s.out = scratch + "_out"
		specs.append(s)
	var got: Array = []
	var cb := func(r: Dictionary) -> void: got.append(r)
	bench.connect("finished", cb)
	bench.call("start_queue", specs)
	var frames := 0
	var seen := false
	while got.size() < specs.size() and frames < 60 * 240:
		await process_frame
		frames += 1
		if C.get("_rsc") != null:
			seen = true
	bench.disconnect("finished", cb)
	check("Bench: %d scenario's klaar" % specs.size(), got.size() == specs.size(), "na %d beelden" % frames)
	if v5:
		check("kern aangehaakt tijdens de run (Combat._rsc)", seen)
		var rn: PackedInt64Array = C.get("rpc_n")
		var rb: PackedInt64Array = C.get("rpc_bad")
		var names: Array = C.get_script_constant_map()["RPC_NAMES"]
		for k in 4:
			check("vergelijking %s: vragen gesteld" % names[k], rn[k] > 0, "%d" % rn[k])
			check("vergelijking %s: 0 verschillen" % names[k], rb[k] == 0, "%d van %d" % [rb[k], rn[k]])
	else:
		check("zonder versie 5 haakt de kern niet aan (GDScript)", not seen)
		print("SKIP  vergelijking en cache-overdracht (geen kern van versie 5)")

	# ---- 3. de cache bij af- en aanhaken (de stage van het laatste scenario staat er nog)
	var em: Node = C.call("enemies")
	var core2: Object = C.get("_rsc")
	if v5 and em != null and core2 != null and em == C.get("_rsc_em"):
		var stg: Node = root.get_node("Run").get("stage")
		var pl: Node = stg.get("player") if stg else null
		var c: Vector3 = (pl as Node3D).global_position if pl is Node3D else Vector3.ZERO
		core2.call("scan_cache_set", false, Vector3.ZERO, 0.0, 0.0, PackedInt32Array())
		var q1: PackedInt32Array = C.call("scan", c, 6.37)                       # geen cache: een echte vraag, onthouden in de kern
		var fresh: PackedInt32Array = em.call("_gd_query_sphere", c, 6.37)
		check("cache: eerste vraag = query_sphere van GDScript", q1 == fresh, "%d ids" % q1.size())
		C.call("rs_detach", em)
		check("cache: na afhaken rekent GDScript (Combat._rsc null)", C.get("_rsc") == null)
		var q2: PackedInt32Array = C.call("scan", c + Vector3(0.5, 0.0, 0.0), 6.6)   # binnen 2 m, dezelfde tijd, bereik ±1: de onthouden lijst
		check("cache: na afhaken dezelfde lijst (GDScript nam de cache over)", q2 == q1, "%d / %d" % [q2.size(), q1.size()])
		C.call("rs_attach", em, core2)
		var q3: PackedInt32Array = C.call("scan", c + Vector3(0.0, 0.0, 0.5), 6.1)
		check("cache: na aanhaken dezelfde lijst (de kern nam de cache over)", q3 == q1, "%d / %d" % [q3.size(), q1.size()])
		var st: Array = core2.call("scan_cache_get")
		check("cache: de kern onthoudt plek en bereik van de eerste vraag", bool(st[0]) and (st[1] as Vector3) == c
			and is_equal_approx(float(st[3]), 6.37))
		var c2 := c + Vector3(2.5, 0.0, 0.0)                    # verder dan 2 m: een nieuwe vraag
		var far: PackedInt32Array = C.call("scan", c2, 6.37)
		var fresh2: PackedInt32Array = em.call("_gd_query_sphere", c2, 6.37)
		check("cache: verder dan 2 m een nieuwe vraag", far == fresh2, "%d ids" % far.size())
		var any_k: bool = C.call("scan_any", c2, 6.5)
		check("scan_any: gelijk aan not scan().is_empty()", any_k == not fresh2.is_empty())
	elif v5:
		check("cache-overdracht: stage en kern nog aanwezig na de Bench", false)
	_end()


func _end() -> void:
	var run: Node = root.get_node_or_null("Run")
	if run and run.get("stage") != null:
		run.call("back_to_menu")
		var n := 0
		var prog: Node = root.get_node("Progress")
		while bool(prog.get("volatile")) and n < 240:
			await process_frame
			n += 1
	(load("res://scripts/tools/bench_gate.gd") as Script).set("dir_override", "")
	if C != null:
		C.set("_rpc", 0)
	print("TEST_PROJ_RUST passed=%d failed=%d" % [passed, failed])
	quit(0 if failed == 0 else 1)
