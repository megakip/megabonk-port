extends InteractableBase
## Moai-shrine "Consult the Moai" (InteractableShrineMoai.c, LevelupScreen type 6, InventoryUtility.GetRandomItemsMoai;
## doc 3 §5.4) [B]: één keer, gratis; stand 0: 2 items met Luck × 0,5; stand 1: 3 items, Luck × 1; stand 2: 3 items,
## Luck × 1,5; stand 3 (1 %): 3 Legendary. Geen dubbelen. Refresh en Skip werken hier ook.


func prompt_text() -> String:
	return key_prompt(Data.text("Game_Interactables/SHRINE_MOAI", "Consult the Moai"))


func interact(_player: Node) -> bool:
	if done or inventory() == null:
		return false
	retire()
	INTERACTABLES_STATUS.on_used(self)      # Interact() geeft true: A_Interacted [B]
	inventory().encounters.add("Moai", {}, MoaiHandler.new())
	return true


class MoaiHandler:
	extends RefCounted
	var mode := 0
	var offers: Array = []

	func _init() -> void:
		mode = 3 if randf() <= 0.01 else randi_range(0, 2)

	func roll() -> void:
		offers.clear()
		var n := 2 if mode == 0 else 3
		var luck: float = PlayerStats.get_stat("Luck") * [0.5, 1.0, 1.5, 1.0][mode]
		var taken := {}
		for i in n:
			for tries in 8:
				var r := "Legendary" if mode == 3 else Rarity.roll_item(luck, ItemRegistry.available_rarities())
				var pool := ItemRegistry.pool(r).filter(func(e): return not taken.has(e))
				if pool.is_empty():
					continue
				var it: String = pool[randi() % pool.size()]
				taken[it] = true
				offers.append(ItemRegistry.offer(it))
				break

	func build_payload() -> Dictionary:
		roll()
		if offers.is_empty():
			return {}
		return _payload()

	func _payload() -> Dictionary:
		var inv: Node = Run.inventory
		return {"title": Data.text("Game_Interactables/SHRINE_MOAI", "Consult the Moai"), "offers": offers,
			"description": Data.text("Game_Moai/MOAI_%d_%d" % [mode, randi_range(0, 2)], ""),
			"can_skip": inv.skips > 0, "can_refresh": inv.refreshes > 0, "can_banish": false,
			"refreshes": inv.refreshes, "skips": inv.skips, "banishes": inv.banishes}

	func on_choose(i: int) -> bool:
		if i < 0 or i >= offers.size():
			return false
		Run.inventory.add_item(offers[i]["id"])
		return true

	func on_skip() -> bool:
		return Run.inventory.skips > 0 and Run.inventory.pay_tool("skip")

	func on_refresh() -> Dictionary:
		if Run.inventory.refreshes <= 0 or not Run.inventory.pay_tool("refresh"):
			return {}
		roll()
		return _payload()
