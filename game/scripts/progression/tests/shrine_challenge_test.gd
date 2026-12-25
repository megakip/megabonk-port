extends SceneTree
## Challenge-altaar (Switch-testrapport 2.8): na activeren zijn het groene minimap-pictogram (MinimapIcon (1), render-laag
## 20, dus ook de grote kaart) en het uitroepteken (AltarIcon (1)) weg, zoals Interact() van het origineel
## (Destroy(minimapIcon), Destroy(alertIcon)) [B] re/code/Assembly-CSharp/_global/InteractableShrineChallenge.c.
## Het altaar is daarna niet meer te kiezen (can_interact onwaar, uit de groep "interactable") en blijft zo na het voltooien.
##   Godot_v4.7.2-stable_win64_console.exe --headless --fixed-fps 60 --path . --script res://scripts/progression/tests/shrine_challenge_test.gd -- --no-save
## Exit code 0 = alles PASS. Teststage zonder pickups: de waarschuwing "geen pickups.spawn_open_chest" is normaal.
## Tegenhanger voor het altaar in de echte stage: scenes/enemies/test_challenge_icons.tscn (W1, alleen de vijanden en de kist).

var stage: Node3D
var em: Node
var player: Node3D
var shrine: Node3D
var beh: Node
var fails := 0


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


func check(ok: bool, what: String) -> void:
	print("%s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		fails += 1


func _minimap_meshes() -> int:
	var n := 0
	for m in shrine.find_children("*", "MeshInstance3D", true, false):
		if (m as MeshInstance3D).layers & (1 << 19) != 0 and not (m as Node).is_queued_for_deletion():
			n += 1
	return n


func _go() -> void:
	await process_frame
	var run: Node = root.get_node("Run")
	run.set("character", "Fox")
	run.set("map_name", "MapForest")
	run.set("tier", 0)
	run.set("stage_index", 0)
	run.set("in_run", true)
	run.set("final_boss_stage", false)
	root.get_node("PlayerStats").call("reset")
	var mt: Node = root.get_node("MyTime")
	mt.call("on_new_run")
	stage = Node3D.new()
	stage.set_script(load("res://scripts/enemies/test/test_stage.gd"))
	root.add_child(stage)
	stage.set("stage_data", run.call("stage_data"))
	run.set("stage", stage)
	var map := Node3D.new()
	map.set_script(load("res://scripts/enemies/test/test_map.gd"))
	stage.add_child(map)
	stage.set("map", map)
	player = Node3D.new()
	player.set_script(load("res://scripts/enemies/test/test_player.gd"))
	stage.add_child(player)
	stage.set("player", player)
	player.set("auto_move", false)
	player.global_position = Vector3(0, 0, -12)
	em = (load("res://scenes/enemies/enemies.tscn") as PackedScene).instantiate()
	stage.add_child(em)
	stage.set("enemies", em)
	mt.call("start_stage_timers")
	em.summoner_controller.try_stop_summoners()
	em.summoner_controller.is_final_boss_dead = true
	for _i in 30:
		await physics_frame

	var B: GDScript = load("res://scripts/stage/behaviours.gd")
	shrine = B.instance("GameObject:ChallengeShrine@sharedassets1.assets#4191")
	stage.add_child(shrine)
	shrine.global_position = Vector3(10, 0, 3)
	B.attach(shrine)                      # zoals ObjectPlacer: gedrag "mb_InteractableShrineChallenge" bij de prefab
	beh = shrine.get_node_or_null("mb_InteractableShrineChallenge")
	check(beh != null, "gedrag mb_InteractableShrineChallenge staat bij het altaar")
	if beh == null:
		quit(1)
		return
	for _i in 10:
		await physics_frame
	check(shrine.get_node_or_null("AltarIcon (1)") != null and shrine.get_node_or_null("MinimapIcon (1)") != null, "voor activeren: uitroepteken en minimap-icoon er")
	check(_minimap_meshes() == 1, "voor activeren: 1 mesh op render-laag 20 (het groene icoon)")
	check(beh.can_interact(player), "voor activeren: can_interact")

	check(beh.interact(player), "interact() geeft true")
	for _i in 3:
		await physics_frame
	check(shrine.get_node_or_null("AltarIcon (1)") == null, "na activeren: uitroepteken (AltarIcon (1)) weg")
	check(shrine.get_node_or_null("MinimapIcon (1)") == null, "na activeren: minimap-icoon (MinimapIcon (1)) weg")
	check(_minimap_meshes() == 0, "na activeren: geen mesh meer op render-laag 20 (minimap en grote kaart)")
	check(shrine.get_node_or_null("mesh") != null and (shrine.get_node("mesh") as Node3D).is_visible_in_tree(), "het model van het altaar blijft staan")
	check(not beh.can_interact(player) and not beh.is_in_group("interactable"), "niet meer te activeren (can_interact onwaar, uit de groep)")
	check(not beh.interact(player), "tweede interact() geeft false")
	# Zacht: het aantal vijanden hangt van toeval af (50 % alleen elites, credits); bij 0 geeft interact() meteen de kist.
	print("INFO  altaar riep %d vijanden" % beh.get("enemy_ids").size())

	for _i in 180:
		await physics_frame
	for id in beh.get("enemy_ids").duplicate():
		em.damage(id, {"damage": 1e9, "source": "Test"})
	for _i in 240:
		await physics_frame
	check(beh.get("has_given_reward"), "na voltooien: beloning gegeven (kist-pad; geen pickups in de teststage: waarschuwing is normaal)")
	check(shrine.get_node_or_null("AltarIcon (1)") == null and shrine.get_node_or_null("MinimapIcon (1)") == null and _minimap_meshes() == 0, "na voltooien: nog steeds geen icoon en geen uitroepteken")
	print("SHRINE28 RESULT: %s (%d fouten)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)
