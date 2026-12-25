extends Node3D
## Basis van de vijand-aanvallen (EnemySpecialAttackPrefab, doc 7 §2 "Gemeenschappelijk").
## Een aanval leeft als Node3D onder EnemyManager/Attacks. De beslissing (wanneer) staat in
## special_attack_controller.gd; dit object doet de uitvoering: cirkels, treffer-controle, schade.
## Timers lopen op MyTime.deltaTime (Update/coroutines in het origineel; staan stil bij pauze).
## Gaat de vijand terug naar de pool (EnemySpecialAttackPrefab.OnEnemyDied), dan komen er geen nieuwe
## cirkels meer; cirkels die al staan gaan nog af [A] (CircleWarning roept SpawnHitEffect gewoon aan).

const U := preload("res://scripts/enemies/enemy_util.gd")

# DcFlags (CONTRACTS.md)
const DC_BYPASS_EVADE := 1
const DC_BOSS := 2
const DC_FINAL_BOSS := 8
# EEnemyAttack (D/enums.json)
const ATK_POISON_SPIKES := "PoisonSpikes"

var m: Node = null
var a: Dictionary = {}           # EnemySpecialAttack-regel uit EnemyData
var settings: Dictionary = {}    # instellingen van de aanvalsklasse op de prefab
var slot := -1
var enemy_id := -1
var etype = null                 # EType van de vijand bij de start
var eflags := 0
var charge := 1.0                # attackChargeTime
var radius := 4.0                # attackRadius
var pending := 0                 # cirkels die nog moeten afgaan
var done_spawning := false
var _linger := 0.0


func setup(p_m: Node, p_a: Dictionary, p_settings: Dictionary, p_slot: int, p_id: int) -> void:
	m = p_m
	a = p_a
	settings = p_settings
	slot = p_slot
	enemy_id = p_id
	etype = m.type_of_slot(slot)
	eflags = m.flags_of_slot(slot)
	charge = float(a.get("attackChargeTime", 1.0))
	radius = float(a.get("attackRadius", 4.0))
	_start()


func _start() -> void:
	done_spawning = true


func _process(_d: float) -> void:
	if MyTime.paused:
		return
	var dt := MyTime.delta
	if not done_spawning and not enemy_valid():
		done_spawning = true      # OnEnemyDied → ReturnToPool: de coroutine stopt
	if not done_spawning:
		_step(dt)
	if done_spawning and pending <= 0:
		_linger += dt
		if _linger > 0.1:
			queue_free()


func _step(_dt: float) -> void:
	pass


func enemy_valid() -> bool:
	return m.is_slot_id(slot, enemy_id)


## EnemySpecialAttack.GetDamage = EnemyStats.GetDamage(vijand) × damageMultiplier
func get_damage() -> float:
	return m.attack_damage(etype, eflags) * float(a.get("damageMultiplier", 1.0))


## EnemySpecialAttackPrefab.GetDamageFlags: FinalBoss + Boss + BypassEvade bij vlag FinalBoss (32) of GhostKing (43),
## anders Boss + BypassEvade [B]
func get_damage_flags() -> int:
	if (eflags & 32) != 0 or (etype != null and etype.ename_id == 43):
		return DC_FINAL_BOSS | DC_BOSS | DC_BYPASS_EVADE
	return DC_BOSS | DC_BYPASS_EVADE


func player_pos() -> Vector3:
	return m.player_center()


func player_vel() -> Vector3:
	return m.player_velocity()


## "grounded": straal omlaag vanaf p + 99 omhoog; de grond het dichtst bij de speler; geen treffer → p blijft [B]
func grounded(p: Vector3) -> Vector3:
	var g: float = m.ground_at(p.x, p.z)
	if is_nan(g):
		return p
	return Vector3(p.x, g, p.z)


## EffectManager.WarningSphere(pos, straal, laad, actie)
func warning(p: Vector3, r: float, t: float, cb: Callable) -> void:
	pending += 1
	m.warning_sphere(p, r, t, func():
		pending -= 1
		cb.call())


func effect_name() -> String:
	return str(settings.get("eAttack", ""))
