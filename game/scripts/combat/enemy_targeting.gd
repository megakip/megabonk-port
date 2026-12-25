class_name EnemyTargeting
## Doelwit kiezen (EnemyTargeting.c: GetEnemy, GetSmartEnemy, GetClosestEnemy, GetRandomEnemy; doc 1 §4.3).
## - projectiel 0 krijgt de doelkeuze van de instelling enemy_targeting_mode (0 SmartAim, standaard; 1 ClosestEnemy);
##   index i >= 1 is willekeurig als floor((i + 1) × r) > floor(i × r) met r = random_enemy_targeting (standaard 0,75,
##   r >= 1: altijd, r <= 0: nooit) [B] GetEnemy leest beide elke keer uit SaveManager.config.cfGameSettings.
## - smart-score: 0,2 × max(0; vooruit·richting) + 1/(afstand + 1) + 2 (dichter dan 6 m en dot < 0,2) + 0,5 (baas) [B].
## - useVision: geen Ground/Object (masker 4352) tussen positie en vijand [B].
## - de lijst komt uit Combat.scan, met de gedeelde scan-cache (2 m, 0,04 s, bereik ±1) [B].
## B3 (24-10, Switch-test 5): kandidaten (ids, middens, baas-vlag) één keer per lijst en tik in packed arrays, en één
## hergebruikt straal-object voor visible(). smart en closest rekenen daaruit met dezelfde score in dezelfde volgorde;
## random trekt randi() op dezelfde plek. Dezelfde vraag in dezelfde tik (een Bow-salvo: idx 0, 4 en 8 vanaf dezelfde plek)
## geeft het onthouden antwoord.

const RANDOM_TARGETING := 0.75       # [B] standaard van CFGameSettings.random_enemy_targeting (nu uit Settings)
const TARGETING_MODE := 0            # [B] standaard van CFGameSettings.enemy_targeting_mode (nu uit Settings)
const VISION_MASK := (1 << 8) | (1 << 12)   # Unity-lagen Ground 8 + Object 12 = 4352


## De instellingen (Game > Random Enemy Targeting, Enemy Targeting Mode) [B]; zonder autoload de standaard.
static func random_targeting() -> float:
	return Settings.random_enemy_targeting() if Settings else RANDOM_TARGETING


static func targeting_mode() -> int:
	return Settings.enemy_targeting_mode() if Settings else TARGETING_MODE


## GetEnemy: Mathf.Clamp01(random_enemy_targeting) [B].
static func should_pick_random(idx: int) -> bool:
	var r := clampf(random_targeting(), 0.0, 1.0)
	if idx < 1:
		return false
	if r >= 1.0:
		return true
	return r > 0.0 and floorf((idx + 1) * r) > floorf(idx * r)


## GetEnemy(pos, range, idx, useVision, except): vijand-id of -1.
static func get_enemy(pos: Vector3, rng: float, idx: int, use_vision: bool, except_id := -1) -> int:
	var em := Combat.enemies()
	if em == null or rng <= 0.0:
		return -1
	# R2 (Switch-test 6, Rust-kern versie 5): smart en closest in de kern (Combat.scan met de cache, dezelfde score, de
	# eerste zichtbare met de beste score); willekeurig blijft hier (randi()). should_pick_random en targeting_mode lezen
	# alleen de instellingen, player_forward geeft hier steeds dezelfde richting: de volgorde maakt niets uit.
	var rc: Object = Combat._rsc
	if rc != null and em == Combat._rsc_em and not should_pick_random(idx):
		var mode := targeting_mode()
		var fwd := Combat.player_forward() if mode == 0 else Vector3.ZERO
		var r: int
		if Combat._rpc > 0:
			r = _rpc_pick(em, rc, pos, rng, mode, use_vision, except_id, fwd)
		else:
			r = rc.pick(pos, rng, MyTime.time, mode, use_vision, except_id, fwd)
		if r != -2:
			return r
	var ids: PackedInt32Array = Combat.scan(pos, rng)       # GetEnemiesInRadius met de gedeelde scan-cache [B]
	if ids.is_empty():
		return -1
	if should_pick_random(idx):
		# een willekeurige stopt meestal bij de eerste: alleen een al gebouwde kandidatenlijst gebruiken
		if _cand_valid(em, ids):
			return _random_k(pos, use_vision, except_id)
		return random_enemy(em, ids, pos, use_vision, except_id)
	# GetEnemy / GetTargetedEnemy: enemy_targeting_mode 0 = GetSmartEnemy, anders GetClosestEnemy [B]
	var k := _cand_build(em, ids)
	if targeting_mode() == 0:
		return _smart_k(pos, use_vision, except_id) if k else smart_enemy(em, ids, pos, use_vision, except_id)
	return _closest_k(pos, use_vision, except_id) if k else closest_enemy(em, ids, pos, use_vision, except_id)


## B3: één straal-object (from/to opnieuw gezet; masker, hit_from_inside false en de rest blijven) en de ruimte per tik.
static var _ray: PhysicsRayQueryParameters3D = null
static var _sp: PhysicsDirectSpaceState3D = null
static var _sp_root := 0
static var _sp_pf := -1

static func visible(pos: Vector3, target: Vector3) -> bool:
	var space := _space()
	if space == null:
		return true
	if _ray == null:
		_ray = PhysicsRayQueryParameters3D.create(pos, target, VISION_MASK)
		_ray.hit_from_inside = false
	else:
		_ray.from = pos
		_ray.to = target
	return space.intersect_ray(_ray).is_empty()


static func _space() -> PhysicsDirectSpaceState3D:
	var r := CombatFx.root()
	if not (r is Node3D):
		return null
	var pf := Engine.get_physics_frames()
	if r.get_instance_id() == _sp_root and pf == _sp_pf and _sp != null:
		return _sp
	_sp = (r as Node3D).get_world_3d().direct_space_state
	_sp_root = r.get_instance_id()
	_sp_pf = pf
	return _sp


# ------------------------------------------------------------------------------------------------ kandidaten (B3)
## Geldig zolang (1) Combat.scan dezelfde ids in dezelfde volgorde gaf (vergeleken als PackedInt32Array, in C++), (2) het
## dezelfde natuurkundestap is en (3) de EnemyManager in die tijd niet tikte (_prof_ticks): de posities veranderen alleen in
## zijn tik (en in zijn _process: daarom alleen binnen de natuurkundestap). Elk id uit Combat.scan leeft op dat moment (een echte
## zoekopdracht geeft alleen levende, het cache-pad filtert), dus geen is_alive per kandidaat. De stand-in van test_combat
## (geen _prof_ticks) of een aanroep buiten de tik: de gewone weg hieronder.
static var _k_pf := -1
static var _k_ticks := -1
static var _k_build := 0                       # +1 per opbouw (het onthouden antwoord hoort bij één opbouw)
static var _k_ids := PackedInt32Array()
static var _k_pos := PackedVector3Array()      # em.get_position(id) = Combat.enemy_center(id)
static var _k_boss := PackedByteArray()        # (get_flags & 54) != 0 (AnyBoss)
static var _k_em := 0
static var _k_em_ok := false
# het onthouden antwoord van smart (0) of closest (1)
static var _m_kind := -1
static var _m_build := -1
static var _m_pos := Vector3.ZERO
static var _m_fwd := Vector3.ZERO
static var _m_vis := false
static var _m_except := -2
static var _m_res := -1


static func _cand_ok(em: Node) -> bool:
	var iid := em.get_instance_id()
	if iid != _k_em:
		_k_em = iid
		_k_em_ok = "_prof_ticks" in em and "_rs_gen" in em
		_k_pf = -1
	return _k_em_ok and Engine.is_in_physics_frame()


static func _cand_valid(em: Node, ids: PackedInt32Array) -> bool:
	return _cand_ok(em) and Engine.get_physics_frames() == _k_pf and int(em._prof_ticks) == _k_ticks and ids == _k_ids


static func _cand_build(em: Node, ids: PackedInt32Array) -> bool:
	if not _cand_ok(em):
		return false
	var pf := Engine.get_physics_frames()
	var tk: int = em._prof_ticks
	if pf == _k_pf and tk == _k_ticks and ids == _k_ids:
		return true
	var n := ids.size()
	_k_ids = ids
	_k_pos.resize(n)
	_k_boss.resize(n)
	# zoals get_position / get_flags (id_to_slot_any -> pos[s], flags[s]), met één slot-opzoeking per id
	var ep: PackedVector3Array = em.pos
	var ef: PackedInt32Array = em.flags
	for j in n:
		var s: int = em.id_to_slot(ids[j])
		if s >= 0:
			_k_pos[j] = ep[s]
			_k_boss[j] = 1 if (ef[s] & 54) != 0 else 0
		else:
			_k_pos[j] = Vector3.ZERO
			_k_boss[j] = 0
	_k_pf = pf
	_k_ticks = tk
	_k_build += 1
	return true


## smart_enemy op de kandidatenlijst: zelfde score, zelfde volgorde, zelfde stralen.
static func _smart_k(pos: Vector3, use_vision: bool, except_id: int) -> int:
	var fwd := Combat.player_forward()
	if _m_kind == 0 and _m_build == _k_build and pos == _m_pos and fwd == _m_fwd and use_vision == _m_vis \
			and except_id == _m_except:
		return _m_res
	var best := -1
	var best_score := -INF
	var n := _k_ids.size()
	for j in n:
		var id := _k_ids[j]
		if id == except_id:
			continue
		var c: Vector3 = _k_pos[j]
		var d := c - pos
		var dist := d.length()
		if dist * dist < 0.001:
			continue
		var dot := maxf(0.0, fwd.dot(d / dist))
		var score := 0.2 * dot + 1.0 / (dist + 1.0)
		if dot < 0.2 and dist < 6.0:
			score += 2.0
		if _k_boss[j] != 0:
			score += 0.5
		if score > best_score and (not use_vision or visible(pos, c)):
			best_score = score
			best = id
	_remember(0, pos, fwd, use_vision, except_id, best)
	return best


## closest_enemy op de kandidatenlijst.
static func _closest_k(pos: Vector3, use_vision: bool, except_id: int) -> int:
	if _m_kind == 1 and _m_build == _k_build and pos == _m_pos and use_vision == _m_vis and except_id == _m_except:
		return _m_res
	var best := -1
	var best_d := INF
	var n := _k_ids.size()
	for j in n:
		var id := _k_ids[j]
		if id == except_id:
			continue
		var c: Vector3 = _k_pos[j]
		var d2 := pos.distance_squared_to(c)
		if d2 < best_d and (not use_vision or (d2 >= 0.000001 and visible(pos, c))):
			best_d = d2
			best = id
	_remember(1, pos, Vector3.ZERO, use_vision, except_id, best)
	return best


## random_enemy op de kandidatenlijst: randi() één keer, op dezelfde plek.
static func _random_k(pos: Vector3, use_vision: bool, except_id: int) -> int:
	var n := _k_ids.size()
	var i0 := randi() % n
	for k in n:
		var j := (i0 + k) % n
		var id := _k_ids[j]
		if id == except_id:
			continue
		var c: Vector3 = _k_pos[j]
		if use_vision and (pos.distance_squared_to(c) < 0.000001 or not visible(pos, c)):
			continue
		return id
	return -1


static func _remember(kind: int, pos: Vector3, fwd: Vector3, use_vision: bool, except_id: int, res: int) -> void:
	_m_kind = kind
	_m_build = _k_build
	_m_pos = pos
	_m_fwd = fwd
	_m_vis = use_vision
	_m_except = except_id
	_m_res = res


# ------------------------------------------------------------------------------------------------ de gewone weg


static func smart_enemy(em: Node, ids: PackedInt32Array, pos: Vector3, use_vision: bool, except_id: int) -> int:
	var fwd := Combat.player_forward()
	var best := -1
	var best_score := -INF
	for id in ids:
		if id == except_id or not em.is_alive(id):
			continue
		var c: Vector3 = Combat.enemy_center(id)
		var d := c - pos
		var dist := d.length()
		if dist * dist < 0.001:
			continue
		var dot := maxf(0.0, fwd.dot(d / dist))
		var score := 0.2 * dot + 1.0 / (dist + 1.0)
		if dot < 0.2 and dist < 6.0:
			score += 2.0
		if (int(em.get_flags(id)) & 54) != 0:
			score += 0.5
		if score > best_score and (not use_vision or visible(pos, c)):
			best_score = score
			best = id
	return best


static func closest_enemy(em: Node, ids: PackedInt32Array, pos: Vector3, use_vision: bool, except_id: int) -> int:
	var best := -1
	var best_d := INF
	for id in ids:
		if id == except_id or not em.is_alive(id):
			continue
		var c: Vector3 = Combat.enemy_center(id)
		var d2 := pos.distance_squared_to(c)
		if d2 < best_d and (not use_vision or (d2 >= 0.000001 and visible(pos, c))):
			best_d = d2
			best = id
	return best


## Begin op een willekeurige index en neem de eerste geldige vijand [B] (niet uniform tussen geldige doelen).
static func random_enemy(em: Node, ids: PackedInt32Array, pos: Vector3, use_vision: bool, except_id: int) -> int:
	var n := ids.size()
	var i0 := randi() % n
	for k in n:
		var id := ids[(i0 + k) % n]
		if id == except_id or not em.is_alive(id):
			continue
		var c: Vector3 = Combat.enemy_center(id)
		if use_vision and (pos.distance_squared_to(c) < 0.000001 or not visible(pos, c)):
			continue
		return id
	return -1


## --rs-proj-check (Combat.rpc_*): de keuze van de kern naast die van GDScript (smart_enemy / closest_enemy op de lijst die
## Combat.scan nu zou geven), op de stand van vóór de vraag. De stralen veranderen niets.
static func _rpc_pick(em: Node, rc: Object, pos: Vector3, rng: float, mode: int, use_vision: bool, except_id: int,
		fwd: Vector3) -> int:
	var t := MyTime.time
	var ids := Combat.rpc_expect_scan(em, rc, pos, rng, t)
	var e := -1
	if not ids.is_empty():
		e = smart_enemy(em, ids, pos, use_vision, except_id) if mode == 0 else closest_enemy(em, ids, pos, use_vision, except_id)
	var r: int = rc.pick(pos, rng, t, mode, use_vision, except_id, fwd)
	if r != -2:
		Combat.rpc_count(3, r != e, "pos=%s r=%.1f mode=%d zicht=%s: rust %d gd %d (%d kandidaten)" % [pos, rng, mode, use_vision,
			r, e, ids.size()])
	return r
