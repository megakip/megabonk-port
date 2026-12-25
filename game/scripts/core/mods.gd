extends RefCounted
## Mods, de ingang: eigen toevoeging (megakips wens, punt n van Switch-test 4). Het origineel heeft geen mod-systeem [B]
## (re/klassen.txt: geen Mod- of Workshop-klasse). CONTRACTS C3: aan het eind van Data._ready roept data.gd
## load(...).call("apply", self) aan. Dit bestand is bewust klein: de hele mod-code compileren kost ~12 ms op de pc
## (debug, beste van 5) [M] en op de Switch een veelvoud [A]. Die code (res://mods/mods_impl.gd) laadt alleen als er een
## mod aan kan staan (-- --mods, of "on" in user://save/mods.json) of als iemand de lijst vraagt (instellingen).
## Uitleg van de bestanden en van het patchen van Data: zie mods_impl.gd.
##
## API (statisch, ook voor golf 2):
## - zonder de mod-code te laden: apply(data), model_for(char_record, skin = {}), applied(), is_on(id),
##   preload_hint(), scene(path), held();
## - met de mod-code: list(), set_on(id, on), set_order(ids), save(), reapply(), unapply().
## model_for -> {scene, height, scale, rot_y, controller, clips, hide_meshes, unlit_meshes, plain_meshes, look, material,
## hat_bone, hat, mod, model} of {} (het gewone model van het spel).

const IMPL := "res://mods/mods_impl.gd"
const META := "mods_state"          # de stand op Data (mods_impl.gd): "applied", "on", "models"
const SAVE_PATH := "user://save/mods.json"
## --bench-queue (22-10, integratie): zoals Progress._is_test_run; een meting zonder opdrachtregel (Switch: queue.json,
## debug-menu) zet de Bench zelf uit (bench.gd protect/_mods_off).
const OFF_ARGS := ["--autotest", "--meter", "--bundle-record", "--rust-check", "--bench", "--bench-queue"]


## CONTRACTS C3. Zonder aangezette mods: hooguit user://save/mods.json lezen, de mod-code niet laden.
static func apply(data: Node) -> void:
	var args := OS.get_cmdline_user_args()
	if "--no-mods" in args:
		return
	if forced_ids(args) == null:
		if is_test_run():
			return
		var saved: Variant = read_save()
		var on: Variant = (saved as Dictionary).get("on") if saved is Dictionary else null
		if not (on is Array) or (on as Array).is_empty():
			return                  # ook een met de hand kapotte save ("on": "x" of null): geen cast-fout bij elke start
	if ResourceLoader.exists(IMPL):
		_impl().call("apply", data)


## Het model voor een personage-record (Data.so("CharacterData", ...)), of voor een skin met een eigen model (SkinData
## van een mod: "mod" en "mod_model"). {} = het gewone model van het spel. Een kopie: de aanroeper mag hem houden.
## scene: res://-pad (.glb, geïmporteerd); height: hoogte van het model zelf (m, botten in rust, [M] proef 19-10);
## scale: voor model.scale; rot_y: graden om Y; controller: naam voor unity_animator.setup (staat in de cache);
## hide_meshes/unlit_meshes/plain_meshes: MeshInstance3D-namen (weg / onverlicht / zonder omlijning); look: "hover" =
## dobberen en overhellen zoals HoverGuy, "float" = dat alleen zolang de speler zweeft (Float); hat_bone: het bot voor
## een hoed (SetHat zoekt in het spel de eerste "head"/"neck"); hat: {pos, rot, scale} van de hoed ten opzichte van dat
## bot, zodat de hoeden van Fox (HatOrientation) op deze kop passen.
static func model_for(char_record: Dictionary, skin: Dictionary = {}) -> Dictionary:
	var st := _st()
	if st.is_empty():
		return {}
	var src: Dictionary = skin if str(skin.get("mod_model", "")) != "" else char_record
	var key := "%s/%s" % [str(src.get("mod", "")), str(src.get("mod_model", ""))]
	var m: Variant = (st.get("models", {}) as Dictionary).get(key)
	return (m as Dictionary).duplicate(true) if m is Dictionary else {}


## De scènes van alle toegepaste mod-modellen (de standaardskin eerst), voor het vooraf laden op de achtergrond in het
## menu (data.gd, de laden-stap). Leeg zonder toegepaste mod. Wie een pad laadt, kan scene(pad) aanroepen: dan blijft hij
## vastgehouden tot de mod uitgaat.
static func preload_hint() -> Array[String]:
	var out: Array[String] = []
	for m: Variant in (_st().get("models", {}) as Dictionary).values():
		var p := str((m as Dictionary).get("scene", ""))
		if p != "" and not p in out:
			out.append(p)
	return out


## De PackedScene van een mod-model, vastgehouden (held) zolang de mod toegepast is: een skin wisselen (Mega X/Y) en
## de stap menu -> run laden hem dan niet opnieuw (pc 15-22 ms per keer [M]). Zonder toegepaste mod gewoon load().
static func scene(path: String) -> PackedScene:
	var h := held()
	var ps: PackedScene = h.get(path) as PackedScene
	if ps == null:
		ps = load(path) as PackedScene
		if ps != null and not _st().is_empty():
			h[path] = ps
	return ps


## Wat zolang de mods toegepast zijn vastgehouden wordt (in de stand, meta op Data; unapply maakt hem leeg): scènes
## (scene) en de materialen van player_renderer.gd (één per bronmateriaal en soort, gedeeld door menu en run). Zonder
## toegepaste mod een nieuwe lege (niets wordt bewaard).
static func held() -> Dictionary:
	var st := _st()
	if st.is_empty() or (st.get("applied", []) as Array).is_empty():
		return {}
	return st.get_or_add("held", {})


## De ids die nu toegepast zijn.
static func applied() -> Array:
	return (_st().get("applied", []) as Array).duplicate()


## Staat deze mod aan (wat save() zou bewaren; toegepast is applied())?
static func is_on(id: String) -> bool:
	var st := _st()
	return (id in (st.get("on", []) as Array)) if not st.is_empty() else _impl_state_on(id)


## Alle mods uit res://mods/_mods.json, in volgorde: {id, name, description, author, version, on, applied, available,
## problems, characters, skins}.
static func list() -> Array:
	return _impl().call("list") if ResourceLoader.exists(IMPL) else []


## Alleen in het geheugen; bewaren met save(), toepassen met reapply() (daarna het hoofdmenu opnieuw laden).
static func set_on(id: String, on: bool) -> void:
	if ResourceLoader.exists(IMPL):
		_impl().call("set_on", id, on)


## Volgorde (bij een botsing wint de latere mod).
static func set_order(ids: Array) -> void:
	if ResourceLoader.exists(IMPL):
		_impl().call("set_order", ids)


## user://save/mods.json {order, on}. Niet met --no-save, in een test of met --mods: dan false.
static func save() -> bool:
	return bool(_impl().call("save")) if ResourceLoader.exists(IMPL) else false


static func reapply() -> void:
	if ResourceLoader.exists(IMPL):
		_impl().call("reapply")


static func unapply() -> void:
	if not _st().is_empty() and ResourceLoader.exists(IMPL):
		_impl().call("unapply")


# ---------------------------------------------------------------------------------------------------- hulp (ook voor mods_impl.gd)
## -- --mods a,b (of --mods=a,b): die ids; zonder waarde of "all": alle (lege lijst). null = niet gegeven.
static func forced_ids(args: PackedStringArray) -> Variant:
	for i in args.size():
		var a := args[i]
		var val := ""
		if a == "--mods":
			val = args[i + 1] if i + 1 < args.size() and not args[i + 1].begins_with("--") else "all"
		elif a.begins_with("--mods="):
			val = a.substr(7)
		else:
			continue
		if val == "all" or val == "":
			return []
		var out: Array = []
		for p in val.split(",", false):
			out.append(p.strip_edges())
		return out
	return null


## Tests en metingen: mods uit (hun uitkomst mag niet van megakips mods afhangen). Zelfde regel als Progress._is_test_run,
## plus --bundle-record, --rust-check en --script.
static func is_test_run() -> bool:
	var user := OS.get_cmdline_user_args()
	for a: String in OFF_ARGS:
		if a in user:
			return true
	for a in OS.get_cmdline_args():
		if a == "--import" or a == "--script" or a == "-s" or a.ends_with(".scn") \
				or (a.ends_with(".tscn") and not a.ends_with("main_menu.tscn")):
			return true
	return false


static func read_save() -> Variant:
	if not FileAccess.file_exists(SAVE_PATH):
		return null
	var json := JSON.new()                  # niet JSON.parse_string: die print bij een kapot bestand een engine-fout
	if json.parse(FileAccess.get_file_as_string(SAVE_PATH)) != OK:
		return null
	return json.data if json.data is Dictionary else null


static func _impl() -> GDScript:
	return load(IMPL)


static func _st() -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	var data: Node = tree.root.get_node_or_null("Data") if tree != null else null
	return data.get_meta(META) if data != null and data.has_meta(META) else {}


## Nog geen stand (apply sloeg de mod-code over): aan volgens de save, zoals mods_impl._decide het zou zeggen.
static func _impl_state_on(id: String) -> bool:
	if "--no-mods" in OS.get_cmdline_user_args() or forced_ids(OS.get_cmdline_user_args()) != null or is_test_run():
		return false
	var saved: Variant = read_save()
	var on: Variant = (saved as Dictionary).get("on") if saved is Dictionary else null
	return on is Array and id in (on as Array)
