extends RefCounted
class_name RocoEdgeStoragePort

## The storage window's typed seam. Every record read, command and reply it uses goes
## through this port; the adapter behind it is the only GDScript that reads the extension's
## pet-storage surface. The records stay the extension's own, because the presenters walk
## them field by field -- a GDScript mirror would translate without narrowing anything.
##
## The signatures follow the host's names so the window's request table keeps its shape: each
## command is bool as the host reports it (accepted, not completed), and the void clears are
## void. Null is the host-less mode the static scene still runs in; every default below is
## that mode's answer.

signal account_state_changed
signal pet_storage_ready(
	id: int,
	extra_capacity: int,
	extra_capacity_limit: int,
	complete: bool,
	spirits: Array[RocoEdgeStorageSpirit],
)
signal pet_storage_details_ready(id: int, spirits: Array[RocoEdgeSpirit])
signal pet_storage_capacity_ready(
	id: int,
	vip_level: int,
	vip_left_days: int,
	diamond_num: int,
	session_is_vip: bool,
	extra_capacity: int,
	extra_capacity_limit: int,
	stored_count: int,
)
signal pet_storage_expansion_ready(
	request_id: int,
	count: int,
	diamonds_available: bool,
	diamonds: int,
	extra_slots_available: bool,
	extra_slots: int,
)
signal pet_abandoned_storage_ready(
	id: int,
	extra_capacity: int,
	extra_capacity_limit: int,
	complete: bool,
	spirits: Array[RocoEdgeStorageSpirit],
)
signal pet_cloud_storage_ready(
	id: int,
	available: bool,
	vip_level: int,
	maximum_capacity: int,
	capacity: int,
	current_count: int,
	daily_retrieved: int,
	discount_available: bool,
	spirits: Array[RocoEdgeCloudStorageSpirit],
)
signal pet_equipment_ready(
	id: int,
	capacity: int,
	next_capacity_cost: int,
	equipment: Array[RocoEdgePetEquipment],
)
signal storage_skin_active_ready(
	id: int, background_id: int, shelf_id: int, decoration_id: int)
signal storage_skin_options_ready(id: int, options: Array[RocoEdgeStorageSkinOption])
signal pet_storage_move_ready(
	id: int, exchange_required: bool, spirits: Array[RocoEdgeSpirit])
signal pet_storage_release_ready(id: int, spirit_id: int, caught_time: int)
signal pet_roster_ready(
	id: int, operation: int, spirits: Array[RocoEdgeSpirit])
signal pet_command_completed(id: int, operation: int)
signal pet_command_failed(id: int, operation: int, error: RocoEdgeRuntimeError)
signal pet_safe_code_status_ready(id: int, requires_safe_code: bool)
signal storage_skin_catalog_ready(request_id: int)
signal storage_skin_catalog_failed(request_id: int, error: String)
signal asset_request_slot_available


func detach() -> void:
	pass


## The asset surface the window hands to its icons, previews and skin layers. Asset work
## stays on the host; the port only carries it, the way the mail port does.
func assets() -> Object:
	return null


func account_uin() -> int:
	return 0


func account_session_room() -> int:
	return 0


func account_session_online() -> bool:
	return false


func phase() -> int:
	return RocoEdgeHostPhase.IDLE


func pending_operation(_operation: int) -> bool:
	return false


func has_pet_failure() -> bool:
	return false


func pet_failure_operation() -> int:
	return 0


func pet_last_error() -> String:
	return ""


func pet_storage_snapshot() -> Array[RocoEdgeStorageSpirit]:
	return []


func pet_abandoned_storage_snapshot() -> Array[RocoEdgeStorageSpirit]:
	return []


func pet_cloud_storage_snapshot() -> Array[RocoEdgeCloudStorageSpirit]:
	return []


func pet_equipment_snapshot() -> Array[RocoEdgePetEquipment]:
	return []


func pet_storage_details_snapshot() -> Array[RocoEdgeSpirit]:
	return []


func pet_storage_skin_options_snapshot() -> Array[RocoEdgeStorageSkinOption]:
	return []


func pet_storage_move_candidates() -> Array[RocoEdgeSpirit]:
	return []


func pet_combat_attributes(_spirit_id: int, _caught_time: int) -> Array[RocoEdgeCombatAttribute]:
	return []


func pet_definition(_spirit_id: int) -> RocoEdgePetDefinition:
	return null


func storage_skin_catalog() -> Array[RocoEdgeStorageSkinDefinition]:
	return []


func pet_storage_skin_background_id() -> int:
	return 0


func pet_storage_skin_shelf_id() -> int:
	return 0


func pet_storage_skin_decoration_id() -> int:
	return 0


func pet_storage_extra_capacity() -> int:
	return 0


func pet_storage_extra_capacity_limit() -> int:
	return 0


func pet_storage_base_capacity(_is_vip: bool) -> int:
	return 0


func pet_abandoned_base_capacity() -> int:
	return 0


func pet_storage_expansion_price(_count: int, _vip_tier: bool) -> RocoEdgeStorageExpansionIntResult:
	return null


func pet_storage_expansion_max_count(
		_available_capacity: int) -> RocoEdgeStorageExpansionIntResult:
	return null


func pet_storage_expansion_count_allowed(
		_count: int, _available_capacity: int) -> RocoEdgeStorageExpansionBoolResult:
	return null


func pet_abandoned_extra_capacity() -> int:
	return 0


func pet_storage_capacity_vip() -> bool:
	return false


func pet_cloud_capacity() -> int:
	return 0


func pet_safe_code_required() -> bool:
	return false


func pet_refresh_equipment() -> bool:
	return false


func pet_query_storage_capacity() -> bool:
	return false


func pet_query_storage_skin_active() -> bool:
	return false


func pet_refresh_abandoned_storage() -> bool:
	return false


func pet_refresh_cloud_storage() -> bool:
	return false


func pet_refresh_storage() -> bool:
	return false


func pet_refresh_bag() -> bool:
	return false


func pet_query_storage_expansion() -> bool:
	return false


func pet_purchase_storage_expansion(_count: int) -> bool:
	return false


func pet_query_storage_details(_keys: Array[RocoEdgeStorageSpirit]) -> bool:
	return false


func pet_query_abandoned_storage_details(_keys: Array[RocoEdgeStorageSpirit]) -> bool:
	return false


func pet_move_storage_to_bag(_spirit_id: int, _caught_time: int) -> bool:
	return false


func pet_adopt_abandoned_spirit(_spirit_id: int, _caught_time: int) -> bool:
	return false


func pet_retrieve_cloud_spirit(_spirit_id: int, _caught_time: int) -> bool:
	return false


func pet_query_safe_code_status() -> bool:
	return false


func pet_release_storage(_spirit_id: int, _caught_time: int, _safe_code: String) -> bool:
	return false


func pet_swap_storage_to_bag(
	_spirit_id: int,
	_caught_time: int,
	_bag_index: int,
	_expected_id: int,
	_expected_time: int,
) -> bool:
	return false


func pet_query_storage_skin_options() -> bool:
	return false


func pet_reset_storage_skin_category(_category: int) -> bool:
	return false


func pet_apply_storage_skin(_category: int, _skin_id: int) -> bool:
	return false


func pet_reset_all_storage_skins() -> bool:
	return false


func pet_clear_storage_move_candidates() -> void:
	pass


func pet_clear_storage_details() -> void:
	pass


func can_schedule_asset_image() -> bool:
	return false


func allocate_asset_request_id() -> int:
	return 0


func cache_storage_skin_catalog(_request_id: int) -> bool:
	return false


func cancel_storage_skin_catalog_request(_request_id: int) -> bool:
	return false
