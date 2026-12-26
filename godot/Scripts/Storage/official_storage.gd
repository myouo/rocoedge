extends RocoEdgeOfficialStoragePort
class_name RocoEdgeOfficialStorage

## Storage window coordinator. Scene nodes live in `_view` (a typed projection built by
## RocoEdgeOfficialStorageSceneBindings), filter/sort state in `_filter`, roster rows in
## RocoEdgeOfficialStorageRoster, skin picker/layers in `_skin`, and panel rendering in the
## other presenters. Host commands stay here: `_request` is the only write path.


const PAGE_SIZE := 16
const ELEMENT_COUNT := 22
## 组别筛选按钮的名字就是静态数据里的组别 id（`StorageGroup29` 是精灵组）。归档只存中文
## 组名，按名字比会随文案漂移，所以过滤走宿主的组别 id——见 `_storage_spirit_group_ids`。
const GROUP_FILTERS := [1, 2, 4, 10, 12, 13, 15, 21, 29, 32]
const STORAGE_RELATED_OPERATIONS := [
	RocoEdgeRequestOperation.STORAGE,
	RocoEdgeRequestOperation.STORAGE_CAPACITY,
	RocoEdgeRequestOperation.STORAGE_EXPANSION_QUOTE,
	RocoEdgeRequestOperation.STORAGE_EXPANSION_PURCHASE,
	RocoEdgeRequestOperation.ABANDONED_STORAGE,
	RocoEdgeRequestOperation.CLOUD_STORAGE,
	RocoEdgeRequestOperation.STORAGE_DETAILS,
	RocoEdgeRequestOperation.ABANDONED_STORAGE_DETAILS,
	RocoEdgeRequestOperation.STORAGE_MOVE,
	RocoEdgeRequestOperation.STORAGE_RELEASE,
	RocoEdgeRequestOperation.ABANDONED_ADOPT,
	RocoEdgeRequestOperation.CLOUD_RETRIEVE,
	RocoEdgeRequestOperation.STORAGE_SKIN_ACTIVE,
	RocoEdgeRequestOperation.STORAGE_SKIN_OPTIONS,
	RocoEdgeRequestOperation.STORAGE_SKIN_MUTATION,
	RocoEdgeRequestOperation.SAFE_CODE_STATUS,
	RocoEdgeRequestOperation.BAG,
]

# Host and lifecycle
@onready var _canvas: Control = $OfficialStorageCanvas
@onready var _exchange_panel: RocoEdgeOfficialStorageExchangePanel = $OfficialStorageCanvas/StorageExchangePanel
## The window's typed seam. Every read, command and reply goes through this port; the
## adapter behind it is the only GDScript that reads the extension's pet-storage surface.
var _port: RocoEdgeStoragePort = null
var _account_identity := ""
var _catalog: RocoEdgeOfficialCatalog
var _command_gateway: RocoEdgeStorageCommandGateway

# Scene projection and presenters
var _view: RocoEdgeOfficialStorageSceneBindings
var _detail_presenter: RocoEdgeOfficialStorageDetailPresenter
var _more_presenter: RocoEdgeOfficialStorageMorePresenter
var _expansion_presenter: RocoEdgeOfficialStorageExpansionPresenter
var _skin: RocoEdgeOfficialStorageSkinPresenter
var _exchange_picker: RocoEdgeOfficialStorageExchangePicker
# Compatibility alias for the check fixtures that build the view without `_ready`.
var _status: Label

# Access and selection
var _storage_mode := 0
var _selected_identity: RocoEdgeOfficialStorageRoster.SpiritIdentity = null
var _page := 0
var _filter := RocoEdgeOfficialStorageFilter.new()

# Detail request sequence
var _detail_requested_identity: RocoEdgeOfficialStorageRoster.SpiritIdentity = null
var _detail_request_queued := false
var _detail_inflight_identity: RocoEdgeOfficialStorageRoster.SpiritIdentity = null
var _detail_inflight_mode := -1

# Transfer and confirmation state
var _transfer := RocoEdgeStorageTransfer.new()

# Skin catalog request (asset cache lifecycle; the picker and layers live in `_skin`)
var _skin_catalog_request := 0
var _skin_catalog_waiting := false

# Render coalescing
var _render_queued := false


func quick_actions_priority_controls() -> Array[Control]:
	return [_exchange_panel, _exchange_picker]


func _storage_spirits_snapshot() -> Array[RocoEdgeStorageSpirit]:
	if _port == null:
		return []
	return _port.pet_storage_snapshot()


func _abandoned_spirits_snapshot() -> Array[RocoEdgeStorageSpirit]:
	if _port == null:
		return []
	return _port.pet_abandoned_storage_snapshot()


func _cloud_spirits_snapshot() -> Array[RocoEdgeCloudStorageSpirit]:
	if _port == null:
		return []
	return _port.pet_cloud_storage_snapshot()


func _equipment_snapshot() -> Array[RocoEdgePetEquipment]:
	if _port == null:
		return []
	return _port.pet_equipment_snapshot()


func _storage_details_snapshot() -> Array[RocoEdgeSpirit]:
	if _port == null:
		return []
	return _port.pet_storage_details_snapshot()


func _skin_options_snapshot() -> Array[RocoEdgeStorageSkinOption]:
	if _port == null:
		return []
	return _port.pet_storage_skin_options_snapshot()


func _exchange_candidates_snapshot() -> Array[RocoEdgeSpirit]:
	if _port == null:
		return []
	return _port.pet_storage_move_candidates()


func _operation_busy(operation: int) -> bool:
	return _port != null and bool(_port.pending_operation(operation))


func _has_busy_operation() -> bool:
	for operation: int in [RocoEdgeRequestOperation.STORAGE, RocoEdgeRequestOperation.STORAGE_CAPACITY, RocoEdgeRequestOperation.STORAGE_EXPANSION_QUOTE, RocoEdgeRequestOperation.STORAGE_EXPANSION_PURCHASE, RocoEdgeRequestOperation.ABANDONED_STORAGE, RocoEdgeRequestOperation.CLOUD_STORAGE, RocoEdgeRequestOperation.EQUIPMENT, RocoEdgeRequestOperation.STORAGE_DETAILS, RocoEdgeRequestOperation.ABANDONED_STORAGE_DETAILS, RocoEdgeRequestOperation.STORAGE_MOVE, RocoEdgeRequestOperation.STORAGE_RELEASE, RocoEdgeRequestOperation.ABANDONED_ADOPT, RocoEdgeRequestOperation.CLOUD_RETRIEVE, RocoEdgeRequestOperation.STORAGE_SKIN_ACTIVE, RocoEdgeRequestOperation.STORAGE_SKIN_OPTIONS, RocoEdgeRequestOperation.STORAGE_SKIN_MUTATION]:
		if _operation_busy(operation):
			return true
	return false


func _active_skin_ids() -> RocoEdgeStorageSkinIds:
	if _port == null:
		return RocoEdgeStorageSkinIds.new()
	return RocoEdgeStorageSkinIds.new(
		int(_port.pet_storage_skin_background_id()),
		int(_port.pet_storage_skin_shelf_id()),
		int(_port.pet_storage_skin_decoration_id()))


## The picker paints its fallback when the online catalog has no name for this skin.
func _storage_skin_name(category: int, skin_id: int) -> String:
	if _port == null:
		return ""
	for definition: RocoEdgeStorageSkinDefinition in _port.storage_skin_catalog():
		if definition.category() == category and definition.id() == skin_id:
			return str(definition.name())
	return ""


func _storage_error() -> String:
	if _port == null or not _port.has_pet_failure():
		return ""
	if int(_port.pet_failure_operation()) not in STORAGE_RELATED_OPERATIONS:
		return ""
	return str(_port.pet_last_error())


func _clear_exchange_candidates() -> void:
	if _exchange_picker != null: _exchange_picker.close()
	if _port != null:
		_port.pet_clear_storage_move_candidates()


func _clear_storage_details() -> void:
	if _port != null:
		_port.pet_clear_storage_details()


func _invalidate_storage_mode_details(mode: int) -> void:
	if _storage_mode != mode:
		return
	_clear_storage_details()
	_detail_requested_identity = null


func _normal_extra_capacity() -> int:
	return int(_port.pet_storage_extra_capacity()) if _port != null else 0


func _normal_extra_capacity_limit() -> int:
	return int(_port.pet_storage_extra_capacity_limit()) if _port != null else 0


func _base_capacity(is_vip: bool) -> int:
	return int(_port.pet_storage_base_capacity(is_vip)) if _port != null else 0


func _normal_base_capacity() -> int:
	return _base_capacity(_storage_session_is_vip())


func _abandoned_base_capacity() -> int:
	return int(_port.pet_abandoned_base_capacity()) if _port != null else 0


## 扩容标价。`vip_tier` 选看哪条阶梯，与买家是不是 VIP 无关：报价面板把两条阶梯的价格
## 都摆出来，玩家实际付的是自己那条。非法输入由宿主返回结构化错误，窗口显式报错而不伪造报价。
func _expansion_price(count: int, vip_tier: bool) -> RocoEdgeStorageExpansionIntResult:
	return _port.pet_storage_expansion_price(count, vip_tier) if _port != null else null


func _expansion_max_count(available_capacity: int) -> RocoEdgeStorageExpansionIntResult:
	return _port.pet_storage_expansion_max_count(available_capacity) if _port != null else null


func _expansion_count_allowed(
		count: int, available_capacity: int) -> RocoEdgeStorageExpansionBoolResult:
	return _port.pet_storage_expansion_count_allowed(count, available_capacity) if _port != null else null


func _abandoned_extra_capacity() -> int:
	return int(_port.pet_abandoned_extra_capacity()) if _port != null else 0


func _storage_session_is_vip() -> bool:
	return _port != null and bool(_port.pet_storage_capacity_vip())


func _cloud_capacity() -> int:
	return int(_port.pet_cloud_capacity()) if _port != null else 0


func _ready() -> void:
	_build()
	resized.connect(_fit_canvas)
	_fit_canvas()
	visible = false


## Null is the host-less mode; the static scene still runs and every live read and command
## simply has nothing to ask. The icons and previews behind the window take the port's asset
## surface, not the port itself.
func bind(port: RocoEdgeStoragePort, catalog: RocoEdgeOfficialCatalog) -> void:
	if _port == port and _catalog == catalog:
		return
	_unbind_host()
	_port = port
	_catalog = catalog
	_skin.reset()
	_account_identity = _current_account_identity()
	_filter.mark_dirty()
	_view.more.skill_cards.set_catalog(_catalog)
	if _port == null:
		return
	_port.account_state_changed.connect(_on_account_state_changed)
	_port.pet_storage_ready.connect(_on_pet_storage_ready)
	_port.pet_storage_details_ready.connect(_on_pet_storage_details_ready)
	_port.pet_storage_capacity_ready.connect(_on_pet_storage_capacity_ready)
	_port.pet_storage_expansion_ready.connect(_on_pet_storage_expansion_ready)
	_port.pet_abandoned_storage_ready.connect(_on_pet_abandoned_storage_ready)
	_port.pet_cloud_storage_ready.connect(_on_pet_cloud_storage_ready)
	_port.pet_equipment_ready.connect(_on_pet_equipment_ready)
	_port.storage_skin_active_ready.connect(_on_storage_skin_active_ready)
	_port.storage_skin_options_ready.connect(_on_storage_skin_options_ready)
	_port.pet_storage_move_ready.connect(_on_pet_storage_move_ready)
	_port.pet_storage_release_ready.connect(_on_pet_storage_release_ready)
	_port.pet_roster_ready.connect(_on_pet_roster_ready)
	_port.pet_command_completed.connect(_on_pet_command_completed)
	_port.pet_command_failed.connect(_on_pet_command_failed)
	_port.pet_safe_code_status_ready.connect(_on_safe_code_status_ready)
	_port.storage_skin_catalog_ready.connect(_on_skin_catalog_ready)
	_port.storage_skin_catalog_failed.connect(_on_skin_catalog_failed)
	_port.asset_request_slot_available.connect(_on_asset_request_slot_available)
	var assets: Object = _port.assets()
	for cell: RocoEdgeOfficialStorageSceneBindings.Cell in _view.grid.cells:
		cell.icon.bind(assets)
		cell.skin_frame.bind(assets)
		cell.skin_name.bind(assets)
	for equipment_icon in _view.detail.equipment_artwork:
		equipment_icon.bind(assets)
	_exchange_picker.bind(assets, _catalog)
	_view.detail.talent_artwork.bind(assets)
	for skin_icon in _view.skin_picker.icons:
		skin_icon.bind(assets)
	for skin_layer in _view.skin_layers.assets():
		skin_layer.bind(assets)
	_view.search_status.preview.bind(assets, _catalog)
	_render()


func _unbind_host() -> void:
	if is_node_ready(): suspend()
	_clear_filters()
	_transfer.clear_move_receipt()
	if _exchange_picker != null:
		_exchange_picker.close()
		_exchange_picker.bind(null, _catalog)
	if _port == null:
		return
	_cancel_skin_catalog_request()
	_disconnect_port()
	_port.detach()
	for cell: RocoEdgeOfficialStorageSceneBindings.Cell in _view.grid.cells:
		cell.icon.bind(null)
		cell.skin_frame.bind(null)
		cell.skin_name.bind(null)
	for image: RocoEdgeOfficialRemoteImage in _view.detail.equipment_artwork + _view.skin_picker.icons + [_view.detail.talent_artwork] + _view.skin_layers.assets():
		if image != null:
			image.bind(null)
	_view.search_status.preview.bind(null, _catalog)
	_port = null
	_skin_catalog_waiting = false
	_skin.reset()
	_account_identity = ""


func _disconnect_port() -> void:
	_port.account_state_changed.disconnect(_on_account_state_changed)
	_port.pet_storage_ready.disconnect(_on_pet_storage_ready)
	_port.pet_storage_details_ready.disconnect(_on_pet_storage_details_ready)
	_port.pet_storage_capacity_ready.disconnect(_on_pet_storage_capacity_ready)
	_port.pet_storage_expansion_ready.disconnect(_on_pet_storage_expansion_ready)
	_port.pet_abandoned_storage_ready.disconnect(_on_pet_abandoned_storage_ready)
	_port.pet_cloud_storage_ready.disconnect(_on_pet_cloud_storage_ready)
	_port.pet_equipment_ready.disconnect(_on_pet_equipment_ready)
	_port.storage_skin_active_ready.disconnect(_on_storage_skin_active_ready)
	_port.storage_skin_options_ready.disconnect(_on_storage_skin_options_ready)
	_port.pet_storage_move_ready.disconnect(_on_pet_storage_move_ready)
	_port.pet_storage_release_ready.disconnect(_on_pet_storage_release_ready)
	_port.pet_roster_ready.disconnect(_on_pet_roster_ready)
	_port.pet_command_completed.disconnect(_on_pet_command_completed)
	_port.pet_command_failed.disconnect(_on_pet_command_failed)
	_port.pet_safe_code_status_ready.disconnect(_on_safe_code_status_ready)
	_port.storage_skin_catalog_ready.disconnect(_on_skin_catalog_ready)
	_port.storage_skin_catalog_failed.disconnect(_on_skin_catalog_failed)
	_port.asset_request_slot_available.disconnect(_on_asset_request_slot_available)


func _exit_tree() -> void:
	unbind()

func unbind() -> void:
	_unbind_host()


func _on_account_state_changed() -> void:
	var next_identity := _current_account_identity()
	if next_identity == _account_identity:
		return
	_account_identity = next_identity
	_transfer.clear_move_receipt()
	_transfer.cancel()
	_exchange_panel.close()
	_exchange_picker.close()
	_clear_filters()
	_selected_identity = null
	_detail_requested_identity = null
	_detail_inflight_identity = null
	_detail_inflight_mode = -1
	_view.search_status.preview.show_pet(0)
	for cell: RocoEdgeOfficialStorageSceneBindings.Cell in _view.grid.cells:
		cell.icon.show_local(null)
	_skin.clear_textures()
	_render()


func _current_account_identity() -> String:
	if _port == null:
		return ""
	return "%d:%d:%d" % [int(_port.account_uin()), int(_port.account_session_room()), int(_port.account_session_online())]


func open() -> void:
	_storage_mode = 0
	_clear_filters()
	_selected_identity = null
	_transfer.cancel()
	_clear_exchange_candidates()
	_detail_requested_identity = null
	_detail_request_queued = false
	_exchange_panel.close()
	_skin.close()
	_view.more.panel.visible = false
	_view.expansion.panel.visible = false
	_view.expansion.intro.visible = false
	_view.filters.capacity_info.visible = false
	_hide_filter_popups()
	visible = true
	_skin.retry_assets()
	_request_skin_catalog()
	_refresh_current_storage()
	_request(RocoEdgeRequestOperation.EQUIPMENT, _port.pet_refresh_equipment if _port != null else Callable())
	_request(RocoEdgeRequestOperation.STORAGE_CAPACITY, _port.pet_query_storage_capacity if _port != null else Callable())
	_request(RocoEdgeRequestOperation.STORAGE_SKIN_ACTIVE, _port.pet_query_storage_skin_active if _port != null else Callable())
	_render()


func _request_skin_catalog() -> void:
	if not RocoEdgeHostBinding.require_host(_port, self, "_request_skin_catalog"): return
	if not visible or _skin_catalog_request > 0 or _port.phase() != RocoEdgeHostPhase.READY:
		return
	if not _port.storage_skin_catalog().is_empty():
		_skin_catalog_waiting = false
		return
	if not _port.can_schedule_asset_image():
		_skin_catalog_waiting = true
		return
	_skin_catalog_waiting = false
	_skin_catalog_request = int(_port.allocate_asset_request_id())
	if _skin_catalog_request > 0 and not _port.cache_storage_skin_catalog(_skin_catalog_request):
		_skin_catalog_request = 0


func _on_asset_request_slot_available() -> void:
	if _skin_catalog_waiting:
		_request_skin_catalog()


func close() -> void:
	suspend()
	closed.emit()


## Android back peels the window's own layers before it suspends the window. The
## move receipt deliberately outlives a close, so a pending receipt only consumes
## the press; it is not a layer the player can dismiss here.
func back() -> bool:
	if not is_visible_in_tree():
		return false
	# Both exchange layers are one confirmation flow; closing them directly
	# would hide the UI while leaving the pending action and release probe (and
	# the host's move candidates) alive. Use the same cancel path as the
	# authored Cancel buttons.
	if _exchange_picker.visible or _exchange_panel.visible:
		_cancel_storage_action()
		return true
	if _skin.is_open():
		_skin.close()
		return true
	if _view.more.panel.visible:
		_view.more.panel.visible = false
		return true
	if _view.expansion.intro.visible:
		_view.expansion.intro.visible = false
		return true
	if _view.expansion.panel.visible:
		_view.expansion.panel.visible = false
		return true
	if _view.filters.capacity_info.visible:
		_view.filters.capacity_info.visible = false
		return true
	if _view.filters.any_visible():
		_hide_filter_popups()
		return true
	if _transfer.move_receipt_pending or _operation_busy(RocoEdgeRequestOperation.STORAGE_MOVE):
		return true
	close()
	return true


func suspend() -> void:
	visible = false
	# The current shelf ID remains the source intent. Runtime compositions are
	# recreated from that source on resume instead of being pinned by hidden cells.
	_skin.clear_composed()
	if _view.search_status.preview != null:
		_view.search_status.preview.clear_pose()
	_view.detail.talent_exit.stop()
	_view.detail.talent_tooltip.hide()
	_cancel_skin_catalog_request()
	_render_queued = false
	_filter.clear_cache()
	_transfer.cancel()
	_clear_exchange_candidates()
	_exchange_panel.close()
	_skin.close()
	_view.more.panel.visible = false
	_view.expansion.panel.visible = false
	_view.expansion.intro.visible = false
	_view.filters.capacity_info.visible = false
	_hide_filter_popups()


func resume() -> void:
	visible = true
	_skin.retry_assets()
	_request_skin_catalog()
	_refresh_current_storage()
	_render()


func _cancel_skin_catalog_request() -> void:
	_skin_catalog_waiting = false
	var request_id := _skin_catalog_request
	_skin_catalog_request = 0
	if request_id > 0 and _port != null:
		_port.cancel_storage_skin_catalog_request(request_id)


func _build() -> void:
	_view = RocoEdgeOfficialStorageSceneBindings.bind(_canvas)
	_detail_presenter = RocoEdgeOfficialStorageDetailPresenter.new(
		_view.detail,
		func() -> RocoEdgeOfficialCatalog: return _catalog,
		Callable(self, "_find_detail"),
		Callable(self, "_equipment_snapshot")
	)
	_more_presenter = RocoEdgeOfficialStorageMorePresenter.new(
		_view.more,
		func() -> RocoEdgeOfficialCatalog: return _catalog,
		func() -> RocoEdgeOfficialStorageRoster.Row: return _find_selected(_current_rows()),
		Callable(self, "_find_detail"),
		func(spirit_id: int, caught_time: int) -> Array[RocoEdgeCombatAttribute]:
			return _port.pet_combat_attributes(spirit_id, caught_time) if _port != null else [],
		func() -> int: return _storage_mode,
		Callable(self, "_storage_error"),
		func() -> bool:
			return _port != null and _port.has_pet_failure() and int(_port.pet_failure_operation()) in [
				RocoEdgeRequestOperation.STORAGE_DETAILS,
				RocoEdgeRequestOperation.ABANDONED_STORAGE_DETAILS,
			]
	)
	_expansion_presenter = RocoEdgeOfficialStorageExpansionPresenter.new(
		_view.expansion,
		func() -> int: return _normal_extra_capacity_limit() - _normal_extra_capacity(),
		Callable(self, "_current_capacity"),
		func() -> int: return _current_spirits().size(),
		Callable(self, "_expansion_price"),
		func(available: int) -> RocoEdgeStorageExpansionIntResult: return _expansion_max_count(available),
		Callable(self, "_storage_session_is_vip")
	)
	_skin = RocoEdgeOfficialStorageSkinPresenter.new(
		_view,
		Callable(self, "_skin_options_snapshot"),
		Callable(self, "_active_skin_ids"),
		Callable(self, "_storage_skin_name"),
		Callable(self, "_skin_mutation_blocked"),
		Callable(self, "_apply_storage_skin"),
		Callable(self, "_reset_storage_skin_category"),
		Callable(self, "_reset_all_storage_skins")
	)
	_skin.bind()
	_bind_details()
	_bind_cells()
	_bind_navigation()
	_bind_actions()
	_bind_filters()
	_bind_more_panel()
	_bind_expansion_panel()
	_status = _view.search_status.status
	_view.search_status.search.text_changed.connect(func(_value: String) -> void: _page = 0; _filter.mark_dirty(); _schedule_render())
	_view.search_status.preview.configure_placement(RocoEdgeOfficialPetPreview.Placement.STORAGE)
	_view.search_status.preview.load_failed.connect(_on_preview_failed)


func _bind_details() -> void:
	var detail := _view.detail
	detail.talent_text.minimum_size_changed.connect(_detail_presenter.position_tooltip)
	detail.talent_exit.timeout.connect(_detail_presenter.hide_tooltip_outside)
	detail.talent_tooltip.mouse_entered.connect(detail.talent_exit.stop)
	detail.talent_tooltip.mouse_exited.connect(detail.talent_exit.start)
	detail.talent_hit.mouse_entered.connect(_detail_presenter.show_tooltip)
	detail.talent_hit.mouse_exited.connect(detail.talent_exit.start)


func _bind_cells() -> void:
	for index in range(_view.grid.cells.size()):
		var cell := _view.grid.cells[index]
		cell.button.dim_when_disabled = false
		cell.button.pressed.connect(_select.bind(index))


func _bind_navigation() -> void:
	_hit("StorageFirst", func() -> void: _page = 0; _render())
	_hit("StoragePrevious", func() -> void: _page = maxi(0, _page - 1); _render())
	_hit("StorageNext", func() -> void: _page += 1; _render())
	_hit("StorageLast", func() -> void: _page = 999999; _render())


func _bind_actions() -> void:
	_hit("StorageClose", close)
	_hit("StorageMore", _toggle_more_panel)
	_hit("StorageTrain", func() -> void: _status.text = "成长锻炼由服务器状态决定")
	_view.actions.expand = _hit("StorageExpand", _open_expansion)
	var capacity_info := _view.filters.capacity_info
	capacity_info.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			capacity_info.hide()
	)
	_view.actions.capacity_tips = _hit("StorageCapacityTips", _show_capacity_info)
	_hit("StorageCapacityInfoClose", func() -> void: capacity_info.hide())
	_hit("StorageSkinOpen", _open_skin_picker)
	_view.actions.take = _hit("StorageTake", _take_selected)
	_view.actions.release = _hit("StorageRelease", _release_selected)
	_view.actions.tab_buttons.append(_hit("StorageNormalTab", _set_storage_mode.bind(0)))
	_view.actions.tab_buttons.append(_hit("StorageAbandonedTab", _set_storage_mode.bind(1)))
	_view.actions.tab_buttons.append(_hit("StorageCloudTab", _set_storage_mode.bind(2)))
	# Scenes/OfficialStorage.tscn owns the exchange modal and the picker; the host only
	# answers them.
	_exchange_panel.confirmed.connect(_confirm_storage_action)
	_exchange_panel.canceled.connect(_cancel_storage_action)
	_exchange_picker = _canvas.get_node("StorageExchangePicker")
	_exchange_picker.confirmed.connect(_confirm_exchange)
	_exchange_picker.canceled.connect(_cancel_storage_action)


func _bind_filters() -> void:
	_hit("StorageFilterOpen", _toggle_filter_popup.bind("sort"))
	_hit("StorageSearchSubmit", _render)
	_hit("StoragePropertyOpen", _toggle_filter_popup.bind("property"))
	_hit("StorageFilterReset", _reset_filters)
	for popup: Control in _view.filters.popups():
		popup.gui_input.connect(_on_filter_popup_input)
	_hit("StorageSortAll", _set_sort_mode.bind(0))
	_hit("StorageSortTime", _set_sort_mode.bind(1))
	_hit("StorageSortLevel", _set_sort_mode.bind(2))
	_hit("StorageSortHeight", _set_sort_mode.bind(4))
	_hit("StorageSortWeight", _set_sort_mode.bind(5))
	_hit("StorageSortSex", _toggle_filter_popup.bind("sex"))
	_hit("StorageSexAll", _set_sex_filter.bind(0))
	_hit("StorageSexMale", _set_sex_filter.bind(1))
	_hit("StorageSexFemale", _set_sex_filter.bind(2))
	_hit("StorageGroupOpen", _toggle_filter_popup.bind("group"))
	_hit("StorageEquipmentOpen", _toggle_filter_popup.bind("equipment"))
	for element in range(1, ELEMENT_COUNT + 1):
		_hit("StorageElement%d" % element, _set_element_filter.bind(0 if element == ELEMENT_COUNT else element))
	for group: int in GROUP_FILTERS:
		_hit("StorageGroup%d" % group, _set_group_filter.bind(group))
	for slot in range(3):
		_hit("StorageEquipmentType%d" % slot, _set_equipment_filter.bind(slot))


func _bind_more_panel() -> void:
	var more := _view.more
	more.skill_cards.set_catalog(_catalog)
	more.panel.gui_input.connect(_on_more_panel_input)
	_hit("StorageMoreClose", _close_more_panel)


func _bind_expansion_panel() -> void:
	var expansion := _view.expansion
	expansion.count.text_changed.connect(func(_value: String) -> void: _render_expansion())
	_hit("StorageExpandDecrease", func() -> void: _change_expansion_count(-1))
	_hit("StorageExpandIncrease", func() -> void: _change_expansion_count(1))
	_hit("StorageExpandApply", _confirm_expansion)
	_hit("StorageExpandCancel", func() -> void: expansion.panel.visible = false)
	_hit("StorageExpandClose", func() -> void: expansion.panel.visible = false)
	_hit("StorageExpandInfo", func() -> void: expansion.intro.visible = true)
	_hit("StorageExpandInfoClose", func() -> void: expansion.intro.visible = false)


func _hit(node_name: String, action: Callable) -> RocoEdgeOfficialTextureButton:
	# The scene authors every hit surface; the view only gives it its action. The button
	# class keeps `dim_when_disabled` on for its own screens, storage never dims a band.
	var button := _canvas.find_child(node_name, true, false) as RocoEdgeOfficialTextureButton
	if button == null:
		push_error("OfficialStorage scene is missing RocoEdgeOfficialTextureButton node: %s" % node_name)
		return null
	button.dim_when_disabled = false
	button.pressed.connect(action)
	return button


func _set_storage_mode(mode: int) -> void:
	if mode < 0 or mode > 2 or mode == _storage_mode:
		return
	_storage_mode = mode
	_filter.mark_dirty()
	_transfer.cancel()
	_clear_exchange_candidates()
	_exchange_panel.close()
	_page = 0
	_selected_identity = null
	_detail_requested_identity = null
	_detail_request_queued = false
	_skin.close()
	_view.more.panel.visible = false
	_view.expansion.panel.visible = false
	_view.expansion.intro.visible = false
	_view.filters.capacity_info.visible = false
	_hide_filter_popups()
	_refresh_current_storage()
	_render()


func _refresh_current_storage() -> void:
	if not RocoEdgeHostBinding.require_host(_port, self, "_refresh_current_storage"):
		return
	match _storage_mode:
		1: _request(RocoEdgeRequestOperation.ABANDONED_STORAGE, _port.pet_refresh_abandoned_storage)
		2: _request(RocoEdgeRequestOperation.CLOUD_STORAGE, _port.pet_refresh_cloud_storage)
		_: _request(RocoEdgeRequestOperation.STORAGE, _port.pet_refresh_storage)


func _toggle_filter_popup(kind: String) -> void:
	var target := _view.filters.popup(kind)
	var open_target := target != null and not target.visible
	_hide_filter_popups()
	if target != null: target.visible = open_target


func _on_filter_popup_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_hide_filter_popups()
		get_viewport().set_input_as_handled()


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		if _view != null and _view.filters.any_visible():
			_hide_filter_popups()
			get_viewport().set_input_as_handled()


func _hide_filter_popups() -> void:
	if _view == null:
		return
	_view.filters.hide_popups()


func _set_sort_mode(mode: int) -> void:
	if mode == 0:
		_clear_sort_filters()
	else:
		_filter.set_sort_mode(mode)
	_page = 0
	_filter.mark_dirty()
	_hide_filter_popups()
	_render()


func _set_sex_filter(value: int) -> void:
	_filter.set_sex_filter(value)
	_page = 0
	_filter.mark_dirty()
	_hide_filter_popups()
	_render()


func _show_capacity_info() -> void:
	_hide_filter_popups()
	var base := _normal_base_capacity()
	var extra := _normal_extra_capacity()
	var limit := _normal_extra_capacity_limit()
	_view.filters.capacity_info.get_node("Description").text = "基础容量：普通 %d 格，VIP %d 格。\n当前容量：%d＋扩容 %d＝%d 格。\n扩容额度：%d/%d，已使用 %d 格。\n单价和阶梯范围：点击“扩容→价格说明”查看。" % [_base_capacity(false), _base_capacity(true), base, extra, base + extra, extra, limit, _current_spirits().size()]
	_view.filters.capacity_info.show()


func _set_element_filter(element: int) -> void:
	_filter.set_element_filter(element)
	_update_property_filter_icon()
	_page = 0
	_filter.mark_dirty()
	_hide_filter_popups()
	_render()


func _update_property_filter_icon() -> void:
	if _view == null: return
	_view.actions.property_filter_art.texture = _view.filters.icon_texture(_filter.element_filter())


func _set_group_filter(group: int) -> void:
	_filter.set_group_filter(group)
	_page = 0
	_filter.mark_dirty()
	_hide_filter_popups()
	_render()


func _set_equipment_filter(slot: int) -> void:
	_filter.set_equipment_filter(slot + 1)
	_page = 0
	_filter.mark_dirty()
	_hide_filter_popups()
	_render()


func _clear_sort_filters() -> void:
	_filter.clear_dropdown_criteria()


func _clear_filters() -> void:
	_filter.clear_criteria()
	_page = 0
	if _view != null:
		_view.search_status.search.text = ""
	_update_property_filter_icon()


func _reset_filters() -> void:
	_clear_filters()
	_hide_filter_popups()
	_render()


func _toggle_more_panel() -> void:
	if _view.more.panel.visible:
		_close_more_panel()
		return
	_hide_filter_popups()
	_skin.close()
	_view.expansion.panel.visible = false
	_view.more.panel.visible = true
	_more_presenter.render_panel()


func _close_more_panel() -> void:
	_view.more.panel.visible = false


func _on_more_panel_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if not Rect2(50, 148, 878, 642).has_point(event.position):
			_close_more_panel()
			get_viewport().set_input_as_handled()


func _set_more_text(field: Label, value: String) -> void:
	_more_presenter.set_text(field, value)


func _render_more_static(species_id: int) -> void:
	_more_presenter.render_static(species_id)


func _render_expansion() -> void:
	_expansion_presenter.render()
	var error := _expansion_presenter.error_text()
	if not error.is_empty():
		_status.text = error


func _open_expansion() -> void:
	if _storage_mode != 0:
		return
	if _normal_extra_capacity_limit() <= _normal_extra_capacity():
		_status.text = "仓库已达到扩容上限。"
		return
	_hide_filter_popups()
	_skin.close()
	_view.more.panel.visible = false
	_view.expansion.intro.visible = false
	_view.expansion.count.text = "1"
	_view.expansion.panel.visible = true
	_render_expansion()
	if not _expansion_presenter.error_text().is_empty():
		return
	_request(RocoEdgeRequestOperation.STORAGE_EXPANSION_QUOTE, _port.pet_query_storage_expansion if _port != null else Callable())


func _change_expansion_count(direction: int) -> void:
	var count_field := _view.expansion.count
	var current := int(count_field.text) if count_field.text.is_valid_int() else 1
	var maximum := _expansion_presenter.maximum()
	if maximum <= 0:
		_render_expansion()
		return
	count_field.text = str(clampi(current + direction, 1, maximum))
	_render_expansion()


func _confirm_expansion() -> void:
	if _port == null or _operation_busy(RocoEdgeRequestOperation.STORAGE_EXPANSION_PURCHASE):
		return
	var count_field := _view.expansion.count
	var count := int(count_field.text) if count_field.text.is_valid_int() else 0
	var available := _normal_extra_capacity_limit() - _normal_extra_capacity()
	var allowed := _expansion_count_allowed(count, available)
	if allowed == null:
		_status.text = "仓库扩容规则不可用。"
		return
	if allowed.has_error():
		_status.text = str(allowed.error().message())
		return
	if not bool(allowed.value()):
		return
	_request(RocoEdgeRequestOperation.STORAGE_EXPANSION_PURCHASE, _port.pet_purchase_storage_expansion.bind(count))


func _render() -> void:
	_render_queued = false
	if _port == null or not visible:
		return
	_skin.apply_visuals()
	var filtered := _filtered_spirits()
	var pages := maxi(1, int(ceil(float(filtered.size()) / PAGE_SIZE)))
	_page = clampi(_page, 0, pages - 1)
	_ensure_selection(filtered)
	_schedule_selected_details()
	for index in range(PAGE_SIZE):
		var absolute := _page * PAGE_SIZE + index
		var spirit: RocoEdgeOfficialStorageRoster.Row = filtered[absolute] if absolute < filtered.size() else null
		var cell: RocoEdgeOfficialStorageSceneBindings.Cell = _view.grid.cells[index]
		RocoEdgeOfficialTextureButton.set_disabled_state(cell.button, spirit == null)
		cell.button.selected = spirit != null and _selection_matches(spirit.identity)
		cell.button.set_meta("storage_index", absolute)
		_skin.update_cell_visual(index)
		cell.name.text = _catalog.pet_name(spirit.identity.id) if spirit != null else ""
		if spirit != null:
			cell.icon.load_key(RocoEdgeResourceKey.spirit_icon(_row_visual_id(spirit)))
		else:
			cell.icon.show_local(null)
	_view.search_status.page_text.text = "%d/%d" % [_page + 1, pages]
	var spirits := _current_spirits()
	var capacity := _current_capacity()
	_view.search_status.capacity.text = "容量：%d/%d" % [spirits.size(), capacity]
	_view.search_status.vip_caption.visible = _storage_mode == 0
	_view.search_status.vip_caption.text = "当前%s享有VIP特权，基础容量为：%d" % ["" if _storage_session_is_vip() else "未", _normal_base_capacity()]
	_view.search_status.sort_label.text = (
		"性别"
		if _filter.sex_filter() != 0
		else "组别"
		if _filter.group_filter() != 0
		else "装备"
		if _filter.equipment_filter() != 0
		else ["全部", "时间", "等级", "性别", "身高", "体重"][clampi(_filter.sort_mode(), 0, 5)]
	)
	_render_selected(filtered)
	_more_presenter.render_panel()
	_view.actions.take.tooltip_text = ["取回背包", "领回普通仓库", "从云仓取回"][_storage_mode]
	_view.actions.release.visible = _storage_mode == 0
	_view.actions.expand.visible = _storage_mode == 0
	_view.actions.capacity_tips.visible = _storage_mode == 0
	for index in range(_view.actions.tab_buttons.size()):
		RocoEdgeOfficialTextureButton.set_disabled_state(_view.actions.tab_buttons[index], index == _storage_mode)
	var error_text := _storage_error()
	_status.text = error_text if not error_text.is_empty() else (
		"正在读取仓库宠物…" if _operation_busy(RocoEdgeRequestOperation.STORAGE) and _storage_mode == 0
		else "正在读取弃置仓库…" if _operation_busy(RocoEdgeRequestOperation.ABANDONED_STORAGE) and _storage_mode == 1
		else "正在读取云仓…" if _operation_busy(RocoEdgeRequestOperation.CLOUD_STORAGE) and _storage_mode == 2
		else "仓库为空" if _storage_mode == 0 and spirits.is_empty()
		else "弃置仓库为空" if _storage_mode == 1 and spirits.is_empty()
		else "云仓为空" if _storage_mode == 2 and spirits.is_empty()
		else ""
	)


func _schedule_render() -> void:
	if _render_queued or not visible:
		return
	_render_queued = true
	call_deferred("_flush_render")


func _flush_render() -> void:
	if _render_queued:
		_render()


func _current_spirits() -> Array[RefCounted]:
	var spirits: Array[RefCounted] = []
	match _storage_mode:
		1: spirits.assign(_abandoned_spirits_snapshot())
		2: spirits.assign(_cloud_spirits_snapshot())
		_: spirits.assign(_storage_spirits_snapshot())
	return spirits


func _current_rows() -> Array[RocoEdgeOfficialStorageRoster.Row]:
	match _storage_mode:
		1: return RocoEdgeOfficialStorageRoster.normal_rows(_abandoned_spirits_snapshot())
		2: return RocoEdgeOfficialStorageRoster.cloud_rows(_cloud_spirits_snapshot())
		_: return RocoEdgeOfficialStorageRoster.normal_rows(_storage_spirits_snapshot())


func _current_capacity() -> int:
	match _storage_mode:
		1: return _abandoned_base_capacity() + _abandoned_extra_capacity()
		2: return _cloud_capacity()
		_: return _normal_base_capacity() + _normal_extra_capacity()


func _ensure_selection(filtered: Array[RocoEdgeOfficialStorageRoster.Row]) -> void:
	if filtered.is_empty():
		_selected_identity = null
		_detail_requested_identity = null
		return
	for spirit: RocoEdgeOfficialStorageRoster.Row in filtered:
		if _selection_matches(spirit.identity):
			return
	_selected_identity = filtered[0].identity
	_detail_requested_identity = null


func _selection_matches(identity: RocoEdgeOfficialStorageRoster.SpiritIdentity) -> bool:
	return _selected_identity != null and _selected_identity.matches(identity)


func _detail_requested() -> bool:
	return _detail_requested_identity != null and _detail_requested_identity.matches(_selected_identity)


func _schedule_selected_details() -> void:
	if not visible or _storage_mode > 1 or _selected_identity == null or _detail_requested():
		return
	if _operation_busy(RocoEdgeRequestOperation.STORAGE_DETAILS) or _operation_busy(RocoEdgeRequestOperation.ABANDONED_STORAGE_DETAILS) or _detail_request_queued:
		return
	_detail_request_queued = true
	call_deferred("_request_selected_details")


func _request_selected_details() -> void:
	_detail_request_queued = false
	if not RocoEdgeHostBinding.require_host(_port, self, "_request_selected_details"): return
	if not visible or _storage_mode > 1 or _selected_identity == null or _detail_requested():
		return
	if _operation_busy(RocoEdgeRequestOperation.STORAGE_DETAILS) or _operation_busy(RocoEdgeRequestOperation.ABANDONED_STORAGE_DETAILS):
		return
	var selected := _find_selected(_current_rows())
	if not (selected is RocoEdgeOfficialStorageRoster.SpiritRow):
		return
	var source := _storage_dto(selected.identity)
	if source == null:
		return
	var keys: Array[RocoEdgeStorageSpirit] = [source]
	var operation := RocoEdgeRequestOperation.STORAGE_DETAILS if _storage_mode == 0 else RocoEdgeRequestOperation.ABANDONED_STORAGE_DETAILS
	var action: Callable = _port.pet_query_storage_details.bind(keys) if _storage_mode == 0 else _port.pet_query_abandoned_storage_details.bind(keys)
	_detail_requested_identity = selected.identity
	if _request(operation, action):
		_detail_inflight_identity = selected.identity
		_detail_inflight_mode = _storage_mode
	else:
		_detail_requested_identity = null


func _select(cell_index: int) -> void:
	var filtered := _filtered_spirits()
	var selected_index := _page * PAGE_SIZE + cell_index
	if selected_index < 0 or selected_index >= filtered.size():
		return
	var spirit: RocoEdgeOfficialStorageRoster.Row = filtered[selected_index]
	_selected_identity = spirit.identity
	_detail_requested_identity = null
	if spirit is RocoEdgeOfficialStorageRoster.SpiritRow and _storage_mode <= 1:
		var source := _storage_dto(spirit.identity)
		if source != null:
			var keys: Array[RocoEdgeStorageSpirit] = [source]
			var operation := RocoEdgeRequestOperation.STORAGE_DETAILS if _storage_mode == 0 else RocoEdgeRequestOperation.ABANDONED_STORAGE_DETAILS
			var action: Callable = (
				_port.pet_query_storage_details.bind(keys) if _storage_mode == 0
				else _port.pet_query_abandoned_storage_details.bind(keys))
			if _request(operation, action):
				_detail_requested_identity = spirit.identity
				_detail_inflight_identity = spirit.identity
				_detail_inflight_mode = _storage_mode
	_render()


## A cloud row has no skin flag, so its species id is its visual id; the normal row owns
## the skin-aware answer.
func _row_visual_id(spirit: RocoEdgeOfficialStorageRoster.Row) -> int:
	if spirit is RocoEdgeOfficialStorageRoster.SpiritRow:
		return (spirit as RocoEdgeOfficialStorageRoster.SpiritRow).visual_id()
	return spirit.identity.id


func _render_selected(filtered: Array[RocoEdgeOfficialStorageRoster.Row]) -> void:
	var spirit: RocoEdgeOfficialStorageRoster.Row = _find_selected(filtered)
	_view.search_status.title.text = _catalog.pet_name(spirit.identity.id) if spirit != null else ""
	_view.search_status.level.text = "Lv.%d" % spirit.level if spirit != null else ""
	_view.search_status.preview.show_pet(_row_visual_id(spirit) if spirit != null else 0)
	_detail_presenter.render_identity(spirit)


func _bloodline_activation_text(talent_type: int, talent_level: int) -> String:
	return RocoEdgeOfficialStorageDetailPresenter.activation_text(talent_type, talent_level)


func _show_talent_tooltip() -> void:
	_detail_presenter.show_tooltip()


func _position_talent_tooltip() -> void:
	_detail_presenter.position_tooltip()


func _on_preview_failed(message: String) -> void:
	if _status != null:
		_status.text = message


func _take_selected() -> void:
	if not visible or _transfer.move_receipt_pending or _operation_busy(RocoEdgeRequestOperation.STORAGE_MOVE) or _exchange_picker.visible or _exchange_panel.visible: return
	var spirit := _find_selected(_current_rows())
	if spirit == null:
		return
	_clear_exchange_candidates()
	_exchange_panel.close()
	match _storage_mode:
		1:
			_transfer.begin(RocoEdgeStorageTransfer.Kind.ABANDONED_ADOPT, spirit.identity)
			_confirm_move()
		2:
			_transfer.begin(RocoEdgeStorageTransfer.Kind.CLOUD_RETRIEVE, spirit.identity)
			_confirm_move()
		_:
			_transfer.begin(RocoEdgeStorageTransfer.Kind.TAKE, spirit.identity)
			_retrieve_into_free_slot()


func _confirm_storage_action() -> void:
	if _transfer.pending == null:
		_cancel_storage_action()
		return
	match _transfer.pending.kind:
		RocoEdgeStorageTransfer.Kind.RELEASE: _confirm_release()
		RocoEdgeStorageTransfer.Kind.ABANDONED_ADOPT, RocoEdgeStorageTransfer.Kind.CLOUD_RETRIEVE: _confirm_move()
		_: _cancel_storage_action()


func _retrieve_into_free_slot() -> void:
	var spirit := _find_selected_storage()
	if spirit == null or _storage_mode != 0 or not _transfer.holds(
			RocoEdgeStorageTransfer.Kind.TAKE, spirit.identity):
		_cancel_storage_action()
		return
	_transfer.clear_pending()
	_exchange_panel.close()
	if _request(RocoEdgeRequestOperation.STORAGE_MOVE, _port.pet_move_storage_to_bag.bind(
			spirit.identity.id, spirit.identity.caught_time)):
		_transfer.await_move_receipt(spirit.identity)
	else:
		_transfer.cancel()


func _confirm_move() -> void:
	var action := _transfer.pending
	_transfer.clear_pending()
	_exchange_panel.close()
	if action == null:
		return
	var spirit := _find_selected(_current_rows())
	if spirit == null or not action.target.matches(spirit.identity):
		return
	match action.kind:
		RocoEdgeStorageTransfer.Kind.ABANDONED_ADOPT:
			_clear_exchange_candidates()
			_request(RocoEdgeRequestOperation.ABANDONED_ADOPT, _port.pet_adopt_abandoned_spirit.bind(spirit.identity.id, spirit.identity.caught_time))
		RocoEdgeStorageTransfer.Kind.CLOUD_RETRIEVE:
			_clear_exchange_candidates()
			_request(RocoEdgeRequestOperation.CLOUD_RETRIEVE, _port.pet_retrieve_cloud_spirit.bind(spirit.identity.id, spirit.identity.caught_time))
		_:
			pass


func _release_selected() -> void:
	if _storage_mode != 0:
		return
	var spirit := _find_selected_storage()
	if spirit == null:
		return
	_transfer.begin(RocoEdgeStorageTransfer.Kind.RELEASE, spirit.identity)
	if _transfer.probe_matches(spirit.identity) and _port.pending_operation(RocoEdgeRequestOperation.SAFE_CODE_STATUS):
		return
	_transfer.release_probe = spirit.identity
	if not _port.pet_query_safe_code_status():
		# A probe that never started cannot be answered; retire the whole unconfirmed
		# release rather than leaving a target that no confirmation is waiting on.
		_transfer.expire_release()
		_status.text = "当前无法检测安全码状态，请稍后重试。"
	else:
		_status.text = "正在检测安全码状态…"


func _on_safe_code_status_ready(_id: int, _requires_safe_code: bool) -> void:
	if _transfer.release_probe == null:
		return
	var spirit := _find_selected_storage()
	if not visible or _storage_mode != 0 or spirit == null \
			or not _transfer.probe_matches(spirit.identity):
		_transfer.expire_release()
		return
	_transfer.clear_probe()
	_open_release_confirmation(spirit)


func _open_release_confirmation(spirit: RocoEdgeOfficialStorageRoster.SpiritRow) -> void:
	_transfer.begin(RocoEdgeStorageTransfer.Kind.RELEASE, spirit.identity)
	_exchange_panel.open(
		"确定放生 %s 吗？\n放生后无法撤销。" % _catalog.pet_name(spirit.identity.id),
		_port.pet_safe_code_required()
	)


func _confirm_release() -> void:
	var spirit := _find_selected_storage()
	if spirit == null or _storage_mode != 0 or not _transfer.holds(
			RocoEdgeStorageTransfer.Kind.RELEASE, spirit.identity):
		_cancel_storage_action()
		return
	var code: String = str(_exchange_panel.safe_code())
	if _port.pet_safe_code_required() and not _valid_safe_code(code):
		_exchange_panel.show_error("请输入六位数字安全码。")
		return
	_transfer.cancel()
	_exchange_panel.close()
	_request(RocoEdgeRequestOperation.STORAGE_RELEASE, _port.pet_release_storage.bind(
		spirit.identity.id, spirit.identity.caught_time, code))


func _valid_safe_code(code: String) -> bool:
	return RocoEdgePetSafeCode.is_valid_six_digit(code)


func _show_exchange_picker() -> void:
	_exchange_panel.close()
	var spirit := _find_selected_storage()
	if not visible or _storage_mode != 0 or not _transfer.matches_target(
			spirit.identity if spirit != null else null):
		_cancel_storage_action()
		return
	_transfer.begin(RocoEdgeStorageTransfer.Kind.EXCHANGE, spirit.identity)
	if not _exchange_picker.open(_exchange_candidates_snapshot()):
		_cancel_storage_action()
		_status.text = "背包状态已变化，请重新携带宠物。"


func _confirm_exchange(target: RocoEdgeSpirit) -> void:
	if not visible or target == null: return
	var spirit := _find_selected_storage()
	if spirit == null or _storage_mode != 0 or not _transfer.holds(
			RocoEdgeStorageTransfer.Kind.EXCHANGE, spirit.identity):
		_cancel_storage_action()
		return
	_transfer.cancel()
	_clear_exchange_candidates()
	# Preserve the identity shown in the chosen card. The shared runtime re-reads
	# the bag and rejects a changed slot; it must not silently swap another pet.
	if _request(RocoEdgeRequestOperation.STORAGE_MOVE, _port.pet_swap_storage_to_bag.bind(
			spirit.identity.id, spirit.identity.caught_time, target.bag_index(), target.id(), target.caught_time())):
		# A replacement request has already chosen its target; a repeated full-bag
		# answer must not offer the picker again from a stale carry.
		_transfer.move_receipt_pending = true
	else:
		_status.text = "交换请求未能提交，请重新携带宠物。"


func _cancel_storage_action() -> void:
	_transfer.cancel()
	_exchange_panel.close()
	_clear_exchange_candidates()
	_render()


func _filtered_spirits() -> Array[RocoEdgeOfficialStorageRoster.Row]:
	var query := ""
	if _view != null:
		query = _view.search_status.search.text.strip_edges()
	return _filter.filtered(
		Callable(self, "_current_rows"),
		query,
		_filter_lookups(),
		_port != null
	)


func _filter_lookups() -> RocoEdgeOfficialStorageFilter.Lookups:
	var lookups := RocoEdgeOfficialStorageFilter.Lookups.new()
	if _port == null:
		return lookups
	lookups.pet_name = Callable(_catalog, "pet_name")
	lookups.pet = Callable(_catalog, "pet")
	lookups.search_matches = Callable(self, "_search_matches")
	lookups.group_ids = Callable(self, "_storage_spirit_group_ids")
	lookups.measurement = Callable(self, "_storage_spirit_measurement")
	lookups.equipment_snapshot = Callable(self, "_equipment_snapshot")
	lookups.has_equipment = Callable(self, "_storage_spirit_has_equipment")
	return lookups


func _search_matches(name: String, spirit_id: int, query: String) -> bool:
	return _catalog.pet_name_matches(name, spirit_id, query)


func _storage_spirit_has_equipment(spirit: RocoEdgeOfficialStorageRoster.Row, slot: int) -> bool:
	return _filter.has_equipment(spirit, slot)


## 组别 id 问宿主的定义：归档只存中文组名（`details.group`），比字符串会随文案漂移；
## 而筛选按钮的组别码就是静态数据里的组别 id，所以这里直接比 id。
func _storage_spirit_group_ids(spirit_id: int) -> PackedInt32Array:
	if _port == null:
		return PackedInt32Array()
	var definition: RocoEdgePetDefinition = _port.pet_definition(spirit_id)
	if definition == null:
		return PackedInt32Array()
	if int(definition.status()) != RocoEdgePetDefinition.FOUND:
		push_warning("storage: pet %d definition unavailable for group filter" % spirit_id)
		return PackedInt32Array()
	var raw_groups: Variant = definition.group()
	if not (raw_groups is PackedInt32Array):
		push_warning("storage: pet %d definition has no group list" % spirit_id)
		return PackedInt32Array()
	var groups: PackedInt32Array = raw_groups
	return groups


## 身高（毫米）/体重（克），排序用；`-INF` = 宿主没有这一栏的数，排到最后。
## 归档里是 `0.7m` 这样的文本，解析好的整数在宿主手里（`SpiritInfo::measurements`），
## 所以这里别再抠字符串。
func _storage_spirit_measurement(spirit_id: int, weight: bool) -> float:
	if _port == null:
		return -INF
	var definition: RocoEdgePetDefinition = _port.pet_definition(spirit_id)
	var value := int(definition.weight_grams()) if weight else int(definition.height_millimeters())
	return -INF if value < 0 else float(value)


## The selected row's native DTO, for the host calls that still take the storage payload.
func _storage_dto(identity: RocoEdgeOfficialStorageRoster.SpiritIdentity) -> RocoEdgeStorageSpirit:
	if identity == null:
		return null
	var snapshot := _storage_spirits_snapshot() if _storage_mode == 0 else _abandoned_spirits_snapshot()
	for spirit: RocoEdgeStorageSpirit in snapshot:
		if spirit.id() == identity.id and spirit.caught_time() == identity.caught_time:
			return spirit
	return null


func _find_selected_storage() -> RocoEdgeOfficialStorageRoster.SpiritRow:
	return _find_selected_normal(
		RocoEdgeOfficialStorageRoster.normal_rows(_storage_spirits_snapshot()))


func _find_selected(spirits: Array[RocoEdgeOfficialStorageRoster.Row]) -> RocoEdgeOfficialStorageRoster.Row:
	return RocoEdgeOfficialStorageRoster.find(spirits, _selected_identity)


func _find_selected_normal(spirits: Array[RocoEdgeOfficialStorageRoster.Row]) -> RocoEdgeOfficialStorageRoster.SpiritRow:
	var row := _find_selected(spirits)
	return row as RocoEdgeOfficialStorageRoster.SpiritRow


func _find_detail(spirit: RocoEdgeOfficialStorageRoster.Row) -> RocoEdgeSpirit:
	if not (spirit is RocoEdgeOfficialStorageRoster.SpiritRow):
		return null
	for detail: RocoEdgeSpirit in _storage_details_snapshot():
		if detail.id() == spirit.identity.id and detail.caught_time() == spirit.identity.caught_time:
			return detail
	return null


func _open_skin_picker() -> void:
	_hide_filter_popups()
	_view.more.panel.visible = false
	_view.expansion.panel.visible = false
	_view.expansion.intro.visible = false
	_view.filters.capacity_info.visible = false
	_skin.open()
	_request_skin_catalog()
	_request(RocoEdgeRequestOperation.STORAGE_SKIN_OPTIONS, _port.pet_query_storage_skin_options if _port != null else Callable())


func _skin_mutation_blocked() -> bool:
	return _operation_busy(RocoEdgeRequestOperation.STORAGE_SKIN_MUTATION) or _operation_busy(RocoEdgeRequestOperation.STORAGE_SKIN_OPTIONS)


func _apply_storage_skin(category: int, skin_id: int) -> void:
	if _port == null:
		return
	_request(RocoEdgeRequestOperation.STORAGE_SKIN_MUTATION, _port.pet_apply_storage_skin.bind(category, skin_id))


func _reset_storage_skin_category(category: int) -> void:
	if _port == null:
		return
	_request(RocoEdgeRequestOperation.STORAGE_SKIN_MUTATION, _port.pet_reset_storage_skin_category.bind(category))


func _reset_all_storage_skins() -> void:
	if _port == null:
		return
	_request(RocoEdgeRequestOperation.STORAGE_SKIN_MUTATION, _port.pet_reset_all_storage_skins)


func _on_skin_catalog_ready(request_id: int) -> void:
	if request_id != _skin_catalog_request: return
	_skin_catalog_request = 0
	_skin.render_picker()


func _on_skin_catalog_failed(request_id: int, error: String) -> void:
	if request_id != _skin_catalog_request: return
	_skin_catalog_request = 0
	_status.text = "仓库线上皮肤名称加载失败：" + error


func _request(operation: int, action: Callable) -> bool:
	if _command_gateway == null:
		_command_gateway = RocoEdgeStorageCommandGateway.new(
			Callable(self, "_operation_busy"),
			Callable(self, "_report_missing_host"),
			Callable(self, "_report_start_failure"),
			Callable(self, "_schedule_render"),
		)
	return _command_gateway.request(operation, action)


func _report_missing_host(operation: int) -> void:
	RocoEdgeHostBinding.require_host(_port, self, "_request(%s)" % RocoEdgeRequestOperation.operation_name(operation))


func _report_start_failure() -> void:
	_status.text = "仓库请求未能启动，请检查连接后重试。"


func _on_pet_storage_ready(_id: int, _extra_capacity: int, _extra_capacity_limit: int, _complete: bool, _spirits: Array[RocoEdgeStorageSpirit]) -> void:
	_invalidate_storage_mode_details(0)
	_filter.mark_dirty()
	_schedule_render()


func _on_pet_storage_details_ready(_id: int, spirits: Array[RocoEdgeSpirit]) -> void:
	var completed_identity := _detail_inflight_identity
	var completed_mode := _detail_inflight_mode
	_detail_inflight_identity = null
	_detail_inflight_mode = -1
	if completed_identity != null and _selection_matches(completed_identity) and completed_mode == _storage_mode:
		# An empty successful answer is a settled result, not a reason to poll again.
		_detail_requested_identity = completed_identity
	_schedule_render()


func _on_pet_storage_capacity_ready(
	_id: int, _vip_level: int, _vip_left_days: int, _diamond_num: int,
	session_is_vip: bool, extra_capacity: int, extra_capacity_limit: int, _stored_count: int
) -> void:
	_schedule_render()


func _on_pet_storage_expansion_ready(
	_id: int, count: int, diamonds_available: bool, diamonds: int,
	extra_slots_available: bool, extra_slots: int
) -> void:
	if count == 0:
		# A missing quote field is unknown, not zero: the authored panel has no slot for
		# either number, so both live on the price label's tooltip where the client shows
		# the balance. Never print the wire's sentinel as a confirmed value.
		var diamond_text := "当前洛克钻：%d" % diamonds if diamonds_available else "当前洛克钻：未知"
		var slot_text := "本次扩容新增槽位：%d" % extra_slots if extra_slots_available else "本次扩容新增槽位：未知"
		if _view.expansion.fields.actual_price != null:
			_view.expansion.fields.actual_price.tooltip_text = "%s\n%s" % [diamond_text, slot_text]
		if _view.expansion.fields.capacity != null:
			_view.expansion.fields.capacity.tooltip_text = slot_text
		_render_expansion()
		return
	_view.expansion.panel.visible = false
	_view.expansion.intro.visible = false
	_request(RocoEdgeRequestOperation.STORAGE, _port.pet_refresh_storage)
	_request(RocoEdgeRequestOperation.STORAGE_CAPACITY, _port.pet_query_storage_capacity)


func _on_pet_abandoned_storage_ready(
	_id: int, extra_capacity: int, _extra_capacity_limit: int, _complete: bool,
	spirits: Array[RocoEdgeStorageSpirit]
) -> void:
	_invalidate_storage_mode_details(1)
	_filter.mark_dirty()
	_schedule_render()


func _on_pet_cloud_storage_ready(
	_id: int, available: bool, _vip_level: int, _maximum_capacity: int, capacity: int,
	current_count: int, _daily_retrieved: int, _discount_available: bool,
	spirits: Array[RocoEdgeCloudStorageSpirit]
) -> void:
	_invalidate_storage_mode_details(2)
	_filter.mark_dirty()
	_schedule_render()


func _on_pet_equipment_ready(
	_id: int, _capacity: int, _next_capacity_cost: int,
	equipment: Array[RocoEdgePetEquipment]
) -> void:
	_filter.mark_dirty()
	_schedule_render()


func _on_storage_skin_active_ready(_id: int, background_id: int, shelf_id: int, decoration_id: int) -> void:
	_schedule_render()


func _on_storage_skin_options_ready(_id: int, options: Array[RocoEdgeStorageSkinOption]) -> void:
	_skin.render_picker()


func _on_pet_storage_move_ready(_id: int, exchange_required: bool, spirits: Array[RocoEdgeSpirit]) -> void:
	if not _transfer.move_receipt_pending: return
	var receipt_target := _transfer.consume_move_receipt()
	if exchange_required:
		if receipt_target != null:
			_transfer.begin(RocoEdgeStorageTransfer.Kind.TAKE, receipt_target)
		_show_exchange_picker()
		_render()
		return
	_transfer.clear_pending()
	_clear_exchange_candidates()
	_refresh_bag_after_storage_change()
	_request(RocoEdgeRequestOperation.STORAGE, _port.pet_refresh_storage)


func _on_pet_storage_release_ready(_id: int, _spirit_id: int, _caught_time: int) -> void:
	# Release is only submitted from normal storage; refresh its source and the bag
	# independently of whichever tab is active when the reply arrives.
	_refresh_bag_after_storage_change()
	_request(RocoEdgeRequestOperation.STORAGE, _port.pet_refresh_storage)


func _on_pet_command_completed(_id: int, operation: int) -> void:
	if operation == RocoEdgeRequestOperation.STORAGE_SKIN_MUTATION:
		_request(RocoEdgeRequestOperation.STORAGE_SKIN_ACTIVE, _port.pet_query_storage_skin_active)
		_request(RocoEdgeRequestOperation.STORAGE_SKIN_OPTIONS, _port.pet_query_storage_skin_options)
	elif operation == RocoEdgeRequestOperation.CLOUD_RETRIEVE:
		_refresh_bag_after_storage_change()
		_request(RocoEdgeRequestOperation.CLOUD_STORAGE, _port.pet_refresh_cloud_storage)


func _on_pet_roster_ready(_id: int, operation: int, _spirits: Array[RocoEdgeSpirit]) -> void:
	if operation == RocoEdgeRequestOperation.MOVE_TO_STORAGE and visible:
		_refresh_current_storage()
	elif operation == RocoEdgeRequestOperation.BAG and _transfer.refresh_bag_after_pending:
		_transfer.refresh_bag_after_pending = false
		_request(RocoEdgeRequestOperation.BAG, _port.pet_refresh_bag)


func _refresh_bag_after_storage_change() -> void:
	if not RocoEdgeHostBinding.require_host(_port, self, "_refresh_bag_after_storage_change"):
		return
	if _operation_busy(RocoEdgeRequestOperation.BAG):
		_transfer.refresh_bag_after_pending = true
		return
	_transfer.refresh_bag_after_pending = false
	_request(RocoEdgeRequestOperation.BAG, _port.pet_refresh_bag)


func _on_pet_command_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if operation not in STORAGE_RELATED_OPERATIONS:
		return
	if operation == RocoEdgeRequestOperation.STORAGE_MOVE:
		_transfer.clear_move_receipt()
		_cancel_storage_action()
	if operation in [RocoEdgeRequestOperation.STORAGE_DETAILS, RocoEdgeRequestOperation.ABANDONED_STORAGE_DETAILS]:
		if _detail_inflight_identity != null and _selection_matches(_detail_inflight_identity) \
				and _detail_inflight_mode == _storage_mode:
			_detail_requested_identity = _detail_inflight_identity
		_detail_inflight_identity = null
		_detail_inflight_mode = -1
	if operation == RocoEdgeRequestOperation.SAFE_CODE_STATUS:
		_transfer.expire_release()
	if operation == RocoEdgeRequestOperation.BAG and _transfer.refresh_bag_after_pending:
		_transfer.refresh_bag_after_pending = false
		_request(RocoEdgeRequestOperation.BAG, _port.pet_refresh_bag)
	_schedule_render()
	if not message.is_empty():
		_status.text = message


func _fit_canvas() -> void:
	RocoEdgeDesignCanvas.fit(_canvas, size)
