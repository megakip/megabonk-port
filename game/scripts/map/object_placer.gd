extends RefCounted
## Plaatst prefabs op de map zoals SpawnPositions.GetObjectSpawnPosition + RandomObjectPlacer.RandomObjectSpawner
## + SpawnInteractables (C/Assets/Scripts/Game/Spawning/SpawnPositions.c, C/_global/RandomObjectPlacer.c,
## C/_global/SpawnInteractables.c).
##
## Origineel: een willekeurig punt in het speelveld (midden +- grootte/2), een bol (checkRadius) valt van
## ver boven naar beneden (SphereCast, laagmasker whatIsGroundAndObjects = Ground|Object = 4352). Het eerste
## dat hij raakt moet laag Ground zijn (niet getagd Ignore/NoSpawnArea) en de helling <= maxSlopeAngle,
## anders een nieuwe poging (50, of 100 bij de bananen-quest). Triggers tellen mee (queriesHitTriggers).
## [A] Hier zonder natuurkunde: de grond is analytisch (MapGrid) en alles wat al staat is een "obstakel"
## (de AABB van zijn botsvormen op laag 8/12, of een cirkel bij een bol). Raakt de vallende bol een obstakel
## vóór de grond, dan mislukt de poging. Een bol die naast een hogere rand valt, raakt eerst die rand
## (normaal schuin: asin(d/r)); drop_sphere rekent dat exact uit (vlak, rand en hoekpunt van elk bovenvlak), gelijk
## aan een bol-sweep op de botsmesh van de tegels (scripts/tools/test_object_ground.gd).

const MapGrid := preload("res://scripts/map/map_grid.gd")
const UM := preload("res://scripts/map/unity_math.gd")
const LookTowardsPlayer := preload("res://scripts/map/look_towards_player.gd")
const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")

const MASK_GROUND_AND_OBJECTS := 4352      # GameManager.whatIsGroundAndObjects (data/_components/GameManager)
const LAYER_MINIMAP := 14                  # UiCamera: alleen de minimap-camera ziet dit
const MINIMAP_BIT := 1 << 19               # Godot render-laag 20 (scripts/ui/minimap.gd)
const HASH := 20.0                         # celgrootte van het obstakel-raster

static var _footprints := {}   # prefab-pad -> Array van {aabb: AABB (wortel-lokaal), sphere: bool, r: float, c: Vector3}
static var _shapes := {}       # "mesh_path|c/t" -> Shape3D
# De ResourceCache houdt een PackedScene niet vast: zonder eigen verwijzing wordt de .tscn bij elke
# Behaviours.instance() opnieuw gelezen (~2 ms per boom). Daarom hier vasthouden.
static var _scenes := {}       # prefab-pad -> PackedScene

var grid: MapGrid
var rng: RandomNumberGenerator
var area_center := Vector3.ZERO     # Godot (alleen x/z gebruikt)
var area_size := Vector3(600, 1, 600)
# obstakels
var _ob_min := PackedVector3Array()
var _ob_max := PackedVector3Array()
var _ob_sphere := PackedFloat32Array()   # 0 = doos, > 0 = straal van een bol (horizontaal als cirkel)
var _ob_center := PackedVector3Array()
var _hash := {}
var stats := {}


func _init(g: MapGrid, r: RandomNumberGenerator) -> void:
	grid = g
	rng = r


# ---------------------------------------------------------------- prefabs maken

## Maakt een prefab (Behaviours.instance), zet de transform, hangt hem onder parent, koppelt gedrag
## (Behaviours.attach) en registreert zijn botsvormen als obstakel. Geeft de instantie of null.
func spawn(ref: String, xform: Transform3D, parent: Node, register := true) -> Node3D:
	var t0 := Time.get_ticks_usec()
	keep_scene(Data.asset(ref))
	var inst := Behaviours.instance(ref)
	if inst == null:
		push_warning("Map: prefab ontbreekt: %s" % ref)
		return null
	var t1 := Time.get_ticks_usec()
	prepare_instance(inst)
	inst.transform = xform
	var t2 := Time.get_ticks_usec()
	parent.add_child(inst)
	var t3 := Time.get_ticks_usec()
	Behaviours.attach(inst)
	_attach_map_behaviours(inst)
	PREFAB_AUDIO.attach_root(ref, inst)      # AudioSources van de prefab die bij Awake spelen (lussen volgen hem) [B]
	var t4 := Time.get_ticks_usec()
	if register:
		register_obstacles(Data.asset(ref), inst, xform)
	var t5 := Time.get_ticks_usec()
	stats["us_instance"] = int(stats.get("us_instance", 0)) + (t1 - t0)
	stats["us_prepare"] = int(stats.get("us_prepare", 0)) + (t2 - t1)
	stats["us_add"] = int(stats.get("us_add", 0)) + (t3 - t2)
	stats["us_attach"] = int(stats.get("us_attach", 0)) + (t4 - t3)
	stats["us_register"] = int(stats.get("us_register", 0)) + (t5 - t4)
	return inst


## Vooraf gemaakte botsvormen (mb_mesh_collider maakt anders per instantie een nieuwe vorm uit de mesh)
## en minimap-iconen (Unity-laag 14) verbergen: die ziet alleen de minimap-camera.
## Gedrag dat (nog) niet in Behaviours.REGISTRY staat maar nodig is om de map goed te laten zien.
static func _attach_map_behaviours(root: Node) -> void:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		if not node.has_meta("mb") or not (node is Node3D):
			continue
		var mb: Dictionary = node.get_meta("mb")
		if mb.has("LookTowardsPlayer") and not Behaviours.REGISTRY.has("LookTowardsPlayer"):
			var b := Node.new()
			b.set_script(LookTowardsPlayer)
			b.name = "map_LookTowardsPlayer"
			node.add_child(b)
			b.setup(node, Behaviours.settings_for(mb["LookTowardsPlayer"]))


static func keep_scene(path: String) -> void:
	if path != "" and not _scenes.has(path) and ResourceLoader.exists(path):
		_scenes[path] = load(path)


## Laat de vastgehouden prefabs los (bv. bij het verlaten van de run).
static func release_cache() -> void:
	_scenes.clear()
	_shapes.clear()


static func prepare_instance(root: Node) -> void:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		if node is CollisionShape3D:
			var cs := node as CollisionShape3D
			var mp: Variant = cs.get("mesh_path")
			if cs.shape == null and typeof(mp) == TYPE_STRING and mp != "":
				cs.shape = cached_shape(mp, bool(cs.get("convex")))
		elif node is Node3D and int(node.get_meta("mb_layer", -1)) == LAYER_MINIMAP:
			# alleen de minimap-camera (scripts/ui/minimap.gd, render-laag 20) ziet minimap-pictogrammen
			set_minimap_layer(node)


## Alles onder een minimap-pictogram op render-laag 20 (MINIMAP_BIT), zodat alleen de minimap-camera het tekent.
static func set_minimap_layer(root: Node) -> void:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		stack.append_array(nd.get_children())
		if nd is VisualInstance3D:
			(nd as VisualInstance3D).layers = MINIMAP_BIT


static func cached_shape(mesh_path: String, convex: bool) -> Shape3D:
	var key := mesh_path + ("|c" if convex else "|t")
	if _shapes.has(key):
		return _shapes[key]
	var m := load(mesh_path) as Mesh
	var s: Shape3D = null
	if m:
		s = m.create_convex_shape() if convex else m.create_trimesh_shape()
	_shapes[key] = s
	return s


# ---------------------------------------------------------------- obstakels

## Botsvormen van een prefab (wortel-lokaal) die de vallende bol kan raken: lagen Ground/Object, ook triggers;
## uitgeschakelde (onzichtbare = inactief in Unity) delen tellen niet.
static func footprint(prefab_path: String) -> Array:
	if _footprints.has(prefab_path):
		return _footprints[prefab_path]
	var out: Array = []
	keep_scene(prefab_path)
	var ps := _scenes.get(prefab_path) as PackedScene
	if ps:
		var root := ps.instantiate()
		_collect(root, Transform3D.IDENTITY, out, true)
		root.free()
	_footprints[prefab_path] = out
	return out


static func _collect(node: Node, rel: Transform3D, out: Array, is_root: bool) -> void:
	var here := rel
	if not is_root and node is Node3D:
		if not (node as Node3D).visible:
			return
		here = rel * (node as Node3D).transform
	if node is CollisionObject3D:
		var co := node as CollisionObject3D
		if (co.collision_layer & MASK_GROUND_AND_OBJECTS) != 0:
			for ch in co.get_children():
				if ch is CollisionShape3D and not (ch as CollisionShape3D).disabled:
					var cs := ch as CollisionShape3D
					var st := here * cs.transform
					var shape := cs.shape
					var mp: Variant = cs.get("mesh_path")
					var aabb := AABB()
					var have := false
					if shape is SphereShape3D:
						var r := (shape as SphereShape3D).radius * st.basis.get_scale().x
						out.append({"sphere": true, "r": r, "c": st.origin, "aabb": AABB(st.origin - Vector3.ONE * r, Vector3.ONE * 2.0 * r)})
						continue
					if shape:
						aabb = shape.get_debug_mesh().get_aabb()
						have = true
					elif typeof(mp) == TYPE_STRING and mp != "":
						var m := load(mp) as Mesh
						if m:
							aabb = m.get_aabb()
							have = true
					if have:
						out.append({"sphere": false, "aabb": st * aabb})
	for ch in node.get_children():
		if not (ch is CollisionShape3D):
			_collect(ch, here, out, false)


func register_obstacles(prefab_path: String, _inst: Node3D, xform: Transform3D) -> void:
	for f in footprint(prefab_path):
		if f["sphere"]:
			var c: Vector3 = xform * (f["c"] as Vector3)
			var r: float = float(f["r"]) * xform.basis.get_scale().x
			add_obstacle(c - Vector3.ONE * r, c + Vector3.ONE * r, r, c)
		else:
			var a: AABB = xform * (f["aabb"] as AABB)
			add_obstacle(a.position, a.end, 0.0, a.get_center())


func add_obstacle(mn: Vector3, mx: Vector3, sphere_r: float, center: Vector3) -> void:
	var id := _ob_min.size()
	_ob_min.append(mn)
	_ob_max.append(mx)
	_ob_sphere.append(sphere_r)
	_ob_center.append(center)
	for hx in range(floori(mn.x / HASH), floori(mx.x / HASH) + 1):
		for hz in range(floori(mn.z / HASH), floori(mx.z / HASH) + 1):
			var key := Vector2i(hx, hz)
			if not _hash.has(key):
				_hash[key] = PackedInt32Array()
			var arr: PackedInt32Array = _hash[key]
			arr.append(id)
			_hash[key] = arr


## Raakt een vallende bol (x, z, straal r) die tot hoogte bottom_y zakt een obstakel?
func _hits_obstacle(x: float, z: float, r: float, bottom_y: float) -> bool:
	var seen := {}
	for hx in range(floori((x - r) / HASH), floori((x + r) / HASH) + 1):
		for hz in range(floori((z - r) / HASH), floori((z + r) / HASH) + 1):
			var key := Vector2i(hx, hz)
			if not _hash.has(key):
				continue
			for id in (_hash[key] as PackedInt32Array):
				if seen.has(id):
					continue
				seen[id] = true
				var mx: Vector3 = _ob_max[id]
				if mx.y < bottom_y:
					continue
				var sr: float = _ob_sphere[id]
				if sr > 0.0:
					var c: Vector3 = _ob_center[id]
					# bol tegen bol: de vallende bol raakt hem als de afstand in x/z kleiner is dan (sr + r)
					# en de bol boven het eindpunt uitkomt (sqrt((sr+r)^2 - d^2) boven het midden)
					var d2 := (c.x - x) * (c.x - x) + (c.z - z) * (c.z - z)
					var rr := sr + r
					if d2 < rr * rr and c.y + sqrt(rr * rr - d2) > bottom_y + r:
						return true
					continue
				var mn: Vector3 = _ob_min[id]
				var dx := maxf(maxf(mn.x - x, 0.0), x - mx.x)
				var dz := maxf(maxf(mn.z - z, 0.0), z - mx.z)
				if dx * dx + dz * dz < r * r:
					return true
	return false


# ---------------------------------------------------------------- vallende bol op de grond

## Waar raakt een bol met straal r die op (x, z) naar beneden valt de grond?
## Terug: {} (mis) of {"point": Vector3, "normal": Vector3 (Godot), "angle": graden, "center_y": float}.
## Zoals Physics.SphereCast op de botsmesh van de tegels (bovenvlakken en loodrechte muren) [B]: de hoogste van
## (1) het vlak van een tegel, als het raakpunt binnen die tegel ligt; (2) een rand van een bovenvlak (ook de bovenkant
## van een muur: die valt samen met een rand van het hogere vlak); (3) een hoekpunt. point = waar de bol de grond raakt
## (RaycastHit.point), normal = van het raakpunt naar het middelpunt (RaycastHit.normal).
## Eerder: het eigen vlak (ook buiten de tegel doorgetrokken) en 16 meetpunten op de schijf. Vlak vóór de top van een
## helling lag het raakpunt dan in de lucht boven de hogere vlakke tegel (Charge Shrine, r 10: tot 1,8 m zwevend), en
## een hogere rand tussen twee meetpunten werd gemist (tot 36 m te laag) [M] test_object_ground.gd.
func drop_sphere(x: float, z: float, r: float) -> Dictionary:
	var cell := grid.cell_of(x, z)
	if not grid.in_grid(cell):
		return {}
	# [A] reikt de bol buiten het raster: rand van de kaart; de bol zou de MapEdges-muur raken -> mis
	for e: Vector2 in [Vector2(r, 0.0), Vector2(-r, 0.0), Vector2(0.0, r), Vector2(0.0, -r)]:
		if not grid.in_grid(grid.cell_of(x + e.x, z + e.y)):
			return {}
	var ca := grid.cell_of(x - r, z - r)
	var cb := grid.cell_of(x + r, z + r)
	var best := {"cy": -INF}
	if ca == cb:
		# snel: de schijf ligt binnen één tegel; raakt de bol het vlak binnen de tegel, dan is dat het eerste contact
		_face_plane(cell.x, cell.y, x, z, r, best)
		if best["cy"] > -INF:
			return _hit(x, z, best)
	for i in range(mini(ca.x, cb.x), maxi(ca.x, cb.x) + 1):
		for j in range(mini(ca.y, cb.y), maxi(ca.y, cb.y) + 1):
			_face_plane(i, j, x, z, r, best)
			var cs := _face_corners(i, j)
			for c in 4:
				_contact_vertex(cs[c], x, z, r, best)
				_contact_edge(cs[c], cs[(c + 1) % 4], x, z, r, best)
	if best["cy"] == -INF:
		return {}
	return _hit(x, z, best)


func _hit(x: float, z: float, best: Dictionary) -> Dictionary:
	var cy: float = best["cy"]
	var pt: Vector3 = best["pt"]
	var n := (Vector3(x, cy, z) - pt).normalized()
	var angle := rad_to_deg(acos(clampf(n.y, -1.0, 1.0)))
	return {"point": pt, "normal": n, "angle": angle, "center_y": cy}


## Vlak van tegel (i, j): middelpunt op h(x, z) + r / n.y, raakpunt = middelpunt - n * r, alleen geldig binnen de tegel.
func _face_plane(i: int, j: int, x: float, z: float, r: float, best: Dictionary) -> void:
	var n := grid.normal_g(grid.idx(i, j))
	var cy := grid.height_in_cell(i, j, x, z) + r / n.y
	if cy <= best["cy"]:
		return
	var pt := Vector3(x, cy, z) - n * r
	var half := grid.w * 0.5 + 0.0001
	var cx := -(grid.c0 + i * grid.w)
	var cz := grid.c0 + j * grid.w
	if absf(pt.x - cx) <= half and absf(pt.z - cz) <= half:
		best["cy"] = cy
		best["pt"] = pt


## De vier hoekpunten van het bovenvlak van tegel (i, j), rondom (Godot).
func _face_corners(i: int, j: int) -> Array[Vector3]:
	var half := grid.w * 0.5
	var cx := -(grid.c0 + i * grid.w)
	var cz := grid.c0 + j * grid.w
	var out: Array[Vector3] = []
	for d: Vector2 in [Vector2(-half, -half), Vector2(half, -half), Vector2(half, half), Vector2(-half, half)]:
		out.append(Vector3(cx + d.x, grid.height_in_cell(i, j, cx + d.x, cz + d.y), cz + d.y))
	return out


func _contact_vertex(v: Vector3, x: float, z: float, r: float, best: Dictionary) -> void:
	var dh2 := (x - v.x) * (x - v.x) + (z - v.z) * (z - v.z)
	if dh2 > r * r:
		return
	var cy := v.y + sqrt(r * r - dh2)
	if cy > best["cy"]:
		best["cy"] = cy
		best["pt"] = v


## Rand p0-p1: de hoogste middelpunt-hoogte cy op lijn (x, z) met afstand r tot de lijn, raakpunt binnen het stuk.
## a = cy - p0.y: a^2 (dx^2 + dz^2) - 2 a s dy + (qh - r^2) L^2 - s^2 = 0 (s = q.d horizontaal, L = lengte).
func _contact_edge(p0: Vector3, p1: Vector3, x: float, z: float, r: float, best: Dictionary) -> void:
	var d := p1 - p0
	var ah := d.x * d.x + d.z * d.z
	if ah < 1e-9:
		return
	var qx := x - p0.x
	var qz := z - p0.z
	var s := qx * d.x + qz * d.z
	var l2 := ah + d.y * d.y
	var c := (qx * qx + qz * qz - r * r) * l2 - s * s
	var disc := s * s * d.y * d.y - ah * c
	if disc < 0.0:
		return
	var a := (s * d.y + sqrt(disc)) / ah
	var t := (s + a * d.y) / l2
	if t < 0.0 or t > 1.0:
		return
	var cy := p0.y + a
	if cy > best["cy"]:
		best["cy"] = cy
		best["pt"] = p0 + d * t


## SpawnPositions.GetObjectSpawnPosition over het hele speelveld. Terug {} bij mislukken (INVALID_POS).
func find_spawn(check_radius: float, max_slope: float, attempts: int, only_ground := true) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var res := _find_spawn(check_radius, max_slope, attempts, only_ground)
	stats["us_find"] = int(stats.get("us_find", 0)) + (Time.get_ticks_usec() - t0)
	return res


func _find_spawn(check_radius: float, max_slope: float, attempts: int, only_ground: bool) -> Dictionary:
	for _a in attempts:
		var x := area_center.x + rng.randf_range(-1.0, 1.0) * area_size.x * 0.5
		var z := area_center.z + rng.randf_range(-1.0, 1.0) * area_size.z * 0.5
		var hit := drop_sphere(x, z, check_radius)
		if hit.is_empty():
			continue
		if only_ground and _hits_obstacle(x, z, check_radius, float(hit["center_y"]) - check_radius):
			continue
		if float(hit["angle"]) > max_slope:
			continue
		return hit
	return {}


# ---------------------------------------------------------------- RandomObjectSpawner

## RandomObjectPlacer.RandomObjectSpawner(randomObject, amountMultiplier) voor één RandomMapObject-JSON.
## extra = extra stuks (Pumpkin). Geeft het aantal geplaatste objecten.
func random_object_spawner(obj: Dictionary, multiplier: float, extra: int, parent: Node) -> int:
	var prefabs: Array = obj.get("prefabs", [])
	if prefabs.is_empty():
		return 0
	var count := UM.round_to_int(float(get_amount(obj)) * multiplier) + extra
	var placed := 0
	var scale_min := float(obj.get("scaleMin", 0.75))
	var scale_max := float(obj.get("scaleMax", 1.25))
	var check := float(obj.get("checkRadius", 0.5))
	var max_slope := float(obj.get("maxSlopeAngle", 90.0))
	var up_offset := float(obj.get("upOffset", 0.0))
	var rv := UnityConv.scale(obj.get("randomRotationVector", {"x": 0, "y": 1, "z": 0}))
	var align := bool(obj.get("alignWithNormal", false))
	for _i in count:
		var s := rng.randf_range(scale_min, scale_max)
		var hit := find_spawn(check * s, max_slope, 50, true)
		var ref: String = prefabs[rng.randi_range(0, prefabs.size() - 1)]
		if hit.is_empty():
			# [A] het origineel zet het object dan op INVALID_POS (69.69, 69.69, 69.69); hier overgeslagen
			stats["invalid_pos"] = int(stats.get("invalid_pos", 0)) + 1
			continue
		var root_t := root_xform(Data.asset(ref))
		var pos: Vector3 = (hit["point"] as Vector3) + Vector3.UP * up_offset * s
		var rot_u: Quaternion
		if not align:
			# rotation = Euler(eulerAngles + Range(0,360) * randomRotationVector)
			var e := UM.u_euler_angles(UM.g2u_quat(UM.rot_of(root_t)))
			var rx := rng.randf_range(0.0, 360.0)
			var ry := rng.randf_range(0.0, 360.0)
			var rz := rng.randf_range(0.0, 360.0)
			rot_u = UM.u_euler(e + Vector3(rx * rv.x, ry * rv.y, rz * rv.z))
		else:
			# rotation = LookRotation(normal); Rotate(rx*v.x, Range(-180 v.y, 180 v.y), rz*v.z, Self)
			var n_u := UM.g2u_vec(hit["normal"])
			var look := UM.u_look_rotation(n_u)
			var rx2 := rng.randf_range(0.0, 360.0) * rv.x
			var ry2 := rng.randf_range(-180.0 * rv.y, 180.0 * rv.y)
			var rz2 := rng.randf_range(0.0, 360.0) * rv.z
			rot_u = look * UM.u_euler(Vector3(rx2, ry2, rz2))
		var scl := UM.scale_of(root_t) * s
		var inst := spawn(ref, UM.make_xform(UM.u2g_quat(rot_u), scl, pos), parent)
		if inst:
			placed += 1
	return placed


## RandomMapObject.GetAmount: maxAmount 0 -> amount, anders MyRandom.Next(amount, maxAmount + 1).
func get_amount(obj: Dictionary) -> int:
	var amount := int(obj.get("amount", 10))
	var max_amount := int(obj.get("maxAmount", 0))
	if max_amount == 0:
		return amount
	return rng.randi_range(amount, max_amount)


## De wortel-transform van een prefab (metadata/mb_root_transform uit de scène, zonder te instantiëren).
static var _roots := {}
static func root_xform(path: String) -> Transform3D:
	if _roots.has(path):
		return _roots[path]
	var t := Transform3D.IDENTITY
	keep_scene(path)
	var ps := _scenes.get(path) as PackedScene
	if ps:
		var st := ps.get_state()
		if st.get_node_count() > 0:
			for p in st.get_node_property_count(0):
				if st.get_node_property_name(0, p) == "metadata/mb_root_transform":
					t = st.get_node_property_value(0, p)
	_roots[path] = t
	return t


## De wortel-draaiing en -schaal van een prefab-ref (Godot-zin).
static func prefab_rotation(ref: String) -> Quaternion:
	return UM.rot_of(root_xform(Data.asset(ref)))


static func prefab_scale(ref: String) -> Vector3:
	return UM.scale_of(root_xform(Data.asset(ref)))
