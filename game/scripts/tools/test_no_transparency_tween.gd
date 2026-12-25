extends SceneTree
## Bewaakt de valkuil van 19-10-2026: Forward Mobile (de Switch) negeert GeometryInstance3D.transparency [M] (Godot
## 4.7.2: vlak 0,5 met transparency 0 / 0,5 / 0,9 geeft daar 0,214 / 0,214 / 0,214, in Forward+ 0,214 / 0,107 / 0,021).
## Een effect dat zo vervaagt, blijft op de Switch vol zichtbaar en verdwijnt dan in een keer. Vervaag via de alfa van een
## eigen materiaal (CombatFx.fade, enemy_fx._fade). Deze test leest alle scripts onder res://scripts en faalt als:
##   - "transparency" als tween-eigenschap voorkomt (tween_property / tween_method / PropertyTweener met "transparency");
##   - .transparency (of set("transparency"), set_transparency) een getal krijgt in plaats van een TRANSPARENCY_-stand van
##     een materiaal (BaseMaterial3D.TRANSPARENCY_ALPHA en dergelijke zijn goed: dat is de materiaal-eigenschap).
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_no_transparency_tween.gd -- --no-save
## Exit code 0 = PASS. Zelfcontrole: de regels hieronder (SELF_BAD / SELF_GOOD) moeten zelf goed herkend worden.

const ROOT := "res://scripts"
const SELF_PATH := "res://scripts/tools/test_no_transparency_tween.gd"
const SELF_BAD := [
	"\ttw.tween_property(s, \"transparency\", 1.0, 0.2)",
	"\ttw.parallel().tween_property(mi, ^\"transparency\", 1.0, d).set_delay(0.1)",
	"\tc0.transparency = clampf(t, 0.0, 1.0)",
	"\tmi.transparency = 0.5",
	"\tmi.set(\"transparency\", f)",
	"\tmi.set_transparency(0.3)",
	"\tcreate_tween().tween_method(func(v): mi.transparency = v, 0.0, 1.0, 0.3)",
]
const SELF_GOOD := [
	"\tm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA",
	"\tmat.transparency = StandardMaterial3D.TRANSPARENCY_ALPHA_SCISSOR",
	"\t_flat_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA  # commentaar",
	"\tvar tp := tw.tween_property(m, \"albedo_color:a\", 0.0, duration)",
	"\t# vroeger: tw.tween_property(s, \"transparency\", 1.0, 0.2)",
	"## GeometryInstance3D.transparency doet niets in Forward Mobile",
]

var _rx_tween := RegEx.new()
var _rx_assign := RegEx.new()
var _rx_set := RegEx.new()
var passed := 0
var failed := 0


func _initialize() -> void:
	# tween_property / tween_method / PropertyTweener met "transparency" (ook ^"..." en &"...")
	_rx_tween.compile("tween_(property|method)\\s*\\(.*[\\^&]?\"transparency\"|tween_method\\s*\\(.*\\.transparency\\b")
	# x.transparency = / += / -= met iets anders dan een TRANSPARENCY_-stand
	_rx_assign.compile("\\.transparency\\s*([-+*/]?=)\\s*(?!=)(?<rhs>.*)$")
	_rx_set.compile("(\\bset|set_indexed)\\s*\\(\\s*[\\^&]?\"transparency\"\\s*,\\s*(?<rhs>[^)]*)|\\bset_transparency\\s*\\(")
	_go.call_deferred()


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


## Code van een regel zonder commentaar en zonder tekst in strings na een #.
static func _code(line: String) -> String:
	var in_str := ""
	var i := 0
	while i < line.length():
		var c := line[i]
		if in_str != "":
			if c == "\\":
				i += 2
				continue
			if c == in_str:
				in_str = ""
		elif c == "\"" or c == "'":
			in_str = c
		elif c == "#":
			return line.substr(0, i)
		i += 1
	return line


func _is_bad(line: String) -> bool:
	var code := _code(line).strip_edges()
	if code == "" or not code.contains("transparency"):
		return false
	if _rx_tween.search(code) != null:
		return true
	var m := _rx_assign.search(code)
	if m != null:
		var rhs := m.get_string("rhs").strip_edges()
		if not rhs.contains("TRANSPARENCY_"):
			return true
	var s := _rx_set.search(code)
	if s != null:
		var rhs2 := s.get_string("rhs")
		if rhs2 == null or not rhs2.contains("TRANSPARENCY_"):
			return true
	return false


func _scan(dir: String, out: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		var p := dir.path_join(f)
		if f.ends_with(".gd") and p != SELF_PATH:     # deze test zelf: de voorbeeldregels staan in strings
			out.append(p)
	for d in DirAccess.get_directories_at(dir):
		_scan(dir.path_join(d), out)


func _go() -> void:
	await process_frame
	# zelfcontrole van de herkenning
	var self_ok := true
	for l in SELF_BAD:
		if not _is_bad(l):
			self_ok = false
			print("  herkent niet als fout: %s" % l.strip_edges())
	for l in SELF_GOOD:
		if _is_bad(l):
			self_ok = false
			print("  ten onrechte fout: %s" % l.strip_edges())
	check("zelfcontrole (%d foute en %d goede voorbeeldregels)" % [SELF_BAD.size(), SELF_GOOD.size()], self_ok)

	var files: Array = []
	_scan(ROOT, files)
	var hits: Array = []
	for p in files:
		var f := FileAccess.open(p, FileAccess.READ)
		if f == null:
			continue
		var n := 0
		while not f.eof_reached():
			var line := f.get_line()
			n += 1
			if _is_bad(line):
				hits.append("%s:%d: %s" % [p, n, line.strip_edges()])
		f.close()
	for h in hits:
		print("  %s" % h)
	check("%d scripts gelezen" % files.size(), files.size() > 50, "(%d)" % files.size())
	check("geen GeometryInstance3D.transparency of tween op \"transparency\"", hits.is_empty(), "(%d plekken)" % hits.size())
	print("NO TRANSPARENCY TWEEN TEST: %d passed, %d failed" % [passed, failed])
	print("PASS" if failed == 0 else "FAIL")
	quit(0 if failed == 0 else 1)
