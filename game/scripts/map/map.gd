extends Node3D
## De map van een stage (MapGenerationController + ProceduralTileGeneration + GenerateTileObjects +
## RandomObjectPlacer + SpawnInteractables + MapEdges + GrassChunkManager; C/_global/*.c). Alleen tegelmaps
## (MapData.mapType "Tiles": Forest). Volgorde zoals MapGenerationController.GenerateMap (MoveNext, doc 4 §3.3):
##   1. nieuwe mapSeed (Random.Range(0, int.MaxValue)), tegels (doolhof + hoogtes), muren, botsmesh
##   2. GenerateTileObjects: baas-spawner op de laatste vlakke tegel, tegel-prefabs op 25% van de vlakke tegels
##   3. aankomst-portaal op de startcel, MapEdges (mapEdgeFillType None)
##   4. versiering (StageData.randomMapObjects)
##   5. charge shrines (+Beacon), greed shrines, potten/microwave (RandomObjectPlacer)
##   6. SpawnRails (numRails 0), SpawnChests, SpawnShrines, SpawnOther (bananen-quest)
##   7. gras (GrassChunkManager), MapInfo (grenzen)
## Tijdens de run: de quest-pickups Luck Tome, Katana en Shotgun (EffectManager.TrySpawn*Quest; zie "quest-pickups").
## Afspraken: CONTRACTS.md "Map -> anderen".

const MapGrid := preload("res://scripts/map/map_grid.gd")
const TileMaze := preload("res://scripts/map/tile_maze.gd")
const TerrainBuilder := preload("res://scripts/map/terrain_builder.gd")
const ObjectPlacer := preload("res://scripts/map/object_placer.gd")
const UM := preload("res://scripts/map/unity_math.gd")
const GrassChunks := preload("res://scripts/map/grass_chunks.gd")
const SpawnPortal := preload("res://scripts/map/spawn_portal.gd")
const GRASS_SHADER := preload("res://scenes/map/grass.gdshader")
const MINIMAP_HEIGHT_SHADER := preload("res://shaders/mb_minimap_height.gdshader")
const EDGE_SHADER := preload("res://scenes/map/edge_triplanar.gdshader")

const LAYER_GROUND := 8                          # Unity-laag Ground
const MASK_GROUND := 4294906048                  # PhysicsManager.m_LayerCollisionMatrix[8]
# MapEdges (level2: WorldEdgeTop met MapEdges, edgeBot = WorldEdgeBot): data/_hierarchy/level2/WorldEdge*.json
const EDGE_BOT_MESH := "Mesh:WorldEdgeBot@sharedassets2.assets#201"
const EDGE_TOP_MESH := "Mesh:WorldEdgeTop@sharedassets2.assets#217"
const EDGE_TOP_SCALE_Y := 114.800003             # WorldEdgeTop localScale.y (MapEdges.Set houdt y)
# Zijtextuur van StageData.triplanarMaterial (_MainTexSide; data/_unity/Material/m_TerrainForestEdge*.json)
const EDGE_SIDE_TEX := {
	"sharedassets1.assets#37": "Texture2D:Cliffs@sharedassets1.assets#650",
	"sharedassets1.assets#39": "Texture2D:Cliffs@sharedassets1.assets#650",
	"sharedassets1.assets#45": "Texture2D:Cliffs@sharedassets1.assets#650",
}
# Graskleuren (_TopColor, _BottomColor; data/_unity/Material/GrassMaterial*.json)
const GRASS_COLORS := {
	"sharedassets1.assets#62": [Color(0.219608, 0.317647, 0.14902), Color(0.196078, 0.258824, 0.12549)],
	"sharedassets1.assets#63": [Color(0.215686, 0.243137, 0.34902), Color(0.176471, 0.207843, 0.329412)],
	"sharedassets1.assets#64": [Color(0.45283, 0.119523, 0.057672), Color(0.368627, 0.090196, 0.043137)],
	"sharedassets1.assets#65": [Color(0.430058, 0.309096, 0.433962), Color(0.273585, 0.215513, 0.263573)],
}
const CHESTS_PER_STAGE := 46        # SpawnInteractables.numChestsPerStage
const NUM_SHRINES := 14             # SpawnInteractables.numShrines
const CHANCE_FREE_CHEST := 0.05     # SpawnInteractables.chanceForFreeChest (ctor)
const BEACON_EXTRA := 2             # doc 3 §2: elke Beacon-stack +2 charge shrines
const PUMPKIN_EXTRA_SMALL := 8      # doc 3 §2: Pumpkin +8a kleine potten
const PUMPKIN_EXTRA_BIG := 2        # doc 3 §2: Pumpkin +2a grote potten
const SILVER_POTS := ["PotSmallSilver", "PotBigSilver"]   # StringLiteral_PotSmallSilver / _PotBigSilver [B]
const RANDOM_OBJECT_HEIGHT := 50.0  # MoveNext: worldCenterNew = midden + up * (grootte.y/2 + 50)
# [O] keuze: SpawnShrines laat de Boss Curse-shrine weg zolang de stat "runs" <= 2 is. Er is nog geen
# meta-voortgang; we doen alsof de speler al meer dan 2 runs heeft gespeeld.
const ASSUME_RUNS_ABOVE_2 := true
# SpawnOther zet de bananen-quest alleen als de achievement a_bananarang nog niet klaar is
# (IsAchievementDone, [B] SpawnInteractables.SpawnOther): Progress.has_achievement (_spawn_other).
# Area3D-signalen die alleen komen als monitoring aan staat (quiet_unused_areas)
const AREA_SIGNALS: Array[StringName] = [&"body_entered", &"body_exited", &"area_entered", &"area_exited",
		&"body_shape_entered", &"body_shape_exited", &"area_shape_entered", &"area_shape_exited"]
# Quest-pickups tijdens de run (velden van EffectManager; AchievementTracker.OnEnemyDied / OnInteracted) [B]
const QUEST_LUCK := "luckTomeQuest"             # Luck Tome, a_luckTome: kans per kill
## MapController.index (stage) -> [veld, prestatie]: uit een gebroken Tumbleweed (alleen Desert) [B]
const QUEST_TUMBLEWEED := {0: ["katanaQuest", "a_katana"], 1: ["shotgunQuest", "a_shotgun"]}
const QUEST_LIFT := 2.0                         # RayToGround(...) + Vector3.up + Vector3.up [B]
const QUEST_RAY_MASK := (1 << 8) | (1 << 12)    # GameManager.whatIsGround = Ground | Object (pickups.gd GROUND_MASK) [B]

var grid: MapGrid
var rng := RandomNumberGenerator.new()
var map_seed := 0
var stage_data := {}
var map_data := {}
var params := {}
var world_size := Vector3.ZERO      # ProceduralTileGeneration.GetWorldSize
var world_center := Vector3.ZERO    # GetWorldCenter (Godot-zin)
var spawn_position := Vector3.ZERO
var spawn_direction := Vector3(0, 0, 1)
var boss_spawner: Node3D = null
var placer: ObjectPlacer
var stats := {}                     # tellingen voor tests en het verslag
var _bounds := AABB()
var _grass: Node3D = null
var _nodes := {}
var _bench := false                 # een vast zaad van de Bench (meting): geen quest-worpen
var _quests := {}                   # veld -> neergezet quest-object van deze stage (EffectManager.spawnedXObject)
var _luck_chance := 0.0             # a_luckTome: targetValueFloat x 0,01 (0 = dicht of al neergezet deze run)


# ================================================================ afspraak (CONTRACTS.md)

## Bouwt de map voor een stage. Terug: {spawn_position, spawn_yaw (graden; 0 = +Z, vooruit = (sin, 0, cos)),
## spawn_direction (Godot), bounds (AABB), boss_spawner (Node3D of null), map_seed}.
func build(p_stage_data: Dictionary) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	_clear()
	stage_data = p_stage_data if not p_stage_data.is_empty() else Data.so("StageData", "StageForest1")
	map_data = Run.map_data()
	if map_data.is_empty():
		map_data = Data.so("MapData", "MapForest")
	if str(map_data.get("mapType", "Tiles")) != "Tiles":
		push_warning("Map: mapType %s nog niet gebouwd; tegelmap als vervanging" % map_data.get("mapType"))
	params = Data.ref(stage_data.get("mapParameters", ""))
	if params.is_empty():
		params = Data.so("MapParameters", "ParamForest1")
	# MapGenerationController.MoveNext: elke generatie een nieuwe mapSeed (doc 3 §2, [B]). Eigen toevoeging: de Bench
	# (scripts/tools/bench_gate.gd, debug-menu) kan een vast zaad geven, dan is de kaart in elk meetscenario gelijk.
	var fixed := _bench_seed()
	_bench = fixed >= 0
	if fixed >= 0:
		rng.seed = fixed
	else:
		rng.randomize()
	map_seed = rng.randi_range(0, 0x7ffffffe)
	# ProceduralTileGeneration.Generate trekt een eigen seed voor het doolhof (los van mapSeed)
	var tile_seed := rng.randi_range(0, 0x7ffffffe)
	grid = MapGrid.new()
	grid.setup(int(params.get("size", 15)), int(params.get("scaledTileWidth", 40)),
			int(params.get("scaledTileHeight", 20)), int(params.get("scale", 20)))
	TileMaze.generate(grid, params, tile_seed)
	_build_terrain()
	_compute_world()
	stats["t_terrain_ms"] = (Time.get_ticks_usec() - t0) / 1000.0

	placer = ObjectPlacer.new(grid, rng)
	placer.area_center = Vector3(world_center.x, 0, world_center.z)
	placer.area_size = Vector3(world_size.x, 1.0, world_size.z)
	_generate_tile_objects()
	_spawn_player_portal()
	_build_edges()
	var t1 := Time.get_ticks_usec()
	_spawn_random_map_objects()
	_spawn_shrines_and_pots()
	_spawn_chests()
	_spawn_shrines()
	_spawn_other()
	_arm_quests()
	stats["t_objects_ms"] = (Time.get_ticks_usec() - t1) / 1000.0
	_setup_grass()
	preload("res://scripts/map/static_batcher.gd").batch(self)    # statische objecten per brok in MultiMeshes (P2-6)
	var quiet := quiet_unused_areas(self)       # na alle Behaviours.attach: alleen triggers met een signaal blijven aan
	stats["areas_quiet"] = quiet.x
	stats["areas_on"] = quiet.y
	stats["t_total_ms"] = (Time.get_ticks_usec() - t0) / 1000.0
	stats["obstacles"] = placer._ob_min.size()
	stats.merge(placer.stats, true)
	return {
		"spawn_position": spawn_position,
		"spawn_yaw": rad_to_deg(atan2(spawn_direction.x, spawn_direction.z)),
		"spawn_direction": spawn_direction,
		"bounds": _bounds,
		"boss_spawner": boss_spawner,
		"map_seed": map_seed,
	}


## Hoogte van de grond (bovenkant van de tegels) op (x, z); NAN buiten de kaart. Analytisch, geen natuurkunde.
## Objecten (bomen, prefabs) tellen niet mee.
func ground_height(x: float, z: float) -> float:
	if grid == null:
		return NAN
	return grid.height_at(x, z)


## Normaal van de grond op (x, z) (Godot-zin); Vector3.UP buiten de kaart.
func ground_normal(x: float, z: float) -> Vector3:
	if grid == null:
		return Vector3.UP
	var c := grid.cell_of(x, z)
	if not grid.in_grid(c):
		return Vector3.UP
	return grid.normal_g(grid.idx(c.x, c.y))


## Binnen de kaart: binnen het tegelveld (x/z) en niet onder de verdwijnhoogte (mapBoundsLower.y - 10).
func is_inside(p: Vector3) -> bool:
	if grid == null:
		return false
	var h := grid.half_extent()
	return absf(p.x - world_center.x) <= h and absf(p.z - world_center.z) <= h and p.y >= despawn_height()


## MapInfo.mapBoundsLower .. mapBoundsUpper (MapGenerationController.MoveNext, [B]).
func bounds() -> AABB:
	return _bounds


## MapInfo.DespawnEnemyHeight / PlayerMovement.VerifyPosition: mapBoundsLower.y - 10 (doc 2 §2.7, doc 6 §3.10).
## [B] Enemy.VerifyPosition gebruikt "<= mapBoundsLower.y - 9" (doc 2 §2.7).
func despawn_height() -> float:
	return _bounds.position.y - 10.0


## Een plek op de grond binnen de kaart, op min_dist..max_dist (horizontaal) van center.
func spawn_point(center: Vector3, min_dist: float, max_dist: float, p_rng: RandomNumberGenerator) -> Vector3:
	if grid == null:
		return center
	var r: RandomNumberGenerator = p_rng if p_rng else rng
	for _i in 30:
		var ang := r.randf() * TAU
		var d := r.randf_range(min_dist, maxf(min_dist, max_dist))
		var x := center.x + cos(ang) * d
		var z := center.z + sin(ang) * d
		var h := grid.height_at(x, z)
		if not is_nan(h):
			return Vector3(x, h, z)
	# terugval: dichtstbijzijnde punt binnen de kaart
	var lim := grid.half_extent() - 1.0
	var cx := clampf(center.x, world_center.x - lim, world_center.x + lim)
	var cz := clampf(center.z, world_center.z - lim, world_center.z + lim)
	return Vector3(cx, grid.height_at(cx, cz), cz)


## MapInfo zoals in het origineel (Godot-zin).
func map_info() -> Dictionary:
	return {
		"mapBoundsLower": _bounds.position,
		"mapBoundsUpper": _bounds.end,
		"mapCenter": world_center,
		"mapSize": world_size,
		"mapSeed": map_seed,
	}


# ================================================================ bouwen

func _clear() -> void:
	for c in get_children():
		c.free()
	_nodes.clear()
	stats.clear()
	_quests.clear()
	boss_spawner = null
	_grass = null
	for key in ["Terrain", "TileObjects", "Objects", "Interactables", "Edges"]:
		var n := Node3D.new()
		n.name = key
		add_child(n)
		_nodes[key] = n


## Tegels en muren (ProceduralTileGeneration.Generate + FillHoles) als één mesh en één botsvorm.
func _build_terrain() -> void:
	var tb := TerrainBuilder.new(grid)
	var top_mats: Array = []
	for ref in stage_data.get("flatMaterials", []):
		top_mats.append(_material(ref))
	tb.build(top_mats.size(), rng)
	var mesh := tb.make_mesh(top_mats, _material(stage_data.get("m_fillTop")), _material(stage_data.get("m_fillMiddle")))
	var mi := MeshInstance3D.new()
	mi.name = "TerrainMesh"
	mi.mesh = mesh
	_nodes["Terrain"].add_child(mi)
	# MinimapMesh.Set: dezelfde tegels in de hoogtekleur van m_meshHeight, alleen voor de minimap-camera (laag 20)
	var mm := MeshInstance3D.new()
	mm.name = "MinimapMesh"
	mm.mesh = mesh
	var hm := ShaderMaterial.new()
	hm.shader = MINIMAP_HEIGHT_SHADER
	hm.render_priority = Material.RENDER_PRIORITY_MIN     # Queue Background: vóór de pictogrammen [B]
	mm.material_override = hm
	mm.layers = ObjectPlacer.MINIMAP_BIT
	mm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_nodes["Terrain"].add_child(mm)
	var body := StaticBody3D.new()
	body.name = "TerrainBody"
	body.collision_layer = 1 << LAYER_GROUND
	body.collision_mask = MASK_GROUND
	body.set_meta("mb_layer", LAYER_GROUND)
	body.add_to_group("ground")
	var cs := CollisionShape3D.new()
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(tb.faces)
	cs.shape = shape
	body.add_child(cs)
	_nodes["Terrain"].add_child(body)
	stats["triangles"] = int(tb.faces.size() / 3.0)
	stats["min_h"] = grid.min_h
	stats["max_h"] = grid.max_h


## GetWorldSize / GetWorldCenter en MapInfo (MapGenerationController.MoveNext).
func _compute_world() -> void:
	var lo := float(grid.min_h * grid.th)
	var hi := float(grid.max_h * grid.th)
	world_size = Vector3(grid.n * grid.w, hi - lo, grid.n * grid.w)
	world_center = Vector3(0.0, (hi - lo) * 0.5 + lo, 0.0)
	_bounds = AABB(world_center - world_size * 0.5, world_size)
	spawn_position = UM.u2g_vec(Vector3(grid.c0 + grid.root.x * grid.w, 0.0, grid.c0 + grid.root.y * grid.w))
	spawn_direction = UM.u2g_vec(Vector3(grid.first_dir.x, 0, grid.first_dir.y)).normalized()


## GenerateTileObjects.Generate: spawntegel (eerste vlakke) en baastegel (laatste vlakke) eruit; baas-spawner
## op de baastegel (BossSpawnerFinal op de laatste stage, MapController.IsLastStage); dan
## (int)(rest * populateTilesRatio) tegels met een willekeurige flatTilePrefab, draaiing Euler(0, 0..360, 0).
func _generate_tile_objects() -> void:
	var comp := Data.component("GenerateTileObjects", "RandomMapGeneration")
	var flats: Array = Array(grid.flat_order)
	if flats.is_empty():
		return
	flats.remove_at(0)                        # spawntegel
	var boss_k: int = flats.pop_back() if not flats.is_empty() else grid.flat_order[0]
	var bc := _cell_of_index(boss_k)
	var bi := bc.x
	var bj := bc.y
	var last := Run.is_last_stage() if Run.stage_index >= 0 else false
	var boss_ref: String = comp.get("bossSpawnerFinal" if last else "bossSpawner", "")
	var boss_pos := grid.cell_center_g(bi, bj)
	boss_spawner = placer.spawn(boss_ref, UM.make_xform(ObjectPlacer.prefab_rotation(boss_ref),
			ObjectPlacer.prefab_scale(boss_ref), boss_pos), _nodes["TileObjects"])
	stats["boss_spawner"] = Data.ref_name(boss_ref)
	stats["boss_cell"] = Vector2i(bi, bj)
	var tp: Dictionary = stage_data.get("stageTilePrefabs", {})
	var prefabs: Array = tp.get("flatTilePrefabs", [])
	if prefabs.is_empty():
		return
	# MapSpecificTiles: Forest numSpecificTiles 0 (alleen Graveyard: coffins)
	var count := int(flats.size() * float(tp.get("populateTilesRatio", 0.25)))
	var picked: Array[int] = []
	for _i in count:
		if flats.is_empty():
			break
		var idx := rng.randi_range(0, flats.size() - 1)   # MyRandom.Next(0, count)
		picked.append(flats[idx])
		flats.remove_at(idx)
	for k in picked:
		var ref: String = prefabs[rng.randi_range(0, prefabs.size() - 1)]
		var yaw := rng.randf_range(0.0, 360.0)                 # localRotation = Euler(0, Range(0,360), 0)
		var rot := UM.u2g_quat(UM.u_euler(Vector3(0, yaw, 0)))
		var kc := _cell_of_index(k)
		placer.spawn(ref, UM.make_xform(rot, ObjectPlacer.prefab_scale(ref), grid.cell_center_g(kc.x, kc.y)),
				_nodes["TileObjects"])
	stats["tile_prefabs"] = picked.size()


## Aankomst-portaal op de startcel: Instantiate(spawnPortal, spawnPosition, LookRotation(-spawnDirection)).
func _spawn_player_portal() -> void:
	var comp := Data.component("MapGenerationController", "RandomMapGeneration")
	var ref: String = comp.get("spawnPortal", "")
	var look := UM.u_look_rotation(-UM.g2u_vec(spawn_direction))
	var portal := placer.spawn(ref, UM.make_xform(UM.u2g_quat(look), Vector3.ONE, spawn_position), self)
	if portal:
		portal.name = "PlayerSpawnPortal"
		var p := Node.new()
		p.set_script(SpawnPortal)
		p.name = "SpawnPortal"
		portal.add_child(p)
		p.setup(portal, {"arrival": true})      # DoPortal met speler en camera (scripts/map/spawn_portal.gd)


## MapEdges.Set (mapEdgeFillType None = 3): edgeBot op midden - up*hoogte/2, schaal grootte/2;
## edgeTop op midden + up*hoogte/2, schaal (x/2, 114.8, z/2); materiaal StageData.triplanarMaterial.
func _build_edges() -> void:
	if str(stage_data.get("mapEdgeFillType", "None")) != "None":
		push_warning("Map: mapEdgeFillType %s niet gebouwd" % stage_data.get("mapEdgeFillType"))
		return
	var mat := _edge_material()
	var faces := PackedVector3Array()
	var half := world_size * 0.5
	if world_size.y > 0.01:
		faces.append_array(_edge_piece(EDGE_BOT_MESH, Transform3D(Basis.from_scale(half), world_center - Vector3.UP * half.y), mat))
	faces.append_array(_edge_piece(EDGE_TOP_MESH, Transform3D(Basis.from_scale(Vector3(half.x, EDGE_TOP_SCALE_Y, half.z)),
			world_center + Vector3.UP * half.y), mat))
	var body := StaticBody3D.new()
	body.name = "EdgeBody"
	body.collision_layer = 1 << LAYER_GROUND
	body.collision_mask = MASK_GROUND
	body.set_meta("mb_layer", LAYER_GROUND)
	var cs := CollisionShape3D.new()
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	cs.shape = shape
	body.add_child(cs)
	_nodes["Edges"].add_child(body)


func _edge_piece(mesh_ref: String, xf: Transform3D, mat: Material) -> PackedVector3Array:
	var path := Data.asset(mesh_ref)
	var out := PackedVector3Array()
	if path == "":
		return out
	var mesh := load(path) as Mesh
	if mesh == null:
		return out
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.transform = xf
	mi.material_override = mat
	_nodes["Edges"].add_child(mi)
	for v in mesh.get_faces():
		out.append(xf * v)
	return out


func _edge_material() -> Material:
	var ref: String = str(stage_data.get("triplanarMaterial", ""))
	var base := _material(ref)
	var m := ShaderMaterial.new()
	m.shader = EDGE_SHADER
	if base is ShaderMaterial:
		m.set_shader_parameter("top_tex", (base as ShaderMaterial).get_shader_parameter("albedo_tex"))
		m.set_shader_parameter("albedo_color", (base as ShaderMaterial).get_shader_parameter("albedo_color"))
	var side_ref: String = EDGE_SIDE_TEX.get(Data.ref_source(ref), "Texture2D:Cliffs@sharedassets1.assets#650")
	var side_path := Data.asset(side_ref)
	if side_path != "":
		m.set_shader_parameter("side_tex", load(side_path))
	return m


## MoveNext stap 2: elk StageData.randomMapObjects met vermenigvuldiger 1.0.
func _spawn_random_map_objects() -> void:
	placer.area_center.y = world_center.y + world_size.y * 0.5 + RANDOM_OBJECT_HEIGHT
	var total := 0
	for obj in stage_data.get("randomMapObjects", []):
		total += placer.random_object_spawner(obj, 1.0, 0, _nodes["Objects"])
	stats["decorations"] = total


## MoveNext stap 3: Beacon, chargeShrineSpawns en greedShrineSpawns, dan randomObjects (of
## MapData.randomObjectsOverride) met MapData.numShrinesPotsAndOtherMultiplier.
func _spawn_shrines_and_pots() -> void:
	var comp := Data.component("RandomObjectPlacer", "RandomMapGeneration")
	var mult := float(map_data.get("numShrinesPotsAndOtherMultiplier", 1.0))
	var charge: Dictionary = (comp.get("chargeShrineSpawns", {}) as Dictionary).duplicate(true)
	charge["amount"] = int(charge.get("amount", 15)) + BEACON_EXTRA * _item_amount("Beacon")
	stats["charge_shrines"] = placer.random_object_spawner(charge, mult, 0, _nodes["Interactables"])
	stats["greed_shrines"] = placer.random_object_spawner(comp.get("greedShrineSpawns", {}), mult, 0, _nodes["Interactables"])
	var objs: Array = map_data.get("randomObjectsOverride", [])
	if objs.is_empty():
		objs = comp.get("randomObjects", [])
	var pumpkin := _item_amount("Pumpkin")
	for obj in objs:
		var prefabs: Array = obj.get("prefabs", [])
		var first := Data.ref_name(prefabs[0]) if not prefabs.is_empty() else ""
		# Game > Enable Silver Pots (enable_silver_pots, standaard 1) [B] RandomObjectSpawner: bij 0 meteen terug als
		# prefabs[0] "PotSmallSilver" of "PotBigSilver" heet (geen worp van MyRandom, dus de rest blijft gelijk).
		if first in SILVER_POTS and Settings and not Settings.enable_silver_pots():
			stats["obj_" + first] = int(stats.get("obj_" + first, 0))
			continue
		var extra := 0
		if first == "PotSmall":
			extra = PUMPKIN_EXTRA_SMALL * pumpkin
		elif first == "PotBig":
			extra = PUMPKIN_EXTRA_BIG * pumpkin
		var placed := placer.random_object_spawner(obj, mult, extra, _nodes["Interactables"])
		stats["obj_" + first] = int(stats.get("obj_" + first, 0)) + placed


## SpawnInteractables.SpawnChests: RoundToInt(46 * ChestIncreaseMultiplier) (turbo: 92), dan
## (int)(aantal * numChestsMultiplier); straal 0,5, max. helling 44, 50 pogingen; 5% ChestFree;
## draaiing LookRotation(normaal). Challenge "no_items": geen kisten.
func _spawn_chests() -> void:
	stats["chests"] = 0
	stats["chests_free"] = 0
	if _has_challenge_modifier("no_items"):
		return
	var comp := Data.component("SpawnInteractables", "RandomMapGeneration")
	var n := UM.round_to_int(PlayerStats.get_stat("ChestIncreaseMultiplier") * CHESTS_PER_STAGE)
	if _has_challenge_modifier("turbo"):
		n = 92
	n = int(n * float(map_data.get("numChestsMultiplier", 1.0)))
	stats["chests_target"] = n
	for _i in n:
		var hit := placer.find_spawn(0.5, 44.0, 50, true)
		if hit.is_empty():
			continue
		var free := rng.randf() < CHANCE_FREE_CHEST          # MyRandom.NextDouble() < 0.05
		var ref: String = comp.get("chestFree" if free else "chest", "")
		var rot := UM.u_look_rotation(UM.g2u_vec(hit["normal"]))
		if placer.spawn(ref, UM.make_xform(UM.u2g_quat(rot), ObjectPlacer.prefab_scale(ref), hit["point"]), _nodes["Interactables"]):
			stats["chests"] += 1
			if free:
				stats["chests_free"] += 1


## SpawnInteractables.SpawnShrines: (int)(numShrinesMultiplier * 14) plekken, elk een willekeurige uit
## MapData.shrines (Boss Curse alleen als runs > 2); straal 0,5, helling 44; LookRotation(normaal) en dan
## Rotate(vooruit, 0..360, World).
func _spawn_shrines() -> void:
	var list: Array = []
	for ref in map_data.get("shrines", []):
		var is_cursed := Data.ref_name(ref) == "CursedShrine"   # bevat InteractableShrineCursed
		if ASSUME_RUNS_ABOVE_2 or not is_cursed:
			list.append(ref)
	stats["shrines"] = 0
	if list.is_empty():
		return
	var n := int(float(map_data.get("numShrinesMultiplier", 1.0)) * NUM_SHRINES)
	for _i in n:
		var hit := placer.find_spawn(0.5, 44.0, 50, true)
		if hit.is_empty():
			continue
		var ref: String = list[rng.randi_range(0, list.size() - 1)]
		var n_u := UM.g2u_vec(hit["normal"])
		var rot := UM.u_angle_axis(rng.randf_range(0.0, 360.0), n_u) * UM.u_look_rotation(n_u)
		if placer.spawn(ref, UM.make_xform(UM.u2g_quat(rot), ObjectPlacer.prefab_scale(ref), hit["point"]), _nodes["Interactables"]):
			stats["shrines"] += 1
			var key := "shrine_" + Data.ref_name(ref)
			stats[key] = int(stats.get(key, 0)) + 1


## SpawnInteractables.SpawnOther: de bananen-quest (EffectManager.bananaQuest), 100 pogingen, niet alleen grond,
## 2 m boven het raakpunt, met de draaiing van de prefab. Eigen toevoeging: met een Bench-zaad (meting) altijd, zoals op
## een verse save; anders gaf megakips profiel (a_bananarang klaar) op de Switch een andere kaart dan de pc-meting
## (het toeval van het gras schuift mee).
func _spawn_other() -> void:
	if Progress.has_achievement("a_bananarang") and not _bench:
		return
	var em := Data.component("EffectManager", "Managers")
	var ref: String = em.get("bananaQuest", "")
	if ref == "":
		return
	var hit := placer.find_spawn(0.5, 44.0, 100, false)
	if hit.is_empty():
		return
	var pos: Vector3 = (hit["point"] as Vector3) + Vector3.UP * 2.0
	if placer.spawn(ref, UM.make_xform(ObjectPlacer.prefab_rotation(ref), ObjectPlacer.prefab_scale(ref), pos), _nodes["Interactables"]):
		stats["banana_quest"] = 1


# ================================================================ quest-pickups (tijdens de run)
# EffectManager.TrySpawnLuckQuest / TrySpawnKatanaQuest / TrySpawnShotgunQuest, aangeroepen door AchievementTracker [B]:
#   Luck Tome (OnEnemyDied): a_luckTome open en deze run nog niet neergezet (hasSpawnedLuckTomeQuest, terug bij
#     OnRunStarted): kans targetValueFloat x 0,01 per kill (0,01 %; MyRandom.NextDouble), op RayToGround(midden van de
#     vijand, 9999) + 2 m.
#   Katana / Shotgun (OnInteracted, een gebroken InteractableTumbleWeed): a_katana / a_shotgun open, op stage 1 / 2
#     (MapController.index 0 / 1), kans targetValue / 100 (5 %; Random.Range(0, 1)), op RayToGround(plek) + 2 m.
#     Tumbleweeds komen alleen op Desert (EffectManager.SpawnTumbleWeeds): in Forest dus nooit; tumbleweed_broken() is
#     de haak voor de Desert-map.
#   Elk per stage hoogstens één tegelijk (spawnedXObject != null), draaiing en schaal van de prefab (Instantiate).
# Het gedrag staat al klaar: InteractableUnlock (useUnlock: de prestatie, dan de tome of het wapen) en FloatingObject2.
# [M EIGEN] Met een Bench-zaad (meting) geen worp: dan houden pc en Switch (ander profiel) hetzelfde toeval.

## Bij het bouwen: luistert naar kills zolang de Luck Tome kan komen (anders kost een kill hier niets).
func _arm_quests() -> void:
	_luck_chance = 0.0
	if Events.enemy_died.is_connected(_on_enemy_died_quest):
		Events.enemy_died.disconnect(_on_enemy_died_quest)
	if not Run.in_run or _bench or Run.quest_luck_spawned or Progress.has_achievement("a_luckTome"):
		return
	_luck_chance = float(Progress.achievement_data("a_luckTome").get("targetValueFloat", 0.0)) * 0.01
	if _luck_chance > 0.0:
		Events.enemy_died.connect(_on_enemy_died_quest)


func _on_enemy_died_quest(_id: int, at: Vector3, _name: String, _flags: int) -> void:
	quest_on_kill(at)


## AchievementTracker.OnEnemyDied, het Luck Tome-deel [B]. roll < 0: een nieuwe worp; anders die waarde (tests).
## Geeft het neergezette object, of null.
func quest_on_kill(at: Vector3, roll := -1.0) -> Node3D:
	if _luck_chance <= 0.0 or Run.quest_luck_spawned or not Run.in_run:
		return null
	var r := randf() if roll < 0.0 else roll
	if r > _luck_chance:
		return null
	Run.quest_luck_spawned = true
	_luck_chance = 0.0
	if Events.enemy_died.is_connected(_on_enemy_died_quest):
		Events.enemy_died.disconnect(_on_enemy_died_quest)
	return spawn_quest(QUEST_LUCK, ray_to_ground(at))


## AchievementTracker.OnInteracted met een gebroken InteractableTumbleWeed (success) [B]: Katana op stage 1, Shotgun op
## stage 2. Voor de Desert-map (Forest heeft geen tumbleweeds). roll zoals bij quest_on_kill.
func tumbleweed_broken(at: Vector3, roll := -1.0) -> Node3D:
	if not Run.in_run or _bench or not QUEST_TUMBLEWEED.has(Run.stage_index):
		return null
	var q: Array = QUEST_TUMBLEWEED[Run.stage_index]
	if Progress.has_achievement(str(q[1])):
		return null
	var r := randf() if roll < 0.0 else roll
	if r > float(Progress.achievement_data(str(q[1])).get("targetValue", 0)) / 100.0:
		return null
	return spawn_quest(str(q[0]), ray_to_ground(at))


## EffectManager.TrySpawn*Quest [B]: staat er deze stage nog een (spawnedXObject), dan niets; anders de prefab uit het veld
## van EffectManager op ground + 2 m, met de draaiing en schaal van de prefab. Onder Interactables, zonder obstakel (de
## kaart is klaar) en met stille triggers zoals bij het bouwen (quiet_unused_areas).
func spawn_quest(field: String, ground: Vector3) -> Node3D:
	var have: Variant = _quests.get(field)
	if have is Node and is_instance_valid(have) and not (have as Node).is_queued_for_deletion():
		return null
	var ref: String = Data.component("EffectManager", "Managers").get(field, "")
	if ref == "" or placer == null:
		return null
	var pos := ground + Vector3.UP * QUEST_LIFT
	var xf := UM.make_xform(ObjectPlacer.prefab_rotation(ref), ObjectPlacer.prefab_scale(ref), pos)
	var inst := placer.spawn(ref, xf, _nodes.get("Interactables", self), false)
	if inst:
		quiet_unused_areas(inst)
		_quests[field] = inst
		stats["quest_" + field] = int(stats.get("quest_" + field, 0)) + 1
	return inst


## RaycastUtility.RayToGround(pos, 9999) [B]: een straal recht omlaag op whatIsGround; mist hij, dan pos zelf. Het origineel
## begint in het midden van de vijand; de namaak krijgt de voeten en begint 1 m hoger [A].
func ray_to_ground(at: Vector3) -> Vector3:
	if not is_inside_tree():
		return at
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP, at + Vector3.DOWN * 9999.0, QUEST_RAY_MASK)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return at
	return hit["position"]


## GrassChunkManager.Set(StageData.grassMaterial, grassPerChunk) als grassMaterial bestaat en grassPerChunk > 0.
func _setup_grass() -> void:
	var gref: String = str(stage_data.get("grassMaterial", ""))
	var per_chunk := int(stage_data.get("grassPerChunk", 0))
	if gref == "" or gref == "<null>" or per_chunk <= 0:
		return
	var comp := Data.component("GrassChunkManager", "GrassRenderer @12618")
	var mesh_path := Data.asset(comp.get("grassMesh", "Mesh:GrassQuads@sharedassets1.assets#1894"))
	var mesh := load(mesh_path) as Mesh if mesh_path != "" else null
	if mesh == null:
		return
	var base := _material(gref)
	var mat := ShaderMaterial.new()
	mat.shader = GRASS_SHADER
	if base is ShaderMaterial:
		mat.set_shader_parameter("albedo_tex", (base as ShaderMaterial).get_shader_parameter("albedo_tex"))
	var cols: Array = GRASS_COLORS.get(Data.ref_source(gref), [])
	if cols.size() == 2:
		mat.set_shader_parameter("top_color", cols[0])
		mat.set_shader_parameter("bottom_color", cols[1])
	_grass = Node3D.new()
	_grass.set_script(GrassChunks)
	_grass.name = "Grass"
	add_child(_grass)
	_grass.setup(grid, mesh, mat, per_chunk, rng.randi())


## Volgt het gras een andere node dan de speler (bv. de testcamera).
func set_grass_target(node: Node3D) -> void:
	if _grass:
		_grass.target = node


## [A] Zet monitoring uit voor elke Area3D onder root waar geen signaal aan hangt. De converter schrijft elke Unity-trigger
## met monitoring = true (scripts/mb_godot_export.py); Jolt volgt dan van elke trigger de overlappen, ook als niets
## luistert. Forest: ~430 stuks, de Jolt-stap per tik wordt er ~45 % goedkoper van [M-pc: 0,50 -> 0,29 ms per beeld].
## Aan blijft: elke Area3D met een verbonden body_/area_-signaal (jump_pad.gd en ladder.gd koppelen in setup(), dus
## vóór dit punt). monitorable blijft aan: rayen en vormvragen met collide_with_areas (camera_fade.gd, rails in
## player.gd) vinden een trigger ook zonder monitoring. [B] Geen script gebruikt get_overlapping_*, overlaps_* of
## monitoring. Wie later een signaal op een trigger van de map koppelt, zet daar zelf monitoring = true.
## Terug: Vector2i(uit, aan) na afloop.
static func quiet_unused_areas(root: Node) -> Vector2i:
	var quiet := 0
	var on := 0
	for n in root.find_children("*", "Area3D", true, false):
		var a := n as Area3D
		var used := false
		for sig in AREA_SIGNALS:
			if not a.get_signal_connection_list(sig).is_empty():
				used = true
				break
		if not used:
			a.monitoring = false
		if a.monitoring:
			on += 1
		else:
			quiet += 1
	return Vector2i(quiet, on)


# ================================================================ hulp

@warning_ignore("integer_division")
func _cell_of_index(k: int) -> Vector2i:
	return Vector2i(k / grid.n, k % grid.n)


func _material(ref: Variant) -> Material:
	var path := Data.asset(ref)
	if path == "" or not ResourceLoader.exists(path):
		return null
	return load(path) as Material


## ChallengesTracker.HasChallengeModifier(internalName) voor de challenge van de run.
func _has_challenge_modifier(internal_name: String) -> bool:
	if Run.challenge == "":
		return false
	var ch := Data.so("ChallengeData", Run.challenge)
	for mref in ch.get("challengeModifiers", []):
		if str(Data.ref(mref).get("internalName", "")) == internal_name:
			return true
	return false


## Aantal stacks van een item in de inventaris van de run (Beacon, Pumpkin). [A] De vorm van
## Run.inventory.items is van het voortgang-onderdeel; hier wordt een paar vormen geprobeerd.
func _item_amount(item_name: String) -> int:
	var inv: Object = Run.inventory
	if inv == null:
		return 0
	for m in ["item_amount", "get_item_amount", "item_count", "get_item_count"]:
		if inv.has_method(m):
			return int(inv.call(m, item_name))
	var items: Variant = inv.get("items")
	if items is Dictionary:
		var v: Variant = (items as Dictionary).get(item_name, 0)
		if v is int or v is float:
			return int(v)
		if v is Dictionary:
			return int((v as Dictionary).get("amount", (v as Dictionary).get("count", 1)))
		if v is Object and v.get("amount") != null:
			return int(v.get("amount"))
		return 1 if v != null and v != 0 else 0
	if items is Array:
		var c := 0
		for e in items:
			if (e is String and e == item_name) or (e is Dictionary and (e as Dictionary).get("id", "") == item_name):
				c += 1
		return c
	return 0


## Zaad van de kaart uit de Bench (autoload BenchGate, eigen toevoeging), of -1: dan zoals altijd een nieuw zaad.
static func _bench_seed() -> int:
	var ml := Engine.get_main_loop()
	var gate: Node = (ml as SceneTree).root.get_node_or_null("BenchGate") if ml is SceneTree else null
	return int(gate.call("seed_for_map")) if gate != null and gate.has_method("seed_for_map") else -1
