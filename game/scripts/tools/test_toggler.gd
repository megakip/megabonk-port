## Headless toets (Switch-test 4, j; 19-10): items, wapens en tomes aan en uit zetten met het winkel-item Toggler, zoals
## MyAchievements.CanToggleActivation, UnlockContainer.Set/ToggleActivation en MyButtonUnlock.Update [B].
##  1  zonder Toggler (echte save, Toggler 0): niets aan/uit-baar; in Unlocks (Items) geen vinkje.
##  2  Toggler 1: 83 aan/uit-baar (23 wapens, 11 tomes, 49 items), 0 personages, 0 hoeden. Items: het gekochte Battery
##     heeft een zichtbaar vinkje (aan) zonder overlay; een niet gekocht item geen vinkje.
##  3  A (pad) op Battery, 0,05 s na het kiezen: Battery in inactivated, uit IR.pool("Common"), vinkje weg,
##     overlay aan; geen _progression_dirty (zoals het origineel).
##  4  A meteen na het (opnieuw) kiezen: geen wissel (MyButtonUnlock.Update: pas na 0,05 s).
##  5  A nog eens: weer aan en weer in de pool.
##  6  muisklik op het vinkje van een wapen: uit de nieuwe keuzes van de level-up (LevelupHandler.candidates), klik
##     nog eens: terug. Tome met A: niet meer beschikbaar (GetAvailableTomes).
##  7  personages en hoeden: geen vinkje (ook met Unlock everything, dat de Toggler als gekocht telt: dan 83).
##  8  [A] een save met iets in inactivated maar zonder Toggler: dat ding telt weer als aan.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_toggler.gd -- --no-save
## Exit 0 = PASS, 1 = FAIL. "--no-save": er wordt niets geschreven.
extends SceneTree

const MENU := "res://scenes/menu/main_menu.tscn"
const INV := "res://scripts/progression/player_inventory.gd"

var _fails := 0
var P: Variant
var D: Variant
## Klassen pas laden als de autoloads er zijn (bij het compileren van dit script bestaan Data en Progress nog niet)
var IR: GDScript
var WR: GDScript
var WB: GDScript
var TI: GDScript
var LH: GDScript


func _initialize() -> void:
	P = root.get_node("Progress")
	D = root.get_node("Data")
	IR = load("res://scripts/progression/item_registry.gd")
	WR = load("res://scripts/combat/weapon_registry.gd")
	WB = load("res://scripts/combat/weapon_base.gd")
	TI = load("res://scripts/progression/tome_inventory.gd")
	LH = load("res://scripts/progression/levelup_handler.gd")
	change_scene_to_file(MENU)
	_run.call_deferred()


func _ok(what: String, cond: bool, detail := "") -> void:
	print("[toggler] %s %s%s" % ["ok  " if cond else "FAIL", what, "" if detail == "" else "  (" + detail + ")"])
	if not cond:
		_fails += 1


func _frames(n: int) -> void:
	for i in n:
		await process_frame


## Echte tijd (geen timer): de eerste keer kiezen bouwt de footer en duurt lang; een timer telt dat beeld al mee.
func _secs(t: float) -> void:
	var until := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < until:
		await process_frame


func _press_a() -> void:
	for pressed in [true, false]:
		var ev := InputEventJoypadButton.new()
		ev.device = 0
		ev.button_index = JOY_BUTTON_A
		ev.pressed = pressed
		ev.pressure = 1.0 if pressed else 0.0
		Input.parse_input_event(ev)
		await _frames(2)


func _toggleable(so: Dictionary) -> bool:
	return (P.price_of(so) >= 1 and P.requirement_of(so) != "") or bool(so.get("canAlwaysToggle", false))


## Gekocht en vrijgespeeld in de echte save (prestatie + aankoop).
func _own(so: Dictionary) -> void:
	var req: String = P.requirement_of(so)
	if req != "" and not req in (P.progression["achievements"] as Array):
		(P.progression["achievements"] as Array).append(req)
	(P.progression["purchases"] as Array).append(P.internal_name(so))


func _card(uw: Control, m_name: String) -> int:
	var cards: Array = uw.call("cards")
	for i in cards.size():
		if str((cards[i].u as Dictionary).get("m_Name", "")) == m_name:
			return i
	return -1


## [zichtbaar vinkje, zichtbaar ToggleIcon, zichtbare overlay] van vakje i.
func _vis(uw: Control, i: int) -> Array:
	var made: Dictionary = (uw.call("cards") as Array)[i].made
	var t: Control = made.get("ActivationToggle")
	var ic: Control = made.get("ActivationToggle/ToggleIcon")
	var ov: Control = made.get("UnactivatedOverlay")
	return [t != null and t.is_visible_in_tree(), ic != null and ic.is_visible_in_tree(), ov != null and ov.is_visible_in_tree()]


func _visible_toggles(uw: Control) -> int:
	var n := 0
	for c in uw.call("cards"):
		var t: Control = (c.made as Dictionary).get("ActivationToggle")
		if t != null and t.is_visible_in_tree():
			n += 1
	return n


func _new_weapons() -> Array:
	var inv: Node = (load(INV) as GDScript).new()
	var h: RefCounted = LH.new(inv)
	var out: Array = []
	for o in (h.call("candidates") as Dictionary)["new"]:
		if o.kind == "weapon":
			out.append(o.id)
	inv.free()
	return out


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
	P.reset()
	var battery: Dictionary = IR.data_for("Battery")
	var weapon := ""
	for wid in WR.implemented():
		var wd: Dictionary = WB.data_for(wid)
		if bool(wd.get("isEnabled", true)) and _toggleable(wd) and not bool(wd.get("canAlwaysToggle", false)):
			weapon = wid
			break
	var tome := ""
	var tdata: Dictionary = TI.all_data()
	for tid in tdata:
		var td: Dictionary = tdata[tid]
		if bool(td.get("isEnabled", true)) and _toggleable(td) and not bool(td.get("canAlwaysToggle", false)):
			tome = tid
			break
	_ok("testkeuze: Battery, een wapen en een tome die aan/uit kunnen", not battery.is_empty() and _toggleable(battery)
		and weapon != "" and tome != "", "%s / %s" % [weapon, tome])
	_own(battery)
	_own(WB.data_for(weapon))
	_own(tdata[tome])
	# 1 zonder Toggler
	var none := 0
	for cls in ["WeaponData", "TomeData", "ItemData", "CharacterData", "HatData"]:
		for so in D.all(cls):
			if P.can_toggle_activation(so):
				none += 1
	menu.call("_show", "unlocks")
	await _frames(3)
	var uw: Control = menu.get("_screen_unlocks")
	uw.call("select_tab", 3, false)                  # Items
	await _frames(2)
	_ok("1 zonder Toggler: 0 aan/uit-baar, geen vinkje in Items", none == 0 and _visible_toggles(uw) == 0,
		"%d, vinkjes %d" % [none, _visible_toggles(uw)])
	# 2 Toggler gekocht (echte save)
	(P.progression["shopItems"] as Dictionary)["Toggler"] = 1
	var per := {}
	var total := 0
	for cls in ["WeaponData", "TomeData", "ItemData", "CharacterData", "HatData"]:
		per[cls] = 0
		for so in D.all(cls):
			if bool(so.get("isEnabled", true)) and P.can_toggle_activation(so):
				per[cls] += 1
				total += 1
	_ok("2 Toggler: 83 aan/uit-baar (23 wapens, 11 tomes, 49 items), 0 personages, 0 hoeden", total == 83
		and per["WeaponData"] == 23 and per["TomeData"] == 11 and per["ItemData"] == 49 and per["CharacterData"] == 0
		and per["HatData"] == 0, str(per))
	uw.call("select_tab", 3, false)
	await _frames(2)
	var bi := _card(uw, str(battery.get("m_Name", "")))
	var v2 := _vis(uw, bi)
	_ok("2 Items: Battery vinkje aan, geen overlay; alleen gekochte vakjes hebben een vinkje", bi >= 0 and v2 == [true, true, false]
		and _visible_toggles(uw) == 1, "%s, vinkjes %d" % [v2, _visible_toggles(uw)])
	# 3 A op Battery
	var pool0: Array = IR.pool(str(battery.get("rarity", "Common")))
	uw.call("select_card", bi)
	await _secs(0.2)
	P.set("_progression_dirty", false)
	await _press_a()
	var pool1: Array = IR.pool(str(battery.get("rarity", "Common")))
	var v3 := _vis(uw, bi)
	_ok("3 A op Battery: uit (inactivated), uit de pool, vinkje weg, overlay aan", "Battery" in (P.progression["inactivated"] as Array)
		and "Battery" in pool0 and not "Battery" in pool1 and pool1.size() == pool0.size() - 1 and v3 == [true, false, true],
		"pool %d -> %d, %s" % [pool0.size(), pool1.size(), v3])
	_ok("3 geen _progression_dirty (het origineel zet hasUnsavedChanges niet)", not bool(P.get("_progression_dirty")))
	# 4 A meteen na het kiezen (zelfde beeld, rechtstreeks naar het vakje): geen wissel
	uw.call("select_card", bi)
	var acc := InputEventJoypadButton.new()
	acc.button_index = JOY_BUTTON_A
	acc.pressed = true
	((uw.call("cards") as Array)[bi].btn as Control).gui_input.emit(acc)
	await _frames(1)
	_ok("4 A binnen 0,05 s na het kiezen: geen wissel", "Battery" in (P.progression["inactivated"] as Array))
	# 5 nog eens
	await _secs(0.2)
	await _press_a()
	_ok("5 A nog eens: weer aan en in de pool", not "Battery" in (P.progression["inactivated"] as Array)
		and "Battery" in IR.pool(str(battery.get("rarity", "Common"))) and _vis(uw, bi) == [true, true, false])
	# 6 wapen met de muis, tome met A
	uw.call("select_tab", 1, false)
	await _frames(2)
	var wd2: Dictionary = WB.data_for(weapon)
	var wi := _card(uw, str(wd2.get("m_Name", "")))
	var tog: Control = ((uw.call("cards") as Array)[wi].made as Dictionary).get("ActivationToggle") if wi >= 0 else null
	var before := _new_weapons()
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = false
	if tog:
		tog.gui_input.emit(click)
	await _frames(1)
	var after := _new_weapons()
	_ok("6 klik op het vinkje van %s: uit de level-up-keuzes" % weapon, tog != null and weapon in before and not weapon in after
		and not P.is_available(wd2), "voor %d, na %d" % [before.size(), after.size()])
	if tog:
		tog.gui_input.emit(click)
	await _frames(1)
	_ok("6 nog een klik: terug", weapon in _new_weapons() and P.is_available(wd2))
	uw.call("select_tab", 2, false)
	await _frames(2)
	var ti := _card(uw, str((tdata[tome] as Dictionary).get("m_Name", "")))
	uw.call("select_card", ti)
	await _secs(0.2)
	await _press_a()
	_ok("6 tome %s met A: niet meer beschikbaar" % tome, ti >= 0 and not P.is_available(tdata[tome]))
	await _secs(0.2)
	await _press_a()
	_ok("6 tome met A terug", P.is_available(tdata[tome]))
	# 7 personages en hoeden, ook met Unlock everything
	P.unlock_all = true
	var ua_total := 0
	for cls in ["WeaponData", "TomeData", "ItemData", "CharacterData", "HatData"]:
		for so in D.all(cls):
			if bool(so.get("isEnabled", true)) and P.can_toggle_activation(so):
				ua_total += 1
	uw.call("select_tab", 0, false)
	await _frames(2)
	var t_char := _visible_toggles(uw)
	uw.call("select_tab", 4, false)
	await _frames(2)
	var t_hat := _visible_toggles(uw)
	uw.call("select_tab", 3, false)
	await _frames(2)
	var t_items := _visible_toggles(uw)
	_ok("7 Unlock everything: 83 aan/uit-baar; personages 0 en hoeden 0 vinkjes, items 49", ua_total == 83 and t_char == 0
		and t_hat == 0 and t_items == 49, "%d, %d/%d/%d" % [ua_total, t_char, t_hat, t_items])
	P.unlock_all = false
	# 8 inactivated zonder Toggler
	(P.progression["inactivated"] as Array).append("Battery")
	(P.progression["shopItems"] as Dictionary)["Toggler"] = 0
	_ok("8 [A] Battery in inactivated, Toggler 0: telt als aan, in de pool", P.is_activated(battery)
		and "Battery" in IR.pool(str(battery.get("rarity", "Common"))))
	uw.call("close")
	_end()


func _end() -> void:
	print("[toggler] %s" % ("PASS (0 failed)" if _fails == 0 else "FAIL (%d failed)" % _fails))
	quit(0 if _fails == 0 else 1)
