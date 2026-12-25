class_name UnityFx
extends RefCounted
## Effecten van het origineel (Unity ParticleSystem / TrailRenderer / LineRenderer) uit assets/mb/fx/*.json
## (scripts/mb_fx_export.py) als Godot-deeltjes op de GPU.
##
##   var fx := UnityFx.spawn("GameObject:FireballExplosion@sharedassets1.assets#3784", Transform3D(Basis(), pos))
##   var trail := UnityFx.attach(prefab_ref, projectile_node)   # volgt de node; fx.release() = weg (SetActive false)
##
## Elke prefab wordt één keer omgezet (gedeelde materialen en meshes); instanties komen uit een pool.
## Unity -> Godot per ParticleSystem [B]/[A]:
## - stroom over tijd: één GPUParticles3D, amount = stroom × langste levensduur, levensduur-cyclus = max(leven, 1/stroom);
## - stroom over afstand: dezelfde node, de shader laat een aandeel door op EMITTER_VELOCITY [A] (maximaal VMAX m/s);
## - burst: eigen node met explosiveness 1 (one_shot, of herhalend als het systeem herhaalt);
## - duur, herhalen, startvertraging, bursts op tijd: de keeper-lus (UnityFxInstance.step, echte tijd / simulationSpeed);
## - simulationSpeed = speed_scale, simulationSpace Local = local_coords, prewarm = preprocess.

const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const FX_DIR := "res://assets/mb/fx/"
const DRAW_INC := "res://shaders/fx/unity_particle_draw.gdshaderinc"
const PROCESS_SHADER := preload("res://shaders/fx/unity_particles.gdshader")
const INSTANCE_SCRIPT := preload("res://scripts/fx/unity_fx_instance.gd")
const TRAIL_SCRIPT := preload("res://scripts/fx/unity_trail.gd")
const VMAX := 50.0                 # [A] hoogste snelheid van een uitstoter voor "Rate over Distance"
const N := 33                      # punten per curve (zie mb_fx_export.py)
## [A] zoveel vrije instanties per effect bewaren. Een static var (geen const) sinds FX1 (25-10): op LOW_END met de Quality-sleutel
## "fx_prewarm" (E7) is hij MAX_ACTIVE, zodat een volle pool niet weggooit en later opnieuw bouwt (_fx1_read zet hem). Op de pc
## altijd 48. De projectiel-pool (projectile_base.gd, PE) leest UnityFx.MAX_POOL voor dezelfde boekhouding: niet hernoemen.
## Minder weggooien = minder GPUParticles3D.new() (die trekt uit het gedeelde toeval): zonder E2 veranderen daardoor de
## --low-end-getallen van alleswapens, eindzwerm en stage3_kluit [M]; met E2 (de standaard) loopt een pool niet meer over.
static var MAX_POOL := 48
const MAX_ACTIVE := 64             # [A] meer tegelijk: de oudste wordt hergebruikt (voor de snelheid); niet bij een plafond
## Plafonds van PoolManager [B]: een pool maakt hoogstens max objecten; daarna geeft CreatePooledItem(Timeout) null
## (CountAll >= maxSize, PoolManager.c:4619 en 4708) en speelt de aanroeper niets, ook geen klank (EffectManager.c
## EnemyHitEffect 3220-3230: GetProjectileHit null -> return; crit 2885-2893). Niet de oudste overnemen. Unity's
## ObjectPool telt CountAll ook na een null door: dus hoogstens max tegelijk actief [A].
## Alleen spawn(); attach() (projectielen) heeft geen plafond. Per prefab (alleen het hele prefab, geen "|kind"):
const POOL_MAX := {
	"CritEffect": 20,                                            # maxCritPrefabs 0x14 (PoolManager.c:660), b__107_8 (5634)
	"MegacritEffect": 20, "GrandmaCrit": 20, "ExecuteEffect": 20, # itemFxPoolSizes 0x14 (566), b__107_19-23, 39, 40
	"BombExplosion": 20, "IceExplosionFx": 20, "QuinsMask": 20, "SnekEffect": 20,   # (6306-6386, 7185, 7205)
	"BulletHit": 20,                                             # maxBulletHitPrefabs 0x14 (481), b__107_28 (6634)
	"BonkEffect": 10, "BloodmarkFx": 10,                         # maxBonkPrefabs 10 (480), b__107_27 (6614), _35 (7032)
	"PickupEffect": 5,                                           # pickupeffectPool maxSize 5 (PoolManager.c:1150), b__107_6 (5531: 4 < CountAll -> null); EffectManager.PickupEffect (EffectManager.c:2357): null -> return, niets
	"CactusProjectile": 10,                                      # cactusPool: CreatePooledItemTimeout(cactusFx, .., maxBonkPrefabs 10, 0,35) (PoolManager.c:7052); ItemCactus.c:554 null -> geen beeld
	"EnemySpawnFx": 20,                                          # enemySpawnFxPool, b__107_4: CountAll > 0x13 -> null (PoolManager.c:5343); Enemy.c:862 (opkomen) en 1163 (Despawn): null -> niets, ook geen klank (enemy_manager.gd vraagt pool_full)
}
const HIT_POOL_MAX := 20           # [B] GetProjectileHit: één pool per bron, CreateObjectPool(hitPrefab, 0x14) (3251)
const DONE_POOL_MAX := 10          # [B] GetProjectileDoneFx: één pool per wapen, CreateObjectPoolTimeout(.., 10, 0,5) (3451, 3544)
## EnemySpawnFx kreeg zijn plafond pas op 19-10: eerst veranderde het aantal effecten de vijanden, want deeltjes en
## vijanden trokken uit hetzelfde gedeelde toeval (--perf 100 10 crowd 4782.566444693 -> 5000.931218043 met plafond) [M].
## Nu hebben de vijanden een eigen toeval (EnemyManager.enemy_rng) en de deeltjes ook (rng() hieronder).
## Nog zonder plafond:
## - de aanroepers tonen bij null een eigen effect, of de pool is zelden vol: GoldBurst 10, FootstepFx 10, PlagueFx 20,
##   LightningStrikeFx en ChainLightning 70, RocketExplosion 100, TumbleweedExplosion 10.
const AABB_SIZE := 80.0            # visibility_aabb (m) van een effect dat beweegt (attach, of spawn met een ouder of lus)
## LOW_END-plafond (19-10, Switch-test 4) [A] eigen keuze, alleen op zwakke hardware (megakip: prestaties eerst): hoogstens
## zoveel instanties per effect (per omzetting) van spawn() hebben tegelijk deeltjes; een nieuwe daarboven bestaat wel
## (klank en logica blijven, de aanroeper krijgt geen null) maar start geen deeltjessystemen. Niet de oudste overnemen.
## Alleen niet-herhalende effecten (treffers, ontploffingen, opkomen): een lus (HealZone van de Beacon-shrines, de
## stage-deeltjes) blijft altijd zichtbaar. Geteld worden alleen de instanties die nu deeltjes hebben (_fx_on; zonder dat
## telden de lege mee en bleef er bij een aanhoudende stroom niets zichtbaar). attach() (projectielen) telt niet.
## Quality-sleutel "fx_active_cap" (scripts/core/quality.gd LOW_END) wint; zolang die er niet staat geldt
## FX_ACTIVE_CAP_LOW op LOW_END. Op de pc nooit (0 = uit).
const FX_ACTIVE_CAP_LOW := 8
const QUALITY := preload("res://scripts/core/quality.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): fx-start en fx-stap
## Effects > Particle Opacity (19-10, zoals het origineel; zie particle_opacity()): de lijsten van het script per prefab
## (scripts/mb_fx_export.py --opacity).
const OPACITY_FILE := FX_DIR + "_opacity.json"
const OPACITY_STEP := 0.05         # stappen voor de alfa (aantal materiaal-varianten klein houden) [A]
## Een effect van spawn() op een vaste plek (zonder ouder, niet herhalend) krijgt een kleinere visibility_aabb: per
## eenheid 1,5 x hoe ver een deeltje kan komen (vorm + snelheid x leven + zwaartekracht, kracht en ruis + grootte) [A],
## zodat het buiten beeld niet getekend wordt (minder draw calls). Groter dan AABB_SIZE: AABB_SIZE. Zie _cull_reach en
## UnityFxInstance.set_cull. Eenheden met stroom over afstand of overgenomen snelheid (bewegende uitstoter) houden 80 m.
const CULL_MARGIN := 1.5
## PoolManager.Start: deze effecten komen uit een pool met CreatePooledItemTimeout; na zoveel s gaat het object terug in de
## pool (SetActive false), ook als er nog deeltjes leven [B] PoolManager.c <Start>b__107_*. Zonder eigen timeout geldt dit
## ook in de namaak. Gemeten: FootstepFx in het origineel na 36 beelden weg, in de namaak eerst 93 (het Ore-gruis leeft
## 1,2-1,5 s) [M] fx_test log_fx.
const POOL_TIMEOUT := {"GoldBurst": 1.0, "LightningStrikeFx": 0.4, "ChainLightning": 0.18, "FootstepFx": 0.6,
	"PlagueFx": 1.0, "GrandmaCrit": 0.5, "MegacritEffect": 0.5, "ExecuteEffect": 0.5, "BombExplosion": 0.5,
	"IceExplosionFx": 1.0, "RocketExplosion": 1.0, "BonkEffect": 1.0, "BulletHit": 1.5, "BloodmarkFx": 0.7,
	"CactusProjectile": 0.35, "TumbleweedExplosion": 0.6, "QuinsMask": 0.5, "SnekEffect": 0.8,
	"CritEffect": 0.5}     # critEffectPool: CreatePooledItemTimeout(.., maxCritPrefabs, 0,5) [B] b__107_8; het beeld is dan al op

# slot-nummers (zelfde als unity_particles.gdshader)
const S_LIFE := 0
const S_SPEED := 1
const S_SIZE := 2
const S_ROT := 5
const S_GRAV := 8
const S_SOL := 9
const S_ROL := 12
const S_VEL := 15
const S_ORB := 18
const S_OFF := 21
const S_RAD := 24
const S_SPDMOD := 25
const S_LIM := 26
const S_DRAG := 29
const S_FORCE := 30
const S_INH := 33
const S_NOISE := 34
const S_NPOS := 37
const S_FRAME := 40
const S_SFRAME := 41
const S_NSCROLL := 44

const F_SIZE3D := 1
const F_ROT3D := 2
const F_SOL := 4
const F_SOL3 := 8
const F_ROL := 16
const F_ROL3 := 32
const F_VEL := 64
const F_VEL_WORLD := 128
const F_LIM := 256
const F_LIM_SEP := 512
const F_LIM_WORLD := 1024
const F_FORCE := 2048
const F_FORCE_WORLD := 4096
const F_INH := 8192
const F_NOISE := 16384
const F_NOISE3 := 32768
const F_COL := 65536
const F_SHEET := 131072
const F_WORLD := 262144
const F_ORBITAL := 524288
const F_SHAPE := 1048576
const F_SHAPE_SCALE_ONLY := 2097152
const F_LOCAL_ALIGN := 4194304
const F_SHEET_RANDOM_ROW := 8388608

enum Unit { RATE, BURST_ONCE, BURST_LOOP, BURST_PING }

static var _index: Dictionary = {}
static var _defs: Dictionary = {}
static var _pools: Dictionary = {}
static var _active: Dictionary = {}
static var _capped: Dictionary = {}        # plafond-sleutel (_cap_key) -> Array met de actieve instanties
static var _cap_names: Dictionary = {}     # sleutel van spawn() -> "pool|<prefab>" of "" (geen plafond)
static var _cap_seen: Dictionary = {}      # plafond-sleutel -> [beeld, maat]: in dit beeld al vol bevonden (zie _cap_full)
static var _shaders: Dictionary = {}
static var _meshes: Dictionary = {}
static var _quad: QuadMesh = null
static var _keeper: Node = null
static var _op_data: Variant = null       # _opacity.json (bron van het script -> lijsten), één keer geladen
static var _op_files: Dictionary = {}      # effect-JSON -> zijn ParticleOpacity-scripts (Array, [] = geen script)
static var _op_rel: Dictionary = {}        # sleutel zonder "^" -> de scripts met delen in die (deel)boom (_op_key)
static var _fx_cap := -2                   # LOW_END-plafond (zie FX_ACTIVE_CAP_LOW); -2 = nog niet bepaald
## Stap D2 (24-10, Switch-test 5) [A] eigen keuze, alleen LOW_END: Quality-sleutel "hit_fx_per_tick" (op de pc niet in de
## tabel: geen plafond), zie _hit_tick_cap. De kale attach() (_attach_light, _light_key) is alleen een PROEF: standaard uit,
## ook op LOW_END (herstel 24-10); alleen Quality.overrides["attach_fx_light"] = true zet hem aan.
static var _hit_cap := -2                  # treffer-effecten per tik over alle bronnen samen; 0 = geen plafond; -2 = nog niet bepaald
static var _hit_frame := -1                # natuurkunde-tik (Engine.get_physics_frames) van de telling hieronder
static var _hit_n := 0                     # treffer-effecten die in die tik echt gestart zijn
static var _light_memo: Dictionary = {}    # omzetting -> de kale omzetting (_light_key)
static var _fx_on: Dictionary = {}         # omzetting -> [[instantie, plays], ...] met deeltjes (LOW_END-plafond)
static var _op_slider := -1.0              # Particle Opacity van Settings, onthouden (< 0 = opnieuw lezen; de keeper luistert)
static var _op_auto_on := -1               # Particles Auto Opacity aan (1) / uit (0); -1 = opnieuw lezen
## Onthouden per sleutel (24-10, Switch-test 5, stap D1; zelfde uitkomst, alleen niet elke spawn opnieuw rekenen):
static var _path_memo: Dictionary = {}     # sleutel van spawn/attach/has_fx -> path_of (alleen als _index geladen is)
static var _opk_memo: Dictionary = {}      # omzetting zonder "^" -> zichzelf (geen script) of [particle_opacity, _op_key]
static var _tmo_memo: Dictionary = {}      # sleutel -> POOL_TIMEOUT van het prefab (-1 = geen)
static var _src_ck: Dictionary = {}        # bron (hit_source) -> "hit|<bron>"
static var _done_ck: Dictionary = {}       # wapen (done_source) -> "done|<wapen>"
static var _cap_mx: Dictionary = {}        # plafond-sleutel -> _cap_max
## Eigen toeval van de deeltjes (19-10): in Unity raakt een ParticleSystem UnityEngine.Random niet [A]. Elke GPUParticles3D
## van een effect heeft use_fixed_seed, met een zaad hieruit bij het maken (_particles) en bij elke herstart
## (UnityFxInstance._reseed), en de startvertraging (UnityFxInstance._delay) komt ook hieruit. Zonder vast zaad trekt
## restart() (en emitting = true bij one_shot) een zaad uit het gedeelde toeval van Godot (Math::rand) [M] (proef 19-10),
## en daaruit trekken ook wapens, items en klanken. GPUParticles3D.new() trekt altijd één getal (in de constructor, ook
## met use_fixed_seed) [M]; daarom hebben de vijanden daarnaast een eigen toeval (EnemyManager.enemy_rng). Het zaad van
## deze stroom: één getal uit het gedeelde toeval bij het eerste gebruik (seed(x) vooraf = herhaalbaar).
static var _rng: RandomNumberGenerator = null
## De lus over de actieve instanties (in plaats van een _process per instantie). De keeper verwerkt na alle gewone nodes
## (prioriteit 0, waar de instanties eerst stonden) en voor player_inventory en perf_log (1000): wie in zijn _process een
## effect stopt, vrijgeeft of aan zet (meestal de ouder, die voor zijn kind kwam), doet dat dus nog voor de stap van dat
## beeld, en een level-up (pauze vanuit player_inventory) komt pas na de stap, zoals eerst [M] gebeurtenissen-log.
## Een instantie die in de _process-fase start, stapt pas het beeld erna (Godot: een node die tijdens _process bij komt,
## krijgt pas het volgende beeld een _process); _PhaseMark (eerste van het beeld) en _keeper_frame zeggen of die fase loopt.
const KEEPER_PRIORITY := 999
const MARK_PRIORITY := -100000
static var _live: Array = []
static var _proc_frame := -1           # _process-fase van dit beeld begonnen (Engine.get_process_frames)
static var _keeper_frame := -1         # de keeper is in dit beeld al geweest
## ---- FX1 (25-10, Switch-test 7, plan30) [A] eigen keuzes, alleen LOW_END; elk deel met een eigen Quality-sleutel (pc-waarde
## uit, LOW_END aan; Quality.overrides uit het debug-menu wordt elk beeld gevolgd, zie _fx1):
##  - "fx_tokens" (E2): een effect met plafond (_cap_key) zonder plek onder het LOW_END-plafond (FX_ACTIVE_CAP_LOW) en dat
##    alleen deeltjes heeft, krijgt geen instantie meer (die zou niets tonen: particles_off). Wel de klank op de plek
##    (prefab_audio.on_play_pos) en een "teken" (_tok): een eindtijd op de keeper-klok die tot dan meetelt voor het plafond,
##    zoals de instantie deed (HIT_POOL_MAX 20 per bron, POOL_MAX, DONE_POOL_MAX blijven kloppen). spawn() geeft dan null.
##  - "fx_park" (E1): de keeper loopt geen instanties zonder werk (next_tick INF) meer langs (_step_park, _wake).
##  - "fx_skip_empty" (E5a): een lege omzetting (Particle Opacity 0: "^0" zonder deeltjes, sporen, lijnen of modellen) van een
##    effect met plafond krijgt ook alleen klank en teken.
##  - "fx_prewarm" (E7): warmup.gd bouwt tijdens het zwart de hete effecten tot het plafond (prewarm_list), en MAX_POOL =
##    MAX_ACTIVE.
## Tokens en emmers lopen op de keeper-klok _kclock (som van de dt van de keeper zolang de boom niet op pauze staat: dezelfde
## klok als t van een instantie onder de stage).
const FX1_TOKENS := 1
const FX1_PARK := 2
const FX1_EMPTY := 4
const FX1_PREWARM := 8
static var _fx1_flags := -1                # -1 = nog niet gelezen (zie _fx1)
static var _fx1_frame := -1                # met Quality.overrides: het beeld waarin de vlaggen gelezen zijn
static var _fx1_ov := false                # de vlaggen komen uit een stand van het debug-menu (zonder stand: opnieuw lezen)
static var _kclock := 0.0                  # keeper-klok (s)
static var _tok: Dictionary = {}           # plafond-sleutel -> PackedFloat64Array met eindtijden (_kclock) van tekens
static var _park_was := false              # E1 stond vorig beeld aan (uit gezet: alles wekken, _unpark_all)
static var _tb: Dictionary = {}            # E1-emmer (int(eindtijd / TB_W)) -> Array van [eindtijd, instantie, park_gen]
static var _tb_next := 0                   # eerste emmer die nog bekeken moet worden
const TB_W := 1.0 / 60.0
## E1 bit-gelijk: de dt van elk beeld van de keeper (met E1 aan, zonder pauze) in een ring; de t van een geparkeerde instantie is
## park_t plus die dt's in dezelfde volgorde opgeteld als step() deed (_park_now). Met park_clock (keeper-klok) als benadering
## kwam vrijgeven soms een beeld anders uit (0,3 s = 18 x 1/60 ligt precies op de grens) [M].
const KRING := 8192
static var _kdts := PackedFloat64Array()
static var _kstep := 0                     # zoveel dt's staan er (ook voorbij de ring)
static var _ps_only_memo: Dictionary = {}  # omzetting -> alleen deeltjes (geen model, spoor, lijn of lint): E2
static var _empty_memo: Dictionary = {}    # omzetting -> helemaal leeg: E5a


## Het eigen toeval van de deeltjes (zie _rng).
static func rng() -> RandomNumberGenerator:
	if _rng == null:
		_rng = RandomNumberGenerator.new()
		_rng.seed = randi()
	return _rng


## Alles vrijgeven (pools, gedeelde materialen); gebeurt vanzelf als het spel stopt (_Keeper verlaat de boom).
static func clear_all() -> void:
	for p in _pools:
		for inst in _pools[p]:
			if is_instance_valid(inst):
				inst.set("in_pool", false)
				if not inst.is_inside_tree():
					inst.free()
	for p in _active:
		for inst in _active[p]:
			if is_instance_valid(inst) and not inst.is_inside_tree():
				inst.free()
	_pools.clear()
	_active.clear()
	for inst in _live:
		if is_instance_valid(inst):
			inst.set("in_live", false)
	_live.clear()
	_proc_frame = -1
	_keeper_frame = -1
	_capped.clear()
	_cap_names.clear()
	_cap_seen.clear()
	_op_files.clear()
	_op_rel.clear()
	_opk_memo.clear()
	_path_memo.clear()
	_tmo_memo.clear()
	_light_memo.clear()
	_fx_on.clear()
	_tok.clear()                           # FX1: tekens, emmers en de memo's per omzetting
	_tb.clear()
	_tb_next = 0
	_kclock = 0.0
	_kstep = 0
	_ps_only_memo.clear()
	_empty_memo.clear()
	_defs.clear()
	_shaders.clear()
	_meshes.clear()
	_quad = null
	_keeper = null
	PREFAB_AUDIO.clear_voices()            # vrije stemmen van losse klanken (prefab_audio.gd) weg bij afsluiten


class _Keeper:
	extends Node
	func _ready() -> void:
		# ParticleOpacity.OnSettingUpdated (subscribeToOpacityChange) [B]: live bijwerken bij een andere schuifstand
		var st: Node = get_node_or_null("/root/Settings")
		if st and st.has_signal("setting_changed"):
			st.connect("setting_changed", _on_setting)
	func _on_setting(setting: String, _value: Variant, _old: Variant) -> void:
		if setting == "particle_opacity" or setting == "particle_auto_opacity":
			UnityFx._op_slider = -1.0
			UnityFx._op_auto_on = -1
		if setting == "particle_opacity":
			UnityFx._opacity_changed()
	func _process(dt: float) -> void:
		var pk := PERF_LOG.sys_in(PERF_LOG.S_FXSTEP) if PERF_LOG.sys_on else -9   # [perf sys] meetpunt (24-10)
		UnityFx._step_all(dt)
		if pk != -9: PERF_LOG.sys_out(pk)
	func _exit_tree() -> void:
		UnityFx.clear_all()


class _PhaseMark:
	extends Node
	func _process(_dt: float) -> void:
		UnityFx._proc_frame = Engine.get_process_frames()


static func _ensure_keeper() -> void:
	if _keeper != null and is_instance_valid(_keeper):
		return
	var ml := Engine.get_main_loop() as SceneTree
	if ml == null:
		return
	_keeper = _Keeper.new()
	_keeper.name = "UnityFxKeeper"
	_op_slider = -1.0                      # vanaf nu luistert de keeper naar Settings
	_op_auto_on = -1
	_keeper.process_mode = Node.PROCESS_MODE_ALWAYS       # een instantie onder een ALWAYS-node loopt ook in een pauze
	_keeper.process_priority = KEEPER_PRIORITY
	var mark := _PhaseMark.new()
	mark.name = "PhaseMark"
	mark.process_mode = Node.PROCESS_MODE_ALWAYS
	mark.process_priority = MARK_PRIORITY
	_keeper.add_child(mark)
	# meteen in de boom als dat kan: dan stapt hij al in dit beeld (een effect uit de natuurkundestap krijgt, zoals eerst,
	# in hetzelfde beeld zijn eerste stap); tijdens het opstarten (root nog niet klaar) pas na dit beeld
	if ml.root.is_node_ready():
		ml.root.add_child(_keeper)
	else:
		ml.root.add_child.call_deferred(_keeper)


## UnityFxInstance.play: in de lus van de keeper (een keer); in de _process-fase van dit beeld gestart = dit beeld niet.
static func _live_add(inst: INSTANCE_SCRIPT) -> void:
	var f := Engine.get_process_frames()
	inst.skip_frame = f if _proc_frame == f and _keeper_frame != f else -1
	if not inst.in_live:
		inst.in_live = true
		_live.append(inst)


## Elk beeld (de keeper): alle actieve instanties een stap, in volgorde van starten; vrijgegeven instanties gaan eruit.
## Zoals de oude _process per instantie: alleen in de boom en als hij mag verwerken (pauze, process_mode van de ouders).
## FX1: eerst de keeper-klok (tekens, emmers); met "fx_park" (alleen LOW_END) de lus van _step_park.
static func _step_all(dt: float) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var run := tree == null or not tree.paused
	if run:
		_kclock += dt
	var park := _fx1(FX1_PARK)
	if park != _park_was:
		_park_was = park
		if not park:
			_unpark_all()
	if park:
		if run:                                  # E1: de dt van dit beeld voor _park_now
			if _kdts.is_empty():
				_kdts.resize(KRING)
			_kdts[_kstep % KRING] = dt
			_kstep += 1
		_step_park(dt)
		return
	var f := Engine.get_process_frames()
	var n := _live.size()
	var w := 0
	for i in n:
		var it: Variant = _live[i]
		if not is_instance_valid(it):
			continue
		var inst: INSTANCE_SCRIPT = it
		if not inst.active:
			inst.in_live = false
			continue
		_live[w] = inst
		w += 1
		if inst.skip_frame == f or not inst.is_inside_tree() or not inst.can_process():
			continue
		inst.step(dt)
	for j in range(n, _live.size()):      # tijdens de lus bijgekomen (komt niet voor: step start niets)
		_live[w] = _live[j]
		w += 1
	_live.resize(w)
	_keeper_frame = f


## FX1 E1 (alleen LOW_END, "fx_park"): zoals _step_all, maar een instantie die na zijn stap niets meer te doen heeft (next_tick
## INF) gaat uit de lus (_park). Zonder einde (release_at INF: projectielen, lussen) wacht hij tot iets hem wekt (_wake: stop,
## set_node_active, play_node, _arm, opacity_replay, play); met een einde komt hij in een emmer op de keeper-klok en wordt
## daar vrijgegeven (_tb_due). Bit-gelijk: t wordt precies zo opgeteld als in step() (_park_now), dus vrijgeven en wekken vallen
## in hetzelfde beeld; met alleen dit deel blijven de --low-end-controlegetallen gelijk [M] (25-10: bonebanaan, stage3_laat,
## stage3_kluit, alleswapens, eindzwerm). Anders is alleen de volgorde van de lus en van het vrijgeven (het toeval van de
## deeltjes, UnityFx.rng, en welke vrije instantie de pool teruggeeft: die hebben allemaal al hun RandomSfx-keuze).
static func _step_park(dt: float) -> void:
	var f := Engine.get_process_frames()
	if _tb.is_empty():
		_tb_next = int(floor(_kclock / TB_W))     # geen emmers: niet later duizenden lege langslopen
	else:
		_tb_due()
	var n := _live.size()
	var w := 0
	for i in n:
		var it: Variant = _live[i]
		if not is_instance_valid(it):
			continue
		var inst: INSTANCE_SCRIPT = it
		if not inst.active:
			inst.in_live = false
			continue
		if inst.skip_frame == f or not inst.is_inside_tree() or not inst.can_process():
			_live[w] = inst
			w += 1
			continue
		inst.step(dt)
		if not inst.active:
			inst.in_live = false
			continue
		if inst.next_tick == INF and _park(inst):
			continue
		_live[w] = inst
		w += 1
	for j in range(n, _live.size()):      # tijdens de lus bijgekomen (gewekt)
		_live[w] = _live[j]
		w += 1
	_live.resize(w)
	_keeper_frame = f


## Uit de lus (E1). Niet onder een ouder die ook in een pauze verwerkt (PROCESS_MODE_ALWAYS: het kist- en level-up-venster):
## die stapt in een pauze, de keeper-klok niet.
static func _park(inst: INSTANCE_SCRIPT) -> bool:
	var c: Node = inst
	while c != null:
		var pm := c.process_mode
		if pm != Node.PROCESS_MODE_INHERIT:
			if pm != Node.PROCESS_MODE_PAUSABLE:
				return false
			break
		c = c.get_parent()
	inst.in_live = false
	inst.park_gen += 1
	inst.park_t = inst.t
	inst.park_step = _kstep
	inst.park_clock = _kclock
	if inst.release_at == INF:
		inst.parked = 1
		return true
	inst.parked = 2
	var dl := _kclock + (inst.release_at - inst.t)        # ongeveer; _tb_due rekent het precies (_park_now)
	var b := maxi(int(floor(dl / TB_W)) - 1, _tb_next)   # een emmer eerder: de afronding van de keeper-klok
	var bv: Variant = _tb.get(b)
	if bv == null:
		_tb[b] = [[dl, inst, inst.park_gen]]
	else:
		(bv as Array).append([dl, inst, inst.park_gen])
	return true


## De emmers die om zijn (E1): vrijgeven als t (_park_now, precies zoals step() hem optelt) de eindtijd voorbij is, in hetzelfde
## beeld als step() bij t >= release_at. Bijna om: t onthouden (park_t, park_step) en volgend beeld opnieuw. Een instantie die nu
## niet mag verwerken (uit de boom, of een ouder op DISABLED) wacht; zijn t loopt dan wel door [A] (de gewone lus stapt hem niet).
static func _tb_due() -> void:
	var upto := int(floor(_kclock / TB_W))
	while _tb_next <= upto:
		var bv: Variant = _tb.get(_tb_next)
		if bv != null:
			var later: Array = []
			for row in bv:
				var it: Variant = row[1]
				if not is_instance_valid(it):
					continue
				var inst: INSTANCE_SCRIPT = it
				if not inst.active or inst.parked != 2 or inst.park_gen != int(row[2]):
					continue
				if _kclock + TB_W < float(row[0]) or not inst.is_inside_tree() or not inst.can_process():
					later.append(row)
					continue
				var tn := _park_now(inst)
				if tn < inst.release_at:
					inst.park_t = tn                      # bijna: de som tot nu onthouden, volgend beeld alleen de nieuwe dt
					inst.park_step = _kstep
					inst.park_clock = _kclock
					later.append(row)
					continue
				inst.t = tn
				inst.parked = 0
				inst.release()
			if not later.is_empty() and _tb_next == upto:
				_tb[_tb_next] = later                 # nog niet om (of wacht): volgend beeld opnieuw
				break
			_tb.erase(_tb_next)
			if not later.is_empty():
				var nv: Variant = _tb.get(_tb_next + 1)
				if nv == null:
					_tb[_tb_next + 1] = later
				else:
					(nv as Array).append_array(later)
		_tb_next += 1


## E1: een geparkeerde instantie krijgt weer werk: t bijwerken en terug in de lus (dit beeld nog een stap, zoals in de lus).
static func _wake(inst: INSTANCE_SCRIPT) -> void:
	if inst.parked != 0:
		inst.t = _park_now(inst)
		inst.parked = 0
		inst.park_gen += 1
	if not inst.in_live and inst.active:
		inst.in_live = true
		inst.skip_frame = -1
		_live.append(inst)


## E1: de t die een geparkeerde instantie nu zou hebben: park_t plus de dt's van de beelden sinds het parkeren, in dezelfde
## volgorde opgeteld als step() deed (bit-gelijk). Langer dan KRING beelden geparkeerd (een lus die minuten wacht): de
## keeper-klok als benadering [A].
static func _park_now(inst: INSTANCE_SCRIPT) -> float:
	if _kstep - inst.park_step > KRING:
		return inst.park_t + (_kclock - inst.park_clock)
	var t := inst.park_t
	for i in range(inst.park_step, _kstep):
		t += _kdts[i % KRING]
	return t


## E1 gaat uit (debug-menu): alle geparkeerde instanties terug in de lus.
static func _unpark_all() -> void:
	for p in _active:
		for it in _active[p]:
			if is_instance_valid(it):
				var inst: INSTANCE_SCRIPT = it
				if inst.active and inst.parked != 0:
					_wake(inst)
	_tb.clear()


## FX1: staat dit deel aan (bit FX1_*)? Alleen LOW_END (pc-waarde uit); de Quality-sleutels fx_tokens, fx_park, fx_skip_empty en
## fx_prewarm. Met een stand uit het debug-menu (Quality.overrides) eens per beeld opnieuw gelezen, anders één keer. Zijn de
## standen weer weg (Beeldstanden terugzetten: Quality.clear_overrides), dan één keer opnieuw: anders bleef de laatst gelezen
## stand hangen tot een herstart (ook MAX_POOL, dat _fx1_read zet) (herstel 25-10).
static func _fx1(bit: int) -> bool:
	if not (QUALITY.overrides as Dictionary).is_empty():
		var fr := Engine.get_process_frames()
		if fr != _fx1_frame or _fx1_flags < 0:
			_fx1_frame = fr
			_fx1_flags = _fx1_read()
		_fx1_ov = true
	elif _fx1_flags < 0 or _fx1_ov:
		_fx1_ov = false
		_fx1_flags = _fx1_read()
	return (_fx1_flags & bit) != 0


static func _fx1_read() -> int:
	var lo := QUALITY.low_end()
	var fl := 0
	if bool(QUALITY.value("fx_tokens", lo)):
		fl |= FX1_TOKENS
	if bool(QUALITY.value("fx_park", lo)):
		fl |= FX1_PARK
	if bool(QUALITY.value("fx_skip_empty", lo)):
		fl |= FX1_EMPTY
	if bool(QUALITY.value("fx_prewarm", lo)):
		fl |= FX1_PREWARM
	MAX_POOL = MAX_ACTIVE if (fl & FX1_PREWARM) != 0 else 48
	return fl


## Afspraak met PerfLog (R): het aantal effect-instanties in gebruik, ook de geparkeerde (E1): dat is wat _live.size() voor FX1
## telde, dus vergelijkbaar met de logboeken van test 6 (een geparkeerd effect tekent nog gewoon). with_parked = false: alleen
## die in de lus van de keeper (wat fx-stap kost). Eén keer per logregel: loopt _active langs.
static func live_count(with_parked := true) -> int:
	var n := 0
	for p in _active:
		for it in _active[p]:
			if is_instance_valid(it):
				var inst: INSTANCE_SCRIPT = it
				if inst.active and (with_parked or inst.parked == 0):
					n += 1
	return n


# ------------------------------------------------------------------------------------------------ openbaar
## Pad van de effect-JSON voor een prefab-verwijzing ("GameObject:Naam@bestand#id"), een prefabnaam of een res://-pad.
static func path_of(key: String) -> String:
	if key == "":
		return ""
	var base := key
	var extra := ""
	var bar := key.find("|")
	if bar >= 0:
		base = key.substr(0, bar)
		extra = key.substr(bar)
	if base.begins_with("res://"):
		return key
	_load_index()
	var p := ""
	if _index.has(base):
		p = _index[base]
	elif base.begins_with("GameObject:") and base.contains("@"):
		var at := base.rfind("@")
		var k2 := "GameObject:" + base.substr(at + 1)
		if _index.has(k2):
			p = _index[k2]
		else:
			var nm := base.substr(11, at - 11)
			if _index.has(nm):
				p = _index[nm]
	return p + extra if p != "" else ""


static func has_fx(key: String) -> bool:
	return _path_m(key) != ""


## path_of, onthouden per sleutel (D1, 24-10): de uitkomst hangt alleen van _index af (één keer geladen). Pas onthouden als de
## index er is (een leeg antwoord van vóór het laden blijft niet hangen).
static func _path_m(key: String) -> String:
	var hit: Variant = _path_memo.get(key)
	if hit != null:
		return hit
	var p := path_of(key)
	if not _index.is_empty() or key.begins_with("res://"):
		_path_memo[key] = p
	return p


## De draaiing van de wortel van het prefab (in de export al in Godot-assen). Unity laat die staan als de code alleen de
## plek zet (Instantiate, of uit een pool): de stage-deeltjes en PlayerLand staan zo -90 graden om x (rechtop) [B].
## spawn() neemt hem niet zelf: de meeste aanroepers zetten de draaiing (naar het doel, de looprichting).
static func prefab_basis(key: String) -> Basis:
	var file := path_of(key).get_slice("|", 0)
	if file == "":
		return Basis.IDENTITY
	var d: Variant = _json_cache.get(file)
	if d == null and Data.file_exists(file):
		d = Data.json_copy(file)
		_json_cache[file] = d
	if not (d is Dictionary) or not (d as Dictionary).has("root"):
		return Basis.IDENTITY
	var q: Array = ((d as Dictionary)["root"] as Dictionary).get("rot", [0, 0, 0, 1])
	return Basis(Quaternion(float(q[0]), float(q[1]), float(q[2]), float(q[3])).normalized())


## Eenmalig effect op een plek (ontploffing, treffer, mondingsvuur). timeout > 0: na zoveel s terug in de pool
## (zoals de pools van het origineel); anders als alle deeltjes op zijn.
## Pool vol (POOL_MAX, opts "hit_source" = treffer per bron, "done_source" = eind-effect per wapen): null, en er speelt
## niets, ook geen klank [B] (zie POOL_MAX). De aanroeper moet null aankunnen.
static func spawn(key: String, xform: Transform3D, parent: Node = null, opts: Dictionary = {}) -> Node3D:
	if not PERF_LOG.sys_on:                  # [perf sys] meetpunt (24-10): effecten starten
		return _spawn_fx(key, xform, parent, opts)
	var pk := PERF_LOG.sys_in(PERF_LOG.S_FX)
	var inst := _spawn_fx(key, xform, parent, opts)
	PERF_LOG.sys_out(pk)
	return inst


static func _spawn_fx(key: String, xform: Transform3D, parent: Node, opts: Dictionary) -> Node3D:
	var ck := _cap_key(key, opts)
	if ck != "" and _cap_full(ck):
		return null
	# D2 (alleen LOW_END) [A]: treffer-effecten hoogstens _hit_tick_cap() per tik over alle bronnen samen
	var hc := _hit_tick_cap() if opts.has("hit_source") else 0
	if hc > 0 and _hit_tick_full(hc):
		return null
	# FX1 E2/E5a (alleen LOW_END): geen instantie die niets zou tonen, alleen de klank en een teken (zie _tok_try)
	if ck != "" and parent == null and _fx1_flags != 0 and (_fx1(FX1_TOKENS) or _fx1(FX1_EMPTY)) \
			and _tok_try(key, xform, ck, opts):
		if hc > 0:
			_hit_n += 1
		return null
	var inst: INSTANCE_SCRIPT = _take(key, parent, opts, ck == "")
	if inst == null:
		return null
	if hc > 0:
		_hit_n += 1                            # _hit_tick_full zette _hit_frame op deze tik
	if opts.has("hit_source") or opts.has("hit_enemy"):
		PERF_LOG.cnt[PERF_LOG.C_HIT_FX] += 1   # [perf sys] teller (FX1: hierheen uit weapon_attack.gd): treffer-effect echt gestart
	_cap_set(inst, ck)
	if opts.has("scale"):
		inst.global_transform = xform * Transform3D(Basis.from_scale(Vector3.ONE * float(opts["scale"])), Vector3.ZERO)
	else:
		inst.global_transform = xform * _XF_ONE       # dezelfde som als met schaal 1,0 (D1: niet elke keer opbouwen)
	inst.set_cull(parent == null and not inst.looping)     # vaste plek: kleine visibility_aabb (zie CULL_MARGIN)
	var timeout := float(opts.get("timeout", -1.0))
	if timeout <= 0.0:
		timeout = _timeout_of(key)
	# LOW_END-plafond (FX_ACTIVE_CAP_LOW): boven het plafond geen deeltjes, wel de instantie (klank, logica); lussen niet
	var fc := _fx_active_cap()
	var capped: bool = fc > 0 and not inst.looping
	inst.particles_off = capped and not _fx_on_room(inst.fx_path, fc)
	inst.play(timeout, opts)
	if capped and not inst.particles_off:
		(_fx_on[inst.fx_path] as Array).append([inst, inst.plays])
	# gestart in "LateUpdate" (prefab_audio late_update: bijl, banaan): FxLog.cs ziet het in het origineel pas een beeld
	# later, net als AudioLog de klank; meter.gd log_fx logt het dan ook pas na dit beeld (alleen het log)
	inst.log_after_frame = Engine.get_process_frames() if PREFAB_AUDIO.late_update else -1
	PREFAB_AUDIO.on_play(key, inst, opts)      # AudioSource playOnAwake / RandomSfx / AudioSpamFilter van de prefab [B]
	return inst


## FX1 E2 en E5a (alleen LOW_END, sleutels fx_tokens en fx_skip_empty): een effect met plafond (ck), zonder ouder, krijgt
## geen instantie als die niets zou tonen:
##  - E5a: de omzetting is helemaal leeg (Particle Opacity 0, "^0": geen deeltjes, sporen, lijnen of modellen);
##  - E2: er is geen plek onder het LOW_END-plafond (_fx_on_room; de instantie kreeg dan particles_off), het effect herhaalt
##    niet en heeft alleen deeltjes (geen model, spoor, lijn of lint: die bleven met particles_off zichtbaar).
## Dan alleen de klank op de plek (prefab_audio.on_play_pos; RandomSfx kiest elke keer opnieuw, de klank volgt niets en
## stopt niet als het effect zou stoppen [A]) en een teken voor het plafond tot de eindtijd van de instantie (opts timeout,
## POOL_TIMEOUT, anders het einde van het effect). Niet met opts vmax of burst (eigen omzetting per waarde).
static func _tok_try(key: String, xform: Transform3D, ck: String, opts: Dictionary) -> bool:
	if opts.has("vmax") or opts.has("burst"):
		return false
	var p := _path_m(key)
	if p == "":
		return false
	var pk := _op_key_m(p)
	var empty := pk != p and _fx1(FX1_EMPTY) and _def_empty(pk)
	if not empty:
		if not _fx1(FX1_TOKENS):
			return false
		var fc := _fx_active_cap()
		if fc <= 0 or not _def_ps_only(pk) or _fx_on_room(pk, fc):
			return false
	_ensure_keeper()                           # de keeper-klok moet lopen (een teken kan het eerste effect zijn)
	var to := float(opts.get("timeout", -1.0))
	if to <= 0.0:
		to = _timeout_of(key)
	if to <= 0.0:
		var dv: Variant = _defs.get(pk)
		to = float((dv as Dictionary).get("end", 0.0)) + 0.05 if dv != null else 0.5
	var tv: Variant = _tok.get(ck)
	if tv == null:
		_tok[ck] = PackedFloat64Array([_kclock + to])
	else:
		var ta: PackedFloat64Array = tv            # gesorteerd (zie _tok_count)
		ta.insert(ta.bsearch(_kclock + to, false), _kclock + to)
		_tok[ck] = ta
	PREFAB_AUDIO.on_play_pos(key, xform.origin, opts)
	return true


## E2: heeft deze omzetting alleen deeltjessystemen (en herhaalt hij niet)? Onthouden per omzetting.
static func _def_ps_only(pk: String) -> bool:
	var m: Variant = _ps_only_memo.get(pk)
	if m != null:
		return m
	var dv: Variant = _defs.get(pk)
	var def: Dictionary = dv if dv != null else _def(pk)
	var ok := not def.is_empty() and not bool(def.get("looping", false))
	if ok:
		for nd in def["nodes"]:
			if nd["mesh"] != null or nd["trail"] != null or nd["line"] != null or nd.get("ribbon") != null:
				ok = false
				break
	_ps_only_memo[pk] = ok
	return ok


## E5a: is deze omzetting helemaal leeg (niets om te tekenen)? Onthouden per omzetting.
static func _def_empty(pk: String) -> bool:
	var m: Variant = _empty_memo.get(pk)
	if m != null:
		return m
	var dv: Variant = _defs.get(pk)
	var def: Dictionary = dv if dv != null else _def(pk)
	var empty := not def.is_empty()
	if empty:
		for nd in def["nodes"]:
			if not (nd["units"] as Array).is_empty() or nd["mesh"] != null or nd["trail"] != null or nd["line"] != null \
					or nd.get("ribbon") != null:
				empty = false
				break
	_empty_memo[pk] = empty
	return empty


## Hoeveel tekens van deze plafond-sleutel tellen nu nog mee (E2/E5a)? Verlopen tekens gaan eruit. De eindtijden staan
## gesorteerd (_tok_try voegt ze op hun plek in), dus de verlopen staan vooraan: één bsearch, geen lus (pool_full wordt bij een
## golf vijanden tot 200 keer per tik gevraagd).
static func _tok_count(ck: String) -> int:
	var tv: Variant = _tok.get(ck)
	if tv == null:
		return 0
	var ta: PackedFloat64Array = tv
	var k := ta.bsearch(_kclock, false)           # zoveel eindtijden <= nu
	if k == 0:
		return ta.size()
	if k >= ta.size():
		_tok.erase(ck)
		return 0
	ta = ta.slice(k)
	_tok[ck] = ta
	return ta.size()


## Transform3D(Basis.from_scale(Vector3.ONE * 1.0), Vector3.ZERO): de schaal van spawn() zonder opts "scale".
const _XF_ONE := Transform3D(Basis(Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)), Vector3.ZERO)


## De time-out van PoolManager voor dit prefab (POOL_TIMEOUT), onthouden per sleutel (D1).
static func _timeout_of(key: String) -> float:
	var hit: Variant = _tmo_memo.get(key)
	if hit != null:
		return hit
	var p := _path_m(key)
	var v := float(POOL_TIMEOUT.get(p.get_slice("|", 0).get_file().get_basename(), -1.0))
	if p != "":
		_tmo_memo[key] = v
	return v


## Effect dat een node volgt (projectiel). Loopt tot release() (meteen weg, zoals SetActive(false)) of stop().
static func attach(key: String, parent: Node3D, opts: Dictionary = {}) -> Node3D:
	if not PERF_LOG.sys_on:                  # [perf sys] meetpunt (24-10)
		return _attach_fx(key, parent, opts)
	var pk := PERF_LOG.sys_in(PERF_LOG.S_FX)
	var inst := _attach_fx(key, parent, opts)
	PERF_LOG.sys_out(pk)
	return inst


static func _attach_fx(key: String, parent: Node3D, opts: Dictionary) -> Node3D:
	if parent == null:
		return null
	# D2-proef [A] (standaard uit, alleen met Quality.overrides, zie _attach_light): onder een vliegend projectiel
	# (ProjectileBase, ook de zones van de zwaarden) de kale omzetting
	var light := _attach_light() and parent.has_method("attach_unity_fx")
	var inst: INSTANCE_SCRIPT = _take(key, parent, opts, true, light)
	if inst == null:
		return null
	inst.transform = Transform3D(Basis.from_scale(Vector3.ONE * float(opts.get("scale", 1.0))), Vector3.ZERO)
	inst.set_cull(false)                                   # volgt een node: visibility_aabb AABB_SIZE
	inst.play(-1.0, opts, true)                            # attached (D1: geen kopie van opts meer met "attached")
	PREFAB_AUDIO.on_play(key, inst, opts)
	return inst


## Afspraak met PE (FX1, 25-10; projectiel-pool, projectile_base.gd attach_unity_fx): een geparkeerd effect onder een
## hergebruikt projectiel (UnityFxInstance.np_park) opnieuw starten, zoals _attach_fx maar zonder _take: geen verhangen en geen
## node_added. Weer in _active (zonder overname bij MAX_ACTIVE: zonder pool kwam dit effect vrij uit de UnityFx-pool, en
## _take neemt dan ook niets over). Ook de keeper wekken (_ensure_keeper; play() zet hem weer in de lus). Met het meetpunt
## fx-start, zoals attach().
static func np_reattach(key: String, inst: INSTANCE_SCRIPT, opts: Dictionary) -> void:
	var pk := PERF_LOG.sys_in(PERF_LOG.S_FX) if PERF_LOG.sys_on else -9
	_ensure_keeper()
	var av: Variant = _active.get(inst.fx_path)
	if av == null:
		_active[inst.fx_path] = [inst]
	else:
		(av as Array).append(inst)
	inst.visible = true
	inst.process_mode = Node.PROCESS_MODE_INHERIT
	inst.particles_off = false
	inst.voices_enter()
	if not inst.op_def.is_empty():
		inst.op_auto = float(opts.get("auto_size", -1.0))
		inst.apply_opacity()
	inst.transform = Transform3D(Basis.from_scale(Vector3.ONE * float(opts.get("scale", 1.0))), Vector3.ZERO)
	inst.set_cull(false)
	inst.play(-1.0, opts, true)
	PREFAB_AUDIO.on_play(key, inst, opts)
	if pk != -9: PERF_LOG.sys_out(pk)


## Afspraak met PE (hulp, mag): past een geparkeerd effect nog bij deze sleutel, dus is het dezelfde omzetting die attach()
## onder een projectiel nu zou nemen? Particle Opacity kan midden in een run wisselen ("^0" of niet; ook de D2-proef
## attach_fx_light). Zo niet: het oude effect weg (release) en gewoon attach().
static func np_fits(key: String, inst: INSTANCE_SCRIPT) -> bool:
	var p := _path_m(key)
	if p == "" or inst == null:
		return false
	return inst.fx_path == (_light_key(p) if _attach_light() else _op_key_m(p))


## FX1 E7 (alleen LOW_END, sleutel fx_prewarm): de effecten die warmup.gd tijdens het zwart tot het plafond vooraf bouwt
## (gelijktijdig, stil, onder de warm-camera; daarna in de pool), als [sleutel, aantal]. Plafond: FX_ACTIVE_CAP_LOW (met
## deeltjes), of POOL_MAX als die kleiner is. Gekozen uit de census van stage3_laat/kluit (25-10, invalshoek effecten): de
## effecten die midden in een gevecht nog nieuw gebouwd werden of het vaakst tegelijk leven. Leeg op de pc.
const PREWARM := ["GeneralProjectileHit", "CritEffect", "EnemySpawnFx", "FireballMuzzle", "PickupEffect"]
static func prewarm_list() -> Array:
	var out: Array = []
	if not _fx1(FX1_PREWARM):
		return out
	var fc := maxi(_fx_active_cap(), 1)
	for nm in PREWARM:
		if not has_fx(nm):
			continue
		var n := fc
		if POOL_MAX.has(nm):
			n = mini(n, int(POOL_MAX[nm]))
		out.append([nm, n])
	return out


## Alle effecten van een prefab vooraf omzetten (shaders compileren bij het laden, niet midden in het spel). Dezelfde
## sleutel als _take (ook bij Particle Opacity 0: de omzetting zonder de verborgen delen, "^0").
static func warm(keys: Array) -> void:
	var light := _attach_light()
	for k in keys:
		var p := _path_m(str(k))
		if p != "":
			_def(_op_key(p))
			if light:
				_def(_light_key(p))              # D2-proef aan: ook de kale omzetting van attach() (_light_key)


## D2-proef (24-10, Switch-test 5) [A] eigen keuze: attach() onder een vliegend projectiel krijgt de kale omzetting
## (_light_key). Herstel 24-10 (review): STANDAARD UIT, ook op LOW_END en de Switch. De sleutel "attach_fx_light" in
## Quality.LOW_END telt niet mee; alleen een tijdelijke stand Quality.overrides["attach_fx_light"] = true (debug-menu of
## code, niet bewaard) zet hem aan. Reden (gemeten, --low-end --bench alleswapens): 19 van de 20 projectiel-effecten van de
## wapens worden zo helemaal onzichtbaar. Hun ParticleOpacity-script verbergt bij "^0" model, spoor en deeltjes (zoals het
## origineel bij de schuif op 0), of ze bestaan alleen uit deeltjes ("^P" is dan ook leeg); alleen PoisonFlask houdt zijn
## modellen. De winst is klein (fx-start ~-10 %, de rest binnen de ruis), dus kiest megakip zelf.
static func _attach_light() -> bool:
	var ov := QUALITY.overrides as Dictionary
	return not ov.is_empty() and bool(ov.get("attach_fx_light", false))


## De kale omzetting voor attach() (D2-proef, alleen met Quality.overrides): heeft het prefab (de deelboom van de sleutel)
## een ParticleOpacity-script zonder live bijwerken, dan de omzetting van Particle Opacity 0 ("^0", zie _op_key: zoals het
## origineel bij de schuif op 0); anders "^P": dezelfde omzetting zonder deeltjessystemen (geen GPUParticles3D en geen lint
## van de Trails-module; sporen, lijnen en modellen blijven). Klank en logica blijven in beide gevallen. Onthouden per
## omzetting.
static func _light_key(p: String) -> String:
	var hit: Variant = _light_memo.get(p)
	if hit != null:
		return hit
	var lk := p + "^P"
	for info in _op_rel_of(p):
		if not bool(info.get("sub", false)):
			lk = p + "^0"
			break
	_light_memo[p] = lk
	return lk


## D2 (24-10, Switch-test 5) [A] eigen keuze, alleen LOW_END (Quality-sleutel "hit_fx_per_tick"; pc: 0 = geen plafond):
## hoogstens zoveel treffer-effecten (spawn met opts "hit_source") per natuurkunde-tik over alle bronnen samen, bovenop de
## HIT_POOL_MAX per bron. Daarboven geeft spawn() null en is pool_full waar (alle aanroepers kunnen null aan).
static func _hit_tick_cap() -> int:
	if not (QUALITY.overrides as Dictionary).is_empty():
		return int(QUALITY.value("hit_fx_per_tick", 0))
	if _hit_cap == -2:
		_hit_cap = int(QUALITY.value("hit_fx_per_tick", 0))
	return _hit_cap


## Zijn er in deze tik al hc treffer-effecten gestart? (Een nieuwe tik begint de telling opnieuw.)
static func _hit_tick_full(hc: int) -> bool:
	var pf := Engine.get_physics_frames()
	if pf != _hit_frame:
		_hit_frame = pf
		_hit_n = 0
	return _hit_n >= hc


## Het LOW_END-plafond voor actieve instanties per effect (FX_ACTIVE_CAP_LOW); 0 = geen (de pc). Met een stand uit het
## debug-menu (Quality.overrides, eigen toevoeging) elke keer opnieuw gelezen, anders één keer.
static func _fx_active_cap() -> int:
	if not (QUALITY.overrides as Dictionary).is_empty():
		return int(QUALITY.value("fx_active_cap", FX_ACTIVE_CAP_LOW if QUALITY.low_end() else 0))
	if _fx_cap == -2:
		_fx_cap = int(QUALITY.value("fx_active_cap", FX_ACTIVE_CAP_LOW if QUALITY.low_end() else 0))
	return _fx_cap


## Nog plek onder het LOW_END-plafond voor deze omzetting? Telt de instanties met deeltjes die nog in dezelfde beurt
## spelen (zelfde plays, actief); alleen bij een volle lijst opruimen (hoogstens fc stappen).
static func _fx_on_room(path: String, fc: int) -> bool:
	var l: Variant = _fx_on.get(path)
	if l == null:
		_fx_on[path] = []
		return true
	var arr: Array = l
	if arr.size() < fc:
		return true
	var w := 0
	for i in arr.size():
		var row: Array = arr[i]
		var it: Variant = row[0]
		if not is_instance_valid(it):
			continue
		var on: INSTANCE_SCRIPT = it
		if on.active and on.plays == int(row[1]) and not on.particles_off:
			arr[w] = row
			w += 1
	arr.resize(w)
	return w < fc


static func root() -> Node:
	var s: Variant = Run.stage                 # D1: één keer lezen (zelfde test als eerst)
	if s and is_instance_valid(s):
		return s
	var ml := Engine.get_main_loop() as SceneTree
	return ml.current_scene if ml else null


## Is de pool van dit effect vol (zie POOL_MAX)? Dan zou spawn() null geven. Voor wie de klank apart start.
## Afspraak (24-10, Switch-test 5): dezelfde regel als spawn() (_cap_key + _cap_full) zonder iets te bouwen, ook voor treffer- en
## eind-effecten (opts "hit_source" / "done_source"). Wie een treffer-effect start vraagt dit EERST en slaat het bouwen van opts,
## look_basis en Transform3D over als de pool vol is (WeaponAttack.spawn_hit, stap B1). Groep D (dit bestand) houdt de naam, de
## argumenten en deze regel; maak hem goedkoper, niet anders.
static func pool_full(key: String, opts: Dictionary = {}) -> bool:
	var ck := _cap_key(key, opts)
	if ck != "" and _cap_full(ck):
		return true
	if opts.has("hit_source"):                 # D2 (LOW_END): het plafond per tik telt mee, zoals in spawn()
		var hc := _hit_tick_cap()
		return hc > 0 and _hit_tick_full(hc)
	return false


# ------------------------------------------------------------------------------------------------ pool
## Plafond-sleutel voor spawn(): treffers per bron, eind-effecten per wapen, anders per prefab uit POOL_MAX; "" = geen.
## De sleutels van PoolManager: projectileHitPools[source], projectileDonePools[eWeapon], de vaste pools [B].
static func _cap_key(key: String, opts: Dictionary) -> String:
	if opts.has("hit_source"):
		var src: Variant = opts["hit_source"]
		var hk: Variant = _src_ck.get(src)        # D1: "hit|" + str(bron) één keer per bron
		if hk == null:
			hk = "hit|" + str(src)
			_src_ck[src] = hk
		return hk
	if opts.has("done_source"):
		var dsrc: Variant = opts["done_source"]
		var dk: Variant = _done_ck.get(dsrc)
		if dk == null:
			dk = "done|" + str(dsrc)
			_done_ck[dsrc] = dk
		return dk
	var ck: Variant = _cap_names.get(key)
	if ck == null:
		var nm := path_of(key).get_file().get_basename() if not key.contains("|") else ""
		ck = "pool|" + nm if nm != "" and POOL_MAX.has(nm) else ""
		_cap_names[key] = ck
	return ck


static func _cap_max(ck: String) -> int:
	var hit: Variant = _cap_mx.get(ck)           # D1: onthouden per plafond-sleutel
	if hit != null:
		return hit
	var mx := 0
	if ck.begins_with("hit|"):
		mx = HIT_POOL_MAX
	elif ck.begins_with("done|"):
		mx = DONE_POOL_MAX
	else:
		mx = int(POOL_MAX.get(ck.substr(5), 0))
	_cap_mx[ck] = mx
	return mx


## Hoogstens max tegelijk actief; instanties die weg of niet meer actief zijn tellen niet (meer) mee.
## Al vol bevonden in dit beeld, en de lijst is niet kleiner geworden: meteen waar (19-10). Een instantie gaat alleen via
## _return of _take (_cap_drop) uit de lijst, en wordt pas aan het eind van een beeld vrijgegeven (queue_free); zo kost
## een volle pool niet elke keer de lus (EnemySpawnFx: tot 200 spawns in één tik, pc ~9 us per controle) [M].
## FX1 E2/E5a (alleen LOW_END): de tekens (_tok) tellen mee zolang ze lopen, zoals de instanties die ze vervangen.
static func _cap_full(ck: String) -> bool:
	var lv: Variant = _capped.get(ck)
	var live: Array = lv if lv != null else []
	var mx := _cap_max(ck)
	var ntok := _tok_count(ck) if not _tok.is_empty() else 0
	if live.size() + ntok < mx:
		return false
	var fr := Engine.get_process_frames()
	var seen: Variant = _cap_seen.get(ck)
	if seen != null and int(seen[0]) == fr and int(seen[1]) == live.size() and (ntok == 0 or float(seen[2]) == _kclock):
		return true
	var still: Array = []
	for a in live:
		if is_instance_valid(a):
			var fi: INSTANCE_SCRIPT = a
			if fi.active and fi.cap_key == ck:
				still.append(a)
	_capped[ck] = still
	if still.size() + ntok >= mx:
		_cap_seen[ck] = [fr, still.size(), _kclock]     # FX1: met tekens ook de keeper-klok (een teken verloopt alleen daar)
		return true
	return false


## Een instantie hoort bij één plafond tegelijk: eerst uit de vorige lijst (hergebruikt uit de pool, of overgenomen).
## Het plafond staat in UnityFxInstance.cap_key (D1, 24-10; was de meta "fx_cap": zelfde regel, goedkoper).
static func _cap_set(inst: INSTANCE_SCRIPT, ck: String) -> void:
	_cap_drop(inst)
	if ck == "":
		return
	inst.cap_key = ck
	var lv: Variant = _capped.get(ck)
	if lv == null:
		_capped[ck] = [inst]
	else:
		(lv as Array).append(inst)


static func _cap_drop(inst: INSTANCE_SCRIPT) -> void:
	if inst.cap_key == "":
		return
	var ck := inst.cap_key
	inst.cap_key = ""
	var lv: Variant = _capped.get(ck)
	if lv != null:
		(lv as Array).erase(inst)


## steal = false (effect met plafond): nooit de oudste overnemen, dan liever een nieuwe instantie.
## light = true (D2-proef, alleen attach() met Quality.overrides attach_fx_light): de kale omzetting (_light_key) in
## plaats van _op_key.
static func _take(key: String, parent: Node, opts: Dictionary = {}, steal := true, light := false) -> Node3D:
	_ensure_keeper()
	var p := _path_m(key)
	if p == "":
		return null
	if opts.has("vmax"):
		p += "~%d" % int(opts["vmax"])
	# eigen aantal voor de eerste burst (ItemCactus: ParticleSystem.Burst.count = clamp(numProjectiles, 3, 40) [B]):
	# eigen omzetting en pool per aantal, zoals ~vmax (het plafond telt per prefab, dus over alle aantallen samen)
	if opts.has("burst"):
		p += "*%d" % int(opts["burst"])
	# Effects > Particle Opacity (19-10): één omzetting voor alle waarden tussen 0 en 1 (de alfa per instantie, apply_opacity);
	# alleen bij 0 een eigen omzetting zonder de verborgen delen ("^0"), zie _op_key
	p = _light_key(p) if light else _op_key_m(p)
	var dv: Variant = _defs.get(p)
	var def: Dictionary = dv if dv != null else _def(p)
	if def.is_empty():
		return null
	var par := parent if parent != null else root()
	if par == null:
		return null
	var pv: Variant = _pools.get(p)
	var inst: INSTANCE_SCRIPT = null
	if pv != null:
		var pool: Array = pv
		while not pool.is_empty() and inst == null:
			var c: Variant = pool.pop_back()
			# vrij: buiten de boom, of verborgen onder de stage gebleven (UnityFxInstance.release, niet actief)
			if is_instance_valid(c):
				var ci: INSTANCE_SCRIPT = c
				ci.in_pool = false
				if not ci.is_inside_tree() or not ci.active:
					inst = ci
	var av: Variant = _active.get(p)
	if inst == null:
		# D1 (24-10): de lijst alleen opschonen (vrijgegeven = ongeldige eruit) als hij aan MAX_ACTIVE zit; daaronder kan
		# er toch niets overgenomen worden (ongeldige tellen niet mee, dus minder dan MAX_ACTIVE geldige). Zelfde keuze als
		# eerst, zonder elke keer de hele lijst te kopiëren.
		if av != null and (av as Array).size() >= MAX_ACTIVE:
			var alive: Array = []
			for a in av:
				if is_instance_valid(a):
					alive.append(a)
			av = alive
			_active[p] = alive
			if steal and alive.size() >= MAX_ACTIVE:
				var old: Variant = alive.pop_front()
				if is_instance_valid(old):
					inst = old
					inst.release(false)
					_cap_drop(inst)
		if inst == null:
			inst = _build(def)
	if av == null:
		_active[p] = [inst]
	else:
		(av as Array).append(inst)
	var cur := inst.get_parent()
	if cur != par:
		if cur != null:
			cur.remove_child(inst)
		par.add_child(inst)
	inst.visible = true
	inst.process_mode = Node.PROCESS_MODE_INHERIT      # in de pool stond hij op DISABLED (UnityFxInstance.release)
	inst.particles_off = false
	inst.voices_enter()
	# ParticleOpacity.OnEnable -> Refresh [B]: de waarde van nu (met auto-opacity uit opts "auto_size") op deze instantie,
	# per script met zijn eigen curve
	if not inst.op_def.is_empty():
		inst.op_auto = float(opts.get("auto_size", -1.0))
		inst.apply_opacity()
	return inst


## _op_key, onthouden (D1): zonder script altijd dezelfde omzetting; met script per waarde van particle_opacity() (de enige
## invoer van _op_key naast de sleutel), dus zelfde uitkomst als elke keer opnieuw rekenen.
static func _op_key_m(p: String) -> String:
	var m: Variant = _opk_memo.get(p)
	if m == null:
		if _op_rel_of(p).is_empty():
			_opk_memo[p] = p
			return p
		m = [-2.0, ""]
		_opk_memo[p] = m
	elif m is String:
		return m
	var op := particle_opacity()
	if float(m[0]) != op:
		m[0] = op
		m[1] = _op_key(p)
	return m[1]


## Door UnityFxInstance.release(): terug in de pool.
static func _return(inst: INSTANCE_SCRIPT, path: String) -> void:
	_cap_drop(inst)
	var av: Variant = _active.get(path)
	if av != null:
		(av as Array).erase(inst)
	if inst.in_pool:                           # D1: vlag in plaats van pool.has (zelfde: alleen _take en dit zetten hem)
		return
	var pv: Variant = _pools.get(path)
	if pv == null:
		_pools[path] = [inst]
		inst.in_pool = true
		return
	var pool: Array = pv
	if pool.size() >= MAX_POOL:
		inst.queue_free()
		return
	pool.append(inst)
	inst.in_pool = true


static func _load_index() -> void:
	if not _index.is_empty():
		return
	var f := FX_DIR + "_index.json"
	var d: Variant = Data.json_copy(f)
	if d is Dictionary:
		_index = d


# ------------------------------------------------------------------------------------------------ omzetten
## path = res://-pad van de JSON, eventueel met "|Naam" (alleen die kind-node, als eigen effect) of "|-Naam" (zonder
## die kind-node), voor prefabs waarvan de code een deel apart afspeelt (PoisonFlask: de ontploffing).
static var _json_cache: Dictionary = {}


## Effects > Particle Opacity (cfVisualsSettings.particle_opacity, standaard 1,0) [B] ParticleOpacity (72 scripts,
## data/_components/ParticleOpacity; de lijsten als node-ids in assets/mb/fx/_opacity.json, mb_fx_export.py --opacity).
## Een prefab kan meer scripts hebben, elk met eigen lijsten, curve en auto-opacity: RocketProjectile en Rocket2 (wortel:
## het model, OutCirc; GlowParticles en SmokeParticles: hun eigen systeem, Custom), PoisonGlovesFx (ook LightningGloveFx
## (1)), Player.json (HolyBookFx en PoisonFx). Hier per script een groep (_op_map); elke groep krijgt zijn eigen waarde.
## Refresh [B]: opacity = GetAutoOpacity() x particle_opacity, dan de curve (Linear; "OutCirc" roept in de code
## Easing.OutCubic aan [B]; Custom = eigen AnimationCurve). Alleen de systemen, sporen, lijnen en MeshRenderers uit de
## lijsten (3 prefabs hebben er minder dan het prefab: PoisonFlask niet de fles, BlackHole en HomingOrb een systeem minder).
##  - opacity <= 0 (isHidden): emissie uit, Stop(true, StopEmittingAndClear) [B] ParticleOpacity.c:494 (true = met de
##    kinderen: ook een systeem ónder een genoemd systeem stopt en is leeg, BlackHole/SparkTrail, HomingOrb/OrbFireSfx,
##    HolyBookFx/IceRing; de code van die prefabs speelt ze niet opnieuw), trails, lijnen en MeshRenderers uit. Hier: bij
##    een nieuwe instantie een eigen omzetting zonder die delen ("^0", geen GPU-werk); klank en logica blijven, spawn()
##    geeft gewoon een (lege) instantie. AegisAttack en LaserBeam hebben geen script: die blijven ook in het origineel.
##  - opacity > 0: startkleur = (kleur, default x opacity) via MinMaxGradient.color, dus alleen de vaste kleur (of de
##    tweede bij "twee kleuren"), niet een verloop [B]; trails en lijnen begin- en eind-alfa x opacity. Hier per
##    instantie een materiaal-variant (stappen van OPACITY_STEP), op dezelfde omzetting.
##  - wanneer: OnEnable en EffectPlayer.Played (hier _take); de 5 prefabs met subscribeToOpacityChange (AuraAttack,
##    DragonsBreath, IceRing, Poof, ShotgunMuzzle) ook meteen bij een andere schuifstand, met Stop + Play van hun systemen
##    (_opacity_changed). Afkoeling 1 s (readyAtTime) niet nagebouwd [A].
##  - Auto Opacity (10 prefabs, useProjectileAutoOpacity): aanvalsgrootte (opts "auto_size") >= autoMinSize:
##    1 + (minOpacity - 1) x clamp01((grootte - min) / (max - min)); bij Particles Auto Opacity uit: 1.
static func particle_opacity() -> float:
	if Settings == null:
		return 1.0
	if _op_slider >= 0.0:
		return _op_slider
	var v := clampf(float(Settings.get_value("particle_opacity")), 0.0, 1.0)
	# alleen onthouden als de keeper luistert: anders (warm() in het menu of bij het laden, vóór de eerste spawn) zou een
	# andere schuifstand in het hoofdmenu de warmup de verkeerde omzetting laten bouwen (koud bij de eerste spawn)
	if _keeper != null and is_instance_valid(_keeper):
		_op_slider = v
	return v


static func _op_load() -> void:
	if _op_data == null:
		_op_data = Data.json_copy(OPACITY_FILE) if Data.file_exists(OPACITY_FILE) else {}


## Alle ParticleOpacity-scripts van een effect-JSON, in de volgorde van de boom (ouder voor kind), elk de gegevens uit
## _opacity.json (alleen lezen) plus "src"; [] = geen script. Gecachet per bestand.
static func _op_scripts(file: String) -> Array:
	var hit: Variant = _op_files.get(file)
	if hit != null:
		return hit
	var out: Array = []
	_op_load()
	var d: Variant = _json_cache.get(file)
	if d == null and Data.file_exists(file):
		d = Data.json_copy(file)
		_json_cache[file] = d
	if d is Dictionary and (d as Dictionary).has("root") and _op_data is Dictionary:
		var srcs: Array = []
		_op_sources(d["root"], srcs)
		for src in srcs:
			if (_op_data as Dictionary).has(src):
				var info: Dictionary = ((_op_data as Dictionary)[src] as Dictionary).duplicate()
				info["src"] = src
				out.append(info)
	_op_files[file] = out
	return out


static func _op_sources(n: Dictionary, out: Array) -> void:
	for sc in n.get("scripts", []):
		if sc is Dictionary and str(sc.get("class", "")).ends_with("ParticleOpacity"):
			out.append(str(sc.get("source", "")))
	for c in n.get("children", []):
		_op_sources(c, out)


## De scripts met delen in de (deel)boom van een sleutel ("bestand|Naam", "|-Naam", "~vmax", "*burst", zonder "^"):
## Player.json|LevelupEffect heeft er geen (HolyBookFx en PoisonFx zitten elders), dus geen eigen "^0". Gecachet.
static func _op_rel_of(p: String) -> Array:
	var hit: Variant = _op_rel.get(p)
	if hit != null:
		return hit
	var file := p
	for sep in ["*", "~"]:
		var at := file.find(sep)
		if at >= 0:
			file = file.substr(0, at)
	var only := ""
	var skip := ""
	var bar := file.find("|")
	if bar >= 0:
		var x := file.substr(bar + 1)
		file = file.substr(0, bar)
		if x.begins_with("-"):
			skip = x.substr(1)
		else:
			only = x
	var out: Array = []
	var scripts := _op_scripts(file)
	if not scripts.is_empty():
		var r: Dictionary = (_json_cache.get(file, {}) as Dictionary).get("root", {})
		if only != "":
			r = _find_node(r, only)
		var ids := {}
		if not r.is_empty():
			_op_ids(r, skip, ids)
		for info in scripts:
			var hit_ids := false
			for part in ["ps", "trail", "line"]:
				for row in info.get(part, []):
					if row is Array and not row.is_empty() and row[0] != null and ids.has(int(row[0])):
						hit_ids = true
			for g in info.get("mesh", []):
				if g != null and ids.has(int(g)):
					hit_ids = true
			if hit_ids:
				out.append(info)
	_op_rel[p] = out
	return out


static func _op_ids(n: Dictionary, skip: String, ids: Dictionary) -> void:
	ids[int(n.get("id", 0))] = true
	for c in n.get("children", []):
		if skip != "" and str(c.get("name", "")) == skip:
			continue
		_op_ids(c, skip, ids)


## Refresh: de opacity voor één script (info = een script van _op_scripts, of een groep van een omzetting) [B]:
## opacity_curve(opacity_input). auto_size < 0: geen aanvalsgrootte bekend (auto = 1).
static func opacity_value(info: Dictionary, auto_size := -1.0) -> float:
	return opacity_curve(info, opacity_input(info, auto_size))


## GetAutoOpacity() x particle_opacity [B] (voor de curve).
static func opacity_input(info: Dictionary, auto_size := -1.0) -> float:
	var op := particle_opacity()
	var au: Variant = info.get("auto")
	if au is Array and auto_size >= 0.0 and op > 0.0:
		var auto_on := _op_auto_on == 1
		if _op_auto_on < 0:
			auto_on = Settings == null or int(Settings.get_value("particle_auto_opacity")) != 0
			if _keeper != null and is_instance_valid(_keeper):       # zie particle_opacity()
				_op_auto_on = 1 if auto_on else 0
		var mn := float(au[0])
		if auto_on and auto_size >= mn:
			var f := clampf((auto_size - mn) / maxf(float(au[1]) - mn, 0.0001), 0.0, 1.0)
			op *= (float(au[2]) - 1.0) * f + 1.0
	return op


## De curve van het script [B]: Linear, "OutCirc" (de code roept Easing.OutCubic aan), Custom (101 punten).
static func opacity_curve(info: Dictionary, op: float) -> float:
	match int(info.get("curve", 0)):
		1:
			op = pow(op - 1.0, 3.0) + 1.0                     # Easing.OutCubic [B] (de enum heet OutCirc)
		2:
			var k: Array = info.get("custom", [])
			if k.size() >= 2:
				var x := clampf(op, 0.0, 1.0) * float(k.size() - 1)
				var i := mini(int(x), k.size() - 2)
				op = lerpf(float(k[i]), float(k[i + 1]), x - float(i))
	return op


## De sleutel van de omzetting: "^0" erbij als een script zonder live bijwerken delen in deze (deel)boom heeft en zijn
## opacity nu <= 0 is: dan bestaan de verborgen delen niet eens (geen deeltjes, sporen of modellen; wel klank en logica).
## Alle curves geven 0 bij 0 en meer dan 0 daarboven [B] _opacity.json, dus "^0" = de schuif op 0.
static func _op_key(p: String) -> String:
	for info in _op_rel_of(p):
		if not bool(info.get("sub", false)) and opacity_value(info) <= 0.0:
			return p + "^0"
	return p


## Is dit prefab (een geïnstantieerd prefab van Behaviours.instance, met metadata "mb") bij de huidige opacity
## verborgen? Dan de MeshInstance3D's uit de meshRenderer-lijst verbergen (Dice, Mines: prefab_visual) [B]. Geeft het
## aantal verborgen meshes.
static func hide_opacity_meshes(n: Node, meshes: Array, auto_size := -1.0) -> int:
	if particle_opacity() > 0.0 or n == null:
		return 0
	var mb: Variant = n.get_meta("mb", {})
	var src := str((mb as Dictionary).get("ParticleOpacity", "")) if mb is Dictionary else ""
	if src == "":
		return 0
	_op_load()
	var info: Dictionary = (_op_data as Dictionary).get(src, {}) if _op_data is Dictionary else {}
	if info.is_empty() or opacity_value(info, auto_size) > 0.0:
		return 0
	var ids := {}
	for g in info.get("mesh", []):
		ids[int(g)] = true
	var hid := 0
	for m in meshes:
		var mi := m as Node3D
		if mi == null:
			continue
		var own: Node = mi if mi.has_meta("mb_source") else mi.get_parent()
		var srcid := str(own.get_meta("mb_source", "")) if own else ""
		if srcid.contains("#") and ids.has(int(srcid.get_slice("#", 1))):
			mi.visible = false
			hid += 1
	return hid


## Settings.setting_changed("particle_opacity"): de actieve instanties met een abonnee-script (5 prefabs) meteen
## bijwerken, alleen die scripts, met Stop + Play van hun systemen [B] ParticleOpacity.Update (queueRefreshForce).
## FX1 E1: geparkeerde instanties staan niet in _live; die komen daarna uit _active (opacity_replay wekt ze).
static func _opacity_changed() -> void:
	for it in _live:
		if not is_instance_valid(it):
			continue
		var inst: INSTANCE_SCRIPT = it
		if not inst.active or not bool((inst.op_def as Dictionary).get("sub", false)):
			continue
		inst.apply_opacity(true)
		inst.opacity_replay()
	if not _park_was:
		return
	var parked: Array = []
	for p in _active:
		for it in _active[p]:
			if is_instance_valid(it):
				var pi: INSTANCE_SCRIPT = it
				if pi.active and pi.parked != 0 and bool((pi.op_def as Dictionary).get("sub", false)):
					parked.append(pi)
	for pi in parked:
		pi.apply_opacity(true)
		pi.opacity_replay()


## De scripts (_op_scripts) als groepen op de node-indexen van een omzetting (def["op"]): per groep "ps"/"trail"/
## "line"/"mesh" (index -> standaard-alfa's), "kids" (systemen onder een genoemd systeem die zelf niet genoemd zijn:
## Stop met kinderen), curve, custom, sub, auto. Daarnaast de vereniging van ps/trail/line/mesh en "sub" (een abonnee).
## hidden ("^0"): de delen van de scripts zonder live bijwerken eruit; alleen de abonnee-groepen blijven over.
static func _op_map(def: Dictionary, scripts: Array, hidden: bool) -> void:
	var by_id := {}
	var nodes: Array = def["nodes"]
	var kids: Array = []
	kids.resize(nodes.size())
	for i in nodes.size():
		by_id[int(nodes[i].get("id", 0))] = i
		kids[i] = []
		var par := int(nodes[i]["parent"])
		if par >= 0:
			(kids[par] as Array).append(i)
	var groups: Array = []
	var named_ps := {}
	for info in scripts:
		var g := {"ps": {}, "trail": {}, "line": {}, "mesh": {}, "kids": {}, "curve": int(info.get("curve", 0)),
			"custom": info.get("custom", []), "sub": bool(info.get("sub", false))}
		if info.get("auto") is Array:
			g["auto"] = info["auto"]
		for part in ["ps", "trail", "line"]:
			for row in info.get(part, []):
				if row is Array and not row.is_empty() and row[0] != null and by_id.has(int(row[0])):
					var dflt: Array = []
					for k in range(1, row.size()):
						dflt.append(-1.0 if row[k] == null else float(row[k]))
					g[part][by_id[int(row[0])]] = dflt
		for m in info.get("mesh", []):
			if m != null and by_id.has(int(m)):
				g["mesh"][by_id[int(m)]] = true
		var empty := true
		for part in ["ps", "trail", "line", "mesh"]:
			if not (g[part] as Dictionary).is_empty():
				empty = false
		if empty:
			continue
		groups.append(g)
		named_ps.merge(g["ps"])
	# Stop(true, StopEmittingAndClear) [B]: ook de systemen onder een genoemd systeem (en hun lint)
	for g in groups:
		for ni in g["ps"]:
			_op_kids(nodes, kids, int(ni), named_ps, g["kids"])
	if hidden:
		var keep: Array = []
		for g in groups:
			if bool(g["sub"]):
				keep.append(g)
				continue
			for part in ["ps", "kids"]:
				for ni in g[part]:
					nodes[ni]["units"] = []
					nodes[ni]["ribbon"] = null
			for ni in g["trail"]:
				nodes[ni]["trail"] = null
			for ni in g["line"]:
				nodes[ni]["line"] = null
			for ni in g["mesh"]:
				nodes[ni]["mesh"] = null
		groups = keep
	if groups.is_empty():
		def["op"] = {}
		return
	var op := {"groups": groups, "ps": {}, "trail": {}, "line": {}, "mesh": {}, "sub": false}
	for g in groups:
		for part in ["ps", "trail", "line", "mesh"]:
			(op[part] as Dictionary).merge(g[part], true)
		if bool(g["sub"]):
			op["sub"] = true
	def["op"] = op


static func _op_kids(nodes: Array, kids: Array, ni: int, named_ps: Dictionary, out: Dictionary) -> void:
	for c in kids[ni]:
		var nd: Dictionary = nodes[c]
		if not named_ps.has(c) and (not (nd["units"] as Array).is_empty() or nd.get("ribbon") != null):
			out[c] = true
		_op_kids(nodes, kids, int(c), named_ps, out)


static func _def(path: String) -> Dictionary:
	if _defs.has(path):
		return _defs[path]
	var file := path
	var only := ""
	var skip := ""
	var vmax := VMAX
	var op_hidden := false
	var no_ps := false
	var caret := file.find("^")
	if caret >= 0:
		op_hidden = file.substr(caret + 1) == "0"       # Particle Opacity 0: zonder de verborgen delen (_op_key)
		no_ps = file.substr(caret + 1) == "P"           # D2-proef (attach): zonder deeltjessystemen (_light_key)
		file = file.substr(0, caret)
	var burst_n := 0
	var star := file.find("*")
	if star >= 0:
		burst_n = int(file.substr(star + 1))
		file = file.substr(0, star)
	var tilde := file.find("~")
	if tilde >= 0:
		vmax = float(file.substr(tilde + 1))
		file = file.substr(0, tilde)
	var bar := file.find("|")
	if bar >= 0:
		var x := file.substr(bar + 1)
		file = file.substr(0, bar)
		if x.begins_with("-"):
			skip = x.substr(1)
		else:
			only = x
	var d: Variant = _json_cache.get(file)
	if d == null and Data.file_exists(file):
		d = Data.json_copy(file)
		_json_cache[file] = d
	var def := {}
	if d is Dictionary:
		var r: Dictionary = d["root"]
		if only != "":
			r = _find_node(r, only)
		if not r.is_empty():
			def = {"path": path, "name": r.get("name", ""), "nodes": [], "end": 0.0, "looping": false, "vmax": vmax,
				"burst_n": burst_n, "op": {}}
			if no_ps:
				def["no_ps"] = true
			_def_node(def, r, -1, true, skip)
			# Particle Opacity: de lijsten van alle scripts op de nodes van deze omzetting (ook als alleen een kind gespeeld
			# wordt: het script zit op de wortel van het prefab en stuurt zijn eigen componenten aan)
			var scripts := _op_scripts(file)
			if not scripts.is_empty():
				_op_map(def, scripts, op_hidden)
	_defs[path] = def
	return def


static func _find_node(n: Dictionary, name: String) -> Dictionary:
	if str(n.get("name", "")) == name:
		return n
	for c in n.get("children", []):
		var f := _find_node(c, name)
		if not f.is_empty():
			return f
	return {}


static func _xform(n: Dictionary, is_root: bool) -> Transform3D:
	var s: Array = n.get("scale", [1, 1, 1])
	var basis := Basis.from_scale(Vector3(s[0], s[1], s[2]))
	if is_root:
		return Transform3D(basis, Vector3.ZERO)          # plek en draaiing komen van de aanroeper
	var q: Array = n.get("rot", [0, 0, 0, 1])
	var p: Array = n.get("pos", [0, 0, 0])
	return Transform3D(Basis(Quaternion(q[0], q[1], q[2], q[3]).normalized()) * basis, Vector3(p[0], p[1], p[2]))


static func _def_node(def: Dictionary, n: Dictionary, parent: int, is_root: bool, skip := "", parent_scale := Vector3.ONE) -> void:
	var xf := _xform(n, is_root)
	var sc: Array = n.get("scale", [1, 1, 1])
	var own := Vector3(sc[0], sc[1], sc[2])
	if n.has("ps") and int(n["ps"].get("scaling", 0)) == 1 and not is_root:
		# Scaling Mode "Local" [B]: alleen de eigen schaal telt, niet die van de ouders -> de ouderschaal wegdelen [A]
		# (een schaal die de code later op de root zet, telt hier wel mee)
		var q: Array = n.get("rot", [0, 0, 0, 1])
		var corr := Vector3(own.x / maxf(parent_scale.x, 1e-4), own.y / maxf(parent_scale.y, 1e-4), own.z / maxf(parent_scale.z, 1e-4))
		xf = Transform3D(Basis(Quaternion(q[0], q[1], q[2], q[3]).normalized()) * Basis.from_scale(corr), xf.origin)
		own = corr
	var nd := {"name": str(n.get("name", "")), "parent": parent, "xform": xf,
		"active": bool(n.get("active", true)) or is_root, "units": [], "mesh": null, "trail": null, "line": null,
		"ribbon": null, "id": int(n.get("id", 0))}
	var idx: int = def["nodes"].size()
	def["nodes"].append(nd)
	# ook uitgeschakelde nodes bouwen: de code van het spel zet ze aan (SetActive) [B] LaserBeamAttack, AegisAttack
	if true:
		if n.has("ps") and not def.has("no_ps"):            # "^P" (D2): geen deeltjes en geen lint
			_def_ps(def, nd, n["ps"], n.get("renderer", {}))
		if n.get("mesh") != null and n.has("mesh_renderer") and bool(n["mesh_renderer"].get("enabled", true)):
			var mats: Array = n["mesh_renderer"].get("materials", [])
			var mesh := _mesh(str(n["mesh"]))
			if mesh != null and not mats.is_empty() and mats[0] != null:
				nd["mesh"] = {"mesh": mesh, "material": _mesh_material(mats[0])}
		if n.has("trail") and bool(n["trail"].get("enabled", true)):
			var tr: Dictionary = n["trail"]
			var tm: Array = tr.get("materials", [])
			nd["trail"] = {"params": tr, "material": _draw_material(tm[0] if not tm.is_empty() else null, {"color_space": tr.get("color_space", true)}, 6, {})}
		if n.has("line") and bool(n["line"].get("enabled", true)):
			var ln: Dictionary = n["line"]
			var lm: Array = ln.get("materials", [])
			nd["line"] = {"params": ln, "material": _draw_material(lm[0] if not lm.is_empty() else null, {"color_space": ln.get("color_space", true)}, 6, {})}
	for c in n.get("children", []):
		if skip != "" and str(c.get("name", "")) == skip:
			continue
		_def_node(def, c, idx, false, skip, parent_scale * own)


# ---------------------------------------------------------------- MinMaxCurve / gradiënt naar uniforms
class Rows:
	var curves := PackedFloat32Array()
	var n_curves := 0
	var grads := PackedFloat32Array()
	var n_grads := 0

	func curve(samples: Array) -> int:
		for v in samples:
			curves.append(float(v))
		n_curves += 1
		return n_curves - 1

	func grad(samples: Array) -> int:
		for c in samples:
			grads.append(float(c[0]))
			grads.append(float(c[1]))
			grads.append(float(c[2]))
			grads.append(float(c[3]))
		n_grads += 1
		return n_grads - 1


## Een compacte MinMaxCurve (getal, [a, b], {"k"}, {"k0", "k"}) naar (modus, a, b, rij).
static func _slot(rows: Rows, v: Variant, mult := 1.0) -> Vector4:
	if v is float or v is int:
		return Vector4(0, float(v) * mult, float(v) * mult, 0)
	if v is Array and v.size() >= 2:
		return Vector4(1, float(v[0]) * mult, float(v[1]) * mult, 0)
	if v is Dictionary:
		if v.has("k0"):
			var r0 := rows.curve(_mul(v["k0"], mult))
			rows.curve(_mul(v["k"], mult))
			return Vector4(3, 0, 0, r0)
		if v.has("k"):
			return Vector4(2, 0, 0, rows.curve(_mul(v["k"], mult)))
	return Vector4(0, 0, 0, 0)


static func _mul(a: Array, m: float) -> Array:
	if m == 1.0:
		return a
	var o := []
	for x in a:
		o.append(float(x) * m)
	return o


## Grootste waarde van een MinMaxCurve (voor amount en levensduur).
static func _max(v: Variant) -> float:
	if v is float or v is int:
		return float(v)
	if v is Array and v.size() >= 2:
		return maxf(float(v[0]), float(v[1]))
	if v is Dictionary:
		var m := -INF
		for key in ["k", "k0"]:
			if v.has(key):
				for x in v[key]:
					m = maxf(m, float(x))
		return m if m > -INF else 0.0
	return 0.0


## Gemiddelde (voor een stroom als curve) [A].
static func _mean(v: Variant) -> float:
	if v is float or v is int:
		return float(v)
	if v is Array and v.size() >= 2:
		return (float(v[0]) + float(v[1])) * 0.5
	if v is Dictionary and v.has("k"):
		var s := 0.0
		for x in v["k"]:
			s += float(x)
		var m: float = s / maxf(1.0, float(v["k"].size()))
		if v.has("k0"):
			var s0 := 0.0
			for x in v["k0"]:
				s0 += float(x)
			m = (m + s0 / maxf(1.0, float(v["k0"].size()))) * 0.5
		return m
	return 0.0


static func _gradient(rows: Rows, g: Dictionary, consts: Array, ci: int) -> Vector2:
	if g.has("g0"):
		var r := rows.grad(g["g0"])
		rows.grad(g["g"])
		return Vector2(3, r)
	if g.has("g"):
		return Vector2(4 if g.has("rnd") else 2, rows.grad(g["g"]))
	if g.has("c0"):
		consts[ci] = _col(g["c0"])
		consts[ci + 1] = _col(g["c"])
		return Vector2(1, ci)
	consts[ci] = _col(g.get("c", [1, 1, 1, 1]))
	return Vector2(0, ci)


static func _col(c: Array) -> Vector4:
	return Vector4(c[0], c[1], c[2], c[3])


static func _rows_textures(rows: Rows) -> Array:
	var out := []
	if rows.n_curves == 0:
		rows.curve([0.0])
		rows.curves.resize(N)
	var ci := Image.create_from_data(N, rows.n_curves, false, Image.FORMAT_RF, rows.curves.to_byte_array())
	out.append(ImageTexture.create_from_image(ci))
	if rows.n_grads == 0:
		var white := []
		for i in N:
			white.append([1, 1, 1, 1])
		rows.grad(white)
	var gi := Image.create_from_data(N, rows.n_grads, false, Image.FORMAT_RGBAF, rows.grads.to_byte_array())
	out.append(ImageTexture.create_from_image(gi))
	return out


# ---------------------------------------------------------------- één ParticleSystem
static func _def_ps(def: Dictionary, nd: Dictionary, ps: Dictionary, r: Dictionary) -> void:
	var mode := int(r.get("mode", 0))
	var draw := bool(r.get("enabled", true)) and mode != 5 and not r.is_empty()
	var trails: Dictionary = ps.get("trails", {})
	var trail_mat_info: Variant = null
	if not trails.is_empty():
		var ms: Array = r.get("materials", [])
		trail_mat_info = ms[1] if ms.size() > 1 else null
	if not draw and trails.is_empty():
		return
	# Trails-module [A]: Ribbon -> één CPU-lint (UnityTrail RIBBON) en geen deeltjes; PerParticle zonder renderer ->
	# de deeltjes als stretched billboard met de trail-materiaal en lengte = snelheid × trail-leven (een streep achter
	# het deeltje); PerParticle met renderer: alleen de deeltjes.
	var streak := false
	if not trails.is_empty():
		if int(trails.get("mode", 0)) == 1:
			nd["ribbon"] = {"ps": ps, "params": trails, "material": _draw_material(trail_mat_info, {"color_space": r.get("color_space", true)}, 6, {})}
			if not draw:
				return
		elif not draw:
			streak = true
			draw = true
	var sim := maxf(float(ps.get("sim_speed", 1.0)), 0.0001)
	var dur := maxf(float(ps.get("duration", 1.0)), 0.0001)
	var looping := bool(ps.get("looping", true))
	var life_max := maxf(_max(ps.get("lifetime", 1.0)), 0.0001)
	var delay: Variant = ps.get("start_delay", 0.0)
	var em: Dictionary = ps.get("emission", {})
	var rate_t := _mean(em.get("rate", 0.0))
	var rate_d := _mean(em.get("rate_distance", 0.0))
	var align := int(r.get("alignment", 0))
	var draw_mode := 0
	var local_align := false
	match mode:
		1: draw_mode = 1
		2: draw_mode = 2
		3: draw_mode = 3
		4:
			draw_mode = 4
			local_align = true
		_:
			if align == 1 or align == 2:
				draw_mode = 4
				local_align = true
			elif align == 3:
				draw_mode = 5
	var mesh: Mesh = _quad_mesh()
	if mode == 4:
		var ms2: Array = r.get("meshes", [])
		mesh = _mesh(str(ms2[0])) if not ms2.is_empty() else null
		if mesh == null:
			mesh = _unity_quad()
	elif draw_mode == 4:
		mesh = _unity_quad()
	var mats: Array = r.get("materials", [])
	var dmat: Material = null
	if streak:
		draw_mode = 1
		local_align = false
		mesh = _quad_mesh()
		var rs := r.duplicate()
		rs["length_scale"] = 0.0
		rs["velocity_scale"] = UnityFx._max(trails.get("lifetime", 0.1))
		rs["max_size"] = 0.0
		dmat = _draw_material(trail_mat_info, rs, 1, {})
		var w: Variant = trails.get("width", 1.0)
		dmat.set_shader_parameter("stretch", Vector4(1.0, float(w["k"][0]) if w is Dictionary else _max(w), 0, 0))
	elif draw:
		dmat = _draw_material(mats[0] if not mats.is_empty() else null, r, draw_mode, ps)
	if def.get("looping", false) == false and looping:
		def["looping"] = true
	var base := {"sim": sim, "dur": dur, "looping": looping, "life": life_max, "delay": delay,
		"pa": bool(ps.get("play_on_awake", true)),
		"local": int(ps.get("sim_space", 0)) == 0, "prewarm": bool(ps.get("prewarm", false)) and looping,
		"draw_order": _draw_order(int(r.get("sort_mode", 0))), "sorting_offset": -float(r.get("sorting_fudge", 0.0)),
		"mesh": mesh, "dmat": dmat, "draw": draw}
	# visibility_aabb voor spawn() (UnityFxInstance.set_cull): bereik in lokale en in wereld-eenheden
	var reach := _cull_reach(ps, r, mesh, draw_mode)
	base["reach_a"] = reach.x
	base["reach_b"] = reach.y
	base["cull_ok"] = rate_d <= 0.0 and not ps.has("inherit_velocity") and not streak and trails.is_empty()
	# stroom
	if rate_t > 0.0 or rate_d > 0.0:
		var u := base.duplicate()
		u["kind"] = Unit.RATE
		var r_real_max := rate_t * sim + rate_d * float(def.get("vmax", VMAX))
		var r_sim := r_real_max / sim
		var cyc := maxf(life_max, 1.0 / maxf(r_sim, 0.0001))
		var amount := clampi(int(round(r_sim * cyc)), 1, int(ps.get("max_particles", 1000)))
		u["amount"] = amount
		u["cycle"] = cyc
		u["explosive"] = 0.0
		u["t0"] = 0.0
		u["t1"] = dur / sim if not looping else INF
		var emit := Vector4(-1.0, r_sim, dur, 1.0)
		var emit_d := Vector4.ZERO
		if rate_d > 0.0:
			emit_d = Vector4(rate_t * sim, rate_d, r_real_max, 1.0)
		u["pmat"] = _proc_material(ps, r, local_align, emit, emit_d)
		nd["units"].append(u)
		def["end"] = maxf(def["end"], (dur if not looping else 0.0) / sim + life_max / sim)
	var first_burst := true
	for b in em.get("bursts", []):
		var count := _max(b.get("count", 0))
		if first_burst and int(def.get("burst_n", 0)) > 0 and nd["parent"] < 0:
			count = float(def["burst_n"])     # opts "burst" (alleen het root-systeem); de BurstSpread-verdeling volgt via emit.w
		first_burst = false
		if count < 0.5 or float(b.get("probability", 1.0)) <= 0.0:
			continue
		var u2 := base.duplicate()
		var tb := float(b.get("time", 0.0))
		var cycles := clampi(int(b.get("cycles", 1)), 1, 8)
		var interval := maxf(float(b.get("interval", 0.01)), 0.0001)
		u2["amount"] = int(round(count))
		u2["explosive"] = 1.0
		u2["t0"] = tb / sim
		u2["cycles"] = cycles
		u2["interval"] = interval / sim
		if looping and life_max <= dur and cycles == 1:
			u2["kind"] = Unit.BURST_LOOP
			u2["cycle"] = dur
		elif looping:
			# een node per burst die nog leeft (leven / duur, + 1); RayMoving van de kist: leven 2,7, duur 0,4 -> 8 [B]
			u2["kind"] = Unit.BURST_PING
			u2["cycle"] = life_max
			u2["period"] = dur / sim
			u2["nodes"] = clampi(int(ceil(life_max / dur)) + 1, 2, 8) * cycles
		else:
			u2["kind"] = Unit.BURST_ONCE
			u2["cycle"] = life_max
			u2["nodes"] = cycles
		u2["pmat"] = _proc_material(ps, r, local_align, Vector4(clampf(tb / dur, 0.0, 1.0), 1.0, dur, round(count)), Vector4.ZERO)
		nd["units"].append(u2)
		var last := (tb + (cycles - 1) * interval) / sim
		def["end"] = maxf(def["end"], last + life_max / sim)
	var dl := _max(delay) / sim
	def["end"] = def["end"] + dl


## Grootste absolute waarde van een MinMaxCurve.
static func _absmax(v: Variant) -> float:
	return maxf(absf(_max(v)), absf(_max(_neg(v))))


## Hoe ver een deeltje van dit systeem van zijn uitstoter kan komen [A] (bovengrens, zie unity_particles.gdshader):
## x = in lokale eenheden van de node (vorm, beginsnelheid, snelheid over leven x speedModifier, radiaal, orbitaal
## middelpunt, grootte, bij een gestrekt deeltje ook snelheid x velocityScale); y = in wereld-eenheden (zwaartekracht,
## kracht, ruis: die schalen in Simulation Space World niet mee met de node). Local-simulatie: alles in x.
static func _cull_reach(ps: Dictionary, r: Dictionary, mesh: Mesh, draw_mode: int) -> Vector2:
	var life := maxf(_max(ps.get("lifetime", 1.0)), 0.0)
	var v0 := _absmax(ps.get("speed", 0.0))
	var vl := 0.0
	var rad := 0.0
	var off := 0.0
	var sm := 1.0
	if ps.has("velocity_over_lifetime"):
		var v: Dictionary = ps["velocity_over_lifetime"]
		vl = Vector3(_absmax(v["linear"][0]), _absmax(v["linear"][1]), _absmax(v["linear"][2])).length()
		off = Vector3(_absmax(v["offset"][0]), _absmax(v["offset"][1]), _absmax(v["offset"][2])).length()
		rad = _absmax(v.get("radial", 0.0))
		sm = _absmax(v.get("speed_modifier", 1.0))
	var vt := (v0 + vl + rad) * sm
	var shape := 0.0
	if ps.has("shape"):
		var sh: Dictionary = ps["shape"]
		var p: Array = sh.get("position", [0, 0, 0])
		var s: Array = sh.get("scale", [1, 1, 1])
		var smax := maxf(maxf(absf(float(s[0])), absf(float(s[1]))), absf(float(s[2])))
		shape = Vector3(p[0], p[1], p[2]).length() + smax * (absf(float(sh.get("radius", 1.0))) + absf(float(sh.get("length", 5.0))) + absf(float(sh.get("donut_radius", 0.2))))
	var size := _absmax(ps.get("size", 1.0))
	if ps.has("size3d"):
		size = maxf(maxf(_absmax(ps["size3d"][0]), _absmax(ps["size3d"][1])), _absmax(ps["size3d"][2]))
	if ps.has("size_over_lifetime"):
		var sl: Variant = ps["size_over_lifetime"]
		size *= maxf(maxf(_absmax(sl[0]), _absmax(sl[1])), _absmax(sl[2])) if sl is Array and sl.size() == 3 else _absmax(sl)
	if mesh != null:
		size *= maxf(1.0, mesh.get_aabb().get_longest_axis_size())
	if draw_mode == 1:
		size = size * maxf(1.0, absf(float(r.get("length_scale", 2.0)))) + vt * absf(float(r.get("velocity_scale", 0.0)))
	var a := shape + vt * life + 2.0 * off + size
	var g := 19.62 * _absmax(ps.get("gravity", 0.0))
	var f := 0.0
	if ps.has("force_over_lifetime"):
		var fo: Array = ps["force_over_lifetime"]["force"]
		f = Vector3(_absmax(fo[0]), _absmax(fo[1]), _absmax(fo[2])).length()
	var nz := 0.0
	if ps.has("noise"):
		var no: Dictionary = ps["noise"]
		var st: Variant = no.get("strength", 1.0)
		var stm := maxf(maxf(_absmax(st[0]), _absmax(st[1])), _absmax(st[2])) if st is Array and st.size() == 3 else _absmax(st)
		nz = stm * _absmax(no.get("position", 1.0)) * sqrt(3.0)
	var b := 0.5 * (g + f) * life * life + nz * life
	if int(ps.get("sim_space", 0)) == 0:
		return Vector2(a + b, 0.0)
	return Vector2(a, b)


static func _draw_order(sort_mode: int) -> int:
	match sort_mode:
		1, 4: return GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
		2: return GPUParticles3D.DRAW_ORDER_REVERSE_LIFETIME
		3: return GPUParticles3D.DRAW_ORDER_LIFETIME
	return GPUParticles3D.DRAW_ORDER_INDEX


static func _proc_material(ps: Dictionary, r: Dictionary, local_align: bool, emit: Vector4, emit_d: Vector4) -> ShaderMaterial:
	var rows := Rows.new()
	var slots: Array = []
	slots.resize(48)
	for i in 48:
		slots[i] = Vector4.ZERO
	slots[S_SPDMOD] = Vector4(0, 1, 1, 0)
	slots[S_NPOS] = Vector4(0, 1, 1, 0)
	for i in 3:
		slots[S_SOL + i] = Vector4(0, 1, 1, 0)
	var flags := 0
	slots[S_LIFE] = _slot(rows, ps.get("lifetime", 1.0))
	slots[S_SPEED] = _slot(rows, ps.get("speed", 0.0))
	if ps.has("size3d"):
		flags |= F_SIZE3D
		for i in 3:
			slots[S_SIZE + i] = _slot(rows, ps["size3d"][i])
	else:
		slots[S_SIZE] = _slot(rows, ps.get("size", 1.0))
	if ps.has("rotation3d"):
		flags |= F_ROT3D
		for i in 3:
			slots[S_ROT + i] = _slot(rows, ps["rotation3d"][i])
	else:
		slots[S_ROT + 2] = _slot(rows, ps.get("rotation", 0.0))
	slots[S_GRAV] = _slot(rows, ps.get("gravity", 0.0))
	if ps.has("size_over_lifetime"):
		flags |= F_SOL
		var s: Variant = ps["size_over_lifetime"]
		if s is Array and s.size() == 3:
			flags |= F_SOL3
			for i in 3:
				slots[S_SOL + i] = _slot(rows, s[i])
		else:
			slots[S_SOL] = _slot(rows, s)
	if ps.has("rotation_over_lifetime"):
		flags |= F_ROL
		var ro: Variant = ps["rotation_over_lifetime"]
		if ro is Array and ro.size() == 3:
			flags |= F_ROL3
			for i in 3:
				slots[S_ROL + i] = _slot(rows, ro[i])
		else:
			slots[S_ROL + 2] = _slot(rows, ro)
	if ps.has("velocity_over_lifetime"):
		var v: Dictionary = ps["velocity_over_lifetime"]
		flags |= F_VEL
		if v.get("world", false):
			flags |= F_VEL_WORLD
		for i in 3:
			slots[S_VEL + i] = _slot(rows, v["linear"][i])
			slots[S_ORB + i] = _slot(rows, v["orbital"][i])
			slots[S_OFF + i] = _slot(rows, v["offset"][i])
		for i in 3:
			if _max(v["orbital"][i]) != 0.0 or _max(_neg(v["orbital"][i])) != 0.0:
				flags |= F_ORBITAL
		slots[S_RAD] = _slot(rows, v.get("radial", 0.0))
		slots[S_SPDMOD] = _slot(rows, v.get("speed_modifier", 1.0))
	var limit_p := Vector4.ZERO
	if ps.has("limit_velocity"):
		var lv: Dictionary = ps["limit_velocity"]
		flags |= F_LIM
		if lv.get("separate", false):
			flags |= F_LIM_SEP
			for i in 3:
				slots[S_LIM + i] = _slot(rows, lv["limit"][i])
		else:
			slots[S_LIM] = _slot(rows, lv.get("limit", 0.0))
		if lv.get("world", false):
			flags |= F_LIM_WORLD
		slots[S_DRAG] = _slot(rows, lv.get("drag", 0.0))
		limit_p.x = float(lv.get("dampen", 0.0))
	if ps.has("force_over_lifetime"):
		var fo: Dictionary = ps["force_over_lifetime"]
		flags |= F_FORCE
		if fo.get("world", false):
			flags |= F_FORCE_WORLD
		for i in 3:
			slots[S_FORCE + i] = _slot(rows, fo["force"][i])
	if ps.has("inherit_velocity"):
		flags |= F_INH
		slots[S_INH] = _slot(rows, ps["inherit_velocity"].get("curve", 0.0))
	var noise_p := Vector4(1, 1, 0.5, 2)
	if ps.has("noise"):
		var no: Dictionary = ps["noise"]
		flags |= F_NOISE
		var st: Variant = no.get("strength", 1.0)
		if st is Array and st.size() == 3:
			flags |= F_NOISE3
			for i in 3:
				slots[S_NOISE + i] = _slot(rows, st[i])
		else:
			slots[S_NOISE] = _slot(rows, st)
		slots[S_NPOS] = _slot(rows, no.get("position", 1.0))
		slots[S_NSCROLL] = _slot(rows, no.get("scroll", 0.0))
		noise_p.x = float(no.get("frequency", 0.5))
	var consts: Array = [Vector4.ONE, Vector4.ONE, Vector4.ONE, Vector4.ONE]
	var cm := Vector4.ZERO
	var sc := _gradient(rows, ps.get("color", {"c": [1, 1, 1, 1]}), consts, 0)
	cm.x = sc.x
	cm.y = sc.y
	if ps.has("color_over_lifetime"):
		flags |= F_COL
		var co := _gradient(rows, ps["color_over_lifetime"], consts, 2)
		cm.z = co.x
		cm.w = co.y
	var sheet_p := Vector4(1, 1, 0, 0)
	var sheet_q := Vector4(1, 0, 30, 0)
	if ps.has("texture_sheet") and int(ps["texture_sheet"].get("mode", 0)) == 0:
		var ts: Dictionary = ps["texture_sheet"]
		flags |= F_SHEET
		sheet_p = Vector4(ts["tiles"][0], ts["tiles"][1], 1.0 if int(ts.get("type", 0)) == 1 else 0.0, ts.get("row", 0))
		if int(ts.get("type", 0)) == 1 and int(ts.get("row_mode", 0)) == 1:
			flags |= F_SHEET_RANDOM_ROW
		sheet_q = Vector4(ts.get("cycles", 1.0), ts.get("time_mode", 0), ts.get("fps", 30.0), 0)
		slots[S_FRAME] = _slot(rows, ts.get("frame", 0.0))
		slots[S_SFRAME] = _slot(rows, ts.get("start_frame", 0.0))
	if int(ps.get("sim_space", 0)) != 0:
		flags |= F_WORLD
	if int(ps.get("scaling", 0)) == 2:
		flags |= F_SHAPE_SCALE_ONLY
	if local_align:
		flags |= F_LOCAL_ALIGN
	var m := ShaderMaterial.new()
	m.shader = PROCESS_SHADER
	if ps.has("shape"):
		var sh: Dictionary = ps["shape"]
		flags |= F_SHAPE
		m.set_shader_parameter("shape_a", Vector4(sh.get("radius", 1.0), sh.get("radius_thickness", 1.0), deg_to_rad(float(sh.get("angle", 25.0))), deg_to_rad(float(sh.get("arc", 360.0)))))
		m.set_shader_parameter("shape_b", Vector4(sh.get("length", 5.0), sh.get("arc_mode", 0), sh.get("donut_radius", 0.2), sh.get("type", 0)))
		m.set_shader_parameter("shape_c", Vector4(sh.get("random_direction", 0.0), sh.get("spherical_direction", 0.0), sh.get("random_position", 0.0), 0))
		var q: Array = sh.get("rotation", [0, 0, 0, 1])
		var p: Array = sh.get("position", [0, 0, 0])
		var s: Array = sh.get("scale", [1, 1, 1])
		var bx := Basis(Quaternion(q[0], q[1], q[2], q[3]).normalized()) * Basis.from_scale(Vector3(s[0], s[1], s[2]))
		var t := Transform3D(bx, Vector3(p[0], p[1], p[2]))
		m.set_shader_parameter("shape_xform", Projection(t))
	var texs := _rows_textures(rows)
	m.set_shader_parameter("flags", flags)
	m.set_shader_parameter("mmc", PackedVector4Array(slots))
	m.set_shader_parameter("curves", texs[0])
	m.set_shader_parameter("curve_rows", float(rows.n_curves))
	m.set_shader_parameter("grads", texs[1])
	m.set_shader_parameter("grad_rows", float(rows.n_grads))
	m.set_shader_parameter("col_mode", cm)
	m.set_shader_parameter("col_const", PackedVector4Array(consts))
	m.set_shader_parameter("emit", emit)
	m.set_shader_parameter("emit_d", emit_d)
	m.set_shader_parameter("emit_vmax", maxf(emit_d.z / maxf(emit_d.y, 0.0001), VMAX) * 1.5 if emit_d.w > 0.5 else VMAX * 1.5)
	m.set_shader_parameter("limit_p", limit_p)
	m.set_shader_parameter("noise_p", noise_p)
	m.set_shader_parameter("sheet_p", sheet_p)
	m.set_shader_parameter("sheet_q", sheet_q)
	return m


static func _neg(v: Variant) -> Variant:
	if v is float or v is int:
		return -float(v)
	if v is Array:
		var o := []
		for x in v:
			o.append(-float(x))
		return o
	if v is Dictionary:
		var d := {}
		for k in v:
			d[k] = _mul(v[k], -1.0)
		return d
	return v


# ---------------------------------------------------------------- teken-materialen
## Blend uit de shader-pass (getal of de naam van een materiaal-eigenschap) [B].
static func _blend_value(x: Variant, floats: Dictionary, def: float) -> int:
	if x is float or x is int:
		return int(x)
	if x is String and floats.has(x):
		return int(floats[x])
	return int(def)


static func _shader_variant(kind: String, blend: String, filt: String, rep: String, extra := "") -> Shader:
	var key := "%s|%s|%s|%s|%s" % [kind, blend, filt, rep, extra]
	if _shaders.has(key):
		return _shaders[key]
	var fog_col := "vec3(0.0)" if blend.begins_with("blend_add") else "mb_fog_color.rgb"
	var code := "shader_type spatial;\n#define BLEND_MODE %s\n#define TEX_FILTER %s\n#define TEX_REPEAT %s\n#define %s\n#define FOG_COLOR %s\n%s#include \"%s\"\n" % [
		blend, filt, rep, kind, fog_col, extra, DRAW_INC]
	var sh := Shader.new()
	sh.code = code
	_shaders[key] = sh
	return sh


## Materiaal voor deeltjes, trails en lijnen. mat_info = het materiaal uit de JSON; r = renderer (of {}).
static func _draw_material(mat_info: Variant, r: Dictionary, draw_mode: int, ps: Dictionary) -> Material:
	var info: Dictionary = mat_info if mat_info is Dictionary else {}
	var shader_info: Dictionary = info.get("shader", {})
	var sname := str(shader_info.get("name", ""))
	var floats: Dictionary = info.get("floats", {})
	var colors: Dictionary = info.get("colors", {})
	var texs: Dictionary = info.get("textures", {})
	var kind := "KIND_UNLIT"
	var main_tex := "_MainTex"
	var tint_name := "_Color"
	var extra := ""
	if sname.contains("BasicGlow") or sname.contains("TextGlow"):
		kind = "KIND_GLOW"
		main_tex = "_TextureSample"
		tint_name = "_Tint"
	elif sname.contains("Disintegrate"):
		kind = "KIND_DISINTEGRATE"
		main_tex = "_TextureSample"
		tint_name = "_Tint"
	elif sname.contains("BeamDouble"):
		kind = "KIND_BEAM2"
		main_tex = "_TextureSample"
		tint_name = "_Tint"
	elif sname.contains("Retro Arsenal/Beam"):
		kind = "KIND_BEAM"
		main_tex = "_TextureSample"
		tint_name = "_Tint"
	elif sname.contains("Legacy Shaders/Particles"):
		tint_name = "_TintColor"
	# blend uit de eerste pass
	var passes: Array = shader_info.get("passes", [])
	var src := 5
	var dst := 10
	if not passes.is_empty():
		src = _blend_value(passes[0].get("src"), floats, 5)
		dst = _blend_value(passes[0].get("dst"), floats, 10)
	elif sname == "":
		src = 1
		dst = 10
	var blend := "blend_mix"
	if dst == 1:
		blend = "blend_add"
		if src == 1:
			extra += "#define ADD_ONE\n"
	elif src == 1 and dst == 10:
		blend = "blend_premul_alpha"
		if sname.begins_with("Sprites/") or sname == "":
			extra += "#define PREMUL\n"
	elif (src == 2 and dst == 0) or (src == 0 and dst == 3):
		blend = "blend_mul"
	var t: Dictionary = texs.get(main_tex, {})
	if t.is_empty() and not texs.is_empty():
		t = texs.values()[0]
	var filt := "filter_nearest_mipmap" if int(t.get("filter", 1)) == 0 else "filter_linear_mipmap"
	var rep := "repeat_disable" if int(t.get("wrap", 0)) == 1 else "repeat_enable"
	if kind == "KIND_BEAM" or kind == "KIND_BEAM2":
		rep = "repeat_enable"
	var m := ShaderMaterial.new()
	m.shader = _shader_variant(kind, blend, filt, rep, extra)
	var tp := str(t.get("path", "")) if t.get("path") != null else ""
	if tp != "" and ResourceLoader.exists(tp):
		m.set_shader_parameter("tex", load(tp))
	var ts: Array = t.get("scale", [1, 1])
	var to: Array = t.get("offset", [0, 0])
	m.set_shader_parameter("tex_st", Vector4(ts[0], ts[1], to[0], to[1]))
	var t2: Dictionary = texs.get("_Ramp", texs.get("_TextureSample2", {}))
	if not t2.is_empty() and t2.get("path") != null and ResourceLoader.exists(str(t2["path"])):
		m.set_shader_parameter("tex2", load(str(t2["path"])))
		var s2: Array = t2.get("scale", [1, 1])
		var o2: Array = t2.get("offset", [0, 0])
		m.set_shader_parameter("tex2_st", Vector4(s2[0], s2[1], o2[0], o2[1]))
	var tint: Array = colors.get(tint_name, [1, 1, 1, 1])
	m.set_shader_parameter("tint", Color(tint[0], tint[1], tint[2], tint[3]))
	m.set_shader_parameter("glow", float(floats.get("_ExtraGlow", 1.0)))
	if colors.has("_ScrollSpeed") or colors.has("_ScrollSpeed2"):
		var a: Array = colors.get("_ScrollSpeed", [0, 0, 0, 0])
		var b: Array = colors.get("_ScrollSpeed2", [0, 0, 0, 0])
		m.set_shader_parameter("scroll", Vector4(a[0], -float(a[1]), b[0], -float(b[1])))
	if sname.contains("Legacy Shaders/Particles/Alpha Blended") and not sname.contains("Premultiply"):
		m.set_shader_parameter("color_mult", 2.0)
	m.set_shader_parameter("draw_mode", draw_mode)
	var col_space := bool(r.get("color_space", true))
	m.set_shader_parameter("vertex_srgb", col_space)
	if r.has("mode"):
		var sheet := Vector4(1, 1, 0, 0)
		if ps.has("texture_sheet") and int(ps["texture_sheet"].get("mode", 0)) == 0:
			sheet = Vector4(ps["texture_sheet"]["tiles"][0], ps["texture_sheet"]["tiles"][1], 1, 0)
		m.set_shader_parameter("sheet", sheet)
		m.set_shader_parameter("rparams", Vector4(r.get("length_scale", 2.0), r.get("velocity_scale", 0.0), r.get("min_size", 0.0), r.get("max_size", 0.5)))
		var fl: Array = r.get("flip", [0, 0, 0])
		m.set_shader_parameter("flip", Vector4(fl[0], fl[1], 0, 0))
		var pv: Array = r.get("pivot", [0, 0, 0])
		m.set_shader_parameter("pivot", Vector3(pv[0], pv[1], pv[2]))
		m.render_priority = clampi(int(r.get("sorting_order", 0)), -128, 127)
	return m


## Materiaal voor een gewone mesh in een effect: MK Toon -> het omgezette toon-materiaal, anders een teken-materiaal.
static func _mesh_material(info: Dictionary) -> Material:
	var sname := str(info.get("shader", {}).get("name", ""))
	# meshes met een gewone materiaal-shader: het omgezette materiaal van mb_godot_export.py (MK Toon, Standard, en
	# Kaima ForceField -> shaders/mb_forcefield.gdshader); deeltjes-shaders: een eigen teken-materiaal
	if sname.begins_with("MK/Toon") or sname == "Standard" or sname.contains("ForceField"):
		var p := Data.asset("Material:x@" + str(info.get("source", "")))
		if p != "" and ResourceLoader.exists(p):
			var m: Material = load(p)
			# [A] m_ogre_axe_Projectile is MK Toon "transparent" met _AlbedoColor.a 0,1, maar de bijl staat in het
			# origineel dicht in beeld (RenderDoc fxrd_axe: alfa = tex.a × _AlbedoColor.a; de runtime-waarde moet dus 1
			# zijn, de code die hem zet is niet gevonden) -> projectiel-meshes in effecten ondoorzichtig
			if m is ShaderMaterial and str((m as ShaderMaterial).shader.resource_path).contains("transparent"):
				var ac: Variant = (m as ShaderMaterial).get_shader_parameter("albedo_color")
				if ac is Color and (ac as Color).a < 0.5:
					var m2 := (m as ShaderMaterial).duplicate() as ShaderMaterial
					var c := ac as Color
					c.a = 1.0
					m2.set_shader_parameter("albedo_color", c)
					return m2
			return m
	return _draw_material(info, {}, 6, {})


# ---------------------------------------------------------------- meshes
static func _quad_mesh() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2.ONE
	return _quad


## Unity's ingebouwde Quad (1 × 1, XY-vlak), gespiegeld in X zoals alle meshes; UV (0,0) linksonder in Unity.
static func _unity_quad() -> ArrayMesh:
	if _meshes.has("builtin:Quad"):
		return _meshes["builtin:Quad"]
	var am := ArrayMesh.new()
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(0.5, -0.5, 0), Vector3(-0.5, -0.5, 0), Vector3(-0.5, 0.5, 0), Vector3(0.5, 0.5, 0)])
	arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3(0, 0, -1), Vector3(0, 0, -1), Vector3(0, 0, -1), Vector3(0, 0, -1)])
	arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_meshes["builtin:Quad"] = am
	return am


static func _mesh(ref: String) -> Mesh:
	if ref == "" or ref == "<null>":
		return null
	if _meshes.has(ref):
		return _meshes[ref]
	var m: Mesh = null
	match ref:
		"builtin:Quad":
			m = _unity_quad()
		"builtin:Cube":
			var b := BoxMesh.new()
			b.size = Vector3.ONE
			m = b
		"builtin:Sphere":
			var s := SphereMesh.new()
			s.radius = 0.5
			s.height = 1.0
			m = s
		"builtin:Cylinder":
			var c := CylinderMesh.new()
			c.top_radius = 0.5
			c.bottom_radius = 0.5
			c.height = 2.0
			m = c
		"builtin:Plane":
			var p := PlaneMesh.new()
			p.size = Vector2(10, 10)
			m = p
		"builtin:Capsule":
			var cp := CapsuleMesh.new()
			cp.radius = 0.5
			cp.height = 2.0
			m = cp
		_:
			if ResourceLoader.exists(ref):
				m = load(ref)
	_meshes[ref] = m
	return m


# ---------------------------------------------------------------- instantie bouwen
static func _build(def: Dictionary) -> Node3D:
	var inst: Node3D = INSTANCE_SCRIPT.new()
	inst.name = "Fx_" + str(def.get("name", ""))
	inst.fx_path = def["path"]
	inst.end_time = float(def.get("end", 0.0))
	inst.looping = bool(def.get("looping", false))
	inst.set_op(def.get("op", {}))
	var nodes: Array = []
	var ni := -1
	for nd in def["nodes"]:
		ni += 1
		var n := Node3D.new()
		n.name = str(nd["name"]).validate_node_name()
		n.transform = nd["xform"]
		n.visible = nd["active"]
		var par: Node3D = inst if int(nd["parent"]) < 0 else nodes[int(nd["parent"])]
		par.add_child(n)
		nodes.append(n)
		inst.add_node(n, str(nd["name"]), int(nd["parent"]), bool(nd["active"]))
		for u in nd["units"]:
			var count := 1
			if u["kind"] == Unit.BURST_ONCE or u["kind"] == Unit.BURST_PING:
				count = int(u.get("nodes", 1))
			var group: Array = []
			for i in count:
				var gp := _particles(u)
				n.add_child(gp)
				group.append(gp)
			inst.add_unit(u, group, ni)
		if nd.get("ribbon") != null:
			var rb: Node3D = TRAIL_SCRIPT.new()
			rb.setup_ribbon(nd["ribbon"])
			n.add_child(rb)
			inst.add_trail(rb, ni)
		if nd["mesh"] != null:
			var mi := MeshInstance3D.new()
			mi.mesh = nd["mesh"]["mesh"]
			mi.material_override = nd["mesh"]["material"]
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			n.add_child(mi)
			inst.add_mesh(mi, ni)
		if nd["trail"] != null:
			var t2: Node3D = TRAIL_SCRIPT.new()
			t2.setup_trail(nd["trail"]["params"], nd["trail"]["material"])
			n.add_child(t2)
			inst.add_trail(t2, ni)
		if nd["line"] != null:
			var ln: Node3D = TRAIL_SCRIPT.new()
			ln.setup_line(nd["line"]["params"], nd["line"]["material"])
			n.add_child(ln)
			inst.add_trail(ln, ni)
	return inst


static func _particles(u: Dictionary) -> GPUParticles3D:
	var gp := GPUParticles3D.new()
	# vast zaad uit het eigen toeval (zie _rng): restart() trekt dan niets uit het gedeelde toeval; elke herstart krijgt
	# een nieuw zaad (UnityFxInstance._reseed), dus elk effect blijft anders
	gp.use_fixed_seed = true
	gp.seed = rng().randi()
	gp.amount = maxi(1, int(u["amount"]))
	# geen amount_ratio meer (LOW_END particle_ratio): unity_particles.gdshader leest AMOUNT_RATIO niet, dus het deed
	# niets [B] (grep) [M] (deeltjes-energie met en zonder low-end gelijk, 19-10)
	gp.lifetime = maxf(float(u["cycle"]), 0.001)
	gp.explosiveness = float(u["explosive"])
	gp.one_shot = u["kind"] == Unit.BURST_ONCE or u["kind"] == Unit.BURST_PING
	gp.local_coords = bool(u["local"])
	gp.speed_scale = float(u["sim"])
	gp.fixed_fps = 0
	gp.interpolate = false
	gp.fract_delta = true
	# prewarm: niet bij eenmalige burst-nodes (ONCE, PING): met preprocess = leven zijn die bij de start al leeg;
	# herhalende bursts met prewarm (PING): UnityFxInstance vuurt de eerdere bursts vooraf af
	gp.preprocess = float(u["life"]) if u.get("prewarm", false) and not gp.one_shot else 0.0
	gp.draw_order = int(u["draw_order"])
	gp.process_material = u["pmat"]
	gp.draw_pass_1 = u["mesh"]
	gp.material_override = u["dmat"]
	gp.visible = bool(u.get("draw", true))
	gp.sorting_offset = float(u["sorting_offset"])
	gp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gp.visibility_aabb = AABB(Vector3.ONE * -AABB_SIZE * 0.5, Vector3.ONE * AABB_SIZE)
	gp.emitting = false
	return gp
