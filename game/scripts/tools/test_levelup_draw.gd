extends SceneTree
## Level-up-effect (19-10-2026, Switch-test 4, punt f): alle deeltjes van een systeem in één tekenopdracht.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_levelup_draw.gd -- --no-save
## Toetst: (1) de rijen van de MultiMesh-buffers (kristallen, Sparkle, Sparks) zijn precies de rechthoeken, draaiingen,
## kleuren en textuurvakken die de oude _draw met draw_texture_rect_region tekende (formules hieronder, uit de oude code);
## (2) de stap van Sparkle en de kristallen met de macht één keer per beeld geeft bit voor bit dezelfde deeltjes als _damp;
## (3) 3 tekenopdrachten voor de fontein en 1 voor de stralen (eerst ~1170 en ~35); (4) de prewarm van Sparks: op de pc
## bij elke opening echt, alleen op LOW_END voorgekookt (en gespiegeld);
## (5) het level-up-venster hergebruikt zijn kaarten (offer_card O-4). Meet ook de kosten per beeld en bij openen.
## Exit code 0 = alles PASS.

const PX := 2.0

var CF: Script = null              # crystal_fountain.gd (load in _go: de autoloads moeten er eerst zijn)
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


func _near(a: float, b: float, tol := 1e-4) -> bool:
	return absf(a - b) <= tol * maxf(1.0, absf(b))


## De rijen die de oude _draw zou tekenen, uit de toestand van de fontein: [x.x, y.x, o.x, x.y, y.y, o.y, r, g, b, a, u0, v0, du, dv].
func _old_rows(f: Node2D) -> Array:
	var out := [[], [], []]
	var cc: Dictionary = f.get("_c_cfg")
	var ctex: Texture2D = cc.tex
	if ctex:
		var sheet: Dictionary = cc.sheet
		var tiles: Array = sheet.get("tiles", [1, 1])
		var tw := float(ctex.get_width()) / float(tiles[0])
		var th := float(ctex.get_height()) / float(tiles[1])
		var row := int(sheet.get("row", 0))
		var mp: float = f.get("max_px")
		for c in f.get("_c"):
			var t: float = c.age / c.life
			var q: float = c.size * cc.hs * PX * CF.call("_curve", cc.sol, t)
			if mp > 0.0:
				q = minf(q, mp)
			var frame: int = (int(CF.call("_frame", sheet, t)) + int(c.get("f0", 0))) % int(tiles[0])
			var xf := Transform2D(-float(c.rot), c.p)          # draw_set_transform(p, -rot, 1)
			var col: Color = c.col
			out[0].append([xf.x.x * q, xf.y.x * q, xf.origin.x, xf.x.y * q, xf.y.y * q, xf.origin.y, col.r, col.g, col.b, col.a,
				frame * tw / ctex.get_width(), row * th / ctex.get_height(), tw / ctex.get_width(), th / ctex.get_height()])
	var sc: Dictionary = f.get("_s_cfg")
	var s: PackedFloat32Array = f.get("_s")
	if not sc.is_empty() and sc.tex:
		var stex: Texture2D = sc.tex
		var tiles: Array = (sc.sheet as Dictionary).get("tiles", [1, 1])
		var tw := float(stex.get_width()) / float(tiles[0])
		var th := float(stex.get_height()) / float(tiles[1])
		var w: float = sc.size.x * sc.hs * PX
		var base: Color = sc.col_c
		for i in range(0, s.size(), 7):
			var t := s[i + 4] / s[i + 5]
			var col: Color = (CF.call("_grad", sc.col_life, t) as Color) * base
			out[1].append([w, 0.0, s[i], 0.0, w, s[i + 1], col.r, col.g, col.b, col.a,
				CF.call("_frame", sc.sheet, t) * tw / stex.get_width(), int(s[i + 6]) * th / stex.get_height(), tw / stex.get_width(), th / stex.get_height()])
	var kc: Dictionary = f.get("_k_cfg")
	var k: PackedFloat32Array = f.get("_k")
	if not kc.is_empty() and kc.tex:
		var base: Color = kc.col_c
		for i in range(0, k.size(), 6):
			var t := k[i + 4] / k[i + 5]
			var w: float = kc.size.x * kc.hs * PX * CF.call("_curve", kc.sol, t)
			var col: Color = (CF.call("_grad", kc.col_life, t) as Color) * base
			out[2].append([w, 0.0, k[i], 0.0, w, k[i + 1], col.r, col.g, col.b, col.a, 0.0, 0.0, 1.0, 1.0])
	return out


## Dezelfde Sparks (6 getallen per vonk), op een spiegeling links-rechts na.
func _same_abs(a: PackedFloat32Array, b: PackedFloat32Array) -> bool:
	if a.size() != b.size() or a.is_empty():
		return false
	for i in range(0, a.size(), 6):
		if absf(a[i]) != absf(b[i]) or a[i + 1] != b[i + 1] or a[i + 4] != b[i + 4]:
			return false
	return true


## Vergelijk met de buffers (16 getallen per rij: x.x, y.x, 0, o.x, x.y, y.y, 0, o.y, kleur, vak).
func _cmp(f: Node2D, old: Array) -> Array:
	var bad := 0
	var rows := 0
	var bufs := [f.get("_b0"), f.get("_b1"), f.get("_b2")]
	var shown: PackedInt32Array = f.get("_mshown")
	for sys in 3:
		var o: Array = old[sys]
		if o.size() != max(shown[sys], 0):
			bad += 1000
			continue
		var b: PackedFloat32Array = bufs[sys]
		for r in o.size():
			var j := r * 16
			var want: Array = o[r]
			var got := [b[j], b[j + 1], b[j + 3], b[j + 4], b[j + 5], b[j + 7], b[j + 8], b[j + 9], b[j + 10], b[j + 11],
				b[j + 12], b[j + 13], b[j + 14], b[j + 15]]
			rows += 1
			for q in 14:
				if not _near(float(got[q]), float(want[q])):
					bad += 1
					break
	return [rows, bad]


func _go() -> void:
	await process_frame
	CF = load("res://scripts/ui/crystal_fountain.gd")
	var layer := CanvasLayer.new()
	root.add_child(layer)
	var fx: Control = load("res://scripts/ui/levelup_fx.gd").new()
	layer.add_child(fx)
	await process_frame
	var f: Node2D = fx.get("_fountain")
	var rays: Control = fx.get("_rays")
	seed(12345)
	fx.call("play")
	var total_rows := 0
	var total_bad := 0
	var max_s := 0
	var steps_ok := true
	var crys_ok := true
	for i in 240:
		# (2) Sparkle en kristallen: de oude stap met _damp op een kopie, tegen de nieuwe stap van dit beeld
		var s_before: PackedFloat32Array = (f.get("_s") as PackedFloat32Array).duplicate()
		await process_frame
		var old := _old_rows(f)
		var r := _cmp(f, old)
		total_rows += int(r[0])
		total_bad += int(r[1])
		max_s = maxi(max_s, (f.get("_s") as PackedFloat32Array).size() / 7)
		if i == 120:
			# één stap Sparkle met de oude code (zelfde sd) op de kopie: zelfde uitkomst als de nieuwe
			var cfg: Dictionary = f.get("_s_cfg")
			var sd := 0.02
			var ref := s_before.duplicate()
			var ii := 0
			while ii < ref.size():
				ref[ii + 4] += sd
				if ref[ii + 4] >= ref[ii + 5]:
					var last := ref.size() - 7
					for q in 7:
						ref[ii + q] = ref[last + q]
					ref.resize(last)
					continue
				var v: Vector2 = CF.call("_damp", Vector2(ref[ii + 2], ref[ii + 3]), cfg.limit * PX, cfg.dampen, sd)
				ref[ii + 2] = v.x
				ref[ii + 3] = v.y
				ref[ii] += v.x * sd
				ref[ii + 1] += v.y * sd
				ii += 7
			f.set("_s", s_before.duplicate())
			f.set("_sw", -1.0)
			f.call("_step_sparkles", sd)
			steps_ok = f.get("_s") == ref
	check("buffers = de rechthoeken van de oude _draw (240 beelden)", total_rows > 50000 and total_bad == 0,
		"(%d rijen, %d fout)" % [total_rows, total_bad])
	check("de 1000 vonkjes van het origineel blijven", max_s >= 900, "(max %d Sparkle)" % max_s)
	check("Sparkle-stap: bit voor bit gelijk aan _damp per vonkje", steps_ok)
	# kristallen: één stap met de oude formule
	var c_before: Array = []
	for c in f.get("_c"):
		c_before.append((c as Dictionary).duplicate())
	var cfg_c: Dictionary = f.get("_c_cfg")
	f.call("_step_crystals", 0.02)
	var cc_after: Array = f.get("_c")
	var ci := 0
	for c in c_before:
		c.age += 0.02
		if c.age >= c.life:
			continue
		var v: Vector2 = c.v
		v.y += cfg_c.gravity * PX * 0.02
		v = CF.call("_damp", v, cfg_c.limit * (cfg_c.hs if cfg_c.local else 1.0) * PX, cfg_c.dampen, 0.02)
		var found := false
		for c2 in cc_after:
			if is_equal_approx(float(c2.life), float(c.life)) and (c2.v as Vector2) == v:
				found = true
		if not found:
			crys_ok = false
		ci += 1
	check("kristal-stap: zelfde snelheden als _damp per kristal", crys_ok and ci > 50, "(%d kristallen)" % ci)
	# (3) tekenopdrachten
	f.queue_redraw()
	rays.queue_redraw()
	await process_frame
	check("fontein: 3 tekenopdrachten (eerst ~1170)", int(f.get("draw_calls")) == 3, "(%d)" % int(f.get("draw_calls")))
	check("stralen: 1 tekenopdracht (eerst ~35)", int(rays.get("draw_calls")) == 1, "(%d)" % int(rays.get("draw_calls")))
	# (4) prewarm van Sparks: op de pc bij elke opening echt (getrouw); alleen op LOW_END voorgekookt en gespiegeld [A]
	var Q: Script = load("res://scripts/core/quality.gd")
	var low0: bool = Q.call("low_end")
	Q.set("_low", false)
	fx.call("stop")
	fx.call("play")
	var kp1: PackedFloat32Array = (f.get("_k") as PackedFloat32Array).duplicate()
	fx.call("stop")
	fx.call("play")
	var kp2: PackedFloat32Array = (f.get("_k") as PackedFloat32Array).duplicate()
	check("pc: echte Sparks-prewarm bij elke opening (geen kopie)", kp1.size() > 0 and kp2.size() > 0 and not _same_abs(kp1, kp2),
		"(%d en %d vonken)" % [kp1.size() / 6, kp2.size() / 6])
	Q.set("_low", true)
	fx.call("stop")
	fx.call("play")
	var pre: PackedFloat32Array = f.get("_k_pre")
	var k1: PackedFloat32Array = (f.get("_k") as PackedFloat32Array).duplicate()
	fx.call("stop")
	fx.call("play")
	var k2: PackedFloat32Array = f.get("_k")
	check("LOW_END: Sparks-prewarm voorgekookt (zelfde vonken, eventueel gespiegeld)", pre.size() > 0 and _same_abs(k1, pre)
		and _same_abs(k2, pre), "(%d vonken)" % (pre.size() / 6))
	Q.set("_low", low0)
	# kosten: play() en per beeld (proc van de fontein en stralen, zonder venster)
	var t0 := Time.get_ticks_usec()
	for i in 20:
		fx.call("play")
	var us_play := float(Time.get_ticks_usec() - t0) / 20.0
	var t_sum := 0
	for i in 120:
		var t1 := Time.get_ticks_usec()
		f.call("_process", 1.0 / 60.0)
		rays.call("_process", 1.0 / 60.0)
		rays.call("_draw")
		t_sum += Time.get_ticks_usec() - t1
	print("TEST kosten level-up: play() %.2f ms, per beeld (fontein + stralen) %.2f ms" % [us_play / 1000.0, t_sum / 120000.0])
	fx.call("stop")
	layer.queue_free()
	await process_frame

	# (5) offer_card O-4: kaarten hergebruiken
	var layer2 := CanvasLayer.new()
	root.add_child(layer2)
	var win: Control = load("res://scripts/ui/offers_window.gd").new()
	layer2.add_child(win)
	await process_frame
	var dd: Node = root.get_node("/root/Data")
	var icon_w: String = dd.call("asset", (dd.call("so", "WeaponData", "WeaponSword") as Dictionary).get("icon"))
	var p1 := {"title": "", "offers": [
		{"kind": "weapon", "id": "WeaponSword", "name": "Sword", "icon": icon_w, "rarity": "New", "level": 0, "lines": ["Slashes"]},
		{"kind": "tome", "id": "TomeDamage", "name": "Damage Tome", "icon": "", "rarity": "Rare", "level": 4, "lines": ["Damage x1.12"]},
		{"kind": "tome", "id": "TomeCooldown", "name": "Cooldown Tome", "icon": "", "rarity": "Common", "level": 2, "lines": ["Cooldown x0.92"]}],
		"can_skip": true, "can_refresh": true, "can_banish": true}
	var times := []
	for k in 4:
		var t2 := Time.get_ticks_usec()
		win.call("open", "Levelup", p1)
		times.append((Time.get_ticks_usec() - t2) / 1000.0)
		await process_frame
		win.call("close")
		await process_frame
	var cards1: Array = (win.get("_cards") as Array).duplicate()
	win.call("open", "Levelup", p1)
	var cards2: Array = win.get("_cards")
	var reused := cards1.size() == 3 and cards2.size() == 3
	for i in cards2.size():
		if i < cards1.size() and cards1[i] != cards2[i]:
			reused = false
	check("kaarten hergebruikt bij een nieuwe opening", reused)
	var nm_ok := false
	if cards2.size() == 3:
		var holder: Control = (cards2[1].get("_made") as Dictionary).get("Background/t_Name")
		var rl: RichTextLabel = holder.get_child(0) as RichTextLabel if holder and holder.get_child_count() > 0 else null
		nm_ok = rl != null and rl.text.contains("Damage") and holder.get_child_count() == 1
	check("tekst bijgewerkt in dezelfde tekst-node", nm_ok)
	var p2 := p1.duplicate(true)
	(p2["offers"] as Array).pop_back()
	win.call("open", "Levelup", p2)
	var vis := 0
	for c in (win.get("_card_pool") as Array):
		if (c as Control).visible:
			vis += 1
	check("2 aanbiedingen: 2 kaarten zichtbaar, de derde verborgen", vis == 2 and (win.get("_cards") as Array).size() == 2, "(%d)" % vis)
	print("TEST kosten openen level-up-venster (ms): ", times)
	win.call("close")
	print("TEST levelup draw: %d PASS, %d FAIL" % [passed, failed])
	quit(0 if failed == 0 else 1)
