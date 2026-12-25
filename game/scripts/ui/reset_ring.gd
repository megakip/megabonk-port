extends Control
## Voortgangsring van het snelle herstarten (ResetRunUi: Text "RESTART", Circle HollowCircleOuter, Progress HollowCircle).
## Verschijnt zolang de reset-toets (R) wordt vastgehouden; ui_root.gd start de run als hij vol is.
## Eigen toevoeging (Switch-melding 1.6) [A]: op de Switch staat achter "RESTART" welke knop je vasthoudt, bv.
## "RESTART (hold Minus)", met dezelfde tekst als de Settings-rij Quick Reset (Settings.quick_reset_hint, alleen op
## zwakke hardware; op de pc blijft het "RESTART" zoals het origineel). Het origineel heeft voor QuickReset geen
## pad-knop [B].

const K := preload("res://scripts/ui/ui_kit.gd")

var _ring: TextureProgressBar
var _box: VBoxContainer
var _text: Label


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_box = VBoxContainer.new()
	_box.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_box.offset_top = -230
	_box.offset_bottom = -90
	_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_box)
	_text = K.label(_label_text(), 22, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 4)
	_box.add_child(_text)
	_ring = TextureProgressBar.new()
	_ring.texture_under = K.tex("HollowCircleOuter")
	_ring.texture_progress = K.tex("HollowCircle")
	_ring.fill_mode = TextureProgressBar.FILL_CLOCKWISE
	_ring.min_value = 0.0
	_ring.max_value = 1.0
	_ring.step = 0.001
	_ring.nine_patch_stretch = true
	_ring.custom_minimum_size = Vector2(96, 96)
	_ring.size_flags_horizontal = Control.SIZE_SHRINK_CENTER     # rond blijven als de tekst breder is dan de ring
	_ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(_ring)
	_box.visible = false


func set_progress(p: float) -> void:
	var on := p > 0.02
	if on and not _box.visible:
		_text.text = _label_text()                 # de knop kan intussen in Settings veranderd zijn
	_box.visible = on
	_ring.value = p


func _label_text() -> String:
	return Data.text("Game_PauseUi/RESTART", "Restart").to_upper() + Settings.quick_reset_hint()
