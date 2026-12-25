extends Node3D
## Wapentest: een nep-stage met een stand-in-vijandbeheer, een stand-in-speler, de pickups en de inventaris.
##   godot --path . --position -3000,100 res://scenes/combat/test_combat.tscn -- --weapons FireStaff,Sword --shots C:/tmp/x --time 8
## --weapons: komma-lijst (EWeapon); --items: komma-lijst (EItem); --time: seconden; --shots: map voor screenshots;
## --report: print per wapen de schade per seconde.

const SHOT := preload("res://scripts/tools/shot.gd")   # schermfoto in sRGB (2D mengt lineair)

var player: Node3D = null
var enemies: Node = null
var pickups: Node3D = null
var map: Node = null
var ui: Node = null
var camera: Camera3D = null
var duration := 8.0
var shots_dir := ""
var _t := 0.0
var _next_shot := 1.5
var _next_spawn := 0.0
var _angle := 0.0
var _shot_n := 0
var weapons_arg := "FireStaff"
var shot_every := 0.0
var cam_offset := Vector3(0, 12, 15)


class StandInHealth:
	extends Node
	var hp := 100.0
	var max_hp := 100.0
	var shield := 0.0
	var max_shield := 0.0
	func take_damage(dc: Dictionary) -> void:
		hp = maxf(1.0, hp - float(dc.get("damage", 0.0)))
		Events.player_damaged.emit(float(dc.get("damage", 0.0)), String(dc.get("source", "Enemy")))
	func heal(a: float) -> void:
		hp = minf(max_hp, hp + a)
		Events.player_healed.emit(a)
	func is_dead() -> bool:
		return false


class StandInPlayer:
	extends Node3D
	var weapons_root: Node3D = null
	var health: Node = null
	var velocity := Vector3.ZERO
	var look := Vector3.BACK
	var playing := true            # player_inventory.gd: tikt alleen als playing of dead (anders wacht hij op de aankomst)
	var dead := false
	var is_teleporting := false    # encounter_windows.gd: een beloning wacht tot het aankomstportaal dicht is
	func is_grounded() -> bool:
		return true
	func get_model_forward() -> Vector3:
		return look
	func center_position() -> Vector3:
		return global_position + Vector3.UP * 1.925
	func head_position() -> Vector3:
		return global_position + Vector3.UP * 3.85
	func get_look_direction() -> Vector3:
		return look


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		match args[i]:
			"--weapons":
				weapons_arg = args[i + 1]
			"--time":
				duration = float(args[i + 1])
			"--every":
				shot_every = float(args[i + 1])
			"--far":
				cam_offset = Vector3(0, 20, 24)
			"--shots":
				shots_dir = args[i + 1]
				DirAccess.make_dir_recursive_absolute(shots_dir)
	Run.autotest = true
	Run.character = "Fox"
	Run.stage_index = 0
	Run.stage = self
	_build_world()
	PlayerStats.reset()
	PlayerStats.set_source("character", Run.character_data().get("statModifiers", []))
	MyTime.on_new_run()
	var inv: Node = (load(Run.INVENTORY_SCRIPT) as GDScript).new()
	inv.name = "Inventory"
	if Run.inventory:
		Run.inventory.queue_free()
	Run.inventory = inv
	Run.add_child(inv)
	inv.start_run(Run.character_data())
	# vervang het startwapen door de gevraagde wapens
	inv.weapons.clear()
	for w in weapons_arg.split(",", false):
		inv.add_weapon(w)
	for i in args.size():
		if args[i] == "--items":
			for it in args[i + 1].split(",", false):
				inv.add_item(it)
	inv.on_stage_started(self)
	MyTime.start_stage_timers()


func _build_world() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.25, 0.45, 0.6)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.7, 0.7, 0.7)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -30, 0)
	add_child(sun)
	# grond op laag Ground (Unity 8 -> bit 1 << 8)
	var ground := StaticBody3D.new()
	ground.collision_layer = 1 << 8
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(400, 1, 400)
	cs.shape = bs
	cs.position = Vector3(0, -0.5, 0)
	ground.add_child(cs)
	var gm := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	gm.mesh = pm
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.32, 0.5, 0.25)
	gm.material_override = gmat
	ground.add_child(gm)
	add_child(ground)
	# speler
	player = StandInPlayer.new()
	player.name = "Player"
	var body := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.radius = 0.7
	cap.height = 3.85
	body.mesh = cap
	var bm := StandardMaterial3D.new()
	bm.albedo_color = Color(0.95, 0.55, 0.2)
	body.material_override = bm
	body.position = Vector3.UP * 1.925
	player.add_child(body)
	var wr := Node3D.new()
	wr.name = "Weapons"
	player.add_child(wr)
	player.weapons_root = wr
	var h := StandInHealth.new()
	player.add_child(h)
	player.health = h
	add_child(player)
	enemies = load("res://scripts/combat/test/stand_in_enemies.gd").new()
	enemies.name = "Enemies"
	add_child(enemies)
	pickups = (load("res://scenes/progression/pickups.tscn") as PackedScene).instantiate()
	add_child(pickups)
	camera = Camera3D.new()
	camera.fov = 70
	add_child(camera)
	camera.position = Vector3(0, 22, 26)
	camera.look_at(Vector3(0, 0, 0))


func _physics_process(dt: float) -> void:
	if MyTime.paused:
		return
	# de speler loopt langzaam in een cirkel
	_angle += dt * 0.35
	var np := Vector3(cos(_angle) * 6.0, 0, sin(_angle) * 6.0)
	player.velocity = (np - player.global_position) / dt
	player.global_position = np
	player.look = Vector3(-sin(_angle), 0, cos(_angle))
	if MyTime.time >= _next_spawn and enemies.alive_count() < 60:
		_next_spawn = MyTime.time + 0.25
		var a := randf() * TAU
		var d := randf_range(12.0, 22.0)
		enemies.spawn("Skeleton", Vector3(cos(a) * d, 0, sin(a) * d), 1 if randf() < 0.05 else 0)


func _process(d: float) -> void:
	_t += d
	camera.global_position = player.global_position + cam_offset
	camera.look_at(player.global_position + Vector3.UP * 1.5)
	if shots_dir != "" and _t >= _next_shot:
		_next_shot += shot_every if shot_every > 0.0 else maxf(duration / 4.0, 1.0)
		_shot_n += 1
		var img := SHOT.image(get_viewport())
		img.save_png(shots_dir.path_join("%s_%d.png" % [weapons_arg.replace(",", "_"), _shot_n]))
	if _t >= duration:
		var inv: Node = Run.inventory
		print("TEST_COMBAT weapons=%s time=%.1f damage=%.1f hits=%d kills=%d level=%d xp=%d gold=%.0f orbs=%d items=%d" % [
			weapons_arg, MyTime.stage_timer, enemies.total_damage, enemies.hits, Run.kills, inv.level, inv.xp, inv.gold,
			pickups.xp_count(), inv.items.size()])
		get_tree().quit()
