extends Node3D
## Gras rond de speler, zoals GrassChunkManager (C/_global/GrassChunkManager.c), met een MultiMesh per chunk.
##   chunkSize 100, renderDistance 1, grassPerChunk uit StageData (Forest 500), yThreshold -5000,
##   layerMask 272 (Ground|Water) (data/_components/GrassChunkManager/GrassRenderer @12618.json).
## GenerateGrassForChunk: per stuk een willekeurig punt in de chunk, straal van y = 200 omlaag; alleen op laag
## Ground met normaal.y >= cos(0,5061 rad = 29°) en y >= yThreshold; draaiing Y willekeurig 0..360,
## schaal 1 (RebuildGrassBuffer: Matrix4x4.TRS(pos, Euler(0, r, 0), one)).
## UpdateChunks (bij een nieuwe speler-chunk): chunks verder dan renderDistance (euclidisch) weg, daarna alle
## chunks in het vierkant -1..1 aanmaken die ontbreken. [B] Daardoor worden de vier hoek-chunks (afstand 1,41)
## bij elke chunkwissel opnieuw gestrooid, net als in het origineel.
## [A] Hier analytisch op het tegelraster (MapGrid) in plaats van een straal; buiten het raster geen gras.
## Video > Grass (grass_quality) [B] Start/UpdateGrassQuality: currentGrassPerChunk = RoundToInt(grassPerChunk × 0,05)
## bij Low, × 0,35 bij Medium (standaard), grassPerChunk bij High; GenerateGrassForChunk strooit currentGrassPerChunk.
## Wijzigen (OnSettingUpdated "grass_quality"): alle chunks weg en opnieuw strooien. Forest: 25 / 175 / 500 per chunk.
## [M] beeld_hud/hud_start: het origineel (Medium) heeft duidelijk minder plukken dan de namaak met 500 had.
## [A] Start leest het geserialiseerde grassPerChunk (500) vóór MapGenerationController.Set; hier de StageData-waarde
## (Forest ook 500, dus gelijk).

const MapGrid := preload("res://scripts/map/map_grid.gd")
const QUALITY := preload("res://scripts/core/quality.gd")   # zwakke hardware (Switch): minder en korter gras

const CHUNK_SIZE := 100           # GrassChunkManager.chunkSize
const RENDER_DISTANCE := 1        # GrassChunkManager.renderDistance
const RAY_FROM_Y := 200.0         # GenerateGrassForChunk: straal vanaf y = 200
const MIN_NORMAL_Y := 0.8746      # cos(0,50614 rad) (FUN_1802fe090(0x3f0192c0))
const Y_THRESHOLD := -5000.0
const QUALITY_FACTOR := [0.05, 0.35, 1.0]   # Low, Medium, High [B] UpdateGrassQuality

var grid: MapGrid
var mesh: Mesh
var material: Material
var _skip_n := 0                  # U-beeld: beeldenteller voor de LOW_END-overslag in _process
var per_chunk := 500              # grassPerChunk (StageData)
var current_per_chunk := 175      # currentGrassPerChunk (na de kwaliteit)
var target: Node3D = null         # wie het gras volgt (speler); null = de actieve camera
var rng := RandomNumberGenerator.new()
var _chunks := {}                 # Vector2i (Unity-chunk) -> MultiMeshInstance3D
var _current := Vector2i(1 << 30, 1 << 30)
var instances := 0


func setup(g: MapGrid, grass_mesh: Mesh, mat: Material, grass_per_chunk: int, seed_value: int) -> void:
	grid = g
	mesh = grass_mesh
	material = mat
	per_chunk = grass_per_chunk
	rng.seed = seed_value
	current_per_chunk = _low_end_count(per_chunk_for(per_chunk, _quality()))
	if QUALITY.low_end() and material is ShaderMaterial:
		(material as ShaderMaterial).set_shader_parameter("render_distance", float(QUALITY.value("grass_distance", 100.0)))
	if Settings and not Settings.setting_changed.is_connected(_on_setting_changed):
		Settings.setting_changed.connect(_on_setting_changed)


static func per_chunk_for(grass_per_chunk: int, quality: int) -> int:
	if quality == 2:
		return grass_per_chunk
	return roundi(float(grass_per_chunk) * float(QUALITY_FACTOR[clampi(quality, 0, 1)]))


## Op zwakke hardware een deel van het gras (Quality "grass_factor"); op de pc ongewijzigd.
static func _low_end_count(n: int) -> int:
	return roundi(float(n) * float(QUALITY.value("grass_factor", 1.0))) if QUALITY.low_end() else n


func _quality() -> int:
	return int(Settings.get_value("grass_quality")) if Settings else 1


## OnSettingUpdated -> UpdateGrassQuality: nieuw aantal, alles opnieuw strooien [B].
func _on_setting_changed(setting_name: String, _v: Variant, _old: Variant) -> void:
	if setting_name != "grass_quality":
		return
	current_per_chunk = _low_end_count(per_chunk_for(per_chunk, _quality()))
	for key in _chunks:
		(_chunks[key] as Node).queue_free()
	_chunks.clear()
	_current = Vector2i(1 << 30, 1 << 30)


func _process(delta: float) -> void:
	if grid == null or mesh == null:
		return
	# LOW_END (U-beeld 24-10) [A]: bij beelden van >= 30 ms de speler-plek voor de grasafstand (100 m) en het vak om het 2e beeld
	# volgen (0,7 m bij 11 m/s en 15 fps). Pc en korte beelden: elk beeld.
	if delta > 0.03 and QUALITY.low_end():
		_skip_n += 1
		if _skip_n % 2 == 1:
			return
	var p := _target_position()
	# _PlayerPos van het materiaal: de shader tekent geen gras verder dan _RenderDistance (100 m) van de speler
	if material is ShaderMaterial:
		(material as ShaderMaterial).set_shader_parameter("player_pos", p)
	# GetPlayerChunk: in Unity-coördinaten (x gespiegeld)
	var c := Vector2i(floori(-p.x / CHUNK_SIZE), floori(p.z / CHUNK_SIZE))
	if c != _current:
		_current = c
		_update_chunks()


func _target_position() -> Vector3:
	if is_instance_valid(target):
		return target.global_position
	if Run.stage and is_instance_valid(Run.stage.get("player")) and Run.stage.player is Node3D:
		return (Run.stage.player as Node3D).global_position
	var cam := get_viewport().get_camera_3d()
	return cam.global_position if cam else Vector3.ZERO


func _update_chunks() -> void:
	for key in _chunks.keys():
		var k: Vector2i = key
		if Vector2(k - _current).length() > RENDER_DISTANCE:
			(_chunks[k] as Node).queue_free()
			_chunks.erase(k)
	for dx in range(-RENDER_DISTANCE, RENDER_DISTANCE + 1):
		for dz in range(-RENDER_DISTANCE, RENDER_DISTANCE + 1):
			var k2 := _current + Vector2i(dx, dz)
			if not _chunks.has(k2):
				_chunks[k2] = _make_chunk(k2)
	instances = 0
	for key in _chunks:
		instances += (_chunks[key] as MultiMeshInstance3D).multimesh.instance_count


func _make_chunk(c: Vector2i) -> MultiMeshInstance3D:
	var xforms: Array[Transform3D] = []
	for _i in current_per_chunk:
		var ux := c.x * CHUNK_SIZE + rng.randf_range(0.0, CHUNK_SIZE)
		var uz := c.y * CHUNK_SIZE + rng.randf_range(0.0, CHUNK_SIZE)
		var x := -ux
		var h := grid.height_at(x, uz)
		if is_nan(h) or h > RAY_FROM_Y or h < Y_THRESHOLD:
			continue
		var cell := grid.cell_of(x, uz)
		if grid.normal_g(grid.idx(cell.x, cell.y)).y < MIN_NORMAL_Y:
			continue
		var r := rng.randf_range(0.0, 360.0)
		# Unity Euler(0, r, 0) -> Godot draaiing -r om Y (X-spiegel)
		xforms.append(Transform3D(Basis(Vector3.UP, deg_to_rad(-r)), Vector3(x, h, uz)))
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = material
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.name = "GrassChunk_%d_%d" % [c.x, c.y]
	add_child(mmi)
	return mmi
