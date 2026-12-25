extends RefCounted
## Vijandsoorten uit de speldata (D/EnemyData/*.json, 53 bestanden) met alles wat de EnemyManager per soort nodig
## heeft: getallen, aanvallen, en de tekendata (losse frame-meshes uit AnimatedMeshScriptableObject + materiaal).
## Bron: doc 2 §1 en §6; Enemy.InitEnemy (C/Assets/Scripts/Actors/Enemies/Enemy.c).

const ENEMY_SHADER := preload("res://scenes/enemies/enemy_toon.gdshader")
const ENEMY_OUTLINE := preload("res://scenes/enemies/enemy_outline.gdshader")
const DISSOLVE_NOISE := "res://assets/mb/textures/DissolveNoise @182.png"   # Texture2D:DissolveNoise@sharedassets2.assets#182
static var _dissolve_noise: Texture2D = null

## EMap-vlaggen (D/enums.json EMap): None 0, Forest 1, Desert 2, Hell 4, Graveyard 8.
const MAP_FLAGS := {"None": 0, "Forest": 1, "Desert": 2, "Hell": 4, "Graveyard": 8}


class EType:
	extends RefCounted
	var idx := 0
	var name := ""              # bestandsnaam / m_Name, bv. "GoblinWeak"
	var ename := ""             # EEnemy-naam, bv. "Goblin"
	var ename_id := 0           # EEnemy-waarde (D/enums.json)
	var data := {}
	# getallen (doc 2 §1)
	var hp := 0.0
	var damage := 0.0
	var speed := 0.0
	var kb_res := 0.0
	var mass := 40.0
	var flying := false
	var tp_cooldown := 10.0
	var run_from_player := false
	var min_stay := 0.0
	var max_stay := 0.0
	var despawn_time := 0.0
	var can_be_elite := true
	var nuke_protection := false
	var is_poison := false
	var credit_cost := 1.0
	var can_spawn_after := 0.0
	var maps := 0
	var min_stage := 0
	var xp := 1
	var attacks: Array = []     # EnemySpecialAttack-regels (Dictionary)
	# tekenen en botsvorm
	var meshes: Array[Mesh] = []
	var fps := 0.0
	var material: Material = null
	var rot_basis := Basis()    # rendererRotationOffset (Unity-euler → Godot)
	var renderer_scale := 1.0
	var renderer_offset := Vector3.ZERO   # Unity-zin (x niet gespiegeld)
	var ext := Vector3.ONE      # halve maat van de (gedraaide) frame-0-mesh bij schaal 1 (Renderer.bounds.extents)
	var collider_radius := 0.5
	var override_height := 0.0
	var collider_center := Vector3.ZERO   # Godot-zin (x gespiegeld)
	var loaded := false
	var mesh_ok := false


var types: Array[EType] = []
var by_name := {}        # bestandsnaam → EType
var by_ename := {}       # EEnemy-naam → EType
var ename_ids := {}      # EEnemy-naam → waarde


func _init() -> void:
	var ev: Dictionary = Data.enum_values("EEnemy")
	for k in ev:
		ename_ids[str(ev[k])] = int(k)
	for d in Data.all("EnemyData"):
		var t := EType.new()
		t.idx = types.size()
		t.data = d
		t.name = str(d.get("m_Name", ""))
		t.ename = str(d.get("enemyName", t.name))
		t.ename_id = int(ename_ids.get(t.ename, -1))
		t.hp = float(d.get("hp", 1))
		t.damage = float(d.get("damage", 0))
		t.speed = float(d.get("speed", 5.0))
		t.kb_res = float(d.get("knockbackResistance", 0.0))
		t.mass = float(d.get("mass", 40.0))
		t.flying = bool(d.get("isFlying", false))
		t.tp_cooldown = float(d.get("teleportCooldown", 10.0))
		t.run_from_player = bool(d.get("isRunningFromPlayer", false))
		t.min_stay = float(d.get("minStayAtDistance", 0.0))
		t.max_stay = float(d.get("maxStayAtDistance", 0.0))
		t.despawn_time = float(d.get("despawnTime", 0.0))
		t.can_be_elite = bool(d.get("canBeElite", true))
		t.nuke_protection = bool(d.get("nukeProtection", false))
		t.is_poison = bool(d.get("isPoison", false))
		t.credit_cost = float(d.get("creditCost", 1.0))
		t.can_spawn_after = float(d.get("canSpawnAfterTime", 0.0))
		t.maps = parse_maps(str(d.get("maps", "None")))
		t.min_stage = int(d.get("minStage", 0))
		t.xp = int(d.get("xp", 1))
		var sa: Variant = d.get("specialAttacks", [])
		t.attacks = sa if typeof(sa) == TYPE_ARRAY else []
		t.renderer_scale = float(d.get("rendererScale", 1.0))
		var ro: Dictionary = d.get("rendererOffset", {}) if typeof(d.get("rendererOffset")) == TYPE_DICTIONARY else {}
		t.renderer_offset = Vector3(float(ro.get("x", 0.0)), float(ro.get("y", 0.0)), float(ro.get("z", 0.0)))
		t.rot_basis = UnityConv.euler_deg(d.get("rendererRotationOffset", {}))
		t.collider_radius = float(d.get("colliderRadius", 0.5))
		t.override_height = float(d.get("overrideHeight", 0.0))
		t.collider_center = UnityConv.pos(d.get("colliderCenter", {}))
		types.append(t)
		by_name[t.name] = t
		by_ename[t.ename] = t


## "Forest|Graveyard" → 9
static func parse_maps(s: String) -> int:
	var v := 0
	for part in s.split("|"):
		v |= int(MAP_FLAGS.get(part.strip_edges(), 0))
	return v


func get_type(name: String) -> EType:
	var t: EType = by_name.get(name)
	if t == null:
		t = by_ename.get(name)
	return t


## Laadt meshes en materiaal van een soort (eenmalig). Enemy.InitEnemy: AnimatedMesh.SetAnimation pakt animatie 0;
## EnemyRenderer.Set zet het materiaal van EnemyData.
func ensure_loaded(t: EType) -> void:
	if t.loaded:
		return
	t.loaded = true
	var anim: Dictionary = Data.ref(t.data.get("animation", ""))
	t.fps = float(anim.get("AnimationFPS", 0))
	var anims: Array = anim.get("Animations", [])
	var first_ref := ""
	if not anims.is_empty():
		var ms: Array = anims[0].get("Meshes", [])
		first_ref = str(ms[0]) if not ms.is_empty() else ""
		for mref in ms:
			var p := Data.asset(mref)
			if p != "" and ResourceLoader.exists(p):
				var m := load(p) as Mesh
				if m:
					t.meshes.append(m)
	t.mesh_ok = not t.meshes.is_empty()
	if not t.mesh_ok:
		# [O] keuze: geen omgezette mesh → een capsule zodat de vijand zichtbaar blijft
		var cm := CapsuleMesh.new()
		cm.radius = 0.5
		cm.height = 2.0
		t.meshes.append(cm)
	# materiaal: dezelfde parameters op onze eigen shader (met per-exemplaar kleur/flits/oplossen)
	var mat := ShaderMaterial.new()
	mat.shader = ENEMY_SHADER
	# oplossen bij de dood: _NoiseTexture en _Color van m_disintegration [B] (enemy_toon.gdshader)
	if _dissolve_noise == null and ResourceLoader.exists(DISSOLVE_NOISE):
		_dissolve_noise = load(DISSOLVE_NOISE)
	if _dissolve_noise:
		mat.set_shader_parameter("dissolve_noise", _dissolve_noise)
	var mp: String = Data.asset(t.data.get("material", ""))
	if mp != "" and ResourceLoader.exists(mp):
		var src := load(mp) as ShaderMaterial
		if src:
			for pn in ["albedo_tex", "albedo_color", "emission_tex", "emission_color"]:
				var v: Variant = src.get_shader_parameter(pn)
				if v != null:
					mat.set_shader_parameter(pn, v)
			# de outline van het materiaal (MK Toon "+ Outline", next_pass) [B]; zonder had geen enkele vijand een rand
			var op := src.next_pass as ShaderMaterial
			if op:
				var om := ShaderMaterial.new()
				om.shader = ENEMY_OUTLINE
				for pn in ["outline_size", "outline_color", "clip_space", "outline_noise", "albedo_tex", "alpha_cutoff", "uv_scale", "uv_offset"]:
					var ov: Variant = op.get_shader_parameter(pn)
					if ov != null:
						om.set_shader_parameter(pn, ov)
				mat.next_pass = om
	t.material = mat
	# Renderer.bounds van mesh 0 met rendererRotationOffset en schaal 1 (InitEnemy leest de bounds na het draaien). Unity
	# neemt de opgeslagen m_LocalAABB van de mesh (data/mesh_bounds.json, scripts/mb_mesh_bounds.py), en die is
	# groter dan de punten: GoblinWeak meshHeight 4,478 m in het origineel, uit de punten 4,222 m; het midden van de goblins
	# stond daardoor 0,13 m te laag [M] log_enemies geluid_aegis_ver. Het model zelf blijft op dezelfde hoogte (de
	# renderer gaat even ver omlaag als het midden omhoog).
	var aabb: AABB = t.meshes[0].get_aabb()
	var ub: Variant = (Data.load_json(Data.ROOT + "mesh_bounds.json", {}) as Dictionary).get(first_ref)
	if ub is Dictionary and t.mesh_ok:
		var c: Array = ub.get("c", [0, 0, 0])
		var e: Array = ub.get("e", [0, 0, 0])
		var ext := Vector3(float(e[0]), float(e[1]), float(e[2]))
		aabb = AABB(Vector3(-float(c[0]), float(c[1]), float(c[2])) - ext, ext * 2.0)
	if not t.mesh_ok:
		aabb = AABB(Vector3(-0.5, 0.0, -0.5), Vector3(1, 2, 1))
		t.rot_basis = Basis()
	var waabb: AABB = Transform3D(t.rot_basis, Vector3.ZERO) * aabb
	t.ext = waabb.size * 0.5
