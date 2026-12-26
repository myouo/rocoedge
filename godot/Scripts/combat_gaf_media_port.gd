extends RefCounted
class_name RocoEdgeCombatGafMediaPort

## The only dynamic media calls are for the scene-substituted Godot test player.
## Production always calls the registered GDExtension type directly.
var node: Node2D
var _native: RocoEdgeGafPlayer
var _fixture := false

class PlaybackReceipt:
	extends RefCounted
	var _native: RocoEdgeGafPlaybackReceipt
	var _fixture: RefCounted

	func _init(native_receipt: RocoEdgeGafPlaybackReceipt, fixture_receipt: RefCounted) -> void:
		_native = native_receipt
		_fixture = fixture_receipt

	static func from_native(native_receipt: RocoEdgeGafPlaybackReceipt) -> PlaybackReceipt:
		return PlaybackReceipt.new(native_receipt, null) if native_receipt != null else null

	static func from_fixture(fixture_receipt: RefCounted) -> PlaybackReceipt:
		return PlaybackReceipt.new(null, fixture_receipt) if fixture_receipt != null else null

	func has_presented_frame() -> bool:
		return _native.has_presented_frame() if _native != null else bool(_fixture.call("has_presented_frame"))
	func is_settled() -> bool:
		return _native.is_settled() if _native != null else bool(_fixture.call("is_settled"))
	func outcome() -> int:
		return _native.outcome() if _native != null else int(_fixture.call("outcome"))
	func outcome_label() -> String:
		return str(_native.outcome_label()) if _native != null else str(_fixture.call("outcome_label"))
	func milestone_occurrences(marker: String) -> int:
		return _native.milestone_occurrences(marker) if _native != null else int(_fixture.call("milestone_occurrences", marker))

func playback_receipt() -> PlaybackReceipt:
	if _fixture: return PlaybackReceipt.from_fixture(node.call("playback_receipt") as RefCounted)
	return PlaybackReceipt.from_native(_native.playback_receipt())

func bind(scene_player: Node2D, allow_fixture: bool) -> bool:
	node = scene_player
	_native = scene_player as RocoEdgeGafPlayer
	_fixture = _native == null and allow_fixture
	return _native != null or _fixture

func connect_receipts(on_frame: Callable, on_settled: Callable, on_failed: Callable) -> void:
	if _fixture:
		_connect_fixture_signal(&"frame_confirmed", on_frame)
		_connect_fixture_signal(&"playback_settled", on_settled)
		_connect_fixture_signal(&"playback_failed", on_failed)
		return
	if not _native.frame_confirmed.is_connected(on_frame):
		_native.frame_confirmed.connect(on_frame, CONNECT_DEFERRED)
	if not _native.playback_settled.is_connected(on_settled):
		_native.playback_settled.connect(on_settled, CONNECT_DEFERRED)
	if not _native.playback_failed.is_connected(on_failed):
		_native.playback_failed.connect(on_failed, CONNECT_DEFERRED)

func _connect_fixture_signal(signal_name: StringName, callback: Callable) -> void:
	if not node.is_connected(signal_name, callback):
		node.connect(signal_name, callback, CONNECT_DEFERRED)

func initialize_bundle(bundle: Object, linkage: String, sequence: String) -> bool:
	if _fixture: return bool(node.call("initialize_bundle", bundle, linkage, sequence))
	var typed_bundle := bundle as RocoEdgeGafBundle
	return typed_bundle != null and _native.initialize_bundle(typed_bundle, linkage, sequence)

func play_action(action: String) -> bool:
	if _fixture: return bool(node.call("play_action", action))
	return _native.play_action(action)

func play_cycle(action: String) -> bool:
	if _fixture: return bool(node.call("play_cycle", action))
	return _native.play_cycle(action)

func play_loop(action: String) -> bool:
	if _fixture: return bool(node.call("play_loop", action))
	return _native.play_loop(action)

func play_until_milestone(action: String, marker: String) -> bool:
	if _fixture: return bool(node.call("play_until_milestone", action, marker))
	return _native.play_until_milestone(action, marker)

func supports_finite_action(action: String) -> bool:
	if _fixture: return bool(node.call("supports_finite_action", action))
	return _native.supports_finite_action(action)

func supports_action(action: String) -> bool:
	if _fixture: return bool(node.call("supports_action", action))
	return _native.supports_action(action)

func current_action() -> String:
	if _fixture: return str(node.call("current_action"))
	return _native.current_action()

func supports_cycle_action(action: String) -> bool:
	if _fixture: return bool(node.call("supports_cycle_action", action))
	return _native.supports_cycle_action(action)

func supports_milestone(action: String, marker: String) -> bool:
	if _fixture: return bool(node.call("supports_milestone", action, marker))
	return _native.supports_milestone(action, marker)

func authored_milestone_count(action: String, marker: String) -> RocoEdgeGafMilestoneCount:
	if _fixture: return node.call("authored_milestone_count", action, marker) as RocoEdgeGafMilestoneCount
	return _native.authored_milestone_count(action, marker)

func milestone_occurrences(marker: String) -> int:
	if _fixture: return int(node.call("milestone_occurrences", marker))
	return _native.milestone_occurrences(marker)

func has_presented_frame() -> bool:
	if _fixture: return bool(node.call("has_presented_frame"))
	return _native.has_presented_frame()

func is_settled() -> bool:
	if _fixture: return bool(node.call("is_settled"))
	return _native.is_settled()

func outcome() -> String:
	if _fixture: return str(node.call("outcome"))
	return _native.outcome()

func matches_failure(failure: RocoEdgeGafPlaybackFailure) -> bool:
	if _fixture: return bool(node.call("matches_failure", failure))
	return _native.matches_failure(failure)

func stop() -> void:
	if _fixture: node.call("stop")
	else: _native.stop()

func hold_presented_frame() -> bool:
	if _fixture: return bool(node.call("hold_presented_frame"))
	return _native.hold_presented_frame()

func reset_asset() -> void:
	if _fixture: node.call("reset_asset")
	else: _native.reset_asset()

func clear_hit_flash() -> void:
	if _fixture: node.set("hit_flash_strength", 0.0)
	else: _native.hit_flash_strength = 0.0

func trim_idle_surfaces() -> void:
	if not _fixture and _native != null:
		_native.trim_idle_surfaces()
