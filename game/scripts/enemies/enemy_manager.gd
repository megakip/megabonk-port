extends Node
## EnemyManager: alle vijanden van een stage, data-georiënteerd (CONTRACTS.md "Vijanden → anderen").
## Bron: S/Managers/EnemyManager.c, S/Actors/Enemies/Enemy.c, C/Actors/Enemies/EnemyMovementRb.c,
## doc 2 (vijanden en spawnen), doc 6 §5 (de vijand-lus) en doc 7 (aanvallen en bazen).
##
## Opbouw
##  - Eén "slot" per vijand-object uit de pool (max 700, PoolManager.maxNumEnemiesPooled); gegevens in arrays.
##    Een id is (generatie << 10) | slot, zodat een oud id na hergebruik niet meer geldt.
##  - Elke vaste stap (50 Hz, EnemyManager.FixedUpdate): debuff-tik (elke 0,5 s), Enemy.MyFixedUpdate per vijand,
##    SummonerController.Tick, dan de "natuurkunde": verplaatsen, grond volgen (map.ground_height), duwen,
##    aanraking met de speler, en het ruimtelijk raster voor query_sphere/nearest.
##  - Tekenen per beeld (enemy_render.gd): MultiMesh per (soort, frame).
##  - Geen natuurkunde-lichamen per vijand. Wat het origineel aan Rigidbody-botsingen deed, is hier nagebootst [A]:
##    vijanden duwen elkaar uit elkaar (massa-verhouding), lopen niet door de speler en klimmen tegen een
##    hogere rand op met 8 m/s (EnemyMovementRb.TryClimbWall).

signal enemy_released(enemy_id: int, position: Vector3)   # Enemy.A_EnemyReleasedFromPool
signal stage_boss_died                         # EnemyManager.A_StageBossDied
signal new_enemy_type(enemy_data_name: String) # nieuwe vijandsoort in de gewone stroom (doc 2 §2.4)
signal swarm_started                           # SummonerController.A_SwarmStarted
signal miniboss_spawned(enemy_data_name: String)  # SummonerController.A_MiniBoss

const EnemyTypes := preload("res://scripts/enemies/enemy_types.gd")
const Scaling := preload("res://scripts/enemies/enemy_scaling.gd")
const SpawnPositions := preload("res://scripts/enemies/spawn_positions.gd")
const Summoners := preload("res://scripts/enemies/summoners.gd")
const AttackController := preload("res://scripts/enemies/special_attack_controller.gd")
const RenderScript := preload("res://scripts/enemies/enemy_render.gd")
const FxScript := preload("res://scripts/enemies/enemy_fx.gd")
const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const QUALITY := preload("res://scripts/core/quality.gd")      # max_enemies (LOW_END, megakip 24-10)
const ENEMY_DAMAGE_FX := preload("res://scripts/fx/enemy_damage_fx.gd")
const U := preload("res://scripts/enemies/enemy_util.gd")
const Obstacles := preload("res://scripts/enemies/enemy_obstacles.gd")   # botsing met bomen, rotsen, ... (laag Object)
const MapGrid := preload("res://scripts/map/map_grid.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): tijd van de vijanden-tik en -beeld

const MAX_ALIVE := 550                 # EnemyManager.GetNumMaxEnemies (0x226) [B]
const MAX_POOLED := 700                # EnemyManager.maxNumEnemiesPooled [B]
const SLOT_BITS := 10
const SLOT_MASK := 1023
const GRAVITY := 19.62                 # project.godot / Unity Physics.gravity
const DEBUFF_TICK := 0.5               # DebuffUtility.debuffTicksPerSecond = 2 [B]
const KNOCKBACK_CONSTANT := 10.0       # EnemyMovementRb.knockbackConstant [B]
const MAX_KNOCKBACK := 5.0             # EnemyMovementRb.maxKnockback [B]
const MAX_BOSS_KNOCKBACK := 2.25       # EnemyMovementRb.maxBossKnockback [B]
const KNOCKBACK_RESET := 2.5           # EnemyMovementRb.knockbackResetSpeed [B]
const CONTACT_COOLDOWN := 0.3          # MyPlayer.enemyAttackCooldown [B]
const CONTACT_KNOCKBACK := 3.0         # EnemyData.GetKnockback [B]
const DEFAULT_TELEPORT_TIME := 0.75    # Enemy.defaultTeleportTime [B]
const BOSS_TELEPORT_TIME := 2.0        # Enemy.bossTeleportTime [B]
const TELEPORT_DISTANCE := 75.0        # GameManager.GetEnemyTeleportDistance [B]
const FLASH_TIME := 0.08               # Enemy.flashTime [B]
const FLASH_INTERVAL := 0.14           # Enemy.flashInterval [B]
const DISSOLVE_TIME := 0.3             # EnemyDissolve (doc 6 §5.3) [B]
const DESPAWN_SINK_TIME := 0.75        # Enemy.<Despawn>d__111 (doc 2 §2.7) [B]
const CLIMB_SPEED := 8.0               # EnemyMovementRb.TryClimbWall: vy = 8 [B]
const PLAYER_RADIUS := 0.6             # Player CapsuleCollider (D/_hierarchy/level2/Player.json) [B]
const PLAYER_HEIGHT := 3.0             # idem [B]
const PLAYER_MASS := 60.0              # idem [B]
const CONTACT_SKIN := 0.05             # [A] aanraking boven SEP_FULL_MAX vijanden (plek na de stap + deze marge)
## Speler-vijand: een contact (voor de solver én de aanraking, OnCollisionStay) als de opening aan het begin van de stap
## kleiner is dan dit: PhysX contactOffset 0,01 per collider, samen 0,02 [B] PhysicsManager m_DefaultContactOffset.
## Gemeten [M] geluid_aegis_lang (Athena, 4 goblins lopen aan): contact in de stap waarin de opening aan het begin onder
## 0,02 komt, de klap (Stay) een stap later. (Met de oude solver was 0,005 gekozen voor Calcium; met PGS geeft 0,02 dezelfde
## scheve ring en Calcium 4 x Skating, origineel 4-8.)
const CONTACT_OFFSET := 0.02
## Boven SEP_FULL_MAX vijanden (eenvoudige solver): de oude marge, gekozen op meting met die solver [A] [M] duwen, Calcium.
const CONTACT_OFFSET_MANY := 0.005
const SPEC_REACH := 0.25               # snelheid-contacten met de speler: zo ver voorbij CONTACT_SKIN nog bekijken (m)
const MAX_DEPENETRATION := 0.2         # [A] Unity maxDepenetrationVelocity 10 m/s × 0,02 s
## Van een indringing aan het begin van de stap gaat per stap dit deel weg, als plaats en niet als snelheid (PhysX: de
## terugduw-snelheid geldt alleen in de plaats-rondes, zie _solve_contacts) [M] duwen_test: speler-goblin 0,010 -> 0,002
## -> 0,0004 m, de snelheden na het contact precies volledig inelastisch (1,42 m/s bij één goblin); scheve ring, paar 0-1:
## 2,1730 -> 2,1943 -> 2,1995 -> 2,2002 m.
const CONTACT_DEPENETRATE := 0.8
## Vijand-vijand: alleen een contact als de opening aan het begin van de stap kleiner is (PhysX: contactOffset 0,01 per
## collider, samen 0,02 [B] PhysicsManager m_DefaultContactOffset). Gemeten: 4,6 cm geen contact, de goblins schuiven
## 2,7 cm in elkaar [M] scheve ring.
const PAIR_OFFSET := 0.02
const SPIDER_ENAME := 22               # EEnemy.BoomerSpider: EnemyBehaviour (springt op < 5 m) [B]

# levensfase van een slot
const L_FREE := 0
const L_ALIVE := 1
const L_DYING := 2       # opgelost wordend (EnemyDissolve, 0,3 s)
const L_DESPAWN := 3     # wegzakkend skelet (Despawn-coroutine, 0,75 s)
const L_EXPLODE := 4     # BoomerSpider die opzwelt (EffectManager.ExploderDeath, 0,75 s)
# EEnemyState
const ST_DEFAULT := 0
const ST_TELEPORTING := 1
const ST_IDLE := 2
const ST_FOLLOW := 3
# EDebuff
const DB_POISON := 1
const DB_FREEZE := 2
const DB_BURN := 4
const DB_STUN := 8
const DB_ECHO := 16
const DB_BLOODMARK := 64
const DEBUFF_NAMES := {"Poison": 1, "Freeze": 2, "Ice": 2, "Burn": 4, "Fire": 4, "Stun": 8, "Echo": 16,
	"Bloodmark": 64}

# raster
const CELL := 4.0
const GW := 80
const SMALL_RADIUS := 2.0

var types: EnemyTypes = null
var spawn_positions: SpawnPositions = null
var summoner_controller = null
var renderer: Node3D = null
var fx: Node3D = null
var _attacks_root: Node3D = null
var stage_timeline := {}
var running := false
var map_flag_value := 0
var stage_duration := 600.0

# --- per slot ---
var life := PackedByteArray()
var gen := PackedInt32Array()
var tidx := PackedInt32Array()
var flags := PackedInt32Array()
var state := PackedByteArray()
var pos := PackedVector3Array()
var prev_pos := PackedVector3Array()
var vel := PackedVector3Array()
var des_vel := PackedVector3Array()
var kb := PackedVector3Array()
var vy := PackedFloat32Array()
var fly_knock := PackedFloat32Array()
var yaw := PackedFloat32Array()
var des_yaw := PackedFloat32Array()
var can_rotate := PackedByteArray()
var hp := PackedFloat64Array()
var max_hp := PackedFloat64Array()
var scl := PackedFloat32Array()
var radius := PackedFloat32Array()
var height := PackedFloat32Array()
var root_off := PackedFloat32Array()     # middelpunt boven de grond als de capsule erop staat
var cc_y := PackedFloat32Array()
var mass := PackedFloat32Array()
var flying := PackedByteArray()
var is_boss := PackedByteArray()
var next_step := PackedFloat64Array()
var dist := PackedFloat32Array()
var offset_bias := PackedVector3Array()
var stored_speed := PackedFloat32Array()
var next_speed := PackedFloat64Array()
var speed_mult := PackedFloat32Array()
var kb_max_sqr := PackedFloat32Array()
var extra_kb := PackedFloat32Array()
var tp_phase := PackedByteArray()        # 0 geen, 1 zakken, 2 opkomen
var tp_t := PackedFloat32Array()
var tp_to := PackedVector3Array()
var tp_time := PackedFloat32Array()
var sink := PackedFloat32Array()
var tp_threshold := PackedFloat32Array()
var tp_interval := PackedFloat32Array()
var next_tp_check := PackedFloat64Array()
var last_tp_time := PackedFloat64Array()
var next_verify := PackedFloat64Array()
var despawn_at := PackedFloat64Array()
var contact_next := PackedFloat64Array()
var contact_seen := PackedInt32Array()   # laatste contact-tik met de speler (OnCollisionStay pas vanaf de tweede tik)
var _contact_tick := 0
var summoner_of := PackedInt32Array()
var spawned_at := PackedFloat64Array()
var anim_t0 := PackedFloat64Array()
var flash_until := PackedFloat64Array()
var ready_flash := PackedFloat64Array()
var dissolve := PackedFloat32Array()
var life_t := PackedFloat32Array()
var climbing := PackedByteArray()
var next_climb := PackedFloat64Array()
var random_offset := PackedFloat32Array()
var min_stay := PackedFloat32Array()
var max_stay := PackedFloat32Array()
var invulnerable := PackedByteArray()
var allow_attacks := PackedByteArray()
var death_called := PackedByteArray()
var debuff_mask := PackedInt32Array()
var echo_damage := PackedFloat64Array()
var debuffs: Array = []                  # slot → Dictionary EDebuff → {ticks, stacks, dc, can_damage, stored}
var debuff_queue: Array = []             # slot → Dictionary EDebuff → {duration, stacks, dc}
var debuff_counts: Array = []            # slot → Dictionary (Stun/Freeze-teller, cap 15)
var attack_ctrl: Array = []              # slot → SpecialAttackController of null
var has_ctrl := PackedByteArray()        # slot → 1 als attack_ctrl[slot] niet null is (voor de Rust-kern)
var spider_scale0 := PackedFloat32Array()
var is_spider := PackedByteArray()
var has_queue := PackedByteArray()
var runs := PackedByteArray()            # rent weg (isRunningFromPlayer of minStayAtDistance)
var sucked := PackedByteArray()          # EnemyMovementRb.State.Sucked (zwart gat)
var suck_target := PackedVector3Array()
var suck_time := PackedFloat32Array()
var hit_dc: Dictionary = {}             # de DamageContainer van de klap die enemy_hit_source nu meldt (anders leeg)
var suck_node: Dictionary = {}          # plek -> het zwarte gat (Node3D): het doel is zijn plek van dit moment (suckTarget)
var anim_clock := 0.0                    # klok van AnimatedMesh; staat stil bij tijdstop
var _time_freeze_until := 0.0
var _frozen := false                     # deze vaste stap een tijdstop: alle vijanden kinematic (Enemy.Freeze)
var obstacles = null                     # enemy_obstacles.gd: vormvragen aan Jolt tegen laag Object
var obj_shape: Array = []                # slot → capsule-RID (straal, hoogte) voor obstacles.resolve
var obj_shape_id := PackedInt64Array()   # slot → id van die RID (de Rust-kern doet resolve zelf)
var on_obj := PackedByteArray()          # staat deze tik op een object (geen val, niet naar de tegel trekken)
var _curses_at_stage_start := 0

var alive := PackedInt32Array()          # alle bezette slots (ook stervend), in willekeurige volgorde
var alive_index := PackedInt32Array()
var free_slots := PackedInt32Array()
var num_enemies := 0                     # EnemyManager.numEnemies: + bij spawn, − bij terug naar de pool
var num_alive := 0                       # zonder stervende
var wave_enemies := {}                   # oproeper-id → aantal
var stage_bosses: Array = []             # ids met vlag StageBoss
var stage_boss_is_dead := false
var deaths := 0
var _pending_release := PackedInt32Array()
var _next_debuff_tick := 0.0
var _dead_y := -110.0                    # MapInfo.DespawnEnemyHeight + 1 (zonder kaart −100 − 10 + 1)

# --- raster ---
var cell_head := PackedInt32Array()
var cell_next := PackedInt32Array()
var cell_rmax := PackedFloat32Array()    # grootste straal in de cel (alleen geldig als de cel bezet is)
var occupied := PackedInt32Array()
var far_list := PackedInt32Array()
var big_list := PackedInt32Array()
var grid_ox := 0.0
var grid_oz := 0.0
var _px := PackedFloat32Array()
var _pz := PackedFloat32Array()
var _sep_x := PackedFloat32Array()
var _sep_z := PackedFloat32Array()
var _vc_x := PackedFloat32Array()     # snelheidscorrectie uit de botsing (naar elkaar toe = 0), geldt 2 tikken
var _vc_z := PackedFloat32Array()
var _vc_t := PackedInt32Array()       # _sep_tick waarin _vc gezet is
var _sep_tick := 0
var _vpairs := PackedInt32Array()     # paren in contact deze tik (voor de snelheid-solver)
var _vnorm := PackedFloat32Array()
var _vallow := PackedFloat32Array()   # per paar: toegestane nadering (opening / dt), 0 = alleen niet naar elkaar toe;
                                       # negatief = uit elkaar (terugduwen, alleen in de plaats-rondes)
var _vallow_v := PackedFloat32Array() # per paar: idem in de snelheid-ronde (zonder terugduwen)
var _vlam := PackedFloat64Array()     # per paar: opgebouwde duw (PGS; als snelheid langs de normaal, nooit < 0)
var _vm_x := PackedFloat32Array()     # correctie na de plaats-rondes: daarmee beweegt een vijand deze stap
var _vm_z := PackedFloat32Array()
var _vx := PackedFloat32Array()       # vel[i].x en .z voor de snelheid-solver (één keer per tik gevuld)
var _vz := PackedFloat32Array()
var _pc_i := PackedInt32Array()       # speler-contacten deze tik (vijand-slot, normaal speler -> vijand, toegestane nadering)
var _pc_n := PackedFloat32Array()
var _pc_b := PackedFloat32Array()
var _pc_v := PackedFloat32Array()     # idem in de snelheid-ronde (zonder terugduwen)
var _pc_lam := PackedFloat64Array()   # per speler-contact: opgebouwde duw (PGS)
var _push_pos := Vector3.ZERO         # verplaatsing van de speler door duwende vijanden (deze tik)
const SEP_FULL_MAX := 250             # tot zoveel vijanden: duwen elke tik voor alle cellen [A]
## Tot SEP_FULL_MAX vijanden: de solver van PhysX (PGS, Unity PhysicsManager m_SolverType 0) met 4 plaats-rondes en 1
## snelheid-ronde [B] (m_DefaultSolverIterations 4, m_DefaultSolverVelocityIterations 1); zie _solve_contacts.
const PGS_POS_ITERATIONS := 4
const VEL_ITERATIONS_MANY := 4         # daarboven (om en om per cel) de eenvoudige snelheid-solver, voor de snelheid
var _py := PackedFloat32Array()
var _hh := PackedFloat32Array()
var _kin := PackedByteArray()
var _sep_parity := 0
var _pairs := PackedInt32Array()

# --- speler (per vaste stap) ---
var _player: Node = null
var _pcenter := Vector3.ZERO
var _pvel := Vector3.ZERO
var _speed_factor := 1.0
var _max_speed := 90.0
var _map: Node = null
var _slow_until := 0.0
var _freeze_until := 0.0
var _prad := PLAYER_RADIUS               # spelercapsule: per personage (player.collider_radius / collider_height)
# het tegelraster van de kaart (map.gd), voor _gh: de grondhoogte in één aanroep in plaats van drie
var _grid: MapGrid = null
var _g_n := 15
var _g_w := 40
var _g_th := 20
var _g_sc := 20
var _g_c0 := -280.0
var _g_tile_h := PackedInt32Array()
var _g_dir_x := PackedInt32Array()
var _g_dir_z := PackedInt32Array()
var _phgt := PLAYER_HEIGHT
# Opzoekingen die per stage, kaart of speler gelijk blijven (eigenschappen en functies van hun script), één keer per
# object (instance-id) in plaats van elke tik [A]: _update_player_cache, _integrate, ground_at, map_bounds.
var _pc_stage_id := 0
var _pc_stage_map := false               # "map" in Run.stage
var _pc_map_id := 0
var _pc_map_gh := false                  # _map.has_method("ground_height")
var _pc_map_bounds := false              # _map.has_method("bounds")
var _pc_player_id := 0
var _pc_player_center := false           # _player.has_method("center_position")
var _pc_map_sb := false                  # _map.has_method("spawn_blocked") (E2, 24-10)
var _pc_tier_t := -999                   # Run.tier waarvoor _pc_tier_speed geldt (E1, 24-10)
var _pc_tier_map := ""                   # Run.map_name idem
var _pc_tier_speed := 1.0                # Scaling.tier_speed(): vast per tier en kaart (vroeger elke tik Run.map_data())
var _sb_map := "-"                       # Run.map_name waarvoor _sb_tiles geldt (spawn_blocked, E2, 24-10)
var _sb_tiles := true                    # MapData.mapType == "Tiles" voor die kaart
# Contactklappen (E1, Switch-test 5, 24-10): de health van de speler één keer per tik opgezocht (_contact_can_hit)
var _ch: Variant = null                  # Run.stage.player.health, of null (geen health of geen take_damage)
var _ch_tick := -1                       # _contact_tick waarvoor _ch geldt
var _ch_dead := false                    # _ch heeft is_dead()
var _ch_ctd := false                     # _ch heeft can_take_damage()
var _debuff_any := false                 # misschien heeft een levende vijand een debuff (E1: anders slaat _debuff_tick over)

# --- meten ---
var last_tick_usec := 0
var last_render_usec := 0
var tick_usec_avg := 0.0
## Gemiddelde µs per deel van de vaste stap (lerp 0,05); pairs en occupied zijn aantallen. Een Dictionary die pas
## gebouwd wordt als iemand hem leest (perf_log, test_enemies); elke tik alleen _prof bijwerken (minder vaste kost).
var prof: Dictionary:
	get = _prof_dict
var _prof := PackedFloat64Array()        # in de volgorde van _PROF_KEYS
var _prof_ticks := 0
const _PROF_KEYS := ["update", "summon", "integrate", "grid", "separate", "pairs", "occupied", "contact", "release",
	"obst"]                              # obst: raster van de obstakels bijwerken (versie 4, enemy_obstacles.gd sync)
## Sommen sinds het begin, nooit terug op 0 (Switch-test 4: gemiddelden per interval, geen lopend gemiddelde; zie
## prof_totals): volgorde _PROF_KEYS, dan "tick", dan het aantal tikken.
var _prof_sum := PackedFloat64Array()
var _prof_iv := PackedFloat64Array()     # prof_totals() bij de vorige prof_interval()
var _prof_alive_min := -1                # vijanden sinds de vorige prof_interval() (-1: nog geen tik)
var _prof_alive_max := 0
var resolve_count := 0
## µs sinds de start in de contact-lus (_rs_contact_player / _contact_player) en in de solve (_rs_solve_contacts /
## _solve_contacts; met --rust-check telt _rs_compare mee). Nooit terug op 0; PerfLog neemt het verschil (24-10, E1 op
## verzoek van M0). Los van _PROF_KEYS (de post 'contact' daar is de som van beide).
var contact_loop_us := 0
var contact_solve_us := 0
var log_spawns := false
var spawn_log: Array = []
## Eigen toeval van de vijanden (19-10). Spawnen (_init_enemy, elite-worp), spawn-plekken (spawn_positions.gd), de
## oproepers (summoners.gd), speciale aanvallen, de eindbaas en zijn bollen en de challenge-shrine trekken hieruit, niet
## uit het gedeelde toeval van Godot (randf/randi). Dat gedeelde toeval gebruiken ook de deeltjes: elke
## GPUParticles3D.new() trekt een getal, ook met use_fixed_seed, en restart() zonder vast zaad ook [M] (proef 19-10). Zo
## veranderde het aantal effecten de vijanden (EnemySpawnFx-plafond 20: --perf 100 10 crowd 4782.566 -> 5000.931) [M].
## In het origineel raakt een ParticleSystem UnityEngine.Random niet [A]; met een eigen stroom hangen de vijanden hier
## ook niet van effecten, klanken of wapens af. Het zaad is één getal uit het gedeelde toeval in _ready: seed(x) vooraf
## maakt een run dus herhaalbaar. test_enemies zet het zelf (seed_enemy_rng). Vervang dit object nooit (spawn_positions
## houdt het vast); verander alleen het zaad. De Rust-kern trekt zelf geen toeval (random_offset komt uit GDScript).
var enemy_rng := RandomNumberGenerator.new()


## Zaad van het vijand-toeval (zie enemy_rng); test_enemies doet dit met een vaste seed.
func seed_enemy_rng(s: int) -> void:
	enemy_rng.seed = s


func _ready() -> void:
	enemy_rng.seed = randi()
	types = EnemyTypes.new()
	spawn_positions = SpawnPositions.new(self)
	obstacles = Obstacles.new()
	_alloc()
	_rs_init()
	renderer = RenderScript.new()
	renderer.name = "Render"
	add_child(renderer)
	renderer.setup(self, types.types.size())
	fx = FxScript.new()
	fx.name = "Fx"
	add_child(fx)
	_attacks_root = Node3D.new()
	_attacks_root.name = "Attacks"
	add_child(_attacks_root)
	Events.stage_timers_started.connect(_on_timers_started)
	_init_stage()
	# raster van de obstakels (versie 4): de kaart staat er al (stage.gd: kaart, speler, dan de vijanden)
	var mp: Variant = get_parent().get("map") if get_parent() else null
	obstacles.rs = _rs if _rs_og else null   # de kern kijkt de bewegende objecten na (obst_watch_tick), anders GDScript
	obstacles.start(self, mp as Node if mp is Node else null)


func _exit_tree() -> void:
	if _rs_qs_check:
		print("RUSTCHECK query_sphere: %d vragen vergeleken, %d met verschil" % [_rs_qs_n, _rs_qs_bad])
	if _rs_v5:
		_rs_scan_link(false)              # versie 5: Combat rekent weer zelf; de kern houdt geen ruimte vast
		_rs.proj_space(null)
		Combat.rpc_report()
	if obstacles:
		obstacles.stop(_rs.obst_counts() if _rs_og else PackedInt64Array())
		obstacles.set_space(null)
		obstacles.free_shapes()
	if _rs_check and _rs_ticks > 0:
		print("RUSTCHECK _enemy_fixed_update: %d vijand-stappen vergeleken (%d uitzonderingen in GDScript), %d met verschil"
				% [_rs_fix_n, _rs_fix_gd, _rs_fix_bad])
		print("RUSTCHECK _frame_animations: %d vijand-stappen vergeleken, %d met verschil" % [_rs_frame_n, _rs_frame_bad])
		print("RUSTCHECK eind: %d tikken vergeleken, %d met verschil" % [_rs_ticks, _rs_bad_ticks])


func _alloc() -> void:
	var n := MAX_POOLED
	life.resize(n); is_spider.resize(n); has_queue.resize(n); runs.resize(n); sucked.resize(n)
	suck_target.resize(n); suck_time.resize(n); state.resize(n); can_rotate.resize(n); flying.resize(n); is_boss.resize(n); tp_phase.resize(n)
	climbing.resize(n); invulnerable.resize(n); allow_attacks.resize(n); death_called.resize(n)
	gen.resize(n); tidx.resize(n); flags.resize(n); summoner_of.resize(n); debuff_mask.resize(n)
	pos.resize(n); prev_pos.resize(n); vel.resize(n); des_vel.resize(n); kb.resize(n); offset_bias.resize(n)
	tp_to.resize(n)
	vy.resize(n); fly_knock.resize(n); yaw.resize(n); des_yaw.resize(n); scl.resize(n); radius.resize(n)
	height.resize(n); root_off.resize(n); cc_y.resize(n); mass.resize(n); dist.resize(n); stored_speed.resize(n)
	speed_mult.resize(n); kb_max_sqr.resize(n); extra_kb.resize(n); tp_t.resize(n); tp_time.resize(n)
	sink.resize(n); tp_threshold.resize(n); tp_interval.resize(n); dissolve.resize(n); life_t.resize(n)
	random_offset.resize(n); min_stay.resize(n); max_stay.resize(n); spider_scale0.resize(n)
	hp.resize(n); max_hp.resize(n); next_step.resize(n); next_speed.resize(n); next_tp_check.resize(n)
	last_tp_time.resize(n); next_verify.resize(n); despawn_at.resize(n); contact_next.resize(n); contact_seen.resize(n)
	spawned_at.resize(n); anim_t0.resize(n); flash_until.resize(n); ready_flash.resize(n); next_climb.resize(n)
	echo_damage.resize(n)
	on_obj.resize(n)
	obj_shape.resize(n)
	obj_shape_id.resize(n)
	has_ctrl.resize(n)
	alive_index.resize(n)
	alive_index.fill(-1)
	debuffs.resize(n)
	debuff_queue.resize(n)
	debuff_counts.resize(n)
	attack_ctrl.resize(n)
	for i in n:
		debuffs[i] = {}
		debuff_queue[i] = {}
		debuff_counts[i] = {}
	free_slots.resize(n)
	for i in n:
		free_slots[i] = n - 1 - i
	cell_head.resize(GW * GW)
	cell_head.fill(-1)
	cell_rmax.resize(GW * GW)
	cell_next.resize(n)
	_px.resize(n); _pz.resize(n); _sep_x.resize(n); _sep_z.resize(n); _vc_x.resize(n); _vc_z.resize(n); _vc_t.resize(n); _py.resize(n); _hh.resize(n); _kin.resize(n)
	_vx.resize(n); _vz.resize(n); _vm_x.resize(n); _vm_z.resize(n)
	_rq_i.resize(n); _rq_c.resize(n); _rq_cap.resize(n); _rq_cnt.resize(n); _rq_push.resize(n); _rq_up.resize(n)
	_rq_down.resize(n)
	_prof.resize(_PROF_KEYS.size())
	_prof_sum.resize(_PROF_KEYS.size() + 2)


## SummonerController-ctor met de tijdlijn van de huidige stage (MapController.currentStage.stageTimeline).
func _init_stage() -> void:
	var sd: Dictionary = {}
	if Run.stage and "stage_data" in Run.stage:
		sd = Run.stage.get("stage_data")
	if sd.is_empty():
		sd = Run.stage_data()
	var tl: Variant = sd.get("stageTimeline", {})
	stage_timeline = tl if typeof(tl) == TYPE_DICTIONARY else {}
	var md := Run.map_data()
	map_flag_value = int(EnemyTypes.MAP_FLAGS.get(str(md.get("eMap", "None")), 0))
	stage_duration = float(md.get("stageDuration", 600.0))
	# alle soorten die deze stage kan tonen alvast laden (geen hapering bij de eerste spawn)
	for t in types.types:
		if (map_flag_value != 0 and (t.maps & map_flag_value) == map_flag_value) or t.ename in ["Ghost", "GreaterGhost", "GhostPurple", "GhostRed", "GoldenSkeleton", "XpSkeleton"]:
			types.ensure_loaded(t)
	for en in stage_timeline.get("minibosses", []):
		var t2: Variant = types.get_type(str(en))
		if t2:
			types.ensure_loaded(t2)
	var bt: Variant = types.get_type(Data.ref_name(str(stage_timeline.get("boss", ""))))
	if bt:
		types.ensure_loaded(bt)
	_curses_at_stage_start = _inventory_curses()
	summoner_controller = Summoners.Controller.new(self, stage_timeline, Run.final_boss_stage)
	summoner_controller.log_cb = _log


func _on_timers_started() -> void:
	running = true
	_next_debuff_tick = 0.0


func _log(s: String) -> void:
	if log_spawns:
		spawn_log.append("%7.2f  %s" % [MyTime.stage_timer, s])


# =====================================================================================================================
# API (CONTRACTS.md)
# =====================================================================================================================

## spawn(enemy_data_name, positie op de grond, vlaggen) → id (−1 = mislukt). Geforceerd (negeert het maximum).
func spawn(enemy_data_name: String, position: Vector3, p_flags: int = 0) -> int:
	var t := types.get_type(enemy_data_name)
	if t == null:
		push_warning("Enemies: onbekende vijand %s" % enemy_data_name)
		return -1
	var s: int
	if p_flags & Scaling.BOSS_MASK:
		s = spawn_boss(t, -1, p_flags, position, 1.0)
	else:
		s = spawn_slot(t, position, -2, true, p_flags, true, 1.0)
	return slot_to_id(s) if s >= 0 else -1


func alive_count() -> int:
	return num_alive


func is_alive(id: int) -> bool:
	var s := id_to_slot(id)
	return s >= 0 and life[s] == L_ALIVE


func get_position(id: int) -> Vector3:
	var s := id_to_slot_any(id)
	return pos[s] if s >= 0 else Vector3.ZERO


func get_radius(id: int) -> float:
	var s := id_to_slot_any(id)
	return radius[s] if s >= 0 else 0.0


## Grootste straal (m) van alle bezette slots (ook stervende): een bovengrens voor zoekmarges, bv. de sweep van een projectiel
## (ProjectileBase.sweep_enemy neemt dit in plaats van +3,0 m, Switch-test 5 stap A1). 0,0 zonder vijanden. Afspraak L0 (24-10);
## groep E houdt de functie. E1 (24-10): bijgehouden bij het spawnen (spawn_slot: het maximum met de nieuwe straal) en bij de
## vrijgave (_release: was de vrijgegeven straal het maximum, dan bij de volgende aanroep opnieuw tellen). radius schrijft alleen
## _init_enemy en alive verandert alleen in spawn_slot en _release. Een aanroep is dus bijna altijd één vergelijking, ook in
## tikken met spawns en vrijgaven (de versie van L0 telde na elke vrijgave de hele lijst). Zelfde waarde als het maximum over
## alive (getoetst: elke tik gelijk aan een volledige telling).
var _mr_val := 0.0                       # grootste straal van alive (geldig als _mr_dirty onwaar is)
var _mr_dirty := true                    # opnieuw tellen bij de volgende aanroep


func max_radius() -> float:
	if _mr_dirty:
		var m := 0.0
		for k in alive.size():
			var r: float = radius[alive[k]]
			if r > m:
				m = r
		_mr_val = m
		_mr_dirty = false
	return _mr_val


func get_flags(id: int) -> int:
	var s := id_to_slot_any(id)
	return flags[s] if s >= 0 else 0


func get_data_name(id: int) -> String:
	var s := id_to_slot_any(id)
	return types.types[tidx[s]].name if s >= 0 else ""


func get_hp(id: int) -> float:
	var s := id_to_slot_any(id)
	return hp[s] if s >= 0 else 0.0


func get_max_hp(id: int) -> float:
	var s := id_to_slot_any(id)
	return max_hp[s] if s >= 0 else 0.0


func get_height(id: int) -> float:
	var s := id_to_slot_any(id)
	return height[s] if s >= 0 else 0.0


## Alle vijanden waarvan de capsule de bol raakt (Physics.OverlapSphere op laag Enemy). Teleporterende en
## stervende vijanden hebben geen botsvorm (collider uit / laag Default) en tellen niet mee.
## Bouwde de Rust-kern het raster (_rs_qs), dan rekent hij dit ook: zelfde ids in dezelfde volgorde, zonder een
## GDScript-aanroep per kandidaat (wapens en projectielen vragen dit elke tik; in de zwerm honderden kandidaten).
func query_sphere(center: Vector3, r: float) -> PackedInt32Array:
	if _rs_qs:
		var q: PackedInt32Array = _rs.query_sphere(_rs_gen, center, r)
		if q.size() != 1 or q[0] != -1:
			if _rs_qs_check:
				var g := _gd_query_sphere(center, r)
				_rs_qs_n += 1
				if g != q:
					_rs_qs_bad += 1
					if _rs_qs_bad <= 10:
						print("RUSTCHECK verschil in query_sphere (t=%.3f, %s, r=%.2f): rust=%s gd=%s" % [MyTime.time,
							center, r, q, g])
			return q
	return _gd_query_sphere(center, r)


func _gd_query_sphere(center: Vector3, r: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	var reach := r + SMALL_RADIUS
	var cx0 := int(floorf((center.x - reach - grid_ox) / CELL))
	var cx1 := int(floorf((center.x + reach - grid_ox) / CELL))
	var cz0 := int(floorf((center.z - reach - grid_oz) / CELL))
	var cz1 := int(floorf((center.z + reach - grid_oz) / CELL))
	if cx1 < 0 or cz1 < 0 or cx0 >= GW or cz0 >= GW:
		pass
	else:
		cx0 = maxi(cx0, 0)
		cz0 = maxi(cz0, 0)
		cx1 = mini(cx1, GW - 1)
		cz1 = mini(cz1, GW - 1)
		for cz in range(cz0, cz1 + 1):
			for cx in range(cx0, cx1 + 1):
				var i := cell_head[cz * GW + cx]
				while i >= 0:
					if _sphere_hits(i, center, r):
						out.append(slot_to_id(i))
					i = cell_next[i]
	for i in far_list:
		if _sphere_hits(i, center, r):
			out.append(slot_to_id(i))
	for i in big_list:
		if _sphere_hits(i, center, r):
			out.append(slot_to_id(i))
	return out


func _sphere_hits(i: int, c: Vector3, r: float) -> bool:
	if life[i] != L_ALIVE or state[i] == ST_TELEPORTING:
		return false
	var p := pos[i]
	var half := maxf(0.0, height[i] * 0.5 - radius[i])
	var cy := p.y + cc_y[i]
	var y := clampf(c.y, cy - half, cy + half)
	var dx := c.x - p.x
	var dy := c.y - y
	var dz := c.z - p.z
	var rr := r + radius[i]
	return dx * dx + dy * dy + dz * dz <= rr * rr


## De dichtstbijzijnde vijand (middelpunt) binnen max_dist, of −1.
func nearest(p: Vector3, max_dist: float, exclude: PackedInt32Array = PackedInt32Array()) -> int:
	var best := -1
	var best_d2 := max_dist * max_dist
	var pcx := int(floorf((p.x - grid_ox) / CELL))
	var pcz := int(floorf((p.z - grid_oz) / CELL))
	var max_ring := int(ceilf(max_dist / CELL)) + 1
	for ring in range(0, max_ring + 1):
		# een ring verder kan alleen nog helpen als hij dichter bij kan liggen dan het beste tot nu toe
		var ring_min := (float(ring) - 1.0) * CELL
		if best >= 0 and ring_min > 0.0 and ring_min * ring_min > best_d2:
			break
		for cz in range(pcz - ring, pcz + ring + 1):
			if cz < 0 or cz >= GW:
				continue
			for cx in range(pcx - ring, pcx + ring + 1):
				if cx < 0 or cx >= GW:
					continue
				if absi(cx - pcx) != ring and absi(cz - pcz) != ring:
					continue
				var i := cell_head[cz * GW + cx]
				while i >= 0:
					if life[i] == L_ALIVE and state[i] != ST_TELEPORTING:
						var d2 := p.distance_squared_to(pos[i])
						if d2 < best_d2:
							var id := slot_to_id(i)
							if not exclude.has(id):
								best_d2 = d2
								best = id
					i = cell_next[i]
	for lst in [far_list, big_list]:
		for i in lst:
			if life[i] == L_ALIVE and state[i] != ST_TELEPORTING:
				var d2b := p.distance_squared_to(pos[i])
				if d2b < best_d2:
					var idb := slot_to_id(i)
					if not exclude.has(idb):
						best_d2 = d2b
						best = idb
	return best


## Schade aan een vijand (Enemy.Damage). Geeft de toegepaste schade terug (0 als hij niet geraakt kon worden).
## dc: DamageContainer (CONTRACTS.md). Vuurt Events.enemy_damaged en bij de dood Events.enemy_died.
func damage(id: int, dc: Dictionary) -> float:
	var s := id_to_slot(id)
	if s < 0:
		return 0.0
	return _damage_slot(s, dc)


func _damage_slot(s: int, dc: Dictionary) -> float:
	if life[s] != L_ALIVE or hp[s] <= 0.0 or state[s] == ST_TELEPORTING or invulnerable[s]:
		return 0.0
	var dmg := float(dc.get("damage", 0.0))
	if flags[s] & Scaling.FLAG_ELITE:
		dmg *= PlayerStats.get_stat("EliteDamageMultiplier")
	if debuff_mask[s] & DB_ECHO:
		echo_damage[s] += dmg      # Echo: opsparen, bij het verwijderen één klap
		return 0.0
	var before := hp[s]
	var nh := clampf(before - dmg, 0.0, 3.4028235e38)
	hp[s] = nh
	var id := slot_to_id(s)
	var now := MyTime.time
	if nh <= 0.0:
		_enemy_died(s, dc)
	elif now > ready_flash[s]:
		# witte flits (Enemy.Damage, alleen met de instelling aan; [A] aan)
		flash_until[s] = now + FLASH_TIME
		ready_flash[s] = now + FLASH_TIME + FLASH_INTERVAL
	var t = types.types[tidx[s]]
	if t.despawn_time > 0.0 and despawn_at[s] <= 0.0:
		despawn_at[s] = now + t.despawn_time
	var kbf := float(dc.get("knockback", 0.0))
	if kbf > 0.0 and life[s] == L_ALIVE:
		var d: Variant = dc.get("direction", Vector3.ZERO)
		_knockback(s, d if d is Vector3 else Vector3.ZERO, kbf)
	if Events.enemy_hit_source.has_connections():
		hit_dc = dc
		Events.enemy_hit_source.emit(id, dmg, str(dc.get("source", "")))
		hit_dc = {}
	ENEMY_DAMAGE_FX.on_enemy_damage(id, dc)    # EffectManager.OnEnemyDamage: Execute, Bloodmark, Megacrit, Crit [B]
	Events.enemy_damaged.emit(id, dmg, bool(dc.get("is_crit", false)))
	return dmg


## Terugslag (EnemyMovementRb.Knockback): duw = min((kracht + 1) − KB-res, grens) met grens 5 (baas 2,25).
func knockback(id: int, impulse: Vector3) -> void:
	var s := id_to_slot(id)
	if s < 0:
		return
	var f := impulse.length()
	if f <= 0.0:
		return
	_knockback(s, impulse / f, f)


func _knockback(s: int, dir: Vector3, force: float) -> void:
	if state[s] == ST_TELEPORTING or state[s] == ST_IDLE or is_time_frozen():
		return       # kinematic Rigidbody (ook Enemy.Freeze bij een tijdstop): Knockback doet niets [B] [M] doc 11 §9
	if force + 1.0 <= 0.0:
		return
	var lim := MAX_BOSS_KNOCKBACK if is_boss[s] else MAX_KNOCKBACK
	var t = types.types[tidx[s]]
	var res := Scaling.get_kb_res(t, flags[s], extra_kb[s])
	var push := (force + 1.0) - res
	if push < 0.0:
		return
	push = minf(push, lim)
	if push <= 0.0:
		return
	var k := kb[s]
	if is_boss[s] and k.length_squared() > kb_max_sqr[s]:
		return
	if dir.length_squared() < 1e-8:
		return
	kb[s] = k + dir.normalized() * KNOCKBACK_CONSTANT * push


## Omhoog stoten (EnemyMovementRb.KnockUp, alleen Eagle Claw): niet bij nukeProtection of kinematic.
func knock_up(id: int, force: float) -> void:
	var s := id_to_slot(id)
	if s < 0 or state[s] == ST_TELEPORTING or state[s] == ST_IDLE or is_time_frozen():
		return
	var t = types.types[tidx[s]]
	if t.nuke_protection:
		return
	if (force + 1.0) - 0.5 * Scaling.get_kb_res(t, flags[s], extra_kb[s]) <= 0.0:
		return
	var v := minf(20.0, force * 10.0 * 0.5)
	if flying[s]:
		fly_knock[s] = v
	else:
		vy[s] = v


## Debuff op een vijand (Enemy.AddDebuff, doc 1 §5.4 en doc 2 §4.5). debuff: "Poison", "Freeze", "Burn",
## "Stun", "Echo", "Bloodmark". params: duration (s), stacks (int), damage (basis voor Burn/Bloodmark),
## source (tekst). Wordt in een wachtrij gezet en aan het eind van de vaste stap verwerkt.
func apply_debuff(id: int, debuff: String, params: Dictionary) -> void:
	var s := id_to_slot(id)
	if s < 0 or invulnerable[s]:
		return
	var e: int = DEBUFF_NAMES.get(debuff, 0)
	if e == 0:
		push_warning("Enemies: onbekende debuff %s" % debuff)
		return
	var q: Dictionary = debuff_queue[s]
	has_queue[s] = 1
	var dur := float(params.get("duration", 3.0))
	var st := int(params.get("stacks", 1))
	if q.has(e):
		var o: Dictionary = q[e]
		o["duration"] = maxf(float(o["duration"]), dur)
		o["stacks"] = int(o["stacks"]) + st
	else:
		q[e] = {"duration": dur, "stacks": st, "params": params}


func has_debuff(id: int, debuff: String) -> bool:
	var s := id_to_slot(id)
	return s >= 0 and (debuff_mask[s] & int(DEBUFF_NAMES.get(debuff, 0))) != 0


## Debuff verwijderen (Enemy.RemoveDebuff): Echo laat zijn opgespaarde schade vrij, Bloodmark slaat toe.
func remove_debuff(id: int, debuff: String) -> void:
	var s := id_to_slot(id)
	if s >= 0 and life[s] == L_ALIVE:
		_remove_debuff(s, int(DEBUFF_NAMES.get(debuff, 0)), false)


## EnemyMovementRb.Suck(Transform) / StopSuck: naar het zwarte gat getrokken, snelheid hoogstens 20, max 15 s [B].
## Het doel is een Transform: GetTargetPosition geeft elke tik de plek van het gat van dat moment. Al gezogen: Suck doet
## niets (het eerste gat blijft het doel). Eerder een vaste plek, elke 0,25 s bijgewerkt: de vijand liep achter het
## bewegende gat aan en viel na ~0,8 s buiten de bol (4 klappen in plaats van 8) [M] geluid_wapen Spaceman.
func suck(id: int, target: Variant) -> void:
	var s := id_to_slot(id)
	if s < 0:
		return
	if sucked[s] and is_instance_valid(suck_node.get(s)):
		return
	if not sucked[s]:
		suck_time[s] = 0.0
	sucked[s] = 1
	if target is Node3D:
		suck_node[s] = target
		suck_target[s] = (target as Node3D).global_position
	else:
		suck_node.erase(s)
		suck_target[s] = target
	next_step[s] = 0.0


func stop_suck(id: int) -> void:
	var s := id_to_slot(id)
	if s >= 0:
		sucked[s] = 0
		suck_node.erase(s)


## Tijdstop (powerup Time / Za Warudo, PlayerStatusEffects.TimeFreeze): vijanden staan stil (Enemy.Freeze: animatie
## pauze en Rigidbody vast), aanvallen en teleporten wachten, waarschuwingscirkels staan stil.
func time_freeze(duration: float) -> void:
	_time_freeze_until = maxf(_time_freeze_until, MyTime.time + duration)


func is_time_frozen() -> bool:
	if MyTime.time < _time_freeze_until:
		return true
	var p := player_node()
	if p:
		var h: Variant = p.get("health")
		if h is Object and h.has_method("has_status") and h.has_status("TimeFreeze"):
			return true
	return false


## Onkwetsbaar (Enemy.MakeInvulnerable: wist ook de debuffs)
func make_invulnerable(id: int, on: bool) -> void:
	var s := id_to_slot(id)
	if s < 0:
		return
	invulnerable[s] = 1 if on else 0
	if on:
		_clear_debuffs(s)


func is_invulnerable(id: int) -> bool:
	var s := id_to_slot(id)
	return s >= 0 and invulnerable[s] != 0


## Enemy.Heal(int): hp + bedrag, hoogstens maxHp; groen getal 1 boven de vijand [B] Enemy.c (Heal)
func heal(id: int, amount: int) -> void:
	var s := id_to_slot(id)
	if s < 0 or life[s] != L_ALIVE or amount <= 0:
		return
	hp[s] = minf(hp[s] + float(amount), max_hp[s])
	Events.popup_text.emit("+%d" % amount, pos[s] + Vector3.UP, Color(0.3, 1.0, 0.3))


## Enemy.teleportTime (FinalFightController.SpawnBoss zet 3,5 voor de eindbaas) [B]
func set_teleport_time(id: int, t: float) -> void:
	var s := id_to_slot(id)
	if s >= 0:
		tp_time[s] = t


## Enemy.DisableSpecialAttacks (handlangers van de eindbaas) [B]
func disable_special_attacks(id: int) -> void:
	var s := id_to_slot(id)
	if s >= 0:
		allow_attacks[s] = 0


## Enemy.SetMinibossGoon(hp): hp = maxHp = waarde [B] Enemy.c
func set_miniboss_goon(id: int, value: float) -> void:
	var s := id_to_slot(id)
	if s >= 0:
		hp[s] = value
		max_hp[s] = value


func set_speed_multiplier_id(id: int, f: float) -> void:
	var s := id_to_slot(id)
	if s >= 0:
		set_speed_multiplier(s, f)


## Doodt een vijand meteen (Enemy.Kill)
func kill(id: int, source: String = "Unkown") -> void:
	var s := id_to_slot(id)
	if s >= 0:
		# Enemy.Kill: DamageContainer met enemy = null [B]; Bullseye slaat zo'n klap over (zie hit_dc)
		_damage_slot(s, {"damage": hp[s] + 1.0, "source": source, "flags": 5, "no_enemy": true})


## Laat alle levende vijanden sterven (bv. GraveyardBossRoom.BossFightOver / eindbaas)
func kill_all(source: String = "Unkown") -> void:
	for i in alive.duplicate():
		if life[i] == L_ALIVE:
			_enemy_died(i, {"damage": 0.0, "source": source})


# =====================================================================================================================
# Spawnen (EnemyManager.SpawnEnemy, SpawnEnemy_1, SpawnBoss; Enemy.InitEnemy)
# =====================================================================================================================

## EnemyManager.GetNumMaxEnemies: 550; in de eindzwerm 400 zolang F < 120, daarna 300 [B]
## Eigen keuze, alleen LOW_END (megakip 24-10: de Switch kan 450 vijanden niet aan): Quality "max_enemies" in plaats van 550, en de
## eindzwerm in dezelfde verhouding (220 -> 160 / 120). Op de pc 550 zoals het origineel.
func get_num_max_enemies() -> int:
	var n := MAX_ALIVE
	if summoner_controller and summoner_controller.is_final_swarm_started:
		n = 400 if MyTime.final_swarm_timer < 120.0 else 300
	var cap := int(QUALITY.value("max_enemies", MAX_ALIVE))
	if cap < MAX_ALIVE:
		return maxi(1, roundi(float(n) * float(cap) / float(MAX_ALIVE)))
	return n


func has_max_enemies() -> bool:
	return num_enemies >= get_num_max_enemies()


func get_enemies_from_summoner(wave: int) -> int:
	return int(wave_enemies.get(wave, 0))


func is_final_swarm() -> bool:
	return summoner_controller != null and summoner_controller.is_final_swarm_started


## SpawnEnemy(enemyData, summonerId, forceSpawn, flag, useDirectionBias): plek zoeken, dan SpawnEnemy_1.
func spawn_from_summoner(t, summoner_id: int, force: bool, p_flags: int, use_bias: bool) -> int:
	var p := spawn_positions.get_spawn_position(50, use_bias)
	if SpawnPositions.is_invalid(p):
		_log("spawn failed (no position) " + t.name)
		return -1
	return spawn_slot(t, p, summoner_id, force, p_flags, true, 1.0)


## SpawnBoss(eEnemy, summonerId, vlag, pos, groottefactor): geforceerd, geen elite; HP × (1 + 0,16 × curses).
func spawn_boss(t, summoner_id: int, p_flags: int, p: Vector3, size_mult: float = 1.0) -> int:
	var s := spawn_slot(t, p, summoner_id, true, p_flags, false, size_mult)
	if s < 0:
		return -1
	var curses := boss_curses()
	if curses > 0 and t.ename_id != Scaling.ENAME_GHOST_INVINCIBLE:
		set_swarm_multiplier_hp(s, 0.16 * float(curses) + 1.0)
	return s


## SpawnEnemy_1 + Enemy.InitEnemy. p = punt op de grond. Geeft het slot (−1 = mislukt).
func spawn_slot(t, p: Vector3, wave: int, force: bool, p_flags: int, can_be_elite: bool, size_mult: float) -> int:
	if SpawnPositions.is_invalid(p):
		return -1
	if not force and num_enemies >= get_num_max_enemies():
		return -1
	if free_slots.is_empty():
		return -1         # pool vol (700): ook forceSpawn kan er niet boven [B]
	var s := free_slots[free_slots.size() - 1]
	free_slots.resize(free_slots.size() - 1)
	gen[s] = (gen[s] + 1) & 0x1FFFFF
	_init_enemy(s, t, p, wave, p_flags, can_be_elite, size_mult)
	alive_index[s] = alive.size()
	alive.append(s)
	_rs_gen += 1                     # alive van maat veranderd (de Rust-kern haalt hem opnieuw op)
	if not _mr_dirty and radius[s] > _mr_val:
		_mr_val = radius[s]          # max_radius (E1)
	if _rs_v5:
		_rs.note_radius(radius[s])   # versie 5: de zoekmarge van de veeg in de kern (>= max_radius())
	num_enemies += 1
	num_alive += 1
	wave_enemies[wave] = int(wave_enemies.get(wave, 0)) + 1
	if p_flags & Scaling.FLAG_CHALLENGE and renderer != null:     # Challenge-pictogram boven het hoofd (enemy_render.gd)
		renderer.track_challenge(s)
	if p_flags & Scaling.FLAG_STAGE_BOSS:
		stage_bosses.append(slot_to_id(s))
	if log_spawns:
		_log("spawn %s%s" % [t.name, " (elite)" if flags[s] & 1 else ""])
	if Events.enemy_spawned.has_connections():
		Events.enemy_spawned.emit(slot_to_id(s))     # EnemyManager.A_EnemySpawned (Bullseye) [B]
	return s


func _init_enemy(s: int, t, p: Vector3, wave: int, p_flags: int, can_be_elite: bool, size_mult: float) -> void:
	types.ensure_loaded(t)
	var now := MyTime.time
	tidx[s] = t.idx
	life[s] = L_ALIVE
	death_called[s] = 0
	summoner_of[s] = wave
	spawned_at[s] = now
	invulnerable[s] = 0
	speed_mult[s] = 1.0
	echo_damage[s] = 0.0
	extra_kb[s] = 0.0
	min_stay[s] = 0.0
	max_stay[s] = 0.0
	var f := p_flags
	# elite-worp: canBeElite en EnemyData.canBeElite, vlag nog niet gezet: kans EliteSpawnIncrease × 0,006 [B]
	if can_be_elite and not (f & Scaling.FLAG_ELITE):
		if enemy_rng.randf() < Scaling.elite_chance(t):
			f |= Scaling.FLAG_ELITE
	flags[s] = f
	# schaal s = EnemySizeMultiplier × rendererScale × (1,5 elite) × extraSizeMultiplier [B]
	var sc: float = PlayerStats.get_stat("EnemySizeMultiplier") * t.renderer_scale
	if f & Scaling.FLAG_ELITE:
		sc *= 1.5
	sc *= size_mult
	scl[s] = sc
	# meshHeight = 2 × bounds.extents.y (na schalen), of s × overrideHeight [B]
	var h: float = 2.0 * t.ext.y * sc
	if t.override_height > 0.0:
		h = sc * t.override_height
	height[s] = h
	radius[s] = sc * t.collider_radius
	cc_y[s] = sc * t.collider_center.y
	# de capsule rust op de grond: onderkant = midden + cc.y − max(h/2, r)
	root_off[s] = maxf(h * 0.5, radius[s]) - cc_y[s]
	var shape_rid: RID = obstacles.capsule(radius[s], h)
	obj_shape[s] = shape_rid         # dezelfde capsule tegen de objecten (enemy_obstacles.gd)
	obj_shape_id[s] = shape_rid.get_id()
	on_obj[s] = 0
	mass[s] = t.mass
	flying[s] = 1 if t.flying else 0
	is_spider[s] = 1 if t.ename_id == SPIDER_ENAME else 0
	has_queue[s] = 0
	runs[s] = 1 if (t.run_from_player or t.min_stay > 0.0) else 0
	# positie: pos + omhoog × meshHeight / 2 [B]
	var rp := p + Vector3.UP * (h * 0.5)
	pos[s] = rp
	prev_pos[s] = rp
	vel[s] = Vector3.ZERO
	vy[s] = 0.0
	fly_knock[s] = 0.0
	climbing[s] = 0
	_sep_x[s] = 0.0
	_sep_z[s] = 0.0
	_vc_t[s] = -10
	# HP (één keer bij het spawnen) [B]
	var v := Scaling.get_hp(t, f, _player_level())
	hp[s] = v
	max_hp[s] = v
	state[s] = ST_DEFAULT
	tp_time[s] = DEFAULT_TELEPORT_TIME
	_clear_debuffs(s)
	debuff_counts[s] = {DB_STUN: 0, DB_FREEZE: 0}
	allow_attacks[s] = 1
	is_boss[s] = 1 if (f & Scaling.BOSS_MASK) else 0
	_movement_init(s)
	# InitEnemy-takken (gelijkheidstests!) [B]
	if f == Scaling.FLAG_BOSS:
		tp_time[s] = BOSS_TELEPORT_TIME
		_movement_init(s)
	elif f == Scaling.FLAG_STAGE_BOSS:
		tp_time[s] = BOSS_TELEPORT_TIME
		_movement_init(s)
	elif f == Scaling.FLAG_SUMMONER_MINIBOSS:
		tp_time[s] = BOSS_TELEPORT_TIME
		var mc: int = summoner_controller.miniboss_count if summoner_controller else 0
		var mf := 1.0
		match mc:
			0: mf = 3.0
			1: mf = 9.0
			2: mf = 20.0
			3: mf = 40.0
		hp[s] = v * mf
		max_hp[s] = v * mf
		_movement_init(s)
	# speciale aanvallen: een nieuwe controller per InitEnemy [B]
	attack_ctrl[s] = null
	has_ctrl[s] = 0
	if not t.attacks.is_empty():
		attack_ctrl[s] = AttackController.new(self, s, slot_to_id(s), t.attacks)
		has_ctrl[s] = 1
	# teleport-drempel Random(1, 2) × 75; controle elke 5 of 10 s [B]
	tp_threshold[s] = enemy_rng.randf_range(1.0, 2.0) * TELEPORT_DISTANCE
	tp_interval[s] = float(enemy_rng.randi_range(1, 2)) * 5.0
	next_tp_check[s] = now + tp_interval[s]
	if t.min_stay > 0.0:
		var r := enemy_rng.randf_range(0.75, 1.5)
		min_stay[s] = r * t.min_stay
		max_stay[s] = r * t.max_stay
		tp_threshold[s] = max_stay[s] * 1.5
	despawn_at[s] = 0.0
	next_verify[s] = 0.0          # niet gereset in InitEnemy → eerste controle meteen [B]
	anim_t0[s] = RenderScript.phase_t0(t, anim_clock)   # pc: anim_clock; LOW_END: fasegroepen (enemy_render.gd, plan30 D1/T3)
	sucked[s] = 0
	suck_node.erase(s)
	flash_until[s] = 0.0
	ready_flash[s] = 0.0
	dissolve[s] = 0.0
	life_t[s] = 0.0
	# kijkrichting naar de speler en opkomen uit de grond (StartTeleporting(pos, skipStart = true)) [B]
	var to_p := _pcenter - rp
	yaw[s] = atan2(to_p.x, to_p.z) if Vector2(to_p.x, to_p.z).length_squared() > 1e-6 else enemy_rng.randf() * TAU
	des_yaw[s] = yaw[s]
	_start_teleport(s, rp, true)


## EnemyMovementRb.Init [B]
func _movement_init(s: int) -> void:
	next_speed[s] = 0.0
	if (flags[s] & Scaling.FLAG_ELITE) or (flags[s] & Scaling.BOSS_MASK):
		offset_bias[s] = Vector3.ZERO     # IsImportantEnemy
	else:
		var r := Vector3(enemy_rng.randf_range(-1, 1), enemy_rng.randf_range(-1, 1), enemy_rng.randf_range(-1, 1))
		while r.length_squared() > 1.0:
			r = Vector3(enemy_rng.randf_range(-1, 1), enemy_rng.randf_range(-1, 1), enemy_rng.randf_range(-1, 1))
		var xz := Vector3(r.x, 0.0, r.z)
		offset_bias[s] = (xz.normalized() if xz.length_squared() > 1e-8 else Vector3.RIGHT) * enemy_rng.randf_range(0.5, 1.0)
	kb[s] = Vector3.ZERO
	contact_seen[s] = -10
	random_offset[s] = enemy_rng.randf()
	dist[s] = 100.0
	next_step[s] = 0.0
	is_boss[s] = 1 if (flags[s] & Scaling.BOSS_MASK) else 0
	var sp := _enemy_get_speed(s)
	kb_max_sqr[s] = sp * sp + 5.0625
	can_rotate[s] = 1


## Enemy.SetSpeedMultiplier (zwerm 1,2; handlangers 0,6)
func set_speed_multiplier(s: int, f: float) -> void:
	speed_mult[s] = f
	next_speed[s] = 0.0


## Enemy.SetSwarmMultiplierHp: HP, maxHp × f [B]
func set_swarm_multiplier_hp(s: int, f: float) -> void:
	var v := hp[s] * f
	if is_nan(v) or is_inf(v):
		v = 3.4028235e38
	v = maxf(v, 0.0)
	hp[s] = v
	max_hp[s] = v


## GameManager.bossCurses (Cursed Shrine +1). GameManager is een scène-object, dus de teller begint elke stage op 0
## [A] (doc 2 §3.4). De voortgang telt in Run.inventory.boss_curses (over de run); hier telt alleen wat er deze
## stage bij kwam. Een stage (test) mag ook zelf boss_curses hebben.
func boss_curses() -> int:
	if Run.stage and is_instance_valid(Run.stage) and "boss_curses" in Run.stage:
		return int(Run.stage.get("boss_curses"))
	return maxi(0, _inventory_curses() - _curses_at_stage_start)


func _inventory_curses() -> int:
	if Run.inventory and "boss_curses" in Run.inventory:
		return int(Run.inventory.get("boss_curses"))
	return 0


func map_flag() -> int:
	return map_flag_value


func map_stage_duration() -> float:
	return stage_duration


# =====================================================================================================================
# De vaste stap
# =====================================================================================================================

func _physics_process(_d: float) -> void:
	if not running or MyTime.paused:
		return
	var t0 := Time.get_ticks_usec()
	var pk := PERF_LOG.sys_in(PERF_LOG.S_EN) if PERF_LOG.sys_on else -9   # [perf sys]
	_update_player_cache()
	var now := MyTime.time
	# EnemyManager.FixedUpdate: debuff-tik als hij aan de beurt is; dan nextDebuffTickTime = MyTime.time + 0,5 in 32-bit
	# float (niet + 0,5 op de vorige), dus de tik schuift op: 31-32 beelden in plaats van 30 [B]; de beginwaarde is 0, dus
	# de eerste tik valt in de eerste stap [B]. Gif op 2,033, 2,550, 3,083 en 3,600 s; de namaak had 2,000, 2,500, ...
	# [M] geluid_wapen_test Amog. Alleen als GameManager.gameTimer > 0 [B] (de stage-klok loopt al).
	if now >= _next_debuff_tick and MyTime.stage_timer > 0.0:
		_next_debuff_tick = MyTime.f32(now + DEBUFF_TICK)
		_debuff_tick()
	# Enemy.MyFixedUpdate per vijand
	var n := alive.size()
	var ta := Time.get_ticks_usec()
	var frozen := is_time_frozen()
	_frozen = frozen
	var w3 := get_viewport().find_world_3d() if is_inside_tree() else null
	obstacles.set_space(w3.direct_space_state if w3 else null)
	if _rs_v5:
		# versie 5: de ruimte voor de stralen van de projectielen en het zicht (dezelfde wereld als hun get_world_3d), en de
		# teller 'sweep' van [perf sys] (kandidaten van de veegjes in de kern sinds de vorige tik)
		_rs.proj_space(w3.direct_space_state if w3 else null)
		PERF_LOG.cnt[PERF_LOG.C_SWEEP] += int(_rs.take_sweep())
	var ts := Time.get_ticks_usec()
	obstacles.sync_tick()               # raster van de obstakels: nieuwe en bewegende objecten (enemy_obstacles.gd)
	var ta2 := Time.get_ticks_usec()
	# de Rust-kern (als die deze tik kan, _rs_tick): het gewone pad van _enemy_fixed_update, dan de natuurkunde-stap
	var rs := _rs_tick()
	if rs and not _rs_check:
		_rs_fixed_update(now, frozen, n)
	else:
		for k in n:
			var i := alive[k]
			if life[i] == L_ALIVE:
				if rs:
					_rs_fixed_probe(i, now, frozen)     # --rust-check: de kern ernaast, GDScript echt
				elif frozen:
					_frozen_update(i)
				else:
					_enemy_fixed_update(i, now)
	var tb := Time.get_ticks_usec()
	# SummonerController.Tick (alleen als enabledWaves, aan in beide kaart-scènes) [B]
	if summoner_controller:
		summoner_controller.tick()
	var tc := Time.get_ticks_usec()
	# natuurkunde-stap: in de Rust-kern als die er is (_rs_*, zelfde uitkomst), anders hier in GDScript
	var td := 0
	var te := 0
	var tf := 0
	var tq := 0
	if rs and _rs_begin():
		if not frozen:
			_rs_integrate(MyTime.fixed_delta)
		else:
			_rs.hold_still(_rs_gen)
		td = Time.get_ticks_usec()
		_rs_build_grid()
		te = Time.get_ticks_usec()
		_rs_separate()
		tf = Time.get_ticks_usec()
		_rs_contact_player()
		tq = Time.get_ticks_usec()
		_rs_solve_contacts()
	else:
		if not frozen:
			_integrate(MyTime.fixed_delta)
		else:
			_hold_still()
		td = Time.get_ticks_usec()
		_build_grid()
		te = Time.get_ticks_usec()
		_separate()
		tf = Time.get_ticks_usec()
		_contact_player()
		tq = Time.get_ticks_usec()
		_solve_contacts()
		_rs_compare()
	var th := Time.get_ticks_usec()
	contact_loop_us += tq - tf
	contact_solve_us += th - tq
	_process_releases()
	var tg := Time.get_ticks_usec()
	var pf := _prof
	pf[0] = lerpf(pf[0], float(tb - ta2 + ts - ta), 0.05)
	pf[9] = lerpf(pf[9], float(ta2 - ts), 0.05)
	pf[1] = lerpf(pf[1], float(tc - tb), 0.05)
	pf[2] = lerpf(pf[2], float(td - tc), 0.05)
	pf[3] = lerpf(pf[3], float(te - td), 0.05)
	pf[4] = lerpf(pf[4], float(tf - te), 0.05)
	pf[5] = lerpf(pf[5], float(resolve_count), 0.05)
	pf[6] = lerpf(pf[6], float(occupied.size()), 0.05)
	var ps := _prof_sum
	ps[5] += float(resolve_count)
	resolve_count = 0
	pf[7] = lerpf(pf[7], float(th - tf), 0.05)
	pf[8] = lerpf(pf[8], float(tg - th), 0.05)     # _process_releases (eerder in 'contact')
	_prof_ticks += 1
	ps[0] += float(tb - ta2 + ts - ta)
	ps[9] += float(ta2 - ts)
	ps[1] += float(tc - tb)
	ps[2] += float(td - tc)
	ps[3] += float(te - td)
	ps[4] += float(tf - te)
	ps[6] += float(occupied.size())
	ps[7] += float(th - tf)
	ps[8] += float(tg - th)
	ps[11] += 1.0
	if _prof_alive_min < 0 or n < _prof_alive_min:
		_prof_alive_min = n
	if n > _prof_alive_max:
		_prof_alive_max = n
	if _slow_until > 0.0 and now >= _slow_until:
		_slow_until = 0.0
		PlayerStats.clear_source("enemy:Slow")
	if _freeze_until > 0.0 and now >= _freeze_until:
		_freeze_until = 0.0
		PlayerStats.clear_source("enemy:Freeze")
	last_tick_usec = Time.get_ticks_usec() - t0
	tick_usec_avg = lerpf(tick_usec_avg, float(last_tick_usec), 0.05)
	ps[10] += float(last_tick_usec)
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]


## Sommen sinds het begin van deze EnemyManager (nooit terug op 0), voor wie per interval meet (perf_log, Bench): neem
## het verschil met je vorige oproep en deel door het verschil in tikken; meerdere lezers storen elkaar dus niet.
## [0] tikken (vaste stappen met vijanden-tik; gepauzeerde tellen niet), [1] de hele vijanden-tik (µs), [2 ..] de delen
## in de volgorde van _PROF_KEYS (µs; "pairs" en "occupied" zijn aantallen), dan vragen aan Jolt (resolve) en
## overgeslagen vragen (resolve, klimmen, spawn-plek; obstakel-raster, versie 4). Kost ~1 µs (pc), niet per tik.
func prof_totals() -> PackedFloat64Array:
	var nk := _PROF_KEYS.size()
	var r := PackedFloat64Array()
	r.resize(nk + 4)
	if _prof_sum.size() < nk + 2:
		return r
	r[0] = _prof_sum[nk + 1]
	r[1] = _prof_sum[nk]
	for k in nk:
		r[k + 2] = _prof_sum[k]
	var q := 0
	var sk := 0
	if obstacles:
		q = obstacles.stat_q
		sk = obstacles.stat_skip + obstacles.stat_cskip
	if _rs_og:
		var rc: PackedInt64Array = _rs.obst_counts()      # [vragen, overgeslagen, (check), (check), klim overgeslagen]
		q += rc[0]
		sk += rc[1] + rc[4]
	r[nk + 2] = q
	r[nk + 3] = sk
	return r


## Gemiddelde per vaste stap sinds de vorige prof_interval() (één lezer, bv. test_enemies; anderen nemen prof_totals).
## Sleutels: "ticks" (0 = geen tik, dan alleen die sleutel), "tick" (µs), de delen van _PROF_KEYS, "alive_min"/"alive_max"
## (vijanden in het interval) en, als er vragen waren, "obj_q" en "obj_skip" (per tik).
func prof_interval() -> Dictionary:
	var t := prof_totals()
	var p := _prof_iv
	_prof_iv = t
	if p.size() != t.size():
		p = PackedFloat64Array()
		p.resize(t.size())
	var n := t[0] - p[0]
	var amin := _prof_alive_min
	var amax := _prof_alive_max
	_prof_alive_min = -1
	_prof_alive_max = 0
	if n <= 0.0:
		return {"ticks": 0}
	var nk := _PROF_KEYS.size()
	var d := {"ticks": int(n), "tick": (t[1] - p[1]) / n}
	for k in nk:
		d[_PROF_KEYS[k]] = (t[k + 2] - p[k + 2]) / n
	d["alive_min"] = maxi(amin, 0)
	d["alive_max"] = amax
	var q := t[nk + 2] - p[nk + 2]
	var sk := t[nk + 3] - p[nk + 3]
	if q + sk > 0.0:
		d["obj_q"] = q / n
		d["obj_skip"] = sk / n
	return d


func _prof_dict() -> Dictionary:
	var d := {}
	if _prof_ticks > 0:
		for k in _PROF_KEYS.size():
			d[_PROF_KEYS[k]] = _prof[k]
	return d


func _process(_d: float) -> void:
	if MyTime.paused:
		return
	var t0 := Time.get_ticks_usec()
	var pk := PERF_LOG.sys_in(PERF_LOG.S_EN) if PERF_LOG.sys_on else -9   # [perf sys]
	if not is_time_frozen():
		anim_clock += MyTime.delta
	if _rs != null and _rs_frame_ready():
		if _rs_check:
			_rs_frame_probe(MyTime.delta)
		else:
			_rs_frame_animations(MyTime.delta)
	else:
		_frame_animations(MyTime.delta)
	_process_releases()
	renderer.update_render()
	last_render_usec = Time.get_ticks_usec() - t0
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]


func _update_player_cache() -> void:
	_player = U.player()
	var st: Variant = Run.stage
	_map = null
	if st and is_instance_valid(st):
		var sid: int = (st as Object).get_instance_id()
		if sid != _pc_stage_id:
			_pc_stage_id = sid
			_pc_stage_map = "map" in st
		if _pc_stage_map:
			_map = st.get("map")
	if _map != null and not is_instance_valid(_map):
		_map = null
	var mid := _map.get_instance_id() if _map != null else 0
	if mid != _pc_map_id:
		_pc_map_id = mid
		_pc_map_gh = _map != null and _map.has_method("ground_height")
		_pc_map_bounds = _map != null and _map.has_method("bounds")
		_pc_map_sb = _map != null and _map.has_method("spawn_blocked")
	var g: Variant = _map.get("grid") if _map != null else null
	if not (g is MapGrid):
		g = null
	if g != _grid:
		_grid = g
		if _grid != null:
			_g_n = _grid.n
			_g_w = _grid.w
			_g_th = _grid.th
			_g_sc = _grid.sc
			_g_c0 = _grid.c0
			_g_tile_h = _grid.tile_h
			_g_dir_x = _grid.dir_x
			_g_dir_z = _grid.dir_z
	if _player:
		var pid := _player.get_instance_id()
		if pid != _pc_player_id:
			_pc_player_id = pid
			_pc_player_center = _player.has_method("center_position")
		if _pc_player_center:
			_pcenter = _player.center_position()
		else:
			_pcenter = (_player as Node3D).global_position + Vector3.UP * 1.5
		var v: Variant = _player.get("velocity")
		_pvel = v if v is Vector3 else Vector3.ZERO
		var cr: Variant = _player.get("collider_radius")
		var ch: Variant = _player.get("collider_height")
		_prad = float(cr) if cr != null else PLAYER_RADIUS
		_phgt = float(ch) if ch != null else PLAYER_HEIGHT
	else:
		_pvel = Vector3.ZERO
	spawn_positions.update_bias(_pvel)
	# snelheidsfactor van EnemyStats.GetSpeed, voor deze tik gedeeld door alle vijanden. tier_speed hangt alleen af van
	# Run.tier en de kaart (MapData.eMap): één keer per tier en kaart (E1, 24-10; was elke tik Run.map_data(), 9x replace)
	if Run.tier != _pc_tier_t or Run.map_name != _pc_tier_map:
		_pc_tier_t = Run.tier
		_pc_tier_map = Run.map_name
		_pc_tier_speed = Scaling.tier_speed()
	_speed_factor = _pc_tier_speed * PlayerStats.get_stat("EnemySpeedMultiplier") \
			* (Scaling.speed_addition() + 1.0 + Scaling.difficulty() * 0.5)
	_max_speed = Scaling.max_speed()
	if _map and _pc_map_bounds:
		var b: AABB = _map.bounds()
		if b.size != Vector3.ZERO:
			_dead_y = b.position.y - 10.0 + 1.0   # MapInfo.DespawnEnemyHeight = lower.y − 10; drempel ≤ + 1 [B]


## Enemy.MyFixedUpdate (doc 6 §5.2): aanval-tik → TryTeleport → despawn-timer → beweging → EnemyBehaviour →
## VerifyPosition → flits-einde → nieuwe debuffs.
func _enemy_fixed_update(i: int, now: float) -> void:
	var ctrl = attack_ctrl[i]
	if ctrl != null and allow_attacks[i]:
		ctrl.tick()
	var st := state[i]
	if (st == ST_DEFAULT or st == ST_FOLLOW) and now >= next_tp_check[i]:
		_try_teleport(i, now)
		st = state[i]
	if despawn_at[i] > 0.0 and now > despawn_at[i] and st != ST_TELEPORTING:
		_start_despawn(i)
		return
	# EnemyMovementRb.MyFixedUpdate: Sucked telt zijn tijd en stopt na maxSuckTime (15 s) [B]
	if sucked[i]:
		suck_time[i] += MyTime.fixed_delta
		if suck_time[i] > types.types[tidx[i]].data.get("maxSuckTime", 15.0):
			sucked[i] = 0
			suck_node.erase(i)
	# EnemyMovementRb.MyFixedUpdate (alleen als CanMove: state 0 of 3, niet kinematic)
	if st == ST_DEFAULT or st == ST_FOLLOW:
		if next_step[i] <= now:
			_find_next_position(i, now)
		var k := kb[i]
		if k.x != 0.0 or k.y != 0.0 or k.z != 0.0:
			k = k.lerp(Vector3.ZERO, clampf(MyTime.fixed_delta * KNOCKBACK_RESET, 0.0, 1.0))
			if k.length_squared() <= 1.0:
				k = Vector3.ZERO
			kb[i] = k
		var dv := des_vel[i]
		var vyy := vy[i]
		if flying[i]:
			vyy = dv.y
			var fk := fly_knock[i]
			if fk > 0.0:
				vyy += fk
				fly_knock[i] = fk - GRAVITY * MyTime.fixed_delta
		vel[i] = Vector3(k.x + dv.x, vyy, dv.z + k.z)
		# draaien: als het kijkverschil > 8° is, Lerp met Time.deltaTime (= vaste stap) × 10 × timeScale [B]
		if can_rotate[i]:
			var cur := fposmod(rad_to_deg(yaw[i]), 360.0)
			var want := fposmod(rad_to_deg(des_yaw[i]), 360.0)
			if absf(want - cur) > 8.0:
				yaw[i] = lerp_angle(yaw[i], des_yaw[i], clampf(MyTime.fixed_delta * 10.0 * MyTime.time_scale, 0.0, 1.0))
	# EnemyBehaviour.FixedUpdate: BoomerSpider sterft op < 5 m en ontploft [B]
	if is_spider[i] and dist[i] < 5.0 and life[i] == L_ALIVE:
		_spider_explode(i)
		return
	# VerifyPosition elke 5 s: onder MapInfo.DespawnEnemyHeight + 1 → terug naar de pool (ook bazen) [B]
	if now >= next_verify[i]:
		next_verify[i] = now + 5.0
		if pos[i].y <= _dead_y:
			_pending_release.append(i)
	# nieuwe debuffs (AddDebuffImplementation)
	if has_queue[i]:
		has_queue[i] = 0
		var q: Dictionary = debuff_queue[i]
		var items := q.duplicate()
		q.clear()
		for e in items:
			_add_debuff_impl(i, e, items[e])


## Tijdstop, de natuurkunde-stap: Enemy.Freeze / StopMovement zet de Rigidbody op kinematic en CanMove is onwaar
## (GameManager.IsTimeFreeze) [B]; hij staat dus helemaal stil, ook in het beeld. _integrate draait niet, dus hier
## prev_pos = pos: anders tekende enemy_render.gd een vijand die net liep elk beeld ergens tussen zijn laatste twee
## standen (interpolatie-fractie), en die trilde heen en weer (megakips melding 17-10).
func _hold_still() -> void:
	for k in alive.size():
		var i := alive[k]
		prev_pos[i] = pos[i]


## Tijdens een tijdstop: geen beweging, aanval of teleport; wel debuffs verwerken.
func _frozen_update(i: int) -> void:
	vel[i] = Vector3.ZERO
	if has_queue[i]:
		has_queue[i] = 0
		var q: Dictionary = debuff_queue[i]
		var items := q.duplicate()
		q.clear()
		for e in items:
			_add_debuff_impl(i, e, items[e])


## EnemyMovementRb.FindNextPosition [B]
func _find_next_position(i: int, now: float) -> void:
	var p := pos[i]
	var tgt := _pcenter if not (sucked[i] or runs[i]) else _target_position(i)   # gewoon geval zonder aanroep
	var d := p.distance_to(tgt)
	dist[i] = d
	var delay := 0.0
	if d >= 20.0 and MyTime.final_swarm_timer <= 60.0:
		if d < 40.0:
			delay = 0.2
		elif d < 80.0:
			delay = 0.5
		elif d < 150.0:
			delay = 1.0
		elif d < 300.0:
			delay = 3.0
		else:
			delay = 5.0
	next_step[i] = now + delay
	var off := minf(d * 0.4, 50.0) if d >= 20.0 else 0.0
	var tp := tgt + offset_bias[i] * off
	var dir: Vector3
	if flying[i]:
		dir = (tp + Vector3(0.0, 2.6, 0.0) - p).normalized()   # flyingOffset (1,6 omhoog) + omhoog [B]
	else:
		dir = Vector3(tp.x - p.x, 0.0, tp.z - p.z).normalized()
	var v := dir * _get_speed(i, now)
	# SetVelocity: Stun → 0, Freeze → × 0,3 (DebuffIce.slowMultiplier); × timeScale [B]
	var dm := debuff_mask[i]
	if dm & DB_STUN:
		v = Vector3.ZERO
	elif dm & DB_FREEZE:
		v *= 0.3
	des_vel[i] = v * MyTime.time_scale
	var fx := tp.x - p.x
	var fz := tp.z - p.z
	if fx * fx + fz * fz > 1e-10:
		des_yaw[i] = atan2(fx, fz)
	can_rotate[i] = 0 if (dm & DB_STUN) else 1


## EnemyMovementRb.GetTargetPosition: wegrennen (gespiegeld punt) of de speler (Rigidbody-positie).
func _target_position(i: int) -> Vector3:
	if sucked[i]:
		var hole: Variant = suck_node.get(i)
		if hole != null and is_instance_valid(hole):
			suck_target[i] = (hole as Node3D).global_position
		return suck_target[i]
	if not runs[i]:
		return _pcenter
	var p := pos[i]
	var t = types.types[tidx[i]]
	var run: bool = (t.run_from_player and hp[i] < max_hp[i]) or (min_stay[i] > 0.0 and dist[i] < min_stay[i])
	if run:
		return (p - _pcenter) + p
	return _pcenter


## EnemyMovementRb.GetSpeed: Enemy.GetSpeed hoogstens elke 2 s [B]
func _get_speed(i: int, now: float) -> float:
	if next_speed[i] <= now:
		next_speed[i] = now + 2.0
		stored_speed[i] = _enemy_get_speed(i)
	if sucked[i] and stored_speed[i] >= 20.0:
		return 20.0                       # Sucked: hoogstens 20 [B]
	return stored_speed[i]


## Enemy.GetSpeed: 0 tussen min- en max-afstand; × 1,1 bij Challenge; × speedMultiplier [B]
func _enemy_get_speed(i: int) -> float:
	if min_stay[i] > 0.0 and dist[i] > min_stay[i] and dist[i] < max_stay[i]:
		return 0.0
	var t = types.types[tidx[i]]
	var sp: float
	if t.ename_id == Scaling.ENAME_GHOST_KING:
		sp = t.speed
	else:
		sp = clampf(t.speed * _speed_factor, 0.0, _max_speed)
	var f := 1.1 if (flags[i] & Scaling.FLAG_CHALLENGE) else 1.0
	return sp * f * speed_mult[i]


## Enemy.TryTeleport [B]: gespiegeld om de speler (2 × speler − vijand), binnen de kaartgrenzen ± 1.
func _try_teleport(i: int, now: float) -> void:
	next_tp_check[i] = now + tp_interval[i]
	if hp[i] <= 0.0 or _player == null:
		return
	var t = types.types[tidx[i]]
	if dist[i] < tp_threshold[i] or t.tp_cooldown <= 0.0 or now < t.tp_cooldown + last_tp_time[i]:
		return
	var p := pos[i]
	var x := 2.0 * _pcenter.x - p.x
	var z := 2.0 * _pcenter.z - p.z
	var b := map_bounds()
	if b.size != Vector3.ZERO:
		if x > b.end.x:
			x = b.end.x - 1.0
		elif x < b.position.x:
			x = b.position.x + 1.0
		if z > b.end.z:
			z = b.end.z - 1.0
		elif z < b.position.z:
			z = b.position.z + 1.0
	var g := ground_at(x, z)
	if is_nan(g):
		return
	last_tp_time[i] = now
	_start_teleport(i, Vector3(x, g + height[i] * 0.5, z), false)


## Enemy.StartTeleporting: collider uit, stil, state Teleporting; zakken (−1,25 × meshHeight, InOutQuad) en/of
## opkomen, elk teleportTime lang. skip_start = alleen opkomen (spawn).
func _start_teleport(i: int, to: Vector3, skip_start: bool) -> void:
	if state[i] == ST_TELEPORTING and not skip_start:
		return
	state[i] = ST_TELEPORTING
	vel[i] = Vector3.ZERO
	tp_to[i] = to
	tp_t[i] = 0.0
	if skip_start:
		_teleport_arrive(i)
	else:
		tp_phase[i] = 1
		sink[i] = 0.0


func _teleport_arrive(i: int) -> void:
	pos[i] = tp_to[i]
	prev_pos[i] = tp_to[i]
	# Enemy.StartTeleporting: op de nieuwe plek EnemySpawnParticles.Set uit enemySpawnFxPool (ook bij een spawn) [B];
	# het geluid van die prefab (enemy_spawn 0,8, RandomSfx, AudioSpamFilter, log-rolloff min 1) [B] prefab_audio.gd.
	# Pool vol (20 tegelijk, UnityFx.POOL_MAX): Get geeft null en er gebeurt niets, ook geen klank [B] Enemy.c:862
	var spawn_fx := not UnityFx.pool_full(PREFAB_AUDIO.ENEMY_SPAWN)
	if spawn_fx:
		PREFAB_AUDIO.play_root(PREFAB_AUDIO.ENEMY_SPAWN, tp_to[i])
	var to_p := _pcenter - tp_to[i]
	if Vector2(to_p.x, to_p.z).length_squared() > 1e-6:
		yaw[i] = atan2(to_p.x, to_p.z)
		des_yaw[i] = yaw[i]
	if spawn_fx:
		_spawn_particles(i, -1.25 * height[i])   # de vijand staat dan nog verzonken (sink hieronder)
	tp_phase[i] = 2
	tp_t[i] = 0.0
	sink[i] = -1.25 * height[i]


## Animaties per beeld (MyTime.deltaTime): teleport, oplossen, wegzakken, opzwellen. k0 .. k1: een deel van alive (de
## Rust-kern doet hetzelfde in frame_begin, zie _rs_frame_animations).
func _frame_animations(dt: float, k0: int = 0, k1: int = -1) -> void:
	for k in range(k0, alive.size() if k1 < 0 else k1):
		var i := alive[k]
		var lf := life[i]
		if lf == L_ALIVE:
			var ph := tp_phase[i]
			if ph == 0:
				continue
			# Enemy.StartTeleporting (coroutine, elke stap: time += deltaTime / teleportTime in float32, zolang
			# time < 1). Pas de stap ná time = 1 komt de vijand aan (en telt die stap al de eerste keer op voor het
			# opkomen) of is het opkomen klaar (collider aan). [B] [M] doc 11 §9: 46 beelden voor 0,75 s.
			var inc := U.f32(U.f32(dt) / maxf(tp_time[i], 0.0001))
			var dh := -1.25 * height[i]
			if ph == 1:
				if tp_t[i] < 1.0:
					var ts := U.f32(inc + tp_t[i])
					tp_t[i] = ts
					sink[i] = dh * U.in_out_quad(minf(ts, 1.0))
					continue
				_teleport_arrive(i)
			if tp_t[i] < 1.0:
				var tr := U.f32(inc + tp_t[i])
				tp_t[i] = tr
				sink[i] = dh + (0.0 - dh) * U.in_out_quad(minf(tr, 1.0))
			else:
				sink[i] = 0.0
				tp_phase[i] = 0
				state[i] = ST_DEFAULT
		elif lf == L_DYING:
			var td := life_t[i] + dt
			life_t[i] = td
			dissolve[i] = clampf(td / DISSOLVE_TIME, 0.0, 1.0)
			if td >= DISSOLVE_TIME:
				_pending_release.append(i)
		elif lf == L_DESPAWN:
			var ts := life_t[i] + dt
			life_t[i] = ts
			sink[i] = -height[i] * clampf(ts / DESPAWN_SINK_TIME, 0.0, 1.0)
			if ts >= DESPAWN_SINK_TIME:
				_pending_release.append(i)
		elif lf == L_EXPLODE:
			_spider_frame(i, dt)


# =====================================================================================================================
# Natuurkunde-stap (wat de Rigidbody's in het origineel deden)
# =====================================================================================================================

func _integrate(dt: float) -> void:
	var now := MyTime.time
	var has_map := _map != null and _pc_map_gh
	for k in alive.size():
		var i := alive[k]
		var p := pos[i]
		prev_pos[i] = p
		if life[i] != L_ALIVE:
			continue
		var st := state[i]
		if st != ST_DEFAULT and st != ST_FOLLOW:
			continue
		var v := vel[i]
		# de snelheidscorrectie van de solver (zie _separate): geldt in de 2 tikken na het zetten (elke cel om de tik)
		if _sep_tick - _vc_t[i] <= 1:
			v = Vector3(v.x + _vc_x[i], v.y, v.z + _vc_z[i])
		# het duwen van de vorige stap (de solver) gaat mee in deze verplaatsing; zo tellen muren en kaartrand ook
		var sx := _sep_x[i]
		var sz := _sep_z[i]
		if sx != 0.0 or sz != 0.0:
			_sep_x[i] = 0.0
			_sep_z[i] = 0.0
			var l := sqrt(sx * sx + sz * sz)
			if l > MAX_DEPENETRATION:
				sx *= MAX_DEPENETRATION / l
				sz *= MAX_DEPENETRATION / l
		var nx := p.x + v.x * dt + sx
		var nz := p.z + v.z * dt + sz
		var ro := root_off[i]
		if flying[i]:
			var ny := p.y + v.y * dt
			var gf: float = (_gh(nx, nz) if has_map else 0.0)
			if is_nan(gf):
				nx = p.x
				nz = p.z
				gf = (_gh(nx, nz) if has_map else 0.0)
			if not is_nan(gf) and ny < gf + ro:
				ny = gf + ro
			# vaste objecten (laag Object): ook vliegers botsen ertegen (enemy_obstacles.gd)
			obstacles.resolve(obj_shape[i], Vector3(nx, ny + cc_y[i], nz), MAX_DEPENETRATION + v.length() * dt, radius[i])
			if obstacles.contacts > 0:
				var pf: Vector3 = obstacles.push
				var gp: float = (_gh(nx + pf.x, nz + pf.z) if has_map else 0.0)
				if not is_nan(gp):
					nx += pf.x
					nz += pf.z
					gf = gp
				ny += pf.y
				if not is_nan(gf) and ny < gf + ro:
					ny = gf + ro
			pos[i] = Vector3(nx, ny, nz)
			continue
		var g: float = (_gh(nx, nz) if has_map else 0.0)
		var bottom := p.y - ro
		var step := radius[i] * 0.5            # [A] een capsule glijdt over een rand tot ongeveer zijn halve straal
		var vyy := vy[i]
		var wall := is_nan(g) or g > bottom + step
		if wall:
			# muur of buiten de kaart: horizontaal tegengehouden
			nx = p.x
			nz = p.z
		# EnemyMovementRb.TryClimbWall [B]: niet klimmend alleen elke 1 + U s een poging (nextClimbCheckTime), klimmend
		# elke tik. Raakt hij een muur van de tegels, of (straal of bol naar het doel, enemy_obstacles.climb_hit) een
		# object, dan 8 m/s omhoog; anders klimt hij niet meer.
		if climbing[i] or now >= next_climb[i]:
			if not climbing[i]:
				next_climb[i] = now + 1.0 + random_offset[i]
			var hit := wall and not is_nan(g)
			if not hit:
				var tgt := _target_position(i)
				hit = obstacles.climb_hit(Vector3(p.x, p.y - height[i] * 0.5, p.z), Vector3(tgt.x - p.x, 0.0, tgt.z - p.z),
						radius[i], (flags[i] & 0x37) != 0)
			climbing[i] = 1 if hit else 0
		if climbing[i]:
			vyy = CLIMB_SPEED
		if wall:
			g = (_gh(nx, nz) if has_map else 0.0)
		var ny2: float
		if climbing[i]:
			ny2 = p.y + vyy * dt
		else:
			vyy -= GRAVITY * dt
			ny2 = p.y + vyy * dt
		# vaste objecten (laag Object): uitduwen langs de normaal, zodat hij om een boom of rots heen glijdt (NoFriction)
		# of erop staat (normaal omhoog: niet verder vallen, niet naar de tegel eronder trekken) [A]. Hooguit wat hij
		# deze tik zelf (en door het duwen van anderen) naar binnen ging, plus 0,2 m (maxDepenetrationVelocity).
		var on := 0
		obstacles.resolve(obj_shape[i], Vector3(nx, ny2 + cc_y[i], nz),
				MAX_DEPENETRATION + sqrt(v.x * v.x + v.z * v.z + vyy * vyy) * dt + sqrt(sx * sx + sz * sz), radius[i])
		if obstacles.contacts > 0:
			var ps: Vector3 = obstacles.push
			var gq: float = (_gh(nx + ps.x, nz + ps.z) if has_map else 0.0)
			if is_nan(gq) or gq > ny2 + ps.y - ro + step:
				# zou hem in een muur van de tegels of van de kaart duwen: horizontaal blijft hij staan
				nx = p.x
				nz = p.z
				g = (_gh(nx, nz) if has_map else 0.0)
			else:
				nx += ps.x
				nz += ps.z
				g = gq
			ny2 += ps.y
			if obstacles.up_n > 0.5:
				on = 1
				if vyy < 0.0:
					vyy = 0.0
			elif obstacles.down_n < -0.5 and vyy > 0.0 and not climbing[i]:
				vyy = 0.0
		on_obj[i] = on
		if not is_nan(g):
			var rest := g + ro
			if ny2 <= rest or (vyy <= 0.0 and ny2 - rest < 0.35 and not climbing[i] and on == 0):
				ny2 = rest
				vyy = 0.0
		pos[i] = Vector3(nx, ny2, nz)
		vy[i] = vyy


## Ruimtelijk raster (cellen van 4 m rond de speler; grote vijanden apart).
func _build_grid() -> void:
	_rs_qs = false                   # dit raster bouwde GDScript: query_sphere ook in GDScript
	if _rs_scan_on:
		_rs_scan_link(false)         # versie 5: Combat.scan en de projectielen weer in GDScript
	cell_head.fill(-1)
	occupied.resize(0)
	far_list.resize(0)
	big_list.resize(0)
	grid_ox = floorf((_pcenter.x - float(GW) * CELL * 0.5) / CELL) * CELL
	grid_oz = floorf((_pcenter.z - float(GW) * CELL * 0.5) / CELL) * CELL
	for k in alive.size():
		var i := alive[k]
		if life[i] != L_ALIVE or state[i] == ST_TELEPORTING:
			continue
		var p := pos[i]
		_px[i] = p.x
		_pz[i] = p.z
		_py[i] = p.y + cc_y[i]
		_hh[i] = height[i] * 0.5
		_kin[i] = 1 if (state[i] == ST_IDLE or _frozen) else 0   # tijdstop: Enemy.Freeze → kinematic [B]
		if radius[i] > SMALL_RADIUS:
			big_list.append(i)
			continue
		var cx := int(floorf((p.x - grid_ox) / CELL))
		var cz := int(floorf((p.z - grid_oz) / CELL))
		if cx < 0 or cz < 0 or cx >= GW or cz >= GW:
			far_list.append(i)
			continue
		var c := cz * GW + cx
		var h := cell_head[c]
		if h < 0:
			occupied.append(c)
			cell_rmax[c] = radius[i]
		elif radius[i] > cell_rmax[c]:
			cell_rmax[c] = radius[i]
		cell_next[i] = h
		cell_head[c] = i


## Duwen tussen vijanden (de Rigidbody-solver van het origineel; massa-verhouding; kinematic duwt maar wijkt niet) [A].
## Snel pad: alle kandidaat-paren via het raster (eigen cel + vier buurcellen "vooruit", elk paar één keer);
## alleen bij overlap een functie-aanroep.
func _separate() -> void:
	var px := _px
	var pz := _pz
	var rad := radius
	var nxt := cell_next
	var head := cell_head
	# Tot SEP_FULL_MAX vijanden elke tik alle bezette cellen; daarboven de helft (om en om, elk paar elke 2 tikken),
	# voor de snelheid [A]. Om en om maakte een ring van 6 goblins scheef (cellen op verschillende tikken), zodat hij
	# te snel instortte [M] tmp_touch; elke tik: 550 vijanden kosten 2,5 in plaats van 1,1 ms per tik (test_enemies --perf)
	_sep_parity = 1 - _sep_parity
	_sep_tick += 1
	var sep_step := 1 if alive.size() <= SEP_FULL_MAX else 2
	# elke tik alle paren: snelheid-contacten zoals PhysX, ook op een kleine afstand (zie hieronder)
	var immediate := sep_step == 1
	var reach := SPEC_REACH if immediate else 0.0
	var dt := MyTime.fixed_delta
	# Een buurcel overslaan als hij te ver is (zelfde paren, minder werk): de rand van de buurcel ligt al verder dan
	# ri + de grootste straal in die cel + reach. Een vijand in de buurcel ligt voorbij die rand (de cel volgt exact uit
	# floor((x - grid_ox) / CELL)), dus zijn afstand is minstens zo groot en hij kan geen paar zijn. In een dichte
	# menigte (eindzwerm: ~23 vijanden per cel) scheelt dat het grootste deel van de kandidaten.
	var rm := cell_rmax
	for oi in range(0 if sep_step == 1 else _sep_parity, occupied.size(), sep_step):
		var c := occupied[oi]
		var cx := c % GW
		var cz := c / GW
		var right := cx + 1 < GW
		var down := cz + 1 < GW
		var left := cx > 0
		var ex := grid_ox + float(cx + 1) * CELL      # rand naar de rechterbuur (x)
		var wx := ex - CELL                            # rand naar de linkerbuur
		var ez := grid_oz + float(cz + 1) * CELL      # rand naar de buren eronder (z)
		var i := head[c]
		while i >= 0:
			var xi := px[i]
			var zi := pz[i]
			var ri := rad[i]
			var j := nxt[i]
			while j >= 0:
				var dx := px[j] - xi
				var dz := pz[j] - zi
				var rs := ri + rad[j] + reach
				if dx * dx + dz * dz < rs * rs:
					_pairs.append(i); _pairs.append(j)
				j = nxt[j]
			var gx := ex - xi
			if right and gx < ri + rm[c + 1] + reach:
				j = head[c + 1]
				while j >= 0:
					var dx2 := px[j] - xi
					var dz2 := pz[j] - zi
					var rs2 := ri + rad[j] + reach
					if dx2 * dx2 + dz2 * dz2 < rs2 * rs2:
						_pairs.append(i); _pairs.append(j)
					j = nxt[j]
			if down:
				var base := c + GW
				var gz := ez - zi
				if left:
					var gl := xi - wx
					var rl := ri + rm[base - 1] + reach
					if gl * gl + gz * gz < rl * rl:
						j = head[base - 1]
						while j >= 0:
							var dx3 := px[j] - xi
							var dz3 := pz[j] - zi
							var rs3 := ri + rad[j] + reach
							if dx3 * dx3 + dz3 * dz3 < rs3 * rs3:
								_pairs.append(i); _pairs.append(j)
							j = nxt[j]
				if gz < ri + rm[base] + reach:
					j = head[base]
					while j >= 0:
						var dx4 := px[j] - xi
						var dz4 := pz[j] - zi
						var rs4 := ri + rad[j] + reach
						if dx4 * dx4 + dz4 * dz4 < rs4 * rs4:
							_pairs.append(i); _pairs.append(j)
						j = nxt[j]
				if right:
					var rr := ri + rm[base + 1] + reach
					if gx * gx + gz * gz < rr * rr:
						j = head[base + 1]
						while j >= 0:
							var dx5 := px[j] - xi
							var dz5 := pz[j] - zi
							var rs5 := ri + rad[j] + reach
							if dx5 * dx5 + dz5 * dz5 < rs5 * rs5:
								_pairs.append(i); _pairs.append(j)
							j = nxt[j]
			i = nxt[i]
	# grote vijanden tegen hun buren
	for b in big_list:
		var rb := radius[b] + SMALL_RADIUS + reach
		var bx0 := maxi(int(floorf((px[b] - rb - grid_ox) / CELL)), 0)
		var bx1 := mini(int(floorf((px[b] + rb - grid_ox) / CELL)), GW - 1)
		var bz0 := maxi(int(floorf((pz[b] - rb - grid_oz) / CELL)), 0)
		var bz1 := mini(int(floorf((pz[b] + rb - grid_oz) / CELL)), GW - 1)
		for cz2 in range(bz0, bz1 + 1):
			for cx2 in range(bx0, bx1 + 1):
				var j2 := head[cz2 * GW + cx2]
				while j2 >= 0:
					var dx6 := px[j2] - px[b]
					var dz6 := pz[j2] - pz[b]
					var rs6 := rad[b] + rad[j2] + reach
					if dx6 * dx6 + dz6 * dz6 < rs6 * rs6:
						_pairs.append(b); _pairs.append(j2)
					j2 = nxt[j2]
	for a in big_list.size():
		for bb in range(a + 1, big_list.size()):
			var ia := big_list[a]
			var ib := big_list[bb]
			var dx7 := px[ib] - px[ia]
			var dz7 := pz[ib] - pz[ia]
			var rs7 := rad[ia] + rad[ib] + reach
			if dx7 * dx7 + dz7 * dz7 < rs7 * rs7:
				_pairs.append(ia); _pairs.append(ib)
	# overlappende paren afhandelen (één lus, zonder functie-aanroep per paar)
	var pr := _pairs
	var np := pr.size()
	var q := 0
	while q < np:
		var i3 := pr[q]
		var j3 := pr[q + 1]
		q += 2
		if absf(_py[i3] - _py[j3]) > _hh[i3] + _hh[j3]:
			continue      # verticaal geen overlap (vliegers boven grondvijanden)
		var ki := _kin[i3]
		var kj := _kin[j3]
		if ki and kj:
			continue
		var dxp := px[j3] - px[i3]
		var dzp := pz[j3] - pz[i3]
		var d := sqrt(dxp * dxp + dzp * dzp)
		var nxp: float
		var nzp: float
		if d < 1e-4:
			var ang := float((i3 * 7919 + j3 * 104729) % 628) * 0.01
			nxp = cos(ang)
			nzp = sin(ang)
			d = 0.0
		else:
			nxp = dxp / d
			nzp = dzp / d
		var pen := rad[i3] + rad[j3] - d
		var allow := 0.0
		var allow_v := 0.0
		if immediate:
			# Zoals PhysX: alleen een contact als de opening aan het begin van de stap (vóór deze _integrate) kleiner is dan
			# PAIR_OFFSET; dan mag de nadering die opening dichten. Een indringing aan het begin geeft in de plaats-rondes een
			# uit-elkaar-snelheid van 80 % (hoogstens 10 m/s), in de snelheid-ronde niets (_solve_contacts). Zo blijven
			# rakende goblins op 2,200 m, zoals in het origineel [M] scheve ring (eerder 100 % en ook een contact bij een
			# grotere opening: de ring brak 0,3 s te vroeg open).
			var a := (vel[i3].x - vel[j3].x) * nxp + (vel[i3].z - vel[j3].z) * nzp
			var gap0 := -pen + a * dt
			if gap0 >= PAIR_OFFSET:
				continue
			if gap0 >= 0.0:
				allow = gap0 / dt
				allow_v = allow
			else:
				allow = -minf(-gap0 * CONTACT_DEPENETRATE, MAX_DEPENETRATION) / dt
		else:
			if pen <= 0.0:
				continue
			var wi := 0.0
			var wj := 0.0
			if ki:
				wj = pen
			elif kj:
				wi = pen
			else:
				var mi := mass[i3]
				var mj := mass[j3]
				var inv := pen / (mi + mj)
				wi = mj * inv
				wj = mi * inv
			_sep_x[i3] -= nxp * wi
			_sep_z[i3] -= nzp * wi
			_sep_x[j3] += nxp * wj
			_sep_z[j3] += nzp * wj
		# voor de snelheid-solver hieronder
		if _vc_t[i3] != _sep_tick:
			_vc_t[i3] = _sep_tick
			_vc_x[i3] = 0.0
			_vc_z[i3] = 0.0
		if _vc_t[j3] != _sep_tick:
			_vc_t[j3] = _sep_tick
			_vc_x[j3] = 0.0
			_vc_z[j3] = 0.0
		_vpairs.append(i3); _vpairs.append(j3)
		_vnorm.append(nxp); _vnorm.append(nzp)
		_vallow.append(allow)
		_vallow_v.append(allow_v)
		_vlam.append(0.0)
	resolve_count = np / 2
	_pairs.resize(0)


## Aanraking met de speler (MyPlayer.OnCollisionStay) [B]: per vijand 0,3 s wachttijd; schade EnemyStats.GetDamage,
## knockback 3, vlaggen None, bron "Enemy". Ook de duw: in het origineel is de speler een gewoon Rigidbody van 60 kg
## (SetKinematic zet alleen de zwaartekracht uit), dus een vijand die tegen hem aan loopt duwt hem mee. Hier: de
## overlap wordt verdeeld naar massa en de speler krijgt de snelheid van een niet-verende botsing langs de normaal
## [A]; gemeten in het origineel (re/meter, scenario spawns): een stilstaande Fox wordt zo met ~2,6-2,8 m/s
## weggeduwd.
func _contact_player() -> void:
	_contact_tick += 1
	if _player == null:
		return
	if _player.get("is_teleporting") == true:
		return
	var now := MyTime.time
	var pc := _pcenter
	var phh := _phgt * 0.5 - _prad
	var reach := _prad + SMALL_RADIUS + CONTACT_SKIN + SPEC_REACH
	var cx0 := maxi(int(floorf((pc.x - reach - grid_ox) / CELL)), 0)
	var cx1 := mini(int(floorf((pc.x + reach - grid_ox) / CELL)), GW - 1)
	var cz0 := maxi(int(floorf((pc.z - reach - grid_oz) / CELL)), 0)
	var cz1 := mini(int(floorf((pc.z + reach - grid_oz) / CELL)), GW - 1)
	var cand := PackedInt32Array()
	var push_pos := Vector3.ZERO      # verplaatsing van de speler door duwende vijanden
	var immediate := alive.size() <= SEP_FULL_MAX
	for cz in range(cz0, cz1 + 1):
		for cx in range(cx0, cx1 + 1):
			var i := cell_head[cz * GW + cx]
			while i >= 0:
				cand.append(i)
				i = cell_next[i]
	cand.append_array(big_list)
	for i in cand:
		if life[i] != L_ALIVE or state[i] == ST_TELEPORTING:
			continue
		var p := pos[i]
		var ey := p.y + cc_y[i]
		var er := radius[i]
		var ehh := maxf(0.0, height[i] * 0.5 - er)
		var dx := p.x - pc.x
		var dz := p.z - pc.z
		var dxz2 := dx * dx + dz * dz
		var gap := maxf(0.0, absf(ey - pc.y) - ehh - phh)
		var rs := _prad + er + CONTACT_SKIN
		var near := dxz2 < (rs + SPEC_REACH) * (rs + SPEC_REACH)
		var dd := 0.0
		var pen := 0.0
		var nx := 1.0
		var nz := 0.0
		var gap0 := 0.0
		if near:
			dd = sqrt(dxz2)
			pen = (_prad + er) - dd
			if dd > 1e-4:
				nx = dx / dd
				nz = dz / dd
			if immediate:
				# Zoals PhysX: de opening aan het begin van de stap (vijand nog niet bewogen, speler al met v1) bepaalt of er een
				# contact is (alleen binnen CONTACT_OFFSET) en hoeveel nadering mag. Is die opening groter, dan is er deze stap
				# geen contact, ook al zit de vijand er na zijn stap in: PhysX maakt contacten vóór de stap. Gemeten met één
				# goblin op een stilstaande Fox: in het origineel zakt hij 0,010 m in de speler zonder duw, de stap erna meteen
				# 1,42 m/s (volledig inelastisch: 30 kg x 4,25 / 90 kg), dan 2,36, 2,99, 2,87, 2,82 [M] duwen_test. De
				# indringing gaat weg in de plaats-rondes van _solve_contacts, samen met de andere contacten.
				var a := (_pvel.x - vel[i].x) * nx + (_pvel.z - vel[i].z) * nz
				gap0 = -pen + a * MyTime.fixed_delta
		# snelheid-contact (zie _solve_contacts); een vijand in ST_IDLE is kinematic en wijkt niet. Tijdstop: ook
		# kinematic (Enemy.Freeze, _kin); de speler botst ertegen en stopt, de vijand wijkt niet [B] [M] tijdstop
		if gap == 0.0 and (state[i] != ST_IDLE or _frozen) and near:
			if immediate:
				if gap0 < CONTACT_OFFSET:
					_pc_i.append(i)
					_pc_n.append(nx); _pc_n.append(nz)
					if gap0 >= 0.0:
						_pc_b.append(gap0 / MyTime.fixed_delta)
						_pc_v.append(gap0 / MyTime.fixed_delta)
					else:
						_pc_b.append(-minf(-gap0 * CONTACT_DEPENETRATE, MAX_DEPENETRATION) / MyTime.fixed_delta)
						_pc_v.append(0.0)
					_pc_lam.append(0.0)
			else:
				if pen > 0.0:
					var push := minf(pen, MAX_DEPENETRATION)
					var me: float = mass[i]
					var share_p := 1.0 if _kin[i] else me / (me + PLAYER_MASS)
					var g := ground_at(p.x + nx * push * (1.0 - share_p), p.z + nz * push * (1.0 - share_p))
					if not is_nan(g) and not _kin[i]:
						pos[i] = Vector3(p.x + nx * push * (1.0 - share_p), p.y, p.z + nz * push * (1.0 - share_p))
					push_pos -= Vector3(nx, 0.0, nz) * push * share_p
				# PhysX maakt al een contact binnen de contactOffset: de solver laat dan alleen de nadering toe die de opening
				# in deze stap dicht (Calcium: eerder flikkerend duwen en 14 x extra Skating) [M] geluid_wapen Calcium
				if pen > -CONTACT_OFFSET_MANY:
					_pc_i.append(i)
					_pc_n.append(nx); _pc_n.append(nz)
					_pc_b.append(maxf(-pen, 0.0) / MyTime.fixed_delta)
					_pc_v.append(maxf(-pen, 0.0) / MyTime.fixed_delta)
					_pc_lam.append(0.0)
		# Aanraking (MyPlayer.OnCollisionStay): tot SEP_FULL_MAX vijanden zoals PhysX, alleen als de opening aan het begin
		# van de stap kleiner is dan CONTACT_OFFSET (bij een hoogteverschil: de afstand tussen de capsules). Eerder telde de
		# plek na de stap met een marge van 0,05 m: de eerste klap (Aegis-blok) viel 1-2 stappen te vroeg [M] geluid_aegis_lang.
		if immediate:
			if not near:
				continue
			if gap == 0.0:
				if gap0 >= CONTACT_OFFSET:
					continue
			else:
				var hz := maxf(gap0 + _prad + er, 0.0)
				var r0 := _prad + er + CONTACT_OFFSET
				if hz * hz + gap * gap >= r0 * r0:
					continue
		elif dxz2 + gap * gap >= rs * rs:
			continue
		# PhysX meldt de eerste tik als OnCollisionEnter; MyPlayer heeft alleen OnCollisionStay, dus de eerste klap
		# komt een tik later [B] [M] doc 11 §9 (na het opkomen 0,03-0,05 s later dan de namaak eerst deed)
		var stay := contact_seen[i] == _contact_tick - 1
		contact_seen[i] = _contact_tick
		if not stay or now < contact_next[i]:
			continue
		contact_next[i] = now + CONTACT_COOLDOWN
		PERF_LOG.cnt[PERF_LOG.C_CONTACT] += 1     # [perf] contactklap geprobeerd (teller van M0)
		var t = types.types[tidx[i]]
		# E1: zie _contact_can_hit; de lijst voor --rust-check krijgt elke klap (damage_player noteert hem zelf)
		if _contact_can_hit():
			var dir := Vector3(pc.x - p.x, 0.0, pc.z - p.z)
			dir = dir.normalized() if dir.length_squared() > 1e-8 else Vector3.FORWARD
			damage_player(Scaling.get_damage(t, flags[i]), CONTACT_KNOCKBACK, dir, 0, slot_to_id(i), {"contact": true})
		elif _rs_rec:
			var dir2 := Vector3(pc.x - p.x, 0.0, pc.z - p.z)
			dir2 = dir2.normalized() if dir2.length_squared() > 1e-8 else Vector3.FORWARD
			_rs_ref_hits.append([slot_to_id(i), dir2])
		if t.is_poison:
			poison_player(6.0)
	_push_pos = push_pos


## De snelheidscorrectie van deze stap meteen als verplaatsing (één keer per vijand; niet in een muur).
func _apply_vc_now(i: int, dt: float) -> void:
	if _vc_t[i] != _sep_tick:
		return
	_vc_t[i] = -1000000
	var cx := _vc_x[i]
	var cz := _vc_z[i]
	if cx == 0.0 and cz == 0.0:
		return
	var p := pos[i]
	var nx := p.x + cx * dt
	var nz := p.z + cz * dt
	var g := ground_at(nx, nz)
	if is_nan(g) or g > p.y - root_off[i] + radius[i] * 0.5:
		return
	pos[i] = Vector3(nx, p.y, nz)


## Alle contacten van deze tik samen, zoals de solver van PhysX: vijand-paren (uit _separate) en vijand-speler (uit
## _contact_player), niet-verend, alleen duwen, zonder wrijving (NoFriction, combine Minimum [B]). Massa's: speler 60 kg
## [B]; een vijand in ST_IDLE (of tijdens Time) is kinematic: hij wijkt niet.
## Tot SEP_FULL_MAX vijanden PGS zoals PhysX [B] Unity PhysicsManager: per contact een opgebouwde duw (_vlam, _pc_lam) die
## in een volgende ronde ook weer kleiner kan worden, maar nooit < 0. Eerst PGS_POS_ITERATIONS plaats-rondes, met de
## terugduw-snelheid van een indringing (_vallow, _pc_b): de snelheid daarna bepaalt hoe ver alles deze stap beweegt. Dan
## 1 snelheid-ronde zonder terugduwen (_vallow_v, _pc_v): de snelheid die de speler houdt. Zo geeft een indringing een
## verplaatsing maar geen snelheid. Gemeten [M]: één goblin op Fox tik voor tik gelijk (duwen_test); scheve ring van 6
## goblins (Monke): alle goblins en de speler binnen 1 cm tot 3,48 s, daarna kiest de banaan bij een gelijkspel op de
## millimeter een ander eerste doelwit (eerder liep de ring vanaf 3,08 s uiteen; een duw die alleen kon groeien, en de
## terugduw-snelheid bleef bij de speler: Calcium duwde flikkerend en Skating klonk 15-46 keer, origineel 8).
## Daarboven (om en om per cel) de eenvoudige solver: per ronde alleen bijduwen, VEL_ITERATIONS_MANY rondes.
## Vijanden: _vc_x/_vc_z (meteen als verplaatsing, _apply_vc_now; boven SEP_FULL_MAX in _integrate de 2 stappen daarna);
## speler: contact_push(verplaatsing, snelheidswinst).
func _solve_contacts() -> void:
	var nvp := _vpairs.size()
	var npc := _pc_i.size()
	var vpx := _pvel.x
	var vpz := _pvel.z
	var mpx := vpx      # snelheid van de speler na de plaats-rondes: daarmee beweegt hij deze stap
	var mpz := vpz
	var inv_p := 1.0 / PLAYER_MASS
	var pgs := alive.size() <= SEP_FULL_MAX
	for k in npc:
		var i0 := _pc_i[k]
		if _vc_t[i0] != _sep_tick:
			_vc_t[i0] = _sep_tick
			_vc_x[i0] = 0.0
			_vc_z[i0] = 0.0
	if nvp > 0 or npc > 0:
		# Snelheid (x, z) van elke vijand één keer per tik in een eigen lijst: vel verandert niet tijdens de solver, en
		# _vx[i] is precies vel[i].x (zelfde float32), dus dezelfde uitkomst met minder opzoekwerk.
		for k0 in alive.size():
			var s0 := alive[k0]
			var v0 := vel[s0]
			_vx[s0] = v0.x
			_vz[s0] = v0.z
		var np2 := nvp / 2
		# elke ronde dezelfde volgorde, zoals PhysX (om en om vooruit en achteruit liet een perfecte ring van 6 goblins
		# spiegelbeeldig openbreken [M] geluid_wapen)
		var it := 0
		var n_it := PGS_POS_ITERATIONS + 1 if pgs else VEL_ITERATIONS_MANY
		while it < n_it:
			var vel_pass := pgs and it == PGS_POS_ITERATIONS
			if vel_pass:
				# PGS: de snelheden na de plaats-rondes bewaren (daarmee beweegt alles), dan de snelheid-ronde
				for q0 in nvp:
					var s1 := _vpairs[q0]
					_vm_x[s1] = _vc_x[s1]
					_vm_z[s1] = _vc_z[s1]
				for k1 in npc:
					var s2 := _pc_i[k1]
					_vm_x[s2] = _vc_x[s2]
					_vm_z[s2] = _vc_z[s2]
				mpx = vpx
				mpz = vpz
			var al: PackedFloat32Array = _vallow_v if vel_pass else _vallow
			var pb: PackedFloat32Array = _pc_v if vel_pass else _pc_b
			var changed := false
			for qq in np2:
				var q2 := qq * 2
				var a2 := _vpairs[q2]
				var b2 := _vpairs[q2 + 1]
				var nx2 := _vnorm[q2]
				var nz2 := _vnorm[q2 + 1]
				# uit-elkaar-snelheid min de toegestane nadering: < 0 = te snel naar elkaar toe
				var vn := (_vx[b2] + _vc_x[b2] - _vx[a2] - _vc_x[a2]) * nx2 + (_vz[b2] + _vc_z[b2] - _vz[a2] - _vc_z[a2]) * nz2 \
						+ al[qq]
				var dd: float
				if pgs:
					var lam := _vlam[qq]
					var nl := maxf(lam - vn, 0.0)
					dd = nl - lam
					if dd == 0.0:
						continue
					_vlam[qq] = nl
				else:
					if vn >= 0.0:
						continue
					dd = -vn
				changed = true
				var ka := _kin[a2]
				var kb := _kin[b2]
				var ca := 0.0
				var cb := 0.0
				if ka:
					cb = dd
				elif kb:
					ca = dd
				else:
					var ma := mass[a2]
					var mb := mass[b2]
					ca = dd * mb / (ma + mb)
					cb = dd * ma / (ma + mb)
				_vc_x[a2] -= nx2 * ca
				_vc_z[a2] -= nz2 * ca
				_vc_x[b2] += nx2 * cb
				_vc_z[b2] += nz2 * cb
			for k in npc:
				var e := _pc_i[k]
				var nx := _pc_n[2 * k]
				var nz := _pc_n[2 * k + 1]
				# sluiten = (v_speler - v_vijand) . n (n van speler naar vijand), min de toegestane nadering
				var close := (vpx - _vx[e] - _vc_x[e]) * nx + (vpz - _vz[e] - _vc_z[e]) * nz - pb[k]
				var dl0: float
				if pgs:
					var lam2 := _pc_lam[k]
					var nl2 := maxf(lam2 + close, 0.0)
					dl0 = nl2 - lam2
					if dl0 == 0.0:
						continue
					_pc_lam[k] = nl2
				else:
					if close <= 0.0:
						continue
					dl0 = close
				changed = true
				if _kin[e]:
					vpx -= nx * dl0
					vpz -= nz * dl0
					continue
				var inv_e := 1.0 / maxf(float(mass[e]), 0.001)
				var dl := dl0 / (inv_p + inv_e)
				vpx -= nx * dl * inv_p
				vpz -= nz * dl * inv_p
				_vc_x[e] += nx * dl * inv_e
				_vc_z[e] += nz * dl * inv_e
			# Verandert een hele ronde niets, dan de volgende (plaats-)rondes ook niet: door naar de snelheid-ronde, of
			# klaar (zelfde uitkomst).
			if not changed and not vel_pass:
				if not pgs:
					break
				it = PGS_POS_ITERATIONS
			else:
				it += 1
		if pgs:
			# de vijanden bewegen met de correctie na de plaats-rondes
			for q3 in nvp:
				var s3 := _vpairs[q3]
				_vc_x[s3] = _vm_x[s3]
				_vc_z[s3] = _vm_z[s3]
			for k3 in npc:
				var s4 := _pc_i[k3]
				_vc_x[s4] = _vm_x[s4]
				_vc_z[s4] = _vm_z[s4]
		else:
			mpx = vpx
			mpz = vpz
	# PhysX beweegt na de solver met de nieuwe snelheden in dezelfde stap: de vijanden hier meteen de correctie x dt
	# (eerder pas de volgende stap, zodat de speler al wegging en het contact steeds verloren ging) [A]. Boven
	# SEP_FULL_MAX (om en om per cel) blijft de correctie de 2 stappen daarna gelden (_integrate).
	if pgs:
		var dt := MyTime.fixed_delta
		for q4 in nvp:
			var i4 := _vpairs[q4]
			if _vc_t[i4] == _sep_tick:           # anders doet _apply_vc_now niets (al gedaan): geen aanroep
				_apply_vc_now(i4, dt)
		for k4 in npc:
			_apply_vc_now(_pc_i[k4], dt)
	_vpairs.resize(0)
	_vnorm.resize(0)
	_vallow.resize(0)
	_vallow_v.resize(0)
	_vlam.resize(0)
	_pc_i.resize(0)
	_pc_n.resize(0)
	_pc_b.resize(0)
	_pc_v.resize(0)
	_pc_lam.resize(0)
	var push_vel := Vector3(vpx - _pvel.x, 0.0, vpz - _pvel.z)
	# De speler (eerder in de boom) is deze tik al bewogen met zijn eigen, afgeremde snelheid. In PhysX komen eerst de
	# krachten (CounterMovement remt af), dan de botsingen, en beweegt hij met de snelheid daarna: dus ook nu de extra
	# verplaatsing van de snelheidswinst (na de plaats-rondes) [A]. Zonder dit remde de speler elke duw eerst af: 1 goblin
	# duwde hem 13,1 m in 8 s tegen 15,96 m in het origineel [M] duwen.
	var push_pos := _push_pos + Vector3(mpx - _pvel.x, 0.0, mpz - _pvel.z) * MyTime.fixed_delta
	_push_pos = Vector3.ZERO
	if _rs_rec:
		_rs_ref_push = [push_pos, push_vel]     # --rust-check: vergelijken met de Rust-stap
	if _player and (push_pos != Vector3.ZERO or push_vel != Vector3.ZERO) and _player.has_method("contact_push"):
		_player.contact_push(push_pos, push_vel)


# =====================================================================================================================
# Rust-kern (native/mb_core, klasse MbEnemyCore): dezelfde natuurkunde-stap in gecompileerde code
# =====================================================================================================================
# _integrate, _hold_still, _build_grid, _separate, _contact_player, _apply_vc_now en _solve_contacts hierboven staan
# regel voor regel in native/mb_core/src/enemy.rs, met dezelfde afronding (float 64-bit, Vector3 en Float32-arrays
# 32-bit): de uitkomst is bit voor bit gelijk [M] (`-- --rust-check`, README "Rust-kern"). Sinds versie 3 ook het gewone
# pad van _enemy_fixed_update (met _find_next_position, _get_speed, _enemy_get_speed), _frame_animations, query_sphere
# (met _sphere_hits) en obstacles.resolve (dezelfde vormvraag aan Jolt, nu vanuit de kern). De GDScript-functies blijven:
# zij zijn de maat en de terugval (geen extensie, `-- --no-rust`, een kaart die de kern niet kent). Verander je daar een
# regel, doe dat dan ook in enemy.rs en draai --rust-check (query_sphere: --rs-qs-check).
# Hier blijft wat GDScript moet doen, tussen de stappen van de kern in: obstacles.climb_hit, _target_position, de schade
# aan de speler, en de uitzonderingen in _enemy_fixed_update (_rs_fixed_update) en _frame_animations
# (_rs_frame_animations). De arrays blijven van dit script; de kern schrijft er zelf in (bind één keer; _rs_gen telt elke
# maatwijziging, zie shared.rs).

const RS_VERSION := 5                  # 2: PGS-solver (18-10); 3: _enemy_fixed_update, resolve, minder vaste kost (19-10);
                                       # 4: raster van de obstakels, vragen aan Jolt overslaan (Switch-test 4);
                                       # 5: scan-cache van Combat, projectiel-stap en doelkeuze in de kern (Switch-test 6)
## Ook een kern van versie 3 telt (een oude bibliotheek, tot de nieuwe gebouwd is): die rekent hetzelfde, alleen zonder
## raster (elke vraag naar Jolt) en GDScript kijkt de bewegende objecten na. Versie 4 voegt alleen obst_* toe.
const RS_MIN_VERSION := 3
const RS_FINAL_MAP := "res://scripts/map/final_boss_map.gd"
const RS_TEST_MAP := "res://scripts/enemies/test/test_map.gd"
static var _rs_logged := false
var _rs = null                 # MbEnemyCore, of null (GDScript)
var _rs_og := false            # de kern kent het raster van de obstakels (versie 4: obst_grid, obst_counts, obst_watch_*)
## Versie 5 (Switch-test 6): de kern doet ook de scan-cache van Combat.scan, de stap van rechte projectielen
## (ProjectileBase.step_movement) en de doelkeuze smart/closest (EnemyTargeting), zolang hij aangehaakt is (_rs_scan_link:
## na elk raster van de kern op de echte arrays). Een kern van versie 4 werkt ook: dan rekent GDScript die drie, zoals eerst.
## `-- --no-rs-proj` zet het uit (meten), `-- --rs-proj-check` vergelijkt elke vraag met GDScript (combat.gd, rpc_*).
var _rs_v5 := false            # de kern kent versie 5 (scan, scan_any, proj_step, pick, ...)
var _rs_scan_on := false       # aangehaakt bij Combat (Combat.rs_attach)
var _rs_check := false         # -- --rust-check: elke tik eerst de kern op kopieën, dan GDScript, en vergelijken
var _rs_dry := false           # de kern rekent op kopieën: geen schade of duw aan de speler
var _rs_rec := false           # de GDScript-stap noteert zijn schade en duw (vergelijking)
var _rs_bound: Array = []      # de arrays die de kern heeft (dezelfde, of met --rust-check de kopieën)
var _rs_live := false          # de kern heeft de echte arrays (bind); daarna elke tik alleen prepare
var _rs_gen := 0               # +1 bij elke maatwijziging van een gebonden array (alive: spawn_slot, _release)
var _rs_gd_resolve := false    # -- --rs-gd-resolve: resolve in GDScript (resolve_list), om te vergelijken
var _rs_ground_key: Array = []
var _rs_ground_grid: Object = null   # de tegelkaart (MapGrid) die de kern heeft; alleen bij een andere opnieuw sturen
var _rs_ground_none := false         # de kern heeft grond 0 (geen kaart)
var _rs_ground_map_id := 0           # de kaart (eindbaas-arena, testkaart) waarvan de kern de grond al heeft
var _rs_fix_n := 0             # --rust-check: vijand-stappen van _enemy_fixed_update vergeleken
var _rs_fix_gd := 0            # idem, uitzonderingen (alleen GDScript)
var _rs_fix_bad := 0           # idem, met verschil
var _rs_fix_tick_bad := false
var _rs_frame_n := 0           # --rust-check: vijand-stappen van _frame_animations vergeleken
var _rs_qs := false            # de kern bouwde het raster van deze tik (op de echte arrays): query_sphere in de kern
var _rs_qs_check := false      # -- --rs-qs-check: elke query_sphere ook in GDScript en vergelijken
var _rs_qs_n := 0
var _rs_qs_bad := 0
var _rs_frame_bad := 0
var _rs_ground_warned: Object = null
var _rs_ground_checked: Array = []
var _rq_i := PackedInt32Array()       # vragen aan obstacles tussen de stappen: slot
var _rq_c := PackedVector3Array()     # resolve: midden van de capsule
var _rq_cap := PackedFloat64Array()   # resolve: grootste duw
var _rq_cnt := PackedInt32Array()     # uitkomst: contacts, push, up_n, down_n
var _rq_push := PackedVector3Array()
var _rq_up := PackedFloat64Array()
var _rq_down := PackedFloat64Array()
# vergelijking (--rust-check)
const _RS_NAMES := ["alive", "life", "state", "pos", "prev_pos", "vel", "vy", "root_off", "cc_y", "radius", "height",
	"mass", "flying", "climbing", "next_climb", "random_offset", "on_obj", "contact_seen", "contact_next", "_sep_x",
	"_sep_z", "_vc_x", "_vc_z", "_vc_t", "cell_head", "cell_next", "cell_rmax"]
var _rs_dry_out := {}
var _rs_dry_hits: Array = []
var _rs_dry_push: Array = []
var _rs_ref_hits: Array = []
var _rs_ref_push: Array = []
var _rs_ticks := 0
var _rs_bad_ticks := 0


func _rs_init() -> void:
	var args := OS.get_cmdline_user_args()
	var why := ""
	if args.has("--no-rust"):
		why = "--no-rust"
	elif not ClassDB.class_exists("MbEnemyCore"):
		why = "geen mb_core"
	else:
		_rs = ClassDB.instantiate("MbEnemyCore")
		var cs := PackedFloat64Array()
		var sn := PackedFloat64Array()
		cs.resize(628)
		sn.resize(628)
		for k in 628:
			var ang := float(k) * 0.01          # zelfde rekensom als in _separate
			cs[k] = cos(ang)
			sn[k] = sin(ang)
		var consts := {"GW": GW, "CELL": CELL, "SMALL_RADIUS": SMALL_RADIUS, "GRAVITY": GRAVITY,
			"CLIMB_SPEED": CLIMB_SPEED, "PLAYER_MASS": PLAYER_MASS, "CONTACT_SKIN": CONTACT_SKIN,
			"CONTACT_OFFSET": CONTACT_OFFSET, "CONTACT_OFFSET_MANY": CONTACT_OFFSET_MANY, "SPEC_REACH": SPEC_REACH, "MAX_DEPENETRATION": MAX_DEPENETRATION,
			"CONTACT_DEPENETRATE": CONTACT_DEPENETRATE, "CONTACT_COOLDOWN": CONTACT_COOLDOWN,
			"SEP_FULL_MAX": SEP_FULL_MAX, "PGS_POS_ITERATIONS": PGS_POS_ITERATIONS,
			"VEL_ITERATIONS_MANY": VEL_ITERATIONS_MANY, "PAIR_OFFSET": PAIR_OFFSET,
			"KNOCKBACK_RESET": KNOCKBACK_RESET, "DB_STUN": DB_STUN, "DB_FREEZE": DB_FREEZE,
			"FLAG_CHALLENGE": Scaling.FLAG_CHALLENGE, "MASK_OBJECT": Obstacles.MASK_OBJECT,
			"OBJ_ITERATIONS": Obstacles.ITERATIONS, "OBJ_MAX_RESULTS": Obstacles.MAX_RESULTS,
			"DISSOLVE_TIME": DISSOLVE_TIME, "DESPAWN_SINK_TIME": DESPAWN_SINK_TIME, "SLOT_BITS": SLOT_BITS}
		# per soort: speed, tp_cooldown, GhostKing (Enemy.GetSpeed zonder tier/stats)
		var tsp := PackedFloat64Array()
		var ttc := PackedFloat64Array()
		var tgk := PackedByteArray()
		for t in types.types:
			tsp.append(t.speed)
			ttc.append(t.tp_cooldown)
			tgk.append(1 if t.ename_id == Scaling.ENAME_GHOST_KING else 0)
		var rv := int(_rs.version())
		if rv < RS_MIN_VERSION or rv > RS_VERSION or not _rs.setup(consts, cs, sn) or not _rs.setup_types(tsp, ttc, tgk):
			_rs = null
			why = "mb_core past niet (versie %d)" % rv
		else:
			_rs_og = rv >= 4
			_rs_v5 = rv >= 5 and not args.has("--no-rs-proj")
	_rs_check = _rs != null and args.has("--rust-check")
	_rs_gd_resolve = args.has("--rs-gd-resolve")
	_rs_qs_check = _rs != null and args.has("--rs-qs-check")
	if not _rs_logged:
		_rs_logged = true
		if _rs != null:
			var rv5 := int(_rs.version()) >= 5
			print("EnemyManager: natuurkunde-stap in Rust (mb_core%s)%s%s" % ["" if _rs_og else " versie 3, zonder raster",
					", met --rust-check" if _rs_check else "",
					"" if rv5 else ", projectielen en doelkeuze in GDScript (versie 4)"])
		else:
			print("EnemyManager: natuurkunde-stap in GDScript (%s)" % why)


## De arrays voor de kern, in de volgorde van MbEnemyCore.bind (0..26 de stand, 27..33 de vragen aan obstacles, 34..64
## _enemy_fixed_update en resolve, 65..70 _frame_animations, 71 query_sphere). Geen array hiervan mag vervangen
## worden; een maatwijziging telt _rs_gen.
func _rs_arrays() -> Array:
	return [alive, life, state, pos, prev_pos, vel, vy, root_off, cc_y, radius, height, mass, flying, climbing,
		next_climb, random_offset, on_obj, contact_seen, contact_next, _sep_x, _sep_z, _vc_x, _vc_z, _vc_t,
		cell_head, cell_next, cell_rmax, _rq_i, _rq_c, _rq_cap, _rq_cnt, _rq_push, _rq_up, _rq_down,
		next_tp_check, tp_interval, hp, tp_threshold, last_tp_time, despawn_at, sucked, next_step, dist, offset_bias,
		stored_speed, next_speed, speed_mult, min_stay, max_stay, flags, debuff_mask, des_vel, des_yaw, can_rotate, kb,
		fly_knock, yaw, is_spider, next_verify, has_queue, allow_attacks, runs, tidx, has_ctrl, obj_shape_id,
		tp_phase, tp_time, tp_t, sink, life_t, dissolve, gen]


## De grond voor de kern: dezelfde functie als _gh / ground_at. false = een kaart die de kern niet kent (dan GDScript).
## Eindbaas-arena en testkaart: hun ground_height staat ook in native/mb_core/src/ground.rs (Heights, Rects).
## De tegelkaart en grond 0 alleen opnieuw sturen als ze veranderen (map.build maakt elke keer een nieuw MapGrid en vult
## het meteen; daarna veranderen de tegels niet).
func _rs_ground() -> bool:
	var has_map := _map != null and _pc_map_gh
	if _grid != null:
		if not has_map:
			return false
		if _rs_ground_grid != _grid:
			_rs_ground_key = []
			_rs_ground_none = false
			_rs_ground_map_id = 0
			_rs_ground_grid = null
			if not _rs.ground_tiles(_g_n, _g_w, _g_th, _g_sc, _g_c0, _g_tile_h, _g_dir_x, _g_dir_z):
				return false
			_rs_ground_grid = _grid
		return true
	_rs_ground_grid = null
	if not has_map:
		_rs_ground_map_id = 0
		if not _rs_ground_none:
			_rs.ground_zero()
			_rs_ground_none = true
			_rs_ground_key = []
		return true
	_rs_ground_none = false
	var mid := _map.get_instance_id()
	if mid == _rs_ground_map_id:
		return true                  # dezelfde kaart: de hoogtes veranderen na map.build niet
	_rs_ground_map_id = 0
	var sc: Script = _map.get_script()
	var path := sc.resource_path if sc else ""
	var key: Array = [_map.get_instance_id(), path]
	if path == RS_FINAL_MAP:
		var hs: PackedFloat32Array = _map.get("_heights")
		key.append_array([int(_map.get("_n")), hs.size()])
		if key != _rs_ground_key:
			_rs_ground_key = []
			if not _rs.ground_heights(int(_map.get("_n")), _map.get("_origin"), float(_map.get("CELL")), hs):
				return false
			_rs_ground_key = key
		_rs_ground_map_id = mid
		return true
	if path == RS_TEST_MAP:
		if key != _rs_ground_key:
			var r: Rect2 = _map.get("PLATEAU")
			_rs.ground_rects(float(_map.get("HALF")), PackedFloat32Array([r.position.x, r.position.y, r.size.x, r.size.y]),
					PackedFloat64Array([float(_map.get("PLATEAU_H"))]))
			_rs_ground_key = key
		_rs_ground_map_id = mid
		return true
	return false


## Begin van een tik: kan de kern deze tik rekenen (_enemy_fixed_update en de natuurkunde-stap)? De grond (alleen bij een
## andere kaart opnieuw), dan de arrays: één keer bind, daarna elke tik prepare (één aanroep per array: is de buffer na
## een copy-on-write verplaatst?). Met --rust-check elke tik opnieuw bind met de echte arrays (de kern had de kopieën).
func _rs_tick() -> bool:
	if _rs == null:
		return false
	if not _rs_ground():
		if _rs_ground_warned != _map:
			_rs_ground_warned = _map
			print("EnemyManager: Rust-kern kent deze kaart niet (%s), natuurkunde-stap in GDScript" % _map)
		return false
	if _rs_live:
		if _rs.prepare(_rs_gen):
			return true
		_rs_live = false
	_rs_bound = _rs_arrays()
	_rs_live = _rs.bind(_rs_bound, _rs_gen)
	return _rs_live


## Begin van de natuurkunde-stap (na _rs_tick): true = de kern doet hem. Met --rust-check rekent de kern eerst op
## kopieën (_rs_dry_run) en geeft dit false, zodat GDScript de echte stap doet; _rs_compare vergelijkt daarna.
func _rs_begin() -> bool:
	if _rs_check:
		_rs_ground_check()
		_rs_dry_run()
		return false
	return true


## Het gewone pad van _enemy_fixed_update (of _frozen_update) in de kern, in dezelfde volgorde. De kern geeft het slot
## terug als GDScript iets moet doen: 0 = de hele stap hier (aanval-controller, teleport, despawn, zwart gat, wegrennen,
## nieuwe debuffs), 1 = de BoomerSpider ontploft (de beweging deed de kern al), 2 = onder de kaart (VerifyPosition).
## Kan de kern niet verder (-2 - k: de maten kloppen niet meer), dan doet GDScript de lus vanaf k zelf.
func _rs_fixed_update(now: float, frozen: bool, n: int) -> void:
	var r: int = _rs.fixed_begin(_rs_gen, now, MyTime.fixed_delta, frozen, _pcenter, _speed_factor, _max_speed,
			_dead_y, _player != null, MyTime.time_scale, MyTime.final_swarm_timer)
	while r >= 0:
		var i := r >> 2
		var code := r & 3
		if code == 0:
			if frozen:
				_frozen_update(i)
			else:
				_enemy_fixed_update(i, now)
		elif code == 1:
			_spider_explode(i)
		else:
			_pending_release.append(i)
		r = _rs.fixed_next(_rs_gen, MyTime.time_scale, MyTime.final_swarm_timer)
	if r < -1:
		for k in range(-r - 2, n):
			var i2 := alive[k]
			if life[i2] == L_ALIVE:
				if frozen:
					_frozen_update(i2)
				else:
					_enemy_fixed_update(i2, now)


## Kan de kern _frame_animations dit beeld doen? Alleen met de echte arrays (vanaf de eerste vaste stap); met
## --rust-check opnieuw bind, want de vaste stap gaf hem de kopieën.
func _rs_frame_ready() -> bool:
	if _rs_check:
		if not _rs_live:
			_rs_bound = _rs_arrays()
			_rs_live = _rs.bind(_rs_bound, _rs_gen)
		return _rs_live
	return _rs_live and _rs.prepare_frame(_rs_gen)


## _frame_animations in de kern, in dezelfde volgorde; GDScript doet: 0 = _teleport_arrive (daarna rekent de kern
## dezelfde vijand verder: het opkomen), 1 = _spider_frame, 2 = _pending_release.append. Kan de kern niet verder (-2 -
## k), dan doet GDScript de rest vanaf k.
func _rs_frame_animations(dt: float) -> void:
	var n := alive.size()
	var r: int = _rs.frame_begin(_rs_gen, dt)
	while r >= 0:
		var i := r >> 2
		var code := r & 3
		if code == 0:
			_teleport_arrive(i)
		elif code == 1:
			_spider_frame(i, dt)
		else:
			_pending_release.append(i)
		r = _rs.frame_next(_rs_gen)
	if r < -1:
		_frame_animations(dt, -r - 2, n)


## --rust-check: per vijand eerst wat de kern in _frame_animations zou doen, dan de GDScript-stap echt, dan vergelijken.
func _rs_frame_probe(dt: float) -> void:
	var n := alive.size()
	for k in n:
		var i := alive[k]
		_rs.frame_probe(_rs_gen, i, dt)
		var nrel := _pending_release.size()
		_frame_animations(dt, k, k + 1)
		var rel := _pending_release.size() > nrel and _pending_release[_pending_release.size() - 1] == i
		var d: String = _rs.frame_probe_check(_rs_gen, i, rel)
		_rs_frame_n += 1
		if d != "":
			_rs_frame_bad += 1
			_rs_fix_tick_bad = true
			if _rs_frame_bad <= 10:
				print("RUSTCHECK verschil in _frame_animations (t=%.3f, slot %d, leven %d):%s" % [MyTime.time, i, life[i], d])


## --rust-check: wat de kern voor vijand i zou doen, naast de echte GDScript-stap; een verschil komt in het logboek.
func _rs_fixed_probe(i: int, now: float, frozen: bool) -> void:
	var code: int = _rs.fixed_probe(_rs_gen, i, now, MyTime.fixed_delta, frozen, _pcenter, _speed_factor, _max_speed,
			_dead_y, _player != null, MyTime.time_scale, MyTime.final_swarm_timer)
	var nrel := _pending_release.size()
	if frozen:
		_frozen_update(i)
	else:
		_enemy_fixed_update(i, now)
	var rel := _pending_release.size() > nrel and _pending_release[_pending_release.size() - 1] == i
	var d: String = _rs.fixed_probe_check(_rs_gen, i, life[i] == L_EXPLODE, rel)
	_rs_fix_n += 1
	if code == 0:
		_rs_fix_gd += 1
	if d != "":
		_rs_fix_bad += 1
		_rs_fix_tick_bad = true
		if _rs_fix_bad <= 10:
			print("RUSTCHECK verschil in _enemy_fixed_update (t=%.3f, slot %d, %d vijanden):%s" % [MyTime.time, i,
				alive.size(), d])


## --rust-check, één keer per kaart: de grond van de kern naast ground_at op 4000 punten (ook buiten de kaart).
func _rs_ground_check() -> void:
	var key := [_map, _grid]
	if key == _rs_ground_checked:
		return
	_rs_ground_checked = key
	var b := map_bounds()
	if b.size == Vector3.ZERO:
		b = AABB(Vector3(-300.0, 0.0, -300.0), Vector3(600.0, 0.0, 600.0))
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var bad := 0
	var first := ""
	for k in 4000:
		var x := rng.randf_range(b.position.x - 20.0, b.end.x + 20.0)
		var z := rng.randf_range(b.position.z - 20.0, b.end.z + 20.0)
		var a := ground_at(x, z)
		var r: float = _rs.ground_at(x, z)
		if not (is_nan(a) and is_nan(r)) and var_to_bytes(a) != var_to_bytes(r):
			bad += 1
			if first == "":
				first = " eerste: (%s, %s) gd=%s rust=%s" % [var_to_str(x), var_to_str(z), var_to_str(a), var_to_str(r)]
	print("RUSTCHECK grond %s: 4000 punten, %d met verschil%s" % [_map.get_script().resource_path.get_file() \
			if _map and _map.get_script() else "(geen kaart)", bad, first])


func _rs_integrate(dt: float) -> void:
	var now := MyTime.time
	var ob: Obstacles = obstacles
	if _rs_og and ob.og_on and ob.space != null:
		# raster van de obstakels (versie 4): de kern slaat vragen ver van elk object over (klimmen en resolve); hij houdt
		# de arrays alleen tot het eind van deze stap vast (integrate_e)
		_rs.obst_grid(ob.og_cnt, ob.og_box, ob.og_par)
	if _rs_gd_resolve:
		# zoals versie 2: resolve in GDScript (obstacles.resolve_list), alleen om te vergelijken
		_rs_climb(_rs.integrate_a(_rs_gen, dt, now, _sep_tick))
		var nrq: int = _rs.integrate_c(_rs_gen, dt)
		var use := ob.space != null
		if use:
			ob.resolve_list(nrq, _rq_i, obj_shape, _rq_c, _rq_cap, _rq_cnt, _rq_push, _rq_up, _rq_down, radius)
		_rs.integrate_e(_rs_gen, use)
		return
	# deel 1 in de kern; klimt er niemand (geen climb_hit nodig), dan doet dezelfde aanroep ook de rest: de vormvragen
	# aan Jolt (resolve, zelfde vraag en rekensom) en de nieuwe plek. Anders eerst climb_hit hier, dan integrate_rest.
	var nclimb: int = _rs.integrate(_rs_gen, dt, now, _sep_tick, ob.space)
	if nclimb > 0:
		_rs_climb(nclimb)
		_rs.integrate_rest(_rs_gen, dt)


## climb_hit voor wie een klimpoging doet (de eerste n slots in _rq_i; zelfde regels als in _integrate).
func _rs_climb(nclimb: int) -> void:
	if nclimb <= 0:
		return
	var ob: Obstacles = obstacles
	var clb: PackedByteArray = _rs_bound[13]
	for q in nclimb:
		var i := _rq_i[q]
		var p := pos[i]
		var tgt := _target_position(i)
		var hit := ob.climb_hit(Vector3(p.x, p.y - height[i] * 0.5, p.z), Vector3(tgt.x - p.x, 0.0, tgt.z - p.z),
				radius[i], (flags[i] & 0x37) != 0)
		clb[i] = 1 if hit else 0


## Versie 5: de kern aan- of afhaken bij Combat (scan-cache, projectiel-stap, doelkeuze). Aan na een raster van de kern op
## de echte arrays (_rs_qs), uit als GDScript het raster bouwt of de stage weggaat. Met --rs-qs-check blijft hij af (dan
## vergelijkt query_sphere zelf, zoals eerst). Combat neemt bij het wisselen de cache over (rs_attach, rs_detach).
func _rs_scan_link(on: bool) -> void:
	if not _rs_v5 or _rs_qs_check:
		on = false
	if on == _rs_scan_on:
		return
	_rs_scan_on = on
	if on:
		Combat.rs_attach(self, _rs)
	else:
		Combat.rs_detach(self)


func _rs_build_grid() -> void:
	grid_ox = floorf((_pcenter.x - float(GW) * CELL * 0.5) / CELL) * CELL
	grid_oz = floorf((_pcenter.z - float(GW) * CELL * 0.5) / CELL) * CELL
	_rs.build_grid(_rs_gen, grid_ox, grid_oz, _frozen, occupied)    # occupied: de cellen van de vorige tik
	_rs_qs = not _rs_dry             # de kern heeft dit raster (met --rust-check: op de kopieën, dus niet)
	_rs_scan_link(_rs_qs)
	occupied = _rs.occupied()
	if _rs.extra_count() > 0 or not far_list.is_empty() or not big_list.is_empty():
		far_list = _rs.far_list()
		big_list = _rs.big_list()


func _rs_separate() -> void:
	_sep_parity = 1 - _sep_parity
	_sep_tick += 1
	resolve_count = _rs.separate(_rs_gen, _sep_tick, _sep_parity, MyTime.fixed_delta)


func _rs_contact_player() -> void:
	_contact_tick += 1
	if _player == null:
		return
	if _player.get("is_teleporting") == true:
		return
	var pc := _pcenter
	var s: int = _rs.contact_begin(_rs_gen, _contact_tick, MyTime.time, MyTime.fixed_delta, pc, _pvel, _prad, _phgt,
			_frozen)
	while s >= 0:
		if _rs_dry:
			var p: Vector3 = _rs.contact_p()
			var dir := Vector3(pc.x - p.x, 0.0, pc.z - p.z)
			dir = dir.normalized() if dir.length_squared() > 1e-8 else Vector3.FORWARD
			_rs_dry_hits.append([slot_to_id(s), dir])
		else:
			PERF_LOG.cnt[PERF_LOG.C_CONTACT] += 1     # [perf] contactklap geprobeerd (teller van M0)
			var t = types.types[tidx[s]]
			# E1: kan de klap niet landen, dan geen plek, richting, Scaling.get_damage en dc (zie _contact_can_hit)
			if _contact_can_hit():
				var p2: Vector3 = _rs.contact_p()
				var dir2 := Vector3(pc.x - p2.x, 0.0, pc.z - p2.z)
				dir2 = dir2.normalized() if dir2.length_squared() > 1e-8 else Vector3.FORWARD
				damage_player(Scaling.get_damage(t, flags[s]), CONTACT_KNOCKBACK, dir2, 0, slot_to_id(s), {"contact": true})
			if t.is_poison:
				poison_player(6.0)
		s = _rs.contact_next(_rs_gen)


func _rs_solve_contacts() -> void:
	var moved: bool = _rs.solve(_rs_gen, _sep_tick, MyTime.fixed_delta, _pvel)   # push_pos of push_vel niet nul
	_push_pos = Vector3.ZERO
	if _rs_dry:
		_rs_dry_push = [_rs.push_pos(), _rs.push_vel()]
		return
	if _player and moved and _player.has_method("contact_push"):
		_player.contact_push(_rs.push_pos(), _rs.push_vel())


## --rust-check: de stap van de kern op kopieën van de stand (de vragen aan obstacles op de echte arrays), zonder
## schade of duw aan de speler; de tellers en lijsten van dit script daarna terug zoals ze waren.
func _rs_dry_run() -> void:
	var src := _rs_arrays()
	var cp := []
	for k in src.size():
		cp.append(src[k].duplicate() if k < _RS_NAMES.size() else src[k])
	_rs_bound = cp
	_rs_live = false                 # de volgende tik weer de echte arrays (_rs_tick)
	if not _rs.bind(cp, _rs_gen):
		_rs_bound = []
		return
	var keep := [_sep_tick, _sep_parity, _contact_tick, resolve_count, occupied, far_list, big_list, grid_ox, grid_oz]
	_rs_dry = true
	_rs_dry_hits = []
	_rs_dry_push = []
	if not _frozen:
		_rs_integrate(MyTime.fixed_delta)
	else:
		_rs.hold_still(_rs_gen)
	_rs_build_grid()
	_rs_separate()
	_rs_contact_player()
	_rs_solve_contacts()
	_rs_dry = false
	_rs_dry_out = {"occupied": occupied, "far_list": far_list, "big_list": big_list, "resolve_count": resolve_count,
		"grid_ox": grid_ox, "grid_oz": grid_oz}
	_sep_tick = keep[0]
	_sep_parity = keep[1]
	_contact_tick = keep[2]
	resolve_count = keep[3]
	occupied = keep[4]
	far_list = keep[5]
	big_list = keep[6]
	grid_ox = keep[7]
	grid_oz = keep[8]
	_rs_ref_hits = []
	_rs_ref_push = []
	_rs_rec = true


## --rust-check: na de GDScript-stap alles bit voor bit vergelijken met de kopieën van de kern.
func _rs_compare() -> void:
	if not _rs_rec:
		return
	_rs_rec = false
	var cp := _rs_bound
	_rs_bound = []
	if cp.is_empty():
		return
	_rs_ticks += 1
	var cur := _rs_arrays()
	var bad := PackedStringArray()
	for k in _RS_NAMES.size():
		var d := _rs_diff(_RS_NAMES[k], cp[k], cur[k])
		if d != "":
			bad.append(d)
	for nm in ["occupied", "far_list", "big_list"]:
		var d2 := _rs_diff(nm, _rs_dry_out[nm], get(nm))
		if d2 != "":
			bad.append(d2)
	for nm in ["resolve_count", "grid_ox", "grid_oz"]:
		if var_to_bytes(_rs_dry_out[nm]) != var_to_bytes(get(nm)):
			bad.append("%s: rust=%s gd=%s" % [nm, _rs_dry_out[nm], get(nm)])
	if var_to_bytes(_rs_dry_hits) != var_to_bytes(_rs_ref_hits):
		bad.append("schade aan de speler: rust=%s gd=%s" % [_rs_dry_hits, _rs_ref_hits])
	if var_to_bytes(_rs_dry_push) != var_to_bytes(_rs_ref_push):
		bad.append("contact_push: rust=%s gd=%s" % [_rs_dry_push, _rs_ref_push])
	if _rs_fix_tick_bad:
		bad.append("_enemy_fixed_update of _frame_animations (zie hierboven)")
	_rs_fix_tick_bad = false
	if not bad.is_empty():
		_rs_bad_ticks += 1
		if _rs_bad_ticks <= 10:
			print("RUSTCHECK verschil in tik %d (t=%.3f, %d vijanden, frozen=%s): %s" % [_rs_ticks, MyTime.time,
				alive.size(), _frozen, " | ".join(bad)])
	if _rs_ticks % 500 == 0:
		print("RUSTCHECK %d tikken, %d met verschil (nu %d vijanden, %d paren)" % [_rs_ticks, _rs_bad_ticks,
			alive.size(), resolve_count])


## Eerste verschil (bits) tussen twee arrays van hetzelfde type, of "".
func _rs_diff(nm: String, a: Variant, b: Variant) -> String:
	var ab: PackedByteArray = a if a is PackedByteArray else a.to_byte_array()
	var bb: PackedByteArray = b if b is PackedByteArray else b.to_byte_array()
	if ab == bb:
		return ""
	if a.size() != b.size():
		return "%s: lengte rust=%d gd=%d" % [nm, a.size(), b.size()]
	var es: int = ab.size() / maxi(a.size(), 1)
	for q in ab.size():
		if ab[q] != bb[q]:
			var k: int = q / es
			return "%s[%d]: rust=%s gd=%s" % [nm, k, var_to_str(a[k]), var_to_str(b[k])]
	return nm


# =====================================================================================================================
# Dood, verdwijnen, pool
# =====================================================================================================================

## Enemy.EnemyDied(dc): één keer; laag Default (geen botsing meer), beweging stop, EnemyBehaviour.DeathBehaviour
## (oplossen, behalve een ontploffende BoomerSpider), Events.enemy_died.
func _enemy_died(s: int, dc: Dictionary) -> void:
	if death_called[s]:
		return
	death_called[s] = 1
	hp[s] = 0.0
	var was_alive := life[s] == L_ALIVE
	if life[s] != L_EXPLODE:
		life[s] = L_DYING
		life_t[s] = 0.0
		dissolve[s] = 0.0
	if was_alive:
		num_alive -= 1
	vel[s] = Vector3.ZERO
	tp_phase[s] = 0       # StopAllCoroutines
	sink[s] = 0.0 if state[s] != ST_TELEPORTING else sink[s]
	deaths += 1
	_clear_debuffs(s)
	Events.enemy_died.emit(slot_to_id(s), pos[s], types.types[tidx[s]].name, flags[s])


## EnemySpawnParticles.Set [B]: de deeltjes van EnemySpawnFx op Enemy.GetFeetPosition (SetActive, ps.Play), na 2,0 s
## terug in de pool (InvokeDelayed "Release"). Bij het opkomen staat de vijand dan nog verzonken: het effect begint onder
## de grond (origineel y = grond - 1,25 x hoogte, -5,598 bij GoblinWeak) [M] fx_test. De klank (RandomSfx) speelt
## play_root apart. Eerder speelde de namaak alleen de klank: het effect-log (log_fx) zag in het origineel 6 x
## EnemySpawnFx bij elke ring en in de namaak 0 [M] fx_wapen.
func _spawn_particles(i: int, dy: float) -> void:
	UnityFx.spawn(PREFAB_AUDIO.ENEMY_SPAWN, Transform3D(Basis.IDENTITY, feet_of_slot(i) + Vector3(0.0, dy, 0.0)), null,
			{"timeout": 2.0, "silent": true})


## Skelet: zakt 0,75 s weg en gaat zonder dood terug naar de pool (geen drops) [B]
func _start_despawn(i: int) -> void:
	# Enemy.Despawn: ook EnemySpawnFx uit enemySpawnFxPool; pool vol = geen beeld en geen klank [B] Enemy.c:1163
	if not UnityFx.pool_full(PREFAB_AUDIO.ENEMY_SPAWN):
		PREFAB_AUDIO.play_root(PREFAB_AUDIO.ENEMY_SPAWN, pos[i])
		_spawn_particles(i, 0.0)
	life[i] = L_DESPAWN
	life_t[i] = 0.0
	num_alive -= 1
	vel[i] = Vector3.ZERO


## Terug naar de pool (Enemy.ReleaseToPool / OnDissolveFinished → EnemyManager.RemoveEnemy, A_EnemyReleasedFromPool)
func _release(s: int) -> void:
	if life[s] == L_FREE:
		return
	var id := slot_to_id(s)
	if life[s] == L_ALIVE:
		num_alive -= 1
	life[s] = L_FREE
	num_enemies -= 1
	var w := summoner_of[s]
	wave_enemies[w] = maxi(0, int(wave_enemies.get(w, 0)) - 1)
	attack_ctrl[s] = null
	has_ctrl[s] = 0
	_clear_debuffs(s)
	debuff_queue[s].clear()
	if radius[s] >= _mr_val:
		_mr_dirty = true             # max_radius (E1): de grootste (of een even grote) gaat weg
	# uit de lijst (wissel met de laatste)
	var k := alive_index[s]
	var last := alive[alive.size() - 1]
	alive[k] = last
	alive_index[last] = k
	alive.resize(alive.size() - 1)
	_rs_gen += 1
	alive_index[s] = -1
	free_slots.append(s)
	if flags[s] & Scaling.FLAG_STAGE_BOSS:
		stage_bosses.erase(id)
		if stage_bosses.is_empty():
			stage_boss_is_dead = true
			stage_boss_died.emit()
	enemy_released.emit(id, pos[s])


func _process_releases() -> void:
	if _pending_release.is_empty():
		return
	var lst := _pending_release.duplicate()
	_pending_release.resize(0)
	for s in lst:
		_release(s)


## BoomerSpider (EnemyBehaviour.FixedUpdate → DiedNextFrame + EffectManager.ExploderDeath) [B]:
## sterft (drops), wordt wit, cirkel van 8 voor 0,75 s, zwelt op tot × 1,5 en draait (± 400), dan een
## CombatExplosion (straal 8; speler: schade = EnemyData.damage (ruw), duw 35; vijanden: knockback 6 × (1 − clamp((d−1)/8, 0,3, 1))).
func _spider_explode(i: int) -> void:
	num_alive -= 1
	life[i] = L_EXPLODE
	life_t[i] = 0.0
	spider_scale0[i] = scl[i]
	flash_until[i] = 1e18            # MakeWhite
	_enemy_died(i, {"damage": 0.0, "source": "Unknown"})
	fx.warning_sphere(feet_of_slot(i), 8.0, 0.75, func(): pass)
	# draairichting ±400 (Random.RandomRangeInt(0, 2))
	random_offset[i] = 400.0 if enemy_rng.randi_range(0, 1) == 0 else -400.0


func _spider_frame(i: int, dt: float) -> void:
	var tt := life_t[i] + dt / 0.75
	life_t[i] = tt
	scl[i] = lerpf(spider_scale0[i], spider_scale0[i] * 1.5, clampf(tt, 0.0, 1.0))
	yaw[i] += deg_to_rad(random_offset[i]) * dt
	if tt >= 1.0:
		var p := pos[i]
		var t = types.types[tidx[i]]
		fx.spawn("Explosion", p, 8.0)
		if player_in_sphere(p, 8.0):
			var d := (_pcenter - p).normalized()
			var push := (d + Vector3.UP * 0.75).normalized()
			damage_player(t.damage, 35.0, push, 0, slot_to_id(i))
		for id in query_sphere(p, 8.0):
			var s2 := id_to_slot(id)
			if s2 < 0 or s2 == i:
				continue
			var dd := pos[s2].distance_to(p)
			var f := clampf((dd - 1.0) / 8.0, 0.3, 1.0)
			var dir := (pos[s2] - p).normalized() + Vector3.UP * 0.4
			_knockback(s2, dir, (1.0 - f) * 6.0)
		scl[i] = spider_scale0[i]
		flash_until[i] = 0.0
		_pending_release.append(i)


# =====================================================================================================================
# Debuffs (EnemyDebuff, DebuffPoison/Fire/Ice/Stun/Bloodmark, DebuffEcho) [B] doc 2 §4.5, doc 1 §5.4
# =====================================================================================================================

## AddDebuffImplementation: Stun/Freeze hoogstens GetCapCC() keer per spawn (de 16e wordt afgewezen); bestaande
## debuff vernieuwen (ticks = max(oud, nieuw), stapels optellen), anders nieuw met round(DurationMultiplier × 2 × duur) ticks.
func _add_debuff_impl(i: int, e: int, q: Dictionary) -> void:
	if life[i] != L_ALIVE:
		return
	if e == DB_STUN or e == DB_FREEZE:
		var cnt: Dictionary = debuff_counts[i]
		var c := int(cnt.get(e, 0)) + 1
		cnt[e] = c
		if c > Scaling.cc_cap():
			return
	var ticks := U.round_even(PlayerStats.get_stat("DurationMultiplier") * 2.0 * float(q["duration"]))
	var st := int(q["stacks"])
	var params: Dictionary = q.get("params", {})
	var dbs: Dictionary = debuffs[i]
	if dbs.has(e):
		var d: Dictionary = dbs[e]
		d["ticks"] = maxi(int(d["ticks"]), ticks)
		if e == DB_POISON or e == DB_BLOODMARK:
			d["stacks"] = int(d["stacks"]) + st
			if e == DB_BLOODMARK:
				_bloodmark_recalc(i, d)
	else:
		var d2 := {"ticks": ticks, "stacks": st, "params": params, "can_damage": true, "stored": 0.0}
		dbs[e] = d2
		debuff_mask[i] |= e
		_debuff_any = true
		if e == DB_BLOODMARK:
			_bloodmark_recalc(i, d2)


## Enemy.DebuffTick, voor alle vijanden tegelijk elke 0,5 s.
## E1 (24-10, zelfde uitkomst): heeft geen levende vijand een debuff, dan doet de lus niets; dan slaan we hem over.
## _debuff_any wordt waar bij elke nieuwe debuff (_add_debuff_impl, de enige plek die debuff_mask aanzet) en blijft waar
## zolang deze lus nog een vijand met een debuff zag.
func _debuff_tick() -> void:
	if not _debuff_any:
		return
	_debuff_any = false
	var seen := false
	for k in alive.size():
		var i := alive[k]
		if life[i] != L_ALIVE or debuff_mask[i] == 0:
			continue
		seen = true
		var dbs: Dictionary = debuffs[i]
		for e in dbs.keys():
			if not dbs.has(e) or life[i] != L_ALIVE:
				continue
			var d: Dictionary = dbs[e]
			d["ticks"] = int(d["ticks"]) - 1
			_debuff_my_tick(i, e, d)
			if life[i] != L_ALIVE:
				break
			if int(d["ticks"]) <= 0 or (e == DB_BLOODMARK and hp[i] <= float(d["stored"])):
				_remove_debuff(i, e, false)
	if seen:
		_debuff_any = true


func _debuff_my_tick(i: int, e: int, d: Dictionary) -> void:
	match e:
		DB_POISON:
			# max(stapels, PoisonDamageMultiplier × stapels × DamageMultiplier)
			var st := float(d["stacks"])
			var dmg := maxf(st, PlayerStats.get_stat("PoisonDamageMultiplier") * st * PlayerStats.get_stat("DamageMultiplier"))
			_damage_slot(i, {"damage": dmg, "source": str(d["params"].get("source", "Poison")), "flags": 0})
		DB_BURN:
			# elke 2e tick, te beginnen met de 1e: basis × DamageMultiplier × 0,85; basis = DamageMultiplier-loos (8 + level)
			if d["can_damage"]:
				var base := float(d["params"].get("damage", 8.0 + float(_player_level())))
				_damage_slot(i, {"damage": base * PlayerStats.get_stat("DamageMultiplier") * 0.85,
					"source": str(d["params"].get("source", "Burn")), "flags": 0, "element": "Fire"})
			d["can_damage"] = not d["can_damage"]


func _remove_debuff(i: int, e: int, from_death: bool) -> void:
	var dbs: Dictionary = debuffs[i]
	if not dbs.has(e):
		return
	var d: Dictionary = dbs[e]
	dbs.erase(e)
	debuff_mask[i] &= ~e
	if from_death:
		return
	if e == DB_ECHO and echo_damage[i] > 0.0:
		var ed := echo_damage[i]
		echo_damage[i] = 0.0
		_damage_slot(i, {"damage": ed, "source": "Echo", "flags": 0})
	elif e == DB_BLOODMARK and life[i] == L_ALIVE:
		_damage_slot(i, {"damage": float(d["stored"]), "source": "Bloodmark", "flags": 0})


## DebuffBloodmark: schade = DamageMultiplier × 0,75 × (8 + level) × stapels; ≥ HP → meteen één klap [B]
func _bloodmark_recalc(i: int, d: Dictionary) -> void:
	var base := float(d["params"].get("damage", 8.0 + float(_player_level())))
	d["stored"] = PlayerStats.get_stat("DamageMultiplier") * 0.75 * base * float(d["stacks"])
	if float(d["stored"]) >= hp[i]:
		_remove_debuff(i, DB_BLOODMARK, false)


func _clear_debuffs(s: int) -> void:
	(debuffs[s] as Dictionary).clear()
	debuff_mask[s] = 0
	echo_damage[s] = 0.0


# =====================================================================================================================
# Speler, kaart, aanvallen (gebruikt door attacks/, summoners.gd, spawn_positions.gd en het baas-object)
# =====================================================================================================================

func player_node() -> Node:
	return _player if _player else U.player()


func player_center() -> Vector3:
	return _pcenter


func player_velocity() -> Vector3:
	return _pvel


func player_feet() -> Vector3:
	return _pcenter - Vector3.UP * _phgt * 0.5


func _player_level() -> int:
	if Run.inventory and Run.inventory.get("level") != null:
		return int(Run.inventory.get("level"))
	return 1


## Physics.CheckSphere(p, r, spelerlaag): raakt de bol de spelercapsule (straal 0,6, hoogte 3)?
func player_in_sphere(p: Vector3, r: float) -> bool:
	if _player == null:
		return false
	var half := _phgt * 0.5 - _prad
	var y := clampf(p.y, _pcenter.y - half, _pcenter.y + half)
	var d := p.distance_to(Vector3(_pcenter.x, y, _pcenter.z))
	return d <= r + _prad


## PlayerHealth.DamagePlayerExternal / DamagePlayer: de DamageContainer gaat naar Run.stage.player.health.take_damage.
func damage_player(amount: float, knock: float, dir: Vector3, dc_flags: int, attacker_id: int, extra: Dictionary = {}) -> void:
	if _rs_rec:
		_rs_ref_hits.append([attacker_id, dir])   # --rust-check: contactschade van de GDScript-stap
	var p := player_node()
	if p == null:
		return
	var h: Variant = p.get("health")
	if h == null or not (h is Object) or not h.has_method("take_damage"):
		return
	if h.has_method("is_dead") and h.is_dead():
		return
	var dc := {"damage": amount, "source": "Enemy", "flags": dc_flags, "knockback": knock, "direction": dir,
		"crit_tier": 0, "element": "", "attacker_id": attacker_id, "is_crit": false}
	if not extra.is_empty():
		dc.merge(extra, true)
	h.take_damage(dc)


## E1 (Switch-test 5, 24-10, zelfde uitkomst): zou een contactklap nu schade doen? Dezelfde controles als damage_player
## (health met take_damage, is_dead) plus het begin van PlayerHealth.take_damage (can_take_damage: hp, damage_cooldown,
## teleport). Onwaar = damage_player deed niets (take_damage keerde meteen terug; een contactklap stuurt geen meter_probe),
## dan slaan de contact-lussen Scaling.get_damage, de dc-Dictionary en de has_method-vragen over. Per klap gevraagd: een
## geaccepteerde klap zet damage_cooldown, een geblokkeerde (Aegis, ontwijken) niet. De health één keer per tik opgezocht.
func _contact_can_hit() -> bool:
	if _ch_tick != _contact_tick:
		_ch_tick = _contact_tick
		_ch = null
		var pn := player_node()
		if pn != null:
			var hv: Variant = pn.get("health")
			if hv != null and hv is Object and hv.has_method("take_damage"):
				_ch = hv
				_ch_dead = hv.has_method("is_dead")
				_ch_ctd = hv.has_method("can_take_damage")
	if _ch == null:
		return false
	if _ch_dead and _ch.is_dead():
		return false
	if _ch_ctd and not _ch.can_take_damage():
		return false
	return true


## PlayerStatusEffects.SlowPlayer(duur): MoveSpeedMultiplier × 0,5 (doc 7 §1.5). Via de speler als die het kent,
## anders als tijdelijke stat-bron (vernieuwen, niet stapelen) [A].
func slow_player(duration: float) -> void:
	var h: Variant = player_node().get("health") if player_node() else null
	if h is Object and h.has_method("add_status"):
		h.add_status("Slow", duration)     # voor de HUD; de snelheid zelf via de stat-bron hieronder
	_slow_until = maxf(_slow_until, MyTime.time + duration)
	PlayerStats.set_source("enemy:Slow", [{"stat": "MoveSpeedMultiplier", "modifyType": "Multiplication", "modification": 0.5}])


## PlayerStatusEffects.FreezePlayer(duur): MoveSpeedMultiplier × 0,075 (doc 7 §1.5) [B]; zelfde opzet als Slow [A].
func freeze_player(duration: float) -> void:
	var h: Variant = player_node().get("health") if player_node() else null
	if h is Object and h.has_method("add_status"):
		h.add_status("Freeze", duration)
	_freeze_until = maxf(_freeze_until, MyTime.time + duration)
	PlayerStats.set_source("enemy:Freeze", [{"stat": "MoveSpeedMultiplier", "modifyType": "Multiplication", "modification": 0.075}])


## PlayerStatusEffects.PoisonPlayer(duur): alleen via de speler (geen gif-vijanden in het Bos).
func poison_player(duration: float) -> void:
	var h: Variant = player_node().get("health") if player_node() else null
	if h is Object and h.has_method("add_status"):
		h.add_status("Poison", duration)


func ground_at(x: float, z: float) -> float:
	if _grid != null and _map != null:
		return _gh(x, z)
	if _map and _pc_map_gh:
		return _map.ground_height(x, z)
	return 0.0


## map.ground_height(x, z) = MapGrid.height_at + height_in_cell, hier in één functie (zelfde rekensom, zelfde types:
## w, n, th, sc gehele getallen, c0 float). Zonder tegelraster (eindbaas-arena, testkaart): de functie van de kaart.
func _gh(x: float, z: float) -> float:
	if _grid == null:
		return _map.ground_height(x, z)
	var ux := -x
	var fi := (ux - _g_c0 + _g_w * 0.5) / _g_w
	var fj := (z - _g_c0 + _g_w * 0.5) / _g_w
	if fi < 0.0 or fj < 0.0 or fi >= _g_n or fj >= _g_n:
		return NAN
	var i := int(fi)
	var j := int(fj)
	var k := i * _g_n + j
	var base := float(_g_tile_h[k] * _g_th)
	var dx := _g_dir_x[k]
	var dz := _g_dir_z[k]
	if dx == 0 and dz == 0:
		return base
	var t := ((-x - (_g_c0 + i * _g_w)) * dx + (z - (_g_c0 + j * _g_w)) * dz) / (2.0 * _g_sc) + 0.5
	return base + _g_sc * t


func spawn_blocked(p: Vector3) -> bool:
	if _map and _pc_map_sb:          # _map.has_method("spawn_blocked"), één keer per kaart (_update_player_cache)
		return _map.spawn_blocked(p)
	# SpawnPositions.FindHitClosestToPlayerY: op een Tiles-kaart (niet de eindbaas) mislukt een poging boven of onder
	# een object (enemy_obstacles.spawn_blocked) [B]. mapType één keer per kaart (E2, 24-10; was per spawnpoging
	# Run.map_data(), 9x replace, tot 50 pogingen per spawn)
	if _map == null or Run.final_boss_stage:
		return false
	if Run.map_name != _sb_map:
		_sb_map = Run.map_name
		_sb_tiles = str(Run.map_data().get("mapType", "Tiles")) == "Tiles"
	if not _sb_tiles:
		return false
	return obstacles.spawn_blocked(p)


func map_bounds() -> AABB:
	if _map and _pc_map_bounds:
		return _map.bounds()
	return AABB()


var _warn_seq := 0     # nummer van de waarschuwingscirkel (alleen voor de meter)


func attack_root() -> Node3D:
	return _attacks_root


func warning_sphere(p: Vector3, r: float, charge: float, cb: Callable) -> void:
	if Events.enemy_attack.has_connections():
		_warn_seq += 1
		var k := _warn_seq
		Events.enemy_attack.emit(-1, "warn", "w=%d r=%.2f laad=%.3f t=%.3f pos=%.1f;%.1f;%.1f" % [k, r, charge, MyTime.time, -p.x, p.y, p.z])
		var inner := cb
		cb = func():
			Events.enemy_attack.emit(-1, "hit", "w=%d t=%.3f" % [k, MyTime.time])
			inner.call()
	fx.warning_sphere(p, r, charge, cb)


func spawn_attack_fx(kind: String, p: Vector3, r: float) -> void:
	fx.spawn(kind, p, r)


func attack_damage(t, f: int) -> float:
	return Scaling.get_damage(t, f)


## Enemy.StartSpecialAttack: state Idle, Rigidbody kinematic (stil) [B]/[A]
func start_special_attack(s: int) -> void:
	state[s] = ST_IDLE
	vel[s] = Vector3.ZERO


## Enemy.EndSpecialAttack: state terug naar Default
func end_special_attack(s: int) -> void:
	if life[s] == L_ALIVE and state[s] == ST_IDLE:
		state[s] = ST_DEFAULT


func is_teleporting_slot(s: int) -> bool:
	return state[s] == ST_TELEPORTING


func state_of_slot(s: int) -> int:
	return state[s]


func dist_of_slot(s: int) -> float:
	return dist[s]


func type_of_slot(s: int):
	return types.types[tidx[s]]


func flags_of_slot(s: int) -> int:
	return flags[s]


## Enemy.GetFeetPosition voor een vijand-id (zie feet_of_slot).
func get_feet(id: int) -> Vector3:
	var s := id_to_slot_any(id)
	return feet_of_slot(s) if s >= 0 else Vector3.ZERO


## Enemy.GetFeetPosition = positie van de renderer (midden − (offset.y + ext.y) × s) [B]
func feet_of_slot(s: int) -> Vector3:
	var t = types.types[tidx[s]]
	var sc := scl[s]
	var ro: Vector3 = t.renderer_offset
	var local: Vector3 = Vector3(-ro.x * sc, -(ro.y + t.ext.y) * sc, ro.z * sc)
	return pos[s] + Basis(Vector3.UP, yaw[s]) * local


func forward_of_slot(s: int) -> Vector3:
	return Vector3(sin(yaw[s]), 0.0, cos(yaw[s]))


func center_of_slot(s: int) -> Vector3:
	return pos[s]


# =====================================================================================================================
# ids
# =====================================================================================================================

func slot_to_id(s: int) -> int:
	return (gen[s] << SLOT_BITS) | s


## Slot van een levend (of stervend) id met de juiste generatie, anders −1
func id_to_slot(id: int) -> int:
	if id < 0:
		return -1
	var s := id & SLOT_MASK
	if s >= MAX_POOLED or (gen[s] << SLOT_BITS | s) != id or life[s] == L_FREE:
		return -1
	return s


func id_to_slot_any(id: int) -> int:
	return id_to_slot(id)


## Geldt dit id nog voor dit slot (niet terug in de pool)?
func is_slot_id(s: int, id: int) -> bool:
	return s >= 0 and s < MAX_POOLED and slot_to_id(s) == id and life[s] != L_FREE


func ids_of_alive() -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in alive:
		if life[i] == L_ALIVE:
			out.append(slot_to_id(i))
	return out
