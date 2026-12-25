extends Node3D
## Statische kaartobjecten samen tekenen (P2-6): bomen, stenen, struiken, stammen en tegelobjecten per (mesh, materiaal)
## en brok in één MultiMeshInstance3D. Het origineel voegt zijn statische objecten ook samen, met
## StaticBatchingUtility.Combine (RandomObjectPlacer.c r. 692-696, GenerateTileObjects.c r. 631-635,
## ProceduralTileGeneration.c r. 400-404) [B]; welke prefabs daar isStatic zijn staat niet in de export [O].
## Map.build roept batch() aan na alle objecten. Wat blijft zoals het was:
##   - de node-boom: Map/Objects, TileObjects en Interactables met dezelfde directe kinderen; elke prefab houdt zijn
##     MeshInstance3D, botsvormen (gewone nodes), metadata en minimap-pictogram (render-laag 20, losse node). Alleen
##     tekent de MeshInstance3D niet meer zelf (render-laag 0); zijn MultiMesh staat ernaast in Map/StaticBatch;
##   - het beeld: dezelfde mesh, hetzelfde materiaal met de omlijning (next_pass), dezelfde transform als exemplaar.
##     Alleen exemplaren met (bijna) gelijke schaal (kleinste / grootste >= 0,9, Godots eigen grens voor de normalen) en
##     zonder spiegeling, anders zou Godot de normalen of de achterkant anders rekenen [A: Godot-bron, hier niet na te
##     lezen]. Schermfoto's met en zonder samenvoegen: gemiddeld < 0,01/255 verschil, alleen LOD-randjes (namaak, pc);
##   - camera_fade.gd: lift(mi) haalt een object zolang uit zijn MultiMesh (de node tekent dan zelf, doorzichtig),
##     drop(mi) zet het terug;
##   - een object dat verborgen wordt (visible) of uit de boom gaat, verdwijnt ook uit zijn MultiMesh.
## Niet samengevoegd: Interactables (openen, breken, bewegen), prefabs met gedrag (Behaviours, LookTowardsPlayer), met
## animatie, skelet of bewegend lichaam, en Boulder (rolt in het origineel: geen isStatic [A]). Een script dat later een
## samengevoegd object verplaatst, roept eerst unbatch(mi) aan.
## Brokken: per (mesh, materiaal) zo groot dat één tekenopdracht ~TARGET_TRIS driehoeken heeft (kaart in 1, 2x2, 4x4 of
## 8x8 vakken) [A]: weinig tekenopdrachten (pc: draws -50 tot -60 %, render-CPU -11 tot -17 %) [M]. De prijs: Godot
## cullt binnen een MultiMesh niet per exemplaar en kiest één LOD voor het hele brok (dichtste punt, dus bijna altijd
## LOD0; een kaartbreed brok bevat de camera). Echte driehoeken daardoor ~1,7x (pc, LOW_END, 7 momenten: 94k -> 159k;
## LOD uit 155k -> 212k) [M]. Godots teller (RENDER_INFO_PRIMITIVES_IN_FRAME, 'tri' in [perf]) telt bij een MultiMesh
## met een LOD-mesh maar één exemplaar [M]: 'tri' met en zonder samenvoegen niet vergelijken.
## Alleen LOW_END (Switch): mist-cull. Een brok waarvan het dichtste punt dieper ligt dan 2,302 / mistdichtheid + 10 m is
## voor >= 99,5 % mist (Unity ExponentialSquared, mb_toon.gdshader) en gaat uit, maar alleen als het tegen de grond of een
## wand staat: een straal van de camera over de bovenkant van het brok verlaat de kaart onder de bovenste tegels (daar
## staan de randwanden, EdgeBot/EdgeTop), nooit tegen de lucht. De minimap (eigen camera, laag 20) merkt er niets van.
## Alleen LOW_END, ook voor losse objecten (Quality "fog_cull_objects", plan30 D1/T2; EIGEN KEUZE [A]): elke MeshInstance3D onder
## Interactables, Objects en TileObjects die niet samengevoegd is en alleen mist-shaders heeft (mb_toon*, met de omlijning
## mb_outline) gaat met dezelfde regel uit (een bol om het object in plaats van de AABB van een brok), via render-laag 0
## (`visible` blijft van de spelcode). Niet: minimap-pictogrammen (laag 20), mb_icon (bakens zonder mist), forcefield en
## effecten (andere shaders), objecten met een zichtafstand. Later gemaakte prefabs (quest-voorwerpen) doen mee via
## child_entered_tree. Kost per ronde één lus over de losse objecten (cull_loose).
## Uit met "-- --no-static-batch" (alles), "-- --no-fog-cull" (alleen de mist-cull).

const QUALITY := preload("res://scripts/core/quality.gd")
const ObjectPlacer := preload("res://scripts/map/object_placer.gd")

const META := "mb_batch"                       # op een samengevoegde MeshInstance3D: zijn plek (zie E_*)
const GROUPS: Array[String] = ["Objects", "TileObjects"]
const DYNAMIC: Array[String] = ["Boulder"]    # MonoBehaviours die hun object bewegen (Boulder.Update rolt) [B]
const TARGET_TRIS := 1500                      # driehoeken per tekenopdracht waarboven een brok gesplitst wordt [A]
const MAX_SPLIT := 3                           # hooguit 2^3 x 2^3 vakken (Forest: 75 m)
const FOG_DEPTH := 2.302                       # exp(-(dichtheid x diepte)^2) = 0,005 bij dichtheid x diepte = 2,302
const FOG_MARGIN := 10.0                       # m extra (diagnose perf-render)
const CULL_EVERY := 4                          # beelden tussen twee mist-cull-rondes (eerder als de camera draait of loopt)
const CULL_TURN := 0.9986                      # cos 3 graden
const CULL_MOVE := 4.0                         # m
const CULL_BACK := 5.0                         # m dichterbij voordat een verborgen brok weer aan gaat (geen geflikker)
const AWAY := Vector3(0.0, -100000.0, 0.0)    # een exemplaar dat even los is: ver onder de kaart, buiten elk beeld
const LOOSE_GROUPS: Array[String] = ["Interactables", "Objects", "TileObjects"]   # mist-cull voor losse objecten (T2)
const LOOSE_MARGIN := 2.0                      # m extra om de bol (draaiende of geanimeerde modellen, zwevende quest-voorwerpen)
const LOOSE_REFRESH := 2                       # zoveel losse objecten per ronde opnieuw meten (wie toch beweegt, loopt bij)

const PROCESS_PRIORITY := 100       # na de speler en de camera (prioriteit 0): lager loopt eerder, bij gelijke volgorde in de boom
enum { E_CHUNK, E_IDX, E_LAYERS, E_XFORM, E_LIFTED, E_SB, E_MI, E_HIDDEN, E_OUT, E_CUR }


## Eén MultiMesh met een eigen kopie van zijn buffer. Een exemplaar verplaatsen = de hele buffer opnieuw sturen: een
## MultiMesh die met .buffer gevuld is, leest bij set_instance_transform eerst zijn buffer van de GPU terug (Godot RD
## _multimesh_make_local: wachten op de GPU, op de Switch een hapering) [A: Godot-bron].
class Chunk extends RefCounted:
	var mm: MultiMesh
	var buf := PackedFloat32Array()

	func put(i: int, x: Transform3D) -> void:
		var o := i * 12
		# volgorde van MultiMesh.buffer: basis.x.x, basis.y.x, basis.z.x, origin.x, ... (rij voor rij)
		buf[o] = x.basis.x.x
		buf[o + 1] = x.basis.y.x
		buf[o + 2] = x.basis.z.x
		buf[o + 3] = x.origin.x
		buf[o + 4] = x.basis.x.y
		buf[o + 5] = x.basis.y.y
		buf[o + 6] = x.basis.z.y
		buf[o + 7] = x.origin.y
		buf[o + 8] = x.basis.x.z
		buf[o + 9] = x.basis.y.z
		buf[o + 10] = x.basis.z.z
		buf[o + 11] = x.origin.z

var enabled := true
var stats := {}
var _mmis: Array[MultiMeshInstance3D] = []
var _entries: Array = []
# mist-cull: alleen gesplitste MultiMeshes (een kaartbrede bevat de camera); midden en halve maat van de AABB
var _cull: Array[MultiMeshInstance3D] = []
var _cc := PackedVector3Array()
var _ce := PackedVector3Array()
var _hid := PackedByteArray()
var _z0 := INF
var _ytop := 0.0
var _ylo := INF                  # laagste en hoogste punt van de brokken voor de mist-cull
var _yhi := -INF
var _sq_lo := Vector2.ZERO
var _sq_hi := Vector2.ZERO
var _frame := 0
var _last_o := Vector3.INF
var _last_f := Vector3.ZERO
# mist-cull voor losse objecten (LOW_END, T2): per object een bol in wereldcoördinaten; 1 in _lh = nu verborgen (render-laag 0),
# met zijn eigen lagen in _ll. Een object dat de boom uit gaat, krijgt straal -1 (overslaan).
var _map: Node3D = null
var _loose_ready := false
var _loose: Array[MeshInstance3D] = []
var _lc := PackedVector3Array()
var _lr := PackedFloat32Array()
var _lh := PackedByteArray()
var _ll := PackedInt32Array()
var _lhid_n := 0
var _lylo := INF
var _lyhi := -INF
var _lnext := 0
var _pending: Array[Node] = []
# per prefab-scène (scene_file_path): {"skipped", "meshes": [[NodePath, sleutel, mesh, ovr, overlay, laag, schaduw, lod]]}
static var _plans := {}


# ================================================================ afspraak

## Na de kaartbouw: voegt de statische objecten van de kaart samen. Terug: de node Map/StaticBatch, of null (uit met
## -- --no-static-batch). Tellers in map.stats (batch_objects, batch_multimeshes, batch_skipped, t_batch_ms).
static func batch(map: Node3D) -> Node3D:
	var args := OS.get_cmdline_user_args()
	if args.has("--no-static-batch"):
		return null
	var t0 := Time.get_ticks_usec()
	var sb: Node3D = (load("res://scripts/map/static_batcher.gd") as GDScript).new()
	sb.name = "StaticBatch"
	sb.top_level = true                # de exemplaren staan in wereldcoördinaten
	sb.process_mode = Node.PROCESS_MODE_ALWAYS
	sb.process_priority = PROCESS_PRIORITY     # de mist-cull leest de camera van dit beeld, niet van het vorige
	map.add_child(sb)
	sb.call("_build", map, not args.has("--no-fog-cull") and QUALITY.low_end())
	var st: Dictionary = sb.get("stats")
	st["t_batch_ms"] = (Time.get_ticks_usec() - t0) / 1000.0
	var ms: Variant = map.get("stats")
	if ms is Dictionary:
		(ms as Dictionary).merge(st, true)
	if OS.has_feature("switch_nx") or float(QUALITY.value("perf_log", 0.0)) > 0.0:
		print("[batch] %d objecten in %d MultiMeshes (%d met mist-cull), %d los, %.1f ms" % [st["batch_objects"],
			st["batch_multimeshes"], st["batch_cullable"], st["batch_skipped"], st["t_batch_ms"]])
	return sb


## Is deze MeshInstance3D samengevoegd (en tekent hij nu via zijn MultiMesh)?
static func is_batched(mi: MeshInstance3D) -> bool:
	var e := _entry(mi)
	return not e.is_empty() and _in_mm(e)


## camera_fade.gd: het object tekent zichzelf (doorzichtig) zolang het voor de camera staat; zijn exemplaar in de
## MultiMesh is zolang weg. Niets als het object niet samengevoegd is.
static func lift(mi: MeshInstance3D) -> void:
	var e := _entry(mi)
	if not e.is_empty() and not bool(e[E_LIFTED]):
		e[E_LIFTED] = true
		_apply(e)


## Terug in de MultiMesh (camera_fade.gd, na de vervaging).
static func drop(mi: MeshInstance3D) -> void:
	var e := _entry(mi)
	if not e.is_empty() and bool(e[E_LIFTED]):
		e[E_LIFTED] = false
		_apply(e)


## Voorgoed los: de node tekent weer zelf (voor een script dat het object gaat bewegen).
static func unbatch(mi: MeshInstance3D) -> void:
	var e := _entry(mi)
	if not e.is_empty():
		e[E_OUT] = true
		_apply(e)
		mi.remove_meta(META)


## Alles terug naar losse nodes (uit) of weer samengevoegd (aan): voor A/B-metingen en beeldvergelijking.
func set_enabled(on: bool) -> void:
	if on == enabled:
		return
	enabled = on
	for e in _entries:
		_apply(e)
	for m in _mmis:
		m.visible = on
	_hid.fill(0)
	if not on:
		restore_loose()
	_last_o = Vector3.INF


## Hoeveel MultiMeshes de mist-cull nu verbergt.
func culled_count() -> int:
	var n := 0
	for h in _hid:
		n += h
	return n


# ================================================================ bouwen

func _build(map: Node3D, fog_cull: bool) -> void:
	_map = map
	var b: AABB = map.call("bounds") if map.has_method("bounds") else AABB()
	_sq_lo = Vector2(b.position.x, b.position.z)
	_sq_hi = Vector2(b.end.x, b.end.z)
	_ytop = b.end.y
	var size := maxf(b.size.x, b.size.z)
	var sd: Variant = map.get("stage_data")
	var fog := float((sd as Dictionary).get("fogIntensity", 0.0)) if sd is Dictionary else 0.0
	_z0 = FOG_DEPTH / fog + FOG_MARGIN if fog > 0.0 else INF
	var groups := {}
	var skipped := 0
	for gname in GROUPS:
		var g := map.get_node_or_null(gname)
		if g == null:
			continue
		for root in g.get_children():
			skipped += _collect(root, groups)
	var objects := 0
	for key in groups:
		var gr: Dictionary = groups[key]
		var mis: Array = gr["mis"]
		objects += mis.size()
		# vakken per as: verdubbelen zolang er per vak nog TARGET_TRIS driehoeken overblijven
		var n := 1
		var tris := float(_tris(gr["mesh"])) * mis.size()
		while n < (1 << MAX_SPLIT) and tris / float(4 * n * n) >= TARGET_TRIS:
			n *= 2
		var cells := {}
		for mi: MeshInstance3D in mis:
			var p := mi.global_position
			var ck := 0
			if n > 1 and size > 0.0:
				ck = clampi(floori((p.x - _sq_lo.x) / size * n), 0, n - 1) * n \
						+ clampi(floori((p.z - _sq_lo.y) / size * n), 0, n - 1)
			if not cells.has(ck):
				cells[ck] = []
			(cells[ck] as Array).append(mi)
		for ck in cells:
			_make(gr, cells[ck], n > 1)
	stats = {"batch_objects": objects, "batch_multimeshes": _mmis.size(), "batch_skipped": skipped,
		"batch_cullable": _cull.size()}
	set_process(fog_cull)     # cull_now() en cull_loose() kunnen ook zonder (tests); de losse objecten ook zonder brokken


## De MeshInstance3D's van één prefab die stil staan, per sleutel in groups. Terug: hoeveel er niet in mogen.
## Wat er in een prefab samengevoegd mag worden, hangt alleen van de prefab af (zelfde nodes, gedrag, materialen): dat
## wordt één keer per scène uitgezocht (_plans); per exemplaar blijft alleen de schaal over.
func _collect(root: Node, groups: Dictionary) -> int:
	if not (root is Node3D) or not (root as Node3D).visible:
		return 0
	var path := root.scene_file_path
	var plan: Dictionary = _plans.get(path, {}) if path != "" else {}
	if plan.is_empty():
		plan = _plan(root)
		if path != "":
			_plans[path] = plan
	var skipped: int = plan["skipped"]
	for p: Array in plan["meshes"]:
		var mi := root.get_node_or_null(p[0]) as MeshInstance3D
		if mi == null or mi.layers != int(p[5]):
			skipped += 1
			continue
		# per exemplaar: (bijna) gelijke schaal en geen spiegeling, zoals Godot zelf de normalen kiest
		var bs := mi.global_transform.basis
		var sc := bs.get_scale().abs()
		var mx := maxf(sc.x, maxf(sc.y, sc.z))
		if mx <= 0.0 or minf(sc.x, minf(sc.y, sc.z)) / mx < 0.9 or bs.determinant() <= 0.0:
			skipped += 1
			continue
		var key: String = p[1]
		if not groups.has(key):
			groups[key] = {"mesh": p[2], "ovr": p[3], "overlay": p[4], "layers": p[5], "shadow": p[6], "lod": p[7], "mis": []}
		(groups[key]["mis"] as Array).append(mi)
	return skipped


## Eén prefab doorlopen: welke MeshInstance3D's kunnen in een MultiMesh, met hun sleutel (mesh, materiaal, laag, schaduw).
## Niet: een prefab die beweegt (animatie, skelet, bewegend lichaam, DYNAMIC), een node met gedrag erboven (Behaviours,
## LookTowardsPlayer: een losse Node met script), een minimap-pictogram, skin, doorzichtigheid, zichtafstand, of per
## vlak een ander materiaal dan de mesh (een MultiMesh kent alleen één material_override).
func _plan(root: Node) -> Dictionary:
	var all := root.find_children("*", "MeshInstance3D", true, false).size()
	if root.has_meta("mb"):
		var mb: Dictionary = root.get_meta("mb")
		for cls in DYNAMIC:
			if mb.has(cls):
				return {"skipped": all, "meshes": []}
	var meshes: Array = []
	var stack: Array = [root, false]
	var skipped := 0
	while not stack.is_empty():
		var beh: bool = stack.pop_back()
		var n: Node = stack.pop_back()
		if n is AnimationMixer or n is Skeleton3D or n is RigidBody3D or n is CharacterBody3D \
				or n is AnimatableBody3D or n is PhysicalBone3D:
			return {"skipped": all, "meshes": []}       # beweegt: de hele prefab niet
		# gedrag (Behaviours.attach, LookTowardsPlayer) hangt als losse Node met script aan zijn object
		if n.get_script() != null and not (n is CollisionShape3D):
			beh = true
		var kids := n.get_children()
		for c in kids:
			if not (c is Node3D) and c.get_script() != null:
				beh = true
		if n is MeshInstance3D:
			var p := [] if beh else _mesh_plan(n as MeshInstance3D)
			if p.is_empty():
				if ((n as MeshInstance3D).layers & ObjectPlacer.MINIMAP_BIT) == 0:
					skipped += 1
			else:
				p[0] = root.get_path_to(n)
				meshes.append(p)
		for c in kids:
			if c is Node3D and (c as Node3D).visible:
				stack.append(c)
				stack.append(beh)
	return {"skipped": skipped, "meshes": meshes}


## [NodePath (later), sleutel, mesh, ovr, overlay, laag, schaduw, lod] of [] als hij niet in een MultiMesh kan.
static func _mesh_plan(mi: MeshInstance3D) -> Array:
	var mesh := mi.mesh
	if mesh == null or mesh.get_surface_count() == 0 or mi.layers == 0 or (mi.layers & ObjectPlacer.MINIMAP_BIT) != 0:
		return []
	if mi.skin != null or mi.get_parent() is Skeleton3D or mi.transparency > 0.0 or mi.visibility_range_end > 0.0 \
			or mi.visibility_range_begin > 0.0:
		return []
	var ovr: Material = mi.material_override
	if ovr == null:
		var same := true          # elk vlak het materiaal van de mesh zelf
		var one: Material = null  # één materiaal voor alle vlakken
		for s in mesh.get_surface_count():
			var m := mi.get_surface_override_material(s)
			var own := mesh.surface_get_material(s)
			var eff: Material = m if m != null else own
			if eff != own:
				same = false
			if s == 0:
				one = eff
			elif eff != one:
				one = null
		if not same:
			if one == null:
				return []
			ovr = one
	var key := "%d:%d:%d:%d:%d:%s" % [mesh.get_instance_id(), ovr.get_instance_id() if ovr else 0,
			mi.material_overlay.get_instance_id() if mi.material_overlay else 0, mi.cast_shadow, mi.layers, mi.lod_bias]
	return [NodePath(), key, mesh, ovr, mi.material_overlay, mi.layers, mi.cast_shadow, mi.lod_bias]


## Driehoeken van een mesh (zonder de GPU-buffer terug te lezen).
static func _tris(mesh: Mesh) -> int:
	if not (mesh is ArrayMesh):
		return 500
	var am := mesh as ArrayMesh
	var t := 0
	for s in am.get_surface_count():
		var n := am.surface_get_array_index_len(s)
		t += (n if n > 0 else am.surface_get_array_len(s)) / 3
	return t


## Eén MultiMeshInstance3D voor deze objecten; de nodes tekenen vanaf nu niet meer zelf (render-laag 0). Een brok van
## een gesplitste kaart (split) mag de mist-cull verbergen.
func _make(gr: Dictionary, list: Array, split: bool) -> void:
	var mesh: Mesh = gr["mesh"]
	var ch := Chunk.new()
	var mm := MultiMesh.new()
	ch.mm = mm
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = list.size()
	ch.buf.resize(list.size() * 12)
	var maabb := mesh.get_aabb()
	var ab := AABB()
	var smax := 0.0
	for i in list.size():
		var mi: MeshInstance3D = list[i]
		var x := mi.global_transform
		ch.put(i, x)
		var wa := x * maabb
		ab = wa if i == 0 else ab.merge(wa)
		var sc := x.basis.get_scale().abs()
		smax = maxf(smax, maxf(sc.x, maxf(sc.y, sc.z)))
		var e: Array = [ch, i, mi.layers, x, false, self, mi, false, false, true]
		mi.set_meta(META, e)
		mi.layers = 0
		_entries.append(e)
		mi.tree_exiting.connect(_on_gone.bind(e))
		mi.visibility_changed.connect(_on_visibility.bind(e))
	mm.custom_aabb = ab            # geen AABB opnieuw rekenen na elke buffer, en een los exemplaar (AWAY) telt niet
	mm.buffer = ch.buf
	var mmi := MultiMeshInstance3D.new()
	mmi.name = ("MM%d_%s" % [_mmis.size(), mesh.resource_path.get_file().get_basename()]).validate_node_name()
	mmi.multimesh = mm
	mmi.material_override = gr["ovr"]
	mmi.material_overlay = gr["overlay"]
	mmi.cast_shadow = gr["shadow"]
	mmi.layers = gr["layers"]
	# LOD: Godot kiest per tekenopdracht met de schaal van de node (hier 1) en de afstand tot de AABB. Met de grootste
	# schaal van de exemplaren is de LOD nooit grover dan die van het grootste object op de dichtste plek [A: Godot-bron]
	mmi.lod_bias = float(gr["lod"]) * maxf(smax, 0.001)
	mmi.custom_aabb = ab
	add_child(mmi)
	_mmis.append(mmi)
	if split:
		_cull.append(mmi)
		_cc.append(ab.get_center())
		_ce.append(ab.size * 0.5)
		_hid.append(0)
		_ylo = minf(_ylo, ab.position.y)
		_yhi = maxf(_yhi, ab.end.y)


# ================================================================ één object

static func _entry(mi: MeshInstance3D) -> Array:
	if mi == null or not mi.has_meta(META):
		return []
	var e: Variant = mi.get_meta(META)
	return e if e is Array else []


static func _in_mm(e: Array) -> bool:
	return not bool(e[E_LIFTED]) and not bool(e[E_HIDDEN]) and not bool(e[E_OUT])


## Exemplaar en node in de juiste stand: in de MultiMesh (node render-laag 0) of los (node tekent zelf, exemplaar weg).
static func _apply(e: Array) -> void:
	var sb: Variant = e[E_SB]
	var on := is_instance_valid(sb) and bool((sb as Node).get("enabled"))
	var inside := _in_mm(e)
	if inside != bool(e[E_CUR]):
		e[E_CUR] = inside
		var x: Transform3D = e[E_XFORM]
		var ch: Chunk = e[E_CHUNK]
		ch.put(int(e[E_IDX]), x if inside else Transform3D(x.basis, x.origin + AWAY))
		ch.mm.buffer = ch.buf
	var mi: Variant = e[E_MI]
	if is_instance_valid(mi):
		(mi as MeshInstance3D).layers = 0 if on and inside else int(e[E_LAYERS])


func _on_gone(e: Array) -> void:
	if not is_inside_tree():
		return                 # de hele kaart gaat weg (StaticBatch gaat als laatste kind als eerste de boom uit)
	e[E_OUT] = true
	_apply(e)


func _on_visibility(e: Array) -> void:
	var mi: Variant = e[E_MI]
	if not is_instance_valid(mi) or bool(e[E_OUT]):
		return
	var hidden := not (mi as MeshInstance3D).is_visible_in_tree()
	if hidden != bool(e[E_HIDDEN]):
		e[E_HIDDEN] = hidden
		_apply(e)


# ================================================================ mist-cull (alleen LOW_END)

func _process(_d: float) -> void:
	if not enabled:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	_frame += 1
	var o := cam.global_position
	var f := -cam.global_basis.z
	if _frame < CULL_EVERY and o.distance_squared_to(_last_o) < CULL_MOVE * CULL_MOVE and f.dot(_last_f) > CULL_TURN:
		return
	_frame = 0
	_last_o = o
	_last_f = f
	var fn := f.normalized()
	cull_now(o, fn)
	if bool(QUALITY.value("fog_cull_objects", false)):
		cull_loose(o, fn)
	elif _lhid_n > 0:
		restore_loose()           # uitgezet in het debug-menu: alles weer zichtbaar


## Eén ronde mist-cull voor een camera op o met kijkrichting f (genormaliseerd). Terug: hoeveel brokken nu uit staan.
func cull_now(o: Vector3, f: Vector3) -> int:
	var inside := o.x > _sq_lo.x and o.x < _sq_hi.x and o.z > _sq_lo.y and o.z < _sq_hi.y
	var dfar := 0.0               # verste hoek van de kaart (horizontaal): verder komt een straal niet vóór de rand
	if inside:
		var dx := maxf(o.x - _sq_lo.x, _sq_hi.x - o.x)
		var dz := maxf(o.z - _sq_lo.y, _sq_hi.y - o.z)
		dfar = sqrt(dx * dx + dz * dz)
	var dy := maxf(absf(o.y - _ylo), absf(_yhi - o.y))
	if dfar * dfar + dy * dy < _z0 * _z0 and not _hid.has(1):
		return 0                  # geen brok kan zo ver weg liggen (camera dicht bij het midden)
	var af := f.abs()
	var n := 0
	for i in _cull.size():
		var c := _cc[i]
		var h := _ce[i]
		var was := _hid[i] == 1
		var hide := false
		# kleinste kijkdiepte van de AABB (zoals -VERTEX.z in de mist van mb_toon.gdshader)
		var depth := (c - o).dot(f) - (af.x * h.x + af.y * h.y + af.z * h.z)
		if inside and depth > _z0 - (CULL_BACK if was else 0.0):
			# tegen de grond of een wand: de steilste straal over de bovenkant komt bij de kaartrand onder de bovenste
			# tegels (ytop) uit; daar staan EdgeBot en EdgeTop, dus geen lucht erachter
			var top := c.y + h.y
			var hx := maxf(absf(c.x - o.x) - h.x, 0.0)
			var hz := maxf(absf(c.z - o.z) - h.z, 0.0)
			var dmin := sqrt(hx * hx + hz * hz)
			var slope := (top - o.y) / maxf(dmin, 0.001)
			var y_exit := top if slope <= 0.0 else o.y + slope * dfar
			hide = y_exit < _ytop
		if hide != was:
			_hid[i] = 1 if hide else 0
			_cull[i].visible = not hide
		if hide:
			n += 1
	return n


# ================================================================ mist-cull voor losse objecten (alleen LOW_END, T2)

## Eén ronde voor de losse objecten (zelfde regel als cull_now, met een bol om elk object): voorbij de mistgrens en tegen
## de grond of een wand gaat de render-laag naar 0, anders terug naar de eigen lagen. Terug: hoeveel er nu verborgen zijn.
## De eerste ronde zoekt de objecten op (_collect_loose); later gemaakte prefabs komen via child_entered_tree (_pending).
func cull_loose(o: Vector3, f: Vector3) -> int:
	if not _loose_ready:
		_collect_loose()
	if not _pending.is_empty():
		var add := _pending.duplicate()
		_pending.clear()
		for nd in add:
			if is_instance_valid(nd) and (nd as Node).is_inside_tree():
				_add_loose_tree(nd as Node)
	var cnt := _lc.size()
	if cnt == 0:
		return 0
	_refresh_loose()
	var inside := o.x > _sq_lo.x and o.x < _sq_hi.x and o.z > _sq_lo.y and o.z < _sq_hi.y
	if not inside:
		if _lhid_n > 0:
			restore_loose()        # buiten de kaart (vallen, eindbaas-cinematic): niets verbergen, zoals cull_now
		return 0
	var dx := maxf(o.x - _sq_lo.x, _sq_hi.x - o.x)
	var dz := maxf(o.z - _sq_lo.y, _sq_hi.y - o.z)
	var dfar := sqrt(dx * dx + dz * dz)
	var dy := maxf(absf(o.y - _lylo), absf(_lyhi - o.y))
	if dfar * dfar + dy * dy < _z0 * _z0 and _lhid_n == 0:
		return 0                  # geen object kan zo ver weg liggen (camera dicht bij het midden)
	var z_keep := _z0 - CULL_BACK
	for i in cnt:
		var r := _lr[i]
		if r < 0.0:
			continue
		var c := _lc[i]
		var was := _lh[i] == 1
		var hide := false
		# kleinste kijkdiepte van de bol (zoals -VERTEX.z in de mist van mb_toon.gdshader en v_depth in mb_outline)
		if (c - o).dot(f) - r > (z_keep if was else _z0):
			# lucht-regel van cull_now, met de doos om de bol
			var top := c.y + r
			var hx := maxf(absf(c.x - o.x) - r, 0.0)
			var hz := maxf(absf(c.z - o.z) - r, 0.0)
			var slope := (top - o.y) / maxf(sqrt(hx * hx + hz * hz), 0.001)
			var y_exit := top if slope <= 0.0 else o.y + slope * dfar
			hide = y_exit < _ytop
		if hide != was:
			_set_loose(i, hide)
	return _lhid_n


## Alle losse objecten weer op hun eigen render-lagen (mist-cull uit, samenvoegen uit, camera buiten de kaart).
func restore_loose() -> void:
	if _lhid_n == 0:
		return
	for i in _lh.size():
		if _lh[i] == 1:
			_set_loose(i, false)
	_lhid_n = 0


## Hoeveel losse objecten de mist-cull nu verbergt, en hoeveel er meedoen (tests, Bench).
func loose_counts() -> Vector2i:
	var n := 0
	for r in _lr:
		if r >= 0.0:
			n += 1
	return Vector2i(_lhid_n, n)


func _set_loose(i: int, hide: bool) -> void:
	var mi: MeshInstance3D = _loose[i]
	if mi == null or not is_instance_valid(mi):
		if _lh[i] == 1:
			_lhid_n -= 1
		_lh[i] = 0
		_lr[i] = -1.0
		return
	if hide:
		_ll[i] = mi.layers
		mi.layers = 0
		_lh[i] = 1
		_lhid_n += 1
	else:
		mi.layers = _ll[i]
		_lh[i] = 0
		_lhid_n -= 1


## De losse objecten van de kaart (één keer, bij de eerste ronde) en een seintje voor later gemaakte prefabs.
func _collect_loose() -> void:
	_loose_ready = true
	if _map == null or not is_instance_valid(_map):
		return
	for gname in LOOSE_GROUPS:
		var g := _map.get_node_or_null(gname)
		if g == null:
			continue
		_add_loose_tree(g)
		if not g.child_entered_tree.is_connected(_on_loose_child):
			g.child_entered_tree.connect(_on_loose_child)


func _on_loose_child(nd: Node) -> void:
	_pending.append(nd)


func _add_loose_tree(root: Node) -> void:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		stack.append_array(nd.get_children())
		if nd is MeshInstance3D:
			_add_loose(nd as MeshInstance3D)


## Doet deze MeshInstance3D mee? Niet samengevoegd, niet op de minimap-laag, geen zichtafstand en alleen mist-shaders.
func _add_loose(mi: MeshInstance3D) -> void:
	var mesh := mi.mesh
	if mesh == null or mesh.get_surface_count() == 0 or mi.has_meta(META) or mi.has_meta("mb_loose"):
		return
	if mi.layers == 0 or (mi.layers & ObjectPlacer.MINIMAP_BIT) != 0 or mi.visibility_range_end > 0.0 \
			or mi.visibility_range_begin > 0.0:
		return
	if mi.material_overlay != null and not _fogged(mi.material_overlay):
		return
	for s in mesh.get_surface_count():
		var m: Material = mi.material_override
		if m == null:
			m = mi.get_surface_override_material(s)
		if m == null:
			m = mesh.surface_get_material(s)
		if not _fogged(m):
			return
	var idx := _lc.size()
	mi.set_meta("mb_loose", idx)
	_loose.append(mi)
	_lc.append(Vector3.ZERO)
	_lr.append(0.0)
	_lh.append(0)
	_ll.append(mi.layers)
	_measure_loose(idx)
	mi.tree_exiting.connect(_on_loose_gone.bind(idx))


## Een materiaal (met zijn next_pass-keten) dat de mist van mb_toon / mb_outline tekent.
static func _fogged(m: Material) -> bool:
	if m == null:
		return false
	var guard := 0
	while m != null and guard < 4:
		if not (m is ShaderMaterial) or (m as ShaderMaterial).shader == null:
			return false
		var fname := (m as ShaderMaterial).shader.resource_path.get_file()
		if not (fname.begins_with("mb_toon") or fname.begins_with("mb_outline")):
			return false
		m = m.next_pass
		guard += 1
	return m == null


## De bol van object idx opnieuw: midden en halve diagonaal van zijn wereld-AABB, plus LOOSE_MARGIN.
func _measure_loose(idx: int) -> void:
	var mi: MeshInstance3D = _loose[idx]
	if mi == null or not is_instance_valid(mi) or not mi.is_inside_tree():
		return
	var wa := mi.global_transform * mi.get_aabb()
	var c := wa.get_center()
	_lc[idx] = c
	_lr[idx] = wa.size.length() * 0.5 + LOOSE_MARGIN
	_lylo = minf(_lylo, c.y)
	_lyhi = maxf(_lyhi, c.y)


## Per ronde LOOSE_REFRESH objecten opnieuw meten (om de beurt); een object dat wegging blijft overgeslagen.
func _refresh_loose() -> void:
	var cnt := _lc.size()
	for k in mini(LOOSE_REFRESH, cnt):
		_lnext = (_lnext + 1) % cnt
		if _lr[_lnext] >= 0.0:
			_measure_loose(_lnext)


func _on_loose_gone(idx: int) -> void:
	if not is_inside_tree() or idx >= _lr.size():
		return                 # de hele kaart gaat weg (zoals _on_gone)
	if _lh[idx] == 1:
		var mi: MeshInstance3D = _loose[idx]
		if mi != null and is_instance_valid(mi):
			mi.layers = _ll[idx]
		_lh[idx] = 0
		_lhid_n -= 1
	_lr[idx] = -1.0
	_loose[idx] = null
