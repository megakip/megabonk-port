extends "res://scripts/enemies/attacks/attack_base.gd"
## EnemySpecialAttackFollowing ("Continous", doc 7 §2.3) [B] SAI/EnemySpecialAttackFollowing.c (Init, DoAttack,
## SpawnHitEffect): numHits cirkels; elke cirkel op de dan geldende spelerpositie (predictive/grounded), daarna
## delayBetweenHits wachten (WaitForSecondsCustom: dt optellen). Treffer i valt op i × delay + laad.
## Prefabs: RootAttackContinous (15 × 0,6), StoneAttackContinous (10 × 0,5), ...

var num_hits := 1
var delay := 0.5
var spawned := 0
var timer := 0.0


func _start() -> void:
	num_hits = int(settings.get("numHits", 1))
	delay = float(settings.get("delayBetweenHits", 0.5))
	_spawn_one()


## WaitForSecondsCustom: timer += MyTime.deltaTime tot time <= timer, in float32 zoals in Unity [B]/[M].
func _step(dt: float) -> void:
	timer = XpUtility.f32(timer + XpUtility.f32(dt))
	if XpUtility.f32(delay) <= timer:
		timer = 0.0
		_spawn_one()


func _spawn_one() -> void:
	if spawned >= num_hits:
		done_spawning = true
		return
	spawned += 1
	var p := player_pos()
	if bool(settings.get("predictive", false)):
		p += charge * player_vel()
	if bool(settings.get("grounded", false)):
		p = grounded(p)
	var hp := p
	warning(p, radius, charge, func(): _hit(hp))
	if spawned >= num_hits:
		done_spawning = true


func _hit(p: Vector3) -> void:
	m.spawn_attack_fx(effect_name(), p, radius)
	if m.player_in_sphere(p, radius):
		m.damage_player(get_damage(), 25.0, Vector3.UP, get_damage_flags(), enemy_id)
		if effect_name() == ATK_POISON_SPIKES:
			m.poison_player(8.0)
