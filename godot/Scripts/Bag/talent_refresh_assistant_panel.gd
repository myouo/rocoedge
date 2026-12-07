extends Control
class_name RocoEdgeBagTalentRefreshAssistantPanel

## The bag's 培养 window: the RocoAI talent-refresh page over one selected pet.
##
## The host still performs one refresh per command; this panel owns the batch --
## the item stock, the two stop rules, the retry between commands, the stop
## request, the explicit confirmation that overrides a stop rule already satisfied
## at Start, and the result log. `official_bag` forwards the host's result and
## failure signals here, because the same signals also carry the single-item
## flow whose official result dialog must stay untouched.

signal activity_changed
signal inventory_refresh_requested

const LOG_LIMIT := 200
const PENDING_LIMIT := 40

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


class RowLimits:
	var minimum: int
	var maximum: int
	var valid: bool

	func _init(low := -1, high := -1) -> void:
		minimum = low
		maximum = high
		valid = low >= 0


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
var _host: Variant = null
var _pet: RocoEdgeSpirit = null
var _spirit_id := 0
var _caught_time := 0
var _submitted_index := 0
var _item_key := RULES.ItemKey.GUOER
var _algorithm := RULES.Algorithm.RANGE
var _max_attempts := RULES.DEFAULT_MAX_ATTEMPTS
var _attempts_edited := false
var _margin := RULES.DEFAULT_STOP_MARGIN
var _ranges: Array[RocoEdgeBagTalentRefreshRules.TalentRange] = []
var _preferences: Array[RocoEdgeBagTalentRefreshRules.TalentPreference] = []
var _thresholds := PackedInt64Array()
var _effective_margin := 0
var _counts: Dictionary[int, int] = {}
var _stock := 0
var _attempts := 0
var _sent_attempt := false
var _waiting := false
var _running := false
var _stop_requested := false
var _closed_while_running := false
var _pending_ticks := 0
var _launch_pending := false
var _confirming_satisfied := false
var _last_values := PackedInt32Array()
var _log_lines: Array[String] = []
var _rendering := false


func _ready() -> void:
	_view = _bind_view()
	_counts[RULES.ItemKey.GUOER] = 0
	_counts[RULES.ItemKey.HAPPY] = 0
	_view.close.pressed.connect(close)
	_view.retry.timeout.connect(_on_retry_timeout)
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
	for row in _view.rows:
		row.minimum.text_changed.connect(_on_range_changed.bind(row.index, true))
		row.maximum.text_changed.connect(_on_range_changed.bind(row.index, false))
		row.direction.pressed.connect(_on_direction_pressed.bind(row.index))
		row.weight.pressed.connect(_on_weight_pressed.bind(row.index))
	_render()


## The panel has no business host signals of its own: the bag forwards the one
## result and failure it already routes, so a single-item refresh keeps its old
## result dialog. Binding here only hands the asset slots their host.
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
	return _running


func open(pet: RocoEdgeSpirit, pet_name: String, items: Array[RocoEdgePetItem]) -> void:
	if pet == null or _host == null or _view == null:
		return
	_reset_view()
	_pet = pet
	_spirit_id = pet.id()
	_caught_time = pet.caught_time()
	_submitted_index = pet.bag_index()
	_item_key = RULES.ItemKey.GUOER
	_algorithm = RULES.Algorithm.RANGE
	_max_attempts = RULES.DEFAULT_MAX_ATTEMPTS
	_attempts_edited = false
	_margin = RULES.DEFAULT_STOP_MARGIN
	_last_values = RULES.current_talents(pet)
	_preferences = RULES.default_preferences()
	_ranges = RULES.ranges_for(RULES.item_preset(_item_key), _last_values)
	_thresholds = PackedInt64Array()
	_effective_margin = 0
	_attempts = 0
	_sent_attempt = false
	_pending_ticks = 0
	_read_counts(items)
	_stock = int(_counts.get(_item_key, 0))
	_apply_stock_attempt_default()
	# The talent item snapshot can still be in flight when the window opens. Ask the
	# bag for a fresh read instead of leaving Start disabled with a zero attempt
	# budget until the user closes and reopens the window.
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
	_load_pet_icon()
	_render()


func close() -> void:
	if not visible and not _running:
		return
	if _running:
		_closed_while_running = true
		_stop_requested = true
		visible = false
		if _waiting:
			_view.status.text = "正在停止…"
		else:
			_finish("已停止")
		return
	_reset_view()


func sync_pet(pet: RocoEdgeSpirit) -> void:
	if not visible and not _running:
		return
	var matches := (
		pet != null and pet.id() == _spirit_id and pet.caught_time() == _caught_time)
	if not matches:
		if _running:
			if not _stop_requested:
				_stop_requested = true
				_view.status.text = "目标宠物已切换，等待当前请求结束。"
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
	if _running:
		_stock = mini(_stock, int(_counts.get(_item_key, 0)))
		_counts[_item_key] = _stock
		if _stock <= 0 and not _waiting:
			_finish("道具不足")
			return
	else:
		_stock = int(_counts.get(_item_key, 0))
		_apply_stock_attempt_default()
	if visible:
		_render()


## True only for the batch's own outstanding command. The bag keeps its old
## single-item result path for every other answer.
func take_refresh_result(result: RefCounted) -> bool:
	if not _running or not _waiting:
		return false
	_waiting = false
	_pending_ticks = 0
	_view.retry.stop()
	if result == null:
		_finish("刷新结果缺失")
		return true
	var new_talents: RocoEdgeSpiritTalents = result.new_talents()
	var values: PackedInt32Array = RULES.page_talents(new_talents)
	if int(result.spirit_index()) != _submitted_index:
		_attempts += 1
		_decrement_stock()
		_append_log("[color=#b33247]目标位置已变化，本次结果已丢弃。[/color]")
		_finish("目标宠物位置已变化，已停止")
		return true
	_accept_talents(values)
	return true


func take_failure(operation: int, code: String, message: String) -> bool:
	if not _running or not _waiting or operation != RocoEdgeRequestOperation.TALENT_REFRESH:
		return false
	_waiting = false
	_view.retry.stop()
	_finish("刷新失败：%s" % (message if not message.is_empty() else code))
	return true


func start() -> void:
	if _running or _launch_pending or _confirming_satisfied or _host == null or _pet == null:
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
	_log_lines.clear()
	_view.log.text = "[color=#386aa6]暂无刷新记录[/color]"
	if _algorithm == RULES.Algorithm.RANGE:
		if RULES.in_range(_last_values, _ranges):
			_show_satisfied_confirmation("当前天赋已满足范围目标，是否继续刷新？")
			return
		_prepare_run(target)
		_begin_refreshing()
		return
	_launch_pending = true
	_view.status.text = "正在计算期望阈值…"
	_render()
	_launch_expected.bind(target).call_deferred()


func stop() -> void:
	if not _running or _stop_requested:
		return
	_stop_requested = true
	if _waiting:
		_view.status.text = "正在停止…"
		_render()
		return
	_finish("已停止")


func _launch_expected(target: RocoEdgeSpirit) -> void:
	if not _launch_pending:
		return
	_launch_pending = false
	if (
		not is_instance_valid(target) or target.id() != _spirit_id
		or target.caught_time() != _caught_time
	):
		_show_status("目标宠物已切换。")
		_render()
		return
	if not _compute_thresholds():
		_show_status("期望阈值计算失败。")
		_render()
		return
	var preset := RULES.item_preset(_item_key)
	var score := RULES.utility(_last_values, _preferences, preset.minimum, preset.maximum)
	if score + _effective_margin >= _thresholds[_max_attempts]:
		_show_satisfied_confirmation("当前天赋已达到期望阈值，是否继续刷新？")
		return
	_prepare_run(target)
	if not _compute_thresholds():
		_finish("期望阈值计算失败")
		return
	_begin_refreshing()


func _compute_thresholds() -> bool:
	var preset := RULES.item_preset(_item_key)
	_effective_margin = RULES.effective_margin(_margin, _preferences)
	_thresholds = RULES.expected_thresholds(
		_max_attempts, preset.minimum, preset.maximum, _preferences)
	return _thresholds.size() > _max_attempts


## Satisfied at Start is a stop-rule outcome the user may override. Confirming
## starts a fresh batch whose own stop rule still applies to every new result.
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
	_prepare_run(target)
	if _algorithm == RULES.Algorithm.EXPECTED_VALUE and not _compute_thresholds():
		_finish("期望阈值计算失败")
		return
	_begin_refreshing()


func _on_cancel_satisfied() -> void:
	if not _confirming_satisfied:
		return
	_confirming_satisfied = false
	_view.satisfied_confirmation.close()
	_show_status("已取消继续刷新。")
	_render()


func _prepare_run(target: RocoEdgeSpirit) -> void:
	_attempts = 0
	_sent_attempt = false
	_waiting = false
	_stop_requested = false
	_closed_while_running = false
	_pending_ticks = 0
	_thresholds = PackedInt64Array()
	_effective_margin = 0
	_submitted_index = target.bag_index()
	_running = true
	activity_changed.emit()
	_render()


func _begin_refreshing() -> void:
	var preset := RULES.item_preset(_item_key)
	if _algorithm == RULES.Algorithm.EXPECTED_VALUE:
		_append_log("开始：%s · 期望最优 · 最多 %d 次 · 余量 %d"
			% [preset.label, _max_attempts, _effective_margin])
	else:
		_append_log("开始：%s · 范围命中 · 最多 %d 次" % [preset.label, _max_attempts])
	_view.status.text = "正在刷新第 1 次…"
	_render()
	_submit()


func _submit() -> void:
	if not _running:
		return
	if _host == null:
		_finish("连接已断开")
		return
	if _stop_requested:
		_finish("已停止")
		return
	if _stock <= 0:
		_finish("道具不足")
		return
	var target := _resolve_target()
	if target == null:
		_finish("目标宠物已不在背包")
		return
	_submitted_index = target.bag_index()
	if _host.pending_operation(RocoEdgeRequestOperation.TALENT_REFRESH):
		_pending_ticks += 1
		if _pending_ticks > PENDING_LIMIT:
			_finish("刷新请求排队超时")
			return
		_view.retry.start()
		return
	_pending_ticks = 0
	var preset := RULES.item_preset(_item_key)
	var admission: RocoEdgeRequestAdmission = _host.pet_use_talent_refresh_item(
		_spirit_id, _submitted_index, preset.item_id)
	if admission == null or not admission.is_accepted():
		var refusal := admission.refusal_text() if admission != null else ""
		_finish(refusal if not refusal.is_empty() else "刷新请求未能提交，请检查连接")
		return
	_sent_attempt = true
	_waiting = true
	_view.status.text = "正在刷新第 %d 次…" % (_attempts + 1)
	_render()


func _accept_talents(values: PackedInt32Array) -> void:
	if values.size() != 6:
		_finish("刷新结果不完整")
		return
	var previous := _last_values
	_attempts += 1
	_decrement_stock()
	_last_values = values
	for index in range(_ranges.size()):
		_ranges[index].current = values[index]
	_append_log("[color=#386aa6]#%d[/color] %s"
		% [_attempts, _values_bbcode(values, previous)])
	if _algorithm == RULES.Algorithm.RANGE and RULES.in_range(values, _ranges):
		_finish("已满足范围目标")
		return
	if _algorithm == RULES.Algorithm.EXPECTED_VALUE and not _thresholds.is_empty():
		var preset := RULES.item_preset(_item_key)
		var score := RULES.utility(values, _preferences, preset.minimum, preset.maximum)
		var remaining := _max_attempts - _attempts
		var threshold: int = _thresholds[clampi(remaining, 0, _thresholds.size() - 1)]
		if score + _effective_margin >= threshold:
			_finish("已达到期望阈值")
			return
	if _stop_requested:
		_finish("已停止")
		return
	if _stock <= 0:
		_finish("道具不足")
		return
	if _attempts >= _max_attempts:
		_finish("已达到最大次数")
		return
	_view.status.text = "已刷新 %d 次，继续…" % _attempts
	_render()
	_view.retry.start()


func _finish(reason: String) -> void:
	if not _running:
		return
	_running = false
	_waiting = false
	_stop_requested = false
	_pending_ticks = 0
	if _view != null:
		_view.retry.stop()
	var summary := reason
	if _attempts > 0:
		summary += " · 刷新 %d 次" % _attempts
	summary += " · 剩余 %d" % _stock
	if _last_values.size() == 6:
		summary += " · " + _values_text(_last_values)
	if _algorithm == RULES.Algorithm.EXPECTED_VALUE and _thresholds.size() > _max_attempts:
		var preset := RULES.item_preset(_item_key)
		summary += " · 得分 %d" % RULES.utility(
			_last_values, _preferences, preset.minimum, preset.maximum)
	_append_log("[color=#386aa6]— %s —[/color]" % summary)
	if _view != null:
		_view.status.text = "%s · 刷新 %d 次 · 剩余 %d" % [reason, _attempts, _stock]
	var sent := _sent_attempt
	_sent_attempt = false
	var hide := _closed_while_running
	_closed_while_running = false
	_render()
	if hide:
		visible = false
	activity_changed.emit()
	if sent:
		inventory_refresh_requested.emit()


func _on_retry_timeout() -> void:
	if not _running or _waiting:
		return
	_submit()


func _on_item_pressed(key: int) -> void:
	if _running or key == _item_key:
		return
	var preset := RULES.item_preset(key)
	if preset == null:
		push_error("Unknown talent refresh item: %d" % key)
		return
	_item_key = key
	_stock = int(_counts.get(key, 0))
	_attempts_edited = false
	_apply_stock_attempt_default()
	_thresholds = PackedInt64Array()
	_effective_margin = 0
	_ranges = RULES.ranges_for(preset, _current_values())
	_log_lines.clear()
	_view.log.text = "[color=#386aa6]暂无刷新记录[/color]"
	_write_range_fields()
	_show_status("已选择%s。" % preset.label)
	_render()


func _on_algorithm_pressed(value: int) -> void:
	if value != RULES.Algorithm.RANGE and value != RULES.Algorithm.EXPECTED_VALUE:
		push_error("Unknown talent refresh algorithm: %d" % value)
		return
	if _running or value == _algorithm:
		return
	_algorithm = value
	_thresholds = PackedInt64Array()
	_effective_margin = 0
	_log_lines.clear()
	_view.log.text = "[color=#386aa6]暂无刷新记录[/color]"
	_show_status("范围命中：六项都落在区间内即停止。"
		if value == RULES.Algorithm.RANGE else "期望最优：按方向与评分最大化。")
	_render()


func _on_direction_pressed(index: int) -> void:
	if _running or index < 0 or index >= _preferences.size():
		return
	_preferences[index].direction = -_preferences[index].direction
	_render()


func _on_weight_pressed(index: int) -> void:
	if _running or index < 0 or index >= _preferences.size():
		return
	_preferences[index].weight = RULES.next_weight(_preferences[index].weight)
	_render()


func _on_attempts_changed(_text: String) -> void:
	if _rendering or _running:
		return
	_attempts_edited = true
	_update_start_state()


func _apply_stock_attempt_default() -> void:
	if _running or _attempts_edited or _view == null:
		return
	_max_attempts = mini(RULES.DEFAULT_MAX_ATTEMPTS, maxi(_stock, 0))
	_view.attempts.text = str(_max_attempts)


func _on_range_changed(_text: String, index: int, is_min: bool) -> void:
	if _rendering or _running or index < 0 or index >= _ranges.size():
		return
	var row := _view.rows[index]
	var raw := (row.minimum if is_min else row.maximum).text.strip_edges()
	if raw.is_valid_int():
		var preset := RULES.item_preset(_item_key)
		if is_min:
			_ranges[index].minimum = clampi(int(raw), preset.minimum, preset.maximum)
		else:
			_ranges[index].maximum = clampi(int(raw), preset.minimum, preset.maximum)
	_update_start_state()


func _on_margin_changed(value: float) -> void:
	if _rendering or _running:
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
	var attempts := _attempts_value()
	if attempts <= 0:
		_show_status("最大次数需为 1 到 %d 之间的整数。" % RULES.MAX_ATTEMPTS_LIMIT)
		return false
	_max_attempts = attempts
	_margin = int(_view.margin_slider.value)
	if _algorithm != RULES.Algorithm.RANGE:
		return true
	var preset := RULES.item_preset(_item_key)
	for index in range(_view.rows.size()):
		var row := _view.rows[index]
		var limits := _row_limits(row, preset)
		if not limits.valid:
			_show_status("第 %d 行的区间需要整数。" % (index + 1))
			return false
		if limits.minimum > limits.maximum:
			_show_status("第 %d 行的最小值不能大于最大值。" % (index + 1))
			return false
		_ranges[index].minimum = limits.minimum
		_ranges[index].maximum = limits.maximum
		if limits.minimum != int(row.minimum.text.strip_edges()) or limits.maximum != int(row.maximum.text.strip_edges()):
			_rendering = true
			row.minimum.text = str(limits.minimum)
			row.maximum.text = str(limits.maximum)
			_rendering = false
	return true


func _render() -> void:
	if _view == null or _ranges.size() != 6:
		return
	_rendering = true
	for key in _view.items:
		var card: ItemCard = _view.items[key]
		card.count.text = str(_counts.get(key, 0))
		card.button.tooltip_text = "%s：%s 个" % [RULES.item_preset(key).label, card.count.text]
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
	_view.start.visible = not _running
	_view.stop.visible = _running
	_rendering = false
	_update_start_state()


func _update_start_state() -> void:
	if _view == null:
		return
	var range_mode := _algorithm == RULES.Algorithm.RANGE
	for key in _view.items:
		var card: ItemCard = _view.items[key]
		RocoEdgeOfficialTextureButton.set_disabled_state(card.button, _running)
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.algorithm_range, _running)
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.algorithm_expected, _running)
	_view.attempts.editable = not _running
	_view.margin_slider.editable = not _running and not range_mode
	for row in _view.rows:
		row.minimum.editable = not _running and range_mode
		row.maximum.editable = not _running and range_mode
		RocoEdgeOfficialTextureButton.set_disabled_state(
			row.direction, _running or range_mode)
		RocoEdgeOfficialTextureButton.set_disabled_state(row.weight, _running or range_mode)
	var disabled := (
		_running or _launch_pending or _confirming_satisfied or _host == null or _pet == null
		or _stock <= 0 or _attempts_value() <= 0)
	if not disabled and range_mode:
		disabled = not _ranges_valid()
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.start, disabled)
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.stop, _stop_requested)


## The committed attempt limit, or 0 while the field is not a 1..limit integer.
func _attempts_value() -> int:
	if _view == null:
		return 0
	var raw := _view.attempts.text.strip_edges()
	if not raw.is_valid_int():
		return 0
	var value := int(raw)
	return value if value >= 1 and value <= RULES.MAX_ATTEMPTS_LIMIT else 0


## The row's window after the preset clamp; `valid` is false when either field is
## not an integer. Start admission and the committed settings share this so they
## cannot disagree about what a row accepts.
func _row_limits(row: StatRow, preset: RocoEdgeBagTalentRefreshRules.ItemPreset) -> RowLimits:
	var low_text := row.minimum.text.strip_edges()
	var high_text := row.maximum.text.strip_edges()
	if not low_text.is_valid_int() or not high_text.is_valid_int():
		return RowLimits.new()
	return RowLimits.new(
		clampi(int(low_text), preset.minimum, preset.maximum),
		clampi(int(high_text), preset.minimum, preset.maximum))


func _ranges_valid() -> bool:
	var preset := RULES.item_preset(_item_key)
	for row in _view.rows:
		var limits := _row_limits(row, preset)
		if not limits.valid or limits.minimum > limits.maximum:
			return false
	return true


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
			values[index] if index < values.size() else preset.minimum)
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
	for preset in RULES.item_presets():
		_counts[preset.key] = 0
	for item in items:
		for preset in RULES.item_presets():
			if item.id() == preset.item_id:
				_counts[preset.key] = _counts.get(preset.key, 0) + item.count()


func _decrement_stock() -> void:
	_stock = maxi(0, _stock - 1)
	_counts[_item_key] = _stock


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


func _show_status(text: String) -> void:
	if _view != null:
		_view.status.text = text


func _reset_view() -> void:
	visible = false
	_pet = null
	_spirit_id = 0
	_caught_time = 0
	_ranges.clear()
	_preferences.clear()
	_last_values = PackedInt32Array()
	_thresholds = PackedInt64Array()
	_log_lines.clear()
	_stock = 0
	_attempts = 0
	_sent_attempt = false
	_waiting = false
	_running = false
	_stop_requested = false
	_closed_while_running = false
	_pending_ticks = 0
	_launch_pending = false
	_confirming_satisfied = false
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
	view.items[RULES.ItemKey.GUOER] = _bind_item("ItemGuoer")
	view.items[RULES.ItemKey.HAPPY] = _bind_item("ItemHappy")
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
