class_name ItemRegistry
## Welke items gebouwd zijn (ItemFactory.CreateItem). Kisten en andere aanbiedingen rollen alleen deze items.
## EItem -> [script, binnenklasse].

const STAT := "res://scripts/progression/items/items_stat.gd"
const HIT := "res://scripts/progression/items/items_onhit.gd"
const EVT := "res://scripts/progression/items/items_events.gd"

const ITEMS := {
	# --- vaste stats en eenvoudige regels (items_stat.gd)
	"Battery": [STAT, "Battery"], "Clover": [STAT, "Clover"], "ForbiddenJuice": [STAT, "ForbiddenJuice"],
	"GymSauce": [STAT, "GymSauce"], "Medkit": [STAT, "Medkit"], "Oats": [STAT, "Oats"], "OldMask": [STAT, "OldMask"],
	"Skuleg": [STAT, "Skuleg"], "SlipperyRing": [STAT, "SlipperyRing"], "TimeBracelet": [STAT, "TimeBracelet"],
	"TurboSocks": [STAT, "TurboSocks"], "Backpack": [STAT, "Backpack"], "Beer": [STAT, "Beer"],
	"LeechingCrystal": [STAT, "LeechingCrystal"], "Chonkplate": [STAT, "Chonkplate"], "Feathers": [STAT, "Feathers"],
	"SpikyShield": [STAT, "SpikyShield"], "BeefyRing": [STAT, "BeefyRing"], "Anvil": [STAT, "Anvil"],
	"OverpoweredLamp": [STAT, "OverpoweredLamp"], "Pot": [STAT, "Pot"], "WizardsHat": [STAT, "WizardsHat"],
	"Key": [STAT, "Key"], "EchoShard": [STAT, "EchoShard"], "GoldenGlove": [STAT, "GoldenGlove"],
	"Pumpkin": [STAT, "Pumpkin"], "Wrench": [STAT, "Wrench"], "Beacon": [STAT, "Beacon"],
	"CreditCardRed": [STAT, "CreditCardRed"], "CreditCardGreen": [STAT, "CreditCardGreen"],
	"DemonicBlood": [STAT, "DemonicBlood"], "DemonicSoul": [STAT, "DemonicSoul"], "IdleJuice": [STAT, "IdleJuice"],
	"Campfire": [STAT, "Campfire"], "GoldenSneakers": [STAT, "GoldenSneakers"], "GamerGoggles": [STAT, "GamerGoggles"],
	"Rollerblades": [STAT, "Rollerblades"], "Scarf": [STAT, "Scarf"], "Gasmask": [STAT, "Gasmask"],
	"HolyBook": [STAT, "HolyBook"], "ZaWarudo": [STAT, "ZaWarudo"], "GoldenRing": [STAT, "NoEffect"],
	"CageKey": [STAT, "NoEffect"], "CryptKey": [STAT, "NoEffect"],
	# --- voor-aanval en treffers (items_onhit.gd)
	"BossBuster": [HIT, "BossBuster"], "TacticalGlasses": [HIT, "TacticalGlasses"], "BrassKnuckles": [HIT, "BrassKnuckles"],
	"GiantFork": [HIT, "GiantFork"], "JoesDagger": [HIT, "JoesDagger"], "PhantomShroud": [HIT, "PhantomShroud"],
	"DemonBlade": [HIT, "DemonBlade"], "MoldyCheese": [HIT, "MoldyCheese"], "IceCrystal": [HIT, "IceCrystal"],
	"SpicyMeatball": [HIT, "SpicyMeatball"], "Bonker": [HIT, "Bonker"], "Dragonfire": [HIT, "Dragonfire"],
	"IceCube": [HIT, "IceCube"], "LightningOrb": [HIT, "LightningOrb"], "GloveLightning": [HIT, "GloveLightning"],
	"GlovePoison": [HIT, "GlovePoison"], "GloveBlood": [HIT, "GloveBlood"], "GloveCurse": [HIT, "GloveCurse"],
	"GlovePower": [HIT, "GlovePower"], "UnstableTransfusion": [HIT, "UnstableTransfusion"],
	"BloodyCleaver": [HIT, "BloodyCleaver"], "Snek": [HIT, "Snek"], "GrandmasSecretTonic": [HIT, "GrandmasSecretTonic"],
	"SluttyCannon": [HIT, "SluttyCannon"], "EagleClaw": [HIT, "EagleClaw"], "Kevin": [HIT, "Kevin"],
	# --- events en eigen ticks (items_events.gd)
	"Borgar": [EVT, "Borgar"], "Cactus": [EVT, "Cactus"], "ToxicBarrel": [EVT, "ToxicBarrel"],
	"ElectricPlug": [EVT, "ElectricPlug"], "GoldenShield": [EVT, "GoldenShield"], "CowardsCloak": [EVT, "CowardsCloak"],
	"SpeedBoi": [EVT, "SpeedBoi"], "CursedDoll": [EVT, "CursedDoll"], "SuckyMagnet": [EVT, "SuckyMagnet"],
	"BobsLantern": [EVT, "BobsLantern"], "EnergyCore": [EVT, "EnergyCore"], "SoulHarvester": [EVT, "SoulHarvester"],
	"Ghost": [EVT, "Ghost"], "BobDead": [EVT, "BobDead"], "ShatteredWisdom": [EVT, "ShatteredWisdom"],
	"QuinsMask": [EVT, "QuinsMask"], "Mirror": [EVT, "Mirror"],
}

static var _data_cache: Dictionary = {}


static func is_implemented(eitem: String) -> bool:
	return ITEMS.has(eitem)


static func implemented() -> PackedStringArray:
	return PackedStringArray(ITEMS.keys())


static func data_for(eitem: String) -> Dictionary:
	if _data_cache.is_empty():
		for d in Data.all("ItemData"):
			_data_cache[d.get("eItem", "")] = d
	return _data_cache.get(eitem, {})


static func create(eitem: String, inv: ItemInventory) -> ItemBase:
	var e: Array = ITEMS.get(eitem, [])
	if e.is_empty():
		return null
	var script: GDScript = load(e[0])
	var cls = script.get_script_constant_map().get(e[1])
	if cls == null:
		push_error("ItemRegistry: klasse %s ontbreekt in %s" % [e[1], e[0]])
		return null
	var it: ItemBase = cls.new()
	it.setup(eitem, data_for(eitem), inv)
	return it


## De item-pool per rang (RunUnlockables): inItemPool, gebouwd, niet gebanned, onder maxAmount en maxAmountPerRun [B] doc 8 §1.6.
static func pool(rarity: String) -> Array:
	var out: Array = []
	var inv: Node = Run.inventory
	for eitem in ITEMS:
		var d := data_for(eitem)
		if d.is_empty() or not d.get("inItemPool", true) or d.get("rarity", "") != rarity:
			continue
		# RunUnlockables.OnNewRunStarted / AddItemToPool: alleen beschikbare items (vrijgespeeld, gekocht, aan) [B];
		# de namaak rekent dit elke keer uit (het origineel bij de start van de run) [A]
		if not Progress.is_available(d):
			continue
		if inv:
			if inv.is_banished("item", eitem):
				continue
			var mx := int(d.get("maxAmount", 0))
			if mx > 0 and inv.item_inventory.get_amount(eitem) >= mx:
				continue
			var mpr := int(d.get("maxAmountPerRun", 0))
			if mpr > 0 and int(inv.item_inventory.pickups_per_run.get(eitem, 0)) >= mpr:
				continue
		out.append(eitem)
	return out


static func available_rarities() -> Array:
	var out: Array = []
	for r in Rarity.ITEM_RARITIES:
		if not pool(r).is_empty():
			out.append(r)
	return out


## Een item-aanbod (offer) voor de UI.
static func offer(eitem: String) -> Dictionary:
	var d := data_for(eitem)
	var it := create(eitem, null)
	var desc: String = it.description() if it else d.get("localizedDescription", "")
	return {"kind": "item", "id": eitem, "name": d.get("localizedName", eitem), "description": desc,
		"icon": Data.asset(d.get("icon", "")), "rarity": d.get("rarity", "Common"),
		"level": Run.inventory.item_inventory.get_amount(eitem) if Run.inventory else 0, "lines": [desc]}
