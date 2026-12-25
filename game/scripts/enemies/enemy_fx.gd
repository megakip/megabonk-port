extends Node3D
## Waarschuwingen en effecten van vijandaanvallen, met pools (PoolManager: warningSpherePool, aanvallen 1024 per soort).
##  - CircleWarning (doc 7 §1.4) [B] C/_global/CircleWarning.c: timer += dt / laad (0…1); schaal van de bol
##    = 2·straal·OutQuad(timer); bij timer ≥ 1 de actie (treffer-controle) en terug naar de pool.
##  - Effecten (EnemyAttackEffectPrefab, aliveTime 1,0 s): in het origineel deeltjes; hier eenvoudige namaak met de
##    meshes RootSpike / StoneSpike en platte schijven [A]. De deeltjes zijn inmiddels wel omgezet (UnityFx kent
##    bv. MudSplash|SplashEffect), maar worden hier nog niet gebruikt.

const U := preload("res://scripts/enemies/enemy_util.gd")
const WARNING_SHADER := preload("res://scenes/enemies/warning.gdshader")
const SPHERE_MESH := "res://assets/mb/meshes/Sphere @10207.obj"     # WarningSphere-prefab (Unity-bol, straal 0,5)
const ROOT_SPIKE_MESH := "res://assets/mb/meshes/RootSpike @1527.obj"
const ROOT_SPIKE_MAT := "res://assets/mb/materials/sharedassets1.assets/m_rootSpike @416.tres"
const STONE_SPIKE_MESH := "res://assets/mb/meshes/StoneSpike @1897.obj"
const STONE_SPIKE_MAT := "res://assets/mb/materials/sharedassets1.assets/m_stoneSpike @419.tres"
const FX_ALIVE := 1.0                                                  # EnemyAttackEffectPrefab aliveTime [B]
## De platte schijven van MudSplash en GroundSlam (SphereSlam) liggen op de grond onder de aanvalsplek en staan loodrecht
## op de grondnormaal, dus ze volgen een helling (2.9) [A]. Het origineel heeft hier geen plaat maar deeltjes op de plek
## zelf (EnemyProjectileMud.Init: p = speler, grounded = false) [B]; UnityFx kent die deeltjes (MudSplash|SplashEffect).
## Eén normaal (de tegel onder het midden): bij een hellingknik binnen de straal kan de schijf nog 1-3 m afwijken [M].
## De echte deeltjes gebruiken (variant A) is een vervolg.
const ON_GROUND := ["MudSplash", "GroundSlam"]
const DISC_LIFT := 0.04                                                # m boven de grond, tegen z-fighting
const DISC_HEIGHT := 0.05                                              # hoogte van de cilinder (CylinderMesh) in _make_fx

var _sphere: Mesh = null
var _warn_mat: ShaderMaterial = null
var _warn_free: Array[MeshInstance3D] = []
var _warn_active: Array = []           # [node, t, charge, radius, cb]
var _fx_free := {}                     # soort → Array[Node3D]
var _fx_active: Array = []             # [node, t, kind, radius]
var _spike_mesh := {}
var _spike_mat := {}
var _flat_mat: StandardMaterial3D = null
var _boom_mat: StandardMaterial3D = null
var _mud_mat: StandardMaterial3D = null


func _ready() -> void:
	_sphere = load(SPHERE_MESH) if ResourceLoader.exists(SPHERE_MESH) else SphereMesh.new()
	_warn_mat = ShaderMaterial.new()
	_warn_mat.shader = WARNING_SHADER
	_spike_mesh["RootSpikes"] = load(ROOT_SPIKE_MESH) if ResourceLoader.exists(ROOT_SPIKE_MESH) else null
	_spike_mat["RootSpikes"] = load(ROOT_SPIKE_MAT) if ResourceLoader.exists(ROOT_SPIKE_MAT) else null
	_spike_mesh["StoneSpikes"] = load(STONE_SPIKE_MESH) if ResourceLoader.exists(STONE_SPIKE_MESH) else null
	_spike_mat["StoneSpikes"] = load(STONE_SPIKE_MAT) if ResourceLoader.exists(STONE_SPIKE_MAT) else null
	_flat_mat = StandardMaterial3D.new()
	_flat_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_flat_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_flat_mat.albedo_color = Color(0.85, 0.75, 0.55, 0.6)
	_flat_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mud_mat = _flat_mat.duplicate()
	_mud_mat.albedo_color = Color(0.35, 0.22, 0.1, 0.8)
	_boom_mat = _flat_mat.duplicate()
	_boom_mat.albedo_color = Color(1.0, 0.55, 0.1, 0.85)


## EffectManager.WarningSphere(pos, straal, laad, actie)
func warning_sphere(p: Vector3, r: float, charge: float, cb: Callable) -> void:
	var n: MeshInstance3D
	if _warn_free.is_empty():
		n = MeshInstance3D.new()
		n.mesh = _sphere
		n.material_override = _warn_mat
		n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(n)
	else:
		n = _warn_free.pop_back()
	n.visible = true
	n.position = p
	n.scale = Vector3.ONE * 0.001
	_warn_active.append([n, 0.0, maxf(charge, 0.0001), r, cb])


func _process(_d: float) -> void:
	if MyTime.paused:
		return
	var dt := MyTime.delta
	var i := 0
	# CircleWarning staat stil bij een tijdstop (doc 7 §1.4); alleen opvragen als er een waarschuwing loopt (U-beeld 24-10)
	var wdt := dt
	if not _warn_active.is_empty() and (get_parent() and get_parent().has_method("is_time_frozen") and get_parent().is_time_frozen()):
		wdt = 0.0
	while i < _warn_active.size():
		var w: Array = _warn_active[i]
		# float32 zoals in Unity (timer, deltaTime en warningTime zijn float): bij een vaste beeldtijd valt de klap
		# dan in hetzelfde beeld als in het origineel (MbMeter 'aanvallen', doc 11) [M]
		var t: float = minf(1.0, XpUtility.f32(XpUtility.f32(XpUtility.f32(wdt) / XpUtility.f32(w[2])) + w[1]))
		w[1] = t
		var n: MeshInstance3D = w[0]
		var s := maxf(2.0 * w[3] * U.out_quad(t), 0.001)
		n.scale = Vector3(s, s, s)
		if t >= 1.0:
			_warn_active.remove_at(i)
			n.visible = false
			_warn_free.append(n)
			var cb: Callable = w[4]
			if cb.is_valid():
				cb.call()
			continue
		i += 1
	i = 0
	while i < _fx_active.size():
		var f: Array = _fx_active[i]
		f[1] += dt
		_animate_fx(f)
		if f[1] >= FX_ALIVE:
			_fx_active.remove_at(i)
			var node: Node3D = f[0]
			node.visible = false
			if not _fx_free.has(f[2]):
				_fx_free[f[2]] = []
			_fx_free[f[2]].append(node)
			continue
		i += 1


func active_warnings() -> int:
	return _warn_active.size()


## Een aanvalseffect op p met straal r (prefab-schaal = attackRadius).
func spawn(kind: String, p: Vector3, r: float) -> void:
	var node: Node3D
	var pool: Array = _fx_free.get(kind, [])
	if not pool.is_empty():
		node = pool.pop_back()
	else:
		node = _make_fx(kind)
		add_child(node)
	node.visible = true
	node.position = p
	node.scale = Vector3.ONE * maxf(r, 0.1)
	if kind in ON_GROUND:
		_lay_on_ground(node, p, maxf(r, 0.1))
	_fx_active.append([node, 0.0, kind, r])
	_animate_fx(_fx_active[_fx_active.size() - 1])


## Zet een schijf op de grond onder p en kantel hem mee met de grondnormaal [A]. Geen grond (buiten de kaart): zoals
## eerst, rechtop op p. Alleen het beeld; de treffer-controle (CheckSphere) blijft op de oorspronkelijke plek p.
## Grondhoogte uit de kaart (map.ground_height); heeft die hem niet, dan EnemyManager.ground_at.
func _lay_on_ground(node: Node3D, p: Vector3, s: float) -> void:
	node.basis = Basis.from_scale(Vector3.ONE * s)      # eerst rechtop: een knoop uit de pool kan nog gekanteld zijn
	var map: Variant = Run.stage.get("map") if Run.stage != null and is_instance_valid(Run.stage) else null
	var has_map: bool = map is Node and is_instance_valid(map)
	var g := NAN
	if has_map and map.has_method("ground_height"):
		g = float(map.ground_height(p.x, p.z))
	else:
		var mgr := get_parent()
		if mgr != null and mgr.has_method("ground_at"):
			g = float(mgr.ground_at(p.x, p.z))
	if is_nan(g):
		return
	var n := Vector3.UP
	if has_map and map.has_method("ground_normal"):
		var gn: Vector3 = map.ground_normal(p.x, p.z)
		if gn.length_squared() > 0.5:
			n = gn.normalized()
	node.position = Vector3(p.x, g, p.z) + n * (DISC_LIFT + 0.5 * DISC_HEIGHT * s)
	node.basis = Basis(Quaternion(Vector3.UP, n)) * Basis.from_scale(Vector3.ONE * s)


func _make_fx(kind: String) -> Node3D:
	var root := Node3D.new()
	root.name = "Fx_" + kind
	var mesh: Mesh = _spike_mesh.get(kind)
	if mesh != null:
		# een middenpiek en zes eromheen [O] keuze (de deeltjesvorm van RootFx/StoneSpikesFx is niet omgezet)
		var mat: Material = _spike_mat.get(kind)
		var h := mesh.get_aabb().size.z
		for k in 7:
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			if mat:
				mi.material_override = mat
			var ang := float(k) / 6.0 * TAU
			var rr := 0.0 if k == 0 else 0.5
			var sz := (1.4 if k == 0 else 0.95) / maxf(h, 0.01)
			mi.basis = Basis(Vector3.UP, ang * 1.7) * Basis(Vector3.RIGHT, -PI * 0.5) * Basis().scaled(Vector3.ONE * sz)
			mi.position = Vector3(cos(ang) * rr, 0.0, sin(ang) * rr)
			mi.set_meta("base_y", 0.0)
			root.add_child(mi)
	else:
		var mi2 := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 1.0
		cyl.bottom_radius = 1.0
		cyl.height = 0.05
		cyl.radial_segments = 32
		mi2.mesh = cyl
		# een eigen kopie van het materiaal per (gepoold) effect: _animate_fx vervaagt via de alfa, want Forward Mobile
		# (Switch) negeert GeometryInstance3D.transparency [M] (zie CombatFx.fade)
		var m2: StandardMaterial3D = _flat_mat
		match kind:
			"MudSplash":
				m2 = _mud_mat
			"Explosion":
				var sph := SphereMesh.new()
				sph.radius = 1.0
				sph.height = 2.0
				mi2.mesh = sph
				m2 = _boom_mat
		mi2.material_override = m2.duplicate()
		mi2.set_meta("base_a", m2.albedo_color.a)
		mi2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi2)
	return root


## Vervagen: alfa = basis x (1 - f), dezelfde rekensom als GeometryInstance3D.transparency = f in Forward+, maar die
## doet niets in Forward Mobile (Switch) [M] (zie CombatFx.fade).
static func _fade(mi: MeshInstance3D, f: float) -> void:
	var m := mi.material_override as BaseMaterial3D
	if m != null:
		m.albedo_color.a = float(mi.get_meta("base_a", 1.0)) * (1.0 - f)


func _animate_fx(f: Array) -> void:
	var node: Node3D = f[0]
	var t: float = f[1] / FX_ALIVE
	if _spike_mesh.get(f[2]) != null:
		# omhoog in 0,12 s, blijven, in de laatste 0,3 s weer omlaag
		var up := clampf(t / 0.12, 0.0, 1.0)
		var down := clampf((1.0 - t) / 0.3, 0.0, 1.0)
		var y := -1.0 + minf(up, down)
		for c in node.get_children():
			(c as Node3D).position.y = y
	else:
		var c0 := node.get_child(0) as MeshInstance3D
		if f[2] == "Explosion":
			c0.scale = Vector3.ONE * (0.3 + 0.7 * U.out_quad(t * 2.5))
			_fade(c0, clampf(t * 2.0, 0.0, 1.0))
		else:
			c0.scale = Vector3(1.0, 1.0, 1.0) * (0.6 + 0.4 * U.out_quad(t * 3.0))
			_fade(c0, clampf(t, 0.0, 1.0))
