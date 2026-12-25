extends SceneTree
## Richten (19-10-2026, Switch-test 4, punt m) [B] PlayerInput.MovementInput (aiming), CrosshairUi, ProjectileSniper/
## ProjectileShotgun.GetAttackDir.
##   Godot_v4.7.2-stable_win64_console.exe --headless --fixed-fps 60 --path . --script res://scripts/tools/test_aim.gd -- --no-save
##   (ook met --low-end: de zoektocht in stukken langs de straal)
##  1  Fox zonder wapen met hasCrosshair: 'aim' doet niets, geen vizier (geen kosten).
##  2  Sniper erbij: hasAimableWeapon; Hold Aim 0: indrukken wisselt (aan, blijft aan, uit); Hold Aim 1: alleen vasthouden.
##  3  vizier: alleen zichtbaar bij richten, op het vizierpunt (crosshair_height), schaal = crosshair_size, alfa =
##     crosshair_alpha; gewenste maat 40 stil / 50 lopen (> 5 m/s) / 65 in de lucht (niet gehurkt); de maat loopt naar 40.
##  4  Sniper zonder richten: automatisch doel (zoals EnemyTargeting.GetEnemy, naar de voeten).
##  5  Sniper met richten: naar de vijand onder het vizier (niet naar het automatische doel); de vizier-kleur rood.
##  6  Sniper met richten zonder vijand op de straal: naar het raakpunt op de grond (SphereCast) vanaf de schietplek.
##  7  Shotgun met richten: ook naar de vijand onder het vizier (SphereCast 1,0).
##  8  een vijand ACHTER de camera op het verlengde van de straal telt niet (SphereCast/Raycast gaan alleen vooruit):
##     rekenproef op _best_on_ray, en in de run: geen treffer, de kogel gaat niet achteruit, het vizier blijft wit.
## Exit 0 = alles PASS.

var passed := 0
var failed := 0
var run: Node
var my_time: Node
var settings: Node
var player: Node3D
var aim: RefCounted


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


func _press(on: bool) -> void:
	if on:
		Input.action_press("aim")
	else:
		Input.action_release("aim")
	await _frames(2)


## Een projectiel van het wapen zoals WeaponAttack.spawn_projectile het maakt (zonder aanval: geen effect).
func _shoot(wid: String) -> Node3D:
	var inv: Node = run.get("inventory")
	var w: Object = inv.call("get_weapon", wid)
	var rt: Node = w.get("runtime")
	var cls: Variant = (rt.get("projectile_script") as GDScript).get_script_constant_map().get(rt.get("projectile_class"))
	var p: Node3D = cls.new()
	var cfx: GDScript = load("res://scripts/combat/combat_fx.gd")
	(cfx.call("root") as Node).add_child(p)
	var cb: GDScript = load("res://scripts/combat/combat.gd")
	p.global_position = (cb.call("player_center") as Vector3) + Vector3(0, 0.6, 0)
	p.basis = cb.call("player_orientation")
	p.call("setup", w, null, 0)
	return p


## De camera zo draaien dat de vizier-straal door target gaat (een paar stappen; look_smoothing 0).
func _aim_at(target: Vector3) -> float:
	player.set("look_smoothing", 0.0)
	var err := INF
	for i in 8:
		var ray: Array = aim.call("camera_ray")
		var o: Vector3 = ray[0]
		var d: Vector3 = ray[1]
		var v := (target - o).normalized()
		var yaw_v := rad_to_deg(atan2(-v.x, v.z))
		var yaw_d := rad_to_deg(atan2(-d.x, d.z))
		var dy := wrapf(yaw_v - yaw_d, -180.0, 180.0)
		var dp := -(rad_to_deg(asin(clampf(v.y, -1.0, 1.0))) - rad_to_deg(asin(clampf(d.y, -1.0, 1.0))))
		player.call("add_look", dy, dp)
		await _frames(2)
		var r2: Array = aim.call("camera_ray")
		var o2: Vector3 = r2[0]
		var d2: Vector3 = r2[1]
		var t := (target - o2).dot(d2)
		err = (o2 + d2 * t).distance_to(target)
		if err < 0.02:
			break
	return err


func _hdir(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z).normalized()


func _go() -> void:
	await process_frame
	run = root.get_node("Run")
	my_time = root.get_node("MyTime")
	settings = root.get_node("Settings")
	run.set("autotest", true)
	run.call_deferred("start_new_run", "Fox", "MapForest", 0)
	var w0 := Time.get_ticks_msec()
	var stage: Node = null
	while Time.get_ticks_msec() - w0 < 120000:
		var st: Variant = run.get("stage")
		if st is Node and is_instance_valid(st) and st.get("player") != null and st.get("ui") != null:
			stage = st
			break
		await process_frame
	if stage == null:
		check("stage geladen", false)
		_end()
		return
	w0 = Time.get_ticks_msec()
	while not bool(my_time.get("timers_running")) and Time.get_ticks_msec() - w0 < 120000:
		await process_frame
	await _frames(5)
	player = stage.get("player")
	aim = player.get("aim")
	var em: Node = stage.get("enemies")
	player.set("test_input", {"x": 0.0, "y": 0.0})
	settings.call("set_value", "hold_aim", 0)
	# 1 zonder wapen met hasCrosshair
	await _press(true)
	await _press(false)
	check("1 Fox: geen hasAimableWeapon, 'aim' doet niets, geen vizier", aim != null and not bool(aim.get("has_aimable"))
		and not bool(aim.get("aiming")) and aim.get("ui") == null)
	# 2 Sniper erbij; Hold Aim 0 = wisselen
	(run.get("inventory") as Node).call("add_weapon", "Sniper")
	await _frames(1)
	check("2 Sniper: hasAimableWeapon", bool(aim.get("has_aimable")))
	player.set("test_input", {})            # echte invoer (richten leest de invoer, de beweging blijft 0)
	await _press(true)
	var on1 := bool(aim.get("aiming"))
	await _press(false)
	var on2 := bool(aim.get("aiming"))
	await _press(true)
	var on3 := bool(aim.get("aiming"))
	await _press(false)
	check("2 Hold Aim 0: indrukken wisselt (%s, %s, %s)" % [on1, on2, on3], on1 and on2 and not on3)
	settings.call("set_value", "hold_aim", 1)
	await _press(true)
	var h1 := bool(aim.get("aiming"))
	await _press(false)
	var h2 := bool(aim.get("aiming"))
	check("2 Hold Aim 1: alleen vasthouden (%s, %s)" % [h1, h2], h1 and not h2)
	# 3 vizier
	await _press(true)
	var ui: Control = aim.get("ui")
	var hud: Variant = (stage.get("ui") as Node).get("hud")
	check("3 vizier in de HUD, zichtbaar bij richten", ui != null and ui.get_parent() == hud and ui.visible)
	await _frames(90)
	var sz: float = ui.get("size_now")
	check("3 stil op de grond: maat loopt naar 40 (%.2f)" % sz, absf(sz - 40.0) < 0.6)
	var vs := ui.get_viewport().get_visible_rect().size
	var sp: Vector2 = aim.call("screen_point", vs)
	var at := ui.get_global_transform_with_canvas().origin
	var want_y := vs.y - ((0.5 - 0.05) * 0.5 + 0.05) * vs.y * 0.5 - vs.y * 0.5
	check("3 op het vizierpunt (%.1f, %.1f) = (%.1f, %.1f), y van crosshair_height 0,5" % [at.x, at.y, sp.x, sp.y],
		at.distance_to(sp) < 0.6 and absf(sp.y - want_y) < 0.01 and absf(sp.x - vs.x * 0.5) < 0.01)
	settings.call("set_value", "crosshair_size", 1.5)
	settings.call("set_value", "crosshair_alpha", 0.5)
	await _frames(1)
	check("3 crosshair_size en crosshair_alpha live (%.2f, %.2f)" % [ui.scale.x, ui.modulate.a],
		is_equal_approx(ui.scale.x, 1.5) and is_equal_approx(ui.modulate.a, 0.5))
	settings.call("set_value", "crosshair_size", 0.9)
	settings.call("set_value", "crosshair_alpha", 1.0)
	var keep_v: Vector3 = player.get("_v")
	var keep_g: bool = player.get("grounded")
	player.set("_v", Vector3(8, 0, 0))
	var d_move: float = ui.call("desired_size")
	player.set("_v", Vector3.ZERO)
	var d_still: float = ui.call("desired_size")
	player.set("grounded", false)
	var d_air: float = ui.call("desired_size")
	player.set("crouch_state", 1)
	var d_air_crouch: float = ui.call("desired_size")
	player.set("crouch_state", 0)
	player.set("grounded", keep_g)
	player.set("_v", keep_v)
	check("3 gewenste maat: stil %.0f, lopen %.0f, lucht %.0f, lucht gehurkt %.0f" % [d_still, d_move, d_air, d_air_crouch],
		d_still == 40.0 and d_move == 50.0 and d_air == 65.0 and d_air_crouch == 40.0)
	await _press(false)
	check("3 los (Hold Aim 1): vizier weg", not ui.visible and not bool(aim.get("aiming")))
	# 4 Sniper zonder richten: automatisch doel
	var pf: Vector3 = player.call("feet_position")
	var right: Vector3 = player.call("right_from_yaw", float(player.get("yaw")))
	var fwd: Vector3 = player.call("get_model_forward")
	fwd = Vector3(fwd.x, 0, fwd.z).normalized()
	var e1: int = em.call("spawn", "GoblinWeak", pf + fwd * 8.0 + right * 2.0)
	var e2: int = em.call("spawn", "GoblinTank", pf + fwd * 14.0 - right * 7.0)
	# eerst de aankomst (EnemySpawnFx: tijdens het teleporteren geen botsvorm), dan alles stil (Tijdstop)
	var wt := 0
	while wt < 600 and (int(em.state[em.id_to_slot(e1)]) == 1 or int(em.state[em.id_to_slot(e2)]) == 1):
		await physics_frame
		wt += 1
	em.call("time_freeze", 300.0)
	await _frames(10)
	var et: GDScript = load("res://scripts/combat/enemy_targeting.gd")
	var cb: GDScript = load("res://scripts/combat/combat.gd")
	# het doel vóór het schot (de kogel kan de vijand doden)
	var wu: GDScript = load("res://scripts/combat/weapon_utility.gd")
	var sw: Object = (run.get("inventory") as Node).call("get_weapon", "Sniper")
	var shoot_pos: Vector3 = (cb.call("player_center") as Vector3) + Vector3(0, 0.6, 0)
	var pick: int = et.call("get_enemy", shoot_pos, float(wu.call("weapon_range", sw)), 0,
		bool((sw.get("data") as Dictionary).get("useVision", true)))
	var want: Vector3 = ((cb.call("enemy_feet", pick) as Vector3) - (cb.call("player_feet") as Vector3)).normalized() if pick >= 0 		else cb.call("player_forward")
	var s0 := _shoot("Sniper")
	var bd0: Vector3 = s0.get("bullet_dir")
	check("4 zonder richten: automatisch doel (%s)" % ("vijand %d" % pick if pick >= 0 else "vooruit"),
		bd0.distance_to(want) < 1e-3 and e1 >= 0 and pick >= 0)
	# 5 met richten: de vijand onder het vizier (de camera draait naar het midden van de tweede vijand)
	var err := await _aim_at(cb.call("enemy_center", e2))
	check("5 camera gericht op de tweede vijand (%.3f m naast de straal)" % err, err < 0.1)
	var space := player.get_world_3d().direct_space_state
	settings.call("set_value", "hold_aim", 0)
	await _press(true)
	await _press(false)
	await physics_frame
	await physics_frame
	await _frames(1)
	var ui2: Control = aim.get("ui")
	check("5 vizier rood boven de vijand (hover %d, vijand %d)" % [int(ui2.get("hover_id")), e2], int(ui2.get("hover_id")) == e2
		and (ui2.get("tint") as Color).is_equal_approx(Color(1.0, 0.12735849618911743, 0.12735849618911743, 1.0)))
	var to_e2 := (cb.call("enemy_center", e2) as Vector3) - (cb.call("player_feet") as Vector3)
	var to_e1 := want                        # het automatische doel van stap 4 (de vijand kan intussen dood zijn)
	var ef2: Vector3 = cb.call("enemy_feet", e2)
	# 7 Shotgun eerst (de kogel van de Sniper kan de vijand doden)
	(run.get("inventory") as Node).call("add_weapon", "Shotgun")
	await _frames(1)
	var sg := _shoot("Shotgun")
	var pc: Vector3 = cb.call("player_center")
	var sgd := (sg.global_position - pc - Vector3(0, 0.6, 0)).normalized()
	var a3 := rad_to_deg(absf(_hdir(sgd).angle_to(_hdir(to_e2))))
	check("7 Shotgun met richten: naar de vijand onder het vizier (%.1f graden)" % a3, a3 < 6.0)
	var s1 := _shoot("Sniper")
	var bd1: Vector3 = s1.get("bullet_dir")
	var a2 := rad_to_deg(absf(_hdir(bd1).angle_to(_hdir(to_e2))))
	var a1 := rad_to_deg(absf(_hdir(bd1).angle_to(_hdir(to_e1))))
	check("5 Sniper met richten: naar de vijand onder het vizier (%.1f graden; automatisch doel %.1f graden ernaast)" % [a2, a1],
		bool(aim.get("aiming")) and a2 < 6.0 and a1 > 15.0)
	var want_y2 := (ef2.y - (cb.call("player_feet") as Vector3).y)
	var hl := Vector2(bd1.x, bd1.z).length()
	var hl2 := Vector2(to_e2.x, to_e2.z).length()
	check("5 hoogte naar de voeten van de vijand (dy/dxz %.3f, verwacht %.3f)" % [bd1.y / maxf(hl, 1e-6), want_y2 / maxf(hl2, 1e-6)],
		absf(bd1.y / maxf(hl, 1e-6) - want_y2 / maxf(hl2, 1e-6)) < 0.08)
	# 6 zonder vijand op de straal: de grond
	for id in [e2]:
		if bool(em.call("is_alive", id)):
			em.call("damage", id, {"damage": 1e9, "source": "test", "flags": 5})
	await physics_frame
	await _frames(1)
	var ray2: Array = aim.call("camera_ray")
	var s2 := _shoot("Sniper")
	var bd2: Vector3 = s2.get("bullet_dir")
	var sq := PhysicsShapeQueryParameters3D.new()
	var sph := SphereShape3D.new()
	sph.radius = float(s2.get("radius"))
	sq.shape = sph
	sq.collision_mask = 4352
	sq.transform = Transform3D(Basis.IDENTITY, ray2[0])
	sq.motion = (ray2[1] as Vector3) * 999.0
	var cm := space.cast_motion(sq)
	var gp := Vector3.ZERO
	if cm.size() == 2 and float(cm[1]) < 1.0:
		sq.transform = Transform3D(Basis.IDENTITY, (ray2[0] as Vector3) + sq.motion * float(cm[1]))
		sq.motion = Vector3.ZERO
		gp = space.get_rest_info(sq).get("point", Vector3.ZERO)
	var want6 := (gp - (cb.call("player_center") as Vector3) - Vector3(0, 0.6, 0)).normalized()
	check("6 zonder vijand op de straal: naar het raakpunt op de grond (%.2f graden)" % rad_to_deg(bd2.angle_to(want6)),
		gp != Vector3.ZERO and rad_to_deg(bd2.angle_to(want6)) < 0.5)
	await physics_frame
	await physics_frame
	await _frames(1)
	check("6 vizier weer wit", (ui2.get("tint") as Color).is_equal_approx(Color.WHITE))
	await _behind(em, cb, ui2)
	var low: bool = aim.get("low_end")
	print("INFO low_end=%s, vijand-toetsen %d, getoetste vijanden %d" % [low, int(aim.get("_stats_casts")), int(aim.get("_stats_checked"))])
	await _press(true)
	await _press(false)
	_end()


## 8: een vijand achter de camera op het verlengde van de vizier-straal (review golf 2: gaf t = 0 en een schot naar
## achteren). Eerst een rekenproef op _best_on_ray (dezelfde functie voor pc en LOW_END), dan in de run.
func _behind(em: Node, cb: GDScript, ui2: Control) -> void:
	var one := PackedInt32Array([0])
	var two := PackedInt32Array([0, 1])
	var l2 := PackedByteArray([1, 1])
	var s2 := PackedByteArray([0, 0])
	var r2 := PackedFloat32Array([0.5, 0.5])
	var h2 := PackedFloat32Array([2.0, 2.0])
	var c2 := PackedFloat32Array([1.0, 1.0])
	var best: Array = [-1, 999.0]
	aim.call("_best_on_ray", two, l2, s2, PackedVector3Array([Vector3(0, -1, -5), Vector3(0, -1, 10)]), r2, h2, c2,
		Vector3.ZERO, Vector3(0, 0, 1), 0.0, best)
	var front_ok := int(best[0]) == 1 and absf(float(best[1]) - 9.5) < 1e-4
	var res: Array = []
	for z in [-0.9, -5.0, -20.0]:
		var b: Array = [-1, 999.0]
		aim.call("_best_on_ray", one, l2, s2, PackedVector3Array([Vector3(0, -1, z)]), r2, h2, c2, Vector3.ZERO,
			Vector3(0, 0, 1), 0.3, b)
		res.append(int(b[0]))
	# schuin omhoog kijken: het verlengde naar achteren gaat omlaag, door een vijand op de grond (zoals de proef)
	var dt := Vector3(0, sin(deg_to_rad(10.0)), cos(deg_to_rad(10.0)))
	var b3: Array = [-1, 999.0]
	aim.call("_best_on_ray", one, l2, s2, PackedVector3Array([Vector3(0, 0, -8)]), PackedFloat32Array([0.6]), h2,
		c2, Vector3(0, 2.5, 0), dt, 0.3, b3)
	res.append(int(b3[0]))
	check("8 rekenproef: voor t = %.3f (9,5), achter geen treffer (%s)" % [float(best[1]), res],
		front_ok and res == [-1, -1, -1, -1])
	# in de run: camera schuin omhoog, een vijand op de grond achter de camera op het verlengde van de straal
	for id in em.get("alive"):
		var eid: int = em.slot_to_id(id)
		if bool(em.call("is_alive", eid)):
			em.call("damage", eid, {"damage": 1e9, "source": "test", "flags": 5})
	em.set("_time_freeze_until", 0.0)          # tijdens de Tijdstop wacht het teleporteren (de aankomst) [B]
	player.set("look_smoothing", 0.0)
	for i in 12:
		var rr: Array = aim.call("camera_ray")
		if (rr[1] as Vector3).y >= 0.2:
			break
		player.call("add_look", 0.0, -4.0)
		await _frames(2)
	var ray: Array = aim.call("camera_ray")
	var o: Vector3 = ray[0]
	var d: Vector3 = ray[1]
	var pf: Vector3 = player.call("feet_position")
	var k := clampf((o.y - (pf.y + 1.0)) / maxf(d.y, 0.05), 2.5, 8.0)
	var at := o - d * k
	var eb: int = em.call("spawn", "GoblinWeak", Vector3(at.x, pf.y, at.z))
	em.call("make_invulnerable", eb, true)     # de wapens schieten automatisch door: hij moet blijven staan
	var wt := 0
	while wt < 600 and eb >= 0 and int(em.state[em.id_to_slot(eb)]) == 1:
		await physics_frame
		wt += 1
	em.call("time_freeze", 300.0)
	await _frames(3)
	# de camera bijstellen tot het verlengde door het midden van de vijand gaat; de camera draait om de speler en zakt
	# bij omhoog kijken, dus in kleine stappen (een hele stap schiet ~2,5 x door)
	var ec: Vector3 = cb.call("enemy_center", eb)
	for i in 12:
		ray = aim.call("camera_ray")
		o = ray[0]
		d = ray[1]
		if (o + d * (ec - o).dot(d)).distance_to(ec) < 0.1:
			break
		var v := (o - ec).normalized()
		var dy := wrapf(rad_to_deg(atan2(-v.x, v.z)) - rad_to_deg(atan2(-d.x, d.z)), -180.0, 180.0)
		var dp := -(rad_to_deg(asin(clampf(v.y, -1.0, 1.0))) - rad_to_deg(asin(clampf(d.y, -1.0, 1.0))))
		player.call("add_look", dy * 0.35, dp * 0.35)
		await _frames(2)
	ray = aim.call("camera_ray")
	o = ray[0]
	d = ray[1]
	var tq := (ec - o).dot(d)
	var off := (o + d * tq).distance_to(ec)
	var er: float = em.call("get_radius", eb)
	check("8 opzet: vijand %d achter de camera (t %.2f m) op het verlengde (%.2f m naast de lijn, straal %.2f)"
		% [eb, tq, off, er], eb >= 0 and tq < -er - 0.5 and off < er)
	var h_ray: Array = aim.call("ray_enemy", o, d, 0.0)
	var h_cast: Array = aim.call("ray_enemy", o, d, 0.3)
	var ad: Variant = aim.call("attack_dir", 0.3, (cb.call("player_center") as Vector3) + Vector3(0, 0.6, 0))
	var ang := 180.0
	if ad is Vector3:
		ang = rad_to_deg(_hdir(ad).angle_to(_hdir(d)))
	check("8 achter de camera: geen treffer (straal %s, bol 0,3 %s), schot vooruit (%.1f graden)" % [h_ray, h_cast, absf(ang)],
		(h_ray.is_empty() or int(h_ray[0]) != eb) and (h_cast.is_empty() or int(h_cast[0]) != eb) and absf(ang) < 90.0)
	await physics_frame
	await physics_frame
	await _frames(1)
	# (andere vijanden kunnen intussen opkomen: alleen deze telt)
	check("8 vizier niet rood op de vijand achter de camera (hover %d, vijand %d)" % [int(ui2.get("hover_id")), eb],
		int(ui2.get("hover_id")) != eb)


func _end() -> void:
	Input.action_release("aim")
	print("TEST aim: %d PASS, %d FAIL" % [passed, failed])
	quit(0 if failed == 0 else 1)
