extends Node
## Het eindportaal na de eindbaas (InteractablePortalFinal, PortalFinal in level4) [B]
## C/_global/InteractablePortalFinal.c (Interact, DoFinishGame, GetInteractString); doc 4 §8.2, doc 7 §5.8.
##  - Staat uit tot FianlBossCinematic.SpawnPortal het aanzet (10 s na de dood van de baas).
##  - "Leave": cutscene, teleporteffect, GameManager.OnTeleportAway (isGameOver, A_GameOver, zonder A_Died);
##    na 2,0 s MyTime.Pause, na 5,0 s het resultaatscherm. Het pauzeren en de schermen doet de UI op
##    Events.game_over(true) (scripts/ui/ui_root.gd); hier Run.end_run(true).
## Beeld [A]: de draaikolk was deeltjes (niet omgezet); hier een schijf met de portaal-shader, zoals PortalBlue.

const PORTAL_SHADER := preload("res://scenes/enemies/portal.gdshader")
const SFX := preload("res://scripts/audio/sfx.gd")

var target: Node3D = null
var settings := {}
var active := false
var done := false
var _disc: MeshInstance3D = null


func setup(p_target: Node3D, p_settings: Dictionary) -> void:
	target = p_target
	settings = p_settings
	target.visible = false
	_set_solid(false)


## PortalFinal staat in Unity uit tot SpawnPortal: dan ook geen botsvorm [B]/[A]
func _set_solid(on: bool) -> void:
	for c in target.get_children():
		if c is StaticBody3D:
			c.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED


## FianlBossCinematic.SpawnPortal: finalPortal.SetActive(true) [B]
func activate() -> void:
	if active:
		return
	active = true
	target.visible = true
	_set_solid(true)
	if _disc == null:
		_disc = MeshInstance3D.new()
		_disc.name = "PortalDisc"
		var q := QuadMesh.new()
		q.size = Vector2(1.75, 1.75)      # col_box van PortalFinal (1,75 × 1,75 × 0,25) [B]
		_disc.mesh = q
		var mat := ShaderMaterial.new()
		mat.shader = PORTAL_SHADER
		_disc.material_override = mat
		_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		target.add_child(_disc)
	add_to_group("interactable")
	# het geluid PortalOpen speelt stage_audio.gd op Events.portal_opened (de cinematic vuurt dat af)


func can_interact(_player: Node = null) -> bool:
	return active and not done


func prompt_text() -> String:
	return "[E] " + Data.text("Game_Interactables/FINAL_PORTAL", "Leave")


func interact_position() -> Vector3:
	return target.global_position if target else Vector3.ZERO


## Interact → DoFinishGame [B]: cutscene, MyPlayer.TeleportPlayerNextStage (effect en de klank PortalTeleport van het
## TeleportOutEffect: vol 0,8, 3D, speelt player.gd zelf), GameManager.OnTeleportAway. Een speler zonder
## teleport_next_stage (testspeler) krijgt alleen de klank, zoals eerst (2D 0,5) [A].
func interact(player: Node = null) -> bool:
	if done or not active:
		return false
	done = true
	remove_from_group("interactable")
	if player and player.has_method("teleport_next_stage"):
		player.teleport_next_stage()
	else:
		if player and "is_teleporting" in player:
			player.set("is_teleporting", true)
		SFX.play_lin("PortalTeleport", 0.5)
	Run.end_run(true)
	return true
