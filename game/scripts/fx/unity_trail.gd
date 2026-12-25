extends Node3D
## TrailRenderer, LineRenderer en de Trails-module van een ParticleSystem als lint naar de camera (CPU, ArrayMesh).
## Het lint gaat per beeld in drie Packed-arrays en met een add_surface_from_arrays naar de mesh: dezelfde bytes als de
## ImmediateMesh van eerst (surface_set_color/uv/add_vertex per hoekpunt; vertex- en attribuutdata gemeten gelijk in 200
## proeven, alleen de AABB verschilt in de laatste bit, en die telt niet: extra_cull_margin), met minder aanroepen.
## Punten, tijden, de lijn en de kleuren staan in Packed-arrays (de kleuren als dezelfde doubles als de JSON), en de
## breedte- en kleurcurve worden in de lus uitgerekend met dezelfde sommen: elk beeld bit voor bit dezelfde mesh [M].
## TrailRenderer [B]: elk punt leeft m_Time s; nieuw punt na m_MinVertexDistance; breedte = widthMultiplier ×
## widthCurve(0 = kop, 1 = staart), kleur = colorGradient langs het lint. Trails-module [A]: één lint dat de
## uitstoter volgt, breedte = startSize × widthOverTrail, leven = lifetime × (deeltjesleven 1), kleur =
## startkleur × colorOverTrail. LineRenderer [B]: vaste punten (lokaal of wereld), breedte- en kleurcurve langs de lijn.
## Vaste buffer (19-10, Switch-test 4): de mesh houdt één surface met plek voor _cap hoekpunten (groeit in machten van 2);
## elk beeld gaan de hoekpunten met mesh_surface_update_vertex_region / _attribute_region erin, in plaats van elk beeld
## clear_surfaces + add_surface_from_arrays (een nieuwe GPU-buffer per spoor per beeld: render-CPU op de Switch). De rest
## van de buffer herhaalt het laatste hoekpunt (driehoeken zonder oppervlak), dus hetzelfde beeld. De AABB van de mesh
## blijft die van de eerste upload; extra_cull_margin is al 16384 (nooit weggesneden).

enum Mode { TRAIL, LINE, RIBBON }

const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10)

var mode := Mode.TRAIL
var emitting := true
var time := 1.0
var min_dist := 0.1
var width_mult := 1.0
var width := PackedFloat32Array()
var colors: Array = []
var color_mult := Color(1, 1, 1, 1)
var vertex_srgb := true
var positions: Array = []
var world_space := false
var loop := false
var _pp := PackedVector3Array()     # punten van het spoor (wereldpositie) ...
var _pt := PackedFloat64Array()     # ... en hun tijd (clock)
var _cf := PackedFloat64Array()     # colors als r, g, b, a per sleutel (dezelfde doubles)
var tex_mode := 0            # LineTextureMode: 0 Stretch, 1 Tile (u = afstand × textureScale.x), 2/3 per segment
var tex_scale := Vector2.ONE
var clock := 0.0
var spacing_t := INF
var last_t := -INF
var mi: MeshInstance3D
var am: ArrayMesh
var _verts := PackedVector3Array()
var _arr: Array = []
var _cap := 0                       # hoekpunten in de vaste buffer (0 = nog geen surface)
var _ab := PackedByteArray()        # kleur (RGBA8) + UV per hoekpunt, zoals de attribuut-buffer van de mesh
var _zeros := PackedByteArray()
var _prev_used := 0                 # hoekpunten die het vorige beeld in de buffer zette
var _fallback := false
var debug_ref := false              # test: ook de kleuren en UV als arrays (zoals add_surface_from_arrays ze kreeg)
var dbg_cols := PackedColorArray()
var dbg_uvs := PackedVector2Array()
var _shown := false                 # mi zichtbaar (er staat een lint in de buffer)
var op_alpha := 1.0                 # Particle Opacity: alfa x dit (UnityFxInstance.apply_opacity)
var op_hidden := false              # Particle Opacity 0: dit spoor staat uit


func _init() -> void:
	am = ArrayMesh.new()
	_arr.resize(Mesh.ARRAY_MAX)
	mi = MeshInstance3D.new()
	mi.mesh = am
	mi.top_level = true
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 16384.0
	mi.visible = false
	add_child(mi)


func setup_trail(p: Dictionary, mat: Material) -> void:
	mode = Mode.TRAIL
	time = maxf(float(p.get("time", 1.0)), 0.001)
	min_dist = float(p.get("min_vertex_distance", 0.1))
	width_mult = float(p.get("width_multiplier", 1.0))
	width = PackedFloat32Array(p.get("width", [1.0]))
	colors = p.get("color", [[1, 1, 1, 1]])
	_cf = _pack_colors(colors)
	vertex_srgb = bool(p.get("color_space", true))
	emitting = bool(p.get("emitting", true))
	tex_mode = int(p.get("texture_mode", 0))
	var ts: Array = p.get("texture_scale", [1, 1])
	tex_scale = Vector2(ts[0], ts[1])
	mi.material_override = mat


## Trails-module in Ribbon-modus (renderer None) [A]: één lint door de deeltjes van het systeem. Benaderd als lint
## dat de uitstoter volgt: een punt per deeltje (afstand 1/rateOverDistance, of 1/rateOverTime s), dat zijn eigen
## leven heeft: breedte = startSize × sizeOverLifetime(leeftijd), kleur = startColor × colorOverLifetime(leeftijd).
func setup_ribbon(d: Dictionary) -> void:
	mode = Mode.RIBBON
	var ps: Dictionary = d["ps"]
	time = maxf(UnityFx._max(ps.get("lifetime", 1.0)), 0.001)
	var em: Dictionary = ps.get("emission", {})
	var rd := UnityFx._mean(em.get("rate_distance", 0.0))
	var rt := UnityFx._mean(em.get("rate", 0.0)) * float(ps.get("sim_speed", 1.0))
	min_dist = 1.0 / rd if rd > 0.0 else INF
	spacing_t = 1.0 / rt if rt > 0.0 else INF
	width_mult = UnityFx._mean(ps.get("size", 1.0))
	var w: Variant = d["params"].get("width", 1.0)
	width_mult *= UnityFx._max(w) if not (w is Dictionary) else float(w["k"][0])
	var sol: Variant = ps.get("size_over_lifetime", 1.0)
	width = PackedFloat32Array(sol["k"]) if sol is Dictionary and sol.has("k") else PackedFloat32Array([1.0])
	var col: Dictionary = ps.get("color_over_lifetime", {"c": [1, 1, 1, 1]})
	colors = col["g"] if col.has("g") else [col.get("c", [1, 1, 1, 1])]
	_cf = _pack_colors(colors)
	var sc: Dictionary = ps.get("color", {})
	if sc.has("c"):
		var c: Array = sc["c"]
		color_mult = Color(c[0], c[1], c[2], c[3])
	mi.material_override = d["material"]


func setup_line(p: Dictionary, mat: Material) -> void:
	mode = Mode.LINE
	width_mult = float(p.get("width_multiplier", 1.0))
	width = PackedFloat32Array(p.get("width", [1.0]))
	colors = p.get("color", [[1, 1, 1, 1]])
	_cf = _pack_colors(colors)
	positions = p.get("positions", [])
	world_space = bool(p.get("world", false))
	loop = bool(p.get("loop", false))
	vertex_srgb = bool(p.get("color_space", true))
	tex_mode = int(p.get("texture_mode", 0))
	var ts: Array = p.get("texture_scale", [1, 1])
	tex_scale = Vector2(ts[0], ts[1])
	mi.material_override = mat


## LineRenderer.SetPositions [B]: punten in wereldruimte (useWorldSpace) of lokaal.
func set_points(points: PackedVector3Array) -> void:
	positions = []
	for v in points:
		positions.append([v.x, v.y, v.z])


static func _pack_colors(cols: Array) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for c in cols:
		out.append(float(c[0]))
		out.append(float(c[1]))
		out.append(float(c[2]))
		out.append(float(c[3]))
	return out


func reset() -> void:
	_pp.clear()
	_pt.clear()
	clock = 0.0
	last_t = -INF
	emitting = true
	_hide_mesh()


## Punten ouder dan time weg (de oudste vooraan), zoals pop_front.
func _expire() -> void:
	var drop := 0
	while drop < _pt.size() and clock - _pt[drop] > time:
		drop += 1
	if drop > 0:
		_pp = _pp.slice(drop)
		_pt = _pt.slice(drop)


func _sample_w(u: float) -> float:
	if width.is_empty():
		return width_mult
	var x := clampf(u, 0.0, 1.0) * float(width.size() - 1)
	var i := int(x)
	var j := mini(i + 1, width.size() - 1)
	return lerpf(width[i], width[j], x - i) * width_mult


func _sample_c(u: float) -> Color:
	if colors.is_empty():
		return color_mult
	var x := clampf(u, 0.0, 1.0) * float(colors.size() - 1)
	var i := int(x)
	var j := mini(i + 1, colors.size() - 1)
	var a: Array = colors[i]
	var b: Array = colors[j]
	var f := x - i
	return Color(lerpf(a[0], b[0], f), lerpf(a[1], b[1], f), lerpf(a[2], b[2], f), lerpf(a[3], b[3], f)) * color_mult


func _process(dt: float) -> void:
	if not is_visible_in_tree():
		return
	if PERF_LOG.sys_on:                      # [perf sys] meetpunt (24-10): sporen per beeld
		var pk := PERF_LOG.sys_in(PERF_LOG.S_TRAIL)
		_step_trail(dt)
		PERF_LOG.sys_out(pk)
	else:
		_step_trail(dt)


func _step_trail(dt: float) -> void:
	clock += dt
	var cam := get_viewport().get_camera_3d() if get_viewport() else null
	if cam == null:
		return
	var cpos := cam.global_position
	var line := PackedVector3Array()
	var ages := PackedFloat64Array()
	if mode == Mode.RIBBON:
		var here2 := global_position
		if emitting and (_pp.is_empty() or _pp[_pp.size() - 1].distance_to(here2) >= min_dist or clock - last_t >= spacing_t):
			_pp.append(here2)
			_pt.append(clock)
			last_t = clock
		_expire()
		line = _pp
		ages.resize(_pt.size())
		for k2 in _pt.size():
			ages[k2] = (clock - _pt[k2]) / time
	elif mode == Mode.LINE:
		for p in positions:
			var v := Vector3(p[0], p[1], p[2])
			line.append(v if world_space else global_transform * v)
		if loop and not line.is_empty():
			line.append(line[0])
	else:
		var here := global_position
		if emitting and (_pp.is_empty() or _pp[_pp.size() - 1].distance_to(here) >= min_dist):
			_pp.append(here)
			_pt.append(clock)
		_expire()
		line = _pp.duplicate()
		if emitting and not line.is_empty():
			line.append(here)
	if line.size() < 2:
		_hide_mesh()
		return
	var n := line.size()
	var nv := 2 * n
	_verts.resize(nv + 1)
	_ab.resize((nv + 1) * 12)
	var dist := 0.0
	var nw := width.size()
	var nc := _cf.size() / 4
	for i in n:
		# u: 0 = kop (nieuwste punt), 1 = staart
		var u := 1.0 - float(i) / float(n - 1) if mode == Mode.TRAIL else float(i) / float(n - 1)
		if mode == Mode.RIBBON:
			u = ages[i]
		var p: Vector3 = line[i]
		if i > 0:
			dist += p.distance_to(line[i - 1])
		var tu := u
		if tex_mode == 1:
			tu = dist * tex_scale.x
		elif tex_mode >= 2:
			tu = float(i) * tex_scale.x
		var tang: Vector3 = (line[mini(i + 1, n - 1)] - line[maxi(i - 1, 0)])
		var side := tang.cross(cpos - p)
		if side.length_squared() < 1e-10:
			side = Vector3.UP
		# breedte en kleur als _sample_w / _sample_c, hier in de lus (zelfde sommen)
		var wv := width_mult
		if nw > 0:
			var xw := clampf(u, 0.0, 1.0) * float(nw - 1)
			var iw := int(xw)
			wv = lerpf(width[iw], width[mini(iw + 1, nw - 1)], xw - iw) * width_mult
		side = side.normalized() * wv * 0.5
		var c := color_mult
		if nc > 0:
			var xc := clampf(u, 0.0, 1.0) * float(nc - 1)
			var ic := int(xc)
			var a4 := 4 * ic
			var b4 := 4 * mini(ic + 1, nc - 1)
			var fc := xc - ic
			c = Color(lerpf(_cf[a4], _cf[b4], fc), lerpf(_cf[a4 + 1], _cf[b4 + 1], fc), lerpf(_cf[a4 + 2], _cf[b4 + 2], fc),
				lerpf(_cf[a4 + 3], _cf[b4 + 3], fc)) * color_mult
		if op_alpha != 1.0:
			c.a *= op_alpha
		var k := 2 * i
		_verts[k] = p - side
		_verts[k + 1] = p + side
		# kleur als RGBA8 en UV als twee floats, per hoekpunt 12 bytes: dezelfde bytes als add_surface_from_arrays
		# (de kleur wordt daar afgekapt: uint8(clamp(x * 255, 0, 255))) [M] test_particle_opacity.gd
		var c32 := int(clampf(c.r * 255.0, 0.0, 255.0)) | (int(clampf(c.g * 255.0, 0.0, 255.0)) << 8) 			| (int(clampf(c.b * 255.0, 0.0, 255.0)) << 16) | (int(clampf(c.a * 255.0, 0.0, 255.0)) << 24)
		var o := 12 * k
		_ab.encode_u32(o, c32)
		_ab.encode_float(o + 4, tu)
		_ab.encode_float(o + 8, 0.0)
		_ab.encode_u32(o + 12, c32)
		_ab.encode_float(o + 16, tu)
		_ab.encode_float(o + 20, 1.0)
		if debug_ref:
			dbg_cols.resize(nv + 1)
			dbg_uvs.resize(nv + 1)
			dbg_cols[k] = c
			dbg_cols[k + 1] = c
			dbg_uvs[k] = Vector2(tu, 0.0)
			dbg_uvs[k + 1] = Vector2(tu, 1.0)
	# hoekpunt nv = het laatste (de eerste driehoek erna heeft geen oppervlak); daarna staat de buffer op (0, 0, 0)
	_verts[nv] = _verts[nv - 1]
	var ol := 12 * nv
	_ab.encode_u32(ol, _ab.decode_u32(ol - 12))
	_ab.encode_float(ol + 4, _ab.decode_float(ol - 8))
	_ab.encode_float(ol + 8, 1.0)
	if debug_ref:
		dbg_cols[nv] = dbg_cols[nv - 1]
		dbg_uvs[nv] = dbg_uvs[nv - 1]
	_upload(nv + 1)


## Hoekpunten 0 .. used-1 naar de vaste buffer (zie de kop). Groeit de buffer, dan één keer een nieuwe surface (de rest
## op (0, 0, 0)); anders alleen de gebruikte bytes, plus (0, 0, 0) over wat het vorige beeld meer gebruikte.
func _upload(used: int) -> void:
	if used > _cap or am.get_surface_count() == 0:
		var cap := 32
		while cap < used:
			cap *= 2
		_cap = cap
		var vb := _verts.duplicate()
		vb.resize(cap)
		var cb := PackedColorArray()
		cb.resize(cap)
		var ub := PackedVector2Array()
		ub.resize(cap)
		_arr[Mesh.ARRAY_VERTEX] = vb
		_arr[Mesh.ARRAY_COLOR] = cb
		_arr[Mesh.ARRAY_TEX_UV] = ub
		am.clear_surfaces()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLE_STRIP, _arr)
		_arr[Mesh.ARRAY_VERTEX] = null
		_arr[Mesh.ARRAY_COLOR] = null
		_arr[Mesh.ARRAY_TEX_UV] = null
		var fmt := am.surface_get_format(0)
		# de opbouw moet 12 + 12 bytes per hoekpunt zijn (positie; kleur RGBA8 + UV), anders de oude weg (_fallback)
		_fallback = RenderingServer.mesh_surface_get_format_vertex_stride(fmt, cap) != 12 			or RenderingServer.mesh_surface_get_format_attribute_stride(fmt, cap) != 12 			or RenderingServer.mesh_surface_get_format_offset(fmt, cap, Mesh.ARRAY_TEX_UV) != 4
		_prev_used = used
	if _fallback:
		_upload_arrays(used)
	else:
		var rid := am.get_rid()
		RenderingServer.mesh_surface_update_vertex_region(rid, 0, 0, _verts.to_byte_array())
		if _prev_used > used:
			if _zeros.size() < (_prev_used - used) * 12:
				_zeros.resize(_cap * 12)
			RenderingServer.mesh_surface_update_vertex_region(rid, 0, used * 12, _zeros.slice(0, (_prev_used - used) * 12))
		RenderingServer.mesh_surface_update_attribute_region(rid, 0, 0, _ab)
	_prev_used = used
	if not _shown:
		_shown = true
		mi.visible = true


## Vangnet als de opbouw van de buffer anders is dan verwacht: elk beeld een nieuwe surface (zoals voor 19-10).
func _upload_arrays(used: int) -> void:
	var cb := PackedColorArray()
	var ub := PackedVector2Array()
	cb.resize(used)
	ub.resize(used)
	for k in used:
		var c32 := _ab.decode_u32(12 * k)
		cb[k] = Color8(c32 & 255, (c32 >> 8) & 255, (c32 >> 16) & 255, (c32 >> 24) & 255)
		ub[k] = Vector2(_ab.decode_float(12 * k + 4), _ab.decode_float(12 * k + 8))
	_arr[Mesh.ARRAY_VERTEX] = _verts
	_arr[Mesh.ARRAY_COLOR] = cb
	_arr[Mesh.ARRAY_TEX_UV] = ub
	am.clear_surfaces()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLE_STRIP, _arr)
	_arr[Mesh.ARRAY_VERTEX] = null
	_arr[Mesh.ARRAY_COLOR] = null
	_arr[Mesh.ARRAY_TEX_UV] = null


func _hide_mesh() -> void:
	if _shown:
		_shown = false
		mi.visible = false
