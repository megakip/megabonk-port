extends CanvasLayer
## DebugUI van het origineel (AlwaysManagers/AlwaysUI/Canvas/Debug, klasse DebugUI) [B]: tot drie regels tekst linksonder
## (VerticalLayoutGroup, uitlijning linksonder, 10 links en 10 onder; RobotoMono 24, wit), boven alle andere UI en ook
## in het hoofdmenu en het pauzemenu. Aan met Game > Debug FPS / Debug Speed / Debug RAM (debug_fps, debug_speed,
## debug_ram; het origineel leest ze bij het starten en bij elke wijziging); een regel die uit staat is verborgen en
## kost niets. Gemaakt door Settings (autoload) en dus overal aanwezig.
##   FPS: {n}            elke 0,25 s: beelden / echte tijd [B] UpdateFps
##   SPD: {x,x}          elke 0,1 s: gemiddelde van de laatste 2 metingen van de horizontale snelheid van de speler,
##                       "SPD: 0" zonder speler [B] SampleSpeed
##   RAM: {n} MB ({p}%)  elke 0,5 s: gereserveerd geheugen in MB en als deel van het werkgeheugen van het apparaat
##                       (16000 MB als dat niet te lezen is) [B] SampleRam
## [O] lettertype: RobotoMono is niet uitgepakt; NotoSansMono Condensed (ook een mono-font) staat ervoor. Een zwarte
## schaduw erbij omdat de tekst over het spel ligt. [A] Unity telt bij RAM alles wat Unity reserveert
## (Profiler.GetTotalReservedMemoryLong); hier: het geheugen van het proces (Linux/Android: VmRSS uit /proc/self/status),
## anders wat Godot zelf telt (statisch geheugen, alleen in debug-builds) plus video-geheugen (textuur + buffers; op de
## Switch deelt de GPU het werkgeheugen), anders het gebruikte werkgeheugen van het hele apparaat.

const K := preload("res://scripts/ui/ui_kit.gd")
const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const FONT := "NotoSansMono_Condensed-Medium SDF"
const FONT_SIZE := 24
const PAD_LEFT := 10.0                 # VerticalLayoutGroup.padding.left
const PAD_BOTTOM := 10.0               # VerticalLayoutGroup.padding.bottom
const FPS_INTERVAL := 0.25             # DebugUI.fpsUpdateInterval
const SPEED_INTERVAL := 0.1            # DebugUI.sampleSpeedInterval
const RAM_INTERVAL := 0.5              # DebugUI.sampleRamInterval
const FALLBACK_RAM_MB := 16000.0       # SampleRam: SystemInfo.GetPhysicalMemoryMB < 1
const MB := 1.0 / 1048576.0

const SETTINGS := ["debug_fps", "debug_speed", "debug_ram"]

var t_fps: Label
var t_speed: Label
var t_ram: Label
var ram_source := ""             # waar het getal van komt (voor het logboek en de tests)

var _root: Control
var _box: VBoxContainer
var _font: Font
var _fps_timer := 0.0
var _frames := 0
var _speed_timer := 0.0
var _speed_samples: Array[float] = [0.0, 0.0]
var _speed_index := 0
var _ram_timer := 0.0
var _last_us := 0


func _ready() -> void:
	layer = 120                           # boven het pauzemenu (30) en de rest; AlwaysUI van het origineel
	process_mode = Node.PROCESS_MODE_ALWAYS
	_root = Control.new()
	_root.name = "Root"
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_box = VBoxContainer.new()
	_box.name = "Debug"
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_theme_constant_override("separation", 0)
	_box.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_box.offset_left = PAD_LEFT
	_box.offset_bottom = -PAD_BOTTOM
	_root.add_child(_box)
	t_fps = _line("T_Fps", "FPS: 123")
	t_speed = _line("T_Speed", "SPD: 0")
	t_ram = _line("T_RAM", "RAM: 0 MB (0%)")
	get_viewport().size_changed.connect(_rescale)
	_rescale()
	Settings.setting_changed.connect(_on_setting_changed)
	_last_us = Time.get_ticks_usec()
	for n in SETTINGS:
		_apply(n)
	_update_processing()


func _line(node_name: String, txt: String) -> Label:
	var l := Label.new()
	l.name = node_name
	l.text = txt
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", FONT_SIZE)
	l.add_theme_color_override("font_color", Color.WHITE)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	l.add_theme_constant_override("shadow_offset_x", 1)
	l.add_theme_constant_override("shadow_offset_y", 1)
	l.visible = false
	_box.add_child(l)
	return l


func _rescale() -> void:
	_root.size = K.scale_layer(self, get_viewport())


func _on_setting_changed(n: String, _v: Variant, _o: Variant) -> void:
	if n in SETTINGS:
		_apply(n)
		_update_processing()


## DebugUI.OnSettingUpdated: de regel aan of uit (GameObject.SetActive(waarde == 1)); aan = meteen een eerste meting.
func _apply(setting_name: String) -> void:
	var on := int(Settings.get_value(setting_name)) == 1
	if on and _font == null:
		# pas bij de eerste regel die aan gaat: de atlas van de font inlezen kost een moment
		_font = UNITY_UI.font(FONT)
		for l in [t_fps, t_speed, t_ram]:
			(l as Label).add_theme_font_override("font", _font)
	match setting_name:
		"debug_fps":
			t_fps.visible = on
			_fps_timer = 0.0
			_frames = 0
			if on:
				t_fps.text = "FPS: 0"
		"debug_speed":
			t_speed.visible = on
			if on:
				_sample_speed()
		"debug_ram":
			t_ram.visible = on
			if on:
				_sample_ram()


func _update_processing() -> void:
	var any := t_fps.visible or t_speed.visible or t_ram.visible
	set_process(any)
	_root.visible = any
	_last_us = Time.get_ticks_usec()


func _process(_delta: float) -> void:
	# echte tijd (Time.unscaledDeltaTime): ook tijdens pauze en bij een andere tijdschaal
	var now := Time.get_ticks_usec()
	var dt := float(now - _last_us) / 1.0e6
	_last_us = now
	if t_fps.visible:
		_fps_timer += dt
		_frames += 1
		if _fps_timer >= FPS_INTERVAL:
			t_fps.text = "FPS: %d" % roundi(float(_frames) / _fps_timer)
			_fps_timer = 0.0
			_frames = 0
	if t_speed.visible:
		_speed_timer += dt
		if _speed_timer >= SPEED_INTERVAL:
			_speed_timer = fmod(_speed_timer, SPEED_INTERVAL)
			_sample_speed()
	if t_ram.visible:
		_ram_timer += dt
		if _ram_timer >= RAM_INTERVAL:
			_ram_timer = fmod(_ram_timer, RAM_INTERVAL)
			_sample_ram()


## DebugUI.SampleSpeed: PlayerMovement.GetSpeedHorizontal in een ring van 2 metingen, het gemiddelde met één decimaal.
func _sample_speed() -> void:
	var p: Node = Run.stage.get("player") if Run.stage != null and is_instance_valid(Run.stage) else null
	if p == null or not is_instance_valid(p) or not p.has_method("get_speed_horizontal"):
		t_speed.text = "SPD: 0"
		return
	_speed_samples[_speed_index % _speed_samples.size()] = float(p.call("get_speed_horizontal"))
	_speed_index += 1
	var sum := 0.0
	for s in _speed_samples:
		sum += s
	t_speed.text = "SPD: %.1f" % (sum / _speed_samples.size())


## DebugUI.SampleRam: "RAM: {0:N0} MB ({1:N0}%)".
func _sample_ram() -> void:
	var mb := ram_mb()
	var phys: float = float(OS.get_memory_info().get("physical", 0)) * MB
	if phys < 1.0:
		phys = FALLBACK_RAM_MB
	t_ram.text = "RAM: %s MB (%s%%)" % [_n0(mb), _n0(mb / phys * 100.0)]


## Het geheugen in MB (zie boven voor de bronnen); `ram_source` zegt welke. Eerste keer ook in het logboek.
func ram_mb() -> float:
	var bytes := 0.0
	var src := ""
	var rss := _process_rss_bytes()
	if rss > 0.0:
		bytes = rss
		src = "VmRSS"
	else:
		var video := float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)) \
				+ float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED))
		var static_mem := float(OS.get_static_memory_usage())
		if static_mem > 0.0:
			bytes = static_mem + video
			src = "static+video"
		else:
			var mi := OS.get_memory_info()
			var used := float(mi.get("physical", 0)) - float(mi.get("available", 0))
			if float(mi.get("physical", 0)) > 0.0 and float(mi.get("available", 0)) >= 0.0 and used > 0.0:
				bytes = used
				src = "system"
			else:
				bytes = video
				src = "video"
	if src != ram_source:
		ram_source = src
		print("[debug-overlay] RAM source: %s (%.0f MB)" % [src, bytes * MB])
	return bytes * MB


## Linux/Android: VmRSS (kB) uit /proc/self/status; 0 waar dat niet bestaat (Windows, de lader).
static func _process_rss_bytes() -> float:
	if not FileAccess.file_exists("/proc/self/status"):
		return 0.0
	var f := FileAccess.open("/proc/self/status", FileAccess.READ)
	if f == null:
		return 0.0
	while not f.eof_reached():
		var line := f.get_line()
		if line.begins_with("VmRSS:"):
			return float(line.get_slice(":", 1).strip_edges().get_slice(" ", 0).to_int()) * 1024.0
	return 0.0


## .NET "N0": afgerond, met een komma per duizendtal ("1,234").
static func _n0(v: float) -> String:
	var s := str(roundi(v))
	var neg := s.begins_with("-")
	if neg:
		s = s.substr(1)
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if neg else "") + s + out
