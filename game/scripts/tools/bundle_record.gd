extends Node
## Opname voor de laadbundels (scripts/tools/build_bundles.gd -- --record): schrijft bij elke fase een regel
## "[bundle] phase <bundel>" op stdout. Samen met --verbose ("Loading resource: ...") weet de bouwer dan welke resource
## in welke fase voor het eerst laadt. Data hangt deze node op bij "-- --bundle-record".
##   boot           alles tot de eerste laadscherm (opstarten, hoofdmenu, menuvensters) en het menu na een run
##   map_<Map>      laadscherm, stage, spelen, baas, portaal, volgende stage, sterf- en winscherm
##   final          laadscherm naar de eindbaas-arena en de arena
## Opties (naast de gewone autotest-opties):
##   --bundle-record-menu        hoofdmenu doorlopen: alle personages (met 3D-model), map, instellingen (alle tabs),
##                               unlocks, quests, shop; daarna stoppen
##   --bundle-record-die <s>     zonder --autotest: vanuit het echte menu een run starten (Fox, Forest, tier 1; de
##                               schermen kiezen zelf), op stage-klok <s> sterven, het sterfscherm bevestigen tot het
##                               menu, daarna stoppen
##   --bundle-record-give weapons|items|powerups[,..]   met --autotest: zodra de speler speelt alle wapens, alle items
##                               of alle power-ups (bol en op de grond, bij de speler) geven, zodat hun effecten,
##                               geluiden en prefabs in de opname komen
## Binnen een stage staat "[bundle] play" zodra de speler speelt: wat daarna nog laadt, laadt tijdens het spelen.

var phase := ""
var _scene := ""
var _frames := 0
var _menu_flow := false
var _die_at := -1.0
var _died := false
var _started := false
var _step := 0
var _wait := 0
var _chars: Array = []
var _confirm_t := 0.0
var _give := ""
var _play_marked := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var args := OS.get_cmdline_user_args()
	_menu_flow = "--bundle-record-menu" in args
	var i := args.find("--bundle-record-die")
	if i >= 0 and i + 1 < args.size():
		_die_at = float(args[i + 1])
	var g := args.find("--bundle-record-give")
	if g >= 0 and g + 1 < args.size():
		_give = args[g + 1]
	_mark("boot")


func _mark(p: String) -> void:
	if p == phase:
		return
	phase = p
	print("[bundle] phase ", p)


func _process(d: float) -> void:
	var cs := get_tree().current_scene
	var sp := cs.scene_file_path if cs else ""
	if sp != _scene:
		_scene = sp
		_frames = 0
		if sp == Run.SCENE_LOADING:
			_mark("final" if Run.next_scene == Run.SCENE_FINAL_BOSS else "map_" + Run.map_name)
		elif sp == Run.SCENE_MENU:
			_mark("boot")
	_frames += 1
	if _menu_flow and sp == Run.SCENE_MENU:
		_menu_step(cs)
	if _die_at >= 0.0 and not _started and sp == Run.SCENE_MENU and _frames == 60 and cs.has_method("_start"):
		_started = true
		Run.autotest = true                 # level-up en kisten kiezen zelf (encounter_windows.gd)
		cs.call("_start", "Fox", "MapForest", 0)
	var playing: bool = Run.stage != null and Run.stage.player != null and bool(Run.stage.player.get("playing"))
	if playing and not _play_marked:
		_play_marked = true
		print("[bundle] play")
	elif not playing:
		_play_marked = false
	if _give != "" and playing and Run.inventory:
		for what in _give.split(","):
			_give_all(what)
		_give = ""
	if _die_at >= 0.0 and not _died and Run.stage and MyTime.stage_timer >= _die_at:
		_died = true
		var h: Node = Run.stage.player.get("health") if Run.stage.player else null
		if h:
			h.set("hp", 0.0)
			h.call("take_damage", {"damage": 1.0e9, "source": "Enemy", "flags": 5})
	if _died and Run.stage and not Run.in_run:
		_confirm_t += d
		if _confirm_t >= 2.0:
			_confirm_t = 0.0
			var root := get_tree().get_first_node_in_group("ui_root")
			var ds: Variant = root.get("death") if root else null
			if ds is Control and (ds as Control).visible:
				ds.call("press_confirm")
	if _died and sp == Run.SCENE_MENU and _frames == 120:
		print("[bundle] done")
		get_tree().quit()


## Hoofdmenu doorlopen, één stap per ~20 beelden.
func _menu_step(menu: Node) -> void:
	if _frames < 60:
		return
	_wait -= 1
	if _wait > 0:
		return
	_wait = 20
	var cs: Node = menu.get("_screen_char")
	var world: Node = menu.get("_world")
	match _step:
		0:
			menu.call("_show", "char")
			_chars = Data.all("CharacterData").map(func(c: Dictionary) -> String: return str(c.get("m_Name", "")))
		1:
			if not _chars.is_empty():
				var c: String = _chars.pop_back()
				if cs and cs.has_method("_select"):
					cs.call("_select", c)
				if world and world.has_method("show_character"):
					world.call("show_character", c)
				return
		2:
			menu.call("_show", "map")
		3:
			menu.call("_show", "settings")
		4, 5, 6, 7, 8, 9:
			var sw: Node = menu.get("_screen_settings")
			if sw and sw.has_method("select_tab"):
				sw.call("select_tab", _step - 4)
		10:
			menu.call("_show", "unlocks")
		11:
			menu.call("_show", "quests")
		12:
			menu.call("_show", "shop")
		13:
			menu.call("_show", "main")
		14:
			print("[bundle] done")
			get_tree().quit()
			return
	_step += 1


## Alle wapens (WeaponData.eWeapon) of alle items (ItemData.eItem) aan de inventaris toevoegen, of elke power-up.
func _give_all(what: String) -> void:
	var n := 0
	if what == "weapons":
		for d in Data.all("WeaponData"):
			if Run.inventory.add_weapon(str(d.get("eWeapon", ""))):
				n += 1
	elif what == "items":
		for d in Data.all("ItemData"):
			if Run.inventory.add_item(str(d.get("eItem", ""))):
				n += 1
	elif what == "powerups" and Run.stage.pickups:
		var pos: Vector3 = Run.stage.player.global_position
		for type in ["Health", "Nuke", "Time", "Shield", "Rage", "Haste", "Stonks", "Magnet"]:
			Run.stage.pickups.call("spawn_powerup_orb", type, pos + Vector3(2, 1, 0))
			Run.stage.pickups.call("spawn_powerup", type, pos)
			n += 1
	print("[bundle] give %s: %d" % [what, n])
