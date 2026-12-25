extends RefCounted
## Moeilijkheid en schaling van vijanden (doc 2 §3, alle formules [B]).
## Bronnen: EnemyStats.c (GetHp, GetDamage, GetSpeed, GetKnockbackResistance, GetEliteChance, GetCapCC),
## CombatScaling.c (cctor, Get...Addition), RunConfig.c (GetEnemyHp/Speed/Damage), Enemy.c (GetSpeed).
##   HP     = hp × T_hp × (1 + 1,1 D + 0,1 V M + (4^(F/60) − 1) + X_S) × E × B × H
##   Schade = schade × T_dmg × (1 + D + 0,028 V M + (2^(F/60) − 1) + Y_S) × (1,5 elite) × EnemyDamageMultiplier
##   Snelh. = snelh. × T_spd × EnemySpeedMultiplier × (1 + 0,5 D + 0,025 V M + min(20, 0,5 (4^(F/60) − 1)) + Z_S),
##            begrensd op 0 … 90 (vanaf F ≥ 720: 90 + (F − 720)/60 × 6, max 250)
##   KB-res = (kbRes + 1 + extra) × (1 + D + 0,028 V M + (4^(F/60) − 1) + 0,5 S) × (1,5 elite)

const FLAG_ELITE := 1
const FLAG_BOSS := 2
const FLAG_STAGE_BOSS := 4
const FLAG_CHALLENGE := 8
const FLAG_SUMMONER_MINIBOSS := 16
const FLAG_FINAL_BOSS := 32
const BOSS_MASK := 0x36          # Enemy.IsBoss: Boss | StageBoss | SummonerMiniboss | FinalBoss

# CombatScaling cctor [B]
const HP_PER_MINUTE := 0.1
const DAMAGE_PER_MINUTE := 0.028
const KB_PER_MINUTE := 0.028
const SPEED_PER_MINUTE := 0.025
const STAGE_KB_MULT := 0.5
# EnemyStats cctor [B]
const MAX_SPEED := 90.0
const OVERRIDE_MAX_SPEED_AT := 720.0
const MAX_SPEED_OVERRIDE := 250.0
const MAX_STUNS_AND_FREEZES := 15
const START_STUN_IMMUNITY_AT := 1200.0
const DECREASE_CC_IMMUNITY_OVER := 1800.0

const ENAME_GOLDEN_SKELETON := 1
const ENAME_XP_SKELETON := 2
const ENAME_GHOST_KING := 43
const ENAME_GHOST_INVINCIBLE := 48


static func difficulty() -> float:
	return PlayerStats.get_stat("Difficulty")


static func scaling_v() -> float:
	return PlayerStats.get_stat("EnemyScalingMultiplier")


## M_min = difficultyTimer / 60 (CombatScaling.GetMinutes)
static func minutes() -> float:
	return MyTime.difficulty_timer / 60.0


## MapController.index
static func stage_index() -> int:
	return maxi(Run.stage_index, 0)


## RunConfig: tier 0 / 1 / 2 (Kerkhof altijd tier 2; tier > 2: ×1) [B] RunConfig.c
static func _tier() -> int:
	var t := Run.tier
	var md: Dictionary = Run.map_data()
	if str(md.get("eMap", "")) == "Graveyard":
		t = 2
	return t


static func tier_hp() -> float:
	match _tier():
		0: return 0.8
		1: return 0.95
		2: return 1.05
	return 1.0


static func tier_speed() -> float:
	match _tier():
		0: return 0.85
		1: return 0.98
		2: return 1.065
	return 1.0


static func tier_damage() -> float:
	match _tier():
		0: return 0.75
		1: return 0.95
		2: return 1.1
	return 1.0


## CombatScaling.GetFinalSwarmMultiplier: 4^(F/60) − 1
static func final_swarm_mult() -> float:
	return pow(4.0, MyTime.final_swarm_timer / 60.0) - 1.0


static func hp_addition() -> float:
	var s := stage_index()
	var stage_add := 0.0
	if s == 1:
		stage_add = (difficulty() * 0.45 + 1.0) * 27.0
	elif s == 2:
		stage_add = (difficulty() * 0.45 + 1.0) * 145.0
	elif s > 2:
		stage_add = pow(20.0, s) - 1.0
	return scaling_v() * HP_PER_MINUTE * minutes() + final_swarm_mult() + stage_add


static func damage_addition() -> float:
	var s := stage_index()
	var stage_add := 0.0
	if s == 1:
		stage_add = 2.0
	elif s == 2:
		stage_add = 4.0
	elif s > 2:
		stage_add = pow(20.0, s) - 1.0
	return scaling_v() * DAMAGE_PER_MINUTE * minutes() + (pow(2.0, MyTime.final_swarm_timer / 60.0) - 1.0) + stage_add


static func speed_addition() -> float:
	var s := stage_index()
	var stage_add := 0.0
	if s == 1:
		stage_add = 0.18
	elif s == 2:
		stage_add = 0.46
	elif s > 2:
		stage_add = pow(5.0, s) - 1.0
	return scaling_v() * SPEED_PER_MINUTE * minutes() + clampf(final_swarm_mult() * 0.5, 0.0, 20.0) + stage_add


static func kb_addition() -> float:
	return scaling_v() * KB_PER_MINUTE * minutes() + final_swarm_mult() + float(stage_index()) * STAGE_KB_MULT


## EnemyStats.GetHp (ééns bij spawn). player_level voor de skeletten (speler-level + 30).
static func get_hp(t, flags: int, player_level: int) -> float:
	var base: float = t.hp
	if t.ename_id == ENAME_GOLDEN_SKELETON or t.ename_id == ENAME_XP_SKELETON:
		base = float(player_level + 30)
	elif t.ename_id >= 51 and t.ename_id <= 53:
		base = float((player_level + 25) * 20)
	if t.ename_id == ENAME_GHOST_INVINCIBLE:
		return 3.4028235e38
	var hp := base * tier_hp()
	var f := 1.0 + 1.1 * difficulty() + hp_addition()
	if (flags & 9) == 9:
		f *= 15.0
	elif flags & FLAG_ELITE:
		f *= 10.0
	elif flags & FLAG_CHALLENGE:
		f *= 7.0
	if flags & BOSS_MASK:
		var s := stage_index()
		if s == 1:
			f *= 2.5
		elif s == 2:
			f *= 5.0
	var v := hp * f * PlayerStats.get_stat("EnemyHpMultiplier")
	if is_nan(v) or is_inf(v):
		return 3.4028235e38
	return maxf(v, 0.0)


## EnemyStats.GetDamage (bij elke treffer opnieuw)
static func get_damage(t, flags: int) -> float:
	var dmg: float = t.damage * tier_damage()
	var f := difficulty() + damage_addition() + 1.0
	if flags & FLAG_ELITE:
		f *= 1.5
	return clampf(dmg * f * PlayerStats.get_stat("EnemyDamageMultiplier"), 0.0, 3.4028235e38)


## EnemyStats.GetMaxSpeed
static func max_speed() -> float:
	var fst := MyTime.final_swarm_timer
	if fst < OVERRIDE_MAX_SPEED_AT:
		return MAX_SPEED
	return minf(MAX_SPEED + (fst - OVERRIDE_MAX_SPEED_AT) / 60.0 * 6.0, MAX_SPEED_OVERRIDE)


## EnemyStats.GetSpeed(EnemyData) — zonder de ×1,1 (Challenge) en speedMultiplier van Enemy.GetSpeed
static func get_speed_data(t) -> float:
	if t.ename_id == ENAME_GHOST_KING:
		return t.speed
	var sp: float = t.speed * tier_speed()
	var f := speed_addition() + 1.0 + difficulty() * 0.5
	# [O] keuze: de Crypt-term (Kerkhof) ontbreekt; geen Crypt in deze fase
	var v := sp * f * PlayerStats.get_stat("EnemySpeedMultiplier")
	return clampf(v, 0.0, max_speed())


## EnemyStats.GetKnockbackResistance
static func get_kb_res(t, flags: int, extra: float) -> float:
	var f := difficulty() + kb_addition() + 1.0
	if flags & FLAG_ELITE:
		f *= 1.5
	return (t.kb_res + 1.0 + extra) * f


## EnemyStats.GetEliteChance: EliteSpawnIncrease × 0,006
static func elite_chance(t) -> float:
	if not t.can_be_elite:
		return 0.0
	return PlayerStats.get_stat("EliteSpawnIncrease") * 0.006


## EnemyStats.GetCapCC: 15, vanaf F ≥ 1200 omlaag tot 0 bij F = 3000
static func cc_cap() -> int:
	var fst := MyTime.final_swarm_timer
	if fst < START_STUN_IMMUNITY_AT:
		return MAX_STUNS_AND_FREEZES
	return maxi(0, MAX_STUNS_AND_FREEZES - int((fst - START_STUN_IMMUNITY_AT) / DECREASE_CC_IMMUNITY_OVER * 15.0))


## BaseSummoner.GetMultiplier: 1 + 0,7 D + 0,4 S
static func summoner_multiplier() -> float:
	return 1.0 + 0.7 * difficulty() + 0.4 * float(stage_index())
