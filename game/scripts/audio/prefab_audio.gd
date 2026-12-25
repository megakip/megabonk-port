extends RefCounted
## Het geluid dat een prefab maakt als hij aan gaat (AudioSource met playOnAwake, RandomSfx en AudioSpamFilter), met de
## 3D-afzwakking van Unity. Data: data/prefab_audio.json (scripts/mb_prefab_audio.py: alle AudioSources van de
## prefabs en scènes, met rolloff, min/max, spatialBlend en de eigen rolloff-curve) [B].
## Regels uit de code [B]:
##  - AudioSpamFilter.OnEnable (per GameObject-naam, gedeeld): binnen spamDelay na de vorige keer stil; anders volume x
##    FindVolumeMultiplier = lerp(minVolumeMultiplier, 1, OutCirc((interval - minInterval) / (maxInterval - minInterval)))
##    (1 bij interval >= maxInterval; minInterval = overrideMinInterval of anders spamDelay) en RandomSfx.Play;
##  - RandomSfx.Play: willekeurige klank uit sounds, toonhoogte minPitch..maxPitch, volume = basis x mult x (1 +- rv);
##    RandomSfx.Awake (playOnAwake) doet dat één keer per object; een object uit de pool speelt daarna opnieuw met
##    dezelfde keuze (AudioSource.playOnAwake) [A];
##  - 3D: luisteraar = de camera (PlayerCamera) [M] log_audio; logaritmisch min / afstand (tot max), lineair, of de eigen
##    curve over afstand / max; daarna lerp(1, afzwakking, spatialBlend). Links/rechts (panning) niet [A].
## Het log van de meter (log_audio) krijgt het volume van de AudioSource zelf, zonder afzwakking, zoals AudioLog.cs.
## Stemmen (19-10, Switch-test 4): een losse klank aan een object krijgt een _Voice uit een pool (hergebruikt: niet per
## klank new + queue_free), de 16-bit PCM-wav als die er is (SFX.stream_one) en telt mee voor de 32 echte stemmen van
## Unity (SFX.voice_claim; een lus ook, maar die wordt niet virtueel).

## Switch-test 5 (24-10, stap G1): minder rekenwerk per klank. (1) Wat een sleutel (UnityFx-prefab) aan klank kan maken,
## komt uit statische data (AttackHit, AttackMuzzle, bronnen) en wordt per sleutel één keer afgeleid (`_info`), niet bij elke
## start opnieuw: on_play kreeg 7800 aanroepen in 30 s speeltijd (stage3_laat), 56 % door het spamfilter weggegooid, en deed
## elke keer 2 x Data.component (9 x replace) plus split, find en substr. (2) Een 2D-stem (spatialBlend 0: volume altijd het
## basisvolume) heeft na de start geen _process meer; een 3D-stem zet zijn volume alleen als het verandert. (3) Alleen
## LOW_END (Switch en `-- --low-end`): een 3D-stem rekent zijn afzwakking en de aan/uit-controle om het
## Quality "voice_3d_every"-de beeld na (4), elke stem in een andere beurt. Alles hier is getrouw behalve (3) [A].

const SFX := preload("res://scripts/audio/sfx.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): klank
const QUALITY := preload("res://scripts/core/quality.gd")      # voice_3d_every (G1)
const FILE := "res://data/prefab_audio.json"
const UNITY_FX_INSTANCE := preload("res://scripts/fx/unity_fx_instance.gd")
const ENEMY_SPAWN := "GameObject:EnemySpawnFx@sharedassets2.assets#616"
const CRIT := "GameObject:CritEffect@sharedassets2.assets#557"
const FOOTSTEP := "GameObject:FootstepFx@sharedassets2.assets#562"
const SPEED_DRIVEN := ["Boulder"]     # lus-volume door eigen code op snelheid (zie attach_root)

## Wat per sleutel is afgeleid (`_kinfo[sleutel]`, een Array met deze indexen).
const K_NOOP := 0       # bool: on_play doet niets (scène-object of geen treffer-effect en geen bron die kan klinken)
const K_SKIP := 1       # bool: scène-object (level*): hun geluid speelt de eigen code
const K_ISHIT := 2      # bool: AttackHit aanwezig (treffer-effect: _hit_play)
const K_AH := 3         # Dictionary: AttackHit
const K_AM := 4         # Dictionary: AttackMuzzle ({} = geen mondingsvuur)
const K_ID := 5         # String: de sleutel zonder "|Kind" (voor _muzzle_last)
const K_RECS := 6       # Array: een bron-record (R_*) per bron van sources_for(sleutel)
const K_SRC := 7        # Array: de records die on_play kan laten klinken (statisch gefilterd; zie _make_info)
const K_HIT := 8        # Array: het treffer-record (H_*) voor _hit_play, [] zonder bron
## Een bron-record (`_src_rec`): alles wat _activate uit de bron afleidt, één keer.
const R_E := 0
const R_LIVE := 1       # enabled en active
const R_AWAKE := 2
const R_SPAM := 3       # AudioSpamFilter aanwezig
const R_PLAY := 4       # RandomSfx.playOnAwake
const R_LOOP := 5
const R_SRC := 6        # str(src)
const R_HASRND := 7     # RandomSfx aanwezig
const R_VOL := 8
const R_PITCH := 9
const R_CLIP := 10
const R_POOL := 11      # RandomSfx.sounds
const R_ID := 12        # _go_name (sleutel van het spamfilter)
const R_DELAY := 13
const R_MIN_I := 14
const R_MAX_I := 15
const R_MIN_M := 16
const R_RV := 17
const R_MINP := 18
const R_MAXP := 19
const R_NOPATH := 20    # de bron zit op de root (path leeg)
## Het treffer-record (`_hit_rec`) voor _hit_play: de eerste bron op de root met RandomSfx.
const H_E := 0
const H_SPAM := 1
const H_ID := 2
const H_DELAY := 3
const H_MIN_I := 4
const H_MAX_I := 5
const H_MIN_M := 6
const H_NM := 7         # root_name (sleutel van _hit_clip)
const H_POOL0 := 8      # sounds[0] of ""
const H_VOL := 9
const H_RV := 10
const H_MINP := 11
const H_MAXP := 12
const H_ENEMY := 13     # AttackHit.enemyHitSfx (of null)
const H_WALL := 14      # AttackHit.wallHitSfx (of null)

static var _kinfo: Dictionary = {}         # sleutel -> Array (K_*)
static var _every := 0                      # voice_3d_every (0 = nog niet gelezen)
static var _phase_ctr := 0                  # verdeelt de beurten van de 3D-stemmen over de beelden
static var _by_root: Dictionary = {}
static var _by_name: Dictionary = {}       # "bestand/naam" en "naam" -> root-sleutel
static var _spam: Dictionary = {}          # GameObject-naam -> [unmuteTime, lastPlayedTime]
static var _muzzle_last: Dictionary = {}   # mondingsvuur-naam -> lastPlayedTime (AttackMuzzle)
## Aan tijdens een uitbetaling in LateUpdate (TryPopDamage van Banana en Axe): AudioLog.cs draait ook in LateUpdate en
## ziet zo'n klank pas het beeld erna. Alleen het meter-log wacht dan een beeld; de klank zelf start meteen [M] geluid_wapen
## Ogre (eerste klap van een bijl soms +1, origineel altijd +2 beelden na de worp).
static var late_update := false
## Gezet rond een effect dat in Update ontstaat (inslag van de sluipschutter, ProjectileSniper.MyUpdate): AudioLog logt
## die klank in hetzelfde beeld; zonder deze vlag logt de namaak hem pas in de _process van het beeld erna [M] geluid_wapen Bush.
static var same_frame := false
static var _loaded := false
const VOICE_POOL_MAX := 64                    # zoveel vrije _Voice-nodes bewaren
static var _free_voices: Array = []
static var _self_script: Script = null


## voice_3d_every (Quality, LOW_END 4, pc 1) één keer lezen.
static func _voice_every() -> int:
	if _every <= 0:
		_every = maxi(int(QUALITY.value("voice_3d_every", 1)), 1)
	return _every


## Een stem (nieuw of uit de pool) klaarzetten voor een nieuwe klank: de afzwakking wordt bij de eerste beurt opnieuw
## afgeleid (d3 -1), het laatst gezette volume vergeten, en de beurt om het every-de beeld (alleen LOW_END) gekozen.
static func _voice_fresh(v: _Voice) -> void:
	v.d3 = -1
	v.vdb = NAN
	var ev := _voice_every()
	v.every = ev
	v.skip = 0
	if ev > 1:
		_phase_ctr = (_phase_ctr + 1) % ev
		v.stagger = _phase_ctr


## Een vrije _Voice voor een losse klank (uit de pool, anders nieuw); _park() zet hem terug.
static func _take_voice() -> _Voice:
	while not _free_voices.is_empty():
		var c: Variant = _free_voices.pop_back()
		if is_instance_valid(c) and not (c as Node).is_inside_tree():
			var v: _Voice = c
			v.parked = false
			v.set_process(true)
			_voice_fresh(v)
			return v
	if _self_script == null:
		_self_script = load("res://scripts/audio/prefab_audio.gd")
	var nv := _Voice.new()
	nv.pa = _self_script
	nv.db_off = SFX.SFX_DB
	nv.sfx = SFX
	nv.one_shot = true
	nv.pooled = true
	_voice_fresh(nv)
	return nv


## Afsluiten (sfx.gd, UnityFx.clear_all): de vrije stemmen echt weg.
static func clear_voices() -> void:
	for c in _free_voices:
		if is_instance_valid(c) and not (c as Node).is_inside_tree():
			(c as Node).free()
	_free_voices.clear()


static func _voice_free(v: _Voice) -> void:
	if _free_voices.size() < VOICE_POOL_MAX:
		_free_voices.append(v)
	else:
		v.queue_free()


static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	var d: Variant = Data.json_copy(FILE)
	if not (d is Dictionary):
		return
	_by_root = d.get("by_root", {})
	for k in _by_root:
		var s := str(k)
		var at := s.find("@")
		var hash := s.rfind("#")
		if not s.begins_with("GameObject:") or at < 0 or hash < at:
			continue
		var nm := s.substr(11, at - 11)
		var file := s.substr(at + 1, hash - at - 1)
		_by_name[file + "/" + nm] = s
		if not _by_name.has(nm):
			_by_name[nm] = s


## De AudioSources van een UnityFx-sleutel ("GameObject:Naam@bestand#id", een naam, of res://.../<bestand>/<Naam>.json,
## met "|Kind" = alleen die node, "|-Kind" = zonder die node).
static func sources_for(key: String) -> Array:
	_load()
	var base := key
	var sel := ""
	var bar := key.find("|")
	if bar >= 0:
		base = key.substr(0, bar)
		sel = key.substr(bar + 1)
	var rk := ""
	if base.begins_with("res://"):
		rk = _by_name.get(base.get_base_dir().get_file() + "/" + base.get_file().get_basename(), "")
	elif _by_root.has(base):
		rk = base
	elif base.begins_with("GameObject:") and base.contains("@"):
		rk = _by_name.get(base.substr(11, base.find("@") - 11), "")
	else:
		rk = _by_name.get(base, "")
	var all: Array = _by_root.get(rk, [])
	if sel == "":
		return all
	var out := []
	var excl := sel.begins_with("-")
	var nm := sel.substr(1) if excl else sel
	for e in all:
		var p := str(e.get("path", ""))
		var parts := p.split("/")
		var hit := parts.has(nm) or str(e.get("root_name", "")) == nm
		if hit != excl:
			out.append(e)
	return out


## UnityFx.spawn/attach: het effect gaat aan. Scène-objecten (level*) slaan we over: hun geluid speelt de eigen code.
static func on_play(key: String, node: Node3D, opts: Dictionary = {}) -> void:
	if not PERF_LOG.sys_on:                  # [perf sys] meetpunt (24-10): klanken starten
		_on_play(key, node, opts)
		return
	var pk := PERF_LOG.sys_in(PERF_LOG.S_KLANK)
	_on_play(key, node, opts)
	PERF_LOG.sys_out(pk)


static func _on_play(key: String, node: Node3D, opts: Dictionary) -> void:
	var ki: Array
	var kv: Variant = _kinfo.get(key)
	if kv == null:
		ki = _make_info(key)
	else:
		ki = kv
	if ki[K_NOOP]:
		return                                    # scène-object (level*), of niets dat kan klinken
	if not opts.is_empty() and bool(opts.get("silent", false)):
		return                                    # de code van het spel zet de klank meteen weer uit (PoisonFlask)
	if ki[K_ISHIT]:
		_hit_play(ki, node, Vector3.ZERO, opts)
		return
	var pos := node.global_position
	for r in ki[K_SRC]:                           # mondingsvuur: RandomSfx via play_muzzle (AttackMuzzle.Play), zie _make_info
		_activate_rec(r, node, pos)


## Zelfde zonder beeld (het treffer-effect is niet omgezet).
static func on_play_at(key: String, pos: Vector3, opts: Dictionary = {}) -> void:
	var ki: Array
	var kv: Variant = _kinfo.get(key)
	if kv == null:
		ki = _make_info(key)
	else:
		ki = kv
	if ki[K_ISHIT]:
		_hit_play(ki, null, pos, opts)


## FX1 (25-10, alleen LOW_END; UnityFx._tok_try): de klank van on_play voor een effect dat geen instantie krijgt (een teken
## boven het LOW_END-plafond, of een lege omzetting bij Particle Opacity 0), los op de plek: dezelfde regels en dezelfde
## volgorde van toevalsworpen als on_play, maar zonder node. Verschil [A]: RandomSfx kiest elke keer opnieuw (geen keuze op het
## object, meta pa_rand), een lus speelt niet, en de klank volgt niets en stopt niet als het effect zou stoppen.
static func on_play_pos(key: String, pos: Vector3, opts: Dictionary = {}) -> void:
	if not PERF_LOG.sys_on:                  # [perf sys] meetpunt: klank, zoals on_play
		_on_play_pos(key, pos, opts)
		return
	var pk := PERF_LOG.sys_in(PERF_LOG.S_KLANK)
	_on_play_pos(key, pos, opts)
	PERF_LOG.sys_out(pk)


static func _on_play_pos(key: String, pos: Vector3, opts: Dictionary) -> void:
	var ki := _info(key)
	if ki[K_NOOP]:
		return
	if not opts.is_empty() and bool(opts.get("silent", false)):
		return
	if ki[K_ISHIT]:
		_hit_play(ki, null, pos, opts)
		return
	for r in ki[K_SRC]:
		_activate_rec(r, null, pos)


## Alles wat on_play, on_play_at, play_muzzle en play_root van een sleutel nodig hebben, één keer afgeleid (G1, 24-10).
## De data (Data.component, sources_for) verandert tijdens een run niet. Zelfde regels als eerst, in dezelfde volgorde;
## alleen de bronnen die niet kunnen klinken vallen vooraf af (K_SRC, voor on_play: de node bestaat altijd):
##  - niet enabled of niet active: _activate deed niets;
##  - mondingsvuur (AttackMuzzle) zonder playOnAwake (awake): dat speelt play_muzzle;
##  - geen playOnAwake, geen AudioSpamFilter en geen RandomSfx.playOnAwake: _activate deed niets;
##  - een lus zonder playOnAwake: _activate deed niets (node bestaat).
static func _make_info(key: String) -> Array:
	var ah := _attack_hit(key)
	var am := _component(key, "AttackMuzzle")
	var all := sources_for(key)
	var skip := key.contains("/level") or key.contains("@level")
	var recs: Array = []
	var src: Array = []
	var hit: Array = []
	var muzzle := not am.is_empty()
	for e in all:
		var r := _src_rec(e)
		recs.append(r)
		if not bool(r[R_LIVE]):
			continue
		if muzzle and not bool(r[R_AWAKE]):
			continue
		if not (bool(r[R_AWAKE]) or bool(r[R_SPAM]) or bool(r[R_PLAY])):
			continue
		if bool(r[R_LOOP]) and not bool(r[R_AWAKE]):
			continue
		src.append(r)
	if not ah.is_empty():
		for e in all:
			if str(e.get("path", "")) != "" or not (e.get("random") is Dictionary):
				continue
			hit = _hit_rec(e, ah)
			break
	var ki: Array = [skip or (ah.is_empty() and src.is_empty()), skip, not ah.is_empty(), ah, am, key.split("|")[0], recs, src, hit]
	_kinfo[key] = ki
	return ki


## Een bron (AudioSource) als record: de waarden die _activate uit de dictionary haalt, één keer (R_*).
static func _src_rec(e: Dictionary) -> Array:
	var rnd: Dictionary = e.get("random", {}) if e.get("random") is Dictionary else {}
	var spam: Dictionary = e.get("spam", {}) if e.get("spam") is Dictionary else {}
	var delay := float(spam.get("delay", 0.06))
	var min_i := float(spam.get("override_min", 0.0))
	if min_i <= 0.0:
		min_i = delay
	var pool: Array = rnd.get("sounds", [])
	return [e, bool(e.get("enabled", true)) and bool(e.get("active", true)), bool(e.get("awake", false)), not spam.is_empty(),
		bool(rnd.get("play_on_awake", false)), bool(e.get("loop", false)), str(e.get("src", "")), not rnd.is_empty(),
		float(e.get("vol", 1.0)), float(e.get("pitch", 1.0)), str(e.get("clip", "")) if e.get("clip") != null else "", pool,
		_go_name(e), delay, min_i, float(spam.get("max_interval", 0.4)), float(spam.get("min_mult", 0.5)),
		float(rnd.get("random_volume", 0.0)), float(rnd.get("min_pitch", 1.0)), float(rnd.get("max_pitch", 1.0)),
		str(e.get("path", "")) == ""]


## Het treffer-record (H_*) van de eerste bron op de root met RandomSfx (zie _hit_play).
static func _hit_rec(e: Dictionary, ah: Dictionary) -> Array:
	var rnd: Dictionary = e["random"]
	var spam: Dictionary = e.get("spam", {}) if e.get("spam") is Dictionary else {}
	var delay := float(spam.get("delay", 0.06))
	var min_i := float(spam.get("override_min", 0.0))
	if min_i <= 0.0:
		min_i = delay
	var pool: Array = rnd.get("sounds", [])
	return [e, not spam.is_empty(), _go_name(e), delay, min_i, float(spam.get("max_interval", 0.4)), float(spam.get("min_mult", 0.5)),
		str(e.get("root_name", "")), str(pool[0]) if not pool.is_empty() else "", float(e.get("vol", 1.0)),
		float(rnd.get("random_volume", 0.0)), float(rnd.get("min_pitch", 1.0)), float(rnd.get("max_pitch", 1.0)),
		ah.get("enemyHitSfx"), ah.get("wallHitSfx")]


## De staat van het spamfilter van een GameObject-naam: [unmuteTime, lastPlayedTime]; wordt ter plekke bijgewerkt.
static func _spam_st(id: String) -> Array:
	var st: Variant = _spam.get(id)
	if st == null:
		st = [-INF, 0.0]
		_spam[id] = st
	return st


static var _hit_clip: Dictionary = {}       # treffer-prefab -> RandomSfx.sounds[0] (blijft staan tussen keren)

## Het treffer-effect gaat aan (pool: SetActive(true)) en AttackHit.Play(hitEnemy, useSfx) [B]:
##  1. AudioSpamFilter.OnEnable: binnen spamDelay stil (de AudioSource gaat uit, dus ook stap 2 niet); anders
##     RandomSfx.Play x FindVolumeMultiplier met de klank die nog in sounds[0] staat;
##  2. useSfx: sounds[0] = hitEnemy ? enemyHitSfx : wallHitSfx en RandomSfx.Play x 1 (zelfde AudioSource: die klank
##     vervangt die van stap 1). GeneralProjectileHit: Hit2 / Hit1, 0,12 x (0,6-1,4), toonhoogte 0,9-1,2;
##     BoneProjectileHit: retro_bone 0,35 [B].
## Met node: de klank hangt eraan en speelt op zijn plek; zonder node op pos.
static func _hit_play(ki: Array, node: Node3D, pos: Vector3, opts: Dictionary) -> void:
	var h: Array = ki[K_HIT]
	if h.is_empty():
		return
	var spam: bool = h[H_SPAM]
	var mult := 1.0
	if spam:
		var now: float = MyTime.time
		var st := _spam_st(h[H_ID])
		if now < float(st[0]):
			return
		var interval := now - float(st[1])
		st[0] = now + float(h[H_DELAY])
		st[1] = now
		mult = volume_multiplier(h[H_MIN_I], h[H_MAX_I], interval, h[H_MIN_M])
	var nm: String = h[H_NM]
	var clip: String = str(_hit_clip.get(nm, h[H_POOL0]))
	if opts.is_empty() or bool(opts.get("use_sfx", true)):
		var c: Variant = h[H_ENEMY] if (opts.is_empty() or bool(opts.get("hit_enemy", true))) else h[H_WALL]
		if c != null:
			clip = str(c)
			_hit_clip[nm] = clip
		mult = 1.0
	elif not spam:
		return
	var rv: float = h[H_RV]
	var vol: float = float(h[H_VOL]) * mult * (1.0 + randf_range(-rv, rv))
	var pitch := randf_range(float(h[H_MINP]), float(h[H_MAXP]))
	var path := SFX.clip_ref_path(clip)
	if path != "":
		_one_shot(h[H_E], node, pos if node == null else node.global_position, path, vol, pitch)


## AttackMuzzle.Play [B]: hooguit één keer per minAudioCooldown (0,06 s) per mondingsvuur RandomSfx.Play x
## volumeMultiplier (1, of bij een salvo FindVolumeMultiplier(fixedDeltaTime, maxInterval, burstInterval,
## minVolumeMultiplier) uit AttackMuzzle.Set). Los van het beeld: de namaak sloeg het geluid over als het effect niet
## omgezet is (Revolver, Sniper) [M] geluid_wapen.
static func play_muzzle(key: String, pos: Vector3, burst_interval := -1.0) -> void:
	if not PERF_LOG.sys_on:                  # [perf sys] meetpunt (24-10)
		_play_muzzle(key, pos, burst_interval)
		return
	var pk := PERF_LOG.sys_in(PERF_LOG.S_KLANK)
	_play_muzzle(key, pos, burst_interval)
	PERF_LOG.sys_out(pk)


static func _play_muzzle(key: String, pos: Vector3, burst_interval: float) -> void:
	var ki: Array
	var kv: Variant = _kinfo.get(key)
	if kv == null:
		ki = _make_info(key)
	else:
		ki = kv
	var am: Dictionary = ki[K_AM]
	if am.is_empty():
		return
	var id: String = ki[K_ID]
	var now: float = MyTime.time
	if now < float(_muzzle_last.get(id, -INF)) + float(am.get("minAudioCooldown", 0.06)):
		return
	_muzzle_last[id] = now
	var mult := 1.0
	if burst_interval >= 0.0:
		mult = volume_multiplier(0.02, float(am.get("maxInterval", 0.4)), burst_interval, float(am.get("minVolumeMultiplier", 0.5)))
	for r in ki[K_RECS]:
		var pool: Array = r[R_POOL]
		if not bool(r[R_NOPATH]) or pool.is_empty():
			continue
		# AudioSource uit in het prefab (FireballMuzzle): RandomSfx.Play -> AudioSource.Play doet dan niets [B]; de namaak
		# speelde het toch (7 x retro_shoot_fireball3, het origineel 0) [M] geluid_wapen Fox
		if not bool(r[R_LIVE]):
			continue
		var rv: float = r[R_RV]
		var vol: float = float(r[R_VOL]) * mult * (1.0 + randf_range(-rv, rv))
		var path := SFX.clip_ref_path(str(pool[randi() % pool.size()]))
		if path != "":
			SFX.play_path_logged(path, vol * gain(r[R_E], pos), randf_range(float(r[R_MINP]), float(r[R_MAXP])), vol)


static func _component(key: String, cls: String) -> Dictionary:
	var base := key.split("|")[0]
	var nm := ""
	if base.begins_with("GameObject:") and base.contains("@"):
		nm = base.substr(11, base.find("@") - 11)
	elif base.begins_with("res://"):
		nm = base.get_file().get_basename()
	else:
		nm = base
	if nm == "":
		return {}
	var d: Variant = Data.component(cls, nm)
	return d if d is Dictionary else {}


static func _attack_hit(key: String) -> Dictionary:
	var base := key.split("|")[0]
	var nm := ""
	if base.begins_with("GameObject:") and base.contains("@"):
		nm = base.substr(11, base.find("@") - 11)
	elif base.begins_with("res://"):
		nm = base.get_file().get_basename()
	else:
		nm = base
	if nm == "":
		return {}
	var d: Variant = Data.component("AttackHit", nm)
	return d if d is Dictionary else {}


## Een prefab op een plek "aanzetten" zonder beeld (EnemySpawnFx, CritEffect, FootstepFx).
## sounds: vervangt RandomSfx.sounds (voetstappen: de klanken van het personage).
static func play_root(root: String, pos: Vector3, sounds: Array = []) -> void:
	for r in _info(root)[K_RECS]:
		_activate_rec(r, null, pos, sounds)


## De afgeleide gegevens van een sleutel (zie _make_info).
static func _info(key: String) -> Array:
	var kv: Variant = _kinfo.get(key)
	if kv == null:
		return _make_info(key)
	return kv


## Een geplaatst prefab of scène-object (map, menu): de AudioSources die bij het laden aan gaan (playOnAwake, actief).
## Alleen de lussen (fakkel, Dksong van de apenkooi, rollende kei), aan de node van hun eigen pad. Losse klanken bij het
## laden van de map slaan we over: in het origineel spelen ze tijdens het laden, ver van de luisteraar [A].
static func attach_root(root: String, inst: Node3D) -> void:
	for e in sources_for(root):
		if not bool(e.get("loop", false)):
			continue
		# Boulder.Update: volume = clamp((snelheid - 2) / 18) x 0,85, stil (Stop) als hij niet rolt [B]; de keien van de
		# namaak rollen (nog) niet, dus stil
		if str(e.get("root_name", "")) in SPEED_DRIVEN:
			continue
		var at: Node3D = inst
		var p := str(e.get("path", ""))
		if p != "":
			var n := inst.get_node_or_null(NodePath(p))
			if n is Node3D:
				at = n
		_activate(e, at, at.global_position)


## GameObject.SetActive(true) op een kind dat in de prefab uit staat (ProjectileAxe.TryInit: sfxLoop "SpinAudio" bij het
## eerste projectiel) [B]: zijn geluid speelt aan node (lus volgt de node).
static func start_child(key: String, node: Node3D, child: String) -> void:
	for e in sources_for(key):
		var p := str(e.get("path", ""))
		if p == child or p.begins_with(child + "/"):
			var e2: Dictionary = e.duplicate()
			e2["active"] = true
			_activate(e2, node, node.global_position)


## AudioSource.Play() van kind `child` (pad precies `child`) uit de code van het spel, voor een bron met playOnAwake onwaar
## (ChargeShrine audioStart / audioAbort / audioComplete) [B]: los op pos uit de pool, met volume en toonhoogte van de
## AudioSource en de afzwakking op pos. Geen node erbij: de klank speelt door in een pauze (geen AudioPauser op die
## bronnen) en ruimt zichzelf op. activate: het GameObject gaat net aan, dus "uit in het prefab" telt niet.
static func play_child_once(key: String, child: String, pos: Vector3, activate := false) -> void:
	for e in sources_for(key):
		if str(e.get("path", "")) != child or not (bool(e.get("enabled", true)) and (activate or bool(e.get("active", true)))):
			continue
		var path := SFX.clip_ref_path(str(e.get("clip", "")) if e.get("clip") != null else "")
		if path != "":
			_one_shot(e, null, pos, path, float(e.get("vol", 1.0)), float(e.get("pitch", 1.0)))


## audioLoop.volume / pitch zetten en Play() (ChargeShrine.OnTriggerEnter) [B]: de lus van kind `child` aan node (volgt de
## node, pauzeert met de boom, stopt als de node uit gaat). Geeft de stem terug (null zonder klank); Stop() = stop().
static func start_child_loop(key: String, node: Node3D, child: String, vol: float, pitch: float) -> AudioStreamPlayer:
	if node == null:
		return null
	for e in sources_for(key):
		if str(e.get("path", "")) != child:
			continue
		var path := SFX.clip_ref_path(str(e.get("clip", "")) if e.get("clip") != null else "")
		if path == "":
			return null
		_start_loop(e, node, path, vol, pitch)
		return node.get_node_or_null(NodePath(("pa_loop_" + str(e.get("src", ""))).validate_node_name())) as AudioStreamPlayer
	return null


## Een scène-object (data/_hierarchy/<bestand>/<naam>) dat als .tscn is geladen: root = bestand + "/" + naam.
static func attach_scene(file: String, inst: Node3D) -> void:
	_load()
	var rk: String = _by_name.get(file + "/" + str(inst.name), "")
	if rk != "":
		attach_root(rk, inst)


## Het GameObject gaat aan [B]: RandomSfx.Awake (eerste keer, als playOnAwake) speelt willekeurig; AudioSpamFilter.OnEnable
## (alle 87 hebben een RandomSfx) dempt of speelt RandomSfx.Play x mult, ook als de AudioSource zelf geen playOnAwake
## heeft (het treffer-effect GeneralProjectileHit, de gifontploffing); daarna speelt een AudioSource met playOnAwake.
## Op dezelfde AudioSource klinkt dat als één klank.
static func _activate(e: Dictionary, node: Node3D, pos: Vector3, sounds: Array = []) -> void:
	_activate_rec(_src_rec(e), node, pos, sounds)


## _activate op een bron-record (R_*, zie _src_rec): dezelfde regels, dezelfde volgorde van toevalsworpen. `first` (het object
## heeft deze bron nog niet gespeeld) wordt alleen opgezocht als het meetelt.
static func _activate_rec(r: Array, node: Node3D, pos: Vector3, sounds: Array = []) -> void:
	if not r[R_LIVE]:
		return
	var awake: bool = r[R_AWAKE]
	var has_spam: bool = r[R_SPAM]
	if not (awake or has_spam or (bool(r[R_PLAY]) and (node == null or not (node.get_meta("pa_rand", {}) as Dictionary).has(r[R_SRC])))):
		return
	var is_loop: bool = r[R_LOOP]
	if is_loop and (node == null or not awake):
		return
	var has_rnd: bool = r[R_HASRND]
	var vol: float = r[R_VOL]
	var pitch: float = r[R_PITCH]
	var clip: String = r[R_CLIP]
	var pool: Array = sounds if not sounds.is_empty() else r[R_POOL]
	if has_spam:
		var now: float = MyTime.time
		var st := _spam_st(r[R_ID])
		if now < float(st[0]):
			return                                            # AudioSource uit: stil
		var interval := now - float(st[1])
		st[0] = now + float(r[R_DELAY])
		st[1] = now
		if not has_rnd or pool.is_empty():
			if clip == "":
				return
		else:
			var mult := volume_multiplier(r[R_MIN_I], r[R_MAX_I], interval, r[R_MIN_M])
			var rv: float = r[R_RV]
			clip = str(pool[randi() % pool.size()])
			vol *= mult * (1.0 + randf_range(-rv, rv))
			pitch = randf_range(float(r[R_MINP]), float(r[R_MAXP]))
	elif has_rnd and not pool.is_empty():
		# RandomSfx.Awake: één keer per object; uit de pool opnieuw met dezelfde keuze [A]
		var memo: Dictionary = node.get_meta("pa_rand", {}) if node else {}
		var mk: String = r[R_SRC]
		if memo.has(mk):
			var m: Array = memo[mk]
			clip = m[0]
			vol = m[1]
			pitch = m[2]
		else:
			var rv2: float = r[R_RV]
			clip = str(pool[randi() % pool.size()])
			vol *= 1.0 + randf_range(-rv2, rv2)
			pitch = randf_range(float(r[R_MINP]), float(r[R_MAXP]))
			if node:
				memo[mk] = [clip, vol, pitch]
				node.set_meta("pa_rand", memo)
	if clip == "" or vol <= 0.0:
		return
	var path := SFX.clip_ref_path(clip)
	if path == "":
		return
	if is_loop:
		_start_loop(r[R_E], node, path, vol, pitch)
		return
	_one_shot(r[R_E], node, pos, path, vol, pitch)


## Eén klank van AudioSource e: zonder node los op pos; met node aan het object. Unity stopt een AudioSource als zijn
## GameObject uit gaat (SetActive(false), terug in de pool) [B]. Een projectiel dat in hetzelfde beeld raakt, maakt dus
## geen hoorbaar schietgeluid [M] log_audio geluid_wapen (Fox: 0 schoten gelogd, wel 7 ontploffingen); de afzwakking
## volgt het object elk beeld.
static func _one_shot(e: Dictionary, node: Node3D, pos: Vector3, path: String, vol: float, pitch: float) -> void:
	if node == null:
		SFX.play_path_logged(path, vol * gain(e, pos), pitch, vol)
		return
	var st: AudioStream = SFX.stream_one(path)
	if st == null:
		return
	var g := gain(e, pos)
	var v := _take_voice()
	v.stream = st
	v.e = e
	v.base = vol
	v.pitch_scale = maxf(pitch, 0.01)
	v.bus = SFX.bus_for_path(path)
	v.log_path = path
	v.log_after_frame = Engine.get_process_frames() if late_update else -1
	v.restart_path = ""
	v.volume_db = linear_to_db(maxf(vol * g, 0.0001)) + SFX.SFX_DB
	if not SFX.voice_claim(v, db_to_linear(v.volume_db)):
		# virtueel (meer dan 32 stemmen): niet mengen, wel loggen zoals een virtuele AudioSource [A]
		SFX.log_play(path, linear_to_db(maxf(vol, 0.0001)), v.pitch_scale)
		_voice_free(v)
		return
	node.add_child(v)
	v.play()
	if same_frame:
		v.log_same_frame()


## RandomSfx.Play(0, 1) of AudioSource.Play uit de code van het spel [B] (AegisAttack.shieldRegenSfx bij RegenShield en
## bij elke nieuwe lading, shieldUseSfx bij UseShield; PlayerShieldEffects shieldChargeSfx / shieldBreakSfx). Met een
## RandomSfx: willekeurige klank uit sounds, volume AudioSource x (1 +- randomVolume), toonhoogte min-max; zonder: klank,
## volume en toonhoogte van de AudioSource. Aan de node, een AudioSource per bron: Play() begint hem opnieuw, dus twee keer
## in hetzelfde beeld klinkt als een klank (twee blokken tegelijk: een AegisUse) [M] log_audio. child: pad van het kind
## ("" = de root). activate: het GameObject gaat net aan (SetActive(true), PlayerEffects.OnFlexReady), dus "uit in het
## prefab" telt niet.
static func play_source(key: String, node: Node3D, child := "", activate := false) -> void:
	for e in sources_for(key):
		if str(e.get("path", "")) != child:
			continue
		if not (bool(e.get("enabled", true)) and (activate or bool(e.get("active", true)))):
			continue
		var rnd: Dictionary = e.get("random", {}) if e.get("random") is Dictionary else {}
		var pool: Array = rnd.get("sounds", [])
		var clip := str(pool[randi() % pool.size()]) if not pool.is_empty() else (str(e.get("clip", "")) if e.get("clip") != null else "")
		if clip == "":
			continue
		var rv := float(rnd.get("random_volume", 0.0))
		var vol := float(e.get("vol", 1.0)) * (1.0 + randf_range(-rv, rv))
		var pitch := randf_range(float(rnd.get("min_pitch", 1.0)), float(rnd.get("max_pitch", 1.0))) if not rnd.is_empty() else float(e.get("pitch", 1.0))
		var path := SFX.clip_ref_path(clip)
		if path == "":
			continue
		if node == null:
			SFX.play_path_logged(path, vol * gain(e, Vector3.ZERO), pitch, vol)
			continue
		var st: AudioStream = SFX.stream_one(path)
		if st == null:
			continue
		var nm := ("pa_src_" + str(e.get("src", ""))).validate_node_name()
		var v: _Voice = node.get_node_or_null(NodePath(nm)) as _Voice
		if v == null:
			v = _Voice.new()
			v.name = nm
			v.e = e
			v.bus = SFX.bus_for_path(path)
			v.pa = load("res://scripts/audio/prefab_audio.gd")
			v.db_off = SFX.SFX_DB
			v.sfx = SFX
			_voice_fresh(v)
			node.add_child(v)
		else:
			v.d3 = -1
			v.vdb = NAN
		v.stream = st
		v.base = vol
		v.pitch_scale = maxf(pitch, 0.01)
		v.log_path = path
		v.log_after_frame = Engine.get_process_frames() if late_update else -1
		v.volume_db = linear_to_db(maxf(vol * gain(e, node.global_position, 0.0), 0.0001)) + SFX.SFX_DB
		if not SFX.voice_claim(v, db_to_linear(v.volume_db)):
			v.stop()
			SFX.log_play(path, linear_to_db(maxf(vol, 0.0001)), v.pitch_scale)
			continue
		v.play()
		if same_frame:
			v.log_same_frame()


static func _go_name(e: Dictionary) -> String:
	var p := str(e.get("path", ""))
	var n := p.get_file() if p != "" else str(e.get("root_name", ""))
	return n + ("(Clone)" if p == "" else "")


## AudioSpamFilter.FindVolumeMultiplier [B].
static func volume_multiplier(min_interval: float, max_interval: float, interval: float, min_mult: float) -> float:
	if max_interval <= interval:
		return 1.0
	var t := (interval - min_interval) / maxf(max_interval - min_interval, 0.0001)
	var oc := sqrt(maxf(1.0 - pow(t - 1.0, 2.0), 0.0))       # Easing.OutCirc
	return (1.0 - min_mult) * clampf(oc, 0.0, 1.0) + min_mult


## Afzwakking van Unity voor een AudioSource op pos, met de camera als luisteraar. no_cam: de waarde zonder camera.
static func gain(e: Dictionary, pos: Vector3, no_cam := 1.0) -> float:
	var blend := clampf(float(e.get("blend", 0.0)), 0.0, 1.0)
	if blend <= 0.0:
		return 1.0
	var tree := Engine.get_main_loop() as SceneTree
	var cam := tree.root.get_camera_3d() if tree else null
	if cam == null:
		return no_cam
	var d := cam.global_position.distance_to(pos)
	var mn := maxf(float(e.get("min", 1.0)), 0.0001)
	var mx := maxf(float(e.get("max", 500.0)), mn + 0.0001)
	var r := 1.0
	match int(e.get("rolloff", 0)):
		0:
			r = mn / clampf(d, mn, mx)
		1:
			r = clampf((mx - d) / (mx - mn), 0.0, 1.0) if d > mn else 1.0
		_:
			r = clampf(_curve(e.get("curve", []), d / mx), 0.0, 1.0)
	return lerpf(1.0, r, blend)


## AnimationCurve (Hermite met de hellingen van de sleutels) [B]: [tijd, waarde, inSlope, outSlope].
static func _curve(keys: Array, x: float) -> float:
	if keys.is_empty():
		return 1.0
	if x <= float(keys[0][0]):
		return float(keys[0][1])
	for i in keys.size() - 1:
		var a: Array = keys[i]
		var b: Array = keys[i + 1]
		if x <= float(b[0]):
			var dt := float(b[0]) - float(a[0])
			if dt <= 0.0:
				return float(b[1])
			var t := (x - float(a[0])) / dt
			var t2 := t * t
			var t3 := t2 * t
			var m0 := float(a[3]) * dt
			var m1 := float(b[2]) * dt
			if is_inf(m0) or is_inf(m1):
				return float(a[1])                               # constante (trap)
			return (2 * t3 - 3 * t2 + 1) * float(a[1]) + (t3 - 2 * t2 + t) * m0 + (-2 * t3 + 3 * t2) * float(b[1]) + (t3 - t2) * m1
	return float(keys[keys.size() - 1][1])


## Een herhalend geluid (Loop) dat de node volgt, met de afzwakking elk beeld; weg als de node uit de boom gaat.
static func _start_loop(e: Dictionary, node: Node3D, path: String, vol: float, pitch: float) -> void:
	var key := ("pa_loop_" + str(e.get("src", ""))).validate_node_name()
	var p: _Voice = node.get_node_or_null(NodePath(key)) as _Voice
	if p == null:
		var st: AudioStream = SFX.stream(path)
		if st == null:
			return
		if "loop" in st:
			st.set("loop", true)
		p = _Voice.new()
		p.name = key
		p.stream = st
		p.e = e
		p.bus = SFX.bus_for_path(path)
		p.pa = load("res://scripts/audio/prefab_audio.gd")
		p.db_off = SFX.SFX_DB
		p.sfx = SFX
		_voice_fresh(p)
		node.add_child(p)
	elif p.playing:
		return
	else:
		p.vdb = NAN
	p.base = vol
	p.pitch_scale = maxf(pitch, 0.01)
	p.log_path = path                       # gelogd na het eerste beeld, bij elke start (zoals AudioLog.cs)
	p.log_after_frame = Engine.get_process_frames() if late_update else -1
	p.restart_path = path if bool(e.get("awake", false)) else ""
	p.volume_db = linear_to_db(maxf(vol * gain(e, node.global_position, 0.0), 0.0001)) + SFX.SFX_DB
	SFX.voice_claim(p, db_to_linear(p.volume_db), true)      # een lus telt mee, maar wordt niet virtueel
	p.play()
	if same_frame:
		p.log_same_frame()


## Een klank aan een object: lus (volgt het object, stopt als het onzichtbaar wordt) of losse klank (weg als hij klaar is
## of als het object uit de boom gaat, zoals SetActive(false)). Het meter-log volgt na het eerste beeld, zoals AudioLog.cs
## (een klank die in hetzelfde beeld stopt, telt niet). Een klank aan een projectiel begint meteen en stopt als het
## projectiel weg is, zoals in Unity; raakt het bij zijn eerste stap, dan klinkt hij 1-2 beelden en telt hij als hij een
## beeld speelde. AudioLog.cs telde een hergebruikt pool-object eerst alleen als zijn time terugsprong; dat liet starten
## weg (gifkolf, dobbelsteen, Spinning) en is sinds 17-10 gerepareerd (object het vorige beeld uit = nieuwe start).
class _Voice:
	extends AudioStreamPlayer
	var e: Dictionary = {}
	var base := 1.0
	var pa: Script = null                 # dit script (een binnenklasse kan de statische functies niet direct aanroepen)
	var db_off := 0.0
	var one_shot := false
	var log_path := ""
	var sfx: Script = null
	var restart_path := ""                # lus met playOnAwake: start opnieuw als zijn object weer aan gaat
	var log_after_frame := -1             # gestart in LateUpdate (late_update): pas na dit beeld loggen
	var _off := false
	var pooled := false                   # losse klank uit de pool (_take_voice): terug in de pool in plaats van weg
	var parked := false                   # op weg terug naar de pool (of er al)
	# G1 (24-10, Switch-test 5): minder werk per beeld
	var d3 := -1                          # 3D (spatialBlend > 0)? -1 = nog niet afgeleid uit e (_prep)
	var every := 1                        # alleen LOW_END: afzwakking en aan/uit-controle om het every-de beeld (voice_3d_every)
	var skip := 0                         # beelden dat deze stem nog overslaat (alleen every > 1)
	var stagger := 0                      # extra beelden bij de eerste keer, per stem anders: de beurten gelijk verdelen
	var vdb := NAN                        # het laatst gezette volume_db (NaN = onbekend): niet opnieuw zetten als het gelijk is
	var _gb := 0.0                        # de afzwakking van e (gain): spatialBlend, min, max en rolloff één keer
	var _gmn := 1.0
	var _gmx := 500.0
	var _gro := 0

	func _ready() -> void:
		# uit de boom (effect terug in de pool = SetActive(false)): Unity stopt de AudioSource [B]; een AudioStreamPlayer
		# in Godot 4.7 blijft dan "playing", dus begon de lus van de banaan niet opnieuw (1 x Spinning, het origineel bij
		# elke worp) [M] geluid_wapen Monke
		tree_exiting.connect(stop)
		if one_shot:
			finished.connect(_on_finished)
			tree_exiting.connect(done)

	func _on_finished() -> void:
		done()

	## Klaar (afgelopen, object uit, of virtueel): een losse klank uit de pool gaat terug (na dit beeld: de ouder kan
	## bezig zijn), anders weg zoals eerst.
	func done() -> void:
		if not pooled:
			queue_free()
			return
		if parked:
			return
		parked = true
		stop()
		_park.call_deferred()

	func _park() -> void:
		var par := get_parent()
		if par:
			par.remove_child(self)
		log_path = ""
		_off = false
		pa.call("_voice_free", self)

	## Virtueel geworden (SFX.voice_claim, meer dan 32 stemmen): stil en weg zoals een afgelopen klank.
	func virtualize() -> void:
		if one_shot:
			done()

	## AudioLog.cs logt in LateUpdate van hetzelfde beeld. Een klank-node die tijdens de _process van een ander object
	## start, krijgt zijn eigen _process pas het beeld erna: de inslag van de sluipschutter stond daardoor een beeld te
	## laat in het log (nooit 1 beeld na het schot, het origineel 5 van de 41 keer) [M] geluid_wapen Bush. Alleen met
	## same_frame (zie boven): aan het eind van dit beeld loggen (call_deferred), als hij dan nog aan staat. Voor alle
	## klanken samen klopte het daarna slechter (81 % in hetzelfde beeld in plaats van 86 %, Megachad Aura dubbel) [M].
	func log_same_frame() -> void:
		if log_after_frame >= 0 or Engine.is_in_physics_frame():     # log_after_frame >= 0: gestart in LateUpdate
			return
		call_deferred("_late_log")

	func _late_log() -> void:
		var n := get_parent() as Node3D
		if log_path != "" and playing and _is_on(n) and Engine.get_process_frames() > log_after_frame:
			sfx.call("log_play", log_path, linear_to_db(maxf(base, 0.0001)), pitch_scale)
			log_path = ""

	func _is_on(n: Node3D) -> bool:
		# een UnityFx-effect: aan zolang het actief is (de wortel kan onzichtbaar zijn) en waar het aan hangt zichtbaar is;
		# anders zichtbaar in de boom. Alleen het effect zelf: de Aegis-node heeft ook "active" (schild op), en dan viel
		# AegisUse na twee blokken weg. Het effect aan een onzichtbare speler (in het aankomst-portaal) staat in Unity uit:
		# de Aura-lus van Megachad klonk in de namaak al vanaf het begin, in het origineel pas als de speler verschijnt
		# (+120 beelden) [M] geluid_wapen Megachad
		if parked or n == null or not n.is_inside_tree():
			return false
		if _behind_black(n):
			return false
		if n.get_script() != UNITY_FX_INSTANCE:
			return n.is_visible_in_tree()
		var holder := n.get_parent() as Node3D
		return bool(n.get("active")) and (holder == null or holder.is_visible_in_tree())

	## De speler wordt achter het zwarte begin al getekend (spawn_portal.gd _hold_delta, meta pre_drawn); in het origineel
	## staat hij dan nog uit (SetActive false) [B]: de klanken aan hem en zijn wapens nog niet.
	func _behind_black(n: Node) -> bool:
		var st: Variant = Run.stage
		if st == null or not is_instance_valid(st):
			return false
		var pl: Variant = (st as Node).get("player")
		return pl is Node and bool((pl as Node).get_meta("pre_drawn", false)) and (pl as Node).is_ancestor_of(n)

	func _process(dt: float) -> void:
		if skip > 0 and log_path == "":       # LOW_END: tussen twee beurten niets (zie _voice_update)
			skip -= 1
			return
		if PERF_LOG.sys_on:                  # [perf sys] meetpunt (24-10): lopende klanken volgen (klank, per beeld)
			var pk := PERF_LOG.sys_in(PERF_LOG.S_KLANK)
			_voice_update(dt)
			PERF_LOG.sys_out(pk)
		else:
			_voice_update(dt)

	## De afzwakking van e voor deze stem: gain() zonder de woordenboek-opzoekingen en zonder een aanroep via het script.
	func _prep() -> void:
		_gb = clampf(float(e.get("blend", 0.0)), 0.0, 1.0)
		d3 = 1 if _gb > 0.0 else 0
		_gmn = maxf(float(e.get("min", 1.0)), 0.0001)
		_gmx = maxf(float(e.get("max", 500.0)), _gmn + 0.0001)
		_gro = int(e.get("rolloff", 0))

	## gain(e, pos, 0.0) [B] voor spatialBlend > 0; een eigen rolloff-curve (zeldzaam) rekent nog gain() zelf.
	func _gain3d(pos: Vector3) -> float:
		if _gro != 0 and _gro != 1:
			return float(pa.call("gain", e, pos, 0.0))
		var tree := Engine.get_main_loop() as SceneTree
		var cam := tree.root.get_camera_3d() if tree else null
		if cam == null:
			return 0.0                                               # gain(no_cam = 0): zonder camera stil
		var d := cam.global_position.distance_to(pos)
		var r := 1.0
		if _gro == 0:
			r = _gmn / clampf(d, _gmn, _gmx)
		elif d > _gmn:
			r = clampf((_gmx - d) / (_gmx - _gmn), 0.0, 1.0)
		return lerpf(1.0, r, _gb)

	func _voice_update(dt: float) -> void:
		# LOW_END (every > 1): na de start (zodra hij gelogd is) komt een stem om het every-de beeld aan de beurt, elke stem in
		# een ander beeld (stagger, één keer) [A]. Tot dan elk beeld: het log (AudioLog.cs) wil de eerste beelden precies.
		if every > 1 and log_path == "":
			skip = every - 1 + stagger
			stagger = 0
		var n := get_parent() as Node3D
		if not _is_on(n):
			if playing:
				stop()
			if one_shot:
				done()
			_off = true
			return
		if _off:
			# het object gaat weer aan: AudioSource.playOnAwake start de lus opnieuw (OnEnable) [B]
			_off = false
			if restart_path != "" and not playing:
				play()
				log_path = restart_path
		if log_path != "" and playing and Engine.get_process_frames() > log_after_frame:
			sfx.call("log_play", log_path, linear_to_db(maxf(base, 0.0001)), pitch_scale)
			log_path = ""
		if d3 < 0:
			_prep()
		if d3 == 1:
			var db := linear_to_db(maxf(base * _gain3d(n.global_position), 0.0001)) + db_off
			if db != vdb:
				vdb = db
				volume_db = db
		elif one_shot and log_path == "":
			# 2D (spatialBlend 0): de afzwakking is altijd 1, dus het volume verandert niet meer; of het object nog aan staat
			# weten tree_exiting en finished (done) al. Geen _process meer tot de stem opnieuw wordt gebruikt (_take_voice).
			set_process(false)
