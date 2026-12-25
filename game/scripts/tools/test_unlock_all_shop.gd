## Headless toets (Switch-test 4, b en h; 19-10): "Unlock everything" (eigen toevoeging) telt ook de winkel als "alles
## gekocht" en toont veel zilver, als afgeleide waarde: de save verandert niet.
##  1  megakips profiel (silver 48, Skip 1, quests zonder slot-quests), uit: silver 48, Weapons/Tomes max 0, Skip 1, 2+2
##     plekken (player_inventory).
##  2  aan (de instelling, zoals op de Switch): silver() 99.999, shop_level = maxLevel (Weapons 2, Tomes 2, Toggler 1,
##     Silver 20, Refresh/Skip/Banish 6, Boombox 1), shop_max_level Weapons/Tomes 2, nergens Refund, 4+4 plekken; de
##     echte waarden (progression.silver, shopItems) blijven 48 en Skip 1.
##  3  aankoop-pogingen met aan: purchase_shop_item, refund_shop_item, purchase_unlockable, spend_silver; in de winkel Buy
##     -> "Max Level" en Refund -> "Can't refund", in Unlocks geen Buy (alles gekocht): niets verandert.
##  4  progression.json en stats.json byte-gelijk na aan, de pogingen en uit (save_all naar een eigen map).
##  5  uit: silver 48, de oude niveaus, 2+2 plekken.
##  6  zilver uit een run met aan (add_silver 5): de echte save 53 en de stat silver 53, silver() blijft 99.999.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_unlock_all_shop.gd -- --no-save
## Exit 0 = PASS, 1 = FAIL. "--no-save": Progress/Settings volatile; alleen voor Unlock everything gaat Progress.volatile
## even uit (zoals test_char_tiles.gd). De save gaat dan naar user://_test_unlock_all_shop, nooit naar de echte save.
extends SceneTree

const MENU := "res://scenes/menu/main_menu.tscn"
const DIR := "user://_test_unlock_all_shop"
const INV := "res://scripts/progression/player_inventory.gd"
const MAX := {"Refresh": 6, "Skip": 6, "Banish": 6, "Weapons": 2, "Tomes": 2, "Silver": 20, "Boombox": 1, "Toggler": 1}

var _fails := 0
var P: Variant
var S: Variant
var D: Variant


func _initialize() -> void:
	P = root.get_node("Progress")
	S = root.get_node("Settings")
	D = root.get_node("Data")
	change_scene_to_file(MENU)
	_run.call_deferred()


func _ok(what: String, cond: bool, detail := "") -> void:
	print("[unlock-all-shop] %s %s%s" % ["ok  " if cond else "FAIL", what, "" if detail == "" else "  (" + detail + ")"])
	if not cond:
		_fails += 1


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _has_text(n: Node, needle: String) -> bool:
	if (n is Label or n is RichTextLabel) and (n as CanvasItem).is_visible_in_tree():
		var t: String = (n as Label).text if n is Label else (n as RichTextLabel).get_parsed_text()
		if needle in t:
			return true
	for c in n.get_children():
		if _has_text(c, needle):
			return true
	return false


func _slots() -> Vector2i:
	var inv: Node = (load(INV) as GDScript).new()
	var v := Vector2i(int(inv.call("weapon_slots")), int(inv.call("tome_slots")))
	inv.free()
	return v


func _sd(e: String) -> Dictionary:
	for sd in D.all("ShopItemData"):
		if str(sd.get("eShopItem", "")) == e:
			return sd
	return {}


func _bytes() -> Array:
	return [FileAccess.get_file_as_bytes(DIR.path_join("progression.json")),
		FileAccess.get_file_as_bytes(DIR.path_join("stats.json"))]


## megakips Switch-save (19-10) in het klein: 48 zilver, Skip 1, quests zonder de slot-quests en zonder a_toggler.
func _profile() -> void:
	P.reset()
	var p: Dictionary = P.progression
	p["silver"] = 48
	(p["shopItems"] as Dictionary)["Skip"] = 1
	(p["achievements"] as Array).append_array(["a_xpTome", "a_skip", "a_refresh", "a_banish"])
	(p["claimedAchievements"] as Array).append_array(["a_xpTome", "a_skip"])
	P.set_stat("silver", 48.0)


func _run() -> void:
	var menu: Node = null
	for i in 600:
		await process_frame
		if current_scene != null and current_scene.has_method("_show") and root.gui_get_focus_owner() != null:
			menu = current_scene
			break
	if menu == null:
		_ok("hoofdmenu geladen", false)
		_end()
		return
	_profile()
	var weapons := _sd("Weapons")
	var tomes := _sd("Tomes")
	# 1 uit
	var s1 := _slots()
	_ok("1 uit: silver 48, Weapons/Tomes max 0, Skip 1, 2+2 plekken", P.silver() == 48 and P.shop_max_level(weapons) == 0
		and P.shop_max_level(tomes) == 0 and P.shop_level("Skip") == 1 and P.shop_level("Weapons") == 0 and s1 == Vector2i(2, 2),
		"silver %d, max %d/%d, plekken %s" % [P.silver(), P.shop_max_level(weapons), P.shop_max_level(tomes), s1])
	# de vensters één keer openen (hasVisited*), vóór de vergelijkingssave
	menu.call("_show", "shop")
	await _frames(3)
	var sw: Control = menu.get("_screen_shop")
	sw.call("close")
	menu.call("_show", "unlocks")
	await _frames(3)
	var uw: Control = menu.get("_screen_unlocks")
	uw.call("close")
	await _frames(2)
	# vergelijkingssave in een eigen map
	DirAccess.make_dir_recursive_absolute(DIR)
	P.save_dir = DIR
	P.volatile = false
	P.save_all()
	var base := _bytes()
	_ok("vergelijkingssave geschreven", (base[0] as PackedByteArray).size() > 0 and (base[1] as PackedByteArray).size() > 0)
	# 2 aan
	S.set_value("unlock_all", 1)
	await _frames(2)
	var lv_ok := true
	var lv_info := ""
	for e in MAX:
		if P.shop_level(e) != int(MAX[e]):
			lv_ok = false
			lv_info += "%s=%d " % [e, P.shop_level(e)]
	var refund_none := true
	for sd in D.all("ShopItemData"):
		if P.shop_can_refund(sd):
			refund_none = false
	var s2 := _slots()
	_ok("2 aan: silver() 99999, alle winkel-niveaus op max", P.unlock_all and P.silver() == 99999 and lv_ok, lv_info)
	_ok("2 aan: Weapons/Tomes max 2, op max, Toggler gekocht, nergens Refund", P.shop_max_level(weapons) == 2
		and P.shop_max_level(tomes) == 2 and P.shop_is_max_level(weapons) and P.shop_is_max_level(tomes) and refund_none)
	_ok("2 aan: 4+4 plekken in player_inventory", s2 == Vector2i(4, 4), str(s2))
	_ok("2 aan: echte waarden onveranderd (silver 48, Skip 1, Weapons 0)", int(P.progression["silver"]) == 48
		and int((P.progression["shopItems"] as Dictionary)["Skip"]) == 1 and int((P.progression["shopItems"] as Dictionary)["Weapons"]) == 0)
	# 3 aankoop-pogingen
	var calcium: Dictionary = D.so("CharacterData", "Calcium")
	var tries := [P.purchase_shop_item(weapons), P.refund_shop_item(weapons), P.refund_shop_item(_sd("Skip")),
		P.purchase_unlockable(calcium), P.purchase_unlockable(D.so("WeaponData", "WeaponAura"))]
	_ok("3 aan: kopen/terugbetalen/unlockable kopen geven false", not (true in tries), str(tries))
	_ok("3 aan: spend_silver(40) verandert de save niet", P.spend_silver(40) and int(P.progression["silver"]) == 48)
	menu.call("_show", "shop")
	await _frames(3)
	sw = menu.get("_screen_shop")
	var wi := -1
	for i in int(sw.call("tile_count")):
		if str((sw.call("item_at", i) as Dictionary).get("eShopItem", "")) == "Weapons":
			wi = i
	sw.call("select_tile", wi)
	await _frames(2)
	sw.call("press_buy")
	await _frames(3)
	var max_popup: bool = _has_text(sw, "Max Level")
	sw.call("press_refund")
	await _frames(3)
	var no_ref: bool = _has_text(sw, "refund")
	_ok("3 winkel: Weapon Slots Buy -> 'Max Level', Refund -> 'Can't refund'", max_popup and no_ref,
		"max %s, refund %s" % [max_popup, no_ref])
	sw.call("close")
	menu.call("_show", "unlocks")
	await _frames(3)
	uw = menu.get("_screen_unlocks")
	uw.call("select_tab", 0, false)
	await _frames(2)
	var ci := -1
	var cards: Array = uw.call("cards")
	for i in cards.size():
		if str((cards[i].u as Dictionary).get("m_Name", "")) == "Calcium":
			ci = i
	uw.call("select_card", ci)
	await _frames(2)
	var buy_vis: bool = uw.call("buy_visible")
	uw.call("try_buy")
	await _frames(2)
	_ok("3 Unlocks: Calcium gekocht getoond, geen Buy, try_buy doet niets", ci >= 0 and not buy_vis
		and not "Calcium" in (P.progression["purchases"] as Array) and int(P.progression["silver"]) == 48)
	uw.call("close")
	await _frames(2)
	# 4 bytes na aan en de pogingen
	P.save_all()
	var on_b := _bytes()
	_ok("4 aan + pogingen: progression.json en stats.json byte-gelijk", on_b[0] == base[0] and on_b[1] == base[1],
		"progression %d/%d, stats %d/%d" % [(on_b[0] as PackedByteArray).size(), (base[0] as PackedByteArray).size(),
		(on_b[1] as PackedByteArray).size(), (base[1] as PackedByteArray).size()])
	# 5 uit
	S.set_value("unlock_all", 0)
	await _frames(2)
	P.save_all()
	var off_b := _bytes()
	var s5 := _slots()
	_ok("4 uit: byte-gelijk", off_b[0] == base[0] and off_b[1] == base[1])
	_ok("5 uit: silver 48, Skip 1, Weapons 0 (max 0), Toggler 0, 2+2 plekken", not P.unlock_all and P.silver() == 48
		and P.shop_level("Skip") == 1 and P.shop_level("Weapons") == 0 and P.shop_max_level(weapons) == 0
		and P.shop_level("Toggler") == 0 and s5 == Vector2i(2, 2), "plekken %s" % s5)
	# 6 zilver uit een run met aan
	S.set_value("unlock_all", 1)
	P.add_silver(5)
	_ok("6 aan + add_silver(5): echte save 53, stat silver 53, silver() 99999", int(P.progression["silver"]) == 53
		and is_equal_approx(P.stat("silver"), 53.0) and P.silver() == 99999,
		"echt %d, stat %s" % [int(P.progression["silver"]), P.stat("silver")])
	S.set_value("unlock_all", 0)
	_end()


func _end() -> void:
	if P:
		P.volatile = true
		P.unlock_all = false
	for f in ["progression.json", "stats.json", "progression.json.bak", "stats.json.bak"]:
		if FileAccess.file_exists(DIR.path_join(f)):
			DirAccess.remove_absolute(DIR.path_join(f))
	DirAccess.remove_absolute(DIR)
	print("[unlock-all-shop] %s" % ("PASS (0 failed)" if _fails == 0 else "FAIL (%d failed)" % _fails))
	quit(0 if _fails == 0 else 1)
