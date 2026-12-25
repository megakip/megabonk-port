extends RefCounted
## Vijanden tegen vaste objecten: bomen, rotsen, stammen, kisten, pilaren, ruïnes (Unity-laag Object, 12).
## Bron:
##  - PhysicsManager.m_LayerCollisionMatrix: Enemy (6) botst met Enemy, Player, Ground, DetectEnemy en Object [B]
##    (data/_settings/PhysicsManager.json). Alleen in de crypte zet GameManager.StartDungeon Enemy-Object uit [B].
##  - De versiering van Forest staat op laag Object [B] (data/_hierarchy/sharedassets1.assets): Tree0 capsule r 0,8
##    h 10, Log0 box, rock_medium/small convexe mesh, Boulder bol (r 0,98 × 4), Forest0_Prefab0-8 (mesh, box,
##    capsule). Bush0/Bush1 hebben geen collider (daar loop je wel doorheen) [B].
##  - Elke vijand is een Rigidbody met een capsule en materiaal NoFriction (doc 6 §5): PhysX duwt hem uit het object en
##    hij glijdt erlangs. EnemyMovementRb.TryClimbWall: een straal (elites en bazen een bol) naar het doel raakt een
##    object → 8 m/s omhoog [B].
## Hier: per vijand per tik één vormvraag aan Jolt met de capsule van de vijand (dezelfde botsvormen die de speler
## raakt, ook objecten die later komen of weggaan), dan uitduwen langs de normaal [A]. Kost ~0,5-1 µs per vijand.
## Sinds Rust-kern versie 4 (Switch-test 4) slaat een raster de vragen over voor vijanden ver van elk object: zelfde
## uitkomst, zie "Raster van de obstakels" onderaan.
## De grond (laag 8: tegels, rand) blijft analytisch (map.ground_height) en zit niet in het masker.

const MASK_OBJECT := 1 << 12            # Unity-laag Object (Godot-laag 13)
const TAG_CAMERA_IGNORE := 20004        # TagManager: eigen tags vanaf 20000 (CameraIgnore = 5e) [B]
const TAG_IGNORE := 20007               # Ignore (8e); EnemyMovementRb.ignoreTag = "Ignore" [B]
const MAX_RESULTS := 4                  # contacten per vraag (Jolt geeft er twee punten per lichaam)
const ITERATIONS := 3                   # rondes uitduwen (hoeken, twee objecten tegelijk)

var space: PhysicsDirectSpaceState3D = null
var _q := PhysicsShapeQueryParameters3D.new()
var _ray := PhysicsRayQueryParameters3D.new()
var _shapes := {}                       # Vector2i(r mm, h mm) → capsule-RID; Vector2i(r mm, -1) → bol-RID
## Uitkomst van resolve(): verplaatsing, en de grootste/kleinste y van de normalen (staan op / stoten tegen)
var push := Vector3.ZERO
var up_n := 0.0
var down_n := 0.0
var contacts := 0


func _init() -> void:
	_q.collision_mask = MASK_OBJECT
	_q.collide_with_areas = false
	_q.collide_with_bodies = true
	_q.margin = 0.0
	_ray.collision_mask = MASK_OBJECT
	_ray.collide_with_areas = false
	_ray.hit_from_inside = false


var enabled := true                     # uit = zoals eerst (door alles heen); alleen voor tests (test_enemies noobj)


## De ruimte van de huidige wereld (elke vaste stap opnieuw; de stage kan wisselen).
func set_space(s: PhysicsDirectSpaceState3D) -> void:
	space = s if enabled else null


func free_shapes() -> void:
	for k in _shapes:
		PhysicsServer3D.free_rid(_shapes[k])
	_shapes.clear()


## De capsule van een vijand: straal r, hoogte max(h, 2r) (Unity CapsuleCollider, as Y). Gedeeld per maat.
## Let op: hoogte minstens 2r + 2 mm. Na het afronden was hij soms 1 mm korter dan 2r (Ent, r 2,813 h 5,625); zo'n
## capsule is voor Jolt ongeldig en elke vraag kostte dan tot 90 ms (test_enemies --perf: 148 ms per tik).
func capsule(r: float, h: float) -> RID:
	var rk := int(roundf(r * 1000.0))
	var key := Vector2i(rk, maxi(int(roundf(h * 1000.0)), 2 * rk + 2))
	if _shapes.has(key):
		return _shapes[key]
	var rid := PhysicsServer3D.capsule_shape_create()
	PhysicsServer3D.shape_set_data(rid, {"radius": float(key.x) / 1000.0, "height": float(key.y) / 1000.0})
	_shapes[key] = rid
	return rid


func sphere(r: float) -> RID:
	var key := Vector2i(int(roundf(r * 1000.0)), -1)
	if _shapes.has(key):
		return _shapes[key]
	var rid := PhysicsServer3D.sphere_shape_create()
	PhysicsServer3D.shape_set_data(rid, float(key.x) / 1000.0)
	_shapes[key] = rid
	return rid


## Duwt een capsule (midden c) uit alle objecten; hooguit `cap` m in totaal (PhysX maxDepenetrationVelocity 10 m/s
## × 0,02 s, plus wat de vijand deze tik zelf naar binnen liep). Zet push, up_n, down_n en contacts.
## Dezelfde rekensom staat in resolve_list hieronder en in de Rust-kern (native/mb_core/src/enemy.rs, resolve_impl, die
## de vraag sinds versie 3 zelf aan Jolt stelt): verander ze samen; `--rust-check` vergelijkt de wegen.
## r = straal van de capsule (versie 4): ligt er binnen r geen object (near), dan geen vraag; Jolt zou niets geven.
## r < 0: altijd vragen.
func resolve(shape: RID, c: Vector3, cap: float, r := -1.0) -> void:
	push = Vector3.ZERO
	up_n = 0.0
	down_n = 0.0
	contacts = 0
	if space == null:
		return
	var far := false
	if r >= 0.0 and og_on and not near(c.x, c.z, r + OG_PAD):
		if not og_check:
			stat_skip += 1
			return
		far = true                      # --obst-check: toch vragen en tellen of Jolt iets vindt
	stat_q += 1
	_q.shape_rid = shape
	var left := cap
	for _it in ITERATIONS:
		_q.transform = Transform3D(Basis.IDENTITY, c + push)
		var res := space.collide_shape(_q, MAX_RESULTS)
		var n := res.size()
		if n == 0:
			break
		# het diepste contact eerst (Jolt: b − a = de verplaatsing die de vraagvorm vrijmaakt)
		var best := Vector3.ZERO
		var bd := 0.0
		var k := 0
		while k < n:
			var d: Vector3 = res[k + 1] - res[k]
			var l := d.length_squared()
			if l > bd:
				bd = l
				best = d
			k += 2
		if bd < 1e-12:
			break
		contacts += 1
		var depth := sqrt(bd)
		var nrm := best / depth
		up_n = maxf(up_n, nrm.y)
		down_n = minf(down_n, nrm.y)
		var step := minf(depth, left)
		push += nrm * step
		left -= step
		if left <= 1e-5:
			break
	if far:
		_og_checked(contacts > 0, "resolve", c)


## resolve() voor een hele lijst vijanden in één aanroep: vraag q is de capsule shapes[slots[q]] op centers[q] met grens
## caps[q]. Precies de rekensom van resolve() (verander ze samen), maar zonder een functie-aanroep en vier eigenschappen
## per vijand. De uitkomst alleen bij contacts > 0 in cnt/pushes/ups/downs[q]; de rest staat al op 0 (de kern).
## Sinds Rust-kern versie 3 (19-10) stelt de kern deze vragen zelf (resolve_impl in enemy.rs: ~0,2 µs minder per vijand op
## de pc, de vraag aan Jolt zelf blijft); deze lijst is de vergelijking en de terugval (`-- --rs-gd-resolve`,
## EnemyManager._rs_integrate). radii (per slot, versie 4): met het raster geen vraag ver van elk object (zoals resolve).
func resolve_list(n: int, slots: PackedInt32Array, shapes: Array, centers: PackedVector3Array, caps: PackedFloat64Array,
		cnt: PackedInt32Array, pushes: PackedVector3Array, ups: PackedFloat64Array, downs: PackedFloat64Array,
		radii := PackedFloat32Array()) -> void:
	if space == null:
		return
	var qp := _q
	var sp := space
	var grid := og_on and not og_check and not radii.is_empty()
	for q in n:
		var c := centers[q]
		if grid and not near(c.x, c.z, radii[slots[q]] + OG_PAD):
			stat_skip += 1
			continue
		stat_q += 1
		qp.shape_rid = shapes[slots[q]]
		var pv := Vector3.ZERO
		var un := 0.0
		var dn := 0.0
		var nc := 0
		var left := caps[q]
		for _it in ITERATIONS:
			qp.transform = Transform3D(Basis.IDENTITY, c + pv)
			var res := sp.collide_shape(qp, MAX_RESULTS)
			var rn := res.size()
			if rn == 0:
				break
			var best := Vector3.ZERO
			var bd := 0.0
			var k := 0
			while k < rn:
				var d: Vector3 = res[k + 1] - res[k]
				var l := d.length_squared()
				if l > bd:
					bd = l
					best = d
				k += 2
			if bd < 1e-12:
				break
			nc += 1
			var depth := sqrt(bd)
			var nrm := best / depth
			un = maxf(un, nrm.y)
			dn = minf(dn, nrm.y)
			var step := minf(depth, left)
			pv += nrm * step
			left -= step
			if left <= 1e-5:
				break
		if nc > 0:
			cnt[q] = nc
			pushes[q] = pv
			ups[q] = un
			downs[q] = dn


## Tag van de GameObject achter een botsvorm (metadata mb_tag op de knoop boven col_*), 0 als hij er niet is.
static func tag_of(collider: Object) -> int:
	if collider == null or not (collider is Node):
		return 0
	var n := collider as Node
	if n.has_meta("mb_tag"):
		return int(n.get_meta("mb_tag"))
	var p := n.get_parent()
	if p and p.has_meta("mb_tag"):
		return int(p.get_meta("mb_tag"))
	return 0


## EnemyMovementRb.TryClimbWall, het object-deel [B]: gewone vijand: Raycast vanaf de onderkant + 0,1 omhoog, richting
## XZ(doel − midden), lengte straal + 1; elite of baas (IsImportantEnemy): SphereCast met straal 0,75 r vanaf onderkant
## + (0,75 r + 0,1), zelfde richting en lengte. Geraakt en niet getagd Ignore → klimmen.
## dir_xz hoeft niet genormaliseerd te zijn (Unity normaliseert zelf); lengte 0 → geen treffer.
## Raster (versie 4): straal of bol blijft binnen 1,75 r + 1 m van (bottom.x, bottom.z); geen object daar = geen treffer.
func climb_hit(bottom: Vector3, dir_xz: Vector3, r: float, important: bool) -> bool:
	if space == null:
		return false
	if og_on and not near(bottom.x, bottom.z, climb_reach(r)):
		if not og_check:
			stat_cskip += 1
			return false
		var h := _climb_q(bottom, dir_xz, r, important)
		_og_checked(h, "climb_hit", bottom)
		return h
	return _climb_q(bottom, dir_xz, r, important)


## Hoe ver climb_hit van (bottom.x, bottom.z) kan raken: bol 0,75 r plus de weg r + 1 (straal: r + 1). Ook in de kern.
static func climb_reach(r: float) -> float:
	return 1.75 * r + 1.0 + OG_PAD


func _climb_q(bottom: Vector3, dir_xz: Vector3, r: float, important: bool) -> bool:
	var dl := dir_xz.length()
	if dl < 1e-6:
		return false
	var dir := dir_xz / dl
	var dist := r + 1.0
	if not important:
		_ray.from = bottom + Vector3(0.0, 0.1, 0.0)
		_ray.to = _ray.from + dir * dist
		_ray.exclude = []
		var hit := space.intersect_ray(_ray)
		return not hit.is_empty() and tag_of(hit.get("collider")) != TAG_IGNORE
	var sr := 0.75 * r
	_q.shape_rid = sphere(sr)
	_q.transform = Transform3D(Basis.IDENTITY, bottom + Vector3(0.0, sr + 0.1, 0.0))
	_q.motion = dir * dist
	var f := space.cast_motion(_q)
	_q.motion = Vector3.ZERO
	# Unity SphereCast ziet een collider niet die de bol bij de start al raakt [B Unity-documentatie]
	if f.size() < 2 or f[1] >= 1.0 or f[1] <= 0.0:
		return false
	_q.transform = Transform3D(Basis.IDENTITY, bottom + Vector3(0.0, sr + 0.1, 0.0) + dir * dist * f[1])
	var info := space.get_rest_info(_q)
	if info.is_empty():
		return true
	return tag_of(instance_from_id(int(info.get("collider_id", 0)))) != TAG_IGNORE


## SpawnPositions.FindHitClosestToPlayerY op een Tiles-kaart (niet de eindbaas) [B]: van 999 boven het punt een
## RaycastAll omlaag (9999, hooguit 10 treffers); raakt hij iets op laag Object (niet getagd Ignore of
## CameraIgnore), dan is de poging mislukt (canChooseObject = false). Zo komen vijanden niet in een rots of boom.
## Raster (versie 4): een verticale straal raakt alleen een object waarvan de doos (x, z) bevat.
func spawn_blocked(p: Vector3) -> bool:
	if space == null:
		return false
	if og_on:
		sync()                          # kan buiten de vijanden-tik komen (oproepers, challenge-altaar, tests)
		if not near(p.x, p.z, OG_PAD):
			if not og_check:
				stat_cskip += 1
				return false
			var h := _spawn_q(p)
			_og_checked(h, "spawn_blocked", p)
			return h
	return _spawn_q(p)


func _spawn_q(p: Vector3) -> bool:
	_ray.from = p + Vector3(0.0, 999.0, 0.0)
	_ray.to = _ray.from + Vector3(0.0, -9999.0, 0.0)
	var ex: Array[RID] = []
	for _k in 10:
		_ray.exclude = ex
		var hit := space.intersect_ray(_ray)
		if hit.is_empty():
			break
		var tg := tag_of(hit.get("collider"))
		if tg != TAG_IGNORE and tg != TAG_CAMERA_IGNORE:
			_ray.exclude = []
			return true
		ex.append(hit.get("rid"))
	_ray.exclude = []
	return false


# =====================================================================================================================
# Raster van de obstakels (Rust-kern versie 4, Switch-test 4): vragen aan Jolt overslaan ver van elk object
# =====================================================================================================================
## Eigen versnelling [A], geen regel van het origineel; de uitkomst blijft bit voor bit gelijk. Een vormvraag kost op de
## pc ~0,7 µs; op de Switch was 'integrate' (bijna alles vragen) 2,8 ms per tik bij 140 vijanden en 3,8-4,1 bij 300 [M].
## Jolt geeft met margin 0 alleen een contact als de vormen echt in elkaar steken; een capsule die buiten de begrenzende
## doos van elk object ligt, krijgt dus nooit een contact, en een straal of bol die nergens bij een doos komt, nooit een
## treffer. Dan slaan we de vraag over.
## Het raster: XZ-cellen van OG_CELL m over de kaart (wat erbuiten valt, telt in de randcel). Per cel: hoeveel objecten
## (een lichaam op laag Object: alle botsvormen samen, doos + OG_MARGIN) erin vallen, en de vereniging van hun dozen
## binnen de cel. Y telt niet mee (kolommen), dus op- en neergaan (pylonen) verandert niets. near(x, z, reach) = raakt een
## doos het vierkant van `reach` rond (x, z)? De kern (enemy.rs, og_near) rekent hetzelfde op dezelfde arrays.
## Bijhouden (de uitkomst blijft alleen gelijk als het raster nooit te klein is):
##  - start(): alle lichamen in de wereld van de vijanden; daarna node_added (kisten, portaal, meter-obstakels: verwerkt
##    bij de volgende sync, dus na hun setup) en node_removed (weg = uit het raster).
##  - Wat kan bewegen, kijkt sync() elke tik na (transform van het lichaam en van zijn botsvormen): geen StaticBody3D, onder
##    een AnimationMixer, onder gedrag uit OG_MOVERS, en elk nieuw lichaam de eerste OG_WATCH_NEW tikken. Zo'n lichaam staat
##    er draai-onafhankelijk in (vierkant rond zijn oorsprong, met OG_SLACK speling) en wordt pas opnieuw ingeschreven als
##    zijn oorsprong verder schoof, zijn schaal groeide of een botsvorm erin verschoof (draaien en het wiebelen van
##    LookTowardsPlayer kosten dus niets). Een vorm-resource die verandert (Shape3D.changed) zet zijn lichamen opnieuw.
##  - Een gewoon kaartobject dat later toch verschuift, draait of op laag Object komt, ziet het raster niet: meld het met
##    moved(body). `-- --obst-check` vraagt toch en telt missers (moet 0 zijn) en verouderde lichamen.
##  - Oneindige vormen (WorldBoundaryShape3D e.d.): zolang er een is, staat het raster uit (altijd vragen).
## Uit met `-- --no-obst-grid` (zoals versie 3: elke vijand een vraag).
const OG_CELL := 4.0                    # m per cel
const OG_MARGIN := 0.25                 # m rond elke doos (afronding, f32, schaal): ruim
const OG_PAD := 0.01                    # m bij de straal van de vijand (de capsule-vorm is op mm afgerond)
const OG_WATCH_NEW := 250               # tikken (5 s) dat een nieuw lichaam nagekeken wordt (opkomen, later neerzetten)
const OG_SLACK := 0.5                   # m speling voor de oorsprong van een lichaam dat nagekeken wordt
const OG_MAX_CELLS := 512               # per as; een grotere kaart krijgt grotere cellen
## Gedrag (Behaviours, scripts/stage/behaviours.gd) dat zijn object verplaatst, draait of schaalt.
const OG_MOVERS := ["LookTowardsPlayer", "BossPylon", "InteractableChest", "JumpPad", "InteractableMicrowave",
	"InteractableShadyGuy"]

var og_on := false                      # het raster telt (start gedaan, niet --no-obst-grid)
var og_check := false                   # -- --obst-check: wel vragen, en tellen of het raster iets zou missen
var og_cnt := PackedInt32Array()        # per cel: aantal objecten
var og_box := PackedFloat32Array()      # per cel: minx, minz, maxx, maxz (alleen geldig als og_cnt > 0)
var og_par := PackedFloat64Array()      # voor de kern: ox, oz, cel, w, h, oneindig (aantal), check, OG_PAD
var og_ox := 0.0
var og_oz := 0.0
var og_cs := OG_CELL
var og_w := 0
var og_h := 0
var og_inf := 0                         # lichamen met een oneindige vorm
var og_count := 0                       # lichamen met een doos in het raster; 0: near() meteen false (kaart zonder objecten)
# de stat_* tellen sinds start (nooit terug op 0; EnemyManager.prof_totals)
var stat_q := 0                         # vragen aan Jolt (resolve, GDScript-weg)
var stat_skip := 0                      # overgeslagen resolve-vragen (GDScript-weg)
var stat_cskip := 0                     # overgeslagen climb_hit- en spawn_blocked-vragen
var stat_would := 0                     # --obst-check: vragen die het raster zou overslaan
var stat_miss := 0                      # --obst-check: daarvan met contact of treffer (moet 0 zijn)
var stat_stale := 0                     # --obst-check: lichamen waarvan de doos niet meer klopte
var _og_world: World3D = null
var _og_tree: SceneTree = null
var _og_body := {}                      # id → [lichaam, x0, z0, x1, z1 (cellen), oneindig, vormen]
var _og_watch := {}                     # id → nakijk-item (zie _og_watch_add)
var _og_watch_l: Array = []              # dezelfde items als lijst
var _og_wdirty := true                  # _og_wb/_og_wref opnieuw bouwen en aan de kern geven (de lijst veranderde)
var _og_wb: Array = []                  # voor de kern: de nagekeken lichamen (obst_watch_set)
var _og_wref := PackedFloat64Array()    # voor de kern: hun stand bij het inschrijven (zie _og_watch_build)
var _og_ticks := 0                      # tikken sinds start (sync_tick)
## MbEnemyCore (EnemyManager zet hem als de kern er is): kijkt de bewaakte lichamen na (obst_watch_set/_tick).
var rs: Object = null
var _og_pending: Array = []             # nieuwe lichamen en botsvormen (node_added), voor de volgende sync
var _og_users := {}                     # vorm-id → {lichaam-id: true}
var _og_local := {}                     # vorm-id → lokale AABB (convex/concave, eenmalig uitgerekend)
var _og_key := -1                       # tik- en beeldnummer van de laatste sync
var _og_syncs := 0
var _og_misses: Array = []
var start_ms := 0.0                     # duur van start() (boom doorlopen, lichamen inschrijven)


## Raster bouwen voor de wereld van em (EnemyManager._ready; de kaart staat er dan al). map: voor de grenzen (of null).
func start(em: Node, map: Node) -> void:
	var args := OS.get_cmdline_user_args()
	if args.has("--no-obst-grid") or not em.is_inside_tree():
		return
	og_check = args.has("--obst-check")
	var t0 := Time.get_ticks_usec()
	_og_tree = em.get_tree()
	_og_world = em.get_viewport().find_world_3d()
	var b := AABB(Vector3(-256.0, 0.0, -256.0), Vector3(512.0, 0.0, 512.0))
	if map != null and is_instance_valid(map) and map.has_method("bounds"):
		var mb: AABB = map.bounds()
		if mb.size.x > 0.0 and mb.size.z > 0.0:
			b = mb
	b = b.grow(16.0)
	og_cs = maxf(OG_CELL, maxf(b.size.x, b.size.z) / OG_MAX_CELLS)
	og_ox = floorf(b.position.x / og_cs) * og_cs
	og_oz = floorf(b.position.z / og_cs) * og_cs
	og_w = int(ceilf((b.end.x - og_ox) / og_cs))
	og_h = int(ceilf((b.end.z - og_oz) / og_cs))
	og_cnt.resize(og_w * og_h)
	og_cnt.fill(0)
	og_box.resize(og_w * og_h * 4)     # alleen geldig waar og_cnt > 0 (_og_reg zet hem bij het eerste object)
	og_par = PackedFloat64Array([og_ox, og_oz, og_cs, og_w, og_h, 0.0, 1.0 if og_check else 0.0, OG_PAD])
	og_on = true
	# alle lichamen, gedrag en animaties in één ronde door de boom
	var bodies: Array = []
	var movers := {}
	var st: Array[Node] = [_og_tree.root]
	while not st.is_empty():
		var n: Node = st.pop_back()
		if n is PhysicsBody3D:
			bodies.append(n)
		elif n is AnimationMixer:
			var r := (n as AnimationMixer).get_node_or_null((n as AnimationMixer).root_node)
			if r:
				movers[r.get_instance_id()] = true
		elif not (n is Node3D) and n.get_script() != null and _og_is_mover_behaviour(n):
			movers[n.get_parent().get_instance_id()] = true
		st.append_array(n.get_children())
	for body in bodies:
		var id: int = body.get_instance_id()
		var mv: bool = not (body is StaticBody3D)
		var up: Node = body
		while not mv and up != null:
			mv = movers.has(up.get_instance_id())
			up = up.get_parent()
		_og_reg(body, mv)
		if mv and _og_body.has(id):
			_og_watch_add(body, -1)
	_og_tree.node_added.connect(_og_node_added)
	_og_tree.node_removed.connect(_og_node_removed)
	start_ms = (Time.get_ticks_usec() - t0) / 1000.0


## Los van de boom (EnemyManager._exit_tree): geen signalen meer; met --obst-check de telling (rc: obst_counts van de kern).
func stop(rc := PackedInt64Array()) -> void:
	if _og_tree != null:
		if _og_tree.node_added.is_connected(_og_node_added):
			_og_tree.node_added.disconnect(_og_node_added)
		if _og_tree.node_removed.is_connected(_og_node_removed):
			_og_tree.node_removed.disconnect(_og_node_removed)
	if og_on and og_check:
		var w := stat_would
		var m := stat_miss
		if rc.size() >= 4:
			w += rc[2]
			m += rc[3]
		print("OBSTGRID check: %d keer zou het raster een vraag overslaan, %d daarvan gemist (moet 0), %d verouderd, %d lichamen, %d nagekeken, start %.1f ms%s"
				% [w, m, stat_stale, _og_body.size(), _og_watch.size(), start_ms,
				(" " + str(_og_misses)) if not _og_misses.is_empty() else ""])
	og_on = false
	og_count = 0
	_og_tree = null
	_og_body.clear()
	_og_watch.clear()
	_og_watch_l.clear()
	_og_wdirty = true
	rs = null
	_og_pending.clear()
	_og_users.clear()


## Een object op laag Object is verplaatst, gedraaid, geschaald of op de laag gekomen buiten de gevallen die het raster
## zelf ziet (zie boven): bij de volgende sync opnieuw in het raster.
func moved(body: Node) -> void:
	if og_on and body is CollisionObject3D:
		_og_pending.append(body)


## Bij het begin van elke vijanden-tik: nieuwe lichamen erin, bewegende nakijken.
func sync_tick() -> void:
	if not og_on:
		return
	_og_key = Engine.get_physics_frames() * 1000003 + Engine.get_process_frames()
	_og_ticks += 1
	if not _og_pending.is_empty():
		_og_flush()
	if not _og_watch_l.is_empty():
		_og_check_watch()
	if og_check:
		_og_syncs += 1
		if _og_syncs % 10 == 0:
			_og_check_stale()


## Vóór een vraag buiten de vijanden-tik (spawn_blocked: oproepers, challenge-altaar, tests): alleen als er sinds de vorige
## sync een tik of beeld voorbij is, of er nieuwe lichamen zijn.
func sync() -> void:
	if not og_on:
		return
	var key := Engine.get_physics_frames() * 1000003 + Engine.get_process_frames()
	if key != _og_key:
		sync_tick()
	elif not _og_pending.is_empty():
		_og_flush()


## Ligt binnen `reach` van (x, z) een doos van een object? Zonder raster, met een oneindige vorm of een vreemde plek: ja.
## Dezelfde rekensom in de kern (enemy.rs og_near): verander ze samen.
func near(x: float, z: float, reach: float) -> bool:
	if not og_on or og_inf > 0 or not is_finite(x) or not is_finite(z):
		return true
	if og_count == 0:
		return false
	var wm := float(og_w - 1)
	var x0 := int(clampf(floorf((x - reach - og_ox) / og_cs), 0.0, wm))
	var x1 := int(clampf(floorf((x + reach - og_ox) / og_cs), 0.0, wm))
	var hm := float(og_h - 1)
	var z0 := int(clampf(floorf((z - reach - og_oz) / og_cs), 0.0, hm))
	var z1 := int(clampf(floorf((z + reach - og_oz) / og_cs), 0.0, hm))
	var lx := x - reach
	var hx := x + reach
	var lz := z - reach
	var hz := z + reach
	for cz in range(z0, z1 + 1):
		var k := cz * og_w + x0
		for _cx in range(x0, x1 + 1):
			if og_cnt[k] > 0:
				var bi := k * 4
				if og_box[bi] <= hx and og_box[bi + 2] >= lx and og_box[bi + 1] <= hz and og_box[bi + 3] >= lz:
					return true
			k += 1
	return false


# ---------------------------------------------------------------- intern

func _og_is_mover_behaviour(n: Node) -> bool:
	var nm := String(n.name)
	for cls in OG_MOVERS:
		if nm == "mb_" + cls or nm == "map_" + cls:
			return true
	return false


func _og_node_added(n: Node) -> void:
	if n is CollisionObject3D or n is CollisionShape3D or n is CollisionPolygon3D:
		_og_pending.append(n)


func _og_node_removed(n: Node) -> void:
	if n is CollisionObject3D:
		var id := n.get_instance_id()
		if _og_body.has(id):
			_og_unreg(id)
		if _og_watch.has(id):
			_og_watch_drop(id)
	elif n is CollisionShape3D or n is CollisionPolygon3D:
		# een botsvorm van een bewaakt lichaam gaat weg: bij de volgende sync opnieuw (anders vraagt het nakijken een
		# eigenaar die er niet meer is: een ERROR-regel van Godot)
		var b := n.get_parent()
		if b != null and _og_watch.has(b.get_instance_id()):
			_og_pending.append(b)


func _og_flush() -> void:
	var pend := _og_pending
	_og_pending = []
	var done := {}
	for n in pend:
		if not is_instance_valid(n) or not (n as Node).is_inside_tree():
			continue
		var b: Node = n if n is CollisionObject3D else (n as Node).get_parent()
		if not (b is PhysicsBody3D):
			continue
		var id := b.get_instance_id()
		if done.has(id):
			continue
		done[id] = true
		_og_reg(b, true)                # nieuw lichaam: eerst nakijken (rond de oorsprong)
		if not _og_body.has(id):
			if _og_watch.has(id):
				_og_watch_drop(id)
		elif _og_watch.has(id):
			_og_watch_add(b, _og_watch[id][5])     # al bewaakt: eigenaars en transforms opnieuw (een botsvorm kwam of ging)
		else:
			_og_watch_add(b, -1 if (not (b is StaticBody3D) or _og_is_mover(b)) else _og_ticks + OG_WATCH_NEW)


## Gedrag uit OG_MOVERS of een AnimationMixer bij het lichaam of een voorouder?
func _og_is_mover(b: Node) -> bool:
	var up := b
	while up != null:
		for c in up.get_children():
			if c is AnimationMixer:
				return true
			if not (c is Node3D) and c.get_script() != null and _og_is_mover_behaviour(c):
				return true
		up = up.get_parent()
	return false


## Nakijken: [lichaam, oorsprong en |basis|² (Frobenius) bij het inschrijven, vorm-eigenaars, hun transforms, tot welke
## tik (-1: altijd), id]. Ook in _og_watch_l (de lijst die elke tik wordt doorgelopen).
func _og_watch_add(b: CollisionObject3D, until: int) -> void:
	var gx := b.global_transform
	var owners := b.get_shape_owners()
	var ox: Array = []
	for o in owners:
		ox.append(b.shape_owner_get_transform(o))
	var id := b.get_instance_id()
	if _og_watch.has(id):
		_og_watch_drop(id)
	# |basis|² met 1e-5 speling: f32 tegen f64 (de kern rekent in f64); zo weinig groei valt binnen OG_MARGIN
	var w: Array = [b, gx.origin, _og_fro2(gx.basis) * (1.0 + 1e-5), owners, ox, until, id]
	_og_watch[id] = w
	_og_watch_l.append(w)
	_og_wdirty = true


func _og_watch_drop(id: int) -> void:
	var w: Array = _og_watch[id]
	_og_watch.erase(id)
	_og_watch_l.erase(w)
	_og_wdirty = true


## |basis|² (Frobenius): sqrt hiervan is altijd >= hoe ver de basis een punt kan rekken (de grootste singuliere waarde),
## ook bij scheve of ongelijke schaal.
static func _og_fro2(bs: Basis) -> float:
	return bs.x.length_squared() + bs.y.length_squared() + bs.z.length_squared()


## Een bewaakt lichaam staat er rond zijn oorsprong in, met de straal van zijn verste vormpunt (zie _og_fp, rond): draaien
## (LookTowardsPlayer elk beeld, een kist bij het neerzetten) verandert dan niets. Opnieuw inschrijven alleen als de
## oorsprong meer dan OG_SLACK verschoof, de basis groter werd of een botsvorm binnen het lichaam verschoof. Met de
## Rust-kern kijkt die na (obst_watch_tick, met de lijst van obst_watch_set: veel minder per lichaam), anders deze lus.
func _og_check_watch() -> void:
	if _og_ticks % 50 == 0:
		for w in _og_watch_l.duplicate():
			if w[5] >= 0 and w[5] <= _og_ticks:
				_og_watch_drop(w[6])          # nieuw lichaam lang genoeg nagekeken
	if _og_watch_l.is_empty():
		return
	if rs != null:
		if _og_wdirty:
			_og_watch_build()
		var mv: PackedInt32Array = rs.obst_watch_tick()
		if not mv.is_empty():
			var redo: Array = []
			for k in mv:
				redo.append(_og_watch_l[k])
			for w in redo:
				_og_watch_redo(w)
		return
	var ws := _og_watch_l.duplicate()
	for w in ws:
		var b: Variant = w[0]
		if not is_instance_valid(b) or not _og_body.has(w[6]):
			_og_watch_redo(w)
			continue
		var body := b as CollisionObject3D
		var gx := body.global_transform
		var moved: bool = gx.origin.distance_squared_to(w[1]) > OG_SLACK * OG_SLACK or _og_fro2(gx.basis) > w[2]
		if not moved:
			var owners: PackedInt32Array = w[3]
			var ox: Array = w[4]
			for q in owners.size():
				if body.shape_owner_get_transform(owners[q]) != ox[q]:
					moved = true
					break
		if moved:
			_og_watch_redo(w)


## Bewaakt lichaam opnieuw inschrijven (of weg als het er niet meer is).
func _og_watch_redo(w: Array) -> void:
	var b: Variant = w[0]
	if not is_instance_valid(b) or not _og_body.has(w[6]):
		if _og_watch.has(w[6]):
			_og_watch_drop(w[6])
		return
	var until: int = w[5]
	_og_reg(b as Node, true)
	if _og_body.has(w[6]):
		_og_watch_add(b as CollisionObject3D, until)
	elif _og_watch.has(w[6]):
		_og_watch_drop(w[6])


## De nakijk-lijst voor de kern (obst_watch_set, één keer per wijziging): de lichamen en per lichaam [oorsprong x, y, z,
## |basis|², OG_SLACK², aantal eigenaars, dan per eigenaar zijn id en zijn transform (basis.x, basis.y, basis.z, origin:
## 12 getallen)].
func _og_watch_build() -> void:
	_og_wb.clear()
	_og_wref.resize(0)
	for w in _og_watch_l:
		_og_wb.append(w[0])
		var o: Vector3 = w[1]
		var owners: PackedInt32Array = w[3]
		var ox: Array = w[4]
		_og_wref.append_array([o.x, o.y, o.z, w[2], OG_SLACK * OG_SLACK, owners.size()])
		for q in owners.size():
			var t: Transform3D = ox[q]
			_og_wref.append_array([owners[q], t.basis.x.x, t.basis.x.y, t.basis.x.z, t.basis.y.x, t.basis.y.y, t.basis.y.z,
				t.basis.z.x, t.basis.z.y, t.basis.z.z, t.origin.x, t.origin.y, t.origin.z])
	_og_wdirty = false
	if rs != null:
		rs.obst_watch_set(_og_wb, _og_wref)


## Lichaam (opnieuw) in het raster: alleen op laag Object, in de wereld van de vijanden, geen Area3D. round: bewaakt
## lichaam, vierkant rond de oorsprong (zie _og_check_watch); anders de doos van zijn vormen.
func _og_reg(b: Node, round := false) -> void:
	var id := b.get_instance_id()
	if _og_body.has(id):
		_og_unreg(id)
	if not (b is PhysicsBody3D) or not b.is_inside_tree():
		return
	var body := b as CollisionObject3D
	if (body.collision_layer & MASK_OBJECT) == 0 or body.get_world_3d() != _og_world:
		return
	var shapes: Array = []
	var fp := _og_fp(body, shapes, round)
	# [lichaam, x0, z0, x1, z1 (cellen), oneindig, vormen]
	var e: Array = [body, 0, 0, -1, -1, fp[4] > 0.0, shapes]
	if fp[4] > 0.0:
		og_inf += 1
		og_par[5] = og_inf
	elif fp[0] <= fp[2]:
		og_count += 1
		var wm := float(og_w - 1)
		var hm := float(og_h - 1)
		var x0 := int(clampf(floorf((fp[0] - og_ox) / og_cs), 0.0, wm))
		var x1 := int(clampf(floorf((fp[2] - og_ox) / og_cs), 0.0, wm))
		var z0 := int(clampf(floorf((fp[1] - og_oz) / og_cs), 0.0, hm))
		var z1 := int(clampf(floorf((fp[3] - og_oz) / og_cs), 0.0, hm))
		e[1] = x0
		e[2] = z0
		e[3] = x1
		e[4] = z1
		for cz in range(z0, z1 + 1):
			var lo_z := og_oz + cz * og_cs if cz > 0 else -INF
			var hi_z := og_oz + (cz + 1) * og_cs if cz < og_h - 1 else INF
			for cx in range(x0, x1 + 1):
				var lo_x := og_ox + cx * og_cs if cx > 0 else -INF
				var hi_x := og_ox + (cx + 1) * og_cs if cx < og_w - 1 else INF
				var k := cz * og_w + cx
				var bi := k * 4
				# de doos binnen deze cel (aan de rand van het raster naar buiten open), samen met wat er al is
				if og_cnt[k] == 0:
					og_box[bi] = maxf(fp[0], lo_x)
					og_box[bi + 1] = maxf(fp[1], lo_z)
					og_box[bi + 2] = minf(fp[2], hi_x)
					og_box[bi + 3] = minf(fp[3], hi_z)
				else:
					og_box[bi] = minf(og_box[bi], maxf(fp[0], lo_x))
					og_box[bi + 1] = minf(og_box[bi + 1], maxf(fp[1], lo_z))
					og_box[bi + 2] = maxf(og_box[bi + 2], minf(fp[2], hi_x))
					og_box[bi + 3] = maxf(og_box[bi + 3], minf(fp[3], hi_z))
				og_cnt[k] += 1
	_og_body[id] = e
	for s in shapes:
		var sid: int = (s as Shape3D).get_instance_id()
		if not _og_users.has(sid):
			_og_users[sid] = {}
			(s as Shape3D).changed.connect(_og_shape_changed.bind(sid))
		_og_users[sid][id] = true


func _og_unreg(id: int) -> void:
	var e: Array = _og_body[id]
	_og_body.erase(id)
	if e[5]:
		og_inf -= 1
		og_par[5] = og_inf
		return
	if e[3] >= e[1]:
		og_count -= 1
	for cz in range(e[2], e[4] + 1):
		for cx in range(e[1], e[3] + 1):
			og_cnt[cz * og_w + cx] -= 1      # 0: de doos van de cel telt niet meer (en wordt bij het volgende object nieuw)


func _og_shape_changed(sid: int) -> void:
	_og_local.erase(sid)
	if not og_on or not _og_users.has(sid):
		return
	for id in _og_users[sid]:
		if _og_body.has(id):
			var b: Variant = _og_body[id][0]
			if is_instance_valid(b):
				_og_pending.append(b)


## XZ-doos van alle botsvormen van een lichaam + OG_MARGIN: [minx, minz, maxx, maxz, oneindig (1/0)]. round: in plaats
## daarvan een vierkant rond de oorsprong van het lichaam met straal R x sigma + OG_MARGIN + OG_SLACK, R = verste punt van
## de vormen in de ruimte van het lichaam (draai-onafhankelijk, voor bewaakte lichamen).
func _og_fp(b: CollisionObject3D, shapes: Array, round := false) -> PackedFloat64Array:
	var gx := b.global_transform
	var x0 := INF
	var z0 := INF
	var x1 := -INF
	var z1 := -INF
	var inf := 0.0
	var far := 0.0
	for o in b.get_shape_owners():
		var ot := b.shape_owner_get_transform(o)
		var xf := gx * ot
		for k in b.shape_owner_get_shape_count(o):
			var s := b.shape_owner_get_shape(o, k)
			if s == null:
				continue
			shapes.append(s)
			var la: Variant = _og_local_aabb(s)
			if la == null:
				inf = 1.0
				continue
			var wa := _og_world_aabb(xf, la)
			x0 = minf(x0, wa.position.x)
			z0 = minf(z0, wa.position.z)
			x1 = maxf(x1, wa.end.x)
			z1 = maxf(z1, wa.end.z)
			if round:
				var oa: AABB = ot * (la as AABB)
				if not _og_uniform(ot.basis):
					oa = _og_world_aabb(ot, la)
				for c in 8:
					far = maxf(far, oa.get_endpoint(c).length())
	if round and x0 <= x1:
		var h := far * sqrt(_og_fro2(gx.basis)) + OG_MARGIN + OG_SLACK
		return PackedFloat64Array([gx.origin.x - h, gx.origin.z - h, gx.origin.x + h, gx.origin.z + h, inf])
	return PackedFloat64Array([x0 - OG_MARGIN, z0 - OG_MARGIN, x1 + OG_MARGIN, z1 + OG_MARGIN, inf])


## Gelijkmatige schaal zonder scheefheid (dan is de omgezette doos precies wat Jolt heeft)?
static func _og_uniform(bs: Basis) -> bool:
	var sx := bs.x.length()
	var sy := bs.y.length()
	var sz := bs.z.length()
	var tol := 1e-4 * maxf(sx, maxf(sy, sz))
	return absf(sx - sy) <= tol and absf(sx - sz) <= tol and absf(bs.x.dot(bs.y)) <= tol * sx \
			and absf(bs.x.dot(bs.z)) <= tol * sx and absf(bs.y.dot(bs.z)) <= tol * sx


## De doos in de wereld. Gelijkmatige schaal zonder scheefheid: de doos van de omgezette doos (precies). Anders ook een
## bol om de oorsprong van de vorm met de grootste schaal (Jolt maakt een schaal soms gelijkmatig).
static func _og_world_aabb(xf: Transform3D, la: AABB) -> AABB:
	var wa: AABB = xf * la
	if _og_uniform(xf.basis):
		return wa
	var far := 0.0
	for c in 8:
		far = maxf(far, la.get_endpoint(c).length())
	var r := far * maxf(xf.basis.x.length(), maxf(xf.basis.y.length(), xf.basis.z.length()))
	return wa.merge(AABB(xf.origin - Vector3(r, r, r), Vector3(r, r, r) * 2.0))


## Lokale doos van een vorm, of null (oneindig of onbekend: dan altijd vragen).
func _og_local_aabb(s: Shape3D) -> Variant:
	if s is BoxShape3D:
		var h := (s as BoxShape3D).size * 0.5
		return AABB(-h, h * 2.0)
	if s is SphereShape3D:
		var r := (s as SphereShape3D).radius
		return AABB(Vector3(-r, -r, -r), Vector3(r, r, r) * 2.0)
	if s is CapsuleShape3D:
		var c := s as CapsuleShape3D
		var hh := maxf(c.height, 2.0 * c.radius) * 0.5
		return AABB(Vector3(-c.radius, -hh, -c.radius), Vector3(c.radius * 2.0, hh * 2.0, c.radius * 2.0))
	if s is CylinderShape3D:
		var y := s as CylinderShape3D
		return AABB(Vector3(-y.radius, -y.height * 0.5, -y.radius), Vector3(y.radius * 2.0, y.height, y.radius * 2.0))
	var sid := s.get_instance_id()
	if _og_local.has(sid):
		return _og_local[sid]
	var pts := PackedVector3Array()
	if s is ConvexPolygonShape3D:
		pts = (s as ConvexPolygonShape3D).points
	elif s is ConcavePolygonShape3D:
		pts = (s as ConcavePolygonShape3D).get_faces()
	elif s is HeightMapShape3D:
		var hm := s as HeightMapShape3D
		var lo := 0.0
		var hi := 0.0
		for v in hm.map_data:
			lo = minf(lo, v)
			hi = maxf(hi, v)
		var a := AABB(Vector3(-(hm.map_width - 1) * 0.5, lo, -(hm.map_depth - 1) * 0.5),
				Vector3(hm.map_width - 1, hi - lo, hm.map_depth - 1))
		_og_local[sid] = a
		return a
	else:
		return null
	if pts.is_empty():
		_og_local[sid] = AABB()
		return AABB()
	var a2 := AABB(pts[0], Vector3.ZERO)
	for v in pts:
		a2 = a2.expand(v)
	_og_local[sid] = a2
	return a2


## --obst-check: het raster zou deze vraag overslaan; vond Jolt toch iets, dan is dat een misser.
func _og_checked(hit: bool, what: String, p: Vector3) -> void:
	stat_would += 1
	if hit:
		stat_miss += 1
		if _og_misses.size() < 5:
			_og_misses.append("%s bij (%.2f, %.2f)" % [what, p.x, p.z])


## --obst-check: klopt de doos van elk lichaam nog (iets dat het raster niet zag bewegen)? Zo niet: tellen en herstellen.
func _og_check_stale() -> void:
	for id in _og_body.keys():
		var e: Array = _og_body[id]
		var b: Variant = e[0]
		if not is_instance_valid(b) or e[5]:
			continue
		var fp := _og_fp(b as CollisionObject3D, [], _og_watch.has(id))
		if fp[0] > fp[2]:
			continue
		var x0 := int(clampf(floorf((fp[0] - og_ox) / og_cs), 0.0, float(og_w - 1)))
		var x1 := int(clampf(floorf((fp[2] - og_ox) / og_cs), 0.0, float(og_w - 1)))
		var z0 := int(clampf(floorf((fp[1] - og_oz) / og_cs), 0.0, float(og_h - 1)))
		var z1 := int(clampf(floorf((fp[3] - og_oz) / og_cs), 0.0, float(og_h - 1)))
		var inside: bool = x0 >= e[1] and x1 <= e[3] and z0 >= e[2] and z1 <= e[4]
		if inside:
			for cz in range(z0, z1 + 1):
				for cx in range(x0, x1 + 1):
					var bi := (cz * og_w + cx) * 4
					var lo_x := og_ox + cx * og_cs if cx > 0 else -INF
					var hi_x := og_ox + (cx + 1) * og_cs if cx < og_w - 1 else INF
					var lo_z := og_oz + cz * og_cs if cz > 0 else -INF
					var hi_z := og_oz + (cz + 1) * og_cs if cz < og_h - 1 else INF
					# 1 mm speling: og_box is f32 (afgerond), fp is f64
					if og_box[bi] > maxf(fp[0], lo_x) + 1e-3 or og_box[bi + 1] > maxf(fp[1], lo_z) + 1e-3 \
							or og_box[bi + 2] < minf(fp[2], hi_x) - 1e-3 or og_box[bi + 3] < minf(fp[3], hi_z) - 1e-3:
						inside = false
		if not inside:
			stat_stale += 1
			if _og_misses.size() < 5:
				_og_misses.append("verouderd: %s" % (b as Node).get_path())
			_og_reg(b as Node, _og_watch.has(id))
