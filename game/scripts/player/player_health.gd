extends Node
## PlayerHealth (doc 1 §2; code C/Assets/Scripts/Inventory__Items__Pickups/PlayerHealth.c,
## C/Assets/Scripts/Game/Combat/DamageUtility.c GetPlayerDamage/CheckEvade).
## - hp/max_hp uit MaxHealth (+ moving stat LevelHp = spelerlevel, Flat), max 50 000.
## - HealthRegen is HP per MINUUT: elke 60/n s komt er regen/n bij, n = trunc(min(|regen|; 3000)).
## - Schild: max = (int)Shield; herstel 6 s na de laatste schade met max(25; 2,5 · regen) per seconde.
## - Schade: take_damage(dc) = DamagePlayer/DamagePlayerExternal → armor en reductie (GetPlayerDamage) →
##   Damage(): poort (hp ≥ 1, damageCooldown ≤ 0,1, niet teleporteren), stop-controle (Aegis, ontwijken,
##   TimeFreeze, hooks), thorns, schild → overheal → hp; bron "Enemy" zet damageCooldown = 0,15 · DCM.
## De staat blijft over de stages van één run bewaard (de PlayerInventory leeft door, doc 4 §5.2).
##
## dc (CONTRACTS.md): {"damage" (vóór armor), "source", "flags", "knockback", "direction", "attacker_id", ...}
## Extra sleutels (optioneel): "ignore_shield" (bool), "contact" (bool: aanraking = DamagePlayer, geen
## Invulnerability-controle).

const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): take_damage
const MAX_MAX_HP := 50000                 # PlayerHealth cctor maxMaxHp [B]
const MIN_FALL_DAMAGE_SPEED := 30.0       # ctor [B]
const MAX_FALL_DAMAGE_SPEED := 140.0      # ctor [B]
const SHIELD_REGEN_COOLDOWN := 6.0        # ctor shieldRegenCooldownTime [B]
const CHECK_DEAD_INTERVAL := 1.0          # ctor [B]
const OVERHEAL_REMOVAL_PER_SECOND := 0.03 # ctor [B]
const DAMAGE_COOLDOWN_TIME := 0.15        # damageCooldownTime [B]
const SELF_DAMAGE_SOURCES := ["HealthRegen", "Kevin"]   # cctor: ItemKevin.damageSource + "HealthRegen" [B]; naam Kevin [M] doc 11 §9
const MAX_INTERVALS_PER_MINUTE := 3000    # round(1/fixedDeltaTime) · 60 [B]
const INVULNERABLE_SOURCE := "status:Invulnerability"

# DcFlags [B] CONTRACTS.md
const BYPASS_EVADE := 1
const BOSS_DAMAGE := 2
const BYPASS_AEGIS := 4
const FINAL_BOSS_DAMAGE := 8
const IGNORE_ARMOR := 16

const EVADE_COLOR := Color(0.6, 0.9, 1.0)       # MyColorUtility.evadeColor [O] keuze
const AEGIS_COLOR := Color(1.0, 0.85, 0.3)      # MyColorUtility.aegisColor [O] keuze

signal damage_player_called                     # A_DamagePlayerCalled
signal stopped_damage                           # A_StoppedDamage
signal took_damage(dc: Dictionary, shield_hit: bool)   # A_TakeDamage (ook Events.player_damaged)
signal max_values_changed                       # A_MaxValuesChanged
signal aegis_used(dc: Dictionary)               # UseAegis: het wapen Aegis gaat dan in afkoeling
signal cooldown_over                            # A_CooldownOver
signal shield_healed                            # A_Heal van de schild-lading in Tick (PlayerShieldEffects.OnHeal)

var hp := 100
var max_hp := 100
var overheal := 0.0
var max_overheal := 0.0
var shield := 0.0
var max_shield := 0.0
var damage_cooldown := 0.0
var shield_recharge_at_time := 0.0
var fall_damage_taken_at_time := -100.0

## Hooks voor andere onderdelen (wapens, items, passives):
var aegis_active := false                       # het wapen Aegis zet dit (isActive)
var stop_damage_checks: Array[Callable] = []    # A_CheckStopDamage: f(dc, ignore_shield) mag dc["damage"] veranderen
var meter_skip_damage := false                  # meter "god 1": Damage overslaan zoals MbMeter (DamagePrefix), dus ook geen Aegis
var death_savers: Array[Callable] = []          # ZaWarudo e.d.: f(dc) -> bool (true = gered)
var statuses := {}                              # PlayerStatusEffects: naam -> eindtijd (MyTime.time); "Invulnerability", "TimeFreeze", "Bleed"

var _player: Node = null
var _healing_per_minute := 10.0
var _shield_healing_per_tick := 25.0
var _heal_interval := 6.0
var _heal_per_interval := 1.0
var _healing_time := 0.0
var _healing_value := 0.0
var _left_over_heal := 0.0
var _lifesteal_heal := 0
var _next_check_dead_time := 0.0
var _dead := false
var _last_stats := {}

static var _saved := {}                          # staat tussen stages (zelfde run)


func setup(player: Node) -> void:
	_player = player
	# ctor: maxHp = (int)MaxHealth, hp = maxHp, schild 0, maxShield = (int)Shield [B]
	max_hp = mini(int(PlayerStats.get_stat("MaxHealth")), MAX_MAX_HP)
	max_shield = minf(float(int(PlayerStats.get_stat("Shield"))), MAX_MAX_HP)
	hp = max_hp
	shield = 0.0
	# ctor (bij het laden van de stage, vóór MyTime.Update): de eerste lading op stagetijd 2,000 zoals het origineel;
	# met MyTime.time van na de klok-stap een beeld later (2,017) [M] geluid_wapen Cl4nk
	shield_recharge_at_time = MyTime.load_time() + SHIELD_REGEN_COOLDOWN
	update_regen_values()
	_restore()
	_remember_stats()
	Events.stats_changed.connect(_on_stats_changed)
	Events.player_level_up.connect(_on_level_up)
	Events.enemy_damaged.connect(_on_enemy_damaged)


func _exit_tree() -> void:
	_save()


func is_dead() -> bool:
	return _dead or hp < 1


func get_combined_hp() -> int:
	return int(float(hp) + overheal)


func get_hp_ratio() -> float:
	return float(hp) / float(max(max_hp, 1))


## CanTakeDamage: hp ≥ 1, damageCooldown niet boven 0,1 s, niet teleporteren. [B]
func can_take_damage() -> bool:
	if hp < 1 or damage_cooldown > 0.1:
		return false
	return not (_player != null and bool(_player.get("is_teleporting")))


func has_status(n: String) -> bool:
	return statuses.has(n) and float(statuses[n]) > MyTime.time


func add_status(n: String, duration: float) -> void:
	if Events.meter_probe.has_connections():
		Events.meter_probe.emit("status", {"name": n, "dur": duration})
	statuses[n] = maxf(float(statuses.get(n, 0.0)), MyTime.time + duration)


# =====================================================================================
# Schade
# =====================================================================================

## DamagePlayer (aanraking) / DamagePlayerExternal (alle andere schade, standaardbron "Enemy"). [B]
func take_damage(dc: Dictionary) -> void:
	var pk := PERF_LOG.sys_in(PERF_LOG.S_PLDMG) if PERF_LOG.sys_on else -9   # [perf sys] (ook bij een return hieronder)
	if Events.meter_probe.has_connections() and not bool(dc.get("contact", false)):
		Events.meter_probe.emit("pext", {"src": str(dc.get("source", "Enemy")), "dmg": float(dc.get("damage", 0.0))})
	if not can_take_damage():
		if pk != -9: PERF_LOG.sys_out(pk)
		return
	var contact := bool(dc.get("contact", false))
	if not contact and has_status("Invulnerability"):
		if pk != -9: PERF_LOG.sys_out(pk)
		return
	var d := dc.duplicate()
	if not d.has("source"):
		d["source"] = "Enemy"
	d["flags"] = int(d.get("flags", 0))
	d["knockback"] = float(d.get("knockback", 0.0))
	if not d.has("direction"):
		d["direction"] = Vector3.ZERO
	if not d.has("attacker_id"):
		d["attacker_id"] = -1
	_apply_armor(d)
	_damage(d, bool(d.get("ignore_shield", false)))
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]


## DamageUtility.GetPlayerDamage: armor (× 0,5 baas, × 0,75 eindbaas, 0 bij IgnoreArmor), min 1, dan × (1 − DRM). [B]
func _apply_armor(d: Dictionary) -> void:
	var raw := float(d.get("damage", 0.0))
	var armor := PlayerStats.get_stat("Armor")
	var flags: int = d["flags"]
	if flags & FINAL_BOSS_DAMAGE:
		armor *= 0.75
	elif flags & BOSS_DAMAGE:
		armor *= 0.5
	if flags & IGNORE_ARMOR:
		armor = 0.0
	var after := clampf((1.0 - armor) * raw, 1.0, 2.1474836e9)
	d["damage_blocked_by_armor"] = int(raw - after)
	d["damage"] = (1.0 - PlayerStats.get_stat("DamageReductionMultiplier")) * after


## PlayerHealth.Damage (doc 1 §2.3 stap 0, 4-6). [B]
func _damage(dc: Dictionary, ignore_shield: bool) -> void:
	if Events.meter_probe.has_connections():
		Events.meter_probe.emit("pdmg", {"src": str(dc["source"]), "dmg": float(dc["damage"]), "flags": int(dc["flags"]),
				"hp": hp, "cd": damage_cooldown})
	damage_player_called.emit()
	if meter_skip_damage:
		return
	if hp < 1 or damage_cooldown > 0.1:
		stopped_damage.emit()
		return
	if (_player != null and bool(_player.get("is_teleporting"))) or _check_stop_damage(dc, ignore_shield):
		stopped_damage.emit()
		return
	retaliate(dc)
	if float(dc["damage"]) <= 0.0:
		return
	var shield_hit := false
	if shield <= 0.0 or ignore_shield:
		var dmg := float(dc["damage"])
		if overheal > 0.0:
			var o := overheal - dmg
			o = 0.0 if o < 0.0 else minf(o, max_overheal)
			dmg -= overheal
			overheal = o
		if dmg > 0.0:
			hp = int(maxf(float(hp) - dmg, 0.0))
		if hp < 1:
			for f in death_savers:
				if f.is_valid() and bool(f.call(dc)):
					hp = max_hp            # ZaWarudo: HP vol [B]
					break
	else:
		shield_hit = true
		shield = float(int(maxf(shield - float(dc["damage"]), 0.0)))   # overschot verdwijnt [B]
	if hp < 1:
		player_died()
	# damageCooldown na bron "Enemy" (FUN_1813424d0 = op_Inequality) [B]
	if str(dc["source"]) == "Enemy":
		damage_cooldown = PlayerStats.get_stat("DamageCooldownMultiplier") * DAMAGE_COOLDOWN_TIME
	if not str(dc["source"]) in SELF_DAMAGE_SOURCES:
		shield_recharge_at_time = MyTime.time + SHIELD_REGEN_COOLDOWN
	Run.damage_taken += float(dc["damage"])
	took_damage.emit(dc, shield_hit)
	Events.player_damaged.emit(float(dc["damage"]), str(dc["source"]))
	if _player and _player.has_method("on_damaged"):
		_player.on_damaged(dc, shield_hit)


## PlayerHealth.CheckStopDamage: Aegis, ontwijken, TimeFreeze, A_CheckStopDamage. [B]
func _check_stop_damage(dc: Dictionary, ignore_shield: bool) -> bool:
	var flags: int = dc["flags"]
	if not (flags & BYPASS_AEGIS) and aegis_active:
		if not (flags & BOSS_DAMAGE):
			_use_aegis(dc, AEGIS_COLOR, "Block")
			if _player and str(_player.get("character")) == "Athena":
				return true
			var dmg := float(dc["damage"]) * 0.05
			if dmg > 0.0:
				dmg = maxf(dmg, 1.0)
			dc["damage"] = dmg
			dc["knockback"] = 0.0
		else:
			_use_aegis(dc, AEGIS_COLOR, "Weak Block")
			dc["damage"] = float(dc["damage"]) * (0.75 if flags & FINAL_BOSS_DAMAGE else 0.33)
	if not (flags & BYPASS_EVADE):
		if _check_evade():
			_evade(dc)
			return true
	if has_status("TimeFreeze"):
		return true
	for f in stop_damage_checks:
		if f.is_valid():
			f.call(dc, ignore_shield)
	return not (float(dc["damage"]) > 0.0)


## DamageUtility.CheckEvade: random ≤ max(0; Evasion). [B]
func _check_evade() -> bool:
	return randf() <= maxf(0.0, PlayerStats.get_stat("Evasion"))


## PlayerHealth.Evade: "EVADE", thorns, geluid, A_Evaded. [B]
func _evade(dc: Dictionary) -> void:
	if _player:
		Events.popup_text.emit("EVADE", _player.global_position, EVADE_COLOR)
	retaliate(dc)
	if _player and _player.sfx and _player.sfx.has_method("evade"):
		_player.sfx.evade()
	Events.player_evaded.emit()


func _use_aegis(dc: Dictionary, color: Color, text: String) -> void:
	if _player:
		Events.popup_text.emit(text, _player.global_position, color)
	aegis_used.emit(dc)


## PlayerHealth.Retaliate: (int)Thorns · DamageMultiplier aan de aanvaller (bron "Thorns", crit mogelijk). [B]
func retaliate(dc: Dictionary) -> void:
	var id := int(dc.get("attacker_id", -1))
	if id < 0:
		return
	var thorns := int(PlayerStats.get_stat("Thorns"))
	if thorns <= 0:
		return
	var enemies: Node = Run.stage.enemies if Run.stage and "enemies" in Run.stage else null
	if enemies == null or not enemies.has_method("damage"):
		return
	if enemies.has_method("is_alive") and not enemies.is_alive(id):
		return
	# WeaponUtility.GetDamageContainer (proc 1,0): schade × DamageMultiplier, crit met CritChance/CritDamage. [A]
	var dmg := float(thorns) * PlayerStats.get_stat("DamageMultiplier")
	var crit := _crit_multiplier(PlayerStats.get_stat("CritChance"))
	var is_crit := crit > 1.0
	if is_crit:
		dmg *= crit * PlayerStats.get_stat("CritDamage")
	var dir: Vector3 = dc.get("direction", Vector3.ZERO)
	enemies.damage(id, {"damage": dmg, "source": "Thorns", "flags": 0, "knockback": 0.0, "direction": -dir,
		"crit_tier": 1 if is_crit else 0, "element": "", "attacker_id": -1, "is_crit": is_crit})


## DamageUtility.GetCritDamageMultiplier: tier = floor(kans) (+1 met kans de rest); 1 → 2, n ≥ 2 → (n/2)² + n + 1. [B] doc 1 §5.2
static func _crit_multiplier(chance: float) -> float:
	var n := int(floorf(chance))
	if randf() < chance - float(n):
		n += 1
	if n == 0:
		return 1.0
	if n == 1:
		return 2.0
	return pow(float(n) * 0.5, 2.0) + float(n) + 1.0


## PlayerHealth.PlayerDied: alles 0, A_Died. [B]
func player_died() -> void:
	if _dead:
		return
	hp = 0
	shield = 0.0
	overheal = 0.0
	_dead = true
	Events.player_died.emit()


## PlayerHealth.KillPlayer (uitdagingen). [B]
func kill_player() -> void:
	if hp < 1:
		return
	player_died()


## PlayerHealth.OnPlayerLanded: valschade vanaf 30 + JH. [B]
func on_player_landed(speed: float) -> void:
	if _player:
		var ec := str(_player.character_data.get("eCharacter", ""))
		if ec == "Spaceman":
			return
		if ec == "Calcium" or ec == "TonyMcZoom" or _player.crouch_state != 0:
			if _player.on_ramp:
				return
	var jh := PlayerStats.get_stat("JumpHeight")
	var min_speed := MIN_FALL_DAMAGE_SPEED + jh
	if speed < min_speed:
		return
	var dmg := 10 - int(((speed - min_speed) / (jh + MAX_FALL_DAMAGE_SPEED)) * -80.0)
	dmg -= int(PlayerStats.get_stat("FallDamageReduction") * float(dmg))
	if hp - dmg < 2:
		dmg = hp - 1
	if float(dmg) >= 1.0:
		_external(float(dmg), "fallDamage", 0, false)
	fall_damage_taken_at_time = MyTime.time


## DamagePlayerExternal met eigen bron (valschade, negatieve regen). [B]
func _external(damage: float, source: String, flags: int, ignore_shield: bool) -> void:
	take_damage({"damage": damage, "source": source, "flags": flags, "knockback": 0.0,
		"direction": Vector3.UP, "attacker_id": -1, "ignore_shield": ignore_shield})


# =====================================================================================
# Genezen, regen, schild (Tick, 50 Hz)
# =====================================================================================

## PlayerHealth.Heal: floor(HealingMultiplier · bedrag + restje); overheal alleen als HP vol. [B]
func heal(amount: float, allow_overheal := true) -> int:
	if has_status("Bleed"):
		return 0
	var f := PlayerStats.get_stat("HealingMultiplier") * amount + _left_over_heal
	_left_over_heal = 0.0
	var whole := floorf(f)
	_left_over_heal = (f - whole) + _left_over_heal
	if not allow_overheal or hp < max_hp or overheal >= max_overheal:
		if hp >= max_hp or hp < 1 or whole <= 0.0:
			return 0
		var before := hp
		hp = int(clampf(float(hp) + whole, 0.0, float(max_hp)))
		var healed := hp - before
		if healed > 0:
			Events.player_healed.emit(float(healed))
		return healed
	var room := max_overheal - overheal
	var amount_int := roundi(minf(room, whole))
	if amount_int < 1:
		return 0
	overheal = clampf(whole + overheal, 0.0, max_overheal)
	Events.player_healed.emit(float(amount_int))
	return amount_int


## PlayerHealth.Tick. [B]
func tick() -> void:
	var fdt := MyTime.fixed_delta
	# Invulnerability (Mirror 0,5 s, level-up-scherm dicht 0,25 s) heeft de modifier DamageReductionMultiplier Flat +1:
	# een contactklap (DamagePlayer, geen statuscontrole) doet dan 0 schade [B] [M] doc 11 §9. De stat volgt een tik later,
	# zoals in het origineel (een tweede klap in dezelfde tik doet nog volle schade).
	var inv := has_status("Invulnerability")
	if inv != PlayerStats.has_source(INVULNERABLE_SOURCE):
		if inv:
			PlayerStats.set_source(INVULNERABLE_SOURCE, [{"stat": "DamageReductionMultiplier", "modifyType": "Flat", "modification": 1.0}])
		else:
			PlayerStats.clear_source(INVULNERABLE_SOURCE)
	if damage_cooldown > 0.0:
		damage_cooldown -= fdt
		if damage_cooldown <= 0.0:
			cooldown_over.emit()
	if _lifesteal_heal != 0:
		heal(float(_lifesteal_heal), true)
		_lifesteal_heal = 0
	_healing_time += fdt
	if _heal_interval <= _healing_time:
		_healing_time -= _heal_interval
		_healing_value += _heal_per_interval
		if _healing_value >= 1.0:
			var w := floorf(_healing_value)
			_healing_value -= w
			heal(w, false)
		elif _healing_value <= -1.0:
			var r := roundi(_healing_value)
			_healing_value -= float(r)
			if float(hp + r) <= 0.0:
				r = 1 - hp
			var dmg := absi(r)
			if float(hp - dmg) >= 1.0 and dmg > 0:
				_external(float(dmg), "HealthRegen", 5, true)    # BypassAll, negeert het schild [B]
	if shield_recharge_at_time <= MyTime.time and shield < max_shield:
		shield = clampf(_shield_healing_per_tick * fdt + shield, 0.0, max_shield)
		shield_healed.emit()
	if overheal > 0.0:
		overheal = clampf(overheal - max_overheal * OVERHEAL_REMOVAL_PER_SECOND * fdt, 0.0, max_overheal)
	if _next_check_dead_time <= MyTime.time:
		_next_check_dead_time = MyTime.time + CHECK_DEAD_INTERVAL
		if hp < 1 and not _dead:
			player_died()
	_tick_status_damage()


## PlayerStatusEffects.TickEffects (doc 1 §2.4, doc 7 §1.5) [B]:
## Poison elke 1,0 s round(max(1; 0,01 · maxHP)), BossPoison 0,03 · maxHP: IgnoreArmor + BypassAll, negeert het
## schild, overgeslagen als de tik dodelijk zou zijn. Bleed elke 0,5 s 5,0 (BypassAll, negeert het schild, nooit dodelijk).
## Eerste tik één interval na het begin. [A]
var _poison_at := -1.0
var _bleed_at := -1.0


func _tick_status_damage() -> void:
	var boss := has_status("BossPoison")
	if boss or has_status("Poison"):
		if _poison_at < 0.0:
			_poison_at = MyTime.time + 1.0
		elif MyTime.time >= _poison_at:
			_poison_at = MyTime.time + 1.0
			var dmg := roundi(maxf(1.0, (0.03 if boss else 0.01) * float(max_hp)))
			if hp - dmg >= 1:
				_external(float(dmg), "Poison", IGNORE_ARMOR | 5, true)
	else:
		_poison_at = -1.0
	if has_status("Bleed"):
		if _bleed_at < 0.0:
			_bleed_at = MyTime.time + 0.5
		elif MyTime.time >= _bleed_at:
			_bleed_at = MyTime.time + 0.5
			if hp - 5 >= 1:
				_external(5.0, "Bleed", 5, true)
	else:
		_bleed_at = -1.0


## PlayerHealth.UpdateRegenValues. [B]
func update_regen_values(force_value := 0.0) -> void:
	if force_value == 0.0:
		force_value = PlayerStats.get_stat("HealthRegen")
	_healing_per_minute = force_value
	_shield_healing_per_tick = maxf(force_value * 2.5, 25.0)
	var n := int(minf(absf(_healing_per_minute), float(MAX_INTERVALS_PER_MINUTE)))
	if n <= 0:
		_heal_interval = INF
		_heal_per_interval = 0.0
	else:
		_heal_interval = absf(60.0 / float(n))
		_heal_per_interval = (absf(_healing_per_minute) / float(n)) * (-1.0 if _healing_per_minute < 0.0 else 1.0)
	_healing_time = 0.0


## PlayerHealth.UpdateMaxValues: groeit max HP, dan geneest het verschil mee. [B]
func update_max_values() -> void:
	var old := max_hp
	max_hp = mini(int(PlayerStats.get_stat("MaxHealth")), MAX_MAX_HP)
	max_shield = minf(float(int(PlayerStats.get_stat("Shield"))), float(MAX_MAX_HP))
	if hp > max_hp:
		hp = max_hp
	if shield > max_shield:
		shield = max_shield
	heal(float(max_hp - old), true)
	max_overheal = float(int(float(max_hp) * PlayerStats.get_stat("Overheal")))
	max_values_changed.emit()


## PlayerHealth.OnLevelUp: moving stat LevelHp = Flat MaxHealth = level. [B]
func _on_level_up(level: int) -> void:
	PlayerStats.set_source("level_hp", [{"stat": "MaxHealth", "modifyType": "Flat", "modification": float(level)}])
	update_max_values()


## PlayerHealth.OnStatUpdate: MaxHealth/Shield/Overheal → max-waarden; HealthRegen → regenwaarden. [B]
## (Events.stats_changed zegt niet welke stat; we vergelijken met de vorige waarden.)
func _on_stats_changed() -> void:
	var mh := PlayerStats.get_stat("MaxHealth")
	var sh := PlayerStats.get_stat("Shield")
	var oh := PlayerStats.get_stat("Overheal")
	var rg := PlayerStats.get_stat("HealthRegen")
	if mh != _last_stats.get("MaxHealth") or sh != _last_stats.get("Shield") or oh != _last_stats.get("Overheal"):
		update_max_values()
	if rg != _last_stats.get("HealthRegen"):
		update_regen_values(rg)
	_remember_stats()


func _remember_stats() -> void:
	_last_stats = {"MaxHealth": PlayerStats.get_stat("MaxHealth"), "Shield": PlayerStats.get_stat("Shield"),
		"Overheal": PlayerStats.get_stat("Overheal"), "HealthRegen": PlayerStats.get_stat("HealthRegen")}


## PlayerHealth.OnEnemyDamaged: lifesteal = floor(L) + 1 met kans (L − floor(L)), alleen als HP/overheal niet vol. [B]
## (Bloodmark-uitzondering: Events.enemy_damaged draagt geen damageEffect.) [O]
func _on_enemy_damaged(_id: int, _amount: float, _crit: bool) -> void:
	if not (hp < max_hp or overheal < max_overheal):
		return
	var ls := PlayerStats.get_stat("Lifesteal")
	if ls <= 0.0:
		return
	var n := int(floorf(ls))
	if randf() < ls - float(n):
		n += 1
	_lifesteal_heal += n


# --- bewaren tussen stages ---

func _run_key() -> int:
	return Run.inventory.get_instance_id() if Run.inventory else -1


func _save() -> void:
	if not Run.in_run:
		_saved.clear()
		return
	_saved = {"run": _run_key(), "stage": Run.stage_index, "hp": hp, "shield": shield, "overheal": overheal,
		"healing_value": _healing_value, "healing_time": _healing_time, "left_over_heal": _left_over_heal,
		"shield_recharge_at_time": shield_recharge_at_time, "damage_cooldown": damage_cooldown, "dead": _dead}


func _restore() -> void:
	if _saved.is_empty() or Run.stage_index <= 0 or int(_saved.get("run", -2)) != _run_key():
		return
	if bool(_saved.get("dead", false)):
		return
	hp = clampi(int(_saved["hp"]), 1, max_hp)
	shield = minf(float(_saved["shield"]), max_shield)
	overheal = float(_saved["overheal"])
	_healing_value = float(_saved["healing_value"])
	_healing_time = float(_saved["healing_time"])
	_left_over_heal = float(_saved["left_over_heal"])
	shield_recharge_at_time = float(_saved["shield_recharge_at_time"])
	damage_cooldown = float(_saved["damage_cooldown"])
