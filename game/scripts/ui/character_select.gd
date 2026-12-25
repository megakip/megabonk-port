extends Control
## Personagekeuze (CharacterMenu + MyButtonCharacter + CharacterInfoUI, doc 4 §2) [B], ingedeeld zoals het origineel:
## plek, maat, plaatjes, lettertypes en kleuren uit de UI-dump "menu_personage" (MbMeter, scenario beeld_menu) [M]:
##  - links het venster "Character Selection" (62, 106, 646 x 868) met een raster van 4 kolommen: knoppen van
##    135 x 135 om de 147 px, binnen een schuifvlak (72, 176, 626 x 788) met marge 25. Een knop = Border2, achtergrond
##    MyButtonOverlay #1d1d1d, icoon 95 x 95, BorderOnly en een naamveld (Border2_Gray, alagard 22).
##  - hover = selectie: blauw vignet (VignettePixelatedShorter #00a2ff) en het icoon iets groter (StartHover).
##    Een klik of tik kiest alleen (MyButtonCharacter.OnClick is leeg [B]); dan CONFIRM. A/Enter op een tegel
##    (UISubmit -> OnConfirmCharacter) zet in het origineel de selectie op CONFIRM [B]; EIGEN TOEVOEGING (megakip 19-10):
##    is het personage kiesbaar, dan meteen naar de kaartkeuze.
##  - vaste buren (SetupButtonNavigation [B]): rij 1 omhoog = B_Back, kolom 1 links / kolom 4 rechts / laatste rij
##    omlaag = niets (NodePath(".")). Het raster scrolt mee met de selectie (AutoScrollRect, marge 20) [B].
##  - rechts het infopaneel (1275, 165, 570 x 750): icoon, naam (32), rang en runs, beschrijving (26), startwapen en
##    passief (naam 28 #f8ff00, tekst 22), skins en CONFIRM (MyButtonNew #3ca4fa).
##  - in het midden het personage in 3D (CharacterDisplay2; scripts/ui/menu_world.gd), de menucamera schuift naar
##    CameraPositions/CharacterSelection.
##  - selectiepijl (SelectionArrowNEW, canvas "Canvas") om de selectie; het masker = het schuifvlak bij een tegel, anders
##    het hele scherm [M] (code uit meta_window.gd).
## Skins (SkinSelection + SkinContainer [B]): knoppen van 65 x 65 in een raster (GridLayoutGroup: tussenruimte 5, vlak
## 510 breed = 7 per rij [B]/[M]; Tony McZoom en Amog hebben er 8). De lijst = DataManager.GetSkins, gesorteerd op
## skinType (Data.sort_skins), dezelfde lijst als een run. Een skin kiezen = erop staan (pad: CONFIRM -> omhoog ->
## links/rechts; muis/touch: klikken): op slot = niet kiesbaar; anders getoond op het menumodel (signaal skin_changed,
## A_ForceSkinDisplay) en, als hij gekocht is, de voorkeur (Settings.set_character_skin), bewaard bij verlaten of
## CONFIRM. A of klik op een vrije maar niet gekochte skin: koopvraag "Purchase skin for <zilver> N?" of de rode melding
## CANT_AFFORD [B]. Bij openen de bewaarde skin als die gekocht is, anders 0 [B]. Buren: links/rechts naar elkaar, de
## eerste links = de tegel, omlaag = CONFIRM, omhoog = niets [B].
## EIGEN TOEVOEGING (megakip 19-10): LB/LT en RB/RT (ui_tab_prev/next) bladeren door de skins (rondgaand, slot overslaan).
## Daardoor zit het draaien van het model (CharacterSpin, in het origineel LB/RB [B]) als EIGEN AANPASSING op de rechter
## stick X; slepen met muis of touch over de lege ruimte (SpinCharacterArea, OnPointerDown [B]) draait ook (signaal
## spin). B: koopvraag of hoedvenster dicht, of van skins/CONFIRM/BUY/B_Hat terug naar de tegel (handle_cancel,
## CharacterMenu.Update [B]).
## Tooltip bij een skin (SkinContainer.TooltipHoverEnter, ook bij StartHover: dus ook met de pad) [B]: op slot de eis
## (GetUnlockRequirement: de quest-tekst), anders de naam; zwart vlak (rand 20/8/7/7), alagard 22, hoogstens 300 breed,
## 5 boven het midden van de skin; in- en uitvaden met snelheid 6 (ToolTip.Update: alfa en schaal, InOutQuad) [B]. Plek
## van het vlak ten opzichte van dat punt [A] (midden erboven).
## Hoed (HatSelection, W_Hats onder het infopaneel; scripts/ui/hat_selection.gd) [B]: CONFIRM omlaag = B_Hat; de hoed
## op het menumodel via het signaal hat_shown (main_menu.gd -> menu_world.show_hat); bewaren bij verlaten of CONFIRM.
## Kiesbaar = de bewaarde voortgang zegt "beschikbaar" (Progress.character_available: gekocht, aan, prestatie klaar,
## MyAchievements.IsAvailable) [B] én het startwapen bestaat in scripts/combat/weapon_registry.gd (is_implemented).
## Niet kiesbaar: het icoon zwart (kleur #000000) [M]; is de naam nog verborgen (stat questsCompleted <
## numQuestsRequiredForVisibilityInCharacterSelection) dan "??" en de UnavailableOverlay (#000000bf) over de hele knop
## [B]/[M] (dump menu_personage). Rang en runs uit de save (CharacterProgression).
## Kopen (CharacterMenu.OnSelectCharacter / OnConfirmCharacter / BuyCharacter) [B]: vrij maar niet gekocht = in het
## infopaneel BUY (B_Purchase) in plaats van CONFIRM, en de eisen (RequirementsContainer) in plaats van de beschrijving
## (dump personage_kopen: Megachad met Aura gekocht) [M]. Bevestigen (klik/Enter op het personage): niet vrij -> rode
## popup "Character not unlocked yet" bij het personage (UiTextPopup) [B]; vrij maar niet gekocht -> de selectie naar
## BUY; BUY -> signaal buy_character (main_menu: GoToUnlocks + UnlocksUi.FocusCharacterPurchase) [B]. Er is geen
## koopvenster in de personagekeuze zelf.

signal confirmed
signal back
signal selection_changed
signal buy_character(cd: Dictionary)
signal skin_changed(index: int)             # skin op het menumodel (index in Data.skins van het gekozen personage)
signal spin(deg: float)                     # CharacterSpin.AddSpin voor het menumodel
signal hat_shown(hat_name: String)          # A_HatHover/A_HatChanged: de hoed op het menumodel ("" = geen)

const K := preload("res://scripts/ui/ui_kit.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const META := preload("res://scripts/ui/meta_ui.gd")
const QUICK_QUESTS := preload("res://scripts/ui/quick_quests.gd")
const QUESTION_MARK := "Texture2D:icon_question@sharedassets1.assets#1394"     # IconManager.questionMark [B]
const REGISTRY_PATH := "res://scripts/combat/weapon_registry.gd"
const DUMP := "menu_personage"
const ROOT := "Tabs/Character"
const W := "Tabs/Character/W_Character"
const GRID := "Tabs/Character/W_Character/WindowLayers/Content/ScrollRect/CharacterGrid"
const INFO := "Tabs/Character/W_Character/W_Stats (1)/Content"
const SKINS := "Tabs/Character/W_Character/W_Stats (1)/Content/Content/Skins (1)/Skins (1)"
const COLS := 4
const PITCH := 147.0
const PAD := 25.0
const SKIN_PITCH := 70.0                    # 65 + tussenruimte 5 [B] GridLayoutGroup Skins (1)
const SKIN_SIZE := 65.0
const SKIN_COLS := 7                        # 510 breed: 7 per rij, de 8e op rij 2 [M]/[A]
const SCROLL_MARGIN := 20.0                 # AutoScrollRect padding [B]
const SCROLL_RECT := Rect2(72, 176.1, 626, 787.8)    # ScrollRect = SelectionArrowNEW/Mask bij een tegel [M]
const SPIN_PAD := 4.0                       # CharacterSpin.controllerSpin per beeld (60 per s) [B]
const SPIN_STICK_DEADZONE := 0.2            # rechter stick [A]
const UNSELECTED := Color(0, 0, 0, 0.8)     # SkinContainer Unselected #000000cc [M]
const BUY_DUMP := "personage_kopen"
const REQ := "Tabs/Character/W_Character/W_Stats (1)/Content/Content/RequirementsContainer"
const REQ_PITCH := 55.0              # RequirementPrefab 40 hoog, 335 -> 390 (dump personage_kopen) [M]
const META_WINDOW := preload("res://scripts/ui/meta_window.gd")
const UI_TEXT_POPUP := preload("res://scripts/ui/ui_text_popup.gd")
const QUALITY := preload("res://scripts/core/quality.gd")
const HAT_SELECTION := preload("res://scripts/ui/hat_selection.gd")
const TIP_PATH := "MouseUI/Tooltip (1)/RawImage/T_Tip"      # canvas "Canvas" van de dump [M]
const TIP_SPEED := 6.0                      # ToolTip.speed [B]
const TIP_PAD := Rect2(20, 7, 8, 7)         # VerticalLayoutGroup RawImage: links 20, boven 7, rechts 8, onder 7 [B]
const TIP_MAX_W := 300.0                    # TextSizer T_Tip MaxSize.x [B]
const TIP_UP := 5.0                         # Vector3.up x 5 boven de skin [B]

var _cards: Dictionary = {}              # personage -> Button
var _selected := "Fox"
var _chars: Array = []
var _dump := {}
var _ui := {}
var _card_tpl: Array = []
var _skin_tpl: Array = []
var _skin_lock_tpl: Array = []
var _skins_box: Control
var _confirm: Control
var _hint: Label
var _cash: Control
var _pulse: Array = []                   # T_Price-teksten die pulseren
var _skin_buy_tpl: Array = []
var _purchase: Control               # B_Purchase ("Buy")
var _req_box: Control                # RequirementsContainer
var _req_tpl: Array = []
var _req_check: Dictionary = {}
var _popup: Control
var _grid: GridContainer                 # het raster met de tegels (een tegel kan opnieuw gebouwd worden)
var _card_sig: Dictionary = {}           # personage -> vingerafdruk van zijn tegel (_card_signature) bij het bouwen
var _scroll: ScrollContainer             # het schuifvlak van het raster
var _back: Control                       # B_Back (kruisje in de kop)
var _arrow: Control                      # SelectionArrowNEW
var _arrow_mask: Control
var _skins: Array = []                   # Data.skins(personage) (gesorteerd), dezelfde lijst als een run
var _skin_btns: Array = []               # per skin een knop
var _skin_sel := 0                       # SkinSelection.currentlySelected
var _skin_char := ""                     # ECharacter van de getoonde skins ("" = geen)
var _skin_dirty := false                 # voorkeur (skin of hoed) veranderd, nog niet naar config.json
var _hats: Control                       # HatSelection (hat_selection.gd)
var _tip: Control                        # Tooltip (1): vlak + tekst
var _tip_bg: ColorRect
var _tip_lab: Label
var _tip_x := 0.0                        # ToolTip.x: 0 = weg, 1 = helemaal te zien
var _tip_on := false                     # ToolTip.visible
var _prompt: Control                     # koopvraag voor een skin (DynamicWindowPrompt [O]: niet gedumpt)
var _prompt_head: Label
var _prompt_text: Control
var _prompt_yes: Button
var _prompt_no: Button
var _prompt_skin := -1
var _drag := false                       # slepen over SpinCharacterArea
var _drag_x := 0.0
var _has_tab_actions := false
var _info_for := ""                     # het personage waarvoor het infopaneel en de skins gebouwd zijn
# Eigen optimalisatie (megakip: alles optimaliseren), zelfde beeld: de skinrij van een personage blijft verborgen staan en
# komt terug zolang naam, icoon, slot en aankoop van zijn skins gelijk zijn (pc 2,7 ms per wissel voor 6-8 skins uit
# sjablonen [M]). Sinds golf 2 ook op de pc (eerst alleen LOW_END): het beeld is gelijk aan opnieuw bouwen.
var skin_cache := -1                     # -1 = de stand (aan); 0/1 voor tests
var _skin_sets: Dictionary = {}          # personage -> {"box": Control, "btns": Array, "sig": int}
var _joy_pads: Array[int] = []           # verbonden pads (Input.joy_connection_changed): de rechter stick zonder array per beeld


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_has_tab_actions = InputMap.has_action(&"ui_tab_prev") and InputMap.has_action(&"ui_tab_next")
	_load_chars()
	_build()
	visible = false
	set_process(false)                  # _process alleen zolang het scherm zichtbaar is
	_joy_pads = Input.get_connected_joypads()
	Input.joy_connection_changed.connect(_on_joy_changed)
	visibility_changed.connect(func() -> void:
		set_process(is_visible_in_tree())
		if not is_visible_in_tree():
			_close_prompt(false)
			if _hats:
				_hats.call("close_popup", false)
			_hide_tip(true)
			_drag = false
			_flush_skin_pref())


func _on_joy_changed(_device: int, _connected: bool) -> void:
	_joy_pads = Input.get_connected_joypads()


## De skin-voorkeur ook bewaren als het spel sluit of naar de achtergrond gaat terwijl dit scherm open is [A] (het
## origineel bewaart de config bij afsluiten).
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_PAUSED \
			or what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_EXIT_TREE:
		_flush_skin_pref()


func _load_chars() -> void:
	_chars = Data.all("CharacterData").filter(func(c: Dictionary) -> bool: return bool(c.get("isEnabled", true)))
	_chars.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		# gesorteerd op prijs (UnlockableBase.GetPrice), daarna sortingPriority en naam
		if int(a.get("price", 0)) != int(b.get("price", 0)):
			return int(a.get("price", 0)) < int(b.get("price", 0))
		if int(a.get("sortingPriority", 0)) != int(b.get("sortingPriority", 0)):
			return int(a.get("sortingPriority", 0)) < int(b.get("sortingPriority", 0))
		# gelijke prijs: het origineel zet Robinette (#7851) vóór Monke (#7825) (schermafbeelding) [M]; hier dus het
		# hoogste pathID eerst [A] (List.Sort is niet stabiel; de volgorde van de invoerlijst is onbekend)
		return Data.ref_path_id(str(a.get("_source", ""))) > Data.ref_path_id(str(b.get("_source", ""))))


static var _reg_target: Object = null
static var _reg_loaded := false


## Het weapon_registry-object (statische klasse of instantie), eenmalig geladen; null als het ontbreekt of niet compileert.
static func _registry() -> Object:
	if _reg_loaded:
		return _reg_target
	_reg_loaded = true
	if not ResourceLoader.exists(REGISTRY_PATH):
		return null
	var reg: GDScript = load(REGISTRY_PATH) as GDScript
	if reg == null:
		return null
	var static_call := false
	for m in reg.get_script_method_list():
		if m["name"] == "is_implemented":
			static_call = (int(m["flags"]) & METHOD_FLAG_STATIC) != 0
	_reg_target = reg if (static_call or not reg.can_instantiate()) else reg.new()
	return _reg_target


## Kiesbaar: vrijgespeeld in de save en het startwapen bestaat in de namaak.
static func is_available(cd: Dictionary) -> bool:
	return Progress.character_available(cd) and weapon_implemented(cd)


## Het startwapen van een personage bestaat in dit spel (nog) niet = personage vergrendeld.
static func weapon_implemented(cd: Dictionary) -> bool:
	var wref: String = str(cd.get("weapon", ""))
	var wdata := Data.ref(wref)
	var names: Array[String] = []
	# WeaponRegistry.is_implemented kent de EWeapon-naam ("FireStaff"); de andere namen zijn een vangnet
	for k in ["eWeapon", "localizedName"]:
		if str(wdata.get(k, "")) != "":
			names.append(str(wdata.get(k)))
	if wref != "":
		names.append(Data.ref_name(wref))
	var target := _registry()
	if target == null or not target.has_method("is_implemented"):
		return str(cd.get("m_Name", "")) == "Fox"
	for n in names:
		if bool(target.call("is_implemented", n)):
			return true
	return false


func _build() -> void:
	_dump = UNITY_UI.load_dump(DUMP)
	# SpinCharacterArea (1920 x 1080, achter alles): slepen over de lege ruimte draait het model [B] CharacterSpin
	var spin_area := Control.new()
	spin_area.name = "SpinCharacterArea"
	spin_area.mouse_filter = Control.MOUSE_FILTER_STOP
	spin_area.size = Vector2(1920, 1080)
	spin_area.gui_input.connect(_on_spin_input)
	add_child(spin_area)
	# vaste delen; het raster, de skins en de knop-sjablonen komen apart
	var skip := func(path: String) -> bool:
		# zilver rechtsboven en het versienummer staan in hetzelfde canvas, ook op dit scherm [M]
		if path == "Cash" or path == "Cash/Text (TMP)" or path.begins_with("Cash/Text (TMP)/") or path == "Version (1)":
			return false
		if path == ROOT or path.begins_with(W) or W.begins_with(path + "/"):
			return path.begins_with(GRID + "/") or path.begins_with(SKINS + "/") or path == ROOT + "/SpinCharacterArea"
		return true
	_ui = UNITY_UI.build(_dump, "UI", self, skip)
	_cash = _ui.get("Cash/Text (TMP)")
	_card_tpl = UNITY_UI.template(_dump, "UI", GRID + "/CharacterPrefabUI(Clone)", 0)
	_skin_tpl = UNITY_UI.template(_dump, "UI", SKINS + "/SkinContainer", 0)
	_skin_lock_tpl = UNITY_UI.template(_dump, "UI", SKINS + "/SkinContainer(Clone)", 0)
	_skin_buy_tpl = UNITY_UI.template(_dump, "UI", SKINS + "/SkinContainer(Clone)", 1)    # Fox Speedrun: 21 silver [M]
	var sel_tpl := UNITY_UI.template(_dump, "UI", GRID + "/CharacterPrefabUI", 0)
	for n in sel_tpl:
		if n.path == "CharacterSelectedOverlay":
			n["x"] = 1.0
			n["y"] = 1.0
			_card_tpl.insert(2, n)          # vignet tussen achtergrond en icoon, zoals in de prefab

	# raster in een schuifvlak op de plek van ScrollRect
	var sr: Dictionary = _node(GRID.get_base_dir())
	var scroll := ScrollContainer.new()
	scroll.position = Vector2(float(sr.get("x", 72)), float(sr.get("y", 176)))
	scroll.size = Vector2(float(sr.get("w", 626)) - 20.0, float(sr.get("h", 788)))
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.follow_focus = false                 # meeschuiven met marge 20 doet _ensure_card_visible (AutoScrollRect)
	add_child(scroll)
	_scroll = scroll
	# muiswiel: de selectiepijl schuift mee
	scroll.get_v_scroll_bar().value_changed.connect(func(_v: float) -> void: _refresh_arrow.call_deferred())
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", int(PAD))
	margin.add_theme_constant_override("margin_top", int(PAD))
	margin.add_theme_constant_override("margin_bottom", int(PAD))
	scroll.add_child(margin)
	var grid := GridContainer.new()
	grid.columns = COLS
	grid.add_theme_constant_override("h_separation", int(PITCH - 135.0))
	grid.add_theme_constant_override("v_separation", int(PITCH - 135.0))
	margin.add_child(grid)
	_grid = grid
	for cd in _chars:
		grid.add_child(_make_card(cd))

	# skins: een raster onder "Skin" (Skins (1)/Skins (1), 510 breed)
	var sk: Dictionary = _node(SKINS)
	_skins_box = Control.new()
	_skins_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_skins_box.position = Vector2(float(sk.get("x", 1305)), float(sk.get("y", 680)))
	add_child(_skins_box)

	# terug (B_Back: kruis in de kop) en bevestigen (B_Confirm); de selectiepijl erom
	var bb: Control = _ui.get(W + "/Header/Header/B_Back")
	_back = bb
	if bb:
		UNITY_UI.hook_button(bb, func() -> void: back.emit(), _place_arrow_full)
	_confirm = _ui.get(INFO + "/Footer/B_Confirm")
	if _confirm:
		UNITY_UI.hook_button(_confirm, _on_confirm, _place_arrow_full)
	_hint = K.label("", 22, Color("ff8a8a"), HORIZONTAL_ALIGNMENT_CENTER, 4)
	var ft: Dictionary = _node(INFO + "/Footer")
	_hint.position = Vector2(float(ft.get("x", 1305)), float(ft.get("y", 815)) - 30.0)
	_hint.size = Vector2(float(ft.get("w", 510)), 28)
	_hint.visible = false
	add_child(_hint)
	_build_purchase()
	_link_cards()
	# hoed: paneel W_Hats en venster W_HatsSelection (hat_selection.gd), onder de koopvraag en de selectiepijl
	_hats = HAT_SELECTION.new()
	_hats.name = "HatSelection"
	add_child(_hats)
	_hats.call("setup", _node(INFO + "/Footer/B_Confirm/T_Text").get("text", {}))
	_hats.connect("hover_hat", _on_hat_hover)
	_hats.connect("hat_changed", _on_hat_changed)
	_hats.connect("focused", _place_arrow_full)
	_build_prompt()
	_build_tip()
	# selectiepijl bovenop (SelectionArrowNEW, canvas "Canvas")
	var made := META_WINDOW.make_arrow(self, _dump)
	if not made.is_empty():
		_arrow = made[0]
		_arrow_mask = made[1]


static func _dump_node(dump: Dictionary, path: String) -> Dictionary:
	for cv in dump.get("canvases", []):
		if cv.get("name") != "UI":
			continue
		for n in cv.get("nodes", []):
			if n.path == path:
				return n
	return {}


## B_Purchase en de RequirementsContainer uit de dump personage_kopen [M]; de balk van een stat-eis komt uit de
## Unlocks-footer (unlocks_voortgang), rechts in de rij en verticaal in het midden [A].
func _build_purchase() -> void:
	var dump := UNITY_UI.load_dump(BUY_DUMP)
	var bp := UNITY_UI.template(dump, "UI", INFO + "/Footer/B_Purchase", 0)
	var footer: Control = _ui.get(INFO + "/Footer")
	if footer and not bp.is_empty():
		var holder := Control.new()
		holder.name = "B_PurchaseHolder"
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var fn := _node(INFO + "/Footer")
		var pn := _dump_node(dump, INFO + "/Footer/B_Purchase")
		holder.position = Vector2(float(pn.get("x", 0)) - float(fn.get("x", 0)), float(pn.get("y", 0)) - float(fn.get("y", 0)))
		footer.add_child(holder)
		var made := UNITY_UI.build_template(bp, holder)
		for k in made:
			(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
		_purchase = made.get("")
		if _purchase:
			_purchase.mouse_filter = Control.MOUSE_FILTER_STOP
			UNITY_UI.hook_button(_purchase, _on_purchase, _place_arrow_full)
			_purchase.visible = false
	var rn := _dump_node(dump, REQ)
	_req_box = Control.new()
	_req_box.name = "RequirementsContainer"
	_req_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_req_box.position = Vector2(float(rn.get("x", 1305)), float(rn.get("y", 335)))
	_req_box.size = Vector2(float(rn.get("w", 510)), float(rn.get("h", 100)))
	add_child(_req_box)
	var row_tpl := UNITY_UI.template(dump, "UI", REQ + "/RequirementPrefab", 0)
	_req_tpl = row_tpl.filter(func(n: Dictionary) -> bool: return n.path != "Checkmark/RawImage")
	for n in row_tpl:
		if n.path == "Checkmark/RawImage":
			_req_check = n
	# de balk (Progress) uit de Unlocks-footer: rechts, verticaal in het midden van de rij van 40 [A]
	var vg := UNITY_UI.load_dump("unlocks_voortgang")
	var vt := UNITY_UI.template(vg, "UI", "Tabs/W_Unlocks/Footer/Footer/RequirementsContainer/RequirementPrefab", 0)
	if not _req_tpl.is_empty() and not vt.is_empty():
		var w_row := float(_req_tpl[0].w)
		var h_row := float(_req_tpl[0].h)
		var w_v := float(vt[0].w)
		var h_v := float(vt[0].h)
		var margin := 0.0
		for n in vt:
			if n.path == "Text":
				margin = w_v - (float(n.x) + float(n.w))
		for i in _req_tpl.size():
			var n: Dictionary = _req_tpl[i]
			if n.path == "Text" or str(n.path).begins_with("Text/"):
				var m: Dictionary = n.duplicate()
				m["w"] = w_row - float(n.x) - margin
				_req_tpl[i] = m
		for n in vt:
			if str(n.path).begins_with("Progress"):
				var m2: Dictionary = n.duplicate()
				m2["x"] = float(n.x) + (w_row - w_v)
				m2["y"] = float(n.y) + (h_row - h_v) * 0.5
				_req_tpl.append(m2)
	_popup = UI_TEXT_POPUP.new()
	add_child(_popup)


## CharacterMenu.BuyCharacter [B]: GoToUnlocks + FocusCharacterPurchase.
func _on_purchase() -> void:
	SFX.play_lin("Enter5", 0.75, 1.0, 0.02, 0.06)
	_flush_skin_pref()
	buy_character.emit(Data.so("CharacterData", _selected))


## Voor testen: BUY indrukken.
func press_purchase() -> void:
	_on_purchase()


func purchase_visible() -> bool:
	return _purchase != null and _purchase.visible


func _node(path: String) -> Dictionary:
	for cv in _dump.get("canvases", []):
		if cv.get("name") == "UI":
			for n in cv.get("nodes", []):
				if n.path == path:
					return n
	return {}


func _make_card(cd: Dictionary) -> Button:
	var name: String = str(cd.get("m_Name", ""))
	var ok := is_available(cd)
	var b := K.invisible_button()
	b.custom_minimum_size = Vector2(135, 135)
	var made := UNITY_UI.build_template(_card_tpl, b)
	for k in made:
		(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	var unlocked := Progress.is_unlocked(cd)
	var icon := UNITY_UI.texture_in(made.get("CharacterImage"))
	if icon:
		icon.texture = K.icon(cd.get("icon"))
		# MyButtonCharacter.Refresh: niet vrijgespeeld = Color(0, 0, 0, 1), anders wit [B]
		icon.modulate = Color.WHITE if unlocked else Color.BLACK
	var sel: Control = made.get("CharacterSelectedOverlay")
	if sel:
		sel.name = "Sel"
		sel.visible = false
	if unlocked and not Progress.is_purchased(cd):
		_add_price(made, Progress.price_of(cd))
	var shown := unlocked or Progress.character_name_visible(cd)
	META.put_fit(made, _card_tpl, "NameField/t_name", str(cd.get("localizedName", name)) if shown else "??")
	if not shown:
		# UnavailableOverlay: RawImage #000000bf over de hele knop (135 x 135), ook over het naamveld [M]
		var over := K.rect(Color("000000bf"))       # 2D mengt lineair (hdr_2d), net als Unity
		over.mouse_filter = Control.MOUSE_FILTER_IGNORE
		over.size = Vector2(135, 135)
		(made[""] as Control).add_child(over)
	b.set_meta("img", made.get("CharacterImage"))
	b.mouse_entered.connect(func() -> void:
		SFX.play_lin("Select", 0.5, 1.0, 0.03, 0.06)
		_select(name))
	b.focus_entered.connect(func() -> void:
		_select(name)
		_ensure_card_visible(b)
		_place_arrow_card.call_deferred(b))      # na het schuiven (de sortering van het raster komt eerst)
	b.gui_input.connect(_on_card_input.bind(name))
	_cards[name] = b
	_card_sig[name] = _card_signature(cd)
	return b


## Vingerafdruk van alles waar _make_card van afhangt: vrijgespeeld, gekocht en naam zichtbaar [A]. Verandert die
## (Unlock All aan of uit, kopen in Unlocks, een prestatie klaar), dan is de tegel een verouderde momentopname.
static func _card_signature(cd: Dictionary) -> int:
	return int(Progress.is_unlocked(cd)) | (int(Progress.is_purchased(cd)) << 1) | (int(Progress.character_name_visible(cd)) << 2)


## MyButtonCharacter.OnItemPurchased -> Refresh [B]: een tegel waarvan de vingerafdruk veranderde opnieuw bouwen, op
## dezelfde plek in het raster; de andere tegels blijven staan (Switch: geen 21 tegels per keer).
func _refresh_cards() -> void:
	if _grid == null:
		return
	var changed := false
	for cd in _chars:
		var name: String = str(cd.get("m_Name", ""))
		if int(_card_sig.get(name, -1)) == _card_signature(cd):
			continue
		changed = true
		var old: Control = _cards.get(name)
		var had_focus := old != null and old.has_focus()
		var card := _make_card(cd)
		_grid.add_child(card)
		if old:
			_grid.move_child(card, old.get_index())
			_pulse = _pulse.filter(func(p: Variant) -> bool: return is_instance_valid(p) and not old.is_ancestor_of(p))
			_grid.remove_child(old)
			old.queue_free()
		if had_focus:
			card.grab_focus()
	if changed:
		_link_cards()


## CharacterMenu.SetupButtonNavigation [B]: omhoog de tegel erboven (rij 1: B_Back), omlaag de tegel eronder, links en
## rechts de buren in de rij; waar het origineel niets heeft (kolom 1 links, kolom 4 rechts, de laatste rij omlaag)
## NodePath("."): de selectie blijft staan (pad_ui_actions.gd vult dat niet in).
func _link_cards() -> void:
	var n := _chars.size()
	for i in n:
		var b: Control = _cards.get(str(_chars[i].get("m_Name", "")))
		if b == null:
			continue
		var col := i % COLS
		var up: Control = _card_at(i - COLS) if i >= COLS else _back
		var down: Control = _card_at(i + COLS) if i + COLS < n else null
		var left: Control = _card_at(i - 1) if col > 0 else null
		var right: Control = _card_at(i + 1) if col < COLS - 1 and i + 1 < n else null
		b.focus_neighbor_top = b.get_path_to(up) if up else NodePath(".")
		b.focus_neighbor_bottom = b.get_path_to(down) if down else NodePath(".")
		b.focus_neighbor_left = b.get_path_to(left) if left else NodePath(".")
		b.focus_neighbor_right = b.get_path_to(right) if right else NodePath(".")


func _card_at(i: int) -> Control:
	if i < 0 or i >= _chars.size():
		return null
	return _cards.get(str(_chars[i].get("m_Name", "")))


## AutoScrollRect.EnsureVisible [B]: de gekozen tegel helemaal in beeld, met 20 marge.
func _ensure_card_visible(b: Control) -> void:
	if _scroll == null or not is_instance_valid(b):
		return
	var y := b.position.y + _grid.position.y + (_grid.get_parent() as Control).position.y
	var h := b.size.y
	var s := float(_scroll.scroll_vertical)
	if y - SCROLL_MARGIN < s:
		s = y - SCROLL_MARGIN
	elif y + h + SCROLL_MARGIN > s + _scroll.size.y:
		s = y + h + SCROLL_MARGIN - _scroll.size.y
	_scroll.scroll_vertical = int(roundf(maxf(s, 0.0)))


## RequiresPurchase (1): vrijgespeeld maar nog niet gekocht. RawImage #004080 (alfa 0,97) tussen icoon en rand, met
## T_Price "<size=110%><sprite name=silver></size> {prijs:N0}" (alagard 36, midden, licht pulserend: AnimateUi
## scaleAmount 0,06, scaleSpeed 6) [B] level1#7344, #6623, MyButtonCharacter. Maat van het vlak [A]: de hele knop.
func _add_price(made: Dictionary, price: int) -> void:
	var root := made[""] as Control
	var over := K.rect(Color(0.0, 0.251, 0.502, 0.973))
	over.mouse_filter = Control.MOUSE_FILTER_IGNORE
	over.size = Vector2(135, 135)
	root.add_child(over)
	var border: Control = made.get("Border")
	if border:
		root.move_child(over, border.get_index())
	# tekststijl van de prijs op een skin (zelfde lettertype, schaduw en uitlijning), maat 36
	var t: Dictionary = (_node(SKINS + "/SkinContainer(Clone)/NeedsPurchase/Text (TMP)").get("text", {}) as Dictionary).duplicate()
	t["t"] = "<size=110%><sprite name=silver></size> " + META.n0(price)
	t["size"] = 36.0
	var box := Control.new()
	box.name = "T_Price"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.size = Vector2(135, 104)
	root.add_child(box)
	box.add_child(UNITY_UI._text(t, box.size))
	_pulse.append(box)


func _process(delta: float) -> void:
	if not visible:
		return
	var t := Time.get_ticks_msec() / 1000.0
	for lab in _pulse:
		if is_instance_valid(lab):
			(lab as Control).pivot_offset = (lab as Control).size * 0.5
			(lab as Control).scale = Vector2.ONE * (1.0 + 0.06 * sin(t * 6.0))     # AnimateUi [B]/[A]
	_tip_update(delta)
	if prompt_open() or (_hats and bool(_hats.call("popup_open"))):
		return
	# EIGEN TOEVOEGING (megakip 19-10): LB/LT en RB/RT bladeren door de skins
	if _has_tab_actions:
		if Input.is_action_just_pressed(&"ui_tab_prev"):
			cycle_skin(-1)
		elif Input.is_action_just_pressed(&"ui_tab_next"):
			cycle_skin(1)
	# EIGEN AANPASSING: draaien met de rechter stick X (het origineel: LB/RB, 4 per beeld [B]; hier 4 x 60 per s)
	var x := _right_stick_x()
	if absf(x) > SPIN_STICK_DEADZONE:
		spin.emit(-x * SPIN_PAD * 60.0 * delta)


## De rechter stick X van de pad die het verst staat (Switch: de lader stuurt pad 0).
func _right_stick_x() -> float:
	if _joy_pads.is_empty():
		return Input.get_joy_axis(0, JOY_AXIS_RIGHT_X)
	var best := 0.0
	for d in _joy_pads:
		var v := Input.get_joy_axis(d, JOY_AXIS_RIGHT_X)
		if absf(v) > absf(best):
			best = v
	return best


## SpinCharacterArea [B]: indrukken = mouseSpinning, slepen = totalSpin - dx (begrensd in menu_world.gd), loslaten =
## stoppen. Een tik op het scherm is op de Switch ook een muisklik (touch wordt muis).
func _on_spin_input(ev: InputEvent) -> void:
	if ev is InputEventMouseButton and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		_drag = (ev as InputEventMouseButton).pressed
		_drag_x = (ev as InputEventMouseButton).position.x
	elif ev is InputEventMouseMotion and _drag:
		var x := (ev as InputEventMouseMotion).position.x
		if x != _drag_x:
			spin.emit(-(x - _drag_x))
		_drag_x = x


func open() -> void:
	visible = true
	refresh_meta()
	if _hats:
		_hats.call("refresh_available")     # CharacterMenu.OnEnable: het hoedpaneel alleen met een gekochte hoed [B]
		_hats.set("character", "")          # de hoed opnieuw uit de voorkeur (OnSelectCharacter)
	_selected = Run.character if _cards.has(Run.character) else "Fox"
	_select(_selected, true)
	var b: Control = _cards.get(_selected)
	if b:
		b.grab_focus.call_deferred()


## Tegel: een klik of tik kiest alleen (MyButtonCharacter.OnClick is leeg [B]; de selectie kwam al bij het indrukken),
## A/Enter = _confirm_card.
func _on_card_input(ev: InputEvent, name: String) -> void:
	if ev is InputEventMouseButton and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT and not ev.pressed:
		SFX.play_lin("Enter5", 0.75, 1.0, 0.02, 0.06)   # MyButton.PlaySfx [B]
		_select(name)
	elif ev.is_action_pressed("ui_accept") and not ev.is_echo():
		SFX.play_lin("Enter5", 0.75, 1.0, 0.02, 0.06)
		_select(name)
		_confirm_card()
		accept_event()


## Zilver rechtsboven en de staat van de knoppen uit de save.
func refresh_meta() -> void:
	META.set_cash(_cash)
	_refresh_cards()


## CharacterMenu.OnConfirmCharacter [B] (A/Enter op een tegel): niet kiesbaar -> rode popup bij de knop (UiTextPopup,
## cantUseCharacterReason); vrij maar niet gekocht -> de selectie naar BUY (ForceHoverButton(b_purchase)); kiesbaar ->
## in het origineel de selectie naar CONFIRM [B]; EIGEN TOEVOEGING (megakip 19-10): meteen naar de kaartkeuze.
func _confirm_card() -> void:
	var cd := Data.so("CharacterData", _selected)
	if is_available(cd):
		_go()
	elif Progress.is_unlocked(cd) and not Progress.is_purchased(cd):
		if _purchase:
			_purchase.grab_focus()
	else:
		var b: Control = _cards.get(_selected)
		var reason := Data.text("PopupText/CHARACTER_NOT_UNLOCKED", "Character not unlocked yet")
		_hint.text = reason
		if _popup:
			_popup.call("show_text", reason, b, Color(1, 0, 0, 1), 1.0)


## B_Confirm (CONFIRM): kiesbaar -> de kaartkeuze; anders (grijze CONFIRM) dezelfde uitleg als bij de tegel [A].
func _on_confirm() -> void:
	if is_available(Data.so("CharacterData", _selected)):
		_go()
	else:
		_confirm_card()


## Verder naar de kaartkeuze: eerst de skin-voorkeur bewaren (bij CONFIRM).
func _go() -> void:
	_flush_skin_pref()
	confirmed.emit()


## CharacterMenu.Update [B]: B in het infopaneel (skins, CONFIRM, BUY) zet de selectie terug op de tegel; een open
## koopvraag sluit eerst ("No"). Waar = afgehandeld; onwaar = het hoofdmenu gaat terug (main_menu.gd).
func handle_cancel() -> bool:
	if prompt_open():
		_close_prompt(true)
		return true
	if _hats and bool(_hats.call("popup_open")):
		SFX.ui_click()                          # BackEscape drukt op het kruisje [A]
		_hats.call("close_popup", true)
		return true
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	var hat_btn: Variant = _hats.get("b_hat") if _hats else null
	if f != null and (f == _confirm or f == _purchase or _skin_btns.has(f) or f == hat_btn):
		var b: Control = _cards.get(_selected)
		if b:
			SFX.ui_select()                     # ForceHoverButton op de tegel: de select-klank [A]
			b.grab_focus()
			return true
	return false


## force = het infopaneel en de skins ook opnieuw als dit personage er al staat (openen, na kopen). Anders alleen bij
## een ander personage: een tegel die de selectie terugkrijgt (B uit de skins, muis erover) bouwt niets opnieuw.
func _select(name: String, force := false) -> void:
	_selected = name
	for n in _cards:
		var card := _cards[n] as Control
		var on: bool = n == name
		var s := card.get_node_or_null("Root/Sel")
		if s:
			(s as Control).visible = on
		# StartHover: het icoon iets groter (99,75 i.p.v. 95 bij de gekozen knop in de dump)
		var img: Variant = card.get_meta("img", null)
		if img is Control:
			var c := img as Control
			c.pivot_offset = c.size * 0.5
			c.scale = Vector2.ONE * (1.05 if on else 1.0)
	var cd: Dictionary = Data.so("CharacterData", name)
	var ok := is_available(cd)
	if ok:
		Run.character = name
		selection_changed.emit()
	# CharacterMenu.OnSelectCharacter: vrij en gekocht = CONFIRM actief; vrij maar niet gekocht = BUY in plaats van
	# CONFIRM; dicht = CONFIRM Inactive (grijs) [B]
	var buyable := Progress.is_unlocked(cd) and not Progress.is_purchased(cd)
	if _confirm:
		_confirm.modulate = Color.WHITE if ok else Color(0.6, 0.6, 0.6)
		_confirm.visible = not buyable
	if _purchase:
		_purchase.visible = buyable
	_hint.text = ""
	if _hats:
		var e_char := str(cd.get("eCharacter", name))
		if str(_hats.get("character")) != e_char:
			_hats.call("set_character", e_char)  # HatSelection.OnSelectCharacter [B]
	if force or name != _info_for:
		_info_for = name
		_fill_info(cd)
	else:
		_link_skins()                   # CONFIRM of BUY kan gewisseld zijn
		_link_footer()


# ---------------------------------------------------------------- informatiepaneel

func _put(path: String, txt: String) -> void:
	var lab := UNITY_UI.label_in(_ui.get(path))
	if lab:
		var t: Dictionary = _node(path).get("text", {})
		UNITY_UI.set_text(lab, txt, int(t.get("style", 0)), float(t.get("size", 24)))


func _set_tex(path: String, tex: Texture2D) -> void:
	var tr := UNITY_UI.texture_in(_ui.get(path))
	if tr:
		tr.texture = tex


## CharacterInfoUI.OnCharacterSelected [B]:
##  - vrij: icoon, naam, "Rank N" ("{0} {1}": Other/RANK + rang), "N Runs", balk = voortgang naar de volgende rang,
##    beschrijving, startwapen, passief, skins;
##  - niet vrijgespeeld: wapen en passief "???" met vraagteken-iconen, rang en runs leeg, balk weg, geen skins; de
##    eisen (reqContainer) in plaats van de beschrijving; naam "??" (en geen eisen) als het personage verborgen is;
##  - vrij maar niet gekocht: alles zichtbaar, maar de eisen in plaats van de beschrijving.
## [A] de eisen staan hier als tekstregels op de plek van de beschrijving (geen dump van de RequirementsContainer).
func _fill_info(cd: Dictionary) -> void:
	var unlocked := Progress.is_unlocked(cd)
	var bought := Progress.is_purchased(cd)
	var e_char := str(cd.get("eCharacter", cd.get("m_Name", "")))
	var qmark := K.icon(QUESTION_MARK)
	_set_tex(INFO + "/Header/CharacterContainer/Container/CharacterIcon", K.icon(cd.get("icon")) if unlocked else qmark)
	var name_shown := unlocked or Progress.character_name_visible(cd)
	_put(INFO + "/Header/NameAndRank/t_Name", str(cd.get("localizedName", "")) if name_shown else "??")
	var rank_txt := ("%s %d" % [Data.text("Other/RANK", "Rank"), Progress.character_rank(e_char)]) if unlocked else ""
	var runs_txt := ("%d %s" % [Progress.character_runs(e_char), Data.text("Other/RUNS", "Runs")]) if unlocked else ""
	_put(INFO + "/Header/NameAndRank/Rank/T_Rank", rank_txt)
	_put(INFO + "/Header/NameAndRank/Runs/T_Rank", runs_txt)
	# rangkader en -icoon kleur (0, 0, 0, 0) als het personage dicht is [B]
	for icon_path in [INFO + "/Header/NameAndRank/Rank", INFO + "/Header/NameAndRank/Runs"]:
		var holder: Control = _ui.get(icon_path)
		if holder:
			holder.modulate = Color.WHITE if unlocked else Color(0, 0, 0, 0)
	var bar: Control = _ui.get(INFO + "/Header/NameAndRank/LevelProgress")
	if bar:
		bar.visible = unlocked
	# balk: localScale.x = CurrentLevelProgress(xp) [B]
	var prog: Control = _ui.get(INFO + "/Header/NameAndRank/LevelProgress/Progress/ProgressReal")
	if prog:
		if not prog.has_meta("full_w"):
			prog.set_meta("full_w", float(_node(INFO + "/Header/NameAndRank/LevelProgress/Progress").get("w", prog.size.x)))
		prog.size.x = float(prog.get_meta("full_w")) * Progress.character_rank_progress(e_char)
	# gekocht: de beschrijving; anders de eisen (RequirementsContainer.Set) op dezelfde plek [B]/[M]
	var show_req := not (unlocked and bought) and name_shown
	_put(INFO + "/Content/T_Description", str(cd.get("localizedDescription", "")) if unlocked and bought else "")
	_fill_requirements(cd if show_req else {})
	var w := Data.ref(str(cd.get("weapon", "")))
	var p := Data.ref(str(cd.get("passive", "")))
	if unlocked:
		_set_tex(INFO + "/Content/Weapon (1)/UnlockContainer (3)/Icon", K.icon(w.get("icon")) if not w.is_empty() else null)
		_put(INFO + "/Content/Weapon (1)/Header", str(w.get("localizedName", "")))
		_put(INFO + "/Content/Weapon (1)/Description", str(w.get("localizedDescription", "")))
		_set_tex(INFO + "/Content/Passive (1)/UnlockContainer (3)/Icon", K.icon(p.get("icon")) if not p.is_empty() else null)
		_put(INFO + "/Content/Passive (1)/Header", str(p.get("localizedName", Data.text("MainMenuOther/NONE", "None"))))
		_put(INFO + "/Content/Passive (1)/Description", _passive_text(p) if not p.is_empty() else "")
	else:
		for part in ["Weapon (1)", "Passive (1)"]:
			_set_tex(INFO + "/Content/%s/UnlockContainer (3)/Icon" % part, qmark)
			_put(INFO + "/Content/%s/Header" % part, "???")
			_put(INFO + "/Content/%s/Description" % part, "???")
	_fill_skins(e_char if unlocked else "")


## RequirementsContainer.Set [B]: rij 0 de prestatie (vinkje als klaar; bij een stat "{nu:N0} / {doel:N0}" met balk),
## rij 1 het startwapen als dat gekocht moet worden ("Buy: Weapon - Aura", vinkje als gekocht). Vrij maar niet gekocht:
## geen balk (zoals UnlocksFooter, toestand C) [A].
func _fill_requirements(cd: Dictionary) -> void:
	if _req_box == null:
		return
	for ch in _req_box.get_children():
		ch.queue_free()
	_req_box.visible = not cd.is_empty()
	if cd.is_empty() or _req_tpl.is_empty():
		return
	var y := 0.0
	var req := Progress.requirement_of(cd)
	var a := Progress.achievement_data(req)
	if not a.is_empty():
		var done := Progress.has_achievement(req)
		var st := str(a.get("statName", ""))
		var prog: Array = [Progress.stat(st), float(a.get("targetValue", 0))] if st != "" and not Progress.is_unlocked(cd) else []
		var row := META_WINDOW.build_requirement(_req_box, _req_tpl, _req_check, done, QUICK_QUESTS.description(a), prog, _req_box.size.x)
		row.position.y = y
		y += REQ_PITCH
	var need := Progress.unlockable_requirement(cd)
	if not need.is_empty():
		var txt := "%s: %s - %s" % [Data.text("Main Menu/BUTTON_BUY_PURCHASE", "Buy"), Data.text("Unlockables/WEAPON", "Weapon"),
			str(need.get("localizedName", ""))]
		var row2 := META_WINDOW.build_requirement(_req_box, _req_tpl, _req_check, Progress.is_purchased(need), txt, [], _req_box.size.x)
		row2.position.y = y


## (Niet meer getoond; de rijen hierboven zijn de RequirementsContainer.) De eisen als tekst [B]: de prestatie (groen #0ceb2d als
## klaar, anders oranje #ff6a38) met "{stat:N0} / {doel:N0}", het startwapen ("Buy: Weapon - naam"), en bij een
## vrijgespeeld maar niet gekocht personage de aankoop zelf [A].
func _requirements(cd: Dictionary) -> String:
	var lines: Array[String] = []
	var req := Progress.requirement_of(cd)
	if req != "":
		var a := Data.so("MyAchievement", req)
		var done := Progress.has_achievement(req)
		var line := "<color=#%s>* %s</color>" % ["0ceb2d" if done else "ff6a38", QUICK_QUESTS.description(a)]
		var st := str(a.get("statName", ""))
		if st != "" and not done:
			var target := int(a.get("targetValue", 0))
			line += "\n   %s / %s" % [META.n0(mini(int(Progress.stat(st)), target)), META.n0(target)]
		lines.append(line)
	var need := Progress.unlockable_requirement(cd)
	var buy := Data.text("Main Menu/BUTTON_BUY_PURCHASE", "Buy")
	if not need.is_empty():
		lines.append("<color=#%s>* %s: Weapon - %s</color>" % ["0ceb2d" if Progress.is_purchased(need) else "ff6a38",
			buy, str(need.get("localizedName", ""))])
	if Progress.is_unlocked(cd) and not Progress.is_purchased(cd):
		lines.append("<color=#ff6a38>* %s: <sprite name=silver> %s</color>" % [buy, META.n0(Progress.price_of(cd))])
	return "\n".join(lines)


## Skins van het personage: DataManager.GetSkins(ECharacter), door SkinSelection.SetCharacter op skinType gesorteerd
## (Data.sort_skins sorteert de gedeelde lijst zelf, zoals het origineel; een run leest dezelfde lijst) [B].
## SkinContainer.SetSkin: niet vrijgespeeld = slot (icoon weg); vrij maar niet gekocht = icoon + NeedsPurchase
## "<sprite name=silver> prijs"; anders het icoon [B]; de drie sjablonen uit de dump [M]. Elke skin is een knop
## (SkinContainer is een MyButton) in een raster van 7 per rij. Gekozen = de bewaarde skin als die gekocht is, anders 0
## [B]; de andere dragen "Unselected" (#000000cc) [M]. Leeg (niet vrijgespeeld personage): geen skins
## (SkinSelection.SetNotUnlocked) [B]. Een gebouwde skinrij komt terug (skin_cache, eigen optimalisatie).
func _fill_skins(char_name: String) -> void:
	var keep := _skin_cache_on()
	for c in _skins_box.get_children():
		if keep and c.has_meta("skin_char"):
			(c as Control).visible = false
		else:
			_skins_box.remove_child(c)
			c.queue_free()
	if not keep:
		_skin_sets.clear()
	_skin_btns = []                     # nieuw array: dat van een bewaarde rij blijft heel
	_skins = []
	_skin_char = char_name
	if char_name == "":
		_link_footer()
		return
	Data.sort_skins(char_name)          # SetCharacter sorteert de lijst van DataManager zelf: daarna is index 0 Default [B]
	_skins = Data.skins(char_name)
	var saved := Settings.get_character_skin(char_name)
	_skin_sel = saved if saved > 0 and saved < _skins.size() and Progress.is_purchased(_skins[saved]) \
		and Progress.is_unlocked(_skins[saved]) else 0
	var sig := _skins_signature()
	var kept: Dictionary = _skin_sets.get(char_name, {}) if keep else {}
	var box: Variant = kept.get("box")
	if box is Control and is_instance_valid(box) and int(kept.get("sig", -1)) == sig:
		(box as Control).visible = true
		_skin_btns = kept["btns"]
	else:
		if box is Control and is_instance_valid(box):
			_skins_box.remove_child(box)
			(box as Control).queue_free()
		var row := Control.new()
		row.name = "Skins_%s" % char_name
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.set_meta("skin_char", char_name)
		_skins_box.add_child(row)
		for i in _skins.size():
			_skin_btns.append(_make_skin(_skins[i], i, row))
		if keep:
			_skin_sets[char_name] = {"box": row, "btns": _skin_btns, "sig": sig}
	_link_skins()
	_mark_skin()
	# SetCharacter -> SetCurrentlySelected -> A_ForceSkinDisplay: altijd de gekozen skin op het model [B]. Ook bij hetzelfde
	# personage (show_character bouwt dan geen nieuw model): daar kan nog een niet-gekochte voorbeeldskin op staan.
	# menu_world.show_skin slaat een skin over die er al staat.
	_show_skin()


func _skin_cache_on() -> bool:
	return skin_cache != 0


## Vingerafdruk van de skinrij: per skin naam, icoon, vrij en gekocht (alles wat _make_skin leest; een mod kan de
## skins van een personage vervangen).
func _skins_signature() -> int:
	var parts := []
	for s in _skins:
		parts.append([str(s.get("m_Name", "")), str(s.get("icon", "")), Progress.is_unlocked(s), Progress.is_purchased(s)])
	return hash(parts)


func _make_skin(s: Dictionary, i: int, parent: Control) -> Button:
	var b := K.invisible_button()
	b.name = "Skin%d" % i
	b.position = Vector2((i % SKIN_COLS) * SKIN_PITCH, int(i / SKIN_COLS) * SKIN_PITCH)
	b.size = Vector2(SKIN_SIZE, SKIN_SIZE)
	parent.add_child(b)
	var tpl := _skin_tpl
	if not Progress.is_unlocked(s):
		tpl = _skin_lock_tpl
	elif not Progress.is_purchased(s):
		tpl = _skin_buy_tpl
	var made := UNITY_UI.build_template(tpl, b)
	for k in made:
		(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ic := UNITY_UI.texture_in(made.get("Icon"))
	if ic:
		ic.texture = K.icon(s.get("icon"))
	var pl := UNITY_UI.label_in(made.get("NeedsPurchase/Text (TMP)"))
	if pl:
		UNITY_UI.set_text(pl, "<sprite name=silver> %d" % Progress.price_of(s), 0, 26.0)
	# Unselected (#000000cc): de sjablonen van de niet-gekozen skins hebben hem; de gekozen (eerste) niet [M]
	var uns: Control = made.get("Unselected")
	if uns == null:
		uns = K.rect(UNSELECTED)
		uns.mouse_filter = Control.MOUSE_FILTER_IGNORE
		uns.size = Vector2(SKIN_SIZE, SKIN_SIZE)
		var root := made.get("", b) as Control
		root.add_child(uns)
		var border: Control = made.get("Border")
		if border and border.get_parent() == root:
			root.move_child(uns, border.get_index())
	b.set_meta("unselected", uns)
	# OnSkinHover [B]: de muis erop kiest de skin (MyButton: hover = selectie), net als de knoppen van map_select.gd
	b.mouse_entered.connect(func() -> void:
		if not b.has_focus():
			b.grab_focus())
	b.focus_entered.connect(_on_skin_focus.bind(i))
	b.focus_exited.connect(_hide_tip)       # StopHover -> TooltipHoverExit [B]
	b.mouse_exited.connect(_hide_tip)       # OnPointerExit [B]
	b.gui_input.connect(_on_skin_input.bind(i))
	return b


## Buren (SkinSelection.CreateNavigation [B]): links de vorige skin (de eerste: de tegel), rechts de volgende, omlaag
## CONFIRM (of BUY als die er staat), omhoog niets.
func _link_skins() -> void:
	var tile: Control = _cards.get(_selected)
	var foot := _footer_button()
	var n := _skin_btns.size()
	for i in n:
		var b: Control = _skin_btns[i]
		var left: Control = _skin_btns[i - 1] if i > 0 else tile
		b.focus_neighbor_left = b.get_path_to(left) if left else NodePath(".")
		b.focus_neighbor_right = b.get_path_to(_skin_btns[i + 1]) if i + 1 < n else NodePath(".")
		b.focus_neighbor_bottom = b.get_path_to(foot) if foot else NodePath(".")
		b.focus_neighbor_top = NodePath(".")


## SetConfirmButtonNav / OnSkinHover / OnConfirmCharacter [B]: CONFIRM omhoog = de gekozen skin, links = de tegel,
## omlaag = de hoeden (B_Hat, als het paneel er staat), rechts niets. BUY net zo [A]. B_Hat: omhoog CONFIRM (of BUY),
## links de tegel, verder niets [A].
func _link_footer() -> void:
	var tile: Control = _cards.get(_selected)
	var up: Control = _skin_btns[_skin_sel] if _skin_sel < _skin_btns.size() else null
	var hb: Control = null
	if _hats and bool(_hats.call("panel_visible")):
		hb = _hats.get("b_hat")
	for f in [_confirm, _purchase]:
		var c := f as Control
		if c == null:
			continue
		c.focus_neighbor_top = c.get_path_to(up) if up else NodePath(".")
		c.focus_neighbor_left = c.get_path_to(tile) if tile else NodePath(".")
		c.focus_neighbor_right = NodePath(".")
		c.focus_neighbor_bottom = c.get_path_to(hb) if hb else NodePath(".")
	if hb:
		var foot := _footer_button()
		hb.focus_neighbor_top = hb.get_path_to(foot) if foot else NodePath(".")
		hb.focus_neighbor_left = hb.get_path_to(tile) if tile else NodePath(".")
		hb.focus_neighbor_right = NodePath(".")
		hb.focus_neighbor_bottom = NodePath(".")


func _footer_button() -> Control:
	if _purchase and _purchase.visible:
		return _purchase
	return _confirm


## SetCurrentlySelected: Unselected aan op alle skins behalve de gekozen; CONFIRM omhoog = de gekozen skin.
func _mark_skin() -> void:
	for k in _skin_btns.size():
		var u: Variant = (_skin_btns[k] as Control).get_meta("unselected", null)
		if u is Control:
			(u as Control).visible = k != _skin_sel
	_link_footer()


## OnSkinHover -> SetCurrentlySelected [B]: op slot = niets (StartHover meldt hem niet); anders kiezen en tonen
## (A_ForceSkinDisplay), en als hij gekocht is de voorkeur in het geheugen (characterSkins); bewaren bij verlaten/CONFIRM.
func select_skin(i: int) -> bool:
	if i < 0 or i >= _skins.size() or not Progress.is_unlocked(_skins[i]):
		return false
	var changed := i != _skin_sel
	_skin_sel = i
	if Progress.is_purchased(_skins[i]) and _skin_char != "":
		if Settings.get_character_skin(_skin_char) != i:
			Settings.set_character_skin(_skin_char, i, false)
			_skin_dirty = true
	_mark_skin()
	if changed:
		_show_skin()
	return true


## A_ForceSkinDisplay: de skin op het menumodel, alleen als dat model dit personage is (een dicht personage wordt niet
## getoond: Run.character blijft het laatste kiesbare).
func _show_skin() -> void:
	if Run.character == _selected:
		skin_changed.emit(_skin_sel)


## EIGEN TOEVOEGING (megakip 19-10): LB/LT en RB/RT naar de vorige/volgende skin, rondgaand, skins op slot overgeslagen.
## Staat de selectie in de skins, dan gaat die mee; anders blijft hij staan (A op de tegel gaat dan meteen verder).
func cycle_skin(dir: int) -> void:
	var n := _skins.size()
	if n < 2:
		return
	var i := _skin_sel
	for k in n - 1:
		i = posmod(i + dir, n)
		if Progress.is_unlocked(_skins[i]):
			break
	if i == _skin_sel or not Progress.is_unlocked(_skins[i]):
		return
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if f != null and _skin_btns.has(f):
		(_skin_btns[i] as Control).grab_focus()
	else:
		SFX.ui_select()
		select_skin(i)


func _on_skin_focus(i: int) -> void:
	SFX.ui_select()                     # MyButton.OnSelect [B]
	_place_arrow_full(_skin_btns[i])
	_show_tip(i)                        # StartHover -> TooltipHoverEnter [B]
	select_skin(i)


## SkinContainer.OnClick [B] (A of klik): vrij maar niet gekocht = koopvraag (genoeg zilver) of CANT_AFFORD; anders
## niets dan de klik-klank.
func _on_skin_input(ev: InputEvent, i: int) -> void:
	var click: bool = ev is InputEventMouseButton and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT \
		and not (ev as InputEventMouseButton).pressed
	if not click and not (ev.is_action_pressed("ui_accept") and not ev.is_echo()):
		return
	SFX.play_lin("Enter5", 0.75, 1.0, 0.02, 0.06)
	var s: Dictionary = _skins[i]
	if Progress.is_unlocked(s) and not Progress.is_purchased(s):
		var price := Progress.price_of(s)
		if Progress.silver() >= price:
			_open_prompt(i)
		elif _popup:
			_popup.call("show_text", Data.text("PopupText/CANT_AFFORD", "Can't afford"), _skin_btns[i], Color(1, 0, 0, 1), 1.0)
	if not click:
		accept_event()


# ---------------------------------------------------------------- hoed (hat_selection.gd)

## A_HatHover -> CharacterDisplay.OnHatHover [B]: de hoed op het menumodel, als dat model dit personage is.
func _on_hat_hover(hat_name: String) -> void:
	if Run.character == _selected:
		hat_shown.emit(hat_name)


## A_HatChanged [B]: de voorkeur staat in het geheugen (Settings.set_character_hat); bewaren bij verlaten of CONFIRM.
func _on_hat_changed(hat_name: String) -> void:
	_skin_dirty = true
	if Run.character == _selected:
		hat_shown.emit(hat_name)


# ---------------------------------------------------------------- tooltip (ToolTip, Tooltip (1) in MouseUI)

func _build_tip() -> void:
	_tip = Control.new()
	_tip.name = "Tooltip"
	_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip.visible = false
	add_child(_tip)
	_tip_bg = K.rect(Color(0, 0, 0, 1))          # Image RawImage: zwart [B]
	_tip_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip.add_child(_tip_bg)
	_tip_lab = Label.new()
	_tip_lab.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var td: Dictionary = {}
	for cv in _dump.get("canvases", []):
		if cv.get("name") == "Canvas":
			for n in cv.get("nodes", []):
				if n.path == TIP_PATH:
					td = n.get("text", {})
	if td.is_empty():
		td = {"font": "alagard SDF", "size": 22, "color": [1, 1, 1, 0.749], "align": 513}
	UNITY_UI.apply_text_style(_tip_lab, td, float(td.get("size", 22)))
	_tip.add_child(_tip_lab)


## TooltipHoverEnter [B]: tekst (op slot de eis, anders de naam), dan het vlak boven het midden van de skin.
func _show_tip(i: int) -> void:
	if _tip == null or i < 0 or i >= _skins.size() or i >= _skin_btns.size():
		return
	var s: Dictionary = _skins[i]
	var txt := str(s.get("localizedName", s.get("m_Name", "")))
	if not Progress.is_unlocked(s):
		txt = QUICK_QUESTS.description(Progress.achievement_data(Progress.requirement_of(s)))
	_tip_lab.text = txt
	var f := _tip_lab.get_theme_font("font")
	var fs := _tip_lab.get_theme_font_size("font_size")
	var tsz := Vector2(_tip_lab.get_minimum_size())
	if f:
		tsz = f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		if tsz.x > TIP_MAX_W:
			tsz = f.get_multiline_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, TIP_MAX_W, fs)
	tsz.x = minf(tsz.x, TIP_MAX_W)
	_tip_lab.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if tsz.x >= TIP_MAX_W - 0.5 else TextServer.AUTOWRAP_OFF
	_tip_lab.position = TIP_PAD.position
	_tip_lab.size = tsz
	var box := tsz + TIP_PAD.position + TIP_PAD.size
	_tip_bg.size = box
	_tip.size = box
	var b := _skin_btns[i] as Control
	var inv := get_global_transform().affine_inverse()
	var r := b.get_global_rect()
	var top := inv * (r.position + Vector2(r.size.x * 0.5, 0.0))
	_tip.pivot_offset = Vector2(box.x * 0.5, box.y)
	_tip.position = top - Vector2(box.x * 0.5, box.y + TIP_UP)
	_tip_on = true


## TooltipHoverExit [B]; now = meteen weg (scherm dicht).
func _hide_tip(now := false) -> void:
	_tip_on = false
	if now and _tip:
		_tip_x = 0.0
		_tip.visible = false


## ToolTip.Update [B]: x naar 1 (of 0) met speed x dt, CanvasGroup.alpha = x, schaal = InOutQuad(x).
func _tip_update(delta: float) -> void:
	if _tip == null or (not _tip_on and _tip_x <= 0.0):
		return
	_tip_x = clampf(_tip_x + (delta if _tip_on else -delta) * TIP_SPEED, 0.0, 1.0)
	var e := 2.0 * _tip_x * _tip_x if _tip_x < 0.5 else 1.0 - pow(-2.0 * _tip_x + 2.0, 2.0) * 0.5
	_tip.visible = _tip_x > 0.0
	_tip.modulate.a = _tip_x
	_tip.scale = Vector2.ONE * e


func tip_text() -> String:
	return _tip_lab.text if _tip_lab and _tip_on else ""


## Skin-voorkeur naar config.json (SkinSelection schrijft in het geheugen; het origineel bewaart de config later).
func _flush_skin_pref() -> void:
	if _skin_dirty and is_instance_valid(Settings):
		_skin_dirty = false
		Settings.save_config()


# ---------------------------------------------------------------- koopvraag (DynamicWindows.NewWindowPrompt)

## Kop "Skin", tekst "Purchase skin for <sprite name=silver> {0}?" [B]; Ja/Nee zoals de vraag van het pauzemenu
## (DynamicWindowPrompt is niet gedumpt: plek en kleuren [O]).
func _build_prompt() -> void:
	_prompt = Control.new()
	_prompt.name = "SkinPrompt"
	_prompt.mouse_filter = Control.MOUSE_FILTER_STOP
	_prompt.size = Vector2(1920, 1080)
	_prompt.visible = false
	add_child(_prompt)
	var dim := K.rect(Color(0, 0, 0, 0.6))
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.size = Vector2(1920, 1080)
	_prompt.add_child(dim)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	box.position = Vector2(660, 440)
	box.size = Vector2(600, 200)
	_prompt.add_child(box)
	_prompt_head = K.label("Skin", 30, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 5)
	box.add_child(_prompt_head)
	_prompt_text = Control.new()
	_prompt_text.custom_minimum_size = Vector2(600, 40)
	_prompt_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_prompt_text)
	var yn := HBoxContainer.new()
	yn.alignment = BoxContainer.ALIGNMENT_CENTER
	yn.add_theme_constant_override("separation", 50)
	box.add_child(yn)
	_prompt_yes = K.button(Data.text("Main Menu/MENU_BUTTON_YES", "Yes").to_upper(), Color("3d9be2"), 24, Vector2(180, 56))
	_prompt_yes.pressed.connect(_on_prompt_yes)
	_prompt_yes.focus_entered.connect(func() -> void: _place_arrow_full(_prompt_yes))
	yn.add_child(_prompt_yes)
	_prompt_no = K.button(Data.text("Main Menu/MENU_BUTTON_NO", "No").to_upper(), Color("e24b3d"), 24, Vector2(180, 56))
	_prompt_no.pressed.connect(func() -> void: _close_prompt(true))
	_prompt_no.focus_entered.connect(func() -> void: _place_arrow_full(_prompt_no))
	yn.add_child(_prompt_no)
	# vaste buren: alleen Ja <-> Nee
	_prompt_yes.focus_neighbor_right = _prompt_yes.get_path_to(_prompt_no)
	_prompt_no.focus_neighbor_left = _prompt_no.get_path_to(_prompt_yes)
	for b in [_prompt_yes, _prompt_no]:
		for side in [SIDE_TOP, SIDE_BOTTOM]:
			(b as Control).set_focus_neighbor(side, NodePath("."))
	_prompt_yes.focus_neighbor_left = NodePath(".")
	_prompt_no.focus_neighbor_right = NodePath(".")


func prompt_open() -> bool:
	return _prompt != null and _prompt.visible


func _open_prompt(i: int) -> void:
	_prompt_skin = i
	for c in _prompt_text.get_children():
		_prompt_text.remove_child(c)
		c.queue_free()
	var t: Dictionary = (_node(SKINS + "/SkinContainer(Clone)/NeedsPurchase/Text (TMP)").get("text", {}) as Dictionary).duplicate()
	t["t"] = "Purchase skin for <sprite name=silver> %d?" % Progress.price_of(_skins[i])
	t["size"] = 26.0
	t["align"] = 514
	_prompt_text.add_child(UNITY_UI._text(t, Vector2(600, 40)))
	_prompt.visible = true
	_prompt_yes.grab_focus()


## Nee of B: de vraag dicht, de selectie terug op de skin.
func _close_prompt(back_to_skin: bool) -> void:
	if not prompt_open():
		return
	_prompt.visible = false
	if back_to_skin:
		SFX.ui_click()
		if _prompt_skin >= 0 and _prompt_skin < _skin_btns.size():
			(_skin_btns[_prompt_skin] as Control).grab_focus()
	_prompt_skin = -1


## SkinContainer.<OnClick>b__18_0 [B]: PurchaseUnlockable, de koop-laag weg, A_Purchased, en de skin opnieuw kiezen
## (A_Hover: nu gekocht, dus ook de voorkeur).
func _on_prompt_yes() -> void:
	var i := _prompt_skin
	_prompt.visible = false
	_prompt_skin = -1
	if i < 0 or i >= _skins.size():
		return
	SFX.ui_click()
	Progress.purchase_unlockable(_skins[i])
	META.set_cash(_cash)
	_fill_skins(_skin_char)
	if i < _skin_btns.size():
		(_skin_btns[i] as Control).grab_focus()


# ---------------------------------------------------------------- selectiepijl

## De pijl om een knop buiten het raster (skins, CONFIRM, BUY, B_Back, de vraag): het masker is het hele scherm.
func _place_arrow_full(c: Control) -> void:
	if _arrow:
		META_WINDOW.place_arrow_in(self, _arrow, _arrow_mask, c)


## De pijl om een tegel: het masker is het schuifvlak (SelectionArrowNEW/Mask) [M].
func _place_arrow_card(c: Control) -> void:
	if _arrow == null or c == null or not is_instance_valid(c) or not c.has_focus():
		return
	var g := get_global_transform()
	var clip := Rect2(g * SCROLL_RECT.position, g.basis_xform(SCROLL_RECT.size))
	META_WINDOW.place_arrow_in(self, _arrow, _arrow_mask, c, clip)


func _refresh_arrow() -> void:
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if f == null or not is_ancestor_of(f):
		return
	if _grid and _grid.is_ancestor_of(f):
		_place_arrow_card(f)
	else:
		_place_arrow_full(f)


## Beschrijving van een passief: de passive-klasse van de voortgang vult {value1}/{stat1} in (PassiveBase.description());
## ontbreekt die, dan worden de gaten weggelaten. [O]
func _passive_text(p: Dictionary) -> String:
	var path := "res://scripts/progression/passives/passives.gd"
	if ResourceLoader.exists(path):
		var pm: GDScript = load(path) as GDScript
		if pm and pm.has_method("create"):
			var inst: Object = pm.call("create", str(p.get("ePassive", "")), p)
			if inst and inst.has_method("description"):
				var d := str(inst.call("description"))
				if d != "" and not d.contains("{"):
					return d
	var s: String = str(p.get("localizedDescription", ""))
	var rx := RegEx.new()
	rx.compile("\\{[^}]*\\}")
	return rx.sub(s, "...", true)
