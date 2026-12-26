extends CanvasLayer
class_name RocoEdgeDesktopStatePresetEditor

signal modal_changed
signal appearance_requested
signal reload_requested
signal save_requested(library: RocoEdgePreparationLibrary, preset: RocoEdgeStatePreset, draft: RocoEdgeStatePresetDraft)
enum AnchorMode { SLOT, PET }
@export var touch_layout := false
var _mobile_viewport := Rect2()
var _mobile_scale := Vector2.ONE
const FORM := "Frame/Body/EditorColumn/FormScroll/Form"
const RULE_ACTIONS := "Frame/Body/EditorColumn/RuleActions"
var _library: RocoEdgePreparationLibrary
var _preset: RocoEdgeStatePreset
var _rules: Array[RocoEdgeStateRule] = []
var _pets: Array[RocoEdgeQuickPet] = []
var _potions: Array[RocoEdgeQuickHpPotion] = []
var _catalog: RocoEdgeOfficialCatalog
var _rule_index := -1
var _anchor_mode := AnchorMode.SLOT
var _slot := 1
var _pet: RocoEdgeQuickPet
var _region := 0
var _hp := true
var _potion_page := 0
var _choosing_medicine := false
var _recipe: Array[RocoEdgeRecoveryDoseDraft] = []
var _dose_index := -1
var _skill_position := 1
var _pp_value := 0
var _dirty := false
var _rendering := false
var _saving := false
var _layout_binding := RocoEdgeHostBinding.new()
var _focus_nodes: Array[Control] = []
var _previous_focus: WeakRef
@onready var _dose_number: LineEdit = get_node(FORM+"/Hp/DoseCount/Number") as LineEdit
@onready var _name: LineEdit = $Frame/NameRow/Name
@onready var _number: LineEdit = get_node(FORM+"/Pp/Target/Number") as LineEdit

func _ready() -> void:
	$Frame/NameRow/Appearance.pressed.connect(appearance_requested.emit)
	$Frame/Footer/Cancel.pressed.connect(close_editor)
	$Frame/Footer/Save.pressed.connect(_save)
	$Frame/Footer/Reload.pressed.connect(reload_requested.emit)
	$Frame/Body/SavedRules/NewRule.pressed.connect(_start_new_rule)
	(get_node(RULE_ACTIONS+"/Apply") as Button).pressed.connect(_apply_rule)
	(get_node(RULE_ACTIONS+"/Remove") as Button).pressed.connect(_remove_rule)
	for i: int in range(12):
		(get_node("Frame/Body/SavedRules/Scroll/Rules/Rule%d" % i) as RocoEdgeMobileQuickChoice).activated.connect(_select_rule.bind(i))
	for i: int in range(2):
		(get_node(FORM+"/AnchorMode/Mode%d" % i) as Button).pressed.connect(_choose_anchor_mode.bind(i))
		(get_node("%%Action%d" % i) as Button).pressed.connect(_choose_action.bind(i))
	for i: int in range(6):
		(get_node(FORM+"/Slots/Slot%d" % i) as Button).pressed.connect(_choose_anchor.bind(i))
		(get_node(FORM+"/Anchors/Pet%d" % i) as RocoEdgeMobileQuickChoice).activated.connect(_choose_anchor.bind(i))
	for i: int in range(4):
		(get_node("%%Region%d" % i) as Button).pressed.connect(_choose_region.bind(i))
		(get_node(FORM+"/Pp/Skills/Skill%d" % i) as RocoEdgeMobileQuickChoice).activated.connect(_choose_skill.bind(i+1))
		(get_node(FORM+"/Hp/Medicines/Potion%d" % i) as RocoEdgeMobileQuickChoice).activated.connect(_choose_potion.bind(i))
	(get_node(FORM+"/Hp/AddMedicine") as Button).pressed.connect(_toggle_medicines)
	(get_node(FORM+"/Hp/Pager/Previous") as Button).pressed.connect(_turn_potions.bind(-1))
	(get_node(FORM+"/Hp/Pager/Next") as Button).pressed.connect(_turn_potions.bind(1))
	(get_node(FORM+"/Pp/Target/Decrease") as Button).pressed.connect(_step.bind(-1))
	(get_node(FORM+"/Pp/Target/Increase") as Button).pressed.connect(_step.bind(1))
	_number.text_changed.connect(_edit_pp)
	_dose_number.text_changed.connect(_edit_dose_count)
	(get_node(FORM+"/Hp/DoseCount/Decrease") as Button).pressed.connect(_dose_step.bind(-1))
	(get_node(FORM+"/Hp/DoseCount/Increase") as Button).pressed.connect(_dose_step.bind(1))
	(get_node(FORM+"/Hp/DoseCount/Remove") as Button).pressed.connect(_remove_dose)
	for i: int in range(8): (get_node(FORM+"/Hp/RecipeScroll/Recipe/Dose%d" % i) as Button).pressed.connect(_select_dose.bind(i))
	_layout_binding.connect_to(get_viewport(),&"size_changed",_fit)
	for control: Node in $Frame.find_children("*","Control",true,false):
		var focusable := control as Control
		if focusable.focus_mode != Control.FOCUS_NONE: _focus_nodes.append(focusable)

func _exit_tree() -> void: _layout_binding.disconnect_all()
func _input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		if not _saving: close_editor()
		get_viewport().set_input_as_handled()
	elif visible and event is InputEventKey and event.pressed and event.keycode == KEY_TAB:
		if not _saving: _cycle_focus(event.shift_pressed)
		get_viewport().set_input_as_handled()

func _cycle_focus(backwards: bool) -> void:
	var controls: Array[Control] = []
	for control: Control in _focus_nodes:
		if control.is_visible_in_tree() and not (control is BaseButton and (control as BaseButton).disabled): controls.append(control)
	if controls.is_empty(): return
	var current := controls.find(get_viewport().gui_get_focus_owner())
	var next := posmod(current+(-1 if backwards else 1),controls.size())
	controls[next].grab_focus()

func close_editor() -> void:
	var was_visible := visible
	hide()
	if was_visible: modal_changed.emit()
	if _previous_focus != null:
		var previous := _previous_focus.get_ref() as Control
		if previous != null and previous.is_visible_in_tree() and not (previous is BaseButton and (previous as BaseButton).disabled): previous.grab_focus()
	_previous_focus = null

func set_mobile_metrics(viewport: Rect2, scale: Vector2) -> void:
	_mobile_viewport = viewport
	_mobile_scale = scale
	if visible: _fit()

func _fit() -> void:
	var design := $DesignBounds as Control
	var frame := $Frame as Control
	var viewport := get_viewport().get_visible_rect().size
	if touch_layout:
		var area := _mobile_viewport if _mobile_viewport.has_area() else Rect2(Vector2.ZERO,viewport)
		var logical := area.size/_mobile_scale
		frame.scale = Vector2.ONE*_mobile_scale
		frame.size = Vector2(minf(logical.x*0.94,620.0),minf(logical.y*0.94,560.0))
		frame.position = area.position+(area.size-frame.size*_mobile_scale)/2.0
		var layout := frame.get_node("Layouts/Landscape" if logical.x>logical.y else "Layouts/Portrait") as Control
		for path: String in ["NameRow","NameRow/Caption","NameRow/Required","NameRow/Name","NameRow/Appearance","Body/SavedRules","Body/EditorColumn","Footer"]:
			var target := frame.get_node(path) as Control
			var marker := layout.get_node(path) as Control
			target.position = marker.position
			target.size = marker.size
		var rules := $Frame/Body/SavedRules/Scroll/Rules as GridContainer
		rules.columns = int(layout.get_meta("rule_columns"))
		var scroll := $Frame/Body/SavedRules/Scroll as ScrollContainer
		scroll.horizontal_scroll_mode = int(layout.get_meta("rule_horizontal")) as ScrollContainer.ScrollMode
		scroll.vertical_scroll_mode = int(layout.get_meta("rule_vertical")) as ScrollContainer.ScrollMode
		return
	var factor := minf(1.0,minf(viewport.x*0.9/design.size.x,viewport.y*0.9/design.size.y))
	frame.scale = Vector2.ONE*factor
	frame.position = (viewport-design.size*factor)/2.0

func set_appearance(value: Theme, dark: bool) -> void:
	$Frame.theme = value
	$Backdrop.theme = value
	$Frame/NameRow/Appearance.text = "切为亮色" if dark else "切为深色"

func configure(pets: Array[RocoEdgeQuickPet], potions: Array[RocoEdgeQuickHpPotion], catalog: RocoEdgeOfficialCatalog) -> void:
	_pets.assign(pets)
	_potions.assign(potions)
	_catalog = catalog
	if visible: _refresh()

func reset_state() -> void:
	close_editor()
	_library = null
	_preset = null
	_rules.clear()
	_recipe.clear()
	_pets.clear()
	_potions.clear()
	_catalog = null
	_pet = null
	if is_node_ready():
		_name.text = ""
		set_busy(false)
		_new_rule()

func open_editor(library: RocoEdgePreparationLibrary, preset: RocoEdgeStatePreset) -> void:
	_library = library
	_preset = preset
	_choosing_medicine = false
	_rules.clear()
	if preset != null: _rules.assign(preset.rules())
	_name.text = preset.display_name() if preset != null else ""
	set_busy(false)
	($Frame/Footer/Save as Button).disabled = false
	$Frame/Footer/Feedback.text = ""
	$Frame/Footer/Reload.visible = false
	if _rules.is_empty(): _new_rule()
	else: _select_rule(0)
	var previous := get_viewport().gui_get_focus_owner()
	_previous_focus = weakref(previous) if previous != null else null
	_fit()
	show()
	modal_changed.emit()
	_name.grab_focus()

func set_busy(value: bool, caption: String = "正在保存…") -> void:
	_saving = value
	$Frame/SavingShield.visible = value
	($Frame/Footer/Save as Button).disabled = value
	if value:
		var focused := get_viewport().gui_get_focus_owner()
		if focused != null: focused.release_focus()
	$Frame/Footer/Feedback.text = caption if value else ""
	$Frame/SavingShield/Status.text = caption

func rebase_library(library: RocoEdgePreparationLibrary) -> void:
	var id := _preset.id() if _preset != null else ""
	_library = library
	_preset = null
	for preset: RocoEdgeStatePreset in library.presets():
		if preset.id() == id: _preset = preset
	set_busy(false)
	$Frame/Footer/Feedback.text = "已重读，草稿保留"

func show_failure(message: String) -> void:
	set_busy(false)
	$Frame/Footer/Reload.visible = true
	$Frame/Footer/Feedback.text = message

func _start_new_rule() -> void:
	if _dirty:
		_apply_rule()
		if _dirty: return
	_new_rule()

func _new_rule() -> void:
	($Frame/Body/EditorColumn/FormScroll as ScrollContainer).scroll_vertical = 0
	_rule_index = -1
	_choosing_medicine = false
	_anchor_mode = AnchorMode.SLOT
	_slot = 1
	_pet = _pets[0] if not _pets.is_empty() else null
	_region = 0
	_hp = true
	_recipe.clear()
	_dose_index = -1
	_skill_position = 1
	_pp_value = 0
	_rendering = true
	_number.text = "0"
	_rendering = false
	_dirty = false
	_refresh()

func _select_rule(index: int) -> void:
	if index < 0 or index >= _rules.size(): return
	if _dirty:
		_apply_rule()
		if _dirty: return
	($Frame/Body/EditorColumn/FormScroll as ScrollContainer).scroll_vertical = 0
	_rule_index = index
	var rule := _rules[index]
	_anchor_mode = AnchorMode.PET if rule.is_pet_anchor() else AnchorMode.SLOT
	_pet = null
	for i: int in range(6):
		if rule.anchor_position_is(i+1): _slot = i+1
	for pet: RocoEdgeQuickPet in _pets:
		if rule.anchor_pet_is(pet): _pet = pet
	_region = rule.target_region()
	_hp = rule.is_hp()
	_recipe.assign(rule.recovery_doses())
	_dose_index = 0 if not _recipe.is_empty() else -1
	var pp := rule.pp_settings()
	if pp != null:
		_skill_position = pp.skill_position()
		_pp_value = pp.target_pp()
	_rendering = true
	_number.text = str(_pp_value)
	_rendering = false
	_dirty = false
	_refresh()

func _refresh() -> void:
	if not is_node_ready(): return
	for i: int in range(12):
		var button := get_node("Frame/Body/SavedRules/Scroll/Rules/Rule%d" % i) as RocoEdgeMobileQuickChoice
		button.visible = i < _rules.size()
		if i < _rules.size():
			var rule := _rules[i]
			var description := RocoEdgeQuickActionsRules.rule_description(_catalog,rule)
			button.show_choice(StringName(str(rule.get_instance_id())),"%d · %s" % [i+1,"压血" if rule.is_hp() else "压 PP"],description.replace("\n"," · "),i == _rule_index,true)
	for i: int in range(2):
		(get_node(FORM+"/AnchorMode/Mode%d" % i) as Button).set_pressed_no_signal(i == _anchor_mode)
		(get_node("%%Action%d" % i) as Button).set_pressed_no_signal(i == int(not _hp))
	for i: int in range(6):
		var button := get_node(FORM+"/Anchors/Pet%d" % i) as RocoEdgeMobileQuickChoice
		var pet: RocoEdgeQuickPet = _pets[i] if i < _pets.size() else null
		var caption := "%d号位" % [i+1] if _anchor_mode == AnchorMode.SLOT else RocoEdgeQuickActionsRules.pet_caption(_catalog,pet) if pet != null else "空位"
		var key := StringName("slot-%d" % [i+1]) if _anchor_mode == AnchorMode.SLOT else StringName("%d:%d" % [pet.id(),pet.caught_time()]) if pet != null else &""
		var selected_by_name := pet != null and _pet != null and pet.id() == _pet.id()
		button.show_choice(key,caption,"",_slot == i+1 if _anchor_mode == AnchorMode.SLOT else selected_by_name,_anchor_mode == AnchorMode.SLOT or pet != null)
	for i: int in range(4):
		(get_node("%%Region%d" % i) as Button).set_pressed_no_signal(i == _region)
	if not _hp: _refresh_skills()
	get_node(FORM+"/Hp").visible = _hp
	get_node(FORM+"/Pp").visible = not _hp
	get_node(FORM+"/Slots").visible = _anchor_mode == AnchorMode.SLOT
	get_node(FORM+"/Anchors").visible = _anchor_mode == AnchorMode.PET
	for i: int in range(6): (get_node(FORM+"/Slots/Slot%d" % i) as Button).set_pressed_no_signal(_slot == i+1)
	get_node(FORM+"/Hp/Medicines").visible = _choosing_medicine
	(get_node(FORM+"/Hp/AddMedicine") as Button).set_pressed_no_signal(_choosing_medicine)
	(get_node(FORM+"/Hp/AddMedicine") as Button).text = "收起药剂" if _choosing_medicine else "＋ 添加药剂"
	var pages := maxi(1,ceili(_potions.size()/4.0))
	get_node(FORM+"/Hp/Pager").visible = _choosing_medicine and pages > 1
	_potion_page = clampi(_potion_page,0,pages-1)
	for i: int in range(4):
		var index := _potion_page*4+i
		var potion: RocoEdgeQuickHpPotion = _potions[index] if index < _potions.size() else null
		var card := get_node(FORM+"/Hp/Medicines/Potion%d" % i) as RocoEdgeMobileQuickChoice
		card.visible = potion != null
		var in_recipe := potion != null and _recipe.any(func(dose: RocoEdgeRecoveryDoseDraft) -> bool: return dose.item_id() == potion.id())
		card.show_choice(StringName(str(potion.id())) if potion != null else &"",potion.display_name() if potion != null else "无药剂","+%s HP · %d" % [RocoEdgeQuickActionsRules.hp_recovery_label(potion.description()),potion.count()] if potion != null else "",in_recipe,potion != null)
	(get_node(FORM+"/Hp/Pager/Page") as Label).text = "%d / %d" % [_potion_page+1,pages]
	(get_node(FORM+"/Hp/Pager/Previous") as Button).disabled = _potion_page == 0
	(get_node(FORM+"/Hp/Pager/Next") as Button).disabled = _potion_page+1 >= pages
	get_node(FORM+"/Hp/DoseCount").visible = _dose_index >= 0
	get_node(FORM+"/Hp/RecipeScroll").visible = not _recipe.is_empty()
	for i: int in range(8):
		var dose := get_node(FORM+"/Hp/RecipeScroll/Recipe/Dose%d" % i) as Button
		dose.visible = i < _recipe.size()
		if i < _recipe.size():
			if touch_layout:
				(dose.get_node("Name") as Label).text = _medicine_name(_recipe[i].item_id())
				(dose.get_node("Count") as Label).text = "× %d" % _recipe[i].count()
			else: dose.text = "%d. %s × %d" % [i+1,_medicine_name(_recipe[i].item_id()),_recipe[i].count()]
			dose.set_pressed_no_signal(i == _dose_index)
	if _dose_index >= 0 and _dose_index < _recipe.size() and not _dose_number.has_focus():
		_rendering = true
		_dose_number.text = str(_recipe[_dose_index].count())
		_rendering = false
	(get_node(RULE_ACTIONS+"/Apply") as Button).text = ("应用" if _rule_index >= 0 else "添加") if touch_layout else ("应用修改" if _rule_index >= 0 else "添加到预设")
	(get_node(RULE_ACTIONS+"/Remove") as Button).disabled = _rule_index < 0
	($Frame/Body/SavedRules/NewRule as Button).disabled = _rules.size() >= 12

func _refresh_skills() -> void:
	# Resolve through the shared roster rule, including sparse slots and missing neighbours.
	var empty_recipe: Array[RocoEdgeRecoveryDoseDraft] = []
	var build := RocoEdgeStateRule.hp_position_recipe(_slot,_region,empty_recipe) if _anchor_mode == AnchorMode.SLOT else RocoEdgeStateRule.hp_pet_recipe(_pet,_region,empty_recipe) if _pet != null else null
	var pets: Array[RocoEdgeQuickPet] = []
	var context := "锚点宠物不在当前背包"
	if build != null:
		if build.error_message().is_empty():
			var result := build.rule().preview_targets(_pets)
			var resolved := result.resolved()
			if resolved != null:
				pets.assign(resolved.pets())
				var names := PackedStringArray()
				for pet: RocoEdgeQuickPet in pets: names.append(RocoEdgeQuickActionsRules.pet_caption(_catalog,pet))
				context = "当前目标：" + ("、".join(names) if not names.is_empty() else "无")
				if not resolved.missing_neighbours().is_empty(): context += "（%s）" % resolved.missing_neighbours()
			else: context = result.error_message()
		else: context = build.error_message()
	if _anchor_mode == AnchorMode.PET and _pet != null:
		var same_name := 0
		for pet: RocoEdgeQuickPet in _pets:
			if pet.id() == _pet.id(): same_name += 1
		if same_name > 1: context += "（同名宠物多只，建议改用槽位）"
	(get_node(FORM+"/Pp/Targets") as Label).text = context
	for i: int in range(4):
		var names := PackedStringArray()
		var counts := PackedStringArray()
		for pet: RocoEdgeQuickPet in pets:
			var skills := pet.skills()
			if i < skills.size():
				names.append("%d号 · %s" % [pet.position(),RocoEdgeQuickActionsRules.skill_title(_catalog,skills[i])])
				counts.append(str(skills[i].pp()))
			else:
				names.append("%d号 · 无此技能" % pet.position())
				counts.append("—")
		var caption := "\n".join(names) if not names.is_empty() else "当前无目标"
		var detail := "第%d技能" % [i+1]
		if not counts.is_empty(): detail += " · 当前 PP " + " / ".join(counts)
		var card := get_node(FORM+"/Pp/Skills/Skill%d" % i) as RocoEdgeMobileQuickChoice
		card.show_choice(StringName("skill-%d" % i),caption,detail,i+1 == _skill_position,true)

func _make_rule() -> RocoEdgeStateRule:
	if _anchor_mode == AnchorMode.PET and (_pet == null or not _pets.any(func(pet: RocoEdgeQuickPet) -> bool: return pet.id() == _pet.id())):
		show_failure("锚点宠物不在背包，请重新选择或改为按槽位")
		return null
	if _hp:
		if _dose_index >= 0 and _dose_index < _recipe.size():
			if not _dose_number.text.is_valid_int() or int(_dose_number.text) < 1 or int(_dose_number.text) > 99:
				show_failure("瓶数应为 1–99")
				return null
			_recipe[_dose_index] = _recipe[_dose_index].with_count(int(_dose_number.text))
		for dose: RocoEdgeRecoveryDoseDraft in _recipe:
			if dose.count() < 1 or dose.count() > 99:
				show_failure("瓶数应为 1–99")
				return null
	if not _hp and (not _number.text.is_valid_int() or int(_number.text) < 0 or int(_number.text) > 255):
		show_failure("保留 PP 应在 0–255 之间")
		return null
	var result: RocoEdgeStateRuleBuild
	if _hp:
		result = RocoEdgeStateRule.hp_position_recipe(_slot,_region,_recipe) if _anchor_mode == AnchorMode.SLOT else RocoEdgeStateRule.hp_pet_recipe(_pet,_region,_recipe)
	else:
		result = RocoEdgeStateRule.pp_position(_slot,_region,_skill_position,int(_number.text)) if _anchor_mode == AnchorMode.SLOT else RocoEdgeStateRule.pp_pet(_pet,_region,_skill_position,int(_number.text))
	if not result.error_message().is_empty():
		show_failure(result.error_message())
		return null
	var rule := result.rule()
	if _anchor_mode == AnchorMode.PET:
		var name := _catalog.pet_name(rule.anchor_spirit_id()) if _catalog != null else ""
		var issue := rule.pet_name_issue(_pets,name)
		if not issue.is_empty():
			show_failure(issue)
			return null
	return rule

func _apply_rule() -> void:
	var rule := _make_rule()
	if rule == null: return
	if _rule_index >= 0: _rules[_rule_index] = rule
	elif _rules.size() < 12:
		_rules.append(rule)
		_rule_index = _rules.size()-1
	else:
		show_failure("一个预设最多加入 12 条规则")
		return
	_dirty = false
	$Frame/Footer/Feedback.text = ""
	_refresh()

func _remove_rule() -> void:
	if _rule_index < 0: return
	_rules.remove_at(_rule_index)
	_new_rule()

func _save() -> void:
	if _saving: return
	if _dirty or _rules.is_empty():
		_apply_rule()
		if _dirty or _rules.is_empty(): return
	var draft := RocoEdgeStatePresetDraft.create(_name.text,_rules)
	save_requested.emit(_library,_preset,draft)

func _choose_anchor_mode(value: int) -> void:
	if value == AnchorMode.PET:
		_pet = null
		for pet: RocoEdgeQuickPet in _pets:
			if pet.position() == _slot: _pet = pet
	elif _pet != null: _slot = _pet.position()
	_anchor_mode = value
	_dirty = true
	_refresh()
func _choose_anchor(index: int) -> void:
	_slot = index+1
	if index < _pets.size(): _pet = _pets[index]
	_dirty = true
	_refresh()
func _choose_region(value: int) -> void:
	_region = value
	_dirty = true
	_refresh()
func _choose_action(value: int) -> void:
	_hp = value == 0
	_dirty = true
	_refresh()
func _choose_skill(value: int) -> void:
	_skill_position = value
	_dirty = true
	_refresh()
## Clicking a medicine adds a bottle, or raises the existing row's count.
func _choose_potion(index: int) -> void:
	var position := _potion_page*4+index
	if position >= _potions.size(): return
	var potion := _potions[position]
	for i: int in range(_recipe.size()):
		if _recipe[i].item_id() == potion.id():
			_dose_index = i
			_recipe[i] = _recipe[i].with_count(clampi(_recipe[i].count()+1,1,99))
			_dirty = true
			_refresh()
			return
	if _recipe.size() >= 8:
		show_failure("最多 8 项用药")
		return
	_recipe.append(RocoEdgeRecoveryDoseDraft.create(potion,1))
	_dose_index = _recipe.size()-1
	_dirty = true
	_refresh()
func _select_dose(index: int) -> void:
	_dose_index = index
	_refresh()
func _remove_dose() -> void:
	if _dose_index < 0 or _dose_index >= _recipe.size(): return
	_recipe.remove_at(_dose_index)
	_dose_index = mini(_dose_index,_recipe.size()-1)
	_dirty = true
	_refresh()
func _dose_step(delta: int) -> void:
	if _dose_index < 0 or _dose_index >= _recipe.size(): return
	_recipe[_dose_index] = _recipe[_dose_index].with_count(clampi(_recipe[_dose_index].count()+delta,1,99))
	_dirty = true
	_refresh()
func _edit_dose_count(value: String) -> void:
	if _rendering or _dose_index < 0 or _dose_index >= _recipe.size(): return
	if value.is_valid_int() and int(value) >= 1 and int(value) <= 99: _recipe[_dose_index] = _recipe[_dose_index].with_count(int(value))
	_dirty = true
	_refresh()
func _medicine_name(id: int) -> String:
	for potion: RocoEdgeQuickHpPotion in _potions:
		if potion.id() == id: return "%s +%s HP" % [potion.display_name(),RocoEdgeQuickActionsRules.hp_recovery_label(potion.description())]
	return "药剂 #%d" % id
func _turn_potions(delta: int) -> void:
	_potion_page += delta
	_refresh()
func _step(delta: int) -> void:
	_pp_value = clampi(_pp_value+delta,0,255)
	_number.text = str(_pp_value)
	_dirty = true
func _edit_pp(value: String) -> void:
	if _rendering: return
	if value.is_valid_int() and int(value) >= 0 and int(value) <= 255: _pp_value = int(value)
	_dirty = true

func _toggle_medicines() -> void:
	_choosing_medicine = not _choosing_medicine
	_refresh()
