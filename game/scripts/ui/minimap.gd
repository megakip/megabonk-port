extends Control
## De minimap van de HUD, zoals MinimapCamera in het origineel [M] (re/meter, scenario beeld_hoofdmenu,
## shot-cam): orthografisch met orthographicSize 110 (220 m hoog in beeld), RenderTexture 256 x 256, cullingMask
## 16384 (alleen Unity-laag 14 "Minimap": de minimap-pictogrammen en de hoogtekaart MinimapMesh), zwarte achtergrond,
## 1000 m boven de speler, euler (90, yaw van de spelerscamera, 0) (instelling minimap_rotation 1 = meedraaien).
## In Godot: een SubViewport met een eigen Camera3D die alleen render-laag 20 ziet. ObjectPlacer zet de pictogrammen
## (mb_layer 14) op die laag en map.gd een kopie van de tegelmesh met de hoogtekleur (shaders/mb_minimap_height).
## De spelerscamera ziet laag 20 niet. De cirkel (256Circle als masker in het origineel) is een shader.
## Instelling minimap_rotation (autoload Settings): 1 = DynamicOrientation (draait met de camera mee), 0 =
## StaticOrientation (vaste staticRotation; [A] noorden = Unity +Z boven) [B] C/Assets/Scripts/Camera/MinimapCamera.c
## (Update: cfGameSettings + 0x2C = minimap_rotation). De pijl van de speler draait in beide gevallen met de camera.

const LAYER_BIT := 1 << 19          # Godot render-laag 20 = Unity-laag 14 "Minimap"
const ORTHO_HALF := 110.0           # MinimapCamera.orthographicSize [M]
const HEIGHT := 1000.0              # boven de speler [M]
const AMBIENT := Color(0.745, 0.745, 0.745)

const MASK_SHADER := """
shader_type canvas_item;
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	COLOR = vec4(c.rgb, c.a * step(distance(UV, vec2(0.5)), 0.5));
}
"""

const ICON_MESH := "res://assets/mb/meshes/Quad @10210.obj"
const ICON_MAT := "res://assets/mb/materials/sharedassets2.assets/m_player @41.tres"
const ICON_SCALE := 20.0
const MINIMAP_ICONS := preload("res://scripts/ui/minimap_icons.gd")
const QUALITY := preload("res://scripts/core/quality.gd")

var _vp: SubViewport
var _cam: Camera3D
var _player_icon: Node3D             # MinimapIcon van de speler-prefab (pijl, m_player, 20 x 20 m plat)
var _yaw := 0.0                      # yaw van de minimap in Unity-graden (voor de rand, MinimapUi.OnRotationUpdated)
var _every := 1                      # elk n-de beeld tekenen (Quality "minimap_every"; pc 1 = elk beeld)
var _frame := 0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vp = SubViewport.new()
	_vp.size = Vector2i(256, 256)
	_every = maxi(1, int(QUALITY.value("minimap_every", 1)))
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if _every == 1 else SubViewport.UPDATE_ONCE
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	add_child(_vp)
	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = ORTHO_HALF * 2.0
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
	_vp.add_child(_cam)
	var tex := TextureRect.new()
	tex.texture = _vp.get_texture()
	tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex.stretch_mode = TextureRect.STRETCH_SCALE
	tex.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = MASK_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh
	tex.material = mat
	add_child(tex)
	# MinimapIcon: pictogrammen met dat script plat en met het noorden mee (scripts/ui/minimap_icons.gd)
	var icons: Node = MINIMAP_ICONS.new()
	icons.set("minimap", self)
	add_child(icons)


func _process(_delta: float) -> void:
	var main := get_viewport().get_camera_3d()
	if main == null or main == _cam:
		return
	if _every > 1:
		# zwakke hardware: de minimap (een tweede 3D-beeld) niet elk beeld tekenen
		_frame += 1
		if _frame % _every != 0:
			return
		_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	main.cull_mask &= ~LAYER_BIT            # de pictogrammen zijn alleen voor de minimap
	var target: Vector3 = main.global_position
	if Run.stage != null and Run.stage.get("player") is Node3D:
		target = (Run.stage.player as Node3D).global_position
	var fwd := -main.global_basis.z
	fwd.y = 0.0
	if fwd.length() < 0.01:
		fwd = Vector3.FORWARD
	_update_player_icon(target, fwd.normalized())
	var pos := target + Vector3(0, HEIGHT, 0)
	_cam.global_position = pos
	var up := fwd.normalized()
	if int(Settings.get_value("minimap_rotation")) == 0:
		up = Vector3(0, 0, 1)                 # Unity +Z (vooruit) = Godot +Z door de X-spiegeling [A]
	_cam.look_at(pos + Vector3.DOWN, up)
	# Unity-yaw: van +Z naar +X (Unity +X = Godot -X)
	_yaw = rad_to_deg(atan2(-up.x, up.z))


## De draaiing van de minimap in Unity-graden (0 = noorden boven).
func orientation_yaw() -> float:
	return _yaw


## De pijl van de speler: het pictogram uit de speler-prefab (level2/Player > MinimapIcon: Quad @10210, m_player,
## schaal 20, plat), op de plek van de speler en gedraaid met de camera mee (de minimap draait ook mee, dus de pijl
## wijst omhoog zoals in het origineel). Niet via Player.tscn zelf: die prefab mist een mesh.
func _update_player_icon(pos: Vector3, fwd: Vector3) -> void:
	if _player_icon == null:
		if Run.stage == null or not ResourceLoader.exists(ICON_MESH) or not ResourceLoader.exists(ICON_MAT):
			return
		var mi := MeshInstance3D.new()
		mi.name = "PlayerMinimapIcon"
		mi.mesh = load(ICON_MESH)
		mi.material_override = load(ICON_MAT)
		mi.layers = LAYER_BIT
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		Run.stage.add_child(mi)
		_player_icon = mi
	if not is_instance_valid(_player_icon):
		_player_icon = null
		return
	var yaw := atan2(-fwd.x, -fwd.z)
	var flat := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -PI * 0.5)
	_player_icon.global_transform = Transform3D(flat.scaled(Vector3(ICON_SCALE, ICON_SCALE, ICON_SCALE)), pos + Vector3(0, 0.5, 0))
