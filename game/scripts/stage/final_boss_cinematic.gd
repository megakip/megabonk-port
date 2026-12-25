extends Node3D
## De intro en het einde van de eindbaas-map (FianlBossCinematic, IntroCinematic in level4) [B]
## C/_global/FianlBossCinematic.c (AnimateCinematic, Update, Impact, OnStageBossDied, SpawnPortal); doc 7 §5.3.
## skipIntro wordt nergens gelezen: de intro speelt altijd. Tijden zijn spel-tijd (WaitForSeconds):
##   t = 0    cutscene, zwarte balken, spelerscamera uit, draaiende camera aan
##   t = 1,5  meteoor aan: van y 700 met 250 eenheden/s naar MeteorDestination; inslag = explosie + trilling
##   t = 5,5  aankomst-portaal van de speler (MapGenerationFinalBoss.Spawn); de camera kijkt ernaar
##   t = 7,0  spelerscamera terug (FOV 85), FinalFightController.SpawnBoss()
##   t = 8,0  stagemuziek (hier: het bastrack bij Events.boss_spawned, scripts/audio/stage_audio.gd) [A] 1 s eerder
## Draaiende camera: CirclingCamera (RotateObject −2 °/s om (0, 1, 0,5)); CameraParent op (0, 0, −280) schuift
## met dt × 0,25 naar (0, 0, −180) (Update) [B]. De camera kijkt naar het midden of naar het doel [A].
## Na de dood van de baas: OnStageBossDied → SpawnPortal na 10 s (InvokeDelayed) [B].
## Speler [A]: zichtbaar 2,0 s na de start van het portaal (doc 4 §3.5: hij loopt erdoor van 2,0 tot 3,0 s);
## de klokken lopen 4,0 s na de start van het portaal (zoals stage.gd ARRIVAL_DELAY).

const SPAWN_PORTAL_SCRIPT := preload("res://scripts/map/spawn_portal.gd")
const SFX := preload("res://scripts/audio/sfx.gd")

const T_METEOR := 1.5               # [B]
const T_PORTAL := 5.5               # 1,5 + 4,0 [B]
const T_BOSS := 7.0                 # 5,5 + 1,5 [B]
const METEOR_START_Y := 700.0       # Meteor y [B]
const METEOR_SPEED := 250.0         # BossMeteor.speed [B]
const PORTAL_DELAY := 10.0          # OnStageBossDied: InvokeDelayed(SpawnPortal, 10) [B]
const PLAYER_VISIBLE_AFTER := 2.0   # [A]
const TIMERS_AFTER := 4.0           # [A] zoals stage.gd ARRIVAL_DELAY
const CAM_START_Z := -280.0         # CameraParent [B]
const CAM_END_Z := -180.0           # Update [B]
const CAM_SPIN := -2.0              # RotateObject level4#6094 [B]
const CAM_AXIS := Vector3(0, 1, 0.5)
const BAR_FRACTION := 0.12          # [O] hoogte van de zwarte balken
const SPAWN_PORTAL_REF := "GameObject:PlayerSpawnPortal@sharedassets2.assets#728"   # MapGenerationFinalBoss [B]

var stage: Node = null
var map: Node = null
var fight: Node = null
var running := false
var t := 0.0
var cam: Camera3D = null
var _pivot: Node3D = null
var _cam_z := CAM_START_Z
var _look_target := Vector3(0, 33, 0)
var _bars: CanvasLayer = null
var _meteor_on := false
var _meteor_hit := false
var _meteor_pos := Vector3.ZERO
var _meteor_vis: Node3D = null
var _portal: Node3D = null
var _steps := {}


func setup(p_stage: Node, p_fight: Node) -> void:
	stage = p_stage
	map = stage.map
	fight = p_fight
	if fight and fight.has_signal("boss_released"):
		fight.boss_released.connect(_on_stage_boss_died)


## AnimateCinematic, stap 0
func start() -> void:
	running = true
	t = 0.0
	# draaiende camera
	_pivot = Node3D.new()
	_pivot.name = "CirclingCamera"
	add_child(_pivot)
	var ps := load("res://assets/mb/prefabs/level4/CirclingCamera.tscn") as PackedScene
	if ps:
		var tmp := ps.instantiate() as Node3D
		_pivot.transform = tmp.get_meta("mb_root_transform", Transform3D.IDENTITY)
		tmp.free()
	cam = Camera3D.new()
	cam.name = "Camera"
	cam.fov = 60.0                    # [O] de FOV van de cinematic-camera staat niet in de data
	cam.far = 2000.0
	_pivot.add_child(cam)
	cam.position = Vector3(0, 0, _cam_z)
	cam.make_current()
	_look()
	# balken en HUD
	_bars = CanvasLayer.new()
	_bars.layer = 40
	add_child(_bars)
	for top in [true, false]:
		var r := ColorRect.new()
		r.color = Color.BLACK
		r.anchor_left = 0.0
		r.anchor_right = 1.0
		r.anchor_top = 0.0 if top else 1.0 - BAR_FRACTION
		r.anchor_bottom = BAR_FRACTION if top else 1.0
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_bars.add_child(r)
	_set_hud(false)
	_hide_player(true)


func _process(delta: float) -> void:
	if not running or MyTime.paused:
		return
	var dt := MyTime.delta
	t += dt
	# camera (Update): CameraParent schuift naar −180, de wortel draait
	if cam and cam.current:
		_cam_z = lerpf(_cam_z, CAM_END_Z, clampf(delta * 0.25, 0.0, 1.0))
		cam.position = Vector3(0, 0, _cam_z)
		_pivot.rotate(CAM_AXIS.normalized(), deg_to_rad(CAM_SPIN) * delta)
		_look()
	if t >= T_METEOR and _once("meteor"):
		_start_meteor()
	if _meteor_on and not _meteor_hit:
		_move_meteor(dt)
	if t >= T_PORTAL and _once("portal"):
		_spawn_player_portal()
	if t >= T_PORTAL + PLAYER_VISIBLE_AFTER and _once("player"):
		_hide_player(false)
	if t >= T_BOSS and _once("boss"):
		_end_intro()
	if t >= T_PORTAL + TIMERS_AFTER and _once("timers"):
		MyTime.start_stage_timers()


func _once(key: String) -> bool:
	if _steps.has(key):
		return false
	_steps[key] = true
	return true


func _look() -> void:
	if cam == null or not cam.is_inside_tree():
		return
	var to := _look_target - cam.global_position
	if to.length_squared() > 1e-4:
		cam.look_at(_look_target, Vector3.UP if absf(to.normalized().y) < 0.99 else Vector3.BACK)


## t = 1,5: meteoor aan (BossMeteor) [B]
func _start_meteor() -> void:
	_meteor_on = true
	var dest: Vector3 = map.meteor_destination.global_position if map and map.meteor_destination else Vector3(-0.7, 32.6, 0.2)
	var start: Vector3 = map.meteor.global_position if map and map.meteor else Vector3(1.7, METEOR_START_Y, -3.7)
	_meteor_pos = start
	_meteor_vis = Node3D.new()
	_meteor_vis.name = "MeteorVisual"
	add_child(_meteor_vis)
	var core := CombatFx.sprite(Color(1.0, 0.45, 0.1), 30.0)
	_meteor_vis.add_child(core)
	var glow := CombatFx.sprite(Color(1.0, 0.8, 0.3), 14.0)
	_meteor_vis.add_child(glow)
	var tr := CombatFx.trail(Color(1.0, 0.4, 0.1), 12.0, 48, 0.8)
	if tr:
		_meteor_vis.add_child(tr)
	_meteor_vis.global_position = _meteor_pos
	_look_target = dest
	SFX.play_lin("MeteorFalling", 0.6)


## MoveTowards met 250/s [B]/[A]
func _move_meteor(dt: float) -> void:
	var dest: Vector3 = map.meteor_destination.global_position if map and map.meteor_destination else Vector3(-0.7, 32.6, 0.2)
	_meteor_pos = _meteor_pos.move_toward(dest, METEOR_SPEED * dt)
	if _meteor_vis:
		_meteor_vis.global_position = _meteor_pos
	if _meteor_pos.distance_to(dest) < 0.01:
		_impact(dest)


## Impact: explosie, schermtrilling (en controller-trilling); geen schade [B]
func _impact(p: Vector3) -> void:
	_meteor_hit = true
	if _meteor_vis:
		_meteor_vis.queue_free()
		_meteor_vis = null
	CombatFx.explosion(p, 25.0, Color(1.0, 0.35, 0.1), 1.2)
	CombatFx.explosion(p + Vector3.UP * 3.0, 15.0, Color(1.0, 0.85, 0.4), 0.8)
	SFX.play_lin("MeteorImpact", 0.8)
	SFX.play_lin("retro_explosion_poison", 0.5)
	_shake(1.0, 2.0)
	_look_target = Vector3(0, 33, 0)


func _shake(duration: float, strength: float) -> void:
	if cam == null:
		return
	var tw := create_tween()
	var steps := int(duration / 0.05)
	for i in steps:
		var k := 1.0 - float(i) / float(steps)
		tw.tween_property(cam, "h_offset", randf_range(-1, 1) * strength * k, 0.025)
		tw.tween_property(cam, "v_offset", randf_range(-1, 1) * strength * k, 0.025)
	tw.tween_property(cam, "h_offset", 0.0, 0.05)
	tw.tween_property(cam, "v_offset", 0.0, 0.05)


## t = 5,5: MapGenerationFinalBoss.Spawn: portaal op spawnPosition met LookRotation(−spawnDirection) [B]
func _spawn_player_portal() -> void:
	var sp: Vector3 = map.spawn_position if map else Vector3.ZERO
	var dir: Vector3 = map.spawn_direction if map else Vector3.FORWARD
	_portal = Behaviours.instance(SPAWN_PORTAL_REF)
	if _portal == null:
		_portal = Node3D.new()
	_portal.name = "PlayerSpawnPortal"
	add_child(_portal)
	_portal.global_position = sp
	var back := -dir
	if Vector2(back.x, back.z).length_squared() > 1e-6:
		_portal.look_at(sp - back, Vector3.UP)   # Godot kijkt langs −Z; Unity-vooruit (+Z) = −spawnDirection
	var p := Node.new()
	p.set_script(SPAWN_PORTAL_SCRIPT)
	p.name = "SpawnPortal"
	_portal.add_child(p)
	p.setup(_portal, {})
	_look_target = sp + Vector3.UP * 3.0
	SFX.play_lin("PortalOpen", 0.5)


## t = 7,0: spelerscamera terug, de baas verschijnt [B]; balken en HUD weg [A]
func _end_intro() -> void:
	var player: Node = stage.player if stage else null
	if player and player.get("camera"):
		(player.camera as Camera3D).make_current()
	if cam:
		cam.current = false
	if _bars:
		_bars.queue_free()
		_bars = null
	_set_hud(true)
	if fight and fight.has_method("spawn_boss"):
		fight.spawn_boss()


func _hide_player(hide: bool) -> void:
	var player: Node = stage.player if stage else null
	if player == null:
		return
	var r: Variant = player.get("renderer")
	if r is Node3D:
		(r as Node3D).visible = not hide


func _set_hud(on: bool) -> void:
	var ui: Node = stage.ui if stage else null
	if ui == null:
		return
	var hud: Variant = ui.get("hud")
	if hud is CanvasItem:
		var layer := (hud as CanvasItem).get_parent()
		while layer and not (layer is CanvasLayer):
			layer = layer.get_parent()
		if layer is CanvasLayer:
			(layer as CanvasLayer).visible = on


## OnStageBossDied: SpawnPortal na 10 s [B]
func _on_stage_boss_died() -> void:
	get_tree().create_timer(PORTAL_DELAY, false).timeout.connect(_spawn_final_portal)


## SpawnPortal: finalPortal.SetActive(true) [B]
func _spawn_final_portal() -> void:
	if not is_inside_tree() or map == null or map.portal_final == null:
		return
	var beh: Node = map.portal_final.get_node_or_null("mb_InteractablePortalFinal")
	if beh and beh.has_method("activate"):
		beh.activate()
	else:
		map.portal_final.visible = true
	Events.portal_opened.emit()     # [A] HUD-doel "Enter the Portal"
