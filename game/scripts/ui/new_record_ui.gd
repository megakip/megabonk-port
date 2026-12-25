extends Control
## "NEW RECORD" na de dood of de eindoverwinning (DeathScreen/NewRecordUi, C/_global/NewRecordUI.c) [B], gebouwd uit de
## dump data/ui/spel_nieuw_record.json (re/meter scenario beeld_newrecord: het venster aangezet na "you ded", 4 s later) [M].
## Wanneer: DeathScreen.ShowStats / HideVictoryScreen tonen hem als hasNewRecord (ranglijst gaf "score changed"), na
## "you ded" (en na Tier Victory) en vóór de statistieken; Confirm -> ShowStats [B]. Zonder Steam: local_leaderboard.gd [A].
##  - NewRecordUI.Start: achtergrond (#004F71, alfa 0,988) CrossFadeAlpha 0 -> 0,99 in 0,6 s; Confirm (ButtonNew2)
##    CrossFadeAndScaleIn 1,0 s InOutCirc; ShowNewItem: Sfx Levelup3 (0,55), kristallen (50 in één keer, met Sparkle en
##    Sparks) en LevelupAmbience (0,35, lus, playOnAwake) [B];
##  - teksten (Game_RoundOver): T_Header RECORD_NEW; T_Description "<size=115%><sprite name=skull></size> " + RECORD_NEW
##    (de code geeft het aantal kills mee, maar RECORD_NEW heeft geen {kills}: in het spel staat er "NEW RECORD", ook in
##    megakips video) [B]/[M]; T_Ranking RECORD_RANKING ({rank}, N0) + "<size=75%>\n" + RECORD_PERCENTILE ({percentile}, F1);
##  - animatie, T += dt x 0,8: kaart (KillsContainer/Item met T_Description) schaal OutElastic(0,85 T), draaiing
##    (OutElastic(0,5 T) - 1) x 10 graden; kop schaal OutPower(s; 20) en draaiing (OutElastic(s) - 1) x 5 met
##    s = (T - 0,1) x 0,5; ranglijn schaal OutPower(T - 0,5; 10) [B]. Richting van de draaiing gemeten: nr_010 -1,2
##    graden, nr_030 +0,8 (formule -1,05 en +1,25) [M];
##  - Window.openDelay 0,5: dan krijgt Confirm de focus [B].

signal confirmed

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const META := preload("res://scripts/ui/meta_ui.gd")
const CRYSTAL_FOUNTAIN := preload("res://scripts/ui/crystal_fountain.gd")
const DUMP := "spel_nieuw_record"
const ROOT := "GameUI/DeathScreen/NewRecordUi"
const FX_NODE := "GameUI/DeathScreen/NewRecordUi/Particles_UI/Levelup/Particles/CrystalBlueFountain"
const FADE_IN := 0.6                 # fadeInTime [B]
const ALPHA := 0.99                  # desiredAlpha [B]
const SPEED := 0.8                   # animatorSpeed [B]
const OPEN_DELAY := 0.5              # Window.openDelay [B]
const BUTTON_IN := 1.0               # buttonAnimation.CrossFadeAndScaleIn(1.0, InOutCirc) [B]

var _made: Dictionary = {}
var _bg: ColorRect
var _bg_color := Color.WHITE
var _real := 0.0
var _focused := false
var _fountain: CRYSTAL_FOUNTAIN
var _ambience: AudioStreamPlayer
var _confirm: Control


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var dump := UNITY_UI.load_dump(DUMP)
	_made = UNITY_UI.build(dump, "GameUI", self, func(p: String) -> bool:
		if p == ROOT or p.begins_with(ROOT + "/"):
			return p.begins_with(ROOT + "/Particles_UI") or p.begins_with(ROOT + "/Sfx")
		return not ROOT.begins_with(p + "/"))
	for k in _made:
		(_made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	var win: Control = _made.get(ROOT)
	if win and win.get_child_count() > 0 and win.get_child(0) is ColorRect:
		_bg = win.get_child(0)
		_bg_color = _bg.color
	# Particles_UI staat tussen Vignette en Content [B]: de kristallen over de achtergrond, onder de teksten
	var fx_root := Control.new()
	fx_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	fx_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var content: Control = _made.get(ROOT + "/Content")
	if win:
		win.add_child(fx_root)
		if content:
			win.move_child(fx_root, content.get_index())
	_fountain = CRYSTAL_FOUNTAIN.new()
	_fountain.position = Vector2(960, 540)          # Particles_UI/Levelup op (960, 540) [M] dump
	fx_root.add_child(_fountain)
	_fountain.use_unity(FX_NODE)
	_confirm = _made.get(ROOT + "/Content/ButtonNew2")
	if _confirm:
		_confirm.mouse_filter = Control.MOUSE_FILTER_STOP
		var img: CanvasItem = null
		for ch in _confirm.get_children():
			if ch.get_child_count() > 0 and ch.get_child(0) is NinePatchRect:
				img = ch.get_child(0)
		# MyButtonNormal: kleur 0,4627, hover 0,34 en tekst x 1,05 (de dump heeft de knop onder de muis) [B]
		var lab := UNITY_UI.label_in(_confirm)
		var lh: Control = lab.get_parent() as Control if lab else null
		var hover := func(on: bool) -> void:
			if img:
				var g := 0.34 if on else 0.4627
				img.self_modulate = Color(g / 0.37, g / 0.37, g / 0.37, 1)   # de dump tekent hem al op 0,37
			if lh and lh != _confirm:
				lh.pivot_offset = lh.size * 0.5
				lh.scale = Vector2.ONE * (1.05 if on else 1.0)
		UNITY_UI.hook_button(_confirm, _on_confirm)
		_confirm.focus_entered.connect(func() -> void: hover.call(true))
		_confirm.focus_exited.connect(func() -> void: hover.call(false))
		_confirm.mouse_entered.connect(func() -> void: hover.call(true))
		_confirm.mouse_exited.connect(func() -> void: hover.call(_confirm.has_focus()))
		hover.call(false)
	for p in [ROOT + "/Content/T_Header", ROOT + "/Content/T_Ranking", ROOT + "/Content/KillsContainer/Item", ROOT + "/Content/ButtonNew2"]:
		var c: Control = _made.get(p)
		if c:
			c.rotation = 0.0
			c.pivot_offset = c.size * 0.5


## ShowNewItem met de rang van de ranglijst (rank) en het aantal op die lijst (total).
func show_record(rank: int, total: int) -> void:
	var rec: String = Data.text("Game_RoundOver/RECORD_NEW", "NEW RECORD")
	_set_text(ROOT + "/Content/T_Header", rec, 16, 52.0)
	_set_text(ROOT + "/Content/KillsContainer/Item/T_Description", "<size=115%><sprite name=skull></size> " + rec, 16, 88.47)
	var pct := float(rank) / float(maxi(total, 1)) * 100.0
	var rank_txt: String = Data.text("Game_RoundOver/RECORD_RANKING", "#{rank} Worldwide").replace("{rank}", META.n0(rank))
	var pct_txt: String = Data.text("Game_RoundOver/RECORD_PERCENTILE", "Top {percentile}% of players").replace("{percentile}", "%.1f" % pct)
	_set_text(ROOT + "/Content/T_Ranking", rank_txt + "<size=75%>" + char(10) + pct_txt, 0, 52.0)
	_real = 0.0
	_focused = false
	visible = true
	_apply(0.0)
	SFX.play_lin("Levelup3", 0.55)                   # Sfx (AudioSource 0,55) [B] [M] log_audio beeld_newrecord
	_start_ambience()
	_fountain.restart()
	_fountain.emitting = true


func _set_text(path: String, txt: String, style: int, size: float) -> void:
	var lab := UNITY_UI.label_in(_made.get(path))
	if lab:
		UNITY_UI.set_text(lab, txt, style, size)


func _on_confirm() -> void:
	if not visible:
		return
	SFX.ui_click()
	close()
	confirmed.emit()


func close() -> void:
	visible = false
	_fountain.emitting = false
	if _ambience and _ambience.playing:
		_ambience.stop()


## Particles_UI/Levelup/Particles: LevelupAmbience 0,35, lus, playOnAwake, mixergroep GameSFX [B]
func _start_ambience() -> void:
	if _ambience == null:
		_ambience = AudioStreamPlayer.new()
		var st: AudioStream = SFX.stream(SFX.clip_path("LevelupAmbience"))
		if st and "loop" in st:
			st.set("loop", true)
		_ambience.stream = st
		_ambience.volume_db = linear_to_db(0.35) + SFX.SFX_DB
		_ambience.bus = SFX.bus_for("LevelupAmbience")
		add_child(_ambience)
	if _ambience.stream:
		_ambience.play()
		SFX.log_play(SFX.clip_path("LevelupAmbience"), linear_to_db(0.35), 1.0)


func _process(delta: float) -> void:
	if not visible:
		return
	_real += delta
	_apply(_real * SPEED)
	if not _focused and _real >= OPEN_DELAY and _confirm:
		_focused = true
		_confirm.grab_focus()


func _apply(t: float) -> void:
	var real := t / SPEED
	if _bg:
		_bg.color = Color(_bg_color.r, _bg_color.g, _bg_color.b, _bg_color.a * clampf(real / FADE_IN, 0.0, 1.0) * ALPHA)
	var item: Control = _made.get(ROOT + "/Content/KillsContainer/Item")
	if item:
		var s := out_elastic(clampf(t * 0.85, 0.0, 1.0))
		item.scale = Vector2(s, s)
		item.rotation = deg_to_rad((out_elastic(clampf(t * 0.5, 0.0, 1.0)) - 1.0) * 10.0)
	var head: Control = _made.get(ROOT + "/Content/T_Header")
	if head:
		var tn := clampf((t - 0.1) * 0.5, 0.0, 1.0)
		var s2 := out_power(tn, 20)
		head.scale = Vector2(s2, s2)
		head.rotation = deg_to_rad((out_elastic(tn) - 1.0) * 5.0)
	var rank: Control = _made.get(ROOT + "/Content/T_Ranking")
	if rank:
		var s3 := out_power(clampf(t - 0.5, 0.0, 1.0), 10)
		rank.scale = Vector2(s3, s3)
	if _confirm:
		var b := clampf(real / BUTTON_IN, 0.0, 1.0)
		var sb := in_out_circ(b)
		_confirm.scale = Vector2(sb, sb)
		_confirm.modulate.a = b


## UnityEngine.UIElements.Experimental.Easing [B] (zoals item_purchased_ui.gd).
static func out_elastic(t: float) -> float:
	if t <= 0.0:
		return 0.0
	if t >= 1.0:
		return 1.0
	return pow(2.0, -10.0 * t) * sin((t - 0.075) * TAU / 0.3) + 1.0


static func out_power(t: float, power: int) -> float:
	var sign := 1.0 if power % 2 == 1 else -1.0
	return sign * (pow(t - 1.0, power) + sign)


static func in_out_circ(t: float) -> float:
	if t < 0.5:
		return (1.0 - sqrt(1.0 - pow(2.0 * t, 2.0))) * 0.5
	return (sqrt(1.0 - pow(-2.0 * t + 2.0, 2.0)) + 1.0) * 0.5
