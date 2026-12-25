extends Node
## Autoload `Settings`: de instellingen van het spel (ConfigSaveFile in het origineel, bestand config.json naast de
## voortgang). Velden, volgorde, standaardwaarden, keuzes en bereiken komen uit de code van het origineel [B]:
##   C/Assets/Scripts/Settings___Saves/SaveFiles/CFGameSettings.c, CFVideoSettings.c, CFControlSettings.c,
##   ConfigSettingsTypes/CFAudioSettings.c, C/Assets/Scripts/Saves___Serialization/SaveFiles/Configs/
##   ConfigSettingsTypes/CFVisualsSettings.c, CFOtherSettings.c (velden + ctor + GetHeaders),
##   ConfigSettingsUtility.c (GetSettingValues, GetSliderRange, GetSliderWholeNumbers, GetSliderIncrement,
##   CheckSettingName), C/_global/BetterSetting.c (hiddenSettings, advancedSettings, CheckVisibility),
##   C/_global/CurrentSettings.c (OnSettingUpdated: wat elke instelling doet).
## Lezen: `Settings.get_value("camera_shake")` of `Settings.game.camera_shake` (ook video, audio, controls, visuals).
## Schrijven: `Settings.set_value(naam, waarde)`: bewaart (config.json) en past toe; vuurt `setting_changed`
## (CurrentSettings.A_SettingUpdated). Vlaggen voor andere onderdelen: `Settings.skip_chest_animation()`,
## `skip_portal_animation()`, `enemy_targeting_mode()`, `random_enemy_targeting()`, `enable_silver_pots()`, ...
## Geluid: bussen "SFX" (GameSFX), "MbUI" (UI), "MbAmbience" (GameAmbience) en "MbMusic"; elke AudioStreamPlayer
## die op "Master" binnenkomt krijgt de bus van zijn klank (sfx.gd bus_for_path).
## Testen (Progress.volatile: --autotest, --meter, --no-save, testscènes) lezen en schrijven niets en veranderen het
## venster niet: alles staat dan op de standaardwaarden.

signal setting_changed(setting_name: String, value: Variant, old_value: Variant)

const FILE := "config.json"
const SETTINGS_VERSION := 2                  # ConfigSaveFile.settingsVersion (2) [B] doc 4 §9

## Per klasse de velden in de volgorde van de C#-declaratie (= de volgorde in het scherm) met de waarde uit de ctor.
## int = keuze (EnumSetting), float = schuif (SliderSetting), String = toets (ControlSettingNew) [B] GetSettingType.
const CLASSES := {
	"cfGameSettings": {
		"camera_shake": 1, "input_delay": 2.0, "enemy_targeting_mode": 0, "random_enemy_targeting": 0.75,
		"language": 0, "show_tips": 1, "minimap_size": 1.35, "minimap_rotation": 1, "hp_bar_color": 0,
		"crosshair_height": 0.5, "crosshair_size": 0.9, "crosshair_alpha": 1.0, "hide_leaderboards": 0,
		"upload_score_to_leaderboard": 1, "quick_reset": 1, "debug_shrines": 0, "debug_fps": 0, "debug_speed": 0,
		"debug_ram": 0, "debug_enemy_scaling": 0, "pege_mode": 0, "unlock_all": 0, "auto_select_upgrades": 0,
		"auto_select_after_level": 200.0, "show_advanced_settings": 0, "show_hud": 1, "skip_chest_animation": 0,
		"show_item_feed": 0, "skip_portal_animation": 0, "enable_silver_pots": 1, "quick_reset_time": 1.0,
		"super_quick_resets": 0,
	},
	"cfVideoSettings": {
		"resolution": -1, "target_monitor": 0, "fullscreen_mode": 1, "vsync": 1, "fps_limit": 144.0, "fov": 85.0,
		"camera_distance": 0.0, "grass_quality": 1, "shadow_quality": 1, "shadow_resolution": 0, "anti_aliasing": 0,
		"soft_particles": 1, "bloom": 1, "motion_blur": 0, "ambient_occlusion": 1,
	},
	"cfControlSettings": {
		"sensitivity": 1.0, "look_smoothing": 0.6, "controller_sensitivity": 3.2, "inverted_horizontal_axis": 0,
		"inverted_vertical_axis": 0, "hold_crouch": 1, "hold_aim": 0, "rotate_camera_with_arrow_keys": 0,
		"select_upgrades_with_number_keys": 1, "keyboard_move_forward": "Move Vertical",
		"keyboard_move_backward": "Move Vertical", "keyboard_move_left": "Move Horizontal",
		"keyboard_move_right": "Move Horizontal", "keyboard_jump": "Jump", "keyboard_interact": "Interact",
		"keyboard_slide": "Slide", "keyboard_aim": "Aim", "keyboard_quick_reset": "QuickReset",
		"map_overlay": "MapOverlay", "controller": 0, "controller_vibration": 1.0, "controller_jump": "Jump",
		"controller_interact": "Interact", "controller_slide": "Slide", "controller_aim": "Aim",
		"controller_quick_reset": "QuickReset", "controller_map_overlay": "MapOverlay",
		"pause_on_controller_disconnect": 1, "space_navigation": 1, "horizontal_navigation": 0,
		"keyboard_jump_ignore_extra_jumps": "Jump Bhop", "keyboard_hold_to_wallrun": "Wallrun",
	},
	"cfAudioSettings": {
		"master_volume": 0.69, "music": 0.48, "game_sfx": 1.0, "ambience": 1.0, "ui": 1.0, "xp_and_gold": 1.0,
	},
	"cfVisualsSettings": {
		"damage_numbers": 1, "damage_flash": 1, "low_hp_effects": 1, "particle_opacity": 1.0,
		"particle_auto_opacity": 1, "warning_color": 0, "xp_gold_hud": 1,
	},
	"cfOtherSettings": {},
}

## Tabs van het scherm: knop, inhoud (SettingsMask/<naam>/<inner>; let op "Visual_Content") en klasse (Settings.UpdateSettings: game, video, control,
## audio, visuals, other) [B] C/_global/Settings.c; level1 UI > W_Settings.
const TABS := [
	{"button": "B_Game", "content": "Game", "inner": "Game_Content", "class": "cfGameSettings", "label": "SettingsUi/SETTING_GAME"},
	{"button": "B_Video", "content": "Video", "inner": "Video_Content", "class": "cfVideoSettings", "label": "SettingsUi/SETTING_VIDEO"},
	{"button": "B_Controls", "content": "Controls", "inner": "Controls_Content", "class": "cfControlSettings", "label": "SettingsUi/SETTING_CONTROLS"},
	{"button": "B_Audio", "content": "Audio", "inner": "Audio_Content", "class": "cfAudioSettings", "label": "SettingsUi/SETTING_AUDIO"},
	{"button": "B_Effects", "content": "Visuals", "inner": "Visual_Content", "class": "cfVisualsSettings", "label": "SettingsUi/SETTING_EFFECTS"},
	{"button": "B_Other", "content": "Other", "inner": "Other_Content", "class": "cfOtherSettings", "label": ""},
]

## GetHeaders per klasse: kop vóór het veld met deze index (SettingsHeaders/<sleutel>) [B].
const HEADERS := {
	"cfGameSettings": {0: "GAME", 4: "UI", 9: "OTHER", 25: "ADVANCED"},
	"cfVideoSettings": {0: "SCREEN", 7: "GRAPHICS"},
	"cfControlSettings": {0: "GENERAL", 9: "KEYBOARD INPUT", 19: "CONTROLLER INPUT", 27: "EXTRA", 30: "ADVANCED"},
	"cfAudioSettings": {0: "AUDIO"},
	"cfVisualsSettings": {0: "VISUALS", 6: "ADVANCED"},
	"cfOtherSettings": {0: "SAVES"},
}

## BetterSetting.hiddenSettings: nooit zichtbaar; advancedSettings: alleen met show_advanced_settings 1 [B].
## De kop ADVANCED volgt show_advanced_settings ook (SettingsHeaderMonoObject.CheckVisibility) [B].
## Eigen toevoeging: unlock_all is in het origineel verborgen (en niets leest hem); hier zichtbaar bij Show Advanced
## Settings, zodat megakip alles kan testen (Progress.unlock_all). Zo blijft het gewone scherm gelijk aan het origineel.
const HIDDEN := ["pege_mode", "debug_enemy_scaling", "quick_reset_time"]
## Eigen toevoeging (Switch): vensterinstellingen van de pc die op de Switch niets doen (altijd één scherm, volledig
## scherm, 1280 x 720). Op zwakke hardware (Quality.low_end) niet in het scherm; de waarde blijft in config.json staan.
const PC_ONLY := ["fullscreen_mode", "resolution", "target_monitor"]
const ADVANCED := ["keyboard_jump_ignore_extra_jumps", "space_navigation", "show_hud", "skip_chest_animation",
	"skip_portal_animation", "enable_silver_pots", "show_item_feed", "super_quick_resets", "keyboard_hold_to_wallrun",
	"xp_gold_hud", "unlock_all"]

## GetSettingValues: de keuzes (enum-namen) per instelling; alle andere int-velden zijn BoolSetting (Off, On) [B].
const ENUMS := {
	"vsync": ["Off", "Always", "Half"],                                   # VSync
	"hp_bar_color": ["Red", "White", "Yellow", "Blue", "Magenta"],        # EHpBarColor
	"warning_color": ["Red", "White", "Yellow", "Blue", "Magenta"],       # EHpBarColor
	"enemy_targeting_mode": ["SmartAim", "ClosestEnemy"],                 # EEnemyTargetingMode
	"shadow_resolution": ["Low", "Medium", "High", "Ultra"],              # ShadowResolution
	"texture_quality": ["Low", "Medium", "High", "Ultra"],                # TextureQuality
	"fullscreen_mode": ["ExclusiveFullScreen", "FullScreenWindow", "MaximizedWindow", "Windowed"],   # UnityEngine.FullScreenMode
	"controller_type": ["Xbox", "SteamDeck", "Playstation", "PC"],        # EControllerType
	"shadow_quality": ["Off", "Hard", "Soft"],                            # ShadowQuality
	"anti_aliasing": ["Off", "x2", "x4", "x8"],                           # AntiAliasing
	"grass_quality": ["Low", "Medium", "High"],                           # GrassQuality
	"bloom": ["Off", "Fast", "Fancy"],                                    # Bloom
}
const BOOL_OPTIONS := ["Off", "On"]                                       # BoolSetting

## GetSliderRange (standaard 0..10) [B].
const RANGES := {
	"difficulty": [0.0, 1.0], "ui": [0.0, 1.0], "particle_opacity": [0.0, 1.0], "xp_and_gold": [0.0, 1.0],
	"fps_limit": [30.0, 300.0], "controller_vibration": [0.0, 1.0], "crosshair_size": [0.25, 2.0],
	"music": [0.0, 1.0], "random_enemy_targeting": [0.0, 1.0], "ambience": [0.0, 1.0], "fov": [60.0, 140.0],
	"crosshair_height": [0.0, 1.0], "input_delay": [0.0, 6.0], "master_volume": [0.0, 1.0],
	"auto_select_after_level": [10.0, 600.0], "look_smoothing": [0.0, 1.0], "crosshair_alpha": [0.0, 1.0],
	"minimap_size": [0.5, 2.0], "camera_distance": [0.0, 5.0], "game_sfx": [0.0, 1.0],
}
## GetSliderWholeNumbers [B]; de tekst is dan "{0:N0}", anders "{0:F2}" [B] SliderSetting.
const WHOLE := ["fov", "fps_limit", "input_delay", "max_splits", "num_tomes", "auto_select_after_level"]
## GetSliderIncrement: 0,01 voor de gevoeligheden, anders -1 (vrij) [B].
const INCREMENT_001 := ["sensitivity", "controller_sensitivity"]

## Toetsen (ControlSettingNew): de veldnaam -> de actie in de Godot-InputMap van de namaak. Het origineel bewaart de
## toetsen zelf in Rewired (niet in config.json); de namaak zet ze in config.json onder "keyBindings" [O] keuze.
const KEY_ACTIONS := {
	"keyboard_move_forward": "move_forward", "keyboard_move_backward": "move_back", "keyboard_move_left": "move_left",
	"keyboard_move_right": "move_right", "keyboard_jump": "jump", "keyboard_interact": "interact",
	"keyboard_slide": "slide", "keyboard_aim": "aim", "keyboard_quick_reset": "quick_reset",
	"map_overlay": "map_overlay", "keyboard_jump_ignore_extra_jumps": "jump_bhop", "keyboard_hold_to_wallrun": "wallrun",
}
const PAD_ACTIONS := {
	"controller_jump": "jump", "controller_interact": "interact", "controller_slide": "slide", "controller_aim": "aim",
	"controller_quick_reset": "quick_reset", "controller_map_overlay": "map_overlay",
}
## Acties die de namaak (nog) niet heeft: alleen aangemaakt zodat de toets bewaard en getoond kan worden.
## Standaard Aim = rechtermuisknop (dump instellingen_controls: glyph mouse_right_button) [M].
const EXTRA_ACTIONS := {"aim": [MOUSE_BUTTON_RIGHT], "jump_bhop": [], "wallrun": []}

# Volume: de geluiden van de namaak hebben master 0,69 en muziek 0,48 al in hun dB (sfx.gd SFX_DB, music_player.gd
# MUSIC_DB); de bus zet alleen het verschil met die standaard erbij. UpdateMixerVolume: 20·log10(v), 0 als v <= 0,0001
# -80 dB [B] CurrentSettings.UpdateMixerVolume.
const BUS_SFX := &"SFX"                      # mixergroep GameSFX (player_sfx.gd, sfx.gd, de rest van de spelgeluiden)
const BUS_MUSIC := &"MbMusic"                # mixergroep Music (music_player.gd)
const BUS_UI := &"MbUI"                      # mixergroep UI (knoppen, foutpopup, prestatie-popup) [B] data/_hierarchy
const BUS_AMBIENCE := &"MbAmbience"          # mixergroep GameAmbience (omgevingsgeluid van de map) [B]
const SFX_SCRIPT := preload("res://scripts/audio/sfx.gd")
const QUALITY := preload("res://scripts/core/quality.gd")   # beeld op zwakke hardware (Switch), alleen kosten
const DEBUG_OVERLAY := preload("res://scripts/ui/debug_overlay.gd")   # DebugUI: FPS, SPD en RAM (debug_fps, debug_speed, debug_ram)
## Het origineel bindt QuickReset op de gamepad aan geen enkele knop (Rewired-map: alle knoppen zijn voor andere acties
## of leeg) [B] doc 6 §7.4, dus daar kon je alleen met het toetsenbord snel resetten. Eigen keuze: Back (Minus op de
## Switch, View/Select elders), vasthouden; die knop doet verder niets. Alleen als de actie nog geen knop heeft;
## Reset Controls zet hem terug.
const PAD_DEFAULTS := {"quick_reset": JOY_BUTTON_BACK}
## Pad-assen (Rewired Default-map van de Gamepad Template) [B]: Aim = element 11 (LT/ZL), MapOverlay = element 13
## (RT/ZR). Als as (positieve helft, drempel 0,5): de Switch-lader stuurt ZL/ZR als as 4/5 (0 of 1). Alleen als de
## actie nog geen trigger heeft; Reset Controls zet hem terug.
const PAD_AXIS_DEFAULTS := {"aim": JOY_AXIS_TRIGGER_LEFT, "map_overlay": JOY_AXIS_TRIGGER_RIGHT}
const TRIGGER_DEADZONE := 0.5
## Eigen keuze (Switch-SD): terwijl een schuif of keuze vastgehouden wordt, schrijft config.json hoogstens zo vaak.
const HOLD_SAVE_S := 0.25
## Controls die als bool op de speler staan (player.gd).
const PLAYER_FLAGS := ["inverted_horizontal_axis", "inverted_vertical_axis", "hold_crouch", "rotate_camera_with_arrow_keys"]

var config: Dictionary = {}                  # het hele bestand (ConfigSaveFile)
var volatile := false
var config_path := ""
var _default_bindings: Dictionary = {}       # actie -> [InputEvent] uit project.godot (voor Reset Controls)
var _music_applied := false
var _poll_t := 0.0
var _picking := false
var _save_queued := false
var _hold_saves := false                     # hold_saves(true): opslaan hoogstens elke HOLD_SAVE_S
var _hold_dirty := false
var _last_save_us := 0
var save_count := 0                          # zo vaak is config.json geschreven (ook als volatile: dan "zou"); voor tests

# korte toegang zoals in het origineel (config.cfGameSettings.camera_shake)
var game: Dictionary:
	get: return config.get("cfGameSettings", {})
var video: Dictionary:
	get: return config.get("cfVideoSettings", {})
var audio: Dictionary:
	get: return config.get("cfAudioSettings", {})
var controls: Dictionary:
	get: return config.get("cfControlSettings", {})
var visuals: Dictionary:
	get: return config.get("cfVisualsSettings", {})


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var prog: Node = get_node_or_null("/root/Progress")
	volatile = bool(prog.get("volatile")) if prog else true
	var dir: String = str(prog.get("save_dir")) if prog and prog.get("save_dir") != null else "user://save"
	config_path = dir.path_join(FILE)
	_capture_default_bindings()
	if volatile:
		config = defaults()
	else:
		load_config()
	if OS.has_feature("switch_nx") or float(QUALITY.value("perf_log", 0.0)) > 0.0:
		# Switch-logboek: wordt de instelling geladen? (megakip 19-10: personagetegels zwart na Unlock everything)
		print("[settings] config=%s unlock_all=%s progress_unlock_all=%s volatile=%s" % [config_path,
			get_value("unlock_all"), prog.get("unlock_all") if prog else "?", volatile])
	_ensure_buses()
	_apply_bindings()
	apply_all()
	QUALITY.apply_root(self)
	# DebugUI (AlwaysManagers): bestaat altijd, ook in het hoofdmenu; toont wat de debug-instellingen aan hebben staan
	var dbg: Node = DEBUG_OVERLAY.new()
	dbg.name = "DebugOverlay"
	add_child(dbg)
	Events.player_spawned.connect(func(_p: Node) -> void: _apply_player.call_deferred())
	Events.stage_started.connect(func(_i: int) -> void: _apply_stage.call_deferred())
	Events.encounter_opened.connect(_on_encounter_opened)
	# Bloom en AO ook op omgevingen die later komen (de wereld van het hoofdmenu, menu_world.gd)
	get_tree().node_added.connect(func(n: Node) -> void:
		if n is WorldEnvironment:
			_apply_env.call_deferred(n)
		elif n is AudioStreamPlayer or n is AudioStreamPlayer3D:
			_route_audio(n))


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		if _save_queued or _hold_dirty:
			_save_queued = false
			_hold_dirty = false
			save_config()


func _process(delta: float) -> void:
	# vasthouden (hold_saves): de uitgestelde wijziging hoogstens elke HOLD_SAVE_S schrijven (echte tijd)
	if _hold_dirty and Time.get_ticks_usec() - _last_save_us >= int(HOLD_SAVE_S * 1000000.0):
		_hold_dirty = false
		save_config()
	# de muziekbus maakt music_player.gd pas bij het eerste nummer
	_poll_t -= delta
	if _poll_t <= 0.0:
		_poll_t = 0.5
		var has_music := AudioServer.get_bus_index(BUS_MUSIC) >= 0
		if has_music and not _music_applied:
			_apply_audio()
		_music_applied = has_music


# ---------------------------------------------------------------- bestand

## ConfigSaveFile met de standaardwaarden (ctor + Init) [B]; preferences/otherSettings zoals het origineel.
static func defaults() -> Dictionary:
	var c := {"settingsVersion": SETTINGS_VERSION, "hasSelectedLanguage": false}
	for cls in CLASSES:
		c[cls] = (CLASSES[cls] as Dictionary).duplicate(true)
	c["otherSettings"] = {"hideCompletedQuests": false, "hasAcceptedPhotoSensitivity": false, "lastSteamLanguage": "en"}
	c["preferences"] = {"characterSkins": {}, "characterHats": {}, "selectedCharacter": 0, "hasShownUnlocks": false,
		"hasShownQuests": false, "hasShownShop": false, "hasShownLeaderboards": false, "hasShownQuickQuests": false,
		"hasShownWarningForChestSkip": false}
	c["keyBindings"] = {}
	return c


## Lezen en aanvullen: ontbrekende velden krijgen hun standaardwaarde, getallen weer hun eigen soort (JSON kent alleen
## float). Onbekende sleutels blijven staan (vooruit/terug compatibel).
func load_config() -> void:
	config = defaults()
	if not FileAccess.file_exists(config_path):
		save_config()
		return
	var f := FileAccess.open(config_path, FileAccess.READ)
	var d: Variant = JSON.parse_string(f.get_as_text()) if f else null
	if not (d is Dictionary):
		push_warning("Settings: %s onleesbaar, standaardwaarden" % config_path)
		return
	for k in d:
		if not CLASSES.has(k):
			config[k] = d[k]
	for cls in CLASSES:
		var src: Dictionary = d.get(cls, {}) if d.get(cls) is Dictionary else {}
		var dst: Dictionary = config[cls]
		for k in src:
			dst[k] = _coerce(cls, k, src[k])


func save_config() -> void:
	save_count += 1
	_last_save_us = Time.get_ticks_usec()
	if volatile or config_path == "":
		return
	DirAccess.make_dir_recursive_absolute(config_path.get_base_dir())
	var f := FileAccess.open(config_path, FileAccess.WRITE)
	if f == null:
		push_warning("Settings: kan %s niet schrijven" % config_path)
		return
	f.store_string(JSON.stringify(config, "\t"))


## CurrentSettings.UpdateSave schrijft bij elke wijziging [B]; slepen geeft er veel per seconde, dus één keer per beeld.
func _queue_save() -> void:
	if _hold_saves:
		_hold_dirty = true                       # _process schrijft hem (hoogstens elke HOLD_SAVE_S)
		return
	if _save_queued:
		return
	_save_queued = true
	(func() -> void:
		_save_queued = false
		save_config()).call_deferred()


## Eigen keuze (Switch-SD): aan zolang een schuif of keuze vastgehouden wordt (settings_window.gd). Wijzigingen gaan
## dan hoogstens elke HOLD_SAVE_S naar config.json, bij loslaten meteen de laatste. Het origineel schrijft bij elke
## wijziging (CurrentSettings.UpdateSave) [B]; met de versnelling is dat tot een keer per beeld.
func hold_saves(on: bool) -> void:
	if _hold_saves == on:
		return
	_hold_saves = on
	if not on and _hold_dirty:
		_hold_dirty = false
		_queue_save()


# ---------------------------------------------------------------- voorkeuren per personage (Preferences) [B]

func _prefs() -> Dictionary:
	if not (config.get("preferences") is Dictionary):
		config["preferences"] = {}
	return config["preferences"]


## preferences.characterSkins[ECharacter]: index in DataManager.GetSkins(personage), de lijst die SkinSelection.
## SetCharacter sorteert en die een run leest (player_renderer.gd _skin_for) [B]. Geen voorkeur = 0.
func get_character_skin(e_char: String) -> int:
	var d: Variant = _prefs().get("characterSkins", {})
	return int((d as Dictionary).get(e_char, 0)) if d is Dictionary else 0


## save = false: alleen in het geheugen (SkinSelection.SetCurrentlySelected schrijft zelf niet [B]); de personagekeuze
## bewaart bij verlaten of CONFIRM.
func set_character_skin(e_char: String, index: int, save := true) -> void:
	var p := _prefs()
	if not (p.get("characterSkins") is Dictionary):
		p["characterSkins"] = {}
	(p["characterSkins"] as Dictionary)[e_char] = index
	if save:
		_queue_save()


## Preferences.GetCharacterHat: de EHat-naam van de hoed van dit personage; "" = geen hoed (EHat None) [B].
func get_character_hat(e_char: String) -> String:
	var d: Variant = _prefs().get("characterHats", {})
	var v: Variant = (d as Dictionary).get(e_char, "") if d is Dictionary else ""
	var h := str(v)
	if v is int or v is float:
		h = str(Data.enum_values("EHat").get(str(int(v)), ""))      # een getal (Newtonsoft zonder StringEnumConverter) [A]
	return "" if h == "None" else h


## Preferences.SetCharacterHat [B]; "" = geen hoed.
func set_character_hat(e_char: String, hat: String, save := true) -> void:
	var p := _prefs()
	if not (p.get("characterHats") is Dictionary):
		p["characterHats"] = {}
	var d := p["characterHats"] as Dictionary
	if hat == "" or hat == "None":
		d.erase(e_char)
	else:
		d[e_char] = hat
	if save:
		_queue_save()


static func _coerce(cls: String, key: String, v: Variant) -> Variant:
	var def: Variant = (CLASSES.get(cls, {}) as Dictionary).get(key)
	match typeof(def):
		TYPE_INT: return int(v) if (v is float or v is int or v is bool) else def
		TYPE_FLOAT: return float(v) if (v is float or v is int) else def
		TYPE_STRING: return str(v)
	return v


# ---------------------------------------------------------------- lezen en schrijven

## De klasse waar een veld in staat ("" = onbekend).
static func class_of(setting_name: String) -> String:
	for cls in CLASSES:
		if (CLASSES[cls] as Dictionary).has(setting_name):
			return cls
	return ""


func get_value(setting_name: String) -> Variant:
	var cls := class_of(setting_name)
	if cls == "":
		return null
	return (config.get(cls, {}) as Dictionary).get(setting_name, CLASSES[cls][setting_name])


## CurrentSettings.BetterUpdateCfSettings: waarde zetten, bewaren (UpdateSave) en toepassen (OnSettingUpdated).
func set_value(setting_name: String, value: Variant) -> void:
	var cls := class_of(setting_name)
	if cls == "":
		push_warning("Settings: onbekende instelling " + setting_name)
		return
	var sec: Dictionary = config[cls]
	var old: Variant = sec.get(setting_name)
	var nv: Variant = _coerce(cls, setting_name, value)
	if typeof(nv) == TYPE_FLOAT and is_whole(setting_name):
		nv = roundf(nv)
	if typeof(nv) == TYPE_FLOAT:
		var r := slider_range(setting_name)
		nv = clampf(nv, r[0], r[1])
	elif typeof(nv) == TYPE_INT and class_of(setting_name) != "":
		var n := options(setting_name).size()
		if n > 0 and setting_name not in ["resolution", "target_monitor", "language", "controller"]:
			nv = clampi(nv, 0, n - 1)
	sec[setting_name] = nv
	_queue_save()
	_apply_one(setting_name, nv)
	setting_changed.emit(setting_name, nv, old)


func reset_all() -> void:
	var keep: Dictionary = config.get("keyBindings", {})
	config = defaults()
	config["keyBindings"] = keep
	save_config()
	apply_all()
	for cls in CLASSES:
		for k in CLASSES[cls]:
			setting_changed.emit(k, get_value(k), null)


# ---------------------------------------------------------------- beschrijving (voor het scherm)

## Soort rij: "enum", "slider", "control", "resolution", "language", "controller" [B] GetSettingType.
static func kind_of(setting_name: String) -> String:
	if setting_name == "resolution":
		return "resolution"
	if setting_name == "language":
		return "language"
	if setting_name == "controller":
		return "controller"
	var def: Variant = (CLASSES.get(class_of(setting_name), {}) as Dictionary).get(setting_name)
	match typeof(def):
		TYPE_FLOAT: return "slider"
		TYPE_STRING: return "control"
	return "enum"


## Zichtbaar in het scherm (hiddenSettings nooit, advancedSettings met show_advanced_settings 1) [B].
func is_visible_setting(setting_name: String) -> bool:
	if setting_name in HIDDEN:
		return false
	if setting_name in PC_ONLY and QUALITY.low_end():
		return false
	if setting_name in ADVANCED:
		return int(get_value("show_advanced_settings")) == 1
	return true


## De naam in het scherm: tabel Settings<Klasse>/<CheckSettingName(naam)> [B] SettingNameToReadable.
static func label_of(setting_name: String) -> String:
	var tables := {"cfGameSettings": "SettingsGame", "cfVideoSettings": "SettingsVideo",
		"cfControlSettings": "SettingsControls", "cfAudioSettings": "SettingsAudio", "cfVisualsSettings": "SettingsVisuals"}
	var key := check_setting_name(setting_name)
	var t := str(tables.get(class_of(setting_name), "SettingsGame"))
	var fallback := key.replace("_", " ").capitalize()
	return Data.text("%s/%s" % [t, key], fallback)


## CheckSettingName: "controller_" en "keyboard_" weg, behalve bij controller_sensitivity en
## pause_on_controller_disconnect [B].
static func check_setting_name(setting_name: String) -> String:
	if setting_name in ["controller_sensitivity", "pause_on_controller_disconnect"]:
		return setting_name
	return setting_name.replace("controller_", "").replace("keyboard_", "")


## De keuzes (enum-namen; niet vertaald) van een keuze-instelling.
func options(setting_name: String) -> Array:
	if ENUMS.has(setting_name):
		return ENUMS[setting_name]
	match setting_name:
		"resolution": return resolution_names()
		"target_monitor": return monitor_names()
		"language": return ["English"]          # alleen Engels in de namaak [O]
		"controller": return controller_names()
	if typeof((CLASSES.get(class_of(setting_name), {}) as Dictionary).get(setting_name)) == TYPE_INT:
		return BOOL_OPTIONS
	return []


## GetSettingEnumLocalized: SettingEnums/<naam> [B].
static func option_text(option: String) -> String:
	return Data.text("SettingEnums/" + option, option)


static func slider_range(setting_name: String) -> Array:
	return RANGES.get(setting_name, [0.0, 10.0])


static func is_whole(setting_name: String) -> bool:
	return setting_name in WHOLE


## Stap voor pijltjes/stick (SliderSetting.ControllerInputDir): hele getallen 1, gevoeligheid 0,01, anders 1 % van het
## bereik. [A] de stap zelf is in de code niet te lezen (FPU-argumenten).
static func slider_step(setting_name: String) -> float:
	if is_whole(setting_name):
		return 1.0
	if setting_name in INCREMENT_001:
		return 0.01
	var r := slider_range(setting_name)
	return (float(r[1]) - float(r[0])) / 100.0


## "{0:N0}" of "{0:F2}" [B] SliderSetting.ShowValue (N0 met duizendtal-teken; niet nodig onder 1000 [A]).
static func slider_text(setting_name: String, v: float) -> String:
	if is_whole(setting_name):
		return str(int(roundf(v)))
	return "%.2f" % v


## FpsLimitSetting: uitgeschakeld zolang VSync aan staat, met "Requires: VSync - Off" [B].
func disabled_text(setting_name: String) -> String:
	if setting_name == "fps_limit" and int(get_value("vsync")) != 0:
		return "%s: %s - %s" % [Data.text("Other/REQUIRES", "Requires"), Data.text("SettingsVideo/vsync", "VSync"),
			Data.text("SettingEnums/Off", "Off")]
	return ""


# ---------------------------------------------------------------- vlaggen voor andere onderdelen

func skip_chest_animation() -> bool:
	return int(get_value("skip_chest_animation")) == 1


func skip_portal_animation() -> bool:
	return int(get_value("skip_portal_animation")) == 1


func enemy_targeting_mode() -> int:
	return int(get_value("enemy_targeting_mode"))


func random_enemy_targeting() -> float:
	return float(get_value("random_enemy_targeting"))


func enable_silver_pots() -> bool:
	return int(get_value("enable_silver_pots")) == 1


func show_hud() -> bool:
	return int(get_value("show_hud")) == 1


## MyColorUtility.GetHealthBarColor, alfa 0,75 (HealthUI.SetHealthBarColor) [B].
static func hp_bar_color(index: int) -> Color:
	match index:
		1: return Color(1.0, 1.0, 1.0, 0.75)
		2: return Color(1.0, 0.92156863, 0.015686275, 0.75)
		3: return Color(0.0, 0.0, 1.0, 0.75)
		4: return Color(1.0, 0.0, 1.0, 0.75)
	return Color(1.0, 0.0, 0.0, 0.75)


# ---------------------------------------------------------------- scherm: resolutie, monitor, controller

## GetMyResolutions: Unity geeft de standen van de monitor; Godot kent die niet. [O] keuze: gangbare maten tot de
## schermgrootte, plus de schermgrootte zelf.
func resolutions() -> Array[Vector2i]:
	var screen := DisplayServer.screen_get_size(DisplayServer.window_get_current_screen())
	var out: Array[Vector2i] = []
	for s in [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1600, 900), Vector2i(1920, 1080),
			Vector2i(2560, 1440), Vector2i(3200, 1800), Vector2i(3840, 2160)]:
		if s.x <= screen.x and s.y <= screen.y and not out.has(s):
			out.append(s)
	if screen.x > 0 and not out.has(screen):
		out.append(screen)
	return out


## "{0}x{1}" [B] GetResolutionNames.
func resolution_names() -> Array:
	var out := []
	for r in resolutions():
		out.append("%dx%d" % [r.x, r.y])
	return out


## Index van de resolutie in de lijst; -1 (standaard) = de huidige schermgrootte.
func resolution_index() -> int:
	var i := int(get_value("resolution"))
	var list := resolutions()
	if i < 0 or i >= list.size():
		return list.size() - 1
	return i


## Monitor-index van de instelling -> Godot-scherm: 0 = het hoofdscherm, daarna de andere [A] (Unity displayLayout
## begint meestal bij het hoofdscherm).
static func screen_of(index: int) -> int:
	var order: Array[int] = [DisplayServer.get_primary_screen()]
	for i in DisplayServer.get_screen_count():
		if not order.has(i):
			order.append(i)
	return order[clampi(index, 0, order.size() - 1)]


## GetMonitorNames: Godot geeft geen monitornamen [O]: "Monitor 1", "Monitor 2", ...
func monitor_names() -> Array:
	var out := []
	for i in maxi(DisplayServer.get_screen_count(), 1):
		out.append("Monitor %d" % (i + 1))
	return out


## GetControllers: de aangesloten controllers, anders "None" [B] (dump: "None").
func controller_names() -> Array:
	var out := []
	for id in Input.get_connected_joypads():
		out.append(Input.get_joy_name(id))
	if out.is_empty():
		out.append(Data.text("SettingEnums/None", "None"))
	return out


# ---------------------------------------------------------------- toepassen

func apply_all() -> void:
	_apply_audio()
	_apply_window()
	_apply_player()
	_apply_stage()


## CurrentSettings.OnSettingUpdated: per instelling [B]; wat de namaak niet heeft wordt alleen bewaard.
## Andere onderdelen lezen hun instelling zelf (net als het origineel, dat SaveManager.config op de plek leest) [B]:
##   enemy_targeting.gd (doelkeuze), interactable_chest.gd/pickups.gd/chest_handler.gd (kist overslaan),
##   spawn_portal.gd + stage.gd (portaal overslaan), map.gd (zilveren potten), offers_window.gd (cijfertoetsen),
##   ui_root.gd (Quick Reset), grass_chunks.gd (gras), stage.gd (schaduw), unity_fx.gd (deeltjes, ook Auto Opacity),
##   sfx.gd (XP & Gold), player_aim.gd (hold_aim en crosshair_*, afspraak C9; zonder dat bestand alleen bewaard).
## Alleen bewaard (de namaak heeft het onderdeel niet): input_delay (maxQueuedFrames; Godot zet de wachtrij alleen bij
## het opstarten), show_tips (InputTipUi), show_item_feed (ServerFeed), soft_particles (geen zachte deeltjes),
## motion_blur (geen bewegingsonscherpte), super_quick_resets (StartBlackOverlay). damage_flash leest het origineel
## nergens [B].
func _apply_one(setting_name: String, _v: Variant) -> void:
	match setting_name:
		"master_volume", "music", "game_sfx", "ambience", "ui", "xp_and_gold":
			_apply_audio()
		"resolution", "target_monitor", "fullscreen_mode", "vsync", "fps_limit", "anti_aliasing":
			_apply_window()
		"fov", "camera_distance", "camera_shake", "sensitivity", "look_smoothing", "controller_sensitivity", \
				"inverted_horizontal_axis", "inverted_vertical_axis", "hold_crouch", "rotate_camera_with_arrow_keys":
			_apply_player()
		"bloom", "ambient_occlusion", "damage_numbers":
			_apply_stage()
		"warning_color":
			_apply_warning()


func _db(v: float) -> float:
	return -80.0 if v <= 0.0001 else 20.0 * log(v) / log(10.0)


func _ensure_buses() -> void:
	for bus in [BUS_SFX, BUS_UI, BUS_AMBIENCE]:
		if AudioServer.get_bus_index(bus) < 0:
			AudioServer.add_bus()
			var i := AudioServer.bus_count - 1
			AudioServer.set_bus_name(i, bus)
			AudioServer.set_bus_send(i, &"Master")


## Master en muziek: het verschil met de standaard (die zit al in de dB van de geluiden). UpdateMixerVolume op de
## groepen [B]: game_sfx -> GameSfxVolume (bus "SFX"), ui -> UiVolume (bus "MbUI"), ambience -> AmbienceVolume
## (bus "MbAmbience"). XP & Gold is geen mixergroep maar het volume van de xp- en goud-AudioSource (AudioManager);
## dat doet sfx.gd zelf (xp_gold_level).
func _apply_audio() -> void:
	var m := float(get_value("master_volume"))
	AudioServer.set_bus_volume_db(0, _db(m) - _db(0.69))
	var mi := AudioServer.get_bus_index(BUS_MUSIC)
	if mi >= 0:
		AudioServer.set_bus_volume_db(mi, _db(float(get_value("music"))) - _db(0.48))
	for pair in [[BUS_SFX, "game_sfx"], [BUS_UI, "ui"], [BUS_AMBIENCE, "ambience"]]:
		var bi := AudioServer.get_bus_index(pair[0])
		if bi >= 0:
			AudioServer.set_bus_volume_db(bi, _db(float(get_value(pair[1]))))


## Elke AudioStreamPlayer die op "Master" binnenkomt krijgt de bus van zijn mixergroep (sfx.gd bus_for_path: UI,
## omgeving of spelgeluid), zodat ook de spelers van andere schermen (kist, shrine, menu-omgeving) hun schuif volgen.
## Muziek (MbMusic) en spelers met een eigen bus blijven zoals ze zijn.
func _route_audio(n: Node) -> void:
	if not is_instance_valid(n):
		return
	var bus: Variant = n.get("bus")
	if bus == null or StringName(bus) != &"Master":
		return
	var path := ""
	var st: Variant = n.get("stream")
	if st is AudioStream:
		path = (st as AudioStream).resource_path
	n.set("bus", SFX_SCRIPT.bus_for_path(path))


func _window_allowed() -> bool:
	return not volatile and DisplayServer.get_name() != "headless"


## Fullscreen Mode (Screen.fullScreenMode), Resolution, Target Monitor, VSync (vSyncCount), FPS Limit
## (Application.targetFrameRate, alleen zonder VSync), Anti Aliasing (msaa) [B] CurrentSettings.
func _apply_window() -> void:
	var vp := get_viewport()
	if vp:
		vp.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_8X][clampi(int(get_value("anti_aliasing")), 0, 3)]
		QUALITY.apply_viewport(vp)
	if not _window_allowed():
		return
	var vs := int(get_value("vsync"))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED if vs == 0 else DisplayServer.VSYNC_ENABLED)
	if vs == 0:
		Engine.max_fps = int(get_value("fps_limit"))
	elif vs == 2:
		# Half (vSyncCount 2): Godot kent geen halve VSync [A]: de helft van de verversing
		Engine.max_fps = maxi(int(DisplayServer.screen_get_refresh_rate() / 2.0), 30)
	else:
		Engine.max_fps = 0
	# samenvoegen golf 3 (U1 <-> T): een stand 'Beeldplafond' of 'Tikken per beeld' uit het debug-menu blijft gelden na een wijziging
	# van VSync of FPS Limit (zonder stand doet dit niets; quality.gd apply_pacing)
	QUALITY.apply_pacing()
	if QUALITY.low_end():
		return          # Switch: geen scherm kiezen, geen venster- of volledig-schermstand, geen venstergrootte
	var scr := screen_of(int(get_value("target_monitor")))
	if DisplayServer.window_get_current_screen() != scr:
		DisplayServer.window_set_current_screen(scr)
	var mode := int(get_value("fullscreen_mode"))
	var want: int = [DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN, DisplayServer.WINDOW_MODE_FULLSCREEN,
		DisplayServer.WINDOW_MODE_MAXIMIZED, DisplayServer.WINDOW_MODE_WINDOWED][clampi(mode, 0, 3)]
	if DisplayServer.window_get_mode() != want:
		DisplayServer.window_set_mode(want as DisplayServer.WindowMode)
	if want == DisplayServer.WINDOW_MODE_WINDOWED and int(get_value("resolution")) >= 0:
		var r: Vector2i = resolutions()[resolution_index()]
		if DisplayServer.window_get_size() != r:
			DisplayServer.window_set_size(r)


## FOV, Camera Distance, Camera Shake (PlayerCamera / CameraShakerController) en Sensitivity, Look Smoothing,
## Controller Sensitivity (PlayerInput) op de speler van de stage.
func _apply_player() -> void:
	var p: Node = Run.stage.get("player") if Run.stage != null and is_instance_valid(Run.stage) else null
	if p == null or not is_instance_valid(p):
		return
	for k in ["sensitivity", "look_smoothing", "controller_sensitivity"]:
		if k in p:
			p.set(k, float(get_value(k)))
	# Controls: omgekeerde assen, Hold Crouch, camera met pijltjes (PlayerInput.MovementInput/ManualRotation) [B]
	for k in PLAYER_FLAGS:
		if k in p:
			p.set(k, int(get_value(k)) == 1)
	var rig: Node = p.get("camera_rig") if "camera_rig" in p else null
	if rig == null:
		return
	if "fov" in rig:
		rig.set("fov", int(get_value("fov")))
	if "camera_distance" in rig:
		rig.set("camera_distance", float(get_value("camera_distance")))
	if "camera_shake" in rig:
		rig.set("camera_shake", int(get_value("camera_shake")) == 1)
	var cam: Variant = rig.get("camera")
	if cam is Camera3D:
		(cam as Camera3D).fov = float(int(get_value("fov")))        # (float)(int)fov [B] doc 6 §6


## Bloom en Ambient Occlusion op de omgeving van de scène (UnityConv.apply_post zet ze aan); Damage Numbers op de
## laag met schadegetallen (ui_root.numbers) [A].
func _apply_stage() -> void:
	var root: Node = get_tree().current_scene if get_tree() else null
	if root == null:
		return
	for we in root.find_children("*", "WorldEnvironment", true, false):
		_apply_env(we)
	var ui := get_tree().get_first_node_in_group("ui_root")
	if ui and ui.get("numbers") is CanvasItem:
		(ui.get("numbers") as CanvasItem).visible = int(get_value("damage_numbers")) == 1
	_apply_warning()


## Effects > Enemy Attack Indicator Color (warning_color) [B] CurrentSettings.OnSettingUpdated: warningMaterial._MainColor
## = MyColorUtility.GetWarningColor(kleur) met alfa 0,5; ook bij het opstarten (dus standaard Red #FF0C00, gelijk aan
## WarningField.json). In de namaak het gedeelde materiaal van de waarschuwingsbollen (enemy_fx.gd _warn_mat).
func _apply_warning() -> void:
	var em: Node = Combat.enemies()
	if em == null:
		return
	var fx: Variant = em.get("fx")
	if not (fx is Object) or not is_instance_valid(fx):
		return
	var mat: Variant = (fx as Object).get("_warn_mat")
	if mat is ShaderMaterial:
		(mat as ShaderMaterial).set_shader_parameter("main_color", warning_color(int(get_value("warning_color"))))


## MyColorUtility.GetWarningColor (cctor: #FF0C00, #ffffff, #fff82b, #4275f5, #d91cff) met alfa 0,5 [B].
static func warning_color(index: int) -> Color:
	var hex: String = ["FF0C00", "ffffff", "fff82b", "4275f5", "d91cff"][clampi(index, 0, 4)]
	var c := Color.html(hex)
	c.a = 0.5
	return c


## Bloom (Off / Fast / Fancy: aan of uit [A], de namaak heeft één soort gloed) en Ambient Occlusion.
func _apply_env(we: Node) -> void:
	if not is_instance_valid(we) or not (we is WorldEnvironment):
		return
	var env: Environment = (we as WorldEnvironment).environment
	if env:
		env.glow_enabled = int(get_value("bloom")) != 0
		env.ssao_enabled = int(get_value("ambient_occlusion")) != 0
		QUALITY.apply_env(env)


## UpgradePicker.AutoSelectUpgrade: met auto_select_upgrades 1 en level >= auto_select_after_level kiest het spel de
## hoogste zeldzaamheid (ERarity; gelijk = de eerste) [B] doc 3 §4.2. In het origineel opent er geen venster; hier
## sluit het venster een beeld later weer [A] (de wachtrij is van een ander onderdeel).
func _on_encounter_opened(kind: String, payload: Dictionary) -> void:
	if kind != "Levelup" or int(get_value("auto_select_upgrades")) != 1 or _picking:
		return
	if Run.inventory == null or float(Run.inventory.get("level")) < float(get_value("auto_select_after_level")):
		return
	var order := ["New", "Common", "Uncommon", "Rare", "Epic", "Legendary"]
	var best := -1
	var best_r := -1
	var offers: Array = payload.get("offers", [])
	for i in offers.size():
		var r := order.find(str((offers[i] as Dictionary).get("rarity", "Common")))
		if r > best_r:
			best_r = r
			best = i
	if best < 0:
		return
	_picking = true
	(func() -> void:
		_picking = false
		if Run.inventory and Run.inventory.encounters.is_open() and Run.inventory.encounters.current_kind() == "Levelup":
			Run.inventory.encounters.choose(best)).call_deferred()


# ---------------------------------------------------------------- toetsen

func _capture_default_bindings() -> void:
	for act in PAD_DEFAULTS:
		if InputMap.has_action(act) and not InputMap.action_get_events(act).any(func(e: InputEvent) -> bool: return e is InputEventJoypadButton):
			var jb := InputEventJoypadButton.new()
			jb.device = -1
			jb.button_index = PAD_DEFAULTS[act]
			InputMap.action_add_event(act, jb)
	for act in EXTRA_ACTIONS:
		if not InputMap.has_action(act):
			InputMap.add_action(act, 0.5)
			for b in EXTRA_ACTIONS[act]:
				var mb := InputEventMouseButton.new()
				mb.button_index = b
				InputMap.action_add_event(act, mb)
	for act in PAD_AXIS_DEFAULTS:
		if InputMap.has_action(act) and not InputMap.action_get_events(act).any(func(e: InputEvent) -> bool: return _is_trigger(e)):
			InputMap.action_set_deadzone(act, TRIGGER_DEADZONE)
			var jm := InputEventJoypadMotion.new()
			jm.device = -1
			jm.axis = PAD_AXIS_DEFAULTS[act]
			jm.axis_value = 1.0
			InputMap.action_add_event(act, jm)
	for act in _all_actions():
		var evs: Array = []
		for e in InputMap.action_get_events(act):
			evs.append(e.duplicate())
		_default_bindings[act] = evs


func _all_actions() -> Array:
	var out := []
	for d in [KEY_ACTIONS, PAD_ACTIONS]:
		for k in d:
			if not out.has(d[k]):
				out.append(d[k])
	return out


static func _is_pad(e: InputEvent) -> bool:
	return e is InputEventJoypadButton or _is_trigger(e)


## Een trigger als knop (LT/ZL of RT/ZR, positieve helft): een pad-toets zoals in Rewired (element 11/13) [B].
static func _is_trigger(e: InputEvent) -> bool:
	if not (e is InputEventJoypadMotion):
		return false
	var m := e as InputEventJoypadMotion
	return (m.axis == JOY_AXIS_TRIGGER_LEFT or m.axis == JOY_AXIS_TRIGGER_RIGHT) and m.axis_value > 0.0


static func _is_kb(e: InputEvent) -> bool:
	return e is InputEventKey or e is InputEventMouseButton


## De (hoogstens 2) toetsen van een rij: keyboard-rijen toets/muis, controller-rijen knoppen. Leeg = "".
func binding_events(setting_name: String) -> Array:
	var act: String = KEY_ACTIONS.get(setting_name, PAD_ACTIONS.get(setting_name, ""))
	if act == "" or not InputMap.has_action(act):
		return []
	var pad := PAD_ACTIONS.has(setting_name)
	var out := []
	for e in InputMap.action_get_events(act):
		if (pad and _is_pad(e)) or (not pad and _is_kb(e)):
			out.append(e)
	return out.slice(0, 2)


## Naam van een gamepad-knop voor in een tekst. De Switch heeft de letters als de Xbox maar L/R/ZL/ZR, Minus en Plus;
## de lader stuurt Minus als Back, Plus als Start, L en R als schouders. Op zwakke hardware (Switch) of met een
## Nintendo-controller de Switch-namen, anders die van de Xbox.
static func pad_button_name(index: int) -> String:
	var nx := QUALITY.low_end()
	if not nx:
		for id in Input.get_connected_joypads():
			var jn := Input.get_joy_name(id).to_lower()
			if "nintendo" in jn or "switch" in jn or "joy-con" in jn:
				nx = true
	match index:
		JOY_BUTTON_A: return "A"
		JOY_BUTTON_B: return "B"
		JOY_BUTTON_X: return "X"
		JOY_BUTTON_Y: return "Y"
		JOY_BUTTON_BACK: return "Minus" if nx else "Back"
		JOY_BUTTON_START: return "Plus" if nx else "Start"
		JOY_BUTTON_LEFT_SHOULDER: return "L" if nx else "LB"
		JOY_BUTTON_RIGHT_SHOULDER: return "R" if nx else "RB"
		JOY_BUTTON_LEFT_STICK: return "Left Stick (press)"
		JOY_BUTTON_RIGHT_STICK: return "Right Stick (press)"
		JOY_BUTTON_DPAD_UP: return "D-Pad Up"
		JOY_BUTTON_DPAD_DOWN: return "D-Pad Down"
		JOY_BUTTON_DPAD_LEFT: return "D-Pad Left"
		JOY_BUTTON_DPAD_RIGHT: return "D-Pad Right"
	return "Button %d" % index


## Eigen toevoeging (Switch): achter Quick Reset en Super Quick Resets staat welke knop je vasthoudt, bv.
## " (hold Minus)": de gamepad-knop van de actie quick_reset zoals hij nu is ingesteld. Op de pc "" (het scherm blijft
## zoals het origineel). Zonder knop op de gamepad: de toets.
func quick_reset_hint() -> String:
	if not QUALITY.low_end():
		return ""
	var names: Array[String] = []
	for e in InputMap.action_get_events("quick_reset"):
		if e is InputEventJoypadButton:
			names.append(pad_button_name((e as InputEventJoypadButton).button_index))
	if names.is_empty():
		for e in InputMap.action_get_events("quick_reset"):
			if e is InputEventKey:
				var k := e as InputEventKey
				names.append(OS.get_keycode_string(k.physical_keycode if k.physical_keycode != 0 else k.keycode))
	if names.is_empty():
		return ""
	return " (hold %s)" % " / ".join(names)


## Toets in vak 0 of 1 van een rij zetten (null = None, InputSettingNew: "[ESC] to set None"). Bewaard in keyBindings.
func set_binding(setting_name: String, slot: int, ev: InputEvent) -> void:
	var act: String = KEY_ACTIONS.get(setting_name, PAD_ACTIONS.get(setting_name, ""))
	if act == "":
		return
	var pad := PAD_ACTIONS.has(setting_name)
	var cur := binding_events(setting_name)
	while cur.size() <= slot:
		cur.append(null)
	cur[slot] = ev
	for e in InputMap.action_get_events(act):
		if (pad and _is_pad(e)) or (not pad and _is_kb(e)):
			InputMap.action_erase_event(act, e)
	for e in cur:
		if e != null:
			InputMap.action_add_event(act, e)
	_store_bindings(act)
	setting_changed.emit(setting_name, get_value(setting_name), null)


func _store_bindings(act: String) -> void:
	var kb: Dictionary = config.get("keyBindings", {})
	var list := []
	for e in InputMap.action_get_events(act):
		var d := event_to_dict(e)
		if not d.is_empty():
			list.append(d)
	kb[act] = list
	config["keyBindings"] = kb
	save_config()


## Settings.ResetControls: alle toetsen terug naar de standaard.
func reset_controls() -> void:
	for act in _default_bindings:
		InputMap.action_erase_events(act)
		for e in _default_bindings[act]:
			InputMap.action_add_event(act, (e as InputEvent).duplicate())
	config["keyBindings"] = {}
	save_config()
	for k in KEY_ACTIONS:
		setting_changed.emit(k, get_value(k), null)
	for k in PAD_ACTIONS:
		setting_changed.emit(k, get_value(k), null)


func _apply_bindings() -> void:
	var kb: Dictionary = config.get("keyBindings", {})
	for act in kb:
		if not InputMap.has_action(act) or not (kb[act] is Array):
			continue
		var evs: Array = []
		for d in kb[act]:
			var e := dict_to_event(d)
			if e:
				evs.append(e)
		# alleen de knoppen vervangen; stick-assen (InputEventJoypadMotion) blijven
		for e in InputMap.action_get_events(act):
			if _is_kb(e) or _is_pad(e):
				InputMap.action_erase_event(act, e)
		for e in evs:
			InputMap.action_add_event(act, e)


static func event_to_dict(e: InputEvent) -> Dictionary:
	if e is InputEventKey:
		var k := e as InputEventKey
		return {"key": int(k.physical_keycode if k.physical_keycode != 0 else k.keycode)}
	if e is InputEventMouseButton:
		return {"mouse": int((e as InputEventMouseButton).button_index)}
	if e is InputEventJoypadButton:
		return {"pad": int((e as InputEventJoypadButton).button_index)}
	if _is_trigger(e):
		return {"pad_axis": int((e as InputEventJoypadMotion).axis)}
	return {}


static func dict_to_event(d: Variant) -> InputEvent:
	if not (d is Dictionary):
		return null
	if d.has("key"):
		var k := InputEventKey.new()
		k.physical_keycode = int(d.key) as Key
		return k
	if d.has("mouse"):
		var m := InputEventMouseButton.new()
		m.button_index = int(d.mouse) as MouseButton
		return m
	if d.has("pad"):
		var j := InputEventJoypadButton.new()
		j.button_index = int(d.pad) as JoyButton
		j.device = -1
		return j
	if d.has("pad_axis"):
		var a := InputEventJoypadMotion.new()
		a.axis = int(d.pad_axis) as JoyAxis
		a.axis_value = 1.0
		a.device = -1
		return a
	return null
