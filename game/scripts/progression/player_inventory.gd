extends Node
## De inventaris van de speler voor één run (PlayerInventory.c, PlayerXp.c, WeaponInventory.c, TomeInventory.c,
## ItemInventory.c; doc 3 §3-5, doc 8 §1). Wordt gemaakt door Run.start_new_run (Run.inventory) en blijft over de stages.
##
## Voor de UI (alleen lezen):
##   level, xp, gold, silver, kills via Run
##   weapons: Array[WeaponBase]   (.id, .display_name, .icon, .level)
##   tomes:   Array[TomeInventory.Tome] (.id, .display_name, .icon, .level)
##   items:   Array[ItemBase]     (.id, .display_name(), .icon(), .amount, .rarity())
##   passive: PassiveBase         (.display_name(), .description(), .icon())
##   encounters: EncounterWindows (add/choose/skip/banish/refresh)
##   xp_progress() -> [xp in dit level, grootte van dit level]
## PhysicsTick-volgorde [B] PlayerInventory.PhysicsTick: wapens, items, (stats), passive.

signal chest_opened             # InteractableChest.A_ChestOpened en OpenChest.A_Open (Credit Cards)


var level := 0
var xp := 0
var gold := 0.0
var silver := 0
var weapons: Array = []
var tomes: Array = []
var items: Array = []
var passive: PassiveBase = null
var encounters: EncounterWindows = null
var item_inventory := ItemInventory.new()
var tome_inventory := TomeInventory.new()
var character_data: Dictionary = {}

var leftover_xp := 0.0
var pending_xp := 0.0
var chests_purchased := 0        # betaalde kisten deze run (prijsgroei)
## Levenslange teller (stat chestsOpened in de save, autoload Progress): de eerste kisten zijn vast.
var chests_opened_lifetime: int:
	get:
		return int(Progress.stat("chestsOpened"))
var refreshes := 0
var skips := 0
var banishes := 0
var refreshes_used := 0
var skips_used := 0
var banishes_used := 0
var banished: Dictionary = {}    # "kind:id" -> true
var boss_curses := 0             # GameManager.bossCurses (Boss Curse-shrine); de vijand-kant leest dit
var _gold_this_frame := 0.0
var _gold_frame := -1
var _dead_ids := PackedInt32Array()     # vijanden die deze beeldstap stierven; Combat.on_enemy_died volgt uitgesteld (24-10, H1)
var _dead_queued := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE       # Run staat op ALWAYS; de tick moet stoppen bij pauze
	process_priority = 1000                          # XP na de pickups verwerken (MyPlayer.LateUpdate)
	encounters = EncounterWindows.new()
	encounters.name = "Encounters"
	add_child(encounters)
	Events.enemy_died.connect(_on_enemy_died)


# ---------------------------------------------------------------- run en stage
func start_run(p_character_data: Dictionary) -> void:
	character_data = p_character_data
	level = 0
	xp = 0
	gold = 0.0
	leftover_xp = 0.0
	pending_xp = 0.0
	chests_purchased = 0
	banished.clear()
	_init_tools()
	PlayerStats.set_source("level_hp", [{"stat": "MaxHealth", "modifyType": "Flat", "modification": 0.0}])
	var wd := Data.ref(character_data.get("weapon", ""))
	if not wd.is_empty():
		add_weapon(wd.get("eWeapon", ""))
	var pd := Data.ref(character_data.get("passive", ""))
	if not pd.is_empty():
		passive = load("res://scripts/progression/passives/passives.gd").create(pd.get("ePassive", ""), pd)
		if passive:
			passive.init()
	Events.player_inventory_initialized.emit(self)


## InitSkipRefreshBanish: winkelniveau + 1 als runs > 5 / > 2 / > 8 [B] doc 3 §4.4. Niveaus en de stat runs komen
## uit de save (Progress).
func _init_tools() -> void:
	var runs := lifetime_runs()
	refreshes = mini(Progress.shop_level("Refresh"), 6) + (1 if runs > 5 else 0)
	skips = mini(Progress.shop_level("Skip"), 6) + (1 if runs > 2 else 0)
	banishes = mini(Progress.shop_level("Banish"), 6) + (1 if runs > 8 else 0)
	refreshes_used = 0
	skips_used = 0
	banishes_used = 0


func on_stage_started(stage: Node) -> void:
	Combat.on_new_stage()
	var root: Node = null
	if stage.player and "weapons_root" in stage.player and stage.player.weapons_root:
		root = stage.player.weapons_root
	for w in weapons:
		_make_runtime(w, root, stage)
	if stage.player:
		for it in item_inventory.sorted:
			it.attach_player(stage.player)
		if passive:
			passive.attach_player(stage.player)
	if passive:
		passive.on_stage_started()


func _make_runtime(w: WeaponBase, root: Node, stage: Node) -> void:
	if stage == null:
		return
	if root == null:
		root = stage
	var rt: Node = WeaponRegistry.create_runtime(w)
	rt.name = "Weapon_" + w.id
	root.add_child(rt)
	w.runtime = rt


const AURAS := preload("res://scripts/combat/auras.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): wapens en items per tik


func _physics_process(_d: float) -> void:
	if MyTime.paused:
		return
	# PlayerInventory.PhysicsTick stopt als pause aan staat (MyPlayer.PauseInventory, SpawnPlayerPortal) [B]: tijdens
	# de aankomst tikken wapens, items en passive niet. Gemeten in het origineel (re/meter, scenario wapen):
	# geen enkele aanval vóór StartPlaying; de eerste valt in de eerste tik daarna.
	var pl: Node = Run.stage.player if Run.stage and is_instance_valid(Run.stage) else null
	if pl and not bool(pl.get("playing")) and not bool(pl.get("dead")):
		# Maar de constante aanvallen (ConstantAttack: IceAura, CombatAura, AegisAttack, Chunkers, LaserBeam,
		# DragonsBreath) hebben een eigen FixedUpdate aan de voeten van de speler [B]: die tikken zodra de speler
		# zichtbaar is (SpawnPlayerPortal: SetActive(true) bij het uitlopen). Gemeten: Noelle IceRing op 0,02 s na het
		# verschijnen en 1,24 s later, nog vóór StartPlaying [M] geluid_wapen Noelle.
		var wr: Variant = pl.get("weapons_root")
		if bool(pl.get_meta("portal_revealed", false)) and wr is Node3D and (wr as Node3D).is_visible_in_tree():
			for w in weapons:
				if w.enabled and is_instance_valid(w.runtime) and w.runtime.is_inside_tree() and w.runtime is AURAS.Constant:
					w.runtime.tick()
		return
	var pk := PERF_LOG.sys_in(PERF_LOG.S_WAP) if PERF_LOG.sys_on else -9   # [perf sys] wapens, dan items
	for w in weapons:
		# niet tijdens de scènewissel: de oude stage is dan al uit de boom (gaf "!is_inside_tree" in auras.gd)
		if w.enabled and is_instance_valid(w.runtime) and w.runtime.is_inside_tree():
			w.runtime.tick()
	if pk != -9:
		PERF_LOG.sys_out(pk)
		pk = PERF_LOG.sys_in(PERF_LOG.S_ITEMS)
	item_inventory.tick()
	if passive:
		passive.tick()
	item_inventory.late_fixed_update()
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]


func _process(_d: float) -> void:
	_gold_frame = Engine.get_process_frames()
	_gold_this_frame = 0.0
	if pending_xp > 0.0:
		var a := pending_xp
		pending_xp = 0.0
		add_xp(a)


# ---------------------------------------------------------------- XP (PlayerXp)
## Alle opgepakte XP van één frame wordt opgeteld en één keer verwerkt [B] MyPlayer.LateUpdate.
func queue_xp(amount: float) -> void:
	pending_xp += amount


## PlayerXp.AddXp [B] doc 3 §3.2: gained = floor(bedrag × m) (float32), m = clamp(XpIncreaseMultiplier; 0; 10);
## het stukje achter de komma gaat in leftoverXp. A_LevelUp één keer per aanroep; per level één keuzescherm.
func add_xp(amount: float) -> void:
	if _player_dead():
		return
	var m := clampf(PlayerStats.get_stat("XpIncreaseMultiplier"), 0.0, XpUtility.MAX_XP_MULTIPLIER)
	var raw := XpUtility.f32(amount * m)
	var gained := int(floorf(raw))
	leftover_xp += raw - gained
	if leftover_xp >= 1.0:
		var extra := int(floorf(leftover_xp))
		gained += extra
		leftover_xp -= extra
	if gained <= 0:
		return
	xp += gained
	Events.xp_added.emit(gained)
	var new_level := XpUtility.xp_to_level(xp)
	if new_level > level:
		var old := level
		level = new_level
		PlayerStats.set_source("level_hp", [{"stat": "MaxHealth", "modifyType": "Flat", "modification": float(level)}])
		if passive:
			passive.on_level_up(level, old)
		Events.player_level_up.emit(level)
		for i in level - old:
			encounters.add("Levelup", {}, LevelupHandler.new(self))


## [xp in dit level, grootte van dit level] voor de XP-balk.
func xp_progress() -> Array:
	return [xp - XpUtility.level_to_xp(level), XpUtility.level_size(level)]


## MyPlayer.baseDamage = 8 + spelerlevel [B] doc 1 §5.1.
func base_damage() -> float:
	return 8.0 + level


# ---------------------------------------------------------------- geld
## ChangeGold [B] doc 3 §5.1: winst × GoldIncreaseMultiplier; hoogstens 10.000 per frame; begrensd op 2^31.
func change_gold(amount: float) -> void:
	if Engine.get_process_frames() != _gold_frame:
		_gold_frame = Engine.get_process_frames()
		_gold_this_frame = 0.0
	if _gold_this_frame >= MoneyUtility.MAX_GOLD_PER_FRAME:
		return
	if amount > 0.0:
		if amount >= 1.0:
			amount *= PlayerStats.get_stat("GoldIncreaseMultiplier")   # [A] "een bedrag onder 1 blijft ongewijzigd"
		amount = minf(amount, MoneyUtility.MAX_GOLD_PER_FRAME - _gold_this_frame)
		_gold_this_frame += amount
	var before := gold
	gold = clampf(gold + amount, 0.0, MoneyUtility.MAX_GOLD)
	Progress.track.on_gold_change(before, gold)            # TrackStats.OnGoldChange (A_GoldChange) [B]
	Events.gold_changed.emit(gold)


func can_afford(price: float) -> bool:
	return gold >= price


func spend_gold(price: float) -> bool:
	if price <= 0.0:
		return true
	if gold < price:
		popup(Data.text("PopupText/CANT_AFFORD", "Can't afford"))
		return false
	change_gold(-price)
	return true


func add_silver(n: int) -> void:
	if _player_dead():
		return
	silver = mini(silver + n, MoneyUtility.MAX_SILVER)      # RunStats.silverEarned ("+n Silver!" op het sterfscherm)
	Progress.add_silver(n)                                  # ProgressionSaveFile.AddSilver: meteen in de save [B]
	Events.silver_changed.emit(silver)


## De levenslange stat "runs" (aantal keer doodgegaan) uit de save.
func lifetime_runs() -> int:
	return Progress.runs()


# ---------------------------------------------------------------- wapens
func weapon_slots() -> int:
	return mini(2 + Progress.shop_level("Weapons"), 4)     # [B] GetNumAvailableWeaponSlots (max 4)


func tome_slots() -> int:
	return mini(2 + Progress.shop_level("Tomes"), 4)


func get_weapon(eweapon: String) -> WeaponBase:
	for w in weapons:
		if w.id == eweapon:
			return w
	return null


func add_weapon(eweapon: String) -> WeaponBase:
	if eweapon == "" or get_weapon(eweapon):
		return get_weapon(eweapon)
	var w := WeaponBase.from_id(eweapon)
	if w == null:
		return null
	weapons.append(w)
	if Run.stage:
		var root: Node = Run.stage.player.weapons_root if Run.stage.player and "weapons_root" in Run.stage.player else null
		_make_runtime(w, root, Run.stage)
	Events.weapon_added.emit(eweapon)
	return w


## Pot (stainless steel): +10 voor de 1e stack, daarna max(2; 10 − (a−1)) per stack [B] ItemPotSteel / doc 8.
static func extra_levels_for(stacks: int) -> int:
	var total := 0
	for k in range(1, stacks + 1):
		total += 10 if k == 1 else maxi(2, 10 - (k - 1))
	return total


func extra_weapon_levels() -> int:
	return extra_levels_for(item_inventory.get_amount("Pot"))


func extra_tome_levels() -> int:
	return extra_levels_for(item_inventory.get_amount("WizardsHat"))


# ---------------------------------------------------------------- tomes en items
func refresh_tome_list() -> void:
	tomes.clear()
	for id in tome_inventory.order:
		tomes.append(tome_inventory.tomes[id])


func add_item(eitem: String) -> ItemBase:
	var it := item_inventory.add_item(eitem)
	_refresh_item_list()
	return it


## Aantal stacks van een item (EItem-naam of ItemData-naam, bv. "Beacon", "Pumpkin"); 0 als je het niet hebt.
## Voor de map (extra Charge shrines en potten bij het bouwen van een stage).
func item_amount(item_name: String) -> int:
	if item_inventory.items.has(item_name):
		return item_inventory.get_amount(item_name)
	for d in Data.all("ItemData"):
		if d.get("m_Name", "") == item_name or d.get("localizedName", "") == item_name:
			return item_inventory.get_amount(String(d.get("eItem", "")))
	return 0


func remove_item(eitem: String) -> void:
	item_inventory.remove_item(eitem)


func on_item_removed(_eitem: String) -> void:
	_refresh_item_list()


func _refresh_item_list() -> void:
	items.clear()
	for id in item_inventory.items:
		items.append(item_inventory.items[id])


## StatInventory.movingStats[naam]: één modifier die steeds wordt vervangen (blijft ook als het item weggaat) [B].
var _moving: Dictionary = {}
func moving_stat_add(name_key: String, stat: String, modify_type: String, delta: float) -> void:
	var v := float(_moving.get(name_key, 0.0)) + delta
	_moving[name_key] = v
	PlayerStats.set_source("moving:" + name_key, [{"stat": stat, "modifyType": modify_type, "modification": v}])


## StatInventory.ChangeMovingStat: movingStats[naam] = deze modifier (vervangt, telt niet op) [B].
func moving_stat_set(name_key: String, stat: String, modify_type: String, value: float) -> void:
	_moving[name_key] = value
	PlayerStats.set_source("moving:" + name_key, [{"stat": stat, "modifyType": modify_type, "modification": value}])


## movingStats.Remove(naam) (FinalSwarmSilverUi.RemoveSilverMultiplier) [B].
func moving_stat_remove(name_key: String) -> void:
	_moving.erase(name_key)
	PlayerStats.clear_source("moving:" + name_key)


## StatInventory.ChangeStat: blijvende stat-wijziging (Charge shrine, Chaos Tome, potten, Greed) [B].
func change_stat_permanent(mod: Dictionary) -> void:
	var m := {"stat": mod.get("stat", ""), "modifyType": mod.get("modifyType", "Flat"), "modification": float(mod.get("modification", 0.0))}
	PlayerStats.add_to_source("permanent", m)


# ---------------------------------------------------------------- banish en gereedschap
func is_banished(kind: String, id: String) -> bool:
	return banished.has(kind + ":" + id)


func banish(kind: String, id: String) -> void:
	banished[kind + ":" + id] = true


## Betaal één refresh/skip/banish: n = 0 gratis, anders round(5 × 2^(n−1) + 15(n−1)) goud [B] GetShopToolPrice.
func pay_tool(tool: String) -> bool:
	var plural: String = {"refresh": "refreshes", "skip": "skips", "banish": "banishes"}.get(tool, tool + "s")
	var used: int = get(plural + "_used")
	var left: int = get(plural)
	if left <= 0:
		return false
	if not spend_gold(MoneyUtility.shop_tool_price(used)):
		return false
	set(plural, left - 1)
	set(plural + "_used", used + 1)
	return true


# ---------------------------------------------------------------- overig
func popup(text: String, color := Color(1, 0.4, 0.4)) -> void:
	var p: Node = Run.stage.player if Run.stage else null
	var pos: Vector3 = p.global_position + Vector3.UP * 3.0 if p is Node3D else Vector3.ZERO
	Events.popup_text.emit(text, pos, color)


func _player_dead() -> bool:
	var p: Node = Run.stage.player if Run.stage else null
	if p and "health" in p and p.health and p.health.has_method("is_dead"):
		return p.health.is_dead()
	return false


## Combat.on_enemy_died blijft uitgesteld (de bron van de dodelijke klap moet dit beeld nog te lezen zijn), maar in één
## uitgestelde aanroep voor alle doden van dit moment in plaats van één per kill; zelfde volgorde, zelfde moment (H1).
func _on_enemy_died(id: int, _pos: Vector3, _n: String, _f: int) -> void:
	_dead_ids.append(id)
	if not _dead_queued:
		_dead_queued = true
		_flush_dead.call_deferred()


func _flush_dead() -> void:
	_dead_queued = false
	var ids := _dead_ids
	_dead_ids = PackedInt32Array()
	for id in ids:
		Combat.on_enemy_died(id)


## TrackStats.OnChestOpened (ChestWindowUi.A_Close): de levenslange stat chestsOpened + 1 [B] doc 3 §5.2.
func on_chest_opened() -> void:
	Progress.track_stat("chestsOpened", 1)


func _exit_tree() -> void:
	item_inventory.cleanup()
	if passive:
		passive.cleanup()
