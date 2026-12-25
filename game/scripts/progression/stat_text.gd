class_name StatText
## Teksten voor stat-regels op de keuzekaarten (StatUtility.GetModificationString, doc 8 §3.1).
##   Addition: waarde × 100 met %; Flat bij Armor, Evasion, Lifesteal, CritChance, CritDamage,
##   FallDamageReduction, Luck en Difficulty: ook × 100 met %; andere Flat: het getal; Multiplication: "x" + factor.

const PERCENT_FLAT := ["Armor", "Evasion", "Lifesteal", "CritChance", "CritDamage", "FallDamageReduction", "Luck", "Difficulty"]


## Leesbare naam (Stats/<Stat>_NAME uit strings_en.json).
static func stat_name(stat: String) -> String:
	return Data.text("Stats/%s_NAME" % stat, stat)


static func _num(v: float) -> String:
	if absf(v - roundf(v)) < 0.0001:
		return str(int(roundf(v)))
	var s := "%.2f" % v
	if s.find(".") >= 0:
		s = s.rstrip("0").rstrip(".")
	return s


## Eén waarde in het spel-formaat ("+8%", "+25", "x1.08"). [A] het formaat (+{0}% / {0}) volgt doc 8 §1.5.
static func value_string(stat: String, modify_type: String, v: float) -> String:
	match modify_type:
		"Multiplication":
			return "x" + _num(v)
		"Addition":
			return ("+" if v >= 0.0 else "") + _num(v * 100.0) + "%"
		_:
			if stat in PERCENT_FLAT:
				return ("+" if v >= 0.0 else "") + _num(v * 100.0) + "%"
			return ("+" if v >= 0.0 else "") + _num(v)


## Regel voor een modifier: "Damage +2.5".
static func mod_line(mod: Dictionary) -> String:
	return "%s %s" % [stat_name(mod.get("stat", "")), value_string(mod.get("stat", ""), mod.get("modifyType", "Flat"), float(mod.get("modification", 0.0)))]


## Regel "huidig -> nieuw" voor een tome-kaart.
static func change_line(stat: String, modify_type: String, current: float, next: float) -> String:
	var a := value_string(stat, modify_type, current).trim_prefix("+")
	var b := value_string(stat, modify_type, next).trim_prefix("+")
	return "%s %s -> %s" % [stat_name(stat), a, b]
