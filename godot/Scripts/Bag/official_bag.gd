extends RocoEdgeOfficialBagPort
class_name RocoEdgeOfficialBag

const Tab = RocoEdgeOfficialBagRules.Tab


var _view: RocoEdgeOfficialBagSceneBindings
var _inventory_state := RocoEdgeOfficialBagInventoryState.new()
var _inventory_presenter: RocoEdgeOfficialBagInventoryPresenter
var _page_presenter: RocoEdgeOfficialBagPagePresenter
var _quantity_presenter: RocoEdgeOfficialBagQuantityPresenter
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _catalog: RocoEdgeOfficialCatalog
var _deferred: RocoEdgeDeferredUiImages = null
var _render_queued := false
var _selected := 0
var _tab: RocoEdgeOfficialBagRules.Tab = Tab.INFO
var _equipment_presenter: RocoEdgeOfficialBagEquipmentPresenter
var _chosen_item: RocoEdgePetItem
var _chosen_spirit_key := ""
var _pending_roster_focus_key := ""
var _item_rules_ticket: RocoEdgeRequestTicket
var _recovery := RocoEdgeBagRecovery.new()
var _fix_temper_restricted_requested := false
var _fix_temper_restricted_failed := false
var _role_retry_available := false
var _role_status_retryable := false
var _last_account_identity := ""
var _status_message := ""
var _drag_from_index := -1
var _drag_from_key := ""
var _drag_start_pos := Vector2.ZERO
var _is_dragging := false
var _just_finished_drag := false
## Quick-equip parameters, remembered per pet; the effect applies to every slot.
class QuickEquipSelection:
	var attack: int
	var resistance: int
	var effect: int

	func _init(attack_bonus: int, resistance_bonus: int, special_effect: int) -> void:
		attack = attack_bonus
		resistance = resistance_bonus
		effect = special_effect


var _quick_equip_open := false
var _quick_equip_selection := QuickEquipSelection.new(
	RocoEdgeQuickEquipBonus.PHYSICAL_ATTACK,
	RocoEdgeQuickEquipBonus.PHYSICAL_RESISTANCE,
	RocoEdgeQuickEquipEffect.ANY,
)
var _quick_equip_selections: Dictionary[String, QuickEquipSelection] = {}
var _quick_equip_plan: RocoEdgeQuickEquipPlan
var _quick_equip_pending := false
## Which parameter list is open: "", "attack", "defense" or "effect".
var _quick_equip_menu := ""
## The lists' authored ink plus the warm ink that marks the current choice.
const QUICK_EQUIP_INK_REST := Color(0.88, 0.94, 1.0, 1.0)
const QUICK_EQUIP_INK_ACTIVE := Color(1.0, 0.88, 0.4, 1.0)


func quick_actions_priority_controls() -> Array[Control]:
	var controls: Array[Control] = []
	for candidate: Control in [
		_view.dialogs.inventory_dialog,
		_view.dialogs.equipment_sale_confirmation,
		_view.panels.paradise,
		_view.panels.intimacy_allocation,
		_view.panels.talent_assistant,
		_view.panels.talent_refresh,
		_view.dialogs.recovery_confirmation,
		_view.panels.guardian,
		_view.panels.fix_temper,
	]:
		if candidate != null:
			controls.append(candidate)
	# Collect the scene-owned confirmations once at composition time, including nested training panels.
	for control in _view.canvas.find_children("*", "Control", true, false):
		if control is RocoEdgeOfficialCommonAlert:
			controls.append(control)
	return controls


func _bag_snapshot() -> Array[RocoEdgeSpirit]:
	if _host == null:
		return []
	return _host.pet_bag_snapshot()


func _items_snapshot() -> Array[RocoEdgePetItem]:
	if _host == null:
		return []
	return _host.pet_items_snapshot()


func _equipment_snapshot() -> Array[RocoEdgePetEquipment]:
	if _host == null:
		return []
	return _host.pet_equipment_snapshot()




func _info_snapshot() -> RocoEdgeSpirit:
	var values: Array[RocoEdgeSpirit] = []
	if _host != null:
		values = _host.pet_info_snapshot()
	return values[0] if values is Array and not values.is_empty() else null


func _operation_busy(operation: int) -> bool:
	return _host != null and bool(_host.pending_operation(operation))


func _has_busy_operation() -> bool:
	if _quick_equip_pending:
		return true
	for operation: int in [RocoEdgeRequestOperation.BAG, RocoEdgeRequestOperation.INFO, RocoEdgeRequestOperation.ITEMS, RocoEdgeRequestOperation.EQUIPMENT, RocoEdgeRequestOperation.ITEM_USAGE, RocoEdgeRequestOperation.SKILL_STONE_PREVIEW, RocoEdgeRequestOperation.SKILL_STONE_APPLY, RocoEdgeRequestOperation.ITEM_USE, RocoEdgeRequestOperation.TALENT_REFRESH, RocoEdgeRequestOperation.RECOVER_ALL, RocoEdgeRequestOperation.FOLLOW, RocoEdgeRequestOperation.SWAP, RocoEdgeRequestOperation.MOVE_TO_STORAGE, RocoEdgeRequestOperation.SKIN, RocoEdgeRequestOperation.EQUIP_SKIN, RocoEdgeRequestOperation.SKILL_SWITCH, RocoEdgeRequestOperation.EQUIPMENT_EQUIP, RocoEdgeRequestOperation.EQUIPMENT_UNEQUIP, RocoEdgeRequestOperation.EQUIPMENT_UNEQUIP_ALL, RocoEdgeRequestOperation.EQUIPMENT_QUICK_EQUIP, RocoEdgeRequestOperation.EQUIPMENT_SELL, RocoEdgeRequestOperation.EQUIPMENT_STORAGE, RocoEdgeRequestOperation.EQUIPMENT_TO_STORAGE, RocoEdgeRequestOperation.EQUIPMENT_TO_BAG, RocoEdgeRequestOperation.EQUIPMENT_STORAGE_SELL, RocoEdgeRequestOperation.BLOOD_GIFT_AWAKEN, RocoEdgeRequestOperation.BLOOD_GIFT_EQUIP, RocoEdgeRequestOperation.EFFORT_ALLOCATE, RocoEdgeRequestOperation.EFFORT_RESET]:
		if _operation_busy(operation):
			return true
	return false


func _equipment_busy() -> bool:
	if _quick_equip_pending:
		return true
	for operation: int in [RocoEdgeRequestOperation.EQUIPMENT, RocoEdgeRequestOperation.EQUIPMENT_EQUIP, RocoEdgeRequestOperation.EQUIPMENT_UNEQUIP, RocoEdgeRequestOperation.EQUIPMENT_UNEQUIP_ALL, RocoEdgeRequestOperation.EQUIPMENT_QUICK_EQUIP, RocoEdgeRequestOperation.EQUIPMENT_SELL, RocoEdgeRequestOperation.EQUIPMENT_TO_STORAGE, RocoEdgeRequestOperation.EQUIPMENT_TO_BAG, RocoEdgeRequestOperation.EQUIPMENT_STORAGE_SELL, RocoEdgeRequestOperation.EQUIPMENT_STORAGE]:
		if _operation_busy(operation):
			return true
	return false


## Mutations whose reply may still need this window, for example a full-bag
## answer that opens a replacement choice. Only these own the back press.
func _has_pending_mutation() -> bool:
	if _quick_equip_pending: return true
	if _recovery.busy(): return true
	if _view.panels.paradise != null and _view.panels.paradise.has_active_run(): return true
	if _view.panels.talent_assistant != null and _view.panels.talent_assistant.has_active_batch(): return true
	for operation: int in [RocoEdgeRequestOperation.SKILL_STONE_APPLY, RocoEdgeRequestOperation.ITEM_USE, RocoEdgeRequestOperation.TALENT_REFRESH, RocoEdgeRequestOperation.RECOVER_ALL, RocoEdgeRequestOperation.FOLLOW, RocoEdgeRequestOperation.SWAP, RocoEdgeRequestOperation.MOVE_TO_STORAGE, RocoEdgeRequestOperation.SKIN, RocoEdgeRequestOperation.EQUIP_SKIN, RocoEdgeRequestOperation.SKILL_SWITCH, RocoEdgeRequestOperation.EQUIPMENT_EQUIP, RocoEdgeRequestOperation.EQUIPMENT_UNEQUIP, RocoEdgeRequestOperation.EQUIPMENT_UNEQUIP_ALL, RocoEdgeRequestOperation.EQUIPMENT_QUICK_EQUIP, RocoEdgeRequestOperation.EQUIPMENT_SELL, RocoEdgeRequestOperation.EQUIPMENT_TO_STORAGE, RocoEdgeRequestOperation.EQUIPMENT_TO_BAG, RocoEdgeRequestOperation.EQUIPMENT_STORAGE_SELL, RocoEdgeRequestOperation.BLOOD_GIFT_AWAKEN, RocoEdgeRequestOperation.BLOOD_GIFT_EQUIP, RocoEdgeRequestOperation.EFFORT_ALLOCATE, RocoEdgeRequestOperation.EFFORT_RESET, RocoEdgeRequestOperation.FIX_TEMPER_AMEND]:
		if _operation_busy(operation):
			return true
	return false


## A pending read refresh disables roster actions, but it does not own the
## window: leaving it is safe and must not look like a dead back press.
func _has_blocking_busy() -> bool:
	return _has_pending_mutation() \
		or _operation_busy(RocoEdgeRequestOperation.BAG) \
		or _operation_busy(RocoEdgeRequestOperation.INFO)


func _effort_entry_busy() -> bool:
	# The context read belongs to effort training, not talent/Paradise browsing.
	return _has_blocking_busy() or _operation_busy(RocoEdgeRequestOperation.EFFORT_CONTEXT)


func _ready() -> void:
	_build()
	_render_rebirth(null)
	_view.panels.auto_recovery_tip.set_item(_view.panels.auto_recovery, "", "勾选后可在PVE战斗后自动恢复，PVP仍需要手动恢复")
	_view.panels.attributes.training_requested.connect(_open_training)
	_view.panels.attributes.intimacy_requested.connect(_open_intimacy_allocation)
	_view.panels.attributes.fix_temper_requested.connect(_open_fix_temper)
	if _view.details.status != null:
		_view.details.status.gui_input.connect(_on_status_gui_input)
		_view.details.status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(_fit_canvas)
	_fit_canvas()
	visible = false


func bind(
	runtime_host: Variant,
	catalog: RocoEdgeOfficialCatalog,
	deferred: RocoEdgeDeferredUiImages = null
) -> void:
	if _host == runtime_host and _catalog == catalog and _deferred == deferred:
		return
	_unbind_host()
	_host = runtime_host
	_catalog = catalog
	_deferred = deferred
	if _equipment_presenter != null:
		_equipment_presenter.set_host(_host)
	if _host == null:
		return
	_binding.connect_to(_host, &"pet_state_changed", _schedule_render, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"account_state_changed", _on_account_state_changed, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"pet_roster_ready", _on_pet_roster_ready)
	_binding.connect_to(_host, &"pet_info_ready", _on_pet_info_ready)
	_binding.connect_to(_host, &"pet_items_ready", _on_pet_items_ready)
	_binding.connect_to(_host, &"pet_item_used", _on_pet_item_used)
	_binding.connect_to(_host, &"pet_item_use_rules_ready", _on_item_use_rules)
	_binding.connect_to(_host, &"pet_talent_refresh_ready", _on_pet_talent_refresh_ready)
	_binding.connect_to(_host, &"pet_talent_refresh_batch_ready", _on_pet_talent_refresh_batch_ready)
	_binding.connect_to(_host, &"pet_talent_refresh_batch_status_ready", _on_pet_talent_refresh_batch_status_ready)
	_binding.connect_to(_host, &"pet_training_ready", _on_pet_training_ready, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"pet_paradise_catalog_ready", _on_pet_paradise_catalog_ready)
	_binding.connect_to(_host, &"pet_paradise_material_bag_ready", _on_pet_paradise_material_bag_ready)
	_binding.connect_to(_host, &"pet_paradise_preparation_ready", _on_pet_paradise_preparation_ready)
	_binding.connect_to(_host, &"pet_paradise_run_ready", _on_pet_paradise_run_ready)
	_binding.connect_to(_host, &"pet_paradise_status_ready", _on_pet_paradise_status_ready)
	_binding.connect_to(_host, &"pet_paradise_cancel_ready", _on_pet_paradise_cancel_ready)
	_binding.connect_to(_host, &"pet_equipment_ready", _on_pet_equipment_ready)
	_binding.connect_to(_host, &"pet_equipment_quick_equipped", _on_pet_equipment_quick_equipped)
	_binding.connect_to(_host, &"pet_skin_ready", _on_pet_skin_ready)
	_binding.connect_to(_host, &"pet_command_completed", _on_pet_command_completed)
	_binding.connect_to(_host, &"pet_command_failed", _on_pet_command_failed)
	_binding.connect_to(_host, &"pet_recovery_quote_ready", _on_recovery_quote_ready)
	_binding.connect_to(_host, &"pet_auto_recover_ready", _on_auto_recover_ready)
	_binding.connect_to(_host, &"pet_safe_code_status_ready", _equipment_presenter.on_safe_code_status)
	_binding.connect_to(_host, &"fix_temper_restricted_ready", _on_fix_temper_restricted_ready)
	_fix_temper_restricted_requested = false
	_fix_temper_restricted_failed = false
	_role_retry_available = false
	_role_status_retryable = false
	_last_account_identity = _account_identity()
	_status_message = ""
	for slot: RocoEdgeOfficialBagSceneBindings.Slot in _view.roster.slots:
		slot.icon.bind(runtime_host)
	if _view.roster.drag_preview != null:
		_view.roster.drag_preview.icon.bind(runtime_host)
	for cell: RocoEdgeOfficialBagSceneBindings.Cell in _view.inventory.item_cells + _view.inventory.equipment_cells:
		cell.icon.bind(runtime_host)
		cell.owner_icon.bind(runtime_host)
	for cell: RocoEdgeOfficialBagSceneBindings.WornCell in _view.inventory.worn_cells:
		cell.icon.bind(runtime_host)
	_view.dialogs.dialog_icon.bind(runtime_host)
	_view.dialogs.single_item_icon.bind(runtime_host)
	if _view.panels.equipment_storage != null: _view.panels.equipment_storage.bind(runtime_host)
	_view.panels.skill_chooser.bind(runtime_host, _catalog, _deferred)
	if _view.panels.skill_stone != null: _view.panels.skill_stone.bind(runtime_host, _catalog, _deferred)
	_view.panels.skin_panel.bind(runtime_host, _catalog)
	_view.panels.bloodline.bind(runtime_host)
	if _view.panels.training != null: _view.panels.training.bind(runtime_host)
	if _view.panels.talent_assistant != null: _view.panels.talent_assistant.bind(runtime_host)
	if _view.panels.paradise != null: _view.panels.paradise.bind(runtime_host)
	_view.panels.preview.bind(runtime_host, _catalog)
	if _view.panels.guardian != null: _view.panels.guardian.bind(runtime_host)
	if _view.panels.fix_temper != null: _view.panels.fix_temper.bind(runtime_host, _catalog)
	for node: Control in [_view.panels.attributes, _view.panels.compact_stats, _view.panels.bloodline, _view.panels.equipment_storage, _view.panels.skill_cards]:
		if node != null and node.has_method("set_catalog"):
			node.set_catalog(_catalog)
	_render()


func _unbind_host() -> void:
	_recovery.clear_auto()
	_last_account_identity = ""
	_role_retry_available = false
	_role_status_retryable = false
	if is_node_ready():
		# Drop the batch's host before the transient close: a batch still waiting on a
		# result must not ask the host being torn down for a final inventory refresh.
		if _view.panels.talent_assistant != null: _view.panels.talent_assistant.bind(null)
		if _view.panels.paradise != null: _view.panels.paradise.bind(null)
		_close_transient_ui()
		_render_rebirth(null)
	if _view.panels.training != null: _view.panels.training.bind(null)
	if _view.panels.skill_stone != null: _view.panels.skill_stone.bind(null, _catalog)
	if _view.panels.skill_chooser != null: _view.panels.skill_chooser.bind(null, _catalog)
	if _view.panels.skin_panel != null: _view.panels.skin_panel.bind(null, _catalog)
	if _view.panels.guardian != null: _view.panels.guardian.bind(null)
	if _view.panels.fix_temper != null: _view.panels.fix_temper.bind(null, _catalog)
	if _equipment_presenter != null:
		_equipment_presenter.set_host(null)
	if _host == null:
		return
	_binding.disconnect_all()
	for node: Control in [_view.panels.attributes, _view.panels.compact_stats, _view.panels.bloodline, _view.panels.equipment_storage]:
		if node != null and node.has_method("bind"):
			node.bind(null)
	for slot: RocoEdgeOfficialBagSceneBindings.Slot in _view.roster.slots:
		slot.icon.bind(null)
	if _view.roster.drag_preview != null:
		_view.roster.drag_preview.icon.bind(null)
	for cell: RocoEdgeOfficialBagSceneBindings.Cell in _view.inventory.item_cells + _view.inventory.equipment_cells:
		cell.icon.bind(null)
		cell.owner_icon.bind(null)
	for cell: RocoEdgeOfficialBagSceneBindings.WornCell in _view.inventory.worn_cells:
		cell.icon.bind(null)
	_view.dialogs.dialog_icon.bind(null)
	_view.dialogs.single_item_icon.bind(null)
	_view.panels.preview.bind(null, _catalog)
	_host = null


func _exit_tree() -> void:
	unbind()

func unbind() -> void:
	_unbind_host()


func _on_account_state_changed() -> void:
	var offline: bool = _host == null or (_host.has_method("account_session_online") and not bool(_host.account_session_online()))
	var identity := _account_identity()
	if identity != _last_account_identity:
		_last_account_identity = identity
		_fix_temper_restricted_requested = false
		_fix_temper_restricted_failed = false
		_status_message = ""
		if is_node_ready() and _view.panels.fix_temper != null:
			_view.panels.fix_temper.close()
			_view.panels.fix_temper.on_session_disconnected()
	if offline:
		_quick_equip_pending = false
		_recovery.cancel()
		_recovery.clear_auto()
		_item_rules_ticket = null
		if is_node_ready():
			if _equipment_presenter != null: _equipment_presenter.on_session_disconnected()
			if _view.panels.talent_assistant != null: _view.panels.talent_assistant.on_session_disconnected()
			if _view.panels.paradise != null: _view.panels.paradise.on_session_disconnected()
			if _view.panels.skill_stone != null: _view.panels.skill_stone.on_session_disconnected()
			if _view.panels.skill_chooser != null: _view.panels.skill_chooser.on_session_disconnected()
			if _view.panels.bloodline != null: _view.panels.bloodline.on_session_disconnected()
			if _view.panels.guardian != null: _view.panels.guardian.on_session_disconnected()
			if _view.panels.fix_temper != null: _view.panels.fix_temper.on_session_disconnected()
	_schedule_render()


func _account_identity() -> String:
	if _host == null:
		return ""
	if not _host.has_method("account_uin") or not _host.has_method("account_session_room") or not _host.has_method("account_session_online"):
		return ""
	return "%d:%d:%d" % [int(_host.account_uin()), int(_host.account_session_room()), int(_host.account_session_online())]


func _role_qualification() -> RocoEdgeRoleQualification:
	if _host == null:
		return null
	var qualification: RocoEdgeRoleQualification = _host.account_role_qualification()
	return qualification


func _role_qualification_status_text() -> String:
	_role_status_retryable = false
	var qualification := _role_qualification()
	if qualification == null:
		return ""
	match int(qualification.state()):
		RocoEdgeRoleQualification.UNREAD, RocoEdgeRoleQualification.LOADING:
			return "正在读取角色资格…"
		RocoEdgeRoleQualification.AVAILABLE:
			var available: RocoEdgeRoleQualificationAvailable = qualification.available()
			if available == null:
				push_warning("Role qualification is available without its payload")
				_role_status_retryable = true
				return "角色资格状态异常，请重试。"
			return ""
		RocoEdgeRoleQualification.UNAVAILABLE:
			var unavailable: RocoEdgeRoleQualificationUnavailable = qualification.unavailable()
			_role_status_retryable = true
			if unavailable == null:
				push_warning("Role qualification is unavailable without its failure")
				return "角色资格读取失败，请重试。"
			var detail := str(unavailable.message())
			if detail.is_empty():
				detail = str(unavailable.code())
			if detail.is_empty():
				return "角色资格读取失败，请重试。"
			return "角色资格读取失败：%s（点击重试）" % detail
	push_warning("Unknown role qualification state: %d" % int(qualification.state()))
	_role_status_retryable = true
	return "角色资格状态异常，请重试。"


func _role_qualification_is_vip() -> bool:
	var qualification := _role_qualification()
	if qualification == null or int(qualification.state()) != RocoEdgeRoleQualification.AVAILABLE:
		return false
	var available: RocoEdgeRoleQualificationAvailable = qualification.available()
	if available == null:
		return false
	return bool(available.is_vip())


func _apply_role_retry(enabled: bool) -> void:
	_role_retry_available = enabled
	if _view == null or _view.details == null or _view.details.status == null:
		return
	_view.details.status.mouse_filter = Control.MOUSE_FILTER_STOP if enabled else Control.MOUSE_FILTER_IGNORE
	_view.details.status.tooltip_text = "点击重试读取角色资格" if enabled else ""


func _on_status_gui_input(event: InputEvent) -> void:
	if not _role_retry_available or not (event is InputEventMouseButton):
		return
	var mouse_event := event as InputEventMouseButton
	if mouse_event.button_index != MOUSE_BUTTON_LEFT or not mouse_event.pressed:
		return
	_retry_role_qualification()


func _retry_role_qualification() -> void:
	if not _role_retry_available:
		return
	if not _request_role_detail():
		_view.details.status.text = "角色资格读取未能启动，请检查连接后重试。"
		return
	_apply_role_retry(false)
	_schedule_render()


func _request_role_detail() -> bool:
	if _host == null:
		return false
	return bool(_host.query_role_detail())


func open() -> void:
	_close_transient_ui()
	visible = true
	_admit(RocoEdgeRequestOperation.BAG, _host.pet_refresh_bag if _host != null else Callable())
	_admit(RocoEdgeRequestOperation.ITEMS, _host.pet_refresh_items if _host != null else Callable())
	_admit(RocoEdgeRequestOperation.EQUIPMENT, _host.pet_refresh_equipment if _host != null else Callable())
	_request(RocoEdgeRequestOperation.REBIRTH_STATUS, _host.pet_query_rebirth_status if _host != null else Callable())
	if _host != null: _recovery.set_auto(_host.pet_query_auto_recover())
	_render()


func close() -> void:
	_recovery.clear_auto()
	_close_transient_ui()
	_close_quick_equip()
	visible = false
	_render_queued = false
	close_requested.emit()


## Android back peels this window one layer at a time. A mutation in flight owns the
## roster, so that press is consumed without closing anything underneath it; a
## read-only refresh does not, because its reply has no follow-up on this window.
func back() -> bool:
	if not is_visible_in_tree():
		return false
	for control: Control in quick_actions_priority_controls():
		var alert := control as RocoEdgeOfficialCommonAlert
		if alert != null and alert.back():
			return true
	if _has_pending_mutation():
		return true
	if _quick_equip_menu_open():
		# An open parameter list is one layer above its row.
		_close_quick_equip_menus()
		return true
	if _quick_equip_open:
		# The parameter row is the equipment page's own layer; one back press retires
		# it before the bag itself closes.
		_close_quick_equip()
		return true
	if _view.panels.guardian != null and _view.panels.guardian.is_visible_in_tree() and _view.panels.guardian.back():
		return true
	if _view.panels.fix_temper != null and _view.panels.fix_temper.is_visible_in_tree() and _view.panels.fix_temper.back():
		return true
	if _has_transient_ui():
		_close_transient_ui()
		return true
	close()
	return true


func _has_transient_ui() -> bool:
	if _is_dragging:
		return true
	for control: Control in quick_actions_priority_controls():
		if control != null and control.is_visible_in_tree():
			return true
	for control: Control in [
		_view.panels.training,
		_view.panels.skill_stone,
		_view.panels.skill_chooser,
		_view.panels.equipment_storage,
		_view.dialogs.single_item_dialog,
		_view.dialogs.equipment_overlay,
		_view.dialogs.quality_menu,
	]:
		if control != null and control.is_visible_in_tree():
			return true
	return _view.panels.bloodline != null and _view.panels.bloodline.has_transient_ui()


func suspend() -> void:
	_close_transient_ui()
	_close_quick_equip()
	if _view.panels.preview != null:
		_view.panels.preview.clear_pose()
	visible = false
	_render_queued = false


func resume() -> void:
	_close_transient_ui()
	visible = true
	_admit(RocoEdgeRequestOperation.BAG, _host.pet_refresh_bag if _host != null else Callable())
	_request(RocoEdgeRequestOperation.REBIRTH_STATUS, _host.pet_query_rebirth_status if _host != null else Callable())
	_render()


func _close_transient_ui() -> void:
	_cancel_roster_drag()
	_recovery.cancel()
	if _view.dialogs.recovery_confirmation != null: _view.dialogs.recovery_confirmation.close()
	if _view.panels.talent_assistant != null: _view.panels.talent_assistant.close()
	if _view.panels.paradise != null: _view.panels.paradise.close()
	if _view.panels.intimacy_allocation != null: _view.panels.intimacy_allocation.close()
	if _view.panels.training != null: _view.panels.training.close()
	if _view.panels.skill_stone != null: _view.panels.skill_stone.close()
	if _view.details.item_hover != null: _view.details.item_hover.hide_tip()
	if _view.panels.auto_recovery_tip != null: _view.panels.auto_recovery_tip.hide_tip()
	if _view.panels.skin_panel != null: _view.panels.skin_panel.reset_selection()
	if _view.panels.skill_chooser != null: _view.panels.skill_chooser.close()
	_close_inventory_transient()
	if _view.panels.bloodline != null:
		_view.panels.bloodline.close_transient_ui()
	if _view.panels.talent_refresh != null:
		_view.panels.talent_refresh.visible = false
	if _view.dialogs.quality_menu != null:
		_view.dialogs.quality_menu.hide()
	if _view.panels.equipment_storage != null:
		_view.panels.equipment_storage.close()
	if _view.panels.guardian != null:
		_view.panels.guardian.close()
	if _view.panels.fix_temper != null:
		_view.panels.fix_temper.close()


func _build() -> void:
	_view = RocoEdgeOfficialBagSceneBindings.bind($OfficialBagCanvas, $RebirthLayout)
	_view.details.prepare_authored()
	_view.roster.prepare_authored(_view.artwork, _view.details_layer)
	# This scene-authored VIP control is outside the archived sprite list.
	_view.roster.prepare_sprite(_view.panels.auto_recovery)
	_view.inventory.prepare_authored(_view.dialogs.inventory_dialog)
	_inventory_presenter = RocoEdgeOfficialBagInventoryPresenter.new(
		_view.inventory,
		_view.details,
		_inventory_state,
		func() -> RocoEdgeOfficialCatalog: return _catalog,
		_items_snapshot,
		_equipment_snapshot,
		_bag_snapshot,
		_equipment_busy,
		_equipment_hover_description
	)
	_page_presenter = RocoEdgeOfficialBagPagePresenter.new(
		_view,
		func() -> RocoEdgeOfficialCatalog: return _catalog,
		_equipment_snapshot,
		_equipment_hover_description
	)
	_quantity_presenter = RocoEdgeOfficialBagQuantityPresenter.new(
		_view,
		func() -> RocoEdgeOfficialCatalog: return _catalog,
		_operation_busy,
		_equipment_busy
	)
	_equipment_presenter = RocoEdgeOfficialBagEquipmentPresenter.new(
		_view,
		_quantity_presenter,
		_bag_snapshot,
		_equipment_snapshot,
		func() -> int: return _selected,
		func() -> RocoEdgeOfficialCatalog: return _catalog,
		_has_busy_operation,
		func(operation: int, action: Callable) -> bool: return _request(operation, action),
		_close_inventory_transient,
		_equipment_quality,
		func() -> bool: return visible
	)
	_equipment_presenter.bind()
	_view.dialogs.recovery_confirmation.confirmed.connect(_confirm_recovery)
	_view.dialogs.recovery_confirmation.cancelled.connect(func() -> void: _recovery.clear_quote())
	for binding: String in _view.roster.action_buttons:
		_view.roster.action_buttons[binding].pressed.connect(_on_action.bind(binding))
	for slot: RocoEdgeOfficialBagSceneBindings.Slot in _view.roster.slots:
		slot.button.pressed.connect(_on_slot_pressed.bind(slot.index))
		slot.button.gui_input.connect(_on_slot_gui_input.bind(slot.index))
	# The authored control is a TextureButton, whose common base is BaseButton.
	var configure_button := _view.panels.skill_cards.get_node("ChangeSkills") as BaseButton
	configure_button.tooltip_text = "配置携带技能"
	configure_button.pressed.connect(func() -> void:
		if _selected < _bag_snapshot().size() and not _has_blocking_busy():
			_close_transient_ui()
			_view.panels.skill_chooser.open(_bag_snapshot()[_selected])
	)
	_view.panels.bloodline.chooser_opening.connect(_close_transient_ui)
	# The inventory, its dialogs and its hit layers are authored bodies now; the script
	# only finds them, keys them by their archive path and wires what they emit.
	_bind_inventory_entries()
	_bind_inventory_cells()
	_bind_equipment_cell_hits()
	_bind_equipment_menu_hits()
	_bind_quick_equip()
	_view.panels.skin_panel.preview_requested.connect(func(asset_id: int) -> void:
		if _tab == Tab.APPEARANCE and asset_id > 0: _view.panels.preview.show_pet(asset_id)
	)
	_view.panels.preview.configure_placement(RocoEdgeOfficialPetPreview.Placement.BAG)
	_view.panels.preview.load_failed.connect(func(message: String) -> void: _view.details.status.text = message)
	_view.panels.talent_refresh.closed.connect(_on_talent_refresh_panel_closed)
	_view.dialogs.quantity_input.text_changed.connect(func(_text: String) -> void: _quantity_presenter.sync())
	_view.dialogs.quantity_slider.value_changed.connect(_quantity_presenter.on_slider_changed)
	_view.dialogs.single_item_dialog.get_node("Use").pressed.connect(_confirm_item)
	_view.dialogs.single_item_dialog.get_node("Cancel").pressed.connect(_close_inventory_transient)
	_view.dialogs.forget_item_confirmation.confirmed.connect(_confirm_item.bind(true))
	_render_tab()


func _bind_inventory_entries() -> void:
	for path: String in _view.inventory.nodes:
		var button := _view.inventory.nodes[path] as RocoEdgeOfficialTextureButton
		if button == null:
			continue
		# The menu's artwork is animation only — its three hit rows carry the presses — and a
		# grid cell is wired with its siblings in _bind_inventory_cells.
		if not path.begins_with("equipmentMenu/") and not RocoEdgeOfficialBagSceneBindings.Inventory.is_cell_path(path):
			button.pressed.connect(_inventory_pressed.bind(path))
	var filter_options := RocoEdgeOfficialBagRules.equipment_filter_options()
	for row in range(filter_options.size()):
		var option := _view.dialogs.quality_menu.get_node("EquipmentQualityOption%d" % row) as RocoEdgeOfficialTextureButton
		option.pressed.connect(_equipment_filter_pressed.bind(filter_options[row]))


func _bind_inventory_cells() -> void:
	for cell: RocoEdgeOfficialBagSceneBindings.Cell in _view.inventory.item_cells + _view.inventory.equipment_cells:
		var button: RocoEdgeOfficialTextureButton = cell.button
		button.pressed.connect(_inventory_pressed.bind(str(cell.path)))


func _bind_equipment_cell_hits() -> void:
	# One hit target per equipment cell, over the cell's own bounds. The press feedback is
	# the scale tween the button already runs on its content, so the hits stay bare.
	for cell: RocoEdgeOfficialBagSceneBindings.Cell in _view.inventory.equipment_cells:
		if cell.hit == null:
			continue
		cell.hit.button_down.connect(cell.button._on_button_down)
		cell.hit.button_up.connect(cell.button._on_button_up)
		cell.hit.mouse_entered.connect(cell.button._on_mouse_entered)
		cell.hit.mouse_exited.connect(cell.button._on_mouse_exited)
		cell.hit.pressed.connect(_inventory_pressed.bind(str(cell.path)))


func _bind_equipment_menu_hits() -> void:
	for action: RocoEdgeOfficialBagSceneBindings.EquipmentMenuAction in _view.inventory.equipment_menu.all():
		var hit := action.hit
		if hit == null:
			continue
		var feedback := hit.get_node_or_null("ClickFeedback") as ColorRect
		var playback: RocoEdgeAnimatedValue = hit.get_node("Feedback")
		if feedback != null:
			playback.value_changed.connect(func(value: float) -> void: feedback.modulate.a = value)
			playback.finished.connect(feedback.hide)
			hit.button_down.connect(func() -> void: playback.reset(1.0); feedback.show())
			hit.button_up.connect(func() -> void: playback.animate(1.0, 0.0, 0.12))
			hit.mouse_exited.connect(func() -> void: playback.reset(0.0); feedback.hide())
		hit.pressed.connect(_inventory_pressed.bind(action.path))


# --------------------------------------------------------------------------- #
# Quick equipping
# --------------------------------------------------------------------------- #

## 快速装备的动作键、参数行与下拉列表都是作者件，没有归档路径，只能按名字连信号。
func _bind_quick_equip() -> void:
	var quick := _view.inventory.quick_equip
	quick.toggle.pressed.connect(_toggle_quick_equip)
	quick.attack.pressed.connect(_toggle_quick_equip_menu.bind("attack"))
	quick.defense.pressed.connect(_toggle_quick_equip_menu.bind("defense"))
	quick.effect.pressed.connect(_toggle_quick_equip_menu.bind("effect"))
	quick.apply.pressed.connect(_apply_quick_equip)
	for row in range(quick.attack_options.size()):
		quick.attack_options[row].pressed.connect(
			_choose_quick_equip_attack.bind(RocoEdgeQuickEquipBonus.attack_choices()[row]))
		_bind_quick_equip_row_hover(quick.attack_options[row])
	for row in range(quick.defense_options.size()):
		quick.defense_options[row].pressed.connect(
			_choose_quick_equip_resistance.bind(RocoEdgeQuickEquipBonus.resistance_choices()[row]))
		_bind_quick_equip_row_hover(quick.defense_options[row])
	for row in range(quick.effect_options.size()):
		quick.effect_options[row].pressed.connect(
			_choose_quick_equip_effect.bind(RocoEdgeQuickEquipEffect.choices()[row]))
		_bind_quick_equip_row_hover(quick.effect_options[row])


## List rows are text on the archive's panel; their only moving part is the light
## band under the pointer.
func _bind_quick_equip_row_hover(row: TextureButton) -> void:
	row.mouse_entered.connect(_set_quick_equip_row_hover.bind(row, true))
	row.mouse_exited.connect(_set_quick_equip_row_hover.bind(row, false))


func _set_quick_equip_row_hover(row: TextureButton, hovered: bool) -> void:
	var hover := row.get_node("ButtonContent/Hover") as ColorRect
	hover.visible = hovered


func _current_spirit() -> RocoEdgeSpirit:
	var bag := _bag_snapshot()
	return bag[_selected] if _selected >= 0 and _selected < bag.size() else null


func _toggle_quick_equip() -> void:
	if _quick_equip_open:
		_close_quick_equip()
		return
	if _current_spirit() == null or _host == null:
		return
	_quick_equip_open = true
	# Quick-equip mode owns the row above the grid; the quality filter waits behind
	# it and its dropdown cannot stay open over the parameter row.
	_view.inventory.equipment_filters.quality.visible = false
	_view.dialogs.quality_menu.visible = false
	_close_quick_equip_menus()
	_refresh_quick_equip()


func _close_quick_equip() -> void:
	var quick := _view.inventory.quick_equip
	_quick_equip_open = false
	_quick_equip_plan = null
	_quick_equip_pending = false
	_close_quick_equip_menus()
	quick.bar.visible = false
	quick.toggle.set_caption_text("快速装备")
	if _tab == Tab.EQUIPMENT:
		_view.inventory.equipment_filters.quality.visible = true


## The plan is a pure host computation over the page's own snapshot, so it can run
## on every render. The selection is remembered per pet for this bag session; the
## first time a pet is planned, the host's recommendation seeds its attack choice.
func _refresh_quick_equip() -> void:
	if not _quick_equip_open or _host == null:
		return
	var spirit := _current_spirit()
	if spirit == null:
		_close_quick_equip()
		return
	var equipment := _equipment_snapshot()
	var bag := _bag_snapshot()
	var key := _spirit_key(spirit)
	var selection: QuickEquipSelection = _quick_equip_selections.get(key)
	if selection == null:
		var probe: RocoEdgeQuickEquipPlan = _host.pet_quick_equip_plan(
			equipment, spirit, bag,
			RocoEdgeQuickEquipBonus.PHYSICAL_ATTACK,
			RocoEdgeQuickEquipBonus.PHYSICAL_RESISTANCE,
			RocoEdgeQuickEquipEffect.ANY)
		selection = QuickEquipSelection.new(
			probe.recommended_attack_bonus(),
			RocoEdgeQuickEquipBonus.PHYSICAL_RESISTANCE,
			RocoEdgeQuickEquipEffect.ANY)
		_quick_equip_selections[key] = selection
	_quick_equip_selection = selection
	var plan: RocoEdgeQuickEquipPlan = _host.pet_quick_equip_plan(
		equipment, spirit, bag, selection.attack, selection.resistance, selection.effect)
	_quick_equip_plan = plan
	_paint_quick_equip(plan)


func _paint_quick_equip(plan: RocoEdgeQuickEquipPlan) -> void:
	var quick := _view.inventory.quick_equip
	quick.toggle.set_caption_text("收起")
	quick.bar.visible = true
	quick.attack.set_caption_text(
		str(RocoEdgeQuickEquipBonus.label(_quick_equip_selection.attack)))
	quick.defense.set_caption_text(
		str(RocoEdgeQuickEquipBonus.label(_quick_equip_selection.resistance)))
	quick.effect.set_caption_text(
		str(RocoEdgeQuickEquipEffect.label(_quick_equip_selection.effect)))
	_paint_quick_equip_menu_state()
	var found := 0
	for slot: RocoEdgeQuickEquipSlot in plan.slots():
		if slot.found:
			found += 1
	quick.apply.disabled = _quick_equip_pending or found == 0


## The open list warms its trigger's caption, and inside the list only the option that
## is currently in force keeps that warm ink; every other row reads in the panel's ink.
func _paint_quick_equip_menu_state() -> void:
	var quick := _view.inventory.quick_equip
	quick.attack_menu.visible = _quick_equip_open and _quick_equip_menu == "attack"
	quick.defense_menu.visible = _quick_equip_open and _quick_equip_menu == "defense"
	quick.effect_menu.visible = _quick_equip_open and _quick_equip_menu == "effect"
	_set_quick_equip_trigger_ink(quick.attack, _quick_equip_menu == "attack")
	_set_quick_equip_trigger_ink(quick.defense, _quick_equip_menu == "defense")
	_set_quick_equip_trigger_ink(quick.effect, _quick_equip_menu == "effect")
	_paint_quick_equip_options(quick.attack_options,
		RocoEdgeQuickEquipBonus.attack_choices(), _quick_equip_selection.attack)
	_paint_quick_equip_options(quick.defense_options,
		RocoEdgeQuickEquipBonus.resistance_choices(), _quick_equip_selection.resistance)
	_paint_quick_equip_options(quick.effect_options,
		RocoEdgeQuickEquipEffect.choices(), _quick_equip_selection.effect)


func _set_quick_equip_trigger_ink(button: RocoEdgeOfficialTextureButton, open: bool) -> void:
	button.set_caption_ink(QUICK_EQUIP_INK_ACTIVE if open else Color.WHITE)


## List rows are plain labels, so the current choice is marked by ink alone.
func _paint_quick_equip_options(
	rows: Array[TextureButton], choices: Array[int], chosen: int) -> void:
	for row in range(rows.size()):
		var caption := rows[row].get_node("ButtonContent/Caption") as Label
		caption.add_theme_color_override(
			"font_color", QUICK_EQUIP_INK_ACTIVE if choices[row] == chosen else QUICK_EQUIP_INK_REST)


func _toggle_quick_equip_menu(which: String) -> void:
	if not _quick_equip_open:
		return
	_quick_equip_menu = "" if _quick_equip_menu == which else which
	_paint_quick_equip_menu_state()


func _close_quick_equip_menus() -> void:
	if _quick_equip_menu.is_empty():
		return
	_quick_equip_menu = ""
	_paint_quick_equip_menu_state()


func _quick_equip_menu_open() -> bool:
	return not _quick_equip_menu.is_empty()


func _choose_quick_equip_attack(attack: int) -> void:
	_quick_equip_selection.attack = attack
	_close_quick_equip_menus()
	_remember_quick_equip_choice()


func _choose_quick_equip_resistance(resistance: int) -> void:
	_quick_equip_selection.resistance = resistance
	_close_quick_equip_menus()
	_remember_quick_equip_choice()


func _choose_quick_equip_effect(effect: int) -> void:
	_quick_equip_selection.effect = effect
	_close_quick_equip_menus()
	_remember_quick_equip_choice()


func _remember_quick_equip_choice() -> void:
	var spirit := _current_spirit()
	if spirit != null:
		_quick_equip_selections[_spirit_key(spirit)] = _quick_equip_selection
	_refresh_quick_equip()


func _apply_quick_equip() -> void:
	if _host == null or _quick_equip_plan == null or _quick_equip_pending:
		return
	var spirit := _current_spirit()
	if spirit == null:
		return
	if not _host.pet_quick_equip_equipment(spirit.id(), spirit.caught_time(), _quick_equip_plan):
		_status_message = "一键装备请求未能提交，请稍后重试。"
		_render()
		return
	_status_message = ""
	_quick_equip_pending = true
	_close_quick_equip_menus()
	_view.inventory.quick_equip.apply.disabled = true


func _on_pet_equipment_quick_equipped(_id: int, outcome: RocoEdgeQuickEquipOutcome) -> void:
	_quick_equip_pending = false
	var text := "已穿戴 %d 件装备" % outcome.equipped_count
	if outcome.already_equipped_count > 0:
		text += "，%d 件已穿着" % outcome.already_equipped_count
	if outcome.failure != null:
		text = outcome.failure.message
		if outcome.equipped_count > 0:
			text = "已穿戴 %d 件，%s" % [outcome.equipped_count, text]
	elif outcome.not_attempted > 0:
		text += "，%d 件未尝试" % outcome.not_attempted
	_status_message = text
	# The wear loop reports what changed; the page re-reads the bag it planned from.
	if _host != null:
		_admit(RocoEdgeRequestOperation.EQUIPMENT, _host.pet_refresh_equipment)
	_render()


func _attach_lazy_modal(mounted: Node) -> void:
	if mounted == null:
		return
	if _deferred != null:
		_deferred.attach_subtree(mounted)
	priority_context_changed.emit()


func _ensure_mounted_panel(stored: Node, slot: RocoEdgeViewSlot, configure: Callable) -> Node:
	if stored != null:
		return stored
	if slot == null:
		return null
	var mounted_node := slot.ensure_mounted()
	if mounted_node == null:
		return null
	var mounted: Node = configure.call(mounted_node)
	if mounted == null:
		return null
	_attach_lazy_modal(mounted)
	return mounted


func _ensure_training() -> RocoEdgeBagTrainingPanel:
	return _ensure_mounted_panel(_view.panels.training, _view.panels.training_slot, func(node: Node) -> Node:
		var mounted := node as RocoEdgeBagTrainingPanel
		if mounted == null:
			return null
		_view.panels.training = mounted
		mounted.activity_changed.connect(_schedule_render)
		if _host != null:
			mounted.bind(_host)
		return mounted
	) as RocoEdgeBagTrainingPanel


func _ensure_talent_assistant() -> RocoEdgeBagTalentRefreshAssistantPanel:
	return _ensure_mounted_panel(_view.panels.talent_assistant, _view.panels.talent_assistant_slot, func(node: Node) -> Node:
		var mounted := node as RocoEdgeBagTalentRefreshAssistantPanel
		if mounted == null:
			return null
		_view.panels.talent_assistant = mounted
		mounted.inventory_refresh_requested.connect(_refresh_after_talent_batch)
		mounted.activity_changed.connect(_schedule_render)
		if _host != null:
			mounted.bind(_host)
		return mounted
	) as RocoEdgeBagTalentRefreshAssistantPanel


func _ensure_paradise() -> RocoEdgeBagParadiseCultivationPanel:
	return _ensure_mounted_panel(_view.panels.paradise, _view.panels.paradise_slot, func(node: Node) -> Node:
		var mounted := node as RocoEdgeBagParadiseCultivationPanel
		if mounted == null:
			return null
		_view.panels.paradise = mounted
		mounted.activity_changed.connect(_schedule_render)
		mounted.bag_refresh_requested.connect(_refresh_after_paradise)
		if _host != null:
			mounted.bind(_host)
		return mounted
	) as RocoEdgeBagParadiseCultivationPanel


func _ensure_intimacy_allocation() -> RocoEdgeBagIntimacyAllocationPanel:
	return _ensure_mounted_panel(_view.panels.intimacy_allocation, _view.panels.intimacy_allocation_slot, func(node: Node) -> Node:
		var mounted := node as RocoEdgeBagIntimacyAllocationPanel
		if mounted == null:
			return null
		_view.panels.intimacy_allocation = mounted
		return mounted
	) as RocoEdgeBagIntimacyAllocationPanel


func _ensure_skill_stone() -> RocoEdgeBagSkillStonePanel:
	return _ensure_mounted_panel(_view.panels.skill_stone, _view.panels.skill_stone_slot, func(node: Node) -> Node:
		var mounted := node as RocoEdgeBagSkillStonePanel
		if mounted == null:
			return null
		_view.panels.skill_stone = mounted
		if _host != null:
			mounted.bind(_host, _catalog, _deferred)
		return mounted
	) as RocoEdgeBagSkillStonePanel


func _ensure_equipment_storage() -> RocoEdgeBagEquipmentStoragePanel:
	return _ensure_mounted_panel(_view.panels.equipment_storage, _view.panels.equipment_storage_slot, func(node: Node) -> Node:
		var mounted := node as RocoEdgeBagEquipmentStoragePanel
		if mounted == null:
			return null
		_view.panels.equipment_storage = mounted
		if _equipment_presenter != null:
			mounted.sale_requested.connect(_equipment_presenter.request_stored_sale)
		if _catalog != null and mounted.has_method("set_catalog"):
			mounted.set_catalog(_catalog)
		if _host != null:
			mounted.bind(_host)
		return mounted
	) as RocoEdgeBagEquipmentStoragePanel


func _ensure_guardian() -> RocoEdgeOfficialGuardianPet:
	return _ensure_mounted_panel(_view.panels.guardian, _view.panels.guardian_slot, func(node: Node) -> Node:
		var mounted := node as RocoEdgeOfficialGuardianPet
		if mounted == null:
			return null
		_view.panels.guardian = mounted
		if _host != null:
			mounted.bind(_host)
		return mounted
	) as RocoEdgeOfficialGuardianPet


func _ensure_fix_temper() -> RocoEdgeOfficialFixTemper:
	return _ensure_mounted_panel(_view.panels.fix_temper, _view.panels.fix_temper_slot, func(node: Node) -> Node:
		var mounted := node as RocoEdgeOfficialFixTemper
		if mounted == null:
			return null
		_view.panels.fix_temper = mounted
		mounted.amended.connect(_on_fix_temper_amended)
		mounted.reload_requested.connect(_on_fix_temper_reload_requested)
		if _host != null:
			mounted.bind(_host, _catalog)
		return mounted
	) as RocoEdgeOfficialFixTemper


func _open_training() -> void:
	var bag := _bag_snapshot()
	if _effort_entry_busy() or _selected < 0 or _selected >= bag.size(): return
	_close_transient_ui()
	var panel := _ensure_training()
	if panel != null:
		panel.open(bag[_selected], _catalog.pet_name(bag[_selected].id()))


func _open_cultivation() -> void:
	var bag := _bag_snapshot()
	if _has_blocking_busy() or _selected < 0 or _selected >= bag.size(): return
	var pet := bag[_selected]
	# The bag's item read can still be in flight when the window opens. Start it
	# here so the assistant's stock does not stay at zero and disable Start until
	# the user reopens the window.
	if _host != null and _items_snapshot().is_empty():
		_admit(RocoEdgeRequestOperation.ITEMS, _host.pet_refresh_items)
	_close_transient_ui()
	var panel := _ensure_talent_assistant()
	if panel != null:
		panel.open(pet, _catalog.pet_name(pet.id()), _items_snapshot())


func _open_intimacy_allocation(pet: RocoEdgeSpirit) -> void:
	if pet == null:
		return
	_close_transient_ui()
	var panel := _ensure_intimacy_allocation()
	if panel != null:
		panel.open(pet)


func _open_paradise() -> void:
	var bag := _bag_snapshot()
	if _has_blocking_busy() or _selected < 0 or _selected >= bag.size(): return
	if _view.panels.paradise != null and _view.panels.paradise.visible: return
	var pet := bag[_selected]
	_close_transient_ui()
	var panel := _ensure_paradise()
	if panel != null:
		panel.open(pet, _catalog.pet_name(pet.id()))


## Keep the roster on the pet the user was looking at when it is refreshed under
## them. Shared by every path that re-reads the bag after a pet mutation.
func _remember_selected_for_roster() -> void:
	var bag := _bag_snapshot()
	_pending_roster_focus_key = (
		_spirit_key(bag[_selected]) if _selected >= 0 and _selected < bag.size() else "")


## One reconcile after a batch, not one per refresh: the assistant already counted the
## item down locally, so the roster and the item strip only have to catch up once.
func _refresh_after_talent_batch() -> void:
	if _host == null:
		return
	_remember_selected_for_roster()
	if not _admit(RocoEdgeRequestOperation.BAG, _host.pet_refresh_bag):
		_pending_roster_focus_key = ""
	_admit(RocoEdgeRequestOperation.ITEMS, _host.pet_refresh_items)
	_schedule_render()


## Paradise spends materials and rewrites the pet's intimacy, so the roster has to
## catch up once the cultivation run reaches its terminal result.
func _refresh_after_paradise() -> void:
	if _host == null:
		return
	_remember_selected_for_roster()
	if not _admit(RocoEdgeRequestOperation.BAG, _host.pet_refresh_bag):
		_pending_roster_focus_key = ""
	_schedule_render()


func _select(index: int) -> void:
	if index < 0 or index >= _bag_snapshot().size():
		return
	_close_transient_ui()
	_selected = index
	_render()


func _on_slot_pressed(index: int) -> void:
	if _is_dragging or _just_finished_drag:
		return
	_select(index)


func _on_slot_gui_input(event: InputEvent, slot_index: int) -> void:
	if not (event is InputEventMouseButton):
		return
	var mouse_event := event as InputEventMouseButton
	if mouse_event.button_index != MOUSE_BUTTON_LEFT or not mouse_event.pressed:
		return
	var bag := _bag_snapshot()
	if slot_index < bag.size() and not _has_blocking_busy():
		_drag_from_index = slot_index
		_drag_from_key = _spirit_key(bag[slot_index])
		_drag_start_pos = mouse_event.global_position
		_is_dragging = false


func _notification(what: int) -> void:
	# A release that lands in another window never reaches this viewport; the drag
	# must not keep following the pointer after the window loses focus.
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_cancel_roster_drag()


func _input(event: InputEvent) -> void:
	if _drag_from_index < 0 and not _is_dragging:
		return
	# A drag may have started before a modal excluded the bag from GUI input.
	if not is_inside_tree() or not is_visible_in_tree() or get_mouse_filter_with_override() == Control.MOUSE_FILTER_IGNORE:
		_cancel_roster_drag()
		return
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if not _is_dragging:
			if (motion.global_position - _drag_start_pos).length() > 8.0:
				if _bag_snapshot().size() > _drag_from_index and not _has_blocking_busy():
					_is_dragging = true
					_start_roster_drag(motion.global_position)
				else:
					_cancel_roster_drag()
		else:
			_update_roster_drag(motion.global_position)
	elif event is InputEventMouseButton:
		var mouse_event := event as InputEventMouseButton
		if mouse_event.button_index == MOUSE_BUTTON_LEFT and not mouse_event.pressed:
			if _is_dragging:
				# Let the source slot's button see its own release: consuming it here
				# would leave the pressed artwork and scale latched. The press that the
				# button may still emit is dropped by `_just_finished_drag`.
				_finish_roster_drag(mouse_event.global_position)
			else:
				_cancel_roster_drag()
	elif event is InputEventKey:
		var key_event := event as InputEventKey
		if key_event.pressed and key_event.keycode == KEY_ESCAPE and _is_dragging:
			_cancel_roster_drag()
			get_viewport().set_input_as_handled()


func _start_roster_drag(global_pos: Vector2) -> void:
	var bag := _bag_snapshot()
	var from_index := _index_of_identity(_drag_from_key, _spirit_keys(bag))
	if from_index < 0 or _view.roster.drag_preview == null:
		_cancel_roster_drag()
		return
	var spirit: RocoEdgeSpirit = bag[from_index]
	var preview: RocoEdgeOfficialBagSceneBindings.DragPreview = _view.roster.drag_preview
	preview.icon.load_key(RocoEdgeResourceKey.spirit_icon(spirit.skin_id() if spirit.skin_id() > 0 else spirit.id()))
	preview.name.text = _catalog.pet_name(spirit.id())
	preview.level.text = "Lv.%d" % spirit.level()
	preview.root.visible = true
	preview.root.position = _canvas_point(global_pos) - Vector2(135.0, 53.0)
	if from_index < _view.roster.slots.size():
		_view.roster.slots[from_index].button.modulate = Color(1.0, 1.0, 1.0, 0.4)


func _update_roster_drag(global_pos: Vector2) -> void:
	if _view.roster.drag_preview != null and _view.roster.drag_preview.root.visible:
		_view.roster.drag_preview.root.position = _canvas_point(global_pos) - Vector2(135.0, 53.0)
	var bag := _bag_snapshot()
	var source_index := _index_of_identity(_drag_from_key, _spirit_keys(bag))
	for slot: RocoEdgeOfficialBagSceneBindings.Slot in _view.roster.slots:
		if slot.index == source_index:
			slot.button.modulate = Color(1.0, 1.0, 1.0, 0.4)
		elif slot.index < bag.size() and slot.button.get_global_rect().has_point(global_pos):
			slot.button.modulate = Color(1.3, 1.3, 1.1, 1.0)
		else:
			slot.button.modulate = Color.WHITE


func _finish_roster_drag(global_pos: Vector2) -> void:
	var from_key := _drag_from_key
	_just_finished_drag = true
	_cancel_roster_drag()
	call_deferred("_clear_just_finished_drag")
	var bag := _bag_snapshot()
	if _has_blocking_busy():
		return
	# The roster may have been re-read while the pointer was down. Resolve the pet
	# the user picked by identity, not by the slot number it occupied at press time.
	var from_index := _index_of_identity(from_key, _spirit_keys(bag))
	if from_index < 0:
		return
	var target_index := -1
	for slot: RocoEdgeOfficialBagSceneBindings.Slot in _view.roster.slots:
		if slot.button.get_global_rect().has_point(global_pos):
			target_index = slot.index
			break
	if target_index < 0 or target_index >= bag.size():
		return
	if target_index == from_index:
		# A press that crossed the drag threshold but came back to its own card is
		# still the click the user made, not a no-op.
		_select(from_index)
		return
	var from_spirit: RocoEdgeSpirit = bag[from_index]
	var to_spirit: RocoEdgeSpirit = bag[target_index]
	_pending_roster_focus_key = _spirit_key(from_spirit)
	if not _admit(RocoEdgeRequestOperation.SWAP, _host.pet_swap.bind(from_spirit.bag_index(), to_spirit.bag_index())):
		_pending_roster_focus_key = ""


func _cancel_roster_drag() -> void:
	_is_dragging = false
	_drag_from_index = -1
	_drag_from_key = ""
	if _view == null:
		return
	if _view.roster.drag_preview != null:
		_view.roster.drag_preview.root.visible = false
	for slot: RocoEdgeOfficialBagSceneBindings.Slot in _view.roster.slots:
		slot.button.modulate = Color.WHITE


func _clear_just_finished_drag() -> void:
	_just_finished_drag = false


func _spirit_keys(bag: Array[RocoEdgeSpirit]) -> Array[String]:
	var keys: Array[String] = []
	for spirit: RocoEdgeSpirit in bag:
		keys.append(_spirit_key(spirit))
	return keys


func _canvas_point(global_pos: Vector2) -> Vector2:
	return _view.canvas.get_global_transform().affine_inverse() * global_pos


func _on_action(action: String) -> void:
	# Authored action metadata is decoded once; no string becomes page state.
	match action:
		"Info": _select_tab(Tab.INFO)
		"Details": _select_tab(Tab.DETAILS)
		"Items": _select_tab(Tab.ITEMS)
		"Equipment": _select_tab(Tab.EQUIPMENT)
		"Appearance": _select_tab(Tab.APPEARANCE)
		"Close": close()
		"Storage": storage_requested.emit()
		"HealAll": _preview_recovery()
		"AutoRecover":
			if _host != null and _view.panels.auto_recovery.visible and not _view.panels.auto_recovery.disabled and not _recovery.auto_pending():
				_recovery.set_auto(_host.pet_toggle_auto_recover())
				_schedule_render()
		"Follow":
			var selected := _current_spirit()
			if selected != null:
				_status_message = ""
				_request(RocoEdgeRequestOperation.FOLLOW, _host.pet_follow.bind(0 if selected.following() else selected.bag_index()))
		"SetFirst":
			if _selected >= 0 and _selected < _bag_snapshot().size():
				_status_message = ""
				_pending_roster_focus_key = _spirit_key(_bag_snapshot()[_selected])
				if not _admit(RocoEdgeRequestOperation.SWAP, _host.pet_swap.bind(_bag_snapshot()[_selected].bag_index(), 1)):
					_pending_roster_focus_key = ""
		"MoveToStorage":
			var selected := _current_spirit()
			if selected != null:
				_status_message = ""
				_request(RocoEdgeRequestOperation.MOVE_TO_STORAGE, _host.pet_move_to_storage.bind(selected.bag_index()))
		"Garden":
			_open_paradise()
		"Training":
			_open_cultivation()
		"Guardian":
			_close_transient_ui()
			var guardian := _ensure_guardian()
			if guardian != null:
				guardian.open()
		"Rebirth":
			_status_message = "宠物重生功能暂未开放"
			_view.details.status.text = _status_message


func _select_tab(tab: RocoEdgeOfficialBagRules.Tab) -> void:
	if _tab != tab:
		_close_transient_ui()
		_inventory_state.page = 0
		_status_message = ""
	_tab = tab
	_render_tab()
	_render_inventory()
	if tab == Tab.ITEMS:
		_admit(RocoEdgeRequestOperation.ITEMS, _host.pet_refresh_items)
	if tab == Tab.EQUIPMENT:
		_admit(RocoEdgeRequestOperation.EQUIPMENT, _host.pet_refresh_equipment)
	_render()


func _render() -> void:
	_render_queued = false
	if _host == null or not visible:
		return
	var bag_snapshot := _bag_snapshot()
	var blocking_busy := _has_blocking_busy()
	_page_presenter.render_roster(bag_snapshot, _selected)
	if _selected >= bag_snapshot.size():
		_selected = maxi(0, bag_snapshot.size() - 1)
	var selected_summary: RocoEdgeSpirit = bag_snapshot[_selected] if _selected < bag_snapshot.size() else null
	var selected_detail := _info_snapshot()
	var selected: RocoEdgeSpirit = selected_detail if selected_detail != null and selected_summary != null and _spirit_key(selected_detail) == _spirit_key(selected_summary) else selected_summary
	_page_presenter.render_following(selected_summary)
	_page_presenter.render_actions(selected_summary, blocking_busy)
	_render_rebirth(selected_summary)
	_render_auto_recovery()
	_page_presenter.render_details(selected)
	var equipment := _equipment_snapshot()
	_view.panels.attributes.show_pet(selected, equipment)
	_view.panels.attributes.set_busy(_effort_entry_busy())
	_render_fix_temper_entry(selected)
	RocoEdgeOfficialTextureButton.set_disabled_state(
		_view.roster.action_buttons["Training"], selected == null or blocking_busy)
	_view.panels.skill_cards.show_pet(selected)
	RocoEdgeOfficialTextureButton.set_disabled_state((_view.panels.skill_cards.get_node("ChangeSkills") as BaseButton), selected == null or blocking_busy)
	_view.panels.compact_stats.show_pet(selected, equipment)
	_view.panels.bloodline.show_pet(selected)
	if _view.panels.training != null: _view.panels.training.sync_pet(selected)
	if _view.panels.talent_assistant != null:
		_view.panels.talent_assistant.sync_pet(selected)
		_view.panels.talent_assistant.sync_items(_items_snapshot())
	if _view.panels.paradise != null: _view.panels.paradise.sync_pet(selected)
	if _view.panels.intimacy_allocation != null: _view.panels.intimacy_allocation.sync_pet(selected)
	if _view.panels.skill_stone != null: _view.panels.skill_stone.sync_pet(selected)
	_page_presenter.render_worn_equipment(selected)
	_view.panels.skin_panel.show_pet(selected)
	var visual_id := _view.panels.skin_panel.preview_asset_id() if _tab == Tab.APPEARANCE else 0
	_view.panels.preview.show_pet(visual_id if visual_id > 0 else RocoEdgeOfficialBagRules.pet_visual_id(selected))
	_render_inventory()
	if _quick_equip_open:
		_refresh_quick_equip()
	var role_status := _role_qualification_status_text()
	var role_retry := _role_status_retryable
	var error_text := str(_host.pet_last_error()) if _host != null else ""
	var status_text := error_text
	var retry_role := false
	if not error_text.is_empty():
		_status_message = ""
	elif not _status_message.is_empty():
		status_text = _status_message
	elif not role_status.is_empty():
		status_text = role_status
		retry_role = role_retry
	_view.details.status.text = status_text
	_apply_role_retry(retry_role)


func _render_rebirth(spirit: RocoEdgeSpirit) -> void:
	if not _view.panels.rebirth_layout.is_inside_tree():
		return
	var available := spirit != null and _host != null and bool(_host.pet_rebirth_entry_available(spirit.id()))
	_view.panels.rebirth_layout.play(&"with_rebirth" if available else &"without_rebirth")
	_view.panels.rebirth_layout.seek(0.0, true)
	_view.panels.rebirth_layout.pause()


func _schedule_render() -> void:
	if _render_queued or not visible:
		return
	_render_queued = true
	call_deferred("_flush_render")


func _flush_render() -> void:
	if _render_queued:
		_render()


func _render_tab() -> void:
	_page_presenter.render_tab(_tab)
	if _tab != Tab.EQUIPMENT:
		if _view.panels.equipment_storage != null:
			_view.panels.equipment_storage.close()
		# The quick-equip mode belongs to the equipment grid; leaving the tab
		# retires it and restores the filter on return.
		_close_quick_equip()
	_close_inventory_transient()


func _equipment_filter_pressed(option: RocoEdgeOfficialBagRules.EquipmentFilterOption) -> void:
	_view.dialogs.quality_menu.visible = false
	_inventory_state.attribute_filter = option.attribute
	_inventory_state.page = 0
	_render_inventory()


func _render_inventory() -> void:
	# Hidden inventories bind their latest backend values when their tab opens.
	_inventory_presenter.render(_tab, _selected)


func _inventory_pressed(path: String) -> void:
	# Any inventory press dismisses an open parameter list first, like the quality
	# menu closes when another filter is used.
	_close_quick_equip_menus()
	if path.ends_with("btnShowEquipBag"):
		_close_inventory_transient()
		var storage := _ensure_equipment_storage()
		if storage != null:
			storage.open()
		return
	if path.begins_with("currentEquipUI/cellBg/selectBtn") and path.get_file().begins_with("selectBtn"):
		var index := int(path.get_file().trim_prefix("selectBtn"))
		if index == 4:
			var opening := not _view.dialogs.quality_menu.visible
			_close_inventory_transient()
			_view.dialogs.quality_menu.visible = opening
			return
		else:
			_view.dialogs.quality_menu.visible = false
			_inventory_state.slot_filter = index
		_inventory_state.page = 0
		_render_inventory()
		return
	if path.ends_with("chooseBtn"):
		_inventory_state.only_free = not _inventory_state.only_free
		_inventory_state.page = 0
		_render_inventory()
		return
	if path.ends_with("btnDownCurEquip"):
		_equipment_presenter.open_remove_all()
		return
	if path.begins_with("equipmentMenu/"):
		if path.contains("/equipBtn/") or path.contains("/getOffBtn/"):
			_equipment_presenter.confirm()
		elif path.contains("/sellBtn/"):
			_equipment_presenter.request_sale()
		elif path.contains("/puttobagBtn/"):
			_equipment_presenter.move_to_storage()
		return
	if path == "quantity/btn_cancel":
		_close_inventory_transient()
		return
	if path == "quantity/btn_use":
		_confirm_item()
		return
	if path in ["quantity/btn_add", "quantity/btn_min"]:
		_quantity_presenter.set_quantity(clampi(int(_view.dialogs.quantity_input.text) + (1 if path.ends_with("btn_add") else -1), 1, int(_view.dialogs.quantity_slider.max_value)))
		return
	if path.ends_with("prevPageButton"):
		_inventory_state.page = maxi(0, _inventory_state.page - 1)
	elif path.ends_with("nextPageButton"):
		_inventory_state.page += 1
	elif path.ends_with("/img_bg") and path.contains("/cellBg/cell"):
		var part := path.split("/")[2]
		var index := int(part.substr(4))
		if path.begins_with("itemShellUI/"):
			var item_index := _inventory_state.page * 20 + index
			if item_index < _inventory_state.visible_items.size():
				_open_item(_inventory_state.visible_items[item_index])
		else:
			var equipment_index := _inventory_state.page * 16 + index
			if equipment_index < _inventory_state.visible_equipment.size() and index < _view.inventory.equipment_cells.size():
				_equipment_presenter.open(
					_inventory_state.visible_equipment[equipment_index], _view.inventory.equipment_cells[index].button)
		return
	_render_inventory()


func _open_item(item: RocoEdgePetItem) -> void:
	if item == null or _selected >= _bag_snapshot().size() or _has_busy_operation():
		return
	_close_inventory_transient()
	_chosen_item = item
	var target := _bag_snapshot()[_selected]
	_chosen_spirit_key = _spirit_key(target)
	var item_id := item.id()
	var definition := _catalog.item(item_id)
	if not definition.found:
		_chosen_item = null
		_view.details.status.text = "官方道具资料未就绪，无法确认使用方式，请稍后重试"
		return
	var use_route: Variant = definition.use_route
	if use_route == null:
		_chosen_item = null
		_view.details.status.text = "官方道具资料缺少使用方式，无法确认使用流程，请稍后重试"
		return
	if use_route == RocoEdgeItemUseRoute.SKILL_STONE:
		_chosen_item = null
		var stone := _ensure_skill_stone()
		if stone != null:
			stone.open(target, item_id)
		return
	_quantity_presenter.show_item(item, definition)
	_view.details.status.text = "正在读取道具使用条件…"
	_item_rules_ticket = _host.pet_query_item_usage(target.id(), target.caught_time(), target.bag_index(), item_id)
	if _item_rules_ticket == null: _view.details.status.text = "当前无法读取安全使用数量，请刷新后重试。"
	_quantity_presenter.sync()


func _on_item_use_rules(request_id: int, rules: RocoEdgeSpiritItemUseRules) -> void:
	if _item_rules_ticket == null or request_id != _item_rules_ticket.request_id() or _chosen_item == null or rules == null: return
	_item_rules_ticket = null
	if _selected >= _bag_snapshot().size(): return
	var target := _bag_snapshot()[_selected]
	if rules.item_id() != _chosen_item.id() or rules.spirit_id() != target.id() or rules.caught_time() != target.caught_time() or rules.position() != target.bag_index(): return
	_apply_item_use_rules(rules)


func _apply_item_use_rules(rules: RocoEdgeSpiritItemUseRules) -> void:
	_quantity_presenter.apply(rules)


func _confirm_item(confirmed_forget := false) -> void:
	if _equipment_presenter.removing_all():
		_equipment_presenter.confirm_unequip_all()
		return
	var rules := _quantity_presenter.rules()
	if _chosen_item == null or rules == null or not rules.available() or _selected >= _bag_snapshot().size() or _has_busy_operation():
		return
	var target := _bag_snapshot()[_selected]
	if _chosen_spirit_key != _spirit_key(target):
		_close_inventory_transient()
		return
	var count := 1 if rules.fixed_quantity() else int(_view.dialogs.quantity_input.text)
	if not rules.validate_count(count).accepted():
		return
	if rules.resets_effort() and not confirmed_forget:
		_view.dialogs.forget_item_confirmation.open_message(
			"",
			str(rules.forget_confirmation_message(_catalog.pet_name(target.id()))),
			true
		)
		return
	var accepted := false
	match rules.route():
		RocoEdgeItemUseRoute.TALENT_REFRESH:
			accepted = _admit(
				RocoEdgeRequestOperation.TALENT_REFRESH,
				_host.pet_use_talent_refresh_item.bind(target.id(), target.bag_index(), _chosen_item.id())
			)
		RocoEdgeItemUseRoute.ORDINARY:
			accepted = _request(
				RocoEdgeRequestOperation.ITEM_USE,
				_host.pet_use_item_planned.bind(rules, count)
			)
		RocoEdgeItemUseRoute.SKILL_STONE:
			return
		_:
			push_warning("未知的道具使用方式：%s" % str(rules.route()))
			return
	_close_inventory_transient()
	if not accepted:
		_view.details.status.text = "道具当前无法使用，请刷新后重试"


func _set_quantity_dialog_mode(quantity: bool) -> void:
	_quantity_presenter.set_dialog_mode(quantity)


func _close_inventory_transient() -> void:
	_close_quick_equip_menus()
	if _view.details.equipment_tooltip != null: _view.details.equipment_tooltip.hide_tip()
	if _view.dialogs.inventory_dialog != null:
		_view.dialogs.inventory_dialog.visible = false
	if _view.dialogs.single_item_dialog != null:
		_view.dialogs.single_item_dialog.hide()
		_view.dialogs.single_item_icon.show_local(null)
	if _view.dialogs.quality_menu != null:
		_view.dialogs.quality_menu.visible = false
	_chosen_item = null
	_quantity_presenter.reset()
	_item_rules_ticket = null
	if _view.dialogs.forget_item_confirmation != null: _view.dialogs.forget_item_confirmation.close()
	_equipment_presenter.close()
	_chosen_spirit_key = ""


func _equipment_quality(value: int) -> String:
	return str(_host.equipment_quality_name(value)) if _host != null else ""


func _equipment_hover_description(equipment: RocoEdgePetEquipment) -> String:
	var definition := _catalog.equipment(equipment.slot(), equipment.definition_id())
	var owner := equipment.owner()
	var lines: Array[String] = []
	if definition.found:
		lines.append("%s · 穿戴等级 %d" % [_equipment_quality(equipment.quality()), definition.required_level])
	else:
		lines.append("%s · 官方装备资料未就绪" % _equipment_quality(equipment.quality()))
	lines.append("%s +%d" % [_equipment_attribute(equipment.base_attr()), equipment.base_value()])
	lines.append("%s +%d" % [_equipment_attribute(equipment.special_attr()), equipment.special_value()])
	lines.append("%s已装备" % _catalog.pet_name(owner.spirit_id()) if owner != null else "未装备")
	return "\n".join(lines)


func _equipment_attribute(value: int) -> String:
	return str(_host.equipment_attribute_name(value)) if _host != null else ""


func _spirit_key(spirit: RocoEdgeSpirit) -> String:
	return "%d:%d" % [spirit.id(), spirit.caught_time()] if spirit != null else ""


func _index_of_identity(identity: String, identities: Array[String]) -> int:
	for index in range(identities.size()):
		if identities[index] == identity:
			return index
	return -1


func _request(operation: int, action: Callable) -> bool:
	if not action.is_valid():
		# An empty action only ever arrives from a call site that had no host to build
		# the request from -- they all read `_host.x if _host != null else Callable()`,
		# and every other source of an invalid Callable is a bug of its own. Say which
		# load went missing; a bare `false` here reads exactly like a refusal.
		RocoEdgeHostBinding.require_host(_host, self, "_request(%s)" % RocoEdgeRequestOperation.operation_name(operation))
		return false
	if _operation_busy(operation):
		return false
	if not bool(action.call()):
		# `false` means the command never started, so no `pet_command_failed` follows
		# either: nothing else on this path would say anything. Callers with wording of
		# their own overwrite this right after the call; follow and move-to-storage have
		# none. `_render()` rewrites the line from `pet_last_error()`, so this stands
		# until the next render and then goes back to normal.
		_view.details.status.text = "背包请求未能启动，请检查连接后重试。"
		return false
	_schedule_render()
	return true


## Typed commands (bag, items, equipment, swap, talent refresh) answer with an
## admission, so a refusal carries its own wording instead of collapsing into a
## bare `false`. Kept beside `_request` rather than folded into it: the remaining
## commands still answer bool, and one helper cannot honestly accept both.
func _admit(operation: int, action: Callable) -> bool:
	if not action.is_valid():
		RocoEdgeHostBinding.require_host(_host, self, "_admit(%s)" % RocoEdgeRequestOperation.operation_name(operation))
		return false
	if _operation_busy(operation):
		return false
	var admission: RocoEdgeRequestAdmission = action.call()
	if admission == null:
		_view.details.status.text = "背包请求未能启动，请检查连接后重试。"
		return false
	if not admission.is_accepted():
		_view.details.status.text = admission.refusal_text()
		return false
	_schedule_render()
	return true

## The official entry is VIP-only and hidden for species on the server's
## cannot-amend list.  The list is read once per account and cached by the host.
func _render_fix_temper_entry(selected: RocoEdgeSpirit) -> void:
	var available := false
	if _host != null and selected != null and _role_qualification_is_vip():
		if not _fix_temper_restricted_known():
			if bool(_host.pending_operation(RocoEdgeRequestOperation.FIX_TEMPER_RESTRICTED)):
				_fix_temper_restricted_requested = true
			elif not _fix_temper_restricted_requested and not _fix_temper_restricted_failed:
				_fix_temper_restricted_requested = _query_fix_temper_restricted()
		if _fix_temper_restricted_known():
			available = not _fix_temper_restricted_contains(selected.id())
	_view.panels.attributes.set_fix_temper_available(available)


func _fix_temper_restricted_known() -> bool:
	return _host != null and bool(_host.fix_temper_restricted_known())


func _fix_temper_restricted_contains(spirit_id: int) -> bool:
	return _host != null and bool(_host.fix_temper_restricted_contains(spirit_id))


func _query_fix_temper_restricted() -> bool:
	return _host != null and bool(_host.fix_temper_query_restricted())


func _on_fix_temper_restricted_ready(_id: int, _restricted: RocoEdgeAmendNatureRestrictedSpiritIds) -> void:
	_fix_temper_restricted_requested = false
	_fix_temper_restricted_failed = false
	_schedule_render()


func _open_fix_temper(pet: RocoEdgeSpirit) -> void:
	if pet == null or _host == null or _has_blocking_busy():
		return
	_close_transient_ui()
	var panel := _ensure_fix_temper()
	if panel != null:
		panel.open(pet)


func _on_fix_temper_amended(spirit_id: int, _catch_time: int, _personality: int, personality_name: String) -> void:
	_status_message = "%s的性格已修正为%s。" % [
		_catalog.pet_name(spirit_id), personality_name]
	if _host != null:
		# The response is authoritative for the new personality; the bag re-reads
		# the roster once instead of guessing which cached copy changed.
		_admit(RocoEdgeRequestOperation.BAG, _host.pet_refresh_bag)
	_schedule_render()


func _on_fix_temper_reload_requested() -> void:
	if _host != null:
		_admit(RocoEdgeRequestOperation.BAG, _host.pet_refresh_bag)
	_schedule_render()


func _render_auto_recovery() -> void:
	_view.panels.auto_recovery.visible = _role_qualification_is_vip()
	if not _view.panels.auto_recovery.visible: _view.panels.auto_recovery_tip.hide_tip()
	var state: RocoEdgeAutoRecoverState = _host.pet_auto_recover_snapshot() if _host != null else null
	(_view.panels.auto_recovery.get_node("Check") as TextureRect).visible = state != null and state.enabled()
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.panels.auto_recovery, state == null or _recovery.auto_pending() or _operation_busy(RocoEdgeRequestOperation.AUTO_RECOVER) or _has_blocking_busy())

func _on_auto_recover_ready(request_id: int, _enabled: bool) -> void:
	if not _recovery.accept_auto(request_id): return
	_schedule_render()

func _preview_recovery() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_preview_recovery"): return
	if _has_blocking_busy() or _selected >= _bag_snapshot().size(): return
	var pet := _bag_snapshot()[_selected]
	_recovery.preview(_host.pet_recovery_preview(pet.id(), pet.caught_time(), pet.bag_index()))
	_schedule_render()

func _on_recovery_quote_ready(request_id: int, value: RocoEdgeSpiritRecoveryQuote) -> void:
	if not _recovery.accepts_quote(request_id, visible): return
	match _recovery.take_quote(value):
		RocoEdgeBagRecovery.QuoteOutcome.AUTO_CONFIRM: _confirm_recovery()
		RocoEdgeBagRecovery.QuoteOutcome.CONFIRM:
			_view.dialogs.recovery_confirmation.open_message("宠物恢复", "需要花费 %d 洛克贝恢复【%s】的 HP 和 PP，确定吗？" % [value.coins(), _catalog.pet_name(value.spirit_id())], true)
		RocoEdgeBagRecovery.QuoteOutcome.NOT_NEEDED:
			_view.dialogs.recovery_confirmation.open_message("宠物恢复", "这个宠物的 HP 和 PP 都不需要恢复")
	_schedule_render()

func _confirm_recovery() -> void:
	if not RocoEdgeHostBinding.require_host(_host, self, "_confirm_recovery"): return
	if not _recovery.can_confirm(): return
	var value := _recovery.quote()
	_recovery.begin_confirm(_host.pet_recover_quoted(value))
	_schedule_render()


func _on_pet_roster_ready(_id: int, operation: int, _spirits: Array[RocoEdgeSpirit]) -> void:
	if operation == RocoEdgeRequestOperation.RECOVER_ALL and _recovery.complete(_id):
		_request_role_detail()
	if not visible:
		return
	var bag := _bag_snapshot()
	if operation in [RocoEdgeRequestOperation.BAG, RocoEdgeRequestOperation.SWAP] and not _pending_roster_focus_key.is_empty():
		var spirit_keys: Array[String] = []
		for spirit in bag:
			spirit_keys.append(_spirit_key(spirit))
		var restored_index := _index_of_identity(_pending_roster_focus_key, spirit_keys)
		_selected = restored_index if restored_index >= 0 else clampi(_selected, 0, maxi(0, bag.size() - 1))
		_pending_roster_focus_key = ""
	if operation == RocoEdgeRequestOperation.BAG:
		_fix_temper_restricted_failed = false
		_admit(RocoEdgeRequestOperation.ITEMS, _host.pet_refresh_items)
		_admit(RocoEdgeRequestOperation.EQUIPMENT, _host.pet_refresh_equipment)
	_render()


func _on_pet_info_ready(_id: int, _spirit: RocoEdgeSpirit) -> void:
	if not visible: return
	_render()


func _on_pet_items_ready(_id: int, _items: Array[RocoEdgePetItem]) -> void:
	if not visible: return
	_render()


func _on_pet_item_used(_id: int, _spirit_id: int, _spirit_index: int, _item_id: int, _item_left: int, _spirits: Array[RocoEdgeSpirit]) -> void:
	if not visible:
		return
	_remember_selected_for_roster()
	if not _admit(RocoEdgeRequestOperation.BAG, _host.pet_refresh_bag):
		_pending_roster_focus_key = ""
	_render()


func _on_pet_talent_refresh_ready(_id: int, result: RocoEdgeTalentRefresh) -> void:
	if not visible:
		return
	_remember_selected_for_roster()
	if not _admit(RocoEdgeRequestOperation.BAG, _host.pet_refresh_bag):
		_pending_roster_focus_key = ""
	_render()
	if _view.panels.talent_refresh != null:
		if _view.panels.bloodline != null:
			_view.panels.bloodline.close_transient_ui()
		_view.panels.talent_refresh.show_result(result)


func _on_pet_talent_refresh_batch_ready(id: int, result: RocoEdgeTalentRefreshBatchResult) -> void:
	if _view.panels.talent_assistant != null and _view.panels.talent_assistant.take_batch_result(id, result):
		if visible: _render()


func _on_pet_talent_refresh_batch_status_ready(id: int, status: RocoEdgeTalentRefreshBatchStatus) -> void:
	if _view.panels.talent_assistant != null and _view.panels.talent_assistant.take_batch_status(id, status):
		if visible: _render()


func _on_talent_refresh_panel_closed() -> void:
	if _view.panels.talent_refresh != null:
		_view.panels.talent_refresh.visible = false


func _on_pet_paradise_catalog_ready(id: int, catalog: RocoEdgeParadiseCatalog) -> void:
	if _view.panels.paradise != null and _view.panels.paradise.take_catalog(id, catalog):
		_render()


func _on_pet_paradise_material_bag_ready(id: int, bag: RocoEdgeParadiseMaterialBag) -> void:
	if _view.panels.paradise != null and _view.panels.paradise.take_material_bag(id, bag):
		_render()


func _on_pet_paradise_preparation_ready(id: int, preparation: RocoEdgeParadisePreparation) -> void:
	if _view.panels.paradise != null and _view.panels.paradise.take_preparation(id, preparation):
		_render()


func _on_pet_paradise_run_ready(id: int, result: RocoEdgeParadiseRunResult) -> void:
	if _view.panels.paradise != null and _view.panels.paradise.take_run_result(id, result):
		_render()


func _on_pet_paradise_status_ready(id: int, status: RocoEdgeParadiseStatus) -> void:
	if _view.panels.paradise != null and _view.panels.paradise.take_status(id, status):
		_render()


func _on_pet_paradise_cancel_ready(id: int, cancelled: bool) -> void:
	if _view.panels.paradise != null and _view.panels.paradise.take_cancel(id, cancelled):
		_render()


func _on_pet_equipment_ready(_id: int, _capacity: int, _next_capacity_cost: int, _equipment: Array[RocoEdgePetEquipment]) -> void:
	_render()


func _on_pet_skin_ready(_id: int, _bag_index: int, _options: Array[RocoEdgeSpiritSkinOption]) -> void:
	_render()


func _on_pet_training_ready(_id: int, _operation: int, _state: RocoEdgeSpiritTrainingState) -> void:
	# Native training success emits only this typed result after releasing pending.
	# Reconcile admission even when the child panel was closed before the reply.
	_schedule_render()


func _on_pet_command_completed(_id: int, operation: int) -> void:
	if operation == RocoEdgeRequestOperation.TALENT_REFRESH_BATCH_CANCEL \
			and _view.panels.talent_assistant != null \
			and _view.panels.talent_assistant.take_batch_cancel(_id, true):
		if visible: _render()
		return
	if operation == RocoEdgeRequestOperation.RECOVER_ALL and _recovery.complete(_id):
		_request_role_detail()
	if not visible:
		return
	if operation == RocoEdgeRequestOperation.FOLLOW and _host != null:
		_admit(RocoEdgeRequestOperation.BAG, _host.pet_refresh_bag)
	# A context read does not change inventory or retire its active selection.
	if operation in [RocoEdgeRequestOperation.EQUIPMENT_SELL, RocoEdgeRequestOperation.EQUIPMENT_STORAGE_SELL, RocoEdgeRequestOperation.BLOOD_GIFT_AWAKEN, RocoEdgeRequestOperation.BLOOD_GIFT_EQUIP, RocoEdgeRequestOperation.EFFORT_ALLOCATE, RocoEdgeRequestOperation.EFFORT_RESET]:
		_close_inventory_transient()
	_render()


func _on_pet_command_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var code := error.code()
	var message := error.message()
	if operation == RocoEdgeRequestOperation.FIX_TEMPER_RESTRICTED:
		_fix_temper_restricted_requested = false
		_fix_temper_restricted_failed = true
		_schedule_render()
		return
	if operation in [RocoEdgeRequestOperation.FIX_TEMPER_CANDIDATES, RocoEdgeRequestOperation.FIX_TEMPER_AMEND]:
		# The FixTemper window owns its status and failure text.
		_schedule_render()
		return
	# The Paradise window owns its own status line; a stale cultivation failure must
	# not be painted over the bag's general error text.
	if RocoEdgeRequestOperation.is_paradise(operation):
		if _view.panels.paradise != null and _view.panels.paradise.take_failure(_id, operation, code, message):
			_render()
			return
	if operation in [
		RocoEdgeRequestOperation.TALENT_REFRESH_BATCH_RUN,
		RocoEdgeRequestOperation.TALENT_REFRESH_BATCH_CANCEL,
		RocoEdgeRequestOperation.TALENT_REFRESH_BATCH_STATUS,
	]:
		if _view.panels.talent_assistant != null \
				and _view.panels.talent_assistant.take_batch_failure(_id, operation, code, message):
			_render()
			return
	if operation in [RocoEdgeRequestOperation.AUTO_RECOVER, RocoEdgeRequestOperation.RECOVERY_QUOTE, RocoEdgeRequestOperation.RECOVER_ALL]:
		if not _recovery.fail(operation, _id): return
		if visible: _view.dialogs.recovery_confirmation.open_message("宠物恢复", message)
		_schedule_render()
		return
	if operation == RocoEdgeRequestOperation.ITEM_USAGE and _item_rules_ticket != null and _id == _item_rules_ticket.request_id():
		_item_rules_ticket = null
		_view.details.status.text = message
		_quantity_presenter.sync()
		return
	if operation in [RocoEdgeRequestOperation.BAG, RocoEdgeRequestOperation.SWAP, RocoEdgeRequestOperation.ITEM_USE, RocoEdgeRequestOperation.TALENT_REFRESH]:
		_pending_roster_focus_key = ""
	var refresh_failed := false
	if operation == RocoEdgeRequestOperation.EQUIPMENT_QUICK_EQUIP:
		# A refused run may still have worn part of the plan; the page re-reads the
		# bag it planned from and admits the next attempt.
		_quick_equip_pending = false
	if visible and operation in [RocoEdgeRequestOperation.EQUIPMENT_EQUIP, RocoEdgeRequestOperation.EQUIPMENT_UNEQUIP, RocoEdgeRequestOperation.EQUIPMENT_UNEQUIP_ALL, RocoEdgeRequestOperation.EQUIPMENT_SELL, RocoEdgeRequestOperation.EQUIPMENT_TO_STORAGE, RocoEdgeRequestOperation.EQUIPMENT_QUICK_EQUIP] and _host != null:
		if not _host.pet_refresh_equipment().is_accepted():
			refresh_failed = true
	if visible and operation in [RocoEdgeRequestOperation.EQUIPMENT_TO_STORAGE, RocoEdgeRequestOperation.EQUIPMENT_TO_BAG, RocoEdgeRequestOperation.EQUIPMENT_STORAGE_SELL] and _host != null:
		if not _host.pet_refresh_equipment_storage().is_accepted():
			refresh_failed = true
	if operation == RocoEdgeRequestOperation.EQUIPMENT_SELL and _view.dialogs.equipment_sale_confirmation.visible:
		_equipment_presenter.fail_sale(
			message, code == "session.spirit_equipment_safe_code_required")
	if operation == RocoEdgeRequestOperation.SAFE_CODE_STATUS:
		_equipment_presenter.on_safe_code_failed()
	_render()
	if operation == RocoEdgeRequestOperation.INFO:
		var detail := message.strip_edges()
		if detail.is_empty():
			detail = "服务器未返回详情"
		_view.details.status.text = "读取宠物详情失败%s：%s" % ["（%s）" % code if not code.is_empty() else "", detail]
	elif not message.is_empty():
		_view.details.status.text = message
	if refresh_failed:
		var refresh_message := "装备数据刷新未能提交，请稍后重试。"
		_view.details.status.text = refresh_message if _view.details.status.text.is_empty() \
			else "%s\n%s" % [_view.details.status.text, refresh_message]


func _fit_canvas() -> void:
	RocoEdgeDesignCanvas.fit(_view.canvas, size)
