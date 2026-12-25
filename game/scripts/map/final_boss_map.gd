extends Node3D
## De eindbaas-arena (FinalBossMap, scène level4) [B] C/_global/MapGenerationFinalBoss.c (GenerateMap),
## D/_hierarchy/level4/*, doc 7 §5.2 en doc 4 §6.
## Geen gegenereerde kaart: de vaste objecten van level4 komen als omgezette prefabs op hun plek in de scène
## (metadata/mb_root_transform, al in Godot-zin):
##   - B_FinalBoss: het terrein (mesh "Cylinder", schaal 100), met materiaal MapData.finalStageMaterial [B]
##   - 11 BossPylon (uit), BossSpawnPoint (0; 33; 0), SpawnTransform (startpunt van de speler), PortalFinal (uit),
##     Meteor + MeteorDestination (cinematic), CubesOrbit (zwevende blokken, RotateObject 2,5 °/s om Y)
## Kaartgrenzen (MapInfo): een kubus van 300 × 300 × 300 rond (0, 0, 0) [B].
## Zelfde afspraken als map.gd (CONTRACTS.md "Map → anderen"): build(), ground_height(), is_inside(), bounds(),
## spawn_point(), despawn_height(), map_info().
## ground_height komt uit een hoogteraster (1 m) dat uit de driehoeken van het terrein wordt gemaakt: snel voor de
## vijanden, zonder natuurkunde. Bij overhangen telt de hoogste laag [A].

const ObjectPlacer := preload("res://scripts/map/object_placer.gd")
const MAP_SCRIPT := preload("res://scripts/map/map.gd")      # Map.quiet_unused_areas
const PREFAB_DIR := "res://assets/mb/prefabs/level4/"
const TERRAIN_MESH := "res://assets/mb/meshes/Cylinder @9.obj"
const PYLON_NAMES := ["BossPylon", "BossPylon (1)", "BossPylon (2)", "BossPylon (3)", "BossPylon (4)",
	"BossPylon (5)", "BossPylon (6)", "BossPylon (7)", "BossPylon (8)", "BossPylon (9)", "BossPylon (10)"]
const MAP_SIZE := 300.0                     # GenerateMap: Vector3.one × 300 [B]
const CELL := 1.0                           # [A] raster van het hoogteveld
const CUBES_SPEED := 2.5                    # RotateObject level4#6112: speed 2,5, as (0, 1, 0), useMeTime [B]

var stage_data := {}
var map_data := {}
var spawn_position := Vector3.ZERO
var spawn_direction := Vector3(0, 0, 1)
var boss_spawn_point := Vector3(0, 33, 0)
var pylons: Array[Node3D] = []              # in de volgorde van FinalFightController.pylons [B]
var pylon_behaviours: Array = []
var portal_final: Node3D = null
var meteor: Node3D = null
var meteor_destination: Node3D = null
var sun_basis := Basis.IDENTITY
var stats := {}

var _bounds := AABB(Vector3.ONE * -MAP_SIZE * 0.5, Vector3.ONE * MAP_SIZE)
var _heights := PackedFloat32Array()
var _n := 0                                 # punten per zijde
var _origin := Vector2.ZERO                 # (x, z) van punt 0
var _cubes: Node3D = null


func build(p_stage_data: Dictionary) -> Dictionary:
	stage_data = p_stage_data
	map_data = Run.map_data()
	var t0 := Time.get_ticks_msec()
	var terrain := _place("B_FinalBoss")
	if terrain:
		var mat_path := Data.asset(str(map_data.get("finalStageMaterial", "")))
		var mi := terrain.get_node_or_null("mesh") as MeshInstance3D
		if mi and mat_path != "" and ResourceLoader.exists(mat_path):
			mi.set_surface_override_material(0, load(mat_path))
		var body := terrain.get_node_or_null("col_mesh")
		if body:
			body.add_to_group("ground")
		_build_heights(terrain.transform)
	for n in PYLON_NAMES:
		var p := _place(n)
		if p:
			p.visible = false
			pylons.append(p)
	var bsp := _place("BossSpawnPoint")
	if bsp:
		boss_spawn_point = bsp.global_position if bsp.is_inside_tree() else bsp.position
	var st := _place("SpawnTransform")
	if st:
		spawn_position = st.position
		spawn_direction = UnityConv.forward(st.basis).normalized()
	portal_final = _place("PortalFinal")
	if portal_final:
		portal_final.visible = false
	meteor = _place("Meteor")
	if meteor:
		meteor.visible = false
	meteor_destination = _place("MeteorDestination")
	_cubes = _place("CubesOrbit")
	var light := _instance("Directional Light")
	if light:
		sun_basis = (light.get_meta("mb_root_transform") as Transform3D).basis.orthonormalized()
		light.free()
	# gedrag (BossPylon, InteractablePortalFinal) via de registry
	for p in pylons:
		Behaviours.attach(p)
	for p in pylons:
		pylon_behaviours.append(p.get_node_or_null("mb_BossPylon"))
	if portal_final:
		Behaviours.attach(portal_final)
	# na alle Behaviours.attach: Area3D zonder signaal uit (monitoring), zoals map.gd; alleen kosten, zelfde gedrag
	var quiet: Vector2i = MAP_SCRIPT.quiet_unused_areas(self)
	stats["areas_quiet"] = quiet.x
	stats["areas_on"] = quiet.y
	stats["build_ms"] = Time.get_ticks_msec() - t0
	return {
		"spawn_position": spawn_position,
		"spawn_yaw": rad_to_deg(atan2(spawn_direction.x, spawn_direction.z)),
		"spawn_direction": spawn_direction,
		"bounds": _bounds,
		"boss_spawner": null,
	}


func _process(_d: float) -> void:
	if _cubes and not MyTime.paused:
		_cubes.rotate_y(deg_to_rad(CUBES_SPEED) * MyTime.delta)


## Een prefab uit level4 op zijn plek in de scène.
func _place(prefab: String) -> Node3D:
	var n := _instance(prefab)
	if n == null:
		return null
	n.transform = n.get_meta("mb_root_transform", n.transform)
	add_child(n)
	_hide_minimap(n)
	return n


## Pictogrammen voor de minimap (Unity-laag 14, "Minimap") ziet de spelerscamera niet [B]/[A]
func _hide_minimap(root: Node) -> void:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		stack.append_array(nd.get_children())
		if nd is Node3D and int(nd.get_meta("mb_layer", -1)) == 14:
			ObjectPlacer.set_minimap_layer(nd)


func _instance(prefab: String) -> Node3D:
	var path := PREFAB_DIR + prefab + ".tscn"
	if not ResourceLoader.exists(path):
		push_warning("FinalBossMap: prefab ontbreekt: " + path)
		return null
	return (load(path) as PackedScene).instantiate() as Node3D


# ================================================================ hoogteraster

## Elke driehoek van het terrein in het raster leggen: per rasterpunt de hoogste y [A].
func _build_heights(xf: Transform3D) -> void:
	_n = int(MAP_SIZE / CELL) + 1
	_origin = Vector2(-MAP_SIZE * 0.5, -MAP_SIZE * 0.5)
	_heights.resize(_n * _n)
	_heights.fill(NAN)
	var mesh := load(TERRAIN_MESH) as Mesh
	if mesh == null:
		push_warning("FinalBossMap: terrein-mesh ontbreekt")
		return
	var tris := 0
	for si in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(si)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		var w := PackedVector3Array()
		w.resize(verts.size())
		for i in verts.size():
			w[i] = xf * verts[i]
		var count := idx.size() if not idx.is_empty() else verts.size()
		var i := 0
		while i + 2 < count:
			var a: Vector3
			var b: Vector3
			var c: Vector3
			if idx.is_empty():
				a = w[i]; b = w[i + 1]; c = w[i + 2]
			else:
				a = w[idx[i]]; b = w[idx[i + 1]]; c = w[idx[i + 2]]
			_raster_tri(a, b, c)
			tris += 1
			i += 3
	stats["terrain_triangles"] = tris
	var valid := 0
	var lo := INF
	var hi := -INF
	for h in _heights:
		if not is_nan(h):
			valid += 1
			lo = minf(lo, h)
			hi = maxf(hi, h)
	stats["height_points"] = valid
	stats["min_h"] = lo
	stats["max_h"] = hi


func _raster_tri(a: Vector3, b: Vector3, c: Vector3) -> void:
	# alleen naar boven gerichte driehoeken (de bovenkant van het terrein) [A]
	var nrm := (b - a).cross(c - a)
	if absf(nrm.y) < 1e-6:
		return
	var x0 := int(ceilf((minf(a.x, minf(b.x, c.x)) - _origin.x) / CELL))
	var x1 := int(floorf((maxf(a.x, maxf(b.x, c.x)) - _origin.x) / CELL))
	var z0 := int(ceilf((minf(a.z, minf(b.z, c.z)) - _origin.y) / CELL))
	var z1 := int(floorf((maxf(a.z, maxf(b.z, c.z)) - _origin.y) / CELL))
	x0 = maxi(x0, 0); z0 = maxi(z0, 0)
	x1 = mini(x1, _n - 1); z1 = mini(z1, _n - 1)
	if x0 > x1 or z0 > z1:
		return
	var d := (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
	if absf(d) < 1e-9:
		return
	for gz in range(z0, z1 + 1):
		var pz := _origin.y + gz * CELL
		for gx in range(x0, x1 + 1):
			var px := _origin.x + gx * CELL
			var l1 := ((b.z - c.z) * (px - c.x) + (c.x - b.x) * (pz - c.z)) / d
			var l2 := ((c.z - a.z) * (px - c.x) + (a.x - c.x) * (pz - c.z)) / d
			var l3 := 1.0 - l1 - l2
			if l1 < -1e-4 or l2 < -1e-4 or l3 < -1e-4:
				continue
			var y := l1 * a.y + l2 * b.y + l3 * c.y
			var k := gz * _n + gx
			var old := _heights[k]
			if is_nan(old) or y > old:
				_heights[k] = y


func _h(gx: int, gz: int) -> float:
	if gx < 0 or gz < 0 or gx >= _n or gz >= _n:
		return NAN
	return _heights[gz * _n + gx]


# ================================================================ afspraken (CONTRACTS.md)

## Hoogte van het terrein op (x, z); NAN buiten het terrein. Bilineair tussen de vier rasterpunten.
## Staat ook in de Rust-kern (native/mb_core/src/ground.rs, Heights): verander beide (README "Rust-kern").
func ground_height(x: float, z: float) -> float:
	if _n == 0:
		return NAN
	var fx := (x - _origin.x) / CELL
	var fz := (z - _origin.y) / CELL
	var gx := int(floorf(fx))
	var gz := int(floorf(fz))
	var tx := fx - gx
	var tz := fz - gz
	var h00 := _h(gx, gz)
	var h10 := _h(gx + 1, gz)
	var h01 := _h(gx, gz + 1)
	var h11 := _h(gx + 1, gz + 1)
	if not (is_nan(h00) or is_nan(h10) or is_nan(h01) or is_nan(h11)):
		return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)
	# rand van het terrein: de hoogste geldige buur [A]
	var best := NAN
	for h in [h00, h10, h01, h11]:
		if not is_nan(h) and (is_nan(best) or h > best):
			best = h
	return best


func ground_normal(x: float, z: float) -> Vector3:
	var hx0 := ground_height(x - 1.0, z)
	var hx1 := ground_height(x + 1.0, z)
	var hz0 := ground_height(x, z - 1.0)
	var hz1 := ground_height(x, z + 1.0)
	if is_nan(hx0) or is_nan(hx1) or is_nan(hz0) or is_nan(hz1):
		return Vector3.UP
	return Vector3(hx0 - hx1, 2.0, hz0 - hz1).normalized()


func is_inside(p: Vector3) -> bool:
	return absf(p.x) <= MAP_SIZE * 0.5 and absf(p.z) <= MAP_SIZE * 0.5 and p.y >= despawn_height()


func bounds() -> AABB:
	return _bounds


## MapInfo.DespawnEnemyHeight: mapBoundsLower.y − 10 [B]
func despawn_height() -> float:
	return _bounds.position.y - 10.0


func spawn_point(center: Vector3, min_dist: float, max_dist: float, p_rng: RandomNumberGenerator) -> Vector3:
	var r: RandomNumberGenerator = p_rng if p_rng else RandomNumberGenerator.new()
	for _i in 40:
		var ang := r.randf() * TAU
		var dd := r.randf_range(min_dist, maxf(min_dist, max_dist))
		var x := center.x + cos(ang) * dd
		var z := center.z + sin(ang) * dd
		var h := ground_height(x, z)
		if not is_nan(h):
			return Vector3(x, h, z)
	var h0 := ground_height(center.x, center.z)
	return Vector3(center.x, h0 if not is_nan(h0) else center.y, center.z)


func map_info() -> Dictionary:
	return {
		"mapBoundsLower": _bounds.position,
		"mapBoundsUpper": _bounds.end,
		"mapCenter": Vector3.ZERO,
		"mapSize": _bounds.size,
		"mapSeed": 0,
	}
