@tool
extends CollisionShape3D
## Botsvorm uit een mesh (MeshCollider in Unity). Gemaakt door scripts/mb_godot_export.py.

@export var mesh_path := ""
@export var convex := false


func _ready() -> void:
	if shape or mesh_path == "":
		return
	var m := load(mesh_path) as Mesh
	if m:
		shape = m.create_convex_shape() if convex else m.create_trimesh_shape()
