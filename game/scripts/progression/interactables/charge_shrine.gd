extends InteractableBase
## Charge Shrine (ChargeShrine.c, EncounterData.c, EncounterUtility.GetRandomStatOffers; doc 3 §4.5, §5.4).
## Sta in de zone (prefab-bol r 0,5 × schaal 25 = 12,5 m) tot de lading vol is: laadtijd 5 × (1 − 0,04 × Wrench), min 0,2 s;
## buiten de zone zakt de lading 4× zo snel. Klaar: na 0,5 s een scherm met 3 stat-aanbiedingen (eigen zeldzaamheid met Luck;
## gouden shrine 0,8 % = alles Legendary; Wrench × (1 + 0,075a)). Met Beacon wordt de shrine een genezende zone.
## Geen E-knop: can_interact is altijd onwaar [B].
## Beeld (ChargeShrine.Start/Update/OnTriggerEnter/OnTriggerExit/Complete) [B], gemeten in re/meter (scenario
## beeld_objecten, rd_objecten) [M]: GEEN ring op de grond. De zone is de Unity-bol van de root (zoneRenderer, straal
## 0,5 x 25 = 12,5 m) met Forcefield_Shrine (Kaima/Depth/ForceField, shaders/mb_forcefield.gdshader); hij staat uit tot
## je de zone in loopt, kleurt in met de lading (_MainColor = Lerp(zoneColor met alfa 0, zoneColor, lading)) en gaat uit
## als de lading weer 0 is of vol. Omdat het een bol met dieptetoets is, snijdt de grond hem af: op een helling volgt de
## rand vanzelf het terrein. zoneColor = Random.ColorHSV(tint 0-1, verzadiging 0,5-1, waarde 0,5-1) per shrine.
## Het altaar gloeit in die kleur (_EmissionColor = zoneColor x 3 x lading; bij de start 0, dus de runen zijn uit).
## Het voortgangsrondje (Canvas/Circle: HollowCircleOuter zwart + HollowCircle wit, Radial360 vanaf onder met de klok
## mee, LookAtCamera, Unlit/AlwaysOnTopUI) staat alleen aan tijdens het laden.
## Klaar [B] Complete: het echte effect ChargeShrineFinishFx (30 gloeivonken in een halve bol en 4 bliksemstrepen) op de
## plek van de shrine, het wortel-systeem in zoneColor; 0,2 s later de ScoreUi-melding '+1' 'Shrine charged!' (klank
## Player_Score). Geen tekst boven de shrine en geen ring (dat was een eigen noodeffect, CombatFx).
## Klank [B] (4 AudioSources van het prefab, playOnAwake onwaar, de code speelt ze): binnenkomen AudioStart + de lus
## AudioLoop (volume 1, toonhoogte 0,5 + lading, dus 0,5 -> 1,5), weglopen AudioAbort en de lus uit, klaar de lus uit en
## AudioComplete. De losse klanken komen uit de pool (spelen door in het beloningsvenster, zoals het origineel: geen
## AudioPauser op die bronnen); alleen de lus hangt aan de shrine en pauzeert met de boom (ChargeShrine.OnPause).

const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const SCORE_UI := preload("res://scripts/ui/score_ui.gd")
const SHRINE_PREFAB := "GameObject:ChargeShrine@sharedassets2.assets#663"           # sleutel voor PrefabAudio en UnityFx
const FINISH_FX := "GameObject:ChargeShrineFinishFx@sharedassets1.assets#3961"      # finishParticles [B]
const HEAL_FX := SHRINE_PREFAB + "|HealZone"                                        # healingZone (Beacon) [B]
const HEAL_ROOT_SCALE := 0.2     # HealZone: localScale 0,2 in het prefab [B] fx/sharedassets2.assets/ChargeShrine.json
const PITCH_START := 0.5         # [B] ctor pitchStart
const PITCH_END := 1.5           # [B] ctor pitchEnd
const CHARGE_TIME := 5.0         # [B] ctor
const GOLD_CHANCE := 0.008       # [B] goldChance
## Ver weg en niets te doen: _process staat uit tot de speler in de buurt kan zijn [A] (zelfde gedrag, minder werk per
## beeld). Wekker: na (afstand - straal - SLEEP_MARGIN) / SLEEP_VMAX - SLEEP_SLACK s, of meteen bij een teleport (player.gd
## signaal teleported). SLEEP_VMAX ruim boven elke snelheid van de speler (rennen, glijden, rails, springplanken).
const SLEEP_VMAX := 300.0        # m/s
const SLEEP_MARGIN := 2.0        # m
const SLEEP_SLACK := 0.25        # s (een beeld van de Switch met 4 natuurkundestappen is ~0,08 s)
const SLEEP_MIN := 0.1           # korter slapen loont niet

var zone_radius := 12.5
var progress := 0.0
var charging := false
var completed := false
var reward_given := false
var reward_time := 0.0
var golden := false
var zone: MeshInstance3D = null           # zoneRenderer (de bol)
var zone_color := Color(1, 1, 1)
var zone_enabled := false
var _zone_mat: ShaderMaterial = null
var _altar_mat: ShaderMaterial = null
var _circle_bg: MeshInstance3D = null      # HollowCircleOuter (zwart)
var _circle_fg: MeshInstance3D = null      # HollowCircle (wit, vult met de lading)
var _circle_alpha := 0.0                   # circleParent.alpha
var heal_zone := false
var _next_heal := 0.0
var _ct := CHARGE_TIME           # currentChargeTime: gezet bij binnenkomen (FindChargeTime in OnTriggerEnter) [B]
var not_interrupted := true      # notInterrupted (A_Charged): onwaar als je de zone verlaat tijdens het laden [A]


var _measured := false
var _loop: AudioStreamPlayer = null        # audioLoop (AudioLoop, shrine_loop), alleen zolang je laadt
var _score_time := -1.0                    # Complete: Invoke("ScorePopup", 0,2)
var sleeping := false                      # _process uit (ver weg of klaar), zie SLEEP_VMAX
var _sleep_id := 0                         # alleen de wekker van de laatste keer slapen telt


func init() -> void:
	add_to_group("mb_charge_shrine")
	Progress.tracker.on_charge_shrine_spawned()      # ChargeShrine.A_ChargeShrineSpawned [B]
	golden = randf() < GOLD_CHANCE             # Awake: Random.Range(0, 1) < goldChance [B]
	UnityFx.warm([FINISH_FX, HEAL_FX])         # het eind-effect en de HealZone nu omzetten (tijdens het laden), niet bij het klaar komen
	# Start: zoneColor = Random.ColorHSV(0, 1, 0,5, 1, 0,5, 1, 1, 1) [B]
	zone_color = Color.from_hsv(randf(), randf_range(0.5, 1.0), randf_range(0.5, 1.0), 1.0)
	_build_zone()
	_build_altar()
	_build_circle()


## Zone-straal = straal van de trigger-bol × de wereldschaal van het prefab (na het plaatsen gemeten).
func _measure() -> void:
	_measured = true
	var area := target.find_child("trigger_sphere", true, false)
	if area:
		var cs := area.find_child("shape", true, false) as CollisionShape3D
		if cs and cs.shape is SphereShape3D and cs.is_inside_tree():
			var s := cs.global_basis.get_scale()
			zone_radius = (cs.shape as SphereShape3D).radius * maxf(s.x, maxf(s.y, s.z))
	if zone_radius < 1.0:
		zone_radius = 12.5        # [A] prefab-schaal 25 × 0,5


const SPHERE_MESH := "Mesh:Sphere@unity default resources#10207"          # root-MeshFilter: Unity-bol, straal 0,5 [B]
const ZONE_MATERIAL := "Material:Forcefield_Shrine@sharedassets1.assets#78"           # Forcefield_Shrine [B]
const GOLD_MATERIAL := "Material:m_energyAltarGold@sharedassets1.assets#243"          # goldMaterial m_energyAltarGold [B]
const CIRCLE_BG_TEX := "Texture2D:HollowCircleOuter@sharedassets1.assets#2324"        # HollowCircleOuter (Image-kleur zwart) [B]
const CIRCLE_FG_TEX := "Texture2D:HollowCircle@sharedassets1.assets#2338"        # HollowCircle (Image-kleur wit) [B]
const CIRCLE_SIZE := 0.93           # doorsnede in m [M] (31 px op 17,6 m, foto shrine_laden_2s)
const CIRCLE_HEIGHT := 1.8          # midden boven de root [M] (zelfde foto)
const CIRCLE_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D tex : source_color, filter_nearest, repeat_disable;
uniform vec4 color : source_color = vec4(1.0);
uniform float fill = 1.0;
uniform float alpha = 1.0;
void fragment() {
	// Image Filled, Radial360, origin Bottom, met de klok mee (zoals op het scherm) [B]
	vec2 d = UV - vec2(0.5);
	float a = fract(atan(-d.x, d.y) / TAU + 1.0);
	if (fill < 1.0 && a > fill) {
		discard;
	}
	vec4 t = texture(tex, UV) * color;
	ALBEDO = t.rgb;
	ALPHA = t.a * alpha;
}
"""
static var _circle_shader: Shader = null


## zoneRenderer: de bol op de root (schaal 25), standaard uit (Renderer.enabled false in Start) [B].
func _build_zone() -> void:
	var mp := Data.asset(SPHERE_MESH)
	var matp := Data.asset(ZONE_MATERIAL)
	if mp == "" or matp == "" or not ResourceLoader.exists(mp) or not ResourceLoader.exists(matp):
		return
	zone = MeshInstance3D.new()
	zone.name = "Zone"
	zone.mesh = load(mp)
	_zone_mat = (load(matp) as Material).duplicate() as ShaderMaterial
	zone.material_override = _zone_mat
	zone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	zone.visible = false
	target.add_child(zone)
	_set_zone_progress(0.0)


## meshRenderer (ShrineEnergy): eigen kopie van het materiaal; goud als isGolden (Awake) [B]; emissie 0 (Start) [B].
func _build_altar() -> void:
	var mi := target.get_node_or_null("B_EnergyAltar/ShrineEnergy/mesh") as MeshInstance3D
	if mi == null:
		return
	var src: Material = mi.get_surface_override_material(0)
	if golden:
		var gp := Data.asset(GOLD_MATERIAL)
		if gp != "" and ResourceLoader.exists(gp):
			src = load(gp)
	if src is ShaderMaterial:
		_altar_mat = (src as ShaderMaterial).duplicate() as ShaderMaterial
		mi.set_surface_override_material(0, _altar_mat)
	_set_altar_progress(0.0)


func _build_circle() -> void:
	if _circle_shader == null:
		_circle_shader = Shader.new()
		_circle_shader.code = CIRCLE_SHADER
	_circle_bg = _circle_quad(CIRCLE_BG_TEX, Color(0, 0, 0, 1), 100)
	_circle_fg = _circle_quad(CIRCLE_FG_TEX, Color(1, 1, 1, 1), 101)


func _circle_quad(tex_ref: String, col: Color, prio: int) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(CIRCLE_SIZE, CIRCLE_SIZE)
	mi.mesh = q
	var m := ShaderMaterial.new()
	m.shader = _circle_shader
	var tp := Data.asset(tex_ref)
	if tp != "" and ResourceLoader.exists(tp):
		m.set_shader_parameter("tex", load(tp))
	m.set_shader_parameter("color", col)
	m.render_priority = prio
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.top_level = true
	mi.visible = false
	add_child(mi)
	return mi


## Update: _MainColor = Lerp(startColor (zoneColor, alfa 0), zoneColor, lading) [B]
func _set_zone_progress(p: float) -> void:
	if _zone_mat:
		_zone_mat.set_shader_parameter("main_color", Color(zone_color.r, zone_color.g, zone_color.b, clampf(p, 0.0, 1.0)))


## Update: _EmissionColor = zoneColor x 3 x lading [B]
func _set_altar_progress(p: float) -> void:
	if _altar_mat:
		var e := zone_color * 3.0 * p
		_altar_mat.set_shader_parameter("emission_color", Color(e.r, e.g, e.b, 1.0))


func _set_zone_enabled(on: bool) -> void:
	zone_enabled = on
	if zone:
		zone.visible = on


## Canvas/Circle met LookAtCamera (invert): naar de camera gedraaid; Image.fillAmount = lading [B].
func _update_circle() -> void:
	var on := _circle_alpha > 0.0 and not completed
	for mi in [_circle_bg, _circle_fg]:
		if mi == null:
			continue
		mi.visible = on
	if not on or _circle_bg == null or _circle_fg == null:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var pos := target.global_position + Vector3.UP * CIRCLE_HEIGHT
	var b := cam.global_basis.orthonormalized()
	for mi in [_circle_bg, _circle_fg]:
		mi.global_transform = Transform3D(b, pos)
	(_circle_fg.material_override as ShaderMaterial).set_shader_parameter("fill", clampf(progress, 0.0, 1.0))


func can_interact(_player: Node) -> bool:
	return false


func prompt_text() -> String:
	return ""


## FindChargeTime [B]: chargeTime − 0,04a × chargeTime, ondergrens 0,2 s (float32 zoals in Unity).
func charge_time() -> float:
	var w: int = Run.inventory.item_inventory.get_amount("Wrench") if Run.inventory else 0
	var inc := XpUtility.f32(XpUtility.f32(0.04 * w) * CHARGE_TIME)
	return maxf(XpUtility.f32(CHARGE_TIME - inc), 0.2)


func _process(_d: float) -> void:
	if target == null or not is_instance_valid(target) or MyTime.paused:
		return
	if not _measured:
		_measure()
	var dt := MyTime.delta
	var center := target.global_position
	if heal_zone:
		_heal_tick(center)
	if completed:
		if _score_time >= 0.0 and MyTime.time >= _score_time:
			_score_time = -1.0
			# ScorePopup: ScoreUi.AddScore(POPUP_SHRINE, "+1", true, true, 1,0): melding met gele kop '+1' en de klank
			# Player_Score [B] ChargeShrine.c ScorePopup, kop [M] re/meter beeld_shrine shrine_a004
			SCORE_UI.add_score(Data.text("Game_ScoreUi/POPUP_SHRINE", "Shrine charged!"), "+1", true, true, 1.0)
		if not reward_given and MyTime.time >= reward_time:
			reward_given = true
			if Run.inventory:
				Run.inventory.encounters.add("ChargeShrine", {}, ShrineHandler.new(golden))
		if reward_given and _score_time < 0.0 and not heal_zone:
			_sleep_done()                     # klaar: hier gebeurt niets meer
		return
	var p: Node = Run.stage.player if Run.stage else null
	var inside := false
	var dxz := INF
	if p is Node3D:
		var pp := (p as Node3D).global_position
		dxz = Vector2(pp.x - center.x, pp.z - center.z).length()
		inside = dxz <= zone_radius and absf(pp.y - center.y) < zone_radius
	if inside and not charging:
		_ct = charge_time()
		# OnTriggerEnter: circleParent.alpha = 1, zoneRenderer aan [B]
		_circle_alpha = 1.0
		_set_zone_enabled(true)
		PREFAB_AUDIO.play_child_once(SHRINE_PREFAB, "AudioStart", target.global_position)      # audioStart.Play [B]
		_start_loop()                          # audioLoop: toonhoogte 1, volume 1, Play [B]
	elif charging and not inside:
		_circle_alpha = 0.0                    # OnTriggerExit: circleParent.alpha = 0 (de bol blijft aan) [B]
		PREFAB_AUDIO.play_child_once(SHRINE_PREFAB, "AudioAbort", target.global_position)      # audioAbort.Play, audioLoop.Stop [B]
		_stop_loop()
	if inside != charging and Events.meter_probe.has_connections():
		Events.meter_probe.emit("shrine", {"what": "enter" if inside else "exit", "ct": _ct, "prog": progress, "charging": inside})
	if charging and not inside and progress > 0.0:
		not_interrupted = false
	charging = inside
	if not charging and progress <= 0.0:
		_update_circle()
		# niets te laden en ver weg: slapen tot de speler er op zijn snelst kan zijn
		if not heal_zone and p is Node3D:
			_sleep_far((dxz - zone_radius - SLEEP_MARGIN) / SLEEP_VMAX - SLEEP_SLACK)
		return
	# Update [B]: lading in float32 (bij 4,6 s geeft dat 277 beelden, niet 276) [M] doc 11 §9
	var d := XpUtility.f32(dt)
	if charging:
		progress = XpUtility.f32(XpUtility.f32(d / _ct) + progress)
	else:
		progress = XpUtility.f32(progress - XpUtility.f32(d / XpUtility.f32(_ct * 0.25)))
	if progress >= 1.0:
		progress = 1.0
		_complete()
		return
	if progress <= 0.0:
		progress = 0.0
		_set_zone_enabled(false)               # lading op 0: zoneRenderer uit [B]
	_set_zone_progress(progress)
	_set_altar_progress(progress)
	_update_circle()
	if is_instance_valid(_loop):
		_loop.pitch_scale = maxf((PITCH_END - PITCH_START) * progress + PITCH_START, 0.01)     # Update: audioLoop.pitch [B]


## Klaar en beloond: _process voor altijd uit.
func _sleep_done() -> void:
	sleeping = true
	set_process(false)


## Ver weg: _process uit tot de speler er op zijn snelst kan zijn (secs, boomtijd: staat stil in een pauze, net als de
## speler) of tot een teleport van de speler. Korter dan SLEEP_MIN (of negatief: dichtbij): wakker blijven.
func _sleep_far(secs: float) -> void:
	if secs < SLEEP_MIN:
		return
	sleeping = true
	set_process(false)
	_sleep_id += 1
	get_tree().create_timer(secs, false).timeout.connect(_wake_timer.bind(_sleep_id), CONNECT_ONE_SHOT)
	var p: Node = Run.stage.player if Run.stage else null
	if p != null and p.has_signal("teleported") and not p.is_connected("teleported", _wake):
		p.connect("teleported", _wake, CONNECT_ONE_SHOT)


## Een oude wekker (de shrine werd intussen door een teleport gewekt en sliep opnieuw) doet niets.
func _wake_timer(id: int) -> void:
	if id == _sleep_id:
		_wake()


func _wake() -> void:
	if not sleeping or completed:
		return
	sleeping = false
	set_process(true)
	var p: Node = Run.stage.player if Run.stage else null
	if p != null and is_instance_valid(p) and p.has_signal("teleported") and p.is_connected("teleported", _wake):
		p.disconnect("teleported", _wake)


## AudioLoop (shrine_loop, volume 1,0 na OnTriggerEnter): de lus van prefab_audio.gd, die de shrine volgt.
func _start_loop() -> void:
	_loop = PREFAB_AUDIO.start_child_loop(SHRINE_PREFAB, target, "AudioLoop", 1.0, 1.0)
	if is_instance_valid(_loop):
		_loop.set_process(true)


func _stop_loop() -> void:
	if is_instance_valid(_loop):
		_loop.stop()
		_loop.set_process(false)     # een stille klank-node hoeft niet elk beeld te rekenen


func _complete() -> void:
	if Events.meter_probe.has_connections():
		Events.meter_probe.emit("shrine", {"what": "done", "ct": _ct, "prog": progress, "charging": charging})
	completed = true
	reward_time = MyTime.time + 0.5
	Progress.track.on_shrine_charged(not_interrupted)    # ChargeShrine.A_Charged(notInterrupted) [B]
	INTERACTABLES_STATUS.on_used(self)      # InteractablesStatus.OnChargeShrineCharged (A_Charged) [B]
	# Complete: zoneRenderer uit, circleParent.alpha = 0 [B]; de emissie blijft zoals de laatste Update hem zette [A]
	_set_zone_enabled(false)
	_circle_alpha = 0.0
	_update_circle()
	_set_altar_progress(1.0)
	_stop_loop()                           # Complete: audioLoop.Stop, audioComplete.Play [B]
	PREFAB_AUDIO.play_child_once(SHRINE_PREFAB, "AudioComplete", target.global_position)
	# Instantiate(finishParticles, positie, identity) met ParticleSystem.startColor = zoneColor [B]: alleen het
	# wortel-systeem (de gloeivonken) krijgt de kleur, de bliksemstrepen houden de hunne
	var fx: Node3D = UnityFx.spawn(FINISH_FX, Transform3D(Basis.IDENTITY, target.global_position))
	if fx:
		fx.call("set_start_color", Color(zone_color.r, zone_color.g, zone_color.b, 1.0), 0)
	_score_time = MyTime.time + 0.2
	_hide_icons()
	if Run.inventory and Run.inventory.item_inventory.has_item("Beacon"):
		heal_zone = true
		_heal_fx(int(Run.inventory.item_inventory.get_amount("Beacon")))


## Beacon [B] Complete: healingZone.SetParent(null) en SetActive(true); HealingZone.Start (RefreshStats): localScale =
## ItemBeacon.GetRadius() (8 + 2a, items_stat.gd) en draaien naar de grondnormaal (straal 2 m omlaag vanaf 1 m boven
## de zone, whatIsGround). Beeld: de deeltjes van HealZone (AuraCircle, IceRing, HealLoop, schaalmodus Hierarchy) en de
## lus Aura (0,15, toonhoogte 1,1). Eerder een platte groene ring (CombatFx).
func _heal_fx(amount: int) -> void:
	var hz := target.get_node_or_null("HealZone") as Node3D
	if hz == null or not hz.is_inside_tree() or not UnityFx.has_fx(HEAL_FX):
		return
	var radius := 8.0 + 2.0 * float(amount)
	var pos := hz.global_position
	var basis := hz.global_basis.orthonormalized()
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP, pos + Vector3.UP + Vector3.DOWN * 2.0, 4352)
	var hit := hz.get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		var n: Vector3 = hit["normal"]
		if n.length_squared() > 1e-8 and basis.y.length_squared() > 1e-8:
			basis = Basis(Quaternion(basis.y.normalized(), n.normalized())) * basis      # FromToRotation(up, normal) * rotation
	# de wortel van "|HealZone" houdt zijn prefab-schaal (HEAL_ROOT_SCALE): x radius / 0,2 = wereldschaal radius
	var fx: Node3D = UnityFx.spawn(HEAL_FX, Transform3D(basis, pos), null, {"scale": radius / HEAL_ROOT_SCALE})
	if fx:
		PREFAB_AUDIO.start_child(SHRINE_PREFAB, fx, "HealZone")         # AudioSource playOnAwake op HealZone (lus Aura) [B]


## HealingZone [B] ItemBeacon: straal 8 + 2a; elke 0,5 s a × 0,025 × max HP (overheal toegestaan).
func _heal_tick(center: Vector3) -> void:
	if MyTime.time < _next_heal:
		return
	_next_heal = MyTime.time + 0.5
	var inv := inventory()
	var p: Node = Run.stage.player if Run.stage else null
	if inv == null or not (p is Node3D):
		return
	var a: int = inv.item_inventory.get_amount("Beacon")
	if a <= 0:
		return
	if (p as Node3D).global_position.distance_to(center) <= 8.0 + 2.0 * a and "health" in p and p.health:
		p.health.heal(a * 0.025 * float(p.health.get("max_hp")))


## Het shrine-scherm (EncounterUi, RandomStatsEncounter) [B]: 3 aanbiedingen + "Ignore Offers" (skip).
class ShrineHandler:
	extends RefCounted
	var golden := false
	var offers: Array = []

	func _init(p_golden: bool) -> void:
		golden = p_golden

	func build_payload() -> Dictionary:
		var mods := StatOffers.random_stat_offers(3, StatOffers.CHARGE_STATS, "Legendary" if golden else "")
		var w: int = Run.inventory.item_inventory.get_amount("Wrench") if Run.inventory else 0
		offers.clear()
		for m in mods:
			if w > 0:
				m["modification"] = float(m["modification"]) * (1.0 + 0.075 * w)
			offers.append(StatOffers.to_offer(m))
		return {"title": Data.text("Game_Ui/SHRINE_CHARGE_NAME", "Charge Shrine"),
			"description": Data.text("Game_Ui/SHRINE_CHARGE_DESC", "The shrine offers you a reward:"),
			"offers": offers, "can_skip": true, "can_refresh": false, "can_banish": false,
			"refreshes": 0, "skips": 0, "banishes": 0, "golden": golden}

	func on_choose(i: int) -> bool:
		if i >= 0 and i < offers.size():
			for m in offers[i]["mods"]:
				Run.inventory.change_stat_permanent(m)
		return true

	func on_skip() -> bool:
		return true
