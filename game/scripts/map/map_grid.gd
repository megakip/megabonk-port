extends RefCounted
## Het tegelraster van een tegelmap (Forest): per cel de hoogte en, bij een helling, de richting.
## Bron: ProceduralTileGeneration.InstantiateTile / TilePositionToWorldPosition (C/_global/ProceduralTileGeneration.c).
##
## Cel (i, j): i = Unity-x-index, j = Unity-z-index. Midden in Unity: (c0 + i*w, h*th, c0 + j*w)
## met c0 = w/2 - (w*n)/2 (gehele deling, zoals in de code). In Godot is x gespiegeld: x_godot = -x_unity.
## Een helling-tegel (TileSlope-mesh, -1..1 maal `sc`) stijgt van h*th aan de achterkant naar h*th + sc
## aan de voorkant (lokaal +z = LookRotation(richting)).

var n := 15          # MapParameters.size
var w := 40          # scaledTileWidth = tileWidth * scale
var th := 20         # scaledTileHeight = tileHeight * scale (y-stap van een tegel)
var sc := 20         # scale (mesh-schaal van tegels en muurstukken)
var c0 := -280.0
var tile_h := PackedInt32Array()     # hoogte-index (posY) per cel
var dir_x := PackedInt32Array()      # vooruit van een helling in Unity-rasterzin (0,0 = vlak)
var dir_z := PackedInt32Array()
var order := PackedInt32Array()      # volgorde waarin de tegels gemaakt zijn (index i*n + j)
var flat_order := PackedInt32Array() # alleen de vlakke tegels, in die volgorde (ProceduralTileGeneration.flatTiles)
var root := Vector2i.ZERO            # startcel van het doolhof (spawn)
var first_dir := Vector2i.ZERO       # richting van de wortel naar zijn eerste kind (Generate: firstTileDirection)
var min_h := 0
var max_h := 0


func setup(size: int, scaled_w: int, scaled_h: int, scale: int) -> void:
	n = size
	w = scaled_w
	th = scaled_h
	sc = scale
	@warning_ignore("integer_division")
	c0 = float(w / 2 - (w * n) / 2)
	tile_h.resize(n * n)
	dir_x.resize(n * n)
	dir_z.resize(n * n)
	tile_h.fill(0)
	dir_x.fill(0)
	dir_z.fill(0)


func idx(i: int, j: int) -> int:
	return i * n + j


func is_flat(k: int) -> bool:
	return dir_x[k] == 0 and dir_z[k] == 0


## Midden van een cel in Unity-coördinaten (y = tegelhoogte).
func cell_center_u(i: int, j: int) -> Vector3:
	return Vector3(c0 + i * w, tile_h[idx(i, j)] * th, c0 + j * w)


## Midden van een cel in Godot-coördinaten.
func cell_center_g(i: int, j: int) -> Vector3:
	var u := cell_center_u(i, j)
	return Vector3(-u.x, u.y, u.z)


## Cel onder een Godot-punt (kan buiten het raster liggen).
func cell_of(x: float, z: float) -> Vector2i:
	var ux := -x
	return Vector2i(floori((ux - c0 + w * 0.5) / w), floori((z - c0 + w * 0.5) / w))


func in_grid(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < n and c.y < n


## Hoogte van het oppervlak van cel (i, j) op Godot-punt (x, z) (het vlak doorgetrokken; ook buiten de cel).
func height_in_cell(i: int, j: int, x: float, z: float) -> float:
	var k := i * n + j
	var base := float(tile_h[k] * th)
	var dx := dir_x[k]
	var dz := dir_z[k]
	if dx == 0 and dz == 0:
		return base
	var t := ((-x - (c0 + i * w)) * dx + (z - (c0 + j * w)) * dz) / (2.0 * sc) + 0.5
	return base + sc * t


## Hoogte van de grond op Godot-punt (x, z); NAN buiten de kaart.
func height_at(x: float, z: float) -> float:
	var ux := -x
	var fi := (ux - c0 + w * 0.5) / w
	var fj := (z - c0 + w * 0.5) / w
	if fi < 0.0 or fj < 0.0 or fi >= n or fj >= n:
		return NAN
	return height_in_cell(int(fi), int(fj), x, z)


## Hellinghoek (graden) van het oppervlak in cel k: vlak 0, helling atan(sc / 2sc) = 26,57.
func slope_deg(k: int) -> float:
	return 0.0 if is_flat(k) else rad_to_deg(atan(0.5))


## Normaal van het oppervlak in cel k (Godot-zin).
func normal_g(k: int) -> Vector3:
	if is_flat(k):
		return Vector3.UP
	var f := Vector3(-dir_x[k], 0.0, dir_z[k])   # vooruit (stijgrichting) in Godot
	return (Vector3.UP * 2.0 - f).normalized()     # stijging sc over 2*sc


## Halve breedte van het speelveld (GetWorldSize: size * scaledTileWidth).
func half_extent() -> float:
	return n * w * 0.5
