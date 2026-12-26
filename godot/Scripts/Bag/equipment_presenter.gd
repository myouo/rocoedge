extends RefCounted
class_name RocoEdgeOfficialBagEquipmentPresenter


## 装备操作（穿戴/卸下、全部卸下、出售、入库）的弹窗与待决状态。根脚本仍然解析
## 按钮路径并发出宿主请求，这里只把已解析的装备选择投影到对话框上。
var _view: RocoEdgeOfficialBagSceneBindings
var _quantity: RocoEdgeOfficialBagQuantityPresenter
var _bag_snapshot: Callable
var _equipment_snapshot: Callable
var _selected_index: Callable
var _catalog: Callable
var _host: Variant = null
var _busy: Callable
var _request: Callable
var _close_transient: Callable
var _quality: Callable
var _visible: Callable

var _chosen: RocoEdgePetEquipment = null
var _chosen_key := ""
var _remove_all_worn := false
var _sale := RocoEdgeBagEquipmentSale.new()


func _init(
	view: RocoEdgeOfficialBagSceneBindings,
	quantity: RocoEdgeOfficialBagQuantityPresenter,
	bag_snapshot: Callable,
	equipment_snapshot: Callable,
	selected_index: Callable,
	catalog: Callable,
	busy: Callable,
	request: Callable,
	close_transient: Callable,
	quality: Callable,
	is_visible: Callable
) -> void:
	_view = view
	_quantity = quantity
	_bag_snapshot = bag_snapshot
	_equipment_snapshot = equipment_snapshot
	_selected_index = selected_index
	_catalog = catalog
	_busy = busy
	_request = request
	_close_transient = close_transient
	_quality = quality
	_visible = is_visible


func set_host(host: Variant) -> void:
	_host = host


func bind() -> void:
	_view.dialogs.equipment_overlay.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			_close_transient.call()
	)
	if _view.panels.equipment_storage != null:
		_view.panels.equipment_storage.sale_requested.connect(request_stored_sale)
	# Both sale entries — the chosen bag item and the stored one — only raise the
	# confirmation and fill it; the commit is this one button, and it reads whichever
	# of the two pending selections is armed. Without it the dialog is inert.
	_view.dialogs.equipment_sale_confirm.pressed.connect(confirm_sale)
	_view.dialogs.equipment_sale_cancel.pressed.connect(cancel_sale)
	for cell: RocoEdgeOfficialBagSceneBindings.WornCell in _view.inventory.worn_cells:
		cell.button.pressed.connect(open_worn.bind(cell.slot))


func close() -> void:
	if _view.dialogs.equipment_overlay != null:
		_view.dialogs.equipment_overlay.visible = false
	if _view.dialogs.equipment_sale_confirmation != null:
		_view.dialogs.equipment_sale_confirmation.visible = false
	_chosen = null
	_chosen_key = ""
	_remove_all_worn = false
	_sale.reset()
	if _view.dialogs.equipment_sale_safe_code != null:
		_view.dialogs.equipment_sale_safe_code.text = ""
	set_sale_pending(false)


func removing_all() -> bool:
	return _remove_all_worn


func open(equipment: RocoEdgePetEquipment, cell: Control) -> void:
	if equipment == null or _selected_out_of_range() or bool(_busy.call()):
		return
	_close_transient.call()
	var target := _selected_spirit()
	choose(equipment, target)
	var owned := RocoEdgeOfficialBagRules.equipment_owned_by(equipment, target)
	_view.dialogs.equipment_menu.position = menu_position(
		_view.canvas.get_local_mouse_position(), Rect2(cell.position, cell.size))
	_view.dialogs.equipment_menu.visible = true
	_view.inventory.nodes["equipmentMenu/state/equipBtn/img_bg0"].visible = not owned
	_view.inventory.nodes["equipmentMenu/state/getOffBtn/img_bg1"].visible = owned
	for action: RocoEdgeOfficialBagSceneBindings.EquipmentMenuAction in _view.inventory.equipment_menu.all():
		if action.hit != null:
			RocoEdgeOfficialTextureButton.set_disabled_state(action.hit, bool(_busy.call()))
	show_overlay()


## 已解析的装备选择（当前穿戴者身份随选择一起保存，服务器回包后仍按它核对）。
func choose(equipment: RocoEdgePetEquipment, spirit: RocoEdgeSpirit) -> void:
	_chosen = equipment
	_chosen_key = _spirit_key(spirit)


func menu_position(pointer: Vector2, trigger: Rect2) -> Vector2:
	var anchor := pointer if trigger.has_point(pointer) else trigger.get_center()
	return Vector2(
		clampf(anchor.x + 10, 8, RocoEdgeDesignCanvas.SIZE.x - _view.dialogs.equipment_menu.size.x - 8),
		clampf(anchor.y + 10, 8, RocoEdgeDesignCanvas.SIZE.y - _view.dialogs.equipment_menu.size.y - 8)
	)


func show_overlay() -> void:
	# The dialogs sit after the grids in Scenes/OfficialBag.tscn, so the authored order —
	# not a reparent — is what puts the menu above the cells it was opened from.
	_view.dialogs.equipment_overlay.visible = true


func confirm() -> void:
	if _chosen == null or _selected_out_of_range() or bool(_busy.call()):
		return
	var target := _selected_spirit()
	if _chosen_key != _spirit_key(target):
		_close_transient.call()
		return
	var equipment := _current_choice()
	if equipment == null:
		_close_transient.call()
		return
	var owned := RocoEdgeOfficialBagRules.equipment_owned_by(equipment, target)
	if not owned:
		# Only equipping depends on the official definition's required level. Taking
		# an item off is an operation on the owned instance, so an absent definition
		# must not strand equipment that is already worn.
		var definition: RocoEdgeCatalogEquipment = _catalog.call().equipment(
			equipment.slot(), equipment.definition_id())
		if not definition.found:
			# A missing definition has no authoritative required level. Never treat the
			# empty record's zero as "equippable at level 0".
			_view.details.status.text = "官方装备资料未就绪，无法确认穿戴等级，请稍后重试"
			return
		var level_check: RefCounted = _host.pet_equipment_level_check(
			int(definition.required_level), int(target.level()))
		if not bool(level_check.accepted()):
			_view.details.status.text = String(level_check.message())
			return
	var accepted: bool = bool(
		_request.call(
			RocoEdgeRequestOperation.EQUIPMENT_UNEQUIP,
			_host.pet_unequip_equipment.bind(equipment.server_id(), equipment.caught_time(), target.id(), target.caught_time())
		) if owned else
		_request.call(
			RocoEdgeRequestOperation.EQUIPMENT_EQUIP,
			_host.pet_equip_equipment.bind(equipment.server_id(), equipment.caught_time(), target.bag_index(), target.id(), target.caught_time())
		)
	)
	_close_transient.call()
	if not accepted:
		_view.details.status.text = "装备当前无法更换，请刷新后重试"


func open_worn(slot: int) -> void:
	if _selected_out_of_range() or bool(_busy.call()):
		return
	var target := _selected_spirit()
	for equipment: RocoEdgePetEquipment in _equipment_list():
		if equipment.slot() == slot and RocoEdgeOfficialBagRules.equipment_owned_by(equipment, target):
			open(equipment, _view.inventory.worn_cells[slot].button)
			return


func open_remove_all() -> void:
	if _selected_out_of_range() or bool(_busy.call()):
		return
	var target := _selected_spirit()
	var names: Array[String] = []
	for equipment: RocoEdgePetEquipment in _equipment_list():
		if RocoEdgeOfficialBagRules.equipment_owned_by(equipment, target):
			var definition: RocoEdgeCatalogEquipment = _catalog.call().equipment(
				equipment.slot(), equipment.definition_id())
			names.append(_equipment_label(definition, equipment.definition_id()))
	if names.is_empty():
		return
	_close_transient.call()
	_remove_all_worn = true
	_chosen_key = _spirit_key(target)
	_quantity.show_remove_all(target, names)


func confirm_unequip_all() -> void:
	if not _remove_all_worn or _selected_out_of_range() or bool(_busy.call()):
		return
	var target := _selected_spirit()
	if _chosen_key != _spirit_key(target):
		_close_transient.call()
		return
	var accepted: bool = bool(_request.call(
		RocoEdgeRequestOperation.EQUIPMENT_UNEQUIP_ALL,
		_host.pet_unequip_all_equipment.bind(target.id(), target.caught_time())))
	_close_transient.call()
	if not accepted:
		_view.details.status.text = "当前无法卸下全部装备，请刷新后重试"


func move_to_storage() -> void:
	var equipment := _current_choice()
	var accepted := false
	if equipment != null:
		accepted = bool(_request.call(
			RocoEdgeRequestOperation.EQUIPMENT_TO_STORAGE,
			_host.pet_move_equipment_to_storage.bind(equipment.server_id(), equipment.caught_time())))
	_close_transient.call()
	if not accepted:
		_view.details.status.text = "装备暂时无法入库，请刷新后重试"


func request_sale() -> void:
	var equipment := _current_choice()
	if equipment == null:
		_close_transient.call()
		return
	var key := "%d:%d" % [equipment.server_id(), equipment.caught_time()]
	if not _sale.begin_probe(key, bool(_host.pending_operation(RocoEdgeRequestOperation.SAFE_CODE_STATUS))):
		return
	if not _host.pet_query_safe_code_status():
		_sale.clear_probe()
		_view.details.status.text = "当前无法检测安全码状态，请稍后重试。"
	else:
		_view.details.status.text = "正在检测安全码状态…"


## 仓库里的装备不经过当前宠物选择，直接把待售实例与安全码带到确认框。
func request_stored_sale(equipment: RocoEdgeStoredEquipment, safe_code: String) -> void:
	_close_transient.call()
	_sale.begin_stored_sale(equipment, safe_code)
	var definition: RocoEdgeCatalogEquipment = _catalog.call().equipment(
		equipment.slot(), equipment.definition_id())
	var name := _equipment_label(definition, equipment.definition_id())
	_view.dialogs.equipment_sale_text.text = "出售仓库中的 %s（%s）？\n出售后无法撤销。" % [
		name, str(_quality.call(equipment.quality()))]
	_view.dialogs.equipment_sale_safe_code.visible = false
	_view.dialogs.equipment_sale_safe_code_label.visible = false
	show_sale_confirmation()


func show_sale_confirmation() -> void:
	set_sale_pending(false)
	_view.dialogs.equipment_sale_confirmation.visible = true


func cancel_sale() -> void:
	if bool(_host.pending_operation(RocoEdgeRequestOperation.EQUIPMENT_SELL)) \
		or bool(_host.pending_operation(RocoEdgeRequestOperation.EQUIPMENT_STORAGE_SELL)):
		return
	_close_transient.call()


func set_sale_pending(pending: bool) -> void:
	if _view.dialogs.equipment_sale_confirm != null:
		RocoEdgeOfficialTextureButton.set_disabled_state(_view.dialogs.equipment_sale_confirm, pending)
	if _view.dialogs.equipment_sale_cancel != null:
		RocoEdgeOfficialTextureButton.set_disabled_state(_view.dialogs.equipment_sale_cancel, pending)
	if _view.dialogs.equipment_sale_safe_code != null:
		_view.dialogs.equipment_sale_safe_code.editable = not pending


func set_safe_code_required(requires_code: bool) -> void:
	_view.dialogs.equipment_sale_safe_code.visible = requires_code
	_view.dialogs.equipment_sale_safe_code_label.visible = requires_code


func safe_code_valid(code: String) -> bool:
	return RocoEdgePetSafeCode.is_valid_optional_six_digit(code)


## 当前选择的安全码探测已返回：只有仍指向同一装备、同一宠物且窗口可见时才弹确认框。
func on_safe_code_status(_id: int, requires_code: bool) -> void:
	if not _sale.has_probe():
		return
	var equipment := _current_choice()
	var key := "%d:%d" % [equipment.server_id(), equipment.caught_time()] if equipment != null else ""
	var selected := _selected_spirit()
	if not _sale.probe_matches(key) or _chosen_key != _spirit_key(selected) or not bool(_visible.call()):
		_sale.clear_probe()
		return
	_sale.clear_probe()
	_show_sale_for_choice(equipment)


## 安全码探测失败后，下一次点出售必须重新探测。
func on_safe_code_failed() -> void:
	_sale.clear_probe()


## 会话断线后 Rust 会丢弃旧 presentation_epoch 的出售与安全码回包，本地锁必须释放。
func on_session_disconnected() -> void:
	set_sale_pending(false)
	_sale.clear_probe()


func confirm_sale() -> void:
	var stored: RocoEdgeStoredEquipment = _sale.pending_stored_sale()
	if stored != null:
		var code := _sale.pending_stored_safe_code()
		var accepted: bool = bool(_host.pet_sell_equipment_from_storage(
			stored.server_id(), stored.caught_time(), code))
		_close_transient.call()
		if not accepted:
			_view.details.status.text = "仓库装备当前无法出售，请刷新后重试"
		return
	var equipment := _current_choice()
	if equipment == null:
		_close_transient.call()
		return
	if bool(_busy.call()):
		return
	var safe_code := _view.dialogs.equipment_sale_safe_code.text.strip_edges()
	if not safe_code_valid(safe_code):
		_view.details.status.text = "请输入六位数字安全码。"
		_view.dialogs.equipment_sale_safe_code.grab_focus()
		return
	var accepted: bool = bool(_request.call(
		RocoEdgeRequestOperation.EQUIPMENT_SELL,
		_host.pet_sell_equipment.bind(equipment.server_id(), equipment.caught_time(), safe_code)))
	if accepted:
		set_sale_pending(true)
		_view.dialogs.equipment_sale_text.text = "正在出售装备，请等待服务器确认…"
	else:
		_view.details.status.text = "装备当前无法出售，请刷新后重试"


## 宿主回包失败时保留确认框，供玩家改安全码重试。
func fail_sale(message: String, requires_code: bool) -> void:
	set_sale_pending(false)
	_view.dialogs.equipment_sale_text.text = message if not message.is_empty() else "出售失败，请检查安全码并重试。"
	if requires_code:
		set_safe_code_required(true)
		_view.dialogs.equipment_sale_safe_code.grab_focus()


func _show_sale_for_choice(equipment: RocoEdgePetEquipment) -> void:
	var definition: RocoEdgeCatalogEquipment = _catalog.call().equipment(
		equipment.slot(), equipment.definition_id())
	var name := _equipment_label(definition, equipment.definition_id())
	var requires_code := bool(_host.pet_safe_code_required())
	_view.dialogs.equipment_sale_text.text = "出售 %s（%s）？\n出售后无法撤销。" % [
		name, str(_quality.call(equipment.quality()))]
	_view.dialogs.equipment_sale_safe_code.text = ""
	set_safe_code_required(requires_code)
	_view.dialogs.equipment_overlay.visible = false
	show_sale_confirmation()
	if requires_code:
		_view.dialogs.equipment_sale_safe_code.grab_focus()


func _current_choice() -> RocoEdgePetEquipment:
	if _chosen == null:
		return null
	for equipment: RocoEdgePetEquipment in _equipment_list():
		if equipment.server_id() == _chosen.server_id() and equipment.caught_time() == _chosen.caught_time():
			return equipment
	return null


func _equipment_label(definition: RocoEdgeCatalogEquipment, equipment_id: int) -> String:
	if definition.found and not definition.name.is_empty():
		return definition.name
	if definition.status == RocoEdgeCatalogEquipment.Status.MISSING:
		return "装备 #%d（官方未收录）" % equipment_id
	return "装备 #%d（官方资料未就绪）" % equipment_id


func _selected_spirit() -> RocoEdgeSpirit:
	var bag: Array[RocoEdgeSpirit] = _bag_snapshot.call()
	var index := int(_selected_index.call())
	if index < 0 or index >= bag.size():
		return null
	return bag[index]


func _selected_out_of_range() -> bool:
	var bag: Array[RocoEdgeSpirit] = _bag_snapshot.call()
	var index := int(_selected_index.call())
	return index < 0 or index >= bag.size()


func _equipment_list() -> Array[RocoEdgePetEquipment]:
	var equipment: Array[RocoEdgePetEquipment] = _equipment_snapshot.call()
	return equipment


func _spirit_key(spirit: RocoEdgeSpirit) -> String:
	return "%d:%d" % [spirit.id(), spirit.caught_time()] if spirit != null else ""
