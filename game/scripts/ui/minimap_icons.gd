extends Node
## MinimapIcon van het origineel voor de pictogrammen in de stage [B] C/_global/MinimapIcon.c:
## - Start: wereld-draaiing Euler(90, 0, 0): plat en met het noorden mee, wat het object ook doet (een shrine op een
##   helling of tegen een wand staat schuin, het pictogram niet). isStatic: daarna weg (Destroy), maar de eerste Update
##   loopt nog: met alignToCamera draait het pictogram dan één keer mee met de minimap-camera, Euler(90, 0, -yaw).
## - Update (niet isStatic): elk beeld weer Euler(90, 0, 0) (alignToCamera wordt daar meteen overschreven).
## Instellingen per pictogram uit data/_components/MinimapIcon (isStatic, alignToCamera), gevonden via metadata/mb
## {"MinimapIcon": <bron>} op de pictogram-node. Pictogrammen zonder dit script (kist, potten, speler) houden de draaiing
## van hun object, net als in het origineel.
## Zonder dit stonden o.a. Greed-shrines en Microwaves schuin of rechtop: van boven een dun streepje dat bij lopen en
## draaien steeds van vorm wisselde.

const UM := preload("res://scripts/map/unity_math.gd")
const QUALITY := preload("res://scripts/core/quality.gd")

const META_MB := &"mb"                    # StringName: has_meta("mb") met een String zet elke aanroep om

static var _settings := {}                # bron -> {isStatic, alignToCamera}

var minimap: Node                         # minimap.gd (orientation_yaw)
var _new: Array[Node3D] = []              # nog geen Start gehad
var _dynamic: Array[Node3D] = []          # niet isStatic: elk beeld
var _seen := {}                           # instance-id -> true (de eerste scan en node_added overlappen)
var _scanned := false
var _dyn_n := 0                           # U-beeld: beeldenteller voor de LOW_END-overslag van de lus over _dynamic


func _ready() -> void:
	get_tree().node_added.connect(_on_node_added)


## Draait voor elke node die in de boom komt (honderden per seconde: effecten, projectielen, vijanden): de goedkoopste
## controle eerst (F3, 24-10; pc 0,07 -> 0,03 us per aanroep, meting met een Callable): has_meta kijkt alleen naar de metadata,
## `is Node3D` kost meer. Zelfde uitkomst.
func _on_node_added(n: Node) -> void:
	if not n.has_meta(META_MB):
		return
	if n is Node3D and (n.get_meta(META_MB) as Dictionary).has("MinimapIcon") and not _seen.has(n.get_instance_id()):
		_seen[n.get_instance_id()] = true
		_new.append(n as Node3D)


func _process(delta: float) -> void:
	if not _scanned and Run.stage != null and is_instance_valid(Run.stage):
		# de kaart staat er al voordat de HUD (en dit script) er is
		_scanned = true
		for n in Run.stage.find_children("*", "Node3D", true, false):
			_on_node_added(n)
	if not _new.is_empty():
		for n in _new:
			if is_instance_valid(n) and n.is_inside_tree():
				_start(n)
		_new.clear()
	# LOW_END (U-beeld 24-10) [A]: bij beelden van >= 30 ms de bewegende pictogrammen (de rotatie vlak houden) om het 2e beeld nakijken.
	# Pc en korte beelden: elk beeld.
	if delta > 0.03 and QUALITY.low_end() and not _dynamic.is_empty():
		_dyn_n += 1
		if _dyn_n % 2 == 1:
			return
	var i := 0
	while i < _dynamic.size():
		var n := _dynamic[i]
		if not is_instance_valid(n) or not n.is_inside_tree():
			if is_instance_valid(n):
				_seen.erase(n.get_instance_id())   # uit de boom (pool): bij terugkomen weer via node_added
			_dynamic.remove_at(i)
			continue
		_set_rotation(n, Vector3(90, 0, 0))
		i += 1


func _start(n: Node3D) -> void:
	var s := _settings_of(str((n.get_meta("mb") as Dictionary).get("MinimapIcon", "")))
	_set_rotation(n, Vector3(90, 0, 0))
	if bool(s.get("isStatic", false)):
		if bool(s.get("alignToCamera", false)) and minimap and minimap.has_method("orientation_yaw"):
			_set_rotation(n, Vector3(90, 0, -float(minimap.call("orientation_yaw"))))
	else:
		_dynamic.append(n)


## Wereld-draaiing Quaternion.Euler(e) (Unity-graden), de schaal blijft. De draaiing (90, 0, 0) van elk beeld is
## vast: één keer uitgerekend. Staat het pictogram er al zo (zijn object draaide niet), dan niet opnieuw zetten: dat
## kostte per beeld per pictogram een wereld-transform plus meldingen aan kinderen en de RenderingServer.
static var _flat := Basis()
static var _flat_ok := false


static func _set_rotation(n: Node3D, e: Vector3) -> void:
	var gb := n.global_basis
	var sc := gb.get_scale()
	var rot: Basis
	if e == Vector3(90, 0, 0):
		if not _flat_ok:
			_flat = Basis(UM.u2g_quat(UM.u_euler(e)))
			_flat_ok = true
		rot = _flat
	else:
		rot = Basis(UM.u2g_quat(UM.u_euler(e)))
	var want := rot * Basis.from_scale(sc)
	if want.is_equal_approx(gb):
		return
	n.global_basis = want


static func _settings_of(src: String) -> Dictionary:
	if _settings.is_empty():
		var dir := Data.ROOT + "_components/MinimapIcon/"
		for f in Data.list_dir(dir):
			if f.ends_with(".json"):
				var d: Variant = Data.load_json(dir + f, {})
				if d is Dictionary:
					_settings[str(d.get("_source", ""))] = d
	return _settings.get(src, {})
