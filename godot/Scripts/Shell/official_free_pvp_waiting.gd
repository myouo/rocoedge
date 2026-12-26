extends Control
class_name RocoEdgeOfficialFreePvpWaiting

signal cancel_requested

var _target_uin: int = 0
var _remaining_seconds: int = 0
var _remaining_provider: Callable = Callable()
var _busy: bool = false
@onready var _timer: Timer = $CountdownTimer

func _ready() -> void:
	$Cancel.pressed.connect(_on_cancel_pressed)
	_timer.timeout.connect(_on_timer_tick)
	visibility_changed.connect(_on_visibility_changed)

func _on_visibility_changed() -> void:
	if not is_visible_in_tree() and is_instance_valid(_timer) and not _timer.is_stopped():
		_timer.stop()

func _exit_tree() -> void:
	if is_instance_valid(_timer) and not _timer.is_stopped():
		_timer.stop()

func show_waiting(target_uin: int, target_nickname: String) -> void:
	_target_uin = target_uin
	_remaining_seconds = 0
	_remaining_provider = Callable()
	_busy = false
	_timer.stop()
	if target_nickname.is_empty():
		$Description.text = "正在向对方发起挑战，等待对方接受…"
	else:
		$Description.text = "正在向 %s 发起挑战，等待对方接受…" % target_nickname
	$Countdown.text = "等待对方应战"
	_update_buttons()
	visible = true

## 共享会话开始权威等待后，宿主提供剩余毫秒读取口；此前只显示等待，
## 前端不再复制 30 秒预算或另起期限。
func begin_countdown(remaining_provider: Callable) -> void:
	if not visible or not remaining_provider.is_valid():
		return
	_remaining_provider = remaining_provider
	_refresh_countdown()
	if _remaining_seconds > 0:
		if _timer.is_stopped():
			_timer.start()
	else:
		_timer.stop()

func close() -> void:
	visible = false
	_timer.stop()
	_target_uin = 0
	_remaining_seconds = 0
	_remaining_provider = Callable()
	_busy = false
	_update_buttons()

func current_target_uin() -> int:
	return _target_uin

func remaining_seconds() -> int:
	return _remaining_seconds

func _on_timer_tick() -> void:
	_refresh_countdown()

func _refresh_countdown() -> void:
	if not _remaining_provider.is_valid():
		_timer.stop()
		_remaining_seconds = 0
		return
	var remaining_msec: int = maxi(0, int(_remaining_provider.call()))
	_remaining_seconds = ceili(float(remaining_msec) / 1000.0) if remaining_msec > 0 else 0
	if _remaining_seconds <= 0:
		_timer.stop()
		$Countdown.text = "等待对方应战超时，正在同步状态…"
		return
	_update_countdown_label()

func _on_cancel_pressed() -> void:
	if _busy:
		return
	_busy = true
	_timer.stop()
	_remaining_provider = Callable()
	_update_buttons()
	cancel_requested.emit()

func _update_countdown_label() -> void:
	$Countdown.text = "等待对方应战 (%ds)" % _remaining_seconds

func _update_buttons() -> void:
	RocoEdgeOfficialTextureButton.set_disabled_state($Cancel, _busy)
