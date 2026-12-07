extends Control
class_name RocoEdgeLoginConflictDialog

## Scenes/OfficialLoginConflict.tscn owns the official alert and both answer buttons.
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _notice: RocoEdgeLoginConflict
var _pending := false
@onready var _canvas: Control = $Canvas
@onready var _title: Label = $Canvas/Title
@onready var _message: Label = $Canvas/Message
@onready var _yes: Button = $Canvas/Yes
@onready var _no: Button = $Canvas/No
@onready var _error: Label = $Canvas/Error


func _ready() -> void:
	_yes.pressed.connect(_answer.bind(true))
	_no.pressed.connect(_answer.bind(false))
	resized.connect(_fit_canvas)
	_fit_canvas()


func _fit_canvas() -> void:
	RocoEdgeDesignCanvas.fit(_canvas, size)


func _input(event: InputEvent) -> void:
	if is_visible_in_tree() and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()


func bind(runtime_host: Variant) -> void:
	_binding.disconnect_all()
	close()
	_host = runtime_host
	if _host == null: return
	_binding.connect_to(_host, &"login_conflict_required", present, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"login_conflict_closed", _on_closed)
	_binding.connect_to(_host, &"login_conflict_answer_failed", _on_failed)
	_binding.connect_to(_host, &"account_state_changed", refresh)
	_binding.connect_to(_host, &"host_state_changed", _on_host_changed)
	refresh()


func refresh() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "refresh"): return
	var notice: RocoEdgeLoginConflict = _host.account_login_conflict()
	if notice == null:
		close()
	else:
		present(notice)


func present(notice: RocoEdgeLoginConflict) -> void:
	# Dropping this prompt is the one failure here that strands the player: the runtime
	# is waiting on a decision the dialog never asked for, and login never proceeds.
	if not RocoEdgeHostBinding.require_host(_host, self, "present"): return
	# A deferred notification may outlive its decision even within one binding.
	var active: RocoEdgeLoginConflict = _host.account_login_conflict()
	if active == null or active.decision_id() != notice.decision_id(): return
	if _notice != null and _notice.decision_id() == notice.decision_id():
		visible = true
		return
	_notice = notice
	_pending = _host.pending_operation(RocoEdgeRequestOperation.SESSION_RESOLVE_LOGIN_CONFLICT)
	_title.text = notice.title()
	_message.text = notice.content()
	_yes.text = notice.confirm_text()
	_no.text = notice.cancel_text()
	_error.text = ""
	_sync_buttons()
	visible = true
	if is_visible_in_tree() and not _pending: _yes.grab_focus()


func close() -> void:
	visible = false
	_notice = null
	_pending = false
	if _error != null: _error.text = ""


func _answer(proceed: bool) -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_answer"): return
	if _notice == null or _pending or not is_visible_in_tree(): return
	var decision := _notice.decision_id()
	_pending = true
	_error.text = ""
	_sync_buttons()
	if not _host.resolve_login_conflict(decision, proceed):
		if _notice != null and _notice.decision_id() == decision:
			_pending = false
			_error.text = "提交登录确认失败" if proceed else "取消登录失败"
			_sync_buttons()


func _sync_buttons() -> void:
	_yes.disabled = _pending
	_no.disabled = _pending


func _on_closed(decision: int) -> void:
	if _notice != null and _notice.decision_id() == decision: close()


func _on_failed(decision: int, error: RocoEdgeRuntimeError) -> void:
	if _notice == null or _notice.decision_id() != decision: return
	_pending = false
	_error.text = error.message()
	_sync_buttons()


func _on_host_changed(phase: int, _detail: String) -> void:
	if phase in [
		RocoEdgeHostPhase.STOPPING, RocoEdgeHostPhase.STOPPED,
		RocoEdgeHostPhase.BOOTSTRAP_FAILED, RocoEdgeHostPhase.SHUTDOWN_FAILED,
	]: close()


func _exit_tree() -> void:
	bind(null)
