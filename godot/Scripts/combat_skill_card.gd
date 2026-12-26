extends RocoEdgeOfficialTextureButton
class_name RocoEdgeCombatSkillCard

const BuffRows := preload("res://Scripts/combat_buff_rows.gd")

@onready var _gray_material: ShaderMaterial = material as ShaderMaterial

func show_pp_state(depleted: bool) -> void:
	if _gray_material == null:
		push_error("战斗技能卡缺少场景预置的 H5 去色材质。")
		return
	# FilterUtil.gray affects Sprite descendants, never labels or PP values.
	_gray_material.set_shader_parameter("grayscale", depleted)


func show_control_tags(enabled: bool, has_immunity: bool, abnormals: PackedStringArray) -> void:
	if content == null:
		return
	var strip := content.get_node_or_null("ControlTags") as HBoxContainer
	if strip == null:
		return
	if not enabled or (not has_immunity and abnormals.is_empty()):
		strip.hide()
		return
	var guard_icon := strip.get_node_or_null("GuardIcon") as TextureRect
	var icon0 := strip.get_node_or_null("Icon0") as TextureRect
	var icon1 := strip.get_node_or_null("Icon1") as TextureRect
	var more_badge := strip.get_node_or_null("MoreBadge") as Label
	if guard_icon != null:
		guard_icon.visible = has_immunity
		if has_immunity:
			guard_icon.texture = BuffRows.BUFF_ICONS.get("immunity")
	if icon0 != null:
		if abnormals.size() >= 1 and BuffRows.BUFF_ICONS.has(abnormals[0]):
			icon0.texture = BuffRows.BUFF_ICONS[abnormals[0]]
			icon0.show()
		else:
			icon0.hide()
	if icon1 != null:
		if abnormals.size() >= 2 and BuffRows.BUFF_ICONS.has(abnormals[1]):
			icon1.texture = BuffRows.BUFF_ICONS[abnormals[1]]
			icon1.show()
		else:
			icon1.hide()
	if more_badge != null:
		if abnormals.size() >= 3:
			more_badge.text = "+%d" % (abnormals.size() - 2)
			more_badge.show()
		else:
			more_badge.hide()
	strip.show()


func animate_simulated_scale(target_scale: float, duration_sec: float = 0.07) -> void:
	if content == null:
		return
	_target_scale = target_scale
	_feedback.animate(content.scale.x, target_scale, duration_sec)


func reset_simulated_scale() -> void:
	if content == null:
		return
	_target_scale = 1.0
	_feedback.reset(1.0)
