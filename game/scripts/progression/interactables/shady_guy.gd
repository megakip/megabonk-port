extends InteractableBase
## Shady Guy (InteractableShadyGuy.c, MoneyUtility.GetItemPriceShadyGuy, InventoryUtility.GetRandomItemsShadyGuy;
## doc 3 §5.4) [B]: zijn rang met Luck 0 (53/27/13/7 %); 3 items met rang max(GetItemRarity(Luck × 0,5); zijn rang);
## prijs = round(P × U(0,5; 1,5)) (U één keer per item), P = round(round(30 × 1,22^(0,65 n) × (stage + 1) × ChestPriceMultiplier) × f),
## f = 1/2/4/8. Eén aankoop, daarna verdwijnt hij na 1 s.
## Uiterlijk [B]: Animator met controller ShadyGuy (één toestand "Standing W_Briefcase Idle", loopTime uit: één keer
## afspelen en dan de eindhouding houden) en Start zet meshRenderer.sharedMaterial op matRare / matEpic / matLegendary
## (data/_components/InteractableShadyGuy). De prefab heeft alleen een stilstaand model (T-pose): hier het geanimeerde
## model uit ShadyGuy.fbx, zoals de kist in chest_opening_3d.gd. [M] megakips video (17-10): hij staat, geen T-pose.

const MODEL := "res://assets/mb/models/ShadyGuy/ShadyGuy.fbx"
const SFX := preload("res://scripts/audio/sfx.gd")
const POOF_FX := "res://assets/mb/fx/sharedassets1.assets/ShadyGuy.json|PoofCloudLines"
const CLIP_EULER := preload("res://scripts/core/clip_euler.gd")
const IDLE := "Standing W_Briefcase Idle"
const RANK_MATS := {
	"Rare": "res://assets/mb/materials/sharedassets1.assets/ShadyGuyRare @251.tres",
	"Epic": "res://assets/mb/materials/sharedassets1.assets/ShadyGuyEpic @249.tres",
	"Legendary": "res://assets/mb/materials/sharedassets1.assets/ShadyGuyLegendary @250.tres",
}

var rank := "Common"
var items: Array = []
var price_mult: Array = []
var _model: Node3D = null


func init() -> void:
	rank = Rarity.roll_shady()
	_find_items()
	_animate()


## Het geanimeerde model naast de prefab (onder de wortel, die LookTowardsPlayer draait); het stilstaande model uit.
func _animate() -> void:
	if target == null or not ResourceLoader.exists(MODEL):
		return
	var root := target.get_parent() as Node3D
	var mesh := target.get_node_or_null("mesh") as MeshInstance3D
	if root == null or mesh == null:
		return
	var mat: Material = mesh.get_surface_override_material(0)
	if RANK_MATS.has(rank) and ResourceLoader.exists(RANK_MATS[rank]):
		mat = load(RANK_MATS[rank])
	_model = (load(MODEL) as PackedScene).instantiate() as Node3D
	_model.name = "ShadyGuyModel"
	_model.scale = Vector3.ONE * 100.0             # fbx in cm
	root.add_child(_model)
	var inner := _model.get_node_or_null("ShadyGuy") as Node3D
	if inner:
		inner.transform = Transform3D.IDENTITY      # stond op de plek uit de Unity-scène
	for n in _model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.skin != null:
			mi.material_override = mat
		else:
			mi.visible = false                      # MinimapIcon en AltarIcon: die heeft de prefab al
	var ap := _model.get_node_or_null("AnimationPlayer") as AnimationPlayer
	if ap == null:
		return
	# eigen kopie van de clips (de import deelt ze) met de Euler-botten goed gedraaid (clip_euler.gd)
	var libs := ap.get_animation_library_list()
	if not libs.is_empty():
		var lib := ap.get_animation_library(libs[0]).duplicate(true) as AnimationLibrary
		ap.remove_animation_library(libs[0])
		ap.add_animation_library(libs[0], lib)
	CLIP_EULER.fix_controller(ap, "ShadyGuy")
	if ap.has_animation(IDLE):
		ap.get_animation(IDLE).loop_mode = Animation.LOOP_NONE
		if ap.is_inside_tree():
			ap.play(IDLE)
		else:
			ap.tree_entered.connect(ap.play.bind(IDLE), CONNECT_ONE_SHOT)
	mesh.visible = false


## Voor de interactie-outline (interact_outline.gd): het zichtbare model is het geanimeerde, niet de prefab-mesh.
func outline_roots() -> Array:
	return [_model] if is_instance_valid(_model) else [target]


func _find_items() -> void:
	items.clear()
	price_mult.clear()
	var taken := {}
	var min_i: int = Rarity.ITEM_RARITY_ORDER.get(rank, 0)
	for i in 3:
		for tries in 8:
			var r := Rarity.roll_item(PlayerStats.get_stat("Luck") * 0.5, ItemRegistry.available_rarities())
			if int(Rarity.ITEM_RARITY_ORDER.get(r, 0)) < min_i:
				r = rank
			var pool := ItemRegistry.pool(r).filter(func(e): return not taken.has(e))
			if pool.is_empty():
				continue
			var it: String = pool[randi() % pool.size()]
			taken[it] = true
			items.append(it)
			price_mult.append(randf_range(0.5, 1.5))
			break


func prompt_text() -> String:
	return key_prompt(Data.text("Game_Interactables/SHADY_GUY_INTERACT", "Talk to Shady Guy"))


func interact(_player: Node) -> bool:
	if done or inventory() == null or items.is_empty():
		return false
	inventory().encounters.add("ShadyGuy", {}, ShadyHandler.new(self))
	return false       # [B] Interact geeft false (geen Ghost)


## OnShadyGuyDone [B]: AudioManager.purchaseSfx (Purchase: menuMove, volume 0,4, RandomSfx toonhoogte 0,97-1,03, volume
## +-0,15), done, hideAfterPurchase (MinimapIcon, AltarIcon) uit, A_ShadyGuyDone, en na 1 s Disappear.
func sold() -> void:
	retire()
	SFX.play_lin("menuMove", 0.4 + randf_range(-0.15, 0.15), 1.0, 0.03)
	_hide_all_icons()
	Progress.track.on_shady_guy(rank)       # InteractableShadyGuy.A_ShadyGuyDone -> shadyGuys<kleur> [B]
	INTERACTABLES_STATUS.on_used(self)      # InteractablesStatus.OnShadyGuyUsed (A_ShadyGuyDone) [B]
	get_tree().create_timer(1.0, false).timeout.connect(_disappear)


## Ook de iconen buiten target (AltarIcon zit aan de kop van de Armature onder de wortel).
func _hide_all_icons() -> void:
	var root := target.get_parent() as Node3D if is_instance_valid(target) else null
	if root == null:
		return
	for n in root.find_children("*Icon*", "Node3D", true, false):
		(n as Node3D).visible = false


## Disappear [B]: Destroy(transform.parent) = de hele Shady Guy; smokeFx (PoofCloudLines) los van hem, aan (2 s), met zijn
## AudioSource (retro_poof2, volume 1,0, RandomSfx toonhoogte 0,94-1,06, volume +-0,1); PopupText SHADY_GUY_LEAVE wit,
## grootte 22, op de plek van AltarIcon. [M] megakips video's: een rookwolk met lijnen in plaats van een explosie.
func _disappear() -> void:
	if not is_instance_valid(target):
		return
	var root := target.get_parent() as Node3D
	if root == null:
		root = target
	var text_pos := interact_position()
	var icon := root.find_child("AltarIcon*", true, false) as Node3D
	if icon:
		text_pos = icon.global_position
	var poof := root.get_node_or_null("PoofCloudLines") as Node3D
	var at := Transform3D(root.global_basis.orthonormalized(), poof.global_position if poof else root.global_position)
	UnityFx.spawn(POOF_FX, at)
	SFX.play_lin("retro_poof2", minf(1.0 + randf_range(-0.1, 0.1), 1.0), 1.0, 0.06)
	Events.popup_text.emit(Data.text("Game_Interactables/SHADY_GUY_LEAVE", "Thanks idiot"), text_pos, Color(1, 1, 1))
	root.queue_free()


class ShadyHandler:
	extends RefCounted
	var guy: Node = null
	var offers: Array = []

	func _init(g: Node) -> void:
		guy = g

	func build_payload() -> Dictionary:
		offers.clear()
		for i in guy.items.size():
			var it: String = guy.items[i]
			var o := ItemRegistry.offer(it)
			o["price"] = MoneyUtility.shady_guy_price(o["rarity"], guy.price_mult[i])
			o["lines"] = [o["description"], "%d gold" % o["price"]]
			offers.append(o)
		return {"title": Data.text("Game_Ui/HEADER_SHADY", "Shady Guy Shop"),
			"description": Data.text("Game_ShadyGuy/SHADY_GUY_%d" % randi_range(0, 13), ""),
			"offers": offers, "can_skip": true, "can_refresh": false, "can_banish": false,
			"refreshes": 0, "skips": 0, "banishes": 0, "shop": true}

	func on_choose(i: int) -> bool:
		if i < 0 or i >= offers.size():
			return false
		var inv: Node = Run.inventory
		var price := int(offers[i]["price"])
		if not inv.spend_gold(price):
			return false
		inv.add_item(offers[i]["id"])
		if is_instance_valid(guy):
			guy.sold()
		return true

	func on_skip() -> bool:
		return true      # Leave
