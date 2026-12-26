extends Control

## The engine's main scene is this lightweight boot screen. It loads the real
## entry scene on a worker and only adds it once the resource is ready, so the
## window keeps processing input and the loading animation keeps running instead
## of freezing on a blank frame for the whole main-scene load.

const ENTRY_SCENE := "res://Scenes/RocoEdge.tscn"
## The engine cannot cancel a threaded load. Closing while the entry loads shows
## the exit on this screen and lets the request settle for at most this long, so
## teardown never abandons a parser mid-resource.
const CLOSE_DRAIN_MSEC := 10000
## The mounted entry prepares its first page's bundled artwork only after the
## host becomes ready. Keep the brand screen over it until that set is complete,
## bounded so a stalled preparation cannot pin the boot screen.
const REVEAL_SETTLE_MSEC := 10000

## Emitted right before the boot screen quits, after the in-flight entry load
## has settled. Checks observe it to verify the close path.
signal close_settled

@onready var _slot: RocoEdgeViewSlot = $EntrySlot
## The splash lives above every entry layer: the login page's updater entry is
## itself inside a CanvasLayer, so a plain control would not cover it.
@onready var _splash: CanvasLayer = $Splash
@onready var _art: Control = $Splash/Art
@onready var _cover: Control = $Splash/Cover
@onready var _status: Label = $Splash/Status
@onready var _pulse: AnimationPlayer = $Splash/Pulse

var _finished := false
var _request_started := false
var _request_collected := false
var _closing := false
var _close_drained := false
var _deadline_ms := 0
var _close_deadline_ms := 0
var _reveal_pending := false
var _reveal_deadline_ms := 0


func _ready() -> void:
	# Size the desktop OS window to 1920x1080 (or maximize when the usable
	# work area cannot fit it) before painting the splash, keeping the 1600x900
	# logical viewport contract unchanged.
	RocoEdgeWindowSizing.apply_desktop_startup(get_window())
	RocoEdgeWindowSizing.apply_mobile_simulation_startup(get_window())
	# The boot screen owns closing until the entry mounts; the OS close button
	# must hide the window immediately instead of blocking on a pending load.
	get_tree().auto_accept_quit = false
	# Starting the request from `_ready` can race the headless loader's first
	# idle; the deferred start is idle-safe in both renderer and headless runs.
	call_deferred("_start_load")


func _notification(what: int) -> void:
	if what != NOTIFICATION_WM_CLOSE_REQUEST:
		return
	if _closing:
		return
	# After the handoff the entry owns the runtime shutdown path. If it did not
	# attach, this screen is still the only owner and quits directly. A pending
	# reveal must not keep the brand splash above the entry's "正在退出…" so
	# drop it first; its reveal animation is cosmetic once the window closes.
	if _finished and _slot.view() != null:
		if _reveal_pending:
			_reveal()
		return
	_request_close()


## The entry's scripts compile on the main thread before the threaded scene
## load. GDScript compiled on the loader worker leaves loader records that the
## engine reports as leaked ObjectDB instances at exit, even when the completed
## result is collected; a cached compile keeps the worker free of them.
func _compile_entry_scripts() -> void:
	for dependency: String in ResourceLoader.get_dependencies(ENTRY_SCENE):
		var path := dependency.get_slice("::", 2) if dependency.contains("::") else dependency
		if path.ends_with(".gd"):
			ResourceLoader.load(path)


func _start_load() -> void:
	if _closing:
		return
	# Let the authored brand screen paint before the one-time compile blocks.
	await get_tree().process_frame
	if _closing:
		return
	_compile_entry_scripts()
	if _closing:
		return
	var error := ResourceLoader.load_threaded_request(ENTRY_SCENE, "PackedScene", false)
	_deadline_ms = Time.get_ticks_msec() + 30000
	if error != OK:
		_mount()
		return
	_request_started = true
	set_process(true)


func _process(_delta: float) -> void:
	if _closing:
		_finish_close()
		return
	if not _finished:
		if _deadline_ms > 0 and Time.get_ticks_msec() >= _deadline_ms:
			# A stalled background load must not pin the boot screen forever; the
			# one-time synchronous mount still reaches the app, and `_process`
			# keeps draining the threaded request until it settles.
			_mount()
			return
		var status := ResourceLoader.load_threaded_get_status(ENTRY_SCENE)
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			ResourceLoader.load_threaded_get(ENTRY_SCENE)
			_request_collected = true
			_mount()
		elif status in [ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE]:
			# A broken background load still leaves a working app: fall back to the
			# synchronous mount once, instead of leaving the boot screen up forever.
			_request_collected = true
			_mount()
		return
	if _request_started and not _request_collected:
		var status := ResourceLoader.load_threaded_get_status(ENTRY_SCENE)
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			ResourceLoader.load_threaded_get(ENTRY_SCENE)
			_request_collected = true
		elif status != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			_request_collected = true
	if _reveal_pending:
		if _entry_ready() or Time.get_ticks_msec() >= _reveal_deadline_ms:
			_reveal()
		return
	if not _request_started or _request_collected:
		set_process(false)


## Show the exit on this screen, then own the in-flight request to completion
## (bounded) instead of leaving it to engine teardown. The main window cannot be
## hidden while the engine runs, so the status is what tells the player the
## close was accepted.
func _request_close() -> void:
	_closing = true
	_status.text = "正在退出…"
	_status.show()
	_pulse.stop()
	if not _request_started:
		_close_settled()
		return
	_close_deadline_ms = Time.get_ticks_msec() + CLOSE_DRAIN_MSEC
	set_process(true)


func _finish_close() -> void:
	if not _request_started or _request_collected:
		_close_settled()
		return
	var status := ResourceLoader.load_threaded_get_status(ENTRY_SCENE)
	if status == ResourceLoader.THREAD_LOAD_LOADED:
		ResourceLoader.load_threaded_get(ENTRY_SCENE)
		_request_collected = true
		_close_settled()
		return
	if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS and Time.get_ticks_msec() < _close_deadline_ms:
		return
	_close_settled()


func _close_settled() -> void:
	if _close_drained:
		return
	_close_drained = true
	set_process(false)
	close_settled.emit()
	get_tree().quit()


func _mount() -> void:
	if _finished or _closing:
		return
	_finished = true
	_slot.ensure_mounted(_prepare_entry)
	var entry := _slot.view()
	if entry != null:
		# This screen already played the brand animation; suppress the entry's own
		# declaration entirely. Stopping its intro rewinds it to the opaque first
		# frame, and a fast entry load now mounts while that intro is still
		# playing, so hiding only the picture node would leave a dark screen.
		var overlay := entry.get_node_or_null("Overlays/StartupDeclarationOverlay") as CanvasLayer
		var declaration := entry.get_node_or_null("Overlays/StartupDeclarationOverlay/StartupDeclaration") as Control
		if declaration != null:
			var player := declaration.get_node_or_null("AnimationPlayer") as AnimationPlayer
			if player != null:
				player.stop()
		if overlay != null:
			overlay.visible = false
		elif declaration != null:
			declaration.hide()
	# The entry mounts before its first page's bundled artwork is ready; peek at
	# it through the brand screen instead of exposing a dark, piecewise page.
	_cover.visible = true
	_status.text = "正在准备登录界面…"
	_status.show()
	_reveal_pending = true
	_reveal_deadline_ms = Time.get_ticks_msec() + REVEAL_SETTLE_MSEC
	set_process(true)


## True once the mounted entry's first visible page has its bundled artwork.
## A missing entry still reveals, so a failed mount never pins this screen.
func _entry_ready() -> bool:
	var entry := _slot.view()
	if entry == null:
		return true
	return bool(entry.call(&"startup_images_ready"))


func _reveal() -> void:
	_reveal_pending = false
	_pulse.stop()
	_splash.visible = false
	if not _request_started or _request_collected:
		set_process(false)


func _prepare_entry(node: Node) -> void:
	var entry := node as Control
	if entry == null:
		return
	entry.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	entry.visible = true
