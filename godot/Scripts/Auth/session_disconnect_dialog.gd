extends Control
class_name RocoEdgeSessionDisconnectDialog

## Global, scene-owned official alert. The host owns every reconnect request.
## A failed bootstrap also lands here: static data is a hard prerequisite for
## every page, and this scene already owns the retry prompt.
enum Phase {
	READY, CONNECTING, WAITING_CONFIRMATION, CONNECTED, CREDENTIALS_EXPIRED,
	BOOTSTRAP_FAILED, BOOTSTRAP_RETRYING,
}
## The account keeps its identity when the session drops. The notice offers a
## HOME exit for the local battle records even though the server is gone; the
## root owns the surface/page navigation this signal requests.
signal home_requested
@export var content_bounds_path: NodePath
@onready var _canvas: Control = $Canvas
@onready var _panel: RocoEdgeOfficialStorageExchangePanel = $Canvas/Notice
@onready var _credentials_notice: RocoEdgeOfficialCommonAlert = $Canvas/CredentialsExpired
@onready var _success_timer: Timer = $ReconnectSuccessTimer
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _layout_binding := RocoEdgeHostBinding.new()
var _content_bounds: Control
var _notification: RocoEdgeSessionDisconnect
var _retry_ticket: RefCounted = null
var _retry_pending: bool:
	get: return _retry_ticket != null
var _phase := Phase.READY
var _conflict: RocoEdgeLoginConflict
var _account_uin := 0


func _ready() -> void:
	if not content_bounds_path.is_empty():
		_content_bounds = get_node(content_bounds_path) as Control
		if _content_bounds != null:
			_layout_binding.connect_to(_content_bounds, &"item_rect_changed", _fit_canvas)
			if _content_bounds.has_signal("layout_changed"):
				_layout_binding.connect_to(_content_bounds, &"layout_changed", _fit_canvas)
	_panel.confirmed.connect(_reconnect)
	_panel.canceled.connect(_on_cancel)
	_panel.home_requested.connect(_on_home_requested)
	_credentials_notice.confirmed.connect(close)
	_credentials_notice.cancelled.connect(close)
	resized.connect(_fit_canvas)
	visibility_changed.connect(_fit_canvas)
	_fit_canvas()


func bind(runtime_host: Variant) -> void:
	_binding.disconnect_all()
	close()
	_host = runtime_host
	if _host == null: return
	_binding.connect_to(_host, &"session_disconnected", _open, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"session_snapshot_ready", _on_session_snapshot)
	_binding.connect_to(_host, &"session_command_failed", _on_command_failed)
	_binding.connect_to(_host, &"login_conflict_required", _on_login_conflict)
	_binding.connect_to(_host, &"login_conflict_closed", _on_login_conflict_closed)
	_binding.connect_to(_host, &"account_state_changed", _on_account_changed)
	_binding.connect_to(_host, &"host_state_changed", _on_host_changed)


func _exit_tree() -> void:
	_layout_binding.disconnect_all()
	_content_bounds = null
	bind(null)


func _open(notification: RocoEdgeSessionDisconnect) -> void:
	if _phase == Phase.CREDENTIALS_EXPIRED: return
	_success_timer.stop()
	_credentials_notice.close()
	_notification = notification
	_account_uin = _host.account_uin() if _host != null else 0
	if _retry_pending:
		_show_connecting()
		return
	_phase = Phase.READY
	var recovery := "是否重新连接？" if notification.can_reconnect() else "请重新登录。"
	visible = true
	_panel.open("%s\n%s" % [notification.summary(), recovery])
	_panel.tooltip_text = notification.message()
	_sync_buttons()


func close() -> void:
	if _success_timer != null: _success_timer.stop()
	visible = false
	_retry_ticket = null
	_notification = null
	_conflict = null
	_phase = Phase.READY
	if _panel != null: _panel.close()
	if _credentials_notice != null: _credentials_notice.close()


func _reconnect() -> void:
	if _phase == Phase.CREDENTIALS_EXPIRED: return
	if _phase == Phase.CONNECTED:
		close()
		return
	if _phase in [Phase.BOOTSTRAP_FAILED, Phase.BOOTSTRAP_RETRYING]:
		_retry_bootstrap()
		return
	if _retry_pending or _notification == null or not _notification.can_reconnect(): return
	if not RocoEdgeHostBinding.require_host(_host, self, "_reconnect"): return
	_retry_ticket = _host.reconnect_session_ticket()
	if _retry_ticket == null:
		_panel.show_error("暂时无法重新连接，请稍后重试。")
		_sync_buttons()
		return
	_show_connecting()


## A failed bootstrap is not dismissible: without static data every page answers
## with the cached warmup error, so hiding this prompt would remove the only
## recovery entry. Desktop keeps the window close button; Android reaches the
## root's double-back exit instead, which is why `back()` answers false here.
func can_dismiss() -> bool:
	return _phase not in [Phase.BOOTSTRAP_FAILED, Phase.BOOTSTRAP_RETRYING]


func back() -> bool:
	if not is_visible_in_tree() or not can_dismiss():
		return false
	# A reconnect owns the prompt until its terminal reply arrives: `close()`
	# drops the ticket, and the snapshot/failure handlers then ignore that
	# reply. The Cancel button and Esc are disabled for the same reason, so the
	# gesture consumes the press without dismissing anything.
	if _retry_pending:
		return true
	_on_cancel()
	return true


func _on_cancel() -> void:
	if not can_dismiss(): return
	close()


## A signed-in account whose session ended can still read its local battle
## records. The typed recovery contract distinguishes a network drop (reconnect)
## from an elsewhere login or a rejected session, and only that first case keeps
## the account presentation the HOME page needs.
func _home_available() -> bool:
	if _phase != Phase.READY or _retry_pending or _notification == null:
		return false
	if not _notification.can_reconnect() or _host == null:
		return false
	return _host.account_authenticated() and _host.account_session_disconnected()


func _on_home_requested() -> void:
	if not _home_available(): return
	close()
	home_requested.emit()


func _show_connecting() -> void:
	_phase = Phase.CONNECTING
	visible = true
	_panel.open("正在重新连接…\n请稍候，正在等待服务器确认。")
	_sync_buttons()


func _show_connected() -> void:
	_retry_ticket = null
	_conflict = null
	_phase = Phase.CONNECTED
	visible = true
	_panel.open("重新连接成功。")
	_panel.tooltip_text = ""
	_sync_buttons()
	_success_timer.start()


func _show_failed(message: String) -> void:
	_retry_ticket = null
	_conflict = null
	_open(_notification)
	_panel.show_error("重新连接失败：%s" % message)
	_panel.tooltip_text = message


func _show_credentials_expired(message: String) -> void:
	_success_timer.stop()
	_retry_ticket = null
	_conflict = null
	_phase = Phase.CREDENTIALS_EXPIRED
	_panel.close()
	visible = true
	_credentials_notice.open_message("登录提示", "登录凭据已失效，请重新登录。")
	_credentials_notice.tooltip_text = message
	_credentials_notice.get_node("Okay").grab_focus()


func _show_bootstrap_failed(detail: String) -> void:
	_success_timer.stop()
	_retry_ticket = null
	_notification = null
	_conflict = null
	_phase = Phase.BOOTSTRAP_FAILED
	_credentials_notice.close()
	visible = true
	_panel.open("官方资料准备失败。\n请检查网络连接后重试。", false, RocoEdgeOfficialStorageExchangePanel.ConfirmationAction.RETRY)
	_panel.get_node("StorageExchangeRetry").disabled = false
	_panel.get_node("StorageExchangeCancel").visible = false
	_panel.show_error("官方资料准备失败：%s" % detail)
	_panel.tooltip_text = detail
	_panel.get_node("StorageExchangeRetry").grab_focus()


func _retry_bootstrap() -> void:
	if _phase != Phase.BOOTSTRAP_FAILED: return
	if not RocoEdgeHostBinding.require_host(_host, self, "_retry_bootstrap"): return
	_phase = Phase.BOOTSTRAP_RETRYING
	if not _host.retry_bootstrap():
		_phase = Phase.BOOTSTRAP_FAILED
		_panel.show_error("暂时无法重试，请稍后再试。")
		return
	_panel.open("正在重新准备官方资料…\n请稍候，完成后将进入登录。", false, RocoEdgeOfficialStorageExchangePanel.ConfirmationAction.RETRY)
	_panel.tooltip_text = ""
	_panel.get_node("StorageExchangeRetry").disabled = true
	_panel.get_node("StorageExchangeCancel").visible = false


func _sync_buttons() -> void:
	var succeeded := _phase == Phase.CONNECTED
	var home := _home_available()
	_panel.get_node("StorageExchangeConfirm").disabled = _retry_pending or (not succeeded and (_notification == null or not _notification.can_reconnect()))
	_panel.show_home_action(home)
	# The HOME exit takes the 取消 slot so the official two-button row stays
	# intact; dismissal remains available through Esc and the notice's close.
	_panel.get_node("StorageExchangeCancel").visible = not succeeded and not home
	_panel.get_node("StorageExchangeCancel").disabled = _retry_pending
	if not _retry_pending and _notification != null and not _notification.can_reconnect() and not succeeded:
		_panel.get_node("StorageExchangeCancel").grab_focus()


func _on_session_snapshot(id: int, operation: int, online: bool, _uin: int, _room: int, _zone: int, _ticks: int, _inbound: int) -> void:
	if not _retry_pending or operation != RocoEdgeRequestOperation.SESSION_RECONNECT or id != _retry_ticket.request_id(): return
	if online:
		_show_connected()
	else:
		_show_failed("服务器尚未建立在线会话，请重试。")


func _on_command_failed(id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var code := error.code()
	var message := error.message()
	if not _retry_pending or operation != RocoEdgeRequestOperation.SESSION_RECONNECT or id != _retry_ticket.request_id(): return
	if code in ["session.login.credentials_rejected", "auth.helper.session_expired_or_missing"]:
		_show_credentials_expired(message)
	else:
		_show_failed(message)


func _on_login_conflict(notice: RocoEdgeLoginConflict) -> void:
	if _retry_pending:
		_conflict = notice
		_phase = Phase.WAITING_CONFIRMATION
		_panel.close()
		visible = false


func _on_login_conflict_closed(decision: int) -> void:
	if _retry_pending and _conflict != null and decision == _conflict.decision_id():
		_conflict = null
		_show_connecting()


func _on_account_changed() -> void:
	if _notification == null: return
	# Credential invalidation may be published on either side of the terminal
	# reply. Keep this acknowledgement through the old account's clear-to-zero.
	if _phase == Phase.CREDENTIALS_EXPIRED:
		if _host.account_uin() > 0 and (_host.account_uin() != _account_uin or _host.account_session_online()): close()
		return
	# Login failures may clear the projected identity before the request's error
	# arrives. Keep its ticket until that terminal reply; a new account retires it.
	if _host.account_uin() != _account_uin and (not _retry_pending or _host.account_uin() > 0):
		close()
	elif _host.account_session_online() and not _retry_pending and _phase != Phase.CONNECTED:
		_show_connected()


func _on_host_changed(phase: int, detail: String) -> void:
	if phase == RocoEdgeHostPhase.BOOTSTRAP_FAILED:
		_show_bootstrap_failed(detail)
		return
	if phase == RocoEdgeHostPhase.READY:
		# A successful retry re-enters the normal startup path; the root opens
		# the login surface from the same READY publication.
		if _phase in [Phase.BOOTSTRAP_FAILED, Phase.BOOTSTRAP_RETRYING]: close()
		return
	if phase in [
		RocoEdgeHostPhase.STOPPING, RocoEdgeHostPhase.STOPPED,
		RocoEdgeHostPhase.SHUTDOWN_FAILED,
	]: close()


func _fit_canvas() -> void:
	if is_instance_valid(_content_bounds):
		var bounds := _content_bounds.get_global_rect()
		position = bounds.position
		size = bounds.size
	RocoEdgeDesignCanvas.fit(_canvas, size)


func _on_success_timeout() -> void:
	if _phase == Phase.CONNECTED: close()


func _unhandled_key_input(event: InputEvent) -> void:
	if visible and not _retry_pending and _phase not in [Phase.BOOTSTRAP_FAILED, Phase.BOOTSTRAP_RETRYING] and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()
