extends RefCounted
class_name RocoEdgeCombatGafSourceContract

## Owns one battle's compressed-source prefetch and the host asset lease. The
## facade keeps every signal, public method name and host signal connection;
## this collaborator only starts/stops work and reports the typed state.

var _host: Variant = null
var _deadline: Timer = null
var _emit_settled := Callable()
var _emit_progress := Callable()
var _warm_request := -1
var _warm_roster: RocoEdgeCombatRosterSources
var _started := false
var _completed := true
var _error := ""
var _battle_lease_active := false
var _last_progress_signature := ""

## The facade wires the scene-owned deadline timer and its synchronous signal
## emitters once during _ready; the host is updated on every bind.
func wire(deadline: Timer, emit_settled: Callable, emit_progress: Callable) -> void:
	_deadline = deadline
	_emit_settled = emit_settled
	_emit_progress = emit_progress

func set_host(host: Variant) -> void:
	_host = host

func begin_battle_lease() -> void:
	if _battle_lease_active or _host == null: return
	if not _host.has_method("begin_combat_asset_lease"): return
	if _host.begin_combat_asset_lease(): _battle_lease_active = true

func end_battle_lease() -> void:
	if not _battle_lease_active: return
	_battle_lease_active = false
	if _host != null and _host.has_method("end_combat_asset_lease"):
		_host.end_combat_asset_lease()

## Only compressed roster sources are prefetched. Actual plan dependencies
## retain exclusive ownership of decoded pixels, upload and retention priority.
func warm_roster_sources(roster: RocoEdgeCombatRosterSources) -> void:
	if _started: return
	if _host == null or not _host.has_method("warm_combat_sources"): return
	_started = true
	_completed = false
	_error = ""
	_last_progress_signature = ""
	_warm_roster = roster
	_deadline.start()
	try_warm()

func try_warm() -> void:
	if _warm_roster == null or _warm_request > 0 or _host == null: return
	if not _host.has_method("can_warm_combat_sources"):
		_warm_roster = null
		_settle_contract("")
		return
	if not _host.can_warm_combat_sources(): return
	var request_id: int = _host.allocate_asset_request_id()
	_warm_request = request_id
	if _host.warm_combat_sources(request_id, _warm_roster):
		_warm_roster = null
		return
	_warm_request = -1
	# Capacity can change between the admission check and the call. Retain the
	# typed intent for the next slot-available wake; only a rejection while
	# admission is still open is permanent for this generation.
	if _host.can_warm_combat_sources():
		_warm_roster = null
		_settle_contract("战斗源预取请求被拒绝。")

func on_deadline() -> void:
	if not _started or _completed: return
	var request := _warm_request
	_warm_request = -1
	_warm_roster = null
	if request > 0 and _host != null:
		_host.cancel_asset_request(request)
	_settle_contract("战斗源预取超时。")

func on_settled(request_id: int) -> void:
	_settle_warm(request_id, "")

func on_failed(request_id: int, error: String) -> void:
	_settle_warm(request_id, error)

func on_progress(request_id: int, progress: RocoEdgeCombatSourceProgress) -> void:
	if request_id != _warm_request: return
	# Restart the outer stall deadline only when a typed progress snapshot
	# actually advances; duplicate or null updates cannot extend it forever.
	if progress != null:
		var signature := "%d:%d:%d:%d:%d:%d:%d:%d" % [
			progress.phase(),
			progress.required_ready_count(),
			progress.required_failed_count(),
			progress.optional_ready_count(),
			progress.optional_failed_count(),
			progress.downloading_models(),
			progress.parsing(),
			progress.downloading_atlases(),
		]
		if signature != _last_progress_signature:
			_last_progress_signature = signature
			_deadline.start()
	_emit_progress.call(progress)

func _settle_warm(request_id: int, error: String) -> void:
	if request_id != _warm_request: return
	_warm_request = -1
	_settle_contract(error)

func _settle_contract(error: String) -> void:
	if _completed: return
	_completed = true
	_error = error
	_deadline.stop()
	if not error.is_empty():
		push_warning("Combat compressed-source lookahead: " + error)
	_emit_settled.call(error)

## Full teardown keeps the facade's existing order: stop the deadline, settle
## the outstanding contract, then release the host request it owned.
func cancel() -> void:
	_deadline.stop()
	if not _completed:
		_completed = true
		_error = "战斗源预取已取消"
		_emit_settled.call(_error)
	_started = false
	_warm_roster = null
	_last_progress_signature = ""
	var request := _warm_request
	_warm_request = -1
	if request > 0 and _host != null: _host.cancel_asset_request(request)

func is_started() -> bool:
	return _started

func is_completed() -> bool:
	return _completed

func error() -> String:
	return _error
