@tool
extends EditorPlugin
## Registreert de export-stap van de laadbundels (export_plugin.gd).

var _export: EditorExportPlugin = null


func _enter_tree() -> void:
	_export = preload("res://addons/mb_bundles/export_plugin.gd").new()
	add_export_plugin(_export)


func _exit_tree() -> void:
	if _export:
		remove_export_plugin(_export)
	_export = null
