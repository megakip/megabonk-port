extends SceneTree
## pickups.gd: de snelle orb-code (raster, _following, alleen schrijven wat verandert) geeft hetzelfde als de oude lussen
## (legacy = true, de maat): per beeld de orb-MultiMesh bit voor bit gelijk (draw_log: alles wat naar de MultiMesh gaat),
## dezelfde orbs (plek, waarde, maat, volgen) en dezelfde volgorde van queue_xp (en dus PickupEffect, dat er direct na komt).
##   Godot_v4.7.2-stable_win64_console.exe --headless --fixed-fps 60 --path . --script res://scripts/tools/test_pickups_equiv.gd -- --no-save
## Opties: --frames <n> (standaard 3000), --seed <n>, --time (zonder draw_log: alleen de tijd, geen buffer-vergelijking).
## Twee Pickups-nodes naast elkaar (A oud, B nieuw), zonder stage: een nep-speler loopt door een veld van tot 300 orbs
## (MAX_XP: de oudste smelt samen, boven 500 achteraan), springt soms weg, Magnet (pickup_all_xp), Sucky Magnet (pull_xp),
## een pot (_start_follow), echo-orbs en een groeiende stackRadius. Elke stap krijgen A en B precies dezelfde invoer
## (zelfde toevalszaad per spawn_xp). Ook de tijd per beeld en per tik van beide (pc).
## Exit code 0 = alles PASS.

const PICKUPS := "res://scripts/progression/pickups.gd"

var passed := 0
var failed := 0
var run: Node
var my_time: Node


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
	var log: Array = []
	var frame := 0
	func queue_xp(v: float) -> void:
		log.append([frame, v])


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


var _log := true


func _make(stage: Node3D, legacy: bool) -> Node3D:
	var pk := Node3D.new()
	pk.set_script(load(PICKUPS))
	pk.set("legacy", legacy)
	stage.add_child(pk)
	pk.set_process(false)
	pk.set_physics_process(false)
	var ev: Node = root.get_node("Events")
	for sig in ["tick", "enemy_died", "player_healed"]:
		for c in ev.get_signal_connection_list(sig):
			if (c["callable"] as Callable).get_object() == pk:
				ev.disconnect(sig, c["callable"])
	var mm: MultiMesh = (pk.get("_mm") as MultiMeshInstance3D).multimesh
	if _log:
		var dl := PackedFloat32Array()
		dl.resize(mm.instance_count * 20)
		pk.set("draw_log", dl)
	return pk


func _orb_state(pk: Node) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for o in pk.get("orbs"):
		out.append_array([o.pos.x, o.pos.y, o.pos.z, o.value, o.tier, 1.0 if o.following else 0.0, 1.0 if o.echo else 0.0, o.speed, o.ctier])
	return out


func _go() -> void:
	await process_frame
	var args := OS.get_cmdline_user_args()
	var frames := 3000
	var seed_v := 1019
	var i := args.find("--frames")
	if i >= 0 and i + 1 < args.size():
		frames = int(args[i + 1])
	i = args.find("--seed")
	if i >= 0 and i + 1 < args.size():
		seed_v = int(args[i + 1])
	_log = not args.has("--time")
	run = root.get_node("Run")
	my_time = root.get_node("MyTime")
	var stage := FakeStage.new()
	stage.name = "FakeStage"
	root.add_child(stage)
	var pl := FakePlayer.new()
	stage.add_child(pl)
	stage.player = pl
	var mp := FakeMap.new()
	stage.add_child(mp)
	stage.map = mp
	var inv_a := FakeInventory.new()
	var inv_b := FakeInventory.new()
	root.add_child(inv_a)
	root.add_child(inv_b)
	var old_stage: Variant = run.get("stage")
	var old_inv: Variant = run.get("inventory")
	run.set("stage", stage)
	var a := _make(stage, true)
	var b := _make(stage, false)
	stage.pickups = b
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var center := Vector3.ZERO
	var buf_diff := 0
	var first_buf := -1
	var orb_diff := 0
	var first_orb := -1
	var vis_diff := 0
	var rs_seen := 0
	var rs_diff := 0
	var max_orbs := 0
	var big_seen := 0
	var combined := 0
	var us := {"a_tick": 0, "b_tick": 0, "a_frame": 0, "b_frame": 0, "ticks": 0}
	var ang := 0.0
	var tick_acc := 0.0
	for f in frames:
		await process_frame
		inv_a.frame = f
		inv_b.frame = f
		var dt: float = my_time.get("delta")
		# 1. nieuwe orbs (zelfde zaad voor A en B), soms groot (samensmelten tot boven 500)
		# fase "vol": de speler ver weg, veel orbs: de oudste smelt steeds samen en gaat boven 500 achteraan
		var full := f >= frames / 2 and f < frames / 2 + 300
		var n_new := (rng.randi_range(6, 10) if full else rng.randi_range(0, 4)) if f < frames - 600 else 0
		for k in n_new:
			var pos := center + Vector3(rng.randf_range(-60.0, 60.0), 0.0, rng.randf_range(-60.0, 60.0))
			var val := float(rng.randi_range(1, 12)) if rng.randf() < 0.85 else float(rng.randi_range(40, 220))
			var delay := 0.25 if rng.randf() < 0.1 else 0.0
			var echo := rng.randf() < 0.08
			var pot := rng.randf() < 0.03
			var sd := rng.randi()
			for pk in [a, b]:
				seed(sd)
				var o: Variant = pk.call("spawn_xp", pos, val, delay)
				if o and echo:
					o.echo = true
					pk.call("_touch", o)
				if o and pot:
					pk.call("_start_follow", o)              # interactable_pot.gd
		if f % 200 == 100 or f == frames / 2:
			var r := rng.randf_range(0.5, 8.0) if not full else 0.5
			a.set("stack_radius", r)
			b.set("stack_radius", r)
		if f % 900 == 450:
			a.call("pickup_all_xp")
			b.call("pickup_all_xp")
		if f % 700 == 300:
			var c := pl.global_position
			a.call("pull_xp", c, 25.0)
			b.call("pull_xp", c, 25.0)
		# 2. de speler: een cirkel door het veld, soms een sprong
		ang += dt * 0.35
		var rad := 25.0 + 20.0 * sin(f * 0.004)
		pl.global_position = center + Vector3(cos(ang) * rad, 1.5, sin(ang) * rad)
		if rng.randf() < 0.004:
			pl.global_position = center + Vector3(rng.randf_range(-70.0, 70.0), 1.5, rng.randf_range(-70.0, 70.0))
		if full:
			pl.global_position = center + Vector3(1000.0, 1.5, 0.0)
		# 3. natuurkundestappen (50 Hz): Pickup.FixedUpdate (Events.tick) en OnTriggerStay (_physics_process)
		tick_acc += dt
		while tick_acc >= 0.02:
			tick_acc -= 0.02
			us.ticks += 1
			run.set("inventory", inv_a)
			var t0 := Time.get_ticks_usec()
			a.call("_fixed_pickup")
			a.call("_physics_process", 0.02)
			var t1 := Time.get_ticks_usec()
			run.set("inventory", inv_b)
			b.call("_fixed_pickup")
			b.call("_physics_process", 0.02)
			var t2 := Time.get_ticks_usec()
			us.a_tick += t1 - t0
			us.b_tick += t2 - t1
		# 4. het beeld: bewegen en tekenen
		run.set("inventory", inv_a)
		var t3 := Time.get_ticks_usec()
		a.call("_process", dt)
		var t4 := Time.get_ticks_usec()
		run.set("inventory", inv_b)
		b.call("_process", dt)
		var t5 := Time.get_ticks_usec()
		run.set("inventory", old_inv)
		us.a_frame += t4 - t3
		us.b_frame += t5 - t4
		# 5. vergelijken
		var da: PackedFloat32Array = a.call("orb_buffer")
		var db: PackedFloat32Array = b.call("orb_buffer")
		if _log and da.to_byte_array() != db.to_byte_array():
			buf_diff += 1
			if first_buf < 0:
				first_buf = f
		var ma: MultiMesh = (a.get("_mm") as MultiMeshInstance3D).multimesh
		var mb: MultiMesh = (b.get("_mm") as MultiMeshInstance3D).multimesh
		if ma.visible_instance_count != mb.visible_instance_count:
			vis_diff += 1
		# wat de RenderingServer van B heeft (headless bewaart de dummy alleen multimesh_set_buffer, als hij dat doet)
		var rs := RenderingServer.multimesh_get_buffer(mb.get_rid())
		if not rs.is_empty():
			rs_seen += 1
			if rs.to_byte_array() != db.to_byte_array():
				rs_diff += 1
		var sa := _orb_state(a)
		var sb := _orb_state(b)
		if sa.to_byte_array() != sb.to_byte_array():
			orb_diff += 1
			if first_orb < 0:
				first_orb = f
		max_orbs = maxi(max_orbs, (a.get("orbs") as Array).size())
		# samengesmolten tot >= 500 en achteraan gezet (COMBINE_THRESHOLD): een orb >= 500 die niet de oudste is
		var ob: Array = b.get("orbs")
		for k in range(maxi(ob.size() - 12, 1), ob.size()):
			if float(ob[k].value) >= 500.0:
				big_seen += 1
				break
	var qa: Array = inv_a.log
	var qb: Array = inv_b.log
	var q_same := qa.size() == qb.size()
	if q_same:
		for k in qa.size():
			if qa[k][0] != qb[k][0] or float(qa[k][1]) != float(qb[k][1]):
				q_same = false
				break
	print("beelden %d, tikken %d, orbs max %d, opgepakt %d (oud) / %d (nieuw), beelden met een orb >= 500 achteraan %d" % [frames, us.ticks, max_orbs, qa.size(), qb.size(), big_seen])
	print("tijd (pc): per tik oud %.1f µs, nieuw %.1f µs; per beeld oud %.1f µs, nieuw %.1f µs" % [
		float(us.a_tick) / maxf(us.ticks, 1), float(us.b_tick) / maxf(us.ticks, 1), float(us.a_frame) / frames, float(us.b_frame) / frames])
	if _log:
		check("MultiMesh-buffer elk beeld bit voor bit gelijk", buf_diff == 0, "%d beelden verschillend, eerste %d" % [buf_diff, first_buf])
	check("aantal zichtbare orbs gelijk", vis_diff == 0, str(vis_diff))
	if rs_seen > 0:
		check("RenderingServer-buffer van de nieuwe code = zijn kopie", rs_diff == 0, "%d van %d beelden" % [rs_diff, rs_seen])
	else:
		print("(headless: de RenderingServer-buffer is niet leesbaar; vergeleken is de kopie die naar multimesh_set_buffer gaat)")
	check("orbs gelijk (plek, waarde, maat, volgen, echo, snelheid)", orb_diff == 0, "%d beelden verschillend, eerste %d" % [orb_diff, first_orb])
	check("queue_xp in dezelfde volgorde (beeld, waarde)", q_same, "%d / %d" % [qa.size(), qb.size()])
	check("dekking: 300 orbs bereikt", max_orbs >= 300, str(max_orbs))
	check("dekking: veel opgepakt", qa.size() > 300, str(qa.size()))
	check("dekking: samensmelten tot >= 500 (achteraan)", big_seen > 0, str(big_seen))
	run.set("stage", old_stage)
	run.set("inventory", old_inv)
	stage.queue_free()
	inv_a.queue_free()
	inv_b.queue_free()
	await process_frame
	print("PICKUPS EQUIV TEST: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)
