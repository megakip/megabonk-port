extends SceneTree
## Portaal naar de volgende stage (19-10-2026, Switch-test 4, punt u): het echte PortalBlue-effect en de PortalLoop-lus.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_portal_fx.gd -- --no-save
## Regels [B]: PortalBlue in BossSpawner (schaal 4, ScaleOnAwake 1,0 s), drie deeltjessystemen (wortel, Center, Sparks);
## SfxLoop (1) = PortalLoop, lus, volume 0,2, 3D min 5 max 200 (data/prefab_audio.json). De minimap-delen (MinimapIcon (1),
## PortalArrow) tekent het prefab zelf. Geen dubbele schaal (16). Exit code 0 = alles PASS.

var passed := 0
var failed := 0


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


func _go() -> void:
	await process_frame
	var holder := Node3D.new()
	holder.name = "PortalTest"
	root.add_child(holder)
	current_scene = holder
	var cam := Camera3D.new()
	holder.add_child(cam)
	cam.position = Vector3(0, 8, 12)
	cam.current = true
	# het prefab zoals de kaart het bouwt (BossSpawner.tscn: PortalBlue met schaal 4 op (0; 6,1; 0), uit)
	var ps: PackedScene = load("res://assets/mb/prefabs/sharedassets2.assets/BossSpawner.tscn")
	var spawner: Node3D = ps.instantiate()
	holder.add_child(spawner)
	var portal: Node3D = spawner.get_node_or_null("PortalBlue")
	check("prefab: PortalBlue met schaal 4", portal != null and is_equal_approx(portal.scale.x, 4.0))
	var beh := Node.new()
	beh.set_script(load("res://scripts/enemies/interactable_portal.gd"))
	beh.name = "mb_InteractablePortal_test"
	portal.add_child(beh)
	beh.call("setup", portal, {})
	check("nog niet actief zolang het portaal uit staat", not bool(beh.get("active")))
	beh.call("activate")
	await process_frame
	var fx: Node3D = beh.get("fx")
	check("het echte effect PortalBlue (geen schijf)", fx != null and portal.get_node_or_null("PortalDisc") == null)
	if fx == null:
		print("TEST portal fx: %d PASS, %d FAIL" % [passed, failed])
		quit(1)
		return
	var units: Array = fx.get("units")
	var names := {}
	for e in units:
		names[str(fx.get("node_names")[int(e["node"])])] = true
	check("drie systemen: wortel, Center, Sparks", names.has("PortalBlue") and names.has("Center") and names.has("Sparks"), str(names.keys()))
	var mm_hidden := true
	for nm in ["MinimapIcon (1)", "PortalArrow"]:
		var n: Node3D = fx.call("node", nm)
		if n != null and n.visible:
			mm_hidden = false
	check("minimap-delen van het effect uit (het prefab tekent ze)", mm_hidden)
	# ScaleOnAwake: begint klein, na 1,0 s op schaal 4 (wereld), niet 16
	var root_node: Node3D = fx.call("node", "PortalBlue")
	var s0 := root_node.global_basis.get_scale().x
	for i in 90:
		await process_frame
	await create_timer(1.1).timeout
	var s1 := root_node.global_basis.get_scale().x
	check("ScaleOnAwake: eerst klein", s0 < 1.0, "(%.3f)" % s0)
	check("na 1 s wereldschaal 4 (niet 16)", absf(s1 - 4.0) < 0.05, "(%.3f)" % s1)
	# PortalLoop: lus aan het portaal, volume 0,2, 3D
	var loop: AudioStreamPlayer = null
	for c in portal.get_children():
		if c is AudioStreamPlayer and str(c.name).begins_with("pa_loop_"):
			loop = c
	check("PortalLoop speelt als lus aan het portaal", loop != null and loop.playing and str(loop.get("log_path")) == "" and loop.stream != null,
		str(loop.stream.resource_path if loop and loop.stream else ""))
	var e: Dictionary = loop.get("e") if loop else {}
	check("PortalLoop: volume 0,2, 3D min 5 max 200", loop != null and is_equal_approx(float(loop.get("base")), 0.2)
		and is_equal_approx(float(e.get("blend", 0)), 1.0) and is_equal_approx(float(e.get("min", 0)), 5.0)
		and is_equal_approx(float(e.get("max", 0)), 200.0))
	check("PortalLoop: de ogg (lus), geen wav", loop != null and not (loop.stream is AudioStreamWAV) and bool(loop.stream.get("loop")))
	# ver weg zachter (afzwakking van Unity, logaritmisch min / afstand)
	cam.global_position = portal.global_position + Vector3(0, 0, 100)
	await process_frame
	await process_frame
	var far_db := loop.volume_db if loop else 0.0
	cam.global_position = portal.global_position + Vector3(0, 0, 4)
	await process_frame
	await process_frame
	var near_db := loop.volume_db if loop else 0.0
	check("dichtbij luider dan op 100 m", near_db > far_db + 10.0, "(%.1f tegen %.1f dB)" % [near_db, far_db])
	spawner.queue_free()
	await process_frame
	check("lus stopt met het portaal", loop == null or not is_instance_valid(loop) or not loop.playing)
	print("TEST portal fx: %d PASS, %d FAIL" % [passed, failed])
	quit(0 if failed == 0 else 1)
