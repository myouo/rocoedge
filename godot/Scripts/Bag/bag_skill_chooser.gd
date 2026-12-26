extends Control
class_name RocoEdgeBagSkillChooser

const SKILL_CARD_SCENE: PackedScene = preload("res://Scenes/OfficialSkillCard.tscn")
const MAX_CHOICE_CAPACITY := 256
const IDLE_CHOICE_KEEP := 16

const STATUS_COLOR_INFO := Color(0.0, 0.31, 0.7, 1.0)
const STATUS_COLOR_SUCCESS := Color(0.06, 0.45, 0.24, 1.0)
const STATUS_COLOR_WARNING := Color(0.76, 0.28, 0.04, 1.0)
const STATUS_COLOR_ERROR := Color(0.75, 0.16, 0.12, 1.0)

enum StatusTone {
	INFO = 0,
	SUCCESS = 1,
	WARNING = 2,
	ERROR = 3,
}

var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _catalog: RocoEdgeOfficialCatalog
var _deferred: RocoEdgeDeferredUiImages = null
var _pet: RocoEdgeSpirit
var _mode: RocoEdgeBagSkillPlan.Mode = RocoEdgeBagSkillPlan.Mode.SWAP
var _plan := RocoEdgeBagSkillPlan.new()
var _slot := 0
var _selected_skill := 0
var _submitting := false
var _awaiting_save_result := false
var _pool_loaded := false
var _pool_overflow := false
var _status_notice := ""
var _status_tone: StatusTone = StatusTone.INFO
var _pending_failure_refresh := false
var _pending_failure_message := ""
var _choices: Array[RocoEdgeOfficialSkillCard] = []
var _choice_pool: RocoEdgeScenePool
@onready var _hover: RocoEdgeOfficialItemTooltip = $ItemTooltip
@onready var _slots: Array[RocoEdgeOfficialSkillCard] = [
	$Panel/Slots/Slot0 as RocoEdgeOfficialSkillCard,
	$Panel/Slots/Slot1 as RocoEdgeOfficialSkillCard,
	$Panel/Slots/Slot2 as RocoEdgeOfficialSkillCard,
	$Panel/Slots/Slot3 as RocoEdgeOfficialSkillCard,
]
@onready var _mode_swap: Button = $Panel/ModeSwap
@onready var _mode_order: Button = $Panel/ModeOrder
@onready var _reset_order: Button = $Panel/ResetOrder
@onready var _save_order: RocoEdgeOfficialTextureButton = $Panel/SaveOrder
@onready var _switch_arrow: TextureRect = $Panel/SwitchArrow
@onready var _status: Label = $Panel/Status
var _touch_scroll: RocoEdgeTouchScroll
var _pool_scroll: RocoEdgeBagPoolScroll

func _ready() -> void:
	# The cards cover the pool, so their presses never reach the scroll container's
	# own touch drag. Let each card hand a drag to the pool's scrollbar instead.
	_touch_scroll = RocoEdgeTouchScroll.new($Panel/Scroll.get_v_scroll_bar() as VScrollBar)
	_choice_pool = RocoEdgeScenePool.new(
		SKILL_CARD_SCENE,
		$Panel/Scroll/Pool,
		MAX_CHOICE_CAPACITY,
		_on_choice_created,
		_on_choice_reset,
	)
	_pool_scroll = RocoEdgeBagPoolScroll.new($Panel, Callable(self, "_hide_pool_tooltip"), Callable(self, "_visible_choice_count"))
	$Panel/Close.pressed.connect(close)
	$Panel/Apply.pressed.connect(_apply)
	$Panel/Add.pressed.connect(_apply)
	_mode_swap.pressed.connect(_on_mode_pressed.bind(RocoEdgeBagSkillPlan.Mode.SWAP))
	_mode_order.pressed.connect(_on_mode_pressed.bind(RocoEdgeBagSkillPlan.Mode.ORDER))
	_reset_order.pressed.connect(_reset_order_draft)
	_save_order.pressed.connect(_save_order_plan)
	$Panel/PoolUp.pressed.connect(_pool_scroll.scroll.bind(-0.1))
	$Panel/PoolDown.pressed.connect(_pool_scroll.scroll.bind(0.1))
	$Panel/Scroll.get_v_scroll_bar().value_changed.connect(func(_value: float) -> void: _update_scroll())
	$Panel/PoolHandle.mouse_filter = Control.MOUSE_FILTER_STOP
	$Panel/PoolHandle.gui_input.connect(Callable(_pool_scroll, "handle_input"))
	for index: int in range(_slots.size()):
		_slots[index].pressed.connect(_on_slot_pressed.bind(index))
	_mode_swap.visible = true
	_mode_order.visible = true
	_sync_mode_buttons()
	_update_scroll()
	_update_apply()

func _on_choice_created(node: Node) -> void:
	var card := node as RocoEdgeOfficialSkillCard
	if card == null: return
	card.pressed.connect(func() -> void: _on_choice_pressed(int(card.get_meta("skill_id", 0))))
	if _touch_scroll != null:
		_touch_scroll.watch(card)

func _on_choice_reset(node: Node) -> void:
	var card := node as RocoEdgeOfficialSkillCard
	if card == null: return
	card.hide()
	card.set_chosen(false)
	card.set_order_badge(0)
	card.set_dimmed(false)
	card.set_meta("skill_id", 0)
	RocoEdgeOfficialTextureButton.set_disabled_state(card, false)

func _acquire_choices(count: int) -> bool:
	_clear_choices()
	if _choice_pool == null or count > _choice_pool.max_capacity():
		return false
	for index: int in range(count):
		var card := _choice_pool.acquire(false) as RocoEdgeOfficialSkillCard
		if card == null:
			_clear_choices()
			return false
		card.name = "Choice%d" % index
		card.position = Vector2(9, 15 + index * 130)
		if _deferred != null: _deferred.attach_subtree(card)
		_choices.append(card)
	return true

func bind(
	host: Variant,
	catalog: RocoEdgeOfficialCatalog,
	deferred: RocoEdgeDeferredUiImages = null
) -> void:
	close()
	_binding.disconnect_all()
	_host = host
	_catalog = catalog
	_deferred = deferred
	if _host != null:
		_binding.connect_to(_host, &"pet_skill_pool_ready", _on_pool, CONNECT_DEFERRED)
		_binding.connect_to(_host, &"pet_roster_ready", _on_roster, CONNECT_DEFERRED)
		_binding.connect_to(_host, &"pet_command_failed", _on_failed, CONNECT_DEFERRED)
		_binding.connect_to(_host, &"account_state_changed", _on_account_state_changed, CONNECT_DEFERRED)
		if _host.has_method("tool_preferences"):
			_binding.connect_to(_host, &"tool_preferences_changed", _on_tool_preferences_changed)
			_sync_mode_from_preferences()


func _on_tool_preferences_changed() -> void:
	if not visible:
		_sync_mode_from_preferences()


func _sync_mode_from_preferences() -> void:
	if _host == null or not _host.has_method("tool_preferences"):
		return
	var preferences: RocoEdgeToolPreferences = _host.tool_preferences()
	if preferences == null:
		return
	var choices: RocoEdgeToolChoices = preferences.choices()
	if choices == null:
		return
	_mode = RocoEdgeBagSkillPlan.normalize_mode(choices.skill_chooser_mode())
	if is_node_ready():
		_sync_mode_buttons()


func mode() -> RocoEdgeBagSkillPlan.Mode:
	return _mode


func set_mode(target_mode: RocoEdgeBagSkillPlan.Mode, persist: bool = true) -> void:
	if _submitting or _mutation_busy():
		_sync_mode_buttons()
		return
	var changed := _mode != target_mode
	_mode = target_mode
	_sync_mode_buttons()
	if persist and _host != null and _host.has_method("remember_skill_chooser_mode"):
		_host.remember_skill_chooser_mode(_mode)
	if not changed:
		return
	_clear_status_notice()
	if _pet != null:
		_plan.reset_to_current()
		if _mode == RocoEdgeBagSkillPlan.Mode.SWAP:
			_slot = _default_swap_slot(_pet)
			if _selected_skill <= 0 and not _choices.is_empty():
				_selected_skill = int(_choices[0].get_meta("skill_id", 0))
	_refresh_presentation()


func _on_mode_pressed(target_mode: RocoEdgeBagSkillPlan.Mode) -> void:
	set_mode(target_mode, true)


func _on_account_state_changed() -> void:
	if _host == null or (_host.has_method("account_session_online") and not bool(_host.account_session_online())):
		on_session_disconnected()


func on_session_disconnected() -> void:
	if not _submitting and not _pending_failure_refresh:
		return
	_submitting = false
	_awaiting_save_result = false
	_pending_failure_refresh = false
	_pending_failure_message = ""
	if visible:
		_set_status_notice("会话已断开，请重新连接后重试", StatusTone.ERROR)
		_refresh_presentation()

func open(pet: RocoEdgeSpirit) -> void:
	_sync_mode_from_preferences()
	_open_for_pet(pet, "", StatusTone.INFO)

func _open_for_pet(pet: RocoEdgeSpirit, notice: String, tone: StatusTone) -> void:
	_pet = pet
	_slot = _default_swap_slot(pet)
	_selected_skill = 0
	_submitting = false
	_awaiting_save_result = false
	_pool_loaded = false
	_pool_overflow = false
	_pending_failure_refresh = false
	_pending_failure_message = ""
	_status_notice = notice
	_status_tone = tone
	_reset_plan_from_pet(pet)
	_clear_choices()
	visible = pet != null
	if not visible:
		_sync_mode_buttons()
		_update_apply()
		return
	_refresh_presentation()
	_query()

func close() -> void:
	visible = false
	_clear_choices()
	if _choice_pool != null: _choice_pool.trim_idle(IDLE_CHOICE_KEEP)
	if _pool_scroll != null: _pool_scroll.release()
	if _touch_scroll != null: _touch_scroll.cancel()
	if _hover != null: _hover.hide_tip()
	if is_node_ready():
		for card: RocoEdgeOfficialSkillCard in _slots:
			card.set_order_badge(0)
			card.set_dimmed(false)
			card.set_chosen(false)
	_pet = null
	_slot = 0
	_selected_skill = 0
	_submitting = false
	_awaiting_save_result = false
	_pool_loaded = false
	_pool_overflow = false
	_pending_failure_refresh = false
	_pending_failure_message = ""
	_clear_status_notice()
	_plan.reset_from_skills([], [])
	if is_node_ready():
		_update_apply()

func _exit_tree() -> void:
	bind(null, _catalog)
	if _choice_pool != null:
		_choice_pool.dispose()

func _reset_plan_from_pet(pet: RocoEdgeSpirit) -> void:
	var skill_ids: Array[int] = []
	var inherited_flags: Array[bool] = []
	if pet != null:
		for skill: RocoEdgeSpiritSkill in pet.skills():
			skill_ids.append(skill.id())
			inherited_flags.append(skill.inherited() != 0)
	_plan.reset_from_skills(skill_ids, inherited_flags)

func _default_swap_slot(pet: RocoEdgeSpirit) -> int:
	if pet == null:
		return 0
	var skills := pet.skills()
	for index: int in range(mini(skills.size(), _slots.size())):
		if skills[index].inherited() == 0:
			return index
	return 0

func _current_target() -> bool:
	if _pet == null or _host == null: return false
	for pet: RocoEdgeSpirit in _host.pet_bag_snapshot():
		if pet.bag_index() == _pet.bag_index():
			return pet.id() == _pet.id() and pet.caught_time() == _pet.caught_time()
	return false

func _query() -> void:
	if not visible: return
	if not RocoEdgeHostBinding.require_host(_host, self, "_query"): return
	if _mutation_busy():
		_set_status_notice("正在保存技能…", StatusTone.INFO)
		_refresh_presentation()
		return
	if _status_notice.is_empty():
		var loading_text := (
			"正在读取可用技能…（可先点击左侧卡片编排顺序）"
			if _mode == RocoEdgeBagSkillPlan.Mode.ORDER
			else "正在读取可用技能…"
		)
		_write_status(loading_text, StatusTone.INFO)
	if not _host.pet_query_skill_pool(_pet.id(), _pet.bag_index()) and not _host.pending_operation(RocoEdgeRequestOperation.SKILL_POOL):
		_set_status_notice("读取技能失败，请关闭后重试", StatusTone.ERROR)
		_refresh_status()
	_update_apply()

func _on_pool(_id: int, pool: RocoEdgeSpiritSkillPool) -> void:
	if not visible or _pet == null: return
	if not _current_target():
		close()
		return
	if pool.spirit_id() != _pet.id() or pool.position() != _pet.bag_index():
		_query.call_deferred()
		return
	_render_pool(pool)

func _render_pool(pool: RocoEdgeSpiritSkillPool) -> void:
	_clear_choices()
	_pool_overflow = false
	var equipped: Array[int] = []
	for skill: RocoEdgeSpiritSkill in _pet.skills():
		equipped.append(skill.id())
	var options: Array[RocoEdgeSpiritSkillOption] = []
	for option: RocoEdgeSpiritSkillOption in pool.options():
		if not equipped.has(option.id()):
			options.append(option)
	var count := options.size()
	if not _acquire_choices(count):
		_pool_loaded = false
		_pool_overflow = true
		_set_status_notice("可学习技能超过场景容量，请更新客户端。", StatusTone.ERROR)
		_refresh_presentation()
		return
	_pool_loaded = true
	for index: int in range(count):
		var option: RocoEdgeSpiritSkillOption = options[index]
		var skill_id: int = option.id()
		var definition := _catalog.skill(skill_id)
		var button := _choices[index]
		button.set_meta("skill_id", skill_id)
		button.show()
		button.show_skill(skill_id, option.pp(), definition)
		_hover.set_item(button, "", RocoEdgeTooltipBubble.skill_record_description(definition))
	$Panel/Scroll/Pool.custom_minimum_size.y = maxf(532, count * 130 + 15)
	$Panel/Scroll.scroll_vertical = 0
	_update_scroll()
	if count > 0:
		_selected_skill = int(_choices[0].get_meta("skill_id"))
	_refresh_presentation()

func _clear_choices() -> void:
	_selected_skill = 0
	if _touch_scroll != null: _touch_scroll.cancel()
	if _hover != null: _hover.hide_tip()
	# Detach before hiding or destroying cards so the image owner never keeps a
	# visibility observer on a pooled card that may be dismissed later.
	if _deferred != null and is_node_ready():
		_deferred.detach_subtree($Panel/Scroll/Pool)
	_choices.clear()
	if _choice_pool != null:
		_choice_pool.release_all()

func _on_slot_pressed(index: int) -> void:
	if _submitting or _mutation_busy() or _pet == null: return
	if _mode == RocoEdgeBagSkillPlan.Mode.ORDER:
		var skills := _pet.skills()
		if index >= skills.size():
			return
		_toggle_plan_skill(skills[index].id())
		return
	_select_slot(index)

func _on_choice_pressed(skill_id: int) -> void:
	if _submitting or _mutation_busy() or _pet == null: return
	if _mode == RocoEdgeBagSkillPlan.Mode.ORDER:
		_toggle_plan_skill(skill_id)
		return
	_select_skill(skill_id)

func _select_slot(index: int) -> void:
	if _submitting or _mutation_busy() or _pet == null: return
	_clear_status_notice()
	_slot = index
	_refresh_presentation()

func _select_skill(skill_id: int) -> void:
	if _submitting or _mutation_busy(): return
	_clear_status_notice()
	_selected_skill = skill_id
	_refresh_presentation()

func _toggle_plan_skill(skill_id: int) -> void:
	var outcome := _plan.toggle(skill_id)
	match outcome.kind:
		RocoEdgeBagSkillPlan.ToggleKind.ASSIGNED, RocoEdgeBagSkillPlan.ToggleKind.REMOVED:
			_clear_status_notice()
		RocoEdgeBagSkillPlan.ToggleKind.LOCKED_INHERITED:
			_set_status_notice("遗传技能锁定在 %d 号位，不能取消、移动或替换" % outcome.slot_number, StatusTone.WARNING)
		RocoEdgeBagSkillPlan.ToggleKind.SLOTS_FULL:
			_set_status_notice("最多携带 4 个技能，请先点击已编号技能取消", StatusTone.WARNING)
		_:
			pass
	_refresh_presentation()

func _reset_order_draft() -> void:
	if _submitting or _mutation_busy() or _pet == null:
		return
	_plan.reset_to_current()
	_clear_status_notice()
	_refresh_presentation()

func _refresh_presentation() -> void:
	_sync_mode_buttons()
	_update_slots()
	_update_choices()
	_update_apply()
	_refresh_status()

func _sync_mode_buttons() -> void:
	var busy := _submitting or _mutation_busy()
	var is_order := _mode == RocoEdgeBagSkillPlan.Mode.ORDER
	_mode_swap.set_pressed_no_signal(not is_order)
	_mode_order.set_pressed_no_signal(is_order)
	_mode_swap.disabled = busy
	_mode_order.disabled = busy
	_switch_arrow.visible = not is_order

func _update_slots() -> void:
	if _pet == null:
		for card: RocoEdgeOfficialSkillCard in _slots:
			card.visible = false
			card.set_chosen(false)
			card.set_order_badge(0)
			card.set_dimmed(false)
		return
	var skills := _pet.skills()
	var busy := _submitting or _mutation_busy()
	var is_order := _mode == RocoEdgeBagSkillPlan.Mode.ORDER
	for index: int in range(_slots.size()):
		var occupied := index < skills.size()
		var card := _slots[index]
		card.visible = occupied
		if not occupied:
			card.set_chosen(false)
			card.set_order_badge(0)
			card.set_dimmed(false)
			RocoEdgeOfficialTextureButton.set_disabled_state(card, true)
			continue
		var skill := skills[index]
		var inherited := skill.inherited() != 0
		var info := _catalog.skill(skill.id())
		var title := card.show_skill(skill.id(), skill.pp(), info)
		if is_order:
			var badge := _plan.slot_of(skill.id())
			# Keep inherited cards clickable in ORDER mode so tapping them gives clear feedback.
			RocoEdgeOfficialTextureButton.set_disabled_state(card, busy)
			card.set_chosen(badge > 0, true)
			card.set_order_badge(badge, inherited)
			card.set_dimmed(badge == 0)
			var extra := "\n遗传技能锁定在原槽位，不能取消、移动或替换" if inherited else ""
			_hover.set_item(card, title, RocoEdgeTooltipBubble.skill_record_description(info) + extra)
		else:
			RocoEdgeOfficialTextureButton.set_disabled_state(card, busy or inherited)
			card.set_chosen(index == _slot)
			card.set_order_badge(0)
			card.set_dimmed(false)
			var extra := "\n遗传技能不能替换" if inherited else ""
			_hover.set_item(card, title, RocoEdgeTooltipBubble.skill_record_description(info) + extra)

func _update_choices() -> void:
	var busy := _submitting or _mutation_busy() or _pool_overflow
	var is_order := _mode == RocoEdgeBagSkillPlan.Mode.ORDER
	for button: RocoEdgeOfficialSkillCard in _choices:
		var skill_id := int(button.get_meta("skill_id", 0))
		RocoEdgeOfficialTextureButton.set_disabled_state(button, busy)
		if is_order:
			var badge := _plan.slot_of(skill_id)
			button.set_chosen(badge > 0, true)
			button.set_order_badge(badge, false)
			button.set_dimmed(false)
		else:
			button.set_chosen(skill_id > 0 and skill_id == _selected_skill)
			button.set_order_badge(0)
			button.set_dimmed(false)

func _update_apply() -> void:
	var busy := _submitting or _mutation_busy() or _pool_overflow
	if _mode == RocoEdgeBagSkillPlan.Mode.ORDER:
		$Panel/Apply.visible = false
		$Panel/Add.visible = false
		_reset_order.visible = true
		_save_order.visible = true
		_reset_order.disabled = _pet == null or busy or not _plan.is_dirty()
		var validation := _preview_plan()
		RocoEdgeOfficialTextureButton.set_disabled_state(
			_save_order,
			_pet == null or busy or validation == null or not validation.can_save(),
		)
		return
	_reset_order.visible = false
	_save_order.visible = false
	var adding := _pet != null and _pet.skills().size() < 4
	var locked := not adding and _pet != null and _slot < _pet.skills().size() and _pet.skills()[_slot].inherited() != 0
	$Panel/Apply.visible = not adding
	$Panel/Add.visible = adding
	RocoEdgeOfficialTextureButton.set_disabled_state($Panel/Apply, _pet == null or _selected_skill <= 0 or busy or locked)
	RocoEdgeOfficialTextureButton.set_disabled_state($Panel/Add, _pet == null or _selected_skill <= 0 or busy)

func _refresh_status() -> void:
	if not _status_notice.is_empty():
		_write_status(_status_notice, _status_tone)
		return
	if _pet == null:
		_write_status("", StatusTone.INFO)
		return
	if _submitting or _mutation_busy():
		_write_status("正在按顺序保存技能…" if _mode == RocoEdgeBagSkillPlan.Mode.ORDER else "正在保存技能…", StatusTone.INFO)
		return
	if _mode == RocoEdgeBagSkillPlan.Mode.SWAP:
		if not _pool_loaded:
			_write_status("正在读取可用技能…", StatusTone.INFO)
		elif _choices.is_empty():
			_write_status("暂无可用技能", StatusTone.INFO)
		else:
			_write_status("", StatusTone.INFO)
		return
	var validation := _preview_plan()
	if validation == null:
		_write_status("", StatusTone.INFO)
		return
	match validation.kind():
		RocoEdgeBagSkillPlanValidationKind.UNCHANGED:
			if not _pool_loaded:
				_write_status("正在读取可用技能…（可先点击左侧卡片编排顺序）", StatusTone.INFO)
			else:
				_write_status("编号排序：点击左右技能取消或按 1-4 编号重排", StatusTone.INFO)
		RocoEdgeBagSkillPlanValidationKind.EMPTY:
			_write_status("请按顺序点击要携带的技能（1-4 号位）", StatusTone.WARNING)
		RocoEdgeBagSkillPlanValidationKind.GAP:
			_write_status("请补齐 %d 号空槽（%s）" % [validation.missing_slot(), _format_plan_preview()], StatusTone.WARNING)
		RocoEdgeBagSkillPlanValidationKind.REDUCED_COUNT:
			_write_status(
				"不支持减少已学技能数量（当前 %d 个，已选 %d 个）" % [validation.current_count(), validation.selected_count()],
				StatusTone.WARNING,
			)
		RocoEdgeBagSkillPlanValidationKind.POOL_LOADING:
			_write_status("正在读取可用技能…就绪后可保存（%s）" % _format_plan_preview(), StatusTone.INFO)
		RocoEdgeBagSkillPlanValidationKind.TRANSIT_MISSING:
			_write_status("技能池缺少中转技能，无法调整已有技能顺序", StatusTone.WARNING)
		RocoEdgeBagSkillPlanValidationKind.READY:
			_write_status("目标顺序：%s（点击保存）" % _format_plan_preview(), StatusTone.INFO)
		RocoEdgeBagSkillPlanValidationKind.INVALID:
			var message := str(validation.message())
			_write_status(message if not message.is_empty() else "技能方案当前不可用，请调整后再试", StatusTone.WARNING)

func _preview_plan() -> RocoEdgeBagSkillPlanValidation:
	if _pet == null or _host == null:
		return null
	return _host.pet_preview_skill_plan(
		_pet.id(),
		_pet.bag_index(),
		PackedInt32Array(_plan.slots()),
	) as RocoEdgeBagSkillPlanValidation


func _format_plan_preview() -> String:
	var slots := _plan.slots()
	var current_count := _plan.current_ids().size()
	var last_slot := current_count - 1
	for index: int in range(slots.size()):
		if slots[index] > 0 and index > last_slot:
			last_slot = index
	var parts: Array[String] = []
	for index: int in range(last_slot + 1):
		var skill_id := slots[index]
		if skill_id <= 0:
			parts.append("%d.[空]" % (index + 1))
		else:
			var label := _catalog.skill_name(skill_id) if _catalog != null else str(skill_id)
			parts.append("%d.%s" % [index + 1, label])
	return "  ".join(parts)

func _set_status_notice(text: String, tone: StatusTone) -> void:
	_status_notice = text
	_status_tone = tone

func _clear_status_notice() -> void:
	_status_notice = ""
	_status_tone = StatusTone.INFO

func _write_status(text: String, tone: StatusTone) -> void:
	_status.text = text
	var color := STATUS_COLOR_INFO
	match tone:
		StatusTone.SUCCESS: color = STATUS_COLOR_SUCCESS
		StatusTone.WARNING: color = STATUS_COLOR_WARNING
		StatusTone.ERROR: color = STATUS_COLOR_ERROR
		_: color = STATUS_COLOR_INFO
	_status.add_theme_color_override("font_color", color)

func _mutation_busy() -> bool:
	return _host != null and _host.pending_operation(RocoEdgeRequestOperation.SKILL_SWITCH)

func _update_scroll() -> void:
	if _pool_scroll != null:
		_pool_scroll.sync()

func _hide_pool_tooltip() -> void:
	_hover.hide_tip()

func _visible_choice_count() -> int:
	return _choices.filter(func(card: RocoEdgeOfficialSkillCard) -> bool: return card.visible).size()

func _apply() -> void:
	if _mode != RocoEdgeBagSkillPlan.Mode.SWAP: return
	if _pet == null or _selected_skill <= 0 or _submitting or _mutation_busy(): return
	if ($Panel/Add.disabled if _pet.skills().size() < 4 else $Panel/Apply.disabled): return
	if not _current_target():
		close()
		return
	var admission: RocoEdgeRequestAdmission = _host.pet_add_skill(_pet.id(), _pet.bag_index(), _selected_skill) if _pet.skills().size() < 4 else _host.pet_switch_skill(_pet.id(), _pet.bag_index(), _slot + 1, _selected_skill)
	if not admission.is_accepted():
		_set_status_notice(admission.refusal_text(), StatusTone.ERROR)
		_refresh_status()
		return
	_submitting = true
	_awaiting_save_result = true
	_set_status_notice("正在保存技能…", StatusTone.INFO)
	_refresh_presentation()

func _save_order_plan() -> void:
	if _mode != RocoEdgeBagSkillPlan.Mode.ORDER: return
	if _pet == null or _submitting or _mutation_busy() or _save_order.disabled: return
	var validation := _preview_plan()
	if validation == null or not validation.can_save():
		_refresh_presentation()
		return
	if not _current_target():
		close()
		return
	var admission: RocoEdgeRequestAdmission = _host.pet_apply_skill_plan(_pet.id(), _pet.bag_index(), validation.target_ids())
	if not admission.is_accepted():
		_set_status_notice(admission.refusal_text(), StatusTone.ERROR)
		_refresh_status()
		return
	_submitting = true
	_awaiting_save_result = true
	_pending_failure_refresh = false
	_pending_failure_message = ""
	_set_status_notice("正在按顺序保存技能…", StatusTone.INFO)
	_refresh_presentation()

func _on_roster(_id: int, operation: int, spirits: Array[RocoEdgeSpirit]) -> void:
	if not visible or _pet == null: return
	if not _current_target():
		close()
		return
	if _pending_failure_refresh and operation == RocoEdgeRequestOperation.BAG:
		var failure_text := _pending_failure_message
		_pending_failure_refresh = false
		_pending_failure_message = ""
		for pet: RocoEdgeSpirit in spirits:
			if pet.bag_index() == _pet.bag_index():
				_open_for_pet(pet, failure_text + "；已刷新当前实际技能", StatusTone.ERROR)
				return
		close()
		return
	if _submitting and operation != RocoEdgeRequestOperation.SKILL_SWITCH: return
	var saved := _awaiting_save_result and operation == RocoEdgeRequestOperation.SKILL_SWITCH
	for pet: RocoEdgeSpirit in spirits:
		if pet.bag_index() == _pet.bag_index():
			if not saved and operation != RocoEdgeRequestOperation.SKILL_SWITCH and _same_pet_skills(_pet, pet):
				_pet = pet
				return
			_open_for_pet(pet, "技能已更新" if saved else "", StatusTone.SUCCESS if saved else StatusTone.INFO)
			return

static func _same_pet_skills(left: RocoEdgeSpirit, right: RocoEdgeSpirit) -> bool:
	if left == null or right == null:
		return false
	var a := left.skills()
	var b := right.skills()
	if a.size() != b.size():
		return false
	for index: int in range(a.size()):
		if a[index].id() != b[index].id() or a[index].pp() != b[index].pp() or a[index].inherited() != b[index].inherited():
			return false
	return true

func _on_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if not visible: return
	if operation == RocoEdgeRequestOperation.BAG and _pending_failure_refresh:
		var failure_text := _pending_failure_message
		_pending_failure_refresh = false
		_pending_failure_message = ""
		_set_status_notice(failure_text + "；刷新背包失败，请关闭后重试", StatusTone.ERROR)
		_refresh_presentation()
		return
	if operation == RocoEdgeRequestOperation.SKILL_POOL:
		_pool_loaded = false
		_set_status_notice(message, StatusTone.ERROR)
		_refresh_presentation()
		return
	if operation != RocoEdgeRequestOperation.SKILL_SWITCH:
		return
	_submitting = false
	_awaiting_save_result = false
	_selected_skill = 0
	if _mode == RocoEdgeBagSkillPlan.Mode.ORDER and _host != null:
		_pending_failure_message = message
		_pending_failure_refresh = true
		_set_status_notice(message + "（正在刷新实际技能…）", StatusTone.ERROR)
		_refresh_presentation()
		for button: RocoEdgeOfficialSkillCard in _choices:
			RocoEdgeOfficialTextureButton.set_disabled_state(button, true)
		var refresh_admission: RocoEdgeRequestAdmission = _host.pet_refresh_bag()
		if not refresh_admission.is_accepted():
			_pending_failure_refresh = false
			_pending_failure_message = ""
			_set_status_notice(message + "；未能刷新背包，请关闭后手动刷新", StatusTone.ERROR)
			_refresh_status()
		return
	_set_status_notice(message, StatusTone.ERROR)
	_refresh_presentation()
	# Re-query on the next open rather than keeping stale enabled choices after a rejection.
	for button: RocoEdgeOfficialSkillCard in _choices:
		RocoEdgeOfficialTextureButton.set_disabled_state(button, true)
