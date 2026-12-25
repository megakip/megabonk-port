extends RefCounted
## Speelt een Unity-AnimatorController uit de export (res://data/_unity/AnimatorController/<naam>.json) af op een
## Godot-AnimationPlayer: states met hun clip en snelheid, AnyState- en gewone overgangen met voorwaarden op de
## parameters, exit time, duur (vast of genormaliseerd) en offset. Eén laag, één clip per state (zo zijn alle
## spelers-controllers). Clip-lengte, lus en events uit res://data/_unity/AnimationClip/<clip>.json. [B]
## Gecontroleerd tegen het origineel (meter/out/anim_<naam>/anim.csv, vergelijk_anim.ps1): alle 21 personages binnen
## 1 beeld (docs/11 §11b).

const ROOT := "res://data/_unity/"
const CLIP_EULER := preload("res://scripts/core/clip_euler.gd")
# AnimatorConditionMode [B]
const IF := 1
const IF_NOT := 2
const GREATER := 3
const LESS := 4
const EQUALS := 6
const NOT_EQUAL := 7

var anim: AnimationPlayer
var controller := ""
var states: Array = []          # {name, clip, speed, len, loop, events, transitions}
var any_transitions: Array = []
var names := {}                 # hash -> naam (m_TOS)
var param_hash := {}            # naam -> hash
var params := {}                # hash -> waarde
var cur := 0                    # huidige state
var frame_src := -1             # state aan het begin van de laatste update (voor events als die state in die update eindigt)
var frame_src_norm := 0.0       # tot waar die state in die update kwam (genormaliseerd)
var cur_time := 0.0             # seconden in de huidige state (met de state-snelheid)
var next := -1                  # doel van de lopende overgang, -1 = geen
var next_time := 0.0
var tr_time := 0.0
var tr_dur := 0.0
var tr_interrupt := 0
var tr_active: Dictionary = {}    # de lopende overgang
var enabled := true
var _overshoot := 0.0             # seconden van dit beeld na het exit-punt (_pick -> _start)
var entry_norm := -1.0            # begin (genormaliseerd) van de state die in de laatste update direct (duur 0) begon; -1 = geen
var active_nodes: Array = []      # [[node, prefab-stand], ...] die een clip aan- en uitzet (clip_euler.fix_active)


## Laadt de controller en zet de standaard-state. false als de controller of zijn clips ontbreken.
func setup(player: AnimationPlayer, controller_name: String) -> bool:
	anim = player
	controller = controller_name
	var j: Variant = Data.load_json(ROOT + "AnimatorController/" + controller_name + ".json")
	if not (j is Dictionary):
		return false
	for e in j.get("m_TOS", []):
		names[_h(e[0])] = str(e[1])
	var c: Dictionary = j.get("m_Controller", {})
	for v in c.get("m_Values", {}).get("data", {}).get("m_ValueArray", []):
		var h := _h(v.get("m_ID", 0))
		param_hash[str(names.get(h, ""))] = h
		params[h] = false if int(v.get("m_Type", 4)) in [4, 9] else 0.0
	var clip_refs: Array = j.get("m_AnimationClips", [])
	var sms: Array = c.get("m_StateMachineArray", [])
	if sms.is_empty():
		return false
	var sm: Dictionary = sms[0].get("data", {})
	for s in sm.get("m_StateConstantArray", []):
		var d: Dictionary = s.get("data", {})
		var clip := ""
		var clip_ref := ""
		var bts: Array = d.get("m_BlendTreeConstantArray", [])
		if not bts.is_empty():
			var nodes: Array = bts[0].get("data", {}).get("m_NodeArray", [])
			if not nodes.is_empty():
				var ci := int(nodes[0].get("data", {}).get("m_ClipID", -1))
				if ci >= 0 and ci < clip_refs.size():
					clip_ref = str(clip_refs[ci])
					clip = Data.ref_name(clip_ref)
		var info := _clip_info(clip, clip_ref)
		states.append({
			"name": str(names.get(_h(d.get("m_NameID", 0)), "?")),
			"clip": clip,
			"ref": clip_ref,
			"speed": float(d.get("m_Speed", 1.0)),
			"len": info.len,
			"loop": info.loop,
			"events": info.events,
			"transitions": _transitions(d.get("m_TransitionConstantArray", [])),
		})
	any_transitions = _transitions(sm.get("m_AnyStateTransitionConstantArray", []))
	_prepare_clips()
	cur = clampi(int(sm.get("m_DefaultState", 0)), 0, maxi(states.size() - 1, 0))
	if states.is_empty():
		return false
	_play(cur, 0.0, 0.0)
	return true


func set_bool(param: String, v: bool) -> void:
	if param_hash.has(param):
		params[param_hash[param]] = v


func has_param(param: String) -> bool:
	return param_hash.has(param)


func state_name() -> String:
	return str(states[cur].name) if cur < states.size() else ""


func state_clip() -> String:
	return str(states[cur].clip) if cur < states.size() else ""


func state_events() -> Array:
	return states[cur].events if cur < states.size() else []


func state_name_of(i: int) -> String:
	return str(states[i].name) if i >= 0 and i < states.size() else ""


func state_clip_of(i: int) -> String:
	return str(states[i].clip) if i >= 0 and i < states.size() else ""


func state_events_of(i: int) -> Array:
	return states[i].events if i >= 0 and i < states.size() else []


## Genormaliseerde tijd van de huidige state (0..1 per lus, loopt door boven 1).
func normalized_time() -> float:
	return cur_time / maxf(float(states[cur].len), 0.0001) if cur < states.size() else 0.0


## Animator-update (per beeld, met de geschaalde tijd). Eerst de tijd verder, dan de overgangen.
func update(delta: float) -> void:
	if not enabled or states.is_empty():
		return
	entry_norm = -1.0
	var spd := float(states[cur].speed)
	var prev_norm := normalized_time()
	cur_time += delta * spd
	frame_src = cur
	frame_src_norm = normalized_time()
	if next >= 0:
		next_time += delta * float(states[next].speed)
		tr_time += delta
		# klaar: dit beeld geen onderbreking meer en de overgangen van het doel pas het volgende beeld (Amog: Jump ->
		# Falling 0,02 s is klaar terwijl Falling -> Idle al mag; het origineel toont één beeld alleen Falling) [M].
		# De marge: Unity telt in float32 (6 × 0,016666668 ≥ 0,1), hier 6 × 1/60 net onder 0,1 (Calcium: Any ->
		# A_Jump 0,1 s duurt in het origineel 6 beelden) [M]
		if tr_time >= tr_dur - 1e-5:
			cur = next
			cur_time = next_time
			next = -1
			tr_active = {}
			return
		# onderbreken: AnyState altijd; daarna bron en/of doel volgens m_InterruptionSource. Bron: alleen overgangen
		# die vóór de lopende in de lijst staan (m_OrderedInterruption), nooit de lopende zelf. [B]
		var t := _pick(any_transitions, -1, prev_norm)
		if t.is_empty() and tr_interrupt in [1, 3]:
			t = _pick(_before_active(), cur, prev_norm)
		if t.is_empty() and tr_interrupt in [2, 3, 4]:
			# niet terug naar de bron van de lopende overgang: Calcium bij de aankomst (moving én idle aan) gaat in het
			# origineel heen en weer A_Idle -> A_Push -> A_Idle met elke overgang helemaal (0,25 s), ondanks
			# InterruptionSource 3; de namaak liet A_Push -> A_Idle de overgang elk beeld onderbreken [M] aankomst_calcium
			t = _pick(states[next].transitions.filter(func(x: Dictionary) -> bool: return int(x.dest) != cur), next, -1.0)
		if t.is_empty() and tr_interrupt == 4:
			t = _pick(_before_active(), cur, prev_norm)
		if not t.is_empty():
			_start(t)
		return
	var t2 := _pick(any_transitions, -1, prev_norm)
	if t2.is_empty():
		t2 = _pick(states[cur].transitions, cur, prev_norm)
	if not t2.is_empty():
		_start(t2)


# --------------------------------------------------------------------------------------------- intern

static func _h(v: Variant) -> int:
	# hashes staan als uint32 in de export; Unity rekent met int32
	var x := int(v)
	return x - 4294967296 if x > 2147483647 else x


func _transitions(arr: Array) -> Array:
	var out: Array = []
	for t in arr:
		var d: Dictionary = t.get("data", {})
		var conds: Array = []
		for cc in d.get("m_ConditionConstantArray", []):
			var cd: Dictionary = cc.get("data", {})
			conds.append([_h(cd.get("m_EventID", 0)), int(cd.get("m_ConditionMode", 0)), float(cd.get("m_EventThreshold", 0.0))])
		out.append({
			"dest": int(d.get("m_DestinationState", -1)),
			"dur": float(d.get("m_TransitionDuration", 0.0)),
			"fixed": bool(d.get("m_HasFixedDuration", true)),
			"exit": float(d.get("m_ExitTime", 0.0)),
			"has_exit": bool(d.get("m_HasExitTime", false)),
			"offset": float(d.get("m_TransitionOffset", 0.0)),
			"self": bool(d.get("m_CanTransitionToSelf", true)),
			"interrupt": int(d.get("m_InterruptionSource", 0)),
			"conds": conds,
		})
	return out


## De overgangen van de bron-state die vóór de lopende overgang staan (een AnyState-overgang: geen).
func _before_active() -> Array:
	var list: Array = states[cur].transitions
	var i := list.find(tr_active)
	return list.slice(0, i) if i >= 0 else []


## De eerste overgang waarvan alle voorwaarden kloppen. from_state = -1: AnyState (niet naar zichzelf tenzij
## CanTransitionToSelf). prev_norm < 0: geen exit time controleren (de doel-state tijdens een overgang).
## Zet _overshoot: hoeveel seconden van dit beeld al na het exit-punt lagen (0 zonder exit time).
func _pick(list: Array, from_state: int, prev_norm: float) -> Dictionary:
	for t: Dictionary in list:
		var dest: int = t.dest
		if dest < 0 or dest >= states.size():
			continue
		if from_state == -1 and (dest == next or not t.self and dest == cur):
			continue
		if t == tr_active and next >= 0:
			continue
		if t.has_exit and prev_norm < 0.0:
			continue
		var over := 0.0
		if t.has_exit:
			over = _exit_overshoot(float(t.exit), prev_norm)
			if over < 0.0:
				continue
		var ok := true
		for c: Array in t.conds:
			if not _cond(c):
				ok = false
				break
		if ok and (t.has_exit or not t.conds.is_empty()):
			_overshoot = over * float(states[cur].len) / maxf(absf(float(states[cur].speed)), 0.0001)
			return t
	return {}


## Exit time: onder 1 elke lus vanaf die fractie (ook als dit beeld er overheen springt: A_Jump van Calcium heeft
## 0,99, kleiner dan één beeld), vanaf 1 eenmalig. Geeft -1 (nog niet) of hoeveel genormaliseerde tijd dit beeld
## voorbij het exit-punt ging: daar begint de overgang in Unity, de rest van het beeld telt al mee (Amog: Jump ->
## Falling 0,02 s staat in het eerste beeld op 0,7) [M]. Al eerder voorbij (voorwaarde pas nu waar): 0.
func _exit_overshoot(e: float, prev_norm: float) -> float:
	var n := normalized_time()
	if e < 1.0:
		if floorf(n - e) > floorf(prev_norm - e):
			return n - (floorf(n - e) + e)
		return 0.0 if n - floorf(n) >= e or n >= 1.0 and not bool(states[cur].loop) else -1.0
	if n >= e:
		return n - e if prev_norm < e else 0.0
	return -1.0


func _cond(c: Array) -> bool:
	var v: Variant = params.get(c[0], false)
	match int(c[1]):
		IF:
			return bool(v)
		IF_NOT:
			return not bool(v)
		GREATER:
			return float(v) > float(c[2])
		LESS:
			return float(v) < float(c[2])
		EQUALS:
			return is_equal_approx(float(v), float(c[2]))
		NOT_EQUAL:
			return not is_equal_approx(float(v), float(c[2]))
	return false


func _start(t: Dictionary) -> void:
	var dest: int = t.dest
	var src_len := float(states[cur].len) / maxf(absf(float(states[cur].speed)), 0.0001)
	var dur: float = t.dur if t.fixed else t.dur * src_len
	var over := _overshoot
	_overshoot = 0.0
	var off: float = float(t.offset) * float(states[dest].len) + over * float(states[dest].speed)
	if dur <= 0.0:
		cur = dest
		cur_time = off
		next = -1
		tr_active = {}
		entry_norm = float(t.offset)    # player_renderer.gd: events vanaf hier, ook een event precies op het begin
		_play(dest, 0.0, off)
		return
	# een overgang die een andere onderbreekt: de bron wordt de state waar we naartoe gingen [A]
	if next >= 0:
		cur = next
		cur_time = next_time
	next = dest
	next_time = off
	tr_time = over
	tr_dur = dur
	tr_interrupt = int(t.interrupt)
	tr_active = t
	_play(dest, maxf(dur - over, 0.0), off)


func _play(s: int, blend: float, offset: float) -> void:
	var clip: String = states[s].clip
	if anim == null or clip == "" or not anim.has_animation(clip):
		return
	# dezelfde clip opnieuw (AnyState -> Jump naar zichzelf): van voren af aan
	if anim.current_animation == clip:
		anim.seek(offset, true)
		return
	anim.play(clip, blend)
	anim.seek(offset, true)


## Clip-gegevens uit de export: lengte = stopTime - startTime, lus = loopTime, events (naam, tijd). Dubbele namen
## ("Jump" bij twaalf personages) staan als "<naam> @<pathID>.json": eerst dat bestand.
func _clip_info(clip: String, clip_ref: String) -> Dictionary:
	var info := {"len": 1.0, "loop": true, "events": []}
	if clip == "":
		return info
	var j: Variant = Data.load_json(ROOT + "AnimationClip/%s @%d.json" % [clip, Data.ref_path_id(clip_ref)])
	if not (j is Dictionary):
		j = Data.load_json(ROOT + "AnimationClip/" + clip + ".json")
	if j is Dictionary:
		info.len = maxf(float(j.get("stopTime", 1.0)) - float(j.get("startTime", 0.0)), 0.0001)
		info.loop = bool(j.get("loopTime", true))
		for e in j.get("m_Events", []):
			info.events.append([str(e.get("functionName", "")), float(e.get("time", 0.0)), int(e.get("intParameter", 0))])
	elif anim and anim.has_animation(clip):
		info.len = anim.get_animation(clip).length
	return info


## Godot-animaties dezelfde lengte en lus geven als de Unity-clips, met de Euler-draaiingen uit de export en de
## GameObject.SetActive-curves (zwaard of bijl om op te glijden) als zichtbaar-sporen.
func _prepare_clips() -> void:
	if anim == null:
		return
	var done := {}
	var clips: Array = []
	for s in states:
		var clip: String = s.clip
		if clip == "" or not anim.has_animation(clip):
			continue
		var a: Animation = anim.get_animation(clip)
		a.length = float(s.len)
		a.loop_mode = Animation.LOOP_LINEAR if bool(s.loop) else Animation.LOOP_NONE
		if not done.has(clip):
			done[clip] = true
			clips.append([clip, str(s.ref)])
			# de Euler-botten (en nodes) goed draaien (AssetStudio schrijft ze als XYZ in de FBX) [M]
			CLIP_EULER.fix(anim, a, clip, str(s.ref))
	active_nodes = CLIP_EULER.fix_active(anim, controller, clips)
