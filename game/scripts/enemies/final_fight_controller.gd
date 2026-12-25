extends Node
## Het eindgevecht (FinalFightController) [B] C/_global/FinalFightController.c; doc 7 §5.1 en §5.4–§5.8.
##  - SpawnBoss (door de cinematic, t = 7,0 s): de baas van stage 3 (StageData.stageTimeline.boss: Ent3 op Bos)
##    op de grond onder BossSpawnPoint + omhoog (RayToGround 10), wave 0, vlaggen FinalBoss + StageBoss (36),
##    opkomen 3,5 s (teleportTime). Wapens afnemen vanaf +4 s, orbs: Shooty +15 s, Following +30 s, Bleed +45 s;
##    handlangers 60 s na de baas.
##  - Elke vaste stap zolang de baas leeft: genezen door pylonen (elke 0,5 s), SpecialAttacks (orbs en
##    handlangers), wapens afnemen (elke 3 s, numWeaponsToTake pogingen).
##  - OnEnemyDamage: fase 1/2/3 bij 75/50/25 % HP → StartPylons (baas onkwetsbaar, 3 van de 11 pylonen).
##  - Alle actieve pylonen geladen: baas weer kwetsbaar, één wapen terug.
##  - Baas uit het spel: pylonen weg, handlangers dood, alle wapens aan, klok naar 600 − 10, A_BossDefeated;
##    de cinematic zet 10 s later het eindportaal aan.
## Wordt gemaakt door de eindbaas-stage (scripts/stage/final_boss_stage.gd).

signal boss_released

const Scaling := preload("res://scripts/enemies/enemy_scaling.gd")
const Orb := preload("res://scripts/enemies/boss_orb.gd")
const SFX := preload("res://scripts/audio/sfx.gd")

const WEAPON_TAKE_INTERVAL := 3.0      # ctor weaponTakeInterval [B]
const HEAL_INTERVAL := 0.5             # ctor healInterval [B]
const BOSS_DEAD_GRACE := 10.0          # ctor bossDeadGracePeriod [B]
const GOON_SPAWN_INTERVAL := 60.0      # ctor goonSpawnInterval [B]
const BOSS_TELEPORT_TIME := 3.5        # SpawnBoss [B]
const FIRST_WEAPON_TAKE := 4.0         # SpawnBoss: takeWeaponAtTime = nu + 4 [B]
const FIRST_FOLLOWING := 30.0          # [B]
const FIRST_SHOOTY := 15.0             # [B]
const FIRST_BLEED := 45.0              # [B]
const HEAL_PER_MINUTE := 0.023         # PylonHealing: maxHp × 0,023 / 60 × 0,5 × pylons.Length [B]
const GOON_SPEED := 0.6                # [B]
const GOON_HP := 0.06                  # [B]
const NUM_PYLONS_ACTIVE := 3           # StartPylons: 3 willekeurige [B]

var stage: Node = null
var map: Node = null
var em: Node = null
var boss_id := -1
var boss_type = null
var display_name := ""                 # voor de HUD (Events.boss_spawned(self))
var current_phase := 0
var is_fighting := false
var defeated := false
var pylons: Array = []                 # BossPylon-gedrag (scripts/enemies/boss_pylon.gd), volgorde van de scène
var active_pylons: Array = []
var goons: Array = []                  # ids
var num_weapons_to_take := 0
var num_weapons_taken := 0
var take_weapon_at := 0.0
var next_heal := 0.0
var next_orbs_following := 0.0
var next_orbs_shooty := 0.0
var next_orbs_bleed := 0.0
var goons_dead_at := 0.0
var log_lines: Array = []              # voor de autotest
var _last_hp := -1.0


func setup(p_stage: Node) -> void:
	stage = p_stage
	map = stage.map
	em = stage.enemies
	if map and "pylon_behaviours" in map:
		for b in map.pylon_behaviours:
			if b:
				pylons.append(b)
				b.charged.connect(_on_pylon_charged)
	if em:
		em.enemy_released.connect(_on_enemy_released)
	Events.enemy_damaged.connect(_on_enemy_damaged)
	Events.player_died.connect(_on_player_died)


func _log(s: String) -> void:
	log_lines.append("%.1f %s" % [MyTime.time, s])
	if Run.autotest:
		print("FINALFIGHT ", s)


## SpawnBoss [B]
func spawn_boss() -> void:
	if em == null or boss_id >= 0:
		return
	var tl: Dictionary = stage.stage_data.get("stageTimeline", {})
	boss_type = em.types.get_type(Data.ref_name(str(tl.get("boss", ""))))
	if boss_type == null:
		push_warning("FinalFight: geen baas in de tijdlijn van stage 3")
		return
	var sp: Vector3 = map.boss_spawn_point if map and "boss_spawn_point" in map else Vector3(0, 33, 0)
	# RaycastUtility.RayToGround(punt + omhoog, 10): de grond onder het punt [A] (hier het hoogteraster)
	var g: float = map.ground_height(sp.x, sp.z) if map else NAN
	var p := Vector3(sp.x, g if not is_nan(g) else sp.y, sp.z)
	var s: int = em.spawn_boss(boss_type, 0, Scaling.FLAG_FINAL_BOSS | Scaling.FLAG_STAGE_BOSS, p, 1.0)
	if s < 0:
		push_error("FinalFight: de eindbaas kon niet verschijnen")
		return
	boss_id = em.slot_to_id(s)
	em.set_teleport_time(boss_id, BOSS_TELEPORT_TIME)
	display_name = Data.text("Enemies/" + boss_type.ename, boss_type.ename)
	var now := MyTime.time
	num_weapons_to_take = Run.inventory.weapons.size() if Run.inventory else 0
	take_weapon_at = now + FIRST_WEAPON_TAKE
	next_orbs_following = now + FIRST_FOLLOWING
	next_orbs_shooty = now + FIRST_SHOOTY
	next_orbs_bleed = now + FIRST_BLEED
	goons_dead_at = now
	next_heal = now
	is_fighting = true
	Events.boss_spawned.emit(self)
	_emit_hp()
	_log("boss %s hp %.0f weapons %d" % [boss_type.name, em.get_max_hp(boss_id), num_weapons_to_take])


func boss_alive() -> bool:
	return boss_id >= 0 and em != null and em.is_alive(boss_id)


# ================================================================ vaste stap

## FixedUpdate [B]
func _physics_process(_d: float) -> void:
	if MyTime.paused or not is_fighting or not boss_alive():
		return
	if em.get_hp(boss_id) <= 0.0:
		return
	var now := MyTime.time
	_pylon_healing(now)
	_special_attacks(now)
	if num_weapons_taken < num_weapons_to_take and take_weapon_at <= now:
		take_weapon_at = now + WEAPON_TAKE_INTERVAL
		_take_weapon()
		num_weapons_taken += 1
	_emit_hp()


## PylonHealing: + round(maxHp × 0,023 / 60 × 0,5 × 11) elke 0,5 s zolang er een actieve pylon is [B]
func _pylon_healing(now: float) -> void:
	if next_heal > now:
		return
	next_heal = now + HEAL_INTERVAL
	if active_pylons.is_empty():
		return
	var mx: float = em.get_max_hp(boss_id)
	if em.get_hp(boss_id) < mx:
		var amount := roundi(mx * HEAL_PER_MINUTE / 60.0 * HEAL_INTERVAL * float(pylons.size()))
		em.heal(boss_id, amount)


## SpecialAttacks: drie orb-klokken en de handlangers [B]
func _special_attacks(now: float) -> void:
	var t := 45.0 - float(current_phase) * 6.0
	if next_orbs_following < now:
		_spawn_orbs(Orb.Kind.FOLLOWING)
		next_orbs_following = now + em.enemy_rng.randf_range(t * 0.6, t * 1.4)   # eigen toeval (EnemyManager)
	if next_orbs_shooty < now:
		_spawn_orbs(Orb.Kind.SHOOTY)
		next_orbs_shooty = now + em.enemy_rng.randf_range(t * 0.6, t * 1.4)
	if next_orbs_bleed < now:
		_spawn_orbs(Orb.Kind.BLEED)
		next_orbs_bleed = now + em.enemy_rng.randf_range(t * 0.6, t * 1.4)
	if GOON_SPAWN_INTERVAL + goons_dead_at < now and goons.is_empty():
		_spawn_goons()


## GetNumOrbs: min(3, fase + 1) [B]
func get_num_orbs() -> int:
	return mini(3, current_phase + 1)


## SpawnOrbsFollowing / Shooty / Bleed: n orbs op de baas, Set(fase, n, i) [B]
func _spawn_orbs(kind: int) -> void:
	var n := get_num_orbs()
	var s: int = em.id_to_slot(boss_id)
	if s < 0:
		return
	var c: Vector3 = em.center_of_slot(s)
	for i in n:
		var o := Node3D.new()
		o.set_script(Orb)
		o.name = "BossOrb"
		stage.add_child(o)
		o.global_position = c
		o.setup(kind, em, boss_id, current_phase, n, i)
	if kind == Orb.Kind.SHOOTY:
		SFX.play_lin("Magic_Spells_CastLong_Combo_WaterCombo02", 0.35)   # ShootyOrbSpawn [B]
	_log("orbs %s x%d (fase %d)" % [["following", "shooty", "bleed"][kind], n, current_phase])


## SpawnGoons: fase + 2 stuks van de stage-1-baas, geen vlag, geen aanvallen, snelheid × 0,6, HP 6 % van de baas [B]
func _spawn_goons() -> void:
	var stages: Array = Run.map_data().get("stages", [])
	if stages.is_empty():
		return
	var sd: Dictionary = Data.ref(stages[0])
	var tl: Dictionary = sd.get("stageTimeline", {})
	var t = em.types.get_type(Data.ref_name(str(tl.get("boss", ""))))
	if t == null:
		return
	var mx: float = em.get_max_hp(boss_id) * GOON_HP
	for _i in current_phase + 2:
		var s: int = em.spawn_from_summoner(t, 0, true, 0, true)
		if s < 0:
			continue
		var id: int = em.slot_to_id(s)
		em.disable_special_attacks(id)
		em.set_speed_multiplier_id(id, GOON_SPEED)
		em.set_miniboss_goon(id, mx)
		goons.append(id)
	_log("goons x%d hp %.0f" % [goons.size(), mx])


# ================================================================ fasen en pylonen

## OnEnemyDamage: na elke klap op de baas, als hij nog leeft [B]
func _on_enemy_damaged(id: int, _amount: float, _crit: bool) -> void:
	if id != boss_id or not is_fighting or em == null:
		return
	var hp: float = em.get_hp(boss_id)
	if hp <= 0.0:
		return
	var r: float = hp / maxf(em.get_max_hp(boss_id), 1.0)
	if current_phase <= 2 and r <= 0.25:
		current_phase = 3
	elif current_phase <= 1 and r <= 0.5:
		current_phase = 2
	elif current_phase == 0 and r <= 0.75:
		current_phase = 1
	else:
		return
	_start_pylons()


## StartPylons: onkwetsbaar (wist debuffs), 3 willekeurige pylonen van de 11 [B]
func _start_pylons() -> void:
	em.make_invulnerable(boss_id, true)
	active_pylons.clear()
	var idx: Array = []
	for i in pylons.size():
		idx.append(i)
	for _k in mini(NUM_PYLONS_ACTIVE, idx.size()):
		var j: int = em.enemy_rng.randi_range(0, idx.size() - 1)
		active_pylons.append(pylons[idx[j]])
		idx.remove_at(j)
	for p in active_pylons:
		p.set_boss(boss_id)
	SFX.play_lin("PylonsSpawn", 0.5)
	Events.popup_text.emit("Pylons!", em.center_of_slot(em.id_to_slot(boss_id)) + Vector3.UP * 8.0, Color(0.3, 1.0, 1.0))
	_log("fase %d: pylonen %s" % [current_phase, str(active_pylons.map(func(p: Node) -> String: return str(p.target.name)))])


func pylons_active() -> bool:
	return not active_pylons.is_empty() and boss_alive()


## OnPylonCharged: van de lijst; alle klaar → kwetsbaar en één wapen terug [B]
func _on_pylon_charged(pylon: Node) -> void:
	active_pylons.erase(pylon)
	_log("pylon geladen %s (nog %d)" % [pylon.target.name, active_pylons.size()])
	if active_pylons.is_empty() and boss_alive():
		em.make_invulnerable(boss_id, false)
		_give_weapon_back()


# ================================================================ wapens

## TakeWeapon: het laatste ingeschakelde wapen, behalve het eerste (index 0) [B]
func _take_weapon() -> void:
	if Run.inventory == null:
		return
	var ws: Array = Run.inventory.weapons
	var i := ws.size() - 1
	while i > 0:
		var w = ws[i]
		if w.enabled:
			w.enabled = false
			_show_runtime(w, false)
			_fly_icon(w, true)
			_log("wapen afgenomen: %s" % w.id)
			return
		i -= 1


## GiveWeaponBack: het eerste uitgeschakelde wapen [B]
func _give_weapon_back() -> void:
	if Run.inventory == null:
		return
	for w in Run.inventory.weapons:
		if not w.enabled:
			w.enabled = true
			_show_runtime(w, true)
			_fly_icon(w, false)
			_log("wapen terug: %s" % w.id)
			return


func _all_weapons_on() -> void:
	if Run.inventory == null:
		return
	for w in Run.inventory.weapons:
		w.enabled = true
		_show_runtime(w, true)
	Events.stats_changed.emit()


## WeaponInventory.ToggleWeapon: een aura (altijd zichtbaar rond de speler) gaat mee uit en aan [A]
func _show_runtime(w, on: bool) -> void:
	var rt: Variant = w.runtime
	if rt is Node3D and is_instance_valid(rt) and (rt as Node).has_method("constant_tick"):
		(rt as Node3D).visible = on


## EffectManager.TakeItem / GiveItem: het icoon vliegt van de speler naar de baas (of verschijnt bij de speler) [A]
func _fly_icon(w, take: bool) -> void:
	Events.stats_changed.emit()
	var p: Node3D = stage.player if stage else null
	if p == null:
		return
	var icon_path := ""
	if "icon" in w and str(w.icon) != "":
		icon_path = str(w.icon)
	var spr := Sprite3D.new()
	spr.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	spr.no_depth_test = true
	spr.pixel_size = 0.02
	if icon_path != "" and ResourceLoader.exists(icon_path):
		spr.texture = load(icon_path)
	stage.add_child(spr)
	var from := p.global_position + Vector3.UP * 2.0
	spr.global_position = from
	var tw := spr.create_tween()
	if take and boss_alive():
		var to: Vector3 = em.center_of_slot(em.id_to_slot(boss_id))
		tw.tween_property(spr, "global_position", to, 1.0).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
		Events.popup_text.emit("Weapon stolen!", from + Vector3.UP, Color(1, 0.35, 0.35))
	else:
		spr.scale = Vector3.ONE * 0.2
		tw.tween_property(spr, "scale", Vector3.ONE * 1.5, 0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_interval(0.5)
		Events.popup_text.emit("Weapon returned!", from + Vector3.UP, Color(0.4, 1, 0.4))
	tw.tween_property(spr, "modulate:a", 0.0, 0.3)
	tw.tween_callback(spr.queue_free)


## OnPlayerDied: alle wapens aan [B]
func _on_player_died() -> void:
	_all_weapons_on()


# ================================================================ einde

## OnEnemyReleasedFromPool [B]
func _on_enemy_released(id: int, _pos: Vector3) -> void:
	if goons.has(id):
		goons.erase(id)
		if goons.is_empty():
			goons_dead_at = MyTime.time
	if id != boss_id or defeated:
		return
	defeated = true
	is_fighting = false
	for p in active_pylons:
		p.despawn()
	active_pylons.clear()
	for g in goons.duplicate():
		em.kill(g)
	goons.clear()
	_all_weapons_on()
	var timer_before := MyTime.stage_timer
	# SummonerController.OnBossDied doet in het origineel A_BossDefeated: klok naar GetStageTime() − 10 (600 − 10) [B]
	if em.summoner_controller:
		em.summoner_controller.on_boss_died()
	elif MyTime.stage_timer < 600.0 - BOSS_DEAD_GRACE:
		MyTime.stage_timer = 600.0 - BOSS_DEAD_GRACE
	# GameManager.OnStageBossDied in de eindbaas-map: alle vijanden dood [B]/[A]
	em.kill_all("Unkown")
	Events.boss_health_changed.emit(0.0, 1.0, display_name)
	Events.boss_cleared.emit()
	Events.boss_defeated.emit(true)
	_log("baas verslagen (stage-klok was %.1f)" % timer_before)
	boss_released.emit()


func _emit_hp() -> void:
	if not boss_alive():
		return
	var cur: float = em.get_hp(boss_id)
	if cur != _last_hp:
		_last_hp = cur
		Events.boss_health_changed.emit(cur, em.get_max_hp(boss_id), display_name)
