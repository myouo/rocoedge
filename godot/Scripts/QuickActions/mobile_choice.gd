extends Button
class_name RocoEdgeMobileQuickChoice

signal activated
var _key: StringName
var _revision := 0
var _pressed_revision := -1
var _selected := false
@onready var _name: Label = $Content/Name
@onready var _detail: Label = $Content/Detail

func _ready() -> void:
	button_down.connect(func() -> void: _pressed_revision = _revision)
	pressed.connect(_activate)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree(): retire())

## `available` is the actionable state and paints the card grey when false.
## A caller that still needs the grey entry to be selectable for inspection or
## repair passes `allow_unavailable_selection`; ordinary unavailable choices
## remain non-interactive.
func show_choice(key: StringName, caption: String, description: String, selected: bool, available: bool, allow_unavailable_selection: bool = false) -> void:
	if key != _key:
		_key = key
		_revision += 1
		_pressed_revision = -1
	_selected = selected
	_name.text = caption
	_name.theme_type_variation = &"SelectedChoiceName" if selected else &"ChoiceName"
	_detail.text = description
	_detail.theme_type_variation = &"SelectedDetail" if selected else &"Detail"
	_name.modulate.a = 1.0 if available else 0.55
	_detail.modulate.a = 1.0 if available else 0.55
	_detail.visible = not description.is_empty()
	disabled = not available and not allow_unavailable_selection
	set_pressed_no_signal(selected)

func retire() -> void:
	_revision += 1
	_pressed_revision = -1
	set_pressed_no_signal(_selected)

func _activate() -> void:
	set_pressed_no_signal(_selected)
	if disabled or _pressed_revision != _revision: return
	_pressed_revision = -1
	activated.emit()
