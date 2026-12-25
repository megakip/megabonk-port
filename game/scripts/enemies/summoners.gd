extends RefCounted
## Het spawnsysteem: SummonerController + de oproepers (doc 2 §2 en §5; alle regels [B] tenzij anders gemeld).
## Bron: N/SummonerController.c, N/BaseSummoner.c, N/EnemyCard.c, N/Summoners/StageSummoner.c, SwarmSummoner.c,
## SpecialSkeletonSummoner.c, ChallengeSummoner.c, N/Timelines/StageTimeline.c.
## De timers van de oproepers lopen in float32, net als in Unity (doc 2 §2.2: inkomen na 51 stappen = 1,02 s).

const Scaling := preload("res://scripts/enemies/enemy_scaling.gd")
const SpawnPos := preload("res://scripts/enemies/spawn_positions.gd")
const U := preload("res://scripts/enemies/enemy_util.gd")
const QUALITY := preload("res://scripts/core/quality.gd")   # LOW_END spawns_per_tick (E2, 24-10)

const MAX_ENEMIES_PER_SECOND := 500   # BaseSummoner.maxEnemiesPerSecond
const MAX_ENEMIES_PER_CYCLE := 200    # BaseSummoner.maxEnemiesPerCycle
const ELITE_CARD_WEIGHT := 0.04       # EnemyCard.RefreshWeightAndCost: EliteSpawnIncrease × 0,04
const CAP_REDUCTION := 0.25           # StageSummoner ctor capReduction
const SWARM_HP_MULT := 1.3            # SwarmSummoner ctor swarmHpMultiplier
const SWARM_SPEED_MULT := 1.2         # SwarmSummoner ctor swarmSpeedMultiplier
const BOSS_DEAD_GRACE := 10.0         # SummonerController.bossDeadGracePeriod

## MyRandom.random (System.Random zonder seed) en UnityEngine.Random worden hier beide m.enemy_rng: het eigen toeval van
## de vijanden (enemy_manager.gd, 19-10), zodat effecten en klanken (gedeeld toeval) de oproepers niet veranderen.
## De tik (elke vaste stap) is sinds Switch-test 4 goedkoper, met precies dezelfde uitkomst [A] (pc: tijdlijn ~7 -> ~2 µs,
## timers en interval per oproeper ~2 -> ~1 µs; de Switch ~6-8x): de vaste waarden van de tijdlijn één keer opgezocht,
## float32 via Vector2 in plaats van U.f32 (zelfde afronding, 4x goedkoper), de vaste stap één keer per fixed_delta en het
## interval van de stage-oproeper alleen opnieuw na Events.stats_changed. Naar Rust kan hij niet 1-op-1: elke tik vraagt
## PlayerStats, MyTime en de tijdlijn, en spawnt via GDScript.
## Switch-test 5 (24-10, stap E2): GetRandomCard zonder nieuwe Array (zelfde uitkomst, ook op de pc). Alleen LOW_END (Switch,
## -- --low-end; eigen keuze [A], minder nauwkeurig): een SpendCredits-ronde spawnt hoogstens Quality spawns_per_tick (8)
## vijanden per tik en per oproeper; is de ronde dan nog niet klaar, dan gaat dezelfde ronde de volgende tik verder (spend_more),
## met dezelfde tellers: de credits blijven staan, MAX_ENEMIES_PER_SECOND en MAX_ENEMIES_PER_CYCLE tellen door. Zo komt een golf
## van tot 200 vijanden (na een kill-golf) over ~25 tikken (0,5 s) binnen in plaats van in één tik (op de Switch 0,6-1,5 ms
## per spawn [A]: haperingen van 100-300 ms). Gevolg: in een golf komen vijanden tot ~0,5 s later, en het vijand-toeval
## (em.enemy_rng) komt in een andere volgorde; daarom op LOW_END eigen controlegetallen. Een nieuwe ronde (spend_timer) begint
## gewoon opnieuw (i = 0, zoals in het origineel na een volle ronde). Op de pc verandert er niets.


# ---------------------------------------------------------------------------------------------------------------------
class BaseSummoner:
	extends RefCounted
	var m: Node = null                 # EnemyManager
	var id := 0
	var credits := 0.0
	var cards: Array = []              # [{type, cost, weight, elite}] oplopend op kost
	var give_timer := 0.0
	var spend_timer := 0.0
	var enemies_this_second := 0
	var next_second := 0
	var slowmode := false
	var slow_mult := 1.0
	var slow_over := 0.0
	var wave_mode := false
	var wave_over := 0.0
	var wave_cards: Array = []
	var current_enemies: Array = []    # EEnemy-namen
	var spawned: Array = []            # slots van de laatste SpendCredits
	var name := "Base"
	var _fdt_key := -1.0               # MyTime.fixed_delta waarvoor _fdt geldt (tik)
	var _fdt := 0.0
	var _more := false                 # LOW_END (E2): de laatste SpendCredits-ronde had zijn tik-budget op en gaat verder
	var _more_i := 0                   # spawns van die ronde tot nu toe (MAX_ENEMIES_PER_CYCLE telt door)
	var _more_w := true                # use_weights van die ronde

	func _init(p_m: Node, p_id: int, enemies: Array) -> void:
		m = p_m
		id = p_id
		current_enemies = enemies.duplicate()
		_on_init()
		credits = get_initial_credits()
		cards = generate_cards(get_enemies())

	func _on_init() -> void:
		pass

	func get_enemies() -> Array:
		return current_enemies

	func get_summon_interval() -> float:
		return 1.0

	func get_base_credits_per_second() -> float:
		return 0.0

	func get_initial_credits() -> float:
		return 0.0

	func get_num_target_enemies() -> int:
		return 0

	func use_direction_bias() -> bool:
		return true

	func force_spawn() -> bool:
		return false

	func use_multiplier() -> bool:
		return true

	func tick_extra() -> void:
		pass

	## BaseSummoner.GetMultiplier
	func get_multiplier() -> float:
		return Scaling.summoner_multiplier() if use_multiplier() else 1.0

	## BaseSummoner.GenerateCards: per soort een normale kaart (kost creditCost, gewicht 1) en een elite-kaart
	## (kost ×2, gewicht EliteSpawnIncrease × 0,04), oplopend gesorteerd op kost.
	func generate_cards(enemies: Array) -> Array:
		var out: Array = []
		var esi := PlayerStats.get_stat("EliteSpawnIncrease")
		for en in enemies:
			var t = m.types.get_type(str(en))
			if t == null:
				continue
			out.append({"type": t, "cost": t.credit_cost, "weight": 1.0, "elite": false})
			out.append({"type": t, "cost": t.credit_cost * 2.0, "weight": esi * ELITE_CARD_WEIGHT * 1.0, "elite": true})
		out.sort_custom(func(a, b): return a["cost"] < b["cost"])
		return out

	## BaseSummoner.RefreshCardWeights (bij een wijziging van EliteSpawnIncrease; alleen `cards`)
	func refresh_card_weights() -> void:
		var esi := PlayerStats.get_stat("EliteSpawnIncrease")
		for c in cards:
			c["weight"] = esi * ELITE_CARD_WEIGHT if c["elite"] else 1.0

	## BaseSummoner.GetRandomCard: betaalbare kaarten; gewogen (MyRandom.NextDouble × som, de eerste waarvan de
	## opgetelde gewichten erboven komen), of zonder gewichten de duurste (bij gelijke kost de eerste).
	## Zonder een nieuwe Array (E2, 24-10): twee keer over de kaarten met dezelfde test, dezelfde optelvolgorde en dezelfde
	## worp; zelfde uitkomst.
	func get_random_card(use_weights: bool) -> Variant:
		var src: Array = wave_cards if wave_mode else cards
		var cr := credits
		if use_weights:
			var total := 0.0
			var last: Variant = null
			for c in src:
				if c["cost"] <= cr:
					total += c["weight"]
					last = c
			if last == null:
				return null
			var r: float = m.enemy_rng.randf() * total
			var acc := 0.0
			for c in src:
				if c["cost"] <= cr:
					acc += c["weight"]
					if acc > r:
						return c
			return last
		var best: Variant = null
		for c in src:
			if c["cost"] <= cr and (best == null or c["cost"] > best["cost"]):
				best = c
		return best

	## BaseSummoner.Tick (elke vaste stap)
	func tick() -> void:
		var now := MyTime.time
		if wave_mode and wave_over <= now:
			wave_mode = false
		var f := 1.0
		if slowmode:
			if slow_over <= now:
				slowmode = false
			else:
				f = slow_mult
		# Time.fixedDeltaTime = 2822399 / 141120000 (D/_settings/TimeManager.json) als float, × timeScale [A] keuze:
		# de breuk (0,019999992), niet 0,02f; voor de 0,5-s-timer van een zwerm 26 tikken in plaats van 25.
		# Eén keer per fixed_delta uitgerekend; Vector2(x, 0).x rondt af naar float32 zoals U.f32 (zelfde C++-omzetting).
		if MyTime.fixed_delta != _fdt_key:
			_fdt_key = MyTime.fixed_delta
			_fdt = U.f32(U.f32(U.UNITY_FIXED_DT) * (MyTime.fixed_delta / 0.02))
		var step := Vector2(f * _fdt, 0.0).x
		give_timer = Vector2(give_timer + step, 0.0).x
		spend_timer = Vector2(spend_timer + step, 0.0).x
		if give_timer >= 1.0:
			if not m.has_max_enemies():
				credits = U.f32(credits + get_base_credits_per_second() * get_multiplier())
			give_timer = 0.0
		if get_summon_interval() <= spend_timer:
			spend_credits(true)
			spend_timer = 0.0
		elif _more:
			spend_more()               # LOW_END (E2): de vorige ronde gaat verder
		if float(next_second) < now:
			enemies_this_second = 0
			next_second = int(ceilf(now)) + 1
		tick_extra()

	## BaseSummoner.SpendCredits: credits vóór de spawn aftrekken; een mislukte spawn kost ze toch.
	func spend_credits(use_weights: bool) -> void:
		spawned.clear()
		_spend(use_weights, 0)

	## LOW_END (E2): dezelfde ronde verder, met de teller van vorige tik.
	func spend_more() -> void:
		_spend(_more_w, _more_i)

	## Hoeveel spawns een ronde deze tik nog mag: -1 = onbeperkt (pc), anders Quality spawns_per_tick (LOW_END, E2).
	func _tick_cap() -> int:
		var v := int(QUALITY.value("spawns_per_tick", 0))
		return v if v > 0 else -1

	## De lus van SpendCredits vanaf spawn i0. Op de pc (cap -1) precies de lus van het origineel; op LOW_END stopt hij na
	## cap spawns vóór de volgende kaart (geen worp) en zet _more.
	func _spend(use_weights: bool, i0: int) -> void:
		var i := i0
		var cap := _tick_cap()
		_more = false
		while credits > 0.0 and enemies_this_second < MAX_ENEMIES_PER_SECOND and i < MAX_ENEMIES_PER_CYCLE:
			if m.has_max_enemies() and not force_spawn():
				break
			if cap == 0:
				_more = true
				_more_i = i
				_more_w = use_weights
				break
			var c: Variant = get_random_card(use_weights)
			if c == null:
				break
			credits = U.f32(credits - c["cost"])
			var flags := Scaling.FLAG_ELITE if c["elite"] else 0
			var s: int = m.spawn_from_summoner(c["type"], id, force_spawn(), flags, use_direction_bias())
			if s >= 0:
				spawned.append(s)
			enemies_this_second += 1
			i += 1
			if cap > 0:
				cap -= 1

	func set_slowmode(mult: float, duration: float) -> void:
		slowmode = true
		slow_mult = mult
		slow_over = MyTime.time + duration


# ---------------------------------------------------------------------------------------------------------------------
## De gewone stroom (doc 2 §2.3 en §2.4).
class StageSummoner:
	extends BaseSummoner
	var pool: Array = []          # EType's die nog bij de actieve lijst kunnen komen

	var _iv := -1.0               # GetSummonInterval van de vorige keer; -1 = opnieuw (Events.stats_changed)

	func _on_init() -> void:
		name = "Stage"
		Events.stats_changed.connect(_on_stats_changed)
		# ctor: elke EnemyData met (maps & kaart) == kaart en minStage <= S, min de startvijanden
		var mapflag: int = m.map_flag()
		var s := Scaling.stage_index()
		for t in m.types.types:
			if mapflag != 0 and (t.maps & mapflag) == mapflag and t.min_stage <= s:
				if not current_enemies.has(t.ename):
					pool.append(t)

	## GetBaseCreditsPerSecondUncapped: A × (t/60 × 0,5 + 1)
	func get_base_credits_uncapped() -> float:
		return PlayerStats.get_stat("EnemyAmountMultiplier") * (MyTime.stage_timer / 60.0 * 0.5 + 1.0)

	## GetBaseCreditsPerSecond: 0 zonder inkomen; ×0,25 als er al >= Doel vijanden van deze oproeper leven.
	func get_base_credits_per_second() -> float:
		if not is_gaining_credits():
			return 0.0
		var v := get_base_credits_uncapped()
		if m.get_enemies_from_summoner(id) >= get_num_target_enemies():
			v *= CAP_REDUCTION
		return v

	## GetNumTargetEnemies: round((clamp(t / stageDuration, 0, 1) × 200 + 5) × M × A); stageDuration = 600 (MapData)
	func get_num_target_enemies() -> int:
		var dur: float = m.map_stage_duration()
		var x := (clampf(MyTime.stage_timer / dur, 0.0, 1.0) * 200.0 + 5.0) * get_multiplier() \
				* PlayerStats.get_stat("EnemyAmountMultiplier")
		return U.round_even(x)

	## GetSummonInterval: 2 × clamp(1 − 0,5 D, 0,1, 2). D = PlayerStats Difficulty: alleen opnieuw als een stat veranderde
	## (PlayerStats zendt dan altijd stats_changed); de tik vraagt dit elke vaste stap.
	func get_summon_interval() -> float:
		if _iv < 0.0:
			_iv = 2.0 * clampf(1.0 - 0.5 * Scaling.difficulty(), 0.1, 2.0)
		return _iv

	func _on_stats_changed() -> void:
		_iv = -1.0

	## IsGainingCredits: alleen op het Kerkhof (Crypt, baszaal) onwaar [O] keuze: geen Kerkhof in deze fase → altijd waar
	func is_gaining_credits() -> bool:
		return true

	func use_direction_bias() -> bool:
		return true

	## AddEnemyToPoolAndPickNewCard: uniform uit de pool met creditCost <= cr/s × M × interval en canSpawnAfterTime < t.
	func add_enemy_to_pool_and_pick_new_card() -> Variant:
		var limit := get_base_credits_per_second() * get_multiplier() * get_summon_interval()
		var cand: Array = []
		for t in pool:
			if t.credit_cost <= limit and t.can_spawn_after < MyTime.stage_timer:
				cand.append(t)
		if cand.is_empty():
			return null
		var pick = cand[m.enemy_rng.randi_range(0, cand.size() - 1)]
		pool.erase(pick)
		current_enemies.append(pick.ename)
		cards = generate_cards(current_enemies)
		return pick


# ---------------------------------------------------------------------------------------------------------------------
## Zwerm (event en eindzwerm, doc 2 §2.5 en §5.3).
class SwarmSummoner:
	extends BaseSummoner
	var final_swarm_enemies: Array = ["Ghost"]   # ctor: [EEnemy 16]
	var ghost_tier := 0
	var has_swapped_enemy := false

	func _on_init() -> void:
		name = "Swarm"

	func get_enemies() -> Array:
		return final_swarm_enemies if m.is_final_swarm() else current_enemies

	func get_summon_interval() -> float:
		return 0.5

	## GetBaseCreditsPerSecond: Doel × ongewogen gemiddelde creditCost × 0,05 (×M komt in Tick)
	func get_base_credits_per_second() -> float:
		var sum := 0.0
		var n := 0
		for en in current_enemies:
			var t = m.types.get_type(str(en))
			if t:
				sum += t.credit_cost
				n += 1
		if n == 0:
			return 0.0
		return float(get_num_target_enemies()) * (sum / float(n)) * 0.05

	## GetNumTargetEnemies: eindzwerm round(M × (clamp(2,5 F, 0, max) + 50)); event round((D + 1) × (S × 65 + 240))
	func get_num_target_enemies() -> int:
		var v: float
		if m.is_final_swarm():
			v = get_multiplier() * (clampf(MyTime.final_swarm_timer * 2.5, 0.0, float(m.get_num_max_enemies())) + 50.0)
		else:
			v = (Scaling.difficulty() + 1.0) * float(Scaling.stage_index() * 65 + 240)
		return U.round_even(v)

	## TickExtra: menu-wissels in de eindzwerm (F > 60 GreaterGhost, > 360 GhostPurple, > 720 GhostRed)
	func tick_extra() -> void:
		var fst := MyTime.final_swarm_timer
		if fst > 60.0 and ghost_tier == 0:
			cards = generate_cards(["GreaterGhost"])
			ghost_tier = 1
		if fst > 360.0 and ghost_tier == 1:
			cards = generate_cards(["GhostPurple"])
			ghost_tier = 2
		if fst > 720.0 and ghost_tier == 2:
			cards = generate_cards(["GhostRed"])
			ghost_tier = 3

	## SwarmSummoner.SpendCredits: maximum één keer vooraf; stopt bij een mislukte spawn; snelheid ×1,2 en HP ×1,3.
	## LOW_END (E2): zie BaseSummoner._spend; een ronde die verder gaat kijkt het maximum niet opnieuw na (dat deed de
	## ronde aan het begin; een spawn boven het maximum mislukt en stopt de ronde, zoals hier al).
	func spend_credits(use_weights: bool) -> void:
		spawned.clear()
		_more = false
		if m.has_max_enemies():
			return
		_spend(use_weights, 0)

	func _spend(use_weights: bool, i0: int) -> void:
		var i := i0
		var cap := _tick_cap()
		_more = false
		while credits > 0.0 and enemies_this_second < MAX_ENEMIES_PER_SECOND and i < MAX_ENEMIES_PER_CYCLE:
			if cap == 0:
				_more = true
				_more_i = i
				_more_w = use_weights
				break
			var c: Variant = get_random_card(use_weights)
			if c == null:
				break
			credits = U.f32(credits - c["cost"])
			var flags := Scaling.FLAG_ELITE if c["elite"] else 0
			var s: int = m.spawn_from_summoner(c["type"], id, false, flags, use_direction_bias())
			if s < 0:
				break
			m.set_speed_multiplier(s, SWARM_SPEED_MULT)
			m.set_swarm_multiplier_hp(s, SWARM_HP_MULT)
			spawned.append(s)
			enemies_this_second += 1
			i += 1
			if cap > 0:
				cap -= 1


# ---------------------------------------------------------------------------------------------------------------------
## Gouden en XP-skelet elke 100 s (doc 2 §2.5).
class SpecialSkeletonSummoner:
	extends BaseSummoner

	func _on_init() -> void:
		name = "SpecialSkeleton"

	func get_enemies() -> Array:
		return ["GoldenSkeleton", "XpSkeleton"]

	func get_initial_credits() -> float:
		return 1000.0

	func get_summon_interval() -> float:
		return 100.0

	func use_multiplier() -> bool:
		return false

	func force_spawn() -> bool:
		return true

	func use_direction_bias() -> bool:
		return false   # wordt niet gelezen: SpendCredits zet de bias zelf aan

	## SpecialSkeletonSummoner.SpendCredits: één kaart (gewogen), SpawnEnemy(force, vlag None, bias aan), geen kosten.
	func spend_credits(_use_weights: bool) -> void:
		spawned.clear()
		var c: Variant = get_random_card(true)
		if c == null:
			return
		var s: int = m.spawn_from_summoner(c["type"], id, true, 0, true)
		if s >= 0:
			spawned.append(s)


# ---------------------------------------------------------------------------------------------------------------------
## Challenge-altaar: eenmalig, niet getickt (doc 2 §2.5).
class ChallengeSummoner:
	extends BaseSummoner
	var enemy_pool: Array = []
	var pos := Vector3.ZERO

	func _on_init() -> void:
		name = "Challenge"
		# Init: een eerste Random(3, 5) × basis-inkomen; 1 soort met creditCost <= dat × 0,5 (kaart en stage)
		var first := _credits_roll()
		var mapflag: int = m.map_flag()
		var s := Scaling.stage_index()
		var cand: Array = []
		for t in m.types.types:
			if mapflag != 0 and (t.maps & mapflag) == mapflag and t.min_stage <= s and t.credit_cost <= first * 0.5:
				cand.append(t.ename)
		if not cand.is_empty():
			current_enemies = [cand[m.enemy_rng.randi_range(0, cand.size() - 1)]]

	func _credits_roll() -> float:
		var ss = m.summoner_controller.stage_summoner if m.summoner_controller else null
		var base: float = ss.get_base_credits_uncapped() if ss else (MyTime.stage_timer / 60.0 * 0.5 + 1.0)
		return m.enemy_rng.randf_range(3.0, 5.0) * base

	func get_initial_credits() -> float:
		return _credits_roll()

	func force_spawn() -> bool:
		return true

	func use_direction_bias() -> bool:
		return false

	## SpawnEnemies(onlyElites, pos) → SpendCredits(!onlyElites): rond het altaar (0 tot 8, 50 pogingen), vlag Challenge.
	func spawn_enemies(only_elites: bool, p_pos: Vector3) -> Array:
		pos = p_pos
		var out: Array = []
		var use_weights := not only_elites
		var guard := 0
		while credits > 0.0 and guard < 500:
			guard += 1
			var c: Variant = get_random_card(use_weights)
			if c == null:
				break
			credits = U.f32(credits - c["cost"])
			var p: Vector3 = m.spawn_positions.get_spawn_position_around(pos, 0.0, 8.0, 50)
			if SpawnPos.is_invalid(p):
				p = pos
			var flags := Scaling.FLAG_CHALLENGE + (Scaling.FLAG_ELITE if c["elite"] else 0)
			var s: int = m.spawn_slot(c["type"], p, id, true, flags, true, 1.0)
			if s >= 0:
				out.append(s)
		return out


# ---------------------------------------------------------------------------------------------------------------------
## SummonerController (doc 2 §2.1, §2.4, §5.1–5.3).
class Controller:
	extends RefCounted
	var m: Node = null
	var stage_summoner: StageSummoner = null
	var special_skeleton: SpecialSkeletonSummoner = null
	var swarm_summoner: SwarmSummoner = null
	var final_swarm_summoner: SwarmSummoner = null
	var summoners: Array = []
	var id := 0
	var current_timeline_event := -1
	var timeline := {}
	var last_added_new_enemy_time := 0.0
	var had_event_this_tick := false
	var swarm_over_at := 0.0
	var miniboss_count := 0
	var miniboss_pool: Array = []
	var is_final_swarm_started := false
	var is_final_boss_dead := false
	var log_cb: Callable
	# vaste waarden van de tijdlijn (de tik las ze elke vaste stap uit de Dictionary)
	var _tl_stage_time := 600.0
	var _tl_events: Array = []
	var _tl_check_iv := 60.0
	var _ev_for := -2                  # current_timeline_event waarvoor _ev_t geldt
	var _ev_t := INF                   # starttijd van het volgende event (INF = geen)

	func _init(p_m: Node, p_timeline: Dictionary, final_boss_stage: bool) -> void:
		m = p_m
		timeline = p_timeline
		_tl_stage_time = float(timeline.get("stageTime", 600.0))
		_tl_events = timeline.get("events", [])
		_tl_check_iv = float(timeline.get("checkNewEnemyInterval", 60.0))
		if not final_boss_stage:
			stage_summoner = StageSummoner.new(m, id, timeline.get("startEnemies", []))
			id += 1
			special_skeleton = SpecialSkeletonSummoner.new(m, id, [])
			id += 1
			summoners.append(stage_summoner)
			summoners.append(special_skeleton)

	func _log(s: String) -> void:
		if log_cb.is_valid():
			log_cb.call(s)

	func stage_time() -> float:
		# GetStageTime: stageTime (600 in de eindbaas-stage; 600 in de Kerkhof-baszaal)
		if Run.final_boss_stage:
			return 600.0
		return _tl_stage_time

	## SummonerController.Tick: TickTimeline, dan elke oproeper
	func tick() -> void:
		tick_timeline()
		for s in summoners.duplicate():
			s.tick()

	## TickTimeline
	func tick_timeline() -> void:
		had_event_this_tick = false
		var t := MyTime.stage_timer
		if stage_time() <= t and not is_final_swarm_started:
			is_final_swarm_started = true
			try_stop_summoners()
			final_swarm_summoner = SwarmSummoner.new(m, id, ["Ghost"])
			id += 1
			summoners.append(final_swarm_summoner)
			MyTime.final_swarm_running = true
			Events.final_swarm_started.emit()
			_log("final swarm")
		if Run.final_boss_stage:
			return
		if is_final_swarm_started or is_final_boss_dead:
			return
		if swarm_summoner != null and swarm_over_at <= MyTime.stage_timer:
			summoners.erase(swarm_summoner)
			swarm_summoner = null
			_log("swarm over")
		# de starttijd van het volgende event alleen opnieuw als er een event begon
		if _ev_for != current_timeline_event:
			_ev_for = current_timeline_event
			var nx := current_timeline_event + 1
			_ev_t = INF
			if nx < _tl_events.size():
				var ev0: Dictionary = _tl_events[nx]
				_ev_t = float(U.round_even(float(ev0.get("timeMinutes", 0.0)) * 60.0))
		if _ev_t <= MyTime.stage_timer:
			start_event(current_timeline_event + 1)
			had_event_this_tick = true
		if _tl_check_iv + last_added_new_enemy_time <= MyTime.stage_timer:
			try_add_new_enemy_card()

	## TryAddNewEnemyCard: lastAdded = round(t); overgeslagen bij een event in deze tik, eindzwerm of event-zwerm.
	func try_add_new_enemy_card() -> void:
		last_added_new_enemy_time = float(U.round_even(MyTime.stage_timer))
		if had_event_this_tick or is_final_swarm_started or swarm_summoner != null:
			_log("new enemy attempt skipped")
			return
		if stage_summoner == null:
			return
		var t = stage_summoner.add_enemy_to_pool_and_pick_new_card()
		if t == null:
			_log("new enemy attempt: no candidate")
			return
		# golf: 30 s (checkNewEnemyInterval × 0,5 op MyTime.time) alleen de nieuwe soort
		stage_summoner.wave_mode = true
		stage_summoner.wave_over = float(timeline.get("checkNewEnemyInterval", 60.0)) * 0.5 + MyTime.time
		stage_summoner.wave_cards = stage_summoner.generate_cards([t.ename])
		_log("new enemy " + t.name)
		m.emit_signal("new_enemy_type", t.name)

	## StartEvent: EMiniBoss of ESwarm (EAddEnemyCard gooit in het origineel een fout)
	func start_event(i: int) -> void:
		current_timeline_event = i
		var ev: Dictionary = timeline.get("events", [])[i]
		match str(ev.get("eTimelineEvent", "")):
			"ESwarm":
				event_swarm(ev)
			"EMiniBoss":
				event_miniboss(ev)
			_:
				push_warning("Enemies: tijdlijn-event %s wordt niet ondersteund (ook niet in het origineel)" % ev)

	func event_swarm(ev: Dictionary) -> void:
		swarm_summoner = SwarmSummoner.new(m, id, ev.get("enemies", []))
		id += 1
		summoners.append(swarm_summoner)
		var dur := float(ev.get("duration", 30.0))
		if stage_summoner:
			stage_summoner.set_slowmode(0.0, dur)
		swarm_over_at = float(U.round_even(float(ev.get("timeMinutes", 0.0)) * 60.0)) + dur - 1.0
		_log("swarm " + str(ev.get("enemies", [])))
		m.emit_signal("swarm_started")

	## EventMiniboss: willekeurig uit de pool (leeg = opnieuw vullen), bossCurses + 1 stuks op 15 van het middelpunt,
	## vlag SummonerMiniboss; daarna slowmode ×0,25 voor 20 s en minibossCount + 1.
	func event_miniboss(_ev: Dictionary) -> void:
		if miniboss_pool.is_empty():
			miniboss_pool = timeline.get("minibosses", []).duplicate()
		if miniboss_pool.is_empty():
			return
		var k: int = m.enemy_rng.randi_range(0, miniboss_pool.size() - 1)
		var en := str(miniboss_pool[k])
		miniboss_pool.remove_at(k)
		var t = m.types.get_type(en)
		if t == null:
			push_warning("Enemies: minibaas %s onbekend" % en)
			return
		var n: int = m.boss_curses() + 1
		for _j in n:
			var p: Vector3 = m.spawn_positions.get_spawn_position_biased(m.spawn_positions.get_bias(), 50, 15.0)
			if SpawnPos.is_invalid(p):
				p = m.player_feet()
			var s: int = m.spawn_boss(t, id, Scaling.FLAG_SUMMONER_MINIBOSS, p, 1.0)
			if s < 0:
				push_error("Boss is null, failed to spawn miniboss")
			else:
				_log("miniboss hp %.0f" % m.max_hp[s])
		if stage_summoner:
			stage_summoner.set_slowmode(0.25, 20.0)
			miniboss_count += 1
		_log("miniboss " + t.name)
		m.emit_signal("miniboss_spawned", t.name)

	## SpawnStageBoss(pos): slowmode ×0,5 30 s vóór het spawnen; stuk i op vorige + 7 × XZ(insideUnitSphere).
	func spawn_stage_boss(pos: Vector3) -> Array:
		if stage_summoner:
			stage_summoner.set_slowmode(0.5, 30.0)
		var bt = m.types.get_type(Data.ref_name(str(timeline.get("boss", ""))))
		var out: Array = []
		if bt == null:
			push_warning("Enemies: geen stage-baas in de tijdlijn")
			return out
		var p := pos
		var n: int = m.boss_curses() + 1
		for _j in n:
			var r := _inside_unit_sphere(m.enemy_rng)
			p += Vector3(r.x, 0.0, r.z) * 7.0
			var g: float = m.ground_at(p.x, p.z)
			var sp := Vector3(p.x, g if not is_nan(g) else p.y, p.z)
			var s: int = m.spawn_boss(bt, -1, Scaling.FLAG_STAGE_BOSS, sp, 1.0)
			if s >= 0:
				out.append(s)
		_log("stage boss " + bt.name + " x" + str(out.size()))
		return out

	static func _inside_unit_sphere(r: RandomNumberGenerator) -> Vector3:
		while true:
			var v := Vector3(r.randf_range(-1, 1), r.randf_range(-1, 1), r.randf_range(-1, 1))
			if v.length_squared() <= 1.0:
				return v
		return Vector3.ZERO

	## OnBossDied (InteractableBossSpawner.A_BossDefeated): oproepers stoppen; klok naar T − 10 als hij eerder stond.
	func on_boss_died() -> void:
		try_stop_summoners()
		is_final_boss_dead = true
		var mx := stage_time()
		if MyTime.stage_timer < mx - BOSS_DEAD_GRACE:
			MyTime.stage_timer = mx - BOSS_DEAD_GRACE
		_log("boss died → stage timer %.1f" % MyTime.stage_timer)

	## TryStopSummoners: alle oproepers weg (bestaande vijanden blijven)
	## Gebeurt maar één keer (areSummonersDestroyed): na de start van de eindzwerm stopt een dode baas die niet meer.
	func try_stop_summoners() -> void:
		if summoners_destroyed:
			return
		summoners_destroyed = true
		summoners.clear()

	var summoners_destroyed := false

	## StopFinalSwarm (dode code in het origineel, voor de volledigheid)
	func stop_final_swarm() -> void:
		if final_swarm_summoner:
			summoners.erase(final_swarm_summoner)
			final_swarm_summoner = null
		is_final_swarm_started = false
		MyTime.final_swarm_running = false
