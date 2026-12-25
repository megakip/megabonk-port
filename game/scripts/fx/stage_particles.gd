extends Node3D
## StageData.SpawnParticles + CameraParticles [B] (C/_global/StageData.c, CameraParticles.c): het deeltjes-prefab van de
## stage (StageData.particles: ForestParticles, Forest2/3Particles, DesertParticles, DungeonParticles, LavaParticles) wordt
## bij het maken van de kaart neergezet (Instantiate, met de draaiing van het prefab: -90 graden om x, de kegel van 41 m
## breed en 13,5 m hoog staat rechtop) en volgt in elke Update de plek van de speler. De deeltjes zelf blijven in de
## wereld liggen (simulatieruimte World). Eerder ontbrak dit: het effect-log (log_fx) zag ForestParticles in elke run van
## het origineel en nooit in de namaak [M] fx_wapen.

const QUALITY := preload("res://scripts/core/quality.gd")

var _ref := ""
var _inst: Node3D = null
var _skip_n := 0                  # U-beeld: beeldenteller voor de LOW_END-overslag in _process


## false = deze stage heeft geen (omgezet) deeltjes-prefab.
func setup(stage_data: Dictionary) -> bool:
	var v: Variant = stage_data.get("particles")
	_ref = str(v) if v != null else ""
	return _ref != "" and UnityFx.has_fx(_ref)


func _ready() -> void:
	name = "StageParticles"
	_inst = UnityFx.spawn(_ref, Transform3D(UnityFx.prefab_basis(_ref), _player_pos()), self)
	set_process(_inst != null)


func _process(dt: float) -> void:
	if _inst == null or not is_instance_valid(_inst):
		set_process(false)
		return
	# LOW_END (U-beeld 24-10) [A]: bij beelden van >= 30 ms het deeltjesvolume (41 m breed) om het 2e beeld de speler laten volgen.
	# Pc en korte beelden: elk beeld.
	if dt > 0.03 and QUALITY.low_end():
		_skip_n += 1
		if _skip_n % 2 == 1:
			return
	_inst.global_position = _player_pos()


func _player_pos() -> Vector3:
	var st: Node = Run.stage if Run.stage != null and is_instance_valid(Run.stage) else null
	var p: Variant = st.get("player") if st != null else null
	return (p as Node3D).global_position if p is Node3D else global_position
