extends Node3D
## Platte plaatsvervanger-kaart voor de vijand-test (CONTRACTS.md "Map → anderen"): ground_height(x, z) analytisch,
## bounds(), is_inside(). Met een verhoogd plateau (3 m) om het klimmen te zien.

const HALF := 150.0
const PLATEAU := Rect2(30.0, -15.0, 25.0, 30.0)   # x, z, breedte, diepte
const PLATEAU_H := 3.0

var _bounds := AABB(Vector3(-HALF, -5.0, -HALF), Vector3(HALF * 2.0, 60.0, HALF * 2.0))


func _ready() -> void:
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(HALF * 2.0, HALF * 2.0)
	pm.subdivide_width = 1
	pm.subdivide_depth = 1
	ground.mesh = pm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.36, 0.55, 0.27)
	ground.material_override = mat
	add_child(ground)
	var grid_mat := StandardMaterial3D.new()
	grid_mat.albedo_color = Color(0.3, 0.47, 0.22)
	for k in range(-7, 8):
		for axis in 2:
			var line := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(HALF * 2.0, 0.02, 0.15) if axis == 0 else Vector3(0.15, 0.02, HALF * 2.0)
			line.mesh = bm
			line.material_override = grid_mat
			line.position = Vector3(0, 0.01, k * 20.0) if axis == 0 else Vector3(k * 20.0, 0.01, 0)
			add_child(line)
	var plat := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(PLATEAU.size.x, PLATEAU_H, PLATEAU.size.y)
	plat.mesh = box
	var pmat := StandardMaterial3D.new()
	pmat.albedo_color = Color(0.5, 0.45, 0.35)
	plat.material_override = pmat
	plat.position = Vector3(PLATEAU.position.x + PLATEAU.size.x * 0.5, PLATEAU_H * 0.5, PLATEAU.position.y + PLATEAU.size.y * 0.5)
	add_child(plat)


## Staat ook in de Rust-kern (native/mb_core/src/ground.rs, Rects): verander beide (README "Rust-kern").
func ground_height(x: float, z: float) -> float:
	if absf(x) > HALF or absf(z) > HALF:
		return NAN
	if PLATEAU.has_point(Vector2(x, z)):
		return PLATEAU_H
	return 0.0


func is_inside(p: Vector3) -> bool:
	return absf(p.x) <= HALF and absf(p.z) <= HALF and p.y >= -15.0


func bounds() -> AABB:
	return _bounds


func spawn_point(center: Vector3, min_dist: float, max_dist: float, rng: RandomNumberGenerator) -> Vector3:
	for _i in 50:
		var a := rng.randf() * TAU
		var d := rng.randf_range(min_dist, max_dist)
		var x := center.x + cos(a) * d
		var z := center.z + sin(a) * d
		var g := ground_height(x, z)
		if not is_nan(g):
			return Vector3(x, g, z)
	return center
