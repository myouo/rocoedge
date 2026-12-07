extends Control
class_name RocoEdgeBagEquipmentFilterPanel

## The authored EquipFilter_1600 overlay. Scenes/BagEquipmentFilterPanel.tscn owns
## the mask, the archived artwork and the ten attribute rows, down to each row's
## empty and selected marks; this only decides which mark of a row is showing and
## reports the selection back to the bag.

signal applied(attribute: int)

const ALL_ATTRIBUTES := 0
# The archive lists its rows by toggle, not by attribute: index 0 is 全部 and
# only one option may be active at a time (全部 or one specific attribute).
const ATTRIBUTE_ORDER: Array[int] = [0, 1, 3, 7, 9, 6, 2, 4, 8, 10]

var _pending_attribute := ALL_ATTRIBUTES
var _rows: Array[AttributeRow] = []


## One attribute row: the attribute it filters, and the two marks the archive authors side by
## side on it. They were three arrays indexed by row; the row is the thing the panel toggles.
class AttributeRow:
	var attribute: int
	var selected_mark: TextureRect
	var empty_mark: TextureRect

	func _init(value: int, selected: TextureRect, empty: TextureRect) -> void:
		attribute = value
		selected_mark = selected
		empty_mark = empty


func _ready() -> void:
	var mask := $EquipmentFilterMask as ColorRect
	mask.gui_input.connect(_on_mask_input)
	for index in range(ATTRIBUTE_ORDER.size()):
		var attribute := ATTRIBUTE_ORDER[index]
		var row := AttributeRow.new(attribute,
			get_node("EquipmentAttribute%d/ButtonContent/EquipmentFilterSelected%d" % [attribute, index]) as TextureRect,
			get_node("EquipmentAttribute%d/ButtonContent/EquipmentFilterEmpty%d" % [attribute, index]) as TextureRect)
		_rows.append(row)
		(get_node("EquipmentAttribute%d" % attribute) as RocoEdgeOfficialTextureButton).pressed.connect(_toggle.bind(row))
	$EquipmentFilterConfirm.pressed.connect(_confirm)
	$EquipmentFilterClose.pressed.connect(close)
	_render_marks()


func open(attribute: int) -> void:
	_pending_attribute = attribute if ATTRIBUTE_ORDER.has(attribute) else ALL_ATTRIBUTES
	_render_marks()
	# Scenes/OfficialBag.tscn authors this chooser after the body it opens over, which
	# is where its pointer priority comes from.
	visible = true


func close() -> void:
	visible = false


func _toggle(row: AttributeRow) -> void:
	if row.attribute == ALL_ATTRIBUTES or _pending_attribute == row.attribute:
		_pending_attribute = ALL_ATTRIBUTES
	else:
		_pending_attribute = row.attribute
	_render_marks()


func _render_marks() -> void:
	for row in _rows:
		var selected := row.attribute == _pending_attribute
		row.selected_mark.visible = selected
		row.empty_mark.visible = not selected


func _confirm() -> void:
	applied.emit(_pending_attribute)
	close()


func _on_mask_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		get_viewport().set_input_as_handled()
