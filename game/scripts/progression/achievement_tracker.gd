extends Node
## AchievementTracker (AchievementTracker.c) [B]: prestaties die door een gebeurtenis klaar zijn (geen statName). Elke
## controle roept Progress.try_unlock(naam) (= MyAchievements.TryUnlock); die slaat een prestatie die al klaar is over.
## Kind van de autoload Progress. Bron: AchievementTracker.c (Init 169-1636, handlers 3081-8794).
##
## Gebouwd: de controles die met de namaak al kunnen (Forest, de eindbaas, wapens, tomes, items, shrines, magnetron,
## level, tijd). Nog niet [O]: Desert/Graveyard/crypte (a_ninja, a_vlad, a_spaceNoodle, a_hatHeadset, a_scythe,
## a_hatSunglasses, a_pumpkin, a_potSteel, a_skin_*Crypt), hoeden (a_skin_megachadKevin: playerRenderer.currentHat),
## quest-pickups (a_luckTome, a_katana, a_shotgun: EffectManager.TrySpawn*Quest), Boombox (a_boombox), en de objecten
## die de namaak nog niet heeft (kooi a_monke, Bananarang, personage-gevechten a_bandit/a_bush, kikker-eieren,
## Skeleton King-standbeeld a_graveyard, Bob's lamp).
## a_armorTome (OnLevelUp, level >= 5000) kan nooit; die gaat via de stat sirOofieKills. a_kills5000, a_allQuests en
## a_unlockEverything staan uit in de data en kunnen dus nooit klaar (TryUnlock vindt ze niet) [B].

const TRACK_STATS := preload("res://scripts/progression/track_stats.gd")
const AURA_NO_DAMAGE_TIME := 120.0         # OnTick: vast getal (de data zegt 2 min) [B]
const SKIN_SPEEDRUN_TIME := 360.0          # GetSkinAchValue(Speedrun) = 6 min [B]
const WIZARD_HAT_LEVEL := 40               # a_wizardsHat: w.level > 40 (vast getal 0x28) [B]
const CHEESE_HAT_CHEESES := 7              # a_hatCheese: aantal MoldyCheese > 7 (vast getal) [B]
const CURSED_SWORD_TIME := 600.0           # a_corruptedSword: runTimer <= 600 [B]
## OnTomeAddedOrUpgraded: tome -> prestaties met "tome-level >= targetValue" [B] AT 6404-6966
const TOME_ACHIEVEMENTS := {
	"Agility": ["a_turboSocks"], "Cooldown": ["a_battery"], "Regeneration": ["a_leechingCrystal"], "Xp": ["a_echoShard"],
	"Attraction": ["a_shatteredKnowledge"], "Precision": ["a_sniperRifle"], "Blood": ["a_bloodMagic"],
	"Knockback": ["a_blackHole"], "Luck": ["a_dice"], "Damage": ["a_megachad"], "Thorns": ["a_athena"],
	"Cursed": ["a_cursedGloves"]}

# per run (OnRunStarted) [B] AT decl. 6-28
var no_damage_timer := 0.0
var has_taken_damage := false
var charged_shrines := 0
var charged_shrines_no_interruptions := 0
var total_charge_shrines := 0
# per stage (OnStageStarted) [B]
var consecutive_ice_crystal_cooks := 0
var consecutive_moldy_cheese_cooks := 0

var _targets: Dictionary = {}
# per kaart/stage (24-10, H1): niet elke tik opnieuw Run.map_data() en de doelen van de hoeden opzoeken
var _map_key := ""              # Run.map_name waarvoor _forest geldt
var _forest := false
var _hat_t1 := -1.0             # targetValue van a_hatTophat en a_hatTophatLong (-1 = nog niet opgezocht)
var _hat_t2 := -1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Events.stage_started.connect(_on_stage_started)
	Events.run_started.connect(_on_run_started)
	Events.tick.connect(_on_tick)
	Events.boss_defeated.connect(_on_boss_defeated)
	Events.player_level_up.connect(_on_level_up)
	Events.player_damaged.connect(_on_damage_taken)
	Events.player_inventory_initialized.connect(func(_inv: Node) -> void: no_damage_timer = 0.0)
	Events.stats_changed.connect(_on_stats_changed)
	Events.weapon_added.connect(func(id: String) -> void: on_weapon_added_or_upgraded(_weapon(id)))
	Events.tome_added.connect(_on_tome_added_or_upgraded)
	Events.item_added.connect(_on_item_added)


## targetValue uit de data (alleen ingeschakelde prestaties; anders 0).
func target(name: String) -> float:
	if not _targets.has(name):
		_targets[name] = float(Progress.achievement_data(name).get("targetValue", 0))
	return _targets[name]


func _try(name: String) -> void:
	if not Progress.has_achievement(name):
		Progress.try_unlock(name)


static func _character() -> String:
	return str(Run.character_data().get("eCharacter", Run.character))


static func _e_map() -> String:
	return str(Run.map_data().get("eMap", ""))


func _player() -> Node:
	var p: Node = Run.stage.get("player") if Run.stage and is_instance_valid(Run.stage) else null
	return p if p is Node and is_instance_valid(p) else null


func _weapon(id: String) -> Object:
	return Run.inventory.get_weapon(id) if Run.inventory and Run.inventory.has_method("get_weapon") else null


func _weapon_level(id: String) -> int:
	var w := _weapon(id)
	return int(w.get("level")) if w else 0


func _item_amount(id: String) -> int:
	return int(Run.inventory.item_amount(id)) if Run.inventory and Run.inventory.has_method("item_amount") else 0


func _tome_level(id: String) -> int:
	var ti: Object = Run.inventory.get("tome_inventory") if Run.inventory else null
	return int(ti.level_of(id)) if ti else 0


# ---------------------------------------------------------------- run en stage

## OnStageStarted [B] AT 3123-3328: per stage terug op 0; a_desert = stage 2 van Forest starten met Cl4nk.
func _on_stage_started(_i: int) -> void:
	_map_key = ""
	_hat_t1 = -1.0
	consecutive_ice_crystal_cooks = 0
	consecutive_moldy_cheese_cooks = 0
	if _e_map() == "Forest" and Run.stage_index == 1 and _character() == "Cl4nk":
		_try("a_desert")


## OnRunStarted [B] AT 3081-3120. De namaak bouwt de kaart (en de Charge Shrines) vóór A_RunStarted; het origineel
## telt ze bij A_ChargeShrineSpawned. Daarom hier de shrines die er al staan [A] (anders zou stage 1 op 0 beginnen).
func _on_run_started() -> void:
	_map_key = ""
	_hat_t1 = -1.0
	has_taken_damage = false
	charged_shrines = 0
	charged_shrines_no_interruptions = 0
	total_charge_shrines = get_tree().get_nodes_in_group("mb_charge_shrine").size()


## OnTick (MyTime.A_Tick, 50/s) [B] AT 3579-3770 en OnLateFixedUpdate 8601-8794 (hoge hoed).
func _on_tick() -> void:
	if not Run.in_run or Run.stage == null or not is_instance_valid(Run.stage):
		return
	var p := _player()
	if p and p.get("playing") == true:               # GameManager.isPlaying (testspeler zonder veld: null)
		no_damage_timer += MyTime.fixed_delta
		if no_damage_timer > AURA_NO_DAMAGE_TIME:
			_try("a_aura")
	var fs := MyTime.final_swarm_timer
	if fs > 0.0:
		if fs >= target("a_ghost"):
			_try("a_ghost")
		if fs >= target("a_bob") * 60.0:
			_try("a_bob")
		if fs >= target("a_soulHarvester") * 60.0:
			_try("a_soulHarvester")
	if Run.map_name != _map_key:
		_map_key = Run.map_name
		_forest = _e_map() == "Forest"
	if _forest:
		if _hat_t1 < 0.0:
			_hat_t1 = target("a_hatTophat")
			_hat_t2 = target("a_hatTophatLong")
		var kills: int = Progress.track.kills_now()     # ook de kills die TrackStats nog niet heeft doorgegeven
		if kills >= _hat_t1:
			_try("a_hatTophat")
		if kills >= _hat_t2:
			_try("a_hatTophatLong")


## OnDamageTaken (PlayerHealth.A_TakeDamage) [B].
func _on_damage_taken(_amount: float, _source: String) -> void:
	has_taken_damage = true
	no_damage_timer = 0.0


## OnStatUpdate (PlayerStatsNew.A_StatUpdate): MaxHealth -> a_chonkplate, Difficulty -> a_skuleg [B]. De namaak zegt
## niet welke stat veranderde (Events.stats_changed); dus beide controles bij elke wijziging [A].
func _on_stats_changed() -> void:
	if not Run.in_run:
		return
	var p := _player()
	var h: Object = p.get("health") if p else null
	if h and float(h.get("max_hp")) >= target("a_chonkplate"):
		_try("a_chonkplate")
	if PlayerStats.get_stat("Difficulty") * 100.0 >= target("a_skuleg"):
		_try("a_skuleg")


# ---------------------------------------------------------------- vijanden en bazen

## OnEnemyDied [B] AT 3773-4235. info komt van TrackStats (de bron van de dodelijke klap erbij).
func on_enemy_killed(info: Dictionary) -> void:
	var flags := int(info["flags"])
	var boss := (flags & TRACK_STATS.FLAG_ANY_BOSS) != 0
	var stage_boss := (flags & TRACK_STATS.FLAG_STAGE_BOSS) != 0
	var alive_for := MyTime.time - float(info["spawned_at"])
	if boss and not stage_boss and alive_for <= target("a_tacticalGlasses"):
		_try("a_tacticalGlasses")
	if stage_boss and alive_for <= target("a_bossBuster"):
		_try("a_bossBuster")
	# a_luckTome: kans 0,0001 per kill op een quest-pickup (EffectManager.TrySpawnLuckQuest) [B]; geen pickup in de namaak [O]
	var ch := _character()
	if ch == "Athena" and stage_boss and str(info["src"]) == "Aegis":
		_try("a_quinsMask")
	if str(info["name"]) == "GhostInvincible":
		_try("a_roberto")                         # Spooky Steve (crypte, Graveyard) [B]
	# teleportTime = de inspring-tijd van de vijand (EnemyManager.tp_time) [A]
	if ch == "Cl4nk" and boss and MyTime.time - (float(info["tp_time"]) + float(info["spawned_at"])) <= target("a_hatSheriff"):
		_try("a_hatSheriff")


## OnStageBossDefeated (InteractableBossSpawner én FinalFightController.A_BossDefeated) [B] AT 4238-4981.
## MapController.index = de stage van de baas, niet de tier (a_clank gaat ook in tier 2 en 3 open). In de eindbaas-stage
## blijft Run.stage_index 2; wat het origineel daar heeft is [O].
func _on_boss_defeated(_final: bool) -> void:
	if not Run.in_run:
		return
	var run_timer := MyTime.run_timer
	var ch := _character()
	var e_map := _e_map()
	var idx := Run.stage_index
	if run_timer <= target("a_cursedTome") * 60.0:
		_try("a_cursedTome")
	var skin := "a_skin_" + TRACK_STATS.lower_first(ch)
	if run_timer <= SKIN_SPEEDRUN_TIME:
		_try(skin + "Speedrun")
	if Run.final_boss_stage:
		_try(skin + "FinalBoss")
	if e_map == "Forest":
		_try(["a_clank", "a_robinette", "a_chadwell"][clampi(idx, 0, 2)])
	elif e_map == "Desert" and idx <= 1:
		_try(["a_ninja", "a_vlad"][maxi(idx, 0)])
	if not has_taken_damage:
		_try("a_holyBook")
	var em: Node = Run.stage.get("enemies") if Run.stage else null
	if em and em.has_method("boss_curses") and int(em.boss_curses()) >= target("a_speedBoi"):
		_try("a_speedBoi")
	var p := _player()
	var h: Object = p.get("health") if p else null
	if h and float(h.get("max_hp")) > 0.0 and float(h.get("hp")) / float(h.get("max_hp")) <= target("a_gamerGoggles") / 100.0:
		_try("a_gamerGoggles")
	if ch == "TonyMcZoom" and e_map == "Desert" and idx == 1:
		_try("a_spaceNoodle")
	var items: int = Run.inventory.item_inventory.items.size() if Run.inventory else 0
	if Progress.run_stats.get_stat("powerupsUsed") < 1 and items < 1 and charged_shrines < 1:
		_try("a_heroSword")
	if Run.final_boss_stage and ch == "Amog" and _item_amount("MoldyCheese") > CHEESE_HAT_CHEESES and _item_amount("Snek") > 0:
		_try("a_hatCheese")
	if Run.final_boss_stage and ch == "SirOofie" and e_map == "Forest" and _weapon_level("HeroSword") > 0 \
			and _weapon_level("CorruptSword") > 0 and _weapon_level("Scythe") > 0:
		_try("a_hatMedieval")


# ---------------------------------------------------------------- speler, wapens, tomes, items

## OnLevelUp [B] AT 5354-5505.
func _on_level_up(level: int) -> void:
	var ch := _character()
	if ch == "Vlad" and level >= target("a_bloodyCleaver"):
		_try("a_bloodyCleaver")
	if ch == "Calcium" and level >= target("a_demonicSoul"):
		_try("a_demonicSoul")


## OnWeaponAddedOrUpgraded (WeaponInventory.A_WeaponAdded) [B] AT 6195-6401. De namaak meldt een upgrade hier zelf
## (levelup_handler, interactable_unlock).
func on_weapon_added_or_upgraded(w: Object) -> void:
	if w == null or Run.inventory == null:
		return
	var id := str(w.get("id"))
	var lv := int(w.get("level"))
	if id == "Axe" and lv >= target("a_durationTome"):
		_try("a_durationTome")
	if id == "LightningStaff" and lv >= target("a_wirelessDaggers"):
		_try("a_wirelessDaggers")
	var ch := _character()
	if ch == "Vlad" and lv > WIZARD_HAT_LEVEL:
		_try("a_wizardsHat")
	var t := target("a_hatMagic")
	if ch == "Fox" and _weapon_level("FireStaff") >= t and _weapon_level("LightningStaff") >= t and _weapon_level("BloodMagic") >= t:
		_try("a_hatMagic")


## OnTomeAddedOrUpgraded (TomeInventory.A_TomeUpgrade) [B] AT 6404-6966: CheckAchievementValue = target <= tome-level.
func _on_tome_added_or_upgraded(e_tome: String) -> void:
	for a in TOME_ACHIEVEMENTS.get(e_tome, []):
		if _tome_level(e_tome) >= target(a):
			_try(a)
	if e_tome in ["Agility", "Cooldown"]:
		var t := target("a_turboSkates")
		if _tome_level("Agility") >= t and _tome_level("Cooldown") >= t:
			_try("a_turboSkates")
	if e_tome == "Cursed" and MyTime.run_timer <= CURSED_SWORD_TIME and _tome_level("Cursed") >= target("a_corruptedSword"):
		_try("a_corruptedSword")


## OnItemAdded [B] AT 6969-7132.
func _on_item_added(e_item: String) -> void:
	if e_item == "LeechingCrystal" and _item_amount("LeechingCrystal") >= target("a_kevin"):
		_try("a_kevin")
	if e_item == "Pot" and _character() == "Roberto" and _item_amount("Pot") >= target("a_hatPot"):
		_try("a_hatPot")


# ---------------------------------------------------------------- interactables

## OnPotBroken (TrackStats.A_PotBroken): 20 potten in één run [B] AT 7135-7202.
func on_pot_broken() -> void:
	if Progress.run_stats.get_stat("potsBroken") >= target("a_xpTome"):
		_try("a_xpTome")


## OnChargeShrineSpawned [B] AT 5735-5764.
func on_charge_shrine_spawned() -> void:
	total_charge_shrines += 1


## OnShrineCharged(notInterrupted) [B] AT 5508-5732: alle shrines van de run geladen (a_suckyMagnet); vanaf stage 3
## alle zonder onderbreking (a_chaosTome).
func on_shrine_charged(not_interrupted: bool) -> void:
	charged_shrines += 1
	if not_interrupted:
		charged_shrines_no_interruptions += 1
	if total_charge_shrines <= charged_shrines:
		_try("a_suckyMagnet")
	if Run.stage_index > 1 and total_charge_shrines <= charged_shrines_no_interruptions:
		_try("a_chaosTome")


## OnMicrowaveUsed(EItem) [B] AT 5767-6002: drie keer achter elkaar hetzelfde item koken.
func on_microwave_used(e_item: String) -> void:
	if e_item == "IceCrystal":
		consecutive_ice_crystal_cooks += 1
		if consecutive_ice_crystal_cooks >= target("a_noelle"):
			_try("a_noelle")
	else:
		consecutive_ice_crystal_cooks = 0
	if e_item == "MoldyCheese":
		consecutive_moldy_cheese_cooks += 1
		if consecutive_moldy_cheese_cooks >= target("a_poisonGloves"):
			_try("a_poisonGloves")
	else:
		consecutive_moldy_cheese_cooks = 0


## MainMenu.A_MenuOpened -> CheckCrownAchievement [B] AT 8457-8598: elk personage rang >= 100. De rang verandert alleen
## bij game over; de namaak controleert daar en na het laden [A] (zelfde uitkomst als bij het openen van het menu).
func check_crown() -> void:
	if Progress.has_achievement("a_hatCrown"):
		return
	for e in Data.enum_values("ECharacter").values():
		if Progress.character_rank(str(e)) < 100:
			return
	_try("a_hatCrown")
