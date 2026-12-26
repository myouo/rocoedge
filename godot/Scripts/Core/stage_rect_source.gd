extends Control
class_name RocoEdgeStageRectSource

## Login-safe geometry source for the desktop workspace. The lazily mounted
## inspector extends this port; the workspace follows its layout and appearance
## without naming the inspector's script, which stays out of the entry graph.

signal layout_changed
signal appearance_changed(dark: bool)


func fit(_available: Vector2) -> void:
	pass


func set_mobile_layout_profile(_profile: RocoEdgeMobileLayoutProfile) -> void:
	pass


func mobile_floating_entry_visible() -> bool:
	return true


func stage_rect() -> Rect2:
	return Rect2()
