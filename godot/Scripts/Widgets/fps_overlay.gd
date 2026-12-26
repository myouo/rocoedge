extends PanelContainer
class_name RocoEdgeFpsOverlay

## Lightweight corner HUD displaying live frame rate and averaged frame time.
## The scene authors `SampleTimer`; hidden mode stops both the process tick and
## the timer so disabled mode has zero per-frame overhead.

@onready var _timer: Timer = $SampleTimer
@onready var _label: Label = $Value

var _enabled := false
var _window_start_usec := 0
var _frames := 0


func _ready() -> void:
	_timer.timeout.connect(_on_sample_timeout)
	visible = _enabled
	set_process(_enabled)
	if _enabled:
		_start_window()


func set_enabled(enabled: bool) -> void:
	if _enabled == enabled and is_node_ready() and visible == enabled and is_processing() == enabled:
		return
	_enabled = enabled
	_frames = 0
	_window_start_usec = 0
	visible = enabled
	set_process(enabled)
	if is_node_ready():
		_timer.stop()
		if enabled:
			_start_window()


func is_overlay_enabled() -> bool:
	return _enabled


func value_text() -> String:
	return _label.text if _label != null else ""


func _start_window() -> void:
	_refresh_text(Engine.get_frames_per_second(), 0.0)
	_window_start_usec = Time.get_ticks_usec()
	_frames = 0
	_timer.start()


func _process(_delta: float) -> void:
	_frames += 1


func _on_sample_timeout() -> void:
	var now := Time.get_ticks_usec()
	var elapsed_usec := now - _window_start_usec
	_window_start_usec = now
	var frames := _frames
	_frames = 0
	if elapsed_usec <= 0 or frames <= 0:
		return
	var avg_ms := (float(elapsed_usec) / 1000.0) / float(frames)
	var fps := Engine.get_frames_per_second()
	if fps <= 0.0 and avg_ms > 0.0:
		fps = 1000.0 / avg_ms
	_refresh_text(fps, avg_ms)


func _refresh_text(fps: float, avg_ms: float) -> void:
	if _label == null:
		return
	if avg_ms > 0.0:
		_label.text = "%d FPS · %.1f ms" % [roundi(fps), avg_ms]
	else:
		_label.text = "%d FPS" % roundi(fps)
