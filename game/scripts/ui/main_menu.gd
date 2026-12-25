extends Control
## Hoofdmenu van Megabonk: Play -> personage kiezen -> map en tier kiezen -> Start (doc 4 §2, C/MainMenu.c).
## Er is geen titelscherm. Het hoofdscherm is opgebouwd uit de UI-dump van het echte spel (data/ui/menu_hoofd.json,
## re/meter UiDump): elke knop, tekst en elk plaatje staat op dezelfde plek, met hetzelfde lettertype en
## dezelfde schaduw [M]. Daarachter de 3D-wereld van het menu (scripts/ui/menu_world.gd).
## De knoppen volgen de bewaarde voortgang (autoload Progress, MenuMeta): Unlocks na 1 run, Leaderboards na 2, Quests
## na 4, Quick quests na 5, Shop na 6 (stat runs, doc 4 §2) [B]. De knoppenkolom is een VerticalLayoutGroup (padding
## boven 200, afstand 20, midden gecentreerd; level1#7804) [B]: verborgen knoppen schuiven de rest op.
## Zilver rechtsboven = Progress.silver(). SETTINGS opent het instellingenvenster (scripts/ui/settings_window.gd,
## MainMenu.GoToSettings: de camera blijft staan [B]). UNLOCKS, QUESTS en SHOP openen hun venster
## (unlocks_window.gd, quests_window.gd, shop_window.gd; MainMenu.GoToUnlocks/GoToQuests/GoToShop: alleen het venster
## wisselen, geen geluid van het menu zelf, de camera blijft staan [B]). Terug (kruisje/Esc) = GoToMenu: de "!"
## opnieuw (MenuAlerts.OnEnable) [B]. Language, Discord en Credits doen nog niets. Leaderboards volgt ook de instelling
## hide_leaderboards [B].
## Controller (Switch 1.8): terug op het hoofdscherm krijgt de laatst gekozen knop weer de focus, anders PLAY
## (Window.DelayedButtonFocus, venster "Menu": startBtn B_Play) [B]; B of Esc in personage- en kaartkeuze = terug
## (BackEscape op B_Back: UICancel) [B]. Herhalen, focus terugzetten en links/rechts: scripts/core/pad_ui_actions.gd.
## In de personagekeuze eerst character_select.handle_cancel (koopvraag, skins/CONFIRM -> tegel), dan pas terug.
## Met "-- --autotest" start de run meteen: Fox, MapForest, tier 0.
## Terug uit een run (Switch-test 4, punt i): run.gd laat het menu laden als het scherm zwart is (TransitionUI). Het
## menu houdt het zwart en tekent de 3D-wereld niet (menu_world.hold_render) tot de vensters vooraf gebouwd zijn (dan
## zoveel stappen per beeld als in 50 ms passen, ook met een knop ingedrukt; invoer telt dan niet), hoogstens 4 s; dan
## pas "[nx] boost 0" en 1,0 s terugvervagen (fadeInTime [B]) in echte tijd: de beeld-delta wordt bij trage beelden
## gekapt (4 x 20 ms) [M]. Zo draaien de ~150 ms-beelden met DOF niet meer op de trage GPU-klok van FastLoad [M].
## Iconen vooraf (eigen optimalisatie, megakip: alles optimaliseren): na het vooraf bouwen en het achtergrond-laden van Data
## laadt het menu de iconen van de Unlocks-tabs (wapens, tomes, items, hoeden) op een draad, één tegelijk en niet terwijl
## er een knop ingedrukt is, en houdt ze vast (~160 iconen, pc ~4,5 s na het menu). Het eerste bezoek aan een tab bouwt
## dan alleen nog het raster: pc Weapons 83 -> 17 ms, Tomes 64 -> 13, Items 192 -> 48, Hats 42 -> 12 [M] (headless,
## beste van 3). Het raster zelf in het zwart bouwen (terug uit een run) zou het zwart langer maken (pc ~0,1 s, Switch een
## veelvoud [A]): niet gedaan.
## Mods (eigen toevoeging, C7): na aan/uit in de Mods-tab bouwen personagekeuze, Unlocks en de menumodellen opnieuw.

const K := preload("res://scripts/ui/ui_kit.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const MUSIC := preload("res://scripts/audio/music_player.gd")
const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const MENU_WORLD := preload("res://scripts/ui/menu_world.gd")
## De menuvensters (personage- en kaartkeuze, Settings, Unlocks, Quests, Shop) zijn geen preload meer: hun scripts
## compileren en de vensters bouwen pas bij het eerste gebruik, of één stap per beeld na het eerste menubeeld
## (_prebuild). Het hoofdscherm staat er zo eerder (Switch 19-10: beeld 2 van het opstarten 11,3 s) [A].
const SCREENS := {"char": "res://scripts/ui/character_select.gd", "map": "res://scripts/ui/map_select.gd",
	"settings": "res://scripts/ui/settings_window.gd", "unlocks": "res://scripts/ui/unlocks_window.gd",
	"quests": "res://scripts/ui/quests_window.gd", "shop": "res://scripts/ui/shop_window.gd"}
const SCREEN_ORDER := ["char", "map", "settings", "unlocks", "quests", "shop"]     # volgorde in _root, zoals eerst
const SELECTION_GROW := 15.0                        # SelectionArrowNEW om de knop: 15 eenheden groter per kant [M]
# zonder werking in de namaak
const HIDDEN := ["Cash/Particle Attractor"]
const MAIN := "Tabs/Menu/Content/Main"
## knop of venster -> MenuMeta-drempel (Progress.MENU_RUNS)
const META_BUTTONS := {"Buttons/B_Unlocks": "Unlocks", "W_Leaderboards": "Leaderboards", "Buttons/B_Quests": "Quests",
	"W_Quests": "QuickQuests", "Buttons/B_Shop": "Shop"}
const BUTTON_ORDER := ["B_Play", "B_Unlocks", "B_Quests", "B_Shop"]     # kinderen van Buttons (level1) [B]
const LAYOUT_TOP := 200.0                          # VerticalLayoutGroup Buttons: m_Padding.m_Top [B]
const LAYOUT_SPACING := 20.0                       # m_Spacing [B]
const QUICK_QUESTS := preload("res://scripts/ui/quick_quests.gd")
const META := preload("res://scripts/ui/meta_ui.gd")
const PAD := preload("res://scripts/core/pad_ui_actions.gd")

const BTN_COLOR := Color("676767")                 # Image-kleur van PLAY en de extra's [B]
const FUN_COLOR := Color("efff2d")                 # Funfact [B]
# Funfact.c: één regel, eenmalig gekozen in Start (alleen bij Engelse taal) [B]
const FUNFACTS := [
	"do not eat the enemies", "shh they're not bugs, they're features", "megaing my bonk", "bonk with friends",
	"bonk responsibly", "i think im gonna bonk", "(real)", "to bonk or not to bonk", "no, you cant speedrun this game",
	"bonking is a lifestyle, not a choice.", "scientists agree: bonking is 74% effective.", "no refunds",
	"there might be bonk", "now with 10% more bonk!", "100% organically sourced bonks!", "do not eat yellow snow",
	"bonking at the speed of light is highly discouraged", "bonk bonk bonk", "im in your walls", "bonk or be bonked",
	"hello :)", "beep boop, I am human", "just one more run", "moldy cheese my beloved", "i hate this game",
	"the local skeletons are on a union break.", "a severe case of skill issue",
]

var _layer: CanvasLayer
var _root: Control
var _screen_main: Control
var _screen_char: Control:
	get: return _screen("char")
var _screen_map: Control:
	get: return _screen("map")
var _screen_settings: Control:
	get: return _screen("settings")
var _screen_unlocks: Control:
	get: return _screen("unlocks")
var _screen_quests: Control:
	get: return _screen("quests")
var _screen_shop: Control:
	get: return _screen("shop")
var _screens: Dictionary = {}                       # naam -> menuvenster, zodra gebouwd (zie _screen)
var _prebuild: Array = []                           # stappen ["load"/"build", naam], één per beeld na het eerste menubeeld
var _menu_frames := 0
var _boost_off := false                             # '[nx] boost 0' is al geweest (één keer per menu)
const BOOST_MAX_S := 10.0                           # hoogstens zo lang blijft de laad-boost aan voor het vooraf bouwen
const HOLD_MAX_S := 4.0                             # terug uit een run: hoogstens zo lang zwart houden [A]
const HOLD_BUDGET_S := 0.05                         # zolang zwart: bouwstappen per beeld tot zoveel tijd op is [A]
const FADE_IN_S := 1.0                              # TransitionUI.fadeInTime [B]
var _t0_us := 0                                     # start van het menu, echte tijd (Time.get_ticks_usec)
var _hold := false                                  # zwart houden tot de vensters vooraf gebouwd zijn
var _fade_rect: CanvasItem = null                   # het zwarte vlak van TransitionUI
var _fade_t0 := -1.0                                # begin van het terugvervagen (echte tijd, s); -1 = niet
## venster -> knop die na het sluiten de focus krijgt
const WINDOW_BUTTONS := {"unlocks": "Buttons/B_Unlocks", "quests": "Buttons/B_Quests", "shop": "Buttons/B_Shop"}
var _char_preview: TextureRect
var _char_name: Label
var _funfact: Label
var _backdrop: TextureRect
var _t := 0.0
var _ui: Dictionary = {}
var _arrow: Control
var _world: Node3D
var _alert_icons: Array = []
var _alert_next := 0.0
var _saved_btn: Control                             # Window.savedBtn: de laatst gekozen knop van het hoofdscherm [B]
const ICON_LISTS := ["unsortedWeapons", "unsortedTomes", "unsortedItems", "unsortedHats"]   # DataManager (Unlocks-tabs)
const ICON_WAIT_S := 8.0                            # zo lang hoogstens wachten op het achtergrond-laden van Data
var _icon_queue: PackedStringArray = []             # iconen die nog op een draad moeten laden
var _icon_cur := ""                                 # het icoon dat nu op een draad laadt
var _icon_held: Array = []                          # geladen iconen: vastgehouden zolang het menu er is
var _icons_started := false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	set_process_input(false)                 # _input alleen zolang het zwart gehouden wordt (_begin_hold)
	MyTime.unpause()                         # MainMenu.Awake: MyTime.Unpause()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	SFX.ensure(get_tree())
	var mp := MUSIC.ensure(get_tree())
	var args := OS.get_cmdline_user_args()
	if "--autotest" in args:
		# --autotest-tier <0..2> en --autotest-character <naam> (zie scripts/tools/autotest.gd)
		var tier := 0
		var ch := "Fox"
		var ti := args.find("--autotest-tier")
		if ti >= 0 and ti + 1 < args.size():
			tier = int(args[ti + 1])
		var ci := args.find("--autotest-character")
		if ci >= 0 and ci + 1 < args.size():
			ch = args[ci + 1]
		_start.call_deferred(ch, "MapForest", tier)
		return
	# MainMenu.Start: SaveProgression() en SaveStats() als de saves geladen zijn [B] doc 4 §2
	Progress.save_all()
	_t0_us = Time.get_ticks_usec()
	_build()
	_begin_hold()
	get_viewport().size_changed.connect(_rescale)
	_rescale()
	_show("main")
	# A_MenuOpened -> menumuziek: track "Menu" (alleen loop, volume 0,75)
	mp.call("set_volume_mult", 1.0)
	mp.call("set_muffled", false)
	mp.call_deferred("play_track", Data.so("MusicTrack", "Menu"), 1.0)
	_make_ambience()


## Menu-omgevingsgeluid: Ambience_Forest, volume 0,3, loop (AudioSource "Ambience" in level1) [B].
func _make_ambience() -> void:
	var path: String = Data.asset(Run.map_data().get("ambience", ""))
	if path == "":
		return
	var st := load(path) as AudioStream
	if st == null:
		return
	if "loop" in st:
		st.set("loop", true)
	var p := AudioStreamPlayer.new()
	p.stream = st
	p.volume_db = linear_to_db(0.3) + SFX.SFX_DB
	p.bus = SFX.bus_for("Ambience")                  # mixergroep GameAmbience [B]
	add_child(p)
	p.play()


func _build() -> void:
	# de 3D-wereld van het menu (het kamp) achter de UI
	_world = MENU_WORLD.new()
	_world.name = "MenuWorld"
	add_child(_world)

	_layer = CanvasLayer.new()
	_layer.layer = 1
	add_child(_layer)
	_root = Control.new()
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_root.size = Vector2(K.REF_W, K.REF_H)
	_layer.add_child(_root)

	_screen_main = _build_main()
	_root.add_child(_screen_main)
	_screen_main.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Settings.setting_changed.connect(func(n: String, _v: Variant, _o: Variant) -> void:
		if n == "hide_leaderboards" or n == "unlock_all":     # unlock_all: eigen toevoeging (Progress.unlock_all)
			refresh_meta())
	for n in SCREEN_ORDER:
		_prebuild.append(["load", n])
		_prebuild.append(["build", n])


## Een menuvenster: het gebouwde, of nu bouwen (eerste gebruik voor _prebuild eraan toe was).
func _screen(n: String) -> Control:
	var w: Variant = _screens.get(n)
	return w if w != null else _make_screen(n)


func _vis(n: String) -> bool:
	var w: Variant = _screens.get(n)
	return w != null and (w as Control).visible


func _make_screen(n: String) -> Control:
	var w: Control = (load(SCREENS[n]) as GDScript).new()
	_screens[n] = w
	match n:
		"char":
			w.connect("confirmed", func() -> void: _show("map"))
			w.connect("back", func() -> void: _show("main"))
			w.connect("selection_changed", _refresh_preview)
			w.connect("selection_changed", func() -> void: _world.show_character(Run.character))
			# skin op het menumodel (A_ForceSkinDisplay) en draaien (CharacterSpin) [B]
			if w.has_signal("skin_changed"):
				w.connect("skin_changed", func(i: int) -> void: _world.show_skin(i))
			if w.has_signal("spin"):
				w.connect("spin", func(deg: float) -> void: _world.add_spin(deg))
			# hoed op het menumodel (A_HatHover/A_HatChanged -> CharacterDisplay) [B]
			if w.has_signal("hat_shown"):
				w.connect("hat_shown", func(h: String) -> void:
					if _world and _world.has_method("show_hat"):
						_world.show_hat(h))
			# personagekeuze: Buy -> CharacterMenu.BuyCharacter = GoToUnlocks + FocusCharacterPurchase [B]
			if w.has_signal("buy_character"):
				w.connect("buy_character", func(cd: Dictionary) -> void:
					_show("unlocks", false)
					_screen_unlocks.call("focus_character", cd))
		"map":
			w.connect("confirmed", func(map_name: String, tier: int) -> void: _start(Run.character, map_name, tier))
			w.connect("back", func() -> void: _show("char"))
		"settings":
			w.call("setup", "menu")
			if w.has_signal("mods_changed"):
				w.connect("mods_changed", _on_mods_changed)     # eigen toevoeging (mods, C7)
			w.connect("closed", func() -> void:
				_show("main")
				var b: Control = _ui.get("Tabs/Menu/Content/Main/ExtraButtons/B_Settings")
				if b:
					b.grab_focus.call_deferred())
		_:
			_add_window(w, n)
	_root.add_child(w)
	# zelfde volgorde in _root als alles in één keer gebouwd: hoofdscherm, dan SCREEN_ORDER
	var idx := 1
	for m in SCREEN_ORDER.slice(0, SCREEN_ORDER.find(n)):
		if _screens.has(m):
			idx += 1
	_root.move_child(w, mini(idx, _root.get_child_count() - 1))
	w.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return w


## Een menuvenster (Unlocks, Quests, Shop): dicht -> het hoofdscherm, de focus op zijn knop [B] (GoToMenu).
func _add_window(w: Control, which: String) -> void:
	w.name = "Window_" + which
	w.connect("closed", func() -> void:
		_show("main")
		var b: Control = _ui.get(MAIN + "/" + str(WINDOW_BUTTONS[which]))
		if b:
			b.grab_focus.call_deferred())


func _build_main() -> Control:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dump := UNITY_UI.load_dump("menu_hoofd")
	var skip := func(p: String) -> bool:
		# de QuestEntry's van de snelle quests komen uit de save (quick_quests.gd), niet uit de dump
		if p.begins_with(MAIN + "/W_Quests/WindowLayers/Content/QuestEntry"):
			return true
		for h in HIDDEN:
			if p == h or p.begins_with(h + "/"):
				return true
		return false
	_ui = UNITY_UI.build(dump, "UI", c, skip)
	# selectiepijl (BorderSelectionArrow) om de knop die de focus heeft
	_arrow = UNITY_UI.make_node(dump, "Canvas", "SelectionArrowNEW/Mask/Arrow")
	if _arrow:
		_arrow.visible = false
		c.add_child(_arrow)
	var buttons := {
		"Tabs/Menu/Content/Main/Buttons/B_Play": func() -> void:
			SFX.ui_click()                          # MyButton.PlaySfx: UiClick (Enter5), geen MenuClick [B]
			_show("char"),
		"Tabs/Menu/Content/Main/Buttons/B_Unlocks": func() -> void:
			SFX.ui_click()
			_show("unlocks"),
		"Tabs/Menu/Content/Main/Buttons/B_Quests": func() -> void:
			SFX.ui_click()
			_show("quests"),
		"Tabs/Menu/Content/Main/Buttons/B_Shop": func() -> void:
			SFX.ui_click()
			_show("shop"),
		"Tabs/Menu/Content/Main/ExtraButtons/B_Exit": func() -> void: get_tree().quit(),
		"Tabs/Menu/Content/Main/ExtraButtons/B_Settings": func() -> void:
			SFX.ui_click()
			_show("settings"),
		# doen hier niets, maar klikken zoals elke MyButton (customSfx null: UiClick) [B]
		"Tabs/Menu/Content/Main/ExtraButtons/B_Language": func() -> void: SFX.ui_click(),
		"Tabs/Menu/Content/Main/ExtraButtons/B_Discord": func() -> void: SFX.ui_click(),
		"Tabs/Menu/Content/Main/ExtraButtons/B_Credits": func() -> void: SFX.ui_click(),
	}
	for path in buttons:
		var b: Control = _ui.get(path)
		if b:
			UNITY_UI.hook_button(b, buttons[path], _on_button_focus)
	var play: Control = _ui.get("Tabs/Menu/Content/Main/Buttons/B_Play")
	if play:
		play.add_to_group(PAD.START_GROUP)          # venster "Menu": startBtn = B_Play (Window.Update) [B]
		play.grab_focus.call_deferred()
	# funfact (Funfact.c: één regel, eenmalig gekozen) en zijn pulseren
	var ff: Control = _ui.get("Tabs/Menu/Logo/Funfact")
	if ff and ff.get_child_count() > 0 and ff.get_child(0) is Label:
		_funfact = ff.get_child(0) as Label
		_funfact.text = FUNFACTS[randi() % FUNFACTS.size()]
		ff.pivot_offset = ff.size * 0.5
	# Alert (3) van Shop staat niet in de dump (de winkel was al bezocht): een kopie van die van Quests, even ver van
	# de rechterrand (53,2) en van de bovenkant (10,8) [A]
	var shop: Control = _ui.get(MAIN + "/Buttons/B_Shop")
	var shop_alert := UNITY_UI.make_node(dump, "UI", MAIN + "/Buttons/B_Quests/Alert (1)")
	if shop and shop_alert:
		shop_alert.name = "Alert (3)"
		shop_alert.position = Vector2(shop.size.x - 53.21, 10.79)
		shop.add_child(shop_alert)
		_ui[MAIN + "/Buttons/B_Shop/Alert (3)"] = shop_alert
	var qq: Control = _ui.get(MAIN + "/W_Quests")
	if qq:
		QUICK_QUESTS.fill(dump, qq)
	_setup_alert_icons(dump)
	refresh_meta()
	return c


## AlertIcon op de "!" van Unlocks, Quests en Shop [B] (AlertIcon.c): 7 stappen per seconde, schaal
## 1 + sin(t x 6) x 0,05 en draaiing sin(t x 3) x 4 graden om het midden. De dump geeft de omhullende rechthoek van
## het gedraaide plaatje: terug naar het vierkant zonder draaiing [M].
func _setup_alert_icons(dump: Dictionary) -> void:
	for rel in ["Buttons/B_Unlocks/Alert (2)", "Buttons/B_Quests/Alert (1)", "Buttons/B_Shop/Alert (3)"]:
		var a: Control = _ui.get(MAIN + "/" + str(rel))
		if a == null:
			continue
		var src: String = MAIN + "/" + str(rel)
		if str(rel).ends_with("Alert (3)"):
			src = MAIN + "/Buttons/B_Quests/Alert (1)"
		var n: Dictionary = {}
		for cv in dump.get("canvases", []):
			for m in cv.get("nodes", []):
				if m.path == src:
					n = m
		if n.is_empty():
			continue
		var rot := deg_to_rad(float(n.get("rot", 0.0)))
		var sc := maxf(float(n.get("s", 1.0)), 0.01)
		var k := absf(cos(rot)) + absf(sin(rot))
		var side := Vector2(float(n.w), float(n.h)) / (sc * k)
		var center := a.position + a.size * 0.5
		a.size = side
		a.position = center - side * 0.5
		a.pivot_offset = side * 0.5
		_alert_icons.append(a)


## MainMenu.RefreshButtons + zilver: de knoppen en vensters die de voortgang openzet, de "!" bij nieuwe dingen, en de
## knoppenkolom opnieuw indelen (VerticalLayoutGroup).
func refresh_meta() -> void:
	META.set_cash(_ui.get("Cash/Text (TMP)"))
	for rel in META_BUTTONS:
		var c: Control = _ui.get(MAIN + "/" + rel)
		if c:
			c.visible = Progress.menu_unlocked(META_BUTTONS[rel])
			if rel == "W_Leaderboards" and int(Settings.get_value("hide_leaderboards")) == 1:
				c.visible = false          # MenuMeta: Leaderboards alleen zonder hide_leaderboards [B] doc 3 §9
	# MenuAlerts.Refresh [B]: "!" bij Unlocks als er nieuwe unlocks zijn of het scherm nog nooit open was; bij Quests
	# als er niet-geclaimde quests zijn of het scherm nog nooit open was; bij Shop als er nieuwe winkel-items zijn of
	# de winkel nog nooit open was.
	var p := Progress.progression
	var mm: Dictionary = p.get("menuMeta", {})
	var alerts := {
		"Buttons/B_Unlocks/Alert (2)": not (p.get("newUnlockables", []) as Array).is_empty() or not bool(mm.get("hasVisitedUnlocks", false)),
		"Buttons/B_Quests/Alert (1)": (p.get("claimedAchievements", []) as Array).size() != (p.get("achievements", []) as Array).size()
			or not bool(mm.get("hasVisitedQuests", false)),
		"Buttons/B_Shop/Alert (3)": not (p.get("newShopItems", []) as Array).is_empty() or not bool(mm.get("hasVisitedShop", false)),
	}
	for rel in alerts:
		var a: Control = _ui.get(MAIN + "/" + str(rel))
		if a:
			a.visible = alerts[rel]
	_layout_buttons()


## VerticalLayoutGroup (childAlignment MiddleCenter, geen childControl): de zichtbare knoppen onder elkaar met 20
## ertussen, het geheel midden in (0, 200)-(1920, 1080), elke knop horizontaal gecentreerd [B] level1#7804.
func _layout_buttons() -> void:
	var col: Control = _ui.get(MAIN + "/Buttons")
	if col == null:
		return
	var shown: Array[Control] = []
	for n in BUTTON_ORDER:
		var b: Control = _ui.get(MAIN + "/Buttons/" + n)
		if b and b.visible:
			shown.append(b)
	var total := 0.0
	for b in shown:
		total += b.size.y
	total += LAYOUT_SPACING * maxf(shown.size() - 1, 0)
	var y := LAYOUT_TOP + (col.size.y - LAYOUT_TOP - total) * 0.5
	for b in shown:
		b.position = Vector2((col.size.x - b.size.x) * 0.5, y)
		y += b.size.y + LAYOUT_SPACING



func _on_button_focus(b: Control) -> void:
	_saved_btn = b                                 # Window.OnButtonHover: savedBtn = btn [B]
	if _t > 0.25:                                  # MyButton.OnSelect: queueSelect [B]; niet bij het openen [A]
		SFX.ui_select()
	if _arrow == null:
		return
	_arrow.visible = true
	_arrow.global_position = b.global_position - Vector2(SELECTION_GROW, SELECTION_GROW) * _layer.scale
	_arrow.size = b.size + Vector2(SELECTION_GROW, SELECTION_GROW) * 2.0


func _process(delta: float) -> void:
	_t += delta
	_menu_frames += 1
	var real := (Time.get_ticks_usec() - _t0_us) / 1000000.0       # echte tijd sinds het menu er is
	if _hold:
		# zwart: zoveel stappen als in HOLD_BUDGET_S passen (niemand ziet het beeld), ook met een knop ingedrukt
		if _menu_frames >= 2:
			var until := Time.get_ticks_usec() + int(HOLD_BUDGET_S * 1000000.0)
			while not _prebuild.is_empty():
				_prebuild_step()
				if Time.get_ticks_usec() >= until:
					break
		if (_menu_frames >= 2 and _prebuild.is_empty()) or real >= HOLD_MAX_S:
			_end_hold()
	# De lader zet de laad-boost uit (run.gd zette hem aan toen het zwart werd) pas als de menuvensters vooraf zijn
	# gebouwd: dat is CPU-werk en draait zo nog met de boost. Een beeld na de laatste stap, of na hoogstens BOOST_MAX_S
	# (echte tijd) als een ingedrukte knop het bouwen tegenhoudt (zie hieronder). Alleen op de Switch, niet op de pc.
	if not _boost_off and not _hold and _menu_frames >= 2 and (_prebuild.is_empty() or real >= BOOST_MAX_S):
		_boost_off = true
		if OS.has_feature("switch_nx"):
			print("[menu] vensters vooraf gebouwd: %s na %.1f s en %d beelden" % [
				"klaar" if _prebuild.is_empty() else "gestopt, nog %d stappen" % _prebuild.size(), real, _menu_frames])
			print("[nx] boost 0")                 # precies deze regel: de lader leest hem (godot_shim.c nx_boost_line)
	# één stap per beeld: eerst het script laden, dan het venster bouwen. Niet terwijl er een knop of richting ingedrukt
	# is: een lang beeld tussen indrukken en loslaten liet de D-pad herhalen (0,4 s, pad_ui_actions.gd) [M]
	if not _hold and _menu_frames >= 2 and not _prebuild.is_empty() and not Input.is_anything_pressed():
		_prebuild_step()
	if _prebuild.is_empty() and _menu_frames >= 2:
		_icon_step(real)
	_fade_update()
	if _t >= _alert_next:
		_alert_next = _t + 1.0 / 7.0
		for a in _alert_icons:
			if is_instance_valid(a):
				a.scale = Vector2.ONE * (1.0 + sin(_t * 6.0) * 0.05)
				a.rotation = deg_to_rad(sin(_t * 3.0) * 4.0)
	if _funfact and _funfact.get_parent() is Control:
		var holder := _funfact.get_parent() as Control
		var s := 1.0 + 0.04 * sin(2.5 * _t)
		holder.scale = Vector2(s, s)
		holder.rotation = deg_to_rad(sin(2.0 * _t) * 2.0)


## Eén stap van het vooraf bouwen: het script laden of het venster bouwen.
func _prebuild_step() -> void:
	var step: Array = _prebuild.pop_front()
	if not _screens.has(step[1]):
		if step[0] == "load":
			load(SCREENS[step[1]])
		else:
			_make_screen(step[1])


## Iconen van de Unlocks-tabs op een draad (zie boven): eerst als Data klaar is met zijn achtergrond-laden (of na
## ICON_WAIT_S), één verzoek tegelijk, een nieuw niet terwijl er een knop ingedrukt is. Wat al in de cache staat valt eruit.
func _icon_step(real: float) -> void:
	if _icon_cur != "":
		var st := ResourceLoader.load_threaded_get_status(_icon_cur)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return
		var p := _icon_cur
		_icon_cur = ""
		if st == ResourceLoader.THREAD_LOAD_LOADED:
			var r: Resource = ResourceLoader.load_threaded_get(p)
			if r != null:
				_icon_held.append(r)
	if not _icons_started:
		var bg: Variant = Data.get("_bg_state")
		if (bg is int and (int(bg) == 1 or int(bg) == 2)) and real < ICON_WAIT_S:
			return
		_icons_started = true
		_icon_queue = _icon_paths()
	if _icon_queue.is_empty() or Input.is_anything_pressed():
		return
	while not _icon_queue.is_empty():
		var nxt := _icon_queue[0]
		_icon_queue.remove_at(0)
		if ResourceLoader.has_cached(nxt) or not ResourceLoader.exists(nxt):
			continue
		if ResourceLoader.load_threaded_request(nxt, "", false, ResourceLoader.CACHE_MODE_REUSE) == OK:
			_icon_cur = nxt
			return


func _icon_paths() -> PackedStringArray:
	var out := PackedStringArray()
	var dm: Dictionary = Data.component("DataManager", "AlwaysManagers")
	for lst in ICON_LISTS:
		for r in dm.get(lst, []):
			var ref: Variant = Data.ref(str(r)).get("icon")
			if typeof(ref) != TYPE_STRING or str(ref) == "":
				continue
			var p := str(ref) if str(ref).begins_with("res://") else Data.asset(str(ref))
			if p != "" and not p in out:
				out.append(p)
	return out


## Voor tests en de proef: zijn de iconen klaar?
func icons_done() -> bool:
	return _icons_started and _icon_cur == "" and _icon_queue.is_empty()


func _exit_tree() -> void:
	# afsluiten terwijl een icoon op een draad laadt: eerst dat af laten maken (zoals data.gd)
	if _icon_cur != "":
		ResourceLoader.load_threaded_get(_icon_cur)
		_icon_cur = ""


## Eigen toevoeging (mods, afspraak C7): een mod ging aan of uit (settings_window.gd: set_on, save, reapply). De
## personagekeuze en Unlocks hielden kopieën van de personages en skins: weg, ze bouwen opnieuw (bij gebruik, of één stap
## per beeld via _prebuild); de menumodellen opnieuw (menu_world.rebuild_models: Charizard op de plek van Fox).
func _on_mods_changed() -> void:
	for n in ["char", "unlocks"]:
		var w: Variant = _screens.get(n)
		if w is Control:
			_screens.erase(n)
			(w as Control).queue_free()
			_prebuild.append(["build", n])
	if _world and _world.has_method("rebuild_models"):
		_world.call("rebuild_models")
	_refresh_preview()


## Terug uit een run (run.gd go_to_menu): de overgang is nog zwart en zou nu terugvervagen (TransitionUI). Dat
## terugvervagen stoppen en het zwart houden; de 3D-wereld niet tekenen. Bij een gewone start (geen overgang) niets.
func _begin_hold() -> void:
	var tr: Variant = Run.get("transition")
	if not (tr is Node) or not (tr as Node).has_method("is_transitioning") or not bool((tr as Node).call("is_transitioning")):
		return
	var rect: Variant = (tr as Node).get("_rect")
	var tw: Variant = (tr as Node).get("_tween")
	if not (rect is CanvasItem) or not (tw is Tween):
		return
	(tw as Tween).kill()
	_fade_rect = rect
	_fade_rect.modulate.a = 1.0
	_hold = true
	set_process_input(true)
	if _world and _world.has_method("hold_render"):
		_world.hold_render(true)


## De vensters zijn gebouwd (of HOLD_MAX_S is om): de wereld weer tekenen en terugvervagen (FADE_IN_S, echte tijd).
func _end_hold() -> void:
	_hold = false
	set_process_input(false)
	if _world and _world.has_method("hold_render"):
		_world.hold_render(false)
	_fade_t0 = Time.get_ticks_usec() / 1000000.0


## EndTransition: het zwarte vlak in FADE_IN_S naar doorzichtig, in echte tijd. Start iets anders een overgang (een
## run starten), dan stuurt die het vlak weer.
func _fade_update() -> void:
	if _fade_t0 < 0.0:
		return
	var tr: Variant = Run.get("transition")
	if _fade_rect == null or not is_instance_valid(_fade_rect) or (tr is Node and bool((tr as Node).call("is_transitioning"))):
		_fade_t0 = -1.0
		return
	var k := clampf((Time.get_ticks_usec() / 1000000.0 - _fade_t0) / FADE_IN_S, 0.0, 1.0)
	_fade_rect.modulate.a = 1.0 - k
	if k >= 1.0:
		_fade_t0 = -1.0


## Zolang het zwart blijft telt geen invoer (geen scherm blind openen) [A]. Een stick-bericht ziet PadUiActions dan
## niet (het autoload krijgt _input na dit scherm): die onthoudt wel de stand, anders telt de eerste duw daarna niet.
func _input(event: InputEvent) -> void:
	if _hold:
		if event is InputEventJoypadMotion:
			var pad := get_node_or_null(^"/root/PadUiActions")
			if pad and pad.has_method("note_event"):
				pad.call("note_event", event)
		get_viewport().set_input_as_handled()


func _refresh_preview() -> void:
	var cd: Dictionary = Run.character_data()
	if _char_preview:
		_char_preview.texture = K.icon(cd.get("icon"))
	if _char_name:
		_char_name.text = str(cd.get("localizedName", Run.character))


func _show(which: String, move_camera := true) -> void:
	if which != "char" and which != "map" and _vis("char") and OS.has_feature("switch_nx") and _world.has_method("cache_stats"):
		print("[menu] personagemodellen: %s" % _world.call("cache_stats"))    # Switch-test: geheugen van de bewaarde modellen
	# MainMenu.GoToSettings/GoToUnlocks/GoToQuests/GoToShop verplaatsen de menucamera niet [B]; GoToMenu wel (GoToMain)
	var windows := ["unlocks", "quests", "shop"]
	if _world and _world.has_method("go_to") and which != "settings" and not windows.has(which) and move_camera:
		_world.go_to(which)
		_world.show_character(Run.character)
	# alleen gebouwde vensters aanraken (een venster dat nog niet bestaat is dicht); het gevraagde bouwt _screen nu
	_screen_main.visible = which == "main"
	if which == "char" or _screens.has("char"):
		_screen_char.visible = which == "char"
	if which == "map" or _screens.has("map"):
		_screen_map.visible = which == "map"
	if which == "settings":
		_screen_settings.call("open", 0)
	elif _vis("settings"):
		_screen_settings.visible = false
	for k in windows:
		if which == k:
			_screen(k).call("open")
		elif _vis(k):
			(_screens[k] as Control).visible = false
	if which == "char":
		_screen_char.call("open")
	elif which == "map":
		_screen_map.call("open")
	elif which == "main":
		_refresh_preview()
		refresh_meta()          # MenuAlerts.OnEnable: de "!" opnieuw [B]
		_focus_saved.call_deferred()


## Window.FocusWindow -> DelayedButtonFocus (openDelay 0,02, alwaysUseStartBtn uit) [B]: savedBtn, anders startBtn
## (PLAY). De knop met de focus op het personagescherm laat die los als dat scherm verdwijnt; zonder dit had na
## Play -> terug niets de focus en deed de controller niets meer (Switch-melding 1.8). Een venster dat sluit (Unlocks,
## Quests, Shop, Settings) zet daarna zelf de focus op zijn knop.
func _focus_saved() -> void:
	if not _screen_main.visible:
		return
	var b: Control = _ui.get(MAIN + "/Buttons/B_Play")
	if is_instance_valid(_saved_btn) and _saved_btn.is_visible_in_tree():
		b = _saved_btn
	if b and b.is_visible_in_tree():
		b.grab_focus()


func _rescale() -> void:
	if _layer == null:
		return
	var sz := K.scale_layer(_layer, get_viewport())
	_root.size = sz


func _unhandled_input(event: InputEvent) -> void:
	# pause = Esc/Start; ui_cancel = Esc/B: BackEscape op B_Back drukt bij UICancel op terug [B]
	if event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel"):
		if _vis("map"):
			_show("char")
		elif _vis("char"):
			# CharacterMenu.Update: B in het infopaneel (skins, CONFIRM, BUY) of de koopvraag eerst [B]
			if not (_screen_char.has_method("handle_cancel") and bool(_screen_char.call("handle_cancel"))):
				_show("main")
		else:
			return
		get_viewport().set_input_as_handled()


## MapSelectionUi.StartMap: Run.start_new_run(personage, map, tier).
func _start(character: String, map_name: String, tier: int) -> void:
	SFX.play_lin("MenuClick", 0.5, 1.0, 0.03)
	Run.start_new_run(character, map_name, tier)
