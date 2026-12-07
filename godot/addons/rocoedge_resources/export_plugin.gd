@tool
extends EditorExportPlugin

var _retired: Dictionary[String, bool] = {}
var _build_only: Dictionary[String, bool] = {}

func _get_name() -> String:
	return "RocoEdgeResources"

func _supports_platform(_platform: EditorExportPlatform) -> bool:
	return true

func _export_begin(_features: PackedStringArray, _debug: bool, _path: String, _flags: int) -> void:
	_retired.clear()
	_build_only.clear()
	# dynamic: generated offline export manifests, checked by check-ui-payloads.mjs.
	var projection: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://Assets/DeferredUI/retired-imports.json"))
	if not projection is Dictionary or projection.get("version") != 1 or not projection.get("excluded") is Array:
		push_error("Deferred UI export exclusions are invalid; run check-ui-payloads.mjs")
		return
	for source: String in projection.excluded:
		_retired[source] = true
	var build_only: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://build-only-assets.json"))
	if not build_only is Dictionary or build_only.get("version") != 1 or not build_only.get("excluded") is Array:
		push_error("Build-only asset exclusions are invalid; run check-ui-payloads.mjs")
		return
	for source: String in build_only.excluded:
		_build_only[source] = true

func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
	if _retired.has(path) or _build_only.has(path):
		skip()

func _export_end() -> void:
	_retired.clear()
	_build_only.clear()
