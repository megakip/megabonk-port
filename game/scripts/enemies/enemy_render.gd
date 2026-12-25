extends Node3D
## Tekent alle vijanden met MultiMeshes: één per (soort, animatieframe) (doc 2 §6: geen skelet, elk frame een
## losse mesh; AnimatedMesh wisselt de mesh na 1/FPS). Elk beeld: tellen per bak, dan alle exemplaren in één
## buffer schrijven en per bak één RenderingServer.multimesh_set_buffer.
## Per exemplaar: transform (12), kleur (4: debuff-tint) en custom (4: flits, oplossen, debuff-index).
## Bovendien een pictogram boven elites, bazen en Challenge-vijanden (EnemyStatusSymbols: isElite / isBoss /
## isChallenge, grootte 0,75, op meshHeight + 0,5 boven de onderkant). Staan er twee boven één vijand (Challenge +
## Elite), dan staan ze naast elkaar, (index - (n - 1) / 2) × (size + padding), midden boven het hoofd.

const QUALITY := preload("res://scripts/core/quality.gd")      # anim_phase_groups (LOW_END, plan30 D1/T3)

const STRIDE := 20
const MAX_FRAMES := 32
# Eén grote doos voor alle vijand-MultiMeshes, op het knooppunt (cullen) én op de MultiMesh zelf (plan30 D1/P3b): met een eigen
# custom_aabb rekent Godot na multimesh_set_buffer de AABB niet opnieuw uit (een lus over alle exemplaren van de capaciteit).
# Het beeld blijft gelijk: het knooppunt had deze doos al.
const BIG_AABB := AABB(Vector3(-4000, -4000, -4000), Vector3(8000, 8000, 8000))
const ICON_ELITE_TEX := "res://assets/mb/textures/Elite @123.png"
const ICON_BOSS_TEX := "res://assets/mb/textures/skull @150.png"
const ICON_SIZE := 0.75            # EnemyStatusSymbols.size [B]
const ICON_PADDING := 0.1          # EnemyStatusSymbols.padding [B]
const ICON_CHALLENGE_TEX := "res://assets/mb/textures/ChallengeIcon @153.png"   # m_challenge (gekruiste zwaarden)

var m: Node = null
var _mm: Array = []                # bak → MultiMesh
var _mmi: Array = []               # bak → MultiMeshInstance3D
var _cap := PackedInt32Array()     # bak → instance_count
var _last_count := PackedInt32Array()
var _count := PackedInt32Array()
var _offset := PackedInt32Array()
var _fill := PackedInt32Array()
var _used := PackedInt32Array()
var _ebucket := PackedInt32Array()
var _eslot := PackedInt32Array()
var _scratch := PackedFloat32Array()
var _touched := PackedInt32Array()
var _icon_mm: Array = []           # [elite, boss, challenge]
var _icon_e := PackedFloat32Array()
var _icon_b := PackedFloat32Array()
var _icon_c := PackedFloat32Array()
var _icon_vis := PackedInt32Array([-2, -2, -2])   # visible_instance_count van de pictogrammen (-2 = nog niet gezet)
# Challenge-vijanden (vlag 8; EnemyManager.spawn_slot meldt ze): hun pictogram(men) tekent _challenge_icons, buiten de kern.
var _ch := PackedInt32Array()      # slots met vlag Challenge
var _rflags := PackedInt32Array()  # de vlaggen voor stap 1-3 (_render_flags)
var shadows := true
var interpolate := true
# Per slot vast bij de spawn (soort en schaal): het aantal frames, de fps, de basis × schaal en de verschuiving van de
# renderer. Eerder elk beeld per vijand opgezocht in de soort (5 eigenschappen van een ander object, traag in GDScript);
# nu alleen opnieuw als de soort of de schaal van het slot verandert (spawn, opzwellende BoomerSpider). Zelfde getallen.
var _c_ti := PackedInt32Array()
var _c_scl := PackedFloat32Array()
var _c_nf := PackedInt32Array()
var _c_fps := PackedFloat64Array()
var _c_bx := PackedVector3Array()
var _c_by := PackedVector3Array()
var _c_bz := PackedVector3Array()
var _c_lx := PackedFloat64Array()
var _c_lz := PackedFloat64Array()
var _c_ly := PackedFloat64Array()
# Rust-kern (native/mb_core, MbEnemyRender): stap 1-3 hieronder in gecompileerde code, bit voor bit gelijk [M]
# (`-- --rust-check` vergelijkt elk beeld). Verander je stap 1-3, doe dat dan ook in native/mb_core/src/render.rs.
var _rs = null
var _rs_check := false
var _rs_cmp := {}
var _rs_frames := 0
var _rs_bad := 0


func setup(p_m: Node, ntypes: int) -> void:
	m = p_m
	var args := OS.get_cmdline_user_args()
	if not args.has("--no-rust") and ClassDB.class_exists("MbEnemyRender"):
		_rs = ClassDB.instantiate("MbEnemyRender")
		_rs_check = args.has("--rust-check")
	var nb := ntypes * MAX_FRAMES
	_mm.resize(nb)
	_mmi.resize(nb)
	_cap.resize(nb)
	_last_count.resize(nb)
	_count.resize(nb)
	_offset.resize(nb)
	_fill.resize(nb)
	_scratch.resize(m.MAX_POOLED * STRIDE)
	_ebucket.resize(m.MAX_POOLED)
	_eslot.resize(m.MAX_POOLED)
	var np: int = m.MAX_POOLED
	_c_ti.resize(np); _c_scl.resize(np); _c_nf.resize(np); _c_fps.resize(np); _c_bx.resize(np); _c_by.resize(np)
	_c_bz.resize(np); _c_lx.resize(np); _c_lz.resize(np); _c_ly.resize(np)
	_c_ti.fill(-1)
	for k in 3:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = false
		mm.use_custom_data = false
		var q := QuadMesh.new()
		q.size = Vector2(ICON_SIZE, ICON_SIZE)
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		mat.billboard_keep_scale = true
		var tp := ICON_ELITE_TEX if k == 0 else (ICON_BOSS_TEX if k == 1 else ICON_CHALLENGE_TEX)
		if ResourceLoader.exists(tp):
			mat.albedo_texture = load(tp)
		# m_elite: (1; 0,889; 0,090), m_boss: (1; 0,146; 0,146), m_challenge: wit [B] materialen
		mat.albedo_color = Color(1, 0.888674, 0.089623) if k == 0 				else (Color(1, 0.146226, 0.146226) if k == 1 else Color.WHITE)
		q.material = mat
		mm.mesh = q
		mm.custom_aabb = BIG_AABB
		mm.instance_count = 0
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.custom_aabb = BIG_AABB
		add_child(mi)
		_icon_mm.append(mm)


func _bucket(b: int, t) -> MultiMesh:
	var mm: MultiMesh = _mm[b]
	if mm != null:
		return mm
	mm = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	var fr := b % MAX_FRAMES
	mm.mesh = t.meshes[mini(fr, t.meshes.size() - 1)]
	mm.custom_aabb = BIG_AABB
	mm.instance_count = 0
	var mi := MultiMeshInstance3D.new()
	mi.name = "%s_%d" % [t.name, fr]
	mi.multimesh = mm
	mi.material_override = t.material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = BIG_AABB
	add_child(mi)
	_mm[b] = mm
	_mmi[b] = mi
	return mm


## Bouwt alle buffers opnieuw (elk beeld). Stap 1-3 in de Rust-kern als die er is (_rs_update, zelfde uitkomst).
func update_render() -> void:
	_rflags = _render_flags()
	if _rs != null:
		if _rs_check:
			_rs_check_run()
		elif _rs_update():
			return
	var alive: PackedInt32Array = m.alive
	var n := alive.size()
	var life: PackedByteArray = m.life
	var tidx: PackedInt32Array = m.tidx
	var pos: PackedVector3Array = m.pos
	var ppos: PackedVector3Array = m.prev_pos
	var yaw: PackedFloat32Array = m.yaw
	var scl: PackedFloat32Array = m.scl
	var sink: PackedFloat32Array = m.sink
	var anim0: PackedFloat64Array = m.anim_t0
	var flash: PackedFloat64Array = m.flash_until
	var dissolve: PackedFloat32Array = m.dissolve
	var dmask: PackedInt32Array = m.debuff_mask
	var flags: PackedInt32Array = _rflags
	var height: PackedFloat32Array = m.height
	var types: Array = m.types.types
	var now: float = MyTime.time
	var aclock: float = m.anim_clock
	var frac := Engine.get_physics_interpolation_fraction() if interpolate else 1.0
	# 1. tellen per bak
	_count.fill(0)
	_used.resize(0)
	var nvis := 0
	var n_elite := 0
	var n_boss := 0
	for k in n:
		var i := alive[k]
		if life[i] == 0:
			continue
		var ti := tidx[i]
		if _c_ti[i] != ti or _c_scl[i] != scl[i]:
			_cache_slot(i, ti, types[ti], scl[i])
		var nf := _c_nf[i]
		var fps := _c_fps[i]
		var fr := 0
		if nf > 1 and fps > 0.0:
			var kk: int = int(floorf((aclock - anim0[i]) * fps))
			if kk > 0:
				fr = (kk - 1) % nf        # mesh 0 staat de eerste keer twee keer achter elkaar (doc 2 §6)
		var b := ti * MAX_FRAMES + mini(fr, MAX_FRAMES - 1)
		if _count[b] == 0:
			_used.append(b)
		_count[b] += 1
		_ebucket[nvis] = b
		_eslot[nvis] = i
		nvis += 1
		var f := flags[i]
		if life[i] == 1:
			if f & 0x36:
				n_boss += 1
			elif f & 1:
				n_elite += 1
	# 2. beginposities
	var off := 0
	for b in _used:
		_offset[b] = off
		_fill[b] = 0
		off += _count[b]
	# 3. schrijven
	_icon_e.resize(maxi(n_elite, 1) * 12)
	_icon_b.resize(maxi(n_boss, 1) * 12)
	var ie := 0
	var ib := 0
	for v in nvis:
		var i := _eslot[v]
		var b := _ebucket[v]
		var w := (_offset[b] + _fill[b]) * STRIDE
		_fill[b] += 1
		var p: Vector3 = ppos[i].lerp(pos[i], frac)
		var c := cos(yaw[i])
		var sn := sin(yaw[i])
		# basis = Ry(yaw) · (rendererRotationOffset · s); Ry·v = (c v.x + s v.z, v.y, −s v.x + c v.z) (_cache_slot)
		var bx: Vector3 = _c_bx[i]
		var by: Vector3 = _c_by[i]
		var bz: Vector3 = _c_bz[i]
		var lx := _c_lx[i]
		var ly: float = _c_ly[i] + sink[i]
		var lz := _c_lz[i]
		_scratch[w] = c * bx.x + sn * bx.z
		_scratch[w + 1] = c * by.x + sn * by.z
		_scratch[w + 2] = c * bz.x + sn * bz.z
		_scratch[w + 3] = p.x + c * lx + sn * lz
		_scratch[w + 4] = bx.y
		_scratch[w + 5] = by.y
		_scratch[w + 6] = bz.y
		_scratch[w + 7] = p.y + ly
		_scratch[w + 8] = -sn * bx.x + c * bx.z
		_scratch[w + 9] = -sn * by.x + c * by.z
		_scratch[w + 10] = -sn * bz.x + c * bz.z
		_scratch[w + 11] = p.z - sn * lx + c * lz
		# kleur: debuff-albedo (EnemyRenderer: Stun #FFFF88, Freeze #A8FEFF, Echo #94FFCD) [O] keuze voorrang Stun > Freeze > Echo
		var dm := dmask[i]
		var cr := 1.0
		var cg := 1.0
		var cb := 1.0
		var spec := 0.0
		if dm & 8:
			cb = 0.533
			spec = 2.0
		elif dm & 2:
			cr = 0.659
			spec = 1.0
		elif dm & 16:
			cr = 0.58
			cb = 0.804
			spec = 3.0
		_scratch[w + 12] = cr
		_scratch[w + 13] = cg
		_scratch[w + 14] = cb
		_scratch[w + 15] = 1.0
		_scratch[w + 16] = 1.0 if flash[i] > now else 0.0
		_scratch[w + 17] = dissolve[i]
		_scratch[w + 18] = spec
		_scratch[w + 19] = 0.0
		if life[i] == 1:
			var f := flags[i]
			if f & 0x37:
				var hy := p.y + height[i] * 0.5 + 0.5 + sink[i]
				if f & 0x36:
					_write_icon(1, ib, p.x, hy, p.z)
					ib += 1
				else:
					_write_icon(0, ie, p.x, hy, p.z)
					ie += 1
	_flush(types, ie, ib)
	if _rs_check:
		_rs_check_compare(ie, ib)


## 4. per bak de buffer zetten (ook na de Rust-kern, _rs_update).
func _flush(types: Array, ie: int, ib: int) -> void:
	for b in _used:
		var cnt := _count[b]
		var mm: MultiMesh = _bucket(b, types[b / MAX_FRAMES])
		var grew := false
		if _cap[b] < cnt:
			var nc := maxi(16, _cap[b])
			while nc < cnt:
				nc *= 2
			_cap[b] = nc
			mm.instance_count = nc
			grew = true
		var start := _offset[b] * STRIDE
		var part := _scratch.slice(start, start + cnt * STRIDE)
		part.resize(_cap[b] * STRIDE)
		RenderingServer.multimesh_set_buffer(mm.get_rid(), part)
		if grew or _last_count[b] != cnt:        # P3b: alleen zetten als het verandert (de eindstand is gelijk)
			mm.visible_instance_count = cnt
		_last_count[b] = cnt
	# bakken die nu leeg zijn
	for b in _touched:
		if _count[b] == 0 and _last_count[b] > 0:
			(_mm[b] as MultiMesh).visible_instance_count = 0
			_last_count[b] = 0
	_touched = _used.duplicate()
	var ce := _challenge_icons(ie)        # Challenge-vijanden: x = Elite-pictogrammen erbij (achter ie), y = Challenge
	_set_icons(0, _icon_e, ie + ce.x)
	_set_icons(1, _icon_b, ib)
	_set_icons(2, _icon_c, ce.y)


## Begintijd van de animatie (anim_t0) voor een nieuwe vijand van soort t op animatieklok clock (EnemyManager._init_enemy).
## Pc en het origineel: clock zelf (elke vijand zijn eigen fase). LOW_END (Quality "anim_phase_groups" G, plan30 D1/T3; EIGEN
## KEUZE [A]): naar beneden afgerond op een raster van (frames / G) / fps s. Dan liggen de fasen van een soort (in frames,
## modulo de lus van `frames` beelden) op hoogstens G plekken, dus hoogstens G bakken (MultiMeshes, elk 2 tekenopdrachten)
## per soort tegelijk. Elke vijand speelt nog elk frame op de echte fps; een nieuwe begint tot frames / G beelden verder in zijn
## lus. Soorten met hoogstens G frames: ongewijzigd. Raakt alleen het beeld (anim_t0 leest alleen stap 1 hier en render.rs).
static func phase_t0(t, clock: float) -> float:
	var g := int(QUALITY.value("anim_phase_groups", 0))
	if g <= 0:
		return clock
	var nf: int = t.meshes.size()
	var fps: float = t.fps
	if nf <= g or fps <= 0.0:
		return clock
	var grid := float(nf) / (float(g) * fps)
	return floorf(clock / grid) * grid


## De vaste delen van soort t bij schaal s voor slot i (zelfde berekening als eerst elk beeld).
func _cache_slot(i: int, ti: int, t, s: float) -> void:
	_c_ti[i] = ti
	_c_scl[i] = s
	_c_nf[i] = t.meshes.size()
	_c_fps[i] = t.fps
	var rb: Basis = t.rot_basis
	_c_bx[i] = rb.x * s
	_c_by[i] = rb.y * s
	_c_bz[i] = rb.z * s
	# renderer.localPosition = omlaag × (offset.y + ext.y) × s + s × (offset.x, 0, offset.z) (Enemy.InitEnemy)
	var ro: Vector3 = t.renderer_offset
	_c_lx[i] = -ro.x * s
	_c_ly[i] = -(ro.y + t.ext.y) * s
	_c_lz[i] = ro.z * s


func _write_icon(k: int, idx: int, x: float, y: float, z: float) -> void:
	var w := idx * 12
	if k == 0:
		_icon_e[w] = 1.0; _icon_e[w + 1] = 0.0; _icon_e[w + 2] = 0.0; _icon_e[w + 3] = x
		_icon_e[w + 4] = 0.0; _icon_e[w + 5] = 1.0; _icon_e[w + 6] = 0.0; _icon_e[w + 7] = y
		_icon_e[w + 8] = 0.0; _icon_e[w + 9] = 0.0; _icon_e[w + 10] = 1.0; _icon_e[w + 11] = z
	elif k == 1:
		_icon_b[w] = 1.0; _icon_b[w + 1] = 0.0; _icon_b[w + 2] = 0.0; _icon_b[w + 3] = x
		_icon_b[w + 4] = 0.0; _icon_b[w + 5] = 1.0; _icon_b[w + 6] = 0.0; _icon_b[w + 7] = y
		_icon_b[w + 8] = 0.0; _icon_b[w + 9] = 0.0; _icon_b[w + 10] = 1.0; _icon_b[w + 11] = z
	else:
		_icon_c[w] = 1.0; _icon_c[w + 1] = 0.0; _icon_c[w + 2] = 0.0; _icon_c[w + 3] = x
		_icon_c[w + 4] = 0.0; _icon_c[w + 5] = 1.0; _icon_c[w + 6] = 0.0; _icon_c[w + 7] = y
		_icon_c[w + 8] = 0.0; _icon_c[w + 9] = 0.0; _icon_c[w + 10] = 1.0; _icon_c[w + 11] = z


func _set_icons(k: int, buf: PackedFloat32Array, cnt: int) -> void:
	var mm: MultiMesh = _icon_mm[k]
	if mm.instance_count < cnt:
		mm.instance_count = maxi(cnt, mm.instance_count * 2 + 8)
		_icon_vis[k] = -2
	if mm.instance_count == 0:
		return
	var part := buf.slice(0, cnt * 12)
	part.resize(mm.instance_count * 12)
	RenderingServer.multimesh_set_buffer(mm.get_rid(), part)
	if _icon_vis[k] != cnt:                  # P3b: alleen zetten als het verandert
		_icon_vis[k] = cnt
		mm.visible_instance_count = cnt


## EnemyManager.spawn_slot meldt elke vijand met vlag Challenge (het Challenge-altaar): zijn pictogram tekent
## _challenge_icons (Enemy.InitEnemy → CheckStatusSymbols → EnemyStatusSymbols.Set(isElite, isBoss, isChallenge)).
func track_challenge(s: int) -> void:
	if not _ch.has(s):
		_ch.append(s)


## De vlaggen voor stap 1-3 en de Rust-kern: m.flags zelf, behalve bij een Challenge-vijand die ook Elite is: daar
## staat de Elite-bit uit, want zijn twee pictogrammen tekent _challenge_icons naast elkaar (de kern zet een Elite-
## pictogram altijd midden boven het hoofd). Ruimt ook _ch op (vijand terug in de pool). Zonder zo'n vijand is het
## m.flags zelf, zonder kopie.
func _render_flags() -> PackedInt32Array:
	var flags: PackedInt32Array = m.flags
	if _ch.is_empty():
		return flags
	var life: PackedByteArray = m.life
	var out := flags
	var copied := false
	var k := 0
	while k < _ch.size():
		var i := _ch[k]
		var f := flags[i]
		if life[i] == 0 or not (f & 8):
			_ch.remove_at(k)
			continue
		k += 1
		if (f & 1) and not (f & 0x36):
			if not copied:
				out = flags.duplicate()
				copied = true
			out[i] = f & ~1
	return out


## Het pictogram van elke levende Challenge-vijand (_icon_c) en, bij Challenge + Elite, ook zijn Elite-pictogram (achter de
## ie van de kern in _icon_e). Twee pictogrammen staan (size + padding) uit elkaar, midden boven het hoofd; EnemyStatusSymbols.Set
## zet index 0 (Elite) op x = -0,425 en index 1 (Challenge) op +0,425 in de ruimte van LookAtCamera, waar +x naar links
## op het scherm wijst: Elite rechts, Challenge links. Geeft (aantal Elite erbij, aantal Challenge).
func _challenge_icons(ie: int) -> Vector2i:
	if _ch.is_empty():
		return Vector2i.ZERO
	var life: PackedByteArray = m.life
	var flags: PackedInt32Array = m.flags
	var pos: PackedVector3Array = m.pos
	var ppos: PackedVector3Array = m.prev_pos
	var sink: PackedFloat32Array = m.sink
	var height: PackedFloat32Array = m.height
	var frac := Engine.get_physics_interpolation_fraction() if interpolate else 1.0
	var cam := get_viewport().get_camera_3d()
	var right: Vector3 = cam.global_transform.basis.x if cam != null else Vector3.RIGHT
	var half := (ICON_SIZE + ICON_PADDING) * 0.5
	_icon_c.resize(maxi(_ch.size(), 1) * 12)
	if _icon_e.size() < (ie + _ch.size()) * 12:
		_icon_e.resize((ie + _ch.size()) * 12)
	var ne := 0
	var nc := 0
	for i in _ch:
		if life[i] != 1:
			continue
		var f := flags[i]
		var p: Vector3 = ppos[i].lerp(pos[i], frac)
		var hy := p.y + height[i] * 0.5 + 0.5 + sink[i]
		if (f & 1) and not (f & 0x36):
			var pe := p + right * half
			_write_icon(0, ie + ne, pe.x, hy, pe.z)
			ne += 1
			var pc := p - right * half
			_write_icon(2, nc, pc.x, hy, pc.z)
		else:
			_write_icon(2, nc, p.x, hy, p.z)
		nc += 1
	return Vector2i(ne, nc)


# ---------------------------------------------------------------------------------------------------------------------
# Rust-kern: stap 1-3 van update_render (MbEnemyRender); _cache_slot en stap 4 blijven hier.

## De arrays voor MbEnemyRender.bind (in deze volgorde); de laatste vier schrijft de kern.
func _rs_arrays(scr: PackedFloat32Array, cnt: PackedInt32Array, off: PackedInt32Array, fil: PackedInt32Array) -> Array:
	return [m.alive, m.life, m.tidx, m.pos, m.prev_pos, m.yaw, m.scl, m.sink, m.anim_t0, m.flash_until, m.dissolve,
		m.debuff_mask, _rflags, m.height, _c_ti, _c_scl, _c_nf, _c_fps, _c_bx, _c_by, _c_bz, _c_lx, _c_lz, _c_ly,
		cnt, off, fil, scr]


## Stap 1-3 in de kern (true), of false: dan doet update_render het zelf.
func _rs_fill(scr: PackedFloat32Array, cnt: PackedInt32Array, off: PackedInt32Array, fil: PackedInt32Array) -> bool:
	if not _rs.bind(_rs_arrays(scr, cnt, off, fil)):
		return false
	var types: Array = m.types.types
	var tidx: PackedInt32Array = m.tidx
	var scl: PackedFloat32Array = m.scl
	for i in _rs.stale():
		var ti := tidx[i]
		_cache_slot(i, ti, types[ti], scl[i])
	var frac := Engine.get_physics_interpolation_fraction() if interpolate else 1.0
	return _rs.fill(MyTime.time, m.anim_clock, frac)


func _rs_update() -> bool:
	if not _rs_fill(_scratch, _count, _offset, _fill):
		return false
	_used = _rs.used()
	_icon_e = _rs.icons(0)
	_icon_b = _rs.icons(1)
	_flush(m.types.types, _rs.icon_count(0), _rs.icon_count(1))
	return true


## --rust-check: de kern op kopieën, daarna doet update_render het zelf en vergelijkt _rs_check_compare.
func _rs_check_run() -> void:
	var scr := _scratch.duplicate()
	var cnt := _count.duplicate()
	var off := _offset.duplicate()
	var fil := _fill.duplicate()
	_rs_cmp = {}
	if _rs_fill(scr, cnt, off, fil):
		_rs_cmp = {"scratch": scr, "count": cnt, "offset": off, "fill": fil, "used": _rs.used(),
			"ie": _rs.icon_count(0), "ib": _rs.icon_count(1), "icon_e": _rs.icons(0), "icon_b": _rs.icons(1)}


func _rs_check_compare(ie: int, ib: int) -> void:
	if _rs_cmp.is_empty():
		return
	var c := _rs_cmp
	_rs_cmp = {}
	_rs_frames += 1
	var bad := PackedStringArray()
	if c.scratch.to_byte_array() != _scratch.to_byte_array():
		for q in _scratch.size():
			if var_to_bytes(c.scratch[q]) != var_to_bytes(_scratch[q]):
				bad.append("_scratch[%d] (slot-plek %d, veld %d): rust=%s gd=%s" % [q, q / STRIDE, q % STRIDE,
					var_to_str(c.scratch[q]), var_to_str(_scratch[q])])
				break
	for nm in ["count", "offset", "fill", "used"]:
		var mine: PackedInt32Array = get("_" + nm)
		if c[nm] != mine:
			bad.append("_%s verschilt" % nm)
	if c.ie != ie or c.ib != ib:
		bad.append("pictogrammen: rust=%d/%d gd=%d/%d" % [c.ie, c.ib, ie, ib])
	elif c.icon_e.slice(0, ie * 12).to_byte_array() != _icon_e.slice(0, ie * 12).to_byte_array() \
			or c.icon_b.slice(0, ib * 12).to_byte_array() != _icon_b.slice(0, ib * 12).to_byte_array():
		bad.append("pictogram-buffer verschilt")
	if not bad.is_empty():
		_rs_bad += 1
		if _rs_bad <= 10:
			print("RUSTCHECK render: verschil in beeld %d: %s" % [_rs_frames, " | ".join(bad)])
	if _rs_frames % 600 == 0:
		print("RUSTCHECK render: %d beelden, %d met verschil" % [_rs_frames, _rs_bad])


func _exit_tree() -> void:
	if _rs_check and _rs_frames > 0:
		print("RUSTCHECK render eind: %d beelden vergeleken, %d met verschil" % [_rs_frames, _rs_bad])
