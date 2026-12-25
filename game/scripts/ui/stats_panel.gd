extends RefCounted
## Bouwstenen voor de statistiek- en inventarisvensters (pauzemenu, sterfscherm): een kader met kop en inhoud,
## een raster iconen met level of aantal (met vergrendelde plekken), en de lijst stat-regels van StatsUi.

const K := preload("res://scripts/ui/ui_kit.gd")
const D := preload("res://scripts/ui/ui_data.gd")

## StatsUi: volgorde van de regels (EStat -> PlayerStats-sleutel, soort van opmaak) [B] C/StatsUi.c, C/StatEntry.c.
## Opmaak: pct = waarde x 100 met %, x1 = "{v:N1}x", x2 = "{v:N2}x", cd = "{2v:N1}x" (CritDamage), xp = "{min(v;10):N1}x", n0 = "{v:N0}".
const STAT_ROWS := [
	["MaxHealth", "n0"], ["HealthRegen", "n0"], ["Overheal", "n0"], ["Shield", "n0"], ["Armor", "pct"], ["Evasion", "pct"],
	["Lifesteal", "pct"], ["Thorns", "n0"], null,
	["DamageMultiplier", "x1"], ["CritChance", "pct"], ["CritDamage", "cd"], ["AttackSpeed", "pct"], ["Projectiles", "n0"],
	["ProjectileBounces", "n0"], null,
	["SizeMultiplier", "x1"], ["ProjectileSpeedMultiplier", "x1"], ["DurationMultiplier", "x1"], ["EliteDamageMultiplier", "x1"],
	["KnockbackMultiplier", "x1"], ["MoveSpeedMultiplier", "x2"], null,
	["ExtraJumps", "n0"], ["JumpHeight", "n0"], ["Luck", "pct"], ["Difficulty", "pct"], null,
	["PickupRange", "n0"], ["XpIncreaseMultiplier", "xp"], ["GoldIncreaseMultiplier", "x1"], ["SilverIncreaseMultiplier", "x1"],
	["EliteSpawnIncrease", "x1"], ["PowerupBoostMultiplier", "x1"], ["PowerupChance", "x1"],
]


## Venster met kop (donkergroen #2a483d, 30) en een lege inhoud (#282e2a); geeft [frame, content_vbox] terug.
static func window(title: String, width: float) -> Array:
	var f: PanelContainer = K.frame(K.C_WINDOW_FRAME, 0)
	f.set("shadow", true)
	f.custom_minimum_size = Vector2(width, 0)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	f.add_child(col)
	var head := Control.new()
	head.custom_minimum_size = Vector2(0, 64)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(head)
	var hbg := Panel.new()
	hbg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hbg.add_theme_stylebox_override("panel", K.sbox("MyButtonOverlay", 12, K.C_HEADER_BG))
	hbg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(hbg)
	var hbr := Panel.new()
	hbr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hbr.add_theme_stylebox_override("panel", K.sbox("BorderWindow", 14, Color.WHITE, false))
	hbr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(hbr)
	var t := K.label(title, 30, Color.WHITE, HORIZONTAL_ALIGNMENT_LEFT, 5)
	t.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	t.offset_left = 26
	head.add_child(t)
	var body_bg := PanelContainer.new()
	body_bg.add_theme_stylebox_override("panel", K.flat(K.C_WINDOW_FRAME))
	body_bg.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(body_bg)
	var m := MarginContainer.new()
	for s in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + s, 24)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body_bg.add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_child(v)
	return [f, v]


## Raster iconen met "LVL n" of "xN" (InventoryItemPrefabUI: cel 60, tussenruimte 5, achtergrond #00000040, tekst 21).
## slots > 0: vaste plekken, de rest van de cellen toont een slotje (UpgradeInventoryUI: wapens en tomes 4 plekken,
## de eerste 2 + winkelniveau beschikbaar).
static func icon_grid(entries: Array, cols: int, show_level: bool, cell: float = 64.0, slots: int = 0, open_slots: int = 99) -> GridContainer:
	var g := GridContainer.new()
	g.columns = cols
	g.add_theme_constant_override("h_separation", 5)
	g.add_theme_constant_override("v_separation", 5)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var total := maxi(entries.size(), slots)
	for i in total:
		var p := PanelContainer.new()
		p.custom_minimum_size = Vector2(cell, cell)
		p.add_theme_stylebox_override("panel", K.flat(Color(0, 0, 0, 0.25)))
		p.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if i < entries.size():
			var e: Dictionary = entries[i]
			var ic := K.tex_rect(e.get("icon"), Vector2(cell - 8, cell - 8))
			p.add_child(ic)
			var txt := ""
			if show_level:
				txt = ("LVL %d" % int(e["level"])) if int(e["level"]) < 100 else str(int(e["level"]))
			elif int(e["amount"]) > 1:
				txt = "x%d" % int(e["amount"])
			if txt != "":
				var l := K.label(txt, 18, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 4)
				l.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
				l.offset_top = -24
				p.add_child(l)
		elif i >= open_slots:
			var lk := K.tex_rect(K.tex("Lock"), Vector2(cell - 24, cell - 24), Color(1, 1, 1, 0.5))
			p.add_child(lk)
		g.add_child(p)
	return g


static func section(text: String) -> Label:
	return K.label(text, 28, Color.WHITE, HORIZONTAL_ALIGNMENT_LEFT, 5)


## Een getal in de opmaak van StatEntry/StatsUi.FormatStat.
static func fmt_stat(kind: String, v: float) -> String:
	match kind:
		"pct": return K.fmt_big(v * 100.0) + "%"
		"x1": return "%.1fx" % v
		"x2": return "%.2fx" % v
		"cd": return "%.1fx" % (2.0 * v)
		"xp": return "%.1fx" % minf(v, 10.0)
	return K.fmt_big(v)


## Stat-waarde: PlayerStats (of de nepwaarden van de testscène).
static func stat_value(key: String) -> float:
	if not D.fake.is_empty():
		return float(D.fake.get("stats", {}).get(key, PlayerStats.BASE.get(key, 0.0)))
	return PlayerStats.get_stat(key)


## De regels van het statvenster: rijen met naam links en waarde rechts, lege regels tussen de groepen.
## Met de TMP-instellingen van t_stat uit een UI-dump (tmp niet leeg) zoals het origineel: StatEntry 335 x 18 om de
## 20 px (achtergrond #0000001a), naam en waarde alagard 23 met schaduw, waarde 60 breed rechts, Spacer 20 [M].
## De lijst onthoudt zijn waarde-labels (meta "values"): update_stat_list zet daarna alleen de getallen opnieuw.
static func stat_list(tmp: Dictionary = {}) -> Control:
	if not tmp.is_empty():
		return _stat_list_dump(tmp)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 2)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vals: Array = []
	col.set_meta("values", vals)
	for r in STAT_ROWS:
		if r == null:
			var sp := Control.new()
			sp.custom_minimum_size = Vector2(0, 14)
			col.add_child(sp)
			continue
		var key: String = r[0]
		var panel := PanelContainer.new()
		panel.add_theme_stylebox_override("panel", K.flat(Color(0, 0, 0, 0.1)))
		panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var h := HBoxContainer.new()
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(h)
		var n := K.label("  " + Data.text("Stats/%s_NAME" % key, key), 23, Color.WHITE, HORIZONTAL_ALIGNMENT_LEFT, 4)
		n.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		n.custom_minimum_size = Vector2(250, 0)
		h.add_child(n)
		var v := K.label(fmt_stat(r[1], stat_value(key)) + "  ", 23, Color.WHITE, HORIZONTAL_ALIGNMENT_RIGHT, 4)
		v.custom_minimum_size = Vector2(120, 0)
		h.add_child(v)
		col.add_child(panel)
		vals.append([v, r[1], key, "  "])
	return col


## De getallen van een lijst uit stat_list opnieuw zetten (zelfde tekst als een verse lijst; de rijen liggen vast in
## STAT_ROWS). false = geen lijst van stat_list: dan moet de aanroeper hem bouwen.
static func update_stat_list(list: Control) -> bool:
	if list == null or not is_instance_valid(list) or not list.has_meta("values"):
		return false
	for e: Array in list.get_meta("values"):
		var lab := e[0] as Label
		var txt: String = fmt_stat(e[1], stat_value(e[2])) + str(e[3])
		if lab.text != txt:
			lab.text = txt
	return true


static func _stat_list_dump(tmp: Dictionary) -> Control:
	const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
	var root := Control.new()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vals: Array = []
	root.set_meta("values", vals)
	var y := 0.0
	for r in STAT_ROWS:
		if r == null:
			y += 20.0
			continue
		var key: String = r[0]
		var bg := K.rect(Color(0, 0, 0, 0.102))
		bg.position = Vector2(0, y)
		bg.size = Vector2(335, 18)
		root.add_child(bg)
		var n := Label.new()
		UNITY_UI.apply_text_style(n, tmp, 23.0)
		n.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		n.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		n.position = Vector2(0, y - 4)
		n.size = Vector2(271.5, 26)
		n.text = Data.text("Stats/%s_NAME" % key, key)
		root.add_child(n)
		var v := Label.new()
		UNITY_UI.apply_text_style(v, tmp, 23.0)
		v.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		v.position = Vector2(275, y - 4)
		v.size = Vector2(60, 26)
		v.text = fmt_stat(r[1], stat_value(key))
		root.add_child(v)
		vals.append([v, r[1], key, ""])
		y += 20.0
	return root


## Een rij inventarisvakjes zoals UpgradeInventoryUI in het origineel (pauzemenu, level-up): vakjes van 60 x 60 om de
## 65 px vanaf `pos`, achtergrond (0, 0, 0, 0,25), icoon 52 x 52 op (4, 4), "LVL n" (tmp: de TMP-instellingen van T_Level,
## alagard 22, onder midden, vak 58 x 66). slots > 0: er staan altijd zoveel vakjes; vanaf open_slots een zwart slot. [M]
## always_count: ook "x1" onder een item (InventoryOverlay van de keuzevensters [M] spel_microwave).
static func slot_row(parent: Control, pos: Vector2, entries: Array, slots: int, open_slots: int, tmp: Dictionary, show_level: bool, cols: int = 7, bg_alpha: float = 0.251, always_count: bool = false) -> void:
	const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
	var total := maxi(entries.size(), slots)
	for i in total:
		var cell := Control.new()
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.position = pos + Vector2(65.0 * (i % cols), 70.0 * int(i / cols))
		cell.size = Vector2(60, 60)
		parent.add_child(cell)
		var bg := K.rect(Color(0, 0, 0, bg_alpha))
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		cell.add_child(bg)
		if i < entries.size():
			var e: Dictionary = entries[i]
			var ic := K.tex_rect(e.get("icon"), Vector2(52, 52))
			ic.position = Vector2(4, 4)
			ic.size = Vector2(52, 52)
			cell.add_child(ic)
			var txt := ""
			if show_level:
				txt = ("LVL %d" % int(e["level"])) if int(e["level"]) < 100 else str(int(e["level"]))
			elif int(e.get("amount", 1)) > 1 or always_count:
				txt = "x%d" % int(e["amount"])
			if txt != "":
				var l := Label.new()
				l.mouse_filter = Control.MOUSE_FILTER_IGNORE
				if tmp.is_empty():
					l.add_theme_font_size_override("font_size", 22)
				else:
					UNITY_UI.apply_text_style(l, tmp, 22.0)
				l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				l.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
				l.position = Vector2(1, 0)
				l.size = Vector2(58, 66.26)
				l.text = txt
				cell.add_child(l)
		elif i >= open_slots:
			var lk := K.tex_rect(K.tex("Lock"), Vector2(50, 50), Color(0, 0, 0, 1))
			lk.position = Vector2(5, 5)
			lk.size = Vector2(50, 50)
			cell.add_child(lk)


## Lijst "Naam   waarde" (twee kolommen) voor het samenvattingsvenster.
static func stat_rows(rows: Array, size: int = 30) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 40)
	g.add_theme_constant_override("v_separation", 4)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for r in rows:
		var n := K.label(str(r[0]), size, Color("e0e0e0"), HORIZONTAL_ALIGNMENT_LEFT, 5)
		n.custom_minimum_size = Vector2(250, 0)
		g.add_child(n)
		g.add_child(K.label(str(r[1]), size, Color.WHITE, HORIZONTAL_ALIGNMENT_RIGHT, 5))
	return g
