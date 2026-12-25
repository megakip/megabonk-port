extends RefCounted
## Eén bestand met alle JSON van res://data en res://assets/mb (de "datapack"), voor de Switch: daar kost elk geopend
## bestand ~10 ms. Gemaakt door scripts/tools/build_bundles.gd; Data (scripts/core/data.gd) leest eruit.
##
## Opbouw (alles little-endian):
##   "MBDP", u32 versie, u64 plek van de index, u32 index gepakt, u32 index uitgepakt, daarna de stukken
##   stuk  = var_to_bytes(JSON.parse_string(tekst)), gepakt met zstd (dezelfde waarden als het lezen van de JSON zelf)
##   index = var_to_bytes({"files": {pad: [plek, gepakt, uitgepakt]}, "dirs": {map: ResourceLoader.list_directory(map)},
##                         "bundles": [naam van elke laadbundel]})
## Een JSON die niet te lezen is staat erin met uitgepakt = -1 (lezen geeft dan null, net als JSON.parse_string).
## open() leest het hele bestand in één keer in het geheugen (10 MB, achter elkaar); een stuk is daarna een slice, geen
## zoeken + lezen. Op de Switch kostte elke kleine lezing na een seek de lader een eigen SD-lezing van 64 KB (~1050 keer
## tot de eerste stage, samen ~67 MB) [B]. Zelfde bytes, dus dezelfde waarden. Lukt dat niet, dan blijft het bestand open
## en leest read() zoals eerst per stuk.

const MAGIC := "MBDP"
const VERSION := 1

var files: Dictionary = {}      # pad -> PackedInt64Array [plek, gepakt, uitgepakt]
var dirs: Dictionary = {}       # map (zonder "/" aan het eind) -> PackedStringArray
var bundles: Array = []         # namen van de laadbundels die naast deze datapack staan
var _f: FileAccess = null
var _lock := Mutex.new()
var _all := PackedByteArray()   # het hele bestand; leeg = per stuk van schijf lezen (_f)


## Opent de datapack; false als hij er niet is of niet klopt.
func open(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	if f.get_buffer(4).get_string_from_ascii() != MAGIC or f.get_32() != VERSION:
		push_warning("DataPack: %s heeft een onbekende opbouw" % path)
		return false
	var at := f.get_64()
	var packed := f.get_32()
	var raw := f.get_32()
	f.seek(at)
	var idx: Variant = bytes_to_var(f.get_buffer(packed).decompress(raw, FileAccess.COMPRESSION_ZSTD))
	if not (idx is Dictionary):
		push_warning("DataPack: index van %s is stuk" % path)
		return false
	files = idx.get("files", {})
	dirs = idx.get("dirs", {})
	bundles = idx.get("bundles", [])
	f.seek(0)
	var whole := f.get_buffer(f.get_length())
	if whole.size() == f.get_length():
		_all = whole                # het bestand gaat dicht (f valt weg)
	else:
		_f = f
	return true


func has(path: String) -> bool:
	return files.has(path)


## De waarde van één JSON, elke keer een nieuwe kopie (zoals JSON.parse_string). null als hij ontbreekt of stuk is.
func read(path: String) -> Variant:
	var e: Variant = files.get(path)
	if e == null or (_all.is_empty() and _f == null):
		return null
	var raw := int(e[2])
	if raw < 0:
		return null
	var buf: PackedByteArray
	if not _all.is_empty():
		buf = _all.slice(int(e[0]), int(e[0]) + int(e[1]))
	else:
		_lock.lock()
		_f.seek(int(e[0]))
		buf = _f.get_buffer(int(e[1]))
		_lock.unlock()
	return bytes_to_var(buf.decompress(raw, FileAccess.COMPRESSION_ZSTD))


## Inhoud van een map zoals ResourceLoader.list_directory die geeft (bestanden en "sub/"), of null als de map er niet
## in staat.
func list_dir(dir: String) -> Variant:
	return dirs.get(dir.trim_suffix("/"))
