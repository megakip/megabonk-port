extends Node3D
## Testscène van het vijand-onderdeel (res://scenes/enemies/test_enemies.tscn).
## Modi (na "--" op de commandoregel):
##   --perf [n=550] [s=12] [realmap]   n vijanden rond de speler, meet ms per vaste stap en fps; realmap = de echte
##                                Forest-kaart met bomen en rotsen (botsing met objecten, enemy_obstacles.gd)
##                                crowd = vaste menigte (vaste seed); mix (met crowd) = ook de uitzonderingen van
##                                _enemy_fixed_update (aanvallen, debuffs, zwart gat, teleport, despawn, BoomerSpider,
##                                onder de kaart, tijdstop), om de Rust-kern tegen GDScript te toetsen (zelfde checksum);
##                                cow = vanaf tik 200 elke tik een duplicate() van alle arrays van de kern vasthouden
##                                (zelfde checksum als zonder, en die kopieën veranderen niet mee; --rust-check ziet dit niet)
##                                fxnoise = elke tik extra EnemySpawnFx, een GPUParticles3D.new() en wisselend veel randi()
##                                op het gedeelde toeval; de vijanden hebben eigen toeval, dus zelfde checksum als zonder
##   --sim [s=120] [stage=0] [tier=0] [kill] [seed=n]   gesimuleerde stage: spawntijden en aantallen (headless +
##                                --fixed-fps 50); seed=n: herhaalbaar (zelfde zaad = zelfde spawns, voor en na vergelijken)
##   --shots <map>                screenshots van alle Bos-soorten, elites, een baas met waarschuwingen
##   --boss [stage=0] [tier=1]    baas-object: spawnen, verslaan, portaal, eindzwerm 10 s later
##   --attacks                    aanvallen van Ent1/Golem/Pig op een stilstaande speler, schade en timing
##   --freeze [nohold]            tijdstop (Time): 60 lopende goblins, dan 4 s TimeFreeze; meet per beeld hoeveel de
##                                getekende plek (prev_pos→pos, interpolatie) en de animatie nog veranderen (moet 0 zijn)
##   --obstacles [s=20] [noobj]   echte Forest-kaart: speler naast de grootste rots, 120 goblins op een ring van 30 m;
##                                meet elke tik hoe diep vijanden in objecten (laag Object) staan, wie erop staat/klimt
## Overal: -- --obst-check (raster van de obstakels, versie 4: toch elke vraag aan Jolt en tellen of het raster iets zou
## missen; 'OBSTGRID check' aan het eind, moet 0 gemist zijn) en -- --no-obst-grid (zonder raster, zoals versie 3).
## mapseed=n (bij realmap en --obstacles): vaste kaart (zaad via BenchGate.map_seed) en vaste plekken: herhaalbaar, dus
## dezelfde checksum met en zonder raster, Rust en GDScript, oude en nieuwe kern (het raster op een echte kaart toetsen).
## Uitvoer naar stdout ("ENEMYTEST ...") en, bij --shots, PNG's in de opgegeven map. --perf en --sim schrijven ook
## 'perf interval:' / 'sim tick' (EnemyManager.prof_interval: gemiddelden over het meetvenster).

const SHOT := preload("res://scripts/tools/shot.gd")   # schermfoto in sRGB (2D mengt lineair)
const ENEMIES_SCENE := "res://scenes/enemies/enemies.tscn"
const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const FOREST_TYPES := ["GoblinWeak", "GoblinStrong", "GoblinTank", "Slime", "Bee", "BoomerSpider", "Golem",
	"Skeleton", "SkeletonArmored", "Ghoul", "Miniboss_Golem", "Miniboss_Pig", "EntStage1", "EntStage2", "EntStage3",
	"SkeletonGold", "SkeletonXp", "Ghost", "GhostGreater", "GhostPurple", "GhostRed"]

var stage: Node3D = null
var map: Node3D = null
var player: Node3D = null
var em: Node = null
var cam: Camera3D = null
var mode := ""
var _map_seed := -1                    # mapseed=n: vaste kaart en vaste plekken (-1 = zoals altijd)
var args: PackedStringArray
var _t := 0.0
var _done := false
var _log: Array = []
var _first_type := {}
var _last_report := -1.0
var _kill := false
var _shots_dir := ""
var _state := 0
var _timer := 0.0


func _ready() -> void:
	args = OS.get_cmdline_user_args()
	for m in ["--perf", "--sim", "--shots", "--boss", "--attacks", "--debuffs", "--challenge", "--teleport", "--obstacles", "--freeze"]:
		if args.has(m):
			mode = m
	if mode == "":
		mode = "--perf"
	var stage_idx := 0
	var tier := 0
	if mode == "--sim":
		stage_idx = int(_arg(2, "0"))
		tier = int(_arg(3, "0"))
		_kill = args.has("kill")
	if mode == "--boss":
		stage_idx = int(_arg(1, "0"))
		tier = int(_arg(2, "1"))
	Run.character = "Fox"
	Run.map_name = "MapForest"
	Run.tier = tier
	Run.stage_index = stage_idx
	Run.in_run = true
	Run.final_boss_stage = false
	PlayerStats.reset()
	MyTime.on_new_run()
	for a in args:
		if a.begins_with("mapseed="):
			_map_seed = int(a.substr(8))
	if _map_seed >= 0:
		# Map.build vraagt het zaad aan BenchGate (seed_for_map); het gedeelde toeval ook vast
		const BG := "res://scripts/tools/bench_gate.gd"
		var bg: Variant = load(BG) if ResourceLoader.exists(BG) else null
		if bg is GDScript:
			(bg as GDScript).set("map_seed", _map_seed)
		seed(_map_seed)
	_build_world()
	if _map_seed >= 0:
		em.seed_enemy_rng(_map_seed)
		print("ENEMYTEST mapseed=%d" % _map_seed)
	match mode:
		"--perf":
			_start_perf()
		"--sim":
			_start_sim()
		"--shots":
			_shots_dir = _arg(1, "user://mb_enemies")
			DirAccess.make_dir_recursive_absolute(_shots_dir)
			_start_shots()
		"--boss":
			_start_boss()
		"--attacks":
			_start_attacks()
		"--debuffs":
			_start_debuffs()
		"--challenge":
			_start_challenge()
		"--teleport":
			_start_teleport()
		"--obstacles":
			_start_obstacles()
		"--freeze":
			_start_freeze()


func _arg(k: int, def: String) -> String:
	var i := args.find(mode)
	if i + k < args.size() and not args[i + k].begins_with("--"):
		return args[i + k]
	return def


func _build_world() -> void:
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
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	stage.add_child(sun)
	var real := args.has("realmap") or mode == "--obstacles"
	var spawn_at := Vector3(35, 0, 0)
	if real:
		map = (load("res://scenes/map/map.tscn") as PackedScene).instantiate()
		map.name = "Map"
		stage.add_child(map)
		var info: Dictionary = map.build(Run.stage_data())
		spawn_at = info.get("spawn_position", spawn_at)
		print("ENEMYTEST realmap obstacles=%s decorations=%s" % [map.stats.get("obstacles"), map.stats.get("decorations")])
	else:
		map = Node3D.new()
		map.set_script(load("res://scripts/enemies/test/test_map.gd"))
		map.name = "Map"
		stage.add_child(map)
	stage.map = map
	player = Node3D.new()
	player.set_script(load("res://scripts/enemies/test/test_player.gd"))
	player.name = "Player"
	stage.add_child(player)
	stage.player = player
	player.global_position = spawn_at
	em = (load(ENEMIES_SCENE) as PackedScene).instantiate()
	em.name = "Enemies"
	stage.add_child(em)
	if not em.has_method("spawn_slot"):
		push_error("ENEMYTEST: enemy_manager.gd laadt niet")
		get_tree().quit(1)
		return
	stage.enemies = em
	cam = Camera3D.new()
	cam.fov = 75.0
	cam.far = 800.0
	stage.add_child(cam)
	cam.current = true
	Events.enemy_died.connect(func(id, p, n, f): _log.append("%7.2f died %s flags %d" % [MyTime.stage_timer, n, f]))
	em.new_enemy_type.connect(func(n): _note("new enemy type " + n))
	em.swarm_started.connect(func(): _note("swarm started"))
	em.miniboss_spawned.connect(func(n): _note("miniboss " + n))
	Events.final_swarm_started.connect(func(): _note("FINAL SWARM started"))
	Events.boss_defeated.connect(func(b): _note("boss_defeated(%s)" % b))
	Events.portal_opened.connect(func(): _note("portal opened"))
	Events.boss_spawned.connect(func(_b): _note("boss_spawned"))


func _note(s: String) -> void:
	print("ENEMYTEST %8.2f  %s" % [MyTime.stage_timer, s])


func _start_timers() -> void:
	MyTime.start_stage_timers()


func _process(delta: float) -> void:
	_t += delta
	if cam and player:
		var pc: Vector3 = player.global_position
		if mode == "--shots" or mode == "--attacks":
			pass
		else:
			cam.global_position = pc + Vector3(0, 30, 28)
			cam.look_at(pc + Vector3(0, 1.5, 0), Vector3.UP)
	match mode:
		"--perf":
			_perf_process(delta)
		"--sim":
			_sim_process()
		"--shots":
			_shots_process(delta)
		"--boss":
			_boss_process(delta)
		"--attacks":
			_attacks_process(delta)
		"--debuffs":
			_debuffs_process(delta)
		"--challenge":
			_challenge_process(delta)
		"--teleport":
			_teleport_process(delta)
		"--obstacles":
			_obstacles_process(delta)
		"--freeze":
			_freeze_process(delta)


# ---------------------------------------------------------------------------------------------------------------------
var _perf_n := 550
var _perf_len := 12.0
var _perf_samples := PackedFloat32Array()
var _render_samples := PackedFloat32Array()
var _fps_samples := PackedFloat32Array()
var _frame_ms := PackedFloat32Array()
var _perf_started := false


func _start_perf() -> void:
	_perf_n = int(_arg(1, "550"))
	if args.has("noobj"):
		em.obstacles.enabled = false        # vergelijken: zonder botsing met objecten
	_perf_len = float(_arg(2, "12"))
	_start_timers()
	# geen eigen stroom: alleen de testvijanden (de oproepers uit)
	em.summoner_controller.try_stop_summoners()
	em.summoner_controller.is_final_boss_dead = true
	var types := ["GoblinWeak", "GoblinStrong", "Skeleton", "Ghoul", "Slime", "Bee", "Golem", "GoblinTank", "SkeletonArmored"]
	# crowd: een dichte menigte zoals de eindzwerm (speler staat stil, vijanden op een schijf om hem heen; vaste seed)
	var crowd := args.has("crowd")
	_mix = args.has("mix")
	_cow = args.has("cow")
	_fxnoise = args.has("fxnoise")
	if _mix:
		types = ["GoblinWeak", "GoblinStrong", "Skeleton", "Ghoul", "Slime", "Bee", "Golem", "BoomerSpider",
			"SkeletonGold", "Bandit", "SkeletonXp", "GoblinTank"]
	if crowd:
		player.auto_move = false
		seed(12345)
		em.seed_enemy_rng(12345)          # de vijanden hebben eigen toeval (EnemyManager.enemy_rng, 19-10)
	# de plekken ook uit het vijand-toeval: zo veranderen effecten (gedeeld toeval) ze niet
	var er: RandomNumberGenerator = em.enemy_rng
	var c: Vector3 = player.global_position
	for k in _perf_n:
		var t = em.types.get_type(types[k % types.size()])
		var a := er.randf() * TAU
		var d := er.randf_range(3.0, 3.0 + 1.2 * sqrt(float(_perf_n))) if crowd else er.randf_range(8.0, 45.0)
		if _mix and k % 8 == 3:
			d = er.randf_range(120.0, 220.0)      # ver weg: teleport-pogingen (drempel 75-150 m)
		var p := Vector3(c.x + cos(a) * d, 0.0, c.z + sin(a) * d)
		p.y = map.ground_height(p.x, p.z)
		if is_nan(p.y):
			p.y = 0.0
		em.spawn_slot(t, p, 0, true, 1 if k % 25 == 0 else 0, false, 1.0)
	print("ENEMYTEST perf spawned ", em.alive_count())


var _mix := false
var _mix_n := 0
var _cow := false
var _cow_n := 0
var _cow_held: Array = []
var _cow_copy := PackedVector3Array()
var _cow_bytes := PackedByteArray()
var _fxnoise := false
var _fxn := 0


func _physics_process(_d: float) -> void:
	if _mix and mode == "--perf" and not _done:
		_mix_step()
	if _cow and mode == "--perf" and not _done:
		_cow_step()
	if _fxnoise and mode == "--perf" and not _done:
		_fxnoise_step()


## fxnoise (19-10): elke vaste stap extra werk op het gedeelde toeval van Godot, zoals effecten, klanken en wapens dat doen:
## twee EnemySpawnFx zonder klank (die vullen ook het plafond van 20, dus spawnende vijanden krijgen dan geen effect en
## geen klank; een klank die bij het afsluiten nog speelt geeft een lek-melding), een
## losse GPUParticles3D.new() (trekt altijd een getal, ook met use_fixed_seed) en 0-4 keer randi(). De vijanden trekken
## uit hun eigen toeval (EnemyManager.enemy_rng), dus de checksum moet gelijk zijn aan die zonder fxnoise.
func _fxnoise_step() -> void:
	_fxn += 1
	var c: Vector3 = player.global_position
	for k in 2:
		var p := c + Vector3(randf_range(-8.0, 8.0), 0.0, randf_range(-8.0, 8.0))
		UnityFx.spawn(PREFAB_AUDIO.ENEMY_SPAWN, Transform3D(Basis.IDENTITY, p), null, {"timeout": 2.0, "silent": true})
	var gp := GPUParticles3D.new()
	gp.free()
	for k in _fxn % 5:
		randi()


## cow: houdt GDScript een duplicate() van een gedeelde array vast (zoals meter.gd met gen), dan moet de Rust-kern de
## buffer eerst losmaken (shared.rs valid, copy-on-write). Anders schrijft hij ook in de kopie, en na de eerste
## schrijfactie van GDScript in de oude buffer (fout van 19-10, gevonden in de review).
func _cow_step() -> void:
	_cow_n += 1
	if _cow_n < 200:
		return
	if _cow_n == 200:
		_cow_copy = em.pos.duplicate()
		_cow_bytes = _cow_copy.to_byte_array()
	var cp: Array = []
	for a in em._rs_arrays():
		cp.append(a.duplicate())
	_cow_held = cp


## Elke vaste stap iets dat een uitzondering in _enemy_fixed_update geeft, in een vaste volgorde (zelfde in Rust en GDScript).
func _mix_step() -> void:
	_mix_n += 1
	var ids: PackedInt32Array = em.ids_of_alive()
	if ids.is_empty():
		return
	var pc: Vector3 = player.global_position
	if _mix_n % 25 == 0:
		var names := ["Poison", "Freeze", "Stun", "Burn", "Echo", "Bloodmark"]
		for k in range((_mix_n / 25) % 7, ids.size(), 7):
			em.apply_debuff(ids[k], names[(k + _mix_n) % names.size()], {"duration": 1.5, "stacks": 1, "damage": 2.0})
	if _mix_n % 40 == 0:
		for k in range((_mix_n / 40) % 5, ids.size(), 5):
			var a := float(k) * 0.7
			em.knockback(ids[k], Vector3(cos(a), 0.3, sin(a)) * 4.0)
	if _mix_n % 60 == 0:
		em.suck(ids[(_mix_n / 60 * 13) % ids.size()], pc + Vector3(3.0, 0.0, 0.0))
	if _mix_n % 60 == 45:
		for id in ids:
			em.stop_suck(id)
	if _mix_n % 75 == 0:
		var s: int = em.id_to_slot(ids[(_mix_n / 75 * 17) % ids.size()])
		if s >= 0:
			em.pos[s] = Vector3(em.pos[s].x, -500.0, em.pos[s].z)     # onder de kaart: VerifyPosition
	if _mix_n % 100 == 0:
		em.set_speed_multiplier_id(ids[(_mix_n / 100 * 7) % ids.size()], 0.6)
	if _mix_n == 300:
		em.time_freeze(1.5)


func _perf_process(delta: float) -> void:
	if _t > 4.0 and not _perf_started:
		_perf_started = true
		if em.has_method("prof_interval"):
			em.prof_interval()          # vanaf hier middelen (gemiddelde over het meetvenster)
	if _t > 4.0:
		_perf_samples.append(em.last_tick_usec / 1000.0)
		_render_samples.append(em.last_render_usec / 1000.0)
		_fps_samples.append(Engine.get_frames_per_second())
		_frame_ms.append(delta * 1000.0)
	if _t > 4.0 + _perf_len and not _done:
		_done = true
		var s := _stats(_perf_samples)
		var r := _stats(_render_samples)
		var f := _stats(_frame_ms)
		print("ENEMYTEST perf alive=%d tick_ms avg=%.3f p95=%.3f max=%.3f | render_ms avg=%.3f p95=%.3f | frame_ms avg=%.2f p95=%.2f | fps(avg engine)=%.1f | contact_hits=%d" % [
			em.alive_count(), s[0], s[1], s[2], r[0], r[1], f[0], f[1], _stats(_fps_samples)[0], player.health.contact_hits])
		var pr := ""
		for k in em.prof:
			pr += "%s=%.0fus " % [k, em.prof[k]]
		print("ENEMYTEST perf parts: ", pr)
		if em.has_method("prof_interval"):
			var pi: Dictionary = em.prof_interval()
			var pis := ""
			for k in pi:
				pis += "%s=%.1f " % [k, float(pi[k])]
			print("ENEMYTEST perf interval: ", pis)
		# controlegetal van alle plekken en snelheden: met --fixed-fps gelijk zolang de simulatie precies gelijk blijft
		var ck := 0.0
		for i in em.alive:
			ck += em.pos[i].x * 1.0 + em.pos[i].y * 3.0 + em.pos[i].z * 7.0 + em.vel[i].x * 11.0 + em.vel[i].z * 13.0
		print("ENEMYTEST perf checksum=%.9f hits=%d" % [ck, player.health.contact_hits])
		var rs: PackedFloat32Array = em.renderer.get("_scratch")
		var rck := 0.0
		for q in rs.size():
			rck += rs[q] * float(q % 17 + 1)
		print("ENEMYTEST perf render_checksum=%.6f" % rck)
		if _cow:
			print("ENEMYTEST perf cow: kopie van pos (tik 200) %s" % ("gelijk" if _cow_copy.to_byte_array() == _cow_bytes else "VERANDERD"))
		if args.has("shot"):
			_shots_dir = "user://mb_enemies"
			DirAccess.make_dir_recursive_absolute(_shots_dir)
			await _shot("perf_crowd")
		get_tree().quit()


func _stats(a: PackedFloat32Array) -> Array:
	if a.is_empty():
		return [0.0, 0.0, 0.0]
	var b := a.duplicate()
	b.sort()
	var sum := 0.0
	for v in b:
		sum += v
	return [sum / b.size(), b[int(b.size() * 0.95) - 1 if b.size() > 1 else 0], b[b.size() - 1]]


# ---------------------------------------------------------------------------------------------------------------------
var _sim_len := 120.0
var _kill_timer := 0.0
var _sim_tick_ms := PackedFloat32Array()
var _sim_max_alive := 0


func _start_sim() -> void:
	_sim_len = float(_arg(1, "120"))
	em.log_spawns = true
	player.speed = 7.0
	_start_timers()
	for a in args:
		if a.begins_with("start="):
			MyTime.stage_timer = float(a.substr(6))
		if a.begins_with("seed="):
			# herhaalbaar (19-10, Switch-test 4): zelfde zaad = zelfde spawns, om de oproepers voor en na te vergelijken
			seed(int(a.substr(5)))
			em.seed_enemy_rng(int(a.substr(5)))
	if em.has_method("prof_interval"):
		em.prof_interval()
	print("ENEMYTEST sim stage=%d tier=%d len=%.0f kill=%s" % [Run.stage_index, Run.tier, _sim_len, _kill])


func _sim_process() -> void:
	var t := MyTime.stage_timer
	# spawn-log van de manager verwerken
	while not em.spawn_log.is_empty():
		var line: String = em.spawn_log.pop_front()
		if line.contains("spawn "):
			var nm := line.get_slice("spawn ", 1).get_slice(" ", 0)
			if not _first_type.has(nm):
				_first_type[nm] = float(line.get_slice(" ", 0).strip_edges() if false else line.substr(0, 8).strip_edges())
				_note("first %s" % nm)
		elif line.contains("spawn failed") and t > 599.0 and t < 603.0:
			print("ENEMYTEST log ", line)
		elif not line.contains("spawn failed"):
			print("ENEMYTEST log ", line)
	_sim_tick_ms.append(em.last_tick_usec / 1000.0)
	_sim_max_alive = maxi(_sim_max_alive, em.alive_count())
	if int(t / 10.0) != int(_last_report / 10.0) or _last_report < 0.0:
		_last_report = t
		var ss = em.summoner_controller.stage_summoner
		print("ENEMYTEST %8.2f alive=%d num=%d credits=%.2f target=%d cr/s=%.2f types=%s" % [t, em.alive_count(),
			em.num_enemies, ss.credits if ss else 0.0, ss.get_num_target_enemies() if ss else 0,
			ss.get_base_credits_per_second() * ss.get_multiplier() if ss else 0.0, ss.current_enemies if ss else []])
		if em.has_method("prof_interval"):
			var pi: Dictionary = em.prof_interval()
			if int(pi.get("ticks", 0)) > 0:
				print("ENEMYTEST sim tick %.1f us, summon %.1f us, integrate %.1f us (gemiddeld over %d tikken)" % [
					float(pi["tick"]), float(pi["summon"]), float(pi["integrate"]), int(pi["ticks"])])
	if _kill:
		_kill_timer += MyTime.delta
		if _kill_timer >= 0.25:
			_kill_timer = 0.0
			# nagebootste wapens: alles binnen 9 m van de speler krijgt 25 schade
			for id in em.query_sphere(player.global_position + Vector3.UP * 1.5, 9.0):
				em.damage(id, {"damage": 25.0, "source": "Test", "flags": 0, "knockback": 1.0,
					"direction": (em.get_position(id) - player.global_position).normalized()})
	if t >= _sim_len and not _done:
		_done = true
		var s := _stats(_sim_tick_ms)
		print("ENEMYTEST sim end t=%.2f alive=%d max_alive=%d deaths=%d tick_ms avg=%.3f p95=%.3f max=%.3f contact_hits=%d dmg_taken=%.0f" % [
			t, em.alive_count(), _sim_max_alive, em.deaths, s[0], s[1], s[2], player.health.contact_hits, player.health.damage_total])
		var keys := _first_type.keys()
		keys.sort_custom(func(a, b): return _first_type[a] < _first_type[b])
		for k in keys:
			print("ENEMYTEST first-appearance %-18s %7.2f" % [k, _first_type[k]])
		get_tree().quit()


# ---------------------------------------------------------------------------------------------------------------------
var _shot_k := 0


func _start_shots() -> void:
	player.auto_move = false
	player.global_position = Vector3(0, 0, -20)
	_start_timers()
	em.summoner_controller.try_stop_summoners()
	em.summoner_controller.is_final_boss_dead = true
	# een rij van elke soort (de spelertest-capsule staat links), plus elites
	var x := -40.0
	for n in FOREST_TYPES:
		var t = em.types.get_type(n)
		if t == null:
			continue
		var s: int = em.spawn_slot(t, Vector3(x, 0, 10), 0, true, 0, false, 1.0)
		em.allow_attacks[s] = 0
		x += 4.0 + t.collider_radius * t.renderer_scale * 2.0
	_timer = 0.0


func _shots_process(delta: float) -> void:
	_timer += delta
	match _state:
		0:
			# wachten tot ze uit de grond zijn opgekomen; de speler staat stil buiten bereik
			if _timer > 2.6:
				# alle vijanden stil zetten om ze te bekijken
				for i in em.alive:
					em.state[i] = 2
				_state = 1
				_timer = 0.0
		1:
			_shoot_row()
		2:
			if _timer > 0.5:
				_state = 9
				await _shot("crowd")
				_state = 3
				_timer = 0.0
				_start_boss_warnings()
		3:
			if _timer > 1.8:
				_shot("boss_attack")
				_state = 4
				_timer = 0.0
		4:
			if _timer > 1.2:
				_shot("boss_attack2")
				get_tree().quit()


func _shoot_row() -> void:
	# kamera langs de rij
	var xs := [-40.0, -10.0, 25.0, 65.0]
	if _shot_k < xs.size():
		cam.global_position = Vector3(xs[_shot_k] + 6.0, 6.0, -10.0)
		cam.look_at(Vector3(xs[_shot_k] + 6.0, 3.0, 10.0), Vector3.UP)
		if _timer > 0.3:
			_shot("row_%d" % _shot_k)
			_shot_k += 1
			_timer = 0.0
	else:
		# een menigte rond de speler, met elites
		for i in em.alive.duplicate():
			em._release(i)
		var c: Vector3 = player.global_position
		var names := ["GoblinWeak", "GoblinStrong", "Skeleton", "Ghoul", "Slime", "Bee", "Golem"]
		for k in 160:
			var t = em.types.get_type(names[k % names.size()])
			var a := randf() * TAU
			var d := randf_range(4.0, 22.0)
			em.spawn_slot(t, Vector3(c.x + cos(a) * d, 0, c.z + sin(a) * d), 0, true, 1 if k % 12 == 0 else 0, false, 1.0)
		cam.global_position = c + Vector3(0, 16, 24)
		cam.look_at(c + Vector3(0, 1.5, 0), Vector3.UP)
		_state = 2
		_timer = -2.0


func _start_boss_warnings() -> void:
	for i in em.alive.duplicate():
		em._release(i)
	player.global_position = Vector3(0, 0, 0)
	var ent = em.types.get_type("EntStage1")
	var s: int = em.spawn_boss(ent, -1, 4, Vector3(0, 0, 25), 1.0)
	em._teleport_arrive(s)
	em.tp_phase[s] = 0
	em.sink[s] = 0.0
	em.state[s] = 0
	em._update_player_cache()
	em.dist[s] = 25.0
	var lines: Dictionary = {}
	for a in ent.attacks:
		if a["attackName"] == "RootAttackLines3":
			lines = a
	var AC := load("res://scripts/enemies/special_attack_controller.gd")
	AC.spawn_attack(em, lines, s, em.slot_to_id(s))
	for a in ent.attacks:
		if a["attackName"] == "RootAttackContinous":
			AC.spawn_attack(em, a, s, em.slot_to_id(s))
	cam.global_position = Vector3(-26, 22, -16)
	cam.look_at(Vector3(0, 0, 14), Vector3.UP)


func _shot(nm: String) -> void:
	await RenderingServer.frame_post_draw
	var img := SHOT.image(get_viewport())
	var p := _shots_dir.path_join("enemies_%s.png" % nm)
	img.save_png(p)
	print("ENEMYTEST shot ", p)


# ---------------------------------------------------------------------------------------------------------------------
var _spawner: Node3D = null
var _spawner_beh: Node = null
var _boss_dead_at := -1.0


func _start_boss() -> void:
	player.auto_move = false
	player.global_position = Vector3(0, 0, 0)
	_start_timers()
	# een BossSpawner-prefab met Behaviours.attach (zoals de kaart dat doet)
	_spawner = Behaviours.instance("GameObject:BossSpawner@sharedassets2.assets#816")
	if _spawner == null:
		print("ENEMYTEST boss: geen BossSpawner-prefab")
		get_tree().quit()
		return
	stage.add_child(_spawner)
	_spawner.global_position = Vector3(0, 0, 10)
	var n := Behaviours.attach(_spawner)
	_spawner_beh = _spawner.get_node_or_null("mb_InteractableBossSpawner")
	print("ENEMYTEST boss: attached %d behaviours, spawner=%s portal=%s" % [n, _spawner_beh != null,
		_spawner.get_node_or_null("PortalBlue/mb_InteractablePortal") != null])
	Events.boss_health_changed.connect(func(c, m, nm): if int(c) % 1000 == 0 or c <= 0: _note("boss hp %.0f/%.0f %s" % [c, m, nm]))


func _boss_process(_delta: float) -> void:
	var t := MyTime.stage_timer
	match _state:
		0:
			if t > 5.0:
				print("ENEMYTEST boss: prompt=", _spawner_beh.prompt_text(), " can=", _spawner_beh.can_interact(player))
				_spawner_beh.interact(player)
				_state = 1
				_timer = t
		1:
			# na de opkomst (2 s) de baas doodmaken
			if t > _timer + 3.0:
				for id in _spawner_beh.boss_ids:
					print("ENEMYTEST boss: %s hp=%.0f max=%.0f at %s" % [em.get_data_name(id), em.get_hp(id), em.get_max_hp(id), em.get_position(id)])
					em.damage(id, {"damage": 1e9, "source": "Test", "flags": 0})
				_state = 2
		2:
			if _spawner_beh.defeated:
				_boss_dead_at = t
				print("ENEMYTEST boss: defeated, stage timer now %.2f, portal can_interact=%s" % [t,
					_spawner.get_node("PortalBlue/mb_InteractablePortal").can_interact(player) if _spawner.get_node_or_null("PortalBlue/mb_InteractablePortal") else "n/a"])
				_state = 3
		3:
			if em.is_final_swarm():
				print("ENEMYTEST boss: final swarm at stage timer %.2f (%.2f s after boss death)" % [t, t - _boss_dead_at])
				_state = 4
				_timer = t
		4:
			if t > _timer + 3.0:
				print("ENEMYTEST boss: alive=%d max=%d" % [em.alive_count(), em.get_num_max_enemies()])
				get_tree().quit()


# ---------------------------------------------------------------------------------------------------------------------
func _start_attacks() -> void:
	player.auto_move = false
	player.global_position = Vector3(0, 0, 0)
	_start_timers()
	em.summoner_controller.try_stop_summoners()
	em.summoner_controller.is_final_boss_dead = true
	for nm in ["EntStage1", "Miniboss_Golem", "Miniboss_Pig"]:
		var t = em.types.get_type(nm)
		var a := randf() * TAU
		em.spawn_boss(t, -1, 4 if nm.begins_with("Ent") else 16, Vector3(cos(a) * 30, 0, sin(a) * 30), 1.0)
	Events.player_damaged.connect(func(a, s): pass)
	cam.global_position = Vector3(0, 45, 40)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	_timer = 0.0


var _last_hits := 0


func _attacks_process(_delta: float) -> void:
	var h = player.health
	if h.hits != _last_hits:
		_last_hits = h.hits
		var dc: Dictionary = h.last_dc
		_note("player hit #%d dmg=%.1f kb=%.1f flags=%d contact=%s attacker=%s" % [h.hits, dc.get("damage", 0.0),
			dc.get("knockback", 0.0), dc.get("flags", 0), dc.get("contact", false), em.get_data_name(int(dc.get("attacker_id", -1)))])
	if MyTime.stage_timer > 40.0:
		print("ENEMYTEST attacks end: hits=%d contact=%d damage=%.0f warnings_active=%d" % [h.hits, h.contact_hits, h.damage_total, em.fx.active_warnings()])
		get_tree().quit()


# ---------------------------------------------------------------------------------------------------------------------
var _dids: Array = []
var _dstart: Array = []


func _start_debuffs() -> void:
	player.auto_move = false
	player.global_position = Vector3(0, 0, 0)
	_start_timers()
	em.summoner_controller.try_stop_summoners()
	em.summoner_controller.is_final_boss_dead = true
	var t = em.types.get_type("GoblinWeak")
	for k in 6:
		var s: int = em.spawn_slot(t, Vector3(-30.0 + k * 6.0, 0, 30), 0, true, 0, false, 1.0)
		_dids.append(em.slot_to_id(s))
	_timer = 0.0


func _debuffs_process(_delta: float) -> void:
	var t := MyTime.stage_timer
	match _state:
		0:
			if t > 1.0:
				# 0 niets, 1 Stun, 2 Freeze, 3 Burn, 4 Poison 3 stapels, 5 knockback
				em.apply_debuff(_dids[1], "Stun", {"duration": 3.0})
				em.apply_debuff(_dids[2], "Freeze", {"duration": 3.0})
				em.apply_debuff(_dids[3], "Burn", {"duration": 3.0, "damage": 1.0})
				em.apply_debuff(_dids[4], "Poison", {"duration": 3.0, "stacks": 3})
				em.damage(_dids[5], {"damage": 0.5, "knockback": 3.0, "direction": Vector3(0, 0, 1), "source": "Test"})
				for id in _dids:
					_dstart.append([em.get_position(id), em.get_hp(id)])
				_timer = t
				_state = 1
		1:
			if t > _timer + 2.0:
				var names := ["none", "stun", "freeze", "burn", "poison", "knockback"]
				for k in _dids.size():
					var id: int = _dids[k]
					var p0: Vector3 = _dstart[k][0]
					print("ENEMYTEST debuff %-9s moved=%.2f m in 2 s hp %.2f -> %.2f mask=%d" % [names[k],
						Vector2(em.get_position(id).x - p0.x, em.get_position(id).z - p0.z).length(), _dstart[k][1], em.get_hp(id), em.debuff_mask[id & 1023]])
				# cap: 16 keer Stun → de 16e wordt afgewezen
				for n in 16:
					em.apply_debuff(_dids[0], "Stun", {"duration": 0.5})
					em._enemy_fixed_update(_dids[0] & 1023, MyTime.time)
				print("ENEMYTEST debuff stun count=%d (cap 15)" % em.debuff_counts[_dids[0] & 1023][8])
				get_tree().quit()


# ---------------------------------------------------------------------------------------------------------------------
var _shrine: Node3D = null
var _shrine_beh: Node = null


func _start_challenge() -> void:
	player.auto_move = false
	player.global_position = Vector3(0, 0, 0)
	_start_timers()
	_shrine = Behaviours.instance("GameObject:ChallengeShrine@sharedassets1.assets#4191")
	stage.add_child(_shrine)
	_shrine.global_position = Vector3(10, 0, 10)
	Behaviours.attach(_shrine)
	_shrine_beh = _shrine.get_node_or_null("mb_InteractableShrineChallenge")
	print("ENEMYTEST challenge: behaviour=%s prompt=%s" % [_shrine_beh != null, _shrine_beh.prompt_text() if _shrine_beh else ""])


func _challenge_process(_delta: float) -> void:
	var t := MyTime.stage_timer
	match _state:
		0:
			if t > 30.0 and _shrine_beh:
				_shrine_beh.interact(player)
				var names := []
				for id in _shrine_beh.enemy_ids:
					names.append("%s f=%d hp=%.0f" % [em.get_data_name(id), em.get_flags(id), em.get_max_hp(id)])
				print("ENEMYTEST challenge: spawned %d: %s" % [_shrine_beh.enemy_ids.size(), names])
				_state = 1
				_timer = t
		1:
			if t > _timer + 2.0:
				for id in _shrine_beh.enemy_ids.duplicate():
					em.damage(id, {"damage": 1e9, "source": "Test"})
				_state = 2
				_timer = t
		2:
			if t > _timer + 1.0:
				print("ENEMYTEST challenge: rewarded=%s left=%d" % [_shrine_beh.has_given_reward, _shrine_beh.enemy_ids.size()])
				get_tree().quit()


# ---------------------------------------------------------------------------------------------------------------------
var _tp_id := -1
var _tp_last := Vector3.ZERO


func _start_teleport() -> void:
	player.auto_move = false
	player.global_position = Vector3(0, 0, 0)
	_start_timers()
	em.summoner_controller.try_stop_summoners()
	em.summoner_controller.is_final_boss_dead = true
	var t = em.types.get_type("Golem")
	var s: int = em.spawn_slot(t, Vector3(-148, 0, 20), 0, true, 0, false, 1.0)
	em.set_speed_multiplier(s, 0.0)
	em.tp_threshold[s] = 100.0
	_tp_id = em.slot_to_id(s)
	_tp_last = em.get_position(_tp_id)


func _teleport_process(_delta: float) -> void:
	var p: Vector3 = em.get_position(_tp_id)
	if p.distance_to(_tp_last) > 5.0:
		_note("teleport %s -> %s (state %d)" % [_tp_last, p, em.state[_tp_id & 1023]])
		_tp_last = p
	if MyTime.stage_timer > 25.0:
		print("ENEMYTEST teleport end pos=%s" % p)
		get_tree().quit()


# ---------------------------------------------------------------------------------------------------------------------
# --obstacles: vijanden tegen bomen en rotsen (enemy_obstacles.gd)
var _ob_len := 20.0
var _ob_q := PhysicsShapeQueryParameters3D.new()
var _ob_stats := {"samples": 0, "inside": 0, "deep": 0, "max": 0.0, "sum": 0.0, "on_obj": 0, "climb": 0}


func _start_obstacles() -> void:
	_ob_len = float(_arg(1, "20"))
	if args.has("noobj"):
		em.obstacles.enabled = false
	player.auto_move = false
	# de grootste rots (convexe botsvorm op laag Object) op de kaart
	var best: Node3D = null
	var best_v := 0.0
	var stk: Array[Node] = [map]
	while not stk.is_empty():
		var nd: Node = stk.pop_back()
		stk.append_array(nd.get_children())
		if nd is CollisionShape3D and nd.get_parent() is StaticBody3D and (nd.get_parent() as StaticBody3D).collision_layer == 1 << 12:
			var sh: Shape3D = (nd as CollisionShape3D).shape
			if sh is ConvexPolygonShape3D:
				var bb := (nd as CollisionShape3D).global_transform * sh.get_debug_mesh().get_aabb()
				if bb.size.x * bb.size.z > best_v and bb.size.y < 12.0:
					best_v = bb.size.x * bb.size.z
					best = nd as Node3D
	var c: Vector3 = player.global_position
	if best:
		var bb2 := best.global_transform * (best as CollisionShape3D).shape.get_debug_mesh().get_aabb()
		var c0 := c
		c = bb2.get_center()
		c.x += bb2.size.x * 0.5 + 2.0
		c.y = map.ground_height(c.x, c.z)
		if is_nan(c.y):
			# rots aan de kaartrand: de andere kant, anders het startpunt (een speler op NAN geeft NAN-vragen aan Jolt;
			# één keer hing --obstacles met foutregels over look_at en Basis, mogelijk hierdoor [A])
			c.x -= bb2.size.x + 4.0
			c.y = map.ground_height(c.x, c.z)
			if is_nan(c.y):
				c = c0
		print("ENEMYTEST obstacles rock aabb=%s player=%s" % [bb2, c])
	player.global_position = c
	_start_timers()
	em.summoner_controller.try_stop_summoners()
	em.summoner_controller.is_final_boss_dead = true
	for k in 120:
		var a := TAU * k / 120.0
		var p := Vector3(c.x + cos(a) * 30.0, 0.0, c.z + sin(a) * 30.0)
		p.y = map.ground_height(p.x, p.z)
		if is_nan(p.y):
			continue
		em.spawn_slot(em.types.get_type("GoblinWeak"), p, 0, true, 0, false, 1.0)
	_ob_q.collision_mask = 1 << 12
	_ob_q.margin = 0.0
	print("ENEMYTEST obstacles spawned ", em.alive_count(), " noobj=", args.has("noobj"))


func _obstacles_process(_delta: float) -> void:
	if _t > 3.0 and not _done:
		var sp := get_viewport().find_world_3d().direct_space_state
		for k in em.alive.size():
			var i: int = em.alive[k]
			if em.life[i] != 1 or em.state[i] == 1:
				continue
			_ob_q.shape_rid = em.obj_shape[i]
			_ob_q.transform = Transform3D(Basis.IDENTITY, em.pos[i] + Vector3(0, em.cc_y[i], 0))
			var res := sp.collide_shape(_ob_q, 4)
			var d := 0.0
			for j in range(0, res.size(), 2):
				d = maxf(d, (res[j + 1] - res[j]).length())
			_ob_stats.samples += 1
			if d > 0.05:
				_ob_stats.inside += 1
			if d > 0.3:
				_ob_stats.deep += 1
				if args.has("dbg") and int(_ob_stats.deep) % 200 == 1:
					var bn := Vector3.ZERO
					for j in range(0, res.size(), 2):
						if (res[j + 1] - res[j]).length() >= d - 1e-4:
							bn = (res[j + 1] - res[j]) / d
					var gg: float = map.ground_height(em.pos[i].x, em.pos[i].z)
					var ri := sp.get_rest_info(_ob_q)
					var co: Object = instance_from_id(int(ri.get("collider_id", 0))) if not ri.is_empty() else null
					var pp: Vector3 = em.pos[i] + bn * d
					print("ENEMYTEST   by %s (%s) shape=%s g_out=%.2f g_here=%.2f" % [co.get_parent().name if co else "?", co.get_parent().get_parent().name if co else "?",
						(co.get_child(0) as CollisionShape3D).shape.get_class() if co and co.get_child_count() > 0 else "?", map.ground_height(pp.x, pp.z), gg])
					print("ENEMYTEST deep t=%.2f slot=%d d=%.2f n=%s above=%.2f vy=%.2f climb=%d on=%d st=%d vel=%s r=%.2f h=%.2f" % [
						_t, i, d, bn, em.pos[i].y - em.root_off[i] - gg, em.vy[i], em.climbing[i], em.on_obj[i], em.state[i], em.vel[i], em.radius[i], em.height[i]])
			_ob_stats.max = maxf(_ob_stats.max, d)
			_ob_stats.sum += d
			_ob_stats.on_obj += int(em.on_obj[i])
			_ob_stats.climb += int(em.climbing[i])
	if _t > 3.0 + _ob_len and not _done:
		_done = true
		var n := maxi(int(_ob_stats.samples), 1)
		print("ENEMYTEST obstacles samples=%d inside(>5cm)=%.2f%% deep(>30cm)=%.2f%% max=%.2f m avg=%.3f m on_obj=%.2f%% climbing=%.2f%% contact_hits=%d alive=%d tick_ms=%.2f" % [
			n, 100.0 * _ob_stats.inside / n, 100.0 * _ob_stats.deep / n, _ob_stats.max, _ob_stats.sum / n,
			100.0 * _ob_stats.on_obj / n, 100.0 * _ob_stats.climb / n, player.health.contact_hits, em.alive_count(), em.tick_usec_avg / 1000.0])
		get_tree().quit()


# ---------------------------------------------------------------------------------------------------------------------
# --freeze: tijdstop, staat alles stil in het beeld? (megakips melding 17-10: vijanden trilden)
var _fz_last := {}
var _fz_stats := {"frames": 0, "max_move": 0.0, "moving_frames": 0, "max_phys": 0.0}
var _fz_start := 0.0
var _fz_prev := PackedVector3Array()     # nohold: prev_pos zoals de oude code hem liet staan (ter vergelijking)


func _start_freeze() -> void:
	player.auto_move = false
	em.seed_enemy_rng(12345)      # vaste seed (19-10): zelfde vijanden in elke run, dus Rust en --no-rust gelijk
	_start_timers()
	em.summoner_controller.try_stop_summoners()
	em.summoner_controller.is_final_boss_dead = true
	var c: Vector3 = player.global_position
	for k in 60:
		var a := TAU * k / 60.0
		var p := Vector3(c.x + cos(a) * 25.0, 0.0, c.z + sin(a) * 25.0)
		p.y = map.ground_height(p.x, p.z)
		em.spawn_slot(em.types.get_type("GoblinWeak" if k % 2 == 0 else "Skeleton"), p, 0, true, 0, false, 1.0)
	print("ENEMYTEST freeze spawned ", em.alive_count())


func _freeze_process(_delta: float) -> void:
	if _fz_start == 0.0 and _t > 4.0:
		_fz_start = _t
		em.time_freeze(4.0)
		_fz_prev = em.prev_pos.duplicate()
		_fz_stats["anim0"] = em.anim_clock
		print("ENEMYTEST freeze start t=%.2f frozen=%s" % [_t, em.is_time_frozen()])
	if _fz_start > 0.0 and _t > _fz_start + 0.3 and _t < _fz_start + 3.8:
		var frac := Engine.get_physics_interpolation_fraction()
		if args.has("nohold"):
			# zonder _hold_still (de fout van 17-10): prev_pos terug zoals de oude code hem liet staan. Alleen elementen
			# schrijven (CONTRACTS 'Vijanden': een array van de Rust-kern nooit vervangen); dezelfde array, dus de kern
			# hoeft niet opnieuw te binden
			var pp: PackedVector3Array = em.prev_pos
			for i2 in _fz_prev.size():
				pp[i2] = _fz_prev[i2]
		var moved := 0.0
		for k in em.alive.size():
			var i: int = em.alive[k]
			if em.life[i] != 1:
				continue
			var drawn: Vector3 = em.prev_pos[i].lerp(em.pos[i], frac)
			var key := Vector2i(i, em.gen[i])
			if _fz_last.has(key):
				var last: Array = _fz_last[key]
				moved = maxf(moved, drawn.distance_to(last[0]))
				_fz_stats.max_phys = maxf(float(_fz_stats.max_phys), (em.pos[i] as Vector3).distance_to(last[1]))
			_fz_last[key] = [drawn, em.pos[i]]
		_fz_stats.frames += 1
		_fz_stats.max_move = maxf(float(_fz_stats.max_move), moved)
		if moved > 1e-5:
			_fz_stats.moving_frames += 1
		if not em.is_time_frozen():
			print("ENEMYTEST freeze: tijdstop eerder voorbij?")
	if _fz_start > 0.0 and _t > _fz_start + 4.0 and not _done:
		_done = true
		print("ENEMYTEST freeze frames=%d frames_with_motion=%d max_drawn_move=%.4f m max_pos_move=%.4f m anim_clock_change=%.4f s" % [
			_fz_stats.frames, _fz_stats.moving_frames, _fz_stats.max_move, _fz_stats.max_phys, em.anim_clock - float(_fz_stats["anim0"])])
		get_tree().quit()
