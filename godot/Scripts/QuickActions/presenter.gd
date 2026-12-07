extends RefCounted
class_name RocoEdgeQuickActionsPresenter


## 快捷操作的绘制层：它把宠物、技能、药剂、地图和动作可用性写进场景里已有的控件，
## 只报告自己恢复了哪个选项。选中记录、宿主调用和写入顺序仍由窗口持有。
var _view: RocoEdgeQuickActionsSceneBindings
var catalog: RocoEdgeOfficialCatalog


class PotionChoice:
	var selected: int
	var overflow: bool
	var missing: bool

	func _init(choice: int, is_overflow: bool, is_missing: bool) -> void:
		selected = choice
		overflow = is_overflow
		missing = is_missing


## 动作区的可交互状态。协调器从宿主、战斗状态和窗口状态算出这份输入，
## 绘制层只负责把结果写进控件。
class ActionState:
	var has_host := false
	var online := false
	var snapshot: RocoEdgeQuickActionsSnapshot
	var pending := false
	var combat_blocked := false
	var external_blocked := false
	var can_cancel := false
	var dashboard := false
	var hp_section := false
	var pair := false


func _init(view: RocoEdgeQuickActionsSceneBindings, official_catalog: RocoEdgeOfficialCatalog = null) -> void:
	_view = view
	catalog = official_catalog


func pet_caption(pet: RocoEdgeQuickPet) -> String:
	return RocoEdgeQuickActionsRules.pet_caption(catalog, pet)


func render_pets(pets: Array[RocoEdgeQuickPet], selected_pet: RocoEdgeQuickPet) -> int:
	var selected := 0
	for index in range(6):
		var exists := index < pets.size()
		_view.pet_choice.set_item_disabled(index, not exists)
		if exists:
			var pet := pets[index]
			_view.pet_choice.set_item_text(index, pet_caption(pet))
			if RocoEdgeQuickActionsRules.same_pet(selected_pet, pet): selected = index
		else:
			_view.pet_choice.set_item_text(index, "空位")
	_view.pet_choice.select(selected)
	return selected


func render_skills(skills: Array[RocoEdgeQuickSkill], previous_pet: RocoEdgeQuickPet,
		selected_pet: RocoEdgeQuickPet, selected_skill: int) -> int:
	var selected := 0
	for slot in range(4):
		var exists := slot < skills.size()
		_view.skill_choice.set_item_disabled(slot, not exists)
		if exists:
			var skill := skills[slot]
			_view.skill_choice.set_item_text(slot, RocoEdgeQuickActionsRules.skill_caption(catalog, skill))
			if RocoEdgeQuickActionsRules.same_pet(previous_pet, selected_pet) and skill.id() == selected_skill:
				selected = slot
		else:
			_view.skill_choice.set_item_text(slot, "无技能")
	_view.skill_choice.select(selected)
	return selected


func render_hp_second_pets(pets: Array[RocoEdgeQuickPet], selected_pet: RocoEdgeQuickPet,
		previous: RocoEdgeQuickPet) -> int:
	var selected := -1
	for slot in range(6):
		var exists := slot < pets.size()
		var pet: RocoEdgeQuickPet = pets[slot] if exists else null
		var enabled := exists and pet.hp() > 0 and not RocoEdgeQuickActionsRules.same_pet(pet, selected_pet)
		_view.hp_second_choice.set_item_disabled(slot, not enabled)
		_view.hp_second_choice.set_item_text(slot, pet_caption(pet) if exists else "空位")
		if enabled and (selected < 0 or RocoEdgeQuickActionsRules.same_pet(pet, previous)):
			selected = slot
	_view.hp_second_choice.select(selected)
	return selected


func render_hp_potions(potions: Array[RocoEdgeQuickHpPotion], preferred_id: int) -> PotionChoice:
	var overflow := potions.size() >= _view.hp_potion_capacity
	_view.hp_potion_choice.item_count = 1 if overflow else potions.size() + 1
	var selected := 0
	for index in range(1, _view.hp_potion_choice.item_count):
		var potion := potions[index - 1]
		_view.hp_potion_choice.set_item_text(index, "%s[%s] | %d" % [
			potion.display_name(),
			RocoEdgeQuickActionsRules.hp_recovery_label(potion.description()),
			potion.count(),
		])
		_view.hp_potion_choice.get_popup().set_item_tooltip(index, potion.description())
		if potion.id() == preferred_id: selected = index
	var missing := preferred_id > 0 and selected == 0
	_view.hp_potion_choice.set_item_text(0, "上次药剂无库存，请重新选择" if missing else "不使用药剂")
	_view.hp_potion_choice.select(selected)
	return PotionChoice.new(selected, overflow, missing)


## Fills the authored map selector from the snapshot and reports whether it did not fit.
func render_scenes(scenes: Array[RocoEdgeQuickScene]) -> bool:
	var overflow := scenes.size() >= _view.scene_capacity
	_view.scene_choice.item_count = 1 if overflow else scenes.size() + 1
	for index in range(1, _view.scene_choice.item_count):
		var scene := scenes[index - 1]
		_view.scene_choice.set_item_id(index, scene.id())
		_view.scene_choice.set_item_text(index, RocoEdgeQuickActionsRules.scene_caption(scene))
	return overflow


func sync_scene_label(scenes: Array[RocoEdgeQuickScene], chosen: int, current: int, overflow: bool) -> void:
	var selected := 0
	var target_name := "未收录名称，按编号提交"
	var current_name := "未收录名称"
	for index in range(scenes.size()):
		var scene := scenes[index]
		if scene.id() == chosen:
			target_name = scene.display_name()
			if not overflow: selected = index + 1
		if scene.id() == current: current_name = scene.display_name()
	_view.scene_choice.select(selected)
	_view.scene_name.text = "当前：%d · %s\n目标：%d · %s" % [current, current_name, chosen, target_name]


## 仪表盘的 PP 宠物选择：恢复保存的宠物，保存项不存在时回落到当前选择。
func render_pp_pets(pets: Array[RocoEdgeQuickPet], saved: RocoEdgePpSelection,
		selected_pp_pet: RocoEdgeQuickPet) -> int:
	var selected := -1
	for index in range(6):
		var exists := index < pets.size()
		_view.pp_pet_choice.set_item_disabled(index, not exists)
		_view.pp_pet_choice.set_item_text(index, pet_caption(pets[index]) if exists else "空位")
		if exists:
			if saved != null and saved.spirit_id() == pets[index].id() and saved.caught_time() == pets[index].caught_time(): selected = index
			elif saved == null and (selected < 0 or RocoEdgeQuickActionsRules.same_pet(pets[index], selected_pp_pet)): selected = index
	_view.pp_pet_choice.select(selected)
	return selected


## 恢复保存的技能：找到就选中并返回下标；找不到则清空技能选择与 PP 上限。
func render_saved_skill(skills: Array[RocoEdgeQuickSkill], saved: RocoEdgePpSelection) -> int:
	var index := -1
	for slot in range(skills.size()):
		if skills[slot].id() == saved.skill_id(): index = slot
	if index >= 0:
		_view.skill_choice.select(index)
		return index
	_view.skill_choice.select(-1)
	_view.target_pp.max_value = 0
	return -1


## Dashboard map search: a numeric query selects that id directly, anything else filters by prefix.
func filter_maps(scenes: Array[RocoEdgeQuickScene], text: String) -> void:
	var query := RocoEdgeQuickActionsRules.scene_query(text)
	var matches: Array[RocoEdgeQuickScene] = []
	for scene in scenes:
		if query.is_empty() or str(scene.id()).begins_with(query): matches.append(scene)
	_view.scene_choice.item_count = matches.size() + 1
	_view.scene_choice.set_item_text(0, "选择地图" if query.is_empty() else "输入编号：" + query)
	var direct := int(query) if not query.is_empty() and RocoEdgeQuickActionsRules.scene_id_in_range(int(query)) else 0
	_view.scene_choice.set_item_id(0, direct)
	var selected := 0
	for index in range(matches.size()):
		_view.scene_choice.set_item_text(index + 1, RocoEdgeQuickActionsRules.scene_caption(matches[index]))
		_view.scene_choice.set_item_id(index + 1, matches[index].id())
		if matches[index].id() == (direct if direct > 0 else int(_view.scene_id.value)): selected = index + 1
	_view.scene_choice.select(selected)
	if direct > 0: _view.scene_id.set_value_no_signal(direct)


## Dashboard caption. A focused field or a typed numeric query is left alone.
func set_map_caption(scenes: Array[RocoEdgeQuickScene], force := false) -> void:
	if not force and (_view.map_search.has_focus() or _view.map_search.text.is_valid_int()): return
	var chosen := int(_view.scene_id.value)
	var caption := str(chosen)
	for scene in scenes:
		if scene.id() == chosen: caption = RocoEdgeQuickActionsRules.scene_caption(scene)
	_view.map_search.set_text(caption)


## 动作区的可用性：控件状态全部由这里决定，协调器只提交宿主与窗口的输入。
func render_actions(state: ActionState, maintenance: RocoEdgeQuickActionsMaintenance,
		navigation: RocoEdgeQuickActionsNavigation, multi_hp := false) -> void:
	var available := not state.external_blocked and state.online and state.snapshot != null \
		and not state.pending and not state.combat_blocked and not state.snapshot.busy()
	_view.theatre.disabled = not available
	# Navigation retires the current session, including busy or disconnected
	# sessions. It does not require a maintenance/pet snapshot or an action window.
	for control: Button in [_view.switch_server, _view.relogin]:
		control.disabled = state.external_blocked or not state.has_host
	var pets := maintenance.pets()
	var skills := maintenance.skills()
	_view.pet_choice.disabled = not available or pets.is_empty()
	_view.skill_choice.disabled = not available or skills.is_empty()
	if _view.cancel_maintenance != null:
		_view.cancel_maintenance.disabled = state.external_blocked or not state.has_host or state.pending or not state.can_cancel
	_view.recovery.disabled = state.external_blocked or not state.online or state.pending or state.combat_blocked or state.snapshot == null or state.snapshot.busy()
	_view.recovery_method.disabled = _view.recovery.disabled
	_view.target_pp.editable = available
	_view.scene_id.editable = available
	_view.scene_choice.disabled = not available or navigation.scene_overflow() or navigation.scenes().is_empty()
	_view.map_go.disabled = not available
	_view.theatre.text = "剧院免时" if state.dashboard else ("退出大剧院 → 王国城堡（13）" if state.snapshot != null and state.snapshot.in_theatre() else "进入大剧院（144）")
	if _view.store_all != null: _view.store_all.disabled = not available or pets.is_empty()
	if _view.recover_all != null: _view.recover_all.disabled = not available or pets.is_empty()
	if state.dashboard:
		_view.pp_pet_choice.disabled = not available or pets.is_empty()
		_view.map_search.editable = available
		_view.hp_requirement.visible = state.hp_section and not state.pair
	_view.runtime_logs.disabled = state.external_blocked
	# Device-local replay needs no account, connection or combat snapshot; only an
	# exclusive modal layer owns input ahead of it.
	if _view.local_replay != null: _view.local_replay.disabled = state.external_blocked
	var skill_index := _view.skill_choice.selected
	var pp := skills[skill_index].pp() if skill_index >= 0 and skill_index < skills.size() else 0
	var pp_pet := maintenance.selected_pp_pet()
	var ready := available and pp_pet != null and pp_pet.hp() > 0 and maintenance.selected_skill() > 0
	_view.hp_potion_choice.disabled = not available or maintenance.hp_potion_overflow()
	_view.hp_second_pet_label.visible = state.hp_section and state.pair and not state.dashboard
	_view.hp_second_choice.visible = state.hp_section and state.pair
	_view.hp_potion_choice.visible = state.hp_section
	_view.hp_mode.disabled = not available
	_view.hp_second_choice.disabled = not available
	var living := maintenance.living_count()
	var required := 3 if state.pair else 2
	var potion_index := _view.hp_potion_choice.selected
	var potion_ready := maintenance.potion_ready(potion_index, state.pair)
	_view.hp_potion_choice.tooltip_text = "压血后，每只目标使用 1 瓶所选药剂"
	var already_zero := maintenance.hp_targets_already_zero(state.pair)
	_view.hp_button.disabled = not available or not maintenance.targets_ready(state.pair) or (not already_zero and living < required) or maintenance.remembered_potion_missing() or not potion_ready
	_view.hp_button.text = "开始双宠压血" if state.pair else "开始压血"
	if not potion_ready:
		_view.hp_button.tooltip_text = "所选药剂库存不足，每只目标需要 1 瓶"
	elif already_zero:
		_view.hp_button.tooltip_text = "目标已为 0 HP，跳过战斗并使用所选药剂" if potion_index > 0 else "目标已为 0 HP，无需操作"
	else:
		_view.hp_button.tooltip_text = "背包至少需要 %d 只存活宠物，其中 1 只用于逃跑" % required
	if multi_hp:
		var targets := maintenance.hp_targets()
		var problem := maintenance.multi_hp_problem(potion_index)
		_view.hp_button.disabled = not available or not problem.is_empty()
		_view.hp_button.text = "开始压血 · %d 只" % targets.size() if not targets.is_empty() else "开始压血"
		_view.hp_button.tooltip_text = problem
	_view.pp_button.disabled = not ready or pp <= int(_view.target_pp.value)
