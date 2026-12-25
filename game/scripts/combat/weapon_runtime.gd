class_name WeaponRuntime
extends Node3D
## De node van één wapen in de stage (hangt onder Run.stage.player.weapons_root).
## WeaponInventory.Tick [B]: vuur als gebruiktOp + wachttijd < MyTime.time, dan gebruiktOp = MyTime.time
## (de overschot gaat verloren). Aura-wapens (isAura) krijgen geen WeaponAttack; hun eigen node (auras.gd) doet het werk.

var weapon: WeaponBase = null
var projectile_script: GDScript = null
var projectile_class := ""
var attack_settings: Dictionary = {}     # data/_components/WeaponAttack/<attack>.json
var projectile_settings: Dictionary = {} # data/_components/<Projectile-klasse>/<prefab>.json
var projectile_prefab := ""              # GameObject-verwijzing van het projectiel (voor de mesh)

# B3 (24-10, Switch-test 5): wat per tik of per schot hetzelfde blijft, één keer uitrekenen (zelfde getallen).
var _cd := -1.0                          # MyTime.f32(WeaponUtility.cooldown(weapon)); < 0 = opnieuw (Events.stats_changed)
var _cd_stats: Dictionary = {}           # kopie van weapon.stats toen (WeaponBase.update_stats verandert ze alleen daar)
var _cls: Variant = null                 # de projectiel-klasse uit projectile_script (get_script_constant_map bouwde elk schot
var _cls_script: GDScript = null         # een Dictionary van alle constanten en binnenklassen)
var _cls_name := ""
var _so_ok := false
var _so := Vector3.ZERO                  # UnityConv.vec(weapon.data.spawnOffset)


func setup(w: WeaponBase, p_script: GDScript, p_class: String, p_class_json: String) -> void:
	weapon = w
	projectile_script = p_script
	projectile_class = p_class
	var aname := Data.ref_name(String(w.data.get("attack", "")))
	attack_settings = Data.component("WeaponAttack", aname)
	projectile_prefab = String(attack_settings.get("prefabProjectile", ""))
	projectile_settings = Data.component(p_class_json, Data.ref_name(projectile_prefab)) if projectile_prefab != "" else {}
	# effecten van dit wapen nu al omzetten (JSON, materialen), niet bij het eerste schot
	var keys: Array = [projectile_prefab, String(w.data.get("attack", ""))]
	for k in ["prefabHit", "prefabMuzzle"]:
		if attack_settings.get(k) != null:
			keys.append(String(attack_settings[k]))
	for k in ["explosionEffect", "diceFx", "diceFx6"]:
		if projectile_settings.get(k) != null:
			keys.append(String(projectile_settings[k]))
	UnityFx.warm(keys)
	_cd = -1.0
	_so_ok = false
	if not Events.stats_changed.is_connected(_on_stats_changed):
		Events.stats_changed.connect(_on_stats_changed)


## PlayerStats zendt dit bij elke wijziging (_mark, reset): de wachttijd opnieuw uitrekenen.
func _on_stats_changed() -> void:
	_cd = -1.0


## De klasse van het projectiel (WeaponAttack.spawn_projectile), onthouden zolang script en naam gelijk blijven.
func projectile_cls() -> Variant:
	if _cls_script != projectile_script or _cls_name != projectile_class:
		_cls_script = projectile_script
		_cls_name = projectile_class
		_cls = projectile_script.get_script_constant_map().get(projectile_class) if projectile_script != null else null
	return _cls


## WeaponData.spawnOffset in Godot-assen (vast per wapen).
func spawn_offset() -> Vector3:
	if not _so_ok:
		_so = UnityConv.vec(weapon.data.get("spawnOffset", {}))
		_so_ok = true
	return _so


## B3: de wachttijd hangt af van PlayerStats (Projectiles, AttackSpeed) en de wapen-stats; hij wordt opnieuw uitgerekend na
## Events.stats_changed of als weapon.stats anders is dan toen (upgrade, dobbelsteen: WeaponBase.update_stats). Zelfde getal.
func tick() -> void:
	if weapon == null or not weapon.enabled:
		return
	if _cd < 0.0 or weapon.stats != _cd_stats:
		_cd = MyTime.f32(WeaponUtility.cooldown(weapon))
		_cd_stats = weapon.stats.duplicate()
	if MyTime.f32(weapon.last_used + _cd) < MyTime.time:
		attack()
		weapon.last_used = MyTime.time


## WeaponUtility.WeaponAttack [B]: aanval op speler + spawnOffset (wereldruimte), dan SetAttack.
func attack() -> void:
	if weapon.data.get("isAura", false):
		return
	var a := WeaponAttack.new()
	a.name = "Attack_" + weapon.id
	var root := CombatFx.root()
	if root == null:
		return
	root.add_child(a)
	a.global_position = Combat.player_center() + spawn_offset()
	a.start(self)
