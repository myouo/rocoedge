extends Control
class_name RocoEdgeIdleProtectionDialog

## Shared idle-protection prompt: mirrors RocoAI's reminder dialog over the
## core `idle_protection` session runtime. The backend owns the idle threshold,
## countdown expiration and Grand Theatre / pause execution; this view only
## renders the active reminder and forwards confirm/decline choices.
signal failed(message: String)

class ActiveReminder extends RefCounted:
	var reminder_id: int
	var idle_threshold_seconds: int
	var expires_at_unix_ms: int
	func _init(id: int, threshold_seconds: int, expires_unix_ms: int) -> void:
		reminder_id = id
		idle_threshold_seconds = threshold_seconds
		expires_at_unix_ms = expires_unix_ms

@onready var _canvas: Control = $Canvas
@onready var _confirmation: RocoEdgeOfficialCommonAlert = $Canvas/Confirmation
@onready var _countdown_timer: Timer = $CountdownTimer
# The runtime host is the same duck-typed presentation seam used by the shell.
var _host: Variant = null
var _active: ActiveReminder = null
var _binding := RocoEdgeHostBinding.new()


func _ready() -> void:
	_confirmation.confirmed.connect(_confirm)
	_confirmation.cancelled.connect(_decline)
	_countdown_timer.timeout.connect(_on_countdown_tick)
	resized.connect(_fit_canvas)
	_fit_canvas()


func bind(host: Variant) -> void:
	_binding.disconnect_all()
	close()
	_host = host
	if host != null:
		_binding.connect_to(host, &"idle_protection_reminder_started", _on_reminder_started, CONNECT_DEFERRED)
		_binding.connect_to(host, &"idle_protection_reminder_closed", _on_reminder_closed, CONNECT_DEFERRED)
		_binding.connect_to(host, &"account_state_changed", _on_account_changed)


func close() -> void:
	_active = null
	if _countdown_timer != null:
		_countdown_timer.stop()
	visible = false
	if _confirmation != null:
		_set_buttons_disabled(false)
		_confirmation.close()


func back() -> bool:
	if not is_visible_in_tree():
		return false
	_decline()
	return true


func _on_reminder_started(reminder_id: int, idle_threshold_seconds: int, expires_at_unix_ms: int) -> void:
	if _active != null and _active.reminder_id == reminder_id:
		return
	_active = ActiveReminder.new(reminder_id, idle_threshold_seconds, expires_at_unix_ms)
	visible = true
	_set_buttons_disabled(false)
	_render_active()
	(_confirmation.get_node("Okay") as BaseButton).grab_focus()
	if _remaining_seconds(_active) > 0:
		_countdown_timer.start()
	else:
		_set_buttons_disabled(true)


func _on_reminder_closed(reminder_id: int) -> void:
	if _active != null and _active.reminder_id == reminder_id:
		close()


func _on_account_changed() -> void:
	if _active != null and (_host == null or not bool(_host.account_session_online())):
		close()


func _on_countdown_tick() -> void:
	if _active == null:
		_countdown_timer.stop()
		return
	_render_active()
	if _remaining_seconds(_active) <= 0:
		_countdown_timer.stop()
		_set_buttons_disabled(true)


func _render_active() -> void:
	if _active == null or _confirmation == null:
		return
	var threshold_text := _idle_threshold_text(_active.idle_threshold_seconds)
	var remaining := _remaining_seconds(_active)
	var detail := "%d 秒后将自动进入免时状态；会优先尝试进入大剧院。" % remaining \
		if remaining > 0 else "提醒已过期，正在优先尝试进入大剧院……"
	var message := "已经连续 %s 没有战斗或界面操作。\n%s" % [threshold_text, detail]
	_confirmation.open_message("进入免时状态？", message, true)


func _confirm() -> void:
	_submit_choice(true)


func _decline() -> void:
	_submit_choice(false)


func _submit_choice(confirm: bool) -> void:
	var active := _active
	close()
	if active == null or _host == null:
		return
	var admission: RocoEdgeRequestAdmission = _host.idle_protection_confirm(active.reminder_id) \
		if confirm else _host.idle_protection_decline(active.reminder_id)
	if admission != null and admission.ticket() == null:
		var prefix := "提交免时请求失败" if confirm else "取消免时提醒失败"
		var detail := ""
		match admission.status():
			RocoEdgeRequestAdmission.STATUS_ALREADY_PENDING:
				detail = "上一次免时请求仍在处理中，请稍候。"
			RocoEdgeRequestAdmission.STATUS_TEMPORARILY_UNAVAILABLE:
				detail = "当前会话未连接。"
			RocoEdgeRequestAdmission.STATUS_CAPACITY:
				detail = "当前请求过多，请稍后重试。"
			RocoEdgeRequestAdmission.STATUS_REJECTED:
				detail = admission.error().message() if admission.error() != null else ""
		failed.emit("%s：%s" % [prefix, detail] if not detail.is_empty() else prefix)
		if _remaining_seconds(active) > 0:
			_active = active
			visible = true
			_set_buttons_disabled(false)
			_render_active()
			_countdown_timer.start()


func _set_buttons_disabled(disabled: bool) -> void:
	var okay := _confirmation.get_node_or_null("Okay") as BaseButton
	var cancel := _confirmation.get_node_or_null("Cancel") as BaseButton
	if okay != null:
		okay.disabled = disabled
	if cancel != null:
		cancel.disabled = disabled


static func _idle_threshold_text(seconds: int) -> String:
	if seconds > 0 and seconds % 60 == 0:
		return "%d 分钟" % (seconds / 60)
	return "%d 秒" % maxi(0, seconds)


static func _remaining_seconds(reminder: ActiveReminder) -> int:
	var now_ms := int(Time.get_unix_time_from_system() * 1000.0)
	var diff_ms := reminder.expires_at_unix_ms - now_ms
	if diff_ms <= 0:
		return 0
	return int(ceil(float(diff_ms) / 1000.0))


func _fit_canvas() -> void:
	RocoEdgeDesignCanvas.fit(_canvas, size)


func _exit_tree() -> void:
	bind(null)
