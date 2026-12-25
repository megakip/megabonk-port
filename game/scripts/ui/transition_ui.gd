extends CanvasLayer
## Schermovergang tussen scènes (TransitionUI, C/_global/TransitionUI.c) [B]:
## DoTransition(actie, 0,5, 0,5): overlay in transitionTime 0,5 s naar zwart (CrossFadeAlpha, speltijd),
## daarna nog delay 0,5 s zwart, dan de actie (de scène LoadingScreen laden), en EndTransition: in fadeInTime 1,0 s
## terug naar doorzichtig. Bij het portaal komt dit na DoLoadNextStage (2,0 s): van portaal tot laadscherm 3,0 s,
## gemeten in het origineel (re/meter, scenario route_t2: 3,02 s).

const TRANSITION_TIME := 0.5
const DELAY := 0.5
const FADE_IN_TIME := 1.0

var _rect: ColorRect
var _tween: Tween = null


func _ready() -> void:
	layer = 120
	process_mode = Node.PROCESS_MODE_PAUSABLE   # WaitForSeconds en CrossFadeAlpha lopen op speltijd
	_rect = ColorRect.new()
	_rect.color = Color.BLACK
	_rect.modulate.a = 0.0
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_rect)


func is_transitioning() -> bool:
	return _tween != null and _tween.is_running()


## StartTransition(actie): de actie komt na 1,0 s (zwart); daarna 1,0 s terugvervagen.
## while_paused: ook lopen als de boom gepauzeerd is (na de dood: MyTime.pause). In het origineel pauzeert MyTime de
## UI-klokken niet, dus loopt de overgang dan gewoon door [A].
func start(action: Callable, while_paused := false) -> void:
	if _tween:
		_tween.kill()
	_tween = create_tween()
	if while_paused:
		_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_tween.tween_property(_rect, "modulate:a", 1.0, TRANSITION_TIME)
	_tween.tween_interval(DELAY)
	_tween.tween_callback(action)
	_tween.tween_property(_rect, "modulate:a", 0.0, FADE_IN_TIME)
