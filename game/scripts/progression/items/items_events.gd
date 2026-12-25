extends RefCounted
## Items die op gebeurtenissen reageren of een eigen ritme hebben (doc 8 §2.2, §2.5; a = aantal stacks).
## Events van de speler-kant: Events.player_damaged (A_TakeDamage), player_evaded (A_Evaded), player_healed (A_Heal),
## enemy_died (A_EnemyDied), interacted (DetectInteractables.A_Interacted).


## Hulp: met een signaal verbinden en weer los.
class EventItem:
	extends ItemBase
	var _links: Array = []
	func link(sig: Signal, cb: Callable) -> void:
		sig.connect(cb)
		_links.append([sig, cb])
	func cleanup() -> void:
		for l in _links:
			var sig: Signal = l[0]
			if is_instance_valid(sig.get_object()) and sig.is_connected(l[1]):
				sig.disconnect(l[1])
		_links.clear()


## Borgar: kill binnen 35 m van de speler: kans 0,02 + 0,01 (a − 1) op een Borgar (30 s, max 20 tegelijk);
## genezing max(2a + 8; 0,08 × (maxHP + overheal)) [B].
class Borgar:
	extends EventItem
	func init() -> void:
		link(Events.enemy_died, _on_died)
	func _on_died(_id: int, pos: Vector3, _n: String, _f: int) -> void:
		if pos.distance_to(Combat.player_pos()) > 35.0:
			return
		if randf() < 0.02 + 0.01 * (amount - 1):
			var pk: Node = Run.stage.pickups if Run.stage else null
			if pk and pk.has_method("spawn_borgar"):
				pk.spawn_borgar(pos, maxf(2.0 * amount + 8.0, 0.08 * _combined_max()))
	func _combined_max() -> float:
		var p := player()
		if p == null or not ("health" in p) or p.health == null:
			return 100.0
		var mo: Variant = p.health.get("max_overheal")
		return float(p.health.get("max_hp")) + (float(mo) if mo != null else 0.0)
	func desc_values() -> Dictionary: return {"value1": "+2%"}


## Cactus: bij schade 2a + 1 stekels (2 tot 50) in een cirkel; per richting een bolstraal (0,5) tot 15 m;
## elke geraakte vijand 5a + Thorns (proc 0,5, met DamageMultiplier en crit) [B].
## Beeld [B] ItemCactus.OnTakeDamage (r. 554-628): het effect uit cactusPool (CactusProjectile, plafond 10) op
## MyPlayer.position met de draaiing van PlayerRenderer, burst = clamp(numProjectiles, 3, 40); vol = geen beeld.
## De richtingen [B] (r. 666-678): AngleAxis(i x 360 / n, up) x forward van PlayerRenderer, dus vanaf de kijkrichting
## (eerst vanaf wereld +Z); gespiegeld naar Godot is dat een draaiing van -hoek om UP (zie UnityConv) [A].
## Eigen lijnen (CombatFx.lightning) alleen als het effect niet bestaat.
class Cactus:
	extends EventItem
	func init() -> void:
		link(Events.player_damaged, _on_damage)
	func _on_damage(amount_dmg: float, _src: String) -> void:
		if amount_dmg <= 0.0:
			return
		var n := clampi(2 * amount + 1, 2, 50)
		var pc := Combat.player_center()
		var em := enemies()
		if em == null:
			return
		var near: PackedInt32Array = em.query_sphere(pc, 15.0 + 3.0)
		var fwd := Combat.player_forward()
		var shown := UnityFx.has_fx("CactusProjectile")
		if shown:
			UnityFx.spawn("CactusProjectile", Transform3D(ProjectileBase.look_basis(fwd), pc), null, {"burst": clampi(n, 3, 40)})
		# Q1 (Switch-test 8, 25-10; zelfde uitkomst): midden en straal van elke vijand dichtbij één keer opzoeken in plaats van per
		# stekel opnieuw (n x dichtbij aanroepen; 424 µs per klap op de pc met 3 stacks in een kluit [M]). Tijdens deze lus verandert
		# de plek of straal van een levende vijand niet (die schrijft alleen de vijanden-tik); een vijand die in de lus doodgaat, krijgt
		# van damage_other niets meer (alive), wat zijn midden ook is.
		var nn := near.size()
		var cs := PackedVector3Array()
		cs.resize(nn)
		var rs := PackedFloat64Array()        # 64-bit: dezelfde som als 0.5 + float(...) in de vergelijking
		rs.resize(nn)
		var hit := PackedByteArray()
		hit.resize(nn)
		for k in nn:
			cs[k] = Combat.enemy_center(near[k])
			rs[k] = 0.5 + float(em.get_radius(near[k]))
		for i in n:
			var a := TAU * i / n
			var d := fwd.rotated(Vector3.UP, -a)
			if not shown:
				CombatFx.lightning(pc, pc + d * 15.0, Color(0.5, 0.9, 0.3), 0.12)
			for k in nn:
				if hit[k] != 0:
					continue
				var c := cs[k]
				var t := clampf((c - pc).dot(d), 0.0, 15.0)
				if (pc + d * t).distance_to(c) <= rs[k]:
					hit[k] = 1
					Combat.damage_other(near[k], 5.0 * amount + PlayerStats.get_stat("Thorns"), "Cactus", 0.5)
	func desc_values() -> Dictionary: return {"stat1": StatText.stat_name("Thorns")}


## Toxic Barrel: bij schade (0,25 s wachttijd) krijgt elke vijand binnen (a + 7) × Size m Poison 5a stacks, 5 s [B].
class ToxicBarrel:
	extends EventItem
	var ready_at := 0.0
	func init() -> void:
		link(Events.player_damaged, _on_damage)
	func _on_damage(amount_dmg: float, _src: String) -> void:
		if amount_dmg <= 0.0 or now() < ready_at:
			return
		ready_at = now() + 0.25
		var r := (amount + 7.0) * PlayerStats.get_stat("SizeMultiplier")
		var pc := Combat.player_center()
		for e in Combat.overlap(pc, r):
			Combat.apply_poison(e, 5 * amount, 5.0)
		CombatFx.explosion(pc, r, Color(0.4, 1.0, 0.2, 0.6), 0.4)


## Electric Plug: bij elke poging om je te raken (ook ontweken) tot 6 + 4 (a − 1) vijanden binnen 4 × Size + 12 m:
## 0,8 × baseDmg, proc 0,5, Lightning, terugslag 1,5 × KM [B]. [A] hier op player_damaged en player_evaded.
class ElectricPlug:
	extends EventItem
	func attach_player(p: Node) -> void:
		var h: Node = p.health if "health" in p else null
		if h and h.has_signal("damage_player_called"):
			link(h.damage_player_called, _zap)       # A_DamagePlayerCalled: ook bij ontweken en geblokte klappen [B]
	func _zap() -> void:
		if Events.meter_probe.has_connections():
			Events.meter_probe.emit("plug", {})
		var pc := Combat.player_center()
		var n := 6 + 4 * (amount - 1)
		var r := 4.0 * PlayerStats.get_stat("SizeMultiplier") + 12.0
		var count := 0
		for e in Combat.overlap(pc, r):
			if count >= n:
				break
			count += 1
			CombatFx.lightning(pc, Combat.enemy_center(e), Color(0.6, 0.85, 1.0), 0.12)
			Combat.damage_other(e, 0.8 * Run.inventory.base_damage(), "ElectricPlug", 0.5, "Lightning", 1.5)


## Golden Shield: bij schade goud (6 + min(20; floor(0,2 × level))) × a (min 1, alleen herberekend als a verandert);
## wachttijd 0,1 s; Kevin- en regen-schade × 0,1 goud en 0,2 s extra [B].
class GoldenShield:
	extends EventItem
	var per_hit := 1.0
	var ready_at := 0.0
	func init() -> void:
		link(Events.player_damaged, _on_damage)
	func on_amount_changed() -> void:
		per_hit = maxf(1.0, (6.0 + mini(20, floori(0.2 * Run.inventory.level))) * amount)
	func _on_damage(amount_dmg: float, src: String) -> void:
		if amount_dmg <= 0.0 or now() < ready_at:
			return
		var g := per_hit
		ready_at = now() + 0.1
		if src == "Kevin" or src == "HealthRegen":
			g *= 0.1
			ready_at += 0.2
		var pk: Node = Run.stage.pickups if Run.stage else null
		if pk and pk.has_method("spawn_gold"):
			pk.spawn_gold(Combat.player_center(), int(maxf(roundf(g), 1.0)))
		else:
			Run.inventory.change_gold(g)


## Coward's Cloak: MoveSpeed Flat 0,05 a; bij schade stacks = min(stacks + 1; 2) voor 2 + 0,5a s,
## MoveSpeed Multiplication 1 + 0,3 × stacks [B].
class CowardsCloak:
	extends EventItem
	var stacks := 0
	var reset_at := 0.0
	func init() -> void:
		link(Events.player_damaged, _on_damage)
	func on_amount_changed() -> void:
		set_stat("MoveSpeedMultiplier", "Flat", 0.05 * amount)
	func _on_damage(amount_dmg: float, _src: String) -> void:
		if amount_dmg <= 0.0:
			return
		stacks = mini(stacks + 1, 2)
		reset_at = now() + 2.0 + 0.5 * amount
		set_stat("MoveSpeedMultiplier", "Multiplication", 1.0 + 0.3 * stacks)
	func tick() -> void:
		if stacks > 0 and now() >= reset_at:
			stacks = 0
			set_stat("MoveSpeedMultiplier", "Multiplication", 1.0)
	func desc_values() -> Dictionary: return {"stat1": StatText.stat_name("MoveSpeedMultiplier"), "value1": "+5%"}


## Speed Boi: schade onder 50 % (HP + overheal): tijd × 0,3 voor clamp(2a + 8; 1; 15) echte s en DamageMultiplier × 2;
## daarna 10 s wachttijd op de spelklok [B].
class SpeedBoi:
	extends EventItem
	var ready_at := 0.0
	var real_until := 0
	func init() -> void:
		link(Events.player_damaged, _on_damage)
	func _on_damage(_a: float, _s: String) -> void:
		var p := player()
		if p == null or not ("health" in p) or p.health == null or now() < ready_at:
			return
		var o: Variant = p.health.get("overheal")
		var ov := float(o) if o != null else 0.0
		if (float(p.health.get("hp")) + ov) / maxf(float(p.health.get("max_hp")) + ov, 1.0) >= 0.5:
			return
		var dur := clampf(2.0 * amount + 8.0, 1.0, 15.0)
		MyTime.set_time_scale(0.3, dur)
		ready_at = now() + dur + 10.0
		real_until = Time.get_ticks_msec() + int(dur * 1000.0)
		set_stat("DamageMultiplier", "Multiplication", 2.0)
	func tick() -> void:
		if real_until > 0 and Time.get_ticks_msec() >= real_until:
			real_until = 0
			set_stat("DamageMultiplier", "Multiplication", 1.0)
	func desc_values() -> Dictionary: return {"value1": "50%", "stat1": StatText.stat_name("MaxHealth"), "value2": "2x"}


## Cursed Doll (tikt als eerste, priority −1): elke 1,0 s tot 5 nieuwe vijanden vervloekt (overal), tot 2a tegelijk;
## elke vervloekte krijgt per seconde 0,3 × maxHP (bazen 0,7 × baseDmg); proc 1,0, geen crit en geen DamageMultiplier [B].
class CursedDoll:
	extends EventItem
	var cursed: Array = []
	var next := 0.0
	func tick() -> void:
		if now() < next:
			return
		next = now() + 1.0
		var em := enemies()
		if em == null:
			return
		cursed = cursed.filter(func(e): return em.is_alive(e))
		var added := 0
		if cursed.size() < 2 * amount:
			var all: Variant = Combat.extra("ids_of_alive", [])
			if all == null:
				all = em.query_sphere(Combat.player_pos(), 5000.0)
			for e in all:
				if cursed.size() >= 2 * amount or added >= 5:
					break
				if e not in cursed:
					cursed.append(e)
					added += 1
		for e in cursed:
			var dmg: float = 0.7 * Run.inventory.base_damage() if Combat.is_boss(e) else 0.3 * float(em.get_max_hp(e))
			CombatFx.hit(Combat.enemy_center(e), Color(0.6, 0.1, 0.8), 1.5)
			Combat.damage_raw(e, dmg, "CursedDoll", 1.0)
	func desc_values() -> Dictionary: return {"value1": "30%"}


## Sucky Magnet: elke 15/a s trekt hij alle XP binnen 100 + 50a m naar je toe (alleen XP); de eerste keer meteen [B].
class SuckyMagnet:
	extends EventItem
	var next := 0.0
	func tick() -> void:
		if now() < next:
			return
		next = now() + 15.0 / amount
		var pk: Node = Run.stage.pickups if Run.stage else null
		if pk and pk.has_method("pull_xp"):
			pk.pull_xp(Combat.player_pos(), 100.0 + 50.0 * amount)


## Bob's Light: elke clamp(45 − 3a; 5; 45) s (eerste 2 s na elke stack-wijziging) een bol; straal ≈ 0,5 × clamp(50 + 10a; 50; 250)
## [A] (collider 0,5 × schaal); elke niet-baas erin sterft (HP + 1), bazen verliezen 4 % max HP [B].
class BobsLantern:
	extends EventItem
	var next := 0.0
	func on_amount_changed() -> void:
		next = now() + 2.0
	func tick() -> void:
		if now() < next:
			return
		next = now() + clampf(45.0 - 3.0 * amount, 5.0, 45.0)
		var r := 0.5 * clampf(50.0 + 10.0 * amount, 50.0, 250.0)
		var pc := Combat.player_center()
		var em := enemies()
		if em == null:
			return
		for e in Combat.overlap(pc, r):
			if Combat.is_boss(e):
				Combat.damage_raw(e, 0.04 * float(em.get_max_hp(e)), "BobsLantern", 0.0)
			else:
				Combat.kill(e, "BobsLantern")
		CombatFx.explosion(pc, r, Color(1.0, 0.95, 0.6, 0.6), 0.8)
	func desc_values() -> Dictionary: return {"value1": "45", "value2": "3", "value3": "10"}


## Energy Core: elke 4,0 s een salvo van 2a + 5 bollen over 1,5 s; elke bol 2 × baseDmg + 8, proc 1,0, bereik 70,
## weg na de eerste treffer, ±5 s [B].
class EnergyCore:
	extends EventItem
	var next := 0.0
	var left := 0
	var next_orb := 0.0
	func tick() -> void:
		if now() >= next:
			next = now() + 4.0
			left = 2 * amount + 5
		if left > 0 and now() >= next_orb:
			next_orb = now() + 1.5 / (2 * amount + 5)
			left -= 1
			ItemProjectile.spawn({"position": Combat.player_center() + Vector3.UP, "damage": 2.0 * Run.inventory.base_damage() + 8.0,
				"proc": 1.0, "source": "EnergyCore", "life": 5.0, "speed": 0.5, "search": 70.0, "retarget": 0.5,
				"color": Color(0.4, 0.95, 1.0), "size": 0.8})


## Soul Harvester: na het verdwijnen van een gedode vijand (±0,3 s) 2 zielen, elk (8 + level) × a × 1,75 − 9 schade,
## proc 0,85, levensduur 3,5 × Duration, zoekt binnen 25 m; max 100 tegelijk [B].
class SoulHarvester:
	extends EventItem
	func init() -> void:
		link(Events.enemy_died, _on_died)
	func _on_died(_id: int, pos: Vector3, _n: String, _f: int) -> void:
		var dmg: float = (8.0 + Run.inventory.level) * amount * 1.75 - 9.0
		var life := 3.5 * PlayerStats.get_stat("DurationMultiplier")
		var r := CombatFx.root()
		if r == null:
			return
		r.get_tree().create_timer(0.3, false).timeout.connect(func():
			for i in 2:
				ItemProjectile.spawn({"position": pos + Vector3.UP, "damage": maxf(dmg, 1.0), "proc": 0.85, "source": "SoulHarvester",
					"life": life, "speed": 0.4, "search": 25.0, "retarget": 0.5, "color": Color(0.5, 1.0, 0.8), "size": 0.7}, 100))


## Ghost: elk geslaagd gebruik van een interactable: 6a spoken, elk 2 × baseDmg (proc 1,0), levensduur 30 × Duration
## (× Duration nog eens in ItemProjectile.Set [A]), zoekt binnen 15 m; pool max 180 [B].
class Ghost:
	extends EventItem
	func init() -> void:
		link(Events.interacted, _on_interacted)
	func _on_interacted(_what: String) -> void:
		var d := PlayerStats.get_stat("DurationMultiplier")
		for i in 6 * amount:
			ItemProjectile.spawn({"position": Combat.player_center() + Vector3(randf_range(-2, 2), 1.5, randf_range(-2, 2)),
				"damage": 2.0 * Run.inventory.base_damage(), "proc": 1.0, "source": "Ghost", "life": 30.0 * d * d,
				"speed": 0.25, "search": 15.0, "retarget": 0.5, "color": Color(0.9, 0.95, 1.0), "size": 1.0}, 180)


## Bob (Dead): elke 14 m lopen (gemeten elke 0,05 s) a spoken, elk 1,5 × baseDmg, levensduur 10 × Duration [B].
class BobDead:
	extends EventItem
	var acc := 0.0
	var last := Vector3.INF
	var next := 0.0
	func tick() -> void:
		if now() < next:
			return
		next = now() + 0.05
		var p := Combat.player_pos()
		if last != Vector3.INF:
			acc += p.distance_to(last)
		last = p
		if acc >= 14.0:
			acc = 0.0
			for i in amount:
				ItemProjectile.spawn({"position": Combat.player_center() + Vector3.UP, "damage": 1.5 * Run.inventory.base_damage(),
					"proc": 1.0, "source": "BobDead", "life": 10.0 * PlayerStats.get_stat("DurationMultiplier"), "speed": 0.25,
					"search": 15.0, "retarget": 0.5, "color": Color(0.8, 0.85, 1.0), "size": 1.0}, 180)
	func desc_values() -> Dictionary: return {"value1": "14"}


## Shattered Knowledge: XP-shards beschadigen vijanden onderweg (schardwaarde × a × baseDmg, proc 0,5, elke 0,2 s per vijand)
## en deinzen sneller terug (−20 × (3a + 1)) [B]. Uitgevoerd door de pickups (scenes/progression/pickups.tscn).
class ShatteredWisdom:
	extends EventItem


## Quin's Mask: Thorns Flat 20a; treffers met bron Thorns, Cactus, Aegis of ElectricPlug: 50 % × proc kans op een explosie
## (straal clamp(Size × (a + 5); 1; 10)) van 0,5 × de treffer (proc 0) [B].
class QuinsMask:
	extends EventItem
	func has_on_hit() -> bool: return true
	func on_amount_changed() -> void:
		set_stat("Thorns", "Flat", 20.0 * amount)
	func proc_on_hit(dc: Dictionary) -> void:
		if not (String(dc.get("source", "")) in ["Thorns", "Cactus", "Aegis", "ElectricPlug"]):
			return
		if randf() >= 0.5 * float(dc.get("proc", 1.0)):
			return
		var c := Combat.enemy_pos(int(dc["enemy_id"]))
		var r := clampf(PlayerStats.get_stat("SizeMultiplier") * (amount + 5), 1.0, 10.0)
		for e in Combat.overlap(c, r):
			Combat.damage_raw(e, 0.5 * float(dc["damage"]), "QuinsMask", 0.0)
		CombatFx.explosion(c, r, Color(1, 0.3, 0.3, 0.6), 0.3)
	func desc_values() -> Dictionary: return {"value1": "50%"}


## Mirror: de reflectie zit in PlayerHealth.CheckStopDamage (speler-kant): die roept try_reflect(dc) aan.
## Kegel 60° en 10 × Size m naar de aanvaller: schade × (1 + 0,25a) × DamageMultiplier, terugslag 3 × KM;
## daarna 0,5 s onkwetsbaar en de klap wordt 0 (baas × 0,25); wachttijd max(4; 8 − a) s [B].
class Mirror:
	extends EventItem
	var ready_at := 0.0
	func attach_player(p: Node) -> void:
		var h: Node = p.health if "health" in p else null
		if h and "stop_damage_checks" in h:
			h.stop_damage_checks.append(_check_stop)
	## A_CheckStopDamage: alleen met een vijand als aanvaller; de klap wordt 0 (baas × 0,25), 0,5 s onkwetsbaar [B].
	func _check_stop(dc: Dictionary, _ignore_shield: bool) -> void:
		if amount <= 0 or not Combat.alive(int(dc.get("attacker_id", -1))):
			return
		if try_reflect(dc):
			dc["damage"] = float(dc["damage"]) * 0.25 if int(dc.get("flags", 0)) & 2 else 0.0
			var h := health()
			if h and h.has_method("add_status"):
				h.add_status("Invulnerability", 0.5)
	## canReflect: ItemMirror.Tick zet hem aan na de wachttijd (A_MirrorReady(true): Orientation/Mirror aan met geluid,
	## scripts/player/player_ready_fx.gd) [B]
	func is_ready() -> bool:
		return amount > 0 and now() >= ready_at

	func try_reflect(dc: Dictionary) -> bool:
		if now() < ready_at:
			return false
		ready_at = now() + maxf(4.0, 8.0 - amount)
		var pc := Combat.player_center()
		var att := int(dc.get("attacker_id", -1))
		if Events.meter_probe.has_connections():
			Events.meter_probe.emit("mirror", {"dmg": float(dc.get("damage", 0.0)), "att": att})
		var dir: Vector3 = (Combat.enemy_pos(att) - pc) if Combat.alive(att) else -Vector3(dc.get("direction", -Combat.player_forward()))
		dir.y = 0.0
		dir = dir.normalized() if dir.length_squared() > 1e-6 else Combat.player_forward()
		var r := 10.0 * PlayerStats.get_stat("SizeMultiplier")
		var dmg := float(dc.get("damage", 0.0)) * (1.0 + 0.25 * amount) * PlayerStats.get_stat("DamageMultiplier")
		for e in Combat.overlap(pc, r):
			var to := Combat.enemy_pos(e) - pc
			to.y = 0.0
			if rad_to_deg(dir.angle_to(to)) < 30.0:
				var d := {"damage": dmg, "source": "Mirror", "flags": 0, "knockback": 3.0 * PlayerStats.get_stat("KnockbackMultiplier"),
					"direction": to, "crit_tier": 0, "element": "Neutral", "attacker_id": -1, "is_crit": false, "proc": 1.0}
				Combat.deal(e, d)
		CombatFx.slash(pc, dir, r, Color(0.8, 0.95, 1.0, 0.8), 60.0, 0.25)
		# ReflectDamage: PopupText("REFLECT", aegisColor, spelerplek) [B]
		var p := player()
		if p is Node3D:
			Events.popup_text.emit("REFLECT", (p as Node3D).global_position, Color(1.0, 0.85, 0.3))   # = PlayerHealth.AEGIS_COLOR
		if Events.meter_probe.has_connections():
			Events.meter_probe.emit("mirror_ok", {"ok": 1})
		return true
