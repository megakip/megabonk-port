extends "res://scripts/enemies/attacks/attack_base.gd"
## EnemyGroundSlam (SphereSlam van Pig en Ghostham, doc 7 §2.10) [B] C/_global/EnemyGroundSlam.c:
## p = voeten + voorwaarts × straal; cirkel (straal, laad). Bij vol: effect; CheckSphere(p, straal);
## raak: GetDamage × damageMultiplier, knockback 20 weg van p, GEEN vlaggen (ontwijken en armor werken).

var hit_pos := Vector3.ZERO


func _start() -> void:
	var feet: Vector3 = m.feet_of_slot(slot)
	hit_pos = feet + m.forward_of_slot(slot) * radius
	position = hit_pos
	warning(hit_pos, radius, charge, _hit)
	done_spawning = true


func _hit() -> void:
	m.spawn_attack_fx("GroundSlam", hit_pos, radius)
	if m.player_in_sphere(hit_pos, radius):
		var d := (player_pos() - hit_pos).normalized()
		m.damage_player(get_damage(), 20.0, d, 0, -1)
