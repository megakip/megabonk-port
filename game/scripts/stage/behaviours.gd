class_name Behaviours
## Koppelt de scripts (MonoBehaviours) van een omgezette prefab aan Godot-gedrag.
## Elke prefab-node heeft metadata/mb = {"Klasse": "<bestand>#<pathID>"} (gemaakt door mb_godot_export.py).
## attach(root) loopt de boom af; voor elke klasse in REGISTRY waarvan het script bestaat, komt er een kind-node
## met dat script bij de node, en het script krijgt setup(target, settings):
##   target   = de prefab-node (Node3D) met die MonoBehaviour
##   settings = de instellingen van die MonoBehaviour (data/_components, JSON) of {}
## Zo kan de map prefabs neerzetten zonder het gedrag te kennen, en bouwt elk systeem zijn eigen gedrag.

const REGISTRY := {
	# voortgang: kisten, potten, shrines, munten, pickups (scripts/progression)
	"InteractableChest": "res://scripts/progression/interactables/interactable_chest.gd",
	"InteractablePot": "res://scripts/progression/interactables/interactable_pot.gd",
	"ChargeShrine": "res://scripts/progression/interactables/charge_shrine.gd",
	"InteractableShrineMagnet": "res://scripts/progression/interactables/shrine_magnet.gd",
	"InteractableShrineGreed": "res://scripts/progression/interactables/shrine_greed.gd",
	"InteractableShrineCursed": "res://scripts/progression/interactables/shrine_cursed.gd",
	"InteractableShrineMoai": "res://scripts/progression/interactables/shrine_moai.gd",
	"InteractableShadyGuy": "res://scripts/progression/interactables/shady_guy.gd",
	"InteractableMicrowave": "res://scripts/progression/interactables/microwave.gd",
	"InteractableUnlock": "res://scripts/progression/interactables/interactable_unlock.gd",
	"InteractableGift": "res://scripts/progression/interactables/interactable_gift.gd",
	"InteractableBananarang": "res://scripts/progression/interactables/interactable_bananarang.gd",   # quest-banaan (19-10)
	"JumpPad": "res://scripts/player/jump_pad.gd",
	"Rail": "res://scripts/player/rail.gd",
	"Ladder": "res://scripts/player/ladder.gd",
	# vijanden en bazen (scripts/enemies)
	"InteractableBossSpawner": "res://scripts/enemies/interactable_boss_spawner.gd",
	"InteractableBossSpawnerFinal": "res://scripts/enemies/interactable_boss_spawner_final.gd",
	"InteractableShrineChallenge": "res://scripts/enemies/shrine_challenge.gd",
	"InteractablePortal": "res://scripts/enemies/interactable_portal.gd",
	"InteractablePortalFinal": "res://scripts/enemies/interactable_portal_final.gd",
	"BossPylon": "res://scripts/enemies/boss_pylon.gd",
	# uiterlijk (scripts/map)
	"LookTowardsPlayer": "res://scripts/map/look_towards_player.gd",
	"FloatingObject2": "res://scripts/map/floating_object2.gd",     # draaien en deinen (quest-pickups; 19-10)
}
const BY_SOURCE := "res://data/_components/_by_source.json"

## Godot houdt geladen scènes niet vast; zonder deze cache leest elke instance() het .tscn opnieuw (~2 ms).
static var _scenes := {}


static func attach(root: Node) -> int:
	var n := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		if not node.has_meta("mb"):
			continue
		var mb: Dictionary = node.get_meta("mb")
		for cls in mb:
			var path: String = REGISTRY.get(cls, "")
			if path == "" or not ResourceLoader.exists(path):
				continue
			var b := Node.new()
			b.set_script(load(path))
			b.name = "mb_" + cls
			node.add_child(b)
			if b.has_method("setup"):
				b.setup(node, settings_for(mb[cls]))
			n += 1
	return n


## De JSON-instellingen van een MonoBehaviour op bron ("sharedassets2.assets#1234").
static func settings_for(source: String) -> Dictionary:
	var idx: Dictionary = Data.load_json(BY_SOURCE, {})
	var path: String = idx.get(source, "")
	return Data.load_json(path, {}) if path != "" else {}


## Een prefab (omgezet .tscn) voor een verwijzing "GameObject:Naam@bestand#pathID", of null.
static func instance(ref: String) -> Node3D:
	var path := Data.asset(ref)
	if path == "":
		return null
	var ps: PackedScene = _scenes.get(path)
	if ps == null:
		if not ResourceLoader.exists(path):
			return null
		ps = load(path) as PackedScene
		_scenes[path] = ps
	return ps.instantiate() as Node3D
