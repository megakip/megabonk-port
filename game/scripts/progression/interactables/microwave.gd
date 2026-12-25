extends InteractableBase
## Microwave (InteractableMicrowave.c, MicrowaveUi.c; doc 3 §5.4) [B]: rang met Luck 0 (75 / 15 / 7,5 / 2,5 %);
## gebruiken C3 / R2 / E2 / L1; kooktijd 2 × rang + 4 s; prijs round(0,34 × kistprijs) per gebruik.
## Kies een item van die rang: +1 van dat item, −1 van een ander item van dezelfde rang. Werkt pas bij >= 2 verschillende
## items van die rang. Na het laatste gebruik ontploft hij.
## Uiterlijk en geluid [B] InteractableMicrowave.Start / UseMicrowave / CookItem / Interact / Explode:
##   - Start zet meshRenderer.sharedMaterial op matCommon / matRare / matEpic / matLegendary van de gerolde rang
##     (data/_components/InteractableMicrowave), dus kleur = rang; de prefab heeft alleen de Common-kleur;
##   - Animator Animator_Microwave (Idle, Start -> Cooking, Finish -> FinishIdle, Explode -> ExplodedIdle): de prefab heeft
##     alleen een stilstaand model, dus hier het geanimeerde model uit Microwave.fbx (zoals shady_guy.gd);
##   - koken: sfxStart, "Start", uitroepteken uit, CookingParticles en voortgangsbalk aan; klaar: sfxFinish (sfxStart stopt),
##     "Finish", Particles (met het item-icoon en de lus LevelupAmbience) en uitroepteken aan; pakken: "Idle", Particles uit;
##   - Explode (0,5 s na het pakken van het laatste item): uitroepteken en minimap-icoon uit, NukeExplosion aan (effect en
##     geluid), "Explode" -> ExplodedIdle. Het model blijft staan, omgekeerd (Destroy komt in de code niet voor).
## Snelheid (Switch-test 19-10) [A]: bij het kiezen verandert de toestand meteen (zelfde aanroep, zoals CookItem), maar
## beeld en klank van het koken komen pas na twee beeldgrenzen (_cook_visuals), zodat het gesloten venster eerst getekend
## wordt; de effecten worden in init() al omgezet; de iconen gebruiken de renderstand van de andere item-iconen (NEAREST).
## Meetregels "[mw] ..." (tijd per stap, en wanneer het beeld getekend is) alleen met het prestatie-logboek aan (Switch,
## --low-end of --perf-log). _process staat uit zolang er niets te doen is (_wake bij koken, animatie, uitroepteken).

const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const QUALITY := preload("res://scripts/core/quality.gd")
const CLIP_EULER := preload("res://scripts/core/clip_euler.gd")
const WEIGHTS := [0.75, 0.15, 0.075, 0.025]      # [B] customWeights (doc 3 §5.4)
const USES := {"Common": 3, "Rare": 2, "Epic": 2, "Legendary": 1}
const MODEL := "res://assets/mb/models/Microwave/Microwave.fbx"
const CONTROLLER := "Animator_Microwave"
const PREFAB := "GameObject:Microwave@sharedassets1.assets#4275"    # sleutel voor UnityFx en PrefabAudio
const SND_START := "Microwave/SFX_Start"                             # sfxStart [B]
const SND_FINISH := "Microwave/SFX_Finish"                           # sfxFinish [B]
const SND_READY := "Microwave/Armature/Table/Microwave/Particles"    # LevelupAmbience (lus) aan Particles [B]
const SND_BOOM := "Microwave/NukeExplosion"                          # MicrowaveExplosion1 aan explosion [B]
const MAT_KEY := {"Common": "matCommon", "Rare": "matRare", "Epic": "matEpic", "Legendary": "matLegendary"}
const MAT_FILE := {"Common": "m_microwave1 @244", "Rare": "m_microwave2 @245", "Epic": "m_microwave3 @246", "Legendary": "m_microwave4 @247"}
const MAT_DIR := "res://assets/mb/materials/sharedassets1.assets/"
## Animator_Microwave [B] (data/_unity/AnimatorController): Start -> Cooking op 0,5714 van 0,5833 s, Finish -> FinishIdle op
## 0,4 van 0,5833 s, Explode -> ExplodedIdle op 0,8235 van 1,4167 s; elke overgang 0,25 s (vast).
const NEXT := {"Start": ["Cooking", 0.333333], "Finish": ["FinishIdle", 0.233333], "Explode": ["ExplodedIdle", 1.166667]}
const BLEND := 0.25
const EXCL_SCALE := 0.3                   # ObjectAnimation op ExclamationMark: scale 0,3, scaleSpeed 0,4 [B]
const EXCL_SPEED := 0.4
## De groottes van de wereld-canvassen (RectTransform) staan niet in de export: eigen keuze [A].
const ICON_SIZE := 1.0                    # Particles/Canvas/Item (RawImage): x 3 (Item) x 0,797 (Particles) = 2,4 m
const FLY_ICON := 1.5                     # StealWeaponWui (EffectManager.TakeItem), in m
const BAR_SIZE := Vector2(4.0, 0.5)       # ProgressBar (zwarte achtergrond) met Progress (wit, schaal x = voortgang)
const BAR_PAD := 0.06
const PLAYER_HEIGHT := 2.0                # MyPlayer.height (StealWeaponWui stijgt zoveel boven de speler)
const TAKE_HOVER := 0.85                  # EffectManager.TakeItem(.., 0,85, 0,15, 1,0) [B]
const TAKE_RISE := 0.75                   # StealWeaponWui.Set: moveUpTime = min(0,75; hoverTime) [B]
const TAKE_MOVE := 0.15

static var _anim_lib: AnimationLibrary = null    # de clips met de Euler-botten goed (clip_euler.gd), voor alle Microwaves

var rank := "Common"
var uses_left := 3
var cooking := false
var cook_until := 0.0
var has_item := false
var new_item := ""
var ready_at := 0.0
var exploded := false
var _root: Node3D = null                  # wortel van de prefab
var _lvl: Node3D = null                   # "Microwave" met de Animator, de hulp-nodes en de colliders
var _mesh: MeshInstance3D = null          # het stilstaande model van de prefab
var _model: Node3D = null                 # het geanimeerde model (Microwave.fbx)
var _skins: Array = []
var _ap: AnimationPlayer = null
var _excl: Node3D = null                  # exclamationMark
var _excl_scale := Vector3.ONE
var _minimap: Node3D = null               # minimapIcon
var _nuke: Node3D = null                  # explosion
var _particles: Node3D = null             # particles
var _cook_particles: Node3D = null        # cookingParticles
var _sfx_start: Node3D = null
var _sfx_finish: Node3D = null
var _center: Node3D = null                # microwaveCenterTransform
var _fx_ready: Node3D = null
var _fx_cook: Node3D = null
var _icon: Sprite3D = null
var _bar: Node3D = null
var _bar_fill: MeshInstance3D = null
var _next_clip := ""
var _next_in := 0.0
var _cook_total := 4.0
var _cook_start := 0.0


func init() -> void:
	# CookingParticles / Particles / NukeExplosion nu omzetten (bij het laden), niet bij het kiezen (pc koud 4-5 ms) [M]
	UnityFx.warm([PREFAB + "|CookingParticles", PREFAB + "|Particles", PREFAB + "|NukeExplosion"])
	var r := randf()
	var acc := 0.0
	var pick: String = Rarity.ITEM_RARITIES[0]
	for i in WEIGHTS.size():
		acc += WEIGHTS[i]
		if r < acc:
			pick = Rarity.ITEM_RARITIES[i]
			break
	_find_nodes()
	set_rank(pick)
	_setup_model()


## De rang bepaalt het gebruiksaantal én het materiaal van het model (InteractableMicrowave.Start): kleur en rang kunnen
## niet uit elkaar lopen.
func set_rank(r: String) -> void:
	rank = r
	uses_left = USES.get(rank, 1)
	var mat := rank_material()
	if mat == null:
		return
	if _mesh:
		_mesh.set_surface_override_material(0, mat)
	for mi in _skins:
		(mi as MeshInstance3D).set_surface_override_material(0, mat)


## matCommon / matRare / matEpic / matLegendary uit de instellingen van de prefab, anders het bestand zelf.
func rank_material() -> Material:
	var p: String = Data.asset(settings.get(MAT_KEY.get(rank, "matCommon"), ""))
	if p == "" or not ResourceLoader.exists(p):
		p = MAT_DIR + MAT_FILE.get(rank, MAT_FILE["Common"]) + ".tres"
	return load(p) as Material if ResourceLoader.exists(p) else null


func _find_nodes() -> void:
	if target == null:
		return
	_mesh = target.get_node_or_null("mesh") as MeshInstance3D
	_lvl = target.get_parent() as Node3D
	if _lvl == null:
		return
	_root = _lvl.get_parent() as Node3D
	_excl = _lvl.get_node_or_null("ExclamationMark") as Node3D
	if _excl:
		_excl_scale = _excl.scale
	_minimap = _lvl.get_node_or_null("MinimapIcon") as Node3D
	_nuke = _lvl.get_node_or_null("NukeExplosion") as Node3D
	_particles = _lvl.get_node_or_null("Armature/Table/Microwave/Particles") as Node3D
	_cook_particles = _lvl.get_node_or_null("Armature/Table/Microwave/CookingParticles") as Node3D
	_sfx_start = _lvl.get_node_or_null("SFX_Start") as Node3D
	_sfx_finish = _lvl.get_node_or_null("SFX_Finish") as Node3D
	_center = _lvl.get_node_or_null("Center") as Node3D


## no_items: de Microwave verdwijnt [B] BaseInteractable.Start (het uitroepteken en de rest horen erbij).
func _hide_all() -> void:
	if _lvl:
		_lvl.visible = false


## Het geanimeerde model uit Microwave.fbx op de plek van het stilstaande model: Microwave3 van de fbx valt samen met
## "Microwave" van de prefab (botten op 0,000 m van de prefab-nodes, het gerenderde model op 0 m van het stilstaande
## [M] headless); de fbx is in cm; Background, General en Microwave2 zijn de plek in de Unity-scène en gaan op de
## identiteit. De clips (de import deelt ze) krijgen de Euler-botten goed gedraaid, één keer voor alle Microwaves.
func _setup_model() -> void:
	if done:
		_hide_all()
		return
	if _root == null or _mesh == null or not ResourceLoader.exists(MODEL):
		return
	var ps := load(MODEL) as PackedScene
	if ps == null:
		return
	var m := ps.instantiate() as Node3D
	m.name = "MicrowaveModel"
	m.scale = Vector3.ONE * 100.0
	for nm in ["Background", "Background/General", "Background/General/Microwave2"]:
		var n := m.get_node_or_null(nm) as Node3D
		if n:
			n.transform = Transform3D.IDENTITY
	_skins.clear()
	for n in m.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.skin != null:
			_skins.append(mi)
		else:
			mi.visible = false                  # MinimapIcon en ExclamationMark van de fbx: die heeft de prefab al
	if _skins.is_empty():
		m.free()
		return
	_model = m
	_root.add_child(_model)
	_mesh.visible = false
	set_rank(rank)
	_ap = _model.get_node_or_null("AnimationPlayer") as AnimationPlayer
	if _ap == null:
		return
	var libs := _ap.get_animation_library_list()
	if libs.is_empty():
		return
	if _anim_lib == null:
		var lib := _ap.get_animation_library(libs[0]).duplicate(true) as AnimationLibrary
		_ap.remove_animation_library(libs[0])
		_ap.add_animation_library(libs[0], lib)
		CLIP_EULER.fix_controller(_ap, CONTROLLER)
		for clip in _ap.get_animation_list():
			_ap.get_animation(clip).loop_mode = Animation.LOOP_LINEAR if clip == "Cooking" else Animation.LOOP_NONE
		_anim_lib = lib
	else:
		_ap.remove_animation_library(libs[0])
		_ap.add_animation_library(libs[0], _anim_lib)
	_play("Idle")


func price() -> int:
	return MoneyUtility.microwave_price()


func can_interact(_player: Node) -> bool:
	if done:
		return false
	return has_item or (uses_left > 0 and not cooking and MyTime.time > ready_at)


func prompt_text() -> String:
	if has_item:
		var nm: String = ItemRegistry.data_for(new_item).get("localizedName", new_item)
		return key_prompt(Data.text("Game_Interactables/MICROWAVE_TAKE", "Take {item}").replace("{item}", nm))
	return key_prompt("%s | %d gold" % [Data.text("Game_Interactables/MICROWAVE_USE", "Use Microwave"), price()])


func unique_items() -> Array:
	var out: Array = []
	if inventory() == null:
		return out
	for id in inventory().item_inventory.items:
		if ItemRegistry.data_for(id).get("rarity", "") == rank:
			out.append(id)
	return out


func interact(_player: Node) -> bool:
	var inv := inventory()
	if inv == null or cooking:
		return false
	if has_item:
		has_item = false
		ready_at = MyTime.time + 0.5
		inv.add_item(new_item)
		_play("Idle")                            # animator.Play("Idle")
		_ready_fx(false)                         # particles.SetActive(false); het uitroepteken blijft aan [B]
		if uses_left < 1:
			get_tree().create_timer(0.5, false).timeout.connect(_explode)     # Invoke("Explode", 0.5)
		return true
	if inv.gold < price():
		popup(Data.text("PopupText/CANT_AFFORD", "Can't afford"))
		return false
	if unique_items().size() <= 1:
		popup(Data.text("PopupText/MICROWAVE_NEED_RARITY", "Need more {rarity} items").replace("{rarity}", rank))
		return false
	inv.encounters.add("Microwave", {}, MicrowaveHandler.new(self))
	return false


## CookItem [B]: een gebruik minder, een willekeurig ander item van de rang weg (het icoon vliegt naar het midden,
## EffectManager.TakeItem), goud, dan sfxStart, "Start", uitroepteken uit, kookdeeltjes en voortgangsbalk aan.
## De toestand meteen (EncounterWindows.choose sluit het venster pas na deze aanroep); beeld en klank in _cook_visuals.
func cook(item: String) -> void:
	var log_on := _mw_log()
	var t0 := Time.get_ticks_usec()
	var inv := inventory()
	uses_left -= 1
	var others := unique_items().filter(func(e): return e != item)
	var taken := ""
	if not others.is_empty():
		taken = others[randi() % others.size()]
		inv.remove_item(taken)
	var t1 := Time.get_ticks_usec()
	inv.change_gold(-float(price()))
	new_item = item
	cooking = true
	Progress.tracker.on_microwave_used(item)     # InteractableMicrowave.A_Used(EItem) [A] bij het koken
	_cook_total = 2.0 * float(Rarity.ITEM_RARITY_ORDER.get(rank, 0)) + 4.0
	_cook_start = MyTime.time
	cook_until = _cook_start + _cook_total
	_wake()
	if log_on:
		print("[mw] keuze: toestand %.2f ms (item weg %.2f ms), beeld %d" % [(Time.get_ticks_usec() - t0) / 1000.0, (t1 - t0) / 1000.0, Engine.get_process_frames()])
	_cook_visuals(taken, t0, log_on)


## Beeld en klank van CookItem, twee beeldgrenzen later: een klik uit de invoer komt aan het begin van een beeld, en de
## eerste await hervat dan nog in datzelfde beeld [M] (kladmap probe_await); na de tweede is het gesloten venster
## getekend. Gelijk aan het origineel op 1-2 beelden na [A]; de toestand (cooking, cook_until) begon al bij de klik.
func _cook_visuals(taken: String, t0: int, log_on: bool) -> void:
	await get_tree().process_frame
	if not is_inside_tree():           # tussen de twee beelden uit de boom (opruimen): get_tree() is dan null
		return
	await get_tree().process_frame
	if not is_inside_tree() or not cooking:
		return
	var ta := Time.get_ticks_usec()
	_fly_icon(taken)
	var tb := Time.get_ticks_usec()
	_play_sfx(_sfx_start, SND_START)
	var tc := Time.get_ticks_usec()
	_play("Start")
	_show_excl(false)
	var td := Time.get_ticks_usec()
	_cook_fx(true)
	var te := Time.get_ticks_usec()
	_bar_show(true)
	var tf := Time.get_ticks_usec()
	if log_on:
		print("[mw] koken in beeld: script %.2f ms (vlieg %.2f, klank %.2f, animatie %.2f, fx %.2f, balk %.2f), %.1f ms na de klik, beeld %d" % [
			(tf - ta) / 1000.0, (tb - ta) / 1000.0, (tc - tb) / 1000.0, (td - tc) / 1000.0, (te - td) / 1000.0, (tf - te) / 1000.0,
			(tf - t0) / 1000.0, Engine.get_process_frames()])
		_log_drawn("koken", t0)


## Meetregels aan: Switch (prestatie-logboek, quality.gd perf_log) of op de pc met --perf-log. Nooit "ERROR" in de tekst
## (de lader schrijft zulke regels meteen naar de SD).
static func _mw_log() -> bool:
	return OS.has_feature("switch_nx") or float(QUALITY.value("perf_log", 0.0)) > 0.0 or OS.get_cmdline_user_args().has("--perf-log")


## Eén regel als het volgende beeld getekend is (RenderingServer.frame_post_draw). Headless komt dat signaal nooit: dan
## niet koppelen. Aan een methode van deze node (geen lambda): gaat de node weg, dan gaat de koppeling mee.
func _log_drawn(what: String, t0: int) -> void:
	if DisplayServer.get_name() == "headless":
		return
	RenderingServer.frame_post_draw.connect(_on_drawn.bind(what, t0, Engine.get_process_frames()), CONNECT_ONE_SHOT)


func _on_drawn(what: String, t0: int, f0: int) -> void:
	print("[mw] %s getekend: %.1f ms na de klik, beeld %d (+%d)" % [what, (Time.get_ticks_usec() - t0) / 1000.0, Engine.get_process_frames(), Engine.get_process_frames() - f0])


## Klaar met koken [B]: sfxFinish (sfxStart stopt), "Finish", het item-icoon en de Particles aan, uitroepteken aan,
## kookdeeltjes en voortgangsbalk uit.
func _finish_cooking() -> void:
	var t0 := Time.get_ticks_usec()
	cooking = false
	has_item = true
	_play_sfx(_sfx_finish, SND_FINISH)
	_stop_sfx(_sfx_start)
	_play("Finish")
	_ready_fx(true)
	_show_excl(true)
	_cook_fx(false)
	_bar_show(false)
	if _mw_log():
		print("[mw] klaar: script %.2f ms, beeld %d" % [(Time.get_ticks_usec() - t0) / 1000.0, Engine.get_process_frames()])
		_log_drawn("klaar", t0)


func _process(delta: float) -> void:
	if cooking and MyTime.time >= cook_until:
		_finish_cooking()
	if _next_clip != "":
		_next_in -= delta
		if _next_in <= 0.0:
			var c := _next_clip
			_next_clip = ""
			if _ap != null and _ap.is_inside_tree() and _ap.has_animation(c):
				_ap.play(c, BLEND)
	if cooking:
		_update_bar()
	_update_excl()
	# niets meer te doen (ontploft of verborgen, geen animatie-overgang): stil tot _wake
	if not cooking and _next_clip == "" and (_excl == null or not _excl.visible or not _excl.is_visible_in_tree()):
		set_process(false)


## _process weer aan: koken, een animatie met een volgende toestand, of het uitroepteken aan.
var _excl_n := 0                       # U-beeld: beeldenteller en tijd voor de LOW_END-overslag in _update_excl
var _excl_acc := 0.0


func _wake() -> void:
	set_process(true)


## Explode [B]: uitroepteken en minimap-icoon uit (retire), explosion aan (NukeExplosion: effect en geluid), "Explode".
## Het model blijft staan (ExplodedIdle: op zijn kop); er is geen Destroy.
func _explode() -> void:
	if exploded:
		return
	var t0 := Time.get_ticks_usec()
	exploded = true
	retire()
	Progress.track.on_microwave_exploded()       # InteractableMicrowave.A_Exploded [B]
	INTERACTABLES_STATUS.on_used(self)           # InteractablesStatus.OnMicrowaveExplode (A_Exploded) [B]
	var fx: Node3D = null
	if _nuke != null and _nuke.is_inside_tree():
		_nuke.visible = true
		fx = UnityFx.spawn(PREFAB + "|NukeExplosion", Transform3D(_nuke.global_basis.orthonormalized(), _nuke.global_position))
		PREFAB_AUDIO.start_child(PREFAB, _nuke, SND_BOOM)
	_play("Explode")
	if fx == null and is_instance_valid(target) and target.is_inside_tree():
		CombatFx.explosion(target.global_position + Vector3.UP, 4.0, Color(1, 0.5, 0.2), 0.5)
	if _mw_log():
		print("[mw] ontploffen: script %.2f ms, beeld %d" % [(Time.get_ticks_usec() - t0) / 1000.0, Engine.get_process_frames()])


## retire(): de indicatoren uit (het uitroepteken en het minimap-icoon zitten naast target, niet eronder).
func _hide_icons() -> void:
	_show_excl(false)
	if _minimap:
		_minimap.visible = false


## Voor de interactie-outline (interact_outline.gd): het zichtbare model is het geanimeerde, niet de prefab-mesh.
func outline_roots() -> Array:
	return [_model] if is_instance_valid(_model) else [target]


## Animator.Play(clip): meteen die stand; de overgang naar het volgende toestand (NEXT) volgt in _process.
func _play(clip: String) -> void:
	_next_clip = ""
	if _ap == null or not _ap.has_animation(clip):
		return
	if _ap.is_inside_tree():
		_ap.play(clip)
	else:
		_ap.tree_entered.connect(_ap.play.bind(clip), CONNECT_ONE_SHOT)
	if NEXT.has(clip):
		_next_clip = NEXT[clip][0]
		_next_in = NEXT[clip][1]
		_wake()


func _play_sfx(node: Node3D, child: String) -> void:
	if node != null and node.is_inside_tree():
		PREFAB_AUDIO.play_source(PREFAB, node, child)


## AudioSource.Stop().
func _stop_sfx(node: Node3D) -> void:
	if node == null:
		return
	for c in node.get_children():
		if c is AudioStreamPlayer:
			(c as AudioStreamPlayer).stop()


func _show_excl(on: bool) -> void:
	if _excl:
		_excl.visible = on
	if on:
		_wake()


## ObjectAnimation (scale 0,3, scaleSpeed 0,4: de schaal golft 0,85-1,15 x de eigen schaal, nadering 10/s) en
## LookAtCamera (invert: de voorkant van de quad naar de camera) op ExclamationMark [B].
func _update_excl() -> void:
	if _excl == null or not _excl.visible or not _excl.is_inside_tree():
		return
	# LOW_END (U-beeld 24-10) [A]: bij beelden van >= 30 ms het uitroepteken (schaal en draaiing naar de camera) om het 2e beeld
	# bijwerken, met de tijd van beide beelden in de lerp. Pc en korte beelden: elk beeld.
	var dl := MyTime.delta
	if get_process_delta_time() > 0.03 and QUALITY.low_end():
		_excl_n += 1
		_excl_acc += dl
		if _excl_n % 2 == 1:
			return
		dl = _excl_acc
		_excl_acc = 0.0
	var period := 2.0 * EXCL_SCALE
	var x: float = MyTime.time * EXCL_SPEED
	var v := clampf(x - floorf(x / period) * period, 0.0, period)
	var f := (EXCL_SCALE - absf(v - EXCL_SCALE)) - EXCL_SCALE * 0.5 + 1.0
	_excl.scale = _excl.scale.lerp(_excl_scale * f, clampf(dl * 10.0, 0.0, 1.0))
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var d := _excl.global_position - cam.global_position
	if d.length_squared() < 1e-6:
		return
	_excl.global_basis = UnityConv.looking_at(d.normalized(), Vector3.UP, true) * Basis.from_scale(_excl.global_basis.get_scale())


## Plek en draaiing van een prefab-node ten opzichte van de wortel; het effect houdt zijn eigen schaal ("|Kind", UnityFx._xform).
func _rel_xform(n: Node3D) -> Transform3D:
	var rel := _root.global_transform.affine_inverse() * n.global_transform
	return Transform3D(rel.basis.orthonormalized(), rel.origin)


## cookingParticles.SetActive(on): TreasureCircleRays en Sparks.
func _cook_fx(on: bool) -> void:
	if _cook_particles:
		_cook_particles.visible = on
	if on:
		if _root != null and _cook_particles != null and _root.is_inside_tree():
			_fx_cook = UnityFx.attach(PREFAB + "|CookingParticles", _root)
			if _fx_cook:
				_fx_cook.transform = _rel_xform(_cook_particles)
	elif _fx_cook != null:
		if is_instance_valid(_fx_cook):
			_fx_cook.release()
		_fx_cook = null


## particles.SetActive(on): rays en vonken, het item-icoon (Canvas/Item, LookAtCamera) en de lus LevelupAmbience.
func _ready_fx(on: bool) -> void:
	if _particles:
		_particles.visible = on
	if on:
		if _root != null and _particles != null and _root.is_inside_tree():
			_fx_ready = UnityFx.attach(PREFAB + "|Particles", _root)
			if _fx_ready:
				_fx_ready.transform = _rel_xform(_particles)
			PREFAB_AUDIO.start_child(PREFAB, _particles, SND_READY)
			_set_icon(_item_icon(new_item))
	elif _fx_ready != null:
		if is_instance_valid(_fx_ready):
			_fx_ready.release()
		_fx_ready = null


## itemIcon.texture = icoon van het nieuwe item. Het icoon hangt aan Particles (zoals Canvas/Item): uit met de Particles.
func _set_icon(tex: Texture2D) -> void:
	if tex == null or _particles == null:
		return
	if _icon == null:
		_icon = Sprite3D.new()
		_icon.name = "ItemIcon"
		_icon.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_icon.shaded = false
		_icon.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST    # pixel-icoon, zoals de andere item-iconen [A]
		_icon.scale = Vector3.ONE * 3.0          # Item: schaal 3 [B]
		_particles.add_child(_icon)
	_icon.texture = tex
	_icon.pixel_size = ICON_SIZE / float(maxi(tex.get_width(), 1))


func _item_icon(id: String) -> Texture2D:
	if id == "":
		return null
	var p: String = Data.asset(ItemRegistry.data_for(id).get("icon", ""))
	return load(p) as Texture2D if p != "" and ResourceLoader.exists(p) else null


## progressBar.SetActive(on): zwarte balk met een witte vulling die van links groeit (Progress.localScale.x = tijd / kooktijd).
func _bar_show(on: bool) -> void:
	if on and _bar == null and _lvl != null:
		_bar = Node3D.new()
		_bar.name = "ProgressBar"
		_bar.position = _excl.position if _excl else Vector3(0.0, 6.91, 0.0)
		_bar.add_child(_bar_quad(BAR_SIZE, Color.BLACK, 0.0))
		_bar_fill = _bar_quad(Vector2.ONE, Color.WHITE, 0.02)
		_bar.add_child(_bar_fill)
		_lvl.add_child(_bar)
	if _bar:
		_bar.visible = on
		if on:
			_update_bar()


static func _bar_quad(size: Vector2, col: Color, z: float) -> MeshInstance3D:
	var q := QuadMesh.new()
	q.size = size
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = col
	var mi := MeshInstance3D.new()
	mi.mesh = q
	mi.material_override = m
	mi.position.z = z
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## CookItem: progressBarProgress.localScale = (timer / cookTime, 1, 1); LookAtCamera op ProgressBar.
func _update_bar() -> void:
	if _bar == null or not _bar.visible or not _bar.is_inside_tree():
		return
	var frac := clampf((MyTime.time - _cook_start) / maxf(_cook_total, 0.001), 0.0, 1.0)
	var full := BAR_SIZE.x - 2.0 * BAR_PAD
	var w := maxf(full * frac, 0.0001)
	_bar_fill.scale = Vector3(w, BAR_SIZE.y - 2.0 * BAR_PAD, 1.0)
	_bar_fill.position.x = (w - full) * 0.5
	var cam := get_viewport().get_camera_3d()
	if cam:
		_bar.global_basis = cam.global_basis.orthonormalized()


## EffectManager.TakeItem(item, Center, 0, 0,85, 0,15, 1,0) [B] StealWeaponWui: het icoon begint bij de speler (schaal 0,
## nadering 4/s naar 1), stijgt in 0,75 s (InOutCirc) boven de speler, hangt tot 0,85 s en vliegt dan in 0,15 s
## (InOutQuad) naar het midden van de Microwave. Grootte van het icoon [A].
func _fly_icon(item_id: String) -> void:
	var tex := _item_icon(item_id)
	var stage: Node = Run.stage
	var player: Node3D = stage.get("player") as Node3D if stage else null
	if tex == null or player == null or _center == null or not _center.is_inside_tree():
		return
	var spr := Sprite3D.new()
	spr.texture = tex
	spr.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	spr.shaded = false
	spr.no_depth_test = true
	# dezelfde renderstand als item_pickup_fx.gd en chest_window.gd (al eerder getekend in elke run): geen nieuwe shader
	# bij het kiezen (op de Switch een hapering) [A]; het filter van het origineel is niet gemeten [O]
	spr.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	spr.pixel_size = FLY_ICON / float(maxi(tex.get_width(), 1))
	spr.scale = Vector3.ZERO
	stage.add_child(spr)
	spr.global_position = player.global_position
	var tw := spr.create_tween()
	tw.tween_method(_fly_step.bind(spr, player), 0.0, TAKE_HOVER + TAKE_MOVE, TAKE_HOVER + TAKE_MOVE)
	tw.tween_callback(spr.queue_free)


func _fly_step(t: float, spr: Sprite3D, player: Node3D) -> void:
	if not is_instance_valid(spr) or not is_instance_valid(player) or not is_instance_valid(_center):
		return
	spr.scale = Vector3.ONE * (1.0 - exp(-4.0 * t))
	var head := player.global_position + Vector3.UP * PLAYER_HEIGHT
	if t < TAKE_HOVER:
		var k := clampf(t / TAKE_RISE, 0.0, 1.0)
		var e := (1.0 - sqrt(1.0 - 4.0 * k * k)) * 0.5 if k < 0.5 else (sqrt(maxf(1.0 - pow(-2.0 * k + 2.0, 2.0), 0.0)) + 1.0) * 0.5
		spr.global_position = player.global_position + (head - player.global_position) * e
	else:
		var k := clampf((t - TAKE_HOVER) / TAKE_MOVE, 0.0, 1.0)
		var e := 2.0 * k * k if k < 0.5 else 1.0 - pow(-2.0 * k + 2.0, 2.0) * 0.5
		spr.global_position = head.lerp(_center.global_position, e)


class MicrowaveHandler:
	extends RefCounted
	var mw: Node = null
	var offers: Array = []

	func _init(m: Node) -> void:
		mw = m

	func build_payload() -> Dictionary:
		offers.clear()
		for id in mw.unique_items():
			var d := ItemRegistry.data_for(id)
			var mx := int(d.get("maxAmount", 0))
			if mx > 0 and Run.inventory.item_inventory.get_amount(id) >= mx:
				continue
			offers.append(ItemRegistry.offer(id))
		if offers.is_empty():
			return {}
		return {"title": Data.text("Game_Interactables/MICROWAVE_NAME", "Microwave"),
			"description": Data.text("Game_Interactables/MICROWAVE_INSTRUCTIONS_1", "") + Data.text("Game_Interactables/MICROWAVE_INSTRUCTIONS_2", ""),
			"offers": offers, "can_skip": true, "can_refresh": false, "can_banish": false, "refreshes": 0, "skips": 0, "banishes": 0}

	func on_choose(i: int) -> bool:
		if i < 0 or i >= offers.size():
			return false
		mw.cook(offers[i]["id"])
		return true

	func on_skip() -> bool:
		return true
