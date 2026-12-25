extends SceneTree
## Zweven (19-10-2026, Switch-test 4): Float (Birdo) en Hoarder (Roberto) [B] PassiveAbilityFloating.Tick,
## PassiveAbilityHoarder.MovementTick, PlayerMovement.CanFloat.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_float.gd -- --no-save
##  1  Birdo houdt springen vast in de lucht: op de passive-tik (na MovementTick, vóór de natuurkundestap) is vy = -2;
##     na de stap -2 - (19,62 + 11) x 0,02 = -2,6124 (zwaartekracht en extra zwaartekracht komen er in de stap bij, zoals
##     AddForce bij PhysX). Zou de snelheid na de stap gezet worden, dan was hij -2,0: zo is de tik ook getoetst.
##  2  Birdo laat springen los: gewone val (vy < -5 na 0,4 s); weer vasthouden: weer -2.
##  3  CanFloat: niet op de grond, niet vlak na een sprong (resetJumpCounter <= 3), niet bij vy >= -0,5.
##  4  Roberto (Hoarder): valsnelheid hoogstens 12 (na de stap -12,6124); stijgen met springen vast: +0,33 m/s per tik
##     (Impulse), dus vy daalt per tik 0,2824 in plaats van 0,6124.
##  5  Fox: geen zweven, vrije val voorbij -12,7.
## Exit 0 = alles PASS.

const PLAYER_SCENE := "res://scenes/player/player.tscn"
const PASSIVES := "res://scripts/progression/passives/passives.gd"
const STEP := 0.6124                     # (19,62 + 11) x 0,02

var passed := 0
var failed := 0
var holder: Node3D
var run: Node
var hook_vy: Array = []                  # vy op de passive-tik (na de passive)
var post_vy: Array = []                  # vy na de natuurkundestap


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


func _ticks(n: int) -> void:
	for i in n:
		await physics_frame


func _make(character: String, passive: String) -> Array:
	run.set("character", character)
	var p: CharacterBody3D = (load(PLAYER_SCENE) as PackedScene).instantiate()
	p.name = "Player_" + character
	holder.add_child(p)
	p.set("map_bounds_lower_y", -500.0)
	p.call("teleport_to", Vector3(0, 200, 0))
	var pa: Variant = null
	if passive != "":
		pa = (load(PASSIVES) as GDScript).call("create", passive, {})
		pa.call("attach_player", p)
	p.call("add_movement_tick", func(pl: Node) -> void: hook_vy.append(float(pl.call("get_velocity_y"))))
	p.set("test_input", {"hold_jump": true})
	return [p, pa]


func _record(p: Node, n: int) -> void:
	hook_vy.clear()
	post_vy.clear()
	for i in n:
		await physics_frame
		post_vy.append(float(p.call("get_velocity_y")))


func _go() -> void:
	await process_frame
	run = root.get_node("Run")
	holder = Node3D.new()
	holder.name = "FloatTest"
	root.add_child(holder)
	current_scene = holder
	var ground := StaticBody3D.new()
	ground.collision_layer = 1 << 8
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(400, 1, 400)
	cs.shape = bs
	ground.add_child(cs)
	ground.position = Vector3(0, -0.5, 0)
	holder.add_child(ground)
	await physics_frame
	# 1 Birdo
	var bp: Array = _make("Birdo", "Float")
	var p: Node = bp[0]
	p.set("in_holding_jump", true)
	await _record(p, 40)
	var hook_ok := true
	var post_ok := true
	for i in range(6, mini(hook_vy.size(), post_vy.size())):
		hook_ok = hook_ok and absf(float(hook_vy[i]) - (-2.0)) < 1e-4
		post_ok = post_ok and absf(float(post_vy[i]) - (-2.0 - STEP)) < 1e-3
	check("1 Birdo: vy = -2 op de passive-tik", hook_vy.size() >= 30 and hook_ok, str(hook_vy.slice(0, 8)))
	check("1 Birdo: na de stap -2,6124 (zwaartekracht in de stap, dus de juiste tik)", post_ok, str(post_vy.slice(4, 8)))
	var y0: float = (p as Node3D).global_position.y
	await _ticks(50)
	var dy: float = y0 - (p as Node3D).global_position.y
	check("1 Birdo daalt ~2,61 m/s (%.3f m in 1 s)" % dy, absf(dy - (2.0 + STEP)) < 0.05)
	# 2 loslaten en weer vasthouden
	p.set("in_holding_jump", false)
	await _record(p, 20)
	check("2 Birdo laat los: gewone val (%.2f)" % float(post_vy.back()), float(post_vy.back()) < -5.0)
	p.set("in_holding_jump", true)
	await _record(p, 3)
	check("2 weer vasthouden: weer -2 (%.3f)" % float(hook_vy.back()), absf(float(hook_vy.back()) + 2.0) < 1e-4)
	# 3 CanFloat-voorwaarden
	p.set("reset_jump_counter", 2)
	var no_jc := not bool(p.call("can_float"))
	p.set("reset_jump_counter", 10)
	p.call("set_velocity_y", -0.4)
	var no_slow := not bool(p.call("can_float"))
	p.call("set_velocity_y", -3.0)
	var yes := bool(p.call("can_float"))
	p.set("jumping", true)
	var no_jump := not bool(p.call("can_float"))
	p.set("jumping", false)
	p.call("teleport_to", Vector3(0, 0.02, 0))
	await _ticks(3)
	p.call("set_velocity_y", -3.0)
	var no_ground := not bool(p.call("can_float"))
	check("3 CanFloat: na sprong %s, vy -0,4 %s, in de lucht %s, jumping %s, op de grond %s" % [no_jc, no_slow, yes, no_jump, no_ground],
		no_jc and no_slow and yes and no_jump and no_ground)
	p.queue_free()
	await _ticks(2)
	# 4 Roberto (Hoarder)
	var rp: Array = _make("Roberto", "Hoarder")
	p = rp[0]
	p.set("in_holding_jump", true)
	await _record(p, 80)
	var min_post := 0.0
	for v in post_vy:
		min_post = minf(min_post, float(v))
	check("4 Roberto: valsnelheid hoogstens 12 (na de stap %.4f)" % min_post, absf(min_post - (-12.0 - STEP)) < 1e-3)
	# stijgen: vy = +10 met springen vast
	p.call("set_velocity_y", 10.0)
	await _record(p, 4)
	var d_hold := float(post_vy[2]) - float(post_vy[3])
	p.set("in_holding_jump", false)
	p.call("set_velocity_y", 10.0)
	await _record(p, 4)
	var d_free := float(post_vy[2]) - float(post_vy[3])
	check("4 Roberto stijgt met springen vast: -%.4f per tik (los -%.4f)" % [d_hold, d_free],
		absf(d_hold - (STEP - 0.33)) < 1e-3 and absf(d_free - STEP) < 1e-3)
	p.queue_free()
	await _ticks(2)
	# 5 Fox: geen zweven
	var fp: Array = _make("Fox", "")
	p = fp[0]
	p.set("in_holding_jump", true)
	await _record(p, 40)
	check("5 Fox: geen zweven, vrije val (%.2f)" % float(post_vy.back()), float(post_vy.back()) < -12.7)
	p.queue_free()
	await _ticks(2)
	print("TEST float: %d PASS, %d FAIL" % [passed, failed])
	quit(0 if failed == 0 else 1)
