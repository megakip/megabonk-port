extends Control
## Hoed kiezen in de personagekeuze: HatSelection (paneel W_Hats met de knop B_Hat: icoon en naam van de hoed) en
## HatSelectionPopupWindow (W_HatsSelection: een MyButtonHat per hoed) [B] (re/code _global/HatSelection.c,
## HatSelectionPopupWindow.c, MyButtonHat.c, CharacterMenu.c; data/_components en data/_hierarchy/level1/UI.json).
##  - Lijst (CheckInit): eerst "geen hoed", dan de gekochte hoeden uit DataManager.unsortedHats, gesorteerd met
##    HatData.CompareTo (sortingPriority, prijs, naam ordinaal) [B]. Hoeden op slot staan er niet in [B]; met Unlock
##    everything (eigen toevoeging) zijn alle 22 gekocht.
##  - Het paneel staat er alleen als er minstens één hoed gekocht is (CharacterMenu.OnEnable) [B]. CONFIRM omlaag =
##    B_Hat (CharacterMenu.OnConfirmCharacter: m_SelectOnDown = b_hats) [B]; B_Hat omhoog = CONFIRM, links = de tegel [A].
##  - A of klik op B_Hat opent het venster; de selectie op de gekozen hoed (FindStartButton, alwaysUseStartBtn) [B].
##  - Erop staan (pad, muis) = HoverHat: de hoed meteen op het menumodel (A_HatHover -> CharacterDisplay.OnHatHover);
##    de muis eraf (StopHoverButton) = weer de hoed van voor het openen (selectedHatBeforeOpenWindow) [B].
##  - A of klik op een hoed (ClickButton): kiezen, Preferences.SetCharacterHat, het venster dicht [B]. B, het kruisje of
##    een klik buiten het venster (Update: Mouse0 buiten windowRect): dicht zonder keuze; OnDisable zet de hoed van het
##    model terug en de selectie op B_Hat [B].
##  - Opmaak uit data/_components [B]: B_Hat MyButtonNew (kleur 0,463, hover 0,340, x1,05), tekst alagard 26
##    (ButtonTextWrapper: padding 50/12, tekst 20 naar rechts); venster: kop 70 (MyButtonOverlay #2a483d, BorderWindow,
##    titel "Hats" alagard 30, kruisje), inhoud #282e2a met een GridLayoutGroup (rand 25, vak 60 x 60, tussenruimte
##    18 x 15); MyButtonHat: VignettePixelatedShorter zwart 50 %, gekozen (0,495, 0,889, 1, 50 %), x1,1 bij hover.
##    Plek en maat van W_Hats en van het venster zijn [O] (niet gedumpt: de meetsave heeft geen hoed): onder het
##    infopaneel, 6 per rij [A].
## Bewaren: Settings.set_character_hat(personage, EHat, false) in het geheugen; character_select.gd schrijft config.json
## bij verlaten of CONFIRM (zoals de skin) [A].

signal hover_hat(hat_name: String)          # A_HatHover: voorvertoning op het menumodel ("" = geen hoed)
signal hat_changed(hat_name: String)        # A_HatChanged: gekozen (de voorkeur staat al in Settings)
signal focused(c: Control)                  # een knop van het paneel of het venster kreeg de selectie (selectiepijl)

const K := preload("res://scripts/ui/ui_kit.gd")
const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const NO_HAT_TEX := "Texture2D:NoHat@sharedassets1.assets#1150"     # HatSelection.noHatTexture [B]
const NO_HAT_TEXT := "No Hat"                                       # localizedNoHat [B]
const TITLE := "Hats"                                               # T_Title (LocalizeStringEvent "Hats") [B]
# W_Hats (Image Border2_Gray) onder het infopaneel W_Stats (1) (1275, 165, 570 x 750) [A]
const PANEL_RECT := Rect2(1275, 925, 570, 90)
const BTN_COLOR := Color(0.4627451, 0.4627451, 0.4627451, 1.0)     # MyButtonNormal defaultColor [B]
const BTN_HOVER := Color(0.3396226, 0.3396226, 0.3396226, 1.0)     # hoverColor [B]
const BTN_HOVER_SCALE := 1.05                                       # hoverScale [B]
const PAD_X := 50.0                                                 # ButtonTextWrapper paddingX / paddingY [B]
const PAD_Y := 12.0
const TEXT_LEFT := 20.0                                             # offsetLeftX [B]
const TEXT_MIN := Vector2(78.31, 41.95)                             # TextSizer MinSize [B]
const ICON_SIZE := 50.0                                             # Icon in B_Hat [A]
const HEADER_H := 70.0                                              # LayoutElement Header minHeight / padding top 70 [B]
const GRID_PAD := 25.0                                              # GridLayoutGroup Content [B]
const CELL := 60.0
const GAP := Vector2(18, 15)
const COLS := 6                                                     # [A] windowRect niet gedumpt
const HAT_BG := Color(0, 0, 0, 0.5019608)                           # MyButtonHat defaultColor [B]
const HAT_SEL := Color(0.49528301, 0.88862157, 1.0, 0.5019608)      # selectedColor [B]
const HAT_HOVER_SCALE := 1.1                                        # MyButtonHat hoverScale [B]
const ICON_INSET := 5.0                                             # icoon binnen het vak [A]

var character := ""                         # ECharacter waarvoor het paneel staat (OnSelectCharacter)
var selected: Dictionary = {}               # selectedHatData ({} = geen hoed)
var b_hat: Control                          # B_Hat
var available: Array = []                   # [{} (geen hoed), HatData ...] (CheckInit)
var hat_buttons: Array = []                 # MyButtonHat in de volgorde van available
var _panel: Control                         # W_Hats
var _btn_bg: Control                        # achtergrond van B_Hat (kleur bij hover)
var _icon: TextureRect
var _text_box: Control
var _text_tpl: Dictionary = {}
var _popup: Control                         # W_HatsSelection (bij het eerste openen gebouwd)
var _window: Control                        # het venster zelf (windowRect)
var _grid: Control
var _back: Control                          # B_Back (kruisje)
var _before: Dictionary = {}                # selectedHatBeforeOpenWindow
var _hover: Variant = null                  # hatDataHover (null = geen)
var _open_frame := -1                       # beeld waarin het venster openging (die klik sluit het niet)


## text_tpl: de tekst-instellingen (TMP) van een knop uit de dump (B_Confirm/T_Text), zodat B_Hat hetzelfde lettertype
## en dezelfde schaduw heeft.
func setup(text_tpl: Dictionary) -> void:
	_text_tpl = text_tpl
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size = Vector2(1920, 1080)
	_build_panel()
	set_process_input(false)


# ---------------------------------------------------------------- paneel (W_Hats / B_Hat)

func _build_panel() -> void:
	_panel = UNITY_UI.build_template([{"path": "", "x": 0, "y": 0, "w": PANEL_RECT.size.x, "h": PANEL_RECT.size.y,
		"image": {"color": [1, 1, 1, 1], "type": 1, "sprite": "Border2_Gray", "srect": [0, 0, 64, 64],
			"border": [20, 20, 20, 20], "ppu": 64, "ppuMul": 1}}], self).get("")
	_panel.name = "W_Hats"
	_panel.position = PANEL_RECT.position
	var made := UNITY_UI.build_template([
		{"path": "", "x": 0, "y": 0, "w": 200, "h": 66, "mask": true, "button": true,
			"image": {"color": [1, 1, 1, 1], "type": 1, "sprite": "MyButtonNew", "srect": [0, 0, 32, 32],
				"border": [7, 7, 7, 7], "ppu": 32, "ppuMul": 1.5}},
		{"path": "Icon", "x": 0, "y": 0, "w": ICON_SIZE, "h": ICON_SIZE,
			"raw": {"color": [1, 1, 1, 1], "tex": "NoHat", "texw": 0, "texh": 0, "uv": [0, 0, 1, 1]}},
	], _panel)
	b_hat = made.get("")
	b_hat.name = "B_Hat"
	b_hat.focus_mode = Control.FOCUS_ALL
	_btn_bg = b_hat.get_child(0) as Control if b_hat.get_child_count() > 0 else null
	if _btn_bg:
		_btn_bg.modulate = BTN_COLOR          # de houder van de NinePatch: modulate kleurt hem mee
	_icon = UNITY_UI.texture_in(made.get("Icon"))
	if _icon:
		_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_text_box = Control.new()
	_text_box.name = "T_Text"
	_text_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b_hat.add_child(_text_box)
	b_hat.mouse_entered.connect(func() -> void:
		if not b_hat.has_focus():
			b_hat.grab_focus())
	b_hat.focus_entered.connect(func() -> void:
		SFX.ui_select()                      # MyButton.OnSelect [B]
		_hover_style(b_hat, _btn_bg, true)
		focused.emit(b_hat))
	b_hat.focus_exited.connect(func() -> void: _hover_style(b_hat, _btn_bg, false))
	b_hat.gui_input.connect(func(ev: InputEvent) -> void:
		var click: bool = ev is InputEventMouseButton and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT \
			and not (ev as InputEventMouseButton).pressed
		if click or (ev.is_action_pressed("ui_accept") and not ev.is_echo()):
			SFX.ui_click()                   # MyButton.PlaySfx [B]
			open_popup()
			b_hat.accept_event())
	_update_text()


## MyButtonNormal: hover = hoverColor en hoverScale (om het midden); anders defaultColor [B].
static func _hover_style(c: Control, bg: Control, on: bool) -> void:
	if bg:
		bg.modulate = BTN_HOVER if on else BTN_COLOR
	c.pivot_offset = c.size * 0.5
	c.scale = Vector2.ONE * (BTN_HOVER_SCALE if on else 1.0)


## CharacterMenu.OnEnable: het paneel alleen als er een hoed gekocht is [B]. Ververst ook de lijst (CheckInit(force)).
func refresh_available() -> void:
	available = [{}]
	var hats: Array = []
	var dm: Dictionary = Data.component("DataManager", "AlwaysManagers")
	for r in dm.get("unsortedHats", []):
		var h := Data.ref(str(r))
		if not h.is_empty() and Progress.is_purchased(h):
			hats.append(h)
	hats.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _compare(a, b) < 0)
	available.append_array(hats)
	_panel.visible = hats.size() > 0
	if _popup and _popup.visible:
		close_popup(false)


## HatData.CompareTo [B]: sortingPriority, dan GetPrice, dan GetName ordinaal.
static func _compare(a: Dictionary, b: Dictionary) -> int:
	var pa := int(a.get("sortingPriority", 0))
	var pb := int(b.get("sortingPriority", 0))
	if pa != pb:
		return -1 if pa < pb else 1
	var ca := Progress.price_of(a)
	var cb := Progress.price_of(b)
	if ca != cb:
		return -1 if ca < cb else 1
	var na := hat_name_of(a)
	var nb := hat_name_of(b)
	return -1 if na < nb else (1 if na > nb else 0)


static func hat_name_of(h: Dictionary) -> String:
	return str(h.get("localizedName", h.get("m_Name", ""))) if not h.is_empty() else NO_HAT_TEXT


static func ehat_of(h: Dictionary) -> String:
	return str(h.get("eHat", "")) if not h.is_empty() else ""


func panel_visible() -> bool:
	return _panel != null and _panel.visible


## HatSelection.OnSelectCharacter [B]: de hoed uit de voorkeur van dit personage, de tekst en het icoon.
func set_character(e_char: String) -> void:
	character = e_char
	selected = _find(Settings.get_character_hat(e_char)) if e_char != "" else {}
	if _popup and _popup.visible:
		close_popup(false)
	_update_text()


func _find(ehat: String) -> Dictionary:
	if ehat == "":
		return {}
	for h: Dictionary in available:
		if not h.is_empty() and ehat_of(h) == ehat:
			return h
	return {}


## HatSelection.UpdateHatText [B]: naam en icoon van de gekozen hoed (of "No Hat" en NoHat), de knop zo breed als de
## tekst plus 2 x paddingX (ButtonTextWrapper, TextSizer) [B]; midden in het paneel [A].
func _update_text() -> void:
	if b_hat == null:
		return
	var txt := hat_name_of(selected)
	if _icon:
		_icon.texture = K.icon(selected.get("icon")) if not selected.is_empty() else K.icon(NO_HAT_TEX)
	for c in _text_box.get_children():
		_text_box.remove_child(c)
		c.queue_free()
	var t: Dictionary = _text_tpl.duplicate()
	t["t"] = txt
	t["size"] = 26.0                         # T_Text: alagard 26, geen hoofdletters, midden [B]
	t["style"] = 0
	t["spacing"] = 0
	t["auto"] = false
	t["align"] = 514
	var lab := UNITY_UI._text(t, Vector2(1000, TEXT_MIN.y))
	var tw := TEXT_MIN.x
	var l := UNITY_UI.label_in(lab)
	if l is Label:
		var f := (l as Label).get_theme_font("font")
		if f:
			tw = maxf(tw, f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, (l as Label).get_theme_font_size("font_size")).x)
	var w := tw + PAD_X * 2.0
	var h := TEXT_MIN.y + PAD_Y * 2.0
	b_hat.size = Vector2(w, h)
	b_hat.position = (PANEL_RECT.size - b_hat.size) * 0.5
	_text_box.position = Vector2(PAD_X + TEXT_LEFT, PAD_Y - h * 0.1)
	_text_box.size = Vector2(tw, TEXT_MIN.y)
	if lab:
		_text_box.add_child(lab)             # de tekst vult het vak (ankers rondom, unity_ui._full)
	if _icon:
		var ic := _icon.get_parent() as Control
		ic.position = Vector2(PAD_Y, (h - ICON_SIZE) * 0.5)
	b_hat.pivot_offset = b_hat.size * 0.5


# ---------------------------------------------------------------- venster (W_HatsSelection)

func popup_open() -> bool:
	return _popup != null and _popup.visible


## B_Hat ingedrukt: het venster aan. RefreshHatButtons(availableHats, selectedHat) en FindStartButton [B].
func open_popup() -> void:
	if character == "" or available.size() <= 1:
		return
	if _popup == null:
		_build_popup()
	_refresh_buttons()
	_before = selected
	_hover = null
	_popup.visible = true
	_open_frame = Engine.get_process_frames()
	set_process_input(true)
	var start: Control = hat_buttons[maxi(_index_of(selected), 0)]
	start.grab_focus()


func _index_of(h: Dictionary) -> int:
	for i in available.size():
		if is_same(available[i], h) or (not h.is_empty() and ehat_of(available[i]) == ehat_of(h)):
			return i
	return 0


func _build_popup() -> void:
	_popup = Control.new()
	_popup.name = "W_HatsSelection"
	_popup.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_popup.size = Vector2(1920, 1080)
	_popup.visible = false
	add_child(_popup)
	_window = Control.new()
	_window.name = "Window"
	_window.mouse_filter = Control.MOUSE_FILTER_STOP           # klikken in het venster gaan niet naar wat eronder ligt
	_popup.add_child(_window)
	_grid = Control.new()
	_grid.name = "Content"
	_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE


## Het venster op de maat van de lijst: COLS per rij [A]; boven het paneel, midden op het infopaneel [A].
func _layout_window() -> void:
	if _grid.get_parent() == _window:
		_window.remove_child(_grid)
	for c in _window.get_children():
		_window.remove_child(c)
		c.queue_free()
	var rows := ceili(available.size() / float(COLS))
	var w := GRID_PAD * 2.0 + COLS * CELL + (COLS - 1) * GAP.x
	var ch := GRID_PAD * 2.0 + rows * CELL + maxf(rows - 1, 0) * GAP.y
	var h := HEADER_H + ch
	_window.size = Vector2(w, h)
	_window.position = Vector2(PANEL_RECT.position.x + (PANEL_RECT.size.x - w) * 0.5, PANEL_RECT.position.y - 10.0 - h)
	# zoals een venster uit de dumps (instellingen): schaduw 20 groter, inhoud, rand, kop, titel, kruisje [B]/[A]
	var t: Dictionary = _text_tpl.duplicate()
	t["t"] = TITLE
	t["size"] = 30.0                         # T_Title: alagard 30, links, tekenafstand 5 [B]
	t["style"] = 0
	t["spacing"] = 5
	t["auto"] = false
	t["align"] = 513
	var made := UNITY_UI.build_template([
		{"path": "", "x": 0, "y": 0, "w": w, "h": h},
		{"path": "Shadow", "x": -20, "y": -20, "w": w + 40, "h": h + 40,
			"image": {"color": [1, 1, 1, 0.502], "type": 1, "sprite": "DropShadow", "srect": [0, 0, 512, 512],
				"border": [20, 20, 20, 20], "ppu": 100, "ppuMul": 1}},
		{"path": "Content", "x": 0, "y": HEADER_H, "w": w, "h": ch,
			"raw": {"color": [0.157, 0.18, 0.165, 1], "tex": "", "texw": 0, "texh": 0, "uv": [0, 0, 1, 1]}},
		{"path": "Border", "x": 0, "y": 0, "w": w, "h": h,
			"image": {"color": [1, 1, 1, 1], "type": 1, "sprite": "BorderWindow", "srect": [0, 0, 64, 64],
				"border": [20, 20, 20, 20], "ppu": 64, "ppuMul": 1}},
		{"path": "Header", "x": 0, "y": 0, "w": w, "h": HEADER_H,
			"image": {"color": [0.164, 0.283, 0.241, 1], "type": 1, "sprite": "MyButtonOverlay", "srect": [0, 0, 64, 64],
				"border": [20, 20, 20, 20], "ppu": 64, "ppuMul": 1}},
		{"path": "Header/Border", "x": 0, "y": 0, "w": w, "h": HEADER_H,
			"image": {"color": [1, 1, 1, 1], "type": 1, "sprite": "BorderWindow", "srect": [0, 0, 64, 64],
				"border": [20, 20, 20, 20], "ppu": 64, "ppuMul": 1}},
		{"path": "Header/T_Title", "x": 40, "y": 3, "w": w - 80, "h": 67, "text": t},
		{"path": "Header/B_Back", "x": w - 55, "y": 20, "w": 30, "h": 30, "button": true,
			"image": {"color": [0, 0, 0, 0.502], "type": 1}},
		{"path": "Header/B_Back/RawImage", "x": w - 53, "y": 22, "w": 26, "h": 26,
			"raw": {"color": [1, 1, 1, 1], "tex": "Prototype_symbol_cross_32x32px", "texw": 32, "texh": 32, "uv": [0, 0, 1, 1]}},
	], _window)
	for k in made:
		if k != "Header/B_Back":
			(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	_back = made.get("Header/B_Back")
	if _back:
		_back.focus_mode = Control.FOCUS_NONE        # BackEscape: B en klikken, niet met de pijlen te kiezen [A]
		_back.gui_input.connect(func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT \
					and not (ev as InputEventMouseButton).pressed:
				SFX.ui_click()
				close_popup(true)
				_back.accept_event())
	_grid.position = Vector2(GRID_PAD, HEADER_H + GRID_PAD)
	_window.add_child(_grid)


## RefreshHatButtons [B]: een MyButtonHat per beschikbare hoed (Set: icoon of NoHat), de gekozen gemarkeerd
## (FindStartButton -> SetSelected). Opnieuw gebouwd alleen als de lijst veranderde.
func _refresh_buttons() -> void:
	var sig := available.map(func(h: Dictionary) -> String: return ehat_of(h))
	if _grid.get_meta("sig", []) != sig:
		_layout_window()
		for b in hat_buttons:
			if is_instance_valid(b):
				(b as Node).queue_free()
		hat_buttons.clear()
		for i in available.size():
			hat_buttons.append(_make_hat_button(i))
		_link()
		_grid.set_meta("sig", sig)
	_mark_selected()


func _make_hat_button(i: int) -> Control:
	var h: Dictionary = available[i]
	var made := UNITY_UI.build_template([
		{"path": "", "x": (i % COLS) * (CELL + GAP.x), "y": int(i / COLS) * (CELL + GAP.y), "w": CELL, "h": CELL,
			"button": true, "raw": {"color": [0, 0, 0, 0.502], "tex": "VignettePixelatedShorter", "texw": 0, "texh": 0,
				"uv": [0, 0, 1, 1]}},
		{"path": "Icon", "x": ICON_INSET, "y": ICON_INSET, "w": CELL - 2.0 * ICON_INSET, "h": CELL - 2.0 * ICON_INSET,
			"raw": {"color": [1, 1, 1, 1], "tex": "NoHat", "texw": 0, "texh": 0, "uv": [0, 0, 1, 1]}},
	], _grid)
	var b: Control = made.get("")
	b.name = "HatButton%d" % i
	b.focus_mode = Control.FOCUS_ALL
	(made.get("Icon") as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ic := UNITY_UI.texture_in(made.get("Icon"))
	if ic:
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.texture = K.icon(h.get("icon")) if not h.is_empty() else K.icon(NO_HAT_TEX)
	b.set_meta("bg", UNITY_UI.texture_in(b))
	b.set_meta("hat", h)
	b.mouse_entered.connect(func() -> void:
		if not b.has_focus():
			b.grab_focus())
	b.mouse_exited.connect(func() -> void: _stop_hover(b.get_meta("hat")))
	b.focus_entered.connect(func() -> void:
		SFX.ui_select()
		b.pivot_offset = b.size * 0.5
		b.scale = Vector2.ONE * HAT_HOVER_SCALE
		focused.emit(b)
		_start_hover(b.get_meta("hat")))
	b.focus_exited.connect(func() -> void:
		b.scale = Vector2.ONE
		_stop_hover(b.get_meta("hat")))
	b.gui_input.connect(func(ev: InputEvent) -> void:
		var click: bool = ev is InputEventMouseButton and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT \
			and not (ev as InputEventMouseButton).pressed
		if click or (ev.is_action_pressed("ui_accept") and not ev.is_echo()):
			SFX.ui_click()
			choose(b.get_meta("hat"))
			b.accept_event())
	return b


## Buren in het raster: links/rechts in de rij, op/neer in de kolom; aan de rand niets (NodePath(".")) [A]
## (Unity Automatic in een GridLayoutGroup).
func _link() -> void:
	var n := hat_buttons.size()
	for i in n:
		var b: Control = hat_buttons[i]
		var col := i % COLS
		var nb := {SIDE_LEFT: i - 1 if col > 0 else -1, SIDE_RIGHT: i + 1 if col < COLS - 1 and i + 1 < n else -1,
			SIDE_TOP: i - COLS, SIDE_BOTTOM: i + COLS if i + COLS < n else -1}
		for side: int in nb:
			var j: int = nb[side]
			b.set_focus_neighbor(side, b.get_path_to(hat_buttons[j]) if j >= 0 and j < n else NodePath("."))


## FindStartButton: SetSelected(true) op de knop van de gekozen hoed, false op de rest [B].
func _mark_selected() -> void:
	var si := _index_of(selected)
	for i in hat_buttons.size():
		var bg: Variant = (hat_buttons[i] as Control).get_meta("bg", null)
		if bg is TextureRect:
			(bg as TextureRect).self_modulate = HAT_SEL if i == si else HAT_BG


## MyButtonHat.StartHover -> A_HatHover [B].
func _start_hover(h: Dictionary) -> void:
	if not popup_open():
		return
	_hover = h
	hover_hat.emit(ehat_of(h))


## StopHoverButton [B]: alleen als dit de hoed onder de muis/selectie was: terug naar de hoed van voor het openen.
func _stop_hover(h: Dictionary) -> void:
	if not popup_open() or _hover == null or not is_same(_hover, h):
		return
	_hover = null
	hover_hat.emit(ehat_of(_before))


## ClickButton / MyButtonHat.OnClick [B]: kiezen, SetCharacterHat, gemarkeerd, de tekst, A_HatChanged, dicht.
func choose(h: Dictionary) -> void:
	_before = h
	selected = h
	if character != "":
		Settings.set_character_hat(character, ehat_of(h), false)
	_mark_selected()
	_update_text()
	hat_changed.emit(ehat_of(h))
	close_popup(true)


## Dicht (kruisje, B, klik buiten, keuze). OnDisable: A_HatHover met de gekozen hoed (de voorvertoning weg) en de
## selectie op B_Hat (SetSelectedGameObject(b_hats)) [B]. focus_back = false: zonder de selectie te verplaatsen (een
## ander personage, verbergen).
func close_popup(focus_back: bool) -> void:
	if not popup_open():
		return
	_popup.visible = false
	set_process_input(false)
	_hover = null
	hover_hat.emit(ehat_of(selected))
	if focus_back and b_hat and b_hat.is_visible_in_tree():
		b_hat.grab_focus()


## Update: Mouse0 buiten windowRect sluit het venster [B]; de klik gaat gewoon verder (niet opgeslokt).
func _input(ev: InputEvent) -> void:
	if not popup_open():
		return
	if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed \
			and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT and Engine.get_process_frames() != _open_frame:
		var local := _window.get_global_transform_with_canvas().affine_inverse() * (ev as InputEventMouseButton).position
		if not Rect2(Vector2.ZERO, _window.size).has_point(local):
			close_popup(true)
