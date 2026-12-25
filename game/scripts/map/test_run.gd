extends Node
## Laadt direct een stage (Fox, Forest) zonder het hoofdmenu en zonder Run.start_new_run, om de map in de
## echte stage te testen (ook als andere onderdelen nog niet laden):
##   godot --headless --path . res://scenes/map/test_run.tscn --quit-after 600 -- --autotest 8 [--tier 2] [--stage 2]


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var tier := _arg(args, "--tier", 0)
	var stage := _arg(args, "--stage", 0)
	_start.call_deferred(tier, stage)


func _arg(args: PackedStringArray, key: String, fallback: int) -> int:
	var i := args.find(key)
	return int(args[i + 1]) if i >= 0 and i + 1 < args.size() else fallback


func _start(tier: int, stage: int) -> void:
	Run.character = "Fox"
	Run.map_name = "MapForest"
	Run.tier = tier
	Run.stage_index = stage
	Run.in_run = true
	MyTime.on_new_stage()
	get_tree().change_scene_to_file(Run.SCENE_STAGE)
