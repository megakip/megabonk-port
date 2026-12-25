extends CanvasLayer
## AchievementPopup (G/AchievementPopup.c) [B]: bij elke klare prestatie (MyAchievements.A_Unlocked) een melding met het
## pictogram, de naam en de eis. Een wachtrij: 0,75 s inschuiven (InOutQuad), 4,0 s blijven, 0,75 s terug; daarna de
## volgende. Leeft in AlwaysManagers/AlwaysUI, dus in het menu én in de run.
## Loopt op Time.deltaTime en WaitForSeconds, en Unity's timeScale blijft altijd 1 (MyTime.Pause zet alleen `paused`):
## de melding loopt dus ook door in een pauze (pauzemenu, level-up, kist). De code is [B] (MyTime.c Pause; nergens in
## re/code wordt timeScale gezet), het gevolg is [A] (docs/6 §4.3, niet in het draaiende spel gemeten). Daarom
## PROCESS_MODE_ALWAYS.
## Geluid: RandomSfx AchievementPopup, AudioSource-volume 0,3 x (1 +- randomVolume 0,1), toonhoogte 1,0 [B].
##
## Opbouw uit de scene van het origineel [B] (level1/level2/level4 gelijk; RectTransforms gelezen uit level1,
## componenten in data/_components): data/ui/spel_prestatie_melding.json (canvas 1920 x 1080, y omlaag).
## HET BESTAND OPNIEUW MAKEN (game/data staat niet in git): vanuit de repo-map
##   venv/Scripts/python.exe -I scripts/mb_ui_prestatie_melding.py
## (zie de kop van dat script voor de bronnen en de optie --vast). De Switch-export neemt het JSON onder res://data vanzelf mee.
##   AlwaysUI/Canvas (Overlay, sortingOrder 1, CanvasScaler 1920 x 1080 match 0,5) / AchievementPopup (vult het canvas) /
##   Popup = `content`: ankers en pivot (0,1), plek (0,0), 400 x 130 = linkerbovenhoek van het scherm; Image Border2
##   (bijna doorzichtig) + Mask; Background 0,094 grijs; UnlockContainer (2) (links, 15 px, 100 x 100: Border2, lichtblauw
##   0,64/0,73/0,76 + background_Gray 60 %, Shadow, Icon met 5 px rand, BorderOnly x3); Texts (135 px, 250 x 100,
##   VerticalLayoutGroup spacing 12 MiddleLeft): T_Title alagard 22 #F7FF00, T_Desc alagard 18 #E7E7E7, spacing 5, lijn -3,
##   TextSizer max breedte 237,8; Border (BorderOnly x1,2, vol) over alles.
## Het schuiven: anchoredPosition = up x contentHeight x (1 - ease), contentHeight = Popup.sizeDelta.y = 130 (Start) [B]:
## het vak komt van boven buiten het scherm naar beneden, zonder masker-rand.
## Bekend verschil: het origineel bouwt eis en naam van een challenge in code (ChallengeData.c, scheidingstekens [O]);
## quick_quests.gd doet dat nog niet (vervolg bij het Quests-scherm). [A] De Mask-vorm (afgeronde Border2) is hier een
## rechthoekige clip.

const QUICK_QUESTS := preload("res://scripts/ui/quick_quests.gd")
const K := preload("res://scripts/ui/ui_kit.gd")
const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const MOVE_TIME := 0.75                    # ctor [B]
const STAY_TIME := 4.0                     # ctor [B]
const SOUND := "AudioClip:AchievementPopup@sharedassets1.assets#2137"
const VOLUME := 0.3                        # AudioSource.m_Volume [B]
const RANDOM_VOLUME := 0.1                 # RandomSfx.randomVolume [B]
const DUMP := "spel_prestatie_melding"
const CANVAS := "Canvas"
const P := "AchievementPopup/Popup"
const HEIGHT := 130.0                      # contentHeight = Popup.sizeDelta.y [B]
const TEXT_MAX_W := 237.8                  # TextSizer.MaxSize.x [B]
const TEXT_GAP := 12.0                     # VerticalLayoutGroup.spacing [B]
const TEXT_MID_Y := 65.0                   # Texts: MiddleLeft in een vak van 100 px dat 15 px onder de bovenkant begint [B]
const TEXTS_TOP := 15.0
const TITLE_SIZE := 22.0                   # T_Title.fontSize [B]
const DESC_SIZE := 18.0                    # T_Desc.fontSize [B]

var queue: Array[String] = []
var is_animating := false
var _root: Control = null
var _content: Control = null               # Popup (RectTransform `content`), schuift
var _icon: TextureRect = null
var _title: Label = null                   # T_Title
var _desc: Label = null                    # T_Desc
var _title_node: Control = null
var _desc_node: Control = null
var _phase := 0                            # 0 in, 1 blijven, 2 uit
var _t := 0.0


func _ready() -> void:
	layer = 120
	process_mode = Node.PROCESS_MODE_ALWAYS
	_root = Control.new()
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	if not _build():
		set_process(false)
		return                                  # geen dump: geen melding, het spel loopt gewoon door
	_content.visible = false
	get_viewport().size_changed.connect(_rescale)
	_rescale()
	Events.achievement_unlocked.connect(_on_achievement_unlocked)


## De melding uit de dump bouwen. Ontbreekt het bestand (game/data staat niet in git) of klopt het niet, dan een
## waarschuwing met de opdracht om het te maken en geen melding; geen SCRIPT ERROR. Het pictogram mag ontbreken (_icon null).
func _build() -> bool:
	var made := {}
	if Data.file_exists("res://data/ui/%s.json" % DUMP):
		made = UNITY_UI.build(UNITY_UI.load_dump(DUMP), CANVAS, _root)
	var title_node: Control = made.get(P + "/Texts/T_Title")
	var desc_node: Control = made.get(P + "/Texts/T_Desc")
	var title: Label = UNITY_UI.label_in(title_node) as Label if title_node else null
	var desc: Label = UNITY_UI.label_in(desc_node) as Label if desc_node else null
	if not made.has(P) or title == null or desc == null:
		_root.visible = false                   # een half gebouwde melding mag niet in beeld staan
		push_warning("achievement_popup: geen (bruikbare) dump res://data/ui/%s.json, dus geen prestatiemelding. Maak het bestand vanuit de repo-map: venv/Scripts/python.exe -I scripts/mb_ui_prestatie_melding.py" % DUMP)
		return false
	_content = made[P]
	_icon = UNITY_UI.texture_in(made.get(P + "/UnlockContainer (2)/Icon"))
	_title_node = title_node
	_desc_node = desc_node
	_title = title
	_desc = desc
	return true


## Het canvas van het origineel: 1920 x 1080, CanvasScaler match 0,5 (K.scale_layer).
func _rescale() -> void:
	_root.size = K.scale_layer(self, get_viewport())


## OnAchievementUnlocked: in de wachtrij; loopt er nog niets, dan beginnen [B].
func _on_achievement_unlocked(name: String) -> void:
	if _content == null:
		return                                  # er is geen melding gebouwd (zie _build)
	queue.append(name)
	if not is_animating:
		is_animating = true
		_content.visible = true
		_next()


## Wachtrij leeg en weg (voor testen).
func clear() -> void:
	queue.clear()
	is_animating = false
	if _content:
		_content.visible = false


## Volgende uit de wachtrij: pictogram (GetIcon), naam (GetDisplayName), eis (GetUnlockRequirement), geluid [B].
func _next() -> void:
	if queue.is_empty():
		is_animating = false
		_content.visible = false
		return
	var a := Progress.achievement_data(queue.pop_front())
	if _icon:
		_icon.texture = QUICK_QUESTS.icon(a)
	UNITY_UI.set_text(_title, K.strip_tags(QUICK_QUESTS.display_name(a)), 0, TITLE_SIZE)
	UNITY_UI.set_text(_desc, K.strip_tags(QUICK_QUESTS.description(a)), 0, DESC_SIZE)
	_layout_texts()
	SFX.play_ref(SOUND, linear_to_db(VOLUME * randf_range(1.0 - RANDOM_VOLUME, 1.0 + RANDOM_VOLUME)))
	_phase = 0
	_t = 0.0
	_place(0.0)


## TextSizer (ResizeTextObject, MaxSize 237,8 x oneindig) en de VerticalLayoutGroup (spacing 12, MiddleLeft): de titel
## op zijn eigen breedte (hooguit 237,8), de eis op 237,8 breed met zoveel regels als nodig, samen midden in het vak [B].
## De hoogte komt uit Label.get_minimum_size(); get_combined_minimum_size() is gecachet tot het einde van het beeld en
## geeft dan de hoogte van de vorige melding [A].
func _layout_texts() -> void:
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART      # TMP: wrap Normal [B] (m_TextWrappingMode 1)
	_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var tf := _title.get_theme_font("font")
	var tw := minf(tf.get_string_size(_title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, _title.get_theme_font_size("font_size")).x, TEXT_MAX_W)
	_title_node.size = Vector2(tw, 0.0)
	_title.size = Vector2(tw, 0.0)
	var th := _title.get_minimum_size().y
	_title_node.size = Vector2(tw, th)
	_desc_node.size = Vector2(TEXT_MAX_W, 0.0)
	_desc.size = Vector2(TEXT_MAX_W, 0.0)
	var dh := _desc.get_minimum_size().y
	_desc_node.size = Vector2(TEXT_MAX_W, dh)
	var top := TEXT_MID_Y - (th + TEXT_GAP + dh) / 2.0 - TEXTS_TOP
	_title_node.position = Vector2(0.0, top)
	_desc_node.position = Vector2(0.0, top + th + TEXT_GAP)


func _process(delta: float) -> void:
	if not is_animating:
		return
	_t += delta
	match _phase:
		0:
			_place(clampf(_t / MOVE_TIME, 0.0, 1.0))
			if _t >= MOVE_TIME:
				_phase = 1
				_t = 0.0
		1:
			if _t >= STAY_TIME:
				_phase = 2
				_t = 0.0
		2:
			_place(1.0 - clampf(_t / MOVE_TIME, 0.0, 1.0))
			if _t >= MOVE_TIME:
				_next()


## shown 0 = boven het scherm (onderkant op de rand), 1 = in beeld; InOutQuad zoals de coroutine [B].
func _place(shown: float) -> void:
	_content.position.y = -HEIGHT * (1.0 - _in_out_quad(shown))


static func _in_out_quad(t: float) -> float:
	return 2.0 * t * t if t < 0.5 else 1.0 - pow(-2.0 * t + 2.0, 2.0) / 2.0
