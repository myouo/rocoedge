extends Control
class_name RocoEdgeBagSkillStonePanel

const SKILL_CARD_SCENE: PackedScene = preload("res://Scenes/OfficialSkillCard.tscn")
const MAX_CARD_CAPACITY := 256
const IDLE_CARD_KEEP := 16

var _host: Variant = null
var _catalog: RocoEdgeOfficialCatalog
var _deferred: RocoEdgeDeferredUiImages = null
var _binding := RocoEdgeHostBinding.new()
var _pet: RocoEdgeSpirit
var _item_id := 0
var _state: RocoEdgeSkillStoneState
var _ticket: RocoEdgeRequestTicket
var _old_skill := 0
var _new_skill := 0
var _cards: Array[RocoEdgeOfficialSkillCard] = []
var _card_pool: RocoEdgeScenePool
var _slots: Array[RocoEdgeOfficialSkillCard] = []
var _pool_scroll: RocoEdgeBagPoolScroll

func _ready() -> void:
	for index in range(4):
		var card := get_node("Panel/Slots/Slot%d" % index) as RocoEdgeOfficialSkillCard
		_slots.append(card)
		card.pressed.connect(_choose_old.bind(index))
	_card_pool = RocoEdgeScenePool.new(
		SKILL_CARD_SCENE,
		$Panel/Scroll/Pool,
		MAX_CARD_CAPACITY,
		_on_card_created,
		_on_card_reset,
	)
	$Panel/Close.pressed.connect(close)
	$Panel/Apply.pressed.connect(_confirm)
	$Panel/Add.pressed.connect(_confirm)
	$Confirmation.confirmed.connect(_submit)
	$Confirmation.cancelled.connect(func() -> void:
		if _state == null or _state.phase() == RocoEdgeSkillStonePhase.READY_TO_LEARN: close()
	)
	$Notice.confirmed.connect(func() -> void:
		if _state == null or _state.phase() != RocoEdgeSkillStonePhase.CHOOSE_REPLACEMENT: close()
	)
	$Panel/Add.hide()
	_pool_scroll = RocoEdgeBagPoolScroll.new($Panel, Callable(self, "_hide_pool_tooltip"), Callable(self, "_visible_card_count"))
	$Panel/PoolUp.pressed.connect(_pool_scroll.scroll.bind(-0.1))
	$Panel/PoolDown.pressed.connect(_pool_scroll.scroll.bind(0.1))
	$Panel/Scroll.get_v_scroll_bar().value_changed.connect(func(_value: float) -> void: _update_scroll())
	$Panel/PoolHandle.gui_input.connect(Callable(_pool_scroll, "handle_input"))
	_update_scroll()
	hide()

func _on_card_created(node: Node) -> void:
	var card := node as RocoEdgeOfficialSkillCard
	if card == null: return
	card.pressed.connect(func() -> void: _choose_new(int(card.get_meta("skill_id", 0))))

func _on_card_reset(node: Node) -> void:
	var card := node as RocoEdgeOfficialSkillCard
	if card == null: return
	card.hide()
	card.set_meta("skill_id", 0)
	card.set_chosen(false)
	card.set_order_badge(0)
	card.set_dimmed(false)
	card.disabled = false

func _clear_cards() -> void:
	# Detach before hiding or destroying cards so the image owner never keeps a
	# visibility observer on a pooled card that may be dismissed later.
	if _deferred != null and is_node_ready():
		_deferred.detach_subtree($Panel/Scroll/Pool)
	_cards.clear()
	if _card_pool != null:
		_card_pool.release_all()

func _acquire_cards(count: int) -> bool:
	_clear_cards()
	if _card_pool == null or count > _card_pool.max_capacity():
		return false
	for index in range(count):
		var card := _card_pool.acquire(false) as RocoEdgeOfficialSkillCard
		if card == null:
			_clear_cards()
			return false
		card.name = "Choice%d" % index
		card.position = Vector2(9, 15 + index * 130)
		if _deferred != null: _deferred.attach_subtree(card)
		_cards.append(card)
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
	if _host == null:
		return
	_binding.connect_to(host, &"pet_skill_stone_ready", _on_ready, CONNECT_DEFERRED)
	_binding.connect_to(host, &"pet_command_failed", _on_failed, CONNECT_DEFERRED)
	_binding.connect_to(host, &"account_state_changed", _on_account_state_changed, CONNECT_DEFERRED)


func _on_account_state_changed() -> void:
	if _host == null or (_host.has_method("account_session_online") and not bool(_host.account_session_online())):
		on_session_disconnected()


func on_session_disconnected() -> void:
	if _ticket == null:
		return
	_ticket = null
	if visible:
		_show_notice("会话已断开，请重新连接后重试。")
		_render()


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or _ticket == null:
		return
	var key := event as InputEventKey
	if key != null and key.pressed and key.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()

func open(pet: RocoEdgeSpirit, item_id: int) -> void:
	close()
	if pet == null or _host == null: return
	_pet = pet
	_item_id = item_id
	show()
	$Panel.hide()
	$Panel/Apply.disabled = true
	_ticket = _host.pet_query_skill_stone(pet.id(), pet.caught_time(), pet.bag_index(), item_id)
	_show_notice("正在检查技能石使用条件…", _ticket != null)
	if _ticket == null: _show_notice("当前无法读取技能石，请刷新后重试。")
	_render()

func close() -> void:
	hide()
	_pet = null
	_state = null
	_ticket = null
	_old_skill = 0
	_new_skill = 0
	if _pool_scroll != null: _pool_scroll.release()
	if is_node_ready():
		$Confirmation.close()
		$Notice.close()
		$ItemTooltip.hide_tip()
		_render()
	if _card_pool != null: _card_pool.trim_idle(IDLE_CARD_KEEP)

func sync_pet(pet: RocoEdgeSpirit) -> void:
	if visible and (pet == null or _pet == null or pet.id() != _pet.id() or pet.caught_time() != _pet.caught_time() or pet.bag_index() != _pet.bag_index()): close()

func _on_ready(request_id: int, state: RocoEdgeSkillStoneState) -> void:
	if not visible or _ticket == null or request_id != _ticket.request_id() or _pet == null: return
	_ticket = null
	if state.spirit_id() != _pet.id() or state.caught_time() != _pet.caught_time() or state.position() != _pet.bag_index() or state.item_id() != _item_id:
		_show_notice("目标宠物已变更，请重新打开技能石面板。")
		_render()
		return
	$Notice.close()
	_state = state
	_old_skill = 0
	_new_skill = 0
	$Panel/Scroll.scroll_vertical = 0
	var phase: int = state.phase()
	if not _known_phase(phase):
		push_warning("Unknown skill stone phase %d" % phase)
		_render()
		return
	match phase:
		RocoEdgeSkillStonePhase.READY_TO_LEARN:
			$Panel/Status.text = "确认使用一个技能石学习技能。"
			$Confirmation.open_message("技能石", "确定消耗 1 个技能石，为【%s】学习技能吗？" % _catalog.pet_name(_pet.id()), true)
		RocoEdgeSkillStonePhase.CHOOSE_REPLACEMENT:
			$Panel/Status.text = "请选择新技能和要替换的携带技能。"
		RocoEdgeSkillStonePhase.LEARNED:
			$Panel/Status.text = "技能学习成功。"
			var refreshed: bool = _host.pet_refresh_bag().is_accepted()
			refreshed = _host.pet_refresh_items().is_accepted() and refreshed
			_show_notice("技能学习成功。" if refreshed
				else "技能学习成功，但背包刷新未能提交，请稍后重试。")
	_render()

func _known_phase(phase: int) -> bool:
	return phase in [
		RocoEdgeSkillStonePhase.READY_TO_LEARN,
		RocoEdgeSkillStonePhase.CHOOSE_REPLACEMENT,
		RocoEdgeSkillStonePhase.LEARNED,
	]

func _render() -> void:
	if not is_node_ready(): return
	if _state != null and not _known_phase(_state.phase()):
		$Panel.visible = false
		$Panel/Status.text = "未知技能石状态 #%d" % _state.phase()
		$Panel/Add.visible = false
		$Panel/Apply.visible = false
		RocoEdgeOfficialTextureButton.set_disabled_state($Panel/Apply, true)
		RocoEdgeOfficialTextureButton.set_disabled_state($Panel/Add, true)
		_clear_cards()
		return
	$Panel.visible = _state != null and _state.phase() == RocoEdgeSkillStonePhase.CHOOSE_REPLACEMENT
	var current: Array[RocoEdgeSkillStoneSkill] = []
	var candidates: Array[RocoEdgeSkillStoneSkill] = []
	if _state != null:
		current = _state.current()
		candidates = _state.candidates()
	var overflow := current.size() > _slots.size() or (_card_pool != null and candidates.size() > _card_pool.max_capacity())
	if overflow: $Panel/Status.text = "服务器技能列表超过场景容量，无法安全确认。"
	for index in range(_slots.size()):
		var card := _slots[index]
		card.visible = index < current.size() and not overflow
		if card.visible:
			var skill := current[index]
			var definition := _catalog.skill(skill.skill_id())
			var name := card.show_skill(skill.skill_id(), skill.pp(), definition)
			card.set_meta("skill_id", skill.skill_id())
			card.set_chosen(skill.skill_id() == _old_skill)
			card.disabled = _ticket != null or _state.phase() != RocoEdgeSkillStonePhase.CHOOSE_REPLACEMENT
			$ItemTooltip.set_item(card, name, RocoEdgeTooltipBubble.skill_record_description(definition))
		else:
			card.set_meta("skill_id", 0)
			card.set_chosen(false)
	if overflow or candidates.is_empty():
		_clear_cards()
	elif _acquire_cards(candidates.size()):
		for index in range(candidates.size()):
			var card := _cards[index]
			var skill := candidates[index]
			var candidate := _catalog.skill(skill.skill_id())
			card.visible = true
			card.show_skill(skill.skill_id(), skill.pp(), candidate)
			card.set_meta("skill_id", skill.skill_id())
			card.set_chosen(skill.skill_id() == _new_skill)
			card.disabled = _ticket != null or _state.phase() != RocoEdgeSkillStonePhase.CHOOSE_REPLACEMENT
			$ItemTooltip.set_item(card, "", RocoEdgeTooltipBubble.skill_record_description(candidate))
	else:
		overflow = true
		$Panel/Status.text = "服务器技能列表超过场景容量，无法安全确认。"
	var ready := _state != null and not overflow and _ticket == null and (_state.phase() == RocoEdgeSkillStonePhase.READY_TO_LEARN or _state.phase() == RocoEdgeSkillStonePhase.CHOOSE_REPLACEMENT and _old_skill > 0 and _new_skill > 0 and _old_skill != _new_skill)
	RocoEdgeOfficialTextureButton.set_disabled_state($Panel/Apply, not ready)
	RocoEdgeOfficialTextureButton.set_disabled_state($Panel/Add, not ready)
	$Panel/Add.visible = _state != null and _state.phase() == RocoEdgeSkillStonePhase.READY_TO_LEARN
	$Panel/Apply.visible = not $Panel/Add.visible
	$Panel/Scroll/Pool.custom_minimum_size.y = maxf(532, candidates.size() * 130 + 15)
	_update_scroll()

func _update_scroll() -> void:
	if _pool_scroll != null:
		_pool_scroll.sync()

func _hide_pool_tooltip() -> void:
	$ItemTooltip.hide_tip()

func _visible_card_count() -> int:
	return _cards.filter(func(card: RocoEdgeOfficialSkillCard) -> bool: return card.visible).size()

func _choose_old(index: int) -> void:
	if _ticket != null or index >= _slots.size() or _slots[index].disabled or not _slots[index].visible: return
	_old_skill = int(_slots[index].get_meta("skill_id", 0))
	_render()

func _choose_new(id: int) -> void:
	if _ticket != null or _state == null or _state.phase() != RocoEdgeSkillStonePhase.CHOOSE_REPLACEMENT: return
	_new_skill = id
	_render()

func _confirm() -> void:
	if _state == null or _pet == null: return
	if ($Panel/Add.disabled if _state.phase() == RocoEdgeSkillStonePhase.READY_TO_LEARN else $Panel/Apply.disabled): return
	var message := "确定消耗1个技能石，为【%s】学习技能吗？" % _catalog.pet_name(_pet.id())
	if _state.phase() == RocoEdgeSkillStonePhase.CHOOSE_REPLACEMENT:
		message = "确定消耗1个技能石，将【%s】替换为【%s】吗？" % [_catalog.skill(_old_skill).name, _catalog.skill(_new_skill).name]
	$Confirmation.open_message("", message, true)

func _submit() -> void:
	if _state == null or _pet == null or _ticket != null: return
	_ticket = _host.pet_apply_skill_stone(_state, _old_skill, _new_skill)
	$Panel/Status.text = "正在确认技能学习…" if _ticket != null else "请求未能提交，请重试。"
	if _state.phase() == RocoEdgeSkillStonePhase.READY_TO_LEARN:
		_show_notice("正在确认技能学习…" if _ticket != null else "请求未能提交，请重新打开后重试。", _ticket != null)
	_render()

func _show_notice(message: String, pending := false) -> void:
	$Notice.open_message("技能石", message)
	RocoEdgeOfficialTextureButton.set_disabled_state($Notice/Okay, pending)

func _on_failed(request_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if not visible or operation not in [RocoEdgeRequestOperation.SKILL_STONE_PREVIEW, RocoEdgeRequestOperation.SKILL_STONE_APPLY] or _ticket == null or request_id != _ticket.request_id(): return
	_ticket = null
	if operation == RocoEdgeRequestOperation.SKILL_STONE_APPLY:
		_state = null
		message += "\n请重新打开技能石面板，核对宠物技能和库存后再使用。"
	$Panel/Status.text = message
	_show_notice(message)
	_render()

func _exit_tree() -> void:
	bind(null, _catalog)
	if _card_pool != null:
		_card_pool.dispose()
