extends Button
class_name RocoEdgeDesktopPreparationButton

func show_state(available: bool, selected := false) -> void:
	disabled = not available
	set_pressed_no_signal(selected)

func show_action(caption: String, available: bool) -> void:
	text = caption
	show_state(available)
