extends Node3D
## Plaatsvervanger-speler voor de vijand-test: velocity, center_position(), health.take_damage(dc).
## Loopt (als auto_move aan staat) in een grote cirkel. global_position = voeten; midden 1,5 m hoger (capsule 3 m).

class TestHealth:
	extends Node
	var hp := 100000.0
	var max_hp := 100000.0
	var hits := 0
	var damage_total := 0.0
	var contact_hits := 0
	var last_dc := {}
	var statuses := {}

	func take_damage(dc: Dictionary) -> void:
		hits += 1
		if dc.get("contact", false):
			contact_hits += 1
		damage_total += float(dc.get("damage", 0.0))
		hp = maxf(0.0, hp - float(dc.get("damage", 0.0)))
		last_dc = dc
		Events.player_damaged.emit(float(dc.get("damage", 0.0)), str(dc.get("source", "")))

	func is_dead() -> bool:
		return hp <= 0.0

	func heal(a: float) -> void:
		hp = minf(max_hp, hp + a)

	func add_status(n: String, d: float) -> void:
		statuses[n] = MyTime.time + d


var health: TestHealth = null
var velocity := Vector3.ZERO
var auto_move := true
var speed := 8.0
var circle_radius := 35.0
var is_teleporting := false
var _angle := 0.0
var _mesh: MeshInstance3D = null


func _ready() -> void:
	health = TestHealth.new()
	health.name = "Health"
	add_child(health)
	_mesh = MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 0.6
	cm.height = 3.0
	_mesh.mesh = cm
	_mesh.position = Vector3(0, 1.5, 0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.2, 0.4, 1.0)
	_mesh.material_override = mat
	add_child(_mesh)


func _physics_process(dt: float) -> void:
	if MyTime.paused:
		return
	if auto_move:
		_angle += speed / circle_radius * dt
		var np := Vector3(cos(_angle) * circle_radius, 0.0, sin(_angle) * circle_radius)
		velocity = (np - global_position) / maxf(dt, 1e-4)
		global_position = np
	else:
		velocity = Vector3.ZERO


func center_position() -> Vector3:
	return global_position + Vector3.UP * 1.5


func is_dead() -> bool:
	return health.is_dead()
