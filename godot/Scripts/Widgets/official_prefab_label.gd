extends Label
class_name RocoEdgeOfficialPrefabLabel

## Cocos lineHeight is a baseline distance; Godot adds line_spacing to font height.
@export var source_line_height := 0.0


func _ready() -> void:
	if source_line_height > 0.0:
		var font := get_theme_font("font")
		var font_size := get_theme_font_size("font_size")
		add_theme_constant_override("line_spacing", roundi(source_line_height - font.get_height(font_size)))
