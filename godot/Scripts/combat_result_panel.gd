extends RocoEdgeCombatInputSurface
class_name RocoEdgeCombatResultPanel

## Presentation-only terminal overlay. The shared combat machine is already finished.

signal dismissed
signal user_prompt_requested(ticket: RocoEdgeCombatResultStepTicket)
signal skill_choice_requested(ticket: RocoEdgeCombatResultStepTicket, choice: RocoEdgeCombatResultSkillChoice)

@onready var _victory: Control = $VictoryPanel
@onready var _lose: Control = $LosePanel
@onready var _pk: Control = $PkPanel
@onready var _step_shade: Control = $StepShade
@onready var _step_window: Control = $StepWindow
@onready var _step_title: Label = $StepWindow/Title
@onready var _step_message: Label = $StepWindow/Message
@onready var _step_feedback: Label = $StepWindow/Feedback
@onready var _experience_rows: Control = $StepWindow/ExperienceRows
@onready var _level_up_content: Control = $StepWindow/LevelUpContent
@onready var _catch_rows: Control = $StepWindow/CatchRows
@onready var _new_skill_content: Control = $StepWindow/NewSkillContent
@onready var _skill_change_content: Control = $StepWindow/SkillChangeContent
@onready var _unavailable_content: Control = $StepWindow/UnavailableContent
@onready var _step_confirm_button: BaseButton = $StepWindow/ConfirmButton
@onready var _keep_current_button: BaseButton = $StepWindow/KeepCurrentButton
@onready var _experience_pulse: AnimationPlayer = $StepWindow/ExperiencePulse
@onready var _win_sound: AudioStreamPlayer = $WinSound
@onready var _lose_sound: AudioStreamPlayer = $LoseSound
enum Source { LIVE, REPLAY }
class ResultReceipt extends RefCounted:
	var shown := ""
	var dismissed := ""

var _source := Source.LIVE
var _live_receipt := ResultReceipt.new()
var _replay_receipt := ResultReceipt.new()
var _shown_token: String:
	get: return _receipt().shown
	set(value): _receipt().shown = value
var _dismissed_token: String:
	get: return _receipt().dismissed
	set(value): _receipt().dismissed = value

var _host: Variant = null
var _catalog: RocoEdgeOfficialCatalog
var _binding := RocoEdgeHostBinding.new()
var _live_prompt: RocoEdgeCombatResultPrompt
var _live_view: RocoEdgeCombatReadView
var _pending_step_request := false
var _step_feedback_text := ""
var _skill_states_by_ordinal: Array[RocoEdgeCombatHistorySkillState] = []
var _skill_choice_cards: Array[RocoEdgeOfficialSkillCard] = []
var _step_pet_images: Array[RocoEdgeOfficialRemoteImage] = []
var _skill_choice_available := false
var _selected_skill_ordinal := -1
var _experience_animator: RocoEdgeCombatResultExperienceAnimator = null
var _media_suspended := false
var _exiting_tree := false
var _result_audio := RocoEdgeCombatResultAudio.new()
var _recovery_submitted := false
var _recovery_message := ""
## Server-side recovery eligibility rides the storage-capacity receipt. A live
## result asks its own ticket; a replay never does.
var _recovery_ticket_id := -1
var _recovery_eligible := false

func _standalone_input_modal() -> int:
	return RocoEdgeCombatInputContext.RESULT


func refresh_input_context() -> void:
	if not is_node_ready():
		return
	_update_step_controls()
	_update_recovery()


func _receipt() -> ResultReceipt:
	return _replay_receipt if _source == Source.REPLAY else _live_receipt


func _ready() -> void:
	visibility_changed.connect(_on_visibility_changed)
	($VictoryPanel/H5_4_okBtn as BaseButton).pressed.connect(dismiss)
	($LosePanel/H5_4_sureBtn as BaseButton).pressed.connect(dismiss)
	($PkPanel/H5_5_sureBtn as BaseButton).pressed.connect(dismiss)
	($VictoryPanel/VipRecovery as BaseButton).pressed.connect(_recover)
	($LosePanel/H5_5_recoverBtn as BaseButton).pressed.connect(_recover)
	($PkPanel/H5_9_recoverBtn as BaseButton).pressed.connect(_recover)
	_step_confirm_button.pressed.connect(_confirm_step)
	_keep_current_button.pressed.connect(_keep_current_skill)
	_keep_current_button.tooltip_text = "保留现有技能"
	for index in range(4):
		var card := _skill_change_card(index)
		_skill_choice_cards.append(card)
		card.pressed.connect(_select_skill_option.bind(index))
	for index in range(6):
		_step_pet_images.append(_experience_rows.get_node("Row%d/Portrait" % index) as RocoEdgeOfficialRemoteImage)
		_step_pet_images.append(_catch_rows.get_node("Row%d/Portrait" % index) as RocoEdgeOfficialRemoteImage)
	for path: String in [
		"LevelUpContent/Portrait",
		"NewSkillContent/Portrait",
		"SkillChangeContent/Portrait",
	]:
		_step_pet_images.append(_step_window.get_node(path) as RocoEdgeOfficialRemoteImage)
	for index in range(6):
		($StepWindow/ExperienceRows.get_node("Row%d/Progress" % index) as TextureProgressBar).value = 0.0
	visible = false
	_step_shade.hide()
	_step_window.hide()


func bind(
	runtime_host: Variant,
	catalog: RocoEdgeOfficialCatalog = null
) -> void:
	_binding.disconnect_all()
	clear_live_prompt()
	_result_audio.clear()
	_host = runtime_host
	_catalog = catalog
	if runtime_host != null:
		_binding.connect_to(runtime_host, &"pet_recovery_eligibility_ready", _on_recovery_eligibility_ready)
		_binding.connect_to(runtime_host, &"pet_command_failed", _on_recovery_command_failed)
	bind_role_previews(runtime_host)
	for image in _step_pet_images:
		image.bind(runtime_host)
	_recovery_submitted = false
	if is_node_ready(): _update_recovery()



## Replay binds public image resources without enabling recovery actions.
func bind_role_previews(runtime_host: Variant) -> void:
	$PkPanel/OwnRolePreview.bind(runtime_host)
	$PkPanel/RivalRolePreview.bind(runtime_host)


func _exit_tree() -> void:
	_exiting_tree = true
	_binding.disconnect_all()
	_retire_experience_animator()
	_stop_result_audio()


func show_prompt(
	prompt: RocoEdgeCombatResultPrompt,
	mode: RocoEdgeCombatResultPresentation,
	view: RocoEdgeCombatReadView
) -> bool:
	if prompt == null:
		clear_live_prompt()
		return false
	var ticket := prompt.ticket()
	if _live_prompt != null and _live_prompt.ticket().same_content(ticket):
		if prompt.step().kind() not in [RocoEdgeCombatResultStep.FIGHT_WIN, RocoEdgeCombatResultStep.FIGHT_LOSE]:
			_step_shade.show()
			_step_window.show()
		visible = true
		_resume_live_media()
		_update_step_controls()
		return true
	_live_prompt = prompt
	_live_view = view
	_pending_step_request = false
	_step_feedback_text = ""
	_skill_states_by_ordinal.clear()
	_skill_choice_available = false
	_selected_skill_ordinal = -1
	_reset_step_surface()
	_source = Source.LIVE
	var step := prompt.step()
	match step.kind():
		RocoEdgeCombatResultStep.FIGHT_WIN:
			if not _show_typed_base_result(true, mode, _live_view):
				clear_live_prompt()
				return false
			return true
		RocoEdgeCombatResultStep.FIGHT_LOSE:
			if not _show_typed_base_result(false, mode, _live_view):
				clear_live_prompt()
				return false
			return true
		RocoEdgeCombatResultStep.CATCH_SUCCESS:
			var payload := step.catch_success_payload()
			if payload == null:
				clear_live_prompt()
				return false
			_show_catch_success(payload)
		RocoEdgeCombatResultStep.EXPERIENCE:
			var payload := step.experience_payload()
			if payload == null:
				clear_live_prompt()
				return false
			_show_experience(payload)
		RocoEdgeCombatResultStep.LEVEL_UP:
			var payload := step.level_up_payload()
			if payload == null:
				clear_live_prompt()
				return false
			_show_level_up(payload)
		RocoEdgeCombatResultStep.NEW_SKILL_TIP:
			var payload := step.new_skill_tip_payload()
			if payload == null:
				clear_live_prompt()
				return false
			_show_new_skill(payload, _live_view)
		RocoEdgeCombatResultStep.SKILL_CHANGE:
			var payload := step.skill_change_payload()
			if payload == null:
				clear_live_prompt()
				return false
			_show_skill_change(payload)
		RocoEdgeCombatResultStep.UNAVAILABLE:
			var payload := step.unavailable_payload()
			if payload == null:
				clear_live_prompt()
				return false
			_show_unavailable(payload)
		RocoEdgeCombatResultStep.IMMEDIATE_FLIGHT:
			# ImmediateFlight has no user-facing acknowledgement in the Flash flow.
			clear_live_prompt()
			return false
		_:
			clear_live_prompt()
			return false
	_step_shade.show()
	_step_window.show()
	_media_suspended = true
	visible = true
	_update_step_controls()
	if is_visible_in_tree():
		_resume_live_media()
	else:
		_suspend_live_media()
	return true


func _show_typed_base_result(
	won: bool, mode: RocoEdgeCombatResultPresentation, view: RocoEdgeCombatReadView
) -> bool:
	if not _admit_base_result(won, mode):
		return false
	var own_name := view.my_side.nickname if view != null and view.my_side != null else ""
	var rival_name := view.rival_side.nickname if view != null and view.rival_side != null else ""
	visible = _render_base_result(won, own_name, rival_name, mode, Source.LIVE)
	_present_result_audio()
	_update_step_controls()
	return visible


func _reset_step_surface() -> void:
	_retire_experience_animator()
	_media_suspended = false
	for image in _step_pet_images:
		image.show_local(null)
	_step_shade.hide()
	_step_window.hide()
	for panel: Control in [_victory, _lose, _pk]: panel.hide()
	for group: Control in [_experience_rows, _level_up_content, _catch_rows, _new_skill_content, _skill_change_content, _unavailable_content]:
		group.hide()
	_step_confirm_button.hide()
	_keep_current_button.hide()
	_step_title.text = ""
	_step_message.text = ""
	_step_feedback.text = ""
	for row_index in range(6):
		var exp_row := _experience_rows.get_node("Row%d" % row_index)
		var catch_row := _catch_rows.get_node("Row%d" % row_index)
		exp_row.hide()
		catch_row.hide()
		var bar := exp_row.get_node("Progress") as TextureProgressBar
		bar.value = 0.0
		bar.hide()
		for child in exp_row.get_children():
			if child is Label: child.text = ""
		for child in catch_row.get_children():
			if child is Label: child.text = ""
		(_level_up_content.get_node("Spirit") as Label).text = ""
	(_level_up_content.get_node("Level") as Label).text = ""
	for name: String in ["Attack", "Defense", "MagicAttack", "MagicDefense", "Energy", "DP"]:
		(_level_up_content.get_node(name) as Label).text = ""
	(_new_skill_content.get_node("Spirit") as Label).text = ""
	(_new_skill_content.get_node("Caption") as Label).text = ""
	(_skill_change_content.get_node("Spirit") as Label).text = ""
	(_skill_change_content.get_node("NewSkill") as Label).text = ""
	(_skill_change_content.get_node("ChoiceStatus") as Label).text = ""
	(_unavailable_content.get_node("Reason") as Label).text = ""
	for card in _skill_choice_cards:
		card.hide()
		card.set_chosen(false)
		RocoEdgeOfficialTextureButton.set_disabled_state(card, true)
	var new_skill_card := _new_skill_content.get_node("Card") as RocoEdgeOfficialSkillCard
	new_skill_card.hide()
	RocoEdgeOfficialTextureButton.set_disabled_state(new_skill_card, true)


func _show_experience(payload: RocoEdgeCombatResultStepExperiencePayload) -> void:
	_step_title.text = "获得经验"
	_step_message.text = ""
	var entries := payload.entries()
	if entries.size() > 6:
		_show_layout_capacity("本结算包含 %d 条经验记录，超过当前六行布局；完整记录未裁剪。请确认继续。" % entries.size())
		return
	_experience_rows.show()
	_step_confirm_button.show()
	for index in range(entries.size()):
		var entry := entries[index]
		var growth := entry.growth()
		var row := _experience_rows.get_node("Row%d" % index)
		var spirit_name := _spirit_name(_live_view, entry.spirit_id(), growth.position())
		_load_step_pet_image(row.get_node("Portrait") as RocoEdgeOfficialRemoteImage, entry.spirit_id())
		(row.get_node("Name") as Label).text = spirit_name
		(row.get_node("Level") as Label).text = "Lv.%d" % entry.level_before()
		(row.get_node("Experience") as Label).text = "%d / %d" % [growth.exp(), growth.next_exp()]
		(row.get_node("Effort") as Label).text = "+%d 努力" % growth.effort()
		row.show()
	var animator: RocoEdgeCombatResultExperienceAnimator = RocoEdgeCombatResultExperienceAnimator.create(entries)
	if animator == null:
		_step_feedback_text = "经验动画控制器不可用；结果仍等待原始确认。"
		return
	_experience_animator = animator
	if not _experience_animator.is_available():
		var failure: RocoEdgeCombatResultExperienceAnimationFailure = _experience_animator.failure()
		_step_feedback_text = _experience_failure_text(failure) if failure != null else "经验动画资料不可用。"
		_update_step_controls()
		return
	var authored_rate := int(_experience_pulse.get_meta("frame_rate_hz", -1))
	var authored_segment := int(_experience_pulse.get_meta("frames_per_level_segment", -1))
	var controller_rate: RocoEdgeCombatOptionalNumber = _experience_animator.frame_rate_hz()
	var controller_segment: RocoEdgeCombatOptionalNumber = _experience_animator.frames_per_level_segment()
	if controller_rate == null or controller_segment == null:
		_step_feedback_text = "经验动画帧率资料不可用。"
		_update_step_controls()
		return
	if authored_rate != controller_rate.value() or authored_segment != controller_segment.value():
		push_error("Authored experience pulse timing does not match the Rust controller")
		_step_feedback_text = "经验动画帧率与控制器不匹配。"
		_update_step_controls()
		return
	_apply_experience_frames(_experience_animator.initial_frames())
	if not _experience_animator.is_complete():
		if not is_inside_tree() or not is_instance_valid(_experience_pulse):
			_step_feedback_text = "经验动画场景尚未进入树。"
			_update_step_controls()
			_retire_experience_animator()
			return


func _apply_experience_frames(frames: Array[RocoEdgeCombatResultExperienceFrame]) -> void:
	for frame: RocoEdgeCombatResultExperienceFrame in frames:
		var row_index := int(frame.row_index())
		if row_index < 0 or row_index >= 6:
			push_error("Rust experience frame row index is outside the authored six-row capacity")
			_retire_experience_animator()
			return
		var row := _experience_rows.get_node("Row%d" % row_index)
		(row.get_node("Level") as Label).text = "Lv.%d" % frame.level()
		(row.get_node("Experience") as Label).text = "%d / %d" % [frame.displayed_exp(), frame.level_exp()]
		var bar := row.get_node("Progress") as TextureProgressBar
		bar.value = frame.bar_percent()
		bar.show()


func _on_experience_frame_pulse() -> void:
	if _experience_animator == null or _live_prompt == null or _live_prompt.step().kind() != RocoEdgeCombatResultStep.EXPERIENCE:
		_retire_experience_animator()
		return
	if not is_visible_in_tree():
		_suspend_live_media()
		return
	if _experience_animator.is_complete():
		_experience_pulse.stop()
		return
	_apply_experience_frames(_experience_animator.advance_frame())
	if _experience_animator.is_complete():
		_experience_pulse.stop()


func _on_visibility_changed() -> void:
	if _exiting_tree or not is_node_ready():
		return
	if is_visible_in_tree():
		_resume_live_media()
		_update_step_controls()
	else:
		_suspend_live_media()


func _suspend_live_media() -> void:
	_media_suspended = _live_prompt != null
	_stop_result_audio()
	if is_instance_valid(_experience_pulse) and _experience_pulse.is_playing():
		_experience_pulse.stop()


func _resume_live_media() -> void:
	_present_result_audio()
	if not _media_suspended or _exiting_tree or not is_visible_in_tree() or _live_prompt == null:
		return
	_media_suspended = false
	match _live_prompt.step().kind():
		RocoEdgeCombatResultStep.EXPERIENCE:
			if _experience_animator != null and _experience_animator.is_available() and not _experience_animator.is_complete():
				_experience_pulse.speed_scale = 1.0
				_experience_pulse.play("result_experience_pulse")


func _present_result_audio() -> void:
	if _exiting_tree or not is_node_ready() or not is_visible_in_tree() or _live_prompt == null:
		return
	var cue := _result_audio.present(_live_prompt)
	if cue == null:
		return
	var player := _win_sound if cue.kind() == RocoEdgeCombatResultSoundCue.WIN else _lose_sound
	# Original SoundControl.play ignores a request while that channel is playing.
	# A new step still consumes its one-shot; finishing this clip cannot replay it.
	if not player.playing:
		player.play()


func _stop_result_audio() -> void:
	if is_instance_valid(_win_sound):
		_win_sound.stop()
	if is_instance_valid(_lose_sound):
		_lose_sound.stop()


func _retire_experience_animator() -> void:
	if is_instance_valid(_experience_pulse) and _experience_pulse.is_playing():
		_experience_pulse.stop()
	_experience_animator = null


func _experience_failure_text(failure: RocoEdgeCombatResultExperienceAnimationFailure) -> String:
	if failure == null:
		return "经验动画资料不可用。"
	var row_dto := failure.row_index()
	var row_text := "第%d行" % (row_dto.value() + 1) if row_dto != null else "经验记录"
	match failure.kind():
		RocoEdgeCombatResultExperienceAnimationFailure.NOT_EXPERIENCE_PROMPT:
			return "当前结算步骤不是经验记录。"
		RocoEdgeCombatResultExperienceAnimationFailure.MISSING_EXPERIENCE_TYPE:
			return "%s缺少来源经验类型，无法播放经验条。" % row_text
		RocoEdgeCombatResultExperienceAnimationFailure.ZERO_NEXT_EXPERIENCE:
			return "%s的升级经验阈值无效，无法播放经验条。" % row_text
		RocoEdgeCombatResultExperienceAnimationFailure.VALUE_OUTSIDE_FLASH_INT:
			return "%s的经验数值超出原版显示范围。" % row_text
		RocoEdgeCombatResultExperienceAnimationFailure.TOO_MANY_ROWS:
			return "经验记录数量超出原版显示范围。"
		RocoEdgeCombatResultExperienceAnimationFailure.INCONSISTENT_LEVEL_PROJECTION:
			return "%s的等级来源资料不一致，无法播放经验条。" % row_text
		RocoEdgeCombatResultExperienceAnimationFailure.ANIMATION_PROGRESS_INVARIANT:
			return "%s的经验动画进度无法安全呈现。" % row_text
		RocoEdgeCombatResultExperienceAnimationFailure.PLAN_SIZE_EXCEEDED:
			return "经验动画计划超出可保留范围；仍可继续结算。"
	return "经验动画资料不可用。"


func _show_layout_capacity(message: String) -> void:
	_experience_rows.hide()
	_level_up_content.hide()
	_catch_rows.hide()
	_new_skill_content.hide()
	_skill_change_content.hide()
	_unavailable_content.show()
	var step_kind := _live_prompt.step().kind() if _live_prompt != null else -1
	_step_confirm_button.visible = step_kind in [
		RocoEdgeCombatResultStep.FIGHT_WIN,
		RocoEdgeCombatResultStep.FIGHT_LOSE,
		RocoEdgeCombatResultStep.CATCH_SUCCESS,
		RocoEdgeCombatResultStep.EXPERIENCE,
		RocoEdgeCombatResultStep.LEVEL_UP,
		RocoEdgeCombatResultStep.NEW_SKILL_TIP,
	]
	_keep_current_button.visible = step_kind == RocoEdgeCombatResultStep.SKILL_CHANGE
	_step_title.text = "结算窗口容量不足"
	(_unavailable_content.get_node("Reason") as Label).text = message


func _show_level_up(payload: RocoEdgeCombatResultStepLevelUpPayload) -> void:
	_step_title.text = "能力提升"
	_level_up_content.show()
	_step_confirm_button.show()
	var growth := payload.growth()
	(_level_up_content.get_node("Spirit") as Label).text = _spirit_name(_live_view, payload.spirit_id(), growth.position())
	_load_step_pet_image(_level_up_content.get_node("Portrait") as RocoEdgeOfficialRemoteImage, payload.spirit_id())
	(_level_up_content.get_node("Level") as Label).text = "Lv.%d → Lv.%d" % [payload.level_before(), growth.current_level()]
	(_level_up_content.get_node("Attack") as Label).text = "物攻  %d   Δ %d" % [growth.pa(), growth.dpa()]
	(_level_up_content.get_node("Defense") as Label).text = "物防  %d   Δ %d" % [growth.pd(), growth.dpd()]
	(_level_up_content.get_node("MagicAttack") as Label).text = "魔攻  %d   Δ %d" % [growth.ma(), growth.dma()]
	(_level_up_content.get_node("MagicDefense") as Label).text = "魔防  %d   Δ %d" % [growth.md(), growth.dmd()]
	(_level_up_content.get_node("Energy") as Label).text = "速度  %d   Δ %d" % [growth.ve(), growth.dve()]
	(_level_up_content.get_node("DP") as Label).text = "精力  %d   Δ %d" % [growth.dp(), growth.ddp()]


func _show_catch_success(payload: RocoEdgeCombatResultStepCatchSuccessPayload) -> void:
	_step_title.text = "捕获成功"
	_step_message.text = "新的精灵已加入队伍"
	var spirits := payload.captured_spirits()
	if spirits.size() > 6:
		_show_layout_capacity("本结算包含 %d 只新精灵，超过当前六行布局；完整记录未裁剪。请确认继续。" % spirits.size())
		return
	_catch_rows.show()
	_step_confirm_button.show()
	for index in range(spirits.size()):
		var spirit := spirits[index]
		var row := _catch_rows.get_node("Row%d" % index)
		_load_step_pet_image(row.get_node("Portrait") as RocoEdgeOfficialRemoteImage, spirit.id())
		(row.get_node("Name") as Label).text = _display_pet_name(spirit.id())
		(row.get_node("Level") as Label).text = "Lv.%d" % spirit.level()
		row.show()


func _show_new_skill(
	payload: RocoEdgeCombatResultStepNewSkillTipPayload, view: RocoEdgeCombatReadView
) -> void:
	_step_title.text = "学会新技能"
	_step_message.text = ""
	_new_skill_content.show()
	_step_confirm_button.show()
	var skill := payload.skill()
	(_new_skill_content.get_node("Spirit") as Label).text = _spirit_name(view, payload.spirit_id(), payload.position())
	_load_step_pet_image(_new_skill_content.get_node("Portrait") as RocoEdgeOfficialRemoteImage, payload.spirit_id())
	(_new_skill_content.get_node("Caption") as Label).text = "新技能"
	var card := _new_skill_content.get_node("Card") as RocoEdgeOfficialSkillCard
	card.show_skill(skill.skill_id(), skill.pp_left(), _skill_definition(skill.skill_id()))
	card.show()
	RocoEdgeOfficialTextureButton.set_disabled_state(card, true)


func _show_skill_change(payload: RocoEdgeCombatResultStepSkillChangePayload) -> void:
	_step_title.text = "学习新技能"
	_step_message.text = "选择要替换的当前技能，或保留现有技能"
	_skill_change_content.show()
	_step_confirm_button.show()
	(_skill_change_content.get_node("Spirit") as Label).text = _spirit_name(_live_view, payload.spirit_id(), payload.position())
	_load_step_pet_image(_skill_change_content.get_node("Portrait") as RocoEdgeOfficialRemoteImage, payload.spirit_id())
	var incoming := payload.new_skill()
	(_skill_change_content.get_node("NewSkill") as Label).text = "新技能：%s" % _skill_name(incoming.skill_id())
	var ordinal_list := payload.current_skill_ordinals()
	var ordered_source := ordinal_list.source().kind() == RocoEdgeCombatHistorySkillSlotsSource.ORDERED_PROTOCOL_LIST
	var states := ordinal_list.slots()
	if states.size() > _skill_choice_cards.size():
		_show_layout_capacity("当前技能候选超过四张已绘制卡片；没有截断原始顺序，请保留现有技能继续。")
		return
	_skill_states_by_ordinal.resize(states.size())
	var displayed := 0
	var default_ordinal := -1
	for index in range(mini(states.size(), _skill_choice_cards.size())):
		var state: RocoEdgeCombatHistorySkillState = states[index]
		_skill_states_by_ordinal[index] = state
		if state == null:
			continue
		if default_ordinal < 0 and not state.inherited():
			default_ordinal = index
		var card := _skill_choice_cards[index]
		card.show_skill(state.skill_id(), state.pp_left(), _skill_definition(state.skill_id()))
		card.show()
		card.set_chosen(index == default_ordinal)
		RocoEdgeOfficialTextureButton.set_disabled_state(card, not ordered_source or state.inherited())
		displayed += 1
	_selected_skill_ordinal = default_ordinal
	_skill_choice_available = ordered_source and displayed > 0 and default_ordinal >= 0
	_keep_current_button.show()
	RocoEdgeOfficialTextureButton.set_disabled_state(_keep_current_button, false)
	if not ordered_source:
		(_skill_change_content.get_node("ChoiceStatus") as Label).text = "技能顺序不可用，暂不能选择替换项。"


func _show_unavailable(payload: RocoEdgeCombatResultStepUnavailablePayload) -> void:
	_step_title.text = "结算资料暂不可用"
	_unavailable_content.show()
	var reason := payload.reason().kind()
	(_unavailable_content.get_node("Reason") as Label).text = _unavailable_reason(reason)


func _unavailable_reason(reason: int) -> String:
	match reason:
		RocoEdgeCombatResultStepUnavailableReason.EMPTY_TASK_BUILDER_SEQUENCE: return "结算任务序列为空。"
		RocoEdgeCombatResultStepUnavailableReason.MISSING_BEFORE_STATE: return "缺少战斗前的精灵资料。"
		RocoEdgeCombatResultStepUnavailableReason.CURRENT_SKILL_ORDINALS_UNAVAILABLE: return "当前技能顺序不可用。"
		RocoEdgeCombatResultStepUnavailableReason.SKILL_CHANGE_SERVICE_UNAVAILABLE: return "技能替换服务暂不可用。"
		RocoEdgeCombatResultStepUnavailableReason.STEP_IDENTITY_EXHAUSTED: return "结算步骤身份已耗尽。"
		_: return "暂时无法显示此结算步骤。"


func _spirit_name(
	view: RocoEdgeCombatReadView, spirit_id: int, position: int
) -> String:
	if view == null or view.my_side == null:
		return _display_pet_name(spirit_id)
	var spirits := view.my_side.spirits
	if spirit_id > 0:
		for spirit: RocoEdgeCombatReadView.Spirit in spirits:
			if spirit != null and spirit.spirit_id == spirit_id:
				return spirit.name if not spirit.name.is_empty() else _display_pet_name(spirit_id)
	var index := position - 1
	if index >= 0 and index < spirits.size():
		var spirit: RocoEdgeCombatReadView.Spirit = spirits[index]
		if spirit != null:
			var fallback_id := spirit.spirit_id if spirit.spirit_id > 0 else spirit_id
			return spirit.name if not spirit.name.is_empty() else _display_pet_name(fallback_id)
	return _display_pet_name(spirit_id)


func _display_pet_name(spirit_id: int) -> String:
	if spirit_id > 0 and _catalog != null:
		return _catalog.pet_name(spirit_id)
	return "精灵 #%d" % spirit_id if spirit_id > 0 else "精灵资料未就绪"


func _load_step_pet_image(image: RocoEdgeOfficialRemoteImage, spirit_id: int) -> void:
	if image == null:
		return
	if spirit_id <= 0 or _host == null or not _host.has_method("account_session_online") or not _host.account_session_online():
		image.show_local(null)
		return
	image.load_spirit_icon(spirit_id)


func _skill_definition(skill_id: int) -> RocoEdgeCatalogSkill:
	return _catalog.skill(skill_id) if _catalog != null and skill_id > 0 else RocoEdgeCatalogSkill.empty()


func _skill_name(skill_id: int) -> String:
	var definition := _skill_definition(skill_id)
	return definition.name if definition.found else _catalog.skill_name(skill_id) if _catalog != null else "技能资料未就绪"


func _skill_change_card(index: int) -> RocoEdgeOfficialSkillCard:
	return _skill_change_content.get_node("Choice%d" % index) as RocoEdgeOfficialSkillCard


func _request_live_prompt() -> void:
	if _live_prompt == null or _pending_step_request:
		return
	if _live_prompt.step().kind() not in [RocoEdgeCombatResultStep.FIGHT_WIN, RocoEdgeCombatResultStep.FIGHT_LOSE, RocoEdgeCombatResultStep.CATCH_SUCCESS, RocoEdgeCombatResultStep.EXPERIENCE, RocoEdgeCombatResultStep.LEVEL_UP, RocoEdgeCombatResultStep.NEW_SKILL_TIP]:
		return
	user_prompt_requested.emit(_live_prompt.ticket())


func _confirm_step() -> void:
	if not _input_context().result_controls():
		return
	if _live_prompt != null and _live_prompt.step().kind() == RocoEdgeCombatResultStep.SKILL_CHANGE:
		_submit_selected_skill()
		return
	_request_live_prompt()


func _keep_current_skill() -> void:
	if not _input_context().result_controls():
		return
	if _live_prompt == null or _pending_step_request or _live_prompt.step().kind() != RocoEdgeCombatResultStep.SKILL_CHANGE:
		return
	skill_choice_requested.emit(_live_prompt.ticket(), RocoEdgeCombatResultSkillChoice.keep_current())


func _select_skill_option(index: int) -> void:
	if not _input_context().result_controls():
		return
	if _live_prompt == null or _pending_step_request or not _skill_choice_available or index < 0 or index >= _skill_states_by_ordinal.size():
		return
	var state: RocoEdgeCombatHistorySkillState = _skill_states_by_ordinal[index]
	if state == null or state.inherited():
		return
	_selected_skill_ordinal = index
	_step_feedback_text = ""
	for ordinal in range(_skill_choice_cards.size()):
		var card := _skill_choice_cards[ordinal]
		card.set_chosen(ordinal == _selected_skill_ordinal)
	_update_step_controls()


func _submit_selected_skill() -> void:
	if not _input_context().result_controls():
		return
	if _live_prompt == null or _pending_step_request or not _skill_choice_available:
		return
	if _selected_skill_ordinal < 0 or _selected_skill_ordinal >= _skill_states_by_ordinal.size():
		_step_feedback_text = "请选择一项当前技能。"
		_update_step_controls()
		return
	var state: RocoEdgeCombatHistorySkillState = _skill_states_by_ordinal[_selected_skill_ordinal]
	if state == null:
		_step_feedback_text = "所选技能资料不可用。"
		_update_step_controls()
		return
	if state.inherited():
		_step_feedback_text = "遗传技能不能替换。"
		_update_step_controls()
		return
	var choice := RocoEdgeCombatResultSkillChoice.replace_skill(state.skill_id(), _selected_skill_ordinal)
	if choice == null:
		return
	skill_choice_requested.emit(_live_prompt.ticket(), choice)


func _update_step_controls() -> void:
	var result_controls := _input_context().result_controls()
	var can_submit := result_controls and _live_prompt != null and not _pending_step_request
	var skill_change := _live_prompt != null and _live_prompt.step().kind() == RocoEdgeCombatResultStep.SKILL_CHANGE
	_step_confirm_button.disabled = not can_submit or (skill_change and _selected_skill_ordinal < 0)
	_keep_current_button.disabled = not can_submit
	for index in range(_skill_choice_cards.size()):
		var state: RocoEdgeCombatHistorySkillState = _skill_states_by_ordinal[index] if index < _skill_states_by_ordinal.size() else null
		var inherited := state != null and state.inherited()
		RocoEdgeOfficialTextureButton.set_disabled_state(
			_skill_choice_cards[index],
			not can_submit or not _skill_choice_available or inherited
		)
	_step_feedback.text = _step_feedback_text
	for button: BaseButton in [
		$VictoryPanel/H5_4_okBtn as BaseButton,
		$LosePanel/H5_4_sureBtn as BaseButton,
		$PkPanel/H5_5_sureBtn as BaseButton,
	]:
		button.disabled = not result_controls or (_live_prompt != null and not can_submit)


func set_request_pending(ticket: RocoEdgeCombatResultStepTicket, pending: bool) -> void:
	if not visible or _live_prompt == null or ticket == null or not _live_prompt.ticket().same_content(ticket):
		return
	_pending_step_request = pending
	if pending:
		_step_feedback_text = "正在提交结果步骤…"
	_update_step_controls()


func apply_request_failed(ticket: RocoEdgeCombatResultStepTicket, message: String) -> void:
	if not visible or not _matches_live_ticket(ticket):
		return
	_pending_step_request = false
	_step_feedback_text = message
	_update_step_controls()


func apply_step_confirmation(ticket: RocoEdgeCombatResultStepTicket, confirmation: RocoEdgeCombatResultConfirmation) -> void:
	if not visible or not _matches_live_ticket(ticket) or confirmation == null or not confirmation.ticket().same_content(ticket):
		return
	var kind := confirmation.outcome().kind()
	match kind:
		RocoEdgeCombatResultConfirmationOutcome.ACCEPTED:
			# The newly published Rust read is the only authority that changes step.
			_step_feedback_text = "已提交，正在同步下一步…"
		RocoEdgeCombatResultConfirmationOutcome.REJECTED:
			_pending_step_request = false
			_step_feedback_text = "服务器没有接受此选择，请重试。"
		RocoEdgeCombatResultConfirmationOutcome.CAPACITY:
			_pending_step_request = false
			_step_feedback_text = "请求暂时繁忙，请重试。"
		RocoEdgeCombatResultConfirmationOutcome.INVALID_CHOICE:
			_pending_step_request = false
			_step_feedback_text = "当前选择已失效，请重新选择。"
		RocoEdgeCombatResultConfirmationOutcome.ALREADY_IN_PROGRESS:
			_step_feedback_text = "此步骤仍在处理中…"
		RocoEdgeCombatResultConfirmationOutcome.ALREADY_COMPLETED, RocoEdgeCombatResultConfirmationOutcome.STALE:
			_step_feedback_text = "结果状态正在同步…"
	_update_step_controls()


func apply_step_failure(ticket: RocoEdgeCombatResultStepTicket, failure: RocoEdgeCombatResultStepFailure) -> void:
	if not visible or not _matches_live_ticket(ticket) or failure == null:
		return
	_pending_step_request = false
	_step_feedback_text = str(failure.message())
	_update_step_controls()


func _matches_live_ticket(ticket: RocoEdgeCombatResultStepTicket) -> bool:
	return _live_prompt != null and ticket != null and _live_prompt.ticket().same_content(ticket)


func clear_live_prompt() -> void:
	_stop_result_audio()
	_recovery_ticket_id = -1
	_recovery_eligible = false
	var was_live_prompt := _live_prompt != null
	_retire_experience_animator()
	for image in _step_pet_images:
		image.show_local(null)
	_live_prompt = null
	_live_view = null
	_media_suspended = false
	_pending_step_request = false
	_step_feedback_text = ""
	_skill_states_by_ordinal.clear()
	_skill_choice_available = false
	_selected_skill_ordinal = -1
	if is_node_ready():
		_step_shade.hide()
		_step_window.hide()
		if was_live_prompt:
			_victory.hide()
			_lose.hide()
			_pk.hide()
			visible = false
		_update_step_controls()


func show_result(view: RocoEdgeCombatReadView, mode: RocoEdgeCombatResultPresentation) -> bool:
	clear_live_prompt()
	if view == null or view.status == null or view.status.phase == null \
			or view.status.phase.kind() != RocoEdgeCombatPhase.FINISHED:
		return false
	var reason := view.status.finish
	if reason == null \
			or reason.kind() not in [RocoEdgeCombatFinishReason.WIN, RocoEdgeCombatFinishReason.LOSE]:
		return false
	if view.my_side == null or view.rival_side == null:
		return false
	var mode_kind := mode.kind() if mode != null else RocoEdgeCombatResultPresentation.UNAVAILABLE
	var token := "%d:%d:%d:%d:%d" % [
		view.status.round, reason.kind(), view.my_side.uin, view.rival_side.uin, mode_kind,
	]
	return _show_panel(
		reason.kind() == RocoEdgeCombatFinishReason.WIN,
		view.my_side.nickname, view.rival_side.nickname, mode, token, Source.LIVE
	)


func show_replay_result(frame: RocoEdgeReplayStageView) -> bool:
	if frame == null: return false
	clear_live_prompt()
	_reset_step_surface()
	var reason := frame.finish_reason()
	if reason == null or reason.kind() not in [RocoEdgeCombatFinishReason.WIN, RocoEdgeCombatFinishReason.LOSE]: return false
	return _show_panel(reason.kind() == RocoEdgeCombatFinishReason.WIN, frame.own_side().nickname(), frame.rival_side().nickname(), frame.result_mode(), "replay:%d" % frame.token(), Source.REPLAY)


func clear_replay() -> void:
	_replay_receipt = ResultReceipt.new()
	if _source == Source.REPLAY: suspend()


func _admit_base_result(won: bool, mode: RocoEdgeCombatResultPresentation) -> bool:
	if mode == null:
		return false
	var kind := mode.kind()
	return kind != RocoEdgeCombatResultPresentation.UNAVAILABLE \
		and won == (kind == RocoEdgeCombatResultPresentation.PK_VICTORY)


func _show_panel(won: bool, own_name: String, rival_name: String, mode: RocoEdgeCombatResultPresentation, token: String, source: Source) -> bool:
	if not _admit_base_result(won, mode):
		return false
	_source = source
	if token == _dismissed_token:
		return false
	if token == _shown_token and visible:
		return true
	_shown_token = token
	return _render_base_result(won, own_name, rival_name, mode, source)


func _render_base_result(won: bool, own_name: String, rival_name: String, mode: RocoEdgeCombatResultPresentation, source: Source) -> bool:
	_source = source
	_recovery_submitted = false
	_recovery_ticket_id = -1
	_recovery_eligible = false
	_recovery_message = "一键恢复：优先 VIP，然后医院，失败时使用洛克贝（消耗游戏货币）。"
	# The Rust port selects the official result surface from the observed combat
	# type. Participant identity alone is not a battle-mode certificate.
	var kind := mode.kind()
	var pk := kind in [
		RocoEdgeCombatResultPresentation.PK_VICTORY,
		RocoEdgeCombatResultPresentation.PK_LOSS,
	]
	_victory.visible = false
	_lose.visible = not pk
	_pk.visible = pk
	if pk:
		$PkPanel/OwnRolePreview.set_result_expression(not won)
		$PkPanel/RivalRolePreview.set_result_expression(won)
		(_pk.get_node("H5_6_nickName") as Label).text = own_name
		(_pk.get_node("H5_7_nickName") as Label).text = rival_name
		(_pk.get_node("H5_8_imgTitle/img_win") as Control).visible = won
		(_pk.get_node("H5_8_imgTitle/img_lose") as Control).visible = not won
	else:
		(_lose.get_node("H5_3_textBox") as Label).text = "无法识别本次战斗的结算模式" \
			if kind == RocoEdgeCombatResultPresentation.UNSUPPORTED else "战斗失败"

	var pane := _pk if pk else _lose
	var confirmation := pane.get_node("H5_5_sureBtn" if pk else "H5_4_sureBtn") as Control
	var bounds := pane.get_node("ReplayConfirmationBounds" if _source == Source.REPLAY else "LiveConfirmationBounds") as Control
	confirmation.position = bounds.position
	visible = true
	if _source == Source.LIVE:
		_request_recovery_eligibility()
	_update_recovery()
	_update_step_controls()
	return true


## The server answers "is this session VIP" only in the storage-capacity receipt.
## Ask once per shown live result; a replay must never spend this request.
func _request_recovery_eligibility() -> void:
	_recovery_ticket_id = -1
	# A host without the probe cannot certify eligibility; keep the previous
	# optimistic recovery path and let the shared quick action validate it.
	if _host == null or not _host.has_method("pet_recovery_eligibility_ticket"):
		_recovery_eligible = true
		return
	var ticket: RocoEdgeRequestTicket = _host.pet_recovery_eligibility_ticket()
	if ticket == null:
		_recovery_eligible = true
		return
	_recovery_ticket_id = ticket.request_id()
	_recovery_eligible = false
	_recovery_message = "正在确认恢复资格…"


func _on_recovery_eligibility_ready(id: int, eligible: bool) -> void:
	if id != _recovery_ticket_id: return
	_recovery_ticket_id = -1
	_recovery_eligible = eligible
	_recovery_message = (
		"一键恢复：优先 VIP，然后医院，失败时使用洛克贝（消耗游戏货币）。"
		if eligible
		else "本次会话未满足一键恢复条件。"
	)
	if is_node_ready(): _update_recovery()


## A failed probe must not leave the live recovery button disabled forever; the
## shared quick action still validates the actual attempt.
func _on_recovery_command_failed(id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	if operation != RocoEdgeRequestOperation.RECOVERY_ELIGIBILITY: return
	if _recovery_ticket_id < 0 or id != _recovery_ticket_id: return
	_recovery_ticket_id = -1
	_recovery_eligible = true
	var detail := RocoEdgeRuntimeErrorText.detail(error); _recovery_message = "恢复资格确认失败；仍可尝试一键恢复。" if detail.is_empty() else "恢复资格确认失败；仍可尝试一键恢复。原始错误：%s" % detail
	if is_node_ready(): _update_recovery()


func _update_recovery() -> void:
	var live := _source == Source.LIVE
	var result_controls := _input_context().result_controls()
	for button: BaseButton in [$VictoryPanel/VipRecovery, $LosePanel/H5_5_recoverBtn, $PkPanel/H5_9_recoverBtn]:
		button.visible = live
		button.disabled = not result_controls or _host == null or _recovery_submitted or (live and not _recovery_eligible)
		(button.get_node("ButtonContent/Artwork").material as ShaderMaterial).set_shader_parameter("desaturated", button.disabled)
		button.tooltip_text = _recovery_message
	($LosePanel/H5_6_tfTips as Label).visible = live
	($LosePanel/H5_6_tfTips as Label).text = _recovery_message
	($PkPanel/H5_17_txtTips as Label).visible = live
	($PkPanel/H5_17_txtTips as Label).text = _recovery_message


func _recover() -> void:
	if not _input_context().result_controls(): return
	if _source != Source.LIVE or not visible or _host == null or _recovery_submitted: return
	if not RocoEdgeHostBinding.require_host(_host, self, "_recover"): return
	var admission: RocoEdgeRequestAdmission = _host.quick_actions_recover_all()
	if admission == null or not admission.is_accepted():
		var refusal := admission.refusal_text() if admission != null else ""
		_recovery_message = refusal if not refusal.is_empty() else "恢复请求未提交，请先结束当前任务后重试。"
		_update_recovery()
		return
	# The shared task owns execution and terminal feedback after this result is
	# acknowledged. Admission must never be presented as completed healing.
	_recovery_submitted = true
	_recovery_message = "恢复任务已提交，进度和结果将在快捷操作通知中显示。"
	_update_recovery()
	_dismiss_result()

func dismiss() -> void:
	if not _input_context().result_controls(): return
	if _live_prompt != null:
		_request_live_prompt()
		return
	_dismiss_result()


## Android back never answers a live step for the player: it only closes the
## result once the player owns the controls and no step is waiting on a choice.
func back() -> bool:
	if not visible:
		return false
	if _live_prompt != null:
		return true
	if _input_context().result_controls():
		dismiss()
	return true


func _dismiss_result() -> void:
	if _live_prompt != null:
		_request_live_prompt()
		return
	if not visible:
		return
	_dismissed_token = _shown_token
	visible = false
	dismissed.emit()


func suspend() -> void:
	visible = false
	_step_shade.hide()
	_step_window.hide()


func clear() -> void:
	clear_live_prompt()
	visible = false
	_live_receipt = ResultReceipt.new()
	_replay_receipt = ResultReceipt.new()


func clear_role_previews() -> void:
	$PkPanel/OwnRolePreview.clear()
	$PkPanel/RivalRolePreview.clear()


func show_role_preview(own: bool, detail: RocoEdgeRoleDetail) -> void:
	var preview: RocoEdgeOfficialRolePreview = $PkPanel/OwnRolePreview if own else $PkPanel/RivalRolePreview
	preview.show_detail(detail)

func show_recorded_role(own: bool, appearance: RocoEdgeRecordedRoleAppearance) -> void:
	var preview: RocoEdgeOfficialRolePreview = $PkPanel/OwnRolePreview if own else $PkPanel/RivalRolePreview
	preview.show_recorded(appearance)


func show_role_unavailable(own: bool, message: String) -> void:
	var preview: RocoEdgeOfficialRolePreview = $PkPanel/OwnRolePreview if own else $PkPanel/RivalRolePreview
	preview.show_unavailable(message)
