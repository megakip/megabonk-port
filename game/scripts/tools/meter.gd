extends Node
## Meetscène: de namaak-kant van re/meter (de MbMeter-plugin in het origineel).
## Leest hetzelfde scenario-bestand en schrijft dezelfde ticks.csv en events.csv, zodat
## re/meter/analyse_beweging.py het origineel en de namaak naast elkaar zet.
##   godot --headless --path . --fixed-fps 60 res://scenes/tools/meter.tscn -- --meter <scenario.txt> <uitvoermap>
## Scenario-regels: zie re/meter/src/Interop/Meter.cs (character, map, tier, god, nospawn, max_seconds,
## step <ticks> [idle] [move h v] [jump] [holdjump] [slide] [interact] [yaw g] [arena] [reset] [teleport x y z]
## [use <Klasse>] [usenext <Klasse>] [killboss] [spawnhp ...] [spawnring ...] [playerhp <n>] [item <EItem> <n>] [tome <ETome>]
## [stats] [goto <Klasse> <afstand>], wait_stage <s>, wait_index <n>, wait_portal, end; log_hits, log_attacks,
## log_procs, log_items). character mag ook de eCharacter van het origineel zijn ("SirOofie" = Knight).
## Coördinaten in de CSV staan in Unity-zin (x gespiegeld), zoals in het origineel.

const SHOT := preload("res://scripts/tools/shot.gd")   # schermfoto in sRGB (2D mengt lineair)
const CAMERA_FADE := preload("res://scripts/player/camera_fade.gd")   # gotofade / fadeprobe
const CROUCH_NAMES := ["None", "Crouching", "Sliding"]
const REST_HEIGHT := 1.925      # Unity: rb.position ligt in rust 1,925 boven de voeten (MbMeter RestHeight)

const SFX_SCRIPT := preload("res://scripts/audio/sfx.gd")
const PREFAB_AUDIO_SCRIPT := preload("res://scripts/audio/prefab_audio.gd")
const UNITY_FX_SCRIPT := preload("res://scripts/fx/unity_fx.gd")
var cfg := {}
var steps: Array[Dictionary] = []
var out_dir := ""
var _ticks: FileAccess
var _enemy_log: FileAccess              # log_enemies 1: plek en snelheid van elke vijand per tik (zoals MbMeter enemies.csv)
var _proj_log: FileAccess               # log_proj_pos 1: plek van elk actief projectiel per tik (zoals MbMeter projectiles.csv)
var _events: FileAccess
var _phase := 0                 # 0 wachten op de speler, 1 stappen, 2 klaar
var _step_index := -1
var _step_tick := 0
var _play_tick := 0
var _pending: Dictionary = {}   # invoer voor de volgende _process (zoals PlayerInput.Update na FixedUpdate)
var _arena_top := Vector3.ZERO  # Godot-coördinaten van het midden van de bovenkant
var _has_arena := false
var _god := false
var _max_seconds := 300.0
var _start_ms := 0
var _last_swarm := false
var _last_level := -1
var _pending_use: Node = null
var _home_feet := Vector3.ZERO
var _has_home := false
var _step_stage: Node = null
var _played_stage: Node = null         # de stage van het laatste wait_playing (of de start), zoals MbMeter playedGameManager
var _log_hits := false
var _last_used := {}
var _audio_pending: Array[String] = []   # klanken uit een natuurkundestap, gelogd in _process (zie log_audio)
var _audio_next: Array[String] = []      # klanken uit een LateUpdate-uitbetaling: AudioLog ziet ze het beeld erna
var _seen_gen := PackedInt32Array()   # per vijand-slot de laatst geziene generatie: nieuw getal = nieuwe spawn
var _used := {}                        # usenext: al gebruikte interactables (instance-id)
var _log_items := false
var _status_end := {}                  # log_items: statussen van de speler -> eindtijd (voor "status -")
var _pause_ticks := false              # pause_ticks 1: stappen tijdens pauze per natuurkundestap (zoals MbMeter), anders per beeld
var _fx_seen := {}                     # log_fx: effect-instantie -> [plays, beeld] (laatst gezien spelend)
var _fx_start := {}                    # log_fx: effect-instantie -> [beeld van de start, naam]
var _fx_probe_q: Array = []            # log_fx: "fx"-regels van eigen tekenwerk (meter_probe), uit te schrijven in _fx_frame
var _gm_set := false                   # mytime_gm is gezet (alleen bij de eerste stage)
var _fx_queued := false
var _log_chest := false                # log_chest 1: stand van het kistvenster (soort "chest"), zoals MbMeter ChestProbe
var _chest_last := ""
var _chest_open_ms := -1
var _chest_full_ms := 0


func _ready() -> void:
	# Als hoofdscène: maak de echte meter direct onder root, zodat hij de scènewissels overleeft.
	if get_tree().current_scene == self:
		var m := Node.new()
		m.name = "Meter"
		m.set_script(get_script())
		get_tree().root.add_child.call_deferred(m)
		return
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_physics_priority = -100       # loggen vóór de speler: stand na de vorige tick, zoals in het origineel
	_start_ms = Time.get_ticks_msec()
	var args := OS.get_cmdline_user_args()
	var i := args.find("--meter")
	if i < 0 or i + 2 >= args.size():
		push_error("meter: gebruik -- --meter <scenario.txt> <uitvoermap>")
		get_tree().quit(1)
		return
	_load_scenario(args[i + 1])
	out_dir = args[i + 2]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_events = FileAccess.open(out_dir.path_join("events.csv"), FileAccess.WRITE)
	_events.store_line("real_ms,frame,fixed_time,my_tick,stage_timer,kind,text")
	_ticks = FileAccess.open(out_dir.path_join("ticks.csv"), FileAccess.WRITE)
	_ticks.store_line("play_tick,my_tick,fixed_time,stage_timer,run_timer,step,px,py,pz,vx,vy,vz,speed_xz,grounded,on_ground,crouch,move_state,hp,max_hp,enemies,paused,yaw,on_ramp,normal_y,max_speed,move_speed,level,xp,kills,final_swarm,frame,touching,near,ground_cancel,aerial_jumps,ready_to_jump,jump_counter,in_jump,jump_buf")
	_god = str(cfg.get("god", "0")) == "1"
	# chestitem <item>,<item>,..: de kisten geven deze items op volgorde, daarna weer gewoon (om met het origineel te
	# vergelijken; het origineel negeert de regel)
	ChestHandler.force_items = Array(str(cfg.get("chestitem", "")).split(",", false))
	# set_<instelling> <waarde>: alleen namaak, een instelling voor deze run (Settings is volatile: niets bewaard),
	# bv. "set_debug_shrines 1"; het origineel negeert de regel
	for k in cfg:
		if String(k).begins_with("set_") and Settings.class_of(String(k).substr(4)) != "":
			Settings.set_value(String(k).substr(4), str_to_var(str(cfg[k])) if str(cfg[k]).is_valid_float() else cfg[k])
	_max_seconds = float(cfg.get("max_seconds", "300"))
	# mytime_offset <s>: alleen namaak; MyTime.time begint hier in plaats van op 0. Het origineel start langzamer op
	# (GameManager.Start bij MyTime.time 1,88-2,10, mediaan 2,000; StartPlaying altijd 241 beelden later), en omdat de
	# klok in 32-bit float optelt hangt het precieze beeld van een aanval af van waar de klok staat. 0.2764: StartPlaying
	# op 6,017 zoals het origineel (de namaak logt GameManager.Start na de klok-stap van dat beeld, dus als 2,017).
	# frame_dt <s>: de meetkopie van het origineel zet Time.captureDeltaTime = frame_dt (0,0166667, iets meer dan 1/60).
	# De namaak draait met --fixed-fps 60 (1/60); Engine.time_scale = frame_dt x 60 geeft elk beeld dezelfde delta. Eerder
	# kwam 120 x 1/60 net onder 2,0 uit en ging het aankomst-portaal een beeld na het origineel open (eerste IceRing en
	# PortalClose +1 beeld) [M] geluid_wapen Noelle. MyTime.fixed_delta blijft 0,02 (my_time.gd).
	if cfg.has("frame_dt"):
		Engine.time_scale = float(cfg["frame_dt"]) * 60.0
	if cfg.has("mytime_offset"):
		MyTime.time = MyTime.f32(float(cfg["mytime_offset"]))
	# phase_frames <k>: alleen namaak; de eerste stap duurt k beelden langer, dus de stage begint k beelden later. Bij
	# 60 fps en 50 Hz heeft 1 op 6 beelden geen natuurkundestap (in beide spellen beeld 2, 8, 14, ...); in het origineel
	# hangt de plek van de start in dat patroon af van de laadtijd en wisselt per run. Zo krijgt een namaak-run dezelfde
	# fase als een origineel-run (geluid_wapens.sh met GELIJK=1).
	if cfg.has("phase_frames") and not steps.is_empty() and steps[0].has("ticks"):
		steps[0].ticks = int(steps[0].ticks) + int(cfg["phase_frames"])
	# start_cell <ux> <uz>: alleen namaak; de kaart groeit vanaf de startcel van een origineel-run (StartPortal pos, Unity).
	# De rest van de kaart blijft willekeurig. De startcel bepaalt hoe ver de rand is (een pijl die door een goblin gaat
	# raakt hem, Hit1) en hoe ver het midden van de wereld (Tony's Zap-lading begint bij (0, 0, 0)) [M] geluid_wapen.
	if cfg.has("start_cell"):
		var sc := str(cfg["start_cell"]).split(" ", false)
		preload("res://scripts/map/tile_maze.gd").force_start_unity = Vector2(float(sc[0]), float(sc[1]))
		# met "forward" (vooruit van het portaal = looprichting) ook de eerste gang: spawnDirection = -vooruit, want het
		# portaal staat op LookRotation(-spawnDirection). De speler loopt dan dezelfde kant uit het portaal als in die run.
		if cfg.has("forward"):
			var fw := str(cfg["forward"]).split(" ", false)
			preload("res://scripts/map/tile_maze.gd").force_first_dir = -Vector2i(roundi(float(fw[0])), roundi(float(fw[1])))
	# Dezelfde voortgang als de meetkopie van het origineel: zijn save (MegaTest) in het geheugen; niets wordt
	# geschreven (Progress.volatile door "--meter"). "save fresh" in het scenario = een lege save.
	if str(cfg.get("save", "original")) != "fresh":
		var imported: bool = Progress.import_original(Progress.megatest_dir())
		_event("meter", "save %s" % ("MegaTest silver=%d runs=%d" % [Progress.silver(), Progress.runs()] if imported else "leeg (geen MegaTest-save)"))
	Run.autotest = true
	# methoden, geen lambda's: Events blijft bestaan als de stage verdwijnt
	Events.encounter_opened.connect(_on_encounter_opened)
	Events.miniboss_spawned.connect(_on_named.bind("miniboss"))
	Events.new_enemy_type.connect(_on_named.bind("new_enemy_type"))
	Events.swarm_started.connect(_on_plain.bind("swarm_started"))
	Events.final_swarm_started.connect(_on_plain.bind("final_swarm_started"))
	Events.boss_spawned.connect(_on_boss_spawned)
	Events.boss_defeated.connect(_on_boss_defeated)
	if str(cfg.get("log_procs", "0")) == "1":
		Events.item_proc.connect(_on_item_proc)
	if str(cfg.get("log_attacks", "0")) == "1":
		Events.enemy_attack.connect(_on_enemy_attack)
	if str(cfg.get("log_items", "0")) == "1":
		_log_items = true
		Events.meter_probe.connect(_on_probe)
		Events.player_evaded.connect(_on_evaded)
		Events.player_died.connect(_on_died)
	if str(cfg.get("log_fx", "0")) == "1" and not Events.meter_probe.is_connected(_on_probe):
		Events.meter_probe.connect(_on_probe)      # munten en XP (pickups.gd) als "fx"
	_pause_ticks = str(cfg.get("pause_ticks", "0")) == "1"
	if str(cfg.get("log_enemies", "0")) == "1":
		_enemy_log = FileAccess.open(out_dir.path_join("enemies.csv"), FileAccess.WRITE)
		_enemy_log.store_line("play_tick,stage_timer,id,x,y,z,vx,vz,mesh_h,radius")
	if str(cfg.get("log_proj_pos", "0")) == "1":
		_proj_log = FileAccess.open(out_dir.path_join("projectiles.csv"), FileAccess.WRITE)
		_proj_log.store_line("play_tick,stage_timer,id,name,x,y,z")
	_log_chest = str(cfg.get("log_chest", "0")) == "1"
	if str(cfg.get("log_hits", "0")) == "1":
		_log_hits = true
		Events.enemy_damaged.connect(_on_enemy_damaged)
		Events.enemy_hit_source.connect(_on_hit_source)
	var map_name := "Map" + str(cfg.get("map", "Forest"))
	_event("meter", "start god=%s map=%s" % [_god, map_name])
	if str(cfg.get("autopick", "1")) == "0":
		Run.autotest = false             # level-up- en kistvensters blijven open (voor schermafbeeldingen)
	if str(cfg.get("start_run", "1")) == "0":
		# in het menu blijven: de stappen lopen nu al (shot, menu, startrun + wait_playing)
		_phase = 3
		get_tree().change_scene_to_file.call_deferred(Run.SCENE_MENU)
		_next_step.call_deferred()
		return
	Run.start_new_run.call_deferred(_character(), map_name, int(cfg.get("tier", "0")))


func _load_scenario(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("meter: scenario niet gevonden: " + path)
		get_tree().quit(1)
		return
	while not f.eof_reached():
		var line := f.get_line().split("#")[0].strip_edges()
		if line == "":
			continue
		var w := line.split(" ", false)
		match w[0]:
			"step":
				var s := {"kind": "step", "ticks": int(w[1]), "text": line, "h": 0.0, "v": 0.0}
				var k := 2
				while k < w.size():
					match w[k]:
						"idle": pass
						"move":
							s.h = float(w[k + 1]); s.v = float(w[k + 2]); k += 2
						"jump": s.jump = true
						"holdjump": s.holdjump = true
						"slide": s.slide = true
						"interact": s.interact = true
						"yaw":
							s.yaw = float(w[k + 1]); k += 1
						"arena": s.arena = true
						"reset": s.reset = true
						"teleport":
							s.teleport = Vector3(float(w[k + 1]), float(w[k + 2]), float(w[k + 3])); k += 3
						"use":
							s.use = w[k + 1]; k += 1
						"goto":
							s.goto = [w[k + 1], float(w[k + 2])]; k += 2
						"iprobe":
							s.iprobe = w[k + 1]; k += 1
						"gotofade":                       # achter de dichtste boom (MbMeter GotoFade)
							s.gotofade = [float(w[k + 1]), float(w[k + 2])]; k += 2
						"fadeprobe": s.fadeprobe = true   # materiaal van de CameraFadeObject's bij de camera (MbMeter FadeProbe)
						"usenext":
							s.use = w[k + 1]; s.use_next = true; k += 1
						"spawnring":
							s.ring = [w[k + 1], int(w[k + 2]), float(w[k + 3]), float(w[k + 4]), float(w[k + 5])]; k += 5
						"playerhp":
							s.playerhp = int(w[k + 1]); k += 1
						"killboss": s.killboss = true
						"killall": s.killall = true
						"home": s.home = true
						"spawn", "spawnv":
							s.spawn = [w[k + 1], int(w[k + 2]), float(w[k + 3]), w[k] == "spawnv"]; k += 3
						"spawnhp":
							s.spawn = [w[k + 1], int(w[k + 2]), float(w[k + 3]), true, float(w[k + 4])]; k += 4
						"item":
							s.item = [w[k + 1], int(w[k + 2])]; k += 2
						"tome":
							s.tome = w[k + 1]; k += 1
						"weapon":                        # wapen erbij zoals de level-up-knop (MbMeter GiveWeapon)
							s.weapon = w[k + 1]; k += 1
						"stats": s.stats = true
						"gold":                          # goud erbij (MbMeter ChestProbe.Gold)
							s.gold = int(w[k + 1]); k += 1
						"status":                        # status <Freeze|Slow|Bleed|Poison|BossPoison> <s> (MbMeter GiveStatus)
							s.status = [w[k + 1], float(w[k + 2])]; k += 2
						"chestbtn":                      # knop van het kistvenster: Open, Take, Banish, Discard
							s.chestbtn = w[k + 1]; k += 1
						"chestlog": s.chestlog = true
						"chesttype":                     # alleen namaak: de 3D-kist als Normal/Free/FreeCrypt/Corrupt/Ghost tonen
							s.chesttype = w[k + 1]; k += 1
						"shot":
							s.shot = w[k + 1]; k += 1
						"rdshot":                         # origineel: foto + RenderDoc-opname; hier alleen de foto
							s.shot = w[k + 1]; k += 1
						"menu":
							s.menu = w[k + 1]; k += 1
						"pause":
							s.pause = w[k + 1]; k += 1
						"startrun": s.startrun = true
						"uidump": k += 1                 # alleen in het origineel (MbMeter UiDump)
						"psdump": k += 1                 # alleen in het origineel (MbMeter PsDump)
						"activate":                      # origineel: UI-sjabloon aanzetten; namaak: alleen Map/FullMapUi (Tab-kaart)
							s.activate = w[k + 1]; k += 1
						"call":                          # MbMeter CallByName; de namaak kent alleen PauseUi.GoToOptions
							s.call = [w[k + 1], w[k + 2]]; k += 2
						"tab":                           # tab n van het instellingenvenster (settings_window.gd)
							s.tab = int(w[k + 1]); k += 1
						"uiselect":                      # MbMeter UiAct: UI-onderdeel kiezen; hier de vensters van het menu
							s.uiselect = w[k + 1].replace("+", " "); k += 1
						"uiclick":                       # idem, indrukken
							s.uiclick = w[k + 1].replace("+", " "); k += 1
						"scroll":                        # ScrollRect.verticalNormalizedPosition: 1 boven, 0 onder
							s.scroll = float(w[k + 1]); k += 1
						"die": s.die = true
						"pick": s.pick = true
						"fakequest":                      # alleen namaak: deze quest telt als voltooid in deze run (sterfscherm testen)
							s.fakequest = w[k + 1]; k += 1
						"deathstats": s.deathstats = true     # alleen namaak: CONFIRM op "you ded" -> statistieken
						"powerup":                        # power-up op <afstand> m voor de speler (MbMeter SpawnPowerup)
							s.powerup = [w[k + 1], float(w[k + 2]), 0.0, 1]; k += 2
							if k + 1 < w.size() and w[k + 1].is_valid_float():   # [zij]: m naar rechts
								s.powerup[2] = float(w[k + 1]); k += 1
								if k + 1 < w.size() and w[k + 1].is_valid_int():   # [waarde]: alleen Xp (SpawnPickup(Xp, pos, waarde))
									s.powerup[3] = int(w[k + 1]); k += 1
						"hprobe":                         # hoogte van elk object van die klasse t.o.v. de grond (MbMeter HeightProbe)
							s.hprobe = w[k + 1]; k += 1
						"flatten": k += 1                 # alleen in het origineel (MbMeter FlattenNearest): de namaak zet de kist al recht
						"clearobjects":                   # objecten op laag Object binnen r m uit (MbMeter ClearObjectsNear)
							s.clearobjects = float(w[k + 1]); k += 1
						"obstacle":                       # <naam> <afstand> <schaal> <rotx> [zij] (MbMeter PlaceObstacle)
							s.obstacle = [w[k + 1], float(w[k + 2]), float(w[k + 3]), float(w[k + 4]), 0.0]; k += 4
							if k + 1 < w.size() and w[k + 1].is_valid_float():
								s.obstacle[4] = float(w[k + 1]); k += 1
						_: push_error("meter: onbekend woord %s in %s" % [w[k], line])
					k += 1
				steps.append(s)
			"wait_stage":
				steps.append({"kind": "wait_stage", "stage": float(w[1]), "text": line})
			"wait_index":
				steps.append({"kind": "wait_index", "index": int(w[1]), "text": line})
			"wait_playing", "wait_encounter", "wait_portal":
				steps.append({"kind": w[0], "text": line})
			"wait_pickup":                      # [soort]: wacht op die soort
				steps.append({"kind": w[0], "text": line, "type": w[1] if w.size() > 1 else ""})
			"end":
				break
			_:
				cfg[w[0]] = " ".join(w.slice(1)) if w.size() > 1 else "1"


## Naam van de CharacterData; het scenario mag ook de eCharacter van het origineel geven (MbMeter: Enum.Parse<ECharacter>).
func _character() -> String:
	var c := str(cfg.get("character", "Fox"))
	if not Data.so("CharacterData", c).is_empty():
		return c
	for f in DirAccess.get_files_at("res://data/CharacterData"):
		if f.ends_with(".json") and str(Data.so("CharacterData", f.get_basename()).get("eCharacter", "")) == c:
			return f.get_basename()
	return c


func _player() -> Node:
	return Run.stage.player if Run.stage and is_instance_valid(Run.stage) else null


func _process(_d: float) -> void:
	if (Time.get_ticks_msec() - _start_ms) / 1000.0 > _max_seconds and _phase != 2:
		_event("meter", "timeout")
		_quit()
		return
	if _phase == 1 and MyTime.paused and _step_index < steps.size() and not _pause_ticks:
		_advance_frame()
	if _log_chest:
		_chest_frame()
	# log_audio 1: elk gestart geluid als event "audio" (zoals AudioLog.cs van MbMeter); vanaf het eerste beeld, ook
	# het menu en de start van de stage (omgevingsgeluid, wind)
	# GameManager.Start (MbMeter): de stage begint (GameManager.A_StageStarted: o.a. de wachttijd van Bullseye)
	if not Events.stage_started.is_connected(_on_stage_started_log):
		Events.stage_started.connect(_on_stage_started_log)
	if str(cfg.get("log_audio", "0")) == "1" and not SFX_SCRIPT.log_cb.is_valid():
		# AudioLog.cs logt in Update, na MyTime.Update: een klank die in een natuurkundestap start, krijgt de stagetijd
		# van dat beeld na de klok-stap. Eerder kreeg hij de tijd van ervoor (een beeld eerder dan de klanken aan een
		# object, bv. Revolver 2,517 tegen 2,533) [M] geluid_wapen Cl4nk
		SFX_SCRIPT.log_cb = func(path: String, vol: float, pitch: float) -> void:
			var line := "%s vol=%.3f pitch=%.3f" % [path.get_file().get_basename(), vol, pitch]
			if Engine.is_in_physics_frame():
				_audio_pending.append(line)
			elif PREFAB_AUDIO_SCRIPT.late_update:
				_audio_next.append(line)
			else:
				_event("audio", line)
	for line in _audio_pending:
		_event("audio", line)
	# log_fx 1: zoals FxLog.cs van MbMeter (LateUpdate): aan het eind van het beeld, na alle andere code
	if str(cfg.get("log_fx", "0")) == "1" and not _fx_queued:
		_fx_queued = true
		call_deferred("_fx_frame")
	_audio_pending = _audio_next
	_audio_next = []
	var p := _player()
	if p == null:
		return
	if str(cfg.get("log_anim", "0")) == "1":
		_anim_frame(p)
	# god: zoals MbMeter (PlayerHealth.Damage overgeslagen): geen schade, geen terugslag en geen Aegis-schild. Eerder
	# zette de namaak alleen de schade op 0 (na CheckStopDamage), dus ging het Aegis-schild wel af [M] geluid_wapen Athena
	if _god and p.get("health"):
		p.health.meter_skip_damage = true
	if _pending.is_empty():
		return
	# invoer zoals PlayerInput.Update hem na de vaste stap leest
	p.test_set_axes(_pending.h, _pending.v)
	p.in_holding_jump = _pending.hold
	p.test_set_slide(_pending.slide)
	if _pending.jump:
		p.test_press_jump()
		_event("input", "jump_down")
	if _pending.interact:
		p.in_interacting = true
	_pending = {}


## Stappen in het menu (fase 3) en tijdens pauze tellen per beeld, zoals MbMeter (LateUpdate bij timeScale 0).
func _advance_frame() -> void:
	_step_tick += 1
	var s: Dictionary = steps[_step_index]
	var done := false
	match s.kind:
		"wait_playing":
			var p := _player()
			done = p != null and p.playing and Run.stage != _played_stage
			if done:
				_played_stage = Run.stage
				_phase = 1
				_home_feet = p.global_position - Vector3.UP * float(p.collider_height) * 0.5
				_has_home = true
				_event("game", "StartPlaying mytime=%.3f" % MyTime.time)
				if str(cfg.get("nospawn", "0")) == "1" and Run.stage.enemies:
					Run.stage.enemies.summoner_controller = null
					_event("meter", "golven uit (nospawn)")
		"wait_portal":
			done = _portal_started()
		"wait_encounter": done = Run.inventory != null and Run.inventory.encounters.has_encounter()
		"wait_stage", "wait_index", "wait_pickup": done = false
		_: done = _step_tick >= s.ticks
	if done:
		_next_step()


## wait_portal: het aankomst-portaal (scripts/map/spawn_portal.gd) is begonnen, zoals SpawnPlayerPortal.StartPortal.
func _portal_started() -> bool:
	if Run.stage == null or not is_instance_valid(Run.stage):
		return false
	var list := get_tree().get_nodes_in_group("mb_spawn_portal")
	if list.is_empty():
		return false
	var tg: Variant = list[0].get("target")
	if tg is Node3D:
		var t: Node3D = tg
		var f := UnityConv.forward(t.global_basis)
		_event("portal", "StartPortal pos %.2f;%.2f;%.2f forward %.3f;%.3f;%.3f" % [-t.global_position.x, t.global_position.y,
				t.global_position.z, -f.x, f.y, f.z])
	return true


func _physics_process(_d: float) -> void:
	var p := _player()
	if _phase == 3:
		_advance_frame()
		return
	match _phase:
		0:
			if p and p.playing:
				_phase = 1
				_played_stage = Run.stage
				_event("game", "StartPlaying mytime=%.3f" % MyTime.time)
				_event("meter", "isPlaying")
				_home_feet = p.global_position - Vector3.UP * float(p.collider_height) * 0.5
				_has_home = true
				if str(cfg.get("nospawn", "0")) == "1" and Run.stage.enemies:
					Run.stage.enemies.summoner_controller = null
					_event("meter", "golven uit (nospawn)")
				_next_step()
		1:
			var s0: Dictionary = steps[_step_index]
			# de index gaat al omhoog bij het begin van de overgang: wacht ook op een nieuwe stage-node
			if s0.kind == "wait_index" and p and p.playing and Run.stage_index == int(s0.index) 					and Run.stage != _step_stage:
				_next_step()
				return
			if s0.kind == "wait_encounter":
				_advance_frame()
				return
			if MyTime.paused and _pause_ticks:
				_advance_frame()                 # pause_ticks 1: tijdens pauze per natuurkundestap, zoals MbMeter (FixedUpdate)
				return
			if p == null or MyTime.paused:
				return
			if _log_items:
				_poll_status(p)
			_poll_spawns(p)
			if _log_hits:
				_poll_attacks()
			_log_tick(p)
			_play_tick += 1
			_step_tick += 1
			var s: Dictionary = steps[_step_index]
			if _pending_use and _step_tick == 1:
				_do_interact(p)
			var done := false
			match s.kind:
				"wait_stage": done = MyTime.stage_timer >= s.stage
				"wait_index": done = false
				"wait_playing":
					done = p.playing and Run.stage != _played_stage
					if done:
						_played_stage = Run.stage
				"wait_portal": done = _portal_started()
				"wait_pickup":                    # hooguit 10 s
					var want := str(s.get("type", ""))
					var seen := _pickup_seen if want == "" else _pickup_types.has(want)
					done = seen or _step_tick > 600
					if done:
						if not seen:
							_event("error", "wait_pickup: geen power-up opgepakt in 10 s")
						_pickup_seen = false
						_pickup_types.clear()
				_: done = _step_tick >= s.ticks
			if done:
				_next_step()


func _next_step() -> void:
	_step_index += 1
	_step_tick = 0
	if _step_index >= steps.size():
		_phase = 2
		_event("meter", "steps done")
		_quit()
		return
	var s: Dictionary = steps[_step_index]
	_event("step", "%d: %s" % [_step_index, s.text])
	_step_stage = Run.stage
	if s.kind != "step":
		return
	if s.get("startrun", false):
		Run.start_new_run(_character(), "Map" + str(cfg.get("map", "Forest")), int(cfg.get("tier", "0")))
	if s.has("menu"):
		_menu(str(s.menu))
	if s.has("call"):
		_call(s.call)
	if s.has("tab"):
		var sw := _settings_window()
		var mw := _meta_window()
		if sw:
			sw.call("select_tab", int(s.tab))
			_event("meter", "tab %d" % int(s.tab))
		elif mw and mw.has_method("select_tab"):
			mw.call("select_tab", int(s.tab), true)            # Unlocks/Quests: ButtonNavigationSelectionOnly
			_event("meter", "tab %d" % int(s.tab))
	if s.has("scroll"):
		var sw2 := _settings_window()
		var mw2 := _meta_window()
		if sw2:
			var t: Dictionary = (sw2.get("_tabs") as Array)[int(sw2.get("current_tab"))]
			sw2.call("scroll_by", (1.0 - float(s.scroll)) * float(t.max_scroll) - float(t.scroll))
			_event("meter", "scroll %s" % s.scroll)
		elif mw2 and mw2.get("_scroll") != null:
			(mw2.get("_scroll") as RefCounted).call("set_normalized", float(s.scroll))
			_event("meter", "scroll %s" % s.scroll)
	if s.has("uiselect"):
		_ui_act(str(s.uiselect), false)
	if s.has("uiclick"):
		_ui_act(str(s.uiclick), true)
	if s.has("activate"):
		var fm := get_tree().get_first_node_in_group("full_map")
		if str(s.activate) == "Map/FullMapUi" and fm and fm.has_method("meter_hold"):
			fm.call("meter_hold", 3)                 # alsof Tab is ingedrukt (scripts/ui/full_map.gd)
			_event("meter", "activate %s" % s.activate)
		else:
			_event("meter", "activate %s: niet in de namaak" % s.activate)
	if s.has("shot"):
		_shot(str(s.shot))
	if s.has("pause"):
		var ui: Node = Run.stage.get("ui") if Run.stage and is_instance_valid(Run.stage) else null
		if ui and ui.has_method("toggle_pause_menu"):
			ui.toggle_pause_menu()
			_event("meter", "pauze %s" % s.pause)
	if s.has("fakequest"):
		var rs: Variant = Progress.get("run_stats")
		if rs != null and not (rs.achievements as Array).has(s.fakequest):
			(rs.achievements as Array).append(s.fakequest)
			_event("meter", "fakequest " + s.fakequest)
	if s.get("deathstats", false):
		var ui2: Node = get_tree().get_first_node_in_group("ui_root")
		var ds: Variant = ui2.get("death") if ui2 else null
		if ds is Node and (ds as Node).has_method("press_confirm"):
			(ds as Node).call("press_confirm")
			_event("meter", "deathstats")
	if s.get("pick", false) and Run.inventory and Run.inventory.encounters.has_encounter():
		# kist: eerst OPEN, daarna TAKE (MbMeter AutoPickNow: OpenButton zolang itemData null is)
		var cw := _chest_window()
		if cw and cw.visible and str(cw.get("_phase")) == "intro":
			cw.call("_on_open")
			_event("meter", "pick: kist open")
		else:
			Run.inventory.encounters.choose(0)
			_event("meter", "pick")
	if s.has("gold") and Run.inventory:
		Run.inventory.change_gold(float(s.gold))
		_event("meter", "gold %d: nu %d" % [int(s.gold), int(Run.inventory.gold)])
	if s.has("status"):
		_give_status(str(s.status[0]), float(s.status[1]))
	if s.has("chestbtn"):
		_chest_button(str(s.chestbtn))
	if s.has("chesttype"):
		var cwt := _chest_window()
		if cwt and cwt.visible:
			(cwt.get("_opening") as Node).call("set_chest", str(s.chesttype))
			_event("chest", "chesttype " + str(s.chesttype))
	var cwi := _chest_window()
	if s.get("interact", false) and cwi and cwi.visible:
		# MyInputManager.Interact tijdens het kistvenster (ChestOpening.Update: overslaan)
		var ev := InputEventAction.new()
		ev.action = &"interact"
		ev.pressed = true
		Input.parse_input_event(ev)
	if s.get("chestlog", false):
		_event("chest", "chestlog " + _chest_state(true))
	var p := _player()
	if p == null:
		return
	# regel camera_fade 0 (alleen namaak): bomen niet doorzichtig, het beeld van vóór 17-10 (scenario camera_boom_oud)
	if str(cfg.get("camera_fade", "1")) == "0" and p.get("camera_rig") and p.camera_rig.get("fade"):
		p.camera_rig.fade.enabled = false
	if s.get("die", false) and p.get("health"):
		_god = false
		p.health.meter_skip_damage = false
		p.health.hp = 0
		p.health.player_died()
		_event("meter", "die")
	if s.get("arena", false):
		_make_arena(p)
	if s.get("home", false) and _has_home:
		_teleport(p, _home_feet)
		# forward <x> <z> (alleen namaak, Unity-assen): de "vooruit" van het model (PlayerRenderer.forward, de laatste
		# loop-richting) zoals in de origineel-run. Daar is het de richting waarin de speler uit het aankomst-portaal liep,
		# en die hangt af van de kaart, die per run anders is; wapens zonder doel (bijl, zwaard) gaan die kant op.
		# geluid_wapens.sh met GELIJK=1 zet hem uit het portaal-log van de origineel-run (geluid_fase.py).
		if cfg.has("forward") and p.get("renderer") and p.renderer.has_method("force_rotation"):
			var fw := str(cfg["forward"]).split(" ", false)
			if fw.size() >= 2:
				p.renderer.force_rotation(Vector3(-float(fw[0]), 0.0, float(fw[1])))
	if s.get("reset", false) and _has_arena:
		_teleport(p, _arena_top)
	if s.has("teleport") and _has_arena:
		var t: Vector3 = s.teleport
		_teleport(p, _arena_top + Vector3(-t.x, t.y - REST_HEIGHT, t.z))   # y in Unity: midden van het lichaam
	if s.has("use"):
		_go_to_interactable(p, str(s.use), s.get("use_next", false))
	if s.has("goto"):
		_goto_near(p, str(s.goto[0]), float(s.goto[1]))
	if s.has("iprobe"):
		_interact_probe(p, str(s.iprobe))
	if s.has("gotofade"):
		_goto_fade(p, float(s.gotofade[0]), float(s.gotofade[1]))
	if s.get("fadeprobe", false):
		_fade_probe(p)
	if s.get("killboss", false):
		_kill_bosses()
	if s.get("killall", false):
		_kill_all()
	if s.has("spawn"):
		_spawn_test(p, str(s.spawn[0]), int(s.spawn[1]), float(s.spawn[2]), bool(s.spawn[3]),
				float(s.spawn[4]) if s.spawn.size() > 4 else -1.0)
	if s.has("ring"):
		_spawn_ring(p, str(s.ring[0]), int(s.ring[1]), float(s.ring[2]), float(s.ring[3]), float(s.ring[4]))
	if s.has("playerhp"):
		_set_player_hp(p, int(s.playerhp))
	if s.has("powerup"):
		_spawn_powerup(p, str(s.powerup[0]), float(s.powerup[1]), float(s.powerup[2]), int(s.powerup[3]) if s.powerup.size() > 3 else 1)
	if s.has("hprobe"):
		_height_probe(str(s.hprobe))
	if s.has("clearobjects"):
		_clear_objects(p, float(s.clearobjects))
	if s.has("obstacle"):
		_place_obstacle(p, str(s.obstacle[0]), float(s.obstacle[1]), float(s.obstacle[2]), float(s.obstacle[3]), float(s.obstacle[4]))
	if s.has("item"):
		_give_item(str(s.item[0]), int(s.item[1]))
	if s.has("tome"):
		_give_tome(str(s.tome))
	if s.has("weapon"):
		_give_weapon(str(s.weapon))
	if s.get("stats", false):
		_log_stats()
	if s.has("yaw"):
		# MbMeter: PlayerInput.SetSpawnDirection zet alleen cameraRotation (camera en invoer), niet het model [B]
		# PlayerInput.c. set_spawn_direction draait in de namaak ook het model; dus de kijkrichting terugzetten, anders
		# vlogen bijlen en zwaarden zonder doel naar de yaw in plaats van de loop-richting [M] geluid_wapen Ogre.
		var keep: Vector3 = p.get_model_forward() if p.has_method("get_model_forward") else Vector3.ZERO
		p.set_spawn_direction(-float(s.yaw), 0.0)
		if keep.length_squared() > 1e-6 and p.get("renderer") and p.renderer.has_method("force_rotation"):
			p.renderer.force_rotation(keep)
		_last_yaw = float(s.yaw)
	_pending = {"h": s.h, "v": s.v, "hold": s.get("holdjump", false) or s.get("jump", false),
			"slide": s.get("slide", false), "jump": s.get("jump", false), "interact": s.get("interact", false)}


## Zelfde als autotest._use_nearest: het dichtste "interactable" van die klasse (knoopnaam mb_<Klasse>).
func _go_to_interactable(p: Node, cls: String, skip_used := false) -> void:
	var best: Node = null
	var best_d := INF
	for n in get_tree().get_nodes_in_group("interactable"):
		if String(n.name) != "mb_" + cls or not n.has_method("interact_position"):
			continue
		if skip_used and _used.has(n.get_instance_id()):
			continue
		var d: float = (n.interact_position() - p.global_position).length()
		if d < best_d:
			best_d = d
			best = n
	if best == null:
		_event("meter", "use %s: niet gevonden" % cls)
		return
	p.teleport_to(best.interact_position() + Vector3(1.5, 0, 1.5))
	_pending_use = best
	_used[best.get_instance_id()] = true
	_event("meter", "use %s: op %.1f m, teleport erheen" % [cls, best_d])


## Alle gedragsnodes "mb_<Klasse>" in de stage, ook gebruikte (die zijn uit de groep "interactable"); zoals MbMeter
## (FindObjectsOfType<BaseInteractable>: ook een gebruikte shrine).
func _behaviours_of(cls: String) -> Array:
	var root: Node = Run.stage if Run.stage and is_instance_valid(Run.stage) else get_tree().current_scene
	return root.find_children("mb_" + cls, "", true, false) if root else []


## goto: zoals MbMeter.GotoNear: op <afstand> m voor het dichtste object van die klasse (op de grond), in de kijkrichting
## van de camera (camera -> speler -> object); de camera wordt niet gedraaid (in het origineel lukt dat niet).
func _goto_near(p: Node, cls: String, dist: float) -> void:
	var best: Node3D = null
	var best_d := INF
	for n in _behaviours_of(cls):
		var tg: Variant = n.get("target")
		if not (tg is Node3D) or not is_instance_valid(tg) or not (tg as Node3D).is_visible_in_tree():
			continue
		var d: float = ((tg as Node3D).global_position - p.global_position).length()
		if d < best_d:
			best_d = d
			best = tg
	if best == null:
		_event("meter", "goto %s: niet gevonden" % cls)
		return
	var c := best.global_position
	var dir: Vector3 = -(p.get_look_direction() as Vector3)
	dir.y = 0.0
	if dir.length_squared() < 1e-4:
		dir = Vector3.BACK
	dir = dir.normalized()
	var t := c + dir * dist
	var gy := c.y
	var map: Node = Run.stage.get("map")
	if map and map.has_method("ground_height"):
		var h: float = map.ground_height(t.x, t.z)
		if not is_nan(h):
			gy = h
	_teleport(p, Vector3(t.x, gy, t.z))
	_event("meter", "goto %s: object %.2f;%.2f;%.2f, speler %.2f;%.2f;%.2f" % [cls, -c.x, c.y, c.z, -t.x, gy, t.z])


## Alle GameObject-nodes met een CameraFadeObject (metadata mb) in de stage.
func _fade_objects() -> Array:
	var root: Node = Run.stage if Run.stage and is_instance_valid(Run.stage) else get_tree().current_scene
	var out: Array = []
	var stack: Array[Node] = []
	if root:
		stack.append(root)
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n.has_meta("mb") and (n.get_meta("mb") as Dictionary).has("CameraFadeObject"):
			out.append(n)
	return out


## Naam van een materiaal zoals Unity hem geeft ("m_tree0Fade @401.tres" -> "m_tree0Fade").
static func _mat_name(m: Material) -> String:
	if m == null:
		return "null"
	return m.resource_path.get_file().get_basename().split(" @")[0] if m.resource_path != "" else m.resource_name


## gotofade: zoals MbMeter.GotoFade: de dichtste boom (CameraFadeObject met een fadeMaterial "*tree*", plek = de stam)
## tussen camera en speler: camera pitch graden omlaag (yaw blijft), speler <afstand> m voorbij de stam.
func _goto_fade(p: Node, dist: float, pitch: float) -> void:
	var best: MeshInstance3D = null
	var best_d := INF
	for go in _fade_objects():
		var st := Behaviours.settings_for(str((go.get_meta("mb") as Dictionary)["CameraFadeObject"]))
		if not str(st.get("fadeMaterial", "")).to_lower().contains("tree"):
			continue
		var mi: MeshInstance3D = CAMERA_FADE._renderer_of(go)
		if mi == null or not mi.is_visible_in_tree():
			continue
		var rp := mi.global_position
		var d := Vector2(rp.x - p.global_position.x, rp.z - p.global_position.z).length()
		if d < best_d:
			best_d = d
			best = mi
	if best == null:
		_event("meter", "gotofade: geen boom gevonden")
		return
	var c := best.global_position
	var dir: Vector3 = p.get_look_direction()
	dir.y = 0.0
	if dir.length_squared() < 1e-4:
		dir = Vector3.FORWARD
	dir = dir.normalized()
	p.set_spawn_direction_vector(dir, pitch)
	var t := c + dir * dist
	var gy := c.y
	var map: Node = Run.stage.get("map")
	if map and map.has_method("ground_height"):
		var h: float = map.ground_height(t.x, t.z)
		if not is_nan(h):
			gy = h
	_teleport(p, Vector3(t.x, gy, t.z))
	var b := best.global_transform * best.get_aabb()
	_event("meter", "gotofade %.1f pitch %.0f yaw %.1f: boom %s %.2f;%.2f;%.2f hoogte %.2f breedte %.2fx%.2f, speler %.2f;%.2f;%.2f" % [
		dist, pitch, fposmod(float(p.camera_rotation.y), 360.0), String(best.get_parent().name), -c.x, c.y, c.z,
		b.end.y - c.y, b.size.x, b.size.z, -t.x, gy, t.z])


## fadeprobe: zoals MbMeter.FadeProbe: de camera, en van elke CameraFadeObject binnen 30 m het materiaal van zijn
## renderer (fade = 1: doorzichtig) en de afstand van de camera tot zijn AABB (0 = de camera zit erin).
func _fade_probe(p: Node) -> void:
	var cam: Camera3D = p.get("camera")
	if cam == null:
		_event("fade", "geen camera")
		return
	var cp := cam.global_position
	var cf := -cam.global_basis.z
	_event("fade", "camera %.2f;%.2f;%.2f vooruit %.3f;%.3f;%.3f near %.2f" % [-cp.x, cp.y, cp.z, -cf.x, cf.y, cf.z, cam.near])
	var n := 0
	for go in _fade_objects():
		var mi: MeshInstance3D = CAMERA_FADE._renderer_of(go)
		if mi == null or not mi.is_visible_in_tree():
			continue
		var b := mi.global_transform * mi.get_aabb()
		var d := (cp.clamp(b.position, b.end) - cp).length()
		if d > 30.0:
			continue
		var m: Material = mi.get_surface_override_material(0)
		if m == null and mi.mesh:
			m = mi.mesh.surface_get_material(0)
		var st := Behaviours.settings_for(str((go.get_meta("mb") as Dictionary)["CameraFadeObject"]))
		var fade := 1 if m != null and m.resource_path != "" and m.resource_path == Data.asset(st.get("fadeMaterial", "")) else 0
		var c := b.get_center()
		_event("fade", "%s d=%.2f mat=%s fade=%d pos=%.2f;%.2f;%.2f" % [String(mi.get_parent().name), d, _mat_name(m), fade,
				-c.x, b.position.y, c.z])
		n += 1
	_event("meter", "fadeprobe: %d objecten binnen 30 m" % n)


## iprobe: zoals MbMeter.InteractProbe: wat de speler nu als interactable gekozen heeft (current_interactable), of de
## prompt aan staat, en de afstand van het midden van de speler tot het dichtste object van die klasse (draaipunt vlak
## en 3D, en interact_distance zoals player._interact_distance rekent; in het origineel Collider.ClosestPoint).
## hprobe <Klasse>: zoals MbMeter HeightProbe: van elk object van die klasse (hoogstens 80, dichtste eerst) de plek, de
## wereld-AABB van zijn eigen mesh (kinderen als het minimap-icoon niet) en de grond eronder; "zak" = grond in het midden
## min onderkant van de mesh (positief = het object zit in de grond). Plekken in Unity-zin (x gespiegeld).
func _height_probe(cls: String) -> void:
	var p: Node = _player()
	var list: Array = []
	for n in _behaviours_of(cls):
		var tg: Variant = n.get("target")
		if tg is Node3D and is_instance_valid(tg) and (tg as Node3D).is_visible_in_tree():
			list.append(tg)
	var pp: Vector3 = p.global_position if p else Vector3.ZERO
	list.sort_custom(func(a: Node3D, b: Node3D) -> bool: return a.global_position.distance_to(pp) < b.global_position.distance_to(pp))
	var map: Node = Run.stage.get("map")
	var space := get_viewport().world_3d.direct_space_state
	# de zichtbare grond (TerrainMesh): driehoeken van de mesh, straal omlaag; wijkt die af van de botsvorm?
	var tri: TriangleMesh = null
	var tmi: Node = map.find_child("TerrainMesh", true, false) if map else null
	if tmi is MeshInstance3D and (tmi as MeshInstance3D).mesh != null:
		tri = (tmi as MeshInstance3D).mesh.generate_triangle_mesh()
	var k := 0
	for tg in list:
		k += 1
		if k > 80:
			break
		var t: Node3D = tg
		var c := t.global_position
		var u := t.global_transform.basis.y.normalized()
		var f := t.global_transform.basis.z.normalized()
		var gm := NAN
		if map and map.has_method("ground_height"):
			gm = map.ground_height(c.x, c.z)
		var gr := NAN
		var q := PhysicsRayQueryParameters3D.create(Vector3(c.x, c.y + 60.0, c.z), Vector3(c.x, c.y - 140.0, c.z), 1 << 8)
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			gr = (hit["position"] as Vector3).y
		var gv := NAN
		if tri != null:
			var vh := tri.intersect_ray(Vector3(c.x, c.y + 60.0, c.z), Vector3.DOWN)
			if not vh.is_empty():
				gv = (vh["position"] as Vector3).y
		var txt := "n=%d d=%.2f obj=%.3f;%.3f;%.3f fwd=%.4f;%.4f;%.4f up=%.4f;%.4f;%.4f ground=%.3f dy=%.3f ground_map=%.3f ground_vis=%.3f" % [
				k, c.distance_to(pp), -c.x, c.y, c.z, -f.x, f.y, f.z, -u.x, u.y, u.z, gr, c.y - gr, gm, gv]
		for ch in t.get_children():
			if ch is MeshInstance3D and (ch as MeshInstance3D).mesh != null and (ch as MeshInstance3D).layers != (1 << 19):
				var mi := ch as MeshInstance3D
				var wb: AABB = mi.global_transform * mi.get_aabb()
				var g0 := gr
				if is_nan(g0):
					g0 = gm
				txt += " mesh_min=%.3f;%.3f;%.3f mesh_max=%.3f;%.3f;%.3f g_mid=%.3f zak=%.3f" % [
						-(wb.position.x + wb.size.x), wb.position.y, wb.position.z, -wb.position.x, wb.end.y, wb.end.z, g0, g0 - wb.position.y]
				var lb := mi.get_aabb()
				txt += " lb_min=%.3f;%.3f;%.3f lb_max=%.3f;%.3f;%.3f" % [-(lb.position.x + lb.size.x), lb.position.y, lb.position.z, -lb.position.x, lb.end.y, lb.end.z]
				break
		_event("hprobe", txt)
	_event("meter", "hprobe %s: %d objecten" % [cls, list.size()])


func _interact_probe(p: Node, cls: String) -> void:
	var pp: Vector3 = p.global_position
	var best: Node = null
	var best_d := INF
	for n in _behaviours_of(cls):
		var tg: Variant = n.get("target")
		if not (tg is Node3D) or not is_instance_valid(tg) or not (tg as Node3D).is_visible_in_tree():
			continue
		var d: float = ((tg as Node3D).global_position - pp).length()
		if d < best_d:
			best_d = d
			best = n
	var cur: Variant = p.get("current_interactable")
	var cur_s := "none"
	if cur is Node and is_instance_valid(cur):
		var ctg: Variant = (cur as Node).get("target")
		cur_s = String((cur as Node).name).trim_prefix("mb_") + ":" + (String((ctg as Node).name) if ctg is Node else "?")
	var same := 1 if best != null and cur == best else 0
	var prompt := str(p.get("_last_prompt")).replace("\n", " ").replace("\"", "'")
	var text := "cls=%s cur=%s same=%d ui=%d p=%.3f;%.3f;%.3f" % [cls, cur_s, same, 1 if prompt != "" else 0, -pp.x, pp.y, pp.z]
	if best != null:
		var c: Vector3 = (best.get("target") as Node3D).global_position
		# draaiing en schaal van het object in Unity-assen (X gespiegeld: quaternion (x, -y, -z, w))
		var gb: Basis = (best.get("target") as Node3D).global_basis
		var gq := gb.get_rotation_quaternion()
		var gs := gb.get_scale()
		text += " q=%.5f;%.5f;%.5f;%.5f s=%.4f;%.4f;%.4f" % [gq.x, -gq.y, -gq.z, gq.w, gs.x, gs.y, gs.z]
		var dh := Vector2(c.x - pp.x, c.z - pp.z).length()
		var cp: float = p._interact_distance(best)
		text += " obj=%.3f;%.3f;%.3f dh=%.3f d3=%.3f dy=%.3f can=%d cp=%.3f" % [-c.x, c.y, c.z, dh, best_d, pp.y - c.y,
				1 if best.can_interact(p) else 0, cp]
	else:
		text += " obj=none"
	_event("iprobe", text + " prompt=\"" + prompt + "\"")


func _do_interact(p: Node) -> void:
	var n := _pending_use
	_pending_use = null
	if not is_instance_valid(n):
		return
	var ok: Variant = n.interact(p)
	_event("meter", "Interact %s: %s" % [String(n.name).trim_prefix("mb_"), ok])


## De wereld-AABB van alle botsvormen van een lichaam (leeg als hij er geen heeft).
func _body_aabb(b: CollisionObject3D) -> AABB:
	var out := AABB()
	var have := false
	for ch in b.get_children():
		var cs := ch as CollisionShape3D
		if cs == null or cs.shape == null or cs.disabled:
			continue
		var bb := cs.global_transform * cs.shape.get_debug_mesh().get_aabb()
		out = bb if not have else out.merge(bb)
		have = true
	return out


## clearobjects <r> (MbMeter ClearObjectsNear): elk object met een botsvorm op laag Object (12) binnen r m van de
## speler uit (verborgen, geen botsing meer), behalve interactables.
func _clear_objects(p: Node, r: float) -> void:
	var map: Node = Run.stage.get("map") if Run.stage else null
	if map == null:
		return
	var c: Vector3 = (p as Node3D).global_position
	var n := 0
	var stack: Array[Node] = [map]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		stack.append_array(nd.get_children())
		var b := nd as StaticBody3D
		if b == null or (b.collision_layer & (1 << 12)) == 0:
			continue
		var bb := _body_aabb(b)
		var q := Vector3(clampf(c.x, bb.position.x, bb.end.x), clampf(c.y, bb.position.y, bb.end.y), clampf(c.z, bb.position.z, bb.end.z))
		if bb.size == Vector3.ZERO or q.distance_to(c) > r:
			continue
		var owner_go := b.get_parent() as Node3D
		var inter := false
		var up: Node = owner_go
		while up and up != map:
			for ch in up.get_children():
				if ch.is_in_group("interactable"):
					inter = true
			up = up.get_parent()
		if inter or owner_go == null or not owner_go.visible:
			continue
		owner_go.visible = false
		var st2: Array[Node] = [owner_go]
		while not st2.is_empty():
			var m: Node = st2.pop_back()
			st2.append_array(m.get_children())
			if m is CollisionObject3D:
				(m as CollisionObject3D).collision_layer = 0
		n += 1
	_event("meter", "clearobjects %s m: %d uit" % [r, n])


## obstacle <naam> <afstand> <schaal> <rotx> [zij] (MbMeter PlaceObstacle): de prefab met die naam (uit de versiering
## van de stage) op de grond, afstand m voor de speler in Unity-+Z en zij m in Unity-+X, draaiing Euler(rotx, 0, 0),
## schaal; via de ObjectPlacer van de kaart (botsvormen zoals elk ander object). Logt plek en grenzen in Unity-zin.
func _place_obstacle(p: Node, nm: String, dist: float, scale: float, rotx: float, side: float) -> void:
	var map: Node = Run.stage.get("map") if Run.stage else null
	var ref := ""
	var sd: Dictionary = Run.stage.get("stage_data") if Run.stage and "stage_data" in Run.stage else Run.stage_data()
	for obj in sd.get("randomMapObjects", []):
		for r in (obj as Dictionary).get("prefabs", []):
			if Data.ref_name(str(r)) == nm:
				ref = str(r)
	if ref == "" or map == null or map.get("placer") == null:
		_event("error", "obstacle: geen %s" % nm)
		return
	var UM := preload("res://scripts/map/unity_math.gd")
	var feet: Vector3 = (p as Node3D).global_position - Vector3.UP * float(p.collider_height) * 0.5
	var at := Vector3(feet.x - side, feet.y, feet.z + dist)      # Unity-x gespiegeld
	var g: float = map.ground_height(at.x, at.z)
	if not is_nan(g):
		at.y = g
	var xf: Transform3D = UM.make_xform(UM.u2g_quat(UM.u_euler(Vector3(rotx, 0.0, 0.0))), Vector3.ONE * scale, at)
	var parent: Node = map.get_node_or_null("Objects")
	var inst: Node3D = map.placer.spawn(ref, xf, parent if parent else map)
	if inst == null:
		_event("error", "obstacle: %s niet gemaakt" % nm)
		return
	var txt := "%s at=%.3f;%.3f;%.3f s=%.2f rotx=%.0f" % [nm, -at.x, at.y, at.z, scale, rotx]
	var stack: Array[Node] = [inst]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		stack.append_array(nd.get_children())
		if nd is StaticBody3D:
			var bb := _body_aabb(nd as StaticBody3D)
			txt += " %s@%d:min=%.2f;%.2f;%.2f,max=%.2f;%.2f;%.2f" % [str(nd.get_meta("mb_collider", "?")), int(log((nd as StaticBody3D).collision_layer) / log(2.0) + 0.5),
					-bb.end.x, bb.position.y, bb.position.z, -bb.position.x, bb.end.y, bb.end.z]
	_event("obstacle", txt)


## Onkwetsbare vijanden op een rij, afstand m voor de speler in Unity-+Z (Godot +Z), 1,5 m uit elkaar.
func _spawn_test(p: Node, ename: String, count: int, dist: float, vulnerable := false, hp := -1.0) -> void:
	var em: Node = Run.stage.enemies
	var t = em.types.get_type(ename)
	if t == null:
		_event("meter", "spawn %s: onbekend" % ename)
		return
	var feet: Vector3 = p.global_position - Vector3.UP * float(p.collider_height) * 0.5
	for k in count:
		# Unity-x gespiegeld: +x in Unity = -x in Godot
		var q := Vector3(feet.x - (k - (count - 1) * 0.5) * 1.5, feet.y, feet.z + dist)
		var s: int = em.spawn_slot(t, q, 0, true, 0, false, 1.0)
		if s >= 0 and not vulnerable:
			em.make_invulnerable(em.slot_to_id(s), true)
		if s >= 0 and hp > 0.0:
			em.max_hp[s] = hp
			em.hp[s] = hp
		if s >= 0:
			_event("meter", "spawn %s id=%d hp=%.1f" % [ename, em.slot_to_id(s), em.max_hp[s]])
	_event("meter", "spawn %dx %s op %.0f m%s" % [count, ename, dist, " (kwetsbaar)" if vulnerable else ""])


## spawnring: kwetsbare vijanden op een cirkel rond de speler (hoek vanaf Unity-+Z met de klok mee naar Unity-+X).
func _spawn_ring(p: Node, ename: String, count: int, r: float, hp: float, start: float) -> void:
	var em: Node = Run.stage.enemies
	var t = em.types.get_type(ename)
	if t == null:
		_event("meter", "spawnring %s: onbekend" % ename)
		return
	var feet: Vector3 = p.global_position - Vector3.UP * float(p.collider_height) * 0.5
	for k in count:
		var a := deg_to_rad(start + k * 360.0 / count)
		var q := Vector3(feet.x - r * sin(a), feet.y, feet.z + r * cos(a))   # Unity-x gespiegeld
		var s: int = em.spawn_slot(t, q, 0, true, 0, false, 1.0)
		if s >= 0 and hp > 0.0:
			em.max_hp[s] = hp
			em.hp[s] = hp
		if s >= 0:
			_event("meter", "spawn %s id=%d hp=%.1f hoek=%.1f" % [ename, em.slot_to_id(s), em.max_hp[s], start + k * 360.0 / count])
	_event("meter", "spawnring %dx %s r=%s m" % [count, ename, str(r)])


## powerup <EPickup> <afstand> [zij]: zoals MbMeter (PickupManager.SpawnPickup zonder verschuiving): op <afstand> m voor de
## speler in de kijkrichting van de camera, op de grond + 2 m. Oppakken komt als "pickup" in events.csv.
func _spawn_powerup(p: Node, type: String, dist: float, side := 0.0, value := 1) -> void:
	var pk: Node = Run.stage.pickups if Run.stage else null
	if pk == null or not pk.has_method("spawn_powerup"):
		_event("error", "powerup: geen pickups")
		return
	if not pk.is_connected("powerup_picked", _on_powerup_picked):
		pk.connect("powerup_picked", _on_powerup_picked)
	# de richting van de laatste "yaw" (Unity-hoek; x gespiegeld), anders de camera
	var dir: Vector3 = p.get_look_direction()
	if _last_yaw != null:
		dir = Vector3(-sin(deg_to_rad(float(_last_yaw))), 0.0, cos(deg_to_rad(float(_last_yaw))))
	dir.y = 0.0
	dir = dir.normalized() if dir.length_squared() > 1e-6 else Vector3(0, 0, 1)
	_pickup_seen = false
	_pickup_types.clear()
	var right := Vector3(-dir.z, 0.0, dir.x)   # rechts op het scherm (Godot, rechtshandig)
	if type == "Xp":                      # SpawnPickup(Xp, pos, waarde, zonder verschuiving): een XP-orb (smelt samen met een orb ernaast)
		var o: Variant = pk.spawn_xp(p.global_position + dir * dist + right * side, float(value), 0.0, false)
		var q0: Vector3 = o.pos if o != null else Vector3.ZERO
		_event("meter", "powerup Xp op %s m: %.2f;%.2f;%.2f" % [str(dist), -q0.x, q0.y, q0.z])
		return
	var t: Node3D = pk.spawn_powerup(type, p.global_position + dir * dist + right * side)
	var q := t.global_position if t else Vector3.ZERO
	_event("meter", "powerup %s op %s m: %.2f;%.2f;%.2f" % [type, str(dist), -q.x, q.y, q.z])


var _pickup_seen := false   # wait_pickup
var _pickup_types := {}      # soorten opgepakt sinds de laatste powerup-stap
var _last_yaw: Variant = null   # laatste yaw-stap (powerup)


func _on_powerup_picked(type: String, pos: Vector3) -> void:
	_pickup_seen = true
	_pickup_types[type] = true
	_event("pickup", "%s %.2f;%.2f;%.2f" % [type, -pos.x, pos.y, pos.z])


func _set_player_hp(p: Node, n: int) -> void:
	var h: Node = p.get("health")
	if h == null:
		return
	h.hp = int(h.max_hp) if n < 0 else n
	_event("meter", "playerhp %d/%d" % [h.hp, h.max_hp])


## item <EItem> <n>: n stacks erbij (negatief: eraf), zoals MbMeter (ItemInventory.AddItem / RemoveItem).
func _give_item(eitem: String, n: int) -> void:
	var inv: Node = Run.inventory
	for k in absi(n):
		if n > 0:
			inv.add_item(eitem)
		else:
			inv.remove_item(eitem)
	_event("meter", "item %s %d: nu %d" % [eitem, n, inv.item_inventory.get_amount(eitem)])


## tome <ETome>: zoals de level-up-knop (LevelupHandler.make_offer: Common zolang level < 1) en on_choose.
func _give_tome(id: String) -> void:
	var inv: Node = Run.inventory
	var h: Object = LevelupHandler.new(inv)
	var o: Dictionary = h.make_offer("tome", id)
	var txt := ""
	for m in o.get("mods", []):
		txt += " %s %s %s" % [m.get("stat", ""), m.get("modifyType", ""), str(snappedf(float(m.get("modification", 0.0)), 0.00001))]
	_event("meter", "tome %s knop: zeldzaamheid %s, aanbod%s" % [id, o.get("rarity", ""), txt])
	inv.tome_inventory.add_tome(id, o.get("mods", []))
	inv.refresh_tome_list()


## weapon <EWeapon>: zoals de level-up-knop (LevelupHandler.on_choose: nieuw = level 1, bezit = +1 level).
func _give_weapon(id: String) -> void:
	var inv: Node = Run.inventory
	if WeaponBase.data_for(id).is_empty():
		_event("meter", "weapon %s: onbekend" % id)
		return
	var h: Object = LevelupHandler.new(inv)
	var o: Dictionary = h.make_offer("weapon", id)
	_event("meter", "weapon %s knop: zeldzaamheid %s" % [id, o.get("rarity", "")])
	h.offers = [o]
	h.on_choose(0)


## stats: alle stats (EStat) en de kans van Key, zoals MbMeter.LogStats.
func _log_stats() -> void:
	var parts := PackedStringArray()
	var names: Dictionary = Data.enum_values("EStat")
	var keys := names.keys()
	keys.sort_custom(func(a, b): return int(a) < int(b))
	for k in keys:
		var n := str(names[k])
		parts.append("%s=%s" % [n, str(snappedf(PlayerStats.get_stat(n), 0.0001))])
	_event("stats", " ".join(parts))
	var key = Run.inventory.item_inventory.items.get("Key")
	if key:
		_event("stats", "Key x%d kans=%s" % [key.amount, str(snappedf(key.chance(), 0.000001))])


func _on_item_proc(item_id: String, proc: float, chance: float, result: bool) -> void:
	_event("proc", "c=%s k=%s r=%d item=%s" % [str(snappedf(proc, 0.0001)), str(snappedf(chance, 0.000001)), 1 if result else 0, item_id])


## log_items: dezelfde regels als MbMeter (Probes.cs), soort "it".
func _t() -> String:
	return "%.3f" % MyTime.time


func _on_probe(what: String, d: Dictionary) -> void:
	match what:
		"fx":
			# effecten die de namaak zelf tekent (munten, XP): zoals log_fx (Unity-assen)
			# pas in de volgende _fx_frame (die de tik zelf inplant, na de natuurkundestap), zoals FxLog.cs: anders draagt de
			# regel de stagetijd van voor de stap (XP en munten van killall stonden een tik te vroeg) [M] fx_wapen
			if str(cfg.get("log_fx", "0")) == "1":
				var gp: Vector3 = d.get("pos", Vector3.ZERO)
				_fx_probe_q.append("%s pos=%.3f;%.3f;%.3f parent=-" % [str(d.get("name", "?")), -gp.x, gp.y, gp.z])
		"pdmg":
			_event("it", "pdmg src=%s dmg=%.2f flags=%d hp=%d cd=%.3f t=%s" % [d.src, d.dmg, d.flags, d.hp, d.cd, _t()])
		"pext":
			_event("it", "pext src=%s dmg=%.2f t=%s" % [d.src, d.dmg, _t()])
		"status":
			_event("it", "status + %s %.2f t=%s" % [d.name, d.dur, _t()])
		"plug":
			_event("it", "plug t=%s d=%s" % [_t(), _distances()])
		"mirror":
			_event("it", _mirror_dump(float(d.dmg), int(d.att)))
		"mirror_ok":
			_event("it", "mirror_ok %d t=%s" % [d.ok, _t()])
		"kevin":
			_event("it", "kevin n=%d t=%s" % [d.n, _t()])
		"zawarudo":
			_event("it", "zawarudo rest=%d t=%s" % [d.rest, _t()])
		"shrine":
			_event("it", "shrine %s t=%s ct=%.4f ct0=5.00 prog=%.4f charging=%s" % [d.what, _t(), d.ct, d.prog,
					"True" if d.charging else "False"])


func _on_evaded() -> void:
	_event("it", "evade t=%s" % _t())


func _on_died() -> void:
	_event("it", "died t=%s" % _t())


## status <naam> <s>: zoals MbMeter GiveStatus (PlayerStatusEffects.FreezePlayer/SlowPlayer/PoisonPlayer via
## enemy_manager.gd; Bleed en BossPoison alleen als status op de speler).
func _give_status(n: String, t: float) -> void:
	var em: Node = Run.stage.enemies if Run.stage else null
	var p := _player()
	var h: Node = p.get("health") if p else null
	match n:
		"Freeze":
			if em:
				em.freeze_player(t)
		"Slow":
			if em:
				em.slow_player(t)
		"Poison":
			if em:
				em.poison_player(t)
		"Bleed", "BossPoison":
			if h:
				h.add_status(n, t)
		_:
			_event("meter", "status %s: onbekend" % n)
			return
	_event("meter", "status %s %s" % [n, t])


## Statussen die aflopen (PlayerStatusEffects.RemoveStatusEffect in het origineel).
func _poll_status(p: Node) -> void:
	var h: Node = p.get("health")
	if h == null:
		return
	for n in h.statuses:
		var end := float(h.statuses[n])
		if end > MyTime.time:
			_status_end[n] = end
		elif _status_end.has(n):
			_status_end.erase(n)
			_event("it", "status - %s t=%s" % [n, _t()])


func _distances() -> String:
	var em: Node = Run.stage.enemies
	var p := _player()
	if em == null or p == null:
		return ""
	var pp: Vector3 = p.global_position
	var ds: Array[float] = []
	for k in em.alive.size():
		var s: int = em.alive[k]
		if em.life[s] != 1:
			continue
		var q: Vector3 = em.pos[s]
		ds.append(Vector2(q.x - pp.x, q.z - pp.z).length())
	ds.sort()
	return ";".join(ds.map(func(x: float) -> String: return "%.1f" % x))


func _mirror_dump(dmg: float, att: int) -> String:
	var em: Node = Run.stage.enemies
	var p := _player()
	if em == null or p == null or not Combat.alive(att):
		return "mirror t=%s geen aanvaller" % _t()
	var pp: Vector3 = p.global_position
	var a: Vector3 = Combat.enemy_pos(att)
	var av := Vector2(-(a.x - pp.x), a.z - pp.z)
	var txt := "mirror t=%s dmg=%.2f att=%d arel=%.2f;%.2f |" % [_t(), dmg, att, av.x, av.y]
	for k in em.alive.size():
		var s: int = em.alive[k]
		if em.life[s] != 1:
			continue
		var q: Vector3 = em.pos[s]
		var v := Vector2(-(q.x - pp.x), q.z - pp.z)
		if v.length() > 20.0:
			continue
		txt += " %d:%.2f@%.1f" % [em.slot_to_id(s), v.length(), absf(rad_to_deg(av.angle_to(v))) if v.length() > 0.0 else 0.0]
	return txt


func _kill_all() -> void:
	var em: Node = Run.stage.enemies
	var ids: PackedInt32Array = em.ids_of_alive()
	for id in ids:
		em.make_invulnerable(id, false)
		em.kill(id)
	_event("meter", "killall %d" % ids.size())


func _kill_bosses() -> void:
	var em: Node = Run.stage.enemies
	var n := 0
	for id in em.ids_of_alive():
		if int(em.get_flags(id)) & 4:
			_event("meter", "killboss id=%d" % id)
			em.kill(id)
			n += 1
	if n == 0:
		_event("meter", "killboss: geen stage-baas")


## Het open instellingenvenster (hoofdmenu of pauzemenu), of null.
func _settings_window() -> Control:
	for n in get_tree().root.find_children("*", "Control", true, false):
		var c := n as Control
		if c.get_script() == preload("res://scripts/ui/settings_window.gd") and c.is_visible_in_tree():
			return c
	return null


## "call <Klasse> <Methode>" van MbMeter; in de namaak alleen PauseUi.GoToOptions (pause_menu.gd: open_settings).
func _call(c: Array) -> void:
	if str(c[0]) == "PauseUi" and str(c[1]) == "GoToOptions":
		var ui: Node = get_tree().get_first_node_in_group("ui_root")
		var pm: Variant = ui.get("pause_menu") if ui else null
		if pm is Node and (pm as Node).has_method("open_settings"):
			(pm as Node).call("open_settings")
			_event("meter", "PauseUi.GoToOptions")
			return
	if str(c[0]) == "CharacterMenu" and str(c[1]) == "BuyCharacter":
		var cs := _find_script("res://scripts/ui/character_select.gd")
		if cs and cs.has_method("press_purchase"):
			cs.call("press_purchase")
			_event("meter", "CharacterMenu.BuyCharacter()")
			return
	_event("meter", "call %s.%s: niet in de namaak" % [c[0], c[1]])


func _find_script(path: String) -> Control:
	for n in get_tree().root.find_children("*", "Control", true, false):
		var c := n as Control
		if c.get_script() and (c.get_script() as Script).resource_path == path and c.is_visible_in_tree():
			return c
	return null


## Het open menuvenster Unlocks, Quests of Shop (unlocks_window.gd, quests_window.gd, shop_window.gd), of null.
func _meta_window() -> Control:
	for p in ["res://scripts/ui/unlocks_window.gd", "res://scripts/ui/quests_window.gd", "res://scripts/ui/shop_window.gd"]:
		var c := _find_script(p)
		if c:
			return c
	return null


## uiselect / uiclick <Unity-pad>[@n] van MbMeter (UiAct) in de namaak: de paden van de vakjes en knoppen van
## Unlocks, Quests, Shop en de personagekeuze naar hun functies (n-de kloon = vakje n + 1, het origineel = 0).
func _ui_act(spec: String, click: bool) -> void:
	var nth := 0
	var path := spec
	var at := spec.rfind("@")
	if at > 0 and spec.substr(at + 1).is_valid_int():
		nth = int(spec.substr(at + 1))
		path = spec.substr(0, at)
	var idx := nth + 1 if path.ends_with("(Clone)") else nth
	var leaf := path.get_file()
	var ok := false
	var uw := _find_script("res://scripts/ui/unlocks_window.gd")
	var qw := _find_script("res://scripts/ui/quests_window.gd")
	var shw := _find_script("res://scripts/ui/shop_window.gd")
	var cs := _find_script("res://scripts/ui/character_select.gd")
	if uw and leaf.begins_with("UnlockContainer (1)"):
		uw.call("select_card", idx)
		if click:
			uw.set("_selected_at", -1.0e9)          # het origineel klikt 20 tikken na het kiezen (0,15 s-grens)
			uw.call("_on_card_click", idx)
		ok = true
	elif uw and path.ends_with("BuyContainer/ButtonNew2") and click:
		uw.call("try_buy")
		ok = true
	elif qw and leaf.begins_with("QuestPrefabNew"):
		qw.call("hover_row", idx)
		if click:
			qw.set("_selected_at", -1.0e9)
			qw.call("_on_row_click", idx)
		ok = true
	elif shw and leaf.begins_with("ShopContainer"):
		shw.call("select_tile", idx)
		if click:
			shw.set("_selected_at", -1.0e9)
			shw.call("_on_tile_click", idx)
		ok = true
	elif shw and path.ends_with("B_Buy") and click:
		shw.call("press_buy")
		ok = true
	elif shw and path.ends_with("B_Refund") and click:
		shw.call("press_refund")
		ok = true
	elif cs and leaf.begins_with("CharacterPrefabUI"):
		var names: Array = (cs.get("_chars") as Array).map(func(d: Dictionary) -> String: return str(d.get("m_Name", "")))
		if idx < names.size():
			cs.call("_select", names[idx])
			var b: Variant = (cs.get("_cards") as Dictionary).get(names[idx])
			if b is Control:
				(b as Control).grab_focus()
			ok = true
	else:
		var pu := _find_script("res://scripts/ui/item_purchased_ui.gd")
		if pu and path.contains("ItemPurchasedUI") and click:
			pu.call("close")
			ok = true
		# pauzemenu: MAP (PauseUi.GoToMap) en het kruisje van het kaartvenster (GoToMain)
		var pm := _find_script("res://scripts/ui/pause_menu.gd")
		if pm and click and path == "PauseUI/Main/Pause and Buttons/Buttons/B_Map":
			pm.call("go_to_map")
			ok = true
		elif pm and click and path == "PauseUI/W_Map/Header/Header/B_Back":
			pm.call("go_to_main")
			ok = true
	_event("meter", "ui%s %s%s" % ["click" if click else "select", spec, "" if ok else ": niet in de namaak"])


## MainMenu.GoToX van het origineel naar de schermen van de namaak (main_menu.gd: _show("main"/"char"/"map"/...)).
func _menu(call: String) -> void:
	var mm: Node = get_tree().current_scene
	var map := {"GoToMenu": "main", "GoToCharacterSelection": "char", "GoToMapSelection": "map", "GoToSettings": "settings",
		"GoToUnlocks": "unlocks", "GoToQuests": "quests", "GoToShop": "shop"}
	if mm and mm.has_method("_show") and map.has(call):
		mm._show(map[call])
		_event("meter", "menu %s" % call)
	else:
		_event("meter", "menu %s: niet in de namaak" % call)


## Schermafbeelding na het tekenen van dit beeld (alleen met een venster, niet headless).
func _shot(shot_name: String) -> void:
	await RenderingServer.frame_post_draw
	var dir := out_dir.path_join("shots")
	DirAccess.make_dir_recursive_absolute(dir)
	var img := SHOT.image(get_viewport())
	if img == null:
		_event("error", "shot %s: geen beeld (headless?)" % shot_name)
		return
	img.save_png(dir.path_join(shot_name + ".png"))
	_event("shot", "%s %dx%d" % [shot_name, img.get_width(), img.get_height()])


func _make_arena(p: Node) -> void:
	var feet: Vector3 = p.global_position - Vector3.UP * float(p.collider_height) * 0.5
	_arena_top = Vector3(roundf(feet.x), roundf(feet.y) + float(cfg.get("arena_y", "400")), roundf(feet.z))
	var body := StaticBody3D.new()
	body.name = "MeterArena"
	body.collision_layer = 1 << 8            # Unity-laag Ground (8)
	body.collision_mask = 0
	# Een plat vlak van twee driehoeken (400 x 400 m), zoals de MeshCollider-Plane in MbMeter: een rand van een
	# mesh geeft andere contacten dan de rand van een doos (coyote-test).
	var shape := CollisionShape3D.new()
	var tri := ConcavePolygonShape3D.new()
	var h := 200.0
	tri.set_faces(PackedVector3Array([Vector3(-h, 0, -h), Vector3(h, 0, -h), Vector3(h, 0, h),
			Vector3(-h, 0, -h), Vector3(h, 0, h), Vector3(-h, 0, h)]))
	shape.shape = tri
	body.add_child(shape)
	Run.stage.add_child(body)
	body.global_position = _arena_top
	_has_arena = true
	_event("meter", "arena op %.0f;%.0f;%.0f" % [-_arena_top.x, _arena_top.y, _arena_top.z])
	_teleport(p, _arena_top)


func _teleport(p: Node, feet: Vector3) -> void:
	p.teleport_to(feet)
	_event("meter", "teleport %.2f;%.2f;%.2f" % [-p.global_position.x, p.global_position.y, p.global_position.z])


var _anim_file: FileAccess
var _anim_sig := ""


## log_anim 1: elke wissel van animator-state of overgang van de speler naar anim.csv (de kolommen van PlayLog.cs
## in het origineel die hier bestaan). Vergelijken: re/meter/vergelijk_anim.ps1.
func _anim_frame(p: Node) -> void:
	var r: Node = p.get("renderer")
	var a: Variant = r.get("animator") if r else null
	if a == null:
		return
	if _anim_file == null:
		_anim_file = FileAccess.open(out_dir.path_join("anim.csv"), FileAccess.WRITE)
		_anim_file.store_line("real_ms,frame,my_time,stage_timer,controller,state,clip,in_transition,next_state,norm_time,state_len")
	var nxt: String = str(a.states[a.next].name) if a.next >= 0 else ""
	var sig := "%s|%s" % [a.state_name(), nxt]
	if sig == _anim_sig:
		return
	_anim_sig = sig
	var st: Dictionary = a.states[a.cur]
	_anim_file.store_line("%d,%d,%.3f,%.3f,\"%s\",\"%s\",\"%s\",%d,\"%s\",%.3f,%.3f" % [Time.get_ticks_msec(),
		Engine.get_process_frames(), MyTime.time, MyTime.stage_timer, a.controller, st.name, st.clip,
		1 if a.next >= 0 else 0, nxt, a.normalized_time(), float(st.len)])
	_anim_file.flush()


func _log_tick(p: Node) -> void:
	var pos: Vector3 = p.global_position
	var v: Vector3 = p.get("_v")
	var h: Node = p.get("health")
	var em: Node = Run.stage.enemies
	var inv: Node = Run.inventory
	var level: int = inv.level if inv else -1
	var xp: int = int(inv.get("xp")) if inv and inv.get("xp") != null else -1
	var swarm: bool = em != null and em.is_final_swarm()
	if swarm != _last_swarm:
		_event("game", "final swarm aan" if swarm else "final swarm uit")
		_last_swarm = swarm
	if level != _last_level:
		if _last_level >= 0:
			_event("player", "level %d" % level)
		_last_level = level
	var cs: int = int(p.crouch_state)
	var touch := [0, 0]
	if em and em.num_enemies < 60:
		for k in em.alive.size():
			var s: int = em.alive[k]
			if em.life[s] != 1:
				continue
			var q: Vector3 = em.pos[s]
			var dxz := Vector2(q.x - pos.x, q.z - pos.z).length()
			if dxz < 0.6 + float(em.radius[s]) + 0.1:
				touch[0] += 1
			if dxz < 3.0:
				touch[1] += 1
			if _enemy_log:
				var ev: Vector3 = em.vel[s]
				_enemy_log.store_line("%d,%.4f,%d,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f" % [_play_tick, MyTime.stage_timer, s, -q.x, q.y, q.z,
						-ev.x, ev.z, float(em.height[s]), float(em.radius[s])])
	if _proj_log and Run.stage:
		var stack: Array[Node] = [Run.stage]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			if n is ProjectileBase:
				var pr := n as ProjectileBase
				if not pr.finished and pr.is_inside_tree():
					var q := pr.global_position
					_proj_log.store_line("%d,%.4f,%d,%s,%.3f,%.3f,%.3f" % [_play_tick, MyTime.stage_timer, pr.get_instance_id(),
							str(pr.get_script().get_global_name()), -q.x, q.y, q.z])
				continue
			stack.append_array(n.get_children())
	var row := PackedStringArray([
		str(_play_tick), str(MyTime.tick), "%.4f" % (Engine.get_physics_frames() * 0.02),
		"%.4f" % MyTime.stage_timer, "%.4f" % MyTime.run_timer, str(_step_index),
		"%.4f" % -pos.x, "%.4f" % pos.y, "%.4f" % pos.z, "%.4f" % -v.x, "%.4f" % v.y, "%.4f" % v.z,
		"%.4f" % Vector2(v.x, v.z).length(), "1" if p.grounded else "0", "1" if p.get("on_ground") else "0",
		CROUCH_NAMES[cs] if cs >= 0 and cs < 3 else str(cs), "",
		str(h.hp if h else -1), str(h.max_hp if h else -1), str(em.num_enemies if em else -1),
		"1" if MyTime.paused else "0", "%.2f" % float(p.yaw),
		"1" if p.on_ramp else "0", "%.4f" % (p.normal_vector as Vector3).y, "%.3f" % float(p.current_max_speed),
		"%.3f" % float(p.current_move_speed), str(level), str(xp), str(Run.kills), "1" if swarm else "0",
		str(Engine.get_process_frames()), str(touch[0]), str(touch[1]),
		str(p.ground_cancel), str(p.aerial_jumps), "1" if p.ready_to_jump else "0", str(p.reset_jump_counter),
		"1" if p.in_jumping else "0", str(p.current_jump_buffer_tick)])
	_ticks.store_line(",".join(row))


## Nieuwe vijanden sinds de vorige tick (de EnemyManager zet gen[slot] bij elke spawn een hoger).
func _poll_spawns(p: Node) -> void:
	var em: Node = Run.stage.enemies
	if em == null:
		return
	if _seen_gen.size() != em.gen.size():
		_seen_gen = em.gen.duplicate()
		return
	var now: float = MyTime.time
	var pp: Vector3 = p.global_position
	for k in em.alive.size():
		var s: int = em.alive[k]
		if em.gen[s] == _seen_gen[s]:
			continue
		_seen_gen[s] = em.gen[s]
		var ty = em.types.types[em.tidx[s]]
		var q: Vector3 = em.pos[s]
		var st: float = MyTime.stage_timer - (now - float(em.spawned_at[s]))
		var kind := "boss" if em.flags[s] & 4 else "spawn"
		_event_at(st, kind, "%s hp=%.1f wave=%d final=%d id=%d pos=%.1f;%.1f;%.1f dist=%.1f rel=%.1f;%.1f n=%d" % [
			ty.name, em.max_hp[s], em.summoner_of[s], em.flags[s], em.slot_to_id(s), -q.x, q.y, q.z, q.distance_to(pp),
			-(q.x - pp.x), q.z - pp.z, em.num_enemies])


func _on_encounter_opened(kind: String, _payload: Dictionary) -> void:
	_event("encounter", "erbij: " + kind)
	# levelup leave: geen keuze (zoals LevelupScreen.Leave in MbMeter), zodat de build gelijk blijft
	if kind == "Levelup" and str(cfg.get("levelup", "pick")) == "leave":
		_leave_levelup.call_deferred()


func _leave_levelup() -> void:
	var enc = Run.inventory.encounters if Run.inventory else null
	if enc and enc.is_open() and str(enc.current.get("kind", "")) == "Levelup":
		_event("encounter", "Levelup: Leave (levelup leave)")
		enc._finish()


func _on_named(name_: String, what: String) -> void:
	_event("summoner", "%s %s" % [what, name_])


func _on_plain(what: String) -> void:
	_event("summoner", what)


## Aanvallen (WeaponInventory.Tick zet weapon.last_used bij elke WeaponAttack).
func _poll_attacks() -> void:
	var inv: Node = Run.inventory
	if inv == null or inv.get("weapons") == null:
		return
	for w in inv.weapons:
		var lu: float = w.last_used
		if _last_used.get(w.id, -1.0) != lu:
			if lu > 0.0:
				_event("attack", "%s t=%.3f" % [w.id, lu])
			_last_used[w.id] = lu


var _last_src := ""


func _on_hit_source(_enemy_id: int, _amount: float, source: String) -> void:
	_last_src = source


func _on_enemy_damaged(enemy_id: int, amount: float, crit: bool) -> void:
	var em: Node = Run.stage.enemies if Run.stage else null
	var hp := -1.0
	var rel := Vector2.ZERO
	var p := _player()
	if em and em.has_method("id_to_slot"):
		var s: int = em.id_to_slot(enemy_id)
		if s >= 0:
			hp = em.hp[s]
			if p:
				var q: Vector3 = em.pos[s]
				rel = Vector2(-(q.x - p.global_position.x), q.z - p.global_position.z)
	_event("hit", "id=%d dmg=%.2f crit=%s src=%s hp=%.2f rel=%.2f;%.2f" % [enemy_id, amount, crit, _last_src, hp, rel.x, rel.y])


## Speciale aanvallen (zoals MbMeter met log_attacks): use/end per vijand, warn/hit per waarschuwingscirkel.
func _on_enemy_attack(enemy_id: int, what: String, text: String) -> void:
	_event("sa", ("%s id=%d %s" % [what, enemy_id, text]) if enemy_id >= 0 else ("%s %s" % [what, text]))


func _on_boss_spawned(_boss: Variant) -> void:
	_event("game", "boss_spawned")


func _on_boss_defeated(final_boss: bool) -> void:
	_event("game", "boss_defeated final=%s" % final_boss)


## log_fx 1: elk effect (UnityFx-instantie) dat begint als event "fx" (naam van het prefab, plek in Unity-assen zoals
## ticks.csv), en als het ophoudt "fx_end" met de duur in beelden; zoals FxLog.cs van MbMeter. "Aan" zoals een klank aan
## een object (prefab_audio.gd _Voice._is_on): actief, waar het aan hangt zichtbaar, en niet aan de speler achter het zwarte
## begin (spawn_portal.gd pre_drawn). Effecten die de namaak zelf tekent (CombatFx) staan er niet in.
func _fx_frame() -> void:
	_fx_queued = false
	for line in _fx_probe_q:
		_event("fx", line)
	_fx_probe_q.clear()
	var frame := Engine.get_process_frames()
	var pl := _player()
	var pre := pl != null and bool(pl.get_meta("pre_drawn", false))
	var on_now := {}
	for p in UNITY_FX_SCRIPT._active:
		for inst in UNITY_FX_SCRIPT._active[p]:
			if not is_instance_valid(inst) or not (inst as Node).is_inside_tree() or not bool(inst.get("active")):
				continue
			var holder := (inst as Node).get_parent()
			if holder is Node3D and not (holder as Node3D).is_visible_in_tree():
				continue
			if pre and pl.is_ancestor_of(inst):
				continue
			if (inst.get("units") as Array).is_empty():
				continue                      # alleen sporen (TrailRenderer): FxLog.cs ziet alleen ParticleSystems
			if int(inst.get("log_after_frame")) == frame:
				continue                      # gestart in LateUpdate: FxLog ziet het pas het volgende beeld (bijl, banaan)
			var id := (inst as Object).get_instance_id()
			var plays := int(inst.get("plays"))
			on_now[id] = true
			var prev: Array = _fx_seen.get(id, [-1, -10])
			_fx_seen[id] = [plays, frame]
			if int(prev[1]) == frame - 1 and int(prev[0]) == plays and _fx_start.has(id):
				continue
			if _fx_start.has(id):
				_fx_end(_fx_start[id], frame)
			var nm := _fx_name(str(p))
			# zichtbaar hooguit tot de laatste uitstoot + de langste levensduur (end_time); niet bij een lus
			var et := float(inst.get("end_time"))
			var endf := -1 if bool(inst.get("looping")) or et <= 0.0 else int(ceil(et * 60.0))
			_fx_start[id] = [frame, nm, endf]
			var gp: Vector3 = (inst as Node3D).global_position
			var par := "-"
			if holder is Node and holder != UNITY_FX_SCRIPT.root():
				par = str((holder as Node).name)
			_event("fx", "%s pos=%.3f;%.3f;%.3f parent=%s" % [nm, -gp.x, gp.y, gp.z, par])
	for id in _fx_start.keys():
		if not on_now.has(id):
			_fx_end(_fx_start[id], frame)
			_fx_start.erase(id)


## frames = zolang de instantie speelt; vis = hoe lang er deeltjes kunnen zijn (zoals "vis" van FxLog.cs)
func _fx_end(st: Array, frame: int) -> void:
	var frames := frame - int(st[0])
	var vis := frames if int(st[2]) < 0 else mini(frames, int(st[2]))
	_event("fx_end", "%s frames=%d vis=%d" % [st[1], frames, vis])


## res://assets/mb/fx/<map>/<Prefab>.json[|Kind][~vmax][^dekking] -> "<Prefab>" of "<Prefab>/<Kind>"
static func _fx_name(p: String) -> String:
	for c in ["^", "~"]:
		var k := p.find(c)
		if k >= 0:
			p = p.substr(0, k)
	var sub := ""
	var bar := p.find("|")
	if bar >= 0:
		sub = p.substr(bar + 1)
		p = p.substr(0, bar)
		if sub.begins_with("-"):
			sub = ""                          # "|-Naam": het prefab zonder dat kind, dus het hele effect
	var nm := p.get_file().get_basename()
	return nm + ("/" + sub if sub != "" else "")


func _event(kind: String, text: String) -> void:
	_event_at(MyTime.stage_timer, kind, text)


func _event_at(stage_time: float, kind: String, text: String) -> void:
	if _events == null:
		return
	_events.store_line("%d,%d,%.4f,%d,%.4f,%s,\"%s\"" % [Time.get_ticks_msec(), Engine.get_process_frames(),
			Engine.get_physics_frames() * 0.02, MyTime.tick, stage_time, kind, text.replace("\"", "'")])
	_events.flush()


func _on_stage_started_log(_i: int) -> void:
	# mytime_gm <v>: alleen namaak; de klokstand van het origineel bij GameManager.Start exact (MbMeter "r=",
	# geluid_fase.py). Unity ziet hem vóór MyTime.Update van dat beeld (MyTime.load_time); in _process is de stap van dit
	# beeld al gezet, dus v + delta. mytime_offset is maar op 1 ms nauwkeurig: een wachttijd van precies N beelden
	# (Aura 0,30 s) viel dan soms een beeld anders uit dan in het origineel [M] fx_wapen Megachad.
	if cfg.has("mytime_gm") and not _gm_set:
		_gm_set = true
		var v := MyTime.f32(float(cfg["mytime_gm"]))
		MyTime.time = v if Engine.is_in_physics_frame() else MyTime.f32(v + MyTime.delta)
	_event("game", "GameManager.Start mytime=%.3f" % MyTime.time)


func _quit() -> void:
	if _ticks:
		_ticks.close()
	if _enemy_log:
		_enemy_log.close()
	if _proj_log:
		_proj_log.close()
	if _events:
		_events.close()
	get_tree().quit()


# ---------------------------------------------------------------- kistvenster (scenario beeld_kist; MbMeter ChestProbe)

func _chest_window() -> Control:
	var ui: Node = get_tree().get_first_node_in_group("ui_root")
	var c: Variant = ui.get("chest") if ui else null
	return c as Control


## chestbtn <Open|Take|Banish|Discard>: de knop van het kistvenster (de namaak heeft geen Discard/Leave, zoals het origineel).
func _chest_button(which: String) -> void:
	var cw := _chest_window()
	if cw == null or not cw.visible:
		_event("chest", "chestbtn %s: geen venster" % which)
		return
	match which:
		"Open": cw.call("_on_open")
		"Take": cw.call("_on_take")
		"Banish": cw.call("_on_banish")
		_:
			_event("chest", "chestbtn %s: onbekend" % which)
			return
	_event("chest", "chestbtn " + which)


func _chest_state(full: bool) -> String:
	var cw := _chest_window()
	if cw == null:
		return "geen venster"
	var op: Variant = cw.get("_opening")
	var s := "phase=%s" % str(cw.get("_phase"))
	if op is Node:
		var o := op as Node
		s += " opened=%d skip=%d" % [1 if o.get("opened") else 0, 1 if cw.get("_can_skip") else 0]
		if full:
			var cam: Camera3D = o.get("cam")
			s += " icon=%s s=%.3f fov=%.3f fovD=%.3f" % [str(o.get("icon_pos")), float(o.get("icon_scale")),
				cam.fov if cam else 0.0, float(o.get("desired_fov"))]
	var boxes := ""
	for b in ["_open_box", "_take_box", "_banish_box"]:
		var c: Variant = cw.get(b)
		boxes += "1" if c is Control and (c as Control).visible else "0"
	s += " btn=%s" % boxes
	if full:
		var r: Variant = cw.get("_root")
		if r is Control:
			s += " win=%.3f" % (r as Control).scale.x
		for t in ["_t_rarity", "_t_name", "_t_desc"]:
			var c2: Variant = cw.get(t)
			if c2 is Control:
				s += " %s=%.2f/%.3f" % [t.trim_prefix("_t_"), (c2 as Control).modulate.a, (c2 as Control).scale.x]
	return s


func _chest_frame() -> void:
	var cw := _chest_window()
	if cw == null or not cw.visible:
		if _chest_open_ms >= 0:
			_event("chest", "dicht")
		_chest_open_ms = -1
		_chest_last = ""
		return
	var now := Time.get_ticks_msec()
	if _chest_open_ms < 0:
		_chest_open_ms = now
		_event("chest", "open")
	var s := _chest_state(false)
	var full := now - _chest_full_ms >= 100
	if s != _chest_last or full:
		_event("chest", _chest_state(true) if full else s)
		_chest_last = s
		if full:
			_chest_full_ms = now
