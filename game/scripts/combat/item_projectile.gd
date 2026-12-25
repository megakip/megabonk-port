class_name ItemProjectile
extends Node3D
## Zoekende projectielen van items (ItemProjectile.c, Rocket.c, ItemProjectileOrb.c): spoken (Ghost, Bob (Dead)),
## zielen (Soul Harvester), energiebollen (Energy Core), raketten (Slutty Cannon).
## p = {"position", "damage", "raw" (schade zonder crit/DamageMultiplier), "proc", "source", "life", "speed" (per tick),
##      "search" (straal), "retarget" (s), "random_target", "color", "explode" (straal of 0), "fx_explode" (alleen beeld),
##      "hits" (aantal, standaard 1)}

static var _count: Dictionary = {}     # source -> aantal levend (pools: spoken 180, zielen 100)

var p: Dictionary = {}
var target := -1
var until := 0.0
var next_search := 0.0
var hits_left := 1
var vel := Vector3.ZERO
var hit_cd: Dictionary = {}


static func spawn(params: Dictionary, max_alive := 200) -> ItemProjectile:
	var src: String = params.get("source", "")
	if int(_count.get(src, 0)) >= max_alive:
		return null
	var root := CombatFx.root()
	if root == null:
		return null
	var n := ItemProjectile.new()
	n.p = params
	root.add_child(n)
	n.global_position = params.get("position", Combat.player_center())
	_count[src] = int(_count.get(src, 0)) + 1
	return n


## Het prefab van het origineel per bron (PoolManager: ghost, angrySoul, orb, rocket) [B] data/_components/PoolManager.
const FX_FIELD := {"Ghost": "ghost", "BobDead": "ghost", "SoulHarvester": "angrySoul", "EnergyCore": "orb",
	"SluttyCannon": "rocket"}
var fx: Node3D = null
## B4 (24-10): PoolManager-velden één keer opzoeken (speldata, vast; eerder per projectiel en per treffer Data.component +
## _safe), en de opts voor pool_full per bron.
static var _pool_ref: Dictionary = {}         # veld -> ProjectileBase.pool_fx(veld)
static var _full_opts: Dictionary = {}        # bron -> {"hit_source": bron}


static func _pool(field: String) -> String:
	var r: Variant = _pool_ref.get(field)
	if r == null:
		r = ProjectileBase.pool_fx(field)
		_pool_ref[field] = r
	return r


func _ready() -> void:
	until = MyTime.time + float(p.get("life", 3.0))
	hits_left = int(p.get("hits", 1))
	var col: Color = p.get("color", Color(0.8, 0.9, 1.0))
	var field: String = FX_FIELD.get(str(p.get("source", "")), "")
	var ref := _pool(field) if field != "" else ""
	if ref != "" and UnityFx.has_fx(ref):
		fx = UnityFx.attach(ref, self)
		if fx:
			return
	add_child(CombatFx.sprite(col, float(p.get("size", 0.9))))
	add_child(CombatFx.trail(col, 0.5, 16, 0.3))
	vel = Vector3(randf_range(-1, 1), 1.0, randf_range(-1, 1)).normalized()


func _exit_tree() -> void:
	var src: String = p.get("source", "")
	_count[src] = maxi(int(_count.get(src, 1)) - 1, 0)


func _find() -> void:
	var near := Combat.enemies_in_radius(global_position, float(p.get("search", 25.0)))
	target = -1
	if near.is_empty():
		return
	if p.get("random_target", false):
		target = near[randi() % near.size()]
	else:
		var em := Combat.enemies()
		var best := INF
		for e in near:
			var d := global_position.distance_squared_to(em.get_position(e))
			if d < best:
				best = d
				target = e


func _physics_process(_d: float) -> void:
	if MyTime.paused:
		return
	if MyTime.time >= until:
		_end()
		return
	if MyTime.time >= next_search or not Combat.alive(target):
		if MyTime.time >= next_search or target >= 0:
			next_search = MyTime.time + float(p.get("retarget", 0.5))
			_find()
	# PE2 (Switch-test 7, golf 3): "speed" en de bocht (lerp 0,2) gelden per 50 Hz-tik; bij een andere tik (MyTime.tick_k, 30 Hz)
	# de afstand x tick_k en tick_k keer de bocht. Op 50 Hz (tick_k 1,0) precies zoals eerst.
	var tk := ProjectileBase.tq()
	var spd := float(p.get("speed", 0.5)) * tk
	if target >= 0 and Combat.alive(target):
		var to := Combat.enemy_center(target) - global_position
		vel = vel.lerp(to.normalized(), 0.2 if tk == 1.0 else 1.0 - pow(0.8, tk)).normalized()
		if to.length() <= spd + 0.6 + float(Combat.enemies().get_radius(target)):
			_hit(target)
			return
	global_position += vel * spd


func _hit(id: int) -> void:
	if hit_cd.has(id):
		return
	var dmg := float(p.get("damage", 1.0))
	var src: String = p.get("source", "Item")
	var proc := float(p.get("proc", 1.0))
	var ex := float(p.get("explode", 0.0))
	var ids := Combat.overlap(global_position, ex) if ex > 0.0 else PackedInt32Array([id])
	for e in ids:
		if p.get("raw", false):
			Combat.damage_raw(e, dmg, src, proc)
		else:
			Combat.damage_other(e, dmg, src, proc)
	var fx_ex := float(p.get("fx_explode", ex))      # alleen beeld (b.v. de raket van Slutty Cannon)
	if fx_ex > 0.0:
		# Rocket: explosionPool = PoolManager.explosionFx (RocketExplosion) [B]
		if ProjectileBase.spawn_pool_fx("explosionFx", global_position) == null:
			CombatFx.explosion(global_position, fx_ex, p.get("color", Color(1, 0.5, 0.2)), 0.3)
	elif fx != null:
		# treffer: PoolManager.defaultHitPrefab (GeneralProjectileHit) [A]; bron = damageSource (ItemProjectile.c:1204
		# EnemyHitEffect(.., damageSource, ..)) [B]: treffer-pool per bron, 20; vol = niets (spawn null)
		var hr := _pool("defaultHitPrefab")
		if hr != "" and UnityFx.has_fx(hr):
			# B4: eerst pool_full (zelfde regel als spawn: vol = niets, ook geen klank), dan pas opts en Transform3D bouwen
			var fo: Variant = _full_opts.get(src)
			if fo == null:
				fo = {"hit_source": src}
				_full_opts[src] = fo
			if not UnityFx.pool_full(hr, fo):
				UnityFx.spawn(hr, Transform3D(Basis(), global_position), null, {"timeout": 0.3, "hit_source": src})
	else:
		CombatFx.hit(global_position, p.get("color", Color(1, 1, 1)))
	hit_cd[id] = true
	hits_left -= 1
	if hits_left <= 0:
		_end()
	else:
		target = -1


func _end() -> void:
	set_physics_process(false)
	if is_instance_valid(fx):
		fx.release()
		fx = null
	queue_free()
