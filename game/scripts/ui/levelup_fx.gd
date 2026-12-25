extends Control
## Het level-up-effect over het scherm (GameUI/Particles_UI/Levelup: UIParticle met TreasureCircleRays en
## CrystalBlueFountain, beide in een lus zolang het venster open is) [B] (level2, ParticleSystem-instellingen):
##   TreasureCircleRays: de echte instellingen uit de effect-export via screen_rays.gd (echte modus, zoals de grote
##     stralen van het kistvenster): 35 per seconde deeltjestijd, leven 1,0 bij simulationSpeed 0,5 (2 s echt), looping
##     met prewarm, startkleur (1; 0,80; 0,41), BasicGlowUI x 3, ScaleOnAwake [B]; schaal 2537 = de transform van het
##     systeem [B] _hierarchy/level2/GameUI (UIParticle Levelup @13671 heeft m_Scale3D 2, maar met die x 2 werden de
##     stralen 2-3 keer te breed; het origineel: 60-140 px breed [M] beeld_levelup lvl_venster_030). Het verloop van
##     atlas01 vak (14, 3) loopt langs de straal (helder in het midden) [M] RenderDoc kist_rd180.
##     RotateObject draait niet: MyTime staat stil tijdens het venster [B]. Vroeger een eigen shader (~24 even verdeelde
##     stralen, elke 0,3 s nieuw en draaiend): te druk naast het origineel [M] spel_levelup2 / megakip 17-10.
##   CrystalBlueFountain (+ Sparkle, Sparks): crystal_fountain.gd, de Unity-instellingen uit de export en gemeten tegen
##     psdump van het origineel (re/meter scenario lvl_ps) [B]/[M].

const SCREEN_RAYS := preload("res://scripts/ui/screen_rays.gd")
const CRYSTAL_FOUNTAIN := preload("res://scripts/ui/crystal_fountain.gd")
const RAYS_NODE := "GameUI/Particles_UI/Levelup/Particles/TreasureCircleRays"
const RAYS_SCALE := 2537.0          # transform-schaal [B]; x 2 (UIParticle) gaf 2-3 keer te brede stralen [M] beeld_levelup
const RAYS_RATE := 35.0             # per seconde deeltjestijd [B] export (emission rate)
const RAYS_LIFE := 1.0              # deeltjestijd [B]

var _rays: SCREEN_RAYS
var _fountain: CRYSTAL_FOUNTAIN


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rays = SCREEN_RAYS.new()
	add_child(_rays)                    # eerst in de boom: _ready van screen_rays zet een eigen materiaal
	_rays.use_unity(RAYS_NODE, RAYS_SCALE, RAYS_RATE)
	# screen_rays.gd tekent het verloop nog over de breedte (UV.x); in het origineel loopt het langs de straal (Stretch:
	# textuur-u langs de snelheid) [M] RenderDoc kist_rd180 -> hier dezelfde shader met UV.y (van het midden naar buiten)
	var m := _rays.material as ShaderMaterial
	if m and m.shader:
		var sh := Shader.new()
		sh.code = m.shader.code.replace("UV.x * 32.0", "UV.y * 32.0")
		m.shader = sh
	# CrystalBlueFountain met Sparkle en Sparks: eigen simulatie met de Unity-regels, gemeten tegen psdump [B]/[M]
	# (crystal_fountain.gd). Vroeger een CPUParticles2D op het oog afgesteld: ring 2 x te klein, kristallen 0,75 x te klein,
	# geen vonkjes [M] lvl_ps.
	_fountain = CRYSTAL_FOUNTAIN.new()
	_fountain.position = Vector2(960, 540)
	add_child(_fountain)
	# LOW_END/Switch: de prewarm van Sparks hier al (het venster wordt vooraf gebouwd, ui_root late bouw), niet bij elke
	# opening (19-10) [A]; de pc doet bij elke opening een echte prewarm (crystal_fountain.gd restart)
	if CRYSTAL_FOUNTAIN.cached_prewarm():
		_fountain.prewarm_sparks()
	# volgorde van de UIParticle (Levelup/Particles: CrystalBlueFountain, dan TreasureCircleRays) [B]: de stralen liggen over de
	# kristallen en verbergen de jonge kristallen in het midden [M] beeld_levelup (44 kristallen na 0,5 s)
	move_child(_rays, get_child_count() - 1)
	visible = false


func play() -> void:
	visible = true
	# looping + prewarm: het systeem draait al een heel leven; ScaleOnAwake laat het geheel opengroeien [B]
	_rays.rate = RAYS_RATE
	_rays.lifetime = RAYS_LIFE
	_rays.max_rays = int(RAYS_RATE * RAYS_LIFE) + 5
	_rays.prewarm()
	_rays.restart_scale()
	_rays.emitting = true
	_fountain.restart()
	_fountain.emitting = true


func stop() -> void:
	visible = false
	_rays.emitting = false
	_fountain.emitting = false
