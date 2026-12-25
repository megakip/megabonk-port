extends Node3D
## De 3D-wereld achter het hoofdmenu (scène MainMenu, level1): het kamp met terrein, bomen, fakkel, kist, schrijn en
## de Ents (Background), het licht voor het personage (CharacterDisplayLight) en de camera.
## Gemeten in het origineel (re/meter, scenario beeld_menu, shot_debug) [M]:
##   Main Camera: FOV 49,1, Unity-positie (241,99; 16,94; 5,99), euler (349,09; 0,07; 0), near 0,3, far 1000, Skybox
##   BackgroundLight: directioneel, kleur (1; 0,957; 0,839), sterkte 1, euler (47,4; 335,7; 180), geen schaduw
##     (QualitySettings.shadowDistance 0)
##   Mist ExponentialSquared, kleur (0; 0,482; 0,616), dichtheid 0,007; omgevingslicht Flat 0,745
##   Lucht: Skybox_Forest1 met dezelfde mist als StageForest1, dus de gemeten cubemap van die stage (scenario lucht)
## Scherptediepte (PostProcess DepthOfField, D/DepthOfField/DepthOfField.json): focus 10,71 m, diafragma 0,1,
## brandpuntsafstand 15 mm: alles buiten ongeveer 8-14 m is erg wazig [A] (benaderd met CameraAttributesPractical).
## Het menumodel: skin en hoed uit de voorkeur (Settings.get_character_hat, PlayerRenderer.apply_skin/set_hat van de
## speler-groep, met has_method-bewaking); draaien zoals CharacterSpin [B] (add_spin: slepen en de pad, zie
## character_select.gd). hold_render: de wereld niet tekenen zolang het scherm zwart is (main_menu.gd, terug uit een run).

const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const PREFABS := ["Background", "CharacterDisplayLight"]
const PLAYER_RENDERER := preload("res://scripts/player/player_renderer.gd")
# MenuCamera (level1#7632): Update schuift de camera met lerp/slerp(min(1, dt x 1,5)) naar defaultTransform of
# characterSelectionTransform (CameraPositions/Default en /CharacterSelection; de ouder staat op y 12,958) [B]
const CAM_CHAR_POS_UNITY := Vector3(241.399994, 20.958315, 31.459999)
const CAM_CHAR_EULER_UNITY := Vector3(4.481, 0.0, 0.0)          # 2 x asin(0,039098)
const CAM_SPEED := 1.5
const CAM_POS_UNITY := Vector3(241.99, 16.94, 5.99)
const CAM_EULER_UNITY := Vector3(349.09, 0.07, 359.99)
const CAM_FOV := 49.1
const LIGHT_EULER_UNITY := Vector3(47.4, 335.7, 180.0)
const LIGHT_COLOR := Color(1.0, 0.957, 0.839)
const FOG_COLOR := Color(0.0, 0.482, 0.616)
const FOG_DENSITY := 0.007
const AMBIENT := Color(0.745, 0.745, 0.745)
# Scherptediepte: PPv2 rekent de onscherpte in delen van de schermhoogte (CoC x schermhoogte), dus op elke resolutie
# even wazig [B] PPv2 DepthOfField. Godot rekent dof_blur_amount in pixels van het 3D-beeld: op 1280 x 720 was het
# 1,5 x en op de Switch (3D op 75 % = 540 hoog) 2 x zo wazig als op 1920 x 1080 [M] (Switch-test 1.7). Daarom
# sterkte x 3D-hoogte / 1080; 0,4 is op het oog gelijk gemaakt op 1920 x 1080 (run_namaak, menu_hoofd.png) [M].
const DOF_AMOUNT := 0.4
const DOF_REF_HEIGHT := 1080.0
const QUALITY := preload("res://scripts/core/quality.gd")
# CharacterSpin [B]: totalSpin begrensd op +-600; uitlopen met clamp(|spin| x 4; 40; 1500) graden per seconde
const SPIN_MAX := 600.0
const SPIN_RATE := 4.0
const SPIN_MIN_SPEED := 40.0
const SPIN_MAX_SPEED := 1500.0
# Wisselen van personage, eigen optimalisatie (megakip: alles optimaliseren) [A]: een nieuw menumodel kost pc 18-26 ms
# (warm; Bush ~45 ms) [M], de Switch een veelvoud. (1) Modellen die er al waren blijven verborgen en stil
# (PROCESS_MODE_DISABLED) onder CharacterDisplay2 staan, de langst niet gebruikte eerst weg (LRU): terug naar zo'n
# personage kost dan ~1,2 ms in plaats van ~20 ms (pc, headless, 4 personages, beste van 3 om en om [M]). Per model ~24
# nodes en ~1,3 MB [M]; een stilstaand model kost per beeld niets [M]. Terug in beeld begint de idle opnieuw (seek 0),
# gedraaid naar de camera, met zijn skin en de hoed uit de voorkeur: hetzelfde beeld als een nieuw model. Pc 4 modellen
# (MODEL_CACHE_PC), LOW_END 24 (alle vrije personages). (2) Alleen LOW_END, minder getrouw: een nieuw model pas een beeld
# later, en niet zolang een richting (D-pad, stick, pijltjes) ingedrukt is: bladeren met de herhaling (elke 1/16 s,
# pad_ui_actions.gd) bouwt dan niet elk tussenliggend model, alleen dat waar je stopt (of na MODEL_HOLD_MAX_S stilstaan,
# bv. vasthouden aan de rand). De pc bouwt een nieuw model meteen, zoals het origineel.
const MODEL_CACHE_LOW := 24
const MODEL_CACHE_PC := 4
const MODEL_SETTLE_LOW := 1
const MODEL_HOLD_MAX_S := 0.35
const UI_DIRS: Array[StringName] = [&"ui_up", &"ui_down", &"ui_left", &"ui_right"]

var camera: Camera3D
var _dof: CameraAttributesPractical
var _cam_main := Transform3D.IDENTITY
var _cam_char := Transform3D.IDENTITY
var _cam_target := Transform3D.IDENTITY
var _display: Node3D                  # CharacterDisplay2: hier staat het gekozen personage (CharacterDisplay)
var _model: Node3D
var _model_char := ""
var _spin := 0.0                      # CharacterSpin.totalSpin (graden, Unity-richting)
var skin_shown := -1                  # laatst getoonde skin-index (show_skin), -1 = de voorkeur van show_character
var _skin_on := -1                    # skin-index die nu op het model staat (show_character: de voorkeur; show_skin)
var _held := false                    # hold_render(true): 3D uit
var model_cache := -1                 # hoeveel modellen bewaard blijven; -1 = de stand (LOW_END MODEL_CACHE_LOW, pc 0)
var model_settle := -1                # beelden stil voor een nieuw model; -1 = de stand (LOW_END MODEL_SETTLE_LOW, pc 0)
var _parked: Dictionary = {}          # personage -> {"node", "skin", "hat", "key"}: verborgen modellen (model_cache)
var _parked_order: Array = []         # personages, het langst niet gebruikt eerst
var _pending := ""                    # dit personage komt als de selectie stilstaat (model_settle)
var _pending_wait := 0
var _pending_us := 0                  # wanneer _pending gevraagd werd (echte tijd)
var _pending_skin := -1               # skin die show_skin vroeg terwijl het model nog moest komen
var _pending_hat: Variant = null      # idem voor show_hat
var models_built := 0                 # tests: aantal gebouwde menumodellen


func _ready() -> void:
	for n in PREFABS:
		var ps := load("res://assets/mb/prefabs/level1/%s.tscn" % n) as PackedScene
		if ps == null:
			push_warning("menu_world: geen prefab %s" % n)
			continue
		var inst := ps.instantiate()
		if inst is Node3D and inst.has_meta("mb_root_transform"):
			(inst as Node3D).transform = inst.get_meta("mb_root_transform")
		add_child(inst)
		# geluid van de scène (Background/General/Torch/FireTorchYellow: retro_fire_big_loop 1,0, 3D, log min 1) [B]
		if inst is Node3D:
			PREFAB_AUDIO.attach_scene("level1", inst)
	# camera
	camera = Camera3D.new()
	camera.fov = CAM_FOV
	camera.near = 0.3
	camera.far = 1000.0
	add_child(camera)
	var pos := Vector3(-CAM_POS_UNITY.x, CAM_POS_UNITY.y, CAM_POS_UNITY.z)        # Unity -> Godot: x gespiegeld
	camera.global_position = pos
	camera.look_at(pos + UnityConv.euler_forward(CAM_EULER_UNITY), Vector3.UP)
	camera.current = true
	_cam_main = camera.global_transform
	var cpos := Vector3(-CAM_CHAR_POS_UNITY.x, CAM_CHAR_POS_UNITY.y, CAM_CHAR_POS_UNITY.z)
	_cam_char = Transform3D(Basis.looking_at(UnityConv.euler_forward(CAM_CHAR_EULER_UNITY), Vector3.UP), cpos)
	_cam_target = _cam_main
	_display = find_child("CharacterDisplay2", true, false) as Node3D
	var attrs := CameraAttributesPractical.new()
	attrs.dof_blur_far_enabled = true
	# PPv2 DepthOfField: CoC ~ (d - 10,71) / d (focus 10,71 m): bij 13 m (het personage) klein, bij 20 m (de magnetron)
	# 2,6 x zo groot, ver weg nog 2 x zo groot [B]. Godot loopt lineair op: vanaf 10,71 m over 18 m (ver) en over 6 m
	# (dichtbij); sterkte op het oog gelijk gemaakt met menu_hoofd.png en menu_personage.png [M]
	attrs.dof_blur_far_distance = 10.71
	attrs.dof_blur_far_transition = 18.0
	attrs.dof_blur_near_enabled = true
	attrs.dof_blur_near_distance = 10.71
	attrs.dof_blur_near_transition = 6.0
	attrs.dof_blur_amount = DOF_AMOUNT
	camera.attributes = attrs
	_dof = attrs
	_fit_dof()
	# licht
	var sun := DirectionalLight3D.new()
	sun.light_color = LIGHT_COLOR
	sun.light_energy = 1.0
	sun.shadow_enabled = false
	add_child(sun)
	var d := UnityConv.euler_forward(LIGHT_EULER_UNITY)
	sun.look_at(sun.global_position + d, Vector3.UP if absf(d.y) < 0.99 else Vector3.FORWARD)
	UnityConv.set_light(d, LIGHT_COLOR, 1.0, AMBIENT)
	# omgeving en mist (de mist zit in de toon-shaders: globale parameters, zoals in stage.gd)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = FOG_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = AMBIENT
	env.ambient_light_energy = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	UnityConv.apply_sky(env, "StageForest1")
	UnityConv.apply_post(env)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	RenderingServer.global_shader_parameter_set("mb_fog_color", FOG_COLOR)
	RenderingServer.global_shader_parameter_set("mb_fog_density", FOG_DENSITY)



## Camera naar het hoofdmenu ("main") of naar het personage ("char"/"map"; MenuCamera.GoToMain / GoToCharacters).
func go_to(which: String) -> void:
	_cam_target = _cam_main if which == "main" else _cam_char


## Het gekozen personage in 3D op CharacterDisplay2 (PlayerRenderer met het model van CharacterData.prefab, idle).
## LOW_END: uit de bewaarde modellen, of pas als de selectie stilstaat (zie MODEL_CACHE_LOW).
func show_character(char_name: String) -> void:
	if _display == null:
		return
	if char_name == _model_char:
		_cancel_pending()                 # terug naar wat er al staat: niets bouwen
		return
	if _parked.has(char_name):
		if str((_parked[char_name] as Dictionary).get("key", "")) == _model_key(Data.so("CharacterData", char_name)):
			_cancel_pending()
			_unpark(char_name)
			return
		_drop_parked(char_name)           # het personage zelf veranderde (een mod): opnieuw bouwen,
		_request(char_name, 1)            # een beeld later (zie rebuild_models)
		return
	var settle := _settle_frames()
	if settle > 0:
		_request(char_name, settle)
		return
	_build_model(char_name)


## Het model van char_name komt over `wait` beelden (_pending_update).
func _request(char_name: String, wait: int) -> void:
	if char_name != _pending:
		_pending = char_name
		_pending_skin = -1
		_pending_hat = null
	_pending_wait = wait
	_pending_us = Time.get_ticks_usec()


func _build_model(char_name: String) -> void:
	_put_away()
	_model_char = char_name
	var cd: Dictionary = Data.so("CharacterData", char_name)
	var r := Node3D.new()
	r.set_script(PLAYER_RENDERER)
	_display.add_child(r)
	r.call("_load_model", cd)
	r.rotation.y = PI                     # [A] kijkt naar de camera, zoals op de schermafbeelding
	r.set_meta("menu_key", _model_key(cd))
	_model = r
	models_built += 1
	skin_shown = -1
	# de skin die PlayerRenderer._skin_for koos: de voorkeur, buiten de lijst skin 0 (Data.skin)
	var e_char := str(cd.get("eCharacter", char_name))
	var pref := Settings.get_character_skin(e_char)
	_skin_on = pref if pref >= 0 and pref < Data.skins(e_char).size() else 0
	_spin = 0.0
	# de hoed uit de voorkeur (Preferences.GetCharacterHat; PlayerRenderer.SetHat) [B]
	if r.has_method("set_hat"):
		var hat := Settings.get_character_hat(e_char)
		r.call("set_hat", hat)
		r.set_meta("menu_hat", hat)


## Het model dat er nu staat weg: bewaren (LOW_END) of vrijgeven.
func _put_away() -> void:
	if _model == null or not is_instance_valid(_model):
		_model = null
		return
	var keep := _cache_max()
	if keep > 0 and _model_char != "":
		_model.visible = false
		_model.process_mode = Node.PROCESS_MODE_DISABLED
		_parked[_model_char] = {"node": _model, "skin": _skin_on, "hat": _model.get_meta("menu_hat", ""),
			"key": _model.get_meta("menu_key", "")}
		_parked_order.erase(_model_char)
		_parked_order.append(_model_char)
		while _parked_order.size() > keep:
			_drop_parked(str(_parked_order[0]))
	else:
		_model.queue_free()
	_model = null


## Een bewaard model terug in beeld: zoals een nieuw model (gedraaid naar de camera, geen spin), met zijn eigen skin;
## de hoed opnieuw als de voorkeur veranderde.
func _unpark(char_name: String) -> void:
	var e: Dictionary = _parked[char_name]
	_parked.erase(char_name)
	_parked_order.erase(char_name)
	_put_away()
	var r: Node3D = e["node"]
	_model = r
	_model_char = char_name
	r.process_mode = Node.PROCESS_MODE_INHERIT
	r.visible = true
	r.rotation.y = PI
	var ap: Variant = r.get("anim")
	if ap is AnimationPlayer and (ap as AnimationPlayer).current_animation != "":
		(ap as AnimationPlayer).seek(0.0, true)    # de idle van voren af aan, zoals een nieuw model
	_spin = 0.0
	skin_shown = -1
	_skin_on = int(e["skin"])
	if r.has_method("set_hat"):
		var hat := Settings.get_character_hat(str(Data.so("CharacterData", char_name).get("eCharacter", char_name)))
		if hat != str(e.get("hat", "")):
			r.call("set_hat", hat)
			r.set_meta("menu_hat", hat)


func _drop_parked(char_name: String) -> void:
	var e: Dictionary = _parked.get(char_name, {})
	_parked.erase(char_name)
	_parked_order.erase(char_name)
	var n: Variant = e.get("node")
	if n is Node and is_instance_valid(n):
		(n as Node).queue_free()


## Waar het model van afhangt: de prefab en een mod-model (mods.gd zet "mod_model" in de CharacterData-kopie).
static func _model_key(cd: Dictionary) -> String:
	return "%s|%s" % [cd.get("prefab", ""), cd.get("mod_model", "")]


## Alle bewaarde modellen weg en het huidige opnieuw bouwen (iets veranderde aan de personages zelf, zoals een mod),
## een beeld later: hetzelfde prefab twee keer tegelijk (het oude nog niet vrijgegeven) gaf headless bij het afsluiten
## 'Parameter "material" is null' [M] (waarschijnlijk de gedeelde materialen van player_renderer _info_cache [A]).
func rebuild_models() -> void:
	for k in _parked.keys():
		_drop_parked(str(k))
	var c := _pending if _pending != "" else _model_char
	_cancel_pending()
	if _model and is_instance_valid(_model):
		_model.queue_free()
	_model = null
	_model_char = ""
	if c != "" and _display:
		_request(c, 1)


func _cache_max() -> int:
	return model_cache if model_cache >= 0 else (MODEL_CACHE_LOW if QUALITY.low_end() else MODEL_CACHE_PC)


## Voor het logboek (main_menu.gd, alleen switch_nx): gebouwde en bewaarde menumodellen.
func cache_stats() -> String:
	return "%d gebouwd, %d bewaard (hoogstens %d)" % [models_built, _parked.size(), _cache_max()]


func _settle_frames() -> int:
	return model_settle if model_settle >= 0 else (MODEL_SETTLE_LOW if QUALITY.low_end() else 0)


func _cancel_pending() -> void:
	_pending = ""
	_pending_skin = -1
	_pending_hat = null


## De selectie staat stil: het model bouwen, met de skin en hoed die ondertussen gevraagd werden.
func _pending_update() -> void:
	if _pending_wait > 0:
		_pending_wait -= 1
		return
	if Time.get_ticks_usec() - _pending_us < int(MODEL_HOLD_MAX_S * 1000000.0):
		for a in UI_DIRS:
			if Input.is_action_pressed(a):
				return                    # er wordt nog gebladerd
	var c := _pending
	var s := _pending_skin
	var h: Variant = _pending_hat
	_cancel_pending()
	_build_model(c)
	if s >= 0:
		show_skin(s)
	if h != null:
		show_hat(str(h))


## SkinSelection.A_ForceSkinDisplay [B]: skin `index` (in de lijst van Data.skins, zoals een run) op het menumodel,
## zonder een nieuw model te bouwen (PlayerRenderer.apply_skin van de speler-groep; ontbreekt die, dan niets).
func show_skin(index: int) -> void:
	if _pending != "":
		_pending_skin = index             # hoort bij het model dat nog komt
		return
	if index == _skin_on and _model and is_instance_valid(_model):
		return                            # staat er al (openen, dezelfde tegel): niet opnieuw zetten, scheelt op de Switch [A]
	skin_shown = index
	_skin_on = index
	if _model and is_instance_valid(_model) and _model.has_method("apply_skin"):
		_model.call("apply_skin", index)


## De hoed op het menumodel wisselen ("" = geen).
func show_hat(hat_name: String) -> void:
	if _pending != "":
		_pending_hat = hat_name
		return
	if _model and is_instance_valid(_model) and _model.has_method("set_hat"):
		if str(_model.get_meta("menu_hat", "")) == hat_name:
			return                            # staat er al (hover op dezelfde hoed, sluiten na kiezen)
		_model.call("set_hat", hat_name)
		_model.set_meta("menu_hat", hat_name)


## CharacterSpin.AddSpin [B]: draaien erbij (graden), begrensd op +-600.
func add_spin(deg: float) -> void:
	_spin = clampf(_spin + deg, -SPIN_MAX, SPIN_MAX)


## CharacterSpin.Update [B]: het model draait om de verticale as met clamp(|spin| x 4; 40; 1500) graden per seconde tot
## de spin op is; Unity draait met de klok mee, x gespiegeld = tegen de klok in. Niet voorbij nul [A] (het origineel kan
## daar heen en weer springen).
func _spin_update(delta: float) -> void:
	if _spin == 0.0:
		return
	if _model == null or not is_instance_valid(_model):
		_spin = 0.0
		return
	var speed := clampf(absf(_spin) * SPIN_RATE, SPIN_MIN_SPEED, SPIN_MAX_SPEED)
	var step := minf(delta * speed, absf(_spin)) * signf(_spin)
	_spin -= step
	_model.rotate_y(deg_to_rad(-step))
	if absf(_spin) <= 0.1:
		_spin = 0.0


## Terug uit een run (main_menu.gd): de 3D-wereld niet tekenen (Viewport.disable_3d) zolang het scherm zwart is en de
## vensters vooraf gebouwd worden; dan weegt de wazige achtergrond (DOF, GPU 17-19 ms op de Switch) niet mee [M].
func hold_render(on: bool) -> void:
	_held = on
	var vp := get_viewport()
	if vp:
		vp.disable_3d = on


## Op zwakke hardware (Switch) rendert het menu op volle resolutie (quality.gd, regel menu_render_scale); in het spel
## weer de spelregel (render_scale).
func _enter_tree() -> void:
	QUALITY.set_menu(true, get_viewport())


func _exit_tree() -> void:
	QUALITY.set_menu(false, get_viewport())
	if _held:
		hold_render(false)                # nooit een stage zonder 3D


## dof_blur_amount naar de hoogte van het 3D-beeld (venster x 3D-schaal; zie DOF_AMOUNT). Elk beeld: het venster en
## de 3D-schaal kunnen veranderen (Video-instellingen, venstergrootte).
func _fit_dof() -> void:
	var w := get_window()
	if _dof == null or w == null:
		return
	var h := float(w.size.y) * w.scaling_3d_scale
	var amount := DOF_AMOUNT * h / DOF_REF_HEIGHT if h > 0.0 else DOF_AMOUNT
	if not is_equal_approx(_dof.dof_blur_amount, amount):
		_dof.dof_blur_amount = amount


func _process(delta: float) -> void:
	if camera == null:
		return
	if _pending != "":
		_pending_update()
	_spin_update(delta)
	if _held:
		return                            # niets te zien: geen DOF en geen camera bijwerken
	_fit_dof()
	var f := clampf(delta * CAM_SPEED, 0.0, 1.0)
	var t := camera.global_transform
	var q := t.basis.get_rotation_quaternion().slerp(_cam_target.basis.get_rotation_quaternion(), f)
	camera.global_transform = Transform3D(Basis(q), t.origin.lerp(_cam_target.origin, f))
