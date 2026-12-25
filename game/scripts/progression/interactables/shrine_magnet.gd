extends InteractableBase
## Magnet-shrine "Shrine of Succ" (InteractableShrineMagnet.c; doc 3 §5.4) [B]: één keer; alle XP-orbs op de map
## vliegen naar je toe (PickupManager.PickupAllXp). Alleen het gedrag verdwijnt; het beeld blijft staan.
## Interact zet interactFx (ShrineActivated: vonken en de klank retro_shoot_skull, RandomSfx) aan [B]
## (data/_components/InteractableShrineMagnet); eerder een platte lichtblauwe ring (CombatFx).

const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const PREFAB := "MagnetShrine"                     # sleutel voor UnityFx en PrefabAudio
const FX := PREFAB + "|ShrineActivated"            # interactFx [B]


func init() -> void:
	UnityFx.warm([FX])                             # omzetten bij het laden, niet bij het gebruiken


func prompt_text() -> String:
	return key_prompt(Data.text("Game_Interactables/SHRINE_MAGNET", "Shrine of Succ"))


func interact(_player: Node) -> bool:
	if done:
		return false
	retire()
	Progress.track.on_magnet_shrine()       # TrackStats.OnInteracted: InteractableShrineMagnet met succes [B]
	INTERACTABLES_STATUS.on_used(self)      # Interact() geeft true: A_Interacted [B]
	var pk: Node = Run.stage.pickups if Run.stage else null
	if pk and pk.has_method("pickup_all_xp"):
		pk.pickup_all_xp()
	_play_fx()
	return true


## interactFx.SetActive(true) [B]: het effect op de plek en draaiing van die kind-node (de schaal zit in het effect,
## "|Kind" houdt de eigen schaal), en de klank aan die node (hij blijft aan, dus de klank speelt uit).
func _play_fx() -> void:
	var fxn := target.get_node_or_null("ShrineActivated") as Node3D if target else null
	if fxn == null or not fxn.is_inside_tree():
		return
	fxn.visible = true
	UnityFx.spawn(FX, Transform3D(fxn.global_basis.orthonormalized(), fxn.global_position))
	PREFAB_AUDIO.start_child(PREFAB, fxn, "ShrineActivated")
