extends CharacterBody3D
## De speler van Megabonk: MyPlayer + PlayerMovement + PlayerInput + DetectRails + DetectInteractables.
## Bron: doc 6 (§2-§3, §7), code C/_global/PlayerMovement.c, PlayerInput.c, DetectRails.c,
## C/Assets/Scripts/Player/Movement/PlayerMovementValues.c, C/Assets/Scripts/Actors/Player/MyPlayer.c,
## C/Assets/Scripts/Inventory__Items__Pickups/Interactables/DetectInteractables.c.
##
## Natuurkunde: de Unity-Rigidbody (massa 60, NoFriction, zwaartekracht 19,62, 50 Hz) wordt nagebootst:
##   - _v is rb.velocity (direct lezen/zetten), _dv verzamelt AddForce (Δv = F/m·dt) en Impulse (Δv = I/m);
##     beide worden pas bij de natuurkundestap toegepast, zoals PhysX. [A] standaard Unity-gedrag
##   - stap: v = _v + _dv + g·dt (als useGravity), dan move_and_slide (zwevend), dan wordt de snelheid
##     langs elke contactnormaal weggehaald (wrijving 0, stuiteren 0 = NoFriction-materiaal). [A]
##   - daarna OnCollisionEnter / OnCollisionStay met de contacten van deze stap (de uitkomst telt in de
##     volgende tick, zoals in Unity). Een rustcontact wordt gevonden met een testbeweging van 0,01 m
##     omlaag (contact offset 0,01 uit PhysicsManager). [A]
## Richtingen: Unity-hoeken (yaw 0 = +Z, positief = rechtsom) en Godot-vectoren met gespiegelde X (UnityConv).

signal jumped
signal landed(fall_speed: float)
signal grind_toggled(on: bool)
signal slide_started
signal grounded_changed(on: bool)
signal teleported                       # teleport_to / teleport_back_to_bounds (charge_shrine.gd wordt wakker)

# --- motor en lichaam ---
const MASS := 60.0                       # Player.json Rigidbody m_Mass [B]
const GRAVITY := 19.62                   # PhysicsManager m_Gravity [B]
const DT := 0.02                         # TimeManager Fixed Timestep (50 Hz) [B]
const GROUND_MASK := 4352                # whatIsGround/whatIsGroundOnly = Ground(8) + Object(12) [B] Player.json
const ENEMY_LAYER_BIT := 1 << 6
const CONTACT_OFFSET := 0.01             # PhysicsManager m_DefaultContactOffset [B]
const TAG_IGNORE := 20007                # TagManager: tags vanaf 20000 (Ignore = 7e eigen tag) [A]
const TAG_RAIL := 20008
const TAG_WATER := 20010

# --- PlayerMovement ctor / Initialize (bij 50 Hz) [B] PM ctor, Initialize ---
const COUNTER_MOVEMENT := 0.25
const THRESHOLD := 0.01
const RESET_PUSH_COUNTER_VALUE := 25.0
const PUSH_RESET_SPEED := 1.0            # Initialize: round(1/dt) · 0,02 = 1
const MAX_SLOPE_ANGLE := 45.0
const SLIDE_ANGLE := 30.0
const SURFACE_DELAY := 5
const LADDER_SPEED := 11.0
const SLIDE_COUNTER_MOVEMENT := 0.1
const SLIDE_THRESHOLD_SPEED := 8.0
const LADDER_REFRESH_COUNT_MAX := 5
const JUMP_COUNTER_RESET_TIME := 10      # Initialize overschrijft de 12 uit de ctor
const CROUCH_COOLDOWN_MAX := 20
const SLIDE_COOLDOWN_MAX := 25
const JUST_LANDED_MAX := 15
const JUST_UNCROUCHED_MAX := 5
const RAIL_LERP_TIME := 0.15
const MIN_WALL_CLIMB_SPEED := 10.0
const WALL_CLIMB_COOLDOWN := 0.4
const WALLRUN_ATTACH_ANGLE := 60.0
const UNSTUCK_FORCE := 2000.0
const STUCK_TIMER_MAX := 1.0
const JUMP_ANIM_COOLDOWN_SLIDE := 0.4
const CLIMB_CANCEL_TICKS := 5
const LANDING_MIN_AIRTIME := 0.55        # CheckLanding: leftGroundAtTime + 0,55 [B]
# --- PlayerMovementValues [B] PMV CreateMovement ---
const MOVE_SPEED := MASS * 2700.0
const MAX_RUN_SPEED := 10.0
const AIR_DECELERATION := 0.003
const SLIDE_FORCE := MASS * 200.0
# --- PlayerInput [B] PI ctor ---
const JUMP_BUFFER_TICKS := 4
const CAMERA_SMOOTHING_MIN := 0.25
const CAMERA_SMOOTHING_MAX := 0.75
const MOUSE_AXIS_SENSITIVITY := 0.1      # InputManager.json Mouse X/Y sensitivity [B]
const PITCH_MIN := -40.0
const PITCH_MAX := 75.0
# --- DetectInteractables [B] ctor ---
const INTERACT_RANGE := 5.0
const InteractRange := preload("res://scripts/progression/interactables/interact_range.gd")
const InteractOutline := preload("res://scripts/progression/interactables/interact_outline.gd")
# --- richten (PlayerInput.aiming, player_aim.gd) ---
const PLAYER_AIM := preload("res://scripts/player/player_aim.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): tijd van de speler-tik
# --- MyPlayer.TeleportPlayerNextStage / TeleportEnd [B] (19-10, Switch-test 4, punt u) ---
const TELEPORT_FX := "res://assets/mb/fx/level2/Player.json|TeleportOutEffect"   # MyPlayer.teleportEffect (Player/Feet) [B]
const PLAYER_PREFAB := "GameObject:Player@level2#3543"
const TELEPORT_SFX_CHILD := "Feet/TeleportOutEffect"     # AudioSource PortalTeleport: vol 0,8, 3D min 15 max 500, blend 0,5 [B]
const TELEPORT_CLIP := "AudioClip:PortalTeleport@sharedassets2.assets#384"
const TELEPORT_END_DELAY := 1.0                          # Invoke("TeleportEnd", 1,0) [B]
const PREFAB_AUDIO_PATH := "res://scripts/audio/prefab_audio.gd"
const SFX_PATH := "res://scripts/audio/sfx.gd"

## Instellingen (CFControlSettings ctor [B]); geen instellingenscherm in de kern: [O] keuze vaste standaard.
@export var sensitivity := 1.0
@export var controller_sensitivity := 3.2
@export var look_smoothing := 0.6
## Controls (CFControlSettings ctor [B]); Settings._apply_player zet ze.
@export var inverted_horizontal_axis := false
@export var inverted_vertical_axis := false
@export var hold_crouch := true
@export var rotate_camera_with_arrow_keys := false

# --- API (CONTRACTS.md) ---
var health: Node = null
var camera: Camera3D = null
var weapons_root: Node3D = null
var renderer: Node3D = null
var camera_rig: Node3D = null
var sfx: Node = null

var character := "Fox"
var character_data: Dictionary = {}
var collider_radius := 0.6               # prefab; RefreshSize zet colliderWidth [B] MyPlayer.RefreshSize
var collider_height := 3.0
var is_teleporting := false
var dead := false
var playing := false                     # GameManager.isPlaying: pas na het aankomst-portaal
var map_bounds_lower_y := -INF           # MapInfo.mapBoundsLower.y (uit build_info.bounds)
var active := true                       # GameObject.activeSelf van de speler: TeleportEnd zet hem uit [B]
var aim: RefCounted = null               # player_aim.gd (PlayerInput.aiming, C9)
var teleport_fx: Node3D = null           # TeleportOutEffect (UnityFx), test: blijft na TeleportEnd los staan
var _tp_started := false
var _tp_follow := false                  # tot TeleportEnd hangt het effect aan Player/Feet [B]
## PlayerInventory.PhysicsTick -> passive.Tick op de plek van MyPlayer.FixedUpdate: Float en Hoarder zetten daar de
## snelheid (passives.gd, add_movement_tick) [B].
var _movement_ticks: Array[Callable] = []

# --- Rigidbody-nabootsing ---
var _v := Vector3.ZERO
var _dv := Vector3.ZERO
var use_gravity := true
var is_kinematic := false
var _kinematic_target: Variant = null

# --- PlayerMovement-toestand ---
var yaw := 0.0                           # orientation: de camera-yaw van de laatste tick
var x_in := 0.0                          # PlayerMovement.x / y (invoer, niet genormaliseerd)
var y_in := 0.0
var jumping := false
var crouching := false
var holding_jump := false
var holding_wallrun := true
var grounded := false
var on_ramp := false
var surfing := false
var cancelling_grounded := false
var cancelling_surf := false
var ground_cancel := 0
var surf_cancel := 0
var climb_cancel := CLIMB_CANCEL_TICKS
var normal_vector := Vector3.UP
var wall_normal := Vector3.ZERO
var grounded_object: Object = null
var surface := 0                         # FrictionModifier.EFrictionSurface (0 Normal, 1 Ice): geen in de data [B]
var on_ladder := false
var on_ladder_last_frame := false
var ladder: Node3D = null
var ladder_normal := Vector3.ZERO
var ladder_refresh_count := 0
var pushed := false
var reset_push_counter := RESET_PUSH_COUNTER_VALUE
var push_multiplier := 1.0
var ready_to_jump := true
var reset_jump_counter := JUMP_COUNTER_RESET_TIME
var ready_to_crouch := true
var crouch_cooldown_counter := CROUCH_COOLDOWN_MAX
var ready_to_slide := true
var slide_cooldown_counter := SLIDE_COOLDOWN_MAX
var just_landed := false
var just_landed_counter := JUST_LANDED_MAX
var just_uncrouched := false
var just_uncrouched_counter := JUST_UNCROUCHED_MAX
var crouch_state := 0                    # CrouchState: 0 None, 1 Crouching, 2 Sliding
var aerial_jumps := 0
var used_jumps := 0
var current_move_speed := MOVE_SPEED
var current_max_speed := MAX_RUN_SPEED
var fall_speed := 0.0
var last_fall_speed := 0.0
var last_velocity := Vector3.ZERO
var left_ground_at_time := -100.0
var landed_at_time := 0.0
var jumped_time := -100.0
var ready_to_counter_x := 0
var ready_to_counter_y := 0
var last_grounded_position := Vector3.ZERO
var stuck_timer := 0.0
var can_wall_climb_at_time := 0.0
var last_touched_wall_time := -100.0
var avg_velocity := 0.0
var is_underwater := false
var frozen := false
var extra_gravity := MASS * 11.0         # Spaceman m·−11·0,75, Vlad 0 [B] PMV CreateMovement
var counter_multiplier := 1.0            # Calcium 0,2, Tony McZoom 0,15 [B]
var has_wall_climb := false              # passive WallClimb (Monke) [B] CanWallClimb
# rail
var rail: Node = null
var rail_speed := 0.0
var progress := 0.0
var rail_direction := 1.0
var can_jump_off_rail_time := 0.0
var rail_offset := Vector3.ZERO
var rail_offset_start := Vector3.ZERO
var rail_offset_timer := 0.0

# --- PlayerInput-toestand ---
var move_h := 0.0
var move_v := 0.0
var in_jumping := false
var in_sliding := false
var in_holding_jump := false
var in_interacting := false
var current_jump_buffer_tick := JUMP_BUFFER_TICKS
var camera_rotation := Vector2.ZERO      # x = pitch (positief = omlaag), y = yaw (graden, Unity-zin)
var desired_camera_rotation := Vector2.ZERO
var _mouse_delta := Vector2.ZERO
var test_input: Dictionary = {}          # voor de meettest: {"x", "y", "slide", "hold_jump"}; leeg = echte invoer

# --- DetectInteractables ---
var current_interactable: Node = null
var _ir_cache := {}                   # interactable -> [target, straal] of false (_ir_entry, snel overslaan)
var _last_prompt := ""
## Kandidatenlijst [A] (zelfde keuze, minder werk per tik): de lus loopt alleen over de interactables die binnen
## INTERACT_RANGE + IR_MARGIN van de speler kunnen komen. Opnieuw bouwen als de groep verandert, de speler meer dan
## IR_MARGIN liep of na IR_REBUILD_TICKS tikken; een doel dat ooit bewoog en de uitzonderingen van _ir_entry (null, false)
## staan er altijd in. Wat eruit valt, had de oude lus toch overgeslagen (afstand - straal > INTERACT_RANGE).
const IR_MARGIN := 8.0                # m
const IR_EPS := 0.01                  # m, speling voor afronding (float32)
const IR_REBUILD_TICKS := 25          # 0,5 s
var _ir_group: Array = []             # groep "interactable" bij het bouwen
var _ir_cand: Array = []              # kandidaten, in de volgorde van de groep
var _ir_p0 := Vector3.INF             # plek van de speler bij het bouwen
var _ir_ticks := 0
var _ir_tpos := {}                    # doel -> plek bij het bouwen
var _ir_moving := {}                  # doelen die bewogen: altijd kandidaat
var ir_best_d := INF                  # afstand van de laatste keuze (test)
var ir_check := false                 # test: elke tik ook de volle lus (_ir_pick_all) en verschillen tellen
var ir_check_ticks := 0
var ir_check_diffs := 0
var ir_check_cand := 0                # som van de kandidaten (gemiddelde = / ir_check_ticks)
var ir_check_hits := 0                # tikken met een keuze (dekking van de test)
var ir_check_us_new := 0              # µs: de kandidatenlijst (groep ophalen, bouwen, lus) / de volle lus, opgeteld
var ir_check_us_old := 0

# --- MyPlayer ---
var _invincible := false
var _damage_cooldown_over_at := 0.0

# --- weergave (Rigidbody-interpolatie aan) ---
var _prev_pos := Vector3.ZERO
var _cur_pos := Vector3.ZERO
var _touching := {}                       # collider-id -> true (vorige stap), voor Enter/Stay
var _rest_query: PhysicsShapeQueryParameters3D = null
# vraag-objecten één keer maken en hergebruiken (is_touching_ground, _has_footing, _detect_rails, _can_stop_crouching);
# de straal alleen zetten als collider_radius verandert (set_radius bouwt de vorm opnieuw). Zelfde vragen, zelfde uitkomst.
var _q_ground: PhysicsShapeQueryParameters3D = null
var _q_ground_s: SphereShape3D = null
var _q_ground_r := -1.0
var _q_ray: PhysicsRayQueryParameters3D = null
var _q_rails: PhysicsShapeQueryParameters3D = null
var _q_rails_s: SphereShape3D = null
var _q_rails_r := -1.0
var _q_crouch: PhysicsShapeQueryParameters3D = null
var _q_crouch_s: SphereShape3D = null
var _q_crouch_r := -1.0
# I1 (24-10, Switch-test 5): _detect_rails vraagt de natuurkundemotor alleen als er een rail in de buurt is. De rails staan in de groep
# "mb_rail" (rail.gd); de kaartbouw zet er geen (numRails 0), dus meestal is er niets te vragen. _rails_near = per rail de AABB van zijn
# spline (de hoekpunten van de Bezier-krommen) groter gemaakt met RAIL_NEAR; opnieuw bepaald als het aantal rails in de groep verandert
# en elke RAILS_REFRESH tikken (een rail die verschoof). De bol van DetectRails is ~2 m groot, de marge 20 m.
const RAIL_NEAR := 20.0
const RAILS_REFRESH := 100
var _rails_n := -1
var _rails_age := 0
var _rails_near: Array[AABB] = []


func _ready() -> void:
	health = $Health
	camera = $CameraRig/Shake/Camera
	camera_rig = $CameraRig
	weapons_root = $WeaponsRoot
	renderer = $Renderer
	sfx = $Sfx
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	wall_min_slide_angle = 0.0
	character = Run.character
	character_data = Run.character_data()
	_refresh_size(1.0)
	_create_movement()
	_reset_state()
	if health and health.has_method("setup"):
		health.setup(self)
	if renderer and renderer.has_method("setup"):
		renderer.setup(self, character_data)
	if sfx and sfx.has_method("setup"):
		sfx.setup(self, character_data)
	if camera_rig and camera_rig.has_method("setup"):
		camera_rig.setup(self)
	Events.player_spawned.connect(_on_player_spawned)
	Events.stage_timers_started.connect(_on_stage_timers_started)
	Events.player_died.connect(_on_player_died)
	Events.pause_changed.connect(_on_pause_changed)
	if Run.stage == null or not Run.stage.is_ancestor_of(self):
		# Losse scène (test): meteen spelen.
		playing = true
		camera_rig.camera_state = 1
	_prev_pos = global_position
	_cur_pos = global_position
	_capture_mouse(true)
	aim = PLAYER_AIM.new()
	aim.setup(self)
	if Run.stage != null and Run.stage.is_ancestor_of(self):
		_warm_teleport()


func _exit_tree() -> void:
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	# C8: het tussenstuk van deze speler eindigt met zijn scène (volgende stage, of afgebroken)
	if _tp_started:
		get_tree().set_meta("mb_cutscene", false)


# =====================================================================================
# API
# =====================================================================================

func is_grounded() -> bool:
	return grounded


func is_dead() -> bool:
	return dead


func center_position() -> Vector3:
	return global_position


## MyPlayer.head: midden + halve colliderhoogte. [B] RefreshSize
func head_position() -> Vector3:
	return global_position + Vector3.UP * collider_height * 0.5


func feet_position() -> Vector3:
	return global_position - Vector3.UP * collider_height * 0.5


## Camera vooruit, plat (Godot-vector).
func get_look_direction() -> Vector3:
	return fwd_from_yaw(camera_rotation.y)


## Draai de gewenste kijkrichting (wordt gladgestreken zoals de muis). [B] ManualRotation
## yaw positief = naar rechts draaien (zoals de muis naar rechts); pitch positief = omlaag kijken.
func add_look(yaw_deg: float, pitch_deg: float) -> void:
	desired_camera_rotation.y += yaw_deg
	desired_camera_rotation.x = clampf(desired_camera_rotation.x + pitch_deg, PITCH_MIN, PITCH_MAX)


## PlayerInput.SetSpawnDirection: gewenste en huidige draaiing direct (geen gladstrijken). [B]
## yaw in graden in de afspraak van de kaart: 0 = +Z, vooruit = (sin yaw, 0, cos yaw) in Godot-coördinaten.
## (Intern rekent de speler in Unity-zin: vooruit = (−sin, 0, cos), dus intern = −yaw.)
func set_spawn_direction(yaw_deg: float, pitch_deg: float) -> void:
	_set_look_unity(-yaw_deg, pitch_deg)


## Zelfde, met een richting (Godot-vector), bv. build_info.spawn_direction.
## PlayerRenderer.forward: waar het model naar kijkt (de laatste loop-richting) [B] doc 6 §6.7. Wapens zonder doel
## (bijl, zwaard, CringeSword) en items nemen die. Combat.player_forward() zocht deze functie, maar die ontbrak: dan nam
## hij de snelheid, en als goblins de stilstaande speler duwden werd dat de duw-richting. In het origineel vlogen de bijlen
## de kant op waar de speler uit het portaal liep, in de namaak de andere kant [M] geluid_wapen Ogre.
func get_model_forward() -> Vector3:
	if renderer is Node3D and (renderer as Node3D).is_inside_tree():
		return (renderer as Node3D).global_basis.z
	return Vector3.ZERO


func set_spawn_direction_vector(dir: Vector3, pitch_deg := 0.0) -> void:
	if Vector2(dir.x, dir.z).length_squared() < 1e-8:
		return
	_set_look_unity(rad_to_deg(atan2(-dir.x, dir.z)), pitch_deg)


func _set_look_unity(yaw_u: float, pitch_deg: float) -> void:
	camera_rotation = Vector2(pitch_deg, yaw_u)
	desired_camera_rotation = camera_rotation
	yaw = yaw_u
	if renderer and renderer.has_method("force_rotation"):
		renderer.force_rotation(fwd_from_yaw(yaw_u))


## PlayerMovement.TeleportPlayer: MovePosition(p + omhoog · hoogte/2), snelheid 0. p = voetpositie. [B]
func teleport_to(p: Vector3) -> void:
	if rail:
		stop_rail()
	_kinematic_target = null
	_v = Vector3.ZERO
	_dv = Vector3.ZERO
	velocity = Vector3.ZERO
	global_position = p + Vector3.UP * collider_height * 0.5
	_prev_pos = global_position
	_cur_pos = global_position
	teleported.emit()


## Duw van vijanden die tegen de speler aan lopen (de Rigidbody-botsing van het origineel, zie
## EnemyManager._contact_player) [A]: snelheid erbij, en de overlap via de eigen botsingsstap (geen muren in).
func contact_push(dpos: Vector3, dv: Vector3) -> void:
	if dead or is_teleporting or rail:
		return
	_v += dv
	if dpos != Vector3.ZERO:
		var c := move_and_collide(dpos, true)
		if c == null:
			global_position += dpos


## TeleportPlayerBackToBounds (onzichtbaar plafond, WorldColliderTrigger). [B]
func teleport_back_to_bounds(pos: Vector3) -> void:
	global_position = pos + Vector3.UP * 4.0
	_v = Vector3.ZERO
	_check_landing(pos - Vector3.UP * collider_height, Vector3.UP)
	used_jumps = 0
	aerial_jumps = int(floorf(PlayerStats.get_stat("ExtraJumps")))
	_prev_pos = global_position
	_cur_pos = global_position
	teleported.emit()


## PlayerMovement.PushPlayer / RocketJump: v += duw; pushed 25 ticks; zwaartekracht aan; pushMultiplier 0. [B]
func push_player(push: Vector3) -> void:
	_v += push
	pushed = true
	reset_push_counter = 0.0
	use_gravity = true
	push_multiplier = 0.0


## PlayerMovement.BouncePlayer: v = duw (oude snelheid gewist). [B]
func bounce_player(push: Vector3) -> void:
	_v = push
	use_gravity = true


## PlayerMovement.PushPlayerButKeepMovement. [B]
func push_player_keep_movement() -> void:
	pushed = true
	reset_push_counter = 0.0
	use_gravity = true


## PlayerMovement.Freeze (cutscenes). [B]
func freeze(b: bool) -> void:
	frozen = b


## MyPlayer.TeleportPlayerNextStage [B] (MyPlayer.c r. 2448; InteractablePortal, InteractablePortalFinal en
## InteractableBossSpawnerFinal roepen hem aan): teleportEffect (Player/Feet/TeleportOutEffect) SetActive(true),
## isTeleporting = true (CanTakeDamage onwaar, geen interactie, geen beloningsvensters) en Invoke("TeleportEnd", 1,0).
## Het effect (6,5 s: ChargeSparks, ChargeOuter, dan op 1,0 s EndClouds/EndSparks/EndLaser en LingerSparks) volgt de
## voeten tot TeleportEnd. De klank PortalTeleport (AudioSource van het effect, playOnAwake, vol 0,8, 3D min 15 max 500,
## blend 0,5) speelt hier zelf: prefab_audio.on_play slaat level-sleutels over. GameManager.cutscene (C8: meta
## "mb_cutscene" op de boom) zetten de portalen in het origineel; hier doet de speler het voor alle drie.
func teleport_next_stage() -> void:
	is_teleporting = true
	get_tree().set_meta("mb_cutscene", true)
	if _tp_started:
		return
	_tp_started = true
	var fp := render_feet_position()
	if UnityFx.has_fx(TELEPORT_FX):
		teleport_fx = UnityFx.spawn(TELEPORT_FX, Transform3D(Basis.IDENTITY, fp))
		_tp_follow = teleport_fx != null
	(load(PREFAB_AUDIO_PATH) as GDScript).call("play_child_once", PLAYER_PREFAB, TELEPORT_SFX_CHILD, fp, true)
	get_tree().create_timer(TELEPORT_END_DELAY, false).timeout.connect(_teleport_end)


## MyPlayer.TeleportEnd [B]: PlayerStatusEffects.RemoveAllStatusEffects, het effect los (SetParent(null): het blijft op
## zijn plek uitspelen) en SetActive(false) op de speler (tegencheck: de icall wordt overal als (ptr, 0/1) aangeroepen).
## Uit = niet te zien (model, wapens, balk, minimap-pictogram: de hele speler-node verborgen; de camera tekent door),
## geen invoer, geen beweging of natuurkunde, de inventaris tikt niet (playing onwaar, zoals PauseInventory) [A].
## In het origineel blijft GameManager.isPlaying waar (de inventaris stopt daar omdat MyPlayer.FixedUpdate niet meer
## loopt); player_inventory.gd leest alleen playing, dus hier playing onwaar. Gevolg: de no_damage_timer van
## achievement_tracker.gd stopt 1,0 s eerder dan in het origineel (de stage gaat dan weg) [A].
## Power-ups verdwijnen met pickups._exit_tree (de stage gaat 1,0 s later weg) [A].
func _teleport_end() -> void:
	if not is_inside_tree():
		return
	_tp_follow = false
	if health and "statuses" in health:
		(health.get("statuses") as Dictionary).clear()
	for src in ["enemy:Slow", "enemy:Freeze"]:          # SlowPlayer / FreezePlayer (enemy_manager.gd)
		PlayerStats.clear_source(src)
	active = false
	playing = false
	visible = false
	_prev_pos = _cur_pos
	x_in = 0.0
	y_in = 0.0
	in_jumping = false
	in_holding_jump = false
	in_interacting = false
	# PlayerInput.aiming blijft staan (de component is uit, CrosshairUi leest de vlag nog) [B]


## Het effect bij de voeten houden tot TeleportEnd (kind van Player/Feet; Rigidbody-interpolatie) [B].
func _teleport_follow() -> void:
	if teleport_fx == null or not is_instance_valid(teleport_fx) or not bool(teleport_fx.get("active")):
		_tp_follow = false
		return
	teleport_fx.global_position = render_feet_position()


## Bij het bouwen van de stage (niet bij het portaal): de omzetting van TeleportOutEffect (pc ~6 ms, eenmalig per sessie:
## UnityFx houdt de definities) en de klank PortalTeleport (wav op de achtergrond).
func _warm_teleport() -> void:
	if UnityFx.has_fx(TELEPORT_FX):
		UnityFx.warm([TELEPORT_FX])
	var sfx_script := load(SFX_PATH) as GDScript
	var path: String = sfx_script.call("clip_ref_path", TELEPORT_CLIP)
	if path != "":
		sfx_script.call("stream_one", path)


# =====================================================================================
# Zweven (Float, Hoarder) [B] PlayerMovement.CanFloat, PassiveAbilityFloating.Tick, PassiveAbilityHoarder.MovementTick
# =====================================================================================

## PlayerMovement.CanFloat [B] (PlayerMovement.c r. 7872): niet IsTouchingGround, velocity.y < -0,5,
## resetJumpCounter > 3 en jumping onwaar. De goedkope voorwaarden eerst (de grond is een vormvraag; zelfde uitkomst).
func can_float() -> bool:
	if not (_v.y < -0.5 and reset_jump_counter > 3 and not jumping):
		return false
	return not is_touching_ground()


## PlayerInput.IsHoldingJump [B]: springen ingedrukt. Het origineel leest Rewired direct; hier in_holding_jump, per beeld
## gezet in _movement_input (alleen als de invoer telt, niet met test_input) [A].
func is_holding_jump() -> bool:
	return in_holding_jump and not dead


## rb.velocity.y (lezen en zetten, zoals Rigidbody.velocity = (vx, vy, vz)).
func get_velocity_y() -> float:
	return _v.y


func set_velocity_y(vy: float) -> void:
	_v.y = vy


## Rigidbody.AddForce(i, ForceMode.Impulse) [B]: Δv = i / m bij de volgende natuurkundestap.
func add_impulse(i: Vector3) -> void:
	_add_impulse(i)


## Rigidbody.mass (60) [B].
func get_mass() -> float:
	return MASS


## Een passive-tik op de plek van PlayerInventory.PhysicsTick (MyPlayer.FixedUpdate, uitvoervolgorde 50: na PlayerInput
## en MovementTick, vóór de natuurkundestap) [B] data/_settings/ScriptExecutionOrder. f(player).
func add_movement_tick(f: Callable) -> void:
	if not _movement_ticks.has(f):
		_movement_ticks.append(f)


func _run_movement_ticks() -> void:
	for f in _movement_ticks:
		if f.is_valid():
			f.call(self)


func get_speed() -> float:
	return _v.length()


func get_speed_horizontal() -> float:
	return Vector2(_v.x, _v.z).length()


func is_grinding() -> bool:
	return rail != null and is_instance_valid(rail)


func is_sliding() -> bool:
	return crouch_state == 2


func is_wall_climbing() -> bool:
	return climb_cancel < CLIMB_CANCEL_TICKS


## Interpolatiepositie voor weergave (Rigidbody interpolatie aan [B] Player.json m_Interpolate 1).
func render_position() -> Vector3:
	if MyTime.paused:
		return _cur_pos
	return _prev_pos.lerp(_cur_pos, clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0))


func render_feet_position() -> Vector3:
	return render_position() - Vector3.UP * collider_height * 0.5


func render_head_position() -> Vector3:
	return render_position() + Vector3.UP * collider_height * 0.5


## Unity-yaw (graden) naar Godot-vectoren (X gespiegeld).
static func fwd_from_yaw(yaw_deg: float) -> Vector3:
	var r := deg_to_rad(yaw_deg)
	return Vector3(-sin(r), 0.0, cos(r))


static func right_from_yaw(yaw_deg: float) -> Vector3:
	var r := deg_to_rad(yaw_deg)
	return Vector3(-cos(r), 0.0, -sin(r))


func _fwd() -> Vector3:
	return fwd_from_yaw(yaw)


func _right() -> Vector3:
	return right_from_yaw(yaw)


## PlayerMovement.GetWishDir: genormaliseerd(right·x + forward·y). [B]
func get_wish_dir() -> Vector3:
	return (_right() * x_in + _fwd() * y_in).normalized()


# =====================================================================================
# Opzetten (MyPlayer.RefreshSize, PlayerMovementValues.CreateMovement, PlayerMovement.ResetState)
# =====================================================================================

func _refresh_size(size_mult: float) -> void:
	collider_radius = size_mult * float(character_data.get("colliderWidth", 0.6))
	collider_height = size_mult * float(character_data.get("colliderHeight", 3.0))
	var shape := ($Shape as CollisionShape3D)
	var cap := CapsuleShape3D.new()
	cap.radius = collider_radius
	cap.height = maxf(collider_height, collider_radius * 2.0)
	shape.shape = cap


func _create_movement() -> void:
	var ec: String = str(character_data.get("eCharacter", character))
	match ec:
		"Spaceman":
			extra_gravity = MASS * -11.0 * 0.75
		"Vlad":
			extra_gravity = 0.0
		_:
			extra_gravity = MASS * 11.0
	match ec:
		"Calcium":
			counter_multiplier = 0.2
		"TonyMcZoom":
			counter_multiplier = 0.15
		_:
			counter_multiplier = 1.0
	has_wall_climb = Data.ref_name(str(character_data.get("passive", ""))) == "WallClimb"


func _ec() -> String:
	return str(character_data.get("eCharacter", character))


func _reset_state() -> void:
	_v = Vector3.ZERO
	_dv = Vector3.ZERO
	crouch_state = 0
	reset_jump_counter = JUMP_COUNTER_RESET_TIME
	reset_push_counter = RESET_PUSH_COUNTER_VALUE
	slide_cooldown_counter = SLIDE_COOLDOWN_MAX
	crouch_cooldown_counter = CROUCH_COOLDOWN_MAX
	just_landed_counter = JUST_LANDED_MAX
	just_uncrouched_counter = JUST_UNCROUCHED_MAX
	climb_cancel = CLIMB_CANCEL_TICKS
	fall_speed = 0.0
	just_uncrouched = false
	ready_to_jump = true
	push_multiplier = 1.0
	on_ladder = false
	pushed = false
	ready_to_crouch = true
	ready_to_slide = true
	just_landed = false
	on_ladder_last_frame = false
	x_in = 0.0
	y_in = 0.0
	jumping = false
	crouching = false


# =====================================================================================
# Invoer per beeld (PlayerInput.Update)
# =====================================================================================

func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_mouse_delta += (event as InputEventMouseMotion).screen_relative


## Invoer telt niet bij pauze en tot na de eerste tick na hervatten. [B] PI Update, MyTime.input_blocked.
## (unpause_tick == tick i.p.v. >=, zodat een tick-reset bij een nieuwe stage geen blokkade geeft.)
func input_blocked() -> bool:
	return MyTime.paused or MyTime.unpause_tick == MyTime.tick


func _input_allowed() -> bool:
	return camera_rig != null and camera_rig.camera_state == 1 and not input_blocked() and not dead and active


func _process(delta: float) -> void:
	if _tp_follow:
		_teleport_follow()
	if not _input_allowed():
		_mouse_delta = Vector2.ZERO
		return
	_movement_input()
	_manual_rotation(delta)


## PlayerInput.MovementInput. [B]
func _movement_input() -> void:
	if not test_input.is_empty():
		return
	move_h = Input.get_axis("move_left", "move_right")
	move_v = Input.get_axis("move_back", "move_forward")
	if Input.is_action_just_pressed("jump"):
		in_jumping = true
		current_jump_buffer_tick = 0
	in_holding_jump = Input.is_action_pressed("jump")
	# Controls > Hold Crouch [B] MovementInput: 1 (standaard) = sliding = GetButton(Slide);
	# 0 = bij GetButtonDown(Slide) wisselen (sliding = !sliding).
	if hold_crouch:
		in_sliding = Input.is_action_pressed("slide")
	elif Input.is_action_just_pressed("slide"):
		in_sliding = not in_sliding
	if Input.is_action_just_pressed("interact"):
		in_interacting = true
	# richten (alleen met een wapen met hasCrosshair; anders één vlag) [B] MovementInput
	if aim != null and aim.has_aimable:
		aim.input()


## PlayerInput.ManualRotation (constanten nagelezen in de code). [B]
func _manual_rotation(delta: float) -> void:
	var stick_x := Input.get_axis("look_left", "look_right")
	var stick_y := Input.get_axis("look_up", "look_down")
	var mouse := _mouse_delta * MOUSE_AXIS_SENSITIVITY
	_mouse_delta = Vector2.ZERO
	# Unity Mouse Y is positief omhoog; Godot relatief y positief omlaag.
	# Controls > Rotate Camera With Arrow Keys [B]: Input.GetKey links −3 / rechts +3 (yaw), omhoog +3 / omlaag −3
	# (pitch), per beeld (niet × dt), vóór het omkeren.
	var arrow_yaw := 0.0
	var arrow_pitch := 0.0
	if rotate_camera_with_arrow_keys:
		if Input.is_physical_key_pressed(KEY_LEFT):
			arrow_yaw = -3.0
		elif Input.is_physical_key_pressed(KEY_RIGHT):
			arrow_yaw = 3.0
		if Input.is_physical_key_pressed(KEY_UP):
			arrow_pitch = 3.0
		elif Input.is_physical_key_pressed(KEY_DOWN):
			arrow_pitch = -3.0
	var yaw_delta := mouse.x * sensitivity + delta * controller_sensitivity * stick_x * 50.0 + arrow_yaw
	var pitch_delta := -(sensitivity * -mouse.y) + delta * controller_sensitivity * stick_y * 50.0 + arrow_pitch
	# Controls > Inverted Horizontal / Vertical Axis [B]: de hele yaw- of pitch-verandering × −1
	if inverted_horizontal_axis:
		yaw_delta = -yaw_delta
	if inverted_vertical_axis:
		pitch_delta = -pitch_delta
	desired_camera_rotation.x = clampf(desired_camera_rotation.x + pitch_delta, PITCH_MIN, PITCH_MAX)
	desired_camera_rotation.y += yaw_delta
	var s := look_smoothing
	if s <= 0.0:
		camera_rotation = desired_camera_rotation
	else:
		var t := clampf(delta * (CAMERA_SMOOTHING_MIN + (CAMERA_SMOOTHING_MAX - CAMERA_SMOOTHING_MIN) * (1.0 - s)) * 20.0, 0.0, 1.0)
		camera_rotation = camera_rotation.lerp(desired_camera_rotation, t)


# Meettest: invoer per tick zetten (alsof PlayerInput.Update hem net gelezen heeft).
func test_set_axes(h: float, v: float) -> void:
	test_input["x"] = h
	test_input["y"] = v
	move_h = h
	move_v = v


func test_press_jump() -> void:
	test_input["jump"] = true
	in_jumping = true
	current_jump_buffer_tick = 0


func test_set_slide(b: bool) -> void:
	test_input["slide"] = b
	in_sliding = b


# =====================================================================================
# Vaste stap (50 Hz; tijdstap: n50 stappen per echte tik): PlayerInput.FixedUpdate → MovementTick, DetectRails, DetectInteractables,
# MyPlayer.FixedUpdate (PlayerHealth.Tick), dan de natuurkundestap en de botsing-callbacks.
# =====================================================================================

## Tijdstap (MyTime.hz, stap T1/T2; op 50 Hz precies DT, 1 en MyTime.fixed_delta). Met MyTime.player_sub (standaard) loopt de
## speler per echte tik MyTime.n50 stappen van 0,02 s, zoals het origineel op 50 Hz; zonder: één stap van MyTime.tick_dt.
var _pdt := DT                        # de duur van deze speler-stap (s)
var _pn := 1                          # 50 Hz-tikken die deze speler-stap telt (de tik-tellers)
var _pfd := 0.0                       # MyTime.fixed_delta van deze speler-stap (met time_scale)


func _physics_process(_delta: float) -> void:
	if MyTime.paused or not active:
		return
	var pk := PERF_LOG.sys_in(PERF_LOG.S_PL) if PERF_LOG.sys_on else -9   # [perf sys]
	_prev_pos = _cur_pos
	var sub: bool = MyTime.player_sub
	var subs: int = MyTime.n50 if sub else 1
	_pdt = 0.02 if sub else MyTime.tick_dt
	_pn = 1 if sub else MyTime.n50
	_pfd = MyTime.fixed_delta if MyTime.hz == 50 or not sub else MyTime.f32(MyTime.f32(0.02) * MyTime.time_scale)
	for si in subs:
		if si > 0 and (MyTime.paused or not active):
			break                               # samenvoegen golf 3 (review T): een kist of shrine in stap 0 pauzeert; geen extra stap erna
		# PlayerInput.FixedUpdate [B]
		if playing:
			if not dead:
				x_in = move_h
				y_in = move_v
				jumping = in_jumping
				crouching = in_sliding
				holding_jump = in_holding_jump
				holding_wallrun = true          # geen binding voor Wallrun: altijd waar [B] PI MovementInput
			yaw = camera_rotation.y             # inputState.rotationHorizontal
			_movement_tick()
			if in_interacting:
				_try_interact()
			if current_jump_buffer_tick < JUMP_BUFFER_TICKS:
				current_jump_buffer_tick += _pn
				if current_jump_buffer_tick >= JUMP_BUFFER_TICKS:
					in_jumping = false
			in_interacting = false
		if si == 0:
			# DetectRails.FixedUpdate [B]   (tijdstap: één keer per echte tik)
			_detect_rails()
			# DetectInteractables.FixedUpdate [B]
			_detect_interactables()
		# MyPlayer.FixedUpdate → PlayerInventory.PhysicsTick (passive.Tick: zweven) → PlayerHealth.Tick [B]
		if playing and not _movement_ticks.is_empty():
			_run_movement_ticks()
		if si == 0 and health and playing:
			health.tick()                   # tijdstap: één keer per echte tik (telt zelf met MyTime.fixed_delta)
		if _invincible and _damage_cooldown_over_at <= MyTime.time:
			collision_mask |= ENEMY_LAYER_BIT
			_invincible = false
		# natuurkundestap + callbacks
		_physics_step()
	_cur_pos = global_position
	velocity = _v
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]


# =====================================================================================
# PlayerMovement.MovementTick (volgorde uit de code, doc 6 §3.3) [B]
# =====================================================================================

func _movement_tick() -> void:
	if frozen:
		x_in = 0.0
		y_in = 0.0
		jumping = false
		return
	_update_cooldowns()
	_check_input()
	fall_speed = _v.y
	last_velocity = _v
	current_move_speed = _get_move_speed() * push_multiplier
	var lx := _v.dot(_right())          # orientation.InverseTransformVector(velocity).x
	var lz := _v.dot(_fwd())            # .z
	if is_grinding():
		_rail_movement()
		return
	if is_underwater:
		_add_force(Vector3.UP * MASS * GRAVITY * (1.9125 if holding_jump else 0.85))
	if not grounded and not is_kinematic and not is_underwater:
		_add_force(Vector3.DOWN * extra_gravity)
	_counter_movement(x_in, y_in, Vector2(lx, lz))
	if crouch_state != 0 and _v.length() < SLIDE_THRESHOLD_SPEED:
		if crouch_state == 2:
			ready_to_slide = false
			slide_cooldown_counter = 0
		crouch_state = 1
	_ramp_movement(Vector2(lx, lz))
	if jumping:
		_jump()
	if not on_ladder and on_ladder_last_frame:
		on_ladder = true
	if on_ladder and is_instance_valid(ladder):
		if not is_touching_ground() or feet_position().y <= ladder.global_position.y or absf(_v.y) >= 0.1:
			_ladder_movement_tick(x_in, y_in)
			on_ladder_last_frame = false
			return
		on_ladder_last_frame = true
	if crouch_state == 2 and grounded and ready_to_jump and _v.y < 0.0:
		_add_force(Vector3.DOWN * MASS * 50.0)
	var cms := current_max_speed
	var fx := x_in
	var fy := y_in
	if (x_in > 0.0 and lx > cms) or (x_in < 0.0 and lx < -cms):
		fx = 0.0
	if (y_in > 0.0 and lz > cms) or (y_in < 0.0 and lz < -cms):
		fy = 0.0
	var k_side := 1.0
	var k_fwd := 1.0
	if not grounded:
		k_side = 0.45
		k_fwd = maxf(0.5, absf(lz * 0.025)) if _holding_against_vertical(lz) else 0.45
	elif crouch_state == 2:
		k_side = 0.15
		k_fwd = 0.25 if _holding_against_vertical(lz) else 0.0
	_add_force(_fwd() * fy * current_move_speed * 0.02 * k_fwd)
	_add_force(_right() * fx * current_move_speed * 0.02 * k_side)
	if not grounded and _get_air_deceleration() > 0.0:
		if fx != 0.0:
			_add_force(-_fwd() * lz * current_move_speed * 0.02 * _get_air_deceleration())
		if fy != 0.0:
			_add_force(-_right() * lx * current_move_speed * 0.02 * _get_air_deceleration())
	avg_velocity = (_v.length() + avg_velocity) * 0.5
	_verify_position()
	# vast-zit-hulp [B]
	if _v.length() > 0.5 or is_touching_ground() or is_kinematic or not use_gravity:
		stuck_timer = 0.0
	else:
		stuck_timer += _pfd
		if stuck_timer > STUCK_TIMER_MAX:
			stuck_timer = 0.0
			_add_force_once(Vector3.UP * UNSTUCK_FORCE * MASS)
	last_fall_speed = fall_speed


## AddForce (modus Force): Δv = F / m · dt. [A]
func _add_force(f: Vector3) -> void:
	if is_kinematic:
		return
	_dv += f / MASS * _pdt


## Tijdstap: een kracht die maar in één tik werkt (glijden, los uit vastzitten): de stoot van het origineel, F x 0,02, los van
## de stapduur (op 50 Hz dezelfde rekensom als _add_force).
func _add_force_once(f: Vector3) -> void:
	if is_kinematic:
		return
	_dv += f / MASS * 0.02


## AddForce (modus Impulse): Δv = I / m. [A]
func _add_impulse(i: Vector3) -> void:
	if is_kinematic:
		return
	_dv += i / MASS


## PlayerMovementValues.GetMoveSpeed: m·2700 · clamp((M − 1,5)·0,25 + 1; 1; 4) (· 0,4 op ijs). [B]
func _get_move_speed() -> float:
	var f := clampf((PlayerStats.get_stat("MoveSpeedMultiplier") - 1.5) * 0.25 + 1.0, 1.0, 4.0)
	var ms := MOVE_SPEED * (0.4 if surface == 1 else 1.0)
	return ms * f


## PlayerMovementValues.GetMaxSpeed: 10 · M. [B]
func _get_max_speed() -> float:
	return MAX_RUN_SPEED * PlayerStats.get_stat("MoveSpeedMultiplier")


## 0,003 (0 in de crypte). [B] GetAirDeceleration
func _get_air_deceleration() -> float:
	return AIR_DECELERATION


func _slowdown_multiplier() -> float:
	match _ec():
		"Calcium":
			return 0.06
		"TonyMcZoom":
			return 0.0
	return 0.4 if surface == 1 else 1.0


func _counter_multiplier() -> float:
	return counter_multiplier * (0.75 if surface == 1 else 1.0)


## PlayerMovement.UpdateCooldowns. [B]
func _update_cooldowns() -> void:
	if not ready_to_jump:
		reset_jump_counter += _pn
		if reset_jump_counter >= JUMP_COUNTER_RESET_TIME:
			ready_to_jump = true
	if push_multiplier < 1.0:
		push_multiplier += PUSH_RESET_SPEED * _pdt
		if push_multiplier > 1.0:
			push_multiplier = 1.0
	if pushed:
		reset_push_counter += float(_pn)
		if reset_push_counter >= RESET_PUSH_COUNTER_VALUE:
			pushed = false
	if on_ladder or on_ladder_last_frame:
		ladder_refresh_count += _pn
		if ladder_refresh_count >= LADDER_REFRESH_COUNT_MAX:
			on_ladder = false
			on_ladder_last_frame = false
	if not ready_to_slide:
		slide_cooldown_counter += _pn
		if slide_cooldown_counter >= SLIDE_COOLDOWN_MAX:
			ready_to_slide = true
	if not ready_to_crouch:
		crouch_cooldown_counter += _pn
		if crouch_cooldown_counter >= CROUCH_COOLDOWN_MAX:
			ready_to_crouch = true
	if just_landed:
		just_landed_counter += _pn
		if just_landed_counter >= JUST_LANDED_MAX:
			just_landed = false
	if just_uncrouched:
		just_uncrouched_counter += _pn
		if just_uncrouched_counter >= JUST_UNCROUCHED_MAX:
			just_uncrouched = false
	if not cancelling_grounded:
		cancelling_grounded = true
	else:
		ground_cancel += _pn
		if ground_cancel > SURFACE_DELAY:
			_stop_grounded()
	if climb_cancel < CLIMB_CANCEL_TICKS:
		climb_cancel += _pn
	if not cancelling_surf:
		cancelling_surf = true
		surf_cancel = 1
	else:
		surf_cancel += _pn
		if surf_cancel > SURFACE_DELAY:
			surfing = false


## PlayerMovement.CheckInput: kruipen/glijden starten of stoppen, currentMaxSpeed. [B]
func _check_input() -> void:
	if crouching:
		if crouch_state == 0 and ready_to_crouch:
			ready_to_crouch = false
			crouch_cooldown_counter = 0
			crouch_state = 1
			if _v.length() > SLIDE_THRESHOLD_SPEED or _angle(Vector3.UP, normal_vector) > SLIDE_ANGLE:
				if grounded or surfing:
					_start_slide()
	elif crouch_state != 0:
		if _can_stop_crouching():
			if crouch_state == 2:
				ready_to_slide = false
				slide_cooldown_counter = 0
			crouch_state = 0
			just_uncrouched = true
			just_uncrouched_counter = 0
	current_max_speed = _get_max_speed()
	if crouch_state == 1:
		current_max_speed *= 0.5


## PlayerMovement.CanStopCrouching: bol (straal 0,9 · r) op het hoofd mag niets raken (Water/MainCamera tellen niet). [B]
func _can_stop_crouching() -> bool:
	if _q_crouch == null:
		_q_crouch_s = SphereShape3D.new()
		_q_crouch = PhysicsShapeQueryParameters3D.new()
		_q_crouch.shape = _q_crouch_s
		_q_crouch.collision_mask = GROUND_MASK
		_q_crouch.exclude = [get_rid()]
	var r := collider_radius * 0.9
	if r != _q_crouch_r:
		_q_crouch_r = r
		_q_crouch_s.radius = r
	var q := _q_crouch
	q.transform = Transform3D(Basis.IDENTITY, head_position())
	for hit in get_world_3d().direct_space_state.intersect_shape(q, 8):
		if _tag_of(hit.get("collider")) != TAG_WATER:
			return false
	return true


## PlayerMovement.StartSlide. [B]
func _start_slide() -> void:
	if not ready_to_slide:
		return
	var extra := clampf(absf(fall_speed) - 10.0, 0.0, 2.1474836e9)
	extra = absf(extra * 1000.0)
	if _v.y > 0.0:
		extra *= 0.5
	var ang := _angle(Vector3.UP, normal_vector)
	if not just_landed or absf(ang) >= 2.0:
		var dir: Vector3
		var hv := Vector3(_v.x, 0.0, _v.z).normalized()
		if absf(x_in) >= 0.05 or absf(y_in) >= 0.05:
			dir = (_right() * x_in + _fwd() * y_in).normalized() + hv
		else:
			dir = hv
		_add_force_once(dir.normalized() * (extra + SLIDE_FORCE))
	crouch_state = 2
	ready_to_slide = false
	slide_started.emit()


## PlayerMovement.CounterMovement: wrijving per as, rem boven topsnelheid, glij-wrijving. [B]
func _counter_movement(x: float, y: float, mag: Vector2) -> void:
	if absf(x) < 0.05 and absf(y) < 0.05:
		if _v.length() < 1.0 and grounded and not jumping and not pushed and reset_jump_counter > 2 and _has_footing():
			_v = Vector3.ZERO
			ground_cancel = 0
			if not is_kinematic:
				_set_kinematic(true)
			return
	if is_kinematic:
		use_gravity = true
	if not grounded or not ready_to_jump or pushed:
		return
	var cm := COUNTER_MOVEMENT * _counter_multiplier()
	if crouch_state == 2:
		_add_force(-_v.normalized() * current_move_speed * 0.02 * SLIDE_COUNTER_MOVEMENT)
		return
	if just_landed_counter < 3:
		return
	var hs := Vector2(_v.x, _v.z).length()
	if hs > current_max_speed:
		var slow := 0.1 if push_multiplier >= 1.0 else 0.01
		var f := (hs - current_max_speed) / _pdt * MASS
		var cap := slow * current_move_speed
		f = 0.0 if f < 0.0 else minf(f, cap)
		f *= _slowdown_multiplier()
		var n := _v.normalized()
		_add_force(Vector3(-n.x * f, 0.0, -n.z * f))
	if absf(mag.x) > THRESHOLD and absf(x) < 0.05 and ready_to_counter_x > 1:
		_add_force(_right() * current_move_speed * 0.02 * -mag.x * cm)
	if absf(mag.y) > THRESHOLD and absf(y) < 0.05 and ready_to_counter_y > 1:
		_add_force(_fwd() * current_move_speed * 0.02 * -mag.y * cm)
	if _holding_against_horizontal(mag.x):
		_add_force(_right() * current_move_speed * 0.02 * -mag.x * cm * 2.0)
	if _holding_against_vertical(mag.y):
		_add_force(_fwd() * current_move_speed * 0.02 * -mag.y * cm * 2.0)
	if absf(x) < 0.05:
		ready_to_counter_x += _pn
	else:
		ready_to_counter_x = 0
	if absf(y) < 0.05:
		ready_to_counter_y += _pn
	else:
		ready_to_counter_y = 0


func _holding_against_horizontal(vx: float) -> bool:
	if vx < -THRESHOLD and x_in > 0.0:
		return true
	return vx > THRESHOLD and x_in < 0.0


func _holding_against_vertical(vz: float) -> bool:
	if vz < -THRESHOLD and y_in > 0.0:
		return true
	return vz > THRESHOLD and y_in < 0.0


## PlayerMovement.SetKinematic: snelheid 0 en zwaartekracht uit (de decompile verbergt de eigenschap; doc 6 §3.3). [A]
func _set_kinematic(b: bool) -> void:
	if b:
		_v = Vector3.ZERO
	use_gravity = not b


## PlayerMovement.RampMovement: stilstaan op een helling. [B]
func _ramp_movement(mag: Vector2) -> void:
	if grounded and on_ramp and not surfing and not crouching and not jumping \
			and reset_jump_counter >= JUMP_COUNTER_RESET_TIME and absf(x_in) < 0.05 and absf(y_in) < 0.05 \
			and not pushed and _has_footing():
		use_gravity = false
		if _v.y > 0.0:
			_v = Vector3(_v.x, 0.0, _v.z)
		elif mag.length() < 1.0:
			_v = Vector3.ZERO
		return
	use_gravity = true


## PlayerMovement.CanJump. [B]
func can_jump(ignore_aerial := false) -> bool:
	if not ready_to_jump:
		return false
	if (ignore_aerial or aerial_jumps < 1) and not grounded and not is_grinding() \
			and climb_cancel >= CLIMB_CANCEL_TICKS and not on_ladder:
		return false
	return true


func _reset_aerial_jumps() -> void:
	used_jumps = 0
	aerial_jumps = int(floorf(PlayerStats.get_stat("ExtraJumps")))


## PlayerMovement.Jump: twee impulsen (1,5 omhoog + 0,5 langs de grondnormaal), helling-tak, ladder, muur, Monke/Ninja. [B]
func _jump() -> void:
	if not can_jump(false):
		return
	use_gravity = true
	used_jumps += 1
	ready_to_jump = false
	reset_jump_counter = 0
	if not grounded or surfing:
		if not is_grinding() and climb_cancel >= CLIMB_CANCEL_TICKS:
			aerial_jumps -= 1
	var j := MASS * PlayerStats.get_stat("JumpHeight") * (1.4 if is_underwater else 1.0)
	if not on_ladder:
		if not on_ramp or is_grinding():
			if is_grinding():
				stop_rail()
			if _v.y < 0.0:
				_v = Vector3(_v.x, 0.0, _v.z)
			_add_impulse(Vector3.UP * j * 1.5)
			_add_impulse(normal_vector * j * 0.5)
		elif j > 0.0:
			_add_impulse(Vector3.UP * j * 1.5)
			# d = genormaliseerd(Vector3.right × normaal) in Unity; gespiegeld: (1,0,0) × n. [B]/[A] spiegeling
			var d := Vector3(1, 0, 0).cross(normal_vector).normalized()
			var s := _v.normalized()
			var ds := d.dot(s)
			if ds > 0.0:
				_add_impulse(Vector3.UP * j * 0.25)
			elif ds < 0.0:
				_add_impulse(normal_vector * j * 0.5)
	else:
		_add_impulse(ladder_normal * j * 2.0)
		on_ladder = false
	if climb_cancel < CLIMB_CANCEL_TICKS:
		_stop_wall_climbing()
		_add_impulse(wall_normal * j * 1.5)
	var ec := _ec()
	if ec == "Monke" or ec == "Ninja":
		var loc := Vector2(_v.dot(_right()), _v.dot(_fwd()))
		var against := (loc.x < -THRESHOLD and x_in > 0.0) or (loc.x > THRESHOLD and x_in < 0.0) \
				or (loc.y < -THRESHOLD and y_in > 0.0) or (loc.y > THRESHOLD and y_in < 0.0)
		if ec == "Ninja" and not against:
			against = _holding_against_vertical(loc.y)
		if against:
			_v = get_wish_dir() * _v.length()
		elif ec == "Monke":
			var maxs := _get_max_speed()
			var hs := get_speed_horizontal()
			var push := 10.0 if hs <= maxs else 10.0 - (hs - maxs)
			push = maxf(push, 5.0)
			var w := get_wish_dir()
			w.y = 0.0
			_v += w.normalized() * push
	jumped_time = MyTime.time
	jumped.emit()


## PlayerMovement.TryLadderMovement / LadderMovementTick: snelheid direct 11 · wensrichting, 90° om de ladder-rechts. [B]
func _ladder_movement_tick(x: float, y: float) -> void:
	var wish := _right() * x + _fwd() * y
	var ladder_right := -ladder.global_basis.x.normalized()       # Unity transform.right, gespiegeld
	var wall_vec := Basis(ladder_right, deg_to_rad(-90.0)) * wish # AngleAxis(90, right) gespiegeld [A]
	_v = wall_vec * LADDER_SPEED * (1.0 if crouch_state == 0 else 0.5)
	if grounded and _angle(wish, ladder_normal) < 50.0:
		on_ladder = false


## PlayerMovement.RefreshLadder (Ladder.OnTriggerStay). [B]
func refresh_ladder(l: Node3D) -> void:
	on_ladder = true
	ladder_normal = UnityConv.forward(l.global_basis).normalized()
	ladder = l
	var wish := _right() * x_in + _fwd() * y_in
	if feet_position().y < l.global_position.y and grounded and _angle(wish, ladder_normal) < 50.0:
		on_ladder = false
		on_ladder_last_frame = false
		return
	if reset_jump_counter > 1:
		ladder_refresh_count = 0
		return
	on_ladder = false
	on_ladder_last_frame = false


## PlayerMovement.JumpPad: v = (vx, max(vy,0), vz) + kracht; pushed 25 ticks. [B]
func jump_pad(pad: Node) -> void:
	pushed = true
	reset_push_counter = 0.0
	use_gravity = true
	var f: Vector3 = pad.get_force() if pad.has_method("get_force") else Vector3.UP * 35.0
	_v = Vector3(_v.x, maxf(_v.y, 0.0), _v.z) + f


## PlayerMovement.VerifyPosition: onder de kaart → laatste grondpositie. [B]
func _verify_position() -> void:
	if grounded:
		if grounded_object != null and is_instance_valid(grounded_object) and _tag_of(grounded_object) != TAG_IGNORE:
			last_grounded_position = global_position
		return
	if global_position.y >= _bounds_lower_y() - 10.0:
		return
	global_position = last_grounded_position
	_v = Vector3.ZERO
	_check_landing(last_grounded_position - Vector3.UP * collider_height, Vector3.UP)


func _bounds_lower_y() -> float:
	if map_bounds_lower_y > -INF:
		return map_bounds_lower_y
	if Run.stage and "build_info" in Run.stage:
		var b: Variant = Run.stage.build_info.get("bounds")
		if b is AABB and (b as AABB).size != Vector3.ZERO:
			return (b as AABB).position.y
	return -1000.0    # [O] keuze: geen kaartgrenzen bekend


# --- wand klimmen (Monke) ---

## PlayerMovement.CanWallClimb: passive WallClimb, geen afkoeling, geen tag Ignore, hoek > 60°. [B]
func _can_wall_climb(n: Vector3, collider: Object) -> bool:
	if MyTime.time < can_wall_climb_at_time:
		return false
	if _tag_of(collider) == TAG_IGNORE:
		return false
	wall_normal = n
	if not has_wall_climb:
		return false
	if absf(_relative_to_look(n)) <= WALLRUN_ATTACH_ANGLE:
		return false
	return holding_wallrun


## PlayerMovement.RelativeToLook: hoek tussen de wensrichting (+0,2 · snelheidsrichting als |v| > 3) en de normaal. [B]
func _relative_to_look(n: Vector3) -> float:
	var w := _right() * x_in + _fwd() * y_in
	if w.length() > 0.1:
		var hv := Vector3(_v.x, 0.0, _v.z)
		if hv.length() > 3.0:
			w += hv.normalized() * 0.2
	return _angle(w, n)


## PlayerMovement.WallClimbing. [B]
func _wall_climbing() -> void:
	climb_cancel = 0
	var climb := maxf(MIN_WALL_CLIMB_SPEED, current_max_speed * 1.5)
	if _v.y < climb:
		_v = Vector3(_v.x - wall_normal.x * 4.0, climb - wall_normal.y * 4.0, _v.z - wall_normal.z * 4.0)
	if not holding_wallrun:
		can_wall_climb_at_time = MyTime.time + WALL_CLIMB_COOLDOWN


func _stop_wall_climbing() -> void:
	can_wall_climb_at_time = MyTime.time + WALL_CLIMB_COOLDOWN


# --- grond ---

func _start_grounded() -> void:
	var was := grounded
	grounded = true
	ground_cancel = 0
	cancelling_grounded = false
	_reset_aerial_jumps()
	if not was:
		grounded_changed.emit(true)


func _stop_grounded() -> void:
	if grounded:
		left_ground_at_time = MyTime.time
		grounded_changed.emit(false)
	grounded = false
	grounded_object = null


## PlayerMovement.IsTouchingGround: bolcast (straal r) vanuit het midden, lengte r + h/2 + 0,1; anders straal r + h/2. [B]
func is_touching_ground() -> bool:
	var space := get_world_3d().direct_space_state
	var dist := collider_radius + collider_height * 0.5
	if _q_ground == null:
		_q_ground_s = SphereShape3D.new()
		_q_ground = PhysicsShapeQueryParameters3D.new()
		_q_ground.shape = _q_ground_s
		_q_ground.collision_mask = GROUND_MASK
		_q_ground.exclude = [get_rid()]
	if collider_radius != _q_ground_r:
		_q_ground_r = collider_radius
		_q_ground_s.radius = collider_radius
	var q := _q_ground
	q.transform = Transform3D(Basis.IDENTITY, global_position)
	q.motion = Vector3.DOWN * (dist + 0.1)
	var r := space.cast_motion(q)
	if r.size() == 2 and r[1] < 1.0:
		return true
	return not space.intersect_ray(_ground_ray(global_position, global_position + Vector3.DOWN * dist)).is_empty()


## Eén straal-vraag op GROUND_MASK zonder de speler zelf (zoals PhysicsRayQueryParameters3D.create(.., GROUND_MASK,
## [get_rid()])), hergebruikt.
func _ground_ray(from: Vector3, to: Vector3) -> PhysicsRayQueryParameters3D:
	if _q_ray == null:
		_q_ray = PhysicsRayQueryParameters3D.new()
		_q_ray.collision_mask = GROUND_MASK
		_q_ray.exclude = [get_rid()]
	_q_ray.from = from
	_q_ray.to = to
	return _q_ray


## PlayerMovement.HasFooting: straal 1,0 omlaag vanaf de voeten. [B]
## Begint 0,05 hoger: de voeten liggen precies op (of net in) de vloer en een straal van binnenuit raakt niets. [A]
func _has_footing() -> bool:
	var p := feet_position() + Vector3.UP * 0.05
	return not get_world_3d().direct_space_state.intersect_ray(_ground_ray(p, p + Vector3.DOWN * 1.05)).is_empty()


static func _angle(a: Vector3, b: Vector3) -> float:
	if a.length_squared() < 1e-12 or b.length_squared() < 1e-12:
		return 0.0
	return rad_to_deg(a.angle_to(b))


static func _tag_of(o: Variant) -> int:
	if o == null or not (o is Node) or not is_instance_valid(o):
		return 0
	var n: Node = o
	if n.has_meta("mb_tag"):
		return int(n.get_meta("mb_tag"))
	var p := n.get_parent()
	if p and p.has_meta("mb_tag"):
		return int(p.get_meta("mb_tag"))
	return 0


static func _layer_of(o: Variant) -> int:
	if o is CollisionObject3D:
		return (o as CollisionObject3D).collision_layer
	return 0


# =====================================================================================
# Natuurkundestap en botsing-callbacks
# =====================================================================================

func _physics_step() -> void:
	if is_kinematic:
		# Kinematic op een rail: MovePosition, geen zwaartekracht, geen contacten. [B] StartRail
		_dv = Vector3.ZERO
		if _kinematic_target != null:
			var tgt: Vector3 = _kinematic_target
			_v = (tgt - global_position) / _pdt
			global_position = tgt
			_kinematic_target = null
		_touching.clear()
		return
	if _kinematic_target != null:
		# MovePosition op een niet-kinematic lichaam (bv. sprong van de rail in dezelfde tick): eerst verplaatsen. [A]
		global_position = _kinematic_target
		_kinematic_target = null
	var v := _v + _dv
	_dv = Vector3.ZERO
	if use_gravity:
		v.y -= GRAVITY * _pdt
	var contacts := {}       # id -> {"collider", "points": [{"normal", "position", "sep"}]}
	# PhysX maakt de contacten op de houding aan het begin van de stap, ook als het lichaam in deze stap loskomt
	# (springen, van een rand lopen): in alle richtingen tot de som van de contact offsets (speler 0,01 + grond 0,01),
	# met de meetkundige normaal (dichtste punt → capsule). Aan een rand is die normaal schuin: de speler telt dan
	# als op een helling (on_ramp). Gemeten met MbMeter 'rand' en 'springen' (doc 11 §7). [M]
	var rc := move_and_collide(Vector3.ZERO, true, CONTACT_OFFSET * 2.0, true, 4)
	if rc:
		for j in rc.get_collision_count():
			var q := rc.get_position(j)
			_add_contact(contacts, rc.get_collider(j), rc.get_normal(j), q, _separation(q))
	velocity = v
	# Beweging met projectie op de contactvlakken (zoals de PhysX-solver met wrijving 0). Niet move_and_slide:
	# die rekt de eerste glijbeweging op tot de volle lengte (dan wordt zwaartekracht op een bijna vlakke vloer
	# een zijwaartse kruip). [A]
	var motion := v * _pdt
	for _i in 6:
		var col := move_and_collide(motion, false, safe_margin, true, 4)
		if col == null:
			break
		var rem := col.get_remainder()
		for j in col.get_collision_count():
			var n := col.get_normal(j)
			_add_contact(contacts, col.get_collider(j), n, col.get_position(j))
			var rn := rem.dot(n)
			if rn < 0.0:
				rem -= n * rn
		motion = rem
		if motion.length_squared() < 1e-12:
			break
	# snelheid langs de contactnormalen weghalen (wrijving 0, stuiteren 0) [A]; een contact op afstand sep laat
	# nog sep/dt naar het oppervlak toe (speculatief contact in PhysX) [A]
	for id in contacts:
		var col: Object = contacts[id]["collider"]
		if col is Area3D:
			continue
		for pt in contacts[id]["points"]:
			var n: Vector3 = pt["normal"]
			var vn := v.dot(n)
			var allow := maxf(float(pt["sep"]), 0.0) / _pdt
			if vn < -allow:
				v -= n * (vn + allow)
	_v = v
	# OnCollisionEnter / OnCollisionStay
	var now := {}
	for id in contacts:
		now[id] = true
		var entry: Dictionary = contacts[id]
		if _touching.has(id):
			_on_collision_stay(entry["collider"], entry["points"])
		else:
			_on_collision_enter(entry["collider"], entry["points"])
	_touching = now


func _add_contact(contacts: Dictionary, collider: Object, n: Vector3, p: Vector3, sep := 0.0) -> void:
	if collider == null:
		return
	var id := collider.get_instance_id()
	if not contacts.has(id):
		contacts[id] = {"collider": collider, "points": []}
	contacts[id]["points"].append({"normal": n, "position": p, "sep": sep})


## Afstand van een punt tot de capsule (negatief = erin): afstand tot de middellijn min de straal.
func _separation(q: Vector3) -> float:
	var half := maxf(collider_height * 0.5 - collider_radius, 0.0)
	var c := global_position
	return Vector3(c.x, clampf(q.y, c.y - half, c.y + half), c.z).distance_to(q) - collider_radius


## PlayerMovement.OnCollisionEnter: eerste contact; landen. [B]
func _on_collision_enter(collider: Object, points: Array) -> void:
	if not (_layer_of(collider) & GROUND_MASK):
		return
	var n: Vector3 = points[0]["normal"]
	var p: Vector3 = points[0]["position"]
	if _angle(Vector3.UP, n) >= MAX_SLOPE_ANGLE:
		return
	surface = 0
	if not grounded:
		on_ramp = _angle(Vector3.UP, n) > 1.0
		grounded_object = collider
		_start_grounded()
		normal_vector = n
		if crouch_state != 0 and on_ramp and get_speed_horizontal() > SLIDE_THRESHOLD_SPEED and crouch_state != 2:
			_start_slide()
		just_landed = true
		just_landed_counter = 0
		landed_at_time = MyTime.time
	_check_landing(p, n)
	fall_speed = 0.0


## PlayerMovement.OnCollisionStay: vloer, muur-klim, steile helling. [B]
func _on_collision_stay(collider: Object, points: Array) -> void:
	if not (_layer_of(collider) & GROUND_MASK):
		return
	for pt in points:
		var raw: Vector3 = pt["normal"]
		var n := Vector3(raw.x, absf(raw.y), raw.z)
		var ang := _angle(Vector3.UP, n)
		if absf(90.0 - ang) < 0.1:
			last_touched_wall_time = MyTime.time
		if ang < MAX_SLOPE_ANGLE:
			var cp: Vector3 = pt["position"]
			if cp.y <= global_position.y:
				on_ramp = ang > 1.0
				grounded_object = collider
				_start_grounded()
				normal_vector = n
				if crouch_state != 0 and get_speed_horizontal() > SLIDE_THRESHOLD_SPEED and crouch_state != 2:
					_start_slide()
		elif _can_wall_climb(n, collider) and (_is_wall(n) or _is_surf(n)):
			_wall_climbing()
		elif _is_surf(n):
			if crouch_state != 0 and absf(fall_speed) > 4.0 and crouch_state != 2:
				_start_slide()
			normal_vector = n
			surfing = true
			cancelling_surf = false
			surf_cancel = 0


func _is_surf(n: Vector3) -> bool:
	var a := _angle(Vector3.UP, n)
	return a < 89.0 and a > MAX_SLOPE_ANGLE


func _is_wall(n: Vector3) -> bool:
	return absf(90.0 - _angle(Vector3.UP, n)) < 0.1


## PlayerMovement.CheckLanding: A_Landed als de afzet ≥ 0,55 s geleden is en v·n < −3. [B]
func _check_landing(point: Vector3, n: Vector3) -> void:
	if left_ground_at_time + LANDING_MIN_AIRTIME > MyTime.time:
		return
	var d := last_velocity.dot(n)
	if d < -3.0:
		var fs := absf(fall_speed)
		landed.emit(fs)
		if health and health.has_method("on_player_landed"):
			health.on_player_landed(fs)
		if camera_rig and camera_rig.has_method("on_player_landed"):
			camera_rig.on_player_landed(fs)
	if d < -12.0 and sfx and sfx.has_method("landed_smoke"):
		sfx.landed_smoke(point, fall_speed)


# =====================================================================================
# Rails (DetectRails + PlayerMovement StartRail/RailMovement/StopRail) [B] doc 6 §3.7
# =====================================================================================

## DetectRails.FixedUpdate: bol op laag Trigger (13), straal 1,75 · r, midden r·1,75·0,5 boven de voeten. [B]
func _detect_rails() -> void:
	if is_grinding() or dead:
		return
	if not _rails_close():
		return
	var radius := collider_radius * 1.75
	var center := feet_position() + Vector3.UP * radius * 0.5
	if _q_rails == null:
		_q_rails_s = SphereShape3D.new()
		_q_rails = PhysicsShapeQueryParameters3D.new()
		_q_rails.shape = _q_rails_s
		_q_rails.collision_mask = 1 << 13        # whatIsRails 8192 [B] DetectRails/Player.json
		_q_rails.collide_with_areas = true
		_q_rails.collide_with_bodies = true
		_q_rails.exclude = [get_rid()]
	if radius != _q_rails_r:
		_q_rails_r = radius
		_q_rails_s.radius = radius
	var q := _q_rails
	q.transform = Transform3D(Basis.IDENTITY, center)
	for hit in get_world_3d().direct_space_state.intersect_shape(q, 10):
		var col: Object = hit.get("collider")
		if col == null or not col.has_meta("mb_rail"):
			continue
		var r: Node = col.get_meta("mb_rail")
		if is_instance_valid(r) and r.has_method("is_valid") and r.is_valid() and not r.is_on_cooldown():
			start_rail(r)
			return


## Is er een rail binnen RAIL_NEAR van de speler? Zo niet, dan zou de bol van DetectRails toch niets vinden.
func _rails_close() -> bool:
	var tree := get_tree()
	var n := tree.get_node_count_in_group("mb_rail")
	if n == 0:
		_rails_n = 0
		return false
	_rails_age += 1
	if n != _rails_n or _rails_age >= RAILS_REFRESH:
		_rails_n = n
		_rails_age = 0
		_rails_near.clear()
		for r in tree.get_nodes_in_group("mb_rail"):
			var sp: Variant = r.get("spline")
			if sp == null:
				continue
			r.length()                         # Rail._sync: de spline staat in wereldruimte op de plek van zijn node
			var lo := Vector3(INF, INF, INF)
			var hi := Vector3(-INF, -INF, -INF)
			for c: Array in sp.curves:
				for pt: Vector3 in c:
					lo = lo.min(pt)
					hi = hi.max(pt)
			if lo.x <= hi.x:
				_rails_near.append(AABB(lo, hi - lo).grow(RAIL_NEAR))
	var at := global_position
	for box in _rails_near:
		if box.has_point(at):
			return true
	return false


## PlayerMovement.StartRail. [B]
func start_rail(r: Node) -> void:
	rail = r
	can_jump_off_rail_time = MyTime.time + _pdt
	rail_speed = maxf(current_max_speed * 1.5, _v.length())
	progress = r.closest_t(global_position)
	rail_direction = -1.0 if r.tangent_at(progress).dot(_v) < 0.0 else 1.0
	rail_offset_timer = 0.0
	rail_offset = global_position - _rail_position()
	rail_offset_start = rail_offset
	is_kinematic = true
	grind_toggled.emit(true)


## PlayerMovement.StopRail: kinematic uit, rail 0,5 s afkoeling, v = railSpeed · tangent + 5 omhoog. [B]
func stop_rail() -> void:
	if not is_grinding():
		rail = null
		return
	is_kinematic = false
	rail.cooldown(self)
	_stop_grounded()
	var t := progress
	if t >= 1.0:
		t = 0.99
	elif t <= 0.0:
		t = 0.01
	var tan: Vector3 = (rail.tangent_at(t) * rail_direction).normalized()
	_v = tan * rail_speed + Vector3.UP * 5.0
	rail = null
	grind_toggled.emit(false)


## PlayerMovement.RailMovement: constante snelheid langs de spline; offset in 0,15 s weggewerkt. [B]
func _rail_movement() -> void:
	var len: float = rail.length()
	if len <= 0.0:
		stop_rail()
		return
	progress = clampf(_pdt * (rail_speed / len) * rail_direction + progress, 0.0, 1.0)
	if (progress >= 1.0 and rail_direction > 0.0) or (progress <= 0.0 and rail_direction < 0.0):
		stop_rail()
		return
	if rail_offset_timer < 1.0:
		rail_offset_timer = clampf(_pfd / RAIL_LERP_TIME + rail_offset_timer, 0.0, 1.0)
		rail_offset = rail_offset_start.lerp(Vector3.ZERO, rail_offset_timer)
	_kinematic_target = _rail_position() + rail_offset
	if MyTime.time > can_jump_off_rail_time and jumping:
		_jump()


## PlayerMovement.GetRailPosition: spline(progress) + omhoog · (midden − voeten). [B]
func _rail_position() -> Vector3:
	return rail.position_at(progress) + Vector3.UP * collider_height * 0.5


# =====================================================================================
# Interactie (DetectInteractables) [B]
# =====================================================================================

## Dichtstbijzijnde interactable binnen 5 m met can_interact(player). [B] FixedUpdate
## Afstand: van het midden van de speler tot het dichtstbijzijnde punt van de collider van het object, zoals
## OverlapSphere + Collider.ClosestPoint (interact_range.gd) [B]; gemeten in het origineel, docs/11 §11b [M].
func _detect_interactables() -> void:
	var best: Node = null
	var best_d := INF
	if not dead and playing:
		var t_new := Time.get_ticks_usec() if ir_check else 0
		var gp := global_position
		var grp := get_tree().get_nodes_in_group("interactable")
		_ir_ticks += 1
		if _ir_ticks >= IR_REBUILD_TICKS or gp.distance_to(_ir_p0) > IR_MARGIN or grp != _ir_group:
			_ir_build(grp, gp)
		for n in _ir_cand:
			if not is_instance_valid(n) or not n.has_method("can_interact"):
				continue
			# snel overslaan, zelfde uitkomst: verder dan INTERACT_RANGE van de omhullende bol van de colliders geeft
			# InteractRange.distance() toch INF (dezelfde vergelijking, interact_range.gd); zo kost een verre kist of pot
			# per tik één afstand in plaats van ~10 opzoekingen
			var c: Variant = _ir_cache.get(n)
			if c == null:
				c = _ir_entry(n)
			if c is Array and is_instance_valid(c[0]) \
					and (c[0] as Node3D).global_position.distance_to(gp) - float(c[1]) > INTERACT_RANGE:
				continue
			var d := _interact_distance(n)
			if d > INTERACT_RANGE or d >= best_d:
				continue
			if not n.can_interact(self):
				continue
			best = n
			best_d = d
		if ir_check:
			var t_old := Time.get_ticks_usec()
			ir_check_us_new += t_old - t_new
			var ref := _ir_pick_all(get_tree().get_nodes_in_group("interactable"), gp)
			ir_check_us_old += Time.get_ticks_usec() - t_old
			ir_check_ticks += 1
			ir_check_cand += _ir_cand.size()
			if best != null:
				ir_check_hits += 1
			if ref[0] != best or float(ref[1]) != best_d:
				ir_check_diffs += 1
	ir_best_d = best_d
	if best != current_interactable:
		if is_instance_valid(current_interactable):
			InteractOutline.stop(current_interactable)       # BaseInteractable.StopHover: outline weg [B]
			if current_interactable.has_method("stop_hover"):
				current_interactable.stop_hover(self)
		current_interactable = best
		if best:
			InteractOutline.start(best)                      # BaseInteractable.StartHover: witte outline [B]
			if best.has_method("start_hover"):
				best.start_hover(self)
	var text := ""
	if best and best.has_method("prompt_text"):
		text = str(best.prompt_text())
	if text != _last_prompt:
		_last_prompt = text
		Events.interact_prompt.emit(text)


## De kandidatenlijst voor _detect_interactables (zie IR_MARGIN). Eruit: alleen wat met een vaste plek en bekende straal
## verder dan INTERACT_RANGE + IR_MARGIN (+ IR_EPS) van gp staat; zolang de speler binnen IR_MARGIN van gp blijft, is het
## daar dus verder dan INTERACT_RANGE en had de volle lus het overgeslagen.
func _ir_build(grp: Array, gp: Vector3) -> void:
	_ir_group = grp
	_ir_p0 = gp
	_ir_ticks = 0
	_ir_cand.clear()
	if _ir_tpos.size() > 4096:
		_ir_tpos.clear()                     # oude stages
	var lim := INTERACT_RANGE + IR_MARGIN + IR_EPS
	for n in grp:
		if not is_instance_valid(n) or not n.has_method("can_interact"):
			continue
		var c: Variant = _ir_cache.get(n)
		if c == null:
			c = _ir_entry(n)
		if c is Array and is_instance_valid(c[0]):
			var tg: Node3D = c[0]
			if not _ir_moving.has(tg):
				var tp := tg.global_position
				var was: Variant = _ir_tpos.get(tg)
				if was != null and was != tp:
					_ir_moving[tg] = true            # bewogen: voortaan altijd kandidaat
				else:
					_ir_tpos[tg] = tp
					if tp.distance_to(gp) - float(c[1]) > lim:
						continue
		_ir_cand.append(n)


## De volle lus zoals vóór de kandidatenlijst (de maat voor ir_check): [best, best_d]. Met _ir_entry_ref (de oude regel,
## zonder geheugen en zonder "nooit"), zodat de toets ook de nieuwe overslaan-regels van _ir_entry nakijkt.
func _ir_pick_all(grp: Array, gp: Vector3) -> Array:
	var best: Node = null
	var best_d := INF
	for n in grp:
		if not is_instance_valid(n) or not n.has_method("can_interact"):
			continue
		var c: Variant = _ir_entry_ref(n)
		if c is Array and is_instance_valid(c[0]) \
				and (c[0] as Node3D).global_position.distance_to(gp) - float(c[1]) > INTERACT_RANGE:
			continue
		var d := _interact_distance(n)
		if d > INTERACT_RANGE or d >= best_d:
			continue
		if not n.can_interact(self):
			continue
		best = n
		best_d = d
	return [best, best_d]


## _ir_entry zoals vóór 19-10 (zonder _ir_cache): [target, straal], false of null.
func _ir_entry_ref(n: Node) -> Variant:
	if n.has_method("interact_distance"):
		return false
	var tg: Variant = n.get("target")
	if not (tg is Node3D) or not is_instance_valid(tg):
		return false
	var key: String = InteractRange.META + "_r"
	if not (tg as Node3D).has_meta(key):
		return null
	return [tg, float((tg as Node3D).get_meta(key))]


## [target, straal van de omhullende bol] voor het snel overslaan in _detect_interactables; false = nooit overslaan
## (eigen interact_distance of geen target); null = straal nog niet bekend (InteractRange rekent hem bij de eerste
## echte afstand uit), dan de volgende tik opnieuw.
func _ir_entry(n: Node) -> Variant:
	if _ir_cache.size() > 4096:
		_ir_cache.clear()                    # oude stages; wordt vanzelf weer gevuld
	if n.has_method("interact_distance"):
		_ir_cache[n] = false
		return false
	var tg: Variant = n.get("target")
	if not (tg is Node3D) or not is_instance_valid(tg):
		_ir_cache[n] = false
		return false
	var key: String = InteractRange.META + "_r"
	if not (tg as Node3D).has_meta(key):
		# vindt het spel dit object nooit (colliders, maar een andere tag of laag: de Charge Shrine), dan geeft
		# InteractRange.distance() altijd INF [B] interact_range.gd; straal -INF = afstand - straal is INF: altijd overslaan
		if not InteractRange.shapes_of(tg).is_empty() and (int((tg as Node3D).get_meta("mb_tag", 0)) != InteractRange.TAG_INTERACTABLE
				or ((InteractRange.MASK >> int((tg as Node3D).get_meta("mb_layer", 0))) & 1) == 0):
			var never := [tg, -INF]
			_ir_cache[n] = never
			return never
		return null
	var e := [tg, float((tg as Node3D).get_meta(key))]
	_ir_cache[n] = e
	return e


func _interact_distance(n: Node) -> float:
	if n.has_method("interact_distance"):
		return float(n.interact_distance(global_position))
	var tg: Variant = n.get("target")
	if tg is Node3D and is_instance_valid(tg):
		var dc: float = InteractRange.distance(tg, global_position)
		if dc >= 0.0:
			return dc
	# geen collider in de export (of een testobject): tot interact_position() [A]
	var p: Vector3
	if n.has_method("interact_position"):
		p = n.interact_position()
	elif n.get_parent() is Node3D:
		p = (n.get_parent() as Node3D).global_position
	else:
		return INF
	return global_position.distance_to(p)


## DetectInteractables.TryInteract: niet tijdens een scherm of teleport. [B]
func _try_interact() -> void:
	if MyTime.paused or is_teleporting:
		return
	if not is_instance_valid(current_interactable):
		current_interactable = null
		return
	var it := current_interactable
	it.interact(self)
	Events.interacted.emit(str(it.name).trim_prefix("mb_"))
	if not is_instance_valid(it) or not it.is_inside_tree():
		current_interactable = null


# =====================================================================================
# MyPlayer: aankomst, schade, dood
# =====================================================================================

## Stage plaatst de speler (global_position = spawnpunt) en vuurt player_spawned: zet de voeten op het punt.
## Aankomst (SpawnPlayerPortal, doc 4 §3.5): 4,0 s geen invoer en geen MovementTick, tot de klokken lopen. [B]
func _on_player_spawned(p: Node) -> void:
	if p != self:
		return
	teleport_to(global_position)
	last_grounded_position = global_position
	if Run.stage and "build_info" in Run.stage:
		var d: Variant = Run.stage.build_info.get("spawn_direction")
		if d is Vector3:
			set_spawn_direction_vector(d, 0.0)
	playing = false
	if camera_rig:
		camera_rig.camera_state = 0


func _on_stage_timers_started() -> void:
	playing = true          # GameManager.StartPlaying [B]
	if camera_rig:
		camera_rig.camera_state = 1


## MyPlayer.OnDamage (A_TakeDamage): terugslag en 0,15 s geen botsing met vijanden. [B]
## DetectRails.OnDamage: schade stopt het grinden. [B]
func on_damaged(dc: Dictionary, _shield_hit: bool) -> void:
	var kb := float(dc.get("knockback", 0.0))
	if kb > 0.0:
		var dir: Vector3 = dc.get("direction", Vector3.ZERO)
		push_player(dir * kb)
		collision_mask &= ~ENEMY_LAYER_BIT
		_invincible = true
		_damage_cooldown_over_at = MyTime.time + 0.15
	if is_grinding():
		stop_rail()


## PlayerInput.OnPlayerDied + PlayerRenderer.OnDeath + GameManager.OnDied → DoDeathAnimation. [B]
func _on_player_died() -> void:
	if dead:
		return
	dead = true
	x_in = 0.0
	y_in = 0.0
	jumping = false
	crouching = false
	move_h = 0.0
	move_v = 0.0
	in_jumping = false
	Events.interact_prompt.emit("")
	_last_prompt = ""
	if renderer and renderer.has_method("on_death"):
		renderer.on_death()
	var seq := DeathSequence.new()
	seq.player = self
	seq.name = "DeathSequence"
	add_child(seq)


func _on_pause_changed(paused: bool) -> void:
	_capture_mouse(not paused and not dead)


func _capture_mouse(on: bool) -> void:
	if DisplayServer.get_name() == "headless":
		return
	# meet-runs met een venster (meter.gd, foto's): de muis niet vangen, anders zit megakips muis vast in dat venster
	var args := OS.get_cmdline_user_args()
	if "--measure" in args or "--meter" in args:
		return
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if on else Input.MOUSE_MODE_VISIBLE


## GameManager.DoDeathAnimation (doc 4 §8.1, code GameManager <DoDeathAnimation>d__41) [B]:
## 0,1 s wachten, MyTime.Pause, doodcamera; dan 2,0 s (Unity-tijd) valt het model 90° om (InPower 5)
## om een punt 0,2 boven de voeten en de vooruit-as van het model; daarna het sterfscherm.
## Hier: daarna Run.end_run(false) → Events.game_over (de UI toont het sterfscherm, ~5,3 s na de dood).
class DeathSequence extends Node:
	var player: Node = null
	var _t := 0.0
	var _phase := 0
	var _fall := 0.0
	var _point := Vector3.ZERO
	var _axis := Vector3.FORWARD
	var _radius := Vector3.ZERO
	var _rot0 := Basis.IDENTITY

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS

	func _process(delta: float) -> void:
		if not is_instance_valid(player):
			queue_free()
			return
		match _phase:
			0:
				_t += delta
				if _t >= 0.1:
					_phase = 1
					var r: Node3D = player.renderer
					if r.has_method("reset_material"):
						r.reset_material()
					MyTime.pause()
					if player.camera_rig and player.camera_rig.has_method("death_camera"):
						player.camera_rig.death_camera()
					_point = player.feet_position() + Vector3.UP * 0.2
					_axis = UnityConv.forward(r.global_basis).normalized()
					_radius = r.global_position - _point
					_rot0 = r.global_basis
			1:
				_fall = minf(_fall + delta / 2.0, 1.0)
				var e := clampf(pow(_fall, 5.0), 0.0, 1.0)            # Easing.InPower(t, 5)
				var ang := deg_to_rad(e * 90.0)
				var q := Basis(_axis, -ang)                            # Unity AngleAxis gespiegeld [A]
				var r: Node3D = player.renderer
				r.global_position = _point + q * _radius
				r.global_basis = q * _rot0
				if _fall >= 1.0:
					_phase = 2
					Run.end_run(false)
					queue_free()
