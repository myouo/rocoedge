extends Node
class_name RocoEdgeCombatClient

## Thin presentation adapter for the Rust-owned combat projection.
## RuntimeHost owns the combat read model, item list, request ownership, action gates,
## presentation serial and backend errors. This node only forwards user intents and
## converts the current Rust projection into temporary values for the battle view.

signal changed
signal items_received(items: Array[RocoEdgeCombatItem])
signal request_failed(operation: int, code: String, message: String, retryable: bool)
signal action_rejected(rejection: RocoEdgeCombatActionRejection)
signal action_submission_failed(ticket: RocoEdgeCombatActionSubmissionTicket, code: String, message: String)
signal presentation_requested(presentation: RocoEdgeCombatPresentation)
signal result_step_confirmation(request_ticket: RocoEdgeRequestTicket, ticket: RocoEdgeCombatResultStepTicket, confirmation: RocoEdgeCombatResultConfirmation)
signal result_step_failed(request_ticket: RocoEdgeRequestTicket, ticket: RocoEdgeCombatResultStepTicket, failure: RocoEdgeCombatResultStepFailure)

const PRESENTATION_RETRY_DELAYS_SEC := [0.5, 1.0, 2.0, 4.0]
enum ActionKind { USE_SKILL, CHANGE_SPIRIT, USE_ITEM, ESCAPE }
## Combat actions the runtime may admit this read. Each value has one owner in
## `RocoEdgeCombatActionView`; no string names are projected across the seam.
enum Permission { CONFIRM_READY, USE_SKILL, CHANGE_SPIRIT, RECOVER, CAPTURE, ESCAPE }
enum PresentationReceipt { NONE, FINISHED, FAILED }

var _host: Variant = null
var _item_read := RocoEdgeCombatItemReadState.create()
var _presentation_retry_attempt := 0
var _presentation_retry_generation := 0
var _presentation_receipt := PresentationReceipt.NONE
var _binding := RocoEdgeHostBinding.new()
var _presentation_receipt_serial := -1
var _presentation_failure_message := ""
var _snapshot_projection_error := false
var _refresh_queued := false
var _action_submission_ticket: RocoEdgeCombatActionSubmissionTicket
@onready var _retry_timer: Timer = $PresentationRetry
@onready var _receipt_retry_timer: Timer = $ReceiptRetry
var _retry_serial := -1
var _retry_generation := -1
var _retry_receipt := PresentationReceipt.NONE
var _retry_failure_message := ""
var _retry_error_message := ""
var _receipt_kind := PresentationReceipt.NONE
var _receipt_serial := -1
var _receipt_message := ""
var _receipt_attempt := 0


func bind(runtime_host: Variant) -> void:
	if _host != null:
		_disconnect_host()
	_presentation_retry_generation += 1
	_host = runtime_host
	_item_read.reset()
	_clear_presentation_receipt()
	_clear_receipt_intent()
	_action_submission_ticket = null
	_snapshot_projection_error = false
	_refresh_queued = false
	if _host == null:
		return
	_binding.connect_to(_host, &"host_state_changed", _on_host_state_changed)
	_binding.connect_to(_host, &"combat_state_changed", _on_combat_state_changed)
	_binding.connect_to(_host, &"combat_items_changed", _on_combat_items_changed)
	_binding.connect_to(_host, &"combat_command_completed", _on_combat_command_completed)
	_binding.connect_to(_host, &"combat_presentation_ready", _on_combat_presentation_ready)
	_binding.connect_to(_host, &"combat_request_failed", _on_combat_request_failed)
	_binding.connect_to(_host, &"request_capacity_available", _on_receipt_capacity_available)
	_binding.connect_to(_host, &"combat_action_rejected", _on_combat_action_rejected)
	_binding.connect_to(_host, &"combat_result_step_confirmation", _on_combat_result_step_confirmation)
	_binding.connect_to(_host, &"combat_result_step_failed", _on_combat_result_step_failed)
	_binding.connect_to(_host, &"combat_read_invalidated", _on_combat_read_invalidated)
	if _host.phase() == RocoEdgeHostPhase.READY:
		refresh()
	changed.emit()


func unbind() -> void:
	_disconnect_host()
	_host = null
	_item_read.reset()
	_action_submission_ticket = null
	_presentation_retry_generation += 1
	_clear_presentation_receipt()
	_clear_receipt_intent()
	_snapshot_projection_error = false
	_refresh_queued = false


func _disconnect_host() -> void:
	_binding.disconnect_all()


func _exit_tree() -> void:
	unbind()


func snapshot() -> RocoEdgeCombatReadSnapshot:
	var current: RocoEdgeCombatReadSnapshot = _host.combat_snapshot() if _host != null else null
	if current != null: _snapshot_projection_error = false
	return current


func has_projection_error() -> bool:
	return _snapshot_projection_error


func items() -> Array[RocoEdgeCombatItem]:
	if _host == null or not _host.has_method("combat_items"):
		return []
	var projected: Array[RocoEdgeCombatItem] = []
	projected.assign(_host.combat_items())
	return projected


func phase() -> int:
	var current := snapshot()
	return current.status().phase().kind() if current != null else RocoEdgeCombatPhase.IDLE


func round_number() -> int:
	var current := snapshot()
	return current.status().round() if current != null else 0


func is_active() -> bool:
	var current := snapshot()
	return current != null and current.status() != null and current.status().phase().is_active()


func can_submit_action() -> bool:
	var current := snapshot()
	return current != null and current.status().can_submit_action()


func opponent_wait() -> RocoEdgeCombatOpponentWait:
	var current := snapshot()
	return current.status().opponent_wait() if current != null else null

func waiting_text() -> RocoEdgeCombatWaitingText:
	var current := snapshot()
	return current.status().waiting_text() if current != null else null


func result_mode() -> RocoEdgeCombatResultPresentation:
	if _host == null or not _host.has_method("combat_result_mode"):
		return RocoEdgeCombatResultPresentation.unavailable()
	var mode: RocoEdgeCombatResultPresentation = _host.combat_result_mode()
	return mode


func result_prompt() -> RocoEdgeCombatResultPrompt:
	var current := snapshot()
	return current.result_prompt() if current != null else null


func confirm_user_prompt(ticket: RocoEdgeCombatResultStepTicket) -> RocoEdgeRequestTicket:
	if ticket == null or not RocoEdgeHostBinding.require_host(_host, self, "confirm_user_prompt"):
		return null
	# This helper is only for actual user prompts. Dispatch admission is not
	# confirmation; the returned ticket is only this request attempt's identity.
	return _host.combat_confirm_result_step(ticket)


func choose_result_skill(ticket: RocoEdgeCombatResultStepTicket, choice: RocoEdgeCombatResultSkillChoice) -> RocoEdgeRequestTicket:
	if ticket == null or choice == null or not RocoEdgeHostBinding.require_host(_host, self, "choose_result_skill"):
		return null
	return _host.combat_choose_result_skill(ticket, choice)


func active_presentation() -> RocoEdgeCombatPresentation:
	var current := snapshot()
	return current.status().presentation() if current != null else null


func has_pending_terminal_presentation() -> bool:
	var current := snapshot()
	return current != null and current.status().terminal_view().kind() == RocoEdgeCombatTerminalView.PLAYBACK


func presentation_serial() -> int:
	var current := active_presentation()
	return current.serial() if current != null else -1


func has_pending_operation(operation: int) -> bool:
	return _host != null and bool(_host.pending_operation(operation))


func track_action_submission_ticket(ticket: RocoEdgeCombatActionSubmissionTicket) -> void:
	_action_submission_ticket = ticket


func clear_action_submission_ticket(ticket: RocoEdgeCombatActionSubmissionTicket) -> void:
	if _action_submission_ticket == ticket:
		_action_submission_ticket = null


func refresh() -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "refresh"):
		return false
	if has_pending_operation(RocoEdgeRequestOperation.COMBAT_REFRESH):
		_refresh_queued = true
		return true
	_refresh_queued = false
	return _host.combat_refresh()


func _flush_queued_refresh() -> void:
	if _refresh_queued and not has_pending_operation(RocoEdgeRequestOperation.COMBAT_REFRESH):
		refresh()


func refresh_items() -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "refresh_items"): return false
	if has_pending_operation(RocoEdgeRequestOperation.COMBAT_ITEMS): return false
	var admitted: bool = _host.combat_refresh_items()
	var read := snapshot()
	if admitted and read != null: _item_read.mark_admitted(read)
	return admitted


func _refresh_items_if_changed() -> void:
	var read := snapshot()
	if read != null and _item_read.needs_refresh(read): refresh_items()


## Returns one `RocoEdgeRequestAdmission.STATUS_*` value instead of a bare bool so
## the caller can tell a capacity refusal (wait for `request_capacity_available`)
## from a permission, pending or cold-host refusal (do not wait for capacity).
func confirm_frontend_ready() -> int:
	if not _action_allowed(Permission.CONFIRM_READY):
		return RocoEdgeRequestAdmission.STATUS_REJECTED
	if has_pending_operation(RocoEdgeRequestOperation.COMBAT_READY):
		return RocoEdgeRequestAdmission.STATUS_ALREADY_PENDING
	if not RocoEdgeHostBinding.require_host(_host, self, "confirm_frontend_ready"):
		return RocoEdgeRequestAdmission.STATUS_TEMPORARILY_UNAVAILABLE
	var admission := _host.combat_frontend_ready() as RocoEdgeRequestAdmission
	if admission == null:
		return RocoEdgeRequestAdmission.STATUS_TEMPORARILY_UNAVAILABLE
	return admission.status()


func submit_skill(skill_id: int, expected_scope: RocoEdgeCombatActionScope = null) -> bool:
	if skill_id <= 0:
		return false
	return _submit_action(ActionKind.USE_SKILL, skill_id, Permission.USE_SKILL, expected_scope)


func submit_change_spirit(position: int, expected_scope: RocoEdgeCombatActionScope = null) -> bool:
	if position < 1 or position > 6:
		return false
	return _submit_action(ActionKind.CHANGE_SPIRIT, position, Permission.CHANGE_SPIRIT, expected_scope)


func submit_item(item_id: int, kind: int, expected_scope: RocoEdgeCombatActionScope = null) -> bool:
	if item_id <= 0 or kind not in [RocoEdgeCombatItemPage.CAPTURE, RocoEdgeCombatItemPage.RECOVERY]:
		return false
	var permission := Permission.CAPTURE if kind == RocoEdgeCombatItemPage.CAPTURE else Permission.RECOVER
	return _submit_action(ActionKind.USE_ITEM, item_id, permission, expected_scope)


func submit_escape(expected_scope: RocoEdgeCombatActionScope = null) -> bool:
	return _submit_action(ActionKind.ESCAPE, 0, Permission.ESCAPE, expected_scope)


func finish_presentation(serial: int) -> bool:
	return _request_presentation_receipt(PresentationReceipt.FINISHED, serial, "")


func fail_presentation(serial: int, message: String) -> bool:
	return _request_presentation_receipt(PresentationReceipt.FAILED, serial, message)


## The runtime holds the presentation open until one of these two receipts
## arrives and has no missing-receipt watchdog, so a temporary admission refusal
## must retain the receipt and deliver it once capacity returns. `true` means
## the receipt is delivered or retained; `false` means the serial is stale.
func _request_presentation_receipt(kind: PresentationReceipt, serial: int, message: String) -> bool:
	if not _matches_active_presentation(serial):
		return false
	_receipt_kind = kind
	_receipt_serial = serial
	_receipt_message = message
	_receipt_attempt = 0
	if _receipt_retry_timer != null:
		_receipt_retry_timer.stop()
	var delivered := _deliver_presentation_receipt()
	return delivered or _receipt_kind != PresentationReceipt.NONE


func _deliver_presentation_receipt() -> bool:
	if _receipt_kind == PresentationReceipt.NONE:
		return false
	if not _matches_active_presentation(_receipt_serial):
		_clear_receipt_intent()
		return false
	# An older presentation command may still own the request slot. Its
	# completion wakes this receipt instead of losing it.
	if has_pending_operation(RocoEdgeRequestOperation.COMBAT_PRESENTATION):
		_schedule_receipt_retry()
		return false
	if _host == null or not RocoEdgeHostBinding.require_host(_host, self, "presentation_receipt"):
		_clear_receipt_intent()
		return false
	var kind := _receipt_kind
	var serial := _receipt_serial
	var message := _receipt_message
	var accepted := bool(_host.combat_finish_presentation(serial)) if kind == PresentationReceipt.FINISHED else bool(_host.combat_fail_presentation(serial, message))
	if not accepted:
		_schedule_receipt_retry()
		return false
	_presentation_receipt = kind
	_presentation_receipt_serial = serial
	_presentation_failure_message = message if kind == PresentationReceipt.FAILED else ""
	_clear_receipt_intent()
	return true


func _schedule_receipt_retry() -> void:
	if _receipt_retry_timer == null:
		return
	var last_index := PRESENTATION_RETRY_DELAYS_SEC.size() - 1
	if _receipt_attempt == PRESENTATION_RETRY_DELAYS_SEC.size():
		push_warning("Combat presentation receipt is still refused; retrying until the presentation changes.")
	var delay: float = float(PRESENTATION_RETRY_DELAYS_SEC[mini(_receipt_attempt, last_index)])
	_receipt_attempt += 1
	_receipt_retry_timer.start(delay)


func _on_receipt_retry_timeout() -> void:
	_deliver_presentation_receipt()


func _on_receipt_capacity_available() -> void:
	_deliver_presentation_receipt()


func _clear_receipt_intent() -> void:
	if _receipt_retry_timer != null:
		_receipt_retry_timer.stop()
	_receipt_kind = PresentationReceipt.NONE
	_receipt_serial = -1
	_receipt_message = ""
	_receipt_attempt = 0


func abort() -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "abort"): return false
	return _host.combat_abort()


func _submit_action(kind: ActionKind, value: int, permission: Permission, expected_scope: RocoEdgeCombatActionScope = null) -> bool:
	if not _action_allowed(permission) or has_pending_operation(RocoEdgeRequestOperation.COMBAT_ACTION):
		return false
	var active_position := _active_position()
	if active_position < 1 or active_position > 6:
		return false
	var action_kind := int(kind)
	var scope := expected_scope
	if scope != null:
		return _host.combat_submit_action_in_scope(action_kind, active_position, value, scope)
	return _host.combat_submit_action(action_kind, active_position, value)


func _action_allowed(permission: Permission) -> bool:
	var current := snapshot()
	if current == null: return false
	var actions := current.actions()
	match permission:
		Permission.CONFIRM_READY: return actions.can_confirm_ready()
		Permission.USE_SKILL: return actions.can_use_skill()
		Permission.CHANGE_SPIRIT: return actions.can_change_spirit()
		Permission.RECOVER: return actions.can_recover()
		Permission.CAPTURE: return actions.can_capture()
		Permission.ESCAPE: return actions.can_escape()
	return false


func _active_position() -> int:
	var current := snapshot()
	return current.my_side().active_position() if current != null else 0


func _matches_active_presentation(serial: int) -> bool:
	return serial > 0 and _host != null and int(_host.combat_presentation_serial()) == serial


func _on_host_state_changed(next_phase: int, _detail: String) -> void:
	if next_phase == RocoEdgeHostPhase.READY:
		call_deferred("_deliver_presentation_receipt")
		refresh()
	elif next_phase in [
		RocoEdgeHostPhase.STOPPING, RocoEdgeHostPhase.STOPPED,
		RocoEdgeHostPhase.BOOTSTRAP_FAILED, RocoEdgeHostPhase.SHUTDOWN_FAILED,
	]:
		_presentation_retry_generation += 1
		_clear_presentation_receipt()
		_clear_receipt_intent()
		changed.emit()


func _on_combat_state_changed() -> void:
	_snapshot_projection_error = false
	_refresh_items_if_changed()
	changed.emit()
	# A native host may still be unwinding response publication. Check request
	# availability in the deferred flush, rather than discarding the wake-up here.
	if _refresh_queued:
		call_deferred("_flush_queued_refresh")


func _on_combat_items_changed() -> void:
	items_received.emit(items())
	changed.emit()
	_refresh_items_if_changed()


func _on_combat_command_completed(operation: int) -> void:
	if operation == RocoEdgeRequestOperation.COMBAT_ACTION:
		_action_submission_ticket = null
	if operation == RocoEdgeRequestOperation.COMBAT_PRESENTATION:
		_presentation_retry_generation += 1
		_clear_presentation_receipt()
		_presentation_retry_attempt = 0
		# The completed command may have been the in-flight one that refused the
		# receipt; retry after the request slot is released.
		call_deferred("_deliver_presentation_receipt")
	if operation != RocoEdgeRequestOperation.COMBAT_ITEMS:
		refresh()


func _on_combat_presentation_ready(presentation: RocoEdgeCombatPresentation) -> void:
	if _host == null: return
	var serial := presentation.serial()
	if serial <= 0:
		_reject_presentation("RuntimeHost 战斗表现计划缺少有效序号。")
		return
	if serial != int(_host.combat_presentation_serial()): return
	var current_phase := phase()
	var trigger := presentation.trigger()
	var valid := false
	match current_phase:
		RocoEdgeCombatPhase.PLAYING_OPENING: valid = trigger.kind() == RocoEdgeCombatPresentationTrigger.BATTLE_OPENING
		RocoEdgeCombatPhase.PLAYING_ROUND_RESULT: valid = trigger.kind() == RocoEdgeCombatPresentationTrigger.ROUND_RESOLUTION
		RocoEdgeCombatPhase.FINISHED: valid = has_pending_terminal_presentation() and trigger.kind() == RocoEdgeCombatPresentationTrigger.ROUND_RESOLUTION
		RocoEdgeCombatPhase.WAITING_MY_EXTRA_SWITCH, RocoEdgeCombatPhase.WAITING_OPPONENT_EXTRA_SWITCH:
			var extra := trigger.extra_switch_payload()
			valid = extra != null
			if valid and extra.side().kind() != (RocoEdgeCombatPresentationSide.MY if current_phase == RocoEdgeCombatPhase.WAITING_MY_EXTRA_SWITCH else RocoEdgeCombatPresentationSide.RIVAL):
				_reject_presentation("额外换宠表现计划 #%d 的阵营与战斗相位不匹配。" % serial)
				return
	if not valid:
		_reject_presentation("战斗相位与表现计划 #%d 的触发事件不匹配。" % serial)
		return
	_presentation_retry_attempt = 0
	_presentation_retry_generation += 1
	_clear_presentation_receipt()
	presentation_requested.emit(presentation)


func _reject_presentation(message: String) -> void:
	var serial := int(_host.combat_presentation_serial()) if _host != null else -1
	if serial > 0 and fail_presentation(serial, message):
		return
	request_failed.emit(RocoEdgeRequestOperation.COMBAT_PRESENTATION, "invalid_presentation", message, false)


func _on_combat_request_failed(operation: int, error: RocoEdgeRuntimeError) -> void:
	var code := error.code()
	var message := error.message()
	var retryable := error.retryability() == RocoEdgeRuntimeError.RETRYABILITY_RETRYABLE
	if operation == RocoEdgeRequestOperation.COMBAT_ACTION and _action_submission_ticket != null:
		var ticket := _action_submission_ticket
		_action_submission_ticket = null
		action_submission_failed.emit(ticket, code, message)
	if code.begins_with("combat_projection") or code == "invalid_projection": _snapshot_projection_error = true
	if operation == RocoEdgeRequestOperation.COMBAT_REFRESH and _refresh_queued:
		call_deferred("_flush_queued_refresh")
	if operation == RocoEdgeRequestOperation.COMBAT_PRESENTATION and retryable:
		var serial := int(_host.combat_presentation_serial()) if _host != null else -1
		if _schedule_presentation_retry(serial, message):
			return
	request_failed.emit(operation, code, message, retryable)
	changed.emit()

func _on_combat_action_rejected(rejection: RocoEdgeCombatActionRejection) -> void:
	action_rejected.emit(rejection)


func _on_combat_result_step_confirmation(request_ticket: RocoEdgeRequestTicket, ticket: RocoEdgeCombatResultStepTicket, confirmation: RocoEdgeCombatResultConfirmation) -> void:
	result_step_confirmation.emit(request_ticket, ticket, confirmation)


func _on_combat_result_step_failed(request_ticket: RocoEdgeRequestTicket, ticket: RocoEdgeCombatResultStepTicket, failure: RocoEdgeCombatResultStepFailure) -> void:
	result_step_failed.emit(request_ticket, ticket, failure)


func _on_combat_read_invalidated() -> void:
	refresh()


func _schedule_presentation_retry(serial: int, message: String) -> bool:
	if serial <= 0 or serial != _presentation_receipt_serial or _presentation_receipt == PresentationReceipt.NONE or _presentation_retry_attempt >= PRESENTATION_RETRY_DELAYS_SEC.size():
		return false
	var delay: float = float(PRESENTATION_RETRY_DELAYS_SEC[_presentation_retry_attempt])
	_presentation_retry_attempt += 1
	_retry_serial = serial
	_retry_generation = _presentation_retry_generation
	_retry_receipt = _presentation_receipt
	_retry_failure_message = _presentation_failure_message
	_retry_error_message = message
	_retry_timer.start(delay)
	return true


func _on_presentation_retry_timeout() -> void:
	if _retry_generation != _presentation_retry_generation or not _matches_active_presentation(_retry_serial) or _presentation_receipt != _retry_receipt:
		return
	var sent := fail_presentation(_retry_serial, _retry_failure_message) if _retry_receipt == PresentationReceipt.FAILED else finish_presentation(_retry_serial)
	if not sent:
		request_failed.emit(RocoEdgeRequestOperation.COMBAT_PRESENTATION, "presentation_retry_rejected", _retry_error_message, false)


func _clear_presentation_receipt() -> void:
	if _retry_timer != null:
		_retry_timer.stop()
	_retry_serial = -1
	_retry_generation = -1
	_retry_receipt = PresentationReceipt.NONE
	_retry_failure_message = ""
	_retry_error_message = ""
	_presentation_receipt = PresentationReceipt.NONE
	_presentation_receipt_serial = -1
	_presentation_failure_message = ""


func _ready() -> void:
	_retry_timer.timeout.connect(_on_presentation_retry_timeout)
	_receipt_retry_timer.timeout.connect(_on_receipt_retry_timeout)
