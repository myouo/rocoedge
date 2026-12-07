extends RefCounted
class_name RocoEdgeBagBloodlineChoices

## One accepted query reply. Rendering and activation consume the same decision;
## being worn does not establish that a bloodline has been awakened.
enum Action { SELECTED, REMOVE, EQUIP, AWAKEN }

var _equipped_index: int
var _options: Array[RocoEdgeBloodGiftOption]


func _init(equipped_index: int, options: Array[RocoEdgeBloodGiftOption]) -> void:
	_equipped_index = equipped_index
	_options = options.duplicate()


func count() -> int:
	return _options.size() + 1


func at(absolute: int) -> RocoEdgeBloodGiftOption:
	return _options[absolute - 1] if absolute > 0 and absolute < count() else null


func action_at(absolute: int) -> Action:
	if absolute == 0:
		return Action.SELECTED if _equipped_index < 0 or _equipped_index == 4 else Action.REMOVE
	var option := at(absolute)
	if not option.awakened():
		return Action.AWAKEN
	return Action.SELECTED if _equipped_index == option.blood_index() else Action.EQUIP
