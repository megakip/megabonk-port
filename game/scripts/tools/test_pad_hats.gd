## Hoed kiezen en de tooltip bij een skin in de personagekeuze (Switch-test 4, punt k en c), headless:
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_pad_hats.gd -- --no-save --unlock-all
## Wat het controleert (HatSelection, HatSelectionPopupWindow, MyButtonHat, SkinContainer [B]):
##  - met Unlock everything: het paneel W_Hats staat er, de lijst = "geen hoed" + 22 hoeden in de volgorde van
##    HatData.CompareTo; CONFIRM omlaag = B_Hat, B_Hat omhoog = CONFIRM, links = de tegel;
##  - A op B_Hat: het venster, de selectie op de gekozen hoed; D-pad = voorvertoning op het menumodel (de voorkeur blijft);
##    B = dicht, de hoed van het model terug, de selectie op B_Hat; A op een hoed = gekozen (Settings, model, tekst op
##    B_Hat), het venster dicht; LB/RB in het venster bladeren niet door de skins;
##  - muis: erop = voorvertoning, eraf = terug; klikken kiest; een klik buiten het venster sluit; touch op B_Hat opent;
##  - een ander personage: zijn eigen hoed; verlaten bewaart de voorkeur een keer;
##  - zonder gekochte hoed: geen paneel, CONFIRM omlaag blijft staan;
##  - tooltip bij een skin: de naam, op slot de eis; weg bij het verlaten van de skin.
## Exitcode 0 = PASS.
extends SceneTree

const MENU := "res://scenes/menu/main_menu.tscn"
const MAIN := "Tabs/Menu/Content/Main"

var _fails := 0


func _initialize() -> void:
	change_scene_to_file(MENU)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		_fails += 1
	print("[pad-hats] %s %s" % ["ok  " if ok else "FAIL", msg])


func _run() -> void:
	var menu: Node = null
	for i in 900:
		await process_frame
		var f := root.gui_get_focus_owner()
		if f and str(f.name) == "B_Play":
			menu = current_scene
			break
	if menu == null:
		_check(false, "het hoofdmenu gaf B_Play nooit de focus")
		quit(1)
		return
	var prog: Node = root.get_node("/root/Progress")
	var settings: Node = root.get_node("/root/Settings")
	_check(bool(prog.get("unlock_all")), "Progress.unlock_all aan (-- --unlock-all)")
	settings.call("set_character_hat", "Fox", "", false)
	var knight_e := str((root.get_node("/root/Data").call("so", "CharacterData", "Knight") as Dictionary).get("eCharacter", "Knight"))
	settings.call("set_character_hat", knight_e, "", false)         # Knight = ECharacter SirOofie
	var ui: Dictionary = menu.get("_ui")
	(ui[MAIN + "/Buttons/B_Play"] as Control).grab_focus()
	await _press(JOY_BUTTON_A)
	await _frames(5)
	var cs: Control = menu.get("_screen_char")
	var world: Node = menu.get("_world")
	var cards: Dictionary = cs.get("_cards")
	var hats: Control = cs.get("_hats")
	if hats == null:
		_check(false, "geen HatSelection in de personagekeuze")
		quit(1)
		return
	cs.call("_select", "Fox")
	(cards["Fox"] as Control).grab_focus()
	await _frames(3)

	# ---- lijst en paneel
	var avail: Array = hats.get("available")
	var sorted := true
	for k in range(2, avail.size()):
		if int(hats.call("_compare", avail[k - 1], avail[k])) > 0:
			sorted = false
	_check(bool(hats.call("panel_visible")) and avail.size() == 23 and (avail[0] as Dictionary).is_empty() and sorted,
		"Unlock everything: paneel W_Hats, %d keuzes (geen hoed + 22), gesorteerd zoals HatData.CompareTo" % avail.size())
	var b_hat: Control = hats.get("b_hat")
	_check(_has_text(b_hat, "No Hat"), "B_Hat: \"No Hat\" (geen hoed gekozen)")

	# ---- buren: CONFIRM omlaag = B_Hat, omhoog terug, links = de tegel
	var confirm: Control = cs.get("_confirm")
	confirm.grab_focus()
	await _frames(2)
	await _press(JOY_BUTTON_DPAD_DOWN)
	_check(_focus() == b_hat, "CONFIRM omlaag -> B_Hat (%s)" % _fname())
	await _press(JOY_BUTTON_DPAD_UP)
	_check(_focus() == confirm, "B_Hat omhoog -> CONFIRM (%s)" % _fname())
	await _press(JOY_BUTTON_DPAD_DOWN)
	await _press(JOY_BUTTON_DPAD_LEFT)
	_check(_focus() == cards["Fox"], "B_Hat links -> de tegel (%s)" % _fname())
	b_hat.grab_focus()
	await _frames(2)
	var arrow: Control = cs.get("_arrow")
	_check(arrow != null and arrow.visible and arrow.get_global_rect().encloses(b_hat.get_global_rect()), "selectiepijl om B_Hat")

	# ---- A opent, D-pad = voorvertoning, B = dicht en terug
	await _press(JOY_BUTTON_A)
	var btns: Array = hats.get("hat_buttons")
	_check(bool(hats.call("popup_open")) and btns.size() == 23 and _focus() == btns[0], "A op B_Hat: venster open, selectie op \"geen hoed\" (%s)" % _fname())
	await _press(JOY_BUTTON_DPAD_RIGHT)
	var h1 := str((avail[1] as Dictionary).get("eHat", ""))
	_check(_focus() == btns[1] and _model_hat(world) == h1 and str(settings.call("get_character_hat", "Fox")) == "",
		"rechts: voorvertoning %s op het model (%s), voorkeur blijft leeg" % [h1, _model_hat(world)])
	var sel0 := int(cs.get("_skin_sel"))
	await _press(JOY_BUTTON_RIGHT_SHOULDER)
	_check(int(cs.get("_skin_sel")) == sel0 and bool(hats.call("popup_open")), "RB in het venster: geen andere skin")
	await _press(JOY_BUTTON_B)
	await _frames(2)
	_check(not bool(hats.call("popup_open")) and _focus() == b_hat and _model_hat(world) == "", "B: dicht, geen hoed op het model, selectie op B_Hat (%s)" % _fname())

	# ---- kiezen met A
	await _press(JOY_BUTTON_A)
	await _press(JOY_BUTTON_DPAD_RIGHT)
	await _press(JOY_BUTTON_DPAD_RIGHT)
	var h2: Dictionary = avail[2]
	var e2 := str(h2.get("eHat", ""))
	await _press(JOY_BUTTON_A)
	await _frames(2)
	_check(not bool(hats.call("popup_open")) and str(settings.call("get_character_hat", "Fox")) == e2 and _model_hat(world) == e2
		and _focus() == b_hat and _has_text(b_hat, str(h2.get("localizedName", ""))),
		"A op %s: gekozen (voorkeur, model, B_Hat \"%s\"), venster dicht" % [e2, h2.get("localizedName", "")])
	await _press(JOY_BUTTON_A)
	btns = hats.get("hat_buttons")
	var bg2: Variant = (btns[2] as Control).get_meta("bg", null)
	_check(_focus() == btns[2] and bg2 is TextureRect and (bg2 as TextureRect).self_modulate.is_equal_approx(Color(0.49528301, 0.88862157, 1.0, 0.5019608)),
		"weer open: de selectie op de gekozen hoed, die gemarkeerd")

	# ---- muis: erop, eraf, klikken; klik buiten het venster
	(btns[3] as Control).mouse_entered.emit()
	await _frames(2)
	var e3 := str((avail[3] as Dictionary).get("eHat", ""))
	var on3: bool = _model_hat(world) == e3 and _focus() == btns[3]
	(btns[3] as Control).mouse_exited.emit()
	await _frames(2)
	_check(on3 and _model_hat(world) == e2, "muis op hoed 3: voorvertoning %s; eraf: terug naar %s (%s)" % [e3, e2, _model_hat(world)])
	await _click(btns[0])
	await _frames(2)
	_check(not bool(hats.call("popup_open")) and str(settings.call("get_character_hat", "Fox")) == "" and _model_hat(world) == ""
		and _has_text(b_hat, "No Hat"), "klik op \"geen hoed\": gekozen, venster dicht")
	await _click(b_hat)
	await _frames(2)
	var opened := bool(hats.call("popup_open"))
	_mouse_press(Vector2(1, 1))
	await _frames(2)
	_check(opened and not bool(hats.call("popup_open")) and _model_hat(world) == "", "klik op B_Hat opent; klik buiten het venster sluit")
	await _tap(b_hat)
	await _frames(2)
	var tap_open := bool(hats.call("popup_open"))
	await _press(JOY_BUTTON_B)
	await _frames(2)
	_check(tap_open, "touch op B_Hat opent het venster")

	# ---- ander personage: zijn eigen hoed; terug: weer die van Fox
	settings.call("set_character_hat", "Fox", e2, false)
	cs.call("_select", "Knight")
	await _frames(3)
	var knight_ok := str(hats.get("character")) == knight_e and _has_text(b_hat, "No Hat") and _model_hat(world) == ""
	cs.call("_select", "Fox")
	await _frames(3)
	_check(knight_ok and _has_text(b_hat, str(h2.get("localizedName", ""))) and _model_hat(world) == e2,
		"Knight: geen hoed; terug naar Fox: %s op het model en op B_Hat (Knight %s)" % [e2, knight_ok])

	# ---- tooltip bij een skin (naam); weg bij verlaten
	var sb: Array = cs.get("_skin_btns")
	var skins: Array = cs.get("_skins")
	(sb[1] as Control).grab_focus()
	await _frames(3)
	var tip1 := str(cs.call("tip_text"))
	var tip_node: Control = cs.get("_tip")
	var shown := tip_node != null and tip_node.visible
	var above := tip_node != null and tip_node.get_global_rect().end.y <= (sb[1] as Control).get_global_rect().position.y + 1.0
	(cards["Fox"] as Control).grab_focus()
	await _frames(12)
	_check(tip1 == str((skins[1] as Dictionary).get("localizedName", "")) and shown and above and str(cs.call("tip_text")) == ""
		and not tip_node.visible, "tooltip op skin 1: \"%s\" boven de skin; weg bij de tegel" % tip1)

	# ---- verlaten: de voorkeur een keer bewaard
	var saves0 := int(settings.get("save_count"))
	b_hat.grab_focus()
	await _frames(2)
	await _press(JOY_BUTTON_A)
	btns = hats.get("hat_buttons")
	(btns[4] as Control).grab_focus()
	await _frames(2)
	await _press(JOY_BUTTON_A)
	await _frames(2)
	var e4 := str((avail[4] as Dictionary).get("eHat", ""))
	await _press(JOY_BUTTON_B)               # B_Hat -> de tegel
	var on_tile: bool = _focus() == cards["Fox"]
	await _press(JOY_BUTTON_B)               # tegel -> hoofdmenu
	await _frames(4)
	_check(on_tile and not cs.visible and int(settings.get("save_count")) == saves0 + 1 and str(settings.call("get_character_hat", "Fox")) == e4,
		"B op B_Hat -> tegel, B -> hoofdmenu: voorkeur %s een keer bewaard (%d -> %d)" % [e4, saves0, settings.get("save_count")])

	# ---- zonder gekochte hoed: geen paneel; tooltip bij een skin op slot = de eis
	prog.set("unlock_all", false)
	menu.call("_show", "char")
	await _frames(4)
	cs.call("_select", "Fox", true)
	await _frames(2)
	var hidden := not bool(hats.call("panel_visible"))
	confirm.grab_focus()
	await _frames(2)
	await _press(JOY_BUTTON_DPAD_DOWN)
	_check(hidden and _focus() == confirm, "geen gekochte hoed: geen paneel, CONFIRM omlaag blijft (%s)" % _fname())
	skins = cs.get("_skins")
	sb = cs.get("_skin_btns")
	var locked := -1
	for i in skins.size():
		if not bool(prog.call("is_unlocked", skins[i])):
			locked = i
			break
	if locked >= 0:
		(sb[locked] as Control).grab_focus()
		await _frames(3)
		var quick: GDScript = load("res://scripts/ui/quick_quests.gd")
		var want := str(quick.call("description", prog.call("achievement_data", prog.call("requirement_of", skins[locked]))))
		_check(want != "" and str(cs.call("tip_text")) == want, "tooltip op een skin op slot: de eis \"%s\"" % cs.call("tip_text"))
	else:
		_check(false, "Fox heeft geen skin op slot zonder Unlock everything")
	prog.set("unlock_all", true)
	settings.call("set_character_hat", "Fox", "", false)
	print("[pad-hats] %s (%d failed)" % ["PASS" if _fails == 0 else "FAIL", _fails])
	quit(0 if _fails == 0 else 1)


## De hoed op het menumodel (player_hat.gd: hat = de HatData, mesh zichtbaar); "" = geen.
func _model_hat(world: Node) -> String:
	var m: Node = world.get("_model")
	if m == null:
		return "?"
	var h: Variant = m.get("hat")
	if h == null:
		return ""
	var d: Dictionary = h.get("hat")
	var mesh: Variant = h.get("mesh")
	if d.is_empty() or not (mesh is MeshInstance3D) or not (mesh as MeshInstance3D).visible:
		return ""
	return str(d.get("eHat", ""))


func _focus() -> Control:
	return root.gui_get_focus_owner()


func _fname() -> String:
	var f := root.gui_get_focus_owner()
	return str(f.name) if f else "<geen>"


func _has_text(n: Node, needle: String) -> bool:
	if (n is Label or n is RichTextLabel) and (n as CanvasItem).is_visible_in_tree():
		var t: String = (n as Label).text if n is Label else (n as RichTextLabel).get_parsed_text()
		if needle in t:
			return true
	for c in n.get_children():
		if _has_text(c, needle):
			return true
	return false


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _press(b: JoyButton) -> void:
	_btn(b, true)
	await _frames(2)
	_btn(b, false)
	await _frames(2)


func _btn(b: JoyButton, pressed: bool) -> void:
	var ev := InputEventJoypadButton.new()
	ev.device = 0
	ev.button_index = b
	ev.pressed = pressed
	ev.pressure = 1.0 if pressed else 0.0
	Input.parse_input_event(ev)


## Een muisklik (indrukken en loslaten) als gui_input op `c`, zoals de viewport hem doorgeeft (headless kiest de
## viewport geen onderdeel onder de muis).
func _click(c: Control) -> void:
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.position = c.size * 0.5
		c.gui_input.emit(ev)
		await _frames(1)


## Een muisknop indrukken op viewport-punt `p` (door _input van de vensters).
func _mouse_press(p: Vector2) -> void:
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.position = p
		ev.global_position = p
		Input.parse_input_event(ev)


func _tap(c: Control) -> void:
	var w := root.get_final_transform() * (c.get_global_transform_with_canvas() * (c.size * 0.5))
	for pressed in [true, false]:
		var ev := InputEventScreenTouch.new()
		ev.index = 0
		ev.position = w
		ev.pressed = pressed
		Input.parse_input_event(ev)
		await _frames(2)
