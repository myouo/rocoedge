extends RocoEdgeMobileQuickChoice
class_name RocoEdgeDesktopPreparationChoice

@export var skill_slot := false

func show_choice(key: StringName, caption: String, description: String, selected: bool, available: bool, allow_unavailable_selection: bool = false) -> void:
	super.show_choice(key,caption,description,selected,available,allow_unavailable_selection)
	if skill_slot:
		_name.theme_type_variation = &"SelectedSkillName" if selected else &"SkillName"
		_detail.theme_type_variation = &"SelectedSkillPp" if selected else &"SkillPp"
	tooltip_text = ""
