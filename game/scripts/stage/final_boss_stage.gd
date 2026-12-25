extends "res://scripts/stage/stage.gd"
## De eindbaas-stage (FinalBossMap, doc 4 §6 en doc 7 §5). Zelfde opbouw als stage.gd (map → speler → vijanden →
## pickups → ui), maar:
##  - de kaart is de vaste arena (res://scenes/map/final_boss_map.tscn), geen tegelkaart;
##  - mist 0,005 (MapGenerationFinalBoss: RenderSettings.fogDensity) [B]; licht en lucht van stage 3 blijven
##    (MapController.LoadFinalStage houdt currentStage) [B]/[A]; de zon krijgt de richting van de scène-lamp [A];
##  - geen aankomst-timer: de cinematic (scripts/stage/final_boss_cinematic.gd) start het portaal, de klokken en
##    de baas; het gevecht zelf is scripts/enemies/final_fight_controller.gd.
## Run.stage_index blijft 2 (de stage-3-formules gelden) en Run.final_boss_stage is waar.

const MAP_SCENE := "res://scenes/map/final_boss_map.tscn"
const FOG_DENSITY := 0.005                 # [B]
const FIGHT_SCRIPT := preload("res://scripts/enemies/final_fight_controller.gd")
const CINEMATIC_SCRIPT := preload("res://scripts/stage/final_boss_cinematic.gd")

var fight: Node = null
var cinematic: Node3D = null


func _ready() -> void:
	Run.stage = self
	Run.final_boss_stage = true
	stage_data = Run.stage_data()
	_setup_environment()
	RenderingServer.global_shader_parameter_set("mb_fog_density", FOG_DENSITY)
	for key in ["map", "player", "enemies", "pickups", "ui"]:
		var node := _spawn(key)
		set(key, node)
		if key == "map" and node and node.has_method("build"):
			build_info = node.build(stage_data)
			_apply_sun()
			if Run.autotest:
				print("FinalBossMap: ", node.get("stats"))
		if key == "player" and node:
			_place_player()
		if key == "enemies" and node:
			_forward_enemy_signals(node)
	if Run.inventory and Run.inventory.has_method("on_stage_started"):
		Run.inventory.on_stage_started(self)
	fight = FIGHT_SCRIPT.new()
	fight.name = "FinalFightController"
	add_child(fight)
	fight.setup(self)
	cinematic = CINEMATIC_SCRIPT.new()
	cinematic.name = "IntroCinematic"
	add_child(cinematic)
	cinematic.setup(self, fight)
	Events.stage_started.emit(Run.stage_index)
	if "--autotest" in OS.get_cmdline_user_args():
		var at := Node.new()
		at.set_script(load("res://scripts/tools/autotest.gd"))
		at.name = "Autotest"
		add_child(at)
	cinematic.start()


func _spawn(key: String) -> Node:
	if key != "map":
		return super._spawn(key)
	if not ResourceLoader.exists(MAP_SCENE):
		push_warning("FinalBoss: arena ontbreekt (%s)" % MAP_SCENE)
		return null
	var node: Node = (load(MAP_SCENE) as PackedScene).instantiate()
	node.name = "Map"
	add_child(node)
	return node


## De zon in de richting van "Directional Light" uit level4 (StageData.ApplyFogAndSky zet kleur en sterkte) [A]
func _apply_sun() -> void:
	if map == null or not ("sun_basis" in map):
		return
	for c in get_children():
		if c is DirectionalLight3D:
			var fwd: Vector3 = UnityConv.forward(map.sun_basis).normalized()
			if fwd.length_squared() > 0.5 and absf(fwd.y) < 0.999:
				(c as DirectionalLight3D).look_at_from_position(Vector3.ZERO, fwd, Vector3.UP)
			(c as DirectionalLight3D).directional_shadow_max_distance = 200.0
