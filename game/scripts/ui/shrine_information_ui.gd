extends Control
## ShrineInformationUi (GameUI/Debug; paneel GameUI/Debug/EnemyInformation/Shrines): rechtsonder per soort interactable
## de naam en "gebruikt / totaal", alleen met Settings debug_shrines = 1 (Debug Shrines). Regels uit
## C/_global/ShrineInformationUi.c en ShrineInformationPrefab.c [B]; het tellen doet
## scripts/progression/interactables_status.gd. Toevoegen: add_child(load(<dit script>).new()) onder een vol-scherm
## Control van 1920 x 1080 (de HUD).
## - Init (rijen opnieuw): 5 natuurkundestappen na de laatste A_InteractableSpawned (ticksUntilInit = 5, FixedUpdate),
##   één rij per soort, op volgorde van string.CompareOrdinal. Refresh (waarden): bij elke A_InteractableUsed (alle rijen)
##   en bij tonen. CheckVisible: bij de start, na de kaart en bij setting_changed("debug_shrines").
## - Rijen "Crypt Chests" en "Crypt Pots" alleen in een crypt, de andere alleen erbuiten (ShrineInformationPrefab.CanShow).
## - Het paneel staat uit in de UI-dumps: plek en maten komen uit de prefab-gegevens (level2 GameUI, data/_components) [B]:
##   EnemyInformation (heel scherm) VerticalLayoutGroup padding L15 R15 T15 B135, LowerRight, omgekeerd: het paneel is
##   275 breed, rechterkant op x 1905, onderkant 135 boven de rand. Shrines: RawImage zwart a 0,502, padding 8, spacing 3,
##   ContentSizeFitter: hoogte 16 + 22 n + 3 (n - 1) (n = zichtbare rijen). ShrineEntry 259 x 22, eigen RawImage zwart
##   a 0,502, HorizontalLayoutGroup padding L8 R8: T_Name minWidth 160, T_Values (preferredWidth 1e9) de rest, 83.
## - Tekst (TextMeshProUGUI T_Name, T_Values): NotoSans-Bold SDF 24, wit, links/midden (513), characterSpacing -2,
##   materiaal NotoSans-Bold_Underlay [B]. De waarden van dat materiaal staan niet in de export: underlay zwart, offset
##   (+1, -1), dilate 0 [O] (zuster-materiaal "Pixter Granular Bold SDF_Underlay" heeft dilate 1).
## - De namaak bouwt de UI pas na de kaart: wat er dan al staat, start de 5 stappen in _ready [A].
## - Niet nagebouwd: EnemyScaling (debug_enemy_scaling) onder het paneel in dezelfde VerticalLayoutGroup.

const IStatus := preload("res://scripts/progression/interactables_status.gd")
const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")
const MARGIN_RIGHT := 15.0           # EnemyInformation padding R [B]
const MARGIN_BOTTOM := 135.0         # EnemyInformation padding B [B]
const PANEL_W := 275.0               # Shrines RectTransform-breedte [B]
const PAD := 8.0                     # Shrines VerticalLayoutGroup padding [B]
const SPACING := 3.0                 # Shrines spacing [B]
const ROW_W := PANEL_W - 2.0 * PAD   # 259: childControlWidth + childForceExpandWidth [B]
const ROW_H := 22.0                  # ShrineEntry-hoogte (childControlHeight uit) [B]
const ROW_PAD := 8.0                 # ShrineEntry HorizontalLayoutGroup padding L/R [B]
const NAME_W := 160.0                # T_Name LayoutElement minWidth [B]
const BG := [0.0, 0.0, 0.0, 128.0 / 255.0]    # RawImage Shrines en ShrineEntry: zwart a 0,502 [B]
const INIT_TICKS := 5                # ticksUntilInit [B]
const FONT_SIZE := 24.0
## TMP-tekst zoals een dump-node (NotoSans-Bold SDF: fpt, fscale, fline, fasc, fdesc, fpad, _GradientScale uit de
## dump van "NotoSans-Bold SDF Material"); underlay van NotoSans-Bold_Underlay [O].
const TEXT := {"t": "", "font": "NotoSans-Bold SDF", "mat": "NotoSans-Bold_Underlay", "size": FONT_SIZE,
	"auto": false, "min": 18, "max": 72, "color": [1, 1, 1, 1], "align": 513, "style": 0, "wrap": 1, "overflow": 0,
	"spacing": -2, "line": 0, "fpt": 131, "fscale": 0.75, "fline": 178.422, "fasc": 140.039, "fdesc": -38.383,
	"fpad": 12, "_OutlineWidth": 0, "_FaceDilate": 0, "_UnderlayOffsetX": 1, "_UnderlayOffsetY": -1,
	"_UnderlayDilate": 0, "_UnderlaySoftness": 0, "_GradientScale": 13, "_OutlineColor": [0, 0, 0, 1],
	"_UnderlayColor": [0, 0, 0, 1], "_FaceColor": [1, 1, 1, 1], "keywords": "UNDERLAY_ON"}

var panel: Control                   # Shrines (parent)
var _rows: Array = []                # entries: {"name", "status", "root", "name_label", "values_label"}
var _ticks := -1                     # ticksUntilInit


func _ready() -> void:
	name = "ShrineInformationUi"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	process_mode = Node.PROCESS_MODE_PAUSABLE      # FixedUpdate loopt niet tijdens een pauze (timeScale 0)
	_build()
	IStatus.hub.spawned.connect(_on_spawned)
	IStatus.hub.used.connect(_on_used)
	if Settings:
		Settings.setting_changed.connect(_on_setting_changed)
	if not IStatus.sorted_names().is_empty():
		_ticks = INIT_TICKS
	_check_visible()


func _build() -> void:
	var made := UNITY_UI.build_template([{"path": "", "x": 0, "y": 0, "w": PANEL_W, "h": 2.0 * PAD,
		"raw": {"color": BG, "tex": ""}}], self)
	panel = made[""]
	panel.name = "Shrines"
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		panel.set_anchor(side, 1.0)
	panel.offset_right = -MARGIN_RIGHT
	panel.offset_left = -MARGIN_RIGHT - PANEL_W
	_set_rows_shown(0)
	panel.visible = false


func _on_spawned(_debug_name: String) -> void:
	_ticks = INIT_TICKS


func _physics_process(_delta: float) -> void:
	if _ticks > 0:
		_ticks -= 1
	if _ticks != 0:
		return
	_ticks = -1
	_init_rows()


## Init: de oude rijen weg, dan een ShrineEntry per soort (Set: naam en container), Refresh [B].
func _init_rows() -> void:
	for r in _rows:
		var old: Control = r.root
		panel.remove_child(old)
		old.queue_free()
	_rows.clear()
	for n in IStatus.sorted_names():
		var made := UNITY_UI.build_template(_row_nodes(String(n)), panel)
		var root: Control = made[""]
		root.name = "ShrineEntry"
		_rows.append({"name": String(n), "status": IStatus.status(String(n)), "root": root,
			"name_label": UNITY_UI.label_in(made.get("T_Name")), "values_label": UNITY_UI.label_in(made.get("T_Values"))})
	_refresh()


## ShrineEntry als sjabloon (UNITY_UI.build_template): achtergrond en de twee teksten.
func _row_nodes(n: String) -> Array:
	var tn: Dictionary = TEXT.duplicate()
	tn["t"] = n
	var tv: Dictionary = TEXT.duplicate()
	tv["t"] = "0 / 0"
	return [
		{"path": "", "x": 0, "y": 0, "w": ROW_W, "h": ROW_H, "raw": {"color": BG, "tex": ""}},
		{"path": "T_Name", "x": ROW_PAD, "y": 0, "w": NAME_W, "h": ROW_H, "text": tn},
		{"path": "T_Values", "x": ROW_PAD + NAME_W, "y": 0, "w": ROW_W - 2.0 * ROW_PAD - NAME_W, "h": ROW_H, "text": tv},
	]


func _on_used(_debug_name: String) -> void:
	_refresh()


## Refresh: alleen als het paneel aan staat. Per rij CanShow (crypt of niet) en "{numUsed} / {numTotal}", daarna de
## maten opnieuw (UiUtility.RebuildUi) [B].
func _refresh() -> void:
	if panel == null or not panel.visible:
		return
	var crypt := IStatus.in_crypt()
	var shown := 0
	for r in _rows:
		var root: Control = r.root
		root.visible = (String(r.name) in IStatus.CRYPT_NAMES) == crypt
		if not root.visible:
			continue
		var c: IStatus.Status = r.status
		if c != null and r.values_label != null:
			UNITY_UI.set_text(r.values_label, "%d / %d" % [c.used, c.total], 0, FONT_SIZE)
		root.position = Vector2(PAD, PAD + shown * (ROW_H + SPACING))
		shown += 1
	_set_rows_shown(shown)


## ContentSizeFitter (verticaal Preferred): hoogte = padding + rijen + tussenruimte; de onderkant blijft staan [B].
func _set_rows_shown(n: int) -> void:
	var h := 2.0 * PAD + n * ROW_H + maxi(n - 1, 0) * SPACING
	panel.offset_bottom = -MARGIN_BOTTOM
	panel.offset_top = -MARGIN_BOTTOM - h


## CheckVisible: paneel aan als debug_shrines 1 is; staat het aan, dan Refresh [B].
func _check_visible() -> void:
	var v: Variant = Settings.get_value("debug_shrines") if Settings else null
	panel.visible = v != null and int(v) == 1
	if panel.visible:
		_refresh()


func _on_setting_changed(setting_name: String, _value: Variant, _old: Variant) -> void:
	if setting_name == "debug_shrines":
		_check_visible()


## Voor tests: per rij [naam, waardentekst, zichtbaar].
func rows() -> Array:
	var out: Array = []
	for r in _rows:
		var lab: Control = r.values_label
		out.append([r.name, String(lab.get("text")) if lab else "", (r.root as Control).visible])
	return out
