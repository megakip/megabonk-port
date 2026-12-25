extends SceneTree
## Beeld-kosten (Switch-test 6, 24-10, groep U-beeld): HUD, XP-orbs en munten, look_towards_player, kleine _process-scripts.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_ui_beeld.gd -- --no-save
## Zonder --fixed-fps (U3 heeft echt lange beelden nodig, get_process_delta_time() >= 30 ms). Ook met `-- --low-end`. Exit code 0 = alles PASS.
## U1 HUD: _put_counter geeft precies dezelfde BBCode als UNITY_UI.set_text (zilver, goud, kills, kistprijs, HP-tekst), een getal
##     met een ander teken gaat via het oude pad, en de tellers houden mb_txt bij.
## U2 Munten (pickups.gd): de plekken, het oppakken (frame en bedrag) en de zichtbare aantallen zijn gelijk aan de oude formules
##     (Node3D met global_position); zilver idem; geen Node3D per munt meer.
## U3 XP-orbs: bij lange beelden (>= 30 ms, sleutel orb_anim_every 2) blijft ongeveer de helft van de orbs die aan de beurt waren
##     een beeld liggen; bij orb_anim_every 1 wordt elke orb die aan de beurt is meteen opnieuw gekozen; de buffer blijft goed.
## U4 look_towards_player: LOW_END-sleutel look_far_every: ver weg om het n-de beeld, dichtbij elk beeld; 1 = zoals eerst.
## U5 kleine scripts: full_map (map_reveal_every) slaat tikken over, music_player zet het volume alleen bij verschil.

var passed := 0
var failed := 0
var low := false
var run: Node
var my_time: Node
var quality: GDScript = null


class FakePlayer:
	extends Node3D
	func center_position() -> Vector3:
		return global_position


class FakeMap:
	extends Node3D
	func ground_height(_x: float, _z: float) -> float:
		return 0.0


class FakeItems:
	extends RefCounted
	func get_amount(_id: String) -> int:
		return 0
	func has_item(_id: String) -> bool:
		return false


class FakeInventory:
	extends Node
	var item_inventory := FakeItems.new()
	var gold := 0.0
	var silver := 0
	var gold_log: Array = []       # [beeld, bedrag]
	var frame := 0
	func queue_xp(_v: float) -> void:
		pass
	func change_gold(v: float) -> void:
		gold += v
		gold_log.append([frame, v])
	func add_silver(n: int) -> void:
		silver += n
		gold_log.append([frame, -float(n)])


class FakeStage:
	extends Node3D
	var player: Node3D = null
	var map: Node3D = null
	var pickups: Node3D = null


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
	run = root.get_node("Run")
	my_time = root.get_node("MyTime")
	quality = load("res://scripts/core/quality.gd")
	print("== test_ui_beeld (low_end=%s)" % str(low))
	await _test_counters()
	await _test_coins()
	await _test_orb_anim()
	await _test_look()
	await _test_small()
	print("RESULT %d PASS, %d FAIL" % [passed, failed])
	quit(0 if failed == 0 else 1)


# ------------------------------------------------------------------------------------------------ U1: HUD-tellers
func _test_counters() -> void:
	var D: GDScript = load("res://scripts/ui/ui_data.gd")
	var K: GDScript = load("res://scripts/ui/ui_kit.gd")
	var UU: GDScript = load("res://scripts/ui/unity_ui.gd")
	D.set("fake", {"hp": 64.0, "max_hp": 120.0, "shield": 0.0, "max_shield": 0.0, "overheal": 0.0, "level": 12, "xp": 100.0,
		"gold": 428.0, "silver": 69, "kills": 100, "stage_time": 600.0, "stage_timer": 142.0, "run_timer": 455.0,
		"weapons": [], "tomes": [], "items": [], "stats": {}})
	var h: Control = load("res://scripts/ui/hud.gd").new()
	root.add_child(h)
	await _frames(3)
	var tdump: Dictionary = h.get("_tdump")
	var cases := [
		["_kills_label", "GameUI/HUD/Top/KillsAndGold/Kills/T_Kills", "<size=120%><sprite name=skull></size> "],
		["_gold_label", "GameUI/HUD/Top/KillsAndGold/Gold/T_Gold", "<size=110%><sprite name=gold></size> "],
		["_silver_label", "GameUI/HUD/Top/KillsAndGold/Silver/T_Silver", "<size=110%><sprite name=silver></size> "],
		["_chest_label", "GameUI/HUD/Top/T_ChestPrice", "<size=115%><sprite name=chest></size><sprite name=gold>"],
	]
	var numbers := [0, 1, 7, 42, 999, 1000, 12345, 678901, 99999999, 2147483647]
	var bad := 0
	var used_fast := 0
	for c in cases:
		var lab := h.get(c[0]) as Control
		if not (lab is RichTextLabel):
			check("U1 %s is een RichTextLabel" % c[0], false, str(lab))
			continue
		var t: Dictionary = tdump.get(c[1], {})
		var style := int(t.get("style", 0))
		var size := float(t.get("size", 30))
		for n in numbers:
			var num: String = K.call("fmt_big", n)
			h.call("_put_counter", lab, c[1], c[2], num)
			var fast: String = (lab as RichTextLabel).text
			var got_meta: String = lab.get_meta("mb_txt", "")
			UU.call("set_text", lab, c[2] + num, style, size)
			var slow: String = (lab as RichTextLabel).text
			if fast != slow or got_meta != c[2] + num:
				bad += 1
				print("  verschil %s %s: snel '%s' tegen oud '%s'" % [c[0], num, fast.right(60), slow.right(60)])
		used_fast += 1 if (h.get("_ctpl") as Dictionary).get(c[1]) is Array else 0
	check("U1 _put_counter: zelfde BBCode als set_text (4 tellers x %d getallen)" % numbers.size(), bad == 0, "%d verschillen" % bad)
	check("U1 de BBCode van de tellers is afgeleid (snel pad aan)", used_fast == cases.size(), "%d van %d" % [used_fast, cases.size()])
	# een getal met een letter gaat via het oude pad en geeft dezelfde tekst
	var kl := h.get("_kills_label") as RichTextLabel
	h.call("_put_counter", kl, cases[0][1], cases[0][2], "12K")
	var a: String = kl.text
	UU.call("set_text", kl, cases[0][2] + "12K", int(tdump.get(cases[0][1], {}).get("style", 0)), float(tdump.get(cases[0][1], {}).get("size", 30)))
	check("U1 een getal met een letter: oude pad, zelfde tekst", a == kl.text)
	check("U1 _plain_number", h.call("_plain_number", "1,234") and h.call("_plain_number", "-5") and h.call("_plain_number", "3/4") \
		and not h.call("_plain_number", "1.5") and not h.call("_plain_number", "12K") and h.call("_plain_number", ""))
	# een wissel van tekst in het spel: één tekstwissel per veranderd getal (tweede zelfde getal doet niets)
	var cnt := 0
	var last := ""
	D.get("fake")["kills"] = 5
	for i in 6:
		await process_frame
		var tx: String = (h.get("_kills_label") as Control).get_meta("mb_txt", "")
		if tx != last:
			cnt += 1
			last = tx
	check("U1 HUD (fake): kills 100 -> 5: één tekstwissel", cnt == 1, str(cnt))
	h.queue_free()
	D.set("fake", {})
	await _frames(2)


# ------------------------------------------------------------------------------------------------ U2: munten
func _make_pickups(stage: Node3D) -> Node3D:
	var pk := Node3D.new()
	pk.set_script(load("res://scripts/progression/pickups.gd"))
	stage.add_child(pk)
	pk.set_process(false)
	pk.set_physics_process(false)
	var ev: Node = root.get_node("Events")
	for sig in ["tick", "enemy_died", "player_healed"]:
		for c in ev.get_signal_connection_list(sig):
			if (c["callable"] as Callable).get_object() == pk:
				ev.disconnect(sig, c["callable"])
	return pk


func _test_coins() -> void:
	var stage := FakeStage.new()
	root.add_child(stage)
	var pl := FakePlayer.new()
	stage.add_child(pl)
	stage.player = pl
	var mp := FakeMap.new()
	stage.add_child(mp)
	stage.map = mp
	var inv := FakeInventory.new()
	root.add_child(inv)
	var old_stage: Variant = run.get("stage")
	var old_inv: Variant = run.get("inventory")
	run.set("stage", stage)
	run.set("inventory", inv)
	var pk := _make_pickups(stage)
	stage.pickups = pk
	pl.global_position = Vector3(0, 1.5, 0)
	var nodes_before := pk.get_child_count()
	seed(77)
	pk.call("spawn_gold", Vector3(12, 1.5, 3), 47)             # 20 + 20 + 5 + 1 + 1
	pk.call("spawn_gold", Vector3(-9, 2.0, 14), 30)
	pk.call("spawn_silver", Vector3(5, 1.0, -7), 2)
	var coins: Array = pk.get("coins")
	var ref := []                                              # per munt de oude toestand: pos, speed, rnd_t
	for f in coins:
		ref.append({"pos": f.pos, "speed": f.speed, "rnd_t": f.rnd_t, "dir": f.rnd_dir, "silver": f.silver, "value": f.value, "alive": true, "gone": -1})
	var n0 := coins.size()
	check("U2 munten gemaakt (%d)" % n0, n0 >= 8)
	check("U2 geen Node3D per munt (geen kinderen erbij)", pk.get_child_count() == nodes_before, "%d tegen %d" % [pk.get_child_count(), nodes_before])
	var gm: MultiMesh = (pk.get("_coin_mm") as Dictionary)["MoneyFlying"].multimesh
	var sm: MultiMesh = (pk.get("_coin_mm") as Dictionary)["SilverFlying"].multimesh
	var max_dev := 0.0
	var frame_diff := 0
	var vis_diff := 0
	var gold_ref := 0.0
	var silver_ref := 0
	var gone_new: Array = []
	for f in 240:
		await process_frame
		inv.frame = f
		var dt: float = my_time.get("delta")
		var rnd_dt: float = pk.get_process_delta_time()
		var target_speed := 50.0
		# de oude formules (pickups.gd vóór 24-10, U-beeld), op de referentie-toestand
		for r in ref:
			if not r.alive:
				continue
			var from: Vector3 = r.pos
			var pos: Vector3 = from + (pl.global_position - from).normalized() * dt * r.speed
			var ts := 50.0 if r.silver else target_speed
			var rate := 2.0 if r.silver else 2.0
			if r.speed < ts - (1.0 if r.silver else 0.0):
				r.speed += (ts - r.speed) * clampf(rate * dt, 0.0, 1.0)
			if r.rnd_t < 1.0:
				r.rnd_t += rnd_dt
				var oc := sqrt(maxf(0.0, 1.0 - pow(r.rnd_t - 1.0, 2.0)))
				pos += (r.dir as Vector3) * dt * 40.0 * (1.0 - oc)
			r.pos = pos
			var got := false
			if r.silver:
				got = pos.distance_squared_to(pl.global_position) < 0.5
			else:
				got = Geometry3D.get_closest_point_to_segment(pl.global_position, from, pos).distance_to(pl.global_position) <= 0.25
			if got:
				r.alive = false
				r.gone = f
				if r.silver:
					silver_ref += int(r.value)
				else:
					gold_ref += r.value
		pk.call("_process", dt)
		# vergelijken: de levende munten van pk tegen de levende referenties, in dezelfde volgorde
		var live_ref := []
		for r in ref:
			if r.alive:
				live_ref.append(r)
		var live_new: Array = pk.get("coins")
		if live_new.size() != live_ref.size():
			frame_diff += 1
		else:
			for i in live_ref.size():
				var d: float = ((live_new[i].pos as Vector3) - (live_ref[i].pos as Vector3)).length()
				max_dev = maxf(max_dev, d)
		var ng := 0
		var ns := 0
		for r in live_ref:
			if r.silver:
				ns += 1
			else:
				ng += 1
		if gm.visible_instance_count != ng or sm.visible_instance_count != ns:
			vis_diff += 1
		if live_ref.is_empty():
			break
	check("U2 munten: plekken exact gelijk aan de oude formules", max_dev == 0.0 and frame_diff == 0, "max verschil %.9f, %d beelden met een ander aantal" % [max_dev, frame_diff])
	check("U2 munten: zichtbare aantallen goud en zilver gelijk", vis_diff == 0, "%d beelden" % vis_diff)
	check("U2 munten: alle opgepakt, goud %.0f / %.0f en zilver %d / %d" % [inv.gold, gold_ref, inv.silver, silver_ref],
		is_equal_approx(inv.gold, gold_ref) and inv.silver == silver_ref and (pk.get("coins") as Array).is_empty() and gold_ref > 0.0)
	pk.queue_free()
	stage.queue_free()
	inv.queue_free()
	run.set("stage", old_stage)
	run.set("inventory", old_inv)
	await _frames(2)


# ------------------------------------------------------------------------------------------------ U3: XP-orbs bij lange beelden
func _test_orb_anim() -> void:
	var stage := FakeStage.new()
	root.add_child(stage)
	var pl := FakePlayer.new()
	stage.add_child(pl)
	stage.player = pl
	var mp := FakeMap.new()
	stage.add_child(mp)
	stage.map = mp
	var inv := FakeInventory.new()
	root.add_child(inv)
	var old_stage: Variant = run.get("stage")
	var old_inv: Variant = run.get("inventory")
	run.set("stage", stage)
	run.set("inventory", inv)
	pl.global_position = Vector3(2000, 1.5, 0)             # ver weg: de orbs blijven liggen
	var counts := {}
	for every in [1, 2]:
		var pk := _make_pickups(stage)
		(quality.get("overrides") as Dictionary)["orb_anim_every"] = every
		pk.set("stack_radius", 0.0)
		seed(5)
		for i in 120:
			var o: Variant = pk.call("spawn_xp", Vector3(randf_range(-30, 30), 0.0, randf_range(-30, 30)), 1.0, 0.0, true)
			if o:
				o.born = my_time.get("time") - randf_range(0.0, 0.6)       # elke orb in een andere stand van de lus
		stage.pickups = pk
		var stale := 0
		var nan_seen := false
		for f in 24:
			OS.delay_msec(45)                                  # een beeld van >= 30 ms, zoals op de Switch
			await process_frame
			var now: float = my_time.get("time")
			pk.call("_process", my_time.get("delta"))
			var sn: PackedFloat64Array = pk.get("_slot_next")
			var n := (pk.get("orbs") as Array).size()
			for i in n:
				if sn[i] <= now:
					stale += 1                                  # aan de beurt, maar dit beeld overgeslagen
			var buf: PackedFloat32Array = pk.call("orb_buffer")
			for i in n * 20:
				if is_nan(buf[i]):
					nan_seen = true
					break
		counts[every] = stale
		check("U3 orb_anim_every %d: de buffer heeft geen NaN" % every, not nan_seen)
		pk.queue_free()
		await process_frame
	# (een orb met minder dan FRAME_EPS (0,1 ms) tot zijn volgende beeld telt hier ook mee: dat zijn er hooguit een paar)
	check("U3 orb_anim_every 1: elke orb die aan de beurt is wordt meteen opnieuw gekozen (%d overgeslagen)" % counts[1], counts[1] <= 10)
	check("U3 lange beelden, orb_anim_every 2: ongeveer de helft van de orbs die aan de beurt zijn blijft liggen (%d)" % counts[2], counts[2] > 150)
	(quality.get("overrides") as Dictionary).erase("orb_anim_every")
	stage.queue_free()
	inv.queue_free()
	run.set("stage", old_stage)
	run.set("inventory", old_inv)
	await _frames(2)


# ------------------------------------------------------------------------------------------------ U4: look_towards_player
func _test_look() -> void:
	var stage := FakeStage.new()
	root.add_child(stage)
	var pl := FakePlayer.new()
	stage.add_child(pl)
	stage.player = pl
	var old_stage: Variant = run.get("stage")
	run.set("stage", stage)
	var results := {}
	for every in [1, 4]:
		(quality.get("overrides") as Dictionary)["look_far_every"] = every
		var far := Node3D.new()
		var near := Node3D.new()
		root.add_child(far)
		root.add_child(near)
		far.global_position = Vector3(100, 0, 0)
		near.global_position = Vector3(10, 0, 0)
		var lf: Node = load("res://scripts/map/look_towards_player.gd").new()
		var ln: Node = load("res://scripts/map/look_towards_player.gd").new()
		lf.call("setup", far, {"onlyXZ": true, "lerp": true})
		ln.call("setup", near, {"onlyXZ": true, "lerp": true})
		root.add_child(lf)
		root.add_child(ln)
		var far_changes := 0
		var near_changes := 0
		var lastf := far.global_basis
		var lastn := near.global_basis
		var ang := 0.0
		for f in 40:
			ang += 0.2
			pl.global_position = Vector3(sin(ang) * 20.0, 0.0, cos(ang) * 20.0)      # de speler loopt een cirkel: de richting blijft veranderen
			await process_frame
			if far.global_basis != lastf:
				far_changes += 1
				lastf = far.global_basis
			if near.global_basis != lastn:
				near_changes += 1
				lastn = near.global_basis
		results[every] = [far_changes, near_changes]
		lf.queue_free()
		ln.queue_free()
		far.queue_free()
		near.queue_free()
		await process_frame
	var r1: Array = results[1]
	var r4: Array = results[4]
	check("U4 look_far_every 1: ver en dichtbij elk beeld (%d en %d van 40)" % [r1[0], r1[1]], r1[0] >= 36 and r1[1] >= 36)
	check("U4 look_far_every 4: dichtbij elk beeld (%d van 40)" % r4[1], r4[1] >= 36)
	check("U4 look_far_every 4: ver weg om het 4e beeld (%d van 40)" % r4[0], r4[0] >= 8 and r4[0] <= 14)
	(quality.get("overrides") as Dictionary).erase("look_far_every")
	stage.queue_free()
	run.set("stage", old_stage)
	await _frames(2)


# ------------------------------------------------------------------------------------------------ U5: kleine scripts
func _test_small() -> void:
	# full_map: map_reveal_every 3 slaat 2 van de 3 tikken over (zonder speler doet _physics_process niets; we tellen _reveal_n)
	(quality.get("overrides") as Dictionary)["map_reveal_every"] = 3
	var fm: Control = load("res://scripts/ui/full_map.gd").new()
	var n0: int = fm.get("_reveal_n")
	for i in 9:
		fm.call("_physics_process", 0.02)
	check("U5 full_map: map_reveal_every 3 telt elke tik (%d) en slaat over" % int(fm.get("_reveal_n")), int(fm.get("_reveal_n")) - n0 == 9 and int(fm.get("_reveal_every")) == 3)
	(quality.get("overrides") as Dictionary).erase("map_reveal_every")
	fm.free()
	# music_player: volume alleen zetten bij verschil
	var mpl: Node = load("res://scripts/audio/music_player.gd").new()
	root.add_child(mpl)
	var pl := AudioStreamPlayer.new()
	root.add_child(pl)
	(mpl.get("_voices") as Array).append({"player": pl, "loop": null, "fade": 1.0, "out": false})
	mpl.call("_process", 0.016)
	var v1 := pl.volume_db
	mpl.call("_process", 0.016)
	check("U5 music_player: volume blijft staan bij gelijke invoer", is_equal_approx(v1, pl.volume_db) and v1 < 0.0, str(v1))
	mpl.set("_mult_target", 0.2)
	for i in 30:
		mpl.call("_process", 0.016)
	check("U5 music_player: volume volgt de dempen (kistvenster 0,2)", pl.volume_db < v1 - 5.0, "%.2f -> %.2f" % [v1, pl.volume_db])
	pl.queue_free()
	mpl.queue_free()
	await _frames(2)
