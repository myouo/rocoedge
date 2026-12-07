extends Control
class_name RocoEdgeOfficialFreePvpWaiting

signal cancel_requested
signal timeout_occurred

var _target_uin: int = 0
var _remaining_seconds: int = 30
var _busy: bool = false
@onready var _timer: Timer = $CountdownTimer

func _ready() -> void:
	$Cancel.pressed.connect(_on_cancel_pressed)
	_timer.timeout.connect(_on_timer_tick)

func show_waiting(target_uin: int, target_nickname: String) -> void:
	_target_uin = target_uin
	_remaining_seconds = 30
	_busy = false
	if target_nickname.is_empty():
		$Description.text = "正在向对方发起挑战，等待对方接受…"
	else:
		$Description.text = "正在向 %s 发起挑战，等待对方接受…" % target_nickname
	_update_countdown_label()
	_update_buttons()
	visible = true
	_timer.start()

func close() -> void:
	visible = false
	_timer.stop()
	_target_uin = 0
	_remaining_seconds = 0
	_busy = false
	_update_buttons()

func current_target_uin() -> int:
	return _target_uin

func remaining_seconds() -> int:
	return _remaining_seconds

func _on_timer_tick() -> void:
	if _remaining_seconds > 0:
		_remaining_seconds -= 1
		_update_countdown_label()
	if _remaining_seconds <= 0:
		_timer.stop()
		timeout_occurred.emit()

func _on_cancel_pressed() -> void:
	if _busy:
		return
	_busy = true
	_timer.stop()
	_update_buttons()
	cancel_requested.emit()

func _update_countdown_label() -> void:
	$Countdown.text = "等待对方应战 (%ds)" % _remaining_seconds

func _update_buttons() -> void:
	RocoEdgeOfficialTextureButton.set_disabled_state($Cancel, _busy)
