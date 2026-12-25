extends InteractableBase
## Boss Curse-shrine (InteractableShrineCursed.c; doc 3 §5.4) [B]: één keer; GameManager.bossCurses + 1
## (baas-HP × (1 + 0,16 N), N + 1 minibazen en bazen). De vijand-kant leest Run.inventory.boss_curses.
## Interact zet impactFx (ImpactFx: rode vonken, runen en zuil, klank CursedShrineActivate) en constantFx (MagicZoneRed:
## blijvende rode zone met de lus CursedShrineLoop, AudioPauser) aan [B] (data/_components/InteractableShrineCursed);
## eerder een platte paarse ring (CombatFx).

const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const PREFAB := "CursedShrine"                     # sleutel voor UnityFx en PrefabAudio
const FX_IMPACT := PREFAB + "|ImpactFx"            # impactFx [B]
const FX_ZONE := PREFAB + "|MagicZoneRed"          # constantFx [B] (herhalend)


func init() -> void:
	UnityFx.warm([FX_IMPACT, FX_ZONE])             # omzetten bij het laden, niet bij het gebruiken


func prompt_text() -> String:
	return key_prompt(Data.text("Game_Interactables/SHRINE_CURSED", "Boss Curse"))


func interact(_player: Node) -> bool:
	if done or inventory() == null:
		return false
	retire()
	INTERACTABLES_STATUS.on_used(self)      # Interact() geeft true: A_Interacted [B]
	inventory().boss_curses += 1
	_play_fx()
	return true


## impactFx.SetActive(true), constantFx.SetActive(true) [B]: de effecten op de plek en draaiing van die kind-nodes (de
## schaal zit in het effect: "|Kind" houdt de eigen schaal), de klanken aan die nodes (zoals shrine_greed.gd).
func _play_fx() -> void:
	if target == null:
		return
	var imp := target.get_node_or_null("ImpactFx") as Node3D
	if imp and imp.is_inside_tree():
		imp.visible = true
		UnityFx.spawn(FX_IMPACT, Transform3D(imp.global_basis.orthonormalized(), imp.global_position))
		PREFAB_AUDIO.start_child(PREFAB, imp, "ImpactFx")
	var zone := target.get_node_or_null("MagicZoneRed") as Node3D
	if zone and zone.is_inside_tree():
		zone.visible = true
		var inst := UnityFx.attach(FX_ZONE, target)
		if inst:
			inst.transform = Transform3D(zone.transform.basis.orthonormalized(), zone.transform.origin)
		PREFAB_AUDIO.start_child(PREFAB, zone, "MagicZoneRed")
