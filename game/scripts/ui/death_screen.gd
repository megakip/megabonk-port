extends Control
## Sterfscherm (DeathScreen + DeathStatsUi + GameOverDamageSourcesUi). Verloop vanaf HP 0 (doc 4 §8.1, C/DeathScreen.c, GameManager.c) [B]:
##   0,0 s  A_Died: de muziek stopt hard (MusicController) -- stage_audio.gd
##   0,1 s  MyTime.Pause(), geluid DeathImpact (volume 0,5) -- speler (pauze) en stage_audio.gd (geluid)
##   0,1-2,1 s  de speler valt om (player.gd DeathSequence); daarna Run.end_run(false) -> Events.game_over -> start() hier
##   2,1 s  StartDeathScreen: BlocksUI 2,0 s (geluid Blocks2, volume 0,33): zwarte blokken lopen over het beeld (InQuad)
##   4,1 s  DeathUi: zwarte achtergrond, de tekst "you ded" groeit en wordt zichtbaar (alfa/schaal OutCirc, na 0,6 s tot 3,6 s)
##   5,3 s  de knop CONFIRM; daarna de statistiekenvensters Summary en Damage, en CONFIRM gaat naar het menu.
## De val-animatie van de speler en de dood-camera (laag "Player") doet de speler/camera, niet de UI. [O]

signal confirmed                         # CONFIRM op het "you ded"-scherm

const K := preload("res://scripts/ui/ui_kit.gd")
const SP := preload("res://scripts/ui/stats_panel.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const MUSIC := preload("res://scripts/audio/music_player.gd")

const T_BLOCKS := 2.0          # DeathScreenBlocksUI [B]
const T_CONTINUE := 1.2        # Continue-knop na het venster [B]
const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const DUMP := "dood_8s"
const PLAYER_BIT := 1 << 7              # Godot render-laag 8 = Unity-laag 7 "Player" (player_renderer.gd)
const STATS_DUMP := "spel_dood"
const SW := "GameUI/DeathScreen/StatsWindows"
const DMG_LIST := SW + "/W_Damage/WindowLayers/Content/ScrollRect/ContentEntries"
const SUM := SW + "/W_Stats/WindowLayers/Content"
const INV := SUM + "/Inventory/ItemsContainerWeapons"
# schaderegels in ContentEntries (35, 145): InfoEntry op y 165 (30 hoog), de eerste Entry op y 200 (50 hoog), dus
# 5 tussenruimte -> elke 55 px [M]
const ENTRY_X := 15.0
const ENTRY_Y0 := 55.0
const ENTRY_PITCH := 55.0
const ITEM_COLS := 9                    # vakjes van 60 elke 65 px in een rij van 640 breed [A]
const QUEST_LIST := SW + "/W_Quests/WindowLayers/Content/ScrollRect/ContentEntries"
# een QuestEntry (525 x 86) staat in ContentEntries (1335, 145) op (1355, 160): dump spel_dood_quest, gemeten met
# "activate" op het sjabloon in het origineel (scenario beeld_dood_quests) [M]; tussenruimte zoals de Damage-lijst [A]
const QUEST_DUMP := "spel_dood_quest"
const QUEST_POS := Vector2(20, 15)
const QUEST_PITCH := 91.0
const QUICK_QUESTS := preload("res://scripts/ui/quick_quests.gd")
const QUEST_SOUND := "AudioClip:AchievementPopup@sharedassets1.assets#2137"   # [A] zelfde als de melding
# soort van wat een quest vrijspeelt, voor "<sprite name=unlock> Soort: Naam" (MyAchievement.GetUnlockedString) [A]
const UNLOCK_KIND := {"CharacterData": "Character", "WeaponData": "Weapon", "TomeData": "Tome", "ItemData": "Item",
	"MapData": "Map", "SkinData": "Skin", "HatData": "Hat", "ShopItemData": "Shop"}

var _blocks: ColorRect
var _bg: ColorRect
var _ded: Control
var _confirm: Control
var _stats: Dictionary = {}
var _tween: Tween
var _stage_box: Control
var _player_view: Control
var _vp: SubViewport
var _dcam: Camera3D
var _sw: Dictionary = {}
var _cont: Control                       # CONFIRM van de statistieken (W_Stats/Buttons/B_Continue)
var _confirm_used := false               # "you ded"-CONFIRM is al ingedrukt: een tweede A doet niets (zie de knop hieronder)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


## instant = true: meteen de eindtoestand van het "you ded"-scherm (testscène).
func start(stats: Dictionary, instant: bool = false) -> void:
	_stats = stats
	_build()
	visible = true
	if instant:
		_bg.color.a = 1.0
		_player_view.visible = true
		_ded.visible = true
		_ded.modulate.a = 1.0
		_ded.scale = Vector2.ONE
		_confirm.visible = true
		return
	MyTime.pause()                           # de speler pauzeerde al op 0,1 s; hier voor de zekerheid
	_tween = create_tween()
	_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_tween.tween_callback(func() -> void:
		_blocks.visible = true
		SFX.play("Blocks2", -9.0))
	_tween.tween_method(func(p: float) -> void:
		(_blocks.material as ShaderMaterial).set_shader_parameter("progress", p * p), 0.0, 1.0, T_BLOCKS)   # InQuad
	_tween.tween_callback(func() -> void:
		_blocks.visible = false
		_bg.color.a = 1.0
		_player_view.visible = true
		_ded.visible = true
		_pop_text())
	_tween.tween_interval(0.6 + T_CONTINUE)
	_tween.tween_callback(_show_confirm)


## "you ded": na 0,6 s begint de groei, na 3,0 s verder is hij vol (fadeTimer -0,2, +dt/3, alfa en OutCirc-schaal) [B].
func _pop_text() -> void:
	_ded.pivot_offset = _ded.size * 0.5
	_ded.modulate.a = 0.0
	_ded.scale = Vector2.ZERO
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_interval(0.6)
	tw.tween_method(func(t: float) -> void:
		var c := sqrt(1.0 - pow(t - 1.0, 2.0))          # OutCirc
		_ded.modulate.a = t
		_ded.scale = Vector2(c, c), 0.0, 1.0, 3.0)


func _show_confirm() -> void:
	_confirm.visible = true
	_confirm.scale = Vector2.ZERO
	_confirm.pivot_offset = _confirm.size * 0.5
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(_confirm, "scale", Vector2.ONE, 0.5).set_trans(Tween.TRANS_CIRC).set_ease(Tween.EASE_OUT)
	_confirm.grab_focus()


func _build() -> void:
	for c in get_children():
		c.queue_free()
	_stage_box = null                    # queue_free is pas aan het eind van het beeld: het oude overzicht telt niet meer mee
	_cont = null
	_confirm_used = false
	_bg = K.rect(Color(0, 0, 0, 0.0))
	_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_bg.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_bg)
	# blokken-overgang (DeathScreenBlocksUI, shader m_deathScreen _BlockSize 0,1; het patroon is niet geëxporteerd) [O]
	_blocks = ColorRect.new()
	_blocks.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_blocks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = """shader_type canvas_item;
uniform float progress = 0.0;
uniform vec2 blocks = vec2(32.0, 18.0);
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
void fragment() {
	vec2 g = floor(UV * blocks);
	float h = hash(g);
	COLOR = vec4(0.0, 0.0, 0.0, step(h, progress * 1.05));
}"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	_blocks.material = mat
	_blocks.visible = false
	add_child(_blocks)
	# het personage over het zwart (DeathCamera: dezelfde plek als de spelerscamera, alleen laag "Player",
	# in een RenderTexture die DeadPlayerRender over het hele scherm toont) [B]
	_player_view = _make_player_view()
	add_child(_player_view)
	move_child(_player_view, 1)
	# tekst en knop op de plek van het origineel (UI-dump dood_8s, canvas GameUI) [M]:
	#   T_Text (329, 130, 1263 x 118): "you ded" + "<size=45%><alpha=#88>" + regel 2 "maybe him skill issue?", alagard 62
	#   B_Continue (853, 830, 214 x 80): MyButtonNew #5e5e5e met "CONFIRM" (32)
	var dump := UNITY_UI.load_dump(DUMP)
	var keep := ["GameUI/DeathScreen/DeathUi/T_Text", "GameUI/DeathScreen/B_Continue"]
	var made := UNITY_UI.build(dump, "GameUI", self, func(path: String) -> bool:
		for k in keep:
			if path == k or path.begins_with(k + "/") or String(k).begins_with(path + "/"):
				return false
		return true)
	_ded = made.get("GameUI/DeathScreen/DeathUi/T_Text", Control.new())
	var lab := UNITY_UI.label_in(_ded)
	if lab:
		var msg: String = Data.text("Game_RoundOver/DEATH_TEXT", "you ded{newline}maybe him skill issue?")
		UNITY_UI.set_text(lab, msg.replace("{newline}", "<size=45%><alpha=#88>" + char(10)), 0, 62.0)
		# twee regels van verschillende grootte (62 en 45 % = 28): TMP centreert het blok ascender(62) .. descender(28);
		# Godot telt ook regelafstand na de laatste regel mee (blok 21 px te hoog). Zelf bovenaan uitlijnen en het blok
		# in het vak centreren zoals TMP [M] (beeld_dood: eerste basislijn op ~183, origineel ~182-184).
		var f := lab.get_theme_font("normal_font")
		if f and lab is RichTextLabel:
			var sep := float(lab.get_theme_constant("line_separation"))
			var block := f.get_ascent(62) + f.get_descent(62) + sep + f.get_ascent(28) + f.get_descent(28)
			var dy := (_ded.size.y - block) * 0.5
			(lab as RichTextLabel).vertical_alignment = VERTICAL_ALIGNMENT_TOP
			lab.clip_contents = false
			lab.offset_top += dy
			lab.offset_bottom += dy
	_ded.visible = false
	_confirm = made.get("GameUI/DeathScreen/B_Continue", Control.new())
	_confirm.visible = false
	UNITY_UI.hook_button(_confirm, func() -> void:
		# Na de eerste A opent Tier Victory (2,75 s) of NEW RECORD (0,5 s) en neemt pas dan de focus. Tot dan bleef deze knop
		# werken: een tweede A (ongeduld, of door de Switch-lader herhaald na een haperend beeld) gaf een tweede `confirmed`
		# en bouwde het overzicht een tweede keer (Switch-melding 3.2/3.3). Nu doet een tweede A niets [A]: in het origineel
		# slaat een tweede ShowStats NEW RECORD over, maar bouwt het overzicht ook maar een keer [B] (DeathScreen.c ShowStats).
		if _confirm_used:
			return
		_confirm_used = true
		# de knop blijft onder NEW RECORD / Tier Victory staan: geen focus meer, anders zet de D-pad hem er weer op
		# (find_selectable kijkt niet naar wat erboven ligt) en zit je vast
		_confirm.focus_mode = Control.FOCUS_NONE
		_confirm.release_focus()
		SFX.ui_click()                       # MyButton.PlaySfx: UiClick (Enter5), geen MenuClick [B]
		confirmed.emit())


## SubViewport met een camera die de spelerscamera volgt en alleen de speler ziet (render-laag 8 = Unity "Player").
func _make_player_view() -> Control:
	_vp = SubViewport.new()
	_vp.transparent_bg = true
	_vp.size = get_viewport().get_visible_rect().size
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_dcam = Camera3D.new()
	_dcam.cull_mask = PLAYER_BIT
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.745, 0.745, 0.745)
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	_dcam.environment = env
	_vp.add_child(_dcam)
	var tr := TextureRect.new()
	tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tr.texture = _vp.get_texture()
	tr.add_child(_vp)
	tr.visible = false
	return tr


func _process(_delta: float) -> void:
	if _player_view == null or not _player_view.visible:
		return
	var main := get_viewport().get_camera_3d()
	if main and main != _dcam:
		_dcam.global_transform = main.global_transform
		_dcam.fov = main.fov
		_dcam.near = main.near
		_dcam.far = main.far
		var want := Vector2i(get_viewport().get_visible_rect().size)
		if _vp.size != want:
			_vp.size = want


# ---------------------------------------------------------------- statistiekenvensters

## DeathStatsUi: drie vensters naast elkaar (Damage, Summary, Quests) op de plek van het origineel (UI-dump spel_dood,
## canvas GameUI, DeathScreen/StatsWindows) [M]. CONFIRM onder Summary gaat naar het menu. Aanroepen na het
## "you ded"-scherm of na de overwinning.
func show_stats(stats: Dictionary, with_black: bool = true) -> void:
	# DeathScreen.ShowStats zet statsWindow aan (SetActive): het overzicht wordt een keer gebouwd [B]. Is het er al, dan
	# alleen de focus terug en verder niets [A] (het origineel sluit dan ook NEW RECORD; hier blijft dat open tot zijn
	# eigen Confirm). Niet opnieuw bouwen: dat speelde het infaden, de quest-regels en hun geluid opnieuw af (3.3).
	if _stage_box and is_instance_valid(_stage_box) and not _stage_box.is_queued_for_deletion():
		if _cont and is_instance_valid(_cont):
			_cont.grab_focus.call_deferred()
		return
	_stats = stats
	if _bg == null or not is_instance_valid(_bg):
		_build()
	visible = true
	_blocks.visible = false
	_ded.visible = false
	_confirm.visible = false
	if with_black:
		_bg.color.a = 1.0
	if _stage_box and is_instance_valid(_stage_box):
		_stage_box.queue_free()
	var holder := Control.new()
	holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(holder)
	_stage_box = holder
	var dump := UNITY_UI.load_dump(STATS_DUMP)
	# dynamisch: de schaderegels (Entry(Clone)) en de vakjes van wapens, tomes en items
	var dyn := [DMG_LIST + "/Entry(Clone)", INV + "/WeaponGrid/", INV + "/TomeGrid/", INV + "/ItemGrid/"]
	_sw = UNITY_UI.build(dump, "GameUI", holder, func(path: String) -> bool:
		if not (path == SW or path.begins_with(SW + "/") or SW.begins_with(path + "/")):
			return true
		for d in dyn:
			if path == d or path.begins_with(d):
				return true
		return false)
	for k in _sw:
		(_sw[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fill_damage(dump)
	_fill_summary(dump)
	_fill_quests()
	# CONFIRM met de selectiehoeken eromheen (SelectionArrowNEW van canvas "Canvas": 17,85 px rond de knop) [M]
	var cont: Control = _sw.get(SUM + "/Buttons/B_Continue", Control.new())
	_cont = cont
	UNITY_UI.hook_button(cont, _to_menu)
	var arrow := UNITY_UI.make_node(dump, "Canvas", "SelectionArrowNEW/Mask/Arrow")
	if arrow:
		arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var b: Dictionary = _dump_node(dump, SUM + "/Buttons/B_Continue")
		arrow.position = Vector2(float(b.get("x", 860.56)), float(b.get("y", 908.31))) - Vector2(17.85, 17.85)
		holder.add_child(arrow)
	cont.grab_focus.call_deferred()
	# opent met een kleine vertraging [A]
	holder.modulate.a = 0.0
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_interval(0.2)
	tw.tween_property(holder, "modulate:a", 1.0, 0.3)


## CONFIRM indrukken (ook voor tests): op het "you ded"-scherm -> confirmed, op de statistieken -> menu.
func press_confirm() -> void:
	if _stage_box and is_instance_valid(_stage_box):
		_to_menu()
	else:
		SFX.ui_click()
		confirmed.emit()


func _to_menu() -> void:
	SFX.ui_click()
	var root := get_tree().get_first_node_in_group("ui_root")
	if root:
		root.call("to_main_menu")
	else:
		Run.back_to_menu()


## Damage (GameOverDamageSourcesUi.Start): alle bronnen aflopend op schade, zonder "Unknown"/"Unkown"/leeg; per regel
## icoon, naam, LVL, DMG en DPS = schade / (MyTime.time - addedAtTime) (DamageSourceEntry.Set) [B]. De namaak telt
## addedAtTime vanaf de eerste treffer van die bron (Run.damage_added_at) [A].
func _fill_damage(dump: Dictionary) -> void:
	var list: Control = _sw.get(DMG_LIST)
	if list == null:
		return
	var tpl := UNITY_UI.template(dump, "GameUI", DMG_LIST + "/Entry(Clone)")
	var lookup := {}
	for kind in ["weapons", "tomes", "items"]:
		for e in _stats.get(kind, []):
			lookup[str(e.get("id", "")).to_lower()] = e
			lookup[str(e.get("name", "")).to_lower()] = e
	var now := float(_stats.get("mytime", _stats.get("time", 0.0)))
	var added: Dictionary = {}
	if _stats.get("damage_added_at") is Dictionary:
		added = _stats["damage_added_at"]
	var rows: Array = []
	var by_src: Variant = _stats.get("damage_by_source", null)
	if typeof(by_src) == TYPE_DICTIONARY:
		for k in by_src:
			var key := str(k)
			if key == "" or key == "Unknown" or key == "Unkown":
				continue
			rows.append([key, float(by_src[k])])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return a[1] > b[1])
	for i in rows.size():
		var src: String = rows[i][0]
		var dmg: float = rows[i][1]
		var e: Dictionary = lookup.get(src.to_lower(), {})
		var cell := Control.new()
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.position = Vector2(ENTRY_X, ENTRY_Y0 + ENTRY_PITCH * i)
		list.add_child(cell)
		var m := UNITY_UI.build_template(tpl, cell)
		for k in m:
			(m[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
		var tr := UNITY_UI.texture_in(m.get("Icon"))
		if tr:
			tr.texture = e.get("icon")
		var lvl := ""
		if not e.is_empty():
			lvl = str(int(e.get("level", 1)))
		var t := now - float(added.get(src, 0.0))
		_tpl_put(m, tpl, "T_Name", str(e.get("name", src)))
		_tpl_put(m, tpl, "T_LVL", lvl)
		_tpl_put(m, tpl, "T_DMG", K.fmt_damage(dmg))
		_tpl_put(m, tpl, "T_DPS", K.fmt_damage(dmg / t if t > 0.0 else 0.0))


## Summary (DeathStatsUi.Start): personagekaart, "Kills: n / Time Alive: m:ss / LVL n", inventaris (wapens, tomes,
## items; alleen wat je hebt) en "+n Silver!" [B]; plekken uit de dump [M]. Geen donker vak achter de iconen: in de
## foto van het origineel is het er niet (de dump zegt zwart 25 %) [M].
func _fill_summary(dump: Dictionary) -> void:
	var cd: Dictionary = Data.so("CharacterData", str(_stats.get("character", Run.character)))
	var tr := UNITY_UI.texture_in(_sw.get(SUM + "/Top/Character/CharacterPrefabUI/CharacterImage"))
	if tr:
		tr.texture = K.icon(cd.get("icon"))
	_sw_put(dump, SUM + "/Top/Character/CharacterPrefabUI/NameField/t_name", str(cd.get("localizedName", "")))
	var lines := "%s: %s\n%s: %s\n%s %d\n" % [
		Data.text("Game_RoundOver/SUMMARY_KILLS", "Kills"), K.fmt_big(float(_stats.get("kills", 0))),
		Data.text("Game_RoundOver/SUMMARY_TIME", "Time Alive"), K.fmt_clock(float(_stats.get("time", 0.0))),
		Data.text("Game_RoundOver/SUMMARY_LEVEL", "LVL"), int(_stats.get("level", 0))]
	_sw_put(dump, SUM + "/Top/t_stats", lines)
	# DeathStatsUi.Start: "<sprite name=\"unlock\" tint> {0} {1}!" met het aantal voltooide quests van deze run en
	# "Unlocks"; leeg bij 0 [B]
	var done := _run_quests()
	_sw_put(dump, SUM + "/t_unlock", "" if done.is_empty() else "<sprite name=\"unlock\" tint> %d %s!" % [
		done.size(), Data.text("Main Menu/UNLOCKS", "Unlocks")])
	_sw_put(dump, SUM + "/t_silver", "<sprite name=\"silver\"> +%d Silver!" % int(_stats.get("silver", 0)))
	var slot_text: Dictionary = _dump_node(dump, INV + "/WeaponGrid/ItemContainer(Clone)/T_Level").get("text", {})
	var grids := [["/WeaponGrid", "weapons", true], ["/TomeGrid", "tomes", true], ["/ItemGrid", "items", false]]
	for g in grids:
		var n: Dictionary = _dump_node(dump, INV + g[0])
		SP.slot_row(_stage_box, Vector2(float(n.get("x", 640)), float(n.get("y", 320))), _stats.get(g[1], []), 0, 99,
			slot_text, g[2], ITEM_COLS, 0.0)


func _sw_put(dump: Dictionary, path: String, txt: String) -> void:
	var lab := UNITY_UI.label_in(_sw.get(path))
	if lab:
		var t: Dictionary = _dump_node(dump, path).get("text", {})
		UNITY_UI.set_text(lab, txt, int(t.get("style", 0)), float(t.get("size", 24)))


func _tpl_put(made: Dictionary, tpl: Array, rel: String, txt: String) -> void:
	var lab := UNITY_UI.label_in(made.get(rel))
	if lab == null:
		return
	for n in tpl:
		if n.path == rel:
			var t: Dictionary = n.get("text", {})
			UNITY_UI.set_text(lab, txt, int(t.get("style", 0)), float(t.get("size", 24)))
			return


static func _dump_node(dump: Dictionary, path: String) -> Dictionary:
	for cv in dump.get("canvases", []):
		for n in cv.get("nodes", []):
			if n.path == path:
				return n
	return {}


# ---------------------------------------------------------------- voltooide quests (W_Quests)

## De quests die deze run voltooid zijn (RunStats.achievements): uit de stats (tests) of uit Progress.
func _run_quests() -> Array:
	if _stats.get("achievements") is Array:
		return _stats["achievements"]
	var rs: Variant = Progress.get("run_stats")
	if rs != null and rs.get("achievements") is Array:
		return rs.get("achievements")
	return []


## QuestsCompletedUi.AnimateQuests: na 0,4 s elke 0,35 s een regel (QuestsCompletedEntry.Set: icoon GetIcon, naam
## GetDisplayName, eis GetUnlockRequirement, wat hij vrijspeelt GetUnlockedString; schaal 0 -> 1 in 0,2 s InOutCirc)
## en een geluid [B].
func _fill_quests() -> void:
	var list: Control = _sw.get(QUEST_LIST)
	var names := _run_quests()
	if list == null or names.is_empty():
		return
	var tpl := UNITY_UI.template(UNITY_UI.load_dump(QUEST_DUMP), "GameUI", QUEST_LIST + "/QuestEntry")
	if tpl.is_empty():
		return
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_interval(0.4)
	var row := 0
	for nm in names:
		var a: Dictionary = Progress.achievement_data(str(nm))
		if a.is_empty():
			continue
		tw.tween_callback(_add_quest.bind(list, tpl, a, row))
		tw.tween_interval(0.35)
		row += 1


func _add_quest(list: Control, tpl: Array, a: Dictionary, row: int) -> void:
	if not is_instance_valid(list):
		return
	var cell := Control.new()
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.position = QUEST_POS + Vector2(0, QUEST_PITCH * row)
	list.add_child(cell)
	var m := UNITY_UI.build_template(tpl, cell)
	for k in m:
		(m[k] as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tr := UNITY_UI.texture_in(m.get("IconContainer/Border/RawImage"))
	if tr:
		tr.texture = QUICK_QUESTS.icon(a)
	_tpl_put(m, tpl, "TextContainer/Name/t_name", QUICK_QUESTS.display_name(a))
	_tpl_put(m, tpl, "TextContainer/Desc/t_description", QUICK_QUESTS.description(a))
	var u: Dictionary = QUICK_QUESTS.unlockable(a)
	var unlock := ""
	if not u.is_empty():
		var kind := str(UNLOCK_KIND.get(str(u.get("_class", "")), ""))
		unlock = "<sprite name=unlock> %s%s" % [(kind + ": ") if kind != "" else "", str(u.get("localizedName", ""))]
	_tpl_put(m, tpl, "TextContainer/Unlock/t_unlock", unlock)
	var root: Control = m.get("", cell)
	root.pivot_offset = root.size * 0.5
	root.scale = Vector2.ZERO
	var t := create_tween()
	t.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	t.tween_property(root, "scale", Vector2.ONE, 0.2).set_trans(Tween.TRANS_CIRC).set_ease(Tween.EASE_IN_OUT)
	SFX.play_ref(QUEST_SOUND, linear_to_db(0.3))
