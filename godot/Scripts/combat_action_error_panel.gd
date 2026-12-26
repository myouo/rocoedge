extends RocoEdgeOfficialCommonAlert
class_name RocoEdgeCombatActionErrorPanel

@export var input_owner_path: NodePath

func _owns_input() -> bool:
	var owner := get_node_or_null(input_owner_path)
	if owner == null:
		push_error("Authored action-error input owner unavailable")
		return false
	return owner.combat_input_context().error_confirmation()

func _can_handle_input() -> bool:
	return _owns_input()


func _confirm() -> void:
	if _owns_input(): super._confirm()

func _cancel() -> void:
	if _owns_input(): super._cancel()
