extends RefCounted
class_name RocoEdgeGameInspectorLoad

## Owns the desktop inspector's threaded preload. The game module starts it when
## it binds on desktop; teardown finishes an in-flight request so the engine
## never tears its resource caches down under a running parser.

const SCENE := "res://Scenes/DesktopCombatInspector.tscn"
const WAIT_MSEC := 15000
## Godot's threaded loader cannot be cancelled; teardown finishes an in-flight
## inspector load instead of letting engine cleanup abort it.
const DRAIN_MSEC := 8000

var _timer: Timer
var _on_ready: Callable
var _started := false
var _collected := false
var _deadline := 0


func _init(timer: Timer) -> void:
	_timer = timer
	_timer.timeout.connect(_poll)


## The preload was requested once for this module's lifetime.
func started() -> bool:
	return _started


func start(on_ready: Callable) -> void:
	_on_ready = on_ready
	if _started:
		return
	_started = true
	# Sub-thread loading cannot resolve this scene's GDScript preloads; keep the
	# request on one worker, as the boot screen's entry load does.
	var error := ResourceLoader.load_threaded_request(SCENE, "PackedScene", false)
	if error != OK:
		_on_ready.call()
		return
	_deadline = Time.get_ticks_msec() + WAIT_MSEC
	_timer.start()


func stop() -> void:
	if is_instance_valid(_timer):
		_timer.stop()


func drain() -> void:
	if not _started or _collected:
		return
	stop()
	var deadline := Time.get_ticks_msec() + DRAIN_MSEC
	while true:
		var status := ResourceLoader.load_threaded_get_status(SCENE)
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			ResourceLoader.load_threaded_get(SCENE)
			_collected = true
			return
		if status != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return
		if Time.get_ticks_msec() >= deadline:
			return
		OS.delay_msec(10)


func _poll() -> void:
	if not is_instance_valid(_timer) or not _timer.is_inside_tree():
		stop()
		return
	var status := ResourceLoader.load_threaded_get_status(SCENE)
	if status == ResourceLoader.THREAD_LOAD_LOADED:
		stop()
		# Collecting clears the request; a later drain must not query its status,
		# which prints an engine error for an already-collected path.
		var packed := ResourceLoader.load_threaded_get(SCENE)
		_collected = true
		if packed is PackedScene:
			_on_ready.call()
		return
	if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS and Time.get_ticks_msec() < _deadline:
		return
	# A failed or timed-out background load still leaves a working inspector; the
	# synchronous fallback is bounded to this one transition, not to startup.
	stop()
	_on_ready.call()
