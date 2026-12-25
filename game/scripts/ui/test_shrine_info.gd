extends Node
## Test van Debug Shrines (shrine_information_ui.gd + scripts/progression/interactables_status.gd) in een echte Forest-
## stage: telt de interactables, zet debug_shrines aan (Settings schrijft niets in een testscène), controleert de rijen,
## de maten van het paneel en dat gebruiken (kist, pot, shrines, Shady Guy, Charge shrine) en een verdwenen pot kloppen.
##   godot --headless --path . res://scenes/ui/test_shrine_info.tscn
## Uitvoer: "TEST OK  ..." / "TEST FAIL ..." en aan het eind "SHRINE INFO TEST: n ok, m fail".

const IStatus := preload("res://scripts/progression/interactables_status.gd")
const UI_SCRIPT := "res://scripts/ui/shrine_information_ui.gd"

var passed := 0
var failed := 0
var ui: Control


func _check(name: String, ok: bool, info := "") -> void:
	print("TEST %s %s %s" % ["OK  " if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not has_meta("runner"):
		# verhuis naar Run (blijft bestaan als de scène wisselt), zoals interact_test.gd
		var runner := Node.new()
		runner.set_script(get_script())
		runner.set_meta("runner", true)
		Run.add_child.call_deferred(runner)
		Run.autotest = true
		Run.start_new_run.call_deferred("Fox", "MapForest", 0)
		return
	_run.call_deferred()


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec, true, false, true).timeout


func _behaviours(cls: String) -> Array:
	var out: Array = []
	for n in Run.stage.find_children("mb_" + cls, "", true, false):
		out.append(n)
	return out


func _first(cls: String) -> Node:
	for n in get_tree().get_nodes_in_group("interactable"):
		if String(n.name) == "mb_" + cls and not bool(n.get("done")):
			return n
	return null


func _status(n: String) -> Array:
	var c: IStatus.Status = IStatus.status(n)
	return [c.used, c.total] if c else [-1, -1]


func _row_text(n: String) -> String:
	for r in ui.rows():
		if r[0] == n:
			return r[1]
	return "?"


func _print_rows(title: String) -> void:
	print("--- %s" % title)
	for r in ui.rows():
		print("  %-16s %-10s %s" % [r[0], r[1], "zichtbaar" if r[2] else "verborgen"])


func _run() -> void:
	while Run.stage == null or Run.stage.get("player") == null:
		await _wait(0.2)
	await _wait(6.0)                    # aankomst-portaal (zoals interact_test.gd)
	var player: Node = Run.stage.player
	var inv: Node = Run.inventory
	# eigen vol-scherm canvas van 1920 x 1080 (zoals de HUD), in de stage
	var cl := CanvasLayer.new()
	cl.layer = 11
	Run.stage.add_child(cl)
	var root := Control.new()
	root.size = Vector2(1920, 1080)
	cl.add_child(root)
	ui = load(UI_SCRIPT).new()
	root.add_child(ui)
	await _wait(0.3)
	_check("paneel uit zonder debug_shrines", not ui.panel.visible)
	_check("rijen gebouwd (5 stappen na de spawns)", ui.rows().size() > 0, str(ui.rows().size()))
	Settings.set_value("debug_shrines", 1)
	_check("paneel aan met debug_shrines 1", ui.panel.visible)
	await _wait(0.1)
	_print_rows("na het laden")
	# volgorde: ordinaal
	var names: Array = ui.rows().map(func(r: Array) -> String: return r[0])
	var sorted := names.duplicate()
	sorted.sort()
	_check("rijen op volgorde (ordinaal)", names == sorted, str(names))
	# totalen tegen de kaart: kisten (isShownInDebug, niet crypt) en potten (niet zilver)
	var chests := _behaviours("InteractableChest").filter(func(b: Node) -> bool:
		return bool(b.settings.get("isShownInDebug", true)) and not bool(b.settings.get("isInCrypt", false)))
	var pots := _behaviours("InteractablePot").filter(func(b: Node) -> bool:
		return not bool(b.settings.get("isSilver", false)) and not bool(b.settings.get("isInCrypt", false)))
	_check("Chests totaal = kisten op de kaart", _status("Chests")[1] == chests.size() and chests.size() > 0,
		"%s vs %d" % [str(_status("Chests")), chests.size()])
	_check("Pots totaal = potten op de kaart", _status("Pots")[1] == pots.size() and pots.size() > 0,
		"%s vs %d" % [str(_status("Pots")), pots.size()])
	for n in ["Charge Shrines", "Greed Shrines", "Magnet Shrines", "Moais", "Boss Curses", "Shady Guy", "Microwaves", "Challenges"]:
		var cnt := 0
		for cls in IStatus.NAMES:
			if IStatus.NAMES[cls] == n:
				cnt = _behaviours(cls).size()
		_check("%s totaal = %d op de kaart" % [n, cnt], _status(n)[1] == cnt, str(_status(n)))
	_check("Charge Shrines > 0", _status("Charge Shrines")[1] > 0, str(_status("Charge Shrines")))
	_check("geen Silver Pots-rij", not names.has("Silver Pots"))
	_check("rijtekst = used / total", _row_text("Chests") == "0 / %d" % _status("Chests")[1], _row_text("Chests"))
	# maten van het paneel (canvas 1920 x 1080)
	var shown: int = ui.rows().filter(func(r: Array) -> bool: return r[2]).size()
	var rect: Rect2 = ui.panel.get_global_rect()
	var want_h: float = 16.0 + 22.0 * shown + 3.0 * maxi(shown - 1, 0)
	_check("paneel 275 breed, rechts op 1905, onder op 945", is_equal_approx(rect.size.x, 275.0)
		and is_equal_approx(rect.end.x, 1905.0) and is_equal_approx(rect.end.y, 945.0), str(rect))
	_check("paneelhoogte 16 + 22n + 3(n-1)", is_equal_approx(rect.size.y, want_h), "%.1f vs %.1f (n=%d)" % [rect.size.y, want_h, shown])
	var first_row: Control = ui.panel.get_child(1) if ui.panel.get_child_count() > 1 else null
	if first_row:
		var rr := first_row.get_global_rect()
		var tv: Control = first_row.get_node_or_null("T_Values")
		_check("rij 259 x 22 op (8, 8) in het paneel", is_equal_approx(rr.size.x, 259.0) and is_equal_approx(rr.size.y, 22.0)
			and (rr.position - rect.position).is_equal_approx(Vector2(8, 8)), str(rr))
		_check("T_Values begint 176 px na de paneelrand", tv != null and is_equal_approx(tv.get_global_rect().position.x - rect.position.x, 176.0),
			str(tv.get_global_rect() if tv else null))
	# gebruiken
	inv.change_gold(5000.0)
	var chest := _first("InteractableChest")
	var c0 := _status("Chests")
	if chest:
		chest.interact(player)
		await _wait(0.8)              # de wachtrij kiest zelf (Run.autotest); de kist verdwijnt
		var c1 := _status("Chests")
		_check("kist: used + 1, totaal gelijk", c1[0] == c0[0] + 1 and c1[1] == c0[1], "%s -> %s" % [str(c0), str(c1)])
		_check("kist: rij ververst", _row_text("Chests") == "%d / %d" % c1, _row_text("Chests"))
	else:
		_check("kist gevonden", false)
	var pot := _first("InteractablePot")
	var p0 := _status("Pots")
	if pot and not bool(pot.settings.get("isSilver", false)):
		pot.interact(player)
		await _wait(0.2)
		var p1 := _status("Pots")
		_check("pot: used + 1, totaal gelijk", p1[0] == p0[0] + 1 and p1[1] == p0[1], "%s -> %s" % [str(p0), str(p1)])
	# een pot die verdwijnt zonder te breken: totaal - 1 (OnDisable)
	var pot2: Node = null
	for b in _behaviours("InteractablePot"):
		if not bool(b.done) and not bool(b.settings.get("isSilver", false)):
			pot2 = b
			break
	if pot2:
		var q0 := _status("Pots")
		pot2.target.queue_free()
		await _wait(0.1)
		var q1 := _status("Pots")
		_check("pot weg zonder breken: totaal - 1", q1[1] == q0[1] - 1 and q1[0] == q0[0], "%s -> %s" % [str(q0), str(q1)])
	for pair in [["InteractableShrineMagnet", "Magnet Shrines"], ["InteractableShrineGreed", "Greed Shrines"],
			["InteractableShrineCursed", "Boss Curses"], ["InteractableShrineMoai", "Moais"]]:
		var b := _first(pair[0])
		if b == null:
			print("  (geen %s op deze kaart)" % pair[1])
			continue
		var s0 := _status(pair[1])
		b.interact(player)
		await _wait(0.8)
		var s1 := _status(pair[1])
		_check("%s: used + 1" % pair[1], s1[0] == s0[0] + 1 and s1[1] == s0[1], "%s -> %s" % [str(s0), str(s1)])
	# Shady Guy: Interact geeft false; used pas bij de verkoop (A_ShadyGuyDone)
	var shady := _first("InteractableShadyGuy")
	if shady:
		var g0 := _status("Shady Guy")
		shady.interact(player)
		await _wait(0.8)
		var g1 := _status("Shady Guy")
		_check("Shady Guy: used + 1 na verkoop", g1[0] == g0[0] + 1, "%s -> %s" % [str(g0), str(g1)])
	else:
		print("  (geen Shady Guy op deze kaart)")
	# Microwave: Interact telt niet (alleen A_Exploded)
	var mw := _first("InteractableMicrowave")
	if mw:
		var m0 := _status("Microwaves")
		mw.interact(player)
		await _wait(0.5)
		_check("Microwave: interact telt niet", _status("Microwaves")[0] == m0[0], "%s -> %s" % [str(m0), str(_status("Microwaves"))])
	# Charge shrine: used bij A_Charged
	var cs := _first("ChargeShrine")
	if cs:
		var h0 := _status("Charge Shrines")
		if player.has_method("teleport_to"):
			player.teleport_to(cs.target.global_position + Vector3.UP * 2.0)
		await _wait(6.5)
		var h1 := _status("Charge Shrines")
		_check("Charge shrine: used + 1 na laden", bool(cs.completed) and h1[0] == h0[0] + 1, "%s -> %s, completed %s" % [str(h0), str(h1), cs.completed])
	_print_rows("na gebruiken")
	# rij-teksten kloppen met de tellers
	var all_ok := true
	for r in ui.rows():
		var st := _status(r[0])
		if r[2] and r[1] != "%d / %d" % st:
			all_ok = false
			print("  rij %s: %s vs %s" % [r[0], r[1], str(st)])
	_check("alle rijen = tellers", all_ok)
	Settings.set_value("debug_shrines", 0)
	_check("paneel uit na debug_shrines 0", not ui.panel.visible)
	print("SHRINE INFO TEST: %d ok, %d fail" % [passed, failed])
	get_tree().quit(1 if failed > 0 else 0)
