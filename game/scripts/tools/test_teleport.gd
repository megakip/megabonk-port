extends SceneTree
## Teleport naar de volgende stage (19-10-2026, Switch-test 4, punt u) [B] MyPlayer.TeleportPlayerNextStage + TeleportEnd,
## InteractablePortal.DoLoadNextStage, InteractablePortalFinal.DoFinishGame.
##   Godot_v4.7.2-stable_win64_console.exe --headless --fixed-fps 60 --path . --script res://scripts/tools/test_teleport.gd -- --no-save
##  1  run Fox in Forest; het portaal van de BossSpawner aan; de omzetting van TeleportOutEffect is al bij het bouwen
##     van de stage gemaakt (interact kost dan weinig).
##  2  interact: isTeleporting (geen schade), meta mb_cutscene (C8), het TeleportOutEffect (7 systemen) bij de voeten,
##     de klank PortalTeleport één keer met volume 0,8 (3D binnen 15 m: 0,8).
##  3  tot TeleportEnd volgt het effect de voeten.
##  4  na 1,0 s (TeleportEnd): statuseffecten weg, speler uit (verborgen, geen natuurkunde, playing onwaar), het effect
##     blijft op zijn plek uitspelen.
##  5  na 2,0 s: stage 2 (index 1), een nieuwe speler, mb_cutscene weer onwaar.
##  6  eindportaal (InteractablePortalFinal): PortalTeleport één keer, 0,8 (niet ook nog 0,5 erbij).
## Exit 0 = alles PASS.

var passed := 0
var failed := 0
var run: Node
var my_time: Node
var FX: GDScript
var _sounds: Array = []                  # [naam, volume]


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _sound(nm: String) -> Array:
	var out: Array = []
	for s in _sounds:
		if s[0] == nm:
			out.append(s[1])
	return out


func _find_script(n: Node, file: String) -> Node:
	var s: Script = n.get_script()
	if s and s.resource_path.ends_with(file):
		return n
	for c in n.get_children():
		var f := _find_script(c, file)
		if f:
			return f
	return null


## De stage van Run, zodra hij er is en een andere is dan old_id (0 = de eerste).
func _wait_stage(old_id: int) -> Node:
	var w0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - w0 < 120000:
		var st: Variant = run.get("stage")
		if st is Node and is_instance_valid(st) and (st as Node).is_inside_tree() and st.get("player") != null \
				and st.get("map") != null and (st as Node).get_instance_id() != old_id:
			return st
		await process_frame
	return null


func _go() -> void:
	await process_frame
	run = root.get_node("Run")
	my_time = root.get_node("MyTime")
	FX = load("res://scripts/fx/unity_fx.gd")
	var sfx: GDScript = load("res://scripts/audio/sfx.gd")
	sfx.log_cb = func(path: String, vol: float, _pitch: float) -> void:
		_sounds.append([path.get_file().get_basename().get_slice(" @", 0), vol])
	run.set("autotest", true)
	run.call_deferred("start_new_run", "Fox", "MapForest", 0)
	var stage: Node = await _wait_stage(0)
	if stage == null:
		check("stage geladen", false)
		_end()
		return
	var w0 := Time.get_ticks_msec()
	while not bool(my_time.get("timers_running")) and Time.get_ticks_msec() - w0 < 120000:
		await process_frame
	await _frames(5)
	var player: Node3D = stage.get("player")
	# 1 het portaal van de stage-baas
	var portal: Node = _find_script(stage, "interactable_portal.gd")
	check("1 portaal-gedrag in de kaart", portal != null)
	if portal == null:
		_end()
		return
	portal.call("activate")
	player.call("teleport_to", (portal.call("interact_position") as Vector3) + Vector3(1.5, 0, 1.5))
	await _frames(3)
	var h: Node = player.get("health")
	h.call("add_status", "Slow", 30.0)
	var stage_index0: int = run.get("stage_index")
	var old_id := player.get_instance_id()
	var old_stage := stage.get_instance_id()
	_sounds.clear()
	# 2 interact
	var t0 := Time.get_ticks_usec()
	var ok: bool = portal.call("interact", player)
	var us := Time.get_ticks_usec() - t0
	var fx: Node3D = player.get("teleport_fx")
	var feet: Vector3 = player.call("render_feet_position")
	check("2 interact: isTeleporting, geen schade", ok and bool(player.get("is_teleporting")) and not bool(h.call("can_take_damage")))
	check("2 meta mb_cutscene aan (C8)", bool(get_meta("mb_cutscene", false)))
	var units: int = (fx.get("units") as Array).size() if fx else 0
	check("2 TeleportOutEffect bij de voeten (%d systemen)" % units, fx != null and bool(fx.get("active"))
		and str(fx.get("fx_path")).contains("TeleportOutEffect") and units == 7 and fx.global_position.distance_to(feet) < 0.01)
	var pt := _sound("PortalTeleport")
	check("2 PortalTeleport één keer, volume 0,8 (%s)" % str(pt), pt.size() == 1 and absf(float(pt[0]) - 0.8) < 0.01)
	check("2 interact is snel (omzetting al bij het laden): %d us" % us, us < 15000)
	# 3 volgen tot TeleportEnd
	await create_timer(0.2).timeout
	var fx_x0 := fx.global_position.x
	player.call("teleport_to", (player.call("feet_position") as Vector3) + Vector3(3, 0, 0))
	await _frames(20)
	# het effect staat op de voeten van het vorige beeld (de speler zet hem in zijn _process, na dit punt)
	var feet_prev: Vector3 = player.call("render_feet_position")
	await _frames(1)
	var feet2: Vector3 = player.call("render_feet_position")
	var off := fx.global_position.distance_to(feet2)
	var lag := feet_prev.distance_to(feet2)
	check("3 het effect volgt de voeten tot TeleportEnd (%.3f m, speler %.3f m per beeld, %.2f m mee)" % [off, lag,
		fx.global_position.x - fx_x0], off <= lag + 0.02 and absf(fx.global_position.x - fx_x0 - 3.0) < 0.5)
	# 4 TeleportEnd
	await create_timer(0.7).timeout
	var fx_at := fx.global_position
	check("4 TeleportEnd: speler uit (verborgen, geen natuurkunde, playing onwaar)", not bool(player.get("active"))
		and not player.visible and not bool(player.get("playing")))
	check("4 statuseffecten weg", (h.get("statuses") as Dictionary).is_empty())
	var pos_a := player.global_position
	await _frames(10)
	check("4 de speler staat stil (geen natuurkunde)", player.global_position.distance_to(pos_a) < 1e-4)
	player.call("teleport_to", pos_a + Vector3(0, 0, 5))
	await _frames(3)
	check("4 het effect blijft op zijn plek uitspelen", is_instance_valid(fx) and bool(fx.get("active"))
		and fx.global_position.distance_to(fx_at) < 1e-4)
	# 5 de volgende stage
	var st2: Node = await _wait_stage(old_stage)
	check("5 volgende stage geladen (index %d -> %d)" % [stage_index0, int(run.get("stage_index"))], st2 != null)
	if st2 == null:
		_end()
		return
	var p2: Node3D = st2.get("player")
	check("5 nieuwe speler, mb_cutscene weer uit", p2.get_instance_id() != old_id and bool(p2.get("active")) and not bool(p2.get("is_teleporting"))
		and not bool(get_meta("mb_cutscene", false)))
	# 6 eindportaal: één PortalTeleport van 0,8
	var fin := Node.new()
	fin.set_script(load("res://scripts/enemies/interactable_portal_final.gd"))
	var tgt := Node3D.new()
	st2.add_child(tgt)
	tgt.add_child(fin)
	fin.call("setup", tgt, {})
	fin.call("activate")
	tgt.global_position = p2.global_position + Vector3(2, 0, 0)
	_sounds.clear()
	fin.call("interact", p2)
	await _frames(2)
	var pt2 := _sound("PortalTeleport")
	check("6 eindportaal: PortalTeleport één keer, 0,8 (%s)" % str(pt2), pt2.size() == 1 and absf(float(pt2[0]) - 0.8) < 0.01)
	_end()


func _end() -> void:
	var sfx: GDScript = load("res://scripts/audio/sfx.gd")
	sfx.log_cb = Callable()
	print("TEST teleport: %d PASS, %d FAIL" % [passed, failed])
	quit(0 if failed == 0 else 1)
