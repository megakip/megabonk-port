class_name UnityConv
## Omrekenen van Unity-waarden naar Godot.
## Unity is linkshandig, Godot rechtshandig. AssetStudio spiegelt de X-as bij het exporteren van meshes (OBJ/FBX),
## dus alles wordt gespiegeld in X: positie (x,y,z) -> (-x,y,z), draaiing (x,y,z,w) -> (x,-y,-z,w).
## Gevolg: Unity's "vooruit" (+Z) blijft +Z in Godot. Gebruik forward() in plaats van -basis.z.


static func pos(v: Variant) -> Vector3:
	if typeof(v) != TYPE_DICTIONARY:
		return Vector3.ZERO
	return Vector3(-float(v.get("x", 0.0)), float(v.get("y", 0.0)), float(v.get("z", 0.0)))


static func vec(v: Variant) -> Vector3:
	return pos(v)


static func scale(v: Variant) -> Vector3:
	if typeof(v) != TYPE_DICTIONARY:
		return Vector3.ONE
	return Vector3(float(v.get("x", 1.0)), float(v.get("y", 1.0)), float(v.get("z", 1.0)))


static func rot(q: Variant) -> Quaternion:
	if typeof(q) != TYPE_DICTIONARY:
		return Quaternion.IDENTITY
	return Quaternion(float(q.get("x", 0.0)), -float(q.get("y", 0.0)), -float(q.get("z", 0.0)), float(q.get("w", 1.0))).normalized()


## Unity-euler in graden (zoals rendererRotationOffset) naar een Godot-basis. Unity draait in de volgorde Z, X, Y.
static func euler_deg(v: Variant) -> Basis:
	var e := Vector3(float(v.get("x", 0.0)), float(v.get("y", 0.0)), float(v.get("z", 0.0))) if typeof(v) == TYPE_DICTIONARY else Vector3.ZERO
	var qx := Quaternion(Vector3.RIGHT, deg_to_rad(e.x))
	var qy := Quaternion(Vector3.UP, deg_to_rad(e.y))
	var qz := Quaternion(Vector3.BACK, deg_to_rad(e.z))
	var uq := qy * qx * qz        # Unity: q = qy * qx * qz
	return Basis(Quaternion(uq.x, -uq.y, -uq.z, uq.w).normalized())


## Kijkrichting (Unity +Z) van een Unity-euler in graden, in Godot-assen. Unity: Quaternion.Euler = Ry · Rx · Rz, dus
## vooruit = (sin y · cos x, −sin x, cos y · cos x); de z-draaiing verandert de kijkrichting niet. Daarna x gespiegeld.
static func euler_forward(e: Vector3) -> Vector3:
	var x := deg_to_rad(e.x)
	var y := deg_to_rad(e.y)
	return Vector3(-sin(y) * cos(x), -sin(x), cos(y) * cos(x)).normalized()


## De lucht van een stage zoals het origineel hem tekent: de gemeten cubemap assets/mb/textures/sky/<StageData>.png
## (re/meter/sky_naar_godot.py) als achtergrond. Geeft false als er geen meting is (achtergrond blijft dan).
static func apply_sky(env: Environment, stage_name: String) -> bool:
	var path := "res://assets/mb/textures/sky/%s.png" % stage_name
	if not ResourceLoader.exists(path):
		return false
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/mb_sky.gdshader")
	mat.set_shader_parameter("sky_tex", load(path))
	var sky := Sky.new()
	sky.sky_material = mat
	sky.radiance_size = Sky.RADIANCE_SIZE_32       # geen weerspiegelingen of luchtlicht nodig: omgevingslicht is een kleur
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	return true


## Het licht voor de toon-shaders (shaders/mb_toon*.gdshader: MK Toon rekent het licht zelf uit, unshaded): de richting
## waarin de zon schijnt (Godot-assen), kleur x sterkte (_LightColor0) en het platte omgevingslicht
## (RenderSettings.ambientLight, ambientMode Flat).
static func set_light(forward: Vector3, color: Color, energy: float, ambient: Color) -> void:
	RenderingServer.global_shader_parameter_set("mb_light_dir", -forward.normalized())
	RenderingServer.global_shader_parameter_set("mb_light_color", color)
	RenderingServer.global_shader_parameter_set("mb_light_energy", energy)
	RenderingServer.global_shader_parameter_set("mb_ambient_color", ambient)
	ambient_color = ambient


## De laatste waarde van mb_ambient_color uit set_light (null = nog niet gezet: de waarde uit project.godot). Voor wie
## hem nodig heeft: RenderingServer.global_shader_parameter_get is alleen voor de editor (vraagt op de render-thread,
## geeft op de Switch een ERROR-regel in het logboek) [M] logboek 19-10.
static var ambient_color: Variant = null


## Nabewerking zoals het spel (PostProcess-profielen PP en PPMenu, PPController met de standaard video-instellingen
## bloom 1, ambient_occlusion 1, motion_blur 0; CFVideoSettings-ctor) [B]:
##   Bloom: intensity 1, threshold 1, soft knee 0,5, diffusion 7, fastMode -> Godot-glow additief vanaf 1,0 [A]
##   AmbientOcclusion: Multi Scale Volumetric, intensity 0,7, thickness 3,46; in forward-rendering over het hele beeld
##   -> Godot-SSAO met light_affect 1 [A]
##   Motion blur: standaard uit. Vignet: alleen in het spel (add_vignette).
static func apply_post(env: Environment) -> void:
	env.glow_enabled = true
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.glow_hdr_threshold = 1.0
	env.glow_intensity = 0.54            # PPv2: intensiteit = 2^(intensity / 10 - 1) = 2^-0,9 bij intensity 1 [B]
	env.glow_strength = 1.0
	env.glow_bloom = 0.0
	env.glow_normalized = true
	for i in 7:
		env.set_glow_level(i, 1.0 if i < 6 else 0.0)
	env.ssao_enabled = true
	env.ssao_intensity = 1.4
	env.ssao_radius = 1.0
	env.ssao_power = 1.5
	env.ssao_light_affect = 1.0


## Het vignet van het spel-profiel als laag tussen het 3D-beeld en de HUD (shaders/mb_vignette.gdshader).
static func add_vignette(parent: Node) -> void:
	var layer := CanvasLayer.new()
	layer.name = "Vignette"
	layer.layer = -1
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/mb_vignette.gdshader")
	rect.material = mat
	layer.add_child(rect)
	parent.add_child(layer)


## Vooruit in Unity-zin (+Z van het object).
static func forward(b: Basis) -> Vector3:
	return b.z


static func color(c: Variant, fallback := Color.WHITE) -> Color:
	if typeof(c) != TYPE_DICTIONARY:
		return fallback
	return Color(float(c.get("r", 1.0)), float(c.get("g", 1.0)), float(c.get("b", 1.0)), float(c.get("a", 1.0)))


## Basis.looking_at zonder de waarschuwing "Target and up vectors are colinear" (op de Switch schrijft de lader elke
## logregel naar de SD-kaart: de doodcamera recht boven de speler gaf er 1081). Precies dezelfde uitkomst als Godot 4.7:
## langs de up-as neemt Godot als x-as up.get_any_perpendicular() (kruis met RIGHT als |x| de kleinste is, anders UP,
## genormaliseerd, en daarna nog eens genormaliseerd) [M] 600 van 600 bit-gelijk; anders gewoon Basis.looking_at.
static func looking_at(target: Vector3, up := Vector3.UP, use_model_front := false) -> Basis:
	var z := target.normalized()
	if not use_model_front:
		z = -z
	if target.is_zero_approx() or up.is_zero_approx() or not up.cross(z).is_zero_approx():
		return Basis.looking_at(target, up, use_model_front)
	var x := up.cross(Vector3.RIGHT if absf(up.x) <= absf(up.y) and absf(up.x) <= absf(up.z) else Vector3.UP).normalized()
	x = x.normalized()
	return Basis(x, z.cross(x), z)
