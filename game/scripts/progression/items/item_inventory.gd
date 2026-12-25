class_name ItemInventory
extends RefCounted
## De items van de speler (ItemInventory.c, doc 8 §1).
## - tick: volgorde itemTickPriority (klein -> groot), daarna EItem-naam (ordinaal, hoofdlettergevoelig) [B] SortItems.
## - on-hit: alleen op EItem-naam gesorteerd [B] SortOnHitItems.
## - pre-attack: volgorde van oppakken (HashSet) [A].
## - PostDamage: bij procCoefficient > 0 de hele on-hit-ronde 1 + (Overpowered Lamp) keer [B].

var items: Dictionary = {}          # EItem -> ItemBase
var sorted: Array = []              # voor tick
var on_hit_sorted: Array = []
var pre_attack_items: Array = []
var damage_dealt_items: Array = []
var pickups_per_run: Dictionary = {}   # EItem -> aantal keer opgepakt (maxAmountPerRun)
## Alleen de items die tick() of late_fixed_update() echt overschrijven (24-10, H2): zelfde volgorde als `sorted`. De lijsten
## worden bij elke wijziging van `sorted` vervangen door nieuwe (nooit aangepast), zodat een lus die bezig is zijn eigen
## momentopname houdt, zoals de duplicate() van tick() vroeger.
var tick_items: Array = []
var late_items: Array = []

const HOOK_TICK := 1
const HOOK_LATE := 2
static var _hooks_cache: Dictionary = {}   # Script -> bits: welke haken de klasse (of een basisklasse onder ItemBase) overschrijft


static func data_for(eitem: String) -> Dictionary:
	for d in Data.all("ItemData"):
		if d.get("eItem", "") == eitem:
			return d
	return {}


func get_amount(eitem: String) -> int:
	var it: ItemBase = items.get(eitem)
	return it.amount if it else 0


func has_item(eitem: String) -> bool:
	return get_amount(eitem) > 0


## AddItem [B] ItemInventory.AddItem / ItemBase.AddAmount.
func add_item(eitem: String) -> ItemBase:
	var it: ItemBase = items.get(eitem)
	var is_new := it == null
	if is_new:
		it = ItemRegistry.create(eitem, self)
		if it == null:
			return null
		it.init()
		items[eitem] = it
	it.amount += 1
	pickups_per_run[eitem] = int(pickups_per_run.get(eitem, 0)) + 1
	it.on_amount_changed()
	if is_new:
		sorted.append(it)
		sorted.sort_custom(_tick_order)
		_rebuild_hooks()
		if it.has_on_hit():
			on_hit_sorted.append(it)
			on_hit_sorted.sort_custom(func(a, b): return a.id < b.id)
		if it.has_pre_attack():
			pre_attack_items.append(it)
		if it.wants_damage_dealt():
			damage_dealt_items.append(it)
		var p: Node = Run.stage.player if Run.stage and is_instance_valid(Run.stage) else null
		if p:
			it.attach_player(p)
	Events.item_added.emit(eitem)
	return it


## RemoveItem [B]: amount − 1; bij 0 weg uit de lijsten en Cleanup.
func remove_item(eitem: String) -> void:
	var it: ItemBase = items.get(eitem)
	if it == null:
		return
	it.amount -= 1
	it.on_amount_changed()
	if it.amount <= 0:
		sorted.erase(it)
		_rebuild_hooks()
		on_hit_sorted.erase(it)
		pre_attack_items.erase(it)
		damage_dealt_items.erase(it)
		it.cleanup()
		it.clear_stats()
		items.erase(eitem)
	if Run.inventory:
		Run.inventory.on_item_removed(eitem)


static func _tick_order(a: ItemBase, b: ItemBase) -> bool:
	var pa := int(a.data.get("itemTickPriority", 0))
	var pb := int(b.data.get("itemTickPriority", 0))
	if pa != pb:
		return pa < pb
	return a.id < b.id


## Welke haken (HOOK_TICK, HOOK_LATE) overschrijft de klasse van dit item? Per klasse één keer. get_script_method_list van een
## klasse geeft haar eigen methoden én die van alle basisklassen (een overschreven methode staat er dus meer dan één keer in):
## de haak is overschreven als hij vaker in de lijst staat dan in de lijst van ItemBase zelf. Lukt het uitzoeken niet (geen
## script, de keten komt niet bij ItemBase uit), dan beide haken: dan gedraagt het item zich als vroeger.
static func hooks_of(it: ItemBase) -> int:
	var sc: Script = it.get_script()
	if sc == null:
		return HOOK_TICK | HOOK_LATE
	var cached: Variant = _hooks_cache.get(sc)
	if cached != null:
		return int(cached)
	var base: Script = sc
	for _n in 16:
		if base == null or base.get_global_name() == &"ItemBase":
			break
		base = base.get_base_script()
	var bits := HOOK_TICK | HOOK_LATE
	if base != null and base.get_global_name() == &"ItemBase":
		var mine := _hook_counts(sc)
		var root := _hook_counts(base)
		bits = 0
		if mine[0] > root[0]:
			bits |= HOOK_TICK
		if mine[1] > root[1]:
			bits |= HOOK_LATE
	_hooks_cache[sc] = bits
	return bits


## [aantal keer tick, aantal keer late_fixed_update] in de methodenlijst van dit script.
static func _hook_counts(sc: Script) -> Array:
	var t := 0
	var l := 0
	for m in sc.get_script_method_list():
		var nm: StringName = m["name"]
		if nm == &"tick":
			t += 1
		elif nm == &"late_fixed_update":
			l += 1
	return [t, l]


func _rebuild_hooks() -> void:
	var t: Array = []
	var l: Array = []
	for it in sorted:
		var b := hooks_of(it)
		if b & HOOK_TICK:
			t.append(it)
		if b & HOOK_LATE:
			l.append(it)
	tick_items = t
	late_items = l


func tick() -> void:
	if MyTime.paused:
		return
	for it in tick_items:
		it.tick()


func late_fixed_update() -> void:
	for it in late_items:
		it.late_fixed_update()


## PreAttack: items passen de StatComponents van DamageMultiplier aan (comp: base_flat/add/mult/has).
func pre_attack(dc: Dictionary, comp: Dictionary) -> void:
	for it in pre_attack_items:
		it.pre_attack(dc, comp)


func damage_dealt(dc: Dictionary, dealt: float) -> void:
	var tr: Node = Progress.track
	if not tr._pending.is_empty():             # bron en element van een dodelijke klap (TrackStats.OnEnemyDied); anders niets te doen
		tr.on_damage_dealt(dc)
	for it in damage_dealt_items:
		it.on_damage_dealt(dc, dealt)


## PostDamage [B]: niets bij procCoefficient <= 0; anders (1 + Overpowered Lamp) rondes over de on-hit-items.
func post_damage(dc: Dictionary) -> void:
	if float(dc.get("proc", 0.0)) <= 0.0 or on_hit_sorted.is_empty():
		return
	var rounds := 1 + get_amount("OverpoweredLamp")
	for r in rounds:
		for it in on_hit_sorted:
			var copy := dc.duplicate()
			copy["round"] = r
			it.proc_on_hit(copy)


## Einde van de run: items melden hun events af (de stat-bronnen wist PlayerStats.reset() bij een nieuwe run).
func cleanup() -> void:
	for it in sorted:
		it.cleanup()
	items.clear()
	sorted.clear()
	tick_items = []
	late_items = []
	on_hit_sorted.clear()
	pre_attack_items.clear()
