extends Node
## Poort naar de Bench (EIGEN TOEVOEGING, megakip 19-10 punt t; niet in het origineel) [A]. Autoload "BenchGate"
## (project.godot): klein en altijd geladen. De Bench zelf (scripts/tools/bench.gd, ~1500 regels) en het debug-menu
## (scripts/ui/debug_menu.gd) laden pas bij gebruik: een groot script compileren kost op de pc ~200 ms en op de Switch
## waarschijnlijk 1-2 s, en dat hoort niet bij het opstarten [A]. Hier staat alleen wat daarvoor al nodig is:
##   - `map_seed` / `seed_for_map()`: het zaad van de kaart (map.gd vraagt het); -1 = zoals altijd een nieuw zaad
##   - `menu_allowed()`: mag het debug-menu open (Switch en Switch-stand altijd; pc met `-- --debug-menu`)
##   - `open_menu()` (afspraak C2): de rij "Debug" in Instellingen > Other (settings_window.gd) roept dit aan
##   - de knoppen: LB + RB ingedrukt en dan Y (pad), of F9 (pc); in een run opent eerst het pauzemenu
##   - de opdrachtregel: `-- --bench <naam>`, `-- --bench-queue <bestand>`, `-- --bench-list`
##   - het hoofdmenu herkennen (zonder main_menu.gd): dan start een CLI-scenario of een queue.json in de bench-map
## Bij een Bench-opdracht op de opdrachtregel zet de poort meteen Progress.volatile (niets naar de save), zonder
## progress.gd te wijzigen.

const BENCH_PATH := "res://scripts/tools/bench.gd"
const QUALITY := preload("res://scripts/core/quality.gd")
const MENU_WAIT_FRAMES := 2              # zoveel beelden staat het hoofdmenu er (zijn _ready is klaar) voor de Bench start

static var map_seed := -1                # >= 0: Map.build gebruikt dit zaad (map.gd, seed_for_map)
static var cli_started := false          # de opdrachtregel heeft al een scenario gestart (niet nog eens bij het menu)
static var instance: Node = null         # de poort zelf (de autoload)
static var dir_override := ""            # voor tests: een eigen map in plaats van user://bench
static var allow_override := false       # voor tests: het menu mag ook zonder Switch of --debug-menu

var bench: Node = null
var _menu_frames := 0
var _menu_scene := ""                    # application/run/main_scene als res://-pad (een uid:// omgezet)
var _menu_uid := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	instance = self
	set_physics_process(false)
	var a := OS.get_cmdline_user_args()
	if is_cli():
		# een meting vanaf de opdrachtregel schrijft nooit in de save (zoals --no-save); Progress staat al klaar
		var prog := get_node_or_null("/root/Progress")
		if prog:
			prog.set("volatile", true)
	var ms := str(ProjectSettings.get_setting("application/run/main_scene", ""))
	_menu_scene = ms
	if ms.begins_with("uid://"):
		_menu_uid = ms
		var id := ResourceUID.text_to_id(ms)
		_menu_scene = ResourceUID.get_id_path(id) if ResourceUID.has_id(id) else ""
	# alleen tot het eerste hoofdmenu kijken (of er een opdracht of queue.json is); daarna kost de poort niets per beeld
	set_process(not "--autotest" in a and not "--meter" in a)


## Is er een Bench-opdracht op de opdrachtregel?
static func is_cli() -> bool:
	var a := OS.get_cmdline_user_args()
	return "--bench" in a or "--bench-queue" in a or "--bench-list" in a


## map.gd: het zaad voor de kaart (Bench-scenario), of -1 (dan randomize zoals altijd).
func seed_for_map() -> int:
	return map_seed


## De Bench, geladen bij het eerste gebruik.
func get_bench() -> Node:
	if bench == null:
		bench = (load(BENCH_PATH) as GDScript).new()
		bench.name = "Bench"
		add_child(bench)
	return bench


## Afspraak C2: het debug-menu openen (Instellingen > Other > Debug, of de knoppen). In een lopende run die nog niet op
## pauze staat opent eerst het pauzemenu (de run staat dan stil onder het menu); in de run past START het scenario toe
## in de lopende stage.
func open_menu() -> Node:
	if bench != null and bench.busy():
		return null                          # er loopt een meting: eerst die af laten maken
	var in_run := bool(Run.in_run) and Run.stage != null and is_instance_valid(Run.stage)
	if in_run and not MyTime.paused:
		var ui: Variant = Run.stage.get("ui")
		if ui is Node and is_instance_valid(ui) and (ui as Node).has_method("toggle_pause_menu"):
			(ui as Node).call("toggle_pause_menu")
	return get_bench().open_menu(in_run)


## Debug-run (EIGEN TOEVOEGING, megakip 24-10): de rijen "Debug-run" in Instellingen > Other (alleen in het hoofdmenu).
## stage 0..2 of "final". Zie Bench.PLAY_LOADOUTS.
func start_debug_run(stage: Variant) -> void:
	if bench != null and bench.busy():
		return
	get_bench().start_play(stage)


## Testprofiel van de Switch-lader (R1, 25-10; EIGEN TOEVOEGING, plan30 kevin_tests): zodat megakip alle tests in één sessie doet,
## zonder de SD-kaart naar de pc te brengen. Schrijft save/config_test.txt (= user://config_test.txt: de lader gebruikt zijn
## save-map als user://, net als config.txt; zie megabonk-nx/README.md, "Testprofiel"), of haalt het weg voor 'gewoon'. De lader
## leest het bij de VOLGENDE start na config.txt (elke sleutel daarin wint) en schrijft "[cfg] profiel: ..." in het logboek.
##   'gewoon'        geen bestand (alleen config.txt)
##   'render'        render_thread 1 (Godot tekent op een eigen render-draad)
##   'render+kernen' render_thread 1, thread_cores 2 (de draden van Godot en Mesa van kern 0 af)
##   'render+30'     render_thread 1, max_physics_steps 2 (VSync 'Half', het plafond van 30, zet het spel zelf)
## Alleen op de Switch (switch_nx); `path` alleen voor tests (dan ook op de pc). false = niets gedaan: geen Switch, een onbekende
## naam of een schrijffout.
static func write_loader_profile(naam: String, path := "") -> bool:
	const PROFILES := {
		"gewoon": [],
		"render": ["render_thread 1"],
		"render+kernen": ["render_thread 1", "thread_cores 2"],
		"render+30": ["render_thread 1", "max_physics_steps 2"],
	}
	if not PROFILES.has(naam) or (path == "" and not OS.has_feature("switch_nx")):
		return false
	var p := path if path != "" else "user://config_test.txt"
	var lines: Array = PROFILES[naam]
	var ok := true
	if lines.is_empty():
		if FileAccess.file_exists(p):
			ok = DirAccess.remove_absolute(p) == OK and not FileAccess.file_exists(p)
	else:
		var f := FileAccess.open(p, FileAccess.WRITE)
		if f == null:
			return false
		f.store_string("# testprofiel %s (Megabonk debugmenu)\n%s\n" % [naam, "\n".join(PackedStringArray(lines))])
		ok = f.get_error() == OK
		f.close()
	if OS.has_feature("switch_nx"):
		print("[bench] testprofiel '%s' %s (de lader leest het bij de volgende start)" % [naam, "klaar" if ok else "lukte niet"])
	return ok


## Samenvoegen golf 3 (U <-> R, review R): welk testprofiel staat nu in save/config_test.txt? De eerste regel die
## write_loader_profile schrijft ('# testprofiel <naam> (Megabonk debugmenu)'); geen bestand = 'gewoon'; een bestand zonder die
## regel (met de hand gemaakt) = 'eigen'. Zo toont het debugmenu na een herstart de echte stand, niet 'gewoon'. Alleen op de
## Switch (switch_nx); `path` alleen voor tests. Leest hoogstens één regel.
static func read_loader_profile(path := "") -> String:
	if path == "" and not OS.has_feature("switch_nx"):
		return ""
	var p := path if path != "" else "user://config_test.txt"
	if not FileAccess.file_exists(p):
		return "gewoon"
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return "eigen"
	var first := f.get_line().strip_edges()
	f.close()
	const HEAD := "# testprofiel "
	if first.begins_with(HEAD):
		var naam := first.substr(HEAD.length()).get_slice(" ", 0)
		if naam in ["render", "render+kernen", "render+30"]:
			return naam
	return "eigen"


## Map voor queue.json, results.json en de JSON van elke meting: user://bench (op de SD: save/bench/), of
## `--bench-dir <map>`. Wordt gemaakt als hij er nog niet is.
static func bench_dir() -> String:
	if dir_override != "":
		return dir_override
	var a := OS.get_cmdline_user_args()
	var i := a.find("--bench-dir")
	return a[i + 1] if i >= 0 and i + 1 < a.size() else "user://bench"


## Mag het debug-menu open? Op de Switch (ook de Switch-stand op de pc, `-- --low-end`) of met `-- --debug-menu` (afspraak
## C2; dezelfde regel als de rij "Debug" in settings_window.gd).
static func menu_allowed() -> bool:
	return allow_override or OS.has_feature("switch_nx") or QUALITY.low_end() or "--debug-menu" in OS.get_cmdline_user_args()


## Is dit het hoofdmenu? (res://-pad of uid, zoals Data._is_menu)
func _is_menu(scene: Node) -> bool:
	if scene == null:
		return false
	var p := scene.scene_file_path
	if p == "":
		return false
	return p == _menu_scene or (_menu_uid != "" and ResourceUID.path_to_uid(p) == _menu_uid)


## Tot het eerste hoofdmenu: staat het er MENU_WAIT_FRAMES beelden, dan de opdrachtregel of queue.json, en klaar.
func _process(_d: float) -> void:
	if Run.stage != null:
		set_process(false)                    # een testscène of autotest zonder menu: niets te doen
		return
	if not _is_menu(get_tree().current_scene):
		_menu_frames = 0
		return
	_menu_frames += 1
	if _menu_frames < MENU_WAIT_FRAMES:
		return
	set_process(false)
	_on_menu()


func _on_menu() -> void:
	var a := OS.get_cmdline_user_args()
	if cli_started:
		return
	if "--bench-list" in a:
		get_bench().print_presets()
		get_tree().quit()
		return
	var qi := a.find("--bench-queue")
	if qi >= 0 and qi + 1 < a.size():
		var list: Array = get_bench().queue_from(a[qi + 1])
		if not list.is_empty():
			cli_started = true
			get_bench().start_queue(list)
			return
	if "--bench" in a:
		var s: Dictionary = get_bench().cli_scenario()
		if not s.is_empty():
			cli_started = true
			get_bench().start(s)
			return
	# queue.json in de bench-map (Switch: save/bench/queue.json): de Bench laadt alleen als het bestand er is
	if FileAccess.file_exists(bench_dir().path_join("queue.json")):
		get_bench().on_menu_ready()


## LB + RB ingedrukt en dan Y (pad), of F9 (pc): het debug-menu, in het hoofdmenu of in een run (dan eerst pauze).
func _input(ev: InputEvent) -> void:
	var hit := false
	if ev is InputEventJoypadButton:
		if not (ev as InputEventJoypadButton).pressed or (ev as InputEventJoypadButton).button_index != JOY_BUTTON_Y:
			return
		var dev := (ev as InputEventJoypadButton).device
		hit = Input.is_joy_button_pressed(dev, JOY_BUTTON_LEFT_SHOULDER) and Input.is_joy_button_pressed(dev, JOY_BUTTON_RIGHT_SHOULDER)
	elif ev is InputEventKey:
		var k := ev as InputEventKey
		hit = k.pressed and not k.echo and k.keycode == KEY_F9
	if not hit or not menu_allowed():
		return
	if bench != null and (bench.busy() or (bench.menu != null and is_instance_valid(bench.menu))):
		return                               # er loopt al een meting, of het menu is al open
	if Run.transition != null and Run.transition.is_transitioning():
		return                               # niet midden in een schermovergang
	open_menu()
	get_viewport().set_input_as_handled()
