extends Node
## Gedrag van het portaal na de stage-baas (InteractablePortal, kind PortalBlue van de BossSpawner-prefab)
## [B] C/_global/InteractablePortal.c (Interact, DoLoadNextStage): eenmalig (done); cutscene; MyPlayer.
## TeleportPlayerNextStage; 2,0 s wachten (WaitForSeconds); leeft de speler nog: MapController.LoadNextStage()
## (hier Run.load_next_stage()). Het portaal staat uit tot het baas-object het aanzet (activate()).
## Beeld en klank (19-10, Switch-test 4, punt u): het echte effect PortalBlue uit de effect-export (BossSpawner.json: het
## wortelsysteem met de lichtblauwe filmstrook, Center en Sparks) [B], met zijn ScaleOnAwake (van 0 naar zijn schaal in
## scaleTime 1,0 s, InOutCirc) [B] ScaleOnAwake.c / data/_components/ScaleOnAwake/PortalBlue @3355; en de lus PortalLoop
## van SfxLoop (1) (3D, volume 0,2, min 5, max 200, playOnAwake) [B] data/prefab_audio.json, via prefab_audio.gd. PortalOpen
## (SfxStart (1), 2D 0,5) speelt stage_audio.gd al. Eerst een eigen schijf-shader [A]; die blijft alleen als terugval.
## Het TeleportOutEffect op de speler (MyPlayer.TeleportPlayerNextStage) hoort bij player.gd.

const PORTAL_SHADER := preload("res://scenes/enemies/portal.gdshader")
const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const LOAD_DELAY := 2.0           # DoLoadNextStage: WaitForSeconds(2.0) [B]
const PORTAL_FX := "res://assets/mb/fx/sharedassets2.assets/BossSpawner.json|PortalBlue"
const BOSS_SPAWNER := "GameObject:BossSpawner@sharedassets2.assets#816"
const LOOP_CHILD := "PortalBlue/SfxLoop (1)"
const SCALE_TIME := 1.0           # ScaleOnAwake.scaleTime van PortalBlue [B]
## Het prefab-node PortalBlue (target) heeft zelf al schaal 4, en de omzetting van "|PortalBlue" neemt die schaal van de
## wortel ook mee (UnityFx._xform): het effect krijgt daarom 1/4, anders wordt het 16 keer zo groot.
const MINIMAP_NODES := ["MinimapIcon (1)", "PortalArrow"]     # die tekent de minimap al (prefab, laag 14)

var target: Node3D = null
var settings := {}
var active := false
var done := false
var _disc: MeshInstance3D = null
var fx: Node3D = null              # het PortalBlue-effect (UnityFx)
var _fx_base := 1.0
var _scale_t := 1.0                # ScaleOnAwake: 0 -> 1
var _scale := 0.0


func setup(p_target: Node3D, p_settings: Dictionary) -> void:
	target = p_target
	settings = p_settings
	set_process(false)
	# de omzetting al bij het bouwen van de stage (niet midden in het spel als de baas sterft)
	if UnityFx.has_fx(PORTAL_FX):
		UnityFx.warm([PORTAL_FX])
	# een portaal dat al zichtbaar in de scène staat, is meteen bruikbaar [A]
	if target.visible and target.is_visible_in_tree():
		activate()


func activate() -> void:
	if active:
		return
	active = true
	target.visible = true
	if fx == null and UnityFx.has_fx(PORTAL_FX):
		var ts := target.scale.x
		_fx_base = 1.0 / ts if absf(ts) > 0.0001 else 1.0
		fx = UnityFx.attach(PORTAL_FX, target, {"scale": _fx_base, "silent": true})
		if fx:
			for nm in MINIMAP_NODES:
				fx.call("set_node_active", nm, false)
			# ScaleOnAwake.OnEnable: schaal 0, daarna Update naar de standaardschaal [B]
			_scale = 0.0
			_scale_t = 0.0
			fx.scale = Vector3.ONE * maxf(_fx_base * _scale, 0.0001)
			set_process(true)
	if fx:
		# PortalLoop (SfxLoop (1)): GameObject aan -> AudioSource.playOnAwake, lus aan het portaal [B]
		PREFAB_AUDIO.start_child(BOSS_SPAWNER, target, LOOP_CHILD)
	if fx == null and _disc == null:
		_disc = MeshInstance3D.new()
		_disc.name = "PortalDisc"
		var q := QuadMesh.new()
		q.size = Vector2(1.75, 1.75)   # zo groot als de col_box van PortalBlue (1,75 × 1,75 × 0,25) [B]
		_disc.mesh = q
		var mat := ShaderMaterial.new()
		mat.shader = PORTAL_SHADER
		_disc.material_override = mat
		_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		target.add_child(_disc)
	add_to_group("interactable")


## ScaleOnAwake.Update [B]: t += dt / scaleTime; schaal = lerp(schaal, standaard, InOutCirc(t)).
func _process(dt: float) -> void:
	if fx == null or not is_instance_valid(fx) or _scale_t >= 1.0:
		set_process(false)
		return
	_scale_t += dt / SCALE_TIME
	var t := clampf(_scale_t, 0.0, 1.0)
	var k := (1.0 - sqrt(1.0 - 4.0 * t * t)) * 0.5 if t < 0.5 else (sqrt(maxf(1.0 - pow(-2.0 * t + 2.0, 2.0), 0.0)) + 1.0) * 0.5
	_scale = lerpf(_scale, 1.0, clampf(k, 0.0, 1.0))
	fx.scale = Vector3.ONE * maxf(_fx_base * _scale, 0.0001)


func can_interact(_player: Node = null) -> bool:
	return active and not done


func prompt_text() -> String:
	return "[E] " + Data.text("Game_Interactables/ENTER_PORTAL", "Enter Portal")


func interact_position() -> Vector3:
	return target.global_position if target else Vector3.ZERO


func interact(player: Node = null) -> bool:
	if done or not active:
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
	Run.load_next_stage()
