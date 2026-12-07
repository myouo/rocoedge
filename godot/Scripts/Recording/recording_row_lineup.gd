class_name RocoEdgeRecordingRowLineup
extends RefCounted

## Paints the replay row's opening rosters and its selected state.
##
## Rows are authored by Tools/generate_recording_panel.py. This helper owns only
## the bounded, per-row binding of those authored nodes, so recording_panel.gd
## keeps its list and transfer responsibilities instead of growing presentation
## code.

const SLOT_COUNT := 6
const SELECTED_NAME := Color(1, 0.92, 0.45, 1)
const IDLE_NAME := Color(0.94, 0.98, 1, 1)
const SELECTED_META := Color(1, 0.93, 0.78, 1)
const IDLE_META := Color(0.72, 0.94, 1, 1)
const SELECTED_TYPE := Color(1, 0.92, 0.45, 1)
const IDLE_TYPE := Color(1, 0.9, 0.42, 1)


## Bind every authored roster slot in the library to the current host. A host
## without the asset surface (a showcase or a Godot fixture) is passed as null;
## paint_row then shows the authored placeholder instead of requesting pixels.
static func bind_rows(library: Node, host: Variant) -> void:
	var asset_host: Variant = host if host != null and host.has_signal("asset_cached") else null
	for child: Node in library.get_children():
		var row := child as Control
		if row == null or not row.has_node("OwnIcon0"):
			continue
		_bind_side(row, "Own", asset_host)
		_bind_side(row, "Rival", asset_host)


static func _bind_side(row: Control, side: String, asset_host: Variant) -> void:
	for slot: int in range(SLOT_COUNT):
		var icon := row.get_node("%sIcon%d" % [side, slot]) as RocoEdgeOfficialRemoteImage
		icon.bind(asset_host)
		icon.show_local(null)


## Fill both sides of one row. Empty slots are hidden and released; a side with
## no recorded roster shows its explicit "阵容未记录" label.
static func paint_row(
	row: Control,
	own: PackedInt64Array,
	rival: PackedInt64Array,
	host: Variant
) -> void:
	var asset_host: Variant = host if host != null and host.has_signal("asset_cached") else null
	_paint_side(row, "Own", own, asset_host)
	_paint_side(row, "Rival", rival, asset_host)


## Release every portrait and empty label. Called when the panel closes so a
## hidden library does not keep decoded icon textures referenced.
static func clear_rows(library: Node) -> void:
	for child: Node in library.get_children():
		var row := child as Control
		if row == null or not row.has_node("OwnIcon0"):
			continue
		_clear_side(row, "Own")
		_clear_side(row, "Rival")


static func _clear_side(row: Control, side: String) -> void:
	for slot: int in range(SLOT_COUNT):
		(row.get_node("%sFrame%d" % [side, slot]) as Control).visible = false
		(row.get_node("%sIcon%d" % [side, slot]) as RocoEdgeOfficialRemoteImage).show_local(null)
	(row.get_node("%sLineupUnknown" % side) as Label).visible = false


static func _paint_side(
	row: Control, side: String, ids: PackedInt64Array, asset_host: Variant
) -> void:
	for slot: int in range(SLOT_COUNT):
		var frame := row.get_node("%sFrame%d" % [side, slot]) as Control
		var icon := row.get_node("%sIcon%d" % [side, slot]) as RocoEdgeOfficialRemoteImage
		var shown := slot < ids.size()
		frame.visible = shown
		icon.visible = shown
		if not shown:
			icon.show_local(null)
		elif asset_host != null:
			icon.load_spirit_icon(ids[slot])
		else:
			icon.show_placeholder()
	var unknown := row.get_node("%sLineupUnknown" % side) as Label
	unknown.visible = ids.is_empty()


## The selected row owns the dark official plate and the gold arrow; its name
## and metadata warm up so selection is unambiguous at every window size.
static func paint_selection(row: Control, selected: bool) -> void:
	(row.get_node("SelectedFrame") as Control).visible = selected
	(row.get_node("SelectedSurface") as Control).visible = selected
	(row.get_node("Selected") as Control).visible = selected
	(row.get_node("Players") as Label).add_theme_color_override(
		"font_color", SELECTED_NAME if selected else IDLE_NAME
	)
	(row.get_node("Date") as Label).add_theme_color_override(
		"font_color", SELECTED_META if selected else IDLE_META
	)
	(row.get_node("Kind") as Label).add_theme_color_override(
		"font_color", SELECTED_TYPE if selected else IDLE_TYPE
	)
