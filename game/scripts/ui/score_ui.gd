extends Control
## ScoreUi (Assets.Scripts.UI.HUD.ScoreUi + ScoreUiPrefab) [B]: de meldingen rechts van het midden ("Speed  gotta go fast")
## bij power-ups (Pickup.ApplyPickup, niet bij Health), potten, shrines en tomes. Plek en tekststijl uit de dump
## spel_powerups (MbMeter uidump in beeld_powerups, 91 beelden na het oppakken van Haste).
## - AddScore zet een melding in de rij. Is de rij vrij, dan komt hij het volgende beeld; daarna elke 0,5 s (MyTime.time)
##   de volgende [B ScoreUi.Update]. Met useSfx: Player_Score (SfxPositive) of Error3 (SfxNegative), RandomSfx met
##   toonhoogte 0,95-1,05 en volume ± 10 % (AudioSource 0,5 en 0,55) [B data/_components/RandomSfx].
## - ScoreUiPrefab.SetScore [B]: kop op schaal 0,2 en desiredScale 2; elk beeld desiredScale -= dt x bounceSpeed 3,5 zolang
##   > 1 (eindigt op 0,95 bij 60 fps; de dump geeft 0,95), schaal = lerp(schaal, desiredScale, clamp01(dt x 16)). Na 0,25 s
##   (ShowDesc) schuift de beschrijving van één eigen hoogte lager (onder het masker) naar 0 (zelfde lerp). Na 1,5 s
##   (StartFade) vervagen kop en beschrijving in 1,0 s, daarna gaat het exemplaar uit (DisableObject).
## - Opmaak [B]: HorizontalLayoutGroup met 20 tussenruimte: kop (breedte = tekstbreedte, hoogte 35), dan het masker van 670 met
##   de beschrijving. De lijst is een VerticalLayoutGroup (onderaan uitgelijnd, geen tussenruimte); een vrij exemplaar
##   wordt hergebruikt, anders komt er een nieuw onderaan. Met twee tegelijk schuift het oudere omhoog [A] (LowerLeft,
##   niet gemeten met twee tegelijk).

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const DUMP := "spel_powerups"
const CANVAS := "GameUI"
const P_LIST := "GameUI/HUD/ScoreUi/List"
const P_PREFAB := "GameUI/HUD/ScoreUi/List/ScoreTextPrefab(Clone)"
const START_FADE_TIME := 1.5       # ScoreUiPrefab ctor [B]
const FADE_TIME := 1.0
const BOUNCE_SPEED := 3.5          # ScoreTextPrefab (data) [B]
const SCALE_SPEED := 16.0
const SHOW_DESC_AT := 0.25         # Invoke("ShowDesc", 0,25) [B]
const QUEUE_INTERVAL := 0.5        # readyTime = MyTime.time + 0,5 [B]
const SPACING := 20.0              # HorizontalLayoutGroup.m_Spacing [B]
const ENTRY_H := 35.0

var _queue: Array = []             # [{desc, header, positive, sfx, size}]
var _ready_time := 0.0
var _entries: Array = []           # Entry, in volgorde van de lijst (sibling-volgorde)
var _list_pos := Vector2(1213, 338)
var _score_td: Dictionary = {}
var _desc_td: Dictionary = {}
var _mask_w := 670.0


class Entry:
	extends Control
	var score: Control             # T_Score (schaal om het midden)
	var score_lab: Control
	var mask: Control              # RawImage met Mask
	var desc: Control              # T_Desc
	var desc_lab: Control
	var active := false
	var t := 0.0                   # tijd sinds SetScore
	var desired_scale := 1.0
	var move_desc := false
	var size_mult := 1.0


func _ready() -> void:
	name = "ScoreUi"
	add_to_group("mb_score_ui")
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var dump := UNITY_UI.load_dump(DUMP)
	for cv in dump.get("canvases", []):
		for n in cv.get("nodes", []):
			if n.path == P_LIST:
				_list_pos = Vector2(float(n.x), float(n.y))
			elif n.path == P_PREFAB + "/T_Score":
				_score_td = n.text
			elif n.path == P_PREFAB + "/RawImage/T_Desc":
				_desc_td = n.text
			elif n.path == P_PREFAB + "/RawImage":
				_mask_w = float(n.w)


## ScoreUi.AddScore(description, header, isPositive, useSfx, sizeMultiplier) [B].
static func add_score(description: String, header: String, is_positive := true, use_sfx := true, size_multiplier := 1.0) -> void:
	var ml := Engine.get_main_loop() as SceneTree
	if ml == null:
		return
	var n := ml.get_first_node_in_group("mb_score_ui")
	if n:
		n.add(description, header, is_positive, use_sfx, size_multiplier)


func add(description: String, header: String, is_positive := true, use_sfx := true, size_multiplier := 1.0) -> void:
	_queue.append({"desc": description, "header": header, "positive": is_positive, "sfx": use_sfx, "size": size_multiplier})
	if _ready_time <= MyTime.time:
		_ready_time = MyTime.time + get_process_delta_time()


func _process(delta: float) -> void:
	if _ready_time <= MyTime.time and not _queue.is_empty():
		_ready_time = MyTime.time + QUEUE_INTERVAL
		var s: Dictionary = _queue.pop_front()
		if s.sfx:
			if s.positive:
				SFX.play_lin("Player_Score", 0.5 * (1.0 + randf_range(-0.1, 0.1)), 1.0, 0.05, 0.0)
			else:
				SFX.play_lin("Error3", 0.55 * (1.0 + randf_range(-0.1, 0.1)), 1.0, 0.05, 0.0)
		var e: Entry = null
		for x in _entries:
			if not x.active:
				e = x
				break
		if e == null:
			e = _make_entry()
		_set_score(e, str(s.desc), str(s.header), float(s.size))
	var y := 0.0
	var count := 0
	for e in _entries:
		if e.active:
			count += 1
	# VerticalLayoutGroup LowerLeft: het blok staat met de onderkant vast; het laatste exemplaar onderaan [A]
	var top := _list_pos.y - (count - 1) * ENTRY_H
	for e in _entries:
		if not e.active:
			continue
		e.position = Vector2(_list_pos.x, top + y)
		y += ENTRY_H * e.size_mult
		_update_entry(e, delta)


func _make_entry() -> Entry:
	var e := Entry.new()
	e.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(e)
	# kop: TMP zonder de schaal uit de dump (0,95 = de eindschaal van de animatie)
	var std := _score_td.duplicate()
	e.score = Control.new()
	e.score.mouse_filter = Control.MOUSE_FILTER_IGNORE
	e.add_child(e.score)
	e.score_lab = UNITY_UI._text(std, Vector2(100, ENTRY_H))
	e.score.add_child(e.score_lab)
	e.mask = Control.new()
	e.mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	e.mask.clip_contents = true
	e.mask.size = Vector2(_mask_w, ENTRY_H)
	e.add_child(e.mask)
	e.desc = Control.new()
	e.desc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	e.desc.size = Vector2(_mask_w, ENTRY_H)
	e.mask.add_child(e.desc)
	e.desc_lab = UNITY_UI._text(_desc_td.duplicate(), Vector2(_mask_w, ENTRY_H))
	e.desc.add_child(e.desc_lab)
	_entries.append(e)
	return e


## ScoreUiPrefab.SetScore [B].
func _set_score(e: Entry, description: String, header: String, size_multiplier: float) -> void:
	e.active = true
	e.visible = true
	e.size_mult = size_multiplier
	e.scale = Vector2.ONE * size_multiplier
	var lab := UNITY_UI.label_in(e.score_lab)
	UNITY_UI.set_text(lab, header, int(_score_td.get("style", 0)), float(_score_td.get("size", 36)))
	var w := _text_width(lab, header)
	e.score.position = Vector2.ZERO
	e.score.size = Vector2(w, ENTRY_H)
	e.score.pivot_offset = e.score.size * 0.5
	e.score.scale = Vector2.ONE * 0.2
	e.score.modulate.a = 1.0
	e.mask.position = Vector2(w + SPACING, 0.0)
	UNITY_UI.set_text(UNITY_UI.label_in(e.desc_lab), description, int(_desc_td.get("style", 0)), float(_desc_td.get("size", 28)))
	e.desc.position = Vector2(0.0, ENTRY_H)       # anchoredPosition = (0, -sizeDelta.y): één hoogte lager
	e.move_desc = false
	e.desired_scale = 2.0
	e.t = 0.0


func _update_entry(e: Entry, dt: float) -> void:
	e.t += dt
	if e.desired_scale > 1.0:
		e.desired_scale -= dt * BOUNCE_SPEED
	var k := clampf(dt * SCALE_SPEED, 0.0, 1.0)
	var sc := lerpf(e.score.scale.x, e.desired_scale, k)
	e.score.scale = Vector2(sc, sc)
	if not e.move_desc and e.t >= SHOW_DESC_AT:
		e.move_desc = true                       # ShowDesc: alfa 1
		e.desc.modulate.a = 1.0
	if e.move_desc:
		e.desc.position = e.desc.position.lerp(Vector2.ZERO, k)
	if e.t >= START_FADE_TIME:
		var a := clampf(1.0 - (e.t - START_FADE_TIME) / FADE_TIME, 0.0, 1.0)
		e.score.modulate.a = a
		e.desc.modulate.a = a
		if e.t >= START_FADE_TIME + FADE_TIME:
			e.active = false                     # DisableObject
			e.visible = false


## Voorkeursbreedte van de kop (TextSizer + HorizontalLayoutGroup: zo breed als zijn tekst), met de font van het label.
func _text_width(lab: Control, txt: String) -> float:
	var f: Font = lab.get_theme_font("font") if lab is Label else lab.get_theme_font("normal_font")
	var fs: int = lab.get_theme_font_size("font_size") if lab is Label else lab.get_theme_font_size("normal_font_size")
	if f == null:
		return 100.0
	return f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
