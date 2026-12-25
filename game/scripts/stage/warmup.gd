extends Node
## Vooraf tekenen (README "Switch: laden"): de GPU maakt voor elke nieuwe combinatie van shader, mesh-opbouw en
## beeldformaat een pipeline, de eerste keer dat hij getekend wordt. Op de Switch (Mesa NVK, trage cpu) kost dat per stuk
## tientallen tot honderden ms: een hapering als er een nieuwe vijand, een effect of een kist verschijnt. Daarom tekent
## deze node bij het begin van een stage alles wat later nog komt één keer, buiten beeld:
##   - in een SubViewport van 256 x 256 (3D op volle schaal) die dezelfde wereld deelt (zelfde licht, mist, omgeving) en
##     hetzelfde beeldformaat heeft als het scherm, met een eigen camera achter de spelerscamera (die ziet het dus niet);
##   - de vijandsoorten van de stage zoals enemy_render.gd ze tekent (MultiMesh met kleur en custom), en de
##     elite-/baas-pictogrammen;
##   - elke MultiMesh of verborgen mesh in de stage die nog niets tekent (XP-orbs, power-ups, ...);
##   - de meshes van de prefabs in de laadbundels (kisten, aanvallen, portaal, ...), en de materialen uit de bundels die
##     daarmee nog niet getekend zijn (doorzichtige bomen achter de camera) op een mesh uit de bundel;
##   - de effecten die de opname in deze map zag (UnityFx.spawn, stil, daarna terug in de pool: de eerste echte keer
##     hoeft hij ook niet meer gebouwd te worden);
##   - algemene renderstanden die pas later in het spel komen en nergens in de stage staan (Sprite3D/Label3D boven de
##     speler, onbelichte vlakken: _states);
##   - de materialen van de UI (verborgen vensters) in een 2D-SubViewport met hetzelfde formaat.
## Geen botsing, geen geluid, geen schaduw, niets in beeld; na WAIT s is alles weg. Aan in een export (met laadbundels)
## of met "-- --warmup"; uit met "-- --no-warmup". Data start hem bij Events.stage_started.
## Godot 4.7 compileert pipelines daarna ook zelf op de achtergrond (ubershaders); dit zorgt dat dat gebeurt terwijl het
## scherm nog zwart is en niet midden in een gevecht: stage.gd houdt het zwart (StartBlackOverlay) tot drawn() waar is.

# niet kleiner: de gloed (glow) van de stage (niveaus 1-6) wil genoeg mip-niveaus. De 3D-maat telt: bij 64 x 64 gaf elk
# warm-beeld ~19 renderfouten (p_mipmap out of bounds, framebuffer null) [M]. Op de Switch zet de override.cfg van de
# lader rendering/scaling_3d/scale = 0,75 voor elke nieuwe Viewport, dus rekende 256 als 192 en kwamen de fouten terug
# (19-10: 8 ketens, 132 regels naar de SD) [M]; daarom zet _make_viewport de schaal zelf op 1,0 (pc-proef met Mobile en
# 0,75 in project.godot: 256 x 256 gaf 18 fouten, met 1,0 geen [M]; dat de schaal per viewport hetzelfde doet is [A]).
const SIZE := Vector2i(256, 256)
const DRAW_FRAMES := 8              # zoveel beelden tekent de SubViewport
const WAIT := 0.6                   # dan pas weg: de effecten gaan na FX_TIMEOUT terug in hun pool
const FX_TIMEOUT := 0.3
const BEHIND := 80.0                # m achter de spelerscamera
const GRID := 12                    # stukken per rij
const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")   # het lettertype van de Label3D's in het spel

var _vp3: SubViewport = null
var _vp2: SubViewport = null
var _root3: Node3D = null
var _origin := Vector3.ZERO
var _fwd := Vector3.FORWARD
var _right := Vector3.RIGHT
var _n3 := 0
var _n2 := 0
var _seen := {}
var _frames := 0
var _t := 0.0
var stats := {}


func _ready() -> void:
	name = "Warmup"
	process_mode = Node.PROCESS_MODE_ALWAYS
	var stage := get_parent()
	var main_vp := get_viewport()
	var cam := main_vp.get_camera_3d()
	if cam == null:
		queue_free()
		return
	var t0 := Time.get_ticks_msec()
	# achter de spelerscamera (Godot: vooruit = -Z); de warm-camera kijkt de andere kant op, nog verder weg
	var cb := cam.global_transform.basis.orthonormalized()
	_fwd = cb.z
	_right = -cb.x
	var cam_pos := cam.global_position + _fwd * BEHIND
	_origin = cam_pos + _fwd * 8.0
	var wb := Basis(-cb.x, cb.y, -cb.z)
	_vp3 = _make_viewport(main_vp)
	add_child(_vp3)
	var wc := Camera3D.new()
	wc.fov = 75.0
	wc.far = 100.0
	_vp3.add_child(wc)
	wc.global_transform = Transform3D(wb, cam_pos)
	wc.current = true
	_root3 = Node3D.new()
	_vp3.add_child(_root3)
	_vp2 = _make_viewport(main_vp)
	add_child(_vp2)
	_enemies(stage)
	_scan(stage)
	_prefabs()
	_materials()
	_states()
	_fx()
	_ui(stage)
	stats["ms"] = Time.get_ticks_msec() - t0
	print("Warmup: %s" % JSON.stringify(stats))


## Klaar met tekenen (de SubViewports staan stil): stage.gd haalt dan pas het zwart weg (StartBlackOverlay).
func drawn() -> bool:
	return _frames >= DRAW_FRAMES


func _process(d: float) -> void:
	_frames += 1
	_t += d
	if _frames == DRAW_FRAMES and _vp3:
		_vp3.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_vp2.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if _frames >= DRAW_FRAMES and _t >= WAIT:
		queue_free()


## SubViewport met hetzelfde 2D/3D-beeldformaat als het scherm (anders zijn het andere pipelines).
func _make_viewport(main_vp: Viewport) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = SIZE
	vp.own_world_3d = false
	vp.use_hdr_2d = main_vp.use_hdr_2d
	vp.msaa_3d = main_vp.msaa_3d
	vp.msaa_2d = main_vp.msaa_2d
	vp.screen_space_aa = main_vp.screen_space_aa
	vp.use_taa = main_vp.use_taa
	vp.use_debanding = main_vp.use_debanding
	vp.scaling_3d_mode = main_vp.scaling_3d_mode
	vp.scaling_3d_scale = 1.0       # niet de 0,75 van de project-override van de lader (zie SIZE): genoeg mips voor de gloed
	vp.canvas_item_default_texture_filter = main_vp.canvas_item_default_texture_filter
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.audio_listener_enable_3d = false
	vp.audio_listener_enable_2d = false
	vp.gui_disable_input = true
	return vp


## Een plek in het raster voor het warm-camerabeeld; `size` = grootste maat, het stuk wordt ~0,5 m.
func _place(n: Node3D, size: float) -> void:
	var i := _n3
	_n3 += 1
	var x := float(i % GRID) - GRID * 0.5
	var y := float(i / GRID % GRID) - GRID * 0.5
	var z := float(i / (GRID * GRID))
	var s := 0.5 / maxf(size, 0.01)
	n.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * s), _origin + _right * x * 0.6 + Vector3.UP * y * 0.6
		+ _fwd * z * 0.5)


func _key(mesh: Mesh, mat: Material, kind: String) -> String:
	return "%s:%d:%d" % [kind, mesh.get_instance_id() if mesh else 0, mat.get_instance_id() if mat else 0]


## Zelfde soort node (MultiMesh met dezelfde opbouw, of een gewone mesh) met dezelfde mesh en materialen.
func _mirror_mm(src: MultiMesh, mat: Material, overlay: Material) -> void:
	if src == null or src.mesh == null:
		return
	var k := _key(src.mesh, mat, "mm%d%d%d" % [src.transform_format, int(src.use_colors), int(src.use_custom_data)])
	if _seen.has(k):
		return
	_seen[k] = true
	var mm := MultiMesh.new()
	mm.transform_format = src.transform_format
	mm.use_colors = src.use_colors
	mm.use_custom_data = src.use_custom_data
	mm.mesh = src.mesh
	mm.instance_count = 1
	if mm.transform_format == MultiMesh.TRANSFORM_3D:
		mm.set_instance_transform(0, Transform3D.IDENTITY)
	else:
		mm.set_instance_transform_2d(0, Transform2D.IDENTITY)
	if mm.use_colors:
		mm.set_instance_color(0, Color.WHITE)
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	mi.material_overlay = overlay
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root3.add_child(mi)
	_place(mi, src.mesh.get_aabb().get_longest_axis_size())
	stats["multimesh"] = int(stats.get("multimesh", 0)) + 1


func _mirror_mesh(src: MeshInstance3D) -> void:
	if src.mesh == null:
		return
	var overrides: Array = []
	for i in src.get_surface_override_material_count():
		overrides.append(src.get_surface_override_material(i))
	var k := _key(src.mesh, src.material_override, "mesh") + str(overrides.map(func(m: Variant) -> int: return (m as Object).get_instance_id() if m else 0))
	if _seen.has(k):
		return
	_seen[k] = true
	var mi := MeshInstance3D.new()
	mi.mesh = src.mesh
	mi.material_override = src.material_override
	mi.material_overlay = src.material_overlay
	for i in overrides.size():
		if overrides[i]:
			mi.set_surface_override_material(i, overrides[i])
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root3.add_child(mi)
	_place(mi, src.mesh.get_aabb().get_longest_axis_size())
	stats["mesh"] = int(stats.get("mesh", 0)) + 1


## De vijandsoorten zoals enemy_render.gd ze tekent (_bucket: MultiMesh TRANSFORM_3D met kleur en custom, materiaal
## van de soort) en de pictogrammen boven elites en bazen (setup).
func _enemies(stage: Node) -> void:
	var em: Node = stage.get("enemies")
	var types: Variant = em.get("types") if em else null
	if types == null:
		return
	for t in types.get("types"):
		if not bool(t.get("loaded")) or t.get("material") == null or (t.get("meshes") as Array).is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = (t.get("meshes") as Array)[0]
		_mirror_mm(mm, t.get("material"), null)
	var q := QuadMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	q.material = mat
	var im := MultiMesh.new()
	im.transform_format = MultiMesh.TRANSFORM_3D
	im.mesh = q
	_mirror_mm(im, null, null)


## Alles in de stage dat nog niets tekent: MultiMeshes zonder zichtbare exemplaren, verborgen meshes.
func _scan(stage: Node) -> void:
	var stack: Array[Node] = [stage]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n == self:
			continue
		stack.append_array(n.get_children())
		if n is MultiMeshInstance3D:
			var mmi := n as MultiMeshInstance3D
			var mm := mmi.multimesh
			if mm and (mm.instance_count == 0 or mm.visible_instance_count == 0 or not mmi.is_visible_in_tree()):
				_mirror_mm(mm, mmi.material_override, mmi.material_overlay)
		elif n is MeshInstance3D and not (n as MeshInstance3D).is_visible_in_tree():
			_mirror_mesh(n as MeshInstance3D)


## De meshes in de prefabs van de laadbundels (zonder ze in de boom te zetten: geen botsing, geen gedrag).
func _prefabs() -> void:
	for ps in Data.bundle_resources("PackedScene"):
		var inst := (ps as PackedScene).instantiate()
		if inst == null:
			continue
		var stack: Array[Node] = [inst]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			stack.append_array(n.get_children())
			if n is MeshInstance3D:
				_mirror_mesh(n as MeshInstance3D)
			elif n is MultiMeshInstance3D:
				_mirror_mm((n as MultiMeshInstance3D).multimesh, (n as MultiMeshInstance3D).material_override,
					(n as MultiMeshInstance3D).material_overlay)
		inst.free()
		stats["prefabs"] = int(stats.get("prefabs", 0)) + 1


## Materialen uit de bundels die nog niet getekend zijn (bv. de doorzichtige van bomen achter de camera, camera_fade.gd):
## op een mesh uit de bundel (meshes uit .obj hebben dezelfde opbouw).
func _materials() -> void:
	var mesh: Mesh = null
	for m in Data.bundle_resources("ArrayMesh"):
		if (m as Mesh).get_surface_count() > 0:
			mesh = m
			break
	if mesh == null:
		return
	var used := {}
	for k in _seen:
		used[str(k).get_slice(":", 2).get_slice("[", 0)] = true
	for mat in Data.bundle_resources("Material"):
		if used.has(str((mat as Object).get_instance_id())):
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_root3.add_child(mi)
		_place(mi, mesh.get_aabb().get_longest_axis_size())
		stats["materials"] = int(stats.get("materials", 0)) + 1


## Renderstanden die in het spel pas later voor het eerst komen en niet in de stage staan (19-10, Microwave-diagnose: een
## eigen shader per stand, op de Switch een hapering bij het eerste gebruik) [M][A]: Sprite3D billboard onbelicht, met en
## zonder no_depth_test, filter nearest en linear (item oppakken, kist verbannen, Microwave, eindbaas), het kist-icoon
## (geen billboard, nearest), Label3D billboard zonder dieptetest (het aantal bij een item; vaste maat bij de pylon) en
## een onbelicht ondoorzichtig vlak (Microwave-balk; de bol van de baas heeft dezelfde vertex-opbouw). Sprite3D en
## Label3D delen per stand één materiaal (BaseMaterial3D.get_material_for_2d), dus dit is dezelfde shader als in het spel.
func _states() -> void:
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(Color.WHITE)
	var tex := ImageTexture.create_from_image(img)
	for no_depth in [true, false]:
		for filt in [BaseMaterial3D.TEXTURE_FILTER_NEAREST, BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS]:
			var s := Sprite3D.new()
			s.texture = tex
			s.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			s.shaded = false
			s.no_depth_test = no_depth
			s.texture_filter = filt
			_put_state(s)
	var ci := Sprite3D.new()               # chest_opening_3d.gd: het icoon van het item in de kist
	ci.texture = tex
	ci.shaded = false
	ci.double_sided = true
	ci.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	ci.alpha_cut = SpriteBase3D.ALPHA_CUT_DISABLED
	_put_state(ci)
	var lab := Label3D.new()               # item_pickup_fx.gd / chest_window.gd
	lab.text = "1"
	lab.font = UNITY_UI.font("alagard SDF")
	lab.font_size = 64
	lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lab.no_depth_test = true
	lab.outline_size = 8
	_put_state(lab)
	var lf := Label3D.new()                # boss_pylon.gd: vaste maat op het scherm
	lf.text = "1"
	lf.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lf.no_depth_test = true
	lf.fixed_size = true
	lf.outline_size = 12
	_put_state(lf)
	var q := QuadMesh.new()                # microwave.gd _bar_quad, boss_orb.gd
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var mi := MeshInstance3D.new()
	mi.mesh = q
	mi.material_override = m
	_put_state(mi)


func _put_state(n: GeometryInstance3D) -> void:
	n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root3.add_child(n)
	_place(n, 0.5)
	stats["states"] = int(stats.get("states", 0)) + 1


## De effecten uit de opname: stil afspelen in beeld van de warm-camera; na FX_TIMEOUT terug in de pool.
## FX1 E7 (25-10, alleen LOW_END, Quality-sleutel fx_prewarm) [A]: de hete effecten (UnityFx.prewarm_list) tegelijk tot hun
## plafond, zodat een gevecht ze niet meer hoeft te bouwen (51-179 us per instantie op de pc, ~5,5x op de Switch [M]/[A]); ze
## gaan daarna allemaal in de pool (UnityFx.MAX_POOL is dan MAX_ACTIVE). Laden ~30-80 ms langer op de Switch [A].
func _fx() -> void:
	var pre := {}
	for row in UnityFx.prewarm_list():
		pre[UnityFx.path_of(str(row[0]))] = int(row[1])
	for p in Data.bundle_list("fx"):
		var n := 1
		var pp := UnityFx.path_of(str(p))
		if pre.has(pp):
			n = maxi(int(pre[pp]), 1)
			pre.erase(pp)
		for k in n:
			if _fx_one(str(p)):
				stats["fx" if k == 0 else "fx_pre"] = int(stats.get("fx" if k == 0 else "fx_pre", 0)) + 1
	for pp in pre:                         # hete effecten die de opname niet zag
		for k in int(pre[pp]):
			if _fx_one(str(pp)):
				stats["fx_pre"] = int(stats.get("fx_pre", 0)) + 1


func _fx_one(key: String) -> bool:
	var x := Transform3D(Basis(), _origin + _right * (float(_n3 % GRID) - GRID * 0.5) * 0.6)
	_n3 += 1
	return UnityFx.spawn(key, x, _root3, {"silent": true, "timeout": FX_TIMEOUT}) != null


## Materialen van de UI (ook van verborgen vensters): een klein vlak per shader in de 2D-SubViewport.
func _ui(stage: Node) -> void:
	var ui: Node = stage.get("ui")
	if ui == null:
		return
	var stack: Array[Node] = [ui]
	var done := {}
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if not (n is CanvasItem):
			continue
		var m := (n as CanvasItem).material
		if m == null:
			continue
		var key: int = (m as ShaderMaterial).shader.get_instance_id() if m is ShaderMaterial and (m as ShaderMaterial).shader else m.get_instance_id()
		if done.has(key):
			continue
		done[key] = true
		var r := ColorRect.new()
		r.size = Vector2(4, 4)
		r.position = Vector2(float(_n2 % 16) * 4.0, float(_n2 / 16) * 4.0)
		r.material = m
		_vp2.add_child(r)
		_n2 += 1
	stats["ui"] = _n2
