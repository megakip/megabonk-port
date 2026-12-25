extends PanelContainer
## Een kader zoals de vensters van Megabonk: gekleurde vulling (Image "MyButtonOverlay") met de sierrand
## (Image "BorderWindow") erbovenop. Kinderen krijgen `pad` pixels binnenmarge.

var bg_color := Color("282e2a")
var border_sprite := "BorderWindow"
var pad := 0
var border_margin := 14
var shadow := false

const K := preload("res://scripts/ui/ui_kit.gd")


func _ready() -> void:
	# zelf tekenen; de standaard-paneelstijl uit
	var inner := maxi(pad, 0) + border_margin
	var empty := StyleBoxEmpty.new()
	empty.content_margin_left = inner
	empty.content_margin_right = inner
	empty.content_margin_top = inner
	empty.content_margin_bottom = inner
	add_theme_stylebox_override("panel", empty)
	mouse_filter = Control.MOUSE_FILTER_STOP


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	if shadow:
		var sh := K.tex("DropShadow")
		if sh:
			draw_texture_rect(sh, r.grow(40.0), false, Color(0, 0, 0, 0.5))
	var fill := K.sbox("MyButtonOverlay", 12, bg_color, true)
	draw_style_box(fill, r.grow(-4.0))
	var frame := K.sbox(border_sprite, border_margin, Color.WHITE, false)
	draw_style_box(frame, r)
