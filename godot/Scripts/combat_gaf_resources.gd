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
const MAX_ACTIVE_BUNDLE_BINDINGS := 8 # CombatGafPresenter.tscn authors four actor and four effect players.
const SHARED_EFFECTS_PATH := "gaf/buff/buffEffects/buffEffects.gaf.bin"
enum WarmAdmission { ACCEPTED, BUSY, REJECTED }
const TEXTURE_TIMER_CAPACITY_ERROR := "场景预置的纹理准备计时器容量不足"
const MAX_REPLAY_WARM_INTENTS := 128
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _generation := 0
var _source_warm_request := -1
var _source_warm_roster: RocoEdgeCombatRosterSources
var _source_warm_started := false
var _source_contract_completed := true
var _source_contract_error := ""
var _battle_lease_active := false
var _request_timers: Array[Timer] = []
var _texture_timers: Array[Timer] = []

@onready var _source_contract_deadline: Timer = $SourceContractDeadline
var _replay_warm_queue: Array[ReplayWarmIntent] = []
var _replay_warm_paused := false

class ReplayWarmIntent:
	extends RefCounted
	var kind: int
	var asset_id: int
	var first_position: int

	func _init(
		intent_kind: int,
		intent_asset_id: int,
		intent_first_position: int
	) -> void:
		kind = intent_kind
		asset_id = intent_asset_id
		first_position = intent_first_position

class ResourceLoad:
	extends RefCounted
	## One same-key resource flight. Optional cache refusal transfers its decoded
	## bundle only while required waiters are registered; no persistent side cache.
	var key: String
	var bundle: Object
	var error := ""
	var settled := false
	var generation: int
	var required_waiters := 0
	var committed_pet_consumer := false

	func _init(load_key: String, load_generation: int) -> void:
		key = load_key
		generation = load_generation

var _loads: Dictionary[String, ResourceLoad] = {}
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
		_join_committed_pet_consumer(_loads.get(_committed_pet_queue.front()))

func _join_committed_pet_consumer(load: ResourceLoad) -> void:
	if load == null or load.committed_pet_consumer or _committed_pet_queue.is_empty(): return
	if load.key != _committed_pet_queue.front(): return
	load.committed_pet_consumer = true
	load.required_waiters += 1

func retire_plan_pet_preparation(forecast: RocoEdgeCombatResourceForecast) -> void:
	if forecast == null or _committed_pet_forecast == null or not _committed_pet_forecast.same_plan(forecast): return
	_release_committed_pet_consumer()
	_committed_pet_queue.clear()
	_committed_pet_forecast = null

func _release_committed_pet_consumer() -> void:
	if _committed_pet_queue.is_empty(): return
	var load: ResourceLoad = _loads.get(_committed_pet_queue.front())
	if load == null or not load.committed_pet_consumer: return
	load.committed_pet_consumer = false
	load.required_waiters = maxi(0, load.required_waiters - 1)
	if load.settled and load.required_waiters == 0 and _loads.get(load.key) == load:
		_loads.erase(load.key)

func _consume_committed_pet_preparation(key: String) -> void:
	if _committed_pet_queue.is_empty() or key != _committed_pet_queue.front(): return
	_release_committed_pet_consumer()
	_committed_pet_queue.pop_front()
	if not _committed_pet_queue.is_empty():
		_join_committed_pet_consumer(_loads.get(_committed_pet_queue.front()))
	_pump_warm_requests()

class TextureLoad:
	extends RefCounted
	var bundle: RocoEdgeGafBundle
	var timer: Timer
	var generation: int
	var required: bool
	var upload: RocoEdgeMediaUpload
	var settled := false
	var error := ""

	func _init(
		load_bundle: RocoEdgeGafBundle,
		load_timer: Timer,
		load_generation: int,
		load_required: bool,
		load_upload: RocoEdgeMediaUpload
	) -> void:
		bundle = load_bundle
		timer = load_timer
		generation = load_generation
		required = load_required
		upload = load_upload

class SharedEffectWarmJoin:
	extends RefCounted
	var generation: int
	var bundle_ref: WeakRef = null

	func _init(join_generation: int, bundle: Object = null) -> void:
		generation = join_generation
		if bundle != null: bundle_ref = weakref(bundle)

## Persistent optional common-ball intent; this value owns no bundle reference.
class CommonBallWarmIntent:
	extends RefCounted
	var asset_id: int
	var key: String

	func _init(source_asset_id: int) -> void:
		asset_id = source_asset_id
		key = "gaf/effect/%d/%d.gaf.bin" % [asset_id, asset_id]

class AppliedForecast:
	extends RefCounted
	var forecast: RocoEdgeCombatResourceForecast
	var prepare_full: bool
	var priority_pet_ids: Array[int]
	var uses_ordered_intents: bool
	var common_ball_intent: CommonBallWarmIntent

	func _init(
		applied_forecast: RocoEdgeCombatResourceForecast,
		applied_prepare_full: bool,
		applied_priority_pet_ids: Array[int],
		applied_uses_ordered_intents: bool = false,
		applied_common_ball_intent: CommonBallWarmIntent = null
	) -> void:
		forecast = applied_forecast
		prepare_full = applied_prepare_full
		priority_pet_ids = applied_priority_pet_ids.duplicate()
		uses_ordered_intents = applied_uses_ordered_intents
		common_ball_intent = applied_common_ball_intent

class ActiveBundleBinding:
	extends RefCounted
	var key: String
	var token: int
	var generation: int
	var bundle_ref: WeakRef = null

	func _init(
		binding_key: String,
		binding_token: int,
		binding_generation: int,
		active_bundle: Object = null
	) -> void:
		key = binding_key
		token = binding_token
		generation = binding_generation
		if active_bundle != null: bundle_ref = weakref(active_bundle)

## One host request in flight. The manager keys these by the host-issued request
## id. A warm request may attach one same-key ResourceLoad for required callers;
class PendingBundleRequest:
	extends RefCounted
	var host: Variant  # dynamic: duck-typed runtime host seam.
	var generation: int
	var timer: Timer
	var warming_key := ""
	var load: ResourceLoad

	func _init(pending_host: Variant, pending_generation: int, pending_timer: Timer) -> void:
		host = pending_host
		generation = pending_generation
		timer = pending_timer

## What a host bundle request settled with: a bundle, an error, or neither.
class BundleRequestResult:
	extends RefCounted
	var bundle: Variant  # dynamic: native bundle, fixture bundle, or null.
	var error: String

	func _init(result_bundle: Variant, result_error: String) -> void:
		bundle = result_bundle
		error = result_error

var _pending_bundle_requests: Dictionary[int, PendingBundleRequest] = {}

## Required work owns its existing request timer while waiting for host
## capacity. The queue is bounded by those authored timers and the same deadline.
class RequiredBundleIntent:
	extends RefCounted
	var request_id: int
	var path: String
	var pet_id: int
	var preparation: int
	func _init(id: int, resource_path: String, actor_id: int, scope: int) -> void:
		request_id = id
		path = resource_path
		pet_id = actor_id
		preparation = scope

var _required_bundle_queue: Array[RequiredBundleIntent] = []
var _pumping_required := false
var _texture_loads: Array[TextureLoad] = []
var _warming_keys: Dictionary[String, int] = {}
var _pet_warm_queue: Array[int] = []
var _entry_warm_queue: Array[int] = []
var _skill_warm_queue: Array[int] = []
var _ball_warm_queue: Array[int] = []
var _overflow_warm_keys: Array[String] = []
var _plan_warm_key_order: Array[String] = []
var _cache_blocked_warm_keys: Array[String] = []
var _terminal_warm_failures: Dictionary[String, String] = {}
var _terminal_warm_failures_saturated := false
var _plan_combat_warm_allowlist_active := false
var _plan_combat_warm_allowlist: Dictionary[int, bool] = {}
var _plan_horizon_pet_ids: Array[int] = []
var _plan_future_pet_ids: Array[int] = []
## The plan keeps ids only. Bundle keys and resource paths are pure functions of
## an id (`_pet_key`/`_skill_path`/`_ball_path`), so a parallel path ledger would
## only be a chance to drift out of step with the ids.
var _plan_full_pet_ids: Array[int] = []
var _plan_skill_ids: Array[int] = []
var _plan_ball_ids: Array[int] = []
var _has_effect_horizon := false
var _future_skill_paths: Array[String] = []
var _future_ball_paths: Array[String] = []
var _common_ball_warm_intent: CommonBallWarmIntent = null
var _opening_common_ball_horizon_active := false
var _plan_includes_shared_effects := false
var _pending_entry_scope_aliases: Dictionary[String, bool] = {}
var _preparation_owner: RocoEdgeGafPreparation
var _admitted_preparation_aliases: Array[String] = []
var _active_bundle_bindings: Dictionary[int, ActiveBundleBinding] = {}
var _active_bundle_key_counts: Dictionary[String, int] = {}
var _next_active_bundle_token := 1
var _applied_forecast: AppliedForecast
var _shared_effect_warm_pending := false
var _shared_effect_warm_failed_generation := -1
var _shared_effect_warm_join: SharedEffectWarmJoin = null
var _pet_warming_key := ""
var _pumping_warm_requests := false
var _bundle_manifests: Dictionary[String, Object] = {}
var _bundle_sizes: Dictionary[String, int] = {}
var _bundle_cache_bytes := 0
var _pinned_pet_bundles: Dictionary[String, bool] = {}

func _ready() -> void:
	for node in $RequestTimers.get_children(): _request_timers.append(node as Timer)
	for node in $TextureTimers.get_children(): _texture_timers.append(node as Timer)
	_source_contract_deadline.timeout.connect(_on_source_contract_deadline)
	texture_upload_settled.connect(_on_texture_upload_settled)

func bind(host: Variant) -> void:
	if _host != host:
		reset(false)
		_release_preparation_owner()
	_binding.disconnect_all()
	_host = host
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

## Verified battle content must not revalidate on the five-minute wall clock.
## The host owns the shared cache; this resource owner scopes one lease to the
## current battle and ends it when the presenter resets or the host unbinds.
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
	if _source_warm_started: return
	if _host == null or not _host.has_method("warm_combat_sources"): return
	_source_warm_started = true
	_source_contract_completed = false
	_source_contract_error = ""
	_source_warm_roster = roster
	_source_contract_deadline.start()
	_try_source_warm()

## Required battle source contract. Readiness must not pass until the whole
## possible roster/model/skill-effect source set has been fetched and verified.
func await_source_contract() -> String:
	if not _source_warm_started: return ""
	if not _source_contract_completed:
		await source_contract_settled
	return _source_contract_error

func _try_source_warm() -> void:
	if _source_warm_roster == null or _source_warm_request > 0 or _host == null: return
	if not _host.has_method("can_warm_combat_sources"):
		_source_warm_roster = null
		_settle_source_contract("")
		return
	if not _host.can_warm_combat_sources(): return
	var request_id: int = _host.allocate_asset_request_id()
	_source_warm_request = request_id
	if _host.warm_combat_sources(request_id, _source_warm_roster):
		_source_warm_roster = null
		return
	_source_warm_request = -1
	# Capacity can change between the admission check and the call. Retain the
	# typed intent for the next slot-available wake; only a rejection while
	# admission is still open is permanent for this generation.
	if _host.can_warm_combat_sources():
		_source_warm_roster = null
		_settle_source_contract("战斗源预取请求被拒绝。")

func _settle_source_contract(error: String) -> void:
	if _source_contract_completed: return
	_source_contract_completed = true
	_source_contract_error = error
	_source_contract_deadline.stop()
	if not error.is_empty():
		push_warning("Combat compressed-source lookahead: " + error)
	source_contract_settled.emit(error)

func _on_source_contract_deadline() -> void:
	if not _source_warm_started or _source_contract_completed: return
	var request := _source_warm_request
	_source_warm_request = -1
	_source_warm_roster = null
	if request > 0 and _host != null:
		_host.cancel_asset_request(request)
	push_warning("Combat compressed-source lookahead exceeded 30s safety window; entering battle with D9999 fallback for unfinished models.")
	_settle_source_contract("")

func _source_warm_settled(request_id: int, _path: String) -> void:
	_settle_source_warm(request_id, "")

func _source_warm_failed(request_id: int, _path: String, error: RocoEdgeRuntimeError) -> void:
	_settle_source_warm(request_id, error.message())

func _on_source_contract_progress(
	request_id: int,
	progress: RocoEdgeCombatSourceProgress
) -> void:
	if request_id != _source_warm_request: return
	source_contract_progress.emit(progress)

func _settle_source_warm(request_id: int, error: String) -> void:
	if request_id != _source_warm_request: return
	_source_warm_request = -1
	_settle_source_contract(error)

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
	var existing: ActiveBundleBinding = _active_bundle_bindings.get(owner_id)
	if existing != null:
		if existing.generation == _generation and existing.key == key:
			if bundle != null: existing.bundle_ref = weakref(bundle)
			return existing.token
		if existing.generation == _generation:
			push_error("Authored player already owns a different active GAF bundle key")
			return 0
		_remove_active_bundle_binding(owner_id, existing)
	if _active_bundle_bindings.size() >= MAX_ACTIVE_BUNDLE_BINDINGS:
		push_warning("Active GAF bundle metadata is temporarily full")
		return 0
	var token := _next_active_bundle_token
	_next_active_bundle_token += 1
	var binding := ActiveBundleBinding.new(key, token, _generation, bundle)
	_active_bundle_bindings[owner_id] = binding
	_active_bundle_key_counts[key] = int(_active_bundle_key_counts.get(key, 0)) + 1
	return token

## Returns true only when the last current-generation player released this key.
func unbind_active_bundle_key(owner_id: int, key: String, token: int) -> bool:
	var binding: ActiveBundleBinding = _active_bundle_bindings.get(owner_id)
	if (
		binding == null
		or binding.generation != _generation
		or binding.key != key
		or binding.token != token
	):
		return false
	return _remove_active_bundle_binding(owner_id, binding)

func _remove_active_bundle_binding(owner_id: int, binding: ActiveBundleBinding) -> bool:
	if _active_bundle_bindings.get(owner_id) != binding:
		return false
	if binding.generation != _generation:
		_active_bundle_bindings.erase(owner_id)
		return false
	var existing_count := int(_active_bundle_key_counts.get(binding.key, 0))
	if existing_count <= 0:
		_active_bundle_bindings.erase(owner_id)
		push_error("Active GAF bundle owner count lost its key record")
		return false
	_active_bundle_bindings.erase(owner_id)
	if existing_count == 1:
		_active_bundle_key_counts.erase(binding.key)
		return true
	_active_bundle_key_counts[binding.key] = existing_count - 1
	return false

func _is_bundle_key_active(key: String) -> bool:
	return int(_active_bundle_key_counts.get(key, 0)) > 0

## Returns an active player's bundle only while that player still strongly owns it.
func _active_bundle_for_key(key: String, generation: int) -> Object:
	if generation != _generation or key.is_empty(): return null
	for binding: ActiveBundleBinding in _active_bundle_bindings.values():
		if binding.generation != generation or binding.key != key or binding.bundle_ref == null: continue
		var bundle: Object = binding.bundle_ref.get_ref()
		if bundle != null and is_instance_valid(bundle): return bundle
	return null

## Best-effort admission of a required bundle after the old horizon has retired.
## The decoded object is only a call argument; rejection never stores a side copy.
func retain_active_bundle_if_possible(owner_id: int, key: String, token: int, bundle: Object) -> bool:
	var binding: ActiveBundleBinding = _active_bundle_bindings.get(owner_id)
	if (
		binding == null
		or binding.generation != _generation
		or binding.key != key
		or binding.token != token
		or bundle == null
		or not _plan_needs_active_bundle(key)
	):
		return false
	if _bundle_has(key):
		_cache_blocked_warm_keys.erase(key)
		return true
	if not _cache_bundle(key, bundle, true): return false
	_cache_blocked_warm_keys.erase(key)
	_terminal_warm_failures.erase(key)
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
	_common_ball_warm_intent = _common_ball_intent_from(shared_resources)
	_opening_common_ball_horizon_active = _common_ball_warm_intent != null
	_applied_forecast = null
	_plan_horizon_pet_ids = actual_ids
	_plan_future_pet_ids.clear()
	_plan_full_pet_ids.clear()
	_plan_combat_warm_allowlist.clear()
	_plan_combat_warm_allowlist_active = true
	_plan_skill_ids.clear()
	_plan_ball_ids.clear()
	_plan_includes_shared_effects = true
	_prune_terminal_warm_failures()
	_pending_entry_scope_aliases.clear()
	_pet_warm_queue.clear()
	_entry_warm_queue.clear()
	_skill_warm_queue.clear()
	_ball_warm_queue.clear()
	_overflow_warm_keys.clear()
	_plan_warm_key_order.clear()
	if _common_ball_warm_intent != null:
		_plan_warm_key_order.append(_common_ball_warm_intent.key)
	_cache_blocked_warm_keys.clear()
	_terminal_warm_failures.clear()
	_terminal_warm_failures_saturated = false
	_pinned_pet_bundles.clear()
	for asset_id: int in actual_ids: _pinned_pet_bundles["h5-pet:%d" % asset_id] = true
	_rebuild_plan_warm_queues()
	_refresh_preparation_horizon()
	_request_shared_effect_warm(_generation)
	_pump_warm_requests()

## End the opening-only retention hint after the caller's existing readiness wait.
## The common ball stays an optional warm intent and can be evicted normally afterwards.
func finish_opening_preparation() -> void:
	if not _opening_common_ball_horizon_active: return
	_opening_common_ball_horizon_active = false
	_refresh_preparation_horizon()
	_ensure_common_ball_optional_warm()
	_pump_warm_requests()

## The stage owns actor visibility/lifecycle. This method only releases a
## retired asset's future preparation intent after its media owner is hidden.
func retire_current_pet(asset_id: int) -> void:
	if asset_id <= 0:
		push_error("Cannot retire an invalid GAF pet asset id")
		return
	if _is_bundle_key_active(_pet_key(asset_id, RocoEdgeGafBundle.PET_COMBAT)):
		return
	if _plan_future_pet_ids.has(asset_id):
		return
	_plan_horizon_pet_ids.erase(asset_id)
	_plan_full_pet_ids.erase(asset_id)
	var full_key := _pet_key(asset_id, RocoEdgeGafBundle.PET_COMBAT)
	_plan_combat_warm_allowlist.erase(asset_id)
	_pet_warm_queue.erase(asset_id)
	_plan_warm_key_order.erase(full_key)
	_entry_warm_queue.erase(asset_id)
	_overflow_warm_keys.erase(full_key)
	_cache_blocked_warm_keys.erase(full_key)
	_pinned_pet_bundles.erase("h5-pet:%d" % asset_id)
	for preparation: int in [RocoEdgeGafBundle.PET_OPENING, RocoEdgeGafBundle.PET_SWITCH]:
		var entry_key := _pet_key(asset_id, preparation)
		_pending_entry_scope_aliases.erase(entry_key)
	_prune_terminal_warm_failures()
	_refresh_preparation_horizon()
	_pump_warm_requests()

func _refresh_preparation_horizon() -> void:
	if (
		_preparation_owner == null
		and _plan_horizon_pet_ids.is_empty()
		and _plan_skill_ids.is_empty()
		and _plan_ball_ids.is_empty()
		and not _plan_includes_shared_effects
		and not _opening_common_ball_horizon_active
	):
		return
	if not _ensure_preparation_owner():
		return
	var aliases: Array[String] = []
	for id: int in _plan_horizon_pet_ids:
		var full_key := _pet_key(id, RocoEdgeGafBundle.PET_COMBAT)
		_append_preparation_alias(aliases, full_key)
		if _full_pet_bundle_ready(id):
			continue
		for preparation: int in [RocoEdgeGafBundle.PET_OPENING, RocoEdgeGafBundle.PET_SWITCH]:
			var entry_key := _pet_key(id, preparation)
			if _pending_entry_scope_aliases.has(entry_key) or _bundle_has(entry_key):
				_append_preparation_alias(aliases, entry_key)
	for id: int in _plan_skill_ids:
		var skill_path := _skill_path(id)
		if _effect_is_future(skill_path): _append_preparation_alias(aliases, skill_path)
	for id: int in _plan_ball_ids:
		var ball_path := _ball_path(id)
		if _effect_is_future(ball_path): _append_preparation_alias(aliases, ball_path)
	if _opening_common_ball_horizon_active and _common_ball_warm_intent != null:
		_append_preparation_alias(aliases, _common_ball_warm_intent.key)
	if _plan_includes_shared_effects: _append_preparation_alias(aliases, SHARED_EFFECTS_PATH)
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
	if _has_effect_horizon == (horizon != null) and _future_skill_paths == skills and _future_ball_paths == balls: return
	_has_effect_horizon = horizon != null
	_future_skill_paths = skills
	_future_ball_paths = balls
	_prune_plan_warm_queues()
	_prune_cache_blocked_intents()
	_refresh_preparation_horizon()
	_pump_warm_requests()

func _effect_is_future(key: String) -> bool:
	return not _has_effect_horizon or _future_skill_paths.has(key) or _future_ball_paths.has(key)

func _record_admitted_preparation_horizon(aliases: Array[String]) -> void:
	var released_alias := false
	for previous_alias: String in _admitted_preparation_aliases:
		if not aliases.has(previous_alias):
			released_alias = true
	_admitted_preparation_aliases = aliases.duplicate()
	if released_alias: _retry_cache_blocked_intents()

func _full_pet_bundle_ready(asset_id: int) -> bool:
	var bundle: Object = _bundle_get(_pet_key(asset_id, RocoEdgeGafBundle.PET_COMBAT))
	return bundle != null and (not bundle is RocoEdgeGafBundle or bundle.texture_upload_status() == RocoEdgeGafBundle.TEXTURES_READY)

func _reserve_pending_entry_scope(key: String, asset_id: int, preparation: int) -> void:
	if (
		asset_id <= 0
		or not _plan_horizon_pet_ids.has(asset_id)
		or preparation not in [RocoEdgeGafBundle.PET_OPENING, RocoEdgeGafBundle.PET_SWITCH]
	):
		return
	_pending_entry_scope_aliases[key] = true
	_refresh_preparation_horizon()

func _settle_pending_entry_scope(key: String) -> void:
	if not _pending_entry_scope_aliases.has(key): return
	_pending_entry_scope_aliases.erase(key)
	_refresh_preparation_horizon()

func _exit_tree() -> void:
	bind(null)

func reset(keep_cache := true) -> void:
	end_battle_lease()
	_source_contract_deadline.stop()
	if not _source_contract_completed:
		_source_contract_completed = true
		_source_contract_error = "战斗源预取已取消"
		source_contract_settled.emit(_source_contract_error)
	_source_warm_started = false
	_source_warm_roster = null
	var source_request := _source_warm_request
	_source_warm_request = -1
	if source_request > 0 and _host != null: _host.cancel_asset_request(source_request)
	_clear_preparation_horizon()
	_release_committed_pet_consumer()
	_committed_pet_queue.clear()
	_committed_pet_forecast = null
	_generation += 1
	_required_bundle_queue.clear()
	_active_bundle_bindings.clear()
	_active_bundle_key_counts.clear()
	_pet_warm_queue.clear()
	_entry_warm_queue.clear()
	_skill_warm_queue.clear()
	_ball_warm_queue.clear()
	_overflow_warm_keys.clear()
	_cache_blocked_warm_keys.clear()
	_replay_warm_queue.clear()
	_replay_warm_paused = false
	_terminal_warm_failures.clear()
	_terminal_warm_failures_saturated = false
	_plan_combat_warm_allowlist_active = false
	_plan_combat_warm_allowlist.clear()
	_plan_horizon_pet_ids.clear()
	_plan_future_pet_ids.clear()
	_applied_forecast = null
	_common_ball_warm_intent = null
	_opening_common_ball_horizon_active = false
	_plan_full_pet_ids.clear()
	_plan_skill_ids.clear()
	_plan_ball_ids.clear()
	_plan_warm_key_order.clear()
	_has_effect_horizon = false
	_future_skill_paths.clear()
	_future_ball_paths.clear()
	_plan_includes_shared_effects = false
	_pending_entry_scope_aliases.clear()
	_shared_effect_warm_pending = false
	_shared_effect_warm_failed_generation = -1
	_shared_effect_warm_join = null
	_pet_warming_key = ""
	_cancel_pending_bundle_requests(true)
	var stopped := _warming_keys.values()
	_warming_keys.clear()
	for id: int in stopped: bundle_request_settled.emit(id)
	for load: TextureLoad in _texture_loads.duplicate(): _finish_texture_load(load, "GAF 纹理准备已取消。")
	_loads.clear()
	_pinned_pet_bundles.clear()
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
	_applied_forecast = null
	_pinned_pet_bundles.clear()
	for pet: RocoEdgeCombatPresentationPetPreload in preloads.pets():
		_pinned_pet_bundles["h5-pet:%d" % pet.base_asset_spirit_id()] = true
		for id: int in pet.form_asset_spirit_ids():
			_pinned_pet_bundles["h5-pet:%d" % id] = true
	if prepare_base_combat_assets:
		var legacy_skills := _positive_unique_ids(PackedInt64Array(preloads.skill_asset_ids()), "legacy skill candidate")
		_apply_plan_warm_intent(priority_combat_asset_ids, priority_combat_asset_ids, legacy_skills, [], true, true, priority_combat_asset_ids, [])
	# Start a known incoming pet's small entry scope while preceding cues play.
	for pet: RocoEdgeCombatPresentationPetPreload in preloads.pets():
		var id := pet.base_asset_spirit_id()
		var full: Object = _bundle_get(_pet_key(id, RocoEdgeGafBundle.PET_COMBAT))
		var ready: bool = full != null and (not full is RocoEdgeGafBundle or full.texture_upload_status() == RocoEdgeGafBundle.TEXTURES_READY)
		if not ready and not _bundle_has(_pet_key(id, RocoEdgeGafBundle.PET_OPENING)):
			if not _entry_warm_queue.has(id) and _entry_warm_queue.size() < 16: _entry_warm_queue.append(id)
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
	if (
		_applied_forecast != null
		and _applied_forecast.prepare_full == prepare_full
		and not _applied_forecast.uses_ordered_intents
		and _same_common_ball_intent(_applied_forecast.common_ball_intent, _common_ball_warm_intent)
		and _applied_forecast.priority_pet_ids == priority_pet_ids
		and _applied_forecast.forecast.same_plan(forecast)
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
	_applied_forecast = AppliedForecast.new(forecast, prepare_full, priority_pet_ids, false, _common_ball_warm_intent)
	_pinned_pet_bundles.clear()
	for id: int in actual_pet_ids: _pinned_pet_bundles["h5-pet:%d" % id] = true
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
	if (
		_applied_forecast != null
		and _applied_forecast.prepare_full == prepare_full
		and _applied_forecast.uses_ordered_intents
		and _same_common_ball_intent(_applied_forecast.common_ball_intent, common_ball_intent)
		and _applied_forecast.forecast.same_plan(forecast)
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
	_common_ball_warm_intent = common_ball_intent
	_applied_forecast = AppliedForecast.new(forecast, prepare_full, [], true, _common_ball_warm_intent)
	_pinned_pet_bundles.clear()
	for id: int in actual_pet_ids: _pinned_pet_bundles["h5-pet:%d" % id] = true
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

func _common_ball_intent_from(shared_resources: RocoEdgeCombatSharedResourcePreparation) -> CommonBallWarmIntent:
	if shared_resources == null: return null
	var asset_source: RocoEdgeCombatOptionalNumber = shared_resources.common_ball_effect_asset_id()
	if asset_source == null: return null
	return CommonBallWarmIntent.new(int(asset_source.value()))

func _same_common_ball_intent(left: CommonBallWarmIntent, right: CommonBallWarmIntent) -> bool:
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
	_has_effect_horizon = false
	_future_skill_paths.clear()
	_future_ball_paths.clear()
	var retained_common_key := _common_ball_warm_intent.key if _common_ball_warm_intent != null else ""
	var ordered_pets: Array[int] = []
	if prepare_full:
		for id: int in priority_pet_ids:
			if pet_ids.has(id) and not ordered_pets.has(id): ordered_pets.append(id)
		for id: int in pet_ids:
			if not ordered_pets.has(id): ordered_pets.append(id)
	_plan_full_pet_ids = ordered_pets
	_plan_horizon_pet_ids = horizon_pet_ids.duplicate()
	_plan_future_pet_ids = future_pet_ids.duplicate()
	_plan_combat_warm_allowlist.clear()
	_plan_combat_warm_allowlist_active = true
	for id: int in ordered_pets:
		_plan_combat_warm_allowlist[id] = true
	_plan_skill_ids.clear()
	for id: int in skill_ids:
		if not _plan_skill_ids.has(id): _plan_skill_ids.append(id)
	_plan_ball_ids.clear()
	for id: int in ball_ids:
		if not _plan_ball_ids.has(id): _plan_ball_ids.append(id)
	_plan_warm_key_order.clear()
	if not ordered_warm_keys.is_empty():
		_plan_warm_key_order = ordered_warm_keys.duplicate()
	else:
		for id: int in ordered_pets:
			_plan_warm_key_order.append(_pet_key(id, RocoEdgeGafBundle.PET_COMBAT))
		for id: int in _plan_skill_ids:
			_plan_warm_key_order.append(_skill_path(id))
		for id: int in _plan_ball_ids:
			_plan_warm_key_order.append(_ball_path(id))
	# The common ball is optional and persistent, while ordered intents represent
	# dependencies selected for this playback horizon. Keep it behind those keys.
	if not retained_common_key.is_empty() and not _plan_warm_key_order.has(retained_common_key):
		_plan_warm_key_order.append(retained_common_key)
	_plan_includes_shared_effects = include_shared_effects
	_prune_terminal_warm_failures()
	_prune_plan_warm_queues()
	_rebuild_plan_warm_queues()
	_prune_cache_blocked_intents()
	_refresh_preparation_horizon()
	if _plan_includes_shared_effects:
		_request_shared_effect_warm(_generation)
	else:
		_shared_effect_warm_pending = false
	_pump_warm_requests()

func _skill_path(id: int) -> String:
	return "gaf/skill/%d/%d.gaf.bin" % [id, id]

func _ball_path(id: int) -> String:
	return "gaf/effect/%d/%d.gaf.bin" % [id, id]

func _plan_has_full_pet_key(key: String) -> bool:
	if not _is_full_pet_bundle_key(key): return false
	var id := key.trim_prefix("h5-pet:").to_int()
	return _plan_full_pet_ids.has(id)

func _plan_has_skill_key(key: String) -> bool:
	if not key.begins_with("gaf/skill/"): return false
	for id: int in _plan_skill_ids:
		if key == _skill_path(id): return true
	return false

func _plan_has_ball_key(key: String) -> bool:
	if not key.begins_with("gaf/effect/"): return false
	for id: int in _plan_ball_ids:
		if key == _ball_path(id): return true
	return false

func _prune_plan_warm_queues() -> void:
	var retained_pets: Array[int] = []
	for id: int in _pet_warm_queue:
		if _plan_combat_warm_allowlist.has(id) and not retained_pets.has(id): retained_pets.append(id)
	_pet_warm_queue = retained_pets
	var retained_skills: Array[int] = []
	for id: int in _skill_warm_queue:
		if _plan_skill_ids.has(id) and _effect_is_future(_skill_path(id)) and not retained_skills.has(id): retained_skills.append(id)
	_skill_warm_queue = retained_skills
	var retained_balls: Array[int] = []
	for id: int in _ball_warm_queue:
		var is_common := _common_ball_warm_intent != null and id == _common_ball_warm_intent.asset_id
		if ((_plan_ball_ids.has(id) and _effect_is_future(_ball_path(id))) or is_common) and not retained_balls.has(id): retained_balls.append(id)
	_ball_warm_queue = retained_balls
	var retained_overflow: Array[String] = []
	for key: String in _overflow_warm_keys:
		if _plan_allows_warm_key(key) and not retained_overflow.has(key): retained_overflow.append(key)
	_overflow_warm_keys = retained_overflow

func _rebuild_plan_warm_queues() -> void:
	_pet_warm_queue.clear()
	_skill_warm_queue.clear()
	_ball_warm_queue.clear()
	_overflow_warm_keys.clear()
	if _terminal_warm_failures_saturated: return
	for key: String in _plan_warm_key_order:
		if _is_bundle_key_active(key) or _bundle_has(key) or _warming_keys.has(key) or _loads.has(key) or _cache_blocked_warm_keys.has(key) or _terminal_warm_failures.has(key):
			continue
		if not _queue_plan_warm_key(key):
			_record_overflow_warm_intent(key)

func _plan_allows_warm_key(key: String) -> bool:
	return (
		_plan_has_full_pet_key(key)
		or (_plan_has_skill_key(key) and _effect_is_future(key))
		or (_plan_has_ball_key(key) and _effect_is_future(key))
		or (_common_ball_warm_intent != null and key == _common_ball_warm_intent.key)
		or (_plan_includes_shared_effects and key == SHARED_EFFECTS_PATH)
	)

func _plan_needs_active_bundle(key: String) -> bool:
	if (
		_plan_has_full_pet_key(key)
		or _plan_has_skill_key(key)
		or _plan_has_ball_key(key)
		or (_plan_includes_shared_effects and key == SHARED_EFFECTS_PATH)
	):
		return true
	if _opening_common_ball_horizon_active and _common_ball_warm_intent != null and key == _common_ball_warm_intent.key:
		return true
	for id: int in _plan_horizon_pet_ids:
		if key == _pet_key(id, RocoEdgeGafBundle.PET_COMBAT): return true
	return false

func _record_overflow_warm_intent(key: String) -> void:
	if _overflow_warm_keys.has(key): return
	if _overflow_warm_keys.size() >= MAX_DEFERRED_OPTIONAL_WARMS:
		push_warning("GAF optional warm intent overflow exceeded its bounded logical queue")
		return
	_overflow_warm_keys.append(key)

func _record_cache_blocked_warm_intent(key: String) -> void:
	if _cache_blocked_warm_keys.has(key): return
	if _cache_blocked_warm_keys.size() >= MAX_DEFERRED_OPTIONAL_WARMS:
		push_warning("GAF cache-blocked optional intent exceeded its bounded logical queue")
		return
	_cache_blocked_warm_keys.append(key)

func _prune_cache_blocked_intents() -> void:
	var retained: Array[String] = []
	for key: String in _cache_blocked_warm_keys:
		if _plan_allows_warm_key(key) and not retained.has(key): retained.append(key)
	_cache_blocked_warm_keys = retained

func _record_terminal_warm_failure(key: String, error: String) -> void:
	if not _plan_allows_warm_key(key) or _terminal_warm_failures.has(key): return
	if _terminal_warm_failures.size() >= MAX_DEFERRED_OPTIONAL_WARMS:
		_terminal_warm_failures_saturated = true
		push_warning("GAF optional terminal failure map is full; optional warming is paused until reset")
		return
	var message := error.left(256) if not error.is_empty() else "Optional GAF warm settled without a bundle."
	_terminal_warm_failures[key] = message

func _prune_terminal_warm_failures() -> void:
	for key: String in _terminal_warm_failures.keys():
		if not _plan_allows_warm_key(key): _terminal_warm_failures.erase(key)

func _retry_cache_blocked_intents() -> void:
	for key: String in _cache_blocked_warm_keys.duplicate():
		if not _plan_allows_warm_key(key):
			_cache_blocked_warm_keys.erase(key)
			continue
		if _is_bundle_key_active(key): continue
		if key == SHARED_EFFECTS_PATH and _shared_effect_warm_failed_generation == _generation:
			_cache_blocked_warm_keys.erase(key)
			continue
		if _queue_plan_warm_key(key):
			_cache_blocked_warm_keys.erase(key)
		else:
			_record_overflow_warm_intent(key)
	_ensure_common_ball_optional_warm()

## Keep the public common-ball asset warm only as bounded optional work. It is
## hard-reserved only while opening preparation is explicitly active or when a
## typed event independently includes the same asset as a ball dependency.
func _ensure_common_ball_optional_warm() -> void:
	if _common_ball_warm_intent == null or _host == null or not is_instance_valid(_host): return
	var key := _common_ball_warm_intent.key
	if (
		_is_bundle_key_active(key)
		or _bundle_has(key)
		or _warming_keys.has(key)
		or _loads.has(key)
		or _cache_blocked_warm_keys.has(key)
		or _terminal_warm_failures_saturated
		or _terminal_warm_failures.has(key)
	):
		return
	if not _plan_warm_key_order.has(key): _plan_warm_key_order.append(key)
	if _is_plan_warm_key_queued(key): return
	if not _queue_plan_warm_key(key): _record_overflow_warm_intent(key)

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
			and _plan_allows_warm_key(released_key)
			and not _is_bundle_key_active(released_key)
			and not _cache_blocked_warm_keys.has(released_key)
		):
			if released_key == SHARED_EFFECTS_PATH:
				_shared_effect_warm_pending = true
			elif not _queue_plan_warm_key(released_key):
				_record_overflow_warm_intent(released_key)
	_promote_overflow_warm_intents()
	_pump_warm_requests()

func _queue_plan_warm_key(key: String) -> bool:
	if _is_bundle_key_active(key): return true
	if _terminal_warm_failures_saturated or _terminal_warm_failures.has(key): return true
	if key == SHARED_EFFECTS_PATH:
		if not _plan_includes_shared_effects: return false
		_request_shared_effect_warm(_generation)
		return true
	for id: int in _plan_full_pet_ids:
		if key != _pet_key(id, RocoEdgeGafBundle.PET_COMBAT): continue
		if _pet_warm_queue.has(id) or _pet_warming_key == key or _warming_keys.has(key) or _loads.has(key) or _bundle_has(key): return true
		if _pet_warm_queue.size() >= 16: return false
		_pet_warm_queue.append(id)
		_append_plan_warm_key_order(key)
		return true
	for id: int in _plan_skill_ids:
		if key != _skill_path(id): continue
		if _warming_keys.has(key) or _loads.has(key) or _bundle_has(key) or _skill_warm_queue.has(id): return true
		if _skill_warm_queue.size() >= MAX_BUNDLE_CACHE_ENTRIES: return false
		_skill_warm_queue.append(id)
		_append_plan_warm_key_order(key)
		return true
	for id: int in _plan_ball_ids:
		if key != _ball_path(id): continue
		if _warming_keys.has(key) or _loads.has(key) or _bundle_has(key) or _ball_warm_queue.has(id): return true
		if _ball_warm_queue.size() >= MAX_BUNDLE_CACHE_ENTRIES: return false
		_ball_warm_queue.append(id)
		_append_plan_warm_key_order(key)
		return true
	if _common_ball_warm_intent != null and key == _common_ball_warm_intent.key:
		var common_id := _common_ball_warm_intent.asset_id
		if _warming_keys.has(key) or _loads.has(key) or _bundle_has(key) or _ball_warm_queue.has(common_id): return true
		if _ball_warm_queue.size() >= MAX_BUNDLE_CACHE_ENTRIES: return false
		_ball_warm_queue.append(common_id)
		_append_plan_warm_key_order(key)
		return true
	return false

func _append_plan_warm_key_order(key: String) -> void:
	if not _plan_warm_key_order.has(key): _plan_warm_key_order.append(key)

func _is_plan_warm_key_queued(key: String) -> bool:
	if _overflow_warm_keys.has(key): return true
	for id: int in _pet_warm_queue:
		if key == _pet_key(id, RocoEdgeGafBundle.PET_COMBAT): return true
	for id: int in _skill_warm_queue:
		if key == _skill_path(id): return true
	for id: int in _ball_warm_queue:
		if key == _ball_path(id): return true
	return false

func _next_ordered_warm_key(allow_full_pet: bool) -> String:
	# The legacy fixture surface retains its category FIFO. Only a shared
	# ordered forecast defines the cross-category playback dependency order.
	if _applied_forecast == null or not _applied_forecast.uses_ordered_intents:
		for id: int in _pet_warm_queue:
			return _pet_key(id, RocoEdgeGafBundle.PET_COMBAT) if allow_full_pet else ""
		if _has_full_pet_warm_work(): return ""
		for id: int in _skill_warm_queue: return _skill_path(id)
		for id: int in _ball_warm_queue: return _ball_path(id)
		return ""
	for key: String in _plan_warm_key_order:
		if not _is_plan_warm_key_queued(key): continue
		if _is_full_pet_bundle_key(key) and (not allow_full_pet or not _pet_is_at_committed_frontier(key)): return ""
		return key
	for id: int in _pet_warm_queue:
		if allow_full_pet and _pet_is_at_committed_frontier(_pet_key(id, RocoEdgeGafBundle.PET_COMBAT)): return _pet_key(id, RocoEdgeGafBundle.PET_COMBAT)
		return ""
	for id: int in _skill_warm_queue:
		return _skill_path(id)
	for id: int in _ball_warm_queue:
		return _ball_path(id)
	for key: String in _overflow_warm_keys:
		if _is_full_pet_bundle_key(key) and (not allow_full_pet or not _pet_is_at_committed_frontier(key)): continue
		return key
	return ""

func _pet_is_at_committed_frontier(key: String) -> bool:
	if _committed_pet_queue.is_empty(): return true
	for id: int in _plan_future_pet_ids:
		if key == _pet_key(id, RocoEdgeGafBundle.PET_COMBAT): return key == _committed_pet_queue.front()
	return true

func _remove_plan_warm_key(key: String) -> void:
	_overflow_warm_keys.erase(key)
	for id: int in _pet_warm_queue.duplicate():
		if key == _pet_key(id, RocoEdgeGafBundle.PET_COMBAT):
			_pet_warm_queue.erase(id)
	for id: int in _skill_warm_queue.duplicate():
		if key == _skill_path(id):
			_skill_warm_queue.erase(id)
	for id: int in _ball_warm_queue.duplicate():
		if key == _ball_path(id):
			_ball_warm_queue.erase(id)

func _queued_pet_id(key: String) -> int:
	for id: int in _plan_full_pet_ids:
		if key == _pet_key(id, RocoEdgeGafBundle.PET_COMBAT): return id
	for id: int in _pet_warm_queue:
		if key == _pet_key(id, RocoEdgeGafBundle.PET_COMBAT): return id
	return -1

func _queued_skill_id(key: String) -> int:
	for id: int in _plan_skill_ids:
		if _skill_path(id) == key: return id
	for id: int in _skill_warm_queue:
		if key == _skill_path(id): return id
	return -1

func _queued_ball_id(key: String) -> int:
	for id: int in _plan_ball_ids:
		if _ball_path(id) == key: return id
	for id: int in _ball_warm_queue:
		if key == _ball_path(id): return id
	if _common_ball_warm_intent != null and key == _common_ball_warm_intent.key:
		return _common_ball_warm_intent.asset_id
	return -1

func _promote_overflow_warm_intents() -> void:
	for key: String in _overflow_warm_keys.duplicate():
		if not _plan_allows_warm_key(key):
			_overflow_warm_keys.erase(key)
			continue
		if _queue_plan_warm_key(key):
			_overflow_warm_keys.erase(key)
			_cache_blocked_warm_keys.erase(key)

# Returns a decoded bundle object on success or a String error message.
func pet(id: int, preparation := RocoEdgeGafBundle.PET_COMBAT) -> Variant:
	return await _load_pet_bundle(id, preparation, _generation)

func warm_combat_pet(id: int) -> void:
	if _plan_combat_warm_allowlist_active and not _plan_combat_warm_allowlist.has(id): return
	_enqueue_combat_pet_warm(id)
	_pump_warm_requests()

func _enqueue_combat_pet_warm(id: int) -> void:
	var key := _pet_key(id, RocoEdgeGafBundle.PET_COMBAT)
	if _is_bundle_key_active(key) or _bundle_has(key) or _warming_keys.has(key) or _loads.has(key) or _cache_blocked_warm_keys.has(key) or _terminal_warm_failures_saturated or _terminal_warm_failures.has(key): return
	if not _pet_warm_queue.has(id) and _pet_warm_queue.size() < 16:
		_pet_warm_queue.append(id)
		_append_plan_warm_key_order(key)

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
	if manifest == null: return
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
	for queued: ReplayWarmIntent in _replay_warm_queue:
		if queued.kind == kind and queued.asset_id == asset_id: return
	if _replay_warm_queue.size() >= MAX_REPLAY_WARM_INTENTS:
		push_warning("回放资源预载意图超出有界队列容量")
		return
	_replay_warm_queue.append(ReplayWarmIntent.new(kind, asset_id, first_position))
	_pump_warm_requests()

func set_replay_warm_paused(paused: bool) -> void:
	if _replay_warm_paused == paused: return
	_replay_warm_paused = paused
	if not paused: _pump_warm_requests()

func _pump_replay_warms() -> void:
	if _replay_warm_paused: return
	while not _replay_warm_queue.is_empty():
		var intent: ReplayWarmIntent = _replay_warm_queue.front()
		if _warm_replay_intent(intent) == WarmAdmission.BUSY: break
		_replay_warm_queue.pop_front()

func _warm_replay_intent(intent: ReplayWarmIntent) -> WarmAdmission:
	match intent.kind:
		RocoEdgeReplayResourceUse.PET:
			return _warm_bundle(
				_pet_key(intent.asset_id, RocoEdgeGafBundle.PET_COMBAT),
				"",
				intent.asset_id,
				_generation,
				RocoEdgeGafBundle.PET_COMBAT
			)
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
	# At most one optional full pet is decoded/uploaded at a time. Entry
	# preparation and required requests retain their independent admission.
	if _pumping_warm_requests or _host == null: return
	_pumping_warm_requests = true
	_pump_required_requests()
	if not _required_bundle_queue.is_empty():
		_pumping_warm_requests = false
		return
	# Capacity pressure defers queue entries; it must never consume them.
	while _warming_keys.size() < MAX_WARM_REQUESTS and _pending_bundle_requests.size() < maxi(0, _request_timers.size() - 4):
		if not _entry_warm_queue.is_empty():
			var id: int = _entry_warm_queue.pop_front()
			if _warm_bundle(_pet_key(id, RocoEdgeGafBundle.PET_SWITCH), "", id, _generation, RocoEdgeGafBundle.PET_SWITCH) == WarmAdmission.BUSY:
				_entry_warm_queue.push_front(id)
				break
		elif _shared_effect_warm_pending and not _has_full_pet_warm_work():
			if _pump_shared_effect_warm(_generation) == WarmAdmission.BUSY: break
		else:
			var next_key := _next_ordered_warm_key(_pet_warming_key.is_empty())
			if next_key.is_empty(): break
			var outcome := _start_ordered_warm_key(next_key)
			if outcome == WarmAdmission.BUSY: break
		_promote_overflow_warm_intents()
	_pump_replay_warms()
	_pumping_warm_requests = false
	_try_source_warm()

func _start_ordered_warm_key(key: String) -> WarmAdmission:
	var pet_id := _queued_pet_id(key)
	var skill_id := _queued_skill_id(key)
	var ball_id := _queued_ball_id(key)
	if _is_bundle_key_active(key) or _bundle_has(key) or _warming_keys.has(key) or _loads.has(key):
		_remove_plan_warm_key(key)
		return WarmAdmission.ACCEPTED
	if _is_full_pet_bundle_key(key):
		if pet_id <= 0:
			_remove_plan_warm_key(key)
			return WarmAdmission.REJECTED
		if _plan_combat_warm_allowlist_active and not _plan_combat_warm_allowlist.has(pet_id):
			_remove_plan_warm_key(key)
			return WarmAdmission.ACCEPTED
		_pet_warming_key = key
		var pet_outcome := _warm_bundle(key, "", pet_id, _generation)
		if pet_outcome != WarmAdmission.ACCEPTED: _pet_warming_key = ""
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
	if not _pet_warming_key.is_empty() or not _pet_warm_queue.is_empty(): return true
	for key: String in _loads.keys():
		if not _is_full_pet_bundle_key(key): continue
		var load: ResourceLoad = _loads[key]
		# A settled pending consumer owns data, not the decode/upload lane.
		if not load.settled: return true
		if load.bundle is RocoEdgeGafBundle and _active_texture_load(load.bundle as RocoEdgeGafBundle, _generation) != null: return true
	for key: String in _warming_keys.keys():
		if _is_full_pet_bundle_key(key): return true
	if _texture_loads.is_empty(): return false
	for key: String in _cache_keys():
		if not _is_full_pet_bundle_key(key): continue
		var bundle: Object = _bundle_get(key)
		if bundle is RocoEdgeGafBundle and _active_texture_load(bundle as RocoEdgeGafBundle, _generation) != null:
			return true
	return false

func _is_full_pet_bundle_key(key: String) -> bool:
	return key.begins_with("h5-pet:") and key.trim_prefix("h5-pet:").find(":") < 0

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
	if generation == _generation and _pet_warming_key == key:
		_pet_warming_key = ""
		_promote_overflow_warm_intents()
		_pump_warm_requests()

func _pet_key(id: int, preparation: int) -> String:
	var base := "h5-pet:%d" % id
	match preparation:
		RocoEdgeGafBundle.PET_OPENING: return base + ":opening"
		RocoEdgeGafBundle.PET_SWITCH: return base + ":switch"
		RocoEdgeGafBundle.PET_IDLE: return base + ":idle"
	return base

func _is_pinned(key: String) -> bool:
	return key.begins_with("h5-pet:") and _pinned_pet_bundles.has("h5-pet:" + key.get_slice(":", 1))

func _shared_cache() -> bool:
	return is_instance_valid(_host) and _host.has_method("retained_gaf_bundle")

func _bundle_get(key: String) -> Object:
	return _host.retained_gaf_bundle("combat:" + key) if _shared_cache() else _bundle_manifests.get(key)

func _bundle_has(key: String) -> bool:
	return _bundle_get(key) != null

func _cache_keys() -> Array[String]:
	if not _shared_cache(): return _bundle_manifests.keys()
	var keys: Array[String] = []
	for key: String in _host.retained_gaf_keys("combat:"): keys.append(key.trim_prefix("combat:"))
	return keys

func _cached_bundle(key: String) -> Object:
	if _shared_cache(): return _bundle_get(key)
	if not _bundle_has(key): return null
	var bundle: Object = _bundle_get(key)
	# Dictionary insertion order is the LRU order. Cache hits refresh it too.
	_bundle_manifests.erase(key)
	_bundle_manifests[key] = bundle
	return bundle

func _erase_bundle(key: String) -> void:
	if _shared_cache():
		_host.release_gaf_bundle("combat:" + key)
		return
	_bundle_cache_bytes -= int(_bundle_sizes[key])
	_bundle_sizes.erase(key)
	_bundle_manifests.erase(key)

func bundle(path: String) -> Variant:
	return await _load_bundle(path, _generation)

func textures(bundle: Object) -> String:
	return await _prepare_bundle_textures(bundle, _generation)

func stats() -> Vector3i:
	return Vector3i(_pending_bundle_requests.size(), _cache_keys().size(), int(_host.media_resource_bytes()) if _shared_cache() else _bundle_cache_bytes)

func _acquire_request_timer() -> Timer:
	var used: Array[Timer] = []
	for pending: PendingBundleRequest in _pending_bundle_requests.values():
		used.append(pending.timer)
	for timer in _request_timers:
		if not used.has(timer): return timer
	return null

func _warm_skill_bundles(ids: Array[int], generation: int) -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_warm_skill_bundles"): return
	if generation != _generation: return
	_skill_warm_queue.clear()
	for value: int in ids:
		var asset_id: int = value
		var path := "gaf/skill/%d/%d.gaf.bin" % [asset_id, asset_id]
		if _is_bundle_key_active(path) or _bundle_has(path) or _warming_keys.has(path) or _loads.has(path) or _skill_warm_queue.has(asset_id): continue
		if _skill_warm_queue.size() >= MAX_BUNDLE_CACHE_ENTRIES:
			push_warning("GAF 可选技能预载队列容量不足")
			break
		_skill_warm_queue.append(asset_id)
		_append_plan_warm_key_order(path)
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
					_shared_effect_warm_join = SharedEffectWarmJoin.new(generation, cached)
					_shared_effect_warm_pending = _active_texture_load(cached as RocoEdgeGafBundle, generation) == null
		else:
			_shared_effect_warm_join = null
		return
	if _warming_keys.has(SHARED_EFFECTS_PATH):
		_shared_effect_warm_pending = false
		_shared_effect_warm_join = null
		return
	if _loads.has(SHARED_EFFECTS_PATH):
		_shared_effect_warm_pending = false
		_shared_effect_warm_join = SharedEffectWarmJoin.new(generation)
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

func _resume_shared_effect_warm_after_required_load(join: SharedEffectWarmJoin) -> void:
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
	_shared_effect_warm_join = SharedEffectWarmJoin.new(generation, bundle)
	if _active_texture_load(bundle, generation) != null:
		_shared_effect_warm_pending = false
		return WarmAdmission.ACCEPTED
	var load := _start_texture_load(bundle, generation, false)
	if generation != _generation: return WarmAdmission.ACCEPTED
	if load == null: return WarmAdmission.BUSY
	_shared_effect_warm_pending = false
	return WarmAdmission.ACCEPTED

func _fail_shared_effect_warm(generation: int) -> void:
	if generation != _generation: return
	_shared_effect_warm_pending = false
	_shared_effect_warm_failed_generation = generation
	_shared_effect_warm_join = null

func _warm_bundle(key: String, path: String, pet_id: int, generation: int, preparation := RocoEdgeGafBundle.PET_COMBAT) -> WarmAdmission:
	if _terminal_warm_failures_saturated or _terminal_warm_failures.has(key): return WarmAdmission.REJECTED
	if _is_bundle_key_active(key): return WarmAdmission.ACCEPTED
	if _bundle_has(key) or _warming_keys.has(key) or _loads.has(key) or _cache_blocked_warm_keys.has(key): return WarmAdmission.ACCEPTED
	# Reserve authored timers for mandatory assets and playback deadlines.
	if _warming_keys.size() >= MAX_WARM_REQUESTS or _pending_bundle_requests.size() >= maxi(0, _request_timers.size() - 4): return WarmAdmission.BUSY
	if _host.has_method("can_schedule_gaf_warm_bundle"):
		if not _host.can_schedule_gaf_warm_bundle(): return WarmAdmission.BUSY
	elif _host.has_method("can_schedule_gaf_bundle") and not _host.can_schedule_gaf_bundle(): return WarmAdmission.BUSY
	var request_id: int = _host.allocate_asset_request_id()
	if request_id <= 0 or not _begin_bundle_request(request_id, generation):
		push_warning("GAF 可选预载请求容量不足：%s" % key)
		return WarmAdmission.BUSY
	var pending: PendingBundleRequest = _pending_bundle_requests[request_id]
	pending.warming_key = key
	var flight := ResourceLoad.new(key, generation)
	pending.load = flight
	_loads[key] = flight
	_join_committed_pet_consumer(flight)
	_warming_keys[key] = request_id
	if pet_id > 0: _reserve_pending_entry_scope(key, pet_id, preparation)
	var accepted: bool
	if _host.has_method("warm_gaf_bundle"):
		if pet_id > 0: accepted = _host.warm_gaf_pet_prepared_bundle(request_id, pet_id, preparation)
		elif _host.has_method("warm_gaf_combat_effect_bundle"): accepted = _host.warm_gaf_combat_effect_bundle(request_id, path)
		else: accepted = _host.warm_gaf_bundle(request_id, path)
	else:
		accepted = _request_required_bundle(request_id, path, pet_id, preparation)
	if not accepted: _finish_bundle_request(request_id, BundleRequestResult.new(null, "宿主拒绝资源预载：%s" % key))
	return WarmAdmission.ACCEPTED if accepted else WarmAdmission.REJECTED

func _prepare_bundle_textures(bundle: Object, generation: int, required := true) -> String:
	if not bundle is RocoEdgeGafBundle:
		return "" # Deterministic test seam owns no native GPU uploads.
	if generation != _generation: return "GAF 纹理准备已取消。"
	match bundle.texture_upload_status():
		RocoEdgeGafBundle.TEXTURES_READY: return ""
		RocoEdgeGafBundle.TEXTURES_FAILED: return str(bundle.texture_upload_error())
	var load := _start_texture_load(bundle as RocoEdgeGafBundle, generation, required)
	if load == null:
		if generation != _generation: return "GAF 纹理准备已取消。"
		return TEXTURE_TIMER_CAPACITY_ERROR
	while not load.settled:
		await texture_upload_settled
	return load.error

func _active_texture_load(bundle: RocoEdgeGafBundle, generation: int) -> TextureLoad:
	for candidate: TextureLoad in _texture_loads:
		if candidate.bundle == bundle and candidate.generation == generation and not candidate.settled:
			return candidate
	return null

func _start_texture_load(bundle: RocoEdgeGafBundle, generation: int, required: bool) -> TextureLoad:
	if generation != _generation: return null
	var load := _active_texture_load(bundle, generation)
	if load != null:
		if required and not load.required:
			load.required = true
			load.upload.promote_required()
			load.timer.start(float(LOAD_TIMEOUT_MSEC) / 1000.0)
		return load
	var timer: Timer
	for candidate in _texture_timers:
		if not _texture_loads.any(func(active: TextureLoad) -> bool: return active.timer == candidate):
			timer = candidate
			break
	var victim: TextureLoad = null
	if timer == null and required:
		# Optional warming must never consume the capacity a required opening
		# actor or effect needs. Retire one optional load and reuse its timer; the
		# optional caller receives a cancellation and can re-request on a genuine
		# required read later.
		for active: TextureLoad in _texture_loads:
			if not active.required:
				victim = active
				break
		if victim != null:
			timer = victim.timer
			_retire_texture_load(victim, "GAF 纹理准备让位给必需资源。")
	if timer == null: return null
	var priority := RocoEdgeMediaUpload.REQUIRED if required else RocoEdgeMediaUpload.OPTIONAL
	load = TextureLoad.new(bundle, timer, generation, required, _host.open_media_upload(priority))
	_texture_loads.append(load)
	timer.timeout.connect(_on_texture_timeout.bind(load), CONNECT_ONE_SHOT)
	timer.start(float(LOAD_TIMEOUT_MSEC) / 1000.0)
	if victim != null:
		texture_upload_settled.emit(victim.bundle)
	if load.generation == _generation and not load.settled:
		_upload_textures(load)
	return load

func _upload_textures(load: TextureLoad) -> void:
	while load.generation == _generation and not load.settled and is_inside_tree():
		if not load.required and _texture_loads.any(func(active: TextureLoad) -> bool: return active.required):
			await get_tree().process_frame
			continue
		var next_bytes := load.bundle.next_atlas_byte_size()
		if not load.upload.admit(Engine.get_process_frames(), next_bytes):
			await get_tree().process_frame
			continue
		var status := load.bundle.upload_next_atlas()
		match status:
			RocoEdgeGafBundle.TEXTURES_READY:
				_finish_texture_load(load, "")
				return
			RocoEdgeGafBundle.TEXTURES_FAILED:
				_finish_texture_load(load, str(load.bundle.texture_upload_error()))
				return
		# Several small textures can share this frame. The common byte/time
		# budget above determines when to yield, independent of texture count.
	_finish_texture_load(load, "GAF 纹理准备已取消。")

func _on_texture_timeout(load: TextureLoad) -> void:
	_finish_texture_load(load, "GAF 纹理准备超时。")

func _retire_texture_load(load: TextureLoad, error: String) -> bool:
	if load.settled: return false
	load.settled = true
	load.error = error
	load.upload.release()
	load.timer.stop()
	var callback := _on_texture_timeout.bind(load)
	if load.timer.timeout.is_connected(callback): load.timer.timeout.disconnect(callback)
	_texture_loads.erase(load)
	return true

func _finish_texture_load(load: TextureLoad, error: String) -> void:
	if not _retire_texture_load(load, error): return
	texture_upload_settled.emit(load.bundle)

func _load_pet_bundle(asset_spirit_id: int, preparation: int, generation: int) -> Variant:
	if generation != _generation: return "GAF 宠物资源请求已取消"
	var full_key := _pet_key(asset_spirit_id, RocoEdgeGafBundle.PET_COMBAT)
	var full: Object = _bundle_get(full_key)
	if full != null and (not full is RocoEdgeGafBundle or full.texture_upload_status() == RocoEdgeGafBundle.TEXTURES_READY):
		_terminal_warm_failures.erase(full_key)
		_consume_committed_pet_preparation(full_key)
		return _cached_bundle(full_key)
	var active_full := _active_bundle_for_key(full_key, generation)
	if active_full != null:
		_terminal_warm_failures.erase(full_key)
		_terminal_warm_failures.erase(_pet_key(asset_spirit_id, preparation))
		_consume_committed_pet_preparation(full_key)
		return active_full
	var key := _pet_key(asset_spirit_id, preparation)
	if preparation == RocoEdgeGafBundle.PET_SWITCH:
		var opening_key := _pet_key(asset_spirit_id, RocoEdgeGafBundle.PET_OPENING)
		if _bundle_has(opening_key): return _cached_bundle(opening_key)
		var active_opening := _active_bundle_for_key(opening_key, generation)
		if active_opening != null:
			_terminal_warm_failures.erase(opening_key)
			_terminal_warm_failures.erase(key)
			return active_opening
	var active_scope := _active_bundle_for_key(key, generation)
	if active_scope != null:
		_terminal_warm_failures.erase(key)
		return active_scope
	return await _load_owned(key, "", asset_spirit_id, generation, preparation)

func _load_bundle(path: String, generation: int) -> Variant:
	if generation != _generation: return "GAF bundle 请求已取消"
	if _bundle_has(path):
		_terminal_warm_failures.erase(path)
		return _cached_bundle(path)
	return await _load_owned(path, path, -1, generation)

func _request_required_bundle(request_id: int, path: String, pet_id: int, preparation: int) -> bool:
	if pet_id > 0: return _host.cache_gaf_pet_prepared_bundle(request_id, pet_id, preparation)
	if _host.has_method("cache_gaf_combat_effect_bundle"): return _host.cache_gaf_combat_effect_bundle(request_id, path)
	return _host.cache_gaf_bundle(request_id, path)

func _required_host_available() -> bool:
	return _host != null and (not _host.has_method("can_schedule_gaf_bundle") or _host.can_schedule_gaf_bundle())

func _pump_required_requests() -> void:
	if _pumping_required or _host == null: return
	_pumping_required = true
	while not _required_bundle_queue.is_empty():
		var intent: RequiredBundleIntent = _required_bundle_queue.front()
		var pending: PendingBundleRequest = _pending_bundle_requests.get(intent.request_id)
		if pending == null or pending.generation != _generation or pending.host != _host:
			_required_bundle_queue.pop_front()
			continue
		if not _required_host_available(): break
		_required_bundle_queue.pop_front()
		if _request_required_bundle(intent.request_id, intent.path, intent.pet_id, intent.preparation): continue
		# Admission may change after the availability check. A true rejection
		# keeps its structured failure; only capacity exhaustion is retained.
		if not _required_host_available():
			_required_bundle_queue.push_front(intent)
			break
		_finish_bundle_request(intent.request_id, BundleRequestResult.new(null, "宿主拒绝资源请求"))
	_pumping_required = false

func _load_owned(key: String, path: String, pet_id: int, generation: int, preparation := RocoEdgeGafBundle.PET_COMBAT) -> Variant:
	if generation != _generation: return "GAF 资源请求已取消：%s" % key
	if _bundle_has(key):
		_terminal_warm_failures.erase(key)
		var cached := _cached_bundle(key)
		_consume_committed_pet_preparation(key)
		return cached
	var active_bundle := _active_bundle_for_key(key, generation)
	if active_bundle != null:
		_terminal_warm_failures.erase(key)
		_consume_committed_pet_preparation(key)
		return active_bundle
	if _host == null: return "RuntimeHost 未绑定，无法加载 %s" % key
	var load: ResourceLoad = _loads.get(key)
	if load == null:
		var request_id: int = _host.allocate_asset_request_id()
		if request_id <= 0: return "宿主无法分配 GAF 请求：%s" % key
		if not _begin_bundle_request(request_id, generation): return "场景预置的 GAF 请求计时器容量不足"
		if pet_id > 0: _reserve_pending_entry_scope(key, pet_id, preparation)
		load = ResourceLoad.new(key, generation)
		load.required_waiters = 1
		_loads[key] = load
		_pending_bundle_requests[request_id].load = load
		_join_committed_pet_consumer(load)
		_required_bundle_queue.append(RequiredBundleIntent.new(request_id, path, pet_id, preparation))
		_pump_required_requests()
	else:
		if load.generation != generation: return "GAF 资源请求已取消：%s" % key
		load.required_waiters += 1
	while not load.settled and generation == _generation:
		await bundle_request_settled
	var result_bundle: Object = load.bundle
	var result_error := load.error
	if generation == _generation and _loads.get(key) == load: _consume_committed_pet_preparation(key)
	load.required_waiters = maxi(0, load.required_waiters - 1)
	if load.required_waiters == 0 and _loads.get(key) == load: _loads.erase(key)
	if generation != _generation: return "GAF 资源请求已取消：%s" % key
	if not result_error.is_empty(): return "GAF 资源 %s 加载失败：%s" % [key, result_error]
	return result_bundle

func _begin_bundle_request(request_id: int, generation: int) -> bool:
	var timer := _acquire_request_timer()
	if timer == null:
		return false
	_pending_bundle_requests[request_id] = PendingBundleRequest.new(_host, generation, timer)
	timer.timeout.connect(_on_bundle_timeout.bind(request_id), CONNECT_ONE_SHOT)
	timer.start(float(LOAD_TIMEOUT_MSEC) / 1000.0)
	return true

func _finish_bundle_request(request_id: int, result: BundleRequestResult) -> void:
	if not _pending_bundle_requests.has(request_id):
		return
	var pending: PendingBundleRequest = _pending_bundle_requests[request_id]
	_pending_bundle_requests.erase(request_id)
	_required_bundle_queue = _required_bundle_queue.filter(func(intent: RequiredBundleIntent) -> bool: return intent.request_id != request_id)
	pending.timer.stop()
	var callback := _on_bundle_timeout.bind(request_id)
	if pending.timer.timeout.is_connected(callback):
		pending.timer.timeout.disconnect(callback)
	if not pending.warming_key.is_empty():
		_finish_warm_bundle(request_id, pending.warming_key, result, pending.generation, pending)
		return
	var load: ResourceLoad = pending.load
	var join := _shared_effect_warm_join
	var shared_effect_intent := (
		load.key == SHARED_EFFECTS_PATH
		and load.generation == _generation
		and (
			(join != null and join.generation == load.generation)
			or _shared_effect_warm_pending
		)
	)
	load.bundle = result.bundle
	load.error = result.error
	if load.error.is_empty() and load.bundle == null:
		load.error = "资源返回了空 bundle"
	load.settled = true
	if load.required_waiters == 0 and _loads.get(load.key) == load: _loads.erase(load.key)
	var cached := true
	if load.error.is_empty() and load.generation == _generation:
		if load.bundle != null: _terminal_warm_failures.erase(load.key)
		cached = _cache_bundle(load.key, load.bundle, load.required_waiters > 0)
		if not cached and _plan_allows_warm_key(load.key):
			_record_cache_blocked_warm_intent(load.key)
		elif cached:
			_cache_blocked_warm_keys.erase(load.key)
	_settle_pending_entry_scope(load.key)
	if cached and load.error.is_empty() and load.generation == _generation:
		_refresh_preparation_horizon()
	if shared_effect_intent:
		_shared_effect_warm_pending = false
		if not load.error.is_empty():
			_fail_shared_effect_warm(load.generation)
		elif not cached:
			_record_cache_blocked_warm_intent(load.key)
			_shared_effect_warm_join = null
		elif load.bundle is RocoEdgeGafBundle and load.bundle.texture_upload_status() == RocoEdgeGafBundle.TEXTURES_PENDING:
			_shared_effect_warm_join = SharedEffectWarmJoin.new(load.generation, load.bundle)
			if _active_texture_load(load.bundle as RocoEdgeGafBundle, load.generation) == null:
				call_deferred("_resume_shared_effect_warm_after_required_load", _shared_effect_warm_join)
		else:
			_shared_effect_warm_join = null
	bundle_request_settled.emit(request_id)
	_pump_warm_requests()

func _settle_warm_resource_load(
	key: String,
	pending: PendingBundleRequest,
	bundle: Object,
	error: String,
	generation: int,
	retained: bool
) -> void:
	var load: ResourceLoad = pending.load
	if load == null: return
	load.bundle = bundle if error.is_empty() and generation == _generation and (retained or load.required_waiters > 0) else null
	load.error = error
	load.settled = true
	# A failed optional warm must not keep a committed-pet reservation pinned in
	# `_loads`, or the later mandatory SWITCH_IN would inherit the failed warm
	# instead of issuing a fresh required fetch.
	if not error.is_empty() and load.committed_pet_consumer:
		load.committed_pet_consumer = false
		load.required_waiters = maxi(0, load.required_waiters - 1)
	if load.required_waiters == 0 and _loads.get(key) == load: _loads.erase(key)

func _finish_warm_bundle(
	request_id: int,
	key: String,
	result: BundleRequestResult,
	generation: int,
	pending: PendingBundleRequest
) -> void:
	var error := result.error
	var bundle: Variant = result.bundle
	if error.is_empty() and not bundle is Object:
		error = "资源预载返回无效 bundle：%s" % key
	if error.is_empty() and bundle is RocoEdgeGafBundle and not _shared_cache():
		if bundle.texture_byte_size() + bundle.model_byte_size() > MAX_BUNDLE_CACHE_BYTES:
			error = "GAF 资源超出可选预载缓存预算：%s" % key
	if _warming_keys.get(key, -1) != request_id: return
	_warming_keys.erase(key)
	var retained := false
	var required_delivery := pending.load != null and pending.load.required_waiters > 0
	if error.is_empty() and generation == _generation:
		retained = _cache_bundle(key, bundle, required_delivery)
		if not retained:
			# Cache refusal remains blocked unless a required caller joined this
			# ResourceLoad, in which case that caller owns the exact decoded bundle.
			if _plan_allows_warm_key(key): _record_cache_blocked_warm_intent(key)
			if key == SHARED_EFFECTS_PATH:
				_shared_effect_warm_pending = false
				_shared_effect_warm_join = null
		else:
			_cache_blocked_warm_keys.erase(key)
		_settle_pending_entry_scope(key)
		_settle_warm_resource_load(key, pending, bundle as Object, "", generation, retained)
		_refresh_preparation_horizon()
	else:
		_settle_pending_entry_scope(key)
		if generation == _generation and not error.is_empty():
			_record_terminal_warm_failure(key, error)
		if key == SHARED_EFFECTS_PATH: _fail_shared_effect_warm(generation)
		_settle_warm_resource_load(key, pending, null, error, generation, false)
		push_warning("GAF 资源预载失败：%s" % error)
	bundle_request_settled.emit(request_id)
	_pump_warm_requests()
	# Optional GPU work needs cache admission. A joined concrete plan consumer
	# owns its counted pending delivery even when retention is refused.
	if error.is_empty() and generation == _generation and (retained or required_delivery):
		var upload_error := await _prepare_bundle_textures(bundle, generation, required_delivery)
		if generation == _generation and key == SHARED_EFFECTS_PATH and upload_error == TEXTURE_TIMER_CAPACITY_ERROR:
			_shared_effect_warm_join = SharedEffectWarmJoin.new(generation, bundle as RocoEdgeGafBundle)
			_shared_effect_warm_pending = true
			_pump_warm_requests()
		elif generation == _generation and not upload_error.is_empty():
			push_warning("GAF 纹理预载失败：%s" % upload_error)
			if key == SHARED_EFFECTS_PATH: _fail_shared_effect_warm(generation)
		if generation == _generation: _refresh_preparation_horizon()
		if generation == _generation and upload_error.is_empty() and key.ends_with(":switch"):
			warm_combat_pet(int(key.get_slice(":", 1)))
	_finish_pet_warm(key, generation)

func _cancel_bundle_request(request_id: int) -> void:
	if not _pending_bundle_requests.has(request_id):
		return
	var pending: PendingBundleRequest = _pending_bundle_requests[request_id]
	var host: Variant = pending.host
	var warming_key := pending.warming_key
	if not warming_key.is_empty():
		_warming_keys.erase(warming_key)
	if is_instance_valid(host) and host.has_method("cancel_gaf_bundle_request"):
		host.cancel_gaf_bundle_request(request_id)
	_finish_bundle_request(request_id, BundleRequestResult.new(null, "请求已取消"))
	if not warming_key.is_empty():
		bundle_request_settled.emit(request_id)

func _cancel_pending_bundle_requests(include_warming := false) -> void:
	for request_id: int in _pending_bundle_requests.keys():
		if not include_warming and not _pending_bundle_requests[request_id].warming_key.is_empty():
			continue
		_cancel_bundle_request(int(request_id))

func _on_bundle_timeout(request_id: int) -> void:
	if not _pending_bundle_requests.has(request_id):
		return
	var host: Variant = _pending_bundle_requests[request_id].host
	if is_instance_valid(host) and host.has_method("cancel_gaf_bundle_request"):
		host.cancel_gaf_bundle_request(request_id)
	_finish_bundle_request(request_id, BundleRequestResult.new(null, "下载超时"))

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
	while _bundle_manifests.size() >= MAX_BUNDLE_CACHE_ENTRIES or _bundle_cache_bytes + size > MAX_BUNDLE_CACHE_BYTES:
		var evictable: Array[String] = _cache_keys().filter(func(path: String) -> bool: return not _is_pinned(path))
		if evictable.is_empty(): return false
		# Prefer retiring optional effects over recently used pet entry bundles.
		var effects: Array[String] = evictable.filter(func(path: String) -> bool: return not str(path).begins_with("h5-pet:"))
		_erase_bundle(effects.front() if not effects.is_empty() else evictable.front())
	_bundle_manifests[key] = bundle
	_bundle_sizes[key] = size
	_bundle_cache_bytes += size
	_reconsider_common_after_retention(key)
	return true

## Admission may have evicted the soft common resource. Keep its intent queued;
## a refused attempt still waits for the existing capacity-restoration signals.
func _reconsider_common_after_retention(key: String) -> void:
	if _common_ball_warm_intent != null and key != _common_ball_warm_intent.key:
		_ensure_common_ball_optional_warm()

func _on_gaf_bundle_ready(request_id: int, _model_path: String, bundle: Object, origin_host: Variant) -> void:
	if origin_host != _host: return
	_finish_bundle_request(request_id, BundleRequestResult.new(bundle, ""))

func _on_gaf_bundle_failed(request_id: int, _model_path: String, error: RocoEdgeRuntimeError, origin_host: Variant) -> void:
	if origin_host != _host: return
	_finish_bundle_request(request_id, BundleRequestResult.new(null, error.message()))
