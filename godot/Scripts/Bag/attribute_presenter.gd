extends RefCounted
class_name RocoEdgeBagAttributePresenter

## CurrentEquipUILogic uses the original stat color and a green equipment suffix.
static func render(attribute: RocoEdgeCombatAttribute, label: RichTextLabel) -> void:
	label.text = str(attribute.base_value)
	if attribute.bonus > 0:
		label.text += "[color=#339900]+%d[/color]" % attribute.bonus
	label.tooltip_text = (
		"基础属性" if attribute.bonus == 0
		else "基础 %d，装备加成 %d" % [attribute.base_value, attribute.bonus]
	)
