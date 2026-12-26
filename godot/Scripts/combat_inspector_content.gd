extends RefCounted
class_name RocoEdgeCombatInspectorContent

const ARTWORK = preload("res://Scripts/combat_inspector_art.gd")
const STATE_ICONS = ARTWORK.STATE_ICONS

## Shared wording for the mobile row and desktop cell. All facts come from the
## typed inspector projection; neither view derives permissions or effects.
static func pet_title(pet: RocoEdgeCombatInspectorPet) -> String:
	return "%s  Lv.%d" % [pet.display_name(), pet.level()]


## `projection` supplies the shared effective PP total when the active cell has
## replay overrides; the typed snapshot remains the source for every other fact.
static func pet_description(pet: RocoEdgeCombatInspectorPet, current_hp: int, projection: RocoEdgeCombatPpProjection = null) -> String:
	var summary := projection.summary_text() if projection != null else pet.pp_summary()
	var text := "属性：%s\nHP %d/%s\n%s\n亲密度：%s" % [" / ".join(pet.property_names()), current_hp, str(pet.max_hp()) if pet.max_hp() > 0 else "—", summary, pet.intimacy_label()]
	var states: PackedStringArray = pet.abnormal_state_names()
	if not states.is_empty(): text += "\n状态：%s" % "、".join(states)
	var stages := pet.property_stages()
	if stages != null:
		var values := property_stage_values(stages)
		var labels := PackedStringArray()
		var names := ["物攻", "物防", "魔攻", "魔防", "速度", "命中", "闪避", "暴击"]
		for index in range(values.size()):
			if values[index] != 0: labels.append("%s %s" % [names[index], signed(values[index])])
		if not labels.is_empty(): text += "\n能力增减：" + " · ".join(labels)
	return text


static func property_stage_values(stages: RocoEdgeCombatReadSpiritPropertyStages) -> Array[int]:
	if stages == null: return []
	return [stages.pa(), stages.pd(), stages.ma(), stages.md(), stages.ve(), stages.sp(), stages.dp(), stages.crit()]


static func skill_description(skill: RocoEdgeCombatInspectorSkill) -> String:
	return skill_description_with_pp(skill, skill.pp_pair())


## Replay passes the PP pair from the shared projection; everything else still
## comes from the typed skill. A non-empty `description` is the validated
## community analysis and replaces both official prose fields; `notice` states
## the source or why the official text is still shown.
static func skill_description_with_pp(skill: RocoEdgeCombatInspectorSkill, pp_pair: String, description := "", notice := "") -> String:
	var property := skill.property()
	var community := not description.is_empty()
	var prose := compact_prose(description if community else skill.description())
	var text := "PP %s  ·  属性：%s\n威力：%s  ·  先手值：%d\n\n%s" % [pp_pair, property.display_name() if property != null else "未提供", skill.power(), skill.priority(), prose]
	if not community and not skill.description_extra().is_empty(): text += "\n\n" + compact_prose(skill.description_extra())
	if not notice.is_empty(): text += "\n\n" + notice
	return text


## The tooltip is hover-only, so a paragraph gap costs height the player cannot
## reach. Source HTML gives every block a blank line; keep one line per block
## and drop the empty ones. Single line breaks inside a block stay intact.
static func compact_prose(value: String) -> String:
	var lines := PackedStringArray()
	for line: String in value.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
		var trimmed := line.strip_edges()
		if not trimmed.is_empty(): lines.append(trimmed)
	return "\n".join(lines)


static func signed(value: int) -> String:
	return str(value) if value == 0 else "%+d" % value


## Briefly explain the sourced mark reading, without deriving effects in the UI.
static func mark_description(mark: RocoEdgeCombatReadMark) -> String:
	var amount := mark.value()
	if amount == null: return "当前数量未提供。"
	var maximum := mark.maximum()
	if maximum == null: return "当前%s：%d" % [mark.name(), amount.value()]
	if maximum.value() == 1: return "%s：%s" % [mark.name(), "已生效" if amount.value() > 0 else "未生效"]
	return "当前%s：%d / %d" % [mark.name(), amount.value(), maximum.value()]


## Full multi-line mark listing shown in the scrollable hover/touch detail panel
## when a pet carries more marks than the 8-slot inspector budget.
static func mark_overflow_summary(marks: Array[RocoEdgeCombatReadMark]) -> String:
	var lines := PackedStringArray()
	for mark: RocoEdgeCombatReadMark in marks:
		var amount := mark.value()
		if amount == null:
			continue
		var source := mark.source()
		var side_tag := "场地"
		if source != null:
			side_tag = "敌方" if source.side().kind() == RocoEdgeCombatReadSideKind.RIVAL else "我方"
		var maximum := mark.maximum()
		var value_text := str(amount.value())
		if maximum != null:
			if maximum.value() == 1:
				value_text = "已生效" if amount.value() > 0 else "未生效"
			elif maximum.value() > 1:
				value_text = "%d / %d" % [amount.value(), maximum.value()]
		lines.append("[%s] %s：%s" % [side_tag, mark.name(), value_text])
	return "\n".join(lines)
