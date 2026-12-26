extends Control
class_name RocoEdgeDesktopStatePreparation

signal appearance_requested
signal hp_pet_selected(index: int)
signal hp_clear_requested
signal pp_pet_selected(index: int)
signal skill_selected(index: int)
signal potion_selected(index: int)
signal pp_value_changed(value: int)
signal manage_presets_requested
signal hp_requested
signal pp_requested
signal feedback_changed(message: String)
signal modal_changed

enum Page { HP, PP, PRESETS, BATTLE_PREPARATION }
var _view: RocoEdgeQuickActionsSceneBindings
var _maintenance: RocoEdgeQuickActionsMaintenance
var _catalog: RocoEdgeOfficialCatalog
var _use_potion := false
var _page := Page.HP
var _state_page := Page.HP
var _potion_page := 0
var _hp_pets: Array[RocoEdgeMobileQuickChoice] = []
var _pp_pets: Array[RocoEdgeMobileQuickChoice] = []
var _skills: Array[RocoEdgeMobileQuickChoice] = []
var _potions: Array[RocoEdgeMobileQuickChoice] = []
var _pp_quicks: Array[RocoEdgeDesktopPreparationButton] = []
@onready var _hp: Control = $Columns/Hp
@onready var _pp: Control = $Columns/Pp
@onready var _number: LineEdit = $Columns/Pp/Options/Number
@onready var _battle_preparation: RocoEdgeDesktopBattlePreparation = $Columns/BattlePreparation
@onready var _presets: RocoEdgeDesktopStatePresets = $Columns/Presets

func _ready() -> void:
	for i: int in range(3):
		(get_node("Tabs/Tab%d" % i) as Button).pressed.connect(_show_page.bind(i))
	for i: int in range(6):
		var hp := _hp.get_node("Pets/Pet%d" % i) as RocoEdgeMobileQuickChoice
		var pp := _pp.get_node("Pets/Pet%d" % i) as RocoEdgeMobileQuickChoice
		hp.activated.connect(_choose_hp.bind(i))
		pp.activated.connect(func() -> void: pp_pet_selected.emit(i))
		_hp_pets.append(hp)
		_pp_pets.append(pp)
	for i: int in range(4):
		var skill := _pp.get_node("Skills/Skill%d" % i) as RocoEdgeMobileQuickChoice
		skill.activated.connect(func() -> void: skill_selected.emit(i))
		_skills.append(skill)
		var potion := _hp.get_node("Options/Potions/Potion%d" % i) as RocoEdgeMobileQuickChoice
		potion.activated.connect(_choose_potion.bind(i))
		_potions.append(potion)
	for i: int in range(3):
		var quick := _pp.get_node("Options/Quick%d" % i) as RocoEdgeDesktopPreparationButton
		quick.pressed.connect(_set_pp.bind(i))
		_pp_quicks.append(quick)
	$Columns/Hp/Header/Clear.pressed.connect(hp_clear_requested.emit)
	(_hp.get_node("Options/UsePotion") as RocoEdgeMobileQuickSwitch).toggled.connect(_toggle_potion)
	$Columns/Hp/Options/Potions/Previous.pressed.connect(_turn_potions.bind(-1))
	$Columns/Hp/Options/Potions/Next.pressed.connect(_turn_potions.bind(1))
	_number.text_changed.connect(_edit_pp)
	_number.focus_exited.connect(refresh)
	$Columns/Pp/Options/Decrease.pressed.connect(_step.bind(-1))
	$Columns/Pp/Options/Increase.pressed.connect(_step.bind(1))
	$Columns/Hp/Options/Execute.pressed.connect(func() -> void: hp_requested.emit())
	$Columns/Pp/Options/Execute.pressed.connect(func() -> void: pp_requested.emit())
	_presets.appearance_requested.connect(appearance_requested.emit)
	_presets.modal_changed.connect(modal_changed.emit)
	_presets.set_battle_preparation(_battle_preparation)
	_battle_preparation.manage_requested.connect(manage_presets_requested.emit)
	_presets.feedback_changed.connect(feedback_changed.emit)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree(): _presets.close_dialogs())

func set_appearance(value: Theme, dark: bool) -> void:
	theme = value
	_presets.set_appearance(value,dark)
	_battle_preparation.theme = value

func bind_host(host: Variant) -> void:
	_presets.bind(host)

func configure(view: RocoEdgeQuickActionsSceneBindings, maintenance: RocoEdgeQuickActionsMaintenance, catalog: RocoEdgeOfficialCatalog) -> void:
	_view = view
	_maintenance = maintenance
	_catalog = catalog
	_presets.configure(maintenance.pets(),maintenance.hp_potions(),catalog)

func reset_state() -> void:
	_reset_transient()
	if is_node_ready(): _presets.reset_state()


## Account switching retires roster-bound input and the unsaved preset draft,
## but the preset library itself is local and shared, so it stays loaded.
func reset_for_account_change() -> void:
	_reset_transient()
	if is_node_ready(): _presets.reset_for_account_change()


func _reset_transient() -> void:
	_use_potion = false
	_page = Page.HP
	_state_page = Page.HP
	_potion_page = 0
	retire_input()

func _show_page(page: int) -> void:
	retire_input()
	_page = page
	if page != Page.BATTLE_PREPARATION: _state_page = page as Page
	refresh()

func show_presets() -> void: _show_page(Page.PRESETS)
func show_state() -> void: _show_page(_state_page)
func show_battle_preparation() -> void: _show_page(Page.BATTLE_PREPARATION)

func refresh() -> void:
	if _view == null or not is_node_ready(): return
	for i: int in range(3): (get_node("Tabs/Tab%d" % i) as RocoEdgeDesktopPreparationButton).show_state(true,i == _page)
	$Tabs.visible = _page != Page.BATTLE_PREPARATION
	_battle_preparation.visible = _page == Page.BATTLE_PREPARATION
	_hp.visible = _page == Page.HP
	_pp.visible = _page == Page.PP
	_presets.visible = _page == Page.PRESETS
	_presets.refresh()
	var targets := _maintenance.hp_targets()
	(_hp.get_node("Header/Count") as Label).text = "已选 %d 只" % targets.size()
	(_hp.get_node("Header/Clear") as Button).disabled = _view.hp_mode.disabled or targets.is_empty()
	var pets := _maintenance.pets()
	for i: int in range(6):
		var pet: RocoEdgeQuickPet = pets[i] if i < pets.size() else null
		var key := StringName("%d:%d" % [pet.id(),pet.caught_time()]) if pet != null else &""
		var title := RocoEdgeQuickActionsRules.pet_caption(_catalog,pet) if pet != null else "空位"
		var hp_order := _hp_order(targets,pet)
		var detail := ("#%d · HP %d/%d" % [hp_order,pet.hp(),pet.max_hp()] if hp_order > 0 else "HP %d/%d" % [pet.hp(),pet.max_hp()]) if pet != null else ""
		_hp_pets[i].show_choice(key,title,detail,hp_order > 0,pet != null and not _view.pet_choice.disabled)
		_pp_pets[i].show_choice(key,title,"",RocoEdgeQuickActionsRules.same_pet(pet,_maintenance.selected_pp_pet()),pet != null and not _view.pp_pet_choice.disabled and not _view.pp_pet_choice.is_item_disabled(i))
	var skills := _maintenance.skills()
	var active_skill: RocoEdgeQuickSkill = null
	for i: int in range(4):
		var skill: RocoEdgeQuickSkill = skills[i] if i < skills.size() else null
		var picked := skill != null and skill.id() == _maintenance.selected_skill()
		if picked: active_skill = skill
		_skills[i].show_choice(StringName(str(skill.id())) if skill != null else &"",RocoEdgeQuickActionsRules.skill_title(_catalog,skill) if skill != null else "无技能","PP %d" % skill.pp() if skill != null else "",picked,skill != null and not _view.skill_choice.disabled)
	if _view.hp_potion_choice.selected > 0 or _maintenance.remembered_potion_missing():
		if not _use_potion and _view.hp_potion_choice.selected > 0: _potion_page = floori((_view.hp_potion_choice.selected-1)/4.0)
		_use_potion = true
	(_hp.get_node("Options/UsePotion") as RocoEdgeMobileQuickSwitch).show_value(_use_potion,not _view.hp_mode.disabled)
	_hp.get_node("Options/Potions").visible = _use_potion
	_hp.get_node("Options/MedicineHint").visible = not _use_potion
	_hp.get_node("Options/PlanBox").visible = not _use_potion
	_refresh_potions()
	var plan_items := PackedStringArray()
	var order := PackedStringArray()
	for idx: int in range(targets.size()):
		var target := targets[idx]
		order.append(str(target.position()))
		plan_items.append("%d. %s (HP %d/%d)" % [idx+1,RocoEdgeQuickActionsRules.pet_caption(_catalog,target),target.hp(),target.max_hp()])
	var plan_title := _hp.get_node("Options/PlanBox/PlanTitle") as Label
	var plan_body := _hp.get_node("Options/PlanBox/PlanBody") as Label
	if targets.is_empty():
		plan_title.text = "当前压血计划 · 未选择目标"
		plan_body.text = "请从左侧点选压血宠物（支持多选，按点选顺序依次换宠）。\n压至 0 HP 后将自动恢复原有站位。"
	else:
		plan_title.text = "当前压血计划 · 共 %d 只（按顺序换宠）" % targets.size()
		plan_body.text = "  →  ".join(plan_items) + "\n完成后自动恢复原站位"
	var summary := "请点选本次压血目标" if targets.is_empty() else "换宠顺序：" + " → ".join(order)
	(_hp.get_node("Options/Summary") as Label).text = summary
	var hp_available := not _view.hp_button.disabled and not (_use_potion and _view.hp_potion_choice.selected <= 0)
	(_hp.get_node("Options/Execute") as RocoEdgeDesktopPreparationButton).show_action(_view.hp_button.text,hp_available)
	_number.editable = _view.target_pp.editable
	if not _number.has_focus(): _number.text = str(int(_view.target_pp.value))
	($Columns/Pp/Options/Decrease as RocoEdgeDesktopPreparationButton).show_state(_number.editable)
	($Columns/Pp/Options/Increase as RocoEdgeDesktopPreparationButton).show_state(_number.editable)
	($Columns/Pp/Hint as Label).text = _view.pp_button.tooltip_text
	$Columns/Pp/Hint.visible = _view.pp_button.disabled
	$Columns/Pp/Caption.visible = not _view.pp_button.disabled
	var skill_status := _pp.get_node("SkillStatus") as Label
	if active_skill != null:
		skill_status.text = "%s · 当前 PP %d → 目标保留 %d" % [RocoEdgeQuickActionsRules.skill_title(_catalog,active_skill),active_skill.pp(),int(_view.target_pp.value)]
	else:
		skill_status.text = "请选择目标技能"
	_refresh_pp_action()
	var context := "选择宠物 → 设置用药 → 开始压血"
	if _page == Page.HP and not hp_available: context = "请选择本次使用的药剂" if _use_potion and _view.hp_potion_choice.selected <= 0 else _view.hp_button.tooltip_text
	elif _page == Page.PP: context = "选择宠物 → 选择技能 → 设置保留 PP"
	elif _page == Page.PRESETS: context = ""
	if _page == Page.HP and hp_available and _use_potion:
		var selected_potion := _view.hp_potion_choice.selected-1
		var potions := _maintenance.hp_potions()
		if selected_potion >= 0 and selected_potion < potions.size(): context = "当前药剂：%s · 每个目标使用一瓶" % potions[selected_potion].display_name()
	($Context as Label).text = context
	$Context.hide()
	if not hp_available: (_hp.get_node("Options/Summary") as Label).text = context

func _refresh_potions() -> void:
	var potions := _maintenance.hp_potions()
	var pages := maxi(1,ceili(potions.size()/4.0))
	_potion_page = clampi(_potion_page,0,pages-1)
	for i: int in range(4):
		var index := _potion_page*4+i
		var potion: RocoEdgeQuickHpPotion = potions[index] if index < potions.size() else null
		_potions[i].show_choice(StringName(str(potion.id())) if potion != null else &"",potion.display_name() if potion != null else "无药剂","+%s HP · %d" % [RocoEdgeQuickActionsRules.hp_recovery_label(potion.description()),potion.count()] if potion != null else "",index+1 == _view.hp_potion_choice.selected,potion != null and not _view.hp_potion_choice.disabled)
	($Columns/Hp/Options/Potions/Page as Label).text = "%d / %d" % [_potion_page+1,pages]
	($Columns/Hp/Options/Potions/Previous as Button).disabled = _potion_page == 0
	($Columns/Hp/Options/Potions/Next as Button).disabled = _potion_page+1 >= pages

func _refresh_pp_action() -> void:
	var max_pp := int(_view.target_pp.max_value)
	var valid := _number.text.is_valid_int() and int(_number.text) >= 0 and int(_number.text) <= max_pp
	var current := int(_number.text) if valid else -1
	for i: int in range(_pp_quicks.size()):
		_pp_quicks[i].show_state(_number.editable and i <= max_pp,valid and current == i)
	($Columns/Pp/Options/Execute as RocoEdgeDesktopPreparationButton).show_action("开始压 PP",not _view.pp_button.disabled and valid)

func _hp_order(targets: Array[RocoEdgeQuickPet], pet: RocoEdgeQuickPet) -> int:
	if pet == null: return 0
	for i: int in range(targets.size()):
		if RocoEdgeQuickActionsRules.same_pet(targets[i],pet): return i+1
	return 0

func _choose_hp(index: int) -> void: hp_pet_selected.emit(index)
func _choose_potion(index: int) -> void: potion_selected.emit(_potion_page*4+index+1)
func _turn_potions(delta: int) -> void:
	_potion_page += delta
	_refresh_potions()
func _toggle_potion(value: bool) -> void:
	_use_potion = value
	if value and _view.hp_potion_choice.selected > 0: _potion_page = floori((_view.hp_potion_choice.selected-1)/4.0)
	if not value: potion_selected.emit(0)
	refresh()
func _set_pp(value: int) -> void:
	var clamped := clampi(value,0,int(_view.target_pp.max_value))
	_number.text = str(clamped)
	pp_value_changed.emit(clamped)
func _step(delta: int) -> void:
	_set_pp(int(_view.target_pp.value)+delta)
func _edit_pp(text: String) -> void:
	if text.is_valid_int() and int(text)>=0 and int(text)<=int(_view.target_pp.max_value): pp_value_changed.emit(int(text))
	_refresh_pp_action()
func retire_input() -> void:
	for choices: Array[RocoEdgeMobileQuickChoice] in [_hp_pets,_pp_pets,_skills,_potions]:
		for choice: RocoEdgeMobileQuickChoice in choices: choice.retire()
	if is_node_ready(): _battle_preparation.retire_input()
func close_dialogs() -> void:
	if is_node_ready(): _presets.close_dialogs()
func blocks_input() -> bool: return _presets.dialog_is_open()
