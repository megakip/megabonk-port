class_name WeaponAttack
extends Node3D
## Eén aanval van een wapen (WeaponAttack.c, doc 1 §4.3, doc 6 §5.1).
## - burstInterval 0: alle projectielen in dezelfde tick (max 80);
## - anders hooguit één per tick: timer += fixedDeltaTime, bij timer >= interval één projectiel en timer = 0;
##   de timer start op het interval, dus het eerste projectiel komt meteen [B].
## - onlySpawnWhenCloseEnemies: geen projectiel zonder vijand binnen het wapenbereik [B] SpawnProjectile.
## - de aanval leeft nog levensduur + 0,5 s [B]. Die wachttijd tikt sinds 24-10 (B3) niet meer per aanval: na de laatste
##   spawn zet de aanval zijn _physics_process uit en wacht hij in één lijst per stage (_Reaper), die hem in dezelfde tik vrijgeeft.

const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): schoten maken
const DEFAULT_HIT := "GameObject:GeneralProjectileHit@sharedassets1.assets#3790"   # PoolManager.defaultHitPrefab [B]
const MAX_WITHOUT_INTERVAL := 80

var runtime: WeaponRuntime = null
var weapon: WeaponBase = null
var quantity := 1
var burst_interval := 0.0
var timer := 0.0
var current := 0
var attacking := false
var done := false
var expiration := 0.0
var projectile_size_multiplier := 1.0
var _born_step := -1                  # natuurkundestap waarin de aanval gemaakt is
var _hit_ref := ""                    # B1 (24-10): prefabHit van het attack-prefab, één keer gelezen in start()
var _hit_src := ""                    # B1: hit_source(weapon), één keer in start()
var _npk := ""                        # PE1: pool-sleutel van de projectielen (script-id|prefab), één keer per aanval
# PE3 (c) (Switch-test 7, golf 3, plan30 ST-5): stuiters, duur, snelheid en grootte van de projectielen van deze aanval, één keer
# uitgerekend in plaats van per projectiel (ProjectileBase.setup, size_a, get_size). Opnieuw zodra de stats wisselen: PlayerStats.rev
# (elke _mark, ook midden in een tik: item, level-up, tijdelijke stats), wapen-level (upgrade) en de dobbelsteen-stapels
# (WeaponBase.update_stats). Zelfde getallen als per projectiel, in dezelfde volgorde berekend.
var _st_rev := -1
var _st_lvl := -1
var _st_ps := -1
var st_bounces := 0
var st_duration := 0.0
var st_speed := 0.0
var st_size_a := 1.0                  # WeaponUtility.size_multiplier (A)
var st_size := 1.0                    # get_size()

# Effecten van het origineel (UnityFx): mondingsvuur en treffer uit het attack-prefab [B] WeaponAttack.c
static var _muzzle_ready: Dictionary = {}     # FxUtility.muzzleCooldowns: per wapen de tijd waarop het weer mag
const MUZZLE_COOLDOWN := 0.1                  # [B] WeaponAttack.muzzleCooldown (ctor)


func start(rt: WeaponRuntime) -> void:
	runtime = rt
	weapon = rt.weapon
	projectile_size_multiplier = float(rt.attack_settings.get("projectileSizeMultiplier", 1.0))
	quantity = WeaponUtility.attack_quantity(weapon)
	burst_interval = WeaponUtility.burst_interval(weapon, quantity)
	timer = burst_interval
	current = 0
	attacking = true
	done = false
	_born_step = Engine.get_physics_frames() if Engine.is_in_physics_frame() else -1
	_hit_ref = String(rt.attack_settings.get("prefabHit", "")) if rt.attack_settings.get("prefabHit") != null else ""
	_hit_src = hit_source(weapon)


## GetSize = Size × k − k + 1 met k = projectileSizeMultiplier van het attack-prefab [B]. PE3 (c): uit stats_fresh (zelfde getal).
func get_size() -> float:
	stats_fresh()
	return st_size


## A = WeaponUtility.size_multiplier(weapon) (PE3 c, voor ProjectileBase.size_a).
func size_a() -> float:
	stats_fresh()
	return st_size_a


## PE3 (c): de st_-getallen bijwerken als de stats sinds de vorige keer wisselden (zie boven).
func stats_fresh() -> void:
	var w := weapon
	var rev: int = PlayerStats.rev
	if rev == _st_rev and w.level == _st_lvl and w.passive_stacks == _st_ps:
		return
	_st_rev = rev
	_st_lvl = w.level
	_st_ps = w.passive_stacks
	st_bounces = WeaponUtility.projectile_bounces(w)
	st_duration = WeaponUtility.duration(w)
	st_speed = WeaponUtility.projectile_speed(w)
	st_size_a = WeaponUtility.size_multiplier(w)
	var k := projectile_size_multiplier
	st_size = st_size_a * k - k + 1.0


func _physics_process(_d: float) -> void:
	if MyTime.paused:
		return
	# Unity: de WeaponAttack wordt in WeaponInventory.Tick (FixedUpdate) gemaakt en krijgt zijn eerste FixedUpdate de
	# stap erna; Godot draait hem soms nog in dezelfde stap (plek in de boom), en dan kwam het projectiel een stap te
	# vroeg [M] geluid_wapen Ogre (bijlen van de 6e worp tikten in het beeld van de worp)
	if Engine.get_physics_frames() == _born_step:
		return
	var pk := PERF_LOG.sys_in(PERF_LOG.S_WAP) if PERF_LOG.sys_on else -9   # [perf sys] schoten maken
	if attacking and current < quantity:
		var tk := ProjectileBase.tq()
		if tk == 1.0:
			timer += MyTime.fixed_delta
			if burst_interval <= 0.0:
				while current < quantity and current < MAX_WITHOUT_INTERVAL:
					spawn_projectile(current)
					current += 1
			elif burst_interval <= timer:
				timer = 0.0
				spawn_projectile(current)
				current += 1
		else:
			# PE2 (alleen als tick_k niet 1,0 is, 30 Hz): deze tik als n50 virtuele 50 Hz-stappen van fixed_delta / tick_k (~0,02 s),
			# elk met hooguit één schot zoals hierboven: hetzelfde ritme per seconde als op 50 Hz
			var sub := MyTime.fixed_delta / tk
			for _v in ProjectileBase.tq_n:
				if current >= quantity:
					break
				timer += sub
				if burst_interval <= 0.0:
					while current < quantity and current < MAX_WITHOUT_INTERVAL:
						spawn_projectile(current)
						current += 1
				elif burst_interval <= timer:
					timer = 0.0
					spawn_projectile(current)
					current += 1
		if current >= quantity or current >= MAX_WITHOUT_INTERVAL:
			attacking = false
			done = true
			expiration = MyTime.time + WeaponUtility.duration(weapon) + 0.5
			_wait_for_expiration()
	elif done and MyTime.time >= expiration:
		queue_free()
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]


## B3 (24-10): de klare aanval tikt niet meer zelf (eerder elke tik een _physics_process-aanroep per wachtende aanval). De _Reaper
## (één node per stage, ook prioriteit 0 en na MyTime) kijkt elke tik `MyTime.time >= expiration` na en doet dan queue_free: zelfde
## tik als eerder. expiration ligt minstens 0,5 s verder, dus ook als de _Reaper later in deze tik draait, gebeurt er nu niets.
func _wait_for_expiration() -> void:
	var root := get_parent()
	if root == null:
		return                                    # (komt niet voor) dan tikt de aanval zelf verder, zoals eerder
	var r := root.get_node_or_null(REAPER_NAME) as _Reaper
	if r == null:
		r = _Reaper.new()
		r.name = REAPER_NAME
		root.add_child(r)
	r.list.append(self)
	set_physics_process(false)


const REAPER_NAME := "mb_attack_reaper"

class _Reaper:
	extends Node
	var list: Array = []          # WeaponAttack's die klaar zijn en op expiration wachten (los getypt: een vrijgegeven node)

	func _physics_process(_d: float) -> void:
		if MyTime.paused or list.is_empty():
			return
		var pk := PERF_LOG.sys_in(PERF_LOG.S_WAP) if PERF_LOG.sys_on else -9   # [perf sys] (de wachtende aanvallen)
		var t := MyTime.time
		var w := 0
		for i in list.size():
			var a: Variant = list[i]
			if not is_instance_valid(a):
				continue
			if t >= float(a.expiration):
				(a as Node).queue_free()
				continue
			list[w] = a
			w += 1
		list.resize(w)
		if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]


func spawn_projectile(i: int) -> void:
	if runtime == null or not is_instance_valid(runtime) or runtime.projectile_script == null:
		return
	var rng := WeaponUtility.weapon_range(weapon)
	if weapon.data.get("onlySpawnWhenCloseEnemies", false):
		# B3: Combat.scan_any = not enemies_in_radius(..).is_empty() met dezelfde scan-cache, zonder lijst
		if not Combat.scan_any(global_position, rng):
			return
	var cls = runtime.projectile_cls()            # B3: onthouden in WeaponRuntime
	if cls == null:
		return
	var root := CombatFx.root()
	if root == null:
		return
	# PE1 (Switch-test 7, golf 3): eerst een geparkeerd projectiel van hetzelfde script en prefab (ProjectileBase.np_on); achteraan
	# bij de stage zoals een nieuw (move_child), en child_entered_tree zoals add_child (TrackStats telt zo de gelukte schoten;
	# hoogstens één melding per MessageQueue-ronde, zie ProjectileBase.np_seen_mark)
	var p: ProjectileBase = null
	if ProjectileBase.np_on():
		if _npk == "":
			_npk = "%d|%s" % [(cls as Script).get_instance_id(), runtime.projectile_prefab]
		p = ProjectileBase.np_take(_npk, runtime.projectile_prefab, root)
	if p != null:
		ProjectileBase.np_n_reuse += 1
		p.np_reset()
		root.move_child(p, -1)
		if p.np_seen_mark():
			root.child_entered_tree.emit(p)
	else:
		p = cls.new()
		root.add_child(p)
		if _npk != "":
			ProjectileBase.np_n_new += 1
			p.np_seen_mark()
	p._np_key = _npk
	var so: Vector3 = runtime.spawn_offset()
	p.global_position = Combat.player_center() + Vector3(0, so.y, 0)
	p.basis = Combat.player_orientation()
	p.setup(weapon, self, i)
	# SuccessfullySpawnedProjectile na TryInit, ook als het projectiel in hetzelfde beeld al raakt (Revolver) [B];
	# eerder alleen als hij nog vloog: 5 van de 27 Revolver-schoten hadden geluid [M] geluid_wapen Cl4nk
	if is_instance_valid(p) and p.spawned:
		_muzzle(p)


## SuccessfullySpawnedProjectile [B]: het mondingsvuur (prefabMuzzle) op de plek en draaiing van het projectiel,
## hooguit één keer per 0,1 s per wapen (FxUtility.muzzleCooldowns).
func _muzzle(p: Node3D) -> void:
	var ref := String(runtime.attack_settings.get("prefabMuzzle", "")) if runtime.attack_settings.get("prefabMuzzle") != null else ""
	if ref == "":
		return
	var key := String(weapon.data.get("eWeapon", weapon.id))
	if MyTime.time < float(_muzzle_ready.get(key, 0.0)):
		return
	_muzzle_ready[key] = MyTime.time + MUZZLE_COOLDOWN
	# AttackMuzzle.Play: geluid (RandomSfx) en deeltjes; het geluid ook als het effect niet omgezet is [B]
	PREFAB_AUDIO.play_muzzle(ref, p.global_position)
	if UnityFx.has_fx(ref):
		UnityFx.spawn(ref, p.global_transform.orthonormalized())


## ProjectileHit -> EffectManager.EnemyHitEffect [B]: het treffer-prefab (prefabHit, bv. GeneralProjectileHit) op de
## plek, gedraaid met LookRotation(-bewegingsrichting); AttackHit.timeout (0,3 s) later terug in de pool.
## hit_enemy / use_sfx: AttackHit.Play(hitEnemy, useSfx) [B]: het geluid (enemyHitSfx of wallHitSfx) speelt
## prefab_audio.gd; welke treffer use_sfx krijgt verschilt per wapen (ProjectileExploding: alleen de eerste, ...) [B].
## B1 (24-10): prefabHit en de bron staan vast per aanval (start); zonder geldige runtime, zoals eerder, de standaard-treffer.
func projectile_hit(pos: Vector3, color := Color(1, 0.9, 0.6), move_dir := Vector3.ZERO, hit_enemy := true, use_sfx := true) -> void:
	spawn_hit(_hit_ref if runtime else "", pos, move_dir, hit_enemy, use_sfx, color, _hit_src if weapon != null else "")


## EnemyHitEffect, ook zonder WeaponAttack (aura's, Aegis, Chunkers, ...): prefab null -> defaultHitPrefab
## (GeneralProjectileHit) [B] PoolManager.GetProjectileHit.
## source: de bron (EnemyHitEffect(EWeapon): eWeapon.ToString()); per bron hoogstens 20 tegelijk, is die pool vol dan geen
## effect en geen klank [B] UnityFx.HIT_POOL_MAX. "" = geen plafond.
## B1 (24-10, Switch-test 5): eerst UnityFx.pool_full (afspraak L0, dezelfde regel als spawn); is de pool vol, dan stopt het hier,
## zonder opts, look_basis of Transform3D te bouwen. Zelfde uitkomst als spawn() die null geeft (geen effect, geen klank) [B].
## Alleen voor een prefab met een UnityFx-effect; de terugval (CombatFx.hit + on_play_at) blijft zoals hij was.
static var _hit_fx_timeout: Dictionary = {}   # prefab met een UnityFx-effect -> AttackHit.timeout (vast per prefab)
static var _hit_full_opts: Dictionary = {}    # bron -> {"hit_source": bron}, alleen gelezen door pool_full

static func spawn_hit(ref: String, pos: Vector3, move_dir := Vector3.ZERO, hit_enemy := true, use_sfx := true, color := Color(1, 0.9, 0.6), source := "") -> void:
	PERF_LOG.cnt[PERF_LOG.C_HIT_CALL] += 1        # [perf sys] teller (24-10): aanroepen
	if ref == "":
		ref = DEFAULT_HIT
	var to: Variant = _hit_fx_timeout.get(ref)
	if to == null and UnityFx.has_fx(ref):          # de effect-index verandert na het laden niet meer: alleen 'wel' onthouden
		to = hit_timeout(ref)
		_hit_fx_timeout[ref] = to
	if to != null:
		var fo: Variant = _hit_full_opts.get(source)
		if fo == null:
			fo = {"hit_source": source} if source != "" else {}
			_hit_full_opts[source] = fo
		if UnityFx.pool_full(ref, fo):
			return
		var opts := {"timeout": to, "hit_enemy": hit_enemy, "use_sfx": use_sfx}
		if source != "":
			opts["hit_source"] = source
		var b := Basis()
		if move_dir.length_squared() > 1e-10:
			b = ProjectileBase.look_basis(-move_dir)
		# de teller C_HIT_FX (een effect echt gestart) telt sinds golf 3 (FX1) UnityFx._spawn_fx zelf
		UnityFx.spawn(ref, Transform3D(b, pos), null, opts)
		return
	var ho := {"timeout": hit_timeout(ref), "hit_enemy": hit_enemy, "use_sfx": use_sfx}
	if source != "":
		ho["hit_source"] = source
	CombatFx.hit(pos, color)
	PREFAB_AUDIO.on_play_at(ref, pos, ho)


## De bron-naam van een wapen voor de treffer-pool: EffectManager.EnemyHitEffect(EWeapon) -> weaponNamesCache[eWeapon]
## = eWeapon.ToString() [B] (EffectManager.c <.cctor>b__121_1).
static func hit_source(w: WeaponBase) -> String:
	return String(w.data.get("eWeapon", w.id)) if w != null else ""


## AttackHit.timeout van het treffer-prefab (data/_components/AttackHit/<prefab>.json) [B].
static func hit_timeout(ref: String) -> float:
	var d := Data.component("AttackHit", Data.ref_name(ref))
	return float(d.get("timeout", 0.3))
