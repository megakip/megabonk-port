extends Node
## Gedrag van een pylon in de eindbaas-arena (BossPylon) [B] C/_global/BossPylon.c (ctor, Set, MoveUpdate,
## FindChargeTime, ChargeUpdate, Complete, Despawn, OnTriggerEnter/Exit); doc 7 §5.7.
##  - Set(baas): aan, 14 eenheden onder zijn plek, komt in 2,0 s omhoog (InOutQuad); zone uit, voortgang 0.
##  - Laden (elk beeld, MyTime.deltaTime): speler in de zone → voortgang += dt / laadtijd; niet in de zone →
##    voortgang −= dt / (laadtijd × 0,25). Laadtijd 5,0 s; Wrench: 5 − n × 0,05 (n hoogstens 10).
##  - Bij 1,0: Complete → A_Charged (de FinalFightController), dan zakt hij weer 14 eenheden (2 s) en gaat uit.
##  - Laser: een boog van 10 punten (hoogte 15) van de pylon naar de baas.
## De zone is de trigger-bol van de prefab: straal 0,5 × schaal 38 = 19 [B]. "In de zone" = het middelpunt van de
## speler binnen 19 + 0,6 (straal van de speler) [A].
## Beeld [A]: moveFx en de cirkel-UI zijn niet omgezet; hier een Label3D met de voortgang, de zone-bol uit de prefab
## (Forcefield_Shrine) en een eigen boog-lijn. Complete [B]: finishParticles = ChargeShrineFinishFx op de plek van de
## pylon met startColor = zoneColor (0, 1, 1) en 0,2 s later ScoreUi '+1' 'Pylon Stopped!' (BossPylon.c Complete,
## ScorePopup); eerder een platte ring (CombatFx) en een tekst boven de pylon.

signal charged(pylon: Node)

const CHARGE_TIME := 5.0            # ctor [B]
const ARC_POINTS := 10              # arcPointCount [B]
const ARC_HEIGHT := 15.0            # arcHeight [B]
const HEIGHT := 14.0                # height [B]
const MOVE_OVER_SECONDS := 2.0      # moveOverSeconds [B]
const WRENCH_MIN_FACTOR := 0.9      # FindChargeTime: chargeTime × 0,9 bij 10 stapels [B]
const ZONE_RADIUS := 19.0           # trigger_sphere 0,5 × 38 [B]
const PLAYER_RADIUS := 0.6          # [A]
const LASER_COLOR := Color(0.2, 0.9, 1.0, 0.9)    # zoneColor (0, 1, 1) [B]; laserkleur [A]
const SFX := preload("res://scripts/audio/sfx.gd")
const SCORE_UI := preload("res://scripts/ui/score_ui.gd")
const FINISH_FX := "GameObject:ChargeShrineFinishFx@sharedassets1.assets#3961"      # finishParticles [B] data/_components/BossPylon
const ZONE_COLOR := Color(0.0, 1.0, 1.0, 1.0)      # Start: zoneColor = (0, 1, 1, 1) [B]
## De zone-bol (Forcefield_Shrine) was in Unity een doorzichtig krachtveld; de omgezette toon-shader tekent hem dicht
## en vult dan het beeld als de camera erin staat. Hier een eigen doorzichtige bol met een rand (fresnel) [A].
const ZONE_SHADER_CODE := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
uniform vec4 zone_color : source_color = vec4(0.0, 1.0, 1.0, 1.0);
uniform float strength = 0.35;
void fragment() {
	float rim = pow(1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), 3.0);
	ALBEDO = zone_color.rgb;
	ALPHA = clamp(rim * strength + 0.03, 0.0, 1.0);
}
"""
static var _zone_shader: Shader = null

var target: Node3D = null
var settings := {}
var start_position := Vector3.ZERO
var boss_id := -1
var active := false
var completed := false
var burying := false
var charging := false
var charge_progress := 0.0
var current_charge_time := CHARGE_TIME
var _move_t := 1.0
var _from := Vector3.ZERO
var _to := Vector3.ZERO
var _zone: MeshInstance3D = null
var _label: Label3D = null
var _laser: MeshInstance3D = null
var _laser_mesh: ImmediateMesh = null
var _score_time := -1.0             # Complete: Invoke("ScorePopup", 0,2)


func setup(p_target: Node3D, p_settings: Dictionary) -> void:
	target = p_target
	settings = p_settings
	start_position = target.position
	UnityFx.warm([FINISH_FX])          # het eind-effect bij het laden omzetten, niet midden in het gevecht
	_zone = target.get_node_or_null("mesh") as MeshInstance3D
	if _zone:
		if _zone_shader == null:
			_zone_shader = Shader.new()
			_zone_shader.code = ZONE_SHADER_CODE
		var zm := ShaderMaterial.new()
		zm.shader = _zone_shader
		_zone.material_override = zm
		_zone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.fixed_size = true
	_label.pixel_size = 0.004
	_label.font_size = 48
	_label.outline_size = 12
	_label.modulate = Color(0.4, 1.0, 1.0)
	_label.position = Vector3(0, 0.25, 0)     # lokaal (schaal 38): ~9,5 boven de pylon
	_label.visible = false
	target.add_child(_label)
	_laser_mesh = ImmediateMesh.new()
	_laser = MeshInstance3D.new()
	_laser.mesh = _laser_mesh
	_laser.top_level = true
	_laser.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_color = LASER_COLOR
	m.vertex_color_use_as_albedo = true
	_laser.material_override = m
	target.add_child(_laser)
	_set_solid(false)


## In Unity staat een pylon uit (SetActive(false)) tot Set; dan heeft hij ook geen botsvorm. Hier: de
## StaticBody3D's van de prefab uit de natuurkunde halen zolang de pylon weg is [B]/[A].
func _set_solid(on: bool) -> void:
	var stack: Array[Node] = [target]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is StaticBody3D:
			n.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED


func _enemies() -> Node:
	if Run.stage and is_instance_valid(Run.stage) and "enemies" in Run.stage:
		return Run.stage.get("enemies")
	return null


## BossPylon.Set(enemy)
func set_boss(p_boss_id: int) -> void:
	boss_id = p_boss_id
	active = true
	completed = false
	burying = false
	charging = false
	charge_progress = 0.0
	_find_charge_time()
	target.visible = true
	_set_solid(true)
	if _zone:
		_zone.visible = false            # zoneRenderer.enabled = false tot hij boven is [B]/[A]
	_from = start_position + Vector3.DOWN * HEIGHT
	_to = start_position
	target.position = _from
	_move_t = 0.0
	_label.visible = true
	_update_label()
	SFX.play_lin("PylonHover", 0.4)       # audioStart / moveFx [A] welke klank bij het opkomen


## BossPylon.Despawn: meteen uit (de baas is dood).
func despawn() -> void:
	active = false
	burying = false
	target.visible = false
	_set_solid(false)
	_laser_mesh.clear_surfaces()


## BossPylon.FindChargeTime [B]
func _find_charge_time() -> void:
	current_charge_time = CHARGE_TIME
	if Run.inventory and Run.inventory.has_method("item_amount"):
		var n := clampi(int(Run.inventory.item_amount("Wrench")), 0, 10)
		if n > 0:
			var lo := CHARGE_TIME * WRENCH_MIN_FACTOR
			current_charge_time = clampf(CHARGE_TIME - float(n) * ((CHARGE_TIME - lo) / 10.0), lo, CHARGE_TIME)


func _process(_d: float) -> void:
	if target == null or not target.visible or MyTime.paused:
		return
	if _score_time >= 0.0 and MyTime.time >= _score_time:
		_score_time = -1.0
		# ScorePopup: ScoreUi.AddScore(POPUP_PYLON, "+1", true, true, 1,0) [B] (kop zoals ChargeShrine, StringLiteral__1)
		SCORE_UI.add_score(Data.text("Game_ScoreUi/POPUP_PYLON", "Pylon Stopped!"), "+1", true, true, 1.0)
	_move_update()
	if active and not completed and not burying:
		_check_player()
		_charge_update()
	_draw_laser()


## MoveUpdate: InOutQuad van from naar to in moveOverSeconds (MyTime.deltaTime) [B]
func _move_update() -> void:
	if _move_t >= 1.0:
		return
	_move_t = clampf(_move_t + MyTime.delta / MOVE_OVER_SECONDS, 0.0, 1.0)
	var e := _in_out_quad(_move_t)
	target.position = _from.lerp(_to, e)
	if _move_t >= 1.0:
		if burying:
			target.visible = false
			active = false
			_set_solid(false)
		elif _zone:
			_zone.visible = true


## OnTriggerEnter / OnTriggerExit: charging = speler in de zone [B]/[A]
func _check_player() -> void:
	var p: Node = Run.stage.player if Run.stage else null
	if p == null or _move_t < 1.0:
		charging = false
		return
	var c: Vector3 = p.center_position() if p.has_method("center_position") else (p as Node3D).global_position
	charging = c.distance_to(target.global_position) <= ZONE_RADIUS + PLAYER_RADIUS


## ChargeUpdate [B]
func _charge_update() -> void:
	if charge_progress >= 1.0:
		return
	if not charging and charge_progress <= 0.0:
		_update_label()
		return
	if charging:
		charge_progress += MyTime.delta / current_charge_time
	else:
		charge_progress -= MyTime.delta / (current_charge_time * 0.25)
	if charge_progress >= 1.0:
		charge_progress = 1.0
		_complete()
	elif charge_progress <= 0.0:
		charge_progress = 0.0
	_update_label()


## Complete: klaar, A_Charged, dan wegzakken (Bury) [B]
func _complete() -> void:
	completed = true
	SFX.play_lin("shrine_complete", 0.5)  # audioComplete [B]
	# Instantiate(finishParticles, positie, identity), ParticleSystem.startColor = zoneColor [B]: het wortel-systeem
	var fx: Node3D = UnityFx.spawn(FINISH_FX, Transform3D(Basis.IDENTITY, target.global_position))
	if fx:
		fx.call("set_start_color", ZONE_COLOR, 0)
	_label.visible = false
	if _zone:
		_zone.visible = false
	_score_time = MyTime.time + 0.2       # Invoke("ScorePopup", 0,2) [B]
	charged.emit(self)
	_bury()


func _bury() -> void:
	burying = true
	_from = target.position
	_to = start_position + Vector3.DOWN * HEIGHT
	_move_t = 0.0
	_laser_mesh.clear_surfaces()


func _update_label() -> void:
	_label.text = "%d%%" % int(round(charge_progress * 100.0))
	_label.modulate = Color(1, 1, 1) if charging else Color(0.4, 1.0, 1.0)
	if _zone and _zone.material_override is ShaderMaterial:
		# ChargeUpdate kleurt de zone mee met de voortgang [B]; hoe precies [A]
		(_zone.material_override as ShaderMaterial).set_shader_parameter("strength", 0.35 + 0.65 * charge_progress)


## DrawLaser: boog van 10 punten met hoogte 15 van de pylon naar de baas [B]; vorm (sinus-boog) [A]
func _draw_laser() -> void:
	_laser_mesh.clear_surfaces()
	if not active or completed or burying:
		return
	var em := _enemies()
	if em == null or not em.is_alive(boss_id):
		return
	var a := target.global_position + Vector3.UP * 4.0
	var b: Vector3 = em.center_of_slot(em.id_to_slot(boss_id))
	_laser_mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	for i in ARC_POINTS:
		var t := float(i) / float(ARC_POINTS - 1)
		var p := a.lerp(b, t) + Vector3.UP * sin(t * PI) * ARC_HEIGHT
		_laser_mesh.surface_set_color(LASER_COLOR)
		_laser_mesh.surface_add_vertex(p)
	_laser_mesh.surface_end()


static func _in_out_quad(t: float) -> float:
	return 2.0 * t * t if t < 0.5 else 1.0 - pow(-2.0 * t + 2.0, 2.0) / 2.0

