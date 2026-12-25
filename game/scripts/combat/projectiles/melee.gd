extends RefCounted
## Slagen en treffers zonder vlucht: ProjectileMelee (Sword), Katana, Scythe, Dexecutioner, HeroSword, CringeSword
## (Corrupted Sword), Shotgun, Sniper. Bronnen: _global/Projectile<X>.c en data/_components/Projectile<X>/*.json.
## "Vooruit" = PlayerRenderer.forward (de laatste beweegrichting, doc 6 §6.7) = Combat.player_forward().

const QUALITY := preload("res://scripts/core/quality.gd")


## Gemeenschappelijk: één klap op alle vijanden in een bol, richting weg van de speler.
class Zone:
	extends ProjectileBase
	var follow_offset := Vector3.ZERO      # beeld blijft op dezelfde plek t.o.v. de speler (MyUpdate)
	var follow := true

	var effect_hits: Array = []           # MeleeHit (plek, richting) voor SpawnEffect
	var hit_fx_delay := -1.0              # < 0: geen treffer-effect (Katana); 0,1: Invoke("SpawnEffect", 0.1)
	var _fx_max := -1                     # A2: hoogstens zoveel MeleeHits per slag bewaren (0 = geen grens); -1 = nog niet bekeken
	var _fx_now := 0                      # A2, alleen LOW_END: treffer-effecten die deze slag meteen startte (HeroSword)
	var _fx_timer: SceneTreeTimer = null  # PE1: de timer van SpawnEffect (0,1 s), om hem bij het parkeren los te koppelen

	## Richten (PlayerInput.aiming, player_aim.gd) [B] ProjectileSniper/ProjectileShotgun.GetAttackDir: de richting naar het
	## vizier, of null als er niet gericht wordt (dan het automatische doel). cast_r = straal van de SphereCast; schietplek =
	## speler + omhoog x spawnOffset.y. Zonder een wapen met hasCrosshair is aim.aiming altijd onwaar: één vlag.
	func aim_dir(cast_r: float) -> Variant:
		var p: Node = Run.stage.player if Run.stage and is_instance_valid(Run.stage) else null
		var a: Variant = p.get("aim") if p != null else null
		if a == null or not bool(a.get("aiming")):
			return null
		var so: float = UnityConv.vec(weapon.data.get("spawnOffset", {})).y if weapon else 0.6
		return a.call("attack_dir", cast_r, Combat.player_center() + Vector3.UP * so)

	func zone_hit(center: Vector3, r: float, damage_scale := 1.0, once: Dictionary = {}) -> int:
		var pc := Combat.player_center()
		var n := 0
		for e in Combat.overlap(center, r):
			if once.has(e):
				continue
			once[e] = true
			var dir := (Combat.enemy_center(e) - pc) * Vector3(1, 0, 1)
			var dc := WeaponUtility.weapon_damage_container(weapon, e, dir, damage_scale)
			add_effect_hit(e, dir)
			Combat.deal(e, dc)
			n += 1
		return n

	## CheckZone [B] ProjectileMelee/ProjectileScythe: per geraakte vijand een MeleeHit op Collider.ClosestPoint(plek van
	## de slag) [A] benaderd als het punt op de vijandstraal naar de slag toe; 0,1 s later (Invoke "SpawnEffect")
	## WeaponAttack.ProjectileHit voor elk.
	## A2 (24-10, Switch-test 5): per slag hoogstens HIT_POOL_MAX (20) MeleeHits, en het raakpunt pas daarna. Meer kunnen in
	## één _spawn_effects nooit een effect geven: de pool per bron (20) komt in die lus niet vrij en een effect wordt niet
	## overgenomen [B] (UnityFx POOL_MAX), dus de 21e en verder gaven null (geen effect, geen klank). Alleen als het
	## treffer-prefab een UnityFx-effect met dat plafond is (hit_fx_cap); anders (CombatFx.hit + klank) alle. Op LOW_END
	## melee_fx_max (8) [A]: minder vonken bij een slag door een kluit (alleen LOW_END, Switch).
	func add_effect_hit(e: int, dir: Vector3) -> void:
		if hit_fx_delay < 0.0:
			return
		if _fx_max < 0:
			_fx_max = hit_fx_cap()
			if _fx_max > 0 and QUALITY.low_end():
				_fx_max = mini(_fx_max, int(QUALITY.value("melee_fx_max", _fx_max)))
		# Melee/Scythe/Dexecutioner: collider.ClosestPoint(plek); HeroSword/CringeSword (meteen): ClosestPointOnBounds [B]
		if hit_fx_delay == 0.0:
			# HeroSword/CringeSword: ProjectileHit meteen, in dezelfde tik [B]; een timer van 0 s vuurt pas het volgende
			# beeld (Hit2 een beeld na het origineel) [M] geluid_wapen SirChadwell
			if attack and is_instance_valid(attack):
				# A2: niets uitrekenen als de pool van de bron vol is (spawn() gaf dan null); LOW_END ook niet na
				# melee_fx_max effecten van deze slag [A]
				if hit_fx_full():
					return
				if _fx_max > 0 and _fx_max < UnityFx.HIT_POOL_MAX:
					if _fx_now >= _fx_max:
						return
					_fx_now += 1
				var pb := Combat.enemy_closest_on_bounds(e, global_position)
				attack.projectile_hit(pb, Color(1, 0.9, 0.6), dir, true, true)
			return
		if _fx_max > 0 and effect_hits.size() >= _fx_max:
			return
		var p := Combat.enemy_closest_point(e, global_position)
		if effect_hits.is_empty():
			_fx_timer = get_tree().create_timer(maxf(hit_fx_delay, 0.0), false)
			_fx_timer.timeout.connect(_spawn_effects)
		effect_hits.append([p, dir])

	func _spawn_effects() -> void:
		var a := attack
		if a == null or not is_instance_valid(a):
			effect_hits.clear()
			return
		# useSfx: Melee/Scythe/Dexecutioner alleen de eerste treffer van de slag (useAudio), HeroSword/CringeSword
		# (meteen, hit_fx_delay 0) elke vijand [B] ProjectileMelee.SpawnEffect, ProjectileHeroSword.CheckColliderCustom
		var first := true
		for h in effect_hits:
			# A2: is de pool van de bron vol, dan blijft hij dat in deze lus (er komt niets vrij): de rest gaf ook null
			if hit_fx_full():
				break
			a.projectile_hit(h[0], Color(1, 0.9, 0.6), h[1], true, first or hit_fx_delay == 0.0)
			first = false
		effect_hits.clear()

	func step_movement() -> void:
		pass

	func check_spawn_collision() -> void:
		pass

	func my_update(_dt: float) -> void:
		if follow:
			global_position = Combat.player_center() + follow_offset


## ProjectileMelee (Sword) [B]: pos = speler + omhoog 0,5 + vooruit × (A × spawnOffset.z); één keer CheckZone
## (bol 5,25 × GetSize) bij het verschijnen; daarna alleen beeld (0,5 s).
class Melee:
	extends Zone
	func _init() -> void:
		hit_fx_delay = 0.1          # [B] ProjectileMelee.CheckZone: Invoke("SpawnEffect", 0.1)

	## PE1 projectiel-pool (ProjectileBase.np_on): het zwaard doet mee
	func np_ok() -> bool:
		return true

	func np_reset_cls() -> void:
		follow_offset = Vector3.ZERO
		follow = true
		effect_hits = []
		hit_fx_delay = 0.1
		_fx_max = -1
		_fx_now = 0
		_fx_timer = null

	## Een timer van SpawnEffect die nog loopt, vuurt niet meer (zoals bij een vrijgegeven zwaard: de verbinding ging mee weg).
	func np_park_cls() -> void:
		if _fx_timer != null and _fx_timer.timeout.is_connected(_spawn_effects):
			_fx_timer.timeout.disconnect(_spawn_effects)
		_fx_timer = null

	func default_radius() -> float:
		return 5.25

	func try_init(_idx: int) -> bool:
		var so: Vector3 = UnityConv.vec(weapon.data.get("spawnOffset", {}))
		var f := Combat.player_forward()
		follow_offset = Vector3.UP * 0.5 + f * (size_a() * so.z)
		global_position = Combat.player_center() + follow_offset
		basis = look_basis(f)
		zone_hit(global_position, radius)
		if not has_unity_fx():
			CombatFx.slash(global_position - Vector3.UP * 0.3, f, radius, Color(1, 1, 1, 0.9), 170.0, 0.25)
		return true


## ProjectileScythe [B]: zoals het zwaard maar bol 8,0 × GetSize op speler + 0,5 omhoog + 1 vooruit; na een gedode elite
## is de volgende slag groot (straal × 1,5, schade × 2) met 2 s wachttijd.
class Scythe:
	extends Zone
	# nextHitIsBig / nextBigHitReadyTime zijn statisch in het origineel (blijven tussen runs); static var's in een
	# binnenklasse laten bij het afsluiten ~1000 objecten lekken, daarom staan ze in scythe_state.gd [M]
	const STATE := preload("res://scripts/combat/projectiles/scythe_state.gd")
	var big := false

	func _init() -> void:
		hit_fx_delay = 0.1          # [B] ProjectileScythe.CheckZone: Invoke("SpawnEffect", 0.1)

	func default_radius() -> float:
		return 8.0

	func try_init(_idx: int) -> bool:
		big = false
		if STATE.next_is_big:
			STATE.next_is_big = false
			big = true
			radius *= 1.5
		var f := Combat.player_forward()
		follow_offset = Vector3.UP * 0.5 + f * 1.0
		global_position = Combat.player_center() + follow_offset
		basis = look_basis(f)
		var pc := Combat.player_center()
		for e in Combat.overlap(global_position, radius):
			var dir := (Combat.enemy_center(e) - pc) * Vector3(1, 0, 1)
			var dc := WeaponUtility.weapon_damage_container(weapon, e, dir, 2.0 if big else 1.0)
			var elite := Combat.is_elite(e)
			add_effect_hit(e, dir)
			Combat.deal(e, dc)
			if not STATE.next_is_big and not Combat.alive(e) and elite and MyTime.time >= STATE.big_ready_at:
				STATE.next_is_big = true
				STATE.big_ready_at = MyTime.time + 2.0
		if not has_unity_fx():
			CombatFx.slash(global_position - Vector3.UP * 0.3, f, radius, Color(0.75, 0.6, 1.0, 0.9), 300.0, 0.3)
		return true

	## TryInit [B]: startColor = defaultColor (grote slag: bigHitColor, schaal × bigHitMultiplierSize), alfa van het prefab.
	func attach_unity_fx() -> bool:
		if not super():
			return false
		var key := "bigHitColor" if big else "defaultColor"
		var c: Dictionary = settings.get(key, {})
		if not c.is_empty():
			fx.set_start_color(Color(float(c.get("r", 1)), float(c.get("g", 1)), float(c.get("b", 1)), 1.0), 0)
		if big:
			fx.scale *= 1.5
		return true


## ProjectileKatana [B]: doel = GetEnemy(pos, 8 × A, i); de slag verschijnt op de capsule van het doel aan de kant van de
## speler; elke vijand in de bol 1,5 × GetSize krijgt één klap.
class Katana:
	extends Zone
	func default_radius() -> float:
		return 1.5

	func try_init(idx: int) -> bool:
		var id := EnemyTargeting.get_enemy(global_position, 8.0 * size_a(), idx, use_vision())
		if id < 0:
			return false
		follow = false
		set_process(false)          # A1: zonder follow doet my_update niets
		var c := Combat.enemy_center(id)
		var pc := Combat.player_center()
		var er := float(Combat.enemies().get_radius(id))
		var to_p := (pc - c)
		to_p.y = 0.0
		global_position = c + to_p.normalized() * er      # ClosestPoint op de capsule aan de kant van de speler [A]
		zone_hit(global_position, radius)
		if not has_unity_fx():
			CombatFx.slash(global_position, (c - pc), maxf(radius * 1.6, 1.5), Color(0.85, 0.95, 1.0, 0.95), 120.0, 0.18)
		return true


## ProjectileDexecutioner [B]: doel binnen 12 + 2,5 A (mag ontbreken: dan vooruit); dikke lijn (SphereCast) van 12 × A met
## straal 1,25 × GetSize; per vijand kans 0,02 (prefab executionChance) op een execute (proc 0, geen crit), anders een klap.
class Dexecutioner:
	extends Zone
	func _init() -> void:
		hit_fx_delay = 0.1          # [B] ProjectileDexecutioner.CheckZone: MeleeHit (max 10), Invoke("SpawnEffect", 0.1)

	func default_radius() -> float:
		return 1.25

	func try_init(idx: int) -> bool:
		var a := size_a()
		var so: Vector3 = UnityConv.vec(weapon.data.get("spawnOffset", {}))
		var fo := a * so.z
		var dist := float(settings.get("projectileDistance", 12.0))
		var chance := float(settings.get("executionChance", 0.02))
		var id := EnemyTargeting.get_enemy(global_position, dist + fo, idx, use_vision())
		var dir := Combat.player_forward()
		var pc := Combat.player_center()
		if id >= 0:
			dir = (Combat.enemies().get_position(id) + Vector3.UP * Combat.player_height() * 0.5 - pc).normalized()
		follow_offset = Vector3.UP * 0.5 + dir * fo
		global_position = pc + follow_offset
		basis = look_basis(dir)
		var co: Dictionary = settings.get("colliderOffset", {"z": 0.5})
		var start := global_position + dir * (float(co.get("z", 0.5)) * a) - dir * (2.0 * radius)
		var length := dist * a
		var em := Combat.enemies()
		for e in em.query_sphere(start + dir * length * 0.5, length * 0.5 + radius + 3.0):
			var c := Combat.enemy_center(e)
			# SphereCastNonAlloc geeft ook colliders die al in de beginbol zitten (afstand 0) [B] Unity-documentatie;
			# eerder sloeg de namaak die over [A], en met het echte midden (enemy_center) miste de Dexecutioner zo de
			# goblins naast de speler (Hit2 0 tegen 7) [M] geluid_wapen Bandit
			var t := clampf((c - start).dot(dir), 0.0, length)
			if (c - start).dot(dir) > length + radius + float(em.get_radius(e)):
				continue
			if (start + dir * t).distance_to(c) > radius + float(em.get_radius(e)):
				continue
			if randf() < chance:
				Combat.execute(e, "Dexecutioner")
			else:
				Combat.deal(e, WeaponUtility.weapon_damage_container(weapon, e, (c - pc) * Vector3(1, 0, 1)))
			if effect_hits.size() < 10:   # [B] beide takken: effectHits._size < 10
				add_effect_hit(e, (c - pc) * Vector3(1, 0, 1))
		if not has_unity_fx():
			CombatFx.slash(global_position, dir, length * 0.5, Color(1.0, 0.3, 0.3, 0.9), 40.0, 0.25)
		return true


## ProjectileHeroSword [B]: zone (4,0 × GetSize) op 0,5 A voor de slag met volle schade; daarna 0,3 s een rijdende golf
## (30 × ((A − 1) × 0,5 + 1) per s) met halve schade; elke vijand één keer per slag.
class HeroSword:
	extends Zone
	var hit_once: Dictionary = {}
	var wave_dir := Vector3.ZERO
	var wave_pos := Vector3.ZERO
	var actual_speed := 0.0
	var start_time := 0.0
	var reverse := false
	var wave_fx: Node3D = null

	func _init() -> void:
		hit_fx_delay = 0.0          # [B] ProjectileHeroSword.CheckColliderCustom: ProjectileHit per vijand

	func default_radius() -> float:
		return 4.0

	func pick_dir(idx: int) -> Vector3:
		var id := EnemyTargeting.get_enemy(global_position, weapon_range(), idx, use_vision())
		var d := Combat.player_forward()
		if id >= 0:
			d = (Combat.enemies().get_position(id) - Combat.player_feet())
		d.y = 0.0
		return d.normalized() if d.length_squared() > 1e-6 else Combat.player_forward()

	func try_init(idx: int) -> bool:
		var a := size_a()
		var so: Vector3 = UnityConv.vec(weapon.data.get("spawnOffset", {}))
		var dir := pick_dir(idx)
		follow_offset = Vector3.UP * 0.5 + dir * (a * so.z)
		global_position = Combat.player_center() + follow_offset
		basis = look_basis(dir)
		actual_speed = ((a - 1.0) * 0.5 + 1.0) * WeaponUtility.projectile_speed(weapon)      # eenheden per s (× fixedDeltaTime)
		start_time = MyTime.time
		zone_hit(global_position + dir * 0.5 * a, radius, 1.0 * hp_mult(), hit_once)
		wave_dir = -dir if reverse else dir
		wave_pos = Combat.player_center() + Vector3.UP * 0.5 if reverse else global_position
		if not has_unity_fx():
			CombatFx.slash(global_position - Vector3.UP * 0.3, dir, radius, slash_color(), 170.0, 0.25)
			wave_fx = CombatFx.sprite(slash_color(), radius * 0.8)
			CombatFx.root().add_child(wave_fx)
			wave_fx.global_position = wave_pos
		return true

	## movingProjectile [B]: het kind "<...>ProjectileMoving" van het prefab rijdt mee met de golf.
	func moving_node() -> Node3D:
		if fx == null:
			return null
		for nm in ["HeroSwordProjectileMoving", "CringeSwordProjectileMoving"]:
			var n: Node3D = fx.node(nm)
			if n:
				return n
		return null

	func slash_color() -> Color:
		return Color(1.0, 0.95, 0.55, 0.9)

	func hp_mult() -> float:
		return 1.0

	func my_fixed_update() -> void:
		if MyTime.time > start_time + float(settings.get("movingProjectileDuration", 0.3)):
			if is_instance_valid(wave_fx):
				wave_fx.queue_free()
			return
		var step := actual_speed * MyTime.fixed_delta
		var em := Combat.enemies()
		if em:
			for e in em.query_sphere(wave_pos + wave_dir * step * 0.5, radius + step + 3.0):
				if hit_once.has(e):
					continue
				var c := Combat.enemy_center(e)
				var t := clampf((c - wave_pos).dot(wave_dir), 0.0, step)
				if (wave_pos + wave_dir * t).distance_to(c) <= radius + float(em.get_radius(e)):
					hit_once[e] = true
					add_effect_hit(e, wave_dir)
					Combat.deal(e, WeaponUtility.weapon_damage_container(weapon, e, (c - Combat.player_center()) * Vector3(1, 0, 1), 0.5 * hp_mult()))
		wave_pos += wave_dir * step
		if is_instance_valid(wave_fx):
			wave_fx.global_position = wave_pos
		var mv := moving_node()
		if mv:
			mv.global_position = wave_pos

	func on_done() -> void:
		if is_instance_valid(wave_fx):
			wave_fx.queue_free()


## ProjectileCringeSword (Corrupted Sword) [B]: zoals HeroSword, zonder doelwit (altijd vooruit), de golf gaat achteruit;
## schade × m(HP): m = (1 − t)² × 1,85 + 0,4 met t = HP-ratio (3,0 bij 1 HP) [A] OutQuad standaard.
class CringeSword:
	extends HeroSword
	func pick_dir(_idx: int) -> Vector3:
		reverse = true
		return Combat.player_forward()

	func slash_color() -> Color:
		return Color(0.7, 0.2, 1.0, 0.9)

	func hp_mult() -> float:
		var p: Node = Run.stage.player if Run.stage else null
		if p == null or not ("health" in p) or p.health == null:
			return 1.0
		var hp := float(p.health.get("hp"))
		if hp <= 1.0:
			return 3.0
		var t := clampf(hp / maxf(float(p.health.get("max_hp")), 1.0), 0.0, 1.0)
		var oq := t * (2.0 - t)
		return (1.0 - oq) * 1.85 + 0.4


## ProjectileShotgun [B]: richting = naar het doel (GetEnemy(pos, 20, 0)) of vooruit, bij richten naar het vizier (aim_dir,
## SphereCast straal 1,0); kegel van 35° en lengte R = 20 × GetSize;
## afval f = clamp((R − afstand)/(0,8 R); 0; 1); schade max(1; ((projectielen − 1) × 0,25 + 1) × f × schade).
class Shotgun:
	extends Zone
	func default_radius() -> float:
		return 20.0

	## psBullets: burst = clamp(projectielen (wapen + speler) + 2; 1; 20) [B] ProjectileShotgun.TryInit
	func attach_unity_fx() -> bool:
		var ref := prefab_ref()
		if ref == "" or not UnityFx.has_fx(ref):
			return false
		var n := clampi(int(weapon.stat("Projectiles") + PlayerStats.get_stat("Projectiles")) + 2, 1, 20)
		fx = UnityFx.attach(ref, self, {"scale": get_size(), "burst_count": n})
		if fx == null:
			return false
		visual = fx
		return true

	func try_init(_idx: int) -> bool:
		follow = false
		set_process(false)          # A1: zonder follow doet my_update niets
		var pc := Combat.player_center()
		var dir := Combat.player_forward()
		var ad: Variant = aim_dir(1.0)          # ProjectileShotgun.GetAttackDir: SphereCast(straal 1,0) bij richten [B]
		if ad is Vector3:
			dir = ad
		else:
			var id := EnemyTargeting.get_enemy(global_position, weapon_range(), 0, use_vision())
			if id >= 0:
				# GetFeetPosition van vijand en speler [B] (eerder het midden van de vijand: schuin omhoog)
				dir = (Combat.enemy_feet(id) - Combat.player_feet()).normalized()
		global_position = pc + Vector3.UP * 0.6 + dir
		basis = look_basis(dir)
		var r := radius
		var raw_qty := int(weapon.stat("Projectiles") + PlayerStats.get_stat("Projectiles")) - 1
		var em := Combat.enemies()
		var k := (tan(deg_to_rad(35.0)) * r - 1.0) / r
		for e in em.query_sphere(global_position + dir * r * 0.5, r * 0.5 + r * 0.7 + 3.0):
			var c := Combat.enemy_center(e)
			var rel := c - global_position
			var along := rel.dot(dir)
			if along < -1.0 or along > r:
				continue
			var lateral := (rel - dir * along).length()
			if lateral > 1.0 + k * maxf(along, 0.0) + float(em.get_radius(e)):
				continue
			var dist := pc.distance_to(c) - float(em.get_radius(e))
			if dist > r:
				continue
			var f := clampf((r - dist) / (0.8 * r), 0.0, 1.0)
			var dc := WeaponUtility.weapon_damage_container(weapon, e, (c - pc) * Vector3(1, 0, 1))
			dc["damage"] = maxf(1.0, (raw_qty * 0.25 + 1.0) * f * float(dc["damage"]))
			Combat.deal(e, dc)
			# A2: niet als de treffer-pool van het wapen vol is (spawn() gaf dan null: geen effect, geen klank)
			if attack and not hit_fx_full():
				attack.projectile_hit(Combat.enemy_closest_point(e, global_position), Color(1, 0.9, 0.6), c - pc)    # ProjectileShotgun.CheckZone: ClosestPoint(plek) [B]
		if not has_unity_fx():
			var pellets := clampi(raw_qty + 3, 1, 20)
			for i in pellets:
				var spread := dir.rotated(Vector3.UP, randf_range(-0.6, 0.6)).rotated(dir.cross(Vector3.UP).normalized(), randf_range(-0.15, 0.15))
				CombatFx.lightning(global_position, global_position + spread * r * randf_range(0.5, 1.0), Color(1, 0.85, 0.5), 0.08)
			CombatFx.hit(global_position, Color(1, 0.8, 0.4), 2.0)
		return true


## ProjectileSniper [B]: richting naar het doel (bereik 999) of vooruit, bij richten naar het vizier (aim_dir, SphereCast
## straal projectileRadius); tot de eerste muur/grond; elke vijand op de lijn
## (dikte 0,5 × GetSize) krijgt een volle klap.
class Sniper:
	extends Zone
	var bullet_dir := Vector3.ZERO
	var max_dist := 0.0
	var travelled := 0.0
	var hit_done := false
	const BULLET_SPEED := 800.0         # [B] ProjectileSniper.bulletSpeed (ctor)

	func default_radius() -> float:
		return 0.5

	## Het kogel-effect (SniperProjectile: spoor over afstand + rookpluim) vliegt met 800 m/s (MyUpdate, deltaTime)
	## tot het raakpunt; daar PoolManager.bulletHit [B].
	func attach_unity_fx() -> bool:
		var ref := prefab_ref()
		if ref == "" or not UnityFx.has_fx(ref):
			return false
		# TryInit [B]: localScale = projectileRadius (0,5 × GetSize) -> het hele effect op halve grootte
		fx = UnityFx.attach(ref, self, {"scale": radius, "vmax": BULLET_SPEED})
		if fx == null:
			return false
		visual = fx
		return true

	func my_update(dt: float) -> void:
		if fx == null or travelled >= max_dist:
			return
		var stepd := minf(BULLET_SPEED * dt, max_dist - travelled)
		global_position += bullet_dir * stepd
		travelled += stepd
		if travelled >= max_dist and not hit_done:
			hit_done = true
			PREFAB_AUDIO.same_frame = true
			spawn_pool_fx("bulletHit", global_position - bullet_dir * 0.01)
			PREFAB_AUDIO.same_frame = false

	func try_init(idx: int) -> bool:
		follow = false
		var pc := Combat.player_center()
		var dir := Combat.player_forward()
		global_position = pc + Vector3.UP * 0.6
		var ad: Variant = aim_dir(radius)       # ProjectileSniper.GetAttackDir: SphereCast(projectileRadius) bij richten [B]
		if ad is Vector3:
			dir = ad
		else:
			var id := EnemyTargeting.get_enemy(global_position, weapon_range(), idx, use_vision())
			if id >= 0:
				# GetFeetPosition van vijand en speler [B] (eerder het midden van de vijand: schuin omhoog)
				dir = (Combat.enemy_feet(id) - Combat.player_feet()).normalized()
		basis = look_basis(dir)
		var max_d := 999.0
		var wall := ray(global_position, global_position + dir * 999.0)
		if not wall.is_empty():
			max_d = global_position.distance_to(wall["position"])
		bullet_dir = dir
		# maxDistance = de afstand van de Raycast (999, laag GroundAndObjects), zonder grens [B] ProjectileSniper.TryInit; de
		# namaak knipte af op 200 m: inslagen ver weg kwamen op 0,25 s in plaats van tot 0,47 s [M] geluid_wapen Bush
		max_dist = max_d
		var em := Combat.enemies()
		var hits: Array = []
		for e in em.query_sphere(global_position + dir * max_d * 0.5, max_d * 0.5 + 3.0):
			var c := Combat.enemy_center(e)
			# SphereCastNonAlloc: ook wat al in de beginbol zit (afstand 0) [B] Unity-documentatie
			var t := clampf((c - global_position).dot(dir), 0.0, max_d)
			if (global_position + dir * t).distance_to(c) <= radius + float(em.get_radius(e)):
				hits.append(e)
		for e in hits:
			Combat.deal(e, WeaponUtility.weapon_damage_container(weapon, e, (Combat.enemy_center(e) - pc) * Vector3(1, 0, 1)))
			if attack and not hit_fx_full():      # A2: niet als de treffer-pool vol is
				attack.projectile_hit(Combat.enemy_closest_point(e, global_position), Color(1, 0.9, 0.6), dir)    # ProjectileSniper.Hitscan: ClosestPoint(beginpunt) [B]
		if not has_unity_fx():
			CombatFx.lightning(global_position, global_position + dir * minf(max_d, 120.0), Color(1, 0.95, 0.7), 0.12)
		return true
