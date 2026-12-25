extends Node3D
## PlayerCamera + CameraShakerController + MilkShake (doc 6 §6; code C/_global/PlayerCamera.c,
## CameraShakerController.c, C/MilkShake/*.c; data D/_components/PlayerCamera, D/ShakePreset).
## Loopt altijd (ook bij pauze, zoals de Unity-tijd van de camera); de invoer zelf staat stil bij pauze.
##   kop      = Head + (0, offset.y, 0) + (0, −0,5, 0)
##   gewenstZ = clamp(runTimer / 1320; 0; 1,5) · 15 + offset.z (11 + camera_distance) + fovTerm
##   z        = gewenstZ, of de kortste bolcast-treffer (straal 1, lagen TransparentFX + Ground + Object; overlap bij de
##              start = 0)
##   huidigZ += (z − huidigZ) · clamp01(30 dt)
##   positie  = kop + (0,1,0) − vooruit · huidigZ − (0, bob, 0)
##   en CheckFadeObjects (straal 6): bomen e.d. tussen camera en speler worden doorzichtig (camera_fade.gd)

const CAMERA_FADE := preload("res://scripts/player/camera_fade.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): camera per beeld
const OFFSET_3RD := Vector3(0.0, 0.0, 11.0)   # scene-waarde offset3rdPerson [B] D/_components/PlayerCamera
const MAX_EXTRA_ZOOMOUT := 15.0               # ctor maxExtraZoomoutDistance [B]
const ZOOMOUT_TIME := 1320.0                  # runTimer / 1320 [B]
const CAMERA_RADIUS := 1.0                    # ctor cameraRadius [B]
const COLLISION_MASK := (1 << 1) | (1 << 8) | (1 << 12)   # whatIsCameraCollision 4354 [B] doc 6 §6.4
const IGNORE_TAGS := [20002, 20003, 20004, 20007]          # CameraFade, Interactable, CameraIgnore, Ignore [B]
const NEAR := 0.2                             # [B] doc 6 §6.1
const FADE_RADIUS := 6.0                      # CheckFadeObjects(ray, afstand, 6.0) in GetCameraPosition [B]

## Instellingen (CFVideoSettings / CFGameSettings ctor [B]): fov 85, camera_distance 0, camera_shake aan.
@export var fov := 85
@export var camera_distance := 0.0
@export var camera_shake := true

var player: Node = null
var camera: Camera3D = null
var shake_node: Node3D = null
var camera_state := 1            # ECameraState: 0 Portal (aankomst), 1 Player3rd, 3 Death
var current_z := 11.0
var current_bob := 0.0
var desired_bob := 0.0
var _shakes: Array = []          # MilkShake ShakeInstance's
var _grind_shake: Dictionary = {}
var _damage_shake_ready_at := 0.0
var _noise := FastNoiseLite.new()
var _presets := {}
var fade = CAMERA_FADE.new()     # CameraFadeObject's die nu doorzichtig zijn
# I1 (24-10, Switch-test 5): de bolcast-vraag één keer maken en hergebruiken (was: elk beeld een nieuwe
# PhysicsShapeQueryParameters3D + SphereShape3D). Zelfde vragen, zelfde uitkomst. _cast_ex = de uitsluitlijst met alleen de speler;
# komen er tijdens een cast lichamen bij (tag CameraIgnore e.d.), dan wordt de lijst daarna weer teruggezet.
var _cast_q: PhysicsShapeQueryParameters3D = null
var _cast_s: SphereShape3D = null
var _cast_ex: Array[RID] = []
var _cast_base := 0
var _shake_zero := false           # I1: het Shake-knooppunt staat op nul en er is geen schudding: dan hoeft hij niet elk beeld gezet te worden


func setup(p: Node) -> void:
	player = p
	shake_node = $Shake
	camera = $Shake/Camera
	camera.fov = float(int(fov))                 # verticale FOV [A]
	camera.near = NEAR
	var sd := Run.stage_data()
	camera.far = float(sd.get("farClipPlane", 800.0)) if not sd.is_empty() else 800.0
	camera.current = true
	current_z = OFFSET_3RD.z + camera_distance
	_noise.noise_type = FastNoiseLite.TYPE_PERLIN
	_noise.frequency = 1.0
	for n in ["DamageShake", "Landing", "GrindShake", "Explosion"]:
		_presets[n] = Data.so("ShakePreset", n)
	player.grind_toggled.connect(_on_grind_toggled)
	if player.health:
		player.health.took_damage.connect(_on_took_damage)
	_update_camera(0.0, true)


## PlayerCamera.OnPlayerLanded: bij valsnelheid ≥ 6 wordt gewensteBob 2. [B]
## PlayerFx.OnLanded: landing-schudding bij ≥ 8. [B] doc 6 §6.6
func on_player_landed(fall_speed: float) -> void:
	if fall_speed >= 6.0:
		desired_bob = 2.0
	if fall_speed >= 8.0:
		add_shake("Landing")


## GameManager.DoDeathAnimation → PlayerCamera.DeathCamera: staat 3. [B]
func death_camera() -> void:
	camera_state = 3


func _process(delta: float) -> void:
	if PERF_LOG.sys_on:                      # [perf sys] meetpunt (24-10): camera per beeld (telt bij speler)
		var pk := PERF_LOG.sys_in(PERF_LOG.S_PL)
		_camera_update(delta)
		PERF_LOG.sys_out(pk)
	else:
		_camera_update(delta)


func _camera_update(delta: float) -> void:
	if player == null:
		return
	# PlayerCamera.Update / UpdateBob (Unity-tijd, ook bij pauze) [B]
	desired_bob = lerpf(desired_bob, 0.0, clampf(delta * 7.0, 0.0, 1.0))
	current_bob = lerpf(current_bob, desired_bob, clampf(delta * 12.0, 0.0, 1.0))
	fade.update()      # CameraFadeObject.Update (MyTime) [B]
	match camera_state:
		3:
			_death_cam(delta)
		0:
			# Aankomst: geen portaalcamera (geen portaalobject); volgt de speler zonder invoer. [O] keuze
			if not MyTime.paused:
				_update_camera(delta, false)
		_:
			# PlayerInput.Update → CameraInput: alleen als de invoer niet geblokkeerd is. [B]
			if not player.input_blocked():
				_update_camera(delta, false)
	_update_shake(delta)


func _cam_forward() -> Vector3:
	var p := deg_to_rad(player.camera_rotation.x)
	var y := deg_to_rad(player.camera_rotation.y)
	return Vector3(-sin(y) * cos(p), -sin(p), cos(y) * cos(p))    # Euler(pitch, yaw) · +Z, gespiegeld


func _update_camera(delta: float, snap: bool) -> void:
	var fwd := _cam_forward()
	global_basis = Basis.looking_at(fwd, Vector3.UP)
	global_position = _camera_position(delta, fwd, snap)


## PlayerCamera.GetCameraPosition. [B]
func _camera_position(delta: float, fwd: Vector3, snap: bool) -> Vector3:
	var head: Vector3 = player.render_head_position() + Vector3.UP * OFFSET_3RD.y + Vector3.DOWN * 0.5
	var t := clampf(MyTime.run_timer / ZOOMOUT_TIME, 0.0, 1.5)
	if Run.final_boss_stage:
		t *= 0.5       # zolang de eindbaas leeft [B]; of hij leeft weet de speler niet: [O] keuze altijd × 0,5
	var f := camera.fov
	var fov_term := 0.0
	if f < 90.0:
		fov_term = (90.0 - f) / 5.0
	elif f > 90.0:
		fov_term = -(f - 90.0) / 10.0
	var z := t * MAX_EXTRA_ZOOMOUT + OFFSET_3RD.z + camera_distance + fov_term
	var hit := _sphere_cast(head - fwd * CAMERA_RADIUS, -fwd, z - CAMERA_RADIUS)
	# CheckFadeObjects met dezelfde straal en de gewenste afstand (niet de treffer) [B]
	if is_inside_tree():
		fade.check(get_world_3d().direct_space_state, head - fwd * CAMERA_RADIUS, -fwd, z - CAMERA_RADIUS,
				FADE_RADIUS, COLLISION_MASK)
	if hit >= 0.0:
		z = hit
	if snap:
		current_z = z
	else:
		current_z += (z - current_z) * clampf(delta * 30.0, 0.0, 1.0)
	return head + Vector3.UP - fwd * current_z + Vector3.DOWN * current_bob


## Physics.SphereCastAll (straal 1) → kortste afstand; triggers en tags CameraFade/CameraIgnore/Ignore/Interactable
## tellen niet. Geen minimumafstand. −1 = geen treffer. [B]
## Zit de bol bij de start al in een collider, dan geeft SphereCastAll die met afstand 0 (Unity-documentatie) [A]: de
## camera komt dan op het hoofd. Jolts cast_motion slaat zo'n lichaam juist over (getest: [1, 1]), en bij het terrein
## (één lichaam) dan het hele terrein; daarom eerst apart op overlap testen. docs/11 §11b "Camera vlak achter de speler".
func _sphere_cast(origin: Vector3, dir: Vector3, length: float) -> float:
	if length <= 0.0 or not is_inside_tree():
		return -1.0
	if _cast_q == null:
		_cast_s = SphereShape3D.new()
		_cast_s.radius = CAMERA_RADIUS
		_cast_q = PhysicsShapeQueryParameters3D.new()
		_cast_q.shape = _cast_s
		_cast_q.collision_mask = COLLISION_MASK
		_cast_q.collide_with_areas = false
		if player is CollisionObject3D:
			_cast_ex.append((player as CollisionObject3D).get_rid())
		_cast_base = _cast_ex.size()
		_cast_q.exclude = _cast_ex
	var r := _sphere_cast_run(get_world_3d().direct_space_state, _cast_q, origin, dir, length)
	if _cast_ex.size() > _cast_base:           # er waren lichamen bij gekomen: de uitsluitlijst weer terug naar alleen de speler
		_cast_ex.resize(_cast_base)
		_cast_q.exclude = _cast_ex
	return r


func _sphere_cast_run(space: PhysicsDirectSpaceState3D, q: PhysicsShapeQueryParameters3D, origin: Vector3, dir: Vector3,
		length: float) -> float:
	for _i in 6:
		q.transform = Transform3D(Basis.IDENTITY, origin)
		q.motion = Vector3.ZERO
		var start := space.get_rest_info(q)
		if not start.is_empty():
			var c0: Object = instance_from_id(int(start.get("collider_id", 0)))
			if c0 and _tag_of(c0) in IGNORE_TAGS:
				_cast_ex.append(start.get("rid"))
				q.exclude = _cast_ex
				continue
			return 0.0
		q.motion = dir * length
		var r := space.cast_motion(q)
		if r.size() < 2 or r[1] >= 1.0:
			return -1.0
		# wie is er geraakt? (voor de tag-controle)
		q.transform = Transform3D(Basis.IDENTITY, origin + dir * length * r[1])
		q.motion = Vector3.ZERO
		var info := space.get_rest_info(q)
		if info.is_empty():
			return length * r[0]
		var col: Object = instance_from_id(int(info.get("collider_id", 0)))
		if col and _tag_of(col) in IGNORE_TAGS:
			_cast_ex.append(info.get("rid"))
			q.exclude = _cast_ex
			continue
		return length * r[0]
	return -1.0


static func _tag_of(o: Object) -> int:
	if o is Node:
		var n: Node = o
		if n.has_meta("mb_tag"):
			return int(n.get_meta("mb_tag"))
		if n.get_parent() and n.get_parent().has_meta("mb_tag"):
			return int(n.get_parent().get_meta("mb_tag"))
	return 0


## PlayerCamera.DeathCam: draai met dt naar de speler (+0,55 langs zijn omhoog), schuif met 0,5·dt naar
## speler + (0; 4,5; 0). [B]
func _death_cam(delta: float) -> void:
	var r: Node3D = player.renderer
	var up := r.global_basis.y.normalized() if r else Vector3.UP
	var target: Vector3 = player.global_position + up * 0.55
	var to := target - global_position
	if to.length_squared() > 1e-6:
		var look := UnityConv.looking_at(to.normalized(), Vector3.UP)    # recht boven de speler: geen waarschuwing
		global_basis = global_basis.orthonormalized().slerp(look, clampf(delta, 0.0, 1.0))
	global_position = global_position.lerp(target + Vector3.UP * 4.5, clampf(delta * 0.5, 0.0, 1.0))


# =====================================================================================
# Schermschudden (MilkShake) [B] doc 6 §6.6
# =====================================================================================

## Nieuwe schudding volgens een preset (OneShot of Sustained).
func add_shake(preset_name: String) -> Dictionary:
	var p: Dictionary = _presets.get(preset_name, {})
	if p.is_empty() or not camera_shake:
		return {}
	var s := {
		"seed": randf_range(-10000.0, 10000.0),
		"strength": float(p.get("strength", 0.0)),
		"roughness": float(p.get("roughness", 1.0)),
		"fade_in": float(p.get("fadeIn", 0.0)),
		"fade_out": float(p.get("fadeOut", 0.0)),
		"pos_inf": UnityConv.scale(p.get("positionInfluence")),
		"rot_inf": UnityConv.scale(p.get("rotationInfluence")),
		"one_shot": str(p.get("shakeType", "OneShot")) == "OneShot",
		"fade": 0.0 if float(p.get("fadeIn", 0.0)) > 0.0 else 1.0,
		"state": 0,          # 0 fade-in, 1 vol, 2 fade-out
		"noise_t": 0.0,
	}
	_shakes.append(s)
	return s


func stop_shake(s: Dictionary) -> void:
	if not s.is_empty():
		s["state"] = 2
		s["one_shot"] = true


## A_TakeDamage: schade > 1, niet uit HealthRegen, afkoeling 0,25 s MyTime → DamageShake. [B]
func _on_took_damage(dc: Dictionary, _shield_hit: bool) -> void:
	if float(dc.get("damage", 0.0)) <= 1.0 or str(dc.get("source", "")) == "HealthRegen":
		return
	if MyTime.time < _damage_shake_ready_at:
		return
	_damage_shake_ready_at = MyTime.time + 0.25
	add_shake("DamageShake")


## A_ToggleGrind → GrindShake aanhoudend (uitfaden 0,1 s). [B]
func _on_grind_toggled(on: bool) -> void:
	if on:
		_grind_shake = add_shake("GrindShake")
	else:
		if not _grind_shake.is_empty():
			_grind_shake["fade_out"] = 0.1
			stop_shake(_grind_shake)
		_grind_shake = {}


## ShakeInstance.UpdateShake + Shaker.Update: ruis = 2·(Perlin − 0,5) · sterkte · fade · invloed. [B]
func _update_shake(delta: float) -> void:
	if _shakes.is_empty():
		if not _shake_zero and shake_node:      # I1: zonder schudding eenmaal op nul zetten (was: elk beeld twee transformzetten)
			shake_node.position = Vector3.ZERO
			shake_node.rotation_degrees = Vector3.ZERO
			_shake_zero = true
		return
	_shake_zero = false
	var pos := Vector3.ZERO
	var rot := Vector3.ZERO
	var keep: Array = []
	for s in _shakes:
		match int(s["state"]):
			0:
				if s["fade_in"] > 0.0:
					s["fade"] = minf(float(s["fade"]) + delta / float(s["fade_in"]), 1.0)
				else:
					s["fade"] = 1.0
				if s["fade"] >= 1.0:
					s["state"] = 2 if s["one_shot"] else 1
			2:
				if s["fade_out"] > 0.0:
					s["fade"] = maxf(float(s["fade"]) - delta / float(s["fade_out"]), 0.0)
				else:
					s["fade"] = 0.0
		var f: float = s["fade"]
		s["noise_t"] = float(s["noise_t"]) + float(s["roughness"]) * f * delta
		var nt: float = s["seed"] + s["noise_t"]
		var n := Vector3(_noise.get_noise_2d(nt, 0.0), _noise.get_noise_2d(nt, 50.0), _noise.get_noise_2d(nt, 100.0))
		var k := float(s["strength"]) * f
		var pi: Vector3 = s["pos_inf"]
		var ri: Vector3 = s["rot_inf"]
		pos += Vector3(n.x * pi.x, n.y * pi.y, n.z * pi.z) * k
		rot += Vector3(n.z * ri.x, n.x * ri.y, n.y * ri.z) * k
		if not (int(s["state"]) == 2 and f <= 0.0):
			keep.append(s)
	_shakes = keep
	if shake_node:
		shake_node.position = Vector3(-pos.x, pos.y, pos.z)                          # lokaal, X gespiegeld
		shake_node.rotation_degrees = Vector3(rot.x, -rot.y, -rot.z)
