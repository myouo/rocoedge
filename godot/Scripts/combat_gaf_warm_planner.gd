extends RefCounted
class_name RocoEdgeCombatGafWarmPlanner

## Owns the optional-warm plan identity, its bounded queues, the terminal
## failure ledgers and the admission decisions that consume them. Host calls,
## bundle requests, cache eviction and signal emission stay with the resource
## facade; it executes what this planner admits.

## Admission verdict for one optional warm key. PROCEED means the facade issues
## the request; SATISFIED means existing state already covers the key.
enum Admit { PROCEED, SATISFIED, DEFERRED, REJECTED }

var _applied_forecast: RocoEdgeCombatGafResourceTypes.AppliedForecast
## The plan keeps ids only. Bundle keys and resource paths are pure functions of
## an id (`RocoEdgeCombatGafResourceTypes.pet_key`/`skill_path`/`ball_path`), so a
## parallel path ledger would only be a chance to drift out of step with the ids.
var _full_pet_ids: Array[int] = []
var _horizon_pet_ids: Array[int] = []
var _future_pet_ids: Array[int] = []
var _skill_ids: Array[int] = []
var _ball_ids: Array[int] = []
var _allowlist: Dictionary[int, bool] = {}
var _allowlist_active := false
var _warm_key_order: Array[String] = []
var _includes_shared_effects := false
var _common_ball_intent: RocoEdgeCombatGafResourceTypes.CommonBallWarmIntent = null
var _opening_common_ball_horizon_active := false
var _has_effect_horizon := false
var _future_skill_paths: Array[String] = []
var _future_ball_paths: Array[String] = []

var _pet_queue: Array[int] = []
var _skill_queue: Array[int] = []
var _ball_queue: Array[int] = []
var _overflow_keys: Array[String] = []
var _replay_queue: Array[RocoEdgeCombatGafResourceTypes.ReplayWarmIntent] = []
var _replay_paused := false
var _pet_warming_key := ""

var _terminal_failures: Dictionary[String, String] = {}
var _terminal_failures_saturated := false
var _cache_blocked_keys: Array[String] = []
var _renderer_rejected_pet_keys: Dictionary[String, bool] = {}

var _is_active_key: Callable
var _has_bundle: Callable
var _is_warming_key: Callable
var _has_load: Callable
var _overflow_capacity := 0

## Injects the facade's read-only occupancy facts and its overflow policy bound.
## Wiring survives reset(): it describes the facade, not the current plan.
func wire_admission(
	is_active_key: Callable,
	has_bundle: Callable,
	is_warming_key: Callable,
	has_load: Callable,
	overflow_capacity: int
) -> void:
	_is_active_key = is_active_key
	_has_bundle = has_bundle
	_is_warming_key = is_warming_key
	_has_load = has_load
	_overflow_capacity = overflow_capacity

func reset() -> void:
	_applied_forecast = null
	_full_pet_ids.clear()
	_horizon_pet_ids.clear()
	_future_pet_ids.clear()
	_skill_ids.clear()
	_ball_ids.clear()
	_allowlist.clear()
	_allowlist_active = false
	_warm_key_order.clear()
	_includes_shared_effects = false
	_common_ball_intent = null
	_opening_common_ball_horizon_active = false
	_has_effect_horizon = false
	_future_skill_paths.clear()
	_future_ball_paths.clear()
	_pet_queue.clear()
	_skill_queue.clear()
	_ball_queue.clear()
	_overflow_keys.clear()
	_replay_queue.clear()
	_replay_paused = false
	_pet_warming_key = ""
	_terminal_failures.clear()
	_terminal_failures_saturated = false
	_cache_blocked_keys.clear()
	_renderer_rejected_pet_keys.clear()

# --- Applied forecast and plan identity ---

func applied_forecast() -> RocoEdgeCombatGafResourceTypes.AppliedForecast:
	return _applied_forecast

func set_applied_forecast(forecast: RocoEdgeCombatGafResourceTypes.AppliedForecast) -> void:
	_applied_forecast = forecast

## Single entry for a new plan. The id lists, the allowlist projection and the
## ordered key list only make sense together, so no caller can update one
## without the others. An empty key list falls back to the category order.
func apply_plan(
	ordered_pets: Array[int],
	horizon_pet_ids: Array[int],
	future_pet_ids: Array[int],
	skill_ids: Array[int],
	ball_ids: Array[int],
	warm_key_order: Array[String],
	includes_shared_effects: bool
) -> void:
	_full_pet_ids = ordered_pets.duplicate()
	_horizon_pet_ids = horizon_pet_ids.duplicate()
	_future_pet_ids = future_pet_ids.duplicate()
	_allowlist.clear()
	_allowlist_active = true
	for id: int in _full_pet_ids: _allowlist[id] = true
	_skill_ids.clear()
	for id: int in skill_ids:
		if not _skill_ids.has(id): _skill_ids.append(id)
	_ball_ids.clear()
	for id: int in ball_ids:
		if not _ball_ids.has(id): _ball_ids.append(id)
	_warm_key_order = warm_key_order.duplicate()
	if _warm_key_order.is_empty():
		for id: int in _full_pet_ids:
			_warm_key_order.append(RocoEdgeCombatGafResourceTypes.pet_key(id, RocoEdgeGafBundle.PET_COMBAT))
		for id: int in _skill_ids:
			_warm_key_order.append(RocoEdgeCombatGafResourceTypes.skill_path(id))
		for id: int in _ball_ids:
			_warm_key_order.append(RocoEdgeCombatGafResourceTypes.ball_path(id))
	# The common ball is optional and persistent, while ordered intents represent
	# dependencies selected for this playback horizon. Keep it behind those keys.
	if _common_ball_intent != null and not _warm_key_order.has(_common_ball_intent.key):
		_warm_key_order.append(_common_ball_intent.key)
	_includes_shared_effects = includes_shared_effects

## Retires one player's optional intent unless a future id still pins it.
func retire_pet(asset_id: int) -> bool:
	if _future_pet_ids.has(asset_id): return false
	_horizon_pet_ids.erase(asset_id)
	_full_pet_ids.erase(asset_id)
	_allowlist.erase(asset_id)
	_pet_queue.erase(asset_id)
	var key := RocoEdgeCombatGafResourceTypes.pet_key(asset_id, RocoEdgeGafBundle.PET_COMBAT)
	_warm_key_order.erase(key)
	_overflow_keys.erase(key)
	_cache_blocked_keys.erase(key)
	return true

## Marks a renderer-rejected pet key and drops every optional intent for it.
func reject_pet(asset_id: int, preparation: int) -> void:
	var key := RocoEdgeCombatGafResourceTypes.pet_key(asset_id, preparation)
	_renderer_rejected_pet_keys[key] = true
	_pet_queue.erase(asset_id)
	_warm_key_order.erase(key)
	_overflow_keys.erase(key)
	_cache_blocked_keys.erase(key)

## Marks any renderer-rejected resource key (pet or effect path) and drops all
## optional warm intents so later rounds never re-warm the unusable entry.
func reject_resource_key(key: String) -> void:
	if key.is_empty(): return
	_renderer_rejected_pet_keys[key] = true
	if key.begins_with("gaf/skill/"):
		var skill_id := key.trim_prefix("gaf/skill/").get_slice("/", 0).to_int()
		if skill_id > 0: _skill_queue.erase(skill_id)
	elif key.begins_with("gaf/effect/"):
		var ball_id := key.trim_prefix("gaf/effect/").get_slice("/", 0).to_int()
		if ball_id > 0: _ball_queue.erase(ball_id)
	_warm_key_order.erase(key)
	_overflow_keys.erase(key)
	_cache_blocked_keys.erase(key)

# --- Plan admission ---

## True when the current plan still wants an optional warm for this key.
func plan_allows_key(key: String) -> bool:
	if _includes_shared_effects and key == RocoEdgeCombatGafResourceTypes.SHARED_EFFECTS_PATH:
		return true
	if _common_ball_intent != null and key == _common_ball_intent.key:
		return true
	var full_pet_id := _full_pet_id_from_key(key)
	if full_pet_id > 0 and _full_pet_ids.has(full_pet_id): return true
	for id: int in _skill_ids:
		if key == RocoEdgeCombatGafResourceTypes.skill_path(id):
			return is_effect_future(key)
	for id: int in _ball_ids:
		if key == RocoEdgeCombatGafResourceTypes.ball_path(id):
			return is_effect_future(key)
	return false

## True when an active player binding or retained bundle for this key must keep
## its decoded data even outside the optional cache.
func needs_active_bundle(key: String) -> bool:
	var full_pet_id := _full_pet_id_from_key(key)
	if full_pet_id > 0 and _full_pet_ids.has(full_pet_id): return true
	for id: int in _skill_ids:
		if key == RocoEdgeCombatGafResourceTypes.skill_path(id): return true
	for id: int in _ball_ids:
		if key == RocoEdgeCombatGafResourceTypes.ball_path(id): return true
	if _includes_shared_effects and key == RocoEdgeCombatGafResourceTypes.SHARED_EFFECTS_PATH:
		return true
	if _opening_common_ball_horizon_active and _common_ball_intent != null and key == _common_ball_intent.key:
		return true
	for id: int in _horizon_pet_ids:
		if key == RocoEdgeCombatGafResourceTypes.pet_key(id, RocoEdgeGafBundle.PET_COMBAT): return true
	return false

## Optional warm admission. Terminal rejection and already-satisfied state come
## first, then the facade's capacity facts, which are queried lazily in the
## facade's original order.
func admit_optional(key: String, warm_slot_busy: Callable, host_schedulable: Callable) -> Admit:
	if (
		_terminal_failures_saturated
		or _terminal_failures.has(key)
		or _renderer_rejected_pet_keys.has(key)
	):
		return Admit.REJECTED
	if _is_active_key.call(key):
		return Admit.SATISFIED
	if (
		_has_bundle.call(key)
		or _is_warming_key.call(key)
		or _has_load.call(key)
		or _cache_blocked_keys.has(key)
	):
		return Admit.SATISFIED
	if warm_slot_busy.call():
		return Admit.DEFERRED
	if not host_schedulable.call():
		return Admit.DEFERRED
	return Admit.PROCEED

func _full_pet_id_from_key(key: String) -> int:
	if not RocoEdgeCombatGafResourceTypes.is_full_pet_key(key): return -1
	return key.trim_prefix("h5-pet:").to_int()

# --- Plan id queries ---

func full_pet_ids() -> Array[int]:
	return _full_pet_ids.duplicate()

func horizon_pet_ids() -> Array[int]:
	return _horizon_pet_ids.duplicate()

func horizon_empty() -> bool:
	return _horizon_pet_ids.is_empty()

func future_pet_ids() -> Array[int]:
	return _future_pet_ids.duplicate()

func skill_ids() -> Array[int]:
	return _skill_ids.duplicate()

func skill_ids_empty() -> bool:
	return _skill_ids.is_empty()

func ball_ids() -> Array[int]:
	return _ball_ids.duplicate()

func ball_ids_empty() -> bool:
	return _ball_ids.is_empty()

# --- Allowlist ---

func allowlist_active() -> bool:
	return _allowlist_active

func allowlist_has(asset_id: int) -> bool:
	return _allowlist.has(asset_id)

# --- Ordered warm keys ---

func warm_key_order() -> Array[String]:
	return _warm_key_order.duplicate()

func has_warm_key_order(key: String) -> bool:
	return _warm_key_order.has(key)

func append_warm_key_order(key: String) -> void:
	if not _warm_key_order.has(key): _warm_key_order.append(key)

# --- Shared effects and common ball intent ---

func includes_shared_effects() -> bool:
	return _includes_shared_effects

func common_ball_intent() -> RocoEdgeCombatGafResourceTypes.CommonBallWarmIntent:
	return _common_ball_intent

func set_common_ball_intent(intent: RocoEdgeCombatGafResourceTypes.CommonBallWarmIntent) -> void:
	_common_ball_intent = intent

func opening_common_ball_active() -> bool:
	return _opening_common_ball_horizon_active

func set_opening_common_ball_active(active: bool) -> void:
	_opening_common_ball_horizon_active = active

# --- Playback effect horizon ---

## Returns true only when the horizon changed; the facade keeps its early return.
func set_effect_horizon(has_horizon: bool, skill_paths: Array[String], ball_paths: Array[String]) -> bool:
	if _has_effect_horizon == has_horizon and _future_skill_paths == skill_paths and _future_ball_paths == ball_paths:
		return false
	_has_effect_horizon = has_horizon
	_future_skill_paths = skill_paths
	_future_ball_paths = ball_paths
	return true

func clear_effect_horizon() -> void:
	_has_effect_horizon = false
	_future_skill_paths.clear()
	_future_ball_paths.clear()

func is_effect_future(key: String) -> bool:
	return not _has_effect_horizon or _future_skill_paths.has(key) or _future_ball_paths.has(key)

# --- Pet warm queue ---

func pet_queue_ids() -> Array[int]:
	return _pet_queue.duplicate()

func pet_queue_empty() -> bool:
	return _pet_queue.is_empty()

func has_queued_pet(asset_id: int) -> bool:
	return _pet_queue.has(asset_id)

func queue_pet(asset_id: int, capacity: int) -> bool:
	if _pet_queue.has(asset_id) or _pet_queue.size() >= capacity: return false
	_pet_queue.append(asset_id)
	return true

func erase_pet(asset_id: int) -> void:
	_pet_queue.erase(asset_id)

# --- Skill warm queue ---

func skill_queue_ids() -> Array[int]:
	return _skill_queue.duplicate()

func has_queued_skill(asset_id: int) -> bool:
	return _skill_queue.has(asset_id)

func queue_skill(asset_id: int, capacity: int) -> bool:
	if _skill_queue.has(asset_id) or _skill_queue.size() >= capacity: return false
	_skill_queue.append(asset_id)
	return true

func erase_skill(asset_id: int) -> void:
	_skill_queue.erase(asset_id)

func clear_skill_queue() -> void:
	_skill_queue.clear()

# --- Ball warm queue ---

func ball_queue_ids() -> Array[int]:
	return _ball_queue.duplicate()

func has_queued_ball(asset_id: int) -> bool:
	return _ball_queue.has(asset_id)

func queue_ball(asset_id: int, capacity: int) -> bool:
	if _ball_queue.has(asset_id) or _ball_queue.size() >= capacity: return false
	_ball_queue.append(asset_id)
	return true

func erase_ball(asset_id: int) -> void:
	_ball_queue.erase(asset_id)

## Queue rebuild clears the category queues and the overflow ledger together.
func clear_warm_queues() -> void:
	_pet_queue.clear()
	_skill_queue.clear()
	_ball_queue.clear()
	_overflow_keys.clear()

## Drops optional intents the current plan no longer selects. The effect horizon
## decides which skill/ball keys remain future work.
func prune_plan_queues() -> void:
	var retained_pets: Array[int] = []
	for id: int in _pet_queue:
		if _allowlist.has(id) and not retained_pets.has(id): retained_pets.append(id)
	_pet_queue = retained_pets
	var retained_skills: Array[int] = []
	for id: int in _skill_queue:
		if (
			_skill_ids.has(id)
			and is_effect_future(RocoEdgeCombatGafResourceTypes.skill_path(id))
			and not retained_skills.has(id)
		):
			retained_skills.append(id)
	_skill_queue = retained_skills
	var retained_balls: Array[int] = []
	for id: int in _ball_queue:
		var is_common := _common_ball_intent != null and id == _common_ball_intent.asset_id
		if (
			(
				_ball_ids.has(id)
				and is_effect_future(RocoEdgeCombatGafResourceTypes.ball_path(id))
			)
			or is_common
		) and not retained_balls.has(id):
			retained_balls.append(id)
	_ball_queue = retained_balls
	var retained_overflow: Array[String] = []
	for key: String in _overflow_keys:
		if plan_allows_key(key) and not retained_overflow.has(key): retained_overflow.append(key)
	_overflow_keys = retained_overflow

# --- Overflow ledger ---

func overflow_keys() -> Array[String]:
	return _overflow_keys.duplicate()

func has_overflow(key: String) -> bool:
	return _overflow_keys.has(key)

func record_overflow(key: String) -> void:
	if _overflow_keys.has(key): return
	if _overflow_keys.size() >= _overflow_capacity:
		push_warning("GAF optional warm intent overflow exceeded its bounded logical queue")
		return
	_overflow_keys.append(key)

func erase_overflow(key: String) -> void:
	_overflow_keys.erase(key)

# --- Replay warm queue ---

## Returns false for a duplicate intent or a saturated queue. Only saturation
## warns, matching the facade's existing bounded-intent behavior.
func enqueue_replay(intent: RocoEdgeCombatGafResourceTypes.ReplayWarmIntent, capacity: int) -> bool:
	for queued: RocoEdgeCombatGafResourceTypes.ReplayWarmIntent in _replay_queue:
		if queued.kind == intent.kind and queued.asset_id == intent.asset_id: return false
	if _replay_queue.size() >= capacity:
		push_warning("回放资源预载意图超出有界队列容量")
		return false
	_replay_queue.append(intent)
	return true

func replay_empty() -> bool:
	return _replay_queue.is_empty()

func replay_front() -> RocoEdgeCombatGafResourceTypes.ReplayWarmIntent:
	return _replay_queue.front() if not _replay_queue.is_empty() else null

func pop_replay_front() -> void:
	if not _replay_queue.is_empty(): _replay_queue.pop_front()

func replay_paused() -> bool:
	return _replay_paused

func set_replay_paused(paused: bool) -> void:
	_replay_paused = paused

# --- Pet warming key ---

func pet_warming_key() -> String:
	return _pet_warming_key

func set_pet_warming_key(key: String) -> void:
	_pet_warming_key = key

# --- Terminal failures ---

func has_terminal_failure(key: String) -> bool:
	return _terminal_failures.has(key)

func terminal_failure_saturated() -> bool:
	return _terminal_failures_saturated

## Records one optional failure only while the plan still selects its key.
func record_terminal_failure(key: String, error: String) -> void:
	if not plan_allows_key(key) or _terminal_failures.has(key): return
	if _terminal_failures.size() >= _overflow_capacity:
		_terminal_failures_saturated = true
		push_warning("GAF optional terminal failure map is full; optional warming is paused until reset")
		return
	_terminal_failures[key] = error.left(256) if not error.is_empty() else "Optional GAF warm settled without a bundle."

func erase_terminal_failure(key: String) -> void:
	_terminal_failures.erase(key)

func prune_terminal_failures() -> void:
	for key: String in _terminal_failures.keys():
		if not plan_allows_key(key): _terminal_failures.erase(key)

func clear_terminal_failures() -> void:
	_terminal_failures.clear()
	_terminal_failures_saturated = false

# --- Cache-blocked ledger ---

func has_cache_blocked(key: String) -> bool:
	return _cache_blocked_keys.has(key)

func cache_blocked_keys() -> Array[String]:
	return _cache_blocked_keys.duplicate()

func record_cache_blocked(key: String) -> void:
	if _cache_blocked_keys.has(key): return
	if _cache_blocked_keys.size() >= _overflow_capacity:
		push_warning("GAF cache-blocked optional intent exceeded its bounded logical queue")
		return
	_cache_blocked_keys.append(key)

func erase_cache_blocked(key: String) -> void:
	_cache_blocked_keys.erase(key)

func prune_cache_blocked() -> void:
	var retained: Array[String] = []
	for key: String in _cache_blocked_keys:
		if plan_allows_key(key) and not retained.has(key): retained.append(key)
	_cache_blocked_keys = retained

func clear_cache_blocked() -> void:
	_cache_blocked_keys.clear()

# --- Renderer rejections ---

func is_renderer_rejected(key: String) -> bool:
	return _renderer_rejected_pet_keys.has(key)

func clear_renderer_rejected() -> void:
	_renderer_rejected_pet_keys.clear()
