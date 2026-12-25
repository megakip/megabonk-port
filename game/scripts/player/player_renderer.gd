extends Node3D
## PlayerRenderer (doc 6 §8; code C/_global/PlayerRenderer.c Update/SetIdle/OnDeath/OnDamage/OnPause).
## - Het model staat op de voeten (geïnterpoleerd) en kijkt naar de laatste wensrichting (invoer), geprojecteerd op
##   een gladgestreken grondnormaal (lerp 14·dt; op een rail de spline-omhoog, bij muur-klimmen normaal + omhoog).
## - Animator: de eigen controller van het personage (data/_unity/character_controllers.json, uit de Animator op de
##   prefab [B]), afgespeeld door unity_animator.gd: states, overgangen, duur en clip-lengtes uit de export. Bools
##   moving, grounded, jumping, grinding (ook glijden); Calcium ook kicking en idle (SkatingAnimations).
## - Eigen scripts op de prefab: HoverAnimations (HoverGuy: zweven, wegzakken bij landen, overhellen, zweef- en
##   draaigeluid), BloodMageAnimations (BloodMage: zweefgeluid) en FlipAnimationFox (Fox; staat op de prefab uit).
## - Model: res://assets/mb/models/<prefab>/<prefab>.fbx, met het toon-materiaal en de zichtbaarheid uit de
##   omgezette prefab (assets/mb/prefabs). De FBX staat in centimeters: schaal ×100 (Hips 0,018 → 1,818). [A]
## - Eigen toevoeging (mods, megakips wens; CONTRACTS C7): een personage of skin van een mod met een eigen model (glb)
##   laadt via _load_mod_model (scripts/core/mods.gd model_for). Alleen records met "mod_model" kijken daarnaar.

const FOX_FBX := "res://assets/mb/models/FoxWizard/FoxWizard.fbx"
const MOVING_TO_IDLE_TIMEOUT := 0.1          # PlayerRenderer ctor movingToIdleTimeout [B]
const NORMAL_SMOOTHING := 14.0                # Update: deltaTime · 14 [B]
const GROUND_RAY := 51.0                      # Update: Raycast 51 omlaag [B]
const DAMAGE_FLASH_TIME := 0.15               # OnDamage: resetMaterialTime = time + 0,15 [B]
const FLASH_MATERIAL := "Material:DamageFlashPlayer@sharedassets2.assets#7"   # D/_components/PlayerRenderer [B]

const UNITY_ANIMATOR := preload("res://scripts/player/unity_animator.gd")
const PLAYER_HAT := preload("res://scripts/player/player_hat.gd")
const CONTROLLERS := "res://data/_unity/character_controllers.json"
const FALLBACK_CONTROLLER := "AnimatorFox2"
# SkatingAnimations (Calcium), ctor-waarden [B]
const SK_IDLE_THRESHOLD := 1.0
const SK_AVERAGE_FRAMES := 10
const SK_SPEED_CHANGE := 0.06
const SK_ROTATION_CHANGE := 2.0
const SK_KICK_MIN := 0.5
const SK_KICK_MAX := 1.5
# HoverAnimations (HoverGuy), ctor-waarden en de prefab (sinSpeed, height, landing-, lean-velden) [B]
# D/_components/HoverAnimations/HoverGuy.json
const HV_LANDING_INTERVAL := 0.25
const HV_MIN_LANDING_SPEED := 4.0
const HV_MAX_LANDING_SPEED := 20.0
const HV_MIN_LANDING_OFFSET := 1.0
const HV_MAX_LANDING_OFFSET := 2.3
const HV_SIN_SPEED := 5.0
const HV_HEIGHT := 0.5
const HV_LANDING_RESET_SPEED := 5.0
const HV_LANDING_SPEED := 8.0
const HV_MAX_LEAN_ANGLE := 35.0
const HV_LEAN_SPEED := 3.0
const HV_MAX_SPEED_FOR_LEAN := 16.0
# AudioSources op de prefab (lus, GameSFX): HoverGuy "hoverboard" 0,3, HoverboardSpin (1) "HoverboardSpinning" 0;
# BloodMage "BloodmageHover" 0,4 [B] D/_hierarchy/sharedassets1.assets/HoverGuy.json, BloodMage.json
const HV_LOOP_CLIP := "hoverboard"
const HV_LOOP_VOLUME := 0.3
const HV_SPIN_CLIP := "HoverboardSpinning"
const HV_SPIN_AIR_VOLUME := 0.09
const BM_LOOP_CLIP := "BloodmageHover"
const BM_LOOP_VOLUME := 0.4
# FlipAnimationFox staat op de prefab uit (enabled 0) [B] D/_hierarchy/sharedassets1.assets/FoxWizard.json: het
# origineel wisselt nooit, drie sprongen na elkaar zien er gelijk uit [M] anim_foxflip. Staf en boek zitten in het
# lichaamsmodel zelf (bounds FoxWizard-mesh hoogte 1,8009 = die van Staff); de losse Book/Staff staan uit.
const FLIP_FOX_ENABLED := false
# Wisselen in het personagemenu (eigen optimalisatie, zelfde beeld): menu_world.gd maakt bij elke wissel een nieuwe
# renderer en laadde zo elke keer de prefab-scène (tekst, met zijn eigen .obj-meshes en materialen) opnieuw van schijf.
# Hier blijft _prefab_info van de laatste INFO_CACHE prefabs bewaard (met de materialen): pc 20-28 -> 6-11 ms per
# wissel naar een personage dat er net was [M] (5 personages, om en om, beste van 3, pc druk; Switch ~8-10x). De
# FBX-scène zelf vasthouden zou nog ~10 ms schelen, maar een Mesh die langer leeft dan zijn MeshInstance3D geeft bij
# het vrijgeven 'Parameter "material" is null' (headless gemeten), dus niet. Een eerste keer kost hetzelfde als eerst.
const INFO_CACHE := 3
static var _info_cache: Array = []            # [[prefab_ref, _prefab_info], ...], laatst gebruikt achteraan
const SFX := preload("res://scripts/audio/sfx.gd")
const PLAYER_OUTLINE := preload("res://scripts/player/player_outline.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): speler per beeld
const QUALITY := preload("res://scripts/core/quality.gd")      # I1 (24-10): LOW_END-sleutel player_ray_every
# Mods (eigen toevoeging): geen preload, de ingang laadt pas voor een record met "mod_model" (gewone personages: niets)
const MODS_PATH := "res://scripts/core/mods.gd"
const MOD_LOOK_BLEND := 6.0                   # [A] eigen keuze: zweef-uiterlijk in ~0,3 s aan en uit
const MOD_FLOAT_MIN_VY := -4.0                # [A] sneller vallen = niet aan het zweven (Float houdt vy op -2)

var player: Node = null
var outline: Node = null                     # player_outline.gd: schildrand en statuskleur
var model: Node3D = null
var anim: AnimationPlayer = null
var animator = null                          # unity_animator.gd
var meshes: Array[MeshInstance3D] = []
var state: String:                            # naam van de huidige animator-state (debug)
	get:
		return animator.state_name() if animator else ""
var moving := false
var _stopped_moving_at := 0.0
var _last_valid_move_dir := Vector3.FORWARD
var _smoothed_normal := Vector3.UP
var _flash_mat: Material = null
var _flashing := false
var _reset_material_time := 0.0
var _anim_enabled := true
var _foot_state := ""                         # state waarvan _last_foot_norm is
# Unity roept een animatie-event aan als methode op de componenten van het model [B]: LeftFoot/RightFoot alleen met
# AnimationFootstepFx, LeftFoot2/RightFoot2 alleen met AnimationFootstepFx2 (Monke heeft beide, Roberto alleen de tweede:
# zijn Run heeft alleen Foot2-events). Eerder telde de namaak alleen "...Foot": Roberto 0 en Monke 1 van de 3 stappen bij
# het uitlopen van het portaal (origineel 3 en 3) [M] geluid_wapen
var _foot_fx1 := true
var _foot_fx2 := false
var _foot_bones := {}               # LeftFoot/RightFoot(2) -> naam van het bot (AnimationFootstepFx leftFoot/rightFoot) [B]
var _foot_skel: Skeleton3D = null
var _model_fx_key := ""             # het personage-prefab als effect (UnityFx), voor de deeltjes in het model zelf
var _anim_fx_nodes: Array[String] = []   # AnimationEffect.particles -> naam van de node in het prefab
var _anim_fx_inst := {}             # naam -> lopende instantie (Play op een spelend systeem doet niets)
const FOOTSTEP_FX := "GameObject:FootstepFx@sharedassets2.assets#562"   # = PREFAB_AUDIO.FOOTSTEP
var _last_foot_norm := 0.0
var _model_scale := 100.0
var _prefab_name := ""
var _cdata: Dictionary = {}                   # CharacterData van dit model
var _skinned: MeshInstance3D = null           # PlayerRenderer.renderer (de SkinnedMeshRenderer)
var _skinned_mats: Array = []                 # zijn prefab-materialen (zonder skin), voor apply_skin
var _hat_bone := ""                           # eerste "head"/"neck" in het prefab (SetHat), uit _prefab_info
var hat = null                                # player_hat.gd, pas bij de eerste set_hat
# SkatingAnimations
var _sk_speed_q: Array[float] = []
var _sk_rot_q: Array[float] = []
var _sk_prev_speed := 0.0
var _sk_prev_fwd := Vector3.ZERO
var _sk_next_kick := 0.0
# HoverAnimations
var _hover := false
var _hv_default_pos := Vector3.ZERO
var _hv_default_rot := Vector3.ZERO
var _hv_pitch := 0.0                          # currentPitch (begint op 0)
var _hv_next_landing_ready := 0.0
var _hv_landing_offset := 0.0
var _hv_cur_landing_offset := 0.0
var _hv_last_vel_y := 0.0
var _hv_lean := 0.0                           # currentLean (graden, Unity-richting)
var _hv_loop: AudioStreamPlayer = null
var _hv_spin: AudioStreamPlayer = null
var _hv_spin_volume := 0.0
# BloodMageAnimations
var _blood_mage := false
var _bm_pitch := 0.0
var _bm_loop: AudioStreamPlayer = null
# FlipAnimationFox
var _flip_fox := false
var _flip_skel: Skeleton3D = null
var _flip_bone := -1                          # flipTransform = Armature
var _flip_default: Array[Node3D] = []         # Book, Staff
var _flip_flipped: Array[Node3D] = []         # BookFlipped, StaffFlipped
var _flip_jumping := false
var _flip_last_time := 0.0
var _flip_count := 0
# Mods (eigen toevoeging)
var _mod: Dictionary = {}                     # model_for van het geladen mod-model; {} = het model van het spel
var _ctrl_override := ""                      # controller van het mod-model (anders character_controllers.json)
var _mod_look := ""                           # "hover" (altijd) of "float" (alleen tijdens zweven); zonder geluid
var _mod_look_w := 0.0                        # hoe ver het zweef-uiterlijk aan staat (0..1)


func setup(p: Node, cdata: Dictionary) -> void:
	player = p
	_load_model(cdata)
	_setup_character_scripts()
	_apply_saved_hat()
	var fp := Data.asset(FLASH_MATERIAL)
	if fp != "" and ResourceLoader.exists(fp):
		_flash_mat = load(fp)
	if player.health:
		player.health.took_damage.connect(_on_damage)
	# OnInventoryInit (schildrand) en de statuskleur (PlayerRenderer.RefreshPlayerOutlines/RefreshStatusEffectColor)
	outline = PLAYER_OUTLINE.new()
	outline.name = "Outline"
	add_child(outline)
	outline.setup(self, player)
	global_position = player.render_feet_position()


func _load_model(cdata: Dictionary) -> void:
	# eigen toevoeging (mods): het record (of de gekozen skin) heeft een eigen model; lukt dat niet, dan hieronder het
	# model van het prefab (Fox), met een logregel
	if cdata.has("mod_model"):
		var mm := _mod_model_for(cdata, _skin_for(cdata))
		if not mm.is_empty() and _load_mod_model(cdata, mm):
			return
	var prefab_ref := str(cdata.get("prefab", ""))
	var pname := Data.ref_name(prefab_ref)
	var path := "res://assets/mb/models/%s/%s.fbx" % [pname, pname]
	if pname == "" or not ResourceLoader.exists(path):
		path = FOX_FBX
		prefab_ref = "GameObject:FoxWizard@sharedassets1.assets#3364"
		pname = "FoxWizard"
	_prefab_name = pname
	_cdata = cdata
	_foot_fx1 = not Data.component("AnimationFootstepFx", pname).is_empty()
	_foot_fx2 = not Data.component("AnimationFootstepFx2", pname).is_empty()
	_foot_bones = {}
	for pair in [["AnimationFootstepFx", ""], ["AnimationFootstepFx2", "2"]]:
		var c: Dictionary = Data.component(pair[0], pname)
		for side in [["leftFoot", "LeftFoot"], ["rightFoot", "RightFoot"]]:
			var ref := str(c.get(side[0], "")) if c.get(side[0]) != null else ""
			if ref.begins_with("Transform:"):
				_foot_bones[side[1] + pair[1]] = ref.substr(10).get_slice("@", 0)
	var ps: PackedScene = load(path)
	if ps == null:
		return
	model = ps.instantiate()
	add_child(model)
	# de binnenste node draagt de wereldplek van de prefab: terug naar 0
	for c in model.get_children():
		if c is Node3D and not (c is MeshInstance3D):
			(c as Node3D).transform = Transform3D.IDENTITY
	# soms zit de prefab-wortel dieper: de FBX van Roberto heeft er een ouder "Graveyard test stuff" boven (in het prefab
	# van het spel is "Roberto" zelf de wortel, met Armature en Ghost eronder, plek en draaiing 0) [B] data/_hierarchy
	# Roberto.json. Alles tussen het model en het skelet terug naar 0; eerder stond het model daardoor ~200 m naast de
	# speler (onzichtbaar), met de voetstap-stofwolkjes daar [M] fx_wapen Roberto
	var sks0 := model.find_children("*", "Skeleton3D", true, false)
	if not sks0.is_empty():
		var up: Node = (sks0[0] as Node).get_parent()
		while up != null and up != model:
			if up is Node3D and not (up is MeshInstance3D):
				(up as Node3D).transform = Transform3D.IDENTITY
			up = up.get_parent()
	var prefab_info := _prefab_info(prefab_ref)
	_hat_bone = str(prefab_info.get("hat_bone", ""))
	_model_scale = _scale_from(prefab_info)
	model.scale = Vector3.ONE * _model_scale
	_attach_model_fx.call_deferred(prefab_ref)       # in de boom: de echte schaal van de nodes (_fx_scale_at)
	var skinned: MeshInstance3D = null               # PlayerRenderer.renderer: GetComponentInChildren<SkinnedMeshRenderer>
	for m in model.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = m
		meshes.append(mi)
		var info := _mesh_info(mi, prefab_info)
		var mats: Array = []
		if not info.is_empty():
			mi.visible = bool(info["visible"])
			mats = info["materials"]
			for i in mini(mats.size(), mi.get_surface_override_material_count()):
				if mats[i]:
					mi.set_surface_override_material(i, mats[i])
		if skinned == null and mi.skin != null and mi.mesh:
			skinned = mi
			_skinned = mi
			_skinned_mats = mats
			_set_skin(mi, _skin_for(cdata), mats)
		# elk vlak het toon-materiaal (de mist zit in mb_toon.gdshader); FBX-materialen worden omgezet
		if mi.mesh:
			for i in mi.mesh.get_surface_count():
				if mi.get_surface_override_material(i) == null:
					mi.set_surface_override_material(i, _toon_from(mi.mesh.surface_get_material(i)))
		mi.layers = 1 | (1 << 7)        # laag 1 (wereld) en 8 (Unity "Player": de dood-camera in death_screen.gd)
	var aps := model.find_children("*", "AnimationPlayer", true, false)
	if not aps.is_empty():
		anim = aps[0]
		_prepare_animations()


# ---------------------------------------------------------------------------------------------------- mods
# Eigen toevoeging (megakips wens, punt n van Switch-test 4; het origineel heeft geen mods [B]). CONTRACTS C7.

## model_for van scripts/core/mods.gd voor dit record en deze skin, of {} (geen mod-model).
static func _mod_model_for(cdata: Dictionary, skin: Dictionary) -> Dictionary:
	var mods: GDScript = load(MODS_PATH) if ResourceLoader.exists(MODS_PATH) else null
	return mods.call("model_for", cdata, skin) if mods != null else {}


## Het model van een mod (glb, geïmporteerd) in plaats van de FBX van het prefab. Anders dan _load_model: geen
## transform-resets (de wortel van een glb draait Z-op naar Y-op; met de resets ligt hij gekanteld [M] test_mods), geen
## _prefab_info/_scale_from (schaal en draaiing uit het manifest), de materialen uit _mod_meshes, geen voet- of
## model-effecten (de clips hebben geen events) en de nagemaakte controller. false: niet gelukt, de aanroeper laadt het
## model van het prefab (Fox).
func _load_mod_model(cdata: Dictionary, mm: Dictionary) -> bool:
	var t0 := Time.get_ticks_usec()
	var path := str(mm.get("scene", ""))
	var mods: GDScript = load(MODS_PATH) if ResourceLoader.exists(MODS_PATH) else null
	var ps: PackedScene = null
	if mods != null and path != "" and ResourceLoader.exists(path):
		ps = mods.call("scene", path)            # vastgehouden zolang de mod aan staat: een tweede keer ~1 ms
	if ps == null or str(mm.get("controller", "")) == "":
		_mod_log("model niet geladen: %s (controller '%s'); het model van het prefab" % [path, str(mm.get("controller", ""))])
		return false
	_cdata = cdata
	_mod = mm
	_prefab_name = "mod:" + str(mm.get("model", ""))   # raakt geen prefab-script in _setup_character_scripts
	_ctrl_override = str(mm.get("controller", ""))
	_mod_look = str(mm.get("look", ""))
	_foot_fx1 = false
	_foot_fx2 = false
	_foot_bones = {}
	_foot_skel = null
	_hat_bone = str(mm.get("hat_bone", ""))
	model = ps.instantiate()
	add_child(model)
	_model_scale = float(mm.get("scale", 1.0))
	model.scale = Vector3.ONE * _model_scale
	model.rotation.y = deg_to_rad(float(mm.get("rot_y", 0.0)))
	_mod_meshes(mm)
	var aps := model.find_children("*", "AnimationPlayer", true, false)
	if not aps.is_empty():
		anim = aps[0]
		_prepare_animations()
	_mod_log("model %s in %.1f ms (%d meshes, controller %s)" % [str(mm.get("model", "")), (Time.get_ticks_usec() - t0) / 1000.0,
			meshes.size(), _ctrl_override], false)
	return true


## De meshes van een mod-model. hide_meshes gaan weg (geen tekenaanroep, geen skinning). Elk vlak krijgt een kopie van
## m_player_preset (zoals PlayerRenderer.CreateMaterials/SetSkin het origineel geeft [B]) met de textuur en kleur van het
## bronmateriaal; één materiaal per (bronmateriaal, soort), gedeeld door de vlakken en vastgehouden door mods.gd held()
## (menu en run, en de skin-wissels, maken ze niet opnieuw; niemand verandert ze: de flits gebruikt material_override en
## player_outline.gd kopieert alleen). Soorten: lichaam (toon + omlijning in clip-ruimte),
## plain_meshes (ogen, tong: zonder omlijning, die stak als zwarte rand om het oog [A]) en unlit_meshes (de vlam-kern:
## albedo zwart en de kleur als emissie, dus zonder licht; dezelfde shader als het lichaam, dus geen nieuwe pijplijn op de
## Switch). Kleine delen werpen geen schaduw (ze liggen in het silhouet). Het grootste lichaam staat vooraan in meshes:
## player_outline.gd legt rand en statuskleur op de eerste zichtbare skinned mesh.
func _mod_meshes(mm: Dictionary) -> void:
	var preset: ShaderMaterial = null              # pas laden als er een materiaal gemaakt moet worden
	var hide: Array = mm.get("hide_meshes", [])
	var unlit: Array = mm.get("unlit_meshes", [])
	var plain: Array = mm.get("plain_meshes", [])
	var mods: GDScript = load(MODS_PATH) if ResourceLoader.exists(MODS_PATH) else null
	var made: Dictionary = mods.call("held") if mods != null else {}
	var body: MeshInstance3D = null
	var body_n := -1
	for m in model.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = m
		if str(mi.name) in hide:
			mi.get_parent().remove_child(mi)
			mi.free()
			continue
		meshes.append(mi)
		mi.layers = 1 | (1 << 7)        # zoals _load_model
		if mi.mesh == null:
			continue
		var kind := "unlit" if str(mi.name) in unlit else ("plain" if str(mi.name) in plain else "body")
		if kind != "body":
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var n := 0
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i)
			var key := "mat|%s|%d|%s" % [str(mm.get("model", "")), src.get_instance_id() if src else 0, kind]
			if not made.has(key):
				if preset == null:
					var pp := Data.asset(PLAYER_MATERIAL_PRESET)
					preset = load(pp) as ShaderMaterial if pp != "" and ResourceLoader.exists(pp) else null
				made[key] = _mod_material(preset, src, kind)
			mi.set_surface_override_material(i, made[key])
			n += mi.mesh.surface_get_array_len(i)
		if kind == "body" and mi.skin != null and n > body_n:
			body = mi
			body_n = n
	if body != null:
		_skinned = body
		_skinned_mats = []
		meshes.erase(body)
		meshes.push_front(body)


static func _mod_material(preset: ShaderMaterial, src: Material, kind: String) -> Material:
	if preset == null:
		return _toon_from(src)
	var b := src as BaseMaterial3D
	var m := _copy_material(preset)
	m.next_pass = null
	m.set_shader_parameter("alpha_cutoff", 0.0)        # de bronmaterialen zijn ondoorzichtig (transparency 0)
	m.set_shader_parameter("emission_tex", null)
	if kind == "unlit":
		m.set_shader_parameter("albedo_tex", null)
		m.set_shader_parameter("albedo_color", Color.BLACK)
		m.set_shader_parameter("emission_map_on", false)
		m.set_shader_parameter("emission_color", b.albedo_color if b else Color.WHITE)
		return m
	m.set_shader_parameter("albedo_tex", b.albedo_texture if b else null)
	m.set_shader_parameter("albedo_color", b.albedo_color if b else Color.WHITE)
	m.set_shader_parameter("emission_color", Color.BLACK)
	if kind == "body" and preset.next_pass is ShaderMaterial:
		# _MK_OUTLINE_HULL_CLIP zoals bijna alle spelersmaterialen (Athena, Bandit, Birdo default [B]); de preset zelf
		# staat in objectruimte, en die dikte hangt af van de eenheden van het model
		var o := _copy_material(preset.next_pass as ShaderMaterial)
		o.set_shader_parameter("albedo_tex", m.get_shader_parameter("albedo_tex"))
		o.set_shader_parameter("alpha_cutoff", 0.0)
		o.set_shader_parameter("clip_space", true)
		m.next_pass = o
	return m


## Een skin van een mod-personage: heeft hij een ander model (Mega X/Y), dan het model wisselen; de mod-skins hebben
## geen materialen (mods_impl.gd), dus verder niets. Hoed, randen en het zweef-uiterlijk komen terug op het nieuwe model.
func _mod_apply_skin(skin: Dictionary) -> void:
	var nm := _mod_model_for(_cdata, skin)
	if str(nm.get("model", "")) == str(_mod.get("model", "")):
		return
	var hat_name := ""
	if hat != null and not (hat.hat as Dictionary).is_empty():
		hat_name = str((hat.hat as Dictionary).get("eHat", ""))
	var cdata := _cdata
	_clear_model()
	if nm.is_empty() or not _load_mod_model(cdata, nm):
		_load_model(cdata)                       # geen mod-model meer, of laden mislukt: het model van het prefab
	if player != null:
		_setup_character_scripts()
		if outline != null:
			remove_child(outline)
			outline.free()
			outline = PLAYER_OUTLINE.new()
			outline.name = "Outline"
			add_child(outline)
			outline.setup(self, player)
	if hat_name != "" and hat_name != "None":
		set_hat(hat_name)


## Het model weg (voor een ander model): ook de hoed-nodes en de randlagen hangen eraan.
func _clear_model() -> void:
	if model != null and is_instance_valid(model):
		remove_child(model)
		model.free()
	model = null
	anim = null
	animator = null
	meshes.clear()
	_skinned = null
	_skinned_mats = []
	_mod = {}
	_ctrl_override = ""
	_mod_look = ""
	_mod_look_w = 0.0
	_foot_skel = null
	_foot_state = ""


## De hoeden hebben alleen een HatOrientation per personage van het spel (hier die van eCharacter, Fox), gemaakt voor
## het nekbot van Fox. "hat" in het manifest {pos, rot (graden, YXZ), scale}: de stand ten opzichte van het kopbot die
## een hoed van Fox' kop naar deze kop brengt (rechtop zoals bij Fox, op de kruin, naar de breedte van de kop; met het
## skelet in rust berekend, scripts/tools/test_mod_model.gd). De houder van player_hat.gd heft de botschaal op; die
## schaal blijft eronder.
func _mod_hat_fit() -> void:
	var h: Variant = _mod.get("hat", {})
	if hat == null or not (h is Dictionary) or (h as Dictionary).is_empty() or hat.holder == null \
			or not is_instance_valid(hat.holder):
		return
	var holder: Node3D = hat.holder
	if not holder.has_meta("mb_cancel"):
		holder.set_meta("mb_cancel", holder.scale)
	var p: Array = (h as Dictionary).get("pos", [0.0, 0.0, 0.0])
	var r: Array = (h as Dictionary).get("rot", [0.0, 0.0, 0.0])
	var x := Transform3D(Basis.from_euler(Vector3(deg_to_rad(float(r[0])), deg_to_rad(float(r[1])), deg_to_rad(float(r[2]))))
			.scaled(Vector3.ONE * float((h as Dictionary).get("scale", 1.0))), Vector3(float(p[0]), float(p[1]), float(p[2])))
	holder.transform = Transform3D(Basis.from_scale(holder.get_meta("mb_cancel")), Vector3.ZERO) * x


## Het zweef-uiterlijk (megakip: Charizard 'mogelijk vliegend'): HoverAnimations.LateUpdate (HoverGuy) zonder de
## zweefgeluiden en zonder het wegzakken bij landen, met een gewicht. Look "float": alleen zolang de speler zweeft (Float,
## springen vasthouden in de lucht; de stap SPELER laat Floating.tick echt zweven), in ~0,3 s aan en uit. Het
## vleugelslaan zelf is de Falling-clip van het model.
func _mod_look_update() -> void:
	var dt := MyTime.delta
	var target := 1.0 if _mod_look == "hover" or _mod_floating() else 0.0
	_mod_look_w = lerpf(_mod_look_w, target, clampf(dt * MOD_LOOK_BLEND, 0.0, 1.0))
	if target == 0.0 and _mod_look_w < 0.002:
		if _mod_look_w > 0.0:
			_mod_look_w = 0.0
			_hv_lean = 0.0
			model.position = _hv_default_pos
			model.rotation = _hv_default_rot
		return
	var hover := (sin(MyTime.time * HV_SIN_SPEED) * 0.5 + 0.5) * HV_HEIGHT
	model.position = _hv_default_pos + Vector3.UP * (hover * _mod_look_w)
	var v: Vector3 = player.velocity
	var mag := v.length()
	var lean_to := 0.0
	if mag >= 0.01:
		var local := model.global_basis.orthonormalized().inverse() * (v / mag)
		lean_to = -local.x * HV_MAX_LEAN_ANGLE * clampf(mag / HV_MAX_SPEED_FOR_LEAN, 0.0, 1.0)
	_hv_lean = lerpf(_hv_lean, lean_to, clampf(dt * HV_LEAN_SPEED, 0.0, 1.0))
	model.rotation = _hv_default_rot + Vector3(0.0, 0.0, -deg_to_rad(_hv_lean) * _mod_look_w)


## Zweeft de speler? Springen vastgehouden en PlayerMovement.CanFloat (player.can_float van de stap SPELER; zonder die
## functie dezelfde regel hier: niet op de grond, vy < -0,5, resetJumpCounter > 3, niet jumping [B]), en niet sneller
## vallen dan MOD_FLOAT_MIN_VY.
func _mod_floating() -> bool:
	if player == null or not bool(player.get("holding_jump")):
		return false
	var vy: float = player.velocity.y
	if vy < MOD_FLOAT_MIN_VY:
		return false
	if player.has_method("can_float"):
		return bool(player.call("can_float"))
	return not player.is_grounded() and vy < -0.5 and int(player.get("reset_jump_counter")) > 3 and not bool(player.get("jumping"))


## Logregel van de mods (Switch-logboek of --perf-log; met with_mods_arg ook bij -- --mods op de pc, zoals
## mods_impl._log). Nooit het woord ERROR. Een print kost headless op de pc ~10 ms [M]: de laadregel dus niet bij --mods.
static func _mod_log(text: String, with_mods_arg := true) -> void:
	var on := OS.has_feature("switch_nx")
	for a in OS.get_cmdline_user_args():
		on = on or a == "--perf-log" or with_mods_arg and (a == "--mods" or a.begins_with("--mods="))
	if on:
		print("[mods] " + text)


## De eigen scripts op de prefab van dit personage (CharacterData.prefab) [B]; alleen in een run (het menu laadt
## alleen het model).
func _setup_character_scripts() -> void:
	if model == null:
		return
	# eigen toevoeging (mods): het zweef-uiterlijk van een mod-model (zie _mod_look_update), zonder geluid
	if _mod_look == "hover" or _mod_look == "float":
		_hv_default_pos = model.position
		_hv_default_rot = model.rotation
		_mod_look_w = 0.0
		_hv_lean = 0.0
		return
	match _prefab_name:
		"HoverGuy":
			# HoverAnimations.Start: localPosition en localEulerAngles van "player" (de prefab-root = het model) [B]
			_hover = true
			_hv_default_pos = model.position
			_hv_default_rot = model.rotation
			_hv_loop = _loop_player(HV_LOOP_CLIP, HV_LOOP_VOLUME)
			_hv_spin = _loop_player(HV_SPIN_CLIP, 0.0)
		"BloodMage":
			_blood_mage = true
			_bm_loop = _loop_player(BM_LOOP_CLIP, BM_LOOP_VOLUME)
		"FoxWizard":
			# flipTransform = Armature: in de FBX-import het wortelbot van het skelet; de handhelds zijn
			# MeshInstance3D's onder een BoneAttachment3D met dezelfde naam
			_flip_fox = FLIP_FOX_ENABLED
			var sks := model.find_children("*", "Skeleton3D", true, false)
			if not sks.is_empty():
				_flip_skel = sks[0]
				_flip_bone = _flip_skel.find_bone("Armature")
			for n in ["Book", "Staff"]:
				for m in model.find_children(n, "MeshInstance3D", true, false):
					_flip_default.append(m)
			for n in ["BookFlipped", "StaffFlipped"]:
				for m in model.find_children(n, "MeshInstance3D", true, false):
					_flip_flipped.append(m)


## Een AudioSource-lus van de prefab (playOnAwake, loop, GameSFX), als 2D-speler: de camera staat binnen MinDistance
## 13 [A]. Pitch begint op 0 zoals currentPitch; Godot wil meer dan 0.
func _loop_player(clip: String, volume: float) -> AudioStreamPlayer:
	var path := SFX.clip_path(clip)
	var s: AudioStream = SFX.stream(path) if path != "" else null
	if s == null:
		return null
	s = s.duplicate()
	if "loop" in s:
		s.set("loop", true)
	var a := AudioStreamPlayer.new()
	a.stream = s
	a.bus = SFX.bus_for(clip)
	a.pitch_scale = 0.01
	_set_volume(a, volume)
	add_child(a)
	a.play()
	return a


static func _set_volume(a: AudioStreamPlayer, v: float) -> void:
	if a:
		a.volume_db = SFX.SFX_DB + linear_to_db(maxf(v, 0.0001))


## AudioPauser: de lussen staan stil tijdens pauze. [B]
func _pause_loops() -> void:
	if not (_hv_loop or _hv_spin or _bm_loop):
		return                                 # I1 (24-10): de meeste personages hebben geen lussen (was: elk beeld een lijst bouwen)
	var p := MyTime.paused
	if _hv_loop:
		_hv_loop.stream_paused = p
	if _hv_spin:
		_hv_spin.stream_paused = p
	if _bm_loop:
		_bm_loop.stream_paused = p


const TOON_SHADER := "res://shaders/mb_toon.gdshader"


## Een FBX-materiaal (StandardMaterial3D) als toon-ShaderMaterial met dezelfde textuur en kleur.
static func _toon_from(src: Material) -> Material:
	var m := ShaderMaterial.new()
	m.shader = load(TOON_SHADER)
	if src is BaseMaterial3D:
		var b := src as BaseMaterial3D
		if b.albedo_texture:
			m.set_shader_parameter("albedo_tex", b.albedo_texture)
		m.set_shader_parameter("albedo_color", b.albedo_color)
	return m


const PLAYER_MATERIAL_PRESET := "Material:m_player_preset@sharedassets0.assets#5"   # AlwaysManager.playerMaterialPreset [B]
const SKIN_ALPHA_CUTOFF := 0.8                # SetSkin bij _RenderFace Both: alphaCutoff 0,8 [B]
const SKIN_COPY := ["albedo_tex", "albedo_color", "emission_tex", "emission_color", "emission_map_on", "gooch_dark",
		"indirect_fade"]
const DOUBLE_SHADER := {"mb_toon": "mb_toon_double", "mb_toon_transparent": "mb_toon_double_transparent"}


## PlayerRenderer.Start: skinData = DataManager.GetSkin(character, preferences.characterSkins[character]) [B]
## (Data.skin). Het personage in het menu (CharacterDisplay, zonder speler) staat er pas na SkinSelection.SetCharacter:
## daar de gesorteerde lijst [A].
func _skin_for(cdata: Dictionary) -> Dictionary:
	var e_char := str(cdata.get("eCharacter", ""))
	var saved: Variant = (Settings.config.get("preferences", {}) as Dictionary).get("characterSkins", {})
	var idx := int((saved as Dictionary).get(e_char, 0)) if saved is Dictionary else 0
	return Data.skin(e_char, idx, player == null)


## PlayerRenderer.SetSkin [B] (C/_global/PlayerRenderer.c): het origineel geeft de SkinnedMeshRenderer per
## skin-materiaal een kopie van m_player_preset (CreateMaterials) en zet daarop alleen textuur, kleur, emissie (kleur en
## map), _GoochDarkColor en _IndirectFade van de skin; bij _RenderFace Both (alleen de bladeren van Bush) ook beide
## kanten, alpha-clipping 0,8, outline HullClip en vertex-animatie (die laatste is niet nagebouwd). De namaak houdt het
## omgezette prefab-materiaal als basis (de preset als basis is bij de andere personages niet nagekeken [O]);
## alleen bij _RenderFace Both de preset, want daar zet SetSkin de soort zelf: zo krijgen de bladeren van Bush de zwarte
## rand van de preset, niet de groene van m_george_leaf_default, zoals in het origineel [M] beeld_fx_model. Eerder was
## de prefab-mesh van Bush (Sniperman @1530.obj) één vlak (mb_godot_export.py split_submeshes): bladeren en geweer
## kregen het FBX-materiaal zonder alpha-cutoff en kleur, zwart met witte vlekken.
func _set_skin(mi: MeshInstance3D, skin: Dictionary, prefab_mats: Array) -> void:
	var skin_mats: Array = skin.get("materials", [])
	var preset: Material = null
	for i in mini(skin_mats.size(), mi.mesh.get_surface_count()):
		var p := Data.asset(skin_mats[i])
		var src: Material = load(p) if p != "" and ResourceLoader.exists(p) else null
		if not (src is ShaderMaterial):
			continue
		var both := _render_face_both(src as ShaderMaterial)
		var base: Material = prefab_mats[i] if i < prefab_mats.size() and not both else null
		if base == null:
			if preset == null:
				var pp := Data.asset(PLAYER_MATERIAL_PRESET)
				preset = load(pp) if pp != "" and ResourceLoader.exists(pp) else null
			base = preset
		if base is ShaderMaterial:
			mi.set_surface_override_material(i, _skin_material(base, src, both))


## Alleen de skin wisselen, op hetzelfde model (afspraak C1; het menu: SkinSelection -> CharacterDisplay,
## A_ForceSkinDisplay [B]). index = de plek in dezelfde lijst als een run (Data.skin: de lijst van DataManager, die
## SkinSelection.SetCharacter in het personagemenu sorteert; preferences.characterSkins bewaart die plek). Eerst de
## prefab-materialen terug (een vlak dat de nieuwe skin niet zet, moet niet de vorige houden), dan SetSkin.
func apply_skin(index: int) -> void:
	if _cdata.has("mod_model"):
		_mod_apply_skin(Data.skin(str(_cdata.get("eCharacter", "")), index))   # eigen toevoeging (mods)
		return
	if _skinned == null or not is_instance_valid(_skinned) or _skinned.mesh == null:
		return
	for i in _skinned.mesh.get_surface_count():
		var base: Material = _skinned_mats[i] if i < _skinned_mats.size() else null
		_skinned.set_surface_override_material(i, base if base != null else _toon_from(_skinned.mesh.surface_get_material(i)))
	_set_skin(_skinned, Data.skin(str(_cdata.get("eCharacter", "")), index), _skinned_mats)


## PlayerRenderer.SetHat (afspraak C1): hat_name = EHat-naam ("Tophat") of de naam van de HatData ("TopHat"); "" of
## "None" = geen hoed. Het origineel zet eerst de lichaamsmesh terug op meshDefault [B]; de namaak wisselt hem nog niet
## naar Low/Lowest (zie player_hat.gd), dus hij staat altijd op de standaardmesh. (Een Mesh vasthouden in de renderer om
## hem later terug te zetten gaf headless bij het vrijgeven 'Parameter "material" is null': pas met Low/Lowest bouwen.)
func set_hat(hat_name: String) -> void:
	if model == null:
		return
	if hat == null:
		if hat_name == "" or hat_name == "None":
			return                  # nog geen hoed-object: niets te verbergen
		hat = PLAYER_HAT.new()
	hat.set_hat(self, hat_name)
	if not _mod.is_empty():
		_mod_hat_fit()                              # eigen toevoeging (mods): de hoed van Fox op deze kop


## PlayerRenderer.Start: SetHat(DataManager.GetHat(preferences.GetCharacterHat(eCharacter))) [B]. Via
## Settings.get_character_hat (afspraak C5); zonder die functie rechtstreeks uit config.preferences.characterHats.
## De waarde mag een EHat-naam, een EHat-getal of een HatData zijn.
func _apply_saved_hat() -> void:
	var e_char := str(_cdata.get("eCharacter", ""))
	var v: Variant = null
	if Settings.has_method("get_character_hat"):
		v = Settings.call("get_character_hat", e_char)
	else:
		var hats: Variant = (Settings.config.get("preferences", {}) as Dictionary).get("characterHats", {})
		v = (hats as Dictionary).get(e_char) if hats is Dictionary else null
	var hat_name := ""
	if v is Dictionary:
		hat_name = str((v as Dictionary).get("eHat", ""))
	elif v is int or v is float:
		hat_name = str(Data.enum_values("EHat").get(str(int(v)), ""))
	elif v != null:
		hat_name = str(v)
	set_hat(hat_name)


## _RenderFace 0 (Both): de omzetter geeft zo'n materiaal een dubbelzijdige shader (mb_toon_double*).
static func _render_face_both(m: ShaderMaterial) -> bool:
	return m.shader != null and m.shader.resource_path.get_file().contains("_double")


func _skin_material(base: ShaderMaterial, src: ShaderMaterial, both: bool) -> ShaderMaterial:
	var m := _copy_material(base)
	for k: String in SKIN_COPY:
		m.set_shader_parameter(k, src.get_shader_parameter(k))
	if both:
		var sn := m.shader.resource_path.get_file().get_basename() if m.shader else ""
		if DOUBLE_SHADER.has(sn):
			m.shader = load("res://shaders/%s.gdshader" % DOUBLE_SHADER[sn])
		m.set_shader_parameter("alpha_cutoff", SKIN_ALPHA_CUTOFF)
	# de outline-pass knipt met dezelfde _AlbedoMap (en bij Both alpha 0,8, HullClip) [B]
	if m.next_pass is ShaderMaterial:
		var o := _copy_material(m.next_pass as ShaderMaterial)
		o.set_shader_parameter("albedo_tex", m.get_shader_parameter("albedo_tex"))
		if both:
			o.set_shader_parameter("clip_space", true)
			o.set_shader_parameter("alpha_cutoff", SKIN_ALPHA_CUTOFF)
		m.next_pass = o
	return m


## Kopie met alle parameters. duplicate() laat een parameter vallen die in de .tres een geheel getal is bij een
## float-uniform: outline_size = 20 of 35 werd zo de standaard 50.
static func _copy_material(src: ShaderMaterial) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = src.shader
	m.render_priority = src.render_priority
	if src.shader:
		for u: Dictionary in src.shader.get_shader_uniform_list():
			var v: Variant = src.get_shader_parameter(str(u["name"]))
			if v != null:
				m.set_shader_parameter(str(u["name"]), v)
	m.next_pass = src.next_pass
	return m


## _prefab_info, uit _info_cache als dit prefab er net was (zie INFO_CACHE).
func _prefab_info(prefab_ref: String) -> Dictionary:
	for i in _info_cache.size():
		var e: Array = _info_cache[i]
		if e[0] == prefab_ref:
			_info_cache.remove_at(i)
			_info_cache.append(e)
			return e[1]
	var info := _prefab_info_load(prefab_ref)
	_info_cache.append([prefab_ref, info])
	if _info_cache.size() > INFO_CACHE:
		_info_cache.pop_front()
	return info


## Uit de omgezette prefab: per mesh-node (naam van de ouder, en "grootouder/ouder") het materiaal en of hij
## zichtbaar is, en de hoogte van Hips boven de prefab-root (voor de schaal).
func _prefab_info_load(prefab_ref: String) -> Dictionary:
	var info := {"meshes": {}, "paths": {}, "hips_y": 0.0}
	var p := Data.asset(prefab_ref)
	if p == "" or not ResourceLoader.exists(p):
		return info
	var root: Node = (load(p) as PackedScene).instantiate()
	for m in root.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = m
		var holder := mi.get_parent()
		var vis := true
		var n: Node = mi
		while n != null and n != root.get_parent():
			if n is Node3D and not (n as Node3D).visible:
				vis = false
			n = n.get_parent()
		var mats: Array = []
		if mi.mesh:
			for i in mi.mesh.get_surface_count():
				mats.append(mi.get_surface_override_material(i))
		var entry := {"visible": vis, "materials": mats}
		# Sir Oofie heeft twee mesh-nodes "Sword" (in de hand en een verborgen "Sword (1)"): de naam alleen is
		# niet uniek, daarom ook "ouder/naam" [B] D/_hierarchy/sharedassets1.assets/Knight.json
		var hname := str(holder.name)
		if not info["meshes"].has(hname) or vis:
			info["meshes"][hname] = entry
		var gp := holder.get_parent()
		if gp:
			info["paths"][str(gp.name) + "/" + hname] = entry
	# Hoogte van Hips boven de root, met alle ouders (Armature) erbij: bij Sir Oofie draait de Armature −90° om X
	# en staat Hips lokaal op y 0,024; zijn wereldhoogte is 1,853 (Fox: Armature = identiteit, 1,818). [B]
	var hips := root.find_child("Hips", true, false)
	if hips is Node3D:
		var xf := Transform3D.IDENTITY
		var h: Node = hips
		while h != null and h != root:
			if h is Node3D:
				xf = (h as Node3D).transform * xf
			h = h.get_parent()
		info["hips_y"] = xf.origin.y
	# PlayerRenderer.SetHat: de hoed hangt aan de eerste transform die "head" of "neck" heet (kleine letters), in de
	# volgorde van GetComponentsInChildren (diepte eerst, alleen actieve objecten) [B]: Fox, Calcium, Tony enz. de nek,
	# Sir Oofie, Ogre enz. het hoofd
	info["hat_bone"] = _first_head(root)
	root.free()
	return info


static func _first_head(n: Node) -> String:
	for c in n.get_children():
		if c is Node3D and not (c as Node3D).visible:
			continue
		var low := str(c.name).to_lower()
		if low == "head" or low == "neck":
			return str(c.name)
		var r := _first_head(c)
		if r != "":
			return r
	return ""


func _scale_from(info: Dictionary) -> float:
	var hy := float(info.get("hips_y", 0.0))
	var sk := model.find_children("*", "Skeleton3D", true, false)
	if hy > 0.0 and not sk.is_empty():
		var s: Skeleton3D = sk[0]
		var bi := s.find_bone("Hips")
		if bi >= 0:
			var gy := (s.transform * s.get_bone_global_rest(bi)).origin.y
			if gy > 1e-5:
				return hy / gy
	return 100.0       # [A] de FBX-bestanden staan in centimeters


## De prefab-gegevens van een FBX-mesh: eerst op "ouder/naam" (de ouder is het bot van een BoneAttachment3D,
## of de gewone ouder-node), dan op de naam alleen. De FBX-import zet een cijfer achter dubbele namen.
func _mesh_info(mi: MeshInstance3D, info: Dictionary) -> Dictionary:
	var n := str(mi.name)
	var stripped := n.rstrip("0123456789")
	var par := mi.get_parent()
	var pnames: Array[String] = []
	if par is BoneAttachment3D:
		pnames.append(str((par as BoneAttachment3D).bone_name))
	if par:
		pnames.append(str(par.name))
		pnames.append(str(par.name).rstrip("0123456789"))
	var paths: Dictionary = info["paths"]
	for pn in pnames:
		for nm in [n, stripped]:
			var k: String = pn + "/" + nm
			if paths.has(k):
				return paths[k]
	var ms: Dictionary = info["meshes"]
	if ms.has(n):
		return ms[n]
	if ms.has(stripped):
		return ms[stripped]
	return {}


## De clips (eigen kopie: de lengte en lus worden aangepast), daarna de controller van dit personage. Clip-lengte en
## lus komen uit de export (unity_animator.gd): de FBX zet elke clip op 6,417 s. [B]
func _prepare_animations() -> void:
	var lib_name := ""
	if not anim.has_animation_library(""):
		var libs := anim.get_animation_library_list()
		if libs.is_empty():
			return
		lib_name = libs[0]
	if not _mod.is_empty():
		# eigen toevoeging (mods): de bibliotheek van de vastgehouden glb-scène zelf, zonder kopie (die kostte ~6 ms per
		# keer [M]): unity_animator zet er alleen lengte en lus op, elke keer dezelfde (de mod-clips hebben geen Euler- of
		# SetActive-sporen in de export, clip_euler doet niets)
		if lib_name != "":
			var ml := anim.get_animation_library(lib_name)
			anim.remove_animation_library(lib_name)
			anim.add_animation_library("", ml)
	else:
		var lib: AnimationLibrary = anim.get_animation_library(lib_name).duplicate(true)
		anim.remove_animation_library(lib_name)
		anim.add_animation_library("", lib)
	var ctrl := _ctrl_override                     # eigen toevoeging (mods): de nagemaakte controller van het model
	if ctrl == "":
		var map: Variant = Data.load_json(CONTROLLERS, {})
		ctrl = str((map as Dictionary).get(_prefab_name, FALLBACK_CONTROLLER)) if map is Dictionary else FALLBACK_CONTROLLER
	animator = UNITY_ANIMATOR.new()
	if not animator.setup(anim, ctrl):
		push_warning("PlayerRenderer: controller %s niet geladen" % ctrl)
		animator = null
		var names := anim.get_animation_list()
		if not names.is_empty():
			anim.play(names[0])
		return
	# het zwaard (de bijl, het schild) om op te glijden: de node uit clip_euler.fix_active schakelt via de clip, de
	# meshes eronder zijn dus zichtbaar. In het prefab stond de mesh onder 'Sword (1)' alleen uit omdat de ouder uit
	# stond [B] data/_hierarchy Knight.json; eerder bleef hij altijd verborgen en gleed Sir Oofie op het handzwaard.
	for e: Array in animator.active_nodes:
		for m in (e[0] as Node).find_children("*", "MeshInstance3D", true, false):
			(m as MeshInstance3D).visible = true


func force_rotation(dir: Vector3) -> void:
	if dir.length_squared() < 1e-6:
		return
	_last_valid_move_dir = dir.normalized()
	global_basis = UnityConv.looking_at(_last_valid_move_dir, Vector3.UP, true)


## PlayerRenderer.Update (per beeld). [B]
func _process(delta: float) -> void:
	if PERF_LOG.sys_on:                      # [perf sys] meetpunt (24-10): speler tekenen en animeren per beeld
		var pk := PERF_LOG.sys_in(PERF_LOG.S_PL)
		_render_update(delta)
		PERF_LOG.sys_out(pk)
	else:
		_render_update(delta)


func _render_update(delta: float) -> void:
	if player == null:
		return
	if _flashing and _reset_material_time <= MyTime.time:
		reset_material()
	global_position = player.render_feet_position()
	var wish: Vector3 = player.get_wish_dir()
	var has_input: bool = player.x_in != 0.0 or player.y_in != 0.0
	if _forced_moving:
		pass                                   # ForceMoving: de animator-bool blijft staan [B]
	elif has_input or player.is_wall_climbing():
		moving = true
		_set_moving_param(true)
	elif moving:
		_stopped_moving_at = MyTime.time
		moving = false
	elif _stopped_moving_at + MOVING_TO_IDLE_TIMEOUT <= MyTime.time:
		_set_moving_param(false)
	if wish.length_squared() >= 1e-10:
		_last_valid_move_dir = wish
	var up := Vector3.UP
	var smoothing := 1.0
	if player.is_grinding():
		up = player.rail.up_at(player.progress)
		_last_valid_move_dir = (player.rail.tangent_at(player.progress) * player.rail_direction).normalized()
		_gr_wait = 0
	elif player.is_wall_climbing():
		up = (player.wall_normal + Vector3.UP).normalized()
		_gr_wait = 0
	else:
		if _gr_wait > 0:
			_gr_wait -= 1                              # LOW_END: de uitkomst van de vorige straal
		else:
			_ground_probe()
		up = _gr_up
		smoothing = _gr_smooth
	_smoothed_normal = _smoothed_normal.lerp(up, clampf(delta * NORMAL_SMOOTHING * smoothing, 0.0, 1.0))
	var n := _smoothed_normal
	var f := _last_valid_move_dir
	if n.length_squared() >= 1e-12:
		f = f - n * (f.dot(n) / n.length_squared())          # ProjectOnPlane
	if f.length_squared() >= 1e-10 and n.length_squared() > 1e-8 and absf(f.normalized().dot(n.normalized())) < 0.999:
		global_basis = Basis.looking_at(f.normalized(), n.normalized(), true)
	# animator-bools [B]
	var grounded_p: bool = player.is_touching_ground() or player.is_wall_climbing()
	var jumping_p: bool = player.reset_jump_counter < 4
	var grinding_p: bool = player.is_grinding()
	if not grinding_p and player.crouch_state != 0:
		grinding_p = player.jumped_time + player.JUMP_ANIM_COOLDOWN_SLIDE < MyTime.time and player.reset_jump_counter > 3
	_animator(delta, grounded_p, jumping_p, grinding_p)
	# Update en LateUpdate van de eigen scripts: na PlayerRenderer.Update en de animator [B]
	if _hover:
		_hover_update()
		_hover_late_update()
	elif _mod_look != "":
		_mod_look_update()                         # eigen toevoeging (mods)
	if _blood_mage:
		_blood_mage_update()
	_pause_loops()


var _moving_param := false
var _forced_moving := false
# I1 (24-10, Switch-test 5): de grondstraal van _render_update. Het vraag-object is dat van de speler (player._ground_ray: dezelfde
# laag en uitsluiting, hergebruikt; was: elk beeld PhysicsRayQueryParameters3D.create met een nieuwe uitsluitlijst). ALLEEN LOW_END
# (Quality "player_ray_every" 3, EIGEN KEUZE [A]): de straal om het 3e beeld; de uitkomst (_gr_up, _gr_smooth) geldt tussendoor, de
# bijsturing van _smoothed_normal loopt elk beeld door. Op de pc elk beeld, gelijk aan eerst.
var _gr_wait := 0                      # beelden dat de vorige uitkomst nog geldt (0 = nu een nieuwe straal)
var _gr_up := Vector3.UP
var _gr_smooth := 1.0


func _set_moving_param(b: bool) -> void:
	_moving_param = b


## Update: Raycast 51 omlaag vanaf de voeten + 1 op de grondlaag [B]; geeft de normaal (up) en de bijsturing (smoothing) van
## _render_update in _gr_up en _gr_smooth. Een treffer met tag CameraIgnore telt niet.
func _ground_probe() -> void:
	_gr_wait = maxi(int(QUALITY.value("player_ray_every", 1)) - 1, 0)
	var from := global_position + Vector3.UP
	var hit := get_world_3d().direct_space_state.intersect_ray(player._ground_ray(from, from + Vector3.DOWN * GROUND_RAY))
	_gr_up = Vector3.UP
	_gr_smooth = 1.0
	if not hit.is_empty() and player._tag_of(hit.get("collider")) != 20004:   # CameraIgnore
		_gr_up = hit["normal"]
		var dist: float = from.distance_to(hit["position"])
		_gr_smooth = 1.0 - clampf((dist - 1.0) / 3.0, 0.0, 1.0) * 0.95


## PlayerRenderer.ForceMoving(b): animator.SetBool("moving", b) [B]; het aankomst-portaal (scripts/map/spawn_portal.gd)
## laat de speler zo lopen terwijl hij door het portaal komt, zonder invoer.
func force_moving(b: bool) -> void:
	_forced_moving = b
	moving = b
	_set_moving_param(b)
	if not b:
		_stopped_moving_at = MyTime.time


## De bools van PlayerRenderer.Update naar de animator, dan de animator-stap en de voetstappen. [B]
func _animator(delta: float, grounded_p: bool, jumping_p: bool, grinding_p: bool) -> void:
	if animator == null or not _anim_enabled:
		return
	animator.set_bool("moving", _moving_param)
	animator.set_bool("grounded", grounded_p)
	animator.set_bool("jumping", jumping_p)
	animator.set_bool("grinding", grinding_p)
	if _flip_fox:
		_flip_fox_update()                     # Update: vóór de Animator-stap, dus de state van het vorige beeld [B]
	animator.update(delta)
	_footsteps()


## AnimationFootstepFx: de events LeftFoot/RightFoot in de clip van de huidige state (uit de export). [B]
func _footsteps() -> void:
	var sname: String = animator.state_name()
	var n: float = animator.normalized_time()
	if sname != _foot_state:
		# de state wisselde in deze update (overgang van 0 s): Unity vuurt de events van de oude state nog af tot waar
		# hij in dit beeld kwam. Eerder viel zo de laatste stap bij het uitlopen van het portaal weg (ForceMoving(false)
		# precies op een stap: origineel 3 voetstappen, namaak 2) [M] geluid_wapen
		if animator.frame_src >= 0 and animator.state_name_of(animator.frame_src) == _foot_state:
			_fire_events(animator.state_events_of(animator.frame_src), animator.state_clip_of(animator.frame_src),
					_last_foot_norm, animator.frame_src_norm)
		_foot_state = sname
		# een directe overgang (duur 0): Unity vuurt de events van de nieuwe state vanaf zijn begin, ook een event precies
		# op dat begin (Athena Running: RightFoot op 0,0 bij het uitlopen van het portaal; origineel 3 stappen en
		# stofwolkjes, namaak 2) [M] fx_wapen Athena
		if animator.entry_norm >= 0.0:
			_fire_events(animator.state_events(), animator.state_clip(), animator.entry_norm - 0.000001, n)
		_last_foot_norm = n
		return
	_fire_events(animator.state_events(), animator.state_clip(), _last_foot_norm, n)
	_last_foot_norm = n


## De deeltjessystemen in het personage-prefab zelf [B]: George (Bush) FallingLeaves, HoverGuy (Tony) de straalmotoren van
## het hoverboard, CorruptedKnight (Sir Chadwell) de paarse vlam op het hoofd (play_on_awake: altijd aan), en Calcium
## SkateKickFx (AnimationEffect.PlayEffect, zie _play_anim_effect). Elk top-systeem als eigen effect ("<prefab>|<naam>")
## aan de node met dezelfde naam in het FBX-model, die met zijn bot meebeweegt; schaal 1 / _model_scale, want het model
## staat in centimeters (in het origineel lossyScale 1). Klanken van het prefab speelt player_sfx.gd, hier stil.
## Eerder ontbraken ze: het effect-log (log_fx) zag ze in het origineel bij die vier personages, in de namaak nooit
## [M] fx_wapen.
func _attach_model_fx(prefab_ref: String) -> void:
	_anim_fx_nodes = []
	_anim_fx_inst = {}
	_model_fx_key = prefab_ref
	if model == null or prefab_ref == "" or not UnityFx.has_fx(prefab_ref) or not is_inside_tree():
		return
	var d: Variant = Data.json_copy(UnityFx.path_of(prefab_ref).get_slice("|", 0))
	if not (d is Dictionary) or not (d as Dictionary).has("root"):
		return
	var tops: Array = []
	_top_systems((d as Dictionary)["root"], tops, true)
	for n: Dictionary in tops:
		var nm := str(n.get("name", ""))
		if not bool((n["ps"] as Dictionary).get("play_on_awake", false)):
			_anim_fx_nodes.append(nm)        # door code gestart (AnimationEffect.particles, in volgorde) [A]
			continue
		var at := model.find_child(nm, true, false) as Node3D
		if at != null:
			UnityFx.attach(prefab_ref + "|" + nm, at, {"scale": _fx_scale_at(at), "silent": true})


## Lokale schaal voor een effect aan node `at` zodat het in de wereld de schaal van de renderer heeft (in het origineel
## lossyScale 1 onder de speler): de nodes in het FBX-model hebben verschillende schalen (centimeters, eigen schaal).
func _fx_scale_at(at: Node3D) -> float:
	var g := at.global_basis.get_scale().x
	return global_basis.get_scale().x / g if absf(g) > 1e-6 else 1.0


## De systemen zonder systeem erboven (kind-systemen spelen met hun ouder mee), niet de wortel zelf.
static func _top_systems(n: Dictionary, out: Array, is_root: bool) -> void:
	if n.has("ps") and not is_root:
		if bool(n.get("active", true)):
			out.append(n)
		return
	for c in n.get("children", []):
		if c is Dictionary:
			_top_systems(c, out, false)


## AnimationEffect.PlayEffect(index): particles[index].Play() [B]; speelt hij nog, dan doet Play niets. Calcium: event
## PlayEffect in A_Push op 0,4 s, SkateKickFx (stof en gruis bij elke afzet).
func _play_anim_effect(index: int) -> void:
	if index < 0 or index >= _anim_fx_nodes.size() or model == null:
		return
	var nm: String = _anim_fx_nodes[index]
	var cur: Variant = _anim_fx_inst.get(nm)
	if cur != null and is_instance_valid(cur) and bool(cur.get("active")):
		return
	var at := model.find_child(nm, true, false) as Node3D
	if at == null:
		return
	var sc := global_basis.get_scale().x
	_anim_fx_inst[nm] = UnityFx.spawn(_model_fx_key + "|" + nm, Transform3D(at.global_basis.orthonormalized(), at.global_position),
			at, {"scale": sc, "silent": true})


## AnimationFootstepFx.Spawn [B]: FootstepFx uit footstepPool (OnEnable: ps.Play met kinderen) op de plek van het voet-bot,
## draaiing LookRotation(-forward). De klank speelt player_sfx.footstep() apart. Eerder alleen de klank: het effect-log
## (log_fx) zag in het origineel een stofwolkje bij elke stap en in de namaak geen [M] fx_wapen.
func _footstep_fx(fn: String) -> void:
	if model == null or not _foot_bones.has(fn) or not UnityFx.has_fx(FOOTSTEP_FX):
		return
	if _foot_skel == null or not is_instance_valid(_foot_skel):
		var sk := model.find_children("*", "Skeleton3D", true, false)
		_foot_skel = sk[0] if not sk.is_empty() else null
	if _foot_skel == null:
		return
	var bi := _foot_skel.find_bone(str(_foot_bones[fn]))
	if bi < 0:
		return
	var at: Vector3 = (_foot_skel.global_transform * _foot_skel.get_bone_global_pose(bi)).origin
	var f: Vector3 = model.global_basis.z.normalized()
	var b := Basis.looking_at(f) if f.length_squared() > 1e-6 and absf(f.y) < 0.999 else Basis.IDENTITY
	UnityFx.spawn(FOOTSTEP_FX, Transform3D(b, at), null, {"silent": true})


## De events LeftFoot/RightFoot, PlayAudio en Kick die in (van, tot] vallen (genormaliseerd, over lussen heen).
func _fire_events(events: Array, clip: String, from_n: float, to_n: float) -> void:
	var len := 0.0
	if anim and anim.has_animation(clip):
		len = anim.get_animation(clip).length
	if len <= 0.0 or to_n <= from_n or player.sfx == null:
		return
	for e: Array in events:
		var fn := str(e[0])
		var foot := (_foot_fx1 and (fn == "LeftFoot" or fn == "RightFoot")) or (_foot_fx2 and (fn == "LeftFoot2" or fn == "RightFoot2"))
		if not (foot or fn == "PlayAudio" or fn == "Kick" or fn == "PlayEffect"):
			continue
		var f: float = float(e[1]) / len
		# een event valt in (vorige, nu] in een van de lussen daartussen
		if not (floorf(to_n - f) > floorf(from_n - f)):
			continue
		if foot and player.sfx.has_method("footstep"):
			_footstep_fx(fn)
			player.sfx.footstep()
		elif fn == "PlayAudio" and player.sfx.has_method("animation_audio"):
			player.sfx.animation_audio(int(e[2]) if e.size() > 2 else 0)     # AnimationEffect.PlayAudio(index) [B]
		elif fn == "PlayEffect":
			_play_anim_effect(int(e[2]) if e.size() > 2 else 0)               # AnimationEffect.PlayEffect(index) [B]
		elif fn == "Kick" and player.sfx.has_method("skate_kick"):
			player.sfx.skate_kick()                                             # SkatingAnimations.Kick [B]


## SkatingAnimations.FixedUpdate (alleen Calcium: de controller heeft kicking en idle). [B]
## kicking: gemiddelde snelheidswinst over 10 ticks > 0,06; of bergop (grondhelling > 5°, raak binnen 1,5 m onder
## de voeten + 1) met vy > 1; of gemiddelde draaiing > 2° per tick; of de trap-timer (0,5-1,5 s) met invoer.
## idle: geen invoer en snelheid < 1.
func _physics_process(_delta: float) -> void:
	if _hover and player != null and not MyTime.paused:
		_hover_fixed()
	if animator == null or not animator.has_param("kicking") or player == null or MyTime.paused:
		return
	var v: Vector3 = player.velocity
	var speed := v.length()
	_sk_speed_q.append(speed - _sk_prev_speed)
	if _sk_speed_q.size() > SK_AVERAGE_FRAMES:
		_sk_speed_q.pop_front()
	var avg := 0.0
	for x in _sk_speed_q:
		avg += x
	avg /= _sk_speed_q.size()
	var kicking := avg > SK_SPEED_CHANGE
	if avg > -0.02:
		var from := global_position + Vector3.UP
		var hit := get_world_3d().direct_space_state.intersect_ray(player._ground_ray(from, from + Vector3.DOWN * 1.5))
		if not hit.is_empty() and rad_to_deg(Vector3.UP.angle_to(hit["normal"])) > 5.0:
			kicking = kicking or v.y > 1.0
	_sk_prev_speed = speed
	var fwd := global_basis.z
	_sk_rot_q.append(rad_to_deg(_sk_prev_fwd.angle_to(fwd)) if _sk_prev_fwd != Vector3.ZERO else 0.0)
	if _sk_rot_q.size() > SK_AVERAGE_FRAMES:
		_sk_rot_q.pop_front()
	var rot := 0.0
	for x in _sk_rot_q:
		rot += x
	if rot / _sk_rot_q.size() > SK_ROTATION_CHANGE:
		kicking = true
	_sk_prev_fwd = fwd
	var wish: Vector3 = player.get_wish_dir()
	var has_wish := wish.length_squared() >= 1e-10
	if _sk_next_kick <= MyTime.time and has_wish:
		kicking = true
		_sk_next_kick = MyTime.time + randf_range(SK_KICK_MIN, SK_KICK_MAX)
	animator.set_bool("idle", not has_wish and speed < SK_IDLE_THRESHOLD)
	animator.set_bool("kicking", kicking)


## HoverAnimations.Update (HoverGuy) [B]: de toon van de zweef-lus gaat met clamp01(2·dt) naar 1 + 6·clamp01(v_xz / 60),
## plus de zaagtand; de draai-lus gaat met clamp01(7·dt) naar 0,09 in de lucht (niet gehurkt), anders naar 0.
func _hover_update() -> void:
	var dt := MyTime.delta
	var s := clampf(player.get_speed_horizontal() / 60.0, 0.0, 1.0)
	_hv_pitch = lerpf(_hv_pitch, 1.0 + s * 6.0, clampf(dt * 2.0, 0.0, 1.0))
	if _hv_loop:
		_hv_loop.pitch_scale = maxf(_hv_pitch + _wobble(), 0.01)
	var target := HV_SPIN_AIR_VOLUME if not player.grounded and player.crouch_state == 0 else 0.0
	_hv_spin_volume = lerpf(_hv_spin_volume, target, clampf(dt * 7.0, 0.0, 1.0))
	_set_volume(_hv_spin, _hv_spin_volume)


## HoverAnimations.LateUpdate [B]: het model staat op defaultPos + omhoog · (sin(time · 5) · 0,5 + 0,5) · 0,5 − omhoog ·
## currentLandingOffset; landingOffset zakt met clamp01(5·dt) naar 0, currentLandingOffset volgt met clamp01(8·dt).
## Overhellen: x van de snelheidsrichting in het model · 35° · clamp01(|v| / 16), met clamp01(3·dt), om de voorwaartse
## as. Unity-x (rechts) is in het model −x, en een Unity-hoek om z is hier −z (het model kijkt naar +Z) [A].
func _hover_late_update() -> void:
	var dt := MyTime.delta
	var hover := (sin(MyTime.time * HV_SIN_SPEED) * 0.5 + 0.5) * HV_HEIGHT
	model.position = _hv_default_pos + Vector3.UP * (hover - _hv_cur_landing_offset)
	_hv_landing_offset = lerpf(_hv_landing_offset, 0.0, clampf(dt * HV_LANDING_RESET_SPEED, 0.0, 1.0))
	_hv_cur_landing_offset = lerpf(_hv_cur_landing_offset, _hv_landing_offset, clampf(dt * HV_LANDING_SPEED, 0.0, 1.0))
	var v: Vector3 = player.velocity
	var mag := v.length()
	var target := 0.0
	if mag >= 0.01:
		var local := model.global_basis.orthonormalized().inverse() * (v / mag)
		target = -local.x * HV_MAX_LEAN_ANGLE * clampf(mag / HV_MAX_SPEED_FOR_LEAN, 0.0, 1.0)
	_hv_lean = lerpf(_hv_lean, target, clampf(dt * HV_LEAN_SPEED, 0.0, 1.0))
	model.rotation = _hv_default_rot + Vector3(0.0, 0.0, -deg_to_rad(_hv_lean))


## HoverAnimations.FixedUpdate [B]: verandert vy in één tick meer dan 4 (landen, maar ook afzetten), dan hooguit elke
## 0,25 s: bij een stijging t = clamp01((Δvy − 4) / 16), landingOffset = lerp(1; 2,3; t), de toon zakt max(t / 2; 0,2).
func _hover_fixed() -> void:
	var vy: float = player.velocity.y
	var dv := vy - _hv_last_vel_y
	if (dv > HV_MIN_LANDING_SPEED or dv < -HV_MIN_LANDING_SPEED) and _hv_next_landing_ready <= MyTime.time:
		_hv_next_landing_ready = MyTime.time + HV_LANDING_INTERVAL
		if dv >= HV_MIN_LANDING_SPEED:
			var t := clampf((dv - HV_MIN_LANDING_SPEED) / (HV_MAX_LANDING_SPEED - HV_MIN_LANDING_SPEED), 0.0, 1.0)
			_hv_landing_offset = lerpf(HV_MIN_LANDING_OFFSET, HV_MAX_LANDING_OFFSET, t)
			_hv_pitch -= maxf(t * 0.5, 0.2)
	_hv_last_vel_y = vy


## BloodMageAnimations.Update (BloodMage) [B]: s = clamp01(v_xz / 50); de toon gaat met clamp01(2·dt) naar 1 + 0,05·s,
## het volume is (1 + zaagtand) · (0,3 + 0,7·s) · 0,4.
func _blood_mage_update() -> void:
	var s := clampf(player.get_speed_horizontal() / 50.0, 0.0, 1.0)
	_bm_pitch = lerpf(_bm_pitch, 1.0 + s * 0.05, clampf(MyTime.delta * 2.0, 0.0, 1.0))
	if _bm_loop:
		_bm_loop.pitch_scale = maxf(_bm_pitch, 0.01)
		_set_volume(_bm_loop, (_wobble() + 1.0) * (s * 0.7 + 0.3) * BM_LOOP_VOLUME)


## Zaagtand van beide zweef-lussen: 0,15 − |Repeat(time · 0,6; 0,3) − 0,15|, dus 0 → 0,15 → 0 in 0,5 s. [B]
static func _wobble() -> float:
	var t := MyTime.time * 0.6
	var r := clampf(t - floorf(t / 0.3) * 0.3, 0.0, 0.3)
	return 0.15 - absf(r - 0.15)


## FlipAnimationFox.Update (Fox) [B]: in de state "Jump" telt elke nieuwe sprong mee (ook een herstart: lagere
## genormaliseerde tijd dan het vorige beeld); oneven: gewoon, even: Armature gespiegeld (−1; 1; 1) met BookFlipped en
## StaffFlipped (de schaal staat als constante in de machinecode van OnJumpAnimationStart). Uit "Jump": weer gewoon.
func _flip_fox_update() -> void:
	if animator.state_name() != "Jump":
		if _flip_jumping:
			_flip_jumping = false
			_flip_set(false)
		return
	var t: float = animator.normalized_time()
	if not _flip_jumping:
		_flip_jumping = true
		_flip_start()
	elif t < _flip_last_time:
		_flip_set(false)
		_flip_start()
	_flip_last_time = t


func _flip_start() -> void:
	_flip_count += 1
	_flip_set(_flip_count % 2 == 0)


## FlipHandhelds en de schaal van flipTransform. [B]
func _flip_set(flip: bool) -> void:
	if _flip_skel and _flip_bone >= 0:
		_flip_skel.set_bone_pose_scale(_flip_bone, Vector3(-1.0, 1.0, 1.0) if flip else Vector3.ONE)
	for d in _flip_default:
		d.visible = not flip
	for f in _flip_flipped:
		f.visible = flip


## PlayerRenderer.OnDamage: 0,15 s het rode flitsmateriaal. Loopt de flits al, dan niets (ook geen schild-check);
## anders eerst shieldActive (schildrand), dan de flits. [B]
func _on_damage(_dc: Dictionary, _shield_hit: bool) -> void:
	if _flashing:
		return
	if outline:
		outline.on_damage()
	if _flash_mat == null:
		return
	_flashing = true
	_reset_material_time = MyTime.time + DAMAGE_FLASH_TIME
	if outline:
		outline.flash_begin()
	for mi in meshes:
		if is_instance_valid(mi):
			mi.material_override = _flash_mat


func reset_material() -> void:
	_flashing = false
	for mi in meshes:
		if is_instance_valid(mi):
			mi.material_override = null
	if outline:
		outline.flash_end()


## PlayerRenderer.OnDeath: animator uit (pose blijft staan). [B]
func on_death() -> void:
	_anim_enabled = false
	if animator:
		animator.enabled = false
	if anim:
		anim.pause()
