extends RefCounted
## De hoed van de speler: PlayerRenderer.SetHat [B] (C/_global/PlayerRenderer.c, SetHat; het object maakt Awake). Het
## origineel maakt één GameObject "PlayerHat" (MeshFilter + MeshRenderer, laag Player, uit) en doet in SetHat:
##  1. de SkinnedMeshRenderer terug op CharacterData.meshDefault (als die er is);
##  2. de hoed aan de eerste transform van het model die "head" of "neck" heet (kleine letters; GetComponentsInChildren:
##     diepte eerst, alleen actieve objecten), plek en draaiing 0 [A: de waarden staan niet in de C-tekst];
##  3. geen hoed (null): uit. Anders aan, mesh en materiaal van de HatData en de HatOrientation van dit personage:
##     localPosition pos, localRotation Euler(rot), localScale scale; meshForHat Low/Lowest zet de lichaamsmesh op
##     CharacterData.meshLow/meshLowest (zonder oren of haar). Zonder orientatie voor dit personage stopt SetHat daar: de
##     hoed staat dan aan op het bot, zonder plek (komt niet voor: elke hoed heeft er 21, één per personage).
## Namaak: een BoneAttachment3D op dat bot (het bot komt uit het prefab: player_renderer.gd _prefab_info "hat_bone"),
## daaronder een houder die de schaal van het bot opheft (de FBX staat in centimeters en de botten hebben een eigen
## schaal; in Unity heeft de botketen overal schaal 1 [B] data/_hierarchy, dus de orientatie is in wereldeenheden van de
## speler) en de MeshInstance3D "PlayerHat" (laag 1 en 8, zoals de rest van het model). Unity naar Godot zoals elders:
## X gespiegeld (UnityConv.pos, euler_deg). Nog niet: de lichaamsmesh Low/Lowest (alleen vaste .obj zonder botgewichten;
## bij 11 personages steken oren of haar door de hoed: Athena, Bandit, Birdo, Cl4nk, Dicehead, Fox, Megachad, Noelle,
## Robinette, Tony McZoom, Vlad) en de hoedrand van de omlijning (P3-8). Test: scripts/tools/test_hat_attach.gd.

const LAYERS := 1 | (1 << 7)        # laag 1 (wereld) en 8 (Unity "Player"), zoals player_renderer.gd

var attach: BoneAttachment3D = null
var holder: Node3D = null
var mesh: MeshInstance3D = null     # "PlayerHat"
var hat: Dictionary = {}            # HatData van de gedragen hoed; {} = geen hoed
var mesh_for := "Default"           # meshForHat van de orientatie (Low/Lowest: lichaamsmesh nog niet gewisseld)
var oriented := false               # de hoed heeft een orientatie voor dit personage


## De HatData bij een naam: de EHat-naam (zoals in preferences.characterHats, bv. "Tophat") of de naam van het
## ScriptableObject ("TopHat"). "" en "None" = geen hoed ({}).
static func find_hat(hat_name: String) -> Dictionary:
	if hat_name == "" or hat_name == "None":
		return {}
	var by_so := {}
	for h: Dictionary in Data.all("HatData"):
		if str(h.get("eHat", "")) == hat_name:
			return h
		if str(h.get("m_Name", "")) == hat_name:
			by_so = h
	return by_so


## SetHat op renderer r (player_renderer.gd, met model, _cdata, _hat_bone): hat_name zoals bij find_hat.
func set_hat(r: Node3D, hat_name: String) -> void:
	hat = find_hat(hat_name)
	oriented = false
	mesh_for = "Default"
	if hat.is_empty():
		if mesh != null and is_instance_valid(mesh):
			mesh.visible = false
		return
	if not _ensure_nodes(r):
		return
	var mp := Data.asset(str(hat.get("mesh", "")))
	mesh.mesh = load(mp) as Mesh if mp != "" and ResourceLoader.exists(mp) else null
	# het materiaal van de hoed is al een toon-materiaal (mb_toon); anders omzetten zoals de FBX-materialen
	var tp := Data.asset(str(hat.get("material", "")))
	var mat: Material = load(tp) as Material if tp != "" and ResourceLoader.exists(tp) else null
	if mesh.mesh != null:
		if not (mat is ShaderMaterial):
			mat = r.call("_toon_from", mat if mat != null else mesh.mesh.surface_get_material(0))
		for i in mesh.mesh.get_surface_count():
			mesh.set_surface_override_material(i, mat)
	mesh.transform = Transform3D.IDENTITY
	mesh.visible = true
	var e_char := str((r.get("_cdata") as Dictionary).get("eCharacter", ""))
	for o: Dictionary in hat.get("orientations", []):
		if str(o.get("character", "")) != e_char:
			continue
		mesh.transform = Transform3D(UnityConv.euler_deg(o.get("rot")) * Basis.from_scale(UnityConv.scale(o.get("scale"))),
				UnityConv.pos(o.get("pos")))
		mesh_for = str(o.get("meshForHat", "Default"))
		oriented = true
		break


## De nodes één keer maken (het origineel maakt het object ook één keer, in Awake). false: geen hoofd- of nekbot.
func _ensure_nodes(r: Node3D) -> bool:
	if mesh != null and is_instance_valid(mesh):
		return true
	var model: Node3D = r.get("model")
	if model == null:
		return false
	var sks := model.find_children("*", "Skeleton3D", true, false)
	if sks.is_empty():
		return false
	var skel: Skeleton3D = sks[0]
	# het bot uit het prefab; staat het in het skelet anders geschreven, dan zonder hoofdletters; zonder prefab het
	# eerste bot "head" of "neck" in het skelet
	var want := str(r.get("_hat_bone")).to_lower()
	var bi := -1
	for i in skel.get_bone_count():
		var low := skel.get_bone_name(i).to_lower()
		if low == want or want == "" and (low == "head" or low == "neck"):
			bi = i
			break
	if bi < 0:
		return false
	attach = BoneAttachment3D.new()
	attach.name = "PlayerHatBone"
	skel.add_child(attach)
	attach.bone_name = skel.get_bone_name(bi)
	holder = Node3D.new()
	holder.name = "PlayerHatScale"
	attach.add_child(holder)
	# de schaal van het bot ten opzichte van de renderer (model x100, eigen schaal van de botten) opheffen
	var xf := skel.get_bone_global_rest(bi)
	var n: Node = skel
	while n != null and n != r:
		if n is Node3D:
			xf = (n as Node3D).transform * xf
		n = n.get_parent()
	var s := xf.basis.get_scale()
	holder.scale = Vector3(1.0 / s.x if absf(s.x) > 1e-9 else 1.0, 1.0 / s.y if absf(s.y) > 1e-9 else 1.0,
			1.0 / s.z if absf(s.z) > 1e-9 else 1.0)
	mesh = MeshInstance3D.new()
	mesh.name = "PlayerHat"
	mesh.layers = LAYERS
	mesh.visible = false
	holder.add_child(mesh)
	return true
