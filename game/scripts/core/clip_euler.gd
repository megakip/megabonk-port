extends RefCounted
## De draai-tracks van botten met een Euler-curve in de Unity-clip, uit res://data/_unity/AnimationEuler/<clip>
## @<pathID>.json (scripts/mb_clip_euler.py). AssetStudio schrijft die curves zonder omzetting in de FBX
## (volgorde XYZ in plaats van Unity's z, x, y): een bot dat om meer dan één as draait stond fout (de benen van veel
## personages, Hips van HoverGuy en Spaceman, Root van de kist in Intro). Gemeten: de FBX-tracks zijn de Unity-hoeken
## in XYZ, gemiddeld 0,1°. [M] Ook een curve die later begint dan de clip klopt nu (het deksel van de kist in Open).
## Plus: draaiing én plek van een bot waarop de FBX ook een niet-bestaand Unity-pad mengt (hoverboard van HoverGuy).
## Plus (19-10): nodes die geen bot zijn (het skateboard van Calcium, Sword (1), SurfSword, Shield (1), RailAxe) en de
## GameObject.SetActive-curves van de spelers-clips (fix_active, tabel ACTIVE).
## Gebruikt door scripts/player/unity_animator.gd (spelers) en scripts/ui/chest_opening_3d.gd (kist). Docs/11 §11b.

const ROOT := "res://data/_unity/"

## GameObject.SetActive-curves (binding m_IsActive) in de clips van de spelers [B]: gelezen met UnityPy uit
## sharedassets1.assets (scripts/mb_clip_euler.py --check-active); in alle 5 clips is elke waarde constant over de hele
## clip, dus één waarde per clip. Per controller: "default" = de stand in het prefab (data/_hierarchy; Write Defaults staat
## aan in alle vier de controllers, dus elke clip zonder curve zet die stand terug) en per clip "<naam> @<pathID>".
## Sir Oofie glijdt op een tweede zwaard 'Sword (1)' (het handzwaard gaat uit), Sir Chadwell op SurfSword, Athena op
## Shield (1), Ogre op RailAxe. Athena's clip zet ook 'Armature/Hips/Torso/Shoulder.L/Forearm.L/Hand.L/Shield' uit, maar
## dat pad bestaat niet in haar prefab (Unity doet er niets mee); Sir Chadwells handzwaard is een bot zonder eigen mesh (het
## zwaard zit in de huid-mesh), dus daar verandert alleen SurfSword. Diagnose test 4 punt e.
const HAND_SWORD := "Armature/Hips/Torso/Shoulder.R/Elbow.R/Hand.R/Sword"
const HAND_AXE := "Armature/Hips/TOrso/Shoulder.R/Arm.R/Hand.R/Axe"
const ACTIVE := {
	"KnightAnimator": {
		"default": {"Sword (1)": false, HAND_SWORD: true},
		"KnightGrind @2050": {"Sword (1)": true, HAND_SWORD: false},
	},
	"CorruptedKnightAnimator": {
		"default": {"SurfSword": false, HAND_SWORD: true},
		"KnightGrind @2015": {"SurfSword": true, HAND_SWORD: false},
	},
	"AnimatorAthena": {
		"default": {"Shield (1)": false},
		"Grind @1987": {"Shield (1)": true},
	},
	"AnimatorOrc2": {
		"default": {"RailAxe": false, HAND_AXE: true},
		"Orc_Grind @2070": {"RailAxe": true, HAND_AXE: false},
		"Orc_Walk @2073": {HAND_AXE: true},
	},
}


## Elke clip van de controller (res://data/_unity/AnimatorController/<naam>.json) die de AnimationPlayer heeft.
static func fix_controller(ap: AnimationPlayer, controller_name: String) -> void:
	var j: Variant = Data.load_json(ROOT + "AnimatorController/" + controller_name + ".json")
	if not (j is Dictionary):
		return
	var done := {}
	for ref in j.get("m_AnimationClips", []):
		var clip := Data.ref_name(str(ref))
		if done.has(clip) or not ap.has_animation(clip):
			continue
		done[clip] = true
		fix(ap, ap.get_animation(clip), clip, str(ref))


## Vervangt in a de draai-tracks van de Euler-botten van deze clip (clip_ref: "AnimationClip:<naam>@<bestand>#<id>").
static func fix(ap: AnimationPlayer, a: Animation, clip: String, clip_ref: String) -> void:
	var j: Variant = Data.load_json(ROOT + "AnimationEuler/%s @%d.json" % [clip, Data.ref_path_id(clip_ref)])
	if not (j is Dictionary):
		return
	var fps := float(j.get("fps", 30.0))
	var tracks := {}                    # bot -> rotatie-track
	var pos_tracks := {}                # bot -> plek-track
	var node_tracks := {}               # naam van een node die geen bot is -> [rotatie-tracks] (pad zonder ":")
	var skel_path := ""
	for t in a.get_track_count():
		var path := str(a.track_get_path(t))
		if not path.contains(":"):
			if a.track_get_type(t) == Animation.TYPE_ROTATION_3D:
				if not node_tracks.has(path.get_file()):
					node_tracks[path.get_file()] = []
				(node_tracks[path.get_file()] as Array).append(t)
			continue
		if skel_path == "":
			skel_path = path.get_slice(":", 0)
		if a.track_get_type(t) == Animation.TYPE_ROTATION_3D:
			tracks[path.get_slice(":", 1)] = t
		elif a.track_get_type(t) == Animation.TYPE_POSITION_3D:
			pos_tracks[path.get_slice(":", 1)] = t
	var root := ap.get_node_or_null(ap.root_node)
	if root == null:
		return
	var skel := root.get_node_or_null(skel_path) as Skeleton3D if skel_path != "" else null
	var bones: Dictionary = j.get("bones", {})
	for bone: String in bones:
		if skel != null and skel.find_bone(bone) >= 0:
			_rotation_keys(a, _clear_track(a, tracks, Animation.TYPE_ROTATION_3D, skel_path, bone), bones[bone], fps)
			continue
		# Geen bot maar een gewone node van het model (19-10): het skateboard van Calcium (los MeshInstance3D, track
		# "Calcium/Skateboard") stond in Idle, Cruise en Push 120° fout (op zijn kant), in Grinding 179° (ondersteboven);
		# zo ook Sword (1), SurfSword, Shield (1) en RailAxe. Zelfde sleutels en sleutelsnelheid als de botten. [M]
		# diagnose test 4 punt o; test: scripts/tools/test_clip_nodes.gd
		for t: int in _node_tracks(a, node_tracks, root, bone):
			_rotation_keys(a, t, bones[bone], fps)
	if skel == null:
		return
	# Botten waarop AssetStudio ook de curves van een pad zette dat in Unity niet bestaat (HoverGuy: "Hoverboard" naast
	# "Rig/Hoverboard"): de FBX-track mengt beide, het board sprong in HoverJump tussen sleutels 1,2-1,8 m weg en
	# draaide in HoverFalling verkeerd. Hier draaiing en plek uit het geldige pad, 120 sleutels per s (de curves zijn
	# stop-motion: 45° in 1/60 s). Plek in Unity-eenheden; schaal van de FBX = rust van het bot / prefab-plek. [M]
	# docs/11 §11b
	var mixed: Dictionary = j.get("mixed", {})
	var mfps := float(mixed.get("fps", 120.0))
	var rots: Dictionary = mixed.get("rot", {})
	var poss: Dictionary = mixed.get("pos", {})
	var rests: Dictionary = mixed.get("pos_rest", {})
	for bone: String in rots:
		var bi := skel.find_bone(bone)
		if bi < 0:
			continue
		var tr := _clear_track(a, tracks, Animation.TYPE_ROTATION_3D, skel_path, bone)
		_rotation_keys(a, tr, rots[bone], mfps)
		if not poss.has(bone):
			continue
		var r: Array = rests.get(bone, [0.0, 0.0, 0.0])
		var ref := Vector3(r[0], r[1], r[2])
		var unit := skel.get_bone_rest(bi).origin.length() / ref.length() if ref.length() > 1e-6 else 0.01
		var tp := _clear_track(a, pos_tracks, Animation.TYPE_POSITION_3D, skel_path, bone)
		var pk: Array = poss[bone]
		for i in pk.size():
			var v: Array = pk[i]
			a.position_track_insert_key(tp, i / mfps, Vector3(v[0], v[1], v[2]) * unit)


## De sleutels [x, y, z, w] op i / fps (botten en nodes op dezelfde manier).
static func _rotation_keys(a: Animation, t: int, keys: Array, fps: float) -> void:
	for i in keys.size():
		var q: Array = keys[i]
		a.rotation_track_insert_key(t, i / fps, Quaternion(q[0], q[1], q[2], q[3]).normalized())


## De track van bot (soort ty) zonder sleutels; een nieuwe als de import hem wegliet (een bot dat niet beweegt).
static func _clear_track(a: Animation, by_bone: Dictionary, ty: int, skel_path: String, bone: String) -> int:
	var t: int = by_bone.get(bone, -1)
	if t < 0:
		t = a.add_track(ty)
		a.track_set_path(t, NodePath(skel_path + ":" + bone))
		by_bone[bone] = t
	else:
		_clear_keys(a, t)
	return t


static func _clear_keys(a: Animation, t: int) -> void:
	for k in range(a.track_get_key_count(t) - 1, -1, -1):
		a.track_remove_key(t, k)


## De rotatie-tracks (zonder sleutels) van de node met deze naam die geen bot is. Heeft de import er geen (de node draait
## niet in de FBX), dan een nieuwe, maar alleen als de naam één node in het model aanwijst. [] = niets te doen.
static func _node_tracks(a: Animation, by_name: Dictionary, root: Node, node_name: String) -> Array:
	var out: Array = by_name.get(node_name, [])
	if out.is_empty():
		var found := root.find_children(node_name, "Node3D", true, false)
		if found.size() != 1:
			return []
		var t := a.add_track(Animation.TYPE_ROTATION_3D)
		a.track_set_path(t, root.get_path_to(found[0]))
		out = [t]
		by_name[node_name] = out
		return out
	for t: int in out:
		_clear_keys(a, t)
	return out


## GameObject.SetActive-curves als Godot-sporen (19-10, diagnose test 4 punt e): per clip van de controller (clips: lijst
## [naam, clip-ref], de clips van de states) een spoor "<node>:visible" met de waarde uit ACTIVE, of de prefab-stand op
## elke andere clip, want Godot kent geen Write Defaults. UPDATE_CONTINUOUS: bij een overgang wisselt de waarde rond de
## helft van de mengtijd (UPDATE_DISCRETE vuurt een sleutel op t = 0 bij een overgang nooit [M]). Zet ook meteen de
## prefab-stand. Geeft [[node, prefab-stand], ...]: player_renderer.gd zet de meshes eronder zichtbaar, zodat alleen
## deze node het schakelen doet. Een pad zonder node in dit model (Athena's handschild) doet niets, zoals in Unity.
static func fix_active(ap: AnimationPlayer, controller_name: String, clips: Array) -> Array:
	var spec: Dictionary = ACTIVE.get(controller_name, {})
	var root := ap.get_node_or_null(ap.root_node) if ap and not spec.is_empty() else null
	if root == null:
		return []
	var defaults: Dictionary = spec["default"]
	var nodes := {}                     # Unity-pad -> node
	var out: Array = []
	for upath: String in defaults:
		var n := _active_node(root, upath)
		if n == null:
			continue
		nodes[upath] = n
		n.visible = bool(defaults[upath])
		out.append([n, bool(defaults[upath])])
	if nodes.is_empty():
		return []
	for c: Array in clips:
		var clip := str(c[0])
		if not ap.has_animation(clip):
			continue
		var a := ap.get_animation(clip)
		var vals: Dictionary = spec.get("%s @%d" % [clip, Data.ref_path_id(str(c[1]))], {})
		for upath: String in nodes:
			var np := NodePath(str(root.get_path_to(nodes[upath])) + ":visible")
			var t := a.find_track(np, Animation.TYPE_VALUE)
			if t < 0:
				t = a.add_track(Animation.TYPE_VALUE)
				a.track_set_path(t, np)
			else:
				_clear_keys(a, t)
			a.value_track_set_update_mode(t, Animation.UPDATE_CONTINUOUS)
			a.track_insert_key(t, 0.0, bool(vals.get(upath, defaults[upath])))
	return out


## De node van het model die het Unity-object van upath is. Een kind van de prefab-wortel ('Sword (1)', 'SurfSword',
## 'Shield (1)', 'RailAxe') heet in de FBX hetzelfde. Een object onder een bot (het handzwaard, de handbijl) wordt bij de
## import een BoneAttachment3D: op een bot met die naam (Knight: 'Sword3' op bot 'Sword') of met die naam (Ogre: 'Axe' op
## Hand.R); alleen een met een mesh eronder telt (Sir Chadwell heeft op bot 'Sword' alleen 'Sword_end').
static func _active_node(root: Node, upath: String) -> Node3D:
	var nm := upath.get_file()
	if not upath.contains("/"):
		return root.find_child(nm, true, false) as Node3D
	for b in root.find_children("*", "BoneAttachment3D", true, false):
		var ba := b as BoneAttachment3D
		if (str(ba.bone_name) == nm or str(ba.name).rstrip("0123456789") == nm) \
				and not ba.find_children("*", "MeshInstance3D", true, false).is_empty():
			return ba
	return null
