extends Control
## Testscherm voor scripts/ui/unity_ui.gd: bouwt één UI-dump en maakt er een PNG van.
##   godot --path . --position -3000,100 --resolution 1920x1080 res://scenes/tools/ui_preview.tscn -- --ui <scherm> <canvas> <uit.png>
## Altijd met no_focus (override.cfg); zie re/meter/run_namaak.ps1.

const SHOT := preload("res://scripts/tools/shot.gd")   # schermfoto in sRGB (2D mengt lineair)
const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var i := args.find("--ui")
	if i < 0 or i + 3 >= args.size():
		push_error("gebruik: -- --ui <scherm> <canvas> <uit.png>")
		get_tree().quit(1)
		return
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0.1, 0.1, 0.1)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var root := Control.new()
	root.size = Vector2(1920, 1080)
	root.scale = get_viewport_rect().size / Vector2(1920, 1080)    # canvas 1920 x 1080 op het venster (basis 1600 x 900)
	add_child(root)
	var made := UNITY_UI.build(UNITY_UI.load_dump(args[i + 1]), args[i + 2], root)
	print("ui_preview: %d onderdelen" % made.size())
	for k in 3:
		await RenderingServer.frame_post_draw
	SHOT.image(get_viewport()).save_png(args[i + 3])
	get_tree().quit()
