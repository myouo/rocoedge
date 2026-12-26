extends Node
class_name RocoEdgeReplayClient

## Read-only source for the authored battle stage. It never sends game commands.
signal changed
signal presentation_requested(presentation: RocoEdgeCombatPresentation)
signal reset_requested
signal pause_changed(paused: bool)
signal movie_completed
signal movie_failed(message: String)
signal movie_recovered(message: String)
signal frame_ready(frame: RocoEdgeReplayStageView)
signal upload_result_available

## The host admits one diagnostic upload per account. A reply can outlive the
## lazy recording panel, so the session client keeps it until the library opens.
class UploadResult extends RefCounted:
	var epoch: int
	func _init(owner_epoch: int) -> void:
		epoch = owner_epoch

class UploadSuccess extends UploadResult:
	var feedback_id: String
	func _init(owner_epoch: int, id: String) -> void:
		super(owner_epoch)
		feedback_id = id

class UploadFailure extends UploadResult:
	var error: RocoEdgeRuntimeError
	func _init(owner_epoch: int, failure: RocoEdgeRuntimeError) -> void:
		super(owner_epoch)
		error = failure

class SeekIntent extends RefCounted:
	var token: int
	var position: int
	var has_mirrored: bool
	var mirrored: bool
	func _init(selected_token: int, selected_position: int, mirror_specified := false, mirror_enabled := false) -> void:
		token = selected_token
		position = selected_position
		has_mirrored = mirror_specified
		mirrored = mirror_enabled

var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _paused := false
var _completion: RocoEdgeCombatPlaybackSnapshot
var _frame: RocoEdgeReplayStageView
var _upload_result: UploadResult
# One active request and one replaceable target for this replay token.
var _desired_seek: SeekIntent
var _in_flight_seek: SeekIntent

func bind(host: Variant) -> void:
	_binding.disconnect_all()
	if _host != host: _upload_result = null
	_host = host
	_completion = null
	_desired_seek = null
	_in_flight_seek = null
	_frame = _host.recording_stage_snapshot() if _host != null else null
	_paused = false
	if _host != null:
		_binding.connect_to(_host, &"recording_stage_ready", _on_frame)
		_binding.connect_to(_host, &"recording_stage_cleared", _on_cleared)
		_binding.connect_to(_host, &"recording_failed", _on_request_failed)
		if _host.has_signal("recording_uploaded"):
			_binding.connect_to(_host, &"recording_uploaded", _on_uploaded)
			_binding.connect_to(_host, &"recording_upload_failed", _on_upload_failed)
			_binding.connect_to(_host, &"account_state_changed", _discard_retired_upload)
			_discard_retired_upload()
		if _host.has_signal("request_capacity_available"):
			_binding.connect_to(_host, &"request_capacity_available", _dispatch_seek)
		if _host.has_signal("system_state_changed"):
			_binding.connect_to(_host, &"system_state_changed", _dispatch_seek)
	changed.emit()

func _on_uploaded(feedback_id: String) -> void:
	_upload_result = UploadSuccess.new(_host.presentation_epoch(), feedback_id)
	upload_result_available.emit()

func _on_upload_failed(error: RocoEdgeRuntimeError) -> void:
	_upload_result = UploadFailure.new(_host.presentation_epoch(), error)
	upload_result_available.emit()

func _discard_retired_upload() -> void:
	if _upload_result != null and _upload_result.epoch != _host.presentation_epoch():
		_upload_result = null

func take_upload_result(owner_epoch: int) -> UploadResult:
	_discard_retired_upload()
	if _upload_result == null or _upload_result.epoch != owner_epoch: return null
	var result := _upload_result
	_upload_result = null
	return result

func snapshot() -> RocoEdgeReplayStageView:
	return _frame

func resource_manifest() -> RocoEdgeReplayResourceManifest:
	return _frame.resource_manifest() if _frame != null else null

func is_active() -> bool:
	return snapshot() != null

func active_presentation() -> RocoEdgeCombatPresentation:
	var frame := snapshot()
	return frame.presentation() if frame != null else null

func result_prompt() -> RocoEdgeCombatResultPrompt:
	# Recorded results are display-only; replay never owns a live confirmation ticket.
	return null

func is_paused() -> bool: return _paused

func set_paused(value: bool) -> void:
	_paused = value
	pause_changed.emit(value)

func present_current() -> void:
	var presentation := active_presentation()
	if presentation != null: presentation_requested.emit(presentation)

func _on_frame(frame: RocoEdgeReplayStageView) -> void:
	_in_flight_seek = null
	if _desired_seek != null:
		var position_mismatch := _desired_seek.position != frame.position()
		var mirror_mismatch := _desired_seek.has_mirrored and _desired_seek.mirrored != frame.mirrored()
		if _desired_seek.token == frame.token() and (position_mismatch or mirror_mismatch):
			_dispatch_seek()
			return
		_desired_seek = null
	_frame = frame
	_completion = null
	if frame.reset_media(): reset_requested.emit()
	changed.emit()
	present_current()
	frame_ready.emit(frame)

func _on_cleared() -> void:
	_frame = null
	_desired_seek = null
	_in_flight_seek = null
	_completion = null
	# Retire the stage-owned media lease before its null-frame render returns.
	reset_requested.emit()
	changed.emit()

func finish_presentation(serial: int, snapshot: RocoEdgeCombatPlaybackSnapshot) -> bool:
	var current := active_presentation()
	if current == null or snapshot == null or current.serial() != serial or snapshot.serial() != serial or snapshot.status().kind() != RocoEdgeCombatPlaybackStatus.COMPLETE:
		return false
	if _completion != null and _completion.serial() == serial: return true
	_completion = snapshot
	movie_completed.emit()
	return true

func fail_presentation(serial: int, message: String) -> bool:
	var current := active_presentation()
	if current == null or current.serial() != serial: return false
	set_paused(true)
	movie_failed.emit(message)
	return true

func recover_presentation(serial: int, snapshot: RocoEdgeCombatPlaybackSnapshot, message: String) -> bool:
	var current := active_presentation()
	if current == null or snapshot == null or current.serial() != serial or snapshot.serial() != serial or snapshot.status().kind() != RocoEdgeCombatPlaybackStatus.RECOVERED:
		return false
	if _completion != null and _completion.serial() == serial: return true
	_completion = snapshot
	movie_recovered.emit(message)
	return true

func can_advance() -> bool: return _completion != null and not seek_pending()

func advance() -> bool:
	var frame := snapshot()
	if frame == null or not can_advance(): return false
	if not RocoEdgeHostBinding.require_host(_host, self, "advance"): return false
	return _host.recording_stage_advance(frame.token(), _completion.session_id())

func seek(position: int) -> bool:
	var frame := snapshot()
	if frame == null or position < 0 or position >= frame.count(): return false
	if not RocoEdgeHostBinding.require_host(_host, self, "seek"): return false
	var keep_mirror := _desired_seek != null and _desired_seek.token == frame.token() and _desired_seek.has_mirrored
	var mirror_value := _desired_seek.mirrored if keep_mirror else false
	_desired_seek = SeekIntent.new(frame.token(), position, keep_mirror, mirror_value)
	_dispatch_seek()
	return true

func mirrored() -> bool:
	return _frame != null and _frame.mirrored()

func desired_mirrored() -> bool:
	if _desired_seek != null and _desired_seek.has_mirrored and _frame != null and _desired_seek.token == _frame.token():
		return _desired_seek.mirrored
	return mirrored()

func set_mirrored(enabled: bool) -> bool:
	var frame := snapshot()
	if frame == null: return false
	if not RocoEdgeHostBinding.require_host(_host, self, "set_mirrored"): return false
	var target_position := _desired_seek.position if _desired_seek != null and _desired_seek.token == frame.token() else int(frame.position())
	_desired_seek = SeekIntent.new(frame.token(), target_position, true, enabled)
	_dispatch_seek()
	return true

func seek_pending() -> bool: return _desired_seek != null or _in_flight_seek != null

func _dispatch_seek() -> void:
	if _host == null or _desired_seek == null or _in_flight_seek != null: return
	if _host.has_method("recording_busy") and _host.recording_busy(): return
	var intent := _desired_seek
	_in_flight_seek = intent
	var accepted: bool = (
		_host.recording_stage_set_mirrored(intent.token, intent.position, intent.mirrored)
		if intent.has_mirrored and _host.has_method("recording_stage_set_mirrored")
		else _host.recording_stage_seek(intent.token, intent.position)
	)
	if not accepted:
		# Admission can settle synchronously. Retire only this occurrence;
		# a reentrant callback may already own a newer intent.
		if _in_flight_seek == intent: _in_flight_seek = null

func _on_request_failed(_error: RocoEdgeRuntimeError) -> void:
	_desired_seek = null
	_in_flight_seek = null

func _exit_tree() -> void:
	_binding.disconnect_all()
	_host = null
	_upload_result = null
	_completion = null
	_desired_seek = null
	_in_flight_seek = null
	_frame = null
