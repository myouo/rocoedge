extends Button
class_name RocoEdgeMobileQuickSwitch

@export var caption := ""
func _ready() -> void:
	$Content/Caption.text = caption
	toggled.connect(_show_state)
	_show_state(button_pressed)

func show_value(value: bool, available: bool) -> void:
	disabled = not available
	set_pressed_no_signal(value)
	_show_state(value)

func _show_state(value: bool) -> void:
	$Content/Track/On.visible = value
	$Content/Track/Off.visible = not value
