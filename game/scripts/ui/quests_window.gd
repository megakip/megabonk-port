extends "res://scripts/ui/meta_window.gd"
## Het Quests-scherm van het hoofdmenu (W_Quests2NEW: QuestsWindowNew + MyButtonQuest + MyButtonTabsQuest +
## QuestsFooter, C/_global/*.c) [B]. Claimen gaat via Progress.claim_achievement.
## Opbouw uit UI-dumps van het origineel [M] (re/meter: beeld_menu, beeld_unlocks, beeld_kopen):
##   menu_quests      het raam, de tabs (met voortgang en het oranje getal), quests in alle staten, schuifbalk
##   quests_footer    een klare quest gekozen: de footer gevuld (beschrijving, "Character - Megachad", "1 Silver")
##   quests_geclaimd  na het claimen: de eerste quest zonder ClaimOverlay, met HoveringOverlay (muis erop)
## Regels [B] (QuestsWindowNew.c, MyButtonQuest.c, MyButtonTabsQuest.c, QuestsFooter.c, MyAchievements.c):
##  - tabs Characters, Weapons, Tomes, Items, General, Challenges, Skins, Hats; alleen soorten met een zichtbare quest
##    (MyAchievement.IsVisible); per tab "{klaar} / {totaal}" met een balk (rood -> groen) en het aantal niet-geclaimde;
##  - kop "{klaar:N0}/{totaal:N0}" (alle prestaties, verborgen pas na het halen) met een balk;
##  - lijst per tab: aan en zichtbaar; claimbaar bovenaan, met "Sort Completed" de geclaimde onderaan, dan
##    MyAchievement.CompareTo (sortingOrder, de unlockable (UnlockableBase.CompareTo), internalName, silver);
##  - een quest: achtergrond #3F81B5 (klaar) of #444B57, rand in de kleur van de moeilijkheid (Easy #CCFFD0, Medium
##    #009DFF, Hard #FF1027, Cooked #FFE000), icoon wit (klaar) of zwart, "{nu:N0}/{doel:N0}" of "0 / 1" / "1 / 1" met
##    balk, beloning "<size=110%><sprite name=silver></size> n" zolang niet klaar, vinkje (rand-kleur half naar wit, 0,4)
##    als klaar of geclaimd, ClaimOverlay met "<size=115%><sprite name=silver></size> n" als klaar en niet geclaimd;
##  - hover: HoveringOverlay en schaal 1,01 (MyButton.hoverScale); de footer toont de quest en blijft staan;
##  - klik (0,1 s na het kiezen) op een klare, niet-geclaimde quest: claimen (silver Easy 1 .. Cooked 8), de overlay
##    weg, munten naar het zilver rechtsboven (ClaimCoinsEffectNew, geluid ClaimCoins), het getal van de tab - 1. Niet
##    opnieuw sorteren [B].
##  - menuMeta.hasVisitedQuests = true bij de eerste keer openen (QuestsWindowNew.Start) [B].
## Benaderd [A]: de munten (eigen eenvoudige deeltjes), het vinkje van "Sort Completed" (niet gedumpt), de breedte van
## een tab die niet in de dump staat (Challenges).

const NET_SORT := preload("res://scripts/ui/net_sort.gd")
const QUICK_QUESTS := preload("res://scripts/ui/quick_quests.gd")
const UNLOCKS := preload("res://scripts/ui/unlocks_window.gd")
const DUMP := "menu_quests"
const W := "Tabs/W_Quests2NEW"
const SCROLL := W + "/WindowLayers/Content/ScrollRect"
const CONTENT := SCROLL + "/Content"
const TABS := W + "/WindowLayers/Tabs/ButtonGroups"
const FOOT := W + "/Footer/Footer"
const HEAD := W + "/Header/Header/HeaderContent/Info (1)"
const TOGGLE := W + "/MyWindow/WindowLayers/Content/ToggleContainer/ToggleBtn"
## EAchievementType in de volgorde van de tabs (GetAchievementTypeIndex) [B]
const TAB_TYPES := ["Characters", "Weapons", "Tomes", "Items", "General", "Challenges", "Skins", "Hats"]
## breedte van de tabs in de dump [M] (HorizontalLayoutGroup met de breedte van de tekst)
const TAB_WIDTHS := {"Characters": 200.01, "Weapons": 173.01, "Tomes": 149.01, "Items": 140.0, "General": 164.01,
	"Skins": 141.51, "Hats": 140.0}
const DIFFICULTY_COLORS := {"Easy": Color("ccffd0"), "Medium": Color("009dff"), "Hard": Color("ff1027"),
	"Cooked": Color("ffe000")}
const DEFAULT_DIFF := Color("0ca7fa")             # uncommonColor [B]
const BG_DEFAULT := Color(0.2667, 0.2941, 0.3412)  # bgColorDefault #444B57 [B]
const BG_DONE := Color(0.2471, 0.5059, 0.7098)     # bgColorCompleted #3F81B5 [B]
const ROW_PAD := Vector2(30, 20)                  # eerste quest (265; 185) in de inhoud (235; 165) [M]
const ROW_H := 60.0
const ROW_PITCH := 68.0                           # 185 -> 253 [M]
const CLICK_GUARD := 0.1                          # MyButtonQuest.OnClick: 0,1 s na het kiezen [B]
const HOVER_SCALE := 1.01                         # hoverScale [B]
const FOOT_SPACING := 1.5                         # VerticalLayoutGroup met force expand: 939 / 976,0 / 1009,3 [M]

var current_tab := 0
var _types: Array = []               # zichtbare soorten
var _tabs: Array = []                # {type, root, made, bg, progress}
var _rows: Array = []                # {root, made, ach, btn, claim}
var _row_tpl: Array = []
var _tab_tpl: Array = []
var _tab_tpl_sel: Array = []
var _foot: Dictionary = {}
var _hover := -1
var _selected_at := -1.0e9
var _toggle_icon: Control
var _coins: Array = []
var _started := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()


func _build() -> void:
	_build_frame(DUMP, W, [CONTENT + "/", TABS + "/", FOOT + "/Content/", FOOT + "/Progress/Progress/Text (TMP)",
		FOOT + "/UnlockContainer (2)/Icon"])
	# de titel "Quests" staat in een vak zo breed als de tekst (HorizontalLayoutGroup): niet afbreken [M]
	var title := UNITY_UI.label_in(_ui.get(W + "/Header/Header/HeaderContent/T_Title"))
	if title is Label:
		(title as Label).autowrap_mode = TextServer.AUTOWRAP_OFF
		(title as Label).clip_text = false
	elif title is RichTextLabel:
		(title as RichTextLabel).autowrap_mode = TextServer.AUTOWRAP_OFF
	_make_scroll(SCROLL, CONTENT, SCROLL + "/Scrollbar")
	var back: Control = _ui.get(W + "/Header/Header/B_Back")
	if back:
		_hook(back, close)
	var geclaimd := UNITY_UI.load_dump("quests_geclaimd")
	var base := UNITY_UI.template(_dump, "UI", CONTENT + "/QuestPrefabNew", 0)          # klaar, niet geclaimd
	var prog := UNITY_UI.template(_dump, "UI", CONTENT + "/QuestPrefabNew(Clone)", 1)   # bezig (T_Reward)
	var hov := UNITY_UI.template(geclaimd, "UI", CONTENT + "/QuestPrefabNew", 0)        # HoveringOverlay
	var out: Array = []
	for n in base:
		if n.path == "Outline":
			for m in hov:
				if m.path == "HoveringOverlay":
					var h: Dictionary = m.duplicate()
					h["x"] = 0.0
					h["y"] = 0.0
					h["w"] = 1370.0                          # de dump had de geschaalde rij (1,01)
					h["h"] = ROW_H
					out.append(h)
		if n.path == "ClaimOverlay/Alert (2)":
			var a: Dictionary = n.duplicate()
			a["alert"] = true
			out.append(a)
			continue
		out.append(n)
		if n.path == "Content/Reward/RawImage":
			for m in prog:
				if str(m.path).begins_with("Content/Reward/T_Reward"):
					out.append(m)
	_row_tpl = out
	_tab_tpl_sel = UNITY_UI.template(_dump, "UI", TABS + "/B_General", 0)
	_tab_tpl = UNITY_UI.template(_dump, "UI", TABS + "/B_General(Clone)", 0)
	_build_footer()
	_build_toggle()


# ---------------------------------------------------------------- tabs

## QuestsWindowNew.Awake: een tab per soort met een zichtbare quest (eenmalig) [B].
func _make_tabs() -> void:
	for t in _tabs:
		(t.root as Control).queue_free()
	_tabs.clear()
	_types.clear()
	for ty in TAB_TYPES:
		for a in all_quests():
			if str(a.get("achievementType", "")) == ty and QUICK_QUESTS.is_visible(a):
				_types.append(ty)
				break
	var parent: Control = _ui.get(TABS)
	if parent == null:
		return
	var pn := _node(TABS)
	var x := 0.0
	for i in _types.size():
		var ty: String = _types[i]
		var w := _tab_width(ty)
		var root := Control.new()
		root.name = "B_" + ty
		root.position = Vector2(x, 0)
		root.size = Vector2(w, float(pn.get("h", 80)))
		parent.add_child(root)
		var made := UNITY_UI.build_template(_adapt_tab(_tab_tpl_sel, w), root)
		for k in made:
			(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
		var btn: Control = made.get("")
		var bg: ColorRect = null
		if btn:
			btn.mouse_filter = Control.MOUSE_FILTER_STOP
			for ch in btn.get_children():
				if ch is ColorRect:
					bg = ch
			var idx := i
			_hook(btn, func() -> void: select_tab(idx, true))
		var lab := UNITY_UI.label_in(made.get("Text (TMP)"))
		if lab:
			UNITY_UI.set_text(lab, tab_label(ty), 0, 24.0)
		# Unclaimed: het oranje getal (Image RoundedSquare + AlertIcon) [B]
		var unc: Control = made.get("Text (TMP)/Unclaimed")
		if unc:
			var n := _tpl_node(_tab_tpl_sel, "Text (TMP)/Unclaimed")
			unc.rotation = 0.0
			var rot := deg_to_rad(float(n.get("rot", 0.0)))
			var s := maxf(float(n.get("s", 1.0)), 0.01)
			var k := absf(cos(rot)) + absf(sin(rot))
			var a := Vector2(float(n.w), float(n.h)) / (s * k)
			var c := unc.position + unc.size * 0.5
			unc.size = a
			unc.position = c - a * 0.5
			add_alert(unc, 0.0)
		_tabs.append({"type": ty, "root": root, "made": made, "bg": bg, "button": btn})
		x += w
	_refresh_tab_numbers()


func _tpl_node(tpl: Array, rel: String) -> Dictionary:
	for n in tpl:
		if n.path == rel:
			return n
	return {}


## Een tab-sjabloon (200,01 breed) naar breedte w: de balk en de tekst met de rand mee, het getal rechts [M].
static func _adapt_tab(tpl: Array, w: float) -> Array:
	var w0 := float(tpl[0].w) if not tpl.is_empty() else w
	var dw := w - w0
	var out: Array = []
	for n in tpl:
		var m: Dictionary = n.duplicate()
		var rel: String = n.path
		if rel == "" or rel == "Text (TMP)" or rel == "Text (TMP)/Info":
			m["w"] = float(n.w) + dw
		elif rel == "Text (TMP)/Info/Progress" or rel == "Text (TMP)/Info/T_Progress":
			m["w"] = float(n.w) + dw
		elif rel.begins_with("Text (TMP)/Unclaimed"):
			m["x"] = float(n.x) + dw
		out.append(m)
	return out


func _tab_width(ty: String) -> float:
	if TAB_WIDTHS.has(ty):
		return float(TAB_WIDTHS[ty])
	# [A] zelfde marge als "Characters" (200,01 breed) rond de tekst, minstens 140
	var f := UNITY_UI.font("alagard SDF")
	var w_ref := f.get_string_size("Characters", HORIZONTAL_ALIGNMENT_LEFT, -1, 24).x
	var w := f.get_string_size(tab_label(ty), HORIZONTAL_ALIGNMENT_LEFT, -1, 24).x
	return maxf(140.0, w + (200.01 - w_ref))


static func tab_label(ty: String) -> String:
	match ty:
		"Characters": return Data.text("Unlockables/CHARACTERS", "Characters")
		"Weapons": return Data.text("Unlockables/WEAPONS", "Weapons")
		"Tomes": return Data.text("Unlockables/TOME_BOOKS", "Tomes")
		"Items": return Data.text("Unlockables/ITEMS", "Items")
		"General": return Data.text("SettingsHeaders/GENERAL", "General")
		"Challenges": return Data.text("Other/CHALLENGES", "Challenges")
		"Skins": return Data.text("Unlockables/CHARACTER_COLORS", "Skins")
		"Hats": return Data.text("Unlockables/HATS", "Hats")
	return ty


## MyButtonTabsQuest.Set [B]: "{klaar} / {totaal}", balk klaar/totaal (rood -> groen), Unclaimed als > 0.
func _refresh_tab_numbers() -> void:
	for t in _tabs:
		var p := type_progress(str(t.type))
		var made: Dictionary = t.made
		var tp := UNITY_UI.label_in(made.get("Text (TMP)/Info/T_Progress"))
		if tp:
			UNITY_UI.set_text(tp, "%d / %d" % [int(p.completed), int(p.total)], 0, 20.0)
		var bar: Control = made.get("Text (TMP)/Info/Progress/PorgressBar")
		var full: Control = made.get("Text (TMP)/Info/Progress")
		if bar and full and int(p.total) > 0:
			var f := float(p.completed) / float(p.total)
			bar.size.x = full.size.x * f
			_tint(bar, Color.from_hsv(clampf(f, 0.0, 1.0) / 3.0, 1.0, 1.0))
		var unc: Control = made.get("Text (TMP)/Unclaimed")
		if unc:
			unc.visible = int(p.unclaimed) > 0
			var ul := UNITY_UI.label_in(made.get("Text (TMP)/Unclaimed/Text (TMP)"))
			if ul:
				UNITY_UI.set_text(ul, str(int(p.unclaimed)), 0, 18.0)


## MyAchievements.GetAchievementTypeProgress [B] (MyAchievements.c:4500-4677): over de zichtbare quests van de soort
## (MyAchievement.IsVisible): klaar, totaal en niet geclaimd. (Progress.type_progress telt alle quests die aan staan.)
static func type_progress(ty: String) -> Dictionary:
	var out := {"completed": 0, "total": 0, "unclaimed": 0}
	for a in all_quests():
		if str(a.get("achievementType", "")) != ty or not QUICK_QUESTS.is_visible(a):
			continue
		out["total"] += 1
		var n := _name(a)
		if Progress.has_achievement(n):
			out["completed"] += 1
			if not Progress.is_claimed(n):
				out["unclaimed"] += 1
	return out


static func _tint(c: Control, col: Color) -> void:
	for ch in c.get_children():
		if ch is ColorRect:
			(ch as ColorRect).color = col


## Tab kiezen: ButtonNavigationSelectionOnly.ButtonPressed -> OnTabSelected -> Refresh [B].
func select_tab(i: int, sound := false) -> void:
	if _tabs.is_empty():
		return
	i = clampi(i, 0, _tabs.size() - 1)
	if sound:
		SFX.play_lin("Enter5", 0.75, randf_range(0.98, 1.02), 0.0, 0.06)
	current_tab = i
	for k in _tabs.size():
		var bg: ColorRect = _tabs[k].bg
		if bg:
			bg.color.a = 1.0 if k == i else 0.0      # MyButtonTabs selectedColor / defaultColor [B]
	refresh_list()


# ---------------------------------------------------------------- lijst

## Alle prestaties van DataManager.unsortedAchievements (MyAchievement en ChallengeData).
static func all_quests() -> Array:
	return Data.all("MyAchievement") + Data.all("ChallengeData")


static func _name(a: Dictionary) -> String:
	return str(a.get("internalName", a.get("m_Name", "")))


## QuestsWindowNew.Refresh [B].
func refresh_list() -> void:
	for r in _rows:
		(r.root as Control).queue_free()
	_rows.clear()
	_hover = -1
	if _tabs.is_empty():
		return
	var ty: String = _tabs[current_tab].type
	var list: Array = all_quests().filter(func(a: Dictionary) -> bool:
		return str(a.get("achievementType", "")) == ty and bool(a.get("isEnabled", false)))
	var sort_done := _toggle_on()
	NET_SORT.sort(list, func(a: Dictionary, b: Dictionary) -> int:
		var ca := int(Progress.can_claim(_name(a)))
		var cb := int(Progress.can_claim(_name(b)))
		if ca != cb:
			return -1 if ca > cb else 1
		if sort_done:
			var la := int(Progress.is_claimed(_name(a)))
			var lb := int(Progress.is_claimed(_name(b)))
			if la != lb:
				return NET_SORT.cmp_int(la, lb)
		return compare_quests(a, b), NET_SORT.list_capacity(list.size()))
	var y := ROW_PAD.y
	for a in list:
		if not QUICK_QUESTS.is_visible(a):
			continue
		_add_row(a, y)
		y += ROW_PITCH
	_scroll.content_h = y - (ROW_PITCH - ROW_H) + ROW_PAD.y if not _rows.is_empty() else ROW_PAD.y * 2.0
	_scroll.content.size.y = _scroll.content_h
	# de schuifpositie blijft staan bij een andere tab (OnTabSelected zet hem niet terug; de ScrollRect begrenst) [B]/[M]
	_scroll.set_scroll(_scroll.scroll)
	_link_rows()


## MyAchievement.CompareTo [B] (MyAchievement.c:1582-1674); ChallengeData: kaart, tier, sortingOrder, naam.
static func compare_quests(a: Dictionary, b: Dictionary) -> int:
	if str(a.get("_class", "")) == "ChallengeData" and str(b.get("_class", "")) == "ChallengeData":
		var maps: Dictionary = Data.enum_values("EMap")
		var ma := int(maps.find_key(str(a.get("map", ""))) if maps.find_key(str(a.get("map", ""))) != null else 0)
		var mb := int(maps.find_key(str(b.get("map", ""))) if maps.find_key(str(b.get("map", ""))) != null else 0)
		var c0 := NET_SORT.cmp_int(ma, mb)
		if c0 == 0:
			c0 = NET_SORT.cmp_int(int(a.get("tier", 0)), int(b.get("tier", 0)))
		if c0 == 0:
			c0 = NET_SORT.cmp_int(int(a.get("sortingOrder", 0)), int(b.get("sortingOrder", 0)))
		if c0 == 0:
			c0 = _ordinal(_name(a), _name(b))
		return c0
	var c := NET_SORT.cmp_int(int(a.get("sortingOrder", 0)), int(b.get("sortingOrder", 0)))
	if c != 0:
		return c
	var ua := QUICK_QUESTS.unlockable(a)
	var ub := QUICK_QUESTS.unlockable(b)
	if not ua.is_empty() and not ub.is_empty():
		c = _compare_unlockables(ua, ub)
		if c != 0:
			return c
	c = _ordinal(_name(a), _name(b))
	if c != 0:
		return c
	return NET_SORT.cmp_int(Progress.silver_reward(a), Progress.silver_reward(b))


## UnlockableBase.CompareTo (prijs, sortingPriority); ItemData: zeldzaamheid, prijs; HatData: sortingPriority, prijs,
## naam [B]. Twee verschillende soorten: zoals de soort van de eerste (virtuele methode) [A].
static func _compare_unlockables(a: Dictionary, b: Dictionary) -> int:
	match str(a.get("_class", "")):
		"ItemData":
			if str(b.get("_class", "")) == "ItemData":
				var c := NET_SORT.cmp_int(int(UNLOCKS.RARITY_ORDER.get(str(a.get("rarity", "")), 9)), int(UNLOCKS.RARITY_ORDER.get(str(b.get("rarity", "")), 9)))
				return c if c != 0 else NET_SORT.cmp_int(Progress.price_of(a), Progress.price_of(b))
		"HatData":
			var c2 := NET_SORT.cmp_int(int(a.get("sortingPriority", 0)), int(b.get("sortingPriority", 0)))
			if c2 == 0:
				c2 = NET_SORT.cmp_int(Progress.price_of(a), Progress.price_of(b))
			if c2 == 0:
				c2 = _ordinal(UNLOCKS.display_name(a), UNLOCKS.display_name(b))
			return c2
	var c3 := NET_SORT.cmp_int(Progress.price_of(a), Progress.price_of(b))
	return c3 if c3 != 0 else NET_SORT.cmp_int(int(a.get("sortingPriority", 0)), int(b.get("sortingPriority", 0)))


static func _ordinal(x: String, y: String) -> int:
	return -1 if x < y else (1 if x > y else 0)


func _add_row(a: Dictionary, y: float) -> void:
	var root := Control.new()
	root.name = "Quest%d" % _rows.size()
	root.position = Vector2(ROW_PAD.x, y)
	root.size = Vector2(1370, ROW_H)
	_scroll.content.add_child(root)
	var made := UNITY_UI.build_template(_row_tpl.filter(func(n: Dictionary) -> bool: return not n.get("alert", false)), root)
	for k in made:
		(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	var claim_alert: Control = null
	for n in _row_tpl:
		if n.get("alert", false):
			claim_alert = make_alert(n, Vector2.ZERO)
			var co: Control = made.get("ClaimOverlay")
			if co:
				co.add_child(claim_alert)
	var btn: Control = made.get("")
	var idx := _rows.size()
	if btn:
		btn.mouse_filter = Control.MOUSE_FILTER_STOP
		btn.pivot_offset = btn.size * 0.5
		_hook(btn, func() -> void: _on_row_click(idx), func(_b: Control) -> void: _on_row_hover(idx))
	var row := {"root": root, "made": made, "ach": a, "btn": btn}
	_rows.append(row)
	set_row(row)


## MyButtonQuest.Set [B].
func set_row(row: Dictionary) -> void:
	var a: Dictionary = row.ach
	var made: Dictionary = row.made
	var nm := _name(a)
	var c := Progress.has_achievement(nm)
	var l := Progress.is_claimed(nm)
	var diff: Color = DIFFICULTY_COLORS.get(str(a.get("difficulty", "")), DEFAULT_DIFF)
	var btn: Control = made.get("")
	if btn:
		for ch in btn.get_children():
			if ch is ColorRect:
				(ch as ColorRect).color = BG_DONE if c else BG_DEFAULT
	var outline: Control = made.get("Outline")
	if outline:
		_tint_image(outline, diff)
	var check := UNITY_UI.texture_in(made.get("Content/Reward/RawImage"))
	if check:
		check.self_modulate = diff.lerp(Color.WHITE, 0.4)
	var cr: Control = made.get("Content/Reward/RawImage")
	if cr:
		cr.visible = c or l
	var tr: Control = made.get("Content/Reward/T_Reward")
	if tr:
		tr.visible = not c and not l
		_put(tr, "<size=110%%><sprite name=silver></size> %d" % Progress.silver_reward(a), _tpl_node(_row_tpl, "Content/Reward/T_Reward").get("text", {}))
	_put(made.get("Content/Requirement/Text (TMP)"), QUICK_QUESTS.description(a), _tpl_node(_row_tpl, "Content/Requirement/Text (TMP)").get("text", {}))
	var pr := progress_of(a)
	_put(made.get("Content/Progress/T_Progress"), pr.text, _tpl_node(_row_tpl, "Content/Progress/T_Progress").get("text", {}))
	var bar: Control = made.get("Content/Progress/ProgressBar/Progress")
	var full: Control = made.get("Content/Progress/ProgressBar")
	if bar and full:
		bar.size.x = full.size.x * float(pr.f)
		_tint(bar, Color.from_hsv(clampf(float(pr.f), 0.0, 1.0) / 3.0, 1.0, 1.0))
	var icon := UNITY_UI.texture_in(made.get("Content/Icon"))
	if icon:
		icon.texture = QUICK_QUESTS.icon(a)
		icon.self_modulate = Color.WHITE if c else Color.BLACK
	var co: Control = made.get("ClaimOverlay")
	if co:
		co.visible = c and not l
	var ct: Control = made.get("ClaimOverlay/ButtonNew2 (1)/T_Text (1)")
	if ct:
		_put(ct, "<size=115%%><sprite name=silver></size> %d" % Progress.silver_reward(a), _tpl_node(_row_tpl, "ClaimOverlay/ButtonNew2 (1)/T_Text (1)").get("text", {}))
	var ho: Control = made.get("HoveringOverlay")
	if ho:
		ho.visible = false


static func _tint_image(c: Control, col: Color) -> void:
	for ch in c.get_children():
		if ch is NinePatchRect or ch is TextureRect:
			(ch as CanvasItem).self_modulate = col
		elif ch.get_child_count() > 0 and ch.get_child(0) is NinePatchRect:
			(ch.get_child(0) as CanvasItem).self_modulate = col


## Voortgang van een quest [B]: stat -> "{v:N0}/{doel:N0}" (v begrensd op 0..doel), anders "1 / 1" of "0 / 1".
static func progress_of(a: Dictionary) -> Dictionary:
	var st := str(a.get("statName", ""))
	var nm := _name(a)
	if st != "":
		var target := float(a.get("targetValue", 0))
		var v := clampf(Progress.stat(st), 0.0, target)
		var f := v / target if target > 0.0 else 0.0
		return {"text": "%s/%s" % [META.n0(int(v)), META.n0(int(target))], "f": f}
	var done := Progress.has_achievement(nm) or Progress.is_claimed(nm)
	return {"text": "1 / 1" if done else "0 / 1", "f": 1.0 if done else 0.0}


## TabVerticalNavigation.Set [B]: omhoog de vorige (de eerste naar de tab), omlaag de volgende.
func _link_rows() -> void:
	var tab_btn: Control = _tabs[current_tab].button if current_tab < _tabs.size() else null
	for i in _rows.size():
		var b: Control = _rows[i].btn
		if b == null:
			continue
		b.focus_neighbor_top = b.get_path_to(_rows[i - 1].btn) if i > 0 else (b.get_path_to(tab_btn) if tab_btn else NodePath(""))
		b.focus_neighbor_bottom = b.get_path_to(_rows[i + 1].btn) if i + 1 < _rows.size() else NodePath("")
		b.focus_neighbor_left = NodePath(".")
		b.focus_neighbor_right = NodePath(".")


## StartHover: HoveringOverlay aan, A_Hover -> QuestsFooter.OnAchievementHover [B].
func _on_row_hover(i: int) -> void:
	if i < 0 or i >= _rows.size():
		return
	SFX.play_lin("Select", 0.5, randf_range(0.97, 1.03), 0.0, 0.06)
	_selected_at = Time.get_ticks_msec() / 1000.0
	for k in _rows.size():
		var ho: Control = (_rows[k].made as Dictionary).get("HoveringOverlay")
		if ho:
			ho.visible = k == i
		var rb: Control = _rows[k].btn
		if rb:
			rb.pivot_offset = rb.size * 0.5
			rb.scale = Vector2.ONE * (HOVER_SCALE if k == i else 1.0)   # MyButton.hoverScale 1,01 [B]
	_hover = i
	_fill_footer(_rows[i].ach)
	_scroll.ensure_visible((_rows[i].root as Control).position.y, ROW_H)
	_refresh_arrow()


## MyButtonQuest.OnClick (0,1 s na het kiezen): klaar en niet geclaimd -> Claim [B].
func _on_row_click(i: int) -> void:
	if i != _hover:
		_on_row_hover(i)
		return
	if Time.get_ticks_msec() / 1000.0 - _selected_at < CLICK_GUARD:
		return
	SFX.play_lin("Enter5", 0.75, randf_range(0.98, 1.02), 0.0, 0.06)
	var row: Dictionary = _rows[i]
	var nm := _name(row.ach)
	if Progress.can_claim(nm):
		claim(i)


## MyButtonQuest.Claim [B]: ClaimAchievement, de overlay weg, de munten; geen nieuwe Set en geen sortering.
func claim(i: int) -> void:
	var row: Dictionary = _rows[i]
	var nm := _name(row.ach)
	if not Progress.can_claim(nm):
		return
	var from: Control = (row.made as Dictionary).get("ClaimOverlay/ButtonNew2 (1)/T_Text (1)")
	var start := from.get_global_rect().get_center() if from else Vector2(960, 540)
	Progress.claim_achievement(nm)
	var co: Control = (row.made as Dictionary).get("ClaimOverlay")
	if co:
		co.visible = false
	_refresh_tab_numbers()
	_refresh_header()
	_coin_effect(start, Progress.silver_reward(row.ach))
	if _hover == i:
		_fill_footer(row.ach)


# ---------------------------------------------------------------- munten (ClaimCoinsEffectNew) [A]

## MenuParticles.CoinEffect: zilveren munten vliegen naar het zilver rechtsboven (UIParticleAttractor op
## Cash/Particle Attractor) en het geluid ClaimCoins (volume 0,3) [B]; de deeltjes zelf [A].
func _coin_effect(global_from: Vector2, n: int) -> void:
	SFX.play_lin("ClaimCoins", 0.3)
	var inv := get_global_transform().affine_inverse()
	var from := inv * global_from
	var target := Vector2(1793 + 50, -1 + 50)        # Cash/Particle Attractor (dump) [M]
	var tex := K.icon("Texture2D:Silver2@sharedassets1.assets#1041")
	for k in clampi(n * 4, 4, 24):
		var s := TextureRect.new()
		s.texture = tex
		s.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		s.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		s.size = Vector2(28, 28)
		s.mouse_filter = Control.MOUSE_FILTER_IGNORE
		s.position = from - s.size * 0.5
		add_child(s)
		var dir := Vector2.from_angle(randf() * TAU) * randf_range(80.0, 220.0)
		_coins.append({"c": s, "v": dir, "t": 0.0, "delay": k * 0.03, "target": target - s.size * 0.5})
	set_process(true)


func _process(delta: float) -> void:
	super._process(delta)
	for e in _coins.duplicate():
		var c: Control = e.c
		if not is_instance_valid(c):
			_coins.erase(e)
			continue
		e.t += delta
		if e.t < 0.35 + float(e.delay):
			c.position += (e.v as Vector2) * delta
			e.v = (e.v as Vector2) * maxf(0.0, 1.0 - delta * 4.0)
		else:
			var to: Vector2 = e.target - c.position
			var step := minf(to.length(), (900.0 + 1800.0 * (e.t - 0.35)) * delta)
			c.position += to.normalized() * step
			if to.length() < 8.0:
				c.queue_free()
				_coins.erase(e)
				pop_cash()


# ---------------------------------------------------------------- footer (QuestsFooter)

func _build_footer() -> void:
	var src := UNITY_UI.load_dump("quests_footer")
	var fc: Control = _ui.get(FOOT)
	if fc == null:
		return
	var fn := _node(FOOT)
	var origin := Vector2(float(fn.get("x", 0)), float(fn.get("y", 0)))
	var nodes: Array = [{"path": "", "x": 0.0, "y": 0.0, "w": 0.0, "h": 0.0}]
	for cv in src.get("canvases", []):
		if cv.get("name") != "UI":
			continue
		for n in cv.get("nodes", []):
			var p: String = n.path
			for keep in ["Content/", "Progress/Progress/Text (TMP)", "Checkmark (1)/RawImage", "UnlockContainer (2)/Icon",
					"UnlockContainer (2)/BackgroundLocked"]:
				if p.begins_with(FOOT + "/" + keep) or p == FOOT + "/" + keep.trim_suffix("/"):
					var m: Dictionary = n.duplicate()
					m["path"] = "X/" + p.substr(FOOT.length() + 1)
					m["x"] = float(n.x) - origin.x
					m["y"] = float(n.y) - origin.y
					nodes.append(m)
	# ouders die in de dump al bestaan (Content, Checkmark (1), UnlockContainer (2)) aanmaken als lege houders
	var have := {}
	for n in nodes:
		have[n.path] = true
	var extra: Array = []
	for par in ["Content", "Progress", "Progress/Progress", "Checkmark (1)", "UnlockContainer (2)"]:
		var pn := _node_in(src, FOOT + "/" + par)
		if not have.has("X/" + par) and not pn.is_empty():
			extra.append({"path": "X/" + par, "x": float(pn.x) - origin.x, "y": float(pn.y) - origin.y,
				"w": float(pn.w), "h": float(pn.h)})
	var all: Array = [nodes[0], {"path": "X", "x": 0.0, "y": 0.0, "w": 0.0, "h": 0.0}]
	all.append_array(extra)
	all.append_array(nodes.slice(1))
	var holder := Control.new()
	holder.name = "FooterDyn"
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fc.add_child(holder)
	var made := UNITY_UI.build_template(all, holder)
	var m2 := {}
	for k in made:
		(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
		m2[str(k).trim_prefix("X/")] = made[k]
	# de balk van de footer staat al in het raam (Bar/Bar/BarProgress)
	m2["Progress/Progress/Bar/Bar/BarProgress"] = _ui.get(FOOT + "/Progress/Progress/Bar/Bar/BarProgress")
	m2["Progress/Progress/Bar/Bar"] = _ui.get(FOOT + "/Progress/Progress/Bar/Bar")
	# icoon en vinkje in de onderdelen van het raam zelf (tekenvolgorde: onder de rand) [M]
	var uc: Control = _ui.get(FOOT + "/UnlockContainer (2)")
	var border: Control = _ui.get(FOOT + "/UnlockContainer (2)/Border")
	if uc:
		var lockbg := K.rect(Color(0.226, 0.226, 0.226, 0.4))    # BackgroundLocked (dump unlocks_eisen) [M]
		lockbg.name = "BackgroundLocked"
		lockbg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		uc.add_child(lockbg)
		m2["UnlockContainer (2)/BackgroundLocked"] = lockbg
		var ic: Control = m2.get("UnlockContainer (2)/Icon")
		if ic:
			var gp := ic.global_position
			ic.get_parent().remove_child(ic)
			uc.add_child(ic)
			ic.global_position = gp
		if border:
			uc.move_child(border, uc.get_child_count() - 1)
	var cm: Control = _ui.get(FOOT + "/Checkmark (1)")
	var cmi: Control = m2.get("Checkmark (1)/RawImage")
	if cm and cmi:
		var gp2 := cmi.global_position
		cmi.get_parent().remove_child(cmi)
		cm.add_child(cmi)
		cmi.global_position = gp2
	var texts := {}
	for k in ["Content/T_Description", "Content/T_Unlocks", "Content/T_Reward", "Progress/Progress/Text (TMP)"]:
		texts[k] = _node_in(src, FOOT + "/" + k).get("text", {})
	_foot = {"made": m2, "texts": texts, "content": _node_in(src, FOOT + "/Content"), "origin": origin}
	_clear_footer()


static func _node_in(dump: Dictionary, path: String) -> Dictionary:
	for cv in dump.get("canvases", []):
		if cv.get("name") != "UI":
			continue
		for n in cv.get("nodes", []):
			if n.path == path:
				return n
	return {}


## QuestsFooter.Awake: SetEmpty, teksten leeg [B].
func _clear_footer() -> void:
	var made: Dictionary = _foot.get("made", {})
	for k in ["Content/T_Description", "Content/T_Unlocks", "Content/T_Reward"]:
		var c: Control = made.get(k)
		if c:
			c.visible = false
	for k in ["Checkmark (1)/RawImage", "UnlockContainer (2)/Icon", "UnlockContainer (2)/BackgroundLocked"]:
		var c2: Control = made.get(k)
		if c2:
			c2.visible = false
	_put(made.get("Progress/Progress/Text (TMP)"), "", _foot.texts.get("Progress/Progress/Text (TMP)", {}))
	var bar: Control = made.get("Progress/Progress/Bar/Bar/BarProgress")
	if bar:
		bar.size.x = 0.0


## QuestsFooter.OnAchievementHover [B]; plekken: VerticalLayoutGroup met force expand (afstand 1,5) [M].
func _fill_footer(a: Dictionary) -> void:
	if _foot.is_empty():
		return
	var made: Dictionary = _foot.made
	var texts: Dictionary = _foot.texts
	var nm := _name(a)
	var done := Progress.has_achievement(nm)
	var icon := UNITY_UI.texture_in(made.get("UnlockContainer (2)/Icon"))
	var ic: Control = made.get("UnlockContainer (2)/Icon")
	if ic:
		ic.visible = true
	if icon:
		icon.texture = QUICK_QUESTS.icon(a)
		icon.self_modulate = Color.WHITE
	var lb: Control = made.get("UnlockContainer (2)/BackgroundLocked")
	if lb:
		lb.visible = not done
	var bgu: Control = _ui.get(FOOT + "/UnlockContainer (2)/BackgroundTexture (1)")
	if bgu:
		bgu.visible = done
	var parts: Array = []           # [control, tekst, tdict, hoogte per regel]
	var u := QUICK_QUESTS.unlockable(a)
	var unl := ""
	if not u.is_empty():
		unl = "<sprite name=unlock> %s - %s" % [UNLOCKS.type_name(u), UNLOCKS.display_name(u)]
	parts.append([made.get("Content/T_Description"), QUICK_QUESTS.description(a), texts["Content/T_Description"]])
	if unl != "":
		parts.append([made.get("Content/T_Unlocks"), unl, texts["Content/T_Unlocks"]])
	else:
		var tu: Control = made.get("Content/T_Unlocks")
		if tu:
			tu.visible = false
	parts.append([made.get("Content/T_Reward"), "<size=110%%><sprite name=silver></size> %d %s" % [Progress.silver_reward(a),
		Data.text("Other/SILVER", "Silver")], texts["Content/T_Reward"]])
	var cn: Dictionary = _foot.content
	var top := 0.0                                     # de teksten staan in Content zelf
	var total_h := float(cn.get("h", 111))
	var heights: Array = []
	for p in parts:
		heights.append(_pref_height(str(p[1]), p[2], float(cn.get("w", 957.1))))
	var sum := 0.0
	for h in heights:
		sum += float(h)
	var n := parts.size() + 1                         # + RequirementsContainer (hoogte 0)
	var extra := maxf(total_h - sum - FOOT_SPACING * (n - 1), 0.0) / n
	var y := top
	for i in parts.size():
		var c: Control = parts[i][0]
		if c:
			c.visible = true
			c.position.y = y
			c.size.y = float(heights[i])
			_put(c, str(parts[i][1]), parts[i][2])
		y += float(heights[i]) + extra + FOOT_SPACING
	var cm: Control = made.get("Checkmark (1)/RawImage")
	if cm:
		cm.visible = done
	var pr := progress_of(a)
	_put(made.get("Progress/Progress/Text (TMP)"), pr.text, texts["Progress/Progress/Text (TMP)"])
	var bar: Control = made.get("Progress/Progress/Bar/Bar/BarProgress")
	var full: Control = made.get("Progress/Progress/Bar/Bar")
	if bar and full:
		bar.size.x = full.size.x * float(pr.f)
		_tint(bar, Color.from_hsv(clampf(float(pr.f), 0.0, 1.0) / 3.0, 1.0, 1.0))


## TMP-voorkeurshoogte: (ascender - descender) / pointSize x grootte voor de eerste regel, daarna per regel
## lineHeight + lineSpacing [B]/[M] (T_Description: 28,13 bij 30; T_Unlocks en T_Reward 24,38 gemeten).
static func _pref_height(txt: String, t: Dictionary, width: float) -> float:
	var size := float(t.get("size", 26))
	var fpt := float(t.get("fpt", 142))
	var first := (float(t.get("fasc", 106.5)) - float(t.get("fdesc", -26.625))) / fpt * size
	if txt.contains("<sprite"):
		return 24.38                                  # [M] T_Unlocks / T_Reward
	var f := UNITY_UI.font(str(t.get("font", "alagard SDF")))
	var plain := RegEx.create_from_string("<[^>]+>").sub(txt, "", true)
	var lines := 1
	var w := f.get_string_size(plain, HORIZONTAL_ALIGNMENT_LEFT, -1, int(size)).x
	if width > 0.0 and w > width:
		lines = ceili(w / width)
	var step := float(t.get("fline", 145.883)) / fpt * size + float(t.get("line", 0)) * size * 0.01
	return first + (lines - 1) * step


# ---------------------------------------------------------------- kop en "Sort Completed"

## OnEnable: "{klaar:N0}/{totaal:N0}" en de balk [B]. Totaal: aan en niet verborgen (verborgen pas na het halen).
func _refresh_header() -> void:
	var done := (Progress.progression.get("achievements", []) as Array).size()
	var total := 0
	for a in all_quests():
		if not bool(a.get("isEnabled", false)):
			continue
		if bool(a.get("isHidden", false)) and not Progress.has_achievement(_name(a)):
			continue
		total += 1
	var tp := UNITY_UI.label_in(_ui.get(HEAD + "/T_Progress"))
	if tp:
		UNITY_UI.set_text(tp, "%s/%s" % [META.n0(done), META.n0(total)], 0, 23.0)
	var bar: Control = _ui.get(HEAD + "/Progress/PorgressBar")
	var full: Control = _ui.get(HEAD + "/Progress")
	if bar and full and total > 0:
		var f := float(done) / float(total)
		bar.size.x = full.size.x * f
		_tint(bar, Color.from_hsv(clampf(f, 0.0, 1.0) / 3.0, 1.0, 1.0))


func _build_toggle() -> void:
	var tb: Control = _ui.get(TOGGLE)
	if tb == null:
		return
	# toggleIcon: een vinkje in het vakje [A] (niet gedumpt)
	var ic := TextureRect.new()
	ic.texture = UNITY_UI.find_texture("psd_checkmark")
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.self_modulate = Color(0.992, 1, 0)
	ic.position = Vector2(5, 5)
	ic.size = tb.size - Vector2(10, 10)
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tb.add_child(ic)
	_toggle_icon = ic
	ic.visible = bool((Settings.config.get("otherSettings", {}) as Dictionary).get("hideCompletedQuests", false))
	_hook(tb, func() -> void:
		# MyButtonToggle.OnClick -> OnToggle: Refresh, dan config.hideCompletedQuests [B]
		SFX.play_lin("Enter5", 0.75, randf_range(0.98, 1.02), 0.0, 0.06)
		_toggle_icon.visible = not _toggle_icon.visible
		refresh_list()
		var os: Dictionary = Settings.config.get("otherSettings", {})
		os["hideCompletedQuests"] = _toggle_icon.visible
		Settings.config["otherSettings"] = os)


func _toggle_on() -> bool:
	return _toggle_icon != null and _toggle_icon.visible


# ---------------------------------------------------------------- openen

## Window.OnEnable/QuestsWindowNew.OnEnable: Refresh, kop; de eerste keer (Awake + Start) de tabs, tab Characters,
## hasVisitedQuests = true [B]. De focus op de eerste tab (startBtn) [A].
func open() -> void:
	super.open()
	if not _started:
		_started = true
		_make_tabs()
		(Progress.progression["menuMeta"] as Dictionary)["hasVisitedQuests"] = true
		current_tab = 0
	else:
		_refresh_tab_numbers()
	_refresh_header()
	select_tab(current_tab, false)
	if not _tabs.is_empty() and _tabs[current_tab].button:
		(_tabs[current_tab].button as Control).grab_focus.call_deferred()


## Voor testen en de meter.
func rows() -> Array:
	return _rows


func tab_types() -> Array:
	return _types


func hover_row(i: int) -> void:
	if i >= 0 and i < _rows.size():
		if _rows[i].btn:
			(_rows[i].btn as Control).grab_focus()
		_on_row_hover(i)
