extends Control
class_name RocoEdgeBagTalentRefreshAssistantPanel

## The bag's 培养 window: the RocoAI talent-refresh page over one selected pet.
##
## The shared Rust backend owns the batch loop, live inventory/position guards,
## stop-rule evaluation, cooperative cancellation and live progress pushes; this
## panel owns only the widgets, integer form parsing, explicit confirmation when
## the pet already satisfies the stop rule at Start, and the rolling log view.
## Presets, defaults, limits and validation errors come from the shared rules.

signal activity_changed
signal inventory_refresh_requested

const LOG_LIMIT := 200

const RULES = preload("res://Scripts/Bag/talent_refresh_rules.gd")


class ItemCard:
	var button: RocoEdgeOfficialTextureButton
	var icon: TextureRect
	var count: Label
	var chosen: Panel


class StatRow:
	var index: int
	var name: Label
	var current: Label
	var minimum: LineEdit
	var tilde: Label
	var maximum: LineEdit
	var direction: RocoEdgeOfficialTextureButton
	var weight: RocoEdgeOfficialTextureButton


class View:
	var pet_icon: RocoEdgeOfficialRemoteImage
	var pet_name: Label
	var pet_meta: Label
	var pet_health: TextureProgressBar
	var pet_hp: Label
	var close: RocoEdgeOfficialTextureButton
	var items: Dictionary[int, ItemCard] = {}
	var algorithm_range: RocoEdgeOfficialTextureButton
	var algorithm_expected: RocoEdgeOfficialTextureButton
	var range_chosen: Panel
	var expected_chosen: Panel
	var attempts: LineEdit
	var margin_row: Control
	var margin_label: Label
	var margin_slider: HSlider
	var margin_value: Label
	var range_hint: Label
	var header_min: Label
	var header_tilde: Label
	var header_max: Label
	var header_direction: Label
	var header_weight: Label
	var rows: Array[StatRow] = []
	var target_hint: Label
	var log: RichTextLabel
	var status: Label
	var cancel: RocoEdgeOfficialTextureButton
	var start: RocoEdgeOfficialTextureButton
	var stop: RocoEdgeOfficialTextureButton
	var satisfied_confirmation: RocoEdgeOfficialCommonAlert
	var retry: Timer


var _view: View
# dynamic: the host boundary is Variant so headless checks can bind a fake host.
var _host: Variant = null
var _pet: RocoEdgeSpirit = null
var _spirit_id := 0
var _caught_time := 0
var _item_key := RocoEdgeTalentRefreshItem.GUOER
var _algorithm := RULES.Algorithm.RANGE
var _max_attempts: int = RULES.default_max_attempts()
var _attempts_edited := false
var _margin: int = RULES.default_stop_margin()
var _ranges: Array[RocoEdgeBagTalentRefreshRules.TalentRange] = []
var _preferences: Array[RocoEdgeBagTalentRefreshRules.TalentPreference] = []
var _effective_margin := 0
var _counts: Dictionary[int, int] = {}
var _stock := 0
var _attempts := 0
var _logged_attempt := 0
var _running := false
var _attach_running := false
var _stop_requested := false
var _closed_while_running := false
var _confirming_satisfied := false
var _run_request_id := 0
var _cancel_request_id := 0
var _status_request_id := 0
var _active_run_id := 0
var _finished_run_id := 0
const MAX_STATUS_RETRIES := 3
const STATUS_RETRY_DELAY_SEC := 1.0

var _stale_run_barrier := false
var _status_retry_count := 0
var _last_values := PackedInt32Array()
var _log_lines: Array[String] = []
var _rendering := false


func _ready() -> void:
	_view = _bind_view()
	_view.attempts.max_length = str(RULES.max_attempts_limit()).length()
	_view.margin_slider.max_value = float(RULES.stop_margin_cap())
	_counts[RocoEdgeTalentRefreshItem.GUOER] = 0
	_counts[RocoEdgeTalentRefreshItem.HAPPY] = 0
	_view.close.pressed.connect(close)
	for key in _view.items:
		var card: ItemCard = _view.items[key]
		card.button.pressed.connect(_on_item_pressed.bind(key))
	_view.algorithm_range.pressed.connect(_on_algorithm_pressed.bind(RULES.Algorithm.RANGE))
	_view.algorithm_expected.pressed.connect(_on_algorithm_pressed.bind(RULES.Algorithm.EXPECTED_VALUE))
	_view.attempts.text_changed.connect(_on_attempts_changed)
	_view.margin_slider.value_changed.connect(_on_margin_changed)
	_view.cancel.pressed.connect(close)
	_view.start.pressed.connect(start)
	_view.stop.pressed.connect(stop)
	_view.satisfied_confirmation.confirmed.connect(_on_confirm_satisfied)
	_view.satisfied_confirmation.cancelled.connect(_on_cancel_satisfied)
	_view.retry.timeout.connect(_on_status_retry_timeout)
	for row in _view.rows:
		row.minimum.text_changed.connect(_on_range_changed.bind(row.index, true))
		row.maximum.text_changed.connect(_on_range_changed.bind(row.index, false))
		row.direction.pressed.connect(_on_direction_pressed.bind(row.index))
		row.weight.pressed.connect(_on_weight_pressed.bind(row.index))
	_render()


## Hands the host to the asset slots; the bag forwards the typed batch signals
## and failures here.
func bind(runtime_host: Variant) -> void:
	if _host == runtime_host:
		return
	_cancel_all()
	_host = runtime_host
	if _view == null:
		return
	_view.pet_icon.bind(runtime_host)
	if runtime_host == null:
		_view.pet_icon.show_local(null)


func has_active_batch() -> bool:
	return _running or _attach_running


func on_session_disconnected() -> void:
	if has_active_batch():
		_finish_error("会话已断开", _attempts > 0)
	else:
		_run_request_id = 0
		_cancel_request_id = 0
		_status_request_id = 0
		_render()
	_active_run_id = 0
	_finished_run_id = 0
	_stale_run_barrier = false


func open(pet: RocoEdgeSpirit, pet_name: String, items: Array[RocoEdgePetItem]) -> void:
	if pet == null or _host == null or _view == null:
		return
	_reset_view()
	_pet = pet
	_spirit_id = pet.id()
	_caught_time = pet.caught_time()
	_item_key = RocoEdgeTalentRefreshItem.GUOER
	_algorithm = RULES.Algorithm.RANGE
	_max_attempts = RULES.default_max_attempts()
	_attempts_edited = false
	_margin = RULES.default_stop_margin()
	_last_values = RULES.current_talents(pet)
	_preferences = RULES.default_preferences()
	_ranges = RULES.ranges_for(RULES.item_preset(_item_key), _last_values)
	_effective_margin = 0
	_attempts = 0
	_logged_attempt = 0
	_read_counts(items)
	_stock = int(_counts.get(_item_key, 0))
	_apply_stock_attempt_default()
	if _stock <= 0:
		inventory_refresh_requested.emit()
	_rendering = true
	_view.margin_slider.set_value_no_signal(_margin)
	_view.margin_value.text = str(_margin)
	_view.margin_label.text = "期望余量 · 越高越保守"
	_view.log.text = "[color=#386aa6]暂无刷新记录[/color]"
	_rendering = false
	_view.pet_name.text = pet_name
	_render_pet_identity()
	_view.status.text = "选择道具、设置目标，然后开始刷新。"
	_log_lines.clear()
	_write_range_fields()
	visible = true
	_status_retry_count = 0
	_view.retry.stop()
	_load_pet_icon()
	_render()
	_request_batch_status()


func close() -> void:
	if not visible and not has_active_batch():
		return
	if has_active_batch():
		_closed_while_running = true
		visible = false
		stop()
		return
	_reset_view()


func sync_pet(pet: RocoEdgeSpirit) -> void:
	if not visible and not has_active_batch():
		return
	var matches := (
		pet != null and pet.id() == _spirit_id and pet.caught_time() == _caught_time)
	if not matches:
		if has_active_batch():
			if not _stop_requested:
				stop()
				_show_status("目标宠物已切换，等待当前请求结束。")
				_render()
			return
		close()
		return
	_pet = pet
	_render_pet_identity()
	_load_pet_icon()


func sync_items(items: Array[RocoEdgePetItem]) -> void:
	if _view == null:
		return
	_read_counts(items)
	if has_active_batch():
		_stock = mini(_stock, int(_counts.get(_item_key, 0)))
		_counts[_item_key] = _stock
	else:
		_stock = int(_counts.get(_item_key, 0))
		_apply_stock_attempt_default()
	if visible:
		_render()


func take_batch_status(id: int, status: Variant) -> bool:
	if id == 0:
		if _view == null or (not visible and not has_active_batch()):
			return false
	else:
		if _status_request_id == 0 or _status_request_id != id:
			return false
		_status_request_id = 0
		_status_retry_count = 0
		if _view != null:
			_view.retry.stop()
	if status == null or _view == null:
		return true
	var phase := int(status.phase())
	if phase == RocoEdgeTalentRefreshBatchStatus.RUNNING:
		if not _status_target_matches(status):
			return true
		var run_id := _status_run_id(status)
		if run_id <= 0 or run_id <= _finished_run_id:
			return true
		if _active_run_id != 0 and run_id < _active_run_id:
			return true
		if id == 0 and _stale_run_barrier:
			return true
		var status_key := _item_key_for_id(int(status.item_id()))
		if status_key < 0:
			return true
		if _running and status_key != _item_key:
			return true
		if id > 0:
			_stale_run_barrier = false
		if _active_run_id != 0 and run_id != _active_run_id:
			_active_run_id = run_id
			_attempts = 0
			_logged_attempt = 0
			_log_lines.clear()
			_view.log.text = ""
		else:
			_active_run_id = run_id
		var was_active := has_active_batch()
		if not _running:
			_attach_running = true
			if _item_key != status_key:
				_item_key = status_key
				var preset := RULES.item_preset(_item_key)
				_ranges = RULES.ranges_for(preset, _current_values())
				_write_range_fields()
				_apply_stock_attempt_default()
		_stock = int(status.remaining_stock())
		_counts[status_key] = _stock
		if bool(status.has_effective_margin()):
			_effective_margin = int(status.effective_margin())
		var latest: Variant = status.latest_attempt()
		if latest != null:
			var attempt_num := int(latest.attempt())
			if attempt_num > _logged_attempt:
				_logged_attempt = attempt_num
				_attempts = attempt_num
				var prev: PackedInt32Array = latest.previous_talents()
				var next_values: PackedInt32Array = latest.new_talents()
				if next_values.size() == 6:
					_last_values = next_values
					for index in range(_ranges.size()):
						_ranges[index].current = next_values[index]
					_append_log("[color=#386aa6]#%d[/color] %s"
						% [attempt_num, _values_bbcode(next_values, prev)])
		if bool(status.cancelling()):
			_stop_requested = true
			_show_status("正在停止…")
		elif _attempts > 0:
			_show_status("已刷新 %d 次，继续…" % _attempts)
		else:
			_show_status("正在刷新第 1 次…")
		_render()
		if not was_active:
			activity_changed.emit()
		return true
	if phase == RocoEdgeTalentRefreshBatchStatus.INACTIVE:
		var last_result: Variant = status.last_result()
		if last_result == null:
			return true
		var result_run_id := _result_run_id(last_result)
		if result_run_id > 0 and result_run_id <= _finished_run_id:
			return true
		if _active_run_id != 0 and result_run_id > 0 and result_run_id < _active_run_id:
			return true
		if not has_active_batch():
			if result_run_id > 0:
				_finished_run_id = maxi(_finished_run_id, result_run_id)
			return true
		if _attach_running:
			if _active_run_id != 0 and result_run_id != _active_run_id:
				return true
			_apply_terminal_result(last_result)
		return true
	if phase == RocoEdgeTalentRefreshBatchStatus.FAILED:
		if not _status_target_matches(status):
			return true
		var failed_run_id := _status_run_id(status)
		if failed_run_id <= 0 or failed_run_id <= _finished_run_id:
			return true
		if _active_run_id != 0 and failed_run_id < _active_run_id:
			return true
		if not has_active_batch():
			_finished_run_id = maxi(_finished_run_id, failed_run_id)
			return true
		if _attach_running:
			if _active_run_id != 0 and failed_run_id != _active_run_id:
				return true
			_finished_run_id = maxi(_finished_run_id, failed_run_id)
			var msg := str(status.error_message())
			var code := str(status.error_code())
			_finish_error(
				"刷新失败：%s" % (msg if not msg.is_empty() else code),
				int(status.completed_attempts()) > 0,
			)
		return true
	return true

func take_batch_result(id: int, result: Variant) -> bool:
	if _run_request_id == 0 or _run_request_id != id:
		return false
	_run_request_id = 0
	if result == null:
		_stale_run_barrier = true
		_finish_error("刷新结果缺失", _attempts > 0)
		return true
	var run_id := _result_run_id(result)
	if run_id > 0 and run_id <= _finished_run_id:
		return true
	if _active_run_id != 0 and run_id > 0 and run_id < _active_run_id:
		return true
	_apply_terminal_result(result)
	return true


func take_batch_cancel(id: int, cancelled: bool) -> bool:
	if _cancel_request_id == 0 or _cancel_request_id != id:
		return false
	_cancel_request_id = 0
	if not has_active_batch():
		return true
	if cancelled:
		_show_status("正在停止…")
		_render()
	else:
		_restore_after_stop_refused("停止请求未被接受，批量刷新继续。")
	return true


func take_batch_failure(id: int, operation: int, code: String, message: String) -> bool:
	match operation:
		RocoEdgeRequestOperation.TALENT_REFRESH_BATCH_RUN:
			if _run_request_id == 0 or _run_request_id != id:
				return false
			_run_request_id = 0
			if code == RocoEdgeTalentRefreshBatchStatus.already_satisfied_error_code():
				_running = false
				_attach_running = false
				_stop_requested = false
				_active_run_id = 0
				if _closed_while_running:
					_closed_while_running = false
					visible = true
				var prompt := message if not message.is_empty() else "当前天赋已满足停止条件，是否继续刷新？"
				_show_satisfied_confirmation(prompt)
				activity_changed.emit()
				return true
			_active_run_id = 0
			_stale_run_barrier = true
			_finish_error("刷新失败：%s" % (message if not message.is_empty() else code), _attempts > 0)
			return true
		RocoEdgeRequestOperation.TALENT_REFRESH_BATCH_CANCEL:
			if _cancel_request_id == 0 or _cancel_request_id != id:
				return false
			_cancel_request_id = 0
			if has_active_batch():
				_restore_after_stop_refused(
					"停止请求失败：%s" % (message if not message.is_empty() else code))
			return true
		RocoEdgeRequestOperation.TALENT_REFRESH_BATCH_STATUS:
			if _status_request_id == 0 or _status_request_id != id:
				return false
			_status_request_id = 0
			var detail := message if not message.is_empty() else code
			if visible and not has_active_batch() and _status_retry_count < MAX_STATUS_RETRIES:
				_status_retry_count += 1
				_show_status("查询批量刷新状态失败：%s，正在重试（%d/%d）…" % [
					detail, _status_retry_count, MAX_STATUS_RETRIES
				])
				if _view != null:
					_view.retry.start(STATUS_RETRY_DELAY_SEC)
			elif visible and not has_active_batch():
				_show_status("查询批量刷新状态失败：%s，请关闭后重试。" % detail)
			return true
	return false


func start() -> void:
	if has_active_batch() or _confirming_satisfied or _host == null or _pet == null:
		return
	if not _read_settings():
		return
	var target := _resolve_target()
	if target == null:
		_show_status("目标宠物已不在背包。")
		return
	_pet = target
	_last_values = RULES.current_talents(target)
	if _last_values.size() < 6:
		_show_status("读取不到当前天赋。")
		return
	_ranges = _refreshed_ranges(_last_values)
	var request := _build_batch_request(false)
	if not _validate_request(request):
		return
	if _algorithm == RULES.Algorithm.RANGE:
		var satisfied_result := request.satisfied(_last_values)
		if satisfied_result.has_error():
			_show_status(_error_message(satisfied_result.error()))
			return
		if bool(satisfied_result.value()):
			_show_satisfied_confirmation("当前天赋已满足范围目标，是否继续刷新？")
			return
	_submit_batch(false, request)


func stop() -> void:
	if not has_active_batch() or _stop_requested:
		return
	if _host == null:
		_finish_error("连接已断开", _attempts > 0)
		return
	var ticket: Variant = _host.pet_cancel_talent_refresh_batch()
	var id := _ticket_id(ticket)
	if id == 0:
		_restore_after_stop_refused("无法提交停止请求，请稍后重试。")
		return
	_cancel_request_id = id
	_stop_requested = true
	_show_status("正在停止…")
	_render()


func _build_batch_request(continue_if_satisfied: bool) -> RocoEdgeTalentRefreshBatchRequest:
	var preset := RULES.item_preset(_item_key)
	if preset == null:
		return null
	if _algorithm == RULES.Algorithm.RANGE:
		var mins := PackedInt32Array()
		var maxs := PackedInt32Array()
		for row: RocoEdgeBagTalentRefreshRules.TalentRange in _ranges:
			mins.append(row.minimum)
			maxs.append(row.maximum)
		return RocoEdgeTalentRefreshBatchRequest.for_range(
			_spirit_id,
			_caught_time,
			int(preset.item_id),
			_max_attempts,
			mins,
			maxs,
			continue_if_satisfied,
		)
	var directions := PackedInt32Array()
	var weights := PackedInt32Array()
	for pref: RocoEdgeBagTalentRefreshRules.TalentPreference in _preferences:
		directions.append(pref.direction)
		weights.append(pref.weight)
	return RocoEdgeTalentRefreshBatchRequest.for_expected(
		_spirit_id,
		_caught_time,
		int(preset.item_id),
		_max_attempts,
		directions,
		weights,
		_margin,
		continue_if_satisfied,
	)


func _error_message(error: RocoEdgeTalentRefreshError) -> String:
	if error == null:
		return "天赋刷新参数无效"
	var message := str(error.message())
	return message if not message.is_empty() else str(error.code())


func _validate_request(request: RocoEdgeTalentRefreshBatchRequest) -> bool:
	if request == null:
		_show_status("天赋刷新参数无效")
		return false
	if request.is_valid():
		return true
	var error: RocoEdgeTalentRefreshError = request.error()
	_show_status(_error_message(error))
	return false


func _submit_batch(continue_if_satisfied: bool,
		prepared_request: RocoEdgeTalentRefreshBatchRequest = null) -> void:
	if _host == null or _view == null or has_active_batch():
		return
	var preset := RULES.item_preset(_item_key)
	if preset == null:
		_show_status("未知的天赋刷新道具。")
		return
	var request := (
		prepared_request if prepared_request != null
		else _build_batch_request(continue_if_satisfied))
	if not _validate_request(request):
		_render()
		return
	var effective_margin := 0
	if _algorithm == RULES.Algorithm.EXPECTED_VALUE:
		var margin_result := RULES.effective_margin(_margin, _preferences)
		if margin_result.has_error():
			_show_status(_error_message(margin_result.error()))
			_render()
			return
		effective_margin = int(margin_result.value())
	var ticket: Variant = _host.pet_run_talent_refresh_batch(request)
	var id := _ticket_id(ticket)
	if id == 0:
		_show_status("刷新请求未能提交，请检查连接")
		_render()
		return
	_run_request_id = id
	_running = true
	_attach_running = false
	_stop_requested = false
	_closed_while_running = false
	_active_run_id = 0
	_stale_run_barrier = false
	_attempts = 0
	_logged_attempt = 0
	_effective_margin = effective_margin
	_log_lines.clear()
	_view.log.text = ""
	if _algorithm == RULES.Algorithm.EXPECTED_VALUE:
		_append_log("开始：%s · 期望最优 · 最多 %d 次 · 余量 %d"
			% [str(preset.label), _max_attempts, _effective_margin])
	else:
		_append_log("开始：%s · 范围命中 · 最多 %d 次" % [str(preset.label), _max_attempts])
	_show_status("正在刷新第 1 次…")
	_render()
	activity_changed.emit()


func _request_batch_status() -> void:
	if _host == null or not _host.has_method("pet_talent_refresh_batch_status"):
		return
	var ticket: Variant = _host.pet_talent_refresh_batch_status()
	var id := _ticket_id(ticket)
	if id > 0:
		_status_request_id = id


func _on_status_retry_timeout() -> void:
	if not visible or has_active_batch() or _status_request_id != 0:
		return
	_request_batch_status()


func _apply_terminal_result(result: Variant) -> void:
	var run_id := _result_run_id(result)
	if run_id <= 0 or run_id <= _finished_run_id:
		return
	if _active_run_id != 0 and run_id < _active_run_id:
		return
	_finished_run_id = maxi(_finished_run_id, run_id)
	_active_run_id = 0
	_running = false
	_attach_running = false
	_stop_requested = false
	_run_request_id = 0
	_cancel_request_id = 0
	_status_request_id = 0
	if _view != null:
		_view.retry.stop()
	_attempts = int(result.completed_attempts())
	_stock = int(result.remaining_stock())
	_counts[_item_key] = _stock
	var final_talents: PackedInt32Array = result.final_talents()
	if final_talents.size() == 6:
		_last_values = final_talents
		for index in range(_ranges.size()):
			_ranges[index].current = final_talents[index]
	var reason := _stop_reason_text(int(result.reason()))
	var summary := reason
	if _attempts > 0:
		summary += " · 刷新 %d 次" % _attempts
	summary += " · 剩余 %d" % _stock
	if _last_values.size() == 6:
		summary += " · " + _values_text(_last_values)
	if bool(result.has_final_score()):
		summary += " · 得分 %d" % int(result.final_score())
	_append_log("[color=#386aa6]— %s —[/color]" % summary)
	_show_status("%s · 刷新 %d 次 · 剩余 %d" % [reason, _attempts, _stock])
	var hide := _closed_while_running
	_closed_while_running = false
	_render()
	if hide:
		visible = false
	activity_changed.emit()
	if _attempts > 0:
		inventory_refresh_requested.emit()


func _finish_error(reason: String, should_reconcile: bool) -> void:
	var was_active := has_active_batch()
	_running = false
	_attach_running = false
	_stop_requested = false
	_active_run_id = 0
	_run_request_id = 0
	_cancel_request_id = 0
	_status_request_id = 0
	if _view != null:
		_view.retry.stop()
	if was_active:
		var summary := reason
		if _attempts > 0:
			summary += " · 刷新 %d 次" % _attempts
		summary += " · 剩余 %d" % _stock
		if _last_values.size() == 6:
			summary += " · " + _values_text(_last_values)
		_append_log("[color=#386aa6]— %s —[/color]" % summary)
		_show_status("%s · 刷新 %d 次 · 剩余 %d" % [reason, _attempts, _stock])
	else:
		_show_status(reason)
	var hide := _closed_while_running
	_closed_while_running = false
	_render()
	if hide:
		visible = false
	if was_active:
		activity_changed.emit()
	if should_reconcile:
		inventory_refresh_requested.emit()


static func _stop_reason_text(reason: int) -> String:
	match reason:
		RocoEdgeTalentRefreshBatchResult.RANGE_MATCHED:
			return "已满足范围目标"
		RocoEdgeTalentRefreshBatchResult.EXPECTED_THRESHOLD_REACHED:
			return "已达到期望阈值"
		RocoEdgeTalentRefreshBatchResult.MAX_ATTEMPTS_REACHED:
			return "已达到最大次数"
		RocoEdgeTalentRefreshBatchResult.STOCK_EXHAUSTED:
			return "道具不足"
		RocoEdgeTalentRefreshBatchResult.CANCELLED:
			return "已停止"
		RocoEdgeTalentRefreshBatchResult.TARGET_MOVED:
			return "目标宠物位置已变化，已停止"
		RocoEdgeTalentRefreshBatchResult.TARGET_MISSING:
			return "目标宠物已不在背包"
	return "批量刷新已结束"


func _show_satisfied_confirmation(message: String) -> void:
	if _view == null:
		return
	_confirming_satisfied = true
	_view.satisfied_confirmation.open_message("继续刷新", message, true)
	_show_status("已满足停止条件，确认后继续刷新。")
	_render()
	(_view.satisfied_confirmation.get_node("Okay") as BaseButton).grab_focus()


func _on_confirm_satisfied() -> void:
	if not _confirming_satisfied:
		return
	_confirming_satisfied = false
	_view.satisfied_confirmation.close()
	if _host == null or _pet == null:
		return
	var target := _resolve_target()
	if target == null:
		_show_status("目标宠物已不在背包。")
		_render()
		return
	_pet = target
	_last_values = RULES.current_talents(target)
	if _last_values.size() < 6:
		_show_status("读取不到当前天赋。")
		_render()
		return
	_ranges = _refreshed_ranges(_last_values)
	_submit_batch(true)


func _on_cancel_satisfied() -> void:
	if not _confirming_satisfied:
		return
	_confirming_satisfied = false
	_view.satisfied_confirmation.close()
	_show_status("已取消继续刷新。")
	_render()


func _on_item_pressed(key: int) -> void:
	if has_active_batch() or key == _item_key:
		return
	var preset := RULES.item_preset(key)
	if preset == null:
		push_error("Unknown talent refresh item: %d" % key)
		return
	_item_key = key
	_stock = int(_counts.get(key, 0))
	_attempts_edited = false
	_apply_stock_attempt_default()
	_effective_margin = 0
	_ranges = RULES.ranges_for(preset, _current_values())
	_log_lines.clear()
	_view.log.text = "[color=#386aa6]暂无刷新记录[/color]"
	_write_range_fields()
	_show_status("已选择%s。" % str(preset.label))
	_render()


func _on_algorithm_pressed(value: int) -> void:
	if value != RULES.Algorithm.RANGE and value != RULES.Algorithm.EXPECTED_VALUE:
		push_error("Unknown talent refresh algorithm: %d" % value)
		return
	if has_active_batch() or value == _algorithm:
		return
	_algorithm = value
	_effective_margin = 0
	_log_lines.clear()
	_view.log.text = "[color=#386aa6]暂无刷新记录[/color]"
	_show_status("范围命中：六项都落在区间内即停止。"
		if value == RULES.Algorithm.RANGE else "期望最优：按方向与评分最大化。")
	_render()


func _on_direction_pressed(index: int) -> void:
	if has_active_batch() or index < 0 or index >= _preferences.size():
		return
	_preferences[index].direction = -_preferences[index].direction
	_render()


func _on_weight_pressed(index: int) -> void:
	if has_active_batch() or index < 0 or index >= _preferences.size():
		return
	var result := RULES.next_weight(_preferences[index].weight)
	if result.has_error():
		_show_status(_error_message(result.error()))
		return
	_preferences[index].weight = int(result.value())
	_render()


func _on_attempts_changed(_text: String) -> void:
	if _rendering or has_active_batch():
		return
	_attempts_edited = true
	_update_start_state()


func _apply_stock_attempt_default() -> void:
	if has_active_batch() or _attempts_edited or _view == null:
		return
	var result := RULES.default_attempts_for_stock(_stock)
	if result.has_error():
		_show_status(_error_message(result.error()))
		return
	_max_attempts = int(result.value())
	_view.attempts.text = str(_max_attempts)


func _on_range_changed(_text: String, index: int, is_min: bool) -> void:
	if _rendering or has_active_batch() or index < 0 or index >= _ranges.size():
		return
	var row := _view.rows[index]
	var raw := (row.minimum if is_min else row.maximum).text.strip_edges()
	if raw.is_valid_int():
		if is_min:
			_ranges[index].minimum = int(raw)
		else:
			_ranges[index].maximum = int(raw)
	_update_start_state()


func _on_margin_changed(value: float) -> void:
	if _rendering or has_active_batch():
		return
	_margin = int(value)
	_view.margin_value.text = str(_margin)
	_view.margin_label.text = "期望余量 · 越高越保守"


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible:
		return
	var key := event as InputEventKey
	if key != null and key.pressed and key.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()


func _read_settings() -> bool:
	var raw_attempts := _view.attempts.text.strip_edges()
	if not raw_attempts.is_valid_int():
		_show_status("最大次数需为 1 到 %d 之间的整数。" % RULES.max_attempts_limit())
		return false
	_max_attempts = int(raw_attempts)
	_margin = int(_view.margin_slider.value)
	if _algorithm != RULES.Algorithm.RANGE:
		return true
	for index in range(_view.rows.size()):
		var row := _view.rows[index]
		var low_text := row.minimum.text.strip_edges()
		var high_text := row.maximum.text.strip_edges()
		if not low_text.is_valid_int() or not high_text.is_valid_int():
			_show_status("第 %d 行的区间需要整数。" % (index + 1))
			return false
		_ranges[index].minimum = int(low_text)
		_ranges[index].maximum = int(high_text)
	return true


func _render() -> void:
	if _view == null or _ranges.size() != 6:
		return
	_rendering = true
	for key in _view.items:
		var card: ItemCard = _view.items[key]
		card.count.text = str(_counts.get(key, 0))
		var preset := RULES.item_preset(key)
		if preset != null:
			card.button.tooltip_text = "%s：%s 个" % [str(preset.label), card.count.text]
		card.chosen.visible = key == _item_key
	_view.range_chosen.visible = _algorithm == RULES.Algorithm.RANGE
	_view.expected_chosen.visible = _algorithm == RULES.Algorithm.EXPECTED_VALUE
	_view.margin_slider.set_value_no_signal(_margin)
	_view.margin_value.text = str(_margin)
	_view.margin_label.text = "期望余量 · 越高越保守"
	var range_mode := _algorithm == RULES.Algorithm.RANGE
	_view.margin_row.visible = not range_mode
	_view.range_hint.visible = range_mode
	_view.header_min.visible = range_mode
	_view.header_tilde.visible = range_mode
	_view.header_max.visible = range_mode
	_view.header_direction.visible = not range_mode
	_view.header_weight.visible = not range_mode
	_view.target_hint.text = (
		"范围命中：六项都落在区间内即停止。"
		if range_mode else "期望最优：按方向与评分最大化，余量越高越保守。")
	for row in _view.rows:
		var index := row.index
		row.name.text = RULES.STAT_LABELS_UI[index]
		row.current.text = str(
			_last_values[index] if index < _last_values.size() else _ranges[index].current)
		row.minimum.visible = range_mode
		row.tilde.visible = range_mode
		row.maximum.visible = range_mode
		row.direction.visible = not range_mode
		row.weight.visible = not range_mode
		row.direction.set_caption_text("高" if _preferences[index].direction > 0 else "低")
		row.direction.tooltip_text = "越高越好" if _preferences[index].direction > 0 else "越低越好"
		row.weight.set_caption_text(str(_preferences[index].weight))
		row.weight.tooltip_text = "评分 0 表示不参与目标"
	var active := has_active_batch()
	_view.start.visible = not active
	_view.stop.visible = active
	_rendering = false
	_update_start_state()


func _update_start_state() -> void:
	if _view == null:
		return
	var active := has_active_batch()
	var range_mode := _algorithm == RULES.Algorithm.RANGE
	for key in _view.items:
		var card: ItemCard = _view.items[key]
		RocoEdgeOfficialTextureButton.set_disabled_state(card.button, active)
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.algorithm_range, active)
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.algorithm_expected, active)
	_view.attempts.editable = not active
	_view.margin_slider.editable = not active and not range_mode
	for row in _view.rows:
		row.minimum.editable = not active and range_mode
		row.maximum.editable = not active and range_mode
		RocoEdgeOfficialTextureButton.set_disabled_state(
			row.direction, active or range_mode)
		RocoEdgeOfficialTextureButton.set_disabled_state(row.weight, active or range_mode)
	var disabled := (
		active or _confirming_satisfied or _host == null or _pet == null
		or _stock <= 0 or not _attempts_valid())
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.start, disabled)
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.stop, _stop_requested)


func _attempts_valid() -> bool:
	if _view == null:
		return false
	var raw := _view.attempts.text.strip_edges()
	if not raw.is_valid_int():
		return false
	return RULES.attempts_valid(int(raw))


func _write_range_fields() -> void:
	if _view == null or _ranges.size() != 6:
		return
	_rendering = true
	for index in range(_view.rows.size()):
		_view.rows[index].minimum.text = str(_ranges[index].minimum)
		_view.rows[index].maximum.text = str(_ranges[index].maximum)
	_rendering = false


func _refreshed_ranges(values: PackedInt32Array) -> Array[RocoEdgeBagTalentRefreshRules.TalentRange]:
	var preset := RULES.item_preset(_item_key)
	if _ranges.size() != 6:
		return RULES.ranges_for(preset, values)
	for index in range(_ranges.size()):
		_ranges[index].current = (
			values[index] if index < values.size() else int(preset.minimum))
	return _ranges


func _current_values() -> PackedInt32Array:
	if _last_values.size() == 6:
		return _last_values
	return RULES.current_talents(_pet)


func _resolve_target() -> RocoEdgeSpirit:
	if _host == null:
		return null
	var bag: Array[RocoEdgeSpirit] = _host.pet_bag_snapshot()
	for spirit in bag:
		if spirit.id() == _spirit_id and spirit.caught_time() == _caught_time:
			return spirit
	return null


func _read_counts(items: Array[RocoEdgePetItem]) -> void:
	_counts.clear()
	for preset: RocoEdgeTalentRefreshPreset in RULES.item_presets():
		_counts[int(preset.kind)] = 0
	for item in items:
		for preset: RocoEdgeTalentRefreshPreset in RULES.item_presets():
			if item.id() == int(preset.item_id):
				var key := int(preset.kind)
				_counts[key] = _counts.get(key, 0) + item.count()


func _render_pet_identity() -> void:
	if _view == null or _pet == null:
		return
	_view.pet_meta.text = "Lv.%d" % _pet.level()
	_view.pet_health.value = clampf(float(_pet.hp()) / maxf(1.0, float(_pet.max_hp())), 0.0, 1.0)
	_view.pet_hp.text = "%d / %d" % [_pet.hp(), _pet.max_hp()]


func _load_pet_icon() -> void:
	if _view == null or _pet == null or _host == null:
		return
	var visual := _pet.skin_id() if _pet.skin_id() > 0 else _pet.id()
	_view.pet_icon.load_key(RocoEdgeResourceKey.spirit_icon(visual))


func _append_log(line: String) -> void:
	if _view == null:
		return
	_log_lines.append(line)
	while _log_lines.size() > LOG_LIMIT:
		_log_lines.pop_front()
	_view.log.text = "\n".join(_log_lines)


func _values_bbcode(values: PackedInt32Array, previous: PackedInt32Array) -> String:
	var parts: Array[String] = []
	for index in range(6):
		var old := previous[index] if index < previous.size() else values[index]
		var delta := values[index] - old
		var color := "#0052b3"
		if delta > 0:
			color = "#087448"
		elif delta < 0:
			color = "#b33247"
		parts.append("[color=%s]%s%d[/color]"
			% [color, RULES.STAT_LABELS_UI[index], values[index]])
	return " ".join(parts)


func _values_text(values: PackedInt32Array) -> String:
	var parts: Array[String] = []
	for index in range(mini(values.size(), 6)):
		parts.append("%s%d" % [RULES.STAT_LABELS_UI[index], values[index]])
	return " ".join(parts)


func _status_run_id(status: Variant) -> int:
	if not bool(status.has_run_id()):
		return 0
	return int(status.run_id())


func _result_run_id(result: Variant) -> int:
	if result == null or not result.has_method("run_id"):
		return 0
	return int(result.run_id())


func _status_target_matches(status: Variant) -> bool:
	return (
		int(status.spirit_id()) == _spirit_id
		and int(status.caught_time()) == _caught_time)


func _item_key_for_id(item_id: int) -> int:
	for preset: RocoEdgeTalentRefreshPreset in RULES.item_presets():
		if int(preset.item_id) == item_id:
			return int(preset.kind)
	return -1


func _restore_after_stop_refused(message: String) -> void:
	_stop_requested = false
	if _closed_while_running:
		_closed_while_running = false
		visible = true
	_show_status(message)
	_render()


func _show_status(text: String) -> void:
	if _view != null:
		_view.status.text = text


static func _ticket_id(ticket: Variant) -> int:
	return 0 if ticket == null else int(ticket.request_id())


func _reset_view() -> void:
	visible = false
	_pet = null
	_spirit_id = 0
	_caught_time = 0
	_ranges.clear()
	_preferences.clear()
	_last_values = PackedInt32Array()
	_log_lines.clear()
	_stock = 0
	_attempts = 0
	_logged_attempt = 0
	_running = false
	_attach_running = false
	_stop_requested = false
	_closed_while_running = false
	_confirming_satisfied = false
	_run_request_id = 0
	_cancel_request_id = 0
	_status_request_id = 0
	_status_retry_count = 0
	_active_run_id = 0
	if _view == null:
		return
	_view.retry.stop()
	_view.satisfied_confirmation.close()
	_view.log.text = "[color=#386aa6]暂无刷新记录[/color]"
	_view.status.text = ""
	_view.pet_name.text = ""
	_view.pet_meta.text = ""
	_view.pet_icon.show_local(null)


func _cancel_all() -> void:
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
	view.pet_health = $PetHealth as TextureProgressBar
	view.pet_hp = $PetHp as Label
	view.close = $Close as RocoEdgeOfficialTextureButton
	view.items[RocoEdgeTalentRefreshItem.GUOER] = _bind_item("ItemGuoer")
	view.items[RocoEdgeTalentRefreshItem.HAPPY] = _bind_item("ItemHappy")
	view.algorithm_range = $AlgorithmRange as RocoEdgeOfficialTextureButton
	view.algorithm_expected = $AlgorithmExpected as RocoEdgeOfficialTextureButton
	view.range_chosen = $AlgorithmRange/ButtonContent/Chosen as Panel
	view.expected_chosen = $AlgorithmExpected/ButtonContent/Chosen as Panel
	view.attempts = $AttemptsInput as LineEdit
	view.margin_row = $MarginRow as Control
	view.margin_label = $MarginRow/MarginLabel as Label
	view.margin_slider = $MarginRow/MarginSlider as HSlider
	view.margin_value = $MarginRow/MarginValue as Label
	view.range_hint = $RangeHint as Label
	view.header_min = $Headers/HeaderMin as Label
	view.header_tilde = $Headers/HeaderTilde as Label
	view.header_max = $Headers/HeaderMax as Label
	view.header_direction = $Headers/HeaderDirection as Label
	view.header_weight = $Headers/HeaderWeight as Label
	view.target_hint = $TargetHint as Label
	view.log = $Log as RichTextLabel
	view.status = $Status as Label
	view.cancel = $Cancel as RocoEdgeOfficialTextureButton
	view.start = $Start as RocoEdgeOfficialTextureButton
	view.stop = $Stop as RocoEdgeOfficialTextureButton
	view.satisfied_confirmation = $SatisfiedConfirmation as RocoEdgeOfficialCommonAlert
	view.retry = $RetryTimer as Timer
	for index in range(6):
		var row := StatRow.new()
		var root := get_node("Row%d" % index) as Control
		row.index = index
		row.name = root.get_node("StatName") as Label
		row.current = root.get_node("Current") as Label
		row.minimum = root.get_node("Min") as LineEdit
		row.tilde = root.get_node("Tilde") as Label
		row.maximum = root.get_node("Max") as LineEdit
		row.direction = root.get_node("Direction") as RocoEdgeOfficialTextureButton
		row.weight = root.get_node("Weight") as RocoEdgeOfficialTextureButton
		view.rows.append(row)
	return view


func _bind_item(prefix: String) -> ItemCard:
	var card := ItemCard.new()
	card.button = get_node(prefix) as RocoEdgeOfficialTextureButton
	var content := card.button.get_node("ButtonContent")
	card.chosen = content.get_node("Chosen") as Panel
	card.icon = content.get_node("Icon") as TextureRect
	card.count = content.get_node("Count") as Label
	return card


func _exit_tree() -> void:
	bind(null)
