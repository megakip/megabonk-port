class_name EncounterWindows
extends Node
## De wachtrij van keuzeschermen (EncounterWindows.c, doc 3 §4.1, doc 4 §5.2).
## Eén scherm tegelijk; openen = MyTime.pause() + Events.encounter_opened(kind, payload).
## De UI roept choose(i), skip(), banish(i) en refresh() aan. Na afloop het volgende scherm of
## MyTime.unpause() + Events.encounter_closed(kind). In Run.autotest kiest de rij zelf de eerste keuze (na 0,1 s).
##
## Een scherm heeft een handler (Object) met deze functies (alle optioneel):
##   build_payload() -> Dictionary        payload bij het openen (bv. level-up-aanbod)
##   on_choose(index: int) -> bool         true = scherm dicht
##   on_skip() -> bool                     true = scherm dicht
##   on_banish(index: int) -> bool         true = scherm dicht
##   on_refresh() -> Dictionary            nieuw payload (leeg = niets veranderd)
##   on_closed()                           na het sluiten
## Na refresh() of een banish die het scherm openhoudt komt Events.encounter_opened opnieuw met het nieuwe payload.

const AUTOTEST_DELAY := 0.1

var _queue: Array = []          # [{kind, payload, handler}]
var current: Dictionary = {}    # het open scherm, of {}
var _auto_timer := -1.0
var _next_map_queue: Array = []  # nextMapQueue: beloningen die binnenkomen terwijl de speler teleporteert


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Events.game_over.connect(func(_v): clear())
	Events.stage_timers_started.connect(_on_portal_closed)


func is_open() -> bool:
	return not current.is_empty()


## HasEncounter: er is een scherm open of er staat er een in de rij.
func has_encounter() -> bool:
	return is_open() or not _queue.is_empty()


func current_kind() -> String:
	return current.get("kind", "")


func current_payload() -> Dictionary:
	return current.get("payload", {})


## AddEncounter: in de rij; is er niets open, dan meteen openen (PopReward).
func add(kind: String, payload: Dictionary = {}, handler: Object = null) -> void:
	var p: Node = Run.stage.player if Run.stage and is_instance_valid(Run.stage) else null
	if p and bool(p.get("is_teleporting")):
		_next_map_queue.append({"kind": kind, "payload": payload, "handler": handler})     # [B] AddEncounter
		return
	_queue.append({"kind": kind, "payload": payload, "handler": handler})
	if not is_open():
		_pop()


## OnPortalClosed (niet op stage 1): de opgespaarde beloningen alsnog in de rij [B] doc 4 §5.2.
## [A] Events.stage_timers_started valt samen met het sluiten van het aankomst-portaal (~4 s).
func _on_portal_closed() -> void:
	if Run.stage_index <= 0 or _next_map_queue.is_empty():
		return
	var q := _next_map_queue
	_next_map_queue = []
	for e in q:
		add(e["kind"], e["payload"], e["handler"])


## OnGameOver: rij wissen (het spel blijft in de pauze van het sterfscherm).
func clear() -> void:
	_queue.clear()
	_next_map_queue.clear()
	_auto_timer = -1.0
	if is_open():
		var k := current_kind()
		current = {}
		Events.encounter_closed.emit(k)


func choose(index: int) -> void:
	if not is_open():
		return
	var h: Object = current.get("handler")
	var close := true
	if h and h.has_method("on_choose"):
		close = h.on_choose(index)
	if close:
		_finish()
	else:
		_reemit()


func skip() -> void:
	if not is_open():
		return
	var h: Object = current.get("handler")
	var close := true
	if h and h.has_method("on_skip"):
		close = h.on_skip()
	if close:
		_finish()


func banish(index: int) -> void:
	if not is_open():
		return
	var h: Object = current.get("handler")
	if h == null or not h.has_method("on_banish"):
		return
	if h.on_banish(index):
		_finish()
	else:
		_reemit()


func refresh() -> void:
	if not is_open():
		return
	var h: Object = current.get("handler")
	if h == null or not h.has_method("on_refresh"):
		return
	var p: Dictionary = h.on_refresh()
	if p.is_empty():
		return
	current["payload"] = p
	_reemit()


func _pop() -> void:
	# PopReward: alleen als de speler leeft [B] EncounterWindows.PopReward
	var p: Node = Run.stage.player if Run.stage and is_instance_valid(Run.stage) else null
	if p and "health" in p and p.health and p.health.has_method("is_dead") and p.health.is_dead():
		_queue.clear()
		return
	while not _queue.is_empty():
		var e: Dictionary = _queue.pop_front()
		var h: Object = e.get("handler")
		if h and h.has_method("build_payload"):
			e["payload"] = h.build_payload()
		if e["payload"].is_empty() and h != null and h.has_method("build_payload"):
			# 0 kandidaten: het scherm sluit meteen (doc 3 §4.2) [B]
			if h.has_method("on_closed"):
				h.on_closed()
			continue
		current = e
		MyTime.pause()
		Events.encounter_opened.emit(e["kind"], e["payload"])
		_arm_autotest()
		return
	MyTime.unpause()


func _reemit() -> void:
	Events.encounter_opened.emit(current_kind(), current_payload())
	_arm_autotest()


func _finish() -> void:
	var e := current
	current = {}
	var h: Object = e.get("handler")
	if h and h.has_method("on_closed"):
		h.on_closed()
	if str(e.get("kind", "")) == "Levelup":
		_levelup_closed()
	Events.encounter_closed.emit(e.get("kind", ""))
	if _queue.is_empty():
		MyTime.unpause()      # RewardFinished: rij leeg -> Unpause
	else:
		_pop()                # anders blijft het gepauzeerd


## PlayerStatusEffects.OnLevelupScreenDone (LevelupScreen.A_LevelUpClose): 0,25 s Invulnerability [B] [M] doc 11 §9.
func _levelup_closed() -> void:
	var p: Node = Run.stage.player if Run.stage and is_instance_valid(Run.stage) else null
	var h: Node = p.get("health") if p else null
	if h and h.has_method("add_status"):
		h.add_status("Invulnerability", 0.25)


func _arm_autotest() -> void:
	if Run.autotest:
		_auto_timer = AUTOTEST_DELAY


func _process(delta: float) -> void:
	if _auto_timer < 0.0:
		return
	_auto_timer -= delta
	if _auto_timer < 0.0 and is_open():
		choose(0)
