extends RefCounted
## Het beeld van de power-ups, zoals het origineel (verslag: side-session-notes .../powerups_origineel.md; meting
## re/meter/scenarios/beeld_powerups.txt, docs/11 §11b "Power-ups"). Alles met de echte effecten (UnityFx).
## - Op de grond: GenericPowerup (gekleurde deeltjes PickupToColor, billboard met het pictogram, minimap-icoon) [B]
##   GenericPowerupPrefab.Set; ervoor de PickupOrb (vliegende bol met spoor) [B] PickupOrb.Set / OnCollisionEnter.
## - Oppakken: PickupEffect (vonkjes aan de speler, 0,3 s) [B] EffectManager.PickupEffect; per soort
##   EffectManager.OnPickup [B]: HeartBurst, NukePickupEffect, StonksPickup (#1002), MagnetPickupEffect op de plek van de
##   pickup; Haste/Rage/Shield = StatusEffectPickup aan de speler; Time = alleen het scherm (time_freeze_ui.gd).
## - Tijdens de werking: StatusFx (Haste/Rage/Shield, eigen klok), Shield-bol (groeien, knipperen, krimpen), Nuke-bol
##   (Explosion + KillEnemyTrigger), GoldBurst per kill tijdens Stonks; het scherm: score_ui.gd, gold_filter_ui.gd,
##   time_freeze_ui.gd.


const FX_POWERUP := "GenericPowerup"
const FX_ORB := "PickupOrb"
const FX_ORB_HIT := "PickupOrb|OrbExplosion"
const FX_PICKUP := "PickupEffect"
const FX_HEART := "HeartBurst"
const FX_NUKE_SPHERE := "NukePickupEffect|-NukeExplosion"
const FX_NUKE_BOOM := "NukePickupEffect|NukeExplosion"
const FX_MAGNET := "MagnetPickupEffect"
const FX_STONKS := "GameObject:StonksPickup@sharedassets2.assets#1002"   # het effect, niet de oude pickup #809 [B]
const FX_GOLD_BURST := "GameObject:GoldBurst@sharedassets2.assets#561"
const MAT_SHIELD := "res://assets/mb/materials/sharedassets2.assets/Forcefield_Shield @15.tres"
const MAT_NUKE := "res://assets/mb/materials/sharedassets2.assets/Forcefield_Nuke @14.tres"
const MINIMAP_LAYER := 1 << 19        # render-laag 20 = alleen de minimap (Unity-laag 14 UiCamera) [B CONTRACTS]

## MyColorUtility cctor (healthColor ... magnetColor) [B]; PickupToColor = Lerp(c, wit, 0,2).
const TYPE_COLOR := {
	"Health": Color("ff1800"), "Nuke": Color(0, 0, 0), "Time": Color("00ff97"), "Shield": Color("00ff41"),
	"Rage": Color("ff42f0"), "Haste": Color("00b4ff"), "Stonks": Color("fff814"), "Magnet": Color("ff7f19"),
}
## GenericPowerupPrefab: hpMaterial ... magnetMaterial [B]
const TYPE_MATERIAL := {
	"Health": "res://assets/mb/materials/sharedassets2.assets/m_hp @26.tres",
	"Nuke": "res://assets/mb/materials/sharedassets2.assets/m_nuke @28.tres",
	"Time": "res://assets/mb/materials/sharedassets2.assets/m_clock @24.tres",
	"Shield": "res://assets/mb/materials/sharedassets2.assets/m_shield @30.tres",
	"Rage": "res://assets/mb/materials/sharedassets2.assets/m_rage @29.tres",
	"Haste": "res://assets/mb/materials/sharedassets2.assets/m_haste @25.tres",
	"Stonks": "res://assets/mb/materials/sharedassets2.assets/m_stonks @31.tres",
	"Magnet": "res://assets/mb/materials/sharedassets2.assets/m_magnet @27.tres",
}
## StatusEffectPickup (data/_components/StatusEffectPickup) [B]
const STATUS_FX := {
	"Haste": {"fx": "HastePickupEffect", "sparks": "SparkleSphereBlue", "impact": "ProtonExplosionBlue", "feet": true, "rotate": true},
	"Rage": {"fx": "RagePickupEffect", "sparks": "SparkleSphereRed", "impact": "ProtonExplosionRed", "feet": true, "rotate": false},
	"Shield": {"fx": "ShieldPickupEffect", "sparks": "", "impact": "ProtonExplosionBlue", "feet": false, "rotate": false},
}

static var _billboard_mats := {}      # soort -> m_powerup met het pictogram van die soort


## De MeshInstance3D's direct onder een node van een UnityFx-instantie (find_children vond ze niet).
static func meshes(n: Node) -> Array:
	var out: Array = []
	if n:
		for c in n.get_children():
			if c is MeshInstance3D:
				out.append(c)
	return out


static func pickup_color(type: String) -> Color:
	var c: Color = TYPE_COLOR.get(type, Color.WHITE)
	return Color((1.0 - c.r) * 0.2 + c.r, (1.0 - c.g) * 0.2 + c.g, (1.0 - c.b) * 0.2 + c.b, (1.0 - c.a) * 0.2 + c.a)


# ------------------------------------------------------------------ op de grond
## GenericPowerup aan `parent` (pickups.gd Thing): deeltjes in de soortkleur, billboard en minimap-icoon met het
## pictogram van de soort. Geeft de UnityFx-instantie terug (de Thing draait de billboard naar de camera).
static func attach_powerup(type: String, parent: Node3D) -> Node3D:
	var inst := UnityFx.attach(FX_POWERUP, parent)
	if inst == null:
		return null
	# ps.startColor = PickupToColor [B]; welk van de twee systemen ps (#2404) is staat niet in de export: in het origineel
	# heeft de ring (CircleParticles) de soortkleur [M wereld_rij], dus allebei [A]
	inst.set_start_color(pickup_color(type), 0)
	var cp: int = inst.node_names.find("CircleParticles")
	if cp >= 0:
		inst.set_start_color(pickup_color(type), cp)
	var tm: Material = load(TYPE_MATERIAL[type]) if TYPE_MATERIAL.has(type) else null
	var icon: Node3D = inst.node("Icon")
	if icon:
		for mi in meshes(icon):
			(mi as MeshInstance3D).layers = MINIMAP_LAYER       # minimapRenderer: alleen de minimap
			if tm:
				(mi as MeshInstance3D).material_override = tm   # sharedMaterial = soortmateriaal [B]
	var rend: Node3D = inst.node("Renderer")
	if rend:
		for mi in meshes(rend):
			var bm := _billboard_material(type, (mi as MeshInstance3D).material_override)
			if bm:
				(mi as MeshInstance3D).material_override = bm
	return inst


## iconRenderer: MaterialPropertyBlock _MainTex = de textuur van het soortmateriaal [B].
static func _billboard_material(type: String, base: Material) -> Material:
	if _billboard_mats.has(type):
		return _billboard_mats[type]
	if not (base is ShaderMaterial) or not TYPE_MATERIAL.has(type):
		return null
	# m_powerup is in het spel Custom/UnlitTransparentBlended: UnityFx tekent hem met zijn teken-materiaal (uniform "tex")
	var tm := load(TYPE_MATERIAL[type]) as ShaderMaterial
	var m := (base as ShaderMaterial).duplicate() as ShaderMaterial
	if tm:
		m.set_shader_parameter("tex", tm.get_shader_parameter("albedo_tex"))
	_billboard_mats[type] = m
	return m


## LookAtCamera (invert = waar): Unity-vooruit van de camera af, dus de voorkant van de quad naar de camera [B].
static func face_camera(inst: Node3D, cam: Camera3D) -> void:
	if inst == null or cam == null:
		return
	var rend: Node3D = inst.node("Renderer")
	if rend == null:
		return
	var d := rend.global_position - cam.global_position
	if d.length_squared() < 1e-6:
		return
	var s := rend.global_basis.get_scale()
	var b := UnityConv.looking_at(d.normalized(), Vector3.UP, true)    # camera recht boven: geen waarschuwing
	rend.global_basis = b * Basis.from_scale(s)


## PickupOrb: bol + spoor in de soortkleur (Set: alle particleSystems en het spoor) [B].
static func attach_orb(type: String, parent: Node3D) -> Node3D:
	var inst := UnityFx.attach(FX_ORB, parent)
	if inst == null:
		return null
	var c := pickup_color(type)
	inst.set_start_color(c, 0)
	var ci: int = inst.node_names.find("Circle")
	if ci >= 0:
		inst.set_start_color(c, ci)
	# TrailRenderer.startColor = endColor = c [B]
	for t in inst.trails:
		var tr: Node3D = t[1]
		if "colors" in tr:
			tr.set("colors", [[c.r, c.g, c.b, c.a], [c.r, c.g, c.b, c.a]])
	return inst


# ------------------------------------------------------------------ oppakken
## EffectManager.PickupEffect: PickupEffect aan de speler, na 0,3 s terug in de pool [B].
static func pickup_effect(player: Node3D) -> void:
	if player == null:
		return
	UnityFx.spawn(FX_PICKUP, Transform3D(Basis(), player.global_position), player, {"timeout": 0.3})


## EffectManager.OnPickup [B]: het soorteffect op de plek van de pickup (Instantiate(prefab, pickupPos, identity)).
static func on_pickup(type: String, pos: Vector3, player: Node3D) -> void:
	var xf := Transform3D(Basis(), pos)
	match type:
		"Health":
			UnityFx.spawn(FX_HEART, xf)
		"Stonks":
			UnityFx.spawn(FX_STONKS, xf)
		"Magnet":
			UnityFx.spawn(FX_MAGNET, xf)
		"Haste", "Rage", "Shield":
			StatusFx.start(type, pos, player)


# ------------------------------------------------------------------ StatusEffectPickup (+ Shield)
## StatusEffectPickup [B] G/StatusEffectPickup.c: het effect hangt aan de speler (voeten of midden) met een eigen klok
## (GetTime: Haste 20 m, Rage/Shield 15 m). Al actief: alleen de inslag (pickupImpactEffect) los op de plek en de
## klok van het bestaande effect opnieuw (OnPickupTriggered). Haste draait mee met de looprichting (XZ).
## Shield [B] G/Shield.c: schaal 0 -> 5 met lerp(clamp01(dt / 0,3)), alfa 1 (in plaats van 0,121); laatste 3 s knipperen
## (alfa = 0,1 + 0,9 x clamp01((sin(t x 6 pi) + 1) / 2)); laatste 0,3 s krimpen (InOutCirc) en het zoemgeluid zachter.
class StatusFx:
	extends Node3D
	var type := ""
	var inst: Node3D = null
	var root_node: Node3D = null
	var player: Node3D = null
	var time_left := 0.0
	var duration := 0.0
	var cfg: Dictionary = {}
	var shield_mat: ShaderMaterial = null
	var shield_scale := 0.0
	var shield_color := Color(0, 1, 0.725, 1)
	var voices: Array = []
	var voice_base: Array = []
	var sparks: Node3D = null
	var sparks_scale := Vector3.ONE

	func _place_sparks() -> void:
		if sparks and player:
			sparks.global_transform = Transform3D(Basis.from_scale(sparks_scale), player.global_position)

	static func start(t: String, pos: Vector3, p: Node3D) -> void:
		if p == null:
			return
		var c: Dictionary = STATUS_FX[t]
		var m := PlayerStats.get_stat("PowerupBoostMultiplier")
		var dur := (20.0 if t == "Haste" else 15.0) * m
		# HasStatusEffect: al actief -> alleen de inslag, los op de plek; de klok van het bestaande effect opnieuw
		for n in p.get_children():
			if n is StatusFx and (n as StatusFx).type == t and not n.is_queued_for_deletion():
				(n as StatusFx).time_left = dur
				# los gespeeld: de schaal van de root erbij (Shield 5, Rage 2, Haste 1)
				UnityFx.spawn(str(c.fx) + "|" + str(c.impact), Transform3D(Basis(), pos), null,
						{"scale": 5.0 if t == "Shield" else (2.0 if t == "Rage" else 1.0)})
				return
		var s := StatusFx.new()
		s.type = t
		s.cfg = c
		s.player = p
		s.time_left = dur
		s.duration = dur
		p.add_child(s)
		s._setup()

	func _setup() -> void:
		name = "StatusFx_" + type
		inst = UnityFx.attach(str(cfg.fx), self)
		if inst == null:
			queue_free()
			return
		root_node = inst.node(str(cfg.fx))
		var h := float(player.get("collider_height")) if player.get("collider_height") != null else 2.0
		# useFeetPosition: GetRbFeetPosition, anders het midden (PlayerMovement.transform.position) [B]
		position = Vector3(0.0, -h * 0.5, 0.0) if bool(cfg.feet) else Vector3.ZERO
		# sparksEffect: aan de speler met localPosition 0 (het midden), draait niet mee [B]; hier blijft hij in de
		# instantie (pool) en volgt hij elk beeld het midden van de speler
		if str(cfg.sparks) != "":
			sparks = inst.node(str(cfg.sparks))
			if sparks:
				sparks_scale = sparks.global_basis.get_scale()
				_place_sparks()
		# Rage: het wortel-systeem (halve manen uit atlas03, plat aan de voeten) heeft in het origineel geen deeltjes
		# [M psdump 30 en 90 beelden na het oppakken: alleen SparkleSphereRed]; waarom niet is [O]. Hier dus uit.
		if type == "Rage":
			for e in inst.units:
				if int(e.get("node", -1)) == 0:
					e["armed"] = false
					for gp: GPUParticles3D in e["nodes"]:
						gp.emitting = false
		# pickupImpactEffect: naar transform.position van de speler (het midden), blijft een kind [B]
		var imp: Node3D = inst.node(str(cfg.impact))
		if imp and str(cfg.impact) != "":
			imp.global_position = player.global_position
		if type == "Shield":
			root_node.scale = Vector3.ZERO                    # Awake: localScale = 0
			for mi in root_node.get_children().filter(func(c: Node) -> bool: return c is MeshInstance3D):
				var base := load(MAT_SHIELD) as ShaderMaterial    # het origineel, niet een kopie uit de pool
				if base:
					shield_mat = base.duplicate() as ShaderMaterial
					var mc: Color = shield_mat.get_shader_parameter("main_color")
					shield_color = Color(mc.r, mc.g, mc.b, 1.0)   # _MainColor.a = 1,0 [B]
					shield_mat.set_shader_parameter("main_color", shield_color)
					(mi as MeshInstance3D).material_override = shield_mat
			_find_voices(inst)

	## De lus van de bol (Shield.sfx, retro_beam_laser) zit als _Voice in de instantie (prefab_audio.gd).
	func _find_voices(n: Node) -> void:
		for c in n.get_children():
			if c is AudioStreamPlayer:
				voices.append(c)
				voice_base.append(float(c.get("base")) if c.get("base") != null else 1.0)
			_find_voices(c)

	func _process(_d: float) -> void:
		if MyTime.paused or inst == null:
			return
		var dt := MyTime.delta
		time_left -= dt
		if bool(cfg.get("rotate", false)) and player and "velocity" in player:
			var v: Vector3 = player.velocity
			v.y = 0.0
			if v.length_squared() > 1e-4:
				# LookRotation(XZ(snelheid)): Unity-vooruit (+Z in Godot) langs de looprichting
				global_basis = Basis.looking_at(v.normalized(), Vector3.UP, true)
		if type == "Shield":
			_shield(dt)
		_place_sparks()
		if time_left <= 0.0:
			inst.release()
			inst = null
			queue_free()

	## De bol heeft een SphereCollider (r 0,5 x schaal, geen trigger) op laag DetectEnemy die alleen met vijanden botst [B]:
	## vijanden blijven erbuiten [M beeld_powerups_schild: na het oppakken staan de goblins rond de bol, niet erin].
	## Hier: elke natuurkundestap een vijand die de bol raakt horizontaal tot de rand terug (de bol is kinematisch: de
	## vijand wijkt helemaal), met de snelheid naar binnen eraf [A]. Via de arrays van EnemyManager (geen eigen API).
	func _physics_process(_d: float) -> void:
		if type != "Shield" or inst == null or MyTime.paused:
			return
		var em := Combat.enemies()
		if em == null or not ("pos" in em):
			return
		# tijdstop: de vijanden zijn kinematic (Enemy.Freeze) en twee kinematische lichamen duwen elkaar niet [B]
		if em.has_method("is_time_frozen") and em.is_time_frozen():
			return
		var r := 0.5 * shield_scale
		if r <= 0.05:
			return
		var c := root_node.global_position
		var ids: PackedInt32Array = em.query_sphere(c, r + 1.0)
		if ids.is_empty():
			return
		var pos: PackedVector3Array = em.pos
		var vel: PackedVector3Array = em.vel
		var changed := false
		for id in ids:
			var sl: int = em.id_to_slot(id)
			if sl < 0 or em.life[sl] != 1 or em.state[sl] == 1:     # L_ALIVE 1, ST_TELEPORTING 1 (enemy_manager.gd)
				continue
			var p := pos[sl]
			var er: float = em.radius[sl]
			var ey: float = p.y + float(em.cc_y[sl])
			var ehh := maxf(0.0, float(em.height[sl]) * 0.5 - er)
			var dy := clampf(c.y, ey - ehh, ey + ehh) - c.y           # dichtste punt op de capsule-as
			var dx := p.x - c.x
			var dz := p.z - c.z
			var dxz := sqrt(dx * dx + dz * dz)
			var reach := r + er
			if dxz * dxz + dy * dy >= reach * reach:
				continue
			var want := sqrt(maxf(reach * reach - dy * dy, 0.0))      # horizontale afstand tot de rand
			var nx := dx / dxz if dxz > 1e-4 else 1.0
			var nz := dz / dxz if dxz > 1e-4 else 0.0
			pos[sl] = Vector3(c.x + nx * want, p.y, c.z + nz * want)
			var v := vel[sl]
			var vin := v.x * nx + v.z * nz
			if vin < 0.0:
				vel[sl] = Vector3(v.x - vin * nx, v.y, v.z - vin * nz)
			changed = true
		if changed:
			em.pos = pos
			em.vel = vel

	func _shield(dt: float) -> void:
		var target := 5.0
		if time_left <= 0.3:
			var x := clampf(1.0 - time_left / 0.3, 0.0, 1.0)
			shield_scale = lerpf(5.0, 0.0, _in_out_circ(x))
			for i in voices.size():
				if is_instance_valid(voices[i]):
					voices[i].set("base", float(voice_base[i]) * clampf(time_left / 0.3, 0.0, 1.0))
		else:
			shield_scale = lerpf(shield_scale, target, clampf(dt / 0.3, 0.0, 1.0))
		root_node.scale = Vector3.ONE * maxf(shield_scale, 0.0001)
		if shield_mat:
			var a := 1.0
			if time_left <= 3.0:
				a = 0.1 + 0.9 * clampf((sin(MyTime.time * 3.0 * PI * 2.0) + 1.0) * 0.5, 0.0, 1.0)
			shield_mat.set_shader_parameter("main_color", Color(shield_color.r, shield_color.g, shield_color.b, a))

	static func _in_out_circ(x: float) -> float:
		if x < 0.5:
			return (1.0 - sqrt(1.0 - pow(2.0 * x, 2.0))) * 0.5
		return (sqrt(1.0 - pow(-2.0 * x + 2.0, 2.0)) + 1.0) * 0.5


# ------------------------------------------------------------------ Nuke
## Explosion + KillEnemyTrigger op NukePickupEffect [B] G/Explosion.c, G/KillEnemyTrigger.c:
## - de bol (Forcefield_Nuke) groeit in 1,0 s van 0 tot schaal 150 x m (InOutCirc, per natuurkundestap), vanaf 80 % zakt
##   de alfa naar 0; daarna weg. NukeExplosion (deeltjes + geluid Nuke) los op de plek; DamageShake op de camera.
## - Elke vijand die de rand van de bol raakt (één keer): baas 15 % van zijn max HP (DamageExternal), anders Kill.
class NukeFx:
	extends Node3D
	var inst: Node3D = null
	var sphere: Node3D = null
	var mat: ShaderMaterial = null
	var start_color := Color(1, 0.267, 0.033, 1)
	var t := 0.0
	var max_scale := 150.0
	var hit := {}

	static func start(pos: Vector3, m: float, parent: Node) -> NukeFx:
		var n := NukeFx.new()
		n.max_scale = 150.0 * m
		parent.add_child(n)
		n.global_position = pos
		n._setup()
		return n

	func _setup() -> void:
		name = "NukeFx"
		UnityFx.spawn(FX_NUKE_BOOM, Transform3D(Basis(), global_position))
		inst = UnityFx.attach(FX_NUKE_SPHERE, self)
		if inst:
			sphere = inst.node("NukePickupEffect")
			if sphere:
				sphere.scale = Vector3.ONE * 0.0001          # OnEnable: localScale = startSize (0)
				for mi in sphere.get_children().filter(func(c: Node) -> bool: return c is MeshInstance3D):
					var base := load(MAT_NUKE) as ShaderMaterial
					if base:
						mat = base.duplicate() as ShaderMaterial
						start_color = mat.get_shader_parameter("main_color")
						(mi as MeshInstance3D).material_override = mat
		# Explosion.Awake: PlayerCamera.shaker.Shake(DamageShake) [B]
		var p: Node = Run.stage.player if Run.stage else null
		if p:
			var rig: Node = p.get("camera_rig")
			if rig and rig.has_method("add_shake"):
				rig.add_shake("DamageShake")

	func _physics_process(_d: float) -> void:
		if MyTime.paused:
			return
		t += MyTime.fixed_delta
		var e := StatusFx._in_out_circ(clampf(t / 1.0, 0.0, 1.0))
		var sc := lerpf(0.0, max_scale, clampf(e, 0.0, 1.0))
		if sphere:
			sphere.scale = Vector3.ONE * maxf(sc, 0.0001)
		if mat and e >= 0.8:
			var a := lerpf(start_color.a, 0.0, (e - 0.8) / 0.2)
			mat.set_shader_parameter("main_color", Color(start_color.r, start_color.g, start_color.b, a))
		_kill(sc * 0.5)                                  # SphereCollider r 0,5 x schaal
		if t >= 1.0:
			if inst:
				inst.release()
			queue_free()

	func _kill(radius: float) -> void:
		var em := Combat.enemies()
		if em == null or radius <= 0.0:
			return
		for e in em.query_sphere(global_position, radius):
			if hit.has(e):
				continue
			hit[e] = true
			if not em.is_alive(e):
				continue
			if Combat.is_boss(e):
				Combat.damage_raw(e, 0.15 * float(em.get_max_hp(e)), "Nuke", 0.0)
			else:
				Combat.kill(e, "Nuke")


# ------------------------------------------------------------------ Stonks
## Per kill tijdens Stonks een GoldBurst op de plek van de vijand [B] EffectManager.OnEnemyDied / PickupManager
## (GoldBurstEffect). Twee codepaden doen het; of het er dan twee zijn is niet gemeten: hier één [A].
static func gold_burst(pos: Vector3) -> void:
	UnityFx.spawn(FX_GOLD_BURST, Transform3D(Basis(), pos))
