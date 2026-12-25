extends RefCounted
const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const QUALITY := preload("res://scripts/core/quality.gd")
## Aura- en constante wapens (isAura; AuraAttacks.c hangt het attack-prefab aan de voeten van de speler op (0; 0,01; 0)).
## Ze krijgen geen WeaponAttack: deze runtime doet alles zelf (ConstantAttack). Bronnen: _global/CombatAura.c, IceAura.c,
## ChunkersAttack.c, RotatingProjectiles.c, ProjectileDragonsBreath.c, LaserBeamAttack.c,
## Assets/Scripts/Game/Combat/ConstantAttacks/AegisAttack.c.


## Gemeenschappelijk: volgt de voeten van de speler.
class Constant:
	extends WeaponRuntime
	var feet := Vector3.ZERO

	func _ready() -> void:
		top_level = true

	func tick() -> void:
		feet = Combat.player_feet() + Vector3.UP * 0.01
		global_position = feet
		if weapon and weapon.enabled:
			constant_tick()

	func constant_tick() -> void:
		pass

	func attack() -> void:
		pass

	func _process(_d: float) -> void:
		if not MyTime.paused:
			global_position = Combat.player_feet() + Vector3.UP * 0.01

	func cd() -> float:
		return WeaponUtility.cooldown(weapon)

	func hit(e: int, dir: Vector3, scale := 1.0) -> Dictionary:
		var dc := WeaponUtility.weapon_damage_container(weapon, e, dir * Vector3(1, 0, 1), scale)
		Combat.deal(e, dc)
		return dc

	## EffectManager.EnemyHitEffect zonder prefab (deze wapens hebben geen WeaponAttack) -> GeneralProjectileHit met
	## zijn geluid (Hit2) als use_sfx [B]; welke treffer use_sfx krijgt, zie de aanroepen.
	## CombatAura: collider.ClosestPointOnBounds(speler), IceAura: collider.ClosestPoint(speler) [B] CombatAura.c, IceAura.c.
	## Eerder het midden van de vijand: de vonk lag ~1,1 m te ver naar buiten (Megachad) [M] fx_wapen
	func hit_fx(e: int, use_sfx: bool) -> void:
		var c := Combat.enemy_center(e)
		var pc := Combat.player_center()
		var p := Combat.enemy_closest_point(e, pc) if self is IceAura else Combat.enemy_closest_on_bounds(e, pc)
		# bron = het eigen wapen: EnemyHitEffect(.., weaponData.eWeapon, ..) [B] CombatAura.c, IceAura.c, AegisAttack.c,
		# RotatingProjectiles.c, ProjectileDragonsBreath.c, LaserBeamAttack.c (treffer-pool per bron, 20)
		WeaponAttack.spawn_hit("", p, c - global_position, true, use_sfx, Color(1, 0.9, 0.6), WeaponAttack.hit_source(weapon))

	## B4 (24-10): mag de n-de treffer van deze tik (0 = de eerste) nog een treffer-effect proberen? De pool per bron is 20
	## (UnityFx.HIT_POOL_MAX) en binnen een tik komt er geen plek vrij (effecten gaan pas in het beeld terug), dus vanaf de
	## 21e kan spawn_hit niets meer starten (geen effect, geen klank): zelfde uitkomst, zonder het rekenwerk van hit_fx. Zonder
	## UnityFx-effect voor de standaard-treffer (de terugval CombatFx.hit) blijft elke treffer een effect krijgen.
	static var _std_hit_fx := -1     # 1 = GeneralProjectileHit heeft een UnityFx-effect
	func fx_room(n: int) -> bool:
		if n < 20:
			return true
		if _std_hit_fx < 0:
			_std_hit_fx = 1 if UnityFx.has_fx(WeaponAttack.DEFAULT_HIT) else 0
		return _std_hit_fx == 0

	## B4: een Dictionary id -> tijd van de laatste klap groeit met elke geraakte vijand (ook de doden). Wat ouder is dan de
	## wachttijd telt niet meer (de vergelijking 'nu - t < wacht' is dan voor altijd onwaar, net als zonder sleutel): weg ermee.
	static func prune_hits(d: Dictionary, wait: float) -> Dictionary:
		if d.size() <= 256:
			return d
		var keep := {}
		var now := MyTime.time
		for k in d:
			var t: float = d[k]
			if now - t < wait:
				keep[k] = t
		return keep

	static func in_out_circ(t: float) -> float:
		if t < 0.5:
			return (1.0 - sqrt(1.0 - 4.0 * t * t)) / 2.0
		return (sqrt(1.0 - pow(-2.0 * t + 2.0, 2.0)) + 1.0) / 2.0

	## Het attack-prefab van het origineel als effect (UnityFx), aan deze node; null als het er niet is.
	func attach_fx(sub := "") -> Node3D:
		var ref := String(weapon.data.get("attack", "")) if weapon else ""
		if ref == "" or not UnityFx.has_fx(ref):
			return null
		return UnityFx.attach(ref + sub, self)

	func attack_ref() -> String:
		return String(weapon.data.get("attack", "")) if weapon else ""

	func flat_disc(tex_path: String, color: Color) -> MeshInstance3D:
		var mi := MeshInstance3D.new()
		mi.mesh = CombatFx.quad()
		mi.material_override = CombatFx.mat(color, tex_path, true, false)
		mi.rotation_degrees = Vector3(-90, 0, 0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		return mi


## CombatAura (Aura) [B]: straal = S × 5,5 (prefab-schaal); puls elke max(wachttijd; 0,04) s; elke vijand in de bol
## krijgt één klap, richting weg van het midden. Het beeld groeit in 1,0 s (InOutCirc) naar de nieuwe straal.
class Aura:
	extends Constant
	var default_radius := 5.5
	var min_cooldown := 0.04
	var next_check := 0.0
	var radius := 5.5
	var old_radius := 5.5
	var scale_t := 1.0
	var disc: MeshInstance3D = null
	var tint := Color(1.0, 0.9, 0.45, 0.55)
	var tex := "res://assets/mb/textures/Aura @518.png"
	var fx: Node3D = null

	func _ready() -> void:
		super._ready()
		# het prefab (AuraAttack / IceRing) als effect, geschaald met S (de prefab-schaal 5,5 / 7 zit er al in) [B]
		fx = attach_fx()
		if fx == null:
			disc = flat_disc(tex, tint)
		radius = WeaponUtility.size_multiplier(weapon) * default_radius
		old_radius = radius

	func constant_tick() -> void:
		var r := WeaponUtility.size_multiplier(weapon) * default_radius
		if absf(r - radius) > 0.001:
			old_radius = radius
			radius = r
			scale_t = 0.0
		if next_check <= MyTime.time:
			next_check = MyTime.f32(MyTime.time + MyTime.f32(maxf(cd(), min_cooldown)))
			pulse()

	func pulse() -> void:
		# CombatAura.FixedUpdate: EnemyHitEffect voor de eerste 20 vijanden per tik, useSfx alleen de eerste [B]
		var n := 0
		for e in Combat.overlap(global_position, radius):
			hit(e, (Combat.enemy_pos(e) - global_position).normalized())
			if n < 20:
				hit_fx(e, n == 0)
			n += 1

	func _process(d: float) -> void:
		super._process(d)
		scale_t = minf(scale_t + MyTime.delta, 1.0)
		var vr := lerpf(old_radius, radius, in_out_circ(scale_t))
		if fx:
			fx.scale = Vector3.ONE * (vr / default_radius)
		if disc:
			disc.scale = Vector3(vr * 2.0, vr * 2.0, 1.0)
			disc.rotate_object_local(Vector3.FORWARD, MyTime.delta * 2.0)


## IceAura (Frostwalker) [B]: straal 7 × S; puls elke max(wachttijd; 0,06) s; elke vijand een klap (Ice) en Freeze
## voor wapen-DurationMultiplier (1,6) s (de vijand-kant rekent × speler-Duration).
class IceAura:
	extends Aura
	func _init() -> void:
		default_radius = 7.0
		min_cooldown = 0.06
		tint = Color(0.5, 0.85, 1.0, 0.55)
		tex = "res://assets/mb/textures/HollowCircle @1113.png"

	func pulse() -> void:
		var first := true
		var n := 0
		for e in Combat.overlap(global_position, radius):
			hit(e, (Combat.enemy_pos(e) - global_position).normalized())
			if fx_room(n):                    # B4: vanaf de 21e van deze tik kan de pool niets meer (zelfde uitkomst)
				hit_fx(e, first)              # IceAura.FixedUpdate: useSfx alleen de eerste per tik [B]
			n += 1
			first = false
			Combat.apply_debuff(e, "Freeze", {"duration": weapon.stat("DurationMultiplier"), "stacks": 1})
		# IceAura: AttackMuzzle.Play -> psRing.Play() met de kinderen (de ring, sneeuw, FrostExplosion) [B], en het geluid
		# van het mondingsvuur (IceRing 0,55, RandomSfx) [B] prefab_audio.gd; gemeten 0,50-0,60 [M] geluid_wapen Noelle
		PREFAB_AUDIO.play_muzzle(String(weapon.data.get("attack", "")) if weapon else "", global_position)
		if fx:
			fx.play_node()
		else:
			CombatFx.ring(global_position + Vector3.UP * 0.1, radius, Color(0.6, 0.9, 1.0, 0.6), 0.3)


## AegisAttack (Aegis) [B]: maximaal Q ladingen (aantal projectielen); bij Init/Regen 1 lading; elke 1,5 × wachttijd één erbij;
## leeg: na max(wachttijd; 0,2) s terug. Zolang er ladingen zijn staat PlayerHealth.aegis_active aan; PlayerHealth blokt
## dan de klap en zendt aegis_used(dc): elke vijand in een kegel van 60° en 10 × S m naar de aanvaller krijgt een klap
## (10 + Thorns, terugslag 3) en er gaat een lading af (AegisAttack.UseShield).
class Aegis:
	extends Constant
	var active := false
	var amount := 0
	var shield_ready_at := 0.0
	var next_amount := 0.0
	var model: Node3D = null

	var _health: Node = null
	var _regen_sfx := false      # shieldRegenSfx.Play in deze tik (zelfde AudioSource: hooguit een klank)
	var _last_cd := -1.0

	func _ready() -> void:
		super._ready()
		var p: Node = Run.stage.player if Run.stage else null
		_health = p.health if p and "health" in p else null
		if _health and _health.has_signal("aegis_used"):
			_health.aegis_used.connect(_on_aegis_used)
		Events.stats_changed.connect(_on_stats_changed)
		_last_cd = cd()
		model = Behaviours.instance(String(weapon.data.get("attack", "")))
		if model:
			for c in model.find_children("*", "CollisionObject3D", true, false):
				c.queue_free()
			add_child(model)
		regen()
		# Init bij de start van de stage: de speler staat dan nog uit (SpawnPlayerPortal), en RandomSfx.Play doet niets op
		# een uitgeschakelde AudioSource [B]: geen klank. De eerste AegisRecharge is de tweede lading, 0,26 s na het
		# verschijnen [M] geluid_wapen Athena (namaak had er 2 sinds de constante aanvallen tijdens het uitlopen tikken)
		if p and not bool(p.get("playing")) and not bool(p.get_meta("portal_revealed", false)):
			_regen_sfx = false

	func max_amount() -> int:
		return WeaponUtility.attack_quantity(weapon)

	func charges() -> int:
		return amount if active else 0

	func regen() -> void:
		active = true
		amount = 0
		next_amount = MyTime.f32(MyTime.time + MyTime.f32(1.5 * cd()))
		if amount < max_amount():
			amount += 1
		# RegenShield: shieldRegenSfx.Play (AegisRecharge 0,25, 0,9-1,1) bij het aanzetten en de lading [B]. Gespeeld in
		# constant_tick: bij de start komt de tweede lading in de eerste tik, en het origineel laat dan één klank horen
		# (zelfde AudioSource) en heeft meteen 2 ladingen: geen tweede klank in 51 s zonder klappen, twee klappen tegelijk
		# worden allebei geblokt [M] tmp_aegis / geluid_wapen Athena
		_regen_sfx = true

	func constant_tick() -> void:
		if not active and shield_ready_at < MyTime.time:
			regen()
		if next_amount < MyTime.time:
			next_amount = MyTime.f32(MyTime.time + MyTime.f32(1.5 * cd()))
			if active and amount < max_amount():
				amount += 1
				_regen_sfx = true                 # FixedUpdate: nieuwe lading -> shieldRegenSfx [B]
		if _regen_sfx:
			_regen_sfx = false
			PREFAB_AUDIO.play_source(attack_ref(), self)
		if model:
			model.visible = active
		if _health and "aegis_active" in _health:
			_health.aegis_active = active and amount > 0

	func _exit_tree() -> void:
		if is_instance_valid(_health) and "aegis_active" in _health:
			_health.aegis_active = false

	## AegisAttack.OnStatUpdate(AttackSpeed) [B]: shieldReadyAtTime en nextAmountTime hooguit nu + 1,5 x de nieuwe wachttijd.
	## Met LockIn (Athena: +1,5 aanvalssnelheid zolang er geen lading is) komt het schild na twee blokken tegelijk zo na
	## 0,9 s terug en de tweede lading 0,9 s later [M] tmp_aegis (0,94 s en 1,86 s).
	func _on_stats_changed() -> void:
		var c := cd()
		if is_equal_approx(c, _last_cd):
			return
		_last_cd = c
		var t := MyTime.f32(MyTime.time + MyTime.f32(c * 1.5))
		shield_ready_at = minf(shield_ready_at, t)
		next_amount = minf(next_amount, t)

	func _on_aegis_used(dc: Dictionary) -> void:
		var att := int(dc.get("attacker_id", -1))
		var pos: Vector3 = Combat.enemy_pos(att) if Combat.alive(att) else global_position - Vector3(dc.get("direction", Vector3.ZERO))
		try_block(pos)

	## AegisAttack.UseShield [B].
	func try_block(attacker_feet: Vector3) -> bool:
		if not active:
			return false
		var dir := attacker_feet - global_position
		dir.y = 0.0
		dir = dir.normalized() if dir.length_squared() > 1e-6 else Combat.player_forward()
		var r := 10.0 * WeaponUtility.size_multiplier(weapon)
		var first := true
		for e in Combat.overlap(global_position, r):
			var to := Combat.enemy_pos(e) - global_position
			to.y = 0.0
			if to.length_squared() < 1e-6 or rad_to_deg(dir.angle_to(to)) < 30.0:
				hit(e, dir)
				hit_fx(e, first)              # AegisAttack.UseShield: useSfx alleen de eerste [B]
				first = false
		# UseShield: shieldUseSfx.Play (Poof: AegisUse 0,6, 0,9-1,1) [B]; de namaak had hem niet [M] tmp_aegis
		PREFAB_AUDIO.play_source(attack_ref(), self, "Poof")
		amount -= 1
		if amount < 1:
			active = false
		shield_ready_at = MyTime.f32(MyTime.time + MyTime.f32(maxf(cd(), 0.2)))
		next_amount = MyTime.f32(MyTime.time + MyTime.f32(1.5 * cd()))
		# UseShield: rootParticles (Poof met Sparks en Circle) .Play() [B] AegisAttack.particles
		var poof := attack_ref() + "|Poof"
		if UnityFx.has_fx(poof):
			UnityFx.spawn(poof, Transform3D(global_basis, global_position + Vector3.UP * 2.0), null, {"force_play": true})
		else:
			CombatFx.explosion(global_position + Vector3.UP * 1.5, 3.0, Color(0.6, 0.85, 1.0), 0.25)
		return true

	func _process(d: float) -> void:
		super._process(d)
		if model:
			model.rotate_y(-MyTime.delta * 3.5)


## ChunkersAttack + RotatingProjectiles (Chunkers) [B]: eerste start op MyTime 2,0; aan voor D (3,0) s, dan uit voor
## max(wachttijd; endCooldown × 0,1); Q stenen (max 49) draaien met clamp(snelheid × 50; 0; 450)°/s; de baan groeit van
## breedte + 2 tot breedte + 2 + (0,75 S + 5 + 0,33 S); elke steen raakt een vijand hoogstens elke 0,4 s (bol 0,75 × S).
class Chunkers:
	extends Constant
	var next_start := 2.0
	var start_time := 0.0
	var stop_time := 0.0
	var on := false
	var fade := 0.0
	var rocks: Array = []
	var last_hit: Array = []
	var angle := 0.0
	var rock_mesh: Mesh = null
	var rock_mat: StandardMaterial3D = null
	var rock_fx := ""          # ChunkersAttack|EarthMissile (de stenen van het origineel: deeltjes) [B]

	func _ready() -> void:
		super._ready()
		var path := "res://assets/mb/meshes/Icosphere @216.obj"
		rock_mesh = load(path) if ResourceLoader.exists(path) else SphereMesh.new()
		rock_mat = StandardMaterial3D.new()
		rock_mat.albedo_color = Color(0.45, 0.33, 0.22)
		var r := attack_ref() + "|EarthMissile"
		if UnityFx.has_fx(r):
			rock_fx = r

	func constant_tick() -> void:
		if not on and next_start <= MyTime.time:
			on = true
			start_time = MyTime.time
			stop_time = MyTime.f32(MyTime.time + MyTime.f32(WeaponUtility.duration(weapon)))
			next_start = stop_time + maxf(cd(), float(weapon.data.get("endCooldown", 1.5)) * 0.1)
			fade = 0.0
		elif on and MyTime.time >= stop_time:
			on = false
			fade = 0.0
		if on or fade < 0.25:
			_hits()

	func _layout() -> void:
		var q := mini(WeaponUtility.attack_quantity(weapon), 49)
		while rocks.size() < q:
			var mi: Node3D
			if rock_fx != "":
				mi = Node3D.new()
				add_child(mi)
				mi.set_meta("fx", UnityFx.attach(rock_fx, mi))
			else:
				var m := MeshInstance3D.new()
				m.mesh = rock_mesh
				m.material_override = rock_mat
				add_child(m)
				mi = m
			rocks.append(mi)
			last_hit.append({})
		while rocks.size() > q:
			var old: Node3D = rocks.pop_back()
			var ofx: Variant = old.get_meta("fx", null)
			if ofx is Node3D and is_instance_valid(ofx):
				ofx.release()
			old.queue_free()
			last_hit.pop_back()
		var s := WeaponUtility.size_multiplier(weapon)
		var width := float(Run.character_data().get("colliderWidth", 0.7))
		var dist := s * 0.75 + 5.0 + s * 0.33
		var frac := clampf((MyTime.time - start_time) / maxf(stop_time - start_time, 0.01), 0.0, 1.0)
		var f := fade / 0.25 if on else 1.0 - fade / 0.25
		for i in rocks.size():
			var a := deg_to_rad(angle + i * 360.0 / rocks.size())
			var r := width + 2.0 + frac * dist
			rocks[i].position = Vector3(sin(a) * r, 2.5, cos(a) * r)
			if rock_fx != "":
				rocks[i].scale = Vector3.ONE * maxf(f, 0.001) * s     # [A] prefab-schaal 2 zit in het effect
			else:
				rocks[i].scale = Vector3.ONE * maxf(f, 0.0) * s * 0.75      # [A] beeld = de raakstraal (0,75 × S)
			rocks[i].visible = f > 0.01

	func _hits() -> void:
		var s := WeaponUtility.size_multiplier(weapon)
		var pr := s * 0.75
		var n := 0
		for i in rocks.size():
			var rp: Vector3 = rocks[i].global_position
			last_hit[i] = prune_hits(last_hit[i], 0.4)       # B4: oude klappen weg (zelfde uitkomst)
			for e in Combat.overlap(rp, pr):
				if MyTime.time - float(last_hit[i].get(e, -99.0)) < 0.4:
					continue
				last_hit[i][e] = MyTime.time
				hit(e, (Combat.enemy_center(e) - Combat.player_center()).normalized())
				if fx_room(n):                    # B4: vanaf de 21e van deze tik kan de pool niets meer (zelfde uitkomst)
					hit_fx(e, true)               # RotatingProjectiles.HitEnemy: elke klap [B]
				n += 1

	func _process(d: float) -> void:
		super._process(d)
		fade = minf(fade + MyTime.delta, 0.25)
		angle += clampf(WeaponUtility.projectile_speed(weapon) * 50.0, 0.0, 450.0) * MyTime.delta
		_layout()


## ProjectileDragonsBreath [B]: aan voor D (1,5) s, uit voor max(wachttijd; endCooldown × 0,5); draait naar de dichtstbijzijnde
## vijand (bereik 8 × S + 5) met ProjectileSpeed × 1500 °/s; elke 0,06 s een kegel van 30° en 8 × S lang;
## elke vijand hoogstens elke 0,25 s; element Fire.
class DragonsBreath:
	extends Constant
	var start_time := 0.0
	var stop_time := 0.0
	var stop_hitbox := 0.0
	var on := false
	var next_hitbox := 0.0
	var dir := Vector3.BACK
	var last_hit: Dictionary = {}
	var flames: GPUParticles3D = null
	var breath: Node3D = null
	var breath_on := false
	# B4 (24-10): het doelzoeken. Op LOW_END om de breath_every-de tik (eigen keuze [A], 'alleen LOW_END'): daartussen draait
	# de adem naar de vorige dichtstbijzijnde (als die nog leeft). Bij 1500 graden per seconde is ~40 ms nauwelijks te zien.
	var _search_every := -1
	var _search_n := 0
	var _near_id := -1

	func _ready() -> void:
		super._ready()
		start_time = MyTime.f32(MyTime.time + MyTime.f32(_cooldown()))
		stop_time = start_time + WeaponUtility.duration(weapon)
		# het prefab DragonsBreath (playOnAwake uit; ps.Play()/Stop() met het aan/uit gaan) [B]
		breath = attach_fx()
		if breath:
			breath.position = Vector3.UP * 1.5        # [A] zelfde hoogte als de hitbox
			return
		flames = CombatFx.trail(Color(1.0, 0.45, 0.1), 1.6, 64, 0.45)
		var pm := flames.process_material as ParticleProcessMaterial
		pm.spread = 15.0
		pm.direction = Vector3(0, 0, 1)
		pm.initial_velocity_min = 14.0
		pm.initial_velocity_max = 18.0
		pm.gravity = Vector3.ZERO
		flames.local_coords = true
		flames.position = Vector3.UP * 1.5
		flames.emitting = false
		add_child(flames)

	func _cooldown() -> float:
		return maxf(cd(), float(weapon.data.get("endCooldown", 2.0)) * 0.5)

	func constant_tick() -> void:
		if not on and MyTime.time > start_time:
			on = true
			dir = Combat.player_forward()
		elif on and MyTime.time >= stop_time:
			on = false
			start_time = MyTime.f32(MyTime.time + MyTime.f32(_cooldown()))
			stop_time = start_time + WeaponUtility.duration(weapon)
			stop_hitbox = MyTime.f32(MyTime.time + MyTime.f32(0.2))
		if flames:
			flames.emitting = on
		if breath and on != breath_on:
			breath_on = on
			if on:
				breath.play_node()
			else:
				breath.stop_node(breath.node_names[0])
		if not on and MyTime.time >= stop_hitbox:
			return
		var s := WeaponUtility.size_multiplier(weapon)
		var rng := 8.0 * s
		var em := Combat.enemies()
		var target_dir := Combat.player_forward()
		if em:
			if _search_every < 0:
				_search_every = maxi(1, int(QUALITY.value("breath_every", 1)))
			_search_n += 1
			if _search_every > 1 and _search_n % _search_every != 0 and _near_id >= 0 and em.is_alive(_near_id):
				target_dir = em.get_position(_near_id) - global_position       # alleen LOW_END [A]
			else:
				# de dichtstbijzijnde uit dezelfde zoekopdracht in dezelfde volgorde (de eerste bij gelijke afstand), met één
				# get_position per kandidaat (eerder twee). em.nearest() is niet gelijk: hij kijkt naar het midden binnen
				# rng + 5 m, query_sphere naar de capsule (10 van 200 plekken een ander antwoord, en ~2x trager) [M] proef B4
				var best := INF
				_near_id = -1
				for e in em.query_sphere(global_position, rng + 5.0):
					var ep: Vector3 = em.get_position(e)
					var d := global_position.distance_squared_to(ep)
					if d < best:
						best = d
						target_dir = (ep - global_position)
						_near_id = e
		target_dir.y = 0.0
		if target_dir.length_squared() > 1e-6:
			var ang := rad_to_deg(dir.angle_to(target_dir.normalized()))
			var t := minf(1.0, PlayerStats.get_stat("ProjectileSpeedMultiplier") * 1500.0 * 0.02 / maxf(ang, 0.001))
			dir = dir.slerp(target_dir.normalized(), t).normalized()
		basis = ProjectileBase.look_basis(dir)
		if MyTime.time < next_hitbox:
			return
		next_hitbox = MyTime.f32(MyTime.time + MyTime.f32(0.06))
		last_hit = prune_hits(last_hit, 0.25)      # B4: oude klappen weg (zelfde uitkomst)
		var half := deg_to_rad(30.0)
		var origin := global_position + Vector3.UP * 1.5
		# RaycastUtility.ConeCastNew: een eigen OverlapSphere, geen scan-cache van EnemyTargeting [B]
		for e in Combat.overlap_direct(origin + dir * rng * 0.5, rng * 0.5 + rng * tan(half)):
			var to := Combat.enemy_center(e) - origin
			var along := to.dot(dir)
			if along < -1.0 or along > rng:
				continue
			if (to - dir * along).length() > 1.0 + tan(half) * maxf(along, 0.0) + float(em.get_radius(e)):
				continue
			if MyTime.time - float(last_hit.get(e, -99.0)) < 0.25:
				continue
			last_hit[e] = MyTime.time
			hit(e, (Combat.enemy_center(e) - Combat.player_center()).normalized())
			hit_fx(e, true)                       # ProjectileDragonsBreath.HitEnemy: elke klap [B]


## LaserBeamAttack (Space Noodle) [B]: doel binnen 60 (zicht); Echo op het doel voor 2D; straal van de heup naar het doel
## voor D (4,0) s; vijanden tussenin (balk 0,5 × S) krijgen elke 0,5 s een klap; aan het eind komt de Echo vrij en krijgt
## het doel één klap × D × 3; daarna wachttijd + 1,0 s.
class LaserBeam:
	extends Constant
	var shooting := false
	var ready_at := 0.0
	var stop_at := 0.0
	var target := -1
	var last_hit: Dictionary = {}
	var prev_start := Vector3.ZERO
	var beam: MeshInstance3D = null
	var lfx: Node3D = null       # LaserBeamAttack: LineRenderer + laserStart/laserEnd + explosionFx [B]

	func _ready() -> void:
		super._ready()
		lfx = attach_fx()
		if lfx:
			lfx.top_level = true
			lfx.set_node_active("LaserBeamGreen", false)
			return
		beam = MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.25
		cm.bottom_radius = 0.25
		cm.height = 1.0
		beam.mesh = cm
		beam.material_override = CombatFx.mat(Color(0.7, 0.4, 1.0, 0.85), "", true, false)
		beam.top_level = true
		beam.visible = false
		add_child(beam)

	func constant_tick() -> void:
		var hips := Combat.player_center()
		if not shooting:
			if ready_at <= MyTime.time:
				target = EnemyTargeting.get_enemy(hips, WeaponUtility.weapon_range(weapon), 0, true)
				if target < 0:
					ready_at += 0.5
					if ready_at < MyTime.time:
						ready_at = MyTime.f32(MyTime.time + MyTime.f32(0.5))
					return
				var d := WeaponUtility.duration(weapon)
				Combat.apply_debuff(target, "Echo", {"duration": 2.0 * d})
				shooting = true
				stop_at = MyTime.f32(MyTime.time + MyTime.f32(d))
				ready_at = cd() + 1.0 + stop_at
				prev_start = hips
				last_hit.clear()
			return
		if MyTime.time >= stop_at or not Combat.alive(target):
			_finish(hips)
			return
		var end := Combat.enemy_center(target)
		var lr := 0.5 * WeaponUtility.size_multiplier(weapon)
		var seg := end - prev_start
		var length := seg.length()
		var dirn := seg / length if length > 0.001 else Vector3.FORWARD
		var em := Combat.enemies()
		for e in em.query_sphere(prev_start + seg * 0.5, length * 0.5 + lr + 3.0):
			if e == target:
				continue
			var c := Combat.enemy_center(e)
			var t := clampf((c - prev_start).dot(dirn), 0.0, length)
			if (prev_start + dirn * t).distance_to(c) > lr + float(em.get_radius(e)):
				continue
			if MyTime.time - float(last_hit.get(e, -99.0)) < 0.5:
				continue
			last_hit[e] = MyTime.time
			hit(e, dirn)
			hit_fx(e, true)                       # LaserBeamAttack.HitEnemy: elke klap [B]
		prev_start = hips

	func _finish(hips: Vector3) -> void:
		shooting = false
		if Combat.alive(target):
			Combat.extra("remove_debuff", [target, "Echo"])     # RemoveDebuff(Echo): de opgespaarde schade komt vrij
			var c := Combat.enemy_center(target)
			hit(target, (c - hips).normalized(), WeaponUtility.duration(weapon) * 3.0)
			hit_fx(target, true)
			var ex := attack_ref() + "|Explosion"
			if UnityFx.has_fx(ex):
				UnityFx.spawn(ex, Transform3D(Basis(), c), null, {"force_play": true})
			else:
				CombatFx.explosion(c, 2.5, Color(0.7, 0.4, 1.0), 0.3)
		target = -1

	func _process(d: float) -> void:
		super._process(d)
		if lfx:
			_laser_fx()
			return
		if beam == null:
			return
		beam.visible = shooting and Combat.alive(target)
		if beam.visible:
			var a := Combat.player_center()
			var b := Combat.enemy_center(target)
			var l := a.distance_to(b)
			beam.global_position = (a + b) * 0.5
			var y := (b - a).normalized()
			var x := y.cross(Vector3.FORWARD if absf(y.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
			var z := x.cross(y)
			var s := WeaponUtility.size_multiplier(weapon)
			beam.global_basis = Basis(x * s, y * l, z * s)

	## StartLaser/StopLaser [B]: de lijn (wereldruimte) van de heup naar het doel, laserStart en laserEnd aan de
	## uiteinden; [A] zonder de zweep-golf (whipSegments).
	func _laser_fx() -> void:
		var on := shooting and Combat.alive(target)
		var was: bool = lfx.node_on[lfx.node_names.find("LaserBeamGreen")]
		if on != was:
			for nm in ["LaserBeamGreen", "LaserStartGreen", "LaserBeamEndGreen"]:
				lfx.set_node_active(nm, on)
		if not on:
			return
		var a := Combat.player_center()
		var b := Combat.enemy_center(target)
		lfx.global_transform = Transform3D(Basis(), Vector3.ZERO)
		lfx.set_line_positions(PackedVector3Array([a, b]))
		var st: Node3D = lfx.node("LaserStartGreen")
		var en: Node3D = lfx.node("LaserBeamEndGreen")
		var bs := ProjectileBase.look_basis(b - a)
		if st:
			st.global_transform = Transform3D(bs, a)
		if en:
			en.global_transform = Transform3D(bs, b)
