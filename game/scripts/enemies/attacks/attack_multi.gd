extends "res://scripts/enemies/attacks/attack_base.gd"
## EnemySpecialAttackPrefabMulti (lijnen, doc 7 §2.4) [B] C/_global/EnemySpecialAttackPrefabMulti.c (DoAttack):
##   r = straal, feet = voetpositie van de vijand, dir = genormaliseerd(speler − feet) (3D)
##   hoekStart = (1 − numLines) × graden × 0,5; lijn l draait dir om Y met l × graden + hoekStart
##   treffer h van lijn l op feet + dir_l × (r + h × 2r × spacing), daarna grounded
##   per h: voor alle lijnen een cirkel, dan delay (0,2 s) wachten
## Prefabs: RootAttack3Lines (3 lijnen, 30°, 6 treffers), RootAttackLine (1 lijn, 6 treffers).

var num_lines := 1
var degrees := 30.0
var num_hits := 6
var spacing := 0.9
var delay := 0.2
var feet := Vector3.ZERO
var dir := Vector3.FORWARD
var h := 0
var timer := 0.0


func _start() -> void:
	num_lines = int(settings.get("numLines", 1))
	degrees = float(settings.get("degreesBetweenLines", 30))
	num_hits = int(settings.get("numHits", 6))
	spacing = float(settings.get("hitsSpacingMultiplier", 0.9))
	delay = float(settings.get("delayBetweenHits", 0.2))
	feet = m.feet_of_slot(slot)
	dir = (player_pos() - feet).normalized()
	if dir.length_squared() < 1e-6:
		dir = Vector3.FORWARD
	_spawn_row()


## WaitForSecondsCustom: timer += MyTime.deltaTime tot time <= timer, in float32 zoals in Unity [B]/[M].
func _step(dt: float) -> void:
	timer = XpUtility.f32(timer + XpUtility.f32(dt))
	if XpUtility.f32(delay) <= timer:
		timer = 0.0
		_spawn_row()


func _spawn_row() -> void:
	if h >= num_hits:
		done_spawning = true
		return
	var start := (1.0 - float(num_lines)) * degrees * 0.5
	for l in num_lines:
		# Unity draait met de klok mee om +Y; door de X-spiegeling is dat hier −hoek [A] (symmetrisch, geen verschil)
		var ang := deg_to_rad(-(float(l) * degrees + start))
		var dl := dir.rotated(Vector3.UP, ang)
		var p := feet + dl * (radius + float(h) * 2.0 * radius * spacing)
		if bool(settings.get("grounded", false)):
			p = grounded(p)
		var hp := p
		warning(p, radius, charge, func(): _hit(hp))
	h += 1
	if h >= num_hits:
		done_spawning = true


func _hit(p: Vector3) -> void:
	m.spawn_attack_fx(effect_name(), p, radius)
	if m.player_in_sphere(p, radius):
		m.damage_player(get_damage(), 25.0, Vector3.UP, get_damage_flags(), enemy_id)
