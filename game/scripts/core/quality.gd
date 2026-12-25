extends RefCounted
## Beeldkwaliteit voor zwakke hardware (Nintendo Switch: Tegra X1, Forward Mobile, 1280 x 720). Alles staat in één
## tabel, LOW_END. Op de pc verandert er niets: daar geldt overal de pc-waarde (het beeld zoals gemeten tegen het
## origineel). Alleen kosten, nooit spelregels of tijden.
## Aan (low_end) als:
##  - de export de eigen feature "switch_nx" (preset "Switch (NX-lader)") of "carafe" heeft, of de engine de
##    Android-build is (de NX-lader start libgodot_android.so, OS.has_feature("android"));
##  - of op de pc met `-- --low-end` (testen). `-- --no-low-end` zet het altijd uit.
## Toepassen: Settings (autoload) roept apply_root() aan bij het opstarten en apply_env() voor elke WorldEnvironment;
## andere onderdelen vragen value(naam, pc-waarde) (gras, minimap, logboek).
## Het debug-menu (scripts/ui/debug_menu.gd, tab Beeld; EIGEN TOEVOEGING) zet tijdelijke standen in `overrides` (ook op de
## pc, niet bewaard): set_override / clear_overrides passen ze meteen toe.

const LOW_END := {
	# 3D-beeld op 75 % (1280 x 720 -> 960 x 540), bilineair opgeschaald (gratis; "fsr" = scherper maar een extra
	# pass). HUD, tekst en menu's (2D) blijven op volle resolutie.
	"render_scale": 0.75,
	"scale_mode": "bilinear",
	# hoofdmenu (zolang menu_world.gd er is): 3D op volle resolutie. Op 75 % + bilineair was de wereld achter de knoppen
	# zachter dan op de pc (Switch-test 1.7); daar draait geen spel, alleen het kamp met scherptediepte.
	"menu_render_scale": 1.0,
	# geen MSAA en geen schermrand-AA (pc: Video > Anti Aliasing, standaard al uit)
	"msaa": false,
	# grovere LOD's eerder (Godot-standaard 1,0; alleen meshes met LOD's)
	"mesh_lod_threshold": 4.0,
	# omgeving: Forward Mobile kent geen SSAO (dus al geen kosten); gloed blijft aan (effecten en lichtjes)
	"ssao": false,
	"glow": true,
	# scherptediepte van het hoofdmenu (CameraAttributes): minst mogelijke monsters, vierkante vorm
	"dof_quality": RenderingServer.DOF_BLUR_QUALITY_VERY_LOW,
	"dof_shape": RenderingServer.DOF_BOKEH_BOX,
	# geen gloed in het hoofdmenu (megakip 19-10 punt a, de "waas"). Proef 19-10 op de pc (venster, Forward Mobile,
	# 1280 x 720, override.cfg zoals de lader: scaling_3d 0,75): gloed uit, scherptediepte laag/middel/hexagon/jitter,
	# wazig-dichtbij uit en de schaalwissel 0,75 -> 1,0 veranderen helderheid, contrast en verzadiging van de achtergrond
	# hoogstens 0,7 % en geven geen sluier [M]; de waas zelf kwam op de pc dus niet terug. Gloed is wel de verdachte die
	# alleen op de Switch fout kan gaan (glow-mipfouten op Forward Mobile bij een andere 3D-schaal, commit 670afed) en kost
	# GPU in een menu dat op de Switch GPU-gebonden is (17-19 ms) [M]; uit is de goedkoopste stand zonder zichtbaar verlies
	# op de pc-foto's [A]. Het origineel heeft Bloom in PPMenu [B]: afwijking alleen op LOW_END. Andere standen proberen:
	# debug-menu, tab Beeld (Switch: LB + RB + Y, of Instellingen > Other > Debug).
	"menu_glow": false,
	# gras: deel per chunk bovenop Video > Grass, en tot zoveel m van de speler (pc 1,0 en 100 m = _RenderDistance)
	"grass_factor": 0.5,
	"grass_distance": 60.0,
	# deeltjes: geen eigen waarde meer (19-10; was "particle_ratio" 0,75). Die ging naar GPUParticles3D.amount_ratio
	# (fx/unity_fx.gd), maar onze shader shaders/fx/unity_particles.gdshader leest AMOUNT_RATIO nergens [B]: niet minder
	# deeltjes en geen winst. unity_fx.gd krijgt nu overal de pc-waarde 1,0.
	# minimap (256 x 256, eigen camera) elk n-de beeld tekenen (pc 1 = elk beeld)
	"minimap_every": 2,
	# elke n s een regel "[perf] ..." in het logboek (scripts/tools/perf_log.gd); 0 = uit
	"perf_log": 10.0,
	# ---- Switch-test 5 (24-10, plan test5, stap M0): kosten per treffer en per tik verlagen. Eigen keuzes [A], alleen LOW_END;
	# op de pc staan deze sleutels niet in de tabel: de lezer vraagt Quality.value(naam, pc-waarde) en krijgt dan zijn eigen
	# pc-waarde (het gedrag zoals gemeten tegen het origineel). Eigenaar = de stap die hem leest; een sleutel hier betekent
	# niet dat die stap al gebouwd is.
	# F1 schadegetallen: hoogstens zoveel nieuwe gewone (witte) getallen per beeld (crits en meldingen altijd; bazen zijn aan
	# de popup niet te herkennen en tellen als gewoon), en de pool (pc: 100)
	"num_per_frame": 8,
	"num_pool": 40,
	# A2 zwaard: treffer-effecten per zwaai (pc: HIT_POOL_MAX 20 van unity_fx.gd)
	"melee_fx_max": 8,
	# D2 effecten: treffer-effecten (spawn met hit_source) per tik over alle bronnen samen (pc: geen plafond buiten de 20 per bron)
	"hit_fx_per_tick": 8,
	# D2-proef, STANDAARD UIT (samenvoegen 24-10, na de review van D): het effect onder een vliegend projectiel (attach) via de
	# Particle-Opacity-0-omzetting ('^0'/'^P') maakte 19 van de 20 wapen-projectielen onzichtbaar (alleen PoisonFlask niet) voor
	# ~-14 % fx-start. unity_fx.gd leest deze regel niet: alleen Quality.overrides["attach_fx_light"] = true zet de proef aan.
	"attach_fx_light": false,
	# E2 oproepers: hoogstens zoveel spawns per tik per oproeper; wat overblijft gaat de volgende tik verder (pc: onbeperkt)
	"spawns_per_tick": 8,
	# G1 klank: de 3D-gain van een stem om het n-de beeld narekenen (pc: elk beeld = 1)
	"voice_3d_every": 4,
	# F3 HUD: de teksten van kills, goud en zilver hoogstens elke zoveel seconde zetten (pc: 0 = elk beeld)
	"hud_every_s": 0.1,
	# I1 speler: de grondstraal van PlayerRenderer om het n-de beeld (pc: elk beeld = 1). Samenvoegen 24-10: 1 (was 3), op advies
	# van I1 en zijn review: 3 won hooguit ~0,005 ms per beeld (pc) en gaf op 7-9 fps ~0,35 s een verouderde grondnormaal.
	# Wil je 3 proberen: zet hem hier terug op 3 (een rij in het debug-menu is er niet).
	"player_ray_every": 1,
	# B4 Dragon's Breath: het doelzoeken om de n-de tik (pc: elke tik = 1)
	"breath_every": 3,
	# H2 XP-orbs: hoogstens zoveel orbs tegelijk naar de speler; de rest wordt meteen opgezogen (pickups.gd; pc: geen plafond)
	"orb_follow_max": 80,
	# megakip 24-10: hoogstens zoveel vijanden tegelijk (origineel 550, eindzwerm 400/300 in dezelfde verhouding; pc: 550). In het
	# debug-menu (tab Beeld) is het te wisselen.
	"max_enemies": 220,
	# ---- Switch-test 7, golf 3 (25-10, plan30, stap U1): sleutels voor het 30 fps-plan (stage 3 zonder sys-clk). Eigenaar = de groep
	# die de sleutel leest (tussen haakjes); die vraagt Quality.value(sleutel, pc-waarde) en krijgt zo de LOW_END-waarde, een stand uit
	# het debug-menu (tab Beeld, A/B op de Switch in één sessie) of op de pc zijn eigen pc-waarde (getrouw en bit-gelijk). Een sleutel
	# hier betekent niet dat de lezer al gebouwd is.
	# T tijdstap: natuurkunde-tikken per seconde. 50 = het origineel (en de standaard tot megakip kiest); 30 = de 30 Hz-stand (1 tik per beeld
	# bij een plafond van 30 fps; Bone en Bananarang doen dan ~20 % minder schade tot PE4 klaar is). Geldt vanaf de volgende run.
	"physics_hz": 50,
	# PE projectielen: de node (en het effect) van een projectiel hergebruiken in plaats van elk schot nieuw te bouwen en weg te gooien
	# (ST-1, bit-gelijk; pc-waarde false = zoals eerst)
	"proj_pool": true,
	# FX effecten: een effect zonder werk (klaar, niets te tekenen) blijft geparkeerd in plaats van elk beeld mee te doen (pc: false)
	"fx_park": true,
	# FX effecten, de andere drie FX1-sleutels (samenvoegen golf 3: unity_fx.gd las ze al met Quality.value(naam, low_end()), dus aan op
	# LOW_END; hier staan ze voor het debug-menu, het gedrag blijft gelijk; pc: false). fx_tokens (E2): boven het LOW_END-plafond (8)
	# geen instantie, alleen klank en een teken (verandert de --low-end-controlegetallen); fx_skip_empty (E5a): bij Particle Opacity 0
	# geen lege omzetting bouwen; fx_prewarm (E7): warmup.gd bouwt de hete effecten vooraf en UnityFx.MAX_POOL = 64
	"fx_tokens": true,
	"fx_skip_empty": true,
	"fx_prewarm": true,
	# D tekenopdrachten: losse kaartobjecten (MeshInstance3D onder Interactables, Objects, TileObjects) voorbij de mistgrens verbergen,
	# net als de samengevoegde brokken in static_batcher.gd (T2; pc: false)
	"fog_cull_objects": true,
	# D tekenopdrachten: de animatie van vijanden in zoveel fasegroepen per soort (anim_t0 bij de spawn afgerond op een raster; elke
	# vijand speelt nog steeds elk frame op de echte fps, alleen de fase tussen vijanden wordt afgerond, T3). 0 = uit (de pc en het
	# origineel: elke vijand zijn eigen begintijd); 4 en 8 zijn de keuzes van het debug-menu
	"anim_phase_groups": 4,
	# R meetpunten: de meetpunten sys_in/sys_out van perf_log.gd alleen in 1 op de zoveel tikken (pc: elke tik = 1; de logregels blijven)
	"perf_sample_every": 4,
	# ---- Switch-test 8 (25-10, snelle fixes Q1 en Q2 van de gevechtskern) [A] eigen keuzes, alleen LOW_END; de lezer vraagt
	# Quality.value(sleutel, pc-waarde).
	# Q1 klap op de speler: de bliksem van CombatFx.lightning (Electric Plug, Cactus zonder effect, Zap, wapens) en zijn flits
	# hergebruiken in plaats van elke keer twee nodes, twee materialen en een mesh te bouwen (combat_fx.gd; zelfde beeld en zelfde
	# toeval, dus bit-gelijk; pc: false = zoals eerst)
	"fx_bolt_pool": true,
	# Q2 crit-effecten: hoogstens zoveel CritEffect- en MegacritEffect-starts per natuurkunde-tik (enemy_damage_fx.gd); daarboven
	# alleen de klank, de schade en de crit zelf blijven (pc: 0 = geen plafond). Verandert de --low-end-controlegetallen.
	"crit_fx_per_tick": 3,
}

const PERF_LOG := preload("res://scripts/tools/perf_log.gd")

static var _checked := false
static var _low := false
static var _menu := false               # het hoofdmenu staat (menu_world.gd): menu_render_scale in plaats van render_scale
## Tijdelijke standen uit het debug-menu (EIGEN TOEVOEGING): sleutel -> waarde, gaat vóór LOW_END en de pc-waarde.
## Leeg = de gewone tabel. Sleutels naast LOW_END: menu_glow, menu_dof_near, dof_jitter, fps_cap en physics_steps (de laatste twee:
## zie apply_pacing; zonder stand beslissen Instellingen > Video en config.txt van de lader, dus geen regel in LOW_END).
static var overrides := {}
## De waarden van vóór de eerste tempo-stand (apply_pacing): max_fps, vsync-stand en max_physics_steps_per_frame.
static var _pacing_saved := {}


## Draait dit op zwakke hardware (zie boven)?
static func low_end() -> bool:
	if not _checked:
		_checked = true
		var args := OS.get_cmdline_user_args()
		if args.has("--no-low-end"):
			_low = false
		else:
			_low = args.has("--low-end") or OS.has_feature("switch_nx") or OS.has_feature("carafe") \
					or OS.has_feature("android")
	return _low


## De waarde uit LOW_END op zwakke hardware, anders de pc-waarde (een stand uit het debug-menu gaat voor).
static func value(key: String, pc_value: Variant) -> Variant:
	if not overrides.is_empty() and overrides.has(key):
		return overrides[key]
	if low_end() and LOW_END.has(key):
		return LOW_END[key]
	return pc_value


## Bij het opstarten (Settings._ready): de hoofdviewport, de scherptediepte en het prestatie-logboek.
static func apply_root(owner: Node) -> void:
	var args := OS.get_cmdline_user_args()
	var log_s := float(value("perf_log", 0.0))
	var i := args.find("--perf-log")
	if i >= 0:
		log_s = float(args[i + 1]) if i + 1 < args.size() and args[i + 1].is_valid_float() else 5.0
	if log_s > 0.0:
		var pl: Node = PERF_LOG.new()
		pl.name = "PerfLog"
		pl.set("interval", log_s)
		owner.add_child(pl)
	if not low_end():
		return
	print("[quality] low-end preset: renderer %s, %s" % [RenderingServer.get_current_rendering_method(), LOW_END])
	apply_viewport(owner.get_tree().root)
	apply_dof()


## De scherptediepte voor alle camera's (kwaliteit, vorm, jitter). Op de pc alleen met een stand uit het debug-menu.
static func apply_dof() -> void:
	if not low_end() and overrides.is_empty():
		return
	RenderingServer.camera_attributes_set_dof_blur_quality(int(value("dof_quality", pc_dof_quality())) as RenderingServer.DOFBlurQuality,
			bool(value("dof_jitter", false)))
	RenderingServer.camera_attributes_set_dof_blur_bokeh_shape(int(value("dof_shape", pc_dof_shape())) as RenderingServer.DOFBokehShape)


## De Godot-standaard van het project (pc): kwaliteit en vorm van de scherptediepte.
static func pc_dof_quality() -> int:
	return int(ProjectSettings.get_setting("rendering/camera/depth_of_field/depth_of_field_bokeh_quality", 1))


static func pc_dof_shape() -> int:
	return int(ProjectSettings.get_setting("rendering/camera/depth_of_field/depth_of_field_bokeh_shape", 1))


## De hoofdviewport (ook na Video > Anti Aliasing, Settings._apply_window): resolutie, LOD en AA. Op de pc alleen de
## 3D-schaal en alleen met een stand uit het debug-menu.
static func apply_viewport(vp: Viewport) -> void:
	if vp == null:
		return
	if not low_end():
		if not overrides.is_empty():
			vp.scaling_3d_scale = float(value("menu_render_scale" if _menu else "render_scale", 1.0))
		return
	vp.scaling_3d_scale = float(value("menu_render_scale" if _menu else "render_scale", 1.0))
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if LOW_END["scale_mode"] == "fsr" \
			else Viewport.SCALING_3D_MODE_BILINEAR
	vp.mesh_lod_threshold = float(LOW_END["mesh_lod_threshold"])
	if not bool(LOW_END["msaa"]):
		vp.msaa_3d = Viewport.MSAA_DISABLED
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED


## Het hoofdmenu komt of gaat (menu_world.gd _enter_tree/_exit_tree): de 3D-schaal van de hoofdviewport opnieuw.
static func set_menu(on: bool, vp: Viewport) -> void:
	_menu = on
	apply_viewport(vp)
	if on and vp != null and vp.is_inside_tree() and (low_end() or not overrides.is_empty()):
		# de menucamera bestaat pas na menu_world._ready: een beeld later de stand voor wazig-dichtbij
		vp.get_tree().process_frame.connect(func() -> void: apply_menu_camera(vp), CONNECT_ONE_SHOT)


## Voor elke omgeving (na de instellingen Bloom en Ambient Occlusion): op zwakke hardware wat de tabel uitzet.
static func apply_env(env: Environment) -> void:
	if env == null or (not low_end() and overrides.is_empty()):
		return
	if not bool(value("ssao", true)):
		env.ssao_enabled = false
	if not bool(value("glow", true)):
		env.glow_enabled = false
	elif _menu and not bool(value("menu_glow", true)):
		env.glow_enabled = false


## De camera van het hoofdmenu (menu_world.gd): wazig dichtbij aan of uit (sleutel menu_dof_near; zonder stand niets).
static func apply_menu_camera(vp: Viewport) -> void:
	if vp == null or not is_instance_valid(vp) or not _menu:
		return
	var near: Variant = value("menu_dof_near", null)
	var cam := vp.get_camera_3d()
	if near == null or cam == null or not (cam.attributes is CameraAttributesPractical):
		return
	(cam.attributes as CameraAttributesPractical).dof_blur_near_enabled = bool(near)


## Debug-menu: een stand zetten en meteen toepassen (viewport, scherptediepte, omgeving en camera van de huidige scène).
static func set_override(key: String, v: Variant, tree: SceneTree) -> void:
	overrides[key] = v
	reapply(tree)
	if key == "fps_cap" or key == "physics_steps":
		apply_pacing()


## Beeldplafond en tikken per beeld uit het debug-menu (stap U1, alleen als overrides ze bevatten; anders doet dit niets):
##  - "fps_cap": 30 = vsync aan en Engine.max_fps 30 (hetzelfde als Instellingen > Video > VSync "Half"); 0 = uit: geen plafond van
##    ons (Engine.max_fps 0, de vsync-stand van vóór de eerste stand).
##  - "physics_steps": Engine.max_physics_steps_per_frame (1..16; de lader zet hem uit config.txt, standaard 4).
## De waarden van vóór de eerste stand worden bewaard en komen terug bij clear_overrides (restore_pacing). Instellingen schrijft
## Engine.max_fps opnieuw bij elke wijziging van VSync of FPS Limit (settings._apply_window): wie de stand dan vast wil houden,
## roept dit aan het eind van die functie aan (geen kosten zonder stand).
static func apply_pacing() -> void:
	if not overrides.has("fps_cap") and not overrides.has("physics_steps"):
		return
	if _pacing_saved.is_empty():
		_pacing_saved = {"max_fps": Engine.max_fps, "vsync": int(DisplayServer.window_get_vsync_mode()),
				"steps": Engine.max_physics_steps_per_frame}
	if overrides.has("fps_cap"):
		if int(overrides["fps_cap"]) > 0:
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
			Engine.max_fps = int(overrides["fps_cap"])
		else:
			DisplayServer.window_set_vsync_mode(int(_pacing_saved["vsync"]) as DisplayServer.VSyncMode)
			Engine.max_fps = 0
	if overrides.has("physics_steps"):
		Engine.max_physics_steps_per_frame = clampi(int(overrides["physics_steps"]), 1, 16)


## Terug naar de waarden van vóór de tempo-standen; alleen wat een stand veranderde (clear_overrides roept dit aan vóór het wissen).
static func restore_pacing() -> void:
	if _pacing_saved.is_empty():
		return
	if overrides.has("fps_cap"):
		DisplayServer.window_set_vsync_mode(int(_pacing_saved["vsync"]) as DisplayServer.VSyncMode)
		Engine.max_fps = int(_pacing_saved["max_fps"])
	if overrides.has("physics_steps"):
		Engine.max_physics_steps_per_frame = int(_pacing_saved["steps"])
	_pacing_saved = {}


static func clear_overrides(tree: SceneTree) -> void:
	var had_glow := overrides.has("menu_glow") or overrides.has("glow")
	var had_near := overrides.has("menu_dof_near")
	restore_pacing()
	overrides.clear()
	if not low_end():
		# pc: terug naar de standaard van het project (zonder stand doen de apply-functies niets)
		var vp := tree.root if tree else null
		if vp:
			vp.scaling_3d_scale = 1.0
		RenderingServer.camera_attributes_set_dof_blur_quality(pc_dof_quality() as RenderingServer.DOFBlurQuality, false)
		RenderingServer.camera_attributes_set_dof_blur_bokeh_shape(pc_dof_shape() as RenderingServer.DOFBokehShape)
	reapply(tree)
	if tree == null or tree.current_scene == null:
		return
	if had_glow:
		var settings: Node = tree.root.get_node_or_null("Settings")
		if settings and settings.has_method("_apply_stage"):
			settings.call("_apply_stage")    # gloed volgens Bloom (Settings) en dan de tabel
	if had_near:
		var cam := tree.root.get_camera_3d()
		if cam and cam.attributes is CameraAttributesPractical and _menu:
			(cam.attributes as CameraAttributesPractical).dof_blur_near_enabled = true    # menu_world.gd zet hem aan


static func reapply(tree: SceneTree) -> void:
	if tree == null:
		return
	apply_viewport(tree.root)
	apply_dof()
	if tree.current_scene:
		for we in tree.current_scene.find_children("*", "WorldEnvironment", true, false):
			var env: Environment = (we as WorldEnvironment).environment
			if env == null:
				continue
			if overrides.has("menu_glow") and _menu:
				env.glow_enabled = bool(overrides["menu_glow"])
			apply_env(env)
	apply_menu_camera(tree.root)
