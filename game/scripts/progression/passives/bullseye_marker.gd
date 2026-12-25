extends Node3D
## BullseyeMarker (C/Assets/Scripts/Inventory__Items__Pickups/AbilitiesPassive/Extra/BullseyeMarker.c) [B]: het merkteken
## (prefab Bullseye, schaal 2: een vlak met m_bullseye) staat elke frame op het midden van de gemarkeerde vijand, kijkt
## naar de camera (LookRotation(-(camera - plek))) en draait om zijn as met 90 graden per s (Time.time x 90). Na de
## duur (doneAtTime) of als de vijand weg is: terug in de pool. De passive zelf staat in passives.gd (class Bullseye).

const PREFAB := "GameObject:Bullseye@sharedassets2.assets#928"   # PoolManager.bullseye [B]

var enemy_id := -1
var done_at := 0.0
var _model: Node3D = null


func setup(id: int, duration: float) -> void:
	enemy_id = id
	done_at = MyTime.time + duration
	_model = Behaviours.instance(PREFAB)
	if _model:
		for c in _model.find_children("*", "CollisionObject3D", true, false):
			c.queue_free()
		for m in _model.find_children("*", "MeshInstance3D", true, false):
			(m as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_model.scale = Vector3.ONE * 2.0
		add_child(_model)
	_follow()


func _process(_d: float) -> void:
	if MyTime.time > done_at or not Combat.alive(enemy_id):
		queue_free()
		return
	_follow()


func _follow() -> void:
	if not Combat.alive(enemy_id):
		return
	global_position = Combat.enemy_center(enemy_id)
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam:
		var to_cam := cam.global_position - global_position
		if to_cam.length_squared() > 1e-6:
			look_at(cam.global_position, Vector3.UP)
	rotate_object_local(Vector3.BACK, deg_to_rad(Time.get_ticks_msec() * 0.001 * 90.0))
