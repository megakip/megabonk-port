@tool
extends EditorExportPlugin
## Bij elke export: scripts/tools/build_bundles.gd draaien in een eigen, headless Godot-proces (zo blijft de cache van de
## editor schoon) en de uitkomst (data.mbpack, boot.res, map_*.res, final.res) als res://bundles/<naam> in de export
## zetten. Dan zijn de bundels altijd even nieuw als de data en de assets. Lukt het bouwen niet: een waarschuwing, en
## de export werkt zoals eerst (het spel leest dan losse bestanden). Wat erin zit: res://.godot/mb_bundles/export/report.txt.

const OUT := "res://.godot/mb_bundles/export/"


func _get_name() -> String:
	return "MbBundles"


func _export_begin(_features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
	var out := ProjectSettings.globalize_path(OUT)
	DirAccess.make_dir_recursive_absolute(out)
	for f in DirAccess.get_files_at(out):
		DirAccess.remove_absolute(out.path_join(f))
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script",
		"res://scripts/tools/build_bundles.gd", "--", "--no-save", "--no-bundles", "--out", OUT]
	var output: Array = []
	var t0 := Time.get_ticks_msec()
	var code := OS.execute(OS.get_executable_path(), PackedStringArray(args), output, true)
	if code != 0 or not FileAccess.file_exists(OUT + "data.mbpack"):
		push_warning("MbBundles: bouwen mislukt (code %d), export zonder bundels:\n%s" % [code, "\n".join(PackedStringArray(output))])
		return
	var n := 0
	for f in DirAccess.get_files_at(out):
		if f == "data.mbpack" or f.get_extension() == "res":
			add_file("res://bundles/" + f, FileAccess.get_file_as_bytes(OUT + f), false)
			n += 1
	print("MbBundles: %d bundels in de export (%.0f s)" % [n, (Time.get_ticks_msec() - t0) / 1000.0])
