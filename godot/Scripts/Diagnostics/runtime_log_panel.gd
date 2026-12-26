class_name RocoEdgeRuntimeLogPanel
extends Control
signal input_blocked_changed(blocked: bool)
signal diagnostics_requested
@export var content_bounds_path: NodePath
var _layout_binding := RocoEdgeHostBinding.new()
var _content_bounds: Control

const PAGE_SIZE := 1000

var _host: RocoEdgeRuntimeHost
var _binding := RocoEdgeHostBinding.new()
## 记录、状态、筛选和翻页都归 `Diagnostics/log_model.gd`；这里只留选择与请求中的标志。
var _model := RocoEdgeDiagnosticsLogModel.new()
var _selected: RocoEdgeRuntimeLogRecord
var _history_pending := false
var _clear_pending := false
var _opening := false
var _listed_sequences: Array[int] = []
var _touch_scroll: RocoEdgeTouchScroll

@onready var _panel: PanelContainer = $Panel
@onready var _list: ItemList = $Panel/Layout/Body/Records
@onready var _detail: RichTextLabel = $Panel/Layout/Body/Detail
@onready var _status_label: Label = $Panel/Layout/Toolbar/Status
@onready var _level_filter: OptionButton = $Panel/Layout/Toolbar/LevelFilter
@onready var _search: LineEdit = $Panel/Layout/Toolbar/Search
@onready var _clear_button: Button = $Panel/Layout/Toolbar/ClearButton

func _ready() -> void:
	if not content_bounds_path.is_empty():
		_content_bounds = get_node(content_bounds_path) as Control
		_layout_binding.connect_to(_content_bounds, &"item_rect_changed", _fit_content_bounds)
		_fit_content_bounds()
	_level_filter.item_selected.connect(_on_level_selected)
	_search.text_changed.connect(_on_search_changed)
	$Panel/Layout/Toolbar/ClearButton.pressed.connect(_clear_logs)
	$Panel/Layout/Toolbar/CloseButton.pressed.connect(close)
	$Panel/Layout/Toolbar/DiagnosticsButton.pressed.connect(_open_diagnostics)
	_list.item_selected.connect(_on_item_selected)
	_list.gui_input.connect(_on_list_input)
	# ItemList scrolls on the wheel but not on a finger, so give it the same drag
	# scrolling the rest of the mobile UI gets from its scroll containers.
	_touch_scroll = RocoEdgeTouchScroll.new(_list.get_v_scroll_bar() as VScrollBar)
	_touch_scroll.scrolled.connect(_load_older_if_at_top)
	_touch_scroll.watch(_list)
	RocoEdgeTextSampling.enable_window_popups(self)

func _fit_content_bounds() -> void:
	if _content_bounds == null: return
	var bounds := _content_bounds.get_global_rect()
	position = bounds.position
	size = bounds.size

func open() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "open"): return
	if _panel.visible: return
	_panel.visible = true
	input_blocked_changed.emit(true)
	_model.open()
	_selected = null
	_history_pending = false
	_clear_pending = false
	_opening = true
	_clear_button.disabled = true
	_status_label.text = "正在读取运行日志…"
	_render()
	if not _host.open_runtime_logs():
		_opening = false
		_status_label.text = "当前无法读取日志，请稍后重试。"

func close() -> void:
	if not _panel.visible and not _opening and not _history_pending and not _clear_pending:
		return
	if _touch_scroll != null: _touch_scroll.cancel()
	if _host != null: _host.close_runtime_logs()
	_panel.visible = false
	input_blocked_changed.emit(false)
	_selected = null
	_model.close()
	_history_pending = false
	_clear_pending = false
	_opening = false
	_listed_sequences.clear()
	_list.clear()
	_detail.clear()

func _open_diagnostics() -> void:
	close()
	diagnostics_requested.emit()

func is_open() -> bool:
	return _panel.visible

func back() -> bool:
	if not is_open():
		return false
	close()
	return true

func priority_controls() -> Array[Control]:
	return [_panel]

func _unhandled_key_input(event: InputEvent) -> void:
	if _panel.visible and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()

func _clear_logs() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_clear_logs"): return
	if _opening or _clear_pending: return
	_clear_pending = _host.clear_runtime_logs()
	if _clear_pending:
		_history_pending = false
		_clear_button.disabled = true
	else:
		_status_label.text = "当前无法清空日志，请稍后重试。"

func bind(host: RocoEdgeRuntimeHost) -> void:
	if _host == host:
		return
	_unbind_host()
	_host = host
	if _host == null:
		return
	_binding.connect_to(_host, &"runtime_logs_delivered", _on_logs_delivered)
	_binding.connect_to(_host, &"runtime_log_snapshot_ready", _on_snapshot_ready)
	_binding.connect_to(_host, &"runtime_log_page_ready", _on_page_ready)
	_binding.connect_to(_host, &"runtime_log_status_ready", _on_status_ready)
	_binding.connect_to(_host, &"runtime_log_command_failed", _on_command_failed)

func _unbind_host() -> void:
	if _host == null:
		return
	close()
	_binding.disconnect_all()
	_host = null

func _exit_tree() -> void:
	_layout_binding.disconnect_all()
	_unbind_host()

func _on_logs_delivered(records: Array[RocoEdgeRuntimeLogRecord], status: RocoEdgeRuntimeLogStatus, dropped: int) -> void:
	if not _panel.visible: return
	if not _model.accept_status(status): return
	_model.merge(records)
	_update_status(dropped)
	_render()

func _on_snapshot_ready(snapshot: RocoEdgeRuntimeLogSnapshot) -> void:
	if not _panel.visible: return
	_opening = false
	_clear_button.disabled = false
	if not _model.accept_status(snapshot.status()): return
	_model.merge(snapshot.records())
	_model.set_has_more(_model.status().retained_count() > _model.record_count())
	_update_status(0)
	_render()

func _on_page_ready(operation: int, page: RocoEdgeRuntimeLogPage) -> void:
	if not _panel.visible: return
	match operation:
		RocoEdgeRuntimeLogOperation.QUERY_BEFORE:
			_history_pending = false
			_model.merge(page.records(), false)
			_model.set_has_more(page.has_more())
		RocoEdgeRuntimeLogOperation.QUERY_AFTER:
			pass
		_:
			push_warning("Unknown runtime log operation %d" % operation)
			return
	_render()

func _on_status_ready(operation: int, status: RocoEdgeRuntimeLogStatus) -> void:
	if not _panel.visible: return
	match operation:
		RocoEdgeRuntimeLogOperation.CLEAR:
			_clear_pending = false
			_clear_button.disabled = false
			_model.set_has_more(false)
		RocoEdgeRuntimeLogOperation.OPEN, RocoEdgeRuntimeLogOperation.CLOSE, RocoEdgeRuntimeLogOperation.QUERY_BEFORE, RocoEdgeRuntimeLogOperation.QUERY_AFTER:
			pass
		_:
			push_warning("Unknown runtime log operation %d" % operation)
			return
	if not _model.accept_status(status): return
	_update_status(0)
	_render()

func _on_command_failed(operation: int, error: RocoEdgeRuntimeError) -> void:
	if not _panel.visible: return
	match operation:
		RocoEdgeRuntimeLogOperation.QUERY_BEFORE: _history_pending = false
		RocoEdgeRuntimeLogOperation.CLEAR:
			_clear_pending = false
			_clear_button.disabled = false
		RocoEdgeRuntimeLogOperation.OPEN: _opening = false
		RocoEdgeRuntimeLogOperation.CLOSE, RocoEdgeRuntimeLogOperation.QUERY_AFTER:
			pass
		_:
			push_warning("Unknown runtime log operation %d" % operation)
	_status_label.text = error.message()

func _on_level_selected(index: int) -> void:
	_model.set_filter_level(_level_filter.get_item_id(index))
	_render()

func _on_search_changed(value: String) -> void:
	_model.set_query(value)
	_render()

func _on_item_selected(index: int) -> void:
	var visible_records := _model.filtered_records(_summary)
	if index >= 0 and index < visible_records.size():
		_selected = visible_records[index]
		_render_detail()

func _on_list_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
		_load_older_if_at_top()

func _load_older_if_at_top() -> void:
	if _list.get_v_scroll_bar().value > 1.0: return
	_load_older()

func _load_older() -> void:
	if _host == null or _opening or _clear_pending or _history_pending or not _model.has_more() or _model.record_count() == 0: return
	_history_pending = _host.query_runtime_logs_before(_model.first_sequence(), PAGE_SIZE)

func _render() -> void:
	if _list == null:
		return
	var records := _model.filtered_records(_summary)
	var sequences: Array[int] = []
	for record in records: sequences.append(record.sequence())
	var append_only := _listed_sequences.size() <= sequences.size()
	if append_only:
		for index in range(_listed_sequences.size()):
			if _listed_sequences[index] != sequences[index]:
				append_only = false
				break
	var first := _listed_sequences.size() if append_only else 0
	var scroll := _list.get_v_scroll_bar().value
	if not append_only: _list.clear()
	for index in range(first, records.size()):
		var record := records[index]
		_list.add_item("%s  %-5s  %s  %s" % [_time_text(record.timestamp_ms()), _level_text(record.level()), record.target(), _summary(record)])
	_listed_sequences = sequences
	if not append_only:
		_list.get_v_scroll_bar().set_deferred(&"value", scroll)
	if _selected != null:
		var selection := sequences.find(_selected.sequence())
		if selection >= 0: _list.select(selection)
		else: _selected = null
	_render_detail()

func _render_detail() -> void:
	if _selected == null:
		_detail.clear()
		return
	var lines := ["#%d  %s" % [_selected.sequence(), _time_text(_selected.timestamp_ms())], "来源：%s / %s" % [_selected.source_label(), _selected.target()], "级别：%s" % _level_text(_selected.level()), _summary(_selected)]
	for field in _selected.fields():
		lines.append("%s (%s): %s" % [field.name(), _value_kind_text(field.value_kind()), field.display_value()])
	_detail.text = "\n".join(lines)

func _update_status(dropped: int) -> void:
	_status_label.text = _model.status_text(dropped)

func _summary(record: RocoEdgeRuntimeLogRecord) -> String:
	var kind: int = record.content_kind()
	match kind:
		RocoEdgeRuntimeLogContent.MESSAGE: return record.text()
		RocoEdgeRuntimeLogContent.EVENT: return record.name()
		_:
			push_warning("Unknown runtime log content kind %d" % kind)
			return "未知日志内容 #%d" % kind

func _time_text(timestamp_ms: int) -> String:
	return Time.get_time_string_from_unix_time(timestamp_ms / 1000) + ".%03d" % (timestamp_ms % 1000)

func _level_text(level: int) -> String:
	match level:
		RocoEdgeRuntimeLogLevel.ERROR: return "错误"
		RocoEdgeRuntimeLogLevel.WARN: return "警告"
		RocoEdgeRuntimeLogLevel.INFO: return "信息"
		RocoEdgeRuntimeLogLevel.DEBUG: return "调试"
		RocoEdgeRuntimeLogLevel.TRACE: return "跟踪"
		_:
			push_warning("Unknown runtime log level %d" % level)
			return "未知级别 #%d" % level

func _value_kind_text(kind: int) -> String:
	match kind:
		RocoEdgeRuntimeLogValue.NULL: return "空"
		RocoEdgeRuntimeLogValue.BOOLEAN: return "布尔"
		RocoEdgeRuntimeLogValue.NUMBER: return "数字"
		RocoEdgeRuntimeLogValue.STRING: return "文本"
		RocoEdgeRuntimeLogValue.ARRAY: return "列表"
		RocoEdgeRuntimeLogValue.OBJECT: return "对象"
		_:
			push_warning("Unknown runtime log value kind %d" % kind)
			return "未知值类型 #%d" % kind
