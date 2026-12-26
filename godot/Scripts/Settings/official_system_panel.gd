extends Control
class_name RocoEdgeOfficialSystemPanel

## Activity 3101's authored UI. Account values and request ownership live in Rust;
## this view retains only navigation, input and confirmation presentation.

enum Action { CHOOSE, PAGE, CLOSE, ATTENTION, ATTENTION_PREVIOUS, ATTENTION_NEXT, CONTRACT, PRIVACY, CHILD_PRIVACY, SECURITY_OPEN, SECURITY_CLOSE, SECURITY_SUBMIT, SECURITY_FORGOT, CANCEL_RECOVERY, FORCE_DISABLE }
enum Setting { VOICE, INVITES, ROLES, BUBBLES, INFORMATION, PETS, EFFECTS, BIRTHDAY, PET_BOOK, TOWER, LADDER, DEPARTMENT, SECURITY, TAB }
enum Link { CONTRACT, PRIVACY, CHILD_PRIVACY }
enum Field { CODE, CONFIRM_CODE, VERIFY_CODE, ID_CARD, REAL_NAME, OLD_CODE, NEW_CODE, CONFIRM_NEW_CODE }
# Closed Rust/Godot enum projections, in declaration order.
enum SecurityState { UNKNOWN, ENABLED, DISABLED, RECOVERY_WAITING, RECOVERY_READY }
enum Operation { QUERY, BASIC, ADVANCED, ENABLE_CODE, DISABLE_CODE, RECOVER_CODE, CHANGE_CODE, CANCEL_RECOVERY, FORCE_DISABLE }
enum Outcome { APPLIED, REJECTED, UNCERTAIN, FAILED }
enum Confirmation { NONE, CANCEL_RECOVERY, FORCE_DISABLE }

signal closed
signal link_requested(link: Link)

@onready var _attention: Control = $Attention
@onready var _security: Control = $Security
@onready var _notice: RocoEdgeOfficialStorageExchangePanel = $Notice
@onready var _timer: Timer = $RecoveryTimer
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _pages: Array[Control] = []
var _security_pages: Array[Control] = []
var _attention_pages: Array[Control] = []
var _choices: Array[Control] = []
var _buttons: Array[BaseButton] = []
var _inputs: Array[LineEdit] = []
var _page := 0
var _security_page := 0
var _attention_page := 0
@onready var _controls: RocoEdgeControlSettingsPanel = $Main/Shortcuts
var _confirmation := Confirmation.NONE


func _ready() -> void:
	for node in find_children("*", "Control", true, false):
		if node.has_meta("system_page"): _pages.append(node)
		if node.has_meta("system_security_page"): _security_pages.append(node)
		if node.has_meta("system_attention_page"): _attention_pages.append(node)
		if node.has_meta("system_choice_group"): _choices.append(node)
		if node.has_meta("system_action"):
			var button := node as BaseButton
			_buttons.append(button)
			button.pressed.connect(_on_action.bind(int(node.get_meta("system_action")), int(node.get_meta("system_value")), int(node.get_meta("system_group"))))
		if node.has_meta("system_field"):
			var input := node as LineEdit
			_inputs.append(input)
			input.text_changed.connect(_sanitize_input.bind(input))
	_notice.confirmed.connect(_confirm_notice)
	_notice.canceled.connect(_cancel_notice)
	_timer.timeout.connect(_on_recovery_tick)
	_refresh()


func bind(host: Variant) -> void:
	if _host == host: return
	_binding.disconnect_all()
	close()
	_host = host
	_controls.bind(host)
	if _host != null:
		_binding.connect_to(_host, &"system_state_changed", _refresh)
		_binding.connect_to(_host, &"system_operation_finished", _on_operation_finished)
		_binding.connect_to(_host, &"account_state_changed", _on_account_changed)
	_refresh()


func _exit_tree() -> void:
	_binding.disconnect_all()
	_controls.bind(null)
	# The guard in bind() answers with the host it was handed last time, so this has to
	# go with the connections: the panel is authored in the shell's scene, and the next
	# re-entry binds the same host, which a surviving field would turn into a no-op.
	_host = null


func shortcut_settings() -> RocoEdgeControlSettingsPanel:
	return _controls


func quick_actions_priority_controls() -> Array[Control]:
	return [_security, _notice]


func open() -> void:
	_page = 0
	_attention.visible = false
	_close_security()
	_controls.close()
	_cancel_notice()
	visible = true
	_refresh()
	if _host != null and not _host.system_busy():
		_refresh_settings()


func close() -> void:
	visible = false
	_attention.visible = false
	_close_security()
	_controls.close()
	_cancel_notice()
	_timer.stop()
	for button in _buttons:
		(button as RocoEdgeOfficialSystemButton)._reset()
	closed.emit()


func reset_presentation() -> void:
	close()
	_refresh()


func _snapshot() -> RocoEdgeSystemSnapshot:
	return _host.system_snapshot() if _host != null else null


func _security_state(snapshot: RocoEdgeSystemSnapshot) -> SecurityState:
	return snapshot.security_state() if snapshot != null else SecurityState.UNKNOWN


func _refresh() -> void:
	if not is_node_ready(): return
	var snapshot := _snapshot()
	var known := snapshot != null
	var state := _security_state(snapshot)
	var busy: bool = _host != null and _host.system_busy()
	var online: bool = _host != null and _host.account_session_online()
	var enabled := state in [SecurityState.ENABLED, SecurityState.RECOVERY_WAITING, SecurityState.RECOVERY_READY]
	var help_page := _page >= 5
	for page in _pages: page.visible = int(page.get_meta("system_page")) == _page
	$Main/btnClose.visible = not help_page
	$Main/btnSelector/btnGotoPage_5.visible = help_page
	for page in _security_pages: page.visible = int(page.get_meta("system_security_page")) == _security_page
	for page in _attention_pages: page.visible = int(page.get_meta("system_attention_page")) == _attention_page
	for choice in _choices:
		var group := int(choice.get_meta("system_choice_group"))
		var value := int(choice.get_meta("system_choice_value"))
		var selected := false
		if group == Setting.SECURITY:
			selected = known and value == int(enabled)
		elif group == Setting.TAB:
			selected = value == (4 if help_page else _page)
		elif known:
			selected = value == snapshot.selection(group)
		var playback := choice.get_node("Playback") as AnimationPlayer
		playback.play(&"selected" if selected else &"normal")
		playback.seek(0, true)
	for button in _buttons:
		var action := int(button.get_meta("system_action"))
		button.disabled = action in [Action.CHOOSE, Action.SECURITY_OPEN, Action.SECURITY_SUBMIT, Action.SECURITY_FORGOT, Action.CANCEL_RECOVERY, Action.FORCE_DISABLE] and (busy or not known or not online)
	$Main/node1/popSet.visible = known and snapshot.selection(Setting.ROLES) == 1
	$Main/node4/useCodeBTN.disabled = busy or not online or state != SecurityState.DISABLED
	$Main/node4/unCodeBTN.disabled = busy or not online or not enabled
	$Main/node4/btnReset.visible = known and enabled
	$Main/node4/safeCodeContent/node1.visible = state not in [SecurityState.RECOVERY_WAITING, SecurityState.RECOVERY_READY]
	$Main/node4/safeCodeContent/node2.visible = state in [SecurityState.RECOVERY_WAITING, SecurityState.RECOVERY_READY]
	$Main/node4/safeCodeContent/node2/countdownTitle.visible = state == SecurityState.RECOVERY_WAITING
	$Main/node4/safeCodeContent/node2/stateBtn/btnCancelCode.visible = state == SecurityState.RECOVERY_WAITING
	$Main/node4/safeCodeContent/node2/stateBtn/btnForceClose.visible = state == SecurityState.RECOVERY_READY
	$Main/cdMsg.visible = _page == 3 and state == SecurityState.RECOVERY_WAITING
	for input in _inputs: input.editable = not busy
	_refresh_countdown(snapshot)


func _refresh_countdown(snapshot: RocoEdgeSystemSnapshot) -> void:
	if not visible or _security_state(snapshot) != SecurityState.RECOVERY_WAITING:
		_timer.stop()
		return
	var remaining := snapshot.recovery_remaining_seconds()
	$Main/cdMsg/txtCD.text = "%d天 %02d:%02d:%02d" % [remaining / 86400, (remaining / 3600) % 24, (remaining / 60) % 60, remaining % 60]
	if _timer.is_stopped(): _timer.start()


func _on_recovery_tick() -> void:
	var snapshot := _snapshot()
	_refresh_countdown(snapshot)
	if visible and snapshot != null and snapshot.security_state() == SecurityState.RECOVERY_WAITING and snapshot.recovery_remaining_seconds() == 0:
		_timer.stop()
		if not _host.system_busy(): _refresh_settings()


func _refresh_settings() -> void:
	if _host == null or not _host.system_query_settings():
		if visible: _notice.open("读取系统设置失败，请确认已登录后重试。")
	_refresh()


func _on_account_changed() -> void:
	if _host == null or not _host.account_session_online(): close()
	_refresh()


func _on_action(action: Action, value: int, group: int) -> void:
	if not visible: return
	if action in [Action.CHOOSE, Action.SECURITY_OPEN, Action.SECURITY_SUBMIT, Action.SECURITY_FORGOT, Action.CANCEL_RECOVERY, Action.FORCE_DISABLE]:
		if not RocoEdgeHostBinding.require_host(_host, self, "_on_action"): return
		if _host.system_busy() or _snapshot() == null: return
	match action:
		Action.CHOOSE:
			var accepted: bool = _host.system_choose(group, value)
			if accepted and group == Setting.VOICE:
				AudioServer.set_bus_mute(0, value == 0)
			if not accepted:
				_notice.open("设置暂时无法保存，请重新打开系统设置后重试。")
			_refresh()
		Action.PAGE:
			_controls.close()
			_page = value
			_refresh()
		Action.CLOSE:
			if _attention.visible: _attention.visible = false
			else: close()
		Action.ATTENTION:
			_attention_page = 0
			_attention.visible = true
			_refresh_attention()
		Action.ATTENTION_PREVIOUS, Action.ATTENTION_NEXT:
			_attention_page = 0 if action == Action.ATTENTION_PREVIOUS else 1
			_refresh_attention()
		Action.CONTRACT: link_requested.emit(Link.CONTRACT)
		Action.PRIVACY: link_requested.emit(Link.PRIVACY)
		Action.CHILD_PRIVACY: link_requested.emit(Link.CHILD_PRIVACY)
		Action.SECURITY_OPEN: _open_security(value)
		Action.SECURITY_CLOSE: _close_security()
		Action.SECURITY_FORGOT: _open_security(3)
		Action.SECURITY_SUBMIT: _submit_security()
		Action.CANCEL_RECOVERY:
			_confirmation = Confirmation.CANCEL_RECOVERY
			_notice.open("撤销强制关闭申请后，将继续保留当前安全码保护。确认撤销？")
		Action.FORCE_DISABLE:
			_confirmation = Confirmation.FORCE_DISABLE
			_notice.open("强制关闭后，宠物放生等操作将失去安全码保护。确认关闭？")


func _confirm_notice() -> void:
	var confirmation := _confirmation
	_cancel_notice()
	var accepted := true
	if confirmation == Confirmation.CANCEL_RECOVERY:
		accepted = _host != null and _host.system_cancel_safe_code_recovery()
	elif confirmation == Confirmation.FORCE_DISABLE:
		accepted = _host != null and _host.system_force_disable_safe_code()
	if not accepted: _notice.open("操作暂时无法提交，请重新打开系统设置后重试。")
	_refresh()


func _cancel_notice() -> void:
	_confirmation = Confirmation.NONE
	_notice.close()


func _refresh_attention() -> void:
	_refresh()
	_attention.get_node("btnUp").visible = _attention_page == 1
	_attention.get_node("btnDown").visible = _attention_page == 0


func _open_security(page: int) -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_open_security"): return
	if _host.system_busy() or _snapshot() == null: return
	_clear_inputs()
	_security_page = page
	_security.visible = true
	_refresh()
	for input in _inputs:
		if input.is_visible_in_tree():
			input.grab_focus()
			break


func _close_security() -> void:
	_security.visible = false
	_clear_inputs()


func _clear_inputs() -> void:
	for input in _inputs: input.text = ""


func _sanitize_input(text: String, input: LineEdit) -> void:
	var field := int(input.get_meta("system_field"))
	if field == Field.REAL_NAME: return
	var filtered := ""
	for character in text:
		if character >= "0" and character <= "9": filtered += character
		elif field == Field.ID_CARD and character.to_upper() == "X" and filtered.length() == 17: filtered += "X"
	if filtered != text:
		var caret := input.caret_column
		input.text = filtered
		input.caret_column = mini(caret, filtered.length())


func _text(field: Field) -> String:
	for input in _inputs:
		if int(input.get_meta("system_field")) == field and input.is_visible_in_tree(): return input.text.strip_edges()
	return ""


func _submit_security() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_submit_security"): return
	if _host.system_busy() or not _security.visible: return
	var snapshot := _snapshot()
	if snapshot == null:
		_notice.open("操作暂时无法提交，请重新打开系统设置后重试。")
		return
	var message := ""
	var accepted := false
	var check: RocoEdgeSystemInputCheck
	match _security_page:
		0:
			check = snapshot.validate_enable_safe_code(_text(Field.CODE), _text(Field.CONFIRM_CODE))
			if not check.accepted(): message = String(check.message())
			else: accepted = _host.system_enable_safe_code(_text(Field.CODE))
		2:
			check = snapshot.validate_disable_safe_code(_text(Field.VERIFY_CODE))
			if not check.accepted(): message = String(check.message())
			else: accepted = _host.system_disable_safe_code(_text(Field.VERIFY_CODE))
		3:
			check = snapshot.validate_recovery_identity(_text(Field.ID_CARD), _text(Field.REAL_NAME))
			if not check.accepted(): message = String(check.message())
			else: accepted = _host.system_request_safe_code_recovery(_text(Field.ID_CARD), _text(Field.REAL_NAME))
		5:
			check = snapshot.validate_change_safe_code(_text(Field.OLD_CODE), _text(Field.NEW_CODE), _text(Field.CONFIRM_NEW_CODE))
			if not check.accepted(): message = String(check.message())
			else: accepted = _host.system_change_safe_code(_text(Field.OLD_CODE), _text(Field.NEW_CODE))
	if not message.is_empty():
		_notice.open(message)
	elif accepted:
		_clear_inputs()
		_refresh()
	else:
		_notice.open("操作暂时无法提交，请重新打开系统设置后重试。")


func _on_operation_finished(operation: Operation, outcome: Outcome, message: String) -> void:
	if not visible: return
	if outcome != Outcome.APPLIED or not message.is_empty() and _snapshot() == null:
		_notice.open(message if not message.is_empty() else "操作失败，请重新打开系统设置后重试。")
		return
	if operation in [Operation.QUERY, Operation.BASIC, Operation.ADVANCED]: return
	if operation in [Operation.CANCEL_RECOVERY, Operation.FORCE_DISABLE] or _security.visible:
		_clear_inputs()
		_security.visible = true
		match operation:
			Operation.ENABLE_CODE: _security_page = 1
			Operation.RECOVER_CODE: _security_page = 4
			_:
				_security_page = 7
				$Security/node8/txtMsg.text = {Operation.DISABLE_CODE: "安全码保护已关闭", Operation.CHANGE_CODE: "修改密码成功", Operation.CANCEL_RECOVERY: "撤销成功", Operation.FORCE_DISABLE: "安全码保护已强制关闭"}.get(operation, "操作成功")
		_refresh()
