extends RefCounted
## Hoe ver een interactable van de speler is, zoals DetectInteractables.FixedUpdate het rekent [B]
## (C/Assets/Scripts/Inventory__Items__Pickups/Interactables/DetectInteractables.c):
##   Physics.OverlapSphere(transform.position, interactableRange, whatIsInteractable), en per collider met tag
##   "Interactable" en een BaseInteractable op hetzelfde GameObject: Vector3.Distance(midden, Collider.ClosestPoint(midden)).
##   Het kleinste wint (en CanInteract moet waar zijn). Staat de speler in de collider, dan is de afstand 0.
##   - transform.position = het midden van de speler (DetectInteractables zit op de wortel van Player, CapsuleCollider
##     center 0, hoogte 3; data/_hierarchy/level2/Player.json).
##   - interactableRange = 5,0 (constructor; de prefab zet hem niet: data/_components/DetectInteractables/Player.json).
##   - whatIsInteractable = 135680 = lagen 9 DetectPlayer, 12 Object, 17 GroundAndObject.
## Dus niet tot het draaipunt van het object: bij grote colliders (baas-spawner 24,8 m breed, shrines, challenge) kan het
## van veel verder. Gemeten in het origineel (scenario interactie_afstand, docs/11 §11b): gekozen precies als die
## afstand <= 5 m; baas-spawner tot 17 m vanaf het midden, challenge 7,5 m, Moai 6,5 m.
## De colliders komen uit de prefab (mb_godot_export.py): CollisionObject3D-kinderen (col_*, trigger_*) van de node met de
## MonoBehaviour, met hun CollisionShape3D. Geen collider in de export: distance() geeft -1 (de speler valt dan terug
## op interact_position()).
## Dit script heeft geen class_name (headless runs kennen nieuwe class_names pas na een editor-scan): preload het.

const RANGE := 5.0                                  # DetectInteractables.interactableRange [B]
const MASK := (1 << 9) | (1 << 12) | (1 << 17)      # whatIsInteractable.m_Mask 135680 [B]
const TAG_INTERACTABLE := 20003                     # TagManager: eigen tags vanaf 20000, "Interactable" is de 4e [B]
const META := "_interact_shapes"


## Afstand van p (midden van de speler) tot de colliders van target; INF als het spel dit object niet vindt (andere laag
## of tag); -1 als target geen collider heeft in de export.
static func distance(target: Node3D, p: Vector3) -> float:
	var shapes := shapes_of(target)
	if shapes.is_empty():
		return -1.0
	if int(target.get_meta("mb_tag", 0)) != TAG_INTERACTABLE or ((MASK >> int(target.get_meta("mb_layer", 0))) & 1) == 0:
		return INF
	# snel overslaan: verder dan RANGE van de omhullende bol van alle vormen
	if target.global_position.distance_to(p) - _bound(target, shapes) > RANGE:
		return INF
	var best := INF
	for cs: CollisionShape3D in shapes:
		if not is_instance_valid(cs) or cs.disabled or cs.shape == null:
			continue
		best = minf(best, shape_distance(cs.shape, cs.global_transform, p))
	return best


## De CollisionShape3D's van het GameObject zelf (Unity: alleen colliders op het GameObject met de BaseInteractable),
## eenmaal opgezocht en op de node bewaard.
static func shapes_of(target: Node3D) -> Array:
	if target.has_meta(META):
		return target.get_meta(META)
	var out: Array = []
	for co in target.get_children():
		if co is CollisionObject3D and co.has_meta("mb_collider"):
			for cs in co.get_children():
				if cs is CollisionShape3D:
					out.append(cs)
	target.set_meta(META, out)
	return out


## Straal van een bol rond target.global_position waar alle vormen in passen (eenmaal berekend; objecten bewegen niet).
static func _bound(target: Node3D, shapes: Array) -> float:
	if target.has_meta(META + "_r"):
		return float(target.get_meta(META + "_r"))
	var r := 0.0
	var complete := true
	for cs: CollisionShape3D in shapes:
		if not is_instance_valid(cs) or cs.shape == null:
			complete = false             # mesh-vorm nog niet gezet: niet bewaren
			continue
		var xf := cs.global_transform
		var s := xf.basis.get_scale().abs()
		var k := maxf(s.x, maxf(s.y, s.z))
		var e := 0.0
		var sh := cs.shape
		if sh is BoxShape3D:
			e = ((sh as BoxShape3D).size * 0.5).length()
		elif sh is SphereShape3D:
			e = (sh as SphereShape3D).radius
		elif sh is CapsuleShape3D:
			e = maxf((sh as CapsuleShape3D).height * 0.5, (sh as CapsuleShape3D).radius)
		elif sh is ConvexPolygonShape3D:
			for q in (sh as ConvexPolygonShape3D).points:
				e = maxf(e, q.length())
		r = maxf(r, xf.origin.distance_to(target.global_position) + e * k)
	if complete:
		target.set_meta(META + "_r", r)
	return r


## Collider.ClosestPoint: afstand van p tot de vorm (0 als p erin ligt). Box, bol, capsule en convexe mesh, zoals Unity
## (ClosestPoint werkt alleen voor die vier).
static func shape_distance(shape: Shape3D, xf: Transform3D, p: Vector3) -> float:
	if shape is BoxShape3D:
		var h := (shape as BoxShape3D).size * 0.5
		var lp := xf.affine_inverse() * p
		var q := Vector3(clampf(lp.x, -h.x, h.x), clampf(lp.y, -h.y, h.y), clampf(lp.z, -h.z, h.z))
		return (xf * q).distance_to(p)
	if shape is SphereShape3D:
		var s := xf.basis.get_scale().abs()
		var r := (shape as SphereShape3D).radius * maxf(s.x, maxf(s.y, s.z))   # Unity: straal × grootste schaal
		return maxf(0.0, xf.origin.distance_to(p) - r)
	if shape is CapsuleShape3D:
		var c := shape as CapsuleShape3D
		var s := xf.basis.get_scale().abs()
		var r := c.radius * maxf(s.x, s.z)
		var half := maxf(0.0, c.height * 0.5 * s.y - r)
		var axis := xf.basis.y.normalized()
		var q := Geometry3D.get_closest_point_to_segment(p, xf.origin - axis * half, xf.origin + axis * half)
		return maxf(0.0, q.distance_to(p) - r)
	if shape is ConvexPolygonShape3D:
		return hull_distance((shape as ConvexPolygonShape3D).points, xf, p)
	return INF


## Afstand van p tot het convexe omhulsel van de punten (GJK, Gilbert-Johnson-Keerthi 1988, punt tegen omhulsel): het
## punt van het omhulsel dat het dichtst bij p ligt, via steeds kleinere simplexen (punt, lijn, driehoek, viervlak).
static func hull_distance(points: PackedVector3Array, xf: Transform3D, p: Vector3) -> float:
	if points.is_empty():
		return INF
	var w := PackedVector3Array()
	w.resize(points.size())
	for i in points.size():
		w[i] = xf * points[i] - p          # zo is p de oorsprong
	var simplex: Array = [w[0]]
	var v := w[0]
	for _it in 64:
		if v.length_squared() < 1e-12:
			return 0.0
		var s := _support(w, -v)
		if v.length_squared() - v.dot(s) <= 1e-6 * maxf(1.0, v.length_squared()):
			break                          # geen punt meer dat dichterbij brengt
		simplex.append(s)
		var res := _closest_on_simplex(simplex)
		v = res[0]
		simplex = res[1]
		if simplex.size() == 4:
			return 0.0                     # de oorsprong ligt in het viervlak, dus in het omhulsel
	return v.length()


static func _support(w: PackedVector3Array, d: Vector3) -> Vector3:
	var best := w[0]
	var bd := best.dot(d)
	for i in range(1, w.size()):
		var x := w[i].dot(d)
		if x > bd:
			bd = x
			best = w[i]
	return best


## Het punt van de simplex dat het dichtst bij de oorsprong ligt, en de kleinste deel-simplex waarop het ligt.
static func _closest_on_simplex(s: Array) -> Array:
	match s.size():
		1:
			return [s[0], s]
		2:
			return _closest_segment(s[0], s[1])
		3:
			return _closest_triangle(s[0], s[1], s[2])
		_:
			return _closest_tetra(s[0], s[1], s[2], s[3])


static func _closest_segment(a: Vector3, b: Vector3) -> Array:
	var ab := b - a
	var den := ab.length_squared()
	var t := 0.0 if den < 1e-12 else clampf(-a.dot(ab) / den, 0.0, 1.0)
	if t <= 0.0:
		return [a, [a]]
	if t >= 1.0:
		return [b, [b]]
	return [a + ab * t, [a, b]]


## Ericson, Real-Time Collision Detection §5.1.5 (ClosestPtPointTriangle), met de oorsprong als punt.
static func _closest_triangle(a: Vector3, b: Vector3, c: Vector3) -> Array:
	var ab := b - a
	var ac := c - a
	var ap := -a
	var d1 := ab.dot(ap)
	var d2 := ac.dot(ap)
	if d1 <= 0.0 and d2 <= 0.0:
		return [a, [a]]
	var bp := -b
	var d3 := ab.dot(bp)
	var d4 := ac.dot(bp)
	if d3 >= 0.0 and d4 <= d3:
		return [b, [b]]
	var vc := d1 * d4 - d3 * d2
	if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
		var t := d1 / (d1 - d3)
		return [a + ab * t, [a, b]]
	var cp := -c
	var d5 := ab.dot(cp)
	var d6 := ac.dot(cp)
	if d6 >= 0.0 and d5 <= d6:
		return [c, [c]]
	var vb := d5 * d2 - d1 * d6
	if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
		var t := d2 / (d2 - d6)
		return [a + ac * t, [a, c]]
	var va := d3 * d6 - d5 * d4
	if va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0:
		var t := (d4 - d3) / ((d4 - d3) + (d5 - d6))
		return [b + (c - b) * t, [b, c]]
	var den := va + vb + vc
	if absf(den) < 1e-18:
		return _closest_segment(a, b)      # platte driehoek
	var v := vb / den
	var w := vc / den
	return [a + ab * v + ac * w, [a, b, c]]


## Viervlak: ligt de oorsprong erin, dan de hele simplex terug (afstand 0); anders de dichtste zijvlak-driehoek waar de
## oorsprong buiten ligt (Ericson §5.1.6).
static func _closest_tetra(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> Array:
	var best: Array = [Vector3.ZERO, [a, b, c, d]]
	var best_d := INF
	var faces := [[a, b, c, d], [a, c, d, b], [a, d, b, c], [b, d, c, a]]
	for f in faces:
		var p0: Vector3 = f[0]
		var p1: Vector3 = f[1]
		var p2: Vector3 = f[2]
		var opp: Vector3 = f[3]
		var n := (p1 - p0).cross(p2 - p0)
		var so := -p0.dot(n)                  # kant van de oorsprong
		var sd := (opp - p0).dot(n)           # kant van het vierde punt
		if so * sd >= 0.0 and absf(sd) > 1e-12:
			continue                          # oorsprong aan de binnenkant van dit vlak
		var res := _closest_triangle(p0, p1, p2)
		var dd: float = (res[0] as Vector3).length_squared()
		if dd < best_d:
			best_d = dd
			best = res
	return best
