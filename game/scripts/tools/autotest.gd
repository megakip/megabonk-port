extends Node
## Automatische testrun: een bot loopt in bogen rond, springt soms en laat de schermen zelf kiezen
## (Run.autotest). Elke seconde een regel in <map>/log.tsv (en op stdout), elke SHOT_EVERY seconden een screenshot.
##   godot --path . --position -3000,100 -- --autotest 120 C:/tmp/run1
##   godot --headless --path . --fixed-fps 60 -- --autotest 700 --autotest-god --autotest-boss 120
## Opties:
##   --autotest-god         HP blijft vol (om de hele stage-route te testen)
##   --autotest-boss <s>    op stage-klok <s>: naar de baas-spawner teleporteren en hem activeren; daarna het portaal
##   --autotest-interact    kisten, potten en shrines in de buurt gebruiken (als er goud genoeg is)
##   --autotest-tier <n>    tier-index 0..2 (menu: Tier 1-3); gelezen door het menu
##   --autotest-killboss    5 s na het oproepen alle stage-bazen doden (ook de eindbaas, vlag StageBoss)
##   --autotest-bossfight   eindbaas: elke 1,5 s 20 % van zijn HP eraf (fasen 1-3), en bij pylonen erheen
##                          teleporteren en stil blijven staan tot ze geladen zijn
## Eindbaas (tier 3): de baas-spawner van stage 3 is het eindbaas-portaal; in de arena telt de baas als opgeroepen
## zodra hij verschijnt (Events.boss_spawned), daarna het eindportaal. Na een overwinning wacht de test op het
## winscherm (log "victory_screen") en stopt 3 s later.
## Na game-over stopt de test 3 s later. Het venster moet zichtbaar zijn voor screenshots (buiten beeld mag).

const SHOT := preload("res://scripts/tools/shot.gd")   # schermfoto in sRGB (2D mengt lineair)
const SHOT_EVERY := 15.0             # standaard; --autotest-shot-every <s> voor een ander ritme

var duration := 60.0
var out_dir := ""
var god := false
var boss_at := -1.0
var interact := false
var _t := 0.0
var _next_log := 0.0
var _next_shot := 2.0
var _next_interact := 0.0
var _log: FileAccess = null
var _turn := 0.0
var _boss_done := false
var _portal_done := false
var _quit_at := -1.0
var _last_pos := Vector3.ZERO
var _stuck := 0.0
var kill_boss := false
var boss_fight := false
var _boss_spawned_at := 0.0
var shot_every := SHOT_EVERY
var _next_boss_hit := 0.0
var _victory := false
var _victory_seen := false
var _pylon_mode := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var args := OS.get_cmdline_user_args()
	var i := args.find("--autotest")
	if i + 1 < args.size() and args[i + 1].is_valid_float():
		duration = float(args[i + 1])
	if i + 2 < args.size() and not args[i + 2].begins_with("--"):
		out_dir = args[i + 2]
		DirAccess.make_dir_recursive_absolute(out_dir)
		_log = FileAccess.open(out_dir.path_join("log.tsv"), FileAccess.WRITE)
		_log.store_line("t\tfps\tstage\tstage_timer\tlevel\thp\tenemies\tkills\tgold\tpaused\tnote")
	god = "--autotest-god" in args
	interact = "--autotest-interact" in args
	kill_boss = "--autotest-killboss" in args
	boss_fight = "--autotest-bossfight" in args
	var se := args.find("--autotest-shot-every")
	if se >= 0 and se + 1 < args.size():
		shot_every = maxf(0.5, float(args[se + 1]))
	var b := args.find("--autotest-boss")
	if b >= 0 and b + 1 < args.size():
		boss_at = float(args[b + 1])
	Input.action_press("move_forward")
	# methoden, geen lambda's: Events blijft bestaan als deze node bij een scènewissel verdwijnt
	Events.player_died.connect(_note.bind("player_died"))
	Events.game_over.connect(_on_game_over)
	Events.boss_spawned.connect(_note_arg.bind("boss_spawned"))
	Events.boss_defeated.connect(_note_arg.bind("boss_defeated"))
	Events.final_swarm_started.connect(_note.bind("final_swarm_started"))
	Events.portal_opened.connect(_note.bind("portal_opened"))
	Events.stage_started.connect(_note_arg.bind("stage_started"))
	Events.boss_spawned.connect(_on_boss_spawned)
	if god:
		# onsterfelijk: veel HP (één klap kan anders groter zijn dan je hele HP) en elke frame vol
		PlayerStats.set_source("autotest_god", [{"stat": "MaxHealth", "modifyType": "Flat", "modification": 100000.0}])


func _process(d: float) -> void:
	_t += d
	var p: Node = Run.stage.player if Run.stage else null
	if not MyTime.paused and p:
		_steer(p, d)
		if god and p.get("health"):
			var h: Node = p.health
			if h.get("max_hp") != null:
				h.set("hp", h.get("max_hp"))
		if boss_at >= 0.0 and not _boss_done and not Run.final_boss_stage and MyTime.stage_timer >= boss_at:
			_boss_done = _use_nearest(p, ["InteractableBossSpawner", "InteractableBossSpawnerFinal"], true)
			_boss_spawned_at = MyTime.stage_timer
		# met --autotest-bossfight vecht de bot de eindbaas uit in plaats van hem te doden
		if kill_boss and _boss_done and not (boss_fight and Run.final_boss_stage) and MyTime.stage_timer >= _boss_spawned_at + 5.0:
			_kill_bosses()
		if boss_fight and Run.final_boss_stage and _boss_done:
			_fight_final_boss(p)
		if _boss_done and not _portal_done:
			_portal_done = _use_nearest(p, ["InteractablePortal", "InteractablePortalFinal"], true)
		if interact and _t >= _next_interact:
			_next_interact = _t + 2.0
			_use_nearest(p, "", false)
	if _victory and not _victory_seen:
		var ui: Node = Run.stage.ui if Run.stage else null
		var vs: Variant = ui.get("victory") if ui else null
		if vs is CanvasItem and (vs as CanvasItem).visible:
			_victory_seen = true
			_write("victory_screen")
			_quit_at = _t + 3.0
	if _t >= _next_log:
		_next_log += 1.0
		_write("")
	if out_dir != "" and _t >= _next_shot:
		_next_shot += shot_every
		var img := SHOT.image(get_viewport())
		if img:
			img.save_png(out_dir.path_join("shot_%04d.png" % int(_t)))
	if _t >= duration or (_quit_at > 0.0 and _t >= _quit_at):
		_write("end")
		get_tree().quit()


## Lopen in bogen; draai weg als de bot vast zit.
func _steer(p: Node, d: float) -> void:
	if _pylon_mode:
		return
	_turn += d
	var pos: Vector3 = p.global_position
	if pos.distance_to(_last_pos) < 0.5 * d:
		_stuck += d
	else:
		_stuck = 0.0
	_last_pos = pos
	var yaw := sin(_turn * 0.4) * 40.0 * d
	if _stuck > 0.5:
		yaw += 120.0 * d
	if p.has_method("add_look"):
		p.add_look(yaw, 0.0)
	if fmod(_turn, 3.0) < d or _stuck > 0.3:
		Input.action_press("jump")
	elif fmod(_turn, 3.0) > 0.1:
		Input.action_release("jump")


## Zoek het dichtstbijzijnde gedrag in groep "interactable" (optioneel van één of meer klassen), teleporteer erheen
## als teleport waar is, en gebruik het. Geeft true als het gebruikt is.
func _use_nearest(p: Node, cls: Variant, teleport: bool) -> bool:
	var classes: Array = cls if cls is Array else ([cls] if str(cls) != "" else [])
	var best: Node = null
	var best_d := INF
	for n in get_tree().get_nodes_in_group("interactable"):
		if not classes.is_empty() and not classes.any(func(c: String) -> bool: return String(n.name) == "mb_" + c):
			continue
		if not n.has_method("interact_position"):
			continue
		var dist: float = (n.interact_position() - p.global_position).length()
		if not teleport and dist > 8.0:
			continue
		if dist < best_d:
			best_d = dist
			best = n
	if best == null:
		return false
	if teleport and best_d > 3.0 and p.has_method("teleport_to"):
		p.teleport_to(best.interact_position() + Vector3(1.5, 0, 1.5))
		return false          # volgende frame gebruiken
	if best.has_method("can_interact") and not best.can_interact(p):
		return false
	best.interact(p)
	_write("interact %s" % best.name)
	return true


## --autotest-killboss: 5 s na het oproepen alle stage-bazen (vlag StageBoss 4) direct doden, om de route
## (portaal, volgende stage, eindzwerm) te testen zonder een lang gevecht.
func _kill_bosses() -> void:
	var em: Node = Run.stage.enemies if Run.stage else null
	if em == null or not em.has_method("ids_of_alive"):
		return
	for id in em.ids_of_alive():
		if int(em.get_flags(id)) & 4 and em.has_method("kill"):
			em.kill(id)


## In de eindbaas-arena: de baas is "opgeroepen" zodra hij verschijnt (de cinematic doet SpawnBoss).
func _on_boss_spawned(_boss: Variant) -> void:
	_write("boss_spawned")
	if Run.final_boss_stage:
		_boss_done = true
		_boss_spawned_at = MyTime.stage_timer
		_next_boss_hit = _t + 4.0


## --autotest-bossfight: de baas in stappen van 20 % omlaag (pylon-fasen), pylonen laden door erin te staan.
func _fight_final_boss(p: Node) -> void:
	var fight: Node = Run.stage.get("fight") if Run.stage and "fight" in Run.stage else null
	if fight == null or not fight.boss_alive():
		_set_pylon_mode(false)
		return
	var em: Node = Run.stage.enemies
	if fight.pylons_active():
		_set_pylon_mode(true)
		var best: Node = null
		var best_d := INF
		for pl in fight.active_pylons:
			if pl.completed or pl.burying:
				continue
			var dv: Vector3 = pl.target.global_position - p.global_position
			var dd := Vector2(dv.x, dv.z).length()
			if dd < best_d:
				best_d = dd
				best = pl
		if best and best_d > 14.0 and best._move_t >= 1.0:
			# een punt op 10-12 m van de toren (die heeft een botsvorm) met de grond zo hoog als de voet van de pylon
			var tp: Vector3 = best.target.global_position
			var map: Node = Run.stage.map
			var spot := tp
			var diff := INF
			for a in 16:
				for r in [10.0, 12.0]:
					var x: float = tp.x + cos(TAU * a / 16.0) * r
					var z: float = tp.z + sin(TAU * a / 16.0) * r
					var h: float = map.ground_height(x, z)
					if not is_nan(h) and absf(h - tp.y) < diff:
						diff = absf(h - tp.y)
						spot = Vector3(x, h, z)
			p.teleport_to(spot + Vector3.UP * 0.5)
			_write("to_pylon %s" % best.target.name)
		return
	_set_pylon_mode(false)
	if _t >= _next_boss_hit and not em.is_invulnerable(fight.boss_id):
		_next_boss_hit = _t + 1.5
		var mx: float = em.get_max_hp(fight.boss_id)
		em.damage(fight.boss_id, {"damage": mx * 0.2, "source": "Autotest", "flags": 0})
		_write("boss_hit hp %.0f / %.0f fase %d" % [em.get_hp(fight.boss_id), mx, fight.current_phase])


func _set_pylon_mode(on: bool) -> void:
	if on == _pylon_mode:
		return
	_pylon_mode = on
	if on:
		Input.action_release("move_forward")
		Input.action_release("jump")
	else:
		Input.action_press("move_forward")


func _note(what: String) -> void:
	_write(what)


func _note_arg(arg: Variant, what: String) -> void:
	_write("%s %s" % [what, str(arg) if not (arg is Object) else ""])


func _on_game_over(victory: bool) -> void:
	# de bewaarde voortgang (in het geheugen; de autotest schrijft niets): zilver, runs, runs op deze tier, personage
	var e_map := Progress.e_map_of(Run.map_name)
	var e_char := str(Run.character_data().get("eCharacter", Run.character))
	_write("game_over victory=%s progress silver=%d runs=%d tier_runs=%d tier_done=%d %s_runs=%d %s_xp=%d" % [victory,
		Progress.silver(), Progress.runs(), Progress.tier_runs(e_map, Run.tier), Progress.highest_completed_tier(e_map),
		e_char, Progress.character_runs(e_char), e_char, Progress.character_xp(e_char)])
	_victory = victory
	# bij winst komt het winscherm na 2,0 + 3,0 s (DoFinishGame); dan pas stoppen (zie _process)
	_quit_at = _t + (12.0 if victory else 3.0)


func _write(note: String) -> void:
	var s: Node = Run.stage
	var p: Node = s.player if s else null
	var hp := ""
	if p and p.get("health") and p.health.get("hp") != null:
		hp = str(int(p.health.get("hp")))
	var enemies := ""
	if s and s.enemies and s.enemies.has_method("alive_count"):
		enemies = str(s.enemies.alive_count())
	var level := ""
	var gold := ""
	if Run.inventory:
		level = str(Run.inventory.get("level")) if Run.inventory.get("level") != null else ""
		gold = str(int(Run.inventory.get("gold"))) if Run.inventory.get("gold") != null else ""
	var line := "%.1f\t%d\t%d\t%.1f\t%s\t%s\t%s\t%d\t%s\t%s\t%s" % [_t, Engine.get_frames_per_second(), Run.stage_index,
		MyTime.stage_timer, level, hp, enemies, Run.kills, gold, MyTime.paused, note]
	print("AUTOTEST ", line)
	if _log:
		_log.store_line(line)
		_log.flush()
