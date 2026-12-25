extends Node
## De rand en de statuskleur van de speler (PlayerRenderer, C/_global/PlayerRenderer.c) [B]:
## - Schild: shieldActive = schild > 0, bekeken in OnInventoryInit, OnDamage (A_TakeDamage; niet tijdens de rode flits)
##   en OnHeal (A_Heal: de schild-lading in de tik en elke gewone heal). Verandert hij, dan RefreshPlayerOutlines: aan =
##   Outline op het GameObject van renderer (GetComponentInChildren<SkinnedMeshRenderer>), kleur shieldColor
##   (0; 0,918; 1; 0,4), breedte 6, OutlineVisible; uit = Outline uit. Kleuren uit D/_components/PlayerRenderer/
##   Renderer @15445 (de PlayerRenderer van level2/Player).
##   Megabonks Outline.Awake neemt alleen de Renderer van dat GameObject (GetComponent, niet de kinderen): de staf van Fox,
##   het zwaard van Sir Oofie of het skateboard van Calcium (MeshRenderers) krijgen geen rand; het hoverboard van Tony zit
##   in zijn skinned mesh en wel. LoadSmoothNormals zet uv4 van skinned meshes op 0, dus de vulling schuift langs de gewone
##   normaal (geen gladgestreken normalen zoals bij interact_outline.gd).
##   Masker en vulling zijn twee extra materialen in de lijst van de renderer (OnEnable erbij, OnDisable eraf). De rode
##   flits (OnDamage: sharedMaterial = damageFlash, ResetMaterial: de lijst van daarvoor terug) haalt ze dus 0,15 s weg;
##   dat doet _in_mats na.
## - Statuskleur (OnStatusEffectAdded/Removed -> RefreshStatusEffectColor): Freeze colorFreeze, anders Slow colorMud, anders
##   Bleed rood (1, 0, 0, 1), alle drie _IridescenceSize 0,18; anders Poison/BossPoison poisonColor met 0,5; anders
##   colorNothing (alfa 0: niets). Tekent shaders/mb_player_iridescence.gdshader als laag over het lichaam. Ook deze kleur
##   zit op de spelermaterialen en is tijdens de rode flits weg.
##   Alleen zichtbaar op een vlak waarvan het skin-materiaal een emissie-textuur heeft: SetSkin zet _EmissionMap op de
##   kopie van m_player_preset en MK Toon zet dan _MK_EMISSION_MAP aan of uit (TextureProperty.SetValue: keyword = textuur
##   != null) [B]. De build heeft de iridescence-variant alleen mét _MK_EMISSION en _MK_EMISSION_MAP; zonder die map kiest
##   Unity een variant zonder iridescence [A]. Gemeten: Cl4nk (emissie) kleurt cyaan/bruin/rood/paars, TonyMcZoom (geen
##   emissie) blijft gewoon [M] beeld_schild, beeld_schild_cl4nk. Met emissie: Cl4nk, Sir Chadwell en het lijf van Bush
##   (behalve hun ghost-skins); alle andere personages kleuren dus nooit.
## De hoed (hatOutline) kent de namaak nog niet.
## Preload dit script (geen class_name; headless runs kennen nieuwe class_names niet).

const MASK_SHADER := preload("res://shaders/mb_interact_outline_mask.gdshader")
const FILL_SHADER := preload("res://shaders/mb_interact_outline_fill.gdshader")
const STATUS_SHADER := preload("res://shaders/mb_player_iridescence.gdshader")
const SHIELD_COLOR := Color(0.0, 0.9176470637321472, 1.0, 0.4000000059604645)        # shieldColor [B]
const COLOR_FREEZE := Color(0.3537735939025879, 0.9791539907455444, 1.0, 1.0)        # colorFreeze [B]
const COLOR_MUD := Color(0.40392157435417175, 0.29019609093666077, 0.21176470816135406, 0.9372549057006836)   # colorMud [B]
const COLOR_BLEED := Color(1.0, 0.0, 0.0, 1.0)                                       # vaste kleur in de code [B]
const POISON_COLOR := Color(1.0, 0.0, 0.9798178672790527, 0.4000000059604645)        # poisonColor [B]
const COLOR_NOTHING := Color(0.0, 0.0, 0.0, 0.0)                                     # colorNothing [B]
const SIZE_STATUS := 0.18                     # iridescenceSize 0x3e3851ec [B]
const SIZE_POISON := 0.5                      # 0x3f000000 [B]
const SIZE_PRESET := 0.18                     # m_player_preset _IridescenceSize (ook de beginwaarde) [B]
const SMOOTHNESS := 0.5                       # m_player_preset _IridescenceSmoothness [B]
const OUTLINE_WIDTH := 6.0                    # RefreshPlayerOutlines: OutlineWidth 6 [B]
const PRIO_MASK := 100                        # Custom/Outline Mask: Transparent+100 [B]
const PRIO_FILL := 110                        # Custom/Outline Fill: Transparent+110 [B]
const PRIO_STATUS := -128                     # hoort bij het lichaam (ondoorzichtig): vóór al het doorzichtige werk

var _health: Node = null
var _main: MeshInstance3D = null              # renderer: de eerste zichtbare skinned mesh
var _outline: MeshInstance3D = null           # masker + vulling
var _status: MeshInstance3D = null            # statuskleur
var _status_mats: Array[ShaderMaterial] = []   # alleen de vlakken die kunnen kleuren (skin met emissie-textuur)
var _shield_active := false                   # shieldActive (ctor: false)
var _enabled := false                         # Outline-component aan
var _in_mats := false                         # masker en vulling staan in de materiaallijst van de renderer
var _before_flash_in_mats := false            # beforeDamageFlashMaterials
var _flashing := false
var _status_key := ""                         # de laatst gezette tak van RefreshStatusEffectColor
var _status_color := COLOR_NOTHING


## renderer = player_renderer.gd (meshes), player = de speler (health).
func setup(renderer: Node, player: Node) -> void:
	_health = player.get("health") if player else null
	for m in renderer.get("meshes"):
		var mi := m as MeshInstance3D
		if mi != null and mi.mesh != null and mi.skin != null and mi.visible:
			_main = mi
			break
	if _main == null:
		return                                # geen skinned mesh (elk personage heeft er één): geen rand
	_outline = _overlay("_shield_outline")
	_outline.material_override = _outline_material()
	_status = _overlay("_status_color")
	for i in _main.mesh.get_surface_count():
		var body := _main.get_active_material(i)
		var mat := _status_material(body)
		if _has_emission_map(body):
			_status_mats.append(mat)            # de andere vlakken houden colorNothing (alfa 0)
		_status.set_surface_override_material(i, mat)
	if _status_mats.is_empty():
		_status.free()                          # dit personage kleurt nooit
		_status = null
	if _health:
		if _health.has_signal("shield_healed"):
			_health.shield_healed.connect(on_heal)
	Events.player_healed.connect(_on_player_healed)
	on_inventory_init()
	if _status != null:
		_refresh_status_color()
	_update_visible()


func _exit_tree() -> void:
	if Events.player_healed.is_connected(_on_player_healed):
		Events.player_healed.disconnect(_on_player_healed)


## Een kopie van de hoofdmesh die met hetzelfde skelet meebeweegt.
func _overlay(nm: String) -> MeshInstance3D:
	var o := MeshInstance3D.new()
	o.name = nm
	o.mesh = _main.mesh
	o.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	o.layers = _main.layers
	o.skin = _main.skin
	o.visible = false
	_main.add_child(o)
	if not _main.skeleton.is_empty():
		var sk := _main.get_node_or_null(_main.skeleton)
		if sk:
			o.skeleton = o.get_path_to(sk)
	return o


func _outline_material() -> ShaderMaterial:
	var fill := ShaderMaterial.new()
	fill.shader = FILL_SHADER
	fill.set_shader_parameter("outline_color", SHIELD_COLOR)
	fill.set_shader_parameter("outline_width", OUTLINE_WIDTH)
	fill.render_priority = PRIO_FILL
	var mask := ShaderMaterial.new()
	mask.shader = MASK_SHADER
	mask.render_priority = PRIO_MASK
	mask.next_pass = fill
	return mask


## De statuslaag neemt textuur en knip-waarde van het lichaam over (mb_toon.gdshader).
func _status_material(body: Material) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = STATUS_SHADER
	m.render_priority = PRIO_STATUS
	m.set_shader_parameter("iridescence_size", SIZE_PRESET)
	m.set_shader_parameter("iridescence_smoothness", SMOOTHNESS)
	m.set_shader_parameter("iridescence_color", COLOR_NOTHING)
	if body is ShaderMaterial:
		for p in ["albedo_tex", "albedo_color", "alpha_cutoff", "uv_scale", "uv_offset"]:
			var v: Variant = (body as ShaderMaterial).get_shader_parameter(p)
			if v != null:
				m.set_shader_parameter(p, v)
	return m


## Heeft het skin-materiaal van dit vlak een emissie-textuur (mb_toon.gdshader emission_tex)? Zie de kop: alleen dan
## bestaat in het origineel de shader-variant met iridescence.
static func _has_emission_map(body: Material) -> bool:
	return body is ShaderMaterial and (body as ShaderMaterial).get_shader_parameter("emission_tex") != null


## OnInventoryInit (en de kern van OnDamage/OnHeal): shieldActive = schild > 0; bij een wissel RefreshPlayerOutlines.
func on_inventory_init() -> void:
	if _main == null or not is_instance_valid(_health):
		return
	var on := float(_health.get("shield")) > 0.0
	if on == _shield_active:
		return
	_shield_active = on
	_refresh_player_outlines()


## OnDamage: player_renderer.gd roept dit aan vóór de rode flits (en niet als de flits al loopt) [B].
func on_damage() -> void:
	on_inventory_init()


## OnHeal (A_Heal) [B].
func on_heal() -> void:
	on_inventory_init()


func _on_player_healed(_amount: float) -> void:
	on_heal()


## RefreshPlayerOutlines: Outline aan of uit. OnEnable zet masker en vulling achteraan de huidige materiaallijst,
## OnDisable haalt ze eruit; aan wat al aan staat verandert niets [B].
func _refresh_player_outlines() -> void:
	if _shield_active == _enabled:
		return
	_enabled = _shield_active
	_in_mats = _enabled
	_update_visible()


## OnDamage: sharedMaterial = damageFlash (alleen het flitsmateriaal), de lijst van daarvoor bewaard [B].
func flash_begin() -> void:
	_flashing = true
	_before_flash_in_mats = _in_mats
	_in_mats = false
	_update_visible()


## ResetMaterial: sharedMaterials = beforeDamageFlashMaterials [B].
func flash_end() -> void:
	if not _flashing:
		return
	_flashing = false
	_in_mats = _before_flash_in_mats
	_update_visible()


## RefreshStatusEffectColor komt na elk A_StatusEffectAdded/Removed; de namaak houdt statussen bij als eindtijden
## (player_health.gd statuses), dus hier per beeld kijken welke tak geldt en alleen bij een wissel zetten.
func _process(_delta: float) -> void:
	if _status != null:
		_refresh_status_color()


func _refresh_status_color() -> void:
	var key := "nothing"
	if is_instance_valid(_health) and _health.has_method("has_status"):
		if _health.has_status("Freeze"):
			key = "Freeze"
		elif _health.has_status("Slow"):
			key = "Slow"
		elif _health.has_status("Bleed"):
			key = "Bleed"
		elif _health.has_status("Poison") or _health.has_status("BossPoison"):
			key = "Poison"
	if key == _status_key:
		return
	_status_key = key
	var size := -1.0                          # "nothing" laat de grootte staan [B]
	match key:
		"Freeze":
			_status_color = COLOR_FREEZE
			size = SIZE_STATUS
		"Slow":
			_status_color = COLOR_MUD
			size = SIZE_STATUS
		"Bleed":
			_status_color = COLOR_BLEED
			size = SIZE_STATUS
		"Poison":
			_status_color = POISON_COLOR
			size = SIZE_POISON
		_:
			_status_color = COLOR_NOTHING
	for m in _status_mats:
		m.set_shader_parameter("iridescence_color", _status_color)
		if size >= 0.0:
			m.set_shader_parameter("iridescence_size", size)
	_update_visible()


func _update_visible() -> void:
	if _outline:
		_outline.visible = _in_mats
	if _status:
		_status.visible = not _flashing and _status_color.a > 0.0


## Voor tests: staat de schildrand / welke statuskleur.
func outline_visible() -> bool:
	return _outline != null and _outline.visible


func status_key() -> String:
	return _status_key
