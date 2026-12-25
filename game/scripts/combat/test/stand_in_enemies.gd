extends Node
## Stand-in EnemyManager voor de wapentest (dezelfde API als CONTRACTS.md "Vijanden -> anderen").
## Eenvoudige vijanden die naar de speler lopen; geen echte AI, alleen om de wapens te zien en te meten.

var _next_id := 0
var enemies: Dictionary = {}     # id -> {pos, hp, max_hp, radius, flags, name, node, kb, debuffs}
# combat.gd enemy_closest_point leest de platte velden van EnemyManager per slot; hier is het slot het id (sleutel)
var pos: Dictionary = {}         # id -> plek (voeten)
var cc_y: Dictionary = {}        # id -> hoogte van het capsulemidden boven de voeten
var radius: Dictionary = {}
var height: Dictionary = {}
var speed := 4.0
var hp_scale := 1.0
var total_damage := 0.0
var hits := 0
var _mesh: CapsuleMesh = null
var _mat: StandardMaterial3D = null
var _mat_elite: StandardMaterial3D = null


func _ready() -> void:
	_mesh = CapsuleMesh.new()
	_mesh.radius = 0.6
	_mesh.height = 2.0
	_mat = StandardMaterial3D.new()
	_mat.albedo_color = Color(0.75, 0.2, 0.2)
	_mat_elite = StandardMaterial3D.new()
	_mat_elite.albedo_color = Color(0.9, 0.7, 0.1)


func spawn(enemy_data_name: String, position: Vector3, flags: int = 0) -> int:
	var id := _next_id
	_next_id += 1
	var ed := Data.so("EnemyData", enemy_data_name)
	var mhp := float(ed.get("hp", 20.0)) * hp_scale * (2.0 if flags & 1 else 1.0)
	var mi := MeshInstance3D.new()
	mi.mesh = _mesh
	mi.material_override = _mat_elite if flags & 1 else _mat
	add_child(mi)
	mi.global_position = position + Vector3.UP * 1.0
	enemies[id] = {"pos": position, "hp": mhp, "max_hp": mhp, "radius": 0.6, "flags": flags, "name": enemy_data_name,
		"node": mi, "kb": Vector3.ZERO, "debuffs": {}}
	pos[id] = position
	cc_y[id] = 1.0
	radius[id] = 0.6
	height[id] = 2.0
	return id


## EnemyManager.id_to_slot_any: het slot van dit id, of -1 (hier is het slot het id zelf).
func id_to_slot_any(id: int) -> int:
	return id if enemies.has(id) else -1


func alive_count() -> int:
	return enemies.size()


func is_alive(id: int) -> bool:
	return enemies.has(id) and float(enemies[id]["hp"]) > 0.0


func get_position(id: int) -> Vector3:
	return enemies[id]["pos"] if enemies.has(id) else Vector3.ZERO


func get_radius(id: int) -> float:
	return float(enemies[id]["radius"]) if enemies.has(id) else 0.5


func get_flags(id: int) -> int:
	return int(enemies[id]["flags"]) if enemies.has(id) else 0


func get_data_name(id: int) -> String:
	return String(enemies[id]["name"]) if enemies.has(id) else ""


func get_hp(id: int) -> float:
	return float(enemies[id]["hp"]) if enemies.has(id) else 0.0


func get_max_hp(id: int) -> float:
	return float(enemies[id]["max_hp"]) if enemies.has(id) else 1.0


func query_sphere(center: Vector3, radius: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	var r2 := radius * radius
	for id in enemies:
		if (enemies[id]["pos"] as Vector3).distance_squared_to(center) <= r2:
			out.append(id)
	return out


func nearest(p: Vector3, max_dist: float, exclude: PackedInt32Array = PackedInt32Array()) -> int:
	var best := -1
	var bd := max_dist * max_dist
	for id in enemies:
		if id in exclude:
			continue
		var d := (enemies[id]["pos"] as Vector3).distance_squared_to(p)
		if d < bd:
			bd = d
			best = id
	return best


## Enemy.Damage: elite-factor (als de wapen-kant hem nog niet toepaste), dan HP eraf [B] doc 1 §5.1.
func damage(id: int, dc: Dictionary) -> float:
	if not is_alive(id):
		return 0.0
	var e: Dictionary = enemies[id]
	var d := float(dc.get("damage", 0.0))
	if (int(e["flags"]) & 1) and not dc.get("elite_applied", false):
		d *= PlayerStats.get_stat("EliteDamageMultiplier")
	d = minf(d, float(e["hp"]))
	e["hp"] = float(e["hp"]) - d
	total_damage += d
	hits += 1
	Events.enemy_damaged.emit(id, d, bool(dc.get("is_crit", false)))
	if float(e["hp"]) <= 0.0:
		var at: Vector3 = e["pos"]
		(e["node"] as Node3D).queue_free()
		enemies.erase(id)
		pos.erase(id)
		cc_y.erase(id)
		radius.erase(id)
		height.erase(id)
		Events.enemy_died.emit(id, at, String(e["name"]), int(e["flags"]))
	return d


## EnemyMovementRb.Knockback [B] doc 6 §5.3: duw = clamp((kracht + 1) − res; 0; 5); kb += 10 × duw × richting.
func knockback(id: int, impulse: Vector3) -> void:
	if not is_alive(id):
		return
	var f := impulse.length()
	var push := clampf(f + 1.0, 0.0, 5.0)
	var dir := Vector3(impulse.x, 0, impulse.z).normalized()
	enemies[id]["kb"] = (enemies[id]["kb"] as Vector3) + dir * 10.0 * push


func apply_debuff(id: int, debuff: String, params: Dictionary) -> void:
	if not is_alive(id):
		return
	enemies[id]["debuffs"][debuff] = MyTime.time + float(params.get("duration", 3.0))


func _physics_process(dt: float) -> void:
	if MyTime.paused:
		return
	var p: Node3D = Run.stage.player if Run.stage else null
	if p == null:
		return
	var target := p.global_position
	for id in enemies:
		var e: Dictionary = enemies[id]
		var at: Vector3 = e["pos"]
		var to := target - at
		to.y = 0.0
		var v := Vector3.ZERO
		var stunned := float(e["debuffs"].get("Stun", 0.0)) > MyTime.time
		if to.length() > 1.6 and not stunned:
			v = to.normalized() * speed * (0.3 if float(e["debuffs"].get("Freeze", 0.0)) > MyTime.time else 1.0)
		var kb: Vector3 = e["kb"]
		at += (v + kb) * dt
		kb = kb.lerp(Vector3.ZERO, clampf(dt * 2.5, 0.0, 1.0))
		if kb.length() < 1.0:
			kb = Vector3.ZERO
		e["kb"] = kb
		e["pos"] = at
		pos[id] = at
		(e["node"] as Node3D).global_position = at + Vector3.UP * 1.0
