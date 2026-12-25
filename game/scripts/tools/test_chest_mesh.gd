extends SceneTree
## Kistvenster: de huid van de vrije en kwade kist (Switch-testrapport 2.10, 18-10-2026), zonder Unity-data.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_chest_mesh.gd -- --no-save
## Optie: --chest-script <pad> (een andere chest_opening_3d.gd, bv. een kladkopie).
## Regel [B] (Unity-meshes, UnityPy): elk hoekpunt hangt met gewicht 1 aan Root of Lid en geen driehoek hangt aan twee
## botten. Per soort (Free, FreeCrypt, Corrupt, Normal), na set_chest:
##  - het aantal driehoeken met hoekpunten aan verschillende botten (zwaarste bot per hoekpunt) = 0;
##  - de grootste verlenging van een rand bij t = 1,0 in Open (meshruimte x 100, dus obj-eenheden) < 0,01.
## De Root-squash rond t = 0,6 (schaal-sleutel in Open) is bedoeld [B] en telt hier niet: bij t = 1,0 is hij voorbij.
## Exit code 0 = alles PASS. "--no-save": Progress/Settings schrijven niets.

const KINDS := ["Free", "FreeCrypt", "Corrupt", "Normal"]
const T_OPEN := 1.0
const MAX_STRETCH := 0.01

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
	var args := OS.get_cmdline_user_args()
	var sp := "res://scripts/ui/chest_opening_3d.gd"
	var ai := args.find("--chest-script")
	if ai >= 0 and ai + 1 < args.size():
		sp = args[ai + 1]
	var co: SubViewport = load(sp).new()
	root.add_child(co)
	await process_frame
	co.set_process(false)
	var skel: Skeleton3D = co.get("_skel")
	var ap: AnimationPlayer = co.get("_ap")
	check("kist gebouwd (skelet, animatie)", skel != null and ap != null and ap.has_animation("Open"))
	if skel == null or ap == null or not ap.has_animation("Open"):
		_end(co)
		return
	for kind: String in KINDS:
		co.set_chest(kind)
		var mi: MeshInstance3D = (co.get("_alt_meshes") as Dictionary).get(kind) if kind != "Normal" else co.get("_chest_mesh")
		check("%s: mesh met huid" % kind, mi != null and mi.mesh != null and mi.skin != null)
		if mi == null or mi.mesh == null or mi.skin == null:
			continue
		var mixed := 0
		var worst := 0.0
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			if idx.is_empty():
				idx.resize(v.size())
				for i in v.size():
					idx[i] = i
			var bones := _dominant(arr)
			for t in idx.size() / 3:
				var b0 := bones[idx[t * 3]]
				if b0 != bones[idx[t * 3 + 1]] or b0 != bones[idx[t * 3 + 2]]:
					mixed += 1
			ap.play("Open", 0.0)
			ap.seek(0.0, true)
			var rest := _deform(v, bones, _bone_xf(mi, skel))
			ap.seek(T_OPEN, true)
			var open := _deform(v, bones, _bone_xf(mi, skel))
			for t in idx.size() / 3:
				for k in 3:
					var a := idx[t * 3 + k]
					var b := idx[t * 3 + (k + 1) % 3]
					worst = maxf(worst, (open[a].distance_to(open[b]) - rest[a].distance_to(rest[b])) * 100.0)
		check("%s: driehoeken aan twee botten = 0" % kind, mixed == 0, "(%d)" % mixed)
		check("%s: grootste randverlenging bij t = %.1f in Open < %.2f" % [kind, T_OPEN, MAX_STRETCH], worst < MAX_STRETCH,
				"(%.4f)" % worst)
	_end(co)


func _end(co: Node) -> void:
	co.queue_free()
	await process_frame
	print("CHEST MESH TEST: %d passed, %d failed" % [passed, failed])
	print("PASS" if failed == 0 else "FAIL")
	quit(1 if failed > 0 else 0)


## Het zwaarste bot per hoekpunt (in Unity het enige).
func _dominant(arr: Array) -> PackedInt32Array:
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var bi: PackedInt32Array = arr[Mesh.ARRAY_BONES]
	var bw: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
	var nb := bi.size() / maxi(v.size(), 1)
	var d := PackedInt32Array()
	d.resize(v.size())
	for i in v.size():
		var best := 0
		for k in nb:
			if bw[i * nb + k] > bw[i * nb + best]:
				best = k
		d[i] = bi[i * nb + best]
	return d


## Per bind: de huidige bot-pose x de bindpose (zoals Skin in Godot).
func _bone_xf(mi: MeshInstance3D, skel: Skeleton3D) -> Array:
	var out := []
	for b in mi.skin.get_bind_count():
		out.append(skel.get_bone_global_pose(skel.find_bone(mi.skin.get_bind_name(b))) * mi.skin.get_bind_pose(b))
	return out


func _deform(v: PackedVector3Array, bones: PackedInt32Array, xf: Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(v.size())
	for i in v.size():
		out[i] = (xf[bones[i]] as Transform3D) * v[i]
	return out
