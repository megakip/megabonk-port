extends Control
## Tier-overwinningsscherm (VictoryScreen / TierVictoryScreen, C/VictoryScreen.c) [B]:
##   achtergrond = tierkleur x 0,15 (bijna ondoorzichtig) met een vignet (#000000CC), geluid Levelup3 (0,55),
##   de tekst "TIER N" + "COMPLETED" (88, hoofdletters, tierkleur) die met een veerkrachtige schaal binnenkomt,
##   na 1,0 s telt het zilver 1,75 s op ("Silver Earned", geluid SilverGains), dan verschijnt CONFIRM. Kristallen: 50 in één
##   keer in de tierkleur (crystal_fountain.gd).
## Wordt getoond na het sterfscherm als de baas van de laatste stage van de tier viel (DeathScreen.tierVictory),
## en bij Events.game_over(true). [O] keuze: bij het eindportaal (tier 3) toont het origineel dit scherm niet; wij wel.

signal confirmed

const K := preload("res://scripts/ui/ui_kit.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const CRYSTAL_FOUNTAIN := preload("res://scripts/ui/crystal_fountain.gd")

# tierkleuren van het victory-scherm (MyColorUtility.cctor) [B]
const TIER_COLORS := [Color("3ebe71"), Color("177fff"), Color("ff8100")]

var _stats: Dictionary = {}
var _confirm: Button
var _silver_lbl: Label
var _main: Label


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


func show_tier(stats: Dictionary, instant: bool = false) -> void:
	_stats = stats
	for c in get_children():
		c.queue_free()
	var tier := clampi(int(_stats.get("tier", Run.tier)), 0, 2)
	var col: Color = TIER_COLORS[tier]
	var bg := K.rect(Color(col.r * 0.15, col.g * 0.15, col.b * 0.15, 0.99))
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(bg)
	var vig := K.tex_rect(K.tex("Vignette2"), Vector2.ZERO, Color(0, 0, 0, 0.8))
	vig.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vig.stretch_mode = TextureRect.STRETCH_SCALE
	add_child(vig)
	# TierVictoryScreen/Particles_UI/Levelup: 50 kristallen in één keer met Sparkle en Sparks; ShowNewItem zet de
	# startkleur op de tierkleur en speelt ze af [B] VictoryScreen.c, export level2/GameUI.json (crystal_fountain.gd)
	var fx_root := Control.new()
	fx_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	fx_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(fx_root)
	var fountain := CRYSTAL_FOUNTAIN.new()
	fountain.position = Vector2(960, 540)
	fx_root.add_child(fountain)
	fountain.use_unity("GameUI/DeathScreen/TierVictoryScreen/Particles_UI/Levelup/Particles/CrystalBlueFountain")
	fountain.color_override = col
	fountain.restart()
	fountain.emitting = true
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 40)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(v)
	var tier_txt: String = Data.text("Other/TIER_SMART", "Tier {tier}").replace("{tier}", str(tier + 1))
	_main = K.label(tier_txt.to_upper(), 88, col, HORIZONTAL_ALIGNMENT_CENTER, 12)
	v.add_child(_main)
	v.add_child(K.label(Data.text("Game_RoundOver/VICTORY_COMPLETED", "Completed").to_upper(), 44, col, HORIZONTAL_ALIGNMENT_CENTER, 8))
	var silver := int(_stats.get("silver", 0))
	var srow := HBoxContainer.new()
	srow.alignment = BoxContainer.ALIGNMENT_CENTER
	srow.add_theme_constant_override("separation", 10)
	srow.add_child(K.tex_rect(K.tex("Silver"), Vector2(52, 52)))
	_silver_lbl = K.label("0", 52, Color.WHITE, HORIZONTAL_ALIGNMENT_LEFT, 7)
	srow.add_child(_silver_lbl)
	srow.add_child(K.label(Data.text("Game_RoundOver/VICTORY_SILVER", "Silver Earned"), 31, Color.WHITE, HORIZONTAL_ALIGNMENT_LEFT, 5))
	v.add_child(srow)
	_confirm = K.button(Data.text("Main Menu/MENU_BUTTON__CONFIRM_CONTINUE", "Confirm").to_upper(), K.C_BTN_REFRESH, 32, Vector2(420, 80))
	_confirm.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_confirm.pressed.connect(func() -> void:
		SFX.ui_click()
		confirmed.emit())
	_confirm.visible = false
	v.add_child(_confirm)
	visible = true
	SFX.play_lin("Levelup3", 0.55)
	if instant:
		_silver_lbl.text = str(silver)
		_confirm.visible = true
		return
	# pop-in met veerkracht en 720 graden draai (OutElastic) [B]
	v.pivot_offset = v.size * 0.5
	_main.pivot_offset = _main.size * 0.5
	_main.scale = Vector2.ZERO
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(_main, "scale", Vector2.ONE, 0.9).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
	tw.tween_interval(0.1)
	# zilver telt 1,75 s op
	tw.tween_method(func(t: float) -> void: _silver_lbl.text = str(int(round(silver * t))), 0.0, 1.0, 1.75)
	tw.tween_callback(func() -> void:
		SFX.play_lin("SilverGainsFinish", 0.7)
		_confirm.visible = true
		_confirm.grab_focus())
	_silver_ticks()


func _silver_ticks() -> void:
	# SilverGains: tikgeluid tijdens het optellen, toonhoogte 1 -> 1,25 [B]
	for i in 8:
		await get_tree().create_timer(0.22, true).timeout
		if not visible:
			return
		SFX.play_lin("SilverGains", 0.3 + 0.2 * i / 8.0, 1.0 + 0.25 * i / 8.0)
