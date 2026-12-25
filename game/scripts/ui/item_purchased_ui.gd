extends Control
## De popup na het kopen van een unlockable (ItemPurchasedUI, C/_global/ItemPurchasedUI.c) [B], gebouwd uit de dump
## data/ui/koop_popup.json (Aura gekocht, 3 s later: de animatie is klaar) [M].
##  - ShowNewItem: 0,1 s wachten, dan aan; de achtergrond (#004A6A, alfa 0,969) van 0 naar 0,99 in 0,6 s
##    (CrossFadeAlpha), de kristallen (CrystalBlueFountain van Particles_UI/Levelup; levelup_fx.gd zonder stralen) [B]/[A];
##  - het icoon, de naam (GetName) en "{soort} Purchased! <size=130%><sprite name="Check" color=#04ff00>" [B];
##  - animatie met T += dt x 0,8: icoon schaal OutElastic(T x 0,85), draaiing (OutElastic(T x 0,5) - 1) x 10 graden;
##    naam schaal OutPower((T - 0,1) x 0,5; 20), draaiing (OutElastic(..) - 1) x 5; tekst schaal OutPower(T - 0,5; 10) [B];
##  - blijft staan tot Confirm (Close); Confirm krijgt de focus na 0,4 s (Window.openDelay) [B];
##  - een nieuwe koop terwijl hij open is begint opnieuw met het nieuwe ding (StartCoroutine zonder wachtrij) [B]/[M].
## Het geluid (AudioSource "Sfx") is niet geëxporteerd [O]: hier ItemPurchased.

signal closed

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const K := preload("res://scripts/ui/ui_kit.gd")
const LEVELUP_FX := preload("res://scripts/ui/levelup_fx.gd")
const DUMP := "koop_popup"
const ROOT := "ItemPurchasedUI"
const WAIT := 0.1                    # WaitForSeconds(0.1) [B]
const FADE_IN := 0.6                 # fadeInTime [B]
const ALPHA := 0.99                  # desiredAlpha [B]
const SPEED := 0.8                   # animatorSpeed [B]
const OPEN_DELAY := 0.4              # Window.openDelay van Background [B]

var _made: Dictionary = {}
var _bg_color := Color.WHITE
var _t := 0.0
var _wait := 0.0
var _anim := false
var _fx: Control
var _confirm: Control
var _focus_at := -1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var dump := UNITY_UI.load_dump(DUMP)
	_made = UNITY_UI.build(dump, "UI", self, func(p: String) -> bool:
		if p == ROOT or p.begins_with(ROOT + "/"):
			return p.begins_with(ROOT + "/Background/Particles_UI") or p.begins_with(ROOT + "/Background/Sfx")
		return true)
	for k in _made:
		(_made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg: Control = _made.get(ROOT + "/Background")
	if bg and bg.get_child_count() > 0 and bg.get_child(0) is ColorRect:
		_bg_color = (bg.get_child(0) as ColorRect).color
	# kristallen over de achtergrond, onder de inhoud
	_fx = LEVELUP_FX.new()
	if bg:
		bg.add_child(_fx)
		var content: Control = _made.get(ROOT + "/Background/Content")
		if content:
			bg.move_child(_fx, content.get_index())
	var rays: Variant = _fx.get("_rays")
	if rays is Control:
		(rays as Control).visible = false
	# de kristallen komen in één keer (ps.Play bij het openen; dump: een wolk rond het icoon) [A]
	var fountain: Variant = _fx.get("_fountain")
	if fountain is Node2D and "burst" in fountain:
		fountain.set("burst", 200)        # vroeger CPUParticles2D explosiveness 0,85 x 240 [A]
	_confirm = _made.get(ROOT + "/Background/Content/ButtonNew2")
	if _confirm:
		_confirm.mouse_filter = Control.MOUSE_FILTER_STOP
		var img: CanvasItem = null
		for ch in _confirm.get_children():
			if ch.get_child_count() > 0 and ch.get_child(0) is NinePatchRect:
				img = ch.get_child(0)
		# de dump heeft de knop onder de muis (0,37 = 0,4625 x 0,8; tekst 1,05) [M]
		var base := Color(0.4625, 0.4625, 0.4625, 1)
		var lab := UNITY_UI.label_in(_confirm)
		var lh: Control = lab.get_parent() as Control if lab else null
		var hover := func(on: bool) -> void:
			if img:
				img.self_modulate = Color(base.r * (0.8 if on else 1.0), base.g * (0.8 if on else 1.0), base.b * (0.8 if on else 1.0), 1)
			if lh and lh != _confirm:
				lh.pivot_offset = lh.size * 0.5
				lh.scale = Vector2.ONE * (1.05 if on else 1.0)
		UNITY_UI.hook_button(_confirm, close)
		_confirm.focus_entered.connect(func() -> void: hover.call(true))
		_confirm.focus_exited.connect(func() -> void: hover.call(false))
		hover.call(false)
	for p in [ROOT + "/Background/Content/T_ItemName", ROOT + "/Background/Content/T_Description",
			ROOT + "/Background/Content/ItemContainer/Item"]:
		var c: Control = _made.get(p)
		if c:
			c.rotation = 0.0
			c.pivot_offset = c.size * 0.5


## OnItemPurchased -> ShowNewItem(u) [B]; `type_name` = GetUnlockableTypeDisplayString.
func show_item(u: Dictionary, type_name: String) -> void:
	var name := str(u.get("localizedName", u.get("m_Name", "")))
	for k in u.get("serializedLocalizationKeysName", []):
		name = name.replace("{%s}" % k.get("key", ""), str(k.get("localizedValue", "")))
	_set_text(ROOT + "/Background/Content/T_ItemName", name)
	var extra := Data.text("MainMenuOther/ITEM_PURCHASED", "{item} Purchased!").replace("{item}", type_name)
	# <sprite name="Check" color=#04ff00>: TMP zoekt de naam zonder hoofdletters te tellen (sprite "check" in EmojiOne)
	# en kleurt hem (unity_ui: gekleurde sprite als [img color]) [B]/[A]
	_set_text(ROOT + "/Background/Content/T_Description", extra + " <size=130%><sprite name=check color=#04ff00>")
	var item := UNITY_UI.texture_in(_made.get(ROOT + "/Background/Content/ItemContainer/Item"))
	if item:
		item.texture = K.icon(u.get("icon"))
	_wait = WAIT
	_t = 0.0
	_anim = false
	visible = true
	modulate.a = 0.0
	_apply(0.0)


func _set_text(path: String, txt: String) -> void:
	var c: Control = _made.get(path)
	var lab := UNITY_UI.label_in(c)
	if lab:
		UNITY_UI.set_text(lab, txt, 0, 72.0 if path.ends_with("T_ItemName") else 42.0)


func close() -> void:
	if not visible:
		return
	SFX.play_lin("Enter5", 0.75, randf_range(0.98, 1.02), 0.0, 0.06)
	visible = false
	_anim = false
	if _fx:
		_fx.call("stop")
	closed.emit()


func _process(delta: float) -> void:
	if not visible:
		return
	if _wait > 0.0:
		_wait -= delta
		if _wait <= 0.0:
			_anim = true
			modulate.a = 1.0
			if _fx:
				_fx.call("play")
			SFX.play_lin("ItemPurchased", 1.0, randf_range(0.97, 1.03))
			_focus_at = OPEN_DELAY
		return
	if not _anim:
		return
	_t += delta * SPEED
	_apply(_t)
	if _focus_at > 0.0:
		_focus_at -= delta
		if _focus_at <= 0.0 and _confirm:
			_confirm.grab_focus()


func _apply(t: float) -> void:
	var bg: Control = _made.get(ROOT + "/Background")
	if bg and bg.get_child_count() > 0 and bg.get_child(0) is ColorRect:
		var a := clampf((t / SPEED) / FADE_IN, 0.0, 1.0) * ALPHA
		(bg.get_child(0) as ColorRect).color = Color(_bg_color.r, _bg_color.g, _bg_color.b, _bg_color.a * a)
	var item: Control = _made.get(ROOT + "/Background/Content/ItemContainer/Item")
	if item:
		var s := out_elastic(clampf(t * 0.85, 0.0, 1.0))
		item.scale = Vector2(s, s)
		item.rotation = deg_to_rad((out_elastic(clampf(t * 0.5, 0.0, 1.0)) - 1.0) * 10.0)
	var nm: Control = _made.get(ROOT + "/Background/Content/T_ItemName")
	if nm:
		var tn := clampf((t - 0.1) * 0.5, 0.0, 1.0)
		var s2 := out_power(tn, 20)
		nm.scale = Vector2(s2, s2)
		nm.rotation = deg_to_rad((out_elastic(tn) - 1.0) * 5.0)
	var ex: Control = _made.get(ROOT + "/Background/Content/T_Description")
	if ex:
		var s3 := out_power(clampf(t - 0.5, 0.0, 1.0), 10)
		ex.scale = Vector2(s3, s3)


## UnityEngine.UIElements.Experimental.Easing.OutElastic [B]: 2^(-10t) x sin((t - 0,075) x 2pi / 0,3) + 1.
static func out_elastic(t: float) -> float:
	if t <= 0.0:
		return 0.0
	if t >= 1.0:
		return 1.0
	return pow(2.0, -10.0 * t) * sin((t - 0.075) * TAU / 0.3) + 1.0


## Easing.OutPower(t, power) [B]: 1 - (1 - t)^power (even macht: met het teken).
static func out_power(t: float, power: int) -> float:
	var sign := 1.0 if power % 2 == 1 else -1.0
	return sign * (pow(t - 1.0, power) + sign)


func _input(ev: InputEvent) -> void:
	if not visible:
		return
	# Window.OnEnable van de popup: UnfocusWindow op het venster eronder, zijn knoppen staan uit (MyButton.SetFocus(false):
	# Button.enabled en interactable uit) [B] Window.c. Hier: geen richting doorlaten, zodat de focus niet naar een vakje
	# achter de popup springt (en _selected_card niet verandert). Alleen indrukken (ook echo): een stick die terugveert
	# gaat door, zodat pad_ui_actions.gd zijn stickrichting bijhoudt.
	for a in [&"ui_up", &"ui_down", &"ui_left", &"ui_right"]:
		if ev.is_action_pressed(a, true):
			get_viewport().set_input_as_handled()
			return
	if ev.is_action_pressed("ui_accept") or ev.is_action_pressed("pause") or ev.is_action_pressed("ui_cancel"):
		# Confirm (de knop heeft de focus); Esc sluit hem ook [A]
		close()
		get_viewport().set_input_as_handled()
