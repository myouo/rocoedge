extends Node
class_name RocoEdgeControlBindings

const INSPECTOR_ACTION := &"combat_inspector_cycle"
const INSPECTOR_TOGGLE_ACTION := &"combat_inspector_toggle"
const QUICK_ACTIONS_ACTION := &"quick_actions_toggle"
@export var shortcut_event: InputEventKey
@export var inspector_toggle_event: InputEventKey
@export var quick_actions_event: InputEventKey
@export var host_path: NodePath
var _binding := RocoEdgeHostBinding.new()


func _ready() -> void:
	var host: Variant = get_node_or_null(host_path)
	if host == null or not host.has_method("control_settings"):
		return
	_binding.connect_to(host, &"control_settings_changed", _apply)
	_apply(host.control_settings())


func _apply(settings: RocoEdgeControlSettings) -> void:
	if settings == null or shortcut_event == null:
		return
	var shortcut := settings.inspector_shortcut()
	InputMap.action_erase_events(INSPECTOR_ACTION)
	InputMap.action_erase_events(QUICK_ACTIONS_ACTION)
	InputMap.action_erase_events(INSPECTOR_TOGGLE_ACTION)
	if shortcut != null:
		shortcut_event.physical_keycode = shortcut.physical_keycode()
		shortcut_event.keycode = 0
		InputMap.action_add_event(INSPECTOR_ACTION, shortcut_event)
	var toggle := settings.inspector_toggle_shortcut()
	if toggle != null and inspector_toggle_event != null:
		inspector_toggle_event.physical_keycode = toggle.physical_keycode()
		inspector_toggle_event.keycode = 0
		InputMap.action_add_event(INSPECTOR_TOGGLE_ACTION, inspector_toggle_event)
	var quick := settings.quick_actions()
	if quick != null and quick_actions_event != null:
		quick_actions_event.physical_keycode = quick.physical_keycode()
		quick_actions_event.keycode = 0
		InputMap.action_add_event(QUICK_ACTIONS_ACTION, quick_actions_event)


func _exit_tree() -> void:
	_binding.disconnect_all()
