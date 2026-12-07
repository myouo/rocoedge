extends Control
class_name RocoEdgeCombatMarkComposition

enum Kind { UNITS, INTEGER }
@export var mark_id: String = ""
@export var kind: Kind = Kind.UNITS
@export var glyphs: Array[Texture2D] = []


func clear_value() -> void:
	for child: Node in get_children():
		(child as Control).hide()
		if child is TextureRect:
			continue
		for piece: Node in child.get_children():
			var part := piece as TextureRect
			if part.name != "Prefix":
				part.texture = null
			part.hide()
	hide()


func show_value(value: int) -> bool:
	clear_value()
	if value < 0:
		push_error("Negative combat mark display value")
		return false
	if kind == Kind.UNITS:
		if value > get_child_count():
			push_error("Combat mark count exceeds authored positions")
			return false
		for index: int in range(value):
			(get_child(index) as Control).show()
	else:
		var text := str(value)
		var row := get_node_or_null("Digits%d" % text.length()) as Control
		if row == null or glyphs.size() != 10:
			push_error("Combat mark amount exceeds authored digit layout")
			return false
		for index: int in range(text.length()):
			var part := row.get_node("Glyph%d" % index) as TextureRect
			part.texture = glyphs[text.unicode_at(index) - 48]
			part.show()
		var prefix := row.get_node_or_null("Prefix") as TextureRect
		if prefix != null:
			prefix.show()
		row.show()
	show()
	return true
