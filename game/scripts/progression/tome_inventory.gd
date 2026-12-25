class_name TomeInventory
extends RefCounted
## Tomes (TomeInventory.c, TomeData.c, TomeUtility.c; doc 3 §5.6, doc 8 §3).
## Een tome bewaart één opgetelde StatModifier: begint op 0 (Multiplication op 1,0) en krijgt per keuze de
## waarde uit het aanbod erbij. De stat-bron heet "tome:<id>".
## Chaos (en Gamba) maken een blijvende stat-wijziging (StatInventory.ChangeStat) in plaats van de eigen modifier.

const MAX_LEVEL := 99           # [B] InventoryUtility.GetTomeMaxLevel: 99 + Wizard's Hat
const CHAOS_MULTIPLIER := 1.4   # [B] TomeUtility.chaosTomeMultiplier
const GAMBA_MULTIPLIER := 1.5   # [B] TomeUtility (tak Gambler)

var tomes: Dictionary = {}      # id (ETome) -> Tome
var order: Array = []           # ids in volgorde van oppakken (voor de HUD)


class Tome:
	extends RefCounted
	var id := ""
	var data: Dictionary = {}
	var level := 0
	var stat := ""
	var modify_type := "Flat"
	var total := 0.0
	var display_name := ""
	var icon := ""
	var rarity_history: Array = []

	func _init(p_data: Dictionary) -> void:
		data = p_data
		id = data.get("eTome", data.get("m_Name", ""))
		var sm: Dictionary = data.get("statModifier", {})
		stat = sm.get("stat", "")
		modify_type = sm.get("modifyType", "Flat")
		total = 1.0 if modify_type == "Multiplication" else 0.0
		display_name = data.get("localizedName", id)
		icon = Data.asset(data.get("icon", ""))

	func modifier() -> Dictionary:
		return {"stat": stat, "modifyType": modify_type, "modification": total}


## Alle tomes uit de data op ETome-naam.
static func all_data() -> Dictionary:
	var out := {}
	for d in Data.all("TomeData"):
		out[d.get("eTome", d.get("m_Name", ""))] = d
	return out


static func data_for(id: String) -> Dictionary:
	return all_data().get(id, {})


## Speciale tomes zonder eigen stat (TomeUtility.CheckSpecialTomes) [B].
static func is_special(id: String) -> bool:
	return id in ["Chaos", "Gambler", "Hoarder", "Balance"]


func level_of(id: String) -> int:
	return tomes[id].level if tomes.has(id) else 0


func max_level() -> int:
	return MAX_LEVEL + (Run.inventory.extra_tome_levels() if Run.inventory else 0)


## TomeData.GetUpgradeOffer: de modifier(s) die deze kaart geeft. rarity = de zeldzaamheid van de kaart
## ("New" alleen voor een tome uit de wereld: ruwe waarde). De level-up-knop vraagt Common zolang level < 1 [B] UpgradeButton.SetUpgrade.
func offer_mods(id: String, rarity: String) -> Array:
	var d := data_for(id)
	if d.is_empty():
		return []
	var sm: Dictionary = d.get("statModifier", {})
	match id:
		"Balance":
			return []     # [B] GetUpgradeOffer geeft voor Balance een lege lijst
		"Chaos":
			return [_chaos_mod(rarity)]
		"Gambler":
			return [_gamba_mod(rarity)]
		"Hoarder":
			return []
	var v: float = float(sm.get("modification", 0.0))
	if rarity != "New":
		v = Rarity.value(v, rarity, 2)
	return [{"stat": sm.get("stat", ""), "modifyType": sm.get("modifyType", "Flat"), "modification": v}]


## Chaos: 1 stat uit de lijst van 27, eigen zeldzaamheid (Luck): round(basis × f1, 3) × 1,4, daarna round(× f2, 3) [B] doc 8 §3.3.
func _chaos_mod(card_rarity: String) -> Dictionary:
	var offer: Dictionary = StatOffers.random_stat_offers(1, StatOffers.CHAOS_STATS)[0]
	var v: float = float(offer["modification"]) * CHAOS_MULTIPLIER
	v = Rarity.round_to(v * Rarity.multiplier(card_rarity), 3)
	return {"stat": offer["stat"], "modifyType": offer["modifyType"], "modification": v, "permanent": true}


## Gamba (staat uit in de data): lijst van 28, × 1,5, × kaartfactor (3 dec.), 25 % kans op × −1 [B].
func _gamba_mod(card_rarity: String) -> Dictionary:
	var offer: Dictionary = StatOffers.random_stat_offers(1, StatOffers.CHARGE_STATS)[0]
	var v: float = Rarity.round_to(float(offer["modification"]) * GAMBA_MULTIPLIER * Rarity.multiplier(card_rarity), 3)
	if randf() <= 0.25:
		v = -v
	return {"stat": offer["stat"], "modifyType": offer["modifyType"], "modification": v, "permanent": true}


## AddTome: level + 1 (tot het maximum) en de waarden optellen.
func add_tome(id: String, mods: Array) -> void:
	var t: Tome = tomes.get(id)
	if t == null:
		t = Tome.new(data_for(id))
		tomes[id] = t
		order.append(id)
	t.level = mini(t.level + 1, max_level())
	for m in mods:
		if m.get("permanent", false):
			Run.inventory.change_stat_permanent(m)
		elif m.get("stat", "") == t.stat:
			t.total += float(m.get("modification", 0.0))
	if not is_special(id):
		PlayerStats.set_source("tome:" + id, [t.modifier()])
	Events.tome_added.emit(id)


func clear_stats() -> void:
	for id in tomes:
		PlayerStats.clear_source("tome:" + id)
