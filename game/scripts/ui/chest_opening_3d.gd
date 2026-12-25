extends SubViewport
## ChestOpening (C/ChestOpening.c) in 3D, zoals het origineel: een eigen camera (ChestOpeningCamera, fov 40, achtergrond
## (0; 0,174; 0,217), PostProcessLayer uit) rendert de kist naar een RenderTexture van 1920 x 1080, die het kistvenster
## toont in W_Offers/WindowLayers/Content/RawImage (op (0, -50), gemaskeerd door Content) [B] [M] beeld_kist.
## Plekken uit de prefab-scène ChestOpening (level2): camera (0; 6,84; -21,59) 9,36 graden omlaag, kist B_ChestRigged
## 195 graden gedraaid, UiCanvas/ItemIcon (RawImage 2 x 2 m), UiCanvas/TreasureCircleRays (itemShine) op (0; 2,5; 0)
## schaal 4, FinalEffect schaal 6, de stralen per zeldzaamheid onder Armature/Root/EffectsPosition [B].
## De kist: B_ChestRigged.fbx met de clips Intro, Idle, Open, Opened en OpenedBounce (Animator_Chest) en de overgangen
## Intro->Idle (exit 0,915, 0,049 s, offset 0,021), Open->Opened (0,951, 0,05 s, 0,197), OpenedBounce->Opened (0,8, 0,162 s)
## [B] data/_unity/AnimatorController/Animator_Chest.json. Animator.Play(naam, 0, 0) = direct, zonder overgang.
## Update [B]: desiredFov -> 40 met t = dt x 14, camera-fov -> desiredFov met t = dt x 15; zolang opened: het icoon schuift
## naar (0; 2,5; 0) en schaalt naar 1 met t = dt x 2 (Common), 1,4 (Rare), anders 1.
## De deeltjes zijn de echte ParticleSystems uit de effect-export (assets/mb/fx/level2/ChestOpening.json, UnityFx): de
## stralen per tier (RayCommon .. RayCorrupted: BeamupSharpBlue, Sparks, RayMoving, RayRare), itemShine
## (UiCanvas/TreasureCircleRays + Sparks, startkleur = de zeldzaamheid) en FinalEffect (eenmalig) [B]. Ze staan op de
## plekken van de prefab (EffectsPosition volgt het Root-bot niet mee: de kist veert maar weinig [A]). De stralen bewegen
## gewoon (megakips video 17-10); in de onzichtbare meetrun staan ze stil (Unity pauzeert dan lussende systemen) [M].

const FBX_PATH := "res://assets/mb/models/B_ChestRigged/B_ChestRigged.fbx"
const PREFAB_PATH := "res://assets/mb/prefabs/level2/ChestOpening.tscn"
const CLIP_EULER := preload("res://scripts/core/clip_euler.gd")
const BG_COLOR := Color(0.0, 0.174, 0.217)           # ChestOpeningCamera.backgroundColor [M] (chest-log "camera")
const DEFAULT_FOV := 40.0                             # defaultFov [B]
const ICON_TARGET := Vector3(0.0, 2.5, 0.0)          # desiredPosition [B] (ctor)
const ICON_SIDE := 2.0                                # ItemIcon rect 2 x 2 [M]
const SFX := preload("res://scripts/audio/sfx.gd")
const IDLE_SHAKE_AT := 0.416667                         # animatie-event PlayAudio in Idle [B]
const CLIP_LEN := {"Idle": 1.416667, "Intro": 0.916667, "Open": 1.083333, "Opened": 1.0, "OpenedBounce": 0.833333}   # [B] AnimationClip stopTime
const NEXT := {"Intro": ["Idle", 0.915426, 0.048936, 0.021026], "Open": ["Opened", 0.951391, 0.05, 0.197341],
	"OpenedBounce": ["Opened", 0.799906, 0.162234, 0.0]}   # [B] Animator_Chest
const MATS := {
	"Normal": "res://assets/mb/materials/sharedassets1.assets/m_chest @324.tres",
	"Free": "res://assets/mb/materials/sharedassets1.assets/m_chestFree @322.tres",
	"FreeCrypt": "res://assets/mb/materials/sharedassets1.assets/m_chestFreeCrypt @323.tres",
	"Corrupt": "res://assets/mb/materials/sharedassets2.assets/m_evilChest @58.tres",
	"Ghost": "res://assets/mb/materials/sharedassets2.assets/m_chest_ghost @59.tres",
}
## meshNormal / meshFree / meshEvil [B] ChestOpening.SetChest; Ghost gebruikt meshNormal.
const MESHES := {"Free": "res://assets/mb/meshes/Cube @197.obj", "FreeCrypt": "res://assets/mb/meshes/Cube @197.obj",
	"Corrupt": "res://assets/mb/meshes/Cube @199.obj"}
const TIERS := ["Common", "Rare", "Epic", "Legendary", "Corrupted"]
const FX_NODE := {"Common": "RayCommon", "Rare": "RayRare", "Epic": "RayEpic", "Legendary": "RayLegendary", "Corrupted": "RayCorrupted"}
const FX_JSON := "res://assets/mb/fx/level2/ChestOpening.json"

var cam: Camera3D
var desired_fov := DEFAULT_FOV
var opened := false
var icon_speed := 2.0
var icon_pos := Vector3.ZERO
var icon_scale := 0.0

var _prefab: Node3D
var _fbx: Node3D
var _ap: AnimationPlayer
var _skel: Skeleton3D
var _chest_mesh: MeshInstance3D
var _alt_meshes := {}                 # soort -> MeshInstance3D (vrije en kwade kist, eigen huid)
var _icon: Sprite3D
var _fx_at := {}                      # tier -> Node3D: plek en draaiing van RayX in de prefab (zonder schaal)
var _fx := {}                         # tier -> UnityFx-instantie (zolang de tier aan staat)
var _shine_at: Node3D                 # UiCanvas/TreasureCircleRays
var _shine: Node3D                    # UnityFx-instantie van itemShine
var _final_at: Node3D                 # FinalEffect
var _final: Node3D                    # UnityFx-instantie van FinalEffect
var _state := ""
var _state_t := 0.0
var _sun: DirectionalLight3D


func _ready() -> void:
	size = Vector2i(1920, 1080)
	own_world_3d = true
	transparent_bg = false
	msaa_3d = Viewport.MSAA_DISABLED
	# F2 (24-10): UPDATE_WHEN_PARENT_VISIBLE tekent in Godot 4 elk beeld mee zolang de ouder-viewport (de root) getekend wordt,
	# dus ook met het kistvenster dicht (logboek Switch-test 4: 'sub kist' 1,9-2,1 ms GPU per beeld, ook in de zwerm).
	# Nu: één keer tekenen na het bouwen (UPDATE_ONCE; de pijplijnen van kist en icoon zijn dan warm, zoals voorheen door
	# het continu tekenen) en daarna UPDATE_DISABLED tot chest_window.open() set_drawing(true) roept.
	render_target_update_mode = SubViewport.UPDATE_ONCE
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()


func _build() -> void:
	_prefab = (load(PREFAB_PATH) as PackedScene).instantiate()
	_prefab.visible = true
	add_child(_prefab)
	# de vaste kist (Cube/mesh, zonder botten) en de grijze testkubus weg; de geanimeerde kist uit de fbx
	var static_mesh := _prefab.get_node_or_null("B_ChestRigged/Cube")
	if static_mesh:
		static_mesh.visible = false
	var grey := _prefab.get_node_or_null("Cube")
	if grey:
		grey.queue_free()
	_fbx = (load(FBX_PATH) as PackedScene).instantiate()
	_fbx.scale = Vector3.ONE * 100.0                   # fbx in cm
	_prefab.add_child(_fbx)
	var inner := _fbx.get_node_or_null("ChestOpening") as Node3D
	if inner:
		inner.transform = Transform3D.IDENTITY          # stond op -999 (de plek in de Unity-scène)
	_ap = _fbx.get_node_or_null("AnimationPlayer") as AnimationPlayer
	_skel = _fbx.get_node_or_null("ChestOpening/B_ChestRigged/Skeleton3D") as Skeleton3D
	_chest_mesh = _fbx.get_node_or_null("ChestOpening/B_ChestRigged/Skeleton3D/Cube") as MeshInstance3D
	if _ap:
		# eigen kopie van de clips (de import deelt ze), met de Euler-botten goed gedraaid: Root in Intro en Idle,
		# het deksel in Open (stond in de fbx tot 0,5 s stil en daarna iets anders) [M]
		var libs := _ap.get_animation_library_list()
		if not libs.is_empty():
			var lib := _ap.get_animation_library(libs[0]).duplicate(true) as AnimationLibrary
			_ap.remove_animation_library(libs[0])
			_ap.add_animation_library(libs[0], lib)
		CLIP_EULER.fix_controller(_ap, "Animator_Chest")
		for a in ["Idle", "Opened"]:
			if _ap.has_animation(a):
				_ap.get_animation(a).loop_mode = Animation.LOOP_LINEAR if a == "Idle" else Animation.LOOP_NONE
		for a in ["Intro", "Open", "OpenedBounce"]:
			if _ap.has_animation(a):
				_ap.get_animation(a).loop_mode = Animation.LOOP_NONE
	# camera (Unity kijkt langs +Z van de node, een Godot-camera langs -Z)
	var cam_node := _prefab.get_node_or_null("ChestOpeningCamera") as Node3D
	cam = Camera3D.new()
	cam.fov = DEFAULT_FOV
	cam.near = 0.3
	cam.far = 1000.0
	cam.current = true
	if cam_node:
		var b := cam_node.transform.basis
		cam.transform = Transform3D(Basis.looking_at(b.z, b.y), cam_node.transform.origin)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = BG_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0, 0, 0)
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	cam.environment = env
	_prefab.add_child(cam)
	_sun = DirectionalLight3D.new()
	_sun.shadow_enabled = false
	_prefab.add_child(_sun)
	# het icoon (RawImage in een wereld-canvas): 2 x 2 m, onverlicht, pixelkunst
	var canvas := _prefab.get_node_or_null("UiCanvas") as Node3D
	if canvas == null:
		canvas = _prefab
	_icon = Sprite3D.new()
	_icon.shaded = false
	_icon.double_sided = true
	_icon.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	_icon.alpha_cut = SpriteBase3D.ALPHA_CUT_DISABLED
	# een Sprite3D toont zijn voorkant naar +Z, de kistcamera kijkt vanaf -Z (Unity: de voorkant van een canvas wijst
	# naar -Z): zonder spiegelen staat het icoon achterstevoren [M] beeld_kist o420 (steen van de ring links)
	_icon.flip_h = true
	_icon.render_priority = 2
	canvas.add_child(_icon)
	# de plekken van de effecten uit de prefab; de deeltjes zelf komen uit de effect-export (UnityFx)
	var ep := _prefab.get_node_or_null("B_ChestRigged/Armature/Root/EffectsPosition") as Node3D
	for tier in TIERS:
		var n := ep.get_node_or_null(FX_NODE[tier]) as Node3D if ep else null
		if n:
			_fx_at[tier] = _place(n)
	var shine := _prefab.get_node_or_null("UiCanvas/TreasureCircleRays") as Node3D
	_shine_at = _place(shine) if shine else canvas
	var fin := _prefab.get_node_or_null("FinalEffect") as Node3D
	_final_at = _place(fin) if fin else _prefab


# ---------------------------------------------------------------- effecten (UnityFx)

## Een lege node op de plek en met de draaiing van een effect-node uit de prefab, zonder schaal (die geeft de effect-
## export zelf aan de wortel van het effect); de prefab-node gaat uit (hij heeft geen eigen beeld).
func _place(n: Node3D) -> Node3D:
	var h := Node3D.new()
	h.name = String(n.name) + "_fx"
	n.get_parent().add_child(h)
	h.transform = Transform3D(n.transform.basis.orthonormalized(), n.transform.origin)
	n.visible = false
	return h


static func _key(node_name: String) -> String:
	return FX_JSON + "|" + node_name


func _release(inst: Variant) -> void:
	if is_instance_valid(inst) and (inst as Node).has_method("release"):
		inst.release()


# ---------------------------------------------------------------- bediening (ChestOpening)

## F2: de kist alleen tekenen (en _process alleen draaien) zolang het kistvenster open is. chest_window.open() zet dit aan
## vóór het eerste getoonde beeld (de viewport tekent dan al in hetzelfde beeld, voor de hoofdviewport), close() zet het uit.
func set_drawing(on: bool) -> void:
	render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	set_process(on)


## SetChest: mesh en materiaal per kist, spinning/opened uit, icoon op 0 en schaal 0, FinalEffect,
## achtergronddeeltjes en itemShine uit, Animator.Play("Intro") [B].
func set_chest(chest_type: String) -> void:
	_sync_light()
	var mat_path: String = MATS.get(chest_type, MATS["Normal"])
	var mat: Material = load(mat_path) if ResourceLoader.exists(mat_path) else null
	var alt_path: String = MESHES.get(chest_type, "")
	for k in _alt_meshes:
		(_alt_meshes[k] as Node3D).visible = false
	if alt_path != "" and _chest_mesh:
		var mi := _alt_mesh(chest_type, alt_path)
		_chest_mesh.visible = mi == null
		if mi:
			mi.visible = true
			mi.material_override = mat
	elif _chest_mesh:
		_chest_mesh.visible = true
	if _chest_mesh and mat:
		_chest_mesh.material_override = mat
	opened = false
	icon_pos = Vector3.ZERO
	icon_scale = 0.0
	_icon.texture = null
	_apply_icon()
	_release(_final)
	_final = null
	set_shine(false, Color.WHITE)
	for t in _fx:
		set_fx(t, false)
	desired_fov = DEFAULT_FOV
	cam.fov = DEFAULT_FOV
	play_state("Intro")


## Het zonlicht en het omgevingslicht van de stage: de kist staat in Unity in dezelfde scène (op -999) en krijgt dus
## hetzelfde directionele licht en RenderSettings.ambientLight [A]. Zonder stage: het licht van de prefab-standaard.
## In een run de zon van de stage (stage.gd _sun, ook de eindbaas-stage); alleen zonder stage (menu, tests) zoeken in de
## boom. Eerder elke kist find_children over de hele boom (~7800 nodes) en global_shader_parameter_get (alleen voor de
## editor: een ERROR-regel per kist in het Switch-logboek, en een ronde langs de render-thread) [M] logboek 19-10.
func _sync_light() -> void:
	var main: DirectionalLight3D = null
	var st: Variant = Run.stage if Run.stage != null and is_instance_valid(Run.stage) else null
	if st != null:
		var s: Variant = (st as Node).get("_sun")
		if s is DirectionalLight3D and is_instance_valid(s) and (s as DirectionalLight3D).visible and (s as Node).is_inside_tree():
			main = s
	elif get_tree():
		for n in get_tree().root.find_children("*", "DirectionalLight3D", true, false):
			if n != _sun and not is_ancestor_of(n) and (n as DirectionalLight3D).visible:
				main = n
				break
	if main:
		_sun.global_transform = main.global_transform
		_sun.light_color = main.light_color
		_sun.light_energy = main.light_energy
	else:
		_sun.rotation_degrees = Vector3(-50, 30, 0)
		_sun.light_energy = 1.0
	var amb: Variant = UnityConv.ambient_color
	if amb == null:
		var g: Variant = ProjectSettings.get_setting("shader_globals/mb_ambient_color")
		amb = (g as Dictionary).get("value") if g is Dictionary else null
	if amb is Color:
		cam.environment.ambient_light_color = amb
		cam.environment.ambient_light_energy = 1.0


## Een kist met een eigen mesh (meshFree, meshEvil) op hetzelfde skelet. De botgewichten zijn niet mee-geëxporteerd (obj).
## In Unity hangt elk hoekpunt met gewicht 1 aan Root of Lid (geen BlendWeight-kanaal), de drie meshes hebben dezelfde
## bindposes en assen, en geen driehoek hangt aan twee botten [B] (UnityPy: Mesh sharedassets1#1481, sharedassets2#197,
## #199). Hier: per hoekpunt het bot van het dichtstbijzijnde hoekpunt van de gewone kist op dezelfde plek (zonder schaal),
## daarna per los stuk (driehoeken die hoekpunten of plekken delen) het bot van de meerderheid. Dus: gewichten [B],
## toewijzing per hoekpunt [A], getoetst tegen de Unity-mesh: 0 afwijkingen (Free en Corrupt) [M]. De Root-squash in Open
## rond t = 0,6 (schaal y 1,0 -> 0,79 -> 1,25 -> 1,0) staat ook in de Unity-clip en is bedoeld [B].
## Eerder: schaal op de omhullende doos, 144 (Free) en 1076 (Corrupt) hoekpunten aan het verkeerde bot; driehoeken tussen
## deksel en bodem rekten bij het openen uit tot een balk (2.10). Vaste toets: scripts/tools/test_chest_mesh.gd.
func _alt_mesh(key: String, path: String) -> MeshInstance3D:
	if _alt_meshes.has(key):
		return _alt_meshes[key]
	var src: Mesh = load(path) if ResourceLoader.exists(path) else null
	if src == null or _chest_mesh == null or _chest_mesh.mesh == null:
		return null
	var ref := _chest_mesh.mesh.surface_get_arrays(0)
	var rv: PackedVector3Array = ref[Mesh.ARRAY_VERTEX]
	var rb: PackedInt32Array = ref[Mesh.ARRAY_BONES]
	var rw: PackedFloat32Array = ref[Mesh.ARRAY_WEIGHTS]
	var nb := rb.size() / maxi(rv.size(), 1)
	# het zwaarste bot per hoekpunt van de gewone kist (in Unity is dat het enige)
	var rdom := PackedInt32Array()
	rdom.resize(rv.size())
	for j in rv.size():
		var best_k := 0
		for b in nb:
			if rw[j * nb + b] > rw[j * nb + best_k]:
				best_k = b
		rdom[j] = rb[j * nb + best_k]
	# raster van de gewone kist (in obj-eenheden: de fbx-mesh x 100)
	var cell := 0.15
	var grid := {}
	for i in rv.size():
		var p := rv[i] * 100.0
		var key3 := Vector3i(floori(p.x / cell), floori(p.y / cell), floori(p.z / cell))
		if not grid.has(key3):
			grid[key3] = []                            # Array (een PackedInt32Array in een Dictionary is een kopie)
		(grid[key3] as Array).append(i)
	var am := ArrayMesh.new()
	for s in src.get_surface_count():
		var arr := src.surface_get_arrays(s)
		var sv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		# 1. dichtstbijzijnde hoekpunt van de gewone kist, op dezelfde plek (geen schaal: zelfde skelet en bindposes)
		var near := PackedInt32Array()
		near.resize(sv.size())
		for i in sv.size():
			var q := sv[i]
			var c := Vector3i(floori(q.x / cell), floori(q.y / cell), floori(q.z / cell))
			var best := -1
			var best_d := INF
			for r in [1, 2, 4]:
				for dx in range(-r, r + 1):
					for dy in range(-r, r + 1):
						for dz in range(-r, r + 1):
							var lst: Variant = grid.get(c + Vector3i(dx, dy, dz))
							if lst == null:
								continue
							for j in (lst as Array):
								var d := (rv[j] * 100.0).distance_squared_to(q)
								if d < best_d:
									best_d = d
									best = j
				if best >= 0:
					break
			if best < 0:                                   # ver van de gewone kist (groot deksel): alles doorzoeken
				for j in rv.size():
					var d := (rv[j] * 100.0).distance_squared_to(q)
					if d < best_d:
						best_d = d
						best = j
			near[i] = rdom[best] if best >= 0 else 0
		# 2. losse stukken: driehoeken en gelijke plekken aan elkaar (union-find); elk stuk krijgt het bot van de meerderheid
		var par: Array = range(sv.size())
		var ntri: int = idx.size() / 3 if idx.size() > 0 else sv.size() / 3
		for t in ntri:
			var a0: int = idx[t * 3] if idx.size() > 0 else t * 3
			for k2: int in [1, 2]:
				var a1: int = idx[t * 3 + k2] if idx.size() > 0 else t * 3 + k2
				_uf_join(par, a0, a1)
		var at_pos := {}
		for i in sv.size():
			var kp := Vector3i(roundi(sv[i].x * 10000.0), roundi(sv[i].y * 10000.0), roundi(sv[i].z * 10000.0))
			if at_pos.has(kp):
				_uf_join(par, i, int(at_pos[kp]))
			else:
				at_pos[kp] = i
		var votes := {}                                    # wortel -> {bot: aantal}
		for i in sv.size():
			var root := _uf_find(par, i)
			if not votes.has(root):
				votes[root] = {}
			var vd: Dictionary = votes[root]
			vd[near[i]] = int(vd.get(near[i], 0)) + 1
		var bones := PackedInt32Array()
		var weights := PackedFloat32Array()
		bones.resize(sv.size() * nb)
		weights.resize(sv.size() * nb)
		var outv := PackedVector3Array()
		outv.resize(sv.size())
		for i in sv.size():
			var vd: Dictionary = votes[_uf_find(par, i)]
			var bone: int = near[i]
			for b in vd:
				if int(vd[b]) > int(vd[bone]):
					bone = b
			bones[i * nb] = bone                           # gewicht 1 aan één bot, zoals in Unity
			weights[i * nb] = 1.0
			outv[i] = sv[i] * 0.01
		arr[Mesh.ARRAY_VERTEX] = outv
		arr[Mesh.ARRAY_BONES] = bones
		arr[Mesh.ARRAY_WEIGHTS] = weights
		arr[Mesh.ARRAY_TANGENT] = null
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.mesh = am
	mi.skin = _chest_mesh.skin
	_skel.add_child(mi)
	mi.skeleton = mi.get_path_to(_skel)
	mi.transform = _chest_mesh.transform
	_alt_meshes[key] = mi
	return mi


static func _uf_find(par: Array, a: int) -> int:
	while int(par[a]) != a:
		par[a] = par[int(par[a])]
		a = int(par[a])
	return a


static func _uf_join(par: Array, a: int, b: int) -> void:
	var ra := _uf_find(par, a)
	var rb2 := _uf_find(par, b)
	if ra != rb2:
		par[ra] = rb2


## Animator.Play(state, 0, 0): meteen naar het begin van die toestand.
func play_state(state: String) -> void:
	_state = state
	_state_t = 0.0
	if _ap and _ap.has_animation(state):
		_ap.play(state, 0.0)
		_ap.seek(0.0, true)


## fxCommon .. fxCorrupted SetActive(on): aan = het effect speelt (playOnAwake), uit = meteen weg [B].
func set_fx(tier: String, on: bool) -> void:
	if not _fx_at.has(tier):
		return
	if on:
		if not is_instance_valid(_fx.get(tier)):
			var inst := UnityFx.attach(_key(FX_NODE[tier]), _fx_at[tier])
			# in de export staat de tier-node uit (de scène begint zo); SetActive(true) zet hem en zijn systemen aan
			if inst and inst.has_method("set_node_active"):
				inst.set_node_active(FX_NODE[tier], true)
			_fx[tier] = inst
	else:
		_release(_fx.get(tier))
		_fx.erase(tier)


func set_icon_texture(t: Texture2D) -> void:
	_icon.texture = t
	_apply_icon()


## itemShine (UiCanvas/TreasureCircleRays met Sparks): aan in de kleur van de zeldzaamheid (startColor), uit = weg.
func set_shine(on: bool, col: Color) -> void:
	_release(_shine)
	_shine = null
	if on:
		_shine = UnityFx.attach(_key("TreasureCircleRays"), _shine_at)
		if _shine and _shine.has_method("set_start_color"):
			_shine.set_start_color(col, 0)


## FinalEffect aan: eenmalig (playOnAwake) [B].
func play_final() -> void:
	_release(_final)
	_final = UnityFx.attach(_key("FinalEffect"), _final_at)


func _apply_icon() -> void:
	var t := _icon.texture
	_icon.pixel_size = ICON_SIDE / float(maxi(t.get_width(), 1)) if t else 0.01
	_icon.position = icon_pos
	_icon.scale = Vector3.ONE * icon_scale


# ---------------------------------------------------------------- per beeld (ChestOpening.Update)

func _process(delta: float) -> void:
	if opened:
		var k := clampf(delta * icon_speed, 0.0, 1.0)
		icon_pos = icon_pos.lerp(ICON_TARGET, k)
		icon_scale = lerpf(icon_scale, 1.0, k)
		_apply_icon()
	desired_fov = lerpf(desired_fov, DEFAULT_FOV, clampf(delta * 14.0, 0.0, 1.0))
	cam.fov = lerpf(cam.fov, desired_fov, clampf(delta * 15.0, 0.0, 1.0))
	_step_animator(delta)


func _step_animator(delta: float) -> void:
	if _state == "" or _ap == null:
		return
	var prev := _state_t
	_state_t += delta
	if _state == "Idle":
		# animatie-event in Idle (sharedassets2#250) op 0,416667 s: AnimationEffect.PlayAudio(0) = Sfxs/Shake (RandomSfx
		# ChestShake, volume 0,75 +-0,1, toonhoogte 0,9-1,1), elke lus van 1,417 s zolang de kist wacht [B]
		# [M] scenario geluid (log_audio): ChestShake 1,24 s na het openen van het venster
		var l: float = CLIP_LEN["Idle"]
		if floorf((prev - IDLE_SHAKE_AT) / l) < floorf((_state_t - IDLE_SHAKE_AT) / l):
			SFX.play_lin("ChestShake", 0.75 + randf_range(-0.1, 0.1), 1.0, 0.1, 0.0)
	if NEXT.has(_state):
		var nx: Array = NEXT[_state]
		if _state_t >= float(nx[1]) * float(CLIP_LEN[_state]):
			var to: String = nx[0]
			_state = to
			_state_t = float(nx[3]) * float(CLIP_LEN[to])
			if _ap.has_animation(to):
				_ap.play(to, float(nx[2]))
				_ap.seek(_state_t, true)
