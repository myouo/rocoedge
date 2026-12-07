extends RefCounted

## 活动 3992 的羁绊表，逐条投影自官方 `ConditionConfig.xml`（见
## `docs/research/beginner-memory/manifest.json` 的来源与摘要）。
##
## `UserInfoPanel.processFunc` 按服务端的 `buffList` 选中这些条目，拼成 `Name:Des`；
## `ConditionPanel` 的规则列表同样来自这里的 `condition` / `description`。
##
## 本文件由 `Tools/generate_memory_challenge_conditions.py` 生成，不要手改。

class Entry extends RefCounted:
	var id: int
	var name: String
	var condition: String
	var description: String

	func _init(entry_id: int, entry_name: String, entry_condition: String, entry_description: String) -> void:
		id = entry_id
		name = entry_name
		condition = entry_condition
		description = entry_description


## 配置自身的顺序。每次调用返回一份新表，所有者不共享进程级状态。
static func entries() -> Array[Entry]:
	var records: Array[Entry] = [
		Entry.new(1, "虫群意志", "携带的虫系宠物数量≥1", "虫系宠物交替下场时，将自身正面强化传递给上场的队友。"),
		Entry.new(2, "强攻号令", "携带的毒系宠物数量≥1", "我方全体宠物主动攻击的威力伤害提升8%。"),
		Entry.new(3, "电力余波", "携带的电系宠物数量≥1", "我方宠物阵亡时，对手场下宠物造成30点波及伤害。"),
		Entry.new(4, "潜能激发", "携带的机械系宠物数量≥1", "我方机械系宠物每次非首发登场时，强化自身1级优势攻击。"),
		Entry.new(5, "疾风奇袭", "携带的翼系宠物数量≥3", "我方场上的翼系宠物使用变化技能时额外先手+1。"),
		Entry.new(6, "不动如山", "携带的土系宠物数量≥2", "土系宠物受到威力攻击时无视对手的强化等级。"),
		Entry.new(7, "贯注一击", "携带的武系宠物数量≥3", "我方武系宠物攻击时威力技能必定命中。"),
		Entry.new(8, "破势一击", "携带的普通系宠物数量≥2", "我方宠物主动使用威力技能时，降低对手身上1级正面强化。"),
		Entry.new(9, "自然净化", "携带的草系宠物数量≥2", "我方草系宠物每次主动使用技能时，随机净化1只场下队友。"),
		Entry.new(10, "潮汐滋养", "携带的水系宠物数量≥2", "我方水系宠物每次主动使用技能，额外为场下全体存活宠物回复50点精力值。"),
		Entry.new(11, "岩层庇护", "携带的石系宠物数量≥2", "我方石系宠物每次主动使用技能时，额外获得50点护盾。"),
		Entry.new(12, "幽魂汲取", "携带的幽灵系宠物数量≥2", "我方幽灵系宠物每次主动使用威力技能时，回复自身50点精力。"),
		Entry.new(13, "魔能清算", "携带的恶魔系宠物数量≥2", "我方恶魔系宠物阵亡时，清除场上对手全部正面强化。"),
		Entry.new(14, "清醒领域", "携带的龙系宠物数量≥3", "我方龙系宠物免疫睡眠。"),
		Entry.new(15, "帝达尔誓约", "携带的萌系宠物数量≥2", "我方全体宠物免疫中毒、剧毒、寄生异常。"),
		Entry.new(16, "灼热抗性", "携带的火系宠物数量≥2", "我方火系宠物受到的克制系威力伤害降低15%。"),
		Entry.new(17, "霜寒脉冲", "携带的冰系宠物数量≥2", "冰系宠物每次行动，有5%的几率使对手冻结。"),
		Entry.new(18, "伙伴的守护", "同时携带的烈火战神、武斗酷猫、圣水守护", "我方宠物不会受到概率暴击的效果。"),
	]
	return records
