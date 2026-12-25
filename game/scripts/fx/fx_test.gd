extends Node3D
## Testbeeld voor UnityFx: één effect voor een vaste camera, foto's op vaste tijden.
## Gebruik (met een venster; buiten beeld en zonder focus, zie re/meter/run_namaak.ps1):
##   Godot --path . --resolution 960x540 res://scenes/fx/fx_test.tscn -- --fx-test <uitvoermap> <effect> [opties]
## Opties: --move <m/s> (het effect vliegt langs +X, voor sporen), --times 0.05,0.1,... (s na de start),
## --dist <m> (camera-afstand), --loop (effect volgt de node tot het einde, voor projectielen).

const SHOT := preload("res://scripts/tools/shot.gd")

var out_dir := ""
var fx_name := ""
var times: Array = [0.02, 0.05, 0.1, 0.15, 0.2, 0.3, 0.4, 0.6]
var speed := 0.0
var dist := 8.0
var t := 0.0
var shot_i := 0
var holder: Node3D
var inst: Node3D
var frames := 0
var pending := false
var stress_n := 0
var stress_t := 0.0
var gpu_sum := 0.0
var cpu_sum := 0.0
var samples := 0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.has("--dump"):
		_dump(args[args.find("--dump") + 1])
		get_tree().quit(0)
		return
	if args.has("--stress"):
		stress_n = int(args[args.find("--stress") + 1])
	var i := args.find("--fx-test")
	if i >= 0 and i + 2 < args.size():
		out_dir = args[i + 1]
		fx_name = args[i + 2]
	if args.has("--move"):
		speed = float(args[args.find("--move") + 1])
	if args.has("--dist"):
		dist = float(args[args.find("--dist") + 1])
	if args.has("--times"):
		times = []
		for s in str(args[args.find("--times") + 1]).split(","):
			times.append(float(s))
	DirAccess.make_dir_recursive_absolute(out_dir)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.1, 0.25, 0.32)
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	e.glow_enabled = true
	env.environment = e
	add_child(env)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(60, 60)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.18, 0.3, 0.12)
	ground.material_override = gm
	add_child(ground)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50, 30, 0)
	add_child(light)
	var cam := Camera3D.new()
	cam.fov = 60
	add_child(cam)
	var ch := 2.5
	if args.has("--cam-height"):
		ch = float(args[args.find("--cam-height") + 1])
	cam.global_position = Vector3(0, ch, -dist)
	cam.look_at(Vector3(0, 1, 0))
	holder = Node3D.new()
	add_child(holder)
	holder.global_position = Vector3(-speed * 0.3, 1.0, 0)
	var opts := {}
	if args.has("--vmax"):
		opts["vmax"] = float(args[args.find("--vmax") + 1])
	if args.has("--force"):
		opts["force_play"] = true
	if args.has("--loop"):
		inst = UnityFx.attach(fx_name, holder, opts)
	else:
		inst = UnityFx.spawn(fx_name, holder.global_transform, self, opts)
	if inst == null:
		push_error("fx_test: geen effect " + fx_name)
		get_tree().quit(1)
	RenderingServer.frame_post_draw.connect(_after_draw)


func _after_draw() -> void:
	if not pending:
		return
	pending = false
	var img := SHOT.image(get_viewport())
	img.save_png(out_dir.path_join("%s_%02d.png" % [fx_name.get_file().get_basename().replace("|", "_"), shot_i]))
	shot_i += 1
	if shot_i >= times.size():
		get_tree().quit(0)


func _process(dt: float) -> void:
	frames += 1
	t += dt
	if stress_n > 0:
		_stress(dt)
		return
	if speed != 0.0:
		holder.global_position.x += speed * dt
	if not pending and shot_i < times.size() and t >= float(times[shot_i]):
		pending = true


## --dump <effect>: de uniforms van de deeltjesmaterialen afdrukken (headless kan).
func _dump(key: String) -> void:
	var def := UnityFx._def(UnityFx.path_of(key))
	for nd in def.get("nodes", []):
		for u in nd["units"]:
			var m: ShaderMaterial = u["pmat"]
			print(nd["name"], " kind=", u["kind"], " amount=", u["amount"], " cycle=", u["cycle"], " sim=", u["sim"])
			print("  flags=", m.get_shader_parameter("flags"), " sheet_p=", m.get_shader_parameter("sheet_p"), " sheet_q=", m.get_shader_parameter("sheet_q"))
			var mmc: PackedVector4Array = m.get_shader_parameter("mmc")
			print("  life=", mmc[0], " size=", mmc[2], " frame=", mmc[40], " sframe=", mmc[41], " sol=", mmc[9])
			var img := (m.get_shader_parameter("curves") as ImageTexture).get_image()
			for r in img.get_height():
				var row := []
				for x in [0, 8, 16, 24, 32]:
					row.append(snappedf(img.get_pixel(x, r).r, 0.001))
				print("  curve row ", r, ": ", row)


## --stress <n>: n keer het effect per 0,1 s op een raster (treffers/ontploffingen in massa); na 4 s de gemiddelde
## GPU- en CPU-tijd per beeld afdrukken.
func _stress(dt: float) -> void:
	var vp := get_viewport().get_viewport_rid()
	if frames == 1:
		RenderingServer.viewport_set_measure_render_time(vp, true)
	stress_t += dt
	if stress_t >= 0.1:
		stress_t = 0.0
		for i in stress_n:
			var p := Vector3(randf_range(-12, 12), 1.0, randf_range(0, 20))
			UnityFx.spawn(fx_name, Transform3D(Basis(), p), self, {"timeout": 0.5})
	if t > 1.0:
		gpu_sum += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		cpu_sum += RenderingServer.viewport_get_measured_render_time_cpu(vp) + Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		samples += 1
	if t > 4.0:
		print("STRESS %s x%d per 0,1 s: gpu %.2f ms, cpu %.2f ms, fps %d, nodes %d" % [fx_name, stress_n, gpu_sum / samples, cpu_sum / samples, Engine.get_frames_per_second(), get_child_count()])
		get_tree().quit(0)
