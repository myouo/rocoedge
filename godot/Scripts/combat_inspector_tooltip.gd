extends Control
class_name RocoEdgeCombatInspectorTooltip

@export var adaptive_desktop := false
@export var docked := false
const STAT_NAMES: PackedStringArray = ["精力", "物攻", "物防", "魔攻", "魔防", "速度"]
# Authored content insets (Margin's 10px sides, 6px top/bottom) and the widest
# desktop panel. A skill analysis is hover-only, so a narrower, denser panel
# shows more of it before the scroll region begins.
const CONTENT_MARGIN_X := 20.0
const CONTENT_MARGIN_Y := 12.0
const DESKTOP_MAX_WIDTH := 440.0
var _anchor := Rect2()
var _focus_anchor := Rect2()
var _safe := Rect2()
var _measure_pending := false
# A pet hover shows the six-stat table alone; the title and description stay
# hidden so the panel is exactly that table.
var _stats_only := false
# The mobile tooltip scene has no Stats node; every stats call stays a no-op.
var _stats: VBoxContainer = null
var _stats_caption: Label = null
var _stats_grid: GridContainer = null
# The desktop tooltip's property-set mark row; the mobile scene has no icons.
var _properties: HFlowContainer = null
# A mark hover names the pet that owns the mark. Its row exists only in the
# desktop scene; every other hover and the mobile tooltip keep it hidden.
var _source: HBoxContainer = null
var _source_portrait: RocoEdgeOfficialRemoteImage = null
var _source_name: Label = null
var _pixel_stretch := 1.0
var _mobile_dp_scale := 0.0
var _crisp_pixel_enabled := true


func set_crisp_pixel_enabled(enabled: bool) -> void:
	if _crisp_pixel_enabled == enabled: return
	_crisp_pixel_enabled = enabled
	_apply_pixel_transform(_pixel_stretch)


## Mobile tap details render at an independent physical dp scale instead of
## shrinking with the inspector layout. Passing 0.0 returns to desktop sizing.
func set_mobile_dp_scale(dp_scale: float) -> void:
	var target := clampf(dp_scale, 0.5, 4.0) if dp_scale > 0.05 else 0.0
	if absf(target - _mobile_dp_scale) < 0.001: return
	_mobile_dp_scale = target
	_apply_pixel_transform(_pixel_stretch)


## Keeps desktop tooltip text at an exact 1:1 physical-pixel transform even
## when the root viewport applies canvas_items stretch (e.g. 1600x900 -> 1920x1080).
func set_pixel_stretch(stretch: float) -> void:
	var target := stretch if adaptive_desktop and stretch > 0.05 and absf(stretch - 1.0) >= 0.002 else 1.0
	if absf(target - _pixel_stretch) < 0.0005: return
	_pixel_stretch = target
	_apply_pixel_transform(target)


func _apply_pixel_transform(stretch: float) -> void:
	if docked:
		oversampling_with_scale = CanvasItem.OVERSAMPLING_WITH_SCALE_ENABLED
		scale = Vector2.ONE
		_apply_text_filter(false)
		return
	if _mobile_dp_scale > 0.05:
		oversampling_with_scale = CanvasItem.OVERSAMPLING_WITH_SCALE_ENABLED
		scale = Vector2.ONE * _mobile_dp_scale
		_apply_text_filter(false)
		if visible: _fit_to_safe_rect()
		return
	var effective := stretch if _crisp_pixel_enabled else 1.0
	oversampling_with_scale = CanvasItem.OVERSAMPLING_WITH_SCALE_ENABLED if _crisp_pixel_enabled else CanvasItem.OVERSAMPLING_WITH_SCALE_DISABLED
	scale = Vector2.ONE if is_equal_approx(effective, 1.0) else Vector2(1.0 / effective, 1.0 / effective)
	_apply_text_filter(_crisp_pixel_enabled)
	if visible: _fit_to_safe_rect()


func _apply_text_filter(nearest: bool) -> void:
	if not is_node_ready(): return
	var filter := CanvasItem.TEXTURE_FILTER_NEAREST if nearest else CanvasItem.TEXTURE_FILTER_PARENT_NODE
	var title := get_node_or_null("Margin/Content/Title") as Control
	if title != null: title.texture_filter = filter
	var body := get_node_or_null("Margin/Content/Description") as Control
	if body != null: body.texture_filter = filter
	if _source != null:
		var cap := _source.get_node_or_null("Caption") as Control
		if cap != null: cap.texture_filter = filter
		if _source_name != null: _source_name.texture_filter = filter
	if _stats_caption != null: _stats_caption.texture_filter = filter
	if _stats_grid != null:
		for child: Node in _stats_grid.get_children():
			if child is Control:
				(child as Control).texture_filter = filter

func _ready() -> void:
	$Margin/Content/Description.resized.connect(_schedule_measure)
	$Margin/Content/Title.resized.connect(_schedule_measure)
	_stats = get_node_or_null("Margin/Content/Stats") as VBoxContainer
	if _stats != null:
		_stats.resized.connect(_schedule_measure)
		_stats_caption = _stats.get_node("StatsCaption") as Label
		_stats_grid = _stats.get_node("StatsGrid") as GridContainer
	_properties = get_node_or_null("Margin/Content/Properties") as HFlowContainer
	if _properties != null:
		_properties.resized.connect(_schedule_measure)
	_source = get_node_or_null("Margin/Content/Source") as HBoxContainer
	if _source != null:
		_source_portrait = _source.get_node("Portrait") as RocoEdgeOfficialRemoteImage
		_source_name = _source.get_node("Pet") as Label
		_source.resized.connect(_schedule_measure)
	if docked:
		_apply_docked_typography()
	_apply_text_filter(not docked and _mobile_dp_scale <= 0.05 and _crisp_pixel_enabled)


## Docked inside the mobile companion panel (inside `Layout` scaled by ~0.70),
## boost authored font sizes so text reads crisply at ~13-17 screen px.
func _apply_docked_typography() -> void:
	var title := get_node_or_null("Margin/Content/Title") as Label
	if title != null:
		title.add_theme_font_size_override("font_size", 24)
		title.custom_minimum_size = Vector2(0, 34)
	var body := get_node_or_null("Margin/Content/Description") as RichTextLabel
	if body != null:
		body.add_theme_font_size_override("normal_font_size", 19)
		body.add_theme_constant_override("line_separation", 4)
	if _source != null:
		var cap := _source.get_node_or_null("Caption") as Label
		if cap != null: cap.add_theme_font_size_override("font_size", 17)
		if _source_name != null: _source_name.add_theme_font_size_override("font_size", 17)
		if _source_portrait != null: _source_portrait.custom_minimum_size = Vector2(26, 26)
	if _stats_caption != null:
		_stats_caption.add_theme_font_size_override("font_size", 18)
	if _stats_grid != null:
		for child: Node in _stats_grid.get_children():
			if child is Label:
				(child as Label).add_theme_font_size_override("font_size", 18)


## The property icons are host-downloaded like every other inspector artwork;
## a rebind clears their current intent while the authored slots stay in place.
func bind(runtime_host: Variant) -> void:
	_show_mark_properties(null)
	_show_mark_source(null)
	if _properties == null and _source_portrait == null: return
	if _properties != null:
		for child: Node in _properties.get_children():
			(child as RocoEdgeOfficialRemoteImage).bind(runtime_host)
	if _source_portrait != null: _source_portrait.bind(runtime_host)


## Shows the hovered pet's six stats. A known panel — the account's own bag
## entry recorded at battle start — replaces the theoretical range with the
## concrete value; an opponent keeps its race value with both extremes. A
## missing projection shows its reason instead of zero-filled rows. The caption
## exists only to carry that reason.
func show_stats(extremes: Variant, panel: RocoEdgeCombatReadSpiritPanel) -> void:  # dynamic: duck-typed host DTO, absent on an older extension.
	if _stats == null or _stats_grid == null or _stats_caption == null: return
	var rows: Variant = []  # dynamic: the host DTO's typed rows, validated below.
	if extremes != null and bool(extremes.call(&"available")):
		rows = extremes.call(&"rows")
	if not (rows is Array and (rows as Array).size() == STAT_NAMES.size()):
		var reason := "宿主未返回六维资料"
		if extremes != null: reason = str(extremes.call(&"reason"))
		_stats_grid.visible = false
		_stats_caption.text = "六维不可用：%s" % reason
		_stats_caption.visible = true
		_stats.visible = true
		_schedule_measure()
		return
	var values := PackedInt64Array()
	if panel != null:
		values = PackedInt64Array([panel.hp(), panel.pa(), panel.pd(), panel.ma(), panel.md(), panel.sp()])
	var concrete := values.size() == STAT_NAMES.size()
	_stats_caption.text = ""
	_stats_caption.visible = false
	_stats_grid.columns = 3 if concrete else 4
	_stat_header("Min").text = "数值" if concrete else "最低"
	_stat_header("Max").visible = not concrete
	for index in range(STAT_NAMES.size()):
		var row: Variant = (rows as Array)[index]
		_stat_label(index, "Stat").text = STAT_NAMES[index]
		_stat_label(index, "Race").text = str(row.call(&"race"))
		_stat_label(index, "Min").text = str(values[index]) if concrete else str(row.call(&"minimum"))
		_stat_label(index, "Max").text = str(row.call(&"maximum"))
		_stat_label(index, "Max").visible = not concrete
	_stats_grid.visible = true
	_stats.visible = true
	_schedule_measure()


## A pet hover carries the six-stat table and nothing else: the title and the
## description stay hidden, and the panel is sized to the table (or to the
## unavailability reason).
func show_stats_only(extremes: Variant, panel: RocoEdgeCombatReadSpiritPanel, anchor: Rect2, safe: Rect2, source := Rect2()) -> void:  # dynamic: duck-typed host DTO, absent on an older extension.
	if _stats == null or (not docked and not safe.has_area()):
		close()
		return
	_show_mark_properties(null)
	_show_mark_source(null)
	_stats_only = true
	$Margin/Content/Title.visible = false
	$Margin/Content/Description.visible = false
	show_stats(extremes, panel)
	if docked:
		visible = true
		return
	_anchor = source if source.has_area() else anchor
	_focus_anchor = anchor
	var inset := minf(8.0, minf(safe.size.x, safe.size.y) / 4.0)
	_safe = safe.grow(-inset)
	var stats := _stats_min_size()
	var width := minf(clampf(stats.x + CONTENT_MARGIN_X, 128.0, DESKTOP_MAX_WIDTH), _safe_local_limit().x)
	custom_minimum_size = Vector2(width, maxf(36.0, stats.y + CONTENT_MARGIN_Y))
	size = custom_minimum_size
	visible = true
	_fit_to_safe_rect()
	_schedule_measure()


func hide_stats() -> void:
	if _stats == null: return
	_stats.visible = false
	_schedule_measure()


func _stat_header(column: String) -> Label:
	return _stats_grid.get_node("Header" + column) as Label


func _stat_label(row: int, column: String) -> Label:
	return _stats_grid.get_node("Row%d%s" % [row, column]) as Label


func _stats_min_size() -> Vector2:
	return _stats.get_combined_minimum_size() if _stats != null and _stats.visible else Vector2.ZERO


func show_details(title: String, description: String, anchor: Rect2, safe: Rect2, source := Rect2()) -> void:
	_show_mark_properties(null)
	_show_mark_source(null)
	_reveal_details(title, description, anchor, safe, source)


## A property-set mark hover adds its absorbed official property icons beneath
## the count. The set is typed shared state; this panel only selects artwork.
## A sourced mark also names the pet that owns it, with that pet's own portrait.
func show_mark(title: String, description: String, mark: RocoEdgeCombatReadMark, anchor: Rect2, safe: Rect2, source := Rect2(), source_pet: RocoEdgeCombatInspectorPet = null) -> void:
	_show_mark_properties(mark)
	_show_mark_source(source_pet, mark.source() if mark != null else null)
	_reveal_details(title, description, anchor, safe, source)


## The row keeps the mark's typed source identity; the panel binds the portrait
## and display name, colors opponent sources red vs own sources blue via theme
## variations, and hides the row for battle-wide marks.
func _show_mark_source(pet: RocoEdgeCombatInspectorPet, source: RocoEdgeCombatReadMarkSource = null) -> void:
	if _source == null: return
	_source.visible = pet != null
	if _source_portrait != null:
		if pet != null:
			_source_portrait.load_spirit_icon(pet.portrait_id())
		else:
			_source_portrait.show_local(null)
	if _source_name != null:
		_source_name.text = pet.display_name() if pet != null else ""
		if pet == null or source == null:
			_source_name.theme_type_variation = &"InspectorToolHint"
		elif source.side().kind() == RocoEdgeCombatReadSideKind.RIVAL:
			_source_name.theme_type_variation = &"InspectorMarkSourceRival"
		else:
			_source_name.theme_type_variation = &"InspectorMarkSourceOwn"


func _source_min_size() -> Vector2:
	return _source.get_combined_minimum_size() if _source != null and _source.visible else Vector2.ZERO


func _show_mark_properties(mark: RocoEdgeCombatReadMark) -> void:
	if _properties == null: return
	var properties: Array[RocoEdgeCombatReadProperty] = []
	if mark != null: properties = mark.properties()
	var icons := _properties.get_children()
	for index in range(icons.size()):
		var icon := icons[index] as RocoEdgeOfficialRemoteImage
		if index < properties.size():
			icon.visible = true
			icon.load_property_icon(properties[index].id())
		else:
			icon.visible = false
			icon.show_local(null)
	_properties.visible = not properties.is_empty()


func _properties_min_size() -> Vector2:
	return _properties.get_combined_minimum_size() if _properties != null and _properties.visible else Vector2.ZERO


func _reveal_details(title: String, description: String, anchor: Rect2, safe: Rect2, source := Rect2()) -> void:
	description = RocoEdgeTooltipBubble.plain_text(description).strip_edges()
	if not docked and not safe.has_area():
		close()
		return
	# A skill, mark or equipment hover keeps its authored title and description;
	# the same panel may have been left in the pet table's stats-only shape.
	_stats_only = false
	$Margin/Content/Title.visible = true
	$Margin/Content/Description.visible = true
	if $Margin/Content/Title.text != title: $Margin/Content/Title.text = title
	if $Margin/Content/Description.text != description:
		$Margin/Content/Description.text = description
		$Margin/Content/Description.scroll_to_line(0)
	if docked:
		visible = true
		return
	_anchor = source if source.has_area() else anchor
	_focus_anchor = anchor
	var inset := minf(8.0, minf(safe.size.x, safe.size.y) / 4.0)
	_safe = safe.grow(-inset)
	var body_font: Font = $Margin/Content/Description.get_theme_font("normal_font")
	var body_size: int = $Margin/Content/Description.get_theme_font_size("normal_font_size")
	var natural_width := body_font.get_multiline_string_size(description, HORIZONTAL_ALIGNMENT_LEFT, -1, body_size).x
	var title_width: float = $Margin/Content/Title.get_theme_font("font").get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, $Margin/Content/Title.get_theme_font_size("font_size")).x
	var stats := _stats_min_size()
	var properties := _properties_min_size()
	var source_size := _source_min_size()
	var width := minf(clampf(maxf(maxf(maxf(maxf(natural_width, title_width), stats.x), source_size.x), properties.x) + CONTENT_MARGIN_X + 8.0, 128.0, DESKTOP_MAX_WIDTH if adaptive_desktop else 360.0), _safe_local_limit().x)
	var side_space := maxf(_anchor.position.x - _safe.position.x - 8.0, _safe.end.x - _anchor.end.x - 8.0)
	if not adaptive_desktop and side_space >= 180.0: width = minf(width, side_space)
	var title_font: Font = $Margin/Content/Title.get_theme_font("font")
	var scrollbar_width: float = $Margin/Content/Description.get_v_scroll_bar().get_combined_minimum_size().x
	var body_width := maxf(1.0, width - CONTENT_MARGIN_X - scrollbar_width)
	var title_size: int = $Margin/Content/Title.get_theme_font_size("font_size")
	var content_height: float = body_font.get_multiline_string_size(description, HORIZONTAL_ALIGNMENT_LEFT, body_width, body_size).y
	var title_height: float = title_font.get_multiline_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, maxf(1.0, width - CONTENT_MARGIN_X), title_size).y
	if not adaptive_desktop: title_height = minf(title_height, title_font.get_height(title_size) * 2.0)
	var stats_height: float = stats.y + 6.0 if stats.y > 0.0 else 0.0
	var properties_height: float = properties.y + 6.0 if properties.y > 0.0 else 0.0
	var source_height: float = source_size.y + 4.0 if source_size.y > 0.0 else 0.0
	var height := minf(maxf(72.0, content_height + title_height + stats_height + source_height + properties_height + (18.0 if adaptive_desktop else 22.0)), _height_limit())
	custom_minimum_size = Vector2(width, height)
	size = custom_minimum_size
	visible = true
	_fit_to_safe_rect()
	# Container layout can change the final minimum size after text wrapping.
	_schedule_measure()

func _schedule_measure() -> void:
	if docked or not visible or not is_inside_tree() or _measure_pending: return
	_measure_pending = true
	call_deferred("_measure_content")

func _measure_content() -> void:
	_measure_pending = false
	if not visible or not is_inside_tree(): return
	var stats := _stats_min_size()
	var properties := _properties_min_size()
	var source_size := _source_min_size()
	var height := 0.0
	if _stats_only:
		height = minf(maxf(36.0, stats.y + CONTENT_MARGIN_Y), _height_limit())
	else:
		var title: Label = $Margin/Content/Title
		var body: RichTextLabel = $Margin/Content/Description
		var stats_height: float = stats.y + 6.0 if stats.y > 0.0 else 0.0
		var properties_height: float = properties.y + 6.0 if properties.y > 0.0 else 0.0
		var source_height: float = source_size.y + 4.0 if source_size.y > 0.0 else 0.0
		height = minf(maxf(72.0, title.get_combined_minimum_size().y + body.get_content_height() + stats_height + source_height + properties_height + (18.0 if adaptive_desktop else 22.0)), _height_limit())
	if not is_equal_approx(height, size.y):
		custom_minimum_size.y = height
		size.y = height
	_fit_to_safe_rect()


func _safe_local_limit() -> Vector2:
	if _mobile_dp_scale > 0.05:
		return _safe.size / _mobile_dp_scale
	return _safe.size


func _height_limit() -> float:
	if _mobile_dp_scale > 0.05:
		return minf(560.0, (_safe.size.y / _mobile_dp_scale) * 0.88)
	if not adaptive_desktop: return minf(260.0, _safe.size.y)
	var effective := _pixel_stretch if _crisp_pixel_enabled else 1.0
	return minf(640.0, _safe.size.y * effective * 0.85)


func _fit_to_safe_rect() -> void:
	if not visible: return
	var visual_size := size * scale
	if adaptive_desktop:
		# Prefer beside a sidebar cell, above a footer cell. The panel touches its
		# source region so moving into the single scroll owner never crosses a gap.
		var right := _anchor.end.x + 2.0
		var left := _anchor.position.x - visual_size.x - 2.0
		var above := _anchor.position.y - visual_size.y - 2.0
		var prefer_left := _anchor.get_center().x > _safe.position.x + _safe.size.x * 0.5
		var x := left if prefer_left else right
		var y := _focus_anchor.position.y
		if _anchor.position.y > _safe.position.y + _safe.size.y * 0.65 and above >= _safe.position.y:
			x = _anchor.position.x
			y = above
		elif prefer_left:
			if left < _safe.position.x:
				if right + visual_size.x <= _safe.end.x: x = right
				else:
					x = _anchor.position.x
					y = above if above >= _safe.position.y else _anchor.end.y + 2.0
		elif right + visual_size.x > _safe.end.x:
			if left >= _safe.position.x: x = left
			else:
				x = _anchor.position.x
				y = above if above >= _safe.position.y else _anchor.end.y + 2.0
		var clamped := Vector2(clampf(x, _safe.position.x, maxf(_safe.position.x, _safe.end.x - visual_size.x)), clampf(y, _safe.position.y, maxf(_safe.position.y, _safe.end.y - visual_size.y)))
		position = (clamped * _pixel_stretch).round() / _pixel_stretch if not is_equal_approx(_pixel_stretch, 1.0) else clamped.round()
		return
	var x := _anchor.position.x - visual_size.x - 8.0
	if x < _safe.position.x: x = _anchor.end.x + 8.0
	position = Vector2(clampf(x, _safe.position.x, maxf(_safe.position.x, _safe.end.x - visual_size.x)), clampf(_anchor.position.y, _safe.position.y, maxf(_safe.position.y, _safe.end.y - visual_size.y)))


func close() -> void:
	_show_mark_properties(null)
	_show_mark_source(null)
	visible = false
