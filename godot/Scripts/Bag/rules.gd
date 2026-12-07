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


## One row of the equipment quality menu, in the order the scene authors its options. Five rows
## select a quality. Opening the attribute chooser is a separate action, not a fake quality.
class QualityOption:
	var quality: int

	func _init(option_quality: int) -> void:
		quality = option_quality


## A `const` cannot hold records and process-lifetime state would outlive every bag, so the
## window builds its copy while binding the authored menu rows.
static func quality_options() -> Array[QualityOption]:
	return [
		QualityOption.new(0),
		QualityOption.new(5),
		QualityOption.new(4),
		QualityOption.new(3),
		QualityOption.new(2),
	]


## The official name plus the stat trade shown beside the personality.  The
## client's bag and FixTemper both read this same line.
static func temperament_label(catalog: RocoEdgeOfficialCatalog, id: int) -> String:
	var name := catalog.temperament(id)
	if id > 20 and catalog.has_temperament(id):
		return "%s(属性不变)" % name
	if id < 1 or id > 20:
		return name
	var raised := int((id - 1) / 4.0)
	var lowered := (id - 1) % 4
	if lowered >= raised: lowered += 1
	var stats := ["物攻", "物防", "魔攻", "魔防", "速度"]
	return "%s(%s↑%s↓)" % [name, stats[raised], stats[lowered]]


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


## The display word for one spirit intimacy kind. `IN_PROGRESS` and `UNKNOWN` have no
## relationship word; callers that need a full tooltip use `intimacy_tooltip`.
static func intimacy_label(kind: int) -> String:
	match kind:
		RocoEdgeSpirit.CLOSE: return "亲密"
		RocoEdgeSpirit.NEVER_LEAVE: return "不弃"
		RocoEdgeSpirit.INSEPARABLE: return "形影"
		RocoEdgeSpirit.SOULMATE: return "灵犀"
		RocoEdgeSpirit.FRIENDLY: return "友好"
	return ""


## A named relationship states its name; the partial and unmodeled kinds fall back to
## the closeness, which is all the client knows about them.
static func intimacy_tooltip(kind: int, value: int) -> String:
	var label := intimacy_label(kind)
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


## 快速装备的参数取值；攻击/防御是装备的基础属性，饰品是 specialAttr，0 表示不限。
const QUICK_EQUIP_ATTACK_PHYSICAL := 1
const QUICK_EQUIP_ATTACK_MAGIC := 3
const QUICK_EQUIP_RESISTANCE_PHYSICAL := 2
const QUICK_EQUIP_RESISTANCE_MAGIC := 4
## 下拉列表的顺序与场景里作者件的行顺序一致。
const QUICK_EQUIP_ATTACKS: Array[int] = [QUICK_EQUIP_ATTACK_PHYSICAL, QUICK_EQUIP_ATTACK_MAGIC]
const QUICK_EQUIP_RESISTANCES: Array[int] = [
	QUICK_EQUIP_RESISTANCE_PHYSICAL,
	QUICK_EQUIP_RESISTANCE_MAGIC,
]
const QUICK_EQUIP_EFFECTS: Array[int] = [0, 7, 8, 9, 10]


static func quick_equip_bonus_label(bonus: int) -> String:
	match bonus:
		QUICK_EQUIP_ATTACK_PHYSICAL:
			return "物攻"
		QUICK_EQUIP_ATTACK_MAGIC:
			return "魔攻"
		QUICK_EQUIP_RESISTANCE_PHYSICAL:
			return "物抗"
		QUICK_EQUIP_RESISTANCE_MAGIC:
			return "魔抗"
	push_warning("Quick-equip bonus %d has no label" % bonus)
	return "未知"


static func quick_equip_effect_label(effect: int) -> String:
	match effect:
		0:
			return "不限"
		7:
			return "命中"
		8:
			return "闪避"
		9:
			return "暴击"
		10:
			return "抗暴"
	push_warning("Quick-equip accessory effect %d has no label" % effect)
	return "未知"
