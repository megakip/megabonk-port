extends Control
## InventoryOverlay van de EncounterWindows (level-up en andere keuzevensters): links het venster "Inventory" met
## Weapons / Tomes / Items, rechts "Stats". Plek, maat en lettertypes uit de UI-dump spel_levelup2 (MbMeter, scenario
## beeld_pauze), canvas GameUI, pad GameUI/EncounterWindows/InventoryOverlay [M]:
##   W_Inventory (0, 295,5, 548 x 489): Weapons-vakjes op (49, 455,5), Tomes op (49, 595,5), Items op (49, 735,5)
##   W_Stats (1) (1507, 113, 413 x 854): stat-regels vanaf (1546, 222)
## Het Items-raster groeit mee (GridLayoutGroup: vakjes 60, tussenruimte 5, 7 per rij; ContentSizeFitter) en het hele
## venster blijft in het midden: met 10 items (2 rijen) 614 hoog op y 233, rijen op 673 en 738 [M] spel_microwave. Vroeger
## bleef het 489 hoog en hingen de items eronder (megakip 17-10, melding 06).
## Vakjes en regels zoals in het pauzemenu (stats_panel.gd: slot_row, stat_list).

const D := preload("res://scripts/ui/ui_data.gd")
const SP := preload("res://scripts/ui/stats_panel.gd")
const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const DUMP := "spel_levelup2"
const P := "GameUI/EncounterWindows/InventoryOverlay"
const P_INV := P + "/W_Inventory/Shadow/Border/Background/WindowLayers/Content"
const P_STATS := P + "/W_Stats (1)/Shadow/Border/Background/WindowLayers/Content"
const ITEM_COLS := 7
const ITEM_ROW := 65.0                   # 60 + 5 [M] spel_microwave
## onderdelen die met het Items-raster mee groeien [M] (spel_levelup2 tegen spel_microwave: allemaal + 125 bij 2 rijen)
const GROW := [P + "/W_Inventory", P + "/W_Inventory/Shadow", P + "/W_Inventory/Shadow/Border",
	P + "/W_Inventory/Shadow/Border/Background", P + "/W_Inventory/Shadow/Border/Background/WindowLayers", P_INV,
	P_INV + "/ItemsContainerItems", P_INV + "/ItemsContainerItems/ItemGrid"]

var _slots: Control
var _stats: Control
var _slot_text := {}
var _stat_text := {}
var _grow: Array = []                    # [Control, hoogte uit de dump]
var _inv_window: Control
var _inv_y := 0.0
var _slots_sig := "-"                    # wat de vakjes nu tonen (zie refresh)
var _stat_list: Control                  # de statlijst (SP.stat_list), één keer gebouwd


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dump := UNITY_UI.load_dump(DUMP)
	var made := UNITY_UI.build(dump, "GameUI", self, func(path: String) -> bool:
		if not (path == "GameUI" or path == "GameUI/EncounterWindows" or path == P or path.begins_with(P + "/")):
			return true
		return path.contains("/ItemGrid/") or path.begins_with(P_STATS + "/Stats/StatsContent/"))
	for k in made:
		(made[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for p in GROW:
		var c: Control = made.get(p)
		if c:
			_grow.append([c, c.size.y])
	_inv_window = made.get(P + "/W_Inventory")
	if _inv_window:
		_inv_y = _inv_window.position.y
	for cv in dump.get("canvases", []):
		for n in cv.get("nodes", []):
			if str(n.path).ends_with("/ItemGrid/ItemContainer(Clone)/T_Level") and _slot_text.is_empty():
				_slot_text = n.get("text", {})
			if str(n.path).ends_with("/StatEntry(Clone)/t_stat") and _stat_text.is_empty():
				_stat_text = n.get("text", {})
	_slots = Control.new()
	_slots.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_slots)
	_stats = Control.new()
	_stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stats.position = Vector2(1546, 222)
	add_child(_stats)


## Inhoud bijwerken (bij het openen van een venster: kist, level-up, shrine, Microwave). De vakjes worden alleen opnieuw
## gebouwd als wapens, tomes, items of open plekken veranderden; de statlijst wordt één keer gebouwd en daarna zet
## SP.update_stat_list alleen de getallen (de rijen liggen vast). Zelfde beeld als een verse bouw (test_overlay_equiv.gd).
func refresh() -> void:
	var inv := D.inv()
	var wopen := 2
	var topen := 2
	if D.fake.is_empty() and inv:
		if inv.has_method("weapon_slots"):
			wopen = int(inv.call("weapon_slots"))
		if inv.has_method("tome_slots"):
			topen = int(inv.call("tome_slots"))
	var weapons: Array = D.weapons()
	var tomes: Array = D.tomes()
	var items: Array = D.items()
	var sig := "%s|%s|%s|%d|%d" % [_sig(weapons), _sig(tomes), _sig(items), wopen, topen]
	if sig != _slots_sig:
		_slots_sig = sig
		for c in _slots.get_children():
			c.queue_free()
		var rows := ceili(float(items.size()) / ITEM_COLS)
		var grow := rows * ITEM_ROW - (5.0 if rows > 0 else 0.0)
		for g in _grow:
			(g[0] as Control).size.y = float(g[1]) + grow
		if _inv_window:
			_inv_window.position.y = _inv_y - grow * 0.5
		var dy := -grow * 0.5
		SP.slot_row(_slots, Vector2(49, 455.5 + dy), weapons, 4, wopen, _slot_text, true)
		SP.slot_row(_slots, Vector2(49, 595.5 + dy), tomes, 4, topen, _slot_text, true)
		for r in rows:
			SP.slot_row(_slots, Vector2(49, 735.5 + dy + ITEM_ROW * r), items.slice(r * ITEM_COLS, (r + 1) * ITEM_COLS), 0, 99,
				_slot_text, false, ITEM_COLS, 0.251, true)          # ook "x1" [M] spel_microwave, megakips foto 08
	if not SP.update_stat_list(_stat_list):
		for c in _stats.get_children():
			c.queue_free()
		_stat_list = SP.stat_list(_stat_text)
		_stats.add_child(_stat_list)


## Vingerafdruk van een rij vakjes: wat slot_row tekent (id, level, aantal, icoon).
static func _sig(entries: Array) -> String:
	var s := ""
	for e in entries:
		var ic: Variant = e.get("icon")
		s += "%s:%d:%d:%s," % [e.get("id", ""), int(e.get("level", 0)), int(e.get("amount", 1)),
			str((ic as Object).get_instance_id()) if ic is Object else str(ic)]
	return s
