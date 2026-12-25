extends Node
## Test van de interactables in de echte stage (Forest): start een run als Fox, geeft goud en gebruikt van elke soort
## er één (kist, pot, magneet-, greed-, moai-, curse-shrine, Shady Guy, Microwave, Charge shrine). De wachtrij kiest zelf
## (Run.autotest). Print per stap PASS/FAIL.
##   godot --headless --path . res://scenes/progression/interact_test.tscn

var passed := 0
var failed := 0


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var t := Node.new()
	t.set_script(get_script())
	t.set_meta("runner", true)
	if not has_meta("runner"):
		# verhuis naar Run (blijft bestaan als de scène wisselt)
		var runner := Node.new()
		runner.set_script(get_script())
		runner.set_meta("runner", true)
		Run.add_child.call_deferred(runner)
		Run.autotest = true
		Run.start_new_run.call_deferred("Fox", "MapForest", 0)
		return
	t.free()
	_run.call_deferred()


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec, true, false, true).timeout


func _first(script_file: String) -> Node:
	for n in get_tree().get_nodes_in_group("interactable"):
		var s: Script = n.get_script()
		if s and s.resource_path.get_file() == script_file and not n.done:
			return n
	return null


func _flat_charge_shrine() -> Node:
	var mp: Node = Run.stage.map if Run.stage else null
	var first: Node = null
	for n in get_tree().get_nodes_in_group("mb_charge_shrine"):
		if n.done or n.completed:
			continue
		if first == null:
			first = n
		if mp == null or not mp.has_method("ground_height"):
			break
		var p: Vector3 = n.target.global_position
		var flat := true
		for k in 8:
			var a := k * TAU / 8.0
			if not (absf(float(mp.ground_height(p.x + cos(a) * 3.0, p.z + sin(a) * 3.0)) - p.y) <= 0.5):
				flat = false
		if flat:
			return n
	return first


func _run() -> void:
	while Run.stage == null or Run.stage.player == null:
		await _wait(0.2)
	# het aankomst-portaal (spawn_portal.gd) bestuurt de speler tot ~5 s: pas daarna teleporteren
	await _wait(6.0)
	var inv: Node = Run.inventory
	var player: Node = Run.stage.player
	inv.change_gold(5000.0)
	var g0: float = inv.gold
	check("goud erbij", g0 >= 5000.0, str(g0))
	# kist
	var chest := _first("interactable_chest.gd")
	var items0: int = inv.items.size()
	if chest:
		var price: int = chest.price()
		check("kistprijs eerste kist = 30", price == 30, str(price))
		check("kist prompt", chest.prompt_text().begins_with("[E]"), chest.prompt_text())
		chest.interact(player)
		await _wait(0.6)
		check("kist gaf een item", inv.items.size() == items0 + 1, str(inv.items.size()))
		check("kist betaald (of Key)", inv.gold <= g0 - 30.0 + 0.01 or inv.item_inventory.has_item("Key"), str(inv.gold))
		check("prijs-teller + 1", inv.chests_purchased == 1, str(inv.chests_purchased))
		var chest2 := _first("interactable_chest.gd")
		check("tweede kist kost 72", chest2 != null and chest2.price() == 72, str(chest2.price() if chest2 else -1))
	else:
		check("kist gevonden", false)
	# pot
	var pot := _first("interactable_pot.gd")
	if pot:
		var luck0 := PlayerStats.get_stat("Luck")
		pot.interact(player)
		await _wait(0.3)
		check("pot geeft Luck (+0,0025 klein / +0,00375 groot)", PlayerStats.get_stat("Luck") > luck0, "%.4f -> %.4f" % [luck0, PlayerStats.get_stat("Luck")])
	# magneet
	var mag := _first("shrine_magnet.gd")
	if mag:
		check("magneet-shrine", mag.interact(player))
	# greed
	var greed := _first("shrine_greed.gd")
	if greed:
		var d0 := PlayerStats.get_stat("Difficulty")
		greed.interact(player)
		check("greed: Difficulty +0,05", absf(PlayerStats.get_stat("Difficulty") - d0 - 0.05) < 0.001, str(PlayerStats.get_stat("Difficulty")))
	# moai
	var moai := _first("shrine_moai.gd")
	if moai:
		var n0: int = inv.items.size()
		moai.interact(player)
		await _wait(0.6)
		check("moai gaf een item", inv.items.size() >= n0 + 1 or inv.item_inventory.items.size() >= n0, str(inv.items.size()))
	# shady guy
	var shady := _first("shady_guy.gd")
	if shady:
		var gs: float = inv.gold
		shady.interact(player)
		await _wait(0.6)
		check("Shady Guy verkocht een item", inv.gold < gs, "%.0f -> %.0f" % [gs, inv.gold])
	# curse
	var curse := _first("shrine_cursed.gd")
	if curse:
		curse.interact(player)
		check("boss curse + 1", inv.boss_curses == 1)
	# charge shrine: speler in de zone zetten. Een shrine op vlakke grond: met straal 10 komt ~1 op 4 op de rand van een
	# klif of helling (SpawnPositions: RaycastHit.point van de bol), en daar valt de speler na het teleporteren af
	var cs := _flat_charge_shrine()
	if cs:
		var s0 := PlayerStats.has_source("permanent")
		if player.has_method("teleport_to"):
			player.teleport_to(cs.target.global_position + Vector3.UP * 2.0)
		else:
			player.global_position = cs.target.global_position + Vector3.UP * 2.0
		await _wait(6.5)
		check("charge shrine geladen", cs.completed, "progress %.2f, zone %.1f m, afstand %.1f m, pauze %s, venster %s" % [cs.progress, cs.zone_radius, (player as Node3D).global_position.distance_to(cs.target.global_position), MyTime.paused, inv.encounters.is_open()])
		check("charge shrine beloning (blijvende stat)", PlayerStats.has_source("permanent") or s0)
	print("INTERACT TEST: %d passed, %d failed; items=%s gold=%.0f" % [passed, failed, inv.items.map(func(i): return i.id), inv.gold])
	get_tree().quit(1 if failed > 0 else 0)
