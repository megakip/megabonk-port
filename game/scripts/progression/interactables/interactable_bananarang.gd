extends InteractableBase
## InteractableBananarang (C/_global/InteractableBananarang.c) [B]: de quest-banaan BananaPickupQuest
## (EffectManager.bananaQuest), "Touch the shiny banana" (Game_Interactables/BANANARANG). Eén keer:
##   - TryUnlock("a_bananarang") ("Find the hidden Banana", Easy, 1 zilver bij claimen);
##   - WeaponInventory.AddWeapon(Bananarang): zonder slotcontrole, al in bezit = een niveau erbij, niets met de
##     challenge-regel no_weapons (interactable_unlock.gd add_weapon_like_original);
##   - fx (het kind ProtonExplosionBlue) los van de banaan aan, met de klank van zijn AudioSource (HeartPickup 0,15);
##   - de banaan weg (Destroy).
## Bij het ontstaan (het prefab is actief) [B]: het blijvende deeltjes-kind SparkleSphereYellow en de AudioSource van de
## wortel (LevelupAmbience 0,3, 3D 6-60 m, playOnAwake, geen lus). Draaien en deinen: floating_object2.gd.
## Waar en of hij komt (SpawnInteractables.SpawnOther: niet als a_bananarang klaar is): map.gd.

const UNLOCK := preload("res://scripts/progression/interactables/interactable_unlock.gd")
const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const PREFAB := "BananaPickupQuest"                  # sleutel voor UnityFx en PrefabAudio
const FX := "ProtonExplosionBlue"                    # InteractableBananarang.fx [B]
const SPARKLE := "SparkleSphereYellow"               # actief kind in het prefab [B]
const ACHIEVEMENT := "a_bananarang"
const WEAPON := "Bananarang"

var _sparkle: Node3D = null


func init() -> void:
	UnityFx.warm([PREFAB + "|" + FX])                # omzetten bij het laden, niet bij het aanraken
	_sparkle = UNLOCK.attach_child_fx(target, PREFAB, SPARKLE)
	if target and target.is_inside_tree():
		# de AudioSource op de wortel (playOnAwake, actief): object_placer speelt bij het laden alleen lussen
		PREFAB_AUDIO.start_child(PREFAB, target, "")


func prompt_text() -> String:
	return key_prompt(Data.text("Game_Interactables/BANANARANG", "Touch the shiny banana"))


func interact(_player: Node) -> bool:
	if done:
		return false
	retire()
	Progress.try_unlock(ACHIEVEMENT)
	UNLOCK.add_weapon_like_original(inventory(), WEAPON)
	if not UNLOCK.play_detached_fx(target, PREFAB, FX):
		CombatFx.explosion(target.global_position + Vector3.UP, 2.0, Color(0.6, 0.8, 1), 0.5)
	if _sparkle and is_instance_valid(_sparkle):
		_sparkle.call("release")          # terug in de pool voordat de banaan weg gaat
	_sparkle = null
	target.queue_free()
	return true
