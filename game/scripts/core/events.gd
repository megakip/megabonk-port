extends Node
## Gebeurtenissen van het spel, naar de statische Action-velden van Megabonk (docs/_events.md).
## Systemen vuren ze hier af en luisteren hier; zo hoeven ze elkaar niet te kennen.

# --- run en stage (GameManager, MapController, SummonerController) ---
signal run_started                          # GameManager.A_RunStarted (alleen stage 0)
signal stage_started(stage_index: int)      # GameManager.A_StageStarted
signal stage_timers_started                 # klokken lopen (na het aankomst-portaal, ~4 s)
signal final_swarm_started                  # SummonerController.A_FinalSwarmStarted
signal swarm_started                        # SummonerController.A_SwarmStarted (gewone event-zwerm)
signal miniboss_spawned(enemy_data_name: String)   # SummonerController.A_MiniBoss
signal new_enemy_type(enemy_data_name: String)     # een nieuwe vijandsoort in de gewone stroom
signal boss_spawned(boss: Node)             # stage-baas verschenen
signal boss_defeated(final_boss: bool)      # InteractableBossSpawner/FinalFightController.A_BossDefeated
signal portal_opened                        # portaal naar de volgende stage
signal game_over(victory: bool)             # GameManager.A_GameOver

# --- tijd (MyTime) ---
signal tick                                 # MyTime.A_Tick, elke niet-gepauzeerde natuurkundestap (50/s)
signal pause_changed(paused: bool)          # MyTime.A_Pause

# --- speler (MyPlayer, PlayerHealth, PlayerXp, PlayerInventory) ---
signal player_spawned(player: Node)
signal player_inventory_initialized(inventory: Node)   # MyPlayer.A_PlayerInventoryInitialized
signal player_damaged(amount: float, source: String)   # PlayerHealth.A_TakeDamage
signal player_healed(amount: float)                    # PlayerHealth.A_Heal
signal player_evaded                                   # PlayerHealth.A_Evaded
signal player_died                                     # PlayerHealth.A_Died
signal xp_added(amount: int)                           # PlayerXp.A_XpAdded
signal player_level_up(level: int)                     # PlayerXp.A_LevelUp
signal gold_changed(gold: float)
signal silver_changed(silver: int)
signal stats_changed                                   # PlayerStats: een stat is opnieuw uitgerekend

# --- inventaris ---
signal weapon_added(weapon_id: String)
signal tome_added(tome_id: String)
signal item_added(item_id: String)

# --- vijanden (Enemy, EnemyManager) ---
signal enemy_damaged(enemy_id: int, amount: float, crit: bool)   # Enemy.A_Damage (ook bij de dodelijke klap)
signal enemy_spawned(enemy_id: int)                                # EnemyManager.A_EnemySpawned (alleen met verbinding)
signal enemy_died(enemy_id: int, position: Vector3, enemy_data_name: String, flags: int)  # Enemy.A_EnemyDied
## Meetpunt voor de meter (re/meter): "use"/"end" van een speciale aanval, "warn"/"hit" van een waarschuwingscirkel.
signal enemy_attack(enemy_id: int, what: String, text: String)
## Meetpunt voor de meter: elke kansworp van een item (ItemUtility.TryProc): procCoefficient, kans, uitkomst.
signal item_proc(item_id: String, proc: float, chance: float, result: bool)
## Meetpunt voor de meter: elke klap op een vijand met zijn bron (dc.source), zoals MbMeter log_hits.
signal enemy_hit_source(enemy_id: int, amount: float, source: String)
## Meetpunt voor de meter (log_items): speler-schade, Electric Plug, Mirror, Kevin, statussen, Za Warudo, Charge shrine.
## Alleen uitgezonden als er geluisterd wordt; de meter maakt er dezelfde regels van als MbMeter.
signal meter_probe(what: String, data: Dictionary)

# --- bazen ---
signal boss_health_changed(current: float, maximum: float, boss_name: String)   # voor de baas-HP-balk
signal boss_cleared                                                             # de baasbalk mag weg

# --- meta-voortgang (Progress) ---
## MyAchievements.A_Unlocked: een prestatie (achievement) is klaar. De naam = internalName (bv. "a_calcium").
signal achievement_unlocked(achievement_name: String)

# --- schermen (EncounterWindows) ---
## kind = EEncounter-naam ("Levelup", "ChestNormal", "ChestFree", ...) of "ChargeShrine"; payload: zie CONTRACTS.md
signal encounter_opened(kind: String, payload: Dictionary)
signal encounter_closed(kind: String)
signal interacted(what: String)
signal interact_prompt(text: String)        # "" = geen prompt; anders bv. "[E] Open chest (30)"
signal pause_menu_requested
signal popup_text(text: String, position: Vector3, color: Color)   # schadegetallen en meldingen in de wereld
