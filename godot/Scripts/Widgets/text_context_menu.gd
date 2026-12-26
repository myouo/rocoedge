extends Node
class_name RocoEdgeTextContextMenu

## A scene-owned text menu for its parent scope. Nested component scopes own
## their own widgets; the application instance covers every remaining field.
enum Action { CUT, COPY, PASTE }

class SelectionLease extends RefCounted:
	var control: Control
	var deselect_on_focus_loss: bool

	func _init(target: Control, deselect: bool) -> void:
		control = target
		deselect_on_focus_loss = deselect


@onready var _menu: PopupMenu = $Menu
@onready var _scope: Node = get_parent()
var _binding := RocoEdgeHostBinding.new()
var _targets: Array[Control] = []
var _active: SelectionLease
var _generation := 0


static func is_open_in_window(window: Window) -> bool:
	for component in window.get_tree().get_nodes_in_group(&"rocoedge_text_context_menus"):
		if component is RocoEdgeTextContextMenu and component.get_window() == window and component._menu.visible:
			return true
	return false


func _ready() -> void:
	RocoEdgeTextSampling.enable_window_popups(self)
	_binding.connect_to(_menu, &"id_pressed", _on_action)
	_binding.connect_to(_menu, &"popup_hide", _on_menu_hidden)
	for type: String in ["LineEdit", "TextEdit", "RichTextLabel", "SpinBox"]:
		for node: Node in _scope.find_children("*", type, true, false):
			var target: Control = node.get_line_edit() if node is SpinBox else node
			if not _owns(target) or target in _targets:
				continue
			if target is LineEdit or target is TextEdit or target is RichTextLabel:
				target.context_menu_enabled = false
			_targets.append(target)
			_binding.connect_to(target, &"gui_input", _on_target_input.bind(target))
			_binding.connect_to(target, &"visibility_changed", _on_target_visibility.bind(target))


func _owns(target: Control) -> bool:
	if is_ancestor_of(target):
		return false
	var ancestor: Node = target
	while ancestor != null:
		for child in ancestor.get_children():
			if child is RocoEdgeTextContextMenu:
				return child == self
		if ancestor == _scope:
			return true
		ancestor = ancestor.get_parent()
	return false


func _on_target_input(event: InputEvent, target: Control) -> void:
	if not target.is_visible_in_tree():
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		target.accept_event()
		_open(target, event.position)
	elif event.is_action_pressed("ui_menu"):
		target.accept_event()
		_open(target, Vector2(0, target.size.y))


func _open(target: Control, point: Vector2) -> void:
	if target is RichTextLabel and not target.selection_enabled:
		return
	_menu.hide()
	_release_selection()
	_generation += 1
	_active = SelectionLease.new(target, _deselect_on_focus_loss(target))
	_set_deselect_on_focus_loss(target, false)
	if target is LineEdit or target is TextEdit:
		target.grab_focus()
	_menu.set_item_disabled(Action.CUT, not _can_copy(target) or not _editable(target))
	_menu.set_item_disabled(Action.COPY, not _can_copy(target))
	_menu.set_item_disabled(Action.PASTE, not _editable(target) or not DisplayServer.clipboard_has())
	_menu.position = Vector2i(target.get_screen_transform() * point)
	_menu.reset_size()
	_menu.popup()


func _can_copy(target: Control) -> bool:
	if target is LineEdit:
		return not target.secret and target.has_selection()
	if target is TextEdit:
		return target.has_selection() or target.empty_selection_clipboard_enabled and not target.text.is_empty()
	return target is RichTextLabel and not target.get_selected_text().is_empty()


func _editable(target: Control) -> bool:
	return (target is LineEdit or target is TextEdit) and target.editable


func _deselect_on_focus_loss(target: Control) -> bool:
	if target is LineEdit or target is TextEdit or target is RichTextLabel:
		return target.deselect_on_focus_loss_enabled
	return false


func _set_deselect_on_focus_loss(target: Control, enabled: bool) -> void:
	if target is LineEdit or target is TextEdit or target is RichTextLabel:
		target.deselect_on_focus_loss_enabled = enabled


func _on_action(action: Action) -> void:
	if _active == null or not is_instance_valid(_active.control) or not _active.control.is_visible_in_tree():
		return
	var target := _active.control
	if action in [Action.CUT, Action.COPY] and not _can_copy(target):
		return
	if action in [Action.CUT, Action.PASTE] and not _editable(target):
		return
	if target is LineEdit:
		match action:
			Action.CUT: target.menu_option(LineEdit.MENU_CUT)
			Action.COPY: target.menu_option(LineEdit.MENU_COPY)
			Action.PASTE: target.menu_option(LineEdit.MENU_PASTE)
	elif target is TextEdit:
		match action:
			Action.CUT: target.menu_option(TextEdit.MENU_CUT)
			Action.COPY: target.menu_option(TextEdit.MENU_COPY)
			Action.PASTE: target.menu_option(TextEdit.MENU_PASTE)
	elif target is RichTextLabel and action == Action.COPY:
		target.menu_option(RichTextLabel.MENU_COPY)
	if target.is_visible_in_tree() and (target is LineEdit or target is TextEdit):
		target.grab_focus()


func _on_menu_hidden() -> void:
	_retire_selection.call_deferred(_generation)


func _retire_selection(generation: int) -> void:
	if generation == _generation and not _menu.visible:
		_release_selection()


func _release_selection() -> void:
	if _active != null and is_instance_valid(_active.control):
		var target := _active.control
		_set_deselect_on_focus_loss(target, _active.deselect_on_focus_loss)
		if _active.deselect_on_focus_loss and not target.has_focus() and (target is LineEdit or target is TextEdit or target is RichTextLabel):
			target.deselect()
	_active = null


func _on_target_visibility(target: Control) -> void:
	if _active != null and _active.control == target and not target.is_visible_in_tree():
		_menu.hide()
		_release_selection()


func _exit_tree() -> void:
	_generation += 1
	_menu.hide()
	_release_selection()
	_binding.disconnect_all()
	_targets.clear()
