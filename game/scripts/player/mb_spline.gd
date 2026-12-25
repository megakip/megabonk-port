extends RefCounted
## Unity Splines (SplineContainer) nagebouwd voor de rails (doc 6 §3.7).
## Data: data/_components/SplineContainer/*.json (Unity-ruimte: knots met position, tangentIn, tangentOut, rotation).
## - Elke curve i is een kubische Bézier: P0 = knoop i, P1 = P0 + rot_i·tangentOut, P2 = P3 + rot_j·tangentIn, P3 = knoop j. [B] Unity.Splines-opbouw
## - t (0..1) is genormaliseerde booglengte, zoals SplineContainer.EvaluatePosition (afstand-tabel). [A]
## - Alles staat in wereldruimte (transform van de Spline-node); X gespiegeld zoals UnityConv.
## Opgeslagen raaklijnen worden gebruikt zoals ze zijn (ook bij AutoSmooth); Linear-knopen hebben 0. [A]

const SAMPLES_PER_CURVE := 64

var curves: Array = []            # [ [p0, p1, p2, p3], ... ] in wereldruimte
var knot_up: Array = []           # omhoog-vector per knoop (rotation · up), wereldruimte
var length := 0.0
var _cum := PackedFloat32Array()  # cumulatieve lengte per steekproef
var _curve_of := PackedInt32Array()
var _t_of := PackedFloat32Array()
var _local_xform := Transform3D.IDENTITY
var _local_curves: Array = []
var _local_up: Array = []
var _closed := false


## Leest de eerste spline uit een SplineContainer-JSON. Geeft false als er niets bruikbaars in staat.
func load_from(data: Dictionary) -> bool:
	var splines: Array = data.get("splines", [])
	if splines.is_empty():
		return false
	var s: Dictionary = splines[0]
	var knots: Array = s.get("knots", [])
	if knots.size() < 2:
		return false
	_closed = bool(s.get("closed", false))
	var pos: Array = []
	var tin: Array = []
	var tout: Array = []
	_local_up.clear()
	for k in knots:
		var p: Array = k.get("position", [0, 0, 0])
		var r: Array = k.get("rotation", [0, 0, 0, 1])
		var q := Quaternion(float(r[0]), -float(r[1]), -float(r[2]), float(r[3])).normalized()   # UnityConv.rot
		pos.append(Vector3(-float(p[0]), float(p[1]), float(p[2])))                                # UnityConv.pos
		var a: Array = k.get("tangentIn", [0, 0, 0])
		var b: Array = k.get("tangentOut", [0, 0, 0])
		tin.append(q * Vector3(-float(a[0]), float(a[1]), float(a[2])))
		tout.append(q * Vector3(-float(b[0]), float(b[1]), float(b[2])))
		_local_up.append(q * Vector3.UP)
	_local_curves.clear()
	var n := knots.size()
	var count := n if _closed else n - 1
	for i in count:
		var j := (i + 1) % n
		_local_curves.append([pos[i], pos[i] + tout[i], pos[j] + tin[j], pos[j]])
	set_transform(Transform3D.IDENTITY)
	return true


## Zet de wereldtransform (van de Spline-node) en bouwt de afstand-tabel opnieuw.
func set_transform(xf: Transform3D) -> void:
	_local_xform = xf
	curves.clear()
	for c in _local_curves:
		curves.append([xf * c[0], xf * c[1], xf * c[2], xf * c[3]])
	knot_up.clear()
	for u in _local_up:
		knot_up.append((xf.basis * u).normalized())
	_build_table()


func transform() -> Transform3D:
	return _local_xform


func _build_table() -> void:
	_cum = PackedFloat32Array()
	_curve_of = PackedInt32Array()
	_t_of = PackedFloat32Array()
	var total := 0.0
	var prev := Vector3.ZERO
	for ci in curves.size():
		for si in SAMPLES_PER_CURVE + 1:
			if ci > 0 and si == 0:
				continue
			var t := float(si) / SAMPLES_PER_CURVE
			var p := _bezier(curves[ci], t)
			if _cum.size() > 0:
				total += p.distance_to(prev)
			_cum.append(total)
			_curve_of.append(ci)
			_t_of.append(t)
			prev = p
	length = total


static func _bezier(c: Array, t: float) -> Vector3:
	var u := 1.0 - t
	return c[0] * (u * u * u) + c[1] * (3.0 * u * u * t) + c[2] * (3.0 * u * t * t) + c[3] * (t * t * t)


static func _bezier_d(c: Array, t: float) -> Vector3:
	var u := 1.0 - t
	return (c[1] - c[0]) * (3.0 * u * u) + (c[2] - c[1]) * (6.0 * u * t) + (c[3] - c[2]) * (3.0 * t * t)


## (curve, lokale t) bij genormaliseerde booglengte t.
func _locate(t: float) -> Vector2:
	if _cum.is_empty():
		return Vector2.ZERO
	var d := clampf(t, 0.0, 1.0) * length
	var i := _cum.bsearch(d)
	if i <= 0:
		return Vector2(_curve_of[0], _t_of[0])
	if i >= _cum.size():
		return Vector2(_curve_of[_cum.size() - 1], _t_of[_cum.size() - 1])
	var d0 := _cum[i - 1]
	var d1 := _cum[i]
	var f := 0.0 if d1 <= d0 else (d - d0) / (d1 - d0)
	var c0 := _curve_of[i - 1]
	var c1 := _curve_of[i]
	var t0 := _t_of[i - 1]
	var t1 := _t_of[i]
	if c1 != c0:
		t1 = 1.0
	return Vector2(c0, lerpf(t0, t1, f))


func evaluate_position(t: float) -> Vector3:
	if curves.is_empty():
		return _local_xform.origin
	var l := _locate(t)
	return _bezier(curves[int(l.x)], l.y)


## Raaklijn (genormaliseerd) bij t.
func evaluate_tangent(t: float) -> Vector3:
	if curves.is_empty():
		return Vector3.FORWARD
	var l := _locate(t)
	var d := _bezier_d(curves[int(l.x)], l.y)
	if d.length_squared() < 1e-10:
		var c: Array = curves[int(l.x)]
		d = c[3] - c[0]
	return d.normalized()


## Omhoog-vector bij t: de knoop-omhoog-vectoren lineair gemengd. [A] (Unity mengt met een eigen slerp)
func evaluate_up(t: float) -> Vector3:
	if knot_up.size() < 2:
		return Vector3.UP
	var l := _locate(t)
	var ci := int(l.x)
	var a: Vector3 = knot_up[ci]
	var b: Vector3 = knot_up[(ci + 1) % knot_up.size()]
	var u := a.lerp(b, l.y)
	return u.normalized() if u.length_squared() > 1e-8 else Vector3.UP


## PlayerMovement.FindClosestPointOnSpline: de dichtstbijzijnde van 101 punten (i / 100). [B]
func closest_t(world_pos: Vector3) -> float:
	var best := INF
	var best_t := 0.0
	for i in 101:
		var t := float(i) / 100.0
		var d := evaluate_position(t).distance_to(world_pos)
		if d < best:
			best = d
			best_t = t
	return best_t
