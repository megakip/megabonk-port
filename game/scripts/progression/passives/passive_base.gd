class_name PassiveBase
extends RefCounted
## Basis van een personage-passive (PassiveAbility.c, doc 8 §4.1).
## Eigen modifiers (bron "passive", bron 8 in PlayerStatsNew.UpdateStat). Bijna alle passives luisteren naar
## PlayerXp.A_LevelUp en zetten één modifier `level × waarde` die de oude vervangt [B].

var id := ""                    # EPassive
var data: Dictionary = {}       # PassiveData
var _mods: Dictionary = {}


func setup(p_id: String, p_data: Dictionary) -> void:
	id = p_id
	data = p_data


func set_stat(stat: String, modify_type: String, value: float) -> void:
	_mods[stat + "|" + modify_type] = {"stat": stat, "modifyType": modify_type, "modification": value}
	PlayerStats.set_source("passive", _mods.values())


func get_stat_value(stat: String, modify_type: String) -> float:
	var m: Dictionary = _mods.get(stat + "|" + modify_type, {})
	return float(m.get("modification", 0.0))


func init() -> void:
	pass


## Events loskoppelen (de stat-bron wist PlayerStats.reset() bij een nieuwe run).
func cleanup() -> void:
	pass


func on_level_up(_level: int, _old_level: int) -> void:
	pass


func tick() -> void:
	pass


func on_stage_started() -> void:
	pass


## De speler-node van een stage is er: haken op PlayerHealth zetten.
func attach_player(_p: Node) -> void:
	pass


## Waarden voor de tekst ({value1}, {stat1}).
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


func player() -> Node:
	return Run.stage.player if Run.stage else null
