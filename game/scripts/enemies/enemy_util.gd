extends RefCounted
## Kleine hulpfuncties voor het vijand-onderdeel.

const UNITY_FIXED_DT := 2822399.0 / 141120000.0   # TimeManager "Fixed Timestep" (doc 2 §0) [B]

static var _f32 := PackedFloat32Array([0.0])


## Rondt af naar float32 (Unity rekent de timers van de oproepers in float, doc 2 §2.2).
static func f32(x: float) -> float:
	_f32[0] = x
	return _f32[0]


## Math.Round half naar even, dan naar int (Mathf.RoundToInt, adres 0x180331070) [B]
static func round_even(x: float) -> int:
	var fl := floorf(x)
	var diff := x - fl
	if diff > 0.5:
		return int(fl) + 1
	if diff < 0.5:
		return int(fl)
	return int(fl) if int(fl) % 2 == 0 else int(fl) + 1


## Easing.InOutQuad (Unity UIElements.Experimental.Easing)
static func in_out_quad(t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	if t < 0.5:
		return 2.0 * t * t
	return 1.0 - pow(-2.0 * t + 2.0, 2.0) / 2.0


## OutQuad(t) = 1 − (1 − t)² (CircleWarning, doc 7 §1.4)
static func out_quad(t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	return 1.0 - (1.0 - t) * (1.0 - t)


## Afstand van punt p tot het verticale lijnstuk [a_y, b_y] op (x, z)
static func dist_point_vsegment(p: Vector3, x: float, z: float, y0: float, y1: float) -> float:
	var y := clampf(p.y, minf(y0, y1), maxf(y0, y1))
	return p.distance_to(Vector3(x, y, z))


## Het spel-object "speler": Run.stage.player (CharacterBody3D, CONTRACTS.md)
static func player() -> Node:
	if Run.stage and is_instance_valid(Run.stage) and "player" in Run.stage:
		var p: Variant = Run.stage.get("player")
		if p is Node and is_instance_valid(p):
			return p
	return null
