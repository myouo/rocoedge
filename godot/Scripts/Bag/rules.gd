extends RefCounted
class_name RocoEdgeOfficialBagRules


enum Tab { INFO, DETAILS, ITEMS, EQUIPMENT, APPEARANCE }


## Only the authored artwork boundary uses these source names. Runtime state is Tab.
static func tab_artwork_name(tab: Tab) -> String:
	match tab:
		Tab.INFO: return "Info"
		Tab.DETAILS: return "Details"
		Tab.ITEMS: return "Items"
		Tab.EQUIPMENT: return "Equipment"
		Tab.APPEARANCE: return "Appearance"
	push_error("Invalid bag tab: %d" % tab)
	return ""


## One row of the equipment special-effect filter menu, in the order the scene authors its
## options: 全部 (0) followed by 命中 / 闪避 / 暴击 / 抗暴.
class EquipmentFilterOption:
	var attribute: int

	func _init(option_attribute: int) -> void:
		attribute = option_attribute


## A `const` cannot hold records and process-lifetime state would outlive every bag, so the
## window builds its copy while binding the authored menu rows.
static func equipment_filter_options() -> Array[EquipmentFilterOption]:
	return [
		EquipmentFilterOption.new(0),
		EquipmentFilterOption.new(RocoEdgeEquipmentAttribute.ACCURACY),
		EquipmentFilterOption.new(RocoEdgeEquipmentAttribute.EVASION),
		EquipmentFilterOption.new(RocoEdgeEquipmentAttribute.CRITICAL),
		EquipmentFilterOption.new(RocoEdgeEquipmentAttribute.CRITICAL_RESISTANCE),
	]


## The official name plus the stat trade shown beside the personality. The
## shared catalog renders the line from the canonical temperament effect table.
static func temperament_label(catalog: RocoEdgeOfficialCatalog, id: int) -> String:
	return catalog.temperament_label(id)


## 背包现用的只读显示与装备、道具筛选规则，不读取宿主或修改节点。
static func sex_label(value: int) -> String:
	match value:
		RocoEdgeSpiritSex.MALE: return "♂"
		RocoEdgeSpiritSex.FEMALE: return "♀"
	push_error("Unknown spirit sex %d" % value)
	return "—"


static func caught_date(timestamp: int) -> String:
	if timestamp <= 0:
		return ""
	var date := Time.get_datetime_dict_from_unix_time(timestamp + 8 * 60 * 60)
	return "%d年%d月%d日" % [int(date.year), int(date.month), int(date.day)]


## A named relationship states the shared label; the partial and unmodeled kinds
## fall back to the closeness, which is all the client knows about them.
static func intimacy_tooltip(label: String, value: int) -> String:
	return label if not label.is_empty() else "亲密度 %d" % value


static func pet_visual_id(pet: RocoEdgeSpirit) -> int:
	return pet.skin_id() if pet != null and pet.skin_id() > 0 else pet.id() if pet != null else 0


static func equipment_owned_by(equipment: RocoEdgePetEquipment, spirit: RocoEdgeSpirit) -> bool:
	var owner := equipment.owner()
	return owner != null and spirit != null and owner.spirit_id() == spirit.id() and owner.caught_time() == spirit.caught_time()


static func equipment_matches_attribute_filter(equipment: RocoEdgePetEquipment, attribute: int) -> bool:
	if attribute <= 0:
		return true
	return equipment.base_attr() == attribute or (
		equipment.special_value() > 0 and equipment.special_attr() == attribute
	)
