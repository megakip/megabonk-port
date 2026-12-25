extends Node
## De run: keuzes uit het menu (RunConfig) en de route door de stages (MapController, doc 4 en doc 3 §1.1).
##   tier-index T speelt de stages 0..T; de laatste stage van tier 3 (T = 2) voert naar de eindbaas.
## De inventaris (wapens, tomes, items, goud, XP) leeft hier, zodat hij de scènewissel naar de volgende
## stage overleeft (MapController.inventory).

const SCENE_MENU := "res://scenes/menu/main_menu.tscn"
const SCENE_LOADING := "res://scenes/loading/loading.tscn"
const SCENE_STAGE := "res://scenes/stage/stage.tscn"
const SCENE_FINAL_BOSS := "res://scenes/stage/final_boss.tscn"
const INVENTORY_SCRIPT := "res://scripts/progression/player_inventory.gd"
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # meetregels (Switch, --perf-log)

var character := "Fox"          # CharacterData-naam
var map_name := "MapForest"     # MapData-naam
var tier := 0                   # mapTierIndex 0, 1 of 2 (menu: Tier 1-3)
var challenge := ""             # ChallengeData-naam of ""
var stage_index := -1
var in_run := false
var final_boss_stage := false
var inventory: Node = null      # PlayerInventory (scripts/progression/player_inventory.gd)
var stage: Node = null          # de huidige stage (scripts/stage/stage.gd): stage.player, .enemies, .map, .pickups, .ui
var autotest := false           # "-- --autotest": schermen kiezen zelf, zie scripts/tools/autotest.gd

# statistieken voor het eindscherm
var kills := 0
var elite_kills := 0
var damage_dealt := 0.0
var damage_by_source := {}      # bron (wapen/item) -> schade, voor het sterfscherm
var damage_added_at := {}       # bron -> MyTime.time van de eerste treffer (DPS op het sterfscherm)
var damage_taken := 0.0
var victory := false
var next_scene := ""
var transition: CanvasLayer = null   # schermovergang (scripts/ui/transition_ui.gd), blijft bestaan over scènes heen
## AchievementTracker.hasSpawnedLuckTomeQuest [B]: de Luck Tome-quest kwam deze run al (map.gd quest_on_kill; terug op
## false bij OnRunStarted = start_new_run)
var quest_luck_spawned := false

## Opruimen in stukken tijdens het zwart (EIGEN KEUZE, megakip 19-10: prestaties eerst). Het origineel laat de oude stage
## doorlopen tot de nieuwe scène laadt [B] (TransitionUI: 0,5 s naar zwart, 0,5 s zwart, dan laden). Hier gaat de stage
## uit de boom zodra het scherm helemaal zwart is (beeld A: alles stopt, niets wordt nog getekend), en de delen worden
## daarna één per beeld vrijgegeven; de rest bij het laden. Op de Switch was het afbreken één beeld van 0,94-2,32 s
## (8-11k nodes) en bij het portaal 4,33 s zonder laad-boost [M] Switch-test 4; nu valt een deel van dat werk in de
## 0,5 s zwart, met de boost al aan. Wat je verliest: ~0,5 s spel achter het zwart (onzichtbaar). Uit met
## `-- --no-split-teardown` (meten: Bench naar_menu / naar_stage2).
const TEARDOWN_ORDER := ["ui", "pickups", "map", "enemies", "player"]
var _td_armed := false               # een overgang loopt: zodra het zwart is begint het opruimen
var _td_stage: Node = null           # de stage uit de boom (nog niet helemaal vrijgegeven)
var _td_parts: Array = []            # nog vrij te geven delen (namen van stage-velden)
var _td_inv_mode: Node.ProcessMode = Node.PROCESS_MODE_INHERIT   # process_mode van de inventaris vóór het opruimen
var _td_inv_set := false             # de inventaris staat stil door het opruimen
var _boost_said := false             # "[nx] boost 1" is voor deze overgang al gezegd
var _td_log := PackedStringArray()   # meetregel "Run: opruimen ..." (Switch of --perf-log): ms per stap


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	autotest = "--autotest" in OS.get_cmdline_user_args()
	transition = (preload("res://scripts/ui/transition_ui.gd") as GDScript).new()
	transition.name = "TransitionUI"
	add_child(transition)
	Events.enemy_died.connect(_on_enemy_died)
	set_process(false)


func map_data() -> Dictionary:
	return Data.so("MapData", map_name)


func character_data() -> Dictionary:
	return Data.so("CharacterData", character)


func stage_data() -> Dictionary:
	var stages: Array = map_data().get("stages", [])
	if stage_index < 0 or stage_index >= stages.size():
		return {}
	return Data.ref(stages[stage_index])


## IsTierFinalStage: index == mapTierIndex.
func is_tier_final_stage() -> bool:
	return stage_index == tier


## IsLastStage: de laatste stage van de map (alleen daar staat het portaal naar de eindbaas).
func is_last_stage() -> bool:
	return stage_index == map_data().get("stages", []).size() - 1


func start_new_run(p_character: String, p_map: String, p_tier: int, p_challenge := "") -> void:
	character = p_character
	map_name = p_map
	tier = p_tier
	challenge = p_challenge
	stage_index = -1
	final_boss_stage = false
	in_run = true
	victory = false
	kills = 0
	elite_kills = 0
	damage_dealt = 0.0
	damage_by_source = {}
	damage_added_at = {}
	damage_taken = 0.0
	quest_luck_spawned = false
	PlayerStats.reset()
	PlayerStats.set_source("character", character_data().get("statModifiers", []))
	MyTime.on_new_run()
	if inventory:
		inventory.queue_free()
		inventory = null
	if ResourceLoader.exists(INVENTORY_SCRIPT):
		inventory = (load(INVENTORY_SCRIPT) as GDScript).new()
		inventory.name = "Inventory"
		add_child(inventory)
		if inventory.has_method("start_run"):
			inventory.start_run(character_data())
	load_next_stage()


## Schade die een wapen of item heeft gedaan (combat.gd na EnemyManager.damage).
func add_damage(source: String, amount: float) -> void:
	damage_dealt += amount
	if source != "":
		if not damage_added_at.has(source):
			damage_added_at[source] = MyTime.time
		damage_by_source[source] = float(damage_by_source.get(source, 0.0)) + amount


func load_next_stage() -> void:
	stage_index += 1
	final_boss_stage = false
	_goto(SCENE_STAGE)


func load_final_stage() -> void:
	final_boss_stage = true
	_goto(SCENE_FINAL_BOSS)


func end_run(p_victory: bool) -> void:
	victory = p_victory
	in_run = false
	Events.game_over.emit(p_victory)


func back_to_menu() -> void:
	in_run = false
	MyTime.unpause()
	_teardown_finish()
	get_tree().change_scene_to_file(SCENE_MENU)


## DeathScreen.GoToMenu = TransitionUI.LoadMenu [B]: 0,5 s naar zwart, 0,5 s zwart, dan het menu laden, 1,0 s terug.
## De boom is dan gepauzeerd (dood, pauzemenu): de overgang loopt toch. false = er liep al een overgang, niets gedaan.
## (Uitzondering in het origineel: GameManager aanwezig, MapController.index == 0 en een bewaarde instelling == 1:
## LoadingScreen.LoadInstant zonder overgang; wat die instelling is, is [O].)
func go_to_menu() -> bool:
	if transition.is_transitioning():
		return false
	_arm_teardown()
	# lader: laad-boost aan zodra het zwart is (_teardown_start, of hier als er geen stage was); main_menu.gd zet hem uit
	transition.start(back_to_menu, true)
	return true


## MapController.LoadNextStage / LoadFinalStage: TransitionUI.DoTransition(laad LoadingScreen, 0,5, 0,5) [B].
## De klokken van de oude stage lopen tijdens de overgang door (in het origineel worden ze pas in de nieuwe
## scène teruggezet: GameManager.Start → MyTime.OnNewStageStarted).
func _goto(scene: String) -> void:
	next_scene = scene
	_arm_teardown()
	transition.start(_load_scene_now)


## "[nx] boost 1" vóór change_scene_to_file (Switch-test 4: bij het portaal kwam de boost pas in loading.gd _ready, na
## het opruimen van ~11.400 nodes op 1020 MHz: 4,33 s bevroren [M]); loading.gd zegt het nog eens (de lader: "already").
func _load_scene_now() -> void:
	MyTime.on_new_stage()
	_teardown_finish()
	get_tree().change_scene_to_file(SCENE_LOADING)


# ------------------------------------------------------------------------------------- opruimen in stukken (zie boven)
func _arm_teardown() -> void:
	_boost_said = false
	if stage == null or not is_instance_valid(stage) or "--no-split-teardown" in OS.get_cmdline_user_args():
		return
	_td_armed = true
	set_process(true)


func _process(_d: float) -> void:
	if _td_armed:
		var r: Variant = transition.get("_rect") if transition else null
		if r is CanvasItem and (r as CanvasItem).modulate.a >= 0.999:
			_teardown_start()
		return
	if _td_parts.is_empty() or _td_stage == null or not is_instance_valid(_td_stage):
		set_process(false)
		return
	var pname := str(_td_parts.pop_front())
	var part: Variant = _td_stage.get(pname)
	if part is Node and is_instance_valid(part):
		var t0 := Time.get_ticks_usec()
		(part as Node).free()
		_td_log.append("%s %d" % [pname, (Time.get_ticks_usec() - t0) / 1000])


## Het scherm is zwart: de stage uit de boom (beeld A). Dan loopt er niets meer van de stage en tekent hij niets meer;
## Run.stage wordt null (stage.gd _exit_tree, ook de globale koppelingen weg).
func _teardown_start() -> void:
	_td_armed = false
	var st: Node = stage
	if st == null or not is_instance_valid(st) or not st.is_inside_tree():
		return
	_boost(true)
	var pl := get_node_or_null("/root/Settings/PerfLog")
	if pl and pl.has_method("stage_leaving"):
		pl.call("stage_leaving")
	if inventory and is_instance_valid(inventory):
		_td_inv_mode = inventory.process_mode
		_td_inv_set = true
		inventory.process_mode = Node.PROCESS_MODE_DISABLED     # de wapens en items niet tikken zonder stage
	_td_stage = st
	_td_parts = TEARDOWN_ORDER.duplicate()
	_td_log.clear()
	var t0 := Time.get_ticks_usec()
	st.get_parent().remove_child(st)
	_td_log.append("uit de boom %d" % ((Time.get_ticks_usec() - t0) / 1000))
	set_process(true)


## Vlak voor het laden van de volgende scène: wat van de oude stage over is vrijgeven, de inventaris weer laten tikken
## en de laad-boost (als die nog niet gezegd is).
func _teardown_finish() -> void:
	_td_armed = false
	_td_parts.clear()
	if _td_stage != null and is_instance_valid(_td_stage):
		var t0 := Time.get_ticks_usec()
		_td_stage.free()
		_td_log.append("rest %d" % ((Time.get_ticks_usec() - t0) / 1000))
	_td_stage = null
	if not _td_log.is_empty() and PERF_LOG.log_on():
		print("Run: opruimen in stukken (ms): %s" % ", ".join(_td_log))
	_td_log.clear()
	if _td_inv_set and inventory and is_instance_valid(inventory):
		inventory.process_mode = _td_inv_mode
	_td_inv_set = false
	_boost(true)
	set_process(false)


## Laad-boost van de Switch-lader (afspraak C6, alleen switch_nx): "[nx] boost 1" één keer per overgang.
func _boost(on: bool) -> void:
	if not OS.has_feature("switch_nx") or (on and _boost_said):
		return
	_boost_said = on
	print("[nx] boost %d" % int(on))


func _on_enemy_died(_id: int, _pos: Vector3, _name: String, flags: int) -> void:
	kills += 1
	if flags & 1:
		elite_kills += 1
