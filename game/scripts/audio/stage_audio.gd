extends Node
## Muziek en effecten van een stage, aangestuurd door Events (MusicController + AudioManager-aanroepen in het origineel,
## doc 5 §19, C/MusicController.c, S/Audio/Music/MusicUtility.c). Hangt onder ui.tscn; de eigenlijke spelers
## (Sfx, MusicPlayer) leven onder de root en overleven scènewissels.
## Volumes (lineair) zijn de AudioSource-volumes uit de scène (data/_hierarchy), zie de tabel in het eindverslag.

const SFX := preload("res://scripts/audio/sfx.gd")
const MUSIC := preload("res://scripts/audio/music_player.gd")
const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")

## Het origineel wisselt de muziek NIET bij een gewone stagebaas (alleen in de eindbaas-map, FianlBossCinematic -> PlayStageMusic).
## true = ook bij elke baas het bastrack spelen (zoals de opdracht letterlijk vroeg). [B]/[O]
const BOSS_MUSIC_ON_ANY_BOSS := false

const CHARACTER_THEME_CHANCE := 0.15     # GetMusicTrackToPlay: r < 0,15 -> themeSong van het personage [B]
const OTHER_POOL_CHANCE := 0.15          # r2 < 0,15 -> willekeurig uit tracksOther [B]

static var _rotation: Dictionary = {}    # map-naam -> volgende index (mapTrackRotation) [B]

var _gold := -1.0
var _silver := -1
var _ambience: AudioStreamPlayer = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Events.stage_started.connect(_on_stage_started)
	Events.boss_spawned.connect(_on_boss_spawned)
	Events.boss_defeated.connect(_on_boss_defeated)
	Events.final_swarm_started.connect(func() -> void: SFX.play_lin("SwarmFinal", 0.4))
	# LevelupAfter (0,6) speelt bij het SLUITEN van het level-up-venster: MyPlayer.OnLevelUp aan
	# LevelupScreen.A_LevelUpClose [B] -> scripts/player/player_levelup_fx.gd (niet meer hier bij player_level_up)
	Events.player_damaged.connect(func(_a: float, _s: String) -> void: SFX.play_lin("PlayerDamage", 0.45, 1.0, 0.05, 0.12))
	Events.gold_changed.connect(_on_gold_changed)
	Events.silver_changed.connect(_on_silver_changed)
	# AudioManager.PlayXp: AudioSource Xp (Xp2, toonhoogte 1,1, geen RandomSfx). AudioManager zit in AlwaysManagers
	# (DontDestroyOnLoad) en komt uit het hoofdmenu (level1): volume 0,23 (de kopie in level2 heeft 0,22 en verdwijnt)
	# [B] _hierarchy/level1/AlwaysManagers; gemeten 0,23 en altijd 1,1 [M] log_audio
	Events.xp_added.connect(func(_x: int) -> void: SFX.play_lin("Xp2", 0.23, 1.1, 0.0, 0.05))
	# Geen luisteraar op Events.enemy_damaged (Switch-test 5, G1: de lege _on_enemy_damaged kostte een aanroep per treffer).
	# Crit: het CritEffect (met zijn geluid: Crit 0,12, RandomSfx 0,9-1,1 / +-0,1, AudioSpamFilter, half 3D) speelt nu
	# scripts/fx/enemy_damage_fx.gd (EffectManager.OnEnemyDamage) [B]. De namaak speelde eerst 0,5 2D, daarna hier alleen
	# het geluid zonder beeld.
	# Geen treffer-geluid hier: dat maakt het treffer-effect van het wapen zelf (AttackHit / AudioSpamFilter.OnEnable ->
	# RandomSfx met enemyHitSfx, bv. Hit2 #2263 op GeneralProjectileHit) [B] prefab_audio.gd. Eerder speelde de namaak
	# Hit2 bij elke schade, ook bij wapens zonder treffer-effect (Aegis) [M] geluid_wapen Athena
	Events.portal_opened.connect(func() -> void: SFX.play_lin("PortalOpen", 0.5))
	# MapTitle/SfxStart (MapStart 0,5) speelt de HUD-titel zelf, 0,5 s na StartPlaying (hud.gd _update_title) [B]
	Events.pause_changed.connect(_on_pause_changed)
	Events.game_over.connect(_on_game_over)
	Events.player_died.connect(_on_player_died)
	_on_stage_started(Run.stage_index)


func _on_gold_changed(gold: float) -> void:
	if _gold >= 0.0 and gold > _gold:
		SFX.play_lin("gold", 0.23, 0.92, 0.0, 0.05)            # AudioManager.PlayGold: AudioSource Gold 0,23 (level1, zie Xp), toonhoogte 0,92 vast [B] [M] log_audio
	_gold = gold


func _on_silver_changed(silver: int) -> void:
	if _silver >= 0 and silver > _silver:
		SFX.play_lin("Silver", 0.45, 1.0, 0.04, 0.05)          # AudioManager.PlaySilver [B]
	_silver = silver


func _on_pause_changed(paused: bool) -> void:
	var mp := MUSIC.instance()
	if mp:
		mp.call("set_muffled", paused)
	if _ambience:
		_ambience.stream_paused = paused                       # Ambience/AudioPauser: Pause / UnPause [B]


## AmbienceController.Start: clip = MapData.ambience, Play [B]; de AudioSource in level2/Ambience: volume 0,35, 2D, lus,
## mixergroep GameAmbience [B] data/prefab_audio.json; gemeten Ambience_Forest 0,30-0,35 [M] log_audio. De namaak had
## geen omgevingsgeluid. (Crypte: OnDungeonStarted wisselt naar Ambience_Dungeon [B]; de namaak heeft nog geen crypte.)
func _start_ambience() -> void:
	var ref: String = str(Run.map_data().get("ambience", ""))
	var path := SFX.clip_ref_path(ref)
	var st: AudioStream = SFX.stream(path) if path != "" else null
	if st == null:
		if _ambience:
			_ambience.stop()
		return
	if "loop" in st:
		st.set("loop", true)
	if _ambience == null:
		_ambience = AudioStreamPlayer.new()
		_ambience.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(_ambience)
	if _ambience.stream == st and _ambience.playing:
		return
	_ambience.stream = st
	_ambience.volume_db = linear_to_db(0.35) + SFX.SFX_DB
	_ambience.bus = SFX.bus_for(path.get_file().get_basename())
	_ambience.stream_paused = false
	_ambience.play()
	SFX.log_play(path, linear_to_db(0.35), 1.0)


func _on_player_died() -> void:
	var mp := MUSIC.instance()
	if mp:
		mp.call("stop", 0.0)                                   # A_Died -> musicSource.Stop() [B]
	await get_tree().create_timer(0.1, true).timeout
	SFX.play_lin("DeathImpact", 0.5)                           # DeathScreen.PlayAudio na 0,1 s [B]


func _on_game_over(_victory: bool) -> void:
	pass


# ---------------------------------------------------------------- muziek kiezen

## GetMusicTrackToPlay (MusicUtility.c): het personage-thema, een willekeurig "Other"-nummer of de rotatie van de map.
func pick_track() -> Dictionary:
	var m: Dictionary = Run.map_data()
	# 1. eindbaas-map: bastrack (wordt pas gespeeld als de baas verschijnt)
	if Run.final_boss_stage:
		return Data.ref(m.get("bossTrack", ""))
	# 2. thema van het personage (15%)  [O] "of het personage nog nooit gespeeld is" kennen we niet (geen opslag)
	var theme: Dictionary = Data.ref(Run.character_data().get("themeSong", ""))
	if not theme.is_empty() and randf() < CHARACTER_THEME_CHANCE:
		return theme
	# 3. 15% een willekeurig nummer uit de "Other"-groep
	if randf() < OTHER_POOL_CHANCE:
		var others: Array = []
		for t in Data.all("MusicTrack"):
			if bool(t.get("isEnabled", true)) and bool(t.get("isInJukebox", false)) and bool(t.get("isInRandomPool", false)) and str(t.get("category", "")) == "Other":
				others.append(t)
		if not others.is_empty():
			return others[randi() % others.size()]
	# 4. rotatie per map vanaf een willekeurige beginindex, eerste nummer dat bij de stage past
	var refs: Array = m.get("musicTracks", [])
	var tracks: Array = []
	for r in refs:
		var t := Data.ref(r)
		if not t.is_empty():
			tracks.append(t)
	if tracks.is_empty():
		return {}
	var idx: int = _rotation.get(Run.map_name, randi() % tracks.size())
	var chosen: Dictionary = tracks[idx % tracks.size()]
	for k in 101:
		var c: Dictionary = tracks[(idx + k) % tracks.size()]
		if Run.stage_index <= int(c.get("maxStageCompatibility", 999)):
			chosen = c
			idx = idx + k
			break
	_rotation[Run.map_name] = (idx + 1) % tracks.size()
	return chosen


func _on_stage_started(_i: int) -> void:
	_gold = -1.0
	_silver = -1
	_start_ambience()
	var mp := MUSIC.instance()
	if mp == null:
		return
	mp.call("set_volume_mult", 1.0)
	mp.call("set_muffled", false)
	if Run.final_boss_stage:
		return              # FianlBossCinematic start de muziek zelf (hier: bij de baas)
	var t := pick_track()
	if not t.is_empty():
		mp.call("play_track", t, 1.5)


func _on_boss_spawned(_boss: Node) -> void:
	SFX.play_lin("BossSpawned", 0.4)
	if not (Run.final_boss_stage or BOSS_MUSIC_ON_ANY_BOSS):
		return
	var mp := MUSIC.instance()
	var t := Data.ref(Run.map_data().get("bossTrack", ""))
	if mp and not t.is_empty():
		mp.call("play_track", t, 1.0)


func _on_boss_defeated(_final: bool) -> void:
	pass
