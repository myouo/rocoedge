extends TextureButton
class_name RocoEdgeOfficialSystemButton

## The .tscn owns ButtonContent and its Cocos SCALE transition. This script
## forwards pointer/focus events to that authored AnimationPlayer.

@onready var _feedback: AnimationPlayer = $PressFeedback
var _held := false


func _ready() -> void:
	button_down.connect(_press)
	button_up.connect(_release)
	mouse_exited.connect(_release)
	focus_exited.connect(_release)
	visibility_changed.connect(_reset)


func _press() -> void:
	_held = true
	_feedback.play(&"press")


func _release() -> void:
	if not _held:
		return
	_held = false
	_feedback.play_backwards(&"press")


func _reset() -> void:
	_held = false
	_feedback.play(&"press")
	_feedback.seek(0, true)
	_feedback.stop(true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT and is_node_ready():
		_reset()
