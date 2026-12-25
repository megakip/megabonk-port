extends Node
## Testscène voor het pauzemenu met veel items (Switch-melding 1.1): nepgegevens zoals scenes/ui/test_ui.tscn, het
## pauzemenu open, en een PNG. Controleert ook dat elk item-vakje binnen het Inventory-kader valt en boven "Shrine Logs".
##   godot --path . --resolution 1280x720 res://scripts/tools/pause_items_shot.tscn --quit-after 600 -- --no-save --items 24 --out <uit.png>
## Altijd met no_focus (override.cfg). Headless: alleen de controle, geen PNG.

const SHOT := preload("res://scripts/tools/shot.gd")
const K := preload("res://scripts/ui/ui_kit.gd")
const D := preload("res://scripts/ui/ui_data.gd")
const ITEMS := ["Anvil", "Beer", "Clover", "Key", "Battery", "Backpack", "Medkit", "Borgar", "Cactus", "Campfire",
	"Chonkplate", "Ghost", "Golden Glove", "Golden Ring", "Ice Cube", "Kevin", "Mirror", "Oats", "Scarf", "Skuleg",
	"Snek", "Wrench", "Za Warudo", "Beacon", "Bonker", "Cursed Doll", "Demon Blade", "Echo Shard", "Gas Mask",
	"Holy Book", "Moldy Cheese", "Pumpkin", "Spicy Meatball", "Spiky Shield", "Sucky Magnet", "Turbo Skates",
	"Turbo Socks", "TimeBracelet", "Speed Boi", "Giant Fork", "IceCrystal", "Lightning Orb"]


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var args := OS.get_cmdline_user_args()
	var n := 24
	var out := ""
	var i := args.find("--items")
	if i >= 0 and i + 1 < args.size():
		n = int(args[i + 1])
	i = args.find("--out")
	if i >= 0 and i + 1 < args.size():
		out = args[i + 1]
	var items := {}
	for k in mini(n, ITEMS.size()):
		items[ITEMS[k]] = 1 + k % 4
	D.fake = {
		"hp": 64.0, "max_hp": 120.0, "level": 12, "xp": 0.0, "gold": 428.0, "silver": 69, "kills": 1337,
		"stage_time": 600.0, "stage_timer": 142.0, "run_timer": 455.0,
		"weapons": K.inventory_entries({"WeaponFireStaff": 8, "WeaponSword": 3, "WeaponAura": 5}, "WeaponData"),
		"tomes": K.inventory_entries({"TomeDamage": 4, "TomeCooldown": 2, "TomeLuck": 7, "TomeXP": 1}, "TomeData"),
		"items": K.inventory_entries(items, "ItemData"),
		"stats": {"MaxHealth": 120.0, "DamageMultiplier": 1.45, "Luck": 0.21, "CritChance": 0.18},
	}
	var cam := Camera3D.new()
	add_child(cam)
	cam.current = true
	var ui: Node = (load("res://scenes/ui/ui.tscn") as PackedScene).instantiate()
	ui.set("_test_mode", true)
	add_child(ui)
	for f in 5:
		await get_tree().process_frame
	ui.call("toggle_pause_menu")
	for f in 10:
		await get_tree().process_frame
	_check(ui.get("pause_menu"), D.items().size())
	if out != "" and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		SHOT.image(get_viewport()).save_png(out)
		print("pause_items_shot: ", out)
	ui.call("resume_from_pause")
	D.fake = {}
	get_tree().quit()


## Elk item-vakje (60 x 60) binnen de rand van W_Inventory (Border) en boven de titel "Shrine Logs"; alles in beeld.
func _check(pm: Control, n_items: int) -> void:
	var ui: Dictionary = pm.get("_ui")
	var border: Control = ui.get("PauseUI/Main/Inventory/W_Inventory/Shadow/Border")
	var title: Control = ui.get("PauseUI/Main/Inventory/ShrineLog/ContentMask/Title")
	var box: Control = pm.get("_inv_box")
	var br := border.get_global_rect()
	var tr := title.get_global_rect()
	var screen := get_viewport().get_visible_rect()
	var cells := 0
	var bad := 0
	for c in box.get_children():
		if not (c is Control) or c.is_queued_for_deletion():
			continue
		var r := (c as Control).get_global_rect()
		cells += 1
		if not br.encloses(r) or r.end.y > tr.position.y:
			bad += 1
	# in beeld: met de schaal van de laag (canvas 1920 x 1080 op het venster)
	var on_screen := screen.encloses(border.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, border.size)) \
			and screen.encloses(title.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, title.size))
	print("pause_items_shot: items %d, vakjes %d, buiten het kader of over Shrine Logs %d, kader en titel in beeld %s; kader %s, titel %s, scherm %s" % [
		n_items, cells, bad, on_screen, br, tr, screen.size])
	print("pause_items_shot: %s" % ("OK" if bad == 0 and on_screen else "FOUT"))
