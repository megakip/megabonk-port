extends Control
## TreasureCircleRays als UI-deeltjes (Coffee UIParticle): lange stralen vanuit één punt over het hele scherm, die als
## geheel langzaam draaien (RotateObject). Gebruikt door:
##   - het kistvenster: ChestOpeningWindow/Particles_UI/Levelup/Particles/TreasureCircleRays (= ChestOpening.backgroundGlow),
##     emissie aan bij het draaien, uit bij FinalEffect; startLifetime 1,0, looping, geen prewarm [B] (level2 GameUI)
##   - het shrinevenster: GameUI/Particles_UI/Encounter/Particles/TreasureCircleRays (paars), prewarm [B]
## De vorm, het aantal en het kleurverloop van de deeltjes zijn niet geëxporteerd. Afgelezen van de schermafbeeldingen
## (beeld_kist kist_o060..o420, beeld_shrine shrine_a074): stralen van 90-160 px breed, wit tot geel (kist) of paars
## (shrine), alfa ~0,6, na het uitzetten nog ~1,5 s zichtbaar [M]/[A].

var center := Vector2(960, 540)
var emitting := false
var rate := 16.0                 # nieuwe stralen per seconde [A]
var lifetime := 1.8              # zichtbaar leven van één straal [A] (na uitzetten nog ~1,2-1,7 s stralen, kist_o300/o360)
var width_min := 110.0
var width_max := 220.0
var length := 2300.0
var color_a := Color(1.0, 0.86, 0.45)     # kist_o120: (240, 205, 110) over het donkere venster [M]
var color_b := Color(1.0, 0.78, 0.33)
var alpha := 0.9
var spin := 0.25                 # rad/s (RotateObject) [A]
var max_rays := 34

var _rays: Array = []            # [{a, w, t, life, col}]  (echte modus: {a, w, mx, my, t})
var _acc := 0.0
var _rot := 0.0

# --- echte modus (use_unity): het ParticleSystem uit de effect-export, zoals het origineel het tekent [B]/[M]
# Renderer (MbMeter psdump *_renderer.csv): Stretch, Facing, pivot 0, lengthScale 1, materiaal Atlas01Glow_UI
# (BasicGlowUI: rgb = kleur x _ExtraGlow 3 x textuur, alfa = textuur x kleur; alfa-menging in een HDR-buffer). Elk
# deeltje: een vlak dwars door het midden, lengte = size.y x schaal, breedte = size.x x schaal; het textuurvak (14, 3) van
# atlas01 (16 x 8, rij 3, startFrame 0,875) is een verloop over de breedte, met point-filter (32 trappen) [M] kist_o240.
const FX_JSON := "res://assets/mb/fx/level2/GameUI.json"
const RAY_SHADER := """
shader_type canvas_item;
render_mode blend_premul_alpha, unshaded;
uniform float glow = 3.0;
uniform float profile[32];
void fragment() {
	// UV.x = over de breedte: de alfa van atlas01 vak (14, 3), per textuurpixel (point-filter)
	float a = profile[clamp(int(floor(UV.x * 32.0)), 0, 31)] * COLOR.a;
	COLOR = vec4(min(COLOR.rgb * glow * a, vec3(1.0)), a);
}
"""
# alfa per pixel van atlas01 vak (14, 3), van links naar rechts (rgb is wit) [B] atlas01 @711.png
const PROFILE := [0, 250, 244, 238, 231, 223, 215, 206, 196, 186, 176, 165, 155, 144, 133, 122, 111, 100, 90, 79, 69,
	59, 49, 40, 32, 24, 17, 11, 5, 0, 0, 0]
static var _ray_shader: Shader = null   # gedeeld (zoals _mm_shader in crystal_fountain.gd): één compilatie, niet per bouw
var _unity := false
var _u: Dictionary = {}          # life, sim_speed, rate, color, size_x, size_y, sx_min, sx_max, alpha: Array, ui_scale
var _scale := 0.0                # ScaleOnAwake van het systeem
var _scale_t := 1.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var m := CanvasItemMaterial.new()
	m.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material = m


## Echte modus: de instellingen van het ParticleSystem op node_path (in GameUI.json van de effect-export), de schaal
## van zijn UIParticle (m_Scale3D) en het aantal per seconde deeltjestijd (de export geeft 0: gemeten met psdump).
## false als de node niet in de export staat (dan blijft de benaderde modus).
func use_unity(node_path: String, ui_scale: float, rate_pt: float, glow := 3.0) -> bool:
	# gedeelde, gecachete JSON (alleen lezen): niet bij elke bouw 445 KB opnieuw ontleden (19-10)
	var d: Variant = Data.load_json(FX_JSON)
	if not (d is Dictionary):
		return false
	var n: Dictionary = d.get("root", {})
	for part in node_path.split("/"):
		var found := {}
		for c in n.get("children", []):
			if str(c.get("name", "")) == part:
				found = c
				break
		if found.is_empty():
			return false
		n = found
	var ps: Dictionary = n.get("ps", {})
	if ps.is_empty():
		return false
	var s3: Array = ps.get("size3d", [[0.1, 0.1], [1, 1], [1, 1]])
	var sol: Array = ps.get("size_over_lifetime", [])
	var col: Array = ps.get("color", {}).get("c", [1, 1, 1, 1])
	var alpha_keys: Array = []
	for k in ps.get("color_over_lifetime", {}).get("g", []):
		alpha_keys.append(float(k[3]))
	_u = {
		"life": float(ps.get("lifetime", 1.0)),
		"sim_speed": float(ps.get("sim_speed", 1.0)),
		"rate": rate_pt,
		"color": Color(float(col[0]), float(col[1]), float(col[2]), float(col[3])),
		"sx_min": float(s3[0][0]), "sx_max": float(s3[0][1]),
		"sy_min": float(s3[1][0]), "sy_max": float(s3[1][1]),
		"size_x": sol[0] if sol.size() > 0 else {},
		"size_y": sol[1] if sol.size() > 1 else {},
		"alpha": alpha_keys,
		"ui_scale": ui_scale,
	}
	if _ray_shader == null:
		_ray_shader = Shader.new()
		_ray_shader.code = RAY_SHADER
	var m := ShaderMaterial.new()
	m.shader = _ray_shader
	m.set_shader_parameter("glow", glow)
	var prof := PackedFloat32Array()
	for v in PROFILE:
		prof.append(float(v) / 255.0)
	m.set_shader_parameter("profile", prof)
	material = m
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	spin = 0.0                    # RotateObject useMeTime: MyTime staat stil tijdens het venster (pauze) [B]
	_unity = true
	return true


## Het systeem gaat aan (Particles_UI SetActive): ScaleOnAwake begint bij 0 (scaleTime 0,5, InOutCirc) [B].
func restart_scale() -> void:
	_scale = 0.0
	_scale_t = 0.0


## Alles weg (bij het openen van een venster).
func clear() -> void:
	_rays.clear()
	_acc = 0.0
	queue_redraw()


## Prewarm: het systeem draait al een tijd (looping + prewarm in Unity).
func prewarm() -> void:
	clear()
	var n := int(rate * lifetime)
	for i in mini(n, max_rays):
		_spawn(randf() * lifetime)


func _spawn(age: float = 0.0) -> void:
	if _unity:
		# een deeltje: hoek (cirkel, align), startgrootte x (breedte) en y (lengte), "random between two curves"
		_rays.append({"a": randf() * TAU, "w": randf_range(_u.sx_min, _u.sx_max), "l": randf_range(_u.sy_min, _u.sy_max),
			"mx": randf(), "my": randf(), "t": age})
		return
	if _rays.size() >= max_rays:
		return
	_rays.append({"a": randf() * TAU, "w": randf_range(width_min, width_max), "t": age,
		"life": lifetime * randf_range(0.8, 1.0), "col": color_a.lerp(color_b, randf())})


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	if _unity:
		_process_unity(delta)
		return
	if emitting:
		_acc += delta * rate
		while _acc >= 1.0:
			_acc -= 1.0
			_spawn()
	var i := _rays.size() - 1
	while i >= 0:
		var r: Dictionary = _rays[i]
		r["t"] = float(r["t"]) + delta
		if float(r["t"]) >= float(r["life"]):
			_rays.remove_at(i)
		i -= 1
	_rot += delta * spin
	queue_redraw()


## Deeltjestijd = echte tijd x simulationSpeed; uitstoten met het gemeten aantal per seconde deeltjestijd.
func _process_unity(delta: float) -> void:
	var dt := delta * float(_u.sim_speed)
	if emitting:
		_acc += dt * float(_u.rate)
		while _acc >= 1.0:
			_acc -= 1.0
			_spawn(_acc / float(_u.rate))
	var i := _rays.size() - 1
	while i >= 0:
		var r: Dictionary = _rays[i]
		r["t"] = float(r["t"]) + dt
		if float(r["t"]) >= float(_u.life):
			_rays.remove_at(i)
		i -= 1
	if _scale_t < 1.0:
		_scale_t += delta / 0.5
		var tt := clampf(_scale_t, 0.0, 1.0)
		var k := (1.0 - sqrt(1.0 - 4.0 * tt * tt)) * 0.5 if tt < 0.5 else (sqrt(maxf(1.0 - pow(-2.0 * tt + 2.0, 2.0), 0.0)) + 1.0) * 0.5
		_scale = lerpf(_scale, 1.0, k)
	queue_redraw()


## Een curve uit de export: 33 punten over het leven (k = max, k0 = min bij "random between two curves").
static func _curve(c: Dictionary, x: float, mix: float) -> float:
	var hi: Array = c.get("k", [])
	if hi.is_empty():
		return 1.0
	var lo: Array = c.get("k0", hi)
	var f := clampf(x, 0.0, 1.0) * float(hi.size() - 1)
	var i := mini(int(f), hi.size() - 2)
	var w := f - float(i)
	var vh := lerpf(float(hi[i]), float(hi[i + 1]), w)
	var vl := lerpf(float(lo[i]), float(lo[i + 1]), w)
	return lerpf(vl, vh, mix)


static func _sample(keys: Array, x: float) -> float:
	if keys.is_empty():
		return 1.0
	var f := clampf(x, 0.0, 1.0) * float(keys.size() - 1)
	var i := mini(int(f), keys.size() - 2)
	return lerpf(float(keys[i]), float(keys[i + 1]), f - float(i))


## Alle stralen in één tekenopdracht (19-10, Switch-test 4): één driehoekenlijst met per straal de vier hoeken, kleuren en
## UV van de oude draw_polygon (zelfde rechthoek, dus dezelfde UV-verdeling over de twee driehoeken), zoals UIParticle één
## mesh per systeem tekent [B]. Eerst ~35 draw_polygon per beeld.
var draw_calls := 0                  # tekenopdrachten in de laatste _draw (test_levelup_draw.gd)
var _tp := PackedVector2Array()
var _tc := PackedColorArray()
var _tu := PackedVector2Array()
var _ti := PackedInt32Array()


func _draw_unity() -> void:
	var base: Color = _u.color
	var s := float(_u.ui_scale) * _scale
	_tp.resize(0)
	_tc.resize(0)
	_tu.resize(0)
	_ti.resize(0)
	var nq := 0
	for r in _rays:
		var x: float = float(r["t"]) / float(_u.life)
		var a := float(base.a) * _sample(_u.alpha, x)
		if a <= 0.001:
			continue
		var w := float(r["w"]) * _curve(_u.size_x, x, float(r["mx"])) * s
		var l := float(r["l"]) * _curve(_u.size_y, x, float(r["my"])) * s
		if w < 0.05 or l < 0.05:
			continue                     # nog onzichtbaar (grootte-curve begint op 0); draw_polygon faalt op een lijn
		var d := Vector2.from_angle(float(r["a"]) + _rot)
		var p := Vector2(-d.y, d.x)
		# één straal per deeltje, vanuit het midden naar buiten (Stretch, pivot ~0): size.y x schaal lang, size.x x schaal
		# breed. Op kist_o240 (20 deeltjes) staan ~14-16 duidelijke stralen tot over de schermrand, 140-300 px breed [M]
		var h := d * l
		var q := p * w * 0.5
		var c := Color(base.r, base.g, base.b, a)
		var k := 4 * nq
		_tp.append_array([center - q, center + q, center + h + q, center + h - q])
		_tc.append_array([c, c, c, c])
		_tu.append_array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
		_ti.append_array([k, k + 1, k + 2, k, k + 2, k + 3])
		nq += 1
	if nq > 0:
		RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), _ti, _tp, _tc, _tu)
		draw_calls += 1


func _draw() -> void:
	draw_calls = 0
	if _unity:
		_draw_unity()
		return
	for r in _rays:
		var k: float = float(r["t"]) / float(r["life"])
		var a := alpha * clampf(minf(k / 0.15, (1.0 - k) / 0.35), 0.0, 1.0)
		if a <= 0.0:
			continue
		var d := Vector2.from_angle(float(r["a"]) + _rot)
		var p := Vector2(-d.y, d.x)
		var w: float = float(r["w"])
		var c: Color = r["col"]
		c.a = a
		var pts := PackedVector2Array([center + p * w * 0.18, center + d * length + p * w * 0.5,
			center + d * length - p * w * 0.5, center - p * w * 0.18])
		draw_colored_polygon(pts, c)
