extends Control
## De volledige kaart (FullMap en FullMapUi in het origineel, GameUI/Map) [B] C/_global/FullMap.c,
## C/Assets/Scripts/UI/InGame/FullMap/FullMapUi.c.
## - Een eigen camera recht boven de kaart die alleen de minimaplaag ziet (MapCamera): RenderTexture MapTexture
##   1024 x 1024, orthographicSize = MapInfo.mapSize.x / 2 (300 bij 600 m), pos (0, 1000, 0), euler (90, 0, 0) (noorden
##   boven), zwarte achtergrond, cullingMask 16384 [M] beeld_kaart (shot_debug). In Godot: een SubViewport die alleen
##   render-laag 20 ziet, net als minimap.gd; hij tekent alleen als er een kaart open is.
## - Mist over wat de speler nog niet zag: textuur 64 x 64 (R8, bilineair, begint op 0). Elke natuurkundetik
##   (QueueRevealFog): is de speler 1 m of meer verplaatst, dan telt het vakje onder hem als bezocht. Is er een kaart
##   open (mapsOpen > 0), dan maakt RevealFog elk nieuw vakje vrij in een cirkel van ceil(64 x 110 / mapSize) vakjes:
##   waarde (1 - (d / r)^5) x 255, nooit omlaag. Niet bij de uitdaging Blind. [B]
## - Shader Unlit/MapWithFog (materiaal MapFogOfWar) [B] re/shaders/Unlit_MapWithFog: ruis NoiseNew schuift
##   met _FogSpeed (0,015; 0,0075), mistkleur = ruis x 0,1 + _FogColor, beeld = mix(mistkleur, kaart, mist), dan
##   mix(beeld, _FogColor, (1 - mist) x 0,92). Gemeten kleuren in de mist 5..24 (sRGB) kloppen met _FogColor en
##   NoiseNew als sRGB [M].
## Twee weergaven gebruiken dezelfde camera en mist: het kaartvenster in het pauzemenu (PauseUI/W_Map, pause_menu.gd)
## en dit overlay. Tab (actie map_overlay = MapOverlay) vasthouden tijdens het spelen toont Map/FullMapUi (750 x 750,
## links) met de randletters N/S/W/E, en Map/W_Stats (rechts); los = weg, en in pauze ook weg (FullMap.Update) [B].
## Plekken van het overlay uit de RectTransforms in level2 [B] (Tab vasthouden kan de meter niet; zie beeld_kaart),
## W_Stats uit de dump spel_kaart_tab [M].

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const SP := preload("res://scripts/ui/stats_panel.gd")
const QUALITY := preload("res://scripts/core/quality.gd")   # Switch: kaartcamera in de pauze één keer tekenen

const LAYER_BIT := 1 << 19               # Godot render-laag 20 = Unity-laag 14 "Minimap" (zoals minimap.gd)
const RT_SIZE := 1024                    # MapTexture [M]
const CAM_HEIGHT := 1000.0               # MapCamera pos y [M]
const AMBIENT := Color(0.745, 0.745, 0.745)
const DEFAULT_WORLD := 600.0             # MapInfo.mapSize.x van een tegelkaart (15 x 40 m) [M] osize 300
const TEXTURE_SIZE := 64                 # FullMap.textureSize (ctor) [B]
const REVEAL_RADIUS := 110.0             # FullMap.revealRadius (ctor) [B]
const MIN_MOVE := 1.0                    # QueueRevealFog: pas na 1 m [B]
const FOG_COLOR := Color(0.018868, 0.015975, 0.013083)   # MapFogOfWar _FogColor (sRGB) [B]
const FOG_INTENSITY := 0.92              # _FogIntensity [B]
const FOG_SPEED := Vector2(0.015, 0.0075)  # _FogSpeed [B]
const NOISE_TEX := "res://assets/mb/textures/NoiseNew @1380.png"   # _FogNoise [B]

const DUMP_TAB := "spel_kaart_tab"       # Map/W_Stats [M]
const DUMP_WIN := "spel_kaart"           # PauseUI/W_Map: tekststijl van N/S/W/E en de rand [M]
const P_STATS := "Map/W_Stats"
const P_STATS_CONTENT := P_STATS + "/Shadow/Border/Background/WindowLayers/Content/Stats/StatsContent"
const P_CORDS := "PauseUI/W_Map/Cords"
## Map/FullMapUi: anker (0, 0,5), pivot (0, 0,5), pos (25, -50), 750 x 750 -> links 25, midden y 590 [B]
const MAP_RECT := Rect2(25, 215, 750, 750)
## Border: sizeDelta (16, 16) rond FullMapUi; N/S/W/E 170,54 x 64,6 ten opzichte van de rand [B]:
## N anker (0,5, 1) pos (0, 28) bovenkant, S anker (0,5, 0) pos (0, -31) onderkant, W/E anker (0, 0,5) pos -83 / 679.
const BORDER_GROW := 8.0
const LETTER_SIZE := Vector2(170.54, 64.6)

const FOG_SHADER := """
shader_type canvas_item;
// Unlit/MapWithFog (re/shaders/Unlit_MapWithFog/s0p0_pass_ps_b0003.txt). Unity-uv: v omhoog.
uniform sampler2D fog_tex : filter_linear, repeat_disable;
uniform sampler2D noise_tex : source_color, filter_linear, repeat_enable;
uniform vec3 fog_color;          // lineair
uniform float fog_intensity;
uniform vec2 fog_speed;

void fragment() {
	vec2 uv = vec2(UV.x, 1.0 - UV.y);
	vec3 map = texture(TEXTURE, UV).rgb;
	vec2 nuv = uv + fog_speed * TIME;
	float noise = texture(noise_tex, vec2(nuv.x, 1.0 - nuv.y)).r;
	vec3 fc = noise * 0.1 + fog_color;
	float fog = texture(fog_tex, uv).r;           // rij 0 = zuiden, zoals de textuur van FullMap
	vec3 c = mix(fc, map, fog);
	COLOR = vec4(mix(c, fog_color, (1.0 - fog) * fog_intensity), 1.0);
}
"""

var _vp: SubViewport
var _cam: Camera3D
var _mat: ShaderMaterial
var _fog_tex: ImageTexture
var _pixels := PackedByteArray()          # FullMap.pixels (R), rij 0 = zuiden
var _fully := PackedByteArray()           # fullyRevealed
var _visited := PackedByteArray()         # visitedCords
var _queued := {}                         # revealedIndices
var _last_pos := Vector3.ZERO             # Unity-zin
var _world := DEFAULT_WORLD
var _ready_map := false
var _reveal_every := -1                  # map_reveal_every (U-beeld): -1 = nog niet bepaald
var _reveal_n := 0
var _blind := false
var _maps_open := 0

var _overlay: Control                     # Map/FullMapUi + Map/W_Stats
var _stats_box: Control
var _stat_text := {}
var _hold := 0                            # meter: overlay zoveel beelden aan (Tab vasthouden kan de meter niet)
var _stat_list: Control                   # de statlijst van W_Stats (SP.stat_list), één keer gebouwd
var _vp_paused := false                   # de kaartcamera tekende één keer voor een stilstaand spel (_update_vp_mode)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("full_map")
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_camera()
	_init_fog()
	_build_overlay()


# ---------------------------------------------------------------- camera en mist

func _build_camera() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(RT_SIZE, RT_SIZE)
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	add_child(_vp)
	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = DEFAULT_WORLD
	_cam.near = 0.3
	_cam.far = 9999.0
	_cam.cull_mask = LAYER_BIT
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = AMBIENT
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	_cam.environment = env
	# recht omlaag, Unity +Z (noorden) boven; beeld-rechts = Godot -X = Unity +X (oosten)
	_cam.transform = Transform3D(Basis(Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0)), Vector3(0, CAM_HEIGHT, 0))
	_vp.add_child(_cam)
	var sh := Shader.new()
	sh.code = FOG_SHADER
	_mat = ShaderMaterial.new()
	_mat.shader = sh
	var fc := FOG_COLOR.srgb_to_linear()
	_mat.set_shader_parameter("fog_color", Vector3(fc.r, fc.g, fc.b))
	_mat.set_shader_parameter("fog_intensity", FOG_INTENSITY)
	_mat.set_shader_parameter("fog_speed", FOG_SPEED)
	if ResourceLoader.exists(NOISE_TEX):
		_mat.set_shader_parameter("noise_tex", load(NOISE_TEX))


## FullMap.InitFogTexture: alles mist (0).
func _init_fog() -> void:
	var n := TEXTURE_SIZE * TEXTURE_SIZE
	_pixels.resize(n)
	_pixels.fill(0)
	_fully.resize(n)
	_fully.fill(0)
	_visited.resize(n)
	_visited.fill(0)
	_queued.clear()
	_fog_tex = ImageTexture.create_from_image(Image.create_from_data(TEXTURE_SIZE, TEXTURE_SIZE, false, Image.FORMAT_R8, _pixels))
	_mat.set_shader_parameter("fog_tex", _fog_tex)


## FullMap.OnGenerationComplete: camera en mist voor de kaart van deze stage (mapSize uit MapInfo).
func _setup_map() -> void:
	_ready_map = true
	var map: Variant = Run.stage.get("map") if Run.stage and is_instance_valid(Run.stage) else null
	if map is Object and (map as Object).has_method("map_info"):
		var size: Variant = (map as Object).call("map_info").get("mapSize")
		if size is Vector3 and (size as Vector3).x > 1.0:
			_world = (size as Vector3).x
	_cam.size = _world                     # Godot: hele hoogte = 2 x orthographicSize
	_blind = _has_challenge_modifier("blind")
	_init_fog()


static func _has_challenge_modifier(internal_name: String) -> bool:
	if Run.challenge == "":
		return false
	var ch := Data.so("ChallengeData", Run.challenge)
	for mref in ch.get("challengeModifiers", []):
		if str(Data.ref(mref).get("internalName", "")) == internal_name:
			return true
	return false


func _player() -> Node3D:
	if not Run.in_run or Run.stage == null or not is_instance_valid(Run.stage):
		return null
	var p: Variant = Run.stage.get("player")
	return p as Node3D if p is Node3D and is_instance_valid(p) else null


## FullMap.FixedUpdate (draait ook in pauze): vakje van de speler in de wachtrij, en vrijmaken als er een kaart open is.
func _physics_process(_delta: float) -> void:
	# LOW_END (U-beeld 24-10) [A]: de mist-onthulling (QueueRevealFog: een vakje na 1 m lopen) om de _reveal_every-de tik; de speler
	# loopt 0,2 m per tik, dus het vakje komt hooguit 2 tikken (0,04 s) later. Pc: elke tik. Sleutel map_reveal_every.
	if _reveal_every < 0:
		_reveal_every = maxi(1, int(QUALITY.value("map_reveal_every", 3 if QUALITY.low_end() else 1)))
	if _reveal_every > 1:
		_reveal_n += 1
		if _reveal_n % _reveal_every != 0:
			return
	var p := _player()
	if p == null:
		return
	if not _ready_map:
		_setup_map()
	if _blind:
		return
	var g := p.global_position
	queue_reveal(Vector3(-g.x, g.y, g.z))
	if _maps_open > 0:
		reveal()


## FullMap.QueueRevealFog(worldPos) in Unity-zin (x = -Godot x).
func queue_reveal(wp: Vector3) -> void:
	if wp.distance_to(_last_pos) < MIN_MOVE:
		return
	_last_pos = wp
	var half := _world * 0.5
	if wp.x < -half or wp.x > half or wp.z < -half or wp.z > half:
		return
	var ts := TEXTURE_SIZE
	var item := int((half + wp.z) / _world * ts) * ts + int((half + wp.x) / _world * ts)
	if item < 0 or item >= ts * ts:
		return
	if _visited[item] == 0:
		_visited[item] = 1
		_queued[item] = true


## FullMap.RevealFog: elke vakje in de wachtrij maakt een cirkel vrij; daarna de textuur bijwerken.
func reveal() -> void:
	if _queued.is_empty():
		return
	var ts := TEXTURE_SIZE
	var r := int(ceil(float(ts) * (REVEAL_RADIUS / _world)))
	var changed := false
	for idx: int in _queued:
		var cx := idx % ts
		var cy := int(idx / ts)
		for dx in range(-r, r + 1):
			for dy in range(-r, r + 1):
				var x := dx + cx
				var y := cy + dy
				if x < 0 or y < 0 or x >= ts or y >= ts:
					continue
				var i := y * ts + x
				var d2 := dx * dx + dy * dy
				if _fully[i] != 0 or d2 > r * r:
					continue
				var e := pow(clampf(sqrt(float(d2)) / float(r), 0.0, 1.0), 5.0)   # Easing.InPower(t, 5)
				if e < 0.01:
					e = 0.0
				var b := int((1.0 - e) * 255.0)
				if _pixels[i] < b:
					_pixels[i] = b
					changed = true
					if b == 255:
						_fully[i] = 1
	_queued.clear()
	if changed:
		_fog_tex.update(Image.create_from_data(ts, ts, false, Image.FORMAT_R8, _pixels))


## FullMapUi.OnEnable/OnDisable -> FullMap.OnMapToggle: mapsOpen +1/-1. De camera tekent alleen met een kaart open.
func map_toggle(on: bool) -> void:
	_maps_open = maxi(_maps_open + (1 if on else -1), 0)
	_vp_paused = false
	_update_vp_mode()


## Tekenstand van de kaartcamera (1024 x 1024). Alleen Switch (LOW_END) [A]: zolang het spel stilstaat (kaartvenster in
## het pauzemenu) beweegt er op laag 20 niets, dus één keer tekenen bij het openen (UPDATE_ONCE) in plaats van elk beeld.
## Wat met TIME in een shader zou bewegen staat dan stil, daarom niet op de pc. De mist zit in de canvas-shader van
## MapRender en loopt gewoon door.
func _update_vp_mode() -> void:
	if _maps_open <= 0:
		_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	elif MyTime.paused and QUALITY.low_end():
		if not _vp_paused:
			_vp_paused = true
			_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	else:
		_vp_paused = false
		_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS


func maps_open() -> int:
	return _maps_open


## Een MapRender: het camerabeeld met de mist-shader, voor FullMapUi (dit overlay en het kaartvenster in de pauze).
func make_display() -> TextureRect:
	var tr := TextureRect.new()
	tr.name = "MapRender"
	tr.texture = _vp.get_texture()
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST     # MapTexture m_FilterMode 0 (Point) [B]
	tr.material = _mat
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return tr


# ---------------------------------------------------------------- overlay (Tab vasthouden)

func _build_overlay() -> void:
	_overlay = Control.new()
	_overlay.name = "Map"
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.visible = false
	add_child(_overlay)
	# Map/FullMapUi met MapRender en Border (BorderOnlyWithShadow2) met N/S/W/E; stijl uit het kaartvenster
	var win := UNITY_UI.load_dump(DUMP_WIN)
	var cords := _node(win, P_CORDS)
	var b := Rect2(MAP_RECT.position - Vector2.ONE * BORDER_GROW, MAP_RECT.size + Vector2.ONE * BORDER_GROW * 2.0)
	var mid := b.size * 0.5
	var nodes: Array = [{"path": "", "x": MAP_RECT.position.x, "y": MAP_RECT.position.y, "w": MAP_RECT.size.x, "h": MAP_RECT.size.y}]
	var border := {"path": "Border", "x": b.position.x, "y": b.position.y, "w": b.size.x, "h": b.size.y}
	if cords.has("image"):
		border["image"] = cords.image
	nodes.append(border)
	var letters := {"N": Vector2(mid.x - LETTER_SIZE.x * 0.5, -28.0), "S": Vector2(mid.x - LETTER_SIZE.x * 0.5, b.size.y + 31.0 - LETTER_SIZE.y),
		"W": Vector2(-83.0, mid.y - LETTER_SIZE.y * 0.5), "E": Vector2(679.0, mid.y - LETTER_SIZE.y * 0.5)}
	for k: String in letters:
		var t: Dictionary = _node(win, P_CORDS + "/" + k).get("text", {})
		if t.is_empty():
			continue
		var at: Vector2 = b.position + letters[k]
		nodes.append({"path": "Border/" + k, "x": at.x, "y": at.y, "w": LETTER_SIZE.x, "h": LETTER_SIZE.y, "text": t})
	var made := UNITY_UI.build_template(nodes, _overlay)
	var fmu: Control = made.get("", null)
	if fmu:
		fmu.name = "FullMapUi"
		var disp := make_display()
		disp.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		fmu.add_child(disp)
		fmu.move_child(disp, 0)
	# Map/W_Stats: het statvenster rechts, zoals in het pauzemenu
	var tab := UNITY_UI.load_dump(DUMP_TAB)
	var ui := UNITY_UI.build(tab, "GameUI", _overlay, func(path: String) -> bool:
		if path == "Map":
			return false
		return not path.begins_with(P_STATS) or path.begins_with(P_STATS_CONTENT + "/"))
	_stat_text = _node(tab, P_STATS_CONTENT + "/StatEntry(Clone)/t_stat").get("text", {})
	var sc := _node(tab, P_STATS_CONTENT)
	_stats_box = Control.new()
	_stats_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stats_box.position = Vector2(float(sc.get("x", 1526)) + 20.0, float(sc.get("y", 202)) + 20.0)
	var map_node: Control = ui.get("Map", _overlay)
	map_node.add_child(_stats_box)


static func _node(dump: Dictionary, path: String) -> Dictionary:
	for cv in dump.get("canvases", []):
		for n in cv.get("nodes", []):
			if n.path == path:
				return n
	return {}


## FullMap.Update: zolang Tab (MapOverlay) is ingedrukt en het spel niet gepauzeerd is, staan FullMapUi en W_Stats
## aan; anders uit. Zonder speler (PlayerStats.HasStats) verandert er niets.
func _process(_delta: float) -> void:
	if _maps_open > 0 and (MyTime.paused and QUALITY.low_end()) != _vp_paused:
		_update_vp_mode()                     # pauze aan of uit terwijl een kaart open is
	if _hold > 0:
		_hold -= 1
		return
	if _player() == null:
		return
	var want := Input.is_action_pressed("map_overlay") and not MyTime.paused
	if want != _overlay.visible:
		set_overlay(want)


func set_overlay(on: bool) -> void:
	if on == _overlay.visible:
		return
	_overlay.visible = on
	if on and not SP.update_stat_list(_stat_list):
		# de statlijst één keer bouwen; daarna zet update_stat_list alleen de getallen (zelfde tekst als een verse lijst)
		for c in _stats_box.get_children():
			c.queue_free()
		_stat_list = SP.stat_list(_stat_text)
		_stats_box.add_child(_stat_list)
	map_toggle(on)


func overlay_visible() -> bool:
	return _overlay.visible


## Meter (activate Map/FullMapUi): het overlay een paar beelden aan, alsof Tab is ingedrukt.
func meter_hold(frames: int) -> void:
	_hold = frames
	set_overlay(true)
