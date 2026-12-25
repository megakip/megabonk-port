extends Node
## LookTowardsPlayer (C/_global/LookTowardsPlayer.c, Update) voor prefabs die de map neerzet (ShadyGuy).
## Zonder dit blijft de ShadyGuy liggen: SpawnShrines zet LookRotation(normaal) en pas deze Update zet hem rechtop.
##   onlyXZ + lerp (data/_components/LookTowardsPlayer/*.json): rotation = Lerp(rotation, LookRotation(xz-richting
##   naar de speler), deltaTime * 2). onlyXZ zonder lerp: LookAt(speler met eigen y). Anders: LookAt(speler).
## [A] Hoort eigenlijk in Behaviours.REGISTRY (kern); de map koppelt het zelf tot dat er is.

const UM := preload("res://scripts/map/unity_math.gd")
const QUALITY := preload("res://scripts/core/quality.gd")
## LOW_END (Switch, U-beeld 24-10) [A, eigen keuze]: een object dat verder dan LOOK_NEAR_M van de speler staat (shrines, Shady Guys
## in de verte: 10 stuks op een Forest-kaart, ~13 us per stuk per beeld op de pc, ~60 us op de Switch) kijkt hoogstens om het
## LOW_END_LOOK_EVERY-de beeld naar de speler, met de tijd van die beelden bij elkaar (dezelfde lerp). Dichterbij en op de pc:
## elk beeld, zoals het origineel. Sleutel look_far_every in Quality.overrides (1 = uit).
const LOW_END_LOOK_EVERY := 4
const LOOK_NEAR_M2 := 45.0 * 45.0

var target: Node3D
var only_xz := true
var lerp_on := true
var _every := -1             # look_far_every (-1 = nog niet bepaald)
var _wait := 0               # beelden die dit object nog overslaat
var _acc := 0.0              # tijd van de overgeslagen beelden
static var _pf := -1         # beeld waarvoor _pp geldt (de plek van de speler, voor alle objecten gelijk)
static var _pp := Vector3.ZERO
static var _pok := false


func setup(p_target: Node3D, settings: Dictionary) -> void:
	target = p_target
	only_xz = bool(settings.get("onlyXZ", true))
	lerp_on = bool(settings.get("lerp", true))


func _process(delta: float) -> void:
	if target == null or not target.is_inside_tree():
		return
	if _every < 0:
		_every = maxi(1, int(QUALITY.value("look_far_every", LOW_END_LOOK_EVERY if QUALITY.low_end() else 1)))
	if _every > 1:
		_acc += delta
		if _wait > 0:
			_wait -= 1
			return
		delta = _acc
		_acc = 0.0
	var p: Variant = _player_position()
	if p == null:
		return
	var me := target.global_position
	var to: Vector3 = (p as Vector3) - me
	if only_xz:
		to.y = 0.0
	var len2 := to.length_squared()
	if _every > 1:
		_wait = 0 if len2 < LOOK_NEAR_M2 else _every - 1
	if len2 < 0.0001:
		return
	# in Unity-getallen rekenen, dan terug naar Godot (X-spiegel)
	var want := UM.u2g_quat(UM.u_look_rotation(UM.g2u_vec(to)))
	var cur := target.global_basis.get_rotation_quaternion()
	var scl := target.global_basis.get_scale()
	var q := cur.slerp(want, clampf(delta * 2.0, 0.0, 1.0)) if lerp_on else want
	var b := Basis(q) * Basis.from_scale(scl)
	# alleen zetten als hij echt anders is (exacte vergelijking): stilstaand geen nieuwe transform en geen
	# NOTIFICATION_TRANSFORM_CHANGED / RenderingServer-oproep per beeld (8-10 stuks op de kaart)
	if b != target.global_basis:
		target.global_basis = b


## De plek van de speler: één keer per beeld opgezocht voor alle objecten (de speler beweegt in _physics_process, niet in
## _process; was per object per beeld drie opzoekingen op naam).
func _player_position() -> Variant:
	var fr := Engine.get_process_frames()
	if fr != _pf:
		_pf = fr
		_pok = false
		var st: Node = Run.stage
		if st != null and is_instance_valid(st):
			var pl: Variant = st.get("player")
			if pl is Node3D and is_instance_valid(pl):
				_pp = (pl as Node3D).global_position
				_pok = true
	return _pp if _pok else null
