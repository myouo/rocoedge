extends RefCounted
class_name RocoEdgeCombatGafRequestLedger

## Owns the in-flight resource loads, host bundle requests, the required-request
## queue, the warming-key registry, the scene-owned request timer array and the
## cancellation/timeout policy for those requests. Admission, load settlement and
## signal emission stay with the resource facade; the ledger decides which
## request to abort or time out and hands the finished record back.

var _loads: Dictionary[String, RocoEdgeCombatGafResourceTypes.ResourceLoad] = {}
var _pending: Dictionary[int, RocoEdgeCombatGafResourceTypes.PendingBundleRequest] = {}
var _required_queue: Array[RocoEdgeCombatGafResourceTypes.RequiredBundleIntent] = []
var _pumping_required := false
var _warming_keys: Dictionary[String, int] = {}
var _timeout_callbacks: Dictionary[int, Callable] = {}
var _request_timers: Array[Timer] = []
var _timeout_msec := 0
var _host_cancel: Callable
var _timeout_settle: Callable

## The facade builds the scene's original timer array once in `_ready` and
## injects it unchanged; checks observe that same array through the debug seam.
func wire_timers(timers: Array[Timer], timeout_msec: int) -> void:
	_request_timers = timers
	_timeout_msec = timeout_msec

## Injects the facade's side effects: the host call that withdraws a request and
## the settlement that owns load/cache/signal bookkeeping. The ledger keeps the
## decision of when to invoke them.
func wire_callbacks(host_cancel: Callable, timeout_settle: Callable) -> void:
	_host_cancel = host_cancel
	_timeout_settle = timeout_settle

func request_timers() -> Array[Timer]:
	return _request_timers

# --- In-flight resource loads ---

func load(key: String) -> RocoEdgeCombatGafResourceTypes.ResourceLoad:
	return _loads.get(key)

func has_load(key: String) -> bool:
	return _loads.has(key)

func load_count() -> int:
	return _loads.size()

func load_keys() -> Array[String]:
	return _loads.keys()

func register_load(key: String, load: RocoEdgeCombatGafResourceTypes.ResourceLoad) -> void:
	_loads[key] = load

## A required read owns one waiter from the moment its record exists.
func register_required_load(key: String, generation: int) -> RocoEdgeCombatGafResourceTypes.ResourceLoad:
	var load := RocoEdgeCombatGafResourceTypes.ResourceLoad.new(key, generation)
	load.required_waiters = 1
	_loads[key] = load
	return load

func erase_load(key: String) -> void:
	_loads.erase(key)

func erase_load_if_idle(load: RocoEdgeCombatGafResourceTypes.ResourceLoad) -> void:
	if load.required_waiters == 0 and _loads.get(load.key) == load: _loads.erase(load.key)

func erase_settled_load_if_idle(load: RocoEdgeCombatGafResourceTypes.ResourceLoad) -> void:
	if load.settled and load.required_waiters == 0 and _loads.get(load.key) == load: _loads.erase(load.key)

func clear_loads() -> void:
	_loads.clear()

func join_required_waiter(load: RocoEdgeCombatGafResourceTypes.ResourceLoad) -> void:
	load.required_waiters += 1

func leave_required_waiter(load: RocoEdgeCombatGafResourceTypes.ResourceLoad) -> void:
	load.required_waiters = maxi(0, load.required_waiters - 1)

func mark_committed_consumer(load: RocoEdgeCombatGafResourceTypes.ResourceLoad) -> void:
	load.committed_pet_consumer = true
	load.required_waiters += 1

## Only an actual committed consumer decrements the waiter it added.
func drop_committed_consumer(load: RocoEdgeCombatGafResourceTypes.ResourceLoad) -> void:
	if not load.committed_pet_consumer: return
	load.committed_pet_consumer = false
	load.required_waiters = maxi(0, load.required_waiters - 1)

## Settles the record without choosing where the bundle came from; the facade
## still decides cache retention and the returned bundle value.
func settle_load(
	load: RocoEdgeCombatGafResourceTypes.ResourceLoad,
	bundle: Object,
	error: String
) -> void:
	load.bundle = bundle
	load.error = error
	if load.error.is_empty() and load.bundle == null:
		load.error = "资源返回了空 bundle"
	load.settled = true

# --- Host bundle requests ---

## Reserves an authored request timer, registers the pending record and arms its
## one-shot timeout in the same order the facade previously used.
func begin_request(request_id: int, host: Variant, generation: int) -> bool:
	var timer := _acquire_timer()
	if timer == null: return false
	_pending[request_id] = RocoEdgeCombatGafResourceTypes.PendingBundleRequest.new(request_id, host, generation, timer)
	var callback := _on_request_timeout.bind(request_id)
	_timeout_callbacks[request_id] = callback
	timer.timeout.connect(callback, CONNECT_ONE_SHOT)
	timer.start(float(_timeout_msec) / 1000.0)
	return true

## Stops the local admission countdown once the native Rust host has admitted
## the request and owns its authoritative download timeout. The pending record
## and its reserved slot stay active until the host settles the request.
func disarm_timer(request_id: int) -> void:
	var pending: RocoEdgeCombatGafResourceTypes.PendingBundleRequest = _pending.get(request_id)
	if pending == null:
		return
	pending.timer.stop()
	var callback: Callable = _timeout_callbacks.get(request_id, Callable())
	_timeout_callbacks.erase(request_id)
	if callback.is_valid() and pending.timer.timeout.is_connected(callback):
		pending.timer.timeout.disconnect(callback)

## Removes the request, prunes its required intent, then disarms the timer.
func finish_request(request_id: int) -> RocoEdgeCombatGafResourceTypes.PendingBundleRequest:
	if not _pending.has(request_id): return null
	var pending: RocoEdgeCombatGafResourceTypes.PendingBundleRequest = _pending[request_id]
	_pending.erase(request_id)
	_required_queue = _required_queue.filter(func(intent: RocoEdgeCombatGafResourceTypes.RequiredBundleIntent) -> bool: return intent.request_id != request_id)
	pending.timer.stop()
	var callback: Callable = _timeout_callbacks.get(request_id, Callable())
	_timeout_callbacks.erase(request_id)
	if callback.is_valid() and pending.timer.timeout.is_connected(callback):
		pending.timer.timeout.disconnect(callback)
	return pending

## The authored timer elapsed. Withdraw the host request first, then let the
## facade settle the record exactly like any other failed request.
func _on_request_timeout(request_id: int) -> void:
	var pending: RocoEdgeCombatGafResourceTypes.PendingBundleRequest = _pending.get(request_id)
	if pending == null: return
	_withdraw_host_request(request_id, pending.host)
	if _timeout_settle.is_valid():
		_timeout_settle.call(request_id, RocoEdgeCombatGafResourceTypes.BundleRequestResult.new(null, "下载超时"))

func _withdraw_host_request(request_id: int, host: Variant) -> void:
	if _host_cancel.is_valid(): _host_cancel.call(request_id, host)

## Cancels every request still in flight. The required queue is cleared first so
## settling a request cannot re-pump intents from a teardown; finished records
## come back in insertion order for the facade to settle.
func abort() -> Array[RocoEdgeCombatGafResourceTypes.PendingBundleRequest]:
	_required_queue.clear()
	var finished: Array[RocoEdgeCombatGafResourceTypes.PendingBundleRequest] = []
	for request_id: int in _pending.keys():
		var pending: RocoEdgeCombatGafResourceTypes.PendingBundleRequest = _pending[request_id]
		_withdraw_host_request(request_id, pending.host)
		var aborted := finish_request(request_id)
		if aborted != null: finished.append(aborted)
	return finished

func pending(request_id: int) -> RocoEdgeCombatGafResourceTypes.PendingBundleRequest:
	return _pending.get(request_id)

func has_pending(request_id: int) -> bool:
	return _pending.has(request_id)

func pending_count() -> int:
	return _pending.size()

func pending_ids() -> Array[int]:
	return _pending.keys()

func set_request_warming_key(request_id: int, key: String) -> void:
	var pending: RocoEdgeCombatGafResourceTypes.PendingBundleRequest = _pending.get(request_id)
	if pending != null: pending.warming_key = key

func set_request_load(request_id: int, load: RocoEdgeCombatGafResourceTypes.ResourceLoad) -> void:
	var pending: RocoEdgeCombatGafResourceTypes.PendingBundleRequest = _pending.get(request_id)
	if pending != null: pending.load = load

func _acquire_timer() -> Timer:
	var used: Array[Timer] = []
	for pending: RocoEdgeCombatGafResourceTypes.PendingBundleRequest in _pending.values():
		used.append(pending.timer)
	for timer in _request_timers:
		if not used.has(timer): return timer
	return null

# --- Required request queue ---

func required_queue_empty() -> bool:
	return _required_queue.is_empty()

func required_queue_size() -> int:
	return _required_queue.size()

func required_front() -> RocoEdgeCombatGafResourceTypes.RequiredBundleIntent:
	return _required_queue.front() if not _required_queue.is_empty() else null

func pop_required_front() -> void:
	if not _required_queue.is_empty(): _required_queue.pop_front()

func requeue_required_front(intent: RocoEdgeCombatGafResourceTypes.RequiredBundleIntent) -> void:
	_required_queue.push_front(intent)

func enqueue_required(intent: RocoEdgeCombatGafResourceTypes.RequiredBundleIntent) -> void:
	_required_queue.append(intent)

func is_pumping_required() -> bool:
	return _pumping_required

func set_pumping_required(value: bool) -> void:
	_pumping_required = value

# --- Warming keys ---

func is_warming(key: String) -> bool:
	return _warming_keys.has(key)

func warming_request(key: String) -> int:
	return int(_warming_keys.get(key, -1))

func set_warming(key: String, request_id: int) -> void:
	_warming_keys[key] = request_id

func erase_warming(key: String) -> void:
	_warming_keys.erase(key)

func warming_count() -> int:
	return _warming_keys.size()

func warming_ids() -> Array[String]:
	return _warming_keys.keys()

## Reset drains the still-warming request ids in insertion order so the facade
## can emit one settled signal per id after the registry is empty.
func take_warming_ids() -> Array[int]:
	var ids: Array[int] = []
	for request_id: int in _warming_keys.values(): ids.append(request_id)
	_warming_keys.clear()
	return ids

## Warm admission keeps four authored timers reserved for mandatory work.
func warm_slot_busy(max_warm_requests: int) -> bool:
	return _warming_keys.size() >= max_warm_requests or _pending.size() >= maxi(0, _request_timers.size() - 4)
