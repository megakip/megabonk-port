extends RefCounted
## EffectManager.OnEnemyDamage (C/_global/EffectManager.c) [B], na elke schade aan een vijand (Enemy.A_EnemyDamaged):
##  - damageEffect Execute (6): executeFx (ExecuteEffect) op de vijand + 3 m omhoog;
##  - Bloodmark (9): bloodmark (BloodmarkFx) op het midden van de vijand;
##  - Megacrit (2): megaCritFx (MegacritEffect); anders, bij een crit: critEffectPrefab (CritEffect). Plek: het punt van de
##    vijand-collider het dichtst bij de speler (Collider.ClosestPoint), dan halverwege naar de vijand-positie.
## Prefabs: data/_components/PoolManager/Managers [B]. Elk effect speelt zijn eigen geluid (AudioSource, RandomSfx,
## AudioSpamFilter) via UnityFx.spawn -> prefab_audio.gd; is het effect niet omgezet, dan alleen het geluid. Eerder speelde
## de namaak alleen het crit-geluid (stage_audio.gd) en geen Execute (Bandit: 1 x Execute 0,52 in het origineel) [M].

## Q2 (Switch-test 8, 25-10) [A] eigen keuze, alleen LOW_END (Quality-sleutel "crit_fx_per_tick"; pc: 0 = geen plafond): hoogstens
## zoveel crit-effecten (CritEffect en MegacritEffect samen) per natuurkunde-tik. Daarboven geen instantie, wel de klank op de plek
## (prefab_audio.on_play_pos, zoals de tekens van FX1 E2 bij de treffer-effecten); de schade, de crit en het schadegetal blijven.
## In Switch-test 7 kreeg ~40 % van de treffers een crit-effect, 140-170 µs per start [M]; een ontploffing in een kluit startte er
## zo tientallen in één tik. Execute en Bloodmark hebben geen plafond (zeldzaam). Tellers voor [perf sys]: PerfLog C_CRIT_FX
## (gestart) en C_CRIT_OVER (boven het plafond, alleen klank).

const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const QUALITY := preload("res://scripts/core/quality.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")
const EXECUTE := "GameObject:ExecuteEffect@sharedassets2.assets#607"
const BLOODMARK := "GameObject:BloodmarkFx@sharedassets2.assets#734"
const MEGACRIT := "GameObject:MegacritEffect@sharedassets2.assets#727"
const CRIT := "GameObject:CritEffect@sharedassets2.assets#557"

static var _crit_cap := -2               # crit-effecten per tik; 0 = geen plafond; -2 = nog niet gelezen
static var _crit_frame := -1             # natuurkunde-tik (Engine.get_physics_frames) van de telling hieronder
static var _crit_n := 0                  # crit-effecten die in die tik gestart zijn


## Per treffer (EnemyManager._damage_slot). D1 (24-10, Switch-test 5): eerst kijken of er iets te doen is (Execute, Bloodmark,
## Megacrit of een crit); pas dan de vijand opzoeken (Combat.enemies, get_position). Zelfde uitkomst: die twee veranderen niets.
static func on_enemy_damage(id: int, dc: Dictionary) -> void:
	var effect := int(dc.get("damage_effect", 0))
	if bool(dc.get("is_execute", false)):
		effect = 6
	if effect != 6 and effect != 9 and effect != 2 and not bool(dc.get("is_crit", false)):
		return
	var em := Combat.enemies()
	if em == null:
		return
	var feet: Vector3 = em.get_position(id)
	if effect == 6:
		_spawn(EXECUTE, feet + Vector3.UP * 3.0)
		return
	if effect == 9:
		_spawn(BLOODMARK, Combat.enemy_center(id))
		return
	if effect != 2 and not bool(dc.get("is_crit", false)):
		return
	var p0 := _closest_point(em, id, Combat.player_pos())
	var ref := MEGACRIT if effect == 2 else CRIT
	var cc := _crit_tick_cap()
	if cc > 0:
		var pf := Engine.get_physics_frames()
		if pf != _crit_frame:
			_crit_frame = pf
			_crit_n = 0
		if _crit_n >= cc:
			PERF_LOG.cnt[PERF_LOG.C_CRIT_OVER] += 1     # [perf sys] teller: boven het plafond, alleen de klank
			PREFAB_AUDIO.on_play_pos(ref, p0 + (feet - p0) * 0.5)
			return
		_crit_n += 1
	PERF_LOG.cnt[PERF_LOG.C_CRIT_FX] += 1           # [perf sys] teller: crit-effect gestart (of alleen klank zonder omzetting)
	_spawn(ref, p0 + (feet - p0) * 0.5)


## Q2: het plafond per tik (zie boven). Met een stand uit het debug-menu (Quality.overrides) elke keer gelezen, anders één keer.
static func _crit_tick_cap() -> int:
	if not (QUALITY.overrides as Dictionary).is_empty():
		return int(QUALITY.value("crit_fx_per_tick", 0))
	if _crit_cap == -2:
		_crit_cap = int(QUALITY.value("crit_fx_per_tick", 0))
	return _crit_cap


## Collider.ClosestPoint van de staande capsule (straal r, hoogte h vanaf de voeten) naar punt q.
static func _closest_point(em: Node, id: int, q: Vector3) -> Vector3:
	var feet: Vector3 = em.get_position(id)
	var r := float(em.get_radius(id))
	var h := maxf(float(em.get_height(id)), 2.0 * r)
	var a := feet + Vector3.UP * r
	var b := feet + Vector3.UP * (h - r)
	var c := a + Vector3.UP * clampf(q.y - a.y, 0.0, b.y - a.y)
	var d := q - c
	return q if d.length() <= r else c + d.normalized() * r


static func _spawn(ref: String, pos: Vector3) -> void:
	if UnityFx.has_fx(ref):
		UnityFx.spawn(ref, Transform3D(Basis(), pos))
	else:
		PREFAB_AUDIO.play_root(ref, pos)
