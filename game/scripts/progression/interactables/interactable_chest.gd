extends InteractableBase
## Kist (InteractableChest.c; doc 3 §5.2). Prijs = round(ChestPriceMultiplier × (30 × 1,22^n + extra)), n = betaalde kisten
## deze run; gratis kisten (Free, FreeCrypt) kosten 0 en tellen niet mee. Te weinig goud: "Can't afford".
## Openen zet het kistscherm in de wachtrij; A_ChestOpened vuurt meteen (Credit Cards); betalen gebeurt bij het sluiten.

const UM := preload("res://scripts/map/unity_math.gd")
const ENCOUNTER := {"Normal": "ChestNormal", "Corrupt": "ChestEvil", "Free": "ChestFree", "FreeCrypt": "ChestFreeCrypt", "Ghost": "ChestGhost"}
const START_TILT := 10.0                 # InteractableChest.rotation (constructor) [B]

var chest_type := "Normal"
var opening := false


func init() -> void:
	chest_type = String(settings.get("chestType", "Normal"))
	_start_rotation()


## InteractableChest.Start [B]: behalve bij FreeCrypt draait de kist eerst RandomRangeInt(0, 360) graden om zijn eigen
## Z-as (het model staat op Z: de opwaartse as) en dan Range(-10, 10) graden om elke as (Transform.Rotate, Space.Self);
## het minimap-icoon krijgt de wereld-draaiing LookRotation(up) en kantelt dus niet mee. SpawnChests zet de kist rechtop
## op de grondnormaal; zonder deze draaiing lag elke kist plat en vlak op de grond, de plek (de grond onder de kist) blijft gelijk.
## [M] beeld_kist_hoogte: van de 46 kisten van het origineel staat er 1 recht (fwd.y > 0,9995), de rest 3-14 graden scheef.
func _start_rotation() -> void:
	if chest_type == "FreeCrypt" or target == null or not is_instance_valid(target):
		return
	var icon := target.get_node_or_null("MinimapIcon") as Node3D
	var icon_basis := icon.global_transform.basis if icon else Basis.IDENTITY
	var xf := target.global_transform
	var scl := xf.basis.get_scale()
	var q := UM.g2u_quat(xf.basis.orthonormalized().get_rotation_quaternion())
	q = q * UM.u_euler(Vector3(0.0, 0.0, float(randi_range(0, 359))))
	q = q * UM.u_euler(Vector3(randf_range(-START_TILT, START_TILT), randf_range(-START_TILT, START_TILT), randf_range(-START_TILT, START_TILT)))
	target.global_transform = Transform3D(Basis(UM.u2g_quat(q)) * Basis.from_scale(scl), xf.origin)
	if icon:
		icon.global_transform = Transform3D(icon_basis, icon.global_transform.origin)


func price() -> int:
	if chest_type in ["Free", "FreeCrypt"]:
		return 0
	return MoneyUtility.current_chest_price()


func can_interact(_player: Node) -> bool:
	return not done and not opening


## InteractableChest.GetColor (kleur van de interactie-outline, interact_outline.gd) [B]: CanAfford ->
## MyColorUtility.interactOutlineColor #ffd745, anders interactDisabledOutlineColor #bd2222.
func outline_color() -> Color:
	var inv := inventory()
	return Color("#ffd745") if inv != null and inv.gold >= price() else Color("#bd2222")


func prompt_text() -> String:
	var p := price()
	if p <= 0:
		return key_prompt("Open chest")
	return key_prompt("Open chest (%d)" % p)


func interact(_player: Node) -> bool:
	var inv := inventory()
	if inv == null or opening:
		return false
	var p := price()
	if inv.gold < p:
		popup(Data.text("PopupText/CANT_AFFORD", "Can't afford"))
		return false
	opening = true
	INTERACTABLES_STATUS.on_used(self)      # Interact() geeft true: DetectInteractables.A_Interacted [B]
	var handler := ChestHandler.new(self, ENCOUNTER.get(chest_type, "ChestNormal"), p)
	# Game > Skip Chest Animation (skip_chest_animation 1) [B]: OpenChestNoAnimation + OnChestWindowClose, geen venster
	var skip := Settings != null and Settings.skip_chest_animation()
	if skip:
		handler.open_skipped()
	if not chest_type in ["Free", "FreeCrypt"]:
		Progress.track.on_chest_bought()    # InteractableChest.A_ChestBought: betaalbaar en niet gratis [B]
	if not skip:
		inv.encounters.add(ENCOUNTER.get(chest_type, "ChestNormal"), {}, handler)
	inv.chest_opened.emit()
	return true


## OnChestWindowClose: de kist verdwijnt [B] (Destroy(gameObject)).
func on_window_closed() -> void:
	done = true
	remove_from_group("interactable")
	if is_instance_valid(target):
		CombatFx.explosion(target.global_position + Vector3.UP, 2.0, Color(1, 0.85, 0.4), 0.4)
		target.queue_free()
