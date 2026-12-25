extends Node3D
## De regisseur van een stage (GameManager + MapGenerationController in het origineel, doc 4 §3-5).
## Bouwt de stage in deze volgorde en laat de systemen elkaar vinden via Run.stage:
##   1. map      res://scenes/map/map.tscn           build(stage_data) -> {spawn_position, spawn_yaw, ...}
##   2. player   res://scenes/player/player.tscn
##   3. enemies  res://scenes/enemies/enemies.tscn   (EnemyManager + summoners + bazen)
##   4. pickups  res://scenes/progression/pickups.tscn (XP, goud, kisten, items)
##   5. ui       res://scenes/ui/ui.tscn             (HUD en schermen)
## Een onderdeel dat (nog) niet bestaat wordt overgeslagen. Daarna Events.stage_started en, na het
## aankomst-portaal (ARRIVAL_DELAY), MyTime.start_stage_timers().
## Tot de stage klaar is om te tonen ligt er een zwart vlak over (StartBlackOverlay, zie _process); het aankomst-portaal
## wacht daarop (spawn_portal.gd _hold_delta).
##
## Autotest: godot --path . -- --autotest <seconden> [<map voor screenshots>] speelt een run zonder klikken
## (zie scripts/tools/autotest.gd).

const PARTS := {
	"map": "res://scenes/map/map.tscn",
	"player": "res://scenes/player/player.tscn",
	"enemies": "res://scenes/enemies/enemies.tscn",
	"pickups": "res://scenes/progression/pickups.tscn",
	"ui": "res://scenes/ui/ui.tscn",
}
const SUN_EULER_UNITY := Vector3(50, 330, 0)    # Directional Light in de stage-scènes [M] docs/11
const ARRIVAL_DELAY := 4.0      # doc 4 §3.5: de klokken lopen ~4,0 s nadat het portaal opengaat [A]
const SPAWN_PORTAL := preload("res://scripts/map/spawn_portal.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # meetregels per bouwfase (Switch, --perf-log)
const OVERLAY_LAYER := 110      # StartBlackOverlay: boven de HUD (5-30) en de balken (2), onder de schermovergang (120)
const REVEAL_MIN_FRAMES := 2    # zoveel beelden van de stage blijven zwart (eerste keer tekenen: nieuwe pipelines)
const REVEAL_SETTLED := 0.1     # s: en tot de beeldtijd weer gewoon is (na het lange bouw-beeld komt 0,2 s + de rest)
const REVEAL_MAX := 8.0         # s echte tijd: vangnet, nooit langer zwart

var map: Node = null
var player: Node = null
var enemies: Node = null
var pickups: Node = null
var ui: Node = null
var stage_data := {}
var build_info := {}
var _sun: DirectionalLight3D = null
var _holding := true            # nog niet in beeld (StartBlackOverlay); zie _process
var _overlay: CanvasLayer = null
var _hold_frames := 0
var _settled := 0
var _built_ms := 0
var _had_warmup := false
var build_ms := 0               # duur van _ready ("Stage: gebouwd in"), voor tests
var _enter_ms := 0
var _first_armed := false
var _pipes_built := PackedInt64Array()


func _ready() -> void:
	var t0 := Time.get_ticks_usec()
	var times := PackedStringArray()
	var log_on := PERF_LOG.log_on()
	var pipes := PERF_LOG.pipe_counts() if log_on else PackedInt64Array()
	Run.stage = self
	stage_data = Run.stage_data()
	_setup_environment()
	times.append("omgeving %d" % ((Time.get_ticks_usec() - t0) / 1000))
	if log_on:
		pipes = _phase_line("omgeving", t0, pipes)
	for key in ["map", "player", "enemies", "pickups", "ui"]:
		var tk := Time.get_ticks_usec()
		var node := _spawn(key)
		set(key, node)
		if key == "map" and node and node.has_method("build"):
			build_info = node.build(stage_data)
		if key == "player" and node:
			_place_player()
		if key == "enemies" and node:
			_forward_enemy_signals(node)
		times.append("%s %d" % [key, (Time.get_ticks_usec() - tk) / 1000])
		if log_on:
			pipes = _phase_line(key, tk, pipes)
	var ts := Time.get_ticks_usec()
	if Run.inventory and Run.inventory.has_method("on_stage_started"):
		Run.inventory.on_stage_started(self)
	Events.stage_started.emit(Run.stage_index)
	if Run.stage_index == 0:
		Events.run_started.emit()
	if "--autotest" in OS.get_cmdline_user_args():
		var at := Node.new()
		at.set_script(load("res://scripts/tools/autotest.gd"))
		at.name = "Autotest"
		add_child(at)
	times.append("start %d" % ((Time.get_ticks_usec() - ts) / 1000))
	if log_on:
		_pipes_built = _phase_line("start", ts, pipes)
	_show_start_overlay()
	_had_warmup = has_node("Warmup")
	_built_ms = Time.get_ticks_msec()
	build_ms = (Time.get_ticks_usec() - t0) / 1000
	# op de Switch staat dit in save/megabonk_debug.log van de lader
	print("Stage: gebouwd in %d ms (%s)" % [build_ms, ", ".join(times)])


## Meetregel na elke bouwfase (alleen met PERF_LOG.log_on(): Switch of --perf-log): ms en nieuwe GPU-pijplijnen
## (canvas/mesh/surface/draw/specialization); de lader zet er zijn eigen tellers naast (geopende bestanden).
func _phase_line(part: String, t_us: int, before: PackedInt64Array) -> PackedInt64Array:
	var now := PERF_LOG.pipe_counts()
	print("Stage: fase %s %d ms, pijplijnen %s" % [part, (Time.get_ticks_usec() - t_us) / 1000,
		PERF_LOG.pipe_text(before, now)])
	return now


## Na het eerste getekende beeld van deze stage (ook de eindbaas-arena, die _ready zelf schrijft): de laadboost van de
## Switch-lader uit ("[nx] boost 0"; loading.gd zette hem aan) en een meetregel. Headless tekent niets: dan bij het
## volgende beeld.
func _enter_tree() -> void:
	if _first_armed:
		return
	_first_armed = true
	_enter_ms = Time.get_ticks_msec()
	if DisplayServer.get_name() == "headless":
		get_tree().process_frame.connect(_on_first_frame_drawn, CONNECT_ONE_SHOT)
	else:
		RenderingServer.frame_post_draw.connect(_on_first_frame_drawn, CONNECT_ONE_SHOT)


func _on_first_frame_drawn() -> void:
	if OS.has_feature("switch_nx"):
		print("[nx] boost 0")
	if PERF_LOG.log_on():
		var base := _built_ms if _built_ms > 0 else _enter_ms
		var pipes := ""
		if not _pipes_built.is_empty():
			pipes = " (pijplijnen %s)" % PERF_LOG.pipe_text(_pipes_built, PERF_LOG.pipe_counts())
		print("Stage: eerste beeld getekend na %d ms%s" % [Time.get_ticks_msec() - base, pipes])


## StartBlackOverlay [B] (C/_global/StartBlackOverlay.c): een zwart vlak zolang de kaart gemaakt wordt
## (MapGenerationController.isGenerating); bij A_GenerationComplete gaat het in één keer weg (Invoke HideBlackScreen 0 s,
## overlay.enabled = false; geen vervaging). Met Game > Super Quick Resets aan staat het uit (Awake: SetActive false).
## De schermovergang (TransitionUI, 1,0 s terugvervagen) loopt daar los overheen. In het origineel loopt StartPortal al
## een paar beelden vóór dat moment (de generatie wacht daarna nog een paar beelden).
## In de namaak is het bouwen één lang beeld (_ready). Daarna blijft het zwart [A] tot (a) REVEAL_MIN_FRAMES beelden van
## de stage getekend zijn (wereld, portaal en speler voor het eerst: nieuwe shaders en pipelines), (b) het vooraf tekenen
## klaar is (warmup.gd, met de laadbundels) en (c) de beeldtijd weer gewoon is: na het bouw-beeld geeft Godot nog ~0,4 s
## beeldtijd in een paar korte beelden. Zonder dit liep de aankomst al terwijl die beelden haperden (pc, --low-end, met
## bundels: 242 / 199 / 57 ms, portaalklok in 4 beelden van 0,22 naar 0,66 s, half zwart van de overgang erover) [M].
## Het aankomst-portaal telt die beelden als gewone beelden van 1/60 s (spawn_portal.gd _hold_delta): met vaste 60 fps
## (meter, autotest) blijft de tijdlijn gelijk.
func _process(delta: float) -> void:
	if not _holding:
		return
	_hold_frames += 1
	_settled = _settled + 1 if delta <= REVEAL_SETTLED else 0
	var w := get_node_or_null("Warmup")
	var warm_done := w == null or not w.has_method("drawn") or bool(w.call("drawn"))
	var waited := (Time.get_ticks_msec() - _built_ms) / 1000.0
	if (_hold_frames >= REVEAL_MIN_FRAMES and _settled >= 2 and warm_done) or waited >= REVEAL_MAX:
		_reveal()


## A_GenerationComplete -> HideBlackScreen: het zwart weg; nu pas de klokken (snelle start) of het vangnet (portaal).
func _reveal() -> void:
	_holding = false
	print("Stage: in beeld na %d beelden en %d ms zwart (vooraf tekenen: %s)" % [_hold_frames,
		Time.get_ticks_msec() - _built_ms, "ja" if _had_warmup else "nee"])
	if _overlay and is_instance_valid(_overlay):
		_overlay.queue_free()
	_overlay = null
	# Skip Portal Animation (eerste stage): StartPortal roept GameManager.StartPlaying meteen aan [B]; hier bij het eerste
	# zichtbare beeld, anders telden de klokken de lange bouw-beelden mee [A]
	if SPAWN_PORTAL.skip_arrival():
		MyTime.start_stage_timers()
	else:
		# het aankomst-portaal start de klokken zelf op T_PLAYING (spawn_portal.gd); dit is alleen een vangnet
		get_tree().create_timer(ARRIVAL_DELAY + 1.0, false).timeout.connect(_start_timers_if_needed)


## Waar zolang de stage nog niet in beeld is (spawn_portal.gd).
func is_holding() -> bool:
	return _holding


## Dekking van het zwarte vlak: 1 zolang het er ligt (spawn_portal.gd: speler alvast tekenen; meting van de start).
func start_overlay_alpha() -> float:
	return 1.0 if _overlay != null else 0.0


func _show_start_overlay() -> void:
	if Settings and int(Settings.get_value("super_quick_resets")) == 1:
		return
	_overlay = CanvasLayer.new()
	_overlay.name = "StartBlackOverlay"
	_overlay.layer = OVERLAY_LAYER
	var r := ColorRect.new()
	r.color = Color.BLACK
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.add_child(r)
	add_child(_overlay)


func _start_timers_if_needed() -> void:
	if not MyTime.timers_running:
		MyTime.start_stage_timers()


func _exit_tree() -> void:
	_disconnect_globals()
	if Run.stage == self:
		Run.stage = null


## Koppelingen van nodes uit deze stage aan de blijvende autoloads (Events, MyTime, Run, PlayerStats, Data)
## weghalen. Lambda's worden door Godot niet vanzelf losgemaakt als hun node verdwijnt; dan zou elke volgende
## stage fouten ("Lambda capture ... was freed") en dubbele reacties geven.
func _disconnect_globals() -> void:
	for target: Object in [Events, MyTime, Run, PlayerStats, Data]:
		for sig in target.get_signal_list():
			for c in target.get_signal_connection_list(sig["name"]):
				var cb: Callable = c["callable"]
				var obj := cb.get_object()
				if obj == null or not is_instance_valid(obj):
					target.disconnect(sig["name"], cb)
				elif obj is Node and (obj == self or is_ancestor_of(obj)):
					target.disconnect(sig["name"], cb)


## De EnemyManager heeft eigen signalen; de HUD en het geluid luisteren op Events.
func _forward_enemy_signals(em: Node) -> void:
	for s in ["swarm_started", "miniboss_spawned", "new_enemy_type"]:
		if em.has_signal(s):
			em.connect(s, Callable(Events, "emit_signal").bind(s) if s == "swarm_started" else _forward_named.bind(s))


func _forward_named(arg: Variant, s: String) -> void:
	Events.emit_signal(s, arg)


func _spawn(key: String) -> Node:
	var path: String = PARTS[key]
	if not ResourceLoader.exists(path):
		push_warning("Stage: %s ontbreekt nog (%s)" % [key, path])
		return null
	var node: Node = (load(path) as PackedScene).instantiate()
	node.name = key.capitalize()
	add_child(node)
	return node


func _place_player() -> void:
	var p: Vector3 = build_info.get("spawn_position", Vector3(0, 2, 0))
	if player is Node3D:
		(player as Node3D).global_position = p
	if player.has_method("set_spawn_direction"):
		player.set_spawn_direction(float(build_info.get("spawn_yaw", 0.0)), 0.0)
	Events.player_spawned.emit(player)


## Licht, mist en lucht van de stage (StageData: lightColor, lightIntensity, fogColor, fogIntensity, ambienceColor).
func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = UnityConv.color(stage_data.get("fogColor"), Color(0, 0.48, 0.62))
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = UnityConv.color(stage_data.get("ambienceColor"), Color(0.75, 0.75, 0.75))
	env.ambient_light_energy = 1.0
	# Mist: Unity ExponentialSquared (RenderSettings m_FogMode 3 in level2) zit in de toon-shaders zelf
	# (FOG = 1 - exp(-(dichtheid x diepte)^2)); Godot's eigen mist kent die vorm niet en blijft uit.
	env.fog_enabled = false
	RenderingServer.global_shader_parameter_set("mb_fog_color", env.background_color)
	RenderingServer.global_shader_parameter_set("mb_fog_density", float(stage_data.get("fogIntensity", 0.007)))
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	# lucht: de gemeten cubemap van deze stage (StageData.skybox met zijn mist) [M] docs/11
	UnityConv.apply_sky(env, str(stage_data.get("m_Name", "")))
	UnityConv.apply_post(env)
	UnityConv.add_vignette(self)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.light_color = UnityConv.color(stage_data.get("lightColor"), Color(1, 0.96, 0.84))
	sun.light_energy = float(stage_data.get("lightIntensity", 1.0))
	add_child(sun)
	# richting gemeten in het origineel: Directional Light euler (50; 330; 0) [M] docs/11
	var d := UnityConv.euler_forward(SUN_EULER_UNITY)
	sun.look_at(sun.global_position + d, Vector3.UP)
	UnityConv.set_light(d, sun.light_color, sun.light_energy, env.ambient_light_color)
	sun.shadow_enabled = false            # origineel: zon zonder schaduw, QualitySettings.shadowDistance 0 [M] docs/11
	sun.directional_shadow_max_distance = 120.0
	_sun = sun
	# StageData.SpawnParticles: de deeltjes van de stage, die de speler volgen (scripts/fx/stage_particles.gd) [B]
	var sp := preload("res://scripts/fx/stage_particles.gd").new()
	if sp.setup(stage_data):
		add_child(sp)
	else:
		sp.free()
	_apply_shadows()
	if Settings and not Settings.setting_changed.is_connected(_on_setting_changed):
		Settings.setting_changed.connect(_on_setting_changed)


func _on_setting_changed(setting_name: String, _v: Variant, _old: Variant) -> void:
	if setting_name in ["shadow_quality", "shadow_resolution"]:
		_apply_shadows()


## Video > Shadow Quality / Shadow Resolution [B] CurrentSettings.OnSettingUpdated:
##   shadow_quality i   -> QualitySettings.shadows = i (Off, HardOnly, All), shadowCascades = 2 × i
##   shadow_resolution i -> QualitySettings.shadowResolution = i, shadowDistance = 40 × i
## Standaard Hard + Low: shadowDistance 0, dus geen schaduw [B][M] (zoals hierboven). Schaduw dus alleen met quality > 0
## en resolution > 0. Hard = Godot's harde filter, Soft = zacht filter (laag) [A]; kaartgrootte Low..Ultra 512, 1024,
## 2048, 4096 [A] (Unity rekent de grootte van een zonneschaduw uit de schermmaat). Alleen de zon van de stage
## (de eindbaas-arena zet daarna zelf 200 m) [A].
func _apply_shadows() -> void:
	if _sun == null or not is_instance_valid(_sun) or Settings == null:
		return
	var q := clampi(int(Settings.get_value("shadow_quality")), 0, 2)
	var r := clampi(int(Settings.get_value("shadow_resolution")), 0, 3)
	var dist := float(r * 40)
	var on := q != 0 and dist > 0.0
	_sun.shadow_enabled = on
	if not on:
		return
	_sun.directional_shadow_max_distance = dist
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if q == 1 \
			else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_HARD if q == 1
			else RenderingServer.SHADOW_QUALITY_SOFT_LOW)
	RenderingServer.directional_shadow_atlas_set_size([512, 1024, 2048, 4096][r], true)
