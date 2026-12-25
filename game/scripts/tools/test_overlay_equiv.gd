## Headless toets: de InventoryOverlay van de keuzevensters (kist, level-up, shrine, Microwave) bouwt zijn statlijst
## één keer en zet daarna alleen de getallen; de vakjes bouwt hij alleen opnieuw als wapens, tomes of items veranderen.
## Deze toets bewijst dat dat hetzelfde beeld geeft: na elke wijziging is elke rij (naam, waarde, plek) en elk vakje
## (plek, icoon, tekst) gelijk aan een verse InventoryOverlay die net gebouwd is.
##  1  nepgegevens (zoals test_ui): verse bouw = bijgewerkte overlay
##  2  een item erbij (twee rijen items), een wapen een level hoger
##  3  andere stats (Luck, Armor, MoveSpeed) en een item weg
##  4  echte PlayerStats: een bron erbij (item) en een tijdelijke buff (add_temporary), daarna de buff weg
##  5  ongewijzigd opnieuw openen bouwt niets opnieuw (zelfde nodes) en is sneller (tijd voor/na in de uitvoer)
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_overlay_equiv.gd -- --no-save
## Exit 0 = PASS, 1 = FAIL.
extends SceneTree

const OVERLAY := "res://scripts/ui/inventory_overlay.gd"
var D: Variant                          # ui_data.gd (pas laden als de autoloads er zijn)
var K: Variant                          # ui_kit.gd

var _fails := 0
var PlayerStats: Variant
var Events: Variant


func _initialize() -> void:
	PlayerStats = root.get_node("PlayerStats")
	Events = root.get_node("Events")
	D = load("res://scripts/ui/ui_data.gd")
	K = load("res://scripts/ui/ui_kit.gd")
	_run.call_deferred()


func _ok(what: String, cond: bool, detail := "") -> void:
	print("[overlay-equiv] %s %s%s" % ["ok  " if cond else "FAIL", what, "" if detail == "" else "  (" + detail + ")"])
	if not cond:
		_fails += 1


func _frames(n: int) -> void:
	for i in n:
		await process_frame


## Alles wat de overlay tekent, als lijst regels: per Control (in boomvolgorde) soort, plek, maat, zichtbaar, tekst,
## kleur en icoon. Alleen de inhoud onder _slots en _stats en de groeiende onderdelen (W_Inventory ...).
func _dump(ov: Control) -> PackedStringArray:
	var out := PackedStringArray()
	for part in [ov.get("_slots"), ov.get("_stats")]:
		_walk(part as Control, out, "")
	for g in ov.get("_grow"):
		var c := g[0] as Control
		out.append("grow %s %s %s" % [c.name, c.position, c.size])
	return out


func _walk(c: Control, out: PackedStringArray, ind: String) -> void:
	for ch in c.get_children():
		if not (ch is Control) or ch.is_queued_for_deletion():
			continue
		var x := ch as Control
		var s := "%s%s pos=%s size=%s vis=%s" % [ind, x.get_class(), x.position, x.size, x.visible]
		if x is Label:
			s += " text='%s' fs=%s" % [(x as Label).text, (x as Label).get_theme_font_size("font_size")]
		elif x is RichTextLabel:
			s += " text='%s'" % (x as RichTextLabel).get_parsed_text()
		elif x is TextureRect:
			var t := (x as TextureRect).texture
			s += " tex=%s mod=%s" % [t.resource_path if t else "-", x.modulate]
		elif x is ColorRect:
			s += " col=%s" % (x as ColorRect).color
		out.append(s)
		_walk(x, out, ind + "  ")


func _fresh_equal(ov: Control, what: String) -> void:
	var f: Control = load(OVERLAY).new()
	root.add_child(f)
	f.call("refresh")
	var a := _dump(ov)
	var b := _dump(f)
	var first := ""
	for i in maxi(a.size(), b.size()):
		var la := a[i] if i < a.size() else "<geen>"
		var lb := b[i] if i < b.size() else "<geen>"
		if la != lb:
			first = "regel %d: bijgewerkt '%s' / vers '%s'" % [i, la, lb]
			break
	_ok("%s: gelijk aan een verse bouw (%d regels)" % [what, a.size()], first == "" and a.size() == b.size() and a.size() > 40, first)
	f.queue_free()


func _entries(d: Dictionary, cls: String) -> Array:
	return K.call("inventory_entries", d, cls)


func _run() -> void:
	await _frames(2)
	var fake := {
		"weapons": _entries({"WeaponFireStaff": 8, "WeaponSword": 3}, "WeaponData"),
		"tomes": _entries({"TomeDamage": 4, "TomeLuck": 7}, "TomeData"),
		"items": _entries({"Anvil": 1, "Beer": 3, "Clover": 2, "Key": 1}, "ItemData"),
		"stats": {"MaxHealth": 120.0, "DamageMultiplier": 1.45, "Luck": 0.21, "CritChance": 0.18},
	}
	D.set("fake", fake)
	var ov: Control = load(OVERLAY).new()
	root.add_child(ov)
	ov.call("refresh")
	await _frames(2)
	_fresh_equal(ov, "1 nepgegevens")
	# 2
	fake["items"] = _entries({"Anvil": 1, "Beer": 3, "Clover": 2, "Key": 1, "Battery": 5, "Backpack": 1, "Medkit": 2,
		"Moldy Cheese": 1}, "ItemData")
	fake["weapons"] = _entries({"WeaponFireStaff": 9, "WeaponSword": 3}, "WeaponData")
	ov.call("refresh")
	await _frames(2)
	_fresh_equal(ov, "2 item erbij (2 rijen), wapen level hoger")
	# 3
	fake["stats"] = {"MaxHealth": 150.0, "DamageMultiplier": 1.45, "Luck": 0.36, "CritChance": 0.18, "Armor": 0.25,
		"MoveSpeedMultiplier": 1.234}
	fake["items"] = _entries({"Anvil": 1, "Beer": 4}, "ItemData")
	ov.call("refresh")
	await _frames(2)
	_fresh_equal(ov, "3 andere stats, items weg")
	# 4 echte PlayerStats (D.fake leeg): een bron en een tijdelijke buff
	D.set("fake", {})
	ov.call("refresh")
	await _frames(2)
	_fresh_equal(ov, "4a echte stats")
	PlayerStats.set_source("item:TestAnvil", [{"stat": "DamageMultiplier", "modifyType": "Addition", "modification": 0.15},
		{"stat": "Armor", "modifyType": "Flat", "modification": 0.5}])
	PlayerStats.add_temporary("buff:Test", [{"stat": "MoveSpeedMultiplier", "modifyType": "Multiplication", "modification": 1.5},
		{"stat": "CritChance", "modifyType": "Flat", "modification": 0.2}], 30.0)
	ov.call("refresh")
	await _frames(2)
	_fresh_equal(ov, "4b bron en tijdelijke buff")
	PlayerStats.reset()
	ov.call("refresh")
	await _frames(2)
	_fresh_equal(ov, "4c buff en bron weg")
	# 5 ongewijzigd: zelfde nodes en de tijd
	var before := (ov.get("_slots") as Node).get_children()
	var stat_before: Variant = ov.get("_stat_list")
	var t0 := Time.get_ticks_usec()
	for i in 20:
		ov.call("refresh")
	var dt_upd := float(Time.get_ticks_usec() - t0) / 20.0
	var t1 := Time.get_ticks_usec()
	for i in 20:
		var f: Control = load(OVERLAY).new()
		root.add_child(f)
		f.call("refresh")
		f.free()
	var dt_new := float(Time.get_ticks_usec() - t1) / 20.0
	var same: bool = (ov.get("_slots") as Node).get_children() == before and ov.get("_stat_list") == stat_before \
		and stat_before != null
	_ok("5 ongewijzigd opnieuw openen bouwt niets opnieuw", same)
	print("[overlay-equiv] tijd refresh ongewijzigd %.0f us; verse overlay bouwen + refresh %.0f us" % [dt_upd, dt_new])
	ov.queue_free()
	await _frames(2)
	print("[overlay-equiv] %s" % ("PASS (0 failed)" if _fails == 0 else "FAIL (%d failed)" % _fails))
	quit(0 if _fails == 0 else 1)
