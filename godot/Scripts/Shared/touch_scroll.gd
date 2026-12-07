class_name RocoEdgeTouchScroll
extends RefCounted

## Android turns a finger into an emulated mouse drag. A button that covers the
## scroll area keeps that drag to itself, so the scroll container underneath never
## sees the press that would start its own drag scrolling. This watches the
## controls covering a vertical scroll area and moves its scrollbar directly once
## the pointer leaves the tap deadzone, so a tap still reaches the control and a
## drag scrolls instead of clicking.

signal scrolled

const DEADZONE := 12.0

var _bar: VScrollBar
var _held: Control
var _start_y := 0.0
var _start_value := 0.0
var _dragging := false


func _init(bar: VScrollBar) -> void:
	_bar = bar


func watch(control: Control) -> void:
	control.gui_input.connect(_on_input.bind(control))


## Drop an in-flight gesture, for example when its panel closes under the finger.
func cancel() -> void:
	if _dragging:
		_release_held()
	_held = null
	_dragging = false


func _on_input(event: InputEvent, control: Control) -> void:
	var button := event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT and button.device == InputEvent.DEVICE_ID_EMULATION:
		if button.pressed:
			if _held == null and _bar.max_value > _bar.page:
				_held = control
				_start_y = _pointer_y(control, button.position)
				_start_value = _bar.value
				_dragging = false
			return
		if _held == null:
			return
		if _dragging:
			_scroll(_pointer_y(control, button.position))
			_release_held()
			control.accept_event()
		_held = null
		_dragging = false
		return
	var motion := event as InputEventMouseMotion
	if motion == null or _held == null or motion.device != InputEvent.DEVICE_ID_EMULATION:
		return
	var y := _pointer_y(control, motion.position)
	if not _dragging:
		if absf(y - _start_y) <= DEADZONE:
			return
		_dragging = true
	_scroll(y)
	control.accept_event()


## The watched control sits inside the content it scrolls, so scrolling moves the
## control under the finger. Mapping each local pointer position back through the
## control's current canvas transform keeps the gesture measured against the
## finger rather than against the moving card.
func _pointer_y(control: Control, local: Vector2) -> float:
	return (control.get_global_transform_with_canvas() * local).y


func _scroll(y: float) -> void:
	_bar.value = _start_value - (y - _start_y)
	scrolled.emit()


func _release_held() -> void:
	var button := _held as BaseButton
	if button != null:
		button.set_pressed_no_signal(false)
	var card := _held as RocoEdgeOfficialTextureButton
	if card != null:
		card.reset_feedback()
