extends Control
## Laadscherm (LoadingScreen, doc 4 §3): even zwart, daarna de volgende scène (Run.next_scene).

const MIN_TIME := 0.3


func _ready() -> void:
	# Switch-lader (megabonk-nx): CPU-boost (FastLoad) aan vóór de map-bundel en het bouwen van de stage; stage.gd zet
	# hem uit na het eerste getekende beeld ("[nx] boost 0"). Afspraak met de lader: precies deze regels.
	if OS.has_feature("switch_nx"):
		print("[nx] boost 1")
	var bg := ColorRect.new()
	bg.color = Color.BLACK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var label := Label.new()
	label.text = "Loading..."
	label.set_anchors_preset(Control.PRESET_CENTER)
	add_child(label)
	if not Data.bundles_on:
		await get_tree().create_timer(MIN_TIME).timeout
	else:
		# laadbundels (Switch, README "Switch: laden"): alles van deze map, en van de eindbaas-arena, in één
		# bestand, en het blijft in het geheugen (Data.load_bundle); eerst "Loading..." in beeld
		var t0 := Time.get_ticks_msec()
		await get_tree().process_frame
		Data.load_bundle("map_" + Run.map_name)
		if Run.next_scene == Run.SCENE_FINAL_BOSS:
			Data.load_bundle("final")
		var left := MIN_TIME - (Time.get_ticks_msec() - t0) / 1000.0
		if left > 0.0:
			await get_tree().create_timer(left).timeout
	var scene := Run.next_scene if Run.next_scene != "" else Run.SCENE_STAGE
	get_tree().change_scene_to_file(scene)
