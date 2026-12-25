extends RefCounted
## SpecialAttackController: kiest en timet de speciale aanvallen van één vijand (doc 7 §1.2, alles [B]).
## Bron: SA/SpecialAttackController.c (ctor, Tick, UseSpecialAttack, FinishAttack).
##  - eerste controle op nu + 3 + 1·U + 5·U'; daarna elke 1,0 s (updateRate), alleen in state Default
##  - aanvallen op priority (laag eerst), gelijke prioriteit in een nieuwe willekeurige volgorde
##  - de eerste die klaar is (nu ≥ klaarOm) en binnen triggerDistance ligt, start
##  - bezet tot nu + attackChargeTime + endLag; de eerste tik daarna: volgende controle = nu + nextSpecialAttackCooldown
##  - cooldown vanaf het begin: attackCooldown, of Random(attackCooldown, attackCooldownMax)
##  - isEnabled telt niet (alleen in de editor), dus ook Ent2 RootAttackLines3 is actief (doc 7 §1.2 stap 6)

const UPDATE_RATE := 1.0

## Aanvalsklasse per prefab (D/_components/<Klasse>/<prefab>.json); de scripts staan in attacks/.
const CLASS_SCRIPTS := {
	"EnemySpecialAttackPrefabSingle": "res://scripts/enemies/attacks/attack_single.gd",
	"EnemySpecialAttackFollowing": "res://scripts/enemies/attacks/attack_following.gd",
	"EnemySpecialAttackPrefabMulti": "res://scripts/enemies/attacks/attack_multi.gd",
	"EnemyGroundSlam": "res://scripts/enemies/attacks/attack_ground_slam.gd",
	"EnemyProjectileMud": "res://scripts/enemies/attacks/attack_mud.gd",
}
## Klassen die (nog) niet gebouwd zijn: niet op de Bos-kaart (doc 7 §3)
const LATER_CLASSES := ["EnemySpecialAttackManyRandom", "EnemySpecialAttackHitscanMultiple",
	"EnemySpecialAttackCactusProjectile", "EnemySpecialAttackSpinningLasers", "EnemySpecialAttackTargetLaser",
	"GhostKingAttackDarkness"]

static var _class_cache := {}      # prefab-ref → [klasse, instellingen]
static var _warned := {}

var m: Node = null
var slot := -1
var enemy_id := -1
var attacks: Array = []            # EnemySpecialAttack-regels
var ready_at: PackedFloat64Array
var next_check := 0.0
var is_attacking := false
var attack_over_at := 0.0
var current := -1


func _init(p_m: Node, p_slot: int, p_id: int, p_attacks: Array) -> void:
	m = p_m
	slot = p_slot
	enemy_id = p_id
	attacks = p_attacks
	var now := MyTime.time
	# ctor: nextCheckTime = nu + 3 + updateRate × U + 5 × U'
	next_check = now + 3.0 + UPDATE_RATE * m.enemy_rng.randf() + 5.0 * m.enemy_rng.randf()   # eigen toeval (EnemyManager)
	ready_at.resize(attacks.size())
	for i in attacks.size():
		ready_at[i] = now + float(attacks[i].get("initialCooldown", 0.0))


## Tick (elke vaste stap, vanuit Enemy.MyFixedUpdate zolang allowSpecialAttacks)
func tick() -> void:
	var now := MyTime.time
	if is_attacking:
		if now > attack_over_at:
			_finish_attack()
		return
	if m.is_teleporting_slot(slot):
		return
	if now < next_check:
		return
	if m.state_of_slot(slot) != 0:
		return
	next_check = now + UPDATE_RATE
	# OrderBy(priority).ThenBy(random.Next())
	var order: Array = []
	for i in attacks.size():
		order.append([int(attacks[i].get("priority", 0)), m.enemy_rng.randi(), i])
	order.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var dist: float = m.dist_of_slot(slot)
	for o in order:
		var i: int = o[2]
		var a: Dictionary = attacks[i]
		if now >= ready_at[i] and dist < float(a.get("triggerDistance", 5.0)):
			_use(i)
			break


func _use(i: int) -> void:
	var a: Dictionary = attacks[i]
	var now := MyTime.time
	is_attacking = true
	current = i
	attack_over_at = now + float(a.get("attackChargeTime", 1.0)) + float(a.get("endLag", 1.0))
	var cd := float(a.get("attackCooldown", 5.0))
	var cd_max := float(a.get("attackCooldownMax", 0.0))
	ready_at[i] = now + (m.enemy_rng.randf_range(cd, cd_max) if cd < cd_max else cd)
	m.start_special_attack(slot)
	if Events.enemy_attack.has_connections():
		Events.enemy_attack.emit(enemy_id, "use", "%s %s t=%.3f dist=%.1f" % [m.type_of_slot(slot).name,
				str(a.get("attackName", "")), now, m.dist_of_slot(slot)])
	spawn_attack(m, a, slot, enemy_id)


## FinishAttack (in Tick ingebouwd): state terug naar Default, volgende controle = MyTime.time + nextSpecialAttackCooldown,
## dus vanaf het moment van afronden (de eerste tik met nu > bezetTot), niet vanaf bezetTot [B] Tick; MbMeter 'aanvallen' [M].
func _finish_attack() -> void:
	if Events.enemy_attack.has_connections():
		Events.enemy_attack.emit(enemy_id, "end", "t=%.3f" % MyTime.time)
	is_attacking = false
	m.end_special_attack(slot)
	if current >= 0:
		next_check = MyTime.time + float(attacks[current].get("nextSpecialAttackCooldown", 3.0))
	current = -1


## Maakt het aanvalsobject (de prefab met zijn aanvalsklasse) en start het.
static func spawn_attack(mgr: Node, a: Dictionary, p_slot: int, p_id: int) -> Node:
	var info := prefab_info(str(a.get("attackPrefab", "")))
	var cls: String = info[0]
	var settings: Dictionary = info[1]
	var path: String = CLASS_SCRIPTS.get(cls, "")
	if path == "":
		var key := str(a.get("attackName", cls))
		if not _warned.has(key):
			_warned[key] = true
			push_warning("Enemies: aanvalsklasse %s (%s) volgt in een latere fase" % [cls, key])
		return null
	var n := Node3D.new()
	n.set_script(load(path))
	n.name = "Attack_" + str(a.get("attackName", ""))
	mgr.attack_root().add_child(n)
	n.setup(mgr, a, settings, p_slot, p_id)
	return n


## Klasse en instellingen van een aanval-prefab: metadata/mb van de omgezette .tscn noemt de MonoBehaviour,
## D/_components/<Klasse>/<prefab>.json heeft de velden.
static func prefab_info(ref: String) -> Array:
	if _class_cache.has(ref):
		return _class_cache[ref]
	var cls := ""
	var settings := {}
	var p := Data.asset(ref)
	if p != "" and ResourceLoader.exists(p):
		var ps := load(p) as PackedScene
		if ps:
			var st := ps.get_state()
			for pi in st.get_node_property_count(0):
				if st.get_node_property_name(0, pi) == "metadata/mb":
					var mb: Dictionary = st.get_node_property_value(0, pi)
					for k in mb:
						var short := str(k).get_slice(".", str(k).get_slice_count(".") - 1)
						if short.begins_with("EnemySpecialAttack") or short in ["EnemyGroundSlam", "EnemyProjectileMud", "GhostKingAttackDarkness"]:
							cls = short
							settings = Behaviours.settings_for(str(mb[k]))
	if cls == "":
		# terugval op naam: D/_components/<Klasse>/<prefab>.json
		var pname := Data.ref_name(ref)
		for c in CLASS_SCRIPTS.keys() + LATER_CLASSES:
			var d := Data.component(c, pname)
			if not d.is_empty():
				cls = c
				settings = d
				break
	_class_cache[ref] = [cls, settings]
	return _class_cache[ref]
