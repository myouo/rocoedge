extends RefCounted
class_name RocoEdgeBagEquipmentStorageSceneBindings


## 装备仓库页的场景投影：十六个格子、五个槽位筛选、选中菜单与安全码行。
## 节点全部由 `Scenes/BagEquipmentStoragePanel.tscn` 提供，这里只按原路径
## 收集引用，不创建、不重排任何节点。
const SLOT_FILTERS := 4
const CELLS := 16


## One authored cell: its button and the remote icon the scene gave it.
class Cell extends RefCounted:
	var button: RocoEdgeOfficialTextureButton
	var icon: RocoEdgeOfficialRemoteImage

	func _init(cell_button: RocoEdgeOfficialTextureButton, cell_icon: RocoEdgeOfficialRemoteImage) -> void:
		button = cell_button
		icon = cell_icon

	static func from_button(source_button: RocoEdgeOfficialTextureButton) -> Cell:
		return Cell.new(
			source_button,
			source_button.get_node("ButtonContent/StoredEquipmentIcon") as RocoEdgeOfficialRemoteImage
		)


var equipment_tooltip: RocoEdgeOfficialItemTooltip
var cells: Array[Cell] = []
var filters: Array[RocoEdgeOfficialTextureButton] = []
var quality_filter: RocoEdgeOfficialTextureButton
var quality_menu: PopupMenu
var menu: Control
var title: Label
var status: Label
var detail: Label
var page_text: Label
var safe_label: Label
var safe_code: LineEdit
var previous: Button
var next: Button
var refresh: Button
var close: Button
var sell_action: Button
var take_action: Button


static func bind(root: Control) -> RocoEdgeBagEquipmentStorageSceneBindings:
	var view := RocoEdgeBagEquipmentStorageSceneBindings.new()
	view.equipment_tooltip = root.get_node("EquipmentTooltip") as RocoEdgeOfficialItemTooltip
	view.quality_menu = root.get_node("StorageQualityMenu") as PopupMenu
	view.menu = root.get_node("StoredEquipmentMenu") as Control
	view.title = root.get_node("EquipmentStorageTitle") as Label
	view.status = root.get_node("EquipmentStorageStatus") as Label
	view.detail = root.get_node("EquipmentStorageDetail") as Label
	view.page_text = root.get_node("EquipmentStoragePage") as Label
	view.safe_label = root.get_node("EquipmentStorageSafeCodeLabel") as Label
	view.safe_code = root.get_node("EquipmentStorageSafeCode") as LineEdit
	view.previous = root.get_node("EquipmentStoragePrevious") as Button
	view.next = root.get_node("EquipmentStorageNext") as Button
	view.refresh = root.get_node("EquipmentStorageRefresh") as Button
	view.close = root.get_node("EquipmentStorageClose") as Button
	view.sell_action = root.get_node("StoredEquipmentMenu/StoredEquipmentMenuSell") as Button
	view.take_action = root.get_node("StoredEquipmentMenu/StoredEquipmentMenuTake") as Button
	for index in range(CELLS):
		view.cells.append(Cell.from_button(root.get_node("StoredEquipmentCell%d" % index) as RocoEdgeOfficialTextureButton))
	for index in range(SLOT_FILTERS):
		view.filters.append(root.get_node("StorageFilter%d" % index) as RocoEdgeOfficialTextureButton)
	view.quality_filter = root.get_node("StorageFilter%d" % SLOT_FILTERS) as RocoEdgeOfficialTextureButton
	return view
