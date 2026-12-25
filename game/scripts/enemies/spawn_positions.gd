extends RefCounted
## Waar vijanden verschijnen (doc 2 §2.6; SpawnPositions.c en MyPlayer.UpdateSpawnDirectionBias / GetSpawnDirectionBias).
## In plaats van de raycasts van het origineel (laag Ground+Object, 9999 omlaag) vraagt dit de kaart:
## map.ground_height(x, z) (NAN = buiten de kaart). Een kaart die objecten kan melden mag
## spawn_blocked(Vector3) -> bool hebben; op Tiles-kaarten wijst het origineel een poging op een Object af.

const INVALID_POS := Vector3(69.69, 69.69, 69.69)   # SpawnPositions cctor [B]
const DEFAULT_TELEPORT_TIME := 0.75                   # Enemy.defaultTeleportTime: middelpunt = speler + v × 0,75 [B]
const MAX_VECTOR_SIZE := 4.0                          # MyPlayer ctor maxVectorSize [B]

var manager: Node = null
var rng: RandomNumberGenerator = null       # EnemyManager.enemy_rng: het eigen toeval van de vijanden (19-10)
## MyPlayer.averageMovingDirection, bijgehouden per vaste stap (UpdateSpawnDirectionBias)
var average_moving_direction := Vector3.ZERO
var _bounds_time := -1.0
var _min_x := -9999.0
var _max_x := 9999.0
var _min_z := -9999.0
var _max_z := 9999.0


func _init(p_manager: Node) -> void:
	manager = p_manager
	rng = p_manager.enemy_rng


## MyPlayer.UpdateSpawnDirectionBias (elke vaste stap): snelheid < 4 → gem × 0,98; anders gem += XZ(v.normalized) × 0,04,
## lengte begrensd op 4 [B].
func update_bias(player_velocity: Vector3) -> void:
	if player_velocity.length() < 4.0:
		average_moving_direction = average_moving_direction.lerp(Vector3.ZERO, 0.02)
	else:
		var n := player_velocity.normalized() * 0.04
		average_moving_direction += Vector3(n.x, 0.0, n.z)
		if average_moving_direction.length() > MAX_VECTOR_SIZE:
			average_moving_direction = average_moving_direction.normalized() * MAX_VECTOR_SIZE


## MyPlayer.GetSpawnDirectionBias: 0 bij lengte ≤ 1, anders clamp((lengte − 1) / (4 − 1), 0, 0,4) [B]
func get_bias() -> float:
	var l := average_moving_direction.length()
	if l <= 1.0:
		return 0.0
	return clampf((l - 1.0) / (MAX_VECTOR_SIZE - 1.0), 0.0, 0.4)


## GetSpawnDistances: min 20 f, max 40 f, f = clamp(runTimer/60 × 0,04 + 1, 1, 2) [B]
static func spawn_distances() -> Vector2:
	var f := clampf(MyTime.run_timer / 60.0 * 0.04 + 1.0, 1.0, 2.0)
	return Vector2(20.0 * f, 40.0 * f)


## SampleBiasedDirection [B]: bias 0 → willekeurig op de eenheidsbol; anders t = clamp01(U^(10 bias)), z = 1 − 2t,
## w = U(0, 2π), v = (√(1−z²) cos w, √(1−z²) sin w, z), gedraaid van +Z naar de looprichting; dan XZ genormaliseerd.
func sample_direction(bias: float) -> Vector3:
	var v: Vector3
	if bias <= 0.0:
		v = _random_on_sphere(rng)
	else:
		var t := clampf(pow(rng.randf(), 10.0 * bias), 0.0, 1.0)
		var z := 1.0 - 2.0 * t
		var w := rng.randf_range(0.0, TAU)
		var r := sqrt(maxf(0.0, 1.0 - z * z))
		v = Vector3(r * cos(w), r * sin(w), z)
		var dir := Vector3(average_moving_direction.x, 0.0, average_moving_direction.z)
		if dir.length_squared() < 1e-8:
			var a := rng.randf_range(0.0, TAU)
			dir = Vector3(cos(a), 0.0, sin(a))
		dir = dir.normalized()
		# FromToRotation((0,0,1), dir): een draaiing om Y (dir ligt in het XZ-vlak)
		var q := Quaternion(Vector3(0, 0, 1), dir)
		v = (q * v).normalized()
	var xz := Vector3(v.x, 0.0, v.z)
	if xz.length_squared() < 1e-8:
		var a2 := rng.randf_range(0.0, TAU)
		xz = Vector3(cos(a2), 0.0, sin(a2))
	return xz.normalized()


static func _random_on_sphere(p_rng: RandomNumberGenerator) -> Vector3:
	var z := p_rng.randf_range(-1.0, 1.0)
	var a := p_rng.randf_range(0.0, TAU)
	var r := sqrt(maxf(0.0, 1.0 - z * z))
	return Vector3(r * cos(a), r * sin(a), z)


## FindBounds [B]: x in [onder.x + 2, boven.x − 2], maar nooit zo dat ±25 rond de speler wegvalt; elke 0,1 s.
func _find_bounds(player_pos: Vector3) -> void:
	if MyTime.time < _bounds_time + 0.1 and _bounds_time >= 0.0:
		return
	_bounds_time = MyTime.time
	var b: AABB = manager.map_bounds()
	if b.size == Vector3.ZERO:
		_min_x = -9999.0
		_max_x = 9999.0
		_min_z = -9999.0
		_max_z = 9999.0
		return
	var lo := b.position
	var hi := b.end
	_max_x = maxf(hi.x - 2.0, player_pos.x - 25.0)
	_min_x = minf(lo.x + 2.0, player_pos.x + 25.0)
	_max_z = maxf(hi.z - 2.0, player_pos.z - 25.0)
	_min_z = minf(lo.z + 2.0, player_pos.z + 25.0)


## GetEnemySpawnPositionBiased(enemyData, bias, attempts, maxDistance) [B]: middelpunt = speler + v × 0,75;
## afstand Random(min, max) (beide begrensd op maxDistance); de eerste geldige poging wint, anders INVALID_POS.
func get_spawn_position_biased(bias: float, attempts: int = 50, max_distance: float = 3.4028235e38) -> Vector3:
	var p: Node = manager.player_node()
	if p == null:
		return INVALID_POS
	var ppos: Vector3 = manager.player_center()
	var center: Vector3 = ppos + manager.player_velocity() * DEFAULT_TELEPORT_TIME
	var dists := spawn_distances()
	var mn := minf(dists.x, max_distance)
	var mx := minf(dists.y, max_distance)
	_find_bounds(ppos)
	for _i in attempts:
		var dir := sample_direction(bias)
		var d := rng.randf_range(mn, mx)
		var x := clampf(center.x + dir.x * d, _min_x, _max_x)
		var z := clampf(center.z + dir.z * d, _min_z, _max_z)
		var g: float = manager.ground_at(x, z)
		if is_nan(g):
			continue
		var pt := Vector3(x, g, z)
		if manager.spawn_blocked(pt):
			continue
		return pt
	return INVALID_POS


## GetEnemySpawnPosition(enemyData, attempts, useDirectionBias, maxDistance)
func get_spawn_position(attempts: int = 50, use_bias: bool = true, max_distance: float = 3.4028235e38) -> Vector3:
	return get_spawn_position_biased(get_bias() if use_bias else 0.0, attempts, max_distance)


## GetEnemySpawnPositionAroundPoint(pos, min, max, attempts) [A]: willekeurige richting in XZ en afstand in [min, max].
func get_spawn_position_around(pos: Vector3, min_r: float, max_r: float, attempts: int = 50) -> Vector3:
	for _i in attempts:
		var a := rng.randf_range(0.0, TAU)
		var d := rng.randf_range(min_r, max_r)
		var x := pos.x + cos(a) * d
		var z := pos.z + sin(a) * d
		var g: float = manager.ground_at(x, z)
		if is_nan(g):
			continue
		return Vector3(x, g, z)
	return INVALID_POS


static func is_invalid(p: Vector3) -> bool:
	return p.distance_squared_to(INVALID_POS) < 1e-6
