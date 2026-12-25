extends Node
## Het kampvuur van het item Campfire: het prefab Campfire (EffectManager.campfire) met het script Campfire.c [B].
## - Eén exemplaar per item, gemaakt met Instantiate zonder plek of draaiing: de draaiing van het prefab blijft
##   (-90° om X, metadata/mb_root_transform). Zonder die draaiing lag het kampvuur op zijn kant (megakips melding
##   17-10-2026, beeld 01).
## - StartFire(pos): aan, plek = pos. createFx (PoofCloud) gaat los van de ouder (de wereldmaat blijft: x 1,5) naar
##   pos + 0,1 omhoog en speelt; zijn AudioSource (fireplace) gaat aan met RandomSfx.Play. FireFieldTall (vuur, rook,
##   vonken, lus retro_fire_big_loop) speelt zodra het kampvuur aan gaat (playOnAwake).
## - Update: schaal = lerp(0, 1,5, Easing.InOutCirc(timer / 0,2)); de timer loopt op Time.deltaTime (ook tijdens
##   MyTime.Pause) naar 0,2 bij aan en naar 0 bij uit. Uit en op 0: het kampvuur en createFx gaan uit.

const REF := "GameObject:Campfire@sharedassets2.assets#792"
const ANIMATE_TIME := 0.2       # [B] Campfire..ctor animateTime
const FULL_SCALE := 1.5         # [B] Campfire.Update: Vector3.one * 1.5

var target: Node3D = null
var _rot := Basis.IDENTITY      # de draaiing van het prefab (Godot-zin)
var _timer := 0.0               # animationTimer
var _active := false            # isActive
var _fire: Node3D = null        # FireFieldTall (UnityFx, kind van het kampvuur)
var _poof: Node3D = null        # createFx (PoofCloud, UnityFx)
var _poof_at: Node3D = null     # plek van createFx: los van de schaal van het kampvuur (SetParent(null))


## EffectManager.campfire instantiëren (ItemCampfire.CreateCamp, eerste keer). Null als het prefab ontbreekt.
static func make(parent: Node) -> Node:
	var inst := Behaviours.instance(REF)
	if inst == null:
		return null
	var fx: Node = (load("res://scripts/progression/items/campfire_fx.gd") as GDScript).new()
	fx.name = "CampfireFx"
	fx.target = inst
	var rt: Transform3D = inst.get_meta("mb_root_transform", Transform3D.IDENTITY)
	fx._rot = rt.basis.orthonormalized()
	inst.add_child(fx)
	fx._poof_at = Node3D.new()
	fx._poof_at.name = "PoofCloudAt"
	fx._poof_at.top_level = true
	inst.add_child(fx._poof_at)
	parent.add_child(inst)
	inst.visible = false
	return fx


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


## Campfire.StartFire(pos) [B].
func start_fire(pos: Vector3) -> void:
	target.visible = true
	target.global_transform = Transform3D(_rot * Basis.from_scale(Vector3.ONE * maxf(_scale(), 0.001)), pos)
	if not is_instance_valid(_fire):
		var at := target.get_node_or_null("FireFieldTall") as Node3D
		if at:
			_fire = UnityFx.attach(REF + "|FireFieldTall", at)
	if is_instance_valid(_poof):
		_poof.release()
	_poof_at.global_transform = Transform3D(Basis.IDENTITY, pos + Vector3.UP * 0.1)
	_poof = UnityFx.attach(REF + "|PoofCloud", _poof_at, {"scale": FULL_SCALE})
	_active = true


## Campfire.EndFire [B]: alleen isActive uit; Update krimpt hem en zet hem dan uit.
func end_fire() -> void:
	_active = false


func is_on() -> bool:
	return target != null and target.visible


func _process(dt: float) -> void:
	if target == null or not target.visible:
		return
	_timer = clampf(_timer + (dt if _active else -dt), 0.0, ANIMATE_TIME)
	var s := maxf(_scale(), 0.001)
	target.global_basis = _rot * Basis.from_scale(Vector3.ONE * s)
	if _timer <= 0.0:
		_deactivate()


func _scale() -> float:
	return FULL_SCALE * clampf(_in_out_circ(_timer / ANIMATE_TIME), 0.0, 1.0)


## SetActive(false) van het kampvuur en van createFx.
func _deactivate() -> void:
	target.visible = false
	if is_instance_valid(_fire):
		_fire.release()
	_fire = null
	if is_instance_valid(_poof):
		_poof.release()
	_poof = null


## UnityEngine.UIElements.Experimental.Easing.InOutCirc [B].
static func _in_out_circ(t: float) -> float:
	if t < 0.5:
		return (1.0 - sqrt(maxf(1.0 - 4.0 * t * t, 0.0))) * 0.5
	var u := (1.0 - t) * 2.0
	return 1.0 - (1.0 - sqrt(maxf(1.0 - u * u, 0.0))) * 0.5
