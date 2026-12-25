extends Node3D
## Testscène voor de speler: vlakke grond, helling, muur, plateau met rand, rail (Rail1), springplank, ladder.
## Losse scène: speelbaar (WASD, spatie, Ctrl, muis).
## Meten (headless, 1 tick per beeld):
##   godot --headless --path . res://scenes/player/test_player.tscn --fixed-fps 50 -- --measure
## Screenshots (zichtbaar venster buiten beeld):
##   godot --path . --position -3000,100 res://scenes/player/test_player.tscn --fixed-fps 50 -- --shots <map>
## Drukt "gemeten tegen voorspeld" (doc 6 §9) af.
## Tijdstap (plan30 T1): ook op 30 Hz, met dezelfde 1 tick per beeld:
##   godot --headless --path . res://scenes/player/test_player.tscn --fixed-fps 30 -- --measure --tick-hz 30
## Op 50 Hz zijn de toetsen precies die van eerst; op een andere stap tellen ze in seconden met één echte tik speling.

const SHOT := preload("res://scripts/tools/shot.gd")   # schermfoto in sRGB (2D mengt lineair)
const PLAYER_SCENE := "res://scenes/player/player.tscn"
const RAIL1 := "res://assets/mb/prefabs/sharedassets2.assets/Rail1.tscn"
const GROUND_LAYER := 1 << 8
const OBJECT_LAYER := 1 << 12

var player: CharacterBody3D = null
var rail_root: Node3D = null
var results: Array = []
var _floor_contact := false


func _ready() -> void:
	var a := OS.get_cmdline_user_args()
	if "--character" in a and a.find("--character") + 1 < a.size():
		Run.character = a[a.find("--character") + 1]
	_build_level()
	player = (load(PLAYER_SCENE) as PackedScene).instantiate()
	player.name = "Player"
	add_child(player)
	player.teleport_to(Vector3(0, 0, 0))
	player.map_bounds_lower_y = -50.0
	var args := OS.get_cmdline_user_args()
	if "--measure" in args and Run.character == "Monke":
		_measure_monke.call_deferred()
	elif "--measure" in args:
		_measure.call_deferred()
	elif "--shots" in args:
		var i := args.find("--shots")
		var dir := args[i + 1] if i + 1 < args.size() else "user://shots"
		_shots.call_deferred(dir)


# =====================================================================================
# Level
# =====================================================================================

func _build_level() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.45, 0.7, 0.85)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.75, 0.75)
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -30, 0)
	sun.shadow_enabled = true
	add_child(sun)
	# grond (laag Ground)
	_box("Ground", Vector3(0, -0.5, 0), Vector3(400, 1, 400), GROUND_LAYER, Color(0.35, 0.6, 0.3))
	# muur (laag Object)
	_box("Wall", Vector3(0, 5, 60), Vector3(30, 10, 1), OBJECT_LAYER, Color(0.6, 0.55, 0.5))
	# helling 20° (laag Ground)
	var ramp := _box("Ramp", Vector3(40, 0, 20), Vector3(10, 1, 30), GROUND_LAYER, Color(0.5, 0.45, 0.35))
	ramp.rotation_degrees = Vector3(-20, 0, 0)
	# plateau met rand: bovenkant y = 6, rand bij z = 10 (loop naar +Z eraf)
	_box("Ledge", Vector3(-60, 3, -10), Vector3(20, 6, 40), GROUND_LAYER, Color(0.55, 0.5, 0.45))
	# rail (prefab Rail1 + Behaviours.attach)
	if ResourceLoader.exists(RAIL1):
		rail_root = (load(RAIL1) as PackedScene).instantiate()
		rail_root.position = Vector3(0, 0, -40)
		add_child(rail_root)
		Behaviours.attach(rail_root)
	# springplank: node met metadata zoals een omgezette prefab, Area3D-trigger op laag Object
	var pad := Node3D.new()
	pad.name = "JumpPad"
	pad.position = Vector3(30, 0, -10)
	pad.set_meta("mb", {"JumpPad": "level2#13917"})       # D/_components/JumpPad/JumpPad.json: force 35,5
	add_child(pad)
	var pad_mesh := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 1.2
	pm.bottom_radius = 1.2
	pm.height = 0.3
	pad_mesh.mesh = pm
	pad_mesh.position.y = 0.15
	pad.add_child(pad_mesh)
	var area := Area3D.new()
	area.collision_layer = OBJECT_LAYER
	area.collision_mask = 1 << 7
	var acs := CollisionShape3D.new()
	var abox := BoxShape3D.new()
	abox.size = Vector3(2.4, 0.6, 2.4)
	acs.shape = abox
	acs.position.y = 0.3
	area.add_child(acs)
	pad.add_child(area)
	Behaviours.attach(pad)
	# ladder: vlak achter de ladder, voorkant (+Z) wijst van de muur af
	_box("LadderWall", Vector3(-20, 6, 30.6), Vector3(6, 12, 1), OBJECT_LAYER, Color(0.45, 0.4, 0.35))
	var lad := Node3D.new()
	lad.name = "Ladder"
	lad.position = Vector3(-20, 6, 30)
	lad.rotation_degrees = Vector3(0, 180, 0)          # +Z (Unity-vooruit) wijst naar −Z, weg van de muur
	lad.set_meta("mb", {"Ladder": "level1#7577"})
	add_child(lad)
	var larea := Area3D.new()
	larea.collision_layer = 1 << 9
	larea.collision_mask = 1 << 7
	var lcs := CollisionShape3D.new()
	var lbox := BoxShape3D.new()
	lbox.size = Vector3(2.0, 12.0, 1.5)
	lcs.shape = lbox
	lcs.position = Vector3(0, 0, 0)
	larea.add_child(lcs)
	lad.add_child(larea)
	Behaviours.attach(lad)


func _box(n: String, pos: Vector3, size: Vector3, layer: int, col: Color) -> StaticBody3D:
	var b := StaticBody3D.new()
	b.name = n
	b.collision_layer = layer
	b.collision_mask = 0
	b.position = pos
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	b.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mi.material_override = mat
	b.add_child(mi)
	add_child(b)
	return b


# =====================================================================================
# Hulpjes
# =====================================================================================

func _ticks(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _base_stats() -> void:
	PlayerStats.reset()


func _fox_stats() -> void:
	PlayerStats.reset()
	PlayerStats.set_source("character", Data.so("CharacterData", "Fox").get("statModifiers", []))


func _reset_at(feet: Vector3, yaw := 0.0) -> void:
	player.test_set_axes(0, 0)
	player.test_set_slide(false)
	player._set_look_unity(yaw, 10.0)
	player.teleport_to(feet)
	player.crouch_state = 0
	player.push_multiplier = 1.0
	player.pushed = false
	await _ticks(30)


## Tijdstap: een aantal echte tikken tegen een venster in 50 Hz-tikken. Op 50 Hz precies de oude toets; anders: overlapt
## de tijd die n echte tikken aanduiden ((n - 1) .. n tikken) met die van het venster ((lo - 1) .. hi 50 Hz-tikken)?
func _tk_ok(n: int, lo50: int, hi50: int) -> bool:
	if MyTime.hz == 50:
		return n >= lo50 and n <= hi50
	var dt := MyTime.tick_dt
	return float(n - 1) * dt < float(hi50) * 0.02 - 1e-6 and float(n) * dt > float(lo50 - 1) * 0.02 + 1e-6


## Tijdstap: een tijd-toets met één echte tik extra speling (op 50 Hz precies de oude marge).
func _tol(m: float) -> float:
	return m if MyTime.hz == 50 else m + MyTime.tick_dt


## Tijdstap: wacht tot de 50 Hz-fase van MyTime weer vooraan staat (op 50 Hz meteen), zodat een droge run en de proeven
## op dezelfde echte tikken landen.
func _align50() -> void:
	while MyTime.hz != 50 and MyTime._acc50 != 0:
		await _ticks(1)


func _hspeed() -> float:
	return Vector2(player.velocity.x, player.velocity.z).length()


func _row(what: String, measured: String, predicted: String, ok: bool) -> void:
	results.append([what, measured, predicted, "ok" if ok else "AFWIJKING"])
	print("MEASURE | %-38s | gemeten %-28s | voorspeld %-28s | %s" % [what, measured, predicted, "ok" if ok else "AFWIJKING"])


func _floor_contact_now() -> bool:
	for id in player._touching:
		var o := instance_from_id(id)
		if o is CollisionObject3D and ((o as CollisionObject3D).collision_layer & player.GROUND_MASK):
			return true
	return false


# =====================================================================================
# Metingen (doc 6 §9)
# =====================================================================================

func _measure() -> void:
	await _ticks(5)
	_base_stats()
	print("MEASURE start (basis-stats: M = 1, JH = 7; Fox-collider r 0,7 h 3,85)")
	if MyTime.hz != 50:
		print("MEASURE tijdstap: natuurkunde %d Hz, speler %s" % [MyTime.hz, "in n50 stappen van 0,02 s" if MyTime.player_sub else "1 stap per tik"])

	# --- 1/2: versnelling en kruissnelheid ---
	await _reset_at(Vector3(-150, 0, -100))
	var speeds: Array = []
	player.test_set_axes(0, 1)
	var p0: Vector3 = player.global_position
	var t27 := -1
	var n_first := 1
	for i in roundi(4.0 / MyTime.tick_dt):
		await _ticks(1)
		if i == 0:
			n_first = MyTime.n50 if MyTime.player_sub else 1
		speeds.append(_hspeed())
		if t27 < 0 and player.global_position.distance_to(p0) >= 27.0:
			t27 = i + 1
	var first := speeds[0] as float
	var to10 := -1
	for i in speeds.size():
		if speeds[i] >= 9.999:
			to10 = i + 1
			break
	var pa: Vector3 = player.global_position
	await _ticks(roundi(2.0 / MyTime.tick_dt))
	var pb: Vector3 = player.global_position
	var cruise := Vector2(pb.x - pa.x, pb.z - pa.z).length() / 2.0
	var mn := 99.0
	var mx := 0.0
	for i in range(roundi(3.0 / MyTime.tick_dt), roundi(4.0 / MyTime.tick_dt)):
		mn = minf(mn, speeds[i])
		mx = maxf(mx, speeds[i])
	_row("versnelling 1e tick (m/s, m/s2)", "%.3f (%.1f m/s2)" % [first, first / (0.02 * n_first)], "1,08 (54)", absf(first / n_first - 1.08) < 0.02)
	_row("ticks tot 10 m/s", "%d = %.3f s" % [to10, to10 * MyTime.tick_dt], "10 = 0,20 s", _tk_ok(to10, 10, 10))
	_row("kruissnelheid (m/s)", "%.3f (min %.2f max %.2f)" % [cruise, mn, mx], "≈10,5 (10,0..11,08)", absf(cruise - 10.54) < 0.15)
	_row("27 m vanuit stilstand (beelden à 60/s)", "%d ticks = %.3f s = %.0f beelden" % [t27, t27 * MyTime.tick_dt, t27 * MyTime.tick_dt * 60.0], "154 (146..162)", t27 * MyTime.tick_dt * 60.0 >= 146 and t27 * MyTime.tick_dt * 60.0 <= 166)

	# --- 3: uitloop ---
	player.test_set_axes(0, 0)
	var ps: Vector3 = player.global_position
	var stop_t := -1
	for i in 60:
		await _ticks(1)
		if "--trace" in OS.get_cmdline_user_args():
			print("TRACE stop tick %d v=%s grounded=%s rcy=%d jl=%d kin=%s grav=%s" % [i + 1, player.velocity, player.grounded, player.ready_to_counter_y, player.just_landed_counter, player.is_kinematic, player.use_gravity])
		if _hspeed() < 0.001:
			stop_t = i + 1
			break
	var stop_d := Vector2(player.global_position.x - ps.x, player.global_position.z - ps.z).length()
	_row("uitloop: ticks tot stilstand", "%d = %.3f s" % [stop_t, stop_t * MyTime.tick_dt], "~10 = 0,20 s", _tk_ok(stop_t, 9, 12))
	_row("uitloop: afstand (m)", "%.2f" % stop_d, "~0,9", absf(stop_d - 0.9) < 0.25)

	# --- 4: sprong vlak ---
	await _reset_at(Vector3(-150, 0, -100))
	var y0: float = player.feet_position().y
	player.test_press_jump()
	var top := 0.0
	var top_t := 0
	var land_t := -1
	for i in 120:
		await _ticks(1)
		var h: float = player.feet_position().y - y0
		if h > top:
			top = h
			top_t = i + 1
		if i > 5 and h <= 0.02 and land_t < 0:
			land_t = i + 1
			break
	_row("sprong vlak JH 7: top (m)", "%.2f" % top, "≈3,7", absf(top - 3.7) < 0.15)
	_row("sprong vlak: top na (s)", "%.3f" % (top_t * MyTime.tick_dt), "≈0,50", absf(top_t * MyTime.tick_dt - 0.5) < _tol(0.06))
	_row("sprong vlak: luchttijd", "%d ticks = %.3f s = %.0f beelden" % [land_t, land_t * MyTime.tick_dt, land_t * MyTime.tick_dt * 60.0], "≈1,0 s = 60 beelden", absf(land_t * MyTime.tick_dt - 1.0) < _tol(0.08))

	# --- Fox (JH 8) ---
	_fox_stats()
	await _reset_at(Vector3(-150, 0, -100))
	y0 = player.feet_position().y
	player.test_press_jump()
	top = 0.0
	for i in 80:
		await _ticks(1)
		top = maxf(top, player.feet_position().y - y0)
	_row("sprong vlak Fox JH 8: top (m)", "%.2f" % top, "≈4,7 (+1 m per JH)", absf(top - 4.7) < 0.3)
	_base_stats()

	# --- 6: coyote-tijd ---
	var coyote := await _coyote_ticks()
	_row("coyote: ticks grounded na laatste contact", "%d = %.3f s" % [coyote[0], coyote[0] * MyTime.tick_dt], "6..7 ticks", _tk_ok(coyote[0], 6, 7))
	_row("coyote: laatste tick waarop springen lukt", "%d = %.3f s" % [coyote[1], coyote[1] * MyTime.tick_dt], "6..7 ticks (0,12..0,14 s)", _tk_ok(coyote[1], 6, 7))

	# --- 7: springbuffer ---
	var buf := await _jump_buffer()
	_row("springbuffer: max ticks vóór landing", "%d = %.3f s" % [buf, buf * MyTime.tick_dt], "jumping leeft 4 ticks", _tk_ok(buf, 2, 4))

	# --- 8: glijden ---
	await _reset_at(Vector3(-140, 0, -100))
	await _align50()
	player.test_set_axes(0, 1)
	await _ticks(roundi(1.6 / MyTime.tick_dt))
	player.test_set_slide(true)
	var sp: Vector3 = player.global_position
	var v_start := 0.0
	var slide_t := -1
	for i in 150:
		await _ticks(1)
		if i == 0:
			v_start = player.velocity.length()
		if player.crouch_state != 2:
			slide_t = i + 1
			break
	var slide_d := Vector2(player.global_position.x - sp.x, player.global_position.z - sp.z).length()
	player.test_set_slide(false)
	player.test_set_axes(0, 0)
	_row("glijden: beginsnelheid (m/s)", "%.2f" % v_start, "≈14,5 (14,0..15,1)", v_start > 13.9 and v_start < 15.2)
	# voorspelling uit doc 6 §9 bij v0 = 14,5; daarnaast uit de gemeten v0 (remming 5,4 m/s² = 0,108 per tick)
	var t_pred := (v_start - 8.0) / 5.4 + MyTime.tick_dt
	var d_pred := (v_start * v_start - 64.0) / 10.8
	_row("glijden: duur tot < 8 m/s", "%.3f s" % (slide_t * MyTime.tick_dt), "≈1,2 s (bij v0 %.2f: %.2f s)" % [v_start, t_pred], absf(slide_t * MyTime.tick_dt - t_pred) < _tol(0.05))
	_row("glijden: afstand", "%.2f m" % slide_d, "≈13,6 m (bij v0 %.2f: %.1f m)" % [v_start, d_pred], absf(slide_d - d_pred) < 0.8)

	# --- 9: rail ---
	if rail_root:
		var r: Node = _first_rail()
		var start_p: Vector3 = r.position_at(0.0)
		await _reset_at(start_p + Vector3(5, 0, 0) - Vector3(0, start_p.y, 0) + Vector3(0, 0, 3))
		player.teleport_to(start_p - Vector3(-0.2, 0, 0))
		player._v = Vector3(-10, 0, 0)
		var on_t := -1
		var off_t := -1
		var rs := 0.0
		var p_on := Vector3.ZERO
		for i in 200:
			await _ticks(1)
			if on_t < 0 and player.is_grinding():
				on_t = i
				rs = player.rail_speed
				p_on = player.global_position
			if on_t >= 0 and not player.is_grinding():
				off_t = i
				break
		var dur := (off_t - on_t) * MyTime.tick_dt
		_row("rail: snelheid (m/s)", "%.2f" % rs, "15 (max(1,5·10; |v|))", absf(rs - 15.0) < 0.01)
		_row("rail 1: lengte (m)", "%.2f" % r.length(), "27,0", absf(r.length() - 27.0) < 0.3)
		_row("rail 1: tijd op de rail", "%.2f s = %.0f beelden" % [dur, dur * 60.0], "1,8 s = 108 beelden", absf(dur - 1.8) < _tol(0.06))
		_row("rail: snelheid na afspringen-einde (y)", "%.2f" % player.velocity.y, "+5 omhoog (−g·dt)", absf(player.velocity.y - 4.6) < 0.5 if MyTime.hz == 50 \
				else (player.velocity.y < 5.1 and player.velocity.y > 4.1 - (player.GRAVITY + 11.0) * 0.02))
		player.test_set_axes(0, 0)

	# --- 12: valschade ---
	var fd := await _fall_damage_threshold()
	_row("valschade: drempel valhoogte (m)", "%.1f m (v %.1f m/s)" % [fd[0], fd[1]], "≈23 m (37 m/s)", absf(fd[0] - 23.0) < 1.5)
	var f66 := await _drop(71.5)
	_row("valschade bij ~66 m/s", "%d (v %.1f)" % [f66[0], f66[1]], "25 bij 66 m/s", f66[0] >= 24 and f66[0] <= 26)

	# --- 13: springplank ---
	await _reset_at(Vector3(30, 0, -16))
	player.test_set_axes(0, 1)
	var pad_top := 0.0
	var pad_y := 0.0
	for i in 250:
		await _ticks(1)
		if player.pushed and pad_y == 0.0:
			pad_y = 0.001
			player.test_set_axes(0, 0)
		if pad_y > 0.0:
			pad_top = maxf(pad_top, player.feet_position().y)
	_row("springplank 35,5: top (m)", "%.1f" % pad_top, "≈21,9", absf(pad_top - 21.9) < 1.0)

	# --- 11: ladder ---
	await _reset_at(Vector3(-20, 0, 25), 0.0)
	player.test_set_axes(0, 1)
	var lv := 0.0
	for i in 80:
		await _ticks(1)
		if player.on_ladder:
			lv = maxf(lv, player.velocity.y)
	player.test_set_axes(0, 0)
	_row("ladder: klimsnelheid na de stap (m/s)", "%.2f" % lv, "11 gezet; na de stap 11 − g·dt = 10,61", absf(lv - 10.6076) < 0.05)

	# --- 18: camera-afstand ---
	var cr: Node = player.camera_rig
	_row("camera: afstand bij start (m)", "%.2f" % cr.current_z, "12,0 (11 + fov-term 1)", absf(cr.current_z - 12.0) < 0.05)

	# --- schade en i-frames ---
	await _reset_at(Vector3(-150, 0, -100))
	var hb: Node = player.health
	hb.hp = 100
	hb.shield = 0.0
	var hits := 0
	var t0 := MyTime.tick
	player.health.take_damage({"damage": 10.0, "source": "Enemy", "flags": 1})
	var hp1: int = hb.hp
	var free_t := -1
	for i in 20:
		await _ticks(1)
		if hb.can_take_damage():
			free_t = i + 1
			break
	_row("schade 10 (armor 0): hp", str(hp1), "90", hp1 == 90)
	_row("i-frames na vijandklap (ticks)", "%d = %.3f s" % [free_t, free_t * MyTime.tick_dt], "3 (0,15 → 0,13 → 0,11 → ≤0,1)", _tk_ok(free_t, 3, 3))

	# --- schild: 6 s na de laatste schade, dan max(25; 2,5 · regen) per seconde ---
	PlayerStats.set_source("test_shield", [{"stat": "Shield", "modifyType": "Flat", "modification": 50.0}])
	await _ticks(1)
	hb.shield = 0.0
	hb.shield_recharge_at_time = MyTime.time + 6.0
	var t_s := 0
	while hb.shield <= 0.0 and t_s < 600:
		await _ticks(1)
		t_s += 1
	var s0: float = hb.shield
	await _ticks(roundi(1.0 / MyTime.tick_dt))
	_row("schild: herstel begint na (s)", "%.3f" % (t_s * MyTime.tick_dt), "6,0", absf(t_s * MyTime.tick_dt - 6.0) < _tol(0.05))
	_row("schild: herstel per seconde", "%.1f" % (hb.shield - s0), "25 (max(25; 2,5·10))", absf(hb.shield - s0 - 25.0) < 0.6)
	hb.shield = 50.0
	var hp_before: int = hb.hp
	player.health.take_damage({"damage": 30.0, "source": "Enemy", "flags": 1})
	_row("schade 30 op schild 50: schild / hp", "%d / %d" % [int(hb.shield), hb.hp], "20 / %d (hp blijft)" % hp_before, int(hb.shield) == 20 and hb.hp == hp_before)
	await _ticks(10)
	hb.shield = 10.0
	player.health.take_damage({"damage": 30.0, "source": "Enemy", "flags": 1})
	_row("schade 30 op schild 10: overschot", "schild %d, hp %d" % [int(hb.shield), hb.hp], "schild 0, hp %d (overschot verdwijnt)" % hp_before, int(hb.shield) == 0 and hb.hp == hp_before)
	PlayerStats.clear_source("test_shield")
	await _ticks(10)

	# --- regen: 10 per minuut = 1 HP per 6 s ---
	hb.hp = 50
	hb.update_regen_values()
	var t_r := 0
	while hb.hp == 50 and t_r < 600:
		await _ticks(1)
		t_r += 1
	_row("regen 10/min: eerste HP na (s)", "%.3f" % (t_r * MyTime.tick_dt), "6,0", absf(t_r * MyTime.tick_dt - 6.0) < _tol(0.05))

	# --- gif: 1 per seconde bij maxHP 100 (round(max(1; 0,01 · 100))) ---
	hb.hp = 80
	hb.add_status("Poison", 3.5)
	await _ticks(roundi(3.6 / MyTime.tick_dt))
	_row("gif 3,5 s bij maxHP 100: hp", str(hb.hp), "77 (3 tikken van 1)", hb.hp == 77)
	hb.statuses.clear()

	# --- LevelHp: level 3 → MaxHealth + 3 (Flat), verschil geneest mee ---
	hb.hp = 100
	Events.player_level_up.emit(3)
	await _ticks(1)
	_row("LevelHp level 3: max_hp / hp", "%d / %d" % [hb.max_hp, hb.hp], "103 / 103", hb.max_hp == 103 and hb.hp == 103)
	PlayerStats.clear_source("level_hp")
	await _ticks(1)

	# --- armor: raw 0,3 → 28,5 % ---
	PlayerStats.set_source("test_armor", [{"stat": "Armor", "modifyType": "Flat", "modification": 0.3}])
	await _ticks(20)
	hb.hp = 100
	player.health.take_damage({"damage": 100.0, "source": "Enemy", "flags": 1})
	_row("armor 0,3: schade 100 → hp", str(hb.hp), "28 (0,3 → 28,5 %; hp = int(100 − 71,46))", hb.hp == 28)
	PlayerStats.clear_source("test_armor")
	await _ticks(20)

	# --- buiten de kaart (VerifyPosition): terug naar de laatste grondpositie ---
	await _reset_at(Vector3(-150, 0, -60))
	var lg: Vector3 = player.last_grounded_position
	player.teleport_to(Vector3(-150, -70, -60))
	player.grounded = false
	await _ticks(3)
	_row("onder de kaart → laatste grondpositie", "%s" % str(player.global_position.round()), "%s" % str(lg.round()), player.global_position.distance_to(lg) < 0.5)

	# --- interactie: dichtstbijzijnde in groep "interactable", prompt, E ---
	await _reset_at(Vector3(-100, 0, -60))
	var it := _make_interactable(Vector3(-100, 0, -57))
	var prompts: Array = []
	var pcb := func(t: String): prompts.append(t)
	Events.interact_prompt.connect(pcb)
	await _ticks(2)
	player.in_interacting = true
	await _ticks(2)
	Events.interact_prompt.disconnect(pcb)
	_row("interactie: prompt + E", "prompts %s, used %s" % [str(prompts), str(it.get_meta("used", false))], "[\"[E] Test\"], true", prompts.size() >= 1 and prompts[0] == "[E] Test" and bool(it.get_meta("used", false)))
	it.queue_free()
	await _ticks(2)

	# --- dood: player_died meteen, pauze na 0,1 s, game_over na 0,1 + 2,0 s ---
	await _reset_at(Vector3(-150, 0, -100))
	var tl := {"died": -1.0, "paused": -1.0, "over": -1.0}
	var t_start := Time.get_ticks_msec()
	var frames := {"n": 0}
	var dcb := func(): tl["died"] = frames["n"] * MyTime.tick_dt
	var ocb := func(_v): tl["over"] = frames["n"] * MyTime.tick_dt
	Events.player_died.connect(dcb)
	Events.game_over.connect(ocb)
	hb.shield = 0.0
	player.health.take_damage({"damage": 100000.0, "source": "Enemy", "flags": 5})
	while tl["over"] < 0.0 and frames["n"] < 400:
		await get_tree().process_frame
		frames["n"] += 1
		if tl["paused"] < 0.0 and MyTime.paused:
			tl["paused"] = frames["n"] * MyTime.tick_dt
	_row("dood: player_died / pauze / game_over (s)", "%.2f / %.2f / %.2f" % [tl["died"], tl["paused"], tl["over"]], "0 / 0,1 / 2,1 (scherm ~5,3)", tl["died"] == 0.0 and absf(tl["paused"] - 0.1) < _tol(0.03) and absf(tl["over"] - 2.1) < _tol(0.05))
	print("MEASURE einde")
	get_tree().quit()


func _make_interactable(pos: Vector3) -> Node3D:
	var n := Node3D.new()
	n.position = pos
	var sc := GDScript.new()
	sc.source_code = """extends Node3D
func _ready():
	add_to_group("interactable")
func can_interact(_p) -> bool:
	return not get_meta("used", false)
func prompt_text() -> String:
	return "[E] Test"
func interact_position() -> Vector3:
	return global_position
func interact(_p) -> void:
	set_meta("used", true)
"""
	sc.reload()
	n.set_script(sc)
	add_child(n)
	return n


## Monke (passive WallClimb): tegen de muur lopen → klimmen met max(10; 1,5 · 10) = 15 m/s. [B]
func _measure_monke() -> void:
	await _ticks(5)
	PlayerStats.reset()
	print("MEASURE start Monke (has_wall_climb = %s)" % player.has_wall_climb)
	await _reset_at(Vector3(0, 0, 50), 0.0)
	player.test_set_axes(0, 1)
	var vmax := 0.0
	var top := 0.0
	for i in 150:
		await _ticks(1)
		if player.is_wall_climbing():
			vmax = maxf(vmax, player._v.y)
		top = maxf(top, player.feet_position().y)
	_row("Monke muur-klim: snelheid (m/s)", "%.2f" % vmax, "15 − 4·n.y (n.y = 0) − g·dt", absf(vmax - 14.6) < 0.5)
	_row("Monke muur-klim: hoogste punt (m)", "%.1f" % top, "boven de muur (10 m)", top > 9.0)
	print("MEASURE einde")
	get_tree().quit()


func _first_rail() -> Node:
	for n in get_tree().get_nodes_in_group("mb_rail"):
		return n
	return null


func _coyote_ticks() -> Array:
	# 1) hoeveel ticks blijft grounded waar na het laatste vloercontact?
	await _reset_at(Vector3(-60, 6, -25))
	player.test_set_axes(0, 1)
	var last_contact := -1
	var grounded_after := 0
	for i in 200:
		await _ticks(1)
		var c := _floor_contact_now()
		if c:
			last_contact = i
			grounded_after = 0
		elif last_contact >= 0:
			if player.grounded:
				grounded_after += 1
			else:
				break
	# 2) springen n ticks na het laatste contact
	var best := -1
	for n in range(3, 10):
		await _reset_at(Vector3(-60, 6, -25))
		player.test_set_axes(0, 1)
		var lc := -1
		var st := {"j": false}
		var cb := func(): st["j"] = true
		player.jumped.connect(cb)
		for i in 200:
			await _ticks(1)
			if _floor_contact_now():
				lc = i
			elif lc >= 0 and i - lc == n - 1:
				player.test_press_jump()
			if lc >= 0 and i - lc > n + 6:
				break
		player.jumped.disconnect(cb)
		player.in_jumping = false
		if st["j"]:
			best = n
	return [grounded_after, best]


func _jump_buffer() -> int:
	# droog: wanneer landt hij (eerste vloercontact) na een val van 3 m?
	await _reset_at(Vector3(10, 0, -120))
	await _align50()
	player.teleport_to(Vector3(10, 3, -120))
	var land := -1
	for i in 100:
		await _ticks(1)
		if _floor_contact_now():
			land = i
			break
	var best := -1
	for k in range(0, 8):
		await _reset_at(Vector3(10, 0, -120))
		await _align50()
		player.teleport_to(Vector3(10, 3, -120))
		var st := {"j": false}
		var cb := func(): st["j"] = true
		player.jumped.connect(cb)
		for i in 100:
			if i == land - k:
				player.test_press_jump()
			await _ticks(1)
			if i > land + 8:
				break
		player.jumped.disconnect(cb)
		if st["j"]:
			best = k
	return best


func _drop(h: float) -> Array:
	await _reset_at(Vector3(-10, 0, 100))
	var hb: Node = player.health
	hb.hp = 100
	hb.max_hp = 100
	hb.shield = 0.0
	player.teleport_to(Vector3(-10, h, 100))
	var st := {"v": 0.0}
	var cb := func(fs: float): st["v"] = fs
	player.landed.connect(cb)
	for i in 400:
		await _ticks(1)
		if _floor_contact_now():
			break
	await _ticks(2)
	player.landed.disconnect(cb)
	return [100 - hb.hp, st["v"]]


func _fall_damage_threshold() -> Array:
	var lo := 15.0
	var hi := 35.0
	var v := 0.0
	for it in 10:
		var mid := (lo + hi) * 0.5
		var r: Array = await _drop(mid)
		if r[0] > 0:
			hi = mid
			v = r[1]
		else:
			lo = mid
	return [hi, v]


# =====================================================================================
# Screenshots
# =====================================================================================

func _shots(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	_fox_stats()
	await _ticks(10)
	await _reset_at(Vector3(0, 0, -80), 0.0)
	player._set_look_unity(30.0, 15.0)
	await _ticks(20)
	await _snap(dir, "01_idle_back")
	player.camera_rotation = Vector2(10.0, 210.0)  # alleen de camera draait: hij kijkt de vos in het gezicht
	player.desired_camera_rotation = player.camera_rotation
	player.test_set_axes(0, 0)
	await _ticks(60)
	await _snap(dir, "02_idle_front")
	player._set_look_unity(90.0, 10.0)
	player.test_set_axes(1, 0)                     # opzij lopen: model in profiel
	await _ticks(40)
	await _snap(dir, "03_run_side")
	player.test_set_axes(0, 1)
	player._set_look_unity(0.0, 15.0)
	await _ticks(30)
	await _snap(dir, "04_run_back")
	player.test_press_jump()
	await _ticks(12)
	await _snap(dir, "05_jump")
	await _ticks(30)
	await _snap(dir, "06_fall")
	await _ticks(30)
	player.test_set_slide(true)
	await _ticks(6)
	await _snap(dir, "07_slide")
	player.test_set_slide(false)
	player.test_set_axes(0, 0)
	if rail_root:
		var r: Node = _first_rail()
		var start_p: Vector3 = r.position_at(0.0)
		player._set_look_unity(80.0, 15.0)
		player.teleport_to(start_p + Vector3(0.2, 0, 0))
		player._v = Vector3(-10, 0, 0)
		await _ticks(40)
		await _snap(dir, "08_rail")
	await _ticks(60)
	# wand: camera-botsing
	await _reset_at(Vector3(0, 0, 55), 180.0)     # camera kijkt naar −Z: de muur (z = 60) staat achter de camera
	await _ticks(40)
	await _snap(dir, "09_wall_camera")
	print("SHOTS klaar in ", dir)
	get_tree().quit()


func _snap(dir: String, n: String) -> void:
	await RenderingServer.frame_post_draw
	var img := SHOT.image(get_viewport())
	img.save_png(dir.path_join(n + ".png"))
	print("SHOT ", n)
