extends Node
## Het eindbaas-portaal (InteractableBossSpawnerFinal) [B] C/_global/InteractableBossSpawnerFinal.c; doc 4 §6,
## doc 7 §5.1. Staat op de laatste stage van Bos/Woestijn (alleen tier 3 komt daar), zonder stage-baas en zonder
## portaal. Interact: cutscene, TeleportPlayerNextStage, 2,0 s wachten; leeft de speler nog:
## MapController.LoadFinalStage() → FinalBossMap (hier Run.load_final_stage() → res://scenes/stage/final_boss.tscn;
## de inventaris blijft, index blijft 2). Het gevecht: scripts/enemies/final_fight_controller.gd.

const LOAD_DELAY := 2.0           # WaitForSeconds(2,0) [B]

var target: Node3D = null
var settings := {}
var done := false


func setup(p_target: Node3D, p_settings: Dictionary) -> void:
	target = p_target
	settings = p_settings
	add_to_group("interactable")


func can_interact(_player: Node = null) -> bool:
	return not done


func prompt_text() -> String:
	return "[E] " + Data.text("Game_Interactables/FINAL_BOSS", "Fight Final Boss")


func interact_position() -> Vector3:
	return target.global_position if target else Vector3.ZERO


func interact(player: Node = null) -> bool:
	if done:
		return false
	if not ResourceLoader.exists(Run.SCENE_FINAL_BOSS):
		push_warning("Enemies: de eindbaas-scène ontbreekt (%s)" % Run.SCENE_FINAL_BOSS)
		return false
	done = true
	remove_from_group("interactable")
	if player and player.has_method("teleport_next_stage"):
		player.teleport_next_stage()
	elif player and "is_teleporting" in player:
		player.set("is_teleporting", true)
	# methode i.p.v. lambda: Godot maakt hem vanzelf los als dit gedrag met de stage verdwijnt
	get_tree().create_timer(LOAD_DELAY, false).timeout.connect(_after_load_delay)
	return true


func _after_load_delay() -> void:
	if not is_inside_tree() or not Run.in_run:
		return
	var p: Node = Run.stage.player if Run.stage else null
	if p and p.has_method("is_dead") and p.is_dead():
		return
	Run.load_final_stage()
