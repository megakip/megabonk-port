extends RefCounted
## Richten (19-10-2026, Switch-test 4, punt m): PlayerInput.MovementInput (aiming), CrosshairUi.GetCrosshairRaycastPosition
## en ProjectileSniper/ProjectileShotgun.GetAttackDir bij richten [B] _global/PlayerInput.c, CrosshairUi.c,
## ProjectileSniper.c, ProjectileShotgun.c.
##  - Richten kan alleen met een wapen met hasCrosshair (WeaponInventory.hasAimableWeapon, gezet bij AddWeapon en nooit
##    terug op onwaar; in de data alleen WeaponSniper en WeaponShotgun) [B]. Zonder zo'n wapen kost dit niets: geen
##    vizier (crosshair_ui.gd wordt pas gebouwd bij het eerste zulke wapen), geen straal, alleen één vlag per beeld.
##  - Controls > Hold Aim [B] MovementInput: 1 = aiming zolang Aim ingedrukt is (GetButton); 0 = GetButtonDown wisselt.
##    Godot: is_action_pressed / is_action_just_pressed; just_pressed geeft op de LT-as één flank (ook analoog).
##    De actie 'aim' (Settings: rechtermuisknop + pad LT-as, C5); alleen dit bestand leest hem (C9).
##  - Vizierpunt (GetCrosshairRaycastPosition) [B]: x = breedte / 2, y = ((yMax - yMin) x h + yMin) x H / 2 + H / 2
##    (Unity: y van onder), yMin 0,05, yMax 0,5 (cctor), h = clamp01(crosshair_height).
##  - attack_dir() = GetAttackDir bij richten [B]: straal = Camera.main.ScreenPointToRay(vizierpunt); SphereCast (straal r,
##    999 m, whatIsEnemy). Raakt hij een vijand: (raakpunt.x, vijandvoet.y, raakpunt.z) - spelervoet, genormaliseerd. Raakt
##    hij niets: SphereCast (r, 999 m, whatIsGroundAndObjects); raak = raakpunt - schietplek; anders de richting van de
##    straal. Sniper: r = projectileRadius, schietplek = speler + omhoog x spawnOffset.y; Shotgun: r = 1,0 en dezelfde plek.
##    De camera blijft zoals hij is (rechter stick); er is geen apart doel-veld.
## Vijanden zijn in de namaak geen natuurkunde-lichamen: de SphereCast op laag Enemy is een eigen toets tegen hun capsules
## (zoals EnemyManager._sphere_hits; teleporterend en stervend tellen niet mee) [A]. Unity slaat een collider over waarin de
## bol al begint en raakt niets achter de oorsprong (alleen t >= 0); hier ook. Op de pc over alle vijanden (getrouw,
## ~0,1 ms bij 550); op LOW_END (Switch) alleen in stukken langs de straal tot net voorbij de grond (query_sphere van de
## Rust-kern) [A]: een vijand die achter een heuvel op de straal staat, telt daar niet mee (snel in plaats van precies,
## alleen LOW_END).

const QUALITY := preload("res://scripts/core/quality.gd")
const CROSSHAIR_UI := "res://scripts/ui/crosshair_ui.gd"
const Y_MIN := 0.05                  # CrosshairUi.yMin (cctor) [B]
const Y_MAX := 0.5                   # CrosshairUi.yMax [B]
const CAST_DIST := 999.0             # GetAttackDir / CrosshairUi.FixedUpdate: 999 [B]
const GROUND_OBJ_MASK := 4352        # GameManager.whatIsGroundAndObjects [B] data/_components/GameManager
const SHOTGUN_RADIUS := 1.0          # ProjectileShotgun.GetAttackDir: SphereCast(straal 1,0) [B]
## LOW_END-zoektocht langs de straal [A]: stukken van 2 x LOW_CHUNK_R, tot de grond + LOW_PAST_GROUND, zonder grond tot
## LOW_SKY_MAX.
const LOW_CHUNK_R := 6.0
const LOW_PAST_GROUND := 3.0
const LOW_SKY_MAX := 150.0

var player: Node3D = null
var has_aimable := false             # WeaponInventory.hasAimableWeapon
var aiming := false                  # PlayerInput.aiming
var hold_aim := false                # Controls > Hold Aim (standaard 0 = wisselen) [B]
var crosshair_height := 0.5          # cfGameSettings.crosshair_height
var ui: Control = null               # crosshair_ui.gd (pas met een wapen met hasCrosshair)
var low_end := false
## één SphereCast per tik en straal r: alleen schoten in dezelfde tik delen hem (de burst-kogels van Sniper en Shotgun
## vallen elk in een eigen tik: burst_interval >= 0,25 s / AttackSpeed); goedkoop, dus hij blijft
var _cast_tick := -1
var _cast_r := -1.0
var _cast_hit: Array = []
var _q_ground: PhysicsShapeQueryParameters3D = null
var _q_ground_s: SphereShape3D = null
var _q_ray: PhysicsRayQueryParameters3D = null
var _stats_casts := 0                # test: aantal echte vijand-toetsen
var _stats_checked := 0              # test: aantal getoetste vijanden


func setup(p: Node3D) -> void:
	player = p
	low_end = QUALITY.low_end()
	var st: Node = _settings()
	if st:
		hold_aim = int(st.call("get_value", "hold_aim")) == 1
		crosshair_height = float(st.call("get_value", "crosshair_height"))
		if not st.is_connected("setting_changed", _on_setting):
			st.connect("setting_changed", _on_setting)
	if not Events.weapon_added.is_connected(_on_weapon_added):
		Events.weapon_added.connect(_on_weapon_added)
	refresh()


func _settings() -> Node:
	var ml := Engine.get_main_loop() as SceneTree
	return ml.root.get_node_or_null("Settings") if ml else null


func _on_setting(setting: String, value: Variant, _old: Variant) -> void:
	if setting == "hold_aim":
		hold_aim = int(value) == 1
	elif setting == "crosshair_height":
		crosshair_height = float(value)


func _on_weapon_added(_id: String) -> void:
	if not has_aimable:
		refresh()


## hasAimableWeapon: een wapen in de inventaris met hasCrosshair [B] WeaponInventory.AddWeapon. De inventaris blijft de
## hele run; de speler is per stage nieuw en kijkt daarom bij het begin.
func refresh() -> void:
	var inv: Node = Run.inventory
	if inv != null and is_instance_valid(inv):
		for w in inv.get("weapons"):
			if w != null and bool((w.data as Dictionary).get("hasCrosshair", false)):
				has_aimable = true
				break
	if has_aimable:
		(load(CROSSHAIR_UI) as GDScript).call("warm")      # de texturen al bij het laden van de stage


## Het vizier in de HUD (GameUI/HUD/Crosshair [B] _hierarchy/level2/GameUI): Show HUD en het infaden van de HUD gelden
## dus ook voor het vizier. parent: een eigen ouder (test); anders de HUD van de stage.
func ensure_ui(parent: Node = null) -> Control:
	if ui != null and is_instance_valid(ui):
		return ui
	var par := parent
	if par == null and Run.stage != null and is_instance_valid(Run.stage):
		var u: Variant = Run.stage.get("ui")
		if u is Node and is_instance_valid(u):
			var h: Variant = (u as Node).get("hud")
			if h is Control:
				par = h
	if par == null:
		return null
	ui = (load(CROSSHAIR_UI) as GDScript).new()
	ui.name = "Crosshair"
	par.add_child(ui)
	ui.call("setup", self)
	return ui


## PlayerInput.MovementInput, het richt-deel [B]; per beeld en alleen als de invoer telt (player._movement_input).
func input() -> void:
	if not has_aimable:
		aiming = false
		return
	var was := aiming
	if not InputMap.has_action("aim"):
		aiming = false
	elif hold_aim:
		aiming = Input.is_action_pressed("aim")
	elif Input.is_action_just_pressed("aim"):
		aiming = not aiming
	if aiming != was:
		_show(aiming)


## Het vizier (CrosshairUi.CheckVisible: isVisible = hasAimableWeapon en aiming) [B]; bij de eerste keer gebouwd (de HUD
## van de stage bestaat pas na de speler).
func _show(on: bool) -> void:
	if on and (ui == null or not is_instance_valid(ui)):
		ensure_ui()
	if ui != null and is_instance_valid(ui):
		ui.call("set_shown", on)


## Test en meter: richten zetten zonder invoer.
func set_aiming(on: bool) -> void:
	var was := aiming
	aiming = on and has_aimable
	if aiming != was:
		_show(aiming)


## CrosshairUi.GetCrosshairRaycastPosition in schermpixels (Godot: y van boven) [B].
func screen_point(view_size: Vector2) -> Vector2:
	var h := clampf(crosshair_height, 0.0, 1.0)
	var y_unity := ((Y_MAX - Y_MIN) * h + Y_MIN) * view_size.y * 0.5 + view_size.y * 0.5
	return Vector2(view_size.x * 0.5, view_size.y - y_unity)


## Camera.main.ScreenPointToRay(GetCrosshairRaycastPosition()): [oorsprong, richting] of [] zonder camera.
func camera_ray() -> Array:
	var cam: Camera3D = player.get("camera") if player != null else null
	if cam == null or not cam.is_inside_tree():
		var vp := player.get_viewport() if player != null and player.is_inside_tree() else null
		cam = vp.get_camera_3d() if vp else null
	if cam == null:
		return []
	var pt := screen_point(cam.get_viewport().get_visible_rect().size)
	return [cam.project_ray_origin(pt), cam.project_ray_normal(pt)]


## ProjectileSniper/ProjectileShotgun.GetAttackDir bij richten [B]; null als er niet gericht wordt (dan het gewone
## automatische doel). r = straal van de SphereCast, shoot_pos = speler + omhoog x spawnOffset.y.
func attack_dir(r: float, shoot_pos: Vector3) -> Variant:
	if not aiming:
		return null
	var ray := camera_ray()
	if ray.is_empty():
		return null
	var o: Vector3 = ray[0]
	var d: Vector3 = ray[1]
	var hit := cast_enemy(o, d, r)
	if not hit.is_empty():
		var id: int = hit[0]
		var hp: Vector3 = hit[2]
		var ef := Combat.enemy_feet(id)
		var pf := Combat.player_feet()
		var v := Vector3(hp.x - pf.x, ef.y - pf.y, hp.z - pf.z)
		return v.normalized() if v.length_squared() > 1e-12 else d
	var gp: Variant = cast_ground(o, d, r)
	if gp is Vector3:
		var v2: Vector3 = (gp as Vector3) - shoot_pos
		return v2.normalized() if v2.length_squared() > 1e-12 else d
	return d


## SphereCast (straal r, 999 m) op laag Enemy: [id, t, raakpunt] of []. Een keer per tik en straal (zie _cast_tick).
func cast_enemy(o: Vector3, d: Vector3, r: float) -> Array:
	var tk: int = MyTime.tick
	if tk == _cast_tick and r == _cast_r:
		return _cast_hit
	_cast_tick = tk
	_cast_r = r
	_cast_hit = ray_enemy(o, d, r)
	return _cast_hit


## De vijand-toets zelf (ook voor de hover-kleur van het vizier, r = 0: CrosshairUi.FixedUpdate Raycast) [B]/[A].
func ray_enemy(o: Vector3, d: Vector3, r: float) -> Array:
	var em: Node = Combat.enemies()
	if em == null:
		return []
	_stats_casts += 1
	# de arrays van EnemyManager één keer ophalen (een eigenschap per vijand opvragen kost in GDScript meer dan de som)
	var life: PackedByteArray = em.get("life")
	var state: PackedByteArray = em.get("state")
	var pos: PackedVector3Array = em.get("pos")
	var rad: PackedFloat32Array = em.get("radius")
	var hgt: PackedFloat32Array = em.get("height")
	var ccy: PackedFloat32Array = em.get("cc_y")
	var best: Array = [-1, CAST_DIST]
	if not low_end:
		_best_on_ray(em.get("alive"), life, state, pos, rad, hgt, ccy, o, d, r, best)
	else:
		var t_max := _low_reach(o, d, r)
		var seen := {}
		var t := LOW_CHUNK_R
		var stop_at := -1
		var k := 0
		while t - LOW_CHUNK_R <= t_max:
			var slots := PackedInt32Array()
			for id in em.query_sphere(o + d * t, LOW_CHUNK_R + r):
				if not seen.has(id):
					seen[id] = true
					var s: int = em.id_to_slot(id)
					if s >= 0:
						slots.append(s)
			_best_on_ray(slots, life, state, pos, rad, hgt, ccy, o, d, r, best)
			if int(best[0]) >= 0 and stop_at < 0:
				stop_at = k + 1               # een stuk verder kan nog een vijand eerder op de straal zitten
			if stop_at >= 0 and k >= stop_at:
				break
			t += LOW_CHUNK_R * 2.0
			k += 1
	if int(best[0]) < 0:
		return []
	var id2: int = em.slot_to_id(int(best[0]))
	var c := o + d * float(best[1])
	return [id2, float(best[1]), Combat.enemy_closest_point(id2, c)]


## Over de slots: de eerste t waarop een bol met straal r langs o + d·t een capsule raakt; best = [slot, t] wordt bijgewerkt.
## De capsule staat rechtop: as door pos + (0, cc_y, 0), halve lengte max(0, h/2 - straal) (zoals EnemyManager._sphere_hits);
## de bol telt als bol om het dichtste punt van de as (benadering [A]). Begint de bol er al in, dan telt hij niet, en een
## vijand achter de oorsprong ook niet: alleen t >= 0 (Physics.SphereCast/Raycast) [B] Unity-documentatie.
func _best_on_ray(slots: PackedInt32Array, life: PackedByteArray, state: PackedByteArray, pos: PackedVector3Array,
		rad: PackedFloat32Array, hgt: PackedFloat32Array, ccy: PackedFloat32Array, o: Vector3, d: Vector3, r: float,
		best: Array) -> void:
	var best_s: int = best[0]
	var best_t: float = best[1]
	var hh := d.x * d.x + d.z * d.z
	var inv_hh := 1.0 / hh if hh > 1e-12 else 0.0
	_stats_checked += slots.size()
	for s in slots:
		if life[s] != 1 or state[s] == 1:          # L_ALIVE; ST_TELEPORTING heeft geen botsvorm
			continue
		var p := pos[s]
		var er := rad[s]
		var rr := r + er
		var px := p.x - o.x
		var pz := p.z - o.z
		var lo := p.y + ccy[s] - o.y
		var half := maxf(0.0, hgt[s] * 0.5 - er)
		var hi := lo + half
		lo -= half
		# dichtste nadering van de straal tot de verticale as, dan het punt op het lijnstuk en de t daarbij
		var t_h := (px * d.x + pz * d.z) * inv_hh
		var qy := clampf(d.y * t_h, lo, hi)
		var tq := px * d.x + qy * d.y + pz * d.z
		# tq < 0: de nadering ligt achter de oorsprong; de bol (buiten de capsule bij t = 0) raakt hem vooruit nooit
		if tq < 0.0 or tq - rr > best_t:
			continue
		var ex := px - d.x * tq
		var ey := qy - d.y * tq
		var ez := pz - d.z * tq
		var d2 := ex * ex + ey * ey + ez * ez
		var r2 := rr * rr
		if d2 > r2:
			continue
		var sy := clampf(0.0, lo, hi)
		if px * px + sy * sy + pz * pz <= r2:
			continue                               # al binnen de capsule bij t = 0
		var th := tq - sqrt(r2 - d2)
		if th < 0.0:
			continue                               # alleen vooruit (t >= 0), zoals SphereCast en Raycast [B]
		if th < best_t:
			best_t = th
			best_s = s
	best[0] = best_s
	best[1] = best_t


## LOW_END: tot waar langs de straal gezocht wordt (de grond + LOW_PAST_GROUND, of LOW_SKY_MAX) [A].
func _low_reach(o: Vector3, d: Vector3, r: float) -> float:
	var space := _space()
	if space == null:
		return LOW_SKY_MAX
	if _q_ray == null:
		_q_ray = PhysicsRayQueryParameters3D.new()
		_q_ray.collision_mask = GROUND_OBJ_MASK
	_q_ray.from = o
	_q_ray.to = o + d * CAST_DIST
	var hit := space.intersect_ray(_q_ray)
	if hit.is_empty():
		return LOW_SKY_MAX
	return o.distance_to(hit["position"]) + LOW_PAST_GROUND + r


## SphereCast (straal r, 999 m) op whatIsGroundAndObjects: het raakpunt of null [B]. Begint de bol al in een vorm, dan
## telt die niet (Unity) [A]: dan null.
func cast_ground(o: Vector3, d: Vector3, r: float) -> Variant:
	var space := _space()
	if space == null:
		return null
	if r <= 0.0:
		if _q_ray == null:
			_q_ray = PhysicsRayQueryParameters3D.new()
			_q_ray.collision_mask = GROUND_OBJ_MASK
		_q_ray.from = o
		_q_ray.to = o + d * CAST_DIST
		var hr := space.intersect_ray(_q_ray)
		return hr["position"] if not hr.is_empty() else null
	if _q_ground == null:
		_q_ground_s = SphereShape3D.new()
		_q_ground = PhysicsShapeQueryParameters3D.new()
		_q_ground.shape = _q_ground_s
		_q_ground.collision_mask = GROUND_OBJ_MASK
	if _q_ground_s.radius != r:
		_q_ground_s.radius = r
	_q_ground.transform = Transform3D(Basis.IDENTITY, o)
	_q_ground.motion = d * CAST_DIST
	var cm := space.cast_motion(_q_ground)
	if cm.size() < 2 or float(cm[1]) >= 1.0 or float(cm[1]) <= 0.0:
		return null
	var at := o + d * CAST_DIST * float(cm[1])
	_q_ground.transform = Transform3D(Basis.IDENTITY, at)
	_q_ground.motion = Vector3.ZERO
	var info := space.get_rest_info(_q_ground)
	if info.has("point"):
		return info["point"]
	return at - d * r


func _space() -> PhysicsDirectSpaceState3D:
	if player == null or not player.is_inside_tree():
		return null
	return player.get_world_3d().direct_space_state
