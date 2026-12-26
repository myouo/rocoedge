extends RefCounted
class_name RocoEdgeGameViewSlots

## The authored view anchors the game module mounts into. Kept in one record so
## the runtime context constructor stays a single call and the slots never travel
## as parallel arguments.

var battle: RocoEdgeViewSlot
var bag: RocoEdgeViewSlot
var storage: RocoEdgeViewSlot
var recordings: RocoEdgeViewSlot
var inspector: RocoEdgeViewSlot
var quick_actions: RocoEdgeViewSlot


func _init(
	battle_slot: RocoEdgeViewSlot,
	bag_slot: RocoEdgeViewSlot,
	storage_slot: RocoEdgeViewSlot,
	recordings_slot: RocoEdgeViewSlot,
	inspector_slot: RocoEdgeViewSlot,
	quick_actions_slot: RocoEdgeViewSlot
) -> void:
	battle = battle_slot
	bag = bag_slot
	storage = storage_slot
	recordings = recordings_slot
	inspector = inspector_slot
	quick_actions = quick_actions_slot


## The invitation draws above the pet pages, but Godot hit-tests the later
## siblings first. Keep their views mounted and exclude the whole subtree,
## including lazy dialogs, until the invitation releases input.
func set_pet_input_blocked(blocked: bool) -> void:
	for slot: RocoEdgeViewSlot in [bag, storage]:
		slot.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED if blocked else Control.MOUSE_BEHAVIOR_INHERITED
		slot.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if blocked else Control.FOCUS_BEHAVIOR_INHERITED
