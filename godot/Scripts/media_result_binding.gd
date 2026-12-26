extends RocoEdgeHostBinding

## A deferred response can be discarded even without account_state_changed
## (e.g. a new session intent in the same frame as a native cache hit).
## Return only the invalidated claim ID to its owner. Never deliver old pixels
## or errors, and never wake a disconnected or rebound owner.
signal discarded(request_id: int)
signal capacity_changed


## Subscribe before calling the host: a hot result is emitted synchronously.
func observe_request(host: Object, id: int, prepared: bool, ready: Callable, failed: Callable) -> void:
	if prepared:
		if host.has_signal("asset_image_ready"):
			connect_to(host, &"asset_image_ready", ready, CONNECT_DEFERRED, id)
		if host.has_signal("asset_image_failed"):
			connect_to(host, &"asset_image_failed", failed, CONNECT_DEFERRED, id)
	else:
		if host.has_signal("asset_cached"):
			connect_to(host, &"asset_cached", ready, 0, id)
		if host.has_signal("asset_cache_failed"):
			connect_to(host, &"asset_cache_failed", failed, 0, id)


# dynamic: generated host relays carry the positional signal arguments.
func _deliver(connection: Connection, generation: int, epoch: int, arguments: Array[Variant]) -> void:
	if generation != _generation or not connection.callback.is_valid(): return
	if connection.track_epoch:
		var source := connection.source.get_ref() as Object
		if not is_instance_valid(source): return
		if epoch != int(source.presentation_epoch()):
			match connection.signal_name:
				&"asset_image_ready", &"asset_image_failed", &"gaf_bundle_ready", &"gaf_bundle_failed", &"asset_cached", &"asset_cache_failed":
					discarded.emit(int(arguments[0]))
				&"asset_request_slot_available":
					# No payload is reused. Recheck only the new queue and capacity.
					capacity_changed.emit()
			return
	super._deliver(connection, generation, epoch, arguments)
