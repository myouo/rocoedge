extends Control
class_name RocoEdgeBagParadiseCultivationPanel

## The bag's 乐园 window: the RocoAI Paradise cultivation page over one selected pet.
##
## The shared backend already owns prepare/run/status/cancel and pushes live
## cultivation snapshots over the runtime notification stream; this panel owns the
## page -- target relationship, plan mode, the three switches, the five stat
## goals, the cultivation log, and the achieved-target replacement confirmation.
## `official_bag` forwards the host's typed Paradise results and failures here,
## because the same failure signal also carries every other pet command whose
## status line must stay put.
##
## The panel never subscribes to host signals itself, and it never cancels on
## `bind(null)`: a logout unmounts the node, so there is no one left to report a
## stop to, and the next login clears the runtime session anyway.

signal activity_changed
signal bag_refresh_requested

const LOG_LIMIT := 200
const LOG_VISIBLE_LINES := 6

const RULES = preload("res://Scripts/Bag/paradise_cultivation_rules.gd")
const LOG_HINT := "[color=#386aa6]暂无培养记录[/color]"


## One selectable row: its enum value, the button that picks it, and the chosen marker
## drawn inside that button. The target row and the mode row are the same shape, so one
## record keeps the value, button and marker from ever drifting apart.
class Choice:
	var value: int
	var button: RocoEdgeOfficialTextureButton
	var chosen: Control

	func _init(choice: int, control: RocoEdgeOfficialTextureButton, selection: Control) -> void:
		value = choice
		button = control
		chosen = selection


class View:
	var pet_icon: RocoEdgeOfficialRemoteImage
	var pet_name: Label
	var pet_meta: Label
	var pet_level: Label
	var pet_hp: Label
	var pet_health: TextureProgressBar
	var close: RocoEdgeOfficialTextureButton
	var targets: Array[Choice] = []
	var modes: Array[Choice] = []
	var purchase: CheckBox
	var forget: CheckBox
	var partial: CheckBox
	var stat_total: Label
	var stat_inputs: Array[LineEdit] = []
	var adopt: CheckBox
	var cancel: RocoEdgeOfficialTextureButton
	var retry: RocoEdgeOfficialTextureButton
	var stat_less: Array[RocoEdgeOfficialTextureButton] = []
	var stat_more: Array[RocoEdgeOfficialTextureButton] = []
	var start: RocoEdgeOfficialTextureButton
	var stop: RocoEdgeOfficialTextureButton
	var replace_confirmation: RocoEdgeOfficialCommonAlert
	var status: Label
	var log: RichTextLabel
	var status_timer: Timer
	var prepare_timer: Timer


var _view: View
# The host and the pet are the duck-typed seam the checks drive with stand-ins.
# dynamic: both boundaries are deliberately Variant; see the audit note above.
var _host: Variant = null
var _pet: Variant = null
var _spirit_id := 0
var _caught_time := 0
var _pet_name := ""
var _target := RULES.DEFAULT_TARGET
var _mode := RULES.DEFAULT_MODE
var _purchase := false
var _forget := false
var _partial := false
var _stat_goal := RULES.StatGoal.new()
var _stat_dirty := false
var _recommended_goal: RULES.StatGoal = null
var _preparation: Variant = null
var _catalog: Variant = null
var _bag: Variant = null
var _intimacy: Variant = null
var _running := false
var _attach_running := false
var _stop_requested := false
var _closed_while_running := false
var _pending_replace := false
var _confirming_replace := false
## Set only after the user confirms replacing an already-achieved target. It turns
## the ordinary "already achieved" short-circuit into an explicit forget-and-redo.
var _replace_achieved := false
var _should_forget := false
var _start_after_prepare := false
var _start_note := ""
var _log_lines: Array[String] = []
var _last_event_key := ""
var _request_ids: Dictionary[int, int] = {}
var _active_run_id := 0
var _finished_run_id := 0
var _stale_run_barrier := false
var _rendering := false
var _failed_reads: Array[int] = []


func _ready() -> void:
	_view = _bind_view()
	_view.close.pressed.connect(close)
	_view.cancel.pressed.connect(close)
	_view.retry.pressed.connect(_retry_reads)
	_view.prepare_timer.timeout.connect(_on_prepare_timeout)
	for choice in _view.targets:
		choice.button.pressed.connect(_on_target_pressed.bind(choice.value))
	for choice in _view.modes:
		choice.button.pressed.connect(_on_mode_pressed.bind(choice.value))
	_view.purchase.toggled.connect(_on_purchase_toggled)
	_view.forget.toggled.connect(_on_forget_toggled)
	_view.partial.toggled.connect(_on_partial_toggled)
	for index in range(_view.stat_inputs.size()):
		_view.stat_inputs[index].text_changed.connect(_on_stat_changed.bind(index))
		_view.stat_less[index].pressed.connect(_step_stat.bind(index, -10))
		_view.stat_more[index].pressed.connect(_step_stat.bind(index, 10))
	_view.adopt.toggled.connect(_on_recommended_toggled)
	_view.start.pressed.connect(start)
	_view.stop.pressed.connect(stop)
	_view.replace_confirmation.confirmed.connect(_on_confirm_replace)
	_view.replace_confirmation.cancelled.connect(_on_cancel_replace)
	_render()


## Hands the host to the asset slots. The command surface is checked separately
## by `open`; a null host only takes the window down.
func bind(runtime_host: Variant) -> void:
	if _host == runtime_host:
		return
	_silently_reset()
	_host = runtime_host
	if _view == null:
		return
	_view.pet_icon.bind(runtime_host)
	if runtime_host == null:
		_view.pet_icon.show_local(null)


func has_active_run() -> bool:
	return _running or _attach_running


func open(pet: Variant, pet_name: String) -> void:
	if pet == null or _host == null or _view == null or visible:
		return
	_reset_view()
	_pet = pet
	_spirit_id = int(pet.id())
	_caught_time = int(pet.caught_time())
	_pet_name = pet_name
	_intimacy = RULES.intimacy_state(int(pet.intimacy_kind()), int(pet.intimacy_value()))
	visible = true
	_load_pet_icon()
	_render()
	_set_status("正在读取乐园数据…")
	_request_catalog()
	_request_material_bag()
	_request_status()


## A running cultivation outlives a click on the frame: the first close asks the
## server to stop, and the window stays up until the run's own result arrives.
func close() -> void:
	if not visible and not has_active_run():
		return
	if has_active_run():
		_closed_while_running = true
		stop()
		return
	_reset_view()


func stop() -> void:
	if not has_active_run() or _stop_requested:
		return
	if _host == null:
		_set_status("无法提交停止请求。")
		return
	var ticket: Variant = _host.pet_paradise_cancel_cultivation()
	var id := _ticket_id(ticket)
	if id == 0:
		_set_status("无法提交停止请求，请稍后重试。")
		return
	_request_ids[RocoEdgeRequestOperation.PARADISE_CANCEL] = id
	_stop_requested = true
	_set_status("正在停止…")
	_render()


## Only an idle, hidden window may follow the roster's selection. The frozen
## target of a visible or running window is never redirected.
func sync_pet(pet: Variant) -> void:
	if visible or has_active_run():
		return
	_pet = pet
	_spirit_id = 0
	_caught_time = 0
	_pet_name = ""


func start() -> void:
	if _host == null or _pet == null or _view == null or not visible:
		return
	if has_active_run() or _start_after_prepare or _confirming_replace:
		return
	if not RULES.is_target(_target) or not RULES.is_mode(_mode):
		_set_status("请选择有效的目标关系与培养方式。")
		return
	var decision := RULES.relationship_decision(
		_intimacy, _target, _forget, _partial, _is_target_achieved())
	var partial_rejection: RocoEdgeParadisePartialRejection = decision.partial_rejection()
	if partial_rejection != null:
		_set_status(str(partial_rejection.message()))
		return
	# An achieved target is not a refusal: the page asks before forgetting it. The
	# replacement preparation supplies the recommended goal, so the fields may still
	# be at their empty defaults when the user decides to continue; if the user
	# edited them manually, validate and capture that goal before confirming.
	if _is_target_achieved():
		if _stat_dirty:
			var achieved_values := _stat_values()
			var achieved_validation := RULES.stat_goal_validation(_stat_goal)
			if not achieved_validation.is_valid():
				_show_stat_goal_notice(achieved_validation)
				return
			var achieved_goal := RULES.StatGoal.from_values(achieved_values)
			if achieved_goal == null:
				_set_status(str(achieved_validation.message()))
				return
			_stat_goal = achieved_goal
		_show_achieved_confirmation()
		return
	var validation := RULES.stat_goal_validation(_stat_goal)
	if not validation.is_valid():
		_show_stat_goal_notice(validation)
		return
	# Keep `_stat_dirty` as the fields left it: a goal the user typed must survive the
	# preparation that Start requests, while an untouched page may still take the
	# recommendation the server sends back with it.
	var values := _stat_values()
	var goal := RULES.StatGoal.from_values(values)
	if goal == null:
		_set_status(str(validation.message()))
		return
	_stat_goal = goal
	_should_forget = decision.should_forget()
	if _should_forget:
		_show_replacement_confirmation()
		return
	_start_note = str(decision.skip_forget_notice())
	_begin_start()


func take_catalog(id: int, catalog: Variant) -> bool:
	if not _claim(RocoEdgeRequestOperation.PARADISE_CATALOG, id):
		return false
	if catalog == null:
		return true
	_catalog = catalog
	_render()
	# A catalog that lands while a Start is already waiting on its own plan must not
	# replace that request: the Start prepare is the one carrying `_start_after_prepare`.
	if (
		not has_active_run() and not _start_after_prepare
		and int(_request_ids.get(RocoEdgeRequestOperation.PARADISE_PREPARE, 0)) == 0
	):
		_request_prepare()
	return true


func take_material_bag(id: int, bag: Variant) -> bool:
	if not _claim(RocoEdgeRequestOperation.PARADISE_MATERIAL_BAG, id):
		return false
	if bag == null:
		return true
	_bag = bag
	_render()
	return true


func take_preparation(id: int, preparation: Variant) -> bool:
	if not _claim(RocoEdgeRequestOperation.PARADISE_PREPARE, id):
		return false
	if preparation == null:
		return true
	_preparation = preparation
	var start_after := _start_after_prepare
	_start_after_prepare = false
	var kind := int(preparation.kind())
	var cultivate: Variant = preparation.cultivate()
	if kind == RocoEdgeParadisePreparation.RESOLVE_CURRENT:
		_adopt_recommended_goal(preparation.resolve_current().recommended_goal())
	elif cultivate != null:
		_adopt_recommended_goal(cultivate.recommended_goal())
	_render()
	if not start_after:
		if kind == RocoEdgeParadisePreparation.TARGET_ALREADY_ACHIEVED:
			_set_status("当前已经是目标关系。")
		elif cultivate != null and (not bool(cultivate.reaches_full_intimacy()) or _needs_materials()):
			_set_status("现有材料不足，可补充材料或选择部分培养。")
		elif _target == RocoEdgeParadiseTarget.FRIENDLY:
			_set_status("友好采用普通培养，最终关系以实际结果为准。")
		else:
			_set_status("方案已就绪，修改选项会自动更新。")
		return true
	if kind == RocoEdgeParadisePreparation.TARGET_ALREADY_ACHIEVED:
		if start_after and not _partial and not _replace_achieved:
			# A preparation that had not landed before Start still gets the one
			# confirmation instead of being refused outright.
			_pending_replace = false
			_should_forget = false
			_show_achieved_confirmation()
			return true
		_replace_achieved = false
		_pending_replace = false
		_should_forget = false
		_set_status("当前宠物已经是目标亲密关系。")
		_render()
		return true
	_submit_run()
	return true


func _adopt_recommended_goal(goal: Variant) -> void:
	_recommended_goal = RULES.StatGoal.new(
		int(goal.hp),
		int(goal.physical_attack),
		int(goal.magic_attack),
		int(goal.physical_defense),
		int(goal.magic_defense),
	)
	if not _stat_dirty:
		_stat_goal = _recommended_goal.duplicate()
		_write_stat_fields()


func take_run_result(id: int, result: Variant) -> bool:
	if not _claim(RocoEdgeRequestOperation.PARADISE_RUN, id):
		return false
	if result == null:
		return true
	var run_id := _result_run_id(result)
	if run_id > 0:
		if run_id <= _finished_run_id:
			return true
		if _active_run_id != 0 and run_id < _active_run_id:
			return true
		_finished_run_id = maxi(_finished_run_id, run_id)
	_active_run_id = 0
	_running = false
	_attach_running = false
	_stop_requested = false
	_pending_replace = false
	_replace_achieved = false
	_should_forget = false
	_start_note = ""
	_view.status_timer.stop()
	# A poll may still be in flight; its running snapshot belongs to the run this
	# result just ended and must not re-attach the window.
	_request_ids.erase(RocoEdgeRequestOperation.PARADISE_STATUS)
	_preparation = null
	_close_replacement_confirmation()
	_apply_run_summary(result)
	bag_refresh_requested.emit()
	activity_changed.emit()
	if int(result.kind()) == RocoEdgeParadiseRunResult.CANCELLED and _closed_while_running:
		_closed_while_running = false
		_reset_view()
		return true
	_closed_while_running = false
	_render()
	if visible:
		_request_material_bag()
		_schedule_prepare()
	return true


## One terminal summary for both the run's own result and a re-attached completed
## status: the two paths read the same typed projection, so their wording and the
## relationship they report cannot diverge.
func _apply_run_summary(result: Variant) -> void:
	var rounds := int(result.completed_rounds())
	match int(result.kind()):
		RocoEdgeParadiseRunResult.TARGET_ACHIEVED:
			var achieved: Variant = result.target_achieved()
			var relationship := _apply_relationship(achieved.relationship())
			_finish_line("培养完成：%d 轮后达成%s。" % [rounds, relationship])
		RocoEdgeParadiseRunResult.ROUND_COMPLETED:
			var completed: Variant = result.round_completed()
			if int(completed.outcome_kind()) == RocoEdgeParadiseRoundCompletedResult.RELATIONSHIP_RESOLVED:
				var relationship := _apply_relationship(completed.relationship())
				_finish_line("第 %d 轮结束：当前关系为%s。" % [rounds, relationship])
			else:
				_finish_line("第 %d 轮完成，尚未达成目标关系。" % rounds)
		RocoEdgeParadiseRunResult.CANCELLED:
			_finish_line("培养已取消（完成 %d 轮）。" % rounds)
		_:
			push_error("Unknown Paradise run kind: %d" % int(result.kind()))
			_finish_line("培养结束（完成 %d 轮）。" % rounds)


func _relationship_text(relationship: Variant) -> String:
	return RULES.relationship_text(int(relationship.kind()), int(relationship.code()))


## A resolved relationship ends at 100 closeness; an Unknown code names no known
## relationship, so the header keeps the value it already had.
func _apply_relationship(relationship: Variant) -> String:
	var resolved := RULES.relationship_intimacy(int(relationship.kind()))
	if resolved.relationship != null:
		_intimacy = resolved
	return _relationship_text(relationship)


func take_status(id: int, status: Variant) -> bool:
	if id == 0:
		if _view == null or (not visible and not has_active_run()):
			return false
		_failed_reads.erase(RocoEdgeRequestOperation.PARADISE_STATUS)
	elif not _claim(RocoEdgeRequestOperation.PARADISE_STATUS, id):
		return false
	if status == null or _view == null:
		return true
	var phase := int(status.phase())
	if phase == RocoEdgeParadiseStatus.RUNNING:
		var running: Variant = status.running()
		if running == null:
			return true
		var run_id := _status_run_id(status)
		if run_id > 0:
			if run_id <= _finished_run_id:
				return true
			if _active_run_id != 0 and run_id < _active_run_id:
				return true
		if id == 0 and _stale_run_barrier:
			return true
		if id > 0:
			_stale_run_barrier = false
		if run_id > 0:
			if _active_run_id != 0 and run_id != _active_run_id:
				_last_event_key = ""
				_log_lines.clear()
				_view.log.text = LOG_HINT
			_active_run_id = run_id
		# A run started by an earlier window has no ticket here; the first running
		# status is what attaches this window to it. Live updates arrive as Rust
		# pushes (`id == 0`), so the local poll timer stays stopped.
		if not _running:
			_attach_running = true
		var running_event: Variant = running.latest_event()
		if running_event != null:
			_process_event(running_event)
		else:
			_set_status("培养进行中…")
		_render()
		return true
	if phase == RocoEdgeParadiseStatus.INACTIVE:
		var inactive: Variant = status.inactive()
		if inactive == null:
			return true
		var inactive_reason := int(inactive.reason())
		if inactive_reason == RocoEdgeParadiseInactiveStatus.NEVER_STARTED:
			return true
		var inactive_event: Variant = null
		if inactive_reason == RocoEdgeParadiseInactiveStatus.COMPLETED:
			var completed: Variant = inactive.completed()
			if completed == null:
				return true
			inactive_event = completed.latest_event()
		elif inactive_reason == RocoEdgeParadiseInactiveStatus.CANCELLED:
			var cancelled: Variant = inactive.cancelled()
			if cancelled == null:
				return true
			inactive_event = cancelled.latest_event()
		else:
			return true
		var run_id := _status_run_id(status)
		if run_id > 0:
			if run_id <= _finished_run_id:
				return true
			if _active_run_id != 0 and run_id < _active_run_id:
				return true
		if not has_active_run():
			if run_id > 0:
				_finished_run_id = maxi(_finished_run_id, run_id)
			return true
		if _attach_running:
			if run_id > 0 and _active_run_id != 0 and run_id != _active_run_id:
				return true
			if run_id > 0:
				_finished_run_id = maxi(_finished_run_id, run_id)
			_active_run_id = 0
			if inactive_event != null:
				_process_event(inactive_event)
			_finish_attached(status)
		elif inactive_event != null:
			_process_event(inactive_event)
		return true
	if phase == RocoEdgeParadiseStatus.FAILED:
		var failed: Variant = status.failed()
		if failed == null:
			return true
		var failed_run_id := _status_run_id(status)
		if failed_run_id > 0:
			if failed_run_id <= _finished_run_id:
				return true
			if _active_run_id != 0 and failed_run_id < _active_run_id:
				return true
		if not has_active_run():
			if failed_run_id > 0:
				_finished_run_id = maxi(_finished_run_id, failed_run_id)
			return true
		if _attach_running and failed_run_id > 0 and _active_run_id != 0 and failed_run_id != _active_run_id:
			return true
		if failed_run_id > 0:
			_finished_run_id = maxi(_finished_run_id, failed_run_id)
		_active_run_id = 0
		var failed_event: Variant = failed.latest_event()
		if failed_event != null:
			_process_event(failed_event)
		_set_status("培养失败：%s" % _status_error(failed))
		_apply_status_failure()
		return true
	return true


func take_cancel(id: int, cancelled: bool) -> bool:
	if not _claim(RocoEdgeRequestOperation.PARADISE_CANCEL, id):
		return false
	# The run's own result may have landed while the stop request was in flight;
	# that result is authoritative and its summary must stay on screen.
	if not has_active_run():
		return true
	if cancelled:
		_set_status("正在停止…")
		_append_log("已请求停止，等待当前回合结束。")
	else:
		_stop_requested = false
		_closed_while_running = false
		_set_status("停止请求未被接受，培养继续。")
	_render()
	return true


## Every Paradise failure raised for this panel is consumed here, including a
## stale id: the bag's generic status line belongs to the pet commands, and a
## late cultivation failure must not overwrite what the user just did elsewhere.
func take_failure(id: int, operation: int, code: String, message: String) -> bool:
	if not RocoEdgeRequestOperation.is_paradise(operation) or _host == null:
		return false
	if int(_request_ids.get(operation, 0)) == id:
		_request_ids.erase(operation)
		_apply_failure(operation, code, message)
	return true


func _apply_failure(operation: int, code: String, message: String) -> void:
	if RocoEdgeRequestOperation.is_paradise_read(operation):
		if not _failed_reads.has(operation):
			_failed_reads.append(operation)
	match operation:
		RocoEdgeRequestOperation.PARADISE_CATALOG:
			_catalog = null
			_set_status("读取培养材料失败：%s" % message)
			_render()
		RocoEdgeRequestOperation.PARADISE_MATERIAL_BAG:
			_set_status("读取材料库存失败：%s" % message)
			_render()
		RocoEdgeRequestOperation.PARADISE_PREPARE:
			var was_starting := _start_after_prepare
			_start_after_prepare = false
			_pending_replace = false
			_replace_achieved = false
			_preparation = null
			if code == "paradise.business.relationship_replacement_required":
				_should_forget = true
				if was_starting:
					_show_replacement_confirmation()
				else:
					_set_status("已有其他亲密关系，点击开始培养后确认替换。")
			else:
				_set_status("预演失败：%s" % message)
			_render()
		RocoEdgeRequestOperation.PARADISE_STATUS:
			_apply_status_failure()
		RocoEdgeRequestOperation.PARADISE_RUN:
			_apply_run_failure(code, message)
		RocoEdgeRequestOperation.PARADISE_CANCEL:
			_stop_requested = false
			_set_status("停止请求失败：%s" % message)
			_render()
		_:
			_set_status(message)


func _apply_status_failure() -> void:
	var was_active := has_active_run()
	var closed := _closed_while_running
	_view.status_timer.stop()
	_running = false
	_attach_running = false
	_active_run_id = 0
	_stop_requested = false
	_closed_while_running = false
	_pending_replace = false
	_replace_achieved = false
	_request_ids.erase(RocoEdgeRequestOperation.PARADISE_RUN)
	if closed:
		_reset_view()
	else:
		_render()
	if was_active:
		activity_changed.emit()


func _apply_run_failure(code: String, message: String) -> void:
	_running = false
	_attach_running = false
	_stop_requested = false
	_active_run_id = 0
	_stale_run_barrier = true
	_should_forget = false
	_replace_achieved = false
	_start_note = ""
	_view.status_timer.stop()
	_request_ids.erase(RocoEdgeRequestOperation.PARADISE_STATUS)
	_close_replacement_confirmation()
	if code == "paradise.business.relationship_replacement_required":
		_pending_replace = false
		_should_forget = true
		_show_replacement_confirmation()
	else:
		_pending_replace = false
		_set_status("培养失败：%s" % message)
		_append_log("培养失败：%s" % message)
	if _closed_while_running:
		_closed_while_running = false
		_reset_view()
	else:
		_render()
	activity_changed.emit()


func _begin_start() -> void:
	_start_after_prepare = true
	_set_status("正在生成培养方案…")
	_request_prepare(true)


func _submit_run() -> void:
	if _host == null or _view == null or has_active_run():
		return
	var goal := RULES.native_stat_goal(_stat_goal)
	var validation := goal.validation()
	if not validation.is_valid():
		_set_status(str(validation.message()))
		_render()
		return
	var run_mode := RULES.run_mode_key(RULES.run_mode(_partial))
	var purchase_missing := RULES.material_supply(_partial, _purchase) == "purchase_missing"
	var replace_achieved := _replace_achieved
	_replace_achieved = false
	var ticket: Variant = _host.pet_paradise_run_cultivation(
		_spirit_id,
		_caught_time,
		goal,
		_target,
		RULES.mode_key(_mode),
		run_mode,
		purchase_missing,
		replace_achieved,
	)
	var id := _ticket_id(ticket)
	if id == 0:
		_pending_replace = false
		_should_forget = false
		_start_note = ""
		_set_status("无法提交培养，请检查连接后重试。")
		_render()
		return
	_request_ids[RocoEdgeRequestOperation.PARADISE_RUN] = id
	_running = true
	_attach_running = false
	_stop_requested = false
	_closed_while_running = false
	_active_run_id = 0
	_stale_run_barrier = false
	_pending_replace = false
	_last_event_key = ""
	_log_lines.clear()
	_view.log.text = ""
	if _start_note != "":
		_append_log(_start_note)
		_start_note = ""
	_set_status("培养进行中…")
	_render()
	activity_changed.emit()


func _finish_attached(status: Variant) -> void:
	_attach_running = false
	_active_run_id = 0
	_view.status_timer.stop()
	_request_ids.erase(RocoEdgeRequestOperation.PARADISE_STATUS)
	_preparation = null
	var closed := _closed_while_running
	_closed_while_running = false
	var inactive: Variant = status.inactive()
	match int(inactive.reason()):
		RocoEdgeParadiseInactiveStatus.COMPLETED:
			_apply_run_summary(inactive.completed().result())
		RocoEdgeParadiseInactiveStatus.CANCELLED:
			_finish_line("培养已取消（完成 %d 轮）。" % int(inactive.cancelled().completed_rounds()))
		_:
			_finish_line("培养已结束。")
	bag_refresh_requested.emit()
	activity_changed.emit()
	if closed:
		# The user closed the window while this run was attached; the terminal status
		# is the acknowledgement that the requested stop has finished.
		_reset_view()
		return
	_render()
	if visible:
		_request_material_bag()
		_schedule_prepare()


func _request_catalog() -> void:
	var ticket: Variant = _host.pet_paradise_query_catalog()
	var id := _ticket_id(ticket)
	if id == 0:
		_read_admission_failed(RocoEdgeRequestOperation.PARADISE_CATALOG, "无法读取培养材料目录，请检查连接后重试。")
		return
	_request_ids[RocoEdgeRequestOperation.PARADISE_CATALOG] = id


func _request_material_bag() -> void:
	if _host == null:
		return
	var ticket: Variant = _host.pet_paradise_query_material_bag()
	var id := _ticket_id(ticket)
	if id == 0:
		_read_admission_failed(RocoEdgeRequestOperation.PARADISE_MATERIAL_BAG, "无法读取材料库存，请检查连接后重试。")
		return
	_request_ids[RocoEdgeRequestOperation.PARADISE_MATERIAL_BAG] = id


func _request_status() -> void:
	if _host == null:
		return
	var ticket: Variant = _host.pet_paradise_cultivation_status()
	var id := _ticket_id(ticket)
	if id == 0:
		_read_admission_failed(RocoEdgeRequestOperation.PARADISE_STATUS, "无法读取培养进度，请检查连接后重试。")
		return
	_request_ids[RocoEdgeRequestOperation.PARADISE_STATUS] = id


func _request_prepare(start_after := false) -> void:
	if _host == null or _view == null or has_active_run():
		return
	_view.prepare_timer.stop()
	var replace_existing := (_forget or _pending_replace) and not _partial
	var ticket: Variant = _host.pet_paradise_prepare_cultivation(
		_spirit_id,
		_caught_time,
		_target,
		RULES.mode_key(_mode),
		replace_existing,
		_purchase and not _partial,
		_replace_achieved,
	)
	var id := _ticket_id(ticket)
	if id == 0:
		_start_after_prepare = false
		_pending_replace = false
		_replace_achieved = false
		_should_forget = false
		_read_admission_failed(RocoEdgeRequestOperation.PARADISE_PREPARE, "无法生成培养方案，请检查连接后重试。")
		return
	_request_ids[RocoEdgeRequestOperation.PARADISE_PREPARE] = id
	_start_after_prepare = start_after
	if start_after:
		_set_status("正在生成培养方案…")
	_render()


func _read_admission_failed(operation: int, message: String) -> void:
	# A rejected request has no terminal callback to restore the retry action.
	# Retain just this failed prerequisite; admitted reads keep their own tickets.
	if not _failed_reads.has(operation):
		_failed_reads.append(operation)
	_set_status(message)
	_render()


func _schedule_prepare() -> void:
	if _view == null or has_active_run():
		return
	# Retire a pending response as soon as the intent changes, including the
	# debounce interval before its successor is submitted.
	_request_ids.erase(RocoEdgeRequestOperation.PARADISE_PREPARE)
	_preparation = null
	_view.prepare_timer.start()


func _on_prepare_timeout() -> void:
	_request_prepare()


func on_session_disconnected() -> void:
	var was_active := has_active_run() or _start_after_prepare or not _request_ids.is_empty()
	_running = false
	_attach_running = false
	_stop_requested = false
	_closed_while_running = false
	_start_after_prepare = false
	_pending_replace = false
	_replace_achieved = false
	_should_forget = false
	_request_ids.clear()
	_active_run_id = 0
	_finished_run_id = 0
	_stale_run_barrier = false
	if _view != null:
		_view.status_timer.stop()
		_view.prepare_timer.stop()
	_close_replacement_confirmation()
	if was_active:
		_set_status("会话已断开，请重新连接后重试。")
		_render()
		activity_changed.emit()


func _on_target_pressed(key: int) -> void:
	if has_active_run() or _start_after_prepare or _confirming_replace or _target == key:
		return
	_target = key
	if not _stat_dirty:
		_stat_goal = RULES.StatGoal.new()
	_recommended_goal = null
	_pending_replace = false
	_should_forget = false
	_start_note = ""
	_close_replacement_confirmation()
	_write_stat_fields()
	_schedule_prepare()
	_render()


func _on_mode_pressed(key: int) -> void:
	if has_active_run() or _start_after_prepare or _confirming_replace or _mode == key:
		return
	_mode = key
	_pending_replace = false
	_close_replacement_confirmation()
	_schedule_prepare()
	_render()


func _on_purchase_toggled(pressed: bool) -> void:
	if _rendering or has_active_run() or _start_after_prepare or _confirming_replace:
		return
	_purchase = pressed and not _partial
	_schedule_prepare()
	_render()


func _on_forget_toggled(pressed: bool) -> void:
	if _rendering or has_active_run() or _start_after_prepare or _confirming_replace:
		return
	_forget = pressed and not _partial
	_schedule_prepare()
	_render()


func _on_partial_toggled(pressed: bool) -> void:
	if _rendering or has_active_run() or _start_after_prepare or _confirming_replace:
		return
	_partial = pressed
	if _partial:
		_purchase = false
		_forget = false
		_pending_replace = false
		_close_replacement_confirmation()
	_schedule_prepare()
	_render()


## The page leaves every row exactly as the player left it. It never moves points
## between rows; Start names an invalid allocation in the authored modal instead.
func _on_stat_changed(_text: String, _index: int) -> void:
	if _rendering:
		return
	_stat_dirty = true
	var values := _stat_values()
	var goal := RULES.StatGoal.from_values(values)
	if goal != null:
		_stat_goal = goal
	_render()


func _adopt_recommended() -> void:
	if has_active_run() or _recommended_goal == null:
		return
	_stat_goal = _recommended_goal.duplicate()
	_stat_dirty = false
	_write_stat_fields()
	_render()


func _on_recommended_toggled(enabled: bool) -> void:
	if _rendering or has_active_run() or _start_after_prepare or _confirming_replace:
		return
	_stat_dirty = not enabled
	if enabled:
		_adopt_recommended()
	_render()


func _step_stat(index: int, amount: int) -> void:
	if not _stat_dirty or has_active_run() or _start_after_prepare:
		return
	var input := _view.stat_inputs[index]
	var value := int(input.text) if input.text.is_valid_int() else 0
	input.text = str(RocoEdgeParadisePolicy.step_stat(value, amount))
	_on_stat_changed(input.text, index)


func _retry_reads() -> void:
	if has_active_run() or _start_after_prepare or _host == null:
		return
	var failed: Array[int] = _failed_reads.duplicate()
	_failed_reads.clear()
	for operation: int in failed:
		match operation:
			RocoEdgeRequestOperation.PARADISE_CATALOG: _request_catalog()
			RocoEdgeRequestOperation.PARADISE_MATERIAL_BAG: _request_material_bag()
			RocoEdgeRequestOperation.PARADISE_PREPARE: _request_prepare()
			RocoEdgeRequestOperation.PARADISE_STATUS: _request_status()
	_render()


## The target relationship is already on the pet. Starting again is still allowed,
## but only after an explicit confirmation that the achieved relationship will be
## forgotten and cultivated from zero.
func _show_achieved_confirmation() -> void:
	if _view == null or not visible or _host == null:
		return
	_confirming_replace = true
	_replace_achieved = true
	_view.replace_confirmation.open_message(
		"继续培养",
		"当前已经是目标亲密关系，是否遗忘并重新培养？",
		true,
	)
	_set_status("已达成目标关系，确认后遗忘并重新培养。")
	_render()
	(_view.replace_confirmation.get_node("Okay") as BaseButton).grab_focus()


func _show_replacement_confirmation() -> void:
	if _view == null or not visible or _host == null:
		return
	_confirming_replace = true
	_view.replace_confirmation.open_message(
		"替换关系",
		"已有其他亲密关系，确认遗忘并替换？",
		true,
	)
	_set_status("已有其他亲密关系，确认替换后才能开始。")
	_render()
	(_view.replace_confirmation.get_node("Okay") as BaseButton).grab_focus()


## The five fields stay exactly as typed. Start opens the same authored modal to
## name the rule instead of silently redistributing points; the player then fixes
## the allocation by hand. This is an acknowledgement, not a confirmation: it sets
## none of the replacement flags, so Okay only closes it.
func _show_stat_goal_notice(validation: RocoEdgeParadiseStatGoalValidation) -> void:
	if _view == null or not visible:
		return
	var message := str(validation.message())
	_view.replace_confirmation.open_message("无法开始培养", message)
	_set_status(message)
	_render()
	(_view.replace_confirmation.get_node("Okay") as BaseButton).grab_focus()


func _close_replacement_confirmation() -> void:
	_confirming_replace = false
	if _view != null:
		_view.replace_confirmation.close()


func _on_confirm_replace() -> void:
	if not _confirming_replace:
		# The goal notice is acknowledgement-only: the alert closed itself and
		# nothing may be prepared or run for an allocation the player has not fixed.
		_render()
		return
	if has_active_run() or not visible or _host == null:
		return
	_close_replacement_confirmation()
	_pending_replace = true
	_begin_start()


func _on_cancel_replace() -> void:
	if not _confirming_replace:
		_render()
		return
	_pending_replace = false
	_should_forget = false
	_replace_achieved = false
	_start_note = ""
	_close_replacement_confirmation()
	_set_status("已取消替换。")
	_render()
	_view.start.grab_focus()

func _status_run_id(status: Variant) -> int:
	if not bool(status.has_run_id()):
		return 0
	return int(status.run_id())


func _result_run_id(result: Variant) -> int:
	if result == null or not result.has_method("run_id"):
		return 0
	return int(result.run_id())


func _process_event(event: Variant) -> void:
	var key := _event_key(event)
	if key == _last_event_key:
		return
	_last_event_key = key
	match int(event.kind()):
		RocoEdgeParadiseProgressEvent.PLAN_ADJUSTED:
			var adjusted: Variant = event.plan_adjusted()
			var round := int(adjusted.cultivation_round())
			var skipped := 0
			var shortened := 0
			var adjustments: Array[Variant] = adjusted.adjustments()
			for adjustment: Variant in adjustments:
				if int(adjustment.planned_count()) == 0:
					skipped += 1
				else:
					shortened += 1
			_append_log("第 %d 轮 · 方案调整：跳过 %d 项，缩短 %d 项" % [round, skipped, shortened])
			_set_status("第 %d 轮 · 方案已调整" % round)
		RocoEdgeParadiseProgressEvent.ACTION_APPLIED:
			var applied: Variant = event.action_applied()
			var round := int(applied.cultivation_round())
			var action: Variant = applied.action()
			var line := "第 %d 轮 · %d/%d · " % [
				round, int(applied.completed_actions()), int(applied.total_actions()),
			]
			match int(action.kind()):
				RocoEdgeParadiseAppliedAction.MATERIAL:
					line += "使用「%s」" % _material_name(int(action.material().item_id()))
				RocoEdgeParadiseAppliedAction.INTERACTION:
					line += "互动「%s」" % RULES.interaction_label(int(action.interaction().interaction()))
				_:
					push_error("Unknown Paradise action kind: %d" % int(action.kind()))
			line += " · 亲密 %d" % int(applied.intimacy())
			line += " · " + _progress_text(applied.progress())
			_append_log(line)
			_set_status("第 %d 轮 · 动作 %d/%d · 亲密 %d" % [
				round, int(applied.completed_actions()), int(applied.total_actions()),
				int(applied.intimacy()),
			])
		RocoEdgeParadiseProgressEvent.RELATIONSHIP_RESOLVED:
			var resolved: Variant = event.relationship_resolved()
			var round := int(resolved.cultivation_round())
			var desired_kind := int(resolved.desired_relationship())
			var relationship: Variant = resolved.relationship()
			var desired := RULES.target_label(desired_kind)
			var actual := _relationship_text(relationship)
			var tail := "（已建立）" if int(relationship.kind()) == desired_kind else ""
			_append_log("第 %d 轮 · 目标%s，当前%s%s" % [round, desired, actual, tail])
			_set_status("第 %d 轮 · 关系解析：%s" % [round, actual])
		RocoEdgeParadiseProgressEvent.RELATIONSHIP_FORGOTTEN:
			var forgotten: Variant = event.relationship_forgotten()
			var round := int(forgotten.cultivation_round())
			_append_log("第 %d 轮 · 已遗忘%s关系" % [
				round, _relationship_text(forgotten.relationship()),
			])
			_set_status("第 %d 轮 · 已遗忘关系" % round)
		_:
			push_error("Unknown Paradise progress event kind: %d" % int(event.kind()))


## The latest event is logged once; each kind's identity comes from its own payload
## instead of from empty string fields on the event.
func _event_key(event: Variant) -> String:
	var kind := int(event.kind())
	match kind:
		RocoEdgeParadiseProgressEvent.PLAN_ADJUSTED:
			return "%d|%d" % [kind, int(event.plan_adjusted().cultivation_round())]
		RocoEdgeParadiseProgressEvent.ACTION_APPLIED:
			var applied: Variant = event.action_applied()
			return "%d|%d|%d" % [
				kind, int(applied.cultivation_round()), int(applied.completed_actions()),
			]
		RocoEdgeParadiseProgressEvent.RELATIONSHIP_RESOLVED:
			var resolved: Variant = event.relationship_resolved()
			var relationship: Variant = resolved.relationship()
			return "%d|%d|%d|%d" % [
				kind, int(resolved.cultivation_round()),
				int(relationship.kind()), int(relationship.code()),
			]
		RocoEdgeParadiseProgressEvent.RELATIONSHIP_FORGOTTEN:
			var forgotten: Variant = event.relationship_forgotten()
			var relationship: Variant = forgotten.relationship()
			return "%d|%d|%d|%d" % [
				kind, int(forgotten.cultivation_round()),
				int(relationship.kind()), int(relationship.code()),
			]
	push_error("Unknown Paradise progress event kind: %d" % kind)
	return "unknown|%d" % kind


func _render() -> void:
	if _view == null:
		return
	_rendering = true
	for choice in _view.targets:
		choice.chosen.visible = choice.value == _target
	for choice in _view.modes:
		choice.chosen.visible = choice.value == _mode
	_view.purchase.set_pressed_no_signal(_purchase)
	_view.forget.set_pressed_no_signal(_forget)
	_view.partial.set_pressed_no_signal(_partial)
	_update_total()
	var busy := has_active_run() or _start_after_prepare or _confirming_replace
	for choice in _view.targets:
		RocoEdgeOfficialTextureButton.set_disabled_state(choice.button, busy)
	for choice in _view.modes:
		RocoEdgeOfficialTextureButton.set_disabled_state(choice.button, busy)
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.close, _confirming_replace)
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.cancel, _confirming_replace)
	_view.partial.disabled = busy
	_view.purchase.disabled = busy or _partial
	_view.forget.disabled = busy or _partial
	for input in _view.stat_inputs:
		input.editable = not busy and _stat_dirty
	_view.adopt.disabled = busy
	_view.adopt.set_pressed_no_signal(not _stat_dirty)
	for index in range(_view.stat_inputs.size()):
		var raw := _view.stat_inputs[index].text.strip_edges()
		var value := int(raw) if raw.is_valid_int() else -1
		RocoEdgeOfficialTextureButton.set_disabled_state(
			_view.stat_less[index], busy or not _stat_dirty or value <= RocoEdgeParadisePolicy.STAT_MIN)
		RocoEdgeOfficialTextureButton.set_disabled_state(
			_view.stat_more[index],
			busy or not _stat_dirty or value <= RocoEdgeParadisePolicy.STAT_MIN
				or value >= RocoEdgeParadisePolicy.STAT_MAX)
	for checkbox: CheckBox in [_view.adopt, _view.purchase, _view.forget, _view.partial]:
		(checkbox.get_node("CheckMark") as TextureRect).visible = checkbox.button_pressed
	_view.retry.visible = not _failed_reads.is_empty() and not _view.replace_confirmation.visible
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.retry, busy)
	_view.start.visible = not has_active_run()
	_view.stop.visible = has_active_run()
	# Start stays clickable with an invalid goal so it can name the rule in the
	# authored modal; the goal is still validated before any preparation request.
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.start, _start_after_prepare or _confirming_replace)
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.stop, _stop_requested)
	_view.pet_name.text = _pet_name
	if _pet != null:
		_view.pet_level.text = "Lv.%d" % int(_pet.level())
		_view.pet_health.value = clampf(float(_pet.hp()) / maxf(1.0, float(_pet.max_hp())), 0.0, 1.0)
		_view.pet_hp.text = "%d / %d" % [int(_pet.hp()), int(_pet.max_hp())]
	_view.pet_meta.text = _meta_text()
	_view.status.visible = not _view.replace_confirmation.visible
	if _closed_while_running:
		_view.status.text = "正在停止…"
	_rendering = false


func _is_target_achieved() -> bool:
	return _preparation != null and int(_preparation.kind()) == RocoEdgeParadisePreparation.TARGET_ALREADY_ACHIEVED


func _update_total() -> void:
	if _view == null:
		return
	var validation := RULES.stat_goal_validation(_stat_goal)
	_view.stat_total.text = "合计 %d / %d" % [
		int(validation.total()), RocoEdgeParadisePolicy.STAT_TOTAL,
	]


func _stat_values() -> PackedInt32Array:
	var values := PackedInt32Array()
	if _view == null:
		return values
	for input in _view.stat_inputs:
		var text := input.text.strip_edges()
		values.append(int(text) if text.is_valid_int() else -1)
	return values


func _write_stat_fields() -> void:
	if _view == null:
		return
	var values := _stat_goal.values()
	_rendering = true
	for index in range(_view.stat_inputs.size()):
		_view.stat_inputs[index].text = (
			str(values[index]) if index < values.size() else "0")
	_rendering = false


func _meta_text() -> String:
	if _intimacy == null:
		return ""
	if _intimacy.relationship != null:
		return "亲密值 %d · %s" % [
			int(_intimacy.closeness),
			RULES.relationship_text(
				int(_intimacy.relationship.kind), int(_intimacy.relationship.code)),
		]
	return "亲密值 %d / 100" % int(_intimacy.closeness)


func _cultivate_preparation() -> Variant:
	if _preparation == null or int(_preparation.kind()) != RocoEdgeParadisePreparation.CULTIVATE:
		return null
	return _preparation.cultivate()


func _needs_materials() -> bool:
	var cultivate: Variant = _cultivate_preparation()
	if _purchase or _partial or cultivate == null:
		return false
	for material: Variant in cultivate.materials():
		if int(material.missing_count()) > 0:
			return true
	return false


func _progress_text(progress: Variant) -> String:
	return "%s %d / %d，%s %d / %d，%s %d / %d" % [
		RULES.section_label("food"), int(progress.food()),
		RocoEdgeParadisePolicy.SECTION_MAX,
		RULES.section_label("health"), int(progress.health()),
		RocoEdgeParadisePolicy.SECTION_MAX,
		RULES.section_label("activity"), int(progress.activity()),
		RocoEdgeParadisePolicy.SECTION_MAX,
	]


func _material_name(item_id: int) -> String:
	if _catalog != null:
		for material: Variant in _catalog.materials():
			if int(material.item_id()) == item_id:
				return str(material.name())
	return "#%d" % item_id


func _load_pet_icon() -> void:
	if _view == null or _pet == null or _host == null:
		return
	var visual := int(_pet.skin_id()) if int(_pet.skin_id()) > 0 else int(_pet.id())
	_view.pet_icon.load_key(RocoEdgeResourceKey.spirit_icon(visual))


func _append_log(line: String) -> void:
	if _view == null:
		return
	_log_lines.append(line)
	while _log_lines.size() > LOG_LIMIT:
		_log_lines.pop_front()
	var first := maxi(0, _log_lines.size() - LOG_VISIBLE_LINES)
	_view.log.text = "\n".join(_log_lines.slice(first))


func _finish_line(line: String) -> void:
	_append_log(line)
	_set_status(line)


func _set_status(text: String) -> void:
	if _view != null:
		_view.status.text = text


func _status_error(failed: Variant) -> String:
	var message := str(failed.error_message())
	if message != "":
		return message
	var code := str(failed.error_code())
	return code if code != "" else "未知错误"


func _claim(operation: int, id: int) -> bool:
	var pending := int(_request_ids.get(operation, 0))
	if pending == 0 or pending != id:
		return false
	_request_ids.erase(operation)
	_failed_reads.erase(operation)
	return true


func _ticket_id(ticket: Variant) -> int:
	return 0 if ticket == null else int(ticket.request_id())


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible:
		return
	var key := event as InputEventKey
	if key != null and key.pressed and key.keycode == KEY_ESCAPE:
		# A visible alert owns Escape: cancel a replacement, or acknowledge the
		# goal notice. Escape must not take the whole window down behind it.
		if _view != null and _view.replace_confirmation.visible:
			if _confirming_replace:
				_on_cancel_replace()
			else:
				_view.replace_confirmation.close()
				_render()
		else:
			close()
		get_viewport().set_input_as_handled()


func _reset_view() -> void:
	if _view != null:
		_view.status_timer.stop()
		_view.prepare_timer.stop()
	_request_ids.clear()
	_failed_reads.clear()
	_running = false
	_attach_running = false
	_active_run_id = 0
	_stop_requested = false
	_closed_while_running = false
	_pending_replace = false
	_confirming_replace = false
	_replace_achieved = false
	_should_forget = false
	_start_after_prepare = false
	_start_note = ""
	_pet = null
	_spirit_id = 0
	_caught_time = 0
	_pet_name = ""
	_target = RULES.DEFAULT_TARGET
	_mode = RULES.DEFAULT_MODE
	_purchase = false
	_forget = false
	_partial = false
	_stat_goal = RULES.StatGoal.new()
	_stat_dirty = false
	_recommended_goal = null
	_preparation = null
	_catalog = null
	_bag = null
	_intimacy = null
	_log_lines.clear()
	_last_event_key = ""
	_write_stat_fields()
	if _view != null:
		_view.log.text = LOG_HINT
		_view.status.text = ""
		_close_replacement_confirmation()
		_view.pet_name.text = ""
		_view.pet_meta.text = ""
		_view.pet_icon.show_local(null)
	visible = false


func _silently_reset() -> void:
	_reset_view()
	_active_run_id = 0
	_finished_run_id = 0
	_stale_run_barrier = false
	if _view != null:
		_view.pet_icon.bind(null)


func _bind_view() -> View:
	var view := View.new()
	view.pet_icon = $PetIcon as RocoEdgeOfficialRemoteImage
	view.pet_name = $PetName as Label
	view.pet_meta = $PetMeta as Label
	view.pet_level = $PetLevel as Label
	view.pet_hp = $PetHp as Label
	view.pet_health = $PetHealth as TextureProgressBar
	view.close = $Close as RocoEdgeOfficialTextureButton
	for key: int in RULES.TARGETS:
		var button_name := _target_node(key)
		view.targets.append(Choice.new(key, get_node(button_name) as RocoEdgeOfficialTextureButton,
			get_node(button_name + "/ButtonContent/Chosen") as Control))
	for key: int in RULES.MODES:
		var button_name := _mode_node(key)
		view.modes.append(Choice.new(key, get_node(button_name) as RocoEdgeOfficialTextureButton,
			get_node(button_name + "/ButtonContent/Chosen") as Control))
	view.purchase = $PurchaseMissing as CheckBox
	view.forget = $ForgetExisting as CheckBox
	view.partial = $PartialCultivation as CheckBox
	view.stat_total = $StatTotal as Label
	view.adopt = $Adopt as CheckBox
	view.cancel = $Cancel as RocoEdgeOfficialTextureButton
	view.retry = $Retry as RocoEdgeOfficialTextureButton
	for index in range(RULES.STAT_KEYS.size()):
		view.stat_inputs.append(get_node("StatInput%d" % index) as LineEdit)
		view.stat_less.append(get_node("StatLess%d" % index) as RocoEdgeOfficialTextureButton)
		view.stat_more.append(get_node("StatMore%d" % index) as RocoEdgeOfficialTextureButton)
	view.start = $Start as RocoEdgeOfficialTextureButton
	view.stop = $Stop as RocoEdgeOfficialTextureButton
	view.replace_confirmation = $ReplacementConfirmation as RocoEdgeOfficialCommonAlert
	view.status = $Status as Label
	view.log = $Log as RichTextLabel
	view.status_timer = $StatusTimer as Timer
	view.prepare_timer = $PrepareTimer as Timer
	return view


static func _target_node(key: int) -> String:
	match key:
		RocoEdgeParadiseTarget.CLOSE: return "TargetClose"
		RocoEdgeParadiseTarget.NEVER_LEAVE: return "TargetNeverLeave"
		RocoEdgeParadiseTarget.INSEPARABLE: return "TargetInseparable"
		RocoEdgeParadiseTarget.SOULMATE: return "TargetSoulmate"
		RocoEdgeParadiseTarget.FRIENDLY: return "TargetFriendly"
	push_error("Unknown Paradise target: %d" % key)
	return ""


static func _mode_node(key: int) -> String:
	match key:
		RocoEdgeParadiseMode.STOCK_FIRST:
			return "ModeStock"
		RocoEdgeParadiseMode.CROP_FIRST:
			return "ModeCrop"
		RocoEdgeParadiseMode.RECOMMENDED:
			return "ModeRecommended"
	push_error("Unknown Paradise mode: %d" % key)
	return ""


func _exit_tree() -> void:
	bind(null)
