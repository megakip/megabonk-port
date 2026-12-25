extends RefCounted
## Beeld van de XP-orbs: prefab XpPickup [B] (fx/XpPickup.json, data/_components/XpVisuals). Geen bol maar één
## Unity-deeltje per orb: een billboard van 1 x 1 m (startSize 1 x schaal van het tier 1 / 1,25 / 1,5) met het pixel-
## kristal uit atlas02Custom (32 x 16 tegels, rij 12; frames 0 tot 6 over één lus, daarna weer van voor af
## aan; gemeten 0,617 s per lus), shader Archanor BasicGlow (_ExtraGlow 2,5, punt-filter met mipmaps), kleur = XpVisuals.c_low/c_mid/c_high/c_echo.
## Eén MultiMesh met precies het materiaal dat UnityFx voor deze prefab maakt; frame, kleur en maat per orb.
## Geen op- en neerzweven en geen draaiing: Pickup.animatePosition en animateRotation staan bij XP uit [B].
## [M] beeld_xp: de kleur van het tier komt alleen bij het maken van de orb op het deeltje (een orb die later door
## samensmelten groter wordt, wordt alleen groter en blijft lichtblauw); een echo-orb is paars.

const QUALITY := preload("res://scripts/core/quality.gd")

const FX_KEY := "XpPickup"
# LOW_END (plan30 D1/P3b): een vaste doos over de hele kaart op de MultiMesh, zodat Godot na elke multimesh_set_buffer de AABB
# niet opnieuw uitrekent (een lus over alle exemplaren). Alleen LOW_END: de doos verandert de sorteer-diepte van de doorzichtige
# kristallen tegenover andere doorzichtige dingen (pc: zoals eerst, de AABB uit de exemplaren).
const BIG_AABB := AABB(Vector3(-4000, -4000, -4000), Vector3(8000, 8000, 8000))
const LOOP := 0.617                # lus van het kristal [M] beeld_xp_tijd: 0,61-0,64 s (37 beelden); de export zegt 0,5 s (levensduur)
const FRAMES := 7.0                # frame = floor(frameOverTime(leeftijd/lus) x 32) = floor(7 x leeftijd/lus): frames 0-6, elk ~0,088 s [B] [M]
const SHEET_COLS := 32
const SHEET_ROW := 12              # Texture Sheet Animation: Single Row, rij 12 (van boven) [B]

static var _mat: Material = null


## Het materiaal van het deeltje, gemaakt door UnityFx uit de export (zelfde shader, blend, filter, ExtraGlow en tegels).
static func material() -> Material:
	if _mat == null:
		_mat = material_of(FX_KEY)
	return _mat


static var _mats := {}


## Hetzelfde voor een ander prefab met één billboard-deeltje (MoneyFlying, SilverFlying: pickups.gd munten).
static func material_of(key: String) -> Material:
	if _mats.has(key):
		return _mats[key]
	var path := UnityFx.path_of(key)
	var d: Variant = Data.json_copy(path) if path != "" else null
	if not (d is Dictionary):
		return null
	var root: Dictionary = d["root"]
	var r: Dictionary = root["renderer"]
	var m: Material = UnityFx._draw_material((r["materials"] as Array)[0], r, 0, root["ps"])
	_mats[key] = m
	return m


## Texture Sheet Animation van dat prefab: [rij, aantal beelden in één lus] (frameOverTime gaat lineair van 0 tot de
## laatste waarde; beelden = laatste waarde x 32 kolommen) [B] export.
static func sheet_of(key: String) -> Array:
	var path := UnityFx.path_of(key)
	var d: Variant = Data.json_copy(path) if path != "" else null
	if not (d is Dictionary):
		return [0, 1.0]
	var ts: Dictionary = ((d as Dictionary)["root"]["ps"] as Dictionary).get("texture_sheet", {})
	var fr: Variant = ts.get("frame", 0.0)
	var last := float((fr as Dictionary)["k"][-1]) if fr is Dictionary else float(fr)
	var cols := int((ts.get("tiles", [SHEET_COLS, 1]) as Array)[0])
	return [int(ts.get("row", 0)), maxf(1.0, roundf(last * cols))]


## Frame van het blad voor rij `row` met `frames` beelden per lus (LOOP), voor een deeltje van deze leeftijd.
static func frame_of(row: int, frames: float, age: float) -> float:
	var a := fposmod(age, LOOP) / LOOP
	return float(row * SHEET_COLS) + floorf(clampf(a * frames, 0.0, frames - 0.001))


## MultiMesh voor `count` orbs: positie, maat, kleur (sRGB) en frame (CUSTOM.z) per exemplaar.
static func make_multimesh(count: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	var q := QuadMesh.new()
	q.size = Vector2.ONE
	mm.mesh = q
	if QUALITY.low_end():
		mm.custom_aabb = BIG_AABB
	mm.instance_count = count
	mm.visible_instance_count = 0
	return mm


## Frame van het blad voor een orb van deze leeftijd (s): de lus van 0,5 s.
static func frame_index(age: float) -> float:
	var a := fposmod(age, LOOP) / LOOP
	return float(SHEET_ROW * SHEET_COLS) + floorf(clampf(a * FRAMES, 0.0, FRAMES - 0.001))


## Tijd (s) tot frame_index(age) het volgende beeld geeft: de grens van het huidige beeld in de lus (pickups.gd tekent
## een orb pas dan opnieuw). Zelfde rekenstappen als frame_index; nooit negatief.
static func frame_left(age: float) -> float:
	var a := fposmod(age, LOOP) / LOOP
	var k := floorf(clampf(a * FRAMES, 0.0, FRAMES - 0.001))
	return maxf(((k + 1.0) / FRAMES - a) * LOOP, 0.0)
