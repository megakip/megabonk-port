extends RefCounted
## InteractablesStatus (C/_global/InteractablesStatus.c) [B]: per soort interactable hoeveel er op de kaart staan
## (numTotal) en hoeveel er gebruikt zijn (numUsed). Telt altijd; Settings debug_shrines toont het alleen
## (scripts/ui/shrine_information_ui.gd). Statisch zoals het origineel. Geen class_name: de haken laden dit script met
## preload (InteractableBase.INTERACTABLES_STATUS), zo hangt niets van de klassen-cache af.
## - Leeg bij MapGenerationController.A_PreGeneration. De namaak heeft daar geen signaal voor: elke stage bouwt een
##   nieuwe kaart, dus de eerste aanroep uit een andere stage (Run.stage) maakt de lijst leeg [A].
## - total + 1: BaseInteractable.Start (A_DebugSpawn) als ShowInDebug() waar is -> on_spawn(gedrag), vanuit
##   InteractableBase.setup en shrine_challenge.setup. Daarna A_InteractableSpawned (hub.spawned).
## - total - 1: A_DebugDisable, alleen kisten en potten (hun OnDisable) die weggaan zonder gebruikt te zijn (kist niet
##   `opening`, pot niet `broken`) -> tree_exiting van het gedrag [B].
## - used + 1, daarna A_InteractableUsed (hub.used) -> on_used(gedrag):
##   DetectInteractables.A_Interacted met succes (Interact() gaf true; de Microwave telt daar niet),
##   ChargeShrine.A_Charged, InteractableShadyGuy.A_ShadyGuyDone en InteractableMicrowave.A_Exploded [B].
## - GameManager.A_DungeonEnded: "Crypt Chests" en "Crypt Pots" weg (dungeon_ended; de namaak heeft nog geen crypt).

## GetDebugName per klasse: de statische debugName (cctor van elke klasse) [B]. Portalen, bazen-spawners, Unlock en
## Gift hebben ShowInDebug() onwaar (BaseInteractable) en tellen niet.
const NAMES := {
	"InteractableShrineCursed": "Boss Curses",
	"InteractableShrineChallenge": "Challenges",
	"InteractableShrineGreed": "Greed Shrines",
	"InteractableShrineMagnet": "Magnet Shrines",
	"InteractableShrineMoai": "Moais",
	"InteractableShrineBalance": "Bald Heads",
	"InteractableGravestone": "Gravestones",
	"ChargeShrine": "Charge Shrines",
	"InteractableMicrowave": "Microwaves",
	"InteractableShadyGuy": "Shady Guy",
	"InteractableChest": "Chests",
	"InteractablePot": "Pots",
}
const CHEST_CRYPT := "Crypt Chests"          # InteractableChest.debugNameCrypt [B]
const POT_CRYPT := "Crypt Pots"              # InteractablePot.debugNameCrypt [B]
const POT_GRAVEYARD := "Pumpkin"             # InteractablePot.debugGraveyardName (MapData.eMap 8 = Graveyard) [B]
const CRYPT_NAMES := [CHEST_CRYPT, POT_CRYPT]
## Alleen deze klassen melden A_DebugDisable (OnDisable) [B].
const DISABLE_CLASSES := ["InteractableChest", "InteractablePot"]
const USED_META := &"mb_status_used"


## InteractableStatusContainer [B].
class Status:
	extends RefCounted
	var debug_name := ""
	var total := 0
	var used := 0

	func _init(n: String) -> void:
		debug_name = n

	func is_done() -> bool:
		return total <= used


## Signalen van de statische klasse (GDScript kent geen statische signalen).
class Hub:
	extends RefCounted
	signal spawned(debug_name: String)       # A_InteractableSpawned
	signal used(debug_name: String)          # A_InteractableUsed


static var by_name := {}                     # interactablesByName: debugName -> Status
static var hub := Hub.new()
static var _stage_id := -1


## PreMapGeneration: de lijst leeg [B]. Ook voor tests.
static func clear() -> void:
	by_name.clear()


## Een nieuwe stage = een nieuwe kaart: dan eerst leeg (PreMapGeneration) [A].
static func _sync() -> void:
	var id := Run.stage.get_instance_id() if is_instance_valid(Run.stage) else 0
	if id != _stage_id:
		_stage_id = id
		clear()


## GetDebugName als ShowInDebug() waar is, anders "". Het gedrag heet "mb_<klasse>" (Behaviours.attach).
static func debug_name(b: Node) -> String:
	if b == null:
		return ""
	var cls := String(b.name).trim_prefix("mb_")
	var sv: Variant = b.get("settings")
	var s: Dictionary = sv if sv is Dictionary else {}
	match cls:
		"InteractableChest":
			# ShowInDebug = isShownInDebug (een paar ChestFreeCrypt-prefabs: onwaar); crypt -> debugNameCrypt [B]
			if not bool(s.get("isShownInDebug", true)):
				return ""
			return CHEST_CRYPT if bool(s.get("isInCrypt", false)) else String(NAMES[cls])
		"InteractablePot":
			# ShowInDebug = !isSilver; GetDebugName: crypt, dan Graveyard "Pumpkin", anders "Pots" [B]
			if bool(s.get("isSilver", false)):
				return ""
			if bool(s.get("isInCrypt", false)):
				return POT_CRYPT
			return POT_GRAVEYARD if Progress.e_map_of(Run.map_name) == "Graveyard" else String(NAMES[cls])
	return String(NAMES.get(cls, ""))


## OnInteractableSpawn (BaseInteractable.Start, A_DebugSpawn): total + 1, dan A_InteractableSpawned [B].
static func on_spawn(b: Node) -> void:
	var n := debug_name(b)
	if n == "":
		return
	_sync()
	var c: Status = by_name.get(n)
	if c == null:
		c = Status.new(n)
		by_name[n] = c
	c.total += 1
	if String(b.name).trim_prefix("mb_") in DISABLE_CLASSES:
		b.tree_exiting.connect(func() -> void: _on_disable(b, n), CONNECT_ONE_SHOT)
	hub.spawned.emit(n)


## OnInteractableDisable (OnDisable van kist of pot): weg zonder gebruikt te zijn -> total - 1 [B]. Alleen in de
## huidige stage (bij het afbreken van een oude stage na het begin van de nieuwe telt het niet).
static func _on_disable(b: Node, n: String) -> void:
	if b.has_meta(USED_META) or not is_instance_valid(Run.stage) or not Run.stage.is_ancestor_of(b):
		return
	var c: Status = by_name.get(n)
	if c != null:
		c.total -= 1


## OnInteractableUse (succes) / OnChargeShrineCharged / OnShadyGuyUsed / OnMicrowaveExplode: used + 1 als de soort in
## de lijst staat, dan A_InteractableUsed [B].
static func on_used(b: Node) -> void:
	var n := debug_name(b)
	if n == "":
		return
	b.set_meta(USED_META, true)
	_sync()
	var c: Status = by_name.get(n)
	if c == null:
		return
	c.used += 1
	hub.used.emit(n)


## OnDungeonEnded: de crypt-soorten weg [B].
static func dungeon_ended() -> void:
	for n in CRYPT_NAMES:
		by_name.erase(n)


## GameManager.isCrypt. De namaak heeft nog geen crypt [O].
static func in_crypt() -> bool:
	return Run.get("in_crypt") == true


static func status(n: String) -> Status:
	_sync()
	return by_name.get(n)


## De namen op volgorde (ShrineInformationUi.Init: string.CompareOrdinal) [B].
static func sorted_names() -> Array:
	_sync()
	var keys := by_name.keys()
	keys.sort()
	return keys
