extends SceneTree
## Test van het debug-menu en de Bench (plan: scripts/tools/test_bench.gd). Headless, vanuit game/:
##   Godot --headless --path . --fixed-fps 60 --script res://scripts/tools/test_bench.gd -- --no-save [--low-end]
## 1. menu bouwen en bedienen met toetsen/pad (rij omlaag, waarde links/rechts, versnelling, tab LB/RB, START),
## 2. de Bench draait het gekozen scenario in een echte stage en schrijft een resultaat,
## 3. de save is beschermd: tijdens de meting niet schrijven (volatile), daarna precies terug (release),
## 4. twee scenario's na elkaar in één proces (queue): de fasen tellen op tot de beeldtijd en het tweede scenario
##    hangt niet af van het eerste (19-10: de fasen waren een lopend gemiddelde over de hele queue),
## 5. unlock_all staat aan tijdens de meting en daarna weer zoals ervoor; census zonder lege sleutel; geheugenbron;
## 6. BenchGate (autoload) heeft open_menu() (afspraak C2) en de tab Beeld zet een stand meteen (Quality.overrides),
## 7. de eindbaas-arena (preset baas, stage "final"): het kaartveld werkt zonder map_seed (19-10: SCRIPT ERROR in _map_text),
## 8. tab Beeld: geen donker scherm rond het kader, "Kader verbergen" (een knop of de tijd haalt het terug, de focus blijft),
##    X bij Particle Opacity zet de waarde bij het openen terug.
## Exitcode 0 = alles PASS.

var passed := 0
var failed := 0
var B: Script = null
var bench: Node = null
var menu: Node = null
var results: Array = []


func check(name_: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name_, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


func key(code: Key, echo := false, release := true) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = true
	ev.echo = echo
	root.push_input(ev)
	if not release:
		return
	var up := InputEventKey.new()
	up.keycode = code
	up.physical_keycode = code
	up.pressed = false
	root.push_input(up)


func pad(button: int) -> void:
	var ev := InputEventJoypadButton.new()
	ev.device = 0
	ev.button_index = button as JoyButton
	ev.pressed = true
	root.push_input(ev)


func _go() -> void:
	var gate: Node = root.get_node_or_null("BenchGate")
	check("BenchGate is een autoload met open_menu() (C2)", gate != null and gate.has_method("open_menu"))
	bench = gate.call("get_bench")
	B = load("res://scripts/tools/bench.gd")
	check("Bench-node bestaat (BenchGate maakt hem bij gebruik)", bench != null)
	var prog: Node = root.get_node("Progress")
	var scratch := OS.get_environment("TEMP").replace("\\", "/") + "/mb_bench_test_save"
	if DirAccess.dir_exists_absolute(scratch):
		for f in DirAccess.get_files_at(scratch):          # resten van een vorige run (Progress schrijft bij het afsluiten)
			DirAccess.remove_absolute(scratch + "/" + f)
	var G: Script = load("res://scripts/tools/bench_gate.gd")
	G.set("dir_override", scratch + "_bench")                          # eigen map: de test schrijft niets in user://bench
	if FileAccess.file_exists(scratch + "_bench/menu_last.json"):
		DirAccess.remove_absolute(scratch + "_bench/menu_last.json")
	B.set("last_menu_scenario", {})
	prog.set("save_dir", scratch)
	prog.set("volatile", false)                 # de test zet de bescherming zelf aan en uit
	var stats_before: Dictionary = (prog.get("stats") as Dictionary).duplicate(true)
	var prog_before: Dictionary = (prog.get("progression") as Dictionary).duplicate(true)

	# ---- 1. menu
	menu = bench.call("open_menu", false)
	await process_frame
	await process_frame
	var rows: Array = menu.get("_rows")
	check("menu: tab Scenario heeft rijen", rows.size() >= 10, "rijen=%d" % rows.size())
	var tabs: Array = menu.get("_tabs")
	check("menu: 7 tabs", tabs.size() == 7)
	# alle tabs bouwen en tellen: Scenario, Vijanden (4 groepen x 2 + 2), Wapens, Tomes, Items, Meten, Beeld
	var want := [13, 10, B.call("weapon_names").size(), B.call("tome_names").size(), B.call("item_names").size(), 7, 21]   # tab Beeld: 11 rijen sinds "Max vijanden tegelijk" (24-10), 18 sinds de 7 A/B-rijen van het 30 fps-plan (25-10, U1), 21 met de drie FX1-rijen (samenvoegen golf 3; het lader-profiel komt er alleen op de Switch bij: 22)
	var have := []
	for ti in 7:
		menu.call("_show_tab", ti)
		await process_frame
		have.append((menu.get("_rows") as Array).size())
	check("menu: aantal rijen per tab %s" % str(have), have == want, "verwacht %s" % str(want))
	check("menu: lijsten hebben de verwachte grootte (30 wapens, 85+ items)", have[2] == 30 and have[4] >= 80, str(have))
	menu.call("_show_tab", 0)
	await process_frame
	await process_frame
	var focus: Control = root.gui_get_focus_owner()
	check("menu: de eerste rij heeft de focus", focus != null and rows[0].btn == focus)
	# preset kiezen: rechts tot zwerm150
	var guard := 0
	while str(menu.get("scn").get("preset", "eigen")) != "zwerm150" and guard < 20:
		key(KEY_RIGHT)
		await process_frame
		guard += 1
	check("menu: preset zwerm150 gekozen met rechts", str(menu.get("scn").get("preset", "")) == "zwerm150", "stappen=%d" % guard)
	check("menu: preset laadde vijanden en wapens", (menu.get("scn").weapons as Dictionary).has("Bow"))
	# rij omlaag naar Speler-level (5 omlaag: personage, tier, stage, zaad, level)
	for i in 5:
		key(KEY_DOWN)
		await process_frame
	var lvl0: int = int(menu.get("scn").level)
	key(KEY_RIGHT)
	await process_frame
	check("menu: rechts verhoogt het level met 1", int(menu.get("scn").level) == lvl0 + 1)
	# versnelling: 60 herhalingen rechts
	var before := int(menu.get("scn").level)
	key(KEY_RIGHT, false, false)                 # eerste druk, dan 59 herhalingen zonder loslaten (zoals PadUiActions)
	for i in 59:
		key(KEY_RIGHT, true, false)
		await process_frame
	var up := InputEventKey.new()
	up.keycode = KEY_RIGHT
	up.physical_keycode = KEY_RIGHT
	up.pressed = false
	root.push_input(up)
	var after := int(menu.get("scn").level)
	check("menu: vasthouden versnelt (60 herhalingen > 60 stappen)", after - before > 60 or after == 100, "van %d naar %d" % [before, after])
	key(KEY_LEFT, false)
	await process_frame
	# tab wisselen met LB/RB
	pad(JOY_BUTTON_RIGHT_SHOULDER)
	await process_frame
	check("menu: RB gaat naar tab Vijanden", int(menu.get("_tab")) == 1)
	pad(JOY_BUTTON_RIGHT_SHOULDER)
	await process_frame
	pad(JOY_BUTTON_RIGHT_SHOULDER)
	await process_frame
	check("menu: RB nog twee keer = tab Tomes", int(menu.get("_tab")) == 3)
	pad(JOY_BUTTON_LEFT_SHOULDER)
	await process_frame
	check("menu: LB terug naar Wapens", int(menu.get("_tab")) == 2)
	var wrows: Array = menu.get("_rows")
	check("menu: wapens-tab heeft 30 rijen", wrows.size() == 30, "rijen=%d" % wrows.size())
	# A zet een wapen aan (Katana) en uit
	var kat := -1
	for k in wrows.size():
		if str(wrows[k].spec.label) == "Katana":
			kat = k
	(wrows[kat].btn as Button).grab_focus()
	await process_frame
	key(KEY_ENTER)
	await process_frame
	check("menu: A zet Katana aan op niveau 1", int(menu.get("scn").weapons.get("Katana", 0)) == 1)
	key(KEY_ENTER)
	await process_frame
	check("menu: A nog een keer zet hem weer uit", not (menu.get("scn").weapons as Dictionary).has("Katana"))
	# tab Beeld: dim weg, kader verbergen en terug (knop en tijd), Particle Opacity-standaard
	var dim: ColorRect = menu.get("_dim")
	check("beeld-tab: elders donker rond het kader", dim.color.a > 0.5, str(dim.color.a))
	menu.call("_show_tab", 6)
	await process_frame
	await process_frame
	check("beeld-tab: rond het kader niet donker", dim.color.a == 0.0, str(dim.color.a))
	var vrows: Array = menu.get("_rows")
	var peek_i := -1
	var po_spec: Dictionary = {}
	for k in vrows.size():
		if str(vrows[k].spec.label).begins_with("Kader"):
			peek_i = k
		if str(vrows[k].spec.label).begins_with("Particle Opacity"):
			po_spec = vrows[k].spec
	check("beeld-tab: rij Kader verbergen", peek_i >= 0)
	check("beeld-tab: X bij Particle Opacity = de waarde bij het openen", not po_spec.is_empty()
		and int(po_spec.def) == roundi(float(root.get_node("Settings").call("get_value", "particle_opacity")) * 10.0),
		str(po_spec.get("def")))
	var mroot: Control = menu.get("_root")
	if peek_i >= 0:
		(vrows[peek_i].btn as Button).grab_focus()
		await process_frame
		key(KEY_ENTER)
		await process_frame
		check("beeld-tab: A verbergt het kader", not mroot.visible)
		key(KEY_DOWN)
		await process_frame
		check("beeld-tab: een knop haalt het terug, focus op dezelfde rij", mroot.visible
			and (vrows[peek_i].btn as Button).has_focus() and int(menu.get("_tab")) == 6)
		key(KEY_ENTER)
		await process_frame
		var pf := 0
		while not mroot.visible and pf < 60 * 8:
			await process_frame
			pf += 1
		check("beeld-tab: na de tijd vanzelf terug (~5 s)", mroot.visible and pf > 60 * 4, "na %d beelden" % pf)
	menu.call("_show_tab", 2)
	await process_frame
	check("beeld-tab: andere tab weer donker", dim.color.a > 0.5)
	# B sluit en bewaart; opnieuw openen geeft dezelfde stand
	key(KEY_ESCAPE)
	await process_frame
	await process_frame
	check("menu: B sluit het venster", bench.get("menu") == null or not is_instance_valid(bench.get("menu")))
	menu = bench.call("open_menu", false)
	await process_frame
	check("menu: opnieuw openen onthoudt de keuze", str(menu.get("scn").get("preset", "")) == "zwerm150" and int(menu.get("scn").level) > lvl0)

	# ---- 2. start via het menu: korte meting
	var s: Dictionary = menu.get("scn")
	s.secs = 3.0
	s.warmup = 1.0
	s.window = 3.0
	s.seed = 7
	s.out = scratch + "_out"                      # het resultaat niet in user://bench schrijven
	pad(JOY_BUTTON_RIGHT_SHOULDER)
	pad(JOY_BUTTON_RIGHT_SHOULDER)
	pad(JOY_BUTTON_RIGHT_SHOULDER)
	pad(JOY_BUTTON_RIGHT_SHOULDER)
	pad(JOY_BUTTON_RIGHT_SHOULDER)
	await process_frame
	check("menu: tab Meten bereikt", int(menu.get("_tab")) == 5)
	var mrows: Array = menu.get("_rows")
	var start_row: Button = null
	for r in mrows:
		if str(r.spec.label) == "START":
			start_row = r.btn
	check("menu: START-knop aanwezig", start_row != null)
	var protect_before: bool = bool(prog.get("volatile"))
	check("save: vóór de start mag er geschreven worden (test)", not protect_before)
	start_row.grab_focus()
	await process_frame
	var done := {"res": null}
	bench.connect("finished", func(r: Dictionary) -> void: done.res = r, CONNECT_ONE_SHOT)
	key(KEY_ENTER)
	await process_frame
	check("save: na START beschermd (volatile)", bool(prog.get("volatile")))
	var frames := 0
	while done.res == null and frames < 60 * 90:
		await process_frame
		frames += 1
	var res: Variant = done.res
	check("bench: resultaat binnen 90 s", res is Dictionary)
	if res is Dictionary:
		var r: Dictionary = res
		check("bench: id en zaad in het resultaat", str(r.id) != "" and int(r.seed) == 7)
		check("bench: 150 vijanden gemeten (gem > 100)", float(r.enemies_avg) > 100.0, "gem=%.0f" % float(r.enemies_avg))
		check("bench: beelden ~ 3 s x 60", int(r.frames) > 150 and int(r.frames) < 220, "beelden=%d" % int(r.frames))
		check("bench: gem ms > 0 en fasen gevuld", float(r.ms.avg) > 0.0 and float(r.phys_ms) > 0.0)
		check("bench: controlegetal aanwezig", float(r.checksum) != 0.0)
		results.append(r)

	# ---- 3. save terug
	await process_frame
	var stats_mid: Dictionary = (prog.get("stats") as Dictionary)
	check("save: tijdens/na de run is de stand veranderd in het geheugen (kills)", JSON.stringify(stats_mid) != JSON.stringify(stats_before))
	var run: Node = root.get_node("Run")
	run.call("back_to_menu")                        # zoals A op het resultaat (zonder zwarte overgang)
	var n := 0
	while bool(prog.get("volatile")) and n < 120:
		await process_frame
		n += 1
	check("save: terug in het menu mag er weer geschreven worden", not bool(prog.get("volatile")), "na %d beelden" % n)
	check("save: stats precies zoals voor de meting", JSON.stringify(prog.get("stats")) == JSON.stringify(stats_before))
	check("save: progression precies zoals voor de meting", JSON.stringify(prog.get("progression")) == JSON.stringify(prog_before))
	var files := DirAccess.get_files_at(scratch) if DirAccess.dir_exists_absolute(scratch) else PackedStringArray()
	check("save: er is tijdens de meting niets naar de save geschreven", files.size() == 0, str(files))
	check("unlock_all: tijdens de meting aan", results.size() > 0 and int(results[0].get("unlock_all", 0)) == 1)
	check("unlock_all: daarna weer zoals ervoor (uit)", not bool(prog.get("unlock_all")))
	if results.size() > 0:
		var r0: Dictionary = results[0]
		check("geheugen: bron en video in het resultaat", str(r0.get("mem_source", "")) != "" and r0.has("video_mb"), str(r0.get("mem_source", "")))
		var cs: Dictionary = (r0.get("census", {}) as Dictionary).get("scripts", {})
		check("census: geen lege sleutel", not cs.has("") and not cs.is_empty(), str(cs.keys().slice(0, 4)))
		check("census: verschil begin-eind aanwezig", r0.has("census_diff"))
		check("kills/s en spawns/s aanwezig", r0.has("kills_per_s") and r0.has("spawns_per_s"))

	# ---- 4. twee scenario's na elkaar in één proces (queue): fasen = beeldtijd, het tweede los van het eerste
	var q_done: Array = []
	var cb := func(r: Dictionary) -> void: q_done.append(r)
	bench.connect("finished", cb)
	var heavy: Dictionary = B.call("make_scenario", "zwerm150")
	heavy.secs = 3.0
	heavy.warmup = 1.0
	heavy.window = 3.0
	heavy.quit = false
	heavy.out = scratch + "_out"
	var light: Dictionary = B.call("make_scenario", "leeg")
	light.secs = 3.0
	light.warmup = 1.0
	light.window = 3.0
	light.quit = false
	light.out = scratch + "_out"
	bench.call("start_queue", [heavy, light])
	var qf := 0
	while q_done.size() < 2 and qf < 60 * 120:
		await process_frame
		qf += 1
	bench.disconnect("finished", cb)
	check("queue: twee resultaten", q_done.size() == 2, "na %d beelden" % qf)
	if q_done.size() == 2:
		for r in q_done:
			var sum := float(r.phys_ms) + float(r.natik_ms) + float(r.proc_ms) + float(r.draw_ms) + float(r.rest_ms)
			var w := float((r.work_ms as Dictionary).avg)
			check("queue %s: fasen tellen op tot de werktijd per beeld" % r.id, absf(sum - w) <= 0.05 * w + 0.05,
				"fasen %.3f, werk %.3f ms" % [sum, w])
		check("queue: phys van het lege scenario los van de zwerm ervoor (< 60 %)",
			float(q_done[1].phys_ms) < 0.6 * float(q_done[0].phys_ms), "leeg %.3f, zwerm150 %.3f ms" % [float(q_done[1].phys_ms), float(q_done[0].phys_ms)])
		check("queue: eigen bestand per scenario (volgnummer)", FileAccess.file_exists(scratch + "_out/leeg_s7_q2.json"))
	run.call("back_to_menu")
	n = 0
	while bool(prog.get("volatile")) and n < 120:
		await process_frame
		n += 1
	check("queue: daarna weer schrijven toegestaan en unlock_all uit", not bool(prog.get("volatile")) and not bool(prog.get("unlock_all")))

	# ---- 4b. eindbaas-arena (stage "final"): final_boss_map.gd heeft geen map_seed
	var b_done: Array = []
	var bcb := func(r: Dictionary) -> void: b_done.append(r)
	bench.connect("finished", bcb)
	var boss: Dictionary = B.call("make_scenario", "baas")
	boss.secs = 2.0
	boss.warmup = 0.5
	boss.window = 2.0
	boss.quit = false
	boss.out = scratch + "_out"
	bench.call("start_queue", [boss])
	var bf := 0
	while b_done.is_empty() and bf < 60 * 120:
		await process_frame
		bf += 1
	bench.disconnect("finished", bcb)
	check("baas: resultaat in de arena", not b_done.is_empty(), "na %d beelden" % bf)
	if not b_done.is_empty():
		var bm := str(b_done[0].get("map", ""))
		check("baas: kaartveld zonder zaad en met driehoeken", bm.begins_with("seed - ") and not bm.ends_with("driehoeken 0"), bm)
	run.call("back_to_menu")
	n = 0
	while bool(prog.get("volatile")) and n < 120:
		await process_frame
		n += 1
	check("baas: daarna weer schrijven toegestaan", not bool(prog.get("volatile")))

	# ---- 5. tab Beeld: een stand meteen toepassen en weer terugzetten (pc: alleen met een stand)
	var Q: Script = load("res://scripts/core/quality.gd")
	var scale_key := "menu_render_scale" if bool(Q.get("_menu")) else "render_scale"     # in het hoofdmenu de menuschaal
	Q.call("set_override", scale_key, 0.5, self)
	check("beeld: 3D-schaal 0,5 meteen op de hoofdviewport", is_equal_approx(root.scaling_3d_scale, 0.5), str(root.scaling_3d_scale))
	Q.call("clear_overrides", self)
	check("beeld: terugzetten geeft 1,0 en geen standen", is_equal_approx(root.scaling_3d_scale, 1.0) and (Q.get("overrides") as Dictionary).is_empty())

	G.set("dir_override", "")
	print("TEST_BENCH passed=%d failed=%d" % [passed, failed])
	quit(0 if failed == 0 else 1)
