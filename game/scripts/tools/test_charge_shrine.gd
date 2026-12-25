extends SceneTree
## Charge Shrine zoals het origineel (Switch-test 19-10): klanken, eind-effect, ScoreUi-melding, slapen; plus de Beacon-
## genezingszone en de echte effecten van de Magnet- en Cursed-shrine (geen platte CombatFx-ring meer).
##   Godot_v4.7.2-stable_win64_console.exe --headless --fixed-fps 60 --path . --script res://scripts/tools/test_charge_shrine.gd -- --no-save
## Een run als Fox in Forest (Run.autotest: het beloningsscherm kiest zelf). Wat getoetst wordt [B] ChargeShrine.c:
##  - binnenkomen: shrine_start 0,4 en de lus shrine_loop (volume 1, toonhoogte 0,5 + lading); weglopen: shrine_abort
##    0,55 en de lus uit; terug: opnieuw start en lus;
##  - klaar: shrine_complete 0,38, het echte ChargeShrineFinishFx in de zone-kleur, 0,2 s later Player_Score en een
##    ScoreUi-melding '+1' 'Shrine charged!'; geen HollowCircle-ring en geen tekst boven de shrine;
##  - de klaar-klank speelt door terwijl het beloningsscherm de boom pauzeert;
##  - ver weg slaapt een shrine (_process uit), een teleport maakt hem wakker; klaar = slapen;
##  - Beacon: HealZone-deeltjes en de lus Aura op de shrine, geen groene ring;
##  - Magnet: ShrineActivated-effect en klank; Cursed: ImpactFx en MagicZoneRed (lus), geen ring.
## Exit code 0 = alles PASS. Tijden in speltijd (MyTime) en beelden, niet in seconden van de pc.

const FINISH_FX := "ChargeShrineFinishFx"
const RING_TEX := "HollowCircle @1113"       # de platte ring van CombatFx.ring (32 x 32 px)

var passed := 0
var failed := 0
var _sounds: Array = []       # [speltijd, naam, volume, toonhoogte]
var _popups: Array = []       # Events.popup_text
var run: Node
var my_time: Node
var stage: Node
var player: Node3D
var _popup_cb: Callable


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


## Wacht tot cond() waar is, hooguit max_game s speltijd (en hooguit 4 x zoveel beelden).
func _until(cond: Callable, max_game: float) -> bool:
	var t0: float = my_time.get("time")
	var f := 0
	while not cond.call():
		await process_frame
		f += 1
		if float(my_time.get("time")) - t0 > max_game and f > 10 or f > int(max_game * 240.0) + 60:
			return bool(cond.call())
	return true


func _sound_count(nm: String) -> int:
	var k := 0
	for s in _sounds:
		if s[1] == nm:
			k += 1
	return k


func _last_sound(nm: String) -> Array:
	for i in range(_sounds.size() - 1, -1, -1):
		if _sounds[i][1] == nm:
			return _sounds[i]
	return []


func _go() -> void:
	await process_frame
	run = root.get_node("Run")
	my_time = root.get_node("MyTime")
	var sfx: GDScript = load("res://scripts/audio/sfx.gd")
	sfx.log_cb = func(path: String, vol: float, pitch: float) -> void:
		_sounds.append([float(my_time.get("time")), path.get_file().get_basename().get_slice(" @", 0), snappedf(vol, 0.001), snappedf(pitch, 0.001)])
	_popup_cb = func(text: String, _p: Vector3, _c: Color) -> void: _popups.append(text)
	root.get_node("Events").connect("popup_text", _popup_cb)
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
	# het aankomst-portaal zet de speler nog een paar seconden (teleport_to); daarna pas meten
	var tw: float = my_time.get("time")
	while float(my_time.get("time")) - tw < 3.0:
		await process_frame
	await _test_sleep()
	var cs := _flat_shrine()
	if cs == null:
		check("vlakke charge shrine gevonden", false)
		_end()
		return
	# init() zet het eind-effect en de HealZone vooraf om (UnityFx.warm, tijdens het laden), niet pas bij het klaar komen
	var fx_u: GDScript = load("res://scripts/fx/unity_fx.gd")
	var defs: Dictionary = fx_u.get("_defs")
	for fx_key in ["GameObject:ChargeShrineFinishFx@sharedassets1.assets#3961", "GameObject:ChargeShrine@sharedassets2.assets#663|HealZone"]:
		var fx_path: String = fx_u.call("path_of", fx_key)
		check("vooraf omgezet: %s" % fx_key.get_slice("@", 0).get_slice(":", 1) + ("|HealZone" if fx_key.contains("|") else ""),
			fx_path != "" and defs.has(fx_path), fx_path)
	await _test_charge(cs)
	await _test_beacon()
	await _test_magnet_cursed()
	_end()


func _end() -> void:
	print("CHARGE SHRINE TEST: %d passed, %d failed" % [passed, failed])
	# geen verwijzing naar deze toets meer bij het afsluiten (anders crasht Godot bij het opruimen)
	(load("res://scripts/audio/sfx.gd") as GDScript).set("log_cb", Callable())
	var ev: Node = root.get_node_or_null("Events")
	if ev and _popup_cb.is_valid() and ev.is_connected("popup_text", _popup_cb):
		ev.disconnect("popup_text", _popup_cb)
	quit(1 if failed > 0 else 0)


func _shrines() -> Array:
	return get_nodes_in_group("mb_charge_shrine")


func _flat_shrine() -> Node:
	var mp: Node = stage.get("map")
	for n in _shrines():
		if n.done or n.completed:
			continue
		var p: Vector3 = n.target.global_position
		var flat := true
		for k in 8:
			var a := k * TAU / 8.0
			if not (absf(float(mp.ground_height(p.x + cos(a) * 3.0, p.z + sin(a) * 3.0)) - p.y) <= 0.5):
				flat = false
		if flat:
			return n
	return null


## Ver weg slapen (de wekker maakt ze af en toe een beeld wakker), een teleport maakt wakker.
func _test_sleep() -> void:
	var far: Array = []
	for n in _shrines():
		var d: float = Vector2(n.target.global_position.x - player.global_position.x, n.target.global_position.z - player.global_position.z).length()
		if d > n.zone_radius + 150.0:
			far.append(n)
	var awake := 0
	var tele := [0]
	var cb := func() -> void: tele[0] += 1
	player.connect("teleported", cb)
	for f in 120:
		await process_frame
		for n in far:
			if n.is_processing():
				awake += 1
	player.disconnect("teleported", cb)
	var frac := float(awake) / float(maxi(far.size() * 120, 1))
	check("ver weg: shrines slapen (_process meestal uit)", far.size() > 0 and frac < 0.15,
		"%d shrines >150 m buiten de zone, %.1f %% van de beelden wakker, %d teleports" % [far.size(), frac * 100.0, tele[0]])
	if far.is_empty():
		return
	var any_asleep := false
	for n in far:
		if n.sleeping and not n.is_processing():
			any_asleep = true
	check("ver weg: er slaapt er nu een", any_asleep)
	var s: Node = far[0]
	for n in far:
		if n.sleeping:
			s = n
	player.call("teleport_to", s.target.global_position + Vector3(s.zone_radius + 30.0, 2.0, 0.0))
	check("teleport: de shrine is meteen wakker", not s.sleeping and s.is_processing())
	await _frames(3)
	check("dichtbij (30 m buiten de zone): wakker", not s.sleeping and s.is_processing(), "slaapt %s" % s.sleeping)


func _loop_of(cs: Node) -> AudioStreamPlayer:
	var l: Variant = cs.get("_loop")
	return l as AudioStreamPlayer if l is AudioStreamPlayer and is_instance_valid(l) else null


func _test_charge(cs: Node) -> void:
	var sp: Vector3 = cs.target.global_position
	_sounds.clear()
	_popups.clear()
	player.call("teleport_to", sp + Vector3.UP * 2.0)
	var ok := await _until(func() -> bool: return bool(cs.charging), 1.0)
	check("in de zone: laden begint", ok)
	await _frames(2)
	var st := _last_sound("shrine_start")
	check("binnenkomen: shrine_start 0,4", not st.is_empty() and absf(float(st[2]) - 0.4) < 0.01, str(st))
	var loop := _loop_of(cs)
	check("binnenkomen: lus shrine_loop speelt", loop != null and loop.playing and loop.stream != null and loop.stream.resource_path.get_file().begins_with("shrine_loop"))
	if loop:
		var expect: float = 0.5 + float(cs.progress)
		check("lus: toonhoogte 0,5 + lading", absf(loop.pitch_scale - expect) < 0.03, "%.3f, verwacht %.3f" % [loop.pitch_scale, expect])
	await _until(func() -> bool: return float(cs.progress) > 0.45, 6.0)
	if loop:
		var expect2: float = 0.5 + float(cs.progress)
		check("lus: toonhoogte stijgt met de lading", loop.pitch_scale > 0.9 and absf(loop.pitch_scale - expect2) < 0.03, "%.3f bij lading %.2f" % [loop.pitch_scale, cs.progress])
	# weglopen
	player.call("teleport_to", sp + Vector3(cs.zone_radius + 25.0, 2.0, 0.0))
	await _until(func() -> bool: return not bool(cs.charging), 1.0)
	await _frames(2)
	var ab := _last_sound("shrine_abort")
	check("weglopen: shrine_abort 0,55", not ab.is_empty() and absf(float(ab[2]) - 0.55) < 0.01, str(ab))
	check("weglopen: lus uit", loop == null or not loop.playing)
	check("weglopen: lading zakt (shrine slaapt niet)", not cs.sleeping)
	await _until(func() -> bool: return float(cs.progress) < 0.3, 4.0)
	var starts := _sound_count("shrine_start")
	player.call("teleport_to", sp + Vector3.UP * 2.0)
	await _until(func() -> bool: return bool(cs.charging), 1.0)
	await _frames(2)
	check("terug: opnieuw shrine_start", _sound_count("shrine_start") == starts + 1)
	loop = _loop_of(cs)
	check("terug: lus speelt weer", loop != null and loop.playing)
	# klaar
	ok = await _until(func() -> bool: return bool(cs.completed), 8.0)
	check("klaar", ok, "lading %.2f" % cs.progress)
	var t_done: float = my_time.get("time")
	await process_frame
	var cp := _last_sound("shrine_complete")
	check("klaar: shrine_complete 0,38", not cp.is_empty() and absf(float(cp[2]) - 0.38) < 0.01, str(cp))
	check("klaar: lus uit", loop == null or not loop.playing)
	# het echte eind-effect in de zone-kleur
	var zc: Color = cs.zone_color
	var fx_ok := false
	var col_ok := false
	for c in stage.get_children():
		if str(c.name).contains("Fx_" + FINISH_FX) and bool(c.get("active")) and (c as Node3D).global_position.distance_to(sp) < 0.5:
			fx_ok = true
			for u in c.get("units"):
				if int(u.get("node", -1)) == 0:
					var m: ShaderMaterial = u.get("own_mat")
					if m:
						var cc: PackedVector4Array = m.get_shader_parameter("col_const")
						col_ok = cc.size() > 0 and (Vector4(zc.r, zc.g, zc.b, 1.0) - cc[0]).length() < 1e-4
	check("klaar: ChargeShrineFinishFx speelt op de shrine", fx_ok)
	check("klaar: wortel-systeem in de zone-kleur", col_ok, str(zc))
	check("klaar: geen platte ring (CombatFx)", _rings_near(sp, 8.0) == 0, "ringen %d" % _rings_near(sp, 8.0))
	# 0,2 s later: Player_Score en de ScoreUi-melding '+1'
	await _until(func() -> bool: return _sound_count("Player_Score") > 0, 1.0)
	var ps := _last_sound("Player_Score")
	var dt_ps: float = float(ps[0]) - t_done if not ps.is_empty() else -1.0
	check("0,2 s na klaar: Player_Score", not ps.is_empty() and dt_ps > 0.15 and dt_ps < 0.4, "%.3f s" % dt_ps)
	check("ScoreUi: kop '+1' en 'Shrine charged!'", _score_entry("+1", "Shrine charged"))
	check("geen tekst boven de shrine", not _popups.any(func(t: String) -> bool: return t.contains("charged")), str(_popups))
	# beloningsscherm pauzeert de boom: de klaar-klank loopt door
	var paused_seen := await _until(func() -> bool: return bool(my_time.get("paused")), 2.0)
	var voice := _pool_voice("shrine_complete")
	check("in de pauze (beloningsscherm) speelt shrine_complete door", paused_seen and voice != null and voice.playing and not voice.stream_paused,
		"pauze %s, stem %s" % [paused_seen, "geen" if voice == null else "playing=%s stream_paused=%s" % [voice.playing, voice.stream_paused]])
	await _until(func() -> bool: return not bool(my_time.get("paused")) and bool(cs.reward_given), 5.0)
	await _frames(5)
	check("klaar en beloond: shrine slaapt (_process uit)", cs.sleeping and not cs.is_processing())


func _rings_near(p: Vector3, r: float) -> int:
	var k := 0
	for mi in stage.find_children("*", "MeshInstance3D", true, false):
		var m3: Material = (mi as MeshInstance3D).material_override
		if m3 is StandardMaterial3D and (m3 as StandardMaterial3D).albedo_texture and (mi as Node3D).is_visible_in_tree():
			if (m3 as StandardMaterial3D).albedo_texture.resource_path.get_file().begins_with(RING_TEX) and (mi as Node3D).global_position.distance_to(p) < r:
				k += 1
	return k


func _score_entry(header: String, desc: String) -> bool:
	var ui: Node = get_first_node_in_group("mb_score_ui")
	if ui == null:
		return false
	for q in ui.get("_queue"):
		if str(q.get("header", "")) == header and str(q.get("desc", "")).contains(desc):
			return true
	for e in ui.get("_entries"):
		var sl: Variant = e.get("score_lab")
		var dl: Variant = e.get("desc_lab")
		if sl is Object and dl is Object and str(sl.get("text")) == header and str(dl.get("text")).contains(desc):
			return true
	return false


func _pool_voice(nm: String) -> AudioStreamPlayer:
	var sfxn: Node = root.get_node_or_null("Sfx")
	if sfxn == null:
		return null
	for c in sfxn.get_children():
		if c is AudioStreamPlayer and (c as AudioStreamPlayer).stream != null and (c as AudioStreamPlayer).playing:
			if (c as AudioStreamPlayer).stream.resource_path.get_file().begins_with(nm):
				return c
	return null


## Beacon: de genezingszone van het prefab (HealZone) in plaats van de groene ring.
func _test_beacon() -> void:
	var inv: Node = run.get("inventory")
	inv.call("add_item", "Beacon")
	var cs := _flat_shrine()
	if cs == null:
		check("Beacon: tweede vlakke shrine", false)
		return
	var sp: Vector3 = cs.target.global_position
	player.call("teleport_to", sp + Vector3.UP * 2.0)
	var ok := await _until(func() -> bool: return bool(cs.completed), 10.0)
	await _frames(3)
	check("Beacon: shrine klaar en genezingszone aan", ok and bool(cs.heal_zone))
	var hz: Node3D = null
	for c in stage.get_children():
		if str(c.name).contains("Fx_HealZone") and bool(c.get("active")) and (c as Node3D).global_position.distance_to(sp) < 1.0:
			hz = c
	check("Beacon: HealZone-deeltjes op de shrine", hz != null)
	if hz:
		var sc := hz.global_basis.get_scale().x * 0.2
		check("Beacon: maat = straal 8 + 2a (a = 1)", absf(sc - 10.0) < 0.05, "%.2f" % sc)
		var aura: AudioStreamPlayer = null
		for v in hz.get_children():
			if v is AudioStreamPlayer and (v as AudioStreamPlayer).stream and (v as AudioStreamPlayer).stream.resource_path.get_file().begins_with("Aura"):
				aura = v
		check("Beacon: lus Aura speelt", aura != null and aura.playing)
	check("Beacon: geen groene ring", _rings_near(sp, 12.0) == 0)
	await _until(func() -> bool: return not bool(my_time.get("paused")), 5.0)


func _first(script_file: String) -> Node:
	for n in get_nodes_in_group("interactable"):
		var s: Script = n.get_script()
		if s and s.resource_path.get_file() == script_file and not n.done:
			return n
	return null


## Een shrine van dit prefab naast de speler zetten (de kaart heeft er niet altijd een).
func _place(ref: String, beh: String, off: Vector3) -> Node:
	var bh: GDScript = load("res://scripts/stage/behaviours.gd")
	var inst: Node3D = bh.call("instance", ref)
	if inst == null:
		return null
	var mp: Node = stage.get("map")
	mp.add_child(inst)
	var p := player.global_position + off
	var h: float = mp.ground_height(p.x, p.z)
	inst.global_position = Vector3(p.x, h if not is_nan(h) else p.y, p.z)
	bh.call("attach", inst)
	return inst.get_node_or_null(beh)


func _test_magnet_cursed() -> void:
	var mg := _first("shrine_magnet.gd")
	if mg == null:
		mg = _place("GameObject:MagnetShrine@sharedassets1.assets#3066", "mb_InteractableShrineMagnet", Vector3(30, 0, 0))
	if mg:
		_sounds.clear()
		var p: Vector3 = mg.target.global_position
		mg.interact(player)
		await _frames(3)
		var fx := _fx_near("Fx_ShrineActivated", p, 12.0)
		check("Magnet: ShrineActivated-effect speelt", fx != null)
		check("Magnet: klank retro_shoot_skull", _sound_count("retro_shoot_skull") >= 1, str(_sounds))
		check("Magnet: geen platte ring", _rings_near(p, 10.0) == 0)
	else:
		check("Magnet-shrine gevonden", false)
	var cu := _first("shrine_cursed.gd")
	if cu == null:
		cu = _place("GameObject:CursedShrine@sharedassets1.assets#3204", "mb_InteractableShrineCursed", Vector3(-30, 0, 0))
	if cu:
		_sounds.clear()
		var p2: Vector3 = cu.target.global_position
		cu.interact(player)
		await _frames(3)
		check("Cursed: ImpactFx speelt", _fx_near("Fx_ImpactFx", p2, 12.0) != null)
		var zone: Node3D = null
		for c in cu.target.get_children():
			if str(c.name).contains("Fx_MagicZoneRed") and bool(c.get("active")):
				zone = c
		check("Cursed: MagicZoneRed blijft aan (lus)", zone != null)
		check("Cursed: klanken CursedShrineActivate en CursedShrineLoop", _sound_count("CursedShrineActivate") >= 1 and _sound_count("CursedShrineLoop") >= 1, str(_sounds))
		check("Cursed: geen platte ring", _rings_near(p2, 10.0) == 0)
	else:
		check("Cursed-shrine gevonden", false)
	# Greed: ShrineActivated (retro_shoot_skull) en LocalSmoke (GreedActivate) staan in het prefab uit; interact zet ze aan
	var gr := _first("shrine_greed.gd")
	if gr == null:
		gr = _place("GameObject:GreedShrine@sharedassets2.assets#438", "mb_InteractableShrineGreed", Vector3(0, 0, 30))
	if gr:
		_sounds.clear()
		var p3: Vector3 = gr.target.global_position
		gr.interact(player)
		await _frames(1)
		var greed_fx := 0
		for c in stage.get_children():       # het effect heeft hier (nog) geen vaste naam: een actief effect op de shrine
			if c is Node3D and c.get("active") != null and bool(c.get("active")) and (c as Node3D).global_position.distance_to(p3) < 12.0:
				greed_fx += 1
		check("Greed: ShrineActivated-effect speelt", greed_fx >= 1, "(%d)" % greed_fx)
		await _frames(2)
		check("Greed: klanken retro_shoot_skull en GreedActivate", _sound_count("retro_shoot_skull") >= 1 and _sound_count("GreedActivate") >= 1, str(_sounds))
	else:
		check("Greed-shrine gevonden", false)


func _fx_near(prefix: String, p: Vector3, r: float) -> Node3D:
	for c in stage.get_children():
		if str(c.name).contains(prefix) and c is Node3D and c.get("active") != null and bool(c.get("active")) and (c as Node3D).global_position.distance_to(p) < r:
			return c
	return null
