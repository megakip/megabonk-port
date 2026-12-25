extends "res://scripts/enemies/attacks/attack_base.gd"
## EnemySpecialAttackPrefabSingle (doc 7 §2.2) [B] SAI/EnemySpecialAttackPrefabSingle.c (Init, SpawnHitEffect):
## één cirkel op de speler (predictive: + laad × v; grounded); bij vol: effect, CheckSphere, schade × damageMultiplier,
## knockback 25 omhoog, GetDamageFlags; PoisonSpikes geeft ook vergif 8 s.
## Prefabs: RootAttack (grounded + predictive), SpikeAttackPredictive, StoneAttack (grounded).

var hit_pos := Vector3.ZERO


func _start() -> void:
	var p := player_pos()
	if bool(settings.get("predictive", false)):
		p += charge * player_vel()
	if bool(settings.get("grounded", false)):
		p = grounded(p)
	hit_pos = p
	position = p
	warning(p, radius, charge, _hit)
	done_spawning = true


func _hit() -> void:
	m.spawn_attack_fx(effect_name(), hit_pos, radius)
	if m.player_in_sphere(hit_pos, radius):
		m.damage_player(get_damage(), 25.0, Vector3.UP, get_damage_flags(), enemy_id)
		if effect_name() == ATK_POISON_SPIKES:
			m.poison_player(8.0)
