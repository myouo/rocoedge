extends VBoxContainer
class_name RocoEdgeMobileQuickActions

enum Module { RECOVERY, HP, PP, MAP, MORE, PRESETS, PREPARATION }
enum InspectorAction { SHOW_BOTH, SHOW_OWN, SHOW_RIVAL, TOGGLE }
signal hp_pet_selected(index: int)
signal pp_pet_selected(index: int)
signal hp_clear_requested
signal appearance_requested
signal inspector_requested(action: InspectorAction)
signal settings_requested
signal close_requested
signal modal_changed
signal feedback_changed(message: String)
signal skill_selected(index: int)
signal potion_selected(index: int)
signal pp_value_changed(value: int)
signal recovery_toggled(value: bool)
signal recovery_method_selected(index: int)
signal map_selected(id: int)
signal hp_requested
signal pp_requested
signal store_requested
signal recover_requested
signal jump_requested
signal theatre_requested
signal logs_requested
signal local_replay_requested
signal background_requested
signal music_requested
signal music_mute_toggled(value: bool)
signal switch_server_requested
signal relogin_requested
signal cancel_requested

const PAGE_NAMES: Array[String] = ["Recovery", "Hp", "Pp", "Map", "More", "Presets", "Preparation"]
const NAV_NAMES: Array[String] = ["Recovery","State","Preparation","Map","More"]
const STATE_MODULES: Array[int] = [Module.HP,Module.PP,Module.PRESETS]
const PAGE_SIZE := 8
var _module := Module.HP
var _state_module := Module.HP
var _use_potion := false
var _potion_page := 0
var _map_page := 0
var _rendering := false
var _matches: Array[RocoEdgeQuickScene] = []
var _view: RocoEdgeQuickActionsSceneBindings
var _maintenance: RocoEdgeQuickActionsMaintenance
var _navigation: RocoEdgeQuickActionsNavigation
var _catalog: RocoEdgeOfficialCatalog
var _state: RocoEdgeQuickActionsPresenter.ActionState
var _modules: Array[Button] = []
var _pages: Array[Control] = []
var _hp_pets: Array[RocoEdgeMobileQuickChoice] = []
var _pp_pets: Array[RocoEdgeMobileQuickChoice] = []
var _skills: Array[RocoEdgeMobileQuickChoice] = []
var _potions: Array[RocoEdgeMobileQuickChoice] = []
var _maps: Array[RocoEdgeMobileQuickChoice] = []
@onready var _presets: RocoEdgeDesktopStatePresets = $Scroll/Body/Presets
@onready var _preparation: RocoEdgeDesktopBattlePreparation = $Scroll/Body/Preparation
@onready var _scroll: ScrollContainer = $Scroll
@onready var _hp: VBoxContainer = $Scroll/Body/Hp
@onready var _pp: VBoxContainer = $Scroll/Body/Pp
@onready var _map: VBoxContainer = $Scroll/Body/Map
@onready var _recovery: VBoxContainer = $Scroll/Body/Recovery
@onready var _execute: Button = $Footer/Execute
@onready var _cancel: Button = $Footer/Cancel
@onready var _hint: Label = $Footer/Hint
@onready var _status: Label = $Scroll/Body/Status

func _ready() -> void:
	for i: int in range(NAV_NAMES.size()):
		var button := $Modules.get_node(NAV_NAMES[i]) as Button
		button.pressed.connect(_select_top_module.bind(i))
		_modules.append(button)
	var close_btn := $Modules.get_node_or_null("Close") as Button
	if close_btn != null:
		close_btn.pressed.connect(close_requested.emit)
	for page: String in PAGE_NAMES: _pages.append($Scroll/Body.get_node(page) as Control)
	for i: int in range(3): ($StateTabs.get_node(["Hp","Pp","Presets"][i]) as Button).pressed.connect(select_module.bind(STATE_MODULES[i]))
	_presets.set_battle_preparation(_preparation)
	_presets.appearance_requested.connect(appearance_requested.emit)
	_presets.modal_changed.connect(modal_changed.emit)
	_presets.feedback_changed.connect(feedback_changed.emit)
	_presets.run_state_changed.connect(_on_preset_state_changed)
	_preparation.manage_requested.connect(select_module.bind(Module.PRESETS))
	$Scroll/Body/More/QuickRow/Appearance.pressed.connect(appearance_requested.emit)
	$Scroll/Body/More/Settings.pressed.connect(settings_requested.emit)
	$Scroll/Body/More/ScopeRow/Both.pressed.connect(inspector_requested.emit.bind(InspectorAction.SHOW_BOTH))
	$Scroll/Body/More/ScopeRow/Own.pressed.connect(inspector_requested.emit.bind(InspectorAction.SHOW_OWN))
	$Scroll/Body/More/ScopeRow/Rival.pressed.connect(inspector_requested.emit.bind(InspectorAction.SHOW_RIVAL))
	$Scroll/Body/More/ScopeRow/Toggle.pressed.connect(inspector_requested.emit.bind(InspectorAction.TOGGLE))
	$Scroll/Body/Hp/Selection/Clear.pressed.connect(hp_clear_requested.emit)
	for i in range(6):
		var hp := _hp.get_node("Pets/Pet%d" % i) as RocoEdgeMobileQuickChoice
		var pp := _pp.get_node("Pets/Pet%d" % i) as RocoEdgeMobileQuickChoice
		hp.activated.connect(_choose_hp.bind(i))
		pp.activated.connect(_pp_pet.bind(i))
		_hp_pets.append(hp)
		_pp_pets.append(pp)
	for i in range(4):
		var button := _pp.get_node("Skills/Skill%d" % i) as RocoEdgeMobileQuickChoice
		button.activated.connect(_skill.bind(i))
		_skills.append(button)
		(_recovery.get_node("Methods/Method%d" % i) as Button).pressed.connect(_recovery_method.bind(i))
	for i in range(PAGE_SIZE):
		var potion := _hp.get_node("Potions/Potion%d" % i) as RocoEdgeMobileQuickChoice
		potion.activated.connect(_potion.bind(i))
		_potions.append(potion)
		var place := _map.get_node("Scene%d" % i) as RocoEdgeMobileQuickChoice
		place.activated.connect(_choose_map.bind(i))
		_maps.append(place)
	(_hp.get_node("UsePotion") as RocoEdgeMobileQuickSwitch).toggled.connect(_toggle_potion)
	(_recovery.get_node("Automatic") as RocoEdgeMobileQuickSwitch).toggled.connect(func(value: bool) -> void:
		if not _rendering: recovery_toggled.emit(value))
	(_pp.get_node("Value/Number") as LineEdit).text_changed.connect(_edit_pp)
	(_pp.get_node("Value/Number") as LineEdit).focus_exited.connect(_refresh)
	(_pp.get_node("Value/Decrease") as Button).pressed.connect(_step_pp.bind(-1))
	(_pp.get_node("Value/Increase") as Button).pressed.connect(_step_pp.bind(1))
	(_map.get_node("Search") as LineEdit).text_changed.connect(_filter_maps)
	(_map.get_node("Manual") as LineEdit).text_changed.connect(_edit_map_id)
	(_map.get_node("Theatre") as Button).pressed.connect(func() -> void: theatre_requested.emit())
	(_hp.get_node("Potions/Pages/Previous") as Button).pressed.connect(_page_potions.bind(-1))
	(_hp.get_node("Potions/Pages/Next") as Button).pressed.connect(_page_potions.bind(1))
	(_map.get_node("Pages/Previous") as Button).pressed.connect(_page_maps.bind(-1))
	(_map.get_node("Pages/Next") as Button).pressed.connect(_page_maps.bind(1))
	$Scroll/Body/More/LocalReplay.pressed.connect(func() -> void: local_replay_requested.emit())
	$Scroll/Body/More/StoreAll.pressed.connect(func() -> void: store_requested.emit())
	$Scroll/Body/More/QuickRow/Logs.pressed.connect(func() -> void: logs_requested.emit())
	$Scroll/Body/More/SessionRow/SwitchServer.pressed.connect(func() -> void: switch_server_requested.emit())
	$Scroll/Body/More/SessionRow/Relogin.pressed.connect(func() -> void: relogin_requested.emit())
	_execute.pressed.connect(_execute_current)
	_cancel.pressed.connect(func() -> void: cancel_requested.emit())
	select_module(Module.HP)

func bind_host(host: Variant) -> void: _presets.bind(host)
func blocks_input() -> bool: return _presets.dialog_is_open()
func close_dialogs() -> void: _presets.close_dialogs()
func set_inspector_hidden(hidden: bool) -> void:
	$Scroll/Body/More/ScopeRow/Toggle.text = "恢复透视" if hidden else "关闭透视"


func set_appearance(value: Theme, dark: bool) -> void:
	theme = value
	_presets.set_appearance(value,dark)
	_preparation.theme = value
	$Scroll/Body/More/QuickRow/Appearance.text = "切为亮色" if dark else "切为深色"
func set_metrics(viewport: Rect2, scale: Vector2) -> void: _presets.set_mobile_metrics(viewport,scale)
func retire_input() -> void:
	for choices: Array[RocoEdgeMobileQuickChoice] in [_hp_pets,_pp_pets,_skills,_potions,_maps]:
		for choice: RocoEdgeMobileQuickChoice in choices: choice.retire()

func configure(view: RocoEdgeQuickActionsSceneBindings, maintenance: RocoEdgeQuickActionsMaintenance,
		navigation: RocoEdgeQuickActionsNavigation, catalog: RocoEdgeOfficialCatalog) -> void:
	_view = view
	_maintenance = maintenance
	_navigation = navigation
	_catalog = catalog
	_presets.configure(maintenance.pets(),maintenance.hp_potions(),catalog)

func reset_state() -> void:
	_reset_transient()
	_presets.reset_state()


## Account switching keeps the local shared preset library; only the outgoing
## account's roster-bound choices and unsaved draft are retired.
func reset_for_account_change() -> void:
	_reset_transient()
	_presets.reset_for_account_change()


func _reset_transient() -> void:
	_state_module = Module.HP
	_use_potion = false
	_potion_page = 0
	_map_page = 0
	_matches.clear()
	for choices: Array[RocoEdgeMobileQuickChoice] in [_hp_pets, _pp_pets, _skills, _potions, _maps]:
		for choice in choices: choice.retire()
	(_map.get_node("Search") as LineEdit).text = ""
	(_map.get_node("Manual") as LineEdit).text = ""
	select_module(Module.HP)

func selected_module() -> Module:
	return _module

func focus_module() -> void:
	_modules[_top_index()].grab_focus()

func _top_index() -> int:
	return 0 if _module==Module.RECOVERY else 1 if _module in STATE_MODULES else 2 if _module==Module.PREPARATION else 3 if _module==Module.MAP else 4
func _select_top_module(index: int) -> void:
	select_module(Module.RECOVERY if index==0 else _state_module if index==1 else Module.PREPARATION if index==2 else Module.MAP if index==3 else Module.MORE)
func select_module(value: int) -> void:
	if value < 0 or value >= PAGE_NAMES.size():
		push_error("无效的手机工具页面")
		return
	_module = value as Module
	if value in STATE_MODULES: _state_module = value as Module
	for i: int in range(_modules.size()): _modules[i].set_pressed_no_signal(i==_top_index())
	for i: int in range(_pages.size()): _pages[i].visible = i==value
	$StateTabs.visible = value in STATE_MODULES
	for i: int in range(3): ($StateTabs.get_node(["Hp","Pp","Presets"][i]) as Button).set_pressed_no_signal(STATE_MODULES[i]==value)
	_scroll.scroll_vertical = 0
	_refresh()
	_show_execute()

func refresh(state: RocoEdgeQuickActionsPresenter.ActionState) -> void:
	_state = state
	_refresh()

func _refresh() -> void:
	if _view == null or _state == null or not is_node_ready(): return
	_rendering = true
	_status.text = _view.status.text
	_status.visible = not _status.text.is_empty()
	_show_pets()
	_show_skills()
	_show_potions()
	_show_recovery()
	_show_maps()
	_presets.refresh()
	$Scroll/Body/More/LocalReplay.disabled = _view.local_replay.disabled if _view.local_replay != null else _state.external_blocked
	$Scroll/Body/More/StoreAll.text = _view.store_all.text
	$Scroll/Body/More/StoreHint.text = _view.store_all.tooltip_text
	$Scroll/Body/More/StoreAll.disabled = _view.store_all.disabled
	$Scroll/Body/More/QuickRow/Logs.disabled = _view.runtime_logs.disabled
	$Scroll/Body/More/SessionRow/SwitchServer.disabled = _view.switch_server.disabled
	$Scroll/Body/More/SessionRow/Relogin.disabled = _view.relogin.disabled
	_cancel.visible = _state.can_cancel
	_cancel.disabled = _view.cancel_maintenance == null or _view.cancel_maintenance.disabled
	_show_execute()
	_rendering = false

func _show_pets() -> void:
	var pets := _maintenance.pets()
	(_hp.get_node("Selection/Count") as Label).text = "已选 %d 只" % _maintenance.hp_targets().size()
	(_hp.get_node("Selection/Clear") as Button).disabled = _view.pet_choice.disabled or _maintenance.hp_targets().is_empty()
	for i in range(6):
		var pet: RocoEdgeQuickPet = pets[i] if i < pets.size() else null
		var caption := RocoEdgeQuickActionsRules.pet_caption(_catalog, pet) if pet != null else "空位"
		var detail := "Lv.%d · HP %d/%d" % [pet.level(), pet.hp(), pet.max_hp()] if pet != null else ""
		var key := StringName("%d:%d" % [pet.id(), pet.caught_time()]) if pet != null else &""
		_hp_pets[i].show_choice(key,caption,detail,_maintenance.hp_selected(pet),pet != null and not _view.pet_choice.disabled)
		_pp_pets[i].show_choice(key, caption, detail, RocoEdgeQuickActionsRules.same_pet(pet, _maintenance.selected_pp_pet()), pet != null and _view.pp_pet_choice != null and not _view.pp_pet_choice.disabled and not _view.pp_pet_choice.is_item_disabled(i))

func _show_skills() -> void:
	var skills := _maintenance.skills()
	for i in range(4):
		var skill: RocoEdgeQuickSkill = skills[i] if i < skills.size() else null
		var caption := RocoEdgeQuickActionsRules.skill_title(_catalog, skill) if skill != null else "无技能"
		var key := StringName(str(skill.id())) if skill != null else &""
		_skills[i].show_choice(key, caption, "当前 PP %d" % skill.pp() if skill != null else "", skill != null and skill.id() == _maintenance.selected_skill(), skill != null and not _view.skill_choice.disabled)
	var number := _pp.get_node("Value/Number") as LineEdit
	number.editable = _view.target_pp.editable
	if not number.has_focus(): number.text = str(int(_view.target_pp.value))
	(_pp.get_node("Value/Decrease") as Button).disabled = not number.editable or _view.target_pp.value <= 0
	(_pp.get_node("Value/Increase") as Button).disabled = not number.editable or _view.target_pp.value >= _view.target_pp.max_value

func _show_potions() -> void:
	var selected := _view.hp_potion_choice.selected
	if selected > 0 or _maintenance.remembered_potion_missing(): _use_potion = true
	(_hp.get_node("UsePotion") as RocoEdgeMobileQuickSwitch).show_value(_use_potion, not _view.hp_potion_choice.disabled)
	_hp.get_node("Potions").visible = _use_potion
	var items := _maintenance.hp_potions()
	_potion_page = clampi(_potion_page, 0, maxi(0, (items.size() - 1) / PAGE_SIZE))
	for i in range(PAGE_SIZE):
		var index := _potion_page * PAGE_SIZE + i
		var potion: RocoEdgeQuickHpPotion = items[index] if index < items.size() else null
		_potions[i].visible = potion != null
		if potion != null:
			var detail := "恢复 %s · 库存 %d" % [RocoEdgeQuickActionsRules.hp_recovery_label(potion.description()), potion.count()]
			_potions[i].show_choice(StringName(str(potion.id())), potion.display_name(), detail, index + 1 == selected, not _view.hp_potion_choice.disabled)
	var pages := maxi(1, ceili(float(items.size()) / PAGE_SIZE))
	(_hp.get_node("Potions/Pages/Previous") as Button).disabled = _potion_page == 0
	(_hp.get_node("Potions/Pages/Next") as Button).disabled = _potion_page + 1 >= pages
	_hp.get_node("Potions/Pages").visible = pages > 1
	(_hp.get_node("Potions/Pages/Count") as Label).text = "%d / %d" % [_potion_page + 1, pages]
	var potion := _maintenance.potion(selected)
	(_hp.get_node("Potions/Description") as Label).text = potion.description() if potion != null else "暂无可用药剂；关闭用药开关可选择不使用药剂。" if items.is_empty() else "请选择本次使用的药剂。"

func _show_recovery() -> void:
	(_recovery.get_node("Automatic") as RocoEdgeMobileQuickSwitch).show_value(_view.recovery.button_pressed, not _view.recovery.disabled)
	_recovery.get_node("Methods").visible = _view.recovery.button_pressed
	for i in range(4):
		var button := _recovery.get_node("Methods/Method%d" % i) as Button
		button.disabled = _view.recovery_method.disabled
		button.set_pressed_no_signal(i == _view.recovery_method.selected)

func _show_maps() -> void:
	_matches.clear()
	var query := (_map.get_node("Search") as LineEdit).text.strip_edges().to_lower()
	for place in _navigation.scenes():
		if query.is_empty() or query in place.display_name().to_lower() or str(place.id()).begins_with(query): _matches.append(place)
	_map_page = clampi(_map_page, 0, maxi(0, (_matches.size() - 1) / PAGE_SIZE))
	for i in range(PAGE_SIZE):
		var index := _map_page * PAGE_SIZE + i
		var place: RocoEdgeQuickScene = _matches[index] if index < _matches.size() else null
		_maps[i].visible = place != null
		if place != null: _maps[i].show_choice(StringName(str(place.id())), place.display_name(), "地图编号 %d" % place.id(), place.id() == int(_view.scene_id.value), not _view.map_go.disabled)
	(_map.get_node("Empty") as Label).visible = _matches.is_empty()
	(_map.get_node("Empty") as Label).text = "没有匹配的地图" if not _navigation.scenes().is_empty() else "暂无地图目录，可在下方输入编号。"
	var pages := maxi(1, ceili(float(_matches.size()) / PAGE_SIZE))
	(_map.get_node("Pages/Previous") as Button).disabled = _map_page == 0
	(_map.get_node("Pages/Next") as Button).disabled = _map_page + 1 >= pages
	_map.get_node("Pages").visible = pages > 1
	(_map.get_node("Current") as Label).text = _view.scene_name.text
	(_map.get_node("Search") as LineEdit).editable = not _view.map_go.disabled
	(_map.get_node("Manual") as LineEdit).editable = not _view.map_go.disabled
	(_map.get_node("Theatre") as Button).disabled = _view.theatre.disabled
	(_map.get_node("Theatre") as Button).text = "离开大剧院" if _state.snapshot != null and _state.snapshot.in_theatre() else "进入大剧院"

func _on_preset_state_changed() -> void:
	if not _rendering and _module == Module.PRESETS:
		_show_execute()

func _show_execute() -> void:
	if not is_node_ready(): return
	_execute.visible = _module not in [Module.MORE, Module.PREPARATION]
	_hint.text = ""
	if _module == Module.PRESETS:
		_execute.text = "开始执行"
		_execute.disabled = not _presets.can_run()
		var issue := _presets.run_issue()
		if not issue.is_empty():
			_hint.text = issue
		elif _presets.selected_preset() == null and _presets.is_ready() and not _presets.has_presets():
			_hint.text = "暂无预设，可点击新建创建预设"
		elif _presets.selected_preset() == null and _presets.is_ready():
			_hint.text = "请选择需要执行的预设"
	elif _view == null:
		_execute.disabled = true
	else:
		match _module:
			Module.HP:
				_execute.text = _view.hp_button.text
				_execute.disabled = _view.hp_button.disabled or (_use_potion and _view.hp_potion_choice.selected <= 0)
				_hint.text = "请选择本次使用的药剂" if _use_potion and _view.hp_potion_choice.selected <= 0 else _view.hp_button.tooltip_text
			Module.PP:
				_execute.text = "开始压PP"
				var text := (_pp.get_node("Value/Number") as LineEdit).text
				var valid := text.is_valid_int() and int(text) >= 0 and int(text) <= int(_view.target_pp.max_value)
				_execute.disabled = _view.pp_button.disabled or not valid
				if not valid: _hint.text = "保留 PP 应在 0–%d 之间" % int(_view.target_pp.max_value)
			Module.RECOVERY:
				_execute.text = "一键恢复"
				_execute.disabled = _view.recover_all == null or _view.recover_all.disabled
			Module.MAP:
				_execute.text = "跳转所选地图"
				var text := (_map.get_node("Manual") as LineEdit).text.strip_edges()
				var valid := text.is_empty() or (text.is_valid_int() and RocoEdgeQuickActionsRules.scene_id_in_range(int(text)))
				_execute.disabled = _view.map_go.disabled or not valid
				if not valid: _hint.text = "地图编号应在 1–65535 之间"
	if _state != null:
		if not _state.online: _hint.text = "当前连接未就绪"
		elif _state.pending: _hint.text = "正在等待数据或操作结果"
		elif _state.combat_blocked: _hint.text = "对战期间暂不可执行这些操作"
	_hint.visible = not _hint.text.is_empty() and _module not in [Module.MORE, Module.PREPARATION]

func _choose_hp(index: int) -> void: hp_pet_selected.emit(index)

func _choose_map(slot: int) -> void:
	var index := _map_page * PAGE_SIZE + slot
	if index < _matches.size():
		(_map.get_node("Manual") as LineEdit).text = ""
		map_selected.emit(_matches[index].id())

func _toggle_potion(value: bool) -> void:
	if _rendering: return
	_use_potion = value
	if not value: potion_selected.emit(0)
	_refresh()

func _edit_pp(text: String) -> void:
	if _rendering or _view == null: return
	if text.is_valid_int() and int(text) >= 0 and int(text) <= int(_view.target_pp.max_value): pp_value_changed.emit(int(text))
	_show_execute()

func _step_pp(delta: int) -> void:
	var value := clampi(int(_view.target_pp.value) + delta, 0, int(_view.target_pp.max_value))
	(_pp.get_node("Value/Number") as LineEdit).text = str(value)
	pp_value_changed.emit(value)

func _filter_maps(_text: String) -> void:
	_map_page = 0
	_refresh()

func _edit_map_id(text: String) -> void:
	if _rendering or _view == null: return
	if text.is_valid_int() and RocoEdgeQuickActionsRules.scene_id_in_range(int(text)): map_selected.emit(int(text))
	_show_execute()

func _page_potions(delta: int) -> void:
	_potion_page += delta
	_refresh()
	_scroll.scroll_vertical = 0

func _page_maps(delta: int) -> void:
	_map_page += delta
	_refresh()
	_scroll.scroll_vertical = 0

func _execute_current() -> void:
	if _execute.disabled: return
	match _module:
		Module.HP: hp_requested.emit()
		Module.PP: pp_requested.emit()
		Module.RECOVERY: recover_requested.emit()
		Module.MAP: jump_requested.emit()
		Module.PRESETS: _presets.run_selected()

func _pp_pet(index: int) -> void:
	pp_pet_selected.emit(index)

func _skill(index: int) -> void:
	skill_selected.emit(index)

func _recovery_method(index: int) -> void:
	recovery_method_selected.emit(index)

func _potion(index: int) -> void:
	potion_selected.emit(_potion_page * PAGE_SIZE + index + 1)
