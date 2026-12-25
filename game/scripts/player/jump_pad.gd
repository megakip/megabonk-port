extends Node
## JumpPad (Megabonk): springplank (doc 6 §3.8; code JumpPad.c, PlayerMovement.JumpPad).
## Behaviours.attach() hangt dit aan de JumpPad-node; de trigger is een Area3D eronder ("Trigger/trigger_mesh").
## settings: {"force": 35.5, "direction": null of "Transform:Naam@...", "spring": "Transform:Spring@..."}
## Bij binnenkomen (OnTriggerEnter) roept hij player.jump_pad(self) aan: v = (vx, max(vy, 0), vz) + force · richting.

const ANIM_SPEED := 5.0          # JumpPad ctor animationSpeed [B]
const ANIM_SCALE := 5.0          # JumpPad ctor animationScale [B]

var target: Node3D = null
var force := 35.0                # JumpPad ctor force 35 [B]; de data overschrijft (28, 32, 35, 35,5, 65)
var direction: Node3D = null     # null = recht omhoog [B] GetForce
var spring: Node3D = null
var _spring_scale := Vector3.ONE
var _anim_time := -1.0
var _audio: AudioStreamPlayer = null


func setup(p_target: Node3D, settings: Dictionary) -> void:
	target = p_target
	force = float(settings.get("force", 35.0))
	direction = _find_by_ref(settings.get("direction"))
	spring = _find_by_ref(settings.get("spring"))
	if spring:
		_spring_scale = spring.scale
	var stack: Array[Node] = [target]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is Area3D:
			(n as Area3D).body_entered.connect(_on_body_entered)


## JumpPad.GetForce: omhoog × force, of direction.forward × force. [B]
func get_force() -> Vector3:
	if direction and is_instance_valid(direction):
		return UnityConv.forward(direction.global_basis).normalized() * force
	return Vector3.UP * force


func _on_body_entered(body: Node) -> void:
	if body == null or not body.has_method("jump_pad"):
		return
	body.jump_pad(self)
	_anim_time = 0.0


## JumpPad.Update: de veer kort laten opveren (animationTime 0..1 met snelheid 5). [A] vorm van de curve
func _process(delta: float) -> void:
	if _anim_time < 0.0 or _anim_time >= 1.0 or spring == null:
		return
	_anim_time = minf(_anim_time + delta * ANIM_SPEED, 1.0)
	if _anim_time >= 1.0:
		spring.scale = _spring_scale
		return
	var f := _anim_time * 2.0
	if _anim_time > 0.5:
		f = 2.0 - f
	var e := 4.0 * f * f * f if f < 0.5 else 1.0 - pow(-2.0 * f + 2.0, 3.0) / 2.0   # InOutCubic
	spring.scale = Vector3(_spring_scale.x, _spring_scale.y * lerpf(1.0, ANIM_SCALE, e), _spring_scale.z)


func _find_by_ref(r: Variant) -> Node3D:
	if typeof(r) != TYPE_STRING or str(r) == "":
		return null
	var wanted := Data.ref_name(str(r))
	var stack: Array[Node] = [target]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is Node3D and (n.name == wanted or str(n.name).replace("_", ".") == wanted):
			return n
	return null
