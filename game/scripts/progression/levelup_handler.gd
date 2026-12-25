class_name LevelupHandler
extends RefCounted
## Het level-up-scherm (LevelupScreen.c, UpgradePicker.c, InventoryUtility.GetRandomUpgrades, UpgradeButton.SetUpgrade;
## doc 3 §4.1-4.4, doc 1 §4.5). Een handler voor EncounterWindows (kind "Levelup").
## - 3 keuzes uit wapens + tomes; "nieuw" (niet in bezit, vrije plek) of "in bezit" (niet op max level).
## - k = min(3, nieuw + bezit); per plek: niets nieuws -> bezit; anders met kans p een bezit, anders nieuw,
##   p = 1/totaal als totaal < 4, anders 1/3 [B] InventoryUtility.GetRandomUpgrades.
## - Bezit: zeldzaamheid GetEncounterOfferRarity(Luck); nieuw: "New" (de tome-waarde wordt dan als Common afgerond).

const NUM_UPGRADES := 3          # [B] GetRandomUpgrades

var inv: Node = null
var offers: Array = []


func _init(p_inv: Node) -> void:
	inv = p_inv


func build_payload() -> Dictionary:
	offers = roll_offers()
	if offers.is_empty():
		return {}
	return payload()


func payload() -> Dictionary:
	return {"title": Data.text("Game_Ui/HEADER_LEVELUP", "Upgrade Offers"), "offers": offers,
		"can_skip": inv.skips > 0, "can_refresh": inv.refreshes > 0, "can_banish": inv.banishes > 0,
		"refreshes": inv.refreshes, "skips": inv.skips, "banishes": inv.banishes,
		"refresh_price": MoneyUtility.shop_tool_price(inv.refreshes_used),
		"skip_price": MoneyUtility.shop_tool_price(inv.skips_used),
		"banish_price": MoneyUtility.shop_tool_price(inv.banishes_used)}


## Kandidaten: [{kind, id}] nieuw en in bezit.
func candidates() -> Dictionary:
	var new_list: Array = []
	var owned: Array = []
	var free_weapon: bool = inv.weapons.size() < inv.weapon_slots()
	var free_tome: bool = inv.tome_inventory.tomes.size() < inv.tome_slots()
	for wid in WeaponRegistry.implemented():
		var w: WeaponBase = inv.get_weapon(wid)
		if w:
			if w.level < w.max_level():
				owned.append({"kind": "weapon", "id": wid})
		elif free_weapon and not inv.is_banished("weapon", wid) and _weapon_enabled(wid) 				and Progress.is_available(WeaponBase.data_for(wid)):     # UnlockUtility.GetAvailableWeapons [B]
			new_list.append({"kind": "weapon", "id": wid})
	var tome_data := TomeInventory.all_data()
	for tid in tome_data:
		var d: Dictionary = tome_data[tid]
		if not d.get("isEnabled", true):
			continue          # Balance, Gamba, Hoarder staan uit [B] doc 3 §5.6
		if inv.tome_inventory.tomes.has(tid):
			if inv.tome_inventory.level_of(tid) < inv.tome_inventory.max_level():
				owned.append({"kind": "tome", "id": tid})
		elif free_tome and not inv.is_banished("tome", tid) and Progress.is_available(d):   # GetAvailableTomes [B]
			new_list.append({"kind": "tome", "id": tid})
	return {"new": new_list, "owned": owned}


func _weapon_enabled(wid: String) -> bool:
	return WeaponBase.data_for(wid).get("isEnabled", true)


func roll_offers() -> Array:
	var c := candidates()
	var new_list: Array = c["new"]
	var owned: Array = c["owned"]
	var total := new_list.size() + owned.size()
	if total == 0:
		return []
	var k := mini(NUM_UPGRADES, total)
	var p := 1.0 / total if total < 4 else 0.3333333      # [B] GetRandomUpgrades: vast, niet opnieuw uitgerekend
	var out: Array = []
	for i in k:
		var pick: Dictionary
		if new_list.is_empty() or (not owned.is_empty() and randf() < p):
			pick = owned.pop_at(randi() % owned.size())
		else:
			pick = new_list.pop_at(randi() % new_list.size())
		out.append(make_offer(pick["kind"], pick["id"]))
	return out


## Eén kaart (offer, CONTRACTS.md) met de modifiers in "mods".
func make_offer(kind: String, id: String) -> Dictionary:
	var luck := PlayerStats.get_stat("Luck")
	if kind == "weapon":
		var w: WeaponBase = inv.get_weapon(id)
		var d: Dictionary = w.data if w else WeaponBase.data_for(id)
		var o := {"kind": "weapon", "id": id, "name": d.get("localizedName", id), "description": d.get("localizedDescription", ""),
			"icon": Data.asset(d.get("icon", "")), "rarity": "New", "level": 0, "lines": [], "mods": []}
		if w:
			var r := Rarity.roll_upgrade(luck)
			var mods := w.upgrade_offer(r)
			o["rarity"] = r
			o["level"] = w.level
			o["mods"] = mods
			for m in mods:
				o["lines"].append(StatText.mod_line(m))
		else:
			o["lines"] = [Data.text("Rarities/New", "New")]
		return o
	# tome
	var td := TomeInventory.data_for(id)
	var lvl: int = inv.tome_inventory.level_of(id)
	var rarity := "New" if lvl < 1 else Rarity.roll_upgrade(luck)
	var value_rarity := "Common" if lvl < 1 else rarity     # [B] UpgradeButton.SetUpgrade: Common zolang level < 1
	var mods: Array = inv.tome_inventory.offer_mods(id, value_rarity)
	var o2 := {"kind": "tome", "id": id, "name": td.get("localizedName", id),
		"description": Data.text("Stats/%s_DESC" % td.get("statModifier", {}).get("stat", ""), td.get("description", "")),
		"icon": Data.asset(td.get("icon", "")), "rarity": rarity, "level": lvl, "lines": [], "mods": mods}
	for m in mods:
		if m.get("permanent", false):
			o2["lines"].append(StatText.mod_line(m))
		else:
			var t: TomeInventory.Tome = inv.tome_inventory.tomes.get(id)
			var cur := t.total if t else (1.0 if m.get("modifyType") == "Multiplication" else 0.0)
			o2["lines"].append(StatText.change_line(m.get("stat", ""), m.get("modifyType", "Flat"), cur, cur + float(m.get("modification", 0.0))))
	return o2


func on_choose(index: int) -> bool:
	if index < 0 or index >= offers.size():
		return false
	var o: Dictionary = offers[index]
	if o["kind"] == "weapon":
		var w: WeaponBase = inv.get_weapon(o["id"])
		if w:
			w.upgrade(o["mods"])      # bezit: +1 level en het aanbod
			Progress.tracker.on_weapon_added_or_upgraded(w)   # WeaponInventory.A_WeaponAdded (ook upgrade) [A]
		else:
			inv.add_weapon(o["id"])    # nieuw: level 1, aanbod niet toegepast [B] PlayerInventory.AddUpgrade
	else:
		inv.tome_inventory.add_tome(o["id"], o["mods"])
		inv.refresh_tome_list()
	return true


## Skip: sluit het scherm, je krijgt niets [B] LevelupScreen.Skip.
func on_skip() -> bool:
	if inv.skips <= 0 or not inv.pay_tool("skip"):
		return false
	return true


## Banish: alleen iets dat je nog niet hebt; daarna sluit het scherm zonder keuze [B] LevelupScreen.Banish.
func on_banish(index: int) -> bool:
	if index < 0 or index >= offers.size():
		return false
	var o: Dictionary = offers[index]
	var owned: bool = (o["kind"] == "weapon" and inv.get_weapon(o["id"]) != null) or (o["kind"] == "tome" and inv.tome_inventory.tomes.has(o["id"]))
	if owned:
		inv.popup(Data.text("PopupText/CANT_BANISH", "Can't banish owned item"))
		return false
	if inv.banishes <= 0:
		inv.popup(Data.text("PopupText/NO_BANISHES", "No banishes left"))
		return false
	if not inv.pay_tool("banish"):
		return false
	inv.banish(o["kind"], o["id"])
	return true


## Refresh: nieuwe kandidaten en nieuwe zeldzaamheden [B] LevelupScreen.Refresh.
func on_refresh() -> Dictionary:
	if inv.refreshes <= 0 or not inv.pay_tool("refresh"):
		return {}
	offers = roll_offers()
	return payload()
