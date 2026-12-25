class_name WeaponBase
extends RefCounted
## Eén wapen van de speler (WeaponBase.c, WeaponData.c; doc 1 §4.1-4.5).
## Blijft in de inventaris over de stages heen; de node die aanvalt (WeaponRuntime) wordt per stage opnieuw gemaakt.
## wapenstat = (basis + som Flat) × (1 + som Addition) × product Multiplication over alle gekozen upgrades [B] WeaponBase.UpdateStat.

const MAX_LEVEL := 40            # [B] InventoryUtility.GetWeaponMaxLevel: 40 + Pot

var id := ""                     # EWeapon-naam ("FireStaff")
var data: Dictionary = {}        # WeaponData
var level := 1
var upgrades: Array = []         # lijsten van modifiers
var stats: Dictionary = {}       # stat -> waarde
var base_stats: Dictionary = {}
var last_used := 0.0             # MyTime.time van de laatste aanval (begint op 0: een nieuw wapen vuurt meteen, doc 6 §5.1)
var runtime: Node = null         # WeaponRuntime in de stage
var display_name := ""
var icon := ""
var enabled := true


func _init(p_data: Dictionary) -> void:
	data = p_data
	id = data.get("eWeapon", "")
	display_name = data.get("localizedName", id)
	icon = Data.asset(data.get("icon", ""))
	# WeaponData.Init [B]: welke velden welke wapen-stat worden (doc 1 §4.1)
	base_stats = {
		"DamageMultiplier": float(data.get("damage", 10.0)),
		"KnockbackMultiplier": float(data.get("knockback", 0.1)),
		"CritChance": float(data.get("critChance", 0.0)),
		"CritDamage": 0.0,
		"Projectiles": float(data.get("projectiles", 1)),
		"ProjectileBounces": float(data.get("projectileBounces", 0)),
		"DurationMultiplier": float(data.get("attackDuration", 1.5)),
		"ProjectileSpeedMultiplier": float(data.get("projectileSpeed", 1.0)),
		"SizeMultiplier": 1.0,
		"AttackSpeed": 1.0,
	}
	update_stats()
	if id == "BloodMagic":
		Events.enemy_died.connect(_on_enemy_died_blood_magic)


# ---------------------------------------------------------------- wapen-passives (WeaponPassiveFactory)
const ROLL_COOLDOWN := 100.0 / 60.0     # [B] rollCooldown = maxRollsUpgradesPerMinute (100) / 60
var passive_mods: Array = []
var passive_stacks := 0
var passive_ready_at := 0.0


## WeaponPassiveDice.OnStackAdded [B]: bij een 6, hoogstens elke 1,67 s: stacks + 1, wapen-CritChance Flat stacks × 0,005.
func dice_roll_six() -> void:
	if MyTime.time < passive_ready_at:
		return
	passive_stacks += 1
	passive_ready_at = MyTime.time + ROLL_COOLDOWN
	passive_mods = [{"stat": "CritChance", "modifyType": "Flat", "modification": passive_stacks * 0.005}]
	update_stats()


## WeaponPassiveBloodMagic [B] doc 1 §4.4: kill met het wapen zelf, 5 % kans, 1,67 s wachttijd: MaxHealth Flat + 1 per stack.
func _on_enemy_died_blood_magic(id: int, _p: Vector3, _n: String, _f: int) -> void:
	if Combat.last_source(id) != "BloodMagic" or MyTime.time < passive_ready_at:
		return
	if randf() < 0.05:
		passive_stacks += 1
		passive_ready_at = MyTime.time + ROLL_COOLDOWN
		PlayerStats.set_source("moving:BloodMagic", [{"stat": "MaxHealth", "modifyType": "Flat", "modification": float(passive_stacks)}])


static func from_id(eweapon: String) -> WeaponBase:
	var d := data_for(eweapon)
	return WeaponBase.new(d) if not d.is_empty() else null


static func data_for(eweapon: String) -> Dictionary:
	for d in Data.all("WeaponData"):
		if d.get("eWeapon", "") == eweapon:
			return d
	return {}


func stat(s: String) -> float:
	return float(stats.get(s, 0.0))


func update_stats() -> void:
	var flat := {}
	var add := {}
	var mult := {}
	for list in upgrades + [passive_mods]:
		for m in list:
			var s: String = m.get("stat", "")
			var v := float(m.get("modification", 0.0))
			match m.get("modifyType", "Flat"):
				"Flat":
					flat[s] = flat.get(s, 0.0) + v
				"Addition":
					add[s] = add.get(s, 0.0) + v
				"Multiplication":
					mult[s] = mult.get(s, 1.0) * v
	stats.clear()
	var keys := base_stats.keys()
	for d in [flat, add, mult]:
		for k in d:
			if k not in keys:
				keys.append(k)
	for k in keys:
		stats[k] = (float(base_stats.get(k, 0.0)) + float(flat.get(k, 0.0))) * (1.0 + float(add.get(k, 0.0))) * float(mult.get(k, 1.0))


## WeaponBase.Upgrade: level + 1 en de lijst erbij [B].
func upgrade(mods: Array) -> void:
	level += 1
	upgrades.append(mods.duplicate(true))
	update_stats()


func max_level() -> int:
	return MAX_LEVEL + (Run.inventory.extra_weapon_levels() if Run.inventory else 0)


## WeaponData.GetUpgradeOffer(rarity) [B] doc 3 §4.2, doc 8 (Anvil):
##   aantal regels = 2; Common: 50 % kans op 1 (twee alleen als de lijst > 1 regel heeft); + 1 per Anvil;
##   begrensd door de lijst; zonder terugleggen; waarde = round(basis × factor, 2).
func upgrade_offer(rarity: String) -> Array:
	var pool: Array = Data.ref(data.get("upgradeData", "")).get("upgradeModifiers", [])
	if pool.is_empty():
		return []
	var n := 2
	if rarity == "Common" and randi_range(0, 1) == 0:
		n = 1
	if Run.inventory:
		n += Run.inventory.item_inventory.get_amount("Anvil")
	n = mini(n, pool.size())
	var bag := pool.duplicate()
	bag.shuffle()
	var out: Array = []
	for i in n:
		var m: Dictionary = bag[i]
		out.append({"stat": m.get("stat", ""), "modifyType": m.get("modifyType", "Flat"),
			"modification": Rarity.value(float(m.get("modification", 0.0)), rarity, 2)})
	return out
