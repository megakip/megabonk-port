extends SceneTree
## Statische kaartobjecten in MultiMeshes (scripts/map/static_batcher.gd, P2-6) en de mist-cull per brok (LOW_END).
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_static_batch.gd -- --no-save
## Opties: --maps <n> (standaard 3: Forest stage 1, 2 en 3, elk met eigen prefabs), --map-only (geen run), --run-only
## (geen losse kaarten).
## Deel 1 (kaart, zonder run), per Forest-kaart:
##  - Map/StaticBatch bestaat; exemplaren in de MultiMeshes = samengevoegde objecten = map.stats batch_objects; elk object
##    van Objects behalve Boulder (rolt) en van TileObjects zonder gedrag is samengevoegd;
##  - elk samengevoegd object: node op render-laag 0, zijn exemplaar = zijn global_transform, de MultiMesh heeft zijn
##    materiaal (met de omlijning, next_pass) en zijn render-laag;
##  - de node-boom blijft: Objects/TileObjects/Interactables met dezelfde directe kinderen, botsvormen aanwezig en raakbaar
##    (straal van boven op een stam), minimap-pictogrammen op laag 20, zichtbaar, niet samengevoegd;
##  - set_enabled(false/true) zet alles terug en weer samen; verbergen en weghalen van een object haalt zijn exemplaar weg.
## Deel 2 (camera_fade.gd): een bolveeg door een boom maakt hem doorzichtig (fadeMaterial op de node, node tekent zelf,
##  exemplaar weg) en na 0,08 s MyTime zet update() alles terug; ook met de samenvoeging uit.
## Deel 3 (mist-cull, cull_now): vanuit hoeken en randen; elk verborgen brok ligt dieper dan 2,302 / mist + 10 m, een
##  straal over zijn bovenkant raakt de grond of de randwand (echte botsvorm, geen lucht), de minimap-pictogrammen blijven.
## Deel 3b (mist-cull voor losse objecten, cull_loose, plan30 D1/T2): vanuit dezelfde standen; elk verborgen los object
##  (render-laag 0) ligt dieper dan de mistgrens, heeft alleen mist-shaders (mb_toon/mb_outline: geen mb_icon-bakens), staat
##  tegen de grond of de randwand; minimap-pictogrammen blijven; restore_loose en set_enabled(false) zetten alle lagen terug;
##  een later gemaakte prefab doet mee en valt er weer uit als hij weg is.
## Deel 4 (run als Fox): in de echte stage staat Map/StaticBatch en zijn de bomen samengevoegd.
## Exit code 0 = alles PASS. "--no-save": Progress/Settings schrijven niets.

const MAP_SCENE := "res://scenes/map/map.tscn"
const SB_PATH := "res://scripts/map/static_batcher.gd"
const FADE_PATH := "res://scripts/player/camera_fade.gd"
const MINIMAP_BIT := 1 << 19
const LAYER_MINIMAP := 14
const MASK_GROUND := 1 << 8
const MASK_OBJECT := 1 << 12

var passed := 0
var failed := 0
var _done := {}


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


func _go() -> void:
	await process_frame
	var args := OS.get_cmdline_user_args()
	var maps := 3
	var i := args.find("--maps")
	if i >= 0 and i + 1 < args.size():
		maps = int(args[i + 1])
	var parts: Array[String] = []
	if not args.has("--run-only"):
		parts.append_array(["kaarten", "fade", "mist", "mist-los"])
		await _test_maps(maps)
	if not args.has("--map-only"):
		parts.append("run")
		await _test_run()
	for part in parts:
		check("onderdeel %s helemaal doorlopen" % part, _done.has(part))
	print("STATIC BATCH TEST: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)


# ---------------------------------------------------------------- hulp

func _meshes(root: Node) -> Array:
	return root.find_children("*", "MeshInstance3D", true, false)


## Heeft deze node of een voorouder tot root gedrag (Behaviours / LookTowardsPlayer: losse Node met script)?
func _has_behaviour(n: Node, root: Node) -> bool:
	var p := n
	while p != null and p != root.get_parent():
		for c in p.get_children():
			if not (c is Node3D) and c.get_script() != null:
				return true
		p = p.get_parent()
	return false


func _prefab_of(n: Node, group: Node) -> Node:
	var p := n
	while p != null and p.get_parent() != group:
		p = p.get_parent()
	return p


func _batch_entry(mi: MeshInstance3D) -> Array:
	if not mi.has_meta("mb_batch"):
		return []
	var e: Variant = mi.get_meta("mb_batch")
	return e if e is Array else []


func _mm_of(mi: MeshInstance3D) -> MultiMesh:
	var e := _batch_entry(mi)
	return (e[0] as Object).get("mm") if not e.is_empty() else null


## Het exemplaar zoals de MultiMesh het heeft (MultiMesh.buffer; ook headless, want de lege renderer bewaart de buffer).
func _instance_xform(mi: MeshInstance3D) -> Transform3D:
	var e := _batch_entry(mi)
	if e.is_empty():
		return Transform3D()
	var b := _mm_of(mi).buffer
	var o := int(e[1]) * 12
	return Transform3D(Vector3(b[o], b[o + 4], b[o + 8]), Vector3(b[o + 1], b[o + 5], b[o + 9]),
			Vector3(b[o + 2], b[o + 6], b[o + 10]), Vector3(b[o + 3], b[o + 7], b[o + 11]))


func _minimap_census(map: Node) -> Dictionary:
	var c := {"pictogrammen": 0, "laag_fout": 0, "onzichtbaar": 0, "samengevoegd": 0}
	var stack: Array[Node] = [map]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if not (n is Node3D) or int(n.get_meta("mb_layer", -1)) != LAYER_MINIMAP:
			continue
		for v in n.find_children("*", "VisualInstance3D", true, false) + [n]:
			if not (v is VisualInstance3D):
				continue
			c["pictogrammen"] += 1
			if (v as VisualInstance3D).layers != MINIMAP_BIT:
				c["laag_fout"] += 1
			if not (v as VisualInstance3D).is_visible_in_tree():
				c["onzichtbaar"] += 1
			if v.has_meta("mb_batch"):
				c["samengevoegd"] += 1
	return c


# ---------------------------------------------------------------- deel 1-3: kaarten

func _test_maps(maps: int) -> void:
	var run: Node = root.get_node("Run")
	run.set("map_name", "MapForest")
	run.set("tier", 0)
	var map: Node3D = (load(MAP_SCENE) as PackedScene).instantiate()
	root.add_child(map)
	for b in maps:
		# elke kaart een andere stage van Forest (stage 1, 2, 3, daarna weer van voren af): andere prefabs (Tree0Forest2,
		# Tree1Forest2, Tree2, DeadTree*, Log0Dead, ...), dezelfde controles
		run.set("stage_index", b % 3)
		var sd: Dictionary = run.call("stage_data")
		var t0 := Time.get_ticks_usec()
		map.call("build", sd)
		var t_build := (Time.get_ticks_usec() - t0) / 1000.0
		await process_frame
		await physics_frame
		await physics_frame
		_check_map(map, "kaart %d (stage %d)" % [b + 1, b % 3 + 1], t_build)
		if b == 0:
			_check_toggle(map)
			_check_fade(map)
			await _check_mist(map)
			await _check_mist_loose(map)
			_check_hide_free(map)
	_done["kaarten"] = true
	map.queue_free()
	await process_frame


func _check_map(map: Node3D, tag: String, t_build: float) -> void:
	var sb: Node = map.get_node_or_null("StaticBatch")
	check(tag + ": Map/StaticBatch bestaat", sb != null)
	if sb == null:
		return
	check(tag + ": mist-cull loopt na de camera (process_priority > 0)", sb.process_priority > 0, str(sb.process_priority))
	var st: Dictionary = map.get("stats")
	var mmis: Array = sb.find_children("*", "MultiMeshInstance3D", false, false)
	var inst := 0
	for m in mmis:
		inst += (m as MultiMeshInstance3D).multimesh.instance_count
	var batched: Array = []
	var expect := 0              # wat samengevoegd hoort te zijn (eigen regel, los van static_batcher.gd)
	var not_expected := 0
	for gname in ["Objects", "TileObjects"]:
		var g: Node = map.get_node(gname)
		for mi: MeshInstance3D in _meshes(g):
			if mi.has_meta("mb_batch"):
				batched.append(mi)
			if (int(_batch_entry(mi)[2]) if mi.has_meta("mb_batch") else mi.layers) & MINIMAP_BIT != 0:
				continue
			var pf := _prefab_of(mi, g)
			var mb: Dictionary = pf.get_meta("mb", {})
			var should := not mb.has("Boulder") and not _has_behaviour(mi, pf)
			if should:
				expect += 1
			if should != mi.has_meta("mb_batch"):
				not_expected += 1
	for mi: MeshInstance3D in _meshes(map.get_node("Interactables")):
		if mi.has_meta("mb_batch"):
			not_expected += 1
	check(tag + ": exemplaren = samengevoegde objecten = batch_objects",
			inst == batched.size() and inst == int(st.get("batch_objects", -1)) and inst > 500,
			"%d exemplaren in %d MultiMeshes, %d objecten, stats %s" % [inst, mmis.size(), batched.size(), st.get("batch_objects")])
	check(tag + ": precies de statische objecten (Objects zonder Boulder, TileObjects zonder gedrag, geen Interactables)",
			not_expected == 0 and expect == batched.size(), "%d verwacht, %d samengevoegd, %d anders" % [expect, batched.size(), not_expected])
	# elk object: laag 0, exemplaar = transform, materiaal en laag van de MultiMesh
	var wrong_layer := 0
	var wrong_xf := 0
	var wrong_mat := 0
	var outline := 0
	var mm_of := {}
	for m in mmis:
		mm_of[(m as MultiMeshInstance3D).multimesh.get_instance_id()] = m
	for mi: MeshInstance3D in batched:
		var e := _batch_entry(mi)
		if mi.layers != 0 or int(e[2]) != 1:
			wrong_layer += 1
		if _instance_xform(mi) != mi.global_transform:
			wrong_xf += 1
		var mmi: MultiMeshInstance3D = mm_of.get(_mm_of(mi).get_instance_id())
		var own: Material = mi.get_surface_override_material(0)
		if own == null:
			own = mi.mesh.surface_get_material(0)
		var used: Material = mmi.material_override if mmi and mmi.material_override else mi.mesh.surface_get_material(0)
		if mmi == null or used != own or mmi.layers != int(e[2]) or mmi.multimesh.mesh != mi.mesh or mmi.cast_shadow != mi.cast_shadow:
			wrong_mat += 1
		elif used.next_pass != null:
			outline += 1
	check(tag + ": nodes op render-laag 0 (tekenen niet zelf)", wrong_layer == 0, "%d fout" % wrong_layer)
	check(tag + ": exemplaar = global_transform van de node", wrong_xf == 0, "%d fout" % wrong_xf)
	check(tag + ": MultiMesh met dezelfde mesh, hetzelfde materiaal, laag en schaduw", wrong_mat == 0, "%d fout" % wrong_mat)
	check(tag + ": omlijning (next_pass) blijft", outline == batched.size(), "%d van %d" % [outline, batched.size()])
	# node-boom en botsing
	var bodies := 0
	var no_shape := 0
	var off := 0
	for gname in ["Objects", "TileObjects"]:
		for pf in map.get_node(gname).get_children():
			var co := (pf as Node).find_children("*", "CollisionObject3D", true, false)
			if not co.is_empty():
				bodies += 1
			for c in co:
				if (c as CollisionObject3D).collision_layer == 0 or not (c as Node).is_inside_tree():
					off += 1
				for s in (c as Node).get_children():
					if s is CollisionShape3D and ((s as CollisionShape3D).shape == null or (s as CollisionShape3D).disabled):
						no_shape += 1
	check(tag + ": botsvormen blijven gewone nodes", bodies > 400 and no_shape == 0 and off == 0,
			"%d prefabs met botsing, %d vormen leeg, %d lichamen uit" % [bodies, no_shape, off])
	var space := map.get_world_3d().direct_space_state
	var tried := 0
	var hit := 0
	for pf in map.get_node("Objects").get_children():
		if tried >= 40:
			break
		var cap: Node = (pf as Node).find_child("col_capsule", false, false)
		var shp: Node = cap.find_child("shape", false, false) if cap else null
		if shp == null:
			continue
		tried += 1
		var p := (shp as Node3D).global_position
		# punt-vraag in het midden van de stam: de botsvorm van deze boom hoort erbij (een straal kan eerst iets anders raken)
		var q := PhysicsPointQueryParameters3D.new()
		q.position = p
		q.collision_mask = MASK_OBJECT
		for r in space.intersect_point(q, 8):
			if (r["collider"] as Node).get_parent() == pf:
				hit += 1
				break
	check(tag + ": botsvorm van de stam van een samengevoegde boom raakbaar", tried > 10 and hit == tried, "%d van %d" % [hit, tried])
	var mc := _minimap_census(map)
	check(tag + ": minimap-pictogrammen op laag 20, niet samengevoegd", int(mc["pictogrammen"]) > 50
			and int(mc["laag_fout"]) == 0 and int(mc["samengevoegd"]) == 0, str(mc))
	# pictogrammen in een prefab met een samengevoegde mesh: zichtbaar zoals de prefab
	var icons := 0
	var icons_hidden := 0
	for gname in ["Objects", "TileObjects"]:
		for pf in map.get_node(gname).get_children():
			var has := false
			for mi: MeshInstance3D in _meshes(pf):
				if mi.has_meta("mb_batch"):
					has = true
			if has:
				var c := _minimap_census(pf)
				icons += int(c["pictogrammen"])
				icons_hidden += int(c["onzichtbaar"])
	check(tag + ": minimap-pictogrammen van samengevoegde prefabs zichtbaar", icons_hidden == 0,
			"%d van %d verborgen" % [icons_hidden, icons])
	var mm_minimap := 0
	for m in mmis:
		if ((m as MultiMeshInstance3D).layers & MINIMAP_BIT) != 0:
			mm_minimap += 1
	check(tag + ": geen MultiMesh op de minimap-laag", mm_minimap == 0)
	print("  %s: bouw %.0f ms (samenvoegen %.1f ms), %d objecten -> %d MultiMeshes (%d voor de mist-cull), %d niet" % [
		tag, t_build, float(st.get("t_batch_ms", 0.0)), batched.size(), mmis.size(), int(st.get("batch_cullable", 0)),
		int(st.get("batch_skipped", 0))])


func _check_toggle(map: Node3D) -> void:
	var sb: Node = map.get_node("StaticBatch")
	var batched: Array = []
	for g in ["Objects", "TileObjects"]:
		for mi: MeshInstance3D in _meshes(map.get_node(g)):
			if mi.has_meta("mb_batch"):
				batched.append(mi)
	sb.call("set_enabled", false)
	var bad := 0
	for mi: MeshInstance3D in batched:
		if mi.layers != 1:
			bad += 1
	var shown := 0
	for m in sb.get_children():
		if (m as Node3D).visible:
			shown += 1
	check("uit: nodes tekenen weer zelf, MultiMeshes verborgen", bad == 0 and shown == 0, "%d nodes fout, %d MultiMeshes aan" % [bad, shown])
	sb.call("set_enabled", true)
	bad = 0
	for mi: MeshInstance3D in batched:
		if mi.layers != 0 or _instance_xform(mi) != mi.global_transform:
			bad += 1
	shown = 0
	for m in sb.get_children():
		if (m as Node3D).visible:
			shown += 1
	check("weer aan: samengevoegd zoals eerst", bad == 0 and shown == sb.get_child_count(), "%d fout" % bad)


## Een boom met CameraFadeObject (fadeMaterial) die samengevoegd is.
func _fade_tree(map: Node3D) -> Node3D:
	for pf in map.get_node("Objects").get_children():
		var fc: Node = (pf as Node).find_child("FadeCollider", false, false)
		var mi: Node = (pf as Node).find_child("mesh", false, false)
		if fc and mi is MeshInstance3D and mi.has_meta("mb_batch"):
			return pf
	return null


func _check_fade(map: Node3D) -> void:
	var tree := _fade_tree(map)
	check("fade: samengevoegde boom met FadeCollider gevonden", tree != null)
	if tree == null:
		return
	var mi: MeshInstance3D = tree.find_child("mesh", false, false)
	var fade_script: GDScript = load(FADE_PATH)
	var sb_script: GDScript = load(SB_PATH)
	var space := map.get_world_3d().direct_space_state
	var my_time: Node = root.get_node("MyTime")
	var x0 := mi.global_transform
	var mat0 := mi.get_surface_override_material(0)
	for on in [true, false]:
		var tag := "fade (samenvoegen %s)" % ("aan" if on else "uit")
		map.get_node("StaticBatch").call("set_enabled", on)
		var fade: RefCounted = fade_script.new()
		# bolveeg zoals PlayerCamera.CheckFadeObjects: van 15 m naast de boom dwars door de kruin
		var c := tree.global_position + Vector3.UP * 4.0
		var origin := c + Vector3(15.0, 0.0, 0.0)
		fade.call("check", space, origin, Vector3.LEFT, 25.0, 1.0, (1 << 1) | (1 << 8) | (1 << 12))
		var fm: Material = mi.get_surface_override_material(0)
		var is_fade := fm != null and fm != mat0 and fm.resource_path.to_lower().contains("fade")
		check(tag + ": geraakt, fadeMaterial op de node", int(fade.call("fading_count")) >= 1 and is_fade,
				"%d vervaagd, materiaal %s" % [fade.call("fading_count"), fm.resource_path.get_file() if fm else "null"])
		var away := _instance_xform(mi).origin.y < x0.origin.y - 1000.0
		check(tag + ": de node tekent zelf (laag 1), exemplaar weg", mi.layers == 1 and away
				and not bool(sb_script.call("is_batched", mi)), "laag %d, exemplaar y %.0f" % [mi.layers, _instance_xform(mi).origin.y])
		fade.call("update")
		check(tag + ": binnen 0,08 s blijft hij doorzichtig", mi.get_surface_override_material(0) == fm)
		my_time.set("time", float(my_time.get("time")) + 1.0)
		fade.call("update")
		var back := mi.get_surface_override_material(0) == mat0 and int(fade.call("fading_count")) == 0
		var in_mm := _instance_xform(mi) == x0 and mi.layers == (0 if on else 1)
		check(tag + ": daarna eigen materiaal en terug in de MultiMesh", back and in_mm,
				"laag %d, exemplaar %s" % [mi.layers, _instance_xform(mi).origin])
	map.get_node("StaticBatch").call("set_enabled", true)
	_done["fade"] = true


## Klopt de lucht-regel met de echte botsvormen? Stralen van de camera over de bovenkant van het brok moeten de grond of
## de randwand raken (EdgeBody: EdgeBot en EdgeTop), anders zou er lucht achter het brok staan.
func _sky_behind(space: PhysicsDirectSpaceState3D, o: Vector3, ab: AABB) -> int:
	var sky := 0
	for i in 5:
		for j in 5:
			var p := Vector3(lerpf(ab.position.x, ab.end.x, i / 4.0), ab.end.y, lerpf(ab.position.z, ab.end.z, j / 4.0))
			var d := (p - o).normalized()
			var q := PhysicsRayQueryParameters3D.create(o, o + d * 4000.0, MASK_GROUND)
			if space.intersect_ray(q).is_empty():
				# ook de andere kant op (een achterkant telt bij een holle vorm niet als raak)
				var q2 := PhysicsRayQueryParameters3D.create(o + d * 4000.0, o, MASK_GROUND)
				if space.intersect_ray(q2).is_empty():
					sky += 1
	return sky


func _check_mist(map: Node3D) -> void:
	var sb: Node = map.get_node("StaticBatch")
	var b: AABB = map.call("bounds")
	var fog := float((map.get("stage_data") as Dictionary).get("fogIntensity", 0.007))
	var z0 := 2.302 / fog + 10.0
	var space := map.get_world_3d().direct_space_state
	var cull: Array = sb.get("_cull")
	check("mist: brokken voor de mist-cull", cull.size() > 10, "%d" % cull.size())
	var mc0 := _minimap_census(map)
	var total_hidden := 0
	var too_near := 0
	var sky := 0
	var poses := 0
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var corners: Array[Vector2] = [Vector2(b.position.x, b.position.z), Vector2(b.end.x, b.position.z),
		Vector2(b.position.x, b.end.z), Vector2(b.end.x, b.end.z)]
	for k in 48:
		# hoeken en randen, kijkend naar de overkant (daar ligt het verst weg); de helft laag bij de grond, de helft boven
		# de bovenste tegels (dan kijkt de camera op de verre brokken neer)
		var c0: Vector2 = corners[k % 4]
		var mid := Vector2(b.get_center().x, b.get_center().z)
		var p2 := c0.lerp(mid, rng.randf_range(0.05, 0.5)) + Vector2(rng.randf_range(-40, 40), rng.randf_range(-40, 40))
		var h: float = map.call("ground_height", p2.x, p2.y)
		if is_nan(h):
			continue
		var o := Vector3(p2.x, h + rng.randf_range(3.0, 12.0) if k < 24 else b.end.y + rng.randf_range(15.0, 40.0), p2.y)
		var target := Vector2(b.get_center().x, b.get_center().z) * 2.0 - c0 + Vector2(rng.randf_range(-150, 150), rng.randf_range(-150, 150))
		var f := Vector3(target.x - o.x, rng.randf_range(-60.0, 10.0), target.y - o.z).normalized()
		poses += 1
		var n := int(sb.call("cull_now", o, f))
		total_hidden += n
		for m in cull:
			var mmi := m as MultiMeshInstance3D
			if mmi.visible:
				continue
			var ab := mmi.custom_aabb
			var depth := INF
			for e in 8:
				depth = minf(depth, (ab.get_endpoint(e) - o).dot(f))
			if depth <= z0 - 5.0 - 0.01:
				too_near += 1
			sky += _sky_behind(space, o, ab)
	check("mist: de mist-cull verbergt iets vanuit de hoeken", total_hidden > 0, "%d brokken in %d standen" % [total_hidden, poses])
	check("mist: elk verborgen brok ligt dieper dan 2,302 / mist + 10 m (%.0f m)" % z0, too_near == 0, "%d te dichtbij" % too_near)
	check("mist: geen lucht achter een verborgen brok (stralen raken grond of randwand)", sky == 0, "%d stralen zonder raak" % sky)
	var mc1 := _minimap_census(map)
	check("mist: minimap-pictogrammen ongewijzigd", mc1 == mc0, str(mc1))
	# in het midden, horizontaal: niets ligt zo ver weg in de mist
	var c := b.get_center()
	var hc: float = map.call("ground_height", c.x, c.z)
	var nmid := int(sb.call("cull_now", Vector3(c.x, (hc if not is_nan(hc) else 0.0) + 5.0, c.z), Vector3.FORWARD))
	nmid = int(sb.call("cull_now", Vector3(c.x, (hc if not is_nan(hc) else 0.0) + 5.0, c.z), Vector3.FORWARD))
	check("mist: vanuit het midden bijna alles aan", nmid <= cull.size() / 10, "%d verborgen van %d" % [nmid, cull.size()])
	sb.call("set_enabled", false)
	sb.call("set_enabled", true)
	var vis := 0
	for m in cull:
		if (m as Node3D).visible:
			vis += 1
	check("mist: na uit en aan weer alles zichtbaar", vis == cull.size())
	await process_frame
	_done["mist"] = true


## Alle niet-samengevoegde MeshInstance3D onder Interactables, Objects en TileObjects met hun render-lagen (terugzetten
## toetsen; de samengevoegde zet set_enabled zelf om).
func _loose_layers(map: Node3D) -> Dictionary:
	var d := {}
	for g in ["Interactables", "Objects", "TileObjects"]:
		for mi: MeshInstance3D in _meshes(map.get_node(g)):
			if not mi.has_meta("mb_batch"):
				d[mi.get_instance_id()] = mi.layers
	return d


## Heeft deze mesh alleen mb_toon* / mb_outline*-materialen (ook in de next_pass-keten)? Eigen regel, los van static_batcher.gd.
func _only_fog_shaders(mi: MeshInstance3D) -> bool:
	var mats: Array = []
	for s in mi.mesh.get_surface_count():
		var m: Material = mi.material_override
		if m == null:
			m = mi.get_surface_override_material(s)
		if m == null:
			m = mi.mesh.surface_get_material(s)
		mats.append(m)
	if mi.material_overlay != null:
		mats.append(mi.material_overlay)
	for m in mats:
		var mm: Material = m
		if mm == null:
			return false
		while mm != null:
			if not (mm is ShaderMaterial) or (mm as ShaderMaterial).shader == null:
				return false
			var fname := (mm as ShaderMaterial).shader.resource_path.get_file()
			if not (fname.begins_with("mb_toon") or fname.begins_with("mb_outline")):
				return false
			mm = mm.next_pass
	return true


func _check_mist_loose(map: Node3D) -> void:
	var sb: Node = map.get_node("StaticBatch")
	var b: AABB = map.call("bounds")
	var fog := float((map.get("stage_data") as Dictionary).get("fogIntensity", 0.007))
	var z0 := 2.302 / fog + 10.0
	var space := map.get_world_3d().direct_space_state
	var layers0 := _loose_layers(map)
	var mc0 := _minimap_census(map)
	var c := b.get_center()
	var hc: float = map.call("ground_height", c.x, c.z)
	var mid_o := Vector3(c.x, (hc if not is_nan(hc) else 0.0) + 5.0, c.z)
	# eerste ronde (zoekt de losse objecten op), vanuit het midden: niets ligt zo ver weg
	var nmid := int(sb.call("cull_loose", mid_o, Vector3.FORWARD))
	var lc: Vector2i = sb.call("loose_counts")
	check("mist-los: losse objecten doen mee", lc.y > 50, "%d objecten" % lc.y)
	check("mist-los: vanuit het midden bijna alles aan", nmid <= lc.y / 10, "%d verborgen van %d" % [nmid, lc.y])
	var loose: Array = sb.get("_loose")
	var bad_kind := 0
	var icons := 0
	for mi in loose:
		if mi == null:
			continue
		var m3 := mi as MeshInstance3D
		if not _only_fog_shaders(m3) or m3.has_meta("mb_batch") or (int(layers0.get(m3.get_instance_id(), 0)) & MINIMAP_BIT) != 0:
			bad_kind += 1
	# bakens (mb_icon, geen mist) en effecten doen niet mee
	for g in ["Interactables", "Objects", "TileObjects"]:
		for mi: MeshInstance3D in _meshes(map.get_node(g)):
			if mi.mesh == null:
				continue
			for si in mi.mesh.get_surface_count():
				var im: Material = mi.material_override if mi.material_override else mi.get_surface_override_material(si)
				if im == null:
					im = mi.mesh.surface_get_material(si)
				if im is ShaderMaterial and (im as ShaderMaterial).shader != null \
						and (im as ShaderMaterial).shader.resource_path.get_file().begins_with("mb_icon"):
					icons += 1
					if mi.has_meta("mb_loose"):
						bad_kind += 1
					break
	check("mist-los: alleen niet-samengevoegde meshes met mist-shaders, geen minimap-laag", bad_kind == 0, "%d fout" % bad_kind)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var corners: Array[Vector2] = [Vector2(b.position.x, b.position.z), Vector2(b.end.x, b.position.z),
		Vector2(b.position.x, b.end.z), Vector2(b.end.x, b.end.z)]
	var total_hidden := 0
	var too_near := 0
	var sky := 0
	var wrong_layer := 0
	var poses := 0
	for k in 48:
		# dezelfde standen als _check_mist (hoeken en randen, laag en hoog)
		var c0: Vector2 = corners[k % 4]
		var mid := Vector2(b.get_center().x, b.get_center().z)
		var p2 := c0.lerp(mid, rng.randf_range(0.05, 0.5)) + Vector2(rng.randf_range(-40, 40), rng.randf_range(-40, 40))
		var h: float = map.call("ground_height", p2.x, p2.y)
		if is_nan(h):
			continue
		var o := Vector3(p2.x, h + rng.randf_range(3.0, 12.0) if k < 24 else b.end.y + rng.randf_range(15.0, 40.0), p2.y)
		var target := Vector2(b.get_center().x, b.get_center().z) * 2.0 - c0 + Vector2(rng.randf_range(-150, 150), rng.randf_range(-150, 150))
		var f := Vector3(target.x - o.x, rng.randf_range(-60.0, 10.0), target.y - o.z).normalized()
		poses += 1
		total_hidden += int(sb.call("cull_loose", o, f))
		var lh: PackedByteArray = sb.get("_lh")
		for i in lh.size():
			if lh[i] != 1:
				continue
			var mi := loose[i] as MeshInstance3D
			if mi.layers != 0:
				wrong_layer += 1
			var ab := mi.global_transform * mi.get_aabb()
			var depth := INF
			for e in 8:
				depth = minf(depth, (ab.get_endpoint(e) - o).dot(f))
			if depth <= z0 - 5.0 - 0.01:
				too_near += 1
			sky += _sky_behind(space, o, ab)
	check("mist-los: de mist-cull verbergt losse objecten vanuit de hoeken", total_hidden > 0, "%d keer in %d standen" % [total_hidden, poses])
	check("mist-los: verborgen = render-laag 0", wrong_layer == 0, "%d fout" % wrong_layer)
	check("mist-los: elk verborgen object ligt dieper dan 2,302 / mist + 10 m (%.0f m)" % z0, too_near == 0, "%d te dichtbij" % too_near)
	check("mist-los: geen lucht achter een verborgen object (stralen raken grond of randwand)", sky == 0, "%d stralen zonder raak" % sky)
	check("mist-los: minimap-pictogrammen ongewijzigd", _minimap_census(map) == mc0)
	sb.call("restore_loose")
	check("mist-los: restore_loose zet alle lagen terug", _loose_layers(map) == layers0 and (sb.call("loose_counts") as Vector2i).x == 0)
	# uit en aan (A/B): uit zet alles terug, aan verbergt pas bij de volgende ronde
	var o2 := Vector3(b.position.x + 30.0, b.end.y + 25.0, b.position.z + 30.0)
	var f2 := Vector3(b.end.x - o2.x, -40.0, b.end.z - o2.z).normalized()
	var n2 := int(sb.call("cull_loose", o2, f2))
	sb.call("set_enabled", false)
	var off_ok := _loose_layers(map) == layers0
	sb.call("set_enabled", true)
	check("mist-los: samenvoegen uit zet de verborgen objecten terug", n2 > 0 and off_ok, "%d verborgen vóór uit" % n2)
	sb.call("restore_loose")
	# later gemaakt (quest-voorwerp, child_entered_tree): doet mee bij de volgende ronde, en valt eruit als hij weg is
	var src: MeshInstance3D = null
	for mi in loose:
		if mi != null and is_instance_valid(mi):
			src = mi
			break
	var before := (sb.call("loose_counts") as Vector2i).y
	var holder := Node3D.new()
	holder.name = "TestLooseSpawn"
	var m2 := src.duplicate(0) as MeshInstance3D
	m2.remove_meta("mb_loose")
	for ch in m2.get_children():
		ch.free()
	holder.add_child(m2)
	map.get_node("Interactables").add_child(holder)
	m2.global_transform = src.global_transform
	sb.call("cull_loose", mid_o, Vector3.FORWARD)
	var n_with := (sb.call("loose_counts") as Vector2i).y
	holder.free()
	sb.call("cull_loose", mid_o, Vector3.FORWARD)
	var after := (sb.call("loose_counts") as Vector2i).y
	check("mist-los: later gemaakte prefab doet mee en valt er weer uit", n_with == before + 1 and after == before,
			"%d -> %d -> %d" % [before, n_with, after])
	print("  mist-los: %d losse objecten, %d meshes met mb_icon (bakens, pictogrammen) doen niet mee, gemiddeld %.1f verborgen per stand" % [lc.y, icons,
			float(total_hidden) / maxf(poses, 1)])
	await process_frame
	_done["mist-los"] = true


func _check_hide_free(map: Node3D) -> void:
	var tree := _fade_tree(map)
	if tree == null:
		check("verbergen: boom gevonden", false)
		return
	var mi: MeshInstance3D = tree.find_child("mesh", false, false)
	var x0 := mi.global_transform
	tree.visible = false
	var away := _instance_xform(mi).origin.y < x0.origin.y - 1000.0
	tree.visible = true
	var back := _instance_xform(mi) == x0 and mi.layers == 0
	check("verbergen: exemplaar weg en terug", away and back)
	var mm := _mm_of(mi)
	var o := int(_batch_entry(mi)[1]) * 12 + 7
	tree.free()
	check("weghalen: exemplaar weg", mm.buffer[o] < x0.origin.y - 1000.0)


# ---------------------------------------------------------------- deel 4: run

func _test_run() -> void:
	var run: Node = root.get_node("Run")
	run.set("autotest", true)
	run.call_deferred("start_new_run", "Fox", "MapForest", 0)
	var waited := 0.0
	while waited < 60.0:
		var st: Variant = run.get("stage")
		if st is Node and is_instance_valid(st) and st.get("player") != null and st.get("map") != null:
			break
		await create_timer(0.2).timeout
		waited += 0.2
	var stage: Node = run.get("stage")
	if stage == null:
		check("run gestart", false)
		return
	var map: Node = stage.get("map")
	await physics_frame
	await physics_frame
	var sb: Node = map.get_node_or_null("StaticBatch")
	check("run: Map/StaticBatch bestaat", sb != null)
	var trees := 0
	var trees_batched := 0
	for pf in map.get_node("Objects").get_children():
		if String(pf.name).begins_with("Tree") or (pf as Node).find_child("FadeCollider", false, false):
			var mi: Node = (pf as Node).find_child("mesh", false, false)
			if mi is MeshInstance3D:
				trees += 1
				if mi.has_meta("mb_batch") and (mi as MeshInstance3D).layers == 0:
					trees_batched += 1
	check("run: bomen samengevoegd", trees > 100 and trees_batched == trees, "%d van %d" % [trees_batched, trees])
	await create_timer(2.0, true, false, true).timeout
	check("run: nog steeds samengevoegd na 2 s", sb != null and is_instance_valid(sb) and int(map.get("stats").get("batch_objects", 0)) > 500)
	_done["run"] = true
