extends Node
## De hele UI van een stage (GameUI in het origineel): HUD, schadegetallen, keuzevensters, pauzemenu,
## sterf- en overwinningsscherm, snel resetten (R) en de stage-muziek en -geluiden.
## stage.gd laadt res://scenes/ui/ui.tscn; alles hieronder bouwt zichzelf op en luistert alleen op Events.
##
## Lagen (CanvasLayer.layer): 5 schadegetallen, 10 HUD, 20 keuzevensters, 30 pauze/sterven.
## Alle lagen worden geschaald naar het Unity-canvas 1920x1080 (K.scale_layer, match 0,5).
## Welk venster bij welke Events.encounter_opened(kind, payload) hoort (EncounterWindows.PopReward, doc 4 §4.2 [B]):
##   Levelup, Moai, ShadyGuy -> offers_window (kaarten)    ChestNormal/Free/Evil/FreeCrypt/Ghost -> chest_window
##   Microwave -> microwave_window (MicrowaveWindow: rij item-iconen)
##   RandomStats/ChargeShrine, BalanceShrine, GreedAltar en overige -> shrine_window

const K := preload("res://scripts/ui/ui_kit.gd")
const D := preload("res://scripts/ui/ui_data.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const MUSIC := preload("res://scripts/audio/music_player.gd")
const LOCAL_LEADERBOARD := preload("res://scripts/progression/local_leaderboard.gd")

const CARD_KINDS := ["Levelup", "Moai", "ShadyGuy"]
## Vensters die pas na 'in beeld' gebouwd worden, één per beeld (Switch 19-10: "ui 5963 ms" van het stage-bouwbeeld) [A].
## Vraagt iets een venster eerder (pauze, dood, een kist, een test), dan bouwt de getter hem meteen. Volgorde in de lagen
## blijft die van het origineel (GameUI): _place_late zet een later gebouwd venster op zijn plek.
const LATE := {
	"offers": [20, "res://scripts/ui/offers_window.gd"], "chest": [20, "res://scripts/ui/chest_window.gd"],
	"shrine": [20, "res://scripts/ui/shrine_window.gd"], "microwave": [20, "res://scripts/ui/microwave_window.gd"],
	"full_map": [30, "res://scripts/ui/full_map.gd"], "pause_menu": [30, "res://scripts/ui/pause_menu.gd"],
	"death": [30, "res://scripts/ui/death_screen.gd"], "new_record": [30, "res://scripts/ui/new_record_ui.gd"],
	"victory": [30, "res://scripts/ui/victory_screen.gd"],
}
const LATE_ORDER := ["offers", "chest", "shrine", "microwave", "full_map", "pause_menu", "death", "new_record", "victory"]
## volgorde van bouwen na 'in beeld': de kaart eerst (mist vanaf het begin), dan wat het eerst nodig kan zijn
const LATE_BUILD := ["full_map", "offers", "pause_menu", "chest", "shrine", "microwave", "death", "new_record", "victory"]

var hud: Control
var numbers: Control
var offers: Control:
	get: return _win("offers")
var chest: Control:
	get: return _win("chest")
var shrine: Control:
	get: return _win("shrine")
var microwave: Control:
	get: return _win("microwave")
var pause_menu: Control:
	get: return _win("pause_menu")
var full_map: Control:
	get: return _win("full_map")
var death: Control:
	get: return _win("death")
var victory: Control:
	get: return _win("victory")
var new_record: Control:
	get: return _win("new_record")
var reset_ring: Control
var stage_audio: Node

var _layers: Array[CanvasLayer] = []
var _roots: Array[Control] = []
var _prev_mouse := Input.MOUSE_MODE_VISIBLE
var _mouse_held := false
var _reset_hold := 0.0
var _game_over_started := false
var _new_record := {}                   # antwoord van de ranglijst (local_leaderboard.gd): hasNewRecord, rang
var _tier_victory := false              # DeathScreen.tierVictory: de baas van de laatste stage van de tier is gevallen
var _last_stats: Dictionary = {}
var _test_mode := false                 # testscène: geen echte Run
var _leaving := false                   # CONFIRM op de statistieken is geweest: de overgang naar het menu loopt
var _wins: Dictionary = {}              # naam -> venster (LATE), zodra gebouwd
var _late_queue: Array = []             # nog te bouwen (LATE_BUILD)
var _layer_of: Dictionary = {}          # laagnummer -> vol-scherm Control (9, 20, 30)
var _fx_of: Dictionary = {}             # venster -> zijn Particles_UI-effect in laag 9 (offers, shrine)
var _ring_p := -1.0                     # laatste waarde voor reset_ring.set_progress
var _warm_vp: SubViewport = null        # UI-materialen van later gebouwde vensters één keer tekenen (zoals warmup.gd _ui)
var _warm_left := 0
var _warm_seen: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("ui_root")
	SFX.ensure(get_tree())
	MUSIC.ensure(get_tree())
	_build()
	Events.encounter_opened.connect(_on_encounter_opened)
	Events.encounter_closed.connect(_on_encounter_closed)
	Events.game_over.connect(_on_game_over)
	Events.player_died.connect(_on_player_died)
	Events.boss_defeated.connect(_on_boss_defeated)
	Events.pause_menu_requested.connect(toggle_pause_menu)
	get_viewport().size_changed.connect(_rescale)
	_rescale()


## Een laag met een vol-scherm Control erin; de Control krijgt de grootte van het geschaalde canvas.
func _layer(layer_index: int) -> Control:
	var cl := CanvasLayer.new()
	cl.layer = layer_index
	cl.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(cl)
	var root := Control.new()
	root.name = "Canvas%d" % layer_index
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	root.size = Vector2(K.REF_W, K.REF_H)
	cl.add_child(root)
	_layers.append(cl)
	_roots.append(root)
	_layer_of[layer_index] = root
	return root


func _build() -> void:
	# schadegetallen
	var r5 := _layer(5)
	numbers = load("res://scripts/ui/damage_numbers.gd").new()
	r5.add_child(numbers)
	# Particles_UI (level-up-stralen en kristallen) staat in GameUI vóór de HUD en de vensters: erachter [B]
	# _hierarchy/level2/GameUI; [M] megakips video 17-10 (level-up t = 27,6 s: alleen naast de panelen te zien)
	# TimeFreeze en GoldFilter (power-ups Time en Stonks) staan in GameUI vóór Particles_UI en de HUD [B]
	# _hierarchy/level2/GameUI; de kleurcorrectie van Time (SlowmoPP) zit op laag 1, onder alle UI
	var r7 := _layer(7)
	r7.add_child(load("res://scripts/ui/time_freeze_ui.gd").new())
	r7.add_child(load("res://scripts/ui/gold_filter_ui.gd").new())
	_layer(9)                               # Particles_UI van offers en shrine (zie _make_late)
	# HUD
	var r10 := _layer(10)
	hud = load("res://scripts/ui/hud.gd").new()
	r10.add_child(hud)
	# ScoreUi (GameUI/HUD/ScoreUi): meldingen bij power-ups, potten, shrines, tomes
	hud.add_child(load("res://scripts/ui/score_ui.gd").new())
	# GameUI/Debug (na HUD, vóór EncounterWindows) [B]: de lijst van instelling Debug Shrines (ShrineInformationUi).
	# Naast de HUD, niet erin: Show HUD en het infaden na het aankomstportaal raken hem niet.
	r10.add_child(load("res://scripts/ui/shrine_information_ui.gd").new())
	# keuzevensters (laag 20: offers, chest, shrine, microwave; hun Particles_UI in laag 9) en pauze, sterven, winnen
	# (laag 30: full_map, pause_menu, death, new_record, victory, met de kaart onderaan): pas na 'in beeld' gebouwd, zie
	# LATE en _win. DeathScreen/NewRecordUi en daarna TierVictoryScreen liggen over "you ded" (de rest van het sterfscherm
	# blijft eronder staan): volgorde van de kinderen van DeathScreen in level2/GameUI [B]. Tier Victory stond eronder en
	# was dus onzichtbaar achter het zwarte sterfscherm. De ring van snel resetten ligt boven alles in laag 30.
	_layer(20)
	var r30 := _layer(30)
	reset_ring = load("res://scripts/ui/reset_ring.gd").new()
	r30.add_child(reset_ring)
	_late_queue = LATE_BUILD.duplicate()
	# muziek en geluiden van de stage
	stage_audio = load("res://scripts/audio/stage_audio.gd").new()
	stage_audio.name = "StageAudio"
	add_child(stage_audio)


## Een venster uit LATE: het gebouwde, of nu bouwen (iets vraagt hem voor zijn beurt).
func _win(n: String) -> Control:
	var w: Variant = _wins.get(n)
	return w if w != null else _make_late(n)


## Zichtbaar, zonder te bouwen: een venster dat nog niet gebouwd is, is dicht.
func _vis(n: String) -> bool:
	var w: Variant = _wins.get(n)
	return w != null and (w as Control).visible


func _make_late(n: String) -> Control:
	var spec: Array = LATE[n]
	var parent: Control = _layer_of[spec[0]]
	var w: Control = load(spec[1]).new()
	_wins[n] = w
	_late_queue.erase(n)
	parent.add_child(w)
	_place_late(parent, w, n, _wins)
	if n == "offers" or n == "shrine":
		# Particles_UI/Levelup en Particles_UI/Encounter (runen) staan in GameUI vóór de HUD en de vensters: laag 9
		var fx: Variant = w.get("_fx")
		if fx is Control:
			(fx as Control).reparent(_layer_of[9], false)
			_fx_of[n] = fx
			_place_late(_layer_of[9], fx, n, _fx_of)
			_warm(fx, true)                     # hangt nu buiten w: de shaders van de deeltjes apart (zie _warm_draw)
	match n:
		"pause_menu": w.connect("resume_requested", resume_from_pause)
		"death": w.connect("confirmed", _on_death_confirmed)
		"victory": w.connect("confirmed", _on_victory_confirmed)
		"new_record": w.connect("confirmed", _on_new_record_confirmed)
	_warm(w)
	return w


## Zet een later gebouwd venster (of zijn effect) vóór de vensters die in het origineel na hem komen, en in laag 30 vóór
## de ring van snel resetten: dezelfde tekenvolgorde als alles in één keer gebouwd.
func _place_late(parent: Control, node: Control, n: String, of: Dictionary) -> void:
	var idx := -1
	for m in LATE_ORDER.slice(LATE_ORDER.find(n) + 1):
		var o: Variant = of.get(m)
		if o is Control and (o as Control).get_parent() == parent and (idx < 0 or (o as Control).get_index() < idx):
			idx = (o as Control).get_index()
	if reset_ring and reset_ring.get_parent() == parent and (idx < 0 or reset_ring.get_index() < idx):
		idx = reset_ring.get_index()
	if idx >= 0 and node.get_index() > idx:
		parent.move_child(node, idx)


## De stage is in beeld (StartBlackOverlay weg), of er is geen stage (testscène): dan mogen de late vensters komen.
func _late_ok() -> bool:
	var st: Variant = Run.stage
	if st is Node and is_instance_valid(st) and (st as Node).has_method("is_holding"):
		return not bool((st as Node).call("is_holding"))
	return true


## Vooraf tekenen (warmup.gd _ui) zag de later gebouwde vensters niet: hun UI-materialen hier één keer tekenen, in een
## kleine SubViewport met het beeldformaat van het scherm, buiten beeld. Alleen als de stage vooraf tekende (export,
## --warmup): anders tekende warmup.gd ook niets. particles: het Particles_UI-effect (levelup_fx, encounter_fx), waarvan
## de deeltjes niet als rechthoek tekenen: zie _warm_draw.
func _warm(w: Node, particles := false) -> void:
	var st: Variant = Run.stage
	if not (st is Node and is_instance_valid(st) and (st as Node).get("_had_warmup") == true):
		return
	var stack: Array[Node] = [w]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if not (n is CanvasItem):
			continue
		var m := (n as CanvasItem).material
		if m == null:
			continue
		var key: int = (m as ShaderMaterial).shader.get_instance_id() if m is ShaderMaterial and (m as ShaderMaterial).shader \
			else m.get_instance_id()
		if particles:
			key = -key                          # zelfde shader als deeltje: een andere tekenwijze, apart onthouden
		if _warm_seen.has(key):
			continue
		_warm_seen[key] = true
		_warm_viewport()
		var at := Vector2(float(_warm_seen.size() % 16) * 4.0, float(_warm_seen.size() / 16 % 16) * 4.0)
		if particles:
			_warm_draw(m, at)
		else:
			var r := ColorRect.new()
			r.size = Vector2(4, 4)
			r.position = at
			r.material = m
			_warm_vp.add_child(r)
		_warm_left = 3


## De deeltjes van Particles_UI tekenen niet als rechthoek: crystal_fountain.gd als MultiMesh (2D, kleur en custom; shader
## met INSTANCE_CUSTOM), screen_rays.gd als driehoekenlijst met kleur en UV (canvas_item_add_triangle_array). Dat zijn
## andere pipelines dan een ColorRect, dus compileerden ze pas bij de eerste level-up of shrine (effecten-klank, 19-10).
## Hier één keer op dezelfde manier: één exemplaar of één driehoek van 4 px, met hetzelfde materiaal [A].
func _warm_draw(m: Material, at: Vector2) -> void:
	var sh: Shader = (m as ShaderMaterial).shader if m is ShaderMaterial else null
	var as_mm := sh != null and sh.code.contains("INSTANCE_CUSTOM")
	var n := Node2D.new()
	n.position = at
	n.material = m
	if as_mm:
		var mm := _warm_multimesh()
		n.draw.connect(func() -> void: n.draw_multimesh(mm, null))
	else:
		n.draw.connect(func() -> void: RenderingServer.canvas_item_add_triangle_array(n.get_canvas_item(),
			PackedInt32Array([0, 1, 2]), PackedVector2Array([Vector2.ZERO, Vector2(4, 0), Vector2(0, 4)]),
			PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE]),
			PackedVector2Array([Vector2.ZERO, Vector2(1, 0), Vector2(0, 1)])))
	_warm_vp.add_child(n)


## Eén exemplaar met de opbouw van crystal_fountain.gd _ensure: TRANSFORM_2D, kleur en custom, een vierkant met UV.
func _warm_multimesh() -> MultiMesh:
	var q := ArrayMesh.new()
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector2Array([Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5)])
	arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
	arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	q.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_2D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = q
	mm.instance_count = 1
	mm.set_instance_transform_2d(0, Transform2D(0.0, Vector2(4, 4), 0.0, Vector2(2, 2)))
	mm.set_instance_color(0, Color.WHITE)
	mm.set_instance_custom_data(0, Color(0, 0, 1, 1))
	return mm


## De kleine SubViewport van _warm (zelfde 2D-beeldformaat als het scherm, anders zijn het andere pipelines).
func _warm_viewport() -> void:
	if _warm_vp != null:
		return
	var main_vp := get_viewport()
	_warm_vp = SubViewport.new()
	_warm_vp.size = Vector2i(64, 64)
	_warm_vp.use_hdr_2d = main_vp.use_hdr_2d
	_warm_vp.msaa_2d = main_vp.msaa_2d
	_warm_vp.canvas_item_default_texture_filter = main_vp.canvas_item_default_texture_filter
	_warm_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_warm_vp.audio_listener_enable_2d = false
	_warm_vp.gui_disable_input = true
	add_child(_warm_vp)


func _rescale() -> void:
	for i in _layers.size():
		var sz := K.scale_layer(_layers[i], get_viewport())
		_roots[i].size = sz
	if numbers:
		numbers.set("ui_scale", _layers[0].scale.x)


# ---------------------------------------------------------------- invoer

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		toggle_pause_menu()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	_update_reset_hold(delta)
	if not _late_queue.is_empty() and _late_ok():
		_make_late(_late_queue[0])              # één venster per beeld
	if _warm_vp:
		_warm_left -= 1
		if _warm_left < 0:
			_warm_vp.queue_free()
			_warm_vp = null


## Snel resetten: de toets quick_reset_time s ingedrukt houden ("quick_reset"). doc 4 §8.3 [B]
## Werkt niet in het pauzemenu en niet in een venster; na de dood wel (de speler is dood). Telt op echte tijd.
## Game > Quick Reset (quick_reset, standaard 1) [B] ResetRunUi.Update: bij 0 begint er geen nieuwe hold
## (return vóór GetButtonDown(QuickReset)). quick_reset_time (verborgen, standaard 1,0) [B] ResetRunUi.GetHoldTime:
## fillAmount = clamp01((Time.time − start) / quick_reset_time), bij 1 MapController.RestartRun.
## Super Quick Resets: alleen StartBlackOverlay uit (het zwarte scherm tijdens het bouwen van de map) [B]; dat scherm
## heeft de namaak niet (de map wordt in één beeld gebouwd), dus het blijft alleen bewaard.
func _update_reset_hold(delta: float) -> void:
	# eerst de goedkope toets: zonder de reset-knop is de uitkomst altijd 0 (zelfde gedrag, minder werk per beeld)
	if not Input.is_action_pressed("quick_reset") or _test_mode or _vis("pause_menu") or not Run.in_run or _encounter_open():
		_reset_hold = 0.0
	elif _reset_hold <= 0.0 and Settings and int(Settings.get_value("quick_reset")) != 1:
		_reset_hold = 0.0
	else:
		_reset_hold += delta
		if _reset_hold >= _reset_time():
			_reset_hold = 0.0
			restart_run()
	# set_progress alleen bij een andere waarde (bij 0 hoeft quick_reset_time niet opgezocht te worden: 0 / t = 0)
	var p := clampf(_reset_hold / _reset_time(), 0.0, 1.0) if _reset_hold > 0.0 else 0.0
	if p != _ring_p:
		_ring_p = p
		reset_ring.call("set_progress", p)


func _reset_time() -> float:
	var t := float(Settings.get_value("quick_reset_time")) if Settings else 1.0
	return t if t > 0.0001 else 0.0001


# ---------------------------------------------------------------- pauzemenu

func _encounter_open() -> bool:
	var e := D.encounters()
	if e and e.has_method("has_encounter"):
		return bool(e.call("has_encounter"))
	return _vis("offers") or _vis("chest") or _vis("shrine") or _vis("microwave")


## PauseUi.Toggle: mag alleen als de stage speelt (klokken lopen), er geen venster open is en het spel niet voorbij is. [B] doc 4 §4.2
func toggle_pause_menu() -> void:
	if _leaving:
		return                              # de overgang naar het menu loopt (Exit > Yes): het pauzemenu blijft zoals het is
	if _vis("pause_menu"):
		resume_from_pause()
		return
	# afspraak C8: tijdens het tussenstuk (player.gd teleport_next_stage) niet openen, sluiten wel: PauseUi.Toggle/CanPause
	# stoppen bij GameManager.cutscene [B]. Ook als pause_menu (laat venster) nog niet gebouwd is.
	if bool(get_tree().get_meta("mb_cutscene", false)):
		return
	if _encounter_open() or _game_over_started or _vis("death") or _vis("victory"):
		return
	if not _test_mode and (not Run.in_run or not MyTime.timers_running):
		return
	_acquire_mouse()
	MyTime.pause()
	pause_menu.call("open")


func resume_from_pause() -> void:
	if _leaving or not _vis("pause_menu"):
		return                              # tijdens de overgang naar het menu hervat de run niet meer
	pause_menu.call("close")
	_release_mouse()
	# PauseUi.OnDisable: alleen hervatten als het spel niet al gepauzeerd was door iets anders
	if not _encounter_open():
		MyTime.unpause()


func restart_run() -> void:
	# zelfde RunConfig opnieuw (doc 4 §3.1, §8.3): geen game over, niets opgeslagen
	_release_mouse()
	MyTime.unpause()
	Run.start_new_run(Run.character, Run.map_name, Run.tier, Run.challenge)


## DeathScreen.GoToMenu = TransitionUI.LoadMenu [B]: naar zwart, dan het menu, dan terugvervagen (run.gd go_to_menu).
## Ook de pauze-uitgang (PauseUi gebruikt dezelfde code [B]). Een tweede A tijdens de overgang doet niets.
func to_main_menu() -> void:
	if _leaving:
		return
	_release_mouse()
	_leaving = Run.go_to_menu()             # alleen als de overgang echt begint


# ---------------------------------------------------------------- keuzevensters

func _on_encounter_opened(kind: String, payload: Dictionary) -> void:
	_acquire_mouse()
	if _vis("pause_menu"):
		pause_menu.call("close")
	var is_chest := kind.begins_with("Chest") or (payload.has("item") and not payload.has("offers"))
	var is_cards := kind in CARD_KINDS
	if not is_chest and not is_cards and not payload.has("offers"):
		is_cards = true
	if kind == "Microwave":
		_close_windows_except("microwave")
		microwave.call("open", kind, payload)
		return
	_close_windows_except("chest" if is_chest else ("offers" if is_cards else "shrine"))
	if is_chest:
		chest.call("open", kind, payload)
	elif is_cards:
		offers.call("open", kind, payload)
	else:
		shrine.call("open", kind, payload)


## close() doet niets bij een dicht venster; een venster dat nog niet gebouwd is, is dicht.
func _close_windows_except(which: String) -> void:
	for n in ["chest", "offers", "shrine", "microwave"]:
		if which != n and _wins.has(n):
			(_wins[n] as Control).call("close")


func _on_encounter_closed(_kind: String) -> void:
	# de volgende opent direct erna (encounter_opened); sluiten we te vroeg, dan zet encounter_opened hem weer aan
	_close_windows_except("")
	if not _vis("pause_menu") and not _game_over_started:
		_release_mouse()


# ---------------------------------------------------------------- einde van de run

func _on_player_died() -> void:
	# De speler roept zelf Run.end_run(false) aan na zijn val (0,1 + 2,0 s). Gebeurt dat niet binnen 4 s, dan doen wij het.
	if _test_mode:
		return
	await get_tree().create_timer(4.0, true).timeout
	if Run.in_run and not _game_over_started:
		Run.end_run(false)


func _on_boss_defeated(_final: bool) -> void:
	# DeathScreen.OnBossDefeated: de baas van de laatste stage van de tier -> "Tier Victory" na het sterfscherm
	if Run.is_tier_final_stage():
		_tier_victory = true


func _on_game_over(victory_flag: bool) -> void:
	if _game_over_started:
		return
	_game_over_started = true
	_acquire_mouse()
	if _vis("pause_menu"):
		pause_menu.call("close")
	_close_windows_except("")
	_last_stats = _run_stats()
	# MyPlayer.OnPlayerDied / InteractablePortalFinal: Leaderboards.UploadScore(kills) [B]; zonder Steam lokaal [A]
	_new_record = LOCAL_LEADERBOARD.upload(int(_last_stats.get("kills", 0))) if not _test_mode else {}
	if victory_flag:
		# InteractablePortalFinal.DoFinishGame: na 2,0 s MyTime.Pause(), na 5,0 s de statistieken [B]
		await get_tree().create_timer(2.0, true).timeout
		MyTime.pause()
		await get_tree().create_timer(3.0, true).timeout
		victory.call("show_tier", _last_stats)
	else:
		death.call("start", _last_stats)


## DeathScreen.ShowStats / HideVictoryScreen [B]: eerst Tier Victory, dan NEW RECORD (hasNewRecord), dan de statistieken.
func _on_death_confirmed() -> void:
	if _tier_victory:
		_tier_victory = false
		victory.call("show_tier", _last_stats)
	elif not _show_new_record():
		death.call("show_stats", _last_stats)


func _on_victory_confirmed() -> void:
	victory.visible = false
	if not _show_new_record():
		death.call("show_stats", _last_stats)


func _show_new_record() -> bool:
	if not bool(_new_record.get("new_record", false)):
		return false
	var r := _new_record
	_new_record = {}
	new_record.call("show_record", int(r.get("rank", 1)), int(r.get("total", 1)))
	return true


func _on_new_record_confirmed() -> void:
	death.call("show_stats", _last_stats)


func _run_stats() -> Dictionary:
	var by_src: Variant = Run.get("damage_by_source")
	return {
		"time": D.run_timer(), "level": D.level(), "kills": D.kills(), "gold": D.gold(),
		"silver": D.silver(), "damage_dealt": Run.damage_dealt, "damage_taken": Run.damage_taken,
		"damage_by_source": by_src,
		"damage_added_at": Run.get("damage_added_at"), "mytime": MyTime.time,
		"character": Run.character, "tier": Run.tier, "map": Run.map_name,
		"weapons": D.weapons(), "tomes": D.tomes(), "items": D.items(),
	}


# ---------------------------------------------------------------- muis

func _acquire_mouse() -> void:
	if not _mouse_held:
		_prev_mouse = Input.mouse_mode
		_mouse_held = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _release_mouse() -> void:
	if _mouse_held:
		_mouse_held = false
		if _prev_mouse == Input.MOUSE_MODE_VISIBLE:
			return
		Input.mouse_mode = _prev_mouse
