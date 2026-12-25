extends Node
## Gedrag van het baas-object (InteractableBossSpawner) [B] C/_global/InteractableBossSpawner.c (Interact,
## OnEnemyReleasedFromPool, CanSpawnPortal) en N/SummonerController.c (SpawnStageBoss, OnBossDied); doc 4 §4.3 en §5.
##  - Interact: de baas verschijnt 7 eenheden voorbij het object gezien vanaf de speler; bossCurses + 1 stuks
##    (SummonerController.SpawnStageBoss), vlag StageBoss; de gewone stroom 30 s × 0,5; A_BossSpawned.
##  - Zijn alle baas-vijanden terug in de pool (dood, of van de kaart gevallen): alle XP naar de speler, het
##    portaal (kind PortalBlue) gaat aan als niet IsLastStage() en index < mapTierIndex; A_BossDefeated;
##    SummonerController.OnBossDied (oproepers stoppen, klok naar stageTime − 10 → eindzwerm 10 s later).
##  - Zonder portaal (laatste stage van de tier): geen uitgang, eindzwerm tot de dood (doc 4 §5.1).
## Wordt door Behaviours.attach() als kind van de BossSpawner-prefab gezet (CONTRACTS.md, interactables).

const SPAWN_DISTANCE := 7.0       # InteractableBossSpawner.Interact [B]

var target: Node3D = null
var settings := {}
var boss_ids: Array = []
var spawned := false
var defeated := false
var num_bosses_defeated := 0
var _boss_name := ""
var display_name := ""            # voor de HUD (Events.boss_spawned(self) → boss.display_name)
var _last_hp := -1.0


func setup(p_target: Node3D, p_settings: Dictionary) -> void:
	target = p_target
	settings = p_settings
	add_to_group("interactable")


func _enemies() -> Node:
	if Run.stage and is_instance_valid(Run.stage) and "enemies" in Run.stage:
		var e: Variant = Run.stage.get("enemies")
		if e is Node and is_instance_valid(e):
			return e
	return null


## BaseInteractable.CanInteract; na Interact krijgt het object de tag Untagged (niet meer bruikbaar).
func can_interact(_player: Node = null) -> bool:
	return not spawned and _enemies() != null


func prompt_text() -> String:
	return "[E] " + Data.text("Game_Interactables/SPAWN_BOSS", "Spawn Boss")


func interact_position() -> Vector3:
	return target.global_position if target else Vector3.ZERO


func interact(player: Node = null) -> bool:
	if spawned:
		return false
	var em := _enemies()
	if em == null or em.summoner_controller == null:
		return false
	spawned = true
	var tp := target.global_position
	var pp: Vector3 = (player as Node3D).global_position if player is Node3D else em.player_center()
	var d := Vector3(tp.x - pp.x, 0.0, tp.z - pp.z)
	d = d.normalized() if d.length_squared() > 1e-8 else Vector3.FORWARD
	var p := tp + d * SPAWN_DISTANCE
	var slots: Array = em.summoner_controller.spawn_stage_boss(p)
	boss_ids.clear()
	for s in slots:
		boss_ids.append(em.slot_to_id(s))
	if not boss_ids.is_empty():
		var bt = em.type_of_slot(slots[0])
		_boss_name = Data.text("Enemies/" + bt.ename, bt.ename)
		display_name = _boss_name
	if not em.enemy_released.is_connected(_on_enemy_released):
		em.enemy_released.connect(_on_enemy_released)
	remove_from_group("interactable")
	# het minimap-pictogram gaat uit (Interact) [B]
	var icon := target.get_node_or_null("MinimapIcon")
	if icon is Node3D:
		(icon as Node3D).visible = false
	Events.boss_spawned.emit(self)
	_emit_hp()
	return true


func _physics_process(_d: float) -> void:
	if spawned and not defeated:
		_emit_hp()


## HP-balk: de som van alle stage-bazen van dit object [A]
func _emit_hp() -> void:
	var em := _enemies()
	if em == null:
		return
	var cur := 0.0
	var mx := 0.0
	for id in boss_ids:
		if em.is_alive(id):
			cur += em.get_hp(id)
			mx += em.get_max_hp(id)
	if mx <= 0.0:
		return
	if cur != _last_hp:
		_last_hp = cur
		Events.boss_health_changed.emit(cur, mx, _boss_name)


## InteractableBossSpawner.OnEnemyReleasedFromPool
func _on_enemy_released(id: int, _pos: Vector3) -> void:
	if not boss_ids.has(id):
		return
	boss_ids.erase(id)
	num_bosses_defeated += 1
	if not boss_ids.is_empty():
		return
	defeated = true
	var em := _enemies()
	# PickupManager.PickupAllXp
	var pk: Variant = Run.stage.get("pickups") if Run.stage and "pickups" in Run.stage else null
	if pk is Object and is_instance_valid(pk) and pk.has_method("pickup_all_xp"):
		pk.pickup_all_xp()
	var can_portal := can_spawn_portal()
	if can_portal:
		_open_portal()
	Events.boss_health_changed.emit(0.0, 1.0, _boss_name)
	Events.boss_cleared.emit()
	Events.boss_defeated.emit(false)
	if em and em.summoner_controller:
		em.summoner_controller.on_boss_died()


## CanSpawnPortal: !IsLastStage() && index < mapTierIndex [B]
func can_spawn_portal() -> bool:
	return not Run.is_last_stage() and Run.stage_index < Run.tier


func _open_portal() -> void:
	var portal := target.get_node_or_null("PortalBlue")
	if portal == null:
		push_warning("Enemies: BossSpawner zonder PortalBlue")
		return
	(portal as Node3D).visible = true
	var beh := portal.get_node_or_null("mb_InteractablePortal")
	if beh == null:
		# de prefab kreeg zijn portaal-gedrag niet (Behaviours.attach niet aangeroepen?) → zelf koppelen
		beh = Node.new()
		beh.set_script(load("res://scripts/enemies/interactable_portal.gd"))
		beh.name = "mb_InteractablePortal"
		portal.add_child(beh)
		beh.setup(portal, {})
	if beh.has_method("activate"):
		beh.activate()
	Events.portal_opened.emit()
