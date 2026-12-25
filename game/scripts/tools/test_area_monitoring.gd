extends SceneTree
## Ongebruikte Area3D staan uit (monitoring = false; Jolt-stap ~45 % goedkoper per tik). Map.quiet_unused_areas, aan het eind
## van Map.build. Switch-testrapport, perf-cpu B2 (18-10-2026).
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_area_monitoring.gd -- --no-save
## Opties: --maps <n> (standaard 3), --map-only (geen run), --run-only (geen losse kaarten), --low-end.
## Deel 1 (kaart, zonder run): n Forest-kaarten bouwen en
##  - elke Area3D onder de kaart: met een verbonden signaal aan, zonder uit; monitorable altijd aan; de tellers in map.stats kloppen;
##  - een nagemaakte ladder en springplank (jump_pad.gd en ladder.gd koppelen in setup()) blijven aan, een gewone trigger gaat uit;
##  - een lichaam in de ladder- en springplank-trigger meldt zich nog (body_entered werkt);
##  - een punt-vraag met collide_with_areas (zoals camera_fade.gd en de rails in player.gd) vindt een uitgezette trigger nog.
## Deel 2 (run als Fox): in de echte stage staat elke Area3D met een verbonden signaal aan, elke Area3D van de kaart zonder
##  signaal uit, en dat blijft zo terwijl de run loopt.
## Exit code 0 = alles PASS. "--no-save": Progress/Settings schrijven niets.

const MAP_SCENE := "res://scenes/map/map.tscn"
# Pas bij het uitvoeren laden (niet met preload): deze scripts gebruiken autoloads, en die bestaan nog niet als dit
# bestand (--script) gecompileerd wordt.
const LADDER := "res://scripts/player/ladder.gd"
const JUMP_PAD := "res://scripts/player/jump_pad.gd"
const SIGNALS: Array[StringName] = [&"body_entered", &"body_exited", &"area_entered", &"area_exited",
		&"body_shape_entered", &"body_shape_exited", &"area_shape_entered", &"area_shape_exited"]
const FAR := Vector3(6000.0, 6000.0, 6000.0)       # ver van de kaart: geen andere lichamen in de buurt

var passed := 0
var failed := 0
var _done := {}            # onderdeel -> helemaal doorlopen (een SCRIPT ERROR midden in een onderdeel mag niet als PASS tellen)


## Lichaam dat de ladder en springplank aanspreken (Ladder.refresh_ladder, JumpPad.jump_pad).
class Mock extends CharacterBody3D:
	var hits := 0
	func refresh_ladder(_target: Node3D) -> void:
		hits += 1
	func jump_pad(_pad: Node) -> void:
		hits += 1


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
	var maps := 3
	var i := args.find("--maps")
	if i >= 0 and i + 1 < args.size():
		maps = int(args[i + 1])
	if not args.has("--run-only"):
		await _test_map(maps)
	if not args.has("--map-only"):
		await _test_run()
	for part in (["kaarten", "synthetisch"] if args.has("--map-only") else (["run"] if args.has("--run-only") else ["kaarten", "synthetisch", "run"])):
		check("onderdeel %s helemaal doorlopen" % part, _done.has(part))
	print("AREA MONITORING TEST: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)


## Heeft deze Area3D een verbonden signaal waar monitoring voor nodig is?
func _connected(a: Area3D) -> bool:
	for sig in SIGNALS:
		if not a.get_signal_connection_list(sig).is_empty():
			return true
	return false


## Telt Area3D onder root: {totaal, aan, uit, fout_aan (verbonden maar uit), fout_uit (los maar aan), geen_monitorable, verbonden}.
func _census(root: Node) -> Dictionary:
	var c := {"totaal": 0, "aan": 0, "uit": 0, "fout_aan": 0, "fout_uit": 0, "geen_monitorable": 0, "verbonden": 0}
	for n in root.find_children("*", "Area3D", true, false):
		var a := n as Area3D
		var used := _connected(a)
		c["totaal"] += 1
		c["aan" if a.monitoring else "uit"] += 1
		if used:
			c["verbonden"] += 1
			if not a.monitoring:
				c["fout_aan"] += 1          # verbonden maar uit: signaal komt nooit
		elif a.monitoring:
			c["fout_uit"] += 1              # los maar aan: kost Jolt-tijd voor niets
		if not a.monitorable:
			c["geen_monitorable"] += 1
	return c


# ---------------------------------------------------------------- deel 1: kaart

func _test_map(maps: int) -> void:
	var run: Node = root.get_node("Run")
	run.set("map_name", "MapForest")
	run.set("tier", 0)
	run.set("stage_index", 0)
	var sd: Dictionary = run.call("stage_data")
	var map: Node3D = (load(MAP_SCENE) as PackedScene).instantiate()
	root.add_child(map)
	for b in maps:
		map.call("build", sd)
		await process_frame
		await physics_frame
		await physics_frame
		var c := _census(map)
		var st: Dictionary = map.get("stats")
		var tag := "kaart %d" % (b + 1)
		check(tag + ": Area3D aanwezig", int(c["totaal"]) > 100, str(c))
		check(tag + ": elke Area3D zonder signaal staat uit", int(c["fout_uit"]) == 0 and int(c["uit"]) > 0,
				"%d uit, %d los maar aan" % [c["uit"], c["fout_uit"]])
		check(tag + ": elke Area3D met een signaal staat aan", int(c["fout_aan"]) == 0,
				"%d verbonden, %d verbonden maar uit" % [c["verbonden"], c["fout_aan"]])
		check(tag + ": monitorable blijft aan", int(c["geen_monitorable"]) == 0, "%d zonder" % c["geen_monitorable"])
		check(tag + ": tellers in map.stats kloppen",
				int(st.get("areas_quiet", -1)) == int(c["uit"]) and int(st.get("areas_on", -1)) == int(c["aan"]),
				"stats %s uit / %s aan, geteld %d / %d" % [st.get("areas_quiet"), st.get("areas_on"), c["uit"], c["aan"]])
		if b == 0:
			_query_quiet_areas(map)
	_done["kaarten"] = true
	await _test_synthetic(map)
	map.queue_free()
	await process_frame


## Een punt-vraag met collide_with_areas (camera_fade.gd, rails in player.gd) moet een uitgezette trigger van de kaart
## nog vinden. Alleen triggers met een doos/bol/capsule (een punt raakt geen holle mesh).
func _query_quiet_areas(map: Node3D) -> void:
	var space := map.get_world_3d().direct_space_state
	var tried := 0
	var found := 0
	var missed: Array[String] = []
	for n in map.find_children("*", "Area3D", true, false):
		var a := n as Area3D
		if a.monitoring or tried >= 40:
			continue
		var cs: CollisionShape3D = null
		for ch in a.get_children():
			var c3 := ch as CollisionShape3D
			if c3 != null and (c3.shape is BoxShape3D or c3.shape is SphereShape3D or c3.shape is CapsuleShape3D):
				cs = c3
				break
		if cs == null:
			continue
		var q := PhysicsPointQueryParameters3D.new()
		q.position = cs.global_position
		q.collide_with_areas = true
		q.collide_with_bodies = false
		q.collision_mask = a.collision_layer
		tried += 1
		var ok := false
		for r in space.intersect_point(q, 64):
			if r["collider"] == a:
				ok = true
				break
		if ok:
			found += 1
		else:
			missed.append(str(a.get_path()))
	check("uitgezette triggers van de kaart blijven vindbaar met collide_with_areas", tried >= 10 and found == tried,
			"%d van %d gevonden %s" % [found, tried, missed.slice(0, 3)])


## Nagemaakte ladder, springplank en gewone trigger onder de kaart; dan dezelfde functie als aan het eind van build().
func _test_synthetic(map: Node3D) -> void:
	var ladder_t := _trigger_root(map, "TestLadder", FAR)
	var pad_t := _trigger_root(map, "TestPad", FAR + Vector3(20, 0, 0))
	var plain_t := _trigger_root(map, "TestPlain", FAR + Vector3(40, 0, 0))
	# als Behaviours.attach: een kind-node met het gedrag, dat in setup() zijn signalen koppelt
	var lad := Node.new()
	lad.set_script(load(LADDER))
	lad.name = "mb_Ladder"
	ladder_t.add_child(lad)
	lad.call("setup", ladder_t, {})
	var pad := Node.new()
	pad.set_script(load(JUMP_PAD))
	pad.name = "mb_JumpPad"
	pad_t.add_child(pad)
	pad.call("setup", pad_t, {"force": 35.0})
	var mocks := {}
	for t in [ladder_t, pad_t, plain_t]:
		var m := Mock.new()
		var sh := CollisionShape3D.new()
		var sp := SphereShape3D.new()
		sp.radius = 0.3
		sh.shape = sp
		m.add_child(sh)
		map.add_child(m)
		m.global_position = (t as Node3D).global_position + Vector3(0, 1.0, 0)
		mocks[t] = m
	var t0 := Time.get_ticks_usec()
	var res: Vector2i = map.call("quiet_unused_areas", map)
	var us := Time.get_ticks_usec() - t0
	var la := ladder_t.get_node("trigger") as Area3D
	var pa := pad_t.get_node("trigger") as Area3D
	var pl := plain_t.get_node("trigger") as Area3D
	check("ladder-trigger (body_entered/exited verbonden) blijft aan", la.monitoring and la.monitorable)
	check("springplank-trigger (body_entered verbonden) blijft aan", pa.monitoring and pa.monitorable)
	check("gewone trigger zonder signaal gaat uit, monitorable blijft", not pl.monitoring and pl.monitorable)
	check("de functie telt uit en aan", res.x + res.y == _census(map)["totaal"], "uit %d, aan %d, %.1f ms" % [res.x, res.y, us / 1000.0])
	await physics_frame
	await physics_frame
	await physics_frame
	await physics_frame
	check("lichaam in de ladder-trigger: refresh_ladder komt nog aan", int((mocks[ladder_t] as Mock).hits) > 0,
			"%d keer" % (mocks[ladder_t] as Mock).hits)
	check("lichaam in de springplank-trigger: jump_pad komt nog aan", int((mocks[pad_t] as Mock).hits) > 0,
			"%d keer" % (mocks[pad_t] as Mock).hits)
	# de punt-vraag vindt de uitgezette trigger nog
	var space := map.get_world_3d().direct_space_state
	var q := PhysicsPointQueryParameters3D.new()
	q.position = plain_t.global_position
	q.collide_with_areas = true
	q.collide_with_bodies = false
	q.collision_mask = pl.collision_layer
	var found := false
	for r in space.intersect_point(q, 8):
		if r["collider"] == pl:
			found = true
	check("punt-vraag met collide_with_areas vindt de uitgezette trigger", found)
	# een straal ook
	var rq := PhysicsRayQueryParameters3D.create(plain_t.global_position + Vector3(0, 5, 0), plain_t.global_position + Vector3(0, -5, 0),
			pl.collision_layer)
	rq.collide_with_areas = true
	rq.collide_with_bodies = false
	var hit := space.intersect_ray(rq)
	check("straal met collide_with_areas raakt de uitgezette trigger", not hit.is_empty() and hit["collider"] == pl)
	# wie later een signaal koppelt en monitoring zelf aanzet, houdt hem aan bij een volgende aanroep
	pl.body_entered.connect(func(_b: Node3D) -> void: pass)
	pl.monitoring = true
	map.call("quiet_unused_areas", map)
	check("trigger met later gekoppeld signaal en monitoring aan blijft aan", pl.monitoring)
	for m in mocks.values():
		(m as Node).queue_free()
	_done["synthetisch"] = true


## Node3D met een Area3D "trigger" (doos 4 x 4 x 4, laag 9 zoals DetectPlayer, masker alles) onder map.
func _trigger_root(map: Node3D, nm: String, pos: Vector3) -> Node3D:
	var t := Node3D.new()
	t.name = nm
	map.add_child(t)
	t.global_position = pos
	var a := Area3D.new()
	a.name = "trigger"
	a.collision_layer = 1 << 9
	a.collision_mask = 0xFFFFFFFF
	a.monitoring = true            # zoals de converter
	a.monitorable = true
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = Vector3(4, 4, 4)
	cs.shape = bx
	a.add_child(cs)
	t.add_child(a)
	return t


# ---------------------------------------------------------------- deel 2: run

func _test_run() -> void:
	var run: Node = root.get_node("Run")
	run.set("autotest", true)
	run.call_deferred("start_new_run", "Fox", "MapForest", 0)
	var waited := 0.0
	while waited < 60.0:
		var st: Variant = run.get("stage")
		if st is Node and is_instance_valid(st) and st.get("player") != null and st.get("map") != null:
			break
		await create_timer(0.2).timeout
		waited += 0.2
	var stage: Node = run.get("stage")
	if stage == null:
		check("run gestart", false)
		return
	var map: Node = stage.get("map")
	await physics_frame
	await physics_frame
	var c1 := _census(map)
	var all1 := _census(root)
	check("run: Area3D op de kaart", int(c1["totaal"]) > 100, str(c1))
	check("run: elke Area3D van de kaart zonder signaal staat uit", int(c1["fout_uit"]) == 0 and int(c1["uit"]) > 0,
			"%d uit, %d los maar aan" % [c1["uit"], c1["fout_uit"]])
	check("run: elke Area3D in de hele boom met een signaal staat aan", int(all1["fout_aan"]) == 0,
			"%d verbonden, %d verbonden maar uit" % [all1["verbonden"], all1["fout_aan"]])
	print("  hele boom: %d Area3D, %d aan, %d uit (kaart: %d, %d aan, %d uit)" % [all1["totaal"], all1["aan"], all1["uit"],
			c1["totaal"], c1["aan"], c1["uit"]])
	# de run loopt even: er mag niets monitoring weer aanzetten
	await create_timer(3.0, true, false, true).timeout
	var c2 := _census(map)
	var all2 := _census(root)
	check("run: na 3 s nog steeds elke Area3D van de kaart zonder signaal uit", int(c2["fout_uit"]) == 0,
			"%d los maar aan, %d van %d uit" % [c2["fout_uit"], c2["uit"], c2["totaal"]])
	check("run: na 3 s nog steeds elke Area3D met een signaal aan", int(all2["fout_aan"]) == 0)
	_done["run"] = true
