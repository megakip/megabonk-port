extends Control
## Het vizier (19-10-2026, Switch-test 4, punt m): CrosshairUi [B] _global/CrosshairUi.c, data/_components/CrosshairUi/
## Crosshair.json, Image/Outer.json, RawImage/Center.json, _hierarchy/level2/GameUI (GameUI/HUD/Crosshair).
##  - Zichtbaar alleen tijdens het richten (CheckVisible: hasAimableWeapon en PlayerInput.aiming); player_aim.gd bouwt het
##    pas bij het eerste richten en zet het aan en uit (set_shown). Verborgen kost het niets (geen _process).
##  - Update (niet in een pauze): de plek = GetCrosshairRaycastPosition; gewenste maat 65 in de lucht (GetMovementState ==
##    Airborne), 50 als de snelheid > 5, anders 40 (defaultSize, movingSize, airborneSize) [B]; Outer.sizeDelta =
##    lerp(maat, gewenst x globalSizeMultiplier 1, clamp01(dt x 6)); begint op 50 (de sizeDelta in het prefab) [B] [M] UnityPy.
##  - crosshair_size = localScale van de ouder (RefreshSize), crosshair_alpha = CanvasGroup.alpha (RefreshAlpha), live bij
##    een andere instelling (OnSettingUpdated) [B].
##  - FixedUpdate: een straal door het vizierpunt op laag Enemy (999 m): raakt hij, dan bij het begin van het raken de kleur
##    hoveringEnemyColor (1; 0,127; 0,127), of hoveringMarkedEnemyColor (1; 0,791; 0) als die vijand een Bullseye-merkteken
##    heeft; raakt hij niet meer: wit [B]. Het origineel doet de straal ook als het vizier verborgen is; hier alleen als hij
##    zichtbaar is (zelfde beeld, geen kosten) [A].
##  - Outer: sprite Crosshair (128 x 128, rand 52 px, ppu 100, Sliced met pixelsPerUnitMultiplier 2,5: rand 20,8 eenheden;
##    is het vlak kleiner dan beide randen samen, dan krimpen de randen mee zoals Image.GetAdjustedBorders) [B] [M] UnityPy;
##    Center: RawImage Circle, 2 x 2 [B] [M].

const OUTER_TEX := "res://assets/mb/textures/Crosshair @158.png"    # Sprite:Crosshair@sharedassets2#396 -> Texture2D #158 [M]
const INNER_TEX := "res://assets/mb/textures/Circle @135.png"       # RawImage Center: Texture2D:Circle@sharedassets2#135 [B]
const TEX_SIZE := 128.0
const BORDER_PX := 52.0                  # Sprite.border [M]
const PPU_MULT := 2.5                    # Image.m_PixelsPerUnitMultiplier [B]
const DEFAULT_SIZE := 40.0               # CrosshairUi ctor [B]
const MOVING_SIZE := 50.0
const AIRBORNE_SIZE := 65.0
const START_SIZE := 50.0                 # Outer.sizeDelta in het prefab [M]
const INNER_SIZE := 2.0                  # Center.sizeDelta [M]
const MOVING_SPEED := 5.0                # GetSpeed() > 5 [B]
const SIZE_LERP := 6.0                   # clamp01(deltaTime x 6) [B]
const HOVER_COLOR := Color(1.0, 0.12735849618911743, 0.12735849618911743, 1.0)
const HOVER_MARKED_COLOR := Color(1.0, 0.7909456491470337, 0.0, 1.0)

static var _outer: Texture2D = null
static var _inner: Texture2D = null

var aim: RefCounted = null               # player_aim.gd
var shown := false
var size_now := START_SIZE
var hovering := false
var tint := Color.WHITE
var hover_id := -1                       # test: de vijand onder het vizier


## De texturen vooraf laden (player_aim.refresh, bij het bouwen van de stage).
static func warm() -> void:
	if _outer == null and ResourceLoader.exists(OUTER_TEX):
		_outer = load(OUTER_TEX) as Texture2D
	if _inner == null and ResourceLoader.exists(INNER_TEX):
		_inner = load(INNER_TEX) as Texture2D


func setup(a: RefCounted) -> void:
	aim = a
	warm()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	set_process(false)
	set_physics_process(false)
	var st: Node = get_node_or_null("/root/Settings")
	if st:
		_refresh_size(float(st.call("get_value", "crosshair_size")))
		_refresh_alpha(float(st.call("get_value", "crosshair_alpha")))
		if not st.is_connected("setting_changed", _on_setting):
			st.connect("setting_changed", _on_setting)


func _on_setting(setting: String, value: Variant, _old: Variant) -> void:
	if setting == "crosshair_size":
		_refresh_size(float(value))
	elif setting == "crosshair_alpha":
		_refresh_alpha(float(value))


## RefreshSize: parentCrosshair.localScale = (1, 1, 1) x crosshair_size [B].
func _refresh_size(k: float) -> void:
	scale = Vector2(k, k)


## RefreshAlpha: CanvasGroup.alpha = crosshair_alpha [B].
func _refresh_alpha(a: float) -> void:
	modulate.a = a


## CheckVisible: crosshairInner en crosshairOuter SetActive(isVisible) [B].
func set_shown(on: bool) -> void:
	if on == shown:
		return
	shown = on
	visible = on
	set_process(on)
	set_physics_process(on)
	if on:
		_place()


## FindDesiredSize [B]: Airborne (precies, dus niet gehurkt of glijdend in de lucht) 65, anders snelheid > 5: 50, anders 40.
func desired_size() -> float:
	var p: Node = aim.get("player") if aim else null
	if p == null:
		return DEFAULT_SIZE
	if not bool(p.get("grounded")) and int(p.get("crouch_state")) == 0:
		return AIRBORNE_SIZE
	return MOVING_SIZE if float(p.call("get_speed")) > MOVING_SPEED else DEFAULT_SIZE


func _place() -> void:
	var par := get_parent() as CanvasItem
	if par == null:
		return
	var vs := get_viewport().get_visible_rect().size
	var sp: Vector2 = aim.call("screen_point", vs)
	position = par.get_global_transform_with_canvas().affine_inverse() * sp


## CrosshairUi.Update [B] (niet in een pauze).
func _process(dt: float) -> void:
	if MyTime.paused:
		return
	_place()
	size_now = (desired_size() - size_now) * clampf(dt * SIZE_LERP, 0.0, 1.0) + size_now
	queue_redraw()


## CrosshairUi.FixedUpdate [B]: de kleur bij het begin en het einde van het raken.
func _physics_process(_dt: float) -> void:
	if MyTime.paused or aim == null:
		return
	var ray: Array = aim.call("camera_ray")
	if ray.is_empty():
		return
	var hit: Array = aim.call("ray_enemy", ray[0], ray[1], 0.0)
	hover_id = int(hit[0]) if not hit.is_empty() else -1
	if not hit.is_empty():
		if hovering:
			return
		hovering = true
		tint = HOVER_COLOR
		if _is_marked(int(hit[0])):
			tint = HOVER_MARKED_COLOR
		queue_redraw()
	elif hovering:
		hovering = false
		tint = Color.WHITE
		queue_redraw()


## PassiveAbilityBullseye.IsMarkedEnemy [B] (passives.gd Bullseye.marked: id -> eindtijd).
func _is_marked(id: int) -> bool:
	var inv: Node = Run.inventory
	var pa: Variant = inv.get("passive") if inv != null and is_instance_valid(inv) else null
	if pa == null or not ("marked" in pa):
		return false
	var m: Dictionary = pa.get("marked")
	return m.has(id) and float(m[id]) > MyTime.time


func _draw() -> void:
	if _outer != null:
		_draw_sliced(size_now)
	if _inner != null:
		draw_texture_rect(_inner, Rect2(Vector2.ONE * -INNER_SIZE * 0.5, Vector2.ONE * INNER_SIZE), false, tint)


## Image Sliced (Image.GenerateSlicedSprite + GetAdjustedBorders) [B]: de rand in eenheden = 52 / 2,5; past hij niet, dan
## krimpen beide randen naar rato. Negen stukken van één textuur (één tekenopdracht na het samenvoegen van Godot).
func _draw_sliced(sz: float) -> void:
	var b := BORDER_PX / PPU_MULT
	if 2.0 * b > sz:
		b = sz * 0.5
	var h := sz * 0.5
	var m := TEX_SIZE - 2.0 * BORDER_PX
	var xs := [-h, -h + b, h - b]
	var ws := [b, sz - 2.0 * b, b]
	var us := [0.0, BORDER_PX, TEX_SIZE - BORDER_PX]
	var uw := [BORDER_PX, m, BORDER_PX]
	for j in 3:
		for i in 3:
			if float(ws[i]) <= 0.0 or float(ws[j]) <= 0.0:
				continue
			draw_texture_rect_region(_outer, Rect2(float(xs[i]), float(xs[j]), float(ws[i]), float(ws[j])),
				Rect2(float(us[i]), float(us[j]), float(uw[i]), float(uw[j])), tint)
