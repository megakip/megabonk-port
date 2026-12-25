extends Node3D
## Testscène van de map: bouwt een Forest-stage, maakt screenshots vanuit een paar standpunten, meet de tijd,
## vergelijkt ground_height met een natuurkunde-straal en meet de beeldsnelheid.
##   godot --path . res://scenes/map/test_map.tscn --position -3000,100 -- --stage 0 --shots C:/tmp/mb_map
## Het venster moet zichtbaar zijn (buiten beeld mag); headless tekent niet.

const SHOT := preload("res://scripts/tools/shot.gd")   # schermfoto in sRGB (2D mengt lineair)
const MAP_SCENE := "res://scenes/map/map.tscn"
const MapGrid := preload("res://scripts/map/map_grid.gd")

var map: Node3D
var cam: Camera3D
var info := {}
var out_dir := ""
var stage := 0
var _views: Array = []
var _view := -1
var _frames := 0
var _fps_samples: Array[float] = []
var _phase := "build"


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var i := args.find("--stage")
	if i >= 0 and i + 1 < args.size():
		stage = int(args[i + 1])
	i = args.find("--shots")
	if i >= 0 and i + 1 < args.size():
		out_dir = args[i + 1]
		DirAccess.make_dir_recursive_absolute(out_dir)
	Run.map_name = "MapForest"
	Run.tier = 2
	Run.stage_index = stage
	var sd := Run.stage_data()
	if "--bench" in OS.get_cmdline_user_args():
		_bench_instance()
	_setup_environment(sd)
	map = (load(MAP_SCENE) as PackedScene).instantiate()
	add_child(map)
	var t0 := Time.get_ticks_msec()
	info = map.build(sd)
	print("MAPTEST build ms=%d stage=%s seed=%s" % [Time.get_ticks_msec() - t0, sd.get("m_Name"), info.get("map_seed")])
	print("MAPTEST info ", info)
	print("MAPTEST stats ", map.stats)
	if "--bench" in OS.get_cmdline_user_args():
		_bench_instance()
	if "--rebuild" in OS.get_cmdline_user_args():
		for _r in 2:
			var t1 := Time.get_ticks_msec()
			info = map.build(sd)
			print("MAPTEST rebuild ms=%d stats=%s" % [Time.get_ticks_msec() - t1, map.stats])
	var tm := map.get_node_or_null("Terrain/TerrainMesh") as MeshInstance3D
	if tm:
		for si in tm.mesh.get_surface_count():
			var mat := tm.mesh.surface_get_material(si)
			print("MAPTEST surface %d verts=%d mat=%s" % [si, tm.mesh.surface_get_array_len(si), mat.resource_path if mat else "null"])
	cam = Camera3D.new()
	cam.far = float(sd.get("farClipPlane", 800.0))
	cam.fov = 75.0
	add_child(cam)
	cam.current = true
	map.set_grass_target(cam)
	_bench_ground_height()
	_check_no_spawn_zones()
	_make_views()


func _bench_instance() -> void:
	var ref := "GameObject:Tree0@sharedassets1.assets#3622"
	var path := Data.asset(ref)
	var ps := load(path) as PackedScene
	var t0 := Time.get_ticks_usec()
	for _i in 200:
		var _a := Data.asset(ref)
	var t1 := Time.get_ticks_usec()
	for _i in 200:
		var _e := ResourceLoader.exists(path)
	var t2 := Time.get_ticks_usec()
	for _i in 200:
		var _l := load(path)
	var t3 := Time.get_ticks_usec()
	var keep: Array[Node] = []
	for _i in 200:
		keep.append(ps.instantiate())
	var t4 := Time.get_ticks_usec()
	for n in keep:
		add_child(n)
	var t5 := Time.get_ticks_usec()
	for n in keep:
		n.free()
	keep.clear()
	var t6 := Time.get_ticks_usec()
	for _i in 200:
		keep.append(Behaviours.instance(ref))
	var t7 := Time.get_ticks_usec()
	for n in keep:
		n.free()
	print("MAPTEST bench Behaviours.instance x200: %dus" % (t7 - t6))
	print("MAPTEST bench x200: asset=%dus exists=%dus load=%dus instantiate=%dus add=%dus" % [t1 - t0, t2 - t1, t3 - t2, t4 - t3, t5 - t4])


func _setup_environment(sd: Dictionary) -> void:
	# zelfde als scripts/stage/stage.gd (_setup_environment)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = UnityConv.color(sd.get("fogColor"), Color(0, 0.48, 0.62))
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = UnityConv.color(sd.get("ambienceColor"), Color(0.75, 0.75, 0.75))
	env.ambient_light_energy = 1.0
	env.fog_enabled = not ("--nofog" in OS.get_cmdline_user_args())
	env.fog_light_color = env.background_color
	env.fog_density = float(sd.get("fogIntensity", 0.007))
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.light_color = UnityConv.color(sd.get("lightColor"), Color(1, 0.96, 0.84))
	sun.light_energy = float(sd.get("lightIntensity", 1.0))
	sun.rotation_degrees = Vector3(-50, -30, 0)
	sun.shadow_enabled = false            # origineel: zon zonder schaduw, QualitySettings.shadowDistance 0 [M] docs/11
	sun.directional_shadow_max_distance = 120.0
	add_child(sun)


## StopObjectsFromSpawning (bol r = 20) rond het aankomst-portaal en de baas-spawner: daar mag niets staan.
func _check_no_spawn_zones() -> void:
	var centers: Array[Vector3] = [info["spawn_position"]]
	if info.get("boss_spawner"):
		centers.append((info["boss_spawner"] as Node3D).global_position)
	var near := 0
	var total := 0
	var off_ground := 0
	for group in ["Objects", "Interactables"]:
		for n in map.get_node(group).get_children():
			var p: Vector3 = (n as Node3D).global_position
			total += 1
			for c in centers:
				if Vector2(p.x - c.x, p.z - c.z).length() < 20.0:
					near += 1
			var gh: float = map.ground_height(p.x, p.z)
			if not is_nan(gh) and absf(p.y - gh) > 6.0:
				off_ground += 1
	print("MAPTEST objects=%d within20m_of_spawn_or_boss=%d far_from_ground(>6m)=%d" % [total, near, off_ground])


func _bench_ground_height() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 1
	var h: float = map.bounds().size.x * 0.5
	var t0 := Time.get_ticks_usec()
	var acc := 0.0
	for _i in 100000:
		var v: float = map.ground_height(r.randf_range(-h, h), r.randf_range(-h, h))
		if not is_nan(v):
			acc += v
	var dt := Time.get_ticks_usec() - t0
	print("MAPTEST ground_height 100000 calls: %.1f ms (%.3f us/call) acc=%.1f" % [dt / 1000.0, dt / 100000.0, acc])
	var sp: Vector3 = map.spawn_point(info["spawn_position"], 20.0, 60.0, r)
	print("MAPTEST spawn_point ", sp, " inside=", map.is_inside(sp), " despawn_h=", map.despawn_height())


func _make_views() -> void:
	var sp: Vector3 = info["spawn_position"]
	var sd: Vector3 = info["spawn_direction"]
	var b: AABB = map.bounds()
	var boss: Node3D = info.get("boss_spawner")
	_views.append({"name": "overview", "pos": Vector3(0, 520, 260), "look": Vector3(0, 0, 0)})
	_views.append({"name": "low_overview", "pos": sp + Vector3(0, 120, 0) - sd * 80.0, "look": sp + sd * 100.0})
	_views.append({"name": "corner", "pos": Vector3(b.position.x + 40, b.end.y + 140, b.position.z + 40), "look": Vector3(0, b.get_center().y, 0)})
	_views.append({"name": "spawn", "pos": sp + Vector3.UP * 3.0 - sd * 6.0, "look": sp + sd * 40.0 + Vector3.UP * 2.0})
	if boss:
		var bp := boss.global_position
		_views.append({"name": "boss", "pos": bp + Vector3(25, 12, 25), "look": bp + Vector3.UP * 3.0})
	# een muur: zoek een plek met hoogteverschil
	var wall := _find_wall()
	if wall.size() == 2:
		_views.append({"name": "wall", "pos": wall[0], "look": wall[1]})
	_views.append({"name": "edge", "pos": Vector3(0, b.end.y + 30, b.position.z + 60), "look": Vector3(0, b.end.y + 20, b.position.z - 200)})


func _find_wall() -> Array:
	var g: MapGrid = map.grid
	for i in g.n - 1:
		for j in g.n:
			var a: Vector3 = g.cell_center_g(i, j)
			var c: Vector3 = g.cell_center_g(i + 1, j)
			var ha: float = map.ground_height(a.x, a.z)
			var hc: float = map.ground_height(c.x, c.z)
			if absf(ha - hc) >= 20.0:
				var low: Vector3 = a if ha < hc else c
				var high: Vector3 = c if ha < hc else a
				var dir: Vector3 = high - low
				dir.y = 0
				dir = dir.normalized()
				var eye: Vector3 = low - dir * 15.0 + Vector3(8, 6, 0)
				eye.y = minf(ha, hc) + 6.0
				return [eye, (low + high) * 0.5 + Vector3.UP * 5.0]
	return []


func _process(delta: float) -> void:
	_frames += 1
	if _phase == "build":
		if _frames > 3:
			_phase = "raycheck"
		return
	if _phase == "raycheck":
		_ray_check()
		_phase = "views"
		_next_view()
		return
	if _phase == "views":
		if _frames == 25:
			_shot(_views[_view]["name"])
		if _frames >= 30:
			if _view + 1 < _views.size():
				_next_view()
			else:
				_phase = "fps"
				_frames = 0
				DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
				_set_view({"pos": (info["spawn_position"] as Vector3) + Vector3.UP * 3.0 - (info["spawn_direction"] as Vector3) * 6.0,
						"look": (info["spawn_position"] as Vector3) + (info["spawn_direction"] as Vector3) * 40.0})
		return
	if _phase == "fps":
		cam.rotate_y(delta * 0.6)
		if _frames > 30:
			_fps_samples.append(delta)
		if _frames > 210:
			var avg := 0.0
			var worst := 0.0
			for d in _fps_samples:
				avg += d
				worst = maxf(worst, d)
			avg /= maxf(_fps_samples.size(), 1)
			print("MAPTEST fps avg=%.1f worst_frame_ms=%.1f draw_calls=%d objects=%d prims=%d" % [1.0 / avg, worst * 1000.0,
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME),
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)])
			_shot("player_turn")
			print("MAPTEST done")
			get_tree().quit()


func _next_view() -> void:
	_view += 1
	_frames = 0
	_set_view(_views[_view])


func _set_view(v: Dictionary) -> void:
	cam.global_position = v["pos"]
	cam.look_at(v["look"], Vector3.UP)


func _shot(name: String) -> void:
	if out_dir == "":
		return
	var img := SHOT.image(get_viewport())
	var path := out_dir.path_join("stage%d_%s.png" % [stage, name])
	img.save_png(path)
	print("MAPTEST shot ", path)


func _non_terrain_ground() -> Array[RID]:
	var out: Array[RID] = []
	var stack: Array[Node] = [map]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is CollisionObject3D and n.name != "TerrainBody":
			out.append((n as CollisionObject3D).get_rid())
	return out


## Vergelijkt ground_height met een echte straal op de botsmesh (laag Ground).
func _ray_check() -> void:
	var space := get_world_3d().direct_space_state
	var r := RandomNumberGenerator.new()
	r.seed = 7
	var h: float = map.bounds().size.x * 0.5 - 1.0
	var bad := 0
	var miss := 0
	var worst := 0.0
	for _i in 400:
		var x := r.randf_range(-h, h)
		var z := r.randf_range(-h, h)
		var q := PhysicsRayQueryParameters3D.create(Vector3(x, 500, z), Vector3(x, -500, z), 1 << 8)
		# alleen de tegel-botsmesh (rand en prefab-delen op laag Ground niet)
		q.exclude = _non_terrain_ground()
		var hit := space.intersect_ray(q)
		var gh: float = map.ground_height(x, z)
		if hit.is_empty():
			miss += 1
			continue
		var d := absf((hit["position"] as Vector3).y - gh)
		worst = maxf(worst, d)
		if d > 0.05:
			bad += 1
	print("MAPTEST raycheck 400: mismatch>5cm=%d miss=%d worst=%.3f" % [bad, miss, worst])
