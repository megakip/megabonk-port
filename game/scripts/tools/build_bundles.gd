extends SceneTree
## Bouwt de datapack en de laadbundels (README "Switch: laden"). Op de Switch kost elk geopend bestand ~10 ms;
## met de bundels opent het spel bij het starten en bij het laden van een stage maar een paar bestanden, en tijdens het
## spelen geen enkel.
##   godot --headless --path . --script res://scripts/tools/build_bundles.gd -- --no-save --no-bundles [opties]
## Opties:
##   --out <map>     waarheen (standaard res://.godot/mb_bundles/; de export, addons/mb_bundles, bouwt daar en zet ze
##                   in res://bundles/ van de export)
##   --record        eerst opnieuw opnemen welke resources in welke fase laden en bundles/manifest.json schrijven
##                   (een paar minuten: menu, sterven, tier 2 met baas en eindzwerm, tier 3 tot de eindbaas, de
##                   eindbaas-arena, alle wapens, alle items, elk personage); daarna bouwen
##   --record-only   alleen opnemen
## Uit:
##   data.mbpack      alle JSON van res://data, res://assets/mb en res://mods (eigen toevoeging, mods; niet met de
##                    omgevingsvariabele MB_NO_MODS=1, die switch/maak_switch_build.ps1 -NoMods zet), plus de
##                    mappenlijsten (scripts/core/data_pack.gd); mappen met een .gdignore niet (die exporteert Godot niet)
##   <bundel>.res     per bundel uit het manifest (boot, map_MapForest, final): elke resource met alles wat hij nodig
##                    heeft in één bestand (scripts/core/data.gd load_bundle). Texturen worden ImageTexture met dezelfde
##                    pixels en mipmaps; scripts, shaders en de eigen scènes (res://scenes) blijven losse bestanden.
##   report.txt       wat erin zit
## Een resource komt in de eerste bundel die hem nodig heeft (volgorde "order" in het manifest); latere bundels
## verwijzen ernaar. Bij het opnemen telt de fase waarin hij voor het eerst laadt (scripts/tools/bundle_record.gd).

const OUT_DEFAULT := "res://.godot/mb_bundles/"
const MANIFEST := "res://bundles/manifest.json"
const JSON_ROOTS := ["res://data", "res://assets/mb", "res://mods"]
const MODS_ROOT := "res://mods"     # eigen toevoeging (mods): mod.json en _mods.json (Data.json_copy) uit de datapack
const NO_MODS_ENV := "MB_NO_MODS"   # "1": res://mods niet in de datapack (de export laat de mods dan ook weg)
const DP := preload("res://scripts/core/data_pack.gd")
const IMAGE_EXT := ["png", "jpg", "jpeg", "webp", "tga", "bmp", "exr", "hdr", "svg"]
const SKIP_PREFIX := ["res://.godot/", "res://scenes/", "res://scripts/", "res://shaders/", "res://addons/",
	"res://bundles/"]
const SKIP_EXT := ["gd", "gdc", "gdshader", "gdshaderinc", "json", "cfg", "txt", "md", "import", "uid", "remap"]
const RECORD_PARALLEL := 4
## scripts die het spel bij naam laadt als een wapen, item of vijandaanval voor het eerst komt (WeaponRegistry,
## ItemRegistry, SpecialAttackController): altijd bij de map-bundel (Data laadt ze bij het begin van de stage)
const PLAY_SCRIPT_DIRS := ["res://scripts/combat/projectiles", "res://scripts/progression/items",
	"res://scripts/enemies/attacks"]
const RECORD_TIMEOUT_MS := 360000   # een opname mag 6 min (pc) duren
## effecten die de opname (bijna) nooit ziet maar die in een run kunnen komen (de Microwave, shrines, het eind-effect van
## een Charge Shrine, potten, Cactus): altijd bij een map-bundel, zodat warmup.gd ze vooraf afspeelt en hun texturen en
## meshes in de bundel zitten (19-10: Microwave.json staat niet in de opname, koud omzetten ~5 ms op de pc) [B][M]
## 19-10 avond (Switch-test 4, punt u en l): het portaal naar de volgende stage (PortalBlue in BossSpawner), het
## TeleportOutEffect van de speler (Player.json in level2, zonder eigen naam in de index: de sleutel GameObject:level2#3543)
## en de bananen-quest (BananaPickupQuest met ProtonExplosionBlue) [B] assets/mb/fx/_index.json. Player.json stond al in
## de opname; nieuw zijn BossSpawner en BananaPickupQuest (+2). 21-10: de Luck Tome-quest (LuckTomePickupQuest, kan op
## elke map uit een kill komen; map.gd quest_on_kill).
const EXTRA_FX := ["Microwave", "ChargeShrineFinishFx", "ChallengeShrine", "CursedShrine", "MagnetShrine", "ShrineBalance",
	"ShrineMaoi", "ShadyGuy", "CoffinTile", "PotBreakBig", "PotBreakSmall", "CactusProjectile",
	"BossSpawner", "GameObject:level2#3543", "BananaPickupQuest", "LuckTomePickupQuest"]
## componenten met effect-prefabs die het spel per veld kiest: een veld telt als een script het bij naam noemt
const FX_COMPONENTS := [["PoolManager", "Managers"], ["EffectManager", "Managers"], ["PickupManager", "Managers"],
	["RandomObjectPlacer", "RandomMapGeneration"]]
## velden die alleen op bepaalde maps kunnen komen (eMap): niet in de bundel van een andere map. Katana en Shotgun komen uit
## een gebroken Tumbleweed (alleen Desert) [B] AchievementTracker.OnInteracted, EffectManager.SpawnTumbleWeeds.
const FX_FIELD_MAPS := {"katanaQuest": ["Desert"], "shotgunQuest": ["Desert"]}
## vaste assets per map-bundel die een script uit een tabel kiest (microwave.gd MAT_FILE: de Legendary-Microwave, 2,5 %,
## komt in de opname bijna nooit voor; de stage laadt hem anders los) [B]
const RULE_EXTRA := ["res://assets/mb/materials/sharedassets1.assets/m_microwave4 @247.tres",
	"res://assets/mb/textures/t_microwave4 @1355.png"]

var _done := false
var _data: Node = null        # de autoload Data (in een --script-script geen naam bij het compileren)
var _report: PackedStringArray = []


func _process(_delta: float) -> bool:
	if _done:
		return true
	_done = true
	quit(_run())
	return true


func _run() -> int:
	var args := OS.get_cmdline_user_args()
	_data = root.get_node("Data")
	if bool(_data.get("bundles_on")):
		push_error("build_bundles: start met -- --no-bundles (anders staan de oude bundels al in de cache)")
		return 1
	var out := OUT_DEFAULT
	var oi := args.find("--out")
	if oi >= 0 and oi + 1 < args.size():
		out = args[oi + 1]
	if not out.ends_with("/"):
		out += "/"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out))
	if "--record" in args or "--record-only" in args:
		if not _record():
			return 1
		if "--record-only" in args:
			return 0
	var t0 := Time.get_ticks_msec()
	var man: Variant = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST)) if FileAccess.file_exists(MANIFEST) else null
	var built: Array = []
	if man is Dictionary:
		built = _build_resource_bundles(out, man)
	else:
		push_warning("build_bundles: geen %s; alleen de datapack" % MANIFEST)
	if not _build_data_pack(out + "data.mbpack", built):
		return 1
	_say("klaar in %.1f s" % ((Time.get_ticks_msec() - t0) / 1000.0))
	var rf := FileAccess.open(out + "report.txt", FileAccess.WRITE)
	if rf:
		rf.store_string("\n".join(_report) + "\n")
	return 0


func _say(s: String) -> void:
	print("build_bundles: ", s)
	_report.append(s)


# ------------------------------------------------------------------------------------------------ datapack

func _build_data_pack(out: String, bundle_names: Array) -> bool:
	var t0 := Time.get_ticks_msec()
	var paths: Array[String] = []
	var dirs := {}
	for root in _json_roots():
		_walk(root, paths, dirs)
	paths.sort()
	var f := FileAccess.open(out, FileAccess.WRITE)
	if f == null:
		push_error("build_bundles: kan %s niet schrijven" % out)
		return false
	f.store_buffer(DP.MAGIC.to_ascii_buffer())
	f.store_32(DP.VERSION)
	f.store_64(0)
	f.store_32(0)
	f.store_32(0)
	var files := {}
	var bad: Array[String] = []
	var raw_total := 0
	for p in paths:
		# zelfde uitkomst als JSON.parse_string, maar zonder foutregel per kapot bestand
		var j := JSON.new()
		var v: Variant = j.data if j.parse(FileAccess.get_file_as_string(p)) == OK else null
		var at := f.get_position()
		if v == null:
			files[p] = PackedInt64Array([at, 0, -1])
			bad.append(p)
			continue
		var raw := var_to_bytes(v)
		var c := raw.compress(FileAccess.COMPRESSION_ZSTD)
		f.store_buffer(c)
		files[p] = PackedInt64Array([at, c.size(), raw.size()])
		raw_total += raw.size()
	var idx_raw := var_to_bytes({"files": files, "dirs": dirs, "bundles": bundle_names})
	var idx := idx_raw.compress(FileAccess.COMPRESSION_ZSTD)
	var idx_at := f.get_position()
	f.store_buffer(idx)
	f.seek(8)
	f.store_64(idx_at)
	f.store_32(idx.size())
	f.store_32(idx_raw.size())
	var size := f.get_length()
	f.close()
	_say("datapack: %d JSON, %d mappen, %.1f MB (uitgepakt %.1f MB), %d ms" % [paths.size(), dirs.size(),
		size / 1.0e6, raw_total / 1.0e6, Time.get_ticks_msec() - t0])
	if not bad.is_empty():
		# bv. TextSizer met Infinity: ook JSON.parse_string in het spel geeft daar null
		_say("  %d JSON niet te lezen (blijven null, net als zonder datapack), bv. %s" % [bad.size(), ", ".join(bad.slice(0, 3))])
	return true


## JSON_ROOTS die er zijn; res://mods niet met MB_NO_MODS=1 (switch/maak_switch_build.ps1 -NoMods).
static func _json_roots() -> Array:
	var out: Array = []
	for r in JSON_ROOTS:
		if r == MODS_ROOT and (OS.get_environment(NO_MODS_ENV) == "1" or not DirAccess.dir_exists_absolute(r)):
			continue
		out.append(r)
	return out


## Alle *.json onder `dir` en de inhoud van elke map zoals ResourceLoader.list_directory hem geeft (in een export
## geeft die de echte namen; Data.list_dir leest hem uit de datapack). Een map met .gdignore niet: die exporteert Godot
## niet (bv. res://mods/<id>/bron).
func _walk(dir: String, paths: Array[String], dirs: Dictionary) -> void:
	if FileAccess.file_exists(dir.path_join(".gdignore")):
		return
	var keep := PackedStringArray()
	for n in ResourceLoader.list_directory(dir):
		if not (n.ends_with("/") and FileAccess.file_exists(dir.path_join(n).path_join(".gdignore"))):
			keep.append(n)          # ook in de lijst geen map met .gdignore (bv. mods/<id>/bron/)
	dirs[dir] = keep
	for f in DirAccess.get_files_at(dir):
		if f.get_extension() == "json":
			paths.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_walk(dir.path_join(d), paths, dirs)


# ------------------------------------------------------------------------------------------------ laadbundels

func _bundleable(p: String) -> bool:
	if not p.begins_with("res://"):
		return false
	for s in SKIP_PREFIX:
		if p.begins_with(s):
			return false
	return not SKIP_EXT.has(p.get_extension().to_lower())


## Pad uit een regel van ResourceLoader.get_dependencies ("uid://..::Type::res://pad" of "res://pad::Type").
static func _dep_path(dep: String) -> String:
	var parts := dep.split("::")
	for i in range(parts.size() - 1, -1, -1):
		if parts[i].begins_with("res://"):
			return parts[i]
	if parts.size() > 0 and parts[0].begins_with("uid://"):
		var id := ResourceUID.text_to_id(parts[0])
		if ResourceUID.has_id(id):
			return ResourceUID.get_id_path(id)
	return ""


func _claim(p: String, bundle: String, owner: Dictionary, per: Dictionary) -> void:
	if owner.has(p) or not _bundleable(p) or not ResourceLoader.exists(p):
		return
	# muziek alleen in de eigen bundel (de nummers van de map en de baas); een ander nummer (thema van een personage,
	# een "Other"-nummer) kiest de stage bij het laden en is te groot om altijd mee te laden
	if _music.has(p) and bundle != "boot" and not (_music_ok.get(bundle, {}) as Dictionary).has(p):
		return
	owner[p] = bundle
	(per[bundle] as Array).append(p)
	for dep in ResourceLoader.get_dependencies(p):
		var dp := _dep_path(dep)
		if dp != "":
			_claim(dp, bundle, owner, per)


var _music := {}            # pad van elk muziekstuk (MusicTrack intro/loop) -> true
var _music_ok := {}         # bundel -> {pad: true}: de muziek die in die bundel mag


func _build_resource_bundles(out: String, man: Dictionary) -> Array:
	var t0 := Time.get_ticks_msec()
	var order: Array = man.get("order", [])
	_prepare_music(order)
	var owner := {}           # pad -> bundel
	var per := {}             # bundel -> [pad]
	var fx_of := _fx_lists(order, man)
	for b in order:
		per[b] = []
		var want: Array = (man.get(b, []) as Array).duplicate()
		want.append_array((_music_ok.get(b, {}) as Dictionary).keys())
		if str(b) == "boot":
			want.append_array(_icon_paths())
		elif str(b).begins_with("map_"):
			want.append_array(_rule_paths(str(b).trim_prefix("map_")))
		# texturen en meshes van de opgenomen effecten (scripts/stage/warmup.gd speelt ze allemaal een keer af)
		var fx_re := RegEx.create_from_string("\"(res://[^\"]+[.](?:png|obj))\"")
		for fp in (fx_of.get(b, []) as Array):
			for m in fx_re.search_all(FileAccess.get_file_as_string(str(fp))):
				want.append(m.get_string(1))
		for p in want:
			_claim(str(p), b, owner, per)
	# wat al in de cache staat (door de autoloads van dit proces) moet na het omzetten opnieuw gelezen worden
	var cached_at_start := {}
	for p in owner:
		if ResourceLoader.has_cached(p):
			cached_at_start[p] = true
	# 1. texturen eerst: ImageTexture met dezelfde Image (formaat, mipmaps) onder het eigen pad, zodat de materialen en
	#    scènes die hierna laden hem gebruiken en hij in de bundel kan. Wat niet om te zetten is (headless geeft geen
	#    lagen van een cubemap) blijft een los bestand.
	var loaded := {}
	var external := {}
	var n_tex := 0
	for p in owner:
		if not IMAGE_EXT.has(str(p).get_extension().to_lower()):
			continue
		var r: Resource = load(p)
		var conv := _to_embeddable(r)
		if conv != r and conv != null:
			conv.take_over_path(p)
			n_tex += 1
		elif r is CompressedTexture2D or r is CompressedTextureLayered or r is CompressedTexture3D:
			external[p] = true
		loaded[p] = conv if conv else r
	# 2. de rest, kleine onderdelen eerst (meshes, materialen) zodat scènes de cache-versies krijgen
	var rest: Array = owner.keys().filter(func(p: String) -> bool: return not loaded.has(p))
	rest.sort_custom(func(a: String, b: String) -> bool: return _rank(a) < _rank(b) or (_rank(a) == _rank(b) and a < b))
	for p in rest:
		var mode := ResourceLoader.CACHE_MODE_REPLACE if cached_at_start.has(p) else ResourceLoader.CACHE_MODE_REUSE
		loaded[p] = ResourceLoader.load(p, "", mode)
	_say("laadbundels: %d resources (%d texturen omgezet, %d blijven los, %d al in de cache), %d ms" % [owner.size(),
		n_tex, external.size(), cached_at_start.size(), Time.get_ticks_msec() - t0])
	# 3. per bundel: paden even leeg (dan komt de resource in het bestand zelf), bewaren, paden terug
	var built: Array = []
	for b in order:
		var paths := PackedStringArray()
		var res: Array = []
		var kinds := {}
		for p in per[b]:
			var r: Resource = loaded.get(p)
			if r == null or external.has(p) or r is Script or r is Shader or r is ShaderInclude:
				continue
			paths.append(p)
			res.append(r)
			kinds[r.get_class()] = int(kinds.get(r.get_class(), 0)) + 1
		for r in res:
			(r as Resource).resource_path = ""
		var c := Resource.new()
		c.set_meta("paths", paths)
		c.set_meta("res", res)
		if str(b) != "boot":
			c.set_meta("fx", PackedStringArray(fx_of.get(b, [])))
		else:
			# de scripts en eigen scènes van de eerste stage (opname): Data laadt ze in het hoofdmenu op de achtergrond
			var ss := PackedStringArray()
			for sp in (man.get("stage_scripts", []) as Array):
				if ResourceLoader.exists(str(sp)) and _stage_res(str(sp)):
					ss.append(str(sp))
			c.set_meta("stage_scripts", ss)
		# los gebleven texturen (cubemaps) en de shaders: Data laadt ze bij de bundel en houdt ze vast
		var hold := PackedStringArray()
		for p in per[b]:
			if external.has(p):
				hold.append(p)
		for p in ((man.get("shaders", {}) as Dictionary).get(b, []) as Array):
			if ResourceLoader.exists(str(p)):
				hold.append(str(p))
		c.set_meta("hold", hold)
		if str(b).begins_with("map_"):
			var sc := PackedStringArray()
			var want_sc: Array = (man.get("play_scripts", []) as Array).duplicate()
			for d in PLAY_SCRIPT_DIRS:
				_files_with_ext(d, "gd", want_sc)
			for sp in want_sc:
				if ResourceLoader.exists(str(sp)) and not sc.has(str(sp)):
					sc.append(str(sp))
			c.set_meta("scripts", sc)
		var file := out + str(b) + ".res"
		var err := ResourceSaver.save(c, file, ResourceSaver.FLAG_COMPRESS)
		for i in res.size():
			(res[i] as Resource).take_over_path(paths[i])
		if err != OK:
			push_error("build_bundles: %s niet bewaard (%s)" % [file, error_string(err)])
			continue
		built.append(b)
		var size := FileAccess.get_file_as_bytes(file).size()
		_say("  %s: %d resources, %.1f MB %s" % [b, paths.size(), size / 1.0e6, JSON.stringify(kinds)])
	return built


static func _rank(p: String) -> int:
	match p.get_extension().to_lower():
		"obj", "mesh", "res":
			return 0
		"tres", "material":
			return 1
		"ttf", "otf", "ogg", "wav", "mp3":
			return 2
		"fbx", "glb", "gltf", "blend":
			return 3
	return 4


## Een geïmporteerde textuur (CompressedTexture2D en co.) leest zijn pixels uit een eigen bestand en kan niet in een
## bundel; dezelfde Image in een ImageTexture wel. Andere resources ongewijzigd; zonder lagen = niet om te zetten.
static func _to_embeddable(r: Resource) -> Resource:
	if r is CompressedTexture2D:
		var img := (r as Texture2D).get_image()
		return ImageTexture.create_from_image(img) if img else r
	if r is CompressedCubemap or r is CompressedTexture2DArray or r is CompressedCubemapArray:
		var tl := r as TextureLayered
		var imgs: Array[Image] = []
		for i in tl.get_layers():
			var im := tl.get_layer_data(i)
			if im == null:
				return r
			imgs.append(im)
		var o: ImageTextureLayered = null
		if r is CompressedCubemap:
			o = Cubemap.new()
		elif r is CompressedCubemapArray:
			o = CubemapArray.new()
		else:
			o = Texture2DArray.new()
		return o if o.create_from_images(imgs) == OK else r
	return r


## Welke muziek in welke bundel mag: map_<Map> de nummers van de map en zijn baas (StageAudio.pick_track, de baas in
## de eindbaas-arena), final de baasnummers van alle maps.
func _prepare_music(order: Array) -> void:
	_music.clear()
	_music_ok.clear()
	for t in _data.all("MusicTrack"):
		for k in ["intro", "loop"]:
			var p: String = _data.asset(t.get(k))
			if p != "":
				_music[p] = true
	var bosses := {}
	for md in _data.all("MapData"):
		var bt: Dictionary = _data.ref(md.get("bossTrack", ""))
		for k in ["intro", "loop"]:
			var p: String = _data.asset(bt.get(k))
			if p != "":
				bosses[p] = true
	for b in order:
		var ok := {}
		if str(b) == "final":
			ok = bosses
		elif str(b).begins_with("map_"):
			var md: Dictionary = _data.so("MapData", str(b).trim_prefix("map_"))
			var tracks: Array = (md.get("musicTracks", []) as Array).duplicate()
			tracks.append(md.get("bossTrack", ""))
			for r in tracks:
				var t: Dictionary = _data.ref(r)
				for k in ["intro", "loop"]:
					var p: String = _data.asset(t.get(k))
					if p != "":
						ok[p] = true
		_music_ok[b] = ok


const ICON_CLASSES := ["WeaponData", "TomeData", "ItemData", "CharacterData", "PassiveData"]


## Vaste regel voor de bootbundel: alle iconen van wapens, tomes, items, passives en personages (klein; het menu toont
## ze wisselend: snelle quests, unlocks, winkel, personagekeuze), en elk plaatje dat een UI-dump (data/ui) bij naam
## noemt: unity_ui.gd find_texture laadt ze pas als het venster opengaat (bv. de shrine) [235 stuks, 1,3 MB].
func _icon_paths() -> Array:
	var out: Array = []
	for cls in ICON_CLASSES:
		for so in _data.all(cls):
			_refs_in(so, out, "Texture2D:")
	var names := {}
	for f in DirAccess.get_files_at("res://data/ui"):
		if f.get_extension() == "json":
			_sprite_names(_data.load_json("res://data/ui/" + f, {}), names)
	for dir in ["res://assets/mb/sprites", "res://assets/mb/textures"]:
		for f in DirAccess.get_files_at(dir):
			if f.get_extension() != "png":
				continue
			var base := f.get_basename()
			var at := base.rfind(" @")
			if names.has(base.substr(0, at) if at >= 0 else base):
				out.append(dir.path_join(f))
	return out


static func _sprite_names(v: Variant, names: Dictionary) -> void:
	if v is Dictionary:
		for k in v:
			if (k == "sprite" or k == "tex") and v[k] is String and v[k] != "":
				names[v[k]] = true
			else:
				_sprite_names(v[k], names)
	elif v is Array:
		for x in v:
			_sprite_names(x, names)


## Vaste regels voor een map-bundel, bovenop de opname, zodat ook wat de opname toevallig niet zag niet tijdens het
## spelen laadt: alle geluidseffecten (geen muziek) en de prefabs van wapens, tomes, items, passives en personages.
## Geluid: de ogg's en (21-10) de 16-bit-wav's van de korte klanken (scripts/mb_audio_wav.py, SFX.stream_one): zonder de
## wav in de bundel klonk op de Switch de eerste keer per klank de ogg en laadde de wav pas op de achtergrond (een
## bestand openen op de SD). 197 wav's, 26,7 MB PCM [M] (het origineel houdt ze ook als PCM in het geheugen [B]).
func _rule_paths(map_name: String) -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at("res://assets/mb/audio"):
		var p := "res://assets/mb/audio/" + f
		if f.get_extension() in ["ogg", "wav"] and not _music.has(p):
			out.append(p)
	for cls in ICON_CLASSES:
		for so in _data.all(cls):
			_refs_in(so, out, "GameObject:")
	# aanval-prefabs van de vijanden van deze map (EnemyData.maps) en van de bazen uit de tijdlijnen van zijn stages
	# (SpecialAttackController laadt ze pas bij de eerste aanval)
	out.append_array(RULE_EXTRA)
	var md: Dictionary = _data.so("MapData", map_name)
	var e_map := str(md.get("eMap", ""))
	var enemies := {}
	for sref in md.get("stages", []):
		var tl: Variant = (_data.ref(sref) as Dictionary).get("stageTimeline", {})
		for m in RegEx.create_from_string("EnemyData:([^\"@]+)").search_all(JSON.stringify(tl)):
			enemies[m.get_string(1)] = true
	for ed in _data.all("EnemyData"):
		if enemies.has(str(ed.get("m_Name", ""))) or (e_map != "" and str(ed.get("maps", "")).split("|").has(e_map)):
			_refs_in(ed, out, "GameObject:")
	# doorzichtige materialen van bomen en andere CameraFadeObject's (camera_fade.gd laadt ze pas als de camera erachter
	# komt; 22 kleine materialen)
	for f in DirAccess.get_files_at("res://data/_components/CameraFadeObject"):
		if f.get_extension() == "json":
			var cf: Dictionary = _data.load_json("res://data/_components/CameraFadeObject/" + f, {})
			var fp: String = _data.asset(cf.get("fadeMaterial", ""))
			if fp != "":
				out.append(fp)
	# assets die een script bij naam laadt (bv. de materialen van de power-ups in powerup_fx.gd)
	var re := RegEx.create_from_string("\"(res://assets/mb/[^\"%]+[.](?:tres|tscn|png|obj|ogg))\"")
	var gds: Array = []
	_files_with_ext("res://scripts", "gd", gds)
	for f in gds:
		for m in re.search_all(FileAccess.get_file_as_string(f)):
			out.append(m.get_string(1))
	return out


## De effecten per bundel: de opname (manifest "fx") en voor een map-bundel de vaste regel (_fx_rule_paths), zonder wat
## een eerdere bundel al heeft.
func _fx_lists(order: Array, man: Dictionary) -> Dictionary:
	var out := {}
	var seen := {}
	for b in order:
		var l: Array = []
		var want: Array = ((man.get("fx", {}) as Dictionary).get(b, []) as Array).duplicate()
		if str(b).begins_with("map_"):
			want.append_array(_fx_rule_paths(str(b).trim_prefix("map_")))
		for p in want:
			if not seen.has(p) and FileAccess.file_exists(str(p)):
				seen[p] = true
				l.append(p)
		out[b] = l
		_say("effecten %s: %d (opname %d)" % [b, l.size(), ((man.get("fx", {}) as Dictionary).get(b, []) as Array).size()])
	return out


## Vaste regel voor de effecten van een map-bundel, bovenop de opname: EXTRA_FX, elke volledige verwijzing
## "GameObject:Naam@bestand#id" in de scripts (bv. ExecuteEffect, BloodmarkFx), de velden van FX_COMPONENTS die een
## script bij naam noemt (bv. chainLightningFx, bananaQuest, chargeShrineSpawns) en de prefabs uit de MapData van de map
## (de shrines die hij neerzet). Alleen wat in de effect-export staat (assets/mb/fx/_index.json).
func _fx_rule_paths(map_name: String) -> Array:
	var idx: Dictionary = _data.load_json("res://assets/mb/fx/_index.json", {})
	var out := {}
	for n in EXTRA_FX:
		if idx.has(n):
			out[idx[n]] = true
	var src := ""
	var gds: Array = []
	_files_with_ext("res://scripts", "gd", gds)
	for f in gds:
		if not _skip_script(str(f)):
			src += FileAccess.get_file_as_string(str(f))
	var re := RegEx.create_from_string("GameObject:([^\"@]*)@([^\"#]+)#(\\d+)")
	for m in re.search_all(src):
		_fx_ref(idx, m, out)
	var e_map := str(_data.so("MapData", map_name).get("eMap", ""))
	for c in FX_COMPONENTS:
		var d: Dictionary = _data.component(c[0], c[1])
		for k in d:
			if FX_FIELD_MAPS.has(k) and not (FX_FIELD_MAPS[k] as Array).has(e_map):
				continue
			if src.contains("\"%s\"" % k):
				for m in re.search_all(JSON.stringify(d[k])):
					_fx_ref(idx, m, out)
	for m in re.search_all(JSON.stringify(_data.so("MapData", map_name))):
		_fx_ref(idx, m, out)
	return out.keys()


static func _fx_ref(idx: Dictionary, m: RegExMatch, out: Dictionary) -> void:
	var p: Variant = idx.get("GameObject:%s#%s" % [m.get_string(2), m.get_string(3)], idx.get(m.get_string(1)))
	if p is String and p != "":
		out[p] = true


## Wat in "stage_scripts" mag: scripts en de eigen scènes (res://scenes), geen gereedschap of tests.
static func _stage_res(p: String) -> bool:
	return (p.get_extension() == "gd" or (p.begins_with("res://scenes/") and p.get_extension() == "tscn")) \
			and not _skip_script(p)


## Scripts die niet in het spel horen (gereedschap en tests): niet in de lijsten van de bundels. Testscripts zijn
## test_*.gd en *_test.gd (bv. scripts/fx/fx_test.gd), plus de mappen test en tests. Zelfde regel als Data.is_test_script.
static func _skip_script(p: String) -> bool:
	return p.begins_with("res://scripts/tools/") or p.contains("/test/") or p.contains("/tests/") \
			or p.get_file().begins_with("test_") or p.get_file().get_basename().ends_with("_test")


static func _files_with_ext(dir: String, ext: String, out: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.get_extension() == ext:
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_files_with_ext(dir.path_join(d), ext, out)


## Verwijzingen van één soort ("Texture2D:", "GameObject:") in een ScriptableObject naar hun res://-pad.
func _refs_in(v: Variant, out: Array, prefix: String) -> void:
	if v is Dictionary:
		for k in v:
			_refs_in(v[k], out, prefix)
	elif v is Array:
		for x in v:
			_refs_in(x, out, prefix)
	elif v is String and v.begins_with(prefix):
		var p: String = _data.asset(v)
		if p != "":
			out.append(p)


# ------------------------------------------------------------------------------------------------ opnemen

## Speelt de vaste routes headless met --verbose en scripts/tools/bundle_record.gd, en schrijft per bundel de
## resources die daar voor het eerst laden naar bundles/manifest.json.
func _record() -> bool:
	var t0 := Time.get_ticks_msec()
	var flows: Array = [
		{"name": "menu", "args": ["--no-save", "--unlock-all", "--bundle-record-menu"]},
		{"name": "die", "args": ["--no-save", "--bundle-record-die", "30"]},
		{"name": "tier2", "boot_as": "map_MapForest", "args": ["--autotest", "240", "--autotest-god", "--autotest-boss",
			"90", "--autotest-killboss", "--autotest-tier", "1", "--autotest-interact"]},
		{"name": "final", "boot_as": "final", "scene": "res://scenes/stage/test_final_boss.tscn", "args": ["--autotest",
			"150", "--autotest-god", "--autotest-bossfight", "--autotest-interact"]},
		{"name": "tier3", "boot_as": "map_MapForest", "args": ["--autotest", "330", "--autotest-god", "--autotest-boss",
			"40", "--autotest-killboss", "--autotest-bossfight", "--autotest-tier", "2", "--autotest-interact"]},
	]
	for what in ["weapons", "items,powerups"]:
		flows.append({"name": "give_" + what.get_slice(",", 0), "boot_as": "map_MapForest", "args": ["--autotest", "60",
			"--autotest-god", "--autotest-interact", "--bundle-record-give", what]})
	for cd in _data.all("CharacterData"):
		var cn := str(cd.get("m_Name", ""))
		flows.append({"name": "char_" + cn, "boot_as": "map_MapForest", "args": ["--autotest", "45", "--autotest-god",
			"--autotest-character", cn, "--autotest-interact"]})
	var log_dir := ProjectSettings.globalize_path(OUT_DEFAULT + "record/")
	DirAccess.make_dir_recursive_absolute(log_dir)
	var project := ProjectSettings.globalize_path("res://")
	var queue := flows.duplicate()
	var running := {}          # pid -> flow
	while not queue.is_empty() or not running.is_empty():
		while running.size() < RECORD_PARALLEL and not queue.is_empty():
			var fl: Dictionary = queue.pop_front()
			# --quit-after: een opname die blijft hangen stopt na ~11 min speeltijd vanzelf
			var a: Array = ["--headless", "--verbose", "--path", project, "--fixed-fps", "60", "--quit-after", "40000",
				"--log-file", log_dir.path_join(str(fl.name) + ".log")]
			if fl.has("scene"):
				a.append(fl.scene)
			a.append_array(["--", "--no-bundles", "--bundle-record"])
			a.append_array(fl.args)
			var pid := OS.create_process(OS.get_executable_path(), PackedStringArray(a))
			if pid <= 0:
				push_error("build_bundles: kan %s niet starten" % fl.name)
				return false
			running[pid] = fl
			fl["started"] = Time.get_ticks_msec()
			print("build_bundles: opname ", fl.name)
		OS.delay_msec(250)
		for pid in running.keys():
			if not OS.is_process_running(pid):
				running.erase(pid)
			elif Time.get_ticks_msec() - int(running[pid].started) > RECORD_TIMEOUT_MS:
				# vastgelopen (gebeurde een keer na het sterfscherm): stoppen, de log tot dan telt mee
				push_warning("build_bundles: opname %s gestopt na %d s" % [running[pid].name, RECORD_TIMEOUT_MS / 1000])
				OS.kill(pid)
				running.erase(pid)
	# logs lezen: eerste fase waarin een pad laadt
	var order := ["boot", "map_MapForest", "final"]
	var sets := {}
	for b in order:
		sets[b] = {}
	var re := RegEx.create_from_string("^Loading resource: (.+?) remapped: ")
	var play_scripts := {}
	var stage_scripts := {}   # scripts en eigen scènes die in een map-fase laden vóór "[bundle] play" (stage bouwen)
	var fx_sets := {}         # bundel -> {effect-JSON: true} (Data.json_copy meldt "[bundle] fx <pad>")
	var shader_sets := {}     # bundel -> {shader: true}
	for fl in flows:
		var lf := log_dir.path_join(str(fl.name) + ".log")
		if not FileAccess.file_exists(lf):
			push_warning("build_bundles: geen log van " + str(fl.name))
			continue
		var phase := str(fl.get("boot_as", "boot"))
		var f := FileAccess.open(lf, FileAccess.READ)
		var n := 0
		var in_play := false
		while not f.eof_reached():
			var line := f.get_line()
			if line == "[bundle] play":
				in_play = true
				continue
			if line.begins_with("[bundle] fx "):
				var fp := line.trim_prefix("[bundle] fx ").strip_edges()
				if not fp.get_file().begins_with("_"):         # _index.json en _shaders.json zijn geen effect
					if not fx_sets.has(phase):
						fx_sets[phase] = {}
					(fx_sets[phase] as Dictionary)[fp] = true
				continue
			if line.begins_with("[bundle] phase "):
				in_play = false
				var ph := line.trim_prefix("[bundle] phase ").strip_edges()
				phase = str(fl.get("boot_as", "boot")) if ph == "boot" and fl.has("boot_as") else ph
				if not sets.has(phase):
					sets[phase] = {}
					order.append(phase)
				continue
			var m := re.search(line)
			if m and in_play and phase != "boot" and m.get_string(1).get_extension() == "gd":
				play_scripts[m.get_string(1)] = true
			elif m and phase.begins_with("map_") and _stage_res(m.get_string(1)):
				stage_scripts[m.get_string(1)] = true
			if m and m.get_string(1).get_extension() in ["gdshader", "gdshaderinc"]:
				if not shader_sets.has(phase):
					shader_sets[phase] = {}
				(shader_sets[phase] as Dictionary)[m.get_string(1)] = true
			if m and _bundleable(m.get_string(1)):
				(sets[phase] as Dictionary)[m.get_string(1)] = true
				n += 1
		_say("opname %s: %d loads" % [fl.name, n])
	var ps: Array = play_scripts.keys()
	ps.sort()
	var ss: Array = stage_scripts.keys()
	ss.sort()
	var man := {"_info": "Gemaakt door scripts/tools/build_bundles.gd --record (%s). Per bundel de resources die daar voor het eerst laden; de bouwer voegt afhankelijkheden en vaste regels toe. play_scripts: scripts die pas tijdens het spelen laden; Data.load_bundle laadt ze bij de map-bundel alvast. stage_scripts: scripts en eigen scènes die bij het bouwen van de eerste stage laden (wat ze nodig hebben laadt mee); Data laadt ze in het hoofdmenu op de achtergrond (wat dan al geladen is slaat hij over). fx: de effecten per bundel, voor scripts/stage/warmup.gd. shaders: de shaders per bundel; Data houdt ze vast zolang de bundel er is (niet steeds opnieuw compileren)." % Time.get_datetime_string_from_system(), "order": order, "play_scripts": ps, "stage_scripts": ss}
	var seen := {}
	var seen_fx := {}
	var fx := {}
	var shaders := {}
	for b in order:
		var lsh: Array = []
		for p in (shader_sets.get(b, {}) as Dictionary).keys():
			if not seen.has(p):
				seen[p] = true
				lsh.append(p)
		lsh.sort()
		shaders[b] = lsh
		var l: Array = []
		for p in (sets[b] as Dictionary).keys():
			if not seen.has(p):
				seen[p] = true
				l.append(p)
		l.sort()
		man[b] = l
		var lf: Array = []
		for p in (fx_sets.get(b, {}) as Dictionary).keys():
			if not seen_fx.has(p):
				seen_fx[p] = true
				lf.append(p)
		lf.sort()
		fx[b] = lf
		_say("manifest %s: %d resources, %d effecten" % [b, l.size(), lf.size()])
	man["fx"] = fx
	man["shaders"] = shaders
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(MANIFEST.get_base_dir()))
	var mf := FileAccess.open(MANIFEST, FileAccess.WRITE)
	if mf == null:
		push_error("build_bundles: kan %s niet schrijven" % MANIFEST)
		return false
	mf.store_string(JSON.stringify(man, "\t") + "\n")
	_say("manifest: %d play_scripts, %d stage_scripts" % [ps.size(), ss.size()])
	_say("opname klaar in %.0f s" % ((Time.get_ticks_msec() - t0) / 1000.0))
	return true
