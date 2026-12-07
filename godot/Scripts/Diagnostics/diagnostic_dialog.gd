extends Control
class_name RocoEdgeDiagnosticDialog

signal input_blocked_changed(blocked: bool)
@onready var _panel: RocoEdgeDiagnosticPanel = $Diagnostics

func _ready() -> void:
	$Close.pressed.connect(close)

func bind(host: Variant) -> void:
	_panel.bind(host)

func open() -> void:
	visible = true
	_panel.open()
	input_blocked_changed.emit(true)

func close() -> void:
	_panel.close()
	visible = false
	input_blocked_changed.emit(false)

func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()
