## Headless toets voor de Switch-meldingen 3.4 en 3.5 (18-10-2026): na het kopen van een unlockable (XP Tome) en OK op
## de koop-popup (ItemPurchasedUI) had niets meer de focus en deed de D-pad niets, tot een tik op het scherm.
## Alles via Input.parse_input_event, zoals de Switch-lader.
##  1  kopen + OK: de focus staat daarna op het gekochte vakje (savedBtn, unlocks_window.gd _on_purchased_closed) en
##     de D-pad beweegt hem weer.
##  2  popup open: D-pad omhoog/omlaag laat de focus op Confirm (het venster eronder staat uit, item_purchased_ui.gd).
##  3  vangnet (pad_ui_actions.gd): popup weg zonder closed-signaal, dus niets heeft de focus; na 0,5 s zet een D-pad-
##     druk de focus op het laatst gekozen zichtbare vakje, en de volgende druk beweegt hem.
##  4  hoofdmenu, focus weg: na 0,5 s geeft de D-pad PLAY terug (1.8 blijft heel).
##  5  Unlocks dicht met B (Progress.unlock_all = true, zodat B_Unlocks zichtbaar is): de focus op B_Unlocks.
##  6  echte run (Run.start_new_run, de UI hangt dan onder Stage, een Node3D): pauzemenu open, focus weg, na 0,5 s
##     geeft de D-pad de focus terug (laatst gekozen knop) en de volgende druk beweegt hem.
##  7  zelfde run, game over: focus weg op het "you ded"-scherm, de D-pad geeft CONFIRM terug.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_pad_popup_focus.gd -- --no-save
## Exit 0 = PASS, 1 = FAIL. "--no-save": Progress en Settings schrijven niets weg.
extends SceneTree

const MENU := "res://scenes/menu/main_menu.tscn"
const MAIN := "Tabs/Menu/Content/Main"

var _fails := 0


func _initialize() -> void:
	change_scene_to_file(MENU)
	_run.call_deferred()


func _run() -> void:
	var menu: Node = null
	for i in 600:
		await process_frame
		var f := root.gui_get_focus_owner()
		if f and str(f.name) == "B_Play":
			menu = current_scene
			break
	if menu == null:
		_check(false, "hoofdmenu gaf B_Play nooit de focus")
		_end()
		return
	# 4. hoofdmenu, focus weg -> D-pad -> PLAY
	await _secs(0.6)
	root.gui_release_focus()
	await _secs(0.7)
	await _press(JOY_BUTTON_DPAD_DOWN)
	_check(_name() == "B_Play", "4 hoofdmenu, focus weg: D-pad -> %s (moet B_Play)" % _name())

	# leeg profiel: XP Tome vrijspelen (prestatie a_xpTome) en genoeg silver; unlock_all blijft uit (dan is alles al
	# gekocht en is er niets te kopen)
	var prog: Node = root.get_node("/root/Progress")
	(prog.progression["achievements"] as Array).append("a_xpTome")
	prog.progression["silver"] = 1000
	menu.call("_show", "unlocks")
	await _frames(5)
	var win: Control = menu.get("_screen_unlocks")
	win.call("select_tab", 2, false)                # Tomes
	await _frames(3)
	var cards: Array = win.call("cards")
	var idx := -1
	for i in cards.size():
		if str((cards[i].u as Dictionary).get("m_Name", "")) == "TomeXP":
			idx = i
	if idx < 0:
		_check(false, "geen vakje TomeXP")
		_end()
		return
	var card: Control = cards[idx].btn
	card.grab_focus()                               # zoals de D-pad erheen gaat
	await _secs(0.3)
	await _press(JOY_BUTTON_A)                      # A op het vakje -> Buy
	await _press(JOY_BUTTON_A)                      # A op Buy -> kopen + popup
	var popup: Control = win.call("purchased_popup")
	_check(bool(prog.call("is_purchased", cards[idx].u)) and popup.visible, "XP Tome gekocht, popup open")
	await _secs(0.8)                                # 0,1 s + openDelay 0,4 s: Confirm krijgt de focus
	var confirm := root.gui_get_focus_owner()
	_check(confirm != null and popup.is_ancestor_of(confirm), "popup: Confirm heeft de focus (%s)" % _path(confirm))

	# 2. richtingen in de popup
	await _press(JOY_BUTTON_DPAD_UP)
	var a1 := root.gui_get_focus_owner()
	await _press(JOY_BUTTON_DPAD_DOWN)
	var a2 := root.gui_get_focus_owner()
	_check(a1 == confirm and a2 == confirm, "2 D-pad in de popup: omhoog -> %s, omlaag -> %s (moet Confirm blijven)" % [
		_path(a1), _path(a2)])
	if confirm and root.gui_get_focus_owner() != confirm:
		confirm.grab_focus()

	# 1. OK -> de focus op het gekochte vakje, de D-pad beweegt weer
	await _press(JOY_BUTTON_A)
	await _frames(3)
	var after := root.gui_get_focus_owner()
	_check(not popup.visible and after == card, "1 na OK: popup dicht, focus %s (moet het vakje XP Tome %s)" % [
		_path(after), _path(card)])
	await _secs(0.7)                                # langer dan NO_FOCUS_WAIT
	var moved := false
	for b in [JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_DOWN]:
		await _press(b)
		var f := root.gui_get_focus_owner()
		if f != null and f != card and f.is_visible_in_tree():
			moved = true
			break
	_check(moved, "1 daarna beweegt de D-pad de focus (%s)" % _path(root.gui_get_focus_owner()))

	# 3. vangnet: popup weg ZONDER closed-signaal
	card.grab_focus()
	await _secs(0.2)
	popup.call("show_item", cards[idx].u, "Tome")
	await _secs(0.8)
	var c2 := root.gui_get_focus_owner()
	_check(c2 != null and popup.is_ancestor_of(c2), "3 popup opnieuw open, Confirm heeft de focus (%s)" % _path(c2))
	popup.visible = false
	await _frames(2)
	var lost := root.gui_get_focus_owner() == null
	await _secs(0.7)
	await _press(JOY_BUTTON_DPAD_LEFT)
	var got := root.gui_get_focus_owner()
	_check(lost and got == card, "3 vangnet: focus weg %s, D-pad -> %s (moet het vakje XP Tome)" % [lost, _path(got)])
	await _press(JOY_BUTTON_DPAD_LEFT)
	var g2 := root.gui_get_focus_owner()
	_check(g2 != null and g2 != card, "3 daarna beweegt D-pad links: %s" % _path(g2))

	# 5. Unlocks dicht met B -> de focus op B_Unlocks
	prog.set("unlock_all", true)
	await _press(JOY_BUTTON_B)
	await _frames(4)
	_check(not win.visible and _name() == "B_Unlocks", "5 Unlocks dicht met B: focus %s (moet B_Unlocks)" % _name())
	await _run_case()
	_end()


## 6 en 7: het vangnet in een echte run. Daar vindt top_focusable niets (de UI hangt onder Stage, een Node3D), dus moet
## de geschiedenis het doen, zoals _last_focus voor 3.4/3.5.
func _run_case() -> void:
	var run: Node = root.get_node("/root/Run")
	var mt: Node = root.get_node("/root/MyTime")
	run.call("start_new_run", "Fox", "MapForest", 0, "")
	var t_end := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < t_end and not (run.get("stage") != null and bool(mt.get("timers_running"))):
		await process_frame
	var ui: Node = get_first_node_in_group("ui_root")
	if ui == null or not bool(mt.get("timers_running")):
		_check(false, "6 run niet gestart (stage %s, ui %s)" % [run.get("stage"), ui])
		return
	await _secs(1.0)
	ui.call("toggle_pause_menu")
	await _secs(1.0)
	var first := root.gui_get_focus_owner()
	var pause_menu: Control = ui.get("pause_menu")
	_check(first != null and pause_menu.is_ancestor_of(first), "6 run: pauzemenu open, focus %s" % _path(first))
	root.gui_release_focus()
	await _secs(0.7)
	await _press(JOY_BUTTON_DPAD_DOWN)
	var back := root.gui_get_focus_owner()
	_check(first != null and back == first, "6 run: pauze, focus weg, D-pad -> %s (moet %s)" % [_path(back), _path(first)])
	await _press(JOY_BUTTON_DPAD_DOWN)
	var next := root.gui_get_focus_owner()
	_check(next != null and next != back and pause_menu.is_ancestor_of(next),
			"6 run: daarna D-pad omlaag -> %s" % _path(next))
	ui.call("resume_from_pause")
	await _secs(0.5)
	# 7. game over: wacht tot CONFIRM van "you ded" de focus heeft
	root.get_node("/root/Events").emit_signal("game_over", false)
	var death: Control = ui.get("death")
	var confirm: Control = null
	t_end = Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < t_end:
		await process_frame
		var c: Control = death.get("_confirm")
		if c and c.is_visible_in_tree() and c.has_focus():
			confirm = c
			break
	_check(confirm != null, "7 run: game over, CONFIRM heeft de focus (%s)" % _path(root.gui_get_focus_owner()))
	if confirm == null:
		return
	await _secs(0.6)
	root.gui_release_focus()
	await _secs(0.7)
	await _press(JOY_BUTTON_DPAD_DOWN)
	var got := root.gui_get_focus_owner()
	_check(got == confirm, "7 run: you ded, focus weg, D-pad -> %s (moet CONFIRM %s)" % [_path(got), _path(confirm)])


func _end() -> void:
	print("[pad-popup] %s (%d failed)" % ["PASS" if _fails == 0 else "FAIL", _fails])
	quit(0 if _fails == 0 else 1)


func _check(ok: bool, msg: String) -> void:
	if not ok:
		_fails += 1
	print("[pad-popup] %s %s" % ["ok  " if ok else "FAIL", msg])


func _name() -> String:
	var f := root.gui_get_focus_owner()
	return str(f.name) if f else ""


func _path(c: Control) -> String:
	if c == null:
		return "<niets>"
	var parts := str(c.get_path()).split("/")
	return "/".join(parts.slice(maxi(parts.size() - 3, 0)))


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _secs(t: float) -> void:
	await create_timer(t, true, false, true).timeout


func _press(b: JoyButton) -> void:
	for pressed in [true, false]:
		var ev := InputEventJoypadButton.new()
		ev.device = 0
		ev.button_index = b
		ev.pressed = pressed
		ev.pressure = 1.0 if pressed else 0.0
		Input.parse_input_event(ev)
		await _frames(2)
