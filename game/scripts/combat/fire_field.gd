class_name FireField
extends Node3D
const WEAPON_ATTACK := preload("res://scripts/combat/weapon_attack.gd")
## Een vuurveld op de grond (Firefield.c; Flamewalker en het item Dragonfire).
## Wapen (Flamewalker) en item (Dragonfire) gelijk [B] Firefield.CheckDamage/GetHitboxRadius/TryPopDamage:
## hitbox (1 − leeftijd/duur) × r + 0,5, elke 0,4 s, en per vijand één klap × aantal velden dat deze tick raakte
## (gebundeld; de gedeelde teller numTimesEnemiesHitThisTick). Wapen: wapen-klap; item: de treffer-schade, Fire, proc 0.
## (Doc 8 zei "straal vast" voor het item: de code heeft geen aparte tak; gemeten met MbMeter 'items', doc 11.) [M]

const TICK := 0.4               # [B] collisionCooldown

var radius := 4.0
var duration := 1.5
var spawn_time := 0.0
var next_tick := 0.0
var weapon: WeaponBase = null
var item_damage := 0.0
var source := ""
var visual: MeshInstance3D = null
var fx: Node3D = null            # het prefab van het origineel (UnityFx)
var fx_ref := ""                 # dat prefab, als het een effect heeft: dan bouwt _ready geen eigen beeld
var vis_scale := 0.0
var ground_normal := Vector3.ZERO   # RaycastHit.normal van Set (nul = geen grond geraakt)


static func _make(pos: Vector3, r: float, dur: float, ref := "") -> FireField:
	var root := CombatFx.root()
	if root == null:
		return null
	var f := FireField.new()
	f.radius = r
	f.duration = maxf(dur, 0.05)
	f.spawn_time = MyTime.time
	f.fx_ref = ref if ref != "" and UnityFx.has_fx(ref) else ""
	root.add_child(f)
	f.global_position = f._snap(pos)
	f._align()
	return f


## B4 (24-10): het prefab per attack en dat van PoolManager.firefield één keer opzoeken (speldata, vast).
static var _prefab_of: Dictionary = {}        # attack-verwijzing -> prefabProjectile ("" = geen)
static var _item_prefab: Variant = null       # PoolManager.firefield ("" = geen)


## Flamewalker.
static func spawn_weapon(pos: Vector3, r: float, dur: float, w: WeaponBase) -> FireField:
	# FireFieldProjectile (het projectiel-prefab van het attack) [B]
	var ak := String(w.data.get("attack", ""))
	var pref: Variant = _prefab_of.get(ak)
	if pref == null:
		var a := Data.component("WeaponAttack", Data.ref_name(ak))
		var pr: Variant = a.get("prefabProjectile")
		pref = String(pr) if pr != null else ""
		_prefab_of[ak] = pref
	var f := _make(pos, r, dur, pref)
	if f:
		f.weapon = w
		f.source = w.id
		f._attach_fx(f.fx_ref)
	return f


## Dragonfire (item): zelfde krimpende hitbox, schade = de treffer per tik.
static func spawn(pos: Vector3, r: float, dur: float, damage: float, src: String) -> FireField:
	# PoolManager.firefield (FirefieldProc) [B]
	if _item_prefab == null:
		var pm := Data.component("PoolManager", "Managers")
		var pr: Variant = pm.get("firefield")
		_item_prefab = String(pr) if pr != null else ""
	var f := _make(pos, r, dur, _item_prefab)
	if f:
		f.item_damage = damage
		f.source = src
		f._attach_fx(f.fx_ref)
	return f


func _attach_fx(ref: String) -> void:
	if ref == "" or not UnityFx.has_fx(ref):
		return
	fx = UnityFx.attach(ref, self)
	if fx == null:
		if visual == null:
			_build_reserve()                         # het effect liet zich toch niet maken: het eigen beeld
		return
	vis_scale = 0.0
	fx.scale = Vector3.ONE * 0.001
	if visual:
		visual.queue_free()
		visual = null
	for c in get_children():
		if c is GPUParticles3D:
			c.queue_free()


## Raycast omlaag op Ground+Object; geen grond: de voeten van de speler [B] Firefield.Set.
func _snap(pos: Vector3) -> Vector3:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP, pos + Vector3.DOWN * 9999.0, (1 << 8) | (1 << 12))
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		ground_normal = hit["normal"]
		return hit["position"] + hit["normal"] * 0.05
	return Combat.player_feet() + Vector3.UP * 0.05


## Firefield.Set [B]: bij een treffer draaiing = LookRotation(ProjectOnPlane(Vector3.forward, normaal), normaal), dus
## het veld ligt langs de helling. Plat liggend zakte het op een helling half in de grond (de afgesneden vlammen in
## megakips melding 17-10-2026, beeld 07). Geen treffer: geen draaiing. Godot-basis: y = normaal, z = vooruit (+Z),
## x = y × z (door de X-spiegeling van UnityConv).
func _align() -> void:
	if ground_normal == Vector3.ZERO:
		return
	var n := ground_normal.normalized()
	var z := Vector3.BACK - n * Vector3.BACK.dot(n)
	if z.length_squared() < 1e-10:
		return                                   # LookRotation met nulvector: geen draaiing
	z = z.normalized()
	global_basis = Basis(n.cross(z), n, z)


## Het eigen beeld (vlak en deeltjes) alleen zonder effect van het origineel. Eerder bouwde _ready het altijd en gooide
## _attach_fx het daarna weg: 3,8 ms per vuurveld op de pc (een GPUParticles3D met eigen materiaal, curve- en
## kleurtextuur) [M] spawn Flamewalker 4,7 ms per schot. Let op: een GPUParticles3D.new() trekt een getal uit het gedeelde
## toeval; zonder dit eigen beeld trekt een vuurveld er een minder (tot de deeltjes eigen toeval hebben, takenlijst N-1).
func _ready() -> void:
	if fx_ref == "":
		_build_reserve()


func _build_reserve() -> void:
	visual = MeshInstance3D.new()
	visual.mesh = CombatFx.quad()
	visual.material_override = CombatFx.mat(Color(1.0, 0.4, 0.08, 0.8), CombatFx.TEX_SOFT, true, false)
	visual.rotation_degrees = Vector3(-90, 0, 0)
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(visual)
	var p := CombatFx.trail(Color(1.0, 0.5, 0.1), 0.9, 32, 0.6)
	var pm := p.process_material as ParticleProcessMaterial
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = radius * 0.7
	pm.gravity = Vector3(0, 3.0, 0)
	add_child(p)


func current_radius() -> float:
	return (1.0 - clampf((MyTime.time - spawn_time) / duration, 0.0, 1.0)) * radius + 0.5


func _physics_process(_d: float) -> void:
	if MyTime.paused:
		return
	if MyTime.time >= spawn_time + duration:
		if is_instance_valid(fx):
			fx.release()
			fx = null
		queue_free()
		return
	if MyTime.time < next_tick:
		return
	next_tick = MyTime.time + TICK
	var r := current_radius()
	var b := HitBatcher.get_for("mb_batch_firefield")
	var first := true
	for e in Combat.overlap(global_position, r):
		if weapon:
			b.add(e, weapon)
			# Firefield.TryPopDamage: EnemyHitEffect (GeneralProjectileHit), useSfx alleen de eerste [B]; bron altijd
			# EWeapon.Flamewalker (vast in de code, Firefield.c:1221) [B]: treffer-pool per bron, 20
			var rnd := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)).limit_length(1.0) * 0.5
			if _fx_room():          # B4: het toeval hierboven blijft altijd getrokken (zelfde volgorde)
				WEAPON_ATTACK.spawn_hit("", Combat.enemy_center(e) + rnd, Vector3.ZERO, true, first, Color(1, 0.9, 0.6), "Flamewalker")
			first = false
		else:
			b.add_item(e, item_damage, source, "Fire")


## B4 (24-10): treffer-effecten van alle vuurvelden samen in deze tik (bron Flamewalker, pool 20 per bron). Binnen een tik komt
## geen plek vrij (effecten gaan pas in het beeld terug), dus vanaf de 21e poging kan spawn_hit niets meer starten (geen
## effect, geen klank): zelfde uitkomst, zonder enemy_center en spawn_hit. Zonder UnityFx-effect voor de standaard-treffer
## (de terugval CombatFx.hit) krijgt elke vijand er een, zoals eerder.
static var _fx_pf := -1
static var _fx_n := 0
static var _std_hit_fx := -1

static func _fx_room() -> bool:
	var pf := Engine.get_physics_frames()
	if pf != _fx_pf:
		_fx_pf = pf
		_fx_n = 0
	_fx_n += 1
	if _fx_n <= 20:
		return true
	if _std_hit_fx < 0:
		_std_hit_fx = 1 if UnityFx.has_fx(WEAPON_ATTACK.DEFAULT_HIT) else 0
	return _std_hit_fx == 0


func _process(dt: float) -> void:
	if fx:
		# Firefield.Update [B]: schaal -> lerp naar (1 − leeftijd/duur) × straal met factor clamp(dt × 18; 0; 1)
		var target := (1.0 - clampf((MyTime.time - spawn_time) / duration, 0.0, 1.0)) * radius
		vis_scale = lerpf(vis_scale, target, clampf(MyTime.delta * 18.0, 0.0, 1.0))
		fx.scale = Vector3.ONE * maxf(vis_scale, 0.001)
	if visual:
		var r := current_radius()
		visual.scale = Vector3(r * 2.0, r * 2.0, 1.0)
