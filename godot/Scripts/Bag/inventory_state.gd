extends RefCounted
class_name RocoEdgeOfficialBagInventoryState


## 物品/装备两页的筛选条件与当前投影。它不读宿主、不碰节点，只回答「哪些行可见、
## 第几页」；渲染由 `RocoEdgeOfficialBagInventoryPresenter` 负责。
const ITEM_PAGE_SIZE := 20
const EQUIPMENT_PAGE_SIZE := 16

var page := 0
var slot_filter := 0
var quality_filter := 0
var only_free := false
var attribute_filter := 0
var visible_items: Array[RocoEdgePetItem] = []
var visible_equipment: Array[RocoEdgePetEquipment] = []


func equipment_filter_caption(quality_name: String) -> String:
	if attribute_filter == 0:
		return "全部" if quality_filter == 0 else quality_name
	return "属性筛选" if quality_filter == 0 else "%s·属性" % quality_name


func matches_equipment(equipment: RocoEdgePetEquipment) -> bool:
	if slot_filter > 0 and equipment.slot() != slot_filter - 1:
		return false
	if quality_filter > 0 and equipment.quality() != quality_filter:
		return false
	if only_free and equipment.owner() != null:
		return false
	return RocoEdgeOfficialBagRules.equipment_matches_attribute_filter(equipment, attribute_filter)


func collect_equipment(equipment_snapshot: Array[RocoEdgePetEquipment]) -> void:
	visible_equipment.clear()
	for equipment: RocoEdgePetEquipment in equipment_snapshot:
		if matches_equipment(equipment):
			visible_equipment.append(equipment)


func item_pages() -> int:
	return maxi(1, int(ceil(float(visible_items.size()) / float(ITEM_PAGE_SIZE))))


func equipment_pages() -> int:
	return maxi(1, int(ceil(float(visible_equipment.size()) / float(EQUIPMENT_PAGE_SIZE))))


func clamp_page(pages: int) -> void:
	page = clampi(page, 0, pages - 1)
