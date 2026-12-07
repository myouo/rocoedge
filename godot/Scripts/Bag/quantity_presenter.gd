extends RefCounted
class_name RocoEdgeOfficialBagQuantityPresenter


## 单一物品的使用数量弹窗：输入框与滑杆互相同步、使用按钮的可用状态、
## 以及「单次固定数量」和「批量使用」两种对话框形态。宿主调用仍由根脚本发出，
## 这里只保存当前规则并把它投影到按钮上。
var _view: RocoEdgeOfficialBagSceneBindings
var _catalog: Callable
var _operation_busy: Callable
var _equipment_busy: Callable
var _rules: RocoEdgeSpiritItemUseRules
var _updating := false


func _init(
	view: RocoEdgeOfficialBagSceneBindings,
	catalog: Callable,
	operation_busy: Callable,
	equipment_busy: Callable
) -> void:
	_view = view
	_catalog = catalog
	_operation_busy = operation_busy
	_equipment_busy = equipment_busy


func rules() -> RocoEdgeSpiritItemUseRules:
	return _rules


func reset() -> void:
	_rules = null


func show_item(item: RocoEdgePetItem, definition: RocoEdgeCatalogItem) -> void:
	_rules = null
	_view.inventory.set_text("quantity/txt_name", (
		definition.name if definition.found
		else "道具 #%d（官方资料未就绪）" % item.id()
	))
	_view.inventory.set_text("quantity/txt_desc", (
		definition.description if definition.found else definition.error_message
	).replace("<br>", "\n").replace("<br/>", "\n"))
	_view.inventory.set_text("quantity/txt_haveNum", str(item.count()))
	_view.dialogs.quantity_slider.max_value = 1
	set_quantity(1)
	_view.dialogs.dialog_icon.load_key(RocoEdgeResourceKey.item_icon(item.id()))
	set_dialog_mode(true)
	_view.dialogs.quantity_input.editable = false
	_view.dialogs.quantity_slider.editable = false
	sync()


func show_remove_all(spirit: RocoEdgeSpirit, names: Array[String]) -> void:
	_view.inventory.set_text("quantity/txt_name", "卸下当前宠物的全部装备")
	_view.inventory.set_text("quantity/txt_desc", "\n".join(names))
	_view.dialogs.dialog_icon.load_key(RocoEdgeResourceKey.spirit_icon(RocoEdgeOfficialBagRules.pet_visual_id(spirit)))
	set_dialog_mode(false)
	_view.dialogs.inventory_dialog.visible = true


func apply(rules: RocoEdgeSpiritItemUseRules) -> void:
	_rules = rules
	_view.inventory.set_text("quantity/txt_haveNum", str(rules.owned_count()))
	_view.dialogs.quantity_slider.max_value = maxi(1, rules.maximum())
	_view.dialogs.inventory_dialog.visible = rules.available() and not rules.fixed_quantity()
	_view.dialogs.single_item_dialog.visible = rules.available() and rules.fixed_quantity()
	_view.dialogs.quantity_input.editable = rules.available()
	_view.dialogs.quantity_slider.editable = rules.available()
	_view.dialogs.quantity_slider.visible = true
	if _view.dialogs.single_item_dialog.visible:
		var catalog: RocoEdgeOfficialCatalog = _catalog.call()
		var definition := catalog.item(rules.item_id())
		(_view.dialogs.single_item_dialog.get_node("Name") as Label).text = (
			definition.name if definition.found
			else "道具 #%d（官方资料未就绪）" % rules.item_id()
		)
		var description := _view.dialogs.single_item_dialog.get_node("Description") as RichTextLabel
		description.text = (
			definition.description if definition.found else definition.error_message
		).replace("<br>", "\n").replace("<br/>", "\n")
		description.scroll_to_line(0)
		(_view.dialogs.single_item_dialog.get_node("Status") as Label).text = "本次使用 1 个 · 拥有 %d 个" % rules.owned_count()
		_view.dialogs.single_item_icon.load_key(RocoEdgeResourceKey.item_icon(rules.item_id()))
	set_quantity(1)
	if not rules.available():
		_view.details.status.text = str(rules.message())


func on_slider_changed(value: float) -> void:
	if not _updating:
		set_quantity(int(value))


func set_quantity(value: int) -> void:
	_updating = true
	_view.dialogs.quantity_input.text = str(value)
	_view.dialogs.quantity_slider.set_value_no_signal(value)
	_updating = false
	sync()


func sync() -> void:
	if _view.dialogs.quantity_slider == null or _updating:
		return
	var valid := _rules != null and _rules.available() and _view.dialogs.quantity_input.text.is_valid_int() and int(_view.dialogs.quantity_input.text) >= 1 and int(_view.dialogs.quantity_input.text) <= int(_view.dialogs.quantity_slider.max_value)
	var use := _view.inventory.nodes.get("quantity/btn_use") as BaseButton
	if use != null:
		RocoEdgeOfficialTextureButton.set_disabled_state(use, not valid or bool(_operation_busy.call(RocoEdgeRequestOperation.ITEM_USE)) or bool(_operation_busy.call(RocoEdgeRequestOperation.TALENT_REFRESH)))
	if valid and int(_view.dialogs.quantity_slider.value) != int(_view.dialogs.quantity_input.text):
		_view.dialogs.quantity_slider.set_value_no_signal(int(_view.dialogs.quantity_input.text))


func set_dialog_mode(quantity: bool) -> void:
	for path: String in _view.inventory.nodes:
		if not str(path).begins_with("quantity/"):
			continue
		var node := _view.inventory.nodes[path] as Control
		node.visible = not str(path).contains("/slider/") and (
			quantity or path in ["quantity/img_bg", "quantity/img_bg2", "quantity/txt_name", "quantity/txt_desc", "quantity/btn_cancel", "quantity/btn_use"]
		)
	_view.dialogs.quantity_input.visible = quantity
	_view.dialogs.quantity_slider.visible = quantity
	if not quantity:
		var use := _view.inventory.nodes.get("quantity/btn_use") as BaseButton
		if use != null:
			RocoEdgeOfficialTextureButton.set_disabled_state(use, bool(_equipment_busy.call()))
