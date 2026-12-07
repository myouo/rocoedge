extends Control
class_name RocoEdgeBagSkillChooser

const SKILL_CARD_SCENE: PackedScene = preload("res://Scenes/OfficialSkillCard.tscn")
const MAX_CHOICE_CAPACITY := 256
const IDLE_CHOICE_KEEP := 16

var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _catalog: RocoEdgeOfficialCatalog
var _deferred: RocoEdgeDeferredUiImages = null
var _pet: RocoEdgeSpirit
var _slot := 0
var _selected_skill := 0
var _submitting := false
var _choices: Array[RocoEdgeOfficialSkillCard] = []
var _choice_pool: RocoEdgeScenePool
@onready var _hover: RocoEdgeOfficialItemTooltip = $ItemTooltip
@onready var _slots: Array[RocoEdgeOfficialSkillCard] = [
	$Panel/Slots/Slot0 as RocoEdgeOfficialSkillCard,
	$Panel/Slots/Slot1 as RocoEdgeOfficialSkillCard,
	$Panel/Slots/Slot2 as RocoEdgeOfficialSkillCard,
	$Panel/Slots/Slot3 as RocoEdgeOfficialSkillCard,
]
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
	$Panel/PoolUp.pressed.connect(_pool_scroll.scroll.bind(-0.1))
	$Panel/PoolDown.pressed.connect(_pool_scroll.scroll.bind(0.1))
	$Panel/Scroll.get_v_scroll_bar().value_changed.connect(func(_value: float) -> void: _update_scroll())
	$Panel/PoolHandle.mouse_filter = Control.MOUSE_FILTER_STOP
	$Panel/PoolHandle.gui_input.connect(Callable(_pool_scroll, "handle_input"))
	for index in range(_slots.size()):
		_slots[index].pressed.connect(_select_slot.bind(index))
	_update_scroll()

func _on_choice_created(node: Node) -> void:
	var card := node as RocoEdgeOfficialSkillCard
	if card == null: return
	card.pressed.connect(func() -> void: _select_skill(int(card.get_meta("skill_id", 0))))
	if _touch_scroll != null:
		_touch_scroll.watch(card)

func _on_choice_reset(node: Node) -> void:
	var card := node as RocoEdgeOfficialSkillCard
	if card == null: return
	card.hide()
	card.set_chosen(false)
	card.set_meta("skill_id", 0)
	RocoEdgeOfficialTextureButton.set_disabled_state(card, false)

func _acquire_choices(count: int) -> bool:
	_clear_choices()
	if _choice_pool == null or count > _choice_pool.max_capacity():
		return false
	for index in range(count):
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

func open(pet: RocoEdgeSpirit) -> void:
	_pet = pet
	_slot = 0
	_selected_skill = 0
	_submitting = false
	_clear_choices()
	visible = pet != null
	if not visible: return
	_update_slots()
	_query()

func close() -> void:
	visible = false
	_clear_choices()
	if _choice_pool != null: _choice_pool.trim_idle(IDLE_CHOICE_KEEP)
	if _pool_scroll != null: _pool_scroll.release()
	if _touch_scroll != null: _touch_scroll.cancel()
	if _hover != null: _hover.hide_tip()
	_pet = null
	_selected_skill = 0
	_submitting = false
	_update_apply()

func _exit_tree() -> void:
	bind(null, _catalog)
	if _choice_pool != null:
		_choice_pool.dispose()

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
		$Panel/Status.text = "正在保存技能…"
		_update_apply()
		return
	$Panel/Status.text = "正在读取可用技能…"
	if not _host.pet_query_skill_pool(_pet.id(), _pet.bag_index()) and not _host.pending_operation(RocoEdgeRequestOperation.SKILL_POOL):
		$Panel/Status.text = "读取技能失败，请关闭后重试"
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
	var equipped: Array[int] = []
	for skill: RocoEdgeSpiritSkill in _pet.skills(): equipped.append(skill.id())
	var options: Array[RocoEdgeSpiritSkillOption] = []
	for option: RocoEdgeSpiritSkillOption in pool.options():
		if not equipped.has(option.id()): options.append(option)
	var count := options.size()
	if not _acquire_choices(count):
		$Panel/Status.text = "可学习技能超过场景容量，请更新客户端。"
		_update_apply()
		return
	for index in range(count):
		var option: RocoEdgeSpiritSkillOption = options[index]
		var skill_id: int = option.id()
		var definition := _catalog.skill(skill_id)
		var button := _choices[index]
		button.set_meta("skill_id", skill_id)
		button.show()
		RocoEdgeOfficialTextureButton.set_disabled_state(button, _submitting)
		button.show_skill(skill_id, option.pp(), definition)
		_hover.set_item(button, "", RocoEdgeTooltipBubble.skill_record_description(definition))
	$Panel/Scroll/Pool.custom_minimum_size.y = maxf(532, count * 130 + 15)
	$Panel/Scroll.scroll_vertical = 0
	_update_scroll()
	if count > 0: _select_skill(int(_choices[0].get_meta("skill_id")))
	$Panel/Status.text = "" if not options.is_empty() else "暂无可用技能"
	_update_apply()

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

func _select_slot(index: int) -> void:
	if _submitting or _mutation_busy() or _pet == null: return
	_slot = index
	_update_slots()

func _update_slots() -> void:
	var skills := _pet.skills()
	for index in range(_slots.size()):
		var occupied := index < skills.size()
		var card := _slots[index]
		card.visible = occupied
		RocoEdgeOfficialTextureButton.set_disabled_state(card, _submitting or _mutation_busy() or not occupied or skills[index].inherited() != 0)
		card.set_chosen(index == _slot)
		if occupied:
			var info := _catalog.skill(skills[index].id())
			var name := card.show_skill(skills[index].id(), skills[index].pp(), info)
			_hover.set_item(card, name, RocoEdgeTooltipBubble.skill_record_description(info) + ("\n遗传技能不能替换" if skills[index].inherited() != 0 else ""))
	_update_apply()

func _select_skill(skill_id: int) -> void:
	if _submitting or _mutation_busy(): return
	_selected_skill = skill_id
	for button in _choices: button.set_chosen(int(button.get_meta("skill_id")) == skill_id)
	_update_apply()

func _update_apply() -> void:
	var adding := _pet != null and _pet.skills().size() < 4
	var locked := not adding and _pet != null and _slot < _pet.skills().size() and _pet.skills()[_slot].inherited() != 0
	$Panel/Apply.visible = not adding
	$Panel/Add.visible = adding
	RocoEdgeOfficialTextureButton.set_disabled_state($Panel/Apply, _pet == null or _selected_skill <= 0 or _submitting or _mutation_busy() or locked)
	RocoEdgeOfficialTextureButton.set_disabled_state($Panel/Add, _pet == null or _selected_skill <= 0 or _submitting or _mutation_busy())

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
	if _pet == null or _selected_skill <= 0 or _submitting or _mutation_busy(): return
	if ($Panel/Add.disabled if _pet.skills().size() < 4 else $Panel/Apply.disabled): return
	if not _current_target():
		close()
		return
	var admission: RocoEdgeRequestAdmission = _host.pet_add_skill(_pet.id(), _pet.bag_index(), _selected_skill) if _pet.skills().size() < 4 else _host.pet_switch_skill(_pet.id(), _pet.bag_index(), _slot + 1, _selected_skill)
	if not admission.is_accepted():
		$Panel/Status.text = admission.refusal_text()
		return
	_submitting = true
	$Panel/Status.text = "正在保存技能…"
	_update_slots()
	for button in _choices: RocoEdgeOfficialTextureButton.set_disabled_state(button, true)

func _on_roster(_id: int, operation: int, spirits: Array[RocoEdgeSpirit]) -> void:
	if not visible or _pet == null: return
	if not _current_target():
		close()
		return
	if _submitting and operation != RocoEdgeRequestOperation.SKILL_SWITCH: return
	for pet in spirits:
		if pet.bag_index() == _pet.bag_index():
			open(pet)
			return

func _on_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if not visible or operation not in [RocoEdgeRequestOperation.SKILL_POOL, RocoEdgeRequestOperation.SKILL_SWITCH]: return
	_submitting = false
	_selected_skill = 0
	$Panel/Status.text = message
	_update_slots()
	# Re-query on the next open rather than keeping stale enabled choices after a rejection.
	for button in _choices: RocoEdgeOfficialTextureButton.set_disabled_state(button, true)
