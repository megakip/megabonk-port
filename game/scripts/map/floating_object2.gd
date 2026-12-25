extends Node
## FloatingObject2 (C/_global/FloatingObject2.c) [B]: een object draait om de wereld-as omhoog en deint op en neer. Staat
## op de quest-banaan (BananaPickupQuest) en de andere quest-pickups (KatanaQuest, ShotgunQuest, LuckTomePickupQuest,
## CryptKeyPickup), Hat, KeyPickupMonke, OldMask en Snek (data/_components/FloatingObject2). Gekoppeld via
## Behaviours.REGISTRY.
##   Start:  defaultPosition = transform.position (hier: het eerste beeld dat het object zichtbaar is)
##   Update: transform.Rotate(Vector3.up, deltaTime x rotationSpeed, Space.World);
##           position = defaultPosition + up x sin(moveSpeed x eulerAngles.y x Deg2Rad) x heightOffset
## Waarden uit de data (banaan: heightOffset 0,25, rotationSpeed 60, moveSpeed 2); de standaard van de constructor
## (0,2 / 10 / 1) alleen als ze ontbreken.
## Unity -> Godot met de X-spiegel (UnityConv): +hoek om omhoog in Unity = -hoek in Godot. eulerAngles.y wordt
## bijgehouden (begin uit de draaiing, dan + de gedraaide hoek) in plaats van elk beeld uit de matrix gehaald. Dat is
## gelijk zolang alleen om omhoog gedraaid wordt, ook in gimbal lock: de banaan ligt -90 graden om x, Unity zet z dan op
## 0 en y = de draaihoek (UM.u_euler_angles) [A]. De draaiing gaat vanaf de begin-basis (geen opstapelende afronding).
## Verborgen of buiten de boom: niets doen (een verborgen hoed in een cadeau begint pas als hij zichtbaar wordt).

const UM := preload("res://scripts/map/unity_math.gd")

var target: Node3D
var height_offset := 0.2
var rotation_speed := 10.0
var move_speed := 1
var _started := false
var _default_pos := Vector3.ZERO
var _basis0 := Basis.IDENTITY
var _yaw0 := 0.0             # eulerAngles.y (graden) bij Start
var _turned := 0.0           # graden om omhoog sinds Start (Unity-zin), modulo 360


func setup(p_target: Node3D, settings: Dictionary) -> void:
	target = p_target
	height_offset = float(settings.get("heightOffset", 0.2))
	rotation_speed = float(settings.get("rotationSpeed", 10.0))
	move_speed = int(settings.get("moveSpeed", 1))


func _process(delta: float) -> void:
	if target == null or not target.is_visible_in_tree():
		return
	if not _started:
		_started = true
		_default_pos = target.global_position
		_basis0 = target.global_basis
		_yaw0 = UM.u_euler_angles(UM.g2u_quat(_basis0.get_rotation_quaternion())).y
	_turned = fposmod(_turned + delta * rotation_speed, 360.0)
	var ey := deg_to_rad(_yaw0 + _turned)
	target.global_transform = Transform3D(Basis(Vector3.UP, deg_to_rad(-_turned)) * _basis0,
		_default_pos + Vector3.UP * (sin(float(move_speed) * ey) * height_offset))


## Voor tests: de begin-plek (Start) en de opgetelde draaihoek in graden.
func default_position() -> Vector3:
	return _default_pos


func turned_degrees() -> float:
	return _turned
