extends "res://scripts/ui/meta_window.gd"
## Het Unlocks-scherm van het hoofdmenu (W_Unlocks: UnlocksUi + UnlockContainer + UnlocksFooter + MyButtonUnlock +
## UnlocksExtraInformation, C/_global/*.c) [B]. Kopen gaat met silver via Progress.purchase_unlockable.
## Opbouw uit UI-dumps van het origineel [M] (re/meter: beeld_menu, beeld_unlocks, beeld_unlocks_kies, beeld_kopen):
##   menu_unlocks        het raam; Characters: Fox (gekocht), dichte vakjes, een "!" (Megachad)
##   unlocks_kopen       Weapons, Aura gekozen: het prijsvlak (RequiresPurchase) en BuyContainer met Buy
##   unlocks_eisen       Megachad gekozen (dicht): twee eisen (prestatie en "Buy: Weapon - Aura")
##   unlocks_voortgang   Aegis gekozen (dicht): een eis met balk "62 / 500"
##   unlocks_gekocht     Fox gekozen: beschrijving en het paneel "Character stats" (WeaponInfo)
##   unlocks_wapen_info  Aura gekocht: "Useful stats"
##   unlocks_items       Items: de schuifbalk (10 rijen)
## Regels [B]:
##  - tabs Characters, Weapons, Tomes, Items, Hats (DataManager.unsorted*, isEnabled en showInUnlocks), gesorteerd
##    met List.Sort (UnlockableBase.CompareTo: prijs x 1,75 en sortingPriority; ItemData: zeldzaamheid en prijs; HatData:
##    sortingPriority, prijs, naam) = net_sort.gd (zelfde volgorde als het spel bij gelijke sleutels) [M];
##  - een vakje (UnlockContainer.Set): dicht = BackgroundLocked en een zwart icoon; vrij = BackgroundTexture in
##    defaultBackgroundColor #A3BAC3, of bij items de zeldzaamheidskleur + (1 - kleur) x 0,25; vrij en niet gekocht =
##    RequiresPurchase "<size=110%><sprite name=silver></size> {prijs}"; "!" zolang het in newUnlockables staat;
##  - kiezen (OnSelect): uit newUnlockables (de "!" weg, ook bij de tab) en de footer (UnlocksFooter.Refresh):
##      dicht: naam + eisen (prestatie met vinkje of "{nu} / {doel}" en balk; "Buy: <soort> - <naam>" voor het startwapen);
##      vrij, niet gekocht: naam + eisen zonder balk (smal, 800) + BuyContainer "<sprite name=silver> {prijs}" en Buy;
##      gekocht: naam + beschrijving (+ "Suggested by"), en bij een wapen of personage het paneel rechts;
##  - klikken op een vakje met Buy: de selectie naar Buy (0,15 s na het kiezen) [B]; Buy = TryBuyUnlockable: te
##    weinig silver -> rode popup "Not enough silver" [B]; anders kopen, personages met dit startwapen in
##    newUnlockables, en de popup ItemPurchasedUI ("{soort} Purchased!", Confirm) [B];
##  - menuMeta.hasVisitedUnlocks = true bij de eerste keer openen (UnlocksUi.Awake) [B];
##  - aan/uit met het winkel-item Toggler (19-10, Switch-test 4 j): per vakje ActivationToggle (Border2, 50 x 50) met
##    ToggleIcon (psd_checkmark, geel) en UnactivatedOverlay (#252525, alfa 0,8) zoals UnlockContainer.Set; wisselen met
##    een klik op het vinkje (Button.onClick -> ToggleActivation) of met A/Enter op het gekozen vakje, 0,05 s na het
##    kiezen (MyButtonUnlock.Update, UISubmit) [B]. Plek en maat van het vinkje [A]: de export heeft geen RectTransform
##    en geen UI-dump heeft de Toggler. De onderdelen komen pas als een vakje aan/uit-baar is (zonder Toggler geen extra
##    nodes).

const NET_SORT := preload("res://scripts/ui/net_sort.gd")
const QUICK_QUESTS := preload("res://scripts/ui/quick_quests.gd")
const ITEM_REGISTRY := "res://scripts/progression/item_registry.gd"
const ITEM_PURCHASED := preload("res://scripts/ui/item_purchased_ui.gd")
const DUMP := "menu_unlocks"
const W := "Tabs/W_Unlocks"
const SCROLL := W + "/WindowLayers/Content/ScrollRect"
const CONTENT := SCROLL + "/Content"
const TABS := W + "/WindowLayers/Tabs/ButtonGroups/"
const FOOT := W + "/Footer/Footer"
const INFO := W + "/WeaponInfo"
const TAB_BUTTONS := ["B_Char", "B_Weapons", "B_Tomes", "B_Items", "B_Hats"]
const TAB_CLASSES := ["CharacterData", "WeaponData", "TomeData", "ItemData", "HatData"]
const TAB_LISTS := ["unsortedCharacterData", "unsortedWeapons", "unsortedTomes", "unsortedItems", "unsortedHats"]
const COLS := 9
const PITCH := 126.5                 # 395 -> 521,5 (dump) [M]
const CELL := 108.0
const PAD := Vector2(35, 20)         # eerste vakje (395; 265) in de inhoud (360; 245); onder ook 20 [M]
const CLICK_GUARD := 0.15            # MyButtonUnlock.OnClick [B]
const DEFAULT_BG := Color(0.6392, 0.7294, 0.7647, 1)      # UnlockContainer.defaultBackgroundColor [B]
## MyColorUtility zeldzaamheidskleuren [B] (MyColorUtility.c:408-463); vakje = kleur + (1 - kleur) x 0,25 [B]
const RARITY_COLORS := {"Common": Color("4dff97"), "Rare": Color("0ca7fa"), "Epic": Color("ff00f4"),
	"Legendary": Color("ffe300"), "Corrupted": Color(1, 0, 0), "Quest": Color(1, 1, 1)}
const RARITY_ORDER := {"Common": 0, "Rare": 1, "Epic": 2, "Legendary": 3, "Corrupted": 4, "Quest": 5}
const POS_COLOR := "#30e363"        # MyColorUtility positief / negatief [B]
const NEG_COLOR := "#e33030"
const PERCENT_STATS := ["Armor", "Evasion", "AttackSpeed", "Lifesteal", "CritChance", "FallDamageReduction", "Luck", "Difficulty"]
const BASE_CHAR_STATS := ["MaxHealth", "MoveSpeedMultiplier", "JumpHeight", "PickupRange"]
## Aan/uit (Toggler): sleutels in `made` van een vakje en de onderdelen (data/_components: Image/ActivationToggle @8453,
## LayoutElement/ActivationToggle @8452, RawImage/ToggleIcon @8473, RawImage/UnactivatedOverlay) [B]; plek [A].
const TOGGLE := "ActivationToggle"
const TOGGLE_ICON := "ActivationToggle/ToggleIcon"
const OVERLAY := "UnactivatedOverlay"
const SUBMIT_GUARD := 0.05           # MyButtonUnlock.Update: UISubmit pas 0,05 s na het kiezen [B]
const TOGGLE_SIZE := 50.0            # LayoutElement minWidth/minHeight 50 [B]
const TOGGLE_INSET := 5.0            # rechtsboven, binnen de rand van het vakje [A]
const TOGGLE_ICON_PAD := 8.0         # vinkje binnen het vak [A]

var current_tab := 0
var _tabs: Array = []                # per tab {button, bg, alert}
var _cards: Array = []               # zichtbare vakjes {root, made, u, btn, alert}
var _grids: Dictionary = {}          # tab -> {holder, cards, h}: elk raster één keer gebouwd (_refresh_grid)
var _card_tpl: Array = []
var _foot: Dictionary = {}
var _selected: Dictionary = {}       # de gekozen unlockable
var _selected_card := -1
var _selected_at := -1.0e9
var _purchased_ui: Control
var _dumps := {}


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()


func _load(name: String) -> Dictionary:
	if not _dumps.has(name):
		_dumps[name] = UNITY_UI.load_dump(name)
	return _dumps[name]


func _build() -> void:
	_build_frame(DUMP, W, [CONTENT + "/", SCROLL + "/Scrollbar", FOOT + "/Content/T_Name", FOOT + "/UnlockContainer (2)",
		FOOT + "/SuggestedByContainer", FOOT + "/RequirementsContainer"])
	var items := _load("unlocks_items")
	# de schuifbalk staat alleen in de dump van Items (10 rijen) [M]
	var sb_nodes := UNITY_UI.template(items, "UI", SCROLL + "/Scrollbar", 0)
	var sv: Control = _ui.get(SCROLL)
	if sv and not sb_nodes.is_empty():
		var bar_holder := Control.new()
		bar_holder.name = "ScrollbarHolder"
		bar_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var sbn := _node_in(items, SCROLL + "/Scrollbar")
		var srn := _node(SCROLL)
		bar_holder.position = Vector2(float(sbn.get("x", 0)) - float(srn.get("x", 0)), 0)
		sv.add_child(bar_holder)
		var made := UNITY_UI.build_template(sb_nodes, bar_holder)
		_ui[SCROLL + "/Scrollbar"] = made.get("")
		_ui[SCROLL + "/Scrollbar/Sliding Area"] = made.get("Sliding Area")
		_ui[SCROLL + "/Scrollbar/Sliding Area/Handle"] = made.get("Sliding Area/Handle")
	_make_scroll(SCROLL, CONTENT, SCROLL + "/Scrollbar")
	var back: Control = _ui.get(W + "/Header/Header/B_Back")
	if back:
		_hook(back, close)
	_make_card_template()
	_make_tabs()
	_build_footer()
	_build_info()
	_purchased_ui = ITEM_PURCHASED.new()
	_purchased_ui.name = "ItemPurchasedUI"
	add_child(_purchased_ui)
	_purchased_ui.connect("closed", _on_purchased_closed)


static func _node_in(dump: Dictionary, path: String, nth := 0) -> Dictionary:
	var count := 0
	for cv in dump.get("canvases", []):
		if cv.get("name") != "UI":
			continue
		for n in cv.get("nodes", []):
			if n.path == path:
				if count == nth:
					return n
				count += 1
	return {}


## Eén sjabloon met alle onderdelen van een vakje (de prefab: Background, BackgroundTexture (1), BackgroundLocked,
## Icon, RequiresPurchase, Border, Alert (3)); per staat gaan delen aan of uit [B]/[M].
func _make_card_template() -> void:
	var base := UNITY_UI.template(_dump, "UI", CONTENT + "/UnlockContainer (1)", 0)       # Fox: gekocht
	var locked := UNITY_UI.template(_dump, "UI", CONTENT + "/UnlockContainer (1)(Clone)", 1)  # Calcium: dicht
	var alerted := UNITY_UI.template(_dump, "UI", CONTENT + "/UnlockContainer (1)(Clone)", 2) # Megachad: "!"
	var buy := UNITY_UI.template(_load("unlocks_kopen"), "UI", CONTENT + "/UnlockContainer (1)(Clone)", 9)  # Axe
	var out: Array = []
	for n in base:
		out.append(n)
		if n.path == "BackgroundTexture (1)/BackgroundTexture":
			for m in locked:
				if m.path == "BackgroundLocked":
					out.append(m)
		if n.path == "Icon":
			for m in buy:
				if str(m.path).begins_with("RequiresPurchase"):
					out.append(m)
	for m in alerted:
		if m.path == "Alert (3)":
			var a: Dictionary = m.duplicate()
			a["alert"] = true
			out.append(a)
	_card_tpl = out


func _make_tabs() -> void:
	var alert_tpl: Dictionary = {}
	for i in TAB_BUTTONS.size():
		var b: Control = _ui.get(TABS + TAB_BUTTONS[i])
		var bg: ColorRect = null
		if b:
			for ch in b.get_children():
				if ch is ColorRect:
					bg = ch
			var idx := i
			_hook(b, func() -> void: select_tab(idx, true))
		# Alert (4..7) onder de tekst van de tab; Hats heeft er in de dump geen (geen nieuwe hoed): een kopie op
		# dezelfde afstand van de rechterrand (34,4) [A]
		var alert: Control = null
		var label_path: String = TABS + str(TAB_BUTTONS[i]) + "/Text (TMP)"
		for k in _ui:
			if str(k).begins_with(label_path + "/Alert"):
				alert = _ui[k]
				alert_tpl = _node(k)
		if alert:
			var n := _node_path_of(alert)
			alert.queue_free()
			var holder: Control = _ui.get(label_path)
			alert = make_alert(_node(n), Vector2(float(_node(label_path).get("x", 0)), float(_node(label_path).get("y", 0))))
			if holder:
				holder.add_child(alert)
		elif not alert_tpl.is_empty() and b:
			var holder2: Control = _ui.get(label_path)
			var lp := _node(label_path)
			var m: Dictionary = alert_tpl.duplicate()
			var bn := _node(TABS + TAB_BUTTONS[i])
			m["x"] = float(bn.get("x", 0)) + float(bn.get("w", 0)) - 34.403
			alert = make_alert(m, Vector2(float(lp.get("x", 0)), float(lp.get("y", 0))))
			if holder2:
				holder2.add_child(alert)
		_tabs.append({"button": b, "bg": bg, "alert": alert})


func _node_path_of(c: Control) -> String:
	for k in _ui:
		if _ui[k] == c:
			return k
	return ""


# ---------------------------------------------------------------- tabs en raster

## ButtonNavigationSelectionOnly.ButtonPressed -> UnlocksUi.OnTabSelected -> Refresh(lijst) [B]; de footer leeg
## (UnlocksFooter.OnTabChanged = SetEmpty) [B].
func select_tab(i: int, sound := false) -> void:
	i = clampi(i, 0, TAB_BUTTONS.size() - 1)
	if sound:
		SFX.play_lin("Enter5", 0.75, randf_range(0.98, 1.02), 0.0, 0.06)
	current_tab = i
	for k in _tabs.size():
		var bg: ColorRect = _tabs[k].bg
		if bg:
			bg.color.a = 1.0 if k == i else 0.0      # MyButtonTabs selectedColor / defaultColor (alfa 0) [B]
	_selected = {}
	_selected_card = -1
	_refresh_grid()
	_set_footer_empty()


## De unlockables van tab i, gesorteerd zoals UnlocksUi.Refresh [B].
func unlockables(i: int) -> Array:
	var dm: Dictionary = Data.component("DataManager", "AlwaysManagers")
	var list: Array = []
	for r in dm.get(TAB_LISTS[i], []):
		var u := Data.ref(str(r))
		if not u.is_empty():
			list.append(u)
	if list.is_empty():
		list = Data.all(TAB_CLASSES[i])
	var cmp: Callable
	match TAB_CLASSES[i]:
		"ItemData":
			cmp = func(a: Dictionary, b: Dictionary) -> int:
				var c := NET_SORT.cmp_int(int(RARITY_ORDER.get(str(a.get("rarity", "")), 9)), int(RARITY_ORDER.get(str(b.get("rarity", "")), 9)))
				return c if c != 0 else NET_SORT.cmp_int(Progress.price_of(a), Progress.price_of(b))
		"HatData":
			cmp = func(a: Dictionary, b: Dictionary) -> int:
				var c := NET_SORT.cmp_int(int(a.get("sortingPriority", 0)), int(b.get("sortingPriority", 0)))
				if c == 0:
					c = NET_SORT.cmp_int(Progress.price_of(a), Progress.price_of(b))
				if c == 0:
					var na := display_name(a)
					var nb := display_name(b)
					c = -1 if na < nb else (1 if na > nb else 0)
				return c
		_:
			cmp = func(a: Dictionary, b: Dictionary) -> int:
				var c := NET_SORT.cmp_int(Progress.price_of(a), Progress.price_of(b))
				return c if c != 0 else NET_SORT.cmp_int(int(a.get("sortingPriority", 0)), int(b.get("sortingPriority", 0)))
	NET_SORT.sort(list, cmp, NET_SORT.list_capacity(list.size()))
	return list.filter(func(u: Dictionary) -> bool:
		return bool(u.get("isEnabled", true)) and bool(u.get("showInUnlocks", true)))


## UnlocksUi.Refresh: de vakjes van de gekozen tab. Elke tab bouwt zijn raster één keer (een eigen houder onder de
## inhoud); daarna alleen verbergen/tonen en de staat van de vakjes verversen (_set_card). Zelfde beeld als eerst
## opnieuw bouwen. Terug naar een tab (pc, headless, beste van 3): Items (84 vakjes) 52 -> 5 ms, Weapons 18 -> 3 ms,
## Characters 17 -> 2 ms [M] (19-10); de eerste keer (bouwen en iconen laden) blijft gelijk.
func _refresh_grid() -> void:
	for t in _grids:
		(_grids[t].holder as Control).visible = t == current_tab
	var g: Dictionary = _grids.get(current_tab, {})
	if g.is_empty():
		g = _build_grid(current_tab)
		_grids[current_tab] = g
	_cards = g.cards
	for c in _cards:
		_set_card(c.made, c.u, c.alert)
		var ic: Control = (c.made as Dictionary).get("Icon")
		if ic:
			ic.scale = Vector2.ONE                   # geen vakje gekozen (select_tab), dus geen hoverScale
	_scroll.content_h = float(g.h)
	_scroll.content.size.y = _scroll.content_h
	# de schuifpositie blijft staan bij een andere tab (Refresh zet hem niet terug; de ScrollRect begrenst) [A]
	_scroll.set_scroll(_scroll.scroll)
	_link_grid()


## Het raster van tab `tab` bouwen (eenmalig): {holder, cards, h}.
func _build_grid(tab: int) -> Dictionary:
	var holder := Control.new()
	holder.name = "Grid%d" % tab
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.size = _scroll.content.size
	_scroll.content.add_child(holder)
	var cards: Array = []
	var list := unlockables(tab)
	var nodes := _card_tpl.filter(func(n: Dictionary) -> bool: return not n.get("alert", false))
	for i in list.size():
		var root := Control.new()
		root.name = "Card%d" % i
		root.position = PAD + Vector2((i % COLS) * PITCH, (i / COLS) * PITCH)
		root.size = Vector2(CELL, CELL)
		holder.add_child(root)
		var made := UNITY_UI.build_template(nodes, root)
		var alert: Control = null
		for n in _card_tpl:
			if n.get("alert", false):
				alert = make_alert(_rel_alert(n), Vector2.ZERO)
				alert.name = "Alert (3)"
				root.add_child(alert)
		var btn: Control = made.get("")
		var card := {"root": root, "made": made, "u": list[i], "btn": btn, "alert": alert}
		cards.append(card)
		if btn:
			btn.mouse_filter = Control.MOUSE_FILTER_STOP
			var idx := i
			_hook(btn, func() -> void: _on_card_click(idx), func(_b: Control) -> void: _on_card_select(idx))
			# MyButtonUnlock.Update [B]: UISubmit (A, Enter) terwijl het vakje gekozen is en 0,05 s na het kiezen ->
			# aan/uit (na _on_card_click, die bij een nieuw vakje eerst kiest en dan dus te vroeg is)
			btn.gui_input.connect(func(ev: InputEvent) -> void:
				if ev.is_action_pressed("ui_accept") and idx == _selected_card \
						and Time.get_ticks_msec() / 1000.0 - _selected_at >= SUBMIT_GUARD:
					_toggle_card(idx))
	var rows := ceili(list.size() / float(COLS))
	return {"holder": holder, "cards": cards, "h": PAD.y * 2.0 + rows * CELL + maxf(rows - 1, 0) * (PITCH - CELL)}


## Alert (3) van het sjabloon: plekken ten opzichte van het vakje.
static func _rel_alert(n: Dictionary) -> Dictionary:
	return n


## TabGridNavigation.Set [B]: rijen van 9; de bovenste rij omhoog naar de gekozen tab.
func _link_grid() -> void:
	var tab_btn: Control = _tabs[current_tab].button
	for i in _cards.size():
		var b: Control = _cards[i].btn
		if b == null:
			continue
		var nb := func(j: int) -> NodePath:
			return b.get_path_to(_cards[j].btn) if j >= 0 and j < _cards.size() else NodePath("")
		b.focus_neighbor_left = nb.call(i - 1) if i % COLS > 0 else NodePath("")
		b.focus_neighbor_right = nb.call(i + 1) if i % COLS < COLS - 1 and i + 1 < _cards.size() else NodePath("")
		b.focus_neighbor_top = nb.call(i - COLS) if i >= COLS else (b.get_path_to(tab_btn) if tab_btn else NodePath(""))
		if i + COLS < _cards.size():
			b.focus_neighbor_bottom = nb.call(i + COLS)
		elif i / COLS < ceili(_cards.size() / float(COLS)) - 1:
			b.focus_neighbor_bottom = nb.call(_cards.size() - 1)


## UnlockContainer.GetBackgroundColor [B].
static func background_color(u: Dictionary) -> Color:
	if str(u.get("_class", "")) == "ItemData":
		var c: Color = RARITY_COLORS.get(str(u.get("rarity", "")), Color(0.5, 0.5, 0.5))
		return Color(c.r + (1.0 - c.r) * 0.25, c.g + (1.0 - c.g) * 0.25, c.b + (1.0 - c.b) * 0.25, 1.0)
	return DEFAULT_BG


## UnlockContainer.Set + SetUnlocked [B]; het zwarte icoon bij dicht [M] (dump: kleur (0, 0, 0, 1)).
func _set_card(made: Dictionary, u: Dictionary, alert: Control, is_footer := false) -> void:
	var unlocked := Progress.is_unlocked(u)
	var purchased := Progress.is_purchased(u)
	var icon := UNITY_UI.texture_in(made.get("Icon"))
	if icon:
		icon.texture = K.icon(u.get("icon"))
		icon.self_modulate = Color.WHITE if unlocked else Color.BLACK
		icon.visible = true
	var bg: Control = made.get("BackgroundTexture (1)")
	if bg:
		bg.visible = unlocked
		for ch in bg.get_children():
			if ch is ColorRect:
				(ch as ColorRect).color = background_color(u)
	var lb: Control = made.get("BackgroundLocked")
	if lb:
		lb.visible = not unlocked
	var rp: Control = made.get("RequiresPurchase")
	if rp:
		rp.visible = unlocked and not purchased
		if rp.visible:
			# de prijs alleen opnieuw zetten als hij anders is (de footer wisselt van ding; een vakje niet)
			var txt := "<size=110%%><sprite name=silver></size> %d" % Progress.price_of(u)
			if is_footer or str(rp.get_meta("price_txt", "")) != txt:
				rp.set_meta("price_txt", txt)
				var td: Dictionary = {}
				for n in (_foot.get("card_tpl", []) as Array) if is_footer else _card_tpl:
					if n.path == "RequiresPurchase/T_Price":
						td = n.get("text", {})
				_put(made.get("RequiresPurchase/T_Price"), txt, td)
	if alert:
		alert.visible = Progress.internal_name(u) in (Progress.progression.get("newUnlockables", []) as Array)
	if not is_footer:
		_set_toggle(made, u)          # de footer (UnlockContainer (2)) heeft geen activationToggle [B]


# ---------------------------------------------------------------- aan/uit (Toggler)

## UnlockContainer.Set [B]: ActivationToggle aan als het ding gekocht is en aan/uit mag (CanToggleActivation: alleen met
## het winkel-item Toggler); dan ToggleIcon = IsActivated en UnactivatedOverlay = vinkje uit. Geen toggle = geen overlay.
func _set_toggle(made: Dictionary, u: Dictionary) -> void:
	var tog: Control = made.get(TOGGLE)
	if not (Progress.is_purchased(u) and Progress.can_toggle_activation(u)):
		if tog:
			tog.visible = false
			(made.get(OVERLAY) as Control).visible = false
		return
	if tog == null:
		tog = _make_toggle(made)
		if tog == null:
			return
	tog.visible = true
	var on := Progress.is_activated(u)
	var icon: Control = made.get(TOGGLE_ICON)
	if icon:
		icon.visible = on
	(made.get(OVERLAY) as Control).visible = not on


## De onderdelen van het vinkje voor één vakje (pas als het nodig is). UnactivatedOverlay hangt in het vakje vóór Border,
## ActivationToggle als laatste (boven alles), zoals de volgorde van het prefab [B].
func _make_toggle(made: Dictionary) -> Control:
	var btn: Control = made.get("")
	if btn == null or not (btn.get_parent() is Control):
		return null
	var ov: Control = UNITY_UI.build_template([{"path": "", "x": 0.0, "y": 0.0, "w": CELL, "h": CELL,
		"raw": {"color": [0.14509805, 0.14509805, 0.14509805, 0.8], "tex": ""}}], btn).get("")
	ov.name = OVERLAY
	var border: Control = made.get("Border")
	if border and border.get_parent() == btn:
		btn.move_child(ov, border.get_index())
	var x := CELL - TOGGLE_SIZE - TOGGLE_INSET
	var tm := UNITY_UI.build_template([
		{"path": "", "x": x, "y": TOGGLE_INSET, "w": TOGGLE_SIZE, "h": TOGGLE_SIZE, "button": true,
			"image": {"color": [1, 1, 1, 1], "type": 1, "sprite": "Border2", "srect": [0, 0, 64, 64],
				"border": [20, 20, 20, 20], "ppu": 64, "ppuMul": 3}},
		{"path": "ToggleIcon", "x": x + TOGGLE_ICON_PAD, "y": TOGGLE_INSET + TOGGLE_ICON_PAD,
			"w": TOGGLE_SIZE - 2.0 * TOGGLE_ICON_PAD, "h": TOGGLE_SIZE - 2.0 * TOGGLE_ICON_PAD,
			"raw": {"color": [0.99178326, 1, 0, 1], "tex": "psd_checkmark", "texw": 0, "texh": 0, "uv": [0, 0, 1, 1]}}],
		btn.get_parent() as Control)
	var tog: Control = tm.get("")
	tog.name = TOGGLE
	tog.focus_mode = Control.FOCUS_NONE          # Button-navigatie None [B]: de pad gaat via het vakje (A)
	tog.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and not ev.pressed:
			for i in _cards.size():
				if is_same(_cards[i].made, made):
					_toggle_card(i)
					return)
	made[OVERLAY] = ov
	made[TOGGLE] = tog
	made[TOGGLE_ICON] = tm.get("ToggleIcon")
	return tog


## UnlockContainer.ToggleActivation [B]: gekocht en aan/uit-baar -> wisselen (Progress.toggle_activation), dan het vinkje
## en de overlay van dit vakje. Geen klank (de Button van het vinkje heeft geen MyButton).
func _toggle_card(i: int) -> bool:
	if i < 0 or i >= _cards.size():
		return false
	var c: Dictionary = _cards[i]
	if Progress.toggle_activation(c.u) == null:
		return false
	_set_toggle(c.made, c.u)
	return true


# ---------------------------------------------------------------- kiezen en klikken

## UnlockContainer.OnSelect [B]: uit newUnlockables (de "!" weg en UnlocksUi.UpdateExclamationMarks), dan de footer.
func _on_card_select(i: int) -> void:
	if i < 0 or i >= _cards.size():
		return
	var card: Dictionary = _cards[i]
	var u: Dictionary = card.u
	SFX.play_lin("Select", 0.5, randf_range(0.97, 1.03), 0.0, 0.06)
	_selected_at = Time.get_ticks_msec() / 1000.0
	var arr: Array = Progress.progression.get("newUnlockables", [])
	var nm := Progress.internal_name(u)
	if nm in arr:
		arr.erase(nm)
		if card.alert:
			(card.alert as Control).visible = false
		update_tab_alerts()
	for k in _cards.size():
		var ic: Control = (_cards[k].made as Dictionary).get("Icon")
		if ic:
			ic.pivot_offset = ic.size * 0.5
			ic.scale = Vector2.ONE * (1.05 if k == i else 1.0)    # MyButton.hoverScale 1,05 (dump: s = 1,05) [M]
	_selected_card = i
	if _selected != u:
		_selected = u
		_refresh_footer()
	_scroll.ensure_visible((card.root as Control).position.y, CELL)
	_refresh_arrow()


## MyButtonUnlock.OnClick (0,15 s na het kiezen) -> UnlocksFooter.OnUnlockClicked: alleen als Buy zichtbaar is,
## de selectie naar Buy [B].
func _on_card_click(i: int) -> void:
	if i != _selected_card:
		_on_card_select(i)
		return
	if Time.get_ticks_msec() / 1000.0 - _selected_at < CLICK_GUARD:
		return
	SFX.play_lin("Enter5", 0.75, randf_range(0.98, 1.02), 0.0, 0.06)
	var buy: Control = _foot.get("buy_button")
	var bc: Control = _foot.get("buy_container")
	if buy and bc and bc.visible:
		buy.grab_focus()


## UnlocksUi.UpdateExclamationMarks [B]: een "!" bij een tab als een naam uit newUnlockables bij die soort hoort.
func update_tab_alerts() -> void:
	var arr: Array = Progress.progression.get("newUnlockables", [])
	for i in _tabs.size():
		var a: Control = _tabs[i].alert
		if a == null:
			continue
		var on := false
		for u in Data.all(TAB_CLASSES[i]):
			if Progress.internal_name(u) in arr:
				on = true
				break
		a.visible = on


# ---------------------------------------------------------------- footer (UnlocksFooter)

func _build_footer() -> void:
	var fc: Control = _ui.get(FOOT)
	if fc == null:
		return
	var fn := _node(FOOT)
	var origin := Vector2(float(fn.get("x", 0)), float(fn.get("y", 0)))
	var kopen := _load("unlocks_kopen")
	var gekocht := _load("unlocks_gekocht")
	var eisen := _load("unlocks_eisen")
	var voortgang := _load("unlocks_voortgang")
	var holder := Control.new()
	holder.name = "FooterDyn"
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fc.add_child(holder)
	# naam + beschrijving (gekocht), het vakje (met prijsvlak uit unlocks_kopen), BuyContainer
	var nodes: Array = [{"path": "", "x": 0.0, "y": 0.0, "w": 0.0, "h": 0.0}]
	nodes.append_array(_rel(gekocht, FOOT + "/Content", origin, "Content"))
	var card_nodes := _rel(kopen, FOOT + "/UnlockContainer (2)", origin, "UnlockContainer (2)")
	# dicht: BackgroundLocked uit unlocks_eisen, na BackgroundTexture
	var locked_bg := _rel(eisen, FOOT + "/UnlockContainer (2)/BackgroundLocked", origin, "UnlockContainer (2)/BackgroundLocked")
	for n in card_nodes:
		nodes.append(n)
		if n.path == "UnlockContainer (2)/BackgroundTexture (1)/BackgroundTexture":
			nodes.append_array(locked_bg)
	nodes.append_array(_rel(kopen, FOOT + "/BuyContainer", origin, "BuyContainer"))
	nodes.append_array(_rel(gekocht, FOOT + "/SuggestedByContainer", origin, "SuggestedByContainer"))
	var req_box := Control.new()
	req_box.name = "Requirements"
	req_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var made := UNITY_UI.build_template(nodes, holder)
	holder.add_child(req_box)
	for k in made:
		(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	# eis-rijen: met balk (unlocks_voortgang) en het vinkje (unlocks_eisen)
	var req_tpl := UNITY_UI.template(voortgang, "UI", FOOT + "/RequirementsContainer/RequirementPrefab", 0)
	var check := {}
	for n in UNITY_UI.template(eisen, "UI", FOOT + "/RequirementsContainer/RequirementPrefab", 0):
		if n.path == "Checkmark/RawImage":
			check = n
	var rbig := _node_in(eisen, FOOT + "/RequirementsContainer")
	var rsmall := _node_in(kopen, FOOT + "/RequirementsContainer")
	var buy: Control = made.get("BuyContainer/ButtonNew2")
	if buy:
		buy.mouse_filter = Control.MOUSE_FILTER_STOP
		_hook_new_button(buy, try_buy)
	var card_tpl: Array = []
	for n in card_nodes:
		var m: Dictionary = n.duplicate()
		m["path"] = str(n.path).trim_prefix("UnlockContainer (2)").trim_prefix("/")
		card_tpl.append(m)
	var card: Dictionary = {}
	for k in made:
		if str(k).begins_with("UnlockContainer (2)"):
			card[str(k).trim_prefix("UnlockContainer (2)").trim_prefix("/")] = made[k]
	_foot = {"made": made, "card": card, "card_tpl": card_tpl, "req_box": req_box, "req_tpl": req_tpl, "check": check,
		"req_big": rbig, "req_small": rsmall, "origin": origin, "buy_button": buy,
		"buy_container": made.get("BuyContainer"), "eisen": eisen}
	_set_footer_empty()


## Onderdelen onder `path` uit een dump, met paden vanaf `rel_root` en plekken vanaf `origin`.
static func _rel(dump: Dictionary, path: String, origin: Vector2, rel_root: String) -> Array:
	var out: Array = []
	for cv in dump.get("canvases", []):
		if cv.get("name") != "UI":
			continue
		for n in cv.get("nodes", []):
			var p: String = n.path
			if p == path or p.begins_with(path + "/"):
				var m: Dictionary = n.duplicate()
				m["path"] = rel_root + p.substr(path.length())
				m["x"] = float(n.x) - origin.x
				m["y"] = float(n.y) - origin.y
				out.append(m)
	return out


## UnlocksFooter.SetEmpty [B]: teksten leeg, icoon uit, geen prijs, geen eisen, geen paneel rechts.
func _set_footer_empty() -> void:
	if _foot.is_empty():
		return
	var made: Dictionary = _foot.made
	for k in ["Content/T_Name", "Content/T_Desc (1)"]:
		_put(made.get(k), "", _foot_text(k))
	# SetEmpty: icoon uit, prijsvlak uit; de achtergrond blijft zoals hij was (vrij bij het openen, anders die van
	# het laatst gekozen ding: na een tabwissel donker als dat dicht was) [B]/[M]
	var card: Dictionary = _foot.card
	for k in card:
		var c: Control = card[k]
		if k == "Icon" or k == "RequiresPurchase":
			c.visible = false
		elif k == "BackgroundLocked" and _selected.is_empty() and not _foot.get("used", false):
			c.visible = false
	var bc: Control = _foot.buy_container
	if bc:
		bc.visible = false
	for ch in (_foot.req_box as Control).get_children():
		ch.queue_free()
	var info: Control = _ui.get(INFO)
	if info:
		info.visible = false


func _foot_text(rel: String) -> Dictionary:
	var src := _load("unlocks_gekocht")
	return (_node_in(src, FOOT + "/" + rel).get("text", {}) as Dictionary)


## UnlocksFooter.Refresh [B].
func _refresh_footer() -> void:
	if _foot.is_empty():
		return
	_set_footer_empty()
	var u := _selected
	if u.is_empty():
		return
	var made: Dictionary = _foot.made
	var unlocked := Progress.is_unlocked(u)
	var purchased := Progress.is_purchased(u)
	_foot["used"] = true
	_set_card(_foot.card, u, null, true)
	var card: Dictionary = _foot.card
	for k in ["Icon"]:
		if card.has(k):
			(card[k] as Control).visible = true
	_put(made.get("Content/T_Name"), display_name(u), _foot_text("Content/T_Name"))
	var desc: Control = made.get("Content/T_Desc (1)")
	if unlocked and purchased:
		if desc:
			desc.visible = true
		_put(desc, description(u), _foot_text("Content/T_Desc (1)"))
		var author := str(u.get("author", ""))
		var sb: Control = made.get("SuggestedByContainer/T_Price")
		if sb:
			_remake_text(sb, (_node_in(_load("unlocks_gekocht"), FOOT + "/SuggestedByContainer/T_Price").get("text", {}) as Dictionary),
				Data.text("Unlockables/SUGGESTED_BY", "Suggested by {author}").replace("{author}", author) if author != "" else "")
		_fill_info(u)
		return
	if desc:
		desc.visible = false
	var small := unlocked and not purchased
	var rn: Dictionary = _foot.req_small if small else _foot.req_big
	var box: Control = _foot.req_box
	var origin: Vector2 = _foot.origin
	box.position = Vector2(float(rn.get("x", 0)), float(rn.get("y", 0))) - origin
	box.size = Vector2(float(rn.get("w", 1000)), float(rn.get("h", 77)))
	var y := 0.0
	var req := Progress.requirement_of(u)
	var ach := Progress.achievement_data(req)
	if not ach.is_empty():
		var done := Progress.has_achievement(req)
		var st := str(ach.get("statName", ""))
		var prog: Array = [Progress.stat(st), float(ach.get("targetValue", 0))] if st != "" and not small else []
		var row := build_requirement(box, _foot.req_tpl, _foot.check, done, QUICK_QUESTS.description(ach), prog, box.size.x)
		row.position.y = y
		y += 38.0                       # RequirementPrefab 30 hoog + 8 (856,5 -> 894,5) [M]
	var need := Progress.unlockable_requirement(u)
	if not need.is_empty():
		var txt := "%s: %s - %s" % [Data.text("Main Menu/BUTTON_BUY_PURCHASE", "Buy"), type_name(need), display_name(need)]
		var row2 := build_requirement(box, _foot.req_tpl, _foot.check, Progress.is_purchased(need), txt, [], box.size.x, 24.0)
		row2.position.y = y
	var bc: Control = _foot.buy_container
	if bc:
		bc.visible = small
		if small:
			var td := (_node_in(_load("unlocks_kopen"), FOOT + "/BuyContainer/T_Price").get("text", {}) as Dictionary)
			_put(made.get("BuyContainer/T_Price"), "<sprite name=silver> %d" % Progress.price_of(u), td)


## GetUnlockableTypeDisplayString [B]: Character, Weapon, Tome, Item, Hat (Unlockables/*).
static func type_name(u: Dictionary) -> String:
	match str(u.get("_class", "")):
		"CharacterData": return Data.text("Unlockables/CHARACTER", "Character")
		"WeaponData": return Data.text("Unlockables/WEAPON", "Weapon")
		"TomeData": return Data.text("Unlockables/TOME_BOOK", "Tome")
		"ItemData": return Data.text("Unlockables/ITEM", "Item")
		"HatData": return Data.text("Unlockables/HAT", "Hat")
		"SkinData": return Data.text("Unlockables/CHARACTER_COLOR", "Skin")
		"ShopItemData": return Data.text("Unlockables/SHOP_ITEM", "Shop item")
		"MapData": return Data.text("Unlockables/MAP", "Map")
	return ""


## GetName: localizedName met de sleutels ({weapon} -> Weapon) [B].
static func display_name(u: Dictionary) -> String:
	var s := str(u.get("localizedName", u.get("m_Name", "")))
	for k in u.get("serializedLocalizationKeysName", []):
		s = s.replace("{%s}" % k.get("key", ""), str(k.get("localizedValue", "")))
	return s


## GetDescription: items met hun waarden (ItemBase.description, zoals de kist), tomes hun description, anders
## localizedDescription met de sleutels [B]/[A].
static func description(u: Dictionary) -> String:
	if str(u.get("_class", "")) == "ItemData" and ResourceLoader.exists(ITEM_REGISTRY):
		var reg: GDScript = load(ITEM_REGISTRY)
		if reg and reg.has_method("offer"):
			var o: Dictionary = reg.call("offer", str(u.get("eItem", "")))
			var d := str(o.get("description", ""))
			if d != "" and not d.contains("{"):
				return d
	var s := str(u.get("localizedDescription", ""))
	if str(u.get("_class", "")) == "TomeData" and (s == "" or s == "None"):
		s = str(u.get("description", ""))
	for k in u.get("serializedLocalizationKeys", []):
		s = s.replace("{%s}" % k.get("key", ""), str(k.get("localizedValue", "")))
	return RegEx.create_from_string("\\{[^}]*\\}").sub(s, "...", true)


# ---------------------------------------------------------------- paneel rechts (UnlocksExtraInformation)

var _info: Dictionary = {}


func _build_info() -> void:
	var src := _load("unlocks_gekocht")
	var nodes := UNITY_UI.template(src, "UI", INFO, 0)
	if nodes.is_empty():
		return
	var holder := Control.new()
	holder.name = "WeaponInfo"
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var n := _node_in(src, INFO)
	holder.position = Vector2(float(n.get("x", 0)), float(n.get("y", 0)))
	# WeaponInfo is een kind van W_Unlocks (naast Footer); "Tabs" staat op (0, 0) van het canvas
	var tabs: Control = _ui.get("Tabs")
	if tabs:
		tabs.add_child(holder)
	else:
		add_child(holder)
	var made := UNITY_UI.build_template(nodes, holder)
	for k in made:
		(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui[INFO] = made.get("")
	var wi := _load("unlocks_wapen_info")
	_info = {"made": made, "td_info": _node_in(src, INFO + "/Background/Content/Info/RawImage/T_Info").get("text", {}),
		"td_num": _node_in(src, INFO + "/Background/Content/Info/T_Numbers").get("text", {}),
		"td_head": _node_in(src, INFO + "/Background/Content/T_Header").get("text", {}),
		"info_char": _node_in(src, INFO + "/Background/Content/Info/RawImage"),
		"info_weapon": _node_in(wi, INFO + "/Background/Content/Info/RawImage")}
	(made.get("") as Control).visible = false


## TrySetInfo [B]: wapen -> "Useful stats" (AttackSpeed + de stats van de upgrades, gesorteerd); personage ->
## "Character stats" (MaxHealth, MoveSpeed, JumpHeight, PickupRange + de andere stats van het personage, zonder
## FallDamageReduction) met de waarde en tussen haakjes het verschil met de basis (groen/rood).
func _fill_info(u: Dictionary) -> void:
	if _info.is_empty():
		return
	var made: Dictionary = _info.made
	var root: Control = made.get("")
	var cls := str(u.get("_class", ""))
	if cls != "WeaponData" and cls != "CharacterData":
		root.visible = false
		return
	root.visible = true
	var head: Control = made.get("Background/Content/T_Header")
	var raw: Control = made.get("Background/Content/Info/RawImage")
	var num: Control = made.get("Background/Content/Info/T_Numbers")
	var tinfo: Control = made.get("Background/Content/Info/RawImage/T_Info")
	if cls == "WeaponData":
		_remake_text(head, _info.td_head, Data.text("Unlockables/AFFECTED_STATS", "Useful stats"))
		var names: Array = [StatText.stat_name("AttackSpeed")]
		var upg := Data.ref(str(u.get("upgradeData", "")))
		for m in upg.get("upgradeModifiers", []):
			var nm := StatText.stat_name(str((m as Dictionary).get("stat", "")))
			if not nm in names:
				names.append(nm)
		names.sort()                      # StringComparer.Ordinal [B]
		var txt := ""
		for nm in names:
			txt += "- %s\n" % nm
		var wn: Dictionary = _info.info_weapon
		if raw and not wn.is_empty():
			raw.size.x = float(wn.get("w", raw.size.x))
		if tinfo and raw:
			tinfo.size = raw.size
		_remake_text(tinfo, _info.td_info, txt)
		if num:
			num.visible = false
		return
	_remake_text(head, _info.td_head, Data.text("Unlockables/CHARACTER_STATS", "Character stats"))
	var cn: Dictionary = _info.info_char
	if raw and not cn.is_empty():
		raw.size.x = float(cn.get("w", raw.size.x))
	if tinfo and raw:
		tinfo.size = raw.size
	var mods: Array = u.get("statModifiers", [])
	var stats: Array = BASE_CHAR_STATS.duplicate()
	for m in mods:
		var st := str((m as Dictionary).get("stat", ""))
		if not st in stats and st != "FallDamageReduction":
			stats.append(st)
	var left := ""
	var right := ""
	for st in stats:
		var base := float(PlayerStats.BASE.get(st, 0.0))
		var val := character_raw_stat(mods, st)
		left += "<link=\"%s\"><color=#FFFFFF>%s</color></link>: \n" % [st, StatText.stat_name(st)]
		var line := format_stat(st, val)
		if not is_equal_approx(val, base):
			var mod := {}
			for m in mods:
				if str((m as Dictionary).get("stat", "")) == st:
					mod = m
			var v := float(mod.get("modification", val - base))
			var col := POS_COLOR if v >= 0.0 else NEG_COLOR
			line += " <color=%s>(<b><color=%s>%s</color></b>)</color>" % [col, col, modification_string(st, str(mod.get("modifyType", "Flat")), v)]
		right += line + "\n"
	_remake_text(tinfo, _info.td_info, left)
	if num:
		num.visible = true
		_remake_text(num, _info.td_num, right)


## (basis + Flat) x (1 + Addition) x Multiplication, alleen de modifiers van het personage (dummyInventory) [B]/[A].
static func character_raw_stat(mods: Array, stat: String) -> float:
	var flat := 0.0
	var add := 0.0
	var mult := 1.0
	for m in mods:
		if str((m as Dictionary).get("stat", "")) != stat:
			continue
		var v := float(m.get("modification", 0.0))
		match str(m.get("modifyType", "Flat")):
			"Flat": flat += v
			"Addition": add += v
			"Multiplication": mult *= v
	return (float(PlayerStats.BASE.get(stat, 0.0)) + flat) * (1.0 + add) * mult


## StatsUi.FormatStat [B]: procent-stats x 100 "N0%", MoveSpeedMultiplier "{0:N2}x", andere vermenigvuldigers
## "{0:N1}x", de rest "N0".
static func format_stat(stat: String, v: float) -> String:
	if stat in PERCENT_STATS:
		return "%s%%" % META.n0(int(roundf(v * 100.0)))
	if stat == "MoveSpeedMultiplier":
		return "%.2fx" % v
	if stat.ends_with("Multiplier"):
		return "%.1fx" % v
	return META.n0(int(roundf(v)))


## GetModificationString zoals in het paneel [M]: procenten zonder "+" ("4%", "-2%", "15%"), getallen met ("+50", "+1").
static func modification_string(stat: String, modify_type: String, v: float) -> String:
	if modify_type == "Addition" or stat in PERCENT_STATS or stat in StatText.PERCENT_FLAT:
		return StatText._num(v * 100.0) + "%"
	if modify_type == "Multiplication":
		return "x" + StatText._num(v)
	return ("+" if v >= 0.0 else "") + StatText._num(v)


# ---------------------------------------------------------------- kopen (UnlocksFooter.TryBuyUnlockable)

func try_buy() -> void:
	var u := _selected
	if u.is_empty() or not Progress.is_unlocked(u) or Progress.is_purchased(u):
		return
	SFX.play_lin("Enter5", 0.75, randf_range(0.98, 1.02), 0.0, 0.06)
	if Progress.silver() < Progress.price_of(u):       # CanBuy [B]
		popup_text(Data.text("PopupText/CANT_AFFORD_SILVER", "Not enough silver"), _foot.get("buy_button"))
		return
	if not Progress.purchase_unlockable(u):
		return
	pop_cash()
	# personages met dit wapen als startwapen en een klare prestatie: nieuw [B]
	if str(u.get("_class", "")) == "WeaponData":
		var arr: Array = Progress.progression["newUnlockables"]
		for cd in Data.all("CharacterData"):
			if not bool(cd.get("isEnabled", true)):
				continue
			var w := Data.ref(str(cd.get("weapon", "")))
			if w.is_empty() or Progress.internal_name(w) != Progress.internal_name(u):
				continue
			var req := Progress.requirement_of(cd)
			if req == "" or Progress.has_achievement(req):
				var nm := Progress.internal_name(cd)
				if not nm in arr:
					arr.append(nm)
	# A_Purchased: alle vakjes (OnPurchased), de footer, en de popup
	for c in _cards:
		_set_card(c.made, c.u, c.alert)
	update_tab_alerts()
	var keep := _selected_card
	_refresh_footer()
	if keep >= 0 and keep < _cards.size() and _cards[keep].btn:
		(_cards[keep].btn as Control).grab_focus()
	_purchased_ui.call("show_item", u, type_name(u))


func _modal_open() -> bool:
	return _purchased_ui != null and _purchased_ui.visible


## Popup dicht (Confirm): Window.OnDisable -> WindowManager.WindowClosed -> W_Unlocks.FocusWindow -> DelayedButtonFocus
## (openDelay 0, alwaysUseStartBtn uit): savedBtn = het gekochte vakje (TryBuyUnlockable: ForceHoverButton), anders
## startBtn B_Char [B] (Window.c, WindowManager.c, UnlocksFooter.c, data/_components/Window/W_Unlocks.json). Zonder dit
## had niets meer de focus (de verborgen Confirm liet hem los) en deed de pad niets (Switch-melding 3.4/3.5).
func _on_purchased_closed() -> void:
	if not is_visible_in_tree():
		return
	var b: Control = null
	if _selected_card >= 0 and _selected_card < _cards.size():
		b = _cards[_selected_card].btn
	if b == null or not is_instance_valid(b) or not b.is_visible_in_tree():
		b = _tabs[0].button if not _tabs.is_empty() else null      # startBtn = B_Char [B]
	if b:
		b.grab_focus()


# ---------------------------------------------------------------- openen

## Window.OnEnable: de focus op de tab Characters (startBtn), de footer leeg; de eerste keer tab 0 (ButtonNavigation
## Start), daarna de laatste tab [B]. UnlocksUi.Awake (eerste keer): hasVisitedUnlocks = true [B].
func open() -> void:
	super.open()
	(Progress.progression["menuMeta"] as Dictionary)["hasVisitedUnlocks"] = true
	select_tab(current_tab, false)
	update_tab_alerts()
	var b: Control = _tabs[current_tab].button
	if b:
		b.grab_focus.call_deferred()


## UnlocksUi.FocusCharacterPurchase [B]: tab Characters en het vakje van dit personage kiezen (ForceHoverButton).
func focus_character(cd: Dictionary) -> void:
	select_tab(0, false)
	for i in _cards.size():
		if Progress.internal_name(_cards[i].u) == Progress.internal_name(cd):
			var b: Control = _cards[i].btn
			if b:
				b.grab_focus.call_deferred()
			_on_card_select(i)
			return


## Voor testen en de meter.
func cards() -> Array:
	return _cards


func select_card(i: int) -> void:
	if i >= 0 and i < _cards.size():
		if _cards[i].btn:
			(_cards[i].btn as Control).grab_focus()
		_on_card_select(i)


func selected() -> Dictionary:
	return _selected


func buy_visible() -> bool:
	var bc: Control = _foot.get("buy_container")
	return bc != null and bc.visible


func purchased_popup() -> Control:
	return _purchased_ui
