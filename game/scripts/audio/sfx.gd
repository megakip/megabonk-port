extends Node
## Korte geluiden (AudioManager.PlayX in het origineel) met een spamfilter (AudioSpamFilter).
## Eén keer aanmaken met Sfx.ensure(get_tree()); daarna overal Sfx.play("Hit1"), of met het id ("Hit1 @340") als de
## naam meer dan één bestand heeft (Hit1, Hit2).
## De klem leeft onder de root zodat hij scènewissels overleeft (er is geen autoload voor; core niet aangepast).
## Klanknamen = bestandsnaam voor " @id" in res://assets/mb/audio/.

const DIR := "res://assets/mb/audio/"
const VOICES := 24
const DEFAULT_MIN_GAP := 0.06      # AudioSpamFilter.spamDelay (meestal 0,05 tot 0,10, standaard 0,06) [B]
const SFX_DB := -3.2               # master 0,69 (CFAudioSettings.cctor) = -3,2 dB; effecten 1,0 [B]
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): klank

## Mixergroepen van het origineel (AudioSource.OutputAudioMixerGroup in data/_hierarchy) [B]: UI (AudioManager
## UiClick/UiSelect/UiStartRun/UiSetInput/UiAbort, AlwaysUI AchievementPopup en UiTextPopup, ItemPurchased),
## GameAmbience (Ambience van de map, fakkels), Music, en GameSFX voor de rest (ook Xp en Gold). De namaak kiest de bus
## op de naam van de klank; de knopklanken van de namaak (MenuClick, Select, Enter5, Error2) tellen als UI [A].
## menuMove is in het origineel ook "Purchase" (GameSFX); de namaak speelt hem alleen in menu's, dus UI [A].
const BUS_GAME := &"SFX"
const BUS_UI := &"MbUI"
const BUS_AMBIENCE := &"MbAmbience"
const UI_CLIPS := ["Enter1", "Select2", "menuMove", "Error", "AchievementPopup", "ItemPurchased",
	"MenuClick", "Select", "Enter5", "Error2", "ButtonImpact1", "ButtonImpact4"]
const AMBIENCE_CLIPS := ["retro_fire_big_loop"]     # FireTorchYellow (GameAmbience); en alles wat met "Ambience_" begint
## Audio > XP & Gold [B] AudioManager.Update: xp.volume en gold.volume gaan elk beeld met clamp01(dt × 0,4) naar
## basisvolume × xpAndGoldVolume (× de spam-vermenigvuldiger); Silver niet.
const XP_GOLD_CLIPS := ["Xp2", "gold"]
const XP_GOLD_RATE := 0.4
## Knop- en menugeluiden van AudioManager (UI-mixer) [B] data/_audio/prefab_audio.json, RandomSfx: het volume is
## basis x (1 +- randomVolume), de toonhoogte willekeurig tussen min en max. De klank komt uit `sounds` (niet uit de
## AudioSource.clip): UiClick = Enter5 (0,75), UiSelect = Select (0,5), UiSetInput = ButtonImpact4 (0,9), UiAbort =
## ButtonImpact1 (0,8). MenuClick en menuMove zijn UiStartRun/Purchase (een run starten, kopen): niet voor knoppen.
const UI_SELECT := {"clip": "Select", "volume": 0.5, "rand": 0.15, "pitch": [0.97, 1.03]}
const UI_CLICK := {"clip": "Enter5", "volume": 0.75, "rand": 0.1, "pitch": [0.98, 1.02]}
const UI_SET_INPUT := {"clip": "ButtonImpact4", "volume": 0.9, "rand": 0.1, "pitch": [0.9, 1.1]}
const UI_ABORT := {"clip": "ButtonImpact1", "volume": 0.8, "rand": 0.1, "pitch": [0.9, 1.1]}
const UI_MIN_INTERVAL := 0.06      # AudioManager.minSelectInterval [B] ctor
## Echte stemmen (19-10, Switch-test 4): Unity mengt hoogstens m_RealVoiceCount 32 stemmen tegelijk (virtueel 512) [B]
## data/_settings/AudioManager.json; de rest is virtueel (stil). Hier: de stemmen van deze klem en van prefab_audio.gd
## (losse klanken en lussen) tellen samen; 2 plekken blijven voor muziek en omgeving (music_player.gd, stage_audio.gd)
## [A]. Is het vol, dan wordt de zachtste losse klank (volume x afzwakking, zoals Unity's audibility) virtueel als de
## nieuwe luider is, anders klinkt de nieuwe niet (wel gelogd, zoals een virtuele AudioSource). Lussen worden niet
## virtueel [A]. Op pc en Switch gelijk.
const REAL_VOICES := 32
const RESERVED_VOICES := 2

static var _inst: Node = null
static var _clips: Dictionary = {}          # naam -> Array[String]
static var _streams: Dictionary = {}        # pad -> AudioStream
static var _one: Dictionary = {}            # ogg-pad -> AudioStream voor losse klanken (de wav als die er is)
static var _wav: Dictionary = {}            # ogg-pad -> pad van de wav ernaast ("" = geen)
static var _wav_pending: Dictionary = {}    # wav-pad -> waar: op de achtergrond aangevraagd, nog niet opgehaald
static var _real: Array = []                # spelende echte stemmen (AudioStreamPlayer), zie REAL_VOICES
static var _ref_memo: Dictionary = {}       # klank-verwijzing -> pad (clip_ref_path, alleen gevonden paden)
static var _bus_memo: Dictionary = {}       # pad -> bus (bus_for_path, alleen een echte bus, geen terugval op Master)
static var _no_steal: Dictionary = {}       # instance-id -> waar: een lus (wordt niet virtueel)
static var _last: Dictionary = {}           # naam -> tijdstip (_clock, s)
static var _clock := 0.0                    # som van de beeld-delta's (loopt ook tijdens pauze), voor de spamfilter
## Alleen voor de meter (log_audio 1): wordt aangeroepen met (pad, lineair volume, toonhoogte) bij elk gestart geluid.
static var log_cb: Callable = Callable()
static var xp_gold_level := 1.0             # het huidige xp/goud-volume (de AudioSource begint op zijn scènevolume)
static var _q_select := false               # AudioManager.queueSelect / queueEnter: LateUpdate speelt hooguit één van de twee
static var _q_enter := false
static var _next_select := 0.0              # nextMenuSelectTime / nextMenuEnterTime (echte tijd, s)
static var _next_enter := 0.0

var _players: Array[AudioStreamPlayer] = []
var _next := 0


static func ensure(tree: SceneTree) -> Node:
	if _inst != null and is_instance_valid(_inst):
		return _inst
	_inst = (load("res://scripts/audio/sfx.gd") as GDScript).new()
	_inst.name = "Sfx"
	tree.root.add_child.call_deferred(_inst)
	return _inst


static func _index() -> void:
	if not _clips.is_empty():
		return
	# in een export staan hier alleen .import-bestanden; ResourceLoader geeft dan de echte namen
	for f in Data.list_dir(DIR):
		if not f.ends_with(".ogg"):
			continue
		var base := f.get_basename()
		var at := base.rfind(" @")
		var key := base.substr(0, at) if at >= 0 else base
		if not _clips.has(key):
			_clips[key] = []
		(_clips[key] as Array).append(DIR + f)
		# ook op de volledige naam ("Hit2 @2263"): Hit1 en Hit2 bestaan twee keer met een andere klank, en op de korte
		# naam koos play() er willekeurig één [M] geluid van megakips video (17-10) tegen een opname van de namaak
		if at >= 0:
			_clips[base] = [DIR + f]


## Pad van een AudioClip-verwijzing ("AudioClip:Naam@bestand#id"). De asset-index kent maar een deel van de klanken
## (o.a. Wind, Sliding, StartSlide, Evade ontbreken); de bestanden heten "Naam @id.ogg" [M] (zonder dit speelden glijden,
## grinden, ontwijken en wind niet).
static func clip_ref_path(ref: String) -> String:
	if ref == "":
		return ""
	if ref.begins_with("res://"):
		return ref
	# Switch-test 5, G1: de uitkomst (een pad) onthouden; de data en de bestanden veranderen tijdens een run niet. Alleen een
	# gevonden pad: een ontbrekende klank blijft elke keer kijken (zoals eerst).
	var memo: Variant = _ref_memo.get(ref)
	if memo != null:
		return memo
	var p := str(Data.asset(ref))
	if p != "":
		_ref_memo[ref] = p
		return p
	var colon := ref.find(":")
	var at := ref.rfind("@")
	var hash := ref.rfind("#")
	if colon < 0 or at < colon or hash < at:
		return ""
	var guess := DIR + "%s @%s.ogg" % [ref.substr(colon + 1, at - colon - 1), ref.substr(hash + 1)]
	if ResourceLoader.exists(guess):
		_ref_memo[ref] = guess
		return guess
	return ""


## Meter (log_audio): een gestart geluid melden (volume_db zonder de algemene SFX_DB, zoals AudioSource.volume).
static func log_play(path: String, volume_db: float, pitch: float) -> void:
	if log_cb.is_valid():
		log_cb.call(path, db_to_linear(volume_db), pitch)


## Pad van een klank op naam ("" als hij niet bestaat).
static func clip_path(name: String) -> String:
	_index()
	if _clips.has(name):
		return (_clips[name] as Array)[0]
	return ""


static func has_clip(name: String) -> bool:
	_index()
	return _clips.has(name)


## Een klank afspelen. pitch_rand = willekeurige afwijking (0,1 = ±10%).
static func play(name: String, volume_db: float = 0.0, pitch: float = 1.0, pitch_rand: float = 0.0, min_gap: float = DEFAULT_MIN_GAP) -> void:
	if _inst == null or not is_instance_valid(_inst):
		return
	# AudioSpamFilter telt in speltijd per beeld, niet in echte tijd: met de echte klok vielen in de (snellere) meter en
	# bij haperende beelden klanken weg die het origineel wel speelt (MapTitle-typen: 3 in plaats van 11 Blips) [M] fx_wapen
	# (G1: het spamfilter eerst; _last heeft alleen namen die in _clips staan, dus een weggegooide klank kost niets meer)
	var now := _clock
	var last: Variant = _last.get(name)
	if last != null and now - float(last) < min_gap - 0.0001:
		return
	_index()
	if not _clips.has(name):
		return
	_last[name] = now
	var paths: Array = _clips[name]
	var path: String = paths[randi() % paths.size()]
	if name in XP_GOLD_CLIPS:
		volume_db += linear_to_db(maxf(xp_gold_level, 0.0001))
	(_inst as Node).call("_play_path", path, volume_db, pitch * (1.0 + randf_range(-pitch_rand, pitch_rand)), bus_for(name))


## Zelfde als play(), maar met een lineair volume (AudioSource.volume uit de scène, bv. 0,25).
static func play_lin(name: String, volume: float = 1.0, pitch: float = 1.0, pitch_rand: float = 0.0, min_gap: float = DEFAULT_MIN_GAP) -> void:
	play(name, linear_to_db(maxf(volume, 0.0001)), pitch, pitch_rand, min_gap)


## Dezelfde klank maar met een Data-verwijzing ("AudioClip:Levelup3@...").
static func play_ref(ref: Variant, volume_db: float = 0.0) -> void:
	if _inst == null or typeof(ref) != TYPE_STRING or ref == "":
		return
	var path: String = clip_ref_path(str(ref))
	if path != "":
		(_inst as Node).call("_play_path", path, volume_db, 1.0, bus_for_path(path))


## MyButton.OnSelect / een instelling die een stap zet: AudioManager.queueSelect, alleen als de vorige select en enter
## 0,06 s geleden zijn [B]. Het geluid klinkt aan het eind van het beeld (LateUpdate), samen met een klik hooguit één.
static func ui_select() -> void:
	if _inst == null or not is_instance_valid(_inst):
		return
	var t := Time.get_ticks_msec() / 1000.0
	if t >= _next_select and t >= _next_enter:
		_q_select = true
		_next_select = t + UI_MIN_INTERVAL


## MyButton.PlaySfx (een knop ingedrukt): AudioManager.queueEnter, hooguit elke 0,06 s [B]; wint van een select.
static func ui_click() -> void:
	if _inst == null or not is_instance_valid(_inst):
		return
	var t := Time.get_ticks_msec() / 1000.0
	if t >= _next_enter:
		_q_enter = true
		_next_enter = t + UI_MIN_INTERVAL


## KeyListener: een toets gekozen (uiInputSet) en Settings.ResetControls / ResetSaveFile (uiAbort): meteen, zonder wachtrij.
static func ui_set_input() -> void:
	_ui_play(UI_SET_INPUT)


static func ui_abort() -> void:
	_ui_play(UI_ABORT)


## RandomSfx.Play: volume x (1 +- randomVolume), toonhoogte tussen min en max.
static func _ui_play(spec: Dictionary) -> void:
	if _inst == null or not is_instance_valid(_inst):
		return
	var path := clip_path(str(spec.clip))
	if path == "":
		return
	var rv := float(spec.rand)
	var vol := float(spec.volume) * (1.0 + randf_range(-rv, rv))
	var p: Array = spec.pitch
	(_inst as Node).call("_play_path", path, linear_to_db(maxf(vol, 0.0001)), randf_range(float(p[0]), float(p[1])), bus_for(str(spec.clip)))


## De bus (mixergroep) van een klank op naam.
static func bus_for(name: String) -> StringName:
	if name in UI_CLIPS:
		return _bus_or_master(BUS_UI)
	if name.begins_with("Ambience") or name in AMBIENCE_CLIPS:
		return _bus_or_master(BUS_AMBIENCE)
	return _bus_or_master(BUS_GAME)


## Zelfde, op het pad van een bestand ("res://assets/mb/audio/Ambience_Forest @123.ogg" -> "Ambience_Forest").
static func bus_for_path(path: String) -> StringName:
	if path == "":
		return _bus_or_master(BUS_GAME)
	var memo: Variant = _bus_memo.get(path)
	if memo != null:
		return memo
	var base := path.get_file().get_basename()
	var at := base.rfind(" @")
	var b := bus_for(base.substr(0, at) if at >= 0 else base)
	if b != &"Master":
		_bus_memo[path] = b                    # G1: alleen een echte bus; een terugval op Master kan nog veranderen
	return b


static func _bus_or_master(bus: StringName) -> StringName:
	return bus if AudioServer.get_bus_index(bus) >= 0 else &"Master"


static func stream(path: String) -> AudioStream:
	if _streams.has(path):
		return _streams[path]
	var s: AudioStream = null
	if ResourceLoader.exists(path):
		s = load(path) as AudioStream
	_streams[path] = s
	return s


## De klank voor een losse klank (geen lus): de 16-bit PCM-wav naast de ogg als die er is (scripts/mb_audio_wav.py; 19-10,
## Switch-test 4, N-6), anders de ogg. play() van een ogg kost 315-440 us (de Vorbis-decoder), van een wav 2-5 us, en
## mengen per stem 3-5 x minder [M] (pc). Zelfde samples, volume en start. Is de wav nog niet geladen (niet in een
## laadbundel), dan laadt hij op de achtergrond en klinkt tot dan de ogg: geen hapering midden in het spel.
## Lussen blijven de ogg (stream(): "loop" van AudioStreamOggVorbis; een wav lust anders).
static func stream_one(path: String) -> AudioStream:
	var hit: Variant = _one.get(path)
	if hit != null:
		return hit
	var wp: Variant = _wav.get(path)
	if wp == null:
		wp = ""
		if path.ends_with(".ogg"):
			var w := path.get_basename() + ".wav"
			if ResourceLoader.exists(w):
				wp = w
		_wav[path] = wp
	if wp == "":
		var s := stream(path)
		_one[path] = s
		return s
	if ResourceLoader.has_cached(wp):
		var c := load(wp) as AudioStream
		_one[path] = c if c else stream(path)
		return _one[path]
	match ResourceLoader.load_threaded_get_status(wp):
		ResourceLoader.THREAD_LOAD_LOADED:
			var l := ResourceLoader.load_threaded_get(wp) as AudioStream
			_wav_pending.erase(wp)
			_one[path] = l if l else stream(path)
			return _one[path]
		ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			if ResourceLoader.load_threaded_request(wp, "AudioStream") == OK:
				_wav_pending[wp] = true
		ResourceLoader.THREAD_LOAD_FAILED:
			_wav_pending.erase(wp)
			ResourceLoader.load_threaded_get(wp)
			_one[path] = stream(path)
	return stream(path)


## Een echte stem voor p (zie REAL_VOICES). audible = het lineaire volume met afzwakking. loop: een lus (wordt niet
## virtueel gemaakt). Geeft false als p niet mag klinken (dan niet afspelen). p telt mee zolang hij speelt.
## Een gepauzeerde stem (de boom op pauze: playing false, stream_paused waar; level-up, pauzemenu, kist) blijft in de
## lijst, telt tijdens de pauze niet mee en wordt niet afgepakt; na het hervatten telt hij weer [A]. Zonder dat stond
## het plafond na elke pauze op nul en werden lussen nooit meer geteld.
static func voice_claim(p: AudioStreamPlayer, audible: float, loop := false) -> bool:
	# G1 (24-10, Switch-test 5): de lijst alleen nakijken als hij vol kan zijn. Het aantal spelende stemmen is hoogstens de
	# lengte van de lijst (zonder p zelf): is die kleiner dan het plafond, dan past p altijd, precies zoals de volledige
	# telling zou uitkomen (die kostte 9 us per aanroep bij 30 stemmen). Verlopen stemmen blijven dan in de lijst tot de
	# eerstvolgende volle telling hieronder (zelfde uitkomsten; real_voices() telt alleen spelende).
	var pi := _real.find(p)
	if _real.size() - (1 if pi >= 0 else 0) < REAL_VOICES - RESERVED_VOICES:
		if pi >= 0:
			_real.remove_at(pi)
		if loop:
			_no_steal[p.get_instance_id()] = true
		else:
			_no_steal.erase(p.get_instance_id())
		_real.append(p)
		return true
	var w := 0
	var n := 0                                  # spelende (niet gepauzeerde) stemmen
	for i in _real.size():
		var v: Variant = _real[i]
		if v == p or not is_instance_valid(v):
			continue
		var a: AudioStreamPlayer = v
		var pl := a.playing
		if pl or a.stream_paused:
			_real[w] = v
			w += 1
			if pl:
				n += 1
		else:
			_no_steal.erase(a.get_instance_id())
	_real.resize(w)
	if loop:
		_no_steal[p.get_instance_id()] = true
	else:
		_no_steal.erase(p.get_instance_id())
	if n < REAL_VOICES - RESERVED_VOICES:
		_real.append(p)
		return true
	var low := -1
	var low_a := INF
	for i in _real.size():
		var v: AudioStreamPlayer = _real[i]
		if not v.playing or _no_steal.has(v.get_instance_id()):
			continue
		var a := db_to_linear(v.volume_db)
		if a < low_a:
			low_a = a
			low = i
	if loop or (low >= 0 and low_a < audible):
		if low >= 0:
			var old: AudioStreamPlayer = _real[low]
			old.stop()
			if old.has_method("virtualize"):
				old.call("virtualize")
			_real[low] = p
		else:
			_real.append(p)
		return true
	return false


## Hoeveel echte stemmen er nu spelen (meten, tests).
static func real_voices() -> int:
	var n := 0
	for v in _real:
		if is_instance_valid(v) and (v as AudioStreamPlayer).playing:
			n += 1
	return n


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -1000                   # _clock eerst: alle klanken van een beeld zien dezelfde stand
	xp_gold_level = 1.0
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		p.bus = &"Master"
		add_child(p)
		_players.append(p)


## Afsluiten: de stemmen-pool van prefab_audio.gd en de caches van de stemmen leeg (geen extra lekken bij afsluiten).
func _exit_tree() -> void:
	# aangevraagde wav's ophalen (wacht kort): anders blijven hun laad-taken bestaan tot na het afsluiten (lekken)
	for wp in _wav_pending:
		ResourceLoader.load_threaded_get(wp)
	_wav_pending.clear()
	_real.clear()
	_no_steal.clear()
	_one.clear()
	_wav.clear()
	_ref_memo.clear()
	_bus_memo.clear()
	var pa: Script = load("res://scripts/audio/prefab_audio.gd")
	if pa:
		pa.call("clear_voices")


## AudioManager.Update: het xp/goud-volume schuift naar de instelling (echte tijd) [B]; zonder Settings 1,0.
func _process(delta: float) -> void:
	_clock += delta
	var target := float(Settings.get_value("xp_and_gold")) if Settings else 1.0
	xp_gold_level += (target - xp_gold_level) * clampf(delta * XP_GOLD_RATE, 0.0, 1.0)
	# AudioManager.LateUpdate: een klik (uiClick) wint van een select (uiSelect), nooit allebei [B]
	if _q_enter:
		_ui_play(UI_CLICK)
	elif _q_select:
		_ui_play(UI_SELECT)
	_q_enter = false
	_q_select = false


## Een klank op pad met een lineair volume; het meter-log krijgt log_volume (het volume van de AudioSource zonder de
## 3D-afzwakking, zoals AudioLog.cs). Voor prefab_audio.gd.
static func play_path_logged(path: String, volume: float, pitch: float, log_volume: float) -> void:
	if _inst == null:
		return
	(_inst as Node).call("_play_path", path, linear_to_db(maxf(volume, 0.0001)), pitch, bus_for_path(path), linear_to_db(maxf(log_volume, 0.0001)))


func _play_path(path: String, volume_db: float, pitch: float, bus: StringName = &"", log_db: float = NAN) -> void:
	if not PERF_LOG.sys_on:                  # [perf sys] meetpunt (24-10): 2D-klanken starten
		_play_path2(path, volume_db, pitch, bus, log_db)
		return
	var pk := PERF_LOG.sys_in(PERF_LOG.S_KLANK)
	_play_path2(path, volume_db, pitch, bus, log_db)
	PERF_LOG.sys_out(pk)


func _play_path2(path: String, volume_db: float, pitch: float, bus: StringName, log_db: float) -> void:
	var s := stream_one(path)
	if s == null or _players.is_empty():
		return
	log_play(path, volume_db if is_nan(log_db) else log_db, pitch)
	# eerste vrije stem, anders de oudste overnemen
	var chosen: AudioStreamPlayer = null
	for k in VOICES:
		var p := _players[(_next + k) % VOICES]
		if not p.playing:
			chosen = p
			_next = (_next + k + 1) % VOICES
			break
	if chosen == null:
		chosen = _players[_next]
		_next = (_next + 1) % VOICES
	chosen.stream = s
	chosen.bus = bus if bus != &"" else bus_for_path(path)
	chosen.volume_db = volume_db + SFX_DB
	chosen.pitch_scale = maxf(pitch, 0.1)
	if not voice_claim(chosen, db_to_linear(chosen.volume_db)):
		chosen.stop()                       # virtueel: gelogd, niet gemengd (REAL_VOICES)
		return
	chosen.play()
