extends Node
## Test: meteen naar de eindbaas-arena (tier 3, stage-index 2), met vier wapens en ~20 minuten op de
## moeilijkheidsklok (zoals na twee stages). Zonder het menu en zonder stage 1 en 2.
##   godot --headless --path . --fixed-fps 60 res://scenes/stage/test_final_boss.tscn -- --autotest 240 --autotest-god --autotest-bossfight
## Alle autotest-opties werken (scripts/tools/autotest.gd); de autotest hangt de eindbaas-stage zelf op.

const EXTRA_WEAPONS := ["Bow", "FireStaff", "Sword"]
const DIFFICULTY_MINUTES := 20.0


func _ready() -> void:
	_go.call_deferred()


func _go() -> void:
	Run.start_new_run("Fox", "MapForest", 2)
	for w in EXTRA_WEAPONS:
		Run.inventory.add_weapon(w)
	MyTime.difficulty_timer = DIFFICULTY_MINUTES * 60.0
	Run.stage_index = 2
	Run.load_final_stage()
