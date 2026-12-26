extends RefCounted
class_name RocoEdgeOfficialStorageFilter


## The host-facing lookups a filter pass needs. The root script supplies these, so the
## filter owns criteria, cache and the transient equipment index without touching a host,
## catalog or scene node itself.
class Lookups:
	var pet_name: Callable
	var pet: Callable
	var search_matches: Callable
	var group_ids: Callable
	var measurement: Callable
	var equipment_snapshot: Callable
	var has_equipment: Callable


var _cached: Array[RocoEdgeOfficialStorageRoster.Row] = []
var _equipment_owners: Dictionary[int, PackedInt64Array] = {}
var _dirty := true
var _sort_mode := 0
var _sex_filter := 0
var _element_filter := 0
var _group_filter := 0
var _equipment_filter := 0


func is_dirty() -> bool:
	return _dirty


func mark_dirty() -> void:
	_dirty = true


func mark_clean() -> void:
	_dirty = false


func cached() -> Array[RocoEdgeOfficialStorageRoster.Row]:
	return _cached


func sort_mode() -> int:
	return _sort_mode


func set_sort_mode(mode: int) -> void:
	_sort_mode = mode


func sex_filter() -> int:
	return _sex_filter


func set_sex_filter(value: int) -> void:
	_sex_filter = value


func element_filter() -> int:
	return _element_filter


func set_element_filter(element: int) -> void:
	_element_filter = element


func group_filter() -> int:
	return _group_filter


func set_group_filter(group: int) -> void:
	_group_filter = group


func equipment_filter() -> int:
	return _equipment_filter


## The stored value is the button's slot plus one; zero means "no equipment predicate".
func set_equipment_filter(value: int) -> void:
	_equipment_filter = value


func equipment_owner_count() -> int:
	return _equipment_owners.size()


func has_equipment(spirit: RocoEdgeOfficialStorageRoster.Row, slot: int) -> bool:
	if slot != _equipment_filter - 1 or spirit == null or spirit.identity == null:
		return false
	var owners: PackedInt64Array = _equipment_owners.get(spirit.identity.id, PackedInt64Array())
	return owners.has(spirit.identity.caught_time)


## "全部" shares its dropdown with sex, group and equipment; property and search have
## independent controls and stay untouched here.
func clear_dropdown_criteria() -> void:
	_sort_mode = 0
	_sex_filter = 0
	_group_filter = 0
	_equipment_filter = 0


## A filter is temporary presentation state for one visit/account. Reused scene nodes
## outlive a visit, so clear the criteria and the derived cache together.
func clear_criteria() -> void:
	clear_dropdown_criteria()
	_element_filter = 0
	_cached.clear()
	_dirty = true


func clear_cache() -> void:
	_cached.clear()
	_equipment_owners.clear()
	_dirty = true


func filtered(
	rows_provider: Callable, query: String, lookups: Lookups, host_available: bool
) -> Array[RocoEdgeOfficialStorageRoster.Row]:
	if not _dirty:
		return _cached
	var filtered: Array[RocoEdgeOfficialStorageRoster.Row] = []
	_equipment_owners.clear()
	if not host_available:
		return filtered
	var source_spirits: Array[RocoEdgeOfficialStorageRoster.Row] = rows_provider.call()
	var needs_definition := _element_filter != 0
	# Search repeats for every stored instance, but the answer depends only on the
	# species and the query. Cache within this pass so M rows sharing K species
	# perform K name lookups instead of M.
	var search_matches_by_id: Dictionary[int, bool] = {}
	# One equipment pass per filter computation; retain no inventory copy or index
	# between computations. Keys include the exact owner's instance identity.
	if _equipment_filter != 0:
		var equipment_snapshot: Array[RocoEdgePetEquipment] = lookups.equipment_snapshot.call()
		for equipment: RocoEdgePetEquipment in equipment_snapshot:
			if equipment.slot() != _equipment_filter - 1: continue
			var owner: RocoEdgeSpiritIdentity = equipment.owner()
			if owner == null: continue
			var caught_times: PackedInt64Array = _equipment_owners.get(
				int(owner.spirit_id()), PackedInt64Array())
			caught_times.append(int(owner.caught_time()))
			_equipment_owners[int(owner.spirit_id())] = caught_times
	var rows: Array[RocoEdgeOfficialStorageRoster.StorageSortRow] = []
	for ordinal in range(source_spirits.size()):
		var spirit: RocoEdgeOfficialStorageRoster.Row = source_spirits[ordinal]
		if spirit == null or spirit.identity == null:
			continue
		var spirit_id := spirit.identity.id
		if not query.is_empty():
			if not search_matches_by_id.has(spirit_id):
				var name: String = lookups.pet_name.call(spirit_id)
				search_matches_by_id[spirit_id] = lookups.search_matches.call(
					name, spirit_id, query)
			if not search_matches_by_id[spirit_id]:
				continue
		if _sex_filter != 0 and spirit.sex != (RocoEdgeSpiritSex.MALE if _sex_filter == 1 else RocoEdgeSpiritSex.FEMALE):
			continue
		if needs_definition:
			var definition: RocoEdgeCatalogPet = lookups.pet.call(spirit_id)
			var elements: Array[int] = definition.elements
			var matches_element := false
			for element: int in elements:
				if element == _element_filter:
					matches_element = true
					break
			if not matches_element:
				continue
		if _group_filter != 0:
			var groups: PackedInt32Array = lookups.group_ids.call(spirit_id)
			if not groups.has(_group_filter):
				continue
		if _equipment_filter != 0:
			var matches_equipment: bool = lookups.has_equipment.call(spirit, _equipment_filter - 1)
			if not matches_equipment:
				continue
		var storage_time := 0
		if spirit is RocoEdgeOfficialStorageRoster.SpiritRow:
			storage_time = (spirit as RocoEdgeOfficialStorageRoster.SpiritRow).storage_time
		rows.append(RocoEdgeOfficialStorageRoster.StorageSortRow.new(
			spirit, ordinal, storage_time,
			lookups.measurement.call(spirit_id, false) if _sort_mode == 4 else -INF,
			lookups.measurement.call(spirit_id, true) if _sort_mode == 5 else -INF
		))
	RocoEdgeOfficialStorageRoster.sort(rows, _sort_mode)
	for row: RocoEdgeOfficialStorageRoster.StorageSortRow in rows:
		filtered.append(row.spirit)
	_cached = filtered
	_equipment_owners.clear()
	_dirty = false
	return _cached
