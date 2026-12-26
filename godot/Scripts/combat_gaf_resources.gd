extends Node
class_name RocoEdgeCombatGafResources

# Resource ownership is separate from presentation execution. No animation clocks.
signal bundle_request_settled(request_id: int)
signal texture_upload_settled(bundle: Object)
signal source_contract_settled(error: String)
signal source_contract_progress(progress: RocoEdgeCombatSourceProgress)
const LOAD_TIMEOUT_MSEC := 60000
const MAX_BUNDLE_CACHE_ENTRIES := 64
const MAX_BUNDLE_CACHE_BYTES := 1073741824
const MAX_WARM_REQUESTS := 8
const MAX_DEFERRED_OPTIONAL_WARMS := MAX_BUNDLE_CACHE_ENTRIES
const SHARED_EFFECTS_PATH := RocoEdgeCombatGafResourceTypes.SHARED_EFFECTS_PATH
enum WarmAdmission { ACCEPTED, ALREADY_SATISFIED, BUSY, REJECTED }
const TEXTURE_TIMER_CAPACITY_ERROR := "场景预置的纹理准备计时器容量不足"
const MAX_REPLAY_WARM_INTENTS := 128
var _host: Variant = null
var _binding := preload("res://Scripts/media_result_binding.gd").new()
# Resource-cache epoch. Reset and host rebind invalidate prepared loads and
# active metadata tokens; the presenter's playback epoch changes per
# presentation and must not cancel the warm cache.
var _generation := 0
var _source_contract := RocoEdgeCombatGafSourceContract.new()
var _request_ledger := RocoEdgeCombatGafRequestLedger.new()
var _texture_timers: Array[Timer] = []

@onready var _source_contract_deadline: Timer = $SourceContractDeadline

# One delivery for the next selected actor may outlive optional cache refusal.
# It belongs to the committed plan, is counted by the Native media lease, and
# is released on the actual pet read, plan replacement, reset or host teardown.
# Remaining selected keys are metadata only; this is not another bundle cache.
var _committed_pet_forecast: RocoEdgeCombatResourceForecast
var _committed_pet_queue: Array[String] = []

func commit_plan_pet_preparation(forecast: RocoEdgeCombatResourceForecast) -> void:
	if forecast == null:
		push_error("Cannot commit pet preparation without a typed resource forecast")
		return
	if _committed_pet_forecast != null and _committed_pet_forecast.same_plan(forecast): return
	var ids := forecast.upcoming_pet_asset_ids()
	if ids.size() > MAX_DEFERRED_OPTIONAL_WARMS:
		push_error("Committed pet preparation exceeds the bounded plan intent capacity")
		return
	var next_keys: Array[String] = []
	for id: int in ids:
		if id <= 0:
			push_error("Committed pet preparation contains an invalid asset id")
			return
		var key := _pet_key(id, RocoEdgeGafBundle.PET_COMBAT)
		if not next_keys.has(key): next_keys.append(key)
	var previous_key: String = _committed_pet_queue.front() if not _committed_pet_queue.is_empty() else ""
	var next_key: String = next_keys.front() if not next_keys.is_empty() else ""
	if previous_key != next_key: _release_committed_pet_consumer()
	_committed_pet_forecast = forecast
	_committed_pet_queue = next_keys
	if not _committed_pet_queue.is_empty():
		_join_committed_pet_consumer(_request_ledger.load(_committed_pet_queue.front()))

func _join_committed_pet_consumer(load: RocoEdgeCombatGafResourceTypes.ResourceLoad) -> void:
	if load == null or load.committed_pet_consumer or _committed_pet_queue.is_empty(): return
	if load.key != _committed_pet_queue.front(): return
	_request_ledger.mark_committed_consumer(load)

func retire_plan_pet_preparation(forecast: RocoEdgeCombatResourceForecast) -> void:
	if forecast == null or _committed_pet_forecast == null or not _committed_pet_forecast.same_plan(forecast): return
	_release_committed_pet_consumer()
	_committed_pet_queue.clear()
	_committed_pet_forecast = null

func _release_committed_pet_consumer() -> void:
	if _committed_pet_queue.is_empty(): return
	var load: RocoEdgeCombatGafResourceTypes.ResourceLoad = _request_ledger.load(_committed_pet_queue.front())
	if load == null or not load.committed_pet_consumer: return
	_request_ledger.drop_committed_consumer(load)
	_request_ledger.erase_settled_load_if_idle(load)

func _consume_committed_pet_preparation(key: String) -> void:
	if _committed_pet_queue.is_empty() or key != _committed_pet_queue.front(): return
	_release_committed_pet_consumer()
	_committed_pet_queue.pop_front()
	if not _committed_pet_queue.is_empty():
		_join_committed_pet_consumer(_request_ledger.load(_committed_pet_queue.front()))
	_pump_warm_requests()

var _texture_uploader := RocoEdgeCombatGafTextureUploader.new()
var _warm_planner := RocoEdgeCombatGafWarmPlanner.new()
var _preparation_owner: RocoEdgeGafPreparation
var _admitted_preparation_aliases: Array[String] = []
var _active_bindings := RocoEdgeCombatGafActiveBindings.new()
var _shared_effect_warm_pending := false
var _shared_effect_warm_failed_generation := -1
var _shared_effect_warm_join: RocoEdgeCombatGafResourceTypes.SharedEffectWarmJoin = null
var _pumping_warm_requests := false
var _cache_store := RocoEdgeCombatGafCacheStore.new()

func _ready() -> void:
	_binding.discarded.connect(_media_result_discarded)
	_binding.capacity_changed.connect(_pump_warm_requests)
	var request_timers: Array[Timer] = []
	for node in $RequestTimers.get_children(): request_timers.append(node as Timer)
	_request_ledger.wire_timers(request_timers, LOAD_TIMEOUT_MSEC)
	_request_ledger.wire_callbacks(_cancel_host_bundle_request, _finish_bundle_request)
	_warm_planner.wire_admission(
		_is_bundle_key_active,
		_bundle_has,
		_request_ledger.is_warming,
		_request_ledger.has_load,
		MAX_DEFERRED_OPTIONAL_WARMS
	)
	for node in $TextureTimers.get_children(): _texture_timers.append(node as Timer)
	_texture_uploader.wire(self, _texture_timers, _current_generation, _evict_failed_bundle, _emit_texture_upload_settled, LOAD_TIMEOUT_MSEC)
	_source_contract.wire(_source_contract_deadline, _emit_source_contract_settled, _emit_source_contract_progress)
	_source_contract_deadline.timeout.connect(_source_contract.on_deadline)
	texture_upload_settled.connect(_on_texture_upload_settled)

func bind(host: Variant) -> void:
	# A repeated surface bind must preserve the queued terminal delivery.
	if _host == host: return
	reset(false)
	_release_preparation_owner()
	_binding.disconnect_all()
	_host = host
	_source_contract.set_host(host)
	_texture_uploader.set_host(host)
	if host != null:
		_binding.connect_to(host, &"gaf_bundle_ready", _on_gaf_bundle_ready.bind(host), CONNECT_DEFERRED)
		_binding.connect_to(host, &"gaf_bundle_failed", _on_gaf_bundle_failed.bind(host), CONNECT_DEFERRED)
		_binding.connect_to(host, &"asset_request_slot_available", _pump_warm_requests, CONNECT_DEFERRED)
		if host.has_method("warm_combat_sources"):
			_binding.connect_to(host, &"asset_cached", _source_warm_settled, CONNECT_DEFERRED)
			if host.has_signal("asset_cache_failed"):
				_binding.connect_to(host, &"asset_cache_failed", _source_warm_failed, CONNECT_DEFERRED)
			if host.has_signal("combat_source_progress"):
				_binding.connect_to(host, &"combat_source_progress", _on_source_contract_progress, CONNECT_DEFERRED)

func presentation_epoch() -> int:
	return int(_host.presentation_epoch()) if is_instance_valid(_host) and _host.has_method("presentation_epoch") else 0


func _media_result_discarded(request_id: int) -> void:
	# The guarded relay discarded the old view's payload. Retire any
	# surviving claim now, without waiting for a 60/65 second deadline.
	if request_id <= 0: return
	var message := "战斗视图已切换，旧资源请求已取消。"
	if _request_ledger.has_pending(request_id):
		var result := RocoEdgeCombatGafResourceTypes.BundleRequestResult.new(null, message)
		result.cancelled = true
		_finish_bundle_request(request_id, result)
	else:
		_source_contract.on_failed(request_id, message)


## Verified battle content must not revalidate on the five-minute wall clock.
## The host owns the shared cache; the source contract scopes one lease to the
## current battle and ends it when the presenter resets or the host unbinds.
func begin_battle_lease() -> void:
	_source_contract.begin_battle_lease()

func end_battle_lease() -> void:
	_source_contract.end_battle_lease()

## Only compressed roster sources are prefetched. Actual plan dependencies
## retain exclusive ownership of decoded pixels, upload and retention priority.
func warm_roster_sources(roster: RocoEdgeCombatRosterSources) -> void:
	_source_contract.warm_roster_sources(roster)

## Required battle source contract. Readiness must not pass until the whole
## possible roster/model/skill-effect source set has been fetched and verified.
func await_source_contract() -> String:
	if not _source_contract.is_started(): return ""
	if not _source_contract.is_completed():
		await source_contract_settled
	return _source_contract.error()

func _source_warm_settled(request_id: int, _path: String) -> void:
	_source_contract.on_settled(request_id)

func _source_warm_failed(request_id: int, _path: String, error: RocoEdgeRuntimeError) -> void:
	_source_contract.on_failed(request_id, error.message())

func _on_source_contract_progress(
	request_id: int,
	progress: RocoEdgeCombatSourceProgress
) -> void:
	_source_contract.on_progress(request_id, progress)

func _emit_source_contract_settled(error: String) -> void:
	source_contract_settled.emit(error)

func _emit_source_contract_progress(progress: RocoEdgeCombatSourceProgress) -> void:
	source_contract_progress.emit(progress)

## Resource-key projection owned by this adapter; callers never reconstruct pet aliases.
func pet_bundle_key(asset_id: int, preparation: int = RocoEdgeGafBundle.PET_COMBAT) -> String:
	if asset_id <= 0: return ""
	if preparation not in [
		RocoEdgeGafBundle.PET_COMBAT,
		RocoEdgeGafBundle.PET_OPENING,
		RocoEdgeGafBundle.PET_SWITCH,
		RocoEdgeGafBundle.PET_IDLE,
	]:
		push_error("Cannot project an unknown pet GAF preparation scope")
		return ""
	return _pet_key(asset_id, preparation)

## Resource-owned projection for a shared typed ball asset ID.
func ball_bundle_key(asset_id: int) -> String:
	if asset_id <= 0:
		push_error("Cannot project an invalid combat ball GAF asset id")
		return ""
	return _ball_path(asset_id)

## Metadata only: this records an already-initialized authored player binding, not a bundle.
func bind_active_bundle_key(owner_id: int, key: String, bundle: Object = null) -> int:
	if owner_id <= 0 or key.is_empty() or key.length() > 512:
		push_error("Cannot register an invalid active GAF bundle binding")
		return 0
	var token := _active_bindings.bind(owner_id, key, _generation, bundle)
	if token < 0:
		push_error("Authored player already owns a different active GAF bundle key")
		return 0
	if token == 0:
		push_warning("Active GAF bundle metadata is temporarily full")
		return 0
	return token

## Returns true only when the last current-generation player released this key.
func unbind_active_bundle_key(owner_id: int, key: String, token: int) -> bool:
	return _active_bindings.unbind(owner_id, key, token, _generation)

## Read-only ownership query for the presentation side; empty when unbound.
func active_binding_key(owner_id: int) -> String:
	return _active_bindings.key_for(owner_id)

## Release the binding one player owns, returning its key only when this was
## the last current-generation owner.
func unbind_active_bundle_owner(owner_id: int) -> String:
	return _active_bindings.unbind_owner(owner_id, _generation)

func _is_bundle_key_active(key: String) -> bool:
	return _active_bindings.is_key_active(key)

## Returns an active player's bundle only while that player still strongly owns it.
func _active_bundle_for_key(key: String, generation: int) -> Object:
	if generation != _generation or key.is_empty(): return null
	return _active_bindings.bundle_for_key(key, generation)

## Best-effort admission of a required bundle after the old horizon has retired.
## The decoded object is only a call argument; rejection never stores a side copy.
func retain_active_bundle_if_possible(owner_id: int, key: String, token: int, bundle: Object) -> bool:
	if (
		not _active_bindings.matches(owner_id, key, token, _generation)
		or bundle == null
		or not _warm_planner.needs_active_bundle(key)
	):
		return false
	if _bundle_has(key):
		_warm_planner.erase_cache_blocked(key)
		return true
	if not _cache_bundle(key, bundle, true): return false
	_warm_planner.erase_cache_blocked(key)
	_warm_planner.erase_terminal_failure(key)
	_refresh_preparation_horizon()
	return true

func _ensure_preparation_owner() -> bool:
	if _host == null or not is_instance_valid(_host) or not _shared_cache() or not _host.has_method("open_gaf_preparation"):
		return false
	if _preparation_owner != null:
		var existing_status: int = _preparation_owner.status()
		if existing_status == RocoEdgeGafPreparation.ADMITTED:
			return true
		if existing_status == RocoEdgeGafPreparation.BUSY:
			push_warning("GAF preparation owner is temporarily busy; the previous horizon remains in effect")
		elif existing_status == RocoEdgeGafPreparation.EXPIRED:
			push_warning("GAF preparation owner expired; reopening it before applying the next horizon")
		else:
			push_error("GAF preparation owner returned an invalid status")
		_preparation_owner.release()
		_preparation_owner = null
	var opened: Variant = _host.open_gaf_preparation() # dynamic: optional typed RuntimeHost capability.
	if not opened is RocoEdgeGafPreparation:
		push_error("RuntimeHost returned an invalid GAF preparation owner")
		return false
	var candidate: RocoEdgeGafPreparation = opened as RocoEdgeGafPreparation
	var opened_status: int = candidate.status()
	if opened_status == RocoEdgeGafPreparation.ADMITTED:
		_preparation_owner = candidate
		return true
	if opened_status == RocoEdgeGafPreparation.BUSY:
		push_warning("GAF preparation owner capacity is busy; no new horizon was applied")
	elif opened_status == RocoEdgeGafPreparation.EXPIRED:
		push_warning("RuntimeHost returned an expired GAF preparation owner")
	else:
		push_error("RuntimeHost rejected the GAF preparation owner as invalid")
	candidate.release()
	return false

func _clear_preparation_horizon() -> void:
	if _preparation_owner == null: return
	var owner_status: int = _preparation_owner.status()
	if owner_status == RocoEdgeGafPreparation.ADMITTED:
		var clear_status: int = _preparation_owner.replace_horizon(PackedStringArray())
		if clear_status == RocoEdgeGafPreparation.ADMITTED:
			_admitted_preparation_aliases.clear()
		else:
			push_warning("GAF preparation horizon could not be cleared before reset (status=%d)" % clear_status)
	elif owner_status == RocoEdgeGafPreparation.EXPIRED:
		return
	else:
		push_warning("GAF preparation owner is busy while clearing its horizon (status=%d)" % owner_status)

func _release_preparation_owner() -> void:
	_clear_preparation_horizon()
	if _preparation_owner != null:
		_preparation_owner.release()
		_preparation_owner = null
	_admitted_preparation_aliases.clear()

## Opening actors are loaded by required reads. This horizon protects those
## aliases and warms the public shared effects bundle without starting pet full
## optional work ahead of the opening preparation owner.
func begin_opening_preparation(
	pet_asset_ids: Array[int],
	shared_resources: RocoEdgeCombatSharedResourcePreparation = null
) -> void:
	begin_battle_lease()
	var actual_ids: Array[int] = []
	for asset_id: int in pet_asset_ids:
		if asset_id <= 0:
			push_error("Opening GAF preparation contained invalid pet asset id %d" % asset_id)
			return
		if not actual_ids.has(asset_id): actual_ids.append(asset_id)
	if not _common_ball_source_is_valid(shared_resources): return
	var common_intent := _common_ball_intent_from(shared_resources)
	_warm_planner.set_common_ball_intent(common_intent)
	_warm_planner.set_opening_common_ball_active(common_intent != null)
	_warm_planner.set_applied_forecast(null)
	_warm_planner.apply_plan([], actual_ids, [], [], [], [], true)
	_warm_planner.clear_warm_queues()
	_warm_planner.clear_cache_blocked()
	_warm_planner.clear_terminal_failures()
	_warm_planner.clear_renderer_rejected()
	_rebuild_plan_warm_queues()
	_refresh_preparation_horizon()
	_request_shared_effect_warm(_generation)
	_pump_warm_requests()

## End the opening-only retention hint after the caller's existing readiness wait.
## The common ball stays an optional warm intent and can be evicted normally afterwards.
func finish_opening_preparation() -> void:
	if not _warm_planner.opening_common_ball_active(): return
	_warm_planner.set_opening_common_ball_active(false)
	_refresh_preparation_horizon()
	_ensure_common_ball_optional_warm()
	_pump_warm_requests()

## Evict a decoded pet bundle whose renderer initialization was rejected so
## later rounds do not immediately re-hit or re-warm the same unusable entry.
func evict_rejected_pet_bundle(asset_id: int, preparation := RocoEdgeGafBundle.PET_COMBAT) -> void:
	if asset_id <= 0:
		return
	var key := _pet_key(asset_id, preparation)
	if _bundle_has(key):
		_erase_bundle(key)
	_warm_planner.reject_pet(asset_id, preparation)

func is_pet_bundle_renderer_rejected(asset_id: int, preparation := RocoEdgeGafBundle.PET_COMBAT) -> bool:
	return asset_id > 0 and _warm_planner.is_renderer_rejected(_pet_key(asset_id, preparation))

func clear_rejected_pet_bundles() -> void:
	_warm_planner.clear_renderer_rejected()

## Evict a decoded effect bundle whose renderer playback was rejected so later
## cues request the host's zero-network fallback path instead of reusing it.
func evict_rejected_effect_bundle(path: String) -> void:
	if path.is_empty():
		return
	if _bundle_has(path):
		_erase_bundle(path)
	_warm_planner.reject_resource_key(path)
	if path == SHARED_EFFECTS_PATH:
		_fail_shared_effect_warm(_generation)

func is_effect_bundle_renderer_rejected(path: String) -> bool:
	return not path.is_empty() and _warm_planner.is_renderer_rejected(path)

## The stage owns actor visibility/lifecycle. This method only releases a
## retired asset's future preparation intent after its media owner is hidden.
func retire_current_pet(asset_id: int) -> void:
	if asset_id <= 0:
		push_error("Cannot retire an invalid GAF pet asset id")
		return
	if _is_bundle_key_active(_pet_key(asset_id, RocoEdgeGafBundle.PET_COMBAT)):
		return
	if not _warm_planner.retire_pet(asset_id):
		return
	_warm_planner.prune_terminal_failures()
	_refresh_preparation_horizon()
	_pump_warm_requests()

func _refresh_preparation_horizon() -> void:
	if (
		_preparation_owner == null
		and _warm_planner.horizon_empty()
		and _warm_planner.skill_ids_empty()
		and _warm_planner.ball_ids_empty()
		and not _warm_planner.includes_shared_effects()
		and not _warm_planner.opening_common_ball_active()
	):
		return
	if not _ensure_preparation_owner():
		return
	var aliases: Array[String] = []
	for id: int in _warm_planner.horizon_pet_ids():
		var full_key := _pet_key(id, RocoEdgeGafBundle.PET_COMBAT)
		_append_preparation_alias(aliases, full_key)
	for id: int in _warm_planner.skill_ids():
		var skill_path := _skill_path(id)
		if _effect_is_future(skill_path): _append_preparation_alias(aliases, skill_path)
	for id: int in _warm_planner.ball_ids():
		var ball_path := _ball_path(id)
		if _effect_is_future(ball_path): _append_preparation_alias(aliases, ball_path)
	var common_intent := _warm_planner.common_ball_intent()
	if _warm_planner.opening_common_ball_active() and common_intent != null:
		_append_preparation_alias(aliases, common_intent.key)
	if _warm_planner.includes_shared_effects(): _append_preparation_alias(aliases, SHARED_EFFECTS_PATH)
	if not aliases.is_empty() and aliases == _admitted_preparation_aliases:
		return
	var requested := PackedStringArray(aliases)
	var status: int = _preparation_owner.replace_horizon(requested)
	if status == RocoEdgeGafPreparation.ADMITTED:
		_record_admitted_preparation_horizon(aliases)
		return
	if status == RocoEdgeGafPreparation.BUSY:
		push_warning("GAF preparation horizon is over capacity; the previous horizon remains active")
	elif status == RocoEdgeGafPreparation.EXPIRED:
		_preparation_owner.release()
		_preparation_owner = null
		if _ensure_preparation_owner():
			var retry_status: int = _preparation_owner.replace_horizon(requested)
			if retry_status == RocoEdgeGafPreparation.ADMITTED:
				_record_admitted_preparation_horizon(aliases)
			else:
				push_warning("Reopened GAF preparation owner did not admit the requested horizon (status=%d)" % retry_status)
	else:
		push_error("GAF preparation owner rejected an invalid horizon")

func _append_preparation_alias(aliases: Array[String], resource_key: String) -> void:
	var alias := "combat:" + resource_key
	if not aliases.has(alias): aliases.append(alias)

func apply_effect_resource_horizon(horizon: RocoEdgeCombatPlaybackEffectResources) -> void:
	var skills: Array[String] = []
	var balls: Array[String] = []
	if horizon != null:
		for id: int in horizon.skill_asset_ids(): skills.append(_skill_path(id))
		for id: int in horizon.ball_asset_ids(): balls.append(_ball_path(id))
	if not _warm_planner.set_effect_horizon(horizon != null, skills, balls): return
	_warm_planner.prune_plan_queues()
	_warm_planner.prune_cache_blocked()
	_refresh_preparation_horizon()
	_pump_warm_requests()

func _effect_is_future(key: String) -> bool:
	return _warm_planner.is_effect_future(key)

func _record_admitted_preparation_horizon(aliases: Array[String]) -> void:
	var released_alias := false
	for previous_alias: String in _admitted_preparation_aliases:
		if not aliases.has(previous_alias):
			released_alias = true
	_admitted_preparation_aliases = aliases.duplicate()
	if released_alias: _retry_cache_blocked_intents()

func _exit_tree() -> void:
	bind(null)

func reset(keep_cache := true, keep_battle_lease := false) -> void:
	# Replay seeks re-present the same battle and must not release/revalidate
	# the host's required GAF; only a full teardown ends the lease here.
	if not keep_battle_lease:
		_source_contract.end_battle_lease()
	_source_contract.cancel()
	_clear_preparation_horizon()
	_release_committed_pet_consumer()
	_committed_pet_queue.clear()
	_committed_pet_forecast = null
	_generation += 1
	_active_bindings.clear()
	_warm_planner.reset()
	_shared_effect_warm_pending = false
	_shared_effect_warm_failed_generation = -1
	_shared_effect_warm_join = null
	for pending: RocoEdgeCombatGafResourceTypes.PendingBundleRequest in _request_ledger.abort():
		var result := RocoEdgeCombatGafResourceTypes.BundleRequestResult.new(null, "请求已取消")
		result.cancelled = true
		_settle_finished_request(pending, result)
	var stopped := _request_ledger.take_warming_ids()
	for id: int in stopped: bundle_request_settled.emit(id)
	_texture_uploader.cancel_all("GAF 纹理准备已取消。")
	_request_ledger.clear_loads()
	# Completed immutable public assets survive battle handoff. Pending uploads
	# have been cancelled and must never be published as reusable ready bundles.
	for key: String in _cache_keys():
		var bundle: Object = _bundle_get(key)
		if not keep_cache or (bundle is RocoEdgeGafBundle and bundle.texture_upload_status() != RocoEdgeGafBundle.TEXTURES_READY):
			_erase_bundle(key)

func forecast(
	preloads: RocoEdgeCombatPresentationPreloads,
	prepare_base_combat_assets: bool = false,
	priority_combat_asset_ids: Array[int] = []
) -> void:
	# Legacy focused fixtures express a new explicit intent outside the typed
	# plan identity contract.
	_warm_planner.set_applied_forecast(null)
	if prepare_base_combat_assets:
		var legacy_skills := _positive_unique_ids(PackedInt64Array(preloads.skill_asset_ids()), "legacy skill candidate")
		_apply_plan_warm_intent(priority_combat_asset_ids, priority_combat_asset_ids, legacy_skills, [], true, true, priority_combat_asset_ids, [])
	_pump_warm_requests()

## Legacy category-priority surface for focused fixtures. Production calls
## forecast_ordered_plan() so the shared dependency order remains authoritative.
func forecast_plan(
	forecast: RocoEdgeCombatResourceForecast,
	priority_pet_ids: Array[int],
	prepare_full: bool = true
) -> void:
	if forecast == null:
		push_error("Typed combat resource forecast is required")
		return
	var applied := _warm_planner.applied_forecast()
	if (
		applied != null
		and applied.prepare_full == prepare_full
		and not applied.uses_ordered_intents
		and _same_common_ball_intent(applied.common_ball_intent, _warm_planner.common_ball_intent())
		and applied.priority_pet_ids == priority_pet_ids
		and applied.forecast.same_plan(forecast)
	):
		_ensure_common_ball_optional_warm()
		_refresh_preparation_horizon()
		_pump_warm_requests()
		return
	var raw_pet_ids := forecast.pet_asset_ids()
	var raw_current_pet_ids := forecast.current_pet_asset_ids()
	var raw_upcoming_pet_ids := forecast.upcoming_pet_asset_ids()
	var raw_skill_ids := forecast.skill_asset_ids()
	var raw_ball_ids := forecast.ball_asset_ids()
	if (
		not _asset_ids_are_positive(raw_pet_ids, "pet")
		or not _asset_ids_are_positive(raw_current_pet_ids, "current pet")
		or not _asset_ids_are_positive(raw_upcoming_pet_ids, "upcoming pet")
		or not _asset_ids_are_positive(raw_skill_ids, "skill effect")
		or not _asset_ids_are_positive(raw_ball_ids, "ball effect")
	):
		return
	var actual_pet_ids := _positive_unique_ids(raw_pet_ids, "pet")
	var current_pet_ids := _positive_unique_ids(raw_current_pet_ids, "current pet")
	var upcoming_pet_ids := _positive_unique_ids(raw_upcoming_pet_ids, "upcoming pet")
	var priorities: Array[int] = []
	for id: int in priority_pet_ids:
		if id <= 0 or not actual_pet_ids.has(id):
			push_error("Combat resource priority pet %d is absent from the typed forecast" % id)
			return
		if not priorities.has(id): priorities.append(id)
	var ordered_pet_ids: Array[int] = []
	if prepare_full:
		for id: int in priorities:
			ordered_pet_ids.append(id)
		for id: int in current_pet_ids:
			if not ordered_pet_ids.has(id): ordered_pet_ids.append(id)
		for id: int in actual_pet_ids:
			if not ordered_pet_ids.has(id): ordered_pet_ids.append(id)
	var skill_ids := _positive_unique_ids(raw_skill_ids, "skill effect")
	var ball_ids := _positive_unique_ids(raw_ball_ids, "ball effect")
	_warm_planner.set_applied_forecast(RocoEdgeCombatGafResourceTypes.AppliedForecast.new(forecast, prepare_full, priority_pet_ids, false, _warm_planner.common_ball_intent()))
	_apply_plan_warm_intent(
		ordered_pet_ids,
		priorities,
		skill_ids,
		ball_ids,
		forecast.include_shared_buff_effects(),
		prepare_full,
		actual_pet_ids,
		upcoming_pet_ids
	)

## Consume the shared runtime's ordered, typed dependency list for production
## optional warming. Category getters remain the authoritative allowlists; this
## list only interleaves the same selected keys in source order.
func forecast_ordered_plan(
	forecast: RocoEdgeCombatResourceForecast,
	prepare_full: bool = true
) -> void:
	if forecast == null:
		push_error("Typed combat resource forecast is required")
		return
	var shared_resources: RocoEdgeCombatSharedResourcePreparation = forecast.shared_resources()
	if not _common_ball_source_is_valid(shared_resources): return
	var common_ball_intent := _common_ball_intent_from(shared_resources)
	var applied := _warm_planner.applied_forecast()
	if (
		applied != null
		and applied.prepare_full == prepare_full
		and applied.uses_ordered_intents
		and _same_common_ball_intent(applied.common_ball_intent, common_ball_intent)
		and applied.forecast.same_plan(forecast)
	):
		_ensure_common_ball_optional_warm()
		_refresh_preparation_horizon()
		_pump_warm_requests()
		return
	var raw_pet_ids := forecast.pet_asset_ids()
	var raw_current_pet_ids := forecast.current_pet_asset_ids()
	var raw_upcoming_pet_ids := forecast.upcoming_pet_asset_ids()
	var raw_skill_ids := forecast.skill_asset_ids()
	var raw_ball_ids := forecast.ball_asset_ids()
	if (
		not _asset_ids_are_positive(raw_pet_ids, "pet")
		or not _asset_ids_are_positive(raw_current_pet_ids, "current pet")
		or not _asset_ids_are_positive(raw_upcoming_pet_ids, "upcoming pet")
		or not _asset_ids_are_positive(raw_skill_ids, "skill effect")
		or not _asset_ids_are_positive(raw_ball_ids, "ball effect")
	):
		return
	var actual_pet_ids := _positive_unique_ids(raw_pet_ids, "pet")
	var upcoming_pet_ids := _positive_unique_ids(raw_upcoming_pet_ids, "upcoming pet")
	var skill_ids := _positive_unique_ids(raw_skill_ids, "skill effect")
	var ball_ids := _positive_unique_ids(raw_ball_ids, "ball effect")
	var ordered_warm_keys: Array[String] = []
	var ordered_pet_ids: Array[int] = []
	var seen_pet_ids: Dictionary[int, bool] = {}
	var seen_skill_ids: Dictionary[int, bool] = {}
	var seen_ball_ids: Dictionary[int, bool] = {}
	for intent: RocoEdgeCombatResourceWarmIntent in forecast.ordered_intents():
		if intent == null:
			push_error("Typed combat resource forecast contained an empty ordered intent")
			return
		var asset_id: int = int(intent.asset_id())
		if asset_id <= 0:
			push_error("Typed ordered combat resource intent contained invalid asset id %d" % asset_id)
			return
		var key := ""
		var kind: int = int(intent.kind())
		match kind:
			RocoEdgeCombatResourceWarmIntent.CURRENT_STAGE_ACTOR, RocoEdgeCombatResourceWarmIntent.SWITCH_ACTOR, RocoEdgeCombatResourceWarmIntent.FORM_ACTOR:
				if not actual_pet_ids.has(asset_id):
					push_error("Typed ordered pet dependency %d is absent from category projection" % asset_id)
					return
				if seen_pet_ids.has(asset_id): continue
				seen_pet_ids[asset_id] = true
				key = _pet_key(asset_id, RocoEdgeGafBundle.PET_COMBAT)
				if prepare_full:
					ordered_pet_ids.append(asset_id)
					ordered_warm_keys.append(key)
			RocoEdgeCombatResourceWarmIntent.SKILL_EFFECT:
				if not skill_ids.has(asset_id):
					push_error("Typed ordered skill dependency %d is absent from category projection" % asset_id)
					return
				if seen_skill_ids.has(asset_id): continue
				seen_skill_ids[asset_id] = true
				key = _skill_path(asset_id)
				ordered_warm_keys.append(key)
			RocoEdgeCombatResourceWarmIntent.BALL_EFFECT:
				if not ball_ids.has(asset_id):
					push_error("Typed ordered ball dependency %d is absent from category projection" % asset_id)
					return
				if seen_ball_ids.has(asset_id): continue
				seen_ball_ids[asset_id] = true
				key = _ball_path(asset_id)
				ordered_warm_keys.append(key)
			_:
				push_error("Typed ordered combat resource intent has unknown kind %d" % kind)
				return
	if (
		seen_pet_ids.size() != actual_pet_ids.size()
		or seen_skill_ids.size() != skill_ids.size()
		or seen_ball_ids.size() != ball_ids.size()
	):
		push_error("Ordered combat resource intents disagree with typed category projections")
		return
	_warm_planner.set_common_ball_intent(common_ball_intent)
	_warm_planner.set_applied_forecast(RocoEdgeCombatGafResourceTypes.AppliedForecast.new(forecast, prepare_full, [], true, common_ball_intent))
	_apply_plan_warm_intent(
		ordered_pet_ids,
		[],
		skill_ids,
		ball_ids,
		forecast.include_shared_buff_effects(),
		prepare_full,
		actual_pet_ids,
		upcoming_pet_ids,
		ordered_warm_keys
	)
	_ensure_common_ball_optional_warm()

func _asset_ids_are_positive(values: PackedInt64Array, label: String) -> bool:
	for value: int in values:
		if value <= 0:
			push_error("Typed %s resource forecast contained invalid asset id %d" % [label, value])
			return false
	return true

func _positive_unique_ids(values: PackedInt64Array, label: String) -> Array[int]:
	var result: Array[int] = []
	for value: int in values:
		if value <= 0:
			push_error("Typed %s resource forecast contained invalid asset id %d" % [label, value])
			continue
		if not result.has(value): result.append(value)
	return result

func _common_ball_source_is_valid(shared_resources: RocoEdgeCombatSharedResourcePreparation) -> bool:
	if shared_resources == null: return true
	var asset_source: RocoEdgeCombatOptionalNumber = shared_resources.common_ball_effect_asset_id()
	if asset_source == null: return true
	var asset_id: int = int(asset_source.value())
	if asset_id <= 0:
		push_error("Typed shared common-ball asset id must be positive")
		return false
	return true

func _common_ball_intent_from(shared_resources: RocoEdgeCombatSharedResourcePreparation) -> RocoEdgeCombatGafResourceTypes.CommonBallWarmIntent:
	if shared_resources == null: return null
	var asset_source: RocoEdgeCombatOptionalNumber = shared_resources.common_ball_effect_asset_id()
	if asset_source == null: return null
	return RocoEdgeCombatGafResourceTypes.CommonBallWarmIntent.new(int(asset_source.value()))

func _same_common_ball_intent(left: RocoEdgeCombatGafResourceTypes.CommonBallWarmIntent, right: RocoEdgeCombatGafResourceTypes.CommonBallWarmIntent) -> bool:
	if left == null or right == null: return left == right
	return left.asset_id == right.asset_id

func _apply_plan_warm_intent(
	pet_ids: Array[int],
	priority_pet_ids: Array[int],
	skill_ids: Array[int],
	ball_ids: Array[int],
	include_shared_effects: bool,
	prepare_full: bool,
	horizon_pet_ids: Array[int],
	future_pet_ids: Array[int],
	ordered_warm_keys: Array[String] = []
) -> void:
	_warm_planner.clear_effect_horizon()
	var ordered_pets: Array[int] = []
	if prepare_full:
		for id: int in priority_pet_ids:
			if pet_ids.has(id) and not ordered_pets.has(id): ordered_pets.append(id)
		for id: int in pet_ids:
			if not ordered_pets.has(id): ordered_pets.append(id)
	_warm_planner.apply_plan(
		ordered_pets,
		horizon_pet_ids,
		future_pet_ids,
		skill_ids,
		ball_ids,
		ordered_warm_keys,
		include_shared_effects
	)
	_warm_planner.prune_terminal_failures()
	_warm_planner.prune_plan_queues()
	_rebuild_plan_warm_queues()
	_warm_planner.prune_cache_blocked()
	_refresh_preparation_horizon()
	if _warm_planner.includes_shared_effects():
		_request_shared_effect_warm(_generation)
	else:
		_shared_effect_warm_pending = false
	_pump_warm_requests()

func _skill_path(id: int) -> String:
	return RocoEdgeCombatGafResourceTypes.skill_path(id)

func _ball_path(id: int) -> String:
	return RocoEdgeCombatGafResourceTypes.ball_path(id)

func _rebuild_plan_warm_queues() -> void:
	_warm_planner.clear_warm_queues()
	if _warm_planner.terminal_failure_saturated(): return
	for key: String in _warm_planner.warm_key_order():
		if _is_bundle_key_active(key) or _bundle_has(key) or _request_ledger.is_warming(key) or _request_ledger.has_load(key) or _warm_planner.has_cache_blocked(key) or _warm_planner.has_terminal_failure(key) or _warm_planner.is_renderer_rejected(key):
			continue
		if not _queue_plan_warm_key(key):
			_warm_planner.record_overflow(key)

func _retry_cache_blocked_intents() -> void:
	for key: String in _warm_planner.cache_blocked_keys():
		if not _warm_planner.plan_allows_key(key):
			_warm_planner.erase_cache_blocked(key)
			continue
		if _is_bundle_key_active(key): continue
		if key == SHARED_EFFECTS_PATH and _shared_effect_warm_failed_generation == _generation:
			_warm_planner.erase_cache_blocked(key)
			continue
		if _queue_plan_warm_key(key):
			_warm_planner.erase_cache_blocked(key)
		else:
			_warm_planner.record_overflow(key)
	_ensure_common_ball_optional_warm()

## Keep the public common-ball asset warm only as bounded optional work. It is
## hard-reserved only while opening preparation is explicitly active or when a
## typed event independently includes the same asset as a ball dependency.
func _ensure_common_ball_optional_warm() -> void:
	var common_intent := _warm_planner.common_ball_intent()
	if common_intent == null or _host == null or not is_instance_valid(_host): return
	var key := common_intent.key
	if (
		_is_bundle_key_active(key)
		or _bundle_has(key)
		or _request_ledger.is_warming(key)
		or _request_ledger.has_load(key)
		or _warm_planner.has_cache_blocked(key)
		or _warm_planner.terminal_failure_saturated()
		or _warm_planner.has_terminal_failure(key)
	):
		return
	if not _warm_planner.has_warm_key_order(key): _warm_planner.append_warm_key_order(key)
	if _is_plan_warm_key_queued(key): return
	if not _queue_plan_warm_key(key): _warm_planner.record_overflow(key)

## `released_bound_resource` is true only when a player with an owned bundle
## binding released it. Empty scene slots may pump queued work but do not retry
## cache-refused keys. A new forecast alone does not prove cache capacity changed.
## `released_key` identifies the last active owner so a warm suppressed while
## bound can be re-enqueued after release, if the current plan still needs it.
func media_consumer_changed(released_bound_resource: bool = false, released_key: String = "") -> void:
	if _host == null or not is_instance_valid(_host): return
	_refresh_preparation_horizon()
	if released_bound_resource:
		_retry_cache_blocked_intents()
		if (
			not released_key.is_empty()
			and _warm_planner.plan_allows_key(released_key)
			and not _is_bundle_key_active(released_key)
			and not _warm_planner.has_cache_blocked(released_key)
		):
			if released_key == SHARED_EFFECTS_PATH:
				_shared_effect_warm_pending = true
			elif not _queue_plan_warm_key(released_key):
				_warm_planner.record_overflow(released_key)
	_promote_overflow_warm_intents()
	_pump_warm_requests()

func _queue_plan_warm_key(key: String) -> bool:
	if _is_bundle_key_active(key): return true
	if _warm_planner.terminal_failure_saturated() or _warm_planner.has_terminal_failure(key): return true
	if key == SHARED_EFFECTS_PATH:
		if not _warm_planner.includes_shared_effects(): return false
		_request_shared_effect_warm(_generation)
		return true
	var common_intent := _warm_planner.common_ball_intent()
	for id: int in _warm_planner.full_pet_ids():
		if key != _pet_key(id, RocoEdgeGafBundle.PET_COMBAT): continue
		if _warm_planner.has_queued_pet(id) or _warm_planner.pet_warming_key() == key or _request_ledger.is_warming(key) or _request_ledger.has_load(key) or _bundle_has(key): return true
		if not _warm_planner.queue_pet(id, 16): return false
		_warm_planner.append_warm_key_order(key)
		return true
	for id: int in _warm_planner.skill_ids():
		if key != _skill_path(id): continue
		if _request_ledger.is_warming(key) or _request_ledger.has_load(key) or _bundle_has(key) or _warm_planner.has_queued_skill(id): return true
		if not _warm_planner.queue_skill(id, MAX_BUNDLE_CACHE_ENTRIES): return false
		_warm_planner.append_warm_key_order(key)
		return true
	for id: int in _warm_planner.ball_ids():
		if key != _ball_path(id): continue
		if _request_ledger.is_warming(key) or _request_ledger.has_load(key) or _bundle_has(key) or _warm_planner.has_queued_ball(id): return true
		if not _warm_planner.queue_ball(id, MAX_BUNDLE_CACHE_ENTRIES): return false
		_warm_planner.append_warm_key_order(key)
		return true
	if common_intent != null and key == common_intent.key:
		var common_id := common_intent.asset_id
		if _request_ledger.is_warming(key) or _request_ledger.has_load(key) or _bundle_has(key) or _warm_planner.has_queued_ball(common_id): return true
		if not _warm_planner.queue_ball(common_id, MAX_BUNDLE_CACHE_ENTRIES): return false
		_warm_planner.append_warm_key_order(key)
		return true
	return false

func _is_plan_warm_key_queued(key: String) -> bool:
	if _warm_planner.has_overflow(key): return true
	for id: int in _warm_planner.pet_queue_ids():
		if key == _pet_key(id, RocoEdgeGafBundle.PET_COMBAT): return true
	for id: int in _warm_planner.skill_queue_ids():
		if key == _skill_path(id): return true
	for id: int in _warm_planner.ball_queue_ids():
		if key == _ball_path(id): return true
	return false

func _next_ordered_warm_key(allow_full_pet: bool) -> String:
	# The legacy fixture surface retains its category FIFO. Only a shared
	# ordered forecast defines the cross-category playback dependency order.
	var applied := _warm_planner.applied_forecast()
	if applied == null or not applied.uses_ordered_intents:
		for id: int in _warm_planner.pet_queue_ids():
			return _pet_key(id, RocoEdgeGafBundle.PET_COMBAT) if allow_full_pet else ""
		if _has_full_pet_warm_work(): return ""
		for id: int in _warm_planner.skill_queue_ids(): return _skill_path(id)
		for id: int in _warm_planner.ball_queue_ids(): return _ball_path(id)
		return ""
	for key: String in _warm_planner.warm_key_order():
		if not _is_plan_warm_key_queued(key): continue
		if RocoEdgeCombatGafResourceTypes.is_full_pet_key(key) and (not allow_full_pet or not _pet_is_at_committed_frontier(key)): return ""
		return key
	for id: int in _warm_planner.pet_queue_ids():
		if allow_full_pet and _pet_is_at_committed_frontier(_pet_key(id, RocoEdgeGafBundle.PET_COMBAT)): return _pet_key(id, RocoEdgeGafBundle.PET_COMBAT)
		return ""
	for id: int in _warm_planner.skill_queue_ids():
		return _skill_path(id)
	for id: int in _warm_planner.ball_queue_ids():
		return _ball_path(id)
	for key: String in _warm_planner.overflow_keys():
		if RocoEdgeCombatGafResourceTypes.is_full_pet_key(key) and (not allow_full_pet or not _pet_is_at_committed_frontier(key)): continue
		return key
	return ""

func _pet_is_at_committed_frontier(key: String) -> bool:
	if _committed_pet_queue.is_empty(): return true
	for id: int in _warm_planner.future_pet_ids():
		if key == _pet_key(id, RocoEdgeGafBundle.PET_COMBAT): return key == _committed_pet_queue.front()
	return true

func _remove_plan_warm_key(key: String) -> void:
	_warm_planner.erase_overflow(key)
	for id: int in _warm_planner.pet_queue_ids():
		if key == _pet_key(id, RocoEdgeGafBundle.PET_COMBAT):
			_warm_planner.erase_pet(id)
	for id: int in _warm_planner.skill_queue_ids():
		if key == _skill_path(id):
			_warm_planner.erase_skill(id)
	for id: int in _warm_planner.ball_queue_ids():
		if key == _ball_path(id):
			_warm_planner.erase_ball(id)

func _queued_pet_id(key: String) -> int:
	for id: int in _warm_planner.full_pet_ids():
		if key == _pet_key(id, RocoEdgeGafBundle.PET_COMBAT): return id
	for id: int in _warm_planner.pet_queue_ids():
		if key == _pet_key(id, RocoEdgeGafBundle.PET_COMBAT): return id
	return -1

func _queued_skill_id(key: String) -> int:
	for id: int in _warm_planner.skill_ids():
		if _skill_path(id) == key: return id
	for id: int in _warm_planner.skill_queue_ids():
		if key == _skill_path(id): return id
	return -1

func _queued_ball_id(key: String) -> int:
	for id: int in _warm_planner.ball_ids():
		if _ball_path(id) == key: return id
	for id: int in _warm_planner.ball_queue_ids():
		if key == _ball_path(id): return id
	var common_intent := _warm_planner.common_ball_intent()
	if common_intent != null and key == common_intent.key:
		return common_intent.asset_id
	return -1

func _promote_overflow_warm_intents() -> void:
	for key: String in _warm_planner.overflow_keys():
		if not _warm_planner.plan_allows_key(key):
			_warm_planner.erase_overflow(key)
			continue
		if _queue_plan_warm_key(key):
			_warm_planner.erase_overflow(key)
			_warm_planner.erase_cache_blocked(key)

# Returns a decoded bundle object on success or a String error message.
func pet(id: int, preparation := RocoEdgeGafBundle.PET_COMBAT) -> Variant:
	return await _load_pet_bundle(id, preparation, _generation)

func warm_combat_pet(id: int) -> void:
	if RocoEdgeDeviceProfile.is_low_ram_mobile(): return
	if _warm_planner.allowlist_active() and not _warm_planner.allowlist_has(id): return
	_enqueue_combat_pet_warm(id)
	_pump_warm_requests()

func _enqueue_combat_pet_warm(id: int) -> void:
	var key := _pet_key(id, RocoEdgeGafBundle.PET_COMBAT)
	if _is_bundle_key_active(key) or _bundle_has(key) or _request_ledger.is_warming(key) or _request_ledger.has_load(key) or _warm_planner.has_cache_blocked(key) or _warm_planner.terminal_failure_saturated() or _warm_planner.has_terminal_failure(key) or _warm_planner.is_renderer_rejected(key): return
	if not _warm_planner.has_queued_pet(id) and _warm_planner.queue_pet(id, 16):
		_warm_planner.append_warm_key_order(key)

## Required replay gate: prepare every first use up to `through_position`.
## Entries already decoded/uploaded return from the media cache.
## Required replay gate for the exact cue. `used_positions` distinguishes a
## resource used at this cue from one merely spanning it between two uses.
func prepare_replay_cue(
	manifest: RocoEdgeReplayResourceManifest,
	position: int
) -> String:
	if manifest == null: return ""
	begin_battle_lease()
	for use: RocoEdgeReplayResourceUse in manifest.uses():
		if not use.used_positions().has(position): continue
		var error := await _prepare_replay_use(use)
		if not error.is_empty(): return error
	return ""

func _prepare_replay_use(use: RocoEdgeReplayResourceUse) -> String:
	match int(use.kind()):
		RocoEdgeReplayResourceUse.PET:
			var bundle: Variant = await pet(int(use.asset_id()), RocoEdgeGafBundle.PET_COMBAT)
			if bundle is String: return bundle
			return await textures(bundle)
		RocoEdgeReplayResourceUse.SKILL_EFFECT:
			var skill: Variant = await bundle(_skill_path(int(use.asset_id())))
			if skill is String: return skill
			return await textures(skill)
		RocoEdgeReplayResourceUse.BALL_EFFECT:
			var ball: Variant = await bundle(_ball_path(int(use.asset_id())))
			if ball is String: return ball
			return await textures(ball)
		RocoEdgeReplayResourceUse.SHARED_EFFECTS:
			var shared: Variant = await bundle(SHARED_EFFECTS_PATH)
			if shared is String: return shared
			return await textures(shared)
	return "未知的回放资源类型"

## Optional lookahead for a future replay window. It bypasses the current-plan
## allowlist because the replay timeline is deterministic and already read.
func enqueue_replay_lookahead(
	manifest: RocoEdgeReplayResourceManifest,
	after_position: int,
	through_position: int
) -> void:
	if manifest == null or RocoEdgeDeviceProfile.is_low_ram_mobile(): return
	for use: RocoEdgeReplayResourceUse in manifest.uses():
		var positions := use.used_positions()
		var in_window := false
		for position: int in positions:
			if position > through_position: break
			if position > after_position:
				in_window = true
				break
		if in_window:
			_enqueue_replay_warm(
				int(use.kind()),
				int(use.asset_id()),
				int(use.first_position())
			)

func _enqueue_replay_warm(kind: int, asset_id: int, first_position: int) -> void:
	var intent := RocoEdgeCombatGafResourceTypes.ReplayWarmIntent.new(kind, asset_id, first_position)
	if not _warm_planner.enqueue_replay(intent, MAX_REPLAY_WARM_INTENTS): return
	_pump_warm_requests()

func set_replay_warm_paused(paused: bool) -> void:
	if _warm_planner.replay_paused() == paused: return
	_warm_planner.set_replay_paused(paused)
	if not paused: _pump_warm_requests()

func _pump_replay_warms() -> void:
	if _warm_planner.replay_paused(): return
	while not _warm_planner.replay_empty():
		var intent: RocoEdgeCombatGafResourceTypes.ReplayWarmIntent = _warm_planner.replay_front()
		if _warm_replay_intent(intent) == WarmAdmission.BUSY: break
		_warm_planner.pop_replay_front()

func _warm_replay_intent(intent: RocoEdgeCombatGafResourceTypes.ReplayWarmIntent) -> WarmAdmission:
	match intent.kind:
		RocoEdgeReplayResourceUse.PET:
			if not _warm_planner.pet_warming_key().is_empty():
				return WarmAdmission.BUSY
			var pet_key := _pet_key(intent.asset_id, RocoEdgeGafBundle.PET_COMBAT)
			_warm_planner.set_pet_warming_key(pet_key)
			var outcome := _warm_bundle(
				pet_key,
				"",
				intent.asset_id,
				_generation,
				RocoEdgeGafBundle.PET_COMBAT
			)
			if outcome != WarmAdmission.ACCEPTED:
				_warm_planner.set_pet_warming_key("")
			return outcome
		RocoEdgeReplayResourceUse.SKILL_EFFECT:
			var skill_path := _skill_path(intent.asset_id)
			return _warm_bundle(skill_path, skill_path, -1, _generation)
		RocoEdgeReplayResourceUse.BALL_EFFECT:
			var ball_path := _ball_path(intent.asset_id)
			return _warm_bundle(ball_path, ball_path, -1, _generation)
		RocoEdgeReplayResourceUse.SHARED_EFFECTS:
			return _warm_bundle(SHARED_EFFECTS_PATH, SHARED_EFFECTS_PATH, -1, _generation)
	return WarmAdmission.REJECTED

func _pump_warm_requests() -> void:
	# At most one optional full pet is decoded/uploaded at a time. Required
	# requests retain their independent admission.
	if _pumping_warm_requests or _host == null: return
	_pumping_warm_requests = true
	_pump_required_requests()
	if not _request_ledger.required_queue_empty():
		_pumping_warm_requests = false
		return
	# Capacity pressure defers queued intents; it must never consume them.
	while not _request_ledger.warm_slot_busy(MAX_WARM_REQUESTS):
		if _shared_effect_warm_pending and not _has_full_pet_warm_work():
			if _pump_shared_effect_warm(_generation) == WarmAdmission.BUSY: break
		else:
			var next_key := _next_ordered_warm_key(_warm_planner.pet_warming_key().is_empty())
			if next_key.is_empty(): break
			var outcome := _start_ordered_warm_key(next_key)
			if outcome == WarmAdmission.BUSY: break
		_promote_overflow_warm_intents()
	_pump_replay_warms()
	_pumping_warm_requests = false
	_source_contract.try_warm()

func _start_ordered_warm_key(key: String) -> WarmAdmission:
	var pet_id := _queued_pet_id(key)
	var skill_id := _queued_skill_id(key)
	var ball_id := _queued_ball_id(key)
	if _is_bundle_key_active(key) or _bundle_has(key) or _request_ledger.is_warming(key) or _request_ledger.has_load(key):
		_remove_plan_warm_key(key)
		return WarmAdmission.ACCEPTED
	if RocoEdgeCombatGafResourceTypes.is_full_pet_key(key):
		if pet_id <= 0:
			_remove_plan_warm_key(key)
			return WarmAdmission.REJECTED
		if _warm_planner.allowlist_active() and not _warm_planner.allowlist_has(pet_id):
			_remove_plan_warm_key(key)
			return WarmAdmission.ACCEPTED
		_warm_planner.set_pet_warming_key(key)
		var pet_outcome := _warm_bundle(key, "", pet_id, _generation)
		if pet_outcome != WarmAdmission.ACCEPTED: _warm_planner.set_pet_warming_key("")
		if pet_outcome != WarmAdmission.BUSY: _remove_plan_warm_key(key)
		return pet_outcome
	if skill_id > 0:
		var skill_outcome := _warm_bundle(key, key, 0, _generation)
		if skill_outcome != WarmAdmission.BUSY: _remove_plan_warm_key(key)
		return skill_outcome
	if ball_id > 0:
		var ball_outcome := _warm_bundle(key, key, 0, _generation)
		if ball_outcome != WarmAdmission.BUSY: _remove_plan_warm_key(key)
		return ball_outcome
	_remove_plan_warm_key(key)
	return WarmAdmission.REJECTED

func _has_full_pet_warm_work() -> bool:
	if not _warm_planner.pet_warming_key().is_empty() or not _warm_planner.pet_queue_empty(): return true
	for key: String in _request_ledger.load_keys():
		if not RocoEdgeCombatGafResourceTypes.is_full_pet_key(key): continue
		var load: RocoEdgeCombatGafResourceTypes.ResourceLoad = _request_ledger.load(key)
		# A settled pending consumer owns data, not the decode/upload lane.
		if not load.settled: return true
		if load.bundle is RocoEdgeGafBundle and _active_texture_load(load.bundle as RocoEdgeGafBundle, _generation) != null: return true
	for key: String in _request_ledger.warming_ids():
		if RocoEdgeCombatGafResourceTypes.is_full_pet_key(key): return true
	if _texture_uploader.is_empty(): return false
	for key: String in _cache_keys():
		if not RocoEdgeCombatGafResourceTypes.is_full_pet_key(key): continue
		var bundle: Object = _bundle_get(key)
		if bundle is RocoEdgeGafBundle and _active_texture_load(bundle as RocoEdgeGafBundle, _generation) != null:
			return true
	return false

func _on_texture_upload_settled(_bundle: Object) -> void:
	_refresh_preparation_horizon()
	var join := _shared_effect_warm_join
	if (
		join != null
		and join.generation == _generation
		and join.bundle_ref != null
		and join.bundle_ref.get_ref() == _bundle
		and _bundle is RocoEdgeGafBundle
	):
		match _bundle.texture_upload_status():
			RocoEdgeGafBundle.TEXTURES_READY:
				_shared_effect_warm_pending = false
				if _shared_effect_warm_join == join: _shared_effect_warm_join = null
			_:
				_fail_shared_effect_warm(_generation)
	_pump_warm_requests()

func _finish_pet_warm(key: String, generation: int) -> void:
	if generation == _generation and _warm_planner.pet_warming_key() == key:
		_warm_planner.set_pet_warming_key("")
		_promote_overflow_warm_intents()
		_pump_warm_requests()

func _pet_key(id: int, preparation: int) -> String:
	return RocoEdgeCombatGafResourceTypes.pet_key(id, preparation)

func _shared_cache() -> bool:
	return is_instance_valid(_host) and _host.has_method("retained_gaf_bundle")

func _bundle_raw_get(key: String) -> Object:
	return _host.retained_gaf_bundle("combat:" + key) if _shared_cache() else _cache_store.get_bundle(key)

func _bundle_get(key: String) -> Object:
	var bundle: Object = _bundle_raw_get(key)
	if bundle is RocoEdgeGafBundle and bundle.texture_upload_status() == RocoEdgeGafBundle.TEXTURES_FAILED:
		_erase_bundle(key)
		return null
	return bundle

func _bundle_has(key: String) -> bool:
	return _bundle_get(key) != null

func _cache_keys() -> Array[String]:
	if not _shared_cache(): return _cache_store.keys()
	var keys: Array[String] = []
	for key: String in _host.retained_gaf_keys("combat:"): keys.append(key.trim_prefix("combat:"))
	return keys

func _cached_bundle(key: String) -> Object:
	if _shared_cache(): return _bundle_get(key)
	var bundle: Object = _bundle_get(key)
	if bundle == null: return null
	# A cache hit refreshes the store's insertion-order LRU list.
	_cache_store.touch(key)
	return bundle

func _erase_bundle(key: String) -> void:
	if _shared_cache():
		_host.release_gaf_bundle("combat:" + key)
		return
	_cache_store.erase_bundle(key)

func _evict_failed_bundle(bundle: RocoEdgeGafBundle) -> void:
	if bundle == null: return
	for key: String in _cache_keys():
		if _bundle_raw_get(key) == bundle:
			_erase_bundle(key)
			if key == SHARED_EFFECTS_PATH:
				_fail_shared_effect_warm(_generation)
	for key: String in _request_ledger.load_keys():
		var pending: RocoEdgeCombatGafResourceTypes.ResourceLoad = _request_ledger.load(key)
		if pending == null or not pending.settled or pending.bundle != bundle: continue
		# Reuse the single committed-consumer release path so the queue frontier
		# advances here exactly as it does when a required read consumes the
		# flight. A settled flight that still has other required waiters keeps
		# the failed bundle until those waiters drain; every consumer prepares
		# textures before drawing and therefore observes TEXTURES_FAILED itself.
		if not _committed_pet_queue.is_empty() and key == _committed_pet_queue.front():
			_consume_committed_pet_preparation(key)
		elif pending.required_waiters <= 0:
			_request_ledger.erase_load(key)

func bundle(path: String) -> Variant:
	return await _load_bundle(path, _generation)

func uploading_textures() -> bool:
	return not _texture_uploader.is_empty()


func textures(bundle: Object) -> String:
	return await _prepare_bundle_textures(bundle, _generation)

func stats() -> Vector3i:
	return Vector3i(_request_ledger.pending_count(), _cache_keys().size(), int(_host.media_resource_bytes()) if _shared_cache() else _cache_store.bytes())

func _warm_skill_bundles(ids: Array[int], generation: int) -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_warm_skill_bundles"): return
	if generation != _generation: return
	_warm_planner.clear_skill_queue()
	for value: int in ids:
		var asset_id: int = value
		var path := _skill_path(asset_id)
		if _is_bundle_key_active(path) or _bundle_has(path) or _request_ledger.is_warming(path) or _request_ledger.has_load(path) or _warm_planner.has_queued_skill(asset_id): continue
		if not _warm_planner.queue_skill(asset_id, MAX_BUNDLE_CACHE_ENTRIES):
			push_warning("GAF 可选技能预载队列容量不足")
			break
		_warm_planner.append_warm_key_order(path)
	_pump_warm_requests()

func _request_shared_effect_warm(generation: int) -> void:
	if generation != _generation or _host == null or not is_instance_valid(_host): return
	if _shared_effect_warm_failed_generation == generation: return
	if _is_bundle_key_active(SHARED_EFFECTS_PATH):
		_shared_effect_warm_pending = false
		_shared_effect_warm_join = null
		return
	var cached: Object = _bundle_get(SHARED_EFFECTS_PATH)
	if cached != null:
		_shared_effect_warm_pending = false
		if cached is RocoEdgeGafBundle:
			match cached.texture_upload_status():
				RocoEdgeGafBundle.TEXTURES_READY:
					_shared_effect_warm_join = null
				RocoEdgeGafBundle.TEXTURES_FAILED:
					_fail_shared_effect_warm(generation)
				RocoEdgeGafBundle.TEXTURES_PENDING:
					_shared_effect_warm_join = RocoEdgeCombatGafResourceTypes.SharedEffectWarmJoin.new(generation, cached)
					_shared_effect_warm_pending = _active_texture_load(cached as RocoEdgeGafBundle, generation) == null
		else:
			_shared_effect_warm_join = null
		return
	if _request_ledger.is_warming(SHARED_EFFECTS_PATH):
		_shared_effect_warm_pending = false
		_shared_effect_warm_join = null
		return
	if _request_ledger.has_load(SHARED_EFFECTS_PATH):
		_shared_effect_warm_pending = false
		_shared_effect_warm_join = RocoEdgeCombatGafResourceTypes.SharedEffectWarmJoin.new(generation)
		return
	if _shared_effect_warm_join != null:
		var join := _shared_effect_warm_join
		if join.generation != generation:
			_shared_effect_warm_join = null
		elif join.bundle_ref == null:
			_shared_effect_warm_join = null
		else:
			var joined_bundle: Object = join.bundle_ref.get_ref()
			if joined_bundle == null:
				_shared_effect_warm_join = null
			elif joined_bundle is RocoEdgeGafBundle:
				match joined_bundle.texture_upload_status():
					RocoEdgeGafBundle.TEXTURES_PENDING:
						_shared_effect_warm_pending = _active_texture_load(joined_bundle as RocoEdgeGafBundle, generation) == null
						return
					RocoEdgeGafBundle.TEXTURES_FAILED:
						_fail_shared_effect_warm(generation)
						return
					RocoEdgeGafBundle.TEXTURES_READY:
						_shared_effect_warm_join = null
			else:
				_shared_effect_warm_join = null
	_shared_effect_warm_pending = true

func _resume_shared_effect_warm_after_required_load(join: RocoEdgeCombatGafResourceTypes.SharedEffectWarmJoin) -> void:
	if join == null or join.generation != _generation or _shared_effect_warm_join != join: return
	var bundle: Object = join.bundle_ref.get_ref() if join.bundle_ref != null else null
	if bundle is RocoEdgeGafBundle:
		match bundle.texture_upload_status():
			RocoEdgeGafBundle.TEXTURES_READY:
				_shared_effect_warm_join = null
				_shared_effect_warm_pending = false
				return
			RocoEdgeGafBundle.TEXTURES_FAILED:
				_fail_shared_effect_warm(join.generation)
				return
			RocoEdgeGafBundle.TEXTURES_PENDING:
				_shared_effect_warm_pending = _active_texture_load(bundle as RocoEdgeGafBundle, join.generation) == null
	else:
		_shared_effect_warm_join = null
		_shared_effect_warm_pending = true
	_pump_warm_requests()

func _pump_shared_effect_warm(generation: int) -> WarmAdmission:
	if generation != _generation or not _shared_effect_warm_pending: return WarmAdmission.ACCEPTED
	if _is_bundle_key_active(SHARED_EFFECTS_PATH):
		_shared_effect_warm_pending = false
		_shared_effect_warm_join = null
		return WarmAdmission.ACCEPTED
	var cached: Object = _bundle_get(SHARED_EFFECTS_PATH)
	if cached != null:
		_request_shared_effect_warm(generation)
		if not _shared_effect_warm_pending: return WarmAdmission.ACCEPTED
		var join := _shared_effect_warm_join
		var bundle: Object = join.bundle_ref.get_ref() if join != null and join.bundle_ref != null else null
		if bundle is RocoEdgeGafBundle:
			return _start_shared_effect_warm_upload(generation, bundle as RocoEdgeGafBundle)
		_shared_effect_warm_pending = false
		_shared_effect_warm_join = null
		return WarmAdmission.ACCEPTED
	_request_shared_effect_warm(generation)
	if not _shared_effect_warm_pending: return WarmAdmission.ACCEPTED
	var join := _shared_effect_warm_join
	var joined_bundle: Object = join.bundle_ref.get_ref() if join != null and join.bundle_ref != null else null
	if joined_bundle is RocoEdgeGafBundle:
		if joined_bundle.texture_upload_status() == RocoEdgeGafBundle.TEXTURES_PENDING:
			return _start_shared_effect_warm_upload(generation, joined_bundle as RocoEdgeGafBundle)
	var request_generation := generation
	var outcome := _warm_bundle(SHARED_EFFECTS_PATH, SHARED_EFFECTS_PATH, 0, request_generation)
	if request_generation != _generation: return outcome
	if outcome == WarmAdmission.BUSY: return WarmAdmission.BUSY
	_shared_effect_warm_pending = false
	if outcome == WarmAdmission.REJECTED: _fail_shared_effect_warm(generation)
	return outcome

func _start_shared_effect_warm_upload(generation: int, bundle: RocoEdgeGafBundle) -> WarmAdmission:
	if generation != _generation: return WarmAdmission.REJECTED
	match bundle.texture_upload_status():
		RocoEdgeGafBundle.TEXTURES_READY:
			_shared_effect_warm_pending = false
			_shared_effect_warm_join = null
			return WarmAdmission.ACCEPTED
		RocoEdgeGafBundle.TEXTURES_FAILED:
			_fail_shared_effect_warm(generation)
			return WarmAdmission.REJECTED
	_shared_effect_warm_join = RocoEdgeCombatGafResourceTypes.SharedEffectWarmJoin.new(generation, bundle)
	if _active_texture_load(bundle, generation) != null:
		_shared_effect_warm_pending = false
		return WarmAdmission.ACCEPTED
	var load := _texture_uploader.start(bundle, generation, false)
	if generation != _generation: return WarmAdmission.ACCEPTED
	if load == null: return WarmAdmission.BUSY
	_shared_effect_warm_pending = false
	return WarmAdmission.ACCEPTED

func _fail_shared_effect_warm(generation: int) -> void:
	if generation != _generation: return
	_shared_effect_warm_pending = false
	_shared_effect_warm_failed_generation = generation
	_shared_effect_warm_join = null

## Lazy occupancy facts for the planner's optional admission; queried only after
## the terminal/satisfied checks, preserving the original short-circuit order.
func _warm_slot_busy_for_optional() -> bool:
	return _request_ledger.warm_slot_busy(MAX_WARM_REQUESTS)

func _can_schedule_gaf_warm() -> bool:
	if _host.has_method("can_schedule_gaf_warm_bundle"):
		return _host.can_schedule_gaf_warm_bundle()
	if _host.has_method("can_schedule_gaf_bundle"):
		return _host.can_schedule_gaf_bundle()
	return true

func _warm_bundle(key: String, path: String, pet_id: int, generation: int, preparation := RocoEdgeGafBundle.PET_COMBAT) -> WarmAdmission:
	match _warm_planner.admit_optional(key, _warm_slot_busy_for_optional, _can_schedule_gaf_warm):
		RocoEdgeCombatGafWarmPlanner.Admit.REJECTED: return WarmAdmission.REJECTED
		RocoEdgeCombatGafWarmPlanner.Admit.DEFERRED: return WarmAdmission.BUSY
		RocoEdgeCombatGafWarmPlanner.Admit.SATISFIED: return WarmAdmission.ALREADY_SATISFIED
	var request_id: int = _host.allocate_asset_request_id()
	if request_id <= 0 or not _begin_bundle_request(request_id, generation):
		push_warning("GAF 可选预载请求容量不足：%s" % key)
		return WarmAdmission.BUSY
	_request_ledger.set_request_warming_key(request_id, key)
	var flight := RocoEdgeCombatGafResourceTypes.ResourceLoad.new(key, generation)
	_request_ledger.set_request_load(request_id, flight)
	_request_ledger.register_load(key, flight)
	_join_committed_pet_consumer(flight)
	_request_ledger.set_warming(key, request_id)
	var accepted: bool
	if _host.has_method("warm_gaf_bundle"):
		if pet_id > 0: accepted = _host.warm_gaf_pet_prepared_bundle(request_id, pet_id, preparation)
		elif _host.has_method("warm_gaf_combat_effect_bundle"): accepted = _host.warm_gaf_combat_effect_bundle(request_id, path)
		else: accepted = _host.warm_gaf_bundle(request_id, path)
	else:
		accepted = _request_required_bundle(request_id, path, pet_id, preparation)
	if not accepted:
		if not _can_schedule_gaf_warm():
			_request_ledger.finish_request(request_id)
			if _request_ledger.warming_request(key) == request_id:
				_request_ledger.erase_warming(key)
			_request_ledger.drop_committed_consumer(flight)
			flight.settled = true
			_request_ledger.erase_settled_load_if_idle(flight)
			return WarmAdmission.BUSY
		_finish_bundle_request(request_id, RocoEdgeCombatGafResourceTypes.BundleRequestResult.new(null, "宿主拒绝资源预载：%s" % key))
		return WarmAdmission.REJECTED
	_disarm_host_owned_timeout(request_id)
	return WarmAdmission.ACCEPTED

func _prepare_bundle_textures(bundle: Object, generation: int, required := true) -> String:
	if not bundle is RocoEdgeGafBundle:
		return "" # Deterministic test seam owns no native GPU uploads.
	if generation != _generation: return "GAF 纹理准备已取消。"
	match bundle.texture_upload_status():
		RocoEdgeGafBundle.TEXTURES_READY: return ""
		RocoEdgeGafBundle.TEXTURES_FAILED:
			_evict_failed_bundle(bundle as RocoEdgeGafBundle)
			return str(bundle.texture_upload_error())
	var load := _texture_uploader.start(bundle as RocoEdgeGafBundle, generation, required)
	if load == null:
		if generation != _generation: return "GAF 纹理准备已取消。"
		return TEXTURE_TIMER_CAPACITY_ERROR
	while not load.settled:
		await texture_upload_settled
	return load.error

func _active_texture_load(bundle: RocoEdgeGafBundle, generation: int) -> RocoEdgeCombatGafResourceTypes.TextureLoad:
	return _texture_uploader.active_load(bundle, generation)

func _current_generation() -> int:
	return _generation

func _emit_texture_upload_settled(bundle: Object) -> void:
	texture_upload_settled.emit(bundle)

func _load_pet_bundle(asset_spirit_id: int, preparation: int, generation: int) -> Variant:
	if generation != _generation: return "GAF 宠物资源请求已取消"
	var full_key := _pet_key(asset_spirit_id, RocoEdgeGafBundle.PET_COMBAT)
	var full: Object = _bundle_get(full_key)
	if full != null and (not full is RocoEdgeGafBundle or full.texture_upload_status() == RocoEdgeGafBundle.TEXTURES_READY):
		_warm_planner.erase_terminal_failure(full_key)
		_consume_committed_pet_preparation(full_key)
		return _cached_bundle(full_key)
	var active_full := _active_bundle_for_key(full_key, generation)
	if active_full != null:
		_warm_planner.erase_terminal_failure(full_key)
		_warm_planner.erase_terminal_failure(_pet_key(asset_spirit_id, preparation))
		_consume_committed_pet_preparation(full_key)
		return active_full
	var key := _pet_key(asset_spirit_id, preparation)
	var active_scope := _active_bundle_for_key(key, generation)
	if active_scope != null:
		_warm_planner.erase_terminal_failure(key)
		return active_scope
	return await _load_owned(key, "", asset_spirit_id, generation, preparation)

func _load_bundle(path: String, generation: int) -> Variant:
	if generation != _generation: return "GAF bundle 请求已取消"
	if _bundle_has(path):
		_warm_planner.erase_terminal_failure(path)
		return _cached_bundle(path)
	return await _load_owned(path, path, -1, generation)

func _request_required_bundle(request_id: int, path: String, pet_id: int, preparation: int) -> bool:
	if pet_id > 0: return _host.cache_gaf_pet_prepared_bundle(request_id, pet_id, preparation)
	if _host.has_method("cache_gaf_combat_effect_bundle"): return _host.cache_gaf_combat_effect_bundle(request_id, path)
	return _host.cache_gaf_bundle(request_id, path)

func _required_host_available() -> bool:
	return _host != null and (not _host.has_method("can_schedule_gaf_bundle") or _host.can_schedule_gaf_bundle())

func _pump_required_requests() -> void:
	if _request_ledger.is_pumping_required() or _host == null: return
	_request_ledger.set_pumping_required(true)
	while not _request_ledger.required_queue_empty():
		var intent: RocoEdgeCombatGafResourceTypes.RequiredBundleIntent = _request_ledger.required_front()
		var pending: RocoEdgeCombatGafResourceTypes.PendingBundleRequest = _request_ledger.pending(intent.request_id)
		if pending == null or pending.generation != _generation or pending.host != _host:
			_request_ledger.pop_required_front()
			continue
		if not _required_host_available(): break
		_request_ledger.pop_required_front()
		if _request_required_bundle(intent.request_id, intent.path, intent.pet_id, intent.preparation):
			_disarm_host_owned_timeout(intent.request_id)
			continue
		# Admission may change after the availability check. A true rejection
		# keeps its structured failure; only capacity exhaustion is retained.
		if not _required_host_available():
			_request_ledger.requeue_required_front(intent)
			break
		_finish_bundle_request(intent.request_id, RocoEdgeCombatGafResourceTypes.BundleRequestResult.new(null, "宿主拒绝资源请求"))
	_request_ledger.set_pumping_required(false)

func _load_owned(key: String, path: String, pet_id: int, generation: int, preparation := RocoEdgeGafBundle.PET_COMBAT) -> Variant:
	if generation != _generation: return "GAF 资源请求已取消：%s" % key
	if _bundle_has(key):
		_warm_planner.erase_terminal_failure(key)
		var cached := _cached_bundle(key)
		_consume_committed_pet_preparation(key)
		return cached
	var active_bundle := _active_bundle_for_key(key, generation)
	if active_bundle != null:
		_warm_planner.erase_terminal_failure(key)
		_consume_committed_pet_preparation(key)
		return active_bundle
	if _host == null: return "RuntimeHost 未绑定，无法加载 %s" % key
	var load: RocoEdgeCombatGafResourceTypes.ResourceLoad = _request_ledger.load(key)
	if load == null:
		var request_id: int = _host.allocate_asset_request_id()
		if request_id <= 0: return "宿主无法分配 GAF 请求：%s" % key
		if not _begin_bundle_request(request_id, generation): return "场景预置的 GAF 请求计时器容量不足"
		load = _request_ledger.register_required_load(key, generation)
		_request_ledger.set_request_load(request_id, load)
		_join_committed_pet_consumer(load)
		_request_ledger.enqueue_required(RocoEdgeCombatGafResourceTypes.RequiredBundleIntent.new(request_id, path, pet_id, preparation))
		_pump_required_requests()
	else:
		if load.generation != generation: return "GAF 资源请求已取消：%s" % key
		_request_ledger.join_required_waiter(load)
	while not load.settled and generation == _generation:
		await bundle_request_settled
	var result_bundle: Object = load.bundle
	var result_error := load.error
	if generation == _generation and _request_ledger.load(key) == load: _consume_committed_pet_preparation(key)
	_request_ledger.leave_required_waiter(load)
	_request_ledger.erase_load_if_idle(load)
	if generation != _generation: return "GAF 资源请求已取消：%s" % key
	if not result_error.is_empty(): return "GAF 资源 %s 加载失败：%s" % [key, result_error]
	return result_bundle

func _begin_bundle_request(request_id: int, generation: int) -> bool:
	return _request_ledger.begin_request(request_id, _host, generation)

## Native Rust hosts enforce authoritative timeouts for both combat and
## non-combat GAF bundles, so once admitted the local Godot Timer is disarmed
## and only bounds local BUSY-queue admission waits.
func _disarm_host_owned_timeout(request_id: int) -> void:
	if _host != null and _host.has_method("begin_combat_asset_lease"):
		_request_ledger.disarm_timer(request_id)

## Withdraws one request the ledger already decided to end (host reply, refusal
## or timeout) and performs the settlement effects.
func _finish_bundle_request(request_id: int, result: RocoEdgeCombatGafResourceTypes.BundleRequestResult) -> void:
	var pending: RocoEdgeCombatGafResourceTypes.PendingBundleRequest = _request_ledger.finish_request(request_id)
	if pending == null:
		return
	_settle_finished_request(pending, result)

func _settle_finished_request(
	pending: RocoEdgeCombatGafResourceTypes.PendingBundleRequest,
	result: RocoEdgeCombatGafResourceTypes.BundleRequestResult
) -> void:
	var request_id := pending.request_id
	if not pending.warming_key.is_empty():
		_finish_warm_bundle(request_id, pending.warming_key, result, pending.generation, pending)
		return
	var load: RocoEdgeCombatGafResourceTypes.ResourceLoad = pending.load
	var join := _shared_effect_warm_join
	var shared_effect_intent := (
		load.key == SHARED_EFFECTS_PATH
		and load.generation == _generation
		and (
			(join != null and join.generation == load.generation)
			or _shared_effect_warm_pending
		)
	)
	_request_ledger.settle_load(load, result.bundle, result.error)
	_request_ledger.erase_load_if_idle(load)
	var cached := true
	if load.error.is_empty() and load.generation == _generation:
		if load.bundle != null: _warm_planner.erase_terminal_failure(load.key)
		cached = _cache_bundle(load.key, load.bundle, load.required_waiters > 0)
		if not cached and _warm_planner.plan_allows_key(load.key):
			_warm_planner.record_cache_blocked(load.key)
		elif cached:
			_warm_planner.erase_cache_blocked(load.key)
	if cached and load.error.is_empty() and load.generation == _generation:
		_refresh_preparation_horizon()
	if shared_effect_intent:
		_shared_effect_warm_pending = false
		if not load.error.is_empty():
			_fail_shared_effect_warm(load.generation)
		elif not cached:
			_warm_planner.record_cache_blocked(load.key)
			_shared_effect_warm_join = null
		elif load.bundle is RocoEdgeGafBundle and load.bundle.texture_upload_status() == RocoEdgeGafBundle.TEXTURES_PENDING:
			_shared_effect_warm_join = RocoEdgeCombatGafResourceTypes.SharedEffectWarmJoin.new(load.generation, load.bundle)
			if _active_texture_load(load.bundle as RocoEdgeGafBundle, load.generation) == null:
				call_deferred("_resume_shared_effect_warm_after_required_load", _shared_effect_warm_join)
		else:
			_shared_effect_warm_join = null
	bundle_request_settled.emit(request_id)
	_pump_warm_requests()

func _settle_warm_resource_load(
	key: String,
	pending: RocoEdgeCombatGafResourceTypes.PendingBundleRequest,
	bundle: Object,
	error: String,
	generation: int,
	retained: bool
) -> void:
	var load: RocoEdgeCombatGafResourceTypes.ResourceLoad = pending.load
	if load == null: return
	var delivered: Object = bundle if error.is_empty() and generation == _generation and (retained or load.required_waiters > 0) else null
	_request_ledger.settle_load(load, delivered, error)
	# A failed optional warm must not keep a committed-pet reservation in the
	# ledger, or the later mandatory SWITCH_IN would inherit the failed warm
	# instead of issuing a fresh required fetch.
	if not error.is_empty():
		_request_ledger.drop_committed_consumer(load)
	_request_ledger.erase_load_if_idle(load)

func _finish_warm_bundle(
	request_id: int,
	key: String,
	result: RocoEdgeCombatGafResourceTypes.BundleRequestResult,
	generation: int,
	pending: RocoEdgeCombatGafResourceTypes.PendingBundleRequest
) -> void:
	var error := result.error
	var bundle: Variant = result.bundle
	if error.is_empty() and not bundle is Object:
		error = "资源预载返回无效 bundle：%s" % key
	if error.is_empty() and bundle is RocoEdgeGafBundle and not _shared_cache():
		if bundle.texture_byte_size() + bundle.model_byte_size() > MAX_BUNDLE_CACHE_BYTES:
			error = "GAF 资源超出可选预载缓存预算：%s" % key
	if _request_ledger.warming_request(key) != request_id: return
	_request_ledger.erase_warming(key)
	var retained := false
	var required_delivery := pending.load != null and pending.load.required_waiters > 0
	if error.is_empty() and generation == _generation:
		retained = _cache_bundle(key, bundle, required_delivery)
		if not retained:
			# Cache refusal remains blocked unless a required caller joined this
			# resource load, in which case that caller owns the exact decoded bundle.
			if _warm_planner.plan_allows_key(key): _warm_planner.record_cache_blocked(key)
			if key == SHARED_EFFECTS_PATH:
				_shared_effect_warm_pending = false
				_shared_effect_warm_join = null
		else:
			_warm_planner.erase_cache_blocked(key)
		_settle_warm_resource_load(key, pending, bundle as Object, "", generation, retained)
		_refresh_preparation_horizon()
	else:
		if not result.cancelled and generation == _generation and not error.is_empty():
			_warm_planner.record_terminal_failure(key, error)
		if key == SHARED_EFFECTS_PATH: _fail_shared_effect_warm(generation)
		_settle_warm_resource_load(key, pending, null, error, generation, false)
		if not result.cancelled:
			push_warning("GAF 资源预载失败：%s" % error)
	bundle_request_settled.emit(request_id)
	_pump_warm_requests()
	# Optional GPU work needs cache admission. A joined concrete plan consumer
	# owns its counted pending delivery even when retention is refused.
	if error.is_empty() and generation == _generation and (retained or required_delivery):
		var upload_error := await _prepare_bundle_textures(bundle, generation, required_delivery)
		if generation == _generation and key == SHARED_EFFECTS_PATH and upload_error == TEXTURE_TIMER_CAPACITY_ERROR:
			_shared_effect_warm_join = RocoEdgeCombatGafResourceTypes.SharedEffectWarmJoin.new(generation, bundle as RocoEdgeGafBundle)
			_shared_effect_warm_pending = true
			_pump_warm_requests()
		elif generation == _generation and not upload_error.is_empty():
			push_warning("GAF 纹理预载失败：%s" % upload_error)
			if bundle is RocoEdgeGafBundle and bundle.texture_upload_status() == RocoEdgeGafBundle.TEXTURES_FAILED:
				_warm_planner.record_terminal_failure(key, upload_error)
			if key == SHARED_EFFECTS_PATH: _fail_shared_effect_warm(generation)
		if generation == _generation: _refresh_preparation_horizon()
	_finish_pet_warm(key, generation)

## Executes the ledger's cancellation decision against the host. Choosing which
## requests to abort, and when, stays with the request ledger.
func _cancel_host_bundle_request(request_id: int, host: Variant) -> void:
	if is_instance_valid(host) and host.has_method("cancel_gaf_bundle_request"):
		host.cancel_gaf_bundle_request(request_id)

func _cache_bundle(key: String, bundle: Object, required := false) -> bool:
	if _shared_cache() and bundle is RocoEdgeGafBundle:
		var retained: bool
		if required and _host.has_method("retain_gaf_bundle_required"):
			retained = _host.retain_gaf_bundle_required("combat:" + key, bundle)
		else:
			retained = _host.retain_gaf_bundle("combat:" + key, bundle)
		if retained: _reconsider_common_after_retention(key)
		return retained
	if _bundle_has(key): return true
	var size: int
	if bundle is RocoEdgeGafBundle:
		size = bundle.model_byte_size() + bundle.texture_byte_size()
	else:
		size = bundle.model_bytes().size()
		# Dynamic fixture boundary: a non-GAF bundle exposes duck-typed textures.
		var textures: Variant = bundle.textures()
		if textures is Dictionary:
			for texture: Variant in textures.values():
				if texture is Texture2D:
					size += texture.get_width() * texture.get_height() * 4
	if size > MAX_BUNDLE_CACHE_BYTES:
		return false
	while _cache_store.entry_count() >= MAX_BUNDLE_CACHE_ENTRIES or _cache_store.bytes() + size > MAX_BUNDLE_CACHE_BYTES:
		var evictable: Array[String] = _cache_keys()
		if evictable.is_empty(): return false
		# Prefer retiring optional effects over recently used pet entry bundles.
		var effects: Array[String] = evictable.filter(func(path: String) -> bool: return not str(path).begins_with("h5-pet:"))
		_erase_bundle(effects.front() if not effects.is_empty() else evictable.front())
	_cache_store.add_bundle(key, bundle, size)
	_reconsider_common_after_retention(key)
	return true

## Admission may have evicted the soft common resource. Keep its intent queued;
## a refused attempt still waits for the existing capacity-restoration signals.
func _reconsider_common_after_retention(key: String) -> void:
	var common_intent := _warm_planner.common_ball_intent()
	if common_intent != null and key != common_intent.key:
		_ensure_common_ball_optional_warm()

func _on_gaf_bundle_ready(request_id: int, _model_path: String, bundle: Object, origin_host: Variant) -> void:
	if origin_host != _host: return
	_finish_bundle_request(request_id, RocoEdgeCombatGafResourceTypes.BundleRequestResult.new(bundle, ""))

func _on_gaf_bundle_failed(request_id: int, _model_path: String, error: RocoEdgeRuntimeError, origin_host: Variant) -> void:
	if origin_host != _host: return
	_finish_bundle_request(request_id, RocoEdgeCombatGafResourceTypes.BundleRequestResult.new(null, error.message()))

# Authored-check observation seam. These read (and, for explicit fixtures, seed)
# the real ownership state so the checks do not reach into the containers that
# this owner will keep splitting into collaborators. Container results are
# copies except the authored Timer arrays, which the scene owns and checks may
# temporarily drain; no production path calls these methods.
func debug_has_pending(request_id: int) -> bool:
	return _request_ledger.has_pending(request_id)


func debug_pending_count() -> int:
	return _request_ledger.pending_count()


func debug_pending_ids() -> Array[int]:
	return _request_ledger.pending_ids()


func debug_load(key: String) -> RocoEdgeCombatGafResourceTypes.ResourceLoad:
	return _request_ledger.load(key)


func debug_load_count() -> int:
	return _request_ledger.load_count()


func debug_load_keys() -> Array[String]:
	return _request_ledger.load_keys()


func debug_is_warming(key: String) -> bool:
	return _request_ledger.is_warming(key)


func debug_warming_request(key: String) -> int:
	return _request_ledger.warming_request(key)


func debug_warming_count() -> int:
	return _request_ledger.warming_count()


func debug_warming_ids() -> Array[String]:
	return _request_ledger.warming_ids()


func debug_pet_queue() -> Array[int]:
	return _warm_planner.pet_queue_ids()


func debug_skill_queue() -> Array[int]:
	return _warm_planner.skill_queue_ids()


func debug_ball_queue() -> Array[int]:
	return _warm_planner.ball_queue_ids()


func debug_cache_blocked_keys() -> Array[String]:
	return _warm_planner.cache_blocked_keys()


func debug_overflow_keys() -> Array[String]:
	return _warm_planner.overflow_keys()


func debug_required_queue_count() -> int:
	return _request_ledger.required_queue_size()


func debug_is_warm_key_queued(key: String) -> bool:
	return _is_plan_warm_key_queued(key)


func debug_applied_forecast() -> RocoEdgeCombatGafResourceTypes.AppliedForecast:
	return _warm_planner.applied_forecast()


func debug_horizon_pet_ids() -> Array[int]:
	return _warm_planner.horizon_pet_ids()


func debug_plan_full_pet_ids() -> Array[int]:
	return _warm_planner.full_pet_ids()


func debug_plan_allows_pet(asset_id: int) -> bool:
	return _warm_planner.allowlist_has(asset_id)


func debug_bundle(key: String) -> Object:
	return _bundle_get(key)


func debug_has_bundle(key: String) -> bool:
	return _bundle_has(key)


func debug_seed_bundle(key: String, bundle: Object, required := false) -> bool:
	return _cache_bundle(key, bundle, required)


func debug_cache_entry_count() -> int:
	return _cache_store.entry_count()


func debug_seed_cache_entry(key: String, bundle: Object, size: int) -> void:
	_cache_store.add_bundle(key, bundle, size)


func debug_shared_cache() -> bool:
	return _shared_cache()


func debug_texture_timers() -> Array[Timer]:
	return _texture_timers


func debug_request_timers() -> Array[Timer]:
	return _request_ledger.request_timers()


func debug_texture_loads() -> Array[RocoEdgeCombatGafResourceTypes.TextureLoad]:
	return _texture_uploader.loads()


func debug_active_texture_load(bundle: RocoEdgeGafBundle) -> RocoEdgeCombatGafResourceTypes.TextureLoad:
	return _active_texture_load(bundle, _generation)


func debug_active_binding_count() -> int:
	return _active_bindings.count()


func debug_active_bundle_for_key(key: String) -> Object:
	return _active_bundle_for_key(key, _generation)


func debug_is_active_bundle_key(key: String) -> bool:
	return _active_bindings.is_key_active(key)


func debug_has_admitted_alias(alias: String) -> bool:
	return _admitted_preparation_aliases.has(alias)


func debug_pet_warming_key() -> String:
	return _warm_planner.pet_warming_key()


func debug_source_contract_error() -> String:
	return _source_contract.error()


func debug_shared_effect_pending() -> bool:
	return _shared_effect_warm_pending


func debug_shared_effect_generation() -> int:
	return _shared_effect_warm_join.generation if _shared_effect_warm_join != null else -1


func debug_shared_effect_bundle() -> Object:
	if _shared_effect_warm_join == null or _shared_effect_warm_join.bundle_ref == null: return null
	return _shared_effect_warm_join.bundle_ref.get_ref()


func debug_committed_pet_queue() -> Array[String]:
	return _committed_pet_queue.duplicate()


func debug_warm_skill_bundles(ids: Array[int]) -> void:
	_warm_skill_bundles(ids, _generation)
