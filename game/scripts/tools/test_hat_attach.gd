extends SceneTree
## Headless toets: de hoed op het model (player_hat.gd, PlayerRenderer.SetHat [B]) en apply_skin (afspraak C1).
##  1  alle 21 personages: het hoed-bot uit het prefab (_prefab_info "hat_bone") is de eerste "head"/"neck" in de
##     Unity-volgorde (tabel hieronder, met de hand uit data/_hierarchy: diepte eerst, alleen actieve objecten).
##  2  5 personages (Fox, Calcium, Sir Oofie, Ogre, Tony McZoom), zoals het menu ze laadt: set_hat("Tophat") geeft één
##     "PlayerHat" (zichtbaar, laag 1 en 8, mesh model_tophat, toon-materiaal) aan een BoneAttachment3D op dat bot; met
##     het skelet in rust ligt de hoed waar het prefab hem zet (bot uit de omgezette prefab-scène x HatOrientation, Unity
##     naar Godot) binnen 2 cm en 3°, met de schaal van de orientatie (2 %).
##  3  set_hat("") verbergt hem, set_hat("TopHat") (naam van de HatData) zet hem terug op hetzelfde object, een onbekende
##     naam verbergt hem; zonder ooit een hoed maakt set_hat("") niets aan.
##  4  in een run (setup -> _apply_saved_hat): de voorkeur preferences.characterHats (via Settings.get_character_hat als
##     die bestaat) zet de hoed; zonder voorkeur geen hoed-object.
##  5  apply_skin(i): het skin-materiaal van de lichaamsmesh wisselt (textuur van skin i), zonder nieuw model; terug naar 0.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_hat_attach.gd -- --no-save
## Exit 0 = PASS, 1 = FAIL. "--no-save": Settings schrijft niets.

const PR_PATH := "res://scripts/player/player_renderer.gd"
const POS_TOL := 0.02
const ROT_TOL := 3.0
# eCharacter -> [prefab, pad van het hoed-bot in het prefab] (Unity-volgorde, data/_hierarchy) [B]
const HAT_BONES := {
	"Amog": "Armature/Hips/Torso/Head", "Athena": "Armature/Hips/Torso/Head", "Bandit": "Armature/Hips/Torso/Neck",
	"Birdo": "Armature/Hips/Torso/Head", "Bush": "Armature/Hips/Torso/Head", "Calcium": "Armature/Hips/Torso/Neck",
	"SirChadwell": "Armature/Hips/Torso/Head", "Cl4nk": "Armature/Hips/Torso/Neck", "Dicehead": "Armature/Hips/Torso/Neck",
	"Fox": "Armature/Hips/Torso/Neck", "SirOofie": "Armature/Hips/Torso/Head", "Megachad": "Armature/Hips/TOrso/Head",
	"Monke": "Armature/Hips/Torso/Neck", "Ninja": "Armature/Hips/Torso/Neck", "Noelle": "Armature/Hips/Torso/Neck",
	"Ogre": "Armature/Hips/TOrso/Head", "Roberto": "Armature/Hips/Torso/Head", "Robinette": "Armature.001/Hips/Torso/Head",
	"Spaceman": "Armature/Hips/Torso/Head", "TonyMcZoom": "Rig/Hips/Torso/Neck", "Vlad": "Armature.001/Hips/Torso/Neck",
}
const FULL := ["Fox", "Calcium", "SirOofie", "Ogre", "TonyMcZoom"]

var Data: Variant
var Settings: Variant
var UC: Variant                     # scripts/core/unity.gd (UnityConv)
var _fails := 0
var _passes := 0


func _initialize() -> void:
	Data = root.get_node("Data")
	Settings = root.get_node("Settings")
	UC = load("res://scripts/core/unity.gd")
	_run.call_deferred()


func _ok(what: String, cond: bool, detail := "") -> void:
	print("[hat] %s %s%s" % ["ok  " if cond else "FAIL", what, "" if detail == "" else "  (" + detail + ")"])
	if cond:
		_passes += 1
	else:
		_fails += 1


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _renderer(cd: Dictionary) -> Node3D:
	var r := Node3D.new()
	r.set_script(load(PR_PATH))
	root.add_child(r)
	r.call("_load_model", cd)
	return r


func _run() -> void:
	await _frames(2)
	var by_char := {}
	for cd: Dictionary in Data.all("CharacterData"):
		by_char[str(cd.get("eCharacter", ""))] = cd
	# 1: hoed-bot van alle 21 personages
	var probe := Node3D.new()
	probe.set_script(load(PR_PATH))
	var right := 0
	for e: String in HAT_BONES:
		var cd: Dictionary = by_char.get(e, {})
		var info: Dictionary = probe.call("_prefab_info", str(cd.get("prefab", "")))
		var want := str(HAT_BONES[e]).get_file()
		if str(info.get("hat_bone", "")) == want:
			right += 1
		else:
			_ok("%s: hoed-bot %s" % [e, want], false, str(info.get("hat_bone", "")))
	probe.free()
	_ok("hoed-bot gelijk aan de Unity-volgorde bij alle personages", right == HAT_BONES.size(), "%d/%d" % [right, HAT_BONES.size()])
	# 2 en 3
	var top: Dictionary = {}
	for h: Dictionary in Data.all("HatData"):
		if str(h.get("eHat", "")) == "Tophat":
			top = h
	for e: String in FULL:
		await _full(by_char.get(e, {}), e, top)
	await _saved_hat(by_char.get("SirOofie", {}))
	await _skin(by_char.get("SirOofie", {}))
	print("[hat] %s (%d ok, %d fout)" % ["PASS" if _fails == 0 else "FAIL", _passes, _fails])
	quit(0 if _fails == 0 else 1)


## De hoed-mesh(es) in het model.
static func _hats(r: Node) -> Array:
	return r.find_children("PlayerHat", "MeshInstance3D", true, false)


func _full(cd: Dictionary, e: String, top: Dictionary) -> void:
	var r := _renderer(cd)
	await _frames(1)
	r.call("set_hat", "")
	_ok("%s: set_hat(\"\") zonder hoed maakt niets aan" % e, _hats(r).is_empty())
	r.call("set_hat", "Tophat")
	var hs := _hats(r)
	if hs.size() != 1:
		_ok("%s: één PlayerHat" % e, false, str(hs.size()))
		r.queue_free()
		await process_frame
		return
	var hat: MeshInstance3D = hs[0]
	var ba := hat.get_parent().get_parent() as BoneAttachment3D
	var want_bone := str(HAT_BONES[e]).get_file()
	_ok("%s: hoed aan bot %s, zichtbaar, laag 1 en 8" % [e, want_bone],
			ba != null and str(ba.bone_name).to_lower() == want_bone.to_lower() and hat.is_visible_in_tree() and hat.layers == (1 | (1 << 7)),
			"bot %s, lagen %d" % [ba.bone_name if ba else "-", hat.layers])
	var mat := hat.get_surface_override_material(0)
	_ok("%s: mesh model_tophat met toon-materiaal" % e, hat.mesh != null and hat.mesh.resource_path.contains("model_tophat")
			and mat is ShaderMaterial and str((mat as ShaderMaterial).shader.resource_path).contains("mb_toon"))
	# plek in rust tegen het prefab
	var ap: AnimationPlayer = r.get("anim")
	if ap:
		ap.stop()
		ap.active = false
	var skel := (r.get("model") as Node).find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	skel.reset_bone_poses()
	await _frames(2)
	var got := r.global_transform.affine_inverse() * hat.global_transform
	var exp: Variant = _expected(cd, e, top)
	if exp == null:
		_ok("%s: bot in de prefab-scène" % e, false)
	else:
		var x: Transform3D = exp
		var d := got.origin.distance_to(x.origin)
		var ang := rad_to_deg(got.basis.orthonormalized().get_rotation_quaternion().angle_to(x.basis.orthonormalized().get_rotation_quaternion()))
		var sg := got.basis.get_scale()
		var sx := x.basis.get_scale()
		var sc_ok := absf(sg.x / sx.x - 1.0) < 0.02 and absf(sg.y / sx.y - 1.0) < 0.02 and absf(sg.z / sx.z - 1.0) < 0.02
		_ok("%s: hoed in rust op de plek van het prefab (< %.0f cm, < %.0f°, schaal)" % [e, POS_TOL * 100.0, ROT_TOL],
				d < POS_TOL and ang < ROT_TOL and sc_ok, "%.4f m, %.2f°, schaal %s tegen %s" % [d, ang, sg, sx])
	# 3: uit, terug op naam van het ScriptableObject, onbekend
	r.call("set_hat", "")
	_ok("%s: set_hat(\"\") verbergt de hoed" % e, not hat.is_visible_in_tree())
	r.call("set_hat", "TopHat")
	_ok("%s: set_hat(\"TopHat\") zet hem terug op hetzelfde object" % e, _hats(r).size() == 1 and _hats(r)[0] == hat and hat.is_visible_in_tree())
	r.call("set_hat", "GeenHoed")
	_ok("%s: onbekende hoed = geen hoed" % e, not hat.is_visible_in_tree())
	r.queue_free()
	await process_frame


## Waar het origineel de hoed zet, ten opzichte van de prefab-wortel: het bot in de omgezette prefab-scène (Godot-assen,
## Unity-eenheden) x de HatOrientation van dit personage, van Unity naar Godot.
func _expected(cd: Dictionary, e: String, top: Dictionary) -> Variant:
	var p: String = Data.asset(str(cd.get("prefab", "")))
	if p == "" or not ResourceLoader.exists(p):
		return null
	var pr: Node = (load(p) as PackedScene).instantiate()
	var n := pr.get_node_or_null(NodePath(str(HAT_BONES[e])))
	if n == null:
		pr.free()
		return null
	var xf := Transform3D.IDENTITY
	while n != null and n != pr:
		if n is Node3D:
			xf = (n as Node3D).transform * xf
		n = n.get_parent()
	pr.free()
	for o: Dictionary in top.get("orientations", []):
		if str(o.get("character", "")) == e:
			return xf * Transform3D(UC.euler_deg(o.get("rot")) * Basis.from_scale(UC.scale(o.get("scale"))),
					UC.pos(o.get("pos")))
	return null


## 4: zoals in een run: _apply_saved_hat leest de voorkeur van dit personage.
func _saved_hat(cd: Dictionary) -> void:
	var r := _renderer(cd)
	r.call("_apply_saved_hat")
	_ok("run zonder voorkeur: geen hoed-object", _hats(r).is_empty())
	var prefs: Dictionary = Settings.config.get("preferences", {})
	var had: bool = prefs.has("characterHats")
	var old: Variant = prefs.get("characterHats")
	if Settings.has_method("set_character_hat"):
		Settings.call("set_character_hat", "SirOofie", "Crown")
	else:
		var d: Dictionary = (old as Dictionary).duplicate() if old is Dictionary else {}
		d["SirOofie"] = "Crown"
		prefs["characterHats"] = d
		Settings.config["preferences"] = prefs
	r.call("_apply_saved_hat")
	var hs := _hats(r)
	_ok("run met voorkeur Crown: hoed model_crown zichtbaar", hs.size() == 1 and (hs[0] as MeshInstance3D).is_visible_in_tree()
			and (hs[0] as MeshInstance3D).mesh != null and (hs[0] as MeshInstance3D).mesh.resource_path.contains("model_crown"),
			"via %s" % ("Settings.get_character_hat" if Settings.has_method("get_character_hat") else "config"))
	# terugzetten (--no-save: er wordt toch niets geschreven)
	if had:
		prefs["characterHats"] = old
	else:
		prefs.erase("characterHats")
	r.queue_free()
	await process_frame


## 5: apply_skin wisselt alleen het skin-materiaal.
func _skin(cd: Dictionary) -> void:
	var e := str(cd.get("eCharacter", ""))
	var skins: Array = Data.skins(e)
	if skins.size() < 2:
		_ok("%s: minstens 2 skins" % e, false, str(skins.size()))
		return
	var r := _renderer(cd)
	var mi: MeshInstance3D = r.get("_skinned")
	var model: Node = r.get("model")
	var want1: Variant = _skin_tex(skins[1])
	r.call("apply_skin", 1)
	var tex1: Variant = (mi.get_surface_override_material(0) as ShaderMaterial).get_shader_parameter("albedo_tex")
	_ok("%s: apply_skin(1) zet de textuur van skin 1 (%s)" % [e, str(skins[1].get("m_Name", ""))],
			want1 != null and tex1 == want1 and r.get("model") == model and r.get("_skinned") == mi)
	var want0: Variant = _skin_tex(skins[0])
	r.call("apply_skin", 0)
	var tex0: Variant = (mi.get_surface_override_material(0) as ShaderMaterial).get_shader_parameter("albedo_tex")
	_ok("%s: apply_skin(0) terug naar skin 0 (%s)" % [e, str(skins[0].get("m_Name", ""))], want0 != null and tex0 == want0)
	r.queue_free()
	await process_frame


func _skin_tex(skin: Dictionary) -> Variant:
	var mats: Array = skin.get("materials", [])
	if mats.is_empty():
		return null
	var p: String = Data.asset(str(mats[0]))
	var m: Variant = load(p) if p != "" and ResourceLoader.exists(p) else null
	return (m as ShaderMaterial).get_shader_parameter("albedo_tex") if m is ShaderMaterial else null
