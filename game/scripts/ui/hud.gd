extends Control
## Het HUD van de stage: HP en schild, XP-balk met level, stage-klok, goud, zilver, kills, kistprijs, wapens/tomes/items,
## doel, baas-balk, interactie-prompt, waarschuwingen, laag-HP-effect en de stage-titel.
## Opbouw volgt de scène GameUI > GameUI > HUD > Top (XpBarUI, GameTimer, KillsAndGold, Inventory/HealthUI, ObjectiveUi),
## ItemsUi, AlertUi, MapTitle; getallen en teksten uit C/HealthUI.c, XpBarUI.c, GameTimer.c, KillsAndGoldCounter.c,
## InventoryHud.c, ItemsHud.c, LowHpUi.c, PlayerEffects.c, AlertUi.c, ObjectiveUi.c, MapTitle.c [B].
## Plek, maat, lettertype, kleur en schaduw komen uit een UI-dump van het origineel (MbMeter, scenario beeld_menu,
## scherm spel_lopen: res://data/ui/spel_lopen.json, canvas GameUI) via scripts/ui/unity_ui.gd [M]. Vaste onderdelen
## (XP-balk, klokken, tellers, kistprijs, HP-balk, minimap-rand) worden zo gebouwd; wapens, tomes en doelen
## worden per stuk gemaakt met de maten van de vakjes uit dezelfde dump. Onder de speler staat nog een HP-balk
## (PlayerUI, wereld-canvas met LookAtCamera; 98 x 10 pixels op 12 m, gemeten op de schermafbeelding).
## Instellingen (autoload Settings): HP Bar Color, Show HUD, Minimap Size, Low HP Effects en de rand van de minimap die
## met de camera meedraait (Minimap Rotation), zie _apply_settings, _update_danger en _update_minimap_border.

const K := preload("res://scripts/ui/ui_kit.gd")
const D := preload("res://scripts/ui/ui_data.gd")
const SFX := preload("res://scripts/audio/sfx.gd")
const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const MINIMAP := preload("res://scripts/ui/minimap.gd")
const PERF_LOG := preload("res://scripts/tools/perf_log.gd")   # [perf sys] meetpunt (24-10): HUD per beeld
const QUALITY := preload("res://scripts/core/quality.gd")      # F3 (24-10): hud_every_s (alleen LOW_END)
const PLAYER_HEALTH := preload("res://scripts/player/player_health.gd")   # U-beeld (24-10): HP lezen zonder Dictionary per beeld
const PLAYER_INV := preload("res://scripts/progression/player_inventory.gd")
const TOME_INV := preload("res://scripts/progression/tome_inventory.gd")
const MONEY_PATH := "res://scripts/progression/money_utility.gd"
const DUMP := "spel_lopen"
# onderdelen van canvas GameUI die uit de dump komen (met alles eronder)
const DUMP_PARTS := ["GameUI/HUD/Top/XpBarOuter", "GameUI/HUD/Top/t_Timer_Stage", "GameUI/HUD/Top/T_Level",
	"GameUI/HUD/Top/T_ChestPrice", "GameUI/HUD/Top/KillsAndGold", "GameUI/HUD/Top/Inventory/Bars (1)",
	"GameUI/HUD/Minimap"]
const P_XP := "GameUI/HUD/Top/XpBarOuter/XpBar"
const P_HP := "GameUI/HUD/Top/Inventory/Bars (1)/HpBar"
const P_WEAPONS := "GameUI/HUD/Top/Inventory/Weapons"
const P_TOMES := "GameUI/HUD/Top/Inventory/Tomes"
const P_OBJ := "GameUI/HUD/Top/Inventory/ObjectiveUi/Content/ObjectivePrefabUi(Clone)/Content"
const P_SH := "GameUI/HUD/Top/Inventory/Bars (1)/ShieldBar"
const SHIELD_DUMP := "spel_eindzwerm"        # dump met schild (Cl4nk) en de eindzwerm-balk [M]
const FINAL_SWARM_UI := preload("res://scripts/ui/final_swarm_silver_ui.gd")
# HP-balk onder de speler (PlayerUI): een WorldSpace-canvas aan de speler, schaal 0,01 [B Player.json]
const PB_SIZE := Vector2(2.0, 0.2)           # HpBar 200 x 20 eenheden = 2,0 x 0,2 m [M speel-log hpbar.csv]
const PB_DROP := 2.3                         # PlayerUI.localPosition.y = -2,3 onder het midden van de speler [M]
const PB_SHIFT := 2.0                        # HealthUI.Update: 2 · t naar de camera, t = (hoek(camera, omhoog) - 90) / 90 [B]
const COL_PB_SH_BACK := Color(0.0, 0.0423, 0.2)   # PlayerUI ShieldBar [B RawImage]
const MINIMAP_DUMP_SCALE := 1.35             # Minimap "s" in spel_lopen = minimap_size standaard [M]
const BORDER_DUMP_ROT := 180.0               # Minimap/Border "rot" in spel_lopen [M]
const RAINBOW_SHADER := """
shader_type canvas_item;
void fragment() {
	float seg = floor(fract(UV.x - TIME * 0.25) * 6.0);
	// kleuren in een shader zijn lineair (2D mengt lineair, hdr_2d): oranje 0,67 in sRGB = 0,405
	vec3 cols[6] = vec3[](vec3(1.0, 0.0, 1.0), vec3(1.0, 0.0, 0.0), vec3(1.0, 0.405, 0.0), vec3(1.0, 1.0, 0.0),
		vec3(0.0, 1.0, 0.0), vec3(0.0, 1.0, 1.0));
	COLOR = vec4(cols[int(seg)], 1.0);
}
"""

const COL_XP_OUTER := Color("4b4b4b")        # XpBarOuter
const COL_XP_BACK := Color("000000")         # XpBar
const COL_XP_FILL := Color("00bbff")         # Bar
const COL_HP_BACK := Color("000000f5")       # HpBar
const COL_HP_FILL := Color(1.0, 0.0, 0.0, 0.75)   # hp_bar_color standaard Red (1,0,0,0,75); overschrijft #F82100A6 [B]
const COL_HP_OVER := Color("ffe30089")       # Overheal
const COL_SH_BACK := Color("000b33")         # ShieldBar
const COL_SH_FILL := Color("00b0ee")         # Current
const COL_OBJ_DONE := Color(0.0, 0.2, 0.0)    # ObjectivePrefabUi.completedColor [B]
const COL_OBJ_MARK := Color(0.2526, 1.0, 0.0)  # CheckMark [B]
const COL_VIGNETTE := Color("370004")        # LowHpUi-vignet [B]
const COL_SWARM := Color("f8ff00")           # ALERT_SWARM [B]
const COL_FINAL := Color("ff2723")           # ALERT_FINAL_SWARM [B]
const COL_BOSS := Color("ff5e00")            # ALERT_BOSS [B]
const TIER_COLORS := [Color("3ebe71"), Color("177fff"), Color("ff8100")]   # MapTitle-tier [B]
const BOSS_BAR := Color("d90000")            # TargetOfInterest [B]
const BOSS_INVULN := Color("00acd9")         # TargetOfInterestPrefab.invulnerableColor [B]
# TargetOfInterestUi: 6 balken (TOI_Prefab .. TOI_Prefab (5)) in twee rijen van 3 (Group1, Group1 (1)); wie meer dan 6
# bazen heeft, wacht in een rij (queuedTargets) [B]; dat die doorschuift als een balk vrijkomt is [A] (DequeueEnemies heeft
# in de export geen aanroeper). Plek en maten uit de UI-dump van een echte run (re/meter/out/speel_2026-10-16_2128/ui) [M]
const TOI_SLOTS := 6
const TOI_PER_ROW := 3
const TOI_W := 1200.0                        # TargetOfInterestUI: x 360, breedte 1200 (canvas 1920, dus gecentreerd) [M]
const TOI_TOP := 140.0                       # TargetOfInterestUI: y 140 [M]
const TOI_ROW_H := 65.0                      # Group1 en Group1 (1): hoogte 65 [M]
const TOI_ROW_GAP := 15                      # VerticalLayoutGroup.m_Spacing [B]
const TOI_COL_GAP := 20                      # HorizontalLayoutGroup.m_Spacing [B]
const TOI_BOSS_MASK := 0x36                  # Enemy.IsBoss: Boss | StageBoss | SummonerMiniboss | FinalBoss [B]
const TOI_FADE := 0.5                        # TargetOfInterestPrefab.fadeTime (ctor) [B]

# MapTitle: 0,5 s wachten, 2,0 s infaden, tekst typen, na 4,5 s 2,0 s uitfaden [B]
const TITLE_DELAY := 0.5
const TITLE_FADE_IN := 2.0
const TITLE_FADE_OUT_AT := 4.5
const TITLE_FADE_OUT := 2.0

# knooppunten
var _ui := {}                                # pad in de dump -> Control
var _tdump := {}                             # pad -> TMP-instellingen van die tekst
var _nodes := {}                             # pad -> onderdeel uit de dump (voor sjablonen)
var _xp_fill: Control
var _xp_w := 1913.0
var _xp_shown := 0.0
var _xp_drawn := -1.0                        # breedte (canvas-eenheden) waarop de XP-balk nu echt staat [F3]
var _xp_eps := 0.0                           # LOW_END: de XP-balk pas verzetten bij zoveel eenheden verschil (pc 0 = bij elk verschil) [F3]
var _xp_lv := -1                             # stand (0/1) van _leveling waarvoor kleur en materiaal van de vulling gezet zijn [F3]
var _txt_every := 0.0                        # LOW_END hud_every_s: de teksten van zilver, goud en kills hoogstens zo vaak zetten [F3]
var _txt_t := 99.0
var _leveling := false                       # level-up-scherm open: balk vol en regenboog
var _level_label: Control
var _timer_label: Label
var _timer_red := -1                    # kleur die de klok nu heeft (1 rood, 0 wit, -1 nog niet gezet)
var _stt_key: Array = []                # [map, stage, eindbaas] waarvoor _stt geldt
var _stt := 600.0                       # D.stage_time() van die stage
var _hp_fill: Control
var _hp_over: Control
var _hp_w := 250.0
var _hp_label: Control
var _sh_box: Control                         # Bars (1)/ShieldBar
var _sh_fill: Control                        # ShieldBar/Current
var _sh_label: Control                       # ShieldBar/Text (TMP) (1)
var _sh_w := 250.0
var _inv_shift := 0.0                        # 30 zolang de schildbalk staat: de kolom eronder schuift omlaag
var _inv_base := {}                          # Control -> y zonder schild
var _weapons_grid: GridContainer
var _tomes_grid: GridContainer
var _items_flow: FlowContainer
var _run_label: Control
var _silver_label: Control
var _gold_label: Control
var _kills_label: Control
var _chest_label: Control
var _chest_row: Control
var _player_bar: Node3D                      # HP-balk onder de speler (PlayerUI), 3D, kind van de speler (top_level)
var _pb_face: Node3D                         # LookAtCamera: draait naar de camera
var _pb_back: MeshInstance3D
var _pb_hp: MeshInstance3D
var _pb_over: MeshInstance3D
var _pb_sh_back: MeshInstance3D
var _pb_sh: MeshInstance3D
var _pb_hp_mat: StandardMaterial3D           # kleur volgt de instelling HP Bar Color
var _pb_shift := Vector3.ZERO                # laatste verschuiving naar de camera (blijft staan als de camera omhoog kijkt)
var _minimap: Control
var _objectives: VBoxContainer
var _prompt_box: Control
var _prompt_label: Label
var _prompt_glyph: TextureRect
var _encounters_open := 0           # kist/shrine/level-up open: geen interactie-prompt erachter
var _toi_box: Control                        # TargetOfInterestUI: rijen van baas-balken
var _toi_slots: Array = []                   # per balk: {root, name, fill, text, id, cur, max, inv, fade}
var _toi_active: Array = []                  # TargetOfInterestUi.activeTargets: vijand-ids in volgorde van binnenkomst [A] (HashSet)
var _toi_queue: Array = []                   # queuedTargets: bazen boven de 6
var _toi_em: Node = null                     # de EnemyManager van deze stage (enemy_released)
var _toi_legacy := false                     # geen EnemyManager (UI-test): een balk uit boss_health_changed
var _alert: Label
var _low_hp: TextureRect
var _title_box: Control
var _title_tier: Label
var _title_name: Label
var _title_desc: Label
var _title_t := -1.0
var _title_full_desc := ""
var _title_chars := 0.0
var _title_alpha := 0.0          # MapTitle.alphaTimer (lineair, per beeld opgeteld)
var _title_typing := false       # MapTitle.isTyping
var _title_wait := 0.0           # wachttijd van TypeDescription tot de volgende letter
var _danger := 0.0                           # PlayerEffects.dangerValue
var _danger_target := 0.0
var _below_t := 0.0
var _last_hp := -1.0
var _alert_t := -1.0
var _alert_kind := 0
var _objective_text := ""
var _objective_gen := 0         # _on_stage_started loopt twee keer (_ready en Events.stage_started): één eerste doel
var _objective_stage := 0       # per stage: wachtende nieuwe rijen van de vorige stage vervallen (nieuwe scène in het origineel)
var _first_obj: Array = []       # [tekst, wachttijd] van het eerste doel, gepland bij StartPlaying (_on_timers_started)
var _title_frame := -1           # beeld van MapTitle.StartAnimation (dat beeld telt de titel nog niet)
var _waits: Array = []           # [resterende s, beeld van aanmaken, Callable] (_wait)
var _obj_rows: Array = []       # ObjectivePrefabUi per rij: {c, bg, mark, t, done, pad, pad_w}
var _obj_current: Dictionary = {}   # ObjectiveUi.currentObjective
var _inv_sig := ""
var _hide_until_started := false
var _slow_t := 99.0                          # inventaris en kistprijs maar ~4 keer per seconde nalopen (of bij een gebeurtenis)
var _inv_dirty := true
# _refresh: de ruwe getallen van het vorige beeld; tekst en balken alleen opnieuw als een getal anders is (zelfde beeld)
var _c_hp := NAN
var _c_max_hp := NAN
var _c_over := NAN
var _c_max_over := NAN
var _c_sh := NAN
var _c_max_sh := NAN
var _c_level := -1
var _c_run := -1
var _c_silver := -1
var _c_gold := NAN
var _c_kills := -1
var _c_clock := -1                           # hele seconden die de stageklok nu toont
var _c_yaw := NAN                            # draaiing van de minimaprand in het vorige beeld
var _level_fmt := ""                         # Game_HUD/LEVEL ("LVL {level}"), één keer opgezocht
# U-beeld (Switch-test 6, 24-10): goedkoper per beeld, zelfde uitkomst. Op de Switch kost elk beeld ~4,5 x de pc-tijd en duurt een beeld
# 50-80 ms: dan telt vooral wat elk beeld gebeurt (HP lezen, tekst opmaken, de inventaris nalopen).
var _real := true                            # D.fake leeg (echt spel): de waarden direct lezen
var _slow_every := 0.25                      # hoe vaak de inventaris en de kistprijs nagelopen worden (s)
var _hl_pid := 0                             # instance-id van de speler waarvan _hl_node de health is (0 = geen)
var _hl_node: PLAYER_HEALTH = null           # de PlayerHealth van de speler (null: lezen via D.health(), bv. de testscène)
var _v_hp := 0.0                             # de ruwe waarden van dit beeld (zoals D.health() ze gaf)
var _v_max_hp := 0.0
var _v_over := 0.0
var _v_max_over := 0.0
var _v_sh := 0.0
var _v_max_sh := 0.0
var _ctpl := {}                              # pad -> [prefix, begin, eind]: de BBCode van een teller met het getal eruit (_put_counter)
var _c_chest := -1                           # kistprijs die nu getoond wordt
var _inv_fp := -2                            # vingerafdruk van wapens, tomes en items bij de laatste bouw (-2 = nog niet, -1 = onbekend)
var _xf_id := 0                              # XP-balk: inventaris, xp en level waarvoor _xf geldt (D.xp_fraction is een pure functie ervan)
var _xf_xp := -1
var _xf_lv := -1
var _xf := 0.0
var _danger_a := -1.0                        # alfa die het laag-HP-vignet nu heeft
var _border: Control = null                  # Minimap/Border (één keer opgezocht)
var _mmap: MINIMAP = null                    # de minimap (typed: orientation_yaw zonder has_method en call)
var _border_init := false                    # pivot van de rand en zijn letters (N, E, S, W) gezet
var _letters: Array[Control] = []
var _pb_hp_f := -1.0                         # HP-balk onder de speler: waarden waarvoor de vlakken nu staan
var _pb_ov_f := -1.0
var _pb_sh_f := -2.0
static var _money_script: GDScript = null    # money_utility.gd, één keer geladen (kistprijs)


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()
	_txt_every = float(QUALITY.value("hud_every_s", 0.0))       # F3: pc 0 = elk beeld
	_xp_eps = 0.5 if _txt_every > 0.0 else 0.0                  # F3: alleen LOW_END; een halve canvas-eenheid is onder een pixel
	# U-beeld [A, LOW_END]: wapens, tomes, items en kistprijs elke seconde nalopen in plaats van elke 0,25 s (nieuwe wapens, tomes en
	# items melden zich meteen via _inv_dirty; alleen een weggehaald item of een niet gemelde level komt tot 1 s later). Pc: 0,25 s.
	_slow_every = float(QUALITY.value("hud_inv_every_s", 1.0 if _txt_every > 0.0 else 0.25))
	Events.interact_prompt.connect(_on_prompt)
	Events.encounter_opened.connect(func(_kind: String, _payload: Dictionary) -> void:
		_encounters_open += 1
		_prompt_box.visible = false)
	Events.encounter_closed.connect(func(_kind: String) -> void:
		_encounters_open = maxi(0, _encounters_open - 1))
	Events.boss_spawned.connect(_on_boss_spawned)
	Events.miniboss_spawned.connect(_on_miniboss_spawned)
	Events.boss_health_changed.connect(_on_boss_health)
	Events.boss_cleared.connect(_on_boss_cleared)
	Events.boss_defeated.connect(_on_boss_defeated)
	Events.final_swarm_started.connect(_on_final_swarm)
	Events.swarm_started.connect(_on_swarm)
	Events.stage_timers_started.connect(_on_timers_started)
	Events.stage_started.connect(_on_stage_started)
	Events.player_level_up.connect(func(_l: int) -> void: _pulse_level())
	Events.player_damaged.connect(_on_player_damaged)
	for sig in [Events.weapon_added, Events.tome_added, Events.item_added, Events.stats_changed]:
		sig.connect(func(_a: Variant = null) -> void: _inv_dirty = true)
	Events.encounter_opened.connect(func(k: String, _p: Dictionary) -> void:
		if k == "Levelup":
			_leveling = true)
	Events.encounter_closed.connect(func(k: String) -> void:
		if k == "Levelup" and _leveling:
			_leveling = false
			_xp_shown = 0.0)
	# UiManager: het HUD blijft verborgen tot het aankomstportaal dicht is (A_PortalOpen/A_PortalClosed) [B]
	if D.fake.is_empty() and Run.stage != null:
		_hide_until_started = true
		modulate.a = 0.0
	_on_stage_started(Run.stage_index)
	_refresh(true)
	_apply_settings()
	Settings.setting_changed.connect(func(n: String, _v: Variant, _o: Variant) -> void:
		if n in ["hp_bar_color", "show_hud", "minimap_size"]:
			_apply_settings())


func _build() -> void:
	# --- vaste onderdelen uit de dump van het origineel (canvas GameUI, 1920 x 1080)
	var dump := UNITY_UI.load_dump(DUMP)
	for cv in dump.get("canvases", []):
		if cv.get("name") == "GameUI":
			for n in cv.get("nodes", []):
				_nodes[n.path] = n
				if n.has("text"):
					_tdump[n.path] = n.text
	var skip := func(path: String) -> bool:
		if path.ends_with("/RenderTexture") or path.ends_with("/Jammer") or path == "GameUI/HUD/Minimap/MapRenderer":
			return true
		for part in DUMP_PARTS:
			if path == part or path.begins_with(part + "/") or String(part).begins_with(path + "/"):
				return false
		return true
	_ui = UNITY_UI.build(dump, "GameUI", self, skip)

	# XP-balk (XpBarOuter > XpBar > Bar): de breedte van Bar loopt mee met de XP
	_xp_fill = _ui.get(P_XP + "/Bar")
	if _ui.has(P_XP):
		_xp_w = (_ui[P_XP] as Control).size.x
	# klokken, level, kistprijs, tellers
	_timer_label = _text_of("GameUI/HUD/Top/t_Timer_Stage") as Label
	_timer_red = -1
	_level_label = _text_of("GameUI/HUD/Top/T_Level")
	_chest_label = _text_of("GameUI/HUD/Top/T_ChestPrice")
	_run_label = _text_of("GameUI/HUD/Top/KillsAndGold/Timer/t_Timer_Run")
	_silver_label = _text_of("GameUI/HUD/Top/KillsAndGold/Silver/T_Silver")
	_gold_label = _text_of("GameUI/HUD/Top/KillsAndGold/Gold/T_Gold")
	_kills_label = _text_of("GameUI/HUD/Top/KillsAndGold/Kills/T_Kills")
	_chest_row = _ui.get("GameUI/HUD/Top/T_ChestPrice")
	# HP-balk linksboven (Bars (1) > HpBar > Current / Overheal / Text)
	_hp_fill = _ui.get(P_HP + "/Current")
	_hp_over = _ui.get(P_HP + "/Overheal")
	if _ui.has(P_HP):
		_hp_w = (_ui[P_HP] as Control).size.x
	_hp_label = _text_of(P_HP + "/Text (TMP)")
	# schild: Bars (1) > ShieldBar boven de HpBar (VerticalLayoutGroup, ruimte 0). HealthUI.UpdateBars zet hem aan als
	# maxShield > 0; dan schuiven HpBar, wapens, tomes en doelen 30 omlaag (Inventory is een kolom) [B]. Maten en kleuren
	# uit de dump met schild (meter beeld_eindzwerm, Cl4nk met 50 Shield: res://data/ui/spel_eindzwerm.json) [M].
	_build_shield_bar()

	# minimap: eigen tekening in de cirkel van MapRenderer (de RenderTexture van de minimap-camera)
	if _nodes.has("GameUI/HUD/Minimap/MapRenderer") and _ui.has("GameUI/HUD/Minimap"):
		var mr: Dictionary = _nodes["GameUI/HUD/Minimap/MapRenderer"]
		var mm: Dictionary = _nodes["GameUI/HUD/Minimap"]
		_minimap = MINIMAP.new()
		_minimap.position = Vector2(float(mr.x) - float(mm.x), float(mr.y) - float(mm.y))
		_minimap.size = Vector2(float(mr.w), float(mr.h))
		(_ui["GameUI/HUD/Minimap"] as Control).add_child(_minimap)
		(_ui["GameUI/HUD/Minimap"] as Control).move_child(_minimap, 0)

	# wapens en tomes: vakjes van 60 x 60 om de 65 px (ItemContainer uit de dump)
	_weapons_grid = _icon_grid(self)
	_weapons_grid.position = _pos(P_WEAPONS, Vector2(20, 135))
	_tomes_grid = _icon_grid(self)
	_tomes_grid.position = _pos(P_TOMES, Vector2(20, 205))

	# doelen (ObjectiveUi) op (20, 275), onder elkaar
	_objectives = VBoxContainer.new()
	_objectives.position = _pos("GameUI/HUD/Top/Inventory/ObjectiveUi", Vector2(20, 275))
	_objectives.add_theme_constant_override("separation", 10)
	_objectives.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_objectives)
	# de kolom onder de HP-balk (Inventory: Bars, Weapons, Tomes, ObjectiveUi) schuift mee met de schildbalk
	for c in [_ui.get(P_HP), _weapons_grid, _tomes_grid, _objectives]:
		if c:
			_inv_base[c] = (c as Control).position.y

	# eindzwerm: moeilijkheid en zilver-vermenigvuldiger bovenin (FinalSwarmSilverUi), eigen script
	var swarm_ui := FINAL_SWARM_UI.new()
	swarm_ui.name = "FinalSwarmSilverUi"
	add_child(swarm_ui)

	# HP-balk onder de speler (PlayerUI > LookAtCamera > Bars > ShieldBar, HpBar > Current / Overheal): 3D, zie
	# _update_player_bar. Materiaal m_TopUI...: altijd bovenop de wereld (geen dieptetest) [B RawImage]
	_player_bar = Node3D.new()
	_player_bar.name = "PlayerUI"
	_player_bar.top_level = true
	_player_bar.visible = false
	_pb_face = Node3D.new()
	_player_bar.add_child(_pb_face)
	_pb_back = _pb_quad(COL_HP_BACK, 1)
	_pb_hp = _pb_quad(COL_HP_FILL, 2)
	_pb_hp_mat = _pb_hp.material_override as StandardMaterial3D
	_pb_over = _pb_quad(COL_HP_OVER, 3)
	_pb_sh_back = _pb_quad(COL_PB_SH_BACK, 1)
	_pb_sh = _pb_quad(COL_SH_FILL, 2)

	# --- items onderaan het scherm (ItemsUi: cel 50, tussenruimte 25, marges 50/60/100/40, start linksonder, midden)
	var items_wrap := Control.new()
	items_wrap.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	items_wrap.offset_top = -300
	items_wrap.offset_bottom = -40
	items_wrap.offset_left = 50
	items_wrap.offset_right = -60
	items_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(items_wrap)
	_items_flow = HFlowContainer.new()
	_items_flow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_items_flow.alignment = FlowContainer.ALIGNMENT_CENTER
	if "reverse_fill" in _items_flow:
		_items_flow.set("reverse_fill", true)
	_items_flow.add_theme_constant_override("h_separation", 25)
	_items_flow.add_theme_constant_override("v_separation", 10)
	_items_flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	items_wrap.add_child(_items_flow)

	# --- baas-balken (TargetOfInterestUi): per baas of minibaas een balk; naam 30, balk #D90000, tekst 22 "hp / max".
	# VerticalLayoutGroup (afstand 15) met twee rijen HorizontalLayoutGroup (afstand 20); lege balken zijn uit [B] [M]
	_toi_box = VBoxContainer.new()
	_toi_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_toi_box.offset_left = -TOI_W * 0.5
	_toi_box.offset_right = TOI_W * 0.5
	_toi_box.offset_top = TOI_TOP
	_toi_box.add_theme_constant_override("separation", TOI_ROW_GAP)
	_toi_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_toi_box)
	var row: HBoxContainer = null
	for i in TOI_SLOTS:
		if i % TOI_PER_ROW == 0:
			row = HBoxContainer.new()
			row.add_theme_constant_override("separation", TOI_COL_GAP)
			row.custom_minimum_size = Vector2(0.0, TOI_ROW_H)
			row.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_toi_box.add_child(row)
		row.add_child(_make_toi_slot())

	# --- interactie-prompt (InputTip: rij van toetsplaatje 50 x 50 en tekst 30, midden op (1150, 545)) [M]
	_prompt_box = HBoxContainer.new()
	_prompt_box.position = Vector2(650, 520)
	_prompt_box.size = Vector2(1000, 50)
	_prompt_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_prompt_box.add_theme_constant_override("separation", 0)
	_prompt_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_prompt_box)
	_prompt_box.visible = false
	_prompt_glyph = K.tex_rect(null, Vector2(50, 50))
	_prompt_box.add_child(_prompt_glyph)
	_prompt_label = K.label("", 30, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 5)
	if _tdump.has("GameUI/HUD/InputTip/Text (TMP)"):
		UNITY_UI.apply_text_style(_prompt_label, _tdump["GameUI/HUD/InputTip/Text (TMP)"], 30.0)
	_prompt_box.add_child(_prompt_label)

	# --- waarschuwing (AlertUi, 62)
	_alert = K.label("", 62, COL_SWARM, HORIZONTAL_ALIGNMENT_CENTER, 8)
	_alert.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_alert.offset_left = -600
	_alert.offset_right = 600
	_alert.offset_top = 200
	_alert.offset_bottom = 280
	_alert.pivot_offset = Vector2(600, 40)
	_alert.visible = false
	add_child(_alert)

	# --- laag-HP-vignet (LowHpUi: Vignette2 in #370004, alfa = dangerValue)
	_low_hp = K.tex_rect(K.tex("Vignette2"), Vector2.ZERO, Color(COL_VIGNETTE.r, COL_VIGNETTE.g, COL_VIGNETTE.b, 0.0))
	_low_hp.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_low_hp.stretch_mode = TextureRect.STRETCH_SCALE
	add_child(_low_hp)

	# --- stage-titel (MapTitle): "TIER 1 / GREEN FOREST / beschrijving" met lijntjes naast de titel
	_title_box = VBoxContainer.new()
	_title_box.set_anchors_preset(Control.PRESET_CENTER)
	_title_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_title_box.grow_vertical = Control.GROW_DIRECTION_BOTH
	_title_box.offset_top = -305              # MapTitle: "Tier 1" rond y 250, titel rond 288, beschrijving rond 328 [M]
	_title_box.add_theme_constant_override("separation", 0)
	_title_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_title_box)
	_title_tier = K.label("TIER 1", 30, TIER_COLORS[0], HORIZONTAL_ALIGNMENT_CENTER, 5)
	var trow := HBoxContainer.new()
	trow.alignment = BoxContainer.ALIGNMENT_CENTER
	trow.add_theme_constant_override("separation", 8)
	trow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var line_l := K.rect(Color.WHITE)
	line_l.custom_minimum_size = Vector2(28, 2.4)       # Title/Line 28 x 2,4 [M]
	line_l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var line_r := K.rect(Color.WHITE)
	line_r.custom_minimum_size = Vector2(28, 2.4)
	line_r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_title_name = K.label("GREEN FOREST", 48, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 7)
	trow.add_child(line_l)
	trow.add_child(_title_name)
	trow.add_child(line_r)
	_title_desc = K.label("", 24, Color(1, 1, 1, 0.5), HORIZONTAL_ALIGNMENT_CENTER, 4)
	_title_box.add_child(_title_tier)
	_title_box.add_child(trow)
	_title_box.add_child(_title_desc)
	_title_box.modulate.a = 0.0


## De tekst (Label of RichTextLabel) in een onderdeel uit de dump.
## Bars (1)/ShieldBar (+ Current, Text (TMP) (1)) uit de dump met schild; de paden zonder "…/Bars (1)/" zodat
## UNITY_UI.build hem los onder het HUD zet (plekken in de dump zijn al canvas-plekken).
func _build_shield_bar() -> void:
	var cut := P_SH.get_base_dir() + "/"
	var nodes: Array = []
	for cv in UNITY_UI.load_dump(SHIELD_DUMP).get("canvases", []):
		if cv.get("name") != "GameUI":
			continue
		for n in cv.get("nodes", []):
			var path := String(n.path)
			if path == P_SH or path.begins_with(P_SH + "/"):
				var m: Dictionary = n.duplicate()
				m.path = path.substr(cut.length())
				nodes.append(m)
				if n.has("text"):
					_tdump[path] = n.text
	var made := UNITY_UI.build({"canvases": [{"name": "GameUI", "nodes": nodes}]}, "GameUI", self)
	var short := P_SH.get_file()
	_sh_box = made.get(short)
	_sh_fill = made.get(short + "/Current")
	_sh_label = UNITY_UI.label_in(made.get(short + "/Text (TMP) (1)"))
	if _sh_box:
		_sh_w = _sh_box.size.x
		_sh_box.visible = false


## HealthUI.UpdateBars: ShieldBar alleen bij maxShield > 0; Current = shield / maxShield breed; tekst "{0:N0}/{1:N0}" [B].
func _update_shield_bar(sh: float, max_sh: float) -> void:
	var on := max_sh > 0.0 and _sh_box != null
	if _sh_box:
		_sh_box.visible = on
	if on:
		_bar(_sh_fill, clampf(sh / max_sh, 0.0, 1.0), _sh_w, false)
		_put(_sh_label, P_SH + "/Text (TMP) (1)", "%s/%s" % [K.fmt_big(roundi(sh)), K.fmt_big(roundi(max_sh))])
	var shift := _sh_box.size.y if on else 0.0
	if not is_equal_approx(shift, _inv_shift):
		_inv_shift = shift
		for c in _inv_base:
			if is_instance_valid(c):
				(c as Control).position.y = float(_inv_base[c]) + shift


func _text_of(path: String) -> Control:
	var c: Node = _ui.get(path)
	while c != null and not (c is Label or c is RichTextLabel):
		c = c.get_child(0) if c.get_child_count() > 0 else null
	return c as Control


## Tekst zetten met de TMP-instellingen van dat onderdeel (grootte, hoofdletters, <sprite>-tags).
func _set_tmp(lab: Control, path: String, txt: String) -> void:
	if lab == null:
		return
	var t: Dictionary = _tdump.get(path, {})
	UNITY_UI.set_text(lab, txt, int(t.get("style", 0)), float(t.get("size", 30)))


func _pos(path: String, fallback: Vector2) -> Vector2:
	var n: Dictionary = _nodes.get(path, {})
	return Vector2(float(n.x), float(n.y)) if not n.is_empty() else fallback


func _icon_grid(parent: Control) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 7
	g.add_theme_constant_override("h_separation", 5)
	g.add_theme_constant_override("v_separation", 5)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(g)
	return g


## Teller met icoon (T_Gold/T_Silver/T_Kills/t_Timer_Run: sprite + getal).
func _counter(parent: Control, icon_name: String, text: String) -> Label:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(h)
	var ic := K.tex_rect(K.tex(icon_name), Vector2(36, 36))
	h.add_child(ic)
	var l := K.label(text, 34, Color.WHITE, HORIZONTAL_ALIGNMENT_LEFT, 5)
	h.add_child(l)
	return l


# ---------------------------------------------------------------- bijwerken

func _process(delta: float) -> void:
	var pk := PERF_LOG.sys_in(PERF_LOG.S_HUD) if PERF_LOG.sys_on else -9   # [perf sys] meetpunt (24-10)
	_step_waits(delta)
	_refresh(false)
	var real_dt := delta
	_update_xp(real_dt)
	_update_danger(real_dt)
	_update_alert(real_dt)
	_update_title(MyTime.delta)            # MapTitle loopt op MyTime.deltaTime: stil tijdens pauze en vensters [B] MapTitle.c
	_update_objectives(MyTime.delta)       # ObjectivePrefabUi.Update: MyTime.deltaTime [B]
	_update_minimap_border()
	_update_toi(MyTime.delta)              # TargetOfInterestPrefab.Update: infaden op MyTime.deltaTime [B]
	if pk != -9: PERF_LOG.sys_out(pk)   # [perf sys]


# ---------------------------------------------------------------- baas-balken (TargetOfInterestUi)

## TOI_Prefab: naam (30, 9,75 boven de rij), zwarte balk 30 hoog op y 35, vulling 2 naar binnen, tekst 22 [M].
func _make_toi_slot() -> Control:
	var root := Control.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.custom_minimum_size = Vector2(0.0, TOI_ROW_H)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.visible = false
	var nm := K.label("", 30, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 5)
	nm.set_anchors_preset(Control.PRESET_TOP_WIDE)
	nm.offset_top = -9.75
	nm.offset_bottom = 30.25
	root.add_child(nm)
	var back := K.rect(Color.BLACK)
	back.set_anchors_preset(Control.PRESET_TOP_WIDE)
	back.offset_top = 35.0
	back.offset_bottom = 65.0
	root.add_child(back)
	var inner := Control.new()
	inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	inner.offset_left = 2.0
	inner.offset_top = 2.0
	inner.offset_right = -2.0
	inner.offset_bottom = -2.0
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	back.add_child(inner)
	var fill := K.rect(BOSS_BAR)
	fill.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	inner.add_child(fill)
	var txt := K.label("", 22, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 4)
	txt.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	back.add_child(txt)
	_toi_slots.append({"root": root, "name": nm, "fill": fill, "text": txt, "id": -1, "cur": -1.0, "max": -1.0, "inv": false,
		"fade": 1.0})
	return root


## De EnemyManager van deze stage (en een keer luisteren op enemy_released), anders null.
func _toi_manager() -> Node:
	var st: Variant = Run.stage
	if st is Node and is_instance_valid(st) and "enemies" in st:
		var e: Variant = st.get("enemies")
		if e is Node and is_instance_valid(e):
			if _toi_em != e:
				_toi_em = e
				if e.has_signal("enemy_released"):
					e.connect("enemy_released", _toi_on_released)
			return e
	return null


## Alle levende vijanden met een baas-vlag erbij zetten die er nog niet staan (Enemy.A_TargetOfInterestSpawn, IsBoss).
func _toi_scan() -> void:
	var em := _toi_manager()
	if em == null:
		return
	for id in em.ids_of_alive():
		if (em.get_flags(id) & TOI_BOSS_MASK) != 0:
			_toi_add(id)


## TargetOfInterestUi.OnTargetOfInterestSpawned: een vrije balk, anders in de rij. Altijd achteraan [A]: het origineel
## gebruikt een HashSet, daar kan een nieuwe baas de plek van een dode baas innemen.
func _toi_add(id: int) -> void:
	if _toi_active.has(id) or _toi_queue.has(id):
		return
	if _toi_active.size() < TOI_SLOTS:
		_toi_active.append(id)
	else:
		_toi_queue.append(id)
	_toi_refresh()


## TargetOfInterestUi.OnEnemyReleasedFromPool: weg uit de lijst, de rest schuift naar links [B]; de eerste uit de rij
## schuift door [A].
func _toi_on_released(id: int, _pos: Vector3) -> void:
	if not _toi_active.has(id) and not _toi_queue.has(id):
		return
	_toi_active.erase(id)
	_toi_queue.erase(id)
	_toi_refresh()


func _toi_clear() -> void:
	_toi_active.clear()
	_toi_queue.clear()
	_toi_legacy = false
	_toi_refresh()
	for sl: Dictionary in _toi_slots:
		(sl.root as Control).visible = false


## TargetOfInterestUi.RefreshPrefabs: balk i toont activeTargets[i]; een balk met een andere vijand begint opnieuw:
## SetEnemy zet de CanvasGroup op alfa 0 en fadeTimer op 0 [B] (TargetOfInterestPrefab.c SetEnemy).
func _toi_refresh() -> void:
	while _toi_active.size() < TOI_SLOTS and not _toi_queue.is_empty():
		_toi_active.append(_toi_queue.pop_front())
	var em := _toi_em
	for i in TOI_SLOTS:
		var sl: Dictionary = _toi_slots[i]
		var id := -1
		if i < _toi_active.size():
			id = _toi_active[i]
		if int(sl.id) == id:
			continue
		sl.id = id
		sl.cur = -1.0
		sl.max = -1.0
		sl.inv = false
		(sl.fill as ColorRect).color = BOSS_BAR
		(sl.root as Control).visible = id >= 0
		if id >= 0:
			sl.fade = 0.0
			(sl.root as Control).modulate.a = 0.0
		if id >= 0 and em != null and is_instance_valid(em):
			var slot: int = em.id_to_slot(id)
			if slot >= 0:
				var t: Variant = em.type_of_slot(slot)
				(sl.name as Label).text = Data.text("Enemies/" + str(t.ename), str(t.ename))


## TargetOfInterestPrefab.UpdateHp / OnInvulnerableChanged: hp-tekst "cur / max", vulling = cur / max, blauw als onkwetsbaar.
## Update: fadeTimer += deltaTime / fadeTime, alfa = fadeTimer (0..1) [B].
func _update_toi(dt: float) -> void:
	if _toi_active.is_empty() or _toi_em == null or not is_instance_valid(_toi_em):
		return
	for i in mini(_toi_active.size(), TOI_SLOTS):
		var sl: Dictionary = _toi_slots[i]
		var id: int = _toi_active[i]
		if float(sl.fade) < 1.0:
			sl.fade = float(sl.fade) + dt / TOI_FADE
			(sl.root as Control).modulate.a = clampf(float(sl.fade), 0.0, 1.0)
		var cur: float = _toi_em.get_hp(id)
		var mx: float = _toi_em.get_max_hp(id)
		if cur != float(sl.cur) or mx != float(sl.max):
			sl.cur = cur
			sl.max = mx
			(sl.fill as ColorRect).anchor_right = clampf(cur / maxf(mx, 1.0), 0.0, 1.0)
			(sl.text as Label).text = "%s / %s" % [K.fmt_damage(cur), K.fmt_damage(mx)]
		var inv: bool = _toi_em.is_invulnerable(id)
		if inv != bool(sl.inv):
			sl.inv = inv
			(sl.fill as ColorRect).color = BOSS_INVULN if inv else BOSS_BAR


# ---------------------------------------------------------------- instellingen

## HP Bar Color: HealthUI.SetHealthBarColor (MyColorUtility.GetHealthBarColor, alfa 0,75) op beide HP-balken [B].
## Show HUD: UiManager.RefreshHud zet hudGroup.alpha op 1 of 0 (en HealthUI de balk onder de speler) [B].
## Minimap Size: MinimapUi.UpdateScale = localScale minimap_size; de dump is gemaakt bij 1,35, dus schaal
## minimap_size / 1,35 [B]; om de rechterbovenhoek [A] (de pivot van de RectTransform staat niet in de data).
func _apply_settings() -> void:
	var col: Color = Settings.hp_bar_color(int(Settings.get_value("hp_bar_color")))
	if _pb_hp_mat:
		_pb_hp_mat.albedo_color = col
	if _hp_fill:
		for ch in _hp_fill.get_children():
			if ch is ColorRect:
				(ch as ColorRect).color = col
	visible = Settings.show_hud()
	var mm: Control = _ui.get("GameUI/HUD/Minimap")
	if mm:
		var k := float(Settings.get_value("minimap_size")) / MINIMAP_DUMP_SCALE
		mm.pivot_offset = Vector2(mm.size.x, 0.0)
		mm.scale = Vector2(k, k)


## MinimapUi.OnRotationUpdated(y): de rand draait mee (euler z = y), de letters N/E/S/W blijven rechtop [B]. y = de
## yaw van de minimap (MinimapCamera: meedraaiend met de camera, of vast bij minimap_rotation 0). De dump is gemaakt
## bij rand-rotatie 180 [M]; Unity draait tegen de klok in, Godot met de klok mee.
func _update_minimap_border() -> void:
	# U-beeld: rand en minimap één keer opzoeken (was elk beeld een pad-opzoeking, has_method en call)
	if _border == null:
		_border = _ui.get("GameUI/HUD/Minimap/Border")
		if _border == null:
			return
	if _mmap == null:
		if _minimap == null or not _minimap.has_method("orientation_yaw"):
			return
		_mmap = _minimap as MINIMAP
		if _mmap == null:
			return
	var border := _border
	var y: float = _mmap.orientation_yaw()
	if y == _c_yaw:
		return                                  # zelfde draaiing als het vorige beeld (vaste minimap, stilstaande camera)
	_c_yaw = y
	if not _border_init:                        # draaipunten (midden) en de letters één keer; de maten veranderen niet
		_border_init = true
		border.pivot_offset = border.size * 0.5
		for ch in border.get_children():
			if ch is Control and String(ch.name) in ["N", "E", "S", "W"]:
				var c := ch as Control
				c.pivot_offset = c.size * 0.5
				_letters.append(c)
	border.rotation_degrees = -(y - BORDER_DUMP_ROT)
	var rot := -border.rotation
	for c: Control in _letters:
		c.rotation = rot


## De HP-waarden van dit beeld in _v_*: precies wat D.health() gaf, maar uit de PlayerHealth zelf (typed, zonder Dictionary
## en zonder zes opzoekingen op naam). Zonder echte PlayerHealth (testscène, D.fake) via D.health().
func _read_health() -> void:
	var hn := _health_node() if _real else null
	if hn != null:
		_v_hp = float(hn.hp)
		_v_max_hp = float(hn.max_hp)
		_v_sh = float(hn.shield)
		_v_max_sh = float(hn.max_shield)
		_v_over = float(hn.overheal)
		_v_max_over = float(hn.max_overheal)
		return
	var h := D.health()
	_v_hp = float(h["hp"])
	_v_max_hp = float(h["max_hp"])
	_v_sh = float(h["shield"])
	_v_max_sh = float(h["max_shield"])
	_v_over = float(h["overheal"])
	_v_max_over = float(h.get("max_overheal", 0.0))


## Run.stage.player.health als PlayerHealth (per speler onthouden), anders null.
func _health_node() -> PLAYER_HEALTH:
	var st: Node = Run.stage
	if st == null or not is_instance_valid(st):
		return null
	var pl: Variant = st.get("player")
	if pl is Object and is_instance_valid(pl):
		var pid: int = (pl as Object).get_instance_id()
		if pid != _hl_pid or _hl_node == null:        # nog geen PlayerHealth (de speler is net gemaakt): elk beeld opnieuw proberen
			_hl_pid = pid
			_hl_node = (pl as Object).get("health") as PLAYER_HEALTH
		if _hl_node != null and is_instance_valid(_hl_node):
			return _hl_node
		return null
	_hl_pid = 0
	_hl_node = null
	return null


func _refresh(force: bool) -> void:
	_real = D.fake.is_empty()                  # echt spel of testscène: elk beeld opnieuw (ook voor de _update_*-functies hierna)
	# HP en schild: de balken volgen direct (HealthUI.UpdateBars) [B]
	_read_health()
	var max_hp := maxf(_v_max_hp, 1.0)
	var hp := _v_hp
	var over := _v_over
	var max_over := maxf(_v_max_over, over)
	var over_frac := clampf(over / maxf(max_hp + max_over, 1.0), 0.0, 1.0) if over > 0.0 else 0.0
	# eerst de ruwe getallen vergelijken: balken en tekst hangen alleen hiervan af (zelfde beeld) [A]
	if force or hp != _c_hp or max_hp != _c_max_hp or over != _c_over or max_over != _c_max_over:
		_c_hp = hp
		_c_max_hp = max_hp
		_c_over = over
		_c_max_over = max_over
		_bar(_hp_fill, clampf(hp / max_hp, 0.0, 1.0), _hp_w, false)
		_bar(_hp_over, over_frac, _hp_w, true)
		# "{0:N0}/{1:N0}" van het gecombineerde HP (hp + overheal) zonder spaties
		_put_counter(_hp_label, P_HP + "/Text (TMP)", "", "%s/%s" % [K.fmt_big(int(hp + over)), K.fmt_big(int(max_hp + over))])
	var max_sh := _v_max_sh
	var sh := _v_sh
	if force or sh != _c_sh or max_sh != _c_max_sh:
		_c_sh = sh
		_c_max_sh = max_sh
		_update_shield_bar(sh, max_sh)
	_update_player_bar(hp / max_hp, over_frac, sh / max_sh if max_sh > 0.0 else -1.0)
	_last_hp = hp

	# level, klokken, tellers (zelfde tekst als het origineel, met de sprites van TMP); tekst alleen opmaken als het
	# getal anders is dan in het vorige beeld
	var lvl := _inv_level()
	if force or lvl != _c_level:
		_c_level = lvl
		if _level_fmt == "":
			_level_fmt = Data.text("Game_HUD/LEVEL", "LVL {level}")
		_put(_level_label, "GameUI/HUD/Top/T_Level", _level_fmt.replace("{level}", str(lvl)))
	_update_timer()
	var rt := int(MyTime.run_timer if _real else D.run_timer())
	if force or rt != _c_run:
		_c_run = rt
		_put(_run_label, "GameUI/HUD/Top/KillsAndGold/Timer/t_Timer_Run",
			"<size=110%%><sprite name=clock></size> %d:%02d" % [rt / 60, rt % 60])
	# F3: LOW_END (hud_every_s 0,1): zilver, goud en kills hoogstens 10 x per seconde lezen en opmaken; de getallen zelf blijven
	# exact (bij elke ronde worden de actuele waarden gelezen). Op de pc elk beeld, zoals voorheen. Bij minder dan 10 beelden
	# per seconde is elk beeld een ronde (een beeld duurt dan langer dan hud_every_s).
	var fdt := get_process_delta_time()
	_txt_t += fdt
	if force or _txt_every <= 0.0 or _txt_t >= _txt_every:
		_txt_t = 0.0
		var ivt := _inventory()                          # U-beeld: direct uit de inventaris (D.silver() enz. = prop() + inv() + int())
		var sv := ivt.silver if ivt != null else D.silver()
		if force or sv != _c_silver:
			_c_silver = sv
			_put_counter(_silver_label, "GameUI/HUD/Top/KillsAndGold/Silver/T_Silver", "<size=110%><sprite name=silver></size> ", K.fmt_big(sv))
		var gd := floorf(ivt.gold if ivt != null else D.gold())
		if force or gd != _c_gold:
			_c_gold = gd
			_put_counter(_gold_label, "GameUI/HUD/Top/KillsAndGold/Gold/T_Gold", "<size=110%><sprite name=gold></size> ", K.fmt_big(gd))
		var kl := Run.kills if _real else D.kills()
		if force or kl != _c_kills:
			_c_kills = kl
			_put_counter(_kills_label, "GameUI/HUD/Top/KillsAndGold/Kills/T_Kills", "<size=120%><sprite name=skull></size> ", K.fmt_big(kl))

	# inventaris en kistprijs: bij een gebeurtenis of een paar keer per seconde (spaart opzoekwerk per beeld)
	_slow_t += fdt
	if not (force or _inv_dirty or _slow_t > _slow_every):
		return
	_slow_t = 0.0
	_inv_dirty = false
	var price := _chest_price()
	if force or price != _c_chest:
		_c_chest = price
		_put_counter(_chest_label, "GameUI/HUD/Top/T_ChestPrice", "<size=115%><sprite name=chest></size><sprite name=gold>", K.fmt_big(price))
	# U-beeld: eerst een goedkope vingerafdruk van wapens, tomes en items (id, level, aantal, plekken); de lijsten met hun
	# iconen en namen (D.weapons() enz.) en de handtekening pas opnieuw als die verandert. Elke verandering van de lijsten
	# verandert ook de vingerafdruk, dus dezelfde vakjes op hetzelfde moment als eerst.
	var fp := _inv_fingerprint()
	if not force and fp != -1 and fp == _inv_fp:
		return
	_inv_fp = fp
	var w := D.weapons()
	var t := D.tomes()
	var it := D.items()
	var sig := _sig(w) + "|" + _sig(t) + "|" + _sig(it) + "|" + str(_slots("weapon_slots", 2)) + str(_slots("tome_slots", 2))
	if sig != _inv_sig:
		_inv_sig = sig
		_fill_slots(_weapons_grid, w, _slots("weapon_slots", 2))
		_fill_slots(_tomes_grid, t, _slots("tome_slots", 2))
		_fill_items(it)


## Alleen zetten als de tekst anders is (een RichTextLabel opnieuw opbouwen kost tijd).
func _put(lab: Control, path: String, txt: String) -> void:
	if lab == null or lab.get_meta("mb_txt", "") == txt:
		return
	lab.set_meta("mb_txt", txt)
	_set_tmp(lab, path, txt)


## Hetzelfde als _put(lab, path, prefix + getal), voor een teller met een icoon (prefix: de TMP-tags) en een getal van alleen
## cijfers, komma's, '-', '/' en ':'. UNITY_UI.set_text zet de TMP-tags elke keer opnieuw om (~150 us per tekst op de pc, ~0,7 ms op de
## Switch, bijna alles in tmp_to_bbcode). Het getal komt er letterlijk uit: de BBCode van "prefix + 0" met een andere
## cijfer ervoor is dezelfde BBCode met dat cijfer. Per label één keer afgeleid en gecontroleerd (_counter_tpl); komt
## het anders uit (geen RichTextLabel, tekst in hoofdletters, ander teken), dan het oude pad. Zelfde BBCode, dus hetzelfde beeld.
func _put_counter(lab: Control, path: String, prefix: String, number: String) -> void:
	if lab == null:
		return
	var txt := prefix + number
	if lab.get_meta("mb_txt", "") == txt:
		return
	lab.set_meta("mb_txt", txt)
	var tpl: Variant = _ctpl.get(path)
	if tpl == null:
		tpl = _counter_tpl(lab, path, prefix)
		_ctpl[path] = tpl
	if tpl is Array and (tpl as Array)[0] == prefix and _plain_number(number):
		(lab as RichTextLabel).text = (tpl as Array)[1] + number + (tpl as Array)[2]
	else:
		_set_tmp(lab, path, txt)


static func _plain_number(n: String) -> bool:
	for i in n.length():
		var c := n.unicode_at(i)
		if not ((c >= 48 and c <= 58) or c == 44 or c == 45 or c == 47):      # 0-9 : , - /
			return false
	return true


## [prefix, begin, eind] van de BBCode van prefix + getal, of false als het getal er niet letterlijk uit te halen is.
func _counter_tpl(lab: Control, path: String, prefix: String) -> Variant:
	var rl := lab as RichTextLabel
	if rl == null or not rl.bbcode_enabled:
		return false
	_set_tmp(lab, path, prefix + "0")
	var b0 := rl.text
	_set_tmp(lab, path, prefix + "1")
	var b1 := rl.text
	if b0.length() != b1.length():
		return false
	var i := 0
	while i < b0.length() and b0[i] == b1[i]:
		i += 1
	if i >= b0.length() or b0[i] != "0" or b1[i] != "1" or b0.substr(i + 1) != b1.substr(i + 1):
		return false
	var head := b0.substr(0, i)
	var tail := b0.substr(i + 1)
	# controle met een getal van meer tekens (komma's, streepje, schuine streep)
	for probe in ["12,345", "-6", "7/89", "0:05"]:
		_set_tmp(lab, path, prefix + probe)
		if rl.text != head + probe + tail:
			return false
	return [prefix, head, tail]


## De level van de speler (D.level() zonder prop() en inv()).
func _inv_level() -> int:
	var inv := _inventory()
	return inv.level if inv != null else D.level()


## Run.inventory als PlayerInventory (null in de testscène of met een ander soort inventaris).
func _inventory() -> PLAYER_INV:
	if not _real:
		return null
	var inv: Node = Run.inventory
	if inv == null or not is_instance_valid(inv):
		return null
	return inv as PLAYER_INV


## Vingerafdruk van wapens, tomes en items: id, level, aantal en het aantal plekken. -1 = onbekend (een ander soort lijst
## dan verwacht, of de testscène): dan altijd opnieuw bouwen.
func _inv_fingerprint() -> int:
	var inv := _inventory()
	if inv == null:
		return -1
	var h := 17
	for w: Variant in inv.weapons:
		var wb := w as WeaponBase
		if wb == null:
			return -1
		h = (h * 31 + wb.id.hash() * 7 + wb.level) & 0xFFFFFFFFFFFF
	h = (h * 31 + 1) & 0xFFFFFFFFFFFF
	for t: Variant in inv.tomes:
		var tm := t as TOME_INV.Tome
		if tm == null:
			return -1
		h = (h * 31 + tm.id.hash() * 7 + tm.level) & 0xFFFFFFFFFFFF
	h = (h * 31 + 2) & 0xFFFFFFFFFFFF
	for it: Variant in inv.items:
		var ib := it as ItemBase
		if ib == null:
			return -1
		h = (h * 31 + ib.id.hash() * 7 + ib.amount) & 0xFFFFFFFFFFFF
	h = (h * 31 + _slots("weapon_slots", 2)) & 0xFFFFFFFFFFFF
	return (h * 31 + _slots("tome_slots", 2)) & 0xFFFFFFFFFFFF


## Balk uit de dump vullen: breedte = deel x volle breedte (van links, of van rechts voor de overheal).
func _bar(c: Control, frac: float, full_w: float, from_right: bool) -> void:
	if c == null:
		return
	c.size.x = full_w * clampf(frac, 0.0, 1.0)
	c.position.x = full_w - c.size.x if from_right else 0.0


## De HP-balk hangt aan de speler, niet aan het HUD: mee opruimen.
func _exit_tree() -> void:
	if is_instance_valid(_player_bar):
		_player_bar.queue_free()


## Een vlak van 1 x 1 m voor de HP-balk onder de speler: onbelicht, doorzichtig, dubbelzijdig, zonder dieptetest
## (materiaal m_TopUI...); prio = tekenvolgorde (achtergrond, vulling, overheal).
func _pb_quad(col: Color, prio: int) -> MeshInstance3D:
	var q := QuadMesh.new()
	q.size = Vector2.ONE
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.no_depth_test = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.render_priority = prio
	m.albedo_color = col
	var mi := MeshInstance3D.new()
	mi.mesh = q
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_pb_face.add_child(mi)
	return mi


## Vlak van x0 tot x1 en y0 tot y1 (m, in het vlak van de balk: x naar rechts, y omhoog).
static func _pb_place(mi: MeshInstance3D, x0: float, x1: float, y0: float, y1: float) -> void:
	mi.visible = x1 - x0 > 0.0005
	mi.position = Vector3((x0 + x1) * 0.5, (y0 + y1) * 0.5, 0.0)
	mi.scale = Vector3(maxf(x1 - x0, 0.0005), y1 - y0, 1.0)


## De HP-balk onder de speler (PlayerUI): een 3D-balk van 2 x 0,2 m die aan de speler hangt, zoals het origineel.
## HealthUI.Update [B]: localPosition = (0, -2,3, 0) + 2 · t · (vlakke richting speler -> camera), met
## t = 1 - (180 - hoek(camera vooruit, omhoog)) / 90; kijkt de camera niet omlaag, dan blijft de vorige plek staan.
## LookAtCamera (invert) [B]: de balk draait elk beeld naar de camera. Gemeten in de speel-log: -2,3 bij alle vier
## personages, verschuiving = 2 · helling / 90 [M].
func _update_player_bar(hp_frac: float, over_frac: float, sh_frac: float) -> void:
	if _player_bar == null:
		return
	var player: Variant = Run.stage.get("player") if Run.stage != null else null
	var cam := get_viewport().get_camera_3d()
	if not (player is Node3D) or cam == null or not D.fake.is_empty():
		_player_bar.visible = false
		return
	var p := player as Node3D
	if _player_bar.get_parent() != p:
		if _player_bar.get_parent() != null:
			_player_bar.get_parent().remove_child(_player_bar)
		p.add_child(_player_bar)
	# HealthUI.canvasGroup volgt Show HUD; tijdens het aankomstportaal staat PlayerUI uit (OnPortalOpen/Close)
	_player_bar.visible = visible and not _hide_until_started
	if not _player_bar.visible:
		return
	var base: Vector3 = p.call("render_position") if p.has_method("render_position") else p.global_position
	var cam_pos := cam.global_position
	var fwd := -cam.global_basis.z
	if fwd.y < 0.0:
		var t := 1.0 - (180.0 - rad_to_deg(fwd.angle_to(Vector3.UP))) / 90.0
		var to_cam := Vector3(cam_pos.x - base.x, 0.0, cam_pos.z - base.z)
		_pb_shift = to_cam.normalized() * PB_SHIFT * t if to_cam.length() > 0.00001 else Vector3.ZERO
	var pos := base + Vector3(0.0, -PB_DROP, 0.0) + _pb_shift
	_player_bar.global_position = pos
	# naar de camera: +Z van het vlak wijst naar de camera, +X naar rechts op het scherm
	var z := cam_pos - pos
	if z.length() > 0.001:
		z = z.normalized()
		var x := Vector3.UP.cross(z)
		x = x.normalized() if x.length() > 0.001 else cam.global_basis.x
		_pb_face.global_basis = Basis(x, z.cross(x), z)
	# U-beeld: de vlakken (plek, schaal, zichtbaar) alleen opnieuw zetten als hun waarde veranderde; de plek en draaiing van de
	# hele balk hierboven volgen wel elk beeld. Dezelfde eindstand als elk beeld alles zetten.
	var w := PB_SIZE.x * 0.5
	var h := PB_SIZE.y * 0.5
	if hp_frac != _pb_hp_f or over_frac != _pb_ov_f or sh_frac != _pb_sh_f:
		if _pb_hp_f < 0.0 and _pb_ov_f < 0.0:
			_pb_place(_pb_back, -w, w, -h, h)
		_pb_hp_f = hp_frac
		_pb_ov_f = over_frac
		_pb_place(_pb_hp, -w, -w + PB_SIZE.x * clampf(hp_frac, 0.0, 1.0), -h, h)
		_pb_place(_pb_over, w - PB_SIZE.x * clampf(over_frac, 0.0, 1.0), w, -h, h)
		# ShieldBar boven de HpBar (VerticalLayoutGroup in Bars) [B]; hoogte en tussenruimte [A]: half zo hoog, 0,1 · hoogte ertussen
		var has_sh := sh_frac >= 0.0
		var sy0 := h + PB_SIZE.y * 0.1
		var sy1 := sy0 + PB_SIZE.y * 0.5
		_pb_sh_f = sh_frac
		_pb_sh_back.visible = has_sh
		_pb_sh.visible = has_sh
		if has_sh:
			_pb_place(_pb_sh_back, -w, w, sy0, sy1)
			_pb_place(_pb_sh, -w, -w + PB_SIZE.x * clampf(sh_frac, 0.0, 1.0), sy0, sy1)


func _chest_price() -> int:
	if not D.fake.is_empty():
		return int(D.fake.get("chest_price", 72))
	if _money_script == null and ResourceLoader.exists(MONEY_PATH):
		_money_script = load(MONEY_PATH) as GDScript         # U-beeld: één keer (was elke keer exists + load)
	if _money_script and _money_script.has_method("current_chest_price"):
		return int(_money_script.call("current_chest_price"))
	return 0


func _slots(method: String, default: int) -> int:
	var inv := D.inv()
	if D.fake.is_empty() and inv and inv.has_method(method):
		return mini(int(inv.call(method)), 4)
	return default


func _sig(entries: Array) -> String:
	var s := ""
	for e in entries:
		s += "%s:%d:%d," % [e["id"], e["level"], e["amount"]]
	return s


func _update_timer() -> void:
	if _timer_label == null:
		return
	var t := 0.0
	var swarm: bool = MyTime.final_swarm_running if _real else D.final_swarm_running()
	if swarm:
		# in de final swarm telt de klok omhoog, in het rood (GameTimer)
		t = MyTime.final_swarm_timer if _real else D.final_swarm_timer()
		# de kleur alleen zetten als hij wisselt: add_theme_color_override elk beeld liet de Label elk beeld opnieuw
		# opbouwen (~17 us per beeld op de pc). Zelfde beeld.
		if _timer_red != 1:
			_timer_red = 1
			_timer_label.add_theme_color_override("font_color", Color(1, 0, 0))
	else:
		# stageTime is vast binnen een stage: een keer opzoeken (D.stage_time() zoekt elke keer JSON-paden op)
		if not _real or _stt_key.size() != 3 or _stt_key[0] != Run.map_name or _stt_key[1] != Run.stage_index \
				or _stt_key[2] != Run.final_boss_stage:
			_stt_key = [Run.map_name, Run.stage_index, Run.final_boss_stage] if _real else []
			_stt = D.stage_time()
		t = clampf(_stt - (MyTime.stage_timer if _real else D.stage_timer()), 0.0, _stt)
		if _timer_red != 0:
			_timer_red = 0
			_timer_label.add_theme_color_override("font_color", Color.WHITE)
	# de tekst toont hele seconden (K.fmt_clock): alleen opmaken als de seconde wisselt
	var s := maxi(0, int(floor(t)))
	if s != _c_clock:
		_c_clock = s
		_timer_label.text = K.fmt_clock(t)


## XpBarUI: schaal naar het doel met min(1, dt x 8); tijdens het level-up-scherm vol en regenboogkleurig. [B]
func _update_xp(dt: float) -> void:
	var target := 1.0 if _leveling else _xp_fraction()
	_xp_shown = lerpf(_xp_shown, target, minf(1.0, dt * 8.0))
	# F3: de balk alleen verzetten als hij echt anders staat (size.x en position.x zijn twee Control-aanroepen met een
	# herindeling). Pc: bij elk verschil in breedte (zelfde beeld). LOW_END: pas bij _xp_eps (0,5 eenheid) verschil, of als de
	# balk zijn doel bereikt heeft (dan staat hij precies goed).
	var xw := _xp_w * clampf(_xp_shown, 0.0, 1.0)
	if xw != _xp_drawn and (absf(xw - _xp_drawn) >= _xp_eps or absf(target - _xp_shown) * _xp_w < 0.01):
		_xp_drawn = xw
		_bar(_xp_fill, _xp_shown, _xp_w, false)
	# kleur en materiaal van de vulling hangen alleen van _leveling af: alleen bij een wissel zetten
	var lv := 1 if _leveling else 0
	if lv != _xp_lv:
		_xp_lv = lv
		var fill := _xp_fill.get_child(0) as ColorRect if _xp_fill and _xp_fill.get_child_count() > 0 else null
		if fill:
			# tijdens het level-up-scherm: zes harde regenboogvlakken die opschuiven (schermafbeelding spel_levelup2) [M]
			fill.color = Color.WHITE if _leveling else COL_XP_FILL
			if _leveling and fill.material == null:
				var sh := Shader.new()
				sh.code = RAINBOW_SHADER
				var m := ShaderMaterial.new()
				m.shader = sh
				fill.material = m
			elif not _leveling and fill.material != null:
				fill.material = null


## D.xp_fraction() is een pure functie van xp en level van de inventaris (XpUtility-tabellen): alleen opnieuw rekenen (Array,
## has_method, call) als een van de twee veranderde. U-beeld (24-10); zelfde getal.
func _xp_fraction() -> float:
	if not _real:
		return D.xp_fraction()
	var inv := _inventory()
	if inv == null:
		return D.xp_fraction()
	var pid := inv.get_instance_id()
	if pid != _xf_id or inv.xp != _xf_xp or inv.level != _xf_lv:
		_xf = D.xp_fraction()
		_xf_id = pid
		_xf_xp = inv.xp
		_xf_lv = inv.level
	return _xf


## LowHpUi + PlayerEffects.Update: dangerValue loopt achter dangerTarget aan (dt x 1,5); onder 25% HP stijgt het doel bij
## schade met (verlies / max) x 4, en zakt na 15 s onder 25% met 0,02 per s; boven 25% is het doel 0. Alfa = dangerValue. [B]
func _update_danger(dt: float) -> void:
	var combined := _v_hp + _v_over                       # _refresh las ze in dit beeld al
	var combined_max := maxf(_v_max_hp + _v_over, 1.0)
	# U-beeld: niets aan de hand (geen gevaar, geen doel, meer dan 25 % HP) en het vignet staat uit: er verandert niets
	if _danger == 0.0 and _danger_target == 0.0 and combined > 0.0 and combined / combined_max >= 0.25 and _danger_a == 0.0:
		_below_t = 0.0
		return
	if combined <= 0.0:
		_danger_target = 0.0
	elif combined / combined_max >= 0.25:
		_danger_target = 0.0
		_below_t = 0.0
	else:
		_below_t += dt
		if _below_t > 15.0:
			_danger_target = maxf(0.0, _danger_target - 0.02 * dt)
	_danger += (_danger_target - _danger) * minf(1.0, dt * 1.5)
	# instelling Low HP Effects uit: dangerValue en dangerTarget 0 [B] PlayerEffects.Update (cfVisualsSettings)
	if int(Settings.get_value("low_hp_effects")) == 0:
		_danger = 0.0
		_danger_target = 0.0
	var a := clampf(_danger, 0.0, 1.0)
	if a != _danger_a:                                    # alleen zetten als het anders is (was elk beeld)
		_danger_a = a
		_low_hp.modulate.a = a


func _on_player_damaged(amount: float, _source: String) -> void:
	var h := D.health()
	var combined_max := maxf(float(h["max_hp"]) + float(h["overheal"]), 1.0)
	var combined := float(h["hp"]) + float(h["overheal"])
	if combined / combined_max < 0.25:
		_danger_target = clampf(_danger_target + amount / combined_max * 4.0, 0.0, 1.0)
		_below_t = 0.0


## Items (ItemsHudElementPrefab): icoon 50 x 50 met "xN" bij 2 of meer, alfa 0,8, in volgorde van oppakken.
func _fill_items(entries: Array) -> void:
	for c in _items_flow.get_children():
		c.queue_free()
	for e in entries:
		var cell := Control.new()
		cell.custom_minimum_size = Vector2(50, 50)
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var ic := K.tex_rect(e.get("icon"), Vector2.ZERO, Color("ffffffcc"))
		ic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		cell.add_child(ic)
		if int(e["amount"]) >= 2:
			# Count: TMP alagard 20, wit 0,8, gecentreerd in een vak van 200 x 50 op (-57, 22) van het icoon, dus
			# rechtsonder [M uidump beeld_items_hud; megakip 17-10: stond eerst midden onder en over het icoon]
			var td: Dictionary = _item_count_td().duplicate()
			td["t"] = "x%d" % int(e["amount"])
			var box := Control.new()
			box.mouse_filter = Control.MOUSE_FILTER_IGNORE
			box.position = ITEM_COUNT_POS
			box.size = ITEM_COUNT_BOX
			box.add_child(UNITY_UI._text(td, ITEM_COUNT_BOX))
			cell.add_child(box)
		_items_flow.add_child(cell)


const ITEM_COUNT_POS := Vector2(-57, 22)
const ITEM_COUNT_BOX := Vector2(200, 50)
static var _count_td: Dictionary = {}

## TMP-instellingen van ItemUiPrefab/Count uit de dump spel_powerups (MbMeter uidump items_hud).
static func _item_count_td() -> Dictionary:
	if _count_td.is_empty():
		var dump := UNITY_UI.load_dump("spel_powerups")
		for cv in dump.get("canvases", []):
			for n in cv.get("nodes", []):
				if n.path == "GameUI/HUD/ItemsUi/ItemUiPrefab(Clone)/Count" and n.has("text"):
					_count_td = n.text
		if _count_td.is_empty():
			_count_td = {"t": "", "font": "alagard SDF", "size": 20, "color": [1, 1, 1, 0.8], "align": 514}
	return _count_td


## Wapen- en tomevakjes (InventoryItemPrefabUI, maten uit de dump): 60 x 60, achtergrond (0, 0, 0, 0,25), icoon 50 x 50
## op (5, 5), "LVL n" (alagard 21, onder midden, vak 60 x 66); er staan max(aantal, beschikbare plekken) vakjes;
## lege vakjes zijn alleen een donker vlak. [B] [M]
func _fill_slots(grid: GridContainer, entries: Array, available: int) -> void:
	for c in grid.get_children():
		c.queue_free()
	var cell_path := P_WEAPONS + "/ItemContainer(Clone)"
	var cell: Dictionary = _nodes.get(cell_path, {})
	var bg_col := UNITY_UI._col(cell.get("image", {}).get("color", [0, 0, 0, 0.251]))
	var lvl_t: Dictionary = _tdump.get(cell_path + "/T_Level", {})
	var total := maxi(entries.size(), available)
	for i in total:
		var p := Control.new()
		p.custom_minimum_size = Vector2(60, 60)
		p.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var bg := ColorRect.new()
		bg.color = bg_col
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		p.add_child(bg)
		if i < entries.size():
			var e: Dictionary = entries[i]
			var ic := K.tex_rect(e.get("icon"), Vector2(50, 50))
			ic.position = Vector2(5, 5)
			ic.size = Vector2(50, 50)
			p.add_child(ic)
			var n := int(e["level"])
			var lab := Label.new()
			lab.mouse_filter = Control.MOUSE_FILTER_IGNORE
			lab.position = Vector2.ZERO
			lab.size = Vector2(60, 66.26)
			if lvl_t.is_empty():
				lab.add_theme_font_size_override("font_size", 21)
				lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				lab.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
			else:
				UNITY_UI.apply_text_style(lab, lvl_t, 21.0)
			lab.text = "LVL %d" % n if n < 100 else str(n)
			p.add_child(lab)
			# een wapen dat de eindbaas heeft afgepakt (WeaponBase.enabled uit) is grijs [A]
			var src: Variant = e.get("src")
			if src is Object and "enabled" in src and not bool(src.get("enabled")):
				p.modulate = Color(0.35, 0.35, 0.35, 0.85)
		grid.add_child(p)


# ---------------------------------------------------------------- gebeurtenissen

## "[E] Open chest (72)": de toets als toetsplaatje (Glyph) en daarachter de tekst. In het origineel is dit een wereld-canvas.
func _on_prompt(text: String) -> void:
	_prompt_box.visible = text != "" and _encounters_open == 0
	var rx := RegEx.new()
	rx.compile("^\\[(\\w+)\\]\\s*(.*)$")
	var m := rx.search(text)
	_prompt_glyph.visible = false
	_prompt_label.text = text
	if m:
		var g := K.tex(m.get_string(1).to_lower())
		if g:
			_prompt_glyph.texture = g
			_prompt_glyph.visible = true
			_prompt_label.text = m.get_string(2)


func _on_stage_started(_stage_index: int) -> void:
	_alert_t = -1.0
	_alert.visible = false
	_toi_clear()
	_title_t = -1.0
	_title_box.modulate.a = 0.0
	for c in _objectives.get_children():
		c.queue_free()
	_obj_rows.clear()
	_obj_current = {}
	_objective_stage += 1
	_danger = 0.0
	_danger_target = 0.0
	# ObjectiveUi.Start: na 4,0 s het eerste doel (op de eindbaas-map na 0,5 s) [B]
	var first := Data.text("Game_HUD/OBJECTIVE_FIND_BOSS", "Find the Boss Portal")
	var delay := 4.0
	if Run.final_boss_stage:
		first = Data.text("Game_HUD/OBJECTIVE_DEFEAT_BOSS_FINAL", "Defeat the Final Boss")
		delay = 0.5
	# _ready roept dit aan en de stage stuurt daarna stage_started: alleen de laatste timer telt, anders kwam het eerste
	# doel twee keer (ObjectiveComplete bij de start, het origineel speelt alleen ObjectiveSlide [M] log_audio geluid)
	_objective_gen += 1
	_first_obj = [first, delay]
	# de timer start pas bij StartPlaying (_on_timers_started): de HUD van het origineel gaat dan pas aan, dus
	# ObjectiveUi.Start ook; ObjectiveSlide klonk 4 s te vroeg (0,98 tegen 5,00 s stagetijd) [M] fx_wapen


## Invoke / WaitForSeconds zoals Unity [B]: telt vanaf het beeld na het aanroepen (dat beeld niet) en vuurt in het
## eerste beeld waarin de tijd om is; loopt ook in pauzes door (de HUD verwerkt altijd). Met get_tree().create_timer
## telde Godot het beeld van het maken soms al mee: ObjectiveSlide een beeld te vroeg (4,983 tegen 5,000 s) [M] fx_wapen
func _wait(sec: float, cb: Callable) -> void:
	_waits.append([sec, Engine.get_process_frames(), cb])


func _step_waits(delta: float) -> void:
	if _waits.is_empty():
		return
	var frame := Engine.get_process_frames()
	var due: Array = []
	for w in _waits:
		if int(w[1]) == frame:
			continue
		w[0] = float(w[0]) - delta
		if float(w[0]) <= 0.000001:
			due.append(w)
	for w in due:
		_waits.erase(w)
		(w[2] as Callable).call()


func _schedule_first_objective() -> void:
	if _first_obj.is_empty():
		return
	var first: String = _first_obj[0]
	var delay: float = _first_obj[1]
	_first_obj = []
	if D.fake.is_empty() and Run.stage != null:
		_wait(delay, _first_objective.bind(first, _objective_gen))


func _first_objective(text: String, gen: int) -> void:
	if gen == _objective_gen:
		add_objective(text)


## ObjectiveUi.AddObjective: CancelInvoke(FirstObjective); het huidige doel meteen afvinken (Complete, geluid
## ObjectiveComplete 0,25), dan de coroutine AnimateObjective: 1,0 s wachten (Unity-tijd: loopt ook in pauzes door),
## nieuwe rij onderaan, vinkvakje alleen als hij af kan, geluid ObjectiveSlide 0,4. Geen wachtrij: elke aanroep heeft
## zijn eigen coroutine. Afgevinkte rijen blijven staan (er is geen Destroy) [B]; gemeten in een speelsessie [M].
func add_objective(text: String, checkbox: bool = true) -> void:
	_objective_gen += 1
	if not _obj_current.is_empty():
		_complete_objective(_obj_current)
		SFX.play_lin("ObjectiveComplete", 0.25)                 # ObjectiveUi/AudioComplete 0,25 [B]
	# methode i.p.v. lambda: een lambda blijft hangen als de HUD bij een scènewissel verdwijnt
	_wait(1.0, _spawn_objective.bind(text, checkbox, _objective_stage))


func _spawn_objective(text: String, checkbox: bool, stage_gen: int) -> void:
	if stage_gen != _objective_stage:
		return
	var row := _make_objective(text, checkbox)
	_objectives.add_child(row.c)
	_obj_rows.append(row)
	_obj_current = row
	SFX.play_lin("ObjectiveSlide", 0.4)                         # ObjectiveUi/AudioNew 0,4 [B] [M] log_audio
	_objective_text = text
	_place_objective(row)
	# RefreshText -> Invoke("PadAndRebuild", 0,5): paddingWidth = -(2 · 20 + breedte van de rij) [B]
	_wait(0.5, _pad_objective.bind(row, stage_gen))


func _pad_objective(row: Dictionary, stage_gen: int) -> void:
	if stage_gen != _objective_stage or not is_instance_valid(row.c):
		return
	row.pad_w = -float(int(2.0 * 20.0 + (row.c as Control).custom_minimum_size.x))
	row.pad = row.pad_w


## ObjectivePrefabUi.Complete: vinkje aan, timer 0, padding 0, completed. De groene flits verloopt in Update [B].
func _complete_objective(row: Dictionary) -> void:
	if row.done or not is_instance_valid(row.c):
		return
	row.done = true
	row.t = 0.0
	row.pad = 0.0
	if row.mark:
		(row.mark as Control).visible = true
	(row.bg as ColorRect).color = Color(0, 1, 0, 1)
	_place_objective(row)


## ObjectivePrefabUi.Update (MyTime.deltaTime) [B]:
## - binnenkomen (1,0 s): padding.left = lerp(paddingWidth, 0, OutCubic), grijze puls (v, v, v) met
##   v = 0,95 - |((t · 4) mod 1,9) - 0,95|, schaal 1,5 -> 1 (OutCirc); daarna zwart, schaal 1.
## - afgevinkt (0,5 s): groen (0, 1, 0) -> #003300 (InQuad), schaal 1,5 -> 1 (OutCirc).
func _update_objectives(dt: float) -> void:
	for row in _obj_rows:
		var c: Control = row.c
		if not is_instance_valid(c):
			continue
		var t: float = row.t
		if t >= 1.0:
			if row.pad != 0.0:
				row.pad = 0.0
				_place_objective(row)
			continue
		var bg := row.bg as ColorRect
		if row.done:
			t = minf(1.0, t + 2.0 * dt)
			bg.color = Color(0, 1, 0, 1).lerp(COL_OBJ_DONE, t * t)
			c.scale = Vector2.ONE * lerpf(1.5, 1.0, _out_circ(t))
		else:
			t = minf(1.0, t + dt)
			row.pad = float(int(lerpf(row.pad_w, 0.0, 1.0 - pow(1.0 - t, 3.0))))
			var x := fmod(t * 4.0, 1.9)
			var v := 0.95 - absf(x - 0.95)
			bg.color = Color(v, v, v, 1)
			c.scale = Vector2.ONE * lerpf(1.5, 1.0, _out_circ(t))
			if t >= 1.0:
				bg.color = Color(0, 0, 0, 1)
				c.scale = Vector2.ONE
				row.pad = 0.0
		row.t = t
		_place_objective(row)


func _place_objective(row: Dictionary) -> void:
	var c: Control = row.c
	c.pivot_offset = c.custom_minimum_size * 0.5               # draaipunt van de rij: midden [A] (past op de dumps)
	(row.bg as Control).position.x = row.pad
	if row.t == 0.0 and not row.done:
		c.scale = Vector2(1.5, 1.5)


static func _out_circ(t: float) -> float:
	return sqrt(maxf(0.0, 1.0 - (t - 1.0) * (t - 1.0)))


## ObjectivePrefabUi (maten uit de dump): vlak (overlay) hoogte 48; vinkvakje HollowSquare 24 x 24 op (15, 10) met
## daarin het vinkje psd_checkmark 24 x 24 op (+2,22, -1,06), kleur (0,253, 1, 0), uit tot Complete; tekst Pixter
## Granular 28 op (49, 10); breedte = tekst + 64 (zonder vinkvakje + 30). [M]
func _make_objective(text: String, checkbox: bool) -> Dictionary:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var bg := ColorRect.new()
	bg.name = "Bg"
	bg.color = Color(0, 0, 0, 1)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.add_child(bg)
	var x := 15.0
	var mark: Control = null
	if checkbox:
		var chk := K.tex_rect(K.tex("HollowSquare"), Vector2(24, 24))
		chk.name = "Check"
		chk.position = Vector2(15, 10)
		chk.size = Vector2(24, 24)
		bg.add_child(chk)
		mark = K.tex_rect(K.tex("psd_checkmark"), Vector2(24, 24))
		mark.name = "CheckMark"
		mark.position = Vector2(2.22, -1.06)
		mark.size = Vector2(24, 24)
		mark.self_modulate = COL_OBJ_MARK
		mark.visible = false
		chk.add_child(mark)
		x = 49.0
	var t: Dictionary = _tdump.get(P_OBJ + "/t_objective", {})
	var lab := Label.new()
	lab.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if t.is_empty():
		lab.add_theme_font_size_override("font_size", 28)
	else:
		UNITY_UI.apply_text_style(lab, t, 28.0)
	lab.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	lab.text = text
	lab.position = Vector2(x, 10)
	var tw := lab.get_theme_font("font").get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 28).x
	lab.size = Vector2(tw + 4, 28)
	bg.add_child(lab)
	bg.size = Vector2(x + tw + 15, 48)
	c.custom_minimum_size = bg.size
	return {"c": c, "bg": bg, "mark": mark, "t": 0.0, "done": false, "pad": 0.0, "pad_w": 0.0}


func _on_timers_started() -> void:
	if _hide_until_started:
		_hide_until_started = false
		create_tween().tween_property(self, "modulate:a", 1.0, 0.3)
	# MapTitle.StartAnimation
	var sd: Dictionary = Run.stage_data()
	var tier := clampi(Run.tier, 0, 2)
	var tier_txt: String = Data.text("Other/TIER_SMART", "Tier {tier}").replace("{tier}", str(Run.tier + 1))
	_title_tier.text = tier_txt
	_title_tier.add_theme_color_override("font_color", TIER_COLORS[tier])
	_title_name.text = String(sd.get("localizedName", "")).to_upper()
	_title_full_desc = String(sd.get("localizedDescription", ""))
	_title_desc.text = ""
	_title_chars = 0.0
	_title_alpha = 0.0
	_title_typing = false
	_title_wait = 0.0
	_title_t = 0.0
	_title_frame = Engine.get_process_frames()
	_schedule_first_objective()


func _update_title(dt: float) -> void:
	if _title_t < 0.0:
		return
	# MapTitle.totalTimer telt pas vanaf het beeld na StartAnimation (de stageklok ook): eerder klonk MapStart een beeld
	# te vroeg (0,483 tegen 0,500 s, alle 42 runs) [M] fx_wapen
	if Engine.get_process_frames() == _title_frame:
		return
	var was := _title_t
	_title_t += dt
	var a := 0.0
	var lin := 0.0                                                 # MapTitle.alphaTimer (lineair)
	if _title_t >= TITLE_DELAY:
		# totalTimer >= delay: textSfx (MapStart 0,5) één keer [B] MapTitle.Update; eerder meteen bij StartPlaying, het
		# origineel 0,50 s later [M] geluid_wapen
		if was < TITLE_DELAY:
			SFX.play_lin("MapStart", 0.5)
		# alphaTimer += dt / fadeTime, al in het beeld van MapStart (MapTitle.Update) [B]
		_title_alpha = minf(_title_alpha + dt / TITLE_FADE_IN, 1.0)
		lin = _title_alpha
		a = 2.0 * lin * lin if lin < 0.5 else 1.0 - pow(-2.0 * lin + 2.0, 2.0) * 0.5   # Easing.InOutQuad [B]
	if _title_t > TITLE_FADE_OUT_AT:
		a = minf(a, 1.0 - clampf((_title_t - TITLE_FADE_OUT_AT) / TITLE_FADE_OUT, 0.0, 1.0))
	_title_box.modulate.a = a
	var s := lerpf(0.8, 1.0, clampf((_title_t - TITLE_DELAY) / TITLE_FADE_IN, 0.0, 1.0))
	_title_box.pivot_offset = _title_box.size * 0.5
	_title_box.scale = Vector2(s, s)
	# de beschrijving wordt getypt (0,05 s per teken, Blip7) zodra alphaTimer (lineair) >= 0,3 is [B]: eerste Blip op
	# 1,10 s; met de afgevlakte alfa kwam hij op 1,27 s (origineel 1,08) [M] geluid_wapen
	# TypeDescription (coroutine) [B]: meteen de eerste letter met zijn Blip, daarna WaitForSeconds(0,05) per letter.
	# Eerder telde de namaak letters uit de tijd (de eerste pas na 3 beelden) en kwam de eerste Blip 3 beelden na het
	# origineel (1,133 tegen 1,083 s) [M] fx_wapen
	if _title_typing and int(_title_chars) < _title_full_desc.length():
		_title_wait -= dt
	if lin >= 0.3 and not _title_typing:
		_title_typing = true
		_title_wait = 0.0
	if _title_typing and int(_title_chars) < _title_full_desc.length() and _title_wait <= 0.000001:
		_title_chars = float(int(_title_chars) + 1)
		_title_wait = 0.05
		# letterSfx = SfxType: AudioSource 0,1, RandomSfx toonhoogte 0,7-0,9 en volume +-15 % [B] [M] scenario geluid_kist
		SFX.play_lin("sfx_sounds_Blip7", 0.1 * randf_range(0.85, 1.15), 0.8, 0.125, 0.0)
		_title_desc.text = _title_full_desc.substr(0, mini(int(_title_chars), _title_full_desc.length()))
	if _title_t > TITLE_FADE_OUT_AT + TITLE_FADE_OUT:
		_title_t = -1.0
		_title_box.modulate.a = 0.0


func _on_boss_spawned(_boss: Node) -> void:
	_toi_scan()
	show_alert(Data.text("Game_HUD/ALERT_BOSS", "Boss Spawned!"), COL_BOSS)
	if not Run.final_boss_stage:
		add_objective(Data.text("Game_HUD/OBJECTIVE_DEFEAT_BOSS", "Defeat the Boss"))


## SummonerController.EventMiniboss: Enemy.A_TargetOfInterestSpawn geldt voor elke Enemy.IsBoss, dus ook voor minibazen [B]
func _on_miniboss_spawned(_enemy_data_name: String) -> void:
	_toi_scan()


## Alleen zonder EnemyManager (UI-test): de samengetelde balk van boss_health_changed in de eerste plek.
func _on_boss_health(current: float, maximum: float, boss_name: String) -> void:
	if _toi_manager() != null:
		return
	_toi_legacy = true
	var sl: Dictionary = _toi_slots[0]
	(sl.root as Control).visible = true
	(sl.root as Control).modulate.a = 1.0
	if boss_name != "":
		(sl.name as Label).text = boss_name
	(sl.fill as ColorRect).anchor_right = clampf(current / maxf(maximum, 1.0), 0.0, 1.0)
	(sl.text as Label).text = "%s / %s" % [K.fmt_damage(current), K.fmt_damage(maximum)]


func _on_boss_cleared() -> void:
	if _toi_legacy:
		(_toi_slots[0].root as Control).visible = false


func _on_boss_defeated(final_boss: bool) -> void:
	# ObjectiveUi.OnStageBossDied (alleen op de eindbaas-map): het huidige doel afvinken, geen nieuw doel [B]
	if final_boss or Run.final_boss_stage:
		if not _obj_current.is_empty() and not _obj_current.done:
			_complete_objective(_obj_current)
			SFX.play_lin("ObjectiveComplete", 0.25)
		return
	# ObjectiveUi.OnBossDefeated: "Enter the Portal" als er een portaal opent, anders "Survive..." (zonder vinkvakje) [B]
	var portal := Run.stage_index < Run.tier and not Run.is_last_stage()
	if portal:
		add_objective(Data.text("Game_HUD/OBJECTIVE_ENTER_PORTAL", "Enter the Portal"))
	else:
		add_objective(Data.text("Game_HUD/OBJECTIVE_SURVIVE", "Survive..."), false)


func _on_swarm() -> void:
	show_alert(Data.text("Game_HUD/ALERT_SWARM", "Swarm Incoming!"), COL_SWARM)


func _on_final_swarm() -> void:
	show_alert(Data.text("Game_HUD/ALERT_FINAL_SWARM", "Final Swarm Incoming!"), COL_FINAL)


## AlertUi: schaal 0 -> 1 (dt x 8), alfa pulseert 2 Hz, na 2,5 s 1,0 s uitfaden (samen 3,5 s). [B]
func show_alert(text: String, color: Color = COL_SWARM, _seconds: float = 3.5) -> void:
	_alert.text = text
	_alert.add_theme_color_override("font_color", color)
	_alert.visible = true
	_alert.scale = Vector2.ZERO
	_alert_t = 0.0


func _update_alert(dt: float) -> void:
	if _alert_t < 0.0:
		return
	_alert_t += dt
	var s := lerpf(_alert.scale.x, 1.0, minf(1.0, dt * 8.0))
	_alert.scale = Vector2(s, s)
	var pulse := clampf((1.0 - absf(fposmod(_alert_t * 4.0, 2.0) - 1.0)) + 0.25, 0.0, 1.0)
	var fade := 1.0 - clampf((_alert_t - 2.5) / 1.0, 0.0, 1.0)
	_alert.modulate.a = pulse * fade
	if _alert_t >= 3.5:
		_alert_t = -1.0
		_alert.visible = false


func _pulse_level() -> void:
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_level_label.pivot_offset = _level_label.size
	tw.tween_property(_level_label, "scale", Vector2(1.3, 1.3), 0.12)
	tw.tween_property(_level_label, "scale", Vector2.ONE, 0.2)


func _free_if_valid(n: Variant) -> void:
	if is_instance_valid(n):
		(n as Node).queue_free()
