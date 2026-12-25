extends Node3D
## De drie orbs van de eindbaas [B] C/_global/BossOrb.c (Following), BossOrbShooty.c, BossOrbBleed.c; doc 7 §5.5.
## Elke orb verschijnt op de baas, zweeft in een baan om hem (90 °/s) en vuurt na een vaste tijd af:
##   Following: na 2,0 + 0,5·i s; (fase + 6) sprongen naar de speler, elk 0,5 s (InOutQuad), daartussen
##              1,5 − 0,1·fase s; sprong hoogstens 30 + 10·fase, + overschiet fase + 0,5. Raakt hij de speler:
##              Freeze 1 s, schade, ontploffen. Na de laatste sprong ontploft hij.
##   Shooty:    na 3,0 + 0,5·i s een rechte kogel met 75 + 10·fase; richtpunt de speler (33 %: de voorspelde plek)
##              + 2 × insideUnitSphere. Ontploft bij elke botsing; schade als de speler binnen 1,2 × straal staat;
##              BossPoison 8 s. Weg na 10 s.
##   Bleed:     na 3,0 + 0,5·i s elke vaste stap een kracht naar de speler (versnelling (3000 + 300·fase) × dt,
##              massa 1), drag 0,7. Alleen de speler laat hem ontploffen: schade + Bleed 5 s. Weg na 8 + fase s.
## Schade: (1 + 0,028·V·M + (2^(F/60) − 1) + Y_S) × 18, knockback 20, vlaggen FinalBoss + Boss + BypassEvade [B].
## Geen natuurkunde-lichamen [A]: botsing met de speler = de bol raakt de spelercapsule (EnemyManager.player_in_sphere);
## met de grond = onder map.ground_height. Botsingen met objecten (pylonen, zwevende blokken) zijn weggelaten [A].
## Baan: offset = insideUnitSphere × 15 + omlaag × 20 / 10 / 15 (Following / Shooty / Bleed), positie =
## midden van de baas + (draaiing(hoek) × offset + omhoog × hoogte/2) × InOutCirc(t). Bij één orb is offset 0.
## [A] de decompilatie van de offset is onduidelijk (doc 7 §6 vraag 20). Beeld [O]: de deeltjes zijn niet omgezet;
## hier een gloeiende bol met spoor.

enum Kind { FOLLOWING, SHOOTY, BLEED }

const SFX := preload("res://scripts/audio/sfx.gd")
const Scaling := preload("res://scripts/enemies/enemy_scaling.gd")

const SPIN_SPEED := 90.0                                        # spinSpeed (data) [B]
const RADIUS := [1.4, 1.26, 0.63]                               # SphereCollider 0,28 × 5; 0,21 × 6; 0,21 × 3 [B]
const MOVE_OVER := [0.5, 1.5, 1.5]                              # ctor moveOverSeconds [B]
const SINK := [20.0, 10.0, 15.0]                                # offset omlaag (Set) [B]/[A]
const START := [1.5, 1.5, 1.5]                                  # moveOverSeconds + 1,5 + 0,5·i [B]
const COLORS := [Color(0.3, 0.65, 1.0), Color(0.55, 1.0, 0.3), Color(1.0, 0.18, 0.15)]   # [O] keuze
const DAMAGE_BASE := 18.0                                       # GetDamage [B]
const KNOCKBACK := 20.0                                         # [B]
const DC_FLAGS := 11                                            # FinalBossDamage 8 + BossDamage 2 + BypassEvade 1 [B]
const BLEED_DRAG := 0.7                                         # ShootOrb: drag 0,7 [B]
const SHOOTY_LIFE := 10.0                                       # destroyAtTime = nu + 10 [B]
const PREDICT_CHANCE := 0.33                                    # [B]

var kind := Kind.FOLLOWING
var em: Node = null
var boss_id := -1
var phase := 0
var index := 0

var offset := Vector3.ZERO
var angle := 0.0
var move_timer := 0.0
var fired := false
var vel := Vector3.ZERO
var move_at := 0.0
var destroy_at := INF
var dead := false
# Following
var iterations := 6
var overshoot := 0.5
var move_interval := 1.5
var max_move := 30.0
var next_move := 0.0
var from_pos := Vector3.ZERO
var to_pos := Vector3.ZERO
var move_dist := 0.0
var num_moves := 0
# Bleed
var acceleration := 3000.0

var _glow: MeshInstance3D = null


## Set(...) van de drie klassen [B]
func setup(p_kind: int, p_em: Node, p_boss_id: int, p_phase: int, num_orbs: int, p_index: int) -> void:
	kind = p_kind
	em = p_em
	boss_id = p_boss_id
	phase = p_phase
	index = p_index
	var now := MyTime.time
	match kind:
		Kind.FOLLOWING:
			move_timer = 1.0                                   # ctor: moveTimer 1 (meteen op de baan) [B]
			next_move = now + MOVE_OVER[kind] + 1.5 + float(index) * 0.5
			overshoot = float(phase) + 0.5
			iterations = phase + 6
			move_interval = 1.5 - float(phase) * 0.1
			max_move = float(phase * 10) + 30.0
		Kind.SHOOTY:
			move_at = now + MOVE_OVER[kind] + 1.5 + float(index) * 0.5
			destroy_at = now + SHOOTY_LIFE
		Kind.BLEED:
			acceleration = float(phase) * 300.0 + 3000.0
			move_at = now + MOVE_OVER[kind] + 1.5 + float(index) * 0.5
			destroy_at = now + 8.0 + float(phase)
	if num_orbs > 1:
		offset = _inside_unit_sphere(em.enemy_rng) * 15.0 + Vector3.DOWN * SINK[kind]
	_build_visual()


func _build_visual() -> void:
	var col: Color = COLORS[kind]
	var core := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = RADIUS[kind]
	sm.height = RADIUS[kind] * 2.0
	core.mesh = sm
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = col.lerp(Color.WHITE, 0.45)
	core.material_override = m
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(core)
	_glow = CombatFx.sprite(col, RADIUS[kind] * 4.0)
	add_child(_glow)
	var tr := CombatFx.trail(col, RADIUS[kind] * 1.5, 24, 0.4)
	if tr:
		add_child(tr)


func _physics_process(_d: float) -> void:
	if dead or MyTime.paused or em == null:
		return
	var dt := MyTime.fixed_delta
	var now := MyTime.time
	match kind:
		Kind.FOLLOWING:
			_following_fixed(now, dt)
		Kind.SHOOTY:
			if not fired:
				_float_movement(dt)
				if now > move_at:
					_shoot()
			else:
				_step_shooty(dt)
			if now > destroy_at and not dead:
				_explode()
		Kind.BLEED:
			if not fired:
				_float_movement(dt)
				if now > move_at:
					fired = true
					SFX.play_lin("retro_shoot_shadow", 0.4)
			else:
				_step_bleed(dt)
			if now > destroy_at and not dead:
				_explode()


## FloatMovement: draaien om de baas en uitzwenken (InOutCirc) [B]
func _float_movement(dt: float) -> void:
	if move_timer < 1.0:
		move_timer = clampf(move_timer + dt / MOVE_OVER[kind], 0.0, 1.0)
	var e := _in_out_circ(move_timer)
	angle += SPIN_SPEED * dt
	var s: int = em.id_to_slot(boss_id)
	if s < 0:
		return
	var c: Vector3 = em.center_of_slot(s)
	var h: float = em.get_height(boss_id)
	var rot := Basis(Vector3.UP, deg_to_rad(-angle))         # Unity Euler(0, hoek, 0), gespiegeld [A]
	global_position = c + (rot * offset + Vector3.UP * h * 0.5) * e


# ---------------------------------------------------------------- Following (BossOrb)

func _following_fixed(now: float, dt: float) -> void:
	if not fired:
		_float_movement(dt)
		if now > next_move:
			fired = true
		return
	_update_moving(dt)
	if dead:
		return
	if next_move <= now:
		_start_moving(now)
	if _hits_player():
		em.freeze_player(1.0)                              # FreezePlayer(1,0) [B]
		_damage_player()
		_explode()


## StartMoving / het blok in FixedUpdate [B]
func _start_moving(now: float) -> void:
	move_timer = 0.0
	next_move = now + move_interval + MOVE_OVER[kind]
	from_pos = global_position
	to_pos = em.player_center()
	move_dist = from_pos.distance_to(to_pos)
	if move_dist > max_move:
		to_pos = from_pos + (to_pos - from_pos).normalized() * max_move
		move_dist = max_move
	move_dist += overshoot
	num_moves += 1
	SFX.play_lin("retro_shoot_shadow", 0.35, 1.0, 0.1)      # RandomSfx MoveSfx [B]


## UpdateMoving: snelheid = afstand × (InOutQuad(t1) − InOutQuad(t0)) / dt; botst de bol op de grond, dan omhoog [B]/[A]
func _update_moving(dt: float) -> void:
	if move_timer >= 1.0:
		return
	var e0 := _in_out_quad(move_timer)
	move_timer += dt / MOVE_OVER[kind]
	var e1 := _in_out_quad(minf(move_timer, 1.0))
	var dir := (to_pos - from_pos).normalized()
	var step := move_dist * (e1 - e0)
	var nxt := global_position + dir * step
	var g := _ground(nxt)
	if not is_nan(g) and nxt.y - RADIUS[kind] < g:
		dir = Vector3.UP                                   # SphereCast raakt grond/object: omhoog [B]
		nxt = global_position + dir * step
	global_position = nxt
	if move_timer >= 1.0 and num_moves >= iterations:
		_explode()


# ---------------------------------------------------------------- Shooty

## ShootOrb [B]
func _shoot() -> void:
	fired = true
	SFX.play_lin("retro_shoot_shadow", 0.4, 1.0, 0.1)
	var speed := float(phase) * 10.0 + 75.0
	var tgt: Vector3 = em.player_center()
	if em.enemy_rng.randf() < PREDICT_CHANCE:
		var d := global_position.distance_to(tgt)
		tgt = tgt + em.player_velocity() * (d / speed)    # SpawnPositions.PredictPlayerPosition(t) [A]
	tgt += _inside_unit_sphere(em.enemy_rng) * 2.0
	var dir := tgt - global_position
	vel = dir.normalized() * speed if dir.length_squared() > 1e-6 else Vector3.DOWN * speed


func _step_shooty(dt: float) -> void:
	var nxt := global_position + vel * dt
	global_position = nxt
	if _hits_player():
		_damage_player()
		_status("BossPoison", 8.0)
		_explode()
		return
	var g := _ground(nxt)
	if not is_nan(g) and nxt.y - RADIUS[kind] < g:
		# OnCollisionEnter met de grond: ontploffen; schade als de speler binnen 1,2 × straal staat [B]
		if em.player_in_sphere(global_position, 1.2 * RADIUS[kind]):
			_damage_player()
			_status("BossPoison", 8.0)
		_explode()


# ---------------------------------------------------------------- Bleed

func _step_bleed(dt: float) -> void:
	var to_p: Vector3 = em.player_center() - global_position
	if to_p.length_squared() > 1e-6:
		vel += to_p.normalized() * acceleration * dt * dt      # AddForce(dir × a × fdt), massa 1 [B]
	vel *= maxf(0.0, 1.0 - BLEED_DRAG * dt)                     # Rigidbody.drag [A] Unity-benadering
	var nxt := global_position + vel * dt
	var g := _ground(nxt)
	if not is_nan(g) and nxt.y - RADIUS[kind] < g:
		nxt.y = g + RADIUS[kind]                                 # rolt over de grond, ontploft niet [A]
		vel.y = maxf(vel.y, 0.0)
	global_position = nxt
	if _hits_player():
		_damage_player()
		_status("Bleed", 5.0)
		_explode()


# ---------------------------------------------------------------- algemeen

func _hits_player() -> bool:
	return em.player_in_sphere(global_position, RADIUS[kind])


## GetDamage: (1 + DamageMultiplierAddition) × 18, zonder Difficulty en T [B]
func _damage_player() -> void:
	var dmg := (1.0 + Scaling.damage_addition()) * DAMAGE_BASE
	var dir: Vector3 = em.player_center() - global_position
	dir = dir.normalized() if dir.length_squared() > 1e-6 else Vector3.UP
	em.damage_player(dmg, KNOCKBACK, dir, DC_FLAGS, boss_id)


func _status(n: String, duration: float) -> void:
	var p: Node = em.player_node()
	if p == null:
		return
	var h: Variant = p.get("health")
	if h is Object and h.has_method("add_status") and not (h.has_method("is_dead") and h.is_dead()):
		h.add_status(n, duration)


func _explode() -> void:
	if dead:
		return
	dead = true
	CombatFx.explosion(global_position, RADIUS[kind] * 3.0, COLORS[kind], 0.4)
	SFX.play_lin("retro_explosion_proton", 0.35, 1.0, 0.1)
	queue_free()


func _ground(p: Vector3) -> float:
	if em.has_method("ground_at"):
		return em.ground_at(p.x, p.z)
	return NAN


## r = EnemyManager.enemy_rng (eigen toeval van de vijanden, 19-10)
static func _inside_unit_sphere(r: RandomNumberGenerator) -> Vector3:
	while true:
		var v := Vector3(r.randf_range(-1, 1), r.randf_range(-1, 1), r.randf_range(-1, 1))
		if v.length_squared() <= 1.0:
			return v
	return Vector3.ZERO


static func _in_out_quad(t: float) -> float:
	return 2.0 * t * t if t < 0.5 else 1.0 - pow(-2.0 * t + 2.0, 2.0) / 2.0


static func _in_out_circ(t: float) -> float:
	if t < 0.5:
		return (1.0 - sqrt(1.0 - pow(2.0 * t, 2.0))) / 2.0
	return (sqrt(1.0 - pow(-2.0 * t + 2.0, 2.0)) + 1.0) / 2.0
