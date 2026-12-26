extends RefCounted
class_name RocoEdgeQuickActionsRules


## 快捷操作里不依赖场景节点和宿主状态的判断：宠物身份、展示标题、地图书写解析。

const SCENE_ID_LIMIT := 65535


static func same_pet(first: RocoEdgeQuickPet, second: RocoEdgeQuickPet) -> bool:
	return first != null and second != null and first.id() == second.id() and first.caught_time() == second.caught_time()


static func pet_caption(catalog: RocoEdgeOfficialCatalog, pet: RocoEdgeQuickPet) -> String:
	return "%d · %s" % [pet.position(), catalog.pet_name(pet.id()) if catalog != null else "宠物资料未就绪"]


static func skill_title(catalog: RocoEdgeOfficialCatalog, skill: RocoEdgeQuickSkill) -> String:
	return catalog.skill_name(skill.id()) if catalog != null else "技能资料未就绪"


static func rule_description(catalog: RocoEdgeOfficialCatalog, rule: RocoEdgeStateRule) -> String:
	var id := rule.anchor_spirit_id()
	return rule.description(catalog.pet_name(id) if catalog != null and id > 0 else "")


static func skill_caption(catalog: RocoEdgeOfficialCatalog, skill: RocoEdgeQuickSkill) -> String:
	return "%s（PP %d）" % [skill_title(catalog, skill), skill.pp()]


## Copy an explicit HP quantity from the catalog's display description only.
## This label does not drive consumption, preflight or simulated HP outcomes.
static func hp_recovery_label(description: String) -> String:
	var text := RocoEdgeTooltipBubble.plain_text(description)
	var pattern := RegEx.new()
	var compiled := pattern.compile("(?i)(?:恢复|回复)[^0-9]{0,12}([0-9]+(?:\\.[0-9]+)?%?)\\s*(?:点|的)?\\s*(?:HP|精力|生命值)")
	if compiled != OK:
		push_error("回血药剂说明的显示格式无法初始化")
		return "—"
	var matched := pattern.search(text)
	return matched.get_string(1) if matched != null else "—"


static func maintenance_hint(hp_drain: bool) -> String:
	if hp_drain:
		return "目标已为 0 HP 时跳过战斗，有所选药剂则直接使用一次。需要压血时先关闭 PVE 自动恢复并取消目标血脉，到王国城堡（13）换宠逃跑；首遍 800501，后续 800656，与压 PP 共用 4.2 秒最小开战间隔。还原设置和位置后返回大剧院（144）。"
	return "仅使用所选技能压至目标 PP，结束后还原位置。"


static func pet_title(hp_drain: bool) -> String:
	return "选择压血宠物与药剂" if hp_drain else "选择宠物与技能"


static func scene_id_in_range(value: int) -> bool:
	return value > 0 and value <= SCENE_ID_LIMIT


## A typed numeric query selects that map directly; anything else is a prefix filter.
static func scene_query(text: String) -> String:
	var query := text.strip_edges()
	return query if query.is_valid_int() else ""


static func scene_caption(scene: RocoEdgeQuickScene) -> String:
	return "%d · %s" % [scene.id(), scene.display_name()]


static func recovery_method_choice(method: int) -> int:
	if method in RocoEdgeQuickRecoveryMethod.choices(): return method
	if method != RocoEdgeQuickRecoveryMethod.OFF: push_warning("Unknown quick recovery method %d" % method)
	return RocoEdgeQuickRecoveryMethod.OFF


static func maintenance_kind_valid(kind: int) -> bool:
	if kind == RocoEdgePetMaintenance.HP or kind == RocoEdgePetMaintenance.PP: return true
	push_warning("Unknown pet maintenance kind %d" % kind)
	return false
