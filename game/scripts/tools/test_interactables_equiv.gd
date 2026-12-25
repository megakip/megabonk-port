extends SceneTree
## player.gd _detect_interactables met de kandidatenlijst (IR_MARGIN) kiest per tik hetzelfde als de volle lus over alle
## interactables (_ir_pick_all, de oude code): best en best_d gelijk, 10.000 tikken, 0 verschillen. Met player.ir_check
## rekent de speler elke tik beide en telt de verschillen; ook de tijd van beide (µs per tik, zelfde tik, pc).
##   Godot_v4.7.2-stable_win64_console.exe --headless --fixed-fps 60 --path . --script res://scripts/tools/test_interactables_equiv.gd -- --no-save
## Opties: --ticks <n> (standaard 10000), --seed <n>, --walk (alleen lopen, geen teleports: voor de tijdmeting zoals in
## een gewone run).
## De bot loopt vooruit in bogen en springt (zoals autotest.gd), teleporteert elke ~1,5 s naar een plek 0-9 m naast een
## willekeurige interactable (dan is er vaak een keuze), soms ver weg (de lijst wordt opnieuw gebouwd), en gebruikt soms
## wat hij kiest (de groep verandert: kisten, potten, shrines). HP blijft vol. Run.autotest: de schermen kiezen zelf.
## Exit code 0 = alles PASS.

var passed := 0
var failed := 0


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


func _go() -> void:
	await process_frame
	var args := OS.get_cmdline_user_args()
	var ticks := 10000
	var walk := args.has("--walk")
	var seed_v := 20261019
	var i := args.find("--ticks")
	if i >= 0 and i + 1 < args.size():
		ticks = int(args[i + 1])
	i = args.find("--seed")
	if i >= 0 and i + 1 < args.size():
		seed_v = int(args[i + 1])
	var run: Node = root.get_node("Run")
	var my_time: Node = root.get_node("MyTime")
	var stats: Node = root.get_node("PlayerStats")
	run.set("autotest", true)
	run.call_deferred("start_new_run", "Fox", "MapForest", 0)
	var w0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - w0 < 120000:
		var st: Variant = run.get("stage")
		if st is Node and is_instance_valid(st) and st.get("player") != null and st.get("map") != null:
			break
		await process_frame
	var stage: Node = run.get("stage")
	if stage == null:
		check("stage geladen", false)
		_end()
		return
	var player: Node3D = stage.get("player")
	w0 = Time.get_ticks_msec()
	while not bool(my_time.get("timers_running")) and Time.get_ticks_msec() - w0 < 120000:
		await process_frame
	stats.call("set_source", "test_god", [{"stat": "MaxHealth", "modifyType": "Flat", "modification": 100000.0}])
	var inv: Node = run.get("inventory")
	if inv:
		inv.call("change_gold", 100000.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	player.set("ir_check", true)
	Input.action_press("move_forward")
	var t0 := int(player.get("ir_check_ticks"))
	var next_tp: float = my_time.get("time")
	var next_use: float = float(my_time.get("time")) + 3.0
	var turn := 0.0
	var teleports := 0
	var uses := 0
	w0 = Time.get_ticks_msec()
	while int(player.get("ir_check_ticks")) - t0 < ticks and Time.get_ticks_msec() - w0 < 900000:
		await process_frame
		if not is_instance_valid(player):
			break
		var h: Node = player.get("health")
		if h and h.get("max_hp") != null:
			h.set("hp", h.get("max_hp"))
		if bool(my_time.get("paused")):
			continue
		var d: float = my_time.get("delta")
		turn += d
		player.call("add_look", sin(turn * 0.4) * 40.0 * d + (120.0 * d if fmod(turn, 7.0) < 0.6 else 0.0), 0.0)
		if fmod(turn, 3.0) < d:
			Input.action_press("jump")
		elif fmod(turn, 3.0) > 0.1:
			Input.action_release("jump")
		var now: float = my_time.get("time")
		if now >= next_tp and not walk:
			next_tp = now + rng.randf_range(1.0, 2.0)
			var list: Array = get_nodes_in_group("interactable")
			if not list.is_empty():
				var n: Node = list[rng.randi() % list.size()]
				var base: Vector3 = n.call("interact_position") if n.has_method("interact_position") else player.global_position
				if rng.randf() < 0.15:
					base += Vector3(rng.randf_range(-150.0, 150.0), 0.0, rng.randf_range(-150.0, 150.0))
				var a := rng.randf() * TAU
				var r := rng.randf_range(0.0, 9.0)
				player.call("teleport_to", base + Vector3(cos(a) * r, 0.5, sin(a) * r))
				teleports += 1
		if now >= next_use:
			next_use = now + rng.randf_range(2.0, 5.0)
			var cur: Variant = player.get("current_interactable")
			if cur is Node and is_instance_valid(cur):
				player.set("in_interacting", true)       # PlayerInput: de volgende vaste stap gebruikt hij (_try_interact)
				uses += 1
	Input.action_release("move_forward")
	Input.action_release("jump")
	var n_t := int(player.get("ir_check_ticks")) - t0
	var diffs := int(player.get("ir_check_diffs"))
	var hits := int(player.get("ir_check_hits"))
	var cand := float(player.get("ir_check_cand")) / maxf(float(player.get("ir_check_ticks")), 1.0)
	var us_new := float(player.get("ir_check_us_new")) / maxf(float(player.get("ir_check_ticks")), 1.0)
	var us_old := float(player.get("ir_check_us_old")) / maxf(float(player.get("ir_check_ticks")), 1.0)
	var grp := get_nodes_in_group("interactable").size()
	print("ticks %d, verschillen %d, tikken met een keuze %d, kandidaten gemiddeld %.1f van %d, teleports %d, gebruikt %d" % [n_t, diffs, hits, cand, grp, teleports, uses])
	print("tijd per tik (pc, zelfde tik): kandidatenlijst %.1f µs, volle lus %.1f µs" % [us_new, us_old])
	check("%d tikken doorlopen" % ticks, n_t >= ticks, str(n_t))
	check("0 verschillen in de keuze (best, best_d)", diffs == 0, str(diffs))
	check("de test had keuzes (dekking)", hits > 200, "%d tikken met een keuze" % hits)
	player.set("ir_check", false)
	_end()


func _end() -> void:
	print("INTERACTABLES EQUIV TEST: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)
