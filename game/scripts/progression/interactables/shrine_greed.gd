extends InteractableBase
## Greed Shrine (InteractableShrineGreed.c; doc 3 §5.4) [B]: één keer; Difficulty Flat +0,05 blijvend (statEffect uit de
## prefab-JSON) en goud max(25; (int)(10 % kistprijs)) bij de shrine.
## Interact zet fx (ShrineActivated: vonken en geluid) en fxLoop (LocalSmoke: rode vlammen op de schedel, blijvend) aan:
## zo zie je dat de shrine gebruikt is en de moeilijkheid hoger staat [B] (data/_components/InteractableShrineGreed).

const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const PREFAB := "GreedShrine"                     # sleutel voor UnityFx en PrefabAudio
const FX := PREFAB + "|ShrineActivated"           # fx [B]
const FX_LOOP := PREFAB + "|LocalSmoke"           # fxLoop [B] (looping, simulatieruimte Local)


func prompt_text() -> String:
	return key_prompt(String(settings.get("localizationName", Data.text("Game_Interactables/SHRINE_GREED_NAME", "Greed Shrine"))))


func interact(_player: Node) -> bool:
	if done or inventory() == null:
		return false
	retire()
	INTERACTABLES_STATUS.on_used(self)      # Interact() geeft true: A_Interacted [B]
	var eff: Dictionary = settings.get("statEffect", {})
	var mod: Dictionary = eff.get("statModifier", {"stat": "Difficulty", "modifyType": "Flat", "modification": 0.05})
	inventory().change_stat_permanent(mod)
	Events.popup_text.emit(StatText.mod_line(mod), target.global_position + Vector3.UP * 4.0, Color(1, 0.5, 0.4))
	var pk: Node = Run.stage.pickups if Run.stage else null
	if pk:
		pk.spawn_gold(target.global_position + Vector3.UP, MoneyUtility.greed_gold())
	else:
		inventory().change_gold(MoneyUtility.greed_gold())
	_play_fx()
	return true


## fx.SetActive(true) en fxLoop.SetActive(true) [B]: de effecten op de plek en draaiing van die kind-nodes van de
## prefab (de schaal zit al in het effect: "|Kind" houdt de eigen schaal, UnityFx._xform). Hun klanken (ShrineActivated:
## RandomSfx retro_shoot_skull; LocalSmoke: GreedActivate) staan in het prefab uit (active onwaar), dus on_play slaat ze
## over: SetActive(true) zet ze aan, dus de klank start hier aan die kind-node, zoals bij de Magnet- en Cursed-shrine.
func _play_fx() -> void:
	var fxn := target.get_node_or_null("ShrineActivated") as Node3D
	if fxn:
		fxn.visible = true                          # SetActive(true): de klank hangt aan deze node en speelt uit
		UnityFx.spawn(FX, Transform3D(fxn.global_basis.orthonormalized(), fxn.global_position))
		PREFAB_AUDIO.start_child(PREFAB, fxn, "ShrineActivated")
	var loop := target.get_node_or_null("LocalSmoke") as Node3D
	if loop:
		loop.visible = true
		var inst := UnityFx.attach(FX_LOOP, target)
		if inst:
			inst.transform = Transform3D(loop.transform.basis.orthonormalized(), loop.transform.origin)
		PREFAB_AUDIO.start_child(PREFAB, loop, "LocalSmoke")
