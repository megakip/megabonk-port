extends RefCounted
## Alle 21 passives (PassiveAbility*.c + PassiveAbilityFactory.c; doc 1 §6.2, doc 8 §4.2).
## L = spelerlevel. Constanten uit de factory [B] tenzij anders vermeld.

const PATH := "res://scripts/progression/passives/passives.gd"


## EPassive -> klasse.
static func create(epassive: String, data: Dictionary) -> PassiveBase:
	var cls = null
	match epassive:
		"RngBlessing": cls = RngBlessing
		"CritHappens": cls = CritHappens
		"Curse": cls = Curse
		"Flowstate": cls = Flowstate
		"Quantum": cls = QuantumXp
		"Reinforced": cls = Reinforced
		"Vampire": cls = Vampire
		"WallClimb": cls = WallClimb
		"Warrior": cls = Warrior
		"Bullseye": cls = Bullseye
		"Enduring": cls = Enduring
		"Float": cls = Floating
		"LockIn": cls = LockIn
		"Plague": cls = Plague
		"Shadowstep": cls = Shadowstep
		"SpeedDemon": cls = SpeedDemon
		"Stonks": cls = Stonks
		"Zap": cls = Zap
		"Gamba": cls = Gamba
		"Hoarder": cls = Hoarder
		"Flex": cls = Flex
	if cls == null:
		return null
	var p: PassiveBase = cls.new()
	p.setup(epassive, data)
	return p


## Eén modifier `level × waarde` per level (Warrior-patroon) [B] PassiveAbilityWarrior.OnLevelup.
class PerLevel:
	extends PassiveBase
	var stat := ""
	var modify_type := "Flat"
	var per_level := 0.0
	var cap := INF

	func init() -> void:
		on_level_up(Run.inventory.level if Run.inventory else 0, 0)

	func on_level_up(level: int, _old: int) -> void:
		set_stat(stat, modify_type, minf(per_level * level, cap))

	func desc_values() -> Dictionary:
		return {"value1": StatText.value_string(stat, "Addition" if stat not in ["Thorns", "MaxHealth"] else "Flat", per_level).trim_prefix("+"),
			"stat1": StatText.stat_name(stat)}


## RNG Blessing (Fox): Luck Flat 0,015 × L [B] PassiveAbilityRngBlessing.c (stat 30).
class RngBlessing:
	extends PerLevel
	func _init() -> void:
		stat = "Luck"; per_level = 0.015


class CritHappens:      # CL4NK: CritChance Flat 0,01 × L [B]
	extends PerLevel
	func _init() -> void:
		stat = "CritChance"; per_level = 0.01


class Curse:            # Sir Chadwell: Difficulty Flat 0,01 × L [B]
	extends PerLevel
	func _init() -> void:
		stat = "Difficulty"; per_level = 0.01


class Flowstate:        # Bandit: AttackSpeed Flat 0,01 × L [B]
	extends PerLevel
	func _init() -> void:
		stat = "AttackSpeed"; per_level = 0.01


class QuantumXp:        # Spaceman: XpIncreaseMultiplier Flat 0,01 × L [B]/[A] (samengevoegde ctor)
	extends PerLevel
	func _init() -> void:
		stat = "XpIncreaseMultiplier"; per_level = 0.01


class Reinforced:       # Sir Oofie: Armor Flat 0,01 × L (ruw) [B]
	extends PerLevel
	func _init() -> void:
		stat = "Armor"; per_level = 0.01


class Vampire:          # Vlad: Lifesteal Flat 0,01 × L [B]
	extends PerLevel
	func _init() -> void:
		stat = "Lifesteal"; per_level = 0.01


class WallClimb:        # Monke: MaxHealth Flat 2 × L [B]; muur-klimmen is speler-kant (PlayerMovement.CanWallClimb)
	extends PerLevel
	func _init() -> void:
		stat = "MaxHealth"; per_level = 2.0


class Warrior:          # Ogre: DamageMultiplier Flat 0,015 × L [B]
	extends PerLevel
	func _init() -> void:
		stat = "DamageMultiplier"; per_level = 0.015


## Bullseye (Bush) [B] PassiveAbilityBullseye.c: CritDamage Flat 0,01 x L. Bij elke nieuwe vijand (A_EnemySpawned): is de
## wachttijd voorbij, dan krijgt hij een merkteken voor 30 s (BullseyeMarker, bullseye_marker.gd) en begint de wachttijd
## opnieuw: clamp(5 - 0,04 x L; 0,75; 5) s, ook vanaf de start van elke stage. Raakt de speler een gemarkeerde vijand
## (niet met de ontploffing zelf), dan verdwijnt het merkteken en ontploft hij: alle vijanden binnen min((Size - 1) x 0,5 + 1)
## x 10; 40) m van zijn midden krijgen 1,0 x de schade van die klap (bron "Bullseye", geen crit), RocketExplosion op het
## midden + 0,4 x willekeurig (xz) met schaal = straal, en AudioManager.Bullseye (2D, 0,35). Gemeten: Bush, één
## Bullseye + retro_explosion_rocket op stagetijd 12,1 s [M] geluid_wapen.
class Bullseye:
	extends PerLevel
	const MARKER := preload("res://scripts/progression/passives/bullseye_marker.gd")
	const EXPLOSION := "GameObject:RocketExplosion@sharedassets2.assets#1011"   # PoolManager.explosionFx [B]
	const ALWAYS := "GameObject:AlwaysManagers@level1#1990"                     # AudioManager/Bullseye [B]
	var marked: Dictionary = {}           # vijand-id -> eindtijd (markedEnemies)
	var mark_cooldown := 5.0
	var mark_ready_at := 0.0
	var _exploding := false

	func _init() -> void:
		stat = "CritDamage"; per_level = 0.01

	func init() -> void:
		super.init()
		Events.enemy_spawned.connect(_on_enemy_spawned)
		Events.enemy_hit_source.connect(_on_enemy_hit)
		mark_ready_at = MyTime.time + mark_cooldown

	func cleanup() -> void:
		super.cleanup()
		if Events.enemy_spawned.is_connected(_on_enemy_spawned):
			Events.enemy_spawned.disconnect(_on_enemy_spawned)
		if Events.enemy_hit_source.is_connected(_on_enemy_hit):
			Events.enemy_hit_source.disconnect(_on_enemy_hit)

	func on_level_up(level: int, old: int) -> void:
		super.on_level_up(level, old)
		mark_cooldown = clampf(5.0 - float(level) * 0.04, 0.75, 5.0)

	func on_stage_started() -> void:
		marked.clear()
		# GameManager.Start (A_StageStarted) loopt in Unity vóór de Update van dat beeld: MyTime.time is dan nog niet
		# opgehoogd. Hier is dat beeld al geteld, dus één beeld terug [A]. Zonder dit viel het eerste merkteken in
		# geluid_wapen (goblins precies 5,0 s na de start) net niet, in het origineel wel (5,017 s) [M] geluid_wapen Bush
		mark_ready_at = MyTime.load_time() + mark_cooldown

	func _on_enemy_spawned(id: int) -> void:
		if MyTime.time < mark_ready_at:
			return
		marked[id] = MyTime.time + 30.0
		mark_ready_at = MyTime.time + mark_cooldown
		var st: Node = Run.stage if Run.stage and is_instance_valid(Run.stage) else null
		if st:
			var m: Node3D = MARKER.new()
			st.add_child(m)
			m.setup(id, 30.0)

	func _on_enemy_hit(id: int, amount: float, source: String) -> void:
		if _exploding or source == "Bullseye" or not marked.has(id):
			return
		# dc.enemy == null (Enemy.Kill, ook de killall van de meter): niets [B] OnEnemyDamaged. Eerder ontplofte de
		# gemarkeerde goblin bij de killall aan het eind van geluid_wapen (Bullseye 1 x, het origineel 0 x) [M]
		var em := Combat.enemies()
		if em and bool((em.get("hit_dc") as Dictionary).get("no_enemy", false)):
			return
		if float(marked[id]) <= MyTime.time:
			return
		marked.erase(id)
		var r := minf(((PlayerStats.get_stat("SizeMultiplier") - 1.0) * 0.5 + 1.0) * 10.0, 40.0)
		var c: Vector3 = Combat.enemy_center(id)
		_exploding = true
		for e in Combat.enemies_in_radius(c, r):
			Combat.damage_raw(e, 1.0 * amount, "Bullseye", 0.0)
		_exploding = false
		var rnd := Vector3(randf_range(-1, 1), 0.0, randf_range(-1, 1)).limit_length(1.0) * 0.4
		if UnityFx.has_fx(EXPLOSION):
			UnityFx.spawn(EXPLOSION, Transform3D(Basis(), c + rnd), null, {"scale": r})
		load("res://scripts/audio/prefab_audio.gd").play_source(ALWAYS, null, "AudioManager/Bullseye")


## Enduring (Noelle): SizeMultiplier Flat min(0,0075 × L; 4) [B]; DamageMultiplier × min(1 + 0,015 × bevroren; 3)
## met het aantal bevroren vijanden dat Combat bijhoudt (alleen bevriezingen van onze kant) [A].
class Enduring:
	extends PerLevel
	var _frozen := -1
	func _init() -> void:
		stat = "SizeMultiplier"; per_level = 0.0075; cap = 4.0

	func tick() -> void:
		var n := Combat.frozen_count()
		if n != _frozen:
			_frozen = n
			set_stat("DamageMultiplier", "Multiplication", minf(1.0 + 0.015 * n, 3.0))


## Float (Birdo) [B] PassiveAbilityFloating.Tick: DamageMultiplier Flat 0,01 × L zolang IsTouchingGround onwaar is; elke
## 0,5 s, bij verschil > 0,005. De grond-vraag telt alleen op dat moment, dus alleen dan gesteld (zelfde uitkomst; eerder
## player.is_grounded, dat na het loslaten nog 5 tikken waar blijft).
## Zweven (19-10, Switch-test 4) [B]: houdt de speler springen vast (PlayerInput.IsHoldingJump) en mag hij zweven
## (PlayerMovement.CanFloat), dan rb.velocity = (vx, -2, vz). Op de tik van het origineel: PlayerInventory.PhysicsTick in
## MyPlayer.FixedUpdate (na MovementTick, vóór de natuurkundestap); de speler roept movement_tick daar aan.
class Floating:
	extends PassiveBase
	const FLOAT_VY := -2.0
	var _next := 0.0
	var _level := 0
	func on_level_up(level: int, _old: int) -> void:
		_level = level

	func attach_player(p: Node) -> void:
		if p.has_method("add_movement_tick"):
			p.add_movement_tick(movement_tick)

	func movement_tick(p: Node) -> void:
		if p.is_holding_jump() and p.can_float():
			p.set_velocity_y(FLOAT_VY)

	func tick() -> void:
		if MyTime.time < _next:
			return
		_next = MyTime.time + 0.5
		var p := player()
		var air: bool = p != null and p.has_method("is_touching_ground") and not p.is_touching_ground()
		var v := 0.01 * _level if air else 0.0
		if absf(v - get_stat_value("DamageMultiplier", "Flat")) > 0.005:
			set_stat("DamageMultiplier", "Flat", v)

	func desc_values() -> Dictionary:
		return {"value1": "1%", "stat1": StatText.stat_name("DamageMultiplier")}


## Lock in (Athena): Thorns Flat 2 × L; elke 1 s DamageMultiplier Addition (1 − hp/max) × (1 + 0,01 × L) bij verschil >= 0,02 [B].
## AttackSpeed Addition +1,5 zolang Aegis-ladingen < 1 [B] (alleen als het Aegis-wapen er is).
class LockIn:
	extends PassiveBase
	var _level := 0
	var _next := 0.0
	func init() -> void:
		set_stat("Thorns", "Flat", 0.0)

	func on_level_up(level: int, _old: int) -> void:
		_level = level
		set_stat("Thorns", "Flat", 2.0 * level)

	func tick() -> void:
		# OnAegisChange (AegisAttack.A_Used / A_Regen): meteen, niet eens per seconde [B]; alleen bij een verandering
		# (set_stat rekent de stats opnieuw uit)
		var aegis: Variant = Run.inventory.get_weapon("Aegis") if Run.inventory else null
		if aegis != null and aegis.runtime != null and aegis.runtime.has_method("charges"):
			var want := 1.5 if aegis.runtime.charges() < 1 else 0.0
			if get_stat_value("AttackSpeed", "Addition") != want:
				set_stat("AttackSpeed", "Addition", want)
		if MyTime.time < _next:
			return
		_next = MyTime.time + 1.0
		var p := player()
		if p == null or not ("health" in p) or p.health == null:
			return
		var h: Node = p.health
		var over := float(h.get("overheal")) if h.get("overheal") != null else 0.0
		var hp := float(h.get("hp")) + over
		var mx := maxf(float(h.get("max_hp")) + over, 1.0)
		var v := clampf(1.0 - hp / mx, 0.0, 1.0) * (1.0 + 0.01 * _level)
		if absf(v - get_stat_value("DamageMultiplier", "Addition")) >= 0.02:
			set_stat("DamageMultiplier", "Addition", v)

	func desc_values() -> Dictionary:
		return {"value1": "2", "stat1": StatText.stat_name("Thorns")}


## Plague (Amog): PoisonDamageMultiplier Flat 0,01 × L [B]. Een vergiftigde vijand die doodgaat vergiftigt alle vijanden
## binnen 4,0 × Size m: 4 s, floor(L/5) + 1 stacks [B] PassiveAbilityPlague.OnEnemyDied. Plus de gifwolk PlagueFx.
class Plague:
	extends PerLevel
	var _level := 0
	func _init() -> void:
		stat = "PoisonDamageMultiplier"; per_level = 0.01

	func init() -> void:
		super.init()
		Events.enemy_died.connect(_on_died)

	func cleanup() -> void:
		super.cleanup()
		if Events.enemy_died.is_connected(_on_died):
			Events.enemy_died.disconnect(_on_died)

	func on_level_up(level: int, old: int) -> void:
		_level = level
		super.on_level_up(level, old)

	func _on_died(id: int, pos: Vector3, _n: String, _f: int) -> void:
		if not Combat.is_poisoned(id):
			return
		var r := 4.0 * PlayerStats.get_stat("SizeMultiplier")
		for e in Combat.enemies_in_radius(pos, r):
			if e != id:
				Combat.apply_poison(e, floori(_level / 5.0) + 1, 4.0)
		# daarna altijd PoolManager.poisonPool (PlagueFx, gifwolk) op het midden van de dode, schaal 2 x Size [B]; zijn
		# AudioSpamFilter speelt retro_explosion_poison (vol 1, 3D), binnen 0,06 s maar één keer [M] geluid_wapen Amog (killall)
		var ref := String(Data.component("PoolManager", "Managers").get("poisonCloud", ""))
		if ref != "" and UnityFx.has_fx(ref):
			UnityFx.spawn(ref, Transform3D(Basis(), pos), null, {"scale": 2.0 * PlayerStats.get_stat("SizeMultiplier")})


## Shadowstep (Ninja): Evasion Flat 0,005 × L [B]. De execute bij ontwijken vraagt de aanvaller; Events.player_evaded
## heeft geen vijand-id. [O] keuze: execute op de dichtstbijzijnde vijand binnen 3 m.
class Shadowstep:
	extends PerLevel
	func _init() -> void:
		stat = "Evasion"; per_level = 0.005

	func init() -> void:
		super.init()
		Events.player_evaded.connect(_on_evade)

	func cleanup() -> void:
		super.cleanup()
		if Events.player_evaded.is_connected(_on_evade):
			Events.player_evaded.disconnect(_on_evade)

	func _on_evade() -> void:
		var p := player()
		var em := Combat.enemies()
		if p == null or em == null:
			return
		var id: int = em.nearest(p.global_position, 3.0)
		if id >= 0:
			Combat.execute(id, "Shadowstep")


## Speed Demon (Calcium) [B] PassiveAbilitySpeedDemon: elke 1 s +0,0085 (max 1,5) als MoveSpeed × (1 + bonus);
## bij schade (niet valschade, vergif, Kevin) −1,5/h met h = clamp(floor(L/10) + 4; 4; 15);
## elke 0,25 s DamageMultiplier Flat (0,0075 L + 0,5 (MoveSpeed − 1)) × clamp(0,75 × v / vmax; 0; 1). Niet in de crypte.
class SpeedDemon:
	extends PassiveBase
	var _level := 0
	var bonus := 0.0
	var _next_speed := 1.0
	var _next_dmg := 0.0
	func init() -> void:
		_next_speed = MyTime.time + 1.0
		Events.player_damaged.connect(_on_damage)

	func cleanup() -> void:
		super.cleanup()
		if Events.player_damaged.is_connected(_on_damage):
			Events.player_damaged.disconnect(_on_damage)

	func on_level_up(level: int, _old: int) -> void:
		_level = level

	func _on_damage(_amount: float, src: String) -> void:
		if src in ["fallDamage", "Poison", "Kevin", "BossPoison"]:
			return
		var h := clampf(floorf(_level / 10.0) + 4.0, 4.0, 15.0)
		bonus = maxf(0.0, bonus - 1.5 / h)
		_next_speed = MyTime.time + 1.0
		set_stat("MoveSpeedMultiplier", "Multiplication", 1.0 + bonus)

	func tick() -> void:
		if MyTime.time >= _next_speed:
			_next_speed = MyTime.time + 1.0
			bonus = minf(bonus + 0.0085, 1.5)
			set_stat("MoveSpeedMultiplier", "Multiplication", 1.0 + bonus)
		if MyTime.time >= _next_dmg:
			_next_dmg = MyTime.time + 0.25
			var p := player()
			var ms := PlayerStats.get_stat("MoveSpeedMultiplier")
			var v := 0.0
			if p and "velocity" in p:
				var vel: Vector3 = p.velocity
				v = Vector2(vel.x, vel.z).length()
			var vmax := 10.0 * ms
			set_stat("DamageMultiplier", "Flat", (0.0075 * _level + 0.5 * (ms - 1.0)) * clampf(0.75 * v / maxf(vmax, 0.01), 0.0, 1.0))


## Stonks (Robinette): GoldIncreaseMultiplier Flat 0,01 × L [B]; elke 1 s DamageMultiplier Addition uit het goud op zak:
## eerste 10.000: 0,2 per 1000; tot 200.000: 0,085; tot 1.000.000: 0,06; daarboven 0,035; bij verschil >= 0,02 [B].
class Stonks:
	extends PerLevel
	var _next := 0.0
	func _init() -> void:
		stat = "GoldIncreaseMultiplier"; per_level = 0.01

	static func gold_damage(g: float) -> float:
		var v := minf(g, 10000.0) / 1000.0 * 0.2
		if g > 10000.0:
			v += (minf(g, 200000.0) - 10000.0) / 1000.0 * 0.085
		if g > 200000.0:
			v += (minf(g, 1000000.0) - 200000.0) / 1000.0 * 0.06
		if g > 1000000.0:
			v += (g - 1000000.0) / 1000.0 * 0.035
		return v

	func tick() -> void:
		if MyTime.time < _next:
			return
		_next = MyTime.time + 1.0
		var v := gold_damage(Run.inventory.gold)
		if absf(v - get_stat_value("DamageMultiplier", "Addition")) >= 0.02:
			set_stat("DamageMultiplier", "Addition", v)


## Zap (Tony McZoom): PickupRange Addition 0,02 × L [B]; lading + 0,006 per meter (elke 0,5 s, max 1,0); bij de volgende
## schade aan een vijand met volle lading: alle vijanden binnen 6 m van die vijand krijgen 3 × baseDmg (Lightning, proc 0,5) [B].
class Zap:
	extends PerLevel
	const ZAP_FX := "GameObject:ZapLightningFx@sharedassets2.assets#514"   # EffectManager.zapEffect [B]
	var charge := 0.0
	var _last := Vector3.ZERO       # lastPos begint op (0, 0, 0) [B]: de eerste meting telt de afstand vanaf het midden van
	var _next := 0.0                # de wereld, dus bij de start is de lading meteen vol (Tony: Zap op stagetijd 3,3 s) [M]
	var _busy := false
	func _init() -> void:
		stat = "PickupRange"; modify_type = "Addition"; per_level = 0.02

	func init() -> void:
		super.init()
		Events.enemy_damaged.connect(_on_enemy_damaged)

	func cleanup() -> void:
		super.cleanup()
		if Events.enemy_damaged.is_connected(_on_enemy_damaged):
			Events.enemy_damaged.disconnect(_on_enemy_damaged)

	func tick() -> void:
		# alleen zolang de lading niet vol is (ook lastPos blijft dan staan) [B] PassiveAbilityZooma.Tick
		if MyTime.time < _next or charge >= 1.0:
			return
		_next = MyTime.time + 0.5
		var p := player()
		if p == null:
			return
		var pos: Vector3 = p.global_position
		charge = minf(1.0, charge + pos.distance_to(_last) * 0.006)
		_last = pos

	func _on_enemy_damaged(id: int, _amount: float, _crit: bool) -> void:
		if charge < 1.0 or _busy:
			return
		var em := Combat.enemies()
		if em == null or not em.is_alive(id):
			return
		charge = 0.0
		_busy = true
		var center: Vector3 = em.get_position(id)
		var base: float = 3.0 * Run.inventory.base_damage()
		for e in Combat.enemies_in_radius(center, 6.0):
			Combat.damage_other(e, base, "Zap", 0.5, "Lightning", 1.0)
		# EffectManager.ZapEffect(midden van de vijand): ZapLightningFx (bliksem met RandomSfx Zap 0,6, 0,96-1,04) [B]
		var c: Vector3 = Combat.enemy_center(id) if Combat.alive(id) else center
		if UnityFx.has_fx(ZAP_FX):
			UnityFx.spawn(ZAP_FX, Transform3D(Basis(), c))
		else:
			CombatFx.lightning(c + Vector3.UP * 12.0, c)
		_busy = false


## Gamba (Dicehead) [B] PassiveAbilityGamba.OnLevelup: per behaald level één stat uit de lijst van 27 met eigen zeldzaamheid,
## waarde round(offer, 3) × m(k), m(k) = clamp(0,75 / ((k/50)^1,5 + 1); 0,06; 1), k telt per worp. Blijvend.
class Gamba:
	extends PassiveBase
	var k := 0
	func on_level_up(level: int, old: int) -> void:
		for i in maxi(level - old, 0):
			var offer: Dictionary = StatOffers.random_stat_offers(1, StatOffers.CHAOS_STATS)[0]
			var m := clampf(0.75 / (pow(k / 50.0, 1.5) + 1.0), 0.06, 1.0)
			k += 1
			var mod := {"stat": offer["stat"], "modifyType": offer["modifyType"],
				"modification": Rarity.round_to(float(offer["modification"]), 3) * m}
			Run.inventory.change_stat_permanent(mod)
			var p := player()
			if p:
				Events.popup_text.emit(StatText.mod_line(mod), p.global_position + Vector3.UP * 3.0, Color(1, 0.85, 0.2))


## Hoarder (Roberto) [B] PassiveAbilityHoarder: eerste open kist na 60 s; daarna interval + 2,5 s tot 120 s.
## Timer loopt op MyTime.fixedDeltaTime. Plek in de buurt van de speler [A].
## Zweven (MovementTick, 19-10, Switch-test 4) [B]: niet in de pauze en hoogstens maxAccumulatedTicks (1000) per tijdstip;
## houdt de speler springen vast: stijgt hij (PlayerMovement.fallSpeed > 0), dan AddForce(omhoog x massa x 0,33, Impulse)
## (+0,33 m/s per tik) en telt accumulatedTicks (0 bij een nieuw MyTime.time); mag hij zweven (CanFloat), dan
## velocity.y = max(velocity.y, -hoverFallSpeed 12). Op dezelfde tik als Float (zie daar).
class Hoarder:
	extends PassiveBase
	const HOVER_FALL_SPEED := 12.0
	const MAX_ACCUMULATED_TICKS := 1000
	const RISE_IMPULSE := 0.33
	var timer := 60.0
	var interval := 60.0
	var accumulated_ticks := 0
	var last_accumulated_time := 0.0

	func attach_player(p: Node) -> void:
		if p.has_method("add_movement_tick"):
			p.add_movement_tick(movement_tick)

	func movement_tick(p: Node) -> void:
		if MyTime.paused or accumulated_ticks >= MAX_ACCUMULATED_TICKS or not p.is_holding_jump():
			return
		if float(p.get("fall_speed")) > 0.0:
			p.add_impulse(Vector3.UP * float(p.get_mass()) * RISE_IMPULSE)
			var now: float = MyTime.time
			if last_accumulated_time < now:
				accumulated_ticks = 0
			accumulated_ticks += 1
			last_accumulated_time = now
		if p.can_float():
			var vy: float = p.get_velocity_y()
			p.set_velocity_y(maxf(vy, -HOVER_FALL_SPEED))
	func tick() -> void:
		if not MyTime.timers_running:
			return
		timer -= MyTime.fixed_delta
		if timer > 0.0:
			return
		if interval < 120.0:
			interval += 2.5
		timer = interval
		var p := player()
		var pk: Node = Run.stage.pickups if Run.stage else null
		if p and pk and pk.has_method("spawn_open_chest"):
			var a := randf() * TAU
			var d := randf_range(8.0, 20.0)       # [O] keuze: GetEnemySpawnPositionBiased(null, 0, 50, 35) niet uitgelezen
			pk.spawn_open_chest(p.global_position + Vector3(cos(a) * d, 0, sin(a) * d), "Ghost")

	func desc_values() -> Dictionary:
		return {"value1": "60", "value2": "120"}


## Flex (Megachad): het stoppen van schade zit in PlayerHealth.CheckStopDamage (speler-kant). Hier alleen de
## wachttijd clamp(12 − 0,2 L; 4; 12) en de bonus DamageMultiplier Flat 0,025 per flex als try_flex() wordt aangeroepen.
class Flex:
	extends PassiveBase
	var _level := 0
	var ready_at := 0.0
	var stacks := 0
	func on_level_up(level: int, _old: int) -> void:
		_level = level

	func cooldown() -> float:
		return clampf(12.0 - 0.2 * _level, 4.0, 12.0)

	## canFlex: Tick zet hem aan zodra flexReadyAtTime voorbij is (A_FlexReady(true): Orientation/Flex aan met geluid,
	## scripts/player/player_ready_fx.gd), UseFlex weer uit [B]. Tick loopt pas als het spel speelt: het geluid valt op
	## stagetijd 0 [M] geluid_wapen Megachad (0,02 s)
	var _can := false
	func can_flex() -> bool:
		return _can

	func tick() -> void:
		if not _can and MyTime.time >= ready_at:
			_can = true

	func attach_player(p: Node) -> void:
		var h: Node = p.health if "health" in p else null
		if h and "stop_damage_checks" in h:
			h.stop_damage_checks.append(_check_stop)

	## OnCheckStopDamage [B]: niet bij BypassAll (behalve Kevin en HealthRegen); de klap wordt 0 (baas × 0,25).
	func _check_stop(dc: Dictionary, _ignore_shield: bool) -> void:
		var flags := int(dc.get("flags", 0))
		var src := String(dc.get("source", ""))
		if (flags & 5) == 5 and not (src in ["Kevin", "HealthRegen"]):
			return
		if float(dc.get("damage", 0.0)) <= 0.0:
			return
		if try_flex():
			dc["damage"] = float(dc["damage"]) * 0.25 if flags & 2 else 0.0

	## Voor PlayerHealth: true = de klap wordt 0 (bij BossDamage × 0,25) [B] PassiveAbilityFlex.OnCheckStopDamage.
	func try_flex() -> bool:
		if MyTime.time < ready_at:
			return false
		_can = false
		ready_at = MyTime.time + cooldown()
		stacks += 1
		set_stat("DamageMultiplier", "Flat", stacks * 0.025)
		var p := player()
		if p:
			for e in Combat.enemies_in_radius(p.global_position, 10.0):
				Combat.damage_other(e, Run.inventory.base_damage(), "Flex", 1.0, "Neutral", 2.0)
				Combat.apply_debuff(e, "Stun", {"duration": 3.0})
			# UseFlex: PopupText("FLEX", aegisColor, spelerplek) en PlayerSfxs.Flex (RandomSfx PlayerSfxs/Flex, 0,75) [B]
			Events.popup_text.emit("FLEX", (p as Node3D).global_position, Color(1.0, 0.85, 0.3))   # = PlayerHealth.AEGIS_COLOR
			load("res://scripts/audio/prefab_audio.gd").play_source("GameObject:Player@level2#3543", p, "PlayerSfxs/Flex")
		return true

	func desc_values() -> Dictionary:
		return {"value1": "0.2", "valueDamage": "2.5%", "statDamage": StatText.stat_name("DamageMultiplier")}
