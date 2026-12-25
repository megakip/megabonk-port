extends RefCounted
## Items met een voor-aanval-effect (PreAttack) of een treffer-effect (ProcOnHitEffects); doc 8 §2.2.
## dc = schade-container van de treffer (WeaponUtility), dc["damage"] = de schade van de treffer, dc["proc"] = procCoefficient.
## ItemUtility.TryProc(proc, kans) = randf() < proc × kans [B].


## Max aantal effecten per physics-tick (Slutty Cannon 4, Big Bonk 4 splashes, Spicy Meatball 50, ...).
class TickLimited:
	extends ItemBase
	var _tick := -1
	var _count := 0
	func take(limit: int) -> bool:
		if MyTime.tick != _tick:
			_tick = MyTime.tick
			_count = 0
		if _count >= limit:
			return false
		_count += 1
		return true


# ------------------------------------------------------------------ PreAttack
## Boss Buster: tegen elites en bazen AddAdditive(0,15 a) [B].
class BossBuster:
	extends ItemBase
	func has_pre_attack() -> bool: return true
	func pre_attack(dc: Dictionary, comp: Dictionary) -> void:
		var id := int(dc.get("enemy_id", -1))
		if id >= 0 and (Combat.is_elite(id) or Combat.is_boss(id)):
			comp["add"] += 0.15 * amount
			comp["has"] = true
	func desc_values() -> Dictionary: return {"value1": "+15%"}

## Tactical Glasses: als HP-ratio >= 0,9 (vóór de treffer) AddAdditive(0,2 a) [B].
class TacticalGlasses:
	extends ItemBase
	func has_pre_attack() -> bool: return true
	func pre_attack(dc: Dictionary, comp: Dictionary) -> void:
		var id := int(dc.get("enemy_id", -1))
		var em := enemies()
		if id >= 0 and em and float(em.get_hp(id)) >= 0.9 * float(em.get_max_hp(id)):
			comp["add"] += 0.2 * amount
			comp["has"] = true
	func desc_values() -> Dictionary: return {"value1": "+20%"}

## Brass Knuckles: als de vijand binnen 8 + 2a m van de speler is AddFlat(0,25 a) (basisvak) [B].
class BrassKnuckles:
	extends ItemBase
	func has_pre_attack() -> bool: return true
	func pre_attack(dc: Dictionary, comp: Dictionary) -> void:
		var id := int(dc.get("enemy_id", -1))
		var p := player()
		if id >= 0 and p and Combat.enemy_pos(id).distance_to(p.global_position) <= 8.0 + 2.0 * amount:
			comp["flat"] += 0.25 * amount
			comp["has"] = true
	func desc_values() -> Dictionary: return {"value1": "+25%"}

## Giant Fork: CritChance Flat 0,15 a; bij een crit kans 0,14 a × proc op een megacrit: AddMultiplier(4,0 + 0,15 (a − 1)) [B].
class GiantFork:
	extends ItemBase
	func has_pre_attack() -> bool: return true
	func on_amount_changed() -> void:
		set_stat("CritChance", "Flat", 0.15 * amount)
	func pre_attack(dc: Dictionary, comp: Dictionary) -> void:
		if dc.get("is_crit", false) and randf() < 0.14 * amount * float(dc.get("proc", 1.0)):
			comp["mult"] *= 4.0 if amount == 1 else 4.0 + 0.15 * (amount - 1)
			comp["has"] = true
			dc["damage_effect"] = 2
	func desc_values() -> Dictionary:
		return {"value1": "14", "value2": "+15%", "stat2": StatText.stat_name("CritChance"), "value3": "15"}

## Joe's Dagger: 1 % kans (vast), hoogstens elke 0,3 s: de treffer wordt een execute; elke execute op een niet-baas
## +0,01 a op een opgetelde DamageMultiplier Addition (elke 1,0 s bijgewerkt) [B]. Bij andere bronnen alleen Thorns.
class JoesDagger:
	extends ItemBase
	var _ready_at := 0.0
	var total := 0.0
	var _next := 0.0
	var _shown := -1.0
	func has_pre_attack() -> bool: return true
	func pre_attack(dc: Dictionary, _comp: Dictionary) -> void:
		if not dc.has("weapon") and dc.get("source", "") != "Thorns":
			return
		if now() < _ready_at or randf() >= 0.01:
			return
		_ready_at = now() + 0.3
		dc["is_execute"] = true
		var id := int(dc.get("enemy_id", -1))
		if id >= 0 and not Combat.is_boss(id):
			total += 0.01 * amount
	func tick() -> void:
		if now() >= _next and total != _shown:
			_next = now() + 1.0
			_shown = total
			set_stat("DamageMultiplier", "Addition", total)
	func desc_values() -> Dictionary:
		return {"value1": "1%", "execute": "Execute", "stat1": StatText.stat_name("DamageMultiplier"), "value2": "+1%"}

## Phantom Shroud: Evasion Flat 0,05 a; bij ontwijken stacks + 1 (max 4a), duur min(6; 3 + 0,5 (a−1)) s;
## MoveSpeed Addition 0,5 + 0,15 (a−1); DamageMultiplier Addition 0,5 × stacks; AttackSpeed Addition 0,25 × stacks;
## de eerstvolgende schade-container × (2 + 0,5 (a−1)) [B].
class PhantomShroud:
	extends ItemBase
	var stacks := 0
	var until := 0.0
	var armed := false
	func init() -> void:
		Events.player_evaded.connect(_on_evade)
	func cleanup() -> void:
		if Events.player_evaded.is_connected(_on_evade):
			Events.player_evaded.disconnect(_on_evade)
	func on_amount_changed() -> void:
		set_stat("Evasion", "Flat", 0.05 * amount)
	func has_pre_attack() -> bool: return true
	func _on_evade() -> void:
		stacks = mini(stacks + 1, 4 * amount)
		until = now() + minf(6.0, 3.0 + 0.5 * (amount - 1))
		armed = true
		_apply()
	func _apply() -> void:
		set_stat("MoveSpeedMultiplier", "Addition", (0.5 + 0.15 * (amount - 1)) if stacks > 0 else 0.0)
		set_stat("DamageMultiplier", "Addition", 0.5 * stacks)
		set_stat("AttackSpeed", "Addition", 0.25 * stacks)
	func tick() -> void:
		if stacks > 0 and now() >= until:
			stacks = 0
			_apply()
	func pre_attack(_dc: Dictionary, comp: Dictionary) -> void:
		if armed:
			armed = false
			comp["mult"] *= 2.0 + 0.5 * (amount - 1)
			comp["has"] = true
	func desc_values() -> Dictionary:
		return {"value1": "2x", "stat1": StatText.stat_name("AttackSpeed"), "stat2": StatText.stat_name("MoveSpeedMultiplier")}

## Demonic Blade: CritChance Flat +0,01 (vast); bij een crit en als je kunt helen: c = 0,25 a × proc;
## genezing floor(c) + 1 met kans frac(c) [B] (Enemy.A_Damage; hier na elke eigen treffer).
class DemonBlade:
	extends ItemBase
	func on_amount_changed() -> void:
		set_stat("CritChance", "Flat", 0.01)
	func wants_damage_dealt() -> bool: return true
	func on_damage_dealt(dc: Dictionary, _dealt: float) -> void:
		if not dc.get("is_crit", false):
			return
		var p := player()
		if p == null or not ("health" in p) or p.health == null:
			return
		if float(p.health.get("hp")) >= float(p.health.get("max_hp")):
			return
		var c := 0.25 * amount * float(dc.get("proc", 1.0))
		var h := floorf(c)
		if randf() < c - h:
			h += 1.0
		if h > 0.0:
			p.health.heal(h)
	func desc_values() -> Dictionary: return {"value1": "+25%"}


# ------------------------------------------------------------------ treffer-effecten (alfabetisch op EItem-naam)
## Moldy Cheese: totale kans 0,4 a; floor gegarandeerde stacks + 1 met kans frac × proc; Poison 5 s [B].
class MoldyCheese:
	extends ItemBase
	func has_on_hit() -> bool: return true
	func proc_on_hit(dc: Dictionary) -> void:
		var c := 0.4 * amount
		var n := int(floorf(c))
		if try_proc(dc, c - n):
			n += 1
		if n > 0:
			Combat.apply_poison(int(dc["enemy_id"]), n, 5.0)
			Progress.track.on_moldy_cheese_proc()      # procsSinceLastTick + 1 -> moldyCheeseProcs [B]
	func desc_values() -> Dictionary: return {"value1": "+40%"}

## Ice Crystal: kans Hyp(0,075 a; 1; 0,75) × proc op Freeze clamp(2,5 + 0,1 a; 0; 6) s [B].
class IceCrystal:
	extends ItemBase
	func has_on_hit() -> bool: return true
	func proc_on_hit(dc: Dictionary) -> void:
		if try_proc(dc, Rarity.hyp(0.075 * amount, 1.0, 0.75)):
			Combat.apply_debuff(int(dc["enemy_id"]), "Freeze", {"duration": clampf(2.5 + 0.1 * amount, 0.0, 6.0)})
	func desc_values() -> Dictionary: return {"value1": "7.5%"}

## Spicy Meatball: kans 25 % × proc (max 50 per tick); straal clamp(Size × (a + 3); 1; 8) rond de geraakte vijand;
## elke vijand 0,65 × de schade van de treffer, neutraal [B]. [A] proc 0 voor de explosie.
class SpicyMeatball:
	extends TickLimited
	var radius := 4.0
	func has_on_hit() -> bool: return true
	func on_amount_changed() -> void:
		radius = clampf(PlayerStats.get_stat("SizeMultiplier") * (amount + 3), 1.0, 8.0)
	func proc_on_hit(dc: Dictionary) -> void:
		if not try_proc(dc, 0.25) or not take(50):
			return
		var c := hit_pos(dc)
		for e in Combat.enemies_in_radius(c, radius):
			Combat.damage_raw(e, 0.65 * float(dc["damage"]), "SpicyMeatball", 0.0)
		CombatFx.explosion(c, radius, Color(1, 0.45, 0.1))
	func desc_values() -> Dictionary: return {"value1": "25%", "value2": "65%", "stat1": StatText.stat_name("DamageMultiplier")}

## Big Bonk: kans 0,02 + 0,015 (a−1) × proc: één extra treffer (20 + 10 (a−1)) × schade (proc 0, bron "Bonker");
## splash: elke vijand binnen min(6 + a; 10) m krijgt 1 × de treffer-schade en 1,25 × terugslag (max 4 per tick) [B].
class Bonker:
	extends TickLimited
	func has_on_hit() -> bool: return true
	func proc_on_hit(dc: Dictionary) -> void:
		if not try_proc(dc, 0.02 + 0.015 * (amount - 1)):
			return
		var id := int(dc["enemy_id"])
		var d := float(dc["damage"])
		var c := hit_pos(dc)
		var bonk := {"damage": d * (20.0 + 10.0 * (amount - 1)), "source": "Bonker", "flags": 0, "knockback": 0.0,
			"direction": Vector3.ZERO, "crit_tier": 0, "element": "Neutral", "attacker_id": -1, "is_crit": false, "proc": 0.0, "damage_effect": 2}
		Combat.deal(id, bonk)
		if take(4):
			var kb := float(dc.get("knockback", 0.0)) * 1.25
			for e in Combat.enemies_in_radius(c, minf(6.0 + amount, 10.0)):
				var splash := {"damage": d, "source": "Bonker", "flags": 0, "knockback": kb, "direction": Combat.enemy_pos(e) - c,
					"crit_tier": 0, "element": "Neutral", "attacker_id": -1, "is_crit": false, "proc": 0.0}
				Combat.deal(e, splash)
			CombatFx.explosion(c, minf(6.0 + amount, 10.0), Color(1, 0.9, 0.3))
	func desc_values() -> Dictionary: return {"value1": "2%", "value2": "20x", "stat1": StatText.stat_name("DamageMultiplier")}

## Dragonfire: kans Hyp(0,15 a; 1; 0,5) × proc op een vuurveld (straal clamp(6 × Size; 1; 12), duur clamp(2 × Duration; 1; 3) s,
## tikt elke 0,4 s met een krimpende hitbox en gebundelde klappen zoals Flamewalker, schade max(treffer; 1), Fire, proc 0);
## aparte roll bij een Fire-treffer: Burn 3 s [B] (fire_field.gd).
class Dragonfire:
	extends ItemBase
	func has_on_hit() -> bool: return true
	func proc_on_hit(dc: Dictionary) -> void:
		var ch := Rarity.hyp(0.15 * amount, 1.0, 0.5)
		# eerst de Burn-worp (bij een Fire-treffer), dan het veld [B] ItemDragonfire.ProcOnHitEffects
		if dc.get("element", "") == "Fire" and try_proc(dc, ch):
			Combat.apply_debuff(int(dc["enemy_id"]), "Burn", {"duration": 3.0})
		if try_proc(dc, ch):
			var r := clampf(6.0 * PlayerStats.get_stat("SizeMultiplier"), 1.0, 12.0)
			var dur := clampf(2.0 * PlayerStats.get_stat("DurationMultiplier"), 1.0, 3.0)
			# midden van de vijand + 0,5 × XZ(Random.insideUnitSphere), dan naar de grond [B] ItemDragonfire
			var u := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1))
			while u.length_squared() > 1.0:
				u = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1))
			FireField.spawn(hit_pos(dc) + Vector3(u.x, 0.0, u.z) * 0.5, r, dur, maxf(float(dc["damage"]), 1.0), "Dragonfire")
	func desc_values() -> Dictionary: return {"value1": "15%"}

## Ice Cube: kans Hyp(0,2 a; 1; 0,5) × proc op een extra ijstreffer 0,4 a × schade (Ice, proc 0), daarna vriesroll
## Hyp(0,4 a; 1; 0,6) zonder proc; een Ice-treffer: vriesroll × proc. Freeze 3 s [B].
class IceCube:
	extends ItemBase
	func has_on_hit() -> bool: return true
	func proc_on_hit(dc: Dictionary) -> void:
		var id := int(dc["enemy_id"])
		var fr := Rarity.hyp(0.4 * amount, 1.0, 0.6)
		if try_proc(dc, Rarity.hyp(0.2 * amount, 1.0, 0.5)):
			Combat.damage_raw(id, 0.4 * amount * float(dc["damage"]), "IceCube", 0.0, "Ice")
			if randf() < fr:
				Combat.apply_debuff(id, "Freeze", {"duration": 3.0})
				Progress.track.on_icecube_freeze()     # ItemIceCube.A_FreezeEnemy [B]
		if dc.get("element", "") == "Ice" and try_proc(dc, fr):
			Combat.apply_debuff(id, "Freeze", {"duration": 3.0})
			Progress.track.on_icecube_freeze()
	func desc_values() -> Dictionary: return {"value1": "20%"}

## Lightning Orb: kans Hyp(0,25 a; 0,9; 0,6) × proc: een willekeurige vijand binnen 40 m van de speler krijgt
## 0,4 a × schade (Lightning) en dezelfde stun-roll zonder proc; een Lightning-treffer: stun-roll × proc op de geraakte vijand [B].
class LightningOrb:
	extends ItemBase
	func has_on_hit() -> bool: return true
	func proc_on_hit(dc: Dictionary) -> void:
		var ch := Rarity.hyp(0.25 * amount, 0.9, 0.6)
		var p := player()
		if p and try_proc(dc, ch):
			var near := Combat.enemies_in_radius(p.global_position, 40.0)
			if not near.is_empty():
				var t := near[randi() % near.size()]
				var tp := Combat.enemy_pos(t)
				Combat.damage_raw(t, 0.4 * amount * float(dc["damage"]), "LightningOrb", 0.0, "Lightning")
				CombatFx.lightning(tp + Vector3.UP * 14.0, tp)
				if randf() < ch:
					Combat.apply_debuff(t, "Stun", {"duration": 3.0})
		if dc.get("element", "") == "Lightning" and try_proc(dc, ch):
			Combat.apply_debuff(int(dc["enemy_id"]), "Stun", {"duration": 3.0})
	func desc_values() -> Dictionary: return {"value1": "25%"}


## Gedeelde wachttijd voor de handschoenen (alleen de eerste ronde, doc 8 Overpowered Lamp).
class Glove:
	extends ItemBase
	var ready_at := 0.0
	func has_on_hit() -> bool: return true
	func ready(dc: Dictionary) -> bool:
		return int(dc.get("round", 0)) == 0 and now() >= ready_at

## Thunder Mitts: wachttijd 10 s, alleen als de geraakte vijand nog leeft: alle vijanden binnen 8 m krijgen 3 a × baseDmg
## (neutraal) en Stun 3 s [B]. [A] proc 0.
class GloveLightning:
	extends Glove
	func proc_on_hit(dc: Dictionary) -> void:
		var id := int(dc["enemy_id"])
		if not ready(dc) or not Combat.alive(id):
			return
		ready_at = now() + 10.0
		var c := hit_pos(dc)
		for e in Combat.enemies_in_radius(c, 8.0):
			Combat.damage_other(e, 3.0 * amount * Run.inventory.base_damage(), "GloveLightning", 0.0)
			Combat.apply_debuff(e, "Stun", {"duration": 3.0})
		CombatFx.lightning(c + Vector3.UP * 14.0, c)
	func desc_values() -> Dictionary: return {"time_seconds": "10s"}

## Moldy Gloves: wachttijd 8,5 s: alle vijanden binnen 15 m: 1,5 a × baseDmg en Poison 10 stacks 5 s [B].
class GlovePoison:
	extends Glove
	func proc_on_hit(dc: Dictionary) -> void:
		if not ready(dc):
			return
		ready_at = now() + 8.5
		var c := hit_pos(dc)
		for e in Combat.enemies_in_radius(c, 15.0):
			Combat.damage_other(e, 1.5 * amount * Run.inventory.base_damage(), "GlovePoison", 0.0)
			Combat.apply_poison(e, 10, 5.0)
		CombatFx.explosion(c, 15.0, Color(0.4, 0.9, 0.2, 0.5))

## Slurp Gloves: wachttijd 9 s: vijanden binnen 10 m: 3,15 a × baseDmg (kan crit) en a Bloodmark-stacks (5 s);
## genezing round(7,5 % max HP) per geraakte vijand [B].
class GloveBlood:
	extends Glove
	func proc_on_hit(dc: Dictionary) -> void:
		if not ready(dc):
			return
		ready_at = now() + 9.0
		var c := hit_pos(dc)
		var p := player()
		var hits := 0
		for e in Combat.enemies_in_radius(c, 10.0):
			Combat.damage_other(e, 3.15 * amount * Run.inventory.base_damage(), "GloveBlood", 0.0)
			Combat.apply_debuff(e, "Bloodmark", {"stacks": amount, "duration": 5.0})
			hits += 1
		if p and "health" in p and p.health and hits > 0:
			p.health.heal(roundf(0.075 * float(p.health.get("max_hp"))) * hits)
		CombatFx.explosion(c, 10.0, Color(0.8, 0.05, 0.1, 0.5))
	func desc_values() -> Dictionary: return {"value": "7.5%", "time_seconds": "9s"}

## Cursed Grabbies: Difficulty Flat 0,1 a; MaxHealth Multiplication 0,8^a [A]; kans Hyp(0,05 a; 0,5; 0,8) × proc:
## vijanden binnen 4 m van de geraakte vijand krijgen 0,85 a × baseDmg (één crit-roll voor allen; max 250 per tick) [B].
class GloveCurse:
	extends TickLimited
	func has_on_hit() -> bool: return true
	func on_amount_changed() -> void:
		set_stat("Difficulty", "Flat", 0.1 * amount)
		set_stat("MaxHealth", "Multiplication", pow(0.8, amount))
	func proc_on_hit(dc: Dictionary) -> void:
		if not try_proc(dc, Rarity.hyp(0.05 * amount, 0.5, 0.8)) or not take(250):
			return
		var c := hit_pos(dc)
		var proto := WeaponUtility.other_damage_container(0.85 * amount * Run.inventory.base_damage(), "GloveCurse", 0.0, "Neutral", -1)
		for e in Combat.enemies_in_radius(c, 4.0):
			var d := proto.duplicate()
			Combat.deal(e, d)
		CombatFx.explosion(c, 4.0, Color(0.5, 0.1, 0.7, 0.5))
	func desc_values() -> Dictionary:
		return {"value1": "+10%", "stat1": StatText.stat_name("Difficulty"), "value2": "0.8x", "stat2": StatText.stat_name("MaxHealth"), "chance": "5%"}

## Power Gloves: kans Hyp(0,08 a; 1; 0,5) × proc; wachttijd clamp(3,2 − 0,2 a; 0,2; 1,5) s (alleen bij een proc met doelen);
## straal 10 + 5a; schade 1,25 a × baseDmg; terugslag 9999 (begrensd op het maximum) [B].
class GlovePower:
	extends ItemBase
	var ready_at := 0.0
	func has_on_hit() -> bool: return true
	func proc_on_hit(dc: Dictionary) -> void:
		if now() < ready_at or not try_proc(dc, Rarity.hyp(0.08 * amount, 1.0, 0.5)):
			return
		var c := hit_pos(dc)
		var r := 10.0 + 5.0 * amount
		var near := Combat.enemies_in_radius(c, r)
		if near.is_empty():
			return
		ready_at = now() + clampf(3.2 - 0.2 * amount, 0.2, 1.5)
		for e in near:
			var d := WeaponUtility.other_damage_container(1.25 * amount * Run.inventory.base_damage(), "GlovePower", 0.0, "Neutral", e)
			d["knockback"] = 9999.0
			d["direction"] = (Combat.enemy_pos(e) - c) * Vector3(1, 0, 1)
			Combat.deal(e, d)
		CombatFx.explosion(c, r, Color(1, 0.8, 0.3, 0.5))
	func desc_values() -> Dictionary: return {"chance": "8%"}

## Unstable Transfusion: totale kans 0,35 a, twee keer gerold (poort, dan de rest): Bloodmark 5 s [B].
class UnstableTransfusion:
	extends ItemBase
	var per_stack := 0.35
	func has_on_hit() -> bool: return true
	func proc_on_hit(dc: Dictionary) -> void:
		var c := per_stack * amount
		if not try_proc(dc, c):
			return
		var n := int(floorf(c))
		# tweede worp ook × procCoefficient: TryProc(proc, kans − vloer) [B] ItemUnstableTransfusion.ProcOnHitEffects
		if try_proc(dc, c - n):
			n += 1
		if n > 0:
			Combat.apply_debuff(int(dc["enemy_id"]), "Bloodmark", {"stacks": n, "duration": 5.0})
	func desc_values() -> Dictionary: return {"value1": "+35%", "bloodmark": "Bloodmark"}

## Bloody Cleaver: treffer zoals Unstable Transfusion met 0,5 a [B]. Het lifesteal-deel (A_LifestealProc) is speler-kant.
class BloodyCleaver:
	extends UnstableTransfusion
	func _init() -> void:
		per_stack = 0.5
	func desc_values() -> Dictionary: return {"stat1": StatText.stat_name("Lifesteal"), "value1": "50%", "bloodmark": "Bloodmark"}

## Snek: elke treffer Poison 4 a stacks (5 s); kans 0,05 a × proc op een burst: (0,5 + 0,4 a) × schade en het resterende
## vergif in één klap [B] (de klap van het resterende vergif vraagt de vijand-kant: debuff "PoisonBurst").
class Snek:
	extends ItemBase
	func has_on_hit() -> bool: return true
	func proc_on_hit(dc: Dictionary) -> void:
		var id := int(dc["enemy_id"])
		var had := Combat.is_poisoned(id)
		Combat.apply_poison(id, 4 * amount, 5.0)
		if had and try_proc(dc, 0.05 * amount):
			Combat.damage_raw(id, (0.5 + 0.4 * amount) * float(dc["damage"]), "Snek", 0.0)
			Combat.extra("burst_poison", [id])
	func desc_values() -> Dictionary: return {"value1": "+4", "value2": "5%"}

## Grandma's Secret Tonic: CritChance Flat +0,02 (vast); bij een crit 50 % × proc (max 100 per tick): vijanden binnen
## clamp(Size × (a + 3); 1; 8) m krijgen 0,5 × (schade na pantser en elite); gebundeld in LateFixedUpdate, proc 0, geen crit [B].
class GrandmasSecretTonic:
	extends TickLimited
	var _queued: Array = []
	func has_on_hit() -> bool: return true
	func on_amount_changed() -> void:
		set_stat("CritChance", "Flat", 0.02)
	func proc_on_hit(dc: Dictionary) -> void:
		if dc.get("is_crit", false) and try_proc(dc, 0.5) and take(100):
			_queued.append([hit_pos(dc), 0.5 * float(dc.get("hit_damage", dc["damage"]))])
	func late_fixed_update() -> void:
		if _queued.is_empty():
			return
		var r := clampf(PlayerStats.get_stat("SizeMultiplier") * (amount + 3), 1.0, 8.0)
		for q in _queued:
			for e in Combat.enemies_in_radius(q[0], r):
				Combat.damage_raw(e, q[1], "GrandmasSecretTonic", 0.0)
			CombatFx.explosion(q[0], r, Color(0.9, 0.5, 1.0, 0.5))
		_queued.clear()
	func desc_values() -> Dictionary: return {"value1": "50%", "value2": "50%"}

## Slutty Cannon: kans min(0,6; Hyp(0,2 a; 1; 0,5)) × proc bij elke treffer (max 4 per tick): een raket met
## (1 + 0,4 a) × schade, proc 0, 3 s, snelheid 0,45 × ProjectileSpeed per tick, zoekt elke 0,5 s een vijand binnen 30 m [B].
## De raket raakt één vijand (Rocket.HitEnemy: de eerste collider); de ontploffing is alleen beeld [B]/[M] (MbMeter 'items').
class SluttyCannon:
	extends TickLimited
	func has_on_hit() -> bool: return true
	func proc_on_hit(dc: Dictionary) -> void:
		if not try_proc(dc, minf(0.6, Rarity.hyp(0.2 * amount, 1.0, 0.5))) or not take(4):
			return
		var p := player()
		if p == null:
			return
		ItemProjectile.spawn({"position": p.global_position + Vector3.UP * 2.0, "damage": (1.0 + 0.4 * amount) * float(dc["damage"]),
			"raw": true, "proc": 0.0, "source": "SluttyCannon", "life": 3.0, "speed": 0.45 * PlayerStats.get_stat("ProjectileSpeedMultiplier"),
			"search": 30.0, "retarget": 0.5, "random_target": true, "color": Color(1, 0.4, 0.2), "fx_explode": 3.0})
	func desc_values() -> Dictionary: return {"value1": "20%"}

## Eagle Claw: +0,66 a additief tegen vijanden in de lucht (vliegende vijanden tellen altijd); treffer op een vijand op de grond:
## kans Hyp(0,08 a; 1; 0,5) × proc om hem omhoog te slaan (min(17,5 × KM; 20)) [B]. [A] "in de lucht" = EnemyData.isFlying.
class EagleClaw:
	extends ItemBase
	func has_pre_attack() -> bool: return true
	func has_on_hit() -> bool: return true
	static func flying(id: int) -> bool:
		var em: Node = Combat.enemies()
		if em == null:
			return false
		var d := Data.so("EnemyData", String(em.get_data_name(id)))
		return bool(d.get("isFlying", d.get("flying", false)))
	func pre_attack(dc: Dictionary, comp: Dictionary) -> void:
		var id := int(dc.get("enemy_id", -1))
		if id >= 0 and flying(id):
			comp["add"] += 0.66 * amount
			comp["has"] = true
	func proc_on_hit(dc: Dictionary) -> void:
		var id := int(dc["enemy_id"])
		if flying(id) or not try_proc(dc, Rarity.hyp(0.08 * amount, 1.0, 0.5)):
			return
		Combat.extra("knock_up", [id, 3.5 * PlayerStats.get_stat("KnockbackMultiplier")])
	func desc_values() -> Dictionary: return {"value1": "+66%", "stat1": StatText.stat_name("DamageMultiplier"), "value2": "8%"}

## Kevin: telt elke schade-gebeurtenis op een vijand (elke bron, ook je eigen vergif) [B][M]. CheckSelfDamage in de tick,
## alleen als hp > 1: per treffer floor(0,25 a) stompen + 1 met kans frac(0,25 a); alles samen één klap
## (DamagePlayerExternal: schade = totaal, hooguit hp − 1; bron "Kevin", BypassAll, schild genegeerd) [B] [M] doc 11 §9.
class Kevin:
	extends ItemBase
	var num_hits := 0
	func init() -> void:
		Events.enemy_damaged.connect(_on_damaged)
	func cleanup() -> void:
		if Events.enemy_damaged.is_connected(_on_damaged):
			Events.enemy_damaged.disconnect(_on_damaged)
	func _on_damaged(_id: int, _a: float, _c: bool) -> void:
		num_hits += 1
	func tick() -> void:
		if num_hits <= 0:
			return
		if Events.meter_probe.has_connections():
			Events.meter_probe.emit("kevin", {"n": num_hits})
		var p := player()
		var h: Node = p.health if p and "health" in p else null
		if h == null or float(h.get("hp")) <= 1.0:
			return                      # numHits blijft staan tot hp > 1 [B]
		var c := 0.25 * amount
		var whole := int(floorf(c))
		var total := 0
		for i in num_hits:
			total += whole + (1 if randf() < c - whole else 0)
		Progress.track.on_kevin_punches(num_hits)      # ItemKevin.A_PunchedByKevin [A] (aantal treffers)
		num_hits = 0
		if int(h.get("hp")) - total < 2:
			total = int(h.get("hp")) - 1
		if total >= 1:
			h.take_damage({"damage": float(total), "source": "Kevin", "flags": 5, "knockback": 0.0, "direction": Vector3.UP,
				"crit_tier": 0, "element": "Neutral", "attacker_id": -1, "is_crit": false, "ignore_shield": true})
	func desc_values() -> Dictionary: return {"value1": "25%"}
