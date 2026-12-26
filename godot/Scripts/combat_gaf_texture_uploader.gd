extends RefCounted
class_name RocoEdgeCombatGafTextureUploader

## Owns the in-flight texture upload records. The facade keeps the scene-owned
## timer array, the generation, failed-bundle eviction, the public await and
## the settled signal; this collaborator schedules uploads and frame yields.

var _owner: Node = null
var _timers: Array[Timer] = []
var _generation := Callable()
var _evict_failed := Callable()
var _emit_settled := Callable()
var _host: Variant = null
var _timeout_msec := 0
var _loads: Array[RocoEdgeCombatGafResourceTypes.TextureLoad] = []
var _last_progress_frame := -1

## The facade injects the Node for frame waits, its original timer array, and
## the small set of facade-owned decisions this uploader must call back into.
func wire(
	owner: Node,
	timers: Array[Timer],
	generation: Callable,
	evict_failed: Callable,
	emit_settled: Callable,
	timeout_msec: int
) -> void:
	_owner = owner
	_timers = timers
	_generation = generation
	_evict_failed = evict_failed
	_emit_settled = emit_settled
	_timeout_msec = timeout_msec

func set_host(host: Variant) -> void:
	_host = host

func loads() -> Array[RocoEdgeCombatGafResourceTypes.TextureLoad]:
	return _loads.duplicate()

func is_empty() -> bool:
	return _loads.is_empty()

func active_load(bundle: RocoEdgeGafBundle, generation: int) -> RocoEdgeCombatGafResourceTypes.TextureLoad:
	for candidate: RocoEdgeCombatGafResourceTypes.TextureLoad in _loads:
		if candidate.bundle == bundle and candidate.generation == generation and not candidate.settled:
			return candidate
	return null

func start(bundle: RocoEdgeGafBundle, generation: int, required: bool) -> RocoEdgeCombatGafResourceTypes.TextureLoad:
	if generation != _generation.call(): return null
	var load := active_load(bundle, generation)
	if load != null:
		if required and not load.required:
			load.required = true
			load.upload.promote_required()
			load.timer.start(float(_timeout_msec) / 1000.0)
		return load
	var timer: Timer
	for candidate in _timers:
		if not _loads.any(func(active: RocoEdgeCombatGafResourceTypes.TextureLoad) -> bool: return active.timer == candidate):
			timer = candidate
			break
	var victim: RocoEdgeCombatGafResourceTypes.TextureLoad = null
	if timer == null and required:
		# Optional warming must never consume the capacity a required opening
		# actor or effect needs. Retire one optional load and reuse its timer; the
		# optional caller receives a cancellation and can re-request on a genuine
		# required read later.
		for active: RocoEdgeCombatGafResourceTypes.TextureLoad in _loads:
			if not active.required:
				victim = active
				break
		if victim != null:
			timer = victim.timer
			_retire(victim, "GAF 纹理准备让位给必需资源。")
	if timer == null: return null
	var priority := RocoEdgeMediaUpload.REQUIRED if required else RocoEdgeMediaUpload.OPTIONAL
	load = RocoEdgeCombatGafResourceTypes.TextureLoad.new(bundle, timer, generation, required, _host.open_media_upload(priority))
	_loads.append(load)
	timer.timeout.connect(_on_timeout.bind(load), CONNECT_ONE_SHOT)
	timer.start(float(_timeout_msec) / 1000.0)
	if victim != null:
		_emit_settled.call(victim.bundle)
	if load.generation == _generation.call() and not load.settled:
		_upload(load)
	return load

## One frame wake-up per uploader, independent of the number of waiting
## atlases. A settlement may reset, promote or replace other loads inline.
func _wait_for_frame() -> void:
	var frame := _owner.get_tree().process_frame
	if not frame.is_connected(_resume_uploads):
		frame.connect(_resume_uploads, CONNECT_ONE_SHOT)


func _resume_uploads() -> void:
	for load: RocoEdgeCombatGafResourceTypes.TextureLoad in _loads.duplicate():
		_upload(load)


func _upload(load: RocoEdgeCombatGafResourceTypes.TextureLoad) -> void:
	if load.settled or not is_instance_valid(_owner): return
	if not _owner.is_inside_tree() or load.generation != _generation.call():
		finish(load, "GAF 纹理准备已取消。")
		return
	if not load.required and _loads.any(func(active: RocoEdgeCombatGafResourceTypes.TextureLoad) -> bool: return active.required):
		# Yielded to a required upload; do not charge stall time while higher-priority
		# work is actively occupying this uploader.
		if _last_progress_frame == Engine.get_process_frames():
			load.timer.start(float(_timeout_msec) / 1000.0)
		_wait_for_frame()
		return
	var frame_id := Engine.get_process_frames()
	var progressed := false
	while true:
		var next_bytes := load.bundle.next_atlas_byte_size()
		if not load.upload.admit(frame_id, next_bytes):
			# Restart the stall deadline when this load progressed OR when another
			# load made progress on the same frame and this load already has a
			# decoded atlas waiting for budget. A stalled streaming decoder
			# (`next_bytes < 0`) or a closed host (no progress anywhere) still times out.
			if progressed or (next_bytes >= 0 and _last_progress_frame == frame_id):
				load.timer.start(float(_timeout_msec) / 1000.0)
			_wait_for_frame()
			return
		var status := load.bundle.upload_next_atlas()
		match status:
			RocoEdgeGafBundle.TEXTURES_READY:
				_last_progress_frame = frame_id
				finish(load, "")
				return
			RocoEdgeGafBundle.TEXTURES_FAILED:
				_evict_failed.call(load.bundle)
				finish(load, str(load.bundle.texture_upload_error()))
				return
		_last_progress_frame = frame_id
		progressed = true
		# Several small textures can share this frame. The common byte/time
		# budget above determines when to yield, independent of texture count.

func _on_timeout(load: RocoEdgeCombatGafResourceTypes.TextureLoad) -> void:
	if load.settled: return
	# On resume from a 0 FPS freeze (minimized window / Win32 modal loop /
	# Android background), Godot's Timer can fire before the next upload tick
	# even though every atlas is already ready. Reconcile real state first.
	match load.bundle.texture_upload_status():
		RocoEdgeGafBundle.TEXTURES_READY:
			finish(load, "")
			return
		RocoEdgeGafBundle.TEXTURES_FAILED:
			_evict_failed.call(load.bundle)
			finish(load, str(load.bundle.texture_upload_error()))
			return
	finish(load, "GAF 纹理准备超时。")

func _retire(load: RocoEdgeCombatGafResourceTypes.TextureLoad, error: String) -> bool:
	if load.settled: return false
	load.settled = true
	load.error = error
	load.upload.release()
	load.timer.stop()
	var callback := _on_timeout.bind(load)
	if load.timer.timeout.is_connected(callback): load.timer.timeout.disconnect(callback)
	_loads.erase(load)
	if _loads.is_empty() and is_instance_valid(_owner) and _owner.is_inside_tree():
		var frame := _owner.get_tree().process_frame
		if frame.is_connected(_resume_uploads):
			frame.disconnect(_resume_uploads)
	return true

func finish(load: RocoEdgeCombatGafResourceTypes.TextureLoad, error: String) -> void:
	if not _retire(load, error): return
	_emit_settled.call(load.bundle)

## Reset keeps the existing per-record cancellation order and signal timing.
func cancel_all(error: String) -> void:
	for load: RocoEdgeCombatGafResourceTypes.TextureLoad in _loads.duplicate(): finish(load, error)
