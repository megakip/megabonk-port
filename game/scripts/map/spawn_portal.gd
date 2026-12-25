extends Node
## Het aankomst-portaal (PlayerSpawnPortal): C/_global/SpawnPlayerPortal.c (StartPortal, DoPortal, MovePlayer, Update),
## C/_global/PlayerCamera.c (StartPortalCamera, PortalCamera), C/_global/CinematicBars.c; doc 4 §3.5.
## De map zet de prefab op de startcel met LookRotation(-spawnDirection) (MapGenerationController.MoveNext) [B].
## Gemeten in het origineel (re/meter, scenario's beeld_objecten en rd_objecten) [M].
##
## Tijdlijn vanaf StartPortal (DoPortal; skip_portal_animation staat uit, ook in de meetkopie) [B]:
##   0,0  speler op portaal − 3 × vooruit, onzichtbaar (SetActive false); camera 0,25 m voor het portaal, kijkt
##        ernaar en schuift met dt × 0,9 naar portaal + 14 × vooruit (offset3rdPerson.z + 3); zwarte balken aan
##   2,0  speler zichtbaar, loopt in 1,0 s rechtdoor naar beginpunt + 6 × vooruit (loopanimatie: ForceMoving);
##        doorkom-geluid na 0,2 s, de doorkom-deeltjes (PassingParticles, startvertraging 0,4)
##   3,0  stoppen; de camera gaat naar zijn plek achter de speler (positie dt × 5, draaiing dt × 3); het portaal
##        krimpt in 0,5 s (InOutCirc) en het dicht-geluid speelt
##   4,0  StartPlaying (de stage doet dat zelf na 4,0 s), gewone camera, balken weg in 1,0 s (InOutCubic)
##   6,0  het portaal wordt vernietigd
## Het portaal is vanaf het begin op volle grootte: Update schaalt alleen bij het sluiten [B] (foto t = 0,25 s [M]).
## De deeltjes (Portal, Center, Sparks, PassingParticles) zijn hier eenvoudige camera-vlakjes met de waarden uit de
## ParticleSystem-data (assets/mb/fx/sharedassets2.assets/PlayerSpawnPortal.json, scripts/mb_fx_export.py) [B];
## ruis, uitgerekte billboards en de bliksem-vorm zijn benaderd [A].
## settings {"arrival": true} (map.gd): de speler en de camera doen mee. Zonder (final_boss_cinematic.gd): alleen
## het portaal zelf, die cinematic heeft een eigen camera.

const OPEN_TIME := 0.5            # SpawnPlayerPortal.openTime (ctor) [B]
const MOVE_TIME := 1.0            # moveTime (ctor) [B]
const T_PLAYER := 2.0             # 0,5 + 1,0 + openTime [B]
const T_STOP := 3.0               # + moveTime [B]
const T_PLAYING := 4.0            # + 2 × openTime [B]
const T_DESTROY := 6.0            # + 2,0 [B]
const HOLD_STEP := 1.0 / 60.0     # zolang de stage nog zwart is: hooguit een gewoon beeld per beeld (_hold_delta) [A]
const HOLD_MAX := 0.1             # en niet verder: het eerste zichtbare beeld is (bijna) het begin van de aankomst [A]
const SPAWN_BACK := 3.0           # Spawn(positie − vooruit × 3) [B]
const MOVE_DIST := 6.0            # desiredPosition = start + vooruit × 6 [B]
const CAM_START := 0.25           # StartPortalCamera: portal + vooruit × 0,25 [B]
const CAM_BACK := 3.0             # PortalCamera: offset3rdPerson.z + 3 [B]
const OFFSET_3RD := Vector3(0.0, 0.0, 11.0)   # PlayerCamera offset3rdPerson (scène) [B]
const CAM_SPEED := 0.9            # PortalCamera: dt × 0,9 [B]
const FOCUS_POS := 5.0            # dt × 5 [B]
const FOCUS_ROT := 3.0            # Quaternion.Lerp(..., dt × 3) [B]
const BAR_FRACTION := 130.0 / 1080.0          # balkhoogte 130 px bij 1080 [M] (foto portaal_300)
const BAR_MOVE_TIME := 1.0        # CinematicBars.moveTime (ctor, gedeeld met EnemyDisplay: veld 0x3C = 1,0) [B]
const MINIMAP_BIT := 1 << 19
const TEX_ATLAS03 := "res://assets/mb/textures/atlas03 @704.png"
const TEX_ATLAS01 := "res://assets/mb/textures/atlas01 @711.png"
const TEX_GRAIN := "res://assets/mb/textures/grain @1114.png"
const SFX := preload("res://scripts/audio/sfx.gd")

## Deeltjes-tekenshader: Archanor VFX/Retro Arsenal/BasicGlow (ps_5712 in de RenderDoc-opname rd_portaal_100) [B]:
## kleur = vertexkleur × _ExtraGlow × _Tint × textuur, alfa = textuur.a × vertexkleur.a, blend SrcAlpha/OneMinusSrcAlpha,
## punt-filter (MIN_MAG_MIP_POINT CLAMP), mist zoals de toon-shaders (ExponentialSquared).
const PARTICLE_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D tex : source_color, filter_nearest, repeat_disable;
uniform float glow = 3.0;
instance uniform vec4 tint = vec4(1.0);
instance uniform vec4 cell = vec4(0.0, 0.0, 1.0, 1.0);
global uniform vec4 mb_fog_color : source_color;
global uniform float mb_fog_density;
void vertex() {
	UV = cell.xy + UV * cell.zw;
}
void fragment() {
	vec4 t = texture(tex, UV);
	ALBEDO = tint.rgb * glow * t.rgb;
	ALPHA = clamp(t.a * tint.a, 0.0, 1.0);
	FOG = vec4(mb_fog_color.rgb, 1.0 - exp(-pow(mb_fog_density * -VERTEX.z, 2.0)));
}
"""
static var _shader: Shader = null
static var _materials := {}

var target: Node3D
var arrival := false
var _t := 0.0
var _render: Node3D                # portalRender ("Portal", schaal 3,5 op hoogte 3,5)
var _portal_scale := Vector3.ONE * 3.5
var _scale_timer := 0.0            # scaleTimer: open +dt/openTime (alleen het geluid), dicht −dt/openTime (schaal) [B]
var _open := true
var _player: Node3D
var _start := Vector3.ZERO         # playerStartPosition (voeten)
var _desired := Vector3.ZERO
var _cam: Camera3D
var _focusing := false
var _bars: CanvasLayer
var _bar_rects: Array[ColorRect] = []
var _bar_timer := -1.0
var _loop: AudioStreamPlayer
var _emitters: Array = []          # Emitter
var _passing: Array = []           # Emitter (PassingParticles, pas na 2,0 s)
var _events := {}
var _phys_seen := -1               # Engine.get_physics_frames() bij de vorige _process (zie _move_player)
var _sampled := false              # MovePlayer volgt de Rigidbody-regel (beelden korter dan een natuurkundestap)
var _f_prev := 0.0                 # moveTimer van het vorige beeld
var _stop_frame := -1              # beeld van "stop" (MovePlayer uit)
var _pre_drawn := false            # speler zichtbaar achter het zwart van de stage (_hold_delta)


func setup(p_target: Node3D, settings: Dictionary) -> void:
	target = p_target
	arrival = bool(settings.get("arrival", false))
	add_to_group("mb_spawn_portal")
	_render = target.get_node_or_null("Portal") as Node3D
	if _render == null:
		_render = Node3D.new()
		_render.name = "Portal"
		_render.position = Vector3(0, 3.5, 0)
		_render.scale = Vector3.ONE * 3.5
		target.add_child(_render)
	_portal_scale = _render.scale
	var pp := target.get_node_or_null("PassingParticles") as Node3D
	if pp == null:
		pp = Node3D.new()
		pp.name = "PassingParticles"
		pp.position = Vector3(0, 3.0, 0)
		pp.scale = Vector3.ONE * 4.0
		target.add_child(pp)
	_build_particles(pp)


func _forward() -> Vector3:
	return UnityConv.forward(target.global_basis).normalized()


## Game > Skip Portal Animation [B] SpawnPlayerPortal.StartPortal: alleen als skip_portal_animation 1 is en
## CanSkipPortalAnimation (MapController.index == 0, dus de eerste stage van de run). stage.gd start dan meteen de
## klokken (GameManager.StartPlaying) in plaats van na 4,0 s.
static func skip_arrival() -> bool:
	return Settings != null and Settings.skip_portal_animation() and Run.stage_index == 0 and not Run.final_boss_stage


## Eén keer bij de eerste beeldstap: StartPortal → DoPortal stap 0 [B].
func _start_portal() -> void:
	_events["start"] = true
	if arrival and skip_arrival():
		_skip_portal()
		return
	_loop_start()
	if Events.meter_probe.has_connections():
		# meter.gd log_fx: de eigen portaal-deeltjes als het effect van het origineel (FxLog: PlayerSpawnPortal) [M]
		Events.meter_probe.emit("fx", {"name": "PlayerSpawnPortal", "pos": _render.global_position})
	if not arrival:
		return
	_player = Run.stage.player if Run.stage and is_instance_valid(Run.stage) else null
	if _player == null:
		return
	var fwd := _forward()
	# MyPlayer.Spawn(positie − vooruit × 3, vooruit) [B]; daarna onzichtbaar (SetActive false) [B]
	_start = target.global_position - fwd * SPAWN_BACK
	_desired = _start + fwd * MOVE_DIST
	if _player.has_method("teleport_to"):
		_player.teleport_to(_start)
	_set_player_visible(false)
	var r: Variant = _player.get("renderer")
	if r is Node3D and (r as Node3D).has_method("force_rotation"):
		(r as Node3D).force_rotation(fwd)
	# StartPortalCamera: SetSpawnDirection(−vooruit, XZ) [B]
	if _player.has_method("set_spawn_direction_vector"):
		_player.set_spawn_direction_vector(-fwd, 0.0)
		if r is Node3D and (r as Node3D).has_method("force_rotation"):
			(r as Node3D).force_rotation(fwd)
	_start_camera()
	_show_bars()


## StartPortal met overslaan [B]: MyPlayer.Spawn(portaal, vooruit) (niet 3 m terug, meteen zichtbaar),
## SetSpawnDirection(XZ(−vooruit)), camera op portaal + 5 omhoog − 5 × vooruit met LookAt(portaal) en cameraState 1,
## StartPlaying + MapTitle.StartAnimation (stage.gd: start_stage_timers), A_PortalClosed, Destroy(portaal).
## Geen geluid, deeltjes of zwarte balken. De cameraplek wordt in de namaak de volgende beeldstap meteen weer door
## player_camera.gd gezet (net als PlayerCamera.Update in staat 1) [A].
func _skip_portal() -> void:
	_player = Run.stage.player if Run.stage and is_instance_valid(Run.stage) else null
	if _player:
		var fwd := _forward()
		if _player.has_method("teleport_to"):
			_player.teleport_to(target.global_position)
		var r: Variant = _player.get("renderer")
		if _player.has_method("set_spawn_direction_vector"):
			_player.set_spawn_direction_vector(-fwd, 0.0)
		if r is Node3D and (r as Node3D).has_method("force_rotation"):
			(r as Node3D).force_rotation(fwd)
		var rig: Variant = _player.get("camera_rig")
		if rig is Node3D:
			var cp := target.global_position + Vector3.UP * 5.0 - fwd * 5.0
			(rig as Node3D).global_position = cp
			var to := target.global_position - cp
			if to.length_squared() > 1e-6:
				(rig as Node3D).global_basis = Basis.looking_at(to.normalized(), Vector3.UP)
	_events["skipped"] = true
	var t := target
	target = null
	t.queue_free()


func _process(delta: float) -> void:
	if target == null or not is_instance_valid(target):
		return
	if _t == 0.0 and not _events.has("start"):
		_start_portal()
		if target == null:
			return
	delta = _hold_delta(delta)
	_t += delta
	_timeline()
	# Update: sluiten = scaleTimer −dt/openTime, schaal = Lerp(0, portalScale, InOutCirc(scaleTimer)) [B]
	# open: alleen scaleTimer omhoog (het portaal staat al op volle grootte, foto t = 0,25 s [M])
	if _open:
		_scale_timer = minf(_scale_timer + delta / OPEN_TIME, 1.0)
	elif _scale_timer > 0.0:
		_scale_timer = clampf(_scale_timer - delta / OPEN_TIME, 0.0, 1.0)
		_render.scale = _portal_scale * clampf(_in_out_circ(_scale_timer), 0.0, 1.0)
	if _loop:
		_loop.volume_db = SFX.SFX_DB + linear_to_db(maxf(_in_out_circ(_scale_timer) * 0.5, 0.0001))
	_move_player()
	_update_camera(delta)
	_update_bars(delta)
	var cam := get_viewport().get_camera_3d()
	for e in _emitters:
		e.update(delta, cam)
	if _events.has("passing"):
		for e in _passing:
			e.update(delta, cam)
	if _t >= T_DESTROY:
		_finish()


func _timeline() -> void:
	if _t >= T_PLAYER and _once("player"):
		# speler aan, MovePlayer aan, ForceMoving(true), PauseInventory(true); doorkom-geluid na 0,2 s [B]
		if _player:
			_set_player_visible(true)
			_player.set_meta("pre_drawn", false)          # nu echt zichtbaar (zie _hold_delta)
			_player.set_meta("portal_revealed", true)     # player_inventory.gd: constante aanvallen tikken vanaf nu
			var r: Variant = _player.get("renderer")
			if r is Node3D and (r as Node3D).has_method("force_moving"):
				(r as Node3D).force_moving(true)
		_events["passing"] = true
		if Events.meter_probe.has_connections():
			var pp := target.get_node_or_null("PassingParticles") as Node3D
			Events.meter_probe.emit("fx", {"name": "PlayerSpawnPortal/PassingParticles",
					"pos": pp.global_position if pp else target.global_position})
	if _t >= T_PLAYER + MOVE_TIME * 0.2 and _once("pass_sfx"):
		SFX.play_lin("PortalPass", 0.5)           # audioPassing.PlayDelayed(moveTime × 0,2), volume 0,5 [B]
	if _t >= T_STOP and _once("stop"):
		# movePlayer uit, ForceMoving(false), isPortalCameraFocusingPlayer, open = false, dicht-geluid [B]
		if _player:
			if not _sampled:
				_player_at(1.0)
			_stop_frame = Engine.get_process_frames()
			var r: Variant = _player.get("renderer")
			if r is Node3D and (r as Node3D).has_method("force_moving"):
				(r as Node3D).force_moving(false)
		_focusing = true
		_open = false
		SFX.play_lin("PortalClose", 0.4)
	if _t >= T_PLAYING and _once("playing"):
		# audioLoop.Stop, cameraState = 1, StartPlaying, balken weg [B]
		if _loop:
			_loop.stop()
		_end_camera()
		_bar_timer = 0.0
		# GameManager.StartPlaying vanuit de portaal-coroutine, in dit beeld na Update [B]: de eerste wapen-tik volgt in de
		# volgende natuurkundestap. Eerder startte een losse timer in stage.gd (4,0 s) het spelen; die telde zijn eigen
		# beeld mee en was een beeld te vroeg (eerste bijl +242 tegen +243) [M] geluid_wapen Ogre
		if arrival and not MyTime.timers_running:
			MyTime.start_stage_timers()


## Zolang de stage nog zwart is (stage.gd is_holding, StartBlackOverlay) [A]: hooguit een gewoon beeld (HOLD_STEP) per
## beeld en niet verder dan HOLD_MAX. De eerste beelden na het bouwen zijn lang (Godot geeft na het bouw-beeld 0,2 s en
## daarna de rest als beeldtijd; met de laadbundels tekent warmup.gd dan ook nog alles een keer). Zonder dit liep de
## aankomst daarin al 0,4-0,8 s door, in sprongen, voor er iets te zien was [M]. Met vaste 60 fps (meter, autotest) is
## elke beeldtijd al 1/60 s: dan verandert er niets.
## Ondertussen staat de speler aan achter het zwart: zijn model en wapens worden zo de eerste keer getekend (shaders en
## pipelines, op de Switch tientallen tot honderden ms) in het zwart en niet op 2,0 s, als hij uit het portaal komt.
func _hold_delta(delta: float) -> float:
	var st: Node = Run.stage if Run.stage != null and is_instance_valid(Run.stage) else null
	var hold := arrival and st != null and st.has_method("is_holding") and bool(st.call("is_holding"))
	# alleen achter echt zwart: met Game > Super Quick Resets is er geen StartBlackOverlay, dan blijft de speler weg
	var black := hold and st.has_method("start_overlay_alpha") and float(st.call("start_overlay_alpha")) >= 1.0
	if _player and not _events.has("player") and black != _pre_drawn:
		_pre_drawn = black
		_set_player_visible(black)
		# In het origineel staat de speler tot de aankomst uit (SetActive false) [B]: geen klank van zijn model of wapens.
		# De klank-code (prefab_audio.gd _Voice, player_sfx.gd) telt hem zolang niet als zichtbaar. Zonder dit startte de
		# Aura-lus van Megachad achter het zwart en bij de aankomst nog een keer (2 tegen 1) [M] geluid_wapen Megachad.
		_player.set_meta("pre_drawn", black)
	if not hold:
		return delta
	return minf(minf(delta, HOLD_STEP), maxf(HOLD_MAX - _t, 0.0))


func _once(key: String) -> bool:
	if _events.has(key):
		return false
	_events[key] = true
	return true


# --------------------------------------------------------------------------------------------- speler

## MovePlayer: moveTimer += dt / moveTime; positie = Lerp(start, gewenst, moveTimer) [B]. MovePlayer zet
## transform.position in Update, maar de Rigidbody van de speler neemt alleen in een beeld zonder natuurkundestap een plek
## over, en dan die van het beeld ervoor (gemeten: eerste stap 0,3 m bij fase 4 en 0,4 m bij fase 3, PortalPass op
## GameManager.Start + 120); de rest gaat verloren. Bij 60 fps en 50 Hz is dat 1 op 6 beelden: de speler schuift in
## stappen van 0,6 m en staat na het portaal 2,5-3,0 m voor het midden, afhankelijk van de beeld-fase (GameManager.Start
## mod 6: 1 -> 3,0, 2 -> 2,9, 3 -> 2,8, 4 -> 2,7, 5 -> 2,6, 0 -> 2,5 in alle 63 runs) [M] geluid_wapen, ticks.csv; een
## stap van moveTimer is 1/60 [B]. Bij beelden van een natuurkundestap of langer (bv. 30 fps) zou de speler zo nooit
## uit het portaal komen: dan elk beeld en aan het eind de volle afstand, zoals eerst [A].
func _move_player() -> void:
	var pf := Engine.get_physics_frames()
	var no_step := pf == _phys_seen
	_phys_seen = pf
	if _player == null or not _events.has("player"):
		return
	if _events.has("stop"):
		# MovePlayer liep in het beeld van stop nog (moveTimer 1) en in het beeld ervoor; de plek van een beeld zonder
		# natuurkundestap blijft staan. In de namaak (f_prev: een beeld later) zijn dat het stop-beeld en het beeld erna.
		# Eerder sloeg de namaak die over: in ~25 van 84 runs stond de speler 0,6 m te kort (Megachad z -122,4 tegen
		# -123,0; Cl4nk 242,3 tegen 242,9) en lag de hele run 0,6 m verschoven [M] fx_wapen
		var fr := Engine.get_process_frames()
		if _sampled and no_step and (_stop_frame == fr or _stop_frame == fr - 1):
			_player_at(_f_prev)
		if _stop_frame == fr:
			_f_prev = clampf((_t - T_PLAYER) / MOVE_TIME, 0.0, 1.0)
		return
	_sampled = get_process_delta_time() < 1.0 / float(Engine.physics_ticks_per_second)
	var f := clampf((_t - T_PLAYER) / MOVE_TIME, 0.0, 1.0)
	if not _sampled:
		_player_at(f)
	elif no_step:
		_player_at(_f_prev)
	_f_prev = f


## MyPlayer.SetActive: het model en de wapens [B].
func _set_player_visible(on: bool) -> void:
	for key in ["renderer", "weapons_root"]:
		var n: Variant = _player.get(key)
		if n is Node3D:
			(n as Node3D).visible = on


func _player_at(f: float) -> void:
	if _player and _player.has_method("teleport_to"):
		_player.teleport_to(_start.lerp(_desired, f))


# --------------------------------------------------------------------------------------------- camera

func _player_camera() -> Camera3D:
	if _player == null:
		return null
	var c: Variant = _player.get("camera")
	return c as Camera3D if c is Camera3D else null


## Een eigen camera met de instellingen van de spelerscamera (zelfde FOV en lagen); de spelerscamera volgt ondertussen
## de speler (camera_state 0) en is het doel van het "focusen" vanaf 3,0 s.
func _start_camera() -> void:
	var pc := _player_camera()
	if pc == null:
		return
	_cam = Camera3D.new()
	_cam.name = "PortalCamera"
	_cam.fov = pc.fov
	_cam.near = pc.near
	_cam.far = pc.far
	_cam.keep_aspect = pc.keep_aspect
	_cam.cull_mask = pc.cull_mask & ~MINIMAP_BIT
	_cam.attributes = pc.attributes
	_cam.environment = pc.environment
	target.add_child(_cam)
	_cam.top_level = true
	var c := _render.global_position
	_cam.global_position = c + _forward() * CAM_START
	_look_at_portal()
	_cam.make_current()


func _look_at_portal() -> void:
	var to := _render.global_position - _cam.global_position
	if to.length_squared() > 1e-6:
		_cam.global_basis = Basis.looking_at(to.normalized(), Vector3.UP)


## PortalCamera [B]: naar portal + omhoog × offset.y + vooruit × (offset.z + 3) met clamp01(dt × 0,9), LookAt(portal);
## daarna (isPortalCameraFocusingPlayer) naar GetCameraPosition met clamp01(dt × 5) en de draaiing naar
## Euler(cameraRotation) met Lerp(dt × 3).
func _update_camera(delta: float) -> void:
	if _cam == null or not is_instance_valid(_cam):
		return
	if not _focusing:
		var goal := _render.global_position + Vector3.UP * OFFSET_3RD.y + _forward() * (OFFSET_3RD.z + CAM_BACK)
		_cam.global_position += (goal - _cam.global_position) * clampf(delta * CAM_SPEED, 0.0, 1.0)
		_look_at_portal()
		return
	var pc := _player_camera()
	if pc == null:
		return
	var tg := pc.global_transform
	_cam.global_position += (tg.origin - _cam.global_position) * clampf(delta * FOCUS_POS, 0.0, 1.0)
	var q := _cam.global_basis.get_rotation_quaternion().slerp(tg.basis.get_rotation_quaternion(), clampf(delta * FOCUS_ROT, 0.0, 1.0))
	_cam.global_basis = Basis(q)


## cameraState = 1: de gewone spelerscamera neemt het weer over [B].
func _end_camera() -> void:
	var pc := _player_camera()
	if pc:
		pc.make_current()
	if _cam and is_instance_valid(_cam):
		_cam.queue_free()
	_cam = null


# --------------------------------------------------------------------------------------------- balken

## CinematicBars.InstaShow: beide balken meteen op hun plek [B].
func _show_bars() -> void:
	_bars = CanvasLayer.new()
	_bars.name = "CinematicBars"
	_bars.layer = 2                          # onder de HUD (lagen 5-30): de HP-balk staat er bovenop [M]
	target.add_child(_bars)
	for top in [true, false]:
		var r := ColorRect.new()
		r.color = Color.BLACK
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		r.anchor_left = 0.0
		r.anchor_right = 1.0
		r.anchor_top = 0.0 if top else 1.0 - BAR_FRACTION
		r.anchor_bottom = BAR_FRACTION if top else 1.0
		_bars.add_child(r)
		_bar_rects.append(r)


## CinematicBars.Hide + Update [B]: moveTimer += dt / moveTime; f = InOutCubic; balk f × hoogte naar buiten, alfa 1 − f.
func _update_bars(delta: float) -> void:
	if _bars == null or _bar_timer < 0.0:
		return
	_bar_timer = minf(_bar_timer + delta / BAR_MOVE_TIME, 1.0)
	var f := _in_out_cubic(_bar_timer)
	var h := get_viewport().get_visible_rect().size.y * BAR_FRACTION
	for i in _bar_rects.size():
		var r := _bar_rects[i]
		r.position.y = (-f * h) if i == 0 else (get_viewport().get_visible_rect().size.y - h + f * h)
		r.modulate.a = 1.0 - f
	if _bar_timer >= 1.0:
		_bars.queue_free()
		_bars = null


# --------------------------------------------------------------------------------------------- geluid

## audioLoop.Play bij stap 0; volume = InOutCirc(scaleTimer) × 0,5 (Update) [B]
func _loop_start() -> void:
	var path := SFX.clip_path("PortalLoop")
	if path == "":
		return
	var s := SFX.stream(path)
	if s == null:
		return
	s = s.duplicate()
	if "loop" in s:
		s.set("loop", true)
	_loop = AudioStreamPlayer.new()
	_loop.stream = s
	_loop.bus = SFX.bus_for("PortalLoop")     # audioLoop: mixergroep GameSFX [B] (Audio > Game SFX)
	_loop.volume_db = SFX.SFX_DB + linear_to_db(0.5)
	add_child(_loop)
	_loop.play()
	if SFX.log_cb.is_valid():
		SFX.log_cb.call(path, 0.0, 1.0)            # meter log_audio: de lus (PortalLoop, begint stil zoals audioLoop) [M]


func _finish() -> void:
	_end_camera()
	if _bars:
		_bars.queue_free()
		_bars = null
	var t := target
	target = null
	t.queue_free()


# --------------------------------------------------------------------------------------------- deeltjes

## priority = render_priority: de volgorde onderling (Center, dan de rand, dan de vonken) [M].
static func _particle_material(tex_path: String, glow: float, priority: int) -> ShaderMaterial:
	var key := "%s|%s|%d" % [tex_path, glow, priority]
	if _materials.has(key):
		return _materials[key]
	if _shader == null:
		_shader = Shader.new()
		_shader.code = PARTICLE_SHADER
	var m := ShaderMaterial.new()
	m.shader = _shader
	if ResourceLoader.exists(tex_path):
		m.set_shader_parameter("tex", load(tex_path))
	m.set_shader_parameter("glow", glow)
	m.render_priority = priority
	_materials[key] = m
	return m


## Waarden per ParticleSystem uit PlayerSpawnPortal.json [B] (grootte en snelheid in lokale eenheden; de knoop-schaal
## telt mee: scalingMode Hierarchy). Kleuren in de opgeslagen (gamma-)waarde.
func _build_particles(pp: Node3D) -> void:
	# Portal: elke 0,4 s één deeltje (burst 1, duur 0,4, herhalen), leven 0,45, grootte 2, atlas03 8 × 8 rij 2,
	# 2 cycli, kleur over leven (0,655; 0,819; 1) → (0,286; 0,477; 1), Atlas03Glow (_ExtraGlow 3)
	# Center: elke 0,2 s één, leven 0,25, grootte 2, zwart, atlas03 rij 3 beeld 0. Center onder de rand getekend [M].
	var center := Emitter.new(_render, _particle_material(TEX_ATLAS03, 3.0, 0))
	center.burst(1, 0.2)
	center.life = Vector2(0.25, 0.25)
	center.size = 2.0
	center.color0 = Color(0, 0, 0)
	center.color1 = Color(0, 0, 0)
	center.sheet(8, 8, 3, 0.0, 0.0, 1.0)
	_emitters.append(center)
	var ring := Emitter.new(_render, _particle_material(TEX_ATLAS03, 3.0, 1))
	ring.burst(1, 0.4)
	ring.life = Vector2(0.45, 0.45)
	ring.size = 2.0
	ring.color0 = Color(0.6549, 0.81931, 1.0)
	ring.color1 = Color(0.28627, 0.47701, 1.0)
	ring.sheet(8, 8, 2, 0.0, 0.9999, 2.0)
	_emitters.append(ring)
	# Sparks: 75 per s, leven 0,4-1,2, grootte 0,05, cirkel straal 1 (buitenste 10 %), baan om Z 3 rad/s,
	# radiaal −0,4, grootte over leven in stappen, Spark (grain, _ExtraGlow 5)
	var sparks := Emitter.new(_render, _particle_material(TEX_GRAIN, 5.0, 2))
	sparks.rate = 75.0
	sparks.life = Vector2(0.4, 1.2)
	sparks.size = 0.05
	sparks.color0 = Color(0.6549, 0.81931, 1.0)
	sparks.color1 = Color(0.28627, 0.47701, 1.0)
	sparks.circle = Vector2(1.0, 0.1)
	sparks.orbital_z = 3.0
	sparks.radial = -0.4
	sparks.size_steps = [[0.0, 1.0], [7.0 / 32.0, 0.72643], [17.0 / 32.0, 0.45284], [27.0 / 32.0, 0.23113]]
	_emitters.append(sparks)
	# PassingParticles (aan op 2,0 s, alles met startvertraging 0,4) [B]
	var flash := Emitter.new(pp, _particle_material(TEX_ATLAS01, 3.0, 3))
	flash.burst(1, -1.0)
	flash.delay = 0.4
	flash.life = Vector2(0.25, 0.25)
	flash.size = 1.0
	flash.color0 = Color(1, 1, 1)
	flash.color1 = Color(0.46275, 0.66518, 1.0)
	flash.sheet(16, 8, 1, 0.19397, 0.75, 1.0)
	_passing.append(flash)
	var circle := Emitter.new(pp, _particle_material(TEX_ATLAS01, 3.0, 3))
	circle.burst(1, -1.0)
	circle.delay = 0.4
	circle.life = Vector2(0.25, 0.25)
	circle.size = 0.5
	circle.size_grow = Vector2(0.58963, 1.0)
	circle.color0 = Color(0.6549, 0.81931, 1.0)
	circle.color1 = Color(0.28627, 0.47701, 1.0)
	circle.sheet(32, 16, 0, 0.2288, 0.4375, 1.0)
	_passing.append(circle)
	var bolts := Emitter.new(pp, _particle_material(TEX_ATLAS01, 3.0, 4))
	bolts.burst(4, -1.0)
	bolts.delay = 0.4
	bolts.life = Vector2(0.15, 0.25)
	bolts.size = 0.5
	bolts.random_rotation = true
	bolts.color0 = Color(0.82353, 0.92941, 1.0)
	bolts.color1 = Color(0.82353 * 0.41981, 0.92941 * 0.69021, 1.0)
	bolts.sheet(16, 16, 8, 0.0, 0.75, 1.0)
	_passing.append(bolts)
	# Sparks (794) en Sparks (802): bursts van 7 en 8 vonken uit een kegel langs vooruit, snelheid 7-11 en 5-16,
	# afremmen 0,15/0,2 per beeld (Limit Velocity, grens 0), leven 0,2-0,5 en 0,2-0,4 [B]; uitgerekt → gewoon vlakje [A]
	for spec in [[7, Vector2(7.0, 11.0), Vector2(0.2, 0.5), 0.06, 1.0, 40.0, 0.15], [8, Vector2(5.0, 16.0), Vector2(0.2, 0.4), 0.07, 0.5, 57.02, 0.2]]:
		var sp := Emitter.new(pp, _particle_material(TEX_GRAIN, 5.0, 5))
		sp.burst(int(spec[0]), -1.0)
		sp.delay = 0.4
		sp.speed = spec[1]
		sp.life = spec[2]
		sp.size = float(spec[3]) * float(spec[4])
		sp.speed *= float(spec[4])
		sp.cone_angle = float(spec[5])
		sp.dampen = float(spec[6])
		sp.color0 = Color(1, 1, 1)
		sp.color1 = Color(0.32547, 0.71489, 1.0)
		sp.size_steps = [[0.0, 1.0], [8.0 / 32.0, 0.72643], [19.0 / 32.0, 0.45284], [29.0 / 32.0, 0.23113]]
		_passing.append(sp)


static func _in_out_circ(t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	if t < 0.5:
		return (1.0 - sqrt(1.0 - pow(2.0 * t, 2.0))) * 0.5
	return (sqrt(1.0 - pow(-2.0 * t + 2.0, 2.0)) + 1.0) * 0.5


static func _in_out_cubic(t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	if t < 0.5:
		return 4.0 * t * t * t
	return 1.0 - pow(-2.0 * t + 2.0, 3.0) * 0.5


## Een klein ParticleSystem: vlakjes die naar de camera kijken (Billboard), in de ruimte van de knoop (simulationSpace
## Local), met de schaal van de knoop (scalingMode Hierarchy).
class Emitter:
	extends RefCounted
	var node: Node3D
	var mat: ShaderMaterial
	var rate := 0.0
	var burst_count := 0
	var burst_every := -1.0           # < 0: één keer
	var delay := 0.0
	var life := Vector2(1.0, 1.0)
	var size := 1.0
	var size_grow := Vector2(1.0, 1.0)
	var size_steps: Array = []
	var color0 := Color(1, 1, 1)
	var color1 := Color(1, 1, 1)
	var tiles := Vector2i(1, 1)
	var row := 0
	var frame_from := 0.0
	var frame_to := 0.0
	var cycles := 1.0
	var circle := Vector2.ZERO         # straal, dikte (0 = rand, 1 = vol)
	var orbital_z := 0.0
	var radial := 0.0
	var speed := Vector2.ZERO
	var cone_angle := 0.0
	var dampen := 0.0
	var random_rotation := false
	var _age := 0.0
	var _next_burst := 0.0
	var _acc := 0.0
	var _parts: Array = []            # [mi, age, life, pos, vel, rot]
	var _pool: Array[MeshInstance3D] = []
	static var _quad: QuadMesh = null

	func _init(p_node: Node3D, p_mat: ShaderMaterial) -> void:
		node = p_node
		mat = p_mat

	func burst(count: int, every: float) -> void:
		burst_count = count
		burst_every = every

	func sheet(tx: int, ty: int, r: int, f0: float, f1: float, c: float) -> void:
		tiles = Vector2i(tx, ty)
		row = r
		frame_from = f0
		frame_to = f1
		cycles = c

	func update(delta: float, cam: Camera3D) -> void:
		if node == null or not is_instance_valid(node):
			return
		_age += delta
		var t := _age - delay
		if t >= 0.0:
			if burst_count > 0 and t >= _next_burst and _next_burst >= 0.0:
				for k in burst_count:
					_emit()
				_next_burst = (_next_burst + burst_every) if burst_every > 0.0 else -1.0
			if rate > 0.0:
				_acc += rate * delta
				while _acc >= 1.0:
					_acc -= 1.0
					_emit()
		var scale := node.global_basis.get_scale().x
		var cam_basis := cam.global_basis if cam else Basis.IDENTITY
		var i := _parts.size() - 1
		while i >= 0:
			var p: Array = _parts[i]
			p[1] += delta
			var mi: MeshInstance3D = p[0]
			if p[1] >= p[2] or scale <= 1e-5:
				mi.visible = false
				_pool.append(mi)
				_parts.remove_at(i)
				i -= 1
				continue
			var f: float = p[1] / p[2]
			var pos: Vector3 = p[3]
			var vel: Vector3 = p[4]
			if dampen > 0.0:
				vel *= pow(1.0 - dampen, delta * 60.0)
			pos += vel * delta
			if orbital_z != 0.0:
				pos = pos.rotated(Vector3.BACK, orbital_z * delta)
			if radial != 0.0:
				var flat := Vector2(pos.x, pos.y)
				if flat.length() > 1e-4:
					var nf := flat.normalized() * radial * delta
					pos += Vector3(nf.x, nf.y, 0.0)
			p[3] = pos
			p[4] = vel
			var s := size * scale * lerpf(size_grow.x, size_grow.y, f) * _step(f)
			var b := cam_basis.rotated(cam_basis.z.normalized(), p[5]) if p[5] != 0.0 else cam_basis
			mi.global_transform = Transform3D(b.orthonormalized().scaled(Vector3.ONE * s), node.global_transform * pos)
			var c := color0.lerp(color1, f).srgb_to_linear()
			mi.set_instance_shader_parameter("tint", Vector4(c.r, c.g, c.b, 1.0))
			mi.set_instance_shader_parameter("cell", _cell(f))
			i -= 1

	func _step(f: float) -> float:
		var v := 1.0
		for st in size_steps:
			if f >= float(st[0]):
				v = float(st[1])
		return v

	func _cell(f: float) -> Vector4:
		var cw := 1.0 / float(tiles.x)
		var ch := 1.0 / float(tiles.y)
		var v := lerpf(frame_from, frame_to, fposmod(f * cycles, 1.0)) if cycles > 0.0 else frame_from
		var fr := clampi(int(floor(v * float(tiles.x))), 0, tiles.x - 1)
		return Vector4(fr * cw, row * ch, cw, ch)

	func _emit() -> void:
		var mi: MeshInstance3D
		if _pool.is_empty():
			if _quad == null:
				_quad = QuadMesh.new()
				_quad.size = Vector2(1.0, 1.0)
			mi = MeshInstance3D.new()
			mi.mesh = _quad
			mi.material_override = mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.top_level = true
			node.add_child(mi)
		else:
			mi = _pool.pop_back()
		mi.visible = true
		var pos := Vector3.ZERO
		var vel := Vector3.ZERO
		if circle.x > 0.0:
			var a := randf() * TAU
			var r := circle.x * (1.0 - circle.y * randf())
			pos = Vector3(cos(a) * r, sin(a) * r, 0.0)
		if speed.y > 0.0:
			var ang := deg_to_rad(cone_angle) * sqrt(randf())
			var rot := randf() * TAU
			var dir := Vector3(sin(ang) * cos(rot), sin(ang) * sin(rot), cos(ang))
			vel = dir * randf_range(speed.x, speed.y)
		var rot_z := randf() * TAU if random_rotation else 0.0
		_parts.append([mi, 0.0, randf_range(life.x, life.y), pos, vel, rot_z])
		mi.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * 1e-4), node.global_position)
