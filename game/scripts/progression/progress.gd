extends Node
## Meta-voortgang die tussen runs bewaard blijft (autoload "Progress"): ProgressionSaveFile + StatsSaveFile +
## SaveManager + MyAchievements + MenuMeta van het origineel (doc 3 §6, doc 4 §2, §8 en §9) [B].
##
## Twee bestanden, met dezelfde velden als het origineel (zodat een save van het spel te lezen is):
##   user://save/progression.json  silver, shopItems, characterProgression {xp, numRuns}, achievements,
##                                 claimedAchievements, purchases, inactivated, menuMeta (mapsProgress per kaart), ...
##   user://save/stats.json        stats {naam: {name, value}} (EMyStat + "<personage>Rank"), enemyLogs, times
## [O] keuze: gewone JSON. Het origineel versleutelt beide (AES-256 + Base64, SimpleEncryptor; doc 4 §9.2);
## import_original() leest zo'n versleuteld bestand wel.
##
## Wanneer naar schijf (doc 4 §9.4) [B]: het hoofdmenu opent (save_all), een kaart kiezen (save_progression),
## pauze met wijzigingen en 5 s wachttijd (stats), afsluiten. Silver en de run-tellers staan meteen in het geheugen.
##
## Testen veranderen het bestand van de speler niet: met "--autotest", "--meter", "--no-save" of een losse scène op
## de opdrachtregel (bv. test_ui.tscn) start een leeg profiel in het geheugen dat nooit wordt geschreven (volatile).
##
## Stats en prestaties (16-10-2026):
##   track_stat(naam, n)   TrackStats.AddValue: levenslang (stats.json) én deze run (run_stats); de ophogingen zelf
##                         staan in track_stats.gd (kind "TrackStats")
##   try_unlock(naam)      MyAchievements.TryUnlock + ProgressionSaveFile.CompleteAchievement
##   stat-prestaties       MyAchievements.TryStartStatTracking/OnStatUpdated/Update: stat >= targetValue, gecontroleerd
##                         hooguit één keer per seconde nadat de stat veranderde
##   gebeurtenissen        achievement_tracker.gd (kind "AchievementTracker")
##   claim_achievement     ProgressionSaveFile.ClaimAchievement: silver Easy 1, Medium 2, Hard 4, Cooked 8
##   purchase_unlockable   ProgressionSaveFile.PurchaseUnlockable
##   popup                 achievement_popup.gd (kind "AchievementPopup", AlwaysUI van het origineel)

const TRACK_STATS := preload("res://scripts/progression/track_stats.gd")
const ACHIEVEMENT_TRACKER := preload("res://scripts/progression/achievement_tracker.gd")
const ACHIEVEMENT_POPUP := preload("res://scripts/progression/achievement_popup.gd")
const RUN_STATS := preload("res://scripts/progression/run_stats.gd")
const SAVE_DIR := "user://save"
const PROGRESSION_FILE := "progression.json"
const STATS_FILE := "stats.json"
const OLD_PROFILE := "user://megabonk_progression.json"     # oude namaak-teller (alleen chestsOpened)
const SAVE_COOLDOWN := 5.0                  # MyStats/MyAchievements.saveCooldown [B] doc 4 §9.4
const MAX_SILVER := 2147483647              # ProgressionSaveFile.AddSilver [B] doc 3 §5.1
const PRICE_MULTIPLIER := 1.75              # UnlockUtility.UNLOCKABLE_PRICE_MULTIPLIER [B] doc 3 §6.2
const CHARACTER_XP_MODIFIER := 0.1          # CharacterProgression.xpModifier [B] doc 3 §6.1
## MenuMeta (ctor): de knoppen van het hoofdmenu gaan open op de stat "runs" [B] doc 4 §2
const MENU_RUNS := {"Unlocks": 1, "Leaderboards": 2, "Quests": 4, "QuickQuests": 5, "Shop": 6}
## RunConfig.tierSilverMultipliers [B] doc 4 §2
const TIER_SILVER := [1.0, 1.1, 1.2]
## Sleutel en IV van SimpleEncryptor (doc 4 §9.2) [B]; alleen om een save van het origineel te lezen.
const AES_KEY := ""      # not in the public copy: saves of the original are not read
const AES_IV := ""
## ClaimAchievement / MyAchievement.GetSilverReward [B] PSF 1147-1163, MA 1548-1573
const SILVER_REWARD := {"Easy": 1, "Medium": 2, "Hard": 4, "Cooked": 8}
const STAT_TRACKERS_COOLDOWN := 1.0         # MyAchievements.statTrackersCooldown [B] cctor
const UA_SILVER := 99999                    # [M EIGEN] zilver dat silver() toont met unlock_all (megakip 19-10)
## CompleteAchievement: het vrijgespeelde ding komt in een "nieuw"-lijst naar zijn soort; een skin in geen enkele [B]
const NEW_LIST := {"ShopItemData": "newShopItems", "MapData": "newMaps", "CharacterData": "newUnlockables",
	"WeaponData": "newUnlockables", "TomeData": "newUnlockables", "ItemData": "newUnlockables", "HatData": "newUnlockables"}
## Unlockables met een prestatie-eis (DataManager.unsortedUnlockables)
const UNLOCKABLE_CLASSES := ["CharacterData", "WeaponData", "TomeData", "ItemData", "MapData", "HatData", "SkinData", "ShopItemData"]

signal changed                              # silver of een teller veranderd (menu's verversen)
signal achievement_unlocked(achievement_name: String)   # MyAchievements.A_Unlocked (ook Events.achievement_unlocked)
signal achievement_claimed(achievement_name: String)    # ProgressionSaveFile.A_AchievementClaimed
signal unlockable_purchased(internal_name: String)      # ProgressionSaveFile.A_UnlockablePurchased
signal shop_item_changed(e_shop_item: String)           # ShopWindow.A_LevelChanged (kopen of terugbetalen)

var progression: Dictionary = {}
var stats: Dictionary = {}                  # stats.json als geheel; stats["stats"][naam] = {name, value}
var volatile := false                       # waar = nooit schrijven (tests, autotest, meter)
var loaded := false                         # SaveManager.loaded
var save_dir := SAVE_DIR
var _stats_dirty := false
var _last_stats_save := -1.0e9
var _tier_victory := false                  # ChallengesTracker.victory: baas van de laatste stage van de tier dood
var _quit_saved := false
## Alleen namaak: alles telt als vrijgespeeld en gekocht (personages, wapens, tomes, items, kaarten, tiers, menuknoppen),
## zonder iets te bewaren: uitzetten = de save zoals hij was. Aan met "-- --unlock-all" of met de instelling Unlock All
## (zichtbaar bij Show Advanced Settings). Het origineel heeft de instelling unlock_all, maar niets leest die (doc 4 §2).
## Tests en metingen (volatile) negeren de instelling, zodat hun uitkomst niet van megakips instellingen afhangt.
## [M EIGEN] megakip 19-10 (Switch-test 4, b/h): ook de winkel telt als "alles gekocht", als afgeleide waarde zonder iets te
## bewaren: shop_level = maxLevel van elk winkel-item (Weapons/Tomes 2 = 4+4 plekken, Toggler 1, Refresh/Skip/Banish 6,
## Silver 20 alleen getoond: het zilver-inkomen in de run rekent met het echte niveau, 21-10), terugbetalen kan niet, en
## silver() geeft UA_SILVER. Alle schrijfplekken (add_silver,
## spend_silver, kopen, terugbetalen, de stat silver) werken op de echte waarde (_real_silver, _real_shop_level); een
## aankoop-poging met unlock_all verandert niets. Zilver uit een run (en claimen) gaat naar de echte save.
var unlock_all: bool:
	get:
		return _unlock_all_cmd or (not volatile and Settings != null and int(Settings.get_value("unlock_all")) == 1)
	set(v):
		_unlock_all_cmd = v
var _unlock_all_cmd := false

var run_stats := RUN_STATS.new()            # RunStats van de huidige (of laatste) run
var track: Node = null                      # TrackStats (track_stats.gd)
var tracker: Node = null                    # AchievementTracker (achievement_tracker.gd)
var popup: CanvasLayer = null               # AchievementPopup (achievement_popup.gd)
var _stat_trackers: Dictionary = {}         # MyAchievements.statTrackers: statName -> [MyAchievement]
var _queued_stats: Dictionary = {}          # queuedStatNames (als set)
var _stat_clock := 0.0                      # Unity Time.time: loopt niet tijdens een pauze [A]
var _next_stat_check := 0.0                 # nextStatTrackersCheck
var _progression_dirty := false             # MyAchievements.hasUnsavedChanges
var _next_progression_save := -1.0e9        # MyAchievements.nextSaveTimeReady
var _unlockable_of: Dictionary = {}         # prestatie -> unlockable (DataManager.Load -> SetUnlockable)
var _shop_max: Dictionary = {}              # eShopItem -> maxLevel uit de data (voor unlock_all; vast, één keer gelezen)
var _next_count_flush := 0.0                # _stat_clock vanaf wanneer TrackStats zijn tellers weer doorgeeft (hooguit 1x per s)
var _ach_set: Dictionary = {}               # naam -> true: kopie van progression["achievements"] voor has_achievement (24-10, H1)
var _ach_arr: Array = []                    # de lijst waar _ach_set bij hoort (zelfde object en zelfde lengte, anders opnieuw)
var _ach_n := -1


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Progression.Init: MyAchievements, AchievementTracker en TrackStats (in die volgorde) [B]
	tracker = ACHIEVEMENT_TRACKER.new()
	tracker.name = "AchievementTracker"
	add_child(tracker)
	track = TRACK_STATS.new()
	track.name = "TrackStats"
	add_child(track)
	popup = ACHIEVEMENT_POPUP.new()
	popup.name = "AchievementPopup"
	add_child(popup)
	unlock_all = "--unlock-all" in OS.get_cmdline_user_args()
	volatile = _is_test_run()
	if volatile:
		reset()
	else:
		load_saves()
	Events.player_died.connect(_on_player_died)
	Events.game_over.connect(_on_game_over)
	Events.boss_defeated.connect(_on_boss_defeated)
	Events.run_started.connect(_on_run_started)
	Events.pause_changed.connect(_on_pause_changed)
	Events.player_inventory_initialized.connect(_on_inventory_initialized)
	Settings.setting_changed.connect(func(n: String, _v: Variant, _o: Variant) -> void:
		if n == "unlock_all":
			if OS.has_feature("switch_nx") or float(preload("res://scripts/core/quality.gd").value("perf_log", 0.0)) > 0.0:
				print("[unlock] unlock_all=%s" % unlock_all)     # Switch-logboek: de wissel (megakip 19-10)
			changed.emit())                  # menu's verversen (personages, kaarten, knoppen)


static func _is_test_run() -> bool:
	var user := OS.get_cmdline_user_args()
	# --bench/--bench-queue: de meetrun van het debugmenu (BenchGate, laden-groep 19-10) schrijft ook niets
	for a in ["--autotest", "--meter", "--no-save", "--bench", "--bench-queue"]:
		if a in user:
			return true
	# een losse scène op de opdrachtregel (testscènes); het spel zelf start zonder. "--import" (assets inlezen) is ook
	# geen spelsessie: anders schrijft het afsluiten de save opnieuw (en na het laden kunnen stat-prestaties klaar zijn).
	for a in OS.get_cmdline_args():
		if a == "--import" or (a.ends_with(".tscn") and not a.ends_with("main_menu.tscn")):
			return true
	return false


# ---------------------------------------------------------------- laden en schrijven

## Leeg profiel (ProgressionSaveFile.Init / StatsSaveFile.Init: vult aan wat ontbreekt).
func reset() -> void:
	progression = {}
	stats = {}
	_init_defaults()
	loaded = true
	run_stats.reset()
	_after_load()


## SaveManager.Load: lees beide bestanden; ontbrekende velden worden aangevuld (geen versiebeheer, doc 4 §9.3).
func load_saves() -> void:
	progression = _read_json(save_dir.path_join(PROGRESSION_FILE))
	stats = _read_json(save_dir.path_join(STATS_FILE))
	var fresh_stats := stats.is_empty()
	_init_defaults()
	# de oude namaak bewaarde alleen de kistenteller in een eigen bestand
	if fresh_stats and FileAccess.file_exists(OLD_PROFILE):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(OLD_PROFILE))
		if typeof(d) == TYPE_DICTIONARY:
			set_stat("chestsOpened", float(d.get("chestsOpened", 0)))
	loaded = true
	_after_load()
	changed.emit()


## Leest een save van het origineel (map met progression.json en stats.json, versleuteld of gewoon). Voor de meter:
## dezelfde beginstand als de meetkopie van het echte spel (MegaTest). Schrijft niets.
func import_original(dir: String) -> bool:
	var p := _read_json(dir.path_join(PROGRESSION_FILE))
	var s := _read_json(dir.path_join(STATS_FILE))
	if p.is_empty():
		return false
	progression = p
	stats = s
	_init_defaults()
	loaded = true
	_after_load()
	changed.emit()
	return true


## SaveManager.A_SavesLoaded: MyAchievements.TryStartStatTracking (en de kroon-controle, zie AchievementTracker).
## Het origineel bouwt de stat-trackers één keer per sessie; de namaak laadt soms opnieuw (testen, meter), dus elke keer.
func _after_load() -> void:
	if track:
		track.discard_counts()                   # de stats zijn vervangen: wat nog te tellen stond hoort bij het oude profiel
	_progression_dirty = false
	_start_stat_tracking()
	if tracker:
		tracker.check_crown()


## Pad van de save van de meetkopie van het origineel (re/meter: bedrijf Ved, product MegaTest, steamId 0).
static func megatest_dir() -> String:
	return OS.get_environment("USERPROFILE").replace("\\", "/").path_join("AppData/LocalLow/Ved/MegaTest/Saves/CloudDir/0")


func save_all() -> void:
	save_progression()
	save_stats()


## SaveManager.SaveProgression (alleen als loaded en niet usingNoSave).
func save_progression() -> void:
	if volatile or not loaded:
		return
	_write_json(PROGRESSION_FILE, progression)
	_progression_dirty = false               # A_ProgressionSaved -> MyAchievements.OnProgressionSaved [B]


func save_stats() -> void:
	if track:
		track.flush_counts()                     # TrackStats telt gebundeld (H1): eerst doorgeven, dan schrijven
	if volatile or not loaded:
		return
	_write_json(STATS_FILE, stats)
	_stats_dirty = false
	_last_stats_save = Time.get_ticks_msec() / 1000.0


## SaveManager.SaveTemp: eerst <naam>.tmp, dan vervangen met <naam>.bak als vorige versie.
func _write_json(file: String, data: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(save_dir)
	var path := save_dir.path_join(file)
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_error("Progress: kan %s niet schrijven" % tmp)
		return
	f.store_string(JSON.stringify(data, "  ", false))
	f.close()
	var dir := DirAccess.open(save_dir)
	if FileAccess.file_exists(path):
		if FileAccess.file_exists(path + ".bak"):
			dir.remove(file + ".bak")
		dir.rename(file, file + ".bak")
	dir.rename(file + ".tmp", file)


## JSON lezen; versleutelde tekst (Base64, origineel) eerst ontsleutelen.
func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var txt := FileAccess.get_file_as_string(path).strip_edges()
	if txt != "" and not txt.begins_with("{"):
		txt = _decrypt(txt)
	var d: Variant = JSON.parse_string(txt)
	return d if typeof(d) == TYPE_DICTIONARY else {}


## SimpleEncryptor: AES-256-CBC met PKCS7-opvulling, daarna Base64 [B]/[A] doc 4 §9.2.
static func _decrypt(b64: String) -> String:
	if AES_KEY == "":
		return ""
	var data := Marshalls.base64_to_raw(b64)
	if data.is_empty() or data.size() % 16 != 0:
		return ""
	var aes := AESContext.new()
	aes.start(AESContext.MODE_CBC_DECRYPT, AES_KEY.hex_decode(), AES_IV.hex_decode())
	var out := aes.update(data)
	aes.finish()
	var pad := out[out.size() - 1] if out.size() > 0 else 0
	if pad >= 1 and pad <= 16:
		out = out.slice(0, out.size() - pad)
	return out.get_string_from_utf8()


## Init van ProgressionSaveFile en StatsSaveFile: wat ontbreekt aanvullen.
func _init_defaults() -> void:
	var p := progression
	p["gold"] = maxi(int(p.get("gold", 0)), 0)
	p["silver"] = clampi(int(p.get("silver", 0)), 0, MAX_SILVER)
	var shop: Dictionary = p.get("shopItems", {})
	for v in Data.enum_values("EShopItem").values():
		if not shop.has(str(v)):
			shop[str(v)] = 0
	p["shopItems"] = shop
	var cp: Dictionary = p.get("characterProgression", {})
	for v in Data.enum_values("ECharacter").values():
		if not cp.has(str(v)):
			cp[str(v)] = {"xp": 0, "numRuns": 0}
	p["characterProgression"] = cp
	for k in ["achievements", "claimedAchievements", "purchases", "inactivated", "newUnlockables", "newShopItems", "newMaps"]:
		if typeof(p.get(k)) != TYPE_ARRAY:
			p[k] = []
	if not p.has("hasNewQuestDone"):
		p["hasNewQuestDone"] = false
	var mm: Dictionary = p.get("menuMeta", {})
	if not mm.has("lastSelectedMap"):
		mm["lastSelectedMap"] = "Forest"
	if typeof(mm.get("mapsProgress")) != TYPE_DICTIONARY:
		mm["mapsProgress"] = {}
	for k in ["hasVisitedUnlocks", "hasVisitedQuests", "hasVisitedShop"]:
		if not mm.has(k):
			mm[k] = false
	p["menuMeta"] = mm
	var st: Dictionary = stats.get("stats", {})
	for v in Data.enum_values("EMyStat").values():
		if not st.has(str(v)):
			st[str(v)] = {"name": str(v), "value": 0.0}
	stats["stats"] = st
	if typeof(stats.get("enemyLogs")) != TYPE_DICTIONARY and typeof(stats.get("enemyLogs")) != TYPE_ARRAY:
		stats["enemyLogs"] = {}
	if typeof(stats.get("times")) != TYPE_DICTIONARY:
		stats["times"] = {"Crypt": 0.0}


# ---------------------------------------------------------------- stats (MyStats)

func stat(name: String) -> float:
	if track and track.has_pending():
		track.flush_counts()                     # wie leest ziet ook wat TrackStats nog gebundeld had (H1)
	return _stat_raw(name)


func _stat_raw(name: String) -> float:
	var e: Variant = (stats.get("stats", {}) as Dictionary).get(name)
	return float((e as Dictionary).get("value", 0.0)) if e is Dictionary else 0.0


## MyStats.SetValueForce: de waarde mag ook omlaag; daarna A_StatUpdated (de stat-prestaties) [B].
func set_stat(name: String, value: float) -> void:
	if track and track.has_pending():
		track.flush_counts()                     # een vaste waarde komt na wat al geteld was (TrackStats telt gebundeld, H1)
	_set_stat_raw(name, value)


func _set_stat_raw(name: String, value: float) -> void:
	var st: Dictionary = stats.get("stats", {})
	st[name] = {"name": name, "value": value}
	stats["stats"] = st
	_stats_dirty = true
	_on_stat_updated(name)


## MyStats.AddValue (alleen levenslang). Het origineel gooit een fout als de waarde zou dalen [B]; hier een waarschuwing.
func add_stat(name: String, amount: float) -> void:
	if amount < 0.0:
		push_warning("Progress: stat %s mag alleen omhoog (%s)" % [name, amount])
		return
	_set_stat_raw(name, _stat_raw(name) + amount)


## TrackStats.AddValue [B] TS 2549-2795: levenslang (MyStats) én deze run (RunStats). Stats in float, de API in int.
func track_stat(name: String, amount: int) -> void:
	add_stat(name, float(amount))
	run_stats.add(name, float(amount))


## Een stat van deze run (RunStats.GetStat: afgerond, 0 als hij ontbreekt).
func run_stat(name: String) -> int:
	if track and track.has_pending():
		track.flush_counts()
	return run_stats.get_stat(name)


## Stat "runs": aantal keer doodgegaan (TrackStats.OnDead) [B].
func runs() -> int:
	return int(stat("runs"))


# ---------------------------------------------------------------- silver

## Het zilver dat de menu's tonen en de winkel controleert. [M EIGEN] Met unlock_all UA_SILVER (alleen getoond, nooit
## bewaard); schrijven gaat altijd via _real_silver().
func silver() -> int:
	return UA_SILVER if unlock_all else _real_silver()


## Het zilver van de save (progression.silver), ook met unlock_all.
func _real_silver() -> int:
	return int(progression.get("silver", 0))


## PlayerInventory.AddSilver -> ProgressionSaveFile.AddSilver: meteen in het geheugen, begrensd [B] doc 3 §5.1.
## Op de echte waarde, ook met unlock_all (zilver uit de run en van quests gaat naar de save).
func add_silver(n: int) -> void:
	if n == 0:
		return
	progression["silver"] = clampi(_real_silver() + n, 0, MAX_SILVER)
	if n >= 1:
		track_stat("silverEarned", n)        # TrackStats.OnSilverChange (A_SilverChanged, alleen winst) [B]
	set_stat("silver", _real_silver())       # MyStats.SetValueForce("silver", silver), aan het eind van AddSilver [B]
	changed.emit()


## Silver uitgeven (unlocks, winkel). false als het niet genoeg is. RemoveSilver werkt de stat "silver" niet bij [B].
## [M EIGEN] Met unlock_all is alles al gekocht: niets te betalen en de save blijft zoals hij is.
func spend_silver(n: int) -> bool:
	if unlock_all:
		return n <= silver()
	if n > _real_silver():
		return false
	progression["silver"] = _real_silver() - n
	changed.emit()
	return true


# ---------------------------------------------------------------- menu (MenuMeta)

## Is een knop van het hoofdmenu open? Unlocks 1, Leaderboards 2, Quests 4, QuickQuests 5, Shop 6 runs [B].
func menu_unlocked(button: String) -> bool:
	return unlock_all or runs() >= int(MENU_RUNS.get(button, 0))


## Niveau van een winkel-item (eShopItem). [M EIGEN] Met unlock_all het maximum uit de data ("alles gekocht"), zonder
## de save te veranderen; een eShopItem zonder ShopItemData (Gold) houdt zijn echte niveau.
func shop_level(item: String) -> int:
	if unlock_all:
		var mx := _shop_max_of(item)
		if mx >= 0:
			return mx
	return _real_shop_level(item)


## Het niveau in de save (progression.shopItems), ook met unlock_all.
func _real_shop_level(item: String) -> int:
	return int((progression.get("shopItems", {}) as Dictionary).get(item, 0))


## maxLevel van het winkel-item uit de data, -1 als er geen is (vast: één keer opgebouwd).
func _shop_max_of(item: String) -> int:
	if _shop_max.is_empty():
		for sd in Data.all("ShopItemData"):
			_shop_max[str(sd.get("eShopItem", ""))] = int(sd.get("maxLevel", 0))
	return int(_shop_max.get(item, -1))


# ---------------------------------------------------------------- winkel (ShopItemData, ProgressionSaveFile; 16-10-2026)
# Voor het winkelscherm (scripts/ui/shop_window.gd). Een winkel-item = de ShopItemData-json (sd); het niveau staat in
# progression.shopItems onder eShopItem.

## ShopItemData.GetMaxLevel [B] ShopItemData.c:591: Weapons = a_weaponSlots + a_weaponSlots2 klaar, Tomes = a_tomeSlots +
## a_tomeSlots2 klaar (0 tot 2), anders maxLevel. [M EIGEN] Met unlock_all tellen de slot-quests als klaar (maxLevel 2).
func shop_max_level(sd: Dictionary) -> int:
	if not unlock_all:
		match str(sd.get("eShopItem", "")):
			"Weapons":
				return int(has_achievement("a_weaponSlots")) + int(has_achievement("a_weaponSlots2"))
			"Tomes":
				return int(has_achievement("a_tomeSlots")) + int(has_achievement("a_tomeSlots2"))
	return int(sd.get("maxLevel", 5))


## ShopItemData.GetPrice/GetLevelPrice [B] ShopItemData.c:248-312: niveau 0 = price, anders
## round(exponentialMultiplier^L x price) (half naar even) + L x linearIncrease. Zonder x1,75 (alleen unlockables).
static func shop_price_at(sd: Dictionary, level: int) -> int:
	var price := int(sd.get("price", 0))
	if level <= 0:
		return price
	var e := float(sd.get("exponentialMultiplier", 1.0))
	return int(XpUtility.round_half_even(pow(e, level) * price)) + level * int(sd.get("linearIncrease", 0))


## Prijs van het volgende niveau (GetPrice).
func shop_price(sd: Dictionary) -> int:
	return shop_price_at(sd, shop_level(str(sd.get("eShopItem", ""))))


## GetRefundPrice: wat het laatste niveau kostte (volledig terug) [B] ShopItemData.c:312.
func shop_refund_price(sd: Dictionary) -> int:
	return shop_price_at(sd, shop_level(str(sd.get("eShopItem", ""))) - 1)


func shop_is_max_level(sd: Dictionary) -> bool:
	return shop_max_level(sd) <= shop_level(str(sd.get("eShopItem", "")))


## CanBuy: niet op het hoogste niveau en genoeg silver [B] ShopItemData.c:526.
func shop_can_buy(sd: Dictionary) -> bool:
	return not shop_is_max_level(sd) and silver() >= shop_price(sd)


## CanRefund: canRefund en niveau > 0 [B]. [M EIGEN] Met unlock_all nooit: het niveau is afgeleid (terugbetalen zou de
## echte save veranderen).
func shop_can_refund(sd: Dictionary) -> bool:
	return not unlock_all and bool(sd.get("canRefund", true)) and shop_level(str(sd.get("eShopItem", ""))) > 0


## ProgressionSaveFile.PurchaseShopItem [B] PSF 904: CanBuy -> silver - prijs (zonder de stat silver, zoals
## RemoveSilver), niveau + 1. Niet schrijven (gebeurt bij de volgende pauze/menu/afsluiten). Met unlock_all staat alles
## op het maximum (CanBuy onwaar); geschreven wordt alleen op de echte waarden.
func purchase_shop_item(sd: Dictionary) -> bool:
	if not shop_can_buy(sd) or unlock_all:
		return false
	var item := str(sd.get("eShopItem", ""))
	var price := shop_price(sd)
	if price > _real_silver():
		return false
	progression["silver"] = _real_silver() - price
	var shop: Dictionary = progression["shopItems"]
	shop[item] = _real_shop_level(item) + 1
	shop_item_changed.emit(item)
	changed.emit()
	return true


## ProgressionSaveFile.RefundShopItem [B] PSF 975: CanRefund -> AddSilver(terugprijs) (ook de stat silver en
## silverEarned, zoals A_SilverChanged), dan niveau - 1.
func refund_shop_item(sd: Dictionary) -> bool:
	if not shop_can_refund(sd):
		return false
	var item := str(sd.get("eShopItem", ""))
	var back := shop_refund_price(sd)
	var shop: Dictionary = progression["shopItems"]
	shop[item] = _real_shop_level(item) - 1
	add_silver(back)
	shop_item_changed.emit(item)
	changed.emit()
	return true


## Winkel-item Silver in de run [B] ChallengesTracker.OnInventoryInitialized (ChallengesTracker.c:1471-1502, eerste
## stage): SilverIncreaseMultiplier + value / 100 x niveau (Addition; 2,5 -> +0,025 per niveau).
## [M EIGEN] 21-10 (Switch-test 4, b): met unlock_all telt het echte niveau uit de save (_real_shop_level), niet het getoonde
## maximum 20: unlock_all is alleen een weergave, en het zilver uit de run gaat naar de echte save (anders +50 % erbij).
func _on_inventory_initialized(_inv: Node) -> void:
	var lvl := _real_shop_level("Silver")
	var sd: Dictionary = Data.so("ShopItemData", "SilverMultiplier")
	var mods: Array = []
	if lvl > 0:
		mods = [{"stat": "SilverIncreaseMultiplier", "modifyType": "Addition",
			"modification": float(sd.get("value", 2.5)) / 100.0 * lvl}]
	PlayerStats.set_source("shop:Silver", mods)


# ---------------------------------------------------------------- unlocks (MyAchievements, UnlockableBase)

## Naam waaronder een unlockable in purchases/inactivated staat (GetInternalName = de enum-naam).
static func internal_name(so: Dictionary) -> String:
	for k in ["eCharacter", "eWeapon", "eItem", "eTome", "eMap", "eHat", "eShopItem"]:
		if so.has(k) and typeof(so[k]) == TYPE_STRING:
			return str(so[k])
	return str(so.get("m_Name", ""))


## UnlockableBase.GetPrice: round(price x 1,75), half naar even [B] doc 3 §6.2. Skins: round(6 x skinType x 1,75).
static func price_of(so: Dictionary) -> int:
	if str(so.get("_class", "")) == "SkinData":
		var t := int(Data.enum_values("ESkinType").find_key(str(so.get("skinType", "Default"))))
		return int(XpUtility.round_half_even(6.0 * t * PRICE_MULTIPLIER))
	return int(XpUtility.round_half_even(float(so.get("price", 0)) * PRICE_MULTIPLIER))


func has_achievement(name: String) -> bool:
	var arr: Variant = progression.get("achievements")
	if not arr is Array:
		return false
	# een set naast de lijst (24-10, H1): bij honderden prestaties was 'in' een lange zoektocht, en AchievementTracker vraagt het
	# elke tik. De set wordt opnieuw gemaakt zodra de lijst een ander object is of een andere lengte heeft (alles wat erbij
	# komt gaat met append; tests en laden maken een nieuwe lijst).
	if (arr as Array).size() != _ach_n or not is_same(arr, _ach_arr):
		_ach_set = {}
		for a in (arr as Array):
			_ach_set[a] = true
		_ach_arr = arr
		_ach_n = (arr as Array).size()
	return _ach_set.has(name)


## Prestatie die een unlockable vrijzet, of "". Het veld heet per soort anders: achievementRequirement (personage,
## kaart), AchievementRequirement (wapen, tome), unlockRequirement (item, hoed, skin, winkel-item) [B].
static func requirement_of(so: Dictionary) -> String:
	for k in ["achievementRequirement", "AchievementRequirement", "unlockRequirement"]:
		var r: Variant = so.get(k)
		if r is String and str(r) != "":
			return Data.ref_name(str(r))
	return ""


## MyAchievements.IsUnlocked(unlockable): ingeschakeld, de prestatie klaar (of geen prestatie nodig) én de
## unlockable-eis gekocht (GetUnlockableRequirement: bij een personage zijn startwapen, als dat zelf een prestatie
## vraagt) [B]. Zo is Megachad zwart zolang Aura niet gekocht is.
func is_unlocked(so: Dictionary) -> bool:
	if not bool(so.get("isEnabled", true)):
		return false
	if unlock_all:
		return true
	var req := requirement_of(so)
	if req != "" and not has_achievement(req):
		return false
	var need := unlockable_requirement(so)
	return need.is_empty() or is_purchased(need)


## CharacterData.GetUnlockableRequirement: het startwapen als dat een eigen prestatie heeft, anders niets [B].
static func unlockable_requirement(so: Dictionary) -> Dictionary:
	if str(so.get("_class", "")) != "CharacterData":
		return {}
	var w := Data.ref(str(so.get("weapon", "")))
	return w if not w.is_empty() and requirement_of(w) != "" else {}


## MyAchievements.IsPurchased: GetPrice() < 1 of gekocht.
func is_purchased(so: Dictionary) -> bool:
	return unlock_all or price_of(so) < 1 or internal_name(so) in (progression.get("purchases", []) as Array)


## MyAchievements.IsActivated: niet uit te zetten = altijd aan; anders niet in inactivated. Uit te zetten = prijs >= 1
## met een prestatie, of canAlwaysToggle [B]. Een lege lijst (de gewone stand) kost geen prijs- en eis-berekening.
## [A] inactivated telt alleen zolang de Toggler gekocht is (shop_level, dus ook met unlock_all). In het origineel kan
## dat niet anders (Toggler is niet terug te betalen); hier wel: wat megakip met Unlock everything uitzette, komt zo weer
## in de pool zodra hij Unlock everything uitzet zonder een echte Toggler, en terug uit als hij het weer aanzet.
func is_activated(so: Dictionary) -> bool:
	var arr: Array = progression.get("inactivated", [])
	if arr.is_empty() or not internal_name(so) in arr:
		return true
	var toggleable := (price_of(so) >= 1 and requirement_of(so) != "") or bool(so.get("canAlwaysToggle", false))
	return not toggleable or shop_level("Toggler") <= 0


## MyAchievements.CanToggleActivation [B] (MyAchievements.c, CanToggleActivation): winkel-item Toggler gekocht
## (shopItems[Toggler] > 0), dan canAlwaysToggle, of GetPrice() > 0 met een prestatie-eis en geen personage of hoed.
## [M EIGEN] Met unlock_all telt de Toggler als gekocht (shop_level).
func can_toggle_activation(so: Dictionary) -> bool:
	if so.is_empty() or shop_level("Toggler") <= 0:
		return false
	if bool(so.get("canAlwaysToggle", false)):
		return true
	var cls := str(so.get("_class", ""))
	return price_of(so) > 0 and requirement_of(so) != "" and cls != "CharacterData" and cls != "HatData"


## UnlockContainer.ToggleActivation / MyButtonUnlock.Update [B]: alleen gekocht en aan/uit-baar; aan -> de naam in
## inactivated, uit -> eruit. Geeft de nieuwe stand (true = aan), of null als het niet kan. Zoals het origineel geen
## hasUnsavedChanges: bewaard wordt bij de volgende SaveProgression (hoofdmenu, kaart kiezen, afsluiten).
func toggle_activation(so: Dictionary) -> Variant:
	if not is_purchased(so) or not can_toggle_activation(so):
		return null
	var arr: Array = progression["inactivated"]
	var n := internal_name(so)
	if is_activated(so):
		if not n in arr:
			arr.append(n)
		return false
	arr.erase(n)
	return true


## MyAchievements.IsAvailable: gekocht, aan en vrijgespeeld.
func is_available(so: Dictionary) -> bool:
	return is_purchased(so) and is_activated(so) and is_unlocked(so)


## Personage kiesbaar: IsAvailable (gekocht, aan, vrijgespeeld incl. het startwapen) [B].
func character_available(cd: Dictionary) -> bool:
	return is_available(cd)


## CharacterData.IsBlackedOutInCharacterSelectionScreen omgekeerd: de naam is zichtbaar als de prestatie klaar is, of
## als stat questsCompleted >= numQuestsRequiredForVisibilityInCharacterSelection [B].
func character_name_visible(cd: Dictionary) -> bool:
	var req := requirement_of(cd)
	return unlock_all or req == "" or has_achievement(req) 		or stat("questsCompleted") >= float(cd.get("numQuestsRequiredForVisibilityInCharacterSelection", 0))


func map_unlocked(md: Dictionary) -> bool:
	return is_unlocked(md)


# ---------------------------------------------------------------- prestaties (MyAchievements, ProgressionSaveFile)

## DataManager.GetAchievement: alleen ingeschakelde prestaties (MyAchievement en ChallengeData), op internalName [B].
## {} als hij niet bestaat of uit staat.
static func achievement_data(name: String) -> Dictionary:
	var a: Dictionary = Data.so("MyAchievement", name)
	if a.is_empty():
		a = Data.so("ChallengeData", name)
	return a if not a.is_empty() and bool(a.get("isEnabled", false)) else {}


## Wat de prestatie vrijspeelt (MyAchievement.unlockable, gezet in DataManager.Load), of {}. Alleen als de prestatie aan
## staat; elke prestatie speelt hooguit één ding vrij [B].
func unlockable_of(name: String) -> Dictionary:
	if _unlockable_of.is_empty():
		for cls in UNLOCKABLE_CLASSES:
			for u in Data.all(cls):
				var req := requirement_of(u)
				if req != "" and not achievement_data(req).is_empty():
					_unlockable_of[req] = u
	return _unlockable_of.get(name, {})


## MyAchievements.TryUnlock [B] MAs 1498-1611: niets als hij al klaar is of niet (ingeschakeld) bestaat; anders
## CompleteAchievement, hasUnsavedChanges, A_TryUnlock en A_Unlocked. Geen blokkade in challenges of in het menu.
func try_unlock(name: String) -> bool:
	if has_achievement(name):
		return false
	var ach := achievement_data(name)
	if ach.is_empty():
		return false
	_complete_achievement(name)
	_progression_dirty = true
	if Run.autotest:
		print("Progress: prestatie %s (%.1f s)" % [name, MyTime.run_timer])
	_on_achievement_unlocked(name, ach)
	achievement_unlocked.emit(name)
	Events.achievement_unlocked.emit(name)
	changed.emit()
	return true


## ProgressionSaveFile.CompleteAchievement [B] PSF 563-773: het vrijgespeelde ding in newUnlockables / newShopItems /
## newMaps (skin: geen), hasNewQuestDone = true, de naam in achievements. Geen silver en niet schrijven.
func _complete_achievement(name: String) -> void:
	var u := unlockable_of(name)
	var list := str(NEW_LIST.get(str(u.get("_class", "")), ""))
	if list != "":
		var arr: Array = progression[list]
		var n := internal_name(u)
		if not n in arr:
			arr.append(n)
	progression["hasNewQuestDone"] = true
	(progression["achievements"] as Array).append(name)


## TrackStats.OnAchievementUnlocked [B] TS 4330-4480: in de lijst van deze run; questsCompleted = aantal klare
## prestaties (alle soorten, ook niet geclaimd); bij een challenge ook challengesCompleted.
## RunUnlockables.OnAchievementUnlocked is leeg: een nieuw item komt niet in de pool van de lopende run [B].
func _on_achievement_unlocked(name: String, ach: Dictionary) -> void:
	run_stats.achievements.append(name)
	set_stat("questsCompleted", (progression["achievements"] as Array).size())
	if str(ach.get("_class", "")) == "ChallengeData":
		set_stat("challengesCompleted", type_progress("Challenges")["completed"])


## MyAchievements.GetAchievementTypeProgress [B] MAs 4494-4677: per soort het aantal klaar, totaal en niet geclaimd.
func type_progress(achievement_type: String) -> Dictionary:
	var out := {"completed": 0, "total": 0, "unclaimed": 0}
	var src: Array = Data.all("ChallengeData") if achievement_type == "Challenges" else Data.all("MyAchievement")
	for a in src:
		if not bool(a.get("isEnabled", false)) or str(a.get("achievementType", "")) != achievement_type:
			continue
		out["total"] += 1
		var n := str(a.get("internalName", a.get("m_Name", "")))
		if has_achievement(n):
			out["completed"] += 1
			if not is_claimed(n):
				out["unclaimed"] += 1
	return out


func is_claimed(name: String) -> bool:
	return name in (progression.get("claimedAchievements", []) as Array)


## MyButtonQuest: alleen claimen als hij klaar is en nog niet geclaimd (die controle zit in de knop, niet in Claim) [B].
func can_claim(name: String) -> bool:
	return has_achievement(name) and not is_claimed(name)


## ProgressionSaveFile.HasUnclaimedQuests: claimedAchievements.Count != achievements.Count [B].
func has_unclaimed_quests() -> bool:
	return (progression["claimedAchievements"] as Array).size() != (progression["achievements"] as Array).size()


## MyAchievement.GetSilverReward: Easy 1, Medium 2, Hard 4, Cooked 8 [B].
static func silver_reward(ach: Dictionary) -> int:
	return int(SILVER_REWARD.get(str(ach.get("difficulty", "")), 0))


## ProgressionSaveFile.ClaimAchievement [B] PSF 1112-1173: naam in claimedAchievements, silver erbij (AddSilver), dan
## A_AchievementClaimed. Zelf geen controle: dat doet de knop (can_claim). Niet schrijven [B].
func claim_achievement(name: String) -> void:
	var ach := achievement_data(name)
	if ach.is_empty():
		return
	var cl: Array = progression["claimedAchievements"]
	if not name in cl:
		cl.append(name)
	add_silver(silver_reward(ach))
	achievement_claimed.emit(name)


## ProgressionSaveFile.PurchaseUnlockable [B] PSF 776-874: genoeg silver en nog niet gekocht -> RemoveSilver(prijs),
## naam in purchases, A_UnlockablePurchased (TrackStats: unlocksPurchased = aantal purchases). Niet schrijven [B].
## [M EIGEN] Met unlock_all telt alles al als gekocht: geen aankoop, de save blijft zoals hij is.
func purchase_unlockable(so: Dictionary) -> bool:
	if unlock_all:
		return false
	var price := price_of(so)
	if _real_silver() < price:
		return false
	var n := internal_name(so)
	var pur: Array = progression["purchases"]
	if n in pur:
		return false
	progression["silver"] = _real_silver() - price
	pur.append(n)
	set_stat("unlocksPurchased", pur.size())
	unlockable_purchased.emit(n)
	changed.emit()
	return true


## MyAchievements.TryStartStatTracking [B] MAs 1181-1495: per prestatie met een statName: al gehaald -> meteen
## TryUnlock; nog niet klaar -> in statTrackers[statName].
func _start_stat_tracking() -> void:
	_stat_trackers = {}
	_queued_stats = {}
	for a in Data.all("MyAchievement"):
		var st := str(a.get("statName", ""))
		var n := str(a.get("internalName", a.get("m_Name", "")))
		if st == "" or not bool(a.get("isEnabled", false)) or has_achievement(n):
			continue
		if float(a.get("targetValue", 0)) <= stat(st):
			try_unlock(n)
			continue
		if not _stat_trackers.has(st):
			_stat_trackers[st] = []
		(_stat_trackers[st] as Array).append(a)


## MyAchievements.OnStatUpdated: een stat met een tracker komt in de wachtrij [B].
func _on_stat_updated(name: String) -> void:
	if _stat_trackers.has(name):
		_queued_stats[name] = true


## MyAchievements.Update [B] MAs 1689-2101: hooguit één keer per seconde (Time.time) de stats in de wachtrij
## nalopen: targetValue <= levenslange waarde -> TryUnlock en uit de tracker.
func _process(delta: float) -> void:
	if not get_tree().paused:
		_stat_clock += delta
	# TrackStats telt kills, crits, XP, goud en projectielen gebundeld (H1). Doorgeven: meteen als de prestatie-controle hieronder
	# mag lopen en een stat met een tracker erbij zit (dan ziet die controle het in dezelfde beeldstap, zoals toen elke stat
	# direct omhoog ging), anders hooguit 1x per seconde.
	if track.has_pending():
		if _stat_clock >= _next_count_flush or (_stat_clock > _next_stat_check and track.touches_tracked(_stat_trackers)):
			_next_count_flush = _stat_clock + STAT_TRACKERS_COOLDOWN
			track.flush_counts()
	if not _queued_stats.is_empty() and _stat_clock > _next_stat_check:
		_next_stat_check = _stat_clock + STAT_TRACKERS_COOLDOWN
		check_stat_trackers()


## De stat-prestaties nu nalopen (ook voor testen, zonder de wachttijd van 1 s).
func check_stat_trackers() -> void:
	if track:
		track.flush_counts()
	var names := _queued_stats.keys()
	_queued_stats = {}
	for st in names:
		var lst: Array = _stat_trackers.get(st, [])
		var v := stat(str(st))
		var done: Array = []
		for a in lst:
			if float(a.get("targetValue", 0)) <= v:
				try_unlock(str(a.get("internalName", a.get("m_Name", ""))))
				done.append(a)
		for a in done:
			lst.erase(a)
		if lst.is_empty():
			_stat_trackers.erase(st)


# ---------------------------------------------------------------- personage (CharacterProgression)

func _char(name: String) -> Dictionary:
	var cp: Dictionary = progression.get("characterProgression", {})
	if not cp.has(name):
		cp[name] = {"xp": 0, "numRuns": 0}
	return cp[name]


func character_runs(e_character: String) -> int:
	return int(_char(e_character).get("numRuns", 0))


func character_xp(e_character: String) -> int:
	return int(_char(e_character).get("xp", 0))


## CharacterProgression.GetRank = XpToLevel(xp) + 1 [B] doc 3 §6.1.
func character_rank(e_character: String) -> int:
	return XpUtility.xp_to_level(character_xp(e_character)) + 1


## Voortgang naar de volgende rang (0..1), voor de balk onder "Rank N". [A] zelfde tabel als de levels.
func character_rank_progress(e_character: String) -> float:
	var xp := character_xp(e_character)
	var lv := XpUtility.xp_to_level(xp)
	var a := XpUtility.level_to_xp(lv)
	var b := XpUtility.level_to_xp(lv + 1)
	return clampf(float(xp - a) / float(maxi(b - a, 1)), 0.0, 1.0)


# ---------------------------------------------------------------- kaarten (MenuMeta.mapsProgress, MapProgress)

## MapProgress van een kaart (sleutel = EMap-naam, bv. "Forest").
func map_progress(e_map: String) -> Dictionary:
	var mm: Dictionary = progression["menuMeta"]
	var mp: Dictionary = mm["mapsProgress"]
	if not mp.has(e_map):
		mp[e_map] = {"tierNotifications": [], "tierChallengeNotifications": [], "newMapNotification": false,
			"lastSelectTier": 0, "completedTiers": [], "tierCompletionsWithCharacters": {"0": []},
			"numRunsByTier": {}, "tierHighscores": {}, "tierFastestTimes": {}}
	return mp[e_map]


## MenuMeta.GetHighestCompletedTier: -1 als er nog niets voltooid is [B].
func highest_completed_tier(e_map: String) -> int:
	var best := -1
	for t in map_progress(e_map).get("completedTiers", []):
		best = maxi(best, int(t))
	return best


## MapStatsWindow.RefreshTiers: tier i kiesbaar als i <= hoogste voltooide tier + 1 [B].
func tier_selectable(e_map: String, tier: int) -> bool:
	return unlock_all or tier <= highest_completed_tier(e_map) + 1


func tier_runs(e_map: String, tier: int) -> int:
	return int((map_progress(e_map).get("numRunsByTier", {}) as Dictionary).get(str(tier), 0))


## Beste aantal kills (MapProgress.tierHighscores), -1 als er nog geen is.
func tier_highscore(e_map: String, tier: int) -> int:
	return int((map_progress(e_map).get("tierHighscores", {}) as Dictionary).get(str(tier), -1))


## Snelste tijd tot de baas van de tier (MapProgress.tierFastestTimes), -1 als er nog geen is.
func tier_fastest(e_map: String, tier: int) -> float:
	return float((map_progress(e_map).get("tierFastestTimes", {}) as Dictionary).get(str(tier), -1.0))


func last_selected_map() -> String:
	return str(progression["menuMeta"].get("lastSelectedMap", "Forest"))


## MapSelectionUi.OnMapSelected: lastSelectedMap schrijven en SaveProgression [B] doc 4 §2.
func select_map(e_map: String) -> void:
	progression["menuMeta"]["lastSelectedMap"] = e_map
	save_progression()


func last_selected_tier(e_map: String) -> int:
	return int(map_progress(e_map).get("lastSelectTier", 0))


func select_tier(e_map: String, tier: int) -> void:
	map_progress(e_map)["lastSelectTier"] = tier


static func e_map_of(map_name: String) -> String:
	return str(Data.so("MapData", map_name).get("eMap", map_name.trim_prefix("Map")))


static func map_name_of(e_map: String) -> String:
	for m in Data.all("MapData"):
		if str(m.get("eMap", "")) == e_map:
			return str(m.get("m_Name", ""))
	return "Map" + e_map


# ---------------------------------------------------------------- run-gebeurtenissen

## GameManager.A_RunStarted: RunStats.OnNewRun (nieuwe run-stats en -prestaties) [B].
func _on_run_started() -> void:
	track.flush_counts()                         # wat nog bij de vorige run hoort, vóór de run-stats leeg gaan
	_tier_victory = false
	run_stats.reset()


## TrackStats.OnDead (A_Died): stat runs + 1 [B]; MyPlayer.OnPlayerDied: highscore van de tier (kills) [B].
func _on_player_died() -> void:
	track.flush_counts()
	track_stat("runs", 1)
	_set_highscore()


## ChallengesTracker.OnStagebossDefeated: victory als de baas van de laatste stage van de tier dood is, en de snelste
## tijd (runTimer) van die tier (ook bij de eindbaas) [B] doc 4 §8.2.
func _on_boss_defeated(final_boss: bool) -> void:
	if not Run.in_run:
		return
	track.flush_counts()
	if final_boss or Run.is_tier_final_stage():
		_tier_victory = true
		var mp := map_progress(e_map_of(Run.map_name))
		var times: Dictionary = mp.get("tierFastestTimes", {})
		var key := str(Run.tier)
		var old := float(times.get(key, INF))
		times[key] = minf(old, MyTime.run_timer)
		mp["tierFastestTimes"] = times


## A_GameOver [B] doc 4 §8.1: ChallengesTracker.OnGameOver (numRunsByTier + 1; bij victory: personage bij
## tierCompletionsWithCharacters en CompleteTier) en ProgressionSaveFile.OnGameOver (personage-XP += round(run-XP x 0,1),
## numRuns + 1, stat <personage>Rank). Geen schrijfactie hier; dat doet het menu (MainMenu.Start).
func _on_game_over(victory: bool) -> void:
	track.flush_counts()
	var e_map := e_map_of(Run.map_name)
	var mp := map_progress(e_map)
	var key := str(Run.tier)
	var nr: Dictionary = mp.get("numRunsByTier", {})
	nr[key] = int(nr.get(key, 0)) + 1
	mp["numRunsByTier"] = nr
	var e_char := str(Run.character_data().get("eCharacter", Run.character))
	if victory or _tier_victory:
		var tc: Dictionary = mp.get("tierCompletionsWithCharacters", {})
		var lst: Array = tc.get(key, [])
		if not e_char in lst:
			lst.append(e_char)
		tc[key] = lst
		mp["tierCompletionsWithCharacters"] = tc
		var ct: Array = mp.get("completedTiers", [])
		if not Run.tier in ct and not float(Run.tier) in ct:
			ct.append(Run.tier)
		mp["completedTiers"] = ct
	if victory:
		_set_highscore()           # InteractablePortalFinal.DoFinishGame: MapProgress.SetKills
	var run_xp := 0
	if Run.inventory and "xp" in Run.inventory:
		run_xp = int(Run.inventory.xp)
	var c := _char(e_char)
	c["xp"] = int(c.get("xp", 0)) + int(XpUtility.round_half_even(run_xp * CHARACTER_XP_MODIFIER))
	c["numRuns"] = int(c.get("numRuns", 0)) + 1
	set_stat(e_char.to_lower() + "Rank", character_rank(e_char))
	_tier_victory = false
	tracker.check_crown()
	if Run.autotest:
		var keys := ["kills", "eliteKills", "bossKills", "skeletonKills", "goblinKills", "crits", "xpGained", "goldEarned",
			"goldSpent", "chestsOpened", "chestsBought", "itemsPickedUp", "projectilesFired", "potsBroken", "powerupsUsed",
			"evades", "runs", "silverEarned"]
		print("Progress: run-stats %s; prestaties deze run %s" % [", ".join(keys.map(func(k: String) -> String:
			return "%s=%d" % [k, run_stat(k)])), run_stats.achievements])
	changed.emit()


## MapProgress.SetKills: de hoogste kills per tier (sleutel lastSelectTier) [B].
func _set_highscore() -> void:
	if not Run.in_run and not Run.victory:
		return
	var mp := map_progress(e_map_of(Run.map_name))
	var hs: Dictionary = mp.get("tierHighscores", {})
	var key := str(Run.tier)
	hs[key] = maxf(float(hs.get(key, 0.0)), float(Run.kills))
	mp["tierHighscores"] = hs


## MyStats.OnPause en MyAchievements.OnPause: bij een pauze schrijven als er iets veranderd is en de wachttijd van 5 s
## voorbij is [B] doc 4 §9.4. Prestaties: binnen de wachttijd blijft de save "gewijzigd", ook bij hervatten [B] MAs 4067-4171.
func _on_pause_changed(p: bool) -> void:
	track.flush_counts()                         # voor het schrijven hieronder (en tijdens de pauze loopt _stat_clock niet)
	var now := Time.get_ticks_msec() / 1000.0
	if p and _stats_dirty and now - _last_stats_save >= SAVE_COOLDOWN:
		save_stats()
	if now < _next_progression_save:
		_progression_dirty = true
	elif p and _progression_dirty:
		_next_progression_save = now + SAVE_COOLDOWN
		save_progression()


## OnApplicationQuit: beide bestanden schrijven.
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_save_on_quit()


func _exit_tree() -> void:
	_save_on_quit()


func _save_on_quit() -> void:
	if _quit_saved:
		return
	_quit_saved = true
	save_all()
