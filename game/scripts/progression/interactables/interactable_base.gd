class_name InteractableBase
extends Node
## Basis van een interactable (BaseInteractable.c, DetectInteractables.c; doc 3 §5.4).
## De speler zoekt binnen 5 m (tot de rand van de colliders van target, interact_range.gd) het dichtstbijzijnde
## gedrag in groep "interactable" met can_interact(player) waar,
## toont prompt_text() en roept bij E interact(player) aan (CONTRACTS.md).
## settings = de JSON van de MonoBehaviour (data/_components); target = de prefab-node.

const INTERACTABLES_STATUS := preload("res://scripts/progression/interactables_status.gd")   # Debug Shrines-tellers

var target: Node3D = null
var settings: Dictionary = {}
var done := false


func setup(p_target: Node3D, p_settings: Dictionary) -> void:
	target = p_target
	settings = p_settings
	add_to_group("interactable")
	# no_items: kisten, Moai, Shady Guy en Microwave verdwijnen [B] BaseInteractable.Start
	if Run.challenge == "no_items" and settings.get("isItemSource", false):
		target.visible = false
		done = true
	init()
	INTERACTABLES_STATUS.on_spawn(self)     # BaseInteractable.Start: A_DebugSpawn als ShowInDebug() [B]


func init() -> void:
	pass


func can_interact(_player: Node) -> bool:
	return not done


func prompt_text() -> String:
	return ""


func interact(_player: Node) -> bool:
	return false


## Plek voor de prompt: positie + textOffset + (0, 3, 0) [B] (de UI zet de prompt hier).
func interact_position() -> Vector3:
	if target == null or not is_instance_valid(target):
		return Vector3.ZERO
	var off: Vector3 = UnityConv.vec(settings.get("textOffset", {}))
	return target.global_position + target.global_basis * off + Vector3.UP * 3.0


func key_prompt(text: String) -> String:
	return "[E] " + text


func popup(text: String, color := Color(1, 0.35, 0.35)) -> void:
	Events.popup_text.emit(text, interact_position(), color)


## Alleen het gedrag weg (het model blijft staan, zoals bij de shrines) [B].
func retire() -> void:
	done = true
	remove_from_group("interactable")
	_hide_icons()


func _hide_icons() -> void:
	if target == null:
		return
	for n in target.find_children("*Minimap*", "", true, false):
		(n as Node).queue_free()
	for n in target.find_children("*Icon*", "", true, false):
		if n is Node3D:
			(n as Node3D).visible = false


func inventory() -> Node:
	return Run.inventory
