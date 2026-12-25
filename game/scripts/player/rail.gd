extends Node
## Rail (Megabonk): een grind-rail (doc 6 §3.7; code Rail.c, DetectRails.c, PlayerMovement StartRail/RailMovement/StopRail).
## Behaviours.attach() hangt dit aan de "Collider"-node van een railprefab (Rail1..Rail6):
##   target   = de Collider-node (laag 13 Trigger, tag Rail) met de trigger-mesh
##   settings = {"splineContainer": "SplineContainer:Spline@...#id", "renderCollider": "MeshCollider:@..."}
## De speler vindt de rail zelf (DetectRails: bol op laag 13) via de meta "mb_rail" op de botsvormen.

const MbSpline := preload("res://scripts/player/mb_spline.gd")
const COOLDOWN := 0.5           # Rail.Cooldown: restoreCollisionAtTime = time + 0,5 [B]

var target: Node3D = null
var spline: MbSpline = null
var container: Node3D = null    # de Spline-node (SplineContainer)
var render_bodies: Array = []   # renderCollider: de botsmesh op laag Object waar de speler op kan staan
var restore_collision_at_time := 0.0
var is_ignoring_collision := false
var _player: PhysicsBody3D = null


func setup(p_target: Node3D, settings: Dictionary) -> void:
	target = p_target
	add_to_group("mb_rail")
	for b in _collision_objects(target):
		b.set_meta("mb_rail", self)
	var ref: String = str(settings.get("splineContainer", ""))
	var src := Data.ref_source(ref) if ref != "" else ""
	container = _find_container(src)
	spline = MbSpline.new()
	var data := Behaviours.settings_for(src) if src != "" else {}
	if data.is_empty():
		data = Data.component("SplineContainer", Data.ref_name(ref)) if ref != "" else {}
	if not spline.load_from(data):
		push_warning("Rail: geen spline-data voor %s" % ref)
		spline = null
	# renderCollider [A]: de botsvorm(en) op laag Object (12) in dezelfde prefab, buiten de trigger.
	var root := target.get_parent()
	if root:
		for b in _collision_objects(root):
			if b is CollisionObject3D and not target.is_ancestor_of(b) and ((b as CollisionObject3D).collision_layer & (1 << 12)):
				render_bodies.append(b)


func is_valid() -> bool:
	return spline != null and is_instance_valid(target) and target.is_inside_tree()


## Zorgt dat de wereldtabel klopt met de huidige plek van de Spline-node.
func _sync() -> void:
	if spline == null:
		return
	var xf := container.global_transform if container and container.is_inside_tree() else Transform3D.IDENTITY
	if not xf.is_equal_approx(spline.transform()):
		spline.set_transform(xf)


func length() -> float:
	_sync()
	return spline.length if spline else 0.0


func position_at(t: float) -> Vector3:
	_sync()
	return spline.evaluate_position(t)


func tangent_at(t: float) -> Vector3:
	_sync()
	return spline.evaluate_tangent(t)


func up_at(t: float) -> Vector3:
	_sync()
	return spline.evaluate_up(t)


func closest_t(p: Vector3) -> float:
	_sync()
	return spline.closest_t(p)


## Rail.IsOnCooldown: MyTime.time < restoreCollisionAtTime. [B]
func is_on_cooldown() -> bool:
	return MyTime.time < restore_collision_at_time


## Rail.Cooldown: de speler negeert de render-collider 0,5 s (Physics.IgnoreCollision). [B]
func cooldown(player: PhysicsBody3D) -> void:
	is_ignoring_collision = true
	_player = player
	for b in render_bodies:
		if is_instance_valid(b) and is_instance_valid(player):
			player.add_collision_exception_with(b)
	restore_collision_at_time = MyTime.time + COOLDOWN


## Rail.FixedUpdate: botsing herstellen na de afkoeltijd. [B]
func _physics_process(_d: float) -> void:
	if not is_ignoring_collision:
		return
	if MyTime.time > restore_collision_at_time:
		for b in render_bodies:
			if is_instance_valid(b) and is_instance_valid(_player):
				_player.remove_collision_exception_with(b)
		is_ignoring_collision = false


func _find_container(src: String) -> Node3D:
	var root: Node = target.get_parent() if target.get_parent() else target
	# zoek eerst in de prefab, dan een niveau breder (de spline is een broer van de Collider-node)
	var scopes: Array[Node] = [root]
	if root.get_parent():
		scopes.append(root.get_parent())
	for scope in scopes:
		var stack: Array[Node] = [scope]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			stack.append_array(n.get_children())
			if n is Node3D and n.has_meta("mb"):
				var mb: Dictionary = n.get_meta("mb")
				if mb.has("SplineContainer") and (src == "" or str(mb["SplineContainer"]) == src):
					return n
	return null


static func _collision_objects(root: Node) -> Array:
	var out: Array = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is CollisionObject3D:
			out.append(n)
	return out
