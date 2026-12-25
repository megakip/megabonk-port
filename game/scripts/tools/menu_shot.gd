extends Node
## Schermfoto van het hoofdmenu (de 3D-wereld met scherptediepte achter de knoppen), om de scherpte op de Switch te
## vergelijken met de pc (Switch-test 1.7). Switch nadoen: `--rendering-method mobile --resolution 1280x720 ... -- --low-end`.
##   godot --path . --resolution 1280x720 res://scripts/tools/menu_shot.tscn --quit-after 900 -- --no-save [--low-end] --out <uit.png> [--char]
## Altijd met no_focus (override.cfg). Schrijft ook de 3D-schaal van de hoofdviewport in het logboek.

const SHOT := preload("res://scripts/tools/shot.gd")


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var args := OS.get_cmdline_user_args()
	var out := ""
	var i := args.find("--out")
	if i >= 0 and i + 1 < args.size():
		out = args[i + 1]
	var menu: Node = (load("res://scenes/menu/main_menu.tscn") as PackedScene).instantiate()
	add_child(menu)
	if args.has("--char"):
		for f in 5:
			await get_tree().process_frame
		menu.call("_show", "char")
	var vp := get_viewport()
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	var gpu := 0.0
	for f in 240:
		await get_tree().process_frame
		if f >= 120:
			gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()) / 120.0
	print("menu_shot: 3D-schaal %.2f, modus %d, venster %s, GPU %.3f ms, dof-kwaliteit %s, dof-vorm %s" % [vp.scaling_3d_scale,
		vp.scaling_3d_mode, get_window().size, gpu,
		ProjectSettings.get_setting("rendering/camera/depth_of_field/depth_of_field_bokeh_quality"),
		ProjectSettings.get_setting("rendering/camera/depth_of_field/depth_of_field_bokeh_shape")])
	if out != "" and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		SHOT.image(vp).save_png(out)
		print("menu_shot: ", out)
	menu.queue_free()
	await get_tree().process_frame
	print("menu_shot: na het menu 3D-schaal %.2f" % vp.scaling_3d_scale)
	get_tree().quit()
