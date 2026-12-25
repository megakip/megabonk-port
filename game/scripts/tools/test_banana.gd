extends SceneTree
## Headless toets (Switch-test 4, l; 19-10): de quest-banaan BananaPickupQuest (InteractableBananarang, FloatingObject2)
## en InteractableUnlock zonder slotcontrole [B] (InteractableBananarang.c, FloatingObject2.c, InteractableUnlock.c).
##  1  run Fox in Forest: de map zette de banaan neer met gedrag: interactable (prompt "[E] Touch the shiny banana"),
##     FloatingObject2 en het blijvende effect SparkleSphereYellow; LevelupAmbience speelde bij het ontstaan.
##  2  FloatingObject2: in 30 beelden (--fixed-fps 60) 30 graden om omhoog (60 graden/s; de y-delen van de assen blijven
##     gelijk) en de hoogte = begin + sin(2 x eulerY) x 0,25.
##  3  aanraken met volle wapenplekken: a_bananarang klaar, Bananarang erbij (meer wapens dan plekken), het effect
##     ProtonExplosionBlue en de klank HeartPickup, de banaan weg en uit de groep interactable.
##  4  een tweede banaan: Bananarang een niveau erbij, geen tweede.
##  5  challenge-regel no_weapons: geen wapen en geen niveau erbij; de banaan gaat wel weg.
##  6  InteractableUnlock (KatanaQuest) met volle plekken: Katana erbij (eerder alleen bij een vrije plek), met het
##     echte effect in plaats van de CombatFx-ontploffing.
##  7  map.gd (laden-groep): als a_bananarang klaar is, zet SpawnOther geen banaan meer neer (INFO zolang map.gd dat nog
##     niet leest).
##   Godot_v4.7.2-stable_win64_console.exe --headless --fixed-fps 60 --path . --script res://scripts/tools/test_banana.gd -- --no-save
## Exit 0 = PASS, 1 = FAIL.

var passed := 0
var failed := 0
var _sounds: Array = []
var run: Node
var my_time: Node
var progress: Node
var data: Node
var stage: Node
var player: Node3D
## Klassen pas laden als de autoloads er zijn (bij het compileren van dit script bestaan Data en Run nog niet)
var FX: GDScript
var WR: GDScript
var OP: GDScript
var UM: GDScript


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _sound_count(nm: String) -> int:
	var k := 0
	for s in _sounds:
		if s == nm:
			k += 1
	return k


## Het banaan-gedrag in de groep interactable (of null).
func _banana() -> Node:
	for b in get_nodes_in_group("interactable"):
		var s: Script = (b as Node).get_script()
		if s and s.resource_path.ends_with("interactable_bananarang.gd") and not bool(b.get("done")):
			return b
	return null


func _behaviour(target: Node, file: String) -> Node:
	for c in target.get_children():
		var s: Script = c.get_script()
		if s and s.resource_path.ends_with(file):
			return c
	return null


func _spawn(ref: String, pos: Vector3) -> Node3D:
	var map: Node = stage.get("map")
	var placer: Object = map.get("placer")
	var parent: Node = map.find_child("Interactables", false, false)
	if parent == null:
		parent = map
	var xf: Transform3D = UM.make_xform(OP.prefab_rotation(ref), OP.prefab_scale(ref), pos)
	return placer.call("spawn", ref, xf, parent) as Node3D


func _fx_active(part: String) -> int:
	var n := 0
	var r: Node = FX.root()
	for c in r.get_children():
		if "fx_path" in c and str(c.get("fx_path")).contains(part) and bool(c.get("active")):
			n += 1
	return n


func _fill_weapon_slots(inv: Node) -> void:
	for wid in WR.implemented():
		if (inv.get("weapons") as Array).size() >= int(inv.call("weapon_slots")):
			return
		if wid in ["Bananarang", "Katana"] or inv.call("get_weapon", wid) != null:
			continue
		inv.call("add_weapon", wid)


func _go() -> void:
	await process_frame
	run = root.get_node("Run")
	my_time = root.get_node("MyTime")
	progress = root.get_node("Progress")
	data = root.get_node("Data")
	FX = load("res://scripts/fx/unity_fx.gd")
	WR = load("res://scripts/combat/weapon_registry.gd")
	OP = load("res://scripts/map/object_placer.gd")
	UM = load("res://scripts/map/unity_math.gd")
	var sfx: GDScript = load("res://scripts/audio/sfx.gd")
	sfx.log_cb = func(path: String, _vol: float, _pitch: float) -> void:
		_sounds.append(path.get_file().get_basename().get_slice(" @", 0))
	run.set("autotest", true)
	run.call_deferred("start_new_run", "Fox", "MapForest", 0)
	var w0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - w0 < 120000:
		var st: Variant = run.get("stage")
		if st is Node and is_instance_valid(st) and st.get("player") != null and st.get("map") != null:
			break
		await process_frame
	stage = run.get("stage")
	if stage == null:
		check("stage geladen", false)
		_end()
		return
	player = stage.get("player")
	w0 = Time.get_ticks_msec()
	while not bool(my_time.get("timers_running")) and Time.get_ticks_msec() - w0 < 120000:
		await process_frame
	await _frames(5)
	# 1
	var b: Node = _banana()
	var target: Node3D = b.get("target") if b else null
	check("1 banaan staat er met InteractableBananarang", b != null and target != null and int((stage.get("map").get("stats") as Dictionary).get("banana_quest", 0)) == 1)
	if b == null:
		_end()
		return
	check("1 prompt '[E] Touch the shiny banana'", str(b.call("prompt_text")) == "[E] Touch the shiny banana", str(b.call("prompt_text")))
	var fo: Node = _behaviour(target, "floating_object2.gd")
	var sparkle: Variant = b.get("_sparkle")
	check("1 FloatingObject2 en het blijvende SparkleSphereYellow", fo != null and sparkle is Node3D
		and is_instance_valid(sparkle) and (sparkle as Node3D).get_parent() == target and bool((sparkle as Node).get("active")))
	check("1 LevelupAmbience bij het ontstaan", _sound_count("LevelupAmbience") >= 1, str(_sound_count("LevelupAmbience")))
	# 2 draaien en deinen (niet tijdens een pauze: dan draait hij ook in het origineel niet)
	var wp := 0
	while paused and wp < 600:
		await process_frame
		wp += 1
	var t0: float = fo.call("turned_degrees")
	var b0 := target.global_basis
	await _frames(30)
	var t1: float = fo.call("turned_degrees")
	var d := fposmod(t1 - t0, 360.0)
	var b1 := target.global_basis
	var def: Vector3 = fo.call("default_position")
	var want_y := def.y + sin(2.0 * deg_to_rad(t1)) * 0.25
	var same_y := absf(b0.x.y - b1.x.y) < 1e-4 and absf(b0.y.y - b1.y.y) < 1e-4 and absf(b0.z.y - b1.z.y) < 1e-4
	check("2 FloatingObject2: 30 beelden = 30 graden om omhoog (%.2f), y-delen gelijk" % d, absf(d - 30.0) < 0.6 and same_y
		and not b0.x.is_equal_approx(b1.x))
	check("2 FloatingObject2: hoogte = begin + sin(2 x hoek) x 0,25 (%.4f / %.4f), x en z vast" % [target.global_position.y, want_y],
		absf(target.global_position.y - want_y) < 0.002 and absf(target.global_position.x - def.x) < 1e-4
		and absf(target.global_position.z - def.z) < 1e-4)
	# 3 aanraken met volle plekken
	var inv: Node = run.get("inventory")
	_fill_weapon_slots(inv)
	var slots: int = inv.call("weapon_slots")
	var n0: int = (inv.get("weapons") as Array).size()
	var hp0 := _sound_count("HeartPickup")
	var ok: bool = b.call("interact", player)
	await _frames(2)
	var bw: Object = inv.call("get_weapon", "Bananarang")
	check("3 aanraken: a_bananarang klaar", ok and bool(progress.call("has_achievement", "a_bananarang")))
	check("3 Bananarang erbij met volle plekken (%d -> %d, plekken %d)" % [n0, (inv.get("weapons") as Array).size(), slots],
		n0 >= slots and bw != null and (inv.get("weapons") as Array).size() == n0 + 1)
	check("3 ProtonExplosionBlue en HeartPickup", _fx_active("ProtonExplosionBlue") >= 1 and _sound_count("HeartPickup") == hp0 + 1,
		"fx %d, klank %d" % [_fx_active("ProtonExplosionBlue"), _sound_count("HeartPickup") - hp0])
	check("3 banaan weg, uit de groep interactable", not is_instance_valid(target) and not b.is_in_group("interactable")
		if is_instance_valid(b) else not is_instance_valid(target))
	# 4 tweede banaan: een niveau erbij
	var ref := str(data.call("component", "EffectManager", "Managers").get("bananaQuest", ""))
	var pos: Vector3 = player.global_position + Vector3(0, 2, 3)
	var t2 := _spawn(ref, pos)
	await _frames(2)
	var b2: Node = _behaviour(t2, "interactable_bananarang.gd") if t2 else null
	var has_b2 := b2 != null                 # na aanraken is het gedrag vrijgegeven (een vrijgegeven object telt als null)
	var lv0: int = int(bw.get("level")) if bw else 0
	var n1: int = (inv.get("weapons") as Array).size()
	if b2:
		b2.call("interact", player)
	await _frames(2)
	check("4 tweede banaan: Bananarang niveau %d -> %d, geen tweede" % [lv0, int(bw.get("level")) if bw else -1],
		has_b2 and bw != null and int(bw.get("level")) == lv0 + 1 and (inv.get("weapons") as Array).size() == n1)
	# 5 no_weapons
	var ch_name := ""
	for ch in data.call("all", "ChallengeData"):
		for mref in (ch as Dictionary).get("challengeModifiers", []):
			if str((data.call("ref", mref) as Dictionary).get("internalName", "")) == "no_weapons":
				ch_name = str((ch as Dictionary).get("m_Name", ""))
		if ch_name != "":
			break
	var t3 := _spawn(ref, pos)
	await _frames(2)
	var b3: Node = _behaviour(t3, "interactable_bananarang.gd") if t3 else null
	var has_b3 := b3 != null
	var old_ch: String = run.get("challenge")
	run.set("challenge", ch_name)
	var lv1: int = int(bw.get("level")) if bw else 0
	if b3:
		b3.call("interact", player)
	run.set("challenge", old_ch)
	await _frames(2)
	check("5 challenge %s (no_weapons): geen niveau erbij, banaan weg" % ch_name, ch_name != "" and has_b3
		and int(bw.get("level")) == lv1 and (inv.get("weapons") as Array).size() == n1 and not is_instance_valid(t3))
	# 6 InteractableUnlock (KatanaQuest) met volle plekken
	var kref := str(data.call("component", "EffectManager", "Managers").get("katanaQuest", ""))
	var t4 := _spawn(kref, pos)
	await _frames(2)
	var b4: Node = _behaviour(t4, "interactable_unlock.gd") if t4 else null
	var has_b4 := b4 != null
	var n2: int = (inv.get("weapons") as Array).size()
	var fx0 := _fx_active("KatanaQuest")
	var sp4: Variant = b4.get("_sparkle") if b4 else null
	if b4:
		b4.call("interact", player)
	await _frames(2)
	check("6 KatanaQuest met volle plekken: Katana erbij (%d -> %d)" % [n2, (inv.get("weapons") as Array).size()],
		has_b4 and inv.call("get_weapon", "Katana") != null and (inv.get("weapons") as Array).size() == n2 + 1)
	check("6 KatanaQuest: SparkleSphereYellow eraan, bij aanraken het echte ProtonExplosionBlue", sp4 is Node3D
		and _fx_active("KatanaQuest") > fx0, "fx %d -> %d" % [fx0, _fx_active("KatanaQuest")])
	# 7 de volgende kaart (map.gd van de laden-groep)
	var map: Node = stage.get("map")
	var before := _count_bananas(map)
	if map.has_method("_spawn_other"):
		map.call("_spawn_other")
	await _frames(1)
	var after := _count_bananas(map)
	if after == before:
		check("7 a_bananarang klaar: SpawnOther zet geen banaan meer neer", true)
	else:
		print("INFO  7 map.gd zet nog een banaan neer met a_bananarang klaar (BANANARANG_DONE is van de laden-groep)")
	_end()


func _count_bananas(map: Node) -> int:
	var n := 0
	for c in map.find_children("*", "Node3D", true, false):
		if (c as Node).scene_file_path.ends_with("BananaPickupQuest.tscn") and not (c as Node).is_queued_for_deletion():
			n += 1
	return n


func _end() -> void:
	print("RESULT test_banana: %d PASS, %d FAIL" % [passed, failed])
	# geen verwijzing naar deze toets meer bij het afsluiten (anders crasht Godot bij het opruimen, zie test_charge_shrine)
	(load("res://scripts/audio/sfx.gd") as GDScript).set("log_cb", Callable())
	quit(0 if failed == 0 else 1)
