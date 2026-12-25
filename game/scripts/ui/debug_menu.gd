extends CanvasLayer
## Debug-/testmenu (EIGEN TOEVOEGING, megakip 19-10 punt t; niet in het origineel) [A]: stel een meetscenario samen en start
## het (scripts/tools/bench.gd), en zet beeldstanden om de menu-waas te zoeken (tab Beeld, meteen zichtbaar, niet bewaard).
## Open: Instellingen > Other > "Debug" (afspraak C2: Switch, of pc met `-- --debug-menu`), of LB + RB ingedrukt houden en
## Y (hoofdmenu, of in een run: dan eerst het pauzemenu), of F9 op de pc. Besturing: pijltjes/D-pad omhoog-omlaag = rij,
## links-rechts = waarde (houd vast: sneller), A = kiezen/aan-uit, X = standaard, Y = +10, LB/RB = tab, LT/RT of
## PgUp/PgDn = 10 rijen, B = dicht. Modaal: alle toetsen en knoppen blijven in dit menu (_input), niets gaat naar de
## instellingen of het pauzemenu eronder. In tab Beeld is het scherm rond het kader niet donker, en "Kader verbergen"
## haalt het menu PEEK_SECS s weg (een knop haalt het eerder terug): zo is de menuwereld te zien.
## Switch-test 7 (golf 3, stap U1): de tab Beeld heeft ook A/B-rijen voor het 30 fps-plan (natuurkunde 50/30 Hz, beeldplafond,
## tikken per beeld, projectiel-pool, effecten parkeren, mist-cull objecten, animatiegroepen) en, alleen op de Switch, het
## lader-profiel (schrijft save/config_test.txt naast config.txt via BenchGate.write_loader_profile; config.txt zelf verandert niet;
## geldt na een herstart). Zie quality.gd.
## Bouwt uit gewone Controls (ui_kit.gd), geen dump: dit scherm bestaat in het origineel niet.

signal closed

const K := preload("res://scripts/ui/ui_kit.gd")
const BENCH := preload("res://scripts/tools/bench.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const QUALITY := preload("res://scripts/core/quality.gd")
const TAB_MEASURE := 5
const TAB_VIEW := 6
## Lader-profielen (tab Beeld, alleen Switch): de namen die BenchGate.write_loader_profile(naam) -> bool krijgt. Wat elk profiel in
## save/config_test.txt zet (de lader leest het na config.txt; elke sleutel daarin wint), bepaalt BenchGate (groep R;
## megabonk-nx/README.md, "Testprofiel"); hier alleen de keuze en de melding "herstart".
const LOADER_PROFILES := ["gewoon", "render", "render+kernen", "render+30"]
## Voor tests: de rij Lader-profiel ook zonder de Switch tonen.
static var force_loader_row := false
## Het laatst geschreven lader-profiel (onthouden zolang het spel draait). Samenvoegen golf 3: de rij toont de stand uit
## save/config_test.txt (BenchGate.read_loader_profile), ook na een herstart; deze waarde alleen als die functie ontbreekt.
static var loader_profile := "gewoon"

const ROW_H := 54.0
const DIM_ALPHA := 0.78
const PEEK_SECS := 5.0                    # tab Beeld: zo lang het kader weg om de menuwereld te zien
const ACCEL := [[0, 1], [6, 2], [14, 5], [26, 10], [44, 25]]      # na zoveel herhalingen (16 per s) zoveel stappen tegelijk
const FOREST_ENEMIES := ["GoblinWeak", "GoblinStrong", "GoblinTank", "Slime", "Bee", "BoomerSpider", "Golem", "Skeleton",
	"SkeletonArmored", "Ghoul", "Ghost", "GhostGreater", "GhostPurple", "GhostRed", "SkeletonGold", "SkeletonXp",
	"Miniboss_Golem", "Miniboss_Pig", "EntStage1", "EntStage2", "EntStage3", "Bandit", "Bush"]

var scn: Dictionary = {}
var _bench: Node = null                   # de Bench die dit scherm opende (scripts/tools/bench.gd)
var in_run := false                       # geopend in een lopende run: START past het toe in plaats van een nieuwe run
var _tab := 0
var _tabs: Array = []                     # [{name, rows}]
var _rows: Array = []                     # rijen van de open tab: [{btn, spec}]
var _root: Control
var _title: Label
var _tab_box: HBoxContainer
var _scroll: ScrollContainer
var _list: VBoxContainer
var _foot: Label
var _info: Label
var _echo := 0                            # herhalingen van de ingedrukte richting (voor de versnelling)
var _last_dir := 0
var _names := {}                          # "weapons"/"tomes"/"items"/"enemies"/"chars" -> Array van namen
var _prev_focus: Control = null           # had de focus voor dit menu (Instellingen, pauzemenu): krijgt hem terug bij B
var _dim: ColorRect
var _po_open := 10                        # Particle Opacity (x10) bij het openen: X zet hem daarop terug
var _peek_id := 0                         # telt elke "Kader verbergen" (een oude timer laat het nieuwe verbergen staan)
var _peek_row := -1                       # rij met de focus voor het verbergen (verborgen Controls verliezen hem)
var _notice := ""                         # melding op de infoeregel (bv. "herstart het spel"); weg bij een andere rij of tab
var _notice_sticky := false               # de melding blijft ook bij een andere rij staan (lader-profiel), tot een andere tab
var _hint := ""                           # uitleg van de rij met de focus (spec.hint), op de infoeregel van tab Beeld
var gate_override: Node = null            # voor tests: een eigen BenchGate (anders de autoload)


func _ready() -> void:
	layer = 125
	process_mode = Node.PROCESS_MODE_ALWAYS
	_prev_focus = get_viewport().gui_get_focus_owner()
	_po_open = roundi(float(Settings.get_value("particle_opacity")) * 10.0)
	_root = Control.new()
	_root.name = "Root"
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)
	get_viewport().size_changed.connect(_rescale)
	_rescale()
	_lists()
	_build_frame()
	_build_tabs()
	_show_tab(0)


## Een nieuw scherm met dit scenario (een kopie: annuleren verandert niets).
func setup(p_scn: Dictionary, p_in_run: bool, p_bench: Node) -> void:
	scn = p_scn.duplicate(true)
	in_run = p_in_run
	_bench = p_bench


func _rescale() -> void:
	_root.size = K.scale_layer(self, get_viewport())


func _lists() -> void:
	var w: Array = Array(BENCH.weapon_names())
	_names["weapons"] = w
	_names["tomes"] = BENCH.tome_names()
	_names["items"] = BENCH.item_names()
	_names["chars"] = BENCH.character_names()
	var en: Array = BENCH.enemy_names()
	var first: Array = []
	for n in FOREST_ENEMIES:
		if n in en:
			first.append(n)
	for n in en:
		if not n in first:
			first.append(n)
	_names["enemies"] = first


# ================================================================ opbouw

func _build_frame() -> void:
	_dim = K.rect(Color(0, 0, 0, DIM_ALPHA))
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(_dim)
	var fr: Control = K.frame(K.C_WINDOW_BG, 18)
	fr.name = "Frame"
	fr.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	fr.custom_minimum_size = Vector2(1500, 960)
	fr.size = Vector2(1500, 960)
	fr.position = Vector2(210, 60)
	_root.add_child(fr)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	fr.add_child(v)
	_title = K.label("DEBUG / TEST", 40, Color("ffe88a"), HORIZONTAL_ALIGNMENT_CENTER, 6)
	v.add_child(_title)
	_tab_box = HBoxContainer.new()
	_tab_box.add_theme_constant_override("separation", 12)
	_tab_box.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(_tab_box)
	_scroll = ScrollContainer.new()
	_scroll.custom_minimum_size = Vector2(1440, 700)
	_scroll.follow_focus = true
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(_scroll)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 4)
	_list.custom_minimum_size = Vector2(1420, 0)
	_scroll.add_child(_list)
	_info = K.label("", 22, Color("9ad0ff"), HORIZONTAL_ALIGNMENT_CENTER, 3)
	v.add_child(_info)
	_foot = K.label("", 22, Color("c5e6ec"), HORIZONTAL_ALIGNMENT_CENTER, 3)
	v.add_child(_foot)


func _build_tabs() -> void:
	_tabs = [
		{"name": "Scenario", "rows": _rows_scenario()},
		{"name": "Vijanden", "rows": _rows_enemies()},
		{"name": "Wapens", "rows": _rows_list("weapons", BENCH.WEAPON_MAX, "Niveau", 1, true)},
		{"name": "Tomes", "rows": _rows_list("tomes", BENCH.TOME_MAX, "Niveau", 1, false)},
		{"name": "Items", "rows": _rows_list("items", 9, "Aantal", 1, false)},
		{"name": "Meten", "rows": _rows_measure()},
		{"name": "Beeld", "rows": _rows_view()},
	]
	for i in _tabs.size():
		var b := K.button(str(_tabs[i].name), K.C_BTN_NEUTRAL, 26, Vector2(180, 48))
		b.focus_mode = Control.FOCUS_NONE         # tabs wisselen met LB/RB, de focus blijft in de lijst
		b.pressed.connect(_show_tab.bind(i))
		_tab_box.add_child(b)


# Rijen. spec: {label, kind: enum|int|bool|button, get, set, opts (enum), lo, hi, step, text (Callable -> String), def}

func _rows_scenario() -> Array:
	var presets: Array = ["eigen"]
	presets.append_array(BENCH.PRESETS.keys())
	return [
		_enum("Voorinstelling", presets, func() -> String: return str(scn.get("preset", "eigen")), func(v: Variant) -> void: _load_preset(str(v))),
		_enum("Personage", _names.chars, func() -> String: return str(scn.character), func(v: Variant) -> void: scn.character = str(v)),
		_enum("Tier", [1, 2, 3], func() -> int: return int(scn.tier) + 1, func(v: Variant) -> void: scn.tier = int(v) - 1),
		_enum("Stage", [1, 2, 3, "arena"], func() -> Variant: return "arena" if str(scn.stage) == "final" else int(scn.stage) + 1,
			func(v: Variant) -> void: scn.stage = "final" if str(v) == "arena" else int(v) - 1),
		_int("Zaad (vaste kaart)", 1, 99, 1, func() -> int: return int(scn.seed), func(v: int) -> void: scn.seed = v, 7),
		_int("Speler-level", 1, 100, 1, func() -> int: return int(scn.level), func(v: int) -> void: scn.level = v, 1),
		_int("Stage-klok (min)", 0, 20, 1, func() -> int: return int(float(scn.clock) / 60.0), func(v: int) -> void: scn.clock = float(v) * 60.0, 0,
			func(v: int) -> String: return "%d:00%s" % [v, "  (eindzwerm vanaf 10)" if v >= 10 else ""]),
		_int("Eindzwerm-klok (s)", -10, 720, 10, func() -> int: return int(float(scn.final_swarm)), func(v: int) -> void: scn.final_swarm = float(v), -10,
			func(v: int) -> String: return "uit" if v < 0 else "%d s" % v),
		_bool("God-modus", func() -> bool: return bool(scn.god), func(v: bool) -> void: scn.god = v),
		_enum("Speler", ["loopt", "staat stil"], func() -> String: return "loopt" if str(scn.bot) == "arcs" else "staat stil",
			func(v: Variant) -> void: scn.bot = "arcs" if str(v) == "loopt" else "still"),
		_bool("Gewone vijanden van de stage", func() -> bool: return bool(scn.natural), func(v: bool) -> void: scn.natural = v),
		_bool("Vijanden bijvullen tot het aantal", func() -> bool: return bool(scn.hold), func(v: bool) -> void: scn.hold = v),
		_bool("Level-up-schermen blokkeren (geen XP)", func() -> bool: return bool(scn.block_xp), func(v: bool) -> void: scn.block_xp = v),
	]


func _rows_enemies() -> Array:
	var rows: Array = []
	var groups: Array = scn.enemies
	while groups.size() < 4:
		groups.append({"type": "", "n": 0})
	for gi in 4:
		var g: Dictionary = groups[gi]
		rows.append(_enum("Groep %d soort" % (gi + 1), ["-"] + _names.enemies, func() -> String: return str(g.type) if str(g.type) != "" else "-",
			func(v: Variant) -> void: g.type = "" if str(v) == "-" else str(v)))
		rows.append(_int("Groep %d aantal" % (gi + 1), 0, 700, 1, func() -> int: return int(g.n), func(v: int) -> void: g.n = v, 0))
	rows.append(_enum("Afstand tot de speler (m)", ["8-20", "20-40", "40-70"], func() -> String: return "%d-%d" % [int(scn.ring[0]), int(scn.ring[1])],
		func(v: Variant) -> void:
			var p := str(v).split("-")
			scn.ring = [float(p[0]), float(p[1])]))
	rows.append(_int("Bijvullen (per s)", 20, 500, 10, func() -> int: return int(scn.refill), func(v: int) -> void: scn.refill = v, 200))
	return rows


## Lijst (wapens/tomes/items): elke naam een rij met een niveau of aantal; 0 = uit. A: aan (laatste niveau, of 1) / uit.
func _rows_list(which: String, hi: int, label: String, step: int, weapons: bool) -> Array:
	var rows: Array = []
	var d: Dictionary = scn[which]
	for n in _names[which]:
		var nm: String = n
		var spec := _int(nm, 0, hi, step, func() -> int: return int(d.get(nm, 0)),
			func(v: int) -> void:
				if v <= 0:
					d.erase(nm)
				else:
					d[nm] = v, 0,
			func(v: int) -> String: return "uit" if v <= 0 else "%s %d" % [label, v])
		spec["toggle_to"] = 1
		rows.append(spec)
	return rows


func _rows_measure() -> Array:
	return [
		_enum("Meetduur (s)", [10, 20, 30, 45, 60, 120], func() -> int: return int(scn.secs), func(v: Variant) -> void: scn.secs = float(v)),
		_enum("Opwarmen (s)", [2, 3, 5, 8], func() -> int: return int(scn.warmup), func(v: Variant) -> void: scn.warmup = float(v)),
		_enum("Regel per (s)", [2, 5, 10], func() -> int: return int(scn.window), func(v: Variant) -> void: scn.window = float(v)),
		_bool("Alleen opbouwen, niet meten", func() -> bool: return not bool(scn.get("measure", true)), func(v: bool) -> void: scn.measure = not v),
		_bool("Switch-schatting (ongekalibreerd)", func() -> bool: return bool(scn.get("switch_model", false)), func(v: bool) -> void: scn.switch_model = v),
		_button("START" if not in_run else "TOEPASSEN IN DEZE RUN", _start),
		_button("Standaardwaarden", _defaults),
	]


## Tab Beeld: standen die meteen gelden (Quality.overrides, niet bewaard; na een herstart weer de gewone tabel). Voor de
## menu-waas (megakip 19-10 punt a): gloed, scherptediepte (kwaliteit, vorm, jitter, dichtbij wazig) en de 3D-schaal. Particle
## Opacity is megakips gewone instelling (wel bewaard): bij 0 kosten de effecten minder; X zet hem terug op de waarde bij
## het openen. Sinds Switch-test 7 (golf 3, stap U1) staan er tussen "Max vijanden tegelijk" en Particle Opacity ook de A/B-rijen
## van het 30 fps-plan (_rows_ab) en, alleen op de Switch, het lader-profiel.
func _rows_view() -> Array:
	var rows: Array = [
		_enum("Gloed (glow) in het menu", ["aan", "uit"], func() -> String: return "aan" if bool(QUALITY.value("menu_glow", true)) else "uit",
			func(v: Variant) -> void: _view("menu_glow", str(v) == "aan")),
		_enum("Scherptediepte: kwaliteit", ["zeer laag", "laag", "middel", "hoog"],
			func() -> String: return ["zeer laag", "laag", "middel", "hoog"][clampi(int(QUALITY.value("dof_quality", QUALITY.pc_dof_quality())), 0, 3)],
			func(v: Variant) -> void: _view("dof_quality", ["zeer laag", "laag", "middel", "hoog"].find(str(v)))),
		_enum("Scherptediepte: vorm", ["box", "hexagon", "cirkel"],
			func() -> String: return ["box", "hexagon", "cirkel"][clampi(int(QUALITY.value("dof_shape", QUALITY.pc_dof_shape())), 0, 2)],
			func(v: Variant) -> void: _view("dof_shape", ["box", "hexagon", "cirkel"].find(str(v)))),
		_bool("Scherptediepte: jitter", func() -> bool: return bool(QUALITY.value("dof_jitter", false)), func(v: bool) -> void: _view("dof_jitter", v)),
		_bool("Wazig dichtbij (near-blur, menu)", func() -> bool: return bool(QUALITY.value("menu_dof_near", true)), func(v: bool) -> void: _view("menu_dof_near", v)),
		_enum("3D-schaal in het menu", [0.5, 0.75, 1.0], func() -> float: return float(QUALITY.value("menu_render_scale", 1.0)),
			func(v: Variant) -> void: _view("menu_render_scale", float(v))),
		_enum("3D-schaal in het spel", [0.5, 0.75, 1.0], func() -> float: return float(QUALITY.value("render_scale", 1.0)),
			func(v: Variant) -> void: _view("render_scale", float(v))),
		_enum("Max vijanden tegelijk", [100, 150, 220, 300, 400, 550], func() -> int: return int(QUALITY.value("max_enemies", 550)),
			func(v: Variant) -> void: _view("max_enemies", int(v))),
	]
	rows.append_array(_rows_ab())
	rows.append_array([
		_int("Particle Opacity (instelling, wordt bewaard)", 0, 10, 1, func() -> int: return roundi(float(Settings.get_value("particle_opacity")) * 10.0),
			func(v: int) -> void: Settings.set_value("particle_opacity", float(v) / 10.0), _po_open,
			func(v: int) -> String: return "%d %%" % (v * 10)),
		_button("Kader %d s verbergen (menu bekijken)" % int(PEEK_SECS), _peek),
		_button("Beeldstanden terugzetten", _view_reset),
	])
	return rows


## A/B-rijen voor het 30 fps-plan (Switch-test 7, golf 3, stap U1). Elke rij zet een sleutel van quality.gd (Quality.overrides, niet
## bewaard, meteen geldig); de lezers vragen Quality.value(sleutel, pc-waarde). Zonder stand staat elke rij op de waarde die de
## lezer ziet: de LOW_END-tabel op de Switch (en --low-end), anders de pc-waarde. "Beeldstanden terugzetten" wist ze allemaal.
func _rows_ab() -> Array:
	var rows: Array = [
		_key_row("Natuurkunde (Hz, geldt vanaf de volgende run)", "physics_hz", 50, ["50 Hz", "30 Hz"], [50, 30],
			"Tikken per seconde. 50 = origineel, 30 = 1 tik per beeld bij 30 fps. Start daarna een nieuwe run.",
			"Natuurkunde %s: geldt vanaf de volgende run"),
		_key_row("Beeldplafond", "fps_cap", func() -> int: return 30 if Engine.max_fps == 30 else 0, ["uit", "30 fps"], [0, 30],
			"30 fps = vsync aan en hoogstens 30 beelden per s (zoals VSync Half). Uit = geen plafond hier."),
		_key_row("Tikken per beeld hoogstens", "physics_steps", func() -> int: return Engine.max_physics_steps_per_frame, ["4", "3", "2"], [4, 3, 2],
			"Hoogstens zoveel tikken per beeld. Minder = een zwaar stuk loopt trager, geen spiraal naar 8 fps."),
		_key_row("Projectiel-pool", "proj_pool", false, ["aan", "uit"], [true, false],
			"Projectielen hergebruiken in plaats van elk schot nieuw bouwen (gelijk spelverloop)."),
		_key_row("Effecten parkeren", "fx_park", false, ["aan", "uit"], [true, false],
			"Effecten zonder werk blijven geparkeerd in plaats van elk beeld mee te doen."),
		_key_row("Mist-cull objecten", "fog_cull_objects", false, ["aan", "uit"], [true, false],
			"Losse kaartobjecten voorbij de mistgrens verbergen (minder tekenopdrachten)."),
		_key_row("Animatiegroepen", "anim_phase_groups", 0, ["4", "8", "uit"], [4, 8, 0],
			"Vijanden van een soort animeren in 4 of 8 groepen gelijk (minder tekenopdrachten). Uit = los. Geldt voor nieuwe vijanden."),
		# samenvoegen golf 3 (FX <-> U): de andere drie FX1-sleutels (unity_fx.gd _fx1_read; LOW_END aan, pc uit)
		_key_row("Effect-tekens boven het plafond", "fx_tokens", false, ["aan", "uit"], [true, false],
			"Boven 8 tegelijk geen onzichtbaar treffer-effect meer, alleen de klank. Uit = zoals eerst (klank kan iets anders zijn)."),
		_key_row("Lege effecten overslaan", "fx_skip_empty", false, ["aan", "uit"], [true, false],
			"Alleen bij Particle Opacity 0: lege effecten niet bouwen, alleen de klank."),
		_key_row("Effecten vooraf bouwen", "fx_prewarm", false, ["aan", "uit"], [true, false],
			"Drukke effecten in het zwart vooraf bouwen (pool 64). Het bouwen zelf pas bij de volgende stage."),
	]
	if _loader_row_visible():
		var spec := _enum("Lader-profiel (na herstart)", LOADER_PROFILES, _loader_profile_now,
			func(v: Variant) -> void: _set_loader_profile(str(v)))
		spec["hint"] = "Schrijft save/config_test.txt (render-draad, kernen, 30 fps); config.txt blijft. Geldt na een herstart."
		rows.append(spec)
	return rows


## Een rij die één sleutel van Quality kiest uit vaste waarden: texts[i] (zo getoond) hoort bij values[i]. Wat de rij toont, volgt
## Quality.value(key, pc_value): de LOW_END-tabel, een stand van elders of anders de pc-waarde (ook een Callable voor een waarde
## die van de engine komt). notice (met één %s voor de gekozen tekst) komt op de infoeregel zodra je kiest.
func _key_row(label: String, key: String, pc_value: Variant, texts: Array, values: Array, hint: String, notice := "") -> Dictionary:
	var getter := func() -> String:
		var pcv: Variant = (pc_value as Callable).call() if pc_value is Callable else pc_value
		var cur: Variant = QUALITY.value(key, pcv)
		for i in values.size():
			if typeof(values[i]) == typeof(cur) and values[i] == cur:
				return str(texts[i])
		return str(cur)
	var setter := func(v: Variant) -> void:
		var i := texts.find(str(v))
		if i < 0:
			return
		_view(key, values[i])
		if notice != "":
			_notice = notice % str(texts[i])
	var spec := _enum(label, texts, getter, setter)
	spec["hint"] = hint
	return spec


## Rij Lader-profiel alleen op de Switch (OS-feature switch_nx; een test mag force_loader_row zetten).
func _loader_row_visible() -> bool:
	return force_loader_row or OS.has_feature("switch_nx")


## BenchGate (de autoload) of, voor een test, gate_override.
func _poort() -> Node:
	if gate_override != null and is_instance_valid(gate_override):
		return gate_override
	return get_tree().root.get_node_or_null("BenchGate")


## Wat de rij Lader-profiel toont: de stand in save/config_test.txt (BenchGate.read_loader_profile; 'eigen' = met de hand), anders
## het laatst geschreven profiel van dit spelproces (samenvoegen golf 3).
func _loader_profile_now() -> String:
	var gate := _poort()
	if gate != null and gate.has_method("read_loader_profile"):
		var r: Variant = gate.call("read_loader_profile")
		if r is String and str(r) != "":
			return str(r)
	return loader_profile


## Het lader-profiel in save/config_test.txt laten schrijven (BenchGate.write_loader_profile(naam) -> bool, groep R) en melden dat
## het spel opnieuw moet starten. Heeft de poort die functie niet, dan alleen een melding (de rij verandert niets).
func _set_loader_profile(name_: String) -> void:
	var gate := _poort()
	if gate == null or not gate.has_method("write_loader_profile"):
		_notice = "Lader-profiel: deze build kan config_test.txt niet schrijven (BenchGate.write_loader_profile ontbreekt)"
		_notice_sticky = true
		return
	_notice_sticky = true
	var r: Variant = gate.call("write_loader_profile", name_)     # samenvoegen golf 3 (review U): geen bool(null) als een poort niets geeft
	if r is bool and bool(r):
		loader_profile = name_
		_notice = "Lader-profiel '%s' staat in save/config_test.txt: herstart het spel" % name_
	else:
		_notice = "Lader-profiel '%s' kon niet in save/config_test.txt: niets veranderd" % name_
	if OS.has_feature("switch_nx") or float(QUALITY.value("perf_log", 0.0)) > 0.0:
		print("[debug] lader-profiel %s: %s" % [name_, _notice])


## Het kader even weg (tab Beeld): de standen blijven, na PEEK_SECS s of bij een knop komt het terug. Het menu blijft
## modaal (_input houdt de invoer vast).
func _peek() -> void:
	_peek_id += 1
	var id := _peek_id
	_peek_row = _focused()
	_root.visible = false
	get_tree().create_timer(PEEK_SECS, true, false, true).timeout.connect(func() -> void:
		if id == _peek_id and is_instance_valid(_root):
			_peek_end())


func _peek_end() -> void:
	_peek_id += 1
	_root.visible = true
	if _peek_row >= 0 and _peek_row < _rows.size():
		(_rows[_peek_row].btn as Button).grab_focus()


func _view_reset() -> void:
	QUALITY.clear_overrides(get_tree())
	print("[debug] beeldstanden terug naar de gewone tabel")
	_refresh()


## Een beeldstand meteen toepassen (en in het logboek, zodat megakips foto bij een stand past).
func _view(key: String, v: Variant) -> void:
	QUALITY.set_override(key, v, get_tree())
	print("[debug] beeld %s = %s" % [key, str(v)])


func _enum(label: String, opts: Array, getter: Callable, setter: Callable) -> Dictionary:
	return {"label": label, "kind": "enum", "opts": opts, "get": getter, "set": setter}


func _int(label: String, lo: int, hi: int, step: int, getter: Callable, setter: Callable, def: int, text: Callable = Callable()) -> Dictionary:
	return {"label": label, "kind": "int", "lo": lo, "hi": hi, "step": step, "get": getter, "set": setter, "def": def, "text": text}


func _bool(label: String, getter: Callable, setter: Callable) -> Dictionary:
	return {"label": label, "kind": "bool", "get": getter, "set": setter}


func _button(label: String, cb: Callable) -> Dictionary:
	return {"label": label, "kind": "button", "cb": cb}


# ================================================================ tonen

func _show_tab(i: int) -> void:
	_tab = posmod(i, _tabs.size())
	_notice = ""
	_notice_sticky = false
	_hint = ""
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	_rows.clear()
	if _tab == 1:
		_tabs[1].rows = _rows_enemies()
	if _tab == 5:
		_tabs[5].rows = _rows_measure()
	for k in _tab_box.get_child_count():
		(_tab_box.get_child(k) as Button).modulate = Color.WHITE if k == _tab else Color(0.7, 0.7, 0.7)
	_dim.color.a = 0.0 if _tab == TAB_VIEW else DIM_ALPHA      # tab Beeld: de menuwereld rond het kader zichtbaar
	for spec in _tabs[_tab].rows:
		var b := Button.new()
		b.flat = true
		b.focus_mode = Control.FOCUS_ALL
		b.custom_minimum_size = Vector2(1400, ROW_H)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var focus_box := K.flat(Color(0.2, 0.45, 0.3, 0.55), 6)
		b.add_theme_stylebox_override("focus", focus_box)
		b.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		b.add_theme_stylebox_override("hover", K.flat(Color(1, 1, 1, 0.08), 6))
		b.add_theme_stylebox_override("pressed", focus_box)
		var l := K.label(str(spec.label), 28, Color.WHITE, HORIZONTAL_ALIGNMENT_LEFT, 4)
		l.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		l.offset_left = 16
		b.add_child(l)
		var v := K.label("", 28, Color("ffe88a"), HORIZONTAL_ALIGNMENT_RIGHT, 4)
		v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		v.offset_right = -16
		b.add_child(v)
		b.gui_input.connect(_row_input.bind(spec, b))
		b.focus_entered.connect(_refresh_foot.bind(spec))
		_list.add_child(b)
		_rows.append({"btn": b, "spec": spec, "value": v})
		if spec.kind == "button":
			v.visible = false
	_refresh()
	if not _rows.is_empty():
		(_rows[0].btn as Button).grab_focus.call_deferred()
	_refresh_info()


func _refresh() -> void:
	for r in _rows:
		var spec: Dictionary = r.spec
		(r.value as Label).text = _value_text(spec)


func _value_text(spec: Dictionary) -> String:
	match spec.kind:
		"enum":
			return "< %s >" % str(spec.get.call())
		"bool":
			return "< %s >" % ("aan" if bool(spec.get.call()) else "uit")
		"int":
			var v: int = spec.get.call()
			var tx: Callable = spec.text
			return "< %s >" % (tx.call(v) if tx.is_valid() else str(v))
	return ""


func _refresh_info() -> void:
	_title.text = "DEBUG / TEST   (%s)" % ("in de run" if in_run else "nieuwe run")
	# een melding (geel) gaat voor; in tab Beeld daarna de uitleg van de rij met de focus (blauw), anders de gewone regel
	var shown := _notice if _notice != "" else (_hint if _tab == TAB_VIEW else "")
	_info.add_theme_color_override("font_color", Color("ffe88a") if _notice != "" else Color("9ad0ff"))
	if shown != "":
		_info.text = shown
		return
	var total := 0
	for g in scn.enemies:
		total += int(g.n) if str(g.type) != "" else 0
	var w := (scn.weapons as Dictionary).size()
	_info.text = "Vijanden %d  |  wapens %d  tomes %d  items %d  |  %s" % [total, w, (scn.tomes as Dictionary).size(),
		(scn.items as Dictionary).size(), BENCH.flags_text()]


func _refresh_foot(spec: Dictionary) -> void:
	_hint = str(spec.get("hint", ""))
	if not _notice_sticky:
		_notice = ""
	if _tab == TAB_VIEW:
		_refresh_info()
	var hint := "A kiezen   B dicht   LB/RB tab   links/rechts waarde (vasthouden = sneller)   X standaard   Y +10"
	if spec.kind == "button":
		hint = "A = uitvoeren   B dicht   LB/RB tab"
	_foot.text = hint


# ================================================================ invoer

## Modaal (zie boven): het menu is het laatste kind van root en krijgt _input als eerste. Toetsen, padknoppen en acties
## (ook de herhalingen van PadUiActions) verwerkt het zelf en houdt het hier; alleen de muis gaat via de knoppen (gui_input).
func _input(ev: InputEvent) -> void:
	var vp := get_viewport()
	if not _root.visible:                     # kader verborgen (tab Beeld): een knop of klik haalt het terug, verder niets
		if ev.is_pressed() and not ev.is_echo():
			_peek_end()
		if vp:
			vp.set_input_as_handled()
		return
	if ev is InputEventMouse:
		return
	if ev.is_action_pressed("ui_cancel") or ev.is_action_pressed("pause"):
		_close()
	elif ev is InputEventJoypadButton and ev.pressed and ev.button_index == JOY_BUTTON_LEFT_SHOULDER:
		_show_tab(_tab - 1)
	elif ev is InputEventJoypadButton and ev.pressed and ev.button_index == JOY_BUTTON_RIGHT_SHOULDER:
		_show_tab(_tab + 1)
	elif ev is InputEventKey and ev.pressed and not ev.echo and (ev.keycode == KEY_PAGEUP or ev.keycode == KEY_PAGEDOWN):
		_jump(-10 if ev.keycode == KEY_PAGEUP else 10)
	elif ev is InputEventJoypadMotion and (ev.axis == JOY_AXIS_TRIGGER_LEFT or ev.axis == JOY_AXIS_TRIGGER_RIGHT):
		if absf(ev.axis_value) > 0.6 and _echo_gate():
			_jump(-10 if ev.axis == JOY_AXIS_TRIGGER_LEFT else 10)
	elif ev.is_action_pressed("ui_up", true) or ev.is_action_pressed("ui_down", true):
		_jump(-1 if ev.is_action_pressed("ui_up", true) else 1)
	else:
		var cur := _focused()
		if cur >= 0:
			_row_input(ev, _rows[cur].spec, _rows[cur].btn)
	if vp:
		vp.set_input_as_handled()


func _focused() -> int:
	for k in _rows.size():
		if (_rows[k].btn as Button).has_focus():
			return k
	return -1


var _gate := 0.0


func _echo_gate() -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	if now < _gate:
		return false
	_gate = now + 0.25
	return true


func _jump(n: int) -> void:
	if _rows.is_empty():
		return
	var cur := _focused()
	var to := 0 if cur < 0 else clampi(cur + n, 0, _rows.size() - 1)
	(_rows[to].btn as Button).grab_focus()


func _row_input(ev: InputEvent, spec: Dictionary, btn: Button) -> void:
	var dir := 0
	if ev.is_action_pressed("ui_left", true):
		dir = -1
	elif ev.is_action_pressed("ui_right", true):
		dir = 1
	if dir != 0:
		if dir != _last_dir or not ev.is_echo():
			_echo = 0
		else:
			_echo += 1
		_last_dir = dir
		_step(spec, dir)
		if btn.has_focus():
			btn.accept_event()
		return
	if ev.is_action_released("ui_left") or ev.is_action_released("ui_right"):
		_echo = 0
		_last_dir = 0
	if ev.is_action_pressed("ui_accept") or (ev is InputEventMouseButton and not ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT):
		_activate(spec)
		btn.accept_event()
	elif ev is InputEventJoypadButton and ev.pressed and ev.button_index == JOY_BUTTON_X:
		_reset_row(spec)
		btn.accept_event()
	elif ev is InputEventJoypadButton and ev.pressed and ev.button_index == JOY_BUTTON_Y:
		_step(spec, 1, 10)
		btn.accept_event()


## Versnelling bij vasthouden (zelfde idee voor de schuiven in Instellingen, megakip 19-10 punt q).
func _accel() -> int:
	var m := 1
	for a in ACCEL:
		if _echo >= int(a[0]):
			m = int(a[1])
	return m


func _step(spec: Dictionary, dir: int, mult: int = 0) -> void:
	var m := mult if mult > 0 else _accel()
	match spec.kind:
		"enum":
			var opts: Array = spec.opts
			var cur: Variant = spec.get.call()
			var i := -1
			for k in opts.size():
				if str(opts[k]) == str(cur):
					i = k
			i = clampi(i + dir * (m if m < 10 else m / 5), 0, opts.size() - 1) if opts.size() > 1 else 0
			spec.set.call(opts[i])
		"bool":
			spec.set.call(dir > 0)
		"int":
			var v: int = spec.get.call()
			v = clampi(v + dir * int(spec.step) * m, int(spec.lo), int(spec.hi))
			spec.set.call(v)
	SFX.ui_select()
	_refresh()
	_refresh_info()


func _activate(spec: Dictionary) -> void:
	match spec.kind:
		"bool":
			spec.set.call(not bool(spec.get.call()))
		"button":
			SFX.ui_click()
			(spec.cb as Callable).call()
			return
		"int":
			if spec.has("toggle_to"):
				var v: int = spec.get.call()
				spec.set.call(0 if v > 0 else int(spec.toggle_to))
	SFX.ui_click()
	_refresh()
	_refresh_info()


func _reset_row(spec: Dictionary) -> void:
	if spec.kind == "int" and spec.has("def"):
		spec.set.call(int(spec.def))
	_refresh()
	_refresh_info()


# ================================================================ acties

func _load_preset(name_: String) -> void:
	if name_ == "eigen":
		scn.erase("preset")
		return
	var keep_seed: int = int(scn.seed)
	scn = BENCH.make_scenario(name_)
	scn.seed = keep_seed
	scn.preset = name_
	_tabs[2].rows = _rows_list("weapons", BENCH.WEAPON_MAX, "Niveau", 1, true)
	_tabs[3].rows = _rows_list("tomes", BENCH.TOME_MAX, "Niveau", 1, false)
	_tabs[4].rows = _rows_list("items", 9, "Aantal", 1, false)
	_show_tab(_tab)


func _defaults() -> void:
	var keep := int(scn.seed)
	scn = BENCH.make_scenario("leeg")
	scn.seed = keep
	_build_tabs_rows()
	_show_tab(_tab)


func _build_tabs_rows() -> void:
	_tabs[0].rows = _rows_scenario()
	_tabs[2].rows = _rows_list("weapons", BENCH.WEAPON_MAX, "Niveau", 1, true)
	_tabs[3].rows = _rows_list("tomes", BENCH.TOME_MAX, "Niveau", 1, false)
	_tabs[4].rows = _rows_list("items", 9, "Aantal", 1, false)


## De groepen met soort en aantal in het scenario zetten (lege groepen vallen weg).
func _final_scenario() -> Dictionary:
	var s := scn.duplicate(true)
	var groups: Array = []
	for g in s.enemies:
		if str(g.type) != "" and int(g.n) > 0:
			groups.append({"type": str(g.type), "n": int(g.n)})
	s.enemies = groups
	s.id = str(s.get("preset", "eigen")) if str(s.get("preset", "")) != "" else "eigen"
	s.quit = false
	return s


func _start() -> void:
	var s := _final_scenario()
	BENCH.last_menu_scenario = s.duplicate(true)
	BENCH.save_menu_scenario(s)
	closed.emit()
	queue_free()
	if in_run:
		_bench.start_in_run(s)
	else:
		_bench.start(s)


func _close() -> void:
	BENCH.last_menu_scenario = _final_scenario()
	BENCH.save_menu_scenario(BENCH.last_menu_scenario)
	closed.emit()
	queue_free()
	if _prev_focus != null and is_instance_valid(_prev_focus) and _prev_focus.is_visible_in_tree():
		_prev_focus.grab_focus.call_deferred()      # met de pad verder in het scherm eronder
