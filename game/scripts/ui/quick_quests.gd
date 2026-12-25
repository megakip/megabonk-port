extends RefCounted
## Snelle quests linksboven in het hoofdmenu (QuickQuestsWindow + QuickQuestContainer + MyAchievement) [B]:
##  - bron: alle MyAchievements en ChallengeData (DataManager.unsortedAchievements);
##  - filter: zichtbaar (IsVisible) en nog niet klaar (IsCompleted = naam in progression.achievements);
##  - volgorde: voortgang aflopend, dan moeilijkheid oplopend (Easy, Medium, Hard, Cooked), dan een willekeurig getal;
##  - hoogstens 4 (numMaxQuests). Het venster kiest één keer per menu (de plekken blijven staan).
## Een quest = QuestEntry uit de dump (menu_hoofd) [M]: icoon 65 x 65, naam (24, #f0ff00), beschrijving (23), balk
## 216 x 6 met breedte x voortgang en kleur HSV(t/3, 1, 1), tekst "{nu} / {doel}" in die kleur half naar wit.
## Naam en icoon: van de achievement zelf, anders van wat hij vrijspeelt (_unlockable: personage, wapen, tome, item,
## kaart, hoed, skin, winkel-item).

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const K := preload("res://scripts/ui/ui_kit.gd")
const META := preload("res://scripts/ui/meta_ui.gd")
const ENTRY := "Tabs/Menu/Content/Main/W_Quests/WindowLayers/Content/QuestEntry"
const MAX_QUESTS := 4                         # QuickQuestsWindow.numMaxQuests [B]
const PITCH := 95.0                           # QuestEntry 85 hoog + 10 ertussen (dump) [M]
const BAR_W := 216.0                          # ProgressContainer/Progress (dump) [M]
const DIFFICULTY := {"Easy": 0, "Medium": 1, "Hard": 2, "Cooked": 3}
## soorten unlockables en hun veld met de achievement (DataManager.Load: SetUnlockable) [B]
const UNLOCKABLES := {"CharacterData": "achievementRequirement", "WeaponData": "AchievementRequirement",
	"TomeData": "AchievementRequirement", "ItemData": "unlockRequirement", "MapData": "achievementRequirement",
	"HatData": "unlockRequirement", "SkinData": "unlockRequirement", "ShopItemData": "unlockRequirement"}

static var _unlockable_of: Dictionary = {}     # achievement-naam -> unlockable


## Vult het venster `window` (W_Quests, al gebouwd zonder de QuestEntry's) met de quests uit de save.
static func fill(dump: Dictionary, window: Control) -> void:
	var content := window.get_node_or_null("WindowLayers/Content") as Control
	var layers := window.get_node_or_null("WindowLayers") as Control
	if content == null:
		return
	var tpl := UNITY_UI.template(dump, "UI", ENTRY, 0)
	var quests := pick()
	for i in quests.size():
		var holder := Control.new()
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		holder.position = Vector2(5, 5 + i * PITCH)
		holder.size = Vector2(480, 85)
		content.add_child(holder)
		_fill_entry(UNITY_UI.build_template(tpl, holder), tpl, quests[i])
	# ContentSizeFitter: het venster (en de schaduw) zo hoog als de quests [A]
	var h := quests.size() * PITCH
	content.size.y = h
	if layers:
		layers.size.y = h + 40.0


## QuickQuestsWindow.GetAllAchievements + TryInit: de eerste 4 na filter en sortering.
static func pick() -> Array:
	var all: Array = Data.all("MyAchievement") + Data.all("ChallengeData")
	var list: Array = all.filter(func(a: Dictionary) -> bool: return is_visible(a) and not Progress.has_achievement(_name(a)))
	var tie := {}
	for a in list:
		tie[_name(a)] = randi()                     # GetTie: Random.Range(int.MinValue, int.MaxValue), ongeseed [B]
	var prog := {}
	for a in list:
		prog[_name(a)] = progress(a)
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa: float = prog[_name(a)]
		var pb: float = prog[_name(b)]
		if pa != pb:
			return pa > pb
		var da := int(DIFFICULTY.get(str(a.get("difficulty", "")), 0))
		var db := int(DIFFICULTY.get(str(b.get("difficulty", "")), 0))
		if da != db:
			return da < db
		return int(tie[_name(a)]) < int(tie[_name(b)]))
	return list.slice(0, MAX_QUESTS)


static func _name(a: Dictionary) -> String:
	return str(a.get("internalName", a.get("m_Name", "")))


## MyAchievement.GetProgress: clamp(stat / targetValue, 0, 1); zonder stat (challenges) 1 als klaar, anders 0 [B].
static func progress(a: Dictionary) -> float:
	var st := str(a.get("statName", ""))
	if st == "":
		return 1.0 if Progress.has_achievement(_name(a)) else 0.0
	var target := float(a.get("targetValue", 0))
	if target == 0.0:
		return 0.0
	return clampf(Progress.stat(st) / target, 0.0, 1.0)


## MyAchievement.GetCurrentValue: round(stat), half naar even [B].
static func current_value(a: Dictionary) -> int:
	var st := str(a.get("statName", ""))
	if st == "":
		return 1 if Progress.has_achievement(_name(a)) else 0
	return int(XpUtility.round_half_even(Progress.stat(st)))


## MyAchievement.IsVisible [B]: aan; verborgen alleen als hij al klaar is; skins alleen als het personage vrij is;
## challenges alleen als de kaart vrij is en de tier van de challenge al voltooid.
static func is_visible(a: Dictionary) -> bool:
	if not bool(a.get("isEnabled", true)):
		return false
	if bool(a.get("isHidden", false)) and not Progress.has_achievement(_name(a)):
		return false
	match str(a.get("achievementType", "")):
		"Skins":
			var skin := unlockable(a)
			if skin.is_empty():
				return false
			return Progress.is_unlocked(_character(str(skin.get("character", ""))))
		"Challenges":
			var md := Data.so("MapData", Progress.map_name_of(str(a.get("map", ""))))
			if md.is_empty() or not Progress.is_unlocked(md):
				return false
			return int(a.get("tier", 0)) in Progress.map_progress(str(a.get("map", ""))).get("completedTiers", []).map(func(t: Variant) -> int: return int(t))
	return true


static func _character(e_character: String) -> Dictionary:
	for cd in Data.all("CharacterData"):
		if str(cd.get("eCharacter", "")) == e_character or str(cd.get("m_Name", "")) == e_character:
			return cd
	return {}


## Wat de achievement vrijspeelt (DataManager.Load -> SetUnlockable), of {}.
static func unlockable(a: Dictionary) -> Dictionary:
	if _unlockable_of.is_empty():
		for cls in UNLOCKABLES:
			for u in Data.all(cls):
				var r: Variant = u.get(UNLOCKABLES[cls])
				if r is String and str(r) != "" and bool(u.get("isEnabled", true)):
					_unlockable_of[Data.ref_name(str(r))] = u
	return _unlockable_of.get(_name(a), {})


## GetDisplayName: eigen naam (+ " n" bij iteraties [A]), anders de naam van de unlockable.
static func display_name(a: Dictionary) -> String:
	var n: Variant = a.get("localizedName")
	if n is String and str(n) != "":
		if bool(a.get("useIterations", false)):
			return "%s %d" % [n, int(a.get("achIteration", 0)) + 1]
		return str(n)
	return str(unlockable(a).get("localizedName", _name(a)))


## GetUnlockRequirement: de beschrijving met {value} (targetValue als "N0": 5,000) en de vertaalde sleutels [B].
static func description(a: Dictionary) -> String:
	var s := str(a.get("localizedDescription", "")) if a.get("localizedDescription") is String else ""
	var val := ""
	if float(a.get("targetValueFloat", 0.0)) != 0.0:
		val = str(a.get("targetValueFloat"))
	elif str(a.get("targetValueString", "")) != "":
		val = str(a.get("targetValueString"))
	else:
		val = META.n0(int(a.get("targetValue", 0)))
	s = s.replace("{value}", val)
	for k in a.get("serializedLocalizationKeys", []):
		s = s.replace("{%s}" % k.get("key", ""), str(k.get("localizedValue", "")))
	return s



static func icon(a: Dictionary) -> Texture2D:
	var u := unlockable(a)
	return K.icon(u.get("icon") if not u.is_empty() else a.get("icon"))


## QuickQuestContainer.SetQuest [B].
static func _fill_entry(made: Dictionary, tpl: Array, a: Dictionary) -> void:
	var ic := UNITY_UI.texture_in(made.get("Content/IconContainer/IconContainer (1)"))
	if ic:
		ic.texture = icon(a)
	META.put_fit(made, tpl, "Content/Details/T_Name", display_name(a))
	META.put_fit(made, tpl, "Content/Details/T_Desc", description(a))
	var t := progress(a)
	var col := Color.from_hsv(t / 3.0, 1.0, 1.0)          # MyColorUtility.GetRedToGreenGradient [B]
	var bar: Control = made.get("Content/Details/ProgressContainer/Progress/ProgressBar")
	if bar:
		bar.size.x = BAR_W * t                            # localScale.x = t
		bar.modulate = Color.WHITE
		if bar is ColorRect:
			(bar as ColorRect).color = col
		else:
			bar.self_modulate = col
	var txt_col := Color(col.r + (1.0 - col.r) * 0.5, col.g + (1.0 - col.g) * 0.5, col.b + (1.0 - col.b) * 0.5, 1.0)
	var lab := META.put_fit(made, tpl, "Content/Details/ProgressContainer/TextContainer/Text (TMP)",
		"%d / %d" % [current_value(a), int(a.get("targetValue", 0))])
	if lab:
		lab.add_theme_color_override("font_color" if lab is Label else "default_color", txt_col)

