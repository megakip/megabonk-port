extends Node
## Bench: vaste meetscenario's voor het debug-/testmenu (EIGEN TOEVOEGING, megakip 19-10 punt t; niet in het origineel) [A].
## Eén scenario = een Dictionary (zie DEFAULTS en PRESETS). Dezelfde code draait
##   - op de pc zonder venster:  godot --headless --path . --fixed-fps 60 -- --no-save --bench zwerm300 --bench-seed 7
##   - op de Switch en de pc met venster: vanuit het debug-menu (scripts/ui/debug_menu.gd) of een bestand user://bench/queue.json
## en schrijft dezelfde regels: `[bench] ...` in het logboek (nooit het woord ERROR) en een JSON in <uitvoer>/.
## Vast en vergelijkbaar: het zaad (`seed`) zet de kaart (Map.rng via BenchGate), het gedeelde toeval (seed()), het
## vijand-toeval (EnemyManager.seed_enemy_rng) en de plekken van de vijanden; de bot loopt zonder toeval. Met
## `--fixed-fps 60` is de uitkomst bit voor bit gelijk (regel `checksum`); op de Switch (echte klok) is alleen de
## begintoestand gelijk (`setup_checksum`). Er verandert niets aan de spelregels: de Bench zet alleen velden en roept
## openbare functies aan (EnemyManager.spawn_slot, PlayerInventory.add_weapon, ...). Raakt de Rust-kern (W1) dus niet.
## Wat de Bench van EnemyManager gebruikt (W1 moet het behouden, CONTRACTS): alive, pos, vel, types.get_type,
## spawn_positions, spawn_slot, slot_to_id, alive_count, kill_all, player_feet, seed_enemy_rng, summoner_controller
## (try_stop_summoners, is_final_boss_dead, tick_timeline, stage_summoner, final_swarm_summoner), enemy_released,
## last_tick_usec, tick_usec_avg.
## Een queue (meer scenario's in één proces) is vergelijkbaar: elke meting begint met lege monsters (_clear_samples).
## Tijdens een meting: Progress.volatile (niets naar de save) en Progress.unlock_all aan (zelfde buit-pool op pc en
## Switch); terug in het hoofdmenu komt alles terug zoals het was. Mods (eigen toevoeging) staan uit, zoals op de pc;
## ze komen pas na de laatste meting terug (_mods_off, _mods_restore). Het resultaat heeft het veld "mods".

signal finished(result: Dictionary)

## 2 (19-10 avond): de fasen per meting echt leeg (eerder liep een queue een lopend gemiddelde op), unlock_all aan,
## presets bonebanaan / alleswapens / min7. Getallen van versie 1 niet vergelijken met versie 2.
## 3 (24-10, Switch-test 5): het resultaat heeft het veld "tel" (tellers per speelseconde uit PerfLog: schade, getallen, fx,
## spelerklap, klap-ok, proj-stappen, doden, spawns, golf; alleen met een PerfLog) en er is een preset stage3_kluit bij. De fasen,
## de controlegetallen en de bestaande presets zijn niet veranderd: getallen van versie 2 blijven vergelijkbaar.
const VERSION := 3
const PRIO := 1000001                    # na PerfLog (1000000): einde van elk beeld en elke tik
const WEAPON_MAX := 40
const MAX_ENEMIES := 650                 # totaal van de groepen (de pool van EnemyManager is 700)
const TOME_MAX := 99

## Alle velden met hun standaard. Alles wat een scenario niet noemt, krijgt dit.
const DEFAULTS := {
	"id": "custom", "seed": 7,
	"character": "Fox", "map": "MapForest", "tier": 2, "stage": 0,     # stage 0..2, of "final" (eindbaas-arena)
	"level": 1, "clock": 0.0, "difficulty_min": -1.0, "final_swarm": -1.0,   # seconden; -1 = niet zetten
	"weapons": {}, "keep_weapon": true, "tomes": {}, "items": {},              # naam -> niveau of aantal
	"enemies": [], "hold": true, "natural": false, "credits": 0.0,           # [{"type","n","flags"}]
	"ring": [20.0, 40.0], "bot": "arcs", "god": true, "block_xp": true,       # bot: arcs | still
	"refill": 200, "warmup": 3.0, "secs": 20.0, "window": 5.0, "quit": true,
	"leave": "",                                  # "menu" | "next": na de meting terug naar het menu / naar de volgende stage en die overgang meten
	"census": true,                                # bij begin en eind van de meting tellen wat voor nodes er in de boom staan (~50 ms pc, buiten de meting)
	"open": "", "open_at": 2.0,                      # "levelup" | "pause": dit scherm openen tijdens de meting
	"slow": 1.0, "cap_fps": 0, "max_steps": 0,      # Switch-nabootsing (alleen met echte klok): trager, beeldplafond, tikken per beeld
	"switch_model": false,                          # de schatting van de Switch uit pc-fasen meeschrijven (ONGEKALIBREERD, zie SWITCH_FACTOR)
}

## Vaste scenario's. Namen zijn stabiel: wijzig er geen, voeg nieuwe toe (vergelijkingen over dagen heen).
const PRESETS := {
	"leeg": {"enemies": [], "natural": false, "secs": 15.0},
	"start": {"natural": true, "secs": 20.0, "bot": "arcs"},
	"zwerm150": {"enemies": [{"type": "GoblinWeak", "n": 80}, {"type": "GoblinStrong", "n": 40}, {"type": "Skeleton", "n": 30}],
		"clock": 360.0, "level": 15, "weapons": {"Bow": 8, "FireStaff": 8}},
	"zwerm300": {"enemies": [{"type": "GoblinWeak", "n": 120}, {"type": "GoblinStrong", "n": 60}, {"type": "Skeleton", "n": 60},
		{"type": "Golem", "n": 30}, {"type": "Bee", "n": 30}], "clock": 420.0, "level": 20,
		"weapons": {"Bow": 10, "FireStaff": 10, "Sword": 10}, "tomes": {"Damage": 10, "Cooldown": 8, "Quantity": 5}},
	"zwerm550": {"enemies": [{"type": "GoblinWeak", "n": 220}, {"type": "GoblinStrong", "n": 110}, {"type": "Skeleton", "n": 110},
		{"type": "Golem", "n": 55}, {"type": "Bee", "n": 55}], "clock": 540.0, "level": 30,
		"weapons": {"Bow": 15, "FireStaff": 15, "Sword": 15}, "tomes": {"Damage": 15, "Cooldown": 10, "Quantity": 8}},
	"goblins300": {"enemies": [{"type": "GoblinWeak", "n": 300}], "clock": 420.0, "level": 20, "weapons": {"Bow": 10, "FireStaff": 10},
		"bot": "still"},
	"golems100": {"enemies": [{"type": "Golem", "n": 100}], "clock": 420.0, "level": 20, "weapons": {"Bow": 10, "FireStaff": 10}},
	"eindzwerm": {"final_swarm": 120.0, "clock": 600.0, "level": 30, "credits": 600.0, "hold": false, "natural": true,
		"weapons": {"Bow": 15, "FireStaff": 15, "Sword": 15}, "tomes": {"Damage": 15, "Cooldown": 10}},
	"eindzwerm400": {"final_swarm": 120.0, "clock": 600.0, "level": 30, "hold": true, "natural": false,
		"enemies": [{"type": "Ghost", "n": 200}, {"type": "GhostGreater", "n": 200}],
		"weapons": {"Bow": 15, "FireStaff": 15, "Sword": 15}, "tomes": {"Damage": 15, "Cooldown": 10}},
	"levelup": {"enemies": [{"type": "GoblinWeak", "n": 100}], "clock": 420.0, "level": 20, "weapons": {"Bow": 8, "FireStaff": 8},
		"open": "levelup", "open_at": 3.0, "secs": 8.0, "bot": "still"},
	"pauze": {"enemies": [{"type": "GoblinWeak", "n": 100}], "clock": 420.0, "level": 20, "weapons": {"Bow": 8, "FireStaff": 8},
		"open": "pause", "open_at": 3.0, "secs": 8.0, "bot": "still"},
	"wapens": {"enemies": [{"type": "GoblinWeak", "n": 150}, {"type": "Skeleton", "n": 50}], "clock": 420.0, "level": 25,
		"weapons": {"FireStaff": 12, "Bone": 12, "Revolver": 12, "Sword": 12}, "tomes": {"Damage": 12, "Quantity": 8}},
	"stage2_min3": {"stage": 1, "tier": 2, "natural": true, "clock": 180.0, "difficulty_min": 13.0, "level": 18, "credits": 200.0,
		"weapons": {"Bow": 8, "FireStaff": 8, "Sword": 8}, "tomes": {"Damage": 8, "Cooldown": 6}, "secs": 30.0},
	"stage3_min3": {"stage": 2, "tier": 2, "natural": true, "clock": 180.0, "difficulty_min": 23.0, "level": 26, "credits": 300.0,
		"weapons": {"Bow": 12, "FireStaff": 12, "Sword": 12}, "tomes": {"Damage": 12, "Cooldown": 8}, "secs": 30.0},
	"naar_menu": {"enemies": [{"type": "GoblinWeak", "n": 100}], "clock": 420.0, "level": 20, "weapons": {"Bow": 8, "FireStaff": 8},
		"secs": 5.0, "leave": "menu"},
	"naar_stage2": {"enemies": [{"type": "GoblinWeak", "n": 100}], "clock": 420.0, "level": 20, "weapons": {"Bow": 8, "FireStaff": 8},
		"secs": 5.0, "leave": "next"},
	"baas": {"stage": "final", "level": 25, "weapons": {"Bow": 12, "FireStaff": 12, "Sword": 12}, "natural": true, "secs": 25.0},
	# megakips belasting uit Switch-test 4 (run 8: Calcium met Bone en Bananarang): de last zit in wapens, projectielen en
	# nodes, niet in het aantal vijanden (logboek: 42 vijanden en toch 7 fps) [M]
	"bonebanaan": {"character": "Calcium", "weapons": {"Bone": 15, "Bananarang": 15}, "tomes": {"Quantity": 8},
		"enemies": [{"type": "GoblinWeak", "n": 25}, {"type": "Skeleton", "n": 15}], "refill": 20, "clock": 300.0, "level": 20,
		"secs": 20.0},
	"alleswapens": {"weapons": {"*": 12}, "enemies": [{"type": "GoblinWeak", "n": 100}], "clock": 420.0, "level": 30,
		"secs": 15.0},
	"min7": {"character": "Calcium", "natural": true, "hold": false, "clock": 420.0, "difficulty_min": 7.0, "level": 25,
		"weapons": {"Bone": 15, "Bananarang": 15}, "tomes": {"Quantity": 8, "Cooldown": 8}, "secs": 30.0},
	# megakips Switch-test 5 (24-10, debug-run stage 3): Fox, level 35, de uitrusting van PLAY_LOADOUTS[2] (hier
	# overgeschreven: houd ze gelijk), plus DragonsBreath 1 (zijn startwapen met de mod Charizard; de Bench meet zonder
	# mods, dan is FireStaff het startwapen en wordt dat FireStaff 16). Gewone oproepers op een late klok (minuut 9), XP aan
	# (headless kiest de wachtrij zelf de level-ups), god-modus, plus 120 GoblinStrong die de Bench aanvult: zo lijkt het
	# op de GoblinStrong-zwerm van minuut 4 (StageForest3) en megakips drukke stukken (228-397 vijanden). Gemeten op de pc
	# (24-10, zaad 7): 226-360 vijanden (gem ~270), proj ~27, fx ~125, nodes +800/s, klank ~48/s; logboek (stage 3, per
	# speelseconde): 130 gem (60-400), proj 36, fx 151, nodes +690/s, klank 51/s; phys 12-20 ms per tik, laat 22-34 [M].
	# Klok 540 + opwarmen 30 + meten 30 eindigt op 599,8 s: langer meten (--bench-secs) laat op 600 de eindzwerm beginnen
	"stage3_laat": {"stage": 2, "natural": true, "clock": 540.0, "level": 35, "block_xp": false, "bot": "arcs",
		"enemies": [{"type": "GoblinStrong", "n": 120}], "hold": true, "refill": 60,
		"weapons": {"Bow": 16, "FireStaff": 16, "Sword": 16, "DragonsBreath": 1},
		"tomes": {"Damage": 16, "Cooldown": 10, "Quantity": 8, "Health": 14},
		"items": {"Oats": 4, "GymSauce": 4, "TurboSocks": 3, "Clover": 3, "Battery": 3},
		"warmup": 30.0, "secs": 30.0},
	# megakips late stuk uit Switch-test 5 (24-10): 'contact' 3,2-4,7 ms per tik in de vijanden-tik [M], dat stage3_laat niet
	# nabootst (daar doodt het wapenpakket alles voor het de speler raakt: contact 11-17 us). Hier taaie vijanden op een
	# kluit en een speler die stilstaat: 100 GoblinStrong + 80 Golem op 1,2-4 m (de oproepers vullen aan tot ~400), Bow/FireStaff/
	# Sword 6 met Cooldown 8 en Quantity 6 maar zonder Damage-tome, zodat er veel geraakt wordt en weinig doodgaat. Gemeten op de
	# pc (24-10, zaad 7, --low-end, --fixed-fps 60): ~395 vijanden, schade ~1700/s, kills ~10/s, contact 35-106 us per tik oplopend
	# met de kluit (stage3_laat 5-15; in een run met echte klok tot ~180), spelerklap ~23/s waarvan ~8/s echt schade doet (de rest
	# weigert PlayerHealth door de afkoeltijd), paren (separate) 470-1600. Nog onder megakips late stuk (~600-850 us op de pc als
	# x5,5 klopt [O]); de contact-lus en de Rust-solve kosten er elk ongeveer de helft van (los gemeten met een tijdelijke meting).
	# Klok 540 + opwarmen 20 + meten 30 = 590 s
	"stage3_kluit": {"stage": 2, "natural": true, "clock": 540.0, "level": 20, "block_xp": true, "bot": "still", "ring": [1.2, 4.0],
		"enemies": [{"type": "GoblinStrong", "n": 100}, {"type": "Golem", "n": 80}], "hold": true, "refill": 60,
		"weapons": {"Bow": 6, "FireStaff": 6, "Sword": 6}, "tomes": {"Cooldown": 8, "Quantity": 6}, "items": {},
		"warmup": 20.0, "secs": 30.0},
}

## Eén regel uitleg per scenario (voor --bench-list en het menu).
const PRESET_INFO := {
	"leeg": "geen vijanden, alleen de stage (ondergrens)", "start": "gewone start van een run, 20 s",
	"zwerm150": "150 vijanden (goblins, skeletten), 2 wapens niveau 8", "zwerm300": "300 vijanden, 3 wapens niveau 10, 3 tomes",
	"zwerm550": "550 vijanden (het maximum), 3 wapens niveau 15", "goblins300": "300 goblins op een kluit, speler staat stil",
	"golems100": "100 golems (grote botsvormen)", "eindzwerm": "echte eindzwerm op F=120 s (de oproepers vullen bij)",
	"eindzwerm400": "400 spoken (vliegend), vast aantal, vijand-sterkte van F=120 s", "wapens": "4 wapens niveau 12 tegen 200 vijanden",
	"levelup": "level-up-scherm openen midden in een gevecht (punt f)", "pauze": "pauzemenu openen midden in een gevecht",
	"stage2_min3": "stage 2, minuut 3, gewone oproepers met extra credits (punt s)", "stage3_min3": "stage 3, minuut 3, idem",
	"naar_menu": "na 5 s terug naar het hoofdmenu en die overgang meten (punt i)",
	"naar_stage2": "na 5 s naar stage 2 (portaal) en die overgang meten (punt u)",
	"baas": "eindbaas-arena, 25 s",
	"bonebanaan": "Calcium, Bone 15 + Bananarang 15 + Quantity 8, ~40 vijanden (megakips Switch-test 4)",
	"alleswapens": "alle wapens niveau 12 tegen 100 goblins", "min7": "Calcium, gewone oproepers op minuut 7, Bone + Bananarang",
	"stage3_laat": "stage 3 laat (minuut 9), Fox level 35 met de debug-run-uitrusting, gewone oproepers + 120 GoblinStrong, XP aan (megakips Switch-test 5)",
	"stage3_kluit": "stage 3 laat, taaie vijanden op een kluit om de stilstaande speler (de dure 'contact' van megakips Switch-test 5), ~400 vijanden",
}

## Debug-run (EIGEN TOEVOEGING, megakip 24-10): zelf spelen vanaf stage 1, 2, 3 of de arena met een sterke start, om op de
## Switch snel te zien hoe het loopt. Geen meting en geen bot: megakip bestuurt de speler, de stage roept zijn gewone vijanden
## op, XP en level-ups werken. God-modus aan, de save blijft zoals hij was (protect), mods blijven aan. Het startwapen van het
## personage blijft; hieronder komt er bij. Sleutel = stage-index (0..2) of "final".
const PLAY_LOADOUTS := {
	0: {"level": 15, "weapons": {"Bow": 8, "FireStaff": 8}, "tomes": {"Damage": 8, "Cooldown": 6, "Quantity": 4, "Health": 6},
		"items": {"Oats": 2, "GymSauce": 2, "TurboSocks": 1, "Clover": 1}},
	1: {"level": 25, "weapons": {"Bow": 12, "FireStaff": 12, "Sword": 12}, "tomes": {"Damage": 12, "Cooldown": 8, "Quantity": 6, "Health": 10},
		"items": {"Oats": 3, "GymSauce": 3, "TurboSocks": 2, "Clover": 2, "Battery": 2}},
	2: {"level": 35, "weapons": {"Bow": 16, "FireStaff": 16, "Sword": 16}, "tomes": {"Damage": 16, "Cooldown": 10, "Quantity": 8, "Health": 14},
		"items": {"Oats": 4, "GymSauce": 4, "TurboSocks": 3, "Clover": 3, "Battery": 3}},
	"final": {"level": 35, "weapons": {"Bow": 16, "FireStaff": 16, "Sword": 16}, "tomes": {"Damage": 16, "Cooldown": 10, "Quantity": 8, "Health": 14},
		"items": {"Oats": 4, "GymSauce": 4, "TurboSocks": 3, "Clover": 3, "Battery": 3}},
}

## Schatting van de Switch uit pc-fasen: ONGEKALIBREERD [A], standaard uit (scenario "switch_model": true of
## `--bench-set switch_model=true`). Eerste gok uit gemeten paren in het logboek van Switch-test 4 (19-10): spel-GDScript
## ~5-6x, Jolt-stap en berichten (natik) ~13-20x, proc ~8x [A, ander wapenpakket dan de pc-scenario's]. Pas als dezelfde
## queue op de Switch gedraaid heeft, rekent `python -I scripts/bench_compare.py <pc-map> <switch-map>` per scenario de
## echte verhouding uit; zet dan de nieuwe getallen hier en CALIBRATED op true. Voor A/B-vergelijkingen tussen twee
## codestanden (zelfde preset, zelfde zaad) is het model niet nodig.
const SWITCH_FACTOR := {"phys": 5.5, "natik": 16.0, "proc": 8.0, "rest": 8.0}
const SWITCH_CALIBRATED := false


static func switch_factors(_enemies: float) -> Dictionary:
	return SWITCH_FACTOR.duplicate()


const SWITCH_VSYNC_MS := 1000.0 / 30.0   # de Switch tekent hoogstens 30 beelden per seconde (logboek: 33,33 ms)
const SWITCH_MAX_STEPS := 4              # lader: max_physics_steps 4 -> daarna loopt de natuurkunde achter (spiraal)


## Natuurkunde-tikken per seconde (R1, 25-10; was de vaste TICK_HZ 50): Engine.physics_ticks_per_second, dus 50 (project.godot)
## of 30 in de 30 Hz-stand van LOW_END (Quality "physics_hz").
static func tick_hz() -> float:
	return float(maxi(Engine.physics_ticks_per_second, 1))


## Het beeld van de Switch uit kosten per tik en per beeld (ms op de Switch): T = max(vsync, per_beeld + n x per_tik)
## met n = tikken die nodig zijn om bij te blijven = T / (1000 / tick_hz()) ms (20 ms op 50 Hz), hoogstens 4. Kan het niet
## bijblijven (n = 4), dan is het een spiraal: de natuurkunde loopt trager dan de echte tijd en de fps zakt ver onder 30
## ("ticks/beeld 4.00" in het logboek).
static func switch_model(per_tick_ms: float, per_frame_ms: float) -> Dictionary:
	var tt := SWITCH_VSYNC_MS
	var n := 0.0
	var hz := tick_hz()
	for _i in 40:
		n = minf(float(SWITCH_MAX_STEPS), tt * hz / 1000.0)
		tt = maxf(SWITCH_VSYNC_MS, per_frame_ms + n * per_tick_ms)
	return {"ms": tt, "fps": 1000.0 / tt, "ticks": n, "spiral": n >= float(SWITCH_MAX_STEPS) - 0.01 and per_frame_ms + n * per_tick_ms > SWITCH_VSYNC_MS}

const GATE := preload("res://scripts/tools/bench_gate.gd")   # klein en altijd geladen: map_seed, de toets, de CLI-ingang (deze Bench laadt pas bij gebruik)
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")  # tijd per systeem (24-10): sys_totals/sys_report, alleen als er een PerfLog draait

static var pending: Dictionary = {}      # scenario voor de volgende stage (CLI of menu)
static var protected_snapshot: Dictionary = {}
static var _unlock_saved: Variant = null # Progress._unlock_all_cmd van voor de meting (null = niet gezet door de Bench)
static var _mods_saved: Variant = null   # eigen toevoeging (mods): de mods die de Bench uitzette (null = niets uitgezet)
const MODS_PATH := "res://scripts/core/mods.gd"
const MODS_META := "mods_state"          # de stand van de mods op Data (CONTRACTS C7), te lezen zonder mods.gd te laden
static var last_menu_scenario: Dictionary = {}     # wat het debug-menu het laatst had (ook bewaard in user://bench/menu_last.json)
var menu: Node = null


## Draait als eerste in elke tik en elk beeld (laagste prioriteit) en geeft de tijd door (zoals PerfLog).
class _Early extends Node:
	var on_tick: Callable
	var on_proc: Callable

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		process_priority = -1000001
		process_physics_priority = -1000001

	func _physics_process(_d: float) -> void:
		on_tick.call()

	func _process(_d: float) -> void:
		on_proc.call()


## Tekst linksboven tijdens en na een meting (alleen met een venster, of `-- --bench-hud`). Laag 121: boven het pauzemenu.
class _Hud extends CanvasLayer:
	var label: Label

	func _ready() -> void:
		layer = 121
		process_mode = Node.PROCESS_MODE_ALWAYS
		label = Label.new()
		label.position = Vector2(24, 60)
		preload("res://scripts/ui/ui_kit.gd").style_label(label, 26, Color(1, 1, 0.6), 5)
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(label)

	func show_text(s: String) -> void:
		label.text = s


var scn: Dictionary = {}
var _stage_ready := false
var _state := 0                          # 0 niets, 1 wacht op de stage, 2 opwarmen, 3 meten, 4 klaar
var _t_state := 0.0                      # sim-seconden in deze toestand
var _next_top := 0.0
var _turn := 0.0
var _stuck := 0.0
var _last_pos := Vector3.ZERO
var _out_dir := ""
var _groups: Array = []                  # [{t: EType, n: doel, flags, have: levend}] (scenario.enemies)
var _mine := {}                          # id -> groep: de vijanden die de Bench zelf zette (voor het bijvullen)
var _setup_ck := 0.0
var _map_txt := ""                       # _map_text() bij het toepassen (ook in het resultaat: "map")
var _early: Node = null
var _credits_done := false
var _wait_close := false
var _open_idx := -1                      # beeldnummer in de meting waarop het scherm openging (open)
var _leave_frames := PackedFloat32Array()
var _leave_t0 := 0
var _leave_stage_id := 0
var _leave_calm := 0
var _pending_res: Dictionary = {}
var _pending_cli := false
var _opened := false
var queue: Array = []                    # scenario's die nog moeten (CLI --bench-queue, bestand user://bench/queue.json)
var hud: Node = null
var _hud_t := 0.0
var last_result: Dictionary = {}
# metingen
var _last_us := 0
var _f := PackedInt64Array([0, 0, 0])        # phys, natik, proc in dit beeld (µs)
var _t_tick := 0
var _t_tick_end := 0
var _t_proc := 0
var _frame_ticks := 0
var frames := PackedFloat32Array()           # ms per beeld zoals de speler het ziet (met kunstmatige wachttijd)
var work := PackedFloat32Array()             # ms per beeld werk (zonder die wachttijd)
var _waited_ms := 0.0
var _cap_ms := 0.0                           # samenvoegen golf 3: beeldplafond van de nabootsing (slow > 1), zie _engine_on
var _t_pre := 0
var _draw_us := 0
var _measuring := false
# eigen render-draad (R1, 25-10; lader render_thread 1, pc --render-thread separate), zoals PerfLog: de render-tijden maar in
# 1 op de PERF_LOG.RT_SAMPLE_EVERY beelden (elke vraag wacht op die draad), en draw = van het einde van _process tot frame_pre_draw
var _rt_sep := false
var _rt_n := 0
var _t_proc_end := 0
# draw_ms: met een render-draad het einde van _process tot frame_pre_draw (wachten op die draad); gpu_ms en cpu_render_ms dan
# alleen van de gemeten beelden
var draw_ms := PackedFloat32Array()          # frame_pre_draw tot frame_post_draw (tekenen, ook wachten op de GPU; headless 0)
var gpu_ms := PackedFloat32Array()           # RenderingServer.viewport_get_measured_render_time_gpu (0 als het niet kan)
var cpu_render_ms := PackedFloat32Array()    # idem cpu
var draws := PackedInt32Array()
var _saved_engine := {}
var ticks := PackedInt32Array()
var ph := [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]   # phys, natik, proc, rest
var enemy_tick := PackedFloat32Array()       # ms per vijanden-tik
var alive_n := PackedInt32Array()
var _win_i := 0
var _win_t := 0.0
var _win_from := 0
var _t0_ms := 0
var _kills0 := 0
var _mem0 := 0.0
var _ref0 := 0.0
var _nodes0 := 0
var _top_cost := 0
var _top_n := 0
var _results: Array = []
var _spawns := 0                         # vijanden erbij tijdens de meting (Events.enemy_spawned, alleen dan verbonden)
var _census0: Dictionary = {}            # nodes per klasse en script bij het begin van de meting
var _sys0: Array = []                    # PerfLog.sys_totals() bij het begin van de meting (leeg = geen PerfLog)
var _cnt0 := PackedInt64Array()          # PerfLog.cnt_totals() bij het begin van de meting (tellers, leeg = geen PerfLog)
var _probe: Object = null                # wat-als-proef (--bench-set probe=<pad.gd>, zie _probe_load)
var _queue_n := 0                        # volgnummer in een queue (bestandsnaam: dezelfde id twee keer overschrijft niet)


# ================================================================ opstarten

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = PRIO
	process_physics_priority = PRIO
	_early = _Early.new()
	_early.name = "BenchEarly"
	_early.on_tick = _tick_begin
	_early.on_proc = _proc_begin
	add_child(_early)
	Events.stage_started.connect(_on_stage_started)
	Events.enemy_died.connect(_on_died)
	_rt_sep = PERF_LOG.render_thread_separate()
	if DisplayServer.get_name() != "headless":
		RenderingServer.frame_pre_draw.connect(_pre_draw)
		RenderingServer.frame_post_draw.connect(_post_draw)
	set_process(false)
	set_physics_process(false)
	_early.set_process(false)
	_early.set_physics_process(false)


## `--bench <naam|pad.json|{json}>`: het scenario van de opdrachtregel, of {} als er geen `--bench` is.
static func cli_scenario() -> Dictionary:
	var a := OS.get_cmdline_user_args()
	var i := a.find("--bench")
	if i < 0 or i + 1 >= a.size():
		return {}
	return cli_overrides(make_scenario(a[i + 1]))


## De opties van de opdrachtregel over een scenario heen: --bench-secs/-seed/-warmup/-window/-slow/-level/-clock/-tier N,
## --bench-out DIR en --bench-set veld=waarde (herhaalbaar; "weapons=Bow:10,Sword:5", "enemies=[{...}]", "bot=still").
static func cli_overrides(s: Dictionary) -> Dictionary:
	var a := OS.get_cmdline_user_args()
	for k in ["secs", "seed", "warmup", "window", "slow", "level", "clock", "tier", "cap_fps", "max_steps"]:
		var j := a.find("--bench-" + k.replace("_", "-"))
		if j >= 0 and j + 1 < a.size():
			s[k] = float(a[j + 1]) if k in ["secs", "warmup", "window", "slow", "clock"] else int(a[j + 1])
	var o := a.find("--bench-out")
	if o >= 0 and o + 1 < a.size():
		s["out"] = a[o + 1]
	for j in a.size():
		if a[j] == "--bench-set" and j + 1 < a.size():
			var kv := a[j + 1].split("=", true, 1)
			if kv.size() == 2:
				s[kv[0]] = _coerce(kv[0], kv[1])
	return s


## `--bench-queue <pad.json>` of user://bench/queue.json: {"runs": [naam | {scenario}, ...]} -> lijst scenario's.
static func queue_from(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var d: Variant = read_json(path)
	var out: Array = []
	if d is Dictionary and (d as Dictionary).has("runs"):
		var defs: Dictionary = (d as Dictionary).get("defaults", {})
		for r in (d as Dictionary)["runs"]:
			var own: Dictionary = defs.duplicate(true)
			if r is Dictionary:
				own.merge(r, true)
			else:
				own["preset"] = str(r)
				own["id"] = str(r)
			out.append(cli_overrides(make_scenario(own)))
	return out


## JSON lezen, ook met een UTF-8-BOM vooraan (Kladblok op Windows zet die er soms voor); null als het niet lukt.
static func read_json(path: String) -> Variant:
	var t := FileAccess.get_file_as_string(path)
	if t.begins_with("﻿"):
		t = t.substr(1)
	return JSON.parse_string(t)


## Een map maken (user:// of een gewoon pad).
static func make_dir(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir) if dir.begins_with("user://") or dir.begins_with("res://") else dir)


var _queue_file_run := false
var _queue_results: Array = []


## Het hoofdmenu staat (main_menu.gd, na het bouwen): ligt er een queue.json met "enabled": true, dan start die zelf (agents en megakip hoeven
## niet te klikken). Het bestand wordt eerst hernoemd naar queue.running.json: een crash midden in de queue start dus niet elke keer opnieuw.
## B ingedrukt houden tijdens het opstarten slaat hem over.
func on_menu_ready() -> void:
	if GATE.cli_started or not queue.is_empty() or _state != 0:
		return
	var dir := GATE.bench_dir()
	var p := dir.path_join("queue.json")
	if not FileAccess.file_exists(p):
		return
	var d: Variant = read_json(p)
	if not (d is Dictionary):
		print("[bench] queue.json gevonden maar geen geldige JSON (controleer haakjes en komma's): overgeslagen")
		return
	if not bool((d as Dictionary).get("enabled", false)):
		print("[bench] queue.json gevonden maar \"enabled\" is niet true: overgeslagen")
		return
	if Input.is_action_pressed("ui_cancel") or Input.is_joy_button_pressed(0, JOY_BUTTON_B):
		print("[bench] queue.json overgeslagen (B ingedrukt)")
		return
	var list := queue_from(p)
	if list.is_empty():
		return
	DirAccess.rename_absolute(ProjectSettings.globalize_path(p), ProjectSettings.globalize_path(dir.path_join("queue.running.json")))
	_queue_file_run = true
	_queue_results = []
	print("[bench] queue.json: %d scenario's, start over 3 s" % list.size())
	get_tree().create_timer(3.0, true, false, true).timeout.connect(start_queue.bind(list))


func start_queue(list: Array) -> void:
	queue = list.duplicate(true)
	_queue_n = 0
	_next()


func _next() -> void:
	if queue.is_empty():
		return
	var s: Dictionary = queue.pop_front()
	_queue_n += 1
	s["queue_index"] = _queue_n
	start(s)


## Naam van een preset, pad naar een JSON-bestand, of JSON-tekst -> volledig scenario (DEFAULTS + preset + eigen velden).
static func make_scenario(spec: Variant) -> Dictionary:
	var s: Dictionary = DEFAULTS.duplicate(true)
	var own: Dictionary = {}
	if spec is Dictionary:
		own = spec
	else:
		var t := str(spec)
		if PRESETS.has(t):
			own = (PRESETS[t] as Dictionary).duplicate(true)
			own["id"] = t
		elif t.begins_with("{"):
			var d: Variant = JSON.parse_string(t)
			own = d if d is Dictionary else {}
		elif FileAccess.file_exists(t):
			var d2: Variant = JSON.parse_string(FileAccess.get_file_as_string(t))
			own = d2 if d2 is Dictionary else {}
		else:
			push_warning("Bench: onbekend scenario '%s'" % t)
	if own.has("preset") and PRESETS.has(str(own["preset"])):
		var base: Dictionary = (PRESETS[str(own["preset"])] as Dictionary).duplicate(true)
		base["id"] = str(own["preset"])
		base.merge(own, true)
		own = base
	s.merge(own, true)
	# een scherm openen moet binnen de meting vallen, met tijd erna voor het stilstaande beeld (anders 0 beelden na het openen)
	if str(s.open) != "" and float(s.open_at) > float(s.secs) - 1.0:
		s.open_at = maxf(float(s.secs) * 0.3, 0.5)
		print("[bench] open_at lag na het einde van de meting: nu %.1f s" % float(s.open_at))
	return s


## "Bow:10,Sword:5" -> {"Bow": 10, "Sword": 5}; getallen, JSON en tekst voor de rest.
static func _coerce(key: String, text: String) -> Variant:
	if key in ["weapons", "tomes", "items"] and not text.begins_with("{"):
		var d := {}
		for part in text.split(",", false):
			var kv := part.split(":")
			d[kv[0]] = int(kv[1]) if kv.size() > 1 else 1
		return d
	if text.begins_with("{") or text.begins_with("["):
		return JSON.parse_string(text)
	if text in ["true", "false"]:
		return text == "true"
	if text.is_valid_float():
		return float(text) if "." in text else int(text)
	return text


func _reset() -> void:
	_state = 0
	_t_state = 0.0
	_next_top = 0.0
	_turn = 0.0
	_stuck = 0.0
	_last_pos = Vector3.ZERO
	_groups.clear()
	_mine.clear()
	_credits_done = false
	_opened = false
	_open_idx = -1
	_win_i = 0
	_win_t = 0.0
	_win_from = 0
	_top_cost = 0
	_top_n = 0
	_waited_ms = 0.0
	_spawns = 0
	_census0 = {}
	_map_txt = ""
	_clear_samples()
	_reset_frame()


# ---------------------------------------------------------------- namenlijsten voor het menu

static func weapon_names() -> PackedStringArray:
	return preload("res://scripts/combat/weapon_registry.gd").implemented()


static func tome_names() -> Array:
	var out: Array = []
	var all: Dictionary = preload("res://scripts/progression/tome_inventory.gd").all_data()
	for k in all:
		if (all[k] as Dictionary).get("isEnabled", true):
			out.append(str(k))
	out.sort()
	return out


static func item_names() -> Array:
	var out: Array = []
	for d in Data.all("ItemData"):
		if str(d.get("rarity", "")) != "Quest" and str(d.get("eItem", "")) != "":
			out.append(str(d.get("eItem")))
	out.sort()
	return out


static func character_names() -> Array:
	var out: Array = []
	for d in Data.all("CharacterData"):
		out.append(str(d.get("m_Name", "")))
	return out


static func enemy_names() -> Array:
	var out: Array = []
	for d in Data.all("EnemyData"):
		var n := str(d.get("m_Name", ""))
		if not n.begins_with("_"):
			out.append(n)
	return out


## Regel met de stand van het apparaat voor het menu en het rapport.
static func flags_text() -> String:
	var q := preload("res://scripts/core/quality.gd")
	var m := mem_info()
	return "LOW_END %s  Rust %s  RAM %d MB (%s)" % ["ja" if q.low_end() else "nee", "ja" if ClassDB.class_exists("MbEnemyCore") else "nee",
		int(m.mb), m.source]


## Geheugen zoals megakip het op het scherm ziet (DebugOverlay.ram_mb: VmRSS, anders static+video, system of video; op de
## Switch meestal "video" = textuur + buffers, de lader heeft geen /proc/self/status) en het videogeheugen apart.
static func mem_info() -> Dictionary:
	var video := float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)) \
			+ float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED))
	var out := {"mb": 0.0, "source": "?", "video_mb": video / 1048576.0}
	var ml := Engine.get_main_loop()
	var dbg: Node = (ml as SceneTree).root.get_node_or_null("Settings/DebugOverlay") if ml is SceneTree else null
	if dbg != null and dbg.has_method("ram_mb"):
		out.mb = float(dbg.call("ram_mb"))
		out.source = str(dbg.get("ram_source"))
	else:
		out.mb = float(OS.get_static_memory_usage()) / 1048576.0
		out.source = "static"
	return out


static func save_menu_scenario(s: Dictionary) -> void:
	make_dir(GATE.bench_dir())
	var f := FileAccess.open(GATE.bench_dir().path_join("menu_last.json"), FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(s, "  "))
		f.close()


static func load_menu_scenario() -> Dictionary:
	if not last_menu_scenario.is_empty():
		return last_menu_scenario.duplicate(true)
	var p := GATE.bench_dir().path_join("menu_last.json")
	if FileAccess.file_exists(p):
		var d: Variant = read_json(p)
		if d is Dictionary:
			return make_scenario(d)
	return make_scenario("leeg")


## Loopt er een meting (of wacht hij op zijn stage)? De poort opent dan het menu niet.
func busy() -> bool:
	return _state >= 1 and _state <= 3 or _state == 6


func print_presets() -> void:
	for k in PRESETS:
		print("[bench] %-14s %s" % [k, PRESET_INFO.get(k, "")])


func open_menu(in_run: bool = false) -> Node:
	if menu != null and is_instance_valid(menu):
		return menu
	var m: CanvasLayer = preload("res://scripts/ui/debug_menu.gd").new()
	m.name = "DebugMenu"
	m.setup(load_menu_scenario(), in_run, self)
	get_tree().root.add_child(m)           # laatste kind van root: het menu krijgt _input als eerste (zie debug_menu.gd)
	menu = m
	return m


## De run beginnen met dit scenario (menu of CLI). Beschermt de save, zet de zaden en start Run.
func start(spec: Variant) -> void:
	GATE.cli_started = GATE.cli_started or OS.get_cmdline_user_args().has("--bench") or OS.get_cmdline_user_args().has("--bench-queue")
	_reset()
	scn = make_scenario(spec)
	pending = scn
	_out_dir = str(scn.get("out", "")) if str(scn.get("out", "")) != "" else GATE.bench_dir()
	protect(not bool(scn.get("play", false)))        # debug-run: mods blijven aan (megakip wil Charizard ook testen)
	var sd := int(scn.seed)
	seed(sd)
	GATE.map_seed = sd
	Run.autotest = bool(scn.get("auto_levels", DisplayServer.get_name() == "headless")) and str(scn.open) == ""
	print("[bench] start id=%s seed=%d versie=%d" % [scn.id, sd, VERSION])
	_stage_ready = false
	_state = 1
	_t_state = 0.0
	_close_screen()
	_neutralize_old_stage()
	if str(scn.stage) == "final":
		Run.start_new_run(str(scn.character), str(scn.map), 2)
		Run.stage_index = 2
		Run.load_final_stage()
	else:
		Run.start_new_run(str(scn.character), str(scn.map), int(scn.tier))
		Run.stage_index = int(scn.stage)
	# start_new_run wist PlayerStats: zonder dit geeft de rest van de oude stage XP of schade aan de speler, en een level-up of de dood
	# in de zwarte overgang pauzeert de boom, waardoor de tween van de overgang voor altijd stilstaat
	if bool(scn.block_xp):
		PlayerStats.set_source("bench_noxp", [{"stat": "XpIncreaseMultiplier", "modifyType": "Multiplication", "modification": 0.0}])
	if bool(scn.god):
		PlayerStats.set_source("bench_god", [{"stat": "MaxHealth", "modifyType": "Flat", "modification": 100000.0}])


## Debug-run (zie PLAY_LOADOUTS): stage 0..2 of "final". Het personage is het laatst gekozen personage (Run.character).
func start_play(stage: Variant) -> void:
	var key: Variant = "final" if str(stage) == "final" else clampi(int(stage), 0, 2)
	var spec: Dictionary = (PLAY_LOADOUTS[key] as Dictionary).duplicate(true)
	spec.merge({"id": "debugrun_%s" % str(key), "play": true, "stage": key, "character": Run.character, "measure": false,
		"bot": "still", "natural": true, "hold": false, "enemies": [], "block_xp": false, "god": true, "census": false,
		"quit": false}, true)
	print("[debug] debug-run stage %s, personage %s, level %d" % ["arena" if key is String else str(int(key) + 1), Run.character, int(spec.level)])
	start(spec)


## Voor een volgende run: de vijanden van de oude stage weg, zodat er in de overgang niets meer gebeurt (geen XP, geen schade).
func _neutralize_old_stage() -> void:
	var em: Node = _em()
	if em != null and em.has_method("kill_all"):
		em.kill_all("Bench")
	_stage_wait_s = 0.0


## Een meting beginnen in de lopende stage (debug-menu in een run).
func start_in_run(spec: Variant) -> void:
	_reset()
	scn = make_scenario(spec)
	pending = scn
	_out_dir = str(scn.get("out", "")) if str(scn.get("out", "")) != "" else GATE.bench_dir()
	print("[bench] start in run id=%s" % scn.id)
	protect(false)                       # mods blijven: de lopende run heeft hun personage, wapen en model al
	var on := mods_applied()
	if not on.is_empty():
		print("[bench] let op: mods aan in deze run (%s); het resultaat is niet vergelijkbaar met de pc (veld mods)" % ", ".join(PackedStringArray(on)))
	_close_screen()
	_stage_ready = true
	_state = 1
	_t_state = 0.0
	_begin_when_ready()


## Save bewaren en niet meer schrijven zolang het scenario loopt (Switch: megakips voortgang blijft zoals hij was), en
## unlock_all aan: dan trekken kisten, potten en level-ups op pc en Switch uit dezelfde pool (alles vrij), los van wat
## megakips save bezit. Progress.volatile maakt de instelling Unlock everything onwaar (progress.gd); de opdrachtregel-vlag
## (Progress.unlock_all = waar, _unlock_all_cmd) niet. Zonder progress.gd te wijzigen. mods_off: zie _mods_off.
func protect(mods_off := true) -> void:
	if _unlock_saved == null:
		_unlock_saved = bool(Progress.get("_unlock_all_cmd"))
		Progress.unlock_all = true
	if protected_snapshot.is_empty() and not Progress.volatile:
		protected_snapshot = {"progression": Progress.progression.duplicate(true), "stats": Progress.stats.duplicate(true)}
		Progress.volatile = true
	if mods_off:
		_mods_off()
	if not get_tree().process_frame.is_connected(_poll_release):
		get_tree().process_frame.connect(_poll_release)


## Eigen toevoeging (mods; integratie Switch-test 4, 22-10). Een meting draait zonder mods, zoals op de pc: daar zet
## mods.gd ze uit met --bench of --bench-queue (OFF_ARGS). Op de Switch start de Bench zonder opdrachtregel (queue.json
## in het hoofdmenu, of het debug-menu); staat in megakips user://save/mods.json een mod aan, dan was Fox Charizard met
## Dragon's Breath erbij, Float en een mod-model (8 tekenaanroepen) en mat de Switch een ander spel dan de pc [M]
## (zwerm150 zaad 7: checksum 241614.516 tegen 231230.478, proc 1,07 tegen 0,97 ms). Dus hier mods.gd unapply() (Data
## terug naar het origineel, zonder iets te bewaren) vóór Run.start_new_run; _mods_restore zet ze terug. Niet bij
## start_in_run: de lopende run heeft hun personage en wapens al (de records weghalen breekt die run), het resultaat zegt
## dan "mods": [...] en bench_compare.py keurt het af.
func _mods_off() -> void:
	if _mods_saved != null:
		return                                   # al uit (de volgende meting van een queue)
	var ids := mods_applied()
	if ids.is_empty() or not ResourceLoader.exists(MODS_PATH):
		return
	(load(MODS_PATH) as GDScript).call("unapply")
	_mods_saved = ids
	print("[bench] mods uit tijdens de meting: %s (weer aan in het hoofdmenu na de laatste meting)" % ", ".join(PackedStringArray(ids)))


## Terug in het hoofdmenu na de laatste meting: mods.gd reapply() (wat in de save aan stond). Stond het hoofdmenu er al
## (gebouwd zonder de mods), dan bouwt het zijn personages en modellen opnieuw (main_menu._on_mods_changed, C7).
func _mods_restore() -> void:
	_mods_saved = null
	if not ResourceLoader.exists(MODS_PATH):
		return
	var t0 := Time.get_ticks_usec()
	(load(MODS_PATH) as GDScript).call("reapply")
	var cs := get_tree().current_scene
	var hook := cs != null and cs.has_method("_on_mods_changed")
	if hook:
		cs.call("_on_mods_changed")
	print("[bench] mods weer aan: %s in %.1f ms%s" % [", ".join(PackedStringArray(mods_applied())),
		(Time.get_ticks_usec() - t0) / 1000.0, " (hoofdmenu bouwt opnieuw)" if hook else ""])


## De mods die nu toegepast zijn, uit de meta op Data (zonder mods.gd te laden); [] zonder mod.
static func mods_applied() -> Array:
	var ml := Engine.get_main_loop()
	var d: Node = (ml as SceneTree).root.get_node_or_null("Data") if ml is SceneTree else null
	if d == null or not d.has_meta(MODS_META):
		return []
	var st: Variant = d.get_meta(MODS_META)
	return ((st as Dictionary).get("applied", []) as Array).duplicate() if st is Dictionary else []


## Terug in het hoofdmenu (geen run, geen stage): de bewaarde stand terugzetten en weer schrijven toestaan.
func _poll_release() -> void:
	if Run.stage == null and not Run.in_run and _state != 1:
		release()


func release() -> void:
	if _state == 5:
		# terug in het menu na een debug-run of 'alleen opbouwen': niet meer sturen (anders vult _drive de HP van de
		# volgende gewone run bij) en de HUD weg
		_state = 0
		set_process(false)
		set_physics_process(false)
		_early.set_process(false)
		_early.set_physics_process(false)
		_hud_text("")
	# eigen toevoeging (mods): midden in een queue (naar_menu) of tijdens het meten van een overgang blijven de mods uit,
	# anders bouwt het menu van die overgang het mod-model; dan blijft _poll_release kijken tot de laatste meting klaar is
	var mods_wait := _mods_saved != null and (busy() or not queue.is_empty())
	if not mods_wait and get_tree().process_frame.is_connected(_poll_release):
		get_tree().process_frame.disconnect(_poll_release)
	GATE.map_seed = -1                       # een gewone run daarna krijgt weer een nieuwe kaart
	var changed := false
	if _unlock_saved != null:
		changed = not bool(_unlock_saved)
		Progress.unlock_all = bool(_unlock_saved)
		_unlock_saved = null
	if not protected_snapshot.is_empty():
		# op dezelfde objecten terugzetten (andere onderdelen kunnen de dictionary's vasthouden)
		Progress.progression.clear()
		Progress.progression.merge(protected_snapshot["progression"], true)
		Progress.stats.clear()
		Progress.stats.merge(protected_snapshot["stats"], true)
		Progress.volatile = false
		protected_snapshot = {}
		changed = true
	if _mods_saved != null and not mods_wait:
		_mods_restore()
	if changed and Progress.has_signal("changed"):
		Progress.emit_signal("changed")      # menu's verversen (personages, kaarten, knoppen)


func _on_stage_started(_i: int) -> void:
	if _state == 1 and not pending.is_empty():
		_stage_ready = true
		_begin_when_ready()


func _begin_when_ready() -> void:
	set_physics_process(true)
	set_process(true)
	_early.set_process(true)
	_early.set_physics_process(true)


# ================================================================ lus

func _pre_draw() -> void:
	var t := Time.get_ticks_usec()
	if _rt_sep:
		# eigen render-draad (R1): frame_post_draw komt pas in het volgende beeld; 'draw' = wachten op die draad (zie PerfLog)
		if _t_proc_end > 0:
			_draw_us += t - _t_proc_end
			_t_proc_end = 0
		return
	_t_pre = t


func _post_draw() -> void:
	if _rt_sep:
		return
	if _t_pre > 0:
		_draw_us += Time.get_ticks_usec() - _t_pre
		_t_pre = 0


func _tick_begin() -> void:
	var t := Time.get_ticks_usec()
	if _t_tick_end > 0:
		_f[1] += t - _t_tick_end          # Jolt-stap en berichten van de vorige tik
		_t_tick_end = 0
	_t_tick = t


func _proc_begin() -> void:
	var t := Time.get_ticks_usec()
	if _t_tick_end > 0:
		_f[1] += t - _t_tick_end
		_t_tick_end = 0
	_t_proc = t


func _physics_process(_d: float) -> void:
	var t0 := Time.get_ticks_usec()
	_frame_ticks += 1
	if _state == 1:
		_wait_for_stage()
	elif (_state >= 2 and _state <= 3) or _state == 5:
		_drive()
	_f[0] += maxi(t0 - _t_tick, 0)            # scripts van deze tik zonder het eigen werk van de Bench
	_t_tick_end = Time.get_ticks_usec()


func _process(delta: float) -> void:
	_frame_step(delta)
	if _rt_sep:
		_t_proc_end = Time.get_ticks_usec()  # vanaf hier (ook na de kunstmatige wachttijd) tot frame_pre_draw is 'draw'


func _frame_step(delta: float) -> void:
	var now := Time.get_ticks_usec()
	if _t_proc > 0:
		_f[2] += now - _t_proc
	_t_proc = 0
	if _state == 6:
		_leave_sample(now)
		return
	if _state < 2 or _state == 4:
		_last_us = now
		_reset_frame()
		return
	if _state == 5:
		_hud_t += delta
		if _hud_t >= 0.5:
			_hud_t = 0.0
			_hud_text("%d vijanden  %.0f fps" % [_alive(), Engine.get_frames_per_second()])
		_reset_frame()
		return
	_t_state += delta
	var d_total := (now - _last_us) / 1000.0 if _last_us > 0 else 0.0
	_last_us = now
	var d := maxf(d_total - _waited_ms, 0.0)          # werktijd zonder de kunstmatige wachttijd van het vorige beeld
	_waited_ms = 0.0
	if _state == 2 and _t_state >= float(scn.warmup):
		_state = 3
		_t_state = 0.0
		_win_t = 0.0
		_win_from = 0
		_kills0 = Run.kills
		_mem0 = float(mem_info().mb)
		_nodes0 = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
		if bool(scn.census):
			_census0 = _census()
		# sys_live, niet sys_on: met een steekproef (R1) staat sys_on per tik of beeld uit terwijl de PerfLog wel draait
		_sys0 = PERF_LOG.sys_totals() if PERF_LOG.sys_live else []
		_cnt0 = PERF_LOG.cnt_totals() if PERF_LOG.sys_live else PackedInt64Array()
		if PERF_LOG.sys_live:
			PERF_LOG.wave_peak_take(1)             # de grootste spawn-golf telt vanaf nu
		_probe_call("measure")
		_spawns = 0
		if not Events.enemy_spawned.is_connected(_on_spawned):
			Events.enemy_spawned.connect(_on_spawned)
		_clear_samples()
		print("[bench] meten begint id=%s secs=%.0f vijanden=%d" % [scn.id, float(scn.secs), _alive()])
		_reset_frame()
		_t0_ms = Time.get_ticks_msec()
		_last_us = Time.get_ticks_usec()       # de telling van hierboven niet in het eerste gemeten beeld
		return
	if _state == 3:
		frames.append(d_total)
		work.append(d)
		ticks.append(_frame_ticks)
		ph[0].append(_f[0] / 1000.0)
		ph[1].append(_f[1] / 1000.0)
		ph[2].append(_f[2] / 1000.0)
		draw_ms.append(_draw_us / 1000.0)
		ph[3].append(maxf(d - (_f[0] + _f[1] + _f[2] + _draw_us) / 1000.0, 0.0))
		_sample_render()
		var em: Node = _em()
		if em:
			alive_n.append(int(em.alive_count()))
			enemy_tick.append(float(em.last_tick_usec) / 1000.0)
		if str(scn.open) != "" and not _opened and _t_state >= float(scn.open_at):
			_opened = true
			_open_idx = frames.size()
			_open_screen(str(scn.open))
		_hud_t += delta
		if _hud_t >= 0.25:
			_hud_t = 0.0
			_hud_text("BENCH %s  %.0f / %.0f s
%d vijanden  %.1f ms  (max %.0f)" % [scn.id, _t_state, float(scn.secs), _alive(), d_total, _max_recent()])
		_win_t += delta
		if _win_t >= float(scn.window):
			_window_line()
			_win_t = 0.0
		if _t_state >= float(scn.secs):
			_finish()
			return
	_reset_frame()
	# kunstmatig trager (Switch-nabootsing, alleen met een echte klok): wacht (slow - 1) x de werktijd van dit beeld
	var slow := float(scn.slow)
	if slow > 1.0 and _state >= 2 and "--fixed-fps" not in OS.get_cmdline_args():
		_waited_ms = d * (slow - 1.0)
		if _cap_ms > 0.0:                       # plafond: het beeld duurt minstens 1000 / cap_fps ms (zie _engine_on)
			_waited_ms = maxf(_waited_ms, _cap_ms - d)
		var until := Time.get_ticks_usec() + int(_waited_ms * 1000.0)
		while Time.get_ticks_usec() < until:
			pass


## Een scherm openen zoals de speler dat doet (kost het rekenwerk van het openen en daarna van het open scherm).
func _open_screen(which: String) -> void:
	var inv: Node = Run.inventory
	var st: Node = Run.stage
	print("[bench] scherm open %s (vijanden %d)" % [which, _alive()])
	match which:
		"levelup":
			if inv:
				inv.encounters.add("Levelup", {}, LevelupHandler.new(inv))
		"pause":
			if st and st.get("ui"):
				st.ui.toggle_pause_menu()


## Een scherm dat de Bench opende (of dat door het spel zelf openging) sluiten: anders blijft de boom in de pauze.
func _close_screen() -> void:
	var inv: Node = Run.inventory
	if inv and is_instance_valid(inv) and inv.get("encounters") != null:
		var enc: Node = inv.encounters
		var n := 0
		while enc.is_open() and n < 20:
			enc.choose(0)
			n += 1
		enc.clear()
	var st: Node = Run.stage
	var ui: Variant = st.get("ui") if st != null and is_instance_valid(st) else null
	if ui is Node and is_instance_valid(ui) and (ui as Node).has_method("resume_from_pause") and (ui as Node).get("_wins") is Dictionary \
			and ((ui as Node).get("_wins") as Dictionary).has("pause_menu"):
		(ui as Node).call("resume_from_pause")
	MyTime.unpause()


## GPU- en render-CPU-tijd van de hoofdviewport (zoals PerfLog); alleen met een venster. Met een eigen render-draad (R1) maar
## 1 op de PERF_LOG.RT_SAMPLE_EVERY beelden: elke vraag laat de hoofddraad op die draad wachten (de tekenopdrachten wel elk beeld).
func _sample_render() -> void:
	if DisplayServer.get_name() == "headless":
		gpu_ms.append(0.0)
		cpu_render_ms.append(0.0)
		draws.append(0)
		return
	var rid := get_viewport().get_viewport_rid()
	if not _measuring:
		RenderingServer.viewport_set_measure_render_time(rid, true)
		_measuring = true
	draws.append(int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)))
	_rt_n += 1
	if _rt_sep and _rt_n % PERF_LOG.RT_SAMPLE_EVERY != 0:
		return
	gpu_ms.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	cpu_render_ms.append(RenderingServer.viewport_get_measured_render_time_cpu(rid) + RenderingServer.get_frame_setup_time_cpu())


func _reset_frame() -> void:
	_draw_us = 0
	_f[0] = 0
	_f[1] = 0
	_f[2] = 0
	_frame_ticks = 0


func _hud_text(s: String) -> void:
	if hud == null and (DisplayServer.get_name() != "headless" or "--bench-hud" in OS.get_cmdline_user_args()):
		hud = _Hud.new()
		hud.name = "BenchHud"
		add_child(hud)
	if hud:
		hud.show_text(s)


func _unhandled_input(ev: InputEvent) -> void:
	if _wait_close and (ev.is_action_pressed("ui_accept") or ev.is_action_pressed("ui_cancel")):
		_wait_close = false
		_hud_text("")
		_state = 0
		set_process(false)
		set_physics_process(false)
		_early.set_process(false)
		_early.set_physics_process(false)
		Run.go_to_menu()
		get_viewport().set_input_as_handled()


## Alle monsters leeg voor een nieuwe meting. Packed arrays zijn waarden: `for a in ph: a.clear()` leegde alleen kopieën,
## en de fasen van een tweede scenario in hetzelfde proces waren een lopend gemiddelde over alle eerdere (tegencheck
## 19-10) [M]; daarom elke plek in ph een nieuwe array.
func _clear_samples() -> void:
	frames.clear()
	draw_ms.clear()
	gpu_ms.clear()
	cpu_render_ms.clear()
	draws.clear()
	work.clear()
	ticks.clear()
	for i in ph.size():
		ph[i] = PackedFloat32Array()
	enemy_tick.clear()
	alive_n.clear()


func _em() -> Node:
	var st: Node = Run.stage
	if st == null or not is_instance_valid(st):
		return null
	return st.get("enemies")


func _alive() -> int:
	var em := _em()
	return int(em.alive_count()) if em else 0


func _player() -> Node:
	var st: Node = Run.stage
	return st.get("player") if st != null and is_instance_valid(st) else null


var _dbg_n := 0


var _stage_wait_s := 0.0


func _wait_for_stage() -> void:
	# wachthond: staat de boom langer dan 8 s (echt) in de pauze terwijl we op de stage wachten, dan heft de Bench die op
	_stage_wait_s += get_physics_process_delta_time()
	if MyTime.paused and _stage_wait_s > 8.0 and not _stage_ready:
		print("[bench] pauze tijdens de overgang opgeheven")
		_close_screen()
		_stage_wait_s = 0.0
	_dbg_n += 1
	if "--bench-debug" in OS.get_cmdline_user_args() and _dbg_n % 100 == 1:
		var s2: Node = Run.stage
		var p2: Node = s2.get("player") if s2 != null and is_instance_valid(s2) else null
		print("[bench] wacht stage_ready=%s stage=%s playing=%s holding=%s timers=%s paused=%s" % [_stage_ready, s2 != null,
			p2.get("playing") if p2 else "-", s2.is_holding() if s2 and s2.has_method("is_holding") else "-", MyTime.timers_running, MyTime.paused])
	if not _stage_ready:
		return
	var st: Node = Run.stage
	if st == null or not is_instance_valid(st):
		return
	var p: Node = st.get("player")
	if p == null or not bool(p.get("playing")) or (st.has_method("is_holding") and st.is_holding()):
		return
	if _em() == null or not MyTime.timers_running:
		return
	_apply()
	_state = 2 if bool(scn.get("measure", true)) else 5
	_t_state = 0.0
	_last_us = Time.get_ticks_usec()


# ================================================================ scenario toepassen

func _apply() -> void:
	var em: Node = _em()
	var inv: Node = Run.inventory
	var sd := int(scn.seed)
	# zaden opnieuw: de begintoestand hangt niet af van hoeveel beelden de aankomst duurde
	seed(sd)
	em.seed_enemy_rng(sd * 31 + 7)
	# spelerlevel zonder level-up-schermen
	var lvl := int(scn.level)
	if lvl > 1 and inv:
		inv.level = lvl
		inv.xp = XpUtility.level_to_xp(lvl)
		PlayerStats.set_source("level_hp", [{"stat": "MaxHealth", "modifyType": "Flat", "modification": float(lvl)}])
	# klokken
	var fs := float(scn.final_swarm)
	if float(scn.clock) > 0.0:
		MyTime.stage_timer = float(scn.clock)
		MyTime.run_timer = maxf(MyTime.run_timer, float(scn.clock))
	if float(scn.difficulty_min) >= 0.0:
		MyTime.difficulty_timer = float(scn.difficulty_min) * 60.0
	elif float(scn.clock) > 0.0:
		MyTime.difficulty_timer = float(scn.clock)
	if fs >= 0.0 and bool(scn.natural):
		# echte eindzwerm: de oproepers starten hem meteen (klok 600), dan zijn klok op F en de oproeper vol
		MyTime.stage_timer = maxf(MyTime.stage_timer, 600.0)
	# uitrusting
	if inv:
		_equip(inv)
	# vijanden
	var sc = em.summoner_controller
	if not bool(scn.natural) and sc:
		sc.try_stop_summoners()
		sc.is_final_boss_dead = true
	if fs >= 0.0:
		if bool(scn.natural) and sc:
			sc.tick_timeline()                       # start de eindzwerm nu (public), vóór de eerste spawn
		MyTime.final_swarm_timer = fs                # HP/schade/snelheid van de vijanden volgen deze klok (enemy_scaling.gd)
		if bool(scn.natural) and sc and sc.final_swarm_summoner and float(scn.credits) > 0.0:
			sc.final_swarm_summoner.credits += float(scn.credits)
	_groups.clear()
	_mine.clear()
	var total := 0
	for g in scn.enemies:
		var et = em.types.get_type(str(g.type))
		if et == null:
			push_warning("Bench: onbekende vijand %s" % g.type)
			continue
		var n := mini(int(g.n), MAX_ENEMIES - total)         # nooit meer dan de pool (700) aankan
		total += n
		_groups.append({"t": et, "n": n, "flags": int(g.get("flags", 0)), "have": 0})
	if not em.enemy_released.is_connected(_on_released):
		em.enemy_released.connect(_on_released)
	var c: Vector3 = em.player_feet()
	var made := 0
	for g in _groups:
		for k in int(g.n):
			if _spawn_one(em, g, c):
				made += 1
	# speler
	if bool(scn.god):
		PlayerStats.set_source("bench_god", [{"stat": "MaxHealth", "modifyType": "Flat", "modification": 100000.0}])
	if bool(scn.block_xp):
		PlayerStats.set_source("bench_noxp", [{"stat": "XpIncreaseMultiplier", "modifyType": "Multiplication", "modification": 0.0}])
	if str(scn.bot) == "arcs":
		Input.action_press("move_forward")
	_next_top = 0.0
	_ref0 = cpu_ref_ms()
	_setup_ck = _setup_checksum()
	_engine_on()
	_probe_load()                            # wat-als-proef (24-10, alleen met --bench-set probe=...)
	_map_txt = _map_text()
	print("[bench] toegepast id=%s vijanden=%d/%d wapens=%s level=%d klok=%.0f eindzwerm=%.0f setup_checksum=%.6f kaart=%s" % [scn.id, _alive(),
		made, _weapon_text(inv), lvl, MyTime.stage_timer, MyTime.final_swarm_timer, _setup_ck, _map_txt])


func _equip(inv: Node) -> void:
	if not bool(scn.keep_weapon) and not (scn.weapons as Dictionary).is_empty():
		for w in inv.weapons:
			if is_instance_valid(w.runtime):
				w.runtime.queue_free()
		inv.weapons.clear()
	var want: Dictionary = {}
	for wn in scn.weapons:
		if str(wn) == "*":                   # "*": alle wapens van de namaak op dit niveau (preset alleswapens)
			for an in weapon_names():
				want[an] = scn.weapons[wn]
		else:
			want[str(wn)] = scn.weapons[wn]
	for wn in want:
		var w: WeaponBase = inv.add_weapon(str(wn))
		if w == null:
			push_warning("Bench: onbekend wapen %s" % wn)
			continue
		_level_weapon(w, clampi(int(want[wn]), 1, WEAPON_MAX))
	for tn in scn.tomes:
		var n := clampi(int(scn.tomes[tn]), 0, TOME_MAX)
		for k in n:
			inv.tome_inventory.add_tome(str(tn), inv.tome_inventory.offer_mods(str(tn), "Rare"))
		inv.refresh_tome_list()
	for itn in scn.items:
		for k in int(scn.items[itn]):
			inv.add_item(str(itn))


## Wapenniveaus zonder toeval: de modifiers van het wapen om de beurt (twee per niveau), zeldzaamheid Rare.
func _level_weapon(w: WeaponBase, target: int) -> void:
	var pool: Array = Data.ref(w.data.get("upgradeData", "")).get("upgradeModifiers", [])
	if pool.is_empty():
		return
	var k := 0
	while w.level < target:
		var mods: Array = []
		for j in mini(2, pool.size()):
			var m: Dictionary = pool[(k + j) % pool.size()]
			mods.append({"stat": m.get("stat", ""), "modifyType": m.get("modifyType", "Flat"),
				"modification": Rarity.value(float(m.get("modification", 0.0)), "Rare", 2)})
		k += 2
		w.upgrade(mods)


## IJkmaat voor de snelheid van deze machine: een vaste GDScript-lus (rekenen en een array schrijven), de laagste van 3 keer, in ms.
## Op een drukke pc (andere sessies) schommelt de wandkloktijd van een meting; deze maat schommelt mee, dus fase / ijkmaat is vergelijkbaar
## [A]. Op de Switch geeft ijkmaat(Switch) / ijkmaat(pc) direct de factor voor de GDScript-fasen (phys, proc) [A].
static func cpu_ref_ms() -> float:
	var best := 1.0e9
	var arr := PackedFloat32Array()
	arr.resize(256)
	for _r in 3:
		var t0 := Time.get_ticks_usec()
		var x := 1.0
		for i in 150000:
			x = x * 1.0000001 + float(i & 7)
			arr[i & 255] = x
		best = minf(best, (Time.get_ticks_usec() - t0) / 1000.0)
	return best


## Zaad en grootte van de kaart: twee scenario's zijn alleen vergelijkbaar als dit gelijk is.
## De eindbaas-arena (final_boss_map.gd) heeft geen map_seed en telt terrain_triangles: zaad "-".
func _map_text() -> String:
	var st: Node = Run.stage
	var m: Node = st.get("map") if st != null and is_instance_valid(st) else null
	if m == null or m.get("stats") == null:
		return "-"
	var s: Dictionary = m.stats
	var sd: Variant = m.get("map_seed")
	return "seed %s obstakels %d decor %d driehoeken %d" % [str(int(sd)) if sd != null else "-", int(s.get("obstacles", 0)),
		int(s.get("decorations", 0)), int(s.get("triangles", s.get("terrain_triangles", 0)))]


func _weapon_text(inv: Node) -> String:
	var out: PackedStringArray = []
	if inv:
		for w in inv.weapons:
			out.append("%s%d" % [w.id, w.level])
	return ",".join(out)


# ================================================================ tijdens het scenario

func _drive() -> void:
	var p: Node = _player()
	var em: Node = _em()
	if p == null or em == null:
		return
	if bool(scn.god) and p.get("health") and p.health.get("max_hp") != null:
		p.health.set("hp", p.health.get("max_hp"))
	if MyTime.paused:
		return
	if str(scn.bot) == "arcs":
		_steer(p, get_physics_process_delta_time())
	if float(scn.credits) > 0.0 and bool(scn.natural) and not _credits_done and float(scn.final_swarm) < 0.0:
		_credits_done = true
		var ss = em.summoner_controller.stage_summoner
		if ss:
			ss.credits += float(scn.credits)
	if bool(scn.hold) and not _groups.is_empty():
		_next_top -= get_physics_process_delta_time()
		if _next_top <= 0.0:
			_next_top = 0.1
			_top_up(em)


## Eén vijand van deze groep op de ring om de speler zetten (zelfde plekken-functie als de oproepers, eigen vijand-toeval).
func _spawn_one(em: Node, g: Dictionary, c: Vector3) -> bool:
	var r: Array = scn.ring
	var pt: Vector3 = em.spawn_positions.get_spawn_position_around(c, float(r[0]), float(r[1]), 50)
	if em.spawn_positions.is_invalid(pt):
		return false
	var s: int = em.spawn_slot(g.t, pt, 0, true, int(g.flags), false, 1.0)
	if s < 0:
		return false
	_mine[em.slot_to_id(s)] = g
	g.have = int(g.have) + 1
	return true


## Een eigen vijand is dood (enemy_died) of terug in de pool (enemy_released, bv. een weggezakt skelet): de groep telt er één minder.
func _on_died(id: int, _p: Vector3, _n: String, _f: int) -> void:
	_gone(id)


## Een vijand erbij tijdens de meting (bijvullen en de gewone oproepers): kills/s en spawns/s scheiden kruip- en kill-last.
func _on_spawned(_id: int) -> void:
	_spawns += 1


func _on_released(id: int, _p: Vector3) -> void:
	_gone(id)


func _gone(id: int) -> void:
	if _mine.is_empty():
		return
	var g: Variant = _mine.get(id)
	if g != null:
		g.have = int(g.have) - 1
		_mine.erase(id)


## Vijanden bijvullen tot het doel per groep (hoogstens `refill` per seconde). Geen scan over alle vijanden: de tellers lopen mee.
func _top_up(em: Node) -> void:
	var t0 := Time.get_ticks_usec()
	var c: Vector3 = em.player_feet()
	var budget := maxi(int(scn.refill) / 10, 1)         # spawns per 0,1 s
	for g in _groups:
		var need := int(g.n) - int(g.have)
		while need > 0 and budget > 0:
			_spawn_one(em, g, c)
			need -= 1
			budget -= 1
	_top_cost += Time.get_ticks_usec() - t0
	_top_n += 1


## De bot van autotest.gd, zonder toeval: in bogen lopen, springen, wegdraaien als hij vastzit.
func _steer(p: Node, d: float) -> void:
	_turn += d
	var pos: Vector3 = p.global_position
	if pos.distance_to(_last_pos) < 0.5 * d:
		_stuck += d
	else:
		_stuck = 0.0
	_last_pos = pos
	var yaw := sin(_turn * 0.4) * 40.0 * d
	if _stuck > 0.5:
		yaw += 120.0 * d
	if p.has_method("add_look"):
		p.add_look(yaw, 0.0)
	if fmod(_turn, 3.0) < d or _stuck > 0.3:
		Input.action_press("jump")
	elif fmod(_turn, 3.0) > 0.1:
		Input.action_release("jump")


## Begintoestand, onafhankelijk van de klok: de plekken van de vijanden ten opzichte van de speler (alleen x en z).
func _setup_checksum() -> float:
	var em: Node = _em()
	var ck := 0.0
	if em:
		var c: Vector3 = em.player_feet()
		for i in em.alive:
			ck += (em.pos[i].x - c.x) * 3.0 + (em.pos[i].z - c.z) * 7.0
	return ck


## Switch-nabootsing met een echte klok: beeldplafond en tikken per beeld zoals de lader (config.txt max_physics_steps 4).
## Samenvoegen golf 3: met de nabootsing (slow > 1, echte klok) zet het plafond Engine.max_fps NIET. De wachttijd van Godot
## zat anders in de werktijd van het volgende beeld en werd dan met slow vermenigvuldigd (beelden van 33 en 70+ ms om en om,
## p95 ~88 ms). Nu vult de nabootsing zelf aan tot 1000 / cap_fps ms (zonder de vblank-trap van 16,7 ms [A]).
func _engine_on() -> void:
	_cap_ms = 0.0
	if int(scn.cap_fps) > 0 and float(scn.slow) > 1.0 and "--fixed-fps" not in OS.get_cmdline_args():
		_cap_ms = 1000.0 / float(scn.cap_fps)
	elif int(scn.cap_fps) > 0:
		_saved_engine["max_fps"] = Engine.max_fps
		Engine.max_fps = int(scn.cap_fps)
	if int(scn.max_steps) > 0:
		_saved_engine["max_physics_steps_per_frame"] = Engine.max_physics_steps_per_frame
		Engine.max_physics_steps_per_frame = int(scn.max_steps)


func _engine_off() -> void:
	_cap_ms = 0.0
	for k in _saved_engine:
		Engine.set(k, _saved_engine[k])
	_saved_engine.clear()


## Wat-als-proef (24-10, Switch-test 5; EIGEN TOEVOEGING, alleen voor metingen op de pc): `--bench-set probe=<pad.gd>`
## laadt een los script (ook buiten res://, bv. in een kladmap) en roept, als het ze heeft, applied(bench) aan na het
## toepassen (vóór de opwarmtijd), measure(bench) bij het begin en finish(bench) aan het einde van de meting. Zo kan een
## proef (een instelling, een Engine-waarde, een signaal los) zonder de spelcode te veranderen; de proef zet zelf terug wat
## hij veranderde. Het resultaat krijgt het veld "probe". Zonder het veld gebeurt er niets.
func _probe_load() -> void:
	_probe = null
	var path := str(scn.get("probe", ""))
	if path == "":
		return
	var sc: Variant = load(path)
	if sc is GDScript and (sc as GDScript).can_instantiate():
		_probe = (sc as GDScript).new()
		print("[bench] proef %s" % path)
		_probe_call("applied")
	else:
		print("[bench] proef niet geladen: %s" % path)


func _probe_call(what: String) -> void:
	if _probe != null and _probe.has_method(what):
		_probe.call(what, self)


## Controlegetal van alle levende vijanden, de speler en de tellers: gelijk = zelfde scenario, zelfde verloop.
func _checksum() -> float:
	var em: Node = _em()
	var ck := 0.0
	if em:
		for i in em.alive:
			ck += em.pos[i].x + em.pos[i].y * 3.0 + em.pos[i].z * 7.0 + em.vel[i].x * 11.0 + em.vel[i].z * 13.0
	var p: Node = _player()
	if p is Node3D:
		var gp: Vector3 = (p as Node3D).global_position
		ck += gp.x * 17.0 + gp.y * 19.0 + gp.z * 23.0
	return ck + float(Run.kills) * 0.001


# ================================================================ rapport

func _stat(a: PackedFloat32Array, from: int = 0) -> Dictionary:
	var n := a.size()
	if n - from <= 0:
		return {"avg": 0.0, "p50": 0.0, "p95": 0.0, "p99": 0.0, "max": 0.0, "low1": 0.0}
	var b := a.slice(from, n)
	b.sort()
	var sum := 0.0
	for v in b:
		sum += v
	var w1 := maxi(int(ceil(b.size() * 0.01)), 1)
	var worst := 0.0
	for i in w1:
		worst += b[b.size() - 1 - i]
	return {"avg": sum / b.size(), "p50": b[int((b.size() - 1) * 0.5)], "p95": b[int((b.size() - 1) * 0.95)],
		"p99": b[int((b.size() - 1) * 0.99)], "max": b[b.size() - 1], "low1": worst / w1}


func _over(a: PackedFloat32Array, limit: float) -> float:
	if a.is_empty():
		return 0.0
	var c := 0
	for v in a:
		if v > limit:
			c += 1
	return 100.0 * c / a.size()


func _window_line() -> void:
	var from := _win_from
	var s := _stat(frames, from)
	var n := frames.size() - from
	_win_i += 1
	var em: Node = _em()
	print("[bench] w%d %d beelden gem %.2f p95 %.2f max %.2f ms (%.0f fps werk) | tikken/beeld %.2f | vijanden %d tik %.2f ms | checksum %.6f" % [
		_win_i, n, s.avg, s.p95, s.max, 1000.0 / maxf(s.avg, 0.001), _avg_i(ticks, from), _alive(),
		float(em.tick_usec_avg) / 1000.0 if em else 0.0, _checksum()])
	_win_from = frames.size()


func _max_recent() -> float:
	var m := 0.0
	for i in range(maxi(frames.size() - 30, 0), frames.size()):
		m = maxf(m, frames[i])
	return m


func _avg_i(a: PackedInt32Array, from: int) -> float:
	if a.size() - from <= 0:
		return 0.0
	var sum := 0
	for i in range(from, a.size()):
		sum += a[i]
	return float(sum) / (a.size() - from)


func _finish() -> void:
	_state = 4
	_probe_call("finish")
	if Events.enemy_spawned.is_connected(_on_spawned):
		Events.enemy_spawned.disconnect(_on_spawned)
	var s := _stat(frames)
	var ph_phys := _stat(ph[0])
	var ph_nat := _stat(ph[1])
	var ph_proc := _stat(ph[2])
	var ph_rest := _stat(ph[3])
	var dr := _stat(draw_ms)
	var gp := _stat(gpu_ms)
	var cr := _stat(cpu_render_ms)
	var et := _stat(enemy_tick)
	var alive_avg := 0.0
	for v in alive_n:
		alive_avg += v
	alive_avg /= maxf(alive_n.size(), 1)
	var secs_wall := (Time.get_ticks_msec() - _t0_ms) / 1000.0
	var ref_end := cpu_ref_ms()
	var ticks_total := 0
	for v in ticks:
		ticks_total += v
	var tpf: float = maxf(float(ticks_total) / maxf(frames.size(), 1), 0.01)
	var phys_t: float = float(ph_phys.avg) / tpf                 # ms per tik (scripts) en per tik (Jolt, berichten)
	var nat_t: float = float(ph_nat.avg) / tpf
	var mem := mem_info()
	var game_s := maxf(float(_t_state), 0.001)                    # gemeten speltijd (s), voor kills/s en spawns/s
	var kills := Run.kills - _kills0
	var res := {
		"bench": VERSION, "id": scn.id, "seed": int(scn.seed), "secs": float(scn.secs), "frames": frames.size(),
		"ms": s, "work_ms": _stat(work), "fps_avg": 1000.0 / maxf(s.avg, 0.001), "fps_1pct_low": 1000.0 / maxf(s.low1, 0.001),
		"over_33ms_pct": _over(frames, 33.4), "over_16ms_pct": _over(frames, 16.8), "ticks_per_frame": _avg_i(ticks, 0),
		"phys_ms": ph_phys.avg, "natik_ms": ph_nat.avg, "proc_ms": ph_proc.avg, "rest_ms": ph_rest.avg,
		"draw_ms": dr.avg, "gpu_ms": gp.avg, "gpu_p95_ms": gp.p95, "render_cpu_ms": cr.avg, "draw_calls": _avg_i(draws, 0),
		"enemies_avg": alive_avg, "enemy_tick_ms": et.avg, "enemy_tick_p95_ms": et.p95, "kills": kills,
		"kills_per_s": kills / game_s, "spawns": _spawns, "spawns_per_s": _spawns / game_s,
		"top_up_ms": float(_top_cost) / 1000.0 / maxf(_top_n, 1), "checksum": _checksum(), "setup_checksum": _setup_ck,
		"map": _map_txt,
		"phys_ms_per_tick": phys_t, "natik_ms_per_tick": nat_t, "ticks_total": ticks_total, "wall_s": secs_wall,
		"low_end": int(preload("res://scripts/core/quality.gd").low_end()), "rust": int(_rust_on()),
		"unlock_all": int(bool(Progress.unlock_all)),
		"mods": mods_applied(),              # eigen toevoeging (mods): [] = gemeten zonder mods (bench_compare.py keurt de rest af)
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), "nodes_start": _nodes0,
		"cpu_ref_start_ms": _ref0, "cpu_ref_end_ms": ref_end, "cpu_ref_ms": minf(_ref0, ref_end),
		"mem_mb": mem.mb, "mem_source": mem.source, "video_mb": mem.video_mb, "mem_start_mb": _mem0,
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"orphans": int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)), "resources": int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)),
		"phys_bodies": int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)), "level": int(Run.inventory.level) if Run.inventory else 0,
		"weapons": _weapon_text(Run.inventory), "headless": DisplayServer.get_name() == "headless",
		"render_thread": 2 if _rt_sep else 1,  # R1: 2 = een eigen render-draad (draw = wachten, gpu/render-cpu als steekproef)
		"physics_hz": int(tick_hz()),
	}
	if _probe != null:
		res["probe"] = str(scn.get("probe", ""))
	# tijd per systeem (24-10, PerfLog [perf sys]): ms per tik en per beeld van de meetpunten, alleen met een PerfLog
	if not _sys0.is_empty() and PERF_LOG.sys_live:
		var sr: Dictionary = PERF_LOG.sys_report(_sys0, PERF_LOG.sys_totals())
		if not sr.is_empty():
			res["sys"] = sr
			print("[bench] systemen tik ms/tik: %s | beeld ms/beeld: %s | meet %.1f paren/tik ~%.3f ms, %.1f/beeld ~%.3f ms" % [
				PERF_LOG.sys_text(sr.tik), PERF_LOG.sys_text(sr.beeld), float(sr.paren_tik), float(sr.kosten_tik_ms),
				float(sr.paren_beeld), float(sr.kosten_beeld_ms)])
	# tellers per speelseconde (24-10, M0): treffers, popups, effecten, klappen, doden, spawns en de grootste golf in een tik
	if not _cnt0.is_empty() and PERF_LOG.sys_live:
		var tl: Dictionary = PERF_LOG.cnt_report(_cnt0, PERF_LOG.cnt_totals())
		if not tl.is_empty():
			tl["golf"] = PERF_LOG.wave_peak_take(1)
			res["tel"] = tl
			print("[bench] tellers per speelseconde: %s" % PERF_LOG.cnt_text(tl, int(tl["golf"])))
	print("[bench] resultaat id=%s secs=%.0f beelden=%d | gem %.2f ms p50 %.2f p95 %.2f p99 %.2f max %.2f | 1%% laag %.1f fps | >33ms %.1f %% | >16ms %.1f %%" % [
		scn.id, float(scn.secs), frames.size(), s.avg, s.p50, s.p95, s.p99, s.max, res.fps_1pct_low, res.over_33ms_pct, res.over_16ms_pct])
	print("[bench] fasen phys %.2f natik %.2f proc %.2f draw %.2f rest %.2f ms/beeld | gpu %.2f (p95 %.2f) render-cpu %.2f ms | draws %.0f | tikken/beeld %.2f | vijanden gem %.0f tik %.3f ms (p95 %.3f) | top-up %.3f ms | kills %d (%.1f/s) spawns %d (%.1f/s)" % [
		ph_phys.avg, ph_nat.avg, ph_proc.avg, dr.avg, ph_rest.avg, gp.avg, gp.p95, cr.avg, res.draw_calls, res.ticks_per_frame, alive_avg, et.avg,
		et.p95, res.top_up_ms, kills, res.kills_per_s, _spawns, res.spawns_per_s])
	print("[bench] ijkmaat %.1f ms begin, %.1f ms eind (lagere is sneller; fase / ijkmaat is vergelijkbaar op een drukke machine) | geheugen %.0f MB (%s, video %.0f MB, begin %.0f) | nodes %d (begin %d) | unlock_all %d" % [
		_ref0, ref_end, mem.mb, mem.source, mem.video_mb, _mem0, res.nodes, _nodes0, res.unlock_all])
	if not (res.mods as Array).is_empty():
		print("[bench] mods aan tijdens de meting: %s (niet vergelijkbaar met de pc)" % ", ".join(PackedStringArray(res.mods)))
	if bool(scn.get("switch_model", false)):
		var fac: Dictionary = switch_factors(alive_avg)
		var sw: Dictionary = switch_model(phys_t * fac.phys + nat_t * fac.natik, ph_proc.avg * fac.proc + ph_rest.avg * fac.rest + dr.avg)
		res["switch_est_ms"] = sw.ms
		res["switch_est_fps"] = sw.fps
		res["switch_est_ticks"] = sw.ticks
		res["switch_est_spiral"] = bool(sw.spiral)
		res["switch_est_calibrated"] = SWITCH_CALIBRATED
		print("[bench] switch-schatting %s %.1f ms/beeld = %.0f fps, %.1f tikken/beeld%s (per tik phys %.2f natik %.2f ms x%.1f/x%.1f; tekenen/GPU niet meegeteld)" % [
			"" if SWITCH_CALIBRATED else "ONGEKALIBREERD", sw.ms, sw.fps, sw.ticks, " SPIRAAL" if sw.spiral else "", phys_t, nat_t, fac.phys, fac.natik])
	print("[bench] checksum %.9f setup %.9f" % [res.checksum, _setup_ck])
	if _open_idx >= 0:
		var spike := 0.0
		for i in range(_open_idx, mini(_open_idx + 30, frames.size())):
			spike = maxf(spike, frames[i])
		var steady := 0.0
		var steady_n := 0
		for i in range(_open_idx + 60, frames.size()):
			steady += frames[i]
			steady_n += 1
		res["open_spike_ms"] = spike
		res["open_steady_ms"] = steady / maxf(steady_n, 1)
		print("[bench] scherm %s open: langste beeld in de eerste 0,5 s %.1f ms, daarna gem %.2f ms per beeld (%d beelden)" % [scn.open, spike,
			res.open_steady_ms, steady_n])
	if "--bench-orphans" in OS.get_cmdline_user_args():
		Node.print_orphan_nodes()                    # alleen in een editor/debug-build: welke nodes hangen nergens meer aan
	if bool(scn.census):
		var c1 := _census()
		res["census"] = {"classes": _top(c1.classes, 10), "scripts": _top(c1.scripts, 10)}
		res["census_diff"] = _census_diff(_census0, c1)
		# samenvoegen golf 3 (PE1 <-> R): geparkeerde projectielen (de pool, LOW_END) staan in de census (het zijn echte nodes in de
		# boom), maar vliegen niet; hoeveel het er zijn, staat apart (ProjectileBase.np_parked_n, zonder pool 0)
		var pb := "res://scripts/combat/projectiles/projectile_base.gd"
		res["census_parked_proj"] = int((load(pb) as Script).get("np_parked_n")) if ResourceLoader.has_cached(pb) else 0
		print("[bench] nodes per klasse %s | per script %s" % [JSON.stringify(res.census.classes), JSON.stringify(res.census.scripts)])
		print("[bench] nodes erbij tijdens de meting (eind - begin) %s | geparkeerde projectielen (pool) %d" % [
			JSON.stringify(res.census_diff), int(res.census_parked_proj)])
	_engine_off()
	if str(scn.leave) == "":
		_close_screen()
	_pending_res = res
	_pending_cli = OS.get_cmdline_user_args().has("--bench") or OS.get_cmdline_user_args().has("--bench-queue")
	if str(scn.leave) != "":
		_begin_leave()
		return
	_after_result(res)


func _after_result(res: Dictionary) -> void:
	_write(res)
	if _queue_file_run:
		_append_results(res)
	_results.append(res)
	last_result = res
	if Input.is_action_pressed("move_forward"):
		Input.action_release("move_forward")
	Input.action_release("jump")
	finished.emit(res)
	var s: Dictionary = res.ms
	if not queue.is_empty():
		_hud_text("KLAAR %s: %.1f ms gem, %.0f fps, 1%% laag %.0f fps\nvolgende scenario over 3 s" % [scn.id, s.avg, res.fps_avg, res.fps_1pct_low])
		get_tree().create_timer(3.0, true, false, true).timeout.connect(_next)
	elif _pending_cli:
		if bool(scn.quit):
			get_tree().quit(0)
	else:
		_hud_text("KLAAR %s\ngem %.1f ms  p95 %.1f  max %.1f  1%% laag %.0f fps\n>33 ms: %.0f %%   vijanden %.0f   kills %.1f/s\nphys %.1f natik %.1f proc %.1f draw %.1f ms\nA = terug naar het menu" % [
			scn.id, s.avg, s.p95, s.max, res.fps_1pct_low, res.over_33ms_pct, res.enemies_avg, res.kills_per_s, res.phys_ms,
			res.natik_ms, res.proc_ms, res.draw_ms])
		_wait_close = true


## Na de meting weg uit de stage (leave = "menu" of "next") en de beelden van die overgang meten: de lag van punt i en u.
func _begin_leave() -> void:
	_state = 6
	_leave_frames = PackedFloat32Array()
	_leave_calm = 0
	_leave_t0 = Time.get_ticks_msec()
	_leave_stage_id = Run.stage.get_instance_id() if Run.stage != null and is_instance_valid(Run.stage) else 0
	_last_us = Time.get_ticks_usec()
	_close_screen()
	print("[bench] overgang begint: %s" % scn.leave)
	if str(scn.leave) == "menu":
		Run.go_to_menu()
	else:
		Run.load_next_stage()


func _leave_sample(now: int) -> void:
	_leave_frames.append((now - _last_us) / 1000.0)
	_last_us = now
	var done := false
	if str(scn.leave) == "menu":
		var cs := get_tree().current_scene
		done = cs != null and str(cs.scene_file_path).ends_with("main_menu.tscn") and Run.stage == null
	else:
		var st: Node = Run.stage
		done = st != null and is_instance_valid(st) and st.get_instance_id() != _leave_stage_id and st.has_method("is_holding") and not st.is_holding()
	_leave_calm = _leave_calm + 1 if done else 0
	var waited := (Time.get_ticks_msec() - _leave_t0) / 1000.0
	if _leave_calm >= 120 or waited > 120.0:
		_finish_leave(waited > 120.0)


func _finish_leave(timeout: bool) -> void:
	var st := _stat(_leave_frames)
	var over100 := 0
	var over50 := 0
	for v in _leave_frames:
		if v > 100.0:
			over100 += 1
		if v > 50.0:
			over50 += 1
	var res := _pending_res
	res["leave"] = str(scn.leave)
	res["leave_frames"] = _leave_frames.size()
	res["leave_max_ms"] = st.max
	res["leave_over_100ms"] = over100
	res["leave_over_50ms"] = over50
	res["leave_wall_s"] = (Time.get_ticks_msec() - _leave_t0) / 1000.0
	res["leave_timeout"] = timeout
	print("[bench] overgang %s klaar: %d beelden, langste %.0f ms, %d beelden > 100 ms, %d > 50 ms, %.1f s echte tijd%s" % [scn.leave, _leave_frames.size(),
		st.max, over100, over50, res.leave_wall_s, " (TIME-OUT)" if timeout else ""])
	_state = 4
	_after_result(res)


## results.json naast queue.json: alle uitkomsten van deze queue achter elkaar; na de laatste wordt queue.running.json -> queue.done.json.
func _append_results(res: Dictionary) -> void:
	var dir := GATE.bench_dir()
	make_dir(dir)
	var p := dir.path_join("results.json")
	_queue_results.append({"scenario": scn, "result": res})
	var all: Array = _queue_results
	var f := FileAccess.open(p, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(all, "  "))
		f.close()
	if queue.is_empty():
		_queue_file_run = false
		var run_p := ProjectSettings.globalize_path(dir.path_join("queue.running.json"))
		if FileAccess.file_exists(run_p):
			DirAccess.rename_absolute(run_p, ProjectSettings.globalize_path(dir.path_join("queue.done.json")))
		print("[bench] queue klaar: %d resultaten in %s" % [all.size(), p])


## Wat zijn al die nodes? Alle klassen en scripts in de boom (bij begin en eind van de meting; megakip 19-10: 11.000 nodes
## laat in de run tegen 7.900 aan het begin, met maar 60 vijanden en toch 9 fps). Een script zonder pad (ingebouwd of een
## binnenklasse) telt als "(ingebouwd)": een lege sleutel brak ConvertFrom-Json in bench_pc.ps1 (tegencheck 19-10).
func _census() -> Dictionary:
	var by_class := {}
	var by_script := {}
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var c := n.get_class()
		by_class[c] = int(by_class.get(c, 0)) + 1
		var sc: Variant = n.get_script()
		if sc is Script:
			var f := (sc as Script).resource_path.get_file()
			if f == "":
				f = "(ingebouwd)"
			by_script[f] = int(by_script.get(f, 0)) + 1
		for ch in n.get_children():
			stack.append(ch)
	return {"classes": by_class, "scripts": by_script}


## Verschil eind - begin per klasse en script, de 12 grootste (in absolute waarde): waar komen de nodes vandaan.
func _census_diff(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := {}
	for part in ["classes", "scripts"]:
		var da: Dictionary = a.get(part, {})
		var db: Dictionary = b.get(part, {})
		var d := {}
		for k in db:
			var v := int(db[k]) - int(da.get(k, 0))
			if v != 0:
				d[k] = v
		for k in da:
			if not db.has(k):
				d[k] = -int(da[k])
		var keys: Array = d.keys()
		keys.sort_custom(func(x: Variant, y: Variant) -> bool: return absi(int(d[x])) > absi(int(d[y])))
		var top := {}
		for i in mini(12, keys.size()):
			top[keys[i]] = d[keys[i]]
		out[part] = top
	return out


func _top(d: Dictionary, n: int) -> Dictionary:
	var keys: Array = d.keys()
	keys.sort_custom(func(a: Variant, b: Variant) -> bool: return int(d[a]) > int(d[b]))
	var out := {}
	for i in mini(n, keys.size()):
		out[keys[i]] = d[keys[i]]
	return out


func _rust_on() -> bool:
	var em: Node = _em()
	return em != null and em.get("_rs") != null


func _write(res: Dictionary) -> void:
	var dir := _out_dir
	make_dir(dir)
	# in een queue met een volgnummer: dezelfde id twee keer in één queue overschrijft dan niets (results.json heeft alles)
	var qn := int(scn.get("queue_index", 0))
	var path := dir.path_join("%s_s%d%s.json" % [scn.id, int(scn.seed), ("_q%d" % qn) if qn > 0 else ""])
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"scenario": scn, "result": res}, "  "))
		f.close()
		print("[bench] geschreven %s" % path)
