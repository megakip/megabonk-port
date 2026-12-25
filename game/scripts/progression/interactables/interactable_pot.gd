extends InteractableBase
## Pot (InteractablePot.c, MoneyUtility.GetPotMoney; doc 3 §5.3).
## r <= 0,45: XP = round((round(0,075 × grootte van dit level) + 3) × (groot ? 2 : 1) × (1 + 0,18 × Pumpkin)) in
## min(10; T) orbs van round(T/n) die meteen naar je toe vliegen; r <= 0,9: goud; anders een Health-powerup.
## Elke gewone pot geeft blijvend Luck (stage × 0,5 + 0,5) × 0,005 (groot × 1,5). Zilveren pot: 1 of 2 silver, geen Luck.

var is_big := false
var is_silver := false


func init() -> void:
	is_big = bool(settings.get("isBig", false))
	is_silver = bool(settings.get("isSilver", false))


func prompt_text() -> String:
	return key_prompt(String(settings.get("localizedString", Data.text("Game_Interactables/BREAK_POT", "Break pot"))))


func interact(_player: Node) -> bool:
	if done:
		return false
	done = true
	remove_from_group("interactable")
	Progress.track.on_pot_broken()          # TrackStats.OnInteracted: InteractablePot met succes [B]
	INTERACTABLES_STATUS.on_used(self)      # Interact() geeft true (broken): A_Interacted [B]
	var inv := inventory()
	var pos := target.global_position
	var pk: Node = Run.stage.pickups if Run.stage else null
	CombatFx.explosion(pos + Vector3.UP, 1.5, Color(0.9, 0.75, 0.5), 0.3)
	target.queue_free()
	if inv == null:
		return true
	if is_silver:
		if pk:
			pk.spawn_silver(pos + Vector3.UP, 2 if is_big else 1)    # SpawnSilverNoTimerImpact
		return true
	var pumpkins: int = inv.item_inventory.get_amount("Pumpkin")
	var mult := 1.0 + 0.18 * pumpkins
	var r := randf()
	if r <= 0.45 and Run.challenge != "no_xp":
		var lvl_size := XpUtility.level_size(inv.level)
		var t := int(XpUtility.round_half_even((XpUtility.round_half_even(0.075 * lvl_size) + 3.0) * (2.0 if is_big else 1.0) * mult))
		var n := mini(10, t)
		if n > 0 and pk:
			var per := XpUtility.round_half_even(float(t) / n)
			for i in n:
				var o = pk.spawn_xp(pos + Vector3.UP, per, 0.25)
				if o:
					pk._start_follow(o)
	elif r <= 0.9 or Run.challenge == "no_xp":
		if pk:
			pk.spawn_gold(pos, MoneyUtility.pot_money(is_big, pumpkins))
		else:
			inv.change_gold(MoneyUtility.pot_money(is_big, pumpkins))
	else:
		if pk:
			pk.spawn_powerup_orb("Health", pos + Vector3.UP)
	# GiveLuck [B]
	var luck := (maxi(Run.stage_index, 0) * 0.5 + 0.5) * 0.005 * (1.5 if is_big else 1.0)
	inv.change_stat_permanent({"stat": "Luck", "modifyType": "Flat", "modification": luck})
	Events.popup_text.emit("+%s Luck" % StatText.value_string("Luck", "Flat", luck).trim_prefix("+"), pos + Vector3.UP * 3.0, Color(0.5, 1.0, 0.5))
	return true
