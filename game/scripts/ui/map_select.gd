extends Control
## Map- en tierkeuze (MapSelectionUi + MapStatsWindow + MapEntry + TierPrefab, doc 4 §2) [B], ingedeeld zoals het
## origineel: plek, maat, plaatjes en lettertypes uit de UI-dump "menu_kaart" (MbMeter, scenario beeld_menu) [M]:
##  - links het venster "Map Selection" (82, 130, 605 x 820): per map een MapEntry van 535 x 150 om de 160 px
##    (achtergrond #00000080, kaartplaatje 200 x 150 met vignet en naam 20, beschrijving 24); vergrendeld = overlay
##    #000000e8 + slot + "Unlock requirement:" met de prestatie-tekst; gekozen = blauwe laag #0092ff41.
##  - rechts het venster (1310, 182, 500 x 715): kaarticoon (MapData.icon), naam (32, #efff00), "Tier N" (26, tierkleur),
##    runs, Highscore/Speedrun, de tierlijst (TierPrefab 420 x 42 om de 52 px, "Tier N" + zilver "1x/1.1x/1.2x"),
##    "Stages: n" met de zilververmenigvuldiger, CHALLENGES (#ff9c00) en CONFIRM (#3ca4fa) = Run.start_new_run.
##  - in het midden het personage in 3D (zoals bij de personagekeuze).
## De stand komt uit de save (autoload Progress): een kaart is open als zijn prestatie klaar is (Desert a_desert,
## Graveyard a_graveyard) [B]; alleen Forest is in deze fase speelbaar. Graveyard heeft 1 tier.
## Tier i is kiesbaar als i <= hoogste voltooide tier + 1 (MapStatsWindow.RefreshTiers) [B]; een dichte tier krijgt de
## DisabledOverlay (#000000e6) [M]. Highscore (kills), snelste tijd en runs per tier uit MapProgress [B].
## Laatst gekozen kaart en tier (menuMeta.lastSelectedMap, lastSelectTier) worden onthouden [B].
## CHALLENGES staat er, maar dicht (geen uitdagingen). [O]
## Pad en pijltjes (MapSelectionUi, MapStatsWindow, Button-data MapEntry/TierPrefab/B_Confirm/B_Back) [B]:
##  - bij openen de selectie op de gekozen kaart (startBtn); op een kaart of tier staan is nog niet kiezen;
##  - vaste buren: kaarten op/neer (de eerste omhoog = B_Back, B_Back omlaag = de eerste kaart), tiers op/neer, de
##    laatste tier omlaag = CONFIRM (CHALLENGES is dicht), CONFIRM omhoog = de laatste tier, links vanaf een tier = de
##    gekozen kaart; waar het origineel niets heeft NodePath(".");
##  - A of klik op de al gekozen kaart -> de selectie naar de tier; op de al gekozen tier -> naar CONFIRM [B];
##  - de selectiepijl (SelectionArrowNEW) om de selectie, met het masker over het hele scherm (het masker van de dump
##    knipt hem af bij de tiers en CONFIRM) [M]/[A].

signal confirmed(map_name: String, tier: int)
signal back

const K := preload("res://scripts/ui/ui_kit.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const META := preload("res://scripts/ui/meta_ui.gd")
const META_WINDOW := preload("res://scripts/ui/meta_window.gd")    # selectiepijl (make_arrow, place_arrow_in)
const DUMP := "menu_kaart"
const W := "Tabs/MapNew2/Maps And Stats"
const MAPS := "Tabs/MapNew2/Maps And Stats/W_Maps/WindowLayers/Content/ScrollRect/Maps"
const STATS := "Tabs/MapNew2/Maps And Stats/W_Stats/Content"
const TIERS := "Tabs/MapNew2/Maps And Stats/W_Stats/Content/Content/TierSelection"

const PLAYABLE := ["MapForest"]                          # maps die in deze fase werken
const TIER_COLORS := [Color("3dff64"), Color("28d5ff"), Color("ff8100")]      # TierPrefab "Tier N" [B]
const TIER_SILVER := [1.0, 1.1, 1.2]                      # RunConfig.tierSilverMultipliers [B]
const ENTRY_PITCH := 160.0
const TIER_PITCH := 52.0

var _maps: Array = []
var _selected_map := "MapForest"
var _tier := 0
var _map_buttons: Dictionary = {}
var _tier_rows: Array = []                                # per tier {"btn", "fill", "made"}
var _dump := {}
var _ui := {}
var _confirm: Control
var _hint: Label
var _cash: Control
var _open_tpl: Array = []
var _locked_tpl: Array = []
var _map_sig: Dictionary = {}                             # kaart -> open (1) of dicht (0) toen zijn tegel gebouwd werd
var _back: Control                                        # B_Back (kruisje van W_Maps)
var _arrow: Control                                       # SelectionArrowNEW
var _arrow_mask: Control


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_maps = Data.all("MapData").filter(func(m: Dictionary) -> bool: return bool(m.get("isEnabled", true)))
	_maps.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("unlockOrder", 0)) < int(b.get("unlockOrder", 0)))
	_build()
	visible = false


func _build() -> void:
	_dump = UNITY_UI.load_dump(DUMP)
	var skip := func(path: String) -> bool:
		# zilver rechtsboven en het versienummer staan in hetzelfde canvas, ook op dit scherm [M]
		if path == "Cash" or path == "Cash/Text (TMP)" or path.begins_with("Cash/Text (TMP)/") or path == "Version (1)":
			return false
		if path.begins_with(W) or W.begins_with(path + "/") or path == W:
			return path.begins_with(MAPS + "/") or path.begins_with(TIERS + "/")
		return true
	_ui = UNITY_UI.build(_dump, "UI", self, skip)
	_cash = _ui.get("Cash/Text (TMP)")

	# kaartenlijst: een MapEntry per map (sjablonen: open = eerste MapEntry, dicht = eerste MapEntry(Clone))
	_open_tpl = UNITY_UI.template(_dump, "UI", MAPS + "/MapEntry", 0)
	_locked_tpl = UNITY_UI.template(_dump, "UI", MAPS + "/MapEntry(Clone)", 0)
	for i in _maps.size():
		_make_map_tile(_maps[i], i)

	# tierlijst: drie keer het TierPrefab-sjabloon
	var tier_tpl := UNITY_UI.template(_dump, "UI", TIERS + "/TierPrefab", 0)
	var tp: Dictionary = _node(TIERS + "/TierPrefab")
	for i in 3:
		var tb := K.invisible_button()
		tb.position = Vector2(float(tp.get("x", 1350)), float(tp.get("y", 452)) + i * TIER_PITCH)
		tb.size = Vector2(420, 42)
		add_child(tb)
		var made := UNITY_UI.build_template(tier_tpl, tb)
		for k in made:
			(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
		var t_txt: String = Data.text("Other/TIER_SMART", "Tier {tier}").replace("{tier}", str(i + 1))
		var tl := UNITY_UI.label_in(made.get("Content/T_Tier/Text (TMP)"))
		if tl:
			UNITY_UI.set_text(tl, t_txt, 0, 24.0)
			tl.add_theme_color_override("font_color" if tl is Label else "default_color", TIER_COLORS[i])
		var sl := UNITY_UI.label_in(made.get("Content/T_SilverGain"))
		if sl:
			UNITY_UI.set_text(sl, "<sprite name=silver> <size=90%>" + _mult(TIER_SILVER[i]) + "x", 0, 28.0)
		var fill: Control = made.get("Content/Selection/RawImage")
		# DisabledOverlay: RawImage #000000e6 over de hele rij (dichte tier) [M]
		var dis := K.rect(Color("000000e6"))        # 2D mengt lineair (hdr_2d), net als Unity
		dis.mouse_filter = Control.MOUSE_FILTER_IGNORE
		dis.size = Vector2(420, 42)
		tb.add_child(dis)
		tb.pressed.connect(_on_tier_pressed.bind(i))
		_hook_focus(tb)
		_tier_rows.append({"btn": tb, "fill": fill, "disabled": dis})

	# knoppen
	var bb: Control = _ui.get(W + "/W_Maps/Header/Header/B_Back")
	_back = bb
	if bb:
		UNITY_UI.hook_button(bb, func() -> void: back.emit(), _place_arrow)
	_confirm = _ui.get(STATS + "/Footer/B_Confirm")
	if _confirm:
		UNITY_UI.hook_button(_confirm, func() -> void:
			if _selected_map in PLAYABLE:
				confirmed.emit(_selected_map, _tier), _place_arrow)
	_hint = K.label("", 22, Color("ff8a8a"), HORIZONTAL_ALIGNMENT_CENTER, 4)
	var ft: Dictionary = _node(STATS + "/Footer")
	_hint.position = Vector2(float(ft.get("x", 1330)), float(ft.get("y", 718)) + 160.0)
	_hint.size = Vector2(float(ft.get("w", 460)), 28)
	add_child(_hint)
	# selectiepijl bovenop, masker = het hele scherm
	var made := META_WINDOW.make_arrow(self, _dump)
	if not made.is_empty():
		_arrow = made[0]
		_arrow_mask = made[1]


## Een kaart- of tierknop: muis erop = selectie (MyButton), selectie = de select-klank en de pijl erom.
func _hook_focus(b: Control) -> void:
	b.mouse_entered.connect(func() -> void:
		if not b.has_focus():
			b.grab_focus())
	b.focus_entered.connect(func() -> void:
		SFX.ui_select()                     # MyButton.OnSelect [B]
		_place_arrow(b))


func _place_arrow(c: Control) -> void:
	if _arrow:
		META_WINDOW.place_arrow_in(self, _arrow, _arrow_mask, c)


## MapSelectionUi.OnMapSelected [B]: A of klik op de kaart die al gekozen is -> de selectie naar de tier; anders kiezen.
func _on_map_pressed(name: String) -> void:
	SFX.ui_click()                          # MyButton.PlaySfx [B]
	if name == _selected_map:
		var tb: Control = _tier_rows[clampi(_tier, 0, _tier_rows.size() - 1)]["btn"]
		if tb and tb.is_visible_in_tree():
			tb.grab_focus()
	else:
		_select_map(name)


## OnTierSelected [B]: de al gekozen tier -> de selectie naar CONFIRM; een andere kiesbare tier kiezen.
func _on_tier_pressed(i: int) -> void:
	SFX.ui_click()
	if i == _tier:
		if _confirm:
			_confirm.grab_focus()
	elif Progress.tier_selectable(Progress.e_map_of(_selected_map), i):
		_set_tier(i)


## Vaste buren (Navigation Explicit) [B]; NodePath(".") = niets die kant op.
func _link_nav() -> void:
	var maps: Array[Control] = []
	for m in _maps:
		var b: Control = _map_buttons.get(str(m.get("m_Name", "")))
		if b:
			maps.append(b)
	var sel: Control = _map_buttons.get(_selected_map)
	for k in maps.size():
		var b := maps[k]
		b.focus_neighbor_top = b.get_path_to(maps[k - 1]) if k > 0 else (b.get_path_to(_back) if _back else NodePath("."))
		b.focus_neighbor_bottom = b.get_path_to(maps[k + 1]) if k + 1 < maps.size() else NodePath(".")
		b.focus_neighbor_left = NodePath(".")
		b.focus_neighbor_right = NodePath(".")         # rechts vanaf een kaart: niets [B]
	if _back and not maps.is_empty():
		_back.focus_neighbor_bottom = _back.get_path_to(maps[0])
	var tiers: Array[Control] = []
	for r in _tier_rows:
		var tb: Control = r["btn"]
		if tb.visible:
			tiers.append(tb)
	for k in tiers.size():
		var tb := tiers[k]
		tb.focus_neighbor_top = tb.get_path_to(tiers[k - 1]) if k > 0 else NodePath(".")
		tb.focus_neighbor_bottom = tb.get_path_to(tiers[k + 1]) if k + 1 < tiers.size() else \
			(tb.get_path_to(_confirm) if _confirm else NodePath("."))
		tb.focus_neighbor_left = tb.get_path_to(sel) if sel else NodePath(".")
		tb.focus_neighbor_right = NodePath(".")
	if _confirm:
		_confirm.focus_neighbor_top = _confirm.get_path_to(tiers[-1]) if not tiers.is_empty() else NodePath(".")
		_confirm.focus_neighbor_left = NodePath(".")   # B_Confirm Left = null [B]
		_confirm.focus_neighbor_right = NodePath(".")
		_confirm.focus_neighbor_bottom = NodePath(".")


## Een MapEntry op rij i: open = het sjabloon MapEntry, dicht = MapEntry(Clone) met "??" en de eis [M]. Een
## momentopname van Progress.map_unlocked; _refresh_tiles bouwt hem opnieuw als dat verandert (Unlock All).
func _make_map_tile(m: Dictionary, i: int) -> Control:
	var name: String = str(m.get("m_Name", ""))
	var ok := Progress.map_unlocked(m)
	var first: Dictionary = _node(MAPS + "/MapEntry")
	var b := K.invisible_button()
	b.position = Vector2(float(first.get("x", 118)), float(first.get("y", 235)) + ENTRY_PITCH * i)
	b.size = Vector2(535, 150)
	add_child(b)
	var made := UNITY_UI.build_template(_open_tpl if ok else _locked_tpl, b)
	for k in made:
		(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pic := UNITY_UI.texture_in(made.get("MapDisplay/CharacterImage"))
	if pic:
		pic.texture = K.icon(m.get("mapIconBig"))
	var nl := UNITY_UI.label_in(made.get("MapDisplay/NameField/t_name"))
	if nl:
		UNITY_UI.set_text(nl, str(m.get("localizedName", "")) if ok else "??", 0, 20.0)
	var tl := UNITY_UI.label_in(made.get("Text (TMP)"))
	if tl:
		var txt := str(m.get("localizedDescription", "")) if ok else \
			"Unlock requirement:<size=85%>\n" + _requirement(name)
		UNITY_UI.set_text(tl, txt, 0, 24.0)
	# gekozen-laag (SelectedOverlay) ook op de dichte rijen
	var sel: Control = made.get("SelectedOverlay")
	if sel == null:
		sel = K.rect(Color(0, 0.572, 1, 0.255))
		sel.size = b.size
		(made[""] as Control).add_child(sel)
		(made[""] as Control).move_child(sel, 0)
	sel.name = "Sel"
	sel.visible = false
	b.set_meta("sel", sel)
	b.pressed.connect(_on_map_pressed.bind(name))
	_hook_focus(b)
	_map_buttons[name] = b
	_map_sig[name] = int(ok)
	return b


## Tegels waarvan open/dicht veranderde (Unlock All aan of uit) opnieuw bouwen, op dezelfde plek in de boom; de andere
## tegels blijven staan.
func _refresh_tiles() -> void:
	for i in _maps.size():
		var m: Dictionary = _maps[i]
		var name: String = str(m.get("m_Name", ""))
		if int(_map_sig.get(name, -1)) == int(Progress.map_unlocked(m)):
			continue
		var old: Control = _map_buttons.get(name)
		var had_focus := old != null and old.has_focus()
		var b := _make_map_tile(m, i)
		if old:
			move_child(b, old.get_index())
			remove_child(old)
			old.queue_free()
		if had_focus:
			b.grab_focus()


func _node(path: String) -> Dictionary:
	for cv in _dump.get("canvases", []):
		if cv.get("name") == "UI":
			for n in cv.get("nodes", []):
				if n.path == path:
					return n
	return {}


func _put(path: String, txt: String) -> void:
	var lab := UNITY_UI.label_in(_ui.get(path))
	if lab:
		var t: Dictionary = _node(path).get("text", {})
		UNITY_UI.set_text(lab, txt, int(t.get("style", 0)), float(t.get("size", 24)))


static func _mult(m: float) -> String:
	return str(int(m)) if m == floorf(m) else "%.1f" % m


## Eis van een vergrendelde map (strings AchievementsMaps/*; de {...}-delen zijn kleurtags in het origineel).
func _requirement(map_name: String) -> String:
	var key := "AchievementsMaps/" + map_name.trim_prefix("Map")
	var s: String = Data.text(key, "")
	var tags := {"forest": "Forest", "tier": "tier", "clank": "CL4NK", "calcium": "Calcium", "desertMap": "Desert", "tierName": "tier"}
	for k in tags:
		s = s.replace("{%s}" % k, tags[k])
	return s


## RunConfig.Init: de laatst gekozen kaart (menuMeta.lastSelectedMap) en zijn laatste tier [B] doc 4 §2.
func open() -> void:
	visible = true
	META.set_cash(_cash)
	_refresh_tiles()
	var last := Progress.map_name_of(Progress.last_selected_map())
	_selected_map = last if _map_buttons.has(last) else "MapForest"
	_tier = Progress.last_selected_tier(Progress.e_map_of(_selected_map))
	_select_map(_selected_map, false)
	# startBtn = de MapEntry van de gekozen kaart (MapSelectionUi.Init) [B]
	var b: Control = _map_buttons.get(_selected_map)
	if b:
		b.grab_focus.call_deferred()
	elif _confirm:
		_confirm.grab_focus.call_deferred()


## MapSelectionUi.OnMapSelected: kaart zetten, tiers verversen, lastSelectedMap schrijven en SaveProgression [B].
func _select_map(name: String, save := true) -> void:
	if save and name != _selected_map:
		_tier = Progress.last_selected_tier(Progress.e_map_of(name))
	_selected_map = name
	if save:
		Progress.select_map(Progress.e_map_of(name))
	for n in _map_buttons:
		var sel: Variant = (_map_buttons[n] as Control).get_meta("sel", null)
		if sel is Control:
			(sel as Control).visible = (n == name)
	var m: Dictionary = Data.so("MapData", name)
	var icon := UNITY_UI.texture_in(_ui.get(STATS + "/Content/Header/MapContainer/Container/MapIcon"))
	if icon:
		icon.texture = K.icon(m.get("icon"))
	_put(STATS + "/Content/Header/NameAndRuns/T_Name", str(m.get("localizedName", "")))
	var ok := name in PLAYABLE and Progress.map_unlocked(m)
	if _confirm:
		_confirm.modulate = Color.WHITE if ok else Color(0.6, 0.6, 0.6)
	_hint.text = "" if ok else "Not available yet"
	# Graveyard heeft één tier; tier i kiesbaar als i <= hoogste voltooide tier + 1 (MapStatsWindow.RefreshTiers) [B]
	var n_tiers := 1 if name == "MapGraveyard" else 3
	var e_map := Progress.e_map_of(name)
	for i in _tier_rows.size():
		(_tier_rows[i]["btn"] as Control).visible = i < n_tiers
		(_tier_rows[i]["disabled"] as Control).visible = not Progress.tier_selectable(e_map, i)
	var t := clampi(_tier, 0, n_tiers - 1)
	while t > 0 and not Progress.tier_selectable(e_map, t):
		t -= 1
	_set_tier(t)
	_link_nav()                             # links vanaf de tiers = deze kaart; verborgen tiers overslaan


func _set_tier(i: int) -> void:
	_tier = i
	var e_map := Progress.e_map_of(_selected_map)
	Progress.select_tier(e_map, i)            # MapProgress.lastSelectTier (OnTierSelected)
	_fill_stats(e_map, i)
	for k in _tier_rows.size():
		var f: Variant = _tier_rows[k]["fill"]
		if f is Control:
			(f as Control).visible = (k == i)
	var t_txt: String = Data.text("Other/TIER_SMART", "Tier {tier}").replace("{tier}", str(i + 1))
	_put(STATS + "/Content/Header/NameAndRuns/T_Tier", t_txt)
	var tl := UNITY_UI.label_in(_ui.get(STATS + "/Content/Header/NameAndRuns/T_Tier"))
	if tl:
		tl.add_theme_color_override("font_color" if tl is Label else "default_color", TIER_COLORS[i].lerp(Color.WHITE, 0.25))
	# beschrijving (MapStatsInfoUi.Refresh): "Stages: n" (n = tier + 1; tier 1 = één stage) en "<zilver> 1x Silver Gain" [M]
	var m: Dictionary = Data.so("MapData", _selected_map)
	var stages := mini(i + 1, (m.get("stages", []) as Array).size())
	_put(STATS + "/Content/T_Description", "%s\n<sprite name=silver> %sx %s" % [
		Data.text("ChallengesUi/STAGES", "Stages: {numStages}").replace("{numStages}", str(stages)),
		_mult(TIER_SILVER[i]), Data.text("Stats/SilverIncreaseMultiplier_NAME", "Silver Gain")])


## MapStatsInfoUi.SetConfig [B]: "{n} Runs" (numRunsByTier van de tier), highscore "<skull> " + FormatDamageNumber(kills),
## snelste tijd "<clock> {mm}:{ss}<size=75%>.{tiende}</size>"; nog geen score of tijd = lege tekst. Per personage dat
## de tier won een icoon (tierCompletionsWithCharacters) [B]; maat en afstand van die iconen [A].
func _fill_stats(e_map: String, tier: int) -> void:
	var hs := Progress.tier_highscore(e_map, tier)
	_put(STATS + "/Content/Highscore/Numbers/T_Score", "" if hs < 0 else "<size=110%><sprite name=skull></size> " + K.fmt_damage(hs))
	var ft := Progress.tier_fastest(e_map, tier)
	_put(STATS + "/Content/Highscore/Numbers/T_Time", "" if ft < 0.0 else "<size=110%><sprite name=clock></size> " + META.time_text(ft))
	_put(STATS + "/Content/Header/NameAndRuns/Runs/T_Rank", "%d %s" % [Progress.tier_runs(e_map, tier), Data.text("Other/RUNS", "Runs")])
	var box: Control = _ui.get(STATS + "/Content/Header/NameAndRuns/CharacterCompletions")
	if box:
		for c in box.get_children():
			c.queue_free()
		var lst: Array = (Progress.map_progress(e_map).get("tierCompletionsWithCharacters", {}) as Dictionary).get(str(tier), [])
		var x := 0.0
		for e_char in lst:
			for cd in Data.all("CharacterData"):
				if str(cd.get("eCharacter", "")) == str(e_char):
					var tr := K.tex_rect(K.icon(cd.get("icon")), Vector2(31, 31))
					tr.position = Vector2(x, 0)
					box.add_child(tr)
					x += 33.0
