extends RefCounted
## De witte rand om het object dat de speler kan gebruiken (BaseInteractable.StartHover / StopHover) [B]
## (C/_global/BaseInteractable.c, C/_global/Outline.c = het asset "Quick Outline"):
##   - DetectInteractables kiest het object (interact_range.gd); alleen dat object krijgt de rand, zolang het gekozen is.
##   - Alleen als showOutline aan staat (data/_components: bijna alles; PortalBlue, PortalFinal en Sniperman niet).
##   - AddComponent<Outline>: OutlineMode = OutlineVisible, OutlineWidth = 5, OutlineColor = GetColor():
##     wit (BaseInteractable); kist: #ffd745 als je hem kunt betalen, anders #bd2222 (InteractableChest.GetColor,
##     MyColorUtility.interactOutlineColor / interactDisabledOutlineColor). De kleur wordt alleen bij het begin gezet.
##   - Outline.Awake neemt alle (actieve) renderers onder het GameObject met de BaseInteractable en zet er twee
##     materialen bij: een masker (stencil) en een vulling (de mesh met gladde normalen naar buiten geschoven).
## Hier: per MeshInstance3D onder target een kind met een kopie van de mesh met gladde normalen (Outline.SmoothNormals:
## normalen van hoekpunten op dezelfde plek gemiddeld) en het masker met als next_pass de vulling. StopHover: weg.
## Minimap-pictogrammen (render-laag 20) slaan we over: die ziet alleen de minimap.
## Preload dit script (geen class_name; headless runs kennen nieuwe class_names niet).

const MASK_SHADER := preload("res://shaders/mb_interact_outline_mask.gdshader")
const FILL_SHADER := preload("res://shaders/mb_interact_outline_fill.gdshader")
const WIDTH := 5.0                              # BaseInteractable.StartHover: OutlineWidth 5 [B]
const COLOR := Color(1, 1, 1, 1)                # BaseInteractable.GetColor: wit [B]
const MINIMAP_BIT := 1 << 19                     # object_placer.gd MINIMAP_BIT (render-laag 20)
const META := "_interact_outline"
const PRIO_MASK := 100                          # wachtrij Transparent+100 (na de gewone doorzichtige dingen) [B]
const PRIO_FILL := 110                          # Transparent+110 [B]

static var _smooth := {}                         # mesh-id -> ArrayMesh met gladde normalen
static var _materials := {}                      # kleur -> masker-materiaal (next_pass = vulling)


## StartHover: rand om het object van dit gedrag (behaviour.target), als showOutline aan staat.
static func start(behaviour: Node) -> void:
	if behaviour == null or not is_instance_valid(behaviour):
		return
	var settings: Variant = behaviour.get("settings")
	if settings is Dictionary and not bool((settings as Dictionary).get("showOutline", true)):
		return
	var target: Variant = behaviour.get("target")
	if not (target is Node3D) or not is_instance_valid(target):
		return
	var t := target as Node3D
	if t.has_meta(META):
		return
	var color: Color = behaviour.outline_color() if behaviour.has_method("outline_color") else COLOR
	var mat := _material(color)
	var made: Array = []
	# outline_roots(): waar het zichtbare model van dit object hangt, als dat niet onder target zit (Shady Guy: het
	# geanimeerde model staat naast de prefab-node)
	var roots: Array = behaviour.outline_roots() if behaviour.has_method("outline_roots") else [t]
	var meshes: Array = []
	for r in roots:
		if r is Node and is_instance_valid(r):
			meshes.append_array((r as Node).find_children("*", "MeshInstance3D", true, false))
	for mi in meshes:
		var m := mi as MeshInstance3D
		if m.mesh == null or not m.is_visible_in_tree() or (m.layers & MINIMAP_BIT) != 0 or m.has_meta(META):
			continue
		var o := MeshInstance3D.new()
		o.name = "_outline"
		o.set_meta(META, true)
		o.mesh = _smooth_mesh(m.mesh)
		o.material_override = mat
		o.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		o.layers = m.layers
		o.skin = m.skin
		m.add_child(o)
		if m.skin != null and not m.skeleton.is_empty():
			var sk := m.get_node_or_null(m.skeleton)
			if sk:
				o.skeleton = o.get_path_to(sk)
		made.append(o)
	t.set_meta(META, made)


## StopHover: de rand weg.
static func stop(behaviour: Node) -> void:
	if behaviour == null or not is_instance_valid(behaviour):
		return
	var target: Variant = behaviour.get("target")
	if not (target is Node3D) or not is_instance_valid(target) or not (target as Node3D).has_meta(META):
		return
	var t := target as Node3D
	for o in t.get_meta(META):
		if is_instance_valid(o):
			(o as Node).queue_free()
	t.remove_meta(META)


static func _material(color: Color) -> ShaderMaterial:
	if _materials.has(color):
		return _materials[color]
	var fill := ShaderMaterial.new()
	fill.shader = FILL_SHADER
	fill.set_shader_parameter("outline_color", color)
	fill.set_shader_parameter("outline_width", WIDTH)
	fill.render_priority = PRIO_FILL
	var mask := ShaderMaterial.new()
	mask.shader = MASK_SHADER
	mask.render_priority = PRIO_MASK
	mask.next_pass = fill
	_materials[color] = mask
	return mask


## Outline.SmoothNormals [B]: hoekpunten op dezelfde plek krijgen het gemiddelde van hun normalen (over de hele mesh),
## zodat de naar buiten geschoven vulling bij harde randen geen gaten heeft. Eenmalig per mesh.
static func _smooth_mesh(mesh: Mesh) -> Mesh:
	var key := mesh.get_instance_id()
	if _smooth.has(key):
		return _smooth[key]
	var out := ArrayMesh.new()
	var sums := {}
	var all: Array = []
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		all.append(arr)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var ns: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		if ns.size() != vs.size():
			continue
		for i in vs.size():
			sums[vs[i]] = sums.get(vs[i], Vector3.ZERO) + ns[i]
	for s in all.size():
		var arr: Array = all[s]
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var ns := PackedVector3Array()
		ns.resize(vs.size())
		for i in vs.size():
			var n: Vector3 = sums.get(vs[i], Vector3.ZERO)
			ns[i] = n.normalized() if n.length_squared() > 1e-12 else Vector3.UP
		arr[Mesh.ARRAY_NORMAL] = ns
		arr[Mesh.ARRAY_TANGENT] = null
		var flags := 0
		var bones: Variant = arr[Mesh.ARRAY_BONES]
		if bones != null and vs.size() > 0 and (bones as PackedInt32Array).size() == vs.size() * 8:
			flags |= Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		out.add_surface_from_arrays(mesh.surface_get_primitive_type(s), arr, [], {}, flags)
	_smooth[key] = out
	return out
