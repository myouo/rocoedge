extends HFlowContainer
class_name RocoEdgeCombatMarkStrip

## Temporarily hidden combat marks whose final artwork is not yet enabled.
## Only Cynthia (弥迹辛西娅) and Bahamut (巴哈姆特) marks remain hidden.
const HIDDEN_MARK_IDS: PackedStringArray = [
	"cynthia.bud",
	"cynthia.harvest_count",
	"bahamut.qi",
	"bahamut.implant",
]

enum DisplayMode {
	ICON_WITH_TEXT_FALLBACK = 0,
	TEXT_ONLY = 1,
	ICON_ONLY = 2,
	INSPECTOR_COMPACT_TAG = 3,
}

const INSPECTOR_MAX_VISIBLE_SLOTS := 8
const INSPECTOR_TWO_COLUMN_MAX_SLOTS := 6

## Mark slots fill from the start (left) by default, or from the end (right)
## when authored on the own-side battle HUD so both sides mirror across the
## central weather slot. The scene and `_ready` both pin the flow alignments to
## BEGIN or END, so a short row and a partial last row never center.
@export var icon_size: float = 24.0
@export var align_end := false
@export var stack_vertical := false

# The scene authors one row of slots. Keep what fits and expose truncation to
# diagnostics instead of clearing the whole row when a pet carries more marks.
var overflowed := false
var _last_signature := ""
var _rendered := false
var _display_mode := DisplayMode.ICON_ONLY
var _hidden_mark_ids: Dictionary[String, bool] = {}
var _layout_bounds := Vector2.ZERO
var _inspector_dark := false
var _inspector_single_column := false
var _inspector_pixel_scale := 1.0
var _inspector_crisp_pixel := true


func _ready() -> void:
	# Runtime pin in addition to the authored scene values: an overridden scene
	# instance must never re-center a short row or a partial last row.
	alignment = FlowContainer.ALIGNMENT_END if align_end else FlowContainer.ALIGNMENT_BEGIN
	last_wrap_alignment = FlowContainer.LAST_WRAP_ALIGNMENT_END if align_end else FlowContainer.LAST_WRAP_ALIGNMENT_BEGIN
	if _layout_bounds == Vector2.ZERO and size.x > 0.0 and size.y > 0.0:
		_layout_bounds = size
	set_icon_size(icon_size)
	clear()
	queue_sort()


func set_layout_bounds(bounds: Vector2) -> void:
	if _layout_bounds.is_equal_approx(bounds):
		return
	_layout_bounds = bounds
	if _display_mode == DisplayMode.INSPECTOR_COMPACT_TAG:
		_rendered = false
		_last_signature = ""
	elif _rendered:
		_fit_text_tags_to_bounds()


func set_inspector_dark(dark: bool) -> void:
	if _inspector_dark == dark:
		return
	_inspector_dark = dark
	if _display_mode == DisplayMode.INSPECTOR_COMPACT_TAG:
		_rendered = false
		_last_signature = ""


func set_inspector_single_column(single: bool) -> void:
	if _inspector_single_column == single:
		return
	_inspector_single_column = single
	if _display_mode == DisplayMode.INSPECTOR_COMPACT_TAG:
		_rendered = false
		_last_signature = ""


func sync_inspector_pixel_text(pixel_scale: float, crisp: bool) -> void:
	_inspector_pixel_scale = pixel_scale if pixel_scale > 0.05 else 1.0
	_inspector_crisp_pixel = crisp
	if _display_mode != DisplayMode.INSPECTOR_COMPACT_TAG:
		return
	for child: Node in get_children():
		var icon := child as RocoEdgeCombatMarkIcon
		if icon != null:
			icon.sync_inspector_pixel_text(_inspector_pixel_scale, _inspector_crisp_pixel)


func display_mode() -> int:
	return _display_mode


func apply_display_preferences(mode: int, hidden_ids: PackedStringArray) -> void:
	var next_mode := clampi(mode, DisplayMode.ICON_WITH_TEXT_FALLBACK, DisplayMode.INSPECTOR_COMPACT_TAG)
	var next_hidden: Dictionary[String, bool] = {}
	for raw_id: String in hidden_ids:
		var cleaned := raw_id.strip_edges().to_lower()
		if not cleaned.is_empty():
			next_hidden[cleaned] = true
	if next_mode == _display_mode and next_hidden == _hidden_mark_ids:
		return
	_display_mode = next_mode
	_hidden_mark_ids = next_hidden
	_rendered = false
	_last_signature = ""


func _effective_max_width() -> float:
	if _layout_bounds.x > 0.0:
		return _layout_bounds.x
	return size.x if size.x > 0.0 else 0.0


func _estimate_flow_height(max_width: float) -> float:
	var h_sep := float(get_theme_constant("h_separation"))
	var v_sep := float(get_theme_constant("v_separation"))
	var row_w := 0.0
	var row_h := 0.0
	var total_h := 0.0
	var any_visible := false
	for child: Node in get_children():
		var ctrl := child as Control
		if ctrl == null or not ctrl.visible:
			continue
		var item_size := ctrl.custom_minimum_size
		if any_visible and max_width > 0.0 and row_w > 0.0 and row_w + h_sep + item_size.x > max_width + 0.5:
			total_h += row_h + v_sep
			row_w = item_size.x
			row_h = item_size.y
		else:
			row_w = item_size.x if row_w <= 0.0 else row_w + h_sep + item_size.x
			row_h = maxf(row_h, item_size.y)
		any_visible = true
	return total_h + row_h if any_visible else 0.0


func _fit_text_tags_to_bounds() -> void:
	var has_text_tag := false
	for child: Node in get_children():
		var icon := child as RocoEdgeCombatMarkIcon
		if icon != null and icon.visible and icon.is_text_tag_active():
			has_text_tag = true
			break
	if not has_text_tag:
		return
	var max_w := _effective_max_width()
	var slot_w := max_w if stack_vertical and max_w > 0.0 else 0.0
	var align_right := stack_vertical and align_end
	var target_h := icon_size
	for child: Node in get_children():
		var icon := child as RocoEdgeCombatMarkIcon
		if icon != null and icon.visible and icon.is_text_tag_active():
			icon.update_text_tag_height(target_h, max_w, slot_w, align_right)
	if _layout_bounds.y <= 0.0:
		return
	var min_row_h := 22.0
	while target_h > min_row_h and _estimate_flow_height(max_w) > _layout_bounds.y + 0.5:
		target_h = maxf(min_row_h, target_h - 2.0)
		for child: Node in get_children():
			var icon := child as RocoEdgeCombatMarkIcon
			if icon != null and icon.visible and icon.is_text_tag_active():
				icon.update_text_tag_height(target_h, max_w, slot_w, align_right)


func set_icon_size(value: float) -> void:
	icon_size = value
	if _display_mode == DisplayMode.INSPECTOR_COMPACT_TAG:
		return
	var max_pill_width := _effective_max_width()
	var slot_w := max_pill_width if stack_vertical and max_pill_width > 0.0 else 0.0
	var align_right := stack_vertical and align_end
	for child: Node in get_children():
		var icon := child as RocoEdgeCombatMarkIcon
		if icon != null and icon.is_text_tag_active():
			icon.update_text_tag_height(icon_size, max_pill_width, slot_w, align_right)
		elif child is TextureRect:
			(child as TextureRect).custom_minimum_size = Vector2(icon_size, icon_size)
	_fit_text_tags_to_bounds()


func clear() -> void:
	overflowed = false
	_last_signature = ""
	_rendered = false
	for child: Node in get_children():
		(child as RocoEdgeCombatMarkIcon).clear_value()
	hide()


static func _is_mark_hidden(mark_id: String, value: int) -> bool:
	return HIDDEN_MARK_IDS.has(mark_id) or RocoEdgeCombatMarkArt.is_hidden(mark_id, value)


static func _is_mark_renderable(mark_id: String, value: int) -> bool:
	return RocoEdgeCombatMarkPlaceholder.has(mark_id) or RocoEdgeCombatMarkIcon.supports(mark_id, value)


func _is_mark_hidden_for_user(mark_id: String, value: int) -> bool:
	if _hidden_mark_ids.has(mark_id.to_lower()):
		return true
	return _is_mark_hidden(mark_id, value)


static func _is_inactive_boolean_mark(mark: RocoEdgeCombatReadMark, value: int) -> bool:
	var max_opt := mark.maximum()
	return max_opt != null and max_opt.value() == 1 and value <= 0


func _should_skip_mark(mark: RocoEdgeCombatReadMark, value: int) -> bool:
	return _is_inactive_boolean_mark(mark, value) or _is_mark_hidden_for_user(mark.id(), value)


func _can_render_mark(mark_id: String, value: int) -> bool:
	if _display_mode == DisplayMode.TEXT_ONLY or _display_mode == DisplayMode.ICON_WITH_TEXT_FALLBACK or _display_mode == DisplayMode.INSPECTOR_COMPACT_TAG:
		return true
	return _is_mark_renderable(mark_id, value)


func _marks_signature(marks: Array[RocoEdgeCombatReadMark]) -> String:
	var parts := PackedStringArray()
	parts.append("mode=%d:dark=%d:single=%d:w=%d:h=%d" % [
		_display_mode,
		1 if _inspector_dark else 0,
		1 if _inspector_single_column else 0,
		roundi(_layout_bounds.x),
		roundi(_layout_bounds.y),
	])
	for mark: RocoEdgeCombatReadMark in marks:
		var amount := mark.value()
		if amount == null:
			continue
		var value := amount.value()
		if _should_skip_mark(mark, value) or not _can_render_mark(mark.id(), value):
			continue
		var max_value := mark.maximum()
		var max_text := str(max_value.value()) if max_value != null else ""
		var source := mark.source()
		var source_text := "%d:%d" % [source.side().kind(), source.position()] if source != null else ""
		parts.append("%s:%d:%s:%s:%s" % [mark.id(), value, max_text, mark.name(), source_text])
	return "|".join(parts)


func show_marks(marks: Array[RocoEdgeCombatReadMark]) -> void:
	var signature := _marks_signature(marks)
	if _rendered and signature == _last_signature:
		return
	clear()
	_last_signature = signature
	_rendered = true
	if _display_mode == DisplayMode.INSPECTOR_COMPACT_TAG:
		_show_inspector_compact_tags(marks)
		return
	var slot := 0
	var visible_count := 0
	var truncated := false
	for mark: RocoEdgeCombatReadMark in marks:
		var amount := mark.value()
		if amount == null:
			continue
		var value := amount.value()
		if _should_skip_mark(mark, value) or not _can_render_mark(mark.id(), value):
			continue
		if slot >= get_child_count():
			truncated = true
			break
		var icon := get_child(slot) as RocoEdgeCombatMarkIcon
		var accepted := false
		var use_text := _display_mode == DisplayMode.TEXT_ONLY
		if not use_text:
			icon.custom_minimum_size = Vector2(icon_size, icon_size)
			if RocoEdgeCombatMarkPlaceholder.has(mark.id()):
				accepted = icon.show_placeholder(mark.id(), value)
			elif RocoEdgeCombatMarkIcon.supports(mark.id(), value):
				accepted = icon.show_value(mark.id(), value)
		if not accepted and (_display_mode == DisplayMode.TEXT_ONLY or _display_mode == DisplayMode.ICON_WITH_TEXT_FALLBACK):
			var max_opt := mark.maximum()
			var max_val := max_opt.value() if max_opt != null else 0
			var src := mark.source()
			var is_rival := src != null and src.side().kind() == RocoEdgeCombatReadSideKind.RIVAL
			var max_pill_width := _effective_max_width()
			var slot_w := max_pill_width if stack_vertical and max_pill_width > 0.0 else 0.0
			var align_right := stack_vertical and align_end
			accepted = icon.show_text_tag(mark.id(), mark.name(), value, max_val, is_rival, icon_size, max_pill_width, slot_w, align_right)
		if not accepted:
			icon.clear_value()
			continue
		icon.mark = mark
		slot += 1
		visible_count += 1
	overflowed = truncated
	visible = visible_count > 0
	if visible:
		_fit_text_tags_to_bounds()


func _show_inspector_compact_tags(marks: Array[RocoEdgeCombatReadMark]) -> void:
	var renderable: Array[RocoEdgeCombatReadMark] = []
	for mark: RocoEdgeCombatReadMark in marks:
		var amount := mark.value()
		if amount == null:
			continue
		if _should_skip_mark(mark, amount.value()):
			continue
		renderable.append(mark)
	if renderable.is_empty():
		overflowed = false
		visible = false
		return
	var layout_limit := INSPECTOR_MAX_VISIBLE_SLOTS if _inspector_single_column else INSPECTOR_TWO_COLUMN_MAX_SLOTS
	var max_slots := mini(layout_limit, get_child_count())
	var has_overflow := renderable.size() > max_slots and max_slots > 1
	var shown_count := max_slots - 1 if has_overflow else mini(renderable.size(), max_slots)
	var hidden_count := renderable.size() - shown_count
	var slot_count := shown_count + (1 if has_overflow else 0)
	var bounds := _layout_bounds if _layout_bounds.x > 0.0 and _layout_bounds.y > 0.0 else size
	var h_sep := 5
	var v_sep := 5
	var tag_w := bounds.x
	var tag_h := 36.0
	var font_px := 19
	var show_max := false
	if _inspector_single_column:
		if slot_count <= 3:
			h_sep = 5
			v_sep = 5
			tag_w = maxf(64.0, floorf(bounds.x))
			tag_h = maxf(24.0, floorf((bounds.y - 2.0 * float(v_sep)) / 3.0))
			font_px = 21
			show_max = true
		elif slot_count <= 6:
			h_sep = 5
			v_sep = 5
			tag_w = maxf(56.0, floorf((bounds.x - float(h_sep)) / 2.0))
			tag_h = maxf(24.0, floorf((bounds.y - 2.0 * float(v_sep)) / 3.0))
			font_px = 19
			show_max = false
		else:
			h_sep = 5
			v_sep = 4
			tag_w = maxf(56.0, floorf((bounds.x - float(h_sep)) / 2.0))
			tag_h = maxf(22.0, floorf((bounds.y - 3.0 * float(v_sep)) / 4.0))
			font_px = 17
			show_max = false
	else:
		v_sep = 2
		tag_h = minf(49.0, maxf(36.0, floorf(bounds.y - 2.0)))
		if slot_count <= 4:
			h_sep = 5
			tag_w = maxf(80.0, floorf((bounds.x - 3.0 * float(h_sep)) / 4.0))
			font_px = 20
			show_max = true
		else:
			h_sep = 4
			tag_w = maxf(70.0, floorf((bounds.x - 5.0 * float(h_sep)) / 6.0))
			font_px = 18
			show_max = false
	add_theme_constant_override("h_separation", h_sep)
	add_theme_constant_override("v_separation", v_sep)
	var tag_size := Vector2(tag_w, tag_h)
	for index: int in range(shown_count):
		var mark := renderable[index]
		var icon := get_child(index) as RocoEdgeCombatMarkIcon
		var amount := mark.value()
		var max_opt := mark.maximum()
		var max_val := max_opt.value() if max_opt != null else 0
		var src := mark.source()
		var is_rival := src != null and src.side().kind() == RocoEdgeCombatReadSideKind.RIVAL
		icon.show_inspector_tag(
			mark.id(),
			mark.name(),
			amount.value(),
			max_val,
			is_rival,
			_inspector_dark,
			tag_size,
			font_px,
			show_max
		)
		icon.mark = mark
	if has_overflow:
		var overflow_icon := get_child(shown_count) as RocoEdgeCombatMarkIcon
		overflow_icon.show_inspector_overflow(renderable, hidden_count, _inspector_dark, tag_size, font_px)
	overflowed = has_overflow
	visible = slot_count > 0
	if bounds.x > 0.0 and bounds.y > 0.0:
		size = bounds
	sync_inspector_pixel_text(_inspector_pixel_scale, _inspector_crisp_pixel)
	queue_sort()
