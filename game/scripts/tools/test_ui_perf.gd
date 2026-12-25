extends SceneTree
## UI-kosten (Switch-test 5, 24-10, groep F-ui, stappen F1, F2 en F3): schadegetallen, kistvenster, HUD, goudfilter, minimap-iconen.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --fixed-fps 60 --script res://scripts/tools/test_ui_perf.gd -- --no-save
## Ook met `-- --low-end`: dan gelden de LOW_END-sleutels (num_pool 40, num_per_frame 8, hud_every_s 0,1). Exit code 0 = alles PASS.
## F1 Damage Numbers uit = geen luisteraar op Events.popup_text en geen _process; LOW_END: pool 40 en hoogstens 8 gewone
##    getallen per beeld (crit, mega-crit en meldingen altijd), het gedeelde toeval blijft gelijk.
## F2 de kist-SubViewport tekent alleen zolang het kistvenster open is (UPDATE_ALWAYS bij open, UPDATE_DISABLED bij close).
## F3 HUD: zilver/goud/kills hoogstens elke hud_every_s (LOW_END), XP-balk alleen bij een merkbaar verschil, regenboog alleen
##    bij een wissel; goudfilter: geen signaal per kill, telt Run.kills mee en maakt tekst pas als het filter te zien is;
##    minimap-iconen: has_meta eerst.

var passed := 0
var failed := 0
var low := false
var D: GDScript = null


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _go() -> void:
	await process_frame
	low = OS.get_cmdline_user_args().has("--low-end")
	D = load("res://scripts/ui/ui_data.gd")
	print("== test_ui_perf (low_end=%s)" % str(low))
	await _test_numbers()
	await _test_chest()
	await _test_gold()
	await _test_hud()
	await _test_minimap_icons()
	print("RESULT %d PASS, %d FAIL" % [passed, failed])
	quit(0 if failed == 0 else 1)


# ------------------------------------------------------------------------------------------------ F1
func _test_numbers() -> void:
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	cam.position = Vector3(0, 1.6, 0)
	var settings: Node = root.get_node("Settings")
	var events: Node = root.get_node("Events")
	var n: Control = load("res://scripts/ui/damage_numbers.gd").new()
	root.add_child(n)
	await _frames(2)
	var pool_exp := 40 if low else 100
	check("F1 pool %d" % pool_exp, n.get("_labels").size() == pool_exp, str(n.get("_labels").size()))
	check("F1 aan: luistert op popup_text en draait _process", events.popup_text.is_connected(n._on_popup) and n.is_processing())
	var base: int = n.get("_live").size()
	for i in 30:
		events.popup_text.emit(str(100 + i), Vector3(0, 1.6, -6), Color.WHITE)
	var live1: int = n.get("_live").size()
	if low:
		check("F1 LOW_END: 30 gewone getallen in een beeld geven er 8", live1 - base == 8, str(live1 - base))
		for i in 5:
			events.popup_text.emit(str(900 + i), Vector3(0, 1.6, -6), Color(1.0, 0.92, 0.0))
		check("F1 LOW_END: 5 crits (gele kleur) komen er altijd bij", n.get("_live").size() - live1 == 5, str(n.get("_live").size() - live1))
		events.popup_text.emit("Thanks idiot", Vector3(0, 1.6, -6), Color.WHITE)
		check("F1 LOW_END: een witte melding (geen getal) komt er ook bij", n.get("_live").size() - live1 == 6)
	else:
		check("F1 pc: 30 gewone getallen in een beeld geven er 30", live1 - base == 30, str(live1 - base))
	await _frames(1)
	var live2: int = n.get("_live").size()
	for i in 12:
		events.popup_text.emit(str(200 + i), Vector3(0, 1.6, -6), Color.WHITE)
	var added: int = n.get("_live").size() - live2
	check("F1 volgend beeld: nieuw budget (%d erbij)" % added, added == (8 if low else 12) or n.get("_live").size() >= n.get("_labels").size() - 1, str(added))
	# een overgeslagen getal trekt zijn toeval toch: het gedeelde toeval (crit-worpen) blijft gelijk
	await _frames(1)
	seed(4242)
	for i in 20:
		events.popup_text.emit(str(300 + i), Vector3(1, 1.6, -5), Color.WHITE)
	var after_a := randi()
	var cap_save: int = n.get("_cap")
	await _frames(1)
	n.set("_cap", 0)
	seed(4242)
	for i in 20:
		events.popup_text.emit(str(300 + i), Vector3(1, 1.6, -5), Color.WHITE)
	var after_b := randi()
	n.set("_cap", cap_save)
	check("F1 toeval: na 20 getallen (met en zonder plafond) hetzelfde volgende toeval", after_a == after_b, "%d %d" % [after_a, after_b])
	# de tekst van een label alleen zetten als hij anders is
	await _frames(1)
	n.call("_on_popup", "4711", Vector3(0, 1.6, -6), Color(1, 0, 0))
	var lab: Label = n.get("_labels")[(int(n.get("_next")) - 1 + n.get("_labels").size()) % n.get("_labels").size()]
	check("F1 tekst van het label klopt", lab.text == "4711", lab.text)
	# uit is echt uit
	await _frames(1)
	settings.call("set_value", "damage_numbers", 0)
	check("F1 uit: los van popup_text", not events.popup_text.is_connected(n._on_popup))
	check("F1 uit: geen _process", not n.is_processing())
	check("F1 uit: geen luisteraars meer op popup_text", not events.popup_text.has_connections(), str(events.popup_text.get_connections().size()))
	check("F1 uit: lopende labels weg", n.get("_live").size() == 0)
	var vis := 0
	for l in n.get("_labels"):
		if (l as Control).visible:
			vis += 1
	check("F1 uit: geen label zichtbaar", vis == 0, str(vis))
	events.popup_text.emit("77", Vector3(0, 1.6, -6), Color.WHITE)
	check("F1 uit: een popup doet niets", n.get("_live").size() == 0)
	settings.call("set_value", "damage_numbers", 1)
	check("F1 weer aan: luistert en draait", events.popup_text.is_connected(n._on_popup) and n.is_processing())
	events.popup_text.emit("78", Vector3(0, 1.6, -6), Color.WHITE)
	check("F1 weer aan: een popup telt", n.get("_live").size() == 1)
	await _frames(2)
	n.queue_free()
	cam.queue_free()
	await _frames(2)


# ------------------------------------------------------------------------------------------------ F2
func _test_chest() -> void:
	var cw: Control = load("res://scripts/ui/chest_window.gd").new()
	root.add_child(cw)
	await _frames(3)
	var op: SubViewport = cw.get("_opening")
	check("F2 kistvenster gebouwd met SubViewport", op != null)
	var m0: int = op.render_target_update_mode
	check("F2 dicht: niet WHEN_PARENT_VISIBLE en niet ALWAYS (ONCE of DISABLED)", m0 == SubViewport.UPDATE_ONCE or m0 == SubViewport.UPDATE_DISABLED, str(m0))
	var item := {"kind": "item", "id": "Anvil", "name": "Anvil", "icon": "", "rarity": "Common", "level": 1, "lines": []}
	cw.call("open", "ChestNormal", {"title": "Chest", "item": item, "price": 30, "banishes": 1, "banish_price": 0})
	check("F2 open: UPDATE_ALWAYS vóór het eerste beeld", op.render_target_update_mode == SubViewport.UPDATE_ALWAYS)
	check("F2 open: _process van de kist draait", op.is_processing())
	await _frames(3)
	check("F2 open: nog steeds ALWAYS", op.render_target_update_mode == SubViewport.UPDATE_ALWAYS)
	cw.call("close")
	check("F2 dicht: UPDATE_DISABLED", op.render_target_update_mode == SubViewport.UPDATE_DISABLED)
	check("F2 dicht: geen _process", not op.is_processing())
	cw.call("open", "ChestNormal", {"title": "Chest", "item": item, "price": 30, "banishes": 1, "banish_price": 0})
	check("F2 opnieuw open: ALWAYS", op.render_target_update_mode == SubViewport.UPDATE_ALWAYS and op.is_processing())
	cw.call("close")
	await _frames(1)
	cw.queue_free()
	await _frames(2)


# ------------------------------------------------------------------------------------------------ F3: goudfilter
func _kill(count: int) -> void:
	for i in count:
		root.get_node("Events").enemy_died.emit(i, Vector3.ZERO, "Goblin", 0)


func _gold_text(g: Control) -> String:
	var lab: Control = g.get("_gold_lab")
	if lab is RichTextLabel:
		return (lab as RichTextLabel).get_parsed_text()
	return (lab as Label).text if lab is Label else ""


func _test_gold() -> void:
	var run: Node = root.get_node("Run")
	var g: Control = load("res://scripts/ui/gold_filter_ui.gd").new()
	root.add_child(g)
	await _frames(3)
	var gold: Control = g.get("_gold")
	var s0: Vector2 = gold.scale
	var k0: int = run.kills
	# 1. kills terwijl het filter uit staat: geen tekst, geen werk
	var txt0 := _gold_text(g)
	_kill(7)
	await _frames(3)
	check("F3 goud: Run.kills telde de kills mee", run.kills == k0 + 7)
	check("F3 goud: onzichtbaar = tekst blijft staan, schaal blijft staan", _gold_text(g) == txt0 and gold.scale == s0, "%s %s" % [_gold_text(g), str(gold.scale)])
	var cnt := 0
	for c in root.get_node("Events").enemy_died.get_connections():
		if c.callable.get_object() == g:
			cnt += 1
	check("F3 goud: geen luisteraar op enemy_died meer", cnt == 0)
	# 2. Stonks pakken: de schaal-klappen van de 7 kills (x 1,3 tot 2,5) zijn ingehaald, dan x 1,3; tekst $0
	g.call("_on_status_added", "Stonks", true)
	g.call("_on_pickup", "Stonks", Vector3.ZERO)
	var s := s0
	for i in 7:
		if s.x < 2.5:
			s *= 1.3
	s *= 1.3
	check("F3 goud: na aanzetten: schaal = 7 klappen (tot 2,5) en nog een x 1,3", gold.scale.is_equal_approx(s), "%s tegen %s" % [str(gold.scale), str(s)])
	check("F3 goud: na aanzetten: tekst $0, actief", _gold_text(g) == "$0" and g.get("_active") == true, _gold_text(g))
	# 3. kills terwijl actief: de tekst volgt in het eerstvolgende beeld
	_kill(4)
	await process_frame
	check("F3 goud: 4 kills tijdens Stonks: tekst $4", _gold_text(g) == "$4", _gold_text(g))
	_kill(3)
	_kill(2)
	await process_frame
	check("F3 goud: nog 5 kills: tekst $9", _gold_text(g) == "$9", _gold_text(g))
	# 4. uitlopen: het filter verdwijnt, de tekst staat stil
	g.call("_on_status_removed", "Stonks")
	g.set("_time_left", 0.0)
	await _frames(2)
	_kill(6)
	await _frames(2)
	check("F3 goud: na afloop telt de tekst niet meer mee", _gold_text(g) == "$9", _gold_text(g))
	# 5. een nieuwe Stonks begint weer op $0
	g.call("_on_status_added", "Stonks", true)
	g.call("_on_pickup", "Stonks", Vector3.ZERO)
	check("F3 goud: nieuwe Stonks begint op $0", _gold_text(g) == "$0", _gold_text(g))
	_kill(3)
	await process_frame
	check("F3 goud: en telt weer ($3)", _gold_text(g) == "$3", _gold_text(g))
	g.queue_free()
	await _frames(2)


# ------------------------------------------------------------------------------------------------ F3: HUD
func _test_hud() -> void:
	D.set("fake", {"hp": 64.0, "max_hp": 120.0, "shield": 0.0, "max_shield": 0.0, "overheal": 0.0,
		"level": 12, "xp": float(D.call("xp_for_level", 12)) + 0.4 * (float(D.call("xp_for_level", 13)) - float(D.call("xp_for_level", 12))),
		"gold": 428.0, "silver": 69, "kills": 100, "stage_time": 600.0, "stage_timer": 142.0, "run_timer": 455.0,
		"weapons": [], "tomes": [], "items": [], "stats": {}})
	var h: Control = load("res://scripts/ui/hud.gd").new()
	root.add_child(h)
	await _frames(3)
	var every: float = h.get("_txt_every")
	check("F3 HUD: hud_every_s %s" % ("0,1 (LOW_END)" if low else "0 (pc)"), is_equal_approx(every, 0.1 if low else 0.0), str(every))
	var changes := 0
	var last := ""
	var frames := 0
	var fk: Dictionary = D.get("fake")
	for i in 600:
		fk["kills"] = int(fk["kills"]) + 3
		fk["xp"] = float(fk["xp"]) + 0.2
		await process_frame
		frames += 1
		var t: String = (h.get("_kills_label") as Control).get_meta("mb_txt", "")
		if t != last:
			changes += 1
			last = t
	if low:
		# met --fixed-fps 60 duurt elk beeld 1/60 s speltijd: 0,1 s = 6 beelden
		check("F3 HUD LOW_END: kills-tekst hoogstens elke 6e beeld (0,1 s)", changes <= frames / 6 + 3 and changes > frames / 12, "%d tekstwissels in %d beelden" % [changes, frames])
	else:
		check("F3 HUD pc: kills-tekst elk beeld bijgewerkt", changes == frames, "%d tekstwissels in %d beelden" % [changes, frames])
	await _frames(20)
	var expect_kills := int(fk["kills"])
	var txt: String = (h.get("_kills_label") as Control).get_meta("mb_txt", "")
	check("F3 HUD: in rust staat de kills-tekst exact goed (%d)" % expect_kills, txt.ends_with(" %s" % _fmt(expect_kills)), txt.right(14))
	var bar: Control = h.get("_xp_fill")
	var want: float = float(h.get("_xp_w")) * clampf(float(h.get("_xp_shown")), 0.0, 1.0)
	check("F3 HUD: in rust staat de XP-balk exact op zijn doel", is_equal_approx(bar.size.x, want) and is_equal_approx(float(h.get("_xp_shown")), float(D.call("xp_fraction"))),
		"%.3f tegen %.3f" % [bar.size.x, want])
	# level-up-scherm: balk vol, wit met regenboogmateriaal; daarna terug
	root.get_node("Events").encounter_opened.emit("Levelup", {})
	await _frames(3)
	var fill := bar.get_child(0) as ColorRect
	check("F3 HUD: level-up: wit met regenboogmateriaal en balk vol", fill.color == Color.WHITE and fill.material != null and is_equal_approx(bar.size.x, float(h.get("_xp_w"))),
		"%s %.1f" % [str(fill.color), bar.size.x])
	root.get_node("Events").encounter_closed.emit("Levelup")
	await _frames(60)
	check("F3 HUD: na het level-up-scherm: blauwe vulling zonder materiaal", fill.material == null and fill.color == Color("00bbff"), str(fill.color))
	h.queue_free()
	D.set("fake", {})
	await _frames(2)


static func _fmt(v: int) -> String:
	return str(load("res://scripts/ui/ui_kit.gd").call("fmt_big", v))


# ------------------------------------------------------------------------------------------------ F3: minimap-iconen
func _test_minimap_icons() -> void:
	var mi: Node = load("res://scripts/ui/minimap_icons.gd").new()
	root.add_child(mi)
	await _frames(2)
	var n_meta := Node3D.new()
	n_meta.set_meta("mb", {"MinimapIcon": "Quad"})
	var n_plain := Node3D.new()
	var n_other := Node3D.new()
	n_other.set_meta("mb", {"Foo": 1})
	var n_nonspatial := Node.new()
	n_nonspatial.set_meta("mb", {"MinimapIcon": "Quad"})
	for node in [n_meta, n_plain, n_other, n_nonspatial]:
		root.add_child(node)
	await _frames(1)
	var seen: Dictionary = mi.get("_seen")
	check("F3 minimap: Node3D met meta MinimapIcon gevonden", seen.has(n_meta.get_instance_id()))
	check("F3 minimap: zonder meta, met andere meta en geen Node3D genegeerd",
		not seen.has(n_plain.get_instance_id()) and not seen.has(n_other.get_instance_id()) and not seen.has(n_nonspatial.get_instance_id()))
	for node in [n_meta, n_plain, n_other, n_nonspatial]:
		node.queue_free()
	mi.queue_free()
	await _frames(2)
