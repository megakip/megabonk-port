class_name ItemBase
extends RefCounted
## Basis van een item (ItemBase.c, doc 8 §1.1-1.3).
## Haken: init() / cleanup() (aanmaken/weggaan), on_amount_changed() (elke wijziging van amount), tick() (elke
## physics-tick, volgorde op itemTickPriority), pre_attack(dc, comp) (vóór elke speler-treffer, mag comp aanpassen),
## proc_on_hit(dc) (na een treffer met procCoefficient > 0), late_fixed_update().
## Per (stat, soort) hoogstens één modifier (StatModifiersContainer.SetModifier overschrijft) [B].

var id := ""                    # EItem-naam
var data: Dictionary = {}       # ItemData
var amount := 0
var inventory: ItemInventory = null
var _mods: Dictionary = {}      # "stat|soort" -> modifier


func setup(p_id: String, p_data: Dictionary, p_inventory: ItemInventory) -> void:
	id = p_id
	data = p_data
	inventory = p_inventory


func source() -> String:
	return "item:" + id


## ItemBase.SetStat: zet (of vervangt) één modifier van dit item.
func set_stat(stat: String, modify_type: String, value: float) -> void:
	_mods[stat + "|" + modify_type] = {"stat": stat, "modifyType": modify_type, "modification": value}
	PlayerStats.set_source(source(), _mods.values())


## Zoals set_stat, maar niets doen als deze modifier al precies zo staat: geen nieuwe bron-kopie, geen Events.stats_changed en
## geen nieuwe berekening van alle stats (24-10, H2). Voor items die een waarde op een timer opnieuw doorgeven.
func set_stat_if_changed(stat: String, modify_type: String, value: float) -> void:
	var m: Variant = _mods.get(stat + "|" + modify_type)
	if m != null and float(m["modification"]) == value:
		return
	set_stat(stat, modify_type, value)


func clear_stats() -> void:
	_mods.clear()
	PlayerStats.clear_source(source())


# --- haken (overschrijven) ---
func init() -> void:
	pass


func cleanup() -> void:
	pass


func on_amount_changed() -> void:
	pass


func tick() -> void:
	pass


func has_pre_attack() -> bool:
	return false


func pre_attack(_dc: Dictionary, _comp: Dictionary) -> void:
	pass


func has_on_hit() -> bool:
	return false


func proc_on_hit(_dc: Dictionary) -> void:
	pass


func late_fixed_update() -> void:
	pass


## De speler-node van een stage is er (ook na elke nieuwe stage): haken op PlayerHealth zetten
## (death_savers, stop_damage_checks, damage_player_called, ...).
func attach_player(_p: Node) -> void:
	pass


func health() -> Node:
	var p := player()
	return p.health if p and "health" in p else null


## Na elke schade die wij aan een vijand doen (Enemy.A_Damage voor speler-bronnen, met de schade-container).
func wants_damage_dealt() -> bool:
	return false


func on_damage_dealt(_dc: Dictionary, _dealt: float) -> void:
	pass


## Waarden voor de tekst ({value1}, {stat1}, ...) per stack (dummy-item met amount 0, doc 8 §1.5).
func desc_values() -> Dictionary:
	return {}


func display_name() -> String:
	return data.get("localizedName", id)


func description() -> String:
	var t: String = data.get("localizedDescription", "")
	var vals := desc_values()
	for k in vals:
		t = t.replace("{" + k + "}", str(vals[k]))
	return t


func icon() -> String:
	return Data.asset(data.get("icon", ""))


func rarity() -> String:
	return data.get("rarity", "Common")


# --- hulpjes voor items ---
static func pct(v: float) -> String:
	return StatText.value_string("", "Addition", v)


func player() -> Node:
	return Run.stage.player if Run.stage else null


func enemies() -> Node:
	return Run.stage.enemies if Run.stage else null


func now() -> float:
	return MyTime.time


## ItemUtility.TryProc(proc, kans) = randf() < proc × kans [B].
func try_proc(dc: Dictionary, chance: float) -> bool:
	var r := randf() < float(dc.get("proc", 1.0)) * chance
	if Events.item_proc.has_connections():
		Events.item_proc.emit(str(id), float(dc.get("proc", 1.0)), chance, r)
	return r


func hit_pos(dc: Dictionary) -> Vector3:
	return Combat.enemy_pos(int(dc.get("enemy_id", -1)))
