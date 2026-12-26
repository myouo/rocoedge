extends RefCounted
class_name RocoEdgeQuickActionsMaintenance


## 快捷操作的维护选择：宠物、技能、药剂和目标宠的选取保持在这里，协调器只把
## 选择结果交给宿主并负责控件渲染。这里不持有节点，也不发出请求。
var _pets: Array[RocoEdgeQuickPet] = []
var _skills: Array[RocoEdgeQuickSkill] = []
var _hp_potions: Array[RocoEdgeQuickHpPotion] = []
var _selected_pet: RocoEdgeQuickPet
var _selected_pp_pet: RocoEdgeQuickPet
var _selected_second_pet: RocoEdgeQuickPet
var _hp_targets: Array[RocoEdgeQuickPet] = []
var _selected_skill := 0
var _hp_potion_overflow := false
var _remembered_potion_missing := false


func reset() -> void:
	_pets.clear()
	_skills.clear()
	_hp_potions.clear()
	_selected_pet = null
	_selected_pp_pet = null
	_selected_second_pet = null
	_hp_targets.clear()
	_selected_skill = 0
	_hp_potion_overflow = false
	_remembered_potion_missing = false


func pets() -> Array[RocoEdgeQuickPet]:
	return _pets


func set_pets(value: Array[RocoEdgeQuickPet]) -> void:
	_pets.assign(value)
	var current: Array[RocoEdgeQuickPet] = []
	for chosen: RocoEdgeQuickPet in _hp_targets:
		for pet: RocoEdgeQuickPet in _pets:
			if RocoEdgeQuickActionsRules.same_pet(chosen,pet): current.append(pet)
	_hp_targets.assign(current)


func skills() -> Array[RocoEdgeQuickSkill]:
	return _skills


func selected_pet() -> RocoEdgeQuickPet:
	return _selected_pet


func selected_pp_pet() -> RocoEdgeQuickPet:
	return _selected_pp_pet


func selected_second_pet() -> RocoEdgeQuickPet:
	return _selected_second_pet


func selected_skill() -> int:
	return _selected_skill


func hp_potion_overflow() -> bool:
	return _hp_potion_overflow


func remembered_potion_missing() -> bool:
	return _remembered_potion_missing


func select_pet(index: int) -> RocoEdgeQuickPet:
	_selected_pet = _pets[index] if index >= 0 and index < _pets.size() else null
	return _selected_pet


func select_pp_pet(index: int) -> RocoEdgeQuickPet:
	_selected_pp_pet = _pets[index] if index >= 0 and index < _pets.size() else null
	_skills.clear()
	if _selected_pp_pet != null:
		_skills.assign(_selected_pp_pet.skills())
	return _selected_pp_pet


func select_skill(index: int) -> RocoEdgeQuickSkill:
	var skill: RocoEdgeQuickSkill = _skills[index] if index >= 0 and index < _skills.size() else null
	_selected_skill = skill.id() if skill != null else 0
	return skill


func set_skill(value: int) -> void:
	_selected_skill = value


func clear_skill() -> void:
	_selected_skill = 0


func select_second(index: int, disabled: bool) -> RocoEdgeQuickPet:
	_selected_second_pet = _pets[index] if index >= 0 and index < _pets.size() and not disabled else null
	return _selected_second_pet


func set_second(pet: RocoEdgeQuickPet) -> void:
	_selected_second_pet = pet


func hp_potions() -> Array[RocoEdgeQuickHpPotion]:
	return _hp_potions


func set_hp_potions(value: Array[RocoEdgeQuickHpPotion]) -> void:
	_hp_potions.assign(value)


func set_hp_potion_flags(overflow: bool, missing: bool) -> void:
	_hp_potion_overflow = overflow
	_remembered_potion_missing = missing


## 选择器里 0 是「不使用药剂」，其余下标从 1 开始。
func potion(index: int) -> RocoEdgeQuickHpPotion:
	return _hp_potions[index - 1] if index > 0 and index <= _hp_potions.size() else null


func potion_selection_valid(index: int) -> bool:
	return index >= 0 and index <= _hp_potions.size() and not (_hp_potion_overflow and index != 0)


## Desktop HP selection is an ordered, account-local set; no target is persisted.
func hp_targets() -> Array[RocoEdgeQuickPet]: return _hp_targets.duplicate()
func hp_selected(pet: RocoEdgeQuickPet) -> bool:
	return pet != null and _hp_targets.any(func(chosen: RocoEdgeQuickPet) -> bool: return RocoEdgeQuickActionsRules.same_pet(chosen,pet))
func toggle_hp_target(index: int) -> void:
	if index < 0 or index >= _pets.size(): return
	var pet := _pets[index]
	for i: int in range(_hp_targets.size()):
		if RocoEdgeQuickActionsRules.same_pet(_hp_targets[i],pet):
			_hp_targets.remove_at(i)
			return
	_hp_targets.append(pet)
func clear_hp_targets() -> void: _hp_targets.clear()
