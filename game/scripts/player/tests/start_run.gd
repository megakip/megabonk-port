extends Node
## Start meteen een run (Fox, Forest, tier 1) zonder het hoofdmenu, voor tests van de speler in een echte stage:
##   godot --headless --path . res://scenes/player/start_run.tscn --quit-after 600 -- --autotest 8
## Met "-- --no-inventory" zoals Run.start_new_run maar zonder de inventaris (als die nog niet laadt).
## Met "-- --player-debug" elke seconde een regel met de toestand van de speler.


func _ready() -> void:
	if "--player-debug" in OS.get_cmdline_user_args() or "--kill-at" in OS.get_cmdline_user_args():
		var d := Debugger.new()
		d.name = "PlayerDebug"
		get_tree().root.add_child.call_deferred(d)
	if "--no-inventory" in OS.get_cmdline_user_args():
		_start_without_inventory.call_deferred()
	else:
		Run.start_new_run.call_deferred("Fox", "MapForest", 0)


func _start_without_inventory() -> void:
	Run.character = "Fox"
	Run.map_name = "MapForest"
	Run.tier = 0
	Run.stage_index = -1
	Run.in_run = true
	PlayerStats.reset()
	PlayerStats.set_source("character", Run.character_data().get("statModifiers", []))
	MyTime.on_new_run()
	Run.load_next_stage()


class Debugger extends Node:
	const SHOT := preload("res://scripts/tools/shot.gd")   # schermfoto in sRGB (2D mengt lineair)
	var _next := 0.0
	var _kill_at := -1.0
	var _shot_dir := ""
	var _killed_at := -1.0
	var _shots := [0.5, 1.5, 2.5, 4.5, 6.0]

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		var a := OS.get_cmdline_user_args()
		if "--kill-at" in a:
			_kill_at = float(a[a.find("--kill-at") + 1])
		if "--death-shots" in a:
			_shot_dir = a[a.find("--death-shots") + 1]

	func _process(_d: float) -> void:
		var now := Time.get_ticks_msec() / 1000.0
		var pl: Node = Run.stage.player if Run.stage and is_instance_valid(Run.stage) else null
		if _kill_at > 0.0 and pl and MyTime.stage_timer >= _kill_at and _killed_at < 0.0:
			_killed_at = now
			print("PLAYERDBG kill")
			pl.health.take_damage({"damage": 1e6, "source": "Enemy", "flags": 5})
		if _killed_at > 0.0 and _shot_dir != "" and not _shots.is_empty() and now - _killed_at >= _shots[0]:
			var img := SHOT.image(get_viewport())
			img.save_png(_shot_dir.path_join("death_%.1f.png" % _shots[0]))
			print("PLAYERDBG shot ", _shots[0], " paused=", MyTime.paused)
			_shots.pop_front()
			if _shots.is_empty():
				get_tree().quit()
		if now < _next:
			return
		_next = now + 1.0
		var p: Node = Run.stage.player if Run.stage and is_instance_valid(Run.stage) else null
		if p == null or not is_instance_valid(p):
			return
		print("PLAYERDBG t=%.1f pos=%s v=%s grounded=%s playing=%s cam=%d hp=%s anim=%s" % [MyTime.time,
			p.global_position, p.velocity, p.grounded, p.playing, p.camera_rig.camera_state, p.health.hp,
			p.renderer.state])
