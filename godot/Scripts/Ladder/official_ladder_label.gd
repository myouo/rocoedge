extends RocoEdgeOfficialPrefabLabel
class_name RocoEdgeOfficialLadderLabel

## Project Cocos SHRINK into the existing label box. No node or motion is created.
@export var source_font_size := 20
@export var source_shrink := false


func _ready() -> void:
	set_value(text)


func set_value(value: String) -> void:
	text = value
	var font := get_theme_font("font")
	var target_size := source_font_size
	while target_size >= 1:
		add_theme_font_size_override("font_size", target_size)
		var baseline := source_line_height * float(target_size) / float(source_font_size)
		add_theme_constant_override("line_spacing", roundi(baseline - font.get_height(target_size)))
		var lines := maxi(1, get_line_count())
		# Rare glyphs may use a taller fallback font than this label's primary face.
		# Query the shaped lines instead of estimating their height from that face.
		var fits_height := get_visible_line_count() >= lines
		var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, target_size).x
		if not source_shrink or (fits_height and (autowrap_mode != TextServer.AUTOWRAP_OFF or width <= size.x)):
			break
		target_size -= 1


static func assign(label: Label, value: String) -> void:
	if label is RocoEdgeOfficialLadderLabel:
		label.set_value(value)
	else:
		label.text = value
