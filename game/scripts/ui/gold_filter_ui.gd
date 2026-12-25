extends Control
## Het goud-scherm van de power-up Stonks: GameUI/GoldFilter (GoldFilterUI + StonksText) [B] G/GoldFilterUI.c,
## G/StonksText.c. Plek en kleuren uit de dump spel_powerups (MbMeter uidump, beeld_powerups).
## - GoldFilterUI.OnPickup(Stonks): timeLeft = 15 x m (ook bij opnieuw oppakken). Zolang timeLeft > 1: alfa (CanvasGroup)
##   = lerp(alfa, 1, clamp01(5 dt)); de laatste seconde alfa = timeLeft. Vignette2 (goud) met alfa 0,15-0,25 in een
##   driehoeksgolf van 0,8 s [A: welk kanaal]; twee keer speedlines (Lines +20 graden/s, Lines2 -20 graden/s); Lines
##   schaalt naar PingPong(t, 0,5) + 2 met factor InOutQuad(repeat(t x 0,1)) [A].
## - StonksText (T_GoldEarned, "$n"): nieuwe Stonks -> 0 en schaal x 1,3; elke kill (ook buiten Stonks) +1 en schaal x 1,3
##   (als schaal < 2,5). Tijdens Stonks wiebelt hij: hoek = 5 graden x lerp (driehoek 2 s), schaal naar 1 + 0,25 x lerp2
##   (driehoek 1 s), lerp-factoren clamp01(2 dt) en clamp01(5 dt).
## Switch-test 5, stap F3 (24-10): het origineel telt in OnEnemyDied en maakt per kill de tekst op (een BBCode-update op een
## label dat meestal onzichtbaar is: 0,2-0,35 ms per kill op de Switch). Nu telt Run.kills mee (elke enemy_died telt daar
## precies één keer) en gebeurt het tellen, de tekst en de schaal-"klap" (x 1,3 per kill, tot 2,5) pas als het filter
## zichtbaar is (Stonks actief of timeLeft > 0), één keer per beeld; de schaal-klappen van kills in de tussentijd worden bij
## het aanzetten ingehaald (hooguit 4 doen iets: 1,3^4 = 2,86 > 2,5). Zelfde beeld, geen signaal per kill meer.
## _connect_pickups: één keer bij het bouwen en bij stage_started (en per beeld alleen zolang er nog geen pickups zijn).

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const DUMP := "spel_powerups"
const P_ROOT := "GameUI/GoldFilter"

var _made := {}
var _root: Control
var _vignette: Control
var _lines: Control
var _lines2: Control
var _gold: Control
var _gold_lab: Control
var _vig_color := Color(1, 0.821, 0, 0.2)
var _time_left := 0.0
var _alpha := 0.0
var _t := 0.0                       # Time.time (echte tijd)
var _amount := 0
var _active := false
var _lerp := 0.0
var _lerp2 := 0.0
var _gold_td: Dictionary = {}
var _pickups: Node = null
var _k_seen := 0                    # Run.kills bij de laatste inhaalronde van de schaal-klappen [F3]
var _k_reset := 0                   # Run.kills bij _amount = 0 (begin van de stage of van Stonks) [F3]
var _dirty := false                 # _amount is veranderd sinds de laatste tekst [F3]


func _ready() -> void:
	name = "GoldFilter"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var dump := UNITY_UI.load_dump(DUMP)
	_made = UNITY_UI.build(dump, "GameUI", self, func(path: String) -> bool:
		return not (path == "GameUI" or path == P_ROOT or path.begins_with(P_ROOT + "/")))
	_root = _made.get(P_ROOT)
	_vignette = _made.get(P_ROOT + "/Vignette")
	_lines = _made.get(P_ROOT + "/Lines")
	_lines2 = _made.get(P_ROOT + "/Lines2")
	_gold = _made.get(P_ROOT + "/T_GoldEarned")
	for cv in dump.get("canvases", []):
		for n in cv.get("nodes", []):
			if n.path == P_ROOT + "/Vignette" and n.has("raw"):
				_vig_color = Color(n.raw.color[0], n.raw.color[1], n.raw.color[2], n.raw.color[3])
			elif n.path == P_ROOT + "/T_GoldEarned":
				_gold_td = n.text
	for c in [_lines, _lines2, _gold]:
		if c:
			c.pivot_offset = c.size * 0.5
	if _gold:
		_gold_lab = UNITY_UI.label_in(_gold)
	if _root:
		_root.modulate.a = 0.0
	_k_seen = Run.kills
	_k_reset = Run.kills
	Events.stage_started.connect(_on_stage_started)
	_connect_pickups()


func _on_stage_started(_i: int) -> void:
	_connect_pickups()


func _connect_pickups() -> void:
	var pk: Node = Run.stage.pickups if Run.stage else null
	if pk == _pickups or pk == null:
		return
	_pickups = pk
	if pk.has_signal("powerup_picked"):
		pk.connect("powerup_picked", _on_pickup)
		pk.connect("status_effect_added", _on_status_added)
		pk.connect("status_effect_removed", _on_status_removed)


## GoldFilterUI.OnPickup [B]
func _on_pickup(type: String, _pos: Vector3) -> void:
	if type == "Stonks":
		_time_left = 15.0 * PlayerStats.get_stat("PowerupBoostMultiplier")
		_sync(true)


## StonksText.OnStatusEffectAdded [B]
func _on_status_added(type: String, is_new: bool) -> void:
	if type != "Stonks" or not is_new:
		return
	_sync(false)                       # de schaal-klappen van de kills tot nu toe
	_k_reset = Run.kills
	_amount = 0
	_set_gold()
	_dirty = false
	if _gold:
		_gold.scale *= 1.3
	_active = true


func _on_status_removed(type: String) -> void:
	if type == "Stonks":
		_active = false


## StonksText.OnEnemyDied: + EnemyData.GetGold() (= 1) en schaal x 1,3 zolang < 2,5 [B], per kill. Hier uitgerekend uit Run.kills
## (elke enemy_died telt daar één keer): _amount = kills sinds de reset, de klappen worden ingehaald. show_text: ook de tekst.
func _sync(show_text: bool) -> void:
	var k := Run.kills
	var n := k - _k_seen
	_k_seen = k
	if n > 0 and _gold:
		var s := _gold.scale
		var m := n
		while m > 0 and s.x < 2.5:
			s *= 1.3
			m -= 1
		if s != _gold.scale:
			_gold.scale = s
	var amount := maxi(k - _k_reset, 0)
	if amount != _amount:
		_amount = amount
		_dirty = true
	if _dirty and show_text:
		_set_gold()
		_dirty = false


func _set_gold() -> void:
	if _gold_lab:
		UNITY_UI.set_text(_gold_lab, "$%d" % _amount, int(_gold_td.get("style", 0)), float(_gold_td.get("size", 100)))


static func _tri(x: float) -> float:
	return (2.0 - absf(fposmod(x, 4.0) - 2.0)) - 1.0


func _process(delta: float) -> void:
	if _pickups == null:
		_connect_pickups()
	_t += delta
	if not _active and _time_left <= 0.0:
		return                         # F3: niet zichtbaar: geen kills tellen, geen tekst (zie _sync)
	_sync(true)
	# StonksText.Update (alleen actief)
	if _active and _gold:
		_lerp += (_tri(2.0 * _t) - _lerp) * clampf(2.0 * delta, 0.0, 1.0)
		_lerp2 += (_tri(4.0 * _t) - _lerp2) * clampf(2.0 * delta, 0.0, 1.0)
		var so := 1.0 + 0.25 * _lerp2
		_gold.scale = _gold.scale.lerp(Vector2(so, so), clampf(5.0 * delta, 0.0, 1.0))
		_gold.rotation_degrees = -_lerp * 5.0          # Unity z-hoek tegen de klok in; Godot met de klok mee
	# GoldFilterUI.Update (alleen als timeLeft > 0)
	if _time_left <= 0.0 or _root == null:
		return
	if MyTime.paused:
		return
	var dt := MyTime.delta
	_time_left -= dt
	if _time_left > 1.0:
		_alpha = lerpf(_alpha, 1.0, clampf(5.0 * dt, 0.0, 1.0))
	else:
		_alpha = maxf(_time_left, 0.0)
	_root.modulate.a = _alpha
	if _vignette:
		var a := 0.15 + (0.1 - absf(fposmod(_t * 0.25, 0.2) - 0.1))
		_vignette.modulate.a = a / maxf(_vig_color.a, 0.001)
	if _lines:
		_lines.rotation_degrees -= 20.0 * dt
		var target := (pingpong(_t, 0.5) + 2.0) / 2.0
		var f := _in_out_quad(fposmod(_t * 0.1, 1.0))
		_lines.scale = _lines.scale.lerp(Vector2(target, target), clampf(f, 0.0, 1.0))
	if _lines2:
		_lines2.rotation_degrees += 20.0 * dt


static func _in_out_quad(x: float) -> float:
	return 2.0 * x * x if x < 0.5 else 1.0 - pow(-2.0 * x + 2.0, 2.0) / 2.0
