class_name CombatFx
## Eenvoudige eigen effecten (vonk, ring, bliksem, zwaai) met de texturen van het spel. Wapens en items gebruiken de
## omgezette effecten van het origineel (UnityFx, scripts/fx/unity_fx.gd); dit is alleen nog de terugval als een
## prefab geen deeltjes heeft, en voor beelden van andere onderdelen. [O] keuze: kleuren en duur op het oog.

const TEX_SOFT := "res://assets/mb/textures/SmoothCircleBlurred @946.png"
const TEX_PARTICLE := "res://assets/mb/textures/Default-ParticleSystem @465.png"
const TEX_RING := "res://assets/mb/textures/HollowCircle @1113.png"
const TEX_CIRCLE := "res://assets/mb/textures/Circle @135.png"

static var _mats: Dictionary = {}
static var _quad: QuadMesh = null
static var _sphere: SphereMesh = null

const QUALITY := preload("res://scripts/core/quality.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")
## Q1 (Switch-test 8, 25-10) [A] eigen keuze, alleen LOW_END (Quality-sleutel "fx_bolt_pool"; pc: false = zoals eerst): de bliksem
## van lightning() en zijn flits hergebruiken. Een nieuwe bliksem bouwde elke keer een ImmediateMesh, twee MeshInstance3D's, twee
## materialen (het eigen materiaal en de kopie van fade) en deed twee keer add_child en queue_free: 87 µs per bliksem op de pc,
## headless, dus nog zonder echte GPU-buffers en materialen [M]. Electric Plug maakt er 6 + 4 (a - 1) per klap op de speler (ook
## bij elke klap van Kevin, elke tik met treffers): de dure 'spelerschade' van Switch-test 7 (tot 5,4 ms per tik) [A].
## Zelfde beeld en zelfde toeval: dezelfde randf-trekkingen in dezelfde volgorde, dezelfde mesh, dezelfde materiaalwaarden (de kleur
## en de alfa elke keer terug), dezelfde vervaagtijden. Klaar = verborgen en terug in de pool (in plaats van queue_free). De pool
## hoort bij de wortel (root(), de stage): onder een andere wortel komen nieuwe nodes, de oude gaan met hun stage weg.
const BOLT_POOL_MAX := 128
static var _bolt_free: Array = []        # vrije bliksems (MeshInstance3D met ArrayMesh en eigen materiaal), verborgen
static var _flash_free: Array = []       # vrije flitsen (MeshInstance3D met quad en eigen kopie van mat()), verborgen
static var _bolt_on := -1                # fx_bolt_pool: -1 = nog niet gelezen
static var _bolt_arr: Array = []         # de arrays voor add_surface_from_arrays (alleen ARRAY_VERTEX gevuld), hergebruikt
static var _flash_col: Dictionary = {}   # kleur -> albedo van mat(kleur) (zie _lightning_pooled)


static func root() -> Node:
	if Run.stage and is_instance_valid(Run.stage):
		return Run.stage
	var ml := Engine.get_main_loop() as SceneTree
	return ml.current_scene if ml else null


static func tex(path: String) -> Texture2D:
	return load(path) as Texture2D if ResourceLoader.exists(path) else null


## Onverlicht, additief (of gewoon doorzichtig) materiaal met een textuur, per kleur hergebruikt.
static func mat(color: Color, texture_path := TEX_SOFT, additive := true, billboard := true) -> StandardMaterial3D:
	var key := "%s|%s|%s|%s" % [color.to_html(), texture_path, additive, billboard]
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if additive else BaseMaterial3D.BLEND_MODE_MIX
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = false
	m.albedo_color = color
	m.vertex_color_use_as_albedo = true
	if texture_path != "":
		m.albedo_texture = tex(texture_path)
	if billboard:
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		m.billboard_keep_scale = true
	_mats[key] = m
	return m


## Vervagen tot onzichtbaar in duration s (na delay s): de alfa van albedo_color naar 0, op een eigen kopie van het
## materiaal (mat() deelt materialen per kleur; own = het materiaal is al van deze node). Niet met
## GeometryInstance3D.transparency: Forward Mobile (Switch) negeert die [M] (Godot 4.7.2, vlak 0,5 met transparency 0 /
## 0,5 / 0,9: Mobile 0,214 / 0,214 / 0,214, Forward+ 0,214 / 0,107 / 0,021), dus daar bleven deze effecten vol
## zichtbaar en verdwenen ze in een keer. Zelfde rekensom (alfa x (1 - t)) en zelfde shader (geen nieuwe pipeline).
## tools/test_no_transparency_tween.gd bewaakt dat niemand de oude manier terugzet.
static func fade(tw: Tween, gi: GeometryInstance3D, duration: float, delay := 0.0, own := false) -> void:
	var m := gi.material_override as BaseMaterial3D
	if m == null:
		tw.tween_interval(duration + delay)      # niets om te vervagen (komt hier niet voor): alleen de wachttijd
		return
	if not own:
		m = m.duplicate() as BaseMaterial3D
		gi.material_override = m
	var tp := tw.tween_property(m, "albedo_color:a", 0.0, duration)
	if delay > 0.0:
		tp.set_delay(delay)


static func quad() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2(1, 1)
	return _quad


## Een plat beeldje dat naar de camera kijkt.
static func sprite(color: Color, size: float, texture_path := TEX_SOFT, additive := true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = quad()
	mi.material_override = mat(color, texture_path, additive, true)
	mi.scale = Vector3.ONE * size
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## Deeltjesspoor (voor vuurballen, kogels, zielen).
static func trail(color: Color, size: float, amount := 24, lifetime := 0.35) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = lifetime
	p.local_coords = false
	p.draw_pass_1 = quad()
	p.material_override = mat(color, TEX_PARTICLE, true, true)
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3.UP
	pm.spread = 180.0
	pm.initial_velocity_min = 0.2
	pm.initial_velocity_max = 1.2
	pm.gravity = Vector3(0, 1.5, 0)
	pm.scale_min = size * 0.6
	pm.scale_max = size
	var curve := Curve.new()
	curve.add_point(Vector2(0, 1))
	curve.add_point(Vector2(1, 0))
	var ct := CurveTexture.new()
	ct.curve = curve
	pm.scale_curve = ct
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 1))
	grad.set_color(1, Color(1, 1, 1, 0))
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	pm.color_ramp = gt
	p.process_material = pm
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p


static func _add(n: Node3D, pos: Vector3) -> bool:
	var r := root()
	if r == null:
		n.free()
		return false
	r.add_child(n)
	n.global_position = pos
	return true


## Ontploffing: een flits die groeit tot de straal en vervaagt.
static func explosion(pos: Vector3, radius: float, color := Color(1, 0.55, 0.15), duration := 0.35) -> void:
	var s := sprite(color, 0.1)
	if not _add(s, pos):
		return
	var tw := s.create_tween()
	tw.tween_property(s, "scale", Vector3.ONE * radius * 2.2, duration * 0.4).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	fade(tw.parallel(), s, duration, duration * 0.2)
	tw.tween_callback(s.queue_free)
	ring(pos + Vector3.UP * 0.1, radius, color, duration)


## Platte ring op de grond die tot de straal groeit.
static func ring(pos: Vector3, radius: float, color := Color(1, 1, 1), duration := 0.35) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = quad()
	mi.material_override = mat(color, TEX_RING, true, false)
	mi.rotation_degrees = Vector3(-90, 0, 0)
	mi.scale = Vector3.ONE * 0.2
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if not _add(mi, pos):
		return
	var tw := mi.create_tween()
	tw.tween_property(mi, "scale", Vector3(radius * 2.0, radius * 2.0, 1.0), duration).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	fade(tw.parallel(), mi, duration)
	tw.tween_callback(mi.queue_free)


## Bliksem: een zigzaglijn van a naar b die snel vervaagt.
static func lightning(from: Vector3, to: Vector3, color := Color(0.55, 0.75, 1.0), duration := 0.18) -> void:
	PERF_LOG.cnt[PERF_LOG.C_BOLT] += 1           # [perf sys] teller (Q1): bliksems
	if _bolt_pool():
		_lightning_pooled(from, to, color, duration)
		return
	var im := ImmediateMesh.new()
	var mi := MeshInstance3D.new()
	mi.mesh = im
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = color
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var r := root()
	if r == null:
		mi.free()
		return
	r.add_child(mi)
	mi.global_position = Vector3.ZERO
	var seg := 10
	var side := (to - from).cross(Vector3.FORWARD if absf((to - from).normalized().y) > 0.9 else Vector3.UP).normalized()
	var pts: Array = [from]
	for i in range(1, seg):
		var t := float(i) / seg
		pts.append(from.lerp(to, t) + side * randf_range(-0.6, 0.6) + Vector3(randf_range(-0.3, 0.3), 0, randf_range(-0.3, 0.3)))
	pts.append(to)
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var w := 0.18
	for i in pts.size() - 1:
		var a: Vector3 = pts[i]
		var b: Vector3 = pts[i + 1]
		var off := side * w
		im.surface_add_vertex(a - off); im.surface_add_vertex(a + off); im.surface_add_vertex(b + off)
		im.surface_add_vertex(a - off); im.surface_add_vertex(b + off); im.surface_add_vertex(b - off)
	im.surface_end()
	var tw := mi.create_tween()
	fade(tw, mi, duration, 0.0, true)                # eigen materiaal (m hierboven)
	tw.tween_callback(mi.queue_free)
	var flash := sprite(color, 2.5)
	if _add(flash, to):
		var tw2 := flash.create_tween()
		fade(tw2, flash, duration * 1.5)
		tw2.tween_callback(flash.queue_free)


## Q1: staat de pool aan (fx_bolt_pool)? Met een stand uit het debug-menu (Quality.overrides) elke keer gelezen, anders één keer.
static func _bolt_pool() -> bool:
	if not (QUALITY.overrides as Dictionary).is_empty():
		return bool(QUALITY.value("fx_bolt_pool", false))
	if _bolt_on < 0:
		_bolt_on = 1 if bool(QUALITY.value("fx_bolt_pool", false)) else 0
	return _bolt_on == 1


## Q1: lightning() met hergebruikte nodes. Zelfde stappen in dezelfde volgorde als hierboven (de randf-trekkingen, de hoekpunten,
## de tweens); alleen de nodes, de mesh en de materialen komen uit de pool. De mesh is een ArrayMesh met dezelfde 60 hoekpunten
## (alleen posities, zoals ImmediateMesh ze maakt; de AABB tot op een afronding van ~1e-6 m gelijk [M]) in één aanroep in plaats
## van 60 x surface_add_vertex.
static func _lightning_pooled(from: Vector3, to: Vector3, color: Color, duration: float) -> void:
	var r := root()
	if r == null:
		return
	var mi := _bolt_take(r)
	var am := mi.mesh as ArrayMesh
	(mi.material_override as StandardMaterial3D).albedo_color = color
	mi.global_position = Vector3.ZERO
	mi.visible = true
	var seg := 10
	var side := (to - from).cross(Vector3.FORWARD if absf((to - from).normalized().y) > 0.9 else Vector3.UP).normalized()
	var pts := PackedVector3Array()
	pts.resize(seg + 1)
	pts[0] = from
	for i in range(1, seg):
		var t := float(i) / seg
		pts[i] = from.lerp(to, t) + side * randf_range(-0.6, 0.6) + Vector3(randf_range(-0.3, 0.3), 0, randf_range(-0.3, 0.3))
	pts[seg] = to
	var w := 0.18
	var off := side * w
	var verts := PackedVector3Array()
	verts.resize(seg * 6)
	var j := 0
	for i in seg:
		var a := pts[i]
		var b := pts[i + 1]
		verts[j] = a - off
		verts[j + 1] = a + off
		verts[j + 2] = b + off
		verts[j + 3] = a - off
		verts[j + 4] = b + off
		verts[j + 5] = b - off
		j += 6
	if _bolt_arr.is_empty():
		_bolt_arr.resize(Mesh.ARRAY_MAX)
	_bolt_arr[Mesh.ARRAY_VERTEX] = verts
	am.clear_surfaces()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _bolt_arr)
	var tw := mi.create_tween()
	fade(tw, mi, duration, 0.0, true)
	tw.tween_callback(func() -> void: _bolt_back(mi, _bolt_free))
	# de flits: sprite(color, 2.5) met de kopie die fade() maakte, dus de kleur van mat(color) (die deelt per to_html, zie mat);
	# één keer per kleur gevraagd (de eerste vraag zet het materiaal in _mats, zoals sprite() deed)
	var fc: Variant = _flash_col.get(color)
	if fc == null:
		fc = mat(color, TEX_SOFT, true, true).albedo_color
		_flash_col[color] = fc
	var fl := _flash_take(r, color)
	(fl.material_override as StandardMaterial3D).albedo_color = fc
	fl.global_position = to
	fl.visible = true
	var tw2 := fl.create_tween()
	fade(tw2, fl, duration * 1.5, 0.0, true)
	tw2.tween_callback(func() -> void: _bolt_back(fl, _flash_free))


## Q1: een vrije bliksem onder wortel r, of een nieuwe (het materiaal zoals lightning() het bouwt), al in de boom.
static func _bolt_take(r: Node) -> MeshInstance3D:
	while not _bolt_free.is_empty():
		var v: Variant = _bolt_free.pop_back()
		if is_instance_valid(v) and (v as Node).get_parent() == r:
			return v
	var mi := MeshInstance3D.new()
	mi.mesh = ArrayMesh.new()
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	r.add_child(mi)
	return mi


## Q1: een vrije flits onder wortel r, of een nieuwe: sprite(color, 2.5) met een eigen kopie van het materiaal (zoals fade die maakte).
static func _flash_take(r: Node, color: Color) -> MeshInstance3D:
	while not _flash_free.is_empty():
		var v: Variant = _flash_free.pop_back()
		if is_instance_valid(v) and (v as Node).get_parent() == r:
			return v
	var fl := sprite(color, 2.5)
	fl.material_override = fl.material_override.duplicate()
	r.add_child(fl)
	return fl


## Q1: klaar met vervagen: verbergen en terug in de pool (vol: weg, zoals eerst).
static func _bolt_back(n: MeshInstance3D, pool: Array) -> void:
	if not is_instance_valid(n):
		return
	if pool.size() >= BOLT_POOL_MAX:
		n.queue_free()
		return
	n.visible = false
	pool.append(n)


## Zwaai: een platte boog voor de speler (zwaard, zeis, katana).
static func slash(pos: Vector3, forward: Vector3, radius: float, color := Color(1, 1, 1, 0.9), arc_deg := 150.0, duration := 0.22) -> void:
	var mi := MeshInstance3D.new()
	var am := ArrayMesh.new()
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var steps := 18
	var inner := 0.55
	for i in steps:
		var a0 := deg_to_rad(-arc_deg * 0.5 + arc_deg * i / steps)
		var a1 := deg_to_rad(-arc_deg * 0.5 + arc_deg * (i + 1) / steps)
		var p0 := Vector3(sin(a0), 0, cos(a0))
		var p1 := Vector3(sin(a1), 0, cos(a1))
		var c0 := Color(1, 1, 1, float(i) / steps)
		var c1 := Color(1, 1, 1, float(i + 1) / steps)
		verts.append_array([p0 * inner, p0, p1, p0 * inner, p1, p1 * inner])
		cols.append_array([c0, c0, c1, c0, c1, c1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_COLOR] = cols
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mi.mesh = am
	mi.material_override = mat(color, "", true, false)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if not _add(mi, pos):
		return
	var f := Vector3(forward.x, 0, forward.z)
	if f.length_squared() < 0.0001:
		f = Vector3.BACK
	mi.basis = Basis.looking_at(-f.normalized(), Vector3.UP).scaled(Vector3.ONE * radius)
	var tw := mi.create_tween()
	fade(tw, mi, duration)
	tw.tween_callback(mi.queue_free)


## Kort treffer-flitsje (GeneralProjectileHit).
static func hit(pos: Vector3, color := Color(1, 0.9, 0.6), size := 1.2) -> void:
	var s := sprite(color, size, TEX_PARTICLE)
	if not _add(s, pos):
		return
	var tw := s.create_tween()
	tw.tween_property(s, "scale", Vector3.ONE * size * 1.8, 0.12)
	fade(tw.parallel(), s, 0.15)
	tw.tween_callback(s.queue_free)
