extends Node
## Ladder (Megabonk): ladder (doc 6 §3.8; code Ladder.c OnTriggerStay → PlayerMovement.RefreshLadder).
## Behaviours.attach() hangt dit aan de Ladder-node; de trigger is een Area3D eronder (laag 9 DetectPlayer).
## Zolang de speler in de trigger staat, roept dit elke natuurkundestap player.refresh_ladder(target) aan
## (OnTriggerStay). De voorkant van de ladder (target vooruit, Unity +Z) wijst van het klimvlak af.

var target: Node3D = null
var _inside: Array = []


func setup(p_target: Node3D, _settings: Dictionary) -> void:
	target = p_target
	process_physics_priority = 10        # na de speler: zoals een trigger-callback na de natuurkundestap [A]
	var stack: Array[Node] = [target]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is Area3D:
			(n as Area3D).body_entered.connect(_on_body_entered)
			(n as Area3D).body_exited.connect(_on_body_exited)


func _on_body_entered(body: Node) -> void:
	if body.has_method("refresh_ladder") and not body in _inside:
		_inside.append(body)


func _on_body_exited(body: Node) -> void:
	_inside.erase(body)


func _physics_process(_d: float) -> void:
	for b in _inside:
		if is_instance_valid(b):
			b.refresh_ladder(target)
