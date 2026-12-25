extends Node2D
## CrystalBlueFountain met zijn kinderen Sparkle (spoor van vonkjes) en Sparks (vonken uit het midden), nagebouwd als
## eigen deeltjes-simulatie met de Unity-regels. Alle instellingen komen uit de effect-export
## (assets/mb/fx/level2/GameUI.json, use_unity) [B]; dezelfde opzet staat in GameUI op meer plekken: Particles_UI/Levelup
## (lus, 30 per s), Encounter (20 per s, zonder Sparkle), ChallengeCompleted (20 in één keer, schaal 100) en
## DeathScreen/NewRecordUi en TierVictoryScreen (50 in één keer). Gecontroleerd tegen psdump van het origineel [M]
## re/meter scenario lvl_ps (level-up-venster, 0,12-5,02 s).
##
## Eenheden: het UI-canvas heeft bij 1080p 2 px per eenheid [M] (psdump-plekken x 2,00 vallen op de kristallen in de
## meetfoto, 8-16 px). Hiërarchie-schaal (transform, 200): startsnelheid, vorm en grootte x schaal; zwaartekracht en
## Limit Velocity niet [M] (eindsnelheid 15 eenheden/s omlaag = 2 + 1,3 x 19,62 / 1,86). Physics.gravity = -19,62 [B]
## _settings/PhysicsManager. Limit Velocity "dempen": per stap s -= (s - grens) x (1 - (1 - dempen)^(30 x dt)) [M] (past op
## psdump: straal en snelheid per leeftijd binnen enkele %; per beeld 0,06 of ^(60 dt) wijkt 3-8 x meer af).
## Kristal: rond de cirkel (straal x (1 - dikte .. 1), gelijk over de oppervlakte) naar buiten; grootte x grootte-curve;
##   draaiing willekeurig tussen de twee waarden; textuur-rij met het beeldjes-verloop plus een willekeurig startbeeld
##   (Encounter: runen); kleur willekeurig uit het verloop
##   x _ExtraGlow van BasicGlowUI in lineair licht (_glow) [M] nr_060.
## Sparkle (geboorte-subemitter): rate_distance per afgelegde eenheid van een kristal, alleen in de eerste 0,6 s (duur)
##   van elk kristal, samen max. max_particles; veroudert 1,5 x sneller dan het kristal [M]. Is Sparkle vol, dan gaan de
##   vragen in de volgorde van Unity's deeltjes-lijst [A] (zie _step_crystals; straal van de vonkjes 5-9 % gemiddeld van
##   psdump lvl_ps). Bol (oppervlak), naar buiten + inherit x snelheid van het kristal; alleen x en y tellen.
## Sparks: eigen systeem in het midden (lus met prewarm, of één keer), schijf, naar buiten, alleen dempen.
## EndSparkle (doods-subemitter: één ster uit atlas01 rij 1, 0,2-0,3 s) wordt bewust niet getekend: in nr_120 leeft er één
## (halverwege zijn leven, psdump n120) en op die plek (px = midden + 2 x wereld-verschil, gecontroleerd met 10 kristallen
## op dezelfde foto) is alleen achtergrond [M] beeld_newrecord. (De export heeft renderer.enabled false bij alle systemen:
## dat doet UIParticle zelf, die tekent ze toch [B]; het zegt dus niets over EndSparkle.)
## Tekenen (19-10, Switch-test 4): zoals UIParticle (UIParticleRenderer.UpdateMesh, één mesh per systeem [B]) tekent elk
## systeem in één aanroep: een MultiMesh per systeem (kristallen, Sparkle, Sparks), met per deeltje de plek, draaiing en
## grootte, de kleur en het textuurvak (INSTANCE_CUSTOM). Eerst ~1170 draw_texture_rect_region per beeld in _draw (pc
## 4,4-6 ms, Switch ~70 ms [A]); nu alleen de buffers vullen, de _draw tekent de drie MultiMeshes één keer. Zelfde
## deeltjes, plekken, maten, kleuren en vakken (test_levelup_draw.gd).

const FX_JSON := "res://assets/mb/fx/level2/GameUI.json"
const QUALITY := preload("res://scripts/core/quality.gd")
const PX := 2.0                         # px per canvas-eenheid bij 1080p [M]
const DAMP_RATE := 30.0                 # [M] zie boven
const GRAVITY := 19.62                  # Physics.gravity [B]
const DEFAULT_NODE := "GameUI/Particles_UI/Levelup/Particles/CrystalBlueFountain"
const TEXTURES := {
	"atlas02": "res://assets/mb/textures/atlas02 @1067.png",
	"minisparkles": "res://assets/mb/textures/minisparkles @902.png",
	"grain": "res://assets/mb/textures/grain @1114.png",
}

var emitting := false
var burst := 0                          # extra kristallen in één keer bij restart (ItemPurchasedUi) [A]
var color_override := Color(0, 0, 0, 0)  # alfa > 0: vaste startkleur (VictoryScreen: ps.startColor = tierkleur [B])
var max_px := 0.0                       # > 0: kristal nooit groter dan dit (renderer maxParticleSize; Encounter: 70) [M]

static var _fx_cache: Dictionary = {}

var _c_cfg := {}                        # kristal
var _s_cfg := {}                        # Sparkle (leeg = uit)
var _k_cfg := {}                        # Sparks (leeg = uit)
var _t := 0.0                           # deeltjestijd van het kristal-systeem
var _kt := 0.0                          # deeltjestijd van Sparks
var _acc_c := 0.0
var _acc_k := 0.0
var _burst_done := false
var _c: Array[Dictionary] = []
var _s := PackedFloat32Array()          # [x, y, vx, vy, leeftijd, leven, rij]
var _k := PackedFloat32Array()          # [x, y, vx, vy, leeftijd, leven]
const SN := 7
const KN := 6

## Tekenen in één aanroep per systeem (zie de kop). Per deeltje 16 getallen in de buffer van de MultiMesh: de
## 2D-transform (x.x, y.x, 0, plek.x, x.y, y.y, 0, plek.y), de kleur (modulate) en het textuurvak (u0, v0, du, dv).
const MM_STRIDE := 16
const MM_SHADER := """
shader_type canvas_item;
// textuurvak per deeltje: INSTANCE_CUSTOM = (u0, v0, du, dv), net als de bron-rechthoek van draw_texture_rect_region
void vertex() {
	UV = INSTANCE_CUSTOM.xy + UV * INSTANCE_CUSTOM.zw;
}
"""
static var _mm_quad: ArrayMesh = null   # eenheidsvierkant (-0,5 .. 0,5), UV (0,0) linksboven
static var _mm_shader: Shader = null
var _mm: Array = [null, null, null]     # MultiMesh per systeem: kristallen, Sparkle, Sparks
var _b0 := PackedFloat32Array()        # buffers van kristallen, Sparkle en Sparks (losse velden: geen kopie bij schrijven)
var _b1 := PackedFloat32Array()
var _b2 := PackedFloat32Array()
var _mcap := PackedInt32Array([0, 0, 0])
var _mshown := PackedInt32Array([-1, -1, -1])
var _mtex: Array = [null, null, null]   # textuur waarmee de _draw de MultiMesh tekent
var _sw := -1.0                         # Sparkle-breedte waarmee de vaste delen van de buffer gevuld zijn
var draw_calls := 0                     # tekenopdrachten in de laatste _draw (test_levelup_draw.gd)
var sheet_cache := {}                   # per systeem de vaste getallen van _frame (zie _frame_info)


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	if _mm_shader == null:
		_mm_shader = Shader.new()
		_mm_shader.code = MM_SHADER
	var m := ShaderMaterial.new()
	m.shader = _mm_shader
	material = m
	if _c_cfg.is_empty():
		use_unity(DEFAULT_NODE)


## Instellingen van een CrystalBlueFountain uit de export (pad vanaf GameUI). Geeft false als het pad er niet is.
func use_unity(node_path: String) -> bool:
	var n := _find(node_path)
	if n.is_empty():
		return false
	_c_cfg = _system(n, float((n.get("scale", [1]) as Array)[0]))
	_s_cfg = {}
	_k_cfg = {}
	for ch in n.get("children", []):
		if not bool(ch.get("active", true)) or not (ch.get("ps") is Dictionary):
			continue
		if str(ch.get("name")) == "Sparkle":
			_s_cfg = _system(ch, _c_cfg.hs)
		elif str(ch.get("name")) == "Sparks":
			_k_cfg = _system(ch, _c_cfg.hs)
	# Quality-sleutel "ui_particle_cap" (scripts/core/quality.gd LOW_END; nu niet gezet, dus overal de 1000 van het
	# origineel): een plafond voor Sparkle alleen als het tekenen in één aanroep op de Switch niet genoeg blijkt [A] eigen
	var cap := int(QUALITY.value("ui_particle_cap", 0))
	if cap > 0 and not _s_cfg.is_empty():
		_s_cfg.max_n = mini(int(_s_cfg.max_n), cap)
	_sw = -1.0
	_k_pre = PackedFloat32Array()       # andere Sparks: prewarm opnieuw
	queue_redraw()                      # andere textuur of systemen: de _draw opnieuw (één keer)
	return true


static func _find(node_path: String) -> Dictionary:
	if _fx_cache.is_empty():
		# gedeelde, gecachete JSON (alleen lezen): niet bij elke bouw 445 KB opnieuw ontleden (19-10)
		var d: Variant = Data.load_json(FX_JSON)
		if not (d is Dictionary):
			return {}
		_fx_cache = d
	var n: Dictionary = _fx_cache.get("root", {})
	for part in node_path.split("/"):
		var found := {}
		for c in n.get("children", []):
			if str(c.get("name", "")) == part:
				found = c
				break
		if found.is_empty():
			return {}
		n = found
	return n


static func _range(v: Variant) -> Vector2:
	if v is Array:
		return Vector2(float(v[0]), float(v[1]))
	return Vector2(float(v), float(v))


## De velden die deze simulatie gebruikt, uit één ParticleSystem van de export.
static func _system(n: Dictionary, hs: float) -> Dictionary:
	var ps: Dictionary = n.ps
	var em: Dictionary = ps.get("emission", {})
	var bursts := 0.0
	for b in em.get("bursts", []):
		if float(b.get("time", 0.0)) <= 0.0:
			bursts += float(b.get("count", 0.0))
	var lv: Dictionary = ps.get("limit_velocity", {}) if ps.get("limit_velocity") is Dictionary else {}
	var shape: Dictionary = ps.get("shape", {}) if ps.get("shape") is Dictionary else {}
	var ts: Variant = ps.get("texture_sheet")
	var mats: Array = (n.get("renderer", {}) as Dictionary).get("materials", [])
	var tex := ""
	var glow := 1.0
	if not mats.is_empty():
		var mat: Dictionary = mats[0]
		tex = str((mat.get("textures", {}) as Dictionary).get("_TextureSample", {}).get("path", ""))
		glow = float((mat.get("floats", {}) as Dictionary).get("_ExtraGlow", 1.0))
	var col: Dictionary = ps.get("color", {}) if ps.get("color") is Dictionary else {}
	var start_c: Array = col.get("c", [1, 1, 1, 1])
	var rot: Variant = ps.get("rotation_over_lifetime")
	var inh: Variant = ps.get("inherit_velocity")
	var sol: Variant = ps.get("size_over_lifetime")
	var col_life: Variant = ps.get("color_over_lifetime")
	return {
		"hs": hs, "sim": float(ps.get("sim_speed", 1.0)), "looping": bool(ps.get("looping", true)),
		"local": int(ps.get("sim_space", 1)) == 0,
		"prewarm": bool(ps.get("prewarm", false)), "duration": float(ps.get("duration", 5.0)),
		"life": _range(ps.get("lifetime", 1.0)), "speed": _range(ps.get("speed", 1.0)),
		"size": _range(ps.get("size", 1.0)), "gravity": float(ps.get("gravity", 0.0)) * GRAVITY,
		"rate": float(em.get("rate", 0.0)), "rate_distance": float(em.get("rate_distance", 0.0)), "burst": bursts,
		"max_n": int(ps.get("max_particles", 1000)),
		"radius": float(shape.get("radius", 1.0)), "thick": float(shape.get("radius_thickness", 1.0)),
		"limit": float(lv.get("limit", -1.0)) if not lv.is_empty() else -1.0, "dampen": float(lv.get("dampen", 0.0)),
		"inherit": float((inh as Dictionary).get("curve", 0.0)) if inh is Dictionary else 0.0,
		"sol": (sol as Dictionary).get("k", []) if sol is Dictionary else [],
		"rot": _range(rot) if rot != null else Vector2.ZERO,
		"col_g": col.get("g", []), "col_c": Color(float(start_c[0]), float(start_c[1]), float(start_c[2]), float(start_c[3])),
		"col_life": (col_life as Dictionary).get("g", []) if col_life is Dictionary else [],
		"sheet": ts if ts is Dictionary else {}, "glow": glow,
		"tex": _tex_for(tex),
	}


static func _tex_for(path: String) -> Texture2D:
	for k in TEXTURES:
		if path.contains(k):
			return load(TEXTURES[k])
	return load(path) if path != "" and ResourceLoader.exists(path) else null


func restart() -> void:
	_c.clear()
	_s.clear()
	_k.clear()
	_t = 0.0
	_kt = 0.0
	_acc_c = 0.0
	_acc_k = 0.0
	_burst_done = false
	for i in burst:
		_spawn_crystal()
	# Sparks met prewarm: meteen een vol systeem (één duur vooruit) [B]
	if not _k_cfg.is_empty() and _k_cfg.prewarm and _k_cfg.looping:
		if cached_prewarm():
			if _k_pre.is_empty():
				prewarm_sparks()
			# [A] eigen (19-10, prestaties, alleen LOW_END/Switch): de voorgerekende stand, willekeurig links-rechts
			# gespiegeld (de zwaartekracht is verticaal, dus dezelfde verdeling), in plaats van bij elke opening ~80
			# stappen (de Switch ~20-30 ms). Minder getrouw: elke opening begint met een van twee vaste beelden; na
			# hoogstens ~1,3 s zijn al deze vonken vervangen door nieuwe.
			_k = _k_pre.duplicate()
			_acc_k = _acc_k_pre
			if randf() < 0.5:
				for i in range(0, _k.size(), KN):
					_k[i] = -_k[i]
					_k[i + 2] = -_k[i + 2]
		else:
			# de pc: elke opening een echte prewarm (~1,3 ms), zoals het origineel
			var steps := int(ceilf(_k_cfg.duration / _k_cfg.sim * 30.0))
			for i in steps:
				_step_sparks(1.0 / 30.0, true)
		_kt = 0.0


var _k_pre := PackedFloat32Array()      # Sparks na de prewarm (prewarm_sparks, alleen LOW_END)
var _acc_k_pre := 0.0


## De voorgerekende, gespiegelde Sparks-prewarm (zie restart) alleen op LOW_END/Switch; de pc blijft getrouw.
static func cached_prewarm() -> bool:
	return QUALITY.low_end()


## De prewarm van Sparks één keer vooraf (LOW_END: bij het bouwen van het venster, levelup_fx.gd): één duur aan stappen
## van 1/30 s.
func prewarm_sparks() -> void:
	if _k_cfg.is_empty() or not (_k_cfg.prewarm and _k_cfg.looping):
		return
	var keep := _k
	var keep_acc := _acc_k
	var keep_t := _kt
	_k = PackedFloat32Array()
	_acc_k = 0.0
	_kt = 0.0
	var steps := int(ceilf(_k_cfg.duration / _k_cfg.sim * 30.0))
	for i in steps:
		_step_sparks(1.0 / 30.0, true)
	_k_pre = _k
	_acc_k_pre = _acc_k
	_k = keep
	_acc_k = keep_acc
	_kt = keep_t


func _process(delta: float) -> void:
	if not is_visible_in_tree() or _c_cfg.is_empty():
		return
	delta = minf(delta, 0.1)
	var sd: float = delta * _c_cfg.sim
	if emitting:
		if not _burst_done:
			_burst_done = true
			for i in int(_c_cfg.burst):
				_spawn_crystal()
		if _c_cfg.looping or _t < _c_cfg.duration:
			_acc_c += _c_cfg.rate * sd
			while _acc_c >= 1.0:
				_acc_c -= 1.0
				_spawn_crystal()
		_t += sd
		if _c_cfg.looping and _t >= _c_cfg.duration:
			_t -= _c_cfg.duration
			for i in int(_c_cfg.burst):
				_spawn_crystal()
	_step_crystals(sd)
	if not _s_cfg.is_empty():
		# Sparkle veroudert en beweegt 1,5 x sneller dan het kristal (dus simulationSpeed van het kristal in het kwadraat:
		# 2,25 x de echte tijd) [M] psdump lvl_ps: oudste vonkje 0,219 / 0,419 s bij een oudste kristal van 0,142 / 0,292 s.
		# Eerder 1,5 x: bij 0,5 s waren de vonkjes te oud (mediaan 0,55 tegen 0,28) en lagen ze te dicht bij het midden
		_step_sparkles(sd * _c_cfg.sim)
	if not _k_cfg.is_empty():
		_step_sparks(delta, emitting)
	_fill()


static func _damp(v: Vector2, limit: float, dampen: float, sd: float) -> Vector2:
	if limit < 0.0:
		return v
	var s := v.length()
	if s <= limit or s <= 0.0:
		return v
	return v * ((s - (s - limit) * (1.0 - pow(1.0 - dampen, DAMP_RATE * sd))) / s)


## BasicGlowUI: kleur x _ExtraGlow in lineair licht (Unity-project lineair) [M]: groen (0,41; 1; 0,36) x 2,5 x textuur geeft
## mediaan (97, 240, 86) op nr_060, gelijk aan het origineel. Godot (hdr_2d) zet modulate van sRGB naar lineair: daarom
## hier de lineaire waarde x glow weer als "sRGB" (boven 1 doorgerekend). Eerder x 2,5 op sRGB: pastel [M].
static func _glow(c: Color, glow: float) -> Color:
	return Color(_to_srgb(_to_lin(c.r) * glow), _to_srgb(_to_lin(c.g) * glow), _to_srgb(_to_lin(c.b) * glow), c.a)


static func _to_lin(v: float) -> float:
	return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)


static func _to_srgb(v: float) -> float:
	return v * 12.92 if v <= 0.0031308 else 1.055 * pow(v, 1.0 / 2.4) - 0.055


static func _curve(k: Array, t: float, def := 1.0) -> float:
	if k.is_empty():
		return def
	var f := clampf(t, 0.0, 1.0) * float(k.size() - 1)
	var i := mini(int(f), k.size() - 2)
	return lerpf(float(k[i]), float(k[i + 1]), f - float(i))


static func _grad(g: Array, t: float) -> Color:
	if g.is_empty():
		return Color.WHITE
	if g.size() == 1:
		return Color(g[0][0], g[0][1], g[0][2], g[0][3])
	var f := clampf(t, 0.0, 1.0) * float(g.size() - 1)
	var j := mini(int(f), g.size() - 2)
	var a: Array = g[j]
	var b: Array = g[j + 1]
	var w := f - float(j)
	return Color(lerpf(a[0], b[0], w), lerpf(a[1], b[1], w), lerpf(a[2], b[2], w), lerpf(a[3], b[3], w))


## Beeldje uit het texture_sheet-verloop (sleutels over het leven, x cycles). Een zaagtand (kristal: 0 .. 0,234 en terug)
## wordt doorgeteld met de periode die bij de sprong hoort (0,25 = 8 van de 32 vakjes) [B] texture_sheet.frame.
static func _frame(sheet: Dictionary, t: float) -> int:
	var k: Array = (sheet.get("frame", {}) as Dictionary).get("k", []) if sheet.get("frame") is Dictionary else []
	var tiles_x := int((sheet.get("tiles", [1, 1]) as Array)[0])
	if k.size() < 2:
		return 0
	var cyc := float(sheet.get("cycles", 1.0))
	var u := fmod(clampf(t, 0.0, 0.9999) * cyc, 1.0) * float(k.size() - 1)
	var i := mini(int(u), k.size() - 2)
	var step := float(k[1]) - float(k[0])
	var a := float(k[i])
	var b := float(k[i + 1])
	var period := 1.0
	for j in k.size() - 1:
		if float(k[j + 1]) < float(k[j]):
			period = float(k[j]) + step - float(k[j + 1])
			break
	if b < a:
		b += period
	var v := fmod(lerpf(a, b, u - float(i)), period)
	return clampi(int(v * float(tiles_x)), 0, tiles_x - 1)


func _spawn_crystal() -> void:
	var c := _c_cfg
	var a := randf() * TAU
	var r: float = c.radius * sqrt(lerpf((1.0 - c.thick) * (1.0 - c.thick), 1.0, randf())) * c.hs * PX
	var d := Vector2.from_angle(a)
	var col: Color = c.col_c
	var g_all: Array = c.col_g
	if color_override.a > 0.0:
		col = color_override
	elif not g_all.is_empty():
		var g: Array = g_all[randi() % g_all.size()]
		col = Color(g[0], g[1], g[2], g[3])
	col = _glow(col, c.glow)
	# startFrame "random between two constants" (Encounter: 0 .. 0,28 x 32 = de eerste 9 runen van rij 11) [B]
	var sheet: Dictionary = c.sheet
	var sf := _range(sheet.get("start_frame", 0.0))
	var f0 := int(floorf(randf_range(sf.x, sf.y) * float((sheet.get("tiles", [1, 1]) as Array)[0])))
	_c.append({
		"p": d * r, "v": d * randf_range(c.speed.x, c.speed.y) * c.hs * PX,
		"age": 0.0, "life": randf_range(c.life.x, c.life.y), "size": randf_range(c.size.x, c.size.y),
		"spin": randf_range(minf(c.rot.x, c.rot.y), maxf(c.rot.x, c.rot.y)), "rot": 0.0, "col": col,
		"sacc": 0.0, "p0": d * r, "step": Vector2.ZERO, "n": 0, "f0": f0,
	})


func _step_crystals(sd: float) -> void:
	var cfg := _c_cfg
	var lim: float = cfg.limit * (cfg.hs if cfg.local else 1.0) * PX
	var pf := 1.0 - pow(1.0 - float(cfg.dampen), DAMP_RATE * sd)
	var i := 0
	while i < _c.size():
		var c: Dictionary = _c[i]
		c.age += sd
		if c.age >= c.life:
			# Unity haalt een dood deeltje weg door het laatste (nieuwste) op zijn plek te zetten; die volgorde bepaalt
			# hieronder wie vonkjes krijgt als Sparkle vol is [A] (past op psdump, zie daar)
			_c[i] = _c[_c.size() - 1]
			_c.pop_back()
			continue
		var v: Vector2 = c.v
		v.y += cfg.gravity * PX * sd
		# Local-ruimte (NewRecordUi, TierVictory): alles in lokale eenheden x schaal, ook de snelheidsgrens; de
		# zwaartekracht wordt / schaal [M] psdump beeld_newrecord (straal en vz per moment binnen enkele %)
		# = _damp(v, lim, dampen, sd), met de macht één keer per beeld (zelfde sommen)
		if lim >= 0.0:
			var s := v.length()
			if not (s <= lim or s <= 0.0):
				v = v * ((s - (s - lim) * pf) / s)
		c.p0 = c.p
		c.step = v * sd
		c.p = c.p0 + c.step
		c.v = v
		c.rot += c.spin * sd
		i += 1
	if _s_cfg.is_empty() or _s_cfg.rate_distance <= 0.0:
		return
	# Sparkle: rate_distance per afgelegde eenheid (wereld, zonder schaal) [B], langs het stuk van dit beeld verdeeld.
	# Duur per kristal: een geboorte-subemitter zonder lus (Sparkle, duur 0,6) maakt alleen vonkjes in de eerste 0,6 s
	# van elk kristal (kristal-leeftijd) [M]: NewRecordUi (50 tegelijk) na 0,4 s echt geen nieuwe meer, en bij Levelup
	# krijgen oude, trage kristallen geen vonkjes (anders 24 % van de vonkjes boven straal 400, het origineel 7 %)
	var want := 0
	for c in _c:
		if not _s_cfg.looping and c.age > _s_cfg.duration:
			c.n = 0
			continue
		var n_f: float = c.sacc + (c.step as Vector2).length() / PX * _s_cfg.rate_distance
		c.n = int(n_f)
		c.sacc = n_f - c.n
		want += c.n
	var free: int = _s_cfg.max_n - _s.size() / SN
	if want <= 0 or free <= 0:
		return
	# Sparkle vol: de vragen in de volgorde van de kristal-lijst (zie het weghalen hierboven) tot hij vol is [A]. Getoetst
	# tegen psdump lvl_ps (straal van de vonkjes op 10/50/90 % op 0,5-5 s, 4 runs): deze regel 5-9 % gemiddelde fout;
	# iedereen dezelfde kans 15 %, oudste eerst 11 %, nieuwste eerst 30 % [M]
	for c in _c:
		var step: Vector2 = c.step
		var n: int = c.n
		for j in n:
			if _s.size() / SN >= _s_cfg.max_n:
				return
			_spawn_sparkle(c.p0 + step * (float(j) + randf()) / maxf(n, 1), c.v)


func _spawn_sparkle(at: Vector2, parent_v: Vector2) -> void:
	var s := _s_cfg
	# punt op een bol (oppervlak), richting naar buiten; alleen x en y tellen op het scherm
	var z := randf_range(-1.0, 1.0)
	var a := randf() * TAU
	var q := sqrt(1.0 - z * z)
	var dir := Vector2(cos(a) * q, sin(a) * q)
	var p: Vector2 = at + dir * s.radius * s.hs * PX
	var v: Vector2 = dir * randf_range(s.speed.x, s.speed.y) * s.hs * PX + parent_v * s.inherit
	_s.append_array([p.x, p.y, v.x, v.y, 0.0, randf_range(s.life.x, s.life.y), float(randi() % 2)])


## Sparkle een stap verder, en in dezelfde lus zijn rij in de teken-buffer (_fill). Zelfde sommen als eerst met _damp per
## vonkje (bit voor bit; de macht van het dempen is per beeld gelijk en wordt één keer uitgerekend).
func _step_sparkles(sd: float) -> void:
	var cfg := _s_cfg
	var lim: float = cfg.limit * PX
	var pf := 1.0 - pow(1.0 - float(cfg.dampen), DAMP_RATE * sd)
	var draw: bool = cfg.get("tex") != null
	var b := PackedFloat32Array()
	var du := 0.0
	var dv := 0.0
	var base := Color.WHITE
	var gf := PackedFloat64Array()
	var gn := 0
	var fk := PackedFloat64Array()
	var nk := 0
	var tiles_x := 1
	var cyc := 1.0
	var period := 1.0
	if draw:
		_ensure(1, _s.size() / SN)
		var tiles: Array = (cfg.sheet as Dictionary).get("tiles", [1, 1])
		du = 1.0 / float(tiles[0])
		dv = 1.0 / float(tiles[1])
		var w: float = cfg.size.x * cfg.hs * PX
		b = _b1
		_b1 = PackedFloat32Array()            # b is nu de enige verwijzing: schrijven zonder kopie
		if w != _sw:
			# vaste delen van elke rij: breedte, geen draaiing, de maat van het textuurvak
			_sw = w
			for k in range(0, b.size(), MM_STRIDE):
				b[k] = w
				b[k + 1] = 0.0
				b[k + 2] = 0.0
				b[k + 4] = 0.0
				b[k + 5] = w
				b[k + 6] = 0.0
				b[k + 14] = du
				b[k + 15] = dv
		base = cfg.col_c
		gf = _grad_flat(cfg)
		gn = gf.size() / 4
		var fi := _frame_info(1, cfg.sheet)
		fk = fi[1]
		nk = fk.size()
		tiles_x = fi[2]
		cyc = fi[3]
		period = fi[4]
	var i := 0
	var j := 0
	while i < _s.size():
		_s[i + 4] += sd
		if _s[i + 4] >= _s[i + 5]:
			var last := _s.size() - SN
			for f in SN:
				_s[i + f] = _s[last + f]
			_s.resize(last)
			continue
		var v := Vector2(_s[i + 2], _s[i + 3])
		if lim >= 0.0:                          # = _damp(v, lim, dampen, sd)
			var s := v.length()
			if not (s <= lim or s <= 0.0):
				v = v * ((s - (s - lim) * pf) / s)
		_s[i + 2] = v.x
		_s[i + 3] = v.y
		_s[i] += v.x * sd
		_s[i + 1] += v.y * sd
		if draw:
			var t := _s[i + 4] / _s[i + 5]
			# kleur = _grad(col_life, t) x startkleur
			var col := Color.WHITE
			if gn >= 2:
				var f := clampf(t, 0.0, 1.0) * float(gn - 1)
				var q := mini(int(f), gn - 2)
				var wq := f - float(q)
				var a4 := 4 * q
				col = Color(lerpf(gf[a4], gf[a4 + 4], wq), lerpf(gf[a4 + 1], gf[a4 + 5], wq), lerpf(gf[a4 + 2], gf[a4 + 6], wq),
					lerpf(gf[a4 + 3], gf[a4 + 7], wq))
			elif gn == 1:
				col = Color(gf[0], gf[1], gf[2], gf[3])
			col = col * base
			# beeldje = _frame(sheet, t)
			var fr := 0
			if nk >= 2:
				var u := fmod(clampf(t, 0.0, 0.9999) * cyc, 1.0) * float(nk - 1)
				var ii := mini(int(u), nk - 2)
				var fa := fk[ii]
				var fb := fk[ii + 1]
				if fb < fa:
					fb += period
				fr = clampi(int(fmod(lerpf(fa, fb, u - float(ii)), period) * float(tiles_x)), 0, tiles_x - 1)
			b[j + 3] = _s[i]
			b[j + 7] = _s[i + 1]
			b[j + 8] = col.r
			b[j + 9] = col.g
			b[j + 10] = col.b
			b[j + 11] = col.a
			b[j + 12] = float(fr) * du
			b[j + 13] = float(int(_s[i + 6])) * dv
			j += MM_STRIDE
		i += SN
	if draw:
		_b1 = b
		_show(1, _s.size() / SN)


## Het kleurverloop over het leven (col_life) als één rij doubles r, g, b, a per sleutel (dezelfde waarden als de JSON).
func _grad_flat(cfg: Dictionary) -> PackedFloat64Array:
	var gf: Variant = cfg.get("_gf")
	if gf is PackedFloat64Array:
		return gf
	var out := PackedFloat64Array()
	for c in cfg.col_life:
		out.append(float(c[0]))
		out.append(float(c[1]))
		out.append(float(c[2]))
		out.append(float(c[3]))
	cfg["_gf"] = out
	return out


func _step_sparks(delta: float, emit: bool) -> void:
	var cfg := _k_cfg
	var sd: float = delta * cfg.sim
	if emit and (cfg.looping or _kt < cfg.duration):
		_acc_k += cfg.rate * sd
		while _acc_k >= 1.0:
			_acc_k -= 1.0
			var d := Vector2.from_angle(randf() * TAU)
			var p: Vector2 = d * cfg.radius * sqrt(lerpf((1.0 - cfg.thick) * (1.0 - cfg.thick), 1.0, randf())) * cfg.hs * PX
			var v: Vector2 = d * randf_range(cfg.speed.x, cfg.speed.y) * cfg.hs * PX
			_k.append_array([p.x, p.y, v.x, v.y, 0.0, randf_range(cfg.life.x, cfg.life.y)])
	if emit:
		_kt += sd
		if cfg.looping and _kt >= cfg.duration:
			_kt -= cfg.duration
	var i := 0
	while i < _k.size():
		_k[i + 4] += sd
		if _k[i + 4] >= _k[i + 5]:
			var last := _k.size() - KN
			for f in KN:
				_k[i + f] = _k[last + f]
			_k.resize(last)
			continue
		var v := Vector2(_k[i + 2], _k[i + 3] + cfg.gravity * PX * sd)
		v = _damp(v, maxf(cfg.limit, 0.0) * PX, cfg.dampen, sd)
		_k[i + 2] = v.x
		_k[i + 3] = v.y
		_k[i] += v.x * sd
		_k[i + 1] += v.y * sd
		i += KN


## De drie systemen als MultiMesh, in de volgorde van UIParticle (hiërarchie): kristallen, Sparkle, Sparks [B]. Alleen
## opnieuw bij een andere instelling (use_unity): de buffers wisselen elk beeld zonder nieuwe tekenopdrachten (_fill).
func _draw() -> void:
	draw_calls = 0
	if _c_cfg.is_empty():
		return
	var cfgs := [_c_cfg, _s_cfg, _k_cfg]
	for i in 3:
		var cfg: Dictionary = cfgs[i]
		_mtex[i] = cfg.get("tex") if not cfg.is_empty() else null
		if _mtex[i] == null:
			continue
		_ensure(i, 0)
		draw_multimesh(_mm[i], _mtex[i])
		draw_calls += 1


## MultiMesh i met plek voor n deeltjes (groeit in machten van 2; de vaste delen van de rijen opnieuw: _pre).
func _ensure(i: int, n: int) -> void:
	var mm: MultiMesh = _mm[i]
	if mm == null:
		if _mm_quad == null:
			_mm_quad = ArrayMesh.new()
			var arr := []
			arr.resize(Mesh.ARRAY_MAX)
			arr[Mesh.ARRAY_VERTEX] = PackedVector2Array([Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5)])
			arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
			arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
			_mm_quad.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		mm = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_2D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = _mm_quad
		# de deeltjes bewegen buiten het eerste vak: een vaste grote AABB, anders kan de 2D-cull ze wegsnijden [A]
		mm.custom_aabb = AABB(Vector3(-8192.0, -8192.0, -1.0), Vector3(16384.0, 16384.0, 2.0))
		_mm[i] = mm
	if n <= _mcap[i]:
		return
	var cap := 16
	while cap < n:
		cap *= 2
	mm.instance_count = cap
	_mcap[i] = cap
	_mshown[i] = -1
	match i:
		0: _b0.resize(cap * MM_STRIDE)
		1: _b1.resize(cap * MM_STRIDE)
		_: _b2.resize(cap * MM_STRIDE)
	if i == 1:
		_sw = -1.0                              # Sparkle: vaste delen opnieuw invullen


## Buffers na de simulatie van dit beeld: dezelfde rechthoeken, draaiingen, kleuren en textuurvakken als de oude _draw.
## (Sparkle vult zijn buffer al in _step_sparkles, in dezelfde lus.)
func _fill() -> void:
	_fill_crystals()
	_fill_sparks()


func _show(i: int, n: int) -> void:
	var mm: MultiMesh = _mm[i]
	if mm == null:
		return
	if n > 0:
		RenderingServer.multimesh_set_buffer(mm.get_rid(), _b0 if i == 0 else (_b1 if i == 1 else _b2))
	if _mshown[i] != n:
		_mshown[i] = n
		mm.visible_instance_count = n


func _fill_crystals() -> void:
	var cc := _c_cfg
	var n := _c.size() if cc.get("tex") != null else 0
	_ensure(0, n)
	if n > 0:
		var b := _b0
		_b0 = PackedFloat32Array()          # b is nu de enige verwijzing: schrijven zonder kopie
		var sheet: Dictionary = cc.sheet
		var tiles: Array = sheet.get("tiles", [1, 1])
		var tx := int(tiles[0])
		var du := 1.0 / float(tiles[0])
		var dv := 1.0 / float(tiles[1])
		var v0 := float(int(sheet.get("row", 0))) * dv
		var fi := _frame_info(0, sheet)
		var sol: Array = cc.sol
		var j := 0
		for c in _c:
			var t: float = c.age / c.life
			var q: float = c.size * cc.hs * PX * _curve(sol, t)
			if max_px > 0.0:
				q = minf(q, max_px)
			var frame := (_frame_q(fi, t) + int(c.get("f0", 0))) % tx
			# draw_set_transform(p, -rot) en een rechthoek van q x q om het midden
			var r := -float(c.rot)
			var cs := cos(r) * q
			var sn := sin(r) * q
			var p: Vector2 = c.p
			var col: Color = c.col
			b[j] = cs
			b[j + 1] = -sn
			b[j + 2] = 0.0
			b[j + 3] = p.x
			b[j + 4] = sn
			b[j + 5] = cs
			b[j + 6] = 0.0
			b[j + 7] = p.y
			b[j + 8] = col.r
			b[j + 9] = col.g
			b[j + 10] = col.b
			b[j + 11] = col.a
			b[j + 12] = float(frame) * du
			b[j + 13] = v0
			b[j + 14] = du
			b[j + 15] = dv
			j += MM_STRIDE
		_b0 = b
	_show(0, n)


func _fill_sparks() -> void:
	var kc := _k_cfg
	if kc.is_empty():
		return
	var n := _k.size() / KN if kc.get("tex") != null else 0
	var grew := n > _mcap[2]
	_ensure(2, n)
	if n > 0:
		var b := _b2
		_b2 = PackedFloat32Array()
		if grew:
			for k in range(0, b.size(), MM_STRIDE):
				b[k + 1] = 0.0
				b[k + 2] = 0.0
				b[k + 4] = 0.0
				b[k + 6] = 0.0
				b[k + 12] = 0.0           # hele textuur (draw_texture_rect)
				b[k + 13] = 0.0
				b[k + 14] = 1.0
				b[k + 15] = 1.0
		var base: Color = kc.col_c
		var g: Array = kc.col_life
		var sol: Array = kc.sol
		var i := 0
		var j := 0
		var end := _k.size()
		while i < end:
			var t := _k[i + 4] / _k[i + 5]
			var w: float = kc.size.x * kc.hs * PX * _curve(sol, t)
			var col := _grad(g, t) * base
			b[j] = w
			b[j + 3] = _k[i]
			b[j + 5] = w
			b[j + 7] = _k[i + 1]
			b[j + 8] = col.r
			b[j + 9] = col.g
			b[j + 10] = col.b
			b[j + 11] = col.a
			i += KN
			j += MM_STRIDE
		_b2 = b
	_show(2, n)


## De vaste getallen van _frame voor een systeem (één keer per instelling): dezelfde sommen, minder opzoekwerk per deeltje.
func _frame_info(i: int, sheet: Dictionary) -> Array:
	var fi: Variant = sheet_cache.get(i)
	if fi is Array and is_same((fi as Array)[0], sheet):
		return fi
	var k: Array = (sheet.get("frame", {}) as Dictionary).get("k", []) if sheet.get("frame") is Dictionary else []
	var kd := PackedFloat64Array()
	for x in k:
		kd.append(float(x))
	var period := 1.0
	var step := 0.0
	if k.size() >= 2:
		step = float(k[1]) - float(k[0])
		for j in k.size() - 1:
			if float(k[j + 1]) < float(k[j]):
				period = float(k[j]) + step - float(k[j + 1])
				break
	var out := [sheet, kd, int((sheet.get("tiles", [1, 1]) as Array)[0]), float(sheet.get("cycles", 1.0)), period]
	sheet_cache[i] = out
	return out


## Zelfde uitkomst als _frame(sheet, t), met de getallen uit _frame_info.
static func _frame_q(fi: Array, t: float) -> int:
	var k: PackedFloat64Array = fi[1]
	var nk := k.size()
	if nk < 2:
		return 0
	var tiles_x: int = fi[2]
	var u := fmod(clampf(t, 0.0, 0.9999) * float(fi[3]), 1.0) * float(nk - 1)
	var i := mini(int(u), nk - 2)
	var a := k[i]
	var b := k[i + 1]
	var period: float = fi[4]
	if b < a:
		b += period
	var v := fmod(lerpf(a, b, u - float(i)), period)
	return clampi(int(v * float(tiles_x)), 0, tiles_x - 1)


## Voor de meter / tests: de levende deeltjes als psdump (eenheden, y omhoog, midden = 0).
func dump() -> Dictionary:
	var c := []
	for d in _c:
		c.append([d.p.x / PX, -d.p.y / PX, d.v.x / PX, -d.v.y / PX, d.age, d.life, d.size])
	var s := []
	for i in range(0, _s.size(), SN):
		s.append([_s[i] / PX, -_s[i + 1] / PX, _s[i + 2] / PX, -_s[i + 3] / PX, _s[i + 4], _s[i + 5]])
	var k := []
	for i in range(0, _k.size(), KN):
		k.append([_k[i] / PX, -_k[i + 1] / PX, _k[i + 2] / PX, -_k[i + 3] / PX, _k[i + 4], _k[i + 5]])
	return {"crystal": c, "sparkle": s, "sparks": k}
