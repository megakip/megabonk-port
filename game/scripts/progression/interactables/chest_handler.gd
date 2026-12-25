class_name ChestHandler
extends RefCounted
## Het kistscherm (ChestWindowUi.c, ItemUtility.GetRandomChestItem, InteractableChest.OnChestWindowClose; doc 3 §5.2).
## Payload: {"title", "item": offer, "price"}; Take = choose(0), Discard = skip(), Banish = banish(0).
## Bij het sluiten (Take, Discard of Banish): Key-roll (gratis), anders betalen; betaalde kisten verhogen de prijs-teller.

const GOLDEN_RING_CHANCE := 0.0025       # [B] GetRandomChestItem (alleen bij runs >= 6)
const FIXED := {1: "Rare", 3: "Epic", 6: "Legendary"}   # [B] eerste kisten van je leven (chestsOpened)

static var force_items: Array = []   # alleen voor metingen: deze items, één per kist op volgorde (meter.gd, "chestitem")

var chest: Node = null          # InteractableChest-gedrag of null (open kist: kind volgt zijn chestType, gratis)
var kind := "ChestNormal"
var price := 0
var item := ""
var _closed := false


func _init(p_chest: Node, p_kind: String, p_price: int) -> void:
	chest = p_chest
	kind = p_kind
	price = p_price


func build_payload() -> Dictionary:
	item = roll_item()
	if item == "":
		return {}
	var title := Data.text("Game_Ui/CHEST_OPEN", "Open")
	return {"title": title, "item": ItemRegistry.offer(item), "price": price,
		"can_banish": Run.inventory.banishes > 0, "banishes": Run.inventory.banishes,
		"banish_price": MoneyUtility.shop_tool_price(Run.inventory.banishes_used)}


## GetRandomChestItem [B]: chestsOpened 0..6 -> vaste rang (1 Rare, 3 Epic, 6 Legendary, anders Common);
## daarna GetItemRarity(Luck); daarna gelijke kans binnen de rang (alleen gebouwde items).
static func roll_item() -> String:
	if not force_items.is_empty():
		return str(force_items.pop_front())
	var inv: Node = Run.inventory
	var n: int = inv.chests_opened_lifetime if inv else 99
	var rarity := ""
	if n <= 6:
		rarity = FIXED.get(n, "Common")
	else:
		rarity = Rarity.roll_item(PlayerStats.get_stat("Luck"), ItemRegistry.available_rarities())
	var pool := ItemRegistry.pool(rarity)
	if pool.is_empty():
		rarity = Rarity.roll_item(PlayerStats.get_stat("Luck"), ItemRegistry.available_rarities())
		pool = ItemRegistry.pool(rarity)
	if pool.is_empty():
		return ""
	if rarity == "Legendary" and randf() < GOLDEN_RING_CHANCE and inv and inv.lifetime_runs() >= 6:
		return "GoldenRing"
	return pool[randi() % pool.size()]


func on_choose(_index: int) -> bool:
	Run.inventory.add_item(item)
	return true


func on_skip() -> bool:
	return true


## BanishButton [B]: banishes > 0 en genoeg goud; het item gaat uit de pool, de kist is wel betaald.
func on_banish(_index: int) -> bool:
	var inv: Node = Run.inventory
	if inv.banishes <= 0:
		inv.popup(Data.text("PopupText/NO_BANISHES", "No banishes left"))
		return false
	if not inv.pay_tool("banish"):
		return false
	inv.banish("item", item)
	return true


## Game > Skip Chest Animation [B] ChestUtility.OpenChestNoAnimation(chestType): GetRandomChestItem(type, Luck) en
## meteen ItemInventory.AddItem (A_ItemAdded: HUD en, met Show Item Feed, de feed). Geen venster, dus ook geen
## ChestWindowUi.A_Close: chestsOpened gaat niet omhoog (TrackStats.OnChestOpened hangt aan A_Close) [B].
static func open_no_animation() -> String:
	var it := roll_item()
	if it != "" and Run.inventory:
		Run.inventory.add_item(it)
	return it


## InteractableChest.Interact met overslaan [B]: OpenChestNoAnimation, dan OnChestWindowClose (Key-worp of betalen,
## chestsPurchased, Destroy). Zonder A_Close (geen chestsOpened).
func open_skipped() -> void:
	item = open_no_animation()
	on_closed(false)


## track_opened = false: geen chestsOpened (het overslaan-pad, zie open_no_animation).
func on_closed(track_opened := true) -> void:
	if _closed:
		return
	_closed = true
	var inv: Node = Run.inventory
	# een open kist (chest null, OpenChest) heeft geen OnChestWindowClose: geen Key-worp en niets te betalen [B]
	var free_chest := kind in ["ChestFree", "ChestFreeCrypt"] or chest == null
	var key_free := false
	if not free_chest and inv.item_inventory.has_item("Key"):
		if randf() < inv.item_inventory.items["Key"].chance():
			key_free = true
			inv.popup("Free chest!", Color(1, 0.9, 0.3))
	if not free_chest and not key_free:
		inv.change_gold(-float(price))
		inv.chests_purchased += 1
	if track_opened:
		inv.on_chest_opened()
	if chest and is_instance_valid(chest) and chest.has_method("on_window_closed"):
		chest.on_window_closed()
