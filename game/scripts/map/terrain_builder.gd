extends RefCounted
## Bouwt de geometrie van een tegelmap uit het raster: bovenvlakken (TileGround / TileSlope) en muren (FillTile).
## Het origineel zet per cel een tegel-prefab en per gat een stapel muurstukken (ProceduralTileGeneration.FillHoles /
## FillHole / FillWallSlopeToFlat / FillWallSlopToSlop) en voegt alles samen tot één botsmesh
## (MeshColliderCombiner.CombineMeshes) en statische batches. Hier: één ArrayMesh met een oppervlak per materiaal
## en één ConcavePolygonShape3D.
##
## Muren: [A] dezelfde vorm als de muurstukken van FillHole, maar meetkundig uitgerekend: tussen twee buurcellen
## wordt het gat tussen de twee randprofielen (vlak of schuin) gevuld, in banden van `sc` hoog (een muurstuk:
## TileWall 2x1 maal scale). De band die het hoogste oppervlak raakt krijgt m_fillTop (EFillType Top/Both),
## de rest m_fillMiddle (StageData.GetSideMaterial). UV per band zoals de muurstuk-meshes: u langs de rand
## (0..1 per 40 m), v van 0,5 (onder) tot 1 (boven) in Unity-zin.
## Randen van de kaart: mapEdgeFillType None (Forest) -> geen muren aan de buitenkant (alleen MapEdges).

const MapGrid := preload("res://scripts/map/map_grid.gd")
const EPS := 0.0001

var grid: MapGrid
var surfaces := {}          # sleutel (int: 0..n-1 = bovenmateriaal, -1 = fillTop, -2 = fillMiddle) -> {v, n, uv} (Array)
var faces := PackedVector3Array()
var top_material_of := PackedInt32Array()   # per cel het gekozen bovenmateriaal


func _init(g: MapGrid) -> void:
	grid = g


func _surf(key: int) -> Dictionary:
	if not surfaces.has(key):
		# gewone Arrays (referentie); Packed-arrays in een Dictionary worden bij append gekopieerd
		surfaces[key] = {"v": [], "n": [], "uv": []}
	return surfaces[key]


## Voegt een driehoek toe met de voorkant naar `facing` (Godot: voorkant = met de klok mee, normaal (c-a)x(b-a)).
func _tri(key: int, a: Vector3, b: Vector3, c: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, normal: Vector3) -> void:
	var cw_normal := (c - a).cross(b - a)
	if cw_normal.length_squared() < 1e-10:
		return
	if cw_normal.dot(normal) < 0.0:
		var t := b
		b = c
		c = t
		var tu := ub
		ub = uc
		uc = tu
	var s := _surf(key)
	var sv: Array = s["v"]
	var sn: Array = s["n"]
	var su: Array = s["uv"]
	sv.append_array([a, b, c])
	sn.append_array([normal, normal, normal])
	su.append_array([ua, ub, uc])
	faces.append_array([a, b, c])


## Godot-basis van een tegel met vooruit (Unity-raster) d: LookRotation(d), gespiegeld naar Godot.
static func tile_basis(dx: int, dz: int) -> Basis:
	if dx == 0 and dz == 0:
		return Basis.IDENTITY
	var f := Vector3(-dx, 0, dz)
	return Basis(Vector3.UP, atan2(f.x, f.z))


## Bouwt alles. num_top_materials = lengte van StageData.flatMaterials; rng kiest per tegel (GetTopMaterial).
func build(num_top_materials: int, rng: RandomNumberGenerator) -> void:
	var n := grid.n
	top_material_of.resize(n * n)
	for k in grid.order:
		top_material_of[k] = rng.randi_range(0, maxi(num_top_materials, 1) - 1)
	for i in n:
		for j in n:
			_add_top(i, j)
	for i in n:
		for j in n:
			if i + 1 < n:
				_add_edge(i, j, i + 1, j)
			if j + 1 < n:
				_add_edge(i, j, i, j + 1)


## Bovenvlak: TileGround / TileSlope (vertices -1..1 maal scale, UV (x+1)/2, (1-z)/2 na de OBJ-import).
func _add_top(i: int, j: int) -> void:
	var k := grid.idx(i, j)
	var c := grid.cell_center_g(i, j)
	var flat := grid.is_flat(k)
	var b := tile_basis(grid.dir_x[k], grid.dir_z[k])
	var s := float(grid.sc)
	var corners: Array[Vector2] = [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
	var pts: Array[Vector3] = []
	var uvs: Array[Vector2] = []
	for l in corners:
		var ly := 0.0 if flat else (l.y + 1.0) * 0.5
		pts.append(c + b * Vector3(l.x * s, ly * s, l.y * s))
		uvs.append(Vector2((l.x + 1.0) * 0.5, (1.0 - l.y) * 0.5))
	var nrm := grid.normal_g(k)
	var key := top_material_of[k]
	_tri(key, pts[0], pts[1], pts[2], uvs[0], uvs[1], uvs[2], nrm)
	_tri(key, pts[0], pts[2], pts[3], uvs[0], uvs[2], uvs[3], nrm)


## Muur tussen cel A en buurcel B (B = A + (1,0) of A + (0,1) in het Unity-raster).
func _add_edge(ai: int, aj: int, bi: int, bj: int) -> void:
	var ca := grid.cell_center_g(ai, aj)
	var cb := grid.cell_center_g(bi, bj)
	var mid := (ca + cb) * 0.5
	var hw := grid.w * 0.5
	var p0: Vector3
	var p1: Vector3
	if bi != ai:
		p0 = Vector3(mid.x, 0, mid.z - hw)
		p1 = Vector3(mid.x, 0, mid.z + hw)
	else:
		p0 = Vector3(mid.x - hw, 0, mid.z)
		p1 = Vector3(mid.x + hw, 0, mid.z)
	var a0 := grid.height_in_cell(ai, aj, p0.x, p0.z)
	var a1 := grid.height_in_cell(ai, aj, p1.x, p1.z)
	var b0 := grid.height_in_cell(bi, bj, p0.x, p0.z)
	var b1 := grid.height_in_cell(bi, bj, p1.x, p1.z)
	var d0 := b0 - a0
	var d1 := b1 - a1
	if absf(d0) < EPS and absf(d1) < EPS:
		return
	var cuts: Array[float] = [0.0]
	if d0 * d1 < 0.0:
		cuts.append(d0 / (d0 - d1))
	cuts.append(1.0)
	var to_a := Vector3(ca.x - mid.x, 0, ca.z - mid.z).normalized()
	for c in range(cuts.size() - 1):
		var s0: float = cuts[c]
		var s1: float = cuts[c + 1]
		var sm := (s0 + s1) * 0.5
		var dm := lerpf(d0, d1, sm)
		if absf(dm) < EPS:
			continue
		# lage kant = waar de muur naar kijkt
		var lo0: float
		var lo1: float
		var up0: float
		var up1: float
		var facing: Vector3
		if dm > 0.0:
			lo0 = lerpf(a0, a1, s0)
			lo1 = lerpf(a0, a1, s1)
			up0 = lerpf(b0, b1, s0)
			up1 = lerpf(b0, b1, s1)
			facing = to_a
		else:
			lo0 = lerpf(b0, b1, s0)
			lo1 = lerpf(b0, b1, s1)
			up0 = lerpf(a0, a1, s0)
			up1 = lerpf(a0, a1, s1)
			facing = -to_a
		_wall_piece(p0, p1, s0, s1, lo0, lo1, up0, up1, facing, mid)


## Vult het gebied tussen het lage en het hoge profiel, in banden van sc hoog.
func _wall_piece(p0: Vector3, p1: Vector3, s0: float, s1: float, lo0: float, lo1: float,
		up0: float, up1: float, facing: Vector3, mid: Vector3) -> void:
	var sc := float(grid.sc)
	var poly: Array[Vector2] = [Vector2(s0, lo0), Vector2(s1, lo1), Vector2(s1, up1), Vector2(s0, up0)]
	var ymin := minf(lo0, lo1)
	var ymax := maxf(up0, up1)
	if ymax - ymin < EPS:
		return
	var kmin := floori(ymin / sc + EPS)
	var kmax := ceili(ymax / sc - EPS) - 1
	var top_k := ceili(((up0 + up1) * 0.5) / sc - EPS) - 1
	# muurstuk-frame: lokaal +z naar de hogere cel (LookRotation(richting)), normaal -z naar de lage kant
	var fwd := -facing
	var b := Basis(Vector3.UP, atan2(fwd.x, fwd.z))
	var xaxis := b.x
	for k in range(kmin, kmax + 1):
		var y_lo := k * sc
		var y_hi := (k + 1) * sc
		var clipped := _clip(poly, y_lo, true)
		clipped = _clip(clipped, y_hi, false)
		if clipped.size() < 3:
			continue
		var key := -1 if k == top_k else -2
		var pts: Array[Vector3] = []
		var uvs: Array[Vector2] = []
		for q in clipped:
			var p := p0.lerp(p1, q.x)
			p.y = q.y
			pts.append(p)
			var lx := (p - mid).dot(xaxis) / sc
			var ly := (q.y - y_lo) / sc
			uvs.append(Vector2((lx + 1.0) * 0.5, 0.5 - 0.5 * ly))
		for t in range(1, pts.size() - 1):
			_tri(key, pts[0], pts[t], pts[t + 1], uvs[0], uvs[t], uvs[t + 1], facing)


## Sutherland-Hodgman tegen een horizontale lijn y = lim (keep_above: y >= lim, anders y <= lim).
static func _clip(poly: Array[Vector2], lim: float, keep_above: bool) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var m := poly.size()
	if m == 0:
		return out
	for i in m:
		var a: Vector2 = poly[i]
		var b: Vector2 = poly[(i + 1) % m]
		var a_in := a.y >= lim - EPS if keep_above else a.y <= lim + EPS
		var b_in := b.y >= lim - EPS if keep_above else b.y <= lim + EPS
		if a_in:
			out.append(a)
		if a_in != b_in:
			var t := (lim - a.y) / (b.y - a.y)
			out.append(a.lerp(b, t))
	# dubbele punten weg
	var clean: Array[Vector2] = []
	for p in out:
		if clean.is_empty() or clean.back().distance_to(p) > EPS:
			clean.append(p)
	if clean.size() > 1 and clean[0].distance_to(clean.back()) <= EPS:
		clean.pop_back()
	return clean


## Maakt de ArrayMesh. top_materials[i] = materiaal i; fill_top / fill_middle voor de muren.
func make_mesh(top_materials: Array, fill_top: Material, fill_middle: Material) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var keys := surfaces.keys()
	keys.sort()
	for key in keys:
		var s: Dictionary = surfaces[key]
		if (s["v"] as Array).is_empty():
			continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(s["v"])
		arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array(s["n"])
		arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array(s["uv"])
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var mat: Material = null
		if key == -1:
			mat = fill_top
		elif key == -2:
			mat = fill_middle
		elif key < top_materials.size():
			mat = top_materials[key]
		mesh.surface_set_material(mesh.get_surface_count() - 1, mat)
	return mesh
