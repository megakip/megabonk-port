class_name ProjectileBase
extends Node3D
## Basis van een wapen-projectiel (ProjectileBase.c, ProjectileBasic.c; doc 1 §4.3, doc 6 §5.1).
## Set: maxBounces = speler ProjectileBounces + wapen Bounces; eindtijd = nu + levensduur; snelheid per TICK;
## straal = prefab-straal × GetSize. FixedUpdate: MyFixedUpdate, StepMovement, daarna de time-out.
## StepMovement [B]: overlap-bol op vijanden (eerste die raakt telt), anders een veeg over de afstand van één tick;
## daarna positie += richting × snelheid (geen dt).
## HitEnemy [B]: niet dezelfde als de vorige; Pierce raakt elke vijand één keer; na maxBounces + 1 treffers klaar;
## Bounce met canBounce zoekt een nieuw doel (FindMovementDirection, index 1).
## Switch-test 5, stap A1 (24-10): dezelfde uitkomst met minder werk per tik (veeg zonder aanroepen per kandidaat, de richting
## één keer per tik, één hergebruikt straal-object, geen lege _process/my_fixed_update, pool_key pas bij gebruik). Toets:
## `-- --proj-check` rekent elke veeg ook op de oude manier en telt verschillen (moet 0 zijn).
## Switch-test 7, golf 3 (25-10, plan30): PE1 projectiel-pool (zie np_on), PE2 30 Hz (zie tq: alleen als MyTime.tick_k niet 1,0
## is; op 50 Hz bit-gelijk) en PE3 (bounces, duur, snelheid en grootte één keer per WeaponAttack, zie WeaponAttack.stats_fresh).

const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10)
const GROUND_MASK := (1 << 8) | (1 << 12)        # Ground + Object (whatIsProjectileObstruction 4352)
const QUALITY := preload("res://scripts/core/quality.gd")

# ---- PE1 (Switch-test 7, golf 3, plan30 ST-1): projectiel-pool, bit-gelijk. Een klaar projectiel gaat niet weg: het blijft
# verborgen en uit (visible false, PROCESS_MODE_DISABLED) onder de stage staan, met zijn UnityFx-effect er nog onder
# ('parkeren', UnityFxInstance.np_park). Het volgende schot met hetzelfde script en prefab (WeaponAttack.spawn_projectile) neemt
# het terug: np_reset() en move_child(-1) (dezelfde boomvolgorde als een nieuwe node), dan setup() zoals altijd, en
# attach_unity_fx start het geparkeerde effect opnieuw (UnityFx.np_reattach: zonder verhangen en zonder node_added). Bit-gelijk
# omdat de pool dezelfde boekhouding houdt als de UnityFx-pool (RandomSfx bewaart zijn keuze, meta pa_rand, op het effect): een
# stapel (LIFO) per sleutel én per omzetting van het effect (fx_path; Particle Opacity 0 heeft een eigen omzetting '^0', net als
# de pools van UnityFx), hoogstens UnityFx.MAX_POOL per stapel (daarboven gaat het effect weg, zoals UnityFx._return bij een volle
# pool), en een mislukte try_init gaat terug op de stapel. Alleen klassen met np_ok() (Arrow, Basic, Bone, Revolver, Exploding,
# Melee); AFSPRAAK: zo'n klasse zet in
# np_reset_cls ALLE eigen velden terug die setup/try_init niet zelf zetten, en ruimt in np_park_cls op wat later nog zou vuren
# (timers). Een nieuwe subklasse erft np_ok: met eigen velden np_reset_cls uitbreiden, of np_ok() -> false.
# Aan met Quality "proj_pool" (LOW_END true; pc false = zoals eerst); -- --proj-pool / --no-proj-pool gaan voor (tests). Geparkeerde
# projectielen staan nog in de boom: np_parked_n zegt hoeveel (PerfLog 'tel proj', census van de Bench).
# Herstel (review, 25-10): gaat de stage weg (tree_exiting: stagewissel, volgende run), dan gaan de effecten van de geparkeerde
# projectielen eerst terug in de UnityFx-pool, buiten de boom en in de volgorde waarin ze geparkeerd werden (_np_ps). Zonder pool
# lagen ze daar na fx.release(), en de volgende stage nam ze terug met hun RandomSfx-keuze (meta pa_rand, geen nieuwe worp).
# Eerst gingen ze met de stage weg: dan bouwde stage 2 nieuwe effecten, prefab_audio wierp opnieuw met de globale RNG, en het
# spel verliep vanaf stage 2 anders (gemeten met --bench-queue [wapens, wapens]). Ook bij het uitzetten (_np_flush).
static var _np_on := -1                 # -1 = (opnieuw) lezen, 0 uit, 1 aan
static var _np_arg := -2                # -- --proj-pool (1) / --no-proj-pool (-1) / geen (0); -2 = nog niet gelezen
static var _np_fx: Script = null        # unity_fx.gd met de FX-afspraak (np_reattach; UnityFxInstance.np_park), anders null
static var _np_api := -1                # -1 = nog niet bekeken, 0 = de afspraak ontbreekt (dan geen pool), 1 = aanwezig
static var _np_stage := 0               # instance-id van de stage waarvoor _np_free geldt
static var _np_free: Dictionary = {}    # sleutel (script-id|prefab) -> {fx_path -> Array van geparkeerde projectielen (stapel, LIFO)}
static var np_parked_n := 0             # zoveel projectielen staan er nu geparkeerd (in de boom, verborgen en uit)
static var np_n_new := 0                # tellers (meten): nieuw gebouwd met een pool-sleutel / uit de pool
static var np_n_reuse := 0
static var np_n_stolen := 0             # niet geparkeerd: het effect was overgenomen (UnityFx MAX_ACTIVE)
static var _np_ov := false              # de laatste lezing van np_on kwam uit een stand van het debug-menu (Quality.overrides)
static var _np_seq := 0                 # parkeer-volgnummer (zie _np_ps)
static var _np_hook := 0                # instance-id van de stage waarvan tree_exiting al naar _np_stage_exit leidt
var _np_ps := 0                         # volgnummer van het laatste parkeren: zo lagen de effecten zonder pool in UnityFx._pools
var _np_key := ""                       # pool-sleutel van dit projectiel ("" = doet niet mee); WeaponAttack zet hem
var _np_parked := false
var _np_reuse := false                  # komt uit de pool: attach_unity_fx start het geparkeerde effect opnieuw
# child_entered_tree van de stage (TrackStats telt zo de gelukte schoten, met één uitgestelde controle per MessageQueue-ronde): een
# hergebruikt projectiel meldt zich daar opnieuw, maar hoogstens één keer per ronde. Zonder pool zou een tweede schot in dezelfde
# ronde een nieuwe node zijn en het eerste (klaar) niet meer tellen; met de pool is het dezelfde node, dus één melding.
static var _np_round := 0
static var _np_round_q := false
var _np_seen := -1

# ---- PE2 (Switch-test 7, golf 3, plan30 T1/T3): MyTime.tick_k (50 / Hz; precies 1,0 op 50 Hz) en MyTime.n50 (de virtuele
# 50 Hz-tikken in deze echte tik; op 50 Hz altijd 1) van groep T, één keer per natuurkunde-tik gelezen (tq). Zolang my_time.gd
# ze niet heeft: 1,0 en 1. Bij tick_k 1,0 rekent alles zoals eerst (bit-gelijk).
static var _tq_frame := -1
static var _tq_k := 1.0
static var tq_n := 1

var weapon: WeaponBase = null
var attack: WeaponAttack = null
var index := 0
var settings: Dictionary = {}
var base_radius := 0.5
var radius := 0.5
var direction := Vector3.ZERO
var bounces := 0
var max_bounces := 0
var timed_out := false
var expiration := 0.0
var speed := 0.0
var last_hit := -1
var hit_enemies: Dictionary = {}
var finished := false
var visual: Node3D = null
var trail_fx: GPUParticles3D = null
var fx: Node3D = null                # effect van het prefab (UnityFx), volgt het projectiel
static var _done_fx_ready: Dictionary = {}   # FxUtility.weaponCooldowns (ProjectileExploding.fxCooldown 0,06 s)


var spawned := false                 # TryInit gelukt (WeaponAttack.SuccessfullySpawnedProjectile), ook als hij meteen raakt
var _born_step := -1                  # natuurkundestap waarin het projectiel gemaakt is (-1 = voorbij of buiten een stap)
var first_step_done := false         # na de eerste _physics_process

# De pool van het origineel: PoolManager heeft per wapen een ObjectPool; Get geeft het laatst teruggegeven object, en
# alleen als er geen vrij is een nieuw [B] ProjectileBase.FixedUpdate (Release), ObjectPool. De namaak maakt elk
# projectiel nieuw, maar houdt de plek bij: een nieuw object speelt zijn klanken bij het aanmaken (PoisonFlask).
static var _pool_stage := 0
static var _pool_free: Dictionary = {}     # wapen-id -> vrije plekken (stapel)
static var _pool_made: Dictionary = {}     # wapen-id -> aantal plekken
## "<stage>:<wapen>#<plek>" ("" zonder plek). A1: pas gemaakt als iemand hem leest (Banana, Whirlwind), niet per projectiel.
var pool_key: String:
	get:
		return "%d:%s#%d" % [_pk_sid, _pk_wid, _pk_slot] if _pk_slot >= 0 else ""
var pool_new := false                       # de pool maakte voor dit projectiel een nieuw object
var _pool_slot := -1
var _pk_sid := 0                            # de delen van pool_key (blijven staan na het vrijgeven, zoals eerst)
var _pk_wid := ""
var _pk_slot := -1

# ---- A1 (24-10): vaste kennis per klasse en per vijandenbeheer, één keer uitgezocht
## Per script (instance-id) de vlaggen: 1 = heeft werk per beeld (my_update of _process overschreven), 2 = my_fixed_update
## overschreven. get_script_method_list() geeft ook de functies van de basisklassen: staat een naam er één keer in, dan is
## het alleen de lege van ProjectileBase.
static var _cls_flags: Dictionary = {}
const CLS_FRAME := 1
const CLS_FIXED := 2
## R1 (Switch-test 6, Rust-kern versie 5): de stap mag in de kern (MbEnemyCore.proj_step) als de klasse de step_movement van
## ProjectileBase gebruikt en de kern weet welke vijand check_enemy uit de overlap zou nemen: CLS_RS_BASE = check_enemy en
## hit_enemy van ProjectileBase (niet het vorige doel, niet in hit_enemies); CLS_RS_ANY = de eerste (Exploding, Dice: zij
## overschrijven rs_overlap_any). Een klasse die check_enemy of hit_enemy vaker overschrijft dan rs_overlap_any, rekent in
## GDScript (zo kan een nieuwe subklasse niet per ongeluk de keuze van zijn ouder erven).
const CLS_RS_BASE := 4
const CLS_RS_ANY := 8
var _flags := CLS_FRAME | CLS_FIXED
var _rs_kind := -1                          # -1 = de stap in GDScript, 0 = CLS_RS_BASE, 1 = CLS_RS_ANY (zie proj.rs)
var _hit_ids := PackedInt32Array()          # dezelfde ids als hit_enemies (voor de kern; alleen hit_enemy vult ze)
## Veeg: de echte EnemyManager (de stand-in van de wapentest heeft geen per-slot-arrays) en zijn constanten.
static var _sw_em := 0                      # instance-id van de laatst bekeken vijandenbeheerder
static var _sw_fast := false                # die heeft max_radius() en de arrays life/gen/pos/radius
static var _sw_mask := 1023                 # EnemyManager.SLOT_MASK, SLOT_BITS en L_ALIVE (uit het script gelezen)
static var _sw_bits := 10
static var _sw_alive := 1
## Eén straal-object voor alle stralen (eerst elke tik een nieuw via PhysicsRayQueryParameters3D.create).
static var _ray_q: PhysicsRayQueryParameters3D = null
## -- --proj-check (eigen meetgereedschap): elke veeg ook op de oude manier (+3,0 m, aanroepen per kandidaat) en tellen.
static var _chk := -1                       # -1 = nog niet gelezen, 0 uit, 1 aan
static var chk_n := 0
static var chk_bad := 0
# Treffer-effect (A2): het prefab en de bron zoals WeaponAttack.projectile_hit ze kiest, eenmalig per projectiel
var _hit_ref := ""
var _hit_opts: Dictionary = {}
var _hit_capped := -1                       # -1 = nog niet bekeken, 0 = geen plafond (geen UnityFx-effect), 1 = per bron


func setup(w: WeaponBase, a: WeaponAttack, idx: int) -> void:
	weapon = w
	attack = a
	index = idx
	settings = a.runtime.projectile_settings if a and a.runtime else {}
	base_radius = float(settings.get("projectileRadius", default_radius()))
	bounces = 0
	# PE3 (c): stuiters, duur en snelheid van de aanval (één keer per WeaponAttack, opnieuw na een wissel van de stats: zelfde getallen)
	var ac: bool = a != null and a.weapon == w
	if ac:
		a.stats_fresh()
	max_bounces = a.st_bounces if ac else WeaponUtility.projectile_bounces(w)
	# expirationTime = MyTime.time + duur, in 32-bit float [B]; in 64-bit verliep een bijl soms een stap eerder (de
	# laatste klap viel weg) [M] geluid_wapen Ogre
	expiration = MyTime.f32(MyTime.time + MyTime.f32(a.st_duration if ac else WeaponUtility.duration(w)))
	speed = a.st_speed if ac else WeaponUtility.projectile_speed(w)
	radius = get_size() * base_radius
	_pool_get()
	_born_step = Engine.get_physics_frames() if Engine.is_in_physics_frame() else -1
	_flags = _class_flags()
	_rs_kind = 0 if _flags & CLS_RS_BASE else (1 if _flags & CLS_RS_ANY else -1)
	if try_init(idx):
		spawned = true
		if not attach_unity_fx():
			build_visual()
			# alleen een model (Dice, ...): de AudioSources van het prefab gaan toch aan (playOnAwake, RandomSfx,
			# AudioSpamFilter) [B]; eerder geen DiceThrow (het origineel 3 van de 7 worpen) [M] geluid_wapen Dicehead
			if use_unity_fx():
				PREFAB_AUDIO.on_play(prefab_ref(), self)
		check_spawn_collision()
		if _born_step >= 0 and not finished:
			born_step()
		# A1: geen werk per beeld (lege my_update, geen eigen _process: Arrow, Rocket, ...): _process uit
		if not (_flags & CLS_FRAME):
			set_process(false)
	else:
		finished = true
		_pool_release()
		if _np_reuse and _np_repark():          # PE1: uit de pool en try_init mislukt: terug in de pool
			return
		queue_free()


## A1: de vlaggen van deze klasse (CLS_FRAME, CLS_FIXED), één keer per script uitgezocht.
func _class_flags() -> int:
	var sc: Script = get_script()
	if sc == null:
		return CLS_FRAME | CLS_FIXED
	var key := sc.get_instance_id()
	var f: Variant = _cls_flags.get(key)
	if f != null:
		return int(f)
	var nu := 0
	var np := 0
	var nf := 0
	var ns := 0
	var nc := 0
	var nh := 0
	var na := 0
	for m in sc.get_script_method_list():
		match String(m.get("name", "")):
			"my_update": nu += 1
			"_process": np += 1
			"my_fixed_update": nf += 1
			"step_movement": ns += 1
			"check_enemy": nc += 1
			"hit_enemy": nh += 1
			"rs_overlap_any": na += 1
	var v := 0
	if nu != 1 or np != 1:
		v |= CLS_FRAME
	if nf != 1:
		v |= CLS_FIXED
	# R1: de stap in de kern (zie CLS_RS_BASE)
	if ns == 1:
		if nc == 1 and nh == 1:
			v |= CLS_RS_BASE
		elif na >= 2 and (nc - 1) + (nh - 1) <= na - 1 and rs_overlap_any():
			v |= CLS_RS_ANY
	_cls_flags[key] = v
	return v


func _pool_get() -> void:
	var sid := Run.stage.get_instance_id() if Run.stage and is_instance_valid(Run.stage) else 0
	if sid != _pool_stage:
		_pool_stage = sid
		_pool_free = {}
		_pool_made = {}
	var wid := String(weapon.id) if weapon else "?"
	var free: Array = _pool_free.get(wid, [])
	if free.is_empty():
		_pool_slot = int(_pool_made.get(wid, 0))
		_pool_made[wid] = _pool_slot + 1
		pool_new = true
	else:
		_pool_slot = int(free.pop_back())
	_pool_free[wid] = free
	_pk_sid = sid
	_pk_wid = wid
	_pk_slot = _pool_slot


func _pool_release() -> void:
	if _pool_slot < 0:
		return
	var wid := String(weapon.id) if weapon else "?"
	if _pool_free.has(wid):
		(_pool_free[wid] as Array).append(_pool_slot)
	_pool_slot = -1


func _exit_tree() -> void:
	_pool_release()


# ---------------------------------------------------------------- PE1: projectiel-pool (zie boven)
## Staat de pool aan? Quality "proj_pool" (pc false), -- --proj-pool / --no-proj-pool, en alleen met de FX-afspraak. Met een stand
## uit het debug-menu (Quality.overrides) elke keer opnieuw gelezen, anders één keer; uitgezet = de geparkeerde weg. Zijn de
## standen weer weg (Beeldstanden terugzetten: Quality.clear_overrides), dan één keer opnieuw (_np_ov): anders bleef de laatst
## gelezen stand hangen tot een herstart (herstel 25-10, zoals UnityFx._fx1).
static func np_on() -> bool:
	if (QUALITY.overrides as Dictionary).is_empty():
		if _np_on >= 0 and not _np_ov:
			return _np_on == 1
		_np_ov = false
	else:
		_np_ov = true
	if _np_arg == -2:
		var a := OS.get_cmdline_user_args()
		_np_arg = 1 if a.has("--proj-pool") else (-1 if a.has("--no-proj-pool") else 0)
	if _np_api < 0:
		_np_api = 1 if _np_api_ok() else 0
	var on: bool = _np_api == 1 and (_np_arg == 1 or (_np_arg == 0 and bool(QUALITY.value("proj_pool", false))))
	var was := _np_on
	_np_on = 1 if on else 0
	if was == 1 and not on:
		_np_flush()
	return on


## De FX-afspraak (groep FX): UnityFx.np_reattach(sleutel, instantie, opts) en UnityFxInstance.np_park(). Dynamisch aangeroepen,
## zodat dit bestand ook zonder die functies laadt (dan geen pool).
static func _np_api_ok() -> bool:
	var s: Script = load("res://scripts/fx/unity_fx.gd")
	if s == null or not s.has_method("np_reattach"):
		return false
	var i: Script = UnityFx.INSTANCE_SCRIPT
	var ok := false
	for m in i.get_script_method_list():
		if String(m.get("name", "")) == "np_park":
			ok = true
			break
	if ok:
		_np_fx = s
	return ok


## Een geparkeerd projectiel voor deze sleutel (of null), met een effect in de omzetting die UnityFx.attach nu voor het prefab ref
## zou nemen (_np_fx_path). De stage is de ouder; een andere stage = een lege pool.
static func np_take(key: String, ref: String, root: Node) -> ProjectileBase:
	var sid := root.get_instance_id()
	if sid != _np_stage:
		_np_stage = sid
		_np_free = {}
		np_parked_n = 0
		return null
	var kv: Variant = _np_free.get(key)
	if kv == null:
		return null
	var av: Variant = (kv as Dictionary).get(_np_fx_path(ref))
	if av == null:
		return null
	var arr: Array = av
	while not arr.is_empty():
		var c: Variant = arr.pop_back()
		np_parked_n -= 1
		if is_instance_valid(c):
			var p: ProjectileBase = c
			if p._np_parked and p.get_parent() == root:
				return p
	return null


## Voor WeaponAttack.spawn_projectile: true = dit projectiel stond in deze MessageQueue-ronde nog niet in child_entered_tree van
## de stage (zie _np_round); markeert het meteen.
func np_seen_mark() -> bool:
	if _np_seen == _np_round:
		return false
	_np_seen = _np_round
	if not _np_round_q:
		_np_round_q = true
		Callable(ProjectileBase, "_np_round_next").call_deferred()
	return true


static func _np_round_next() -> void:
	_np_round += 1
	_np_round_q = false


## Doet deze klasse mee? Alleen klassen waarvan np_reset_cls alle eigen velden terugzet (zie de afspraak boven).
func np_ok() -> bool:
	return false


## De eigen velden van de klasse terug naar de stand van een nieuw object (alleen wat setup/try_init niet zelf zetten).
func np_reset_cls() -> void:
	pass


## Bij het parkeren: wat de klasse nog had laten vuren (een timer) loskoppelen, zoals queue_free dat deed.
func np_park_cls() -> void:
	pass


## Terug naar de begintoestand van een nieuw object (de velden die setup/try_init niet zelf zetten); het effect blijft eraan.
func np_reset() -> void:
	_np_parked = false
	_np_reuse = true
	direction = Vector3.ZERO
	bounces = 0
	timed_out = false
	last_hit = -1
	hit_enemies = {}
	finished = false
	visual = null
	trail_fx = null
	spawned = false
	_born_step = -1
	first_step_done = false
	pool_new = false
	_pool_slot = -1
	_hit_ids = PackedInt32Array()
	_hit_ref = ""
	_hit_opts = {}
	_hit_capped = -1
	np_reset_cls()
	process_mode = Node.PROCESS_MODE_INHERIT
	visible = true
	set_process(true)
	set_physics_process(true)


## projectile_done: parkeren in plaats van vrijgeven (true), of niet (false: dan gaat het zoals eerst).
func _np_park() -> bool:
	if not np_ok() or trail_fx != null or not np_on():
		return false
	if not is_instance_valid(fx):
		return false                          # geen effect
	if fx.get_parent() != self:
		np_n_stolen += 1                      # een ander projectiel nam het over (UnityFx MAX_ACTIVE): zoals zonder pool
		return false
	var st: Variant = Run.stage
	if st == null or not is_instance_valid(st) or get_parent() != st:
		return false
	var sid := (st as Node).get_instance_id()
	if sid != _np_stage:
		_np_stage = sid
		_np_free = {}
		np_parked_n = 0
	var arr := _np_stack(String(fx.get("fx_path")))
	if arr.size() >= UnityFx.MAX_POOL:
		# zoals UnityFx._return bij een volle pool (MAX_POOL vrije per prefab): het effect weg, het projectiel daarna ook
		var f: Node3D = fx
		f.call("release", false)
		UnityFx._cap_drop(f)
		var av2: Variant = UnityFx._active.get(f.get("fx_path"))
		if av2 != null:
			(av2 as Array).erase(f)
		f.queue_free()
		fx = null
		visual = null
		return false
	_np_hook_stage(st)
	fx.call("np_park")
	_np_hide()
	_np_seq += 1
	_np_ps = _np_seq
	arr.append(self)
	np_parked_n += 1
	return true


func _np_hide() -> void:
	np_park_cls()
	visible = false
	process_mode = Node.PROCESS_MODE_DISABLED
	_np_parked = true


## De stapel voor deze sleutel en omzetting (gemaakt als hij er nog niet is).
func _np_stack(path: String) -> Array:
	var kv: Variant = _np_free.get(_np_key)
	var kd: Dictionary
	if kv == null:
		kd = {}
		_np_free[_np_key] = kd
	else:
		kd = kv
	var av: Variant = kd.get(path)
	if av != null:
		return av
	var arr: Array = []
	kd[path] = arr
	return arr


## Uit de pool, maar try_init mislukte: terug op zijn stapel (zonder pool bleef zijn effect in de UnityFx-pool liggen, op
## dezelfde plek: daarom houdt hij zijn volgnummer _np_ps).
func _np_repark() -> bool:
	_np_reuse = false
	if not is_instance_valid(fx) or fx.get_parent() != self or bool(fx.get("active")):
		return false
	var par := get_parent()
	if par == null or _np_stage != par.get_instance_id():
		return false
	_np_hook_stage(par)
	_np_hide()
	_np_stack(String(fx.get("fx_path"))).append(self)
	np_parked_n += 1
	return true


## De pool ging uit (debug-menu): de effecten terug in de UnityFx-pool (zie _np_drain), de geparkeerde projectielen weg.
static func _np_flush() -> void:
	_np_drain(true)


## Eén keer per stage (CONNECT_ONE_SHOT): gaat die stage weg, dan _np_stage_exit.
static func _np_hook_stage(st: Node) -> void:
	var sid := st.get_instance_id()
	if sid == _np_hook:
		return
	_np_hook = sid
	st.tree_exiting.connect(Callable(ProjectileBase, "_np_stage_exit"), CONNECT_ONE_SHOT)


## De stage gaat weg (tree_exiting; de projectielen eronder zijn dan al uit de boom): de effecten terug in de UnityFx-pool, de
## projectielen gaan met de stage weg.
static func _np_stage_exit() -> void:
	_np_hook = 0
	_np_stage = 0
	_np_drain(false)


## De effecten van de geparkeerde projectielen terug in de UnityFx-pool (buiten de boom, UnityFx._return), in de volgorde waarin
## ze geparkeerd werden (_np_ps, over alle stapels): zo lagen ze zonder pool na fx.release() in UnityFx._pools. Daarna is de pool
## leeg. free_proj: de projectielen ook weg. Niet als UnityFx al opgeruimd is (afsluiten: de keeper is weg, clear_all geweest):
## dan gaan de effecten met hun projectiel weg, anders bleven ze buiten de boom over (lek).
static func _np_drain(free_proj: bool) -> void:
	var all: Array = []
	for k in _np_free:
		var kd: Dictionary = _np_free[k]
		for path in kd:
			for c in kd[path]:
				if is_instance_valid(c) and (c as ProjectileBase)._np_parked:
					all.append(c)
	_np_free = {}
	np_parked_n = 0
	var to_pool := is_instance_valid(UnityFx._keeper)
	if to_pool and all.size() > 1:
		all.sort_custom(func(a: ProjectileBase, b: ProjectileBase) -> bool: return a._np_ps < b._np_ps)
	for c in all:
		var pr: ProjectileBase = c
		var f: Node3D = pr.fx
		if to_pool and is_instance_valid(f) and f.get_parent() == pr:
			pr.remove_child(f)
			pr.fx = null
			pr.visual = null
			UnityFx._return(f, String(f.get("fx_path")))
		if free_proj:
			pr.queue_free()


## De omzetting die UnityFx.attach nu voor dit prefab zou nemen (zoals _attach_fx en _take: kale omzetting of _op_key_m).
static func _np_fx_path(ref: String) -> String:
	var p := UnityFx._path_m(ref)
	if p == "":
		return ""
	return UnityFx._light_key(p) if UnityFx._attach_light() else UnityFx._op_key_m(p)


## PE2: tick_k van deze tik (en tq_n = n50), zie boven.
static func tq() -> float:
	var f := Engine.get_physics_frames()
	if f != _tq_frame:
		_tq_frame = f
		var k: Variant = MyTime.get("tick_k")
		_tq_k = float(k) if k != null else 1.0
		var n: Variant = MyTime.get("n50")
		tq_n = int(n) if n != null else 1
	return _tq_k


func default_radius() -> float:
	return 0.5


func get_size() -> float:
	return attack.get_size() if attack else 1.0


## A = WeaponUtility.GetAttackSizeMultiplier (zonder de projectileSizeMultiplier van het prefab). PE3 (c): van de aanval (zelfde getal).
func size_a() -> float:
	if attack and attack.weapon == weapon:
		return attack.size_a()
	return WeaponUtility.size_multiplier(weapon)


func weapon_range() -> float:
	return WeaponUtility.weapon_range(weapon)


func use_vision() -> bool:
	return bool(weapon.data.get("useVision", true))


func mode() -> String:
	return String(weapon.data.get("amplificationMode", "Bounce"))


func can_bounce() -> bool:
	return bool(weapon.data.get("canBounce", false))


# ---------------------------------------------------------------- over te schrijven
func try_init(_idx: int) -> bool:
	return false


func my_fixed_update() -> void:
	pass


func my_update(_dt: float) -> void:
	pass


func get_movement_direction() -> Vector3:
	return direction.normalized()


func find_movement_direction() -> void:
	var id := EnemyTargeting.get_enemy(global_position, weapon_range(), 1, use_vision())
	direction = (Combat.enemy_center(id) - global_position).normalized() if id >= 0 else Vector3.ZERO


func build_visual() -> void:
	pass


## Het projectiel-prefab van het origineel als effect (deeltjes, sporen, meshes) [B]: Unity zet de schaal van het
## projectiel op prefab-schaal × GetSize (WeaponAttack.SpawnProjectile); het effect volgt het projectiel.
## Geeft false als het prefab geen effect heeft (dan build_visual()).
func attach_unity_fx() -> bool:
	if not use_unity_fx():
		return false
	var ref := prefab_ref()
	if ref == "" or not UnityFx.has_fx(ref):
		return false
	if _np_reuse:
		# PE1: het effect van de vorige keer zit er nog aan (geparkeerd): opnieuw starten zonder verhangen. np_take koos al een
		# stapel met de omzetting die attach nu zou nemen; is die toch anders (vangnet), dan naar de UnityFx-pool en een gewone attach
		_np_reuse = false
		if is_instance_valid(fx) and fx.get_parent() == self:
			if String(fx.get("fx_path")) == _np_fx_path(ref):
				_np_fx.call("np_reattach", ref, fx, {"scale": get_size(), "auto_size": size_a() if weapon else -1.0})
				visual = fx
				return true
			var old: Node3D = fx
			remove_child(old)
			UnityFx._return(old, String(old.get("fx_path")))
		fx = null
	# auto_size: WeaponUtility.GetAttackSizeMultiplier voor Particle Auto Opacity (ParticleOpacity.GetAutoOpacity) [B]
	fx = UnityFx.attach(ref, self, {"scale": get_size(), "auto_size": size_a() if weapon else -1.0})
	if fx == null:
		return false
	visual = fx
	return true


func use_unity_fx() -> bool:
	return true


## R1 (zie CLS_RS_BASE): true = check_enemy van deze klasse neemt altijd de eerste vijand uit de overlap (de lijst heeft alleen
## levende) en kijkt niet naar last_hit of hit_enemies. Alleen overschrijven als dat precies zo is.
func rs_overlap_any() -> bool:
	return false


func prefab_ref() -> String:
	return attack.runtime.projectile_prefab if attack and attack.runtime else ""


func has_unity_fx() -> bool:
	return UnityFx.has_fx(prefab_ref())


## Dichtstbijzijnde punt op de vijand (als bol rond zijn midden met zijn straal) naar p.
## Collider.ClosestPoint (de capsule van de vijand) [B]; eerder een bol rond het midden: de treffer-vonk lag gemiddeld
## ~1 m naast die van het origineel (tornado op de grond ~1 m te hoog) [M] fx_wapen, fx_birdo.
static func closest_point(id: int, p: Vector3) -> Vector3:
	return Combat.enemy_closest_point(id, p)


## Zou het treffer-effect van dit wapen nu niets doen? (A2, 24-10.) Zelfde keuze als WeaponAttack.projectile_hit/spawn_hit:
## prefabHit van de aanval, anders defaultHitPrefab; heeft dat een UnityFx-effect, dan geldt het plafond per bron
## (UnityFx.HIT_POOL_MAX) en geeft spawn() null zolang UnityFx.pool_full(ref, hit_source) waar is: geen effect en geen
## klank [B]. Dan hoeft de aanroeper het raakpunt en projectile_hit niet uit te rekenen. Zonder effect (CombatFx.hit +
## klank, geen plafond) altijd onwaar. Vraag het pas vlak voor de aanroep: een eerdere treffer kan de pool net vullen.
func hit_fx_full() -> bool:
	if _hit_capped < 0:
		_hit_init()
	return _hit_capped > 0 and UnityFx.pool_full(_hit_ref, _hit_opts)


## Hoogstens zoveel treffer-effecten van dit wapen kunnen er tegelijk zijn (de pool per bron), 0 = geen plafond.
func hit_fx_cap() -> int:
	if _hit_capped < 0:
		_hit_init()
	return UnityFx.HIT_POOL_MAX if _hit_capped > 0 else 0


func _hit_init() -> void:
	_hit_capped = 0
	if attack == null or not is_instance_valid(attack):
		return
	var rt: WeaponRuntime = attack.runtime
	var ref := String(rt.attack_settings.get("prefabHit", "")) if rt and rt.attack_settings.get("prefabHit") != null else ""
	if ref == "":
		ref = WeaponAttack.DEFAULT_HIT
	var src := WeaponAttack.hit_source(attack.weapon)
	if src == "" or not UnityFx.has_fx(ref):
		return
	_hit_ref = ref
	_hit_opts = {"hit_source": src}
	_hit_capped = 1


## Een effect-prefab uit PoolManager (data/_components/PoolManager/Managers.json), bv. "lightningStrikePrefab" [B].
static func pool_fx(field: String) -> String:
	var d := Data.component("PoolManager", "Managers")
	var r: Variant = d.get(field)
	return String(r) if r != null else ""


## Een eenmalig effect uit PoolManager op een plek; null als het niet bestaat (dan het eigen effect). Ook null als de pool
## vol is (UnityFx.POOL_MAX; van de velden hier nu alleen bulletHit, en die aanroeper toont dan niets).
static func spawn_pool_fx(field: String, pos: Vector3, scale := 1.0, timeout := -1.0) -> Node3D:
	var ref := pool_fx(field)
	if ref == "" or not UnityFx.has_fx(ref):
		return null
	return UnityFx.spawn(ref, Transform3D(Basis(), pos), null, {"scale": scale, "timeout": timeout})


## Een eind-effect (explosionEffect, diceFx) [B] PoolManager.GetProjectileDoneFx: pool met 0,5 s time-out;
## per wapen hooguit één per fxCooldown (0,06 s). Eén pool per wapen (projectileDonePools[eWeapon]) van hoogstens 10
## [B] UnityFx.DONE_POOL_MAX: is hij vol, dan speelt er niets (geen eigen effect: true).
func spawn_done_fx(ref: String, pos: Vector3, cooldown := 0.06) -> bool:
	if ref == "" or not UnityFx.has_fx(ref):
		return false
	var key := String(weapon.data.get("eWeapon", "")) if weapon else ""
	if MyTime.time <= float(_done_fx_ready.get(key, -1.0)):
		return true
	_done_fx_ready[key] = MyTime.time + cooldown
	var opts := {"timeout": 0.5}
	if key != "":
		opts["done_source"] = key
	UnityFx.spawn(ref, Transform3D(Basis(), pos), null, opts)
	return true


# ---------------------------------------------------------------- lus
func _physics_process(_d: float) -> void:
	if MyTime.paused or finished:
		return
	# Unity: een object dat in FixedUpdate gemaakt wordt, krijgt zijn eerste FixedUpdate de stap erna. Godot draait een
	# node die tijdens de natuurkundestap bijkomt soms nog in dezelfde stap (afhankelijk van de plek in de boom): dan
	# tikte een bijl een beeld te vroeg [M] geluid_wapen Ogre (eerste klap +1 in plaats van +2 beelden na de worp).
	# A1: na die stap kan het niet meer (de teller loopt op), dus daarna niet meer vragen
	if _born_step >= 0:
		if Engine.get_physics_frames() == _born_step:
			return
		_born_step = -1
	if PERF_LOG.sys_on:                      # [perf sys] meetpunt (24-10): tijd van de projectielen per tik
		var pk := PERF_LOG.sys_in(PERF_LOG.S_PROJ)
		_tick_step()
		PERF_LOG.sys_out(pk)
	else:
		_tick_step()


## Eén FixedUpdate van het projectiel (uit _physics_process; apart voor het meetpunt van [perf sys]).
func _tick_step() -> void:
	if _flags & CLS_FIXED:                   # A1: de lege my_fixed_update van ProjectileBase niet aanroepen
		my_fixed_update()
		if finished:
			return
	step_movement()
	if finished or timed_out:
		return
	first_step_done = true
	if MyTime.time >= expiration:
		timed_out = true
		on_timeout()
		projectile_done()


## De natuurkundestap waarin het projectiel gemaakt is (vanuit setup, na CheckSpawnCollision): zijn FixedUpdate draait pas
## de stap erna, maar de natuurkunde van Unity draait wel (een Rigidbody beweegt met de snelheid die hij nog had) [B].
func born_step() -> void:
	pass


func _process(dt: float) -> void:
	if MyTime.paused or finished:
		return
	var pk := PERF_LOG.sys_in(PERF_LOG.S_PROJ) if PERF_LOG.sys_on else -9   # [perf sys]
	my_update(MyTime.delta)
	if pk != -9: PERF_LOG.sys_out(pk)


func on_timeout() -> void:
	pass


## CheckSpawnCollision: alleen de eerste vijand die de bol raakt [B].
func check_spawn_collision() -> void:
	var ids := Combat.overlap(global_position, radius)
	if not ids.is_empty():
		check_enemy(ids[0], Vector3.ZERO)


func step_movement() -> void:
	# R1 (Switch-test 6): overlap, veeg en straal in één aanroep aan de Rust-kern (versie 5, aangehaakt door EnemyManager);
	# de treffer zelf (check_enemy, hit_other) en het verplaatsen blijven hier, in dezelfde volgorde als hieronder
	var rc: Object = Combat._rsc
	if rc != null and _rs_kind >= 0:
		var dir := get_movement_direction()
		var sp := speed * tq()                  # PE2: de afstand van deze tik (op 50 Hz precies speed)
		var r: int
		if Combat._rpc > 0:
			r = _rs_step_checked(rc, dir, sp)
		else:
			r = rc.proj_step(global_position, dir, sp, radius, last_hit, _hit_ids, _rs_kind, MyTime.time)
		if r != -3:
			if r >= 0:
				if tq_n > 1:
					# PE2 (T3): een vijand in deze (lange) tik: de tik over als n50 stappen van 50 Hz (elk 'speed', eigen veeg en
					# treffer), zodat een doorborend projectiel per seconde even vaak kan raken als op 50 Hz. Nooit op 50 Hz.
					_substep_rs(rc, dir)
					return
				if not check_enemy(r, Vector3.ZERO) and Combat._rpc > 0:
					Combat.rpc_count(2, true, "check_enemy(%d) gaf false (%s)" % [r, get_script().get_global_name()])
				if finished:
					return
				dir = get_movement_direction()
			elif r == -2:
				hit_other(rc.proj_normal())
				if finished:
					return
				dir = get_movement_direction()
			global_position += dir * sp
			return
	_step_gd()


## PE2 (T3), alleen als tick_k niet 1,0 is: deze tik als tq_n stappen van 50 Hz, elk met de kern-stap van ProjectileBase.
func _substep_rs(rc: Object, dir: Vector3) -> void:
	for _v in tq_n:
		var r: int
		if Combat._rpc > 0:
			r = _rs_step_checked(rc, dir, speed)
		else:
			r = rc.proj_step(global_position, dir, speed, radius, last_hit, _hit_ids, _rs_kind, MyTime.time)
		if r >= 0:
			check_enemy(r, Vector3.ZERO)
			if finished:
				return
			dir = get_movement_direction()
		elif r == -2:
			hit_other(rc.proj_normal())
			if finished:
				return
			dir = get_movement_direction()
		elif r == -3:
			_step_gd_d(speed)                      # (komt niet voor: de kern kon de volle tik wel)
			if finished:
				return
			dir = get_movement_direction()
			continue
		global_position += dir * speed


## De stap in GDScript (zonder kern, een kern van versie 4, of een klasse die de kern niet kent).
## PE2: op 30 Hz de afstand van de tik (speed x tick_k); vindt de veeg een vijand, dan de tik als tq_n stappen van 50 Hz (T3).
func _step_gd() -> void:
	var tk := tq()
	if tk == 1.0:
		_step_gd_d(speed)
		return
	var hit := false
	for id in Combat.overlap(global_position, radius):
		if check_enemy(id, Vector3.ZERO):
			hit = true
			break
	if finished:
		return
	var sp := speed * tk
	var dir := get_movement_direction()
	var n := tq_n
	if hit:
		if n > 1:
			# de eerste 50 Hz-stap had deze treffer (overlap); daarna de andere stappen
			global_position += dir * speed
			for _v in n - 1:
				_step_gd_d(speed)
				if finished:
					return
			return
		global_position += dir * sp
		return
	if speed > 0.0:
		var gp := global_position
		var id := sweep_enemy(gp, dir, sp)
		var wall := ray(gp, gp + dir * (sp + radius))
		if id >= 0 and (wall.is_empty() or gp.distance_to(Combat.enemy_pos(id)) < gp.distance_to(wall["position"])):
			if n > 1:
				# de overlap van de eerste 50 Hz-stap is al gedaan (geen treffer): die stap verder met alleen de veeg
				_sweep_move_gd(speed)
				if finished:
					return
				for _v in n - 1:
					_step_gd_d(speed)
					if finished:
						return
				return
			check_enemy(id, Vector3.ZERO)
			if finished:
				return
			dir = get_movement_direction()
		elif not wall.is_empty():
			hit_other(wall["normal"])
			if finished:
				return
			dir = get_movement_direction()
	global_position += dir * sp


## Eén stap in GDScript over de afstand dist (op 50 Hz dist = speed: de stap van vóór PE2, ongewijzigd).
func _step_gd_d(dist: float) -> void:
	var hit := false
	for id in Combat.overlap(global_position, radius):
		if check_enemy(id, Vector3.ZERO):
			hit = true
			break
	if finished:
		return
	# A1: de richting één keer per tik; alleen na een treffer of stuiter (check_enemy, hit_other) opnieuw
	var dir := get_movement_direction()
	if not hit and speed > 0.0:
		# veeg over één tick: eerst vijanden langs het pad, dan de grond/objecten [A] (Unity: één SphereCast, hits[0])
		var gp := global_position
		var id := sweep_enemy(gp, dir, dist)
		var wall := ray(gp, gp + dir * (dist + radius))
		if id >= 0 and (wall.is_empty() or gp.distance_to(Combat.enemy_pos(id)) < gp.distance_to(wall["position"])):
			check_enemy(id, Vector3.ZERO)
			if finished:
				return
			dir = get_movement_direction()
		elif not wall.is_empty():
			hit_other(wall["normal"])
			if finished:
				return
			dir = get_movement_direction()
	global_position += dir * dist


## PE2 (T3, GDScript): het deel van _step_gd_d na de overlap (die al gedaan is): veeg over dist, treffer of muur, verplaatsen.
func _sweep_move_gd(dist: float) -> void:
	var dir := get_movement_direction()
	if speed > 0.0:
		var gp := global_position
		var id := sweep_enemy(gp, dir, dist)
		var wall := ray(gp, gp + dir * (dist + radius))
		if id >= 0 and (wall.is_empty() or gp.distance_to(Combat.enemy_pos(id)) < gp.distance_to(wall["position"])):
			check_enemy(id, Vector3.ZERO)
			if finished:
				return
			dir = get_movement_direction()
		elif not wall.is_empty():
			hit_other(wall["normal"])
			if finished:
				return
			dir = get_movement_direction()
	global_position += dir * dist


## Eerste vijand langs het pad (pos -> pos + dir × afstand) binnen straal + vijandstraal.
## A1 (24-10): de kandidaten rechtstreeks uit de arrays van EnemyManager (slot = id & SLOT_MASK, generatie en leven, pos en
## radius) in plaats van ~10 aanroepen per kandidaat, en als zoekmarge EnemyManager.max_radius() in plaats van +3,0 m.
## Zelfde uitkomst: query_sphere geeft elke vijand waarvan de capsule (as door pos + cc_y, straal r) de bol raakt; een vijand
## die de toets hieronder haalt (midden pos binnen straal + r van het pad) ligt binnen pad/2 + straal + r + g van het midden
## van het pad, met g = de afstand van pos tot de as van zijn capsule = max(0, |cc_y| - max(0, h/2 - r)). Voor elke vijand
## van het spel is g <= r (alleen Slime 1,05 <= 1,4 en Bee 0,12 <= 0,5 hebben een cc_y; alles schaalt mee), dus g <= de
## grootste straal. De volgorde van de kandidaten blijft dezelfde (kleinere bol = deelrij), dus ook de keuze bij gelijke t.
func sweep_enemy(from: Vector3, dir: Vector3, dist: float) -> int:
	var em := Combat.enemies()
	if em == null or dist <= 0.0:
		return -1
	var eid := em.get_instance_id()
	if eid != _sw_em:
		_sw_check(em)
	if not _sw_fast:
		return _sweep_old(em, from, dir, dist)
	var mid := from + dir * dist * 0.5
	var ids: PackedInt32Array = em.query_sphere(mid, dist * 0.5 + radius + float(em.max_radius()))
	var n := ids.size()
	PERF_LOG.cnt[PERF_LOG.C_SWEEP] += n
	var best := -1
	if n > 0:
		var best_t := INF
		var life: PackedByteArray = em.life
		var gen: PackedInt32Array = em.gen
		var pos: PackedVector3Array = em.pos
		var rad: PackedFloat32Array = em.radius
		var mask := _sw_mask
		for id in ids:
			if id == last_hit or hit_enemies.has(id):
				continue
			var s := id & mask
			if life[s] != _sw_alive or ((gen[s] << _sw_bits) | s) != id:
				continue
			var c := pos[s]
			var t := clampf((c - from).dot(dir), 0.0, dist)
			var closest := from + dir * t
			if closest.distance_to(c) <= radius + float(rad[s]) and t < best_t:
				best_t = t
				best = id
	if _chk != 0:
		_sweep_compare(em, from, dir, dist, best)
	return best


## De veeg zoals vóór A1 (+3,0 m, Combat- en EnemyManager-aanroepen per kandidaat): voor de stand-in van de wapentest en voor
## --proj-check.
func _sweep_old(em: Node, from: Vector3, dir: Vector3, dist: float) -> int:
	var mid := from + dir * dist * 0.5
	var best := -1
	var best_t := INF
	for id in em.query_sphere(mid, dist * 0.5 + radius + 3.0):
		if id == last_hit or hit_enemies.has(id) or not em.is_alive(id):
			continue
		var c := Combat.enemy_center(id)
		var t := clampf((c - from).dot(dir), 0.0, dist)
		var closest := from + dir * t
		if closest.distance_to(c) <= radius + float(em.get_radius(id)) and t < best_t:
			best_t = t
			best = id
	return best


static func _sw_check(em: Node) -> void:
	_sw_em = em.get_instance_id()
	_sw_fast = false
	if not em.has_method("max_radius") or not ("life" in em) or not ("gen" in em) or not ("pos" in em) or not ("radius" in em):
		return
	var sc: Script = em.get_script()
	var cm: Dictionary = sc.get_script_constant_map() if sc else {}
	if not (cm.has("SLOT_MASK") and cm.has("SLOT_BITS") and cm.has("L_ALIVE")):
		return
	_sw_mask = int(cm["SLOT_MASK"])
	_sw_bits = int(cm["SLOT_BITS"])
	_sw_alive = int(cm["L_ALIVE"])
	_sw_fast = em.get("life") is PackedByteArray and em.get("pos") is PackedVector3Array
	if _chk < 0:
		_chk = 1 if OS.get_cmdline_user_args().has("--proj-check") else 0
		if _chk == 1:
			print("PROJCHECK aan: elke veeg ook op de oude manier (+3,0 m)")


func _sweep_compare(em: Node, from: Vector3, dir: Vector3, dist: float, got: int) -> void:
	var old := _sweep_old(em, from, dir, dist)
	chk_n += 1
	if old != got:
		chk_bad += 1
		if chk_bad <= 10:
			print("PROJCHECK verschil (t=%.3f, %s): nieuw %d, oud %d, marge %.3f" % [MyTime.time, get_script().get_global_name(),
				got, old, float(em.max_radius())])
	if chk_n % 5000 == 0:
		print("PROJCHECK veeg: %d vergeleken, %d met verschil" % [chk_n, chk_bad])


## --rs-proj-check (R1): wat _step_gd tot aan de treffer zou kiezen, op de stand van vóór de vraag (de overlap met de cache
## van de kern, de veeg met _gd_query_sphere en max_radius(), dezelfde straal), naast de uitkomst van de kern.
## PE2: dist = de afstand van de stap (speed, op 30 Hz speed x tick_k of een 50 Hz-deelstap).
func _rs_step_checked(rc: Object, dir: Vector3, dist: float) -> int:
	var em := Combat.enemies()
	if em.get_instance_id() != _sw_em:
		_sw_check(em)                            # _sw_mask voor _sweep_ref
	var gp := global_position
	var t := MyTime.time
	var e := -1
	var en := Vector3.ZERO
	for id in Combat.rpc_expect_scan(em, rc, gp, radius, t):
		if _rs_kind == 1 or (id != last_hit and not hit_enemies.has(id) and Combat.alive(id)):
			e = id
			break
	if e < 0 and speed > 0.0:
		var sid := _sweep_ref(em, gp, dir, dist)
		var wall := ray(gp, gp + dir * (dist + radius))
		if sid >= 0 and (wall.is_empty() or gp.distance_to(Combat.enemy_pos(sid)) < gp.distance_to(wall["position"])):
			e = sid
		elif not wall.is_empty():
			e = -2
			en = wall["normal"]
	var r: int = rc.proj_step(gp, dir, dist, radius, last_hit, _hit_ids, _rs_kind, t)
	if r != -3:
		var bad: bool = r != e or (r == -2 and rc.proj_normal() != en)
		Combat.rpc_count(2, bad, "%s soort %d: rust %d gd %d" % [get_script().get_global_name(), _rs_kind, r, e])
	return r


## sweep_enemy zoals A1 (zelfde toets, marge max_radius()), maar met de GDScript-query_sphere: de maat voor de kern.
func _sweep_ref(em: Node, from: Vector3, dir: Vector3, dist: float) -> int:
	var mid := from + dir * dist * 0.5
	var best := -1
	var best_t := INF
	for id in em._gd_query_sphere(mid, dist * 0.5 + radius + float(em.max_radius())):
		if id == last_hit or hit_enemies.has(id) or not em.is_alive(id):
			continue
		var c: Vector3 = em.pos[id & _sw_mask]
		var t := clampf((c - from).dot(dir), 0.0, dist)
		var closest := from + dir * t
		if closest.distance_to(c) <= radius + float(em.radius[id & _sw_mask]) and t < best_t:
			best_t = t
			best = id
	return best


## Een straal tegen de grond en de objecten (Physics.Raycast). A1: één gedeeld query-object (zelfde velden als
## PhysicsRayQueryParameters3D.create(from, to, mask): geen uitzonderingen, alleen lichamen) in plaats van elke keer een nieuw.
func ray(from: Vector3, to: Vector3, mask := GROUND_MASK) -> Dictionary:
	var w := get_world_3d()
	if w == null:
		return {}
	var q := _ray_q
	if q == null:
		q = PhysicsRayQueryParameters3D.new()
		_ray_q = q
	q.from = from
	q.to = to
	q.collision_mask = mask
	return w.direct_space_state.intersect_ray(q)


## CheckCollision voor een vijand (de grond gaat via hit_other).
func check_enemy(id: int, normal: Vector3) -> bool:
	return hit_enemy(id, normal)


func hit_enemy(id: int, _normal: Vector3) -> bool:
	if id == last_hit or hit_enemies.has(id):
		return false
	if not Combat.alive(id):
		return false
	last_hit = id
	var md := get_movement_direction()        # A1: één keer (de klap verandert de richting niet)
	var dc := WeaponUtility.weapon_damage_container(weapon, id, md * Vector3(1, 0, 1))
	# Collider.ClosestPoint(plek van het projectiel) [B] ProjectileBase.HitEnemy
	var hit_pos := closest_point(id, global_position)
	Combat.deal(id, dc)
	if not Combat.alive(id):
		last_hit = -1
	# A2: niet als het treffer-effect toch niets zou doen (pool van de bron vol)
	if attack and not hit_fx_full():
		attack.projectile_hit(hit_pos, Color(1, 0.9, 0.6), md)
	var old := bounces
	bounces += 1
	if max_bounces <= old:
		projectile_done()
	var m := mode()
	if m == "Bounce" and can_bounce():
		find_movement_direction()
		if direction.length_squared() < 1e-10:
			projectile_done()
		return true
	elif m == "Pierce":
		hit_enemies[id] = true
		_hit_ids.append(id)                    # R1: dezelfde ids voor de kern
	return true


## HitOther (grond/object) [B]: zonder canBounce klaar; anders een stuiter en spiegelen op de normaal.
func hit_other(normal: Vector3) -> void:
	if attack:
		# ProjectileBase.HitOther: ProjectileHit(hitEnemy = false, useSfx = true) -> wallHitSfx [B]
		attack.projectile_hit(global_position, Color(1, 0.9, 0.6), get_movement_direction(), false, true)
	if not can_bounce():
		projectile_done()
		return
	var old := bounces
	bounces += 1
	if max_bounces <= old:
		projectile_done()
		return
	var d := get_movement_direction()
	if normal.length_squared() >= 1e-10:
		direction = d - 2.0 * normal.dot(d) * normal


func projectile_done() -> void:
	if finished:
		return
	finished = true
	on_done()
	_pool_release()
	if _np_key != "" and _np_park():           # PE1: parkeren in plaats van vrijgeven (zie np_on)
		return
	if is_instance_valid(fx):
		# SetActive(false) in het origineel: het effect is meteen weg [B] ProjectileBase.ProjectileDone
		fx.release()
		fx = null
		visual = null
	if is_instance_valid(trail_fx):
		# het spoor mag uitdoven
		var t := trail_fx
		var gp := t.global_position
		t.emitting = false
		remove_child(t)
		var r := CombatFx.root()
		if r:
			r.add_child(t)
			t.global_position = gp
			r.get_tree().create_timer(t.lifetime + 0.1, false).timeout.connect(t.queue_free)
		else:
			t.free()
	queue_free()


func on_done() -> void:
	pass


# ---------------------------------------------------------------- hulpjes
## Basis met +Z (Unity-vooruit) langs dir.
static func look_basis(dir: Vector3, up := Vector3.UP) -> Basis:
	if dir.length_squared() < 1e-8:
		return Basis.IDENTITY
	var u := up
	if absf(dir.normalized().dot(u)) > 0.999:
		u = Vector3.FORWARD
	return Basis.looking_at(-dir.normalized(), u)


func forward() -> Vector3:
	return UnityConv.forward(global_transform.basis).normalized()


## Mesh van het spel-prefab als beeld (Axe, Arrow, Banana, ...); geeft null als het prefab geen mesh heeft.
func prefab_visual(scale_mult := 1.0) -> Node3D:
	var ref := attack.runtime.projectile_prefab if attack and attack.runtime else ""
	var n := Behaviours.instance(ref) if ref != "" else null
	if n == null:
		return null
	var has_mesh := false
	var meshes := n.find_children("*", "MeshInstance3D", true, false)
	for c in meshes:
		has_mesh = true
		(c as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for c in n.find_children("*", "CollisionObject3D", true, false):
		c.queue_free()
	if not has_mesh:
		n.free()
		return null
	# Effects > Particle Opacity 0: de MeshRenderers uit de lijst van het ParticleOpacity-script uit (Dice, Mines) [B]
	# ParticleOpacity.Refresh; zie UnityFx.particle_opacity
	UnityFx.hide_opacity_meshes(n, meshes, size_a() if weapon else -1.0)
	add_child(n)
	n.scale = Vector3.ONE * scale_mult
	return n


func glow(color: Color, size: float, with_trail := true) -> void:
	var s := CombatFx.sprite(color, size)
	add_child(s)
	visual = s
	if with_trail:
		trail_fx = CombatFx.trail(color, size * 0.6)
		add_child(trail_fx)
