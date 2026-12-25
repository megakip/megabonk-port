extends Node
## Geluiden van de speler (PlayerSfxs + AnimationFootstepFx; data D/_components/PlayerSfxs, RandomSfx,
## AudioSource-volumes uit D/_hierarchy/level2/Player.json).
## RandomSfx: toonhoogte 0,95..1,05 en volume x (1 +- 0,1) [B] (eerder +- 0,1 opgeteld). Alle bronnen zijn 3D aan de
## speler (spatialBlend 1, log-rolloff; min 25 / 15 / 12 / 10 m) [B] data/prefab_audio.json; afzwakking en het
## mastervolume (SFX_DB) zoals de andere effecten (prefab_audio.gd).

const SLIDE_START := "AudioClip:StartSlide@sharedassets2.assets#263"   # SlideStart volume 0,4 [B]
const SLIDING := "AudioClip:Sliding@sharedassets2.assets#303"          # Sliding (lus) volume 0,35 [B]
const GRIND_START := "AudioClip:GrindStart@sharedassets2.assets#370"   # GrindAction volume 0,5 [B]
const GRIND_LOOP := "AudioClip:GrindLoop@sharedassets2.assets#366"     # GrindLoop (lus) volume 0,25 [B]
const GRIND_STOP := "AudioClip:GrindEnd@sharedassets2.assets#310"
const EVADE := "AudioClip:Evade@sharedassets2.assets#280"              # Evade volume 0,3 [B]
const WIND := "AudioClip:Wind@sharedassets2.assets#372"               # PlayerSfxs/Wind (lus, playOnAwake) [B]
const SKATING := "AudioClip:Skating@sharedassets1.assets#2257"         # Calcium/RollingSfx (lus, 3D min 20) [B]
const PLAYER_JUMP := "GameObject:PlayerJump@sharedassets2.assets#1025"  # PlayerFx.jumpFx [B]
const PLAYER_LAND := "GameObject:PlayerLand@sharedassets2.assets#1026"  # PlayerFx.landFx [B]
# SkatingAnimations (ctor): maxVolume 0,15, idleThreshold 1; Kick zet skateVolumeBoost op 3 [B]
const SKATE_MAX_VOLUME := 0.15
const SKATE_IDLE := 1.0
const MIN_SKATE := 20.0
const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const PLAYER_SHIELD_FX := preload("res://scripts/player/player_shield_fx.gd")
const PLAYER_READY_FX := preload("res://scripts/player/player_ready_fx.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const QUALITY := preload("res://scripts/core/quality.gd")
# minDistance per AudioSource onder Player/PlayerSfxs (log-rolloff, blend 1) [B]
const MIN_SLIDE_START := 25.0
const MIN_SLIDING := 10.0
const MIN_GRIND := 15.0
const MIN_EVADE := 12.0
const MIN_WIND := 10.0
# PlayerSfxs (ctor): wind maxVolume 0,32, maxPitch 1,8, minSpeed 7, maxSpeed 55 [B]
const WIND_MAX_VOLUME := 0.32
const WIND_MAX_PITCH := 1.8
const WIND_MIN_SPEED := 7.0
const WIND_MAX_SPEED := 55.0

var player: Node = null
var _footsteps: Array = []
var _footstep_refs: Array = []
var _slide_loop: AudioStreamPlayer = null
var _grind_loop: AudioStreamPlayer = null
var _wind: AudioStreamPlayer = null
var _wind_avg := 0.0
var _prefab := ""                     # CharacterData.prefab (AnimationEffect, SkatingAnimations)
var _anim_fx: Array = []              # AnimationEffect.audioSources -> GameObject-namen onder de prefab
var _skate: AudioStreamPlayer = null  # SkatingAnimations.skateSfx (RollingSfx, alleen Calcium)
var _skate_boost := 1.0
var _skate_vol := 0.0                 # AudioSource.volume van RollingSfx (zonder 3D-afzwakking)
var _char_loops: Dictionary = {}      # pad onder de personage-prefab -> {p: AudioStreamPlayer, e: bron, vol, pitch}
var _hover_pitch := 1.0               # BloodMageAnimations / HoverAnimations.currentPitch
var _char_pending := false            # _start_character_sounds wacht tot het model zichtbaar is
var _char_frames := 0
var _spin: AudioStreamPlayer = null   # RobinetteAudio (Ninja, Robinette): A_Spin, lus in de lucht
var _spin_e: Dictionary = {}
var _spin_vol := 0.0
var _spin_desired := 0.0
var _bus := "Master"
# I1 (24-10, Switch-test 5): een volume of toonhoogte alleen op de speler zetten als de waarde anders is dan de vorige keer (elke zet
# gaat naar de AudioServer, onder een slot); NAN = nog niet gezet. De waarde zelf wordt elk beeld nog berekend (ook SFX_DB).
var _db_slide := NAN
var _db_grind := NAN
var _db_wind := NAN
var _pitch_wind := NAN
var _paused_set := false              # de stream_paused die _grind_loop en _wind nu hebben
var _wind_n := 0                      # U-beeld: beeldenteller en tijd voor de LOW_END-overslag van de wind
var _wind_acc := 0.0


func setup(p: Node, cdata: Dictionary) -> void:
	player = p
	if AudioServer.get_bus_index("SFX") >= 0:
		_bus = "SFX"
	for r in cdata.get("audioFootsteps", []):
		var s := _stream(str(r))
		if s:
			_footsteps.append(s)
			_footstep_refs.append(str(r))
	_slide_loop = _make_player(_stream(SLIDING, true), 0.35)
	_grind_loop = _make_player(_stream(GRIND_LOOP, true), 0.25)
	# AnimationEffect (Calcium: SkateKickFx) en SkatingAnimations (RollingSfx) van de personage-prefab [B]
	_prefab = str(cdata.get("prefab", "")) if cdata.get("prefab") != null else ""
	var pname := _prefab.substr(11, _prefab.find("@") - 11) if _prefab.begins_with("GameObject:") else ""
	var ae: Variant = Data.component("AnimationEffect", pname) if pname != "" else {}
	if ae is Dictionary:
		for r in (ae as Dictionary).get("audioSources", []):
			var rs := str(r)
			_anim_fx.append(rs.substr(rs.find(":") + 1, rs.find("@") - rs.find(":") - 1))
	# RobinetteAudio (Ninja 0,5, Robinette 0,12) op de AudioSource A_Spin (Spinning, lus, beginvolume 0,2) [B]
	var ra: Variant = Data.component("RobinetteAudio", pname) if pname != "" else {}
	if ra is Dictionary and not (ra as Dictionary).is_empty():
		for e in PREFAB_AUDIO.sources_for(_prefab):
			if str(e.get("path", "")) == "A_Spin" and e.get("clip") != null:
				_spin = _make_player(_stream(str(e["clip"]), true), 0.0)
				if _spin:
					_spin_e = e
					_spin_vol = float(e.get("vol", 0.2))
					_spin_desired = float((ra as Dictionary).get("desiredVolume", 0.5))
					_spin.pitch_scale = maxf(float(e.get("pitch", 1.0)), 0.01)
	var sk: Variant = Data.component("SkatingAnimations", pname) if pname != "" else {}
	if sk is Dictionary and not (sk as Dictionary).is_empty():
		_skate = _make_player(_stream(SKATING, true), 0.0)
	# de AudioSources met playOnAwake op het model starten pas als de speler aan gaat: bij de aankomst zet
	# SpawnPlayerPortal hem 2 s uit (SetActive false) [B]; gemeten Calcium-kick en Vlad-zweefgeluid op het moment van
	# PortalPass [M] log_audio. Eerder klonken ze al bij het laden
	_char_pending = true
	player.jumped.connect(_on_jumped)
	player.landed.connect(_on_landed)
	_wind = _make_player(_stream(WIND, true), 0.0)
	if _wind:
		_wind.play()
		SFX.log_play(SFX.clip_ref_path(WIND), linear_to_db(0.35), 1.0)   # AudioSource-volume bij het starten (0,35) [B]
	player.slide_started.connect(func(): _one_shot(SLIDE_START, 0.4, MIN_SLIDE_START))
	player.grind_toggled.connect(_on_grind)
	# Player/ShieldEffects: PlayerShieldEffects (schild oplaad- en breek-effect met geluid) [B]
	if player is Node3D:
		player.add_child.call_deferred(PLAYER_SHIELD_FX.new())
		# Player/Orientation/Flex en Mirror: PlayerEffects.OnFlexReady / OnMirrorReady [B]
		player.add_child.call_deferred(PLAYER_READY_FX.new())


func _process(d: float) -> void:
	if player == null or _slide_loop == null:
		return
	if _char_pending:
		_char_frames += 1
		var r: Variant = player.get("renderer")
		# niet achter het zwarte begin (spawn_portal.gd _hold_delta: daar is het model al zichtbaar, in het origineel uit)
		if _char_frames >= 2 and r is Node3D and (r as Node3D).is_visible_in_tree() and not bool(player.get_meta("pre_drawn", false)):
			_char_pending = false
			_start_character_sounds()
	var at: Vector3 = (player as Node3D).global_position
	var sliding: bool = player.crouch_state == 2 and player.grounded
	if sliding:
		# het volume staat goed vóór het afspelen begint; een stilstaande lus (glijden, rail) hoeft het niet bij te houden
		var db := _db(0.35 * _gain(MIN_SLIDING, at))
		if db != _db_slide:
			_db_slide = db
			_slide_loop.volume_db = db
		if not _slide_loop.playing:
			_slide_loop.play()
	elif _slide_loop.playing:
		_slide_loop.stop()
	var paused := MyTime.paused
	if _grind_loop:
		if _grind_loop.playing:
			_set_grind_volume(at)
	if paused != _paused_set:
		_paused_set = paused
		if _grind_loop:
			_grind_loop.stream_paused = paused               # PlayerSfxs.OnPause [B]
		if _wind:
			_wind.stream_paused = paused
	_update_skate(d, at)
	_update_character(d, at)
	_update_spin(d, at)
	# PlayerSfxs.UpdateWind (alleen buiten pauze) [B]: gem. snelheid -> clamp(|v| - 7, 0, 55) met dt x 4; volume =
	# gem / 55 x 0,32, toonhoogte = 1 + gem / 55 x 1,8. Gemeten 0-0,35, toonhoogte 1,00-1,16 [M] log_audio
	if _wind:
		if not paused:
			# LOW_END (U-beeld 24-10) [A]: bij beelden van >= 30 ms de wind (volume en toonhoogte, met de afstandsafzwakking) om het 2e
			# beeld bijwerken, met de tijd van beide beelden. Pc en korte beelden: elk beeld.
			var dw := d
			if d > 0.03 and QUALITY.low_end():
				_wind_n += 1
				_wind_acc += d
				if _wind_n % 2 == 1:
					return
				dw = _wind_acc
				_wind_acc = 0.0
			var vel: Variant = player.get("velocity")
			var v: Vector3 = vel if vel != null else Vector3.ZERO
			var target := clampf(v.length() - WIND_MIN_SPEED, 0.0, WIND_MAX_SPEED)
			_wind_avg += (target - _wind_avg) * clampf(dw * 4.0, 0.0, 1.0)
			var k := _wind_avg / WIND_MAX_SPEED
			var wv := k * WIND_MAX_VOLUME
			# de afzwakking is hoogstens 1: onder het stilste volume (0,0001) wint de ondergrens, dus dan hoeft ze niet berekend
			var wdb := _db(wv * _gain(MIN_WIND, at) if wv > 0.0001 else 0.0)
			if wdb != _db_wind:
				_db_wind = wdb
				_wind.volume_db = wdb
			var wp := maxf(1.0 + k * WIND_MAX_PITCH, 0.01)
			if wp != _pitch_wind:
				_pitch_wind = wp
				_wind.pitch_scale = wp


## SkatingAnimations.Update [B]: stil of in de lucht -> volume naar 0 (dt x 15), stop onder 0,005; anders spelen
## (vanaf 0) met doel 0,15 x min((v - 1) / 15, 1) x boost (dt x 15); boost zakt naar 1 (dt x 8).
func _update_skate(d: float, at: Vector3) -> void:
	if _skate == null or MyTime.paused:
		return
	var v: Vector3 = player.get("velocity") if player.get("velocity") != null else Vector3.ZERO
	var spd := v.length()
	var grounded: bool = player.is_touching_ground()      # SkatingAnimations.Update: PlayerMovement.IsTouchingGround [B]
	var vol := _skate_vol
	if not grounded or spd <= SKATE_IDLE:
		if _skate.playing:
			vol += (0.0 - vol) * clampf(d * 15.0, 0.0, 1.0)
			if vol <= 0.005:
				_skate.stop()
	else:
		if not _skate.playing:
			vol = 0.0
			_skate.play()
			# meter-log zoals AudioLog: elke nieuwe start (het origineel logt Skating 0,001-0,04 als Calcium geduwd wordt) [M]
			SFX.log_play(SFX.clip_ref_path(SKATING), linear_to_db(0.001), 1.0)
		var target := SKATE_MAX_VOLUME * ((spd - 1.0) / 15.0 if spd < 15.0 else 1.0)
		vol += (target * _skate_boost - vol) * clampf(d * 15.0, 0.0, 1.0)
	_skate_boost += (1.0 - _skate_boost) * clampf(d * 8.0, 0.0, 1.0)
	_skate_vol = vol
	_skate.volume_db = _db(vol * _gain(MIN_SKATE, at))


## De AudioSources van de personage-prefab die bij het verschijnen van het model spelen (playOnAwake, actief) [B]:
## Vlad BloodmageHover 0,4 (lus) en 2 x retro_shoot_shadow 1,0; Tony hoverboard 0,3 en HoverboardSpinning 0 (lussen);
## Calcium SkateKickFx. Gemeten bij het begin: "Player/Renderer/<Model>(Clone)" [M] log_audio geluid_wapen.
func _start_character_sounds() -> void:
	if _prefab == "":
		return
	var at: Vector3 = (player as Node3D).global_position
	for e in PREFAB_AUDIO.sources_for(_prefab):
		if not (bool(e.get("awake", false)) and bool(e.get("enabled", true)) and bool(e.get("active", true))):
			continue
		var clip := str(e.get("clip", "")) if e.get("clip") != null else ""
		var rnd: Dictionary = e.get("random", {}) if e.get("random") is Dictionary else {}
		if clip == "" and not (rnd.get("sounds", []) as Array).is_empty():
			clip = str(rnd["sounds"][0])
		var path := SFX.clip_ref_path(clip)
		if path == "":
			continue
		var vol := float(e.get("vol", 1.0))
		if bool(e.get("loop", false)):
			var a := _make_player(_stream(clip, true), 0.0)
			if a == null:
				continue
			a.pitch_scale = maxf(float(e.get("pitch", 1.0)), 0.01)
			a.volume_db = _db(vol * PREFAB_AUDIO.gain(e, at, 0.0))
			a.play()
			SFX.log_play(path, linear_to_db(maxf(vol, 0.0001)), a.pitch_scale)
			_char_loops[str(e.get("path", ""))] = {"p": a, "e": e, "vol": vol, "pitch": a.pitch_scale}
		else:
			SFX.play_path_logged(path, vol * PREFAB_AUDIO.gain(e, at), float(e.get("pitch", 1.0)), vol)


## BloodMageAnimations.Update en HoverAnimations.Update [B] (zie boven); AudioPauser: pauze = stil.
func _update_character(d: float, at: Vector3) -> void:
	if _char_loops.is_empty():
		return
	for k in _char_loops:
		(_char_loops[k]["p"] as AudioStreamPlayer).stream_paused = MyTime.paused
	if MyTime.paused:
		return
	var v: Vector3 = player.get("velocity") if player.get("velocity") != null else Vector3.ZERO
	var hs := Vector2(v.x, v.z).length()
	var tri := fmod(MyTime.time * 0.6, 0.3)
	var wobble := 0.15 - absf(tri - 0.15)
	var pname := _prefab.substr(11, _prefab.find("@") - 11)
	if pname == "BloodMage" and _char_loops.has(""):
		var sp := clampf(hs / 50.0, 0.0, 1.0)
		_hover_pitch += (1.0 + sp * 0.05 - _hover_pitch) * clampf(d * 2.0, 0.0, 1.0)
		var c: Dictionary = _char_loops[""]
		c["pitch"] = _hover_pitch
		c["vol"] = (wobble + 1.0) * (sp * 0.7 + 0.3) * float(c["e"].get("vol", 0.4))
	elif pname == "HoverGuy":
		var sp := clampf(hs / 60.0, 0.0, 1.0)
		_hover_pitch += (sp * 6.0 + 1.0 - _hover_pitch) * clampf(d * 2.0, 0.0, 1.0)
		if _char_loops.has(""):
			_char_loops[""]["pitch"] = wobble + _hover_pitch
		for k in _char_loops:
			if str(k).ends_with("HoverboardSpin (1)"):
				var c: Dictionary = _char_loops[k]
				var air: bool = not bool(player.get("grounded")) and int(player.get("crouch_state")) == 0
				c["vol"] = float(c["vol"]) + ((0.09 if air else 0.0) - float(c["vol"])) * clampf(d * 7.0, 0.0, 1.0)
	for k in _char_loops:
		var c: Dictionary = _char_loops[k]
		var a: AudioStreamPlayer = c["p"]
		a.pitch_scale = maxf(float(c["pitch"]), 0.01)
		a.volume_db = _db(float(c["vol"]) * PREFAB_AUDIO.gain(c["e"], at, 0.0))


## RobinetteAudio.Update [B]: alleen buiten pauze; doel = desiredVolume in de lucht (animator "grounded" uit), 0 op de grond;
## volume += (doel - volume) x clamp(dt x 20); <= 0,01 -> 0 en Stop, anders Play als hij niet speelt. Bij de start (op de
## grond, beginvolume 0,2) klinkt hij dus kort: het origineel logt Spinning 0,133 op stagetijd 0 [M] geluid_wapen.
func _update_spin(d: float, at: Vector3) -> void:
	if _spin == null:
		return
	_spin.stream_paused = MyTime.paused                  # AudioPauser op A_Spin (Robinette) [B]
	if MyTime.paused:
		return
	var grounded: bool = player.is_touching_ground() or player.is_wall_climbing()   # zoals player_renderer _animator
	var target := 0.0 if grounded else _spin_desired
	_spin_vol += (target - _spin_vol) * clampf(d * 20.0, 0.0, 1.0)
	if _spin_vol <= 0.01:
		_spin_vol = 0.0
		if _spin.playing:
			_spin.stop()
	elif not _spin.playing:
		_spin.play()
		SFX.log_play(SFX.clip_ref_path(str(_spin_e.get("clip", ""))), linear_to_db(maxf(_spin_vol, 0.0001)), _spin.pitch_scale)
	_spin.volume_db = _db(_spin_vol * PREFAB_AUDIO.gain(_spin_e, at, 0.0))


## SkatingAnimations.Kick (animatie-event "Kick" in A_Push) [B].
func skate_kick() -> void:
	_skate_boost = 3.0


## AnimationEffect.PlayAudio(index): audioSources[index].Play() (RandomSfx, bv. SkateKickFx: sfx_movement_footsteps1b
## 0,3, toonhoogte 0,6-0,8) [B]; event "PlayAudio" in de clip (Calcium A_Push op 0,4 s).
func animation_audio(index: int) -> void:
	if index < 0 or index >= _anim_fx.size() or _prefab == "":
		return
	var at: Vector3 = (player as Node3D).global_position
	for e in PREFAB_AUDIO.sources_for(_prefab):
		if str(e.get("path", "")).get_file() != str(_anim_fx[index]) or not (e.get("random") is Dictionary):
			continue
		var rnd: Dictionary = e["random"]
		var pool: Array = rnd.get("sounds", [])
		if pool.is_empty():
			return
		var rv := float(rnd.get("random_volume", 0.0))
		var vol := float(e.get("vol", 1.0)) * (1.0 + randf_range(-rv, rv))
		var p := SFX.clip_ref_path(str(pool[randi() % pool.size()]))
		if p != "":
			SFX.play_path_logged(p, vol * PREFAB_AUDIO.gain(e, at), randf_range(float(rnd.get("min_pitch", 1.0)), float(rnd.get("max_pitch", 1.0))), vol)
		return


## PlayerFx.OnJumped / OnLanded (A_Landed, valsnelheid >= 8) [B]: ParticleSpawner.SpawnParticles = Instantiate van
## jumpFx / landFx op PlayerMovement.feet, bij elke sprong en elke harde landing; draaiing: die van het prefab (sprong)
## of LookRotation(up) (landing, = die van het prefab); VelocityOverLifetime x en z van het hoofd-systeem = snelheid x 0,5
## (sprong) of x 1,4 (landing). Het nieuwe object speelt zijn geluid (RandomSfx playOnAwake) elke keer. Gemeten
## [M] fx_springen (log_audio, log_fx): 4 sprongen = 4 x Player_Jump en 4 x PlayerJump, 1 harde landing = 1 x beide.
## Eerder klonk de sprong maar één keer per run en waren er geen stofwolken.
func _on_jumped() -> void:
	_spawn_player_fx(PLAYER_JUMP, 0.5)


func _on_landed(fall_speed: float) -> void:
	if fall_speed >= 8.0:
		_spawn_player_fx(PLAYER_LAND, 1.4)


func _spawn_player_fx(key: String, vel_mult: float) -> void:
	var at: Vector3 = player.feet_position() if player.has_method("feet_position") else (player as Node3D).global_position
	PREFAB_AUDIO.play_root(key, at)
	var inst := UnityFx.spawn(key, Transform3D(UnityFx.prefab_basis(key), at), null, {"silent": true})
	var v: Variant = player.get("velocity")
	if inst and v is Vector3 and inst.has_method("set_velocity_xz"):
		inst.set_velocity_xz((v as Vector3).x * vel_mult, (v as Vector3).z * vel_mult)


static var _gain_e := {}               # minimumafstand -> de bron-gegevens voor PREFAB_AUDIO.gain (was: elke aanroep een nieuwe Dictionary)


static func _gain(min_dist: float, at: Vector3) -> float:
	var e: Dictionary = _gain_e.get(min_dist) if _gain_e.has(min_dist) else {}
	if e.is_empty():
		e = {"blend": 1.0, "rolloff": 0, "min": min_dist, "max": 500.0}
		_gain_e[min_dist] = e
	return PREFAB_AUDIO.gain(e, at)


## Het volume van de rail-lus (zie _process en _on_grind).
func _set_grind_volume(at: Vector3) -> void:
	var db := _db(0.25 * _gain(MIN_GRIND, at))
	if db != _db_grind:
		_db_grind = db
		_grind_loop.volume_db = db


static func _db(v: float) -> float:
	return linear_to_db(maxf(v, 0.0001)) + SFX.SFX_DB


## AnimationFootstepFx.Spawn: FootstepFx uit footstepPool op de voet; FootstepFx.Awake zet RandomSfx.sounds = de
## audioFootsteps van het personage [B]. Geluid zoals die prefab: 0,28 x (1 +- 0,3), toonhoogte 0,9-1,1, AudioSpamFilter,
## eigen rolloff-curve (vol tot 13 m) [B] prefab_audio.gd; gemeten 0,21-0,36 [M] log_audio. Eerder vast 0,25 [O].
func footstep() -> void:
	if _footstep_refs.is_empty():
		return
	var at: Vector3 = (player as Node3D).global_position if player is Node3D else Vector3.ZERO
	PREFAB_AUDIO.play_root(PREFAB_AUDIO.FOOTSTEP, at, _footstep_refs)


func evade() -> void:
	_one_shot(EVADE, 0.3, MIN_EVADE)


func landed_smoke(_point: Vector3, _fall_speed: float) -> void:
	pass       # A_LandedSmoke: stofwolk (fx) — geen effect-prefab omgezet [O]


func _on_grind(on: bool) -> void:
	if on:
		_one_shot(GRIND_START, 0.5, MIN_GRIND)
		if _grind_loop:
			if player is Node3D:
				_set_grind_volume((player as Node3D).global_position)       # het volume klopt vóór de lus begint
			_grind_loop.play()
	else:
		_one_shot(GRIND_STOP, 0.5, MIN_GRIND)
		if _grind_loop:
			_grind_loop.stop()


## RandomSfx.Play: volume x (1 +- 0,1), toonhoogte 0,95-1,05 [B]; 3D aan de speler.
func _one_shot(ref: String, volume: float, min_dist: float) -> void:
	var p := SFX.clip_ref_path(ref)
	if p == "":
		return
	var v := volume * (1.0 + randf_range(-0.1, 0.1))
	var at: Vector3 = (player as Node3D).global_position if player is Node3D else Vector3.ZERO
	SFX.play_path_logged(p, v * _gain(min_dist, at), randf_range(0.95, 1.05), v)


func _make_player(s: AudioStream, volume: float) -> AudioStreamPlayer:
	if s == null:
		return null
	var a := AudioStreamPlayer.new()
	a.stream = s
	a.volume_db = _db(volume)
	a.bus = _bus
	add_child(a)
	return a


static func _stream(ref: String, loop := false) -> AudioStream:
	var p := SFX.clip_ref_path(ref)
	if p == "" or not ResourceLoader.exists(p):
		return null
	var s: AudioStream = load(p)
	if loop and s is AudioStreamOggVorbis:
		s = s.duplicate()
		(s as AudioStreamOggVorbis).loop = true
	return s
