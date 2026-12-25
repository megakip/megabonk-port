extends SceneTree
## Headless toets (laden-2, 21-10; Switch-test 4, punt l): de quest-pickups die tijdens de run komen (map.gd, deel
## "quest-pickups") zoals EffectManager.TrySpawnLuckQuest / TrySpawnKatanaQuest / TrySpawnShotgunQuest, aangeroepen door
## AchievementTracker.OnEnemyDied en OnInteracted [B]. Het gedrag van het object zelf (InteractableUnlock,
## FloatingObject2) toetst test_banana.gd.
##  1  run Fox in Forest (verse save): de map luistert naar kills, want a_luckTome is open; kans 0,01 % per kill
##     (targetValueFloat x 0,01); Run.quest_luck_spawned is false.
##  2  een worp boven de kans: niets.
##  3  Bench-zaad (meting): geen worpen (tumbleweed_broken geeft niets, _arm_quests verbindt niet).
##  4  een kill (Events.enemy_died) die raak is: LuckTomePickupQuest op RayToGround + 2 m, met InteractableUnlock
##     (TomeLuck); Run.quest_luck_spawned; de map luistert niet meer.
##  5  nog een kill met worp 0: niets (hasSpawnedLuckTomeQuest, één keer per run).
##  6  aanraken: a_luckTome klaar, de Luck-tome erbij, het object weg.
##  7  gebroken tumbleweed (de haak voor Desert): stage 1 Katana bij worp 0, niets bij worp 0,5 (kans 5 %), niets zolang
##     er deze stage een staat; stage 2 Shotgun; stage 3 niets.
##  8  nieuwe run: quest_luck_spawned terug op false; a_luckTome is nu klaar, dus de map luistert niet.
##  9  bundel-regel (build_bundles.gd): LuckTomePickupQuest in EXTRA_FX; katanaQuest en shotgunQuest alleen voor Desert.
##   Godot_v4.7.2-stable_win64_console.exe --headless --fixed-fps 60 --path . --script res://scripts/tools/test_quest_pickups.gd -- --no-save
## Exit 0 = PASS, 1 = FAIL.

var passed := 0
var failed := 0
var run: Node
var my_time: Node
var progress: Node
var data: Node
var events: Node
var _ended := false


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)
	create_timer(300.0, true, false, true).timeout.connect(func() -> void:
		if not _ended:
			check("klaar binnen 300 s", false)
			_end())


func _frames(n: int) -> void:
	for i in n:
		await process_frame


## Start een run en wacht tot de (nieuwe) stage loopt; geeft de stage of null.
func _start_run() -> Node:
	var old: Variant = run.get("stage")
	var old_id: int = (old as Node).get_instance_id() if old is Node and is_instance_valid(old) else 0
	run.call_deferred("start_new_run", "Fox", "MapForest", 0)
	await _frames(2)
	var w0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - w0 < 120000:
		var st: Variant = run.get("stage")
		if st is Node and is_instance_valid(st) and (st as Node).get_instance_id() != old_id and st.get("player") != null 				and st.get("map") != null:
			break
		await process_frame
	var stage: Variant = run.get("stage")
	if not (stage is Node and is_instance_valid(stage)) or (stage as Node).get_instance_id() == old_id:
		return null
	w0 = Time.get_ticks_msec()
	while not bool(my_time.get("timers_running")) and Time.get_ticks_msec() - w0 < 120000:
		await process_frame
	await _frames(3)
	return stage


func _listening(map: Node) -> bool:
	return (events.get("enemy_died") as Signal).is_connected(Callable(map, "_on_enemy_died_quest"))


func _unlock_of(obj: Node) -> Node:
	if obj == null or not is_instance_valid(obj):
		return null
	for c in obj.get_children():
		var s: Script = c.get_script()
		if s and s.resource_path.ends_with("interactable_unlock.gd"):
			return c
	return null


func _go() -> void:
	await process_frame
	run = root.get_node("Run")
	my_time = root.get_node("MyTime")
	progress = root.get_node("Progress")
	data = root.get_node("Data")
	events = root.get_node("Events")
	run.set("autotest", true)
	var stage: Node = await _start_run()
	if stage == null:
		check("stage geladen", false)
		_end()
		return
	var map: Node = stage.get("map")
	var player: Node3D = stage.get("player")
	if not map.has_method("quest_on_kill"):
		check("map.gd heeft quest_on_kill (laden-2)", false)
		_end()
		return
	# 1
	var want := float((progress.call("achievement_data", "a_luckTome") as Dictionary).get("targetValueFloat", 0.0)) * 0.01
	var chance: float = map.get("_luck_chance")
	check("1 a_luckTome open: map luistert naar kills, kans %.6f (= targetValueFloat x 0,01 = %.6f)" % [chance, want],
		not bool(progress.call("has_achievement", "a_luckTome")) and _listening(map) and want > 0.0
		and is_equal_approx(chance, want) and not bool(run.get("quest_luck_spawned")))
	# 2
	var at: Vector3 = player.global_position + Vector3(3.0, 5.0, 2.0)
	var o2: Variant = map.call("quest_on_kill", at, maxf(chance * 2.0, 0.5))
	check("2 worp boven de kans: niets", o2 == null and not bool(run.get("quest_luck_spawned")) and _listening(map))
	# 3 Bench-zaad: geen worpen
	map.set("_bench", true)
	map.call("_arm_quests")
	var bench_listen := _listening(map)
	var bench_luck: float = map.get("_luck_chance")
	var o3: Variant = map.call("tumbleweed_broken", at, 0.0)
	map.set("_bench", false)
	map.call("_arm_quests")
	check("3 Bench-zaad: geen worpen (luistert %s, kans %.6f, tumbleweed %s)" % [bench_listen, bench_luck, o3],
		not bench_listen and bench_luck == 0.0 and o3 == null and _listening(map))
	# 4 een raak kill via het signaal (kans tijdelijk 1)
	map.set("_luck_chance", 1.0)
	var g: Vector3 = map.call("ray_to_ground", at)
	events.emit_signal("enemy_died", 9101, at, "Skeleton", 0)
	var quests: Dictionary = map.get("_quests")
	var luck: Variant = quests.get("luckTomeQuest")
	var ok_obj: bool = luck is Node3D and is_instance_valid(luck)
	var luck_pos: Vector3 = (luck as Node3D).global_position if ok_obj else Vector3(NAN, NAN, NAN)   # meteen: FloatingObject2 deint
	await _frames(2)
	ok_obj = ok_obj and is_instance_valid(luck)
	var u: Node = _unlock_of(luck as Node) if ok_obj else null
	check("4 kill raak: LuckTomePickupQuest neergezet", ok_obj and (luck as Node).scene_file_path.ends_with("LuckTomePickupQuest.tscn")
		and int((map.get("stats") as Dictionary).get("quest_luckTomeQuest", 0)) == 1, str(luck))
	check("4 plek = RayToGround + 2 m (%.3f, grond %.3f, kill %.3f)" % [luck_pos.y, g.y, at.y],
		ok_obj and g.y < at.y and luck_pos.distance_to(g + Vector3.UP * 2.0) < 1e-3)
	check("4 InteractableUnlock met TomeLuck", u != null and str(u.get("unlock_ref")).begins_with("TomeData:TomeLuck"),
		str(u.get("unlock_ref")) if u else "geen gedrag")
	check("4 quest_luck_spawned, de map luistert niet meer", bool(run.get("quest_luck_spawned")) and not _listening(map)
		and float(map.get("_luck_chance")) == 0.0)
	# 5
	var o5: Variant = map.call("quest_on_kill", at, 0.0)
	check("5 nog een kill (worp 0): niets, één keer per run", o5 == null and int((map.get("stats") as Dictionary).get("quest_luckTomeQuest", 0)) == 1)
	# 6 aanraken
	var inv: Node = run.get("inventory")
	var tinv: Object = inv.get("tome_inventory")
	var had_luck := (tinv.get("tomes") as Dictionary).has("Luck")
	var touched: bool = u.call("interact", player) if u else false
	await _frames(2)
	check("6 aanraken: a_luckTome klaar, Luck-tome erbij, object weg", touched and not had_luck
		and bool(progress.call("has_achievement", "a_luckTome")) and (tinv.get("tomes") as Dictionary).has("Luck")
		and not is_instance_valid(luck))
	# 7 tumbleweed (Desert-haak): stage 1 Katana, 2 Shotgun, 3 niets
	var si: int = run.get("stage_index")
	var o7a: Variant = map.call("tumbleweed_broken", at, 0.5)
	var o7b: Variant = map.call("tumbleweed_broken", at, 0.0)
	var o7c: Variant = map.call("tumbleweed_broken", at, 0.0)
	check("7 stage 1: worp 0,5 niets, worp 0 Katana, dan niets zolang hij er staat", si == 0 and o7a == null
		and o7b is Node3D and (o7b as Node).scene_file_path.ends_with("KatanaQuest.tscn") and o7c == null)
	run.set("stage_index", 1)
	var o7d: Variant = map.call("tumbleweed_broken", at + Vector3(2, 0, 0), 0.0)
	run.set("stage_index", 2)
	var o7e: Variant = map.call("tumbleweed_broken", at, 0.0)
	run.set("stage_index", si)
	check("7 stage 2: Shotgun; stage 3: niets", o7d is Node3D and (o7d as Node).scene_file_path.ends_with("ShotgunQuest.tscn")
		and o7e == null)
	for o: Variant in [o7b, o7d]:
		if o is Node and is_instance_valid(o):
			(o as Node).queue_free()
	# 8 nieuwe run
	run.set("quest_luck_spawned", true)
	stage = await _start_run()
	if stage == null:
		check("8 tweede stage geladen", false)
		_end()
		return
	map = stage.get("map")
	check("8 nieuwe run: quest_luck_spawned false; a_luckTome klaar, dus de map luistert niet",
		not bool(run.get("quest_luck_spawned")) and not _listening(map) and float(map.get("_luck_chance")) == 0.0)
	# 9 bundel-regel
	var bb: GDScript = load("res://scripts/tools/build_bundles.gd")
	var cm: Dictionary = bb.get_script_constant_map()
	var fm: Dictionary = cm.get("FX_FIELD_MAPS", {})
	check("9 bundel: LuckTomePickupQuest in EXTRA_FX, katanaQuest en shotgunQuest alleen Desert",
		"LuckTomePickupQuest" in (cm.get("EXTRA_FX", []) as Array) and fm.get("katanaQuest") == ["Desert"]
		and fm.get("shotgunQuest") == ["Desert"])
	_end()


func _end() -> void:
	if _ended:
		return
	_ended = true
	print("RESULT test_quest_pickups: %d PASS, %d FAIL" % [passed, failed])
	quit(0 if failed == 0 else 1)
