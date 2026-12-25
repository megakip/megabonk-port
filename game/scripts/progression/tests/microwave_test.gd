extends Node
## Test van de Microwave in de echte stage (Forest), headless: kleur en gebruiksaantal horen bij de rang (alle vier),
## het geanimeerde model valt op het stilstaande model, het uitroepteken kijkt naar de camera, en de hele gebruiksketen
## (venster -> koken -> klaar -> pakken, tot de laatste keer en de ontploffing) met geluid, animatie, deeltjes en indicatoren.
## Print per stap PASS/FAIL.
##   godot --headless --path . res://scenes/progression/microwave_test.tscn --quit-after 4000 -- --no-save

const RANK_NUM := {"Common": 1, "Rare": 2, "Epic": 3, "Legendary": 4}
const USES := {"Common": 3, "Rare": 2, "Epic": 2, "Legendary": 1}

var passed := 0
var failed := 0


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not has_meta("runner"):
		# verhuis naar Run (blijft bestaan als de scène wisselt)
		var runner := Node.new()
		runner.set_script(get_script())
		runner.set_meta("runner", true)
		Run.add_child.call_deferred(runner)
		Run.autotest = true
		Run.start_new_run.call_deferred("Fox", "MapForest", 0)
		return
	_run.call_deferred()


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec, true, false, true).timeout


func _all() -> Array:
	var out: Array = []
	for n in get_tree().get_nodes_in_group("interactable"):
		var s: Script = n.get_script()
		if s and s.resource_path.get_file() == "microwave.gd":
			out.append(n)
	return out


## De wereld-AABB van een gevild model in rust, door elk hoekpunt door zijn botten te halen (Skin).
func _skinned_aabb(mi: MeshInstance3D) -> AABB:
	var skel := mi.get_node(mi.skeleton) as Skeleton3D
	var arrays := mi.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var per := bones.size() / verts.size()
	var skin := mi.skin
	var mn := Vector3(1e9, 1e9, 1e9)
	var mx := Vector3(-1e9, -1e9, -1e9)
	for i in verts.size():
		var p := Vector3.ZERO
		for j in per:
			var w := weights[i * per + j]
			if w <= 0.0:
				continue
			var b := bones[i * per + j]
			var bi := skin.get_bind_bone(b)
			if bi < 0:
				bi = skel.find_bone(skin.get_bind_name(b))
			p += w * (skel.get_bone_global_pose(bi) * skin.get_bind_pose(b) * verts[i])
		var wp := skel.global_transform * p
		mn = mn.min(wp)
		mx = mx.max(wp)
	return AABB(mn, mx - mn)


## Idem voor het stilstaande model (hoekpunten, niet de AABB van de gedraaide AABB).
func _static_aabb(mi: MeshInstance3D) -> AABB:
	var verts: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var mn := Vector3(1e9, 1e9, 1e9)
	var mx := Vector3(-1e9, -1e9, -1e9)
	for v in verts:
		var wp := mi.global_transform * v
		mn = mn.min(wp)
		mx = mx.max(wp)
	return AABB(mn, mx - mn)


func _tex_of(mat: Material) -> String:
	if mat is ShaderMaterial:
		var t: Variant = (mat as ShaderMaterial).get_shader_parameter("albedo_tex")
		return (t as Texture2D).resource_path if t is Texture2D else ""
	return ""


func _voice(node: Node, part: String) -> AudioStreamPlayer:
	if node == null:
		return null
	for c in node.get_children():
		if c is AudioStreamPlayer and (c as AudioStreamPlayer).stream != null and (c as AudioStreamPlayer).stream.resource_path.contains(part):
			return c as AudioStreamPlayer
	return null


func _skel(mw: Node) -> Skeleton3D:
	var mi := mw._skins[0] as MeshInstance3D
	return mi.get_node(mi.skeleton) as Skeleton3D


func _door_rot(mw: Node) -> Quaternion:
	var sk := _skel(mw)
	return sk.get_bone_pose_rotation(sk.find_bone("Door"))


func _run() -> void:
	while Run.stage == null or Run.stage.player == null:
		await _wait(0.2)
	await _wait(6.0)               # het aankomst-portaal bestuurt de speler tot ~5 s
	var inv: Node = Run.inventory
	var player: Node3D = Run.stage.player
	var mws := _all()
	check("er staat een Microwave in de stage", not mws.is_empty(), str(mws.size()))
	if mws.is_empty():
		_end()
		return
	# --- 2.5: kleur en gebruiksaantal horen bij de rang, bij alle gerolde Microwaves
	for m in mws:
		var mat: Material = (m._skins[0] as MeshInstance3D).get_surface_override_material(0)
		var want: String = "m_microwave%d @%d.tres" % [RANK_NUM[m.rank], 243 + RANK_NUM[m.rank]]
		check("gerolde Microwave (%s): materiaal bij de rang" % m.rank, mat != null and mat.resource_path.ends_with(want), mat.resource_path if mat else "geen")
	var mw: Node = mws[0]
	check("model is het geanimeerde model, stilstaande mesh uit", mw._model != null and not mw._mesh.visible and mw._skins.size() == 1)
	for r in RANK_NUM:
		mw.set_rank(r)
		var mat2: Material = (mw._skins[0] as MeshInstance3D).get_surface_override_material(0)
		var n: int = RANK_NUM[r]
		check("rang %s: materiaal m_microwave%d, textuur t_microwave%d" % [r, n, n],
			mat2 != null and mat2.resource_path.contains("m_microwave%d " % n) and _tex_of(mat2).contains("t_microwave%d " % n), "%s | %s" % [mat2.resource_path if mat2 else "-", _tex_of(mat2)])
		check("rang %s: %d gebruik(en)" % [r, USES[r]], mw.uses_left == USES[r], str(mw.uses_left))
		var mat3: Material = mw._mesh.get_surface_override_material(0)
		check("rang %s: ook de stilstaande mesh heeft de kleur" % r, mat3 != null and mat3.resource_path == mat2.resource_path)
	# --- het geanimeerde model valt op het stilstaande model
	await _wait(0.3)
	var wa: AABB = _static_aabb(mw._mesh)
	_skel(mw).reset_bone_poses()                           # rust-pose (de animatie zet de deur daarna weer)
	var ws: AABB = _skinned_aabb(mw._skins[0])
	mw._ap.play("Idle")                                    # de deur terug in de Idle-stand
	var dp: float = (wa.position - ws.position).length() + (wa.size - ws.size).length()
	check("geanimeerd model op de plek van het stilstaande (rust-pose)", dp < 0.35, "%s | %s" % [str(wa), str(ws)])
	# --- de witte rand bij het gekozen object zit om het geanimeerde model (outline_roots)
	var outline := load("res://scripts/progression/interactables/interact_outline.gd")
	outline.start(mw)
	check("interactie-rand om het geanimeerde model", (mw._skins[0] as MeshInstance3D).find_children("_outline", "MeshInstance3D", true, false).size() > 0)
	outline.stop(mw)
	# --- uitroepteken: kijkt naar de camera en golft
	var cam := get_viewport().get_camera_3d()
	check("er is een camera", cam != null)
	var excl: Node3D = mw._excl
	check("uitroepteken aan", excl != null and excl.visible)
	if cam and excl:
		var front: Vector3 = (excl.global_basis * Vector3(0, 0, -1)).normalized()      # de quad kijkt naar -Z (Unity Quad)
		var to_cam := (cam.global_position - excl.global_position).normalized()
		check("uitroepteken kijkt naar de camera", front.dot(to_cam) > 0.95, "%.3f" % front.dot(to_cam))
		var s0 := excl.scale.x
		await _wait(0.45)
		check("uitroepteken golft (ObjectAnimation)", absf(excl.scale.x - s0) > 0.001 and excl.scale.x > 1.5 and excl.scale.x < 2.5, "%.3f -> %.3f" % [s0, excl.scale.x])
	var idle_door := _door_rot(mw)
	# --- de hele keten met een Epic Microwave (2 gebruiken, kooktijd 8 s)
	mw.set_rank("Epic")
	var pool: Array = ItemRegistry.pool("Epic").filter(func(e): return int(ItemRegistry.data_for(e).get("maxAmount", 0)) == 0)
	check("er zijn Epic-items", pool.size() >= 3, str(pool.size()))
	for i in 3:
		inv.add_item(pool[i])
	inv.change_gold(5000.0)
	check("unique_items van de rang >= 2", mw.unique_items().size() >= 2, str(mw.unique_items().size()))
	check("kan gebruikt worden", mw.can_interact(player))
	var g0: float = inv.gold
	var interacted: bool = mw.interact(player)             # opent het venster; autotest kiest het eerste item
	check("interact opent het venster (geeft false)", not interacted)
	var waited := 0.0
	while not mw.cooking and waited < 3.0:
		await _wait(0.1)
		waited += 0.1
	check("na het kiezen kookt hij", mw.cooking, "%.1f s" % waited)
	check("goud betaald", inv.gold < g0, "%.0f -> %.0f" % [g0, inv.gold])
	check("kooktijd Epic = 8 s", is_equal_approx(mw._cook_total, 8.0), str(mw._cook_total))
	check("1 gebruik minder", mw.uses_left == 1, str(mw.uses_left))
	await _wait(0.4)
	check("uitroepteken uit tijdens het koken", not excl.visible)
	check("kookdeeltjes aan", mw._cook_particles.visible and mw._fx_cook != null and bool(mw._fx_cook.get("active")))
	check("voortgangsbalk aan", mw._bar != null and mw._bar.visible)
	check("animatie Start of Cooking", ["Start", "Cooking"].has(mw._ap.assigned_animation), mw._ap.assigned_animation)
	var v_start := _voice(mw._sfx_start, "MicrowaveStart")
	check("geluid MicrowaveStart speelt", v_start != null and v_start.playing)
	check("de deur staat anders dan bij Idle", _door_rot(mw).angle_to(idle_door) > 0.05, "%.3f" % _door_rot(mw).angle_to(idle_door))
	await _wait(1.2)
	check("animatie loopt door naar Cooking", mw._ap.assigned_animation == "Cooking", mw._ap.assigned_animation)
	check("kan niet gebruikt worden tijdens het koken", not mw.can_interact(player))
	mw.cook_until = MyTime.time + 0.3                      # kooktijd overslaan
	await _wait(0.6)
	check("klaar: heeft een item", mw.has_item and not mw.cooking)
	check("klaar: uitroepteken aan", excl.visible)
	check("klaar: Particles aan met het item-icoon", mw._particles.visible and mw._icon != null and mw._icon.texture != null and mw._fx_ready != null)
	check("klaar: kookdeeltjes en balk uit", not mw._cook_particles.visible and not mw._bar.visible)
	check("klaar: animatie Finish of FinishIdle", ["Finish", "FinishIdle"].has(mw._ap.assigned_animation), mw._ap.assigned_animation)
	check("klaar: geluid MicrowaveFinished", _voice(mw._sfx_finish, "MicrowaveFinished") != null)
	var v_start2 := _voice(mw._sfx_start, "MicrowaveStart")
	check("klaar: MicrowaveStart gestopt", v_start2 == null or not v_start2.playing)
	var amb := _voice(mw._particles, "LevelupAmbience")
	check("klaar: lus LevelupAmbience speelt", amb != null and amb.playing)
	var nm: String = ItemRegistry.data_for(mw.new_item).get("localizedName", mw.new_item)
	check("klaar: kan gepakt worden, prompt noemt het item", mw.can_interact(player) and mw.prompt_text().contains(nm), mw.prompt_text())
	check("klaar: de deur is open (anders dan Idle)", _door_rot(mw).angle_to(idle_door) > 0.3, "%.3f" % _door_rot(mw).angle_to(idle_door))
	await _wait(1.0)
	check("klaar: FinishIdle, de deur blijft open", mw._ap.assigned_animation == "FinishIdle" and _door_rot(mw).angle_to(idle_door) > 0.3, mw._ap.assigned_animation)
	# pakken
	var n0: int = inv.item_inventory.get_amount(mw.new_item)
	var taken: bool = mw.interact(player)
	check("pakken geeft true en +1 van het item", taken and inv.item_inventory.get_amount(mw.new_item) == n0 + 1, "%d -> %d" % [n0, inv.item_inventory.get_amount(mw.new_item)])
	check("pakken: Particles uit, uitroepteken blijft aan", not mw._particles.visible and excl.visible)
	check("pakken: animatie Idle", mw._ap.assigned_animation == "Idle", mw._ap.assigned_animation)
	await _wait(0.2)
	amb = _voice(mw._particles, "LevelupAmbience")
	check("pakken: lus stopt", amb == null or not amb.playing)
	check("nog niet ontploft", not mw.exploded and not mw.done)
	# tweede (laatste) gebruik
	await _wait(0.6)
	check("tweede keer kan het", mw.can_interact(player))
	if mw.unique_items().size() < 2:
		inv.add_item(pool[2])
	mw.cook(mw.unique_items()[0])
	await _wait(0.2)
	check("tweede keer kookt hij en heeft geen gebruik meer", mw.cooking and mw.uses_left == 0)
	mw.cook_until = MyTime.time + 0.2
	await _wait(0.6)
	check("tweede keer klaar", mw.has_item)
	mw.interact(player)
	await _wait(0.3)
	check("laatste item gepakt: nog niet ontploft (0,5 s wachten)", not mw.exploded)
	await _wait(0.6)
	check("ontploft", mw.exploded and mw.done)
	check("ontploft: uit de groep interactable", not mw.is_in_group("interactable"))
	check("ontploft: uitroepteken uit", not excl.visible)
	check("ontploft: minimap-icoon uit", mw._minimap != null and not mw._minimap.visible)
	check("ontploft: NukeExplosion aan", mw._nuke.visible)
	var boom := _voice(mw._nuke, "MicrowaveExplosion")
	check("ontploft: explosiegeluid", boom != null and boom.playing)
	check("ontploft: animatie Explode of ExplodedIdle", ["Explode", "ExplodedIdle"].has(mw._ap.assigned_animation), mw._ap.assigned_animation)
	check("ontploft: model blijft staan", is_instance_valid(mw._model) and mw._model.is_inside_tree() and mw._model.visible)
	check("ontploft: kan niet meer gebruikt worden", not mw.can_interact(player))
	await _wait(2.0)
	check("daarna ExplodedIdle", mw._ap.assigned_animation == "ExplodedIdle", mw._ap.assigned_animation)
	var sk := _skel(mw)
	var flip := sk.get_bone_pose_rotation(sk.find_bone("Microwave")).angle_to(Quaternion.IDENTITY)
	check("ExplodedIdle: het model staat omgekeerd (180 graden)", absf(flip - PI) < 0.2, "%.2f rad" % flip)
	_end()


func _end() -> void:
	print("MICROWAVE TEST: %d passed, %d failed" % [passed, failed])
	get_tree().quit(1 if failed > 0 else 0)
