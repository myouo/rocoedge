extends Control
class_name RocoEdgeBagEquipmentStoragePanel

## The equipment storage page. Scenes/BagEquipmentStoragePanel.tscn owns the shell
## artwork, the slot filters with both of their states, the sixteen cells and the
## selection menu; this reads the host's storage snapshot into them.

signal sale_requested(equipment: RocoEdgeStoredEquipment, safe_code: String)

# The archive's four slot filters sit before the quality one, which opens a menu
# instead of narrowing the list itself.
const SLOT_FILTERS := 4
const CELLS := 16

var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _view: RocoEdgeBagEquipmentStorageSceneBindings
var _catalog: RocoEdgeOfficialCatalog
var _selected: RocoEdgeStoredEquipment
var _page := 0
var _slot_filter := 0
var _quality_filter := 0


func _quality_name(value: int) -> String:
	return str(_host.equipment_quality_name(value)) if _host != null else ""


func _attribute_name(value: int) -> String:
	return str(_host.equipment_attribute_name(value)) if _host != null else ""


func _ready() -> void:
	_view = RocoEdgeBagEquipmentStorageSceneBindings.bind(self)
	for index in range(_view.filters.size()):
		_view.filters[index].pressed.connect(_filter_pressed.bind(index))
	_view.quality_filter.pressed.connect(_filter_pressed.bind(SLOT_FILTERS))
	for index in range(_view.cells.size()):
		var cell: RocoEdgeOfficialTextureButton = _view.cells[index].button
		cell.pressed.connect(_select.bind(index))
	_view.quality_menu.id_pressed.connect(_on_quality_chosen)
	_view.previous.pressed.connect(_change_page.bind(-1))
	_view.next.pressed.connect(_change_page.bind(1))
	_view.close.pressed.connect(close)
	_view.refresh.pressed.connect(_refresh_storage)
	_view.sell_action.pressed.connect(_sell)
	_view.take_action.pressed.connect(_take)


func set_catalog(catalog: RocoEdgeOfficialCatalog) -> void:
	_catalog = catalog


func bind(runtime_host: Variant) -> void:
	if _host == runtime_host:
		return
	unbind()
	_host = runtime_host
	if _host == null:
		return
	_binding.connect_to(_host, &"pet_equipment_storage_ready", _on_storage_ready)
	_binding.connect_to(_host, &"pet_command_failed", _on_command_failed)
	bind_assets(_host)
	_render()


func unbind() -> void:
	close()
	_binding.disconnect_all()
	for cell in _view.cells:
		cell.icon.bind(null)
	_host = null


func _exit_tree() -> void:
	unbind()


func bind_assets(runtime_host: Variant) -> void:
	for cell in _view.cells:
		cell.icon.bind(runtime_host)


func open() -> void:
	visible = true
	_page = 0
	_selected = null
	_view.menu.visible = false
	_render()
	_refresh_storage()


func close() -> void:
	_view.equipment_tooltip.hide_tip()
	_view.quality_menu.hide()
	_view.safe_code.clear()
	visible = false
	_selected = null
	_view.menu.visible = false


func _stored_equipment_snapshot() -> Array[RocoEdgeStoredEquipment]:
	if _host == null:
		return []
	return _host.pet_equipment_storage_snapshot()


func _stored_current_num() -> int:
	return int(_host.pet_equipment_storage_current_num()) if _host != null else 0


func _stored_capacity() -> int:
	return int(_host.pet_equipment_storage_capacity()) if _host != null else 0


func _stored_need_safe_code() -> bool:
	return _host != null and bool(_host.pet_equipment_storage_need_safe_code())


func _stored_busy() -> bool:
	if _host == null: return false
	for operation: int in [RocoEdgeRequestOperation.EQUIPMENT_STORAGE, RocoEdgeRequestOperation.EQUIPMENT_TO_BAG, RocoEdgeRequestOperation.EQUIPMENT_TO_STORAGE, RocoEdgeRequestOperation.EQUIPMENT_STORAGE_SELL]:
		if _host.pending_operation(operation): return true
	return false


func _stored_error() -> String:
	if _host == null:
		return ""
	if _host.has_method("has_pet_failure") and _host.has_method("pet_failure_operation"):
		if not bool(_host.has_pet_failure()) or not RocoEdgeRequestOperation.is_equipment(int(_host.pet_failure_operation())):
			return ""
	return str(_host.pet_last_error())


func _filter_pressed(index: int) -> void:
	if index == SLOT_FILTERS:
		var anchor := _view.quality_filter
		var anchor_rect := anchor.get_global_rect()
		var screen_pos := anchor.get_screen_position()
		var scale_y := get_viewport().get_final_transform().get_scale().y
		_view.quality_menu.position = Vector2i(int(roundf(screen_pos.x)), int(roundf(screen_pos.y + anchor_rect.size.y * scale_y)))
		_view.quality_menu.popup()
		return
	_slot_filter = index
	_page = 0
	_selected = null
	_view.menu.visible = false
	_render()


func _on_quality_chosen(quality: int) -> void:
	_quality_filter = quality
	_page = 0
	_selected = null
	_view.menu.visible = false
	_render()


func _filtered() -> Array[RocoEdgeStoredEquipment]:
	var result: Array[RocoEdgeStoredEquipment] = []
	for item in _stored_equipment_snapshot():
		if item != null and (_slot_filter == 0 or item.slot() == _slot_filter - 1) and (_quality_filter == 0 or item.quality() == _quality_filter):
			result.append(item)
	return result


func _render() -> void:
	if _host == null or _view.status == null or not visible:
		return
	var items := _filtered()
	var pages := maxi(1, int(ceil(float(items.size()) / 16.0)))
	_page = clampi(_page, 0, pages - 1)
	_view.page_text.text = "%d/%d" % [_page + 1, pages]
	_view.title.text = "数量：%d/%d" % [_stored_current_num(), _stored_capacity()]
	for index in range(_view.cells.size()):
		var cell: RocoEdgeBagEquipmentStorageSceneBindings.Cell = _view.cells[index]
		var absolute := _page * 16 + index
		var item: RocoEdgeStoredEquipment = items[absolute] if absolute < items.size() else null
		RocoEdgeOfficialTextureButton.set_disabled_state(cell.button, item == null or _stored_busy())
		cell.button.selected = item != null and _same_equipment(item, _selected)
		if item != null:
			cell.icon.load_key(RocoEdgeResourceKey.equipment_image(item.slot(), item.definition_id()))
			var definition := _catalog.equipment(item.slot(), item.definition_id())
			var body := "%s · 官方装备资料未就绪\n%s +%d\n%s +%d\n装备仓库" % [
				_quality_name(item.quality()),
				_attribute_name(item.base_attr()), item.base_value(),
				_attribute_name(item.special_attr()), item.special_value(),
			] if not definition.found else "%s · 穿戴等级 %d\n%s +%d\n%s +%d\n装备仓库" % [
				_quality_name(item.quality()), definition.required_level,
				_attribute_name(item.base_attr()), item.base_value(),
				_attribute_name(item.special_attr()), item.special_value(),
			]
			var name := definition.name if definition.found else "装备 #%d（官方资料未就绪）" % item.definition_id()
			_view.equipment_tooltip.set_item(cell.button, name, body)
		else:
			cell.icon.show_local(null)
			_view.equipment_tooltip.set_item(cell.button, "", "")
	for index in range(_view.filters.size()):
		_view.filters[index].selected = index == _slot_filter
	_view.quality_filter.set_caption_text("全部" if _quality_filter == 0 else _quality_name(_quality_filter))
	_view.safe_label.visible = _stored_need_safe_code() and not _stored_busy()
	_view.safe_code.visible = _stored_need_safe_code() and not _stored_busy()
	_view.status.text = (
		"正在同步装备仓库…" if _stored_busy() else
		_stored_error() if not _stored_error().is_empty() else
		"点击刷新读取装备仓库" if _stored_equipment_snapshot().is_empty() else ""
	)
	if _selected != null:
		var selected_definition := _catalog.equipment(_selected.slot(), _selected.definition_id())
		_view.detail.text = (
			selected_definition.name if selected_definition.found
			else "装备 #%d（官方资料未就绪）" % _selected.definition_id()
		)
	else:
		_view.detail.text = ""
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.previous, _page == 0)
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.next, _page + 1 >= pages)
	_view.refresh.visible = _stored_equipment_snapshot().is_empty()
	if _selected != null and not items.any(func(item: RocoEdgeStoredEquipment) -> bool: return _same_equipment(item, _selected)):
		_selected = null
		_view.menu.visible = false


func _select(index: int) -> void:
	if _stored_busy(): return
	_view.equipment_tooltip.hide_tip()
	var items := _filtered()
	var absolute := _page * 16 + index
	if absolute >= items.size():
		return
	_selected = items[absolute]
	var cell: Control = _view.cells[index].button
	_view.menu.position = Vector2(minf(cell.position.x + cell.size.x - 5, size.x - 70), minf(cell.position.y + 8, size.y - 70))
	_view.menu.visible = true
	_render()


func _change_page(direction: int) -> void:
	_page = maxi(0, _page + direction)
	_selected = null
	_view.menu.visible = false
	_render()


func _take() -> void:
	var item := _current_selection()
	if item == null:
		return
	_view.menu.visible = false
	if not _host.pet_move_equipment_to_bag(item.server_id(), item.caught_time()):
		_view.status.text = "装备暂时无法取回，请刷新后重试"
	else:
		_render()


func _sell() -> void:
	var item := _current_selection()
	if item == null:
		return
	var safe := _view.safe_code.text.strip_edges()
	if _stored_need_safe_code() and not _valid_safe_code(safe):
		_view.safe_code.grab_focus()
		return
	_view.menu.visible = false
	sale_requested.emit(item, safe)


func _current_selection() -> RocoEdgeStoredEquipment:
	if _stored_busy(): return null
	for item in _stored_equipment_snapshot():
		if _same_equipment(item, _selected):
			return item
	return null


func _same_equipment(left: RocoEdgeStoredEquipment, right: RocoEdgeStoredEquipment) -> bool:
	return left != null and right != null and left.server_id() == right.server_id() and left.caught_time() == right.caught_time()


func _refresh_storage() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_refresh_storage"): return
	if _stored_busy():
		return
	var admission: RocoEdgeRequestAdmission = _host.pet_refresh_equipment_storage()
	# A refused read dispatches nothing and publishes nothing. Keep the list that is
	# already on screen and say why it did not move.
	_render()
	if admission == null or not admission.is_accepted():
		_view.status.text = admission.refusal_text() if admission != null else "装备仓库刷新未能提交，请稍后重试。"


func _on_storage_ready(_id: int, _current_num: int, _capacity: int, _need_safe_code: bool, _equipment: Array[RocoEdgeStoredEquipment]) -> void:
	_render()


func _on_command_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if not RocoEdgeRequestOperation.is_equipment(operation):
		return
	_render()
	_view.status.text = message


func _valid_safe_code(value: String) -> bool:
	return RocoEdgePetSafeCode.is_valid_six_digit(value)
