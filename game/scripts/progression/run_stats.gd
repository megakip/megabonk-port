extends RefCounted
## RunStats (RunStats.c) [B]: de stats van één run, naast de levenslange MyStats. Leeg bij elke nieuwe run
## (GameManager.A_RunStarted -> OnNewRun); daarna blijven ze staan tot de volgende run, dus het sterf- en winscherm
## lezen ze nog. Elke TrackStats.AddValue schrijft hier en in MyStats (Progress.track_stat).
## De schade per bron (RunStats.damageSources) houdt de namaak al bij in Run.damage_by_source.

var stats: Dictionary = {}              # naam -> float (int-API, float-opslag) [B]
var achievements: Array[String] = []    # deze run voltooid (TrackStats.OnAchievementUnlocked) [B]


## OnNewRun [B]: nieuwe stats en een lege prestatielijst.
func reset() -> void:
	stats = {}
	achievements = []


## De ingebouwde RunStats.AddValue in TrackStats.AddValue: oud + waarde [B]/[A] doc 11 (decompiler toont "+ 0,0").
func add(name: String, value: float) -> void:
	stats[name] = float(stats.get(name, 0.0)) + value


## GetStat [B]: 0 als hij ontbreekt, anders RoundToInt (half naar even).
func get_stat(name: String) -> int:
	if not stats.has(name):
		return 0
	return int(XpUtility.round_half_even(float(stats[name])))
