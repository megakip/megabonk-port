extends SceneTree
## pickups.gd, LOW_END (24-10, stap H2): hoogstens LOW_END_FOLLOW_MAX (80) XP-orbs vliegen tegelijk naar de speler; wat er
## boven komt wordt meteen opgezogen. De XP verandert niet: zelfde totaal als zonder plafond.
##   Godot_v4.7.2-stable_win64_console.exe --headless --fixed-fps 60 --path . --script res://scripts/tools/test_orb_cap.gd -- --no-save --low-end
## Twee Pickups-nodes naast elkaar (A zonder plafond, B met), dezelfde orbs en dezelfde speler. Na het spawnen trekt een
## Magnet (pickup_all_xp) alle orbs aan; daarna loopt de speler tot alles binnen is. Exit code 0 = alles PASS.
## Zonder `-- --low-end` slaat de test het plafond-deel over (de pc heeft geen plafond).

const PICKUPS := "res://scripts/progression/pickups.gd"

var passed := 0
var failed := 0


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
	var total := 0.0
	var calls := 0
	func queue_xp(v: float) -> void:
		total += v
		calls += 1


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


func _make(stage: Node3D) -> Node3D:
	var pk := Node3D.new()
	pk.set_script(load(PICKUPS))
	stage.add_child(pk)
	pk.set_process(false)
	pk.set_physics_process(false)
	var ev: Node = root.get_node("Events")
	for sig in ["tick", "enemy_died", "player_healed"]:
		for c in ev.get_signal_connection_list(sig):
			if (c["callable"] as Callable).get_object() == pk:
				ev.disconnect(sig, c["callable"])
	return pk


func _go() -> void:
	await process_frame
	var low: bool = load("res://scripts/core/quality.gd").call("low_end")
	var run: Node = root.get_node("Run")
	var my_time: Node = root.get_node("MyTime")
	var stage := FakeStage.new()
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
	var a := _make(stage)
	var b := _make(stage)
	stage.pickups = b
	a.set("_follow_cap", 0)             # A: nooit een plafond (zoals op de pc)
	print("low_end %s; plafond A %d, B %d" % [str(low), int(a.call("_cap")), int(b.call("_cap"))])
	if not low:
		check("pc: geen plafond", int(b.call("_cap")) == 0)
	else:
		check("LOW_END: plafond B is 80", int(b.call("_cap")) == 80, str(b.call("_cap")))
	var rng := RandomNumberGenerator.new()
	rng.seed = 424242
	var spawned := 0.0
	var max_follow_a := 0
	var max_follow_b := 0
	var absorbed_seen := false
	var frames := 1500
	var ang := 0.0
	var tick_acc := 0.0
	for f in frames:
		await process_frame
		var dt: float = my_time.get("delta")
		# 1. orbs op een veld van 30 x 30 m rond de speler, tot beeld 300; daarna alleen nog binnenhalen
		if f < 300:
			for k in rng.randi_range(2, 5):
				var pos := Vector3(rng.randf_range(-15.0, 15.0), 0.0, rng.randf_range(-15.0, 15.0))
				var val := float(rng.randi_range(1, 12))
				var sd := rng.randi()
				for pk in [a, b]:
					seed(sd)
					pk.call("spawn_xp", pos, val, 0.0)
				spawned += val
		# 2. Magnet op beeld 320 (alle orbs vliegen), Sucky Magnet op 500 (straal 40: alles dat nog ligt)
		if f == 320:
			run.set("inventory", inv_a)
			a.call("pickup_all_xp")
			run.set("inventory", inv_b)
			b.call("pickup_all_xp")
		if f == 500:
			run.set("inventory", inv_a)
			a.call("pull_xp", Vector3.ZERO, 40.0)
			run.set("inventory", inv_b)
			b.call("pull_xp", Vector3.ZERO, 40.0)
		run.set("inventory", old_inv)
		# 3. de speler staat midden in het veld en loopt een klein rondje
		ang += dt * 0.5
		pl.global_position = Vector3(cos(ang) * 3.0, 1.5, sin(ang) * 3.0)
		tick_acc += dt
		while tick_acc >= 0.02:
			tick_acc -= 0.02
			run.set("inventory", inv_a)
			a.call("_fixed_pickup")
			a.call("_physics_process", 0.02)
			run.set("inventory", inv_b)
			b.call("_fixed_pickup")
			b.call("_physics_process", 0.02)
			max_follow_a = maxi(max_follow_a, (a.get("_following") as Array).size())
			max_follow_b = maxi(max_follow_b, (b.get("_following") as Array).size())
		run.set("inventory", inv_a)
		a.call("_process", dt)
		run.set("inventory", inv_b)
		b.call("_process", dt)
		run.set("inventory", old_inv)
		if inv_b.calls > 0 and (b.get("orbs") as Array).size() < (a.get("orbs") as Array).size():
			absorbed_seen = true
	var rest_a := float(a.call("xp_total"))
	var rest_b := float(b.call("xp_total"))
	print("gespawnd %.0f; opgepakt A %.0f (%d keer), B %.0f (%d keer); nog op de grond A %.0f, B %.0f; hoogstens onderweg A %d, B %d" % [
		spawned, inv_a.total, inv_a.calls, inv_b.total, inv_b.calls, rest_a, rest_b, max_follow_a, max_follow_b])
	check("dekking: A had meer dan 80 orbs tegelijk onderweg", max_follow_a > 80, str(max_follow_a))
	check("XP bewaard: opgepakt + nog op de grond = gespawnd (A)", is_equal_approx(inv_a.total + rest_a, spawned))
	check("XP bewaard: opgepakt + nog op de grond = gespawnd (B)", is_equal_approx(inv_b.total + rest_b, spawned))
	if low:
		check("LOW_END: hoogstens 80 orbs tegelijk onderweg", max_follow_b <= 80, str(max_follow_b))
		check("LOW_END: er is opgezogen (B heeft eerder minder orbs)", absorbed_seen)
		check("LOW_END: B pakt even veel XP op als A", is_equal_approx(inv_b.total, inv_a.total), "%.0f / %.0f" % [inv_b.total, inv_a.total])
		check("LOW_END: B pakt evenveel orbs op als A", inv_b.calls == inv_a.calls, "%d / %d" % [inv_b.calls, inv_a.calls])
	else:
		check("pc: B gelijk aan A (zelfde XP, zelfde aantal keren)", is_equal_approx(inv_b.total, inv_a.total) and inv_b.calls == inv_a.calls,
			"%.0f/%.0f %d/%d" % [inv_b.total, inv_a.total, inv_b.calls, inv_a.calls])
	run.set("stage", old_stage)
	run.set("inventory", old_inv)
	stage.queue_free()
	inv_a.queue_free()
	inv_b.queue_free()
	await process_frame
	print("ORB CAP TEST: %d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)
