# lifecycle-exempt: nodes — managed lazy subscene slot infrastructure
extends Control
class_name RocoEdgeViewSlot

## Level-1 structural anchor that lazily mounts a heavy Level-1 subscene on
## first demand and cleanly unmounts it when reclaimed. Holding `scene_path`
## as a resource path instead of an exported PackedScene keeps hidden screens
## out of the tree until they are actually opened.
##
## `prefetch` lets a host that knows which screen comes next start the disk read
## on the loader's worker threads. Mounting stays synchronous: the first press
## still gets a fully built page, it just no longer decodes the scene on the main
## thread. A slot that is never prefetched falls back to the blocking load.

signal mounted(view: Node)
signal unmounting(view: Node)

@export_file("*.tscn") var scene_path: String = ""
@export var mounted_name: String = ""

var _mounted: Node = null
var _transitioning := false
var _prefetch_started := false
var _prefetch_collected := false
var _prefetched_scene: PackedScene = null


func is_mounted() -> bool:
	return not is_queued_for_deletion() and is_instance_valid(_mounted) and not _mounted.is_queued_for_deletion() and _mounted.get_parent() == self


func view() -> Node:
	return _mounted if is_mounted() else null


## Start loading the scene on the worker threads without mounting anything.
## Repeated calls are free once the scene is cached or a request is already in
## flight; the request itself is what makes the next `ensure_mounted` cheap.
func prefetch() -> void:
	if is_mounted() or scene_path.is_empty():
		return
	if ResourceLoader.has_cached(scene_path):
		return
	if _prefetch_started and not _prefetch_collected:
		return
	_prefetch_started = false
	_prefetch_collected = false
	# The status query prints an error for a path whose request was already
	# collected, so track our own request instead of probing the loader.
	if ResourceLoader.load_threaded_request(scene_path, "PackedScene", false) == OK:
		_prefetch_started = true


## Whether a threaded prefetch was requested for this slot.
func prefetch_started() -> bool:
	return _prefetch_started


## Load the scene on the calling thread and retain it for the next mount.
## Heavy script graphs must not use `prefetch`:
## a threaded parse of this scene's script graph leaks GDScript instances at
## exit in this engine build (ISSUE-239), while a synchronous load is clean.
## Callers schedule it for an idle moment.
func warm_sync() -> void:
	if is_mounted() or scene_path.is_empty() or _prefetched_scene != null:
		return
	if _prefetch_started and not _prefetch_collected:
		_prefetched_scene = _take_scene()
		return
	_prefetched_scene = ResourceLoader.load(scene_path, "PackedScene") as PackedScene


## Whether the scene is already loaded for the next mount.
func has_prepared_scene() -> bool:
	return _prefetched_scene != null


## Whether `ensure_mounted` can take the scene without parsing it on the calling
## thread. An idle warm uses this to wait for the loader instead of turning the
## wait into a main-thread stall. No request in flight (including one the loader
## refused to start) reports ready so the mount path surfaces the fallback once
## instead of retrying the same request forever.
func ready_to_mount() -> bool:
	if is_mounted() or scene_path.is_empty():
		return true
	if _prefetched_scene != null or ResourceLoader.has_cached(scene_path):
		return true
	if not _prefetch_started or _prefetch_collected:
		return true
	return ResourceLoader.load_threaded_get_status(scene_path) != ResourceLoader.THREAD_LOAD_IN_PROGRESS


## Retain at most the immutable PackedScene for an explicitly reusable view.
## Instances, observers, and active media still retire on every unmount.
func ensure_mounted(before_add: Callable = Callable(), keep_scene := false) -> Node:
	if is_queued_for_deletion(): return null
	if is_mounted():
		return _mounted
	if _transitioning: return null
	# A queued child is still attached and occupies its authored name until
	# the end of this frame. Retire it before admitting a replacement.
	unmount()
	_transitioning = true
	var instance := _mount(before_add, keep_scene)
	_transitioning = false
	return instance


func _mount(before_add: Callable, keep_scene: bool) -> Node:
	if scene_path.is_empty():
		push_error("RocoEdgeViewSlot '%s' has no scene_path configured" % name)
		return null
	var packed := _take_scene()
	if packed == null:
		push_error("RocoEdgeViewSlot '%s' failed to load scene: %s" % [name, scene_path])
		return null
	var instance := packed.instantiate()
	if instance == null:
		push_error("RocoEdgeViewSlot '%s' failed to instantiate scene: %s" % [name, scene_path])
		return null
	if keep_scene:
		_prefetched_scene = packed
	if not mounted_name.is_empty():
		instance.name = mounted_name
	if before_add.is_valid():
		before_add.call(instance)
	if not is_instance_valid(instance) or instance.is_queued_for_deletion(): return null
	if is_queued_for_deletion():
		instance.queue_free()
		return null
	_mounted = instance
	add_child(instance)
	if is_mounted(): mounted.emit(instance)
	return view()


## Take a prefetched scene as it is. An in-flight request is waited on -- the
## caller asked to mount now, and one decode is cheaper than two. Everything
## else (no request, failed request) falls back to the blocking load.
func _take_scene() -> PackedScene:
	if _prefetched_scene != null:
		# The default mount consumes its one warm result. A reusable slot
		# puts it back only after instantiation succeeds.
		var warmed := _prefetched_scene
		_prefetched_scene = null
		return warmed
	if _prefetch_started and not _prefetch_collected:
		var status := ResourceLoader.load_threaded_get_status(scene_path)
		if status == ResourceLoader.THREAD_LOAD_LOADED or status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			var packed := ResourceLoader.load_threaded_get(scene_path) as PackedScene
			_prefetch_collected = true
			return packed
		_prefetch_collected = true
	if ResourceLoader.has_cached(scene_path):
		return ResourceLoader.load(scene_path) as PackedScene
	return ResourceLoader.load(scene_path) as PackedScene


## Wait for an in-flight prefetch to settle before the owning tree exits.
## ResourceLoader has no cancel API, so the loader thread must finish its parse;
## otherwise engine shutdown aborts it (the ISSUE-239 class of parse errors and
## leaked resources). The wait is bounded and runs only during teardown.
##
## A finished request must also be collected: an uncollected threaded result
## keeps the loader task and its scene resources alive past engine cleanup, so a
## prefetched window that was never opened leaked its loader objects on exit.
const MOBILE_PREFETCH_DRAIN_MSEC := 600


func drain_prefetch(deadline_msec: int = 2000) -> void:
	var bounded := mini(deadline_msec, MOBILE_PREFETCH_DRAIN_MSEC) if OS.get_name() in ["Android", "iOS"] else deadline_msec
	var end := Time.get_ticks_msec() + bounded
	while not settle_prefetch():
		if Time.get_ticks_msec() >= end:
			return
		OS.delay_msec(5)


## One non-blocking step of the teardown drain. Returns true once no loader
## request still needs this slot. A close path that keeps frames running polls
## this instead of parking the main thread in `_exit_tree`.
func settle_prefetch() -> bool:
	if scene_path.is_empty() or not _prefetch_started or _prefetch_collected:
		return true
	var status := ResourceLoader.load_threaded_get_status(scene_path)
	if status == ResourceLoader.THREAD_LOAD_LOADED:
		ResourceLoader.load_threaded_get(scene_path)
		_prefetch_collected = true
		return true
	if status != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		_prefetch_collected = true
		return true
	return false


func unmount() -> void:
	if not is_instance_valid(_mounted):
		_mounted = null
		return
	var previous := _transitioning
	_transitioning = true
	var departing := _mounted
	_mounted = null
	unmounting.emit(departing)
	if is_instance_valid(departing):
		if departing.get_parent() == self:
			remove_child(departing)
		if is_instance_valid(departing) and not departing.is_queued_for_deletion():
			departing.queue_free()
	_transitioning = previous


func discard_prepared_scene() -> void:
	_prefetched_scene = null


func _exit_tree() -> void:
	discard_prepared_scene()
	unmount()
