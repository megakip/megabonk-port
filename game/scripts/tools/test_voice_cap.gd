extends SceneTree
## Klank (19-10-2026, Switch-test 4): korte klanken als 16-bit PCM-wav, hoogstens 32 echte stemmen zoals Unity, en
## stemmen hergebruiken in prefab_audio.gd.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_voice_cap.gd -- --no-save
## Regels: data/_settings/AudioManager.json m_RealVoiceCount 32 [B]; de wav's komen van scripts/mb_audio_wav.py (zonder
## wav's slaat de test het wav-deel over met een melding, de rest blijft). Meet ook play() en het mengen (ogg tegen wav).
## Exit code 0 = alles PASS.

var passed := 0
var failed := 0


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


## Frames van een klank zoals de mixer ze maakt (rate 1), de eerste n.
func _pcm(st: AudioStream, n: int) -> PackedVector2Array:
	var pb := st.instantiate_playback()
	pb.start(0.0)
	return pb.mix_audio(1.0, n)


## Beste verschuiving (in frames, -40..40) van b tegen a op frames 64..n, en het relatieve verschil daar; alleen
## frames waar de ogg binnen [-1, 1] blijft (een 16-bit wav kapt daarboven af, zoals het origineel met DecompressOnLoad).
func _align(a: PackedVector2Array, b: PackedVector2Array) -> Array:
	var n := mini(a.size(), b.size() - 40)
	var best := 0
	var best_e := INF
	for lag in range(-40, 41):
		var e := _err(a, b, lag, 64, n)
		if e < best_e:
			best_e = e
			best = lag
	return [best, best_e]


func _err(a: PackedVector2Array, b: PackedVector2Array, lag: int, from: int, to: int) -> float:
	var e := 0.0
	var r := 0.0
	for i in range(from, to):
		var x := a[i]
		if absf(x.x) > 0.999 or absf(x.y) > 0.999:
			continue
		var d := x - b[i + lag]
		e += d.length_squared()
		r += x.length_squared()
	return sqrt(e / maxf(r, 1e-12))


func _go() -> void:
	await process_frame
	var sfx: Script = load("res://scripts/audio/sfx.gd")
	var pa: Script = load("res://scripts/audio/prefab_audio.gd")
	var data: Node = root.get_node("/root/Data")
	sfx.call("ensure", self)
	await process_frame
	await process_frame
	# 1. wav naast de ogg: 16 bit PCM, zelfde frequentie, kanalen, start en volume
	var wavs: Array = []
	for f in data.call("list_dir", "res://assets/mb/audio"):
		var fs := str(f)
		if fs.ends_with(".wav"):
			wavs.append("res://assets/mb/audio/" + fs)
	if wavs.is_empty():
		print("TEST (geen wav's: scripts/mb_audio_wav.py nog niet gedraaid; wav-deel overgeslagen)")
	else:
		check("wav's naast de ogg (korte klanken)", wavs.size() >= 150, "(%d)" % wavs.size())
		var bad_fmt: Array = []
		var bad_pcm: Array = []
		var worst := 0.0
		var lags := {}
		var step := maxi(1, wavs.size() / 40)
		for i in range(0, wavs.size(), step):
			var wp: String = wavs[i]
			var op := wp.get_basename() + ".ogg"
			var w := load(wp) as AudioStreamWAV
			var o := load(op) as AudioStream
			if w == null or o == null:
				bad_fmt.append(wp.get_file())
				continue
			if w.format != AudioStreamWAV.FORMAT_16_BITS or w.loop_mode != AudioStreamWAV.LOOP_DISABLED:
				bad_fmt.append("%s (formaat %d, lus %d)" % [wp.get_file(), w.format, w.loop_mode])
			if absf(w.get_length() - o.get_length()) > 0.025:
				bad_fmt.append("%s (lengte %.3f tegen %.3f)" % [wp.get_file(), w.get_length(), o.get_length()])
			var a := _pcm(o, 8192)
			var b := _pcm(w, 8192 + 40)
			var al := _align(a, b)
			lags[int(al[0])] = int(lags.get(int(al[0]), 0)) + 1
			worst = maxf(worst, float(al[1]))
			if absi(int(al[0])) > 2 or float(al[1]) > 0.02:
				bad_pcm.append("%s (verschuiving %d, verschil %.3f)" % [wp.get_file(), int(al[0]), float(al[1])])
		print("TEST wav tegen ogg: verschuivingen ", lags, ", grootste verschil %.4f" % worst)
		check("wav: 16 bit PCM, geen lus, lengte binnen 25 ms", bad_fmt.is_empty(), str(bad_fmt))
		check("wav: zelfde samples, start en volume als de ogg (verschuiving <= 2, verschil < 2 %, buiten afkappen)", bad_pcm.is_empty(), str(bad_pcm))
		# stream_one: de wav (na het laden op de achtergrond), stream(): de ogg (lussen)
		var hit: String = "res://assets/mb/audio/" + str(wavs[0]).get_file().get_basename() + ".ogg"
		var got: AudioStream = null
		for k in 120:
			got = sfx.call("stream_one", hit)
			if got is AudioStreamWAV:
				break
			await process_frame
		check("stream_one geeft de wav", got is AudioStreamWAV, str(got))
		check("stream geeft de ogg (lussen)", not (sfx.call("stream", hit) is AudioStreamWAV))
		# 2. kosten: play() en mengen per stem per seconde klank (pc; de Switch ~8-25 x)
		var lines: Array = []
		for i in range(0, mini(wavs.size(), 60), 20):
			var w2 := load(wavs[i]) as AudioStream
			var o2 := load(str(wavs[i]).get_basename() + ".ogg") as AudioStream
			var p := AudioStreamPlayer.new()
			root.add_child(p)
			var us := []
			for st in [o2, w2]:
				p.stream = st
				var t0 := Time.get_ticks_usec()
				for k in 100:
					p.play()
				us.append(float(Time.get_ticks_usec() - t0) / 100.0)
				p.stop()
				var pb := (st as AudioStream).instantiate_playback()
				var t1 := Time.get_ticks_usec()
				var mixed := 0
				while mixed < 48000 * 2:
					pb.start(0.0)
					var left := mini(int((st as AudioStream).get_length() * 48000.0), 48000 * 2 - mixed)
					while left > 0:
						var nn := mini(1024, left)
						pb.mix_audio(1.0, nn)
						left -= nn
						mixed += nn
				us.append(float(Time.get_ticks_usec() - t1) / (mixed / 48000.0))
			p.queue_free()
			lines.append("%s: play() ogg %.0f us, wav %.1f us; mengen per s ogg %.0f us, wav %.0f us" % [wavs[i].get_file(), us[0], us[2], us[1], us[3]])
			check("wav play() goedkoper dan ogg: " + wavs[i].get_file(), us[2] < us[0], "(%.1f tegen %.0f us)" % [us[2], us[0]])
		for l in lines:
			print("TEST kosten ", l)

	# 3. hoogstens 32 echte stemmen (30 voor effecten, 2 voor muziek en omgeving)
	var holder := Node3D.new()
	root.add_child(holder)
	var any := ""
	for f in data.call("list_dir", "res://assets/mb/audio"):
		if str(f).begins_with("Hit") and str(f).ends_with(".ogg"):
			any = "res://assets/mb/audio/" + str(f)
			break
	var e := {"blend": 0.0, "src": "test"}
	for i in 40:
		pa.call("_one_shot", e, holder, Vector3.ZERO, any, 0.5, 1.0)
	var rv: int = sfx.call("real_voices")
	check("40 losse klanken: hoogstens 30 echte stemmen", rv == 30, "(%d)" % rv)
	var kids := holder.get_child_count()
	check("de virtuele hangen niet aan het object", kids == 30, "(%d)" % kids)
	pa.call("_one_shot", e, holder, Vector3.ZERO, any, 0.1, 1.0)
	check("zachtere nieuwe klank: virtueel (niet gespeeld)", holder.get_child_count() == 30 and int(sfx.call("real_voices")) == 30)
	pa.call("_one_shot", e, holder, Vector3.ZERO, any, 1.0, 1.0)
	await process_frame
	await process_frame
	var loud := 0
	for c in holder.get_children():
		if c is AudioStreamPlayer and (c as AudioStreamPlayer).playing and db_to_linear((c as AudioStreamPlayer).volume_db - float(sfx.get("SFX_DB"))) > 0.9:
			loud += 1
	check("luidere nieuwe klank: neemt de plek van een zachtere", loud == 1 and int(sfx.call("real_voices")) == 30,
		"(luid %d, echt %d)" % [loud, int(sfx.call("real_voices"))])
	# een lus wordt niet virtueel
	var ln := Node3D.new()
	holder.add_child(ln)
	var le := {"blend": 0.0, "src": "lus", "awake": true, "loop": true}
	pa.call("_start_loop", le, ln, any, 0.05, 1.0)
	var lus: AudioStreamPlayer = ln.get_node_or_null("pa_loop_lus")
	check("een lus klinkt ook als het vol is (zachtste losse klank wijkt)", lus != null and lus.playing and int(sfx.call("real_voices")) == 30)

	# 4. stemmen hergebruiken: afgelopen losse klanken gaan terug in de pool, de volgende komt eruit
	var before: Array = []
	for c in holder.get_children():
		if c is AudioStreamPlayer and bool(c.get("pooled")):
			before.append(c)
			c.call("done")
	await process_frame
	await process_frame
	var free_n := (pa.get("_free_voices") as Array).size()
	check("afgelopen stemmen terug in de pool", free_n >= mini(before.size(), int(pa.get("VOICE_POOL_MAX"))), "(%d van %d)" % [free_n, before.size()])
	pa.call("_one_shot", e, holder, Vector3.ZERO, any, 0.5, 1.0)
	var reused := false
	for c in holder.get_children():
		if c is AudioStreamPlayer and bool(c.get("pooled")) and before.has(c):
			reused = true
	check("volgende losse klank hergebruikt een stem (geen new)", reused)
	holder.queue_free()
	await process_frame
	await process_frame

	# 5. pauze (level-up, pauzemenu, kist): gepauzeerde stemmen blijven geteld na het hervatten (stream_paused)
	var lp := "res://assets/mb/audio/Forest1_Loop @2226.ogg"
	var lst: AudioStream = sfx.call("stream", lp if ResourceLoader.exists(lp) else any)
	var ph := Node.new()
	ph.process_mode = Node.PROCESS_MODE_PAUSABLE
	root.add_child(ph)
	var pp: Array = []
	for i in 30:
		var p := AudioStreamPlayer.new()
		p.stream = lst
		p.volume_db = linear_to_db(0.5)
		ph.add_child(p)
		sfx.call("voice_claim", p, 0.5, i == 0)        # de eerste als lus
		p.play()
		pp.append(p)
	await process_frame
	var before_n: int = sfx.call("real_voices")
	paused = true
	await process_frame
	await process_frame
	var during_n: int = sfx.call("real_voices")
	var ui := AudioStreamPlayer.new()
	ui.process_mode = Node.PROCESS_MODE_ALWAYS
	ui.stream = lst
	root.add_child(ui)
	var ui_ok: bool = sfx.call("voice_claim", ui, 0.3)
	ui.play()
	var kept := (sfx.get("_real") as Array).size()
	paused = false
	await process_frame
	await process_frame
	var still := 0
	for p in pp:
		if (p as AudioStreamPlayer).playing:
			still += 1
	var after_n: int = sfx.call("real_voices")
	var x := AudioStreamPlayer.new()
	x.stream = lst
	ph.add_child(x)
	var quiet_ok: bool = sfx.call("voice_claim", x, 0.1)
	check("pauze: gepauzeerde stemmen tellen niet, een UI-klank mag (en neemt er geen af)", before_n == 30 and during_n == 0
		and ui_ok and kept == 31, "(voor %d, tijdens %d, lijst %d)" % [before_n, during_n, kept])
	check("na de pauze: weer geteld (30 + UI), een zachte nieuwe klank virtueel", still == 30 and after_n == 31 and not quiet_ok,
		"(spelen %d, geteld %d, zachte nieuwe %s)" % [still, after_n, quiet_ok])
	for p in pp:
		(p as AudioStreamPlayer).stop()
	ui.stop()
	ui.queue_free()
	ph.queue_free()
	await process_frame
	print("TEST voice cap: %d PASS, %d FAIL" % [passed, failed])
	quit(0 if failed == 0 else 1)
