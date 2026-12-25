extends Node
## Headless formule-test voor wapens en voortgang: controleert de getallen tegen de blauwdruk en print PASS/FAIL.
##   godot --headless --path . res://scenes/progression/formula_test.tscn
## Schrijft ook user://formula_test.txt.

var passed := 0
var failed := 0
var lines: PackedStringArray = []


func check(name: String, got: Variant, want: Variant, tol := 0.0) -> void:
	var ok := false
	if typeof(got) in [TYPE_FLOAT, TYPE_INT] and typeof(want) in [TYPE_FLOAT, TYPE_INT]:
		ok = absf(float(got) - float(want)) <= tol + 1e-9
	else:
		ok = got == want
	var s := "%s  %s: got %s, want %s" % ["PASS" if ok else "FAIL", name, str(got), str(want)]
	lines.append(s)
	print(s)
	if ok:
		passed += 1
	else:
		failed += 1


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	test_xp()
	test_chest_prices()
	test_rarity()
	test_cooldowns()
	test_tomes()
	test_misc()
	await test_inventory()
	var summary := "FORMULA TEST: %d passed, %d failed" % [passed, failed]
	print(summary)
	lines.append(summary)
	var f := FileAccess.open("user://formula_test.txt", FileAccess.WRITE)
	if f:
		f.store_string("\n".join(lines))
	get_tree().quit(1 if failed > 0 else 0)


func test_xp() -> void:
	# doc 3 §3.2 tabel (float32)
	var want := {1: 7, 2: 23, 3: 45, 4: 74, 5: 108, 10: 377, 15: 811, 20: 1415, 30: 3142, 40: 5576, 50: 8732, 75: 19841, 100: 35642, 150: 81658, 200: 147303}
	for lvl in want:
		check("XP tabel level %d" % lvl, XpUtility.level_to_xp(lvl), want[lvl])
	check("XpToLevel(6)", XpUtility.xp_to_level(6), 0)
	check("XpToLevel(7)", XpUtility.xp_to_level(7), 1)
	check("XpToLevel(35642)", XpUtility.xp_to_level(35642), 100)
	check("grootte level 1", XpUtility.level_size(1), 16)


func test_chest_prices() -> void:
	# doc 3 §5.2
	var want := {0: 30, 1: 72, 2: 115, 3: 159, 5: 256, 10: 569, 11: 952, 15: 2617, 20: 5301, 30: 24243, 41: 166087, 51: 962390}
	for n in want:
		check("kistprijs n=%d" % n, MoneyUtility.chest_price(n), want[n])
	var tools := [0, 5, 25, 50, 85, 140, 235, 410]
	for i in tools.size():
		check("gereedschapsprijs n=%d" % i, MoneyUtility.shop_tool_price(i), tools[i])


func test_rarity() -> void:
	# doc 1 §4.5 / doc 3 §4.3 (in procenten, 1 decimaal)
	var cases := {0.0: [75.1, 15.0, 7.5, 2.0, 0.4], 0.5: [67.1, 17.2, 11.0, 3.7, 1.0], 1.0: [60.2, 18.3, 14.0, 5.7, 1.8],
		2.0: [48.8, 19.0, 18.6, 9.7, 4.0], 5.0: [27.6, 16.4, 24.4, 19.4, 12.2]}
	for luck in cases:
		var w := Rarity.weights(Rarity.UPGRADE_WEIGHTS, luck)
		for i in 5:
			check("upgrade-kans Luck %s %s" % [luck, Rarity.UPGRADE_RARITIES[i]], snappedf(w[i] * 100.0, 0.1), cases[luck][i], 0.051)
	var items := Rarity.weights(Rarity.ITEM_WEIGHTS, 0.0)
	var iw := [75.7, 16.2, 6.5, 1.6]
	for i in 4:
		check("item-kans Luck 0 %s" % Rarity.ITEM_RARITIES[i], snappedf(items[i] * 100.0, 0.1), iw[i], 0.051)
	var sh := Rarity.weights(Rarity.SHADY_WEIGHTS, 0.0)
	var sw := [53.3, 26.7, 13.3, 6.7]
	for i in 4:
		check("Shady Guy-kans %s" % Rarity.ITEM_RARITIES[i], snappedf(sh[i] * 100.0, 0.1), sw[i], 0.051)
	# steekproef van de worp zelf
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345
	var counts := {}
	var n := 200000
	for k in n:
		var r := Rarity.roll_upgrade(0.0, rng)
		counts[r] = int(counts.get(r, 0)) + 1
	var exp := [75.1, 15.0, 7.5, 2.0, 0.4]
	for i in 5:
		check("worp Luck 0 %s (steekproef %d)" % [Rarity.UPGRADE_RARITIES[i], n], float(counts.get(Rarity.UPGRADE_RARITIES[i], 0)) * 100.0 / n, exp[i], 0.35)
	check("factor Common", Rarity.multiplier("Common"), 1.0)
	check("factor Uncommon", Rarity.multiplier("Uncommon"), 1.2)
	check("factor Legendary", Rarity.multiplier("Legendary"), 2.0)


func test_cooldowns() -> void:
	PlayerStats.reset()
	var fs := WeaponBase.from_id("FireStaff")
	check("Firestaff burstInterval (1 proj, AS 1)", WeaponUtility.burst_interval(fs, 1), 1.0, 1e-6)
	check("Firestaff wachttijd (1 proj, AS 1)", WeaponUtility.cooldown(fs), 1.5, 1e-6)
	check("Firestaff snelheid per tick", WeaponUtility.projectile_speed(fs), 0.5, 1e-6)
	check("Firestaff levensduur", WeaponUtility.duration(fs), 2.0, 1e-6)
	check("Firestaff bereik", WeaponUtility.weapon_range(fs), 40.0, 1e-6)
	PlayerStats.set_source("test", [{"stat": "AttackSpeed", "modifyType": "Flat", "modification": 1.0}])
	check("Firestaff wachttijd (AS 2)", WeaponUtility.cooldown(fs), 0.75, 1e-6)
	PlayerStats.set_source("test", [{"stat": "Projectiles", "modifyType": "Flat", "modification": 1.0}])
	check("Firestaff wachttijd (2 proj)", WeaponUtility.cooldown(fs), 1.5, 1e-6)
	check("Firestaff aantal (2 proj)", WeaponUtility.attack_quantity(fs), 2)
	PlayerStats.clear_source("test")
	var sw := WeaponBase.from_id("Sword")
	check("Sword wachttijd (doc 1 §4.3: 1,25 s)", WeaponUtility.cooldown(sw), 1.25, 1e-6)
	var rv := WeaponBase.from_id("Revolver")
	check("Revolver burstInterval (1,1/6)", WeaponUtility.burst_interval(rv, 6), 1.1 / 6.0, 1e-6)
	check("Revolver wachttijd", WeaponUtility.cooldown(rv), 1.4 + 1.1, 1e-5)
	check("Shotgun aantal altijd 2", WeaponUtility.attack_quantity(WeaponBase.from_id("Shotgun")), 2)
	# GetSize Firestaff (k = 0,15): Size 2 -> 2 × 0,15 − 0,15 + 1 = 1,15
	PlayerStats.set_source("test", [{"stat": "SizeMultiplier", "modifyType": "Flat", "modification": 1.0}])
	var k := 0.15
	check("Firestaff GetSize (Size 2)", WeaponUtility.size_multiplier(fs) * k - k + 1.0, 1.15, 1e-6)
	PlayerStats.clear_source("test")
	# upgrade-waarden (doc 1 §4.5 rekenvoorbeeld Sword, Rare)
	check("Sword Dmg F2 Rare", Rarity.value(2.0, "Rare"), 2.8, 1e-6)
	check("Sword Proj F1 Rare", Rarity.value(1.0, "Rare"), 1.4, 1e-6)
	check("Firestaff Size A0,16 Epic", Rarity.value(0.16, "Epic"), 0.26, 1e-6)
	# wapen-level-up
	fs.upgrade([{"stat": "DamageMultiplier", "modifyType": "Flat", "modification": 2.5}, {"stat": "ProjectileSpeedMultiplier", "modifyType": "Addition", "modification": 0.2}])
	check("Firestaff schade na +2,5", fs.stat("DamageMultiplier"), 12.5, 1e-6)
	check("Firestaff snelheid na +20%", fs.stat("ProjectileSpeedMultiplier"), 0.6, 1e-6)
	check("Firestaff level na upgrade", fs.level, 2)
	# crit (doc 1 §5.2)
	check("crit trap 1", WeaponUtility.crit_multiplier(1), 2.0)
	check("crit trap 2", WeaponUtility.crit_multiplier(2), 4.0)
	check("crit trap 3", WeaponUtility.crit_multiplier(3), 6.25)
	check("crit trap 4", WeaponUtility.crit_multiplier(4), 9.0)
	# schade-container zonder crit: 10 × DamageMultiplier
	PlayerStats.set_source("test", [{"stat": "CritChance", "modifyType": "Flat", "modification": -0.01}])
	var fs2 := WeaponBase.from_id("FireStaff")
	check("Firestaff schade (geen crit)", WeaponUtility.weapon_damage_container(fs2, -1, Vector3.FORWARD)["damage"], 10.0, 1e-6)
	PlayerStats.set_source("tome:Damage", [{"stat": "DamageMultiplier", "modifyType": "Multiplication", "modification": 1.08}])
	check("Firestaff schade met Damage Tome (×1,08)", WeaponUtility.weapon_damage_container(fs2, -1, Vector3.FORWARD)["damage"], 10.8, 1e-5)
	PlayerStats.reset()


func test_tomes() -> void:
	# doc 8 §3.2 (Common .. Legendary) en doc 3 §5.6 (eerste keuze = Common)
	var want := {
		"Cooldown": [0.08, 0.09, 0.11, 0.12, 0.15], "Cursed": [0.04, 0.04, 0.05, 0.06, 0.07],
		"Damage": [0.08, 0.10, 0.11, 0.13, 0.16], "Quantity": [1.0, 1.2, 1.4, 1.6, 2.0],
		"Armor": [0.12, 0.14, 0.17, 0.19, 0.24], "Luck": [0.08, 0.10, 0.11, 0.13, 0.16],
		"Precision": [0.07, 0.08, 0.10, 0.11, 0.14], "Xp": [0.07, 0.08, 0.10, 0.11, 0.14],
		"Health": [25.0, 30.0, 35.0, 40.0, 50.0], "Attraction": [0.75, 0.90, 1.05, 1.20, 1.50],
	}
	var ti := TomeInventory.new()
	for id in want:
		for i in 5:
			var m: Array = ti.offer_mods(id, Rarity.UPGRADE_RARITIES[i])
			check("tome %s %s" % [id, Rarity.UPGRADE_RARITIES[i]], float(m[0]["modification"]) if not m.is_empty() else -1.0, want[id][i], 1e-6)
	var raw: Array = ti.offer_mods("Cooldown", "New")
	check("tome Cooldown uit de wereld (New, ruw)", float(raw[0]["modification"]), 0.075, 1e-6)
	check("Balance Tome geeft niets", ti.offer_mods("Balance", "Common").size(), 0)


func test_misc() -> void:
	var pot := [10, 19, 27, 34, 40, 45, 49, 52, 54, 56]
	var inv_script: GDScript = load("res://scripts/progression/player_inventory.gd")
	for a in pot.size():
		check("Pot/Wizard's Hat extra levels a=%d" % (a + 1), inv_script.extra_levels_for(a + 1), pot[a])
	check("Key-kans a=1", Rarity.hyp(0.1, 1.0, 1.0), 0.0909, 0.0001)
	check("Dragonfire-kans a=1", Rarity.hyp(0.15, 1.0, 0.5), 0.2308, 0.0001)
	var stonks: GDScript = load("res://scripts/progression/passives/passives.gd")
	var sc = stonks.get_script_constant_map()["Stonks"]
	check("Stonks 5000 goud", sc.gold_damage(5000.0), 1.0, 1e-6)
	check("Stonks 10.000 goud", sc.gold_damage(10000.0), 2.0, 1e-6)
	check("stat-waarde Charge shrine Damage Legendary", StatOffers.stat_value("DamageMultiplier", "Legendary")["modification"], 0.24, 1e-6)
	check("stat-waarde MaxHealth Rare", StatOffers.stat_value("MaxHealth", "Rare")["modification"], 21.0, 1e-6)
	check("Chaos-lijst 27 stats", StatOffers.CHAOS_STATS.size(), 27)
	check("Charge-lijst 28 stats", StatOffers.CHARGE_STATS.size(), 28)
	check("Balance-lijst 25 stats", StatOffers.BALANCE_STATS.size(), 25)
	check("munten 47 goud", MoneyUtility.exchange(47), [20, 20, 5, 1, 1])
	check("gebouwde wapens", WeaponRegistry.implemented().size(), 30)
	check("gebouwde items", ItemRegistry.implemented().size(), 87)
	# elk gebouwd item moet aan te maken zijn
	var bad := 0
	for id in ItemRegistry.implemented():
		if ItemRegistry.create(id, null) == null:
			bad += 1
			print("  item zonder klasse: ", id)
	check("alle items aan te maken", bad, 0)
	var badp := 0
	for d in Data.all("PassiveData"):
		if stonks.create(d.get("ePassive", ""), d) == null:
			badp += 1
			print("  passive zonder klasse: ", d.get("ePassive"))
	check("alle 21 passives aan te maken", badp, 0)


func test_inventory() -> void:
	PlayerStats.reset()
	Run.character = "Fox"
	PlayerStats.set_source("character", Run.character_data().get("statModifiers", []))
	var inv: Node = (load("res://scripts/progression/player_inventory.gd") as GDScript).new()
	var old: Node = Run.inventory
	Run.inventory = inv
	add_child(inv)
	inv.start_run(Run.character_data())
	check("Fox start met de Firestaff", inv.weapons.size() == 1 and inv.weapons[0].id == "FireStaff", true)
	check("Fox passive RNG Blessing", inv.passive != null and inv.passive.id == "RngBlessing", true)
	check("Fox Luck bij start (0,15)", PlayerStats.get_stat("Luck"), 0.15, 1e-6)
	inv.add_xp(7.0)
	check("level na 7 XP", inv.level, 1)
	check("Fox Luck op level 1 (0,15 + 0,015)", PlayerStats.get_stat("Luck"), 0.165, 1e-6)
	check("level-up-scherm open", inv.encounters.is_open() and inv.encounters.current_kind() == "Levelup", true)
	var offers: Array = inv.encounters.current_payload().get("offers", [])
	check("3 keuzes", offers.size(), 3)
	# Een Damage-tome (DamageMultiplier) of Cooldown-tome (AttackSpeed) uit de keuze verandert de basis van de item-checks
	# hieronder (Battery, Beer, Damage Tome): keuze 0 gaf zo in ~1 op 10 runs rood. Kies de eerste keuze zonder die tomes.
	var pick := 0
	for i in offers.size():
		var o: Dictionary = offers[i]
		if not (str(o.get("kind", "")) == "tome" and str(o.get("id", "")) in ["Damage", "Cooldown"]):
			pick = i
			break
	inv.encounters.choose(pick)
	check("scherm dicht na keuze", inv.encounters.is_open(), false)
	check("spel weer verder na keuze", MyTime.paused, false)
	# leftover-XP: m = 1,5
	PlayerStats.set_source("test", [{"stat": "XpIncreaseMultiplier", "modifyType": "Flat", "modification": 0.5}])
	var x0: int = inv.xp
	inv.add_xp(1.0)
	inv.add_xp(1.0)
	check("XP met leftover (1 × 1,5 twee keer = 3)", inv.xp - x0, 3)
	PlayerStats.clear_source("test")
	# items
	inv.add_item("Battery")
	inv.add_item("Battery")
	check("Battery × 2 = AttackSpeed 1,16", PlayerStats.get_stat("AttackSpeed"), 1.16, 1e-6)
	inv.add_item("Beer")
	check("Beer: DamageMultiplier 1,2", PlayerStats.get_stat("DamageMultiplier"), 1.2, 1e-6)
	inv.tome_inventory.add_tome("Damage", inv.tome_inventory.offer_mods("Damage", "Common"))
	inv.tome_inventory.add_tome("Damage", inv.tome_inventory.offer_mods("Damage", "Common"))
	check("Damage Tome × 2 + Beer: 1,2 × 1,16", PlayerStats.get_stat("DamageMultiplier"), 1.2 * 1.16, 1e-6)
	# kist-item komt uit de gebouwde items
	var it := ChestHandler.roll_item()
	check("kist rolt een gebouwd item", ItemRegistry.is_implemented(it), true)
	# leeg scherm sluit
	inv.encounters.clear()
	MyTime.unpause()
	inv.queue_free()
	Run.inventory = old
	PlayerStats.reset()
	await get_tree().process_frame
