class_name StatOffers
## Willekeurige stat-aanbiedingen (EncounterUtility.c: GetRandomStatOffers, GetRandomStatValue; doc 3 §4.5, doc 8 §3.4).
## Waarde = round(basis × zeldzaamheidsfactor, 3); de zeldzaamheid komt per stat uit GetEncounterOfferRarity(Luck).

## Lijst van 28 (Charge shrine en Gamba Tome) [B] EncounterUtility cctor.
const CHARGE_STATS := ["MaxHealth", "HealthRegen", "Shield", "Thorns", "Armor", "Evasion", "SizeMultiplier",
	"DurationMultiplier", "ProjectileSpeedMultiplier", "DamageMultiplier", "AttackSpeed", "Projectiles", "Lifesteal",
	"CritChance", "CritDamage", "EliteDamageMultiplier", "KnockbackMultiplier", "MoveSpeedMultiplier", "JumpHeight",
	"PickupRange", "Luck", "GoldIncreaseMultiplier", "XpIncreaseMultiplier", "EliteSpawnIncrease",
	"PowerupBoostMultiplier", "PowerupChance", "Difficulty", "ExtraJumps"]
## Lijst van 27 (Chaos Tome en Gamba-passive): dezelfde zonder JumpHeight [B].
const CHAOS_STATS := ["MaxHealth", "HealthRegen", "Shield", "Thorns", "Armor", "Evasion", "SizeMultiplier",
	"DurationMultiplier", "ProjectileSpeedMultiplier", "DamageMultiplier", "AttackSpeed", "Projectiles", "Lifesteal",
	"CritChance", "CritDamage", "EliteDamageMultiplier", "KnockbackMultiplier", "MoveSpeedMultiplier",
	"PickupRange", "Luck", "GoldIncreaseMultiplier", "XpIncreaseMultiplier", "EliteSpawnIncrease",
	"PowerupBoostMultiplier", "PowerupChance", "Difficulty", "ExtraJumps"]
## Lijst van 25 (Shrine of Balance) [B].
const BALANCE_STATS := ["MaxHealth", "HealthRegen", "Shield", "Thorns", "Armor", "Evasion", "SizeMultiplier",
	"DurationMultiplier", "ProjectileSpeedMultiplier", "DamageMultiplier", "AttackSpeed", "Lifesteal", "CritChance",
	"CritDamage", "EliteDamageMultiplier", "KnockbackMultiplier", "MoveSpeedMultiplier", "JumpHeight",
	"FallDamageReduction", "PickupRange", "Luck", "GoldIncreaseMultiplier", "XpIncreaseMultiplier",
	"PowerupBoostMultiplier", "PowerupChance"]

## GetRandomStatValue: [soort, basis] [B] doc 3 §4.5 (Legendary = 2 × basis).
const VALUES := {
	"MaxHealth": ["Flat", 15.0], "HealthRegen": ["Flat", 20.0], "Shield": ["Flat", 5.0], "Thorns": ["Flat", 5.0],
	"Armor": ["Flat", 0.05], "Evasion": ["Flat", 0.05], "CritChance": ["Flat", 0.05], "Luck": ["Flat", 0.05],
	"PowerupChance": ["Addition", 0.05], "Projectiles": ["Flat", 1.0], "ExtraJumps": ["Flat", 1.0],
	"Lifesteal": ["Flat", 0.06], "Difficulty": ["Flat", 0.08],
	"SizeMultiplier": ["Addition", 0.08], "DurationMultiplier": ["Addition", 0.08], "MoveSpeedMultiplier": ["Addition", 0.08],
	"ProjectileSpeedMultiplier": ["Addition", 0.1], "CritDamage": ["Addition", 0.1], "EliteDamageMultiplier": ["Addition", 0.1],
	"KnockbackMultiplier": ["Addition", 0.1], "JumpHeight": ["Addition", 0.1], "PowerupBoostMultiplier": ["Addition", 0.1],
	"DamageMultiplier": ["Addition", 0.12], "AttackSpeed": ["Addition", 0.06], "PickupRange": ["Addition", 0.2],
	"GoldIncreaseMultiplier": ["Addition", 0.075], "XpIncreaseMultiplier": ["Addition", 0.075],
	"EliteSpawnIncrease": ["Addition", 0.15], "SilverIncreaseMultiplier": ["Addition", 0.075],
	"ProjectileBounces": ["Flat", 1.0], "FallDamageReduction": ["Flat", 0.1],
}


## Eén stat-waarde met een zeldzaamheid.
static func stat_value(stat: String, rarity: String) -> Dictionary:
	var v: Array = VALUES.get(stat, ["Flat", 0.0])
	return {"stat": stat, "modifyType": v[0], "modification": Rarity.round_to(float(v[1]) * Rarity.multiplier(rarity), 3), "rarity": rarity}


## GetRandomStatOffers(n): n verschillende stats uit de lijst, elk met een eigen zeldzaamheid (Luck).
## force_rarity = "Legendary" voor een gouden shrine.
static func random_stat_offers(n: int, pool: Array, force_rarity: String = "") -> Array:
	var stats := pool.duplicate()
	stats.shuffle()
	var out: Array = []
	var luck := PlayerStats.get_stat("Luck")
	for i in mini(n, stats.size()):
		var r := force_rarity if force_rarity != "" else Rarity.roll_upgrade(luck)
		out.append(stat_value(stats[i], r))
	return out


## Een stat-aanbod als offer voor de UI (kind "stat").
static func to_offer(mod: Dictionary) -> Dictionary:
	return {"kind": "stat", "id": mod.get("stat", ""), "name": StatText.stat_name(mod.get("stat", "")),
		"description": Data.text("Stats/%s_DESC" % mod.get("stat", ""), ""), "icon": "",
		"rarity": mod.get("rarity", "Common"), "level": 0, "lines": [StatText.mod_line(mod)], "mods": [mod]}
