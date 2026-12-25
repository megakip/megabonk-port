extends SceneTree
## Headless toets: GameObject.SetActive-curves van de spelers-clips als zichtbaar-sporen (clip_euler.gd fix_active,
## tabel ACTIVE; diagnose test 4 punt e). Fout die dit vangt (Switch-test 4, 19-10): Sir Oofie gleed op zijn handzwaard;
## in het origineel zet de clip KnightGrind een tweede zwaard 'Sword (1)' aan (de plank onder de voeten) en het handzwaard
## uit. Zo ook Sir Chadwell (SurfSword), Athena (Shield (1)) en Ogre (RailAxe, handbijl uit). De namaak kende die curves
## niet: 'Sword (1)' bleef altijd verborgen, het handzwaard altijd zichtbaar.
##  1  per personage elke clip van zijn controller (seek): de glij-mesh alleen zichtbaar in de glij-clip, het handwapen
##     (Sir Oofie, Ogre) juist daar niet; Orc_Walk zet de handbijl aan.
##  2  via de animator zoals in een run (bool grinding aan, dan uit, met de overgangen van de controller): na de overgang
##     het glij-wapen aan en het handwapen uit, en terug.
##  3  de mesh onder 'Sword (1)' staat zelf aan (de ouder schakelt); Fox heeft geen schakel-nodes.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_clip_active.gd -- --no-save
## Exit 0 = PASS, 1 = FAIL.

const PR_PATH := "res://scripts/player/player_renderer.gd"
const DT := 1.0 / 60.0
# prefab, glij-clip, glij-node (kind van de prefab-wortel), handwapen ("" = geen eigen mesh), andere clip die de hand aanzet
const CASES := [
	["Knight", "KnightGrind", "Sword (1)", "Sword"],
	["CorruptedKnight", "KnightGrind", "SurfSword", ""],
	["Athena", "Grind", "Shield (1)", ""],
	["Ogre", "Orc_Grind", "RailAxe", "Axe"],
]

var Data: Variant
var _fails := 0
var _passes := 0


func _initialize() -> void:
	Data = root.get_node("Data")
	_run.call_deferred()


func _ok(what: String, cond: bool, detail := "") -> void:
	print("[clip-active] %s %s%s" % ["ok  " if cond else "FAIL", what, "" if detail == "" else "  (" + detail + ")"])
	if cond:
		_passes += 1
	else:
		_fails += 1


func _renderer(cd: Dictionary) -> Node3D:
	var r := Node3D.new()
	r.set_script(load(PR_PATH))
	root.add_child(r)
	r.call("_load_model", cd)
	return r


## De meshes van de glij-node (de node zelf als hij een mesh is, anders wat eronder hangt).
static func _grind_meshes(model: Node, node_name: String) -> Array:
	var n := model.find_child(node_name, true, false)
	if n == null:
		return []
	if n is MeshInstance3D:
		return [n]
	return n.find_children("*", "MeshInstance3D", true, false)


## De meshes van het handwapen: onder een BoneAttachment3D op een bot met die naam, of met die naam.
static func _hand_meshes(model: Node, hand: String) -> Array:
	var out: Array = []
	if hand == "":
		return out
	for m in model.find_children("*", "MeshInstance3D", true, false):
		var p := (m as Node).get_parent()
		if p is BoneAttachment3D and (str((p as BoneAttachment3D).bone_name) == hand or str(p.name).rstrip("0123456789") == hand):
			out.append(m)
	return out


static func _all_vis(ms: Array, want: bool) -> bool:
	for m: MeshInstance3D in ms:
		if m.is_visible_in_tree() != want:
			return false
	return true


func _run() -> void:
	await process_frame
	await process_frame
	var by_prefab := {}
	for cd: Dictionary in Data.all("CharacterData"):
		by_prefab[Data.ref_name(str(cd.get("prefab", "")))] = cd
	for c: Array in CASES:
		await _case(by_prefab.get(c[0], {}), c[0], c[1], c[2], c[3])
	# Fox: geen tabel, geen schakel-nodes
	var fox := _renderer(by_prefab.get("FoxWizard", {}))
	var fa: Variant = fox.get("animator")
	_ok("Fox: geen schakel-nodes", fa != null and (fa.get("active_nodes") as Array).is_empty())
	fox.queue_free()
	await process_frame
	print("[clip-active] %s (%d ok, %d fout)" % ["PASS" if _fails == 0 else "FAIL", _passes, _fails])
	quit(0 if _fails == 0 else 1)


func _case(cd: Dictionary, prefab: String, grind_clip: String, grind_node: String, hand: String) -> void:
	if cd.is_empty():
		_ok("%s: CharacterData" % prefab, false)
		return
	var r := _renderer(cd)
	var model: Node = r.get("model")
	var ap: AnimationPlayer = r.get("anim")
	var animator: Variant = r.get("animator")
	if model == null or ap == null or animator == null:
		_ok("%s: model, AnimationPlayer en animator" % prefab, false)
		r.queue_free()
		await process_frame
		return
	ap.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	var gm := _grind_meshes(model, grind_node)
	var hm := _hand_meshes(model, hand)
	_ok("%s: glij-mesh onder %s gevonden" % [prefab, grind_node], not gm.is_empty())
	_ok("%s: handwapen %s" % [prefab, hand if hand != "" else "(geen eigen mesh)"], hm.size() == (0 if hand == "" else 1),
			"%d meshes" % hm.size())
	var nodes: Array = animator.get("active_nodes")
	_ok("%s: schakel-nodes uit de tabel" % prefab, nodes.size() == (2 if hand != "" else 1), str(nodes.size()))
	# 3: de mesh onder een schakel-node die zelf geen mesh is, staat zelf aan
	for e: Array in nodes:
		if not (e[0] is MeshInstance3D):
			for m in (e[0] as Node).find_children("*", "MeshInstance3D", true, false):
				_ok("%s: mesh %s onder %s staat zelf aan" % [prefab, m.name, (e[0] as Node).name], (m as MeshInstance3D).visible)
	# 1: elke clip van de controller
	var seen := {}
	for s: Dictionary in animator.get("states"):
		var clip := str(s.get("clip", ""))
		if clip == "" or seen.has(clip) or not ap.has_animation(clip):
			continue
		seen[clip] = true
		ap.play(clip)
		ap.seek(minf(0.05, ap.get_animation(clip).length * 0.5), true)
		var g := clip == grind_clip
		_ok("%s %s: glij-wapen %s, handwapen %s" % [prefab, clip, "aan" if g else "uit", "uit" if g else "aan"],
				_all_vis(gm, g) and _all_vis(hm, not g))
	# 2: via de animator, zoals PlayerRenderer.Update de bools zet
	ap.play(str(animator.call("state_clip")))
	animator.call("set_bool", "grounded", true)
	animator.call("set_bool", "moving", true)
	animator.call("set_bool", "grinding", true)
	var to_grind := _step(r, animator, ap, grind_clip, true)
	_ok("%s animator: grinding aan -> %s, glij-wapen aan en handwapen uit" % [prefab, grind_clip],
			to_grind and _all_vis(gm, true) and _all_vis(hm, false), str(animator.call("state_clip")))
	animator.call("set_bool", "grinding", false)
	var back := _step(r, animator, ap, grind_clip, false)
	_ok("%s animator: grinding uit -> %s, glij-wapen uit en handwapen aan" % [prefab, str(animator.call("state_clip"))],
			back and _all_vis(gm, false) and _all_vis(hm, true))
	r.queue_free()
	await process_frame


## Animator en AnimationPlayer per beeld (1/60 s) tot de state de glij-clip is (in = true) of niet meer, zonder lopende
## overgang, plus 0,3 s. Hooguit 3 s.
func _step(_r: Node3D, animator: Variant, ap: AnimationPlayer, grind_clip: String, into: bool) -> bool:
	var after := -1
	for i in 180:
		animator.call("update", DT)
		ap.advance(DT)
		var at: bool = str(animator.call("state_clip")) == grind_clip
		if after < 0 and at == into and int(animator.get("next")) < 0:
			after = i
		if after >= 0 and i - after >= 18:
			return true
	return false
