extends RefCounted
class_name RocoEdgeCombatMusicControl

## The stage's combat-music channel. A directive names the cue and the battle
## owner that requested it; this object keeps the one in-flight request, asks
## the host for the stream, and retires the previous owner before the next
## request. It also honors device-local custom battle music and mute settings.
## The AudioStreamPlayer is a scene node handed in by `attach`; this object
## never creates, parents or frees nodes.

var _player: AudioStreamPlayer
var _diagnostics: RocoEdgeCombatDiagnostics
var _is_visible: Callable
var _host: Variant = null
var _directive: RocoEdgeCombatMusicDirective
var _request_result: RocoEdgeCombatMusicRequestResult
var _preference: RocoEdgeCombatMusicPreference = null
var _playing_custom := false


func _init(is_visible: Callable) -> void:
	_is_visible = is_visible


func attach(player: AudioStreamPlayer, diagnostics: RocoEdgeCombatDiagnostics) -> void:
	_player = player
	_diagnostics = diagnostics


func bind(host: Variant) -> void:
	if _host != host:
		retire_current()
		_preference = null
	_host = host


func apply_preference(preference: RocoEdgeCombatMusicPreference) -> void:
	_preference = preference
	if _directive == null or not _is_visible.is_valid() or not bool(_is_visible.call()):
		if _is_muted() and _player != null:
			_player.stop()
			_player.stream = null
			_playing_custom = false
		return
	_apply_directive(_directive)


func sync(directive: RocoEdgeCombatMusicDirective) -> void:
	if not _is_visible.is_valid() or not bool(_is_visible.call()) or directive == null:
		retire_current()
		return
	if _same_directive(_directive, directive):
		return
	retire_current()
	_directive = directive
	_apply_directive(directive)


func _apply_directive(directive: RocoEdgeCombatMusicDirective) -> void:
	var kind := directive.kind()
	if kind == RocoEdgeCombatMusicDirective.STOP:
		_stop_player()
		_retire_owner(directive.owner())
		_request_result = null
		return
	if _is_muted():
		_stop_player()
		_retire_owner(directive.owner())
		_request_result = null
		return
	var custom := _custom_stream()
	if custom != null and kind in [RocoEdgeCombatMusicDirective.PLAY, RocoEdgeCombatMusicDirective.UNAVAILABLE]:
		_retire_owner(directive.owner())
		_request_result = null
		if _player != null and (_player.stream != custom or not _player.playing):
			_player.stop()
			_player.stream = custom
			_player.play()
		_playing_custom = true
		return
	if _playing_custom:
		_stop_player()
	if kind == RocoEdgeCombatMusicDirective.UNAVAILABLE:
		_stop_player()
		_retire_owner(directive.owner())
		_request_result = null
		return
	if kind != RocoEdgeCombatMusicDirective.PLAY:
		_stop_player()
		_retire_owner(directive.owner())
		_request_result = null
		if _diagnostics != null:
			_diagnostics.write(RocoEdgeRuntimeLogLevel.WARN, "combat_music_directive_unsupported", "kind=%d" % kind)
		return
	var cue: RocoEdgeCombatMusicCue = directive.cue()
	if cue == null:
		_stop_player()
		_retire_owner(directive.owner())
		_request_result = null
		if _diagnostics != null:
			_diagnostics.write(RocoEdgeRuntimeLogLevel.WARN, "combat_music_directive_missing_cue", "play directive had no cue")
		return
	if _host == null or _request_result != null:
		return
	var request_result: RocoEdgeCombatMusicRequestResult = _host.request_combat_music(directive.owner(), cue)
	_request_result = request_result
	if request_result == null:
		if _diagnostics != null:
			_diagnostics.write(RocoEdgeRuntimeLogLevel.WARN, "combat_music_request_missing_result", "request returned no typed result")
		return
	if request_result.status() in [RocoEdgeCombatMusicRequestResult.ACCEPTED, RocoEdgeCombatMusicRequestResult.ALREADY_ACCEPTED]:
		if request_result.request_id() == null and _diagnostics != null:
			_diagnostics.write(RocoEdgeRuntimeLogLevel.ERROR, "combat_music_request_missing_id", "accepted request had no id")
		return
	if request_result.status() == RocoEdgeCombatMusicRequestResult.UNSUPPORTED and _diagnostics != null:
		_diagnostics.write(RocoEdgeRuntimeLogLevel.WARN, "combat_music_request_unsupported", "cue=%d" % cue.kind())


func _stop_player() -> void:
	if _player != null:
		_player.stop()
		_player.stream = null
	_playing_custom = false


func _is_muted() -> bool:
	return _preference != null and _preference.muted()


func _custom_stream() -> AudioStream:
	if _preference == null or _preference.kind() != RocoEdgeCombatMusicPreference.CUSTOM:
		return null
	return _preference.stream()


func retire_current() -> void:
	_stop_player()
	if _directive != null:
		_retire_owner(_directive.owner())
	_directive = null
	_request_result = null


func on_ready(
	request_id: int,
	owner: RocoEdgeCombatMusicOwner,
	cue: RocoEdgeCombatMusicCue,
	stream: AudioStreamMP3,
) -> void:
	if not _is_visible.is_valid() or not bool(_is_visible.call()):
		retire_current()
		_retire_owner(owner)
		return
	if _is_muted() or _custom_stream() != null:
		_retire_owner(owner)
		return
	if _directive == null or _request_result == null:
		return
	if _directive.kind() != RocoEdgeCombatMusicDirective.PLAY:
		return
	var expected_request_id: RocoEdgeCombatOptionalNumber = _request_result.request_id()
	if expected_request_id == null or expected_request_id.value() != request_id:
		return
	var expected_cue := _directive.cue()
	if expected_cue == null or not _directive.owner().same_owner(owner) or expected_cue.kind() != cue.kind():
		return
	_playing_custom = false
	if _player != null:
		_player.stream = stream
		_player.play()


func on_failed(
	request_id: int,
	owner: RocoEdgeCombatMusicOwner,
	cue: RocoEdgeCombatMusicCue,
	error: RocoEdgeRuntimeError,
) -> void:
	if _directive == null or _request_result == null:
		return
	var expected_request_id: RocoEdgeCombatOptionalNumber = _request_result.request_id()
	if expected_request_id == null or expected_request_id.value() != request_id:
		return
	var expected_cue := _directive.cue()
	if expected_cue == null or not _directive.owner().same_owner(owner) or expected_cue.kind() != cue.kind():
		return
	if _diagnostics != null:
		_diagnostics.write(RocoEdgeRuntimeLogLevel.WARN, "combat_music_load_failed", "code=%s message=%s" % [error.code(), error.message()])


func _same_directive(left: RocoEdgeCombatMusicDirective, right: RocoEdgeCombatMusicDirective) -> bool:
	if left == null or right == null or left.kind() != right.kind():
		return left == null and right == null
	if not left.owner().same_owner(right.owner()):
		return false
	var left_cue: RocoEdgeCombatMusicCue = left.cue()
	var right_cue: RocoEdgeCombatMusicCue = right.cue()
	if left_cue == null or right_cue == null:
		return left_cue == null and right_cue == null
	return left_cue.kind() == right_cue.kind()


func _retire_owner(owner: RocoEdgeCombatMusicOwner) -> void:
	if is_instance_valid(_host) and is_instance_valid(owner):
		_host.retire_combat_music(owner)
