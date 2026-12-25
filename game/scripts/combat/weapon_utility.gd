class_name WeaponUtility
## Formules van de wapens (WeaponUtility.c, DamageUtility.c; doc 1 §4.3, §5.1-5.3, doc 6 §5.1).
##   aantal        = max(1, floor(speler Projectiles) + trunc(wapen Projectiles))
##   stuiters      = floor(speler ProjectileBounces) + trunc(wapen Bounces)
##   grootte       = speler Size × wapen Size (grens maxSizeMultiplier als die > 1)
##   levensduur    = speler Duration × wapen Duration (grens maxDuration als die > 0)
##   snelheid      = speler ProjectileSpeed × wapen ProjectileSpeed (eenheden per TICK)
##   burstInterval = 0 als burstTime <= 0, anders max(burstTime/aantal/AS; minBurstInterval/AS; fixedDeltaTime)
##   wachttijd     = max(endCooldown / (max(0,01; wapen AS) × AS) + aantal × burstInterval; fixedDeltaTime)

const FIXED_DT := 0.02          # [B] TimeManager Fixed Timestep (0,01999999)
const FINAL_BOSS_RANGE := 1.33  # [B] GetWeaponRange (isFightingFinalBoss)


static func attack_quantity(w: WeaponBase) -> int:
	if w.id == "Shotgun":
		return 2                                   # [B] doc 1 §4.3 (Shotgun: altijd 2)
	return maxi(1, int(PlayerStats.get_stat("Projectiles")) + int(w.stat("Projectiles")))


static func projectile_bounces(w: WeaponBase) -> int:
	return int(PlayerStats.get_stat("ProjectileBounces")) + int(w.stat("ProjectileBounces"))


static func size_multiplier(w: WeaponBase) -> float:
	var s := PlayerStats.get_stat("SizeMultiplier") * w.stat("SizeMultiplier")
	var mx := float(w.data.get("maxSizeMultiplier", -1.0))
	if mx > 1.0:
		s = minf(s, mx)
	return s


static func duration(w: WeaponBase) -> float:
	var d := PlayerStats.get_stat("DurationMultiplier") * w.stat("DurationMultiplier")
	var mx := float(w.data.get("maxDuration", -1.0))
	if mx > 0.0 and mx < d:
		d = mx
	return d


static func projectile_speed(w: WeaponBase) -> float:
	return PlayerStats.get_stat("ProjectileSpeedMultiplier") * w.stat("ProjectileSpeedMultiplier")


static func burst_interval(w: WeaponBase, quantity: int) -> float:
	var bt := float(w.data.get("burstTime", 0.5))
	if bt <= 0.0:
		return 0.0
	var a_s := maxf(PlayerStats.get_stat("AttackSpeed"), 0.0001)
	return maxf(maxf(bt / quantity / a_s, float(w.data.get("minBurstInterval", 0.1)) / a_s), FIXED_DT)


static func cooldown(w: WeaponBase) -> float:
	var q := attack_quantity(w)
	var a_s := maxf(PlayerStats.get_stat("AttackSpeed"), 0.0001)
	var wa := maxf(0.01, w.stat("AttackSpeed"))
	return maxf(float(w.data.get("endCooldown", 1.0)) / (wa * a_s) + q * burst_interval(w, q), FIXED_DT)


static func weapon_range(w: WeaponBase) -> float:
	var r := float(w.data.get("spawnProjectileRange", 50.0))
	if Run.final_boss_stage:
		r *= FINAL_BOSS_RANGE
	return r


## Crit-trap: floor(kans) + (1 met kans frac(kans)) [B] WeaponUtility.GetDamageContainer.
static func roll_crit_tier(chance: float) -> int:
	if chance <= 0.0:
		return 0
	var t := int(floorf(chance))
	if randf() < chance - floorf(chance):
		t += 1
	return t


## GetCritDamageMultiplier: 2 bij trap 1; (trap/2 + 1)² vanaf trap 2 [B] DamageUtility (pow(t × 0,5; 2) + t + 1).
static func crit_multiplier(tier: int) -> float:
	if tier <= 0:
		return 1.0
	if tier == 1:
		return 2.0
	return pow(tier * 0.5, 2.0) + tier + 1.0


## GetNewDamage: speler-DamageMultiplier met de StatComponents van de PreAttack-items [B] doc 1 §1.1.
##   factor = (add_speler + add_item) × (basis_speler + basis_item) × mult_speler × mult_item
static func damage_factor(comp: Dictionary) -> float:
	if not comp.get("has", false):
		return PlayerStats.get_stat("DamageMultiplier")
	var p := PlayerStats.parts("DamageMultiplier")
	return (float(p["add"]) + float(comp["add"])) * (float(p["base_flat"]) + float(comp["flat"])) * float(p["mult"]) * float(comp["mult"])


static func new_comp() -> Dictionary:
	return {"flat": 0.0, "add": 0.0, "mult": 1.0, "has": false}


## Schade-container voor een wapentreffer (GetDamageContainer overload 1) [B] doc 1 §5.1-5.2.
## PE3 (a): de vaste delen per wapen uit _dc_fresh (zie daar); zelfde getallen en dezelfde volgorde als eerst.
static func weapon_damage_container(w: WeaponBase, enemy_id: int, direction: Vector3, damage_scale := 1.0,
		extra_base := 0.0) -> Dictionary:
	_dc_fresh(w)
	var wdmg := _dc_wdmg + extra_base
	if _dc_aegis:
		wdmg += _dc_thorns                         # [B] Aegis: + Thorns-stat
	var tier := roll_crit_tier(_dc_cc)
	var dc := {"damage": 0.0, "source": w.id, "flags": 0, "knockback": _dc_kb,
		"direction": direction, "crit_tier": tier, "element": _dc_el, "attacker_id": -1,
		"is_crit": tier > 0, "proc": _dc_proc, "enemy_id": enemy_id, "weapon": w.id,
		"damage_effect": 1 if tier > 0 else 0}
	var comp := new_comp()
	if Run.inventory:
		Run.inventory.item_inventory.pre_attack(dc, comp)
		# een PreAttack-item kan de speler-stats veranderen (de rest las ze eerst ná pre_attack): dan opnieuw. Wapen-level en
		# dobbelsteen-stapels veranderen alleen via WeaponBase.upgrade / dice_roll_six, niet in pre_attack.
		if PlayerStats.rev != _dc_rev:
			_dc_fresh(w)
	var dmg := wdmg * _dc_factor(comp) * damage_scale
	if tier > 0:
		dmg *= _dc_cd * crit_multiplier(tier)
	dc["damage"] = dmg
	_finish(dc, enemy_id)
	return dc


# ---- PE3 (a) (Switch-test 7, golf 3, plan30 ST-5): de vaste delen van weapon_damage_container per wapen, één keer per tik
# bewaard (een ontploffing raakt ~20 vijanden met hetzelfde wapen). Sleutel: het wapen, de natuurkunde-tik, PlayerStats.rev (verloopt
# bij elke stat-wissel, ook midden in een tik: item, level-up, tijdelijke stats), het wapen-level (upgrade) en de dobbelsteen-stapels
# (dice_roll_six). De crit-worp, pre_attack en de dictionary blijven per vijand, in dezelfde volgorde (zelfde toeval, zelfde getallen).
static var _dc_wid := 0
static var _dc_frame := -1
static var _dc_rev := -1
static var _dc_lvl := -1
static var _dc_ps := -1
static var _dc_aegis := false
static var _dc_wdmg := 0.0          # wapen DamageMultiplier
static var _dc_thorns := 0.0        # speler Thorns (alleen Aegis)
static var _dc_cc := 0.0            # speler CritChance + wapen CritChance
static var _dc_kb := 0.0            # wapen KnockbackMultiplier x speler KnockbackMultiplier
static var _dc_el := ""
static var _dc_proc := 1.0
static var _dc_dm := 1.0            # speler DamageMultiplier (damage_factor zonder PreAttack-component)
static var _dc_p_add := 1.0         # PlayerStats.parts("DamageMultiplier"): add, base_flat, mult
static var _dc_p_bf := 1.0
static var _dc_p_mult := 1.0
static var _dc_cd := 0.0            # speler CritDamage + wapen CritDamage


static func _dc_fresh(w: WeaponBase) -> void:
	var wid := w.get_instance_id()
	var f := Engine.get_physics_frames()
	var rev: int = PlayerStats.rev
	if wid == _dc_wid and f == _dc_frame and rev == _dc_rev and w.level == _dc_lvl and w.passive_stacks == _dc_ps:
		return
	_dc_wid = wid
	_dc_frame = f
	_dc_rev = rev
	_dc_lvl = w.level
	_dc_ps = w.passive_stacks
	_dc_aegis = w.id == "Aegis"
	_dc_wdmg = w.stat("DamageMultiplier")
	_dc_thorns = PlayerStats.get_stat("Thorns") if _dc_aegis else 0.0
	_dc_cc = PlayerStats.get_stat("CritChance") + w.stat("CritChance")
	_dc_kb = w.stat("KnockbackMultiplier") * PlayerStats.get_stat("KnockbackMultiplier")
	_dc_el = String(w.data.get("element", "Neutral"))
	_dc_proc = float(w.data.get("procCoefficient", 1.0))
	_dc_dm = PlayerStats.get_stat("DamageMultiplier")
	var p := PlayerStats.parts("DamageMultiplier")
	_dc_p_add = float(p["add"])
	_dc_p_bf = float(p["base_flat"])
	_dc_p_mult = float(p["mult"])
	_dc_cd = PlayerStats.get_stat("CritDamage") + w.stat("CritDamage")


## damage_factor met de bewaarde speler-delen (zelfde som).
static func _dc_factor(comp: Dictionary) -> float:
	if not comp.get("has", false):
		return _dc_dm
	return (_dc_p_add + float(comp["add"])) * (_dc_p_bf + float(comp["flat"])) * _dc_p_mult * float(comp["mult"])


## Schade-container voor items en passives (overload 2): alleen de speler-CritChance en -CritDamage [B] doc 8 §1.3.
static func other_damage_container(base_damage: float, source: String, proc: float, element: String, enemy_id: int) -> Dictionary:
	var tier := roll_crit_tier(PlayerStats.get_stat("CritChance"))
	var dc := {"damage": 0.0, "source": source, "flags": 0, "knockback": 0.0, "direction": Vector3.ZERO,
		"crit_tier": tier, "element": element, "attacker_id": -1, "is_crit": tier > 0, "proc": proc,
		"enemy_id": enemy_id, "damage_effect": 1 if tier > 0 else 0}
	var comp := new_comp()
	if Run.inventory:
		Run.inventory.item_inventory.pre_attack(dc, comp)
	var dmg := base_damage * damage_factor(comp)
	if tier > 0:
		dmg *= PlayerStats.get_stat("CritDamage") * crit_multiplier(tier)
	dc["damage"] = dmg
	_finish(dc, enemy_id)
	return dc


## Execute (een PreAttack-item kan "execute" zetten) [B] DamageUtility.ApplyExecute (doc 1 §5.3):
## niet-baas = huidige HP, baas = 2 % max HP. De elite-factor en het pantser past Enemy.Damage toe (de vijand-kant).
static func _finish(dc: Dictionary, enemy_id: int) -> void:
	var em := Combat.enemies()
	if em == null or enemy_id < 0 or not em.is_alive(enemy_id):
		return
	if dc.get("is_execute", false):
		dc["damage"] = float(em.get_max_hp(enemy_id)) * 0.02 if Combat.is_boss(enemy_id) else float(em.get_hp(enemy_id))
		dc["damage_effect"] = 6
