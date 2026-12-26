extends TextureRect
class_name RocoEdgeCombatMarkIcon

## Only the composition a slot actually displays is instantiated. The authored
## slot used to carry every mark's artwork at once (six prefabs per icon, which
## multiplied across both inspectors' rosters); the mapping is the scene paths
## the old children used.
const COMPOSITION_SCENES: Dictionary[String, String] = {
	"hefu.spirit": "res://Scenes/CombatMarks/HefuSpirit.tscn",
	"fire_king.ruin": "res://Scenes/CombatMarks/FireKingRuin.tscn",
	"x-fate.calculation": "res://Scenes/CombatMarks/XFateCalculation.tscn",
	"yuxie-empress.firepower": "res://Scenes/CombatMarks/YuxieEmpressFirepower.tscn",
	"yuxie-empress.attributes": "res://Scenes/CombatMarks/YuxieEmpressAttributes.tscn",
}

const INSPECTOR_OWN_TEXT_LIGHT := Color(0.113725, 0.247059, 0.478431, 1.0)
const INSPECTOR_OWN_VALUE_LIGHT := Color(0.117647, 0.25098, 0.686275, 1.0)
const INSPECTOR_RIVAL_TEXT_LIGHT := Color(0.486275, 0.176471, 0.137255, 1.0)
const INSPECTOR_RIVAL_VALUE_LIGHT := Color(0.705882, 0.211765, 0.152941, 1.0)
const INSPECTOR_MORE_TEXT_LIGHT := Color(0.278431, 0.333333, 0.411765, 1.0)
const INSPECTOR_OWN_TEXT_DARK := Color(0.843137, 0.905882, 1.0, 1.0)
const INSPECTOR_OWN_VALUE_DARK := Color(0.576471, 0.772549, 0.992157, 1.0)
const INSPECTOR_RIVAL_TEXT_DARK := Color(1.0, 0.85098, 0.839216, 1.0)
const INSPECTOR_RIVAL_VALUE_DARK := Color(0.988235, 0.647059, 0.647059, 1.0)
const INSPECTOR_MORE_TEXT_DARK := Color(0.796078, 0.835294, 0.882353, 1.0)

var mark: RocoEdgeCombatReadMark
var overflow_marks: Array[RocoEdgeCombatReadMark] = []
## The mark whose composition is mounted, so a repaint of the same mark reuses
## it and a different mark replaces it.
var _composition_mark := ""
var _inspector_tag_size := Vector2.ZERO
var _inspector_pad_x := 6.0
var _inspector_name_font_px := 19
var _inspector_value_font_px := 19
var _inspector_pixel_scale := 1.0
var _inspector_crisp_pixel := true


func composition() -> RocoEdgeCombatMarkComposition:
	var slot := _composition_slot()
	if slot == null or not slot.is_mounted():
		return null
	return slot.view() as RocoEdgeCombatMarkComposition


func _composition_slot() -> RocoEdgeViewSlot:
	return get_node_or_null("CompositionSlot") as RocoEdgeViewSlot


func _ensure_composition(mark_id: String, path: String) -> RocoEdgeCombatMarkComposition:
	var slot := _composition_slot()
	if slot == null:
		push_error("Combat mark icon is missing its composition slot")
		return null
	if _composition_mark != mark_id or not slot.is_mounted():
		slot.unmount()
		slot.scene_path = path
		slot.ensure_mounted()
		_composition_mark = mark_id
	return slot.view() as RocoEdgeCombatMarkComposition


func _release_composition() -> void:
	var slot := _composition_slot()
	if slot != null and slot.is_mounted():
		slot.unmount()
	_composition_mark = ""


static func supports(mark_id: String, value: int) -> bool:
	return COMPOSITION_SCENES.has(mark_id) or RocoEdgeCombatMarkArt.has_art(mark_id, value)


const TEXT_PILL_CHROME_X := 34.0
const TEXT_PILL_CHROME_Y := 6.0
const TEXT_PILL_OWN_NAME_COLOR := Color(0.952941, 0.980392, 1.0, 0.98)
const TEXT_PILL_OWN_VALUE_COLOR := Color(1.0, 0.901961, 0.478431, 1.0)
const TEXT_PILL_OWN_OUTLINE_COLOR := Color(0.0196078, 0.0431373, 0.109804, 0.8)
const TEXT_PILL_RIVAL_NAME_COLOR := Color(1.0, 0.952941, 0.960784, 0.98)
const TEXT_PILL_RIVAL_VALUE_COLOR := Color(1.0, 0.882353, 0.517647, 1.0)
const TEXT_PILL_RIVAL_OUTLINE_COLOR := Color(0.141176, 0.0196078, 0.0392157, 0.84)


func _text_pill_value_label(text_pill: PanelContainer) -> Label:
	var chip := text_pill.get_node_or_null("Row/ValueChip") as PanelContainer
	if chip != null:
		return chip.get_node_or_null("Value") as Label
	return text_pill.get_node_or_null("Row/Value") as Label


func is_text_tag_active() -> bool:
	var text_pill := get_node_or_null("TextPill") as PanelContainer
	return text_pill != null and text_pill.visible


func is_inspector_tag_active() -> bool:
	var inspector_tag := get_node_or_null("InspectorTag") as Panel
	return inspector_tag != null and inspector_tag.visible


func is_overflow_badge() -> bool:
	return not overflow_marks.is_empty()


func _apply_text_tag_layout(
	row_height: float,
	max_width: float = 0.0,
	slot_width: float = 0.0,
	align_right: bool = false
) -> void:
	var text_pill := get_node_or_null("TextPill") as PanelContainer
	if text_pill == null:
		return
	var row := text_pill.get_node_or_null("Row") as HBoxContainer
	var name_label := text_pill.get_node_or_null("Row/Name") as Label
	var value_label := _text_pill_value_label(text_pill)
	if row == null or name_label == null or value_label == null:
		return
	var safe_row := maxf(row_height, 22.0)
	var font_px := int(roundf(clampf(safe_row * 0.50, 12.0, 15.0)))
	var min_font_px := maxi(11, int(roundf(clampf(safe_row * 0.38, 11.0, 12.0))))
	var val_px := maxi(11, font_px - 1)
	var font := name_label.get_theme_font("font")
	var sep := maxi(6, roundi(float(font_px) * 0.45))
	var bound_w := slot_width if slot_width > 0.0 else max_width
	var pill_w := safe_row
	if font != null:
		while font_px > min_font_px and ceilf(font.get_height(font_px) + TEXT_PILL_CHROME_Y) > safe_row:
			font_px -= 1
		val_px = maxi(11, font_px - 1)
		sep = maxi(6, roundi(float(font_px) * 0.45))
		var name_w := font.get_string_size(name_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x
		var val_w := font.get_string_size(value_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, val_px).x
		pill_w = ceilf(name_w + val_w + float(sep) + TEXT_PILL_CHROME_X)
		while bound_w > 0.0 and pill_w > bound_w and font_px > min_font_px:
			font_px -= 1
			val_px = maxi(11, font_px - 1)
			sep = maxi(6, roundi(float(font_px) * 0.45))
			name_w = font.get_string_size(name_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x
			val_w = font.get_string_size(value_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, val_px).x
			pill_w = ceilf(name_w + val_w + float(sep) + TEXT_PILL_CHROME_X)
	else:
		var char_count := name_label.text.length() + value_label.text.length()
		pill_w = ceilf(float(char_count) * float(font_px) + float(sep) + TEXT_PILL_CHROME_X)
	row.add_theme_constant_override("separation", sep)
	name_label.add_theme_font_size_override("font_size", font_px)
	value_label.add_theme_font_size_override("font_size", val_px)
	var clipped := bound_w > 0.0 and pill_w > bound_w
	if clipped:
		pill_w = bound_w
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		name_label.clip_text = true
		name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	else:
		name_label.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_label.clip_text = false
		name_label.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	var font_h := font.get_height(font_px) if font != null else float(font_px) * 1.25
	var pill_h := minf(safe_row, maxf(24.0, ceilf(font_h + TEXT_PILL_CHROME_Y)))
	pill_w = maxf(pill_h + 26.0, pill_w)
	var outer_w := slot_width if slot_width > 0.0 else pill_w
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	custom_minimum_size = Vector2(outer_w, pill_h)
	text_pill.size = Vector2(pill_w, pill_h)
	text_pill.position = Vector2(maxf(0.0, outer_w - pill_w) if align_right else 0.0, 0.0)


func update_text_tag_height(
	row_height: float,
	max_width: float = 0.0,
	slot_width: float = 0.0,
	align_right: bool = false
) -> void:
	if not is_text_tag_active():
		return
	_apply_text_tag_layout(row_height, max_width, slot_width, align_right)


func clear_value() -> void:
	mark = null
	overflow_marks.clear()
	texture = null
	tooltip_text = ""
	size_flags_vertical = Control.SIZE_FILL
	var current := composition()
	if current != null:
		current.clear_value()
	for child: Node in get_children():
		if child is Label:
			var amount := child as Label
			amount.text = ""
			amount.hide()
	var text_pill := get_node_or_null("TextPill") as PanelContainer
	if text_pill != null:
		text_pill.hide()
		var name_label := text_pill.get_node_or_null("Row/Name") as Label
		if name_label != null:
			name_label.text = ""
		var value_label := _text_pill_value_label(text_pill)
		if value_label != null:
			value_label.text = ""
	var inspector_tag := get_node_or_null("InspectorTag") as Panel
	if inspector_tag != null:
		inspector_tag.hide()
		var tag_name := inspector_tag.get_node_or_null("Row/Name") as Label
		if tag_name != null:
			tag_name.text = ""
		var tag_val := inspector_tag.get_node_or_null("Row/Value") as Label
		if tag_val != null:
			tag_val.text = ""
	_inspector_tag_size = Vector2.ZERO
	hide()


static func _scaled_font_size(ref_size: int, s: float) -> int:
	if is_equal_approx(s, 1.0):
		return ref_size
	return maxi(7, floori(float(ref_size) * s + 0.35))


func sync_inspector_pixel_text(pixel_scale: float, crisp: bool) -> void:
	_inspector_pixel_scale = pixel_scale if pixel_scale > 0.05 else 1.0
	_inspector_crisp_pixel = crisp
	var tag := get_node_or_null("InspectorTag") as Panel
	if tag == null or not tag.visible:
		return
	var row := tag.get_node_or_null("Row") as HBoxContainer
	var name_label := tag.get_node_or_null("Row/Name") as Label
	var value_label := tag.get_node_or_null("Row/Value") as Label
	if row == null or name_label == null or value_label == null:
		return
	var effective_scale := _inspector_pixel_scale if _inspector_crisp_pixel else 1.0
	var pad_x := _inspector_pad_x
	var pad_y := 1.0
	var tag_sz := _inspector_tag_size if _inspector_tag_size.x > 0.0 and _inspector_tag_size.y > 0.0 else tag.size
	var ref_rect := Rect2(pad_x, pad_y, maxf(1.0, tag_sz.x - pad_x * 2.0), maxf(1.0, tag_sz.y - pad_y * 2.0))
	var filter := CanvasItem.TEXTURE_FILTER_NEAREST if _inspector_crisp_pixel else CanvasItem.TEXTURE_FILTER_PARENT_NODE
	name_label.texture_filter = filter
	value_label.texture_filter = filter
	name_label.oversampling_with_scale = CanvasItem.OVERSAMPLING_WITH_SCALE_ENABLED
	value_label.oversampling_with_scale = CanvasItem.OVERSAMPLING_WITH_SCALE_ENABLED
	row.oversampling_with_scale = CanvasItem.OVERSAMPLING_WITH_SCALE_ENABLED
	var name_px := _scaled_font_size(_inspector_name_font_px, effective_scale)
	var value_px := _scaled_font_size(_inspector_value_font_px, effective_scale)
	if name_label.get_theme_font_size("font_size") != name_px:
		name_label.add_theme_font_size_override("font_size", name_px)
	if value_label.get_theme_font_size("font_size") != value_px:
		value_label.add_theme_font_size_override("font_size", value_px)
	var sep := 4 if is_equal_approx(effective_scale, 1.0) else maxi(2, roundi(4.0 * effective_scale))
	row.add_theme_constant_override("separation", sep)
	if not _inspector_crisp_pixel or is_equal_approx(effective_scale, 1.0):
		row.scale = Vector2.ONE
		row.position = ref_rect.position
		row.size = ref_rect.size
		return
	var inv := 1.0 / effective_scale
	row.scale = Vector2(inv, inv)
	var target_size := Vector2(maxf(1.0, roundf(ref_rect.size.x * effective_scale)), maxf(1.0, roundf(ref_rect.size.y * effective_scale)))
	row.size = target_size
	var placed_size := row.size
	var vp := get_viewport()
	if vp != null and is_inside_tree():
		var parent_phys := vp.get_final_transform() * tag.get_global_transform_with_canvas()
		if absf(parent_phys.get_scale().x) > 0.05:
			var p0 := (parent_phys * ref_rect.position).round()
			if placed_size.y > target_size.y + 0.5:
				var center_y := (parent_phys * ref_rect.get_center()).y
				p0.y = roundf(center_y - placed_size.y * 0.5)
			row.position = parent_phys.affine_inverse() * p0
			return
	row.position = Vector2(
		ref_rect.position.x,
		ref_rect.get_center().y - placed_size.y * inv * 0.5 if placed_size.y > target_size.y + 0.5 else ref_rect.position.y
	)


func show_inspector_tag(
	mark_id: String,
	mark_name: String,
	value: int,
	max_value: int,
	rival_source: bool,
	dark: bool,
	tag_size: Vector2,
	font_px: int,
	show_max: bool
) -> bool:
	clear_value()
	_release_composition()
	var tag := get_node_or_null("InspectorTag") as Panel
	if tag == null:
		return false
	var row := tag.get_node_or_null("Row") as HBoxContainer
	var name_label := tag.get_node_or_null("Row/Name") as Label
	var value_label := tag.get_node_or_null("Row/Value") as Label
	if row == null or name_label == null or value_label == null:
		return false
	var display_name := mark_name.strip_edges()
	if display_name.is_empty():
		display_name = mark_id
	var is_boolean := max_value == 1
	var value_text := ""
	if not is_boolean:
		value_text = "%d/%d" % [value, max_value] if show_max and max_value > 1 else "%d" % value
	var style_name := ("InspectorTagRivalDarkStyle" if rival_source else "InspectorTagOwnDarkStyle") if dark else ("InspectorTagRivalLightStyle" if rival_source else "InspectorTagOwnLightStyle")
	var name_color := (INSPECTOR_RIVAL_TEXT_DARK if rival_source else INSPECTOR_OWN_TEXT_DARK) if dark else (INSPECTOR_RIVAL_TEXT_LIGHT if rival_source else INSPECTOR_OWN_TEXT_LIGHT)
	var value_color := (INSPECTOR_RIVAL_VALUE_DARK if rival_source else INSPECTOR_OWN_VALUE_DARK) if dark else (INSPECTOR_RIVAL_VALUE_LIGHT if rival_source else INSPECTOR_OWN_VALUE_LIGHT)
	var style_holder := get_node_or_null(style_name) as PanelContainer
	if style_holder != null:
		tag.add_theme_stylebox_override("panel", style_holder.get_theme_stylebox("panel"))
	row.alignment = BoxContainer.ALIGNMENT_CENTER if is_boolean else BoxContainer.ALIGNMENT_BEGIN
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if is_boolean else HORIZONTAL_ALIGNMENT_LEFT
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.text = display_name
	name_label.add_theme_font_size_override("font_size", font_px)
	name_label.add_theme_color_override("font_color", name_color)
	value_label.visible = not value_text.is_empty()
	value_label.text = value_text
	value_label.add_theme_font_size_override("font_size", font_px)
	value_label.add_theme_color_override("font_color", value_color)
	_inspector_tag_size = tag_size
	_inspector_pad_x = 6.0
	_inspector_name_font_px = font_px
	_inspector_value_font_px = font_px
	custom_minimum_size = tag_size
	size = tag_size
	tag.show()
	sync_inspector_pixel_text(_inspector_pixel_scale, _inspector_crisp_pixel)
	show()
	return true


func show_inspector_overflow(
	all_marks: Array[RocoEdgeCombatReadMark],
	hidden_count: int,
	dark: bool,
	tag_size: Vector2,
	font_px: int
) -> bool:
	clear_value()
	_release_composition()
	var tag := get_node_or_null("InspectorTag") as Panel
	if tag == null:
		return false
	var row := tag.get_node_or_null("Row") as HBoxContainer
	var name_label := tag.get_node_or_null("Row/Name") as Label
	var value_label := tag.get_node_or_null("Row/Value") as Label
	if row == null or name_label == null or value_label == null:
		return false
	overflow_marks.assign(all_marks)
	var style_name := "InspectorTagMoreDarkStyle" if dark else "InspectorTagMoreLightStyle"
	var style_holder := get_node_or_null(style_name) as PanelContainer
	if style_holder != null:
		tag.add_theme_stylebox_override("panel", style_holder.get_theme_stylebox("panel"))
	var text_color := INSPECTOR_MORE_TEXT_DARK if dark else INSPECTOR_MORE_TEXT_LIGHT
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	name_label.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.clip_text = false
	name_label.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	name_label.text = "···"
	name_label.add_theme_font_size_override("font_size", font_px)
	name_label.add_theme_color_override("font_color", text_color)
	value_label.visible = hidden_count > 0
	value_label.text = "+%d" % hidden_count
	value_label.add_theme_font_size_override("font_size", maxi(13, font_px - 2))
	value_label.add_theme_color_override("font_color", text_color)
	_inspector_tag_size = tag_size
	_inspector_pad_x = 4.0
	_inspector_name_font_px = font_px
	_inspector_value_font_px = maxi(13, font_px - 2)
	custom_minimum_size = tag_size
	size = tag_size
	tag.show()
	sync_inspector_pixel_text(_inspector_pixel_scale, _inspector_crisp_pixel)
	show()
	return true


func show_text_tag(
	mark_id: String,
	mark_name: String,
	value: int,
	max_value: int,
	rival_source: bool,
	row_height: float,
	max_width: float = 0.0,
	slot_width: float = 0.0,
	align_right: bool = false
) -> bool:
	clear_value()
	_release_composition()
	var text_pill := get_node_or_null("TextPill") as PanelContainer
	if text_pill == null:
		return false
	var name_label := text_pill.get_node_or_null("Row/Name") as Label
	var value_label := _text_pill_value_label(text_pill)
	if name_label == null or value_label == null:
		return false
	var display_name := mark_name.strip_edges()
	if display_name.is_empty():
		display_name = mark_id
	name_label.text = display_name
	value_label.text = "%d/%d" % [value, max_value] if max_value > 1 else "%d" % value
	var style_holder := get_node_or_null(
		"TextPillRivalStyle" if rival_source else "TextPillOwnStyle"
	) as PanelContainer
	if style_holder != null:
		text_pill.add_theme_stylebox_override("panel", style_holder.get_theme_stylebox("panel"))
	var value_chip := text_pill.get_node_or_null("Row/ValueChip") as PanelContainer
	var value_style_holder := get_node_or_null(
		"TextValueRivalStyle" if rival_source else "TextValueOwnStyle"
	) as PanelContainer
	if value_chip != null and value_style_holder != null:
		value_chip.add_theme_stylebox_override("panel", value_style_holder.get_theme_stylebox("panel"))
	name_label.add_theme_color_override(
		"font_color",
		TEXT_PILL_RIVAL_NAME_COLOR if rival_source else TEXT_PILL_OWN_NAME_COLOR
	)
	value_label.add_theme_color_override(
		"font_color",
		TEXT_PILL_RIVAL_VALUE_COLOR if rival_source else TEXT_PILL_OWN_VALUE_COLOR
	)
	var outline_color := TEXT_PILL_RIVAL_OUTLINE_COLOR if rival_source else TEXT_PILL_OWN_OUTLINE_COLOR
	name_label.add_theme_color_override("font_outline_color", outline_color)
	value_label.add_theme_color_override("font_outline_color", outline_color)
	_apply_text_tag_layout(row_height, max_width, slot_width, align_right)
	text_pill.show()
	show()
	return true


func show_placeholder(mark_id: String, value: int) -> bool:
	clear_value()
	_release_composition()
	var placeholder := RocoEdgeCombatMarkPlaceholder.texture(mark_id)
	if placeholder == null:
		push_error("Missing combat mark placeholder: %s" % mark_id)
		return false
	var amount := get_node_or_null("Amount") as Label
	if amount == null:
		push_error("Combat mark icon is missing its Amount label")
		return false
	texture = placeholder
	var icon_pixels := maxf(custom_minimum_size.x, custom_minimum_size.y)
	if icon_pixels <= 0.0:
		icon_pixels = 24.0
	amount.text = RocoEdgeCombatMarkPlaceholder.amount_text(mark_id, value)
	amount.add_theme_font_size_override("font_size", int(clampf(icon_pixels * 0.46, 10.0, 32.0)))
	amount.add_theme_constant_override("outline_size", int(clampf(icon_pixels * 0.08, 2.0, 6.0)))
	amount.show()
	tooltip_text = "%s · %s" % [RocoEdgeCombatMarkPlaceholder.label(mark_id), amount.text]
	show()
	return true


func show_value(mark_id: String, value: int) -> bool:
	clear_value()
	var path := str(COMPOSITION_SCENES.get(mark_id, ""))
	if path.is_empty():
		_release_composition()
		texture = RocoEdgeCombatMarkArt.texture(mark_id, value)
		if texture == null:
			return false
		show()
		return true
	var composed := _ensure_composition(mark_id, path)
	if composed == null:
		return false
	texture = RocoEdgeCombatMarkArt.composed_base(mark_id)
	if texture == null or not composed.show_value(value):
		clear_value()
		return false
	show()
	return true
