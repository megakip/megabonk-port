extends RefCounted
## Objecten tussen camera en speler doorzichtig: PlayerCamera.CheckFadeObjects + CameraFadeObject
## (code C/_global/PlayerCamera.c, C/_global/CameraFadeObject.c; data D/_components/CameraFadeObject). [B]
##   CheckFadeObjects(straal, afstand, 6) komt uit GetCameraPosition, met dezelfde straal als de camera-bolcast
##   (begin hoofd − vooruit, richting −vooruit) en afstand = gewenstZ − 1 (ook als de bolcast iets raakt):
##     begin += richting · (6 + 0,25); SphereCastAll(straal 6, lengte afstand + 6, whatIsCameraCollision)
##     triggers tellen mee (queriesHitTriggers aan, D/_settings/PhysicsManager); een bol die bij de start al overlapt
##     telt ook (afstand 0)
##     elke treffer met tag CameraFade → A_CameraFadeObjectEnter(collider.gameObject)
##   CameraFadeObject.OnFadeObject(go): alleen als go zijn eigen GameObject is: renderer.sharedMaterial = fadeMaterial
##   (bomen: m_tree0Fade, Standard Transparent, alfa 0,25, zonder outline), stopFadeTime = MyTime.time + 0,08.
##   Update: MyTime.time ≥ stopFadeTime → weer het eigen materiaal.
## Bomen (Tree0, Tree2, Tree0Forest2, Tree1Forest2): de wortel (stam-capsule, laag Object) en het kind FadeCollider
## (convexe MeshCollider-trigger om de hele boom, laag TransparentFX, met de CameraFadeObject) hebben beide tag
## CameraFade; de camera-bolcast slaat ze over, dus de camera gaat door bomen heen en de boom wordt doorzichtig.
## Zonder dit zat de camera in de kruin en tekende de outline (achterkant naar voren, zwart) het beeld zwart.
## Samengevoegde objecten (map/static_batcher.gd, een MultiMesh per mesh en brok): zolang een object vervaagt, haalt
## lift() het uit zijn MultiMesh en tekent de node zelf met het fadeMaterial; drop() zet het daarna terug. [A]

const TAG_CAMERA_FADE := 20002
const FADE_TIME := 0.08               # stopFadeTime = MyTime.time + 0,08 [B]
const MAX_RESULTS := 64               # [M] camera_boom: hooguit 6 treffers, ~18 µs per beeld
const MINIMAP_BIT := 1 << 19          # minimap-iconen (Unity-laag 14) zijn geen renderer van de boom
const STATIC_BATCH := preload("res://scripts/map/static_batcher.gd")

static var _materials := {}           # pad -> Material (fadeMaterial)

var enabled := true                   # alleen de meter zet dit uit (regel camera_fade 0: het beeld van vóór 17-10)
var _info := {}                       # instance-id van de GameObject-node -> {"mesh", "fade"}; {} = niets te doen
var _fading := {}                     # instance-id -> {"mesh", "default", "stop"}
var _shape := CapsuleShape3D.new()
var _query := PhysicsShapeQueryParameters3D.new()
var _shape_r := -1.0                  # I1 (24-10): de straal van _shape; hij staat altijd op FADE_RADIUS, dus alleen zetten als hij anders is


func _init() -> void:
	_query.shape = _shape
	_query.collide_with_areas = true
	_query.collide_with_bodies = true


## PlayerCamera.CheckFadeObjects(ray, distance, radius). De geveegde bol = een capsule van begin tot eind. [B]
func check(space: PhysicsDirectSpaceState3D, origin: Vector3, dir: Vector3, distance: float, radius: float,
		mask: int) -> void:
	if not enabled:
		return
	var start := origin + dir * (radius + 0.25)
	var length := maxf(distance + radius, 0.0)
	if radius != _shape_r:                # elke zet bouwt de vorm in de natuurkundemotor opnieuw; de straal is vast (hoogte >= 2 x straal: geen bijstelling)
		_shape_r = radius
		_shape.radius = radius
	_shape.height = length + 2.0 * radius
	var b := Basis(Quaternion(Vector3.UP, dir.normalized())) if dir.length_squared() > 1e-8 else Basis.IDENTITY
	_query.transform = Transform3D(b, start + dir * (length * 0.5))
	_query.collision_mask = mask
	for r in space.intersect_shape(_query, MAX_RESULTS):
		var col: Object = r.get("collider")
		if not (col is Node):
			continue
		# collider.gameObject: in de omgezette prefab is de botsnode (StaticBody3D/Area3D) een kind van de GameObject-node
		var go: Node = (col as Node).get_parent()
		if go == null or int(go.get_meta("mb_tag", 0)) != TAG_CAMERA_FADE:
			continue
		_fade(go)


## CameraFadeObject.Update: na 0,08 s MyTime zonder treffer weer het eigen materiaal. [B]
func update() -> void:
	for id in _fading.keys():
		var f: Dictionary = _fading[id]
		var mi: MeshInstance3D = f["mesh"] if is_instance_valid(f["mesh"]) else null
		if mi == null:
			_fading.erase(id)
			continue
		if float(f["stop"]) <= MyTime.time:
			mi.set_surface_override_material(0, f["default"])
			STATIC_BATCH.drop(mi)          # weer in zijn MultiMesh (als hij samengevoegd is)
			_fading.erase(id)


## Hoeveel objecten nu doorzichtig zijn (meter: fadeprobe).
func fading_count() -> int:
	return _fading.size()


## CameraFadeObject.OnFadeObject: eerste keer het fadeMaterial erop (sharedMaterial = materiaal 0), elke keer de
## stoptijd vooruit. [B]
func _fade(go: Node) -> void:
	var id := go.get_instance_id()
	if not _info.has(id):
		_info[id] = _make_info(go)
	var info: Dictionary = _info[id]
	if info.is_empty():
		return
	if not _fading.has(id):
		var mi: MeshInstance3D = info["mesh"] if is_instance_valid(info["mesh"]) else null
		if mi == null:
			_info.erase(id)
			return
		_fading[id] = {"mesh": mi, "default": mi.get_surface_override_material(0), "stop": 0.0}
		mi.set_surface_override_material(0, info["fade"])
		STATIC_BATCH.lift(mi)              # uit zijn MultiMesh: de node tekent zelf, doorzichtig
	_fading[id]["stop"] = MyTime.time + FADE_TIME


## De CameraFadeObject van deze GameObject-node: zijn fadeMaterial en de renderer. {} als er geen is.
func _make_info(go: Node) -> Dictionary:
	if not go.has_meta("mb"):
		return {}
	var mb: Dictionary = go.get_meta("mb")
	if not mb.has("CameraFadeObject"):
		return {}
	var st := Behaviours.settings_for(str(mb["CameraFadeObject"]))
	var path := Data.asset(st.get("fadeMaterial", ""))
	if path == "":
		return {}      # fadeMaterial null (level1 "Renderer"): Unity zou dan zonder materiaal tekenen [O]; hier niets
	if not _materials.has(path):
		_materials[path] = load(path) if ResourceLoader.exists(path) else null
	var fade: Material = _materials[path]
	var mi := _renderer_of(go)
	if fade == null or mi == null:
		return {}
	return {"mesh": mi, "fade": fade}


## Het veld renderer wijst naar een MeshRenderer-component (pathID), die in de omgezette prefab geen naam heeft.
## [A] de eerste MeshInstance3D onder de node zelf, anders onder zijn ouder (bomen: FadeCollider → wortel "mesh").
static func _renderer_of(go: Node) -> MeshInstance3D:
	for n in [go, go.get_parent()]:
		if n == null:
			continue
		for c in (n as Node).get_children():
			if c is MeshInstance3D and ((c as MeshInstance3D).layers & MINIMAP_BIT) == 0:
				return c
	return null
