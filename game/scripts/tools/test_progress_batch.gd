extends SceneTree
## TrackStats telt gebundeld (24-10, Switch-test 5, stap H1): kills, crits, XP, goud en projectielen gaan eerst in eigen
## tellers en daarna in één keer naar Progress.track_stat. Deze test controleert dat dat voor elke lezer hetzelfde geeft als
## elke ophoging direct doorgeven.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_progress_batch.gd -- --no-save
## 1. dezelfde willekeurige reeks twee keer: gebundeld (natuurlijke doorgifte) tegenover na elke stap doorgeven (= direct):
##    alle stats, run-stats en de behaalde prestaties gelijk;
## 2. lezen (Progress.stat/run_stat) geeft ook wat nog gebundeld stond;
## 3. een nieuwe run geeft eerst door aan de oude run;
## 4. Progress.reset gooit gebundelde tellers weg;
## 5. tellers van een Bench-meting (volatile aan, daarna uit) vervallen;
## 6. projectilesFired: de uitgestelde controle telt alleen projectielen die er nog zijn en niet klaar zijn.
## Exit code 0 = alles PASS.

var passed := 0
var failed := 0
var unlocked: Array = []


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


## Alle stats (levenslang en run) als tekst, op naam gesorteerd, zonder nullen.
func _dump(P: Node) -> String:
	P.stat("kills")          # een lezer via de API
	var st: Dictionary = P.stats["stats"]
	var parts: PackedStringArray = []
	var keys := st.keys()
	keys.sort()
	for k in keys:
		var v := float(st[k]["value"])
		if v != 0.0:
			parts.append("%s=%s" % [k, str(v)])
	var rs: Dictionary = P.run_stats.stats
	var rk := rs.keys()
	rk.sort()
	var rparts: PackedStringArray = []
	for k in rk:
		rparts.append("%s=%s" % [k, str(rs[k])])
	return ",".join(parts) + " | " + ",".join(rparts)


func _run_sequence(seed_v: int, steps: int, flush_each: bool) -> Array:
	var P: Node = root.get_node("Progress")
	var E: Node = root.get_node("Events")
	var R: Node = root.get_node("Run")
	P.reset()
	P.popup.clear()
	unlocked = []
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var names: Array = ["Skeleton", "SkeletonDusty", "GoblinWeak", "GoblinStrong", "GoblinTank", "Wisp", "CactusShooter",
		"GhostInvincible", "Golem", "Miniboss_Golem", "Bee", "Slime", "Zombie", "SkeletonGold"]
	var srcs: Array = ["Sword", "FireStaff", "Burn", "Thorns", "QuinsMask", "Mine", "", "Bow", "Aegis", "Poison", "Rockets"]
	var els: Array = ["", "Fire", "Lightning", "Poison"]
	var flagsets: Array = [0, 0, 0, 0, 0, 1, 1, 4, 8, 16, 32, 54, 2, 5]
	var chars: Array = ["Calcium", "Fox", "Athena", "Birdo", "Cl4nk", "SirOofie"]
	R.character = "Calcium"
	R.map_name = "MapForest"
	R.tier = 0
	R.stage_index = 0
	R.in_run = true
	E.run_started.emit()
	var id := 100
	var gold := 0.0
	for s in steps:
		var op := rng.randi() % 100
		if op < 60:
			var n := 1 + rng.randi() % 4
			for _k in n:
				id += 1
				E.enemy_died.emit(id, Vector3.ZERO, names[rng.randi() % names.size()], flagsets[rng.randi() % flagsets.size()])
				var r := rng.randi() % 10
				if r < 5:
					E.enemy_hit_source.emit(id, 5.0, srcs[rng.randi() % srcs.size()])
				if r >= 3 and r < 8:
					P.track.on_damage_dealt({"enemy_id": id, "source": srcs[rng.randi() % srcs.size()], "element": els[rng.randi() % els.size()]})
				if rng.randi() % 4 == 0:
					E.enemy_damaged.emit(id, 7.0, true)
			await process_frame
		elif op < 72:
			E.enemy_damaged.emit(id, 7.0, rng.randi() % 2 == 0)
		elif op < 80:
			E.xp_added.emit(1 + rng.randi() % 30)
		elif op < 88:
			var after := maxf(0.0, gold + float(rng.randi() % 40) - 12.3)
			P.track.on_gold_change(gold, after)
			gold = after
		elif op < 90:
			E.pause_changed.emit(true)
			E.pause_changed.emit(false)
		elif op < 92:
			R.character = chars[rng.randi() % chars.size()]
			if rng.randi() % 3 == 0:
				E.run_started.emit()
		elif op < 94:
			P.check_stat_trackers()
		elif op < 95:
			E.player_died.emit()
		elif op < 96:
			E.boss_defeated.emit(false)
		else:
			await process_frame
		if flush_each:
			P.stat("kills")
	await process_frame
	await process_frame
	P.check_stat_trackers()
	var dump := _dump(P)
	var u := unlocked.duplicate()
	u.sort()
	return [dump, u]


func _go() -> void:
	var P: Node = root.get_node("Progress")
	var E: Node = root.get_node("Events")
	var R: Node = root.get_node("Run")
	E.achievement_unlocked.connect(func(n: String) -> void: unlocked.append(n))
	# 1. gebundeld tegenover direct
	for sd in [11, 3]:
		var a: Array = await _run_sequence(sd, 1500, false)
		var b: Array = await _run_sequence(sd, 1500, true)
		check("reeks %d: stats en run-stats gebundeld = direct" % sd, a[0] == b[0], "" if a[0] == b[0] else "\n%s\n%s" % [a[0].left(400), b[0].left(400)])
		check("reeks %d: dezelfde prestaties behaald" % sd, str(a[1]) == str(b[1]), str(a[1]))
	# 2. lezen geeft ook wat gebundeld stond
	P.reset()
	R.character = "Fox"
	R.in_run = true
	E.run_started.emit()
	E.enemy_died.emit(5001, Vector3.ZERO, "Bee", 0)
	E.enemy_died.emit(5002, Vector3.ZERO, "Bee", 1)
	E.enemy_damaged.emit(5001, 1.0, true)
	E.xp_added.emit(7)
	P.track.on_gold_change(0.0, 12.0)
	await process_frame
	check("tellers staan klaar (nog niet doorgegeven of al wel, de lezer ziet het)", P.stat("kills") == 2 and P.run_stat("kills") == 2)
	check("crits, XP en goud gelezen", P.stat("crits") == 1 and P.stat("xpGained") == 7 and P.stat("goldEarned") == 12 and P.run_stat("goldEarned") == 12)
	check("eliteKills, beeKills, foxKills", P.stat("eliteKills") == 1 and P.stat("beeKills") == 2 and P.stat("foxKills") == 2)
	# 3. een nieuwe run geeft eerst door aan de oude run
	E.enemy_died.emit(5003, Vector3.ZERO, "Bee", 0)
	await process_frame
	E.run_started.emit()
	check("nieuwe run: de kill van de vorige run staat levenslang (3) en de run begint op 0", P.stat("kills") == 3 and P.run_stat("kills") == 0)
	# 4. Progress.reset gooit gebundelde tellers weg
	E.enemy_died.emit(5004, Vector3.ZERO, "Bee", 0)
	await process_frame
	P.reset()
	check("reset: gebundelde tellers vervallen", P.stat("kills") == 0 and not P.track.has_pending())
	# 5. een Bench-meting: volatile aan, daarna uit (de save wordt teruggezet): wat gebundeld stond vervalt
	var vol: bool = P.volatile
	P.volatile = true
	E.enemy_died.emit(5005, Vector3.ZERO, "Bee", 0)
	await process_frame
	P.volatile = false
	P.track.flush_counts()
	P.volatile = vol
	check("Bench: tellers van een volatile meting komen niet in de echte stats", P.stat("kills") == 0 and P.stat("beeKills") == 0)
	# 6. projectilesFired
	var stage := Node3D.new()
	root.add_child(stage)
	var old_stage: Variant = R.get("stage")
	R.set("stage", stage)
	E.stage_started.emit(0)
	P.reset()
	var proj_script: GDScript = load("res://scripts/combat/projectiles/projectile_base.gd")
	var base: int = int(P.stat("projectilesFired"))
	var made: Array = []
	for i in 5:
		var p: Node3D = proj_script.new()
		p.set_physics_process(false)
		p.set_process(false)
		made.append(p)
		stage.add_child(p)
	made[1].finished = true
	made[2].queue_free()
	stage.add_child(Node3D.new())          # geen projectiel: telt niet
	await process_frame
	await process_frame
	check("projectilesFired: 5 nieuw, 1 klaar, 1 weg = 3", int(P.stat("projectilesFired")) - base == 3, str(int(P.stat("projectilesFired")) - base))
	R.set("stage", old_stage)
	stage.queue_free()
	await process_frame
	P.reset()
	print("PROGRESS BATCH TEST: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)
