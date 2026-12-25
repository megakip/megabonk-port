class_name HitBatcher
extends Node
## Vijanden die in dezelfde tick door meer projectielen van één soort geraakt worden krijgen één klap × aantal
## (numTimesEnemiesHitThisTick + TryPopDamage in LateUpdate) [B] ProjectileAxe, ProjectileBanana, Firefield.

const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys]

var hits: Dictionary = {}     # id -> [aantal, wapen, item-schade, bron, element] (de eerste bron van deze tick telt)


static func get_for(key: String) -> HitBatcher:
	var r := CombatFx.root()
	if r == null:
		return null
	var n := r.get_node_or_null(key) as HitBatcher
	if n == null:
		n = HitBatcher.new()
		n.name = key
		n.process_physics_priority = 50      # na de projectielen (LateUpdate)
		r.add_child(n)
	return n


func add(id: int, w: WeaponBase) -> void:
	var e: Array = hits.get(id, [0, w, 0.0, "", ""])
	e[0] += 1
	hits[id] = e


## Zonder wapen (Firefield van het item Dragonfire): schade × aantal, een eigen container met proc 0 [B] Firefield.TryPopDamage.
func add_item(id: int, damage: float, source: String, element: String) -> void:
	var e: Array = hits.get(id, [0, null, damage, source, element])
	e[0] += 1
	hits[id] = e


func _physics_process(_d: float) -> void:
	if hits.is_empty() or MyTime.paused:
		return
	var pk := PERF_LOG.sys_in(PERF_LOG.S_DMG) if PERF_LOG.sys_on else -9   # [perf sys] meetpunt (24-10): gebundelde treffers
	var pc := Combat.player_center()
	var h := hits
	hits = {}
	for id in h:
		if not Combat.alive(id):
			continue
		if h[id][1] == null:
			Combat.damage_raw(id, float(h[id][2]) * float(h[id][0]), str(h[id][3]), 0.0, str(h[id][4]))
			continue
		var dc := WeaponUtility.weapon_damage_container(h[id][1], id, (Combat.enemy_pos(id) - pc) * Vector3(1, 0, 1), float(h[id][0]))
		Combat.deal(id, dc)
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]
