extends Control
## FinalSwarmSilverUi (GameUI > HUD > Top > FinalSwarmSilverMultiplier): tijdens de eindzwerm bovenin een balk met
## Easy / Normal / Hard / Cooked en de zilver-vermenigvuldiger x1 -> x8 in 240 s. Regels uit
## C/_global/FinalSwarmSilverUi.c [B]; plek, maat, letters en kleuren uit de UI-dump van het origineel (meter
## beeld_eindzwerm, zwerm_125 = res://data/ui/spel_eindzwerm.json) [M].
## - Elke 1 s (MyTime.time): m = round(1 + 7 · min(F / 240, 1), 2), F = MyTime.final_swarm_timer. Alleen als m hoger is
##   dan de vorige keer: movingStats "Swarm Silver Multiplier" = SilverIncreaseMultiplier × m (zilver valt vaker,
##   MoneyUtility: 60 / SilverIncreaseMultiplier s), munt springt naar 1,5, tekst "x" + m, moeilijkheid
##   (< 0,25 Easy, < 0,5 Normal, < 0,75 Hard, anders Cooked) en kleur uit het verloop (balk), half naar wit (tekst, rand).
## - Elk beeld: balk F / 240 breed (vanaf links), inhoud groeit 0 -> 1 (dt · 10), munt krimpt 1,5 -> 1 (dt · 8).
## - Rand: shader UI/AnimatedOutline (m_animatedOutlineSilverMultiplier): band van 2,76 px, licht loopt met de klok mee
##   rond in 1 / 0,6 s, helderheid 0,2 + 0,8 · frac(s - kop).
## - A_FinalSwarmStopped vuurt in het origineel nooit: de balk blijft staan tot de stage weg is. De modifier gaat weg bij
##   Start, OnDestroy en een nieuwe inventaris (OnPlayerInventoryInitialized), niet aan het eind van de zwerm.

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const D := preload("res://scripts/ui/ui_data.gd")
const DUMP := "spel_eindzwerm"
const ROOT := "GameUI/HUD/Top/FinalSwarmSilverMultiplier"
const CUT := "GameUI/HUD/Top/"
const P_BAR := ROOT + "/BarContainer"
const P_PROGRESS := P_BAR + "/ProgressBar"
const P_DIFF := P_BAR + "/T_Difficulty"
const P_COIN := P_BAR + "/Coin"
const P_COIN_TEXT := P_COIN + "/Text (TMP)"
const MODIFIER := "Swarm Silver Multiplier"
const MAX_TIME := 240.0
const MAX_MULT := 8.0
const CHECK_INTERVAL := 1.0
# colorGradient (ruwe bytes van level2 #15241; 4 kleursleutels, Blend) [B]
const GRADIENT := [[0.0, Color(0.19745, 0.82075, 0.23491)], [21627.0 / 65535.0, Color(0.10849, 0.58341, 1.0)],
	[43253.0 / 65535.0, Color(0.96226, 0.07716, 0.86954)], [1.0, Color(0.89623, 0.03715, 0.0)]]
const DIFFICULTY := [["Other/DIFFICULTY_EASY", "Easy"], ["Other/DIFFICULTY_NORMAL", "Normal"],
	["Other/DIFFICULTY_HARD", "Hard"], ["Other/DIFFICULTY_COOKED", "Cooked"]]
const OUTLINE_SHADER := """
shader_type canvas_item;
// UI/AnimatedOutline: alleen een rand van `thickness` px; s loopt met de klok mee vanaf linksboven, elke zijde 0,25
uniform vec2 rect_size = vec2(180.0, 45.0);
uniform float thickness = 2.76;
uniform float head = 0.0;
void fragment() {
	vec2 p = UV * rect_size;
	float dl = p.x;
	float dr = rect_size.x - p.x;
	float dt = p.y;
	float db = rect_size.y - p.y;
	float d = min(min(dl, dr), min(dt, db));
	if (d > thickness) {
		discard;
	}
	float s;
	if (d == dt) {
		s = 0.25 * UV.x;
	} else if (d == dr) {
		s = 0.25 + 0.25 * UV.y;
	} else if (d == db) {
		s = 0.5 + 0.25 * (1.0 - UV.x);
	} else {
		s = 0.75 + 0.25 * (1.0 - UV.y);
	}
	COLOR *= 0.2 + 0.8 * fract(s - head);
}
"""

var _ui := {}
var _tdump := {}
var _bar: Control                 # BarContainer = contentParent
var _progress: Control
var _progress_fill: ColorRect
var _diff: Control                # T_Difficulty (vak)
var _diff_label: Control
var _coin: Control
var _coin_label: Control
var _glow: ColorRect
var _bar_w := 180.0
var _last_mult := 0.0
var _next_check := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()
	_remove_multiplier()
	Events.final_swarm_started.connect(_on_final_swarm_started)
	Events.player_inventory_initialized.connect(func(_inv: Node) -> void: _remove_multiplier())
	# elke stage is in het origineel een nieuwe scène met een nieuwe GameUI (Start/OnDestroy): opnieuw beginnen
	Events.stage_started.connect(func(_i: int) -> void: _reset())
	set_process(true)           # ook zonder het signaal (HUD na de start, UI-test met D.fake): zie _process


func _exit_tree() -> void:
	_remove_multiplier()


func _build() -> void:
	var dump := UNITY_UI.load_dump(DUMP)
	var nodes: Array = []
	for cv in dump.get("canvases", []):
		if cv.get("name") != "GameUI":
			continue
		for n in cv.get("nodes", []):
			var path: String = n.path
			if path != ROOT and not path.begins_with(ROOT + "/"):
				continue
			# de tweede "Outline" is de gloeirand (Image met materiaal, zonder sprite): die tekent de shader hieronder
			if n.has("image") and n.image.has("material"):
				continue
			# zonder "GameUI/HUD/Top/": dan zet UNITY_UI.build hem los hieronder (plekken zijn al canvas-plekken)
			var m: Dictionary = n.duplicate()
			m.path = path.substr(CUT.length())
			nodes.append(m)
			if n.has("text"):
				_tdump[path] = n.text
	var made := UNITY_UI.build({"canvases": [{"name": "GameUI", "nodes": nodes}]}, "GameUI", self)
	for k in made:
		_ui[CUT + String(k)] = made[k]
	_bar = _ui.get(P_BAR)
	_progress = _ui.get(P_PROGRESS)
	_diff = _ui.get(P_DIFF)
	_coin = _ui.get(P_COIN)
	if _bar == null or _progress == null or _diff == null or _coin == null:
		push_error("final_swarm_silver_ui: onderdelen ontbreken in " + DUMP)
		set_process(false)
		return
	_bar_w = _bar.size.x
	_bar.pivot_offset = _bar.size * 0.5
	_coin.pivot_offset = _coin.size * 0.5
	_progress_fill = _progress.get_child(0) as ColorRect if _progress.get_child_count() > 0 else null
	_diff_label = UNITY_UI.label_in(_diff)
	_coin_label = UNITY_UI.label_in(_ui.get(P_COIN_TEXT))
	# gloeirand boven het zwarte kader (Outline 1) en onder de munt: zelfde volgorde als in het origineel
	_glow = ColorRect.new()
	_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var sh := Shader.new()
	sh.code = OUTLINE_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("rect_size", _bar.size)
	_glow.material = mat
	_bar.add_child(_glow)
	_bar.move_child(_glow, _coin.get_index())
	_bar.visible = false


func _on_final_swarm_started() -> void:
	if _bar == null:
		return
	if _bar.visible:
		return
	_bar.visible = true
	_bar.scale = Vector2.ZERO


func _process(delta: float) -> void:
	if _bar == null:
		return
	if not _bar.visible:
		if D.final_swarm_running():
			_on_final_swarm_started()
		return
	if not _bar.is_visible_in_tree():
		return
	_update_multiplier()
	_bar.scale = _bar.scale.lerp(Vector2.ONE, clampf(delta * 10.0, 0.0, 1.0))
	_coin.scale = _coin.scale.lerp(Vector2.ONE, clampf(delta * 8.0, 0.0, 1.0))
	_progress.size.x = _bar_w * _timer_lerp()
	(_glow.material as ShaderMaterial).set_shader_parameter("head", fposmod(0.6 * MyTime.time, 1.0))


func _timer_lerp() -> float:
	return clampf(D.final_swarm_timer() / MAX_TIME, 0.0, 1.0)


func _update_multiplier() -> void:
	if _next_check > MyTime.time:
		return
	_next_check = MyTime.time + CHECK_INTERVAL
	var lerp_v := _timer_lerp()
	var m := snappedf((MAX_MULT - 1.0) * lerp_v + 1.0, 0.01)
	if m > _last_mult:
		if Run.inventory and Run.inventory.has_method("moving_stat_set"):
			Run.inventory.moving_stat_set(MODIFIER, "SilverIncreaseMultiplier", "Multiplication", m)
		_coin.scale = Vector2(1.5, 1.5)
		UNITY_UI.set_text(_coin_label, "x" + _show_only_decimals(m), 0, float(_tdump.get(P_COIN_TEXT, {}).get("size", 28)))
		var k := 0 if lerp_v < 0.25 else (1 if lerp_v < 0.5 else (2 if lerp_v < 0.75 else 3))
		var c := _gradient(lerp_v)
		var lit := Color(c.r + (1.0 - c.r) * 0.5, c.g + (1.0 - c.g) * 0.5, c.b + (1.0 - c.b) * 0.5, 1.0)
		_set_difficulty(Data.text(DIFFICULTY[k][0], DIFFICULTY[k][1]), lit)
		_glow.color = lit
		if _progress_fill:
			_progress_fill.color = c
	_last_mult = m                  # ook als m niet hoger is (zo schreef het origineel het)


## T_Difficulty: TMP met auto-size 18-32 in een vak van 135 x 45; kleur = verloop half naar wit.
func _set_difficulty(txt: String, col: Color) -> void:
	var t: Dictionary = (_tdump.get(P_DIFF, {}) as Dictionary).duplicate()
	if t.is_empty() or _diff_label == null:
		return
	t["color"] = [col.r, col.g, col.b, col.a]
	t["t"] = txt
	var size := UNITY_UI.fit_size(t, txt, _diff.size) if t.get("auto", false) else float(t.get("size", 32))
	UNITY_UI.apply_text_style(_diff_label, t, size)
	UNITY_UI.set_text(_diff_label, txt, int(t.get("style", 0)), size)


## Gradient.Evaluate (Blend) over de vier kleursleutels.
static func _gradient(x: float) -> Color:
	for i in range(1, GRADIENT.size()):
		var t1: float = GRADIENT[i][0]
		if x <= t1:
			var t0: float = GRADIENT[i - 1][0]
			return (GRADIENT[i - 1][1] as Color).lerp(GRADIENT[i][1], (x - t0) / maxf(t1 - t0, 0.0001))
	return GRADIENT[GRADIENT.size() - 1][1]


## MyStringUtil.ShowOnlyDecimals: geheel getal zonder decimalen ("8"), één decimaal als dat genoeg is ("2.5"),
## anders twee ("3.15") [B].
static func _show_only_decimals(x: float) -> String:
	var n2 := roundf(x * 100.0) / 100.0
	if is_equal_approx(n2, roundf(n2)):
		return str(int(roundf(n2)))
	if is_equal_approx(roundf(n2 * 10.0) / 10.0, n2):
		return "%.1f" % n2
	return "%.2f" % n2


func _reset() -> void:
	_remove_multiplier()
	_last_mult = 0.0
	_next_check = 0.0
	if _bar:
		_bar.visible = false


func _remove_multiplier() -> void:
	if Run.inventory and Run.inventory.has_method("moving_stat_remove"):
		Run.inventory.moving_stat_remove(MODIFIER)
