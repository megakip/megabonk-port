## Controller confirm and back in the menus (fix for the Switch report "D-pad works, A does nothing", 17-10-2026).
##
## Godot 4.7's built-in ui_accept is only Enter / Keypad Enter / Space and ui_cancel only Escape
## (core/input/input_map.cpp, InputMap::get_builtins); ui_up/down/left/right do have the D-pad. project.godot does not
## override ui_accept/ui_cancel, so a controller could move the focus but never press a button: the menus press on
## ev.is_action_pressed("ui_accept") (unity_ui.gd hook_button, settings_window.gd) and BaseButton does the same.
## The same was true on PC with any gamepad.
##
## This autoload adds pad A (JOY_BUTTON_A, the bottom face button; the Switch loader sends the Switch A button as
## this one) to ui_accept and pad B (JOY_BUTTON_B) to ui_cancel, for every pad (device -1), on every platform.
## Settings (settings.gd) only rebinds the gameplay actions, so ui_* stay as set here.
## Test: scripts/tools/test_pad_accept.gd.
##
## Menu navigation like the original's EventSystem (Switch report 18-10-2026, items 1.2, 1.8 and 1.9):
##  - Hold to repeat (1.2). The original moves the selection with Rewired's RewiredStandaloneInputModule:
##    m_RepeatDelay 0.4 s and m_InputActionsPerSecond 16 (level1#8687, data/_components/RewiredStandaloneInputModule)
##    [B]; SendMoveEventToSelectedObject moves at once, again after the delay, then every 1/16 s [B]. Godot sends no
##    echo for pad buttons or sticks, so a held D-pad moved one step. While a pad holds ui_up/down/left/right and a
##    control has the focus, this node pushes echo presses of that action into the viewport on that schedule: a copy
##    of the action's key event with echo = true (an InputEventAction if it has none). Whatever accepts keyboard echo
##    repeats (focus navigation, the left/right values in settings_window.gd); handlers that ignore echo (plain
##    is_action_pressed, key rebinding) do not, the same as for a held arrow key.
##  - Lost focus (1.8, 3.4/3.5). A focused control that gets hidden loses the focus and Godot ignores ui_* without a
##    focus owner, so the pad was dead until a touch or click focused something again. Modelled on Window.Update [B]:
##    0.5 s without a focused control, a direction, ui_accept or ui_cancel focuses the visible start button (group
##    START_GROUP, main_menu.gd puts B_Play in it), else the most recently focused control that is still visible (a
##    short history) [A], else the last visible control that takes the focus on the top canvas layer (Window.Update
##    ends on the last active button of allButtons [B]). The history step is our own: Window.Update itself picks
##    startBtn first (for W_Unlocks B_Char) and never savedBtn. top_focusable skips 3D subtrees, and in a run the whole
##    UI hangs under Stage / FinalBoss (Node3D), so there it finds nothing: in a run only the history works (pause
##    menu, death screen), without the layer check [A]. In the menus a history control only counts on the layer of
##    top_focusable. That press only selects; ui_cancel still goes on (BackEscape works without a selection). Not
##    while the mouse is captured.
##    Popups give the focus back themselves where the original does (unlocks_window.gd _on_purchased_closed, 3.4/3.5).
##  - Spatial navigation (1.9). The original's buttons use Navigation mode Automatic (Button m_Navigation.m_Mode 3,
##    e.g. B_Settings level1#9548) [B]: Selectable.FindSelectable takes the middle of this button's edge in the pressed
##    direction and picks the selectable whose centre has the highest dot(dir, v) / |v|^2 with dot > 0 [A] (Unity's
##    open UGUI source; UnityEngine.UI is not in re/code). With only PLAY in the middle column (new save),
##    down on PLAY therefore goes to Exit, not Settings: check against the original (meter uiselect). Godot's own
##    guess accepts any control whose far edge sticks out past this one's, so right on B_Language (198 wide) went to
##    the wider B_Discord below it instead of to PLAY. Before the GUI handles a direction, this node sets that focus
##    neighbour of the focused control with find_selectable(). Neighbours set by the game itself (settings, quests,
##    shop, unlocks) stay; only empty ones and ones this node set before (meta NAV_META) are filled in. A neighbour
##    NodePath(".") = "nothing that way" (Unity Explicit navigation with null), so the focus stays.
##  - Tabs on the shoulders (Switch test 4, item g). ControllerShoulderTabs reads Rewired UIShoulderLeft = LB + LT and
##    UIShoulderRight = RB + RT (Gamepad Template elements 10+11 and 12+13) [B]. _init adds the actions ui_tab_prev
##    (LB button + LT axis) and ui_tab_next (RB + RT); the triggers are axes (deadzone 0.5; the Switch loader sends ZL/ZR
##    as axis 4/5 with 0 or 1). Windows read Input.is_action_just_pressed in _process: Godot does the edge, so an analog
##    trigger counts once per press [M]. Also used by character_select.gd for the skins (own addition).
## Test: scripts/tools/test_pad_nav.gd, test_pad_tabs.gd.
extends Node

const DIRS: Array[StringName] = [&"ui_up", &"ui_down", &"ui_left", &"ui_right"]
const DIR_VEC := {&"ui_up": Vector2.UP, &"ui_down": Vector2.DOWN, &"ui_left": Vector2.LEFT, &"ui_right": Vector2.RIGHT}
const DIR_SIDE := {&"ui_up": SIDE_TOP, &"ui_down": SIDE_BOTTOM, &"ui_left": SIDE_LEFT, &"ui_right": SIDE_RIGHT}
const REPEAT_DELAY := 0.4              # m_RepeatDelay [B]
const REPEAT_RATE := 16.0              # m_InputActionsPerSecond [B]
const NO_FOCUS_WAIT := 0.5             # Window.Update: nothing until 0.5 s after the last selected button [B]
const START_GROUP := &"pad_start_button"
const NAV_META := &"_pad_nav"          # side -> NodePath of the neighbours this node set
const HISTORY := 16                    # remembered focus owners (newest first)
const TAB_PREV := &"ui_tab_prev"       # UIShoulderLeft = LB + LT [B]
const TAB_NEXT := &"ui_tab_next"       # UIShoulderRight = RB + RT [B]
const TRIGGER_DEADZONE := 0.5          # a trigger counts as pressed from half way [A] (Rewired button threshold)

var _pads := {}                        # devices that sent a pad event or are connected
var _held: StringName = &""            # direction a pad holds
var _next_repeat := 0.0
var _had_focus_at := -1000.0           # last time (s) a visible control had the focus
var _history: Array[WeakRef] = []     # recently focused controls, newest first
var _axis_dir := {}                    # Vector2i(device, axis) -> direction: a stick counts once per direction


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_pad_button(&"ui_accept", JOY_BUTTON_A)
	add_pad_button(&"ui_cancel", JOY_BUTTON_B)
	add_shoulder_action(TAB_PREV, JOY_BUTTON_LEFT_SHOULDER, JOY_AXIS_TRIGGER_LEFT)
	add_shoulder_action(TAB_NEXT, JOY_BUTTON_RIGHT_SHOULDER, JOY_AXIS_TRIGGER_RIGHT)


func _ready() -> void:
	for d in Input.get_connected_joypads():
		_pads[d] = true
	Input.joy_connection_changed.connect(func(d: int, connected: bool) -> void:
		if connected:
			_pads[d] = true)
	get_viewport().gui_focus_changed.connect(_remember)


func _input(ev: InputEvent) -> void:
	if ev is InputEventJoypadButton or ev is InputEventJoypadMotion:
		_pads[ev.device] = true
	var dir := _dir_of(ev)
	var cancel := ev.is_action_pressed(&"ui_cancel")
	if dir == &"" and not cancel and not ev.is_action_pressed(&"ui_accept"):
		return
	var f := _focus()
	if f == null:
		if not ev.is_echo() and _restore_focus() and not cancel:
			get_viewport().set_input_as_handled()
		return
	if dir != &"":
		_set_neighbor(f, dir)


## A pad event that another node swallowed before this autoload saw it (main_menu.gd while the screen is held black):
## only remember the pad and the stick direction, so the next push of the stick counts [A]. No navigation.
func note_event(ev: InputEvent) -> void:
	if ev is InputEventJoypadButton or ev is InputEventJoypadMotion:
		_pads[ev.device] = true
	if ev is InputEventJoypadMotion:
		_dir_of(ev)


func _process(_delta: float) -> void:
	var now := _now()
	var f := _focus()
	if f:
		_had_focus_at = now
	var d := _pad_dir()
	if d != _held:
		_held = d
		_next_repeat = now + REPEAT_DELAY
		return
	if d == &"" or now < _next_repeat:
		return
	_next_repeat = now + 1.0 / REPEAT_RATE
	if f == null:
		_restore_focus()               # Window.Update: a held direction also brings the start button back [B]
		return
	_push_echo(d)


## Unity's Selectable.FindSelectable for Navigation Automatic [A]: from the middle of the edge of `from` in `dir`
## (GetPointOnRectEdge) to the centre of every visible control that takes the focus, under the same root control as
## Godot's own search; the highest dot(dir, v) / |v|^2 with dot > 0 wins. null = nothing that way.
static func find_selectable(from: Control, dir: Vector2) -> Control:
	var base: Control = from
	while base.get_parent() is Control:
		base = base.get_parent() as Control
	var r := from.get_global_rect()
	var pos := r.get_center() + r.size * 0.5 * dir
	var best: Control = null
	var best_score := 0.0
	var stack: Array[Control] = [base]
	while not stack.is_empty():
		var c: Control = stack.pop_back()
		if not c.visible:
			continue
		if c != from and c.get_focus_mode_with_override() == Control.FOCUS_ALL and not c.is_ancestor_of(from):
			var v := c.get_global_rect().get_center() - pos
			var dot := dir.dot(v)
			if dot > 0.0 and dot / v.length_squared() > best_score:
				best_score = dot / v.length_squared()
				best = c
		for ch in c.get_children():
			if ch is Control:
				stack.push_back(ch)
	return best


## The visible start button of the top screen (group START_GROUP; the highest canvas layer, then the last in the tree).
static func start_button(tree: SceneTree) -> Control:
	var best: Control = null
	var best_layer := -(1 << 30)
	for n in tree.get_nodes_in_group(START_GROUP):
		var c := n as Control
		if c == null or not c.is_visible_in_tree() or c.get_focus_mode_with_override() != Control.FOCUS_ALL:
			continue
		var cl := c.get_canvas_layer_node()
		var layer := cl.layer if cl else 0
		if layer >= best_layer:
			best_layer = layer
			best = c
	return best


func _focus() -> Control:
	var f := get_viewport().gui_get_focus_owner()
	return f if f and f.is_visible_in_tree() else null


## The direction this event presses for the GUI; a stick only on the event that turns it to a new direction.
func _dir_of(ev: InputEvent) -> StringName:
	var d: StringName = &""
	for a in DIRS:
		if ev.is_action_pressed(a, true, true):
			d = a
			break
	if ev is InputEventJoypadMotion:
		var key := Vector2i(ev.device, (ev as InputEventJoypadMotion).axis)
		var was: StringName = _axis_dir.get(key, &"")
		_axis_dir[key] = d
		if d == was:
			return &""
	return d


func _remember(c: Control) -> void:
	for i in range(_history.size() - 1, -1, -1):
		var o: Object = _history[i].get_ref()
		if o == null or o == c:
			_history.remove_at(i)
	_history.push_front(weakref(c))
	if _history.size() > HISTORY:
		_history.resize(HISTORY)


func _restore_focus() -> bool:
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or _now() - _had_focus_at < NO_FOCUS_WAIT:
		return false
	var c := start_button(get_tree())                # Window.Update: startBtn first [B]
	if c == null:
		var top := top_focusable(get_tree())        # null in a run (the stage UI hangs under a Node3D)
		for w in _history:                          # own step: the newest still visible focus owner [A]
			var h := w.get_ref() as Control
			if _can_focus(h) and (top == null or _layer_of(h) == _layer_of(top)):
				c = h
				break
		if c == null:
			c = top                                 # else the last active button of allButtons [B]
	if c == null:
		return false
	c.grab_focus()
	return true


## The last visible control that takes the focus on the highest canvas layer (tree order; 3D subtrees skipped, so
## nothing under Stage / FinalBoss: cheap while a pad steers the player, see _process).
static func top_focusable(tree: SceneTree) -> Control:
	var best: Control = null
	var best_layer := -(1 << 30)
	var stack: Array[Node] = [tree.root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Node3D:
			continue
		if n is CanvasItem and not (n as CanvasItem).visible:
			continue
		if n is CanvasLayer and not (n as CanvasLayer).visible:
			continue
		var c := n as Control
		if c and _can_focus(c):
			var layer := _layer_of(c)
			if layer >= best_layer:
				best_layer = layer
				best = c
		for i in range(n.get_child_count() - 1, -1, -1):
			stack.push_back(n.get_child(i))
	return best


static func _can_focus(c: Control) -> bool:
	return (c != null and is_instance_valid(c) and not c.is_queued_for_deletion() and c.is_visible_in_tree()
			and c.get_focus_mode_with_override() == Control.FOCUS_ALL)


static func _layer_of(c: Control) -> int:
	var cl := c.get_canvas_layer_node()
	return cl.layer if cl else 0


func _set_neighbor(f: Control, dir: StringName) -> void:
	var side: Side = DIR_SIDE[dir]
	var cur := f.get_focus_neighbor(side)
	var mine: Dictionary = f.get_meta(NAV_META, {})
	if not cur.is_empty() and mine.get(side, NodePath()) != cur:
		return
	var t := find_selectable(f, DIR_VEC[dir])
	var p := f.get_path_to(t) if t else NodePath(".")
	f.set_focus_neighbor(side, p)
	mine[side] = p
	f.set_meta(NAV_META, mine)


## The direction a pad holds now (D-pad buttons and stick axes of ui_*, read from Input), "" if none.
func _pad_dir() -> StringName:
	if _pads.is_empty():
		return &""
	if _held != &"" and _pad_holds(_held):
		return _held
	for a in DIRS:
		if _pad_holds(a):
			return a
	return &""


func _pad_holds(action: StringName) -> bool:
	var dz := InputMap.action_get_deadzone(action)
	for e in InputMap.action_get_events(action):
		for dev in _pads:
			if e.device >= 0 and e.device != dev:
				continue
			if e is InputEventJoypadButton:
				if Input.is_joy_button_pressed(dev, (e as InputEventJoypadButton).button_index):
					return true
			elif e is InputEventJoypadMotion:
				var m := e as InputEventJoypadMotion
				var v := Input.get_joy_axis(dev, m.axis)
				if absf(v) >= dz and signf(v) == signf(m.axis_value):
					return true
	return false


func _push_echo(action: StringName) -> void:
	var ev: InputEvent = null
	for e in InputMap.action_get_events(action):
		if e is InputEventKey:
			var k := e.duplicate() as InputEventKey
			k.pressed = true
			k.echo = true
			ev = k
			break
	if ev == null:
		var a := InputEventAction.new()
		a.action = action
		a.pressed = true
		ev = a
	get_viewport().push_input(ev)


static func _now() -> float:
	return Time.get_ticks_usec() / 1000000.0


## Adds `button` to `action` unless the action already has that pad button.
static func add_pad_button(action: StringName, button: JoyButton) -> void:
	if not InputMap.has_action(action):
		return
	for e in InputMap.action_get_events(action):
		if e is InputEventJoypadButton and (e as InputEventJoypadButton).button_index == button:
			return
	var ev := InputEventJoypadButton.new()
	ev.device = -1
	ev.button_index = button
	InputMap.action_add_event(action, ev)


## Creates `action` (if missing) with a shoulder button and a trigger axis (positive half) for every pad.
static func add_shoulder_action(action: StringName, button: JoyButton, trigger: JoyAxis) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, TRIGGER_DEADZONE)
	add_pad_button(action, button)
	for e in InputMap.action_get_events(action):
		if e is InputEventJoypadMotion and (e as InputEventJoypadMotion).axis == trigger:
			return
	var m := InputEventJoypadMotion.new()
	m.device = -1
	m.axis = trigger
	m.axis_value = 1.0
	InputMap.action_add_event(action, m)
