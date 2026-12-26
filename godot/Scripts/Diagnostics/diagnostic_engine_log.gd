extends Logger
class_name RocoEdgeDiagnosticEngineLog

## Engine callbacks can run on worker threads. They only enqueue bounded owned
## values; the scene's main-thread owner drains them into the shared log store.
const CAPACITY := 256
var _mutex := Mutex.new()
# Each owned value has one severity byte followed by UTF-8 text. Packed arrays
# are values, so worker callbacks never construct or access Godot Objects.
var _pending: Array[PackedByteArray] = []
var _dropped := 0

func _log_message(message: String, error: bool) -> void:
	# Capture stderr/engine error lines here so release exports still retain
	# ANGLE/GLES/GDExtension errors even when Godot's buffered file log is empty.
	if error:
		_enqueue(1, message.left(12000))

func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	_enqueue(1 if error_type == 1 else 0, "%s:%d %s: %s %s" % [file, line, function, code.left(6000), rationale.left(6000)])

func _enqueue(level: int, message: String) -> void:
	var entry := message.left(12000).to_utf8_buffer()
	entry.insert(0, level)
	_mutex.lock()
	if _pending.size() >= CAPACITY:
		_pending.pop_front()
		_dropped += 1
	_pending.append(entry)
	_mutex.unlock()

func drain(host: RocoEdgeRuntimeHost) -> void:
	_mutex.lock()
	# Worker callbacks mutate `_pending` under this lock. Testing it outside the
	# critical section is a data race on a GDScript Array, so both the emptiness
	# check and the hand-off happen while it is held.
	if _pending.is_empty() and _dropped == 0:
		_mutex.unlock()
		return
	# Hand the filled array to the main thread instead of copying it every frame.
	var entries := _pending
	_pending = []
	var dropped := _dropped
	_dropped = 0
	_mutex.unlock()
	if not is_instance_valid(host): return
	for entry: PackedByteArray in entries: host.report_engine_log(entry[0], entry.slice(1).get_string_from_utf8())
	if dropped > 0: host.report_engine_log(1, "engine diagnostic queue dropped %d records" % dropped)
