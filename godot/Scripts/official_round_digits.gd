extends Control
class_name RocoEdgeOfficialRoundDigits

## Render the H5 round_num LabelAtlas without replacing its bitmap glyphs.

@export var strip_texture: Texture2D
@export var glyph_width := 70.733
@export var glyph_height := 76.504
@export var label_height := 66.4
@export var artwork_position := Vector2(7.21739, 76.504)
@export var artwork_size := Vector2(75.0609, 700.087)
@export var artwork_rotation := -PI / 2.0

var _number := -1


func set_number(value: int) -> void:
	if _number == value:
		return
	_number = value
	var slots := get_children()
	for child in slots:
		child.hide()
	if value < 0 or strip_texture == null:
		return
	var digits := str(value)
	if digits.length() > slots.size():
		push_error("Scene-authored round digit capacity exceeded: %s" % value)
		return
	size = Vector2(glyph_width * digits.length(), label_height)
	for index in range(digits.length()):
		var digit := digits.unicode_at(index) - 48
		var clip := slots[index] as Control
		clip.show()
		clip.set_meta("digit", digit)
		var art := clip.get_node("Artwork") as TextureRect
		art.position = artwork_position - Vector2(glyph_width * digit, 0)
