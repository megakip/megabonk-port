extends Node
## De eigen klok van Megabonk (MyTime, doc 6 §4.1-4.2).
## - time/delta lopen per beeld (_process), staan stil bij pauze en volgen time_scale.
## - tick telt per niet-gepauzeerde natuurkundestap (50/s; met de tijdstap hz/s, zie hieronder) en vuurt Events.tick.
## - Pauzeren = paused + de SceneTree pauzeren (Godot stopt dan de natuurkunde, net als
##   Physics.simulationMode = Script in het origineel) + Events.pause_changed.
## - De stage-klokken lopen pas als start_stage_timers() is aangeroepen (na het aankomst-portaal).

var time := 0.0             # MyTime.time: nooit teruggezet (doc 3 §1.2)
var delta := 0.0            # MyTime.deltaTime
var fixed_delta := 0.0      # MyTime.fixedDeltaTime
var tick := 0               # reset bij een nieuwe stage
var unpause_tick := 0
var paused := false
var time_scale := 1.0
var _scale_left := 0.0

# ---- Tijdstap (Switch-test 7, plan30 stap T1; EIGEN TOEVOEGING, alleen LOW_END). Het origineel en de pc tikken 50 keer per
# seconde [B]. Op de Switch kan de natuurkunde op 30 Hz (Quality-sleutel "physics_hz", debug-menu tab Beeld): 1 tik per beeld
# bij een plafond van 30 fps. Gezet bij het opstarten en aan het begin van elke run (on_new_run), dus nooit midden in een run;
# `-- --tick-hz N` gaat voor de sleutel (tests en metingen, ook op de pc). Afspraak C-T1: tick_k, tick_dt en n50 veranderen
# alleen op een tikgrens, en n50 is aan het begin van elke tik bijgewerkt (MyTime tikt als eerste: process_physics_priority
# -100). Op 50 Hz precies 1,0 / 0,02 / 1: alles bit voor bit zoals eerst.
const QUALITY := preload("res://scripts/core/quality.gd")
const HZ_MIN := 25         # n50 blijft 1 of 2 (nooit 0)
const HZ_MAX := 50
var hz := 50               # natuurkunde-tikken per seconde (= Engine.physics_ticks_per_second)
var tick_k := 1.0          # 50 / hz: wat per 50 Hz-tik gaat (een afstand, een remming) maal tick_k = per echte tik
var tick_dt := 0.02        # 1 / hz: de duur van een echte tik in s (op 50 Hz gelijk aan Player.DT)
var n50 := 1               # virtuele 50 Hz-tikken in deze echte tik: op 50 Hz altijd 1; op 30 Hz 1, 2, 2, 1, 2, 2 (5/3 per tik)
var player_sub := true     # de speler loopt n50 stappen van 0,02 s (T2); `-- --no-player-sub`: één stap van tick_dt (meten)
var _acc50 := 0            # 50 x tikken modulo hz (geheel getal: geen drift)
var _want_hz := 0          # gevraagd tijdens een natuurkundestap: gezet in _process, na de tikken van dit beeld
var _cmd_hz := 0           # -- --tick-hz N (0 = geen)

var stage_timer := 0.0
var run_timer := 0.0
var difficulty_timer := 0.0
var final_swarm_timer := 0.0
var final_swarm_running := false
var timers_running := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_physics_priority = -100      # vóór de rest van het spel, zoals AlwaysManager
	var ua := OS.get_cmdline_user_args()
	var hi := ua.find("--tick-hz")
	if hi >= 0 and hi + 1 < ua.size() and ua[hi + 1].is_valid_int():
		_cmd_hz = int(ua[hi + 1])
	player_sub = not ua.has("--no-player-sub")
	request_hz(wanted_hz())


var _f32buf := PackedFloat32Array([0.0])
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): Events.tick


## Afronden op een 32-bit float, zoals C# float in het origineel. De klokken tellen in float op: tussen 8 en 32 s
## is elke stap van 1/60 s dan iets te klein, en een wachttijd van precies 102 beelden (1,7 s) duurt 103 beelden [M].
func f32(x: float) -> float:
	_f32buf[0] = x
	return _f32buf[0]


## MyTime.time zoals Awake/Start in Unity hem zien bij het laden van een scène: vóór MyTime.Update van dat beeld. In
## _process is de klok-stap van dit beeld hier al gezet (MyTime is een autoload en loopt eerst), dus één stap terug;
## in een natuurkundestap is het de waarde van het vorige beeld, net als in FixedUpdate.
func load_time() -> float:
	return time if Engine.is_in_physics_frame() else f32(time - delta)


func _process(d: float) -> void:
	if _want_hz != 0:                       # tijdstap: na de tikken van het vorige beeld
		_set_hz(_want_hz)
	if paused:
		delta = 0.0
		return
	delta = f32(f32(d) * time_scale)
	time = f32(time + delta)
	if timers_running:
		stage_timer = f32(stage_timer + delta)
		run_timer = f32(run_timer + delta)
		# de difficultyTimer telt niet in de eindbaas-map (MyTime.Update, doc 7 §5.1) [B]
		if not Run.final_boss_stage:
			difficulty_timer = f32(difficulty_timer + delta)
		if final_swarm_running:
			final_swarm_timer = f32(final_swarm_timer + delta)
	if _scale_left > 0.0:
		_scale_left -= d            # de duur loopt op echte tijd
		if _scale_left <= 0.0:
			time_scale = 1.0


func _physics_process(d: float) -> void:
	if paused:
		fixed_delta = 0.0
		return
	# de vaste stap zonder Engine.time_scale (de meter zet die op frame_dt x 60): Unity houdt fixedDeltaTime op 0,02
	fixed_delta = f32(f32(d / Engine.time_scale) * time_scale)
	tick += 1
	if hz != 50:                             # tijdstap: virtuele 50 Hz-tikken in deze tik (exact, in gehele getallen)
		_acc50 += 50
		n50 = 0
		while _acc50 >= hz:
			_acc50 -= hz
			n50 += 1
	if PERF_LOG.sys_on:                      # [perf sys] meetpunt (24-10): wie op Events.tick luistert (prestaties, statistiek)
		var pk := PERF_LOG.sys_in(PERF_LOG.S_KLOK)
		Events.tick.emit()
		PERF_LOG.sys_out(pk)
	else:
		Events.tick.emit()


func pause() -> void:
	if paused:
		return
	paused = true
	get_tree().paused = true
	Events.pause_changed.emit(true)


func unpause() -> void:
	if not paused:
		return
	paused = false
	get_tree().paused = false
	unpause_tick = tick
	Events.pause_changed.emit(false)


## Invoer wordt genegeerd tot na de eerste tick na hervatten (PlayerInput.Update).
func input_blocked() -> bool:
	return paused or unpause_tick >= tick


func set_time_scale(scale: float, duration: float) -> void:
	time_scale = scale
	_scale_left = duration


## Tijdstap: wat de natuurkunde moet tikken. `-- --tick-hz N`, anders Quality.value("physics_hz", 50) (de pc: altijd 50).
func wanted_hz() -> int:
	if _cmd_hz > 0:
		return clampi(_cmd_hz, HZ_MIN, HZ_MAX)
	return clampi(int(QUALITY.value("physics_hz", 50)), HZ_MIN, HZ_MAX)


## Tijdstap: natuurkunde-tikken per seconde zetten op een tikgrens. Buiten een natuurkundestap meteen (de tikken van dit
## beeld zijn dan al gedaan; de volgende lopen op de nieuwe stap), anders aan het begin van _process.
func request_hz(h: int) -> void:
	h = clampi(h, HZ_MIN, HZ_MAX)
	if Engine.is_in_physics_frame():
		_want_hz = h
	else:
		_set_hz(h)


func _set_hz(h: int) -> void:
	_want_hz = 0
	if h == hz and Engine.physics_ticks_per_second == h:
		return
	var was := hz
	hz = h
	Engine.physics_ticks_per_second = h
	tick_k = 1.0 if h == 50 else 50.0 / float(h)
	tick_dt = 0.02 if h == 50 else 1.0 / float(h)
	n50 = 1
	_acc50 = 0
	if OS.has_feature("switch_nx") or PERF_LOG.active or _cmd_hz > 0:
		print("[tijdstap] natuurkunde %d Hz (was %d; tick_k %.4f, tick_dt %.5f; speler %s)" % [h, was, tick_k, tick_dt,
				"n50 stappen van 0,02 s" if player_sub else "1 stap van tick_dt"])


func on_new_run() -> void:
	request_hz(wanted_hz())                 # tijdstap: de sleutel physics_hz geldt vanaf het begin van een run
	run_timer = 0.0
	difficulty_timer = 0.0
	on_new_stage()


func on_new_stage() -> void:
	tick = 0
	unpause_tick = 0      # anders blijft input_blocked() waar na het terugzetten van tick
	stage_timer = 0.0
	final_swarm_timer = 0.0
	final_swarm_running = false
	timers_running = false
	time_scale = 1.0
	_scale_left = 0.0
	unpause()


func start_stage_timers() -> void:
	timers_running = true
	Events.stage_timers_started.emit()
