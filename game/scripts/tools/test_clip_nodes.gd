extends SceneTree
## Headless toets: Euler-curves op nodes die geen bot zijn (scripts/core/clip_euler.gd, diagnose test 4 punt o en e).
## Fout die dit vangt (Switch-test 4, 19-10): het skateboard van Calcium stond in Idle, Cruise en Push op zijn kant (120°
## fout) en in Grinding ondersteboven (179°), ook in het menu; zo ook Sword (1) van Sir Oofie, SurfSword, Shield (1) en
## RailAxe. clip_euler.fix() sloeg alles over dat geen bot van het Skeleton3D is.
##  1  alle 21 personages, zoals het menu ze laadt (player_renderer.gd _load_model): elke rotatie-track van een node die
##     geen bot is en een Euler-curve heeft (AnimationEuler-json) ligt op elk sleutelbeeld < 1° van de json; telt de tracks
##     (Skateboard 4, Sword (1), SurfSword, Shield (1), RailAxe, Staff van Fox).
##  2  Calcium: de dunne as van het bord staat omhoog (|cos| > 0,95) in A_Idle, A_Cruise en A_Push, op 0, 1/3 en 2/3 van
##     de clip; ook in het menu-idle (het model zoals menu_world.gd het neerzet, na een paar beelden afspelen).
##  3  zelfcontrole: dezelfde meting op de FBX zonder fix geeft het bord op zijn kant (de toets ziet de fout echt).
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_clip_nodes.gd -- --no-save
## Exit 0 = PASS, 1 = FAIL.

const PR_PATH := "res://scripts/player/player_renderer.gd"
const CALCIUM_FBX := "res://assets/mb/models/Calcium/Calcium.fbx"
const MAX_DEG := 1.0
const UP_COS := 0.95

var Data: Variant
var _fails := 0
var _passes := 0


func _initialize() -> void:
	Data = root.get_node("Data")
	_run.call_deferred()


func _ok(what: String, cond: bool, detail := "") -> void:
	print("[clip-nodes] %s %s%s" % ["ok  " if cond else "FAIL", what, "" if detail == "" else "  (" + detail + ")"])
	if cond:
		_passes += 1
	else:
		_fails += 1


func _frames(n: int) -> void:
	for i in n:
		await process_frame


## Een renderer zoals menu_world.show_character hem maakt (alleen het model, geen speler).
func _renderer(cd: Dictionary) -> Node3D:
	var r := Node3D.new()
	r.set_script(load(PR_PATH))
	root.add_child(r)
	r.call("_load_model", cd)
	return r


func _run() -> void:
	await _frames(2)
	var by_prefab := {}
	for cd: Dictionary in Data.all("CharacterData"):
		by_prefab[Data.ref_name(str(cd.get("prefab", "")))] = cd
	var map: Dictionary = Data.load_json("res://data/_unity/character_controllers.json", {})
	var counted := {}
	var total := 0
	var worst := 0.0
	var worst_at := ""
	for prefab: String in map:
		if not by_prefab.has(prefab):
			continue
		var r := _renderer(by_prefab[prefab])
		var ap: AnimationPlayer = r.get("anim")
		var animator: Variant = r.get("animator")
		if ap == null or animator == null:
			_ok("%s: model en animator geladen" % prefab, false)
			r.queue_free()
			await process_frame
			continue
		var skel: Skeleton3D = null
		var sks := (r.get("model") as Node).find_children("*", "Skeleton3D", true, false)
		if not sks.is_empty():
			skel = sks[0]
		var seen := {}
		for s: Dictionary in animator.get("states"):
			var clip := str(s.get("clip", ""))
			if clip == "" or seen.has(clip) or not ap.has_animation(clip):
				continue
			seen[clip] = true
			var j: Variant = Data.load_json("res://data/_unity/AnimationEuler/%s @%d.json" % [clip, Data.ref_path_id(str(s.get("ref", "")))])
			if not (j is Dictionary):
				continue
			var fps := float((j as Dictionary).get("fps", 30.0))
			var a := ap.get_animation(clip)
			var bones: Dictionary = (j as Dictionary).get("bones", {})
			for nm: String in bones:
				if skel != null and skel.find_bone(nm) >= 0:
					continue
				for t in a.get_track_count():
					var p := str(a.track_get_path(t))
					if p.contains(":") or p.get_file() != nm or a.track_get_type(t) != Animation.TYPE_ROTATION_3D:
						continue
					var keys: Array = bones[nm]
					var bad := 0.0
					for i in keys.size():
						var k: Array = keys[i]
						var want := Quaternion(k[0], k[1], k[2], k[3]).normalized()
						var got := a.rotation_track_interpolate(t, minf(i / fps, a.length))
						bad = maxf(bad, rad_to_deg(want.angle_to(got)))
					total += 1
					counted[nm] = int(counted.get(nm, 0)) + 1
					if bad > worst:
						worst = bad
						worst_at = "%s %s %s" % [prefab, clip, nm]
					if bad >= MAX_DEG:
						_ok("%s %s %s binnen %.1f°" % [prefab, clip, nm, MAX_DEG], false, "%.2f°" % bad)
		if prefab == "Calcium":
			await _board(r)
		r.queue_free()
		await process_frame
	_ok("node-tracks vergeleken (alle sleutels < %.0f°)" % MAX_DEG, total > 0 and worst < MAX_DEG,
			"%d tracks, slechtste %.3f° bij %s, per node %s" % [total, worst, worst_at, counted])
	for nm in ["Skateboard", "Sword (1)", "SurfSword", "Shield (1)", "RailAxe"]:
		_ok("node %s heeft een track" % nm, int(counted.get(nm, 0)) > 0, str(counted.get(nm, 0)))
	_ok("Skateboard in 4 clips", int(counted.get("Skateboard", 0)) == 4, str(counted.get("Skateboard", 0)))
	await _raw_control()
	print("[clip-nodes] %s (%d ok, %d fout)" % ["PASS" if _fails == 0 else "FAIL", _passes, _fails])
	quit(0 if _fails == 0 else 1)


## |cos| tussen de dunne as van het bord (kleinste maat van zijn mesh) en omhoog van de renderer.
static func _board_up(board: MeshInstance3D, ref: Node3D) -> float:
	var sz := board.mesh.get_aabb().size
	var ax := Vector3.UP
	if sz.x <= sz.y and sz.x <= sz.z:
		ax = Vector3.RIGHT
	elif sz.z <= sz.x and sz.z <= sz.y:
		ax = Vector3.BACK
	var rel := ref.global_basis.inverse() * board.global_basis
	return absf((rel * ax).normalized().dot(Vector3.UP))


func _board(r: Node3D) -> void:
	var model: Node = r.get("model")
	var board := model.find_child("Skateboard", true, false) as MeshInstance3D
	var ap: AnimationPlayer = r.get("anim")
	if board == null or board.mesh == null:
		_ok("Calcium: Skateboard gevonden", false)
		return
	# menu-idle: het model speelt zijn standaard-state zelf af (menu_world.gd zet alleen _load_model en draait het om)
	r.rotation.y = PI
	await _frames(6)
	var c := _board_up(board, r)
	_ok("Calcium menu-idle (%s): bord plat" % ap.current_animation, c > UP_COS, "|cos| %.3f" % c)
	r.rotation.y = 0.0
	for clip in ["A_Idle", "A_Cruise", "A_Push", "A_Grinding"]:
		if not ap.has_animation(clip):
			_ok("Calcium %s bestaat" % clip, false)
			continue
		ap.play(clip)
		var len := ap.get_animation(clip).length
		var worst := 1.0
		for f in [0.0, 1.0 / 3.0, 2.0 / 3.0]:
			ap.seek(len * f, true)
			worst = minf(worst, _board_up(board, r))
		if clip == "A_Grinding":
			print("[clip-nodes] info Calcium A_Grinding: |cos| dunne as/omhoog %.3f (origineel ~5° gekanteld)" % worst)
		else:
			_ok("Calcium %s: bord plat" % clip, worst > UP_COS, "slechtste |cos| %.3f" % worst)


## Zelfcontrole: de FBX zoals hij geïmporteerd is (zonder clip_euler) heeft het bord in A_Cruise op zijn kant.
func _raw_control() -> void:
	var ps := load(CALCIUM_FBX) as PackedScene
	if ps == null:
		_ok("zelfcontrole: Calcium.fbx", false)
		return
	var m: Node3D = ps.instantiate()
	root.add_child(m)
	for c in m.get_children():                # zoals _load_model: de binnenste node terug naar 0
		if c is Node3D and not (c is MeshInstance3D):
			(c as Node3D).transform = Transform3D.IDENTITY
	var ap := m.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var board := m.find_child("Skateboard", true, false) as MeshInstance3D
	var lib_name: String = ap.get_animation_library_list()[0]
	var lib: AnimationLibrary = ap.get_animation_library(lib_name).duplicate(true)      # de import deelt de clips
	ap.remove_animation_library(lib_name)
	ap.add_animation_library("", lib)
	ap.play("A_Cruise")
	ap.seek(0.0, true)
	var c := _board_up(board, m)
	_ok("zelfcontrole: zonder fix staat het bord in A_Cruise op zijn kant", c < 0.5, "|cos| %.3f" % c)
	m.queue_free()
	await process_frame
