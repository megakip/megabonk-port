## Personagekeuze met pad, muis en touch (Switch-test 4, punt c), headless:
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_pad_char.gd -- --no-save --unlock-all
## Wat het controleert:
##  - A op een kiesbaar personage = meteen de kaartkeuze (eigen toevoeging, megakip); B daar = terug;
##  - een touch-tik op een tegel kiest alleen (MyButtonCharacter.OnClick is leeg [B]); CONFIRM tikken = kaartkeuze;
##  - skins zijn knoppen, 7 per rij (Tony McZoom en Amog: 8, de 8e op rij 2), binnen het venster;
##  - D-pad: CONFIRM -> omhoog = de gekozen skin, rechts = de volgende (gekozen en op het model), links tot de tegel;
##  - LB/RB en LT/RT bladeren rondgaand door de skins (eigen toevoeging), skins op slot overgeslagen; niets naar
##    config.json per stap, wel bij verlaten;
##  - vrij maar niet gekocht: A = koopvraag (B = Nee, Ja = kopen), te weinig zilver = geen vraag;
##  - verlaten met zo'n skin als voorbeeld op het model en weer open: het model toont weer de bewaarde skin (die van
##    een run); nog eens open zonder voorbeeld: de skin niet opnieuw gezet;
##  - het raster scrolt mee (de laatste tegel helemaal in beeld) en de vaste buren (rij 1 omhoog = B_Back, kolom 4
##    rechts = niets); de selectiepijl om de selectie;
##  - B-keten: skin/CONFIRM -> tegel -> hoofdmenu;
##  - draaien: rechter stick en slepen over de lege ruimte draaien het menumodel (CharacterSpin);
##  - de muis op een skin kiest hem (OnSkinHover);
##  - pc (eigen optimalisatie, zelfde beeld): terug naar een personage van net = het bewaarde model (LRU 4), de idle van
##    voren af aan, niets gebouwd; de skinrij komt terug;
##  - LOW_END (hier aangezet, eigen optimalisatie): snel kiezen bouwt een model pas als de selectie stilstaat, terug naar
##    een personage van net bouwt niets, de skinrij komt terug; rebuild_models begint opnieuw.
## Exitcode 0 = PASS.
extends SceneTree

const MENU := "res://scenes/menu/main_menu.tscn"
const MAIN := "Tabs/Menu/Content/Main"
const INFO_RIGHT := 1845.0                 # W_Stats (1): 1275 + 570 (dump menu_personage)

var _fails := 0


func _initialize() -> void:
	change_scene_to_file(MENU)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		_fails += 1
	print("[pad-char] %s %s" % ["ok  " if ok else "FAIL", msg])


func _run() -> void:
	var menu: Node = null
	for i in 900:
		await process_frame
		var f := root.gui_get_focus_owner()
		if f and str(f.name) == "B_Play":
			menu = current_scene
			break
	if menu == null:
		_check(false, "het hoofdmenu gaf B_Play nooit de focus")
		quit(1)
		return
	var prog: Node = root.get_node("/root/Progress")
	var settings: Node = root.get_node("/root/Settings")
	_check(bool(prog.get("unlock_all")), "Progress.unlock_all aan (-- --unlock-all)")
	var ui: Dictionary = menu.get("_ui")
	var play: Control = ui[MAIN + "/Buttons/B_Play"]
	play.grab_focus()
	await _press(JOY_BUTTON_A)
	await _frames(5)
	var cs: Control = menu.get("_screen_char")
	var world: Node = menu.get("_world")
	var cards: Dictionary = cs.get("_cards")
	_check(cs.visible and _focus() == cards.get("Fox"), "A op PLAY: personagekeuze open, selectie op Fox (%s)" % _fname())

	# ---- A op Fox: meteen de kaartkeuze (megakip); B terug
	await _press(JOY_BUTTON_A)
	await _frames(5)
	var mp: Control = (menu.get("_screens") as Dictionary).get("map")
	_check(mp != null and mp.visible and not cs.visible, "A op Fox -> kaartkeuze (eigen toevoeging)")
	await _press(JOY_BUTTON_B)
	await _frames(5)
	_check(cs.visible and not mp.visible and _focus() == cards.get("Fox"), "B op de kaartkeuze -> personagekeuze, selectie Fox (%s)" % _fname())

	# ---- touch: een tik op een tegel kiest alleen; CONFIRM tikken = verder
	var chars: Array = cs.get("_chars")
	var other := str(chars[1].get("m_Name", ""))
	await _tap(cards.get(other))
	await _frames(6)
	_check(cs.visible and not mp.visible and str(cs.get("_selected")) == other,
		"touch-tik op %s: alleen kiezen (scherm blijft), gekozen %s" % [other, cs.get("_selected")])
	await _tap(cs.get("_confirm"))
	await _frames(6)
	_check(mp.visible and not cs.visible, "touch-tik op CONFIRM -> kaartkeuze")
	await _press(JOY_BUTTON_B)
	await _frames(5)

	# ---- skins als knoppen, 7 per rij
	for name in ["TonyMcZoom", "Amog", "Fox"]:
		cs.call("_select", name)
		await _frames(2)
		var btns: Array = cs.get("_skin_btns")
		var box: Control = cs.get("_skins_box")
		var right := 0.0
		var rows := {}
		var all_buttons := true
		for b in btns:
			var c := b as Control
			right = maxf(right, box.position.x + c.position.x + c.size.x)
			rows[c.position.y] = true
			all_buttons = all_buttons and c is BaseButton and c.focus_mode == Control.FOCUS_ALL
		var n := btns.size()
		var want_rows := ceili(n / 7.0)
		_check(n > 0 and all_buttons and rows.size() == want_rows and right <= INFO_RIGHT and (n < 8 or is_equal_approx((btns[7] as Control).position.y, 70.0)),
			"%s: %d skins als knop, %d rijen, rechterrand %.0f (venster %.0f)" % [name, n, rows.size(), right, INFO_RIGHT])

	# ---- D-pad: CONFIRM -> omhoog -> rechts -> links -> tegel
	cs.call("_select", "TonyMcZoom")
	(cards["TonyMcZoom"] as Control).grab_focus()
	await _frames(3)
	var confirm: Control = cs.get("_confirm")
	confirm.grab_focus()
	await _frames(2)
	var btns2: Array = cs.get("_skin_btns")
	var sel0 := int(cs.get("_skin_sel"))
	await _press(JOY_BUTTON_DPAD_UP)
	_check(_focus() == btns2[sel0], "CONFIRM omhoog -> de gekozen skin %d (%s)" % [sel0, _fname()])
	await _press(JOY_BUTTON_DPAD_RIGHT)
	var sel1 := int(cs.get("_skin_sel"))
	_check(_focus() == btns2[sel0 + 1] and sel1 == sel0 + 1 and int(world.get("skin_shown")) == sel1,
		"rechts -> skin %d gekozen en op het model (skin_shown %s)" % [sel1, world.get("skin_shown")])
	_check(int(settings.call("get_character_skin", "TonyMcZoom")) == sel1, "gekochte skin = voorkeur (in het geheugen)")
	await _press(JOY_BUTTON_DPAD_UP)
	_check(_focus() == btns2[sel1], "omhoog op een skin: niets (%s)" % _fname())
	await _press(JOY_BUTTON_DPAD_DOWN)
	_check(_focus() == confirm, "omlaag op een skin -> CONFIRM (%s)" % _fname())
	await _press(JOY_BUTTON_DPAD_UP)
	_check(_focus() == btns2[sel1], "CONFIRM omhoog -> weer de gekozen skin %d" % sel1)
	for k in sel1 + 1:
		await _press(JOY_BUTTON_DPAD_LEFT)
	_check(_focus() == cards["TonyMcZoom"], "links tot voorbij de eerste skin -> de tegel (%s)" % _fname())
	var arrow: Control = cs.get("_arrow")
	_check(arrow != null and arrow.visible and arrow.get_global_rect().encloses(cards["TonyMcZoom"].get_global_rect()),
		"selectiepijl om de tegel")

	# ---- LB/RB, LT/RT: rondgaand door de skins, focus blijft op de tegel, niets naar schijf per stap
	var saves0 := int(settings.get("save_count"))
	var n_tony := (cs.get("_skins") as Array).size()
	cs.call("select_skin", 0)
	await _press(JOY_BUTTON_RIGHT_SHOULDER)
	var a1 := int(cs.get("_skin_sel"))
	await _axis_tap(JOY_AXIS_TRIGGER_RIGHT)
	var a2 := int(cs.get("_skin_sel"))
	await _press(JOY_BUTTON_LEFT_SHOULDER)
	var a3 := int(cs.get("_skin_sel"))
	await _axis_tap(JOY_AXIS_TRIGGER_LEFT)
	var a4 := int(cs.get("_skin_sel"))
	await _press(JOY_BUTTON_LEFT_SHOULDER)
	var a5 := int(cs.get("_skin_sel"))
	_check([a1, a2, a3, a4, a5] == [1, 2, 1, 0, n_tony - 1] and _focus() == cards["TonyMcZoom"] and int(world.get("skin_shown")) == a5,
		"RB, RT, LB, LT, LB: %s (rondgaand tot %d), focus op de tegel" % [[a1, a2, a3, a4, a5], n_tony - 1])
	_check(int(settings.get("save_count")) == saves0, "skins bladeren: config.json niet per stap (%d -> %d)" % [saves0, settings.get("save_count")])
	# analoge trigger: 0,3 0,6 0,8 1,0 0,8 0 = een stap
	var b0 := int(cs.get("_skin_sel"))
	for v in [0.3, 0.6, 0.8, 1.0, 0.8, 0.0]:
		_axis(JOY_AXIS_TRIGGER_RIGHT, v)
		await _frames(2)
	_check(int(cs.get("_skin_sel")) == posmod(b0 + 1, n_tony), "analoge RT (0,3..1..0): een stap")
	# focus in de skins: LB/RB nemen de focus mee
	(btns2[2] as Control).grab_focus()
	await _frames(2)
	await _press(JOY_BUTTON_RIGHT_SHOULDER)
	_check(_focus() == (cs.get("_skin_btns") as Array)[3], "RB met de selectie op skin 2 -> selectie op skin 3 (%s)" % _fname())

	# ---- B-keten: skin -> tegel; CONFIRM -> tegel; tegel -> hoofdmenu
	await _press(JOY_BUTTON_B)
	_check(cs.visible and _focus() == cards["TonyMcZoom"], "B op een skin -> de tegel (%s)" % _fname())
	confirm.grab_focus()
	await _frames(2)
	await _press(JOY_BUTTON_B)
	_check(cs.visible and _focus() == cards["TonyMcZoom"], "B op CONFIRM -> de tegel (%s)" % _fname())
	var saves1 := int(settings.get("save_count"))
	await _press(JOY_BUTTON_B)
	await _frames(4)
	_check(not cs.visible and (menu.get("_screen_main") as Control).visible, "B op de tegel -> hoofdmenu")
	_check(int(settings.get("save_count")) == saves1 + 1, "verlaten: de skin-voorkeur een keer bewaard (%d -> %d)" % [saves1, settings.get("save_count")])

	# ---- op slot, koopvraag, te weinig zilver (zonder unlock_all, Fox)
	menu.call("_show", "char")
	await _frames(4)
	prog.set("unlock_all", false)
	var p: Dictionary = prog.get("progression")
	(p["achievements"] as Array).append("a_skin_foxKills")          # FoxIce (Kills, 10 zilver) vrij
	(p["achievements"] as Array).append("a_skin_foxSpeedrun")       # FoxLight (Speedrun, 21 zilver) vrij
	p["silver"] = 15
	cs.call("_select", "Fox")
	await _frames(2)
	var fox_skins: Array = cs.get("_skins")
	var idx_ice := -1
	var idx_light := -1
	var idx_locked := -1
	for i in fox_skins.size():
		var nm := str(fox_skins[i].get("m_Name", ""))
		if nm == "FoxIce":
			idx_ice = i
		elif nm == "FoxLight":
			idx_light = i
		elif not bool(prog.call("is_unlocked", fox_skins[i])):
			idx_locked = i
	var fb: Array = cs.get("_skin_btns")
	cs.call("select_skin", 0)
	(fb[idx_locked] as Control).grab_focus()
	await _frames(2)
	_check(int(cs.get("_skin_sel")) == 0, "skin op slot (%d): niet gekozen" % idx_locked)
	# RB slaat de skins op slot over: 0 -> Ice of Light (de eerste vrije), nooit een op slot
	(cards["Fox"] as Control).grab_focus()
	await _frames(2)
	await _press(JOY_BUTTON_RIGHT_SHOULDER)
	var after_rb := int(cs.get("_skin_sel"))
	_check(after_rb in [idx_ice, idx_light] and bool(prog.call("is_unlocked", fox_skins[after_rb])), "RB slaat skins op slot over -> %d" % after_rb)
	var pref_before := int(settings.call("get_character_skin", "Fox"))
	(fb[idx_ice] as Control).grab_focus()
	await _frames(2)
	_check(int(cs.get("_skin_sel")) == idx_ice and int(settings.call("get_character_skin", "Fox")) == pref_before,
		"vrij maar niet gekocht: getoond, geen voorkeur")
	await _press(JOY_BUTTON_A)
	var prompt: Control = cs.get("_prompt")
	_check(prompt.visible and _focus() == cs.get("_prompt_yes") and _has_text(prompt, "Purchase skin for"),
		"A op FoxIce (10, zilver 15): koopvraag, selectie op Yes")
	await _press(JOY_BUTTON_B)
	_check(not prompt.visible and _focus() == fb[idx_ice] and int(prog.call("silver")) == 15, "B in de vraag = Nee, terug op de skin")
	await _press(JOY_BUTTON_A)
	await _press(JOY_BUTTON_A)
	await _frames(2)
	fb = cs.get("_skin_btns")
	_check(not prompt.visible and bool(prog.call("is_purchased", fox_skins[idx_ice])) and int(prog.call("silver")) == 5
		and int(settings.call("get_character_skin", "Fox")) == idx_ice and _focus() == fb[idx_ice],
		"Ja: gekocht (zilver 5), voorkeur = %d, selectie op de skin" % idx_ice)
	(fb[idx_light] as Control).grab_focus()
	await _frames(2)
	await _press(JOY_BUTTON_A)
	await _frames(2)
	_check(not prompt.visible and not bool(prog.call("is_purchased", fox_skins[idx_light])) and int(prog.call("silver")) == 5,
		"FoxLight (21) met 5 zilver: geen vraag, niet gekocht (CANT_AFFORD)")
	# verlaten met de niet-gekochte FoxLight op het model, dan weer open: show_character bouwt voor hetzelfde personage
	# geen nieuw model, dus _fill_skins moet de gekozen (bewaarde) skin weer tonen, de skin van een run
	var pref_fox := int(settings.call("get_character_skin", "Fox"))
	_check(int(world.get("skin_shown")) == idx_light and pref_fox == idx_ice,
		"FoxLight als voorbeeld op het model (skin_shown %s), voorkeur %d" % [world.get("skin_shown"), pref_fox])
	await _press(JOY_BUTTON_B)
	await _press(JOY_BUTTON_B)
	await _frames(4)
	menu.call("_show", "char")
	await _frames(4)
	_check(cs.visible and int(cs.get("_skin_sel")) == pref_fox and int(world.get("skin_shown")) == pref_fox,
		"B, B, weer open: gekozen %s, op het model %s (voorkeur %d)" % [cs.get("_skin_sel"), world.get("skin_shown"), pref_fox])
	# nog eens verlaten en open, zonder voorbeeld: dezelfde skin niet opnieuw op het model (geen nieuwe materialen)
	var mats0 := _skin_mats(world)
	await _press(JOY_BUTTON_B)
	await _frames(4)
	menu.call("_show", "char")
	await _frames(4)
	var mats1 := _skin_mats(world)
	_check(cs.visible and not mats0.is_empty() and mats0.any(func(m: Variant) -> bool: return m != null) and mats0 == mats1,
		"weer open zonder voorbeeld: de skin niet opnieuw gezet (%d vlakken dezelfde materialen)" % mats0.size())
	prog.set("unlock_all", true)
	cs.call("_select", "Fox", true)
	await _frames(2)

	# ---- raster: meescrollen en vaste buren
	var first: Control = cards[str(chars[0].get("m_Name", ""))]
	first.grab_focus()
	await _frames(3)
	var sc: ScrollContainer = cs.get("_scroll")
	var top0 := sc.scroll_vertical
	await _press(JOY_BUTTON_DPAD_UP)
	var up_name := _fname()
	first.grab_focus()
	await _frames(2)
	for k in 6:
		await _press(JOY_BUTTON_DPAD_DOWN)
	await _frames(3)
	var last: Control = cards[str(chars[chars.size() - 1 - (chars.size() - 1) % 4].get("m_Name", ""))]
	var vr := sc.get_global_rect()
	var lr := last.get_global_rect()
	_check(_focus() == last and sc.scroll_vertical > top0 and vr.encloses(lr),
		"D-pad omlaag tot de laatste rij: %s, scroll %d -> %d, helemaal in beeld" % [_fname(), top0, sc.scroll_vertical])
	_check(arrow.visible and arrow.get_global_rect().encloses(lr), "selectiepijl volgt na het scrollen")
	for k in 6:
		await _press(JOY_BUTTON_DPAD_UP)
	await _frames(3)
	_check(sc.scroll_vertical == 0, "terug omhoog: scroll 0 (%d)" % sc.scroll_vertical)
	_check(up_name == "B_Back", "rij 1 omhoog -> B_Back (%s)" % up_name)
	var col4: Control = cards[str(chars[3].get("m_Name", ""))]
	col4.grab_focus()
	await _frames(2)
	await _press(JOY_BUTTON_DPAD_RIGHT)
	_check(_focus() == col4, "kolom 4 rechts: niets (%s)" % _fname())

	# ---- muis op een skin = die skin kiezen (OnSkinHover)
	cs.call("_select", "Fox")
	(cards["Fox"] as Control).grab_focus()
	await _frames(3)
	var hb: Array = cs.get("_skin_btns")
	if hb.size() > 2:
		# headless komt de muis nooit 'in' het venster (geen hover-meldingen): het signaal zelf, zoals Godot het geeft
		(hb[2] as Control).mouse_entered.emit()
		await _frames(2)
		_check(_focus() == hb[2] and int(cs.get("_skin_sel")) == 2, "muis op skin 2: gekozen (%s, skin %s)" % [_fname(), cs.get("_skin_sel")])
	else:
		_check(false, "Fox heeft geen 3 skins")
	(cards["Fox"] as Control).grab_focus()
	await _frames(2)

	# ---- pc-stand: bewaarde menumodellen (LRU 4), de idle begint opnieuw (eigen optimalisatie, zelfde beeld)
	if not bool(load("res://scripts/core/quality.gd").call("low_end")):
		await _pc_cache_checks(cs, world)

	# ---- LOW_END: bewaarde menumodellen en skinrijen, een nieuw model pas als de selectie stilstaat (eigen optimalisatie)
	await _cache_checks(cs, world, cards)

	# ---- draaien: rechter stick en slepen
	cs.call("_select", "Fox")
	(cards["Fox"] as Control).grab_focus()
	await _frames(3)
	var model: Node3D = world.get("_model")
	if model == null:
		_check(false, "geen menumodel")
	else:
		var r0 := model.rotation.y
		_axis(JOY_AXIS_RIGHT_X, 1.0)
		await _frames(10)
		_axis(JOY_AXIS_RIGHT_X, 0.0)
		await _frames(2)
		var r1 := model.rotation.y
		var d1 := wrapf(r1 - r0, -PI, PI)
		_check(absf(d1) > 0.01, "rechter stick: het model draait (%.3f -> %.3f)" % [r0, r1])
		await _secs(1.0)
		var r2 := model.rotation.y
		await _drag(Vector2(990, 700), Vector2(1090, 700))
		await _frames(5)
		var r3 := model.rotation.y
		var d3 := wrapf(r3 - r2, -PI, PI)
		_check(absf(d3) > 0.01 and signf(d3) == signf(d1), "slepen naar rechts: zelfde kant als de stick (%.3f -> %.3f)" % [r2, r3])

	await _back_to_menu()
	print("[pad-char] %s (%d failed)" % ["PASS" if _fails == 0 else "FAIL", _fails])
	quit(0 if _fails == 0 else 1)


## De pc-stand van menu_world.gd (model_cache -1 = MODEL_CACHE_PC 4, model_settle 0): een nieuw personage meteen; terug
## naar een bewaard personage = hetzelfde model, zichtbaar, de idle op 0, niets gebouwd; het vijfde verdringt het oudste.
func _pc_cache_checks(cs: Control, world: Node) -> void:
	var free_chars: Array = []
	for cd in (cs.get("_chars") as Array):
		if bool(cs.call("is_available", cd)):
			free_chars.append(str(cd.get("m_Name", "")))
	if free_chars.size() < 6:
		_check(false, "te weinig vrije personages voor de pc-cacheproef")
		return
	world.call("rebuild_models")
	await _frames(3)
	cs.call("_select", free_chars[0])
	await _frames(2)
	var m0: Node = world.get("_model")
	var b0: int = world.get("models_built")
	cs.call("_select", free_chars[1])
	await _frames(30)                        # de idle loopt even (het bewaarde model staat stil)
	cs.call("_select", free_chars[0])
	var ap: Variant = m0.get("anim") if m0 else null
	var pos := (ap as AnimationPlayer).current_animation_position if ap is AnimationPlayer else -1.0
	_check(world.get("_model") == m0 and int(world.get("models_built")) == b0 + 1 and (m0 as Node3D).visible
		and m0.process_mode == Node.PROCESS_MODE_INHERIT and pos >= 0.0 and pos < 0.05,
		"pc: terug naar %s = hetzelfde model, idle op %.3f s, 1 nieuw model gebouwd" % [free_chars[0], pos])
	for k in range(1, 6):
		cs.call("_select", free_chars[k])
		await _frames(2)
	var parked: Dictionary = world.get("_parked")
	_check(parked.size() == 4 and not parked.has(free_chars[0]) and parked.has(free_chars[4]),
		"pc: hoogstens 4 bewaard, het langst niet gebruikte (%s) eruit (%s)" % [free_chars[0], ", ".join(parked.keys())])


## Wisselen op LOW_END (menu_world.gd model_cache/model_settle, character_select.gd skin_cache), hier aangezet zoals de
## Switch-stand: snel na elkaar kiezen bouwt een model, terug naar een personage van net bouwt niets, een skin die komt
## terwijl het model nog moet komen staat er daarna op, en een bewaarde skinrij komt terug zolang slot/aankoop gelijk zijn.
func _cache_checks(cs: Control, world: Node, cards: Dictionary) -> void:
	var mc0: int = world.get("model_cache")
	var ms0: int = world.get("model_settle")
	var sc0: int = cs.get("skin_cache")
	world.set("model_cache", 24)
	world.set("model_settle", 2)
	cs.set("skin_cache", 1)
	cs.call("_select", "Fox")
	await _frames(4)
	world.call("rebuild_models")             # met --low-end staan er al bewaarde modellen van eerder in deze test
	await _frames(3)
	var b0: int = world.get("models_built")
	var fox_model: Node = world.get("_model")
	cs.call("_select", "Calcium")
	cs.call("_select", "Knight")
	var b_now: int = world.get("models_built")
	await _frames(4)
	var b1: int = world.get("models_built")
	_check(b_now == b0 and b1 == b0 + 1 and str(world.get("_model_char")) == "Knight",
		"snel kiezen (Calcium, Knight): 1 model gebouwd, na het stilstaan (%d -> %d -> %d, %s)" % [b0, b_now, b1, world.get("_model_char")])
	var knight_model: Node = world.get("_model")
	cs.call("_select", "Fox")
	var b2: int = world.get("models_built")
	_check(b2 == b1 and world.get("_model") == fox_model and (fox_model as Node3D).visible
		and knight_model.process_mode == Node.PROCESS_MODE_DISABLED and not (knight_model as Node3D).visible,
		"terug naar Fox: hetzelfde model meteen terug, niets gebouwd; Knight verborgen en stil")
	# skin die komt terwijl het model nog moet komen
	cs.call("_select", "Megachad")
	var mc_skins: Array = cs.get("_skins")
	var want := 1 if mc_skins.size() > 1 else 0
	cs.call("select_skin", want)
	var ps: int = world.get("_pending_skin")
	var still_fox: bool = world.get("_model") == fox_model
	await _frames(4)
	_check(ps == want and still_fox and str(world.get("_model_char")) == "Megachad" and int(world.get("_skin_on")) == want,
		"skin gekozen voor het model er stond: bewaard (%d, niet op Fox), daarna op het model (skin %s)" % [ps, world.get("_skin_on")])
	# een richting ingedrukt (bladeren met de herhaling): geen tussenliggend model; los = bouwen; blijft hij ingedrukt
	# (vasthouden aan de rand), dan toch na MODEL_HOLD_MAX_S
	var free_chars: Array = []
	for cd in (cs.get("_chars") as Array):
		var nm := str(cd.get("m_Name", ""))
		if not nm in ["Fox", "Knight", "Calcium", "Megachad", "TonyMcZoom"] and bool(cs.call("is_available", cd)):
			free_chars.append(nm)
	if free_chars.size() >= 2:
		var bx: int = world.get("models_built")
		Input.action_press(&"ui_down")
		cs.call("_select", free_chars[0])
		await _frames(5)
		var b_held: int = world.get("models_built")
		Input.action_release(&"ui_down")
		await _frames(3)
		var b_rel: int = world.get("models_built")
		Input.action_press(&"ui_down")
		cs.call("_select", free_chars[1])
		await _frames(3)
		var b_held2: int = world.get("models_built")
		await _secs(0.5)
		var b_cap: int = world.get("models_built")
		Input.action_release(&"ui_down")
		await _frames(2)
		_check(b_held == bx and b_rel == bx + 1 and b_held2 == bx + 1 and b_cap == bx + 2,
			"richting ingedrukt: geen model (%d), los: gebouwd (%d); vastgehouden: na 0,35 s toch (%d -> %d)" % [b_held - bx, b_rel - bx, b_held2 - bx, b_cap - bx])
	else:
		_check(false, "geen twee vrije personages voor de bladerproef")
	# skinrij van Tony bewaard en terug
	cs.call("_select", "TonyMcZoom")
	await _frames(2)
	var t_btn: Variant = (cs.get("_skin_btns") as Array)[0]
	cs.call("_select", "Fox")
	await _frames(2)
	var hidden_ok := not (t_btn as Control).is_visible_in_tree()
	cs.call("_select", "TonyMcZoom")
	await _frames(2)
	_check(hidden_ok and (cs.get("_skin_btns") as Array)[0] == t_btn and (t_btn as Control).is_visible_in_tree(),
		"skinrij van TonyMcZoom bewaard (verborgen bij Fox) en terug zonder bouwen")
	# andere mod/stand: alles opnieuw
	var b3: int = world.get("models_built")
	world.call("rebuild_models")
	await _frames(3)
	_check((world.get("_parked") as Dictionary).is_empty() and int(world.get("models_built")) == b3 + 1
		and str(world.get("_model_char")) == "TonyMcZoom", "rebuild_models: bewaarde modellen weg, het huidige nieuw")
	world.set("model_cache", mc0)
	world.set("model_settle", ms0)
	cs.set("skin_cache", sc0)
	cs.call("_select", "Fox", true)
	(cards["Fox"] as Control).grab_focus()
	await _frames(4)


## Punt i (terug uit een run, main_menu.gd): Run.go_to_menu -> zwart -> het nieuwe menu houdt het zwart, tekent geen 3D
## en negeert invoer tot de vensters vooraf gebouwd zijn; dan in ~1,0 s (echte tijd) terugvervagen.
func _back_to_menu() -> void:
	var run: Node = root.get_node("/root/Run")
	var old := current_scene
	run.call("go_to_menu")
	var menu: Node = null
	for i in 600:
		await process_frame
		if current_scene != old and current_scene != null and current_scene.is_node_ready():
			menu = current_scene
			break
	if menu == null:
		_check(false, "terug naar het menu: geen nieuw menu")
		return
	var tr: Node = run.get("transition")
	var rect: CanvasItem = tr.get("_rect")
	var held := bool(menu.get("_hold"))
	var no3d := root.disable_3d
	_check(held and no3d and is_equal_approx(rect.modulate.a, 1.0), "terug: zwart gehouden (alfa %.2f), 3D uit" % rect.modulate.a)
	_btn(JOY_BUTTON_A, true)                    # A tijdens het zwart: telt niet
	await _frames(2)
	_btn(JOY_BUTTON_A, false)
	var t0 := Time.get_ticks_usec()
	while bool(menu.get("_hold")) and Time.get_ticks_usec() - t0 < 6000000:
		await process_frame
	var t_hold := (Time.get_ticks_usec() - t0) / 1000000.0
	var cs: Variant = (menu.get("_screens") as Dictionary).get("char")
	_check(not bool(menu.get("_hold")) and (menu.get("_prebuild") as Array).is_empty() and not root.disable_3d,
		"vensters gebouwd, zwart los na %.2f s, 3D weer aan" % t_hold)
	_check(cs == null or not (cs as Control).visible, "A tijdens het zwart opende niets")
	var t1 := Time.get_ticks_usec()
	var a_half := -1.0
	while rect.modulate.a > 0.0 and Time.get_ticks_usec() - t1 < 3000000:
		await process_frame
		if a_half < 0.0 and rect.modulate.a <= 0.5:
			a_half = (Time.get_ticks_usec() - t1) / 1000000.0
	var t_fade := (Time.get_ticks_usec() - t1) / 1000000.0
	_check(rect.modulate.a == 0.0 and t_fade > 0.85 and t_fade < 1.3 and a_half > 0.35 and a_half < 0.7,
		"terugvervagen in %.2f s (half na %.2f s), echte tijd" % [t_fade, a_half])


func _focus() -> Control:
	return root.gui_get_focus_owner()


func _fname() -> String:
	var f := root.gui_get_focus_owner()
	return str(f.name) if f else "<geen>"


## De skin-materialen op het menumodel (per vlak; apply_skin maakt steeds nieuwe).
func _skin_mats(world: Node) -> Array:
	var model: Node = world.get("_model")
	var sk: Variant = model.get("_skinned") if model else null
	var out := []
	if sk is MeshInstance3D and (sk as MeshInstance3D).mesh:
		for i in (sk as MeshInstance3D).mesh.get_surface_count():
			out.append((sk as MeshInstance3D).get_surface_override_material(i))
	return out


func _has_text(n: Node, needle: String) -> bool:
	if (n is Label or n is RichTextLabel) and (n as CanvasItem).is_visible_in_tree():
		var t: String = (n as Label).text if n is Label else (n as RichTextLabel).get_parsed_text()
		if needle in t:
			return true
	for c in n.get_children():
		if _has_text(c, needle):
			return true
	return false


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _secs(t: float) -> void:
	await create_timer(t, true, false, true).timeout


func _press(b: JoyButton) -> void:
	_btn(b, true)
	await _frames(2)
	_btn(b, false)
	await _frames(2)


func _btn(b: JoyButton, pressed: bool) -> void:
	var ev := InputEventJoypadButton.new()
	ev.device = 0
	ev.button_index = b
	ev.pressed = pressed
	ev.pressure = 1.0 if pressed else 0.0
	Input.parse_input_event(ev)


func _axis(ax: JoyAxis, v: float) -> void:
	var ev := InputEventJoypadMotion.new()
	ev.device = 0
	ev.axis = ax
	ev.axis_value = v
	Input.parse_input_event(ev)


func _axis_tap(ax: JoyAxis) -> void:
	_axis(ax, 1.0)
	await _frames(2)
	_axis(ax, 0.0)
	await _frames(2)


func _tap(c: Control) -> void:
	if c == null:
		_check(false, "geen knop om te tikken")
		return
	await _tap_at(c.get_global_transform_with_canvas() * (c.size * 0.5))


## Een tik met een vinger op viewport-punt `p` (Godot maakt er muis van, zoals op de Switch).
func _tap_at(p: Vector2) -> void:
	var w := root.get_final_transform() * p
	for pressed in [true, false]:
		var ev := InputEventScreenTouch.new()
		ev.index = 0
		ev.position = w
		ev.pressed = pressed
		Input.parse_input_event(ev)
		await _frames(2)


## Slepen met een vinger van `a` naar `b` (canvas-punten, 1920 x 1080).
func _drag(a: Vector2, b: Vector2) -> void:
	var xf := root.get_final_transform()
	var t := InputEventScreenTouch.new()
	t.index = 0
	t.position = xf * a
	t.pressed = true
	Input.parse_input_event(t)
	await _frames(2)
	for k in 5:
		var d := InputEventScreenDrag.new()
		d.index = 0
		d.position = xf * a.lerp(b, (k + 1) / 5.0)
		d.relative = xf.basis_xform((b - a) / 5.0)
		Input.parse_input_event(d)
		await _frames(1)
	var u := InputEventScreenTouch.new()
	u.index = 0
	u.position = xf * b
	u.pressed = false
	Input.parse_input_event(u)
	await _frames(2)
