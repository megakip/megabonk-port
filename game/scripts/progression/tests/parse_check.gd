extends Node
## Laadt alle scripts van wapens en voortgang (parse-fouten komen in de uitvoer).
##   godot --headless --path . res://scenes/progression/parse_check.tscn

const DIRS := ["res://scripts/combat", "res://scripts/progression"]


func _ready() -> void:
	var n := 0
	var bad := 0
	for d in DIRS:
		for f in _walk(d):
			n += 1
			var s: Script = load(f)
			if s == null or not s.can_instantiate():
				bad += 1
				print("PARSE FAIL ", f)
	print("PARSE CHECK: %d scripts, %d fout" % [n, bad])
	get_tree().quit(1 if bad > 0 else 0)


func _walk(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	var da := DirAccess.open(dir)
	if da == null:
		return out
	for f in da.get_files():
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	for sub in da.get_directories():
		out.append_array(_walk(dir.path_join(sub)))
	return out
