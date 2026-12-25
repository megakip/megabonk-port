extends Control
## Kistvenster (ChestWindowUi + ChestOpening, C/ChestWindowUi.c en C/ChestOpening.c) [B], opgebouwd uit de UI-dumps van het
## origineel (MbMeter, scenario beeld_kist): spel_kist_dicht (OPEN), spel_kist_open (BANISH + TAKE), spel_kist_nul
## (BANISH zonder banishes, DisabledOverlay). De kist zelf is 3D (chest_opening_3d.gd, RenderTexture in Content/RawImage).
##
## Verloop [B] (tijden ook gemeten [M], beeld_kist events "chest"):
##  Open(): ChestOpening.SetChest (Intro), teksten alfa 0, alle knoppen uit, na 0,35 s de knop OPEN (Invoke);
##          ChestFind (1,0, PlaySfxOnEnable); A_Open: muziek x 0,2 (MusicController, t = dt x 3); ScaleOnAwake 0,5 s
##          (schaal = lerp(schaal, 1, InOutCirc(t)) elk beeld: na 10 beelden 0,386 [M]). ChestShake (0,747) alleen bij de
##          eerste kist van een stage (RandomSfx playOnAwake, geen animatie-events) [M].
##  OPEN:   ChestOpening.OpenChest: Animator "Open", box_open (0,45); +0,4 s RayCommon aan (Hit1 0,8), OpenedBounce, fov 35;
##          elke 0,32 s (timeBetweenTiers) de volgende tier tot de zeldzaamheid van het item: RayRare (Hit2), RayEpic (Hit3),
##          RayLegendary (Hit4); Corrupted meteen RayCorrupted (Hit4). Dan de opbouw ChestBuildup1..4_New (0,6),
##          spinning/opened aan, Particles_UI aan (de grote stralen + LevelupAmbience 0,35 in een lus).
##          Een beeld later: munten (ParticlesCoins), overslaan mag als de stat chestsOpened > 10 is (E of linkermuisknop);
##          wachten 1,5 s (Common) / 2,26 s (Rare) / 3,005 s (Epic, Legendary, Corrupted). Overslaan: de opbouw stopt en
##          Skip1..4 (0,6) klinkt (Corrupted: de opbouw Legendary opnieuw).
##          FinalEffect, itemShine in de kleur, het echte icoon; 0,1 s later: icoon schaal 1,75, alle stralen uit,
##          OpenedBounce, emissie van de stralen uit, fov 10, A_ChestFinished -> OpeningFinished.
##  OpeningFinished: TAKE en BANISH aan (LEAVE niet: b_leave gaat alleen uit, nergens aan), BANISH.SetAmount(banishes, prijs),
##          TAKE geselecteerd; AnimateText: zeldzaamheid en naam faden in 0,35 s (schaal 1,25 -> 1, InCirc), 0,25 s later
##          de beschrijving. Er klinkt geen FinalReward (die AudioSource staat uit in de scène).
##  TAKE:   AddItem + RewardFinished. BANISH: banishes > 0 en goud >= prijs: betalen, item uit de pool (RunUnlockables.
##          BanishItem), banishes - 1, RewardFinished, EffectManager.BanishItem (icoon + "BANISH" bij de speler, ChestDiscard
##          0,3); anders de popup "No banishes left" (bij te weinig goud eerst "Can't afford", MyButtonOffersUtility).
##  Sluiten: A_Close -> muziek x 1,0.

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const K := preload("res://scripts/ui/ui_kit.gd")
const D := preload("res://scripts/ui/ui_data.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const MUSIC := preload("res://scripts/audio/music_player.gd")
const INV_OVERLAY := preload("res://scripts/ui/inventory_overlay.gd")
const RAYS := preload("res://scripts/ui/screen_rays.gd")
const UI_TEXT_POPUP := preload("res://scripts/ui/ui_text_popup.gd")
const BANISH_UP := 2.5                 # BanishItemWui: speler + omhoog x 1,5 [B]; hier zo dat het icoon even hoog boven de kruin staat [M]
const BANISH_ICON := 2.15              # breedte van het icoon (m) [M] kist_b060
const BANISH_TEXT_PX := 0.0227         # pixel_size van "BANISH" (font 64) [M] kist_b060
const OPENING := preload("res://scripts/ui/chest_opening_3d.gd")

const DUMP_OPEN := "spel_kist_open"
const DUMP_SHUT := "spel_kist_dicht"
const DUMP_ZERO := "spel_kist_nul"
const W := "GameUI/EncounterWindows/ChestOpeningWindow"
const OFFERS := W + "/W_Offers"
const CONTENT := OFFERS + "/WindowLayers/Content"
const BUTTONS := OFFERS + "/Header/Footer/Buttons"

const SHOW_OPEN_AFTER := 0.35          # Invoke("ShowOpenButton", 0.35) [B]
const FIRST_TIER := 0.4                # AnimateEffects: WaitForSeconds(0.4) [B]
const TIER_STEP := 0.32                # timeBetweenTiers [B]
const FINAL_DELAY := 0.1               # WaitForSeconds(0.1) [B]
const OPEN_SELECT_SFX := 0.52          # UiSelect "Select" als OPEN geselecteerd wordt: 0,52 s na het openen [M] scenario geluid (log_audio)
const EPS := 1e-5                      # 24 x (1/60) = 0,39999.. < 0,4: zonder marge één beeld te laat (WaitForSeconds in Unity: wel op beeld 24) [M] beeld_kist o046
const TIER_ORDER := ["Common", "Rare", "Epic", "Legendary", "Corrupted"]
const WAIT := {"Common": 1.5, "Rare": 2.26, "Epic": 3.005, "Legendary": 3.005, "Corrupted": 3.005}   # [B]
const ICON_SPEED := {"Common": 2.0, "Rare": 1.4}                                                  # [B] Update, anders 1,0
const BUILDUP := {"Common": "ChestBuildup1_New", "Rare": "ChestBuildup2_New", "Epic": "ChestBuildup3_New",
	"Legendary": "ChestBuildup4_New", "Corrupted": "ChestBuildup4_New"}
const SKIP := {"Common": "Skip1", "Rare": "Skip2", "Epic": "Skip3", "Legendary": "Skip4", "Corrupted": "ChestBuildup4_New"}
const TIER_FX := ["Common", "Rare", "Epic", "Legendary"]
const HIT := {"Common": "Hit1 @340", "Rare": "Hit2 @357", "Epic": "Hit3 @378", "Legendary": "Hit4 @354", "Corrupted": "Hit4 @354"}   # PlaySfxOnEnable (0,8) [B] AudioSource van RayX (sharedassets2)
const CHEST_TYPE := {"ChestNormal": "Normal", "ChestFree": "Free", "ChestEvil": "Corrupt", "ChestFreeCrypt": "FreeCrypt",
	"ChestGhost": "Ghost"}                                                                       # ChestUtility.EncounterToChestType
const TEXT_FADE := 0.35
const TEXT_GAP := 0.25
const ARROW_PAD := 16.67               # SelectionArrowNEW rond de knop [M] (kist_dicht: 887,6 rond 904,3)
const TMP_MARGIN := {"T_Desc": [0.0, 55.855, 0.0, 0.0], "T_Rarity": [0.0, 35.578, 0.0, 29.637]}   # m_margin [B] data/_components
const RARITY_SPACING := 4.2            # T_Rarity m_characterSpacing (em/100) [B]

var kind := ""
var payload: Dictionary = {}

var _enc_override: Object = null
var _root: Control                     # ChestOpeningWindow (schaalt met ScaleOnAwake om het midden)
var _overlay: Control
var _opening: SubViewport
var _rays: Control
var _coins: Array[CPUParticles2D] = []
var _t_name: Control
var _t_rarity: Control
var _t_desc: Control
var _btn_open: Button
var _btn_take: Button
var _btn_banish: Button
var _open_box: Control
var _take_box: Control
var _banish_box: Control
var _banish_dis: Control
var _banish_amount: Control
var _banish_price: Control
var _arrow: Control
var _popup: Control                   # AlwaysUi.UiTextPopup (ui_text_popup.gd)
var _buildup: AudioStreamPlayer
var _ambience: AudioStreamPlayer
var _amount_tpl: Dictionary = {}

# toestand van de opening (ChestOpening)
var _phase := ""                       # intro, effects, spin, final, done
var _t := 0.0                          # tijd in de fase
var _scale_t := 1.0                    # ScaleOnAwake.t
var _shown_open := false
var _tier := -1
var _next_tier := 0.0
var _spin_first := false
var _spin_timer := 0.0
var _spin_wait := 1.5
var _spin_done := false
var _can_skip := false
var _skip_flag := false
var _open_select_played := false
var _rolling: Array = []
var _roll_index := 0
var _next_icon := 0.0
var _clock := 0.0
var _text_t := -1.0
var _shake_played := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()


func set_encounters(o: Object) -> void:
	_enc_override = o


func _enc() -> Object:
	return _enc_override if _enc_override else D.encounters()


# ---------------------------------------------------------------- opbouw uit de dumps

func _build() -> void:
	var dump := UNITY_UI.load_dump(DUMP_OPEN)
	_root = Control.new()
	_root.name = "ChestOpeningWindow"
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.size = Vector2(1920, 1080)
	_root.pivot_offset = Vector2(960, 540)
	add_child(_root)
	var made := UNITY_UI.build(dump, "GameUI", _root, func(path: String) -> bool:
		if not (path == "GameUI" or path == "GameUI/EncounterWindows" or path == W or path == OFFERS or path.begins_with(OFFERS + "/")):
			return true
		return path.begins_with(BUTTONS + "/"))
	for k in made:
		(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	# de RenderTexture van de kist-camera
	var raw: Control = made.get(CONTENT + "/RawImage")
	_opening = OPENING.new()
	var tr := TextureRect.new()
	tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tr.add_child(_opening)
	tr.texture = _opening.get_texture()
	if raw:
		raw.add_child(tr)
		raw.move_child(tr, 0)
	# de drie teksten (met de TMP-marges van het origineel)
	_t_rarity = _text_node(dump, made, CONTENT + "/T_Rarity", "T_Rarity")
	_t_name = _text_node(dump, made, CONTENT + "/T_Title", "T_Title")
	_t_desc = _text_node(dump, made, CONTENT + "/T_Desc", "T_Desc")
	# de knoppen in de voet, elk uit de dump waarin hij te zien is
	var bar: Control = made.get(BUTTONS)
	var shut := UNITY_UI.load_dump(DUMP_SHUT)
	var zero := UNITY_UI.load_dump(DUMP_ZERO)
	var bar_pos := _node_pos(dump, BUTTONS)
	_open_box = _button_from(shut, "B_Open", bar, bar_pos)
	_take_box = _button_from(dump, "B_Take", bar, bar_pos)
	_banish_box = _button_from(zero, "B_Banish", bar, bar_pos)
	_banish_dis = _banish_box.find_child("DisabledOverlay", true, false) as Control
	_banish_amount = UNITY_UI.label_in(_banish_box.find_child("T_Amount", true, false))
	_banish_price = _banish_box.find_child("T_Price (2)", true, false) as Control
	for n in UNITY_UI.template(dump, "GameUI", BUTTONS + "/B_Banish/T_Price (2)"):
		if n.has("text"):
			_amount_tpl = n.get("text", {})
	_btn_open = _hit_button(_open_box, _on_open)
	_btn_take = _hit_button(_take_box, _on_take)
	_btn_banish = _hit_button(_banish_box, _on_banish)
	# selectiehoeken (canvas "Canvas")
	_arrow = UNITY_UI.make_node(shut, "Canvas", "SelectionArrowNEW/Mask/Arrow")
	if _arrow:
		_arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_arrow.visible = false
		_root.add_child(_arrow)
	# munten (ParticlesCoins, 2 x CoinCopperFountain: leven 3 s, lus 2 s) en de grote stralen (backgroundGlow) [B]/[A]
	for tex_name in ["Gold", "Silver"]:
		var p := CPUParticles2D.new()
		p.position = Vector2(960, 540)
		p.amount = 7
		p.lifetime = 3.0
		p.texture = K.tex(tex_name)
		p.direction = Vector2.UP
		p.spread = 70.0
		p.initial_velocity_min = 350.0
		p.initial_velocity_max = 700.0
		p.gravity = Vector2(0, 420)
		p.scale_amount_min = 1.0
		p.scale_amount_max = 1.4
		p.angular_velocity_min = -90.0
		p.angular_velocity_max = 90.0
		p.emitting = false
		p.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_root.add_child(p)
		_coins.append(p)
	_rays = RAYS.new()
	_root.add_child(_rays)
	# Particles_UI staat in ChestOpeningWindow vóór W_Offers: de stralen liggen ACHTER het venster en zijn alleen erbuiten
	# te zien (eerst onder het venster, dan rondom) [B] _hierarchy/level2/GameUI; [M] megakips video 17-10 (t = 20,4-21,4 s).
	# De meetfoto's van het origineel tonen ze ervoor: MbMeter zet de Overlay-canvassen voor een foto om naar een camera.
	_root.move_child(_rays, 0)
	# backgroundGlow = Particles_UI/Levelup/Particles/TreasureCircleRays uit de effect-export; UIParticle Levelup m_Scale3D
	# 2000 [B] data/_components/UIParticle (Levelup @14996, één systeem); 25 deeltjes per seconde deeltjestijd (psdump:
	# leeftijden 0,04 uit elkaar) [M] kist_ps
	_rays.use_unity("GameUI/EncounterWindows/ChestOpeningWindow/Particles_UI/Levelup/Particles/TreasureCircleRays", 2000.0, 25.0)
	# de inventaris links en de stats rechts (EncounterWindows/InventoryOverlay staat ook bij de kist) [M]
	_overlay = INV_OVERLAY.new()
	add_child(_overlay)
	# InventoryOverlay staat in EncounterWindows na ChestOpeningWindow: de panelen liggen over de stralen [B] [M] video
	move_child(_overlay, _root.get_index() + 1)
	# popup (AlwaysUi.UiTextPopup) bij de knop [A]
	_popup = UI_TEXT_POPUP.new()
	add_child(_popup)
	_buildup = AudioStreamPlayer.new()
	add_child(_buildup)
	_ambience = AudioStreamPlayer.new()
	add_child(_ambience)


func _node_pos(dump: Dictionary, path: String) -> Vector2:
	for cv in dump.get("canvases", []):
		for n in cv.get("nodes", []):
			if n.path == path:
				return Vector2(float(n.x), float(n.y))
	return Vector2.ZERO


func _button_from(dump: Dictionary, button: String, bar: Control, bar_pos: Vector2) -> Control:
	var nodes := UNITY_UI.template(dump, "GameUI", BUTTONS + "/" + button)
	var holder := Control.new()
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.position = _node_pos(dump, BUTTONS + "/" + button) - bar_pos
	bar.add_child(holder)
	var made := UNITY_UI.build_template(nodes, holder)
	var box: Control = made.get("", holder)
	holder.size = box.size
	for k in made:
		(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.visible = false
	return holder


func _hit_button(box: Control, cb: Callable) -> Button:
	var b := K.invisible_button()
	b.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.add_child(b)
	K.wire_button(b, 1.0, true)
	b.mouse_entered.connect(b.grab_focus)
	b.focus_entered.connect(_select.bind(box))
	b.pressed.connect(cb)
	return b


func _select(box: Control) -> void:
	if _arrow == null or not box.visible:
		return
	_arrow.visible = true
	_arrow.position = _root.get_global_transform().affine_inverse() * box.get_global_transform().origin - Vector2(ARROW_PAD, ARROW_PAD)
	_arrow.size = box.size + Vector2(ARROW_PAD, ARROW_PAD) * 2.0


## Een tekst uit de dump opnieuw maken (altijd met BBCode, want beschrijvingen hebben TMP-tags) met de TMP-marges.
func _text_node(dump: Dictionary, made: Dictionary, path: String, key: String) -> Control:
	var holder: Control = made.get(path)
	if holder == null:
		return null
	for c in holder.get_children():
		holder.remove_child(c)
		c.queue_free()
	var td: Dictionary = {}
	for n in UNITY_UI.template(dump, "GameUI", path):
		if str(n.get("path", "")) == "":
			td = n.get("text", {})
	var rl := RichTextLabel.new()
	rl.bbcode_enabled = true
	rl.scroll_active = false
	rl.fit_content = false
	rl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rl.clip_contents = false
	rl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var m: Array = TMP_MARGIN.get(key, [0.0, 0.0, 0.0, 0.0])
	rl.offset_left = m[0]
	rl.offset_top = m[1]
	rl.offset_right = -m[2]
	rl.offset_bottom = -m[3]
	UNITY_UI.apply_text_style(rl, td, float(td.get("size", 26)))
	if key == "T_Rarity":
		var fv := FontVariation.new()
		fv.base_font = UNITY_UI.font(str(td.get("font", "")))
		fv.spacing_glyph = int(round(RARITY_SPACING / 100.0 * float(td.get("size", 42.69))))
		rl.add_theme_font_override("normal_font", fv)
		rl.add_theme_font_override("bold_font", fv)
	rl.set_meta("td", td)
	holder.add_child(rl)
	holder.pivot_offset = holder.size * 0.5
	return holder


func _set_text(holder: Control, txt: String, col: Variant = null) -> void:
	if holder == null:
		return
	var rl := UNITY_UI.label_in(holder)
	if rl == null:
		return
	var td: Dictionary = rl.get_meta("td", {})
	if col is Color:
		rl.add_theme_color_override("default_color", col)
	UNITY_UI.set_text(rl, txt, int(td.get("style", 0)), float(td.get("size", 26)))


func _call(method: String, arg: Variant = null) -> void:
	var e := _enc()
	if e == null:
		return
	if arg == null:
		e.call(method)
	else:
		e.call(method, arg)


# ---------------------------------------------------------------- openen en sluiten

func _item() -> Dictionary:
	return payload.get("item", {})


func _rarity() -> String:
	var r := str(_item().get("rarity", "Common"))
	return r if r in TIER_ORDER else "Common"


func open(p_kind: String, p_payload: Dictionary) -> void:
	kind = p_kind
	payload = p_payload
	visible = true
	_opening.call("set_drawing", true)               # F2: de kist-viewport tekent alleen zolang het venster open is
	_phase = "intro"
	_t = 0.0
	_clock = 0.0
	_scale_t = 0.0
	_root.scale = Vector2.ZERO
	_scale_overlay(0.0)
	_shown_open = false
	_skip_flag = false
	_open_select_played = false
	_can_skip = false
	_text_t = -1.0
	for b in [_open_box, _take_box, _banish_box]:
		(b as Control).visible = false
	if _arrow:
		_arrow.visible = false
	for t in [_t_name, _t_rarity, _t_desc]:
		if t:
			t.modulate.a = 0.0
			t.scale = Vector2.ONE
	_rays.emitting = false
	_rays.clear()
	_rays.visible = false
	for c in _coins:
		c.emitting = false
		c.visible = false
	_buildup.stop()
	_ambience.stop()
	_opening.icon_speed = float(ICON_SPEED.get(_rarity(), 1.0))
	_opening.call("set_chest", str(CHEST_TYPE.get(kind, "Normal")))
	if _overlay and _overlay.has_method("refresh"):
		_overlay.refresh()
	SFX.play_lin("ChestFind", 1.0)
	if not _shake_played:
		# Sfxs/Shake: RandomSfx met playOnAwake (ChestShake 0,747, toonhoogte 0,9-1,1, volume +-0,1): klinkt alleen de eerste
		# keer dat ChestOpening aangaat in een scène (Awake); er zijn geen animatie-events [M] beeld_kist (shake=1 alleen bij kist 1)
		_shake_played = true
		SFX.play_lin("ChestShake", 0.747 + randf_range(-0.1, 0.1), 1.0, 0.1)
	var mp := MUSIC.instance()
	if mp:
		mp.call("set_volume_mult", 0.2)               # MusicController.OnChestOpening [B]


func close() -> void:
	if not visible:
		return
	visible = false
	_opening.call("set_drawing", false)              # F2
	_phase = ""
	_buildup.stop()
	_ambience.stop()
	_rays.emitting = false
	for c in _coins:
		c.emitting = false
	var mp := MUSIC.instance()
	if mp:
		mp.call("set_volume_mult", 1.0)               # OnChestClosed [B]


func _play(p: AudioStreamPlayer, clip: String, vol: float, loop := false) -> void:
	var st: AudioStream = SFX.stream(SFX.clip_path(clip))
	if st == null:
		return
	if loop and "loop" in st:
		st = st.duplicate()
		st.set("loop", true)
	p.stream = st
	p.volume_db = linear_to_db(vol) + SFX.SFX_DB
	p.play()
	SFX.log_play(SFX.clip_path(clip), linear_to_db(vol), 1.0)


# ---------------------------------------------------------------- knoppen

func _on_open() -> void:
	if _phase != "intro":
		return
	_shown_open = true
	_open_box.visible = false
	if _arrow:
		_arrow.visible = false
	var rarity := _rarity()
	_rolling = _roll_pool(rarity)
	_roll_index = 0
	_next_icon = 0.0
	_opening.call("play_state", "Open")
	SFX.play_lin("box_open", 0.45)
	_phase = "effects"
	_t = 0.0
	_tier = -1
	_next_tier = FIRST_TIER


func _on_take() -> void:
	if _phase != "done":
		return
	# ChestTake (0,3) klinkt via EffectManager.OnItemAdded -> ChestItem (scripts/player/item_pickup_fx.gd) [B]
	_call("choose", 0)


func _on_banish() -> void:
	if _phase != "done":
		return
	var n := int(payload.get("banishes", 0))
	var price := int(payload.get("banish_price", 0))
	var gold := D.gold()
	if n >= 1 and float(price) > gold:
		_show_popup(Data.text("PopupText/CANT_AFFORD", "Can't afford"), _banish_box, Color(1, 0.4, 0.4))
		return
	if n > 0 and float(price) <= gold:
		_banish_fx()
		_call("banish", 0)
		return
	_show_popup(Data.text("PopupText/NO_BANISHES", "No banishes left"), _banish_box, Color.WHITE)


## AlwaysUi.UiTextPopup.SetText bij de knop: zwart vlak met de tekst, groeit, stijgt en vervaagt, met Error2 [B]
## (ui_text_popup.gd). [M] beeld_kist kist_c_banish: "No banishes left" wit in een zwart vlak op de knop.
func _show_popup(text: String, at: Control, col: Color) -> void:
	_popup.call("show_text", text, at, col)


## EffectManager.BanishItem: BanishItemWui op speler + 1,5 omhoog: het icoon met "BANISH" (rood (1; 0,146; 0,146)),
## ChestDiscard (0,3), vervagen na 0,5 s, weg na 3 s [B] (prefab BanishItemWui). Maten [M] beeld_kist kist_b060, als
## deel van de hoogte van de speler op de foto: icoon 0,43 x (95 van 220 px), "BANISH" rechts ernaast 0,95 x breed,
## verticaal midden op het icoon, en het midden van het icoon 0,2 x boven de kruin. top_level: de schaal van de ouder
## telt niet mee.
func _banish_fx() -> void:
	var p: Node = D.player()
	if not (p is Node3D) or not (p as Node3D).is_inside_tree():
		return
	var root := Node3D.new()
	root.process_mode = Node.PROCESS_MODE_ALWAYS
	root.top_level = true
	(p as Node3D).get_parent().add_child(root)
	root.global_transform = Transform3D(Basis(), (p as Node3D).global_position + Vector3.UP * BANISH_UP)
	var spr := Sprite3D.new()
	spr.texture = K.icon(_item().get("icon", ""))
	spr.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	spr.pixel_size = BANISH_ICON / float(maxi(spr.texture.get_width(), 1)) if spr.texture else 0.01
	spr.shaded = false
	spr.no_depth_test = true
	spr.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	root.add_child(spr)
	var lab := Label3D.new()
	lab.text = "BANISH"
	lab.modulate = Color(1, 0.146, 0.146)
	lab.font = UNITY_UI.font("alagard SDF")
	lab.font_size = 64
	lab.pixel_size = BANISH_TEXT_PX
	lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	lab.offset = Vector2((BANISH_ICON * 0.5 + BANISH_ICON * 0.1) / BANISH_TEXT_PX, 0.0)   # rechts naast het icoon
	lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lab.no_depth_test = true
	lab.outline_size = 10
	lab.outline_modulate = Color(0.2, 0, 0)
	root.add_child(lab)
	SFX.play_lin("ChestDiscard", 0.3)
	var tw := root.create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_interval(0.5)
	tw.set_parallel(true)
	tw.tween_property(spr, "modulate:a", 0.0, 2.5)
	tw.tween_property(lab, "modulate:a", 0.0, 2.5)
	tw.set_parallel(false)
	tw.tween_callback(root.queue_free)


# ---------------------------------------------------------------- invoer: overslaan (ChestOpening.Update)

func _input(event: InputEvent) -> void:
	if not visible or not _can_skip:
		return
	var mb := event as InputEventMouseButton
	if (mb and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT) or event.is_action_pressed("interact"):
		_skip_flag = true


# ---------------------------------------------------------------- per beeld

func _process(delta: float) -> void:
	if not visible or _phase == "":
		return
	_clock += delta
	_t += delta
	_step_scale(delta)
	match _phase:
		"intro":
			if not _shown_open and _t + EPS >= SHOW_OPEN_AFTER:
				_shown_open = true
				_open_box.visible = true
				_btn_open.grab_focus()
				_select(_open_box)
			# MyButton.OnSelect speelt uiSelect (Select, ~0,5) [B]; gemeten 0,52 s na het openen [M]
			if _shown_open and not _open_select_played and _t + EPS >= OPEN_SELECT_SFX:
				_open_select_played = true
				SFX.play_lin("Select", 0.5 * randf_range(0.85, 1.15), 1.0, 0.03, 0.0)
		"effects":
			_step_effects()
		"spin":
			_step_spin(delta)
		"final":
			if _t + EPS >= FINAL_DELAY:
				_opening_finished()
	_step_rolling()
	_step_texts()


## ScaleOnAwake: t += dt / 0,5; schaal = lerp(schaal, 1, InOutCirc(t)) elk beeld (vanaf 0) [B] C/ScaleOnAwake.c [M].
func _step_scale(delta: float) -> void:
	if _scale_t >= 1.0:
		return
	_scale_t += delta / 0.5
	var k := _in_out_circ(clampf(_scale_t, 0.0, 1.0))
	var s := lerpf(_root.scale.x, 1.0, k)
	_root.scale = Vector2(s, s)
	_scale_overlay(s)


## InventoryOverlay: W_Inventory schaalt om zijn linkerrand, W_Stats (1) om zijn rechterrand, met dezelfde ScaleOnAwake
## als het venster (kist_a014: het linkerpaneel 150 breed op x 5, het rechter tot x 1913) [M].
func _scale_overlay(s: float) -> void:
	if _overlay == null:
		return
	var parts := [[_overlay.find_child("W_Inventory", true, false), Vector2(0, 540)], [_overlay.get("_slots"), Vector2(0, 540)],
		[_overlay.find_child("W_Stats (1)", true, false), Vector2(1920, 540)], [_overlay.get("_stats"), Vector2(1920, 540)]]
	for pair in parts:
		var c := pair[0] as Control
		if c:
			var top_left: Vector2 = c.position + ((c.get_parent() as CanvasItem).get_global_transform().origin if c.get_parent() is CanvasItem else Vector2.ZERO)
			c.pivot_offset = (pair[1] as Vector2) - top_left
			c.scale = Vector2(s, s)


static func _in_out_circ(t: float) -> float:
	if t < 0.5:
		return (1.0 - sqrt(1.0 - 4.0 * t * t)) * 0.5
	return (sqrt(maxf(1.0 - pow(-2.0 * t + 2.0, 2.0), 0.0)) + 1.0) * 0.5


static func _in_circ(t: float) -> float:
	return 1.0 - sqrt(maxf(1.0 - t * t, 0.0))


func _step_effects() -> void:
	var rarity := _rarity()
	var rank := TIER_ORDER.find(rarity)
	while _phase == "effects" and _t + EPS >= _next_tier:
		if rarity == "Corrupted":
			_show_tier("Corrupted", "")
			_start_buildup(rarity)
			return
		_tier += 1
		_show_tier(TIER_FX[_tier], TIER_FX[_tier - 1] if _tier > 0 else "")
		if _tier >= mini(rank, 3):
			_start_buildup(rarity)
			return
		_next_tier += TIER_STEP


func _show_tier(tier: String, prev: String) -> void:
	if prev != "":
		_opening.call("set_fx", prev, false)
	_opening.call("set_fx", tier, true)
	SFX.play_lin(HIT[tier], 0.8, 1.0, 0.0, 0.0)
	_opening.call("play_state", "OpenedBounce")
	_opening.set("desired_fov", 35.0)


func _start_buildup(rarity: String) -> void:
	_play(_buildup, BUILDUP[rarity], 0.6)
	_opening.set("opened", true)
	_rays.visible = true
	_rays.restart_scale()                         # backgroundParticles.SetActive(true): ScaleOnAwake van de stralen [B]
	_rays.emitting = true
	_play(_ambience, "LevelupAmbience", 0.35, true)  # Particles_UI/Levelup/Particles: AudioSource LevelupAmbience 0,35, lus [B]
	_phase = "spin"
	_t = 0.0
	_spin_first = true
	_spin_done = false
	_next_icon = _clock


func _step_spin(delta: float) -> void:
	if _spin_first:
		# AnimateOpening na AnimateEffects (een beeld later): munten aan, overslaan mag, wachttijd [B]
		_spin_first = false
		for c in _coins:
			c.visible = true
			c.emitting = true
		_can_skip = _chests_opened() > 10.0
		_spin_timer = 0.0
		_spin_wait = float(WAIT.get(_rarity(), 1.5))
	if _skip_flag:
		_buildup.stop()
		_play(_buildup, SKIP[_rarity()], 0.6)
		_final_effect()
		return
	if _spin_done:
		_final_effect()
		return
	_spin_timer += delta
	if _spin_timer + EPS >= _spin_wait:
		_spin_done = true                              # de lus stopt pas bij de volgende controle (volgend beeld)


## MyStats.GetStat(chestsOpened) (levenslang; TrackStats telt hem bij A_Close) [B].
func _chests_opened() -> float:
	return Progress.stat("chestsOpened")


func _final_effect() -> void:
	_can_skip = false
	_opening.call("play_final")
	var rarity := _rarity()
	_opening.call("set_shine", true, K.rarity_color(rarity, "item"))
	_opening.call("set_fx", "Common", false)
	_opening.call("set_icon_texture", K.icon(_item().get("icon", "")))
	for c in _coins:
		c.emitting = false
	_phase = "final"
	_t = 0.0


func _opening_finished() -> void:
	_opening.set("icon_scale", 1.75)
	for tier in TIER_ORDER:
		_opening.call("set_fx", tier, false)
	_opening.call("play_state", "OpenedBounce")
	_rays.emitting = false
	_opening.set("desired_fov", 10.0)
	# OpeningFinished [B]
	_take_box.visible = true
	_banish_box.visible = true
	var n := int(payload.get("banishes", 0))
	var price := int(payload.get("banish_price", 0))
	_set_amount(n, price)
	_btn_take.grab_focus()
	_select(_take_box)
	SFX.play_lin("Select", 0.5 * randf_range(0.85, 1.15), 1.0, 0.03, 0.0)       # MyButton.OnSelect (TAKE) [B]; 2,02 s na Open [M] scenario geluid
	# AnimateText
	var item := _item()
	var rarity := _rarity()
	_set_text(_t_name, str(item.get("name", "")))
	_set_text(_t_rarity, K.rarity_text(rarity), K.rarity_color(rarity, "item"))
	var desc := str(item.get("description", ""))
	if desc == "":
		desc = "\n".join(PackedStringArray(item.get("lines", [])))
	_set_text(_t_desc, desc)
	_text_t = 0.0
	_phase = "done"


## MyButtonOffersUtility.SetAmount(n, prijs): T_Amount = n; T_Price = "<sprite name=gold>prijs" (prijs >= 1), alleen als
## n > 0; DisabledOverlay aan als n < 1 of prijs > goud [B].
func _set_amount(n: int, price: int) -> void:
	if _banish_amount:
		UNITY_UI.set_text(_banish_amount, str(n), 0, 24.0)
	var cant := n >= 1 and float(price) > D.gold()
	if _banish_dis:
		_banish_dis.visible = n < 1 or cant
	if _banish_price:
		for c in _banish_price.get_children():
			c.queue_free()
		if price >= 1 and n > 0 and not _amount_tpl.is_empty():
			var td := _amount_tpl.duplicate()
			var rl := RichTextLabel.new()
			rl.bbcode_enabled = true
			rl.scroll_active = false
			rl.autowrap_mode = TextServer.AUTOWRAP_OFF
			rl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			rl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			rl.offset_left = -40
			rl.offset_right = 40
			UNITY_UI.apply_text_style(rl, td, 24.0)
			UNITY_UI.set_text(rl, "<sprite name=gold> %d" % price, 0, 24.0)    # "<sprite name=gold> {0}" [B]
			_banish_price.add_child(rl)


func _step_rolling() -> void:
	# spinning: elke 0,06 s (Time.time > nextIconUpdate) het volgende icoon uit de geschudde lijst [B]
	if _phase != "spin" or _rolling.is_empty():
		return
	if _clock > _next_icon:
		var idx := 0
		if _rolling.size() != 1:
			idx = _roll_index % _rolling.size()
			_roll_index += 1
			_next_icon = _clock + 0.06
		_opening.call("set_icon_texture", _rolling[idx])


## RunUnlockables.availableItems[zeldzaamheid] als lijst; het gekozen item eruit als er meer dan 2 zijn; geschud [B].
func _roll_pool(rarity: String) -> Array:
	var ids: Array = []
	if Run.inventory:
		ids = ItemRegistry.pool(rarity)
	var out: Array = []
	var own := str(_item().get("id", ""))
	if not ids.is_empty():
		if ids.size() > 2:
			ids.erase(own)
		for id in ids:
			var ic := K.icon(Data.asset(ItemRegistry.data_for(id).get("icon", "")))
			if ic:
				out.append(ic)
	else:
		for d in Data.all("ItemData"):
			if str(d.get("rarity", "")) == rarity and bool(d.get("inItemPool", true)):
				var ic := K.icon(d.get("icon"))
				if ic:
					out.append(ic)
	out.shuffle()
	return out


## AnimateText / AnimateSingleTextObject [B]: CrossFadeAlpha(1, 0,35) en schaal 1,25 -> 1 met InCirc; de beschrijving
## begint 0,25 s na de naam en de zeldzaamheid.
func _step_texts() -> void:
	if _text_t < 0.0:
		return
	_text_t += get_process_delta_time()
	for pair in [[_t_rarity, 0.0], [_t_name, 0.0], [_t_desc, TEXT_GAP]]:
		var c: Control = pair[0]
		if c == null:
			continue
		var t: float = _text_t - float(pair[1])
		if t < 0.0:
			continue
		var k := clampf(t / TEXT_FADE, 0.0, 1.0)
		c.modulate.a = k
		c.pivot_offset = c.size * 0.5
		var s := lerpf(1.25, 1.0, _in_circ(k)) if k < 1.0 else 1.0
		c.scale = Vector2(s, s)
	if _text_t > TEXT_GAP + TEXT_FADE + 0.1:
		_text_t = -1.0
