extends RefCounted
## Items met vaste stats en eenvoudige eigen regels (CI/Item*.c; formules uit doc 8 §2.2, a = aantal stacks).


## Lineair: modifier = a × getal-per-stack [B] (Battery, Clover, ...).
class Linear:
	extends ItemBase
	var lines: Array = []       # [[stat, soort, per stack], ...]

	func on_amount_changed() -> void:
		for l in lines:
			set_stat(l[0], l[1], float(l[2]) * amount)

	func desc_values() -> Dictionary:
		var d := {}
		for i in lines.size():
			d["value%d" % (i + 1)] = StatText.value_string(lines[i][0], lines[i][1], lines[i][2])
			d["stat%d" % (i + 1)] = StatText.stat_name(lines[i][0])
		return d


class Battery:          # AttackSpeed Flat 0,08 a [B] ItemBattery
	extends Linear
	func _init() -> void: lines = [["AttackSpeed", "Flat", 0.08]]
	func desc_values() -> Dictionary: return {"value1": "+8%", "stat1": StatText.stat_name("AttackSpeed")}

class Clover:           # Luck Flat 0,1 a [B]
	extends Linear
	func _init() -> void: lines = [["Luck", "Flat", 0.1]]

class ForbiddenJuice:   # CritChance Flat 0,1 a [B]
	extends Linear
	func _init() -> void: lines = [["CritChance", "Flat", 0.1]]

class GymSauce:         # DamageMultiplier Flat 0,1 a [B]
	extends Linear
	func _init() -> void: lines = [["DamageMultiplier", "Flat", 0.1]]
	func desc_values() -> Dictionary: return {"value1": "+10%", "stat1": StatText.stat_name("DamageMultiplier")}

class Medkit:           # HealthRegen Flat 45 a (HP per minuut) [B]
	extends Linear
	func _init() -> void: lines = [["HealthRegen", "Flat", 45.0]]

class Oats:             # MaxHealth Flat 25 a [B]
	extends Linear
	func _init() -> void: lines = [["MaxHealth", "Flat", 25.0]]

class OldMask:          # EliteSpawnIncrease Flat 0,15 a [B]
	extends Linear
	func _init() -> void: lines = [["EliteSpawnIncrease", "Flat", 0.15]]
	func desc_values() -> Dictionary: return {"value1": "+15%", "stat1": StatText.stat_name("EliteSpawnIncrease")}

class Skuleg:           # Difficulty Flat 0,07 a [B]
	extends Linear
	func _init() -> void: lines = [["Difficulty", "Flat", 0.07]]

class SlipperyRing:     # Evasion Flat 0,15 a (ruw) [B]
	extends Linear
	func _init() -> void: lines = [["Evasion", "Flat", 0.15]]

class TimeBracelet:     # XpIncreaseMultiplier Flat 0,08 a [B]
	extends Linear
	func _init() -> void: lines = [["XpIncreaseMultiplier", "Flat", 0.08]]
	func desc_values() -> Dictionary: return {"value1": "+8%", "stat1": StatText.stat_name("XpIncreaseMultiplier")}

class TurboSocks:       # MoveSpeedMultiplier Addition 0,15 a [B]
	extends Linear
	func _init() -> void: lines = [["MoveSpeedMultiplier", "Addition", 0.15]]

class Backpack:         # Projectiles Flat a [B]
	extends Linear
	func _init() -> void: lines = [["Projectiles", "Flat", 1.0]]

class Beer:             # DamageMultiplier Addition 0,2 a; MaxHealth Addition −0,05 a [B]
	extends Linear
	func _init() -> void: lines = [["DamageMultiplier", "Addition", 0.2], ["MaxHealth", "Addition", -0.05]]

class LeechingCrystal:  # MaxHealth Flat 50 a; HealthRegen Addition −0,5 a [B]
	extends Linear
	func _init() -> void: lines = [["MaxHealth", "Flat", 50.0], ["HealthRegen", "Addition", -0.5]]

class Chonkplate:       # Overheal Flat 0,75 a; Lifesteal Flat 0,2 a [B]
	extends Linear
	func _init() -> void: lines = [["Overheal", "Flat", 0.75], ["Lifesteal", "Flat", 0.2]]
	func desc_values() -> Dictionary:
		return {"stat1": StatText.stat_name("MaxHealth"), "stat2": StatText.stat_name("Overheal"), "value1": "75%",
			"value2": "20%", "stat3": StatText.stat_name("Lifesteal")}


## Feathers: JumpHeight Addition 0,15 a; ExtraJumps Flat a [B]. De duw van 2,2 a bij elke sprong is speler-kant:
## de speler kan jump_boost() lezen.
class Feathers:
	extends Linear
	func _init() -> void: lines = [["JumpHeight", "Addition", 0.15], ["ExtraJumps", "Flat", 1.0]]
	func jump_boost() -> float: return 2.2 * amount
	func desc_values() -> Dictionary: return {"stat1": StatText.stat_name("ExtraJumps")}


## Spiky Shield: Armor Flat 0,1 a; elke 1 s, als de ruwe Armor veranderd is: Thorns Flat 200 × a × ruwe Armor [B].
class SpikyShield:
	extends ItemBase
	var _next := 0.0
	var _last := -1.0
	## OnInitOrAmountChanged: Armor, en de volgende Thorns-update pas over 1,0 s (lastStoredArmor blijft staan) [B]/[M]
	func on_amount_changed() -> void:
		set_stat("Armor", "Flat", 0.1 * amount)
		_next = now() + 1.0
	func tick() -> void:
		if now() < _next:
			return
		_next = now() + 1.0
		var raw := PlayerStats.get_raw("Armor")
		if raw != _last:
			_last = raw
			set_stat("Thorns", "Flat", 200.0 * amount * raw)
	func desc_values() -> Dictionary:
		return {"value1": "+2", "stat1": StatText.stat_name("Thorns"), "value2": "1%", "stat2": StatText.stat_name("Armor"), "value3": "+10%"}


## Beefy Ring: MaxHealth Flat 10 a; DamageMultiplier Addition 0,002 × a × round(maxHP + overheal), hoogstens 1×/s [B].
class BeefyRing:
	extends ItemBase
	var _next := 0.0
	var _hp := -1
	func on_amount_changed() -> void:
		set_stat("MaxHealth", "Flat", 10.0 * amount)
		_hp = -1
	func tick() -> void:
		if now() < _next:
			return
		_next = now() + 1.0
		var p := player()
		if p == null or not ("health" in p) or p.health == null:
			return
		var mo: Variant = p.health.get("max_overheal")
		var hp := int(roundf(float(p.health.get("max_hp")) + (float(mo) if mo != null else 0.0)))
		if hp != _hp:
			_hp = hp
			set_stat("DamageMultiplier", "Addition", 0.002 * amount * hp)
	func desc_values() -> Dictionary:
		return {"value1": "+20%", "stat1": StatText.stat_name("DamageMultiplier"), "value2": "100", "stat2": StatText.stat_name("MaxHealth")}


## Items zonder eigen haken: andere klassen lezen ze (doc 8 §2.4) [B].
class Anvil:            # WeaponData.GetUpgradeOffer: +1 regel per Anvil
	extends ItemBase
class OverpoweredLamp:  # ItemInventory.PostDamage: 1 + a rondes
	extends ItemBase
class Pot:              # max wapenlevel: zie PlayerInventory.extra_levels_for
	extends ItemBase
	func desc_values() -> Dictionary: return {"value1": "10", "value2": "2", "value3": "9"}
class WizardsHat:       # max tomelevel
	extends ItemBase
	func desc_values() -> Dictionary: return {"value1": "10", "value2": "2", "value3": "9"}
class ZaWarudo:         # PlayerHealth.Damage: onder 1 HP -> TimeFreeze 15 s, 1 stack weg, HP vol [B] doc 8
	extends ItemBase
	const FREEZE_TIME := 15.0     # [B] ItemZaWarudo cctor
	func attach_player(p: Node) -> void:
		var h: Node = p.health if "health" in p else null
		if h and "death_savers" in h:
			h.death_savers.append(_save)
	func _save(_dc: Dictionary) -> bool:
		if amount <= 0:
			return false
		var h := health()
		if h and h.has_method("add_status"):
			h.add_status("TimeFreeze", FREEZE_TIME)
		Run.inventory.remove_item("ZaWarudo")
		if Events.meter_probe.has_connections():
			Events.meter_probe.emit("zawarudo", {"rest": Run.inventory.item_inventory.get_amount("ZaWarudo")})
		return true
class NoEffect:         # Golden Ring, Golden key, Crypt key (ItemNoImplementation)
	extends ItemBase


## Key: kans Hyp(0,1 a; 1; 1) op een gratis kist (gerold bij het sluiten van het kistscherm) [B].
class Key:
	extends ItemBase
	func chance() -> float: return Rarity.hyp(0.1 * amount, 1.0, 1.0)
	func desc_values() -> Dictionary: return {"value1": "+10%"}

## Echo Shard: kans 0,12 a op 1 extra XP-shard van 1 XP per kill (max 1) [B] (gelezen door de pickups).
class EchoShard:
	extends ItemBase
	func chance() -> float: return 0.12 * amount
	func desc_values() -> Dictionary: return {"value1": "+12%"}

## Golden Glove: kans 0,15 a op +1 goud per kill; boven 100 %: het hele deel gegarandeerd [B] (gelezen door de pickups).
class GoldenGlove:
	extends ItemBase
	func extra_gold() -> int:
		var c := 0.15 * amount
		var n := int(floorf(c))
		if randf() < c - n:
			n += 1
		return n
	func desc_values() -> Dictionary: return {"value1": "+15%"}

## Pumpkin: pot-beloning × (1 + 0,18 a) [B]. De extra potten (8 a klein, 2 a groot) zijn map-kant (RandomObjectPlacer).
class Pumpkin:
	extends ItemBase
	func desc_values() -> Dictionary: return {"value": "8", "value2": "18%"}

## Wrench: Charge-shrine laadtijd 5 × (1 − 0,04 a) (min 0,2 s), beloning × (1 + 0,075 a) [B] (gelezen door de shrine).
class Wrench:
	extends ItemBase
	func desc_values() -> Dictionary: return {"charge_shrine": Data.text("Game_Interactables/CHARGE_SHRINE_NAME", "Charge Shrine"), "value1": "4", "value2": "7.5%"}

## Beacon: een geladen Charge shrine wordt een genezende zone (straal 8 + 2a, a × 2,5 % max HP per 0,5 s) [B].
class Beacon:
	extends ItemBase
	func desc_values() -> Dictionary: return {"charge_shrine": Data.text("Game_Interactables/CHARGE_SHRINE_NAME", "Charge Shrine"), "value": "2"}


## Credit Card (Red): bij elke kist +0,025 × a op een blijvende DamageMultiplier Addition (moving stat) [B].
class CreditCardRed:
	extends ItemBase
	func init() -> void:
		Run.inventory.chest_opened.connect(_on_chest)
	func cleanup() -> void:
		if Run.inventory and Run.inventory.chest_opened.is_connected(_on_chest):
			Run.inventory.chest_opened.disconnect(_on_chest)
	func _on_chest() -> void:
		Run.inventory.moving_stat_add("CreditCardRed", "DamageMultiplier", "Addition", 0.025 * amount)
	func desc_values() -> Dictionary: return {"stat1": StatText.stat_name("DamageMultiplier"), "value1": "+2.5%"}

## Credit Card (Green): bij elke kist +0,02 × a Luck (blijvend); ChestPriceMultiplier Flat 0,1 a [B].
class CreditCardGreen:
	extends ItemBase
	func init() -> void:
		Run.inventory.chest_opened.connect(_on_chest)
	func cleanup() -> void:
		if Run.inventory and Run.inventory.chest_opened.is_connected(_on_chest):
			Run.inventory.chest_opened.disconnect(_on_chest)
	func on_amount_changed() -> void:
		set_stat("ChestPriceMultiplier", "Flat", 0.1 * amount)
	func _on_chest() -> void:
		Run.inventory.moving_stat_add("CreditCardGreen", "Luck", "Flat", 0.02 * amount)
	func desc_values() -> Dictionary:
		return {"stat1": StatText.stat_name("Luck"), "value1": "+2%", "stat2": StatText.stat_name("ChestPriceMultiplier"), "value2": "+10%"}


## Demonic Blood: per kill stacks + 1 tot 200 a; hoogstens 1×/s MaxHealth Flat stacks × 0,5 [B].
class DemonicBlood:
	extends ItemBase
	var stacks := 0
	var _next := 0.0
	var _shown := -1
	func init() -> void:
		Events.enemy_died.connect(_on_died)
	func cleanup() -> void:
		if Events.enemy_died.is_connected(_on_died):
			Events.enemy_died.disconnect(_on_died)
	func _on_died(_id: int, _p: Vector3, _n: String, _f: int) -> void:
		stacks = mini(stacks + 1, 200 * amount)
	func tick() -> void:
		if now() >= _next and stacks != _shown:
			_next = now() + 1.0
			_shown = stacks
			set_stat("MaxHealth", "Flat", stacks * 0.5)
	func desc_values() -> Dictionary: return {"stat1": StatText.stat_name("MaxHealth"), "value1": "+0.5", "value2": "200"}

## Demonic Soul: per kill stacks + a tot 1000 a; hoogstens 1×/s DamageMultiplier Addition stacks × 0,001 [B].
class DemonicSoul:
	extends ItemBase
	var stacks := 0
	var _next := 0.0
	var _shown := -1
	func init() -> void:
		Events.enemy_died.connect(_on_died)
	func cleanup() -> void:
		if Events.enemy_died.is_connected(_on_died):
			Events.enemy_died.disconnect(_on_died)
	func _on_died(_id: int, _p: Vector3, _n: String, _f: int) -> void:
		stacks = mini(stacks + amount, 1000 * amount)
	func tick() -> void:
		if now() >= _next and stacks != _shown:
			_next = now() + 1.0
			_shown = stacks
			set_stat("DamageMultiplier", "Addition", stacks * 0.001)
	func desc_values() -> Dictionary: return {"stat1": StatText.stat_name("DamageMultiplier"), "value1": "+0.1%", "value2": "100%"}


## Stilstaan: ankerpunt springt mee als de speler > 1,75 m weg is; na 0,6 s binnen 1,75 m telt hij als stil [B] ItemIdleJuice/ItemCampfire.
class StandStill:
	extends ItemBase
	var anchor := Vector3.INF
	var still_at := 0.0
	var is_still := false
	func update_still() -> bool:
		var p := player()
		if p == null:
			return false
		var pos: Vector3 = p.global_position
		if anchor == Vector3.INF or pos.distance_to(anchor) > 1.75:
			anchor = pos
			still_at = now() + 0.6
			if is_still:
				is_still = false
				on_moved()
			return false
		if not is_still and now() >= still_at:
			is_still = true
			on_still()
		return is_still
	func on_still() -> void:
		pass
	func on_moved() -> void:
		pass


## Idle Juice: na 0,6 s stil elke 1,0 s +0,04 tot 1,0 × a (Flat DamageMultiplier); bewegen zet hem op 0 [B].
class IdleJuice:
	extends StandStill
	var bonus := 0.0
	var _next := 0.0
	func tick() -> void:
		if update_still() and now() >= _next:
			_next = now() + 1.0
			var b := minf(bonus + 0.04, 1.0 * amount)
			if b != bonus:
				bonus = b
				set_stat("DamageMultiplier", "Flat", bonus)
	func on_still() -> void:
		_next = now() + 1.0
	func on_moved() -> void:
		bonus = 0.0
		set_stat("DamageMultiplier", "Flat", 0.0)
	func desc_values() -> Dictionary: return {"value1": "+100%"}


## Campfire: na 0,6 s stil een kampvuur en HealthRegen Flat 1100 × a; weglopen zet het op 0 [B].
## Plek (CreateCamp): RaycastUtility.RayToGround(4 m voor het model van de speler, 5 m omlaag, laag Ground); mist de
## straal, dan de beginplek zelf [B] RayToGround. De 4 m: [M] scenario losse_foutjes (origineel: kampvuur op 4,00 m in
## de kijkrichting van het model; Ghidra toont die optelling niet). [A] beginhoogte van de straal: het midden van de
## speler (de hoogte van PlayerRenderer is niet gemeten). Het kampvuur zelf: campfire_fx.gd (Campfire.c).
class Campfire:
	extends StandStill
	const CAMPFIRE_FX := preload("res://scripts/progression/items/campfire_fx.gd")
	const DIST := 4.0           # [M]
	const RAY := 5.0            # [B] RayToGround(..., 5)
	var fire: Node = null       # campfire_fx.gd: één kampvuur per item, steeds opnieuw gebruikt
	var camp_active := false    # isCampActive
	func tick() -> void:
		update_still()
	func on_amount_changed() -> void:
		if camp_active:
			set_stat("HealthRegen", "Flat", 1100.0 * amount)
	func on_still() -> void:
		var p := player() as Node3D
		if p == null or Run.stage == null:
			return
		camp_active = true
		if not is_instance_valid(fire):
			fire = CAMPFIRE_FX.make(Run.stage)
		if fire:
			fire.start_fire(_camp_pos(p))
		set_stat("HealthRegen", "Flat", 1100.0 * amount)
	func _camp_pos(p: Node3D) -> Vector3:
		var r: Node3D = p.renderer if "renderer" in p and p.renderer != null else p
		var from: Vector3 = p.global_position + UnityConv.forward(r.global_basis).normalized() * DIST
		var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * RAY, 1 << 8)
		var hit := p.get_world_3d().direct_space_state.intersect_ray(q)
		return hit["position"] if not hit.is_empty() else from
	func on_moved() -> void:
		if not camp_active:
			return
		camp_active = false
		if is_instance_valid(fire):
			fire.end_fire()
		set_stat("HealthRegen", "Flat", 0.0)
	func cleanup() -> void:
		camp_active = false
		if is_instance_valid(fire):
			fire.end_fire()


## Golden Sneakers: elke 0,5 s afgelegde afstand × 0,05 (a + 1) goud; het hele deel wordt uitbetaald [B].
class GoldenSneakers:
	extends ItemBase
	var _next := 0.0
	var _last := Vector3.INF
	var _acc := 0.0
	func tick() -> void:
		if now() < _next:
			return
		_next = now() + 0.5
		var p := player()
		if p == null:
			return
		var pos: Vector3 = p.global_position
		if _last != Vector3.INF:
			_acc += pos.distance_to(_last) * 0.05 * (amount + 1)
			if _acc >= 1.0:
				var g := floorf(_acc)
				_acc -= g
				Run.inventory.change_gold(g)
		_last = pos


## Gamer Goggles: hoogstens 1×/s; r = (hp + overheal)/(max + overheal); r < 0,5: DamageMultiplier Addition 2 (0,5 − r) a [B].
class GamerGoggles:
	extends ItemBase
	var _next := 0.0
	var _v := 0.0
	func tick() -> void:
		if now() < _next:
			return
		_next = now() + 1.0
		var p := player()
		if p == null or not ("health" in p) or p.health == null:
			return
		var h: Node = p.health
		var o: Variant = h.get("overheal")
		var ov := float(o) if o != null else 0.0
		var r := (float(h.get("hp")) + ov) / maxf(float(h.get("max_hp")) + ov, 1.0)
		var v := 0.0 if r >= 0.5 else 2.0 * (0.5 - r) * amount
		if absf(v - _v) >= 0.02 or (v == 0.0 and _v != 0.0):
			_v = v
			set_stat("DamageMultiplier", "Addition", v)
	func desc_values() -> Dictionary: return {"stat1": StatText.stat_name("DamageMultiplier")}


## Turbo Skates: elke 0,25 s x = clamp(v/10 − 1; 0; 0,4 a); AttackSpeed Flat a × x (max 0,4 a²) [B] ItemRollerblades.
class Rollerblades:
	extends ItemBase
	var _next := 0.0
	func tick() -> void:
		if now() < _next:
			return
		_next = now() + 0.25
		var p := player()
		var v := 0.0
		if p and "velocity" in p:
			var vel: Vector3 = p.velocity
			v = Vector2(vel.x, vel.z).length()
		# elke 0,25 s opnieuw doorgeven kostte een nieuwe berekening van alle stats ook als de waarde gelijk bleef (H2)
		set_stat_if_changed("AttackSpeed", "Flat", amount * clampf(v / 10.0 - 1.0, 0.0, 0.4 * amount))
	func desc_values() -> Dictionary: return {"stat1": StatText.stat_name("AttackSpeed"), "value1": "40%"}


## Scarf: DamageMultiplier Addition 0,5 a zolang de speler niet op de grond staat [B].
class Scarf:
	extends ItemBase
	var _air := false
	func tick() -> void:
		var p := player()
		var air: bool = p != null and p.has_method("is_grounded") and not p.is_grounded()
		if air != _air:
			_air = air
			set_stat("DamageMultiplier", "Addition", 0.5 * amount if air else 0.0)
	func on_amount_changed() -> void:
		set_stat("DamageMultiplier", "Addition", 0.5 * amount if _air else 0.0)
	func desc_values() -> Dictionary: return {"value1": "+50%", "stat1": StatText.stat_name("DamageMultiplier")}


## Gas Mask: elke 1 s n = vergiftigde vijanden; Overheal Flat min(0,005 n; 0,25 a), Armor Flat min(0,005 n; 0,4 a);
## alleen bijgewerkt als n verandert [B]. [A] n telt alleen vergiftigingen van onze kant (Combat).
class Gasmask:
	extends ItemBase
	var _next := 0.0
	var _n := -1
	func tick() -> void:
		if now() < _next:
			return
		_next = now() + 1.0
		var n := Combat.poisoned_count()
		if n != _n:
			_n = n
			set_stat("Overheal", "Flat", minf(0.005 * n, 0.25 * amount))
			set_stat("Armor", "Flat", minf(0.005 * n, 0.4 * amount))
	func desc_values() -> Dictionary: return {"stat1": StatText.stat_name("Armor"), "stat2": StatText.stat_name("Overheal")}


## Holy Book: MaxHealth +100 a, HealthRegen +50 a, Overheal +0,25 a; geheelde HP wordt opgeteld en elke 1,5 s krijgt
## elke vijand binnen (5 + a) × Size m 0,5 × baseDmg × geheelde HP (proc 0,5) [B].
class HolyBook:
	extends ItemBase
	var healed := 0.0
	var _next := 0.0
	func init() -> void:
		Events.player_healed.connect(_on_heal)
	func cleanup() -> void:
		if Events.player_healed.is_connected(_on_heal):
			Events.player_healed.disconnect(_on_heal)
	func on_amount_changed() -> void:
		set_stat("MaxHealth", "Flat", 100.0 * amount)
		set_stat("HealthRegen", "Flat", 50.0 * amount)
		set_stat("Overheal", "Flat", 0.25 * amount)
	func _on_heal(v: float) -> void:
		healed += maxf(v, 0.0)
	func tick() -> void:
		if now() < _next:
			return
		_next = now() + 1.5
		if healed <= 0.0:
			return
		var p := player()
		if p:
			var r := (5.0 + amount) * PlayerStats.get_stat("SizeMultiplier")
			var dmg: float = 0.5 * Run.inventory.base_damage() * healed
			for e in Combat.enemies_in_radius(p.global_position, r):
				Combat.damage_other(e, dmg, "HolyBook", 0.5)
			CombatFx.ring(p.global_position, r, Color(1, 0.95, 0.5))
		healed = 0.0
	func desc_values() -> Dictionary:
		return {"value1": "+100", "stat1": StatText.stat_name("MaxHealth"), "value2": "+50", "stat2": StatText.stat_name("HealthRegen")}
