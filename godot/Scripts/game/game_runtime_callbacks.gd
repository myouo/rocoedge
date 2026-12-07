extends RefCounted
class_name RocoEdgeGameRuntimeCallbacks

## Login-side services the game module calls back into. Callables keep the game
## module from owning process-level concerns (input snapshot, notifications,
## back arming) and avoid another typed edge on the login root.

var rebuild_input_context: Callable
var sync_overlay_input: Callable
var sync_desktop_input: Callable
var clear_back_arm: Callable


func _init(
	input_context: Callable,
	overlay_input: Callable,
	desktop_input: Callable,
	back_arm: Callable
) -> void:
	rebuild_input_context = input_context
	sync_overlay_input = overlay_input
	sync_desktop_input = desktop_input
	clear_back_arm = back_arm
