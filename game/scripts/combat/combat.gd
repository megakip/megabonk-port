class_name Combat
## Hulpjes voor schade aan vijanden via Run.stage.enemies (EnemyManager, CONTRACTS.md).
## - deal(): schade, schadegetal (Events.popup_text) en de on-hit-items (ItemInventory.PostDamage).
## - damage_other(): schade van items en passives (WeaponUtility.GetDamageContainer overload 2, doc 8 §1.3).
## - Houdt bij welke vijanden wij vergiftigd/bevroren hebben (voor Plague, Gas Mask, Enduring).

const COLOR_NORMAL := Color(1, 1, 1)
const COLOR_CRIT := Color(1.0, 0.92156863, 0.015686275)   # [B] DamageContainer.GetColor (crit)
const COLOR_MEGACRIT := Color(1.0, 0.3, 0.1)              # [O] keuze: MyColorUtility.critMegaColor niet uitgelezen
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): schade (deal)

static var _poison_until: Dictionary = {}    # id -> MyTime.time
static var _frozen_until: Dictionary = {}
static var _depth := 0                       # tegen eindeloze ketens van item-procs
static var _last_source: Dictionary = {}     # id -> schadebron van de laatste klap (Blood Magic)


## B2 (24-10, Switch-test 5): de EnemyManager onthouden per stage. Eerder bij elke aanroep Run.stage.get("enemies") (een
## opzoeking met tekst; 5-8 keer per treffer). Een andere stage, of een node die weg is: opnieuw opzoeken. Run.stage null
## (overgangen, CONTRACTS 'Overgangen'): null, zoals eerder.
static var _em: Node = null
static var _em_stage := 0          # instance-id van de stage waar _em bij hoort (0 = niets onthouden)

static func enemies() -> Node:
	var st: Node = Run.stage
	if st == null:
		return null
	var sid := st.get_instance_id()
	if sid == _em_stage and is_instance_valid(_em):
		return _em
	var e: Node = st.get("enemies")
	if is_instance_valid(e):
		_em = e
		_em_stage = sid
		return e
	_em = null
	_em_stage = 0
	return null


static func alive(id: int) -> bool:
	var em := enemies()
	return em != null and id >= 0 and em.is_alive(id)


static func enemy_pos(id: int) -> Vector3:
	var em := enemies()
	return em.get_position(id) if em else Vector3.ZERO


## Collider.ClosestPoint op de capsule van de vijand [B] (Unity: ligt q erin, dan q zelf). Capsule: as omhoog door
## transform.position + (0, center.y, 0), hoogte h, straal r (enemy_manager.gd height, radius, cc_y). Eerder benaderde
## de namaak dit met een bol rond het midden: de treffer-vonk van een tornado op de grond lag ~1 m te hoog [M] fx_birdo.
static func enemy_closest_point(id: int, q: Vector3) -> Vector3:
	var em := enemies()
	var s: int = em.id_to_slot_any(id) if em else -1
	if s < 0:
		return q
	var c: Vector3 = em.pos[s] + Vector3(0.0, em.cc_y[s], 0.0)
	var r: float = em.radius[s]
	var half := maxf(em.height[s] * 0.5 - r, 0.0)
	var a := c - Vector3.UP * half
	var on := a + Vector3.UP * clampf(q.y - a.y, 0.0, 2.0 * half)
	var d := q - on
	if d.length() <= r:
		return q
	return on + d.normalized() * r


## Collider.ClosestPointOnBounds [B]: q geklemd in de as-uitgelijnde doos om de capsule (bounds).
static func enemy_closest_on_bounds(id: int, q: Vector3) -> Vector3:
	var em := enemies()
	var s: int = em.id_to_slot_any(id) if em else -1
	if s < 0:
		return q
	var c: Vector3 = em.pos[s] + Vector3(0.0, em.cc_y[s], 0.0)
	var r: float = em.radius[s]
	var ey := maxf(em.height[s] * 0.5, r)
	return Vector3(clampf(q.x, c.x - r, c.x + r), clampf(q.y, c.y - ey, c.y + ey), clampf(q.z, c.z - r, c.z + r))


## Enemy.GetFeetPosition [B]: de voeten (get_position is het midden van de capsule).
static func enemy_feet(id: int) -> Vector3:
	var em := enemies()
	if em == null:
		return Vector3.ZERO
	return em.get_feet(id) if em.has_method("get_feet") else em.get_position(id)


## Enemy.GetCenterPosition = transform.position [B] C/Assets/Scripts/Actors/Enemies/Enemy.c: get_position is dat al
## (het midden; de voeten zijn enemy_feet). Eerder telde de namaak er nog een halve hoogte bij op [A]: het punt lag boven
## het hoofd (goblin 4,2 m in plaats van 2,1 m boven de voeten), en de Sniper miste daardoor na het richten op de voeten.
static func enemy_center(id: int) -> Vector3:
	var em := enemies()
	if em == null:
		return Vector3.ZERO
	return em.get_position(id)


## Vijanden waarvan de capsule de bol raakt (EnemyTargeting.GetEnemiesInRadius(Safe): Physics.OverlapSphereNonAlloc op
## laag Enemy, met de gedeelde scan-cache, zie scan) [B]. Wapens, aura's, items en passieven gebruiken deze.
static func overlap(center: Vector3, r: float) -> PackedInt32Array:
	return scan(center, r)


## Zonder scan-cache (een eigen Physics.OverlapSphere/SphereCast in het origineel, bv. XpDamager).
static func overlap_direct(center: Vector3, r: float) -> PackedInt32Array:
	var em := enemies()
	if em == null:
		return PackedInt32Array()
	return em.query_sphere(center, r)


## EnemyTargeting.GetEnemiesInRadius [B]: één gedeelde scan-cache (EnemyScanContainer). Ligt een zoekopdracht binnen 2 m
## (afstand² < 4) en 0,04 s (MyTime.time) van de laatste echte zoekopdracht, en scheelt het bereik minder dan 1,0, dan
## komt diens uitkomst terug in plaats van een nieuwe OverlapSphere [B] EnemyScanContainer.IsEqual. Een snelle banaan
## ziet een goblin zo 1-2 beelden nadat hij hem raakt: de terugweg-klap 4,733 en 4,783 s, de namaak zonder cache 4,717 en
## 4,750 [M] geluid_wapen_test Monke (log_proj_pos: de banaan zelf binnen 4 mm). Dode vijanden vallen eruit (de
## gebruikers kijken in het origineel naar IsDead).
## B2 (24-10, Switch-test 5): de gefilterde lijst van het cache-pad wordt onthouden (_scan_live, gemaakt bij het eerste cache-pad
## na een echte zoekopdracht) zolang geen enkele vijand van levend naar niet-levend ging. Elke zo'n overgang in EnemyManager
## verandert deaths (_enemy_died, ook de BoomerSpider), num_alive (_start_despawn, _release van een levende) of _rs_gen (elke
## spawn en elke vrijgave); zijn die drie gelijk, dan geeft is_alive voor elk id hetzelfde en is het filter overbodig. Zelfde
## ids in dezelfde volgorde. Een EnemyManager zonder die velden (de stand-in van test_combat) filtert zoals eerder.
static var _scan_em := 0
static var _scan_pos := Vector3(INF, INF, INF)
static var _scan_t := -INF
static var _scan_r := -INF
static var _scan_ids := PackedInt32Array()
static var _scan_live := PackedInt32Array()   # de levende uit _scan_ids (alleen lezen, kopie naar buiten)
static var _scan_live_ok := false
static var _scan_d := -1                      # em.deaths, em.num_alive en em._rs_gen toen _scan_live klopte
static var _scan_n := -1
static var _scan_g := -1
static var _scan_cnt_em := 0                  # instance-id van de EnemyManager waarvoor _scan_cnt geldt
static var _scan_cnt := false                 # heeft die EnemyManager de drie tellers?

static func scan(center: Vector3, r: float) -> PackedInt32Array:
	var em := enemies()
	if em == null:
		return PackedInt32Array()
	# versie 5: de cache staat in de Rust-kern zolang die aangehaakt is (rs_attach): zelfde regel, zelfde uitkomst
	if _rsc != null and em == _rsc_em:
		if _rpc > 0:
			return _rpc_scan(em, center, r)
		var q: PackedInt32Array = _rsc.scan(center, r, MyTime.time)
		if q.size() != 1 or q[0] != -1:
			return q
		return _rs_gd_scan(em, center, r)
	return _gd_scan(em, center, r)


## De scan in GDScript (de cache in de static vars hieronder).
static func _gd_scan(em: Node, center: Vector3, r: float) -> PackedInt32Array:
	var t := MyTime.time
	if em.get_instance_id() == _scan_em and center.distance_squared_to(_scan_pos) < 4.0 \
			and absf(MyTime.f32(t - _scan_t)) < 0.04 and absf(_scan_r - r) < 1.0:
		return _scan_hit(em).duplicate()
	_scan_query(em, center, r, t)
	return _scan_ids.duplicate()


## Zoals not scan(c, r).is_empty(), met dezelfde cache-regel en dezelfde gevolgen voor de cache (een echte zoekopdracht wordt
## onthouden), maar zonder lijst: in het cache-pad stopt hij bij de eerste levende vijand (B2/B3: onlySpawnWhenCloseEnemies).
static func scan_any(center: Vector3, r: float) -> bool:
	var em := enemies()
	if em == null:
		return false
	if _rsc != null and em == _rsc_em:           # versie 5 (zie scan)
		if _rpc > 0:
			return _rpc_scan_any(em, center, r)
		var a: int = _rsc.scan_any(center, r, MyTime.time)
		if a >= 0:
			return a == 1
		return not _rs_gd_scan(em, center, r).is_empty()   # zelfde cache-gevolgen als scan_any (B3)
	return _gd_scan_any(em, center, r)


static func _gd_scan_any(em: Node, center: Vector3, r: float) -> bool:
	var t := MyTime.time
	if em.get_instance_id() == _scan_em and center.distance_squared_to(_scan_pos) < 4.0 \
			and absf(MyTime.f32(t - _scan_t)) < 0.04 and absf(_scan_r - r) < 1.0:
		if _scan_live_valid(em):
			return not _scan_live.is_empty()
		for id in _scan_ids:
			if em.is_alive(id):
				return true
		return false
	_scan_query(em, center, r, t)
	return not _scan_ids.is_empty()


## Kan Combat de tellers van deze EnemyManager lezen (deaths, num_alive, _rs_gen)?
static func scan_counters(em: Node) -> bool:
	var iid := em.get_instance_id()
	if iid != _scan_cnt_em:
		_scan_cnt_em = iid
		_scan_cnt = "deaths" in em and "num_alive" in em and "_rs_gen" in em
	return _scan_cnt


static func _scan_query(em: Node, center: Vector3, r: float, t: float) -> void:
	_scan_ids = em.query_sphere(center, r)
	_scan_em = em.get_instance_id()
	_scan_pos = center
	_scan_t = t
	_scan_r = r
	_scan_live_ok = false          # pas bij het eerste cache-pad filteren en onthouden (een misser kost zo niets extra)


static func _scan_live_valid(em: Node) -> bool:
	return _scan_live_ok and int(em.deaths) == _scan_d and int(em.num_alive) == _scan_n and int(em._rs_gen) == _scan_g


## De levende uit _scan_ids (het cache-pad): onthouden zolang de tellers gelijk zijn, anders opnieuw gefilterd.
static func _scan_hit(em: Node) -> PackedInt32Array:
	if _scan_live_valid(em):
		return _scan_live
	var out := PackedInt32Array()
	for id in _scan_ids:
		if em.is_alive(id):
			out.append(id)
	if scan_counters(em):
		_scan_live = out
		_scan_live_ok = true
		_scan_d = em.deaths
		_scan_n = em.num_alive
		_scan_g = em._rs_gen
	return out


# ------------------------------------------------------------------------------------------------ Rust-kern versie 5
## Switch-test 6 (groep R-rust): de cache van scan/scan_any staat in de Rust-kern (MbEnemyCore.scan, scan_any) zolang
## EnemyManager die aanhaakt (_rs_scan_link: na elk raster van de kern op de echte arrays). Dezelfde regel (2 m, 0,04 s,
## bereik ±1, alleen levende), dezelfde ids in dezelfde volgorde; de projectiel-stap (ProjectileBase.step_movement) en de
## doelkeuze (EnemyTargeting.get_enemy) gebruiken in de kern dezelfde cache. Bij aan- en afhaken gaat de cache mee, zodat er
## altijd één cache is. Kan de kern een vraag niet (geeft [-1]), dan haalt GDScript de cache terug, rekent zelf en zet hem weer
## in de kern (_rs_gd_scan; komt in de praktijk niet voor).
## `-- --rs-proj-check` (eigen meetgereedschap): elke vraag aan de kern (scan, scan_any, projectiel-stap, doelkeuze) ook in
## GDScript uitrekenen op de stand van vóór de vraag, en verschillen tellen (rpc_report; moet 0 zijn).
static var _rsc: Object = null                # MbEnemyCore van _rsc_em, of null (GDScript)
static var _rsc_em: Node = null
static var _rpc := -1                         # --rs-proj-check: -1 nog niet gelezen, 0 uit, 1 aan
static var rpc_n := PackedInt64Array([0, 0, 0, 0])      # scan, scan_any, stap, doel: vergeleken
static var rpc_bad := PackedInt64Array([0, 0, 0, 0])    # idem, met verschil
const RPC_NAMES := ["scan", "scan_any", "stap", "doel"]


## EnemyManager (versie 5): de kern neemt de cache over (alleen als hij bij deze EnemyManager hoorde).
static func rs_attach(em: Node, core: Object) -> void:
	if _rsc != null and _rsc_em != em and is_instance_valid(_rsc_em):
		rs_detach(_rsc_em)
	if _rpc < 0:
		_rpc = 1 if OS.get_cmdline_user_args().has("--rs-proj-check") else 0
		if _rpc == 1:
			print("RSPROJCHECK aan: elke vraag aan de kern (scan, projectiel-stap, doelkeuze) ook in GDScript")
	_rs_push(em, core)
	core.scan_attach(true)
	_rsc = core
	_rsc_em = em


## EnemyManager (versie 5): terug naar GDScript, met de cache van de kern.
static func rs_detach(em: Node) -> void:
	if _rsc == null or _rsc_em != em:
		return
	var core := _rsc
	_rsc = null
	_rsc_em = null
	core.scan_attach(false)
	_rs_pull(em, core)


static func _rs_push(em: Node, core: Object) -> void:
	var ok := em != null and _scan_em == em.get_instance_id() and _scan_t > -INF
	core.scan_cache_set(ok, _scan_pos, _scan_t, _scan_r, _scan_ids)


static func _rs_pull(em: Node, core: Object) -> void:
	var c: Array = core.scan_cache_get()
	if bool(c[0]):
		_scan_em = em.get_instance_id()
		_scan_pos = c[1]
		_scan_t = float(c[2])
		_scan_r = float(c[3])
		_scan_ids = c[4]
	elif _scan_em == em.get_instance_id():
		_scan_em = 0
	_scan_live_ok = false


## De kern kon niet: de cache terughalen, in GDScript rekenen en hem weer in de kern zetten.
static func _rs_gd_scan(em: Node, center: Vector3, r: float) -> PackedInt32Array:
	var core := _rsc
	_rs_pull(em, core)
	var out := _gd_scan(em, center, r)
	_rs_push(em, core)
	return out


## --rs-proj-check: wat scan(center, r) nu volgens GDScript geeft, op de cache van de kern (zonder iets te veranderen).
static func rpc_expect_scan(em: Node, core: Object, center: Vector3, r: float, t: float) -> PackedInt32Array:
	var c: Array = core.scan_cache_get()
	var sp: Vector3 = c[1]
	if bool(c[0]) and center.distance_squared_to(sp) < 4.0 and absf(MyTime.f32(t - float(c[2]))) < 0.04 \
			and absf(float(c[3]) - r) < 1.0:
		var out := PackedInt32Array()
		for id in (c[4] as PackedInt32Array):
			if em.is_alive(id):
				out.append(id)
		return out
	return em._gd_query_sphere(center, r)


static func rpc_count(k: int, bad: bool, what: String) -> void:
	rpc_n[k] += 1
	if bad:
		rpc_bad[k] += 1
		if rpc_bad[k] <= 10:
			print("RSPROJCHECK verschil in %s (t=%.3f): %s" % [RPC_NAMES[k], MyTime.time, what])
	var tot := rpc_n[0] + rpc_n[1] + rpc_n[2] + rpc_n[3]
	if tot % 50000 == 0:
		rpc_report()


static func rpc_report() -> void:
	if _rpc <= 0:
		return
	print("RSPROJCHECK: scan %d/%d, scan_any %d/%d, stap %d/%d, doel %d/%d (vergeleken/met verschil)" % [rpc_n[0], rpc_bad[0],
		rpc_n[1], rpc_bad[1], rpc_n[2], rpc_bad[2], rpc_n[3], rpc_bad[3]])


static func _rpc_scan(em: Node, center: Vector3, r: float) -> PackedInt32Array:
	var t := MyTime.time
	var e := rpc_expect_scan(em, _rsc, center, r, t)
	var q: PackedInt32Array = _rsc.scan(center, r, t)
	if q.size() == 1 and q[0] == -1:
		return _rs_gd_scan(em, center, r)
	rpc_count(0, q != e, "c=%s r=%.2f rust=%s gd=%s" % [center, r, q, e])
	return q


static func _rpc_scan_any(em: Node, center: Vector3, r: float) -> bool:
	var t := MyTime.time
	var e := not rpc_expect_scan(em, _rsc, center, r, t).is_empty()
	var a: int = _rsc.scan_any(center, r, t)
	if a < 0:
		return not _rs_gd_scan(em, center, r).is_empty()
	rpc_count(1, (a == 1) != e, "c=%s r=%.2f rust=%d gd=%s" % [center, r, a, e])
	return a == 1


## Vooruit van het spelermodel (PlayerRenderer.forward = laatste beweegrichting) [B] doc 6 §6.7.
static var _last_forward := Vector3.BACK
static func player_forward() -> Vector3:
	var p: Node = Run.stage.player if Run.stage else null
	if p == null:
		return _last_forward
	if p.has_method("get_model_forward"):
		var f: Vector3 = p.get_model_forward()
		if f.length_squared() > 0.0001:
			_last_forward = f.normalized()
		return _last_forward
	if "velocity" in p:
		var v: Vector3 = p.velocity
		v.y = 0.0
		if v.length_squared() > 0.25:
			_last_forward = v.normalized()
			return _last_forward
	if _last_forward == Vector3.BACK and p.has_method("get_look_direction"):
		var l: Vector3 = p.get_look_direction()
		l.y = 0.0
		if l.length_squared() > 0.0001:
			_last_forward = l.normalized()
	return _last_forward


static func player_pos() -> Vector3:
	var p: Node = Run.stage.player if Run.stage else null
	return (p as Node3D).global_position if p is Node3D else Vector3.ZERO


## Unity-transform.position van de speler = het midden van de capsule (Feet = −hoogte/2) [B] doc 6 §2.
static func player_center() -> Vector3:
	var p: Node = Run.stage.player if Run.stage else null
	if p == null:
		return Vector3.ZERO
	if p.has_method("center_position"):
		return p.center_position()
	return (p as Node3D).global_position + Vector3.UP * player_height() * 0.5


## B2 (24-10): onthouden per run en personage (eerder bij elke player_feet een Run.character_data() = Data.so: 9x
## String.replace). Een nieuwe run maakt een nieuwe Run.inventory (start_new_run), dus dan opnieuw; zonder inventaris (menu,
## tests) niets onthouden. Mods wisselen alleen buiten een run (menu, Bench vóór start_new_run) [A]: een mod die midden in een
## run opnieuw wordt toegepast, telt pas in de volgende run.
static var _ph := 3.85
static var _ph_inv := 0            # instance-id van Run.inventory toen (0 = niets onthouden)
static var _ph_char := ""

static func player_height() -> float:
	var inv: Node = Run.inventory
	if inv != null:
		var iid := inv.get_instance_id()
		if iid == _ph_inv and Run.character == _ph_char:
			return _ph
		_ph = float(Run.character_data().get("colliderHeight", 3.85))
		_ph_inv = iid
		_ph_char = Run.character
		return _ph
	var cd: Dictionary = Run.character_data()
	return float(cd.get("colliderHeight", 3.85))


static func player_feet() -> Vector3:
	return player_center() - Vector3.UP * player_height() * 0.5


## PlayerMovement.orientation (camera-yaw) als basis; vooruit = +Z (Unity-zin).
static func player_orientation() -> Basis:
	var p: Node = Run.stage.player if Run.stage else null
	var f := Vector3.BACK
	if p and p.has_method("get_look_direction"):
		f = p.get_look_direction()
	f.y = 0.0
	if f.length_squared() < 0.0001:
		f = Vector3.BACK
	return Basis.looking_at(-f.normalized(), Vector3.UP)


static func enemies_in_radius(center: Vector3, radius: float) -> PackedInt32Array:
	return scan(center, radius)


static func is_boss(id: int) -> bool:
	var em := enemies()
	return em != null and (int(em.get_flags(id)) & 54) != 0      # EEnemyFlag AnyBoss = 54 [B]


static func is_elite(id: int) -> bool:
	var em := enemies()
	return em != null and (int(em.get_flags(id)) & 1) != 0


## Schade doen met een kant-en-klare schade-container. Geeft de echte schade terug.
static func deal(id: int, dc: Dictionary, show_number := true) -> float:
	var em := enemies()
	if em == null or not em.is_alive(id):
		return 0.0
	var pk := PERF_LOG.sys_in(PERF_LOG.S_DMG) if PERF_LOG.sys_on else -9   # [perf sys]
	dc["enemy_id"] = id
	_last_source[id] = dc.get("source", "")
	# B2 (24-10): het schadegetal (plek, _fmt, Events.popup_text) alleen als er een luisteraar is (F1 zet DamageNumbers los
	# als de getallen uit staan); zonder luisteraar deed emit niets
	var pop := show_number and Events.popup_text.has_connections()
	var pos: Vector3 = em.get_position(id) if pop else Vector3.ZERO
	var dealt: float = em.damage(id, dc)
	if dealt > 0.0:
		Run.add_damage(str(dc.get("source", "")), dealt)
	# de terugslag (dc.knockback, dc.direction) past Enemy.Damage zelf toe [B] doc 1 §5.1
	if pop and dealt > 0.0:
		var col := COLOR_CRIT if dc.get("is_crit", false) else COLOR_NORMAL
		if int(dc.get("damage_effect", 0)) == 2:
			col = COLOR_MEGACRIT
		Events.popup_text.emit(_fmt(dealt), pos + Vector3.UP, col)
	if Run.inventory and _depth < 4:
		_depth += 1
		dc["hit_damage"] = dealt
		Run.inventory.item_inventory.damage_dealt(dc, dealt)
		if float(dc.get("proc", 0.0)) > 0.0:
			Run.inventory.item_inventory.post_damage(dc)
		_depth -= 1
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]
	return dealt


static func _fmt(v: float) -> String:
	if v < 10.0:
		return "%.1f" % v if absf(v - roundf(v)) > 0.05 else str(int(roundf(v)))
	return str(int(roundf(v)))


## Schade van items/passives (GetDamageContainer overload 2): speler-CritChance, PreAttack, GetNewDamage(basis), crit.
static func damage_other(id: int, base_damage: float, source: String, proc: float, element := "Neutral",
		knockback := 0.0, flags := 0) -> float:
	if not alive(id):
		return 0.0
	var dc := WeaponUtility.other_damage_container(base_damage, source, proc, element, id)
	if knockback > 0.0:
		dc["knockback"] = knockback * PlayerStats.get_stat("KnockbackMultiplier")
		var p: Node = Run.stage.player if Run.stage else null
		if p:
			dc["direction"] = (enemy_pos(id) - p.global_position) * Vector3(1, 0, 1)
	dc["flags"] = flags
	return deal(id, dc)


## Schade zonder crit/DamageMultiplier (bijv. explosies van items die een treffer-schade overnemen).
static func damage_raw(id: int, amount: float, source: String, proc: float, element := "Neutral", knockback := 0.0) -> float:
	if not alive(id):
		return 0.0
	var dc := {"damage": amount, "source": source, "flags": 0, "knockback": knockback, "direction": Vector3.ZERO,
		"crit_tier": 0, "element": element, "attacker_id": -1, "is_crit": false, "proc": proc}
	return deal(id, dc)


## Execute (DamageUtility.ApplyExecute): niet-baas = huidige HP; baas = 2 % van max HP [B] doc 1 §5.3.
## [A] canBeExecuted zit niet in de API: alle niet-bazen zijn executeerbaar.
static func execute(id: int, source: String) -> float:
	var em := enemies()
	if em == null or not em.is_alive(id):
		return 0.0
	var dmg: float = float(em.get_max_hp(id)) * 0.02 if is_boss(id) else float(em.get_hp(id))
	var dc := {"damage": dmg, "source": source, "flags": 0, "knockback": 0.0, "direction": Vector3.ZERO,
		"crit_tier": 0, "element": "Neutral", "attacker_id": -1, "is_crit": false, "proc": 0.0, "is_execute": true}
	return deal(id, dc)


# --- debuffs ---
## params: "duration" = ruwe seconden (de vijand-kant rekent × DurationMultiplier en 2 ticks/s, doc 1 §5.4),
## "stacks", "source"; Burn en Bloodmark: "damage" = basis (8 + level), de vijand-kant rekent × DamageMultiplier.
## Debuffs die de vijand-kant (nog) niet kent ("Suck", "TimeStop", ...) gaan via extra(); zie het verslag.
const KNOWN_DEBUFFS := ["Poison", "Freeze", "Burn", "Stun", "Echo", "Bloodmark"]

static func apply_debuff(id: int, debuff: String, params: Dictionary) -> void:
	var em := enemies()
	if em == null or not em.is_alive(id):
		return
	if debuff not in KNOWN_DEBUFFS:
		return
	if debuff in ["Burn", "Bloodmark"] and not params.has("damage"):
		params["damage"] = float(Run.inventory.base_damage()) if Run.inventory else 9.0
	em.apply_debuff(id, debuff, params)
	var d := float(params.get("duration", 3.0)) * PlayerStats.get_stat("DurationMultiplier")
	match debuff:
		"Poison":
			_poison_until[id] = maxf(float(_poison_until.get(id, 0.0)), MyTime.time + d)
		"Freeze":
			_frozen_until[id] = maxf(float(_frozen_until.get(id, 0.0)), MyTime.time + d)


## Een functie van de vijand-kant die (nog) niet in CONTRACTS.md staat (remove_debuff, knock_up, kill, suck, ...):
## alleen aanroepen als hij bestaat.
static func extra(method: String, args: Array) -> Variant:
	var em := enemies()
	if em == null or not em.has_method(method):
		return null
	return em.callv(method, args)


## Enemy.Kill: schade = HP + 1 (elite-factor en pantser tellen mee) [B].
static func kill(id: int, source: String) -> void:
	var em := enemies()
	if em == null or not em.is_alive(id):
		return
	if em.has_method("kill"):
		em.kill(id, source)
	else:
		damage_raw(id, float(em.get_hp(id)) + 1.0, source, 0.0)


## Poison: stacks voor `duration` s (× DurationMultiplier aan de vijand-kant, EnemyDebuff.GetTicks) [B].
static func apply_poison(id: int, stacks: int, duration: float) -> void:
	apply_debuff(id, "Poison", {"stacks": stacks, "duration": duration})


static func is_poisoned(id: int) -> bool:
	return float(_poison_until.get(id, 0.0)) > MyTime.time


static func poisoned_count() -> int:
	var n := 0
	for id in _poison_until:
		if float(_poison_until[id]) > MyTime.time:
			n += 1
	return n


static func frozen_count() -> int:
	var n := 0
	for id in _frozen_until:
		if float(_frozen_until[id]) > MyTime.time:
			n += 1
	return n


static func last_source(id: int) -> String:
	return _last_source.get(id, "")


static func on_enemy_died(id: int) -> void:
	_last_source.erase(id)
	_poison_until.erase(id)
	_frozen_until.erase(id)


static func on_new_stage() -> void:
	_last_source.clear()
	_poison_until.clear()
	_frozen_until.clear()
