## Headless toets: de tegels van de personage- en kaartkeuze volgen de voortgang van nu.
## Fout die dit vangt (Switch-test 19-10): na "Unlock everything" stonden alle personagetegels nog zwart, omdat
## character_select.gd zijn tegels maar één keer bouwde (in _ready) en open()/refresh_meta() ze nooit ververste.
##  1  leeg profiel: Fox en Sir Oofie wit, de rest zwart; 15 tegels met "??"; 2 dichte kaarttegels (Desert, Graveyard).
##  2  Unlock All aan (de instelling, zoals op de Switch) en Play (_show "char"): 0 zwart, geen "??"; de Fox-tegel is
##     dezelfde knop (alleen veranderde tegels worden opnieuw gebouwd); de focus staat op een tegel van het raster.
##  2m kaartkeuze open: 0 dichte kaarttegels.
##  5  Play zonder wijziging bouwt de tegels niet opnieuw (zelfde knop).
##  3  Unlock All uit en Play: weer 19 zwart, 15 met "??"; kaartkeuze: weer 2 dichte tegels.
##  4a Megachad vrij maar niet gekocht: prijslaag.
##  4b na kopen en Play: geen prijslaag (MyButtonCharacter.OnItemPurchased -> Refresh [B]). Telt niet als eigen bewijs:
##     zonder verversen is de prijslaag er ook niet (dan faalt 4a).
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_char_tiles.gd -- --no-save
## Exit 0 = PASS, 1 = FAIL. "--no-save": Progress/Settings zijn volatile; alleen voor Unlock All gaat Progress.volatile heel
## even uit (zoals test_ui.gd). De map voor het geval dat is user://_test_char_tiles (of --save-dir=<pad>), nooit de echte save.
extends SceneTree

const MENU := "res://scenes/menu/main_menu.tscn"

var _fails := 0
var _menu: Node
var Progress: Variant
var Settings: Variant
var Data: Variant
var UNITY_UI: Variant


func _initialize() -> void:
	Progress = root.get_node("Progress")
	Settings = root.get_node("Settings")
	Data = root.get_node("Data")
	UNITY_UI = load("res://scripts/ui/unity_ui.gd")
	change_scene_to_file(MENU)
	_run.call_deferred()


func _ok(what: String, cond: bool, detail := "") -> void:
	print("[char-tiles] %s %s%s" % ["ok  " if cond else "FAIL", what, "" if detail == "" else "  (" + detail + ")"])
	if not cond:
		_fails += 1


func _frames(n: int) -> void:
	for i in n:
		await process_frame


## {black, white, qq, price} over alle tegels van het raster.
func _tiles() -> Dictionary:
	var cs: Control = _menu.get("_screen_char")
	var black := 0
	var white := 0
	var qq := 0
	var price := 0
	for cd in cs.get("_chars"):
		var b: Control = (cs.get("_cards") as Dictionary).get(str(cd.get("m_Name", "")))
		var icon: TextureRect = UNITY_UI.call("texture_in", b.get_meta("img", null))
		if icon.modulate.r < 0.01 and icon.modulate.g < 0.01 and icon.modulate.b < 0.01:
			black += 1
		else:
			white += 1
		for l in b.find_children("*", "Label", true, false):
			if (l as Label).text == "??":
				qq += 1
		for l in b.find_children("*", "RichTextLabel", true, false):
			if (l as RichTextLabel).get_parsed_text().strip_edges() == "??":
				qq += 1
		for cr in b.find_children("*", "ColorRect", true, false):
			var c: Color = (cr as ColorRect).color
			if c.b > 0.4 and c.g < 0.3 and c.a > 0.9 and (cr as Control).size.x > 100.0:
				price += 1
	return {"black": black, "white": white, "qq": qq, "price": price}


## Aantal dichte kaarttegels ("??" of "Unlock requirement") in de kaartkeuze, en of elke tegel nog in de boom hangt.
func _map_locked() -> int:
	var ms: Control = _menu.get("_screen_map")
	var locked := 0
	for m in ms.get("_maps"):
		var b: Control = (ms.get("_map_buttons") as Dictionary).get(str(m.get("m_Name", "")))
		if b == null or not b.is_inside_tree():
			return -1
		var dicht := false
		for l in b.find_children("*", "Label", true, false):
			var t := (l as Label).text.strip_edges()
			dicht = dicht or t == "??" or t.begins_with("Unlock requirement")
		for l in b.find_children("*", "RichTextLabel", true, false):
			var t := (l as RichTextLabel).get_parsed_text().strip_edges()
			dicht = dicht or t == "??" or t.begins_with("Unlock requirement")
		if dicht:
			locked += 1
	return locked


func _play() -> void:
	_menu.call("_show", "char")          # = op PLAY drukken
	await _frames(3)
	_menu.call("_show", "main")
	await _frames(2)
	_menu.call("_show", "char")
	await _frames(3)


func _show_map() -> void:
	_menu.call("_show", "map")
	await _frames(3)
	_menu.call("_show", "main")
	await _frames(2)


func _run() -> void:
	for i in 900:
		await process_frame
		var f := root.gui_get_focus_owner()
		if f and str(f.name) == "B_Play":
			_menu = current_scene
			break
	if _menu == null:
		_ok("hoofdmenu gaf B_Play de focus", false)
		quit(1)
		return
	await _frames(5)
	# veiligheid: ook als Progress/Settings hieronder heel even niet-volatile zijn, raakt niets de echte save
	var tmp := "user://_test_char_tiles"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--save-dir="):
			tmp = a.substr(11)
	Progress.save_dir = tmp
	Settings.config_path = tmp.path_join("config.json")
	# 1
	var t1 := _tiles()
	_ok("1 leeg profiel: 19 zwart, 2 wit, 15 met ??", t1.black == 19 and t1.white == 2 and t1.qq == 15, str(t1))
	var m1 := _map_locked()
	_ok("1m leeg profiel: 2 dichte kaarttegels", m1 == 2, str(m1))
	# 2
	var fox0: Control = (_menu.get("_screen_char").get("_cards") as Dictionary).get("Fox")
	Progress.volatile = false
	Settings.set_value("unlock_all", 1)
	await _play()
	var t2 := _tiles()
	_ok("2 Unlock All aan + Play: 0 zwart, 0 met ??", t2.black == 0 and t2.qq == 0 and t2.white == 21, str(t2))
	var fox1: Control = (_menu.get("_screen_char").get("_cards") as Dictionary).get("Fox")
	_ok("2b de Fox-tegel (niets veranderd) is niet opnieuw gebouwd", fox0 == fox1)
	var fo := root.gui_get_focus_owner()
	var cards: Dictionary = _menu.get("_screen_char").get("_cards")
	_ok("2c de focus staat op een tegel van het raster", fo != null and fo in cards.values() and fo.is_inside_tree(),
		str(fo.get_path()) if fo else "geen focus")
	await _show_map()
	var m2 := _map_locked()
	_ok("2m kaartkeuze na Unlock All: 0 dichte tegels", m2 == 0, str(m2))
	# 5 (zonder wijziging geen herbouw)
	var fox_before: Control = (_menu.get("_screen_char").get("_cards") as Dictionary).get("Fox")
	var mega_before: Control = (_menu.get("_screen_char").get("_cards") as Dictionary).get("Megachad")
	await _play()
	var fox_after: Control = (_menu.get("_screen_char").get("_cards") as Dictionary).get("Fox")
	var mega_after: Control = (_menu.get("_screen_char").get("_cards") as Dictionary).get("Megachad")
	_ok("5 Play zonder wijziging bouwt de tegels niet opnieuw", fox_before == fox_after and mega_before == mega_after)
	# 3
	Settings.set_value("unlock_all", 0)
	await _play()
	var t3 := _tiles()
	_ok("3 Unlock All uit + Play: weer 19 zwart, 15 met ??", t3.black == 19 and t3.qq == 15, str(t3))
	await _show_map()
	var m3 := _map_locked()
	_ok("3m kaartkeuze na Unlock All uit: weer 2 dichte tegels", m3 == 2, str(m3))
	Progress.volatile = true
	# 4
	var p: Dictionary = Progress.progression
	(p["achievements"] as Array).append_array(["a_aura", "a_megachad"])
	(p["purchases"] as Array).append("Aura")
	p["silver"] = 500
	await _play()
	var t4a := _tiles()
	_ok("4a Megachad vrij maar niet gekocht: prijslaag", t4a.price == 1, str(t4a))
	var bought: bool = Progress.purchase_unlockable(Data.so("CharacterData", "Megachad"))
	await _play()
	var t4b := _tiles()
	_ok("4b gekocht (%s) en Play: geen prijslaag meer" % bought, bought and t4b.price == 0, str(t4b))
	Progress.volatile = true
	print("[char-tiles] %s" % ("PASS (0 failed)" if _fails == 0 else "FAIL (%d failed)" % _fails))
	quit(0 if _fails == 0 else 1)
