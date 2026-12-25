extends "res://scripts/enemies/attacks/attack_base.gd"
## EnemyProjectileMud (MudSplash, MudSplashPred, doc 7 §2.11) [B] SA/EnemyProjectileMud.c:
## p = speler (3D, niet grounded; Pred: + laad × v); cirkel en deeltjes op p. Bij vol: CheckSphere;
## raak: GetDamage × damageMultiplier (0,7), knockback 8 weg van p, BossDamage + BypassEvade, SlowPlayer(3 s).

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
	m.spawn_attack_fx("MudSplash", hit_pos, radius)
	if m.player_in_sphere(hit_pos, radius):
		var d := (player_pos() - hit_pos).normalized()
		m.damage_player(get_damage(), 8.0, d, DC_BOSS | DC_BYPASS_EVADE, enemy_id)
		m.slow_player(3.0)
