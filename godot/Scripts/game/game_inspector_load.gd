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
## Mobile OS teardown windows are bounded by Android's 5s ANR ceiling; cap
## synchronous exit drains well below that budget.
const MOBILE_DRAIN_MSEC := 1200

var _timer: Timer
var _on_ready: Callable
var _started := false
var _collected := false
var _deadline := 0
## Set by `begin_drain`: the close path owns the wait now, so `_poll` must not
## mount the inspector after the window has started closing.
var _draining := false
var _drain_deadline := 0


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
	# Sub-thread loading cannot resolve this scene's GDScript preloads; keep the
	# request on one worker, as the boot screen's entry load does.
	var error := ResourceLoader.load_threaded_request(SCENE, "PackedScene", false)
	if error != OK:
		_on_ready.call()
		return
	_started = true
	_deadline = Time.get_ticks_msec() + WAIT_MSEC
	_timer.start()


func stop() -> void:
	if is_instance_valid(_timer):
		_timer.stop()


func unbind() -> void:
	stop()
	if is_instance_valid(_timer) and _timer.timeout.is_connected(_poll):
		_timer.timeout.disconnect(_poll)


## Start waiting for the in-flight load without blocking the caller. The close
## path owns one frame loop until the host stops; it asks `drain_step()` each
## frame so the loader thread finishes while the window still paints, instead
## of parking the main thread in `_exit_tree`. The result is collected, never
## mounted: the module is quitting, so `_on_ready` must not run.
static func _effective_drain_msec(requested_msec: int) -> int:
	if OS.get_name() in ["Android", "iOS"]:
		return mini(requested_msec, MOBILE_DRAIN_MSEC)
	return requested_msec


func begin_drain(deadline_msec: int = DRAIN_MSEC) -> void:
	if not _started or _collected or _draining:
		return
	_draining = true
	_drain_deadline = Time.get_ticks_msec() + _effective_drain_msec(deadline_msec)
	stop()


## Withdraw a close-path drain because the shutdown failed and the window stays
## open. Without this the module never mounts the inspector again: `_draining`
## keeps `_poll` from collecting, and `begin_drain` already stopped the timer.
func cancel_drain() -> void:
	if not _draining:
		return
	_draining = false
	_drain_deadline = 0
	if not _started:
		return
	if _collected:
		# `drain_step` already consumed the request without mounting it, so
		# there is nothing left to hand back; request the scene again.
		_collected = false
		var error := ResourceLoader.load_threaded_request(SCENE, "PackedScene", false)
		if error != OK:
			if _on_ready.is_valid():
				_on_ready.call()
			return
	_deadline = Time.get_ticks_msec() + WAIT_MSEC
	if is_instance_valid(_timer) and _timer.is_inside_tree():
		_timer.start()


## One non-blocking step of the drain. Returns true once the loader no longer
## needs the request (collected, failed, or the window expired).
func drain_step() -> bool:
	if not _draining or _collected:
		return true
	var status := ResourceLoader.load_threaded_get_status(SCENE)
	if status == ResourceLoader.THREAD_LOAD_LOADED:
		ResourceLoader.load_threaded_get(SCENE)
		_collected = true
		return true
	if status != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		_collected = true
		return true
	return Time.get_ticks_msec() >= _drain_deadline


func drain() -> void:
	if not _started or _collected:
		return
	stop()
	if not _draining:
		# Teardown without a close request (a rebind, or an engine-initiated
		# quit): the window starts here.
		_draining = true
		_drain_deadline = Time.get_ticks_msec() + _effective_drain_msec(DRAIN_MSEC)
	# The close path normally settles this before the tree leaves, so the loop
	# takes an already-finished result and does not park. It only waits for the
	# remaining part of the window the close path already granted, which is what
	# keeps engine teardown from aborting a running parse.
	var deadline := _drain_deadline
	while not drain_step():
		if Time.get_ticks_msec() >= deadline:
			return
		OS.delay_msec(10)


func _poll() -> void:
	if _draining:
		# The close path owns the wait; a completion here must be collected by
		# `drain_step`, never mounted after the module has started quitting.
		stop()
		return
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
	# Collect an in-flight request before invoking `_on_ready` so the threaded
	# loader entry is never left dangling alongside a competing synchronous load.
	stop()
	if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		ResourceLoader.load_threaded_get(SCENE)
	_collected = true
	_on_ready.call()
