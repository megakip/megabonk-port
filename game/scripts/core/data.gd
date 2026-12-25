extends Node
## Speldata van Megabonk (JSON uit megabonk/data, gekopieerd naar res://data door
## scripts/mb_godot_export.py) en paden naar de omgezette assets (res://assets/mb).
##
## Verwijzingen in de data hebben de vorm "Type:Naam@bestand#pathID" (bv. "WeaponData:WeaponAegis@sharedassets1.assets#8606").
## Data.ref() geeft voor een data-klasse de JSON terug; Data.asset() geeft het res://-pad van een mesh, texture,
## materiaal, prefab of geluid.
##
## Laadbundels (voor de Switch, README "Switch: laden"): in een export leest Data alle JSON uit één datapack
## (res://bundles/data.mbpack) en zet de laadbundels (boot, map_<Map>, final) in de cache, zodat load() geen bestand
## meer opent. Op de pc alleen met "-- --bundles" (uit res://.godot/mb_bundles/); "-- --no-bundles" zet ze uit. Zonder
## bundels werkt alles zoals eerst, met losse bestanden. Maken: scripts/tools/build_bundles.gd (de export doet dat zelf).
##
## Achtergrond-laden in het hoofdmenu (README "Switch: laden"): de eerste stage van een sessie compileert ~100 scripts
## (pc-release 76-78 % van "Stage: gebouwd"; Switch geschat 7-10 s) en laadt de map-bundel in het laadscherm (Switch
## 3,2 s) [M]. Staat het hoofdmenu een paar beelden (het eerste is dan getekend), dan laadt Data die alvast met
## ResourceLoader.load_threaded_request, één tegelijk: eerst de map-bundel (die zet hij daarna een deel per beeld onder
## de eigen paden), dan de scripts van de eerste stage, en houdt alles vast. load_bundle haalt de bundel dan uit de
## cache; load() van een script dat al geladen is compileert niets. Start de speler eerder, dan wacht het spel op wat nog
## loopt (hetzelfde werk, niets dubbel); zodra er een stage is begint er niets nieuws meer. Zelfde scripts en resources,
## alleen eerder geladen. Uit met "-- --no-preload" (en bij --autotest, --meter, --bench en de opname: daar staat geen
## menu, of een meting wil een vaste stand). Zolang er een knop ingedrukt is (en BG_INPUT_QUIET erna) en na een traag
## beeld wacht het laden, en op zwakke hardware zit er BG_SCRIPT_GAP beelden tussen twee scripts: het menu bleef op de
## Switch ~30 s haperen (Switch-test 4: 21 beelden boven 100 ms, samen 9 s) [M]; zo komt het werk tussen het bladeren.
## Volgorde (21-10): de map-bundel, dan wat het menu zelf nog laadt (de item-scripts van Unlocks, de modellen van
## aangezette mods), dan de scripts van de eerste stage. Op de Switch was de bundel na 11 s klaar en de 49 scripts na
## 32 s [M] Switch-test 4; de item-scripts stonden achteraan.

const ROOT := "res://data/"
const ASSETS := "res://assets/mb/"
const MODS_DIR := "res://mods/"     # eigen toevoeging (mods): mod.json en _mods.json staan in de datapack als die ze heeft
const DATA_PACK := preload("res://scripts/core/data_pack.gd")
const BUNDLE_DIR_EXPORT := "res://bundles/"
const BUNDLE_DIR_PC := "res://.godot/mb_bundles/"
const MODS_PATH := "res://scripts/core/mods.gd"
const MODS_SAVE := "user://save/mods.json"   # zelfde bestand als SAVE_PATH in mods.gd (afspraak C7)
## Unlocks, de eerste keer een item kiezen: UnlocksWindow.description -> ItemRegistry.offer laadt en compileert de
## item-scripts, 195 ms op de pc zonder achtergrond-laden [M] (laden-2, probe_unlocks; Switch een veelvoud [A]). In het
## achtergrond-laden direct na de map-bundel, met ItemRegistry.data_for (alle ItemData) als stap op de hoofddraad.
const BG_ITEM_REGISTRY := "res://scripts/progression/item_registry.gd"
const BG_ITEM_DIR := "res://scripts/progression/items"
const BG_STEP_ITEM_DATA := "@item_data"     # stap in de wachtrij (geen pad): ItemRegistry.data_for("") vooraf
const BG_MENU_FRAMES := 5           # zoveel beelden staat het hoofdmenu er voor het achtergrond-laden begint
const BG_MENU_LOST_FRAMES := 60     # zoveel beelden zonder herkend menu: een logregel (Switch), het laden wacht dan nog
const BG_REG_PER_FRAME := 150       # zoveel resources van een achtergrond-bundel per beeld onder hun pad (take_over_path)
const BG_INPUT_QUIET_MS := 250      # na de laatste ingedrukte knop zo lang niets nieuws laden (bladeren blijft vloeiend)
const BG_HOLD_MAX_MS := 3000        # vangnet: nooit langer achter elkaar wachten (een knop die blijft hangen)
const BG_SLOW_FRAME := 0.1          # s echte tijd tussen twee _process-aanroepen: na een beeld dat langer duurde ...
                                    # (niet de delta: die kapt Godot af op max_physics_steps_per_frame x 20 ms + rest;
                                    # de Switch-lader zet 4 stappen, dus < 0,1 s; proef: 400 ms stil gaf delta 0,06-0,10 s [M])
const BG_SLOW_WAIT := 3             # ... zoveel beelden wachten
const BG_SCRIPT_GAP := 3            # zwakke hardware: zoveel beelden tussen twee scripts (pc 0)
const SAFE_MEMO_MAX := 4096         # vangnet voor de memo van _safe (C1): meer verschillende namen bestaan er niet in de data

var _cache := {}
var _index := {}
var _strings := {}
var _enums := {}
var _asset_index := {}
var bundles_on := false             # waar = datapack en laadbundels gebruiken
var bundle_dir := ""
var _pack: DATA_PACK = null         # de datapack (scripts/core/data_pack.gd) of null
var _missing := {}                  # res://-paden zonder bestand: niet elke keer opnieuw zoeken
var _safe_memo := {}                # naam -> bestandsnaam-veilige naam (C1, zie _safe)
var _bundles := {}                  # naam -> geladen bundel; houdt zijn resources de hele sessie vast
var _record := false                # "-- --bundle-record": effecten melden (scripts/tools/bundle_record.gd)
var _warmup := false                # vooraf tekenen bij elke stage (scripts/stage/warmup.gd)
var _reg := {}                      # bundel -> [bundel, volgende index, start ms, aantal]: nog niet alles onder zijn pad
var _menu_scene := ""               # application/run/main_scene: het hoofdmenu (res://-pad; een uid:// is omgezet, zie _ready)
var _menu_uid := ""                 # dezelfde instelling als het een uid:// is (ook daarmee wordt de scène herkend)
var _bg_wait_frames := 0            # beelden dat het menu nog niet herkend is (logregel na BG_MENU_LOST_FRAMES)
var _bg_state := 0                  # achtergrond-laden: 0 uit, 1 wacht op het menu, 2 bezig, 3 klaar
var _bg_frames := 0
var _bg_queue: PackedStringArray = []
var _bg_cur := ""                   # wat nu op de achtergrond laadt ("" = niets)
var _bg_bundle := ""                # de map-bundel die op de achtergrond laadt of laadde
var _bg_held: Array = []            # wat op de achtergrond laadde (scripts): de hele sessie vast
var _bg_t0 := 0
var _bg_log := false                # meetregels (Switch, of --perf-log)
var _bg_quiet_until := 0            # ms: tot dan geen achtergrondwerk (knop ingedrukt)
var _bg_wait := 0                   # beelden wachten tussen twee scripts (BG_SCRIPT_GAP)
var _bg_wait_slow := 0              # beelden wachten na een traag beeld (BG_SLOW_WAIT); loopt gelijk op met _bg_wait
var _bg_gap := 0                    # BG_SCRIPT_GAP op zwakke hardware, anders 0
var _bg_held_input := 0             # beelden gewacht door een knop (logregel)
var _bg_held_slow := 0              # beelden gewacht na een traag beeld (logregel)
var _bg_held_gap := 0               # beelden gewacht tussen twee scripts, zonder traag beeld (logregel; 21-10 apart geteld)
var _bg_pressed := {}               # ingedrukte knoppen en toetsen (alleen gevolgd tijdens het achtergrond-laden)
var _bg_hold_t0 := 0                # ms: begin van het wachten door een knop (BG_HOLD_MAX_MS)
var _bg_last_us := 0                # µs: vorige _process tijdens het achtergrond-laden (echte beeldtijd, BG_SLOW_FRAME)
var _bg_item_done := false          # de stap BG_STEP_ITEM_DATA is gedaan
var _bg_mod_paths := {}             # eigen toevoeging (mods): paden uit preload_hint(); vast via mods.gd scene(), niet _bg_held


## Vóór de andere autoloads (Data staat bovenaan): de bootbundel moet in de cache staan voordat hun scripts laden.
func _init() -> void:
	var args := OS.get_cmdline_user_args()
	_record = "--bundle-record" in args
	bundles_on = (OS.has_feature("template") or "--bundles" in args) and not "--no-bundles" in args
	if not bundles_on:
		return
	bundle_dir = BUNDLE_DIR_EXPORT if OS.has_feature("template") else BUNDLE_DIR_PC
	var p := DATA_PACK.new()
	if p.open(bundle_dir + "data.mbpack"):
		_pack = p
		load_bundle("boot")
	else:
		bundles_on = false


func _ready() -> void:
	_index = load_json(ROOT + "_index.json", {})
	_strings = load_json(ROOT + "strings_en.json", {})
	_enums = load_json(ROOT + "enums.json", {})
	_asset_index = load_json(ASSETS + "asset_index.json", {})
	var args := OS.get_cmdline_user_args()
	if _record:
		add_child((load("res://scripts/tools/bundle_record.gd") as GDScript).new())
	# bij elke stage: de scripts die pas tijdens het spelen laden alvast laden, en vooraf tekenen
	# (scripts/stage/warmup.gd: met de laadbundels, of "-- --warmup"). Events en Run via de boom: een verwijzing bij
	# naam zou hun scripts al laden als Data compileert, vóór de bootbundel.
	_warmup = (bundles_on or "--warmup" in args) and not "--no-warmup" in args
	if bundles_on or _warmup:
		_connect_stage.call_deferred()
	_set_menu_scene(str(ProjectSettings.get_setting("application/run/main_scene", "")))
	var no_bg := "--no-preload" in args or "--autotest" in args or "--meter" in args or "--bench" in args \
			or "--bench-queue" in args or _record
	_bg_state = 0 if no_bg or (_menu_scene == "" and _menu_uid == "") else 1
	set_process(_bg_state == 1)
	set_process_input(false)
	# afspraak C3 (mods): staat scripts/core/mods.gd er, dan past die de data aan; zonder aangezette mods verandert er
	# niets. Geen preload: dan compileerde mods.gd al met Data, vóór de bootbundel. Alleen laden als er een mod aan kan
	# staan (-- --mods of een mods-save; zelfde regel als mods.gd apply): mods.gd compileren kost 2,8-3 ms op de pc [M]
	# (review mods), op de Switch een veelvoud [A], ook zonder mods.
	if _mods_possible(args) and ResourceLoader.exists(MODS_PATH):
		var mods: Script = load(MODS_PATH)
		if mods != null and mods.can_instantiate() and _script_has(mods, "apply"):
			mods.call("apply", self)


## Kan er een mod aan staan? -- --mods (of --mods=...), of de mods-save bestaat; nooit met --no-mods. Dezelfde regel als
## mods.gd apply (zonder save en zonder --mods doet die niets).
static func _mods_possible(args: PackedStringArray) -> bool:
	if "--no-mods" in args:
		return false
	for a in args:
		if a == "--mods" or a.begins_with("--mods="):
			return true
	return FileAccess.file_exists(MODS_SAVE)


func _exit_tree() -> void:
	# afsluiten terwijl er iets op de achtergrond laadt: eerst dat af laten maken (geen thread meer bij het opruimen)
	if _bg_cur != "":
		ResourceLoader.load_threaded_get(_bg_cur)
		_bg_cur = ""


func _connect_stage() -> void:
	get_node("/root/Events").connect("stage_started", _on_stage_started)


func _on_stage_started(_i: int) -> void:
	var stage: Variant = get_node("/root/Run").get("stage")
	if not (stage is Node) or not is_instance_valid(stage):
		return
	# scripts die het spel anders pas tijdens het spelen laadt (een wapen- of itemsoort; bundles/manifest.json
	# play_scripts): nu laden, de stage houdt ze vast zolang hij bestaat (daarna gaan ze weg zoals eerst)
	var held: Array = []
	for sp in bundle_list("scripts"):
		var s: Resource = load(sp)
		if s:
			held.append(s)
	(stage as Node).set_meta("mb_play_scripts", held)
	if _warmup:
		(stage as Node).add_child((load("res://scripts/stage/warmup.gd") as GDScript).new())


func load_json(path: String, fallback: Variant = null) -> Variant:
	if _cache.has(path):
		return _cache[path]
	if _missing.has(path):
		return fallback
	var parsed: Variant = null
	if _pack and _pack.has(path):
		parsed = _pack.read(path)
	elif _pack_says_missing(path) or not FileAccess.file_exists(path):
		if path.begins_with("res://"):
			_missing[path] = true
		return fallback
	else:
		parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed == null:
		push_error("Data: kan %s niet lezen" % path)
		return fallback
	_cache[path] = parsed
	return parsed


## Een JSON als nieuwe waarde, niet gedeeld met de cache: hetzelfde als
## JSON.parse_string(FileAccess.get_file_as_string(pad)), en null als het bestand ontbreekt of stuk is.
func json_copy(path: String) -> Variant:
	if _record and path.begins_with(ASSETS + "fx/") and not path.get_file().begins_with("_"):
		print("[bundle] fx ", path)
	if _pack and _pack.has(path):
		return _pack.read(path)
	if not file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))


## FileAccess.file_exists, maar uit de datapack en met onthouden missers (res://).
func file_exists(path: String) -> bool:
	if _pack and _pack.has(path):
		return true
	if _missing.has(path):
		return false
	if not _pack_says_missing(path) and FileAccess.file_exists(path):
		return true
	if path.begins_with("res://"):
		_missing[path] = true
	return false


## De datapack heeft elke JSON onder res://data en res://assets/mb (de export bouwt hem uit precies die bestanden):
## staat zo'n pad er niet in, dan bestaat het niet en hoeft niemand te zoeken (op de Switch kost ook zoeken tijd).
## res://mods alleen als de datapack die map kent (gebouwd met mods; een oudere datapack of -NoMods heeft hem niet).
func _pack_says_missing(path: String) -> bool:
	if _pack == null or not path.ends_with(".json"):
		return false
	if path.begins_with(ROOT) or path.begins_with(ASSETS):
		return true
	return path.begins_with(MODS_DIR) and _pack.list_dir(MODS_DIR) != null


## Inhoud van een res://-map: in een export ResourceLoader.list_directory (echte namen, geen .import), op de pc
## DirAccess.get_files_at. Met de datapack uit zijn index (dezelfde lijst als in de export), zonder de map te lezen.
func list_dir(dir: String) -> PackedStringArray:
	if _pack:
		var l: Variant = _pack.list_dir(dir)
		if l != null:
			return l
	return ResourceLoader.list_directory(dir) if OS.has_feature("template") else DirAccess.get_files_at(dir)


## Laadbundel `naam` ("boot", "map_MapForest", "final") laden en elke resource onder zijn eigen pad in de cache zetten;
## daarna geeft load(pad) hem zonder een bestand te openen. Een resource die al in de cache staat blijft staan. De
## bundel blijft in het geheugen (ook na een scènewissel, dus terug naar het menu laadt niets opnieuw). Zonder bundels
## of als de bundel er niet is: false, en alles laadt zoals eerst. Laadde hij al op de achtergrond (hoofdmenu), dan
## wacht dit op wat daarvan nog loopt.
func load_bundle(bundle_name: String) -> bool:
	if _pack == null:
		return false
	var t := Time.get_ticks_msec()
	if _reg.has(bundle_name):
		_register_some(-1)
		print("Data: bundel %s van de achtergrond afgemaakt in %d ms" % [bundle_name, Time.get_ticks_msec() - t])
	if _bundles.has(bundle_name):
		return true
	if not _pack.bundles.has(bundle_name):
		return false
	var path := bundle_dir + bundle_name + ".res"
	var b: Resource = null
	var waited := _bg_cur == path
	if waited:
		# laadt nog op de achtergrond (de speler startte meteen): daarop wachten, niet nog een keer laden
		b = ResourceLoader.load_threaded_get(path)
		_bg_cur = ""
	else:
		b = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE)
	if b == null:
		return false
	_reg[bundle_name] = [b, 0, t, 0]
	_register_some(-1)
	if waited:
		print("Data: bundel %s: op de achtergrond gewacht, samen %d ms" % [bundle_name, Time.get_ticks_msec() - t])
	return true


## Resources van een geladen bundel onder hun eigen pad in de cache zetten: hoogstens `limit` per aanroep (achtergrond:
## een deel per beeld), of alles (-1). Is een bundel helemaal klaar, dan houdt Data hem vast en schrijft de regel
## "Data: bundel ... geladen".
func _register_some(limit: int) -> void:
	for bn in _reg.keys():
		var e: Array = _reg[bn]
		var b: Resource = e[0]
		var paths: PackedStringArray = b.get_meta("paths", PackedStringArray())
		var res: Array = b.get_meta("res", [])
		var end := mini(paths.size(), res.size())
		var i: int = e[1]
		var stop := end if limit < 0 else mini(end, i + limit)
		var n: int = e[3]
		while i < stop:
			var r: Resource = res[i]
			if r != null and not ResourceLoader.has_cached(paths[i]):
				r.take_over_path(paths[i])
				n += 1
			i += 1
		e[1] = i
		e[3] = n
		if i < end:
			return
		_reg.erase(bn)
		# wat los blijft (cubemaps, shaders): ook laden en vasthouden, dan compileert een shader niet bij elke stage opnieuw
		var held: Array = [b]
		for hp in b.get_meta("hold", PackedStringArray()):
			var h: Resource = load(hp)
			if h:
				held.append(h)
		_bundles[bn] = held
		var bg: bool = bn == _bg_bundle and _bg_state == 2
		print("Data: bundel %s geladen (%d van %d resources, %d ms%s)" % [bn, n, paths.size(), Time.get_ticks_msec() - int(e[2]),
			", achtergrond" if bg else ""])
		if bg:
			# de scripts die de stage bij de start laadt (play_scripts, _on_stage_started) ook alvast
			for sp in b.get_meta("scripts", PackedStringArray()):
				_bg_queue.append(str(sp))


# ---------------------------------------------------------------------------------------------------- achtergrond
## Knoppen en toetsen (geen sticks: een stick die een beetje afwijkt zou het laden altijd stilzetten). Alleen aan zolang
## het achtergrond-laden loopt (set_process_input in _bg_start en aan het eind).
func _input(ev: InputEvent) -> void:
	var k: Variant = null
	if ev is InputEventJoypadButton:
		k = Vector2i(ev.device, (ev as InputEventJoypadButton).button_index)
	elif ev is InputEventKey:
		k = int((ev as InputEventKey).physical_keycode)
	elif ev is InputEventMouseButton:
		k = "m%d" % (ev as InputEventMouseButton).button_index
	if k == null:
		return
	if ev.is_pressed():
		_bg_pressed[k] = true
	else:
		_bg_pressed.erase(k)
	_bg_quiet_until = Time.get_ticks_msec() + BG_INPUT_QUIET_MS


static func _still_pressed(k: Variant) -> bool:
	if k is Vector2i:
		return Input.is_joy_button_pressed((k as Vector2i).x, (k as Vector2i).y as JoyButton)
	if k is int:
		return Input.is_physical_key_pressed(int(k) as Key)
	return Input.is_mouse_button_pressed(int(str(k).substr(1)) as MouseButton)


func _process(_d: float) -> void:
	if _bg_state == 1:
		_bg_wait_menu()
	elif _bg_state == 2:
		var now_us := Time.get_ticks_usec()
		var real_s := (now_us - _bg_last_us) / 1000000.0 if _bg_last_us > 0 else 0.0
		_bg_last_us = now_us
		if not _bg_hold(real_s):
			_bg_step()
	else:
		set_process(false)


## Even niets laden: een knop ingedrukt (en BG_INPUT_QUIET_MS erna), een traag beeld (real_s: echte tijd sinds het vorige
## beeld), of de pauze tussen twee scripts. Een verzoek dat al op een draad loopt, loopt door; alleen het werk op de hoofddraad wacht.
func _bg_hold(real_s: float) -> bool:
	var now := Time.get_ticks_msec()
	for k in _bg_pressed.keys():
		if not _still_pressed(k):
			_bg_pressed.erase(k)              # het loslaten kwam niet langs (een ander verwerkte het al)
	if not _bg_pressed.is_empty():
		_bg_quiet_until = now + BG_INPUT_QUIET_MS
	if now < _bg_quiet_until:
		if _bg_hold_t0 == 0:
			_bg_hold_t0 = now
		if now - _bg_hold_t0 < BG_HOLD_MAX_MS:
			_bg_held_input += 1
			return true
	else:
		_bg_hold_t0 = 0
	if real_s > BG_SLOW_FRAME:
		_bg_wait_slow = maxi(_bg_wait_slow, BG_SLOW_WAIT)
	if _bg_wait_slow > 0 or _bg_wait > 0:
		# beide tellen tegelijk af (de langste wint, zoals eerst); de logregel telt een traag beeld en spreiden apart
		if _bg_wait_slow > 0:
			_bg_held_slow += 1
		else:
			_bg_held_gap += 1
		_bg_wait_slow = maxi(_bg_wait_slow - 1, 0)
		_bg_wait = maxi(_bg_wait - 1, 0)
		return true
	return false


func _bg_wait_menu() -> void:
	if get_node("/root/Run").get("stage") != null:
		_bg_state = 3           # al in een stage zonder menu (testscène): niets meer te winnen
		return
	var cs := get_tree().current_scene
	if cs == null or not _is_menu(cs.scene_file_path):
		_bg_frames = 0
		_bg_wait_frames += 1
		if _bg_wait_frames == BG_MENU_LOST_FRAMES and _log_on():
			print("Data: achtergrond-laden wacht: hoofdmenu na %d beelden nog niet herkend (main_scene=%s, scène=%s)" % [
				_bg_wait_frames, _menu_scene if _menu_uid == "" else _menu_uid, cs.scene_file_path if cs else "geen"])
		return
	_bg_frames += 1
	if _bg_frames >= BG_MENU_FRAMES:
		_bg_start()


## application/run/main_scene: een res://-pad, of (de editor kan het zo opslaan) een uid://. scene_file_path is altijd
## een res://-pad: een uid zetten we om, en bewaren we ook zelf voor als dat niet lukt.
func _set_menu_scene(setting: String) -> void:
	_menu_scene = setting
	_menu_uid = ""
	if setting.begins_with("uid://"):
		_menu_uid = setting
		var id := ResourceUID.text_to_id(setting)
		_menu_scene = ResourceUID.get_id_path(id) if ResourceUID.has_id(id) else ""


## Meetregels van het achtergrond-laden: op de Switch, of met --perf-log. Op de pc stil.
func _log_on() -> bool:
	return OS.has_feature("switch_nx") or get_node_or_null("/root/Settings/PerfLog") != null


## Is dit scenepad het hoofdmenu? (res://-pad of uid, zie _set_menu_scene)
func _is_menu(scene_path: String) -> bool:
	if scene_path == "":
		return false
	if scene_path == _menu_scene:
		return true
	return _menu_uid != "" and ResourceUID.path_to_uid(scene_path) == _menu_uid


func _bg_start() -> void:
	_bg_state = 2
	_bg_t0 = Time.get_ticks_msec()
	_bg_last_us = Time.get_ticks_usec()
	_bg_log = _log_on()
	# hier pas (niet bij het compileren van Data): quality.gd laadt het prestatie-logboek mee
	_bg_gap = BG_SCRIPT_GAP if bool(load("res://scripts/core/quality.gd").call("low_end")) else 0
	set_process_input(true)
	if _pack:
		var mb := "map_" + str(get_node("/root/Run").get("map_name"))
		if _pack.bundles.has(mb) and not _bundles.has(mb) and not _reg.has(mb):
			_bg_bundle = mb
			_bg_queue.append(bundle_dir + mb + ".res")
	# wat het menu zelf nog laadt: de item-scripts van Unlocks (en de ItemData-lijst), dan de modellen van aangezette mods
	var menu_list := _menu_extras()
	_bg_queue.append_array(menu_list)
	var scripts := _stage_scripts()
	_bg_queue.append_array(scripts)
	if _bg_log:
		print("Data: achtergrond-laden begint (%s%d voor het menu, %d scripts)" % [
			("bundel %s, " % _bg_bundle) if _bg_bundle != "" else "", menu_list.size(), scripts.size()])
	_bg_step()


## Wat het hoofdmenu anders zelf laadt als je erin bladert: de item-scripts die Unlocks voor een beschrijving nodig heeft
## (zie BG_ITEM_REGISTRY), de stap BG_STEP_ITEM_DATA, en (eigen toevoeging, mods) de paden van mods.gd preload_hint()
## als er een mod toegepast is. Wat al geladen is valt eruit.
func _menu_extras() -> PackedStringArray:
	var out := PackedStringArray()
	var l := PackedStringArray([BG_ITEM_REGISTRY])
	_scripts_under(BG_ITEM_DIR, l)
	for p in l:
		if not ResourceLoader.has_cached(p):
			out.append(p)
	out.append(BG_STEP_ITEM_DATA)
	for p in _mod_hints():
		if not ResourceLoader.has_cached(p) and not out.has(p):
			out.append(p)
			_bg_mod_paths[p] = true
	return out


## Eigen toevoeging (mods): de paden die de toegepaste mods vooraf geladen willen hebben (scripts/core/mods.gd
## preload_hint(), als die functie er is; bv. de glb van een mod-model, op de pc 15-22 ms bij de eerste keer [M] mods).
## Zonder toegepaste mod: niets (mods.gd wordt dan niet geladen).
func _mod_hints() -> PackedStringArray:
	var out := PackedStringArray()
	var st: Variant = get_meta("mods_state") if has_meta("mods_state") else null
	if not (st is Dictionary) or ((st as Dictionary).get("applied", []) as Array).is_empty() or not ResourceLoader.exists(MODS_PATH):
		return out
	var mods: Script = load(MODS_PATH)
	if mods == null or not _script_has(mods, "preload_hint"):
		return out
	var hint: Variant = mods.call("preload_hint")
	if hint is Array or hint is PackedStringArray:
		for p in hint:
			if p is String and str(p).begins_with("res://") and ResourceLoader.exists(str(p)):
				out.append(str(p))
	return out


## Eigen toevoeging (mods): een vooraf geladen mod-model houdt mods.gd scene() vast (los zodra de mod uitgaat), niet
## _bg_held (de hele sessie). false: geen mod-pad, of mods.gd kan het niet (dan houdt _bg_held hem).
func _bg_keep_mod(p: String, r: Resource) -> bool:
	if not _bg_mod_paths.has(p) or not ResourceLoader.exists(MODS_PATH):
		return false
	var mods: Script = load(MODS_PATH)
	return mods != null and _script_has(mods, "scene") and mods.call("scene", p) == r


## Heeft een script (zijn statische) functie `fn`? (has_method op een GDScript-resource ziet statische functies niet altijd)
static func _script_has(s: Script, fn: String) -> bool:
	for m in s.get_script_method_list():
		if str(m.get("name", "")) == fn:
			return true
	return false


## Eén stap per beeld: kijken of het lopende verzoek klaar is, een deel van de bundel onder zijn paden, dan het volgende.
func _bg_step() -> void:
	if _bg_cur != "":
		var st := ResourceLoader.load_threaded_get_status(_bg_cur)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return
		var p := _bg_cur
		_bg_cur = ""
		var r: Resource = ResourceLoader.load_threaded_get(p) if st == ResourceLoader.THREAD_LOAD_LOADED else null
		if r != null:
			if _bg_bundle != "" and p == bundle_dir + _bg_bundle + ".res":
				if not _bundles.has(_bg_bundle) and not _reg.has(_bg_bundle):
					_reg[_bg_bundle] = [r, 0, _bg_t0, 0]
			else:
				if not _bg_keep_mod(p, r):
					_bg_held.append(r)
				_bg_wait = _bg_gap           # scripts over meer beelden spreiden (zwakke hardware)
				if _bg_wait > 0:
					return
	if not _reg.is_empty():
		_register_some(BG_REG_PER_FRAME)
		return                  # de scripts pas na de bundel: hun preload() vindt dan de resources uit de bundel
	var dropped := 0            # wat niet meer geladen werd doordat er al een stage is
	if get_node("/root/Run").get("stage") != null:
		dropped = _bg_queue.size()
		_bg_queue.clear()       # de stage laadt wat nog ontbreekt zelf; tijdens het spelen geen achtergrondwerk
	while not _bg_queue.is_empty():
		var nxt := _bg_queue[0]
		_bg_queue.remove_at(0)
		if nxt == BG_STEP_ITEM_DATA:
			_bg_item_data()
			return                  # werk op de hoofddraad: dit beeld niets meer
		if ResourceLoader.has_cached(nxt) or not ResourceLoader.exists(nxt):
			continue
		if ResourceLoader.load_threaded_request(nxt, "", false, ResourceLoader.CACHE_MODE_REUSE) == OK:
			_bg_cur = nxt
			return
	_bg_state = 3
	set_process(false)
	set_process_input(false)
	_bg_pressed.clear()
	if _bg_log:
		print("Data: achtergrond-laden %s: %d scripts%s in %d ms%s, gewacht %d beelden (knop), %d (traag beeld) en %d (spreiden)" % [
			"afgebroken (er is een stage)" if dropped > 0 else "klaar", _bg_held.size(),
			(" en bundel " + _bg_bundle) if _bg_bundle != "" else "", Time.get_ticks_msec() - _bg_t0,
			(", %d niet geladen" % dropped) if dropped > 0 else "", _bg_held_input, _bg_held_slow, _bg_held_gap])


## Stap BG_STEP_ITEM_DATA: ItemRegistry.data_for("") vult zijn lijst van alle ItemData (de eerste beschrijving in Unlocks
## doet dat anders). Alleen als het script al geladen is (dan compileert hier niets); de lijst blijft bij het script, dat
## het achtergrond-laden vasthoudt.
func _bg_item_data() -> void:
	if not ResourceLoader.has_cached(BG_ITEM_REGISTRY):
		return
	var reg: Script = load(BG_ITEM_REGISTRY)
	if reg != null and _script_has(reg, "data_for"):
		reg.call("data_for", "")
		_bg_item_done = true
		if not _bg_held.has(reg):
			_bg_held.append(reg)


## Wat de eerste stage laadt: de lijst uit de opname ("stage_scripts" in bundles/manifest.json, in de bootbundel: scripts
## en eigen scènes, wat zij nodig hebben laadt mee), of zonder die lijst alle scripts onder res://scripts behalve tools/
## en de tests (test_*.gd, *_test.gd, mappen test en tests). Wat al geladen is valt eruit.
func _stage_scripts() -> PackedStringArray:
	var l := PackedStringArray()
	for p in bundle_list("stage_scripts"):
		l.append(str(p))
	if l.is_empty():
		_scripts_under("res://scripts", l)
	var out := PackedStringArray()
	for p in l:
		if not ResourceLoader.has_cached(p):
			out.append(p)
	return out


func _scripts_under(dir: String, out: PackedStringArray) -> void:
	if dir == "res://scripts/tools" or dir.get_file() in ["test", "tests"]:
		return
	var names: PackedStringArray
	if OS.has_feature("template"):
		names = ResourceLoader.list_directory(dir)
	else:
		names = DirAccess.get_files_at(dir)
		for d in DirAccess.get_directories_at(dir):
			names.append(d + "/")
	for n in names:
		if n.ends_with("/"):
			_scripts_under(dir.path_join(n.trim_suffix("/")), out)
		elif n.get_extension() == "gd" and not is_test_script(n):
			out.append(dir.path_join(n))


## Een testscript (bestandsnaam test_*.gd of *_test.gd): hoort niet in de lijst van de eerste stage. Zelfde regel als
## _skip_script in scripts/tools/build_bundles.gd.
static func is_test_script(file_name: String) -> bool:
	var f := file_name.get_file()
	return f.begins_with("test_") or f.get_basename().ends_with("_test")


## Stand van het achtergrond-laden (scripts/tools/test_bg_preload.gd): state 0 uit, 1 wacht op het menu, 2 bezig, 3 klaar.
func preload_state() -> Dictionary:
	return {"state": _bg_state, "held": _bg_held.size(), "left": _bg_queue.size() + (1 if _bg_cur != "" else 0),
		"bundle": _bg_bundle, "bundle_ready": _bg_bundle != "" and _bundles.has(_bg_bundle),
		"ms": (Time.get_ticks_msec() - _bg_t0) if _bg_t0 > 0 else 0, "item_data": _bg_item_done}


func has_bundle(bundle_name: String) -> bool:
	return _bundles.has(bundle_name)


## Alle resources van klasse `cls` in de geladen bundels (zonder boot, tenzij with_boot).
func bundle_resources(cls: String, with_boot := false) -> Array:
	var out: Array = []
	for n in _bundles:
		if n == "boot" and not with_boot:
			continue
		for r in ((_bundles[n] as Array)[0] as Resource).get_meta("res", []):
			if r is Resource and (r as Resource).is_class(cls):
				out.append(r)
	return out


## Een lijst uit de metadata van de geladen bundels samen (bv. "fx": de effecten die de opname zag), zonder dubbele.
func bundle_list(key: String) -> Array:
	var seen := {}
	for n in _bundles:
		for v in ((_bundles[n] as Array)[0] as Resource).get_meta(key, []):
			seen[v] = true
	return seen.keys()


## Eén ScriptableObject: data/<Klasse>/<Naam>.json (bv. so("WeaponData", "WeaponSword")).
func so(cls: String, name: String) -> Dictionary:
	return load_json(ROOT + cls + "/" + _safe(name) + ".json", {})


## Alle ScriptableObjects van een klasse (lijst van dictionaries).
func all(cls: String) -> Array:
	var out: Array = []
	for n in _index.get(cls, []):
		var d: Dictionary = load_json(ROOT + cls + "/" + n + ".json", {})
		if not d.is_empty():
			out.append(d)
	return out


## Scriptinstellingen op een prefab: data/_components/<Klasse>/<GameObject>.json.
func component(cls: String, game_object: String) -> Dictionary:
	return load_json(ROOT + "_components/" + cls + "/" + _safe(game_object) + ".json", {})


## Een verwijzing naar een data-klasse ("UpgradeData:SwordUpgrades@...") naar zijn JSON.
func ref(r: Variant) -> Dictionary:
	if typeof(r) != TYPE_STRING or r == "":
		return {}
	var t := ref_type(r)
	var n := ref_name(r)
	var d := so(t, n)
	if not d.is_empty() and d.get("_source", "") == ref_source(r):
		return d
	# twee objecten met dezelfde naam: het tweede staat als "<Naam> @<pathID>.json"
	var alt: Dictionary = load_json(ROOT + t + "/" + _safe(n) + " @" + str(ref_path_id(r)) + ".json", {})
	return alt if not alt.is_empty() else d


func ref_type(r: String) -> String:
	return r.get_slice(":", 0)


func ref_name(r: String) -> String:
	return r.substr(r.find(":") + 1).get_slice("@", 0)


func ref_source(r: String) -> String:
	return r.substr(r.rfind("@") + 1)


func ref_path_id(r: String) -> int:
	return int(r.substr(r.rfind("#") + 1))


## res://-pad van een omgezette asset voor een verwijzing ("Mesh:...", "Texture2D:...", "Material:...",
## "GameObject:..." (prefab), "AudioClip:..."), of "" als die (nog) niet omgezet is.
func asset(r: Variant) -> String:
	if typeof(r) != TYPE_STRING or r == "":
		return ""
	var key := ref_type(r) + ":" + ref_source(r)
	return _asset_index.get(key, "")


## Engelse tekst bij een sleutel ("Weapons/AEGIS_NAME").
func text(key: String, fallback: String = "") -> String:
	return _strings.get(key, fallback)


## Waarden van een enum: {"0": "Fox", ...}.
func enum_values(enum_name: String) -> Dictionary:
	return _enums.get(enum_name, {})


# ---------------------------------------------------------------------------------------------------- skins
## DataManager.skinData [B]: per ECharacter de skins in de volgorde van DataManager.unsortedSkins
## (D/_components/DataManager/AlwaysManagers.json; geen filter op isEnabled). SkinSelection.SetCharacter sorteert die
## lijst zelf op skinType (GetSkins geeft dezelfde lijst, geen kopie) [B] C/_global/SkinSelection.c; tot het
## personagemenu een personage heeft getoond is index 0 de eerste in unsortedSkins (alfabetisch): zonder menu draagt
## Bush BushBlue en Fox FoxDark [M] beeld_fx_model, anim_fox. Na het menu de standaardskin [M] beeld_menu.
var _skins := {}


func skins(e_char: String) -> Array:
	if _skins.is_empty():
		for r in component("DataManager", "AlwaysManagers").get("unsortedSkins", []):
			var s := ref(r)
			if not s.is_empty():
				var c := str(s.get("character", ""))
				if not _skins.has(c):
					_skins[c] = []
				(_skins[c] as Array).append(s)
	return _skins.get(e_char, [])


## SkinSelection.SetCharacter: skins.Sort(a.skinType.CompareTo(b.skinType)) [B]. .NET sorteert lijsten tot 16 met
## insertion sort: gelijke soorten houden hun volgorde [A].
func sort_skins(e_char: String) -> void:
	_sort_by_type(skins(e_char))


func _sort_by_type(l: Array) -> void:
	var order := {}
	var ev := enum_values("ESkinType")
	for k in ev:
		order[str(ev[k])] = int(k)
	for i in range(1, l.size()):
		var x: Dictionary = l[i]
		var kx := int(order.get(str(x.get("skinType", "")), 0))
		var j := i - 1
		while j >= 0 and int(order.get(str((l[j] as Dictionary).get("skinType", "")), 0)) > kx:
			l[j + 1] = l[j]
			j -= 1
		l[j + 1] = x


## DataManager.GetSkin(character, savedIndex) [B]: buiten de lijst index 0. sorted: van een gesorteerde kopie (het
## personage in het menu, dat pas na SkinSelection.SetCharacter verschijnt) [A].
func skin(e_char: String, saved_index: int, sorted := false) -> Dictionary:
	var l := skins(e_char)
	if sorted:
		l = l.duplicate()
		_sort_by_type(l)
	if l.is_empty():
		return {}
	return l[saved_index] if saved_index >= 0 and saved_index < l.size() else l[0]


## Bestandsnaam-veilig maken (9 tekens worden "_"). C1 (24-10, Switch-test 5, getrouw): het resultaat hangt alleen van
## de naam af en de namen zijn een eindige lijst (data, prefabs, mods), dus een memo naam -> veilige naam: één
## Dictionary-opzoeking in plaats van 9 keer String.replace per aanroep (so, component en ref roepen dit elke keer aan,
## ook in hete paden: treffers, kills, klankstarts, spawnpogingen). Het pad en load_json blijven zoals ze waren, dus
## mods die Data._cache patchen werken door. Het vangnet maakt de memo leeg als er toch meer dan SAFE_MEMO_MAX
## verschillende namen komen (een aanroeper met verzonnen namen); dat kost alleen een nieuwe opbouw.
func _safe(n: String) -> String:
	var s: String = _safe_memo.get(n, "")
	if s != "":
		return s
	var r := n
	for c in ["<", ">", ":", "\"", "/", "\\", "|", "?", "*"]:
		r = r.replace(c, "_")
	if r != "":
		if _safe_memo.size() >= SAFE_MEMO_MAX:
			_safe_memo.clear()
		_safe_memo[n] = r
	return r
