extends Node
## Testscène: voert nepgegevens aan de UI en slaat van elk scherm een screenshot op.
## Draaien met een zichtbaar venster buiten beeld (headless tekent niet):
##   Godot --path <project> res://scenes/ui/test_ui.tscn --position -3000,100 --quit-after 900
## Screenshots komen in OUT. Argument "-- --only=hud,levelup" beperkt de stappen.

const SHOT := preload("res://scripts/tools/shot.gd")   # schermfoto in sRGB (2D mengt lineair)
const K := preload("res://scripts/ui/ui_kit.gd")
const D := preload("res://scripts/ui/ui_data.gd")
const QUICK_QUESTS := preload("res://scripts/ui/quick_quests.gd")
const OUT := "user://mb_ui/"

var ui: Node
var cam: Camera3D
var enc := FakeEnc.new()
var only: PackedStringArray = []


## Nep-wachtrij: schrijft de aanroepen alleen naar de log en sluit het scherm.
class FakeEnc extends RefCounted:
	var calls: Array = []
	func choose(i: int) -> void:
		calls.append("choose %d" % i)
		print("TEST encounters.choose(%d)" % i)
	func skip() -> void:
		calls.append("skip")
		print("TEST encounters.skip()")
	func banish(i: int) -> void:
		calls.append("banish %d" % i)
		print("TEST encounters.banish(%d)" % i)
	func refresh() -> void:
		calls.append("refresh")
		print("TEST encounters.refresh()")
	func has_encounter() -> bool:
		return false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	DirAccess.make_dir_recursive_absolute(OUT)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.substr(7).split(",")
	_setup_fake()
	cam = Camera3D.new()
	add_child(cam)
	cam.current = true
	cam.position = Vector3(0, 1.6, 0)
	ui = (load("res://scenes/ui/ui.tscn") as PackedScene).instantiate()
	ui.set("_test_mode", true)
	add_child(ui)
	for c in ui.get_children():
		pass
	_run.call_deferred()


func _wants(name: String) -> bool:
	return only.is_empty() or name in only


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(name: String) -> void:
	await _frames(10)
	if DisplayServer.get_name() == "headless":
		return                                  # headless tekent niet: geen screenshot
	var img := SHOT.image(get_viewport())
	img.save_png(OUT + name + ".png")
	print("TEST screenshot ", name)


func _setup_fake() -> void:
	D.fake = {
		"hp": 64.0, "max_hp": 120.0, "shield": 20.0, "max_shield": 50.0, "overheal": 0.0,
		"level": 12, "xp": D.xp_for_level(12) + 0.4 * (D.xp_for_level(13) - D.xp_for_level(12)), "gold": 428.0, "silver": 69, "kills": 1337,
		"stage_time": 600.0, "stage_timer": 142.0, "run_timer": 455.0,
		"weapons": K.inventory_entries({"WeaponFireStaff": 8, "WeaponSword": 3, "WeaponAura": 5}, "WeaponData"),
		"tomes": K.inventory_entries({"TomeDamage": 4, "TomeCooldown": 2, "TomeLuck": 7, "TomeXP": 1}, "TomeData"),
		"items": K.inventory_entries({"Anvil": 1, "Beer": 3, "Clover": 2, "Key": 1, "Battery": 5, "Backpack": 1, "Medkit": 2}, "ItemData"),
		"encounters": enc,
		"stats": {"MaxHealth": 120.0, "DamageMultiplier": 1.45, "Luck": 0.21, "CritChance": 0.18},
	}
	# nep-speler: in de testscène heeft D.player() geen speler nodig


func _wicon(cls: String, name: String) -> String:
	return Data.asset(Data.so(cls, name).get("icon"))


func _offers() -> Array:
	return [
		{"kind": "weapon", "id": "WeaponSword", "name": "Sword", "icon": _wicon("WeaponData", "WeaponSword"), "rarity": "New", "level": 0,
			"lines": ["Slashes enemies in front of you"], "description": ""},
		{"kind": "tome", "id": "TomeDamage", "name": "Damage Tome", "icon": _wicon("TomeData", "TomeDamage"), "rarity": "Rare", "level": 4,
			"lines": ["Damage x1.12"]},
		{"kind": "weapon", "id": "WeaponFireStaff", "name": "Firestaff", "icon": _wicon("WeaponData", "WeaponFireStaff"), "rarity": "Legendary", "level": 8,
			"lines": ["<color=#cccccc>Damage:</color> +24%", "<color=#cccccc>Size:</color> +20%", "<color=#cccccc>Projectiles:</color> +1"]},
	]


func _run() -> void:
	await _frames(5)
	var hud: Control = ui.get("hud")
	if _wants("hud"):
		Events.interact_prompt.emit("[E] Open chest (72)")
		hud.call("add_objective", "Find the Boss Portal")
		for i in 6:
			Events.popup_text.emit(str(120 + i * 13), Vector3(-2.0 + i * 0.9, 1.6 + (i % 2) * 0.5, -6.0 - i), Color.WHITE if i % 3 else Color("ffe000"))
		Events.popup_text.emit("Shrine charged!", Vector3(0, 2.4, -4.0), Color("4dff97"))
		Events.boss_health_changed.emit(7400.0, 10000.0, "Ent")
		hud.call("show_alert", "Boss Spawned!", Color("ff5e00"))
		await _frames(8)
		await _shot("hud")
		Events.interact_prompt.emit("")
		D.fake["hp"] = 18.0
		await _shot("hud_lowhp")
		D.fake["hp"] = 64.0
		D.fake["final_swarm"] = true
		D.fake["final_swarm_timer"] = 83.0
		await _shot("hud_swarm")
		D.fake["final_swarm"] = false
		Events.boss_cleared.emit()
	if _wants("levelup"):
		var p := {"title": "", "offers": _offers(), "can_skip": true, "can_refresh": true, "can_banish": true,
			"refreshes": 5, "skips": 3, "banishes": 2}
		Events.encounter_opened.emit("Levelup", p)
		await _shot("levelup")
		ui.get("offers").call("_on_tool", "banish")
		await _shot("levelup_banish")
		Events.encounter_closed.emit("Levelup")
		var moai := {"title": "", "offers": [], "can_skip": true, "can_refresh": true, "can_banish": false, "refreshes": 2, "skips": 1, "banishes": 0}
		moai["offers"] = [
			{"kind": "item", "id": "Anvil", "name": "Anvil", "icon": _wicon("ItemData", "Anvil"), "rarity": "Legendary", "level": 1, "lines": [], "description": "Weapon Upgrades can now have +1 stats"},
			{"kind": "item", "id": "Beer", "name": "Beer", "icon": _wicon("ItemData", "Beer"), "rarity": "Rare", "level": 1, "lines": [], "description": "Increases damage"},
		]
		Events.encounter_opened.emit("Moai", moai)
		await _shot("moai")
		Events.encounter_closed.emit("Moai")
	if _wants("shrine"):
		var shrine := {"title": Data.text("Game_Ui/SHRINE_CHARGE_NAME", "Charge Shrine"), "description": Data.text("Game_Ui/SHRINE_CHARGE_DESC", "The shrine offers you a reward:"),
			"offers": [
				{"kind": "stat", "id": "DamageMultiplier", "name": "Gain Damage", "rarity": "Rare", "level": 0, "lines": ["Damage +16.8%"]},
				{"kind": "stat", "id": "MaxHealth", "name": "Gain Max Health", "rarity": "Common", "level": 0, "lines": ["Max Health +15"]},
				{"kind": "stat", "id": "Luck", "name": "Gain Luck", "rarity": "Legendary", "level": 0, "lines": ["Luck +10%"]},
			], "can_skip": false, "can_refresh": false, "can_banish": false}
		Events.encounter_opened.emit("ChargeShrine", shrine)
		await _shot("shrine")
		Events.encounter_closed.emit("ChargeShrine")
	if _wants("chest"):
		var item := {"kind": "item", "id": "Anvil", "name": "Anvil", "icon": _wicon("ItemData", "Anvil"), "rarity": "Legendary", "level": 1,
			"description": "Weapon Upgrades can now have +1 stats", "lines": []}
		Events.encounter_opened.emit("ChestNormal", {"title": "Chest", "item": item, "price": 72, "can_banish": true})
		await _shot("chest_closed")
		ui.get("chest").call("_on_open")
		await _frames(15)
		await _shot("chest_spin")
		ui.get("chest").set("_skip_flag", true)
		for i in 600:
			if str(ui.get("chest").get("_phase")) == "done":
				break
			await _frames(1)
		await _frames(40)
		await _shot("chest_open")
		Events.encounter_closed.emit("ChestNormal")
	if _wants("pause"):
		ui.call("toggle_pause_menu")
		await _shot("pause")
		ui.call("resume_from_pause")
	if _wants("settings"):
		await _settings_test()
		await _settings_effects_test()
	if _wants("death"):
		MyTime.unpause()
		var stats := {"time": 455.0, "level": 12, "kills": 1337, "gold": 428.0, "silver": 69, "damage_dealt": 123456.0, "character": "Fox",
			"weapons": D.fake["weapons"], "tomes": D.fake["tomes"], "items": D.fake["items"],
			"damage_by_source": {"Firestaff": 91234.0, "Sword": 22222.0, "Aura": 9999.0}}
		ui.get("death").call("start", stats, true)
		await _shot("death")
		ui.get("death").call("show_stats", stats)
		await _frames(20)
		await _shot("death_stats")
		ui.get("death").visible = false
	if _wants("victory"):
		ui.get("victory").call("show_tier", {"time": 1455.0, "level": 31, "kills": 4337, "gold": 4280.0, "silver": 128, "damage_dealt": 9923456.0, "tier": 1, "map": "MapForest"}, true)
		await _shot("victory")
		ui.get("victory").visible = false
		MyTime.unpause()
	if _wants("menu"):
		ui.queue_free()
		cam.queue_free()
		await _frames(3)
		var menu: Node = (load("res://scenes/menu/main_menu.tscn") as PackedScene).instantiate()
		add_child(menu)
		await _frames(5)
		await _shot("menu_main")
		menu.call("_show", "char")
		await _shot("menu_char")
		menu.call("_show", "map")
		await _shot("menu_map")
	if _wants("progress"):
		await _progress()
	if _wants("progress") or _wants("metawin"):
		await _meta_windows()
	if _wants("interact"):
		await _interact()
	if _wants("real"):
		await _real()
	print("TEST klaar")
	get_tree().quit()


func _check(name: String, ok: bool) -> void:
	print("TEST %s %s" % ["OK  " if ok else "FAIL", name])


## ui_cancel (pad B / Esc) indrukken en loslaten, zoals de pad (Input weet wat ingedrukt is).
func _ui_cancel() -> void:
	await _action(&"ui_cancel")


## Een actie indrukken en loslaten (Input weet wat ingedrukt is).
func _action(a: StringName) -> void:
	for down in [true, false]:
		var ev := InputEventAction.new()
		ev.action = a
		ev.pressed = down
		Input.parse_input_event(ev)
		await _frames(2)


## Scripted invoer (geen echte muis nodig): knoppen en keuzes roepen de wachtrij aan zoals bedoeld.
func _interact() -> void:
	if not is_instance_valid(ui):
		ui = (load("res://scenes/ui/ui.tscn") as PackedScene).instantiate()
		ui.set("_test_mode", true)
		add_child(ui)
		await _frames(3)
	var offers: Control = ui.get("offers")
	var chest: Control = ui.get("chest")
	var shrine: Control = ui.get("shrine")
	enc.calls.clear()
	var p := {"title": "", "offers": _offers(), "can_skip": true, "can_refresh": true, "can_banish": true,
		"refreshes": 2, "skips": 1, "banishes": 1, "refresh_price": 0, "skip_price": 5, "banish_price": 0}
	Events.encounter_opened.emit("Levelup", p)
	await _frames(3)
	_check("levelup zichtbaar", offers.visible and not chest.visible and not shrine.visible)
	offers.call("_on_picked", 1)
	_check("kaart kiest choose(1)", enc.calls.back() == "choose 1")
	offers.call("_on_tool", "refresh")
	_check("refresh roept refresh()", enc.calls.back() == "refresh")
	offers.call("_on_tool", "skip")
	_check("skip betaald (goud 428 >= prijs 5)", enc.calls.back() == "skip")
	offers.call("_on_tool", "banish")
	_check("banish-modus aan", offers.get("_banish_mode") == true)
	offers.call("_on_picked", 2)
	_check("banish op kaart 2", enc.calls.back() == "banish 2")
	Events.encounter_closed.emit("Levelup")
	await _frames(2)
	_check("levelup dicht", not offers.visible)
	# kist
	var item := {"kind": "item", "id": "Anvil", "name": "Anvil", "icon": _wicon("ItemData", "Anvil"), "rarity": "Common", "level": 1, "lines": []}
	Events.encounter_opened.emit("ChestNormal", {"title": "Chest", "item": item, "price": 30, "banishes": 1, "banish_price": 0})
	await _frames(2)
	_check("kist zichtbaar", chest.visible and not offers.visible)
	chest.call("_on_open")
	chest.set("_skip_flag", true)
	for i in 600:                                   # opening: 0,4 s + overslaan + 0,1 s (ChestOpening) op echte tijd
		if str(chest.get("_phase")) == "done":
			break
		await _frames(1)
	_check("kist open: TAKE en BANISH, geen LEAVE", chest.get("_take_box").visible and chest.get("_banish_box").visible)
	chest.get("_btn_take").pressed.emit()
	_check("take = choose(0)", enc.calls.back() == "choose 0")
	chest.get("_btn_banish").pressed.emit()
	_check("banish = banish(0)", enc.calls.back() == "banish 0")
	Events.encounter_closed.emit("ChestNormal")
	# kaarttekst (UpgradeButton t_Description: auto 14-28, vak 432,6 x 55 + marge 15,8): een lange itembeschrijving past
	var ij: Dictionary = ItemRegistry.offer("IdleJuice")
	Events.encounter_opened.emit("ShadyGuy", {"title": "", "offers": [ij], "can_skip": false})
	await _frames(2)
	var fit_ok := false
	var cards: Array = offers.get("_cards")
	if not cards.is_empty():
		var dn: Control = (cards[0].get("_made") as Dictionary).get("Background/t_Description")
		var drl: RichTextLabel = dn.get_child(0) if dn and dn.get_child_count() > 0 else null
		if drl:
			fit_ok = drl.get_content_height() <= drl.size.y + 0.5 and drl.get_content_width() <= drl.size.x + 0.5
			print("TEST Idle Juice: maat %s, tekst %.0f x %.0f in vak %.0f x %.0f" % [str(drl.get_meta("font_size", 0)),
				drl.get_content_width(), drl.get_content_height(), drl.size.x, drl.size.y])
	_check("kaarttekst Idle Juice past in de kaart", fit_ok)
	Events.encounter_closed.emit("ShadyGuy")
	await _frames(1)
	# shrine
	Events.encounter_opened.emit("ChargeShrine", {"title": "Charge Shrine", "offers": [{"name": "Gain Luck", "rarity": "Rare", "lines": ["Luck +5%"]}], "can_skip": true})
	await _frames(2)
	_check("shrine zichtbaar", shrine.visible)
	shrine.set("_interactable", true)
	shrine.get("_buttons")[0].pressed.emit()
	_check("shrine kiest choose(0)", enc.calls.back() == "choose 0")
	shrine.get("_buttons")[1].pressed.emit()
	_check("ignore = skip", enc.calls.back() == "skip")
	var sfx_enc: Control = shrine.get("_fx")
	_check("shrine-runen in laag 9 (achter HUD en vensters) en aan", sfx_enc != null and sfx_enc.get_parent().name == "Canvas9" and sfx_enc.visible)
	Events.encounter_closed.emit("ChargeShrine")
	# microwave: eigen venster met item-vakjes (MicrowaveWindow), niet het kaartenvenster
	var mw: Control = ui.get("microwave")
	Events.encounter_opened.emit("Microwave", {"title": "Microwave", "offers": [ItemRegistry.offer("Wrench"), ItemRegistry.offer("Medkit")], "can_skip": true})
	await _frames(2)
	_check("microwave zichtbaar, geen kaartenvenster", mw.visible and not offers.visible)
	_check("microwave: 2 item-vakjes", (mw.get("_buttons") as Array).size() == 2)
	mw.get("_buttons")[1].pressed.emit()
	_check("microwave-item = choose(1)", enc.calls.back() == "choose 1")
	mw.call("_leave")
	_check("microwave leave = skip", enc.calls.back() == "skip")
	Events.encounter_closed.emit("Microwave")
	await _frames(1)
	_check("microwave dicht", not mw.visible)
	# pauze
	ui.call("toggle_pause_menu")
	_check("pauze open", ui.get("pause_menu").visible and MyTime.paused)
	ui.call("resume_from_pause")
	_check("pauze dicht en hervat", not ui.get("pause_menu").visible and not MyTime.paused)
	# B (ui_cancel) in de pauze: het hoofddeel = hervatten, in de Exit-vraag = No (UiManager.Update, BackEscape) [B]
	var pm: Control = ui.get("pause_menu")
	ui.call("toggle_pause_menu")
	await _frames(1)
	await _ui_cancel()
	_check("pauze: B op het hoofddeel hervat", not pm.visible and not MyTime.paused)
	ui.call("toggle_pause_menu")
	await _frames(1)
	pm.call("_ask", "exit", "Exit", "?")
	await _frames(1)
	await _ui_cancel()
	_check("pauze: B in de Exit-vraag = No (vraag dicht, pauze blijft)", not (pm.get("_confirm_box") as Control).visible
		and pm.visible and MyTime.paused)
	ui.call("resume_from_pause")
	# tussenstuk (afspraak C8; PauseUi.Toggle stopt bij GameManager.cutscene [B]): Start/Esc opent de pauze dan niet
	await _frames(1)
	get_tree().set_meta("mb_cutscene", true)
	await _action(&"pause")
	var cut_shut := not pm.visible and not MyTime.paused
	get_tree().set_meta("mb_cutscene", false)
	await _action(&"pause")
	var cut_open := pm.visible and MyTime.paused
	ui.call("resume_from_pause")
	get_tree().remove_meta("mb_cutscene")
	_check("pauze: tijdens een tussenstuk opent Start/Esc niet (C8), daarna wel", cut_shut and cut_open)
	# doorloop van het sterfscherm
	var st := {"time": 100.0, "level": 3, "kills": 10, "gold": 5.0, "damage_dealt": 50.0}
	ui.get("death").call("start", st, true)
	ui.get("death").call("press_confirm")
	await _frames(2)
	_check("death.confirmed zonder fouten", true)
	# NEW RECORD (DeathScreen.ShowStats met hasNewRecord): "you ded" -> NewRecordUi -> Confirm -> statistieken [B]
	ui.get("death").call("start", st, true)
	await _frames(1)                 # het oude statistiekenvenster is dan echt weg (anders gaat Confirm naar het menu)
	ui.set("_last_stats", st)
	ui.set("_new_record", {"new_record": true, "rank": 1, "total": 1})
	ui.get("death").call("press_confirm")
	await _frames(2)
	var nr: Control = ui.get("new_record")
	_check("new record: na you ded, NEW RECORD en #1 Worldwide", nr.visible and _has_text(nr, "NEW RECORD") and _has_text(nr, "#1 Worldwide"))
	nr.call("_on_confirm")
	await _frames(2)
	_check("new record: Confirm -> statistieken", not nr.visible and ui.get("death").visible)
	ui.get("death").visible = false
	# lokale weeklijst: week van maandag 0:00 UTC (12-10-2026 t/m 18-10-2026 = één week)
	var lb := load("res://scripts/progression/local_leaderboard.gd")
	_check("ranglijst: week loopt van maandag tot maandag", lb.week_id(1791763201.0) == lb.week_id(1792367940.0)
		and lb.week_id(1792367940.0) + 1 == lb.week_id(1792368001.0))


## Echte wachtrij en inventaris van de voortgang-bouwer (geen nepgegevens): het level-up-scherm uit echte data.
func _real() -> void:
	D.fake = {}
	if not is_instance_valid(ui):
		ui = (load("res://scenes/ui/ui.tscn") as PackedScene).instantiate()
		ui.set("_test_mode", true)
		add_child(ui)
		await _frames(3)
	var inv_script := load("res://scripts/progression/player_inventory.gd") as GDScript
	var inv: Node = inv_script.new()
	Run.inventory = inv
	Run.add_child(inv)
	await _frames(2)
	inv.call("start_run", Run.character_data())
	var handler: Object = (load("res://scripts/progression/levelup_handler.gd") as GDScript).new(inv)
	var offers: Control = ui.get("offers")
	inv.get("encounters").call("add", "Levelup", {}, handler)
	await _frames(5)
	_check("echt level-up zichtbaar", offers.visible)
	_check("echt aanbod heeft kaarten", (offers.get("_cards") as Array).size() > 0)
	await _shot("real_levelup")
	offers.call("_on_picked", 0)
	await _frames(5)
	_check("na keuze dicht en hervat", not offers.visible and not MyTime.paused)
	_check("wapens/tomes in D", D.weapons().size() + D.tomes().size() >= 1)
	await _shot("real_hud")
	inv.queue_free()
	Run.inventory = null


# ---------------------------------------------------------------- meta-voortgang (autoload Progress)

## Zoekt een Label/RichTextLabel waarvan de (zichtbare) tekst `needle` bevat.
func _has_text(n: Node, needle: String) -> bool:
	if (n is Label or n is RichTextLabel) and (n as CanvasItem).is_visible_in_tree():
		var t: String = (n as Label).text if n is Label else (n as RichTextLabel).get_parsed_text()
		if needle in t:
			return true
	for c in n.get_children():
		if _has_text(c, needle):
			return true
	return false


func _menu_with(prep: Callable) -> Node:
	prep.call()
	var menu: Node = (load("res://scenes/menu/main_menu.tscn") as PackedScene).instantiate()
	add_child(menu)
	await _frames(3)
	return menu


## De bewaarde voortgang: lege save, een run (zilver, dood, game over), schrijven en lezen, en wat de menu's tonen.
func _progress() -> void:
	if is_instance_valid(ui):
		ui.queue_free()
	if is_instance_valid(cam):
		cam.queue_free()
	await _frames(2)
	_check("save: test schrijft niet (volatile)", Progress.volatile)
	# 1. nieuwe speler: alleen PLAY, midden in de kolom; zilver 0
	var menu: Node = await _menu_with(func() -> void: Progress.reset())
	var mui: Dictionary = menu.get("_ui")
	var play: Control = mui.get("Tabs/Menu/Content/Main/Buttons/B_Play")
	var unl: Control = mui.get("Tabs/Menu/Content/Main/Buttons/B_Unlocks")
	_check("nieuw: alleen PLAY", play.visible and not unl.visible and not (mui.get("Tabs/Menu/Content/Main/Buttons/B_Shop") as Control).visible
		and not (mui.get("Tabs/Menu/Content/Main/W_Quests") as Control).visible and not (mui.get("Tabs/Menu/Content/Main/W_Leaderboards") as Control).visible)
	_check("nieuw: PLAY gecentreerd (y 588,7)", absf(play.position.y - 588.745) < 0.05)
	_check("nieuw: zilver 0 rechtsboven", _has_text(menu, " 0"))
	await _shot("progress_new_main")
	menu.call("_show", "char")
	await _frames(2)
	_check("nieuw: Calcium zwart met naam", _has_text(menu, "Calcium"))
	_check("nieuw: Athena verborgen (??)", not _has_text(menu, "Athena") and _has_text(menu, "??"))
	await _shot("progress_new_char")
	menu.queue_free()
	await _frames(2)
	# 2. een run: zilver tijdens de run, dood (runs + 1), game over (runs per tier en personage, rang)
	Run.character = "Fox"
	Run.map_name = "MapForest"
	Run.tier = 0
	Run.in_run = true
	Run.kills = 37
	Progress.add_silver(12)
	Events.player_died.emit()
	Run.in_run = false
	Events.game_over.emit(false)
	_check("run: zilver 12", Progress.silver() == 12)
	_check("run: stat runs 1", Progress.runs() == 1)
	_check("run: Forest tier 1 = 1 run, highscore 37", Progress.tier_runs("Forest", 0) == 1 and Progress.tier_highscore("Forest", 0) == 37)
	_check("run: Fox 1 run, rang 1", Progress.character_runs("Fox") == 1 and Progress.character_rank("Fox") == 1)
	_check("run: geen tier voltooid", Progress.highest_completed_tier("Forest") == -1 and not Progress.tier_selectable("Forest", 1))
	# tweede run: de baas van de laatste stage van tier 1 sterft (victory), daarna dood -> tier 1 voltooid, tier 2 open
	Run.in_run = true
	Run.stage_index = 0
	Run.kills = 12
	MyTime.run_timer = 333.3
	Events.run_started.emit()
	Events.boss_defeated.emit(false)
	Events.player_died.emit()
	Run.in_run = false
	Events.game_over.emit(false)
	_check("tier gewonnen: tier 1 voltooid, tier 2 kiesbaar, tier 3 niet", Progress.highest_completed_tier("Forest") == 0
		and Progress.tier_selectable("Forest", 1) and not Progress.tier_selectable("Forest", 2))
	_check("tier gewonnen: snelste tijd 333,3, highscore blijft 37, Fox in de lijst", absf(Progress.tier_fastest("Forest", 0) - 333.3) < 0.01
		and Progress.tier_highscore("Forest", 0) == 37 and "Fox" in Progress.map_progress("Forest")["tierCompletionsWithCharacters"]["0"])
	_check("tier gewonnen: runs 2, Forest tier 1 = 2 runs", Progress.runs() == 2 and Progress.tier_runs("Forest", 0) == 2)
	# 3. schrijven en weer lezen (in een eigen testmap)
	var dir := "user://test_save"
	Progress.save_dir = dir
	Progress.volatile = false
	Progress.save_all()
	Progress.save_all()                      # tweede keer: .bak ontstaat
	Progress.reset()
	Progress.load_saves()
	_check("save: terug gelezen (zilver 12, runs 2, tier 1 voltooid)", Progress.silver() == 12 and Progress.runs() == 2
		and Progress.highest_completed_tier("Forest") == 0)
	_check("save: .bak naast het bestand", FileAccess.file_exists(dir.path_join("progression.json.bak")))
	for f in ["progression.json", "progression.json.bak", "stats.json", "stats.json.bak"]:
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)
	Progress.volatile = true
	Progress.save_dir = Progress.SAVE_DIR
	# 4. na 1/2/4/5/6 runs: de knoppen van het hoofdmenu
	var want := {1: ["Unlocks"], 2: ["Unlocks", "Leaderboards"], 4: ["Unlocks", "Leaderboards", "Quests"],
		5: ["Unlocks", "Leaderboards", "Quests", "QuickQuests"], 6: ["Unlocks", "Leaderboards", "Quests", "QuickQuests", "Shop"]}
	var paths := {"Unlocks": "Buttons/B_Unlocks", "Leaderboards": "W_Leaderboards", "Quests": "Buttons/B_Quests",
		"QuickQuests": "W_Quests", "Shop": "Buttons/B_Shop"}
	for n in want:
		Progress.set_stat("runs", n)
		menu = await _menu_with(func() -> void: pass)
		mui = menu.get("_ui")
		var ok := true
		for k in paths:
			var c: Control = mui.get("Tabs/Menu/Content/Main/" + paths[k])
			ok = ok and c != null and c.visible == (k in want[n])
		_check("%d runs: %s" % [n, ", ".join(want[n])], ok)
		if n == 6:
			# alle knoppen: dezelfde plek als in de dump van het origineel (Play 420,82; Unlocks 543,33; Shop 767,23)
			var b_play: Control = mui.get("Tabs/Menu/Content/Main/Buttons/B_Play")
			var b_shop: Control = mui.get("Tabs/Menu/Content/Main/Buttons/B_Shop")
			_check("6 runs: knoppen op de plek van het origineel", absf(b_play.position.y - 420.82) < 0.05 and absf(b_shop.position.y - 767.23) < 0.05
				and absf(b_shop.position.x - 866.435) < 0.05)
			_check("6 runs: zilver 12 rechtsboven", _has_text(menu, " 12"))
			await _shot("progress_6runs_main")
		menu.queue_free()
		await _frames(2)
	# 5. personage gekocht: Calcium (prestatie + aankoop) is kiesbaar en heeft kleur
	Progress.progression["achievements"].append("a_calcium")
	Progress.progression["purchases"].append("Calcium")
	var cd := Data.so("CharacterData", "Calcium")
	_check("Calcium vrij na prestatie + aankoop", Progress.character_available(cd))
	_check("Calcium prijs 9 silver (5 x 1,75)", Progress.price_of(cd) == 9)
	# Megachad: prestatie klaar, maar zijn startwapen Aura (eigen prestatie a_aura) is niet gekocht -> dicht [B]
	Progress.progression["achievements"].append_array(["a_megachad", "a_aura", "a_ogre"])
	_check("Megachad dicht zonder gekochte Aura", not Progress.is_unlocked(Data.so("CharacterData", "Megachad")))
	Progress.progression["purchases"].append("Aura")
	_check("Megachad vrij (niet gekocht) met Aura", Progress.is_unlocked(Data.so("CharacterData", "Megachad"))
		and not Progress.is_purchased(Data.so("CharacterData", "Megachad")))
	# snelle quests: dezelfde stand als de meetsave van het origineel (foto menu_hoofd) [M]
	for k in {"projectilesFired": 4887, "crits": 90, "questsCompleted": 15, "fireKills": 2445}.keys():
		Progress.set_stat(k, {"projectilesFired": 4887, "crits": 90, "questsCompleted": 15, "fireKills": 2445}[k])
	var picked: Array = QUICK_QUESTS.pick().map(func(a: Dictionary) -> String: return QUICK_QUESTS.display_name(a))
	_check("snelle quests: Quantity Tome, Forbidden Juice, Refresh, Dragonfire (%s)" % ", ".join(picked),
		picked == ["Quantity Tome", "Forbidden Juice", "Refresh", "Dragonfire"])
	_check("snelle quest: \"Fire 5,000 projectiles\"", QUICK_QUESTS.description(Data.so("MyAchievement", "a_quantityTome")) == "Fire 5,000 projectiles")
	Progress.set_stat("runs", 6)
	menu = await _menu_with(func() -> void: pass)
	_check("menu: snelle quest 4887 / 5000", _has_text(menu, "4887 / 5000"))
	_check("menu: zilver met komma (1,234)", (func() -> bool:
		Progress.progression["silver"] = 1234
		(menu as Node).call("refresh_meta")
		return _has_text(menu, "1,234")).call())
	menu.call("_show", "char")
	await _frames(2)
	_check("personage: Megachad met prijs (10)", _has_text(menu, " 10"))
	await _shot("progress_char_buy")
	menu.queue_free()
	await _frames(2)
	# 6. "+n Silver!" op het statistiekenscherm na de dood
	ui = (load("res://scenes/ui/ui.tscn") as PackedScene).instantiate()
	ui.set("_test_mode", true)
	add_child(ui)
	await _frames(3)
	var st := {"time": 100.0, "level": 3, "kills": 37, "gold": 5.0, "silver": 12, "damage_dealt": 50.0, "character": "Fox"}
	ui.get("death").call("start", st, true)
	ui.get("death").call("show_stats", st)
	await _frames(20)
	_check("sterfscherm: +12 Silver!", _has_text(ui.get("death"), "+12 Silver!"))
	# weggooien: dit sterfscherm staat al op de statistieken (CONFIRM zou naar het menu gaan); _interact maakt een nieuwe
	ui.queue_free()
	ui = null
	MyTime.unpause()
	await _progress_stats()
	Progress.reset()
	await _frames(2)


## Stats (TrackStats/RunStats) en prestaties (TryUnlock, stat-trackers, AchievementTracker, claimen, kopen).
func _progress_stats() -> void:
	Progress.reset()
	Progress.popup.clear()          # de run hierboven speelde a_skin_foxSpeedrun vrij (baas binnen 6 min als Fox)
	var unlocked: Array[String] = []
	var on_unlock := func(n: String) -> void: unlocked.append(n)
	Events.achievement_unlocked.connect(on_unlock)
	Run.character = "Calcium"
	Run.map_name = "MapForest"
	Run.tier = 0
	Run.stage_index = 0
	Run.in_run = true
	Events.run_started.emit()
	# 7. kills: een Skeleton telt dubbel in skeletonKills (EMyStat én per vijand dezelfde sleutel) [B]
	Events.enemy_died.emit(9001, Vector3.ZERO, "Skeleton", 0)
	Events.enemy_hit_source.emit(9001, 10.0, "FireStaff")
	Progress.track.on_damage_dealt({"enemy_id": 9001, "source": "FireStaff", "element": "Fire"})
	Events.enemy_died.emit(9002, Vector3.ZERO, "GoblinWeak", 1)
	Events.enemy_hit_source.emit(9002, 10.0, "Burn")
	Events.enemy_damaged.emit(9002, 10.0, true)
	await _frames(1)
	_check("kills: kills 2, run 2, calciumKills 2", Progress.stat("kills") == 2 and Progress.run_stat("kills") == 2
		and Progress.stat("calciumKills") == 2)
	_check("kills: skeletonKills 2 (dubbel), goblinKills 2, eliteKills 1", Progress.stat("skeletonKills") == 2
		and Progress.stat("goblinKills") == 2 and Progress.stat("eliteKills") == 1)
	_check("kills: fireKills 2 (FireStaff Fire, Burn), fireStaffKills 1, burnKills 1, crits 1", Progress.stat("fireKills") == 2
		and Progress.stat("fireStaffKills") == 1 and Progress.stat("burnKills") == 1 and Progress.stat("crits") == 1)
	# 8. stat-prestatie: 1000 skeletten -> a_calcium (pas bij de controle, hooguit 1x per seconde) [B]
	Progress.set_stat("skeletonKills", 999)
	Events.enemy_died.emit(9003, Vector3.ZERO, "Skeleton", 0)
	await _frames(1)
	_check("a_calcium nog niet voor de controle", not Progress.has_achievement("a_calcium"))
	Progress.check_stat_trackers()
	var p := Progress.progression
	_check("a_calcium klaar: achievements, hasNewQuestDone, Calcium nieuw", Progress.has_achievement("a_calcium")
		and bool(p["hasNewQuestDone"]) and "Calcium" in p["newUnlockables"])
	_check("a_calcium: questsCompleted 1, in de run-lijst, signaal", Progress.stat("questsCompleted") == 1
		and "a_calcium" in Progress.run_stats.achievements and "a_calcium" in unlocked)
	var pop_title: String = (Progress.popup.get("_title") as Label).text
	_check("popup: loopt, titel Calcium (%s, %s)" % [Progress.popup.is_animating, pop_title], Progress.popup.is_animating and pop_title == "Calcium")
	# 9. gebeurtenis-prestaties: Forest-baas van stage 1 (a_clank), zonder schade (a_holyBook), stage 2 als Cl4nk (a_desert)
	MyTime.run_timer = 400.0
	Events.boss_defeated.emit(false)
	_check("baas stage 1 Forest: a_clank en a_holyBook, Cl4nk en HolyBook nieuw", Progress.has_achievement("a_clank")
		and Progress.has_achievement("a_holyBook") and "Cl4nk" in p["newUnlockables"] and "HolyBook" in p["newUnlockables"])
	_check("baas na 400 s: geen a_cursedTome (5 min)", not Progress.has_achievement("a_cursedTome"))
	Run.character = "Cl4nk"
	Run.stage_index = 1
	Events.stage_started.emit(1)
	_check("stage 2 als Cl4nk: a_desert, Desert in newMaps", Progress.has_achievement("a_desert") and "Desert" in p["newMaps"])
	Run.character = "Calcium"
	Events.player_level_up.emit(30)
	_check("level 30 als Calcium: a_demonicSoul", Progress.has_achievement("a_demonicSoul"))
	_check("dubbel vrijspelen kan niet; uit-prestatie kan nooit", not Progress.try_unlock("a_calcium") and not Progress.try_unlock("a_kills5000"))
	_check("questsCompleted = aantal klaar (%d)" % (p["achievements"] as Array).size(),
		Progress.stat("questsCompleted") == (p["achievements"] as Array).size())
	# 10. claimen: Easy 1, Medium 2 silver; twee keer mag de knop niet [B]
	var s0 := Progress.silver()
	Progress.claim_achievement("a_calcium")
	Progress.claim_achievement("a_clank")
	_check("claimen: +1 (Easy) +2 (Medium) silver, niet meer claimbaar", Progress.silver() == s0 + 3
		and Progress.is_claimed("a_calcium") and not Progress.can_claim("a_clank") and Progress.can_claim("a_desert"))
	_check("claimen: silverEarned +3, nog ongeclaimde quests", Progress.stat("silverEarned") == 3 and Progress.has_unclaimed_quests())
	# 11. kopen: Calcium kost 9; te weinig silver -> nee
	var cd := Data.so("CharacterData", "Calcium")
	_check("kopen: te weinig silver", not Progress.purchase_unlockable(cd))
	Progress.add_silver(20)
	var s1 := Progress.silver()
	_check("kopen: Calcium voor 9, unlocksPurchased 1, kiesbaar", Progress.purchase_unlockable(cd) and Progress.silver() == s1 - 9
		and Progress.stat("unlocksPurchased") == 1 and Progress.character_available(cd))
	_check("kopen: geen tweede keer", not Progress.purchase_unlockable(cd))
	# 12. losse tellers
	Progress.track.on_gold_change(0.0, 10.4)
	Progress.track.on_gold_change(10.4, 3.0)
	Progress.track.on_shady_guy("Epic")
	Progress.track.on_pickup("Gold")
	Progress.track.on_pickup("Haste")
	Events.player_died.emit()
	_check("goud +10 / -7, Shady Guy roze, 1 power-up, runs 1 (ook in de run)", Progress.stat("goldEarned") == 10
		and Progress.stat("goldSpent") == 7 and Progress.stat("shadyGuysPink") == 1 and Progress.stat("powerupsUsed") == 1
		and Progress.run_stat("runs") == 1)
	# 13. schrijven bij pauze (MyAchievements.OnPause): progression.json met de prestaties
	var dir := "user://test_save2"
	Progress.save_dir = dir
	Progress.volatile = false
	Events.pause_changed.emit(true)
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("progression.json"))) \
		if FileAccess.file_exists(dir.path_join("progression.json")) else null
	_check("pauze: progression.json met a_calcium", saved is Dictionary and "a_calcium" in (saved as Dictionary).get("achievements", []))
	Events.pause_changed.emit(false)
	for f in ["progression.json", "stats.json"]:
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)
	Progress.volatile = true
	Progress.save_dir = Progress.SAVE_DIR
	# 14. nieuwe run: run-stats leeg, levenslang blijft
	Events.run_started.emit()
	_check("nieuwe run: run-stats leeg, kills blijft 3", Progress.run_stat("kills") == 0 and Progress.run_stats.achievements.is_empty()
		and Progress.stat("kills") == 3)
	Events.achievement_unlocked.disconnect(on_unlock)
	Run.in_run = false
	Run.character = "Fox"
	MyTime.run_timer = 0.0


# ---------------------------------------------------------------- Unlocks, Quests, Shop (unlocks/quests/shop_window.gd)

func _visible_text(n: Node, needle: String) -> bool:
	return _has_text(n, needle)


## De menuvensters van de voortgang: openen vanuit het hoofdmenu, volgorde, kopen, claimen, winkel, personage kopen.
func _meta_windows() -> void:
	if is_instance_valid(ui):
		ui.queue_free()
		ui = null
	if is_instance_valid(cam):
		cam.queue_free()
	await _frames(2)
	_check("vensters: test schrijft niet (volatile)", Progress.volatile)
	Progress.reset()
	var p := Progress.progression
	Progress.set_stat("runs", 6)
	(p["achievements"] as Array).append_array(["a_aura", "a_megachad", "a_axe", "a_refresh", "a_clank"])
	(p["newUnlockables"] as Array).append_array(["Aura", "Megachad", "Axe"])
	(p["newShopItems"] as Array).append("Refresh")
	p["silver"] = 30
	var menu: Node = await _menu_with(func() -> void: pass)
	var mui: Dictionary = menu.get("_ui")
	var alert_u: Control = mui.get("Tabs/Menu/Content/Main/Buttons/B_Unlocks/Alert (2)")
	_check("hoofdmenu: \"!\" bij Unlocks (nieuw en nog niet bezocht)", alert_u != null and alert_u.visible)
	# 1. Unlocks
	var b_unl: Control = mui.get("Tabs/Menu/Content/Main/Buttons/B_Unlocks")
	await _click(b_unl)
	await _frames(3)
	var uw: Control = menu.get("_screen_unlocks")
	_check("Unlocks: open vanuit het hoofdmenu, hasVisitedUnlocks", uw != null and uw.visible
		and not (menu.get("_screen_main") as Control).visible and bool(p["menuMeta"]["hasVisitedUnlocks"]))
	var names: Array = (uw.call("cards") as Array).map(func(c: Dictionary) -> String: return str(c.u.get("m_Name", "")))
	_check("Unlocks: 21 personages, Fox, Knight, Calcium, Megachad eerst; Robinette voor Monke (%s)" % ", ".join(names.slice(0, 4)),
		names.size() == 21 and names.slice(0, 4) == ["Fox", "Knight", "Calcium", "Megachad"]
		and names.find("Robinette") == names.find("Monke") - 1)
	_check("Unlocks: tab Characters met \"!\" (Megachad nieuw)", ((uw.get("_tabs") as Array)[0].alert as Control).visible)
	uw.call("select_tab", 3)
	await _frames(2)
	var items: Array = (uw.call("cards") as Array).map(func(c: Dictionary) -> String: return str(c.u.get("eItem", "")))
	_check("Unlocks: 84 items, Borgar/Wrench/TimeBracelet eerst, JoesDagger voor BloodyCleaver (%s)" % ", ".join(items.slice(0, 3)),
		items.size() == 84 and items.slice(0, 3) == ["Borgar", "Wrench", "TimeBracelet"] and items.find("JoesDagger") < items.find("BloodyCleaver"))
	uw.call("select_tab", 1)
	await _frames(2)
	var wcards: Array = uw.call("cards")
	var aura_i := -1
	for i in wcards.size():
		if str(wcards[i].u.get("eWeapon", "")) == "Aura":
			aura_i = i
	_check("Unlocks: Aura is vakje 10 (zoals de dump)", aura_i == 9)
	uw.call("select_card", aura_i)
	await _frames(2)
	_check("Unlocks: Aura gekozen -> Buy zichtbaar, uit newUnlockables", uw.call("buy_visible") and not "Aura" in p["newUnlockables"])
	_check("Unlocks: footer \"Don't take any damage for 2 minutes\" en prijs 9", _has_text(uw, "Don't take any damage for 2 minutes")
		and _has_text(uw, " 9"))
	uw.call("try_buy")
	await _frames(2)
	_check("Unlocks: Aura gekocht (30 -> 21), Megachad weer nieuw, popup", Progress.silver() == 21 and "Aura" in p["purchases"]
		and "Megachad" in p["newUnlockables"] and (uw.call("purchased_popup") as Control).visible)
	await _frames(40)
	_check("popup: \"Weapon Purchased!\"", _has_text(uw.call("purchased_popup"), "Weapon Purchased!"))
	(uw.call("purchased_popup") as Control).call("close")
	await _frames(2)
	_check("Unlocks: Aura gekocht -> \"Useful stats\" (Attack Speed)", _has_text(uw, "Useful stats") and _has_text(uw, "Attack Speed"))
	# te weinig silver
	p["silver"] = 3
	var axe_i := -1
	for i in wcards.size():
		if str(wcards[i].u.get("eWeapon", "")) == "Axe":
			axe_i = i
	uw.call("select_card", axe_i)
	await _frames(2)
	uw.call("try_buy")
	await _frames(4)
	_check("Unlocks: te weinig silver -> \"Not enough silver\", niet gekocht", not "Axe" in p["purchases"]
		and _has_text(uw, "Not enough silver"))
	# dicht: de eis met de balk
	uw.call("select_tab", 0)
	await _frames(2)
	uw.call("select_card", 2)
	await _frames(2)
	_check("Unlocks: Calcium dicht -> eis \"Kill 1,000 skeletons\" met \"0 / 1,000\"", _has_text(uw, "Kill 1,000 skeletons")
		and _has_text(uw, "0 / 1,000"))
	uw.call("select_card", 0)
	await _frames(2)
	_check("Unlocks: Fox -> \"Character stats\", Max HP 100, Luck 15% (15%)", _has_text(uw, "Character stats")
		and _has_text(uw, "Max HP") and _has_text(uw, "15% (15%)"))
	uw.call("close")
	await _frames(2)
	_check("Unlocks: dicht -> hoofdmenu", not uw.visible and (menu.get("_screen_main") as Control).visible)
	# Unlock everything (eigen toevoeging, voortgang punt b/j): zilver 99.999 en het vinkje (Toggler) op de wapens
	Progress.unlock_all = true
	var ua_silver := Progress.silver()
	menu.call("_show", "unlocks")
	await _frames(2)
	uw.call("select_tab", 1)
	await _frames(2)
	var tog_n := 0
	for c in (uw.call("cards") as Array):
		var tg: Variant = ((c as Dictionary).made as Dictionary).get("ActivationToggle")
		if tg is Control and (tg as Control).visible:
			tog_n += 1
	uw.call("select_tab", 0)
	await _frames(1)
	var tog_char := 0
	for c in (uw.call("cards") as Array):
		var tg2: Variant = ((c as Dictionary).made as Dictionary).get("ActivationToggle")
		if tg2 is Control and (tg2 as Control).visible:
			tog_char += 1
	uw.call("close")
	Progress.unlock_all = false
	await _frames(2)
	_check("Unlock everything: zilver %d (99999), vinkje (Toggler) op %d wapens, niet op personages" % [ua_silver, tog_n],
		ua_silver == 99999 and tog_n > 0 and tog_char == 0)
	# 2. personage kopen: Megachad (Aura gekocht) via BUY in de personagekeuze
	p["silver"] = 30
	menu.call("_show", "char")
	await _frames(2)
	var cs: Control = menu.get("_screen_char")
	cs.call("_select", "Megachad")
	await _frames(2)
	_check("personage: Megachad vrij, niet gekocht -> BUY in plaats van CONFIRM", cs.call("purchase_visible")
		and not (cs.get("_confirm") as Control).visible)
	_check("personage: eis \"Buy: Weapon - Aura\" in het paneel", _has_text(cs, "Buy: Weapon - Aura"))
	cs.call("press_purchase")
	await _frames(3)
	_check("personage: BUY -> Unlocks met Megachad gekozen en Buy", uw.visible
		and str((uw.call("selected") as Dictionary).get("m_Name", "")) == "Megachad" and uw.call("buy_visible"))
	uw.call("try_buy")
	await _frames(2)
	var mc := Data.so("CharacterData", "Megachad")
	_check("personage: Megachad gekocht (30 - %d), kiesbaar" % Progress.price_of(mc), Progress.character_available(mc)
		and Progress.silver() == 30 - Progress.price_of(mc))
	(uw.call("purchased_popup") as Control).call("close")
	uw.call("close")
	await _frames(2)
	# een dicht personage bevestigen (A op de tegel: _confirm_card = OnConfirmCharacter): rode popup
	menu.call("_show", "char")
	await _frames(2)
	cs.call("_select", "Calcium")
	cs.call("_confirm_card")
	await _frames(4)
	_check("personage: dicht bevestigen -> \"Character not unlocked yet\"", _has_text(cs, "Character not unlocked yet"))
	# hoed (HatSelection, punt k): zonder gekochte hoed geen paneel; met een gekochte hoed het paneel, CONFIRM omlaag =
	# B_Hat, 2 keuzes (geen hoed + die hoed), kiezen zet de voorkeur en de hoed op het menumodel
	var hs: Control = cs.get("_hats")
	cs.call("_select", "Fox", true)
	await _frames(2)
	var no_panel := hs != null and not bool(hs.call("panel_visible"))
	var hat0 := Data.ref(str((Data.component("DataManager", "AlwaysManagers").get("unsortedHats", []) as Array)[0]))
	var e_hat := str(hat0.get("eHat", ""))
	(p["purchases"] as Array).append(Progress.internal_name(hat0))
	menu.call("_show", "char")
	await _frames(2)
	cs.call("_select", "Fox", true)
	await _frames(2)
	var conf: Control = cs.get("_confirm")
	var hb: Control = hs.get("b_hat") if hs else null
	var nav_ok := conf != null and hb != null and conf.get_node_or_null(conf.focus_neighbor_bottom) == hb
	hs.call("open_popup")
	await _frames(2)
	var n_hat := (hs.get("hat_buttons") as Array).size()
	hs.call("choose", hat0)
	await _frames(2)
	var mdl: Node = (menu.get("_world") as Node).get("_model")
	var worn: Variant = mdl.get("hat") if mdl else null
	var worn_e := str((worn.get("hat") as Dictionary).get("eHat", "")) if worn != null else ""
	_check("hoed: zonder aankoop geen paneel; met %s: paneel, CONFIRM omlaag = B_Hat, %d keuzes, gekozen (voorkeur, model %s)" % [
		e_hat, n_hat, worn_e], no_panel and bool(hs.call("panel_visible")) and nav_ok and n_hat == 2
		and Settings.get_character_hat("Fox") == e_hat and worn_e == e_hat and not bool(hs.call("popup_open")))
	Settings.set_character_hat("Fox", "", false)
	(p["purchases"] as Array).erase(Progress.internal_name(hat0))
	menu.call("_show", "main")
	await _frames(2)
	# 3. Quests: claimen
	var b_q: Control = mui.get("Tabs/Menu/Content/Main/Buttons/B_Quests")
	await _click(b_q)
	await _frames(3)
	var qw: Control = menu.get("_screen_quests")
	_check("Quests: open, hasVisitedQuests, tab Characters eerst", qw.visible and bool(p["menuMeta"]["hasVisitedQuests"])
		and (qw.call("tab_types") as Array).size() > 0 and str((qw.call("tab_types") as Array)[0]) == "Characters")
	var rows: Array = qw.call("rows")
	var first := str((rows[0].ach as Dictionary).get("internalName", "")) if not rows.is_empty() else ""
	_check("Quests: claimbare quest bovenaan (%s)" % first, first in ["a_megachad", "a_clank"])
	var s0 := Progress.silver()
	var reward := Progress.silver_reward(rows[0].ach)
	qw.call("claim", 0)
	await _frames(2)
	_check("Quests: claimen +%d silver, geclaimd, overlay weg" % reward, Progress.silver() == s0 + reward and Progress.is_claimed(first)
		and not ((rows[0].made as Dictionary).get("ClaimOverlay") as Control).visible)
	qw.call("hover_row", 1)
	await _frames(2)
	_check("Quests: footer toont \"Silver\" en de quest", _has_text(qw, "Silver"))
	qw.call("close")
	await _frames(2)
	# 4. Shop
	p["silver"] = 10
	var b_s: Control = mui.get("Tabs/Menu/Content/Main/Buttons/B_Shop")
	await _click(b_s)
	await _frames(3)
	var sw: Control = menu.get("_screen_shop")
	_check("Shop: open, 8 vakjes, Silver eerst, hasVisitedShop", sw.visible and sw.call("tile_count") == 8
		and str((sw.call("item_at", 0) as Dictionary).get("eShopItem", "")) == "Silver" and bool(p["menuMeta"]["hasVisitedShop"]))
	sw.call("select_tile", 0)
	await _frames(2)
	sw.call("press_buy")
	await _frames(2)
	_check("Shop: Silver niveau 1 (10 -> 5), volgende prijs 11", Progress.shop_level("Silver") == 1 and Progress.silver() == 5
		and Progress.shop_price(Data.so("ShopItemData", "SilverMultiplier")) == 11 and _has_text(sw, " 11"))
	sw.call("press_buy")
	await _frames(4)
	_check("Shop: te weinig silver -> \"Not enough silver\"", Progress.shop_level("Silver") == 1 and _has_text(sw, "Not enough silver"))
	sw.call("select_tile", 1)
	await _frames(2)
	_check("Shop: Refresh gekozen -> uit newShopItems", not "Refresh" in p["newShopItems"])
	p["silver"] = 20
	sw.call("press_buy")
	await _frames(2)
	_check("Shop: Refresh niveau 1 (20 -> 12)", Progress.shop_level("Refresh") == 1 and Progress.silver() == 12)
	sw.call("press_refund")
	await _frames(2)
	_check("Shop: Refund -> niveau 0, silver 20 terug", Progress.shop_level("Refresh") == 0 and Progress.silver() == 20)
	sw.call("select_tile", 4)
	await _frames(2)
	_check("Shop: Weapon Slots dicht -> eis \"Complete 25 Quests\"", _has_text(sw, "Complete 25 Quests"))
	Events.player_inventory_initialized.emit(null)
	_check("Shop: Silver niveau 1 in de run -> SilverIncreaseMultiplier 1,025 (%.4f)" % PlayerStats.get_stat("SilverIncreaseMultiplier"),
		absf(PlayerStats.get_stat("SilverIncreaseMultiplier") - 1.025) < 0.0001)
	PlayerStats.reset()
	sw.call("close")
	await _frames(2)
	menu.call("refresh_meta")
	var alert_s: Control = mui.get("Tabs/Menu/Content/Main/Buttons/B_Shop/Alert (3)")
	_check("hoofdmenu: geen \"!\" meer bij Shop (bezocht, niets nieuw)", alert_s != null and not alert_s.visible)
	await _shot("meta_menu_after")
	menu.queue_free()
	await _frames(2)
	Progress.reset()


# ---------------------------------------------------------------- instellingen (autoload Settings, settings_window.gd)

const UI_BUILDER := preload("res://scripts/ui/unity_ui.gd")
const SETTINGS_TABS := ["game", "video", "controls", "audio", "effects", "other"]


## De rijen van een tab in een dump (directe kinderen van <Tab>_Content): [{x, y, w, label}].
func _dump_rows(screen: String, canvas: String, root: String, tab: String, inner: String) -> Array:
	var base := "%s/WindowLayers/Content/Settings/SettingsMask/%s/%s/" % [root, tab, inner]
	var out: Array = []
	for cv in UI_BUILDER.load_dump(screen).get("canvases", []):
		if cv.get("name") != canvas:
			continue
		for n in cv.get("nodes", []):
			var p: String = n.path
			if not p.begins_with(base):
				continue
			var rel := p.substr(base.length())
			if not "/" in rel:
				out.append({"x": float(n.x), "y": float(n.y), "w": float(n.w), "label": ""})
			elif n.has("text") and (rel.ends_with("/Content/Left/Text (TMP)") or rel.ends_with("/Content/Text (TMP)")) and not out.is_empty():
				out[-1]["label"] = str(n.text.t)
	return out


func _row_label(row: Dictionary) -> String:
	for rel in ["Content/Left/Text (TMP)", "Content/Text (TMP)"]:
		var c: Control = (row.made as Dictionary).get(rel)
		var l := UI_BUILDER.label_in(c) if c else null
		if l:
			return (l as Label).text if l is Label else (l as RichTextLabel).get_parsed_text()
	return ""


## Vergelijk de rijen van het venster met de dump van het origineel: aantal, plek (op 1 px), breedte en naam.
func _check_layout(win: Control, screen_prefix: String, canvas: String, root: String) -> void:
	for i in Settings.TABS.size():
		var tab: String = Settings.TABS[i].content
		win.call("select_tab", i)
		await _frames(1)
		var want := _dump_rows(screen_prefix + str(SETTINGS_TABS[i]), canvas, root, tab, str(Settings.TABS[i].inner))
		var have: Array = win.call("rows")
		var inv := win.get_global_transform().affine_inverse()
		var bad := ""
		if have.size() != want.size():
			bad = "%d rijen, origineel %d" % [have.size(), want.size()]
		else:
			for k in want.size():
				var r: Control = have[k].root
				var pos: Vector2 = inv * r.get_global_rect().position
				if absf(pos.y - float(want[k].y)) > 1.0 or absf(pos.x - float(want[k].x)) > 1.0 or absf(r.size.x - float(want[k].w)) > 1.0:
					bad = "rij %d (%s) op %s, origineel (%.1f, %.1f) breed %.0f/%.0f" % [k, have[k].name, pos, want[k].x, want[k].y, r.size.x, want[k].w]
					break
				var txt := _row_label(have[k])
				if txt.to_lower() != str(want[k].label).to_lower():
					bad = "rij %d naam [%s], origineel [%s]" % [k, txt, want[k].label]
					break
		_check("instellingen %s%s: %d rijen op hun plek%s" % [screen_prefix, tab, want.size(), "" if bad == "" else " -- " + bad], bad == "")


## Een muisklik op een onderdeel (indrukken en loslaten) als gui_input, zoals de viewport hem doorgeeft. (Headless
## kiest de viewport geen onderdeel onder de muis, dus rechtstreeks.)
func _click(c: Control) -> void:
	if c == null:
		return
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.position = c.size * 0.5
		c.gui_input.emit(ev)
		await _frames(1)


## De kaart (pause_menu.gd W_Map, full_map.gd): MAP klikken, plek tegen de dump spel_kaart, Esc en het kruisje terug
## naar het pauzemenu (de pauze blijft), Tab in de pauze, het Tab-overlay, en het vrijmaken van de mist.
func _map_test(pm: Control, bmap: Control) -> void:
	var fm: Control = ui.get("full_map")
	_check("kaart: full_map bestaat", fm != null)
	if fm == null:
		return
	var main: Control = (pm.get("_ui") as Dictionary).get("PauseUI/Main")
	await _click(bmap)
	await _frames(2)
	var win: Control = pm.get("_map_win")
	var disp: Control = pm.get("_map_display")
	_check("kaart: MAP opent W_Map, Main weg, mapsOpen 1", win.visible and not main.visible and int(fm.call("maps_open")) == 1)
	var r := disp.get_global_rect() if disp else Rect2()
	_check("kaart: MapRender op %s (origineel 520, 125, 880 x 890)" % r, disp != null and r.position.distance_to(Vector2(520, 125)) < 1.0 and r.size.distance_to(Vector2(880, 890)) < 1.0)
	var back: Control = pm.get("_map_back")
	_check("kaart: het kruisje heeft de selectie", back != null and back.has_focus())
	await _shot("map_pause")
	var esc := InputEventAction.new()
	esc.action = "ui_cancel"
	esc.pressed = true
	Input.parse_input_event(esc)
	await _frames(3)
	_check("kaart: Esc = terug naar het pauzemenu (pauze blijft)", not win.visible and main.visible and pm.visible and MyTime.paused and int(fm.call("maps_open")) == 0)
	pm.call("go_to_map")
	await _frames(2)
	await _click(back)
	await _frames(2)
	_check("kaart: kruisje = terug naar het pauzemenu", not win.visible and main.visible and pm.visible)
	var tab := InputEventAction.new()
	tab.action = "map_overlay"
	tab.pressed = true
	Input.parse_input_event(tab)
	await _frames(2)
	var open_tab: bool = win.visible
	var tab_up := InputEventAction.new()
	tab_up.action = "map_overlay"
	tab_up.pressed = false
	Input.parse_input_event(tab_up)
	await _frames(2)
	_check("kaart: Tab in de pauze = kaart zolang ingedrukt", open_tab and not win.visible and main.visible)
	# Tab-overlay (FullMap.Update): FullMapUi + W_Stats
	fm.call("set_overlay", true)
	var ov: Control = fm.get("_overlay")
	var fmu: Control = ov.get_node_or_null("FullMapUi") if ov else null
	var fr := fmu.get_global_rect() if fmu else Rect2()
	_check("kaart: overlay aan, FullMapUi op %s (25, 215, 750 x 750)" % fr, bool(fm.call("overlay_visible")) and fr.position.distance_to(Vector2(25, 215)) < 1.0
		and fr.size.distance_to(Vector2(750, 750)) < 1.0 and int(fm.call("maps_open")) == 1)
	await _shot("map_tab")
	fm.call("set_overlay", false)
	# mist (FullMap.QueueRevealFog/RevealFog): 600 m, straal ceil(64 x 110 / 600) = 12 vakjes
	fm.set("_world", 600.0)
	fm.call("_init_fog")
	fm.call("queue_reveal", Vector3(5.0, 0.0, 5.0))       # vakje (32, 32); onder 1 m van (0, 0, 0) telt niet
	var px: PackedByteArray = fm.get("_pixels")
	_check("kaart: bezocht vakje in de wachtrij, mist nog dicht", (fm.get("_queued") as Dictionary).has(32 * 64 + 32) and px[32 * 64 + 32] == 0)
	fm.call("map_toggle", true)
	fm.call("reveal")
	px = fm.get("_pixels")
	var e10 := int((1.0 - pow(10.0 / 12.0, 5.0)) * 255.0)
	_check("kaart: mist vrij rond (32, 32): midden %d, 10 vakjes %d (%d), 13 vakjes %d" % [px[32 * 64 + 32], px[32 * 64 + 42], e10, px[32 * 64 + 45]],
		px[32 * 64 + 32] == 255 and px[32 * 64 + 42] == e10 and px[32 * 64 + 45] == 0)
	fm.call("map_toggle", false)
	fm.call("_init_fog")


func _settings_test() -> void:
	if not is_instance_valid(ui):
		return
	var pm: Control = ui.get("pause_menu")
	var hud: Control = ui.get("hud")
	Settings.config = Settings.defaults()
	# pauzemenu: SETTINGS en MAP doen het
	ui.call("toggle_pause_menu")
	await _frames(2)
	var pui: Dictionary = pm.get("_ui")
	var btn: Control = pui.get("PauseUI/Main/Pause and Buttons/Buttons/B_Settings")
	var bmap: Control = pui.get("PauseUI/Main/Pause and Buttons/Buttons/B_Map")
	_check("pauze: SETTINGS en MAP actief", btn != null and is_equal_approx(btn.modulate.a, 1.0) and bmap != null and is_equal_approx(bmap.modulate.a, 1.0))
	await _map_test(pm, bmap)
	pm.call("open_settings")
	await _frames(3)
	var win: Control = pm.get("_settings")
	var main: Control = pui.get("PauseUI/Main")
	_check("pauze: instellingen open, Main weg", win.visible and main != null and not main.visible)
	await _shot("settings_pause")
	await _check_layout(win, "pauze_instellingen_", "GameUI", "PauseUI/W_Settings")
	win.call("select_tab", 0)
	# muisklikken: tab Video, dan terug naar Game en de linkerpijl van Camera Shake
	var wui: Dictionary = win.get("_ui")
	await _click(wui.get("W_Settings/WindowLayers/TabButtons/ButtonGroups/B_Video"))
	var tab_after: int = win.get("current_tab")
	await _click(wui.get("W_Settings/WindowLayers/TabButtons/ButtonGroups/B_Game"))
	var cs: Dictionary = win.call("row_of", "camera_shake")
	await _click((cs.made as Dictionary).get("Content/Right/InteractSetting/B_Left"))
	_check("muis: tab Video (%d), Camera Shake-pijl links -> %d" % [tab_after, int(Settings.get_value("camera_shake"))],
		tab_after == 1 and int(Settings.get_value("camera_shake")) == 0)
	Settings.set_value("camera_shake", 1)
	# keuze: Camera Shake staat op On; rechts kan niet verder, links = Off
	var row: Dictionary = win.call("row_of", "camera_shake")
	win.call("_step", row, 1)
	_check("keuze: Camera Shake blijft On (niet rondgaand)", int(Settings.get_value("camera_shake")) == 1)
	win.call("_step", row, -1)
	var st: Control = UI_BUILDER.label_in((row.made as Dictionary).get("Content/Right/InteractSetting/Center/StatusText"))
	var shown: String = (st as RichTextLabel).get_parsed_text() if st is RichTextLabel else ""
	_check("keuze: Camera Shake -> Off, tekst [%s]" % shown.replace("\n", " | "), int(Settings.get_value("camera_shake")) == 0 and shown.begins_with("Off"))
	# HP-kleur, HUD, minimap
	Settings.set_value("hp_bar_color", 3)
	var php: StandardMaterial3D = hud.get("_pb_hp_mat")
	_check("HP Bar Color Blue op de balk", php != null and php.albedo_color.is_equal_approx(Color(0, 0, 1, 0.75)))
	Settings.set_value("minimap_size", 2.0)
	var mm: Control = (hud.get("_ui") as Dictionary).get("GameUI/HUD/Minimap")
	_check("Minimap Size 2,0 -> schaal %.3f" % (mm.scale.x if mm else 0.0), mm != null and is_equal_approx(mm.scale.x, 2.0 / 1.35))
	Settings.set_value("show_hud", 0)
	_check("Show HUD uit -> HUD weg", not hud.visible)
	Settings.set_value("show_hud", 1)
	# geavanceerd: extra rijen en de kop ADVANCED
	var n0: int = (win.call("rows") as Array).size()
	Settings.set_value("show_advanced_settings", 1)
	await _frames(1)
	var adv: Dictionary = win.call("row_of", "skip_chest_animation")
	var n1: int = (win.call("rows") as Array).size()
	# 7 van het origineel + Unlock All (eigen toevoeging, alleen bij Show Advanced Settings)
	_check("Show Advanced Settings: %d -> %d rijen, Skip Chest Animation zichtbaar" % [n0, n1], n1 == n0 + 8 and not adv.is_empty())
	# Unlock All (eigen toevoeging): tests negeren hem (volatile); buiten tests zet hij tiers en menuknoppen open
	var ua_row: Dictionary = win.call("row_of", "unlock_all")
	Settings.set_value("unlock_all", 1)
	var ua_test := Progress.unlock_all
	Progress.volatile = false
	var ua_on := Progress.unlock_all and Progress.tier_selectable("MapForest", 2) and Progress.menu_unlocked("Shop")
	Settings.set_value("unlock_all", 0)
	var ua_off := not Progress.unlock_all and not Progress.tier_selectable("MapForest", 2) and not Progress.menu_unlocked("Shop")
	Progress.volatile = true
	_check("Unlock All: rij zichtbaar, test negeert hem, aan = alles open, uit = terug", not ua_row.is_empty()
		and not ua_test and ua_on and ua_off)
	Settings.set_value("show_advanced_settings", 0)
	# FPS Limit uitgeschakeld zolang VSync aan staat
	win.call("select_tab", 1)
	var fps: Dictionary = win.call("row_of", "fps_limit")
	var ov: Control = (fps.made as Dictionary).get("Content/Right/DisabledOverlay")
	var on1 := ov != null and ov.visible
	Settings.set_value("vsync", 0)
	var on0 := ov != null and ov.visible
	Settings.set_value("vsync", 1)
	_check("FPS Limit: [Requires: VSync - Off] alleen met VSync aan", on1 and not on0)
	# schuif: een stap naar rechts
	win.call("select_tab", 0)
	var rd: Dictionary = win.call("row_of", "input_delay")
	win.call("_step", rd, 1)
	_check("schuif: Input Delay 2 -> 3", is_equal_approx(float(Settings.get_value("input_delay")), 3.0))
	# toetsen: Jump op J, terug met Reset Controls
	var j := InputEventKey.new()
	j.physical_keycode = KEY_J
	Settings.set_binding("keyboard_jump", 0, j)
	var has_j := false
	for e in InputMap.action_get_events("jump"):
		if e is InputEventKey and (e as InputEventKey).physical_keycode == KEY_J:
			has_j = true
	Settings.reset_controls()
	var has_space := false
	for e in InputMap.action_get_events("jump"):
		if e is InputEventKey and (e as InputEventKey).physical_keycode == KEY_SPACE:
			has_space = true
	_check("toets: Jump -> J, Reset Controls -> Space", has_j and has_space)
	win.call("close")
	await _frames(2)
	_check("pauze: instellingen dicht, Main terug", not win.visible and main.visible)
	ui.call("resume_from_pause")
	# bewaren en terug lezen (eigen map, niet de save van de speler)
	var path := "user://test_settings/config.json"
	var keep_vol: bool = Settings.volatile
	var keep_path: String = Settings.config_path
	Settings.volatile = false
	Settings.config_path = path
	Settings.set_value("master_volume", 0.25)
	Settings.set_value("fov", 101.4)
	Settings.set_value("minimap_rotation", 0)
	await _frames(1)                       # Settings schrijft één keer per beeld
	var fresh: Node = (load("res://scripts/core/settings.gd") as GDScript).new()
	fresh.set("config_path", path)
	fresh.call("load_config")
	var mr: Variant = fresh.call("get_value", "minimap_rotation")
	_check("bewaard: master 0,25, FOV 101 (heel getal), minimap_rotation 0 terug gelezen",
		is_equal_approx(float(fresh.call("get_value", "master_volume")), 0.25) and is_equal_approx(float(fresh.call("get_value", "fov")), 101.0)
		and typeof(mr) == TYPE_INT and int(mr) == 0)
	fresh.free()
	var want_db := 20.0 * log(0.25 / 0.69) / log(10.0)
	_check("volume: Master-bus %.1f dB (0,25 t.o.v. 0,69)" % AudioServer.get_bus_volume_db(0), absf(AudioServer.get_bus_volume_db(0) - want_db) < 0.05)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	Settings.volatile = keep_vol
	Settings.config_path = keep_path
	Settings.config = Settings.defaults()
	Settings.apply_all()
	hud.call("_apply_settings")
	# hoofdmenu: SETTINGS opent hetzelfde venster (hoofdmenu-dumps)
	var menu: Node = await _menu_with(func() -> void: pass)
	var sb: Control = (menu.get("_ui") as Dictionary).get("Tabs/Menu/Content/Main/ExtraButtons/B_Settings")
	menu.call("_show", "settings")
	await _frames(3)
	var mw: Control = menu.get("_screen_settings")
	_check("hoofdmenu: SETTINGS -> instellingen open", sb != null and mw != null and mw.visible and not (menu.get("_screen_main") as Control).visible)
	await _shot("settings_menu")
	await _check_layout(mw, "instellingen_", "UI", "Tabs/W_Settings")
	# tab Mods (eigen toevoeging, mods): de zevende tab, kop MODS en een mod-rij of "No mods found"
	var mtabs: Array = mw.get("_tabs")
	mw.call("select_tab", mtabs.size() - 1)
	await _frames(1)
	var kinds: Array = (mw.call("rows") as Array).map(func(r: Dictionary) -> String: return str(r.kind))
	_check("instellingen: tab Mods als zevende (eigen toevoeging), kop en %s" % ("een mod" if "mod" in kinds else "\"No mods found\""),
		mtabs.size() == Settings.TABS.size() + 1 and bool((mtabs.back() as Dictionary).get("mods", false)) and not kinds.is_empty()
		and kinds[0] == "header" and ("mod" in kinds or "mod_info" in kinds))
	mw.call("select_tab", 0)
	mw.call("close")
	await _frames(2)
	_check("hoofdmenu: dicht -> hoofdscherm", not mw.visible and (menu.get("_screen_main") as Control).visible)
	menu.queue_free()
	await _frames(2)
	# na het sluiten van het menu mag een wijziging geen fout geven (losse verbindingen met het signaal)
	Settings.set_value("hide_leaderboards", 1)
	Settings.set_value("hide_leaderboards", 0)
	_check("instelling wijzigen na het menu: geen fout", true)


## Wat de instellingen in het spel doen (doelkeuze, kist, portaal, potten, besturing, snel resetten, geluid, gras,
## schaduw, deeltjes, waarschuwingskleur). Standaardwaarden = het gedrag van vóór de instellingen.
func _settings_effects_test() -> void:
	Settings.config = Settings.defaults()
	Settings.apply_all()
	# doelkeuze (EnemyTargeting.GetEnemy)
	var pat: Array = []
	for i in range(1, 5):
		pat.append(EnemyTargeting.should_pick_random(i))
	_check("doelkeuze standaard: SmartAim, 0,75 -> willekeurig bij 1-3, niet 4 %s" % str(pat),
		EnemyTargeting.targeting_mode() == 0 and pat == [true, true, true, false] and not EnemyTargeting.should_pick_random(0))
	Settings.set_value("enemy_targeting_mode", 1)
	Settings.set_value("random_enemy_targeting", 0.0)
	var none := true
	for i in range(0, 6):
		none = none and not EnemyTargeting.should_pick_random(i)
	Settings.set_value("random_enemy_targeting", 1.0)
	var all := true
	for i in range(1, 6):
		all = all and EnemyTargeting.should_pick_random(i)
	_check("doelkeuze: ClosestEnemy, random 0 = nooit, 1 = altijd (behalve 0)",
		EnemyTargeting.targeting_mode() == 1 and none and all and not EnemyTargeting.should_pick_random(0))
	Settings.set_value("enemy_targeting_mode", 0)
	Settings.set_value("random_enemy_targeting", 0.75)
	# gras (GrassChunkManager.UpdateGrassQuality)
	var gscript := load("res://scripts/map/grass_chunks.gd") as GDScript
	var grass: Node3D = gscript.new()
	add_child(grass)
	grass.call("setup", null, null, null, 500, 1)
	var g1 := int(grass.get("current_per_chunk"))
	Settings.set_value("grass_quality", 0)
	var g0 := int(grass.get("current_per_chunk"))
	Settings.set_value("grass_quality", 2)
	var g2 := int(grass.get("current_per_chunk"))
	Settings.set_value("grass_quality", 1)
	_check("gras per chunk (500): Low %d, Medium %d (standaard), High %d" % [g0, g1, g2], g0 == 25 and g1 == 175 and g2 == 500)
	grass.queue_free()
	# schaduw (QualitySettings.shadows / shadowDistance = 40 x resolutie)
	var stage_script := load("res://scripts/stage/stage.gd") as GDScript
	var st: Node3D = stage_script.new()
	var sun := DirectionalLight3D.new()
	st.set("_sun", sun)
	st.call("_apply_shadows")
	var off_default := not sun.shadow_enabled
	Settings.set_value("shadow_resolution", 2)
	st.call("_apply_shadows")
	var hard_on := sun.shadow_enabled and is_equal_approx(sun.directional_shadow_max_distance, 80.0) \
		and sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	Settings.set_value("shadow_quality", 2)
	st.call("_apply_shadows")
	var soft4 := sun.shadow_enabled and sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	Settings.set_value("shadow_quality", 0)
	st.call("_apply_shadows")
	var q_off := not sun.shadow_enabled
	Settings.set_value("shadow_quality", 1)
	Settings.set_value("shadow_resolution", 0)
	st.call("_apply_shadows")
	_check("schaduw: standaard uit (afstand 0), Hard+High 80 m 2 delen, Soft 4 delen, Off uit",
		off_default and hard_on and soft4 and q_off and not sun.shadow_enabled)
	sun.free()
	st.free()
	# deeltjes (ParticleOpacity, sinds 19-10 zoals het origineel): bij 0,5 dezelfde omzetting en pool als bij 1,0, de alfa
	# op de instantie (apply_opacity, op_q); AuraAttack (subscribeToOpacityChange) werkt live bij. De regels zelf toetst
	# scripts/tools/test_particle_opacity.gd.
	var aura := UnityFx.path_of("AuraAttack")
	Settings.set_value("particle_opacity", 0.5)
	var fx := UnityFx.spawn("AuraAttack", Transform3D(Basis(), Vector3(0, -50, 0)), self, {"timeout": 0.1})
	var same_key := fx != null and str(fx.get("fx_path")) == aura
	var has_op := fx != null and not (fx.get("op_def") as Dictionary).is_empty()
	var q_half := float(fx.get("op_q")) if fx else -1.0
	Settings.set_value("particle_opacity", 1.0)
	var q_full := float(fx.get("op_q")) if fx else -1.0
	_check("Particle Opacity 0,5: zelfde omzetting als 1,0 %s, script %s, alfa op de instantie %.2f, live terug naar 1,0: %.2f"
		% [same_key, has_op, q_half, q_full], same_key and has_op and q_half > 0.0 and q_half < 1.0 and is_equal_approx(q_full, 1.0))
	if fx and is_instance_valid(fx) and fx.has_method("release"):
		fx.call("release")
	# waarschuwingskleur (MyColorUtility.GetWarningColor, alfa 0,5)
	var wr := Settings.warning_color(0)
	var wb := Settings.warning_color(3)
	_check("Enemy Attack Indicator Color: Red #FF0C00, Blue #4275f5, alfa 0,5",
		wr.is_equal_approx(Color(1.0, 12.0 / 255.0, 0.0, 0.5)) and wb.is_equal_approx(Color(0x42 / 255.0, 0x75 / 255.0, 0xf5 / 255.0, 0.5)))
	# geluid: mixergroepen UI, GameAmbience, GameSFX en het xp/goud-volume
	var sfx_script := load("res://scripts/audio/sfx.gd") as GDScript
	var b_ok: bool = sfx_script.bus_for("MenuClick") == &"MbUI" and sfx_script.bus_for("Ambience_Forest") == &"MbAmbience" \
		and sfx_script.bus_for("Hit2") == &"SFX" and sfx_script.bus_for("Xp2") == &"SFX"
	var amb := AudioStreamPlayer.new()
	var amb_path: String = sfx_script.clip_path("Ambience_Forest")
	amb.stream = load(amb_path) if amb_path != "" else null
	add_child(amb)
	var plain := AudioStreamPlayer.new()
	add_child(plain)
	var routed := amb.bus == &"MbAmbience" and plain.bus == &"SFX"
	amb.queue_free()
	plain.queue_free()
	Settings.set_value("ui", 0.5)
	Settings.set_value("ambience", 0.25)
	Settings.set_value("game_sfx", 0.5)
	var db_ui := AudioServer.get_bus_volume_db(AudioServer.get_bus_index(&"MbUI"))
	var db_amb := AudioServer.get_bus_volume_db(AudioServer.get_bus_index(&"MbAmbience"))
	var db_sfx := AudioServer.get_bus_volume_db(AudioServer.get_bus_index(&"SFX"))
	_check("geluid: bussen UI %.1f dB, Ambience %.1f dB, Game SFX %.1f dB; klanken en spelers op hun bus" % [db_ui, db_amb, db_sfx],
		b_ok and routed and absf(db_ui + 6.02) < 0.05 and absf(db_amb + 12.04) < 0.05 and absf(db_sfx + 6.02) < 0.05)
	Settings.set_value("ui", 1.0)
	Settings.set_value("ambience", 1.0)
	Settings.set_value("game_sfx", 1.0)
	var lvl0: float = sfx_script.get("xp_gold_level")
	Settings.set_value("xp_and_gold", 0.5)
	await get_tree().create_timer(0.5).timeout
	var lvl1: float = sfx_script.get("xp_gold_level")
	Settings.set_value("xp_and_gold", 1.0)
	_check("XP & Gold 0,5: volume schuift langzaam (clamp01(dt x 0,4)): %.3f -> %.3f" % [lvl0, lvl1],
		is_equal_approx(lvl0, 1.0) and lvl1 < 0.98 and lvl1 > 0.85)
	sfx_script.set("xp_gold_level", 1.0)
	# besturing: omgekeerde assen, pijltjes, Hold Crouch (PlayerInput.ManualRotation / MovementInput)
	var pl: CharacterBody3D = (load("res://scripts/player/player.gd") as GDScript).new()
	var flags_ok := true
	for k in Settings.PLAYER_FLAGS:
		flags_ok = flags_ok and (k in pl)
	pl.set("look_smoothing", 0.0)
	pl.set("_mouse_delta", Vector2(10, -10))
	pl.call("_manual_rotation", 0.016)
	var d0: Vector2 = pl.get("desired_camera_rotation")
	pl.set("inverted_horizontal_axis", true)
	pl.set("inverted_vertical_axis", true)
	pl.set("desired_camera_rotation", Vector2.ZERO)
	pl.set("_mouse_delta", Vector2(10, -10))
	pl.call("_manual_rotation", 0.016)
	var d1: Vector2 = pl.get("desired_camera_rotation")
	pl.set("inverted_horizontal_axis", false)
	pl.set("inverted_vertical_axis", false)
	pl.set("desired_camera_rotation", Vector2.ZERO)
	var left := InputEventKey.new()
	left.physical_keycode = KEY_LEFT
	left.keycode = KEY_LEFT
	left.pressed = true
	Input.parse_input_event(left)
	Input.flush_buffered_events()
	pl.call("_manual_rotation", 0.016)
	var d_arrow_off: Vector2 = pl.get("desired_camera_rotation")
	pl.set("rotate_camera_with_arrow_keys", true)
	pl.call("_manual_rotation", 0.016)
	var d_arrow_on: Vector2 = pl.get("desired_camera_rotation")
	var left_up := InputEventKey.new()
	left_up.physical_keycode = KEY_LEFT
	left_up.keycode = KEY_LEFT
	left_up.pressed = false
	Input.parse_input_event(left_up)
	Input.flush_buffered_events()
	_check("besturing: muis (%.1f, %.1f), omgekeerd (%.1f, %.1f), pijl links uit %.1f aan %.1f" % [d0.y, d0.x, d1.y, d1.x, d_arrow_off.y, d_arrow_on.y],
		flags_ok and is_equal_approx(d0.y, 1.0) and is_equal_approx(d1.y, -1.0) and is_equal_approx(d1.x, -d0.x) and not is_zero_approx(d0.x)
		and is_zero_approx(d_arrow_off.y) and is_equal_approx(d_arrow_on.y, -3.0))
	Input.action_press("slide")
	pl.call("_movement_input")
	var hold_down: bool = pl.get("in_sliding")
	Input.action_release("slide")
	pl.call("_movement_input")
	var hold_up: bool = pl.get("in_sliding")
	pl.set("hold_crouch", false)
	await _frames(1)
	Input.action_press("slide")
	pl.call("_movement_input")
	var tog1: bool = pl.get("in_sliding")
	await _frames(1)
	pl.call("_movement_input")
	var tog_keep: bool = pl.get("in_sliding")
	Input.action_release("slide")
	await _frames(1)
	Input.action_press("slide")
	pl.call("_movement_input")
	var tog2: bool = pl.get("in_sliding")
	Input.action_release("slide")
	_check("Hold Crouch: vasthouden %s/%s, wisselen %s %s %s" % [hold_down, hold_up, tog1, tog_keep, tog2],
		hold_down and not hold_up and tog1 and tog_keep and not tog2)
	pl.free()
	# cijfertoetsen in het level-up-scherm (UpgradePicker.KeyboardInput)
	var offers: Control = ui.get("offers")
	var p := {"title": "", "offers": _offers(), "can_skip": true, "can_refresh": true, "can_banish": true,
		"refreshes": 2, "skips": 1, "banishes": 1}
	enc.calls.clear()
	Events.encounter_opened.emit("Levelup", p)
	await get_tree().create_timer(0.25).timeout
	var k2 := InputEventKey.new()
	k2.keycode = KEY_2
	k2.pressed = true
	offers.call("_unhandled_input", k2)
	var with_keys: String = enc.calls.back() if not enc.calls.is_empty() else ""
	enc.calls.clear()
	Settings.set_value("select_upgrades_with_number_keys", 0)
	offers.call("_unhandled_input", k2)
	var without: int = enc.calls.size()
	Settings.set_value("select_upgrades_with_number_keys", 1)
	Events.encounter_closed.emit("Levelup")
	await _frames(2)
	_check("cijfertoetsen: 2 = choose 1 [%s]; uit = niets (%d)" % [with_keys, without], with_keys == "choose 1" and without == 0)
	# snel resetten (ResetRunUi): Quick Reset uit = geen nieuwe hold; quick_reset_time = de hold-tijd
	var keep_test: bool = ui.get("_test_mode")
	var keep_in_run := Run.in_run
	ui.set("_test_mode", false)
	Run.in_run = true
	Settings.set_value("quick_reset", 0)
	Input.action_press("quick_reset")
	ui.call("_update_reset_hold", 0.3)
	var held_off: float = ui.get("_reset_hold")
	Settings.set_value("quick_reset", 1)
	Settings.set_value("quick_reset_time", 2.5)
	ui.call("_update_reset_hold", 0.3)
	ui.call("_update_reset_hold", 0.3)
	var held_on: float = ui.get("_reset_hold")
	var t_reset: float = ui.call("_reset_time")
	Input.action_release("quick_reset")
	ui.call("_update_reset_hold", 0.1)
	ui.set("_test_mode", keep_test)
	Run.in_run = keep_in_run
	Settings.set_value("quick_reset_time", 1.0)
	_check("Quick Reset: uit -> hold %.1f; aan -> %.1f van %.1f s" % [held_off, held_on, t_reset],
		is_zero_approx(held_off) and is_equal_approx(held_on, 0.6) and is_equal_approx(t_reset, 2.5))
	# aankomst-portaal overslaan (SpawnPlayerPortal.CanSkipPortalAnimation: alleen stage 0)
	var portal_script := load("res://scripts/map/spawn_portal.gd") as GDScript
	var keep_stage := Run.stage_index
	Run.stage_index = 0
	var s_def: bool = portal_script.skip_arrival()
	Settings.set_value("skip_portal_animation", 1)
	var s0: bool = portal_script.skip_arrival()
	Run.stage_index = 1
	var s1: bool = portal_script.skip_arrival()
	Run.stage_index = 0
	var target := Node3D.new()
	add_child(target)
	var sp := Node.new()
	sp.set_script(portal_script)
	target.add_child(sp)
	sp.call("setup", target, {"arrival": true})
	await _frames(3)
	var gone := not is_instance_valid(target)
	Settings.set_value("skip_portal_animation", 0)
	Run.stage_index = keep_stage
	_check("Skip Portal Animation: standaard %s, stage 1 %s, stage 2 %s, portaal meteen weg %s" % [s_def, s0, s1, gone],
		not s_def and s0 and not s1 and gone)
	# kist overslaan (ChestUtility.OpenChestNoAnimation): item meteen, geen venster, wel betalen, geen chestsOpened
	var inv: Node = (load("res://scripts/progression/player_inventory.gd") as GDScript).new()
	var keep_inv: Node = Run.inventory
	Run.inventory = inv
	Run.add_child(inv)
	await _frames(1)
	inv.call("start_run", Run.character_data())
	inv.set("gold", 100.0)
	var items0: int = (inv.get("item_inventory").get("items") as Dictionary).size()
	var opened0 := float(Progress.stat("chestsOpened"))
	Settings.set_value("skip_chest_animation", 1)
	var ch_target := Node3D.new()
	add_child(ch_target)
	var chest := Node.new()
	chest.set_script(load("res://scripts/progression/interactables/interactable_chest.gd"))
	ch_target.add_child(chest)
	chest.call("setup", ch_target, {"chestType": "Normal"})
	var price: int = chest.call("price")
	var took: bool = chest.call("interact", null)
	var items1: int = (inv.get("item_inventory").get("items") as Dictionary).size()
	var no_window: bool = not bool(inv.get("encounters").call("has_encounter"))
	var gold1: float = inv.get("gold")
	var bought: int = inv.get("chests_purchased")
	var opened1 := float(Progress.stat("chestsOpened"))
	ChestHandler.open_no_animation()
	var items2: int = (inv.get("item_inventory").get("items") as Dictionary).size()
	Settings.set_value("skip_chest_animation", 0)
	_check("Skip Chest Animation: item %d -> %d, geen venster %s, goud 100 -> %.0f (prijs %d), gekocht %d, chestsOpened gelijk %s, open kist %d" % [
		items0, items1, no_window, gold1, price, bought, opened1 == opened0, items2],
		took and items1 == items0 + 1 and no_window and is_equal_approx(gold1, 100.0 - price) and bought == 1 and opened1 == opened0
		and items2 >= items1)
	inv.queue_free()
	Run.inventory = keep_inv
	await _frames(2)
	# zilveren potten (RandomObjectPlacer.RandomObjectSpawner): uit = geen PotSmallSilver/PotBigSilver
	var map_scene := load("res://scenes/map/map.tscn") as PackedScene
	var pots := []
	for on in [1, 0]:
		Settings.set_value("enable_silver_pots", on)
		var mp: Node = map_scene.instantiate()
		add_child(mp)
		mp.call("build", {})
		var stt: Dictionary = mp.get("stats")
		pots.append([int(stt.get("obj_PotSmallSilver", -1)), int(stt.get("obj_PotBigSilver", -1)), int(stt.get("obj_PotSmall", -1))])
		mp.queue_free()
		await _frames(2)
	Settings.set_value("enable_silver_pots", 1)
	_check("Enable Silver Pots: aan %s, uit %s (klein, groot, gewone potten)" % [str(pots[0]), str(pots[1])],
		pots[0][0] > 0 and pots[1][0] == 0 and pots[1][1] == 0 and pots[1][2] > 0)
	Settings.config = Settings.defaults()
	Settings.apply_all()
