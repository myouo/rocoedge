extends RocoEdgeOfficialWindow
class_name RocoEdgeOfficialMemoryChallenge

signal bag_requested
## 意见反馈是浏览器入口，不经过宿主的请求通道：窗口只说「玩家点了」，由外壳打开官方问卷。
signal feedback_requested

## 回忆挑战赛：`ui3992.swf` 的 `UIResMain`。六个上阵槽位、匹配弹窗、规则页、禁赛页和战果提示。
##
## 行为逐条对应 `UIMain.as` 与 `mainUI/UserInfoPanel.as`：打开即查询；`btnStart` 在槽位不足时
## 只弹官方的「上阵宠物数量不足」；匹配回包只在还处于匹配中时处理（取消之后迟到的回包直接丢弃，
## 与官方 `canGet` 一致）；开战类型由共享应用层按服务端的 `type` 决定，窗口读不到 `type`。
##
## 刻意保留的缺口见 `docs/research/beginner-memory/behaviour.md`：兑换商店的 CGI 当前 404、
## 没有成功回包，所以面板永不显示。规则页与羁绊正文使用归档的 `ConditionConfig.xml`：
## 18 条 `Name/Condition/Des` 由共享表投影，规则页按官方 `canSeeNum = 3` 滚动显示。
##
## 战果推送到达宿主后只发 `combat_finished`，不自动消费：窗口若已经卸载，战果留在会话里，
## 下次打开时由 `open` 取一次并提示。

## `ConditionPanel.as` 的 `canSeeNum`：3 行可见，另加一行滚动缓冲。
const RULES_VISIBLE_ROWS := 3

var _view: RocoEdgeMemoryChallengeSceneBindings
var _port: RocoEdgeMemoryChallengePort = null

var _matching := false
var _match_seconds := 0
var _answered := false
var _slot_count := 0
var _slots: Array[RocoEdgeMemoryChallengeSlot] = []

## 提示框唯一带后续动作的行是战果提示，而它的后续只是关掉提示本身；保持这个字段是为了让
## 两个出口（确认/取消）走同一条路径。
var _alert_action := Callable()

## 规则页拖动块。官方 `CtlScrollBar` 在按下 `btnBar` 后监听 stage 的移动和抬起；
## Godot 里用 `_input` 捕获拖动期间的指针，避免离开 33px 宽的拖动块后丢事件。
var _rules_dragging := false
var _rules_grab_offset := 0.0


func _ready() -> void:
	_collect()
	_reset_rules_page()
	_view.rules_thumb.gui_input.connect(_on_rules_thumb_input)
	_view.rules_scroll.gui_input.connect(_on_rules_scroll_input)
	_view.alert.confirmed.connect(_on_alert_dismissed)
	_view.alert.cancelled.connect(_on_alert_dismissed)
	_view.clock.timeout.connect(_tick)
	_view.matching_delay.timeout.connect(_reveal_matching)
	_view.close_button.pressed.connect(_dismiss_layer)
	_view.bans_close_button.pressed.connect(func() -> void: _view.bans_rule.visible = false)
	_view.introduce_close_button.pressed.connect(_close_rules)
	_view.cancel_match_button.pressed.connect(_cancel_match)
	_view.start_button.pressed.connect(_press_start)
	_view.show_bans_button.pressed.connect(func() -> void: _view.bans_rule.visible = true)
	_view.show_introduce_button.pressed.connect(func() -> void: _view.introduce.visible = true)
	_view.storage_button.pressed.connect(_open_bag)
	_view.link_button.pressed.connect(func() -> void: feedback_requested.emit())
	for button: RocoEdgeOfficialTextureButton in _view.recovery_buttons:
		button.pressed.connect(_recover_spirits)
	for frame in _view.fetters_tips.size():
		var tips: Control = _view.fetters_tips[frame]
		tips.mouse_entered.connect(_show_fetters_tip.bind(frame))
		tips.mouse_exited.connect(_hide_fetters_tip.bind(frame))
	var overlays: Array[Control] = [
		_view.bans_rule, _view.introduce, _view.shop, _view.matching,
	]
	for overlay: Control in overlays:
		overlay.visibility_changed.connect(_sync_dim_ring)


func _collect() -> void:
	_view = RocoEdgeMemoryChallengeSceneBindings.bind(self)


func bind(port: RocoEdgeMemoryChallengePort) -> void:
	if _port == port:
		return
	# The shell owns the adapter for the host's whole lifetime; a window only borrows it. It
	# must not detach on unbind, or closing and reopening the window leaves the same adapter
	# with a null host and every command fails through it.
	if _port != null:
		_port.info_ready.disconnect(_on_info)
		_port.match_ready.disconnect(_on_match)
		_port.cancel_completed.disconnect(_on_cancel_completed)
		_port.battle_result_received.disconnect(_on_battle_result)
		_port.combat_finished.disconnect(_on_combat_finished)
		_port.request_failed.disconnect(_on_request_failed)
		_port.recovery_completed.disconnect(_on_recovery_completed)
		_port.recovery_failed.disconnect(_on_recovery_failed)
	_port = port
	for slot in _view.slots:
		slot.portrait.bind(port.assets() if port != null else null)
	if _port != null:
		_port.info_ready.connect(_on_info)
		_port.match_ready.connect(_on_match)
		_port.cancel_completed.connect(_on_cancel_completed)
		_port.battle_result_received.connect(_on_battle_result)
		_port.combat_finished.connect(_on_combat_finished)
		_port.request_failed.connect(_on_request_failed)
		_port.recovery_completed.connect(_on_recovery_completed)
		_port.recovery_failed.connect(_on_recovery_failed)
	_reset()


## The hidden sub-panels whose deferred artwork shares this window's idle warm.
## The shell shows them with the page while it is off-screen, so opening 禁赛、
## 规则、兑换 or 匹配 is a cache hit instead of a second stream.
func warm_surfaces() -> Array[CanvasItem]:
	return [_view.bans_rule, _view.introduce, _view.shop, _view.matching]


## 打开：清掉上一轮的浮层与提示，读一次名单，并取一次可能留下的战果。取战果与查询互不阻塞，
## 没有战果时宿主什么都不发。
func open() -> void:
	visible = true
	_view.alert.close()
	_reset()
	_request_info()
	_take_result()


## 从宠物入口返回：阵容可能已经变了，而 `0x0B066D` 的名单只在开窗时读过一次。官方面板每次
## 重新显示都会重读，这里用同一次查询刷新槽位与「可携带」判定；匹配中不会走到这里
## （`_open_bag` 在匹配中直接返回）。
func resume_after_pet_page() -> void:
	if not visible or _matching:
		return
	_request_info()


## 关闭时不自动取消匹配：官方关窗也不发取消，服务端会按自己的超时处理。
func close() -> void:
	_matching = false
	_match_seconds = 0
	_end_rules_drag()
	_view.clock.stop()
	_view.matching_delay.stop()
	_view.matching.visible = false
	_view.time_elapsed.text = ""
	_alert_action = Callable()
	super()


## 官方构造函数的逐行投影：四个浮层隐藏、`fetters` 第 1 帧、规则页按活动配置填满并回到顶部。
## 兑换商店的 CGI 仍是 404，只有它保持禁用；意见反馈与一键恢复都已接到真实入口。
func _reset() -> void:
	_matching = false
	_match_seconds = 0
	_answered = false
	_slot_count = 0
	_slots.clear()
	_view.clock.stop()
	_view.matching_delay.stop()
	_view.time_elapsed.text = ""
	_view.matching.visible = false
	_view.bans_rule.visible = false
	_close_rules()
	_view.shop.visible = false
	_reset_rules_page()
	_show_frame(_view.fetters, 1)
	for index in _view.fetters_tooltips.size():
		_view.fetters_tooltips[index].visible = false
	for slot in _view.slots:
		slot.cross.visible = false
	_disable(_view.shop_button, RocoEdgeMemoryChallengeRules.SHOP_TIP)
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.link_button, false)
	_view.link_button.tooltip_text = ""
	# Before the first reply the archive is on its own VIP frame; the query then picks 1 or 2.
	_show_frame(_view.recovery, 1)
	_view.recovery.tooltip_text = ""
	_sync_dim_ring()


# --- 查询 ---------------------------------------------------------------------


func _request_info() -> void:
	if _port == null or _port.pending(RocoEdgeRequestOperation.BEGINNER_MEMORY_QUERY_INFO):
		return
	var admission: RocoEdgeRequestAdmission = _port.query_info()
	if admission != null and not admission.is_accepted():
		_tell(admission.refusal_text())


## 战果留在会话里，窗口打开时取一次。`None` 不产生回复，因此不会弹任何东西。
func _take_result() -> void:
	if _port == null or _port.pending(RocoEdgeRequestOperation.BEGINNER_MEMORY_TAKE_BATTLE_RESULT):
		return
	_port.take_battle_result()


func _on_info(info: RefCounted) -> void:
	if info == null:
		return
	_answered = true
	_slot_count = int(info.spirits.size())
	_slots.clear()
	var ids := PackedInt32Array()
	for index in mini(_slot_count, _view.slots.size()):
		var spirit: RefCounted = info.spirits[index]
		_slots.append(RocoEdgeMemoryChallengeSlot.from_info(spirit))
		ids.append(int(spirit.spirit_id))
	_render_slots(ids)
	_view.win_count.text = RocoEdgeMemoryChallengeRules.win_count(
		int(info.win_times), int(info.times))
	_view.score.text = str(int(info.score))
	_view.ban_spirits.text = RocoEdgeMemoryChallengeRules.ban_list(
		_names(info.banned_spirit_ids, true))
	_view.ban_skills.text = RocoEdgeMemoryChallengeRules.ban_list(
		_names(info.banned_skill_ids, false))
	_render_fetters(info.buff_ids, _lineup_ready(ids))
	var vip: bool = _port != null and _port.account_vip()
	_show_frame(_view.recovery, 1 if vip else 2)
	_view.recovery.tooltip_text = "" if vip \
		else RocoEdgeMemoryChallengeRules.RECOVERY_NON_VIP_TIP


## 六个槽位：有数据的填头像与等级，没有的按 `CtlList02` 的做法置空并隐藏。
func _render_slots(ids: PackedInt32Array) -> void:
	for index in _view.slots.size():
		var slot := _view.slots[index]
		if index >= _slots.size():
			slot.portrait.load_spirit_icon(0)
			slot.level.text = ""
			slot.cross.visible = false
			_view.tooltip.set_item(slot.cell, "", "")
			continue
		var record: RocoEdgeMemoryChallengeSlot = _slots[index]
		var repeated := _repeated(ids, record.spirit_id, index)
		slot.portrait.load_spirit_icon(int(RocoEdgeResourceKey.spirit_visual_id(
			record.spirit_id, record.skin)))
		slot.level.text = "Lv.%d" % record.level
		slot.cross.visible = record.shows_cross(repeated)
		_view.tooltip.set_item(slot.cell, "", record.tip(repeated))


## `CtlList02.isRepeatSpirit`：同队出现相同 petId 时两边都标记。
static func _repeated(ids: PackedInt32Array, spirit_id: int, index: int) -> bool:
	for other in ids.size():
		if other != index and ids[other] == spirit_id:
			return true
	return false


func _names(raw: Array[int], is_spirit: bool) -> PackedStringArray:
	var names := PackedStringArray()
	for value: int in raw:
		var name := (_port.spirit_name(value) if is_spirit else _port.skill_name(value)) \
			if _port != null else ""
		names.append(name if not name.is_empty() else RocoEdgeMemoryChallengeRules.unnamed(value))
	return names


## 能否真正参赛：官方要求六个槽位都是合法宠物；任意红叉或同队重复时阵容无法开战，
## 此时「已点亮」只是服务端按原始名单算出的参考值，对玩家没有意义（试玩里整套阵容都
## 编号越界，面板却点亮了水滴羁绊）。羁绊只在能参赛的阵容上显示。
func _lineup_ready(ids: PackedInt32Array) -> bool:
	if _slot_count < RocoEdgeMemoryChallengeRules.SLOT_COUNT:
		return false
	for index in _slots.size():
		var record: RocoEdgeMemoryChallengeSlot = _slots[index]
		if record.eligibility_code != RocoEdgeMemoryChallengeRules.READY:
			return false
		if _repeated(ids, record.spirit_id, index):
			return false
	return true


## `buffList` 非空且阵容可参赛 → 第 2 帧；否则第 1 帧。官方第 2 帧的正文由活动配置里的
## `Name:Des` 拼出；`buffList` 非空就是服务端对「这局羁绊已生效」的认证，所以直接展示
## 配置中的真实名称与效果。
func _render_fetters(buff_ids: Array[int], lineup_ready: bool) -> void:
	var lit := lineup_ready and not buff_ids.is_empty()
	_show_frame(_view.fetters, 2 if lit else 1)
	_view.fetters_texts[1].text = RocoEdgeMemoryChallengeRules.fetters_text(buff_ids) \
		if lit else ""


## `onResOver`：`fetters.currentFrame == 1` 时直接返回，只有有羁绊的第 2 帧才显示 `tipMc`。
## `frame` 是数组下标（0 是 Frame1），所以只有 1 响应。
func _show_fetters_tip(frame: int) -> void:
	if frame != 1:
		return
	_view.fetters_tooltips[frame].visible = true


func _hide_fetters_tip(frame: int) -> void:
	_view.fetters_tooltips[frame].visible = false


## 四个官方浮层各带一整片 60% 黑；打开任意一个，窗口区域就叠成 0.84，窗口外的边缘环跟着
## 加深，屏幕上始终只有一档暗度，不会在窗口边界露出接缝。
func _sync_dim_ring() -> void:
	var modal := _view.bans_rule.visible or _view.introduce.visible \
		or _view.shop.visible or _view.matching.visible
	var weight := RocoEdgeMemoryChallengeRules.DIM_MODAL_WEIGHT if modal \
		else RocoEdgeMemoryChallengeRules.DIM_WEIGHT
	for ring: ColorRect in _view.dim_rings:
		ring.color = Color(0.0, 0.0, 0.0, weight)


# --- 一键恢复 -----------------------------------------------------------------


## 官方 `spiritRecoveryButton`：成功弹「成功恢复所有宠物的HP和PP」并重读名单。命令与系别赛
## 共用同一条恢复全部宠物请求，VIP 由服务端裁决；这里只负责发出去和把结果说出来。
func _recover_spirits() -> void:
	if _port == null:
		_tell(NOT_SENT_NOTE)
		return
	if not _port.recover_spirits():
		_tell(RocoEdgeMemoryChallengeRules.RECOVERY_BUSY_TIP)


func _on_recovery_completed() -> void:
	_tell(RocoEdgeMemoryChallengeRules.RECOVERY_DONE)
	_request_info()


func _on_recovery_failed(message: String) -> void:
	_tell(message)


# --- 匹配 ---------------------------------------------------------------------


func _press_start() -> void:
	if _matching:
		return
	if not _answered or _slot_count < RocoEdgeMemoryChallengeRules.SLOT_COUNT:
		_tell(RocoEdgeMemoryChallengeRules.WORDS_START_SHORT)
		return
	if _port == null:
		_tell(NOT_SENT_NOTE)
		return
	_matching = true
	_match_seconds = 0
	_view.time_limit.text = str(RocoEdgeMemoryChallengeRules.MATCHING_LIMIT)
	_view.time_elapsed.text = "0"
	# 官方 `show()` 立即启动秒表，但弹窗本身要等 500ms 的 `setTimeout(toShow)` 才可见；这段
	# 空窗也属于操作反馈，取消/回包在它到期前到达时弹窗根本不会出现。
	_view.clock.start()
	_view.matching_delay.start()
	var admission: RocoEdgeRequestAdmission = _port.start_match()
	if admission == null or not admission.is_accepted():
		_matching = false
		_close_matching()
		_tell(admission.refusal_text() if admission != null else NOT_SENT_NOTE)


## `MatchingPopUp.show()` 的 500ms 延迟到期：仍在匹配才让弹窗可见（`toShow` 只检查 `res` 是否
## 还在，但取消路径已经先把它关掉，所以这里以本轮的匹配状态为准）。
func _reveal_matching() -> void:
	if _matching:
		_view.matching.visible = true


## `txtTime_0` 是作者值 30，不递减；`txtTime_1` 从 0 每秒 +1，计时器重复 999 次。
func _tick() -> void:
	_match_seconds += 1
	if _match_seconds > RocoEdgeMemoryChallengeRules.MATCH_TIMER_CAP:
		_view.clock.stop()
		return
	_view.time_elapsed.text = str(_match_seconds)


func _cancel_match() -> void:
	if _port == null:
		_tell(NOT_SENT_NOTE)
		return
	var admission: RocoEdgeRequestAdmission = _port.cancel_match()
	if admission != null and not admission.is_accepted():
		_tell(admission.refusal_text())


func _on_cancel_completed() -> void:
	_matching = false
	_close_matching()


## 匹配回包只在这一侧仍在匹配时才是本轮的答案；取消之后迟到的回包与官方 `canGet == false`
## 一样被丢弃，既不开战也不清掉本地的取消状态。
func _on_match(_matched: RefCounted) -> void:
	if not _matching:
		return
	_matching = false
	_close_matching()
	if _port == null:
		return
	var admission: RocoEdgeRequestAdmission = _port.start_battle()
	if admission == null or not admission.is_accepted():
		_tell(admission.refusal_text() if admission != null else NOT_SENT_NOTE)


func _close_matching() -> void:
	_view.clock.stop()
	_view.matching_delay.stop()
	_view.matching.visible = false
	_view.time_elapsed.text = ""


# --- 战斗 ---------------------------------------------------------------------


## 战果推送只通知；这里取结果并重新读一次名单。提示由 `_on_battle_result` 按官方分支显示。
func _on_combat_finished() -> void:
	_take_result()
	_request_info()


func _on_battle_result(result: RefCounted) -> void:
	if result == null:
		return
	if not bool(result.won):
		_tell("战斗失败，再试试吧")
		return
	# 官方在 `win == 1` 时只对 `add > 0` 弹提示；加分为 0 的胜利保持安静。
	var added := int(result.added_score)
	if added > 0:
		_tell("战斗成功，获得%d点回忆积分" % added)


func _on_request_failed(operation: int, error: RocoEdgeRuntimeError) -> void:
	match operation:
		RocoEdgeRequestOperation.BEGINNER_MEMORY_CANCEL_MATCH:
			# 官方取消回包只关弹窗，不回显错误。
			_matching = false
			_close_matching()
		RocoEdgeRequestOperation.BEGINNER_MEMORY_START_MATCH:
			# 取消或关窗之后，启动匹配请求的迟到失败已经不属于本轮操作结果；官方在取消回包里
			# 也会清掉 `Config.isMatching`，此时不再弹失败提示。
			if not _matching:
				return
			_matching = false
			_close_matching()
			_tell(error.message())
		_:
			_tell(error.message())


# --- 页面内交互 ---------------------------------------------------------------


func _dismiss_layer() -> void:
	if _view.bans_rule.visible:
		_view.bans_rule.visible = false
		return
	if _view.introduce.visible:
		_close_rules()
		return
	if _view.shop.visible:
		_view.shop.visible = false
		return
	_dismiss()


# --- 羁绊说明 -----------------------------------------------------------------


## `ConditionPanel.as` 在 `update()` 里用活动配置填 `canSeeNum + 1` 个 `ctlCell`，
## 再把 `ctlScrollBar` 显示出来。列表是静态配置，不等服务端回包，所以开窗即可读。
func _reset_rules_page() -> void:
	_end_rules_drag()
	_view.rules_scroll.visible = true
	for header: Label in _view.rules_headers:
		header.visible = true
	_view.rules_thumb.position.y = _view.rules_bar.position.y
	_update_rules_rows()


## 按官方的像素滚动量重排行：`LIST_HEIGHT = (条数 - canSeeNum) * 行高`，
## 起始行是 `floor(scrolled / 行高)`，不足一行的部分把首行上移。第四格是缓冲行，
## 由归档自己的 `c121` 遮罩裁切；第五、六格只在场景里占位，始终隐藏。
func _update_rules_rows() -> void:
	if _view.rules_cells.is_empty():
		return
	var cell_height := _view.rules_cells[0].cell.size.y
	if cell_height <= 0.0:
		return
	var entries := RocoEdgeMemoryChallengeRules.CONDITIONS.entries()
	var span := maxf(1.0, _view.rules_bar.size.y - _view.rules_thumb.size.y)
	var percent := clampf(
		(_view.rules_thumb.position.y - _view.rules_bar.position.y) / span, 0.0, 1.0)
	# 用「行」作滚动单位，避免 `list_range / cell_height` 在两端被浮点误差截成上一行。
	var row_count := maxi(0, entries.size() - RULES_VISIBLE_ROWS)
	var position := percent * float(row_count)
	var base := floorf(position + 0.0001)
	var start_index := int(base)
	var start_y := -(position - base) * cell_height
	for index in _view.rules_cells.size():
		var row: RocoEdgeMemoryChallengeSceneBindings.RuleCell = _view.rules_cells[index]
		var entry_index := start_index + index
		var used := index <= RULES_VISIBLE_ROWS and entry_index < entries.size()
		row.cell.visible = used
		if not used:
			continue
		row.cell.position.y = start_y + cell_height * index
		var entry := entries[entry_index]
		row.name.text = entry.name
		row.condition.text = entry.condition
		row.description.text = entry.description


func _set_rules_percent(percent: float) -> void:
	var span := _view.rules_bar.size.y - _view.rules_thumb.size.y
	_view.rules_thumb.position.y = _view.rules_bar.position.y \
		+ clampf(percent, 0.0, 1.0) * maxf(0.0, span)
	_update_rules_rows()


## 官方只有拖动块，没有滚轮；滚轮是这一侧为桌面和触摸板补的同一条滚动量，一次一行。
func _scroll_rules(direction: int) -> void:
	var rows := RocoEdgeMemoryChallengeRules.CONDITIONS.entries().size() - RULES_VISIBLE_ROWS
	if rows <= 0:
		return
	var span := maxf(1.0, _view.rules_bar.size.y - _view.rules_thumb.size.y)
	var percent := (_view.rules_thumb.position.y - _view.rules_bar.position.y) / span
	_set_rules_percent(percent + float(direction) / float(rows))


func _on_rules_scroll_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button == null or not button.pressed:
		return
	if button.button_index == MOUSE_BUTTON_WHEEL_UP:
		_scroll_rules(-1)
	elif button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		_scroll_rules(1)
	else:
		return
	accept_event()


func _on_rules_thumb_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button == null or button.button_index != MOUSE_BUTTON_LEFT:
		return
	if button.pressed:
		_rules_dragging = true
		_rules_grab_offset = _view.rules_thumb.position.y - _rules_pointer_y()
		set_process_input(true)
	else:
		_end_rules_drag()
	accept_event()


## 拖动期间由 `_input` 接住离开拖动块的移动和抬起，对应官方监听的 stage 事件。
func _input(event: InputEvent) -> void:
	if not _rules_dragging:
		return
	var motion := event as InputEventMouseMotion
	if motion != null:
		_drag_rules_thumb()
		get_viewport().set_input_as_handled()
		return
	var button := event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT and not button.pressed:
		_end_rules_drag()
		get_viewport().set_input_as_handled()


func _drag_rules_thumb() -> void:
	var span := maxf(0.0, _view.rules_bar.size.y - _view.rules_thumb.size.y)
	_view.rules_thumb.position.y = clampf(
		_rules_pointer_y() + _rules_grab_offset,
		_view.rules_bar.position.y,
		_view.rules_bar.position.y + span)
	_update_rules_rows()


func _rules_pointer_y() -> float:
	return _view.rules_scroll.get_local_mouse_position().y


func _end_rules_drag() -> void:
	_rules_dragging = false
	set_process_input(false)


func _close_rules() -> void:
	_end_rules_drag()
	_view.introduce.visible = false


func _open_bag() -> void:
	if _matching:
		return
	bag_requested.emit()


func _disable(button: RocoEdgeOfficialTextureButton, tip: String) -> void:
	RocoEdgeOfficialTextureButton.set_disabled_state(button, true)
	button.tooltip_text = tip


# --- the alert ----------------------------------------------------------------


func _tell(message: String, action := Callable()) -> void:
	_alert_action = action
	_view.alert.open_message(RocoEdgeMemoryChallengeRules.TITLE, message, false)


func _on_alert_dismissed() -> void:
	var action := _alert_action
	_alert_action = Callable()
	if action.is_valid():
		action.call()


func _exit_tree() -> void:
	bind(null)
