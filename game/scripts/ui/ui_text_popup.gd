extends Control
## De rode tekst-popup van het menu (AlwaysUi.UiTextPopup, C/_global/UiTextPopup.c) [B]: "Not enough silver", "Max
## Level", "Can't refund", "Character not unlocked yet". SetText(tekst, plek van de knop, kleur, schaal):
##  - zwart vlak (RawImage #000000, ContentSizeFitter + HorizontalLayoutGroup zonder marge) zo groot als de tekst,
##    met de tekst erin: Pixter Granular SDF 28, midden (data/ui/tekst_popup.json, UiDump) [M]/[B];
##  - begint op schaal 0 en groeit met Lerp(schaal, doel, dt x 30) [B]; alfa omhoog met dt / (0,5 x 0,5) [B];
##  - stijgt met upSpeed 70, dat elke beeld Lerp(.., 0, dt x 2,5) afneemt [B]; na 1,0 s vervagen in 0,5 s [B];
##  - geluid: RandomSfx UiTextPopup = Error2, toonhoogte 0,7-0,8 [B] (sfx.gd: play_lin).

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const DUMP := "tekst_popup"
const START_FADE := 1.0          # startFadeTime [B]
const FADE_TIME := 0.5           # fadeTime [B]
const SCALE_SPEED := 30.0        # scaleSpeed [B]
const UP_SPEED := 70.0           # upSpeed bij SetText [B]
const UP_DECAY := 2.5            # upSpeed = Lerp(upSpeed, 0, dt x 2,5) [B]

var _box: ColorRect
var _label: Control
var _tdict: Dictionary = {}
var _t := 0.0
var _up := 0.0
var _desired := 1.0
var _fading := false
var _fade_t := 0.0
var _alpha := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_level = false
	visible = false
	var dump := UNITY_UI.load_dump(DUMP)
	for cv in dump.get("canvases", []):
		for n in cv.get("nodes", []):
			if n.path == "UiTextPopup/Text (TMP)":
				_tdict = (n.get("text", {}) as Dictionary).duplicate()
	if _tdict.is_empty():
		_tdict = {"font": "Pixter Granular SDF", "size": 28, "align": 514, "color": [1, 1, 1, 1]}
	_box = ColorRect.new()
	_box.color = Color.BLACK
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_box)


## SetText: tekst boven de knop `at` (zijn midden), in kleur `col` (rood (1, 0, 0) bij de knoppen) [B].
func show_text(txt: String, at: Control, col := Color(1, 0, 0, 1), scale_to := 1.0) -> void:
	if _label and is_instance_valid(_label):
		_label.queue_free()
	var t := _tdict.duplicate()
	t["t"] = txt
	t["color"] = [col.r, col.g, col.b, col.a]
	t["wrap"] = 0
	var f := UNITY_UI.font(str(t.get("font", "")))
	var sz := float(t.get("size", 28))
	var w := f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, int(sz)).x
	var h := sz * (float(t.get("fasc", 65.352)) - float(t.get("fdesc", -18.648))) / float(t.get("fpt", 84))
	var box_size := Vector2(ceilf(w), ceilf(h))
	_box.size = box_size
	_label = UNITY_UI._text(t, box_size)     # vult _box (ankers rondom)
	_box.add_child(_label)
	size = box_size
	pivot_offset = box_size * 0.5
	var p := Vector2.ZERO
	if at and is_instance_valid(at):
		var r := at.get_global_rect()
		p = get_parent_control().get_global_transform().affine_inverse() * r.get_center() if get_parent_control() else r.get_center()
	position = p - box_size * 0.5
	scale = Vector2.ZERO
	_desired = scale_to
	_up = UP_SPEED
	_alpha = 0.0
	_t = 0.0
	_fading = false
	_fade_t = 0.0
	modulate.a = 0.0
	visible = true
	SFX.play_lin("Error2", 0.45, randf_range(0.7, 0.8))


func _process(delta: float) -> void:
	if not visible:
		return
	_t += delta
	if not _fading:
		_alpha = minf(_alpha + delta / (FADE_TIME * 0.5), 1.0)
		if _t >= START_FADE:
			_fading = true
	else:
		_fade_t += delta / FADE_TIME
		_alpha = 1.0 - _fade_t
		if _fade_t >= 1.0:
			visible = false
			return
	modulate.a = clampf(_alpha, 0.0, 1.0)
	position.y -= delta * _up
	_up = lerpf(_up, 0.0, clampf(delta * UP_DECAY, 0.0, 1.0))
	var s := lerpf(scale.x, _desired, clampf(delta * SCALE_SPEED, 0.0, 1.0))
	scale = Vector2(s, s)
