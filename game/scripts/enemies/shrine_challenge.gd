extends Node
## Gedrag van het Challenge-altaar (InteractableShrineChallenge) [B] C/_global/InteractableShrineChallenge.c
## (Interact, EnemyDied) en N/Summoners/ChallengeSummoner.c; doc 2 §2.5.
##  - Interact (eenmalig): nieuwe ChallengeSummoner (id 0); met 50 % kans "alleen elites"; spawnt rond een punt
##    bij het altaar (0 tot 8 eenheden, vlag Challenge (+ Elite), geforceerd), tot de credits op zijn.
##  - Zijn al die vijanden terug in de pool: een gratis kist (EffectManager.SpawnChest(openChestNormal)) op het
##    midden van de laatste, en A_Completed.
## Het spawnpunt: grondstraal vanaf altaar + 100 omhoog + 10 × genormaliseerde XZ van de spelerpositie (zo staat
## het in de code; dat het de wereldpositie van de speler is, lijkt een slordigheid) [A].

const Summoners := preload("res://scripts/enemies/summoners.gd")

var target: Node3D = null
var settings := {}
var done := false
var has_given_reward := false
var enemy_ids: Array = []


func setup(p_target: Node3D, p_settings: Dictionary) -> void:
	target = p_target
	settings = p_settings
	add_to_group("interactable")
	preload("res://scripts/progression/interactables_status.gd").on_spawn(self)   # Debug Shrines: A_DebugSpawn [B]


func _enemies() -> Node:
	if Run.stage and is_instance_valid(Run.stage) and "enemies" in Run.stage:
		var e: Variant = Run.stage.get("enemies")
		if e is Node and is_instance_valid(e):
			return e
	return null


func can_interact(_player: Node = null) -> bool:
	return not done and _enemies() != null


func prompt_text() -> String:
	return "[E] " + Data.text("Game_Interactables/SHRINE_CHALLENGE", "Summon the Challenge!")


func interact_position() -> Vector3:
	return target.global_position if target else Vector3.ZERO


func interact(player: Node = null) -> bool:
	if done:
		return false
	var em := _enemies()
	if em == null:
		return false
	done = true
	remove_from_group("interactable")
	preload("res://scripts/progression/interactables_status.gd").on_used(self)    # Interact() geeft true [B]
	var cs = Summoners.ChallengeSummoner.new(em, 0, [])
	var only_elites: bool = em.enemy_rng.randf() < 0.5      # eigen toeval van de vijanden (EnemyManager)
	var sp := target.global_position
	var pp: Vector3 = (player as Node3D).global_position if player is Node3D else em.player_center()
	var nd := Vector3(pp.x, 0.0, pp.z)
	nd = nd.normalized() if nd.length_squared() > 1e-8 else Vector3.ZERO
	var probe := sp + nd * 10.0
	var g: float = em.ground_at(probe.x, probe.z)
	var p := Vector3(probe.x, g, probe.z) if not is_nan(g) else sp
	var slots: Array = cs.spawn_enemies(only_elites, p)
	enemy_ids.clear()
	for s in slots:
		enemy_ids.append(em.slot_to_id(s))
	if not em.enemy_released.is_connected(_on_enemy_released):
		em.enemy_released.connect(_on_enemy_released)
	# fx aan [B]
	for nm in ["ShrineActivated"]:
		var fxn := target.get_node_or_null(nm)
		if fxn is Node3D:
			(fxn as Node3D).visible = true
	_destroy_icons()
	if enemy_ids.is_empty():
		_reward(p)
	return true


## Destroy(minimapIcon) en Destroy(alertIcon) in Interact, dus meteen bij het activeren [B]
## InteractableShrineChallenge.c 562-564: het groene minimap-pictogram (render-laag 20, dus ook op de grote kaart weg)
## en het uitroepteken boven het altaar. De namen komen uit de settings (minimapIcon / alertIcon =
## "GameObject:Naam@bron#id"); het model van het altaar blijft staan.
func _destroy_icons() -> void:
	for key in ["minimapIcon", "alertIcon"]:
		var nm: String = Data.ref_name(String(settings.get(key, "")))
		var ic: Node = target.get_node_or_null(nm) if nm != "" else null
		if ic != null:
			ic.queue_free()


func _on_enemy_released(id: int, last_pos: Vector3) -> void:
	if has_given_reward or not enemy_ids.has(id):
		return
	enemy_ids.erase(id)
	if enemy_ids.is_empty():
		_reward(last_pos)


func _reward(p: Vector3) -> void:
	has_given_reward = true
	var pk: Variant = Run.stage.get("pickups") if Run.stage and "pickups" in Run.stage else null
	if pk is Object and is_instance_valid(pk) and pk.has_method("spawn_open_chest"):
		pk.spawn_open_chest(p, "Normal")       # EffectManager.SpawnChest(openChestNormal)
	else:
		push_warning("Enemies: geen pickups.spawn_open_chest(pos, soort) voor de beloning van het Challenge-altaar")
	Events.interacted.emit("ChallengeCompleted")
