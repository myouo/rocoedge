extends RefCounted
class_name RocoEdgeBagSkillPlan

## Pure numbered skill-order draft state for BagSkillChooser.
##
## This class owns only the interactive slot-toggle state. Whether a draft is
## valid, complete, needs a transit skill or can be saved is decided by the
## shared Rust planner through the host's skill-plan preview.

const MAX_SLOTS := 4

enum Mode {
	SWAP = 0,
	ORDER = 1,
}

enum ToggleKind {
	ASSIGNED = 0,
	REMOVED = 1,
	LOCKED_INHERITED = 2,
	SLOTS_FULL = 3,
	INVALID_SKILL = 4,
}


class ToggleOutcome extends RefCounted:
	var kind: ToggleKind
	var slot_number: int

	func _init(outcome_kind: ToggleKind, outcome_slot: int) -> void:
		kind = outcome_kind
		slot_number = outcome_slot


var _current_ids: Array[int] = []
var _locked_slots: Array[bool] = [false, false, false, false]
var _slots: Array[int] = [0, 0, 0, 0]


static func normalize_mode(raw: int) -> Mode:
	return Mode.ORDER if raw == Mode.ORDER else Mode.SWAP


func reset_from_skills(skill_ids: Array[int], inherited_flags: Array[bool]) -> void:
	_current_ids.clear()
	_locked_slots = [false, false, false, false]
	_slots = [0, 0, 0, 0]
	var limit := mini(skill_ids.size(), MAX_SLOTS)
	for index: int in range(limit):
		var skill_id: int = skill_ids[index]
		if skill_id <= 0:
			continue
		var slot_index := _current_ids.size()
		_current_ids.append(skill_id)
		_slots[slot_index] = skill_id
		_locked_slots[slot_index] = index < inherited_flags.size() and inherited_flags[index]


func reset_to_current() -> void:
	_slots = [0, 0, 0, 0]
	for index: int in range(_current_ids.size()):
		_slots[index] = _current_ids[index]


func slots() -> Array[int]:
	return _slots.duplicate()


func current_ids() -> Array[int]:
	return _current_ids.duplicate()


func slot_of(skill_id: int) -> int:
	if skill_id <= 0:
		return 0
	var index := _slots.find(skill_id)
	return index + 1 if index >= 0 else 0


func is_slot_locked(slot_index: int) -> bool:
	return slot_index >= 0 and slot_index < MAX_SLOTS and _locked_slots[slot_index]


func is_dirty() -> bool:
	for index: int in range(MAX_SLOTS):
		var expected := _current_ids[index] if index < _current_ids.size() else 0
		if _slots[index] != expected:
			return true
	return false


func toggle(skill_id: int) -> ToggleOutcome:
	if skill_id <= 0:
		return ToggleOutcome.new(ToggleKind.INVALID_SKILL, 0)
	var existing := _slots.find(skill_id)
	if existing >= 0:
		if _locked_slots[existing]:
			return ToggleOutcome.new(ToggleKind.LOCKED_INHERITED, existing + 1)
		_slots[existing] = 0
		return ToggleOutcome.new(ToggleKind.REMOVED, existing + 1)
	for index: int in range(MAX_SLOTS):
		if _slots[index] == 0:
			_slots[index] = skill_id
			return ToggleOutcome.new(ToggleKind.ASSIGNED, index + 1)
	return ToggleOutcome.new(ToggleKind.SLOTS_FULL, 0)
