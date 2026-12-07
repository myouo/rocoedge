extends Node

## The authored always-processing node reports window focus to the stage. Input
## itself is owned by the stage and the inspector's own handlers.

@onready var _stage := get_parent()

func _notification(what: int) -> void:
	if not is_node_ready(): return
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_stage.set_window_focused(false)
	elif what == NOTIFICATION_WM_WINDOW_FOCUS_IN:
		_stage.set_window_focused(true)
