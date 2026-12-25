extends Control
## Tijdstop op het scherm (power-up Time en Za Warudo: status TimeFreeze) [B] G/TimeFreezeUi.c, G/SlowmoPP.c,
## G/LowpassController.c. Plek en kleuren uit de dump spel_powerups (MbMeter uidump time_ui, beeld_powerups).
## - Begin: Vignette (VignettePixelatedShorter, cyaan, a 0,149) en Twirl (Swirl, wit a 0,122, vierkant = grootste
##   schermzijde) gaan aan en komen in 1,0 s op (CrossFadeAlpha, echte tijd); Twirl draait 50 graden/s. Geluid SlowmoStart
##   0,75, SlowmoLoop 0,4 (lus, stil in de pauze). Einde: beide meteen uit, SlowmoEnd 0,8.
## - SlowmoPP: kleurcorrectie en lensvervorming in 1,0 s (OutCirc, MyTime) naar postExposure 0,6, saturation -35,
##   colorFilter (0,5, 1, 1), lens 20; aan het eind in 1 s terug. Hier een schermshader onder de UI (laag 1) [A]: de
##   kleurcorrectie lineair (blootstelling x 2^0,6, filter in lineaire kleur, verzadiging naar de luminantie), de lens
##   met de formule van PostProcessing v2 (LensDistortion, intensiteit > 0).
## - LowpassController: GameSfx, Ambience en Music door een laagdoorlaatfilter 22000 -> 1400 Hz, lerp clamp01(6 dt).
## isTimeFrozen = HasStatusEffect(TimeFreeze) (of timeScale < 1, dat de namaak niet kent).

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const QUALITY := preload("res://scripts/core/quality.gd")
const DUMP := "spel_powerups"
const P_ROOT := "GameUI/TimeFreeze"
const FADE := 1.0
const TWIRL_SPEED := 50.0
const PP_TIME := 1.0
const LP_HIGH := 20000.0          # "22000": praktisch geen filter
const LP_LOW := 1400.0
const LP_BUSES := [&"SFX", &"MbAmbience", &"MbMusic"]

const PP_SHADER := """
shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform float amount = 0.0;
uniform float exposure = 0.6;
uniform float saturation = -35.0;
uniform vec3 filter_lin = vec3(0.214, 1.0, 1.0);
uniform float lens = 20.0;

vec2 distort(vec2 uv, float intensity) {
	if (intensity <= 0.0) {
		return uv;
	}
	float a = 1.6 * max(intensity, 1.0);
	float theta = radians(min(160.0, a));
	float sigma = 2.0 * tan(theta * 0.5);
	vec2 ruv = uv - 0.5;
	float ru = max(length(ruv), 1e-5);
	float r2 = tan(ru * theta) / (ru * sigma);
	return uv + ruv * (r2 - 1.0);
}

void fragment() {
	vec2 uv = distort(SCREEN_UV, lens * amount);
	vec3 c = textureLod(screen_tex, uv, 0.0).rgb;
	c *= exp2(exposure * amount);
	c *= mix(vec3(1.0), filter_lin, amount);
	float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
	c = mix(vec3(l), c, 1.0 + saturation * 0.01 * amount);
	COLOR = vec4(c, 1.0);
}
"""

var _vignette: Control
var _twirl: Control
var _frozen := false
var _fade_t := 0.0
var _pp_layer: CanvasLayer
var _pp_rect: ColorRect
var _pp_mat: ShaderMaterial
var _pp := 0.0                    # 0..1 (OutCirc-voortgang)
var _pp_t := 0.0                  # tijd in de huidige overgang
var _pp_from := 0.0
var _loop: AudioStreamPlayer
var _filters: Array = []          # [bus-index, AudioEffectLowPassFilter]
var _cutoff := LP_HIGH
var _idle := true                 # geen tijdstop en alles uitgefaded (schermshader 0, filter open): _process doet dan niets
var _idle_n := 0                  # U-beeld: telt de beelden in _idle (LOW_END)


func _ready() -> void:
	name = "TimeFreeze"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var dump := UNITY_UI.load_dump(DUMP)
	var made := UNITY_UI.build(dump, "GameUI", self, func(path: String) -> bool:
		return not (path == "GameUI" or path == P_ROOT or path == P_ROOT + "/Vignette" or path == P_ROOT + "/Twirl"))
	_vignette = made.get(P_ROOT + "/Vignette")
	_twirl = made.get(P_ROOT + "/Twirl")
	if _twirl:
		# de dump geeft het omhullende vak van het gedraaide vierkant: zijde = grootste schermzijde (1920)
		var c := _twirl.position + _twirl.size * 0.5
		_twirl.size = Vector2(1920, 1920)
		_twirl.position = c - _twirl.size * 0.5
		_twirl.pivot_offset = _twirl.size * 0.5
		for ch in _twirl.get_children():
			if ch is Control:
				(ch as Control).set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for c in [_vignette, _twirl]:
		if c:
			c.visible = false
	# SlowmoPP: schermshader onder alle UI
	_pp_layer = CanvasLayer.new()
	_pp_layer.layer = 1
	add_child(_pp_layer)
	_pp_rect = ColorRect.new()
	_pp_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pp_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	var sh := Shader.new()
	sh.code = PP_SHADER
	_pp_mat = ShaderMaterial.new()
	_pp_mat.shader = sh
	_pp_rect.material = _pp_mat
	_pp_rect.visible = false
	_pp_layer.add_child(_pp_rect)
	_loop = AudioStreamPlayer.new()
	var path := SFX.clip_path("SlowmoLoop")
	var st := SFX.stream(path) if path != "" else null
	if st:
		st = st.duplicate()
		if "loop" in st:
			st.set("loop", true)
		_loop.stream = st
		_loop.bus = SFX.bus_for("SlowmoLoop")
		_loop.volume_db = linear_to_db(0.4) + SFX.SFX_DB
	add_child(_loop)
	_make_filters()


func _exit_tree() -> void:
	for f in _filters:
		var idx: int = f[0]
		if idx < AudioServer.bus_count:
			for k in AudioServer.get_bus_effect_count(idx):
				if AudioServer.get_bus_effect(idx, k) == f[1]:
					AudioServer.remove_bus_effect(idx, k)
					break
	_filters.clear()


func _make_filters() -> void:
	for b in LP_BUSES:
		var idx := AudioServer.get_bus_index(b)
		if idx < 0:
			continue
		var lp := AudioEffectLowPassFilter.new()
		lp.cutoff_hz = LP_HIGH
		AudioServer.add_bus_effect(idx, lp)
		AudioServer.set_bus_effect_enabled(idx, AudioServer.get_bus_effect_count(idx) - 1, false)
		_filters.append([idx, lp])


func _is_frozen() -> bool:
	var p: Node = Run.stage.player if Run.stage else null
	if p:
		var h: Variant = p.get("health")
		if h is Object and h.has_method("has_status") and h.has_status("TimeFreeze"):
			return true
	var em: Node = Run.stage.enemies if Run.stage else null
	return em != null and em.has_method("is_time_frozen") and bool(em.is_time_frozen())


func _process(delta: float) -> void:
	# LOW_END (U-beeld 24-10) [A]: zolang er niets aan de hand is (_idle) en een beeld lang duurt (>= 30 ms), de tijdstop hoogstens
	# om het 2e beeld nakijken (het begin van een tijdstop komt dan ~1 beeld later). Pc en korte beelden: elk beeld.
	if _idle and delta > 0.03 and QUALITY.low_end():
		_idle_n += 1
		if _idle_n % 2 == 1:
			return
	var f := _is_frozen()
	if _idle and not f:
		# stil: geen tijdstop, schermshader op 0, laagdoorlaatfilter open en uit; alleen de lus-klank volgt de pauze
		if _loop.stream_paused != MyTime.paused:
			_loop.stream_paused = MyTime.paused
		return
	_idle = false
	if f != _frozen:
		_frozen = f
		_pp_from = _pp
		_pp_t = 0.0
		if f:
			_fade_t = 0.0
			for c in [_vignette, _twirl]:
				if c:
					c.visible = true
					c.modulate.a = 0.0
			SFX.play_lin("SlowmoStart", 0.75, 1.0, 0.0, 0.0)
			if _loop.stream:
				_loop.play()
				SFX.log_play(SFX.clip_path("SlowmoLoop"), linear_to_db(0.4), 1.0)     # meter-log (log_audio), zoals AudioLog.cs
		else:
			for c in [_vignette, _twirl]:
				if c:
					c.visible = false
			_loop.stop()
			SFX.play_lin("SlowmoEnd", 0.8, 1.0, 0.0, 0.0)
	if _frozen:
		_fade_t += delta
		var a := clampf(_fade_t / FADE, 0.0, 1.0)
		if _vignette:
			_vignette.modulate.a = a
		if _twirl:
			_twirl.modulate.a = a
			_twirl.rotation_degrees -= TWIRL_SPEED * delta      # Unity tegen de klok in
	_loop.stream_paused = MyTime.paused
	# SlowmoPP (MyTime.deltaTime)
	if not MyTime.paused:
		_pp_t += MyTime.delta
	var x := clampf(_pp_t / PP_TIME, 0.0, 1.0)
	var e := sqrt(1.0 - pow(x - 1.0, 2.0))                     # OutCirc
	_pp = lerpf(_pp_from, 1.0 if _frozen else 0.0, e)
	_pp_rect.visible = _pp > 0.001
	_pp_mat.set_shader_parameter("amount", _pp)
	# LowpassController
	var want := LP_LOW if _frozen else LP_HIGH
	_cutoff = lerpf(_cutoff, want, clampf(6.0 * delta, 0.0, 1.0))
	for fl in _filters:
		(fl[1] as AudioEffectLowPassFilter).cutoff_hz = _cutoff
		var idx: int = fl[0]
		for k in AudioServer.get_bus_effect_count(idx):
			if AudioServer.get_bus_effect(idx, k) == fl[1]:
				AudioServer.set_bus_effect_enabled(idx, k, _cutoff < LP_HIGH - 50.0)
				break
	# uitgefaded: de schermshader is precies 0 en het filter staat al uit; de laatste 0,01 Hz is niet te horen [A]
	if not _frozen and _pp == 0.0 and _cutoff >= LP_HIGH - 0.01:
		_cutoff = LP_HIGH
		for fl in _filters:
			(fl[1] as AudioEffectLowPassFilter).cutoff_hz = _cutoff
		_idle = true
