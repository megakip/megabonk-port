extends RefCounted
## Rekenhulp voor draaiingen zoals Unity ze doet (Quaternion.Euler, eulerAngles, LookRotation, Rotate).
## Alles werkt met Unity-getallen ("u"): een quaternion uit Unity heeft dezelfde getallen als hier.
## Omzetten naar Godot gaat met de X-spiegel van UnityConv: positie (x,y,z) -> (-x,y,z),
## quaternion (x,y,z,w) -> (x,-y,-z,w).


static func u2g_vec(v: Vector3) -> Vector3:
	return Vector3(-v.x, v.y, v.z)


static func g2u_vec(v: Vector3) -> Vector3:
	return Vector3(-v.x, v.y, v.z)


## Unity-quaternion -> Godot-quaternion (en terug: dezelfde formule).
static func u2g_quat(q: Quaternion) -> Quaternion:
	return Quaternion(q.x, -q.y, -q.z, q.w)


static func g2u_quat(q: Quaternion) -> Quaternion:
	return Quaternion(q.x, -q.y, -q.z, q.w)


## Quaternion.Euler(e) in Unity: q = qy * qx * qz (graden).
static func u_euler(e_deg: Vector3) -> Quaternion:
	var qx := Quaternion(Vector3(1, 0, 0), deg_to_rad(e_deg.x))
	var qy := Quaternion(Vector3(0, 1, 0), deg_to_rad(e_deg.y))
	var qz := Quaternion(Vector3(0, 0, 1), deg_to_rad(e_deg.z))
	return (qy * qx * qz).normalized()


## Transform.eulerAngles in Unity (ZXY-volgorde, graden). Matrix M = Ry * Rx * Rz.
static func u_euler_angles(q: Quaternion) -> Vector3:
	var b := Basis(q.normalized())
	# M[r][c] = b[c][r] (b.x is de eerste kolom)
	var sx := clampf(-b.z.y, -1.0, 1.0)
	var ex := asin(sx)
	var ey := 0.0
	var ez := 0.0
	if cos(ex) > 0.0001:
		ey = atan2(b.z.x, b.z.z)
		ez = atan2(b.x.y, b.y.y)
	else:
		ey = atan2(-b.x.z, b.x.x)   # gimbal lock: z = 0
	return Vector3(rad_to_deg(ex), rad_to_deg(ey), rad_to_deg(ez))


## Quaternion.LookRotation(forward, up = Vector3.up) in Unity.
## [A] Bij vooruit evenwijdig aan omhoog kiest Unity een andere x-as (OrthoNormalVectorFast); hier nagebouwd.
static func u_look_rotation(forward: Vector3, up := Vector3.UP) -> Quaternion:
	if forward.length() < 0.00001:
		return Quaternion.IDENTITY
	var z := forward.normalized()
	var x := up.cross(z)
	if x.length() < 0.00001:
		x = _ortho_normal_fast(z)
	x = x.normalized()
	var y := z.cross(x)
	return Basis(x, y, z).get_rotation_quaternion().normalized()


static func _ortho_normal_fast(n: Vector3) -> Vector3:
	if absf(n.z) > 0.70710678:
		var a := n.y * n.y + n.z * n.z
		var k := 1.0 / sqrt(a)
		return Vector3(0.0, -n.z * k, n.y * k)
	var a2 := n.x * n.x + n.y * n.y
	var k2 := 1.0 / sqrt(a2)
	return Vector3(-n.y * k2, n.x * k2, 0.0)


## Quaternion.AngleAxis(graden, as) in Unity.
static func u_angle_axis(deg: float, axis: Vector3) -> Quaternion:
	if axis.length() < 0.00001:
		return Quaternion.IDENTITY
	return Quaternion(axis.normalized(), deg_to_rad(deg))


## De draaiing en schaal van de wortel van een omgezette prefab (metadata/mb_root_transform, al in Godot-zin).
static func rot_of(t: Transform3D) -> Quaternion:
	var b := t.basis
	if is_zero_approx(b.determinant()):
		return Quaternion.IDENTITY
	return b.orthonormalized().get_rotation_quaternion()


static func scale_of(t: Transform3D) -> Vector3:
	var s := t.basis.get_scale()
	return Vector3(absf(s.x), absf(s.y), absf(s.z))


## Godot-transform uit een Godot-draaiing, schaal (lokaal) en positie.
static func make_xform(rot_g: Quaternion, scale: Vector3, pos_g: Vector3) -> Transform3D:
	return Transform3D(Basis(rot_g) * Basis.from_scale(scale), pos_g)


## Mathf.RoundToInt: afronden met "half naar even" (zoals .NET Math.Round).
static func round_to_int(f: float) -> int:
	var r := floorf(f)
	var d := f - r
	if d > 0.5:
		return int(r) + 1
	if d < 0.5:
		return int(r)
	return int(r) if posmod(int(r), 2) == 0 else int(r) + 1
