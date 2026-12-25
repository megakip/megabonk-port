extends "res://scripts/ui/meta_window.gd"
## De winkel van het hoofdmenu (W_Shop: ShopWindow + ShopContainer + ShopFooter + MyButtonShop, C/_global/*.c) [B].
## Opbouw uit UI-dumps van het origineel [M] (re/meter: beeld_menu, beeld_unlocks, beeld_kopen):
##   menu_winkel     het raam, Silver gekozen (niveau 0, 20 bolletjes)
##   winkel_nieuw    Refresh nieuw vrijgespeeld: de "!" (Alert (3)) op het vakje
##   winkel_refresh  Refresh gekozen: de knop Refund met DisabledOverlay
##   winkel_dicht    Weapon Slots gekozen (dicht): de eis in de footer
##   winkel_gekocht  Silver niveau 1: een gevuld bolletje (RawImage 8 x 8, #00C3FF)
## Regels [B] (ShopWindow.c, ShopContainer.c, ShopFooter.c, MyButtonShop.c, ShopItemData.c):
##  - alle 8 winkel-items, gesorteerd op sortingOrder en dan prijs; 5 per rij (TabGridNavigation 5);
##  - een vakje: icoon wit (vrij) of zwart (dicht), achtergrond vrij/dicht, bolletjes i < GetMaxLevel, gevuld i < niveau,
##    geen bolletjes als het dicht is; "!" zolang het in newShopItems staat, weg bij kiezen;
##  - kiezen (hover/navigatie) = de footer: naam, beschrijving of de eis (dicht), prijs "<sprite name=silver> {0}",
##    Refund alleen als canRefund (zichtbaar maar donker op niveau 0); op het hoogste niveau geen prijs, Buy donker;
##  - klikken op een vakje koopt nooit: het zet de selectie op Buy (of Refund op het hoogste niveau), en pas 0,15 s na
##    het kiezen (MyButtonShop.OnClick);
##  - Buy: hoogste niveau -> popup "Max Level"; te weinig silver -> popup "Not enough silver"; anders
##    Progress.purchase_shop_item, geluid ItemPurchased, prijzen en bolletjes opnieuw. Refund: zonder bevestiging.
##  - menuMeta.hasVisitedShop = true bij de eerste keer openen (ShopWindow.Start).
## Effect in de run: Refresh/Skip/Banish en wapen-/tomeplekken leest player_inventory.gd (Progress.shop_level), Silver
## zet Progress op SilverIncreaseMultiplier (Progress._on_inventory_initialized). Toggler: het aan/uit-vinkje in Unlocks
## (unlocks_window.gd, Progress.can_toggle_activation; 19-10). Boombox doet in de namaak nog niets (geen muziekkeuze) [O].
## [M EIGEN] Met Unlock everything staat elk item op zijn maximum (Progress.shop_level, afgeleid) en kan Refund niet.

const DUMP := "menu_winkel"
const DUMP_NEW := "winkel_nieuw"
const DUMP_REFUND := "winkel_refresh"
const DUMP_LOCKED := "winkel_dicht"
const DUMP_BOUGHT := "winkel_gekocht"
const W := "Tabs/W_Shop"
const SCROLL := W + "/WindowLayers/Content/ScrollRect"
const CONTENT := SCROLL + "/Content"
const FOOT := W + "/Footer/Footer/Content"
const COLS := 5                      # TabGridNavigation rij van 5 [B]
const PITCH := 193.5                 # 474,5 -> 668 en 230 -> 423,5 (dump) [M]
const PAD := Vector2(35, 20)         # eerste vakje (474,5; 230) in de inhoud (439,5; 210) [M]
const TILE := 175.0
const PIP := 12.0                    # GridLayout cel 12 x 12, afstand 4,4 [B]/[M]
const PIP_GAP := 4.4
const PIP_COLS := 10                 # 20 bolletjes in 2 rijen van 10 [M]
const CLICK_GUARD := 0.15            # MyButtonShop.OnClick: pas 0,15 s na het kiezen [B]

var _items: Array = []               # ShopItemData, gesorteerd
var _tiles: Array = []               # per item {root, made, sd}
var _tile_tpl: Array = []
var _pip_tpl: Array = []             # Levels/Image + RawImage (gevuld)
var _locked_bg: Dictionary = {}      # BackgroundLocked (2)
var _alert_node: Dictionary = {}     # Alert (3) uit winkel_nieuw
var _foot: Dictionary = {}           # footer-onderdelen
var _current := -1
var _selected_at := -1.0e9
var _visited_once := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()


func _build() -> void:
	_build_frame(DUMP, W, [CONTENT + "/", W + "/Footer/Footer/Content"])
	_make_scroll(SCROLL, CONTENT)
	var back: Control = _ui.get(W + "/Header/Header/B_Back")
	if back:
		_hook(back, close)
	_tile_tpl = UNITY_UI.template(_dump, "UI", CONTENT + "/ShopContainer", 0)
	_tile_tpl = _tile_tpl.filter(func(n: Dictionary) -> bool: return not str(n.path).begins_with("Levels/Image"))
	var bought := UNITY_UI.load_dump(DUMP_BOUGHT)
	for n in UNITY_UI.template(bought, "UI", CONTENT + "/ShopContainer", 0):
		if n.path == "Levels/Image" or n.path == "Levels/Image/RawImage":
			var m: Dictionary = n.duplicate()
			m["path"] = str(n.path).trim_prefix("Levels/")
			_pip_tpl.append(m)
	var locked := UNITY_UI.load_dump(DUMP_LOCKED)
	for n in UNITY_UI.template(locked, "UI", CONTENT + "/ShopContainer(Clone)", 1):
		if n.path == "BackgroundLocked (2)":
			_locked_bg = n
	var newd := UNITY_UI.load_dump(DUMP_NEW)
	for n in UNITY_UI.template(newd, "UI", CONTENT + "/ShopContainer(Clone)", 0):
		if n.path == "Alert (3)":
			_alert_node = n
	_load_items()
	_build_tiles()
	_build_footer(locked)
	Progress.shop_item_changed.connect(func(_i: String) -> void: _refresh_all())


## ShopWindow.Start: DataManager.shopItems.Values gesorteerd (ShopItemData.CompareTo: sortingOrder, dan GetPrice) [B].
func _load_items() -> void:
	var dm: Dictionary = Data.component("DataManager", "AlwaysManagers")
	_items = []
	for r in dm.get("unsortedShopItems", []):
		var sd := Data.ref(str(r))
		if not sd.is_empty():
			_items.append(sd)
	if _items.is_empty():
		_items = Data.all("ShopItemData")
	NET_SORT.sort(_items, func(a: Dictionary, b: Dictionary) -> int:
		var c := NET_SORT.cmp_int(int(a.get("sortingOrder", 0)), int(b.get("sortingOrder", 0)))
		return c if c != 0 else NET_SORT.cmp_int(Progress.shop_price(a), Progress.shop_price(b)), NET_SORT.list_capacity(_items.size()))


const NET_SORT := preload("res://scripts/ui/net_sort.gd")


func _build_tiles() -> void:
	for i in _items.size():
		var sd: Dictionary = _items[i]
		var root := Control.new()
		root.name = "Tile%d" % i
		root.position = PAD + Vector2((i % COLS) * PITCH, (i / COLS) * PITCH)
		root.size = Vector2(TILE, TILE)
		_scroll.content.add_child(root)
		var nodes := _tile_tpl.duplicate()
		if not _locked_bg.is_empty():
			nodes.insert(_after(nodes, "BackgroundTexture (1)/BackgroundTexture"), _locked_bg)
		var made := UNITY_UI.build_template(nodes, root)
		var btn: Control = made.get("")
		if btn:
			btn.mouse_filter = Control.MOUSE_FILTER_STOP
			var idx := i
			_hook(btn, func() -> void: _on_tile_click(idx), func(_b: Control) -> void: _on_tile_select(idx))
		var alert: Control = null
		if not _alert_node.is_empty():
			alert = make_alert(_alert_node, Vector2.ZERO)
			alert.name = "Alert (3)"
			root.add_child(alert)
		_tiles.append({"root": root, "made": made, "sd": sd, "alert": alert, "btn": btn})
	var rows := ceili(_items.size() / float(COLS))
	_scroll.content_h = PAD.y * 2.0 + rows * TILE + (rows - 1) * (PITCH - TILE)
	_scroll.set_scroll(0.0)
	for i in _tiles.size():
		_refresh_tile(i)
	_link_grid()


static func _after(nodes: Array, rel: String) -> int:
	for i in nodes.size():
		if nodes[i].path == rel:
			return i + 1
	return nodes.size()


## TabGridNavigation.Set: boven/onder = 5 verder, links/rechts in de rij; bovenste rij omhoog = het kruisje [B].
func _link_grid() -> void:
	var back: Control = _ui.get(W + "/Header/Header/B_Back")
	for i in _tiles.size():
		var b: Control = _tiles[i].btn
		if b == null:
			continue
		var nb := func(j: int) -> NodePath:
			return b.get_path_to(_tiles[j].btn) if j >= 0 and j < _tiles.size() else NodePath("")
		b.focus_neighbor_left = nb.call(i - 1) if i % COLS > 0 else NodePath("")
		b.focus_neighbor_right = nb.call(i + 1) if i % COLS < COLS - 1 and i + 1 < _tiles.size() else NodePath("")
		if i < COLS:
			b.focus_neighbor_top = b.get_path_to(back) if back else NodePath("")
		else:
			b.focus_neighbor_top = nb.call(i - COLS)
		if i + COLS < _tiles.size():
			b.focus_neighbor_bottom = nb.call(i + COLS)
		elif i / COLS == ceili(_tiles.size() / float(COLS)) - 2:
			b.focus_neighbor_bottom = nb.call(_tiles.size() - 1)


## ShopContainer.Set + RefreshLevel [B].
func _refresh_tile(i: int) -> void:
	var t: Dictionary = _tiles[i]
	var sd: Dictionary = t.sd
	var made: Dictionary = t.made
	var unlocked := Progress.is_unlocked(sd)
	var icon := UNITY_UI.texture_in(made.get("Icon"))
	if icon:
		icon.texture = K.icon(sd.get("icon"))
		icon.self_modulate = Color.WHITE if unlocked else Color.BLACK
	var bg: Control = made.get("BackgroundTexture (1)")
	if bg:
		bg.visible = unlocked
	var lb: Control = made.get("BackgroundLocked (2)")
	if lb:
		lb.visible = not unlocked
	if t.alert:
		(t.alert as Control).visible = str(sd.get("eShopItem", "")) in (Progress.progression.get("newShopItems", []) as Array)
	var levels: Control = made.get("Levels")
	if levels:
		_fill_pips(levels, sd, unlocked)


## De bolletjes (GridLayoutGroup, midden): n = GetMaxLevel, rijen van 10, gevuld tot het niveau [B]/[M].
## Alleen opnieuw bouwen als (vrij, max, niveau) veranderde: open() ververst alle vakjes, en Silver alleen heeft al
## 20 bolletjes van elk 2 nodes die anders bij elk openen weg en opnieuw komen. Zelfde beeld.
func _fill_pips(levels: Control, sd: Dictionary, unlocked: bool) -> void:
	var n := Progress.shop_max_level(sd) if unlocked else 0
	var lvl := Progress.shop_level(str(sd.get("eShopItem", ""))) if unlocked else 0
	var key := Vector3i(int(unlocked), n, lvl)
	if levels.get_meta("pip_key", Vector3i(-1, -1, -1)) == key:
		return
	levels.set_meta("pip_key", key)
	for ch in levels.get_children():
		if ch.has_meta("pip"):
			ch.queue_free()
	if not unlocked or _pip_tpl.is_empty():
		return
	var cols := mini(n, PIP_COLS)
	var rows := ceili(n / float(PIP_COLS))
	var bw := cols * PIP + (cols - 1) * PIP_GAP
	var bh := rows * PIP + (rows - 1) * PIP_GAP
	var x0 := (levels.size.x - bw) * 0.5
	var y0 := (levels.size.y - bh) * 0.5
	for i in n:
		var holder := Control.new()
		holder.set_meta("pip", true)
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		holder.position = Vector2(x0 + (i % PIP_COLS) * (PIP + PIP_GAP), y0 + (i / PIP_COLS) * (PIP + PIP_GAP))
		levels.add_child(holder)
		var nodes: Array = []
		for m in _pip_tpl:
			var d: Dictionary = m.duplicate()
			if d.path == "Image":
				d["path"] = ""
			elif str(d.path).begins_with("Image/"):
				if i >= lvl:
					continue
				d["path"] = str(d.path).trim_prefix("Image/")
			nodes.append(d)
		var made := UNITY_UI.build_template(nodes, holder)
		var r: Control = made.get("")
		if r:
			r.position = Vector2.ZERO


# ---------------------------------------------------------------- footer (ShopFooter + ShopWindow.RefreshPrices)

func _build_footer(locked: Dictionary) -> void:
	var refund := UNITY_UI.load_dump(DUMP_REFUND)
	var holder := Control.new()
	holder.name = "FooterContent"
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fc: Control = _ui.get(W + "/Footer/Footer")
	if fc == null:
		return
	fc.add_child(holder)
	var fn := _node(W + "/Footer/Footer")
	var origin := Vector2(float(fn.get("x", 0)), float(fn.get("y", 0)))
	# vrij: icoon, naam + beschrijving, Buy en Refund (winkel_refresh); dicht: naam + eis (winkel_dicht)
	var free_nodes := _subtree(refund, FOOT, origin, ["NameAndDesc", "BuyContainer", "RefundContainer", "ShopContainer (1)"])
	var free := UNITY_UI.build_template(free_nodes, holder)
	var lock_nodes := _subtree(locked, FOOT, origin, ["NameAndDesc", "ShopContainer (1)"])
	var lock_holder := Control.new()
	lock_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(lock_holder)
	var lockm := UNITY_UI.build_template(lock_nodes.filter(func(n: Dictionary) -> bool:
		return not str(n.path).begins_with("NameAndDesc/RequirementsContainer/")), lock_holder)
	for k in free:
		(free[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for k in lockm:
		(lockm[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	# eis-rij (RequirementPrefab) als sjabloon
	var req_tpl: Array = []
	var check_node := {}
	for n in UNITY_UI.template(locked, "UI", FOOT + "/NameAndDesc/RequirementsContainer/RequirementPrefab", 0):
		req_tpl.append(n)
	var eisen := UNITY_UI.load_dump("unlocks_eisen")
	for n in UNITY_UI.template(eisen, "UI", W.replace("W_Shop", "W_Unlocks") + "/Footer/Footer/RequirementsContainer/RequirementPrefab", 0):
		if n.path == "Checkmark/RawImage":
			check_node = n
	_foot = {"free": free, "free_root": holder, "lock": lockm, "lock_root": lock_holder, "req_tpl": req_tpl,
		"check": check_node, "req_box": lockm.get("NameAndDesc/RequirementsContainer")}
	# Buy en Refund: hun DisabledOverlay (Refund uit de dump, Buy dezelfde vorm) [M]/[A]
	var buy: Control = free.get("BuyContainer/B_Buy")
	var ref: Control = free.get("RefundContainer/B_Refund")
	var ov: Control = free.get("RefundContainer/B_Refund/DisabledOverlay")
	if buy:
		buy.mouse_filter = Control.MOUSE_FILTER_STOP
		_hook_new_button(buy, _on_buy)
		if ov:
			var bov := ov.duplicate() as Control
			bov.name = "DisabledOverlay"
			bov.size = buy.size
			bov.position = Vector2.ZERO
			buy.add_child(bov)
			_foot["buy_overlay"] = bov
	if ref:
		ref.mouse_filter = Control.MOUSE_FILTER_STOP
		_hook_new_button(ref, _on_refund)
		_foot["refund_overlay"] = ov
		if ov:
			ref.move_child(ov, ref.get_child_count() - 1)


## Onderdelen onder `base` met de genoemde kinderen (en hun kinderen), met paden vanaf base en plekken vanaf `origin`.
static func _subtree(dump: Dictionary, base: String, origin: Vector2, keep: Array) -> Array:
	var out: Array = []
	for cv in dump.get("canvases", []):
		if cv.get("name") != "UI":
			continue
		for n in cv.get("nodes", []):
			var p: String = n.path
			if not p.begins_with(base + "/"):
				continue
			var rel := p.substr(base.length() + 1)
			var top := rel.get_slice("/", 0)
			if not top in keep:
				continue
			var m: Dictionary = n.duplicate()
			m["path"] = rel
			m["x"] = float(n.x) - origin.x
			m["y"] = float(n.y) - origin.y
			out.append(m)
	# build_template zet het eerste onderdeel ("") op (0, 0): een lege wortel ervoor
	out.insert(0, {"path": "", "x": 0.0, "y": 0.0, "w": 0.0, "h": 0.0})
	return out


## ShopWindow.OnShopSelect -> ShopFooter.Set + RefreshPrices + Refund zichtbaar als canRefund [B].
func _on_tile_select(i: int) -> void:
	_current = i
	_selected_at = Time.get_ticks_msec() / 1000.0
	SFX.play_lin("Select", 0.5, randf_range(0.97, 1.03), 0.0, 0.06)
	var sd: Dictionary = _tiles[i].sd
	# ShopContainer.OnButtonSelect: uit newShopItems [B]
	var arr: Array = Progress.progression.get("newShopItems", [])
	var nm := str(sd.get("eShopItem", ""))
	if nm in arr:
		arr.erase(nm)
		_refresh_tile(i)
	_refresh_footer()
	_scroll.ensure_visible((_tiles[i].root as Control).position.y, TILE)
	_refresh_arrow()


func _refresh_footer() -> void:
	if _current < 0 or _foot.is_empty():
		return
	var sd: Dictionary = _tiles[_current].sd
	var unlocked := Progress.is_unlocked(sd)
	var free: Dictionary = _foot.free
	var lock: Dictionary = _foot.lock
	(_foot.free_root as Control).visible = true
	(_foot.lock_root as Control).visible = not unlocked
	for k in ["NameAndDesc", "BuyContainer", "RefundContainer", "ShopContainer (1)"]:
		var c: Control = free.get(k)
		if c:
			c.visible = unlocked
	var name := shop_name(sd)
	var desc := shop_description(sd)
	if unlocked:
		_put(free.get("NameAndDesc/T_Name"), name, _text_of(W + "/Footer/Footer/Content/NameAndDesc/T_Name"))
		_put(free.get("NameAndDesc/T_Desc (1)"), desc, _text_of(W + "/Footer/Footer/Content/NameAndDesc/T_Desc (1)"))
		_set_container(free, sd, true)
	else:
		_put(lock.get("NameAndDesc/T_Name"), name, _text_of(W + "/Footer/Footer/Content/NameAndDesc/T_Name"))
		_set_container(lock, sd, false)
		var box: Control = _foot.req_box
		if box:
			for ch in box.get_children():
				ch.queue_free()
			var req := Progress.requirement_of(sd)
			var ach := Progress.achievement_data(req)
			if not ach.is_empty():
				var done := Progress.has_achievement(req)
				var st := str(ach.get("statName", ""))
				var prog: Array = [Progress.stat(st), float(ach.get("targetValue", 0))] if st != "" else []
				build_requirement(box, _foot.req_tpl, _foot.check, done, QUICK_QUESTS.description(ach), prog, box.size.x)
	_refresh_prices()


const QUICK_QUESTS := preload("res://scripts/ui/quick_quests.gd")


## ShopFooter.footerContainer.Set: icoon, vrij/dicht [B].
func _set_container(made: Dictionary, sd: Dictionary, unlocked: bool) -> void:
	var icon := UNITY_UI.texture_in(made.get("ShopContainer (1)/Icon"))
	if icon:
		icon.texture = K.icon(sd.get("icon"))
		icon.self_modulate = Color.WHITE if unlocked else Color.BLACK


## ShopWindow.RefreshPrices [B]: prijs "<sprite name=silver> {0}" (geen N0) of leeg op het hoogste niveau; Refund de
## terugprijs als het kan, anders leeg en donker. Betaalbaar of niet: geen kleur.
func _refresh_prices() -> void:
	if _current < 0 or _foot.is_empty():
		return
	var sd: Dictionary = _tiles[_current].sd
	var free: Dictionary = _foot.free
	var maxed := Progress.shop_is_max_level(sd)
	var td := _text_of(W + "/Footer/Footer/Content/BuyContainer/T_Price")
	var bp: Control = free.get("BuyContainer/T_Price")
	if bp and bp.size.x < 1.0:
		# ContentSizeFitter: het vak is 0 breed en groeit om het midden (dump: x 1210,5, w 0) [M]
		bp.position.x -= 100.0
		bp.size.x = 200.0
	_remake_text(bp, td, "" if maxed else "<sprite name=silver> %d" % Progress.shop_price(sd))
	var bov: Control = _foot.get("buy_overlay")
	if bov:
		bov.visible = maxed
	var can_ref := Progress.shop_can_refund(sd)
	var rp: Control = free.get("RefundContainer/T_Price")
	_remake_text(rp, td, "<sprite name=silver> %d" % Progress.shop_refund_price(sd) if can_ref else "")
	var rov: Control = _foot.get("refund_overlay")
	if rov:
		rov.visible = not can_ref
	var rc: Control = free.get("RefundContainer")
	if rc:
		rc.visible = Progress.is_unlocked(sd) and bool(sd.get("canRefund", true))   # btnRefund.SetActive(data.canRefund) [B]


## Naam en beschrijving met de lokalisatie-sleutels ({weapon} -> Weapon) [B] ShopItemData.GetName/GetDescription.
static func shop_name(sd: Dictionary) -> String:
	var s := str(sd.get("localizedName", sd.get("m_Name", "")))
	for k in sd.get("serializedLocalizationKeysName", []):
		s = s.replace("{%s}" % k.get("key", ""), str(k.get("localizedValue", "")))
	return s


static func shop_description(sd: Dictionary) -> String:
	var s := str(sd.get("localizedDescription", ""))
	for k in sd.get("serializedLocalizationKeys", []):
		s = s.replace("{%s}" % k.get("key", ""), str(k.get("localizedValue", "")))
	return s


func _refresh_all() -> void:
	for i in _tiles.size():
		_refresh_tile(i)
	_refresh_footer()


# ---------------------------------------------------------------- knoppen

## ShopWindow.OnShopClicked [B]: alleen als het vrij is en 0,15 s na het kiezen; niet op het hoogste niveau -> Buy,
## anders Refund als dat kan.
func _on_tile_click(i: int) -> void:
	if i != _current:
		_on_tile_select(i)
		return
	if Time.get_ticks_msec() / 1000.0 - _selected_at < CLICK_GUARD:
		return
	var sd: Dictionary = _tiles[i].sd
	if not Progress.is_unlocked(sd):
		return
	SFX.play_lin("Enter5", 0.75, randf_range(0.98, 1.02), 0.0, 0.06)
	var free: Dictionary = _foot.get("free", {})
	if not Progress.shop_is_max_level(sd):
		var b: Control = free.get("BuyContainer/B_Buy")
		if b:
			b.grab_focus()
	elif Progress.shop_can_refund(sd):
		var r: Control = free.get("RefundContainer/B_Refund")
		if r:
			r.grab_focus()


## ShopWindow.Buy [B].
func _on_buy() -> void:
	if _current < 0:
		return
	var sd: Dictionary = _tiles[_current].sd
	var b: Control = (_foot.free as Dictionary).get("BuyContainer/B_Buy")
	SFX.play_lin("Enter5", 0.75, randf_range(0.98, 1.02), 0.0, 0.06)
	if Progress.shop_is_max_level(sd):
		popup_text(Data.text("PopupText/SHOP_ITEM_MAX_LEVEL", "Max Level"), b)
		return
	if not Progress.shop_can_buy(sd):
		popup_text(Data.text("PopupText/CANT_AFFORD_SILVER", "Not enough silver"), b)
		return
	if Progress.purchase_shop_item(sd):
		SFX.play_lin("ItemPurchased", 1.0, randf_range(0.97, 1.03))
		pop_cash()
		_refresh_all()


## ShopWindow.Refund [B].
func _on_refund() -> void:
	if _current < 0:
		return
	var sd: Dictionary = _tiles[_current].sd
	var r: Control = (_foot.free as Dictionary).get("RefundContainer/B_Refund")
	SFX.play_lin("Enter5", 0.75, randf_range(0.98, 1.02), 0.0, 0.06)
	if not Progress.shop_can_refund(sd):
		popup_text(Data.text("PopupText/SHOP_CANT_REFUND", "Can't refund"), r)
		return
	if Progress.refund_shop_item(sd):
		SFX.play_lin("ItemPurchased", 1.0, randf_range(0.97, 1.03))
		pop_cash()
		_refresh_all()


# ---------------------------------------------------------------- openen

## Window.OnEnable -> DelayedButtonFocus: de eerste keer het eerste vakje, daarna het laatst gekozen [B].
## ShopWindow.Start (eerste keer): hasVisitedShop = true [B].
func open() -> void:
	super.open()
	(Progress.progression["menuMeta"] as Dictionary)["hasVisitedShop"] = true
	_refresh_all()
	var i := _current if _current >= 0 else 0
	if i < _tiles.size() and _tiles[i].btn:
		(_tiles[i].btn as Control).grab_focus.call_deferred()


## Voor testen en de meter.
func tile_count() -> int:
	return _tiles.size()


func select_tile(i: int) -> void:
	if i >= 0 and i < _tiles.size() and _tiles[i].btn:
		(_tiles[i].btn as Control).grab_focus()
		_on_tile_select(i)


func press_buy() -> void:
	_on_buy()


func press_refund() -> void:
	_on_refund()


func item_at(i: int) -> Dictionary:
	return _tiles[i].sd if i >= 0 and i < _tiles.size() else {}
