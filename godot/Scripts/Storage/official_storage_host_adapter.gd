extends RocoEdgeStoragePort
class_name RocoEdgeStorageHostAdapter

## The production side of the storage port: the one place that connects the extension's
## pet-storage signals and maps the window's reads and commands onto the host. The
## connections go through `RocoEdgeHostBinding`, as every direct host seam does, so a reply
## that lands after the account or view moved on is dropped instead of drawn. `detach` is
## what a rebind calls, and it runs before the host's asset surface is unbound.

var _host: RocoEdgeRuntimeHost = null
var _binding := RocoEdgeHostBinding.new()


func _init(host: RocoEdgeRuntimeHost) -> void:
	_host = host
	_binding.connect_to(host, &"account_state_changed", _on_account_state_changed)
	_binding.connect_to(host, &"pet_storage_ready", _on_pet_storage_ready)
	_binding.connect_to(host, &"pet_storage_details_ready", _on_pet_storage_details_ready)
	_binding.connect_to(host, &"pet_storage_capacity_ready", _on_pet_storage_capacity_ready)
	_binding.connect_to(host, &"pet_storage_expansion_ready", _on_pet_storage_expansion_ready)
	_binding.connect_to(host, &"pet_abandoned_storage_ready", _on_pet_abandoned_storage_ready)
	_binding.connect_to(host, &"pet_cloud_storage_ready", _on_pet_cloud_storage_ready)
	_binding.connect_to(host, &"pet_equipment_ready", _on_pet_equipment_ready)
	_binding.connect_to(host, &"storage_skin_active_ready", _on_storage_skin_active_ready)
	_binding.connect_to(host, &"storage_skin_options_ready", _on_storage_skin_options_ready)
	_binding.connect_to(
		host, &"pet_storage_move_ready", _on_pet_storage_move_ready, CONNECT_DEFERRED)
	_binding.connect_to(host, &"pet_storage_release_ready", _on_pet_storage_release_ready)
	_binding.connect_to(host, &"pet_roster_ready", _on_pet_roster_ready)
	_binding.connect_to(host, &"pet_command_completed", _on_pet_command_completed)
	_binding.connect_to(host, &"pet_command_failed", _on_pet_command_failed)
	_binding.connect_to(host, &"pet_safe_code_status_ready", _on_pet_safe_code_status_ready)
	_binding.connect_to(
		host, &"storage_skin_catalog_ready", _on_storage_skin_catalog_ready, CONNECT_DEFERRED)
	_binding.connect_to(
		host, &"storage_skin_catalog_failed", _on_storage_skin_catalog_failed, CONNECT_DEFERRED)
	_binding.connect_to(
		host, &"asset_request_slot_available", _on_asset_request_slot_available, CONNECT_DEFERRED)


func detach() -> void:
	if _host == null:
		return
	_binding.disconnect_all()
	_host = null


func assets() -> Object:
	return _host


func account_uin() -> int:
	return _host.account_uin()


func account_session_room() -> int:
	return _host.account_session_room()


func account_session_online() -> bool:
	return _host.account_session_online()


func phase() -> int:
	return _host.phase()


func pending_operation(operation: int) -> bool:
	return _host.pending_operation(operation)


func has_pet_failure() -> bool:
	return _host.has_pet_failure()


func pet_failure_operation() -> int:
	return _host.pet_failure_operation()


func pet_last_error() -> String:
	return _host.pet_last_error()


func pet_storage_snapshot() -> Array[RocoEdgeStorageSpirit]:
	return _host.pet_storage_snapshot()


func pet_abandoned_storage_snapshot() -> Array[RocoEdgeStorageSpirit]:
	return _host.pet_abandoned_storage_snapshot()


func pet_cloud_storage_snapshot() -> Array[RocoEdgeCloudStorageSpirit]:
	return _host.pet_cloud_storage_snapshot()


func pet_equipment_snapshot() -> Array[RocoEdgePetEquipment]:
	return _host.pet_equipment_snapshot()


func pet_storage_details_snapshot() -> Array[RocoEdgeSpirit]:
	return _host.pet_storage_details_snapshot()


func pet_storage_skin_options_snapshot() -> Array[RocoEdgeStorageSkinOption]:
	return _host.pet_storage_skin_options_snapshot()


func pet_storage_move_candidates() -> Array[RocoEdgeSpirit]:
	return _host.pet_storage_move_candidates()


func pet_combat_attributes(spirit_id: int, caught_time: int) -> Array[RocoEdgeCombatAttribute]:
	return _host.pet_combat_attributes(spirit_id, caught_time)


func pet_definition(spirit_id: int) -> RocoEdgePetDefinition:
	return _host.pet_definition(spirit_id)


func storage_skin_catalog() -> Array[RocoEdgeStorageSkinDefinition]:
	return _host.storage_skin_catalog()


func pet_storage_skin_background_id() -> int:
	return _host.pet_storage_skin_background_id()


func pet_storage_skin_shelf_id() -> int:
	return _host.pet_storage_skin_shelf_id()


func pet_storage_skin_decoration_id() -> int:
	return _host.pet_storage_skin_decoration_id()


func pet_storage_extra_capacity() -> int:
	return _host.pet_storage_extra_capacity()


func pet_storage_extra_capacity_limit() -> int:
	return _host.pet_storage_extra_capacity_limit()


func pet_storage_base_capacity(is_vip: bool) -> int:
	return _host.pet_storage_base_capacity(is_vip)


func pet_abandoned_base_capacity() -> int:
	return _host.pet_abandoned_base_capacity()


func pet_storage_expansion_price(
		count: int, vip_tier: bool) -> RocoEdgeStorageExpansionIntResult:
	return _host.pet_storage_expansion_price(count, vip_tier)


func pet_storage_expansion_max_count(
		available_capacity: int) -> RocoEdgeStorageExpansionIntResult:
	return _host.pet_storage_expansion_max_count(available_capacity)


func pet_storage_expansion_count_allowed(
		count: int, available_capacity: int) -> RocoEdgeStorageExpansionBoolResult:
	return _host.pet_storage_expansion_count_allowed(count, available_capacity)


func pet_abandoned_extra_capacity() -> int:
	return _host.pet_abandoned_extra_capacity()


func pet_storage_capacity_vip() -> bool:
	return _host.pet_storage_capacity_vip()


func pet_cloud_capacity() -> int:
	return _host.pet_cloud_capacity()


func pet_safe_code_required() -> bool:
	return _host.pet_safe_code_required()


func pet_refresh_equipment() -> bool:
	return _host.pet_refresh_equipment().is_accepted()


func pet_query_storage_capacity() -> bool:
	return _host.pet_query_storage_capacity()


func pet_query_storage_skin_active() -> bool:
	return _host.pet_query_storage_skin_active()


func pet_refresh_abandoned_storage() -> bool:
	return _host.pet_refresh_abandoned_storage()


func pet_refresh_cloud_storage() -> bool:
	return _host.pet_refresh_cloud_storage()


func pet_refresh_storage() -> bool:
	return _host.pet_refresh_storage()


func pet_refresh_bag() -> bool:
	return _host.pet_refresh_bag().is_accepted()


func pet_query_storage_expansion() -> bool:
	return _host.pet_query_storage_expansion()


func pet_purchase_storage_expansion(count: int) -> bool:
	return _host.pet_purchase_storage_expansion(count)


func pet_query_storage_details(keys: Array[RocoEdgeStorageSpirit]) -> bool:
	return _host.pet_query_storage_details(keys)


func pet_query_abandoned_storage_details(keys: Array[RocoEdgeStorageSpirit]) -> bool:
	return _host.pet_query_abandoned_storage_details(keys)


func pet_move_storage_to_bag(spirit_id: int, caught_time: int) -> bool:
	return _host.pet_move_storage_to_bag(spirit_id, caught_time)


func pet_adopt_abandoned_spirit(spirit_id: int, caught_time: int) -> bool:
	return _host.pet_adopt_abandoned_spirit(spirit_id, caught_time)


func pet_retrieve_cloud_spirit(spirit_id: int, caught_time: int) -> bool:
	return _host.pet_retrieve_cloud_spirit(spirit_id, caught_time)


func pet_query_safe_code_status() -> bool:
	return _host.pet_query_safe_code_status()


func pet_release_storage(spirit_id: int, caught_time: int, safe_code: String) -> bool:
	return _host.pet_release_storage(spirit_id, caught_time, safe_code)


func pet_swap_storage_to_bag(
		spirit_id: int,
		caught_time: int,
		bag_index: int,
		expected_id: int,
		expected_time: int) -> bool:
	return _host.pet_swap_storage_to_bag(
		spirit_id, caught_time, bag_index, expected_id, expected_time)


func pet_query_storage_skin_options() -> bool:
	return _host.pet_query_storage_skin_options()


func pet_reset_storage_skin_category(category: int) -> bool:
	return _host.pet_reset_storage_skin_category(category)


func pet_apply_storage_skin(category: int, skin_id: int) -> bool:
	return _host.pet_apply_storage_skin(category, skin_id)


func pet_reset_all_storage_skins() -> bool:
	return _host.pet_reset_all_storage_skins()


func pet_clear_storage_move_candidates() -> void:
	_host.pet_clear_storage_move_candidates()


func pet_clear_storage_details() -> void:
	_host.pet_clear_storage_details()


func can_schedule_asset_image() -> bool:
	return _host.can_schedule_asset_image()


func allocate_asset_request_id() -> int:
	return _host.allocate_asset_request_id()


func cache_storage_skin_catalog(request_id: int) -> bool:
	return _host.cache_storage_skin_catalog(request_id)


func cancel_storage_skin_catalog_request(request_id: int) -> bool:
	return _host.cancel_storage_skin_catalog_request(request_id)


# --- replies -----------------------------------------------------------------


func _on_account_state_changed() -> void:
	account_state_changed.emit()


func _on_pet_storage_ready(
		id: int,
		extra_capacity: int,
		extra_capacity_limit: int,
		complete: bool,
		spirits: Array[RocoEdgeStorageSpirit]) -> void:
	pet_storage_ready.emit(id, extra_capacity, extra_capacity_limit, complete, spirits)


func _on_pet_storage_details_ready(id: int, spirits: Array[RocoEdgeSpirit]) -> void:
	pet_storage_details_ready.emit(id, spirits)


func _on_pet_storage_capacity_ready(
		id: int,
		vip_level: int,
		vip_left_days: int,
		diamond_num: int,
		session_is_vip: bool,
		extra_capacity: int,
		extra_capacity_limit: int,
		stored_count: int) -> void:
	pet_storage_capacity_ready.emit(
		id, vip_level, vip_left_days, diamond_num, session_is_vip, extra_capacity,
		extra_capacity_limit, stored_count)


func _on_pet_storage_expansion_ready(
		request_id: int,
		count: int,
		diamonds_available: bool,
		diamonds: int,
		extra_slots_available: bool,
		extra_slots: int) -> void:
	pet_storage_expansion_ready.emit(
		request_id, count, diamonds_available, diamonds, extra_slots_available, extra_slots)


func _on_pet_abandoned_storage_ready(
		id: int,
		extra_capacity: int,
		extra_capacity_limit: int,
		complete: bool,
		spirits: Array[RocoEdgeStorageSpirit]) -> void:
	pet_abandoned_storage_ready.emit(
		id, extra_capacity, extra_capacity_limit, complete, spirits)


func _on_pet_cloud_storage_ready(
		id: int,
		available: bool,
		vip_level: int,
		maximum_capacity: int,
		capacity: int,
		current_count: int,
		daily_retrieved: int,
		discount_available: bool,
		spirits: Array[RocoEdgeCloudStorageSpirit]) -> void:
	pet_cloud_storage_ready.emit(
		id, available, vip_level, maximum_capacity, capacity, current_count, daily_retrieved,
		discount_available, spirits)


func _on_pet_equipment_ready(
		id: int, capacity: int, next_capacity_cost: int,
		equipment: Array[RocoEdgePetEquipment]) -> void:
	pet_equipment_ready.emit(id, capacity, next_capacity_cost, equipment)


func _on_storage_skin_active_ready(
		id: int, background_id: int, shelf_id: int, decoration_id: int) -> void:
	storage_skin_active_ready.emit(id, background_id, shelf_id, decoration_id)


func _on_storage_skin_options_ready(
		id: int, options: Array[RocoEdgeStorageSkinOption]) -> void:
	storage_skin_options_ready.emit(id, options)


func _on_pet_storage_move_ready(
		id: int, exchange_required: bool, spirits: Array[RocoEdgeSpirit]) -> void:
	pet_storage_move_ready.emit(id, exchange_required, spirits)


func _on_pet_storage_release_ready(id: int, spirit_id: int, caught_time: int) -> void:
	pet_storage_release_ready.emit(id, spirit_id, caught_time)


func _on_pet_roster_ready(id: int, operation: int, spirits: Array[RocoEdgeSpirit]) -> void:
	pet_roster_ready.emit(id, operation, spirits)


func _on_pet_command_completed(id: int, operation: int) -> void:
	pet_command_completed.emit(id, operation)


func _on_pet_command_failed(id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	pet_command_failed.emit(id, operation, error)


func _on_pet_safe_code_status_ready(id: int, requires_safe_code: bool) -> void:
	pet_safe_code_status_ready.emit(id, requires_safe_code)


func _on_storage_skin_catalog_ready(request_id: int) -> void:
	storage_skin_catalog_ready.emit(request_id)


func _on_storage_skin_catalog_failed(request_id: int, error: RocoEdgeRuntimeError) -> void:
	storage_skin_catalog_failed.emit(request_id, error.message())


func _on_asset_request_slot_available() -> void:
	asset_request_slot_available.emit()
