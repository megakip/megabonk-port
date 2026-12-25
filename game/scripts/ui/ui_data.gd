extends RefCounted
## Leest de toestand van het spel voor de UI (Run, Run.inventory, speler, MyTime) en vangt ontbrekende velden op.
## De UI luistert alleen op Events en leest alleen hier; zo breekt hij niet als een ander onderdeel nog niet af is.
## Met `fake` (testscène) komen alle waarden uit een Dictionary in plaats van uit het spel.

const K := preload("res://scripts/ui/ui_kit.gd")

static var fake: Dictionary = {}        # testscène: {"hp":..., "level":..., ...}; leeg = echt spel

# XpUtility (doc 3 §3.2, [B]): stap(1) = 7, stap(i) = i^1,065 x 1,065 x 5 + 5; tabel[i] = som van de stappen.
const XP_FIRST := 7.0
static var _xp_table: PackedFloat64Array = PackedFloat64Array([0.0])


static func player() -> Node:
	if not fake.is_empty():
		return null
	return Run.stage.get("player") if Run.stage else null


static func inv() -> Node:
	return Run.inventory


## Lees een eigenschap van een Object zonder fout als hij ontbreekt.
static func prop(o: Variant, name: String, default: Variant = null) -> Variant:
	if o == null or typeof(o) != TYPE_OBJECT or not is_instance_valid(o):
		return default
	var v: Variant = (o as Object).get(name)
	return default if v == null else v


static func health() -> Dictionary:
	if not fake.is_empty():
		return {"hp": fake.get("hp", 100.0), "max_hp": fake.get("max_hp", 100.0), "shield": fake.get("shield", 0.0),
			"max_shield": fake.get("max_shield", 0.0), "overheal": fake.get("overheal", 0.0), "max_overheal": fake.get("max_overheal", 0.0)}
	var p := player()
	var h: Variant = prop(p, "health")
	return {
		"hp": float(prop(h, "hp", 0.0)), "max_hp": float(prop(h, "max_hp", 0.0)),
		"shield": float(prop(h, "shield", 0.0)), "max_shield": float(prop(h, "max_shield", 0.0)),
		"overheal": float(prop(h, "overheal", 0.0)), "max_overheal": float(prop(h, "max_overheal", 0.0)),
	}


static func level() -> int:
	if not fake.is_empty():
		return int(fake.get("level", 0))
	return int(prop(inv(), "level", 0))


static func xp() -> float:
	if not fake.is_empty():
		return float(fake.get("xp", 0.0))
	return float(prop(inv(), "xp", 0.0))


static func gold() -> float:
	if not fake.is_empty():
		return float(fake.get("gold", 0.0))
	return float(prop(inv(), "gold", 0.0))


static func silver() -> int:
	if not fake.is_empty():
		return int(fake.get("silver", 0))
	return int(prop(inv(), "silver", 0))


static func kills() -> int:
	if not fake.is_empty():
		return int(fake.get("kills", 0))
	return Run.kills


## Totaal-XP waarmee level L begint (XpUtility.Init).
static func xp_for_level(l: int) -> float:
	if l <= 0:
		return 0.0
	while _xp_table.size() <= l:
		var i := _xp_table.size()
		var step := XP_FIRST if i == 1 else pow(float(i), 1.065) * 1.065 * 5.0 + 5.0
		_xp_table.append(_xp_table[i - 1] + step)
	return round(_xp_table[l])


## Vulling van de XP-balk 0..1 (XpBarUI: voortgang binnen het huidige level). [A] de inventaris geeft totaal-XP.
static func xp_fraction() -> float:
	var inventory := inv()
	if fake.is_empty() and inventory and inventory.has_method("xp_progress"):
		var pr: Array = inventory.call("xp_progress")       # [xp in dit level, grootte van dit level]
		if pr.size() == 2 and float(pr[1]) > 0.0:
			return clampf(float(pr[0]) / float(pr[1]), 0.0, 1.0)
	var l := level()
	var lo := xp_for_level(l)
	var hi := xp_for_level(l + 1)
	var x := xp()
	if x < lo:
		# de inventaris houdt misschien alleen de XP binnen dit level bij
		return clampf(x / maxf(hi - lo, 1.0), 0.0, 1.0)
	return clampf((x - lo) / maxf(hi - lo, 1.0), 0.0, 1.0)


## Lengte van de stage in seconden (StageTimeline.GetStageTime): stageTime, of 600 in de eindbaas-map [B].
static func stage_time() -> float:
	if not fake.is_empty():
		return float(fake.get("stage_time", 600.0))
	if Run.final_boss_stage:
		return 600.0
	var sd: Dictionary = Run.stage_data()
	var tl: Variant = sd.get("stageTimeline", {})
	if typeof(tl) == TYPE_DICTIONARY and tl.has("stageTime"):
		return float(tl["stageTime"])
	return 600.0


static func stage_timer() -> float:
	if not fake.is_empty():
		return float(fake.get("stage_timer", 0.0))
	return MyTime.stage_timer


static func run_timer() -> float:
	if not fake.is_empty():
		return float(fake.get("run_timer", 0.0))
	return MyTime.run_timer


static func final_swarm_running() -> bool:
	if not fake.is_empty():
		return bool(fake.get("final_swarm", false))
	return MyTime.final_swarm_running


static func final_swarm_timer() -> float:
	if not fake.is_empty():
		return float(fake.get("final_swarm_timer", 0.0))
	return MyTime.final_swarm_timer


static func weapons() -> Array:
	if not fake.is_empty():
		return fake.get("weapons", [])
	return K.inventory_entries(prop(inv(), "weapons"), "WeaponData")


static func tomes() -> Array:
	if not fake.is_empty():
		return fake.get("tomes", [])
	return K.inventory_entries(prop(inv(), "tomes"), "TomeData")


static func items() -> Array:
	if not fake.is_empty():
		return fake.get("items", [])
	return K.inventory_entries(prop(inv(), "items"), "ItemData")


static func encounters() -> Object:
	if not fake.is_empty():
		return fake.get("encounters")
	return prop(inv(), "encounters")
