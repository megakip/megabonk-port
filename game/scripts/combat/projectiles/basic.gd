extends RefCounted
## Rechte projectielen met een doelwit: ProjectileBasic (Bone, Revolver), ProjectileExploding (Firestaff), ProjectileDice.


## ProjectileBasic.TryInit [B]: doel = GetEnemy(pos, bereik, i, useVision); geen doel = geen projectiel;
## richting = naar het midden van het doel; daarna 1 × spawnOffset.z naar voren.
class Basic:
	extends ProjectileBase
	var color := Color(1, 0.95, 0.85)
	var glow_size := 0.6
	var _basis_dir := Vector3.INF         # A1: de richting waarvoor basis het laatst gezet is

	## PE1 projectiel-pool (ProjectileBase.np_on): Basic, Bone, Revolver en Exploding doen mee (Dice niet).
	func np_ok() -> bool:
		return true

	func np_reset_cls() -> void:
		_basis_dir = Vector3.INF

	func try_init(idx: int) -> bool:
		var id := EnemyTargeting.get_enemy(global_position, weapon_range(), idx, use_vision())
		if id < 0:
			return false
		direction = (Combat.enemy_center(id) - global_position).normalized()
		if direction.length_squared() >= 1e-10:
			basis = look_basis(direction)
		global_position += forward() * UnityConv.vec(weapon.data.get("spawnOffset", {})).z
		return true

	## Elk beeld de draaiing langs de richting. A1 (24-10): alleen opnieuw als direction veranderde (een stuiter); daarna
	## zou dezelfde basis nog eens gezet worden (niemand anders draait het projectiel).
	func my_update(_dt: float) -> void:
		if direction.length_squared() > 1e-8 and direction != _basis_dir:
			_basis_dir = direction
			basis = look_basis(get_movement_direction())


## Bone: ProjectileBasic, straal 0,5, stuitert naar een nieuw doel [B] data/_components/ProjectileBasic/ProjectileBone.json.
class Bone:
	extends Basic
	func build_visual() -> void:
		var mi := MeshInstance3D.new()
		var path := "res://assets/mb/meshes/Bone0 @1862.obj"
		if ResourceLoader.exists(path):
			mi.mesh = load(path)
			var m := StandardMaterial3D.new()
			m.albedo_color = Color(0.95, 0.92, 0.85)
			mi.material_override = m
			mi.scale = Vector3.ONE * 0.9 * get_size()
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mi)
			visual = mi
		else:
			glow(Color(1, 1, 0.9), 1.0, false)

	func my_update(dt: float) -> void:
		if visual:
			visual.rotate_object_local(Vector3.RIGHT, dt * 18.0)


## Revolver: ProjectileBasic, straal 0,1, 6 kogels per salvo [B] RevolverProjectile.json.
class Revolver:
	extends Basic
	func build_visual() -> void:
		glow(Color(1, 0.85, 0.4), 0.55)


## ProjectileExploding (Firestaff) [B] _global/ProjectileExploding.c, FireballProjectile.json:
## ontploft bij het eerste contact met een vijand, de grond of een object; straal explosionRadius (5) × A;
## de geraakte vijand krijgt 1,0 ×, de andere vijanden 0,75 × (grond: iedereen 1,0 ×); terugslag weg van de speler.
class Exploding:
	extends Basic
	var exploded := false

	func np_reset_cls() -> void:          # PE1
		super.np_reset_cls()
		exploded = false

	func default_radius() -> float:
		return 0.4

	func build_visual() -> void:
		var s := get_size()
		var core := CombatFx.sprite(Color(1.0, 0.85, 0.35), 1.1 * s)
		add_child(core)
		var outer := CombatFx.sprite(Color(1.0, 0.35, 0.05), 2.2 * s)
		add_child(outer)
		visual = outer
		trail_fx = CombatFx.trail(Color(1.0, 0.45, 0.1), 1.0 * s, 28, 0.4)
		add_child(trail_fx)

	func check_enemy(id: int, _normal: Vector3) -> bool:
		if exploded:
			return false
		exploded = true
		hitscan(id)
		projectile_done()
		return true

	## R1 (Rust-kern versie 5): check_enemy neemt de eerste vijand van de overlap (exploded is dan nog false: daarna klaar)
	func rs_overlap_any() -> bool:
		return true

	func hit_other(_normal: Vector3) -> void:
		if exploded:
			return
		exploded = true
		hitscan(-1)
		projectile_done()

	func hitscan(direct_id: int) -> void:
		var r := float(settings.get("explosionRadius", 5.0)) * size_a()
		var center := global_position
		var pc := Combat.player_center()
		var first := true
		for e in Combat.overlap(center, r):
			var dir := (Combat.enemy_center(e) - pc).normalized() * Vector3(1, 0, 1)
			var mult := 0.75 if direct_id >= 0 and e != direct_id else 1.0
			var dc := WeaponUtility.weapon_damage_container(weapon, e, dir, mult)
			Combat.deal(e, dc)
			# ProjectileExploding.Hitscan: ProjectileHit per geraakte vijand, useSfx alleen de eerste [B]. A2 (24-10): niet als
			# de treffer-pool van het wapen vol is (dan gaf spawn() null: geen effect, geen klank); de schade blijft per vijand
			if attack and not hit_fx_full():
				attack.projectile_hit(Combat.enemy_closest_point(e, center), Color(1, 0.9, 0.6), Combat.enemy_center(e) - center, true, first)   # ClosestPoint(plek) [B] ProjectileExploding
			first = false
		# explosionEffect (FireballExplosion) op de plek van het projectiel [B] ProjectileExploding.CheckCollision
		if not spawn_done_fx(String(settings.get("explosionEffect", "")) if settings.get("explosionEffect") != null else "", center):
			CombatFx.explosion(center, r, Color(1.0, 0.45, 0.1), 0.45)


## ProjectileDice [B] _global/ProjectileDice.c: worp 1-6; ontploft bij het eerste contact; elke vijand binnen 5 × A
## krijgt (wapenschade + worp) × speler-DamageMultiplier, element Neutral. Een 6 geeft het wapen +0,005 crit (WeaponPassiveDice).
class Dice:
	extends Basic
	var roll := 1
	var exploded := false

	func np_ok() -> bool:                 # PE1: niet in de pool (alleen een model, geen UnityFx-effect; eigen velden)
		return false

	func try_init(idx: int) -> bool:
		var id := EnemyTargeting.get_enemy(global_position, weapon_range(), idx, use_vision())
		if id < 0:
			return false
		direction = (Combat.enemy_center(id) - global_position).normalized()
		roll = randi_range(1, 6)
		return true

	func build_visual() -> void:
		visual = prefab_visual(get_size())
		if visual == null:
			glow(Color(1, 1, 1), 1.0)

	func my_update(dt: float) -> void:
		if visual:
			visual.rotate(Vector3(1, 0.7, 0.3).normalized(), dt * 9.0)

	func check_enemy(_id: int, _n: Vector3) -> bool:
		_explode()
		return true

	## R1 (Rust-kern versie 5): check_enemy neemt de eerste vijand van de overlap
	func rs_overlap_any() -> bool:
		return true

	func hit_other(_n: Vector3) -> void:
		_explode()

	func _explode() -> void:
		if exploded:
			return
		exploded = true
		var r := float(settings.get("explosionRadius", 5.0)) * size_a()
		var pc := Combat.player_center()
		var first := true
		for e in Combat.overlap(global_position, r):
			var dc := WeaponUtility.weapon_damage_container(weapon, e, (Combat.enemy_center(e) - pc) * Vector3(1, 0, 1), 1.0, float(roll))
			dc["element"] = "Neutral"
			Combat.deal(e, dc)
			# ProjectileDice.Hitscan: useSfx alleen de eerste [B]; A2: niet als de treffer-pool vol is (zie Exploding)
			if attack and not hit_fx_full():
				attack.projectile_hit(Combat.enemy_closest_point(e, global_position), Color(1, 0.9, 0.6), Combat.enemy_center(e) - global_position, true, first)   # ClosestPoint(plek) [B] ProjectileDice
			first = false
		var dref: Variant = settings.get("diceFx6" if roll == 6 else "diceFx")
		if not spawn_done_fx(String(dref) if dref != null else "", global_position):
			CombatFx.explosion(global_position, r, Color(1, 1, 1) if roll < 6 else Color(1, 0.85, 0.2))
		Events.popup_text.emit(str(roll), global_position + Vector3.UP * 2.0, Color(1, 1, 1))
		if roll == 6:
			weapon.dice_roll_six()
		projectile_done()
