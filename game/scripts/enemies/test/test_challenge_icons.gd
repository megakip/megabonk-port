extends Node3D
## Test van het pictogram boven Challenge-vijanden (res://scenes/enemies/test_challenge_icons.tscn): EnemyStatusSymbols
## met isElite / isBoss / isChallenge, zie enemy_render.gd (track_challenge, _render_flags, _challenge_icons).
## Opties (na "--"): `--shot <map>` schermfoto's (alleen met een venster; headless heeft geen beeld),
## `--low-end` (Switch-kwaliteit), `--no-rust` / `--rust-check` (kern of GDScript, zie README "Rust-kern").
## Fase 1: vier vijanden naast elkaar (gewoon, Elite, Challenge, Challenge + Elite): aantallen en plekken van de pictogrammen.
## Fase 2: het echte Challenge-altaar (interact): een Challenge-pictogram per levende altaar-vijand.
## Fase 3: alle altaar-vijanden dood: de pictogrammen en de lijst _ch zijn weg.
## Uitvoer "CHICON ..." op stdout; "CHICON RESULT: PASS" of "FAIL" aan het eind (ook de afsluitcode).

const SHOT := preload("res://scripts/tools/shot.gd")
const Scaling := preload("res://scripts/enemies/enemy_scaling.gd")

var stage: Node3D = null
var em: Node = null
var player: Node3D = null
var cam: Camera3D = null
var _t := 0.0
var _state := 0
var _timer := 0.0
var _ok := true
var _shots_dir := ""
var _ids: Array = []
var _shrine: Node3D = null
var _shrine_beh: Node = null


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var i := args.find("--shot")
	if i >= 0 and i + 1 < args.size():
		_shots_dir = args[i + 1]
		DirAccess.make_dir_recursive_absolute(_shots_dir)
	Run.character = "Fox"
	Run.map_name = "MapForest"
	Run.tier = 0
	Run.stage_index = 0
	Run.in_run = true
	Run.final_boss_stage = false
	PlayerStats.reset()
	MyTime.on_new_run()
	stage = Node3D.new()
	stage.set_script(load("res://scripts/enemies/test/test_stage.gd"))
	stage.name = "TestStage"
	add_child(stage)
	stage.stage_data = Run.stage_data()
	Run.stage = stage
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0.48, 0.62)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.75, 0.75)
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var we := WorldEnvironment.new()
	we.environment = env
	stage.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.light_color = Color(1, 0.96, 0.84)
	sun.rotation_degrees = Vector3(-50, -30, 0)
	stage.add_child(sun)
	var map := Node3D.new()
	map.set_script(load("res://scripts/enemies/test/test_map.gd"))
	map.name = "Map"
	stage.add_child(map)
	stage.map = map
	player = Node3D.new()
	player.set_script(load("res://scripts/enemies/test/test_player.gd"))
	player.name = "Player"
	stage.add_child(player)
	stage.player = player
	player.auto_move = false
	player.global_position = Vector3(0, 0, -12)
	em = (load("res://scenes/enemies/enemies.tscn") as PackedScene).instantiate()
	em.name = "Enemies"
	stage.add_child(em)
	stage.enemies = em
	cam = Camera3D.new()
	cam.fov = 60.0
	cam.far = 800.0
	stage.add_child(cam)
	cam.current = true
	cam.global_position = Vector3(0, 5.0, -6)
	cam.look_at(Vector3(0, 2.5, 8), Vector3.UP)
	MyTime.start_stage_timers()
	# geen eigen stroom: alleen de testvijanden
	em.summoner_controller.try_stop_summoners()
	em.summoner_controller.is_final_boss_dead = true
	print("CHICON start: rust=%s low_end=%s" % [em.renderer._rs != null, preload("res://scripts/core/quality.gd").low_end()])


func _check(cond: bool, what: String) -> void:
	print("CHICON %s: %s" % ["ok  " if cond else "FAIL", what])
	if not cond:
		_ok = false


## (Elite, Boss, Challenge): aantal getekende pictogrammen (visible_instance_count is -1 zolang er nooit een was).
func _icons() -> Vector3i:
	var mm: Array = em.renderer._icon_mm
	return Vector3i(maxi((mm[0] as MultiMesh).visible_instance_count, 0), maxi((mm[1] as MultiMesh).visible_instance_count, 0),
			maxi((mm[2] as MultiMesh).visible_instance_count, 0))


func _spawn(flags: int, x: float) -> int:
	var t = em.types.get_type("GoblinWeak")
	var s: int = em.spawn_slot(t, Vector3(x, 0, 8), 0, true, flags, false, 1.0)
	em.set_speed_multiplier(s, 0.0)           # blijft staan voor de foto
	return em.slot_to_id(s)


func _process(delta: float) -> void:
	_t += delta
	match _state:
		0:
			for f in [0, Scaling.FLAG_ELITE, Scaling.FLAG_CHALLENGE, Scaling.FLAG_CHALLENGE | Scaling.FLAG_ELITE]:
				_ids.append(_spawn(f, 4.5 - 3.0 * _ids.size()))        # links naar rechts op het scherm (de camera kijkt naar +z)
			_state = 1
			_timer = _t
		1:
			if _t > _timer + 2.5:
				var n := _icons()
				print("CHICON fase 1: pictogrammen elite=%d boss=%d challenge=%d" % [n.x, n.y, n.z])
				_check(n == Vector3i(2, 0, 2), "elite 2 (Elite en Challenge+Elite), boss 0, challenge 2 (Challenge en Challenge+Elite)")
				_check_pair()
				_shot("fase1")
				_state = 2
		2:
			# fase 2: het echte altaar
			for id in _ids:
				em.damage(id, {"damage": 1e9, "source": "Test"})
			_shrine = Behaviours.instance("GameObject:ChallengeShrine@sharedassets1.assets#4191")
			stage.add_child(_shrine)
			_shrine.global_position = Vector3(10, 0, 3)
			Behaviours.attach(_shrine)
			_shrine_beh = _shrine.get_node_or_null("mb_InteractableShrineChallenge")
			_state = 3
			_timer = _t
		3:
			if _t > _timer + 1.5:
				_shrine_beh.interact(player)
				for id in _shrine_beh.enemy_ids:
					var s: int = em.id_to_slot(id)
					if s >= 0:
						em.set_speed_multiplier(s, 0.0)
				print("CHICON fase 2: altaar riep %d vijanden" % _shrine_beh.enemy_ids.size())
				_state = 4
				_timer = _t
		4:
			if _t > _timer + 2.5:
				var alive := 0
				for id in _shrine_beh.enemy_ids:
					var s: int = em.id_to_slot(id)
					if s >= 0 and em.life[s] == 1:
						alive += 1
				var n := _icons()
				print("CHICON fase 2: levend %d, pictogrammen elite=%d boss=%d challenge=%d" % [alive, n.x, n.y, n.z])
				_check(alive > 0 and n.z == alive, "een Challenge-pictogram per levende altaar-vijand")
				var n_elite := 0
				for id in _shrine_beh.enemy_ids:
					if em.get_flags(id) & Scaling.FLAG_ELITE:
						n_elite += 1
				_check(n.x == n_elite and n.y == 0, "Elite-pictogram alleen bij de altaar-vijanden met vlag Elite (%d)" % n_elite)
				var c := Vector3.ZERO
				for id in _shrine_beh.enemy_ids:
					c += em.pos[em.id_to_slot(id)] / maxf(_shrine_beh.enemy_ids.size(), 1.0)
				cam.global_position = c + Vector3(0, 8, -14)
				cam.look_at(c + Vector3(0, 2, 0), Vector3.UP)
				_shot("fase2")
				_state = 5
		5:
			for id in _shrine_beh.enemy_ids.duplicate():
				em.damage(id, {"damage": 1e9, "source": "Test"})
			_state = 6
			_timer = _t
		6:
			if _t > _timer + 3.0:
				var n := _icons()
				print("CHICON fase 3: pictogrammen elite=%d boss=%d challenge=%d, _ch=%d, beloning=%s" % [n.x, n.y, n.z,
						em.renderer._ch.size(), _shrine_beh.has_given_reward])
				_check(n == Vector3i.ZERO and em.renderer._ch.is_empty(), "alle pictogrammen weg na de dood")
				_check(_shrine_beh.has_given_reward, "kist als beloning")
				print("CHICON RESULT: %s" % ("PASS" if _ok else "FAIL"))
				_state = 7
				get_tree().quit(0 if _ok else 1)


## Challenge + Elite: de twee pictogrammen liggen (size + padding) = 0,85 uit elkaar, evenwijdig aan het scherm, met het
## midden boven het hoofd; Challenge alleen of Elite alleen: midden boven het hoofd.
func _check_pair() -> void:
	var r: Node = em.renderer
	var ie := _icon_pos(r._icon_e, 1)       # Elite + Challenge: het tweede Elite-pictogram
	var ic0 := _icon_pos(r._icon_c, 0)      # alleen Challenge
	var ic1 := _icon_pos(r._icon_c, 1)      # Challenge + Elite
	var right := cam.global_transform.basis.x
	var d := ie - ic1
	_check(absf(d.length() - 0.85) < 0.01 and absf(d.dot(right) - 0.85) < 0.01,
			"Challenge + Elite: %.3f uit elkaar, langs het scherm, Elite rechts (verwacht 0,85)" % d.length())
	var mid := (ie + ic1) * 0.5
	var spot: Vector3 = em.pos[em.id_to_slot(_ids[3])]
	_check(absf(mid.x - spot.x) < 0.02 and absf(mid.z - spot.z) < 0.02, "het paar staat midden boven het hoofd")
	var spot2: Vector3 = em.pos[em.id_to_slot(_ids[2])]
	_check(absf(ic0.x - spot2.x) < 0.02 and absf(ic0.z - spot2.z) < 0.02, "Challenge alleen: midden boven het hoofd")
	var el_alone := _icon_pos(r._icon_e, 0)
	var spot1: Vector3 = em.pos[em.id_to_slot(_ids[1])]
	_check(absf(el_alone.x - spot1.x) < 0.02 and absf(el_alone.z - spot1.z) < 0.02, "Elite alleen: midden boven het hoofd")


func _icon_pos(buf: PackedFloat32Array, k: int) -> Vector3:
	return Vector3(buf[k * 12 + 3], buf[k * 12 + 7], buf[k * 12 + 11])


func _shot(nm: String) -> void:
	if _shots_dir == "":
		return
	await RenderingServer.frame_post_draw
	var img := SHOT.image(get_viewport())
	var p := _shots_dir.path_join("challenge_icons_%s.png" % nm)
	img.save_png(p)
	print("CHICON shot ", p)