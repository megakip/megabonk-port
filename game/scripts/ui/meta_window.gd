extends Control
## Gedeelde basis van de menuvensters Unlocks, Quests en Shop (Window + WindowManager van het origineel): het raam
## komt 1:1 uit de UI-dump (schaduw, rand, kop met titel en kruisje, footer), plus zilver rechtsboven en het
## versienummer (zelfde canvas) [M]. De lijst in het midden is een ScrollRect: een vlak dat afknipt (RectMask2D) met
## de inhoud erin, die schuift met het muiswiel en met de selectie meeloopt (AutoScrollRect) [B]/[A].
## Openen: MainMenu.GoToX zet het venster aan, de menucamera blijft staan (schermafbeeldingen menu_unlocks,
## menu_quests, menu_winkel: zelfde achtergrond als het hoofdmenu) [M]. Kruisje of Esc: dicht (BackEscape) [B].
## Tabs met LB/LT en RB/RT (ControllerShoulderTabs op W_Unlocks en W_Quests2NEW, niet op de Shop) [B]: generiek voor
## een venster met select_tab, current_tab en _tabs (unlocks_window.gd, quests_window.gd); stopt aan de rand.
## De selectiepijl (place_arrow_in) gebruiken ook character_select.gd en map_select.gd.

signal closed

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const META := preload("res://scripts/ui/meta_ui.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const K := preload("res://scripts/ui/ui_kit.gd")
const SELECTION_GROW := 15.0          # SelectionArrowNEW om de knop, zoals het hoofdmenu [M]
const WHEEL_STEP := 60.0              # [O] ScrollRect.scrollSensitivity is niet gedumpt (zoals settings_window.gd)

const ALERT_FPS := 7.0                # AlertIcon: 7 stappen per seconde [B] AlertIcon.c:24-47
const ALERT_SCALE := 0.05             # scaleAmount, scaleSpeed 6 [B]
const ALERT_ROT := 4.0                # rotationAmount (graden), rotationSpeed 3 [B]
const HOVER_DARKEN := 0.8             # MyButtonNew bij hover: kleur x 0,8 (B_Buy 0,042/0,622/1 -> 0,034/0,497/0,8) [M]
const HOVER_TEXT := 1.05              # en de tekst 5 % groter (s = 1,05 in de dump) [M]
const CASH_POP := 1.6                 # GoldCounter: bij A_SilverChanged schaal 1,6, terug met min(1, dt x 8) [B]
const UI_TEXT_POPUP := preload("res://scripts/ui/ui_text_popup.gd")

var _dump: Dictionary = {}
var _ui: Dictionary = {}
var _arrow: Control
var _arrow_mask: Control
var _cash: Control
var _scroll: ScrollArea
var _alerts: Array = []               # [{c: Control, rot: float}] met AlertIcon
var _alert_next := 0.0
var _clock := 0.0
var _popup: Control                   # UiTextPopup
var _cash_scale := 1.0
var _tabs_ok := -1                    # heeft tabs en de schouder-acties (-1 = nog niet bekeken)


## Een ScrollRect: `view` knipt af, `content` schuift. Hoogte van de inhoud = `content_h`.
class ScrollArea extends RefCounted:
	var view: Control
	var content: Control
	var content_h := 0.0
	var scroll := 0.0
	var pad_top := 0.0
	var pad_bottom := 0.0
	var bar: Control = null            # Scrollbar (optioneel, uit de dump)
	var area: Control = null           # Sliding Area
	var handle: Control = null

	func max_scroll() -> float:
		return maxf(content_h - view.size.y, 0.0)

	func set_scroll(v: float) -> void:
		scroll = clampf(v, 0.0, max_scroll())
		content.position.y = -scroll
		if handle and area:
			var total := maxf(content_h, view.size.y)
			var hh := area.size.y * view.size.y / total
			handle.size.y = hh
			var frac := 0.0 if max_scroll() <= 0.0 else scroll / max_scroll()
			handle.position.y = frac * (area.size.y - hh)
		if bar:
			bar.visible = max_scroll() > 0.0     # Scrollbar: AutoHide als alles past [A]

	## verticalNormalizedPosition (1 = boven, 0 = onder), zoals de meter-stap "scroll".
	func set_normalized(v: float) -> void:
		set_scroll((1.0 - v) * max_scroll())

	## AutoScrollRect: het gekozen onderdeel (positie y en hoogte h in de inhoud) in beeld houden.
	func ensure_visible(y: float, h: float) -> void:
		var s := scroll
		if y - pad_top < s:
			s = y - pad_top
		elif y + h + pad_bottom > s + view.size.y:
			s = y + h + pad_bottom - view.size.y
		set_scroll(s)


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	# _process (AlertIcon, zilver, tabs) alleen als het venster te zien is: dicht kost het niets per beeld
	visibility_changed.connect(func() -> void: set_process(is_inside_tree() and is_visible_in_tree()))


## _notification loopt voor elke klasse in de keten (ook als de subklasse _ready heeft): na READY (dat _process aanzet)
## het verwerken weer uit zolang het venster dicht is.
func _notification(what: int) -> void:
	if what == NOTIFICATION_READY:
		set_process(is_visible_in_tree())


## Het raam uit dump `dump_name`: alles onder `root` (bv. "Tabs/W_Unlocks"), behalve de onderdelen in `dynamic`
## (die bouwt het venster zelf), plus "Cash" en "Version (1)".
func _build_frame(dump_name: String, root: String, dynamic: Array) -> void:
	_dump = UNITY_UI.load_dump(dump_name)
	var skip := func(path: String) -> bool:
		if path == "Cash" or path == "Cash/Text (TMP)" or path.begins_with("Cash/Text (TMP)/") or path == "Version (1)":
			return false
		if path == "Tabs" or path == root or path.begins_with(root + "/"):
			for d in dynamic:
				var ds := str(d)
				# "pad/" = alleen de kinderen van pad; "pad" = pad zelf en zijn kinderen
				if ds.ends_with("/"):
					if path.begins_with(ds):
						return true
				elif path == ds or path.begins_with(ds + "/"):
					return true
			return false
		return true
	_ui = UNITY_UI.build(_dump, "UI", self, skip)
	for k in _ui:
		if not (_ui[k] as Control).get_meta("unity_button", false):
			(_ui[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cash = _ui.get("Cash/Text (TMP)")
	# SelectionArrowNEW/Mask: knipt de pijl af op het ScrollRect als de knop daarin staat, anders het hele scherm [M]
	var made := make_arrow(self, _dump)
	if not made.is_empty():
		_arrow = made[0]
		_arrow_mask = made[1]


## Een knop uit de dump klikbaar maken; focus = de selectiepijl erom en het tikje (MyButton.OnSelect -> PlaySfx).
func _hook(c: Control, on_press: Callable, on_focus: Callable = Callable()) -> void:
	if c == null:
		return
	UNITY_UI.hook_button(c, on_press, func(b: Control) -> void:
		_place_arrow(b)
		if on_focus.is_valid():
			on_focus.call(b))


## ScrollRect op de plek van `scroll_path` (de inhoud = `content_path`, al overgeslagen bij het bouwen): een
## afknippend vlak met een lege inhoud waarin het venster zijn onderdelen zet.
func _make_scroll(scroll_path: String, content_path: String, bar_path := "") -> ScrollArea:
	var sa := ScrollArea.new()
	var sv: Control = _ui.get(scroll_path)
	var n := _node(content_path)
	var sr := _node(scroll_path)
	var view := Control.new()
	view.name = "View"
	view.clip_contents = true
	view.mouse_filter = Control.MOUSE_FILTER_PASS
	view.position = Vector2.ZERO
	view.size = Vector2(float(sr.get("w", 0)), float(sr.get("h", 0)))
	if sv:
		sv.add_child(view)
		sv.clip_contents = false
	var content := Control.new()
	content.name = "Content"
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.position = Vector2(float(n.get("x", 0)) - float(sr.get("x", 0)), 0.0)
	content.size = Vector2(float(n.get("w", 0)), float(n.get("h", 0)))
	view.add_child(content)
	# RawImage van de inhoud (kleur #00000003): het vlak dat het muiswiel vangt [B]
	if n.has("raw"):
		var bg := K.rect(UNITY_UI._col(n.raw.get("color")))
		bg.name = "Bg"
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		content.add_child(bg)
	sa.view = view
	sa.content = content
	sa.content_h = content.size.y
	if bar_path != "":
		sa.bar = _ui.get(bar_path)
		sa.area = _ui.get(bar_path + "/Sliding Area")
		sa.handle = _ui.get(bar_path + "/Sliding Area/Handle")
		if sa.handle:
			sa.handle.mouse_filter = Control.MOUSE_FILTER_STOP
			sa.handle.gui_input.connect(func(ev: InputEvent) -> void:
				if ev is InputEventMouseMotion and (ev as InputEventMouseMotion).button_mask & MOUSE_BUTTON_MASK_LEFT:
					var free := maxf(sa.area.size.y - sa.handle.size.y, 1.0)
					sa.set_scroll(sa.scroll + (ev as InputEventMouseMotion).relative.y / free * sa.max_scroll())
					_refresh_arrow())
	_scroll = sa
	return sa


func _node(path: String, nth := 0) -> Dictionary:
	var count := 0
	for cv in _dump.get("canvases", []):
		if cv.get("name") != "UI":
			continue
		for n in cv.get("nodes", []):
			if n.path == path:
				if count == nth:
					return n
				count += 1
	return {}


func _text_of(path: String, nth := 0) -> Dictionary:
	return _node(path, nth).get("text", {})


## Tekst in een gebouwd onderdeel met de TMP-stijl van `tdict` (lettertype en kleur blijven van de dump).
func _put(c: Control, txt: String, tdict: Dictionary) -> Control:
	var lab := UNITY_UI.label_in(c)
	if lab:
		var size := float(tdict.get("size", 24))
		if bool(tdict.get("auto", false)):
			size = UNITY_UI.fit_size(tdict, txt, c.size)
			UNITY_UI.apply_text_style(lab, tdict, size)
		UNITY_UI.set_text(lab, txt, int(tdict.get("style", 0)), size)
	return lab


## Een tekst die in de dump leeg was (geen Label gebouwd of een Label zonder tags) opnieuw maken met `txt`.
func _remake_text(c: Control, tdict: Dictionary, txt: String) -> Control:
	if c == null:
		return null
	for ch in c.get_children():
		if ch is Label or ch is RichTextLabel:
			c.remove_child(ch)
			ch.queue_free()
	var t := tdict.duplicate()
	t["t"] = txt
	var lab := UNITY_UI._text(t, c.size)
	if lab:
		c.add_child(lab)
	return lab


func _place_arrow(c: Control) -> void:
	if _arrow == null or c == null or not is_instance_valid(c):
		return
	var clip := Rect2()
	if _scroll and _scroll.view and _scroll.view.is_ancestor_of(c):
		clip = _scroll.view.get_global_rect()
	place_arrow_in(self, _arrow, _arrow_mask, c, clip)


## SelectionArrowNEW uit canvas "Canvas" van `dump`: [pijl, masker], het masker (clip_contents) onder `owner`, de pijl
## erin, verborgen. Leeg als de dump hem niet heeft.
static func make_arrow(owner: Control, dump: Dictionary) -> Array:
	var arrow := UNITY_UI.make_node(dump, "Canvas", "SelectionArrowNEW/Mask/Arrow")
	if arrow == null:
		return []
	arrow.visible = false
	arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mask := Control.new()
	mask.name = "ArrowMask"
	mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mask.clip_contents = true
	mask.size = Vector2(1920, 1080)
	owner.add_child(mask)
	mask.add_child(arrow)
	return [arrow, mask]


## De selectiepijl om `c`, 15 groter per kant [M], in de eenheden van `owner` (1920 x 1080). `clip` = globale
## rechthoek waarop het masker afknipt (SelectionArrowNEW/Mask: het ScrollRect als de knop daarin staat); leeg = het
## hele scherm.
static func place_arrow_in(owner: Control, arrow: Control, mask: Control, c: Control, clip := Rect2()) -> void:
	if arrow == null or c == null or not is_instance_valid(c):
		return
	arrow.visible = true
	var inv := owner.get_global_transform().affine_inverse()
	var mask_tl := Vector2.ZERO
	var mask_size := Vector2(1920, 1080)
	if clip.has_area():
		mask_tl = inv * clip.position
		mask_size = (inv * (clip.position + clip.size)) - mask_tl
	if mask:
		mask.position = mask_tl
		mask.size = mask_size
	var r := c.get_global_rect()
	var tl := inv * r.position
	var br := inv * (r.position + r.size)
	arrow.position = tl - Vector2(SELECTION_GROW, SELECTION_GROW) - (mask_tl if mask else Vector2.ZERO)
	arrow.size = (br - tl) + Vector2(SELECTION_GROW, SELECTION_GROW) * 2.0


func _refresh_arrow() -> void:
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if f and is_ancestor_of(f):
		_place_arrow(f)


func open() -> void:
	visible = true
	if _cash:
		META.set_cash(_cash)


func refresh_cash() -> void:
	if _cash:
		META.set_cash(_cash)


## BackEscape / kruisje.
func close() -> void:
	if not visible:
		return
	SFX.ui_click()
	visible = false
	if _arrow:
		_arrow.visible = false
	closed.emit()


func _input(ev: InputEvent) -> void:
	if not visible or not is_visible_in_tree():
		return
	if _modal_open():
		return
	if ev is InputEventMouseButton and ev.pressed and _scroll:
		var mb := ev as InputEventMouseButton
		if mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			if _scroll.view.get_global_rect().has_point(mb.global_position):
				_scroll.set_scroll(_scroll.scroll + WHEEL_STEP * (-1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0) * maxf(mb.factor, 1.0))
				_refresh_arrow()
				get_viewport().set_input_as_handled()
			return
	if ev.is_action_pressed("pause") or ev.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


## Een venster erboven (bv. de koop-popup) vangt de invoer zelf.
func _modal_open() -> bool:
	return false


## ControllerShoulderTabs.Update/ShoulderNav [B]: alleen als dit het actieve venster is (te zien, geen popup erboven);
## LB/LT een tab terug, RB/RT een verder (UIShoulderLeft/Right, acties uit pad_ui_actions.gd); aan de rand niets (niet
## rondgaan); dan ButtonPressed(tab, zonder klank) en ForceHoverButton op de tabknop. Generiek (has_method/get): de
## tabs staan in de subklassen (unlocks_window.gd, quests_window.gd); de Shop heeft geen tabs.
func _shoulder_tabs() -> void:
	if _tabs_ok < 0:
		_tabs_ok = 1 if has_method("select_tab") and InputMap.has_action(&"ui_tab_prev") and InputMap.has_action(&"ui_tab_next") else 0
	if _tabs_ok == 0 or not is_visible_in_tree() or _modal_open():
		return
	var d := 0
	if Input.is_action_just_pressed(&"ui_tab_prev"):
		d = -1
	elif Input.is_action_just_pressed(&"ui_tab_next"):
		d = 1
	if d == 0:
		return
	var tabs: Variant = get("_tabs")
	var cur: Variant = get("current_tab")
	if not (tabs is Array) or cur == null:
		return
	var i := int(cur) + d
	if i < 0 or i >= (tabs as Array).size():
		return
	call("select_tab", i, false)
	var t: Variant = (tabs as Array)[i]
	var b: Variant = (t as Dictionary).get("button") if t is Dictionary else null
	if b is Control and is_instance_valid(b):
		(b as Control).grab_focus()


# ---------------------------------------------------------------- hulpjes: "!", knoppen, popup, eisen

## Een "!" (AlertIcon) uit een dump-onderdeel: de dump geeft de omhullende rechthoek van het gedraaide en geschaalde
## plaatje; terugrekenen naar het vierkant zonder draaiing (zijde a = w / (s x (|cos| + |sin|))) om het midden [M].
## `origin` = de linkerbovenhoek (canvas) van de ouder waarin hij komt.
func make_alert(n: Dictionary, origin: Vector2) -> Control:
	var c := UNITY_UI._make(n)
	var rot := deg_to_rad(float(n.get("rot", 0.0)))
	var s := maxf(float(n.get("s", 1.0)), 0.01)
	var w := float(n.get("w", 0.0))
	var h := float(n.get("h", 0.0))
	var k := absf(cos(rot)) + absf(sin(rot))
	var a := Vector2(w, h) / (s * k)
	var center := Vector2(float(n.x) + w * 0.5, float(n.y) + h * 0.5) - origin
	c.size = a
	c.position = center - a * 0.5
	c.pivot_offset = a * 0.5
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_alert(c, 0.0)
	return c


## AlertIcon laten bewegen: 7 keer per seconde schaal 1 + sin(t x 6) x 0,05 en draaiing rot + sin(t x 3) x 4 graden [B].
func add_alert(c: Control, base_rot_deg: float) -> void:
	c.pivot_offset = c.size * 0.5
	_alerts.append({"c": c, "rot": base_rot_deg})


func _process(delta: float) -> void:
	_clock += delta
	_shoulder_tabs()
	if _cash and _cash_scale > 1.0:
		_cash_scale = lerpf(_cash_scale, 1.0, minf(1.0, delta * 8.0))
		if _cash_scale < 1.001:
			_cash_scale = 1.0
		_cash.pivot_offset = Vector2(_cash.size.x, _cash.size.y * 0.5)
		_cash.scale = Vector2.ONE * _cash_scale
	if _clock < _alert_next:
		return
	_alert_next = _clock + 1.0 / ALERT_FPS
	for e in _alerts.duplicate():
		if not is_instance_valid(e.c):
			_alerts.erase(e)
			continue
		var c: Control = e.c
		if not c.is_visible_in_tree():
			continue
		c.scale = Vector2.ONE * (1.0 + sin(_clock * 6.0) * ALERT_SCALE)
		c.rotation = deg_to_rad(float(e.rot) + sin(_clock * 3.0) * ALERT_ROT)


## Zilver rechtsboven bijwerken met het opspringen van GoldCounter (A_SilverChanged) [B].
func pop_cash() -> void:
	refresh_cash()
	_cash_scale = CASH_POP


## MyButtonNew-knop: hover = kleur x 0,8 en de tekst 1,05 groter [M]; klik/Enter = on_press.
func _hook_new_button(b: Control, on_press: Callable) -> void:
	if b == null:
		return
	var img: CanvasItem = null
	for ch in b.get_children():
		if ch is NinePatchRect or ch is TextureRect or ch is ColorRect:
			img = ch
			break
		if ch.get_child_count() > 0 and ch.get_child(0) is NinePatchRect:
			img = ch.get_child(0)
			break
	var base: Color = img.self_modulate if img else Color.WHITE
	var lab := UNITY_UI.label_in(b)
	var lab_holder: Control = lab.get_parent() as Control if lab else null
	var on := func(hover: bool) -> void:
		if img:
			img.self_modulate = Color(base.r * HOVER_DARKEN, base.g * HOVER_DARKEN, base.b * HOVER_DARKEN, base.a) if hover else base
		if lab_holder and lab_holder != b:
			lab_holder.pivot_offset = lab_holder.size * 0.5
			lab_holder.scale = Vector2.ONE * (HOVER_TEXT if hover else 1.0)
	_hook(b, on_press)
	b.focus_entered.connect(func() -> void: on.call(true))
	b.focus_exited.connect(func() -> void: on.call(false))


## De rode popup (UiTextPopup) boven knop `at`.
func popup_text(txt: String, at: Control, col := Color(1, 0, 0, 1)) -> void:
	if _popup == null:
		_popup = UI_TEXT_POPUP.new()
		add_child(_popup)
	move_child(_popup, get_child_count() - 1)
	_popup.call("show_text", txt, at, col, 1.0)


## RequirementPrefab.Set [B] (RequirementPrefab.c:44): een rij met een vinkje als de eis klaar is, de tekst, en bij
## een stat-prestatie die nog niet klaar is "{stat:N0} / {doel:N0}" met een balk (rood -> groen,
## GetRedToGreenGradient = HSV(t/3, 1, 1)) [B]. `tpl` = sjabloon van een rij met Progress (uit een dump), `done_tpl` =
## de rij met het vinkje (Checkmark/RawImage). `text` = de eis; `progress` = [nu, doel] of [] als er geen balk is.
## De tekst wordt smaller als er een balk is (dump: 962 -> 764 bij een rij van 1000) [M].
static func build_requirement(parent: Control, tpl: Array, check_node: Dictionary, done: bool, text: String,
		progress: Array, width: float, text_size := -1.0) -> Control:
	var row := Control.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(row)
	if tpl.is_empty():
		return row
	var w0 := float(tpl[0].w)
	var has_bar := not progress.is_empty() and not done
	# rechts van de tekst: ruimte voor de balk (w0 - rechterkant van de tekst in het sjabloon met balk) [M]
	var margin := 0.0
	var td: Dictionary = {}
	for n in tpl:
		if n.path == "Text":
			margin = w0 - (float(n.x) + float(n.w))
		if n.path == "Text/Text (TMP)":
			td = n.get("text", {})
	var nodes: Array = []
	for n in tpl:
		var rel: String = n.path
		if rel.begins_with("Progress") and not has_bar:
			continue
		var m: Dictionary = n.duplicate()
		if rel == "":
			m["w"] = width
		elif rel.begins_with("Progress"):
			m["x"] = float(n.x) + (width - w0)
		elif rel == "Text" or rel.begins_with("Text/"):
			m["w"] = maxf(width - float(n.x) - (margin if has_bar else 0.0), 10.0)
		nodes.append(m)
	if done and not check_node.is_empty():
		nodes.insert(_index_after(nodes, "Checkmark"), check_node.duplicate())
	var made := UNITY_UI.build_template(nodes, row)
	row.size = Vector2(width, float(tpl[0].h))
	var tl := UNITY_UI.label_in(made.get("Text/Text (TMP)"))
	if tl:
		var sz := text_size if text_size > 0.0 else float(td.get("size", 27))
		if not is_equal_approx(sz, float(td.get("size", 27))):
			var t2 := td.duplicate()
			t2["size"] = sz
			UNITY_UI.apply_text_style(tl, t2, sz)
		UNITY_UI.set_text(tl, text, int(td.get("style", 0)), sz)
	if has_bar:
		var cur := float(progress[0])
		var target := maxf(float(progress[1]), 1.0)
		var t := clampf(cur / target, 0.0, 1.0)
		var pl := UNITY_UI.label_in(made.get("Progress/Text (TMP)"))
		if pl:
			var pd: Dictionary = {}
			for n in tpl:
				if n.path == "Progress/Text (TMP)":
					pd = n.get("text", {})
			UNITY_UI.set_text(pl, "%s / %s" % [META.n0(int(clampf(cur, 0.0, target))), META.n0(int(target))],
				int(pd.get("style", 0)), float(pd.get("size", 27)))
		var bar: Control = made.get("Progress/Bar/BarProgress")
		var full: Control = made.get("Progress/Bar")
		if bar and full:
			bar.size.x = full.size.x * t
			for ch in bar.get_children():
				if ch is ColorRect:
					(ch as ColorRect).color = Color.from_hsv(t / 3.0, 1.0, 1.0)
	return row


static func _index_after(nodes: Array, rel: String) -> int:
	for i in nodes.size():
		if nodes[i].path == rel:
			return i + 1
	return nodes.size()
