extends RocoEdgeOfficialTextureButton
class_name RocoEdgeCombatSkillCard

@onready var _gray_material: ShaderMaterial = material as ShaderMaterial

func show_pp_state(depleted: bool) -> void:
	if _gray_material == null:
		push_error("战斗技能卡缺少场景预置的 H5 去色材质。")
		return
	# FilterUtil.gray affects Sprite descendants, never labels or PP values.
	_gray_material.set_shader_parameter("grayscale", depleted)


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
