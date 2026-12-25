extends SceneTree
## Wereldobjecten op de grond en de beloningskist (Switch-testrapport 2.2, 2.3, 2.4; 18-10-2026).
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_object_ground.gd -- --no-save
## Opties: --maps <n> (standaard 12), --map-only, --chest-only, --low-end.
## Deel 1 (kaart, zonder run): n Forest-kaarten bouwen en
##  - ObjectPlacer.drop_sphere vergelijken met een echte bol-sweep (Jolt cast_motion) op de botsmesh van de tegels
##    (TerrainBody), straal 0,5 / 1 / 10 (kisten en shrines / greed / Charge Shrine): middelpunt-hoogte gelijk;
##  - van elke kist, Charge Shrine en andere shrine: het draaipunt op de grond (RaycastHit.point van SpawnPositions).
## Deel 2 (run als Fox): open kisten (EffectManager.SpawnChest(openChestNormal)) naast de speler en op een rots:
##  deksel open (Animator_ChestFreeOpened), stralen (RayLegendary), geen dichte kist, op de grond/rots (RayToGround,
##  whatIsGround = Ground|Object), gedraaid naar de speler; oppakken = kistscherm "ChestNormal", geen betaling.
##  Geen vaste wachttijden: de test wacht op MyTime.timers_running (speler vrij), dan op deksel open + stralen aan van elke
##  kist (hooguit 5 s) en op het kistscherm (hooguit 5 s). De draairichting wordt gemeten met de plek van de speler op het
##  moment van spawnen (de kist draait naar de speler van dat moment; de bot loopt daarna door). Zo blijft de test groen
##  als de pc druk is.
## Exit code 0 = alles PASS. "--no-save": Progress/Settings schrijven niets.

const MAP_SCENE := "res://scenes/map/map.tscn"
const LAYER_GROUND := 8
const RADII := [0.5, 1.0, 10.0]

var passed := 0
var failed := 0
var _opened: Array = []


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
	var maps := 12
	var i := args.find("--maps")
	if i >= 0 and i + 1 < args.size():
		maps = int(args[i + 1])
	if not args.has("--chest-only"):
		await _test_map(maps)
	if not args.has("--map-only"):
		await _test_open_chest()
	print("OBJECT GROUND TEST: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)


# ---------------------------------------------------------------- deel 1: kaart

func _test_map(maps: int) -> void:
	var run: Node = root.get_node("Run")
	run.set("map_name", "MapForest")
	run.set("tier", 0)
	run.set("stage_index", 0)
	var sd: Dictionary = run.call("stage_data")
	var map: Node3D = (load(MAP_SCENE) as PackedScene).instantiate()
	root.add_child(map)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261018
	var worst := {}            # straal -> grootste verschil met de sweep
	var n_cast := {}
	var piv := {}              # soort -> [aantal, grootste |dy|, aantal > 0,02 m]
	var t_drop := 0
	var n_drop := 0
	for b in maps:
		map.call("build", sd)
		await process_frame
		await physics_frame
		await physics_frame
		var terrain := map.get_node_or_null("Terrain/TerrainBody") as CollisionObject3D
		var space := map.get_world_3d().direct_space_state
		var exclude: Array[RID] = []
		for co in map.find_children("*", "CollisionObject3D", true, false):
			if co != terrain:
				exclude.append((co as CollisionObject3D).get_rid())
		var placer: Object = map.get("placer")
		var c: Vector3 = placer.get("area_center")
		var s: Vector3 = placer.get("area_size")
		for k in 250:
			var x := c.x + rng.randf_range(-0.5, 0.5) * s.x
			var z := c.z + rng.randf_range(-0.5, 0.5) * s.z
			for r: float in RADII:
				var t0 := Time.get_ticks_usec()
				var hit: Dictionary = placer.call("drop_sphere", x, z, r)
				t_drop += Time.get_ticks_usec() - t0
				n_drop += 1
				if hit.is_empty():
					continue
				var cy := _sweep(space, exclude, x, z, r)
				if is_nan(cy):
					continue
				var d := absf(float(hit["center_y"]) - cy)
				n_cast[r] = int(n_cast.get(r, 0)) + 1
				if d > float(worst.get(r, -1.0)):
					worst[r] = d
					if d > 0.05:
						print("  drop_sphere r=%.1f op (%.2f, %.2f): %.3f, sweep %.3f, punt %s normaal %s" % [r, x, z, hit["center_y"], cy, hit["point"], hit["normal"]])
		for o in (map.get("_nodes")["Interactables"] as Node).get_children():
			var kind := _kind(o as Node)
			if kind == "":
				continue
			var p: Vector3 = (o as Node3D).global_position
			# op een rand of hoekpunt (bol tegen een hogere tegel) geldt de hoogste van de tegels rondom
			var g := -INF
			for dd: Vector2 in [Vector2.ZERO, Vector2(0.02, 0), Vector2(-0.02, 0), Vector2(0, 0.02), Vector2(0, -0.02),
					Vector2(0.02, 0.02), Vector2(-0.02, 0.02), Vector2(0.02, -0.02), Vector2(-0.02, -0.02)]:
				var h: float = map.call("ground_height", p.x + dd.x, p.z + dd.y)
				if not is_nan(h):
					g = maxf(g, h)
			var dy := absf(p.y - g)
			var e: Array = piv.get(kind, [0, 0.0, 0])
			e[0] += 1
			e[1] = maxf(e[1], dy)
			if dy > 0.02:
				e[2] += 1
			piv[kind] = e
	for r: float in RADII:
		check("drop_sphere = sweep op de tegels (r %.1f)" % r, float(worst.get(r, 0.0)) < 0.05,
			"%d plekken, grootste verschil %.3f m" % [int(n_cast.get(r, 0)), float(worst.get(r, 0.0))])
	for kind in ["Chest", "ChestFree", "ChargeShrine", "Shrine"]:
		var e: Array = piv.get(kind, [0, 0.0, 0])
		check("%s: draaipunt op de grond" % kind, e[0] > 0 and e[2] == 0,
			"%d stuks, grootste |dy| %.3f m, %d boven 0,02 m" % [e[0], e[1], e[2]])
	print("  drop_sphere: %.1f us per aanroep (%d)" % [float(t_drop) / maxf(n_drop, 1), n_drop])
	map.queue_free()
	await process_frame


## Middelpunt-hoogte van een bol (straal r) die bij (x, z) op de botsmesh van de tegels valt; NAN = mis.
func _sweep(space: PhysicsDirectSpaceState3D, exclude: Array[RID], x: float, z: float, r: float) -> float:
	var sh := SphereShape3D.new()
	sh.radius = r
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = sh
	q.collision_mask = 1 << LAYER_GROUND
	q.exclude = exclude
	var top := 300.0
	var span := 700.0
	for _i in 3:                       # grof, dan twee keer fijner (cast_motion: deel van de beweging)
		q.transform = Transform3D(Basis(), Vector3(x, top, z))
		q.motion = Vector3(0, -span, 0)
		var res := space.cast_motion(q)
		if res.size() < 2 or res[1] >= 1.0:
			return NAN
		var cy := top - span * res[0]
		top = cy + 0.5
		span = 1.0
	return top - 0.5


func _kind(o: Node) -> String:
	var nm := o.scene_file_path.get_file().get_basename()
	if nm == "ChargeShrine" or nm == "ChestFree" or nm == "Chest":
		return nm
	if nm.contains("Shrine") or nm == "ShadyGuy":
		return "Shrine"
	return ""


# ---------------------------------------------------------------- deel 2: open kist (beloning)

func _test_open_chest() -> void:
	var run: Node = root.get_node("Run")
	var events: Node = root.get_node("Events")
	events.connect("encounter_opened", func(kind: String, _p: Dictionary) -> void: _opened.append(kind))
	run.set("autotest", true)
	run.call_deferred("start_new_run", "Fox", "MapForest", 0)
	var waited := 0.0
	while waited < 60.0:
		var st: Variant = run.get("stage")
		if st is Node and is_instance_valid(st) and st.get("player") != null and st.get("pickups") != null:
			break
		await create_timer(0.2).timeout
		waited += 0.2
	var stage: Node = run.get("stage")
	if stage == null:
		check("run gestart", false)
		return
	# Het aankomst-portaal bestuurt de speler tot de stage-klokken starten (MyTime.timers_running, ~5 s spelertijd). Op die
	# vlag wachten (hooguit 30 s echte tijd) en geen vaste tijd: bij een drukke pc loopt het spel trager dan de klok.
	var my_time: Node = root.get_node("MyTime")
	var t_clock := Time.get_ticks_msec()
	while not bool(my_time.get("timers_running")) and Time.get_ticks_msec() - t_clock < 30000:
		await create_timer(0.1, true, false, true).timeout
	print("  stage-klokken: %s na %.1f s" % ["lopen" if bool(my_time.get("timers_running")) else "NIET gestart",
			(Time.get_ticks_msec() - t_clock) / 1000.0])
	var pk: Node = stage.get("pickups")
	var player := stage.get("player") as Node3D
	var map: Node = stage.get("map")
	var p0 := player.global_position        # plek van de speler op het moment van spawnen (hieronder geen await ervoor)
	var before := 0
	for t in pk.get("others"):
		if is_instance_valid(t) and str(t.get("kind")) == "chest":
			before += 1
	# vier kisten rond de speler (9-12 m: niet meteen opgepakt) en één boven op een rots of stam
	for k in 4:
		var a := k * TAU / 4.0 + 0.3
		pk.call("spawn_open_chest", p0 + Vector3(cos(a), 0.0, sin(a)) * (9.0 + k) + Vector3.UP, "Normal")
	var rock := _object_with_top(map, p0)
	check("rots of stam in de buurt gevonden", not rock.is_empty())
	if not rock.is_empty():
		pk.call("spawn_open_chest", (rock["top"] as Vector3) + Vector3.UP, "Normal")
	# wachten tot elke kist zijn deksel open heeft en zijn stralen echt aan staan (hooguit 5 s echte tijd)
	var t_ready := Time.get_ticks_msec()
	var chests: Array = _chests(pk)
	while Time.get_ticks_msec() - t_ready < 5000:
		var all_ready := true
		for t in chests:
			if not _chest_ready(_chest_state(t)):
				all_ready = false
				break
		if all_ready:
			break
		await create_timer(0.1, true, false, true).timeout
		chests = _chests(pk)
	print("  kisten: deksel open en stralen aan na %.1f s" % ((Time.get_ticks_msec() - t_ready) / 1000.0))
	check("open kisten gemaakt", chests.size() - before >= 4, str(chests.size() - before))
	var space := (player as Node3D).get_world_3d().direct_space_state
	for i in chests.size():
		var t: Node3D = chests[i]
		var st := _chest_state(t)
		var ap := st["ap"] as AnimationPlayer
		var lid_deg := float(st["lid"])
		var closed_mesh := t.get_node_or_null("OpenChest/Cube") as Node3D
		var rays: bool = st["rays"]
		var emit: int = st["emit"]
		var fired: int = st["fired"]
		var gp0 := t.global_position
		var q := PhysicsRayQueryParameters3D.create(gp0 + Vector3.UP * 0.5, gp0 + Vector3.DOWN * 50.0, (1 << 8) | (1 << 12))
		var hit := space.intersect_ray(q)
		var gy: float = hit["position"].y if not hit.is_empty() else NAN
		var to_p := Vector3(p0.x - gp0.x, 0.0, p0.z - gp0.z).normalized()    # speler op het moment van spawnen
		var fwd := t.global_basis.z
		fwd = Vector3(fwd.x, 0.0, fwd.z).normalized()
		var on_rock := i == chests.size() - 1 and not rock.is_empty()
		var tag := "kist %d%s" % [i, " (rots)" if on_rock else ""]
		check(tag + ": deksel open (IdleFreeChest)", lid_deg > 25.0 and ap != null and ap.current_animation == "IdleFreeChest",
			"deksel %.0f gr t.o.v. dicht, %s" % [lid_deg, ap.current_animation if ap else "geen AnimationPlayer"])
		check(tag + ": geen dichte kist zichtbaar", closed_mesh != null and not closed_mesh.visible)
		check(tag + ": stralen (RayLegendary)", rays and (emit > 0 or fired > 0), "%d systemen aan, %d keer gestart" % [emit, fired])
		check(tag + ": op de grond", not is_nan(gy) and absf(gy - gp0.y) < 0.05, "y %.3f, grond %.3f" % [gp0.y, gy])
		if not on_rock:
			check(tag + ": naar de speler gedraaid", fwd.dot(to_p) > 0.95, "dot %.3f" % fwd.dot(to_p))
		else:
			check("kist op de rots, niet op de tegel eronder", gp0.y > float(rock["ground"]) + 0.3,
				"kist %.2f, rots %.2f, tegel %.2f (%s)" % [gp0.y, (rock["top"] as Vector3).y, rock["ground"], rock["name"]])
	# oppakken: kistscherm ChestNormal, gratis
	if not chests.is_empty():
		var inv: Node = run.get("inventory")
		var g0: float = inv.get("gold")
		var cp0: int = inv.get("chests_purchased")
		_opened.clear()
		var t0: Node3D = chests[0]
		player.call("teleport_to", t0.global_position + Vector3.UP * 0.5)
		# het kistscherm en het weghalen van de kist komen na een natuurkundestap: wachten tot allebei er zijn (hooguit 5 s)
		var t_pick := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t_pick < 5000 and not (_opened.has("ChestNormal")
				and (not is_instance_valid(t0) or not t0.is_inside_tree())):
			await create_timer(0.1, true, false, true).timeout
		check("oppakken: kistscherm ChestNormal", _opened.has("ChestNormal"), str(_opened))
		check("oppakken: geen betaling", inv.get("chests_purchased") == cp0 and float(inv.get("gold")) >= g0 - 0.01,
			"goud %.0f -> %.0f, gekocht %d -> %d" % [g0, inv.get("gold"), cp0, inv.get("chests_purchased")])
		check("oppakken: kist weg", not is_instance_valid(t0) or not t0.is_inside_tree())


## Alle open kisten (Thing met kind "chest") van pickups.gd die nog bestaan.
func _chests(pk: Node) -> Array:
	var out: Array = []
	for t in pk.get("others"):
		if is_instance_valid(t) and str(t.get("kind")) == "chest":
			out.append(t)
	return out


## Toestand van een open kist: {ap, lid (hoek van het deksel t.o.v. dicht, graden), anim, rays (stralen-effect actief en zichtbaar),
## emit (aantal deeltjessystemen dat nu uitstoot), fired (hoe vaak het effect een systeem van de stralen startte)}.
## [M] Headless is een one-shot-systeem na restart() maar één beeld "emitting"; de stralen zijn een BURST_PING (elke 0,4 s). Of
## emit > 0 is, hangt dus van het beeld af waarin je kijkt (met een vaste wachttijd viel dat toevallig samen met de klok van het
## effect). fired telt de starts zelf en is niet afhankelijk van het moment.
func _chest_state(t: Node3D) -> Dictionary:
	var ap := t.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var skel := t.find_child("Skeleton3D", true, false) as Skeleton3D
	var lid_deg := 0.0
	if skel:
		var bi := skel.find_bone("Lid")
		var rest := skel.get_bone_rest(bi).basis.get_rotation_quaternion()
		lid_deg = rad_to_deg(rest.angle_to(skel.get_bone_pose_rotation(bi)))
	var fx: Variant = t.get("fx")
	var rays: bool = fx is Node3D and is_instance_valid(fx) and bool(fx.get("active")) and (fx as Node3D).is_visible_in_tree()
	var emit := 0
	var fired := 0
	if rays:
		for gp in (fx as Node).find_children("*", "GPUParticles3D", true, false):
			if (gp as GPUParticles3D).emitting:
				emit += 1
		var units: Variant = (fx as Node).get("units")      # unity_fx_instance.gd: één regel per deeltjeseenheid
		if units is Array:
			for u in units:
				fired += int(u.get("fired", 0)) + (1 if bool(u.get("started", false)) else 0)
	return {"ap": ap, "lid": lid_deg, "anim": ap.current_animation if ap else "geen AnimationPlayer", "rays": rays, "emit": emit,
			"fired": fired}


## Deksel open (IdleFreeChest) en de stralen echt aan (effect actief, zichtbaar en gestart): klaar om te meten.
func _chest_ready(s: Dictionary) -> bool:
	return float(s["lid"]) > 25.0 and str(s["anim"]) == "IdleFreeChest" and _rays_on(s)


func _rays_on(s: Dictionary) -> bool:
	return bool(s["rays"]) and (int(s["emit"]) > 0 or int(s["fired"]) > 0)


## Een object met een botsvorm op laag Object (rots, stam) dicht bij de speler waarvan de bovenkant 0,5-6 m boven de
## tegel ligt. {top, ground, name} of {}.
func _object_with_top(map: Node, near: Vector3) -> Dictionary:
	var objs := map.get_node_or_null("Objects")
	if objs == null:
		return {}
	var space := (map as Node3D).get_world_3d().direct_space_state
	var best := {}
	var best_d := INF
	for o in objs.get_children():
		if not (o is Node3D):
			continue
		var p := (o as Node3D).global_position
		var d := Vector2(p.x - near.x, p.z - near.z).length()
		if d > 150.0 or d >= best_d:
			continue
		var q := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 30.0, p + Vector3.DOWN * 30.0, 1 << 12)
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			continue
		var g: float = map.call("ground_height", p.x, p.z)
		var top: Vector3 = hit["position"]
		if is_nan(g) or top.y < g + 0.5 or top.y > g + 6.0:
			continue
		best_d = d
		best = {"top": top, "ground": g, "name": String(o.name)}
	return best
