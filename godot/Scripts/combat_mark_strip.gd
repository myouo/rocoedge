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

## Mark slots always fill from the top-left of the authored box. The scene and
## `_ready` both pin the flow alignments, so a short row and a partial last row
## never center.
@export var icon_size: float = 24.0

# The scene authors one row of slots. Keep what fits and expose truncation to
# diagnostics instead of clearing the whole row when a pet carries more marks.
var overflowed := false
var _last_signature := ""
var _rendered := false


func _ready() -> void:
	# Runtime pin in addition to the authored scene values: an overridden scene
	# instance must never re-center a short row or a partial last row.
	alignment = FlowContainer.ALIGNMENT_BEGIN
	last_wrap_alignment = FlowContainer.LAST_WRAP_ALIGNMENT_BEGIN
	set_icon_size(icon_size)
	clear()
	queue_sort()


func set_icon_size(value: float) -> void:
	icon_size = value
	for child: Node in get_children():
		(child as TextureRect).custom_minimum_size = Vector2(icon_size, icon_size)


func clear() -> void:
	overflowed = false
	_last_signature = ""
	_rendered = false
	for child: Node in get_children():
		(child as RocoEdgeCombatMarkIcon).clear_value()
	hide()


static func _is_mark_hidden(mark_id: String, value: int) -> bool:
	return HIDDEN_MARK_IDS.has(mark_id) or RocoEdgeCombatMarkArt.is_hidden(mark_id, value)


static func _marks_signature(marks: Array[RocoEdgeCombatReadMark]) -> String:
	var parts := PackedStringArray()
	for mark: RocoEdgeCombatReadMark in marks:
		var amount := mark.value()
		if amount == null:
			continue
		var value := amount.value()
		if _is_mark_hidden(mark.id(), value):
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
	var slot := 0
	var visible_count := 0
	var truncated := false
	for mark: RocoEdgeCombatReadMark in marks:
		var amount := mark.value()
		if amount == null:
			continue
		var value := amount.value()
		if _is_mark_hidden(mark.id(), value):
			continue
		var uses_placeholder := RocoEdgeCombatMarkPlaceholder.has(mark.id())
		if slot >= get_child_count():
			truncated = true
			break
		var icon := get_child(slot) as RocoEdgeCombatMarkIcon
		var accepted := false
		if uses_placeholder:
			accepted = icon.show_placeholder(mark.id(), value)
		else:
			accepted = icon.show_value(mark.id(), value)
		if not accepted:
			icon.clear_value()
			continue
		icon.mark = mark
		slot += 1
		visible_count += 1
	overflowed = truncated
	visible = visible_count > 0
