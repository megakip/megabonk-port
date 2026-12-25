extends Node
## Het stat-systeem van de speler (PlayerStatsNew, doc 1 §1).
##   stat = (basis + som Flat) × (1 + som Addition) × product Multiplication
## Daarna: MaxHealth >= 1; Armor = r/(r+0,75)·0,999; Evasion = r/(r+1)·0,999; Projectiles en
## ProjectileBounces naar beneden afgerond bij het lezen.
##
## Modifiers zitten in bronnen ("character", "tome:TomeDamage", "item:Anvil", "passive", "level_hp", ...).
## Een bron vervang je in één keer met set_source(); tijdelijke modifiers verlopen op MyTime.time.
## Een modifier is een Dictionary {"stat": "DamageMultiplier", "modifyType": "Addition", "modification": 0.1},
## dezelfde vorm als StatModifier in de speldata.

const BASE := {
	"MaxHealth": 100.0, "HealthRegen": 10.0, "Shield": 0.0, "Thorns": 0.0, "Armor": 0.0, "Evasion": 0.01,
	"DamageReductionMultiplier": 0.0, "DamageCooldownMultiplier": 1.0, "SizeMultiplier": 1.0,
	"DurationMultiplier": 1.0, "ProjectileSpeedMultiplier": 1.0, "DamageMultiplier": 1.0, "AttackSpeed": 1.0,
	"Projectiles": 0.0, "ProjectileBounces": 0.0, "Lifesteal": 0.0, "CritChance": 0.01, "CritDamage": 1.0,
	"EliteDamageMultiplier": 1.0, "KnockbackMultiplier": 1.0, "MoveSpeedMultiplier": 1.0, "JumpHeight": 7.0,
	"ExtraJumps": 0.0, "FallDamageReduction": 0.0, "PickupRange": 5.0, "Luck": 0.0, "Difficulty": 0.0,
	"HealingMultiplier": 1.0, "Overheal": 0.0, "PoisonDamageMultiplier": 1.0,
	"GoldIncreaseMultiplier": 1.0, "XpIncreaseMultiplier": 1.0, "SilverIncreaseMultiplier": 1.0,
	"ChestIncreaseMultiplier": 1.0, "ChestPriceMultiplier": 1.0, "EliteSpawnIncrease": 1.0,
	"PowerupBoostMultiplier": 1.0, "PowerupChance": 1.0,
	"EnemyAmountMultiplier": 1.0, "EnemySizeMultiplier": 1.0, "EnemySpeedMultiplier": 1.0,
	"EnemyHpMultiplier": 1.0, "EnemyDamageMultiplier": 1.0, "EnemyScalingMultiplier": 1.0,
	"FireDamage": 1.0, "IceDamage": 1.0, "LightningDamage": 1.0,
}
const INT_STATS := ["Projectiles", "ProjectileBounces"]

var _sources := {}          # bron -> Array[Dictionary]
var _temporary := []        # [{source, mods, until}]
var _final := {}            # stat -> eindwaarde
var _parts := {}            # stat -> {"base_flat", "add", "mult", "raw"}
var _dirty := true
## Wissel-teller (Switch-test 7, golf 3, PE3): +1 bij elke wijziging van de stats (_mark en reset), ook midden in een tik. Wie
## stats bewaart (WeaponUtility._dc_fresh, WeaponAttack.stats_fresh) rekent opnieuw zodra hij anders is.
var rev := 0


func _ready() -> void:
	Events.tick.connect(_on_tick)


## Alles weg voor een nieuwe run.
func reset() -> void:
	_sources.clear()
	_temporary.clear()
	_dirty = true
	rev += 1
	Events.stats_changed.emit()


## Een bron in één keer vervangen. C1 (24-10, Switch-test 5, getrouw): zijn de nieuwe modifiers gelijk aan wat de bron al
## heeft, dan verandert er niets aan de stats en doet dit niets: geen _mark, geen stats_changed (4 luisteraars) en geen
## volledige _update bij de volgende get_stat (~60 stats, nieuwe dictionaries). Turbo Skates zet elke 0,25 s dezelfde
## waarde; ook Slow/Freeze (elke klap) en powerups zonder modifiers. Gelijk = Array-gelijkheid van Godot (zelfde sleutels
## en waarden, de volgorde van de sleutels telt niet); een bron die er nog niet is telt nooit als gelijk, ook niet met
## een lege lijst (has_source blijft dus kloppen). Bij twijfel loopt het oude pad: NaN en een geheel getal tegenover
## dezelfde waarde als float (1 tegen 1.0) zijn voor Godot ongelijk, dus die gaan gewoon door _mark.
func set_source(source: String, mods: Array) -> void:
	var old: Variant = _sources.get(source)
	if old != null and old == mods:
		return
	_sources[source] = mods.duplicate(true)
	_mark()


func add_to_source(source: String, mod: Dictionary) -> void:
	if not _sources.has(source):
		_sources[source] = []
	_sources[source].append(mod.duplicate())
	_mark()


func clear_source(source: String) -> void:
	if _sources.erase(source):
		_mark()


func has_source(source: String) -> bool:
	return _sources.has(source)


## Tijdelijke modifiers (temporaryChanges): verlopen op MyTime.time + duration.
func add_temporary(source: String, mods: Array, duration: float) -> void:
	_temporary.append({"source": source, "mods": mods.duplicate(true), "until": MyTime.time + duration})
	_mark()


## De eindwaarde van een stat, met de bijzondere regels.
## [A] eigen keuze (C1b, 24-10, getrouw, ~6000 aanroepen per speelseconde): de vuilvlag hier en niet in een aanroep van
## _update(), en geen BASE.get als terugval: na _update() staat elke BASE-stat in _final, dus voor een onbekende naam is
## 0,0 hetzelfde antwoord als BASE.get(stat, 0.0). Gemeten 0,37 -> 0,21 us per aanroep op de pc.
func get_stat(stat: String) -> float:
	if _dirty:
		_update()
	var v: float = _final.get(stat, 0.0)
	if stat in INT_STATS:
		return floorf(v)
	return v


## De waarde zonder de curves van Armor/Evasion (rawStats).
func get_raw(stat: String) -> float:
	_update()
	return _parts.get(stat, {}).get("raw", BASE.get(stat, 0.0))


## De drie delen (voor items met een voor-aanval-effect, WeaponUtility.GetNewDamage):
## {"base_flat": basis + Flat, "add": 1 + Addition, "mult": product Multiplication}.
func parts(stat: String) -> Dictionary:
	_update()
	return _parts.get(stat, {"base_flat": BASE.get(stat, 0.0), "add": 1.0, "mult": 1.0, "raw": BASE.get(stat, 0.0)})


func _mark() -> void:
	_dirty = true
	rev += 1
	Events.stats_changed.emit()


func _on_tick() -> void:
	if _temporary.is_empty():
		return
	var before := _temporary.size()
	_temporary = _temporary.filter(func(t): return t["until"] > MyTime.time)
	if _temporary.size() != before:
		_mark()


func _update() -> void:
	if not _dirty:
		return
	_dirty = false
	var flat := {}
	var add := {}
	var mult := {}
	var all_mods: Array = []
	for s in _sources.values():
		all_mods.append_array(s)
	for t in _temporary:
		all_mods.append_array(t["mods"])
	for m in all_mods:
		var stat: String = m.get("stat", "")
		var v: float = float(m.get("modification", 0.0))
		match m.get("modifyType", "Flat"):
			"Flat":
				flat[stat] = flat.get(stat, 0.0) + v
			"Addition":
				add[stat] = add.get(stat, 0.0) + v
			"Multiplication":
				mult[stat] = mult.get(stat, 1.0) * v
	_final.clear()
	_parts.clear()
	var stats := {}
	for k in BASE:
		stats[k] = true
	for k in flat:
		stats[k] = true
	for k in add:
		stats[k] = true
	for k in mult:
		stats[k] = true
	for stat in stats:
		var bf: float = BASE.get(stat, 0.0) + flat.get(stat, 0.0)
		var a: float = 1.0 + add.get(stat, 0.0)
		var mu: float = mult.get(stat, 1.0)
		var raw := bf * a * mu
		_parts[stat] = {"base_flat": bf, "add": a, "mult": mu, "raw": raw}
		_final[stat] = _final_value(stat, raw)


static func _final_value(stat: String, raw: float) -> float:
	match stat:
		"MaxHealth":
			return clampf(raw, 1.0, 2147483600.0)
		"Armor":
			return raw / (raw + 0.75) * 0.999 if raw > 0.0 else 0.0
		"Evasion":
			return raw / (raw + 1.0) * 0.999 if raw > 0.0 else 0.0
	return raw
