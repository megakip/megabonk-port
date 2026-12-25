extends Node
## EffectManager.OnItemAdded (C/_global/EffectManager.c) [B]: bij elk item dat erbij komt (kist TAKE, Shady Guy, ...)
## komt het prefab ChestItem op speler + omhoog x 1,5: het item-icoon met het aantal ernaast (ChestItem.Set: tekst wit,
## rood bij een negatief aantal) en het geluid ChestTake (AudioSource 0,3, RandomSfx toonhoogte 0,94-1,06, volume
## +-0,1; ChestDiscard bij een negatief aantal) [B] _hierarchy/sharedassets2.assets/ChestItem, data/_components.
## Beweging en vervagen: FadeWorldUi [B]: schaal begint op 0,1 x en volgt elk beeld lerp(schaal, gewenst, dt x 10),
## gewenst begint op 4 en zakt naar 3 (dt x 3); plek += richting x snelheid x dt, snelheid 8 -> 0,02 (dt x 6), richting =
## vooruit + willekeurig in een bol; na startFadeoutTime 0,8 s vervagen in 0,6 s, dan weg.
## Maat en plek [M] megakips video 17-10 (t = 22,5-23,3 s, Oats): het icoon 0,31 x de spelerhoogte, het aantal ("1") rechts
## ernaast, het midden net boven de kruin. De namaak toonde niets en speelde ChestTake op 1,0 bij de knop.

const SFX := preload("res://scripts/audio/sfx.gd")
const K := preload("res://scripts/ui/ui_kit.gd")
const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const UP := 1.55                   # boven de spelerplek (m): midden van het icoon op kruinhoogte [M] video t = 22,6 s
const ICON := 1.15 / 3.0           # breedte van het icoon (m) bij schaal 1; eindschaal 3 -> ~0,33 x de speler [M]
const FADE_START := 0.8            # startFadeoutTime van GetItemAudio [B]
const FADE_TIME := 0.6             # fadeTime [B]


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Events.item_added.connect(_on_item_added)


func _on_item_added(item_id: String) -> void:
	var p := get_parent() as Node3D
	if p == null or not p.is_inside_tree():
		return
	var info := ItemRegistry.offer(item_id)
	var root := _Popup.new()
	root.top_level = true
	root.process_mode = Node.PROCESS_MODE_ALWAYS
	p.get_parent().add_child(root)
	root.global_transform = Transform3D(Basis(), p.global_position + Vector3.UP * UP)
	var spr := Sprite3D.new()
	spr.texture = K.icon(info.get("icon", ""))
	spr.pixel_size = ICON / float(maxi(spr.texture.get_width(), 1)) if spr.texture else 0.01
	spr.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	spr.shaded = false
	spr.no_depth_test = true
	spr.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	root.add_child(spr)
	var lab := Label3D.new()
	lab.text = "1"
	lab.font = UNITY_UI.font("alagard SDF")
	lab.font_size = 64
	lab.pixel_size = ICON * 0.9 / 64.0     # het aantal ~0,6 x de hoogte van het icoon [M] video
	lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	lab.offset = Vector2(ICON * 0.62 / lab.pixel_size, 0.0)
	lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lab.no_depth_test = true
	lab.outline_size = 8
	root.add_child(lab)
	SFX.play_lin("ChestTake", 0.3 + randf_range(-0.1, 0.1), 1.0, 0.06, 0.0)
	var rnd := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1))
	if rnd.length() > 1.0:
		rnd = rnd.normalized() * randf()
	var cam := get_viewport().get_camera_3d()
	var fwd := -cam.global_basis.z if cam else Vector3.FORWARD
	root.parts = [spr, lab]
	root.dir = (fwd + rnd) * 0.3          # [A] zo dat het icoon ~0,3 x de spelerhoogte wegdrijft, zoals in de video
	root.scale = Vector3.ONE * 0.1


## FadeWorldUi.Update [B] (zie boven).
class _Popup:
	extends Node3D
	var parts: Array = []
	var dir := Vector3.ZERO
	var t := 0.0
	var s := 0.1
	var desired := 4.0
	var speed := 8.0

	func _process(dt: float) -> void:
		t += dt
		global_position += dir * speed * dt
		speed = lerpf(speed, 0.02, clampf(dt * 6.0, 0.0, 1.0))
		s = lerpf(s, desired, clampf(dt * 10.0, 0.0, 1.0))
		desired = lerpf(desired, 3.0, clampf(dt * 3.0, 0.0, 1.0))
		scale = Vector3.ONE * s
		var a := 1.0 if t < 0.8 else clampf(1.0 - (t - 0.8) / 0.6, 0.0, 1.0)   # startFadeoutTime 0,8, fadeTime 0,6 [B]
		for n in parts:
			(n as GeometryInstance3D).set("modulate", Color(1, 1, 1, a))
		if t >= 1.4:
			queue_free()
