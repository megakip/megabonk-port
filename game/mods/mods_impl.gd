extends RefCounted
## Mods, de uitvoering: eigen toevoeging (megakips wens, punt n van Switch-test 4). Het origineel heeft geen mod-systeem [B]
## (re/klassen.txt: geen Mod- of Workshop-klasse). De ingang is res://scripts/core/mods.gd (CONTRACTS C3, klein); dit
## bestand laadt pas als er een mod aan kan staan of als iemand de lijst vraagt (instellingen). Een mod is alleen data: een
## personage vervangen, skins met een eigen model, een eigen model met een nagemaakte Unity-controller. Geen code, geen
## vijanden (Rust-pariteit), geen nieuwe wapenlogica (alleen bestaande wapens bij naam).
##
## Bestanden: res://mods/<id>/mod.json (manifest, in git), model/ en icons/ (Pokemon-bestanden, niet in git; maak ze met
## res://mods/<id>/bron/maak_mod.py) en res://mods/_mods.json: de vaste lijst die het maakscript schrijft (op de Switch
## één bestand, geen map lezen). Aan/uit: user://save/mods.json {order, on}; standaard alles uit.
##
## Geen autoload-namen en geen class_name (apply draait in Data._ready, vóór Progress en Settings); de stand staat als meta
## "mods_state" op Data (een static var gaat weg zodra niemand het script nog vasthoudt). De ingang leest daaruit
## "applied", "on" en "models". Patchen gaat alleen via Data._cache, Data._index en Data._strings, met het origineel
## bewaard om terug te zetten:
## - CharacterData-kopie met de velden van het manifest, plus "mod" en "mod_model" (prefab blijft het origineel, dus
##   zonder renderer-steun ziet de speler er gewoon als het origineel uit); met "weapon_no_lock" een kopie van het
##   startwapen zonder prestatie-eis (_free_weapon, eigen keuze);
## - SkinData-records (res://-iconen, materials leeg: _set_skin doet dan niets, ook als de renderer het mod-model nog
##   niet kent) en een aangepaste AlwaysManagers.unsortedSkins; bij "replace" gaan de skins van het spel voor dat
##   personage eruit (anders legt _set_skin hun textuur op het nieuwe model);
## - per model een controller-kopie (bv. AnimatorFox2) met clips als "AnimationClip:<clip>@mod_<id>#<n>" en clip-JSON
##   als res://data/_unity/AnimationClip/<clip> @<n>.json (unity_animator._clip_info zoekt die @-vorm al).
## Uit bij --autotest, --meter, --bundle-record, --rust-check, --bench, --bench-queue, --no-mods, --script, --import en
## testscènes; aan met -- --mods <id>[,<id>] (ook in tests; nooit bewaard). Nooit schrijven met --no-save of in een test.
## Een Bench-meting zonder opdrachtregel (Switch) zet de mods zelf uit en daarna weer aan (bench.gd _mods_off/_mods_restore).

const ENTRY := preload("res://scripts/core/mods.gd")
const LIST_PATH := "res://mods/_mods.json"
const SAVE_DIR := "user://save"
const SAVE_FILE := "mods.json"
const ROOT := "res://data/"
const UNITY := "res://data/_unity/"
const SKIN_COMPONENT := "res://data/_components/DataManager/AlwaysManagers.json"
const META := "mods_state"
const CLIP_ID_BASE := 9100000000    # pathID van nagemaakte clips: ver boven die van het spel (< 100.000) [A]


# ---------------------------------------------------------------------------------------------------- laden
## Via de ingang (Data._ready, CONTRACTS C3), alleen als er een mod aan kan staan.
static func apply(data: Node) -> void:
	var t0 := Time.get_ticks_usec()
	var st := _state(data, false)
	if not (st["applied"] as Array).is_empty():
		unapply(data)
	_decide(data, st)
	if (st["on"] as Array).is_empty():
		return
	_apply_on(data, st)
	st["ms"] = (Time.get_ticks_usec() - t0) / 1000.0
	_log(st)


## Wat aan staat en of save() mag schrijven: --no-mods, --mods <id>, een test (uit), of user://save/mods.json (geen save
## = alles uit; default_on in mod.json is false).
static func _decide(data: Node, st: Dictionary) -> void:
	var args := OS.get_cmdline_user_args()
	var forced: Variant = ENTRY.forced_ids(args)
	st["write"] = false
	st["on"] = []
	if "--no-mods" in args:
		st["source"] = "--no-mods"
	elif forced != null:
		st["source"] = "--mods"
		if (forced as Array).is_empty():
			_load_list(data, st)
			st["on"] = _ids(st)
		else:
			st["on"] = forced
	elif ENTRY.is_test_run():
		st["source"] = "test"
	else:
		st["source"] = "save"
		st["write"] = not "--no-save" in args
		var saved: Variant = ENTRY.read_save()
		if saved is Dictionary:
			st["on"] = _str_list((saved as Dictionary).get("on", []))
			st["order"] = _str_list((saved as Dictionary).get("order", []))


## Alle mods terug naar het origineel (cache, index, teksten, skinlijst).
static func unapply(data: Node = null) -> void:
	if data == null:
		data = _data()
	if data == null or not data.has_meta(META):
		return
	var st: Dictionary = data.get_meta(META)
	var undo: Dictionary = st["undo"]
	var cache: Dictionary = data.get("_cache")
	for path: String in undo["cache"]:
		var v: Variant = (undo["cache"] as Dictionary)[path]
		if v == null:
			cache.erase(path)
		else:
			cache[path] = v
	var index: Dictionary = data.get("_index")
	for cls: String in undo["index"]:
		var v: Variant = (undo["index"] as Dictionary)[cls]
		if v == null:
			index.erase(cls)
		else:
			index[cls] = v
	var strings: Dictionary = data.get("_strings")
	for k: String in undo["strings"]:
		var v: Variant = (undo["strings"] as Dictionary)[k]
		if v == null:
			strings.erase(k)
		else:
			strings[k] = v
	st["undo"] = {"cache": {}, "index": {}, "strings": {}}
	st["applied"] = []
	st["models"] = {}
	st["held"] = {}                     # de vastgehouden scènes en materialen (mods.gd scene/held) los
	data.set("_skins", {})              # Data.skins() bouwt zijn lijst opnieuw uit unsortedSkins


## Na set_on/set_order: oude records terug, de aangezette erin. Wie een eigen kopie bijhoudt (personagekeuze, skins,
## het model in het menu) moet daarna opnieuw bouwen: het hoofdmenu opnieuw laden.
static func reapply() -> void:
	var data := _data()
	if data == null:
		return
	var t0 := Time.get_ticks_usec()
	var st := _state(data)
	unapply(data)
	if not (st["on"] as Array).is_empty():
		_apply_on(data, st)
	st["ms"] = (Time.get_ticks_usec() - t0) / 1000.0
	_log(st)


# ---------------------------------------------------------------------------------------------------- API
## Alle mods uit de lijst, in volgorde: {id, name, description, author, version, on, applied, available, problems,
## characters (vervangen personages), skins (aantal)}.
static func list() -> Array:
	var data := _data()
	if data == null:
		return []
	var st := _state(data)
	_load_list(data, st)
	var out: Array = []
	for id: String in _ids(st):
		var m := _mod(st, id)
		out.append({"id": id, "name": str(m.get("name", id)), "description": str(m.get("description", "")),
			"author": str(m.get("author", "")), "version": m.get("version", 1), "on": id in (st["on"] as Array),
			"applied": id in (st["applied"] as Array), "available": bool(m.get("available", false)),
			"problems": m.get("problems", []), "characters": (m.get("characters", {}) as Dictionary).keys(),
			"skins": _count_skins(m)})
	return out


## Alleen in het geheugen; bewaren met save(), toepassen met reapply().
static func set_on(id: String, on: bool) -> void:
	var data := _data()
	if data == null:
		return
	var l: Array = _state(data)["on"]
	if on and not id in l:
		l.append(id)
	elif not on:
		l.erase(id)


## Volgorde (bij een botsing wint de latere mod).
static func set_order(ids: Array) -> void:
	var data := _data()
	if data != null:
		_state(data)["order"] = _str_list(ids)


## user://save/mods.json {order, on}. Niet met --no-save, in een test of met --mods; dan false.
static func save() -> bool:
	var data := _data()
	if data == null:
		return false
	var st := _state(data)
	if not bool(st["write"]):
		return false
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var f := FileAccess.open(SAVE_DIR.path_join(SAVE_FILE), FileAccess.WRITE)
	if f == null:
		return false
	if (st["order"] as Array).is_empty():
		_load_list(data, st)
	var order: Array = st["order"] if not (st["order"] as Array).is_empty() else _ids(st)
	f.store_string(JSON.stringify({"order": order, "on": st["on"]}, " "))
	f.close()
	return true


# ---------------------------------------------------------------------------------------------------- toepassen
static func _apply_on(data: Node, st: Dictionary) -> void:
	_load_list(data, st)
	var order: Array = []
	for id: String in st["order"]:
		if not id in order:
			order.append(id)
	for id: String in _ids(st):
		if not id in order:
			order.append(id)
	var applied: Array = []
	var skipped: Array = []
	for id: String in order:
		if not id in (st["on"] as Array):
			continue
		var m := _mod(st, id)
		if m.is_empty() or not bool(m.get("available", false)):
			skipped.append(id)
			continue
		_apply_mod(data, st, m, _ids(st).find(id))
		applied.append(id)
	st["applied"] = applied
	st["skipped"] = skipped
	data.set("_skins", {})


static func _apply_mod(data: Node, st: Dictionary, m: Dictionary, mod_idx: int) -> void:
	var id := str(m.get("id", ""))
	var dir := str(m.get("dir", "res://mods/%s/" % id))
	var cache: Dictionary = data.get("_cache")
	var chars: Dictionary = m.get("characters", {})
	# modellen: controller en clips in de cache, model_for leest st.models
	var mi := 0
	for mid: String in m.get("models", {}):
		var md: Dictionary = (m["models"] as Dictionary)[mid]
		var ctrl := _make_controller(data, st, m, mid, md, CLIP_ID_BASE + mod_idx * 10000 + mi * 100)
		mi += 1
		(st["models"] as Dictionary)["%s/%s" % [id, mid]] = {
			"mod": id, "model": mid, "scene": _resolve(md.get("scene", ""), dir),
			"height": float(md.get("height", 0.0)), "scale": float(md.get("scale", 1.0)),
			"rot_y": float(md.get("rot_y", 0.0)), "controller": ctrl, "clips": md.get("clips", {}),
			"hide_meshes": md.get("hide_meshes", []), "unlit_meshes": md.get("unlit_meshes", []),
			"plain_meshes": md.get("plain_meshes", []), "look": str(md.get("look", "")),
			"material": str(md.get("material", "player_preset")), "hat_bone": str(md.get("hat_bone", "")),
			"hat": md.get("hat", {})}
	# personages (v1 alleen "replace": eCharacter, voortgang en m_Name blijven)
	var ci := 0
	for cname: String in chars:
		var c: Dictionary = chars[cname]
		if str(c.get("mode", "replace")) != "replace":
			continue
		var path := ROOT + "CharacterData/" + _safe(cname) + ".json"
		var orig: Variant = data.call("load_json", path, {})
		if not (orig is Dictionary) or (orig as Dictionary).is_empty():
			continue
		_remember_cache(st, cache, path)
		var rec: Dictionary = (orig as Dictionary).duplicate(true)
		var fields: Dictionary = c.get("fields", {})
		for k: String in fields:
			rec[k] = _resolve(fields[k], dir)
		rec["mod"] = id
		rec["mod_model"] = str(c.get("model", ""))
		if bool(c.get("weapon_no_lock", false)):
			_free_weapon(data, st, rec, id, CLIP_ID_BASE + mod_idx * 10000 + 9000 + ci)
		ci += 1
		cache[path] = rec
	# skins
	var skins: Dictionary = m.get("skins", {})
	var remove_all: Dictionary = m.get("remove_skins", {})
	for cname: String in skins:
		var replace := chars.has(cname) and str((chars[cname] as Dictionary).get("mode", "replace")) == "replace"
		var remove: Array = []
		if replace:
			remove = remove_all[cname] if remove_all.has(cname) else _skins_of(data, cname)
		var refs: Array = []
		var names: Array = []
		var defs: Array = skins[cname]
		for i in defs.size():
			var sd: Dictionary = defs[i]
			var sname := str(sd.get("m_Name", ""))
			if sname == "":
				continue
			var spath := ROOT + "SkinData/" + _safe(sname) + ".json"
			var src := "mod_%s#%d" % [id, i + 1]
			_remember_cache(st, cache, spath)
			cache[spath] = {"_class": "SkinData", "_source": src, "m_Name": sname, "isEnabled": true,
				"showInUnlocks": true, "canAlwaysToggle": false, "author": str(m.get("author", "")), "price": 0,
				"sortingPriority": 0, "localizedName": str(sd.get("localizedName", sname)), "localizedDescription": null,
				"serializedLocalizationKeys": [], "serializedLocalizationKeysName": [],
				"icon": _resolve(sd.get("icon", ""), dir), "materials": [], "character": cname,
				"unlockRequirement": null, "skinType": str(sd.get("skinType", "Default")), "mod": id,
				"mod_model": str(sd.get("model", ""))}
			refs.append("SkinData:%s@%s" % [sname, src])
			names.append(sname)
		# DataManager.unsortedSkins: de mod-skins op de plek van de eerste die eruit gaat
		var comp: Variant = data.call("load_json", SKIN_COMPONENT, {})
		if comp is Dictionary and not (comp as Dictionary).is_empty():
			_remember_cache(st, cache, SKIN_COMPONENT)
			var out: Array = []
			var put := false
			for r: Variant in (comp as Dictionary).get("unsortedSkins", []):
				var rn := str(data.call("ref_name", str(r)))
				if rn in remove or rn in names:
					if not put:
						out.append_array(refs)
						put = true
					continue
				out.append(r)
			if not put:
				out.append_array(refs)
			var nc: Dictionary = (comp as Dictionary).duplicate()
			nc["unsortedSkins"] = out
			cache[SKIN_COMPONENT] = nc
		# de index (personagekeuze: Data.all("SkinData"))
		var index: Dictionary = data.get("_index")
		_remember_index(st, index, "SkinData")
		var li: Array = []
		for n: Variant in index.get("SkinData", []):
			if not str(n) in remove and not str(n) in names:
				li.append(n)
		li.append_array(names)
		index["SkinData"] = li
	# teksten (Data.text)
	var strings: Dictionary = data.get("_strings")
	var texts: Dictionary = m.get("strings", {})
	for k: String in texts:
		var und: Dictionary = st["undo"]["strings"]
		if not und.has(k):
			und[k] = strings.get(k)
		strings[k] = str(texts[k])


## Een kopie van de Unity-controller (bv. AnimatorFox2) met de clips van het model; geeft de naam ("" = niet gelukt).
## Per Unity-clip: {clip, loop, speed, match_len, events}. match_len: de state-snelheid zo dat de clip even lang duurt als
## die van het spel (Jump -> Falling gaat op exit time 0,96 van de clip).
static func _make_controller(data: Node, st: Dictionary, m: Dictionary, mid: String, md: Dictionary, pid0: int) -> String:
	var id := str(m.get("id", ""))
	var base_name := str(md.get("controller", "AnimatorFox2"))
	var base: Variant = data.call("load_json", UNITY + "AnimatorController/" + base_name + ".json", {})
	if not (base is Dictionary) or (base as Dictionary).is_empty():
		return ""
	var cache: Dictionary = data.get("_cache")
	var ctrl: Dictionary = (base as Dictionary).duplicate(true)
	var cname := "Mod_%s_%s" % [id, mid]
	ctrl["m_Name"] = cname
	var clips: Dictionary = md.get("clips", {})
	var lens: Dictionary = (m.get("clip_len", {}) as Dictionary).get(mid, {})
	var first: Variant = clips.values()[0] if not clips.is_empty() else null
	var refs: Array = []
	var speeds := {}
	var old: Array = ctrl.get("m_AnimationClips", [])
	for i in old.size():
		var uref := str(old[i])
		var uname := str(data.call("ref_name", uref))
		var e: Variant = clips.get(uname, first)
		if e == null:
			refs.append(uref)
			continue
		var ed: Dictionary = e if e is Dictionary else {"clip": str(e)}
		var gclip := str(ed.get("clip", ""))
		var pid := pid0 + i
		var glen := float(lens.get(gclip, 0.0))
		var cpath := UNITY + "AnimationClip/%s @%d.json" % [gclip, pid]
		_remember_cache(st, cache, cpath)
		cache[cpath] = {"_source": "mod_%s#%d" % [id, pid], "m_Name": gclip, "m_SampleRate": 60.0, "startTime": 0.0,
			"stopTime": glen if glen > 0.0 else 1.0, "loopTime": bool(ed.get("loop", true)),
			"m_Events": ed.get("events", [])}
		refs.append("AnimationClip:%s@mod_%s#%d" % [gclip, id, pid])
		var sp := float(ed.get("speed", 1.0))
		if bool(ed.get("match_len", false)) and glen > 0.0:
			var ulen := _unity_clip_len(data, uname, int(data.call("ref_path_id", uref)))
			if ulen > 0.0:
				sp *= glen / ulen
		speeds[i] = sp
	ctrl["m_AnimationClips"] = refs
	var sms: Array = (ctrl.get("m_Controller", {}) as Dictionary).get("m_StateMachineArray", [])
	if not sms.is_empty():
		for s: Dictionary in (sms[0] as Dictionary).get("data", {}).get("m_StateConstantArray", []):
			var d: Dictionary = s.get("data", {})
			var bts: Array = d.get("m_BlendTreeConstantArray", [])
			if bts.is_empty():
				continue
			var nodes: Array = (bts[0] as Dictionary).get("data", {}).get("m_NodeArray", [])
			if nodes.is_empty():
				continue
			var ci := int((nodes[0] as Dictionary).get("data", {}).get("m_ClipID", -1))
			if speeds.has(ci) and not is_equal_approx(float(speeds[ci]), 1.0):
				d["m_Speed"] = float(d.get("m_Speed", 1.0)) * float(speeds[ci])
	var path := UNITY + "AnimatorController/" + cname + ".json"
	_remember_cache(st, cache, path)
	cache[path] = ctrl
	return cname


## Eigen keuze (megakip, golf 2 van Switch-test 4): het startwapen houdt het vervangen personage niet dicht. In het spel
## is een personage dicht zolang zijn startwapen een prestatie vraagt en niet gekocht is (Progress.unlockable_requirement,
## CharacterData.GetUnlockableRequirement [B]); Dragon's Breath kost 18 zilver en a_dragonsBreath. Hier krijgt het record
## een kopie van het wapen zonder prestatie-eis, onder een eigen pathID ("WeaponData:<naam>@mod_<id>#<n>", bestand
## "<naam> @<n>.json": Data.ref zoekt die vorm al). Zelfde eWeapon, dus start_run geeft Dragon's Breath ook als dat wapen
## zelf nog op slot is; als nieuw wapen in de level-up blijft het de regel van het spel volgen (WeaponBase.data_for).
static func _free_weapon(data: Node, st: Dictionary, rec: Dictionary, id: String, pid: int) -> void:
	var wref := str(rec.get("weapon", ""))
	var w: Dictionary = data.call("ref", wref)
	if w.is_empty():
		return
	var wname := str(data.call("ref_name", wref))
	var wpath := ROOT + "%s/%s @%d.json" % [str(data.call("ref_type", wref)), _safe(wname), pid]
	var cache: Dictionary = data.get("_cache")
	_remember_cache(st, cache, wpath)
	var wc: Dictionary = w.duplicate(true)
	for k in ["achievementRequirement", "AchievementRequirement", "unlockRequirement"]:
		if wc.has(k):
			wc[k] = null
	wc["_source"] = "mod_%s#%d" % [id, pid]
	cache[wpath] = wc
	rec["weapon"] = "%s:%s@mod_%s#%d" % [str(data.call("ref_type", wref)), wname, id, pid]


## Lengte van een Unity-clip uit de export (zoals unity_animator._clip_info: eerst "<naam> @<id>.json").
static func _unity_clip_len(data: Node, clip: String, path_id: int) -> float:
	var j: Variant = data.call("load_json", UNITY + "AnimationClip/%s @%d.json" % [clip, path_id], null)
	if not (j is Dictionary):
		j = data.call("load_json", UNITY + "AnimationClip/" + clip + ".json", null)
	if not (j is Dictionary):
		return 0.0
	return float((j as Dictionary).get("stopTime", 0.0)) - float((j as Dictionary).get("startTime", 0.0))


## Terugval zonder "remove_skins" in de lijst: de skins van het spel voor dit personage (leest elke SkinData).
static func _skins_of(data: Node, cname: String) -> Array:
	var out: Array = []
	for n: Variant in (data.get("_index") as Dictionary).get("SkinData", []):
		var s: Dictionary = data.call("so", "SkinData", str(n))
		if str(s.get("character", "")) == cname:
			out.append(str(n))
	return out


# ---------------------------------------------------------------------------------------------------- hulp
static func _data() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null("Data") if tree != null else null


## De stand (meta op Data). Nieuw gemaakt zonder apply (de ingang sloeg apply over: niets kon aan staan) dan meteen
## _decide, zodat list(), set_on() en save() weten wat aan staat en of er geschreven mag worden.
static func _state(data: Node, decide := true) -> Dictionary:
	if not data.has_meta(META):
		var st := {"list": [], "list_read": false, "order": [], "on": [], "applied": [], "skipped": [], "source": "",
			"write": false, "models": {}, "held": {}, "ms": 0.0, "undo": {"cache": {}, "index": {}, "strings": {}}}
		data.set_meta(META, st)
		if decide:
			_decide(data, st)
	return data.get_meta(META)


static func _remember_cache(st: Dictionary, cache: Dictionary, path: String) -> void:
	var und: Dictionary = st["undo"]["cache"]
	if not und.has(path):
		und[path] = cache.get(path)


static func _remember_index(st: Dictionary, index: Dictionary, cls: String) -> void:
	var und: Dictionary = st["undo"]["index"]
	if not und.has(cls):
		und[cls] = index.get(cls)


static func _load_list(data: Node, st: Dictionary) -> void:
	if bool(st["list_read"]):
		return
	st["list_read"] = true
	var j: Variant = data.call("json_copy", LIST_PATH)
	var mods: Array = []
	if j is Dictionary:
		for m: Variant in (j as Dictionary).get("mods", []):
			if m is Dictionary and str((m as Dictionary).get("id", "")) != "":
				mods.append(m)
	st["list"] = mods


static func _ids(st: Dictionary) -> Array:
	var out: Array = []
	for m: Dictionary in st["list"]:
		out.append(str(m.get("id", "")))
	return out


static func _mod(st: Dictionary, id: String) -> Dictionary:
	for m: Dictionary in st["list"]:
		if str(m.get("id", "")) == id:
			return m
	return {}


static func _count_skins(m: Dictionary) -> int:
	var n := 0
	for k: String in m.get("skins", {}):
		n += ((m["skins"] as Dictionary)[k] as Array).size()
	return n


## "mod:pad" -> res://mods/<id>/pad (ook in lijsten en dictionaries); de rest blijft.
static func _resolve(v: Variant, dir: String) -> Variant:
	if v is String and (v as String).begins_with("mod:"):
		return dir + (v as String).substr(4)
	if v is Array:
		var out: Array = []
		for x: Variant in v:
			out.append(_resolve(x, dir))
		return out
	if v is Dictionary:
		var d := {}
		for k: Variant in v:
			d[k] = _resolve((v as Dictionary)[k], dir)
		return d
	return v


static func _str_list(v: Variant) -> Array:
	var out: Array = []
	if v is Array:
		for x: Variant in v:
			out.append(str(x))
	return out


static func _safe(n: String) -> String:
	for c in ["<", ">", ":", "\"", "/", "\\", "|", "?", "*"]:
		n = n.replace(c, "_")
	return n


## Logregel (Switch-logboek, --perf-log of --mods op de pc). Nooit het woord ERROR.
static func _log(st: Dictionary) -> void:
	var args := OS.get_cmdline_user_args()
	if not (OS.has_feature("switch_nx") or "--perf-log" in args or ENTRY.forced_ids(args) != null):
		return
	var parts: Array = []
	for id: String in st["applied"]:
		var m := _mod(st, id)
		parts.append("%s (%d personage(s), %d skin(s))" % [id, (m.get("characters", {}) as Dictionary).size(), _count_skins(m)])
	var sk: Array = st.get("skipped", [])
	print("[mods] aan: %s in %.1f ms (bron %s)%s; user:// = %s" % [", ".join(parts) if not parts.is_empty() else "geen",
		float(st["ms"]), str(st["source"]), ("; niet beschikbaar: " + ", ".join(sk)) if not sk.is_empty() else "",
		OS.get_user_data_dir()])
