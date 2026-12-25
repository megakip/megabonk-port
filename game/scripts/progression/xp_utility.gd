class_name XpUtility
## XP-tabel en levels (XpUtility, doc 3 §3.2).
##   tabel[0] = 0, stap(1) = 7, stap(i >= 2) = powf(i, 1,065) × 1,065 × 5 + 5 (float32),
##   tabel[i] = RoundToInt(som stap(1..i)) (half naar even). Level = grootste L met tabel[L] <= xp.
## [B] XpUtility.c (cctor: baseXp 5, increaseRate 1,065, exponent 1,065, maxLevel 9999; Init uit de machinecode).

const BASE_XP := 5.0
const INCREASE_RATE := 1.065
const EXPONENT := 1.065
const MAX_LEVEL := 9999
const ELITE_XP_MULTIPLIER := 10        # XpUtility.eliteEnemyXpMultiplier [B] doc 3 §3.1
const MAX_XP_MULTIPLIER := 10.0        # PlayerXp.maxXpMultiplier [B] doc 3 §3.1

static var _table := PackedInt32Array()
static var _f := PackedFloat32Array([0.0])


## Rond af op float32 (het spel rekent in float).
static func f32(x: float) -> float:
	_f[0] = x
	return _f[0]


## Math.Round / Mathf.RoundToInt: half naar even.
static func round_half_even(x: float) -> float:
	var fl := floorf(x)
	var diff := x - fl
	if absf(diff - 0.5) < 1e-7:
		return fl if fmod(fl, 2.0) == 0.0 else fl + 1.0
	return roundf(x)


static func _build() -> void:
	if not _table.is_empty():
		return
	_table.resize(MAX_LEVEL + 1)
	_table[0] = 0
	var total := 0.0
	for i in range(1, MAX_LEVEL + 1):
		var step := 7.0
		if i >= 2:
			step = f32(f32(f32(f32(pow(float(i), EXPONENT)) * INCREASE_RATE) * BASE_XP) + BASE_XP)
		total = f32(total + step)
		_table[i] = int(round_half_even(total))


## Totale XP om level L te halen.
static func level_to_xp(level: int) -> int:
	_build()
	return _table[clampi(level, 0, MAX_LEVEL)]


## XpToLevel: grootste L met tabel[L] <= xp.
static func xp_to_level(xp: int) -> int:
	_build()
	var lo := 0
	var hi := MAX_LEVEL
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if _table[mid] <= xp:
			lo = mid
		else:
			hi = mid - 1
	return lo


## XpToNextLevelTotal: grootte van het huidige level (tabel[L+1] - tabel[L]).
static func level_size(level: int) -> int:
	_build()
	if level >= MAX_LEVEL:
		return 0
	return _table[level + 1] - _table[maxi(level, 0)]
