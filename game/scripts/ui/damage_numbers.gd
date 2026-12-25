extends Control
## Schadegetallen en meldingen in de wereld (DamageNumbers, C/DamageNumbers.c, EffectManager) [B].
## Luistert op Events.popup_text(text, wereldpositie, kleur). Een vaste pool labels (maximaal 100, maxHitNumbers; geen
## nieuwe nodes per klap). Beweging per getal: begin-schaal 0,1; gewenste schaal start op 5,0 en zakt naar 1,0 (dt x 4),
## de echte schaal volgt met dt x 10 (een "pop"); richting = willekeurig in een bol + naar de camera + omhoog, snelheid 8
## zakt naar 0,02 (dt x 6); levensduur 0,9 s zonder vervagen. Loopt op MyTime.delta: staat stil bij pauze en vensters.
## Het lettertype is alagard (het origineel gebruikt PressStart2P voor de getallen). [O]
## Switch-test 5, stap F1 (24-10):
## (a) Staat Damage Numbers op 0, dan koppelt dit onderdeel los van Events.popup_text (via Settings.setting_changed) en
##     draait _process niet meer: het origineel doet hetzelfde (EffectManager.NewDamageNumbers keert terug als
##     damage_numbers 0 is) [B]. Eerder bleef alleen het UI-knooppunt onzichtbaar (settings.gd) en liepen _on_popup en
##     _process door. Combat.deal maakt zijn tekst en emit nu alleen als Events.popup_text.has_connections().
## (b) Alleen LOW_END [A]: hoogstens `num_per_frame` (8) nieuwe gewone getallen per beeld en een pool van `num_pool` (40)
##     in plaats van 100. Een getal in een andere kleur dan wit (crit, mega-crit, meldingen) en een tekst die geen getal
##     is komen er altijd door. Bazen zijn aan de popup niet te herkennen (alleen tekst, plek en kleur) en vallen dus
##     onder de gewone getallen. Een overgeslagen getal trekt zijn toeval (3 x randf_range, soms randf) toch, zodat het
##     gedeelde toeval (crit-worpen) gelijk blijft.
## (c) De tekst van een label alleen zetten als hij anders is dan de vorige.

const K := preload("res://scripts/ui/ui_kit.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): schadegetallen
const QUALITY := preload("res://scripts/core/quality.gd")      # F1 (24-10): num_pool en num_per_frame (alleen LOW_END)

const POOL := 100               # maxHitNumbers [B]
const LIFETIME := 0.9           # [B]
const FONT_SIZE := 24           # standaardgrootte 24 [B], iets groter voor alagard
const START_SCALE := 0.1
const START_DESIRED := 5.0
const START_SPEED := 8.0
const PLAIN := Color(1, 1, 1)   # = Combat.COLOR_NORMAL: een gewoon schadegetal (crit, mega-crit en meldingen hebben een andere kleur)

var _labels: Array[Label] = []
# toestand per label (parallel aan _labels), in vaste lijsten in plaats van een Dictionary per getal (sneller, zelfde
# getallen: float = 64 bit zoals in een Dictionary, Vector3 = 32 bit zoals altijd)
var _active := PackedByteArray()
var _pos := PackedVector3Array()
var _dir := PackedVector3Array()
var _age := PackedFloat64Array()
var _scale := PackedFloat64Array()
var _desired := PackedFloat64Array()
var _speed := PackedFloat64Array()
var _tinted := PackedByteArray()         # 1 = font_color staat niet op wit (alleen bij een kleur met alfa < 1)
var _next := 0
var _live := PackedInt32Array()          # labels die nu lopen (_active = 1), in volgorde van aanzetten
var ui_scale := 1.0                      # wordt door ui_root gezet (schaal van de laag)
var _pool := POOL                        # aantal labels: pc 100, LOW_END num_pool (40) [F1]
var _txt := PackedStringArray()          # laatste tekst per label: alleen zetten als hij anders is [F1 c]
var _cap := 0                            # LOW_END: gewone getallen per beeld (0 = geen plafond, pc) [F1 b]
var _budget := 0                         # wat er in dit beeld nog bij mag
var _on := true                          # luistert op Events.popup_text (instelling Damage Numbers aan) [F1 a]


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pool = int(QUALITY.value("num_pool", POOL))
	_cap = int(QUALITY.value("num_per_frame", 0))
	_budget = _cap
	for i in _pool:
		var l := K.label("", FONT_SIZE, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 6)
		l.visible = false
		l.size = Vector2(300, 48)
		l.pivot_offset = l.size * 0.5
		add_child(l)
		_labels.append(l)
	_active.resize(_pool); _pos.resize(_pool); _dir.resize(_pool); _age.resize(_pool)
	_scale.resize(_pool); _desired.resize(_pool); _speed.resize(_pool); _tinted.resize(_pool); _txt.resize(_pool)
	Events.popup_text.connect(_on_popup)
	Settings.setting_changed.connect(_on_setting)
	_set_on(int(Settings.get_value("damage_numbers")) == 1)       # uit: meteen weer los


func _on_setting(setting_name: String, value: Variant, _old: Variant) -> void:
	if setting_name == "damage_numbers":
		_set_on(int(value) == 1)


## F1 (a): instelling Damage Numbers uit = geen luisteraar en geen _process (het origineel keert dan terug uit
## NewDamageNumbers [B]); de lopende labels gaan weg. Aan = weer luisteren.
func _set_on(on: bool) -> void:
	if on == _on:
		return
	_on = on
	if on:
		if not Events.popup_text.is_connected(_on_popup):
			Events.popup_text.connect(_on_popup)
	else:
		if Events.popup_text.is_connected(_on_popup):
			Events.popup_text.disconnect(_on_popup)
		for i in _live:
			_active[i] = 0
			_labels[i].visible = false
		_live = PackedInt32Array()
	set_process(on)


func _on_popup(text: String, world_pos: Vector3, color: Color) -> void:
	var pk := PERF_LOG.sys_in(PERF_LOG.S_NUM) if PERF_LOG.sys_on else -9   # [perf sys] meetpunt (24-10)
	# het toeval eerst en altijd getrokken (ook voor een overgeslagen getal): het gedeelde toeval blijft gelijk [F1 b]
	var rnd := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1))
	if rnd.length() > 1.0:
		rnd = rnd.normalized() * randf()
	if _cap > 0 and color == PLAIN and not text.is_empty() and text.unicode_at(0) >= 48 and text.unicode_at(0) <= 57:   # LOW_END: een gewoon getal (cijfer vooraan)
		if _budget <= 0:
			if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]
			return
		_budget -= 1
	var i := _next
	_next = (_next + 1) % _pool
	var l := _labels[i]
	if _txt[i] != text:
		_txt[i] = text
		l.text = text
	# Kleur via self_modulate (letters wit x kleur, zwarte rand blijft zwart): dezelfde pixels als font_color [M]
	# (vergeleken in de lineaire 2D van het project: 0 verschil), maar zonder thema-wissel. add_theme_color_override
	# kostte ~17 µs per getal (opnieuw vormgeven), zo'n 30 getallen per beeld in een zwerm. Alleen een kleur met
	# alfa < 1 gaat nog via font_color (dan zou de rand ook doorzichtiger worden).
	if color.a >= 1.0:
		if _tinted[i]:
			_tinted[i] = 0
			l.add_theme_color_override("font_color", Color.WHITE)
		l.self_modulate = color
	else:
		_tinted[i] = 1
		l.add_theme_color_override("font_color", color)
		l.self_modulate = Color.WHITE
	var cam := get_viewport().get_camera_3d()
	var toward := (cam.global_position - world_pos).normalized() if cam else Vector3.ZERO
	_pos[i] = world_pos
	_age[i] = 0.0
	if not _active[i]:
		_live.append(i)
	_active[i] = 1
	_scale[i] = START_SCALE
	_desired[i] = START_DESIRED
	_speed[i] = START_SPEED
	_dir[i] = rnd + toward + Vector3.UP
	l.visible = true
	l.scale = Vector2.ONE * START_SCALE
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]


## Alleen de lopende labels (_live), en plek, schaal en zichtbaar alleen zetten als ze anders zijn: zelfde beeld, maar
## geen lus over 100 labels en geen Control-aanroepen per beeld als er niets beweegt (pauze, venster open).
func _process(_delta: float) -> void:
	_budget = _cap                                # F1 b: een nieuw beeld, een nieuw budget
	if _live.is_empty():
		return                                    # geen getal aan: alle labels staan al uit
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		for i in _live:
			_labels[i].visible = false
		return
	var pk := PERF_LOG.sys_in(PERF_LOG.S_NUM) if PERF_LOG.sys_on else -9   # [perf sys]
	var dt := MyTime.delta
	var cpos := cam.global_position
	var keep := PackedInt32Array()
	for i in _live:
		var l := _labels[i]
		var age := _age[i] + dt
		_age[i] = age
		if age >= LIFETIME:
			_active[i] = 0
			l.visible = false
			continue
		keep.append(i)
		var des := lerpf(_desired[i], 1.0, minf(1.0, dt * 4.0))
		_desired[i] = des
		var sc := lerpf(_scale[i], des, minf(1.0, dt * 10.0))
		_scale[i] = sc
		var spd := lerpf(_speed[i], 0.02, minf(1.0, dt * 6.0))
		_speed[i] = spd
		var wp: Vector3 = _pos[i] + _dir[i] * spd * dt
		_pos[i] = wp
		if cam.is_position_behind(wp):
			if l.visible:
				l.visible = false
			continue
		if not l.visible:
			l.visible = true
		var sp := cam.unproject_position(wp) / maxf(ui_scale, 0.01)       # naar canvas-eenheden
		var at := sp - l.size * 0.5
		if l.position != at:
			l.position = at
		# wereld-canvas: verder weg = kleiner [O] (afstand 14 m = normale grootte)
		var near := clampf(14.0 / maxf(cpos.distance_to(wp), 1.0), 0.55, 1.5)
		var s: float = clampf(sc, 0.1, 1.7) * near
		var sv := Vector2(s, s)
		if l.scale != sv:
			l.scale = sv
	_live = keep
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]
