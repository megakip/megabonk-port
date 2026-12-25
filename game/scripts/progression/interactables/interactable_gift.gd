extends InteractableBase
## Gift (InteractableGift.c; doc 3 §5.4) [B]: één keer; confetti en de hoed (een aparte InteractableUnlock) worden zichtbaar;
## het cadeau verdwijnt. "Open Gift".


func prompt_text() -> String:
	return key_prompt(Data.text("Game_Interactables/OPEN_GIFT", "Open Gift"))


func interact(_player: Node) -> bool:
	if done:
		return false
	retire()
	CombatFx.explosion(target.global_position + Vector3.UP, 2.0, Color(1, 0.6, 0.9), 0.5)
	target.queue_free()
	return true
