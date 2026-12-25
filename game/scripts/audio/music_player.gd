extends Node
## Muziekspeler (MusicController in het origineel, C/MusicController.c, doc 5 §19). Speelt een MusicTrack: eerst het
## intro-fragment (als dat er is), daarna het loop-fragment eindeloos. Wisselen van nummer = kruisvloeien.
## Leeft onder de root, dus de muziek loopt door bij scènewissels (menu -> laden -> stage). Er is geen autoload voor;
## de kern is niet aangepast.
##  - Pauze/vensters: de muziek wordt gedempt met een laagdoorlaatfilter van 600 Hz (UpdateDesiredLowpass), het volume
##    blijft gelijk. [B]
##  - Kistvenster: volume x0,2 (ChestWindowUi.A_Open), dicht: x1,0. [B]
##  - Dood: harde stop (PlayerHealth.A_Died -> Stop). [B]

const MUSIC_DB := -9.6           # master 0,69 x muziek 0,48 (CFAudioSettings.cctor) = 0,33 -> -9,6 dB [B]
const FADE_DEFAULT := 1.0        # [O] kruisvloeitijd; het origineel dempt met t = clamp(dt x 3) (~0,3 s tijdconstante)
const LOWPASS_LOW := 600.0       # lowpassLow [B]
const LOWPASS_HIGH := 22000.0
const BUS := &"MbMusic"
const SFX := preload("res://scripts/audio/sfx.gd")

static var _inst: Node = null

var _voices: Array[Dictionary] = []     # {player, loop, fade, out}
var _current_name := ""
var _mult := 1.0                          # volumeMultiplier (kistvenster 0,2)
var _mult_target := 1.0
var _lowpass: AudioEffectLowPassFilter = null
var _lp_tween: Tween = null


static func ensure(tree: SceneTree) -> Node:
	if _inst != null and is_instance_valid(_inst):
		return _inst
	_inst = (load("res://scripts/audio/music_player.gd") as GDScript).new()
	_inst.name = "MusicPlayer"
	tree.root.add_child.call_deferred(_inst)
	return _inst


static func instance() -> Node:
	return _inst if (_inst != null and is_instance_valid(_inst)) else null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_make_bus()


func _make_bus() -> void:
	var idx := AudioServer.get_bus_index(BUS)
	if idx == -1:
		AudioServer.add_bus()
		idx = AudioServer.bus_count - 1
		AudioServer.set_bus_name(idx, BUS)
		AudioServer.set_bus_send(idx, &"Master")
		var lp := AudioEffectLowPassFilter.new()
		lp.cutoff_hz = LOWPASS_HIGH
		AudioServer.add_bus_effect(idx, lp)
	_lowpass = AudioServer.get_bus_effect(idx, 0) as AudioEffectLowPassFilter


## Naam van het nummer dat nu speelt (MusicTrack m_Name), "" als er geen speelt.
func current_name() -> String:
	return _current_name


## Speel een MusicTrack (Dictionary uit Data.so("MusicTrack", ...)). Zelfde nummer opnieuw = niets doen.
func play_track(track: Dictionary, fade: float = FADE_DEFAULT) -> void:
	if track.is_empty():
		return
	if not is_inside_tree():
		play_track.call_deferred(track, fade)      # ensure() voegt de node uitgesteld toe
		return
	var tname: String = str(track.get("m_Name", ""))
	if tname == _current_name and _has_live_voice():
		return
	_current_name = tname
	for v in _voices:
		_fade_out(v, fade)
	var intro_path: String = Data.asset(track.get("intro"))
	var loop_path: String = Data.asset(track.get("loop"))
	var intro: AudioStream = (load(intro_path) as AudioStream) if intro_path != "" and ResourceLoader.exists(intro_path) else null
	var loop: AudioStream = (load(loop_path) as AudioStream) if loop_path != "" and ResourceLoader.exists(loop_path) else null
	if loop == null and intro == null:
		return
	if loop and "loop" in loop:
		loop.set("loop", true)
	if intro and "loop" in intro:
		intro.set("loop", false)
	var p := AudioStreamPlayer.new()
	p.bus = BUS
	p.volume_db = -60.0
	add_child(p)
	var voice := {"player": p, "loop": loop, "fade": 0.0, "out": false}
	_voices.append(voice)
	if intro:
		# eerst het intro, aan het einde een harde wissel naar de loop (Update: clip = loop, loop = true, Play) [B]
		p.stream = intro
		p.finished.connect(func() -> void:
			if loop and is_instance_valid(p) and not bool(voice["out"]):
				p.stream = loop
				p.play()
				_log_start(loop_path))
	else:
		p.stream = loop
	p.play()
	_log_start(intro_path if intro else loop_path)
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_method(func(f: float) -> void: voice["fade"] = f, 0.0, 1.0, maxf(fade, 0.01))


## meter log_audio: muziek als klank in het log (AudioLog ziet AlwaysManagers/Music met de clip) [M]
func _log_start(path: String) -> void:
	if SFX.log_cb.is_valid() and path != "":
		SFX.log_cb.call(path, 0.75, 1.0)


func _has_live_voice() -> bool:
	for v in _voices:
		if not bool(v["out"]) and is_instance_valid(v["player"]):
			return true
	return false


## Alles stilzetten (fade 0 = meteen, zoals bij de dood).
func stop(fade: float = FADE_DEFAULT) -> void:
	_current_name = ""
	for v in _voices:
		_fade_out(v, fade)


func _fade_out(v: Dictionary, fade: float) -> void:
	if bool(v["out"]):
		return
	v["out"] = true
	var p: AudioStreamPlayer = v["player"]
	if not is_instance_valid(p):
		return
	if fade <= 0.02:
		p.queue_free()
		_voices.erase(v)
		return
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	var start: float = float(v["fade"])
	tw.tween_method(func(f: float) -> void: v["fade"] = f, start, 0.0, fade)
	tw.tween_callback(func() -> void:
		if is_instance_valid(p):
			p.queue_free()
		_voices.erase(v))


## Volumevermenigvuldiger (kistvenster 0,2; daarna 1,0). Loopt met t = clamp(dt x 3) naar het doel. [B]
func set_volume_mult(m: float) -> void:
	_mult_target = m


## Gedempt klinken (pauze en vensters): laagdoorlaatfilter 600 Hz, lerp t = clamp(dt x 8). [B]
func set_muffled(on: bool) -> void:
	if _lowpass == null:
		return
	if _lp_tween:
		_lp_tween.kill()
	_lp_tween = create_tween()
	_lp_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_lp_tween.tween_property(_lowpass, "cutoff_hz", LOWPASS_LOW if on else LOWPASS_HIGH, 0.25)


func _process(delta: float) -> void:
	_mult = lerpf(_mult, _mult_target, clampf(delta * 3.0, 0.0, 1.0))
	for v in _voices:
		var p: AudioStreamPlayer = v["player"]
		if is_instance_valid(p):
			# U-beeld: alleen zetten als het volume anders is (elke zet gaat naar de AudioServer, onder een slot)
			var db := MUSIC_DB + linear_to_db(maxf(float(v["fade"]) * _mult, 0.0001))
			if absf(p.volume_db - db) > 0.0001:
				p.volume_db = db
