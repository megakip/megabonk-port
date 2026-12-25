extends Node3D
## Pickups van een stage (PickupManager.c, Pickup.c, XpVisuals.c, MoneyUtility.c, MoneyFlying.c, SilverFlying.c,
## PickupOrb.c, EffectManager.CheckChestSpawn; doc 3 §3.1-3.3, §5.1-5.2). Luistert op Events.enemy_died.
## - XP-orbs: 2 m boven de grond + een horizontale verschuiving van 0-1 m; samensmelten binnen stackRadius =
##   lerp(0,5; 8; clamp01(gameTimer/900)) (elke 10 s bijgewerkt); max 300 (oudste bij de op één na oudste).
## - Oppakken: vanaf afstand < PickupRange + 0,5; eerst terugdeinzen (−20), dan versnellen naar 50 (k 2,5);
##   opgepakt bij afstand² < 0,25 (snelheid > 50: < 1,0). Powerups pas binnen 4 m.
## - Goud vliegt meteen naar je toe (munten van 20/5/1, max 30); silver max 1 per 60 / SilverIncreaseMultiplier s.
## - Power-ups: het beeld (bol, het ding op de grond, oppakken, tijdens de werking) staat in powerup_fx.gd.
## Snelheid (veel orbs; zelfde uitkomst, zelfde volgorde) [A]: orbs blijft oudste eerst (volgnummer seq oplopend). Daarnaast
## _following (de volgende orbs, oudste eerst) voor _fixed_pickup en het bewegen, een raster _grid (cellen van ORB_CELL m)
## met de niet-volgende orbs voor het samensmelten en het beginnen met volgen, en _draw_orbs schrijft alleen wat
## verandert in een eigen kopie van de buffer (_buf; een weggehaalde orb schuift de plekken erachter op met één
## kopieeractie) en geeft die één keer per beeld aan de GPU (multimesh_set_buffer).
## legacy = de oude lussen over alle orbs (de maat: scripts/tools/test_pickups_equiv.gd vergelijkt de MultiMesh-buffer
## per beeld en de volgorde van queue_xp bit voor bit).

signal powerup_picked(type: String, pos: Vector3)              # Pickup.A_PickupTriggered (power-ups)
signal status_effect_added(type: String, is_new: bool)         # PlayerStatusEffects.A_StatusEffectAdded
signal status_effect_removed(type: String)                     # A_StatusEffectRemoved

const MAX_XP := 300                      # [B] PickupManager.maxXpObjects
const COMBINE_THRESHOLD := 500           # [B] PickupStackableList.combineThreshold
const MAX_POWERUPS := 50                 # [B] maxPowerupsOnMap
const MAX_COINS := 30                    # [B] MoneyFlying.maxMoneyObjects / pool
const MAX_BORGARS := 20
const BASE_POWERUP_CHANCE := 0.01        # [B] Enemy.basePowerupDropChance
const POWERUPS := ["Health", "Haste", "Magnet", "Nuke", "Rage", "Shield", "Stonks", "Time"]   # [B] PickupManager ctor
const XP_COLORS := [Color(0.439, 0.769, 1.0), Color(1.0, 0.9725, 0.3843), Color(1.0, 0.3443, 0.3627)]   # [B] XpVisuals
const XP_SCALES := [1.0, 1.25, 1.5]
const ECHO_COLOR := Color(0.9154, 0.5236, 1.0)
const GOLD_COLOR := Color(1.0, 0.929, 0.353)          # [B] MoneyFlying tier 1/2
const GOLD_COLOR_BIG := Color(1.0, 0.376, 0.698)      # tier 3
const SILVER_COLOR := Color(0.733, 0.784, 0.851)     # [B] SilverFlying startColor
const POWERUP_TEX := {
	"Health": "res://assets/mb/textures/Heart @139.png", "Nuke": "res://assets/mb/textures/nuke @174.png",
	"Time": "res://assets/mb/textures/i_Clock @179.png", "Shield": "res://assets/mb/textures/shield @175.png",
	"Rage": "res://assets/mb/textures/rage @129.png", "Haste": "res://assets/mb/textures/Haste @160.png",
	"Stonks": "res://assets/mb/textures/Stonks @161.png", "Magnet": "res://assets/mb/textures/Clock @156.png",
}   # [B] GenericPowerupPrefab: m_hp, m_nuke, m_clock, m_shield, m_rage, m_haste, m_stonks, m_magnet
const GROUND_MASK := (1 << 8) | (1 << 12)
const PFX := preload("res://scripts/progression/powerup_fx.gd")
const XP_GEMS := preload("res://scripts/progression/xp_gems.gd")
const SCORE_UI := preload("res://scripts/ui/score_ui.gd")
const ORB_RADIUS := 0.71                 # PickupOrb: SphereCollider r 0,355 x schaal 2 [B]
const ORB_CELL := 8.0                    # m, cel van _grid (stackRadius tot 8 m: 3 x 3 cellen) [A]
const GRID_EPS := 0.01                   # m, speling voor afronding (float32) bij het kiezen van de cellen
const FRAME_EPS := 1e-4                  # s, eerder opnieuw rekenen dan de grens van het animatiebeeld
const STRIDE := 20                      # floats per orb in de MultiMesh: transform 12, kleur 4, custom 4
# open kist (EffectManager.openChestNormal) [B] data/_hierarchy/sharedassets2.assets/OpenChest.json
const OPEN_CHEST_REF := "GameObject:OpenChest@sharedassets2.assets#488"
const OPEN_CHEST_FBX := "res://assets/mb/models/OpenChest/OpenChest.fbx"          # Cube (SkinnedMeshRenderer) met botten
const OPEN_CHEST_MAT := "res://assets/mb/materials/sharedassets1.assets/m_chest @324.tres"
const OPEN_CHEST_CONTROLLER := "Animator_ChestFreeOpened"
const OPEN_CHEST_INTRO := "IdleFreeChestIntro"
const OPEN_CHEST_IDLE := "IdleFreeChest"
const OPEN_CHEST_CLIP_LEN := 0.666667     # stopTime van beide clips [B]
const OPEN_CHEST_EXIT := 0.625            # IdleFreeChestIntro -> IdleFreeChest: exit time 0,625, vaste duur 0,25 s [B]
const OPEN_CHEST_BLEND := 0.25
const OPEN_CHEST_RAYS := "RayLegendary (2)"                 # ParticleSystem op het Root-bot, met RayMoving (3) [B]
const CHEST_ENCOUNTER := preload("res://scripts/progression/interactables/interactable_chest.gd").ENCOUNTER
const CLIP_EULER := preload("res://scripts/core/clip_euler.gd")
const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): XP-bollen en buit
const UM := preload("res://scripts/map/unity_math.gd")
const QUALITY := preload("res://scripts/core/quality.gd")
## LOW_END (Switch, 24-10, stap H2) [A, eigen keuze]: hoogstens zoveel XP-orbs tegelijk naar de speler laten vliegen; wat er
## boven komt wordt meteen opgezogen (dezelfde XP, geen vlucht, geen oppak-effect). Sleutel orb_follow_max in Quality.LOW_END
## mag dit getal vervangen. Pc: geen plafond.
const LOW_END_FOLLOW_MAX := 80
## LOW_END (Switch, 24-10, U-beeld) [A, eigen keuze]: bij beelden langer dan ANIM_SLOW_DT (< ~33 fps) wordt de animatie van de
## kristallen (7 beelden per 0,617 s) voor elke orb hoogstens om het n-de beeld opnieuw gekozen (de helft van de orbs per beeld):
## bij 12-19 fps is bijna elke orb elk beeld aan de beurt, en dat kostte ~0,8 us per orb (~0,2 ms per beeld bij 200 orbs op de
## pc, ~1 ms op de Switch). Daarmee ~6-9 animatiebeelden per seconde in plaats van ~12-19. Korte beelden (>= 33 fps, ook de
## tests met --fixed-fps 60) en de pc: elk beeld, bit voor bit zoals eerst. Sleutel orb_anim_every in Quality.overrides (1 = uit).
const LOW_END_ANIM_EVERY := 2
const ANIM_SLOW_DT := 0.03
const GEM_LOOP := XP_GEMS.LOOP                   # dezelfde getallen als XP_GEMS.frame_index / frame_left (inline in _draw_orbs)
const GEM_FRAMES := XP_GEMS.FRAMES
const GEM_BASE := float(XP_GEMS.SHEET_ROW * XP_GEMS.SHEET_COLS)

static var next_silver_time := 60.0      # [B] MoneyUtility cctor; nooit teruggezet
static var _open_chest_scene: PackedScene = null
static var _open_chest_lib: AnimationLibrary = null   # eigen kopie van de clips, één keer goed gezet (gedeeld)

var orbs: Array = []                     # Orb, oudste eerst (alleen via _orbs_append / _orbs_pop_front / _orbs_remove_at)
var coins: Array = []
var others: Array = []                   # powerups, Borgars, open kisten
var stack_radius := 0.5
var _next_slow := 0.0
# PickupManager.lastPowerupAtTime: geen startwaarde in de ctor, dus 0 bij elke nieuwe stage, terwijl MyTime.time doorloopt [B].
# Eerder -1000: de kans (2 x clamp01((tijd - laatste) / 120) x 0,01) was zo vanaf het begin maximaal; in de eerste
# minuten van een run vielen power-ups ~10 x te vaak (meter: PickupOrbSpawn bij de killall in 3-4 van de 21 runs, het
# origineel 0) [M] geluid_wapen
var last_powerup_time := 0.0
var last_chest_roll_time := 0.0          # EffectManager: per stage, alleen door de worp bijgewerkt
var first_elite_done := false
var active_powerups: Dictionary = {}     # soort -> eindtijd (MyTime.time)
var _mm: MultiMeshInstance3D = null
const COIN_GOLD := "MoneyFlying"
const COIN_SILVER := "SilverFlying"
var _coin_mm := {}          # prefab -> MultiMeshInstance3D
var _coin_sheet := {}       # prefab -> [rij, beelden] (xp_gems.sheet_of)
var _shatter_cd: Dictionary = {}
var _xp_of := {}                         # EnemyData-naam -> xp (float): Data.so één keer per soort (24-10, H1)
var _n_gold := 0                         # aantal gouden munten in coins (was: _coin_count liep elke keer over de lijst)
var _n_silver := 0                       # aantal zilveren munten
var _follow_cap := -1                    # LOW_END: plafond voor vliegende orbs (-1 = nog niet bepaald, 0 = geen)
var _anim_every := -1                    # orb_anim_every (U-beeld): -1 = nog niet bepaald
var _anim_phase := 0
var _mm_vis := -2                        # visible_instance_count die _mm nu heeft (-2 = nog niet gezet)
var _cm_g: MultiMesh = null              # de munten-MultiMeshes (goud, zilver) en hun blad [rij, beelden] (U-beeld)
var _cm_s: MultiMesh = null
var _sh_g := [0, 1.0]
var _sh_s := [0, 1.0]
var _cv_g := -1                          # visible_instance_count van goud en zilver (-1 = nog niet gezet)
var _cv_s := -1
var _absorb: Array = []                  # orbs die dit moment meteen worden opgezogen (zie _start_follow)
var legacy := false                      # de oude lussen (de maat), zie de kop
var _seq := 0
var _seqs := PackedInt64Array()          # orbs[i].seq
var _following: Array = []               # volgende orbs, in de volgorde van orbs
var _fseqs := PackedInt64Array()         # _following[i].seq
var _grid := {}                          # Vector2i -> Array: de niet-volgende orbs per cel
var _nf := 0                             # aantal orbs in _grid
var _any_shatter := false                # een orb met Shattered Knowledge volgt: bewegen via de oude lus (schade-volgorde)
var _buf := PackedFloat32Array()         # de orb-MultiMesh zoals de GPU hem krijgt (STRIDE per plek)
var _stale := PackedFloat32Array()       # _buf bij het laatste tekenen (gedeeld tot _buf verandert)
var _drawn := 0                          # plekken 0.._drawn-1 horen bij orbs[0.._drawn-1] (getekend, daarna niets verschoven)
var _buf_dirty := false
var _touched: Array = []                 # orbs met een andere waarde of echo sinds het tekenen
var _slot_frame := PackedFloat64Array()  # per plek: het laatst geschreven animatiebeeld
var _slot_next := PackedFloat64Array()   # per plek: vanaf deze MyTime.time het beeld opnieuw uitrekenen
var _last_now := -INF
var draw_log := PackedFloat32Array()     # test (legacy): elke schrijfactie naar de orb-MultiMesh (STRIDE per plek); leeg = uit


class Orb:
	var pos := Vector3.ZERO
	var value := 1.0
	var following := false
	var speed := 0.0
	var ready_at := 0.0
	var echo := false
	var tier := 0                        # maat: volgt de waarde (samensmelten maakt hem groter)
	var ctier := 0                       # kleur: het tier bij het maken; later verandert de kleur niet [M] beeld_xp
	var born := 0.0                      # begin van de animatie van het kristal (lus van 0,5 s)
	var shatter := false
	var seq := 0                         # volgnummer: orbs is oplopend gesorteerd
	var cell := Vector2i.ZERO            # cel in _grid (alleen niet-volgend)
	var touched := false
	var absorb := false                  # staat in _absorb (LOW_END)


class Flyer:
	extends RefCounted       # U-beeld (24-10): was een Node3D (add_child, global_position en queue_free per munt); alleen de plek, het gedrag en het beeld tellen
	var value := 1.0
	var speed := -20.0
	var rnd_dir := Vector3.UP
	var rnd_t := 0.0
	var last := Vector3.ZERO
	var silver := false
	var born := 0.0          # voor het beeld van de munt (xp_gems.frame_of)
	var size := 1.0          # MoneyFlying.RefreshVisuals: transform-schaal 0,4 / 0,8 / 1,0 [B]; zilver: startSize 1,5
	var color := Color.WHITE
	var pos := Vector3.ZERO  # de plek van de munt (was global_position van de Node3D)


func _ready() -> void:
	name = "Pickups"
	process_physics_priority = 100              # OnTriggerStay na de stap van de speler (_physics_process)
	Events.tick.connect(_fixed_pickup)          # Pickup.FixedUpdate vóór de stap
	Events.enemy_died.connect(_on_enemy_died)
	Events.player_healed.connect(_on_player_healed)
	UnityFx.warm([PFX.FX_POWERUP, PFX.FX_ORB, PFX.FX_PICKUP])
	_mm = MultiMeshInstance3D.new()
	_mm.multimesh = XP_GEMS.make_multimesh(MAX_XP + 64)
	_slot_frame.resize(MAX_XP + 64)
	_slot_next.resize(MAX_XP + 64)
	_buf.resize((MAX_XP + 64) * STRIDE)
	_stale = _buf
	_mm.material_override = XP_GEMS.material()      # het pixel-kristal van XpPickup (xp_gems.gd)
	_mm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mm.top_level = true
	add_child(_mm)
	# munten: één billboard-deeltje van MoneyFlying / SilverFlying (de draaiende pixel-munt uit Atlas02) [B]; eerder een
	# zacht rondje (CombatFx.sprite) [M] fx_wapen log_fx
	for k in [COIN_GOLD, COIN_SILVER]:
		var cm := MultiMeshInstance3D.new()
		cm.multimesh = XP_GEMS.make_multimesh(MAX_COINS * 4 + 16)
		cm.material_override = XP_GEMS.material_of(k)
		cm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		cm.top_level = true
		add_child(cm)
		_coin_mm[k] = cm
		_coin_sheet[k] = XP_GEMS.sheet_of(k)
	_cm_g = (_coin_mm[COIN_GOLD] as MultiMeshInstance3D).multimesh
	_cm_s = (_coin_mm[COIN_SILVER] as MultiMeshInstance3D).multimesh
	_sh_g = _coin_sheet[COIN_GOLD]
	_sh_s = _coin_sheet[COIN_SILVER]


# ------------------------------------------------------------------ vijand dood
## PickupManager.OnEnemyDied + MoneyUtility.OnEnemyDied + EffectManager.CheckChestSpawn [B].
func _on_enemy_died(_id: int, pos: Vector3, enemy_name: String, flags: int) -> void:
	var pk := PERF_LOG.sys_in(PERF_LOG.S_XP) if PERF_LOG.sys_on else -9   # [perf sys] buit bij een kill
	var inv: Node = Run.inventory
	var xp: float = _xp_of.get(enemy_name, -1.0)
	if xp < 0.0:
		xp = float(Data.so("EnemyData", enemy_name).get("xp", 1))
		_xp_of[enemy_name] = xp
	if flags & 1:
		xp = XpUtility.round_half_even(xp * XpUtility.ELITE_XP_MULTIPLIER)
	var n := 1
	if inv and inv.item_inventory.has_item("EchoShard"):
		var es: ItemBase = inv.item_inventory.items["EchoShard"]
		if randf() < es.chance():
			n += 1
	for i in n:
		var o := spawn_xp(pos, xp if i == 0 else 1.0)
		if o and i != 0:
			o.echo = true
			_touch(o)                            # kan een bestaande orb zijn (samengesmolten): kleur opnieuw
	# powerup [B]: 2 × clamp01((tijd − laatste)/120) × 0,01 × PowerupChance; niet in de final swarm
	if not MyTime.final_swarm_running and _count_powerups() < MAX_POWERUPS:
		var t := clampf((MyTime.time - last_powerup_time) / 120.0, 0.0, 1.0)
		if randf() < 2.0 * t * BASE_POWERUP_CHANCE * PlayerStats.get_stat("PowerupChance"):
			spawn_powerup_orb(POWERUPS[randi() % POWERUPS.size()], pos + Vector3.UP)
			last_powerup_time = MyTime.time
	# geld [B]
	var center := pos + Vector3.UP
	if MyTime.time > next_silver_time:
		spawn_silver(center, 1)
		next_silver_time = MyTime.time + 60.0 / maxf(PlayerStats.get_stat("SilverIncreaseMultiplier"), 0.01)
	var g := 1
	if inv and inv.item_inventory.has_item("GoldenGlove"):
		g += inv.item_inventory.items["GoldenGlove"].extra_gold()
	if active_powerups.has("Stonks"):
		g = int(XpUtility.round_half_even(2.0 * PlayerStats.get_stat("PowerupBoostMultiplier") * g))
		PFX.gold_burst(pos)                  # GoldBurst op de plek van de vijand [B]
	spawn_gold(center, g)
	_check_chest_spawn(pos, flags)
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]


## EffectManager.CheckChestSpawn [B] doc 3 §5.2.
func _check_chest_spawn(pos: Vector3, flags: int) -> void:
	if (flags & 0x36) != 0:
		if not Run.final_boss_stage:
			spawn_open_chest(pos + Vector3.UP, "Normal")
		return
	if (flags & 1) and (flags & 8) == 0 and Run.stage_index == 0 and not first_elite_done:
		first_elite_done = true
		spawn_open_chest(pos + Vector3.UP, "Normal")
		return
	var f := lerpf(0.0, 2.0, clampf((MyTime.time - last_chest_roll_time) / 420.0, 0.0, 1.0))
	var chance := PlayerStats.get_stat("PowerupChance") * 0.0005 * f * (2.0 if flags & 1 else 1.0)
	if randf() < chance:
		last_chest_roll_time = MyTime.time
		spawn_open_chest(pos + Vector3.UP, "Normal")


# ------------------------------------------------------------------ XP
func _ground(pos: Vector3) -> Vector3:
	# RayToGround [B]: straal omlaag op de grond. [A] eerst de snelle hoogte van de map; de straal start 5 m hoger,
	# want een vijandpositie kan net onder het oppervlak liggen (dan mist een straal van binnenuit de grond).
	var map: Node = Run.stage.map if Run.stage else null
	if map and map.has_method("ground_height"):
		var h: float = map.ground_height(pos.x, pos.z)
		if not is_nan(h):
			return Vector3(pos.x, h, pos.z)
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 5.0, pos + Vector3.DOWN * 9999.0, GROUND_MASK)
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		return hit["position"]
	return pos


## SpawnPickup(Xp) [B]: grond + 2 omhoog + horizontale verschuiving normalize(insideUnitSphere).xz.
func spawn_xp(pos: Vector3, value: float, delay := 0.0, random_offset := true) -> Orb:
	if Run.challenge == "no_xp":
		return null
	var p := _ground(pos) + Vector3.UP * 2.0
	if random_offset:
		var n := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1))
		while n.length_squared() > 1.0 or n.length_squared() < 1e-6:
			n = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1))
		n = n.normalized()
		p += Vector3(n.x, 0, n.z)
	var r2 := stack_radius * stack_radius
	if legacy:
		for o in orbs:
			if not o.following and o.pos.distance_squared_to(p) <= r2:
				o.value += value
				_retier(o)
				_touch(o)
				return o
	else:
		# de oudste niet-volgende orb binnen stackRadius (zelfde keuze als de lus hierboven)
		var m := _grid_oldest_within(p, stack_radius, r2)
		if m:
			m.value += value
			_retier(m)
			_touch(m)
			return m
	if orbs.size() >= MAX_XP:
		var head: Orb = _orbs_pop_front()
		var s: Orb = orbs[0]
		s.value += head.value
		_retier(s)
		_touch(s)                                # maat kan veranderen
		if s.value >= COMBINE_THRESHOLD:
			_orbs_pop_front()
			_orbs_append(s)
	var o := Orb.new()
	o.pos = p
	o.value = value
	o.ready_at = MyTime.time + delay
	o.born = MyTime.time
	_retier(o)
	o.ctier = o.tier
	_orbs_append(o)
	if Events.meter_probe.has_connections():
		Events.meter_probe.emit("fx", {"name": "XpPickup", "pos": p})      # meter.gd log_fx (eigen tekenwerk, geen UnityFx)
	return o


func _retier(o: Orb) -> void:
	o.tier = 0 if o.value < 10 else (1 if o.value < 50 else 2)


# ------------------------------------------------------------------ orbs bijhouden (lijst, volgen, raster, tekenen)
## Achteraan erbij (een nieuwe orb, of de orb die bij COMBINE_THRESHOLD achteraan gaat): nieuw volgnummer.
func _orbs_append(o: Orb) -> void:
	o.seq = _seq
	_seq += 1
	orbs.append(o)
	_seqs.append(o.seq)
	if o.following:
		_following.append(o)                    # grootste volgnummer: achteraan
		_fseqs.append(o.seq)
	else:
		_grid_add(o)


## De oudste eraf. Een orb die daarna niet meer in orbs staat, gaat ook uit _following en _grid (tenzij hij meteen weer
## achteraan komt: _orbs_append doet dat dan).
func _orbs_pop_front() -> Orb:
	var o: Orb = orbs.pop_front()
	_seqs.remove_at(0)
	_slot_drop(0)
	_forget(o)
	return o


func _orbs_remove_at(i: int) -> void:
	var o: Orb = orbs[i]
	orbs.remove_at(i)
	_seqs.remove_at(i)
	_slot_drop(i)
	_forget(o)


## Orb i is weg: de getekende plekken erachter schuiven één op (zoals de oude code ze het volgende beeld zou
## overschrijven: daar staat dan de orb die erachter stond); de vrijgekomen laatste plek krijgt weer wat er bij het
## laatste tekenen stond (_stale), zoals een plek voorbij het zichtbare aantal in de oude code. Eén kopieeractie in plaats
## van een schrijfactie per orb.
func _slot_drop(i: int) -> void:
	if legacy or i >= _drawn:
		return
	var d := _drawn
	_buf = (_buf.slice(0, i * STRIDE) + _buf.slice((i + 1) * STRIDE, d * STRIDE)
			+ _stale.slice((d - 1) * STRIDE, d * STRIDE) + _buf.slice(d * STRIDE))
	_slot_frame = _slot_frame.slice(0, i) + _slot_frame.slice(i + 1, d) + _slot_frame.slice(d - 1)
	_slot_next = _slot_next.slice(0, i) + _slot_next.slice(i + 1, d) + _slot_next.slice(d - 1)
	_drawn = d - 1
	_buf_dirty = true


func _forget(o: Orb) -> void:
	if o.following:
		_follow_drop(o)
	else:
		_grid_del(o)


func _follow_drop(o: Orb) -> void:
	var k := _fseqs.bsearch(o.seq)
	if k < _following.size() and _following[k] == o:
		_following.remove_at(k)
		_fseqs.remove_at(k)


func _touch(o: Orb) -> void:
	if not o.touched:
		o.touched = true
		_touched.append(o)


static func _cell_of(x: float, z: float) -> Vector2i:
	return Vector2i(floori(x / ORB_CELL), floori(z / ORB_CELL))


func _grid_add(o: Orb) -> void:
	o.cell = _cell_of(o.pos.x, o.pos.z)
	var a: Variant = _grid.get(o.cell)
	if a == null:
		a = []
		_grid[o.cell] = a
	(a as Array).append(o)
	_nf += 1


func _grid_del(o: Orb) -> void:
	var a: Variant = _grid.get(o.cell)
	if a == null:
		return
	var k := (a as Array).find(o)
	if k < 0:
		return
	(a as Array).remove_at(k)
	_nf -= 1
	if (a as Array).is_empty():
		_grid.erase(o.cell)


## De cellen die alles binnen r van p bevatten (in x en z); een orb daarbuiten ligt verder dan r + GRID_EPS. Zijn het er
## meer dan er gevulde cellen zijn, dan gewoon alle gevulde cellen.
func _grid_cells(p: Vector3, r: float) -> Array:
	var x0 := floori((p.x - r - GRID_EPS) / ORB_CELL)
	var x1 := floori((p.x + r + GRID_EPS) / ORB_CELL)
	var z0 := floori((p.z - r - GRID_EPS) / ORB_CELL)
	var z1 := floori((p.z + r + GRID_EPS) / ORB_CELL)
	var out: Array = []
	if (x1 - x0 + 1) * (z1 - z0 + 1) > _grid.size():
		for c in _grid:
			out.append(_grid[c])
		return out
	for cx in range(x0, x1 + 1):
		for cz in range(z0, z1 + 1):
			var a: Variant = _grid.get(Vector2i(cx, cz))
			if a != null:
				out.append(a)
	return out


## spawn_xp: de oudste niet-volgende orb met afstand^2 <= r2 tot p (dezelfde vergelijking als de oude lus).
func _grid_oldest_within(p: Vector3, r: float, r2: float) -> Orb:
	if _nf == 0:
		return null
	var best: Orb = null
	for a in _grid_cells(p, r):
		for o: Orb in a:
			if o.pos.distance_squared_to(p) <= r2 and (best == null or o.seq < best.seq):
				best = o
	return best


## Magneet (pickup, Magnet shrine, bazen): alle XP vliegt naar je toe [B] PickupAllXp.
func pickup_all_xp() -> void:
	for o in orbs:
		_start_follow(o)
	_absorb_now()


## Sucky Magnet: alle XP binnen straal [B].
func pull_xp(center: Vector3, radius: float) -> void:
	var r2 := radius * radius
	for o in orbs:
		if o.pos.distance_squared_to(center) <= r2:
			_start_follow(o)
	_absorb_now()


func _start_follow(o: Orb) -> void:
	if o.following or o.absorb:
		return
	var a := 0
	if Run.inventory:
		a = Run.inventory.item_inventory.get_amount("ShatteredWisdom")
	# LOW_END (H2): al genoeg orbs onderweg (en geen Shattered Knowledge, die schade doet langs het pad): meteen opzuigen
	if a == 0 and Run.inventory and _cap() > 0 and _following.size() >= _cap():
		o.absorb = true
		_absorb.append(o)
		return
	var listed := _grid_del_listed(o)
	o.following = true
	o.speed = -20.0 * (3.0 * a + 1.0) if a > 0 else -20.0
	o.shatter = a > 0
	if o.shatter:
		_any_shatter = true
	if listed:
		# in _following op zijn plek (volgnummer): zelfde volgorde als in orbs
		var k := _fseqs.bsearch(o.seq)
		_following.insert(k, o)
		_fseqs.insert(k, o.seq)


## Het plafond voor vliegende orbs: 0 op de pc, op LOW_END LOW_END_FOLLOW_MAX (of Quality.LOW_END orb_follow_max).
func _cap() -> int:
	if _follow_cap < 0:
		_follow_cap = int(QUALITY.value("orb_follow_max", LOW_END_FOLLOW_MAX)) if QUALITY.low_end() else 0
	return _follow_cap


## De orbs uit _absorb zijn in dezelfde ronde als _start_follow aangewezen: hun XP gaat nu naar de speler (een bedrag per
## beeld, zoals queue_xp altijd doet) en ze verdwijnen zonder oppak-effect. Pas na de lus die ze aanwees, want de lus loopt
## soms over orbs zelf.
func _absorb_now() -> void:
	if _absorb.is_empty():
		return
	var lst := _absorb
	_absorb = []
	for o: Orb in lst:
		o.absorb = false
		var k := _seqs.bsearch(o.seq)
		if k < orbs.size() and orbs[k] == o:
			if Run.inventory:
				Run.inventory.queue_xp(o.value)
			_orbs_remove_at(k)


## Uit _grid als hij daar stond; waar = de orb staat (nog) in orbs.
func _grid_del_listed(o: Orb) -> bool:
	var k := _seqs.bsearch(o.seq)
	var listed: bool = k < orbs.size() and orbs[k] == o
	if listed:
		_grid_del(o)
	return listed


func xp_count() -> int:
	return orbs.size()


func xp_total() -> float:
	var t := 0.0
	for o in orbs:
		t += o.value
	return t


# ------------------------------------------------------------------ geld
## SpawnMoney [B]: Exchange in munten van 20/5/1; max 30 munten; wat niet past gaat bij de laatste munt of direct.
func spawn_gold(pos: Vector3, amount: int) -> void:
	var last: Flyer = null
	for c in MoneyUtility.exchange(amount):
		if _coin_count(false) >= MAX_COINS:
			if last:
				last.value += c
			elif Run.inventory:
				Run.inventory.change_gold(c)
			continue
		last = _spawn_flyer(pos, c, false)


func spawn_silver(pos: Vector3, n: int) -> void:
	for i in n:
		if _coin_count(true) < MAX_COINS:
			_spawn_flyer(pos, 1, true)


func _coin_count(silver: bool) -> int:
	return _n_silver if silver else _n_gold


## coins is veranderd op een manier die de tellers niet volgden (een munt die al weg was): opnieuw tellen.
func _recount_coins() -> void:
	_n_gold = 0
	_n_silver = 0
	for c in coins:
		if is_instance_valid(c):
			if c.silver:
				_n_silver += 1
			else:
				_n_gold += 1


func _spawn_flyer(pos: Vector3, value: float, silver: bool) -> Flyer:
	var f := Flyer.new()
	f.value = value
	f.silver = silver
	var r := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)).limit_length(1.0)
	f.rnd_dir = (r + Vector3.UP).normalized()
	# MoneyFlying.RefreshVisuals [B]: kleur van het tier (startColor) en transform-schaal; zilver: de kleur en
	# startSize 1,5 van SilverFlying zelf (geen code die ze verandert)
	f.color = SILVER_COLOR if silver else (GOLD_COLOR_BIG if value >= 20 else GOLD_COLOR)
	f.size = 1.5 if silver else (0.4 if value < 5 else (0.8 if value < 20 else 1.0))
	f.born = MyTime.time
	if Events.meter_probe.has_connections():
		Events.meter_probe.emit("fx", {"name": COIN_SILVER if silver else COIN_GOLD, "pos": pos})   # meter.gd log_fx
	f.last = pos
	f.pos = pos
	coins.append(f)
	if silver:
		_n_silver += 1
	else:
		_n_gold += 1
	return f


# ------------------------------------------------------------------ powerups, Borgar, open kisten
class Thing:
	extends Node3D
	var kind := ""          # "orb", "powerup", "borgar", "chest"
	var sub := ""
	var fx: Node3D = null   # UnityFx (PickupOrb, GenericPowerup)
	var last := Vector3.ZERO
	var value := 0.0
	var ready_at := 0.0
	var until := INF
	var following := false
	var speed := -20.0
	var vy := 0.0
	var anim: AnimationPlayer = null   # open kist: Animator_ChestFreeOpened


## PickupOrb [B] (EffectManager.SpawnPickupOrb, PickupOrb.Set): een bol met impuls 15 langs normalize(omhoog + 0,2 x
## XZ(insideUnitSphere)), zwaartekracht, alleen botsing met de grond. Bij de eerste botsing: OrbExplosion (geluid
## PickupOrbHit) en SpawnPickup(soort, plek, 1, willekeurige verschuiving, 0,2 s). Na 10 s zonder botsing weg, geen
## power-up. Beeld: deeltjes + spoor in de soortkleur, geluid PickupOrbSpawn (powerup_fx.gd).
func spawn_powerup_orb(type: String, pos: Vector3) -> void:
	var t := Thing.new()
	t.kind = "orb"
	t.sub = type
	add_child(t)
	t.global_position = pos
	others.append(t)
	t.fx = PFX.attach_orb(type, t)
	var r := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)).limit_length(1.0)
	var v := (Vector3.UP + 0.2 * Vector3(r.x, 0, r.z)).normalized() * 15.0
	t.set_meta("vel", v)
	t.until = MyTime.time + 10.0


## PickupManager.SpawnPickup voor een power-up [B]: RayToGround + hoverHeight (2 m omhoog), met willekeurige verschuiving
## XZ(normalize(insideUnitSphere)) (0-1 m opzij); klaar om op te pakken na `delay` s. GenericPowerup uit de pool.
func spawn_powerup(type: String, pos: Vector3, random_offset := false, delay := 0.0) -> Node3D:
	var p := _ground(pos) + Vector3.UP * 2.0
	if random_offset:
		var n := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1))
		while n.length_squared() > 1.0 or n.length_squared() < 1e-6:
			n = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1))
		n = n.normalized()
		p += Vector3(n.x, 0, n.z)
	var t := Thing.new()
	t.kind = "powerup"
	t.sub = type
	add_child(t)
	t.global_position = p
	others.append(t)
	t.ready_at = MyTime.time + delay
	t.fx = PFX.attach_powerup(type, t)
	if t.fx == null:
		t.add_child(CombatFx.sprite(Color(1, 1, 1), 2.25, POWERUP_TEX.get(type, CombatFx.TEX_SOFT), false))
	return t


func spawn_borgar(pos: Vector3, heal: float) -> void:
	var n := 0
	for o in others:
		if is_instance_valid(o) and o.kind == "borgar":
			n += 1
	if n >= MAX_BORGARS:
		return
	var t := _thing("borgar", "", _ground(pos) + Vector3.UP * 1.0, "res://assets/mb/textures/Borgar @119.png", 1.4)
	t.value = heal
	t.until = MyTime.time + 30.0


## OpenChest [B]: gratis, wacht 0,6 s, oppakken door er tegenaan te lopen; opent het kistscherm
## (ChestTypeToEncounter(chestType): openChestNormal heeft chestType Normal -> ChestNormal).
## Beloning van baas, Challenge-altaar en vijand: allemaal deze prefab (EffectManager.CheckChestSpawn / SpawnChest) [B]:
## op RayToGround(pos) (whatIsGround = Ground|Object: ook boven op een rots of stam), draaiing LookRotation(XZ(speler -
## plek)), daarna staat hij stil. Beeld zoals de prefab: de Animator (Animator_ChestFreeOpened) speelt meteen
## IdleFreeChestIntro (deksel open, groeit van 0,07 naar 1) en gaat over in de lus IdleFreeChest; de stralen
## RayLegendary (2) + RayMoving (3) hangen aan het Root-bot (UnityFx); geluid OpenChestSpawn en de lus LevelupAmbience.
## Eerder stond hier de vaste mesh van de prefab (een dichte kist), met een gloeibol en een eigen draai.
func spawn_open_chest(pos: Vector3, chest_type: String) -> void:
	var t := Thing.new()
	t.kind = "chest"
	t.sub = chest_type
	t.ready_at = MyTime.time + 0.6
	var model: Node3D = Behaviours.instance(OPEN_CHEST_REF)
	if model:
		for c in model.find_children("*", "CollisionObject3D", true, false):
			c.queue_free()
		_open_chest_rig(t, model)
		t.add_child(model)
	else:
		t.add_child(CombatFx.sprite(Color(1, 0.8, 0.3), 2.0))
		t.add_child(CombatFx.sprite(Color(1, 0.85, 0.4, 0.6), 4.0))
	add_child(t)
	var g := _ray_to_ground(pos)
	var p := _player()
	var to_p := Vector3(p.global_position.x - g.x, 0.0, p.global_position.z - g.z) if p else Vector3.ZERO
	t.global_transform = Transform3D(Basis(UM.u2g_quat(UM.u_look_rotation(UM.g2u_vec(to_p)))), g)
	others.append(t)
	if t.anim:
		t.anim.play(OPEN_CHEST_INTRO)                 # Animator: standaard-state, vanaf het eerste beeld
		t.anim.advance(0.0)
	if model:
		var at := model.get_node_or_null("OpenChestRig/OpenChest/Skeleton3D/%s/%s" % [OPEN_CHEST_RAYS, OPEN_CHEST_RAYS]) as Node3D
		if at:
			# de rig staat op schaal 100 (fbx in cm): het effect krijgt alleen de schaal van het bot (intro 0,07 -> 1)
			var holder := Node3D.new()
			holder.name = "RaysFx"
			holder.scale = Vector3.ONE * 0.01
			at.add_child(holder)
			t.fx = UnityFx.attach(OPEN_CHEST_REF + "|" + OPEN_CHEST_RAYS, holder)
		PREFAB_AUDIO.on_play(OPEN_CHEST_REF, model)    # AudioSource playOnAwake: OpenChestSpawn, LevelupAmbience [B]


## RaycastUtility.RayToGround(pos, 9999) [B]: straal omlaag op whatIsGround (4352 = Ground|Object), dus ook op een rots
## of stam. De aanroepers geven de plek van de vijand + 1 m; het origineel begint bij het hoofd + 2 m, hier pos + 2 m [A].
## Triggers (Area3D) tellen niet mee [A]. Mis: de hoogte van de tegels.
func _ray_to_ground(pos: Vector3) -> Vector3:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 2.0, pos + Vector3.DOWN * 9999.0, GROUND_MASK)
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		return hit["position"]
	return _ground(pos)


## De geanimeerde kist van de prefab (SkinnedMeshRenderer Cube op Armature/Root/Lid) uit OpenChest.fbx in plaats van de
## vaste mesh (die staat in de rustpose: dicht). Clips met de Euler-botten goed gedraaid (clip_euler.gd), één keer per
## spel; de AnimationPlayer loopt mee met MyTime (handmatig, _animate_open_chest), dus stil tijdens pauze en kistscherm.
func _open_chest_rig(t: Thing, model: Node3D) -> void:
	if _open_chest_scene == null and ResourceLoader.exists(OPEN_CHEST_FBX):
		_open_chest_scene = load(OPEN_CHEST_FBX) as PackedScene
	if _open_chest_scene == null:
		return
	var rig := _open_chest_scene.instantiate() as Node3D
	rig.name = "OpenChestRig"
	rig.scale = Vector3.ONE * 100.0                     # fbx in cm
	var inner := rig.get_node_or_null("OpenChest") as Node3D
	if inner:
		inner.transform = Transform3D.IDENTITY          # stond op de plek van de prefab in de Unity-scène
	var icon := rig.get_node_or_null("OpenChest/MinimapIcon")
	if icon:
		icon.free()                                     # het minimap-icoon van de prefab blijft (laag 20)
	var mi := rig.get_node_or_null("OpenChest/Skeleton3D/Cube") as MeshInstance3D
	if mi and ResourceLoader.exists(OPEN_CHEST_MAT):
		mi.material_override = load(OPEN_CHEST_MAT)
	var ap := rig.get_node_or_null("AnimationPlayer") as AnimationPlayer
	if ap:
		var libs := ap.get_animation_library_list()
		var lib_name: StringName = libs[0] if not libs.is_empty() else &""
		if _open_chest_lib == null and not libs.is_empty():
			var lib := ap.get_animation_library(lib_name).duplicate(true) as AnimationLibrary
			ap.remove_animation_library(lib_name)
			ap.add_animation_library(lib_name, lib)
			CLIP_EULER.fix_controller(ap, OPEN_CHEST_CONTROLLER)
			for a in [OPEN_CHEST_INTRO, OPEN_CHEST_IDLE]:
				if ap.has_animation(a):
					ap.get_animation(a).length = OPEN_CHEST_CLIP_LEN
					ap.get_animation(a).loop_mode = Animation.LOOP_LINEAR if a == OPEN_CHEST_IDLE else Animation.LOOP_NONE
			_open_chest_lib = lib
		elif _open_chest_lib != null:
			ap.remove_animation_library(lib_name)
			ap.add_animation_library(lib_name, _open_chest_lib)
		ap.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		if ap.has_animation(OPEN_CHEST_INTRO):
			t.anim = ap                                 # start in spawn_open_chest, als hij in de boom staat
	var closed := model.get_node_or_null("Cube") as Node3D
	if closed:
		closed.visible = false
	model.add_child(rig)


## Animator_ChestFreeOpened [B]: IdleFreeChestIntro, na exit time 0,625 in 0,25 s (vaste duur) naar IdleFreeChest (lus).
func _animate_open_chest(t: Thing, dt: float) -> void:
	var ap := t.anim
	if not is_instance_valid(ap):
		t.anim = null
		return
	ap.advance(dt)
	if ap.current_animation == OPEN_CHEST_INTRO and ap.current_animation_position >= OPEN_CHEST_EXIT * OPEN_CHEST_CLIP_LEN - 1e-5:
		ap.play(OPEN_CHEST_IDLE, OPEN_CHEST_BLEND)
		ap.advance(0.0)


func _thing(kind: String, sub: String, pos: Vector3, tex: String, size: float) -> Thing:
	var t := Thing.new()
	t.kind = kind
	t.sub = sub
	t.add_child(CombatFx.sprite(Color(1, 1, 1), size, tex, false))
	add_child(t)
	t.global_position = pos
	others.append(t)
	return t


## numPowerupsOnMap: telt bij de bol al mee (SpawnPickupOrb) [B].
func _count_powerups() -> int:
	var n := 0
	for o in others:
		if is_instance_valid(o) and (o.kind == "powerup" or o.kind == "orb"):
			n += 1
	return n


## Powerups oppakken [B] doc 3 §3.3; Pickup.ApplyPickup + PickupManager.PickupTriggered: ScoreUi (niet bij Health),
## A_PickupTriggered (EffectManager.OnPickup = het soorteffect, PlayerStatusEffects, PlayerHealth.OnPickup, GoldFilterUI),
## dan EffectManager.PickupEffect. m = PowerupBoostMultiplier. Opnieuw oppakken begint de duur opnieuw (stapelt niet).
func apply_powerup(type: String, at := Vector3.INF) -> void:
	var m := PlayerStats.get_stat("PowerupBoostMultiplier")
	var p: Node = Run.stage.player if Run.stage else null
	var pos: Vector3 = at if at != Vector3.INF else Combat.player_center()
	if type != "Health":
		# ScoreUi.AddScore(Loc(TYPE_DESC), Loc(TYPE_NAME)) voor Nuke t/m Magnet [B]
		var key := type.to_upper()
		SCORE_UI.add_score(Data.text("Game_ScoreUi/%s_DESC" % key, ""), Data.text("Game_ScoreUi/%s_NAME" % key, type))
	match type:
		"Health":
			if p and "health" in p and p.health:
				p.health.heal(float(int(m * float(p.health.get("max_hp")) * 0.33)), false)
		"Haste":
			_timed("Haste", [{"stat": "MoveSpeedMultiplier", "modifyType": "Multiplication", "modification": 1.75 * m}], 20.0 * m)
		"Rage":
			_timed("Rage", [{"stat": "DamageMultiplier", "modifyType": "Multiplication", "modification": 1.5 * m},
				{"stat": "AttackSpeed", "modifyType": "Multiplication", "modification": 2.0 * m}], 15.0 * m)
		"Shield":
			_timed("Shield", [{"stat": "DamageReductionMultiplier", "modifyType": "Flat", "modification": 1.0}], 15.0 * m)
		"Stonks":
			_timed("Stonks", [], 15.0 * m)
		"Time":
			# StatusEffect TimeFreeze 12 m s [B]: vijanden staan stil en de speler krijgt geen schade
			# (PlayerHealth.CheckStopDamage); hetzelfde als Za Warudo (player_health.statuses)
			_timed("Time", [], 12.0 * m)
			if p and "health" in p and p.health and p.health.has_method("add_status"):
				p.health.add_status("TimeFreeze", 12.0 * m)
			else:
				Combat.extra("time_freeze", [12.0 * m])
		"Nuke":
			PFX.NukeFx.start(pos, m, Run.stage if Run.stage else self)
		"Magnet":
			pickup_all_xp()
	PFX.on_pickup(type, pos, p as Node3D)
	powerup_picked.emit(type, pos)
	PFX.pickup_effect(p as Node3D)


func _timed(type: String, mods: Array, duration: float) -> void:
	var is_new := not active_powerups.has(type)
	active_powerups[type] = MyTime.time + duration
	PlayerStats.set_source("powerup:" + type, mods)
	status_effect_added.emit(type, is_new)


## EffectManager.OnHeal [B]: elke genezing (niet het schild) geeft "+n" in groen (0, 1, 0) 1 m boven de speler.
func _on_player_healed(amount: float) -> void:
	var p := _player()
	if p == null or int(amount) <= 0:
		return
	Events.popup_text.emit("+%d" % int(amount), p.global_position + Vector3.UP, Color(0, 1, 0))


# ------------------------------------------------------------------ lus
func _player() -> Node3D:
	var p: Node = Run.stage.player if Run.stage else null
	return p as Node3D


## Pickup.FixedUpdate [B] (vóór de natuurkundestap, Events.tick): volgt de orb en is hij dichter dan 0,5 m (1 m boven
## snelheid 50) bij de speler, dan ApplyPickup: XP, de Xp-klank en EffectManager.PickupEffect. Eerder keek de namaak elk
## beeld (60 Hz): de XP kwam 2-3 beelden vroeger binnen dan in het origineel (Xp2 3,400 tegen 3,433 s) [M] fx_oppakken.
func _fixed_pickup() -> void:
	if MyTime.paused or _player() == null:
		return
	var pc := Combat.player_center()
	if legacy:
		var i := 0
		while i < orbs.size():
			var o: Orb = orbs[i]
			if o.following and o.pos.distance_squared_to(pc) < (0.25 if o.speed <= 50.0 else 1.0):
				if Run.inventory:
					Run.inventory.queue_xp(o.value)
				PFX.pickup_effect(_player())          # Pickup.ApplyPickup -> EffectManager.PickupEffect [B]
				_orbs_remove_at(i)
				continue
			i += 1
		return
	# alleen de volgende orbs, oudste eerst (zelfde volgorde als hierboven)
	var pk := PERF_LOG.sys_in(PERF_LOG.S_XP) if PERF_LOG.sys_on else -9   # [perf sys] oppakken
	var j := 0
	while j < _following.size():
		var o: Orb = _following[j]
		if o.pos.distance_squared_to(pc) < (0.25 if o.speed <= 50.0 else 1.0):
			if Run.inventory:
				Run.inventory.queue_xp(o.value)
			PFX.pickup_effect(_player())          # Pickup.ApplyPickup -> EffectManager.PickupEffect [B]
			var k := _seqs.bsearch(o.seq)
			if k < orbs.size() and orbs[k] == o:
				_orbs_remove_at(k)                # haalt hem ook uit _following
			else:
				_follow_drop(o)
			continue
		j += 1
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]


## Pickup.OnTriggerStay [B]: na de natuurkundestap (process_physics_priority 100: na de speler) gaat een orb binnen het
## oppak-bereik de speler volgen.
func _physics_process(_d: float) -> void:
	if MyTime.paused or _player() == null:
		return
	# DetectPickups (bol, straal PickupRange, op het midden van de capsule) raakt de bol van de orb (straal 0,5 x de
	# maat van de orb: 1 / 1,25 / 1,5, XpVisuals) [B] data/_hierarchy Player.json en XpPickup.json
	var pc := Combat.player_center()
	var pr := PlayerStats.get_stat("PickupRange")
	if legacy:
		for o: Orb in orbs:
			var range_r: float = pr + 0.5 * float(XP_SCALES[o.tier])
			if not o.following and MyTime.time >= o.ready_at and o.pos.distance_squared_to(pc) < range_r * range_r:
				_start_follow(o)
		_absorb_now()
		return
	if _nf == 0:
		return
	var pk := PERF_LOG.sys_in(PERF_LOG.S_XP) if PERF_LOG.sys_on else -9   # [perf sys] volgen
	# alleen de cellen rond de speler (bereik hoogstens pr + 0,5 x 1,5); de volgorde van _start_follow maakt niet uit
	var hits: Array = []
	for a in _grid_cells(pc, pr + 0.5 * float(XP_SCALES[XP_SCALES.size() - 1])):
		for o: Orb in a:
			var range_r: float = pr + 0.5 * float(XP_SCALES[o.tier])
			if MyTime.time >= o.ready_at and o.pos.distance_squared_to(pc) < range_r * range_r:
				hits.append(o)
	for o: Orb in hits:
		_start_follow(o)
	_absorb_now()
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]


func _process(_d: float) -> void:
	if MyTime.paused:
		return
	var pk := PERF_LOG.sys_in(PERF_LOG.S_XP) if PERF_LOG.sys_on else -9   # [perf sys] bewegen en tekenen
	var dt := MyTime.delta
	var p := _player()
	if MyTime.time >= _next_slow:
		_next_slow = MyTime.time + 10.0
		stack_radius = lerpf(0.5, 8.0, clampf(MyTime.stage_timer / 900.0, 0.0, 1.0))
	var swarm := MyTime.final_swarm_running and MyTime.final_swarm_timer > 10.0
	var target_speed := 150.0 if swarm else 50.0
	var k := 4.0 if swarm else 2.5
	if p:
		var pc := Combat.player_center()
		# Pickup.Update [B]: alleen bewegen; beginnen met volgen (OnTriggerStay) en oppakken (FixedUpdate) gaan per
		# natuurkundestap, zie _fixed_pickup en _physics_process
		if legacy or _any_shatter:
			for o: Orb in orbs:
				if o.following:
					o.pos += (pc - o.pos).normalized() * dt * o.speed
					if o.speed < target_speed - 1.0:
						o.speed += (target_speed - o.speed) * clampf(k * dt, 0.0, 1.0)
					if o.shatter:
						_shatter(o)
		else:
			for o: Orb in _following:            # zonder _shatter maakt de volgorde niet uit
				o.pos += (pc - o.pos).normalized() * dt * o.speed
				if o.speed < target_speed - 1.0:
					o.speed += (target_speed - o.speed) * clampf(k * dt, 0.0, 1.0)
		_update_coins(pc, dt, target_speed, swarm)
		_update_things(pc, dt)
	_draw_orbs()
	_draw_coins()
	_expire_powerups()
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]


## U-beeld (24-10): de plek van een munt staat in Flyer.pos (was: global_position van de Node3D, 3 lezingen en een schrijfactie
## per munt per beeld). Dezelfde getallen: de Node3D stond onder de stage zonder draaiing of schaal, dus global_position was
## gelijk aan de opgeslagen Vector3. De dichtstbijzijnde-punt-vraag (Geometry3D) alleen als de munt dichtbij genoeg komt:
## elk punt van het lijnstuk ligt hoogstens de halve staplengte van het midden, dus verder dan bereik + halve stap + 0,05 m
## van de speler kan nooit raak zijn.
func _update_coins(pc: Vector3, dt: float, target_speed: float, swarm: bool) -> void:
	var rnd_dt := -1.0
	var i := 0
	while i < coins.size():
		var f: Flyer = coins[i]
		if not is_instance_valid(f):
			coins.remove_at(i)
			_recount_coins()
			continue
		var from := f.pos
		f.last = from
		var pos := from + (pc - from).normalized() * dt * f.speed
		var ts := 50.0 if f.silver else target_speed
		var rate := 2.0 if f.silver or not swarm else 4.0
		if f.speed < ts - (1.0 if f.silver else 0.0):
			f.speed += (ts - f.speed) * clampf(rate * dt, 0.0, 1.0)
		if f.rnd_t < 1.0:
			if rnd_dt < 0.0:
				rnd_dt = get_process_delta_time()
			f.rnd_t += rnd_dt
			var oc := sqrt(maxf(0.0, 1.0 - pow(f.rnd_t - 1.0, 2.0)))
			pos += f.rnd_dir * dt * 40.0 * (1.0 - oc)
		f.pos = pos
		var got := false
		if f.silver:
			got = pos.distance_squared_to(pc) < 0.5
		else:
			var reach := 2.0 if swarm else 0.25
			var lim := reach + from.distance_to(pos) * 0.5 + 0.05
			if ((from + pos) * 0.5).distance_squared_to(pc) <= lim * lim:
				got = Geometry3D.get_closest_point_to_segment(pc, from, pos).distance_to(pc) <= reach
		if got:
			if Run.inventory:
				if f.silver:
					Run.inventory.add_silver(int(f.value))
				else:
					Run.inventory.change_gold(f.value)
			if f.silver:
				# zilver is een Pickup (EPickup.Silver): ApplyPickup -> EffectManager.PickupEffect [B]; het vliegende goud
				# niet (geen PickupEffect bij de gold-klank) [M] fx_oppakken
				PFX.pickup_effect(_player())
			coins.remove_at(i)
			if f.silver:
				_n_silver -= 1
			else:
				_n_gold -= 1
			continue
		i += 1


func _update_things(pc: Vector3, dt: float) -> void:
	if others.is_empty():
		return                                   # U-beeld: geen camera-opvraag als er niets is
	var cam := get_viewport().get_camera_3d()
	var i := 0
	while i < others.size():
		var t: Thing = others[i]
		if not is_instance_valid(t):
			others.remove_at(i)
			continue
		if MyTime.time >= t.until:
			_free_thing(t)
			others.remove_at(i)
			continue
		if t.kind == "orb":
			var v: Vector3 = t.get_meta("vel")
			v.y -= 19.62 * dt
			t.set_meta("vel", v)
			var np := t.global_position + v * dt
			var g := _ground(np)
			if v.y < 0.0 and np.y <= g.y + ORB_RADIUS:
				# OnCollisionEnter: OrbExplosion aan, SpawnPickup(soort, plek, 1, true, 0,2) [B]
				var hit := Vector3(np.x, g.y + ORB_RADIUS, np.z)
				UnityFx.spawn(PFX.FX_ORB_HIT, Transform3D(Basis(), hit), null, {"scale": 2.0})
				spawn_powerup(t.sub, hit, true, 0.2)
				_free_thing(t)
				others.remove_at(i)
				continue
			t.global_position = np
			i += 1
			continue
		if t.kind == "powerup" and t.fx:
			PFX.face_camera(t.fx, cam)          # LookAtCamera op Renderer [B]
		elif t.anim:
			_animate_open_chest(t, dt)          # ook in de eerste 0,6 s (Animator loopt vanaf Awake)
		var d2 := t.global_position.distance_squared_to(pc)
		if MyTime.time < t.ready_at:
			i += 1
			continue
		match t.kind:
			"powerup":
				if not t.following and d2 <= 16.0 and d2 < pow(PlayerStats.get_stat("PickupRange") + 0.5, 2.0) and _can_pick(t.sub):
					t.following = true
				if t.following:
					t.last = t.global_position
					t.global_position += (pc - t.global_position).normalized() * dt * t.speed
					if t.speed < 49.0:
						t.speed += (50.0 - t.speed) * clampf(2.5 * dt, 0.0, 1.0)
					# FixedUpdate: afstand^2 < 0,25 [B]; hier over het stuk dat hij dit beeld vloog (geen heen-en-weer)
					if Geometry3D.get_closest_point_to_segment(pc, t.last, t.global_position).distance_squared_to(pc) < 0.25:
						apply_powerup(t.sub, t.global_position)
						Progress.track.on_pickup(t.sub)     # Pickup.A_PickupTriggered (TrackStats.OnPickup) [B]
						_free_thing(t)
						others.remove_at(i)
						continue
			"borgar":
				if d2 < 4.0:
					var p := _player()
					if p and "health" in p and p.health:
						p.health.heal(t.value)
					t.queue_free()
					others.remove_at(i)
					continue
			"chest":
				# Skip Chest Animation [B] OpenChest.OnTriggerStay: OpenChestNoAnimation in plaats van AddEncounter
				var skip_chest := Settings != null and Settings.skip_chest_animation()
				if d2 < 9.0 and Run.inventory and (skip_chest or not Run.inventory.encounters.has_encounter()):
					if skip_chest:
						ChestHandler.open_no_animation()
						Run.inventory.chest_opened.emit()
					else:
						# AddEncounter(ChestTypeToEncounter(chestType)) [B]; zonder kist-gedrag: niets te betalen
						var kind: String = CHEST_ENCOUNTER.get(t.sub, "ChestNormal")
						var h := ChestHandler.new(null, kind, 0)
						Run.inventory.chest_opened.emit()
						Run.inventory.encounters.add(kind, {}, h)
					_free_thing(t)                  # SetActive(false); de stralen terug in de pool
					others.remove_at(i)
					continue
		i += 1


## Een Thing weghalen; zijn effect gaat terug in de pool (SetActive(false)).
func _free_thing(t: Thing) -> void:
	if t.fx and is_instance_valid(t.fx):
		t.fx.release()
	t.fx = null
	t.queue_free()


func _can_pick(type: String) -> bool:
	if type != "Health":
		return true
	var p := _player()
	if p == null or not ("health" in p) or p.health == null:
		return false
	var hp := float(p.health.get("hp"))
	return hp > 0.0 and hp < float(p.health.get("max_hp"))


func _expire_powerups() -> void:
	if active_powerups.is_empty():
		return                                   # U-beeld: geen lijst met sleutels per beeld als er geen power-up loopt
	for k in active_powerups.keys():
		if MyTime.time >= float(active_powerups[k]):
			active_powerups.erase(k)
			PlayerStats.clear_source("powerup:" + k)
			status_effect_removed.emit(k)


## MyPlayer.TeleportEnd -> RemoveAllStatusEffects [B]: een nieuwe stage begint zonder power-ups (de stat-bronnen zijn
## globaal en zouden anders blijven staan).
func _exit_tree() -> void:
	for k in active_powerups.keys():
		PlayerStats.clear_source("powerup:" + k)
	active_powerups.clear()


## Shattered Knowledge [B] XpDamager: elke vijand op het pad krijgt waarde × a × baseDmg (proc 0,5), per vijand elke 0,2 s.
func _shatter(o: Orb) -> void:
	var inv: Node = Run.inventory
	if inv == null:
		return
	var a: int = inv.item_inventory.get_amount("ShatteredWisdom")
	if a <= 0:
		return
	for e in Combat.overlap_direct(o.pos, 0.4):       # XpDamager: eigen SphereCast, geen scan-cache [B]
		if MyTime.time - float(_shatter_cd.get(e, -99.0)) < 0.2:
			continue
		_shatter_cd[e] = MyTime.time
		Combat.damage_other(e, o.value * a * inv.base_damage(), "ShatteredWisdom", 0.5)


## De munten als billboard-deeltjes (MoneyFlying, SilverFlying), zoals de XP-orbs.
func _draw_coins() -> void:
	# U-beeld: zonder munten (en met 0 getekend) niets doen; één lus zonder Dictionary en lijsten per beeld; de zichtbare
	# aantallen alleen zetten als ze veranderen. Dezelfde plekken, kleuren en frames als eerst.
	if coins.is_empty() and _cv_g == 0 and _cv_s == 0:
		return
	var now := MyTime.time
	var ng := 0
	var ns := 0
	var cap_g := _cm_g.instance_count
	var cap_s := _cm_s.instance_count
	for f: Flyer in coins:
		if not is_instance_valid(f):
			continue
		if f.silver:
			if ns < cap_s:
				_cm_s.set_instance_transform(ns, Transform3D(Basis.from_scale(Vector3.ONE * f.size), f.pos))
				_cm_s.set_instance_color(ns, f.color)
				_cm_s.set_instance_custom_data(ns, Color(0.0, 0.0, XP_GEMS.frame_of(int(_sh_s[0]), float(_sh_s[1]), now - f.born), 0.5))
				ns += 1
		elif ng < cap_g:
			_cm_g.set_instance_transform(ng, Transform3D(Basis.from_scale(Vector3.ONE * f.size), f.pos))
			_cm_g.set_instance_color(ng, f.color)
			_cm_g.set_instance_custom_data(ng, Color(0.0, 0.0, XP_GEMS.frame_of(int(_sh_g[0]), float(_sh_g[1]), now - f.born), 0.5))
			ng += 1
	if ng != _cv_g:
		_cv_g = ng
		_cm_g.visible_instance_count = ng
	if ns != _cv_s:
		_cv_s = ns
		_cm_s.visible_instance_count = ns


## Elke orb elk beeld (de oude manier, de maat).
func _draw_orbs_legacy() -> void:
	var mm := _mm.multimesh
	var n := mini(orbs.size(), mm.instance_count)
	mm.visible_instance_count = n
	var now := MyTime.time
	for i in n:
		var o: Orb = orbs[i]
		# billboard (de shader draait hem naar de camera), 1 m x tier-schaal [B]; frame van de lus van 0,5 s
		var xf := Transform3D(Basis.from_scale(Vector3.ONE * XP_SCALES[o.tier]), o.pos)
		var col: Color = ECHO_COLOR if o.echo else XP_COLORS[o.ctier]
		var cd := Color(0.0, 0.0, XP_GEMS.frame_index(now - o.born), 0.5)
		mm.set_instance_transform(i, xf)
		mm.set_instance_color(i, col)
		mm.set_instance_custom_data(i, cd)
		if not draw_log.is_empty():
			_log_xf(i, xf)
			_log_c(i, 12, col)
			_log_c(i, 16, cd)


## Zelfde buffer als _draw_orbs_legacy, maar alleen wat verandert, in _buf: nieuwe plekken helemaal, bewegende orbs
## (volgen) plek en maat, aangeraakte orbs (samensmelten, echo) ook de kleur, en het animatiebeeld pas als de volgende
## grens in zicht is (_slot_next). Opgeschoven plekken deed _slot_drop al. Daarna één keer multimesh_set_buffer.
## De transform is Basis.from_scale(maat) met de plek: alleen de diagonaal en de plek veranderen (de nullen staan er).
func _draw_orbs() -> void:
	if legacy:
		_draw_orbs_legacy()
		return
	var mm := _mm.multimesh
	var n := mini(orbs.size(), mm.instance_count)
	if n != _mm_vis:                           # U-beeld: alleen zetten als het verandert (de eindstand is gelijk)
		_mm_vis = n
		mm.visible_instance_count = n
	var now := MyTime.time
	if now < _last_now:
		_drawn = 0                             # klok terug (komt niet voor): alles opnieuw
	_last_now = now
	var dn := mini(_drawn, n)
	for i in range(dn, n):
		var o: Orb = orbs[i]
		var xf := Transform3D(Basis.from_scale(Vector3.ONE * XP_SCALES[o.tier]), o.pos)
		var col: Color = ECHO_COLOR if o.echo else XP_COLORS[o.ctier]
		var age := now - o.born
		var f := XP_GEMS.frame_index(age)
		var k := i * STRIDE
		_buf[k] = xf.basis.x.x
		_buf[k + 1] = xf.basis.y.x
		_buf[k + 2] = xf.basis.z.x
		_buf[k + 3] = xf.origin.x
		_buf[k + 4] = xf.basis.x.y
		_buf[k + 5] = xf.basis.y.y
		_buf[k + 6] = xf.basis.z.y
		_buf[k + 7] = xf.origin.y
		_buf[k + 8] = xf.basis.x.z
		_buf[k + 9] = xf.basis.y.z
		_buf[k + 10] = xf.basis.z.z
		_buf[k + 11] = xf.origin.z
		_buf[k + 12] = col.r
		_buf[k + 13] = col.g
		_buf[k + 14] = col.b
		_buf[k + 15] = col.a
		_buf[k + 16] = 0.0
		_buf[k + 17] = 0.0
		_buf[k + 18] = f
		_buf[k + 19] = 0.5
		_slot_frame[i] = f
		_slot_next[i] = now + XP_GEMS.frame_left(age) - FRAME_EPS
	var dirty := _buf_dirty or n > dn
	for o: Orb in _following:
		var j := _seqs.bsearch(o.seq)
		if j < dn:
			var sc: Vector3 = Vector3.ONE * XP_SCALES[o.tier]
			var k := j * STRIDE
			_buf[k] = sc.x
			_buf[k + 3] = o.pos.x
			_buf[k + 5] = sc.y
			_buf[k + 7] = o.pos.y
			_buf[k + 10] = sc.z
			_buf[k + 11] = o.pos.z
			dirty = true
	for o: Orb in _touched:
		o.touched = false
		var j := _seqs.bsearch(o.seq)
		if j < dn and orbs[j] == o:
			var sc: Vector3 = Vector3.ONE * XP_SCALES[o.tier]
			var col: Color = ECHO_COLOR if o.echo else XP_COLORS[o.ctier]
			var k := j * STRIDE
			_buf[k] = sc.x
			_buf[k + 3] = o.pos.x
			_buf[k + 5] = sc.y
			_buf[k + 7] = o.pos.y
			_buf[k + 10] = sc.z
			_buf[k + 11] = o.pos.z
			_buf[k + 12] = col.r
			_buf[k + 13] = col.g
			_buf[k + 14] = col.b
			_buf[k + 15] = col.a
			dirty = true
	_touched.clear()
	# U-beeld: frame_index en frame_left delen hun rekenwerk (a en k) en waren twee aanroepen per orb per beeld; hier inline, met
	# dezelfde stappen en dus dezelfde getallen. LOW_END [A]: elke orb hoogstens om het _anim_every-de beeld opnieuw kiezen.
	if _anim_every < 0:
		_anim_every = maxi(1, int(QUALITY.value("orb_anim_every", LOW_END_ANIM_EVERY if QUALITY.low_end() else 1)))
	var step := 1
	var first := 0
	if _anim_every > 1 and get_process_delta_time() > ANIM_SLOW_DT:
		step = _anim_every
		first = _anim_phase % step
		_anim_phase += 1
	for i in range(first, dn, step):
		if now >= _slot_next[i]:
			var o: Orb = orbs[i]
			var a := fposmod(now - o.born, GEM_LOOP) / GEM_LOOP
			var kk := floorf(clampf(a * GEM_FRAMES, 0.0, GEM_FRAMES - 0.001))
			var f := GEM_BASE + kk
			_slot_next[i] = now + maxf(((kk + 1.0) / GEM_FRAMES - a) * GEM_LOOP, 0.0) - FRAME_EPS
			if f != _slot_frame[i]:
				_slot_frame[i] = f
				_buf[i * STRIDE + 18] = f
				dirty = true
	_drawn = n
	_buf_dirty = false
	if dirty:
		RenderingServer.multimesh_set_buffer(mm.get_rid(), _buf)
		_stale = _buf                          # gedeeld (kopie bij de volgende verandering)


## De orb-MultiMesh zoals de GPU hem kreeg (test): legacy = draw_log, anders _buf.
func orb_buffer() -> PackedFloat32Array:
	return draw_log if legacy else _buf


## draw_log (test): de waarden zoals ze naar de MultiMesh gaan, 20 per plek (transform 12, kleur 4, custom 4).
func _log_xf(i: int, xf: Transform3D) -> void:
	var b := i * 20
	if b + 20 > draw_log.size():
		return
	var v := [xf.basis.x.x, xf.basis.y.x, xf.basis.z.x, xf.origin.x, xf.basis.x.y, xf.basis.y.y, xf.basis.z.y, xf.origin.y,
		xf.basis.x.z, xf.basis.y.z, xf.basis.z.z, xf.origin.z]
	for k in 12:
		draw_log[b + k] = v[k]


func _log_c(i: int, off: int, c: Color) -> void:
	var b := i * 20 + off
	if b + 4 > draw_log.size():
		return
	draw_log[b] = c.r
	draw_log[b + 1] = c.g
	draw_log[b + 2] = c.b
	draw_log[b + 3] = c.a
