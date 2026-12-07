extends RefCounted
class_name RocoEdgeOfficialBagInventoryPresenter


## 物品页与装备页的格子、页码和悬浮描述。宿主快照与「正在操作」都通过 `Callable`
## 注入，presenter 本身不持有 `_host`，也不发请求；页码与筛选条件归
## `RocoEdgeOfficialBagInventoryState` 所有。
var _view: RocoEdgeOfficialBagSceneBindings.Inventory
var _details: RocoEdgeOfficialBagSceneBindings.Details
var _state: RocoEdgeOfficialBagInventoryState
var _catalog: Callable
var _items_snapshot: Callable
var _equipment_snapshot: Callable
var _bag_snapshot: Callable
var _equipment_busy: Callable
var _equipment_quality: Callable
var _equipment_description: Callable


func _init(
	inventory_view: RocoEdgeOfficialBagSceneBindings.Inventory,
	details_view: RocoEdgeOfficialBagSceneBindings.Details,
	inventory_state: RocoEdgeOfficialBagInventoryState,
	catalog: Callable,
	items_snapshot: Callable,
	equipment_snapshot: Callable,
	bag_snapshot: Callable,
	equipment_busy: Callable,
	equipment_quality: Callable,
	equipment_description: Callable
) -> void:
	_view = inventory_view
	_details = details_view
	_state = inventory_state
	_catalog = catalog
	_items_snapshot = items_snapshot
	_equipment_snapshot = equipment_snapshot
	_bag_snapshot = bag_snapshot
	_equipment_busy = equipment_busy
	_equipment_quality = equipment_quality
	_equipment_description = equipment_description


func render(tab: RocoEdgeOfficialBagRules.Tab, selected: int) -> void:
	# Hidden inventories bind their latest backend values when their tab opens.
	if tab == RocoEdgeOfficialBagRules.Tab.ITEMS:
		render_items()
	elif tab == RocoEdgeOfficialBagRules.Tab.EQUIPMENT:
		render_equipment(selected)


func render_items() -> void:
	var catalog: RocoEdgeOfficialCatalog = _catalog.call()
	var visible_items: Array[RocoEdgePetItem] = []
	for item: RocoEdgePetItem in _items_snapshot.call():
		# The bag shows exactly what the server put in this account's bag. Whether the
		# shared static data knows the definition changes the displayed label, never
		# whether the player can see an owned item.
		if item != null and item.count() > 0:
			visible_items.append(item)
	_state.visible_items = visible_items
	var item_pages := _state.item_pages()
	_state.clamp_page(item_pages)
	_set_pager("itemShellUI/pagerUI", item_pages)
	for index in range(_view.item_cells.size()):
		var cell: RocoEdgeOfficialBagSceneBindings.Cell = _view.item_cells[index]
		var absolute := _state.page * RocoEdgeOfficialBagInventoryState.ITEM_PAGE_SIZE + index
		var item: RocoEdgePetItem = visible_items[absolute] if absolute < visible_items.size() else null
		RocoEdgeOfficialTextureButton.set_disabled_state(cell.button, item == null)
		cell.count.text = str(item.count()) if item != null else ""
		if item != null:
			cell.icon.load_key(RocoEdgeResourceKey.item_icon(item.id()))
			var definition := catalog.item(item.id())
			var name := definition.name
			var description := definition.description
			if name.is_empty():
				name = "道具 #%s（官方资料未就绪）" % item.id()
			if not definition.found:
				description = definition.error_message
			_details.item_hover.set_item(cell.button, name, description)
		else:
			cell.icon.show_local(null)
			_details.item_hover.set_item(cell.button, "", "")


func render_equipment(selected: int) -> void:
	var catalog: RocoEdgeOfficialCatalog = _catalog.call()
	var equipment_snapshot: Array[RocoEdgePetEquipment] = _equipment_snapshot.call()
	var equipment_busy: bool = _equipment_busy.call()
	_state.collect_equipment(equipment_snapshot)
	# The bag arrives in the order the grid draws it (品质从高到低、同品质按部位), which the host
	# owns; filtering above keeps that order, so the window never re-sorts.
	var equipment_pages := _state.equipment_pages()
	_state.clamp_page(equipment_pages)
	_set_pager("currentEquipUI/cellBg", equipment_pages)
	var filters := _view.equipment_filters
	for index in range(filters.slots.size()):
		filters.slots[index].selected = index == _state.slot_filter
	filters.only_free.selected = _state.only_free
	filters.quality.set_caption_text(_state.equipment_filter_caption(str(_equipment_quality.call(_state.quality_filter))))
	_view.set_text("currentEquipUI/cellBg/txtBagSize", "数量：%d" % equipment_snapshot.size())
	var bag: Array[RocoEdgeSpirit] = _bag_snapshot.call()
	var selected_spirit: RocoEdgeSpirit = bag[selected] if selected >= 0 and selected < bag.size() else null
	var has_worn := false
	if selected_spirit != null:
		for equipment: RocoEdgePetEquipment in equipment_snapshot:
			if RocoEdgeOfficialBagRules.equipment_owned_by(equipment, selected_spirit):
				has_worn = true
				break
	var remove_all_button := _view.nodes.get("currentEquipUI/cellBg/btnDownCurEquip") as BaseButton
	if remove_all_button != null:
		RocoEdgeOfficialTextureButton.set_disabled_state(remove_all_button, not has_worn or equipment_busy)
	for index in range(_view.equipment_cells.size()):
		var cell: RocoEdgeOfficialBagSceneBindings.Cell = _view.equipment_cells[index]
		var absolute := _state.page * RocoEdgeOfficialBagInventoryState.EQUIPMENT_PAGE_SIZE + index
		var equipment: RocoEdgePetEquipment = _state.visible_equipment[absolute] if absolute < _state.visible_equipment.size() else null
		RocoEdgeOfficialTextureButton.set_disabled_state(cell.button, equipment == null)
		if cell.hit != null:
			cell.hit.visible = true
			RocoEdgeOfficialTextureButton.set_disabled_state(cell.hit, equipment == null or equipment_busy)
		cell.count.text = ""
		if equipment != null:
			cell.icon.load_key(RocoEdgeResourceKey.equipment_image(equipment.slot(), equipment.definition_id()))
			var owner: RocoEdgeSpiritIdentity = equipment.owner()
			var owner_pet := _owner_pet(owner, bag)
			cell.owner_frame.visible = owner != null
			if owner_pet != null:
				cell.owner_icon.load_key(RocoEdgeResourceKey.spirit_icon(owner_pet.skin_id() if owner_pet.skin_id() > 0 else owner_pet.id()))
			elif owner != null:
				cell.owner_icon.load_key(RocoEdgeResourceKey.spirit_icon(owner.spirit_id()))
			else:
				cell.owner_icon.show_local(null)
			var definition := catalog.equipment(equipment.slot(), equipment.definition_id())
			var target: Control = cell.hit if cell.hit != null else cell.button
			var name := definition.name if not definition.name.is_empty() else "装备 #%d" % equipment.definition_id()
			cell.button.tooltip_text = ""
			_details.equipment_tooltip.set_item(target, name, str(_equipment_description.call(equipment)))
		else:
			cell.icon.show_local(null)
			cell.owner_icon.show_local(null)
			cell.owner_frame.visible = false
			cell.button.tooltip_text = ""
			if cell.hit != null:
				_details.equipment_tooltip.set_item(cell.hit, "", "")


func _owner_pet(owner: RocoEdgeSpiritIdentity, bag: Array[RocoEdgeSpirit]) -> RocoEdgeSpirit:
	if owner == null:
		return null
	for pet: RocoEdgeSpirit in bag:
		if pet.id() == owner.spirit_id() and pet.caught_time() == owner.caught_time():
			return pet
	return null


func _set_pager(path: String, pages: int) -> void:
	var page_text := "%s/pageText" % path
	_view.set_text(page_text, "%d/%d" % [_state.page + 1, pages])
	var previous := "%s/prevPageButton" % path
	if _view.nodes.has(previous) and _view.nodes[previous] is BaseButton:
		RocoEdgeOfficialTextureButton.set_disabled_state(_view.nodes[previous], _state.page == 0)
	var next := "%s/nextPageButton" % path
	if _view.nodes.has(next) and _view.nodes[next] is BaseButton:
		RocoEdgeOfficialTextureButton.set_disabled_state(_view.nodes[next], _state.page + 1 >= pages)
