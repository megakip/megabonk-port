extends InteractableBase
## InteractableUnlock (InteractableUnlock.c; doc 3 §5.4) [B]: één keer; geeft een wapen, tome (aanbod met ERarity.New:
## de ruwe waarde), item of hoed uit het prefab-veld "unlock"; daarna verdwijnt het object. Prompt = de naam.
## Wapen: WeaponInventory.AddWeapon zonder slotcontrole (19-10; eerder alleen bij een vrije plek): zie
## add_weapon_like_original, ook gebruikt door de banaan (interactable_bananarang.gd).
## Effect: het kind uit het veld fx (ProtonExplosionBlue bij de quest-pickups) los aan, met zijn klank [B]; het blijvende
## SparkleSphereYellow van de quest-pickups hangt vanaf het begin aan het object [B]. Zonder omgezet effect de oude
## CombatFx-ontploffing [A].

const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const SPARKLE := "SparkleSphereYellow"      # actief deeltjes-kind van de quest-pickups (KatanaQuest, ...) [B]
## DestroyObject.time van ProtonExplosionBlue (data/_components/DestroyObject/ProtonExplosionBlue @3472.json) [B]
const FX_DESTROY_AFTER := 1.5

var unlock_ref := ""
var unlock_data: Dictionary = {}
var _sparkle: Node3D = null


func init() -> void:
	unlock_ref = String(settings.get("unlock", ""))
	unlock_data = Data.ref(unlock_ref) if unlock_ref != "" else {}
	var key := prefab_key(target)
	var fx_name := Data.ref_name(String(settings.get("fx", "")))
	if key != "" and fx_name != "" and UnityFx.has_fx(key):
		UnityFx.warm([key + "|" + fx_name])        # omzetten bij het laden, niet bij het oppakken
	_sparkle = attach_child_fx(target, key, SPARKLE)


## Sleutel van het prefab voor UnityFx en PrefabAudio: de bestandsnaam van de omgezette scène ("KatanaQuest"), of "".
static func prefab_key(t: Node) -> String:
	if t == null or t.scene_file_path == "":
		return ""
	return t.scene_file_path.get_file().get_basename()


## Een actief deeltjes-kind van het prefab dat altijd speelt (in Unity aan bij het ontstaan) als UnityFx aan het object:
## plek en draaiing van het kind, wereldschaal = schaal van het object x eigen schaal ("|Kind", ScalingMode Hierarchy).
## De namaak koppelt prefab-deeltjes niet vanzelf aan kaartobjecten (object_placer.gd). Geeft de instantie of null.
static func attach_child_fx(t: Node3D, key: String, child: String) -> Node3D:
	if t == null or key == "" or not t.is_inside_tree():
		return null
	var cn := t.get_node_or_null(NodePath(child)) as Node3D
	if cn == null or not cn.visible or not UnityFx.has_fx(key + "|" + child):
		return null
	var inst := UnityFx.attach(key + "|" + child, t)
	if inst:
		inst.transform = Transform3D(cn.transform.basis.orthonormalized(), cn.transform.origin)
	return inst


## fx.transform.SetParent(null) + fx.SetActive(true) [B] (InteractableUnlock en InteractableBananarang): het effect blijft
## op zijn plek in de wereld (wereldschaal = schaal van het object x eigen schaal, ScalingMode Hierarchy), weg na
## DestroyObject.time; de klank van zijn AudioSource (HeartPickup 0,15, 2D) speelt los. false = niets omgezet.
static func play_detached_fx(t: Node3D, key: String, child: String) -> bool:
	if t == null or key == "" or child == "" or not t.is_inside_tree():
		return false
	var fxn := t.get_node_or_null(NodePath(child)) as Node3D
	if fxn == null or not UnityFx.has_fx(key + "|" + child):
		return false
	var inst := UnityFx.spawn(key + "|" + child, Transform3D(fxn.global_basis.orthonormalized(), fxn.global_position), null,
		{"scale": t.global_basis.get_scale().x, "timeout": FX_DESTROY_AFTER})
	PREFAB_AUDIO.play_child_once(key, child, fxn.global_position, true)
	return inst != null


## WeaponInventory.AddWeapon [B] (WeaponInventory.c): niets met de challenge-regel no_weapons; al in bezit -> Upgrade
## (een niveau erbij); anders erbij, zonder te kijken naar vrije plekken (de HUD tekent dan meer vakjes).
static func add_weapon_like_original(inv: Node, eweapon: String) -> WeaponBase:
	if inv == null or eweapon == "" or has_challenge_modifier("no_weapons"):
		return null
	var w: WeaponBase = inv.get_weapon(eweapon)
	if w:
		w.upgrade([])
		Progress.tracker.on_weapon_added_or_upgraded(w)    # zoals levelup_handler (A_WeaponAdded, ook upgrade) [A]
		return w
	return inv.add_weapon(eweapon)                         # Events.weapon_added -> AchievementTracker


## ChallengesTracker.HasChallengeModifier(internalName) voor de challenge van de run (zoals map.gd).
static func has_challenge_modifier(internal_name: String) -> bool:
	if Run.challenge == "":
		return false
	var ch := Data.so("ChallengeData", Run.challenge)
	for mref in ch.get("challengeModifiers", []):
		if str(Data.ref(mref).get("internalName", "")) == internal_name:
			return true
	return false


func prompt_text() -> String:
	return key_prompt(String(unlock_data.get("localizedName", Data.ref_name(unlock_ref))))


func interact(_player: Node) -> bool:
	var inv := inventory()
	if done or inv == null:
		return false
	retire()
	# InteractableUnlock.Interact [B]: met useUnlock de prestatie van het ding (a_santaHat, a_oldMask, a_snek, ...)
	if bool(settings.get("useUnlock", false)) and not unlock_data.is_empty():
		var req := Progress.requirement_of(unlock_data)
		if req != "":
			Progress.try_unlock(req)
	match Data.ref_type(unlock_ref):
		"WeaponData":
			add_weapon_like_original(inv, String(unlock_data.get("eWeapon", "")))   # geen slotcontrole [B]
		"TomeData":
			var tid := String(unlock_data.get("eTome", ""))
			inv.tome_inventory.add_tome(tid, inv.tome_inventory.offer_mods(tid, "New"))
			inv.refresh_tome_list()
		"ItemData":
			inv.add_item(String(unlock_data.get("eItem", "")))
		"HatData":
			# PlayerRenderer.SetHat [B]; afspraak C1 met de speler-model-groep: set_hat(eHat-naam)
			var pl: Variant = Run.stage.get("player") if Run.stage else null
			var r: Variant = pl.get("renderer") if pl is Node and is_instance_valid(pl) else null
			if r is Node and (r as Node).has_method("set_hat"):
				(r as Node).call("set_hat", String(unlock_data.get("eHat", "")))
	var key := prefab_key(target)
	if not play_detached_fx(target, key, Data.ref_name(String(settings.get("fx", "")))):
		CombatFx.explosion(target.global_position + Vector3.UP, 2.0, Color(1, 1, 0.6), 0.5)
	if _sparkle and is_instance_valid(_sparkle):
		_sparkle.call("release")
	_sparkle = null
	target.queue_free()
	return true
