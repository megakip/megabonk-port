extends Node
## TrackStats (TrackStats.c, StatTrackingUtility.c) [B]: hoogt de stats op bij gebeurtenissen in de run. Elke
## ophoging gaat naar de levenslange stats (Progress.add_stat, stats.json) én naar de run (Progress.run_stats), via
## Progress.track_stat (= TrackStats.AddValue). Kind van de autoload Progress; leeft de hele sessie (Progression.Init).
##
## Wat hier luistert (Events) en wat de namaak-onderdelen zelf melden (directe aanroep, zie "Bewaarde voortgang" in
## CONTRACTS.md):
##   hier:   enemy_died (kills en alles daaromheen), enemy_damaged (crits), enemy_hit_source (bron van de dodelijke klap),
##           xp_added, item_added, player_evaded, player.health.took_damage (armor) en aegis_used, interacted
##           ("ChallengeCompleted"), kinderen van de stage (projectielen)
##   gemeld: goud (player_inventory.change_gold), potten, Shrine of Succ, Charge Shrine, kist gekocht, Shady Guy, magnetron,
##           power-ups, Ice Cube, Kevin, Moldy Cheese (scripts/progression/...)
## Nog niet bij te houden in de namaak [O]: wallhugs (PlayerMovement.CheckFallDamageBug), lifestealHealing (geen
## lifesteal-signaal), killsInTornadoWithTornado (de speler raakt de tornado niet: isTouchingTornado ontbreekt),
## shrineChargeSandstorm (Desert).
##
## Gebundeld tellen (24-10, Switch-test 5, stap H1) [A]: de stats die bij elke kill, crit, XP-opname, munt en projectiel
## stijgen worden eerst in eigen tellers (PackedInt32Array, de namen één keer gemaakt) opgeteld en pas doorgegeven aan
## Progress.track_stat (flush_counts) als Progress de stat-prestaties nakijkt (hooguit 1x per seconde, meteen als er een
## tijd niets was), bij pauze, dood, baas, nieuwe run, opslaan, afsluiten en als iemand Progress.stat/run_stat leest.
## Zo zijn de waarden voor elke lezer gelijk aan die van de directe manier (zelfde sommen, zelfde volgorde van eerst
## aanraken); alleen de rekentijd per kill is lager. De stats die zelden stijgen (potten, kisten, ...) gaan nog direct.

const SKELETONS := ["Skeleton", "SkeletonDusty", "ArmoredSkeleton", "GoldenSkeleton", "XpSkeleton", "ArmoredSkeletonDusty"]  # STU cctor [B]
const GOBLINS := ["Goblin", "GoblinStrong", "GoblinTank"]     # STU cctor [B]
const WISPS := ["Wisp"]                                        # STU cctor [B]
const FLAG_ELITE := 1
const FLAG_STAGE_BOSS := 4
const FLAG_ANY_BOSS := 54                  # Enemy.IsBoss: Boss | StageBoss | SummonerMiniboss | FinalBoss [B]
const TORNADO_SOURCE := "Tornado"          # EWeapon 13 [B] cctor
const MINES_SOURCE := "Mine"               # EWeapon 20 [B] cctor
const THORNS_SOURCE := "Thorns"            # PlayerHealth.thornsDamageSource [B]
const QUINS_MASK_SOURCE := "QuinsMask"     # ItemQuinsMask.damageSource = EItem 80 [B]
## DamageContainer zonder bron (Enemy.EnemyDied() en kill_all): de const in DamageContainer heet "Unkown" [B]/[A]
const UNKNOWN_SOURCE := "Unkown"
## ShadyGuy-zeldzaamheid -> stat (OnShadyGuyUsed) [B]; Corrupted en Quest tellen niet
const SHADY := {"Common": "shadyGuysBlack", "Rare": "shadyGuysBlue", "Epic": "shadyGuysPink", "Legendary": "shadyGuysGold"}
## Pickup.A_PickupTriggered telt als power-up behalve Xp, Gold en Silver (nonPowerupPickups) [B]
const NON_POWERUPS := ["Xp", "Gold", "Silver"]

## De vaste tellers (index = plek in deze lijst, zie C_*), in de volgorde waarin OnEnemyDied ze aanraakt.
const FIXED_STATS := ["kills", "eliteKills", "minibossKills", "minibossKillsCalcium", "bossKills", "finalBossKills",
	"skeletonKills", "goblinKills", "lightningKills", "fireKills", "cactusKillsWithThorns", "quinsMaskKillsAsAthena",
	"birdoFlyingMinesKills", "foxWispsKills", "standingStillKills", "crits", "projectilesFired", "goldEarned", "goldSpent",
	"xpGained"]
const C_KILLS := 0
const C_ELITE := 1
const C_MINIBOSS := 2
const C_MINIBOSS_CALCIUM := 3
const C_BOSS := 4
const C_FINAL_BOSS := 5
const C_SKELETON := 6
const C_GOBLIN := 7
const C_LIGHTNING := 8
const C_FIRE := 9
const C_CACTUS := 10
const C_QUINS := 11
const C_BIRDO := 12
const C_WISPS := 13
const C_STILL := 14
const C_CRITS := 15
const C_PROJ := 16
const C_GOLD_EARNED := 17
const C_GOLD_SPENT := 18
const C_XP := 19
## Wat een vijandsoort is, één keer bepaald (bits in de info van _en_info)
const EB_SKELETON := 1
const EB_GOBLIN := 2
const EB_WISP := 4
const EB_CACTUS := 8
const EB_GHOST := 16

## Vijanden die deze beeldstap stierven en waarvan de bron (en het element) van de dodelijke klap nog binnenkomt.
## In de namaak vuurt Events.enemy_died midden in EnemyManager._damage_slot, vóór enemy_hit_source van dezelfde klap,
## en Combat.deal geeft het element pas daarna aan de items. Daarom: verzamelen en aan het eind van de beeldstap
## verwerken (alles gebeurt nog in dezelfde beeldstap) [A].
## id -> [vijandsoort-info, flags, bron, element, bron_bekend (, info-Dictionary: alleen bazen en GhostInvincible)]
var _pending: Dictionary = {}
var _flush_queued := false
var _enemy_names: Dictionary = {}         # EnemyData-naam -> EEnemy-naam (enemyData.enemyName)
var _en_info: Dictionary = {}             # EnemyData-naam -> [teller van "<naam>Kills", EB_-bits, EEnemy-naam]
var _src_ix: Dictionary = {}              # bron -> teller van "<bron>Kills"
var _avg_velocity := 0.0                  # PlayerMovement.avgVelocity: (|v| + avg) / 2 per natuurkundestap [B]
var _blood_magic_stacks := 0              # zie _count_blood_magic
var _blood_magic_weapon: Object = null
# de tellers
var _cn := PackedInt32Array()             # waarde per teller
var _cn_names := PackedStringArray()      # stat-naam per teller
var _cn_ix: Dictionary = {}               # stat-naam -> teller
var _tl := PackedInt32Array()             # tellers met een waarde, in de volgorde van eerst aanraken (leeg = niets te doen)
var _tl_vol := false                      # Progress.volatile toen de eerste teller van deze ronde omhoog ging
var _ch_key := ""                         # Run.character waarvoor _ch_val en _ch_ix gelden
var _ch_val := ""
var _ch_ix := -1
var _proj_new: Array = []                 # projectielen die dit beeld als kind van de stage kwamen
var _proj_queued := false
const _EMPTY: Array = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for n in FIXED_STATS:
		_cn_ix[n] = _cn_names.size()
		_cn_names.append(n)
		_cn.append(0)
	Events.enemy_died.connect(_on_enemy_died)
	Events.enemy_damaged.connect(_on_enemy_damaged)
	Events.enemy_hit_source.connect(_on_hit_source)
	Events.xp_added.connect(_on_xp_added)
	Events.item_added.connect(_on_item_added)
	Events.player_evaded.connect(_on_evaded)
	Events.player_spawned.connect(_on_player_spawned)
	Events.stage_started.connect(_on_stage_started)
	Events.interacted.connect(_on_interacted)
	Events.tick.connect(_on_tick)
	Events.run_started.connect(_on_run_started)


func _track(name: String, amount: int) -> void:
	Progress.track_stat(name, amount)


## lowerFirst: eerste letter klein (StatTrackingUtility.GetKeyKills*) [B].
static func lower_first(s: String) -> String:
	return s if s == "" else s.substr(0, 1).to_lower() + s.substr(1)


static func character() -> String:
	return str(Run.character_data().get("eCharacter", Run.character))


func enemy_name(data_name: String) -> String:
	if not _enemy_names.has(data_name):
		_enemy_names[data_name] = str(Data.so("EnemyData", data_name).get("enemyName", data_name))
	return _enemy_names[data_name]


# ---------------------------------------------------------------- tellers (gebundeld tellen)

## De teller van een stat-naam (nieuwe tellers komen achteraan).
func _ix(stat_name: String) -> int:
	var i: int = _cn_ix.get(stat_name, -1)
	if i < 0:
		i = _cn_names.size()
		_cn_names.append(stat_name)
		_cn.append(0)
		_cn_ix[stat_name] = i
	return i


## Teller i gaat voor het eerst omhoog sinds de laatste doorgave: onthoud de volgorde van eerst aanraken.
func _first(i: int) -> void:
	if _tl.is_empty():
		_tl_vol = Progress.volatile
	_tl.append(i)


func _bump(i: int, n: int) -> void:
	if n <= 0:
		return
	if _cn[i] == 0:
		_first(i)
	_cn[i] += n


func has_pending() -> bool:
	return not _tl.is_empty()


## Zit er een teller bij met een stat-prestatie die nog niet klaar is (Progress._stat_trackers: statName -> prestaties)?
func touches_tracked(trackers: Dictionary) -> bool:
	for i in _tl:
		if trackers.has(_cn_names[i]):
			return true
	return false


## Geef alle tellers door aan Progress.track_stat (levenslang én deze run), in de volgorde van eerst aanraken. Tellers van een
## gemeten Bench-run (Progress.volatile was toen aan, nu niet meer: de save is teruggezet) vervallen, zoals de directe stats.
func flush_counts() -> void:
	if _tl.is_empty():
		return
	var tl := _tl
	_tl = PackedInt32Array()
	if _tl_vol and not Progress.volatile:
		for i in tl:
			_cn[i] = 0
		return
	for i in tl:
		var n := _cn[i]
		_cn[i] = 0
		Progress.track_stat(_cn_names[i], n)


## Weggooien zonder door te geven (Progress.reset / opnieuw laden: de stats worden toch vervangen).
func discard_counts() -> void:
	for i in _tl:
		_cn[i] = 0
	_tl = PackedInt32Array()


## Kills van deze run, ook wat nog niet naar Progress is doorgegeven (voor AchievementTracker.OnTick).
func kills_now() -> int:
	return Progress.run_stats.get_stat("kills") + _cn[C_KILLS]


func _on_run_started() -> void:
	_ch_key = ""          # het personage (en zijn data) kan veranderd zijn


## De teller van "<personage>Kills" voor het huidige personage (één keer per personage opgezocht).
func _character_ix() -> int:
	var key := Run.character
	if key != _ch_key or _ch_ix < 0:
		_ch_key = key
		_ch_val = character()
		_ch_ix = _ix(lower_first(_ch_val) + "Kills")
	return _ch_ix


func _src_index(src: String) -> int:
	var i: int = _src_ix.get(src, -1)
	if i < 0:
		i = _ix(lower_first(src) + "Kills")
		_src_ix[src] = i
	return i


func _make_en_info(data_name: String) -> Array:
	var en := enemy_name(data_name)
	var bits := 0
	if en in SKELETONS:
		bits |= EB_SKELETON
	if en in GOBLINS:
		bits |= EB_GOBLIN
	if en in WISPS:
		bits |= EB_WISP
	if en == "CactusShooter":
		bits |= EB_CACTUS
	if en == "GhostInvincible":
		bits |= EB_GHOST
	var ei := [_ix(lower_first(en) + "Kills"), bits, en]
	_en_info[data_name] = ei
	return ei


# ---------------------------------------------------------------- vijanden (OnEnemyDied, OnEnemyDamage)

func _on_enemy_died(id: int, _pos: Vector3, data_name: String, flags: int) -> void:
	var ei: Array = _en_info.get(data_name, _EMPTY)
	if ei.is_empty():
		ei = _make_en_info(data_name)
	var rec: Array = [ei, flags, "", "", false]
	if (flags & FLAG_ANY_BOSS) != 0 or (int(ei[1]) & EB_GHOST) != 0:
		# AchievementTracker.on_enemy_killed doet alleen iets voor bazen en GhostInvincible: alleen die krijgen de volle info
		# met spawnmoment en teleporttijd (a_tacticalGlasses, a_bossBuster, a_hatSheriff, a_roberto)
		var info := {"id": id, "name": ei[2], "flags": flags, "src": "", "el": "", "has_src": false,
			"spawned_at": MyTime.time, "tp_time": 0.0}
		var em: Node = Run.stage.get("enemies") if Run.stage and is_instance_valid(Run.stage) else null
		if em is Object and is_instance_valid(em) and em.has_method("id_to_slot_any"):
			var s: int = em.id_to_slot_any(id)
			if s >= 0:
				info["spawned_at"] = float(em.spawned_at[s])
				info["tp_time"] = float(em.tp_time[s])
		rec.append(info)
	_pending[id] = rec
	if not _flush_queued:
		_flush_queued = true
		_flush.call_deferred()


## De klap die de vijand doodde: Events.enemy_hit_source komt direct na enemy_died (zelfde _damage_slot).
func _on_hit_source(id: int, _amount: float, source: String) -> void:
	var p: Variant = _pending.get(id)
	if p == null or p[4]:
		return
	p[2] = source
	p[4] = true
	if source == "Burn":
		p[3] = "Fire"          # brandtik in EnemyManager._debuff_my_tick: element Fire [B] (namaak)


## Combat.deal -> ItemInventory.damage_dealt: de hele schade-container (met element) van een wapen- of itemklap.
func on_damage_dealt(dc: Dictionary) -> void:
	var p: Variant = _pending.get(int(dc.get("enemy_id", -1)))
	if p == null:
		return
	p[2] = str(dc.get("source", ""))
	p[4] = true
	p[3] = str(dc.get("element", ""))


func _flush() -> void:
	_flush_queued = false
	var list := _pending
	_pending = {}
	var ch_ix := _character_ix()
	var ch := _ch_val
	var still := false              # PlayerMovement.avgVelocity < 0,1 (staat hier voor het hele beeld gelijk)
	if _avg_velocity < 0.1:
		still = _player() != null
	for id in list:
		var rec: Array = list[id]
		var ei: Array = rec[0]
		var flags: int = rec[1]
		var src: String = rec[2] if rec[4] else UNKNOWN_SOURCE
		if rec.size() > 5:
			var info: Dictionary = rec[5]
			info["src"] = src
			info["el"] = rec[3]
			info["has_src"] = rec[4]
			Progress.tracker.on_enemy_killed(info)      # AchievementTracker meldt zich eerder aan (Progression.Init) [B]
		# TrackStats.OnEnemyDied (A_EnemyDied) [B] TS 3137-3702, in dezelfde volgorde als de directe stats
		var bits: int = ei[1]
		if _cn[C_KILLS] == 0:
			_first(C_KILLS)
		_cn[C_KILLS] += 1
		var stage_boss := (flags & FLAG_STAGE_BOSS) != 0
		if (flags & FLAG_ELITE) != 0:
			if _cn[C_ELITE] == 0:
				_first(C_ELITE)
			_cn[C_ELITE] += 1
		if (flags & FLAG_ANY_BOSS) != 0 and not stage_boss:
			_bump(C_MINIBOSS, 1)
			if ch == "Calcium":
				_bump(C_MINIBOSS_CALCIUM, 1)
		if stage_boss:
			_bump(C_BOSS, 1)                  # alleen stage-bazen (ook de eindbaas: vlag StageBoss) [B]
			if Run.final_boss_stage:
				_bump(C_FINAL_BOSS, 1)         # MapController.isFinalBossStage [B]
		if bits & EB_SKELETON:
			if _cn[C_SKELETON] == 0:
				_first(C_SKELETON)
			_cn[C_SKELETON] += 1
		if bits & EB_GOBLIN:
			if _cn[C_GOBLIN] == 0:
				_first(C_GOBLIN)
			_cn[C_GOBLIN] += 1
		# per vijand; "skeletonKills"/"goblinKills" botsen met de stats hierboven: een gewone Skeleton telt dubbel [B]
		var k: int = ei[0]
		if _cn[k] == 0:
			_first(k)
		_cn[k] += 1
		if src != "":
			k = _src_index(src)             # bv. swordKills, rocketsKills, poisonKills
			if _cn[k] == 0:
				_first(k)
			_cn[k] += 1
			var el: String = rec[3]
			if el == "Lightning":
				_bump(C_LIGHTNING, 1)
			elif el == "Fire":
				_bump(C_FIRE, 1)
			if src == THORNS_SOURCE and (bits & EB_CACTUS) != 0:
				_bump(C_CACTUS, 1)
			if src == QUINS_MASK_SOURCE and ch == "Athena":
				_bump(C_QUINS, 1)
			if src == MINES_SOURCE and ch == "Birdo":
				_bump(C_BIRDO, 1)               # geen "in de lucht"-controle in de code [B]
		if (bits & EB_WISP) != 0 and ch == "Fox":
			_bump(C_WISPS, 1)                   # de kaart wordt niet gecontroleerd [B]
		if still:
			_bump(C_STILL, 1)
		# killsInTornadoWithTornado: playerMovement.isTouchingTornado bestaat niet in de namaak [O]
		if _cn[ch_ix] == 0:                     # GetKeyKillsCharacter, bv. foxKills, sirOofieKills [B]
			_first(ch_ix)
		_cn[ch_ix] += 1
	_count_blood_magic()


## OnEnemyDamage (Enemy.A_Damage, ook de dodelijke klap): crits + 1 [B].
func _on_enemy_damaged(_id: int, _amount: float, crit: bool) -> void:
	if crit:
		if _cn[C_CRITS] == 0:
			_first(C_CRITS)
		_cn[C_CRITS] += 1


## WeaponPassiveBloodMagic.OnEnemyDied: MyStats.AddValue(bloodMagicProcs, 1) bij een gelukte worp [B]. De worp zit in
## scripts/combat (weapon_base.gd); hier telt de groei van passive_stacks (+1 per worp) [A].
func _count_blood_magic() -> void:
	var w: Object = Run.inventory.get_weapon("BloodMagic") if Run.inventory and Run.inventory.has_method("get_weapon") else null
	if w == null:
		return
	if w != _blood_magic_weapon:
		_blood_magic_weapon = w
		_blood_magic_stacks = 0
	var st := int(w.get("passive_stacks"))
	if st > _blood_magic_stacks:
		Progress.add_stat("bloodMagicProcs", st - _blood_magic_stacks)   # alleen levenslang [B]
	_blood_magic_stacks = st


# ---------------------------------------------------------------- speler

func _player() -> Node:
	var p: Node = Run.stage.get("player") if Run.stage and is_instance_valid(Run.stage) else null
	return p if p is Node and is_instance_valid(p) else null


func _on_tick() -> void:
	var p := _player()
	if p is CharacterBody3D:
		_avg_velocity = ((p as CharacterBody3D).velocity.length() + _avg_velocity) / 2.0


func _on_player_spawned(player: Node) -> void:
	_avg_velocity = 0.0
	var h: Node = player.get("health") if player else null
	if h == null:
		return
	if h.has_signal("took_damage") and not h.is_connected("took_damage", _on_took_damage):
		h.connect("took_damage", _on_took_damage)
	if h.has_signal("aegis_used") and not h.is_connected("aegis_used", _on_aegis_used):
		h.connect("aegis_used", _on_aegis_used)


## OnPlayerTakeDamage (A_TakeDamage) [B]: damageReductionArmor += geblokt; als Sir Oofie ook ...AsKnight.
func _on_took_damage(dc: Dictionary, _shield_hit: bool) -> void:
	var blocked := int(dc.get("damage_blocked_by_armor", 0))
	if blocked > 0:
		_track("damageReductionArmor", blocked)
		if character() == "SirOofie":
			_track("damageReductionArmorAsKnight", blocked)


## PlayerHealth.UseAegis: MyStats.AddValue(aegisBlocks, 1), ook bij "Weak Block" [B]. Alleen levenslang.
func _on_aegis_used(_dc: Dictionary) -> void:
	Progress.add_stat("aegisBlocks", 1)


func _on_evaded() -> void:
	_track("evades", 1)


func _on_xp_added(amount: int) -> void:
	_bump(C_XP, amount)


## OnItemAdded (ItemInventory.A_ItemAdded): elke AddItem, ook een extra stapel [B].
func _on_item_added(_eitem: String) -> void:
	_track("itemsPickedUp", 1)


## OnGoldChange (PlayerInventory.A_GoldChange) [B]: het verschil van het afgeronde goud; < 1 (ook 0) = goldSpent.
func on_gold_change(before: float, after: float) -> void:
	var amount := int(XpUtility.round_half_even(after)) - int(XpUtility.round_half_even(before))
	if amount < 1:
		if amount == 0:
			_track("goldSpent", 0)           # 0 telt ook als aanraking van de stat (zoals voorheen); komt zelden voor
		else:
			_bump(C_GOLD_SPENT, -amount)
	else:
		_bump(C_GOLD_EARNED, amount)


# ---------------------------------------------------------------- projectielen (WeaponAttack.A_SpawnedProjectileSuccessfully)

## WeaponAttack zet elk projectiel als kind van de stage (CombatFx.root) en roept daarna setup(); lukt try_init niet, dan
## gaat het meteen weg. Een projectiel dat aan het eind van de beeldstap nog bestaat, is gelukt [A].
func _on_stage_started(_i: int) -> void:
	var st: Node = Run.stage
	if st and is_instance_valid(st) and not st.child_entered_tree.is_connected(_on_stage_child):
		st.child_entered_tree.connect(_on_stage_child)


## Eén uitgestelde controle per beeldstap voor alle nieuwe projectielen (was: een lambda + call_deferred per projectiel).
func _on_stage_child(n: Node) -> void:
	if n is ProjectileBase:
		_proj_new.append(n)
		if not _proj_queued:
			_proj_queued = true
			_proj_check.call_deferred()


func _proj_check() -> void:
	_proj_queued = false
	var list := _proj_new
	_proj_new = []
	var ok := 0
	for p in list:
		if is_instance_valid(p) and not (p as Node).is_queued_for_deletion() and not bool(p.get("finished")):
			ok += 1
	_bump(C_PROJ, ok)


# ---------------------------------------------------------------- interactables

## InteractableShrineChallenge.A_Completed: shrineChallenge + 1 [B] (de namaak meldt het als interacted).
func _on_interacted(what: String) -> void:
	if what == "ChallengeCompleted":
		_track("shrineChallenge", 1)


## OnInteracted: InteractablePot met succes -> potsBroken + 1, daarna TrackStats.A_PotBroken [B].
func on_pot_broken() -> void:
	_track("potsBroken", 1)
	Progress.tracker.on_pot_broken()


## OnInteracted: InteractableShrineMagnet met succes -> shrineSucc + 1 [B].
func on_magnet_shrine() -> void:
	_track("shrineSucc", 1)


## OnShrineCharged (ChargeShrine.A_Charged): altijd + 1, notInterrupted telt hier niet [B]. Zandstorm-variant: Desert [O].
func on_shrine_charged(not_interrupted: bool) -> void:
	_track("shrineCharge", 1)
	Progress.tracker.on_shrine_charged(not_interrupted)


func on_chest_bought() -> void:
	_track("chestsBought", 1)


func on_shady_guy(rarity: String) -> void:
	if SHADY.has(rarity):
		_track(SHADY[rarity], 1)


func on_microwave_exploded() -> void:
	_track("microwavesExploded", 1)


## OnPickup (Pickup.A_PickupTriggered): alles behalve Xp, Gold en Silver [B].
func on_pickup(e_pickup: String) -> void:
	if not e_pickup in NON_POWERUPS:
		_track("powerupsUsed", 1)


func on_icecube_freeze() -> void:
	_track("icecubeFreezes", 1)


## OnPunchedByKevin(times): de code geeft "0 < numHits" door; hier numHits (treffers sinds de vorige controle) [A].
func on_kevin_punches(times: int) -> void:
	_track("kevinPunches", times)


## ItemMoldyCheese.Tick: MyStats.AddValue(moldyCheeseProcs, procs sinds de vorige tik) [B]; alleen levenslang.
func on_moldy_cheese_proc() -> void:
	Progress.add_stat("moldyCheeseProcs", 1)
