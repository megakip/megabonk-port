extends Control
## Het effect bij het shrinevenster: GameUI/Particles_UI/Encounter (EncounterUi.particles: aan bij Open, uit bij OnClose)
## [B] C/EncounterUi.c, _hierarchy/level2/GameUI. In die UIParticle staan CrystalBlueFountain (met Sparks en EndSparkle;
## Sparkle staat uit) en TreasureCircleRays [B].
##   CrystalBlueFountain = de runen: atlas02 rij 11, startbeeld willekeurig 0 .. 0,28 (de eerste 9 tekens), 20 per s
##     deeltjestijd x simulationSpeed 1,5, leven 3-8, kleur willekeurig wit / grijs / paars x _ExtraGlow 2,5, geen prewarm.
##     crystal_fountain.gd met de instellingen uit de export [B]; telt zoals het origineel: 0 / 3 / 9 / 21 runen op
##     a004 / a014 / a034 / a074 [M] psdump re/meter scenario shrine_ps. Sparks: lus met prewarm (30 vonkjes op a074).
##     Elke rune is op het scherm ~70 px (16 texels x 4,4 px), ook als de startgrootte 0,33 of 0,50 is: de renderer begrenst
##     de maat (maxParticleSize 1,0) [M] shrine_a074 (9 runen: 67-72 px; psdump-grootte x 200 x 2 zou 110-200 px geven).
##     psdump-plekken van dit systeem: x 2 = px vanaf linksonder (midden = 480, 270) [M].
##   TreasureCircleRays (paars, 35 per s, schaal 2537): niet getekend. In het echte spel zijn ze niet te zien [M] (megakips
##     schermafbeelding van het origineel, 17-10: runen rond het venster, geen stralen, ook niet naast de vensters),
##     terwijl het systeem wel loopt (psdump: 30 stralen op a074). Ze staan als enige UI-stralen op z = 916 (Levelup en de
##     kist: z = 0) [B]; waarschijnlijk valt dat buiten het dieptebereik van het Overlay-canvas [A]. MbMeter tekent de
##     canvassen met een eigen camera (ruimte voor +-2000) en toont ze daarom wel, en vóór alles (beeld_shrine) [M].
## Particles_UI staat in GameUI vóór de HUD en EncounterWindows: de runen liggen achter de HUD en de vensters [B]; zo ook
## op megakips schermafbeelding (runen achter de itembalk en het Stats-venster) [M]. ui_root.gd hangt dit in laag 9.

const CRYSTAL_FOUNTAIN := preload("res://scripts/ui/crystal_fountain.gd")
const FOUNTAIN_NODE := "GameUI/Particles_UI/Encounter/Particles/CrystalBlueFountain"
const RUNE_PX := 70.0                    # begrensde maat van een rune op het scherm (1080p) [M] shrine_a074

var _fountain: CRYSTAL_FOUNTAIN


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	process_mode = Node.PROCESS_MODE_ALWAYS
	_fountain = CRYSTAL_FOUNTAIN.new()
	_fountain.position = Vector2(960, 540)
	_fountain.use_unity(FOUNTAIN_NODE)
	_fountain.max_px = RUNE_PX
	add_child(_fountain)
	visible = false


func play() -> void:
	visible = true
	_fountain.restart()
	_fountain.emitting = true


func stop() -> void:
	visible = false
	_fountain.emitting = false


## Voor de meter / tests: de levende deeltjes als psdump (crystal_fountain.gd dump()).
func dump() -> Dictionary:
	return _fountain.dump()
