extends RefCounted
class_name RocoEdgeDiagnosticsLogModel


## 运行日志面板的分页与过滤状态：保留的记录、当前状态、级别筛选和搜索词。
##
## 这里不碰节点，也不发请求。打开/关闭、翻页和状态文本都由窗口读取这些状态后投影。

const MAX_VISIBLE_RECORDS := 5000

var _records: Array[RocoEdgeRuntimeLogRecord] = []
var _status: RocoEdgeRuntimeLogStatus
var _filter_level: int = -1
var _query := ""
var _has_more := false


func open() -> void:
	_records.clear()
	_status = null
	_has_more = false


func close() -> void:
	open()


func status() -> RocoEdgeRuntimeLogStatus:
	return _status


func record_count() -> int:
	return _records.size()


func first_sequence() -> int:
	return _records.front().sequence() if not _records.is_empty() else 0


func has_more() -> bool:
	return _has_more


func set_has_more(value: bool) -> void:
	_has_more = value


func set_filter_level(level: int) -> void:
	_filter_level = level


func set_query(value: String) -> void:
	_query = value.strip_edges().to_lower()


## 只接受不比当前旧的快照。修订号变大意味着服务端重新开了一段日志，旧记录连同选择一起作废。
func accept_status(status: RocoEdgeRuntimeLogStatus) -> bool:
	if _status != null:
		if status.revision() < _status.revision():
			return false
		if status.revision() > _status.revision():
			_records.clear()
		elif status.captured_count() < _status.captured_count():
			return true
	_status = status
	return true


## 按序号合并，重复的保留先到的那条。乱序到达时整体重排；超过上限时按翻页方向丢掉另一端。
func merge(incoming: Array[RocoEdgeRuntimeLogRecord], keep_recent := true) -> void:
	var by_sequence: Dictionary[int, RocoEdgeRuntimeLogRecord] = {}
	for record in _records:
		by_sequence[record.sequence()] = record
	var previous_last: int = _records.back().sequence() if not _records.is_empty() else -1
	var ordered := true
	for record in incoming:
		var sequence := record.sequence()
		if not by_sequence.has(sequence):
			_records.append(record)
			by_sequence[sequence] = record
			if sequence < previous_last:
				ordered = false
			previous_last = sequence
	if not ordered:
		var sequences: Array[int] = by_sequence.keys()
		sequences.sort()
		_records.clear()
		for sequence: int in sequences:
			_records.append(by_sequence[sequence])
	if _records.size() > MAX_VISIBLE_RECORDS:
		_records = _records.slice(_records.size() - MAX_VISIBLE_RECORDS) if keep_recent else _records.slice(0, MAX_VISIBLE_RECORDS)


## `summary` 是窗口提供的展示文本；搜索要匹配的就是玩家看到的那一行。
func filtered_records(summary: Callable) -> Array[RocoEdgeRuntimeLogRecord]:
	var result: Array[RocoEdgeRuntimeLogRecord] = []
	for record in _records:
		if _filter_level >= 0 and record.level() != _filter_level:
			continue
		if not _query.is_empty() and not _record_matches_query(record, str(summary.call(record)).to_lower()):
			continue
		result.append(record)
	return result


func _record_matches_query(record: RocoEdgeRuntimeLogRecord, content: String) -> bool:
	if record.target().to_lower().contains(_query) or content.contains(_query):
		return true
	for field in record.fields():
		if field.name().to_lower().contains(_query) or field.display_value().to_lower().contains(_query):
			return true
	return false


func status_text(dropped: int) -> String:
	if _status == null:
		return ""
	var note := " · 丢失 %d 条实时记录" % dropped if dropped > 0 else ""
	return "%d 条 · %d MiB%s" % [_status.captured_count(), ceili(float(_status.retained_bytes()) / 1048576.0), note]
