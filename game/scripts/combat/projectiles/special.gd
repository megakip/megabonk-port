extends RefCounted
## Projectielen met een eigen vlucht: Arrow (Bow), Axe, Banana (Bananarang), LightningBolt (Lightning Staff),
## Bluetooth (Wireless Dagger), Rocket (Slutty Rocket), Whirlwind (Tornado), BlackHole, Mines, PoisonFlask,
## BloodMagic, Firefield (Flamewalker). Bronnen: _global/Projectile<X>.c en data/_components/Projectile<X>/*.json.

const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const BATCH_KEY := "mb_batch_hits"



## ProjectileArrow (Bow) [B]: v0 = snelheid + 0,25 A, remt lineair af tot 0 aan het eind (a = v0 / (duur / 0,02));
## doel voor pijl 0 binnen v0²/(2a) (zicht verplicht); de pijlen waaieren uit over ±clamp(n × 2,5; 0; 357,5)°;
## Pierce: elke vijand één keer; een muur stopt de pijl.
class Arrow:
	extends ProjectileBase
	static var base_dir := Vector3.INF
	var decel := 0.0

	func np_ok() -> bool:                 # PE1 projectiel-pool (ProjectileBase.np_on)
		return true

	func np_reset_cls() -> void:
		decel = 0.0

	func default_radius() -> float:
		return 0.6

	func try_init(idx: int) -> bool:
		# PE3 (c): snelheid en duur van de aanval (WeaponAttack.stats_fresh, zelfde getallen)
		var ac: bool = attack != null and attack.weapon == weapon
		speed = (attack.st_speed if ac else WeaponUtility.projectile_speed(weapon)) + 0.25 * size_a()
		decel = speed / ((attack.st_duration if ac else WeaponUtility.duration(weapon)) / 0.02)
		global_position = Combat.player_center()
		if idx == 0:
			base_dir = Vector3.INF
			var rng := speed * speed / (2.0 * maxf(decel, 1e-6))
			var id := EnemyTargeting.get_enemy(global_position, rng, 0, true)
			if id >= 0:
				# ProjectileArrow: GetFeetPosition van vijand en speler [B]
				base_dir = (Combat.enemy_feet(id) - Combat.player_feet()).normalized()
		if base_dir == Vector3.INF:
			return false
		var n := attack.quantity if attack else 1
		var ang := 0.0
		if n >= 2:
			var s := clampf(n * 2.5, 0.0, 357.5)
			ang = lerpf(-s, s, float(idx) / (n - 1))
		var d := base_dir.rotated(Vector3.UP, deg_to_rad(ang))
		basis = look_basis(d)
		return true

	func get_movement_direction() -> Vector3:
		return forward()

	## PE2: decel geldt per 50 Hz-tik; per echte tik dus decel x tick_k (het bereik v0²/2a blijft; op 50 Hz precies decel)
	func my_fixed_update() -> void:
		speed = clampf(speed - decel * tq(), 0.0, 99.0)

	func build_visual() -> void:
		visual = prefab_visual(get_size())
		if visual == null:
			glow(Color(1, 1, 0.8), 0.6)


## ProjectileAxe [B]: geen doelwit; waaier ±clamp(n × 12; 0; 348)°; vliegt in 0,3 s (InOutCirc) naar
## start + richting × (straal × 1,1 + 3,4) (korter bij een muur) en draait daar; elke 0,25 s raakt hij elke vijand
## in de bol 3,2 × GetSize (gebundeld per tick).
class Axe:
	extends ProjectileBase
	static var _pop_counts: Dictionary = {}   # numTimesEnemiesHitThisTick (alle bijlen samen) [B]
	static var _has_damage := false
	var start := Vector3.ZERO
	var desired := Vector3.ZERO
	var move_t := 0.0
	var next_check := 0.0

	func default_radius() -> float:
		return 3.2

	func try_init(idx: int) -> bool:
		var n := attack.quantity if attack else 1
		var ang := 0.0
		if n >= 2:
			var s := clampf(n * 12.0, 0.0, 348.0)
			ang = lerpf(-s, s, float(idx) / (n - 1))
		var dir := Combat.player_forward().rotated(Vector3.UP, deg_to_rad(ang))
		start = Combat.player_center()
		var fo := radius * 1.1 + 3.4
		desired = start + dir * fo
		var hit := ray(start, desired)
		if not hit.is_empty():
			desired = hit["position"] - dir * radius
		global_position = start
		basis = look_basis(dir)
		# ProjectileAxe.TryInit: bij projectileIndex 0 sfx.Play en sfxLoop (SpinAudio: AxeSpin 0,25, lus) aan [B]
		if idx == 0 and prefab_ref() != "":
			PREFAB_AUDIO.start_child(prefab_ref(), self, "SpinAudio")
		return true

	func step_movement() -> void:
		pass

	func check_spawn_collision() -> void:
		pass

	static func in_out_circ(t: float) -> float:
		if t < 0.5:
			return (1.0 - sqrt(1.0 - 4.0 * t * t)) / 2.0
		return (sqrt(1.0 - pow(-2.0 * t + 2.0, 2.0)) + 1.0) / 2.0

	func my_update(dt: float) -> void:
		move_t = minf(move_t + dt / 0.3, 1.0)
		global_position = start.lerp(desired, in_out_circ(move_t))
		if visual:
			visual.rotate_y(dt * 20.0)

	## MyFixedUpdate (CheckDamage) [B]: elke collisionCooldown telt elke vijand in de bol rond de bijl (tijdens het
	## wegvliegen op de plek van de InOutCirc-baan) +1 in de statische lijst; LateUpdate (TryPopDamage) betaalt uit.
	func my_fixed_update() -> void:
		if next_check > MyTime.time:
			return
		next_check = MyTime.f32(MyTime.time + MyTime.f32(float(settings.get("collisionCooldown", 0.25))))
		var at := start.lerp(desired, clampf(in_out_circ(move_t), 0.0, 1.0)) if move_t < 1.0 else global_position
		for e in Combat.overlap(at, radius):
			_pop_counts[e] = int(_pop_counts.get(e, 0)) + 1
			_has_damage = true

	## LateUpdate -> TryPopDamage [B]: de eerste bijl die aan de beurt is betaalt de hele lijst uit, één keer per beeld
	## (niet per natuurkundestap): schade x aantal, het treffer-effect voor de eerste 5, de klank alleen bij de eerste.
	## Eerder deed de namaak dit in de natuurkundestap: elke klap een beeld voor het origineel (AudioLog ziet een klank uit
	## LateUpdate pas het beeld erna) [M] geluid_wapen Ogre (+359 tegen +360 beelden na de stage-start).
	func _process(dt: float) -> void:
		super._process(dt)
		if not _has_damage or finished or MyTime.paused:
			return
		_has_damage = false
		var counts := _pop_counts
		_pop_counts = {}
		var pc := Combat.player_center()
		var n := 0
		PREFAB_AUDIO.late_update = true
		for e in counts:
			if not Combat.alive(e):
				continue
			Combat.deal(e, WeaponUtility.weapon_damage_container(weapon, e, (Combat.enemy_pos(e) - pc) * Vector3(1, 0, 1), float(counts[e])))
			if attack and n < 5:
				# ProjectileAxe.TryPopDamage: ClosestPoint(plek), richting XZ(vijand - speler) [B]
				attack.projectile_hit(closest_point(e, global_position), Color(1, 0.9, 0.6), (Combat.enemy_pos(e) - pc) * Vector3(1, 0, 1), true, n == 0)
			n += 1
		PREFAB_AUDIO.late_update = false

	func build_visual() -> void:
		visual = Node3D.new()
		add_child(visual)
		var m := prefab_visual(get_size() * 1.6)
		if m:
			remove_child(m)
			visual.add_child(m)
			m.rotation_degrees = Vector3(90, 0, 0)
		CombatFx.ring(global_position, radius, Color(1, 1, 1, 0.3), 0.2)


## ProjectileBanana (Bananarang) [B]: doel nodig; vliegt met 55 × snelheid per s weg en draait in ±1,43 s terug
## (returnTime += dt × 0,7; v = lerp(start, naar speler, t) × max); gevangen na 0,5 s als hij binnen 0,5 × straal is;
## botst met grond en objecten (glijdt erlangs); elke vijand hoogstens elke 0,24 s per banaan, via twee routes (StepMovement
## en CheckRadiusDamage + LateUpdate), dus een vijand die in de bol komt krijgt twee klappen in hetzelfde beeld.
class Banana:
	extends ProjectileBase
	const HIT_COOLDOWN := 0.24            # ctor hitCooldown [B]
	var start_dir := Vector3.ZERO
	var max_speed := 0.0
	var return_t := 0.0
	var vel := Vector3.ZERO
	var ready_at := 0.0
	var cooldowns: Dictionary = {}        # enemyHitCooldowns
	var dir_to_player := Vector3.ZERO
	var next_check_damage := 0.0
	# CheckRadiusDamage telt per vijand op (statisch, alle bananen samen); LateUpdate betaalt het uit [B]
	static var _pop_counts: Dictionary = {}
	static var _has_damage := false
	# De banaan komt uit de pool (hetzelfde object, LIFO) en zijn Rigidbody houdt de snelheid van de vorige worp: in de stap
	# waarin hij weer aan gaat, draait zijn FixedUpdate nog niet maar de natuurkunde wel, dus hij schuift eerst nog een stap
	# met de oude snelheid (terug naar de speler). Gemeten: de tweede worp begint 1 m verschoven, in de richting van de
	# laatste terugweg-stap; de eerste worp (nieuw object, snelheid 0) niet [M] projectiles.csv Monke.
	static var _slot_vel: Dictionary = {}       # pool_key -> rb.velocity bij het opbergen
	var _old_vel := Vector3.ZERO

	func default_radius() -> float:
		return 1.25

	func try_init(idx: int) -> bool:
		var id := EnemyTargeting.get_enemy(global_position, weapon_range(), idx, use_vision())
		if id < 0:
			return false
		start_dir = (Combat.enemy_center(id) - global_position).normalized()
		max_speed = speed * 55.0
		vel = start_dir * max_speed
		ready_at = MyTime.time + 0.5
		_old_vel = Vector3.ZERO if pool_new else _slot_vel.get(pool_key, Vector3.ZERO)
		return true

	func born_step() -> void:
		if _old_vel != Vector3.ZERO:
			_physics_move(_old_vel * MyTime.fixed_delta)

	func projectile_done() -> void:
		if not finished and pool_key != "":
			_slot_vel[pool_key] = vel
		super.projectile_done()

	func _on_cooldown(e: int) -> bool:
		return cooldowns.has(e) and MyTime.f32(MyTime.time - float(cooldowns[e])) < HIT_COOLDOWN

	## MyFixedUpdate [B]: (1) gevangen als |MyPlayer.position (midden capsule) - banaan|^2 < (0,5 x straal)^2;
	## (2) CheckRadiusDamage: elke hitCooldown telt elke vijand in de bol die niet op wachttijd staat +1 in de statische
	## lijst (uitbetaald in LateUpdate, zie _process); (3) richting naar de speler en de nieuwe snelheid.
	func my_fixed_update() -> void:
		var pc := Combat.player_center()
		if MyTime.time >= ready_at and global_position.distance_squared_to(pc) < pow(0.5 * radius, 2.0):
			projectile_done()
			return
		if next_check_damage <= MyTime.time:
			next_check_damage = MyTime.f32(MyTime.time + HIT_COOLDOWN)
			for e in Combat.overlap(global_position, radius):
				if not _on_cooldown(e):
					_pop_counts[e] = int(_pop_counts.get(e, 0)) + 1
					_has_damage = true
		dir_to_player = (pc - global_position).normalized()
		return_t = clampf(return_t + MyTime.fixed_delta * 0.7, 0.0, 1.0)
		vel = start_dir.lerp(dir_to_player, return_t) * max_speed

	## StepMovement [B]: CheckCollision op elke vijand in de bol -> HitEnemy (wachttijd per vijand; klap met
	## WeaponAttack.ProjectileHit, altijd met klank); de SphereCast vooruit reikt projectileSpeed x 0,02 = 0,02 m en telt
	## hier niet; daarna rb.velocity (de natuurkunde verplaatst hem na de stap).
	func step_movement() -> void:
		for e in Combat.overlap(global_position, radius):
			_hit_enemy(e)
		_physics_move(vel * MyTime.fixed_delta)

	## De banaan is een Rigidbody (zonder zwaartekracht) met een bol van 0,5 op laag GroundAndObject, en die botst met
	## Ground en Object [B] prefab BananaProjectile + PhysicsManager-laagmatrix. De snelheid wordt elke stap opnieuw gezet:
	## tegen de grond of een object glijdt hij erlangs. Eerder vloog de namaak er doorheen: de worp naar het midden van een
	## goblin (lager dan de werphoogte) dook tot 4 m onder de speler, en de terugweg kwam van onder de grond, steiler en
	## horizontaal trager: de klap op de terugweg 3 beelden na het origineel (4,867 tegen 4,800-4,817 s) [M] terugslag.
	## Contact met de grond zoals PhysX [M] projectiles.csv (log_proj_pos, Monke): het contact ontstaat vóór de stap, dus
	## de eerste stap naar beneden zakt de bol erin (0,407 in plaats van 0,5), en daarna duwt elke stap 80 % van de indringing
	## terug (0,481, 0,496, 0,499). Zolang hij tegen de grond aan beweegt, valt de snelheid naar de grond weg en remt de
	## wrijving de rest met 0,6 x die snelheid af (standaardmateriaal: banaan en grond hebben geen eigen PhysicMaterial,
	## PhysicsManager ook niet) [B]: over de grond 0,586 m per tik zoals het origineel, de namaak deed 0,728 (zonder wrijving),
	## en de banaan kwam 2 m verder: de klap op de terugweg viel een beeld te laat.
	const FRICTION := 0.6                 # Unity-standaardmateriaal, dynamische wrijving, combinatie gemiddelde [B]
	const CONTACT_OFFSET := 0.02          # 2 x m_DefaultContactOffset 0,01 [B] PhysicsManager
	const DEPENETRATE := 0.8              # deel van de indringing dat per stap terug gaat [M]

	func _physics_move(step: Vector3) -> void:
		var r := 0.5 * get_size()
		var map: Node = Run.stage.map if Run.stage else null
		var p := global_position
		if map and map.has_method("ground_height"):
			var gh: float = map.ground_height(p.x, p.z)
			if not is_nan(gh) and p.y - (gh + r) <= CONTACT_OFFSET:
				var gn: Vector3 = map.ground_normal(p.x, p.z) if map.has_method("ground_normal") else Vector3.UP
				step = _contact(step, gn, maxf(0.0, gh + r - p.y) * DEPENETRATE)
		var next := p + step
		if step.length_squared() > 1e-10:
			var dir := step.normalized()
			var hit := ray(p, next + dir * r, 1 << 12)
			if not hit.is_empty():
				var n: Vector3 = hit["normal"]
				var stop: Vector3 = hit["position"] - dir * r
				next = stop + _contact(next - stop, n)
		if map and map.has_method("ground_height"):
			# niet door de grond heen (één stap kan hooguit tot het midden van de bol zakken)
			var gh2: float = map.ground_height(next.x, next.z)
			if not is_nan(gh2) and next.y < gh2:
				next.y = gh2
		global_position = next

	## Een stap tegen een vlak met normaal n (push: hoe ver de stap hem eruit duwt): de normaal-impuls is wat naar het vlak
	## gaat plus het terugduwen, en de wrijving remt de rest met FRICTION x die impuls; de eerste stap na het inzakken
	## verliest zo 0,18 m (0,6 x (0,225 + 0,074)) zoals het origineel [M].
	func _contact(step: Vector3, n: Vector3, push := 0.0) -> Vector3:
		var vn := step.dot(n)
		var imp := maxf(0.0, push - vn)
		if imp <= 0.0:
			return step
		var t := step - n * vn
		var tl := t.length()
		var tt := t * (maxf(0.0, tl - FRICTION * imp) / tl) if tl > 1e-9 else Vector3.ZERO
		return tt + n * maxf(vn, push)

	func _hit_enemy(e: int) -> bool:
		if _on_cooldown(e) or not Combat.alive(e):
			return false
		Combat.deal(e, WeaponUtility.weapon_damage_container(weapon, e, -dir_to_player * Vector3(1, 0, 1)))
		if attack:
			attack.projectile_hit(closest_point(e, global_position), Color(1, 0.9, 0.6), vel, true, true)
		cooldowns[e] = MyTime.time
		return true

	## De gewone ProjectileBase.CheckSpawnCollision [B]: de eerste vijand binnen de straal -> CheckCollision (HitEnemy).
	## Eerder sloeg de namaak dit over: de klap bij de worp kwam een beeld na het origineel (3,467 tegen 3,450 s, alle
	## zes worpen) [M] geluid_wapen Monke
	func check_spawn_collision() -> void:
		var ids := Combat.overlap(global_position, radius)
		if not ids.is_empty():
			_hit_enemy(ids[0])

	## LateUpdate (TryPopDamage) [B]: de eerste banaan die aan de beurt is betaalt de hele lijst uit: per vijand de schade x
	## het aantal keer, wachttijd van deze banaan op nu, het treffer-effect voor de eerste 5, de klank alleen bij de eerste.
	## Zo krijgt een goblin die in de bol komt twee klappen in hetzelfde beeld (StepMovement en deze) [M] log_hits Monke
	## (3,467 en 3,483 s in de stagetijd van FixedUpdate en LateUpdate); de namaak had alleen de eerste.
	func _process(dt: float) -> void:
		super._process(dt)
		if not _has_damage or finished or MyTime.paused:
			return
		_has_damage = false
		var counts := _pop_counts
		_pop_counts = {}
		var n := 0
		PREFAB_AUDIO.late_update = true
		for e in counts:
			if not Combat.alive(e):
				continue
			var dc := WeaponUtility.weapon_damage_container(weapon, e, -dir_to_player * Vector3(1, 0, 1))
			dc["damage"] = float(dc.get("damage", 0.0)) * int(counts[e])
			Combat.deal(e, dc)
			cooldowns[e] = MyTime.time
			if attack and n < 5:
				# ProjectileBanana.TryPopDamage: richting XZ(vijand - speler) [B]
				attack.projectile_hit(closest_point(e, global_position), Color(1, 0.9, 0.6), (Combat.enemy_pos(e) - Combat.player_center()) * Vector3(1, 0, 1), true, n == 0)
			n += 1
		PREFAB_AUDIO.late_update = false

	func my_update(dt: float) -> void:
		if visual:
			visual.rotate_y(deg_to_rad(1200.0) * dt)

	func build_visual() -> void:
		visual = Node3D.new()
		add_child(visual)
		var m := prefab_visual(get_size())
		if m:
			remove_child(m)
			visual.add_child(m)
		else:
			var s := CombatFx.sprite(Color(1, 0.9, 0.2), 1.6 * get_size(), CombatFx.TEX_SOFT, false)
			visual.add_child(s)


## ProjectileLightningBolt (Lightning Staff) [B]: meteen een inslag op het doel (volle schade, Lightning) en
## maxBounces sprongen binnen 7 × A naar willekeurige nieuwe vijanden met 0,5 × de schade (proc 0,5).
class LightningBolt:
	extends ProjectileBase
	func default_radius() -> float:
		return 0.0

	func try_init(idx: int) -> bool:
		var id := EnemyTargeting.get_enemy(global_position, weapon_range(), idx, use_vision())
		if id < 0:
			return false
		var c := Combat.enemy_center(id)
		var dc := WeaponUtility.weapon_damage_container(weapon, id, (c - Combat.player_center()) * Vector3(1, 0, 1))
		dc["element"] = "Lightning"
		# WeaponUtility.LightningStrike [B]: lightningStrikePrefab op het midden van de vijand + XZ(insideUnitSphere) × 0,25
		var rv := Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)).limit_length(1.0) * 0.25
		if spawn_pool_fx("lightningStrikePrefab", c + rv) == null:
			CombatFx.lightning(c + Vector3(randf_range(-2, 2), 16.0, randf_range(-2, 2)), c, Color(0.6, 0.8, 1.0), 0.22)
		var dealt := Combat.deal(id, dc)
		chain(id, max_bounces, 7.0 * size_a(), float(dc["damage"]) if dealt <= 0.0 else dealt, 0.5)
		return true

	## WeaponUtility.ChainLightning [B]: elke sprong 0,5 × de oorspronkelijke schade (niet steeds minder).
	func chain(first: int, n: int, rng: float, dmg: float, proc: float) -> void:
		var visited := {first: true}
		var pos := Combat.enemy_center(first)
		var line := PackedVector3Array([pos])
		var ref := LightningBolt_chain_ref()
		for i in n:
			var cand: Array = []
			for e in Combat.overlap(pos, rng):
				if not visited.has(e) and Combat.alive(e):
					cand.append(e)
			if cand.is_empty():
				break
			var e: int = cand[randi() % cand.size()]
			var nxt := Combat.enemy_center(e)
			if ref == "":
				CombatFx.lightning(pos, nxt, Color(0.6, 0.8, 1.0), 0.15)
			line.append(nxt)
			Combat.damage_raw(e, dmg * 0.5, weapon.id, proc, "Lightning")
			visited[e] = true
			pos = nxt
		# WeaponUtility.ChainLightning [B]: één ChainLightning (LineRenderer, wereldruimte) door alle punten, 0,18 s
		if ref != "" and line.size() >= 2:
			var fx2 := UnityFx.spawn(ref, Transform3D(), null, {"timeout": 0.18})
			if fx2:
				fx2.set_line_positions(line)

	static func LightningBolt_chain_ref() -> String:
		var r := pool_fx("chainLightningFx")
		return r if r != "" and UnityFx.has_fx(r) else ""

	func use_unity_fx() -> bool:
		return false

	func _ready() -> void:
		set_physics_process(false)

	func build_visual() -> void:
		finished = true
		queue_free()


## ProjectileBluetooth (Wireless Dagger) [B]: zoekt zelf zijn doel elke tick (homing); raakt als |naar doel|² <= straal;
## daarna een nieuw doel (index 1, niet het vorige); muren genegeerd; maxBounces + 1 treffers.
class Bluetooth:
	extends ProjectileBase
	var target := -1
	var last_target := -1

	func default_radius() -> float:
		return 0.3

	func try_init(idx: int) -> bool:
		global_position += forward() * UnityConv.vec(weapon.data.get("spawnOffset", {})).z
		target = EnemyTargeting.get_enemy(global_position, weapon_range(), idx, use_vision())
		if target < 0:
			return false
		last_target = target
		direction = (Combat.enemy_center(target) - global_position).normalized()
		basis = look_basis(direction)
		return true

	func check_spawn_collision() -> void:
		pass

	func find_movement_direction() -> void:
		target = EnemyTargeting.get_enemy(global_position, weapon_range(), 1, use_vision(), last_target)
		last_target = target

	func step_movement() -> void:
		if target < 0 or not Combat.alive(target):
			find_movement_direction()
			if target < 0:
				projectile_done()
				return
		var to_t := Combat.enemy_center(target) - global_position
		var step := to_t.normalized() * (speed * tq())     # PE2: de afstand van deze tik (op 50 Hz precies speed)
		# ProjectileBluetooth.StepMovement [B]: raak als |naar het midden|² <= projectileRadius (zonder de straal van de
		# vijand), en beweeg in dezelfde tik toch nog naar het oude doel. Eerder telde de namaak de vijandstraal mee en
		# stopte: de dolk raakte ~0,6 m te vroeg, en na de eerste treffer vond hij vaak geen tweede (Tony Hit2 9 tegen 12:
		# in het origineel twee treffers per worp, 0,07-0,08 s na elkaar) [M] geluid_wapen TonyMcZoom
		if to_t.length_squared() <= radius:
			hit_target()
			if finished:
				return
		if to_t.length_squared() < step.length_squared():
			step = to_t
		global_position += step
		if step.length_squared() > 1e-8:
			basis = look_basis(step)

	func hit_target() -> void:
		var c := Combat.enemy_center(target)
		Combat.deal(target, WeaponUtility.weapon_damage_container(weapon, target, (c - global_position) * Vector3(1, 0, 1)))
		if attack:
			# ProjectileBluetooth.HitTarget: target.collider.ClosestPointOnBounds(plek), richting genormaliseerd naar het doel [B]
			attack.projectile_hit(Combat.enemy_closest_on_bounds(target, global_position), Color(0.5, 0.8, 1.0), (c - global_position).normalized())
		var old := bounces
		bounces += 1
		if max_bounces <= old:
			projectile_done()
			return
		find_movement_direction()
		if target < 0:
			projectile_done()

	func build_visual() -> void:
		visual = prefab_visual(get_size())
		if visual == null:
			glow(Color(0.4, 0.8, 1.0), 0.6)
		trail_fx = CombatFx.trail(Color(0.4, 0.7, 1.0), 0.4)
		add_child(trail_fx)


## ProjectileRocket + Rocket (Slutty Rocket) [B]: doel nodig; snelheid 0,45 × snelheid per tick; eerst omhoog
## (upTime 0,5 / ProjectileSpeed) en dan sturend naar het doel; geen doel: elke 0,5 s een willekeurige vijand binnen 30 m;
## 3,0 s levensduur; raakt één vijand (straal 0,4) of de grond.
class Rocket:
	extends ProjectileBase
	var target := -1
	var spawned_at := 0.0
	var up_time := 0.5
	var start_dir := Vector3.UP
	var cur_dir := Vector3.UP
	var last_dir := Vector3.UP
	var next_search := 0.0

	func default_radius() -> float:
		return 0.4

	func try_init(idx: int) -> bool:
		target = EnemyTargeting.get_enemy(global_position, weapon_range(), idx, use_vision())
		if target < 0:
			return false
		speed = WeaponUtility.projectile_speed(weapon) * 0.45
		up_time = 0.5 / maxf(PlayerStats.get_stat("ProjectileSpeedMultiplier"), 0.01)
		spawned_at = MyTime.time
		expiration = MyTime.time + 3.0
		radius = 0.4
		var r := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)).limit_length(1.0)
		start_dir = (Vector3.UP + 0.5 * r).normalized()
		cur_dir = start_dir
		last_dir = Vector3.UP
		return true

	func get_movement_direction() -> Vector3:
		return last_dir

	func my_fixed_update() -> void:
		if target < 0 or not Combat.alive(target):
			target = -1
			if MyTime.time >= next_search:
				next_search = MyTime.time + 0.5
				var near := Combat.enemies_in_radius(global_position, 30.0)
				if not near.is_empty():
					target = near[randi() % near.size()]
		if target < 0:
			return
		var t := clampf((MyTime.time - spawned_at) / up_time, 0.0, 1.0)
		var w := 1.0 - t
		var lf := clampf(0.02 * 10.0 * speed, 0.0, 1.0)
		var tk := tq()
		if tk != 1.0:
			lf = 1.0 - pow(1.0 - lf, tk)        # PE2: tick_k keer de bocht van één 50 Hz-tik (alleen als tick_k niet 1,0 is)
		cur_dir = cur_dir.lerp((Combat.enemy_center(target) - global_position).normalized(), lf)
		last_dir = (w * start_dir + (1.0 - w) * cur_dir).normalized() if w > 0.0 else cur_dir.normalized()
		basis = look_basis(last_dir)

	func hit_enemy(id: int, _n: Vector3) -> bool:
		if not Combat.alive(id):
			return false
		var c := Combat.enemy_center(id)
		Combat.deal(id, WeaponUtility.weapon_damage_container(weapon, id, (c - Combat.player_center()) * Vector3(1, 0, 1)))
		_boom(global_position)
		projectile_done()
		return true

	func hit_other(_n: Vector3) -> void:
		_boom(global_position)
		projectile_done()

	func on_timeout() -> void:
		_boom(global_position + forward())

	## Rocket: explosionPool = PoolManager.explosionFx (RocketExplosion) [B]
	func _boom(p: Vector3) -> void:
		if spawn_pool_fx("explosionFx", p) == null:
			CombatFx.explosion(p, 2.0, Color(1, 0.5, 0.2), 0.3)

	func build_visual() -> void:
		visual = prefab_visual(1.0)
		if visual == null:
			glow(Color(1, 0.6, 0.3), 0.7, false)
		trail_fx = CombatFx.trail(Color(1, 0.6, 0.3), 0.6, 24, 0.5)
		add_child(trail_fx)


## ProjectileWhirlwind (Tornado) [B]: vanaf de voeten recht naar het doel (y niet omhoog) met 20 × ProjectileSpeed per s;
## elke 0,5 s raakt hij elke vijand in de bol 2,0 × A; treffers tellen niet als stuiter.
class Whirlwind:
	extends ProjectileBase
	var vel := Vector3.ZERO
	var cooldowns: Dictionary = {}
	var next_check_damage := 0.0          # CheckRadiusDamage (MyFixedUpdate)
	static var _slot_vel: Dictionary = {}       # pool_key -> rb.velocity bij het opbergen (zie born_step)
	var _old_vel := Vector3.ZERO

	func default_radius() -> float:
		return 2.0

	func try_init(idx: int) -> bool:
		global_position = Combat.player_feet()
		var id := EnemyTargeting.get_enemy(global_position, weapon_range(), idx, use_vision())
		if id < 0:
			return false
		var d := (Combat.enemy_center(id) - global_position).normalized()
		if d.y > 0.0:
			d.y = 0.0
		vel = d * WeaponUtility.projectile_speed(weapon)
		radius = 2.0 * size_a()
		_old_vel = Vector3.ZERO if pool_new else _slot_vel.get(pool_key, Vector3.ZERO)
		return true

	## Geen eigen CheckSpawnCollision in ProjectileWhirlwind, dus de gewone [B]: de eerste vijand binnen de straal rond
	## het projectiel -> CheckCollision -> HitEnemy (met de wachttijd per vijand). Eerder sloeg de namaak dit over: de
	## klap op een goblin naast de speler kwam een beeld na het origineel (3,683 tegen 3,667 s) [M] geluid_wapen Birdo
	func check_spawn_collision() -> void:
		var ids := Combat.overlap(global_position, radius)
		if not ids.is_empty():
			_hit(ids[0])

	## HitEnemy [B]: niet binnen hitCooldown 0,5 s (ctor) na de vorige klap op deze vijand; geeft true bij een klap.
	func _hit(e: int) -> bool:
		if not Combat.alive(e):
			return false
		if MyTime.f32(MyTime.time - float(cooldowns.get(e, -99.0))) < 0.5:
			return false
		cooldowns[e] = MyTime.time
		Combat.deal(e, WeaponUtility.weapon_damage_container(weapon, e, (Combat.enemy_pos(e) - Combat.player_center()) * Vector3(1, 0, 1)))
		# ProjectileWhirlwind: WeaponAttack.ProjectileHit per klap [B]
		if attack:
			attack.projectile_hit(closest_point(e, global_position), Color(1, 0.9, 0.6), vel)
		return true

	## MyFixedUpdate (CheckRadiusDamage) [B]: elke hitCooldown krijgt elke vijand binnen de straal rond rb.position een
	## klap (HitEnemy, met de wachttijd per vijand).
	func my_fixed_update() -> void:
		if next_check_damage <= MyTime.time:
			next_check_damage = MyTime.f32(MyTime.time + 0.5)
			for e in Combat.overlap(global_position, radius):
				_hit(e)

	## StepMovement [B]: een bol op positie + omhoog x straal (CheckCollision tot de eerste klap), anders een SphereCast van
	## één stap vooruit (eerste vijand); dan rb.velocity = richting x snelheid, en de natuurkunde verplaatst hem na de
	## stap. Eerder bewoog de namaak eerst en keek dan (met de bol op halve hoogte): klappen een beeld te vroeg (tornado 3:
	## 5,583 tegen 5,600 s) [M] geluid_wapen Birdo.
	func step_movement() -> void:
		var rp := global_position + Vector3.UP * radius
		var hit := false
		for e in Combat.overlap(rp, radius):
			if _hit(e):
				hit = true
				break
		if not hit and vel.length_squared() > 1e-8:
			# SphereCast: wat de bol in deze stap raakt en er aan het begin nog niet in zat (Unity telt overlap aan het
			# begin niet mee), met dezelfde capsule als de bol-test; de dichtstbijzijnde eerst
			var ahead := rp + vel * MyTime.fixed_delta
			var start_ids := Combat.overlap_direct(rp, radius)     # SphereCast: PhysX zelf, geen scan-cache [B]
			var best := -1
			var best_d := INF
			for e in Combat.overlap_direct(ahead, radius):
				if start_ids.has(e):
					continue
				var d := rp.distance_squared_to(Combat.enemy_pos(e))
				if d < best_d:
					best_d = d
					best = e
			if best >= 0:
				_hit(best)
		_move(vel * MyTime.fixed_delta)

	func _move(step: Vector3) -> void:
		var next := global_position + step
		var wall := ray(global_position + Vector3.UP, next + Vector3.UP)
		if wall.is_empty():
			global_position = next
		# grond volgen [A] (Rigidbody met botsing op Ground/Object)
		var map: Node = Run.stage.map if Run.stage else null
		if map and map.has_method("ground_height"):
			var gh: float = map.ground_height(global_position.x, global_position.z)
			if not is_nan(gh):
				global_position.y = gh

	## Uit de pool met de Rigidbody-snelheid van de vorige tornado: in de stap waarin hij weer aan gaat eerst een stap met
	## die oude snelheid, zoals de banaan [M] projectiles.csv Birdo (tweede tornado 0,19/-0,33 m verschoven = de oude stap).
	func born_step() -> void:
		if _old_vel != Vector3.ZERO:
			_move(_old_vel * MyTime.fixed_delta)

	func projectile_done() -> void:
		if not finished and pool_key != "":
			_slot_vel[pool_key] = vel
		super.projectile_done()

	func my_update(dt: float) -> void:
		if visual:
			visual.rotate_y(dt * 14.0)

	func build_visual() -> void:
		visual = Node3D.new()
		add_child(visual)
		for i in 5:
			var s := CombatFx.sprite(Color(0.85, 0.95, 1.0, 0.55), radius * (0.6 + i * 0.25), CombatFx.TEX_SOFT, false)
			s.position = Vector3(0.3 * sin(i), i * radius * 0.45, 0.3 * cos(i))
			visual.add_child(s)


## ProjectileBlackHole [B]: in 2,0 s (OutQuad) naar 8 m + straal × 1,1 voor de speler richting het doel; elke 0,25 s
## krijgt elke vijand in de bol (straal 1,5 × GetSize, max 17,5) een klap zonder terugslag en wordt (niet stage-baas)
## naar het gat gezogen (debuff "Suck" voor de vijand-kant).
class BlackHole:
	extends ProjectileBase
	var start := Vector3.ZERO
	var desired := Vector3.ZERO
	var move_t := 0.0
	var next_check := 0.0
	var sucked: Dictionary = {}

	func default_radius() -> float:
		return 1.5

	func try_init(idx: int) -> bool:
		var id := EnemyTargeting.get_enemy(global_position, weapon_range(), idx, use_vision())
		if id < 0:
			return false
		var fo := radius * 1.1 + 8.0
		start = Combat.player_center()
		# ProjectileBlackHole.TryInit: richting van de voeten van de speler naar de voeten van de vijand [B]. Eerder naar het
		# midden van de vijand: het gat steeg onder ~29 graden tot 4,6 m boven de grond, de gezogen vijanden (die op de
		# grond blijven) vielen buiten de straal en het gat raakte 3 keer in plaats van ~8 [M] geluid_wapen Spaceman
		var dir: Vector3 = (Combat.enemy_feet(id) - Combat.player_feet()).normalized()
		desired = start + dir * fo
		var hit := ray(start, desired)
		if not hit.is_empty():
			desired = hit["position"] - dir * radius
		radius = minf(17.5, radius)
		global_position = start
		return true

	func step_movement() -> void:
		pass

	func check_spawn_collision() -> void:
		pass

	func my_update(dt: float) -> void:
		move_t = minf(move_t + dt / float(settings.get("moveTime", 2.0)), 1.0)
		var oq := move_t * (2.0 - move_t)
		global_position = start.lerp(desired, oq)
		if visual:
			var left := expiration - MyTime.time
			visual.scale = Vector3.ONE * clampf(left / 0.3, 0.0, 1.0)
			visual.rotate_y(dt * 3.0)

	func my_fixed_update() -> void:
		if MyTime.time < next_check:
			return
		next_check = MyTime.time + float(settings.get("collisionCooldown", 0.25))
		var pc := Combat.player_center()
		var first := true
		for e in Combat.overlap(global_position, radius):
			var dc := WeaponUtility.weapon_damage_container(weapon, e, (Combat.enemy_pos(e) - pc) * Vector3(1, 0, 1))
			dc["knockback"] = 0.0
			Combat.deal(e, dc)
			# ProjectileBlackHole: EffectManager.EnemyHitEffect per klap, useSfx alleen de eerste per tik [B]
			if attack:
				# richting XZ(vijand - speler) [B] ProjectileBlackHole.CheckDamage
				attack.projectile_hit(closest_point(e, global_position), Color(1, 0.9, 0.6), (Combat.enemy_pos(e) - pc) * Vector3(1, 0, 1), true, first)
			first = false
			var em := Combat.enemies()
			if em and em.is_alive(e) and (int(em.get_flags(e)) & 4) == 0:
				Combat.extra("suck", [e, self])      # EnemyMovementRb.Suck(transform): het doel volgt het gat [B]
				sucked[e] = true

	func on_done() -> void:
		var em := Combat.enemies()
		if em:
			for e in sucked:
				if em.is_alive(e):
					Combat.extra("stop_suck", [e])

	func build_visual() -> void:
		visual = Node3D.new()
		add_child(visual)
		var core := CombatFx.sprite(Color(0.05, 0.0, 0.1, 0.95), radius * 1.2, CombatFx.TEX_SOFT, false)
		visual.add_child(core)
		var rim := CombatFx.sprite(Color(0.6, 0.2, 1.0), radius * 2.2)
		visual.add_child(rim)


## ProjectileMines [B]: valt bij de speler op de grond; na 0,5 s elke 0,5 s: een vijand binnen 2 × clamp(1 + (A−1) × 0,3; 1; 3)
## laat hem ontploffen: elke vijand binnen 5 × A krijgt één klap; na de levensduur verdwijnt hij zonder ontploffing.
class Mines:
	extends ProjectileBase
	var spawned_at := 0.0
	var next_check := 0.0
	var check_r := 2.0
	var scale_mult := 1.0
	var vy := 0.0

	func default_radius() -> float:
		return 5.0

	func try_init(_idx: int) -> bool:
		spawned_at = MyTime.time
		scale_mult = clampf(1.0 + (size_a() - 1.0) * 0.3, 1.0, 3.0)
		check_r = 2.0 * scale_mult
		radius = float(settings.get("projectileRadius", 5.0)) * size_a()
		global_position = Combat.player_center()
		return true

	func check_spawn_collision() -> void:
		pass

	func step_movement() -> void:
		# vallen met de zwaartekracht tot de grond [B] Rigidbody massa 15, zwaartekracht aan
		var map: Node = Run.stage.map if Run.stage else null
		var gh := -INF
		if map and map.has_method("ground_height"):
			var h: float = map.ground_height(global_position.x, global_position.z)
			if not is_nan(h):
				gh = h
		vy -= 19.62 * MyTime.fixed_delta
		var ny := global_position.y + vy * MyTime.fixed_delta
		if ny <= gh:
			ny = gh
			vy = 0.0
		global_position.y = ny

	func my_update(_dt: float) -> void:
		if visual:
			var t := clampf((MyTime.time - spawned_at) / 0.5, 0.0, 1.0)
			visual.scale = Vector3.ONE * (t * (2.0 - t)) * scale_mult

	func my_fixed_update() -> void:
		if MyTime.time < spawned_at + 0.5 or MyTime.time < next_check:
			return
		next_check = MyTime.time + 0.5
		if not Combat.overlap(global_position, check_r).is_empty():
			var pc := Combat.player_center()
			for e in Combat.overlap(global_position, radius):
				Combat.deal(e, WeaponUtility.weapon_damage_container(weapon, e, (Combat.enemy_center(e) - pc) * Vector3(1, 0, 1)))
				if attack:
					attack.projectile_hit(closest_point(e, global_position), Color(1, 0.9, 0.6), Vector3.ZERO)   # ProjectileMines.Explode: ClosestPoint(plek), GetMovementDirection = 0 [B]
			# PoolManager.explosionPool (RocketExplosion) [B] ProjectileMines; [A] niet geschaald met de straal
			if spawn_pool_fx("explosionFx", global_position) == null:
				CombatFx.explosion(global_position, radius, Color(1, 0.5, 0.15), 0.45)
			projectile_done()

	func build_visual() -> void:
		visual = prefab_visual(1.0)
		if visual == null:
			glow(Color(0.9, 0.2, 0.2), 1.0, false)
		visual.scale = Vector3.ZERO


## ProjectilePoisonFlask [B]: ballistische boog (v = min(snelheid; 40), g = 19,62, de lage hoek; geen oplossing: 10°)
## naar het doel (met voorspelling); bij contact: elke vijand binnen 5 × A krijgt een klap en round(wapen-Damage) keer
## 1 Poison-stack voor de levensduur van het wapen.
## Geluid [B]: de kolf heeft geen eigen CheckSpawnCollision, dus de gewone: staat er bij het gooien (midden van de speler)
## een vijand binnen 0,6 m, dan ontploft hij in dezelfde tik en klinkt retro_shoot_gas niet (het object gaat uit). De
## ontploffing (kind PoisonExplosionPurple, EffectPlayer) is stil: ExplodeFlask zet hem uit en aan (AudioSpamFilter.OnEnable
## speelt) en EffectPlayer.Play roept AudioSpamFilter.OnEnable nog een keer aan, binnen spamDelay 0,06: Stop en de
## AudioSource uit. Alleen als de pool een nieuwe kolf maakt (de eerste) speelt het actieve kind bij het aanmaken. Gemeten:
## Amog, 7 worpen: retro_shoot_gas en retro_explosion_poison bij de eerste worp in 4 van 4 runs, daarna 0-2 x
## retro_shoot_gas: de oude AudioLog.cs zag een hergebruikte kolf vaak niet (sinds 17-10 gerepareerd) [M] geluid_wapen.
class PoisonFlask:
	extends ProjectileBase
	var vel := Vector3.ZERO
	var exploded := false

	func default_radius() -> float:
		return 0.6

	func try_init(idx: int) -> bool:
		global_position = Combat.player_center()
		var id := EnemyTargeting.get_enemy(global_position, weapon_range(), idx, use_vision())
		if id < 0:
			return false
		radius = 0.6
		var v := minf(WeaponUtility.projectile_speed(weapon), 40.0)
		var g := 19.62
		var aim := Combat.enemy_center(id)
		var dxz := Vector3(aim.x - global_position.x, 0, aim.z - global_position.z)
		var d := dxz.length()
		var h := aim.y - global_position.y
		var disc := v * v * v * v - g * (2.0 * h * v * v + g * d * d)
		var angle := 0.17453
		if disc >= 0.0 and d > 0.01:
			angle = minf(atan((v * v + sqrt(disc)) / (g * d)), atan((v * v - sqrt(disc)) / (g * d)))
		var dir := dxz.normalized() if d > 0.01 else Combat.player_forward()
		vel = Vector3(dir.x * cos(angle) * v, sin(angle) * v, dir.z * cos(angle) * v)
		return true

	## Unity: de natuurkunde verplaatst de kolf (rb.velocity, zwaartekracht) en daarna doet StepMovement een OverlapSphere op
	## de nieuwe plek zonder laagmasker (vijanden: HitEnemy; Ground/Object, ook triggers: HitOther; allebei ExplodeFlask op
	## transform.position) en een SphereCast één stap vooruit (vijanden, grond, objecten; geen triggers) [B]. Eerder keek de
	## namaak eerst en bewoog daarna: een tik later dan het origineel. Het bewegen hier is de natuurkundestap van de vorige
	## tik (TryInit zet rb.velocity al, dus ook de stap waarin de kolf gemaakt wordt beweegt hij); in projectiles.csv staat
	## de namaak-kolf daardoor steeds een stap achter het origineel, maar de botsingen vallen in dezelfde tik [M] Amog.
	func step_movement() -> void:
		vel.y -= 19.62 * MyTime.fixed_delta
		global_position += vel * MyTime.fixed_delta
		if visual:
			visual.rotate_x(MyTime.fixed_delta * 10.0)
		if _blocked(global_position):
			explode()
			return
		var wall := ray(global_position, global_position + vel * MyTime.fixed_delta)
		if not wall.is_empty():
			explode()

	## OverlapSphere op p: een vijand of de trigger StopObjectsFromSpawning van het aankomst-portaal [B].
	func _blocked(p: Vector3) -> bool:
		# StepMovement: een eigen Physics.OverlapSphere zonder laagmasker, niet de scan-cache van EnemyTargeting [B]; met de
		# cache zag de kolf een goblin 1-3 beelden te laat (Amog Hit2 3,717 tegen 3,683 s) [M] geluid_wapen
		return not Combat.overlap_direct(p, radius).is_empty() or _in_spawn_block(p, radius)

	## StopObjectsFromSpawning (PlayerSpawnPortal, laag Object, trigger-bol 0,5 x schaal 40 = 20 m) [B]. Hij staat er tot
	## stagetijd 2,0 s [M] log_projectiles geluid_wapen Amog (weg op 2,00-2,02 s); de eerste kolf (1,85 s) ontploft er
	## daardoor meteen bij de speler en raakt de hele ring van goblins tegelijk.
	static func _in_spawn_block(p: Vector3, r: float) -> bool:
		if MyTime.stage_timer >= 2.0 or Run.stage == null or not is_instance_valid(Run.stage):
			return false
		var m: Node = Run.stage.get("map")
		if m == null or not ("spawn_position" in m):
			return false
		return p.distance_to(m.spawn_position) < 20.0 + r

	## ProjectilePoisonFlask.HitEnemy: ExplodeFlask [B] (ook vanuit de gewone CheckSpawnCollision).
	func hit_enemy(_id: int, _normal: Vector3) -> bool:
		explode()
		return true

	func explode() -> void:
		if exploded:
			return
		exploded = true
		var r := 5.0 * size_a()
		var pc := Combat.player_center()
		var stacks := int(XpUtility.round_half_even(weapon.stat("DamageMultiplier")))
		var dur := WeaponUtility.duration(weapon)
		for e in Combat.overlap(global_position, r):
			Combat.deal(e, WeaponUtility.weapon_damage_container(weapon, e, (Combat.enemy_center(e) - pc) * Vector3(1, 0, 1)))
			if attack:
				attack.projectile_hit(closest_point(e, pc), Color(1, 0.9, 0.6), vel.normalized())   # ExplodeFlask: ClosestPoint(speler), rb.velocity [B]
			if stacks > 0:
				Combat.apply_poison(e, stacks, dur)
		# het kind "PoisonExplosionPurple" (EffectPlayer) op de plek, schaal = prefab-schaal × A [B] ProjectilePoisonFlask
		var ex := prefab_ref() + "|PoisonExplosionPurple"
		if has_unity_fx() and UnityFx.has_fx(ex):
			UnityFx.spawn(ex, Transform3D(Basis(), global_position), null, {"scale": size_a(), "silent": true})
		else:
			CombatFx.explosion(global_position, r, Color(0.45, 1.0, 0.25, 0.8), 0.5)
		projectile_done()

	## Tijdens de vlucht zonder de ontploffing (die speelt los, zie explode) [B].
	func attach_unity_fx() -> bool:
		var ref := prefab_ref()
		if ref == "" or not UnityFx.has_fx(ref):
			return false
		fx = UnityFx.attach(ref + "|-PoisonExplosionPurple", self, {"scale": get_size()})
		if fx == null:
			return false
		visual = fx
		# een nieuw object uit de pool: het actieve kind speelt bij het aanmaken (ProjectileBase.pool_new)
		if pool_new:
			PREFAB_AUDIO.play_source(ref, fx, "PoisonExplosionPurple")
		return true

	func build_visual() -> void:
		visual = prefab_visual(1.6)
		if visual == null:
			glow(Color(0.4, 1.0, 0.3), 0.8, false)


## ProjectileBloodMagic [B]: doel binnen 50 (geen zicht nodig); alle schade meteen: elke vijand in de bol 1,75 × GetSize
## rond de voeten van het doel krijgt een klap; het beeld volgt het doel 0,75 s.
class BloodMagic:
	extends ProjectileBase
	var target := -1

	func default_radius() -> float:
		return 1.75

	func try_init(idx: int) -> bool:
		target = EnemyTargeting.get_enemy(global_position, weapon_range(), idx, false)
		if target < 0:
			return false
		var em := Combat.enemies()
		var off := Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)).limit_length(1.0) * float(em.get_radius(target)) * 0.4
		global_position = em.get_position(target) + off
		var pc := Combat.player_center()
		for e in Combat.overlap(global_position, radius):
			Combat.deal(e, WeaponUtility.weapon_damage_container(weapon, e, (Combat.enemy_center(e) - pc) * Vector3(1, 0, 1)))
			if attack:
				attack.projectile_hit(closest_point(e, pc), Color(1, 0.9, 0.6), Vector3.ZERO)   # ProjectileBloodMagic.TryInit: ClosestPoint(speler), richting 0 [B]
		return true

	func step_movement() -> void:
		pass

	func check_spawn_collision() -> void:
		pass

	func my_update(_dt: float) -> void:
		if Combat.alive(target):
			global_position = Combat.enemies().get_position(target)

	func build_visual() -> void:
		CombatFx.explosion(global_position + Vector3.UP * 0.5, radius, Color(0.85, 0.05, 0.15, 0.9), 0.35)
		glow(Color(0.8, 0.05, 0.1), radius * 1.2, false)


## ProjectileFirefield (Flamewalker) [B]: een vuurveld met straal 4 × A, gecentreerd achter de speler, op de grond;
## het veld krimpt lineair ((1 − leeftijd/duur) × r + 0,5) en raakt elke 0,4 s alles erin (Fire, gebundeld per tick).
class Firefield:
	extends ProjectileBase
	func try_init(_idx: int) -> bool:
		var r := 4.0 * size_a()
		var pos := global_position - Combat.player_forward() * r * 0.5
		FireField.spawn_weapon(pos, r, WeaponUtility.duration(weapon), weapon)
		return true

	func use_unity_fx() -> bool:
		return false

	func _ready() -> void:
		set_physics_process(false)

	func build_visual() -> void:
		finished = true
		queue_free()
