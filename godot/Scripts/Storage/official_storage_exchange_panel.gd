extends Control
class_name RocoEdgeOfficialStorageExchangePanel

enum ConfirmationAction { CONFIRM, RETRY }

## Shared storage confirmation using the H5 SpiritBag_1600/AlertWindow_1600 prefab.
## Scenes/StorageExchangePanel.tscn owns the modal, its two buttons and the
## safety-code row; this script fills the message and forwards the answers.

signal confirmed
signal canceled
## The session-loss notice adds a HOME exit beside its recovery action. Other
## hosts open() this panel without ever showing that button.
signal home_requested

@onready var _message: Label = $StorageExchangeMessage
@onready var _safe_code_label: Label = $StorageSafeCodeLabel
@onready var _safe_code_input: LineEdit = $StorageSafeCode
@onready var _error: Label = $StorageActionError
@onready var _confirm_button: RocoEdgeOfficialTextureButton = $StorageExchangeConfirm
@onready var _cancel_button: RocoEdgeOfficialTextureButton = $StorageExchangeCancel
@onready var _retry_button: RocoEdgeOfficialTextureButton = $StorageExchangeRetry
@onready var _home_button: RocoEdgeOfficialTextureButton = $StorageExchangeHome


func _ready() -> void:
	_confirm_button.pressed.connect(_confirm)
	_retry_button.pressed.connect(_confirm)
	_cancel_button.pressed.connect(_cancel)
	_home_button.pressed.connect(_home)


func open(message: String, requires_safe_code := false, action := ConfirmationAction.CONFIRM) -> void:
	_message.text = message
	_message.position.y = 367 if requires_safe_code else 386
	_message.size.y = 74 if requires_safe_code else 90
	_safe_code_input.text = ""
	_safe_code_input.visible = requires_safe_code
	_safe_code_label.visible = requires_safe_code
	_error.text = ""
	_confirm_button.visible = action == ConfirmationAction.CONFIRM
	_retry_button.visible = action == ConfirmationAction.RETRY
	_home_button.visible = false
	# Scenes/StorageExchangePanel.tscn is authored as the last overlay of every host
	# that shows it, so raising it here is not this script's decision to make.
	visible = true
	if requires_safe_code:
		_safe_code_input.grab_focus()
	else:
		var primary: BaseButton = _retry_button if action == ConfirmationAction.RETRY else _confirm_button
		primary.grab_focus()


## The session-loss notice swaps its 取消 slot for this exit while the account
## still holds an identity: HOME can then open the local battle records without
## a live game session. The owning dialog decides when that state holds.
func show_home_action(shown: bool) -> void:
	_home_button.visible = shown


func close() -> void:
	visible = false
	_safe_code_input.text = ""
	_error.text = ""
	_home_button.visible = false


func safe_code() -> String:
	return _safe_code_input.text.strip_edges()


func show_error(message: String) -> void:
	_error.text = message
	if _safe_code_input.visible:
		_safe_code_input.grab_focus()


func _confirm() -> void:
	if not visible:
		return
	confirmed.emit()


func _cancel() -> void:
	if not visible:
		return
	visible = false
	canceled.emit()


func _home() -> void:
	if not visible or not _home_button.visible:
		return
	visible = false
	home_requested.emit()
