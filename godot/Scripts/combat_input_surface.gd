extends Control
class_name RocoEdgeCombatInputSurface

## The authored scene routes this surface to its stage's current Rust projection.
## A standalone surface has no higher presentation owner.
@export var input_owner_path: NodePath

func _standalone_input_modal() -> int:
	return RocoEdgeCombatInputContext.NONE

func _input_context() -> RocoEdgeCombatInputContext:
	if input_owner_path.is_empty():
		return RocoEdgeCombatInputContext.standalone(is_visible_in_tree(), _standalone_input_modal())
	var owner := get_node_or_null(input_owner_path)
	if owner == null or not owner.has_method("combat_input_context"):
		push_error("Authored combat input owner unavailable at %s" % input_owner_path)
		return RocoEdgeCombatInputContext.capture(false, false, false, RocoEdgeCombatInputContext.NONE, false)
	return owner.combat_input_context()
