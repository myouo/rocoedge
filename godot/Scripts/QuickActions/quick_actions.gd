extends Control
class_name RocoEdgeQuickActions

## One authored overlay. Only presentation choices live here; preferences and
## account identity and permissions are read from the typed host. Workflows stay in the shared backend.
signal appearance_changed(dark: bool)
signal appearance_requested
signal settings_requested
signal inspector_requested(action: RocoEdgeMobileQuickActions.InspectorAction)
signal input_blocked_changed(blocked: bool)
signal runtime_logs_requested
signal local_replay_requested
signal close_requested
signal open_requested
signal state_presets_requested
signal presentation_changed
signal feedback_changed(message: String)
@export var mobile_light_theme: Theme
@export var mobile_dark_theme: Theme
var _mobile_dark := false
@export var embedded := false
@export var dashboard := false
enum Section { ALL, MAINTENANCE, TRAVEL, ACCOUNT, RECOVERY, HP_DRAIN, PP_DRAIN, TOOLS }
enum HpMode { SINGLE, PAIR }
enum Pointer { NONE, MOUSE, TOUCH }
const DRAG_THRESHOLD := 8.0

# 场景投影与绘制协作对象。节点引用全部在 `_view` 里，协调器不直接持有控件名。
@onready var _mobile: RocoEdgeMobileQuickActions = get_node_or_null("Menu/Content/Mobile") as RocoEdgeMobileQuickActions
@onready var _preparation: RocoEdgeDesktopStatePreparation = get_node_or_null("StatePreparation") as RocoEdgeDesktopStatePreparation
var _view: RocoEdgeQuickActionsSceneBindings
var _presenter: RocoEdgeQuickActionsPresenter
var _maintenance := RocoEdgeQuickActionsMaintenance.new()
var _navigation := RocoEdgeQuickActionsNavigation.new()

# 宿主会话与刷新顺序：`_binding` 的订阅和延迟刷新只在协调器里。协调器只认 typed port，
# 原生宿主的读取全部收在 `RocoEdgeQuickActionsHostAdapter` 里。
var _port: RocoEdgeQuickActionsPort = null
var _navigation_dialog: RocoEdgeSessionNavigationDialog
var _binding := RocoEdgeHostBinding.new()
var _secondary_binding := RocoEdgeHostBinding.new()
# 输入上下文与宿主解耦：重绑只重放，不改写根节点注入的优先级与捕获面板。
var _context_binding := RocoEdgeHostBinding.new()
var _context_priorities: Array[Control] = []
var _context_capture: RocoEdgeControlSettingsPanel
var _secondary_capture: RocoEdgeControlSettingsPanel
var _applied_snapshot: RocoEdgeQuickActionsSnapshot
var _refresh_again := false
var _was_online := false
var _identity := 0

# 恢复流程用它避免刷新覆盖刚改过的选择。偏好只有端口那一份，这里不再留副本。
var _restoring_choices := false
var _recovery_restored := false
var _hp_drain_submission_pending := false
var _runtime_failure: RocoEdgeRuntimeError = null

# 独占输入观察（业务弹窗、控制设置捕获）以及第二块捕获面板。
var _input_gate := RocoEdgeQuickActionsInputGate.new()

# 浮层可见性与焦点。
var _external_blocked := false
var _inline_visible := false
var _section := Section.ALL
var _expanded := false
var _blocked := false
var _previous_focus: WeakRef

# 物理屏幕上的悬浮几何与快捷键。
var _overlay := RocoEdgeQuickActionsOverlayLayout.new()
var _mobile_profile: RocoEdgeMobileLayoutProfile = RocoEdgeMobileLayoutProfile.default_profile()
var _floating_entry_enabled := true
var _keycode := KEY_F2
var _fit_tree: SceneTree

# 指针/触摸拖拽状态机。
var _pointer := Pointer.NONE
var _touch_index := -1
var _press_point := Vector2.ZERO
var _press_entry_y := 0.0
var _dragging := false
var _menu_touches: Array[int] = []
var _dismiss_mouse := false


func _ready() -> void:
	_view = RocoEdgeQuickActionsSceneBindings.bind(self)
	_presenter = RocoEdgeQuickActionsPresenter.new(_view)
	_view.section_groups = _build_section_groups()
	if dashboard:
		_view.selectors.append(_view.display_scope)
		_view.selectors.append(_view.display_placement)
		var cell_layout := _view.actions.get_node_or_null("Display/CellLayout") as OptionButton
		if cell_layout != null: _view.selectors.append(cell_layout)
		_view.map_search.text_changed.connect(_filter_maps)
		_view.map_search.text_submitted.connect(func(_text: String) -> void: _remember_map(); _jump_scene())
		_view.map_search.focus_exited.connect(_remember_map)
		_view.map_search.gui_input.connect(_map_input)
	if _view.pp_pet_choice != null:
		_view.selectors.append(_view.pp_pet_choice)
		_view.pp_pet_choice.item_selected.connect(_select_pp_pet)
	if _view.close != null: _view.close.pressed.connect(close)
	_view.runtime_logs.pressed.connect(_open_runtime_logs)
	if _view.local_replay != null: _view.local_replay.pressed.connect(_open_local_replay)
	if _view.replay_skill_click != null: _view.replay_skill_click.toggled.connect(_toggle_replay_skill_click)
	if _view.community_descriptions != null: _view.community_descriptions.toggled.connect(_toggle_community_descriptions)
	if not dashboard: _view.battle_background.pressed.connect(_show_background_settings.bind(RocoEdgeBackgroundSettings.Target.BATTLE))
	_view.background_settings.back_requested.connect(_return_from_background_settings)
	if not dashboard and _view.battle_music != null: _view.battle_music.pressed.connect(_show_music_settings)
	if _view.combat_music_mute != null: _view.combat_music_mute.toggled.connect(_toggle_combat_music_mute)
	if _view.music_settings != null: _view.music_settings.back_requested.connect(_return_from_music_settings)
	_view.theatre.pressed.connect(_toggle_theatre)
	_view.map_go.pressed.connect(_jump_scene)
	_view.scene_choice.item_selected.connect(_select_scene)
	_view.scene_id.value_changed.connect(_edit_scene_id)
	# The native selector owns item presentation. Keep the scene's authored
	# capacity separately; PopupMenu has no item visibility API.
	_view.scene_choice.item_count = 1
	_view.hp_potion_choice.item_count = 1
	_view.switch_server.pressed.connect(_switch_server)
	_view.relogin.pressed.connect(_relogin)
	_view.recovery.toggled.connect(_set_recovery)
	_view.recovery_method.item_selected.connect(_change_recovery_method)
	_view.hp_potion_choice.item_selected.connect(func(_index: int) -> void: _update_actions(); _remember_potion())
	_view.hp_mode.item_selected.connect(func(_index: int) -> void: _update_actions())
	_view.hp_second_choice.item_selected.connect(_select_hp_second)
	_view.pet_choice.item_selected.connect(_on_hp_pet_changed)
	_view.skill_choice.item_selected.connect(_select_skill)
	_view.target_pp.value_changed.connect(func(_value: float) -> void: _update_actions(); _remember_pp())
	_view.hp_button.pressed.connect(_run_maintenance.bind(RocoEdgePetMaintenance.HP))
	_view.pp_button.pressed.connect(_run_maintenance.bind(RocoEdgePetMaintenance.PP))
	if _view.cancel_maintenance != null: _view.cancel_maintenance.pressed.connect(_cancel_running_maintenance)
	if _view.store_all != null: _view.store_all.pressed.connect(_store_all)
	if _view.recover_all != null: _view.recover_all.pressed.connect(_recover_all)
	_view.entry.pressed.connect(toggle) # Keyboard/accessibility activation uses the authored Button.
	resized.connect(_fit)
	_view.menu.minimum_size_changed.connect(_queue_fit)
	if dashboard: _view.menu.show()
	if _mobile != null: _bind_mobile()
	if _preparation != null:
		_bind_preparation()
	_fit()
	RocoEdgeTextSampling.enable_window_popups(self)


## 分区过滤表：每个分区只列出它要显示的动作控件。这里保存的是节点引用而不是
## 控件名，场景改名时不会悄悄退化成「整块都显示」。
func _build_section_groups() -> Array[RocoEdgeQuickActionsSceneBindings.SectionGroup]:
	var maintenance: Array[Control] = [
		_view.pet_title, _view.pet_choice, _view.hp_mode, _view.hp_second_pet_label,
		_view.hp_second_choice, _view.hp_route, _view.hp_potion_choice, _view.skill_choice,
		_view.pp_row, _view.maintenance_route, _view.maintenance_actions,
		_view.cancel_maintenance, _view.maintenance_hint,
		_view.presets,
	]
	var travel: Array[Control] = [_view.theatre, _view.map_title, _view.scene_choice, _view.map_row, _view.scene_name]
	var account: Array[Control] = [_view.runtime_logs, _view.session_actions]
	if _view.local_replay != null: account.append(_view.local_replay)
	var recovery: Array[Control] = [_view.recovery, _view.recovery_method, _view.recover_all]
	var hp_drain: Array[Control] = [
		_view.pet_title, _view.pet_choice, _view.hp_mode, _view.hp_second_pet_label,
		_view.hp_second_choice, _view.hp_route, _view.hp_potion_choice,
		_view.maintenance_actions, _view.cancel_maintenance, _view.maintenance_hint,
		_view.presets,
	]
	var pp_drain: Array[Control] = [
		_view.pet_title, _view.pet_choice, _view.skill_choice, _view.pp_row,
		_view.maintenance_actions, _view.cancel_maintenance, _view.maintenance_hint,
		_view.presets,
	]
	return [
		RocoEdgeQuickActionsSceneBindings.SectionGroup.new(Section.MAINTENANCE, maintenance),
		RocoEdgeQuickActionsSceneBindings.SectionGroup.new(Section.TRAVEL, travel),
		RocoEdgeQuickActionsSceneBindings.SectionGroup.new(Section.ACCOUNT, account),
		RocoEdgeQuickActionsSceneBindings.SectionGroup.new(Section.RECOVERY, recovery),
		RocoEdgeQuickActionsSceneBindings.SectionGroup.new(Section.HP_DRAIN, hp_drain),
		RocoEdgeQuickActionsSceneBindings.SectionGroup.new(Section.PP_DRAIN, pp_drain),
	]


func bind(port: RocoEdgeQuickActionsPort) -> void:
	_applied_snapshot = null
	_refresh_again = false
	_hp_drain_submission_pending = false
	_binding.disconnect_all()
	_cancel_interaction()
	# An adapter is single-bind: replacing it detaches the old host observations. The
	# authored facets still take the asset seam until they grow their own ports.
	if _port != null and _port != port: _port.detach()
	_port = port
	var assets: Object = _port.assets() if _port != null else null
	if assets == null: _navigation_dialog = null
	_view.background_settings.bind(assets)
	if _view.music_settings != null: _view.music_settings.bind(assets)
	_sync_combat_music_controls(null)
	if assets != null and assets.has_signal("combat_music_preference_changed"):
		_binding.connect_to(assets, &"combat_music_preference_changed", _sync_combat_music_controls)
	if assets != null and assets.has_method("combat_music_preference"):
		_sync_combat_music_controls(assets.combat_music_preference())
	_maintenance.reset()
	_navigation.reset()
	if _mobile != null:
		_mobile.reset_state()
		_mobile.bind_host(assets)
		_apply_mobile_appearance()
	if _preparation != null: _preparation.reset_state()
	if _preparation != null: _preparation.bind_host(assets)
	_view.target_pp.max_value = 0
	_view.target_pp.set_value_no_signal(0)
	_recovery_restored = false
	_was_online = false
	if is_node_ready(): _view.hp_potion_choice.item_count = 1
	if is_node_ready(): _view.scene_choice.item_count = 1
	# A rebind replays the injected context; a missing host retires every observer
	# but keeps the stored context for the next bind.
	_apply_input_context()
	_identity = 0
	if _port != null:
		_binding.connect_to(_port, &"account_state_changed", _refresh_account)
		_binding.connect_to(_port, &"combat_state_changed", _on_combat_state_changed)
		if _port.tool_preferences_available():
			_binding.connect_to(_port, &"tool_preferences_changed", _choices_changed)
			_report_preference_error()
		_binding.connect_to(_port, &"quick_actions_changed", _apply_actions)
		_binding.connect_to(_port, &"quick_actions_invalidated", _invalidate_actions)
		_binding.connect_to(_port, &"quick_action_failed", _action_failed)
		_binding.connect_to(_port, &"quick_action_completed", _action_completed)
		_binding.connect_to(_port, &"session_command_failed", _session_failed)
		_binding.connect_to(_port, &"control_settings_changed", _apply_preferences)
		_binding.connect_to(_port, &"control_settings_failed", _show_runtime_failure)
		var settings := _port.control_settings()
		if settings != null: _apply_preferences(settings)
	if _port != null:
		_binding.connect_to(get_viewport(), &"gui_focus_changed", _on_focus_changed)
		_binding.connect_to(get_viewport(), &"size_changed", _on_viewport_resize)
		# PopupMenu is a child Window: focus moves there before the parent receives
		# its next event. Observe the completed transfer through guarded delivery.
		_binding.connect_to(get_window(), &"focus_exited", _cancel_if_application_unfocused, CONNECT_DEFERRED)
		for selector in _view.selectors:
			_binding.connect_to(selector.get_popup(), &"focus_exited", _cancel_if_application_unfocused, CONNECT_DEFERRED)
	_refresh_account()


## The composition root owns which controls eclipse the quick menu; the host
## only decides whether those controls are live. Keeping the two apart lets a
## host rebind replay the context instead of dropping it.
func set_input_context(priorities: Array[Control] = [], capture_panel: RocoEdgeControlSettingsPanel = null) -> void:
	_context_priorities.assign(priorities)
	_context_capture = capture_panel
	_apply_input_context()


func _apply_input_context() -> void:
	_context_binding.disconnect_all()
	_secondary_binding.disconnect_all()
	if _port == null:
		_input_gate.reset()
		_sync_priority()
		return
	var priorities: Array[Control] = []
	for control in _context_priorities:
		if control != null and is_instance_valid(control): priorities.append(control)
	var capture: RocoEdgeControlSettingsPanel = null
	if _context_capture != null and is_instance_valid(_context_capture): capture = _context_capture
	_input_gate.reset(priorities, capture)
	for control in priorities:
		_context_binding.connect_to(control, &"visibility_changed", _sync_priority)
	if capture != null:
		_context_binding.connect_to(capture, &"capture_changed", _sync_priority)
	var secondary: RocoEdgeControlSettingsPanel = null
	if _secondary_capture != null and is_instance_valid(_secondary_capture): secondary = _secondary_capture
	if secondary != null and secondary != capture:
		_input_gate.set_secondary_panel(secondary)
		_secondary_binding.connect_to(secondary, &"capture_changed", _sync_priority)
	_sync_priority()


func _refresh_account() -> void:
	var online: bool = _port != null and _port.account_session_online()
	if online and not _was_online: _recovery_restored = false
	_was_online = online
	var identity: int = _port.account_uin() if _port != null and _port.account_authenticated() else 0
	if identity != _identity:
		_applied_snapshot = null
		_cancel_interaction()
		_identity = identity
		_maintenance.reset()
		_hp_drain_submission_pending = false
		_view.status.text = ""
		if _mobile != null: _mobile.reset_for_account_change()
		if _preparation != null: _preparation.reset_for_account_change()
		_view.hp_mode.select(0)
		_recovery_restored = false
		_report_preference_error()
	if _port == null and _expanded:
		_cancel_interaction()
	if not embedded: visible = _port != null and (_floating_entry_enabled or _expanded) and (true if uses_mobile_surface() else identity > 0)
	elif _port == null: visible = false
	_sync_priority()
	_update_actions()
	if _expanded or _inline_visible: _query_actions()


func _apply_preferences(settings: RocoEdgeControlSettings) -> void:
	var value := settings.quick_actions()
	if value == null:
		_show_failure(settings.error_message())
		return
	_overlay.height = value.relative_height()
	_keycode = value.physical_keycode()
	_runtime_failure = null
	_view.status.text = ""
	_view.status.tooltip_text = ""
	_view.status.visible = false
	if _view.hint != null: _view.hint.text = "%s 展开 / 收起 · 拖动入口调整位置" % OS.get_keycode_string(_keycode)
	_view.entry.tooltip_text = "点击展开或收起，沿左侧拖动" if _mobile != null else "快捷操作（%s）· 点击展开，沿左边拖动" % OS.get_keycode_string(_keycode)
	_fit()


func _show_failure(message: String) -> void:
	_runtime_failure = null
	_view.status.text = message
	_view.status.tooltip_text = message
	_view.status.visible = not dashboard and not message.is_empty()
	feedback_changed.emit(message)
	_view.entry.tooltip_text = message
	_update_actions()
	_fit()


func _text_input_active() -> bool:
	if not is_inside_tree(): return false
	var focus := get_viewport().gui_get_focus_owner()
	return (focus is LineEdit or focus is TextEdit) and not (_expanded and _view.menu.is_ancestor_of(focus))


func _exclusive_priority_active() -> bool:
	if not is_inside_tree(): return false
	return _input_gate.exclusive_active()


func _priority_active() -> bool:
	return _text_input_active() or _exclusive_priority_active()


func _on_focus_changed(_control: Control) -> void:
	_sync_priority()


func _cancel_if_application_unfocused() -> void:
	if _view.background_settings.is_picking(): return
	if _view.music_settings != null and _view.music_settings.is_picking(): return
	var focused := Window.get_focused_window()
	var window := get_window()
	if focused == window or (focused != null and window.is_ancestor_of(focused)): return
	_retire_unfocused_interaction()


func _retire_unfocused_interaction() -> void:
	if embedded:
		# Losing application focus retires transient input, not the selected footer page.
		for selector: OptionButton in _view.selectors: selector.get_popup().hide()
		if _preparation != null: _preparation.retire_input()
		_cancel_pointer()
	else: _cancel_interaction()


func _sync_priority() -> void:
	if not is_node_ready(): return
	if _mobile != null and _mobile.blocks_input():
		_view.entry.disabled = true
		return
	if embedded:
		_view.entry.hide()
		return
	var priority := _exclusive_priority_active()
	_view.entry.disabled = priority
	_view.entry.mouse_filter = Control.MOUSE_FILTER_IGNORE if priority else Control.MOUSE_FILTER_STOP
	if _view.entry_logo != null: _view.entry_logo.modulate.a = 0.65 if priority else 1.0
	if priority or _text_input_active():
		_cancel_interaction()


func _on_viewport_resize() -> void:
	if _mobile != null and _mobile.blocks_input():
		_mobile.retire_input()
		_cancel_pointer()
		_fit()
		return
	if embedded:
		# Inline desktop pages retain their selection while their authored owner fits.
		# Native popups and presses still retire at the geometry boundary.
		for selector: OptionButton in _view.selectors: selector.get_popup().hide()
		if _preparation != null: _preparation.retire_input()
	else: _cancel_interaction()
	_fit()


func _cancel_interaction() -> void:
	if _mobile != null: _mobile.close_dialogs()
	if _preparation != null: _preparation.close_dialogs()
	close(false)
	_cancel_pointer()


func blocks_input() -> bool:
	return _blocked


func back() -> bool:
	if not is_visible_in_tree():
		return false
	if _preparation != null and _preparation.blocks_input():
		_preparation.close_dialogs()
		_update_blocked()
		return true
	if not _expanded and _pointer == Pointer.NONE and not (_mobile != null and _mobile.blocks_input()):
		return false
	cancel_interaction()
	return true


func cancel_interaction() -> void:
	_cancel_interaction()


func _retire_inline_popups() -> void:
	for selector: OptionButton in _view.selectors:
		selector.get_popup().hide()
	if _preparation != null:
		_preparation.retire_input()
	_cancel_pointer()


func _open_runtime_logs() -> void:
	if dashboard:
		_retire_inline_popups()
	else:
		cancel_interaction()
	runtime_logs_requested.emit()


func _open_local_replay() -> void:
	if dashboard:
		_retire_inline_popups()
	else:
		cancel_interaction()
	local_replay_requested.emit()


## The switch is device-local and read by the combat stage from the same typed
## preference document; this window only edits it.
func _toggle_replay_skill_click(enabled: bool) -> void:
	if _restoring_choices or _port == null or not _port.tool_preferences_available(): return
	_port.remember_tool_replay_skill_click(enabled)


## Device-local as well; the inspector reads the same typed preference document.
func _toggle_community_descriptions(enabled: bool) -> void:
	if _restoring_choices or _port == null or not _port.tool_preferences_available(): return
	_port.remember_tool_community_descriptions(enabled)


func _show_background_settings(target: RocoEdgeBackgroundSettings.Target = RocoEdgeBackgroundSettings.Target.BATTLE) -> void:
	if _view.music_settings != null: _view.music_settings.close()
	_view.scroll.visible = false
	if _mobile != null: _mobile.hide()
	if _view.title != null: _view.title.text = "对战背景更改"
	_view.background_settings.open(target)
	_queue_fit()

func _hide_background_settings() -> void:
	_view.background_settings.close()
	if _view.music_settings != null: _view.music_settings.close()
	_view.scroll.visible = _mobile == null
	if _mobile != null: _mobile.show()
	if _view.title != null: _view.title.text = "快捷操作"
	_queue_fit()


func _return_from_background_settings() -> void:
	_hide_background_settings()
	if _mobile != null: _mobile.focus_module()
	else: _view.battle_background.grab_focus()


func _show_music_settings() -> void:
	if _view.music_settings == null: return
	_view.background_settings.close()
	_view.scroll.visible = false
	if _mobile != null: _mobile.hide()
	if _view.title != null: _view.title.text = "战斗音乐"
	_view.music_settings.open()
	_queue_fit()


func _return_from_music_settings() -> void:
	_hide_background_settings()
	if _mobile != null: _mobile.focus_module()
	elif _view.battle_music != null: _view.battle_music.grab_focus()


func _toggle_combat_music_mute(muted: bool) -> void:
	if _external_blocked or _port == null: return
	var assets: Object = _port.assets()
	if assets == null or not assets.has_method("set_combat_music_muted"): return
	assets.set_combat_music_muted(muted)


func _sync_combat_music_controls(preference: RocoEdgeCombatMusicPreference) -> void:
	var assets: Object = _port.assets() if _port != null else null
	var available := assets != null and assets.has_method("combat_music_preference")
	var muted := preference != null and preference.muted()
	if _view.combat_music_mute != null:
		_view.combat_music_mute.set_pressed_no_signal(muted)
		_view.combat_music_mute.text = "战斗静音 · 开" if muted else "战斗静音 · 关"
		_view.combat_music_mute.disabled = _external_blocked or not available
	if _view.battle_music != null:
		_view.battle_music.disabled = _external_blocked
		_view.battle_music.tooltip_text = preference.description() if preference != null else "选择自定义音频替换战斗音乐"
	if _mobile != null and _mobile.is_node_ready():
		_update_actions()


func toggle() -> void:
	if _expanded: close()
	else: open()


func open() -> void:
	if embedded:
		_expanded = true
		_view.menu.show()
		_view.entry.hide()
		_view.shield.hide()
		_query_actions()
		open_requested.emit()
		return
	if not visible or _priority_active(): return
	var focus := get_viewport().gui_get_focus_owner()
	_previous_focus = weakref(focus) if focus != null else null
	_expanded = true
	_view.menu.visible = true
	_view.shield.visible = true
	_view.entry.set_pressed_no_signal(true)
	_fit()
	if _mobile != null:
		if _identity <= 0:
			_mobile.select_module(RocoEdgeMobileQuickActions.Module.MORE)
		_mobile.focus_module()
	elif _view.close != null: _view.close.grab_focus()
	_update_blocked()
	open_requested.emit()
	_query_actions()


## Opens the touch-friendly mobile QuickActions sheet directly on a specific
## module even while the floating capsule is hidden (e.g., launched from the
## ultra-wide CompanionPanel). Closing restores the hidden-capsule state cleanly.
func open_mobile_module(module: int) -> void:
	if embedded or _priority_active(): return
	if not visible:
		visible = true
	open()
	if _expanded and _mobile != null:
		var target_module := RocoEdgeMobileQuickActions.Module.MORE if _identity <= 0 else module
		_mobile.select_module(target_module)
		_mobile.focus_module()
	if not _floating_entry_enabled:
		_view.entry.visible = false


func close(restore_focus := true) -> void:
	if not is_node_ready(): return
	if dashboard:
		for selector in _view.selectors: selector.get_popup().hide()
		_expanded = false
		_view.menu.show()
		_update_blocked()
		close_requested.emit()
		return
	var focus := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	var owned_focus := focus != null and (_view.menu.is_ancestor_of(focus) or focus == _view.entry)
	_hide_background_settings()
	_expanded = false
	_view.menu.visible = false
	_view.shield.visible = false
	_view.entry.set_pressed_no_signal(false)
	_view.entry.visible = _floating_entry_enabled and not embedded
	if not embedded and not _floating_entry_enabled:
		visible = false
	for selector in _view.selectors:
		selector.get_popup().hide()
	if owned_focus:
		focus.release_focus()
		if restore_focus and _previous_focus != null:
			var previous := _previous_focus.get_ref() as Control
			if previous != null and previous.is_visible_in_tree(): previous.grab_focus()
	_previous_focus = null
	_update_blocked()
	if embedded: close_requested.emit()


func _update_blocked() -> void:
	var task_running: bool = _port != null and _port.quick_actions_running()
	_view.shield.visible = not embedded and (_expanded or task_running) and not _exclusive_priority_active()
	var blocked := (_mobile != null and _mobile.blocks_input()) or (_preparation != null and _preparation.blocks_input()) or task_running or (not embedded and (_expanded or _pointer != Pointer.NONE or not _menu_touches.is_empty() or _dismiss_mouse))
	if blocked != _blocked:
		_blocked = blocked
		input_blocked_changed.emit(blocked)


func _queue_fit() -> void:
	if not is_inside_tree() or _fit_tree != null: return
	# Minimum-size changes can be caused by this fit. Leave the current idle
	# queue before fitting again so container layout cannot starve the next frame.
	_fit_tree = get_tree()
	_fit_tree.process_frame.connect(_flush_fit, CONNECT_ONE_SHOT)


func _flush_fit() -> void:
	_fit_tree = null
	_fit()


func _screen_rect() -> Rect2:
	# The overlay follows the physical screen, not the authored battle page. Read
	# the viewport so a letterboxed canvas cannot shrink the draggable area.
	if not is_inside_tree():
		return Rect2()
	return get_global_transform_with_canvas().affine_inverse() * get_viewport().get_visible_rect()


func set_mobile_layout_profile(profile: RocoEdgeMobileLayoutProfile) -> void:
	var next := profile if profile != null else RocoEdgeMobileLayoutProfile.default_profile()
	if _mobile_profile.equals(next): return
	_mobile_profile = next
	if is_node_ready(): _fit()


## Hide the capsule only while the current layout provides another tools entry.
func set_floating_entry_enabled(enabled: bool) -> void:
	if _floating_entry_enabled == enabled: return
	_floating_entry_enabled = enabled
	if not enabled:
		close(false)
		_cancel_pointer()
	if not embedded:
		var identity_visible := _port != null and (true if uses_mobile_surface() else _identity > 0)
		visible = _floating_entry_enabled and identity_visible
	if is_node_ready():
		_fit()


func _fit() -> void:
	if not is_node_ready() or not is_inside_tree(): return
	if embedded:
		_view.entry.hide()
		_view.shield.hide()
		if _preparation != null:
			var design := _preparation.get_node("DesignBounds") as Control
			_preparation.size = design.size
			_preparation.scale = Vector2.ONE * size.x/design.size.x if design.size.x > 0 else Vector2.ONE
		_view.menu.position = Vector2.ZERO
		_view.menu.scale = Vector2.ONE
		var menu_size := size.max(_view.menu.get_combined_minimum_size())
		if not _view.menu.size.is_equal_approx(menu_size): _view.menu.size = menu_size
		return
	var stretch := get_viewport().get_stretch_transform().get_scale().abs()
	if stretch.x <= 0 or stretch.y <= 0: return
	var screen := _screen_rect()
	if not screen.has_area(): return
	var pixels := Rect2(screen.position * stretch, screen.size * stretch)
	var metrics := _mobile_profile.resolve_metrics(pixels)
	_overlay.configure(metrics.safe_rect_px, metrics.density, stretch)
	_layout_overlay()


func _set_overlay_bounds(pixels: Rect2, density := 1.0) -> void:
	_overlay.configure(pixels, density, _overlay.stretch)
	_layout_overlay()


func _layout_overlay() -> void:
	# The entry is pinned to the physical screen; when launched without a
	# floating entry (from the ultra-wide companion card), center the popup.
	_overlay.centered = not _floating_entry_enabled
	var placement := _overlay.placement(_expanded, _view.menu.get_combined_minimum_size())
	_view.entry.scale = placement.entry_scale
	_view.entry.size = RocoEdgeQuickActionsOverlayLayout.ENTRY_SIZE
	_view.entry.visible = _floating_entry_enabled and placement.entry_visible
	_view.entry.position = placement.entry_position
	_view.entry.modulate.a = 1.0 if (_expanded or _dragging or _view.entry.has_focus()) else 0.78
	_view.menu.scale = placement.menu_scale
	# The VBox/ScrollContainer owns the wrapped feedback's width. Assigning its
	# child width here fights the scrollbar's layout and requeues minimum sizes.
	if not _view.menu.size.is_equal_approx(placement.menu_size): _view.menu.size = placement.menu_size
	_view.menu.position = _overlay.menu_position(placement.menu_x, _view.menu.size.y)
	if _mobile != null:
		var viewport := Rect2(_overlay.window_pixels.position/_overlay.stretch,_overlay.window_pixels.size/_overlay.stretch)
		_mobile.set_metrics(viewport,placement.menu_scale)


func _in_control(control: Control, point: Vector2) -> bool:
	return Rect2(Vector2.ZERO, control.size).has_point(control.get_global_transform_with_canvas().affine_inverse() * point)


func _begin_pointer(kind: Pointer, index: int, point: Vector2) -> void:
	_pointer = kind
	_touch_index = index
	_press_point = point * _overlay.stretch
	_press_entry_y = _overlay.entry_pixel_y()
	_dragging = false
	_view.entry.grab_focus()
	_view.entry.set_pressed_no_signal(true)
	_update_blocked()


func _move_pointer(point: Vector2) -> void:
	var pixel_point := point * _overlay.stretch
	if not _dragging and pixel_point.distance_to(_press_point) >= DRAG_THRESHOLD * _overlay.density:
		_dragging = true
		close(false)
		_view.entry.set_pressed_no_signal(true)
	if not _dragging: return
	var origin := _overlay.window_pixels.position.y
	var y := clampf(_press_entry_y + pixel_point.y - _press_point.y, origin, origin + _overlay.travel())
	_overlay.drag_to(y)
	if absf(pixel_point.x - _press_point.x) >= RocoEdgeQuickActionsOverlayLayout.ENTRY_SIZE.x * _overlay.density * 1.5:
		_overlay.snap_side_for_pixel_x(pixel_point.x)
	_layout_overlay()


func _end_pointer(point: Vector2, canceled := false) -> void:
	var dragged := _dragging
	var click := not canceled and not dragged and _in_control(_view.entry, point)
	_pointer = Pointer.NONE
	_touch_index = -1
	_dragging = false
	_view.entry.set_pressed_no_signal(_expanded)
	if canceled:
		var settings := _port.control_settings() if _port != null else null
		if settings != null: _apply_preferences(settings)
	elif dragged and _port != null:
		if not _port.set_quick_actions_height(_overlay.height):
			# A failed write is shown by the host signal; restore the last committed position.
			var committed := _committed_preferences()
			if committed != null:
				_overlay.height = committed.relative_height()
				_fit()
	elif click:
		toggle()
	_update_blocked()


## The last height the host committed, whichever surface wrote it. Null covers the
## host-less runs and a host that has not answered its settings read yet.
func _committed_preferences() -> RocoEdgeQuickActionsPreferences:
	var settings := _port.control_settings() if _port != null else null
	return settings.quick_actions() if settings != null else null


func _cancel_pointer() -> void:
	if _dragging and _port != null:
		var committed := _committed_preferences()
		if committed != null:
			_overlay.height = committed.relative_height()
			_fit()
	_pointer = Pointer.NONE
	_touch_index = -1
	_dragging = false
	# Retiring the gesture also retires its dismiss bookkeeping; leaving it
	# behind would keep blocks_input() true after the overlay is gone.
	_dismiss_mouse = false
	_menu_touches.clear()
	if _view.entry != null: _view.entry.set_pressed_no_signal(_expanded)
	_update_blocked()


## The release that dismissed a hidden-capsule sheet still belongs to this
## overlay. While it is pending, the root must keep consuming pointer events even
## though close() already hid it.
func _pointer_state_pending() -> bool:
	return _pointer != Pointer.NONE or _dismiss_mouse or not _menu_touches.is_empty()


func _input(event: InputEvent) -> void:
	if _preparation != null and _preparation.blocks_input(): return
	if _mobile != null and _mobile.blocks_input(): return
	if embedded: return
	if not is_visible_in_tree():
		# A hidden-capsule sheet closes on the dismissing pointer press, which
		# hides this root. The matching release (and the native touch paired with
		# an emulated mouse press) must still reach the overlay so it is consumed
		# instead of pressing the control underneath, and so the dismiss
		# bookkeeping — and the input gate it holds — retires. Node input does
		# not depend on CanvasItem visibility.
		if not _pointer_state_pending(): return
		_dispatch_pointer(event)
		_update_blocked()
		return
	if RocoEdgeTextContextMenu.is_open_in_window(get_window()): return
	_sync_priority()
	if _exclusive_priority_active(): return
	for selector in _view.selectors:
		if selector.get_popup().visible: return
	if event is InputEventKey:
		_handle_key(event)
		return
	_dispatch_pointer(event)
	_update_blocked()


func _dispatch_pointer(event: InputEvent) -> void:
	if event is InputEventMouse:
		_handle_mouse(event)
	elif event is InputEventScreenTouch:
		_handle_touch(event)
	elif event is InputEventScreenDrag:
		_handle_drag(event)


func _handle_key(event: InputEventKey) -> void:
	if _text_input_active(): return
	if _pointer != Pointer.NONE:
		get_viewport().set_input_as_handled()
		if event.pressed and event.keycode == KEY_ESCAPE: _cancel_pointer()
		return
	if not _expanded and _view.entry.has_focus() and event.keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
		get_viewport().set_input_as_handled()
		if event.pressed and not event.echo: open()
		return
	if not event.ctrl_pressed and not event.alt_pressed and not event.shift_pressed and not event.meta_pressed and event.is_action_pressed(RocoEdgeControlBindings.QUICK_ACTIONS_ACTION, false, true):
		toggle()
		get_viewport().set_input_as_handled()
	elif _expanded:
		if event.physical_keycode == _keycode or event.keycode == _keycode:
			get_viewport().set_input_as_handled()
			return
		if not event.pressed or event.echo:
			if event.keycode in [KEY_TAB, KEY_ESCAPE]: get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_ESCAPE:
			close()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_TAB:
			var focus := get_viewport().gui_get_focus_owner()
			var next: Control = focus.find_prev_valid_focus() if event.shift_pressed and focus != null else (focus.find_next_valid_focus() if focus != null else null)
			if next == null or not _view.menu.is_ancestor_of(next):
				if _mobile != null:
					_mobile.focus_module()
					get_viewport().set_input_as_handled()
					return
				next = _view.close
			next.grab_focus()
			get_viewport().set_input_as_handled()
	elif _port != null and _port.quick_actions_running():
		get_viewport().set_input_as_handled()


func _handle_mouse(event: InputEventMouse) -> void:
	if _pointer == Pointer.TOUCH:
		get_viewport().set_input_as_handled()
		return
	if _dismiss_mouse:
		# The dismissing gesture owns every pointer event until its release, even
		# if the pointer slides onto the capsule before lifting: consuming it here
		# retires the dismiss state instead of stranding it (and its input block).
		get_viewport().set_input_as_handled()
		if event is InputEventMouseButton and not event.pressed:
			_dismiss_mouse = false
			_update_blocked()
		return
	# Native touch is handled once below; Godot's emulated mouse must not toggle again.
	# The guard only applies while the capsule that owns the native touch is shown:
	# a hidden capsule has no native counterpart to defer to.
	if event.device == InputEvent.DEVICE_ID_EMULATION and _view.entry.visible and _in_control(_view.entry, event.position):
		get_viewport().set_input_as_handled()
		return
	if _pointer == Pointer.MOUSE:
		get_viewport().set_input_as_handled()
		if event is InputEventMouseMotion: _move_pointer(event.position)
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed: _end_pointer(event.position)
		return
	if event is InputEventMouseButton and event.pressed and not is_visible_in_tree() and _pointer_state_pending():
		# A hidden overlay is still retiring a dismissal; its remaining press
		# belongs to the dismissed surface, not to the control it was covering.
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if _view.entry.visible and _in_control(_view.entry, event.position):
			_begin_pointer(Pointer.MOUSE, -1, event.position)
			get_viewport().set_input_as_handled()
		elif _expanded and not _in_control(_view.menu, event.position):
			_dismiss_mouse = true
			close()
			get_viewport().set_input_as_handled()


func _handle_touch(event: InputEventScreenTouch) -> void:
	if _pointer == Pointer.TOUCH and event.index == _touch_index:
		get_viewport().set_input_as_handled()
		if not event.pressed: _end_pointer(event.position, event.canceled)
		return
	if _pointer != Pointer.NONE:
		if event.pressed and not event.index in _menu_touches: _menu_touches.append(event.index)
		elif not event.pressed: _menu_touches.erase(event.index)
		get_viewport().set_input_as_handled()
		_update_blocked()
		return
	if not event.pressed and event.index in _menu_touches:
		_menu_touches.erase(event.index)
		if not _expanded: get_viewport().set_input_as_handled()
		_update_blocked()
	elif event.pressed and (_dismiss_mouse or not is_visible_in_tree()):
		# The emulated mouse that dismissed the sheet is dispatched just before
		# its native touch. While that dismissal is retiring, the overlay owns
		# the rest of the gesture; consume it here instead of pressing the
		# control the dismissed sheet was covering. A visible, expanded sheet
		# still handles second-finger presses through the normal branch below.
		if not event.index in _menu_touches: _menu_touches.append(event.index)
		get_viewport().set_input_as_handled()
		_update_blocked()
	elif event.pressed and _view.entry.visible and _in_control(_view.entry, event.position) and _pointer == Pointer.NONE:
		_begin_pointer(Pointer.TOUCH, event.index, event.position)
		get_viewport().set_input_as_handled()
	elif _expanded:
		if event.pressed and not event.index in _menu_touches: _menu_touches.append(event.index)
		if not _in_control(_view.menu, event.position):
			close()
			get_viewport().set_input_as_handled()


func _handle_drag(event: InputEventScreenDrag) -> void:
	if _pointer == Pointer.TOUCH and event.index == _touch_index:
		_move_pointer(event.position)
		get_viewport().set_input_as_handled()
	elif not _expanded and event.index in _menu_touches:
		get_viewport().set_input_as_handled()


func set_appearance(inspector_theme: Theme, preparation_theme: Theme, dark: bool) -> void:
	theme = inspector_theme
	for selector: OptionButton in _view.selectors: selector.get_popup().theme = inspector_theme
	if _preparation != null: _preparation.set_appearance(preparation_theme,dark)

func show_state_presets() -> void:
	show_state_preparation()
	if _preparation != null: _preparation.show_presets()

func show_battle_preparation() -> void:
	show_section(Section.MAINTENANCE)
	if _preparation != null: _preparation.show_battle_preparation()

func show_state_preparation() -> void:
	show_section(Section.MAINTENANCE)
	if _preparation != null: _preparation.show_state()

func show_section(section: Section) -> void:
	_section = section
	_hide_background_settings()
	if _mobile != null:
		var page := RocoEdgeMobileQuickActions.Module.HP
		match section:
			Section.PP_DRAIN: page = RocoEdgeMobileQuickActions.Module.PP
			Section.RECOVERY: page = RocoEdgeMobileQuickActions.Module.RECOVERY
			Section.TRAVEL: page = RocoEdgeMobileQuickActions.Module.MAP
			Section.ACCOUNT, Section.TOOLS: page = RocoEdgeMobileQuickActions.Module.MORE
		_mobile.select_module(page)
		open()
		return
	if _view.section_layouts != null:
		_expanded = true
		_view.menu.show()
		_update_actions()
		_query_actions()
		_fit()
		return
	var shown: Array[Control] = []
	for group in _view.section_groups:
		if group.section == section:
			shown = group.controls
			break
	for child in _view.actions.get_children():
		var control := child as Control
		if control == null: continue
		control.visible = section == Section.ALL or control == _view.status or shown.has(control)
	_view.maintenance_hint.text = RocoEdgeQuickActionsRules.maintenance_hint(section == Section.HP_DRAIN)
	_view.hp_button.visible = section != Section.PP_DRAIN
	_view.pp_button.visible = section != Section.HP_DRAIN
	_view.pet_title.text = RocoEdgeQuickActionsRules.pet_title(section == Section.HP_DRAIN)
	_expanded = true
	_view.menu.show()
	_update_actions()
	_query_actions()
	_fit()

func _combat_blocks_refresh() -> bool:
	if _port == null: return false
	# A replacement read has not certified an idle state yet, even if the old projection is empty.
	if _port.pending_operation(RocoEdgeRequestOperation.COMBAT_REFRESH): return true
	var current: RocoEdgeCombatReadSnapshot = _port.combat_snapshot()
	return current != null and current.status().phase().is_active()


func _on_combat_state_changed() -> void:
	if not (_expanded or _inline_visible):
		return
	if _refresh_again:
		_query_actions()
		return
	_update_actions()


func _query_actions() -> void:
	if _port == null or not _port.account_session_online():
		_update_actions()
		return
	if not (_expanded or _inline_visible): return
	# Bag/inventory reads wait for both combat and the maintenance/finalizer lease.
	# Keep one refresh intent across intermediate media/account notifications.
	if _combat_blocks_refresh() or _port.quick_actions_running():
		_refresh_again = true
		_update_actions()
		return
	if _port.quick_actions_pending():
		# An in-flight query publishes its own fresh snapshot.
		return
	# Clear the intent before dispatching: the host may publish synchronously and the
	# resulting apply must not see the old intent and start a nested query.
	_refresh_again = false
	var submitted: bool = _port.quick_actions_query()
	if not submitted:
		# A refused query dispatches nothing and reports nothing. Restore the retry
		# intent and put the refusal where this panel already shows failures.
		_refresh_again = true
		_show_failure("快捷操作刷新未能提交，请稍后重试。")
		return
	_update_actions()


func _invalidate_actions() -> void:
	# Only a sourced invalidation needs a read after the current request.
	# Opening another view while that read is pending must not perpetuate it.
	_refresh_again = true
	_query_actions()


func _apply_actions() -> void:
	if _port == null or _restoring_choices: return
	_restoring_choices = true
	var state: RocoEdgeQuickActionsSnapshot = _port.quick_actions_snapshot()
	if state != null and state != _applied_snapshot:
		_bind_scene_choices(state)
		_bind_hp_potions(state)
		var previous := _maintenance.selected_pet()
		_maintenance.set_pets(state.pets())
		_select_pet(_presenter.render_pets(_maintenance.pets(), previous))
		var method: int = RocoEdgeQuickActionsRules.recovery_method_choice(state.recovery_method())
		_view.recovery.set_pressed_no_signal(method != RocoEdgeQuickRecoveryMethod.OFF)
		if method != RocoEdgeQuickRecoveryMethod.OFF: _view.recovery_method.select(_view.recovery_method.get_item_index(method))
		if _view.pp_pet_choice != null: _restore_pp_selection()
	_applied_snapshot = state
	_restoring_choices = false
	_update_actions()
	_update_blocked()
	_restore_recovery()
	if _refresh_again and not _port.quick_actions_pending(): _query_actions()


func _select_pet(index: int) -> void:
	_maintenance.select_pet(index)
	_bind_hp_second_pets()
	if _view.pp_pet_choice == null: _select_pp_pet(index)


func _select_pp_pet(index: int) -> void:
	var previous_pp := _maintenance.selected_pp_pet()
	_maintenance.select_pp_pet(index)
	_select_skill(_presenter.render_skills(_maintenance.skills(), previous_pp, _maintenance.selected_pp_pet(), _maintenance.selected_skill()))
	_remember_pp()


func _select_skill(index: int) -> void:
	var skill := _maintenance.select_skill(index)
	_view.target_pp.max_value = float(skill.pp()) if skill != null else 0.0
	_update_actions()
	_remember_pp()


func _update_actions() -> void:
	if not is_node_ready(): return
	if _view.section_layouts != null:
		var page := "Hp" if _section == Section.HP_DRAIN else ("Pp" if _section == Section.PP_DRAIN else "State" if _section == Section.MAINTENANCE else "Tools")
		_bind_section_layout(_view.section_layouts.get_node(page), _view.actions)
	if _view.replay_skill_click != null:
		var choices := _saved_choices()
		_view.replay_skill_click.set_pressed_no_signal(choices == null or choices.replay_skill_click())
		_view.replay_skill_click.disabled = _external_blocked
	if _view.community_descriptions != null:
		var community_choices := _saved_choices()
		_view.community_descriptions.set_pressed_no_signal(community_choices != null and community_choices.community_descriptions())
		_view.community_descriptions.disabled = _external_blocked
	var state := RocoEdgeQuickActionsPresenter.ActionState.new()
	state.has_host = _port != null
	state.online = _port != null and _port.account_session_online()
	state.snapshot = _port.quick_actions_snapshot() if _port != null else null
	state.pending = _port != null and _port.quick_actions_pending()
	state.combat_blocked = _combat_blocks_refresh()
	state.external_blocked = _external_blocked
	state.can_cancel = _port != null and _port.quick_actions_can_cancel()
	state.dashboard = dashboard
	state.pair = pair_mode()
	state.hp_section = _mobile != null or _section in [Section.ALL, Section.MAINTENANCE, Section.HP_DRAIN]
	var multi := dashboard or _mobile != null
	_presenter.render_actions(state, _maintenance, _navigation, multi, _hp_preview(multi))
	if _view.pp_pet_choice != null: _view.pp_pet_choice.disabled = _view.pet_choice.disabled
	if _mobile != null:
		_mobile.configure(_view, _maintenance, _navigation, _presenter.catalog)
		_mobile.refresh(state)
	if _preparation != null:
		_preparation.configure(_view,_maintenance,_presenter.catalog)
		_preparation.refresh()
		_preparation.visible = _section == Section.MAINTENANCE
		_view.menu.visible = not _preparation.visible
	presentation_changed.emit()


func _bind_section_layout(markers: Node, target: Node) -> void:
	for child: Node in target.get_children():
		var control := child as Control
		if control == null: continue
		var authored := markers.get_node_or_null(NodePath(child.name)) as Control
		control.visible = authored != null
		if authored == null: continue
		control.position = authored.position
		control.size = authored.size
		# Containers retain their own child layout. Only authored free-positioned
		# subgroups (task buttons and map actions) have nested geometry markers.
		if authored.get_child_count() > 0: _bind_section_layout(authored, control)


func _set_recovery(enabled: bool) -> void:
	var method: int = RocoEdgeQuickRecoveryMethod.OFF
	if enabled:
		var index := _view.recovery_method.selected
		if index < 0 or index >= _view.recovery_method.item_count or _view.recovery_method.is_item_disabled(index):
			_apply_actions()
			_show_failure("请先选择有效的战后恢复方式。")
			return
		var selected_method := _view.recovery_method.get_item_id(index)
		if RocoEdgeQuickActionsRules.recovery_method_choice(selected_method) == RocoEdgeQuickRecoveryMethod.OFF:
			_apply_actions()
			_show_failure("战后恢复方式无效，请重新选择。")
			return
		method = selected_method
	_recovery_restored = true
	if _port == null or not _port.quick_actions_set_recovery(method):
		_apply_actions()
		_show_failure("当前无法更新战后恢复设置，请稍后重试。")
	else: _port.remember_tool_recovery(enabled)


func _change_recovery_method(_index: int) -> void:
	_set_recovery(true)


func _toggle_theatre() -> void:
	if dashboard:
		if _port == null or not _port.quick_actions_enter_theatre(): _show_failure("当前无法进入大剧院")
		else: _action_completed("正在进入大剧院…")
		return
	var state: RocoEdgeQuickActionsSnapshot = _port.quick_actions_snapshot() if _port != null else null
	if state == null or not _port.quick_actions_toggle_theatre(state.scene_id()): _show_failure("当前无法切换大剧院，请先结束战斗或任务。")
	else: _action_completed("正在切换地图，等待服务器确认…")


func _jump_scene() -> void:
	if not dashboard and _mobile == null: _view.scene_id.apply()
	var destination := int(_view.scene_id.value)
	if dashboard:
		var number_text := _view.map_search.text.get_slice("·", 0).strip_edges()
		if not number_text.is_valid_int():
			_show_failure("请输入有效的地图编号")
			return
		destination = int(number_text)
	if destination <= 0 or destination > 65535:
		_show_failure("地图编号应在 1–65535 之间")
		return
	if _port == null or not _port.quick_actions_move_to_scene(destination):
		_show_failure("当前无法提交地图跳转，请先结束战斗或任务。")
	else: _action_completed("正在跳转地图 %d，等待服务器确认…" % destination)


func _bind_scene_choices(state: RocoEdgeQuickActionsSnapshot) -> void:
	if _navigation.synchronize(state.scenes()):
		_navigation.set_overflow(_presenter.render_scenes(_navigation.scenes()))
		if _navigation.scene_overflow(): _show_failure("地图目录超出控件容量，暂时无法跳转" if dashboard else "地图目录超过场景控件容量，请直接输入编号跳转。")
	var choices := _saved_choices()
	if (dashboard or _mobile != null) and choices != null and choices.map_scene() != null:
		_navigation.mark_edited()
		_view.scene_id.set_value_no_signal(int(choices.map_scene().id()))
	elif not _navigation.edited(): _view.scene_id.set_value_no_signal(state.scene_id())
	_sync_scene_label(state)


func _sync_scene_label(state: RocoEdgeQuickActionsSnapshot) -> void:
	if dashboard:
		_set_map_caption()
		_presenter.filter_maps(_navigation.scenes(), _view.map_search.text)
		return
	_presenter.sync_scene_label(_navigation.scenes(), int(_view.scene_id.value), state.scene_id(), _navigation.scene_overflow())


func _select_scene(index: int) -> void:
	if dashboard:
		if index < 0 or _view.scene_choice.get_item_id(index) <= 0: return
		_navigation.mark_edited()
		_view.scene_id.set_value_no_signal(_view.scene_choice.get_item_id(index))
		_set_map_caption(true)
		_remember_map()
		return
	if index <= 0 or _navigation.scene_overflow(): return
	_navigation.mark_edited()
	_view.scene_id.set_value_no_signal(_view.scene_choice.get_item_id(index))
	var state: RocoEdgeQuickActionsSnapshot = _port.quick_actions_snapshot() if _port != null else null
	if state != null: _sync_scene_label(state)


func _edit_scene_id(_value: float) -> void:
	_navigation.mark_edited()
	var state: RocoEdgeQuickActionsSnapshot = _port.quick_actions_snapshot() if _port != null else null
	if state != null: _sync_scene_label(state)


func _switch_server() -> void:
	_navigate_session(RocoEdgeSessionNavigationDialog.Action.SWITCH_SERVER)


func _relogin() -> void:
	_navigate_session(RocoEdgeSessionNavigationDialog.Action.RELOGIN)


func set_navigation_dialog(dialog: RocoEdgeSessionNavigationDialog) -> void:
	_navigation_dialog = dialog


func _navigate_session(action: RocoEdgeSessionNavigationDialog.Action) -> void:
	if _external_blocked: return
	var accepted := false
	# The dialog identifies its own host by reference; the asset seam is that same host
	# the composition root bound into the dialog, not a second session owner.
	var owner_host: Variant = _port.assets() if _port != null else null
	if _navigation_dialog != null:
		accepted = _navigation_dialog.request(action, owner_host)
	elif RocoEdgeSessionNavigationDialog.has_live_battle(owner_host):
		# Standalone presentations without the owning overlay must not bypass consent.
		_show_failure("当前正在战斗，暂时无法显示确认窗口，请稍后重试。")
		return
	else:
		accepted = RocoEdgeSessionNavigationDialog.submit(owner_host, action)
	if accepted:
		close()
	else:
		_show_failure("暂时无法切换服务器，请稍后重试。" if action == RocoEdgeSessionNavigationDialog.Action.SWITCH_SERVER else "暂时无法返回登录界面，请稍后重试。")


func _session_failed(id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if operation in [RocoEdgeRequestOperation.SESSION_DESTROY, RocoEdgeRequestOperation.AUTH_CLEAR_SESSION]: _show_failure(message)


func _show_runtime_failure(error: RocoEdgeRuntimeError) -> void:
	if error == null:
		push_warning("Quick actions received a missing runtime error")
		_show_failure("快捷操作失败，请稍后重试。")
		return
	var message := String(error.message())
	if message.is_empty():
		push_warning("Quick actions received a runtime error without a message: %s" % error.code())
		message = "快捷操作失败，请稍后重试。"
	if error.retryability() == RocoEdgeRuntimeError.RETRYABILITY_RETRYABLE:
		message += "（可重试）"
	_show_failure(message)
	_runtime_failure = error
	_view.status.tooltip_text = _failure_diagnostic(error)


func _failure_diagnostic(error: RocoEdgeRuntimeError) -> String:
	var class_text := "未分类"
	match error.error_class():
		RocoEdgeRuntimeError.CLASS_BUSINESS_REJECTION: class_text = "业务拒绝"
		RocoEdgeRuntimeError.CLASS_TASK_LOCAL: class_text = "任务局部失败"
	var retry_text := "未声明"
	match error.retryability():
		RocoEdgeRuntimeError.RETRYABILITY_RETRYABLE: retry_text = "可重试"
		RocoEdgeRuntimeError.RETRYABILITY_DO_NOT_REPLAY: retry_text = "不可自动重放"
	var lines := PackedStringArray(["错误：%s" % error.code(), "类别：%s" % class_text, "重试性：%s" % retry_text])
	var causes: Array[RocoEdgeRuntimeError] = error.causes()
	for cause: RocoEdgeRuntimeError in causes:
		if cause != null: lines.append("原因：%s" % _failure_cause_summary(cause))
	if causes.is_empty(): lines.append("说明：%s" % error.message())
	return "\n".join(lines)


func _failure_cause_summary(error: RocoEdgeRuntimeError) -> String:
	var summary := "%s（%s）" % [error.message(), error.code()]
	for cause: RocoEdgeRuntimeError in error.causes():
		if cause != null: summary += " → " + _failure_cause_summary(cause)
	return summary


func _action_failed(error: RocoEdgeRuntimeError) -> void:
	_hp_drain_submission_pending = false
	_show_runtime_failure(error)
	_update_actions()


func _action_completed(message: String) -> void:
	if _hp_drain_submission_pending:
		_hp_drain_submission_pending = false
		_maintenance.clear_hp_targets()
	_runtime_failure = null
	_view.status.text = message
	_view.status.tooltip_text = message
	_view.status.visible = not dashboard and not message.is_empty()
	feedback_changed.emit(message)
	_update_actions()
	if _refresh_again: _query_actions()


## HP-drain admission preview from shared Rust, using the current snapshot and selection.
func _hp_preview(multi: bool) -> RocoEdgeQuickHpDrainPreview:
	if _port == null: return null
	var snapshot: RocoEdgeQuickActionsSnapshot = _port.quick_actions_snapshot()
	if snapshot == null: return null
	var index := _view.hp_potion_choice.selected
	var valid := _maintenance.potion_selection_valid(index)
	var potion: RocoEdgeQuickHpPotion = _maintenance.potion(index) if valid else null
	var unavailable := not valid or _maintenance.remembered_potion_missing()
	if multi:
		return snapshot.hp_drain_preview(RocoEdgeQuickActionsSnapshot.HP_DRAIN_MANY, _maintenance.hp_targets(), potion, unavailable)
	var pair := pair_mode()
	var targets: Array[RocoEdgeQuickPet] = []
	var pet := _maintenance.selected_pet()
	if pet != null: targets.append(pet)
	if pair:
		var second := _maintenance.selected_second_pet()
		if second != null: targets.append(second)
	return snapshot.hp_drain_preview(
		RocoEdgeQuickActionsSnapshot.HP_DRAIN_PAIR if pair else RocoEdgeQuickActionsSnapshot.HP_DRAIN_SINGLE,
		targets, potion, unavailable)


func _run_maintenance(kind: int) -> void:
	if not RocoEdgeHostBinding.require_host(_port, self, "_run_maintenance"): return
	if not RocoEdgeQuickActionsRules.maintenance_kind_valid(kind): _show_failure("无法识别宠物维护类型 #%d" % kind); return
	if kind == RocoEdgePetMaintenance.HP:
		# 准入规则（目标、存活数量、逃跑宠物、药剂库存）由共享预览给出，提交时后端校验仍是权威；
		# 这里只把窗口选择映射成宿主参数。
		var multi := dashboard or _mobile != null
		var pet: RocoEdgeQuickPet = null
		var pair := false
		var second: RocoEdgeQuickPet = null
		if not multi:
			pet = _maintenance.selected_pet()
			if pet == null: return
			pair = pair_mode()
			second = _maintenance.selected_second_pet()
			if pair and second == null: return
		var preview := _hp_preview(multi)
		if preview == null:
			_show_failure("当前无法校验压血选择")
			return
		if not preview.ready():
			_show_failure(String(preview.message()))
			return
		var potion := _maintenance.potion(_view.hp_potion_choice.selected)
		if multi:
			if not _port.quick_actions_drain_hp_many(_maintenance.hp_targets(), potion):
				_show_failure("当前无法提交多宠压血任务")
				return
			_hp_drain_submission_pending = true
			return
		if pair:
			if not _port.quick_actions_drain_hp_pair(pet, second, potion): _show_failure("当前无法提交双宠压血任务")
			return
		if not _port.quick_actions_drain_hp(pet, potion, null):
			_show_failure("当前无法提交压血任务")
	else:
		var pp_pet := _maintenance.selected_pp_pet()
		if pp_pet == null or _maintenance.selected_skill() <= 0: return
		if not _port.quick_actions_maintain_pet_in_scene(pp_pet, _maintenance.selected_skill(), kind, int(_view.target_pp.value), RocoEdgeMaintenanceRoute.CASTLE):
			_show_failure("当前无法提交压 PP 任务，请检查所选技能和目标 PP")


static func _hp_recovery_label(description: String) -> String:
	return RocoEdgeQuickActionsRules.hp_recovery_label(description)


func _bind_hp_second_pets() -> void:
	var pets := _maintenance.pets()
	var selected := _presenter.render_hp_second_pets(pets, _maintenance.selected_pet(), _maintenance.selected_second_pet())
	_maintenance.set_second(pets[selected] if selected >= 0 else null)
	_update_actions()


func _select_hp_second(index: int) -> void:
	_maintenance.select_second(index, _view.hp_second_choice.is_item_disabled(index))
	_update_actions()


func _bind_hp_potions(state: RocoEdgeQuickActionsSnapshot) -> void:
	var selected_id := 0
	var choices := _saved_choices()
	if choices != null and choices.hp_potion() != null: selected_id = int(choices.hp_potion().id())
	else:
		var selected_potion := _maintenance.potion(_view.hp_potion_choice.selected)
		if selected_potion != null: selected_id = selected_potion.id()
	_maintenance.set_hp_potions(state.hp_potions())
	var rendered := _presenter.render_hp_potions(_maintenance.hp_potions(), selected_id)
	_maintenance.set_hp_potion_flags(rendered.overflow, rendered.missing)
	if _maintenance.hp_potion_overflow(): _show_failure("回血药剂目录超出控件容量，目前只能选择不使用药剂")


func _cancel_running_maintenance() -> void:
	if _port != null and not _port.quick_actions_cancel(): _show_failure("当前任务正在收尾或已经结束。")


func _exit_tree() -> void:
	if _fit_tree != null and _fit_tree.process_frame.is_connected(_flush_fit):
		_fit_tree.process_frame.disconnect(_flush_fit)
	_fit_tree = null
	bind(null)


func set_secondary_capture_panel(panel: RocoEdgeControlSettingsPanel) -> void:
	_secondary_capture = panel
	_apply_input_context()


func set_inline_visible(value: bool) -> void:
	if _inline_visible == value: return
	_inline_visible = value
	if value: _query_actions()


func set_catalog(catalog: RocoEdgeOfficialCatalog) -> void:
	_applied_snapshot = null
	_presenter.catalog = catalog
	if _port != null: _apply_actions()


func _store_all() -> void:
	if _external_blocked or _port == null: return
	if not _port.quick_actions_store_all(): _show_failure("当前无法入库，请先结束战斗或任务")
	else: _action_completed("正在将背包宠物全部入库…")


func set_input_blocked(blocked: bool) -> void:
	_external_blocked = blocked
	_view.background_settings.set_input_blocked(blocked)
	if _view.music_settings != null: _view.music_settings.set_input_blocked(blocked)
	var assets: Object = _port.assets() if _port != null else null
	var music_available := assets != null and assets.has_method("combat_music_preference")
	if _view.battle_music != null: _view.battle_music.disabled = blocked
	if _view.combat_music_mute != null: _view.combat_music_mute.disabled = blocked or not music_available
	if blocked:
		for selector in _view.selectors: selector.get_popup().hide()
	_update_actions()


func pair_mode() -> bool:
	return _view.hp_mode.selected == HpMode.PAIR

func _recover_all() -> void:
	if _port == null or _external_blocked: return
	var admission: RocoEdgeRequestAdmission = _port.quick_actions_recover_all()
	if admission != null and admission.is_accepted():
		_action_completed("正在恢复背包宠物…")
		return
	_show_failure(_recover_admission_message(admission))


func _recover_admission_message(admission: RocoEdgeRequestAdmission) -> String:
	if admission == null:
		return "恢复请求未提交，请稍后重试。"
	match admission.status():
		RocoEdgeRequestAdmission.STATUS_ALREADY_PENDING:
			return "上一次恢复操作还在处理中，请稍候。"
		RocoEdgeRequestAdmission.STATUS_TEMPORARILY_UNAVAILABLE:
			if _port != null and not _port.account_session_online():
				return "当前未连接服务器，请登录后重试。"
			return "恢复请求暂时无法提交，请稍后重试。"
		RocoEdgeRequestAdmission.STATUS_CAPACITY:
			var capacity := admission.capacity()
			if capacity != null:
				return "当前请求过多（%d/%d），请稍后重试。" % [capacity.in_flight(), capacity.limit()]
			return "当前请求过多，请稍后重试。"
		RocoEdgeRequestAdmission.STATUS_REJECTED:
			var error := admission.error()
			if error != null and not error.message().is_empty():
				return error.message()
			return "恢复请求被拒绝。"
	return "恢复请求未提交，请稍后重试。"

## The saved preferences live in the port; a restore reads that one copy instead of
## keeping a second ledger of the same fact that can drift from it.
func _saved_choices() -> RocoEdgeToolChoices:
	if _port == null or not _port.tool_preferences_available(): return null
	return _port.tool_preferences().choices()

func _report_preference_error() -> void:
	if _port == null or not _port.tool_preferences_available(): return
	var preferences: RocoEdgeToolPreferences = _port.tool_preferences()
	if preferences.choices() == null and _port.tool_preferences_ready(): _show_failure(preferences.error_message())

func _choices_changed() -> void:
	_applied_snapshot = null
	_recovery_restored = true
	if _runtime_failure != null and _runtime_failure.retryability() == RocoEdgeRuntimeError.RETRYABILITY_RETRYABLE:
		_runtime_failure = null
		_view.status.text = ""
		_view.status.tooltip_text = ""
		_view.status.visible = false
		_fit()
	_report_preference_error()
	_apply_actions()

func _restore_pp_selection() -> void:
	var choices := _saved_choices()
	var saved: RocoEdgePpSelection = choices.pp_selection() if choices != null else null
	var selected := _presenter.render_pp_pets(_maintenance.pets(), saved, _maintenance.selected_pp_pet())
	if saved != null: _maintenance.set_skill(saved.skill_id())
	_select_pp_pet(selected)
	if saved == null or selected < 0: return
	var skill := _presenter.render_saved_skill(_maintenance.skills(), saved)
	if skill < 0:
		_maintenance.clear_skill()
		return
	_select_skill(skill)
	_view.target_pp.set_value_no_signal(mini(saved.target_pp(), int(_view.target_pp.max_value)))

func _remember_pp() -> void:
	var pp_pet := _maintenance.selected_pp_pet()
	if _view.pp_pet_choice == null or _restoring_choices or _port == null or pp_pet == null or _maintenance.selected_skill() <= 0: return
	_port.remember_pp_choice(pp_pet, _maintenance.selected_skill(), int(_view.target_pp.value))

func _remember_potion() -> void:
	if (not dashboard and _mobile == null) or _restoring_choices or _port == null: return
	_port.remember_hp_potion(_maintenance.potion(_view.hp_potion_choice.selected))

func _restore_recovery() -> void:
	var choices := _saved_choices()
	if _recovery_restored or choices == null or _port == null: return
	var state: RocoEdgeQuickActionsSnapshot = _port.quick_actions_snapshot()
	if state == null or state.busy() or _port.quick_actions_pending() or _combat_blocks_refresh(): return
	_recovery_restored = true
	var enabled := state.recovery_method() != RocoEdgeQuickRecoveryMethod.OFF
	if enabled == choices.recovery_enabled(): return
	# The same refusal the manual toggle above reports: it answers nothing at all, and this
	# restore runs once, so the toggle and the host's snapshot would stay split in silence.
	var method: int = RocoEdgeQuickRecoveryMethod.AUTO if choices.recovery_enabled() else RocoEdgeQuickRecoveryMethod.OFF
	if not _port.quick_actions_set_recovery(method): _show_failure("当前无法更新战后恢复设置，请稍后重试。")

func _filter_maps(text: String) -> void:
	if not dashboard or _navigation.scene_overflow(): return
	_presenter.filter_maps(_navigation.scenes(), text)

func _set_map_caption(force := false) -> void:
	_presenter.set_map_caption(_navigation.scenes(), force)

func _remember_map() -> void:
	if not dashboard or _restoring_choices or _port == null: return
	var value := _navigation.remembered_map(_view.map_search.text, int(_view.scene_id.value))
	if value > 0: _port.remember_tool_map(value)

func _map_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_DOWN:
		_view.scene_choice.show_popup()
		get_viewport().set_input_as_handled()


func _on_hp_pet_changed(index: int) -> void:
	_select_pet(index)
	_update_actions()

func _toggle_mobile_appearance() -> void:
	_mobile_dark = not _mobile_dark
	_apply_mobile_appearance()
func _apply_mobile_appearance(announce := true) -> void:
	if _mobile == null: return
	var value := mobile_dark_theme if _mobile_dark else mobile_light_theme
	theme = value
	_view.background_settings.theme = value
	if _view.music_settings != null: _view.music_settings.theme = value
	_mobile.set_appearance(value,_mobile_dark)
	if announce: appearance_changed.emit(_mobile_dark)
func set_mobile_inspector_hidden(hidden: bool) -> void:
	if _mobile != null: _mobile.set_inspector_hidden(hidden)


## One shared dark state: the inspector seeds this surface without re-emitting,
## so the two presentations cannot ping-pong appearance signals.
func set_mobile_appearance(dark: bool) -> void:
	if _mobile_dark == dark: return
	_mobile_dark = dark
	_apply_mobile_appearance(false)
func mobile_dark() -> bool:
	return _mobile_dark
func uses_mobile_surface() -> bool:
	return _mobile != null
func _on_mobile_modal_changed() -> void:
	_sync_priority()
	_update_blocked()

func _bind_mobile() -> void:
	_mobile.appearance_requested.connect(_toggle_mobile_appearance)
	_mobile.settings_requested.connect(settings_requested.emit)
	_mobile.inspector_requested.connect(inspector_requested.emit)
	_mobile.close_requested.connect(close)
	_mobile.modal_changed.connect(_on_mobile_modal_changed)
	_mobile.feedback_changed.connect(feedback_changed.emit)
	_mobile.hp_pet_selected.connect(_toggle_hp_target)
	_mobile.pp_pet_selected.connect(_choose_pp_pet)
	_mobile.hp_clear_requested.connect(_clear_hp_targets)
	_mobile.skill_selected.connect(_choose_skill)
	_mobile.potion_selected.connect(_choose_hp_potion)
	_mobile.pp_value_changed.connect(_choose_pp_value)
	_mobile.recovery_toggled.connect(_set_recovery)
	_mobile.recovery_method_selected.connect(_mobile_recovery_method)
	_mobile.map_selected.connect(_mobile_map)
	_mobile.hp_requested.connect(_run_maintenance.bind(RocoEdgePetMaintenance.HP))
	_mobile.pp_requested.connect(_run_maintenance.bind(RocoEdgePetMaintenance.PP))
	_mobile.recover_requested.connect(_recover_all)
	_mobile.store_requested.connect(_store_all)
	_mobile.jump_requested.connect(_jump_scene)
	_mobile.theatre_requested.connect(_toggle_theatre)
	_mobile.logs_requested.connect(_open_runtime_logs)
	_mobile.local_replay_requested.connect(_open_local_replay)
	_mobile.background_requested.connect(_show_background_settings)
	_mobile.music_requested.connect(_show_music_settings)
	_mobile.music_mute_toggled.connect(_toggle_combat_music_mute)
	_mobile.switch_server_requested.connect(_switch_server)
	_mobile.relogin_requested.connect(_relogin)
	_mobile.cancel_requested.connect(_cancel_running_maintenance)

func _toggle_hp_target(index: int) -> void:
	if _view.pet_choice.disabled: return
	_hp_drain_submission_pending = false
	_maintenance.toggle_hp_target(index)
	_update_actions()

func _clear_hp_targets() -> void:
	if _view.pet_choice.disabled: return
	_hp_drain_submission_pending = false
	_maintenance.clear_hp_targets()
	_update_actions()

func _choose_pp_pet(index: int) -> void:
	_view.pp_pet_choice.select(index)
	_select_pp_pet(index)

func _choose_skill(index: int) -> void:
	_view.skill_choice.select(index)
	_select_skill(index)

func _choose_hp_potion(index: int) -> void:
	_view.hp_potion_choice.select(index)
	_maintenance.set_hp_potion_flags(_maintenance.hp_potion_overflow(), false)
	_remember_potion()
	_update_actions()

func _choose_pp_value(value: int) -> void:
	_view.target_pp.set_value_no_signal(value)
	_remember_pp()
	_update_actions()

func _mobile_recovery_method(index: int) -> void:
	_view.recovery_method.select(index)
	_change_recovery_method(index)

func _mobile_map(id: int) -> void:
	_view.scene_id.set_value_no_signal(id)
	_navigation.mark_edited()
	var state: RocoEdgeQuickActionsSnapshot = _port.quick_actions_snapshot() if _port != null else null
	if state != null: _sync_scene_label(state)
	if _port != null: _port.remember_tool_map(id)
	_update_actions()


func _bind_preparation() -> void:
	_preparation.appearance_requested.connect(appearance_requested.emit)
	_preparation.modal_changed.connect(_update_blocked)
	_preparation.manage_presets_requested.connect(state_presets_requested.emit)
	_preparation.feedback_changed.connect(feedback_changed.emit)
	_preparation.hp_pet_selected.connect(_toggle_hp_target)
	_preparation.hp_clear_requested.connect(_clear_hp_targets)
	_preparation.pp_pet_selected.connect(_choose_pp_pet)
	_preparation.skill_selected.connect(_choose_skill)
	_preparation.potion_selected.connect(_choose_hp_potion)
	_preparation.pp_value_changed.connect(_choose_pp_value)
	_preparation.hp_requested.connect(_run_maintenance.bind(RocoEdgePetMaintenance.HP))
	_preparation.pp_requested.connect(_run_maintenance.bind(RocoEdgePetMaintenance.PP))
