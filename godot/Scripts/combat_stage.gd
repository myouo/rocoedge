extends RocoEdgeCombatStagePort
class_name RocoEdgeCombatStage

signal replay_handoff_progress
signal replay_skill_click_changed(slot: int, phase: int)
signal replay_pet_click_changed(slot: int, phase: int)
signal replay_seek_requested(position: int)
## The server answered the PK wait with a timeout. The root shows this line once the
## stage has left its waiting screen, because the battle surface closes with it.
## Replay is deterministic: prepare the opening + first authored cue before
## playback, then keep a short lookahead ahead of the current cue.
const REPLAY_INITIAL_GATE_POSITION := 1
const REPLAY_INITIAL_GATE_END := 3
const REPLAY_LOOKAHEAD_POSITIONS := 3
const REPLAY_SKILL_CLICK_HIGHLIGHT_SEC := 0.08
const REPLAY_SKILL_CLICK_PRESS_SEC := 0.08
const REPLAY_SKILL_CLICK_GAP_SEC := 0.05
const REPLAY_SKILL_CLICK_PRESS_SCALE := 0.95
const REPLAY_PET_WHEEL_PRESS_SEC := 0.16
const REPLAY_PET_WHEEL_GAP_SEC := 0.08
const REPLAY_PET_PANEL_OPEN_SEC := 0.14
const REPLAY_PET_SLOT_PRESS_SEC := 0.24
## A COMBAT_READY request may fail after the opening resources are ready. Retry
## it a bounded number of times with backoff instead of letting the failure
## callback immediately resubmit on every render pass.
const READY_RETRY_DELAYS_SEC := [0.25, 0.75, 2.0]
enum ReplaySkillClickPhase { IDLE, HIGHLIGHT, PRESSED }
## A voluntary switch flashes the pet wheel before choosing the slot; a faint
## replacement was opened by the system and goes straight to the pet panel.
enum ReplayPetClickPhase { IDLE, WHEEL_PRESSED, WHEEL_RELEASED, PET_PRESSED }
var _replay_admitting_serial := -1
var _replay_presented_round := -1
var _replay_skill_click_slot := -1
var _replay_skill_click_phase := ReplaySkillClickPhase.IDLE
var _replay_skill_click_token := 0
var _replay_skill_click_done_token := 0
var _replay_skill_pp_serial := -1
var _replay_skill_pp_owner_position := 0
var _replay_skill_pp_owner_spirit_id := 0
var _replay_skill_pp_overrides: Dictionary[int, int] = {}
# Only clicks that actually committed. The authored cards start from the
# recorded pp-before value, but the inspector keeps showing recorded facts
# until each simulated click releases.
var _replay_skill_pp_committed: Dictionary[int, int] = {}
var _replay_skill_clicks := true
var _replay_pet_click_slot := -1
var _replay_pet_click_phase := ReplayPetClickPhase.IDLE
var _replay_pet_click_previous_panel := CombatPanel.NONE
var _replay_pet_click_panel_consumed := false
var _replay_timing_override: RocoEdgeReplayTimingPreferences = null
var _video_export_saved_scope := -1
var _video_export_fullscreen_stage := false
var _replay_pet_wheel_pressed := false
var _live_admitting_serial := -1
var _diagnostics := RocoEdgeCombatDiagnostics.new()
var _overlay_input_blocked := false
var _window_focused := true
var _terminal_close_requested := false
var _terminal_media_serial := -1

func quick_actions_priority_controls() -> Array[Control]:
	return [_escape_dialog, _result_panel, _action_error_dialog]


## A battle stage is never a quit target: every branch consumes the press. The
## order follows the authored layers. Inspection details are dismissed by the
## inspector's own back handling before this stage is asked.
func back() -> bool:
	if not is_visible_in_tree():
		return false
	if _action_error_dialog.back():
		return true
	if _result_panel.back():
		return true
	if _loading.visible:
		return true
	if _escape_dialog.visible:
		_cancel_escape()
		return true
	if _pet_panel.visible:
		# A forced replacement has no cancel path; the pending switch owns the
		# press until the server answers with a usable replacement.
		if not _forced_switch_open:
			_pet_panel.hide_choices()
		return true
	if _item_panel.visible:
		_item_panel.close()
		return true
	return true


func set_overlay_input_blocked(blocked: bool) -> void:
	_overlay_input_blocked = blocked
	if blocked: retire_battle_input()
	# The workspace owns its persistent inspector, including the settings
	# overlay that is itself blocking battle input. Do not disable that owner.
	if _desktop_inspector != null and desktop_inspector_path.is_empty(): _desktop_inspector.set_input_blocked(blocked)
	if is_instance_valid(_result_panel): _result_panel.refresh_input_context()

## Historical roco-edge OfficialBattleView / BattleStage / BattleHud port.
## The 1600×900 authored layout, atlas regions, labels and anchors come from the archived Stage.


@onready var _canvas: Control = $OfficialBattleCanvas
@onready var _replay_layout: Control = $ReplayLayout
@onready var _replay_bounds: Control = $ReplayLayout/StageBounds
@onready var _custom_background: RocoEdgeBackgroundSurface = $CustomBackground
@onready var _hud: Control = $OfficialBattleCanvas/Hud
@onready var _h5_slot: RocoEdgeViewSlot = $OfficialBattleCanvas/Hud/H5HudSlot
var _h5_hud: Control = null
var _original_hud: RocoEdgeCombatHudDetails = null
@onready var _flash_slot: RocoEdgeViewSlot = $OfficialBattleCanvas/Hud/BattleFlashSlot
var _flash_ui: RocoEdgeFlashBattleUi = null
var _deferred_ui_owner: RocoEdgeDeferredUiImages = null
var _skill_details: Control = null
@onready var _presenter: RocoEdgeCombatGafPresenter = $OfficialBattleCanvas/CombatGafPresenter
@onready var _pet_panel: RocoEdgeCombatPetPanel = $OfficialBattleCanvas/BattlePetChoices
@onready var _item_panel: RocoEdgeCombatItemPanel = $OfficialBattleCanvas/BattleItemChoices
@onready var _escape_dialog: Control = $OfficialBattleCanvas/BattleEscapeDialog
@onready var _action_error_dialog: RocoEdgeCombatActionErrorPanel = $OfficialBattleCanvas/BattleActionError
var _action_error_prompt := RocoEdgeCombatActionErrorPrompt.create()
@onready var _loading: RocoEdgeCombatLoading = $OfficialBattleCanvas/BattleLoading
@onready var _result_panel: RocoEdgeCombatResultPanel = $OfficialBattleCanvas/BattleResult
@onready var _hud_layout_editor: RocoEdgeBattleHudLayoutEditor = get_node_or_null("OfficialBattleCanvas/HudLayoutEditor") as RocoEdgeBattleHudLayoutEditor
@onready var _skill_tooltip: RocoEdgeTooltipBubble = $OfficialBattleCanvas/Hud/SkillTooltip
@onready var _control_tooltip: RocoEdgeOfficialItemTooltip = $OfficialBattleCanvas/Hud/ControlTooltip
@onready var _desktop_inspector_slot: RocoEdgeViewSlot = $InspectorOverlay/DesktopCombatInspectorSlot
## One desktop-composition inspector serves both presentations. A persistent
## workspace already owns it; a standalone stage mounts its authored slot.
var _desktop_inspector: RocoEdgeDesktopCombatInspector = null
var _placement: RocoEdgeCombatDesktopStageLayout
var _runtime_host: Variant = null
var _client: RocoEdgeCombatClient
var _replay_client: RocoEdgeReplayClient
var _official_catalog: RocoEdgeOfficialCatalog
var _music: RocoEdgeCombatMusicControl
var _binding := RocoEdgeHostBinding.new()
var _buttons: Dictionary[String, RocoEdgeOfficialTextureButton] = {}
var _control_states: Dictionary[String, RocoEdgeCombatControlState] = {}
var _control_enabled: Dictionary[String, bool] = {}
var _skill_cards: Dictionary[int, RocoEdgeOfficialTextureButton] = {}
var _skill_slot_ids: Array[int] = [0, 0, 0, 0]
var _skill_slot_disabled: Array[bool] = [true, true, true, true]
var _labels: Dictionary[String, Label] = {}
var _rival_labels: Dictionary[String, Label] = {}
var _demo_icon: TextureRect
var _status: Label
enum CombatPanel { NONE, SKILLS, PETS, RECOVERY, CAPTURE }
## The authored battle-control keys, decoded once at the scene boundary.
enum ControlPanel { NONE, SKILLS, PETS, ITEMS, CAPTURE, ESCAPE }
## Authored scene button names, used only at the ControlBar boundary.
const CONTROL_BINDINGS: Dictionary[int, String] = {
	ControlPanel.SKILLS: "Skills",
	ControlPanel.PETS: "Pets",
	ControlPanel.ITEMS: "Items",
	ControlPanel.CAPTURE: "Capture",
	ControlPanel.ESCAPE: "Escape",
}
var _panel := CombatPanel.NONE
var _control_visual_key := ""
var _control_plan: RocoEdgeCombatControlBarPlan
var _selected_control_panel := ControlPanel.NONE
var _action_waiting_state := RocoEdgeCombatActionWaitingState.create()
var _action_ticket: RocoEdgeCombatActionSubmissionTicket
var _action_failure_signal_seen := false
var _results := RocoEdgeCombatResultRequests.new()
var _escape_scope: RocoEdgeCombatActionScope
var _escape_read: RocoEdgeCombatReadSnapshot
var _escape_scope_captured := false
var _ready_submitted := false
var _waiting_ready_capacity := false
var _ready_generation := 0
var _ready_retry_attempt := 0
var _ready_retry_pending: bool:
	get: return _ready_retry_timer != null and not _ready_retry_timer.is_stopped()
var _ready_retry_exhausted := false
var _ready_retry_generation := 0
var _forced_switch_open := false
var _opening_assets_ready_serial := -1
## Hard wall-clock ceiling for holding the loading overlay during live
## `PLAYING_OPENING`. If opening presentation preloading stalls (for example
## after a fallback confirmation while the UI was throttled), skip the opening
## movie and enter battle controls instead of keeping the mask up forever.
const PLAYING_OPENING_LOADING_DEADLINE_MSEC := 8000
var _playing_opening_wait_serial := -1
var _playing_opening_wait_started_msec := 0
var _shown_actor_keys: Dictionary[String, String] = {}
var _loading_error_message := ""
## A server-side PK timeout retires this wait: the loading screen must not paint again
## for the phase the timeout left behind.
var _pk_wait_overtimed := false
var _battle_view_painted := false
var _error_status := ""
var _projection_error_displayed := false
var _last_phase := -1
var _last_opening_scope_key := ""
## A finished battle or an exited replay keeps its desktop perspective facts so
## the player can still review or screenshot them. Only an ended account session
## (or the next source's own projection) replaces them.
var _retain_perspective := false
var _bound_read: RocoEdgeCombatReadSnapshot
var _warmed_submitted_scope := ""
var _bound_view: RocoEdgeCombatReadView
var _bound_replay_frame: RocoEdgeReplayStageView
var _bound_replay_view: RocoEdgeCombatReadView
var _skill_slots: Array[RocoEdgeCombatReadView.Skill] = []
## Last inputs bound into the four authored skill cells. A media receipt only
## advances the display clock; it must not repeat ~56 node lookups and four
## property-icon key allocations when the legal actor, PP and skills are unchanged.
var _skill_render_key := ""
var _unavailable_presentation: RocoEdgeCombatPresentationFailure
var _display_state: RocoEdgeCombatPlaybackSnapshot
var _retain_cancelled_display := false
var _frontend_preparation_started := false
var _replay_preparing_serial := -1
var _frontend_resources_ready := false

var _role_previews := RocoEdgeCombatRolePreviews.new()
var _countdown := RocoEdgeCombatCountdown.create()
@onready var _countdown_refresh: Timer = $CountdownRefresh
@onready var _ready_retry_timer: Timer = $ReadyRetry
var _escape_confirmation := RocoEdgeCombatEscapeConfirmation.create()
var _hovered_skill_slot := -1
var _flash_style := false
var _flash_style_applied := false
var _flash_round := 0
var _skills_visible := false
enum InspectorMode { OFF, OPPONENT, OWN, BOTH }
const InspectorPresentation = RocoEdgeInspectorPlatform.Presentation
func _presentation_changed() -> void:
	if is_node_ready():
		# The same inspector instance is refitted to the new chrome; no second
		# inspection overlay is mounted.
		_mount_presentation_inspector()
		_build_placement()
		_inspector_mode = _default_inspector_mode()
		_fit_canvas()
		_sync_desktop_inspector()
enum InspectorSide { RIVAL, OWN }
var _inspector_mode := InspectorMode.OPPONENT
@onready var _replay_skill_click_timer: Timer = $ReplaySkillClickTimer


func set_mobile_dark_appearance(dark: bool) -> void:
	if _desktop_inspector != null: _desktop_inspector.set_dark_appearance(dark)

## Mount the one inspection composition. A persistent workspace already owns its
## inspector; a standalone stage mounts its authored slot. Presentation is
## selected before the embedded scene enters the tree.
func _mount_presentation_inspector() -> void:
	if _desktop_inspector != null:
		_desktop_inspector.set_presentation(inspector_presentation)
		return
	if not desktop_inspector_path.is_empty():
		_desktop_inspector = get_node_or_null(desktop_inspector_path) as RocoEdgeDesktopCombatInspector
		if _desktop_inspector == null: return
		# A root-owned instance is already in the tree, so apply its chrome now.
		_desktop_inspector.set_presentation(inspector_presentation)
	else:
		_desktop_inspector = _desktop_inspector_slot.ensure_mounted(_prepare_embedded_inspector) as RocoEdgeDesktopCombatInspector
		if _desktop_inspector == null: return
		_desktop_inspector.layout_changed.connect(_place_desktop_stage)
	_desktop_inspector.scope_changed.connect(_on_desktop_scope_changed)
	if not _desktop_inspector.hud_interactive_edit_requested.is_connected(open_hud_layout_editor):
		_desktop_inspector.hud_interactive_edit_requested.connect(open_hud_layout_editor)
	if _runtime_host != null: _desktop_inspector.bind(_runtime_host)


func _prepare_embedded_inspector(node: Node) -> void:
	var inspector := node as RocoEdgeDesktopCombatInspector
	if inspector != null: inspector.set_presentation(inspector_presentation)


func _build_placement() -> void:
	_placement = RocoEdgeCombatDesktopStageLayout.new(
		self,
		_canvas,
		_replay_layout,
		_replay_bounds,
		_custom_background,
		$VersusBackground,
		_desktop_inspector,
	)


func _ready() -> void:
	_ready_retry_timer.timeout.connect(_retry_ready)
	_mount_presentation_inspector()
	_build_placement()
	_music = RocoEdgeCombatMusicControl.new(Callable(self, "is_visible_in_tree"))
	_music.attach($CombatMusic, _diagnostics)
	_custom_background.background_state_changed.connect(_sync_battle_background_layers)
	_sync_battle_background_layers(
		_custom_background.has_custom_surface(),
		_custom_background.background_opacity(),
		_custom_background.background_mask_opacity(),
	)
	_loading.pk_cancel_requested.connect(_cancel_pk_waiting)
	_presenter.configure_stage(
		$OfficialBattleCanvas/PetActors/OwnPetAnchor,
		$OfficialBattleCanvas/PetActors/RivalPetAnchor,
		$OfficialBattleCanvas/SkillEffects/OwnEffectAnchor,
		$OfficialBattleCanvas/SkillEffects/RivalEffectAnchor
	)
	var resources := _presenter.get_node("Resources") as RocoEdgeCombatGafResources
	resources.texture_upload_settled.connect(texture_upload_finished.emit.unbind(1))
	_presenter.preload_started.connect(_on_preload_started)
	_presenter.preload_progress.connect(_on_preload_progress)
	_presenter.preload_finished.connect(_on_preload_finished)
	_presenter.source_contract_progress.connect(_on_source_contract_progress)
	_presenter.actor_withdrawal_started.connect(_on_actor_withdrawal_started)
	_replay_skill_click_timer.timeout.connect(_on_replay_skill_click_timeout)
	for binding: String in CONTROL_BINDINGS.values():
		_control_states[binding] = RocoEdgeCombatControlState.create()
		_control_enabled[binding] = false
	_pet_panel.spirit_selected.connect(_on_spirit_selected)
	_pet_panel.closed.connect(_restore_default_panel)
	_item_panel.item_selected.connect(_on_item_selected)
	_item_panel.capture_rate_display_changed.connect(_on_capture_rate_display_changed)
	_item_panel.closed.connect(_restore_default_panel)
	(_escape_dialog.get_node("SureButton") as BaseButton).pressed.connect(_confirm_escape)
	(_escape_dialog.get_node("CancelButton") as BaseButton).pressed.connect(_cancel_escape)
	_action_error_dialog.confirmed.connect(_close_action_error)
	_action_error_dialog.cancelled.connect(_close_action_error)
	_result_panel.dismissed.connect(_on_result_dismissed)
	_result_panel.user_prompt_requested.connect(_results.request_user)
	_result_panel.skill_choice_requested.connect(_results.request_skill)
	resized.connect(_fit_canvas)
	visibility_changed.connect(_on_combat_music_visibility_changed)
	visibility_changed.connect(_sync_capture_rate_preview_ownership)
	# The persistent workspace owns its inspector's geometry and fits us after
	# moving the content region. Only a standalone stage observes it directly;
	# `_mount_presentation_inspector` owns the connection so a late presentation
	# switch can mount its overlay with the same wiring.
	_inspector_mode = _default_inspector_mode()
	visibility_changed.connect(_sync_inspector_overlay)
	visibility_changed.connect(_announce_battle_view_painted)
	_fit_canvas()
	_sync_inspector_overlay()
	for modal: Control in [_loading, _escape_dialog, _result_panel, _action_error_dialog]:
		modal.visibility_changed.connect(_sync_inspector_input_ownership)
		modal.visibility_changed.connect(_sync_capture_rate_preview_ownership)
	_countdown_refresh.timeout.connect(_update_countdown)
	_countdown_refresh.stop()


func bind(runtime_host: Variant, combat_client: RocoEdgeCombatClient, catalog: RocoEdgeOfficialCatalog = null) -> void:
	unbind(_replay_client != null)
	_client = combat_client
	_runtime_host = runtime_host
	_music.bind(runtime_host)
	_official_catalog = catalog
	_diagnostics.bind(runtime_host, "stage")
	_diagnostics.write(RocoEdgeRuntimeLogLevel.INFO, "view_bound", "replay=false desktop=%s" % _uses_desktop_inspector())
	_custom_background.bind(runtime_host)
	if _desktop_inspector != null and desktop_inspector_path.is_empty(): _desktop_inspector.bind(runtime_host)
	_presenter.bind(runtime_host)
	_pet_panel.bind(runtime_host)
	_item_panel.bind(runtime_host)
	_result_panel.bind(
		runtime_host,
		catalog
	)
	_results.bind(_client, _result_panel)
	_loading.bind_role_previews(runtime_host)
	_apply_battle_hud_preferences()
	for button: RocoEdgeOfficialTextureButton in _buttons.values(): button.show()
	_binding.connect_to(_client, &"changed", _render)
	_binding.connect_to(_client, &"items_received", _on_items_received)
	_binding.connect_to(_client, &"request_failed", _on_request_failed)
	_binding.connect_to(_client, &"action_rejected", _on_action_rejected)
	_binding.connect_to(_client, &"action_submission_failed", _on_action_submission_failed)
	_binding.connect_to(_client, &"result_step_confirmation", _results.apply_confirmation)
	_binding.connect_to(_client, &"result_step_failed", _results.apply_failure)
	_binding.connect_to(_client, &"presentation_requested", _present_live)
	_binding.connect_to(_presenter, &"presentation_finished", _client.finish_presentation)
	_binding.connect_to(_presenter, &"presentation_failed", _on_presentation_failed)
	_binding.connect_to(_presenter, &"presentation_recovered", _on_presentation_recovered)
	_binding.connect_to(_presenter, &"visual_failed", _on_visual_failed)
	_binding.connect_to(_presenter, &"display_state_changed", _on_display_state_changed)
	_binding.connect_to(runtime_host, &"role_preview_ready", _on_role_preview_ready)
	if runtime_host.has_signal("player_rating_ready"):
		_binding.connect_to(runtime_host, &"player_rating_ready", _on_player_rating_ready)
	_binding.connect_to(runtime_host, &"pet_command_failed", _on_role_preview_failed)
	_binding.connect_to(runtime_host, &"combat_music_ready", _music.on_ready)
	_binding.connect_to(runtime_host, &"combat_music_failed", _music.on_failed)
	if runtime_host.has_signal("combat_music_preference_changed"):
		_binding.connect_to(runtime_host, &"combat_music_preference_changed", _music.apply_preference)
	if runtime_host.has_signal("tool_preferences_changed"):
		_binding.connect_to(runtime_host, &"tool_preferences_changed", _on_tool_preferences_changed)
	if runtime_host.has_method("combat_music_preference"):
		_music.apply_preference(runtime_host.combat_music_preference())
	_binding.connect_to(runtime_host, &"free_pvp_command_completed", _on_free_pvp_command_completed)
	_binding.connect_to(runtime_host, &"free_pvp_wait_failed", _on_pk_wait_failed)
	_binding.connect_to(runtime_host, &"free_pvp_wait_overtime", _on_pk_wait_overtime)
	if runtime_host != null and runtime_host.has_signal("request_capacity_available"):
		# Deferred so a capacity release noticed at the end of the host's frame
		# drain cannot re-enter the presentation rebuild inside that same drain.
		_binding.connect_to(runtime_host, &"request_capacity_available", _on_ready_capacity_available, CONNECT_DEFERRED)
	_render()

func _cancel_pk_waiting() -> void:
	if _runtime_host == null or _client == null or _client.phase() != RocoEdgeCombatPhase.WAITING_START_REPLY:
		return
	if not _runtime_host.free_pvp_cancel_waiting():
		_show_pk_wait_failure("取消等待请求未能提交，请稍后重试。")

func _on_free_pvp_command_completed(operation: int) -> void:
	if operation != RocoEdgeFreePvpOperation.CANCEL_WAITING:
		return
	_loading.pk_cancel_completed()
	if _client != null and _client.phase() == RocoEdgeCombatPhase.WAITING_START_REPLY:
		_client.refresh()

func _on_pk_wait_failed(error: RocoEdgeRuntimeError) -> void:
	_show_pk_wait_failure(error.message())

func _show_pk_wait_failure(message: String) -> void:
	_loading_error_message = message
	_loading.pk_cancel_failed(message)

func _on_pk_wait_overtime(_value: int) -> void:
	# `free_pvp_wait_overtime` is the server closing the wait, not a cancel request.
	# The shared session runtime already releases its wait phase and publishes the
	# resulting combat state; the stage must not issue a second terminal command,
	# because that abort would also terminate a real battle that has already started.
	var message := "匹配超时"
	_pk_wait_overtimed = true
	_loading_error_message = message
	_error_status = message
	_set_status(message)
	_loading.show_status_message(message)
	_loading.hide()
	pk_wait_overtimed.emit(message)
	_render()

func _present_live(presentation: RocoEdgeCombatPresentation) -> void:
	if presentation == null or _client == null: return
	var serial := presentation.serial()
	if _live_admitting_serial == serial: return
	_live_admitting_serial = serial
	var generation := _ready_generation
	replay_handoff_progress.emit()
	var trigger := presentation.trigger().round_resolution_payload()
	if trigger != null and _hud.visible:
		_presenter.forecast_resources(presentation)
		var round_number := maxi(1, trigger.round())
		if round_number < 1000:
			# Official showRound starts an independent UI tween. Its authored
			# 1.6-second lifetime must not gate pet/effect playback admission.
			_flash_round = round_number
			if _flash_style:
				if _flash_ui != null:
					_flash_ui.show_round(round_number)
			elif _original_hud != null:
				_original_hud.show_round(round_number, serial)
	if not _live_admission_current(serial, generation):
		_retire_live_admission(serial)
		return
	_live_admitting_serial = -1
	var read := _client.snapshot() if _client != null else null
	var directive := read.music_directive() if read != null else null
	var owner := directive.owner().battle_owner() if directive != null else null
	_presenter.present(presentation, owner)
	if read != null and presentation.trigger().kind() == RocoEdgeCombatPresentationTrigger.BATTLE_OPENING:
		# Warm roster sources AFTER `present()`: if `prepare_opening()` was
		# bypassed by the Rust frontend-ready fallback, `present()` resets and
		# reopens the battle lease first so warming is not immediately cancelled.
		_presenter.warm_roster_sources(RocoEdgeCombatRosterSources.for_read(read))


func _live_admission_current(serial: int, generation: int) -> bool:
	if generation != _ready_generation or _client == null or _replay_client != null or _live_admitting_serial != serial: return false
	var current := _client.active_presentation()
	return current != null and current.serial() == serial


func _retire_live_admission(serial: int) -> void:
	if _live_admitting_serial != serial: return
	_live_admitting_serial = -1
	# An early protocol release may have opened the next decision while this
	# banner was running. Reconcile only after its full transition has retired.
	if _client != null and _replay_client == null and is_inside_tree():
		call_deferred("_render")

func bind_replay(runtime_host: Variant, replay_client: RocoEdgeReplayClient, catalog: RocoEdgeOfficialCatalog = null) -> void:
	unbind(true)
	_runtime_host = runtime_host
	_music.bind(runtime_host)
	_official_catalog = catalog
	_diagnostics.bind(runtime_host, "stage")
	_diagnostics.write(RocoEdgeRuntimeLogLevel.INFO, "view_bound", "replay=true desktop=%s" % _uses_desktop_inspector())
	_replay_client = replay_client
	_replay_skill_clicks = _read_replay_skill_clicks()
	_apply_battle_hud_preferences()
	if runtime_host != null and runtime_host.has_signal("tool_preferences_changed"):
		_binding.connect_to(runtime_host, &"tool_preferences_changed", _on_tool_preferences_changed)
	if _desktop_inspector != null:
		_binding.connect_to(_desktop_inspector, &"replay_seek_requested", replay_seek_requested.emit)
	_custom_background.bind(runtime_host)
	if _desktop_inspector != null and desktop_inspector_path.is_empty(): _desktop_inspector.bind(runtime_host)
	_presenter.bind(runtime_host)
	_pet_panel.bind(runtime_host)
	_loading.bind_role_previews(runtime_host)
	_result_panel.bind_role_previews(runtime_host)
	_loading.clear_role_previews()
	if _original_hud != null:
		_original_hud.clear_role_previews()
		_original_hud.show_countdown(null)
	elif _flash_ui != null:
		_flash_ui.show_countdown(0)
	_result_panel.suspend()
	_countdown_refresh.stop()
	_binding.connect_to(_replay_client, &"changed", _render)
	_binding.connect_to(_replay_client, &"presentation_requested", _present_replay)
	_binding.connect_to(_replay_client, &"reset_requested", _reset_replay_media)
	_binding.connect_to(_replay_client, &"pause_changed", _set_replay_paused)
	_binding.connect_to(_presenter, &"presentation_finished", _on_replay_finished)
	_binding.connect_to(_presenter, &"presentation_failed", _on_presentation_failed)
	_binding.connect_to(_presenter, &"presentation_recovered", _on_presentation_recovered)
	_binding.connect_to(_presenter, &"visual_failed", _on_visual_failed)
	_binding.connect_to(_presenter, &"display_state_changed", _on_display_state_changed)
	_binding.connect_to(runtime_host, &"role_preview_ready", _on_role_preview_ready)
	if runtime_host.has_signal("player_rating_ready"):
		_binding.connect_to(runtime_host, &"player_rating_ready", _on_player_rating_ready)
	_binding.connect_to(runtime_host, &"pet_command_failed", _on_role_preview_failed)
	_binding.connect_to(runtime_host, &"combat_music_ready", _music.on_ready)
	_binding.connect_to(runtime_host, &"combat_music_failed", _music.on_failed)
	if runtime_host.has_signal("combat_music_preference_changed"):
		_binding.connect_to(runtime_host, &"combat_music_preference_changed", _music.apply_preference)
	if runtime_host.has_method("combat_music_preference"):
		_music.apply_preference(runtime_host.combat_music_preference())
	_result_panel.clear_replay()
	for node: Node in [_pet_panel, _skill_details, _flash_ui, _skill_tooltip, _control_tooltip, _result_panel]:
		if node != null: node.process_mode = Node.PROCESS_MODE_ALWAYS
	if _desktop_inspector != null and desktop_inspector_path.is_empty():
		_desktop_inspector.process_mode = Node.PROCESS_MODE_ALWAYS
	for button: RocoEdgeOfficialTextureButton in _buttons.values(): button.process_mode = Node.PROCESS_MODE_ALWAYS
	_presenter.get_node("Resources").process_mode = Node.PROCESS_MODE_ALWAYS
	_fit_canvas()
	_set_replay_paused(_replay_client.is_paused())
	_render()
	_replay_client.call_deferred("present_current")

func _reset_replay_media() -> void:
	_ready_generation += 1
	_replay_admitting_serial = -1
	_replay_presented_round = -1
	_replay_skill_pp_serial = -1
	_clear_replay_skill_pp_state()
	_publish_replay_skill_pp()
	_clear_replay_skill_click()
	_clear_replay_pet_click(false)
	replay_handoff_progress.emit()
	_replay_preparing_serial = -1
	_opening_assets_ready_serial = -1
	_display_state = null
	_result_panel.clear_replay()
	if _original_hud != null:
		_original_hud.reset_presentation_motion()
	if _flash_ui != null:
		_flash_ui.reset_presentation_motion()
	# A seek re-presents the same loaded battle: keep its asset lease alive so
	# scrubbing does not release required GAF and revalidate on every position.
	# A cleared replay has no snapshot and ends the lease with the media.
	_presenter.reset(_replay_client != null and _replay_client.snapshot() != null)

func _present_replay(presentation: RocoEdgeCombatPresentation) -> void:
	if presentation == null or _replay_client == null: return
	var serial := presentation.serial()
	if _replay_admitting_serial == serial: return
	_replay_admitting_serial = serial
	var admission_generation := _ready_generation
	# A replaced selection wakes and retires its predecessor's media wait.
	replay_handoff_progress.emit()
	if not _replay_admission_current(serial, admission_generation): return
	# A superseded caption must not leave optional replay warming paused.
	_presenter.set_replay_warm_paused(false)
	var is_opening := presentation.trigger().kind() == RocoEdgeCombatPresentationTrigger.BATTLE_OPENING
	var replay_manifest := _replay_client.resource_manifest()
	if not is_opening:
		# Start optional warming before waiting for the previous authored ROUND
		# transition. This owns no playback lease and is safe to repeat in present().
		_presenter.forecast_resources(presentation)
	if is_opening and _opening_assets_ready_serial != serial:
		if _replay_preparing_serial == serial: return
		_replay_preparing_serial = serial
		var generation := _ready_generation
		var replay_sources: RocoEdgeCombatRosterSources = null
		if replay_manifest != null and not replay_manifest.is_empty():
			replay_sources = RocoEdgeCombatRosterSources.from_replay_manifest(replay_manifest)
		var error := await _presenter.prepare_opening(
			presentation.body().opening_payload().actors(),
			presentation.preloads().shared_resources(),
			null,
			replay_sources
		)
		var current := _current_presentation()
		if not _replay_admission_current(serial, admission_generation) or generation != _ready_generation or current == null or current.serial() != serial: return
		_replay_preparing_serial = -1
		if not error.is_empty():
			if not _presenter.opening_preparation_resolved():
				_replay_admitting_serial = -1
				_loading.show_status_message(error)
				# Release the admission slot before failing: a retry of the same
				# serial must not be silently dropped by the guard above.
				_replay_admitting_serial = -1
				_replay_client.fail_presentation(serial, error)
				return
			_presenter.log_diagnostic("replay_opening_media_skipped", {"message": error}, RocoEdgeRuntimeLogLevel.WARN)
		if replay_manifest != null and not replay_manifest.is_empty():
			_loading.show_status_message("正在准备回放资源…")
			var gate_started := Time.get_ticks_usec()
			var gate_error := ""
			for gate_position: int in range(REPLAY_INITIAL_GATE_POSITION, REPLAY_INITIAL_GATE_END + 1):
				gate_error = await _presenter.prepare_replay_cue(replay_manifest, gate_position)
				if not _replay_admission_current(serial, admission_generation) or generation != _ready_generation: return
				if not gate_error.is_empty(): break
			_presenter.log_diagnostic("replay_media_gate", {"position": REPLAY_INITIAL_GATE_END, "manifestEntries": replay_manifest.uses().size(), "elapsedMs": (Time.get_ticks_usec() - gate_started) / 1000.0}, RocoEdgeRuntimeLogLevel.INFO)
			if not gate_error.is_empty():
				_replay_admitting_serial = -1
				_loading.show_status_message(gate_error)
				_replay_admitting_serial = -1
				_replay_client.fail_presentation(serial, gate_error)
				return
			_presenter.warm_replay_lookahead(replay_manifest, REPLAY_INITIAL_GATE_END, REPLAY_INITIAL_GATE_END + REPLAY_LOOKAHEAD_POSITIONS)
		_opening_assets_ready_serial = serial
		_render_replay()
	if not _replay_admission_current(serial, admission_generation): return
	var frame := _replay_client.snapshot()
	if frame == null:
		_replay_admitting_serial = -1
		return
	# A paused seek still binds the target frame: pause freezes the timeline and
	# the stage subtree, not the presentation. The authored ROUND banner and
	# simulated clicks are playback-only animations, so a paused frame skips
	# them and waits for playback to resume instead of leaving the reset media
	# blank. The opening is the exception: it is one continuous authored sequence
	# whose hidden actors only become visible on resume, so keep gating its start.
	var replay_paused := _replay_client.is_paused()
	if is_opening and replay_paused:
		while _replay_client.is_paused():
			await replay_handoff_progress
			if not _replay_admission_current(serial, admission_generation): return
	var new_display_round := (
		not replay_paused
		and not is_opening
		and frame.round() > 0
		and frame.round() < 1000
		and frame.round() != _replay_presented_round
	)
	if new_display_round:
		if _hud.visible and not is_opening:
			# Optional future-cue uploads must not compete with the authored
			# ROUND animation; the visible actors still keep their IDLE loops.
			_presenter.set_replay_warm_paused(true)
			_flash_round = frame.round()
			if _flash_style:
				if _flash_ui != null:
					_flash_ui.show_round(frame.round(), serial)
			elif _original_hud != null:
				_original_hud.show_round(frame.round(), serial)
			# Replay has no server/player decision interval. Use the authored
			# ROUND as its pacing interval while existing actors keep idling.
			# This awaits UI completion; it never pauses the stage or players.
			while not _round_transition_finished_for(frame.round(), serial):
				await replay_handoff_progress
				if not _replay_admission_current(serial, admission_generation):
					_presenter.set_replay_warm_paused(false)
					return
			_presenter.set_replay_warm_paused(false)
		_replay_presented_round = frame.round()
	if not _replay_admission_current(serial, admission_generation): return
	if not new_display_round and not is_opening:
		_replay_presented_round = frame.round()
	if not is_opening and replay_manifest != null and not replay_manifest.is_empty():
		var position := int(frame.position())
		var gate_started := Time.get_ticks_usec()
		var gate_error := await _presenter.prepare_replay_cue(replay_manifest, position)
		if not _replay_admission_current(serial, admission_generation): return
		_presenter.log_diagnostic("replay_media_gate", {"position": position, "manifestEntries": replay_manifest.uses().size(), "elapsedMs": (Time.get_ticks_usec() - gate_started) / 1000.0}, RocoEdgeRuntimeLogLevel.INFO)
		if not gate_error.is_empty():
			_replay_admitting_serial = -1
			_replay_client.fail_presentation(serial, gate_error)
			return
		_presenter.warm_replay_lookahead(replay_manifest, position, position + REPLAY_LOOKAHEAD_POSITIONS)
	if not is_opening and not replay_paused:
		if not await _play_replay_skill_clicks(frame, serial, admission_generation): return
		if not await _play_replay_pet_click(frame, serial, admission_generation): return
	_replay_admitting_serial = -1
	if is_opening and replay_manifest == null:
		_presenter.warm_roster_sources(RocoEdgeCombatRosterSources.for_replay(frame))
	_presenter.present(presentation)


static func _pp_override_entries(overrides: Dictionary[int, int]) -> Array[RocoEdgeCombatPpOverride]:
	var entries: Array[RocoEdgeCombatPpOverride] = []
	for slot: int in overrides:
		var entry := RocoEdgeCombatPpOverride.create(slot, overrides[slot])
		if not entry.is_valid():
			push_error(entry.error_message())
			continue
		entries.append(entry)
	return entries


func _pp_projection_for_side(
	side: RocoEdgeCombatReadView.ReadSide,
	active: RocoEdgeCombatReadView.ActiveSpirit,
	my_side: bool
) -> RocoEdgeCombatPpProjection:
	if side == null or active == null or active.spirit == null:
		return RocoEdgeCombatPpProjection.empty()
	var overrides: Array[RocoEdgeCombatPpOverride] = []
	if (
		my_side
		and _replay_client != null
		and _replay_skill_pp_owner_position == active.position
		and _replay_skill_pp_owner_spirit_id == active.spirit.spirit_id
	):
		overrides = _pp_override_entries(_replay_skill_pp_overrides)
	return RocoEdgeCombatPpProjection.from_read_spirit(active.spirit.native_spirit, overrides)


func _skill_card_pp_projection(
	view_override: RocoEdgeCombatReadView = null, readonly := false
) -> RocoEdgeCombatPpProjection:
	var current_view := view_override if view_override != null else _view_snapshot()
	var no_side: RocoEdgeCombatReadView.ReadSide = null
	var side := current_view.my_side if current_view != null else no_side
	var active := _active_spirit(side, "my" if readonly else "")
	return _pp_projection_for_side(side, active, true)


func _sync_replay_skill_pp_for_frame(
	frame: RocoEdgeReplayStageView, view: RocoEdgeCombatReadView
) -> void:
	var presentation := _current_presentation()
	var serial := presentation.serial() if presentation != null else -1
	if frame == null or frame.completed() or presentation == null or presentation.trigger().kind() == RocoEdgeCombatPresentationTrigger.BATTLE_OPENING:
		if _replay_skill_pp_serial != -1 or not _replay_skill_pp_committed.is_empty() or _replay_skill_pp_owner_position != 0:
			_replay_skill_pp_serial = -1
			_clear_replay_skill_pp_state()
			_publish_replay_skill_pp()
			_refresh_hud_skill_pp_detail()
		return
	if _replay_skill_pp_serial == serial:
		return
	_replay_skill_pp_serial = serial
	_clear_replay_skill_pp_state()
	var side: RocoEdgeCombatReadView.ReadSide = view.my_side if view != null else null
	var active := _active_spirit(side, "my")
	if active != null and active.spirit != null:
		_replay_skill_pp_owner_position = active.position
		_replay_skill_pp_owner_spirit_id = active.spirit.spirit_id
	for click: RocoEdgeReplaySkillClick in frame.round_skill_clicks():
		var slot := int(click.slot())
		if slot >= 0 and slot < 4 and click.has_pp_before():
			_replay_skill_pp_overrides[slot] = int(click.pp_before())
	_publish_replay_skill_pp()
	_refresh_hud_skill_pp_detail()


func _refresh_skill_slot_pp(
	slot: int, projection: RocoEdgeCombatPpProjection = null
) -> void:
	var skill := _skill_slot(slot)
	var resolved := projection if projection != null else _skill_card_pp_projection(null, _replay_client != null)
	var entry := resolved.slot(slot)
	var pp_text := entry.pp_pair() if entry != null and entry.present() else ""
	var depleted := skill != null and entry != null and entry.depleted()
	var simulating_click := _skill_simulating_click(slot)
	if _flash_style:
		if _flash_ui != null:
			var flash_pp_ratio := entry.ratio() if entry != null else 0.0
			_flash_ui.update_skill_pp(slot, pp_text, depleted, simulating_click, flash_pp_ratio)
		return
	var pp_label := _skill_label(slot, "Pp")
	if pp_label != null:
		pp_label.text = pp_text
	var cell := _skill_details.get_node_or_null("SkillCell%d/ButtonContent" % slot) as Control if _skill_details != null else null
	if cell != null:
		var pp_ratio := entry.ratio() if entry != null else 0.0
		var pp_fill := cell.get_node("Source14/FillClip") as Control
		pp_fill.size = Vector2(115.6 * pp_ratio, pp_fill.size.y)
	if _skill_cards.has(slot):
		var card := _skill_cards[slot] as RocoEdgeCombatSkillCard
		if card != null:
			card.show_pp_state(depleted and not simulating_click)


func _skill_simulating_click(slot: int) -> bool:
	return (
		_replay_client != null
		and _replay_skill_click_slot == slot
		and _replay_skill_click_phase != ReplaySkillClickPhase.IDLE
		and _skill_slot(slot) != null
	)


func _refresh_all_replay_skill_pp() -> void:
	var projection := _skill_card_pp_projection(null, _replay_client != null)
	for slot in range(4):
		_refresh_skill_slot_pp(slot, projection)
	_publish_replay_skill_pp()
	_refresh_hud_skill_pp_detail()


func _refresh_hud_skill_pp_detail() -> void:
	if _original_hud == null:
		return
	var view := _view_snapshot()
	if view == null or view.my_side == null:
		return
	var active := _active_spirit(view.my_side, "my")
	if active == null:
		return
	var source := _original_hud.source_node(68) as Control
	if source != null:
		source.tooltip_text = _spirit_detail(active, view.my_side, true)


func _commit_replay_skill_click_pp(click: RocoEdgeReplaySkillClick) -> void:
	var slot := int(click.slot())
	if slot < 0 or slot >= 4:
		return
	if click.has_pp_after_click():
		_replay_skill_pp_overrides[slot] = int(click.pp_after_click())
		_replay_skill_pp_committed[slot] = int(click.pp_after_click())
	else:
		_replay_skill_pp_overrides.erase(slot)
		_replay_skill_pp_committed.erase(slot)
	# The battle skill card follows its own click release; the inspector adopts
	# these committed values only after the whole click sequence ends.
	_refresh_skill_slot_pp(slot)
	_refresh_hud_skill_pp_detail()


## Discard both the card's round-start values and the inspector's committed
## display state; they belong to one presentation serial.
func _clear_replay_skill_pp_state() -> void:
	_replay_skill_pp_overrides.clear()
	_replay_skill_pp_committed.clear()
	_replay_skill_pp_owner_position = 0
	_replay_skill_pp_owner_spirit_id = 0


## The inspector paints the PP each simulated click already committed. It is a
## display projection only; the typed replay snapshot stays authoritative.
func _publish_replay_skill_pp() -> void:
	if _desktop_inspector == null:
		return
	_desktop_inspector.set_replay_skill_pp(
		_replay_skill_pp_committed,
		_replay_skill_pp_owner_position,
		_replay_skill_pp_owner_spirit_id
	)


## The replay click option is device-local. A host without the typed preference
## seam keeps the authored behavior; an unreadable document is not a refusal.
func _read_replay_skill_clicks() -> bool:
	if _runtime_host == null or not _runtime_host.has_method("tool_preferences"):
		return true
	var preferences: RocoEdgeToolPreferences = _runtime_host.tool_preferences()
	if preferences == null:
		return true
	var choices: RocoEdgeToolChoices = preferences.choices()
	return choices == null or choices.replay_skill_click()


func _read_battle_hud_preferences() -> RocoEdgeBattleHudPreferences:
	if _runtime_host == null or not _runtime_host.has_method("tool_preferences"):
		return null
	var preferences: RocoEdgeToolPreferences = _runtime_host.tool_preferences()
	if preferences == null:
		return null
	var choices: RocoEdgeToolChoices = preferences.choices()
	return choices.battle_hud() if choices != null else null


func _read_flash_battle_style() -> bool:
	if _runtime_host == null or not _runtime_host.has_method("tool_preferences"):
		return false
	var preferences: RocoEdgeToolPreferences = _runtime_host.tool_preferences()
	if preferences == null:
		return false
	var choices: RocoEdgeToolChoices = preferences.choices()
	return choices != null and choices.flash_battle_style()


func _read_replay_timing_preferences() -> RocoEdgeReplayTimingPreferences:
	if _replay_timing_override != null:
		return _replay_timing_override
	if _runtime_host != null and _runtime_host.has_method("tool_preferences"):
		var preferences: RocoEdgeToolPreferences = _runtime_host.tool_preferences()
		if preferences != null:
			var choices: RocoEdgeToolChoices = preferences.choices()
			if choices != null:
				return choices.replay_timing()
	return RocoEdgeReplayTimingPreferences.defaults()


func set_replay_timing_override(timing: RocoEdgeReplayTimingPreferences) -> void:
	_replay_timing_override = timing


func set_video_export_fullscreen_stage(enabled: bool) -> void:
	_video_export_fullscreen_stage = enabled
	_fit_canvas()


func battle_canvas_screen_rect() -> Rect2i:
	if _canvas == null:
		return Rect2i()
	var rect := _canvas.get_global_rect()
	return Rect2i(
		Vector2i(int(roundf(rect.position.x)), int(roundf(rect.position.y))),
		Vector2i(maxi(2, int(roundf(rect.size.x))), maxi(2, int(roundf(rect.size.y))))
	)


func apply_video_export_overrides(
	include_inspector: bool,
	show_battle_marks: bool,
	show_inspector_marks: bool,
	replay_skill_click: bool,
	timing: RocoEdgeReplayTimingPreferences
) -> void:
	_replay_skill_clicks = replay_skill_click
	_replay_timing_override = timing
	var base_hud := _read_battle_hud_preferences()
	if base_hud == null:
		base_hud = RocoEdgeBattleHudPreferences.defaults()
	var export_hud := base_hud.with_marks(show_battle_marks, show_inspector_marks)
	if _original_hud != null:
		_original_hud.apply_hud_preferences(export_hud)
	if _desktop_inspector != null:
		if _video_export_saved_scope < 0:
			_video_export_saved_scope = int(_desktop_inspector.scope())
		if not include_inspector:
			_desktop_inspector.set_scope(RocoEdgeDesktopCombatInspector.Scope.OFF)
		elif _video_export_saved_scope == int(RocoEdgeDesktopCombatInspector.Scope.OFF):
			_desktop_inspector.set_scope(RocoEdgeDesktopCombatInspector.Scope.BOTH)
		_desktop_inspector.set_inspector_marks_visible(show_inspector_marks)
	if _replay_client != null:
		_render_replay()


func clear_video_export_overrides() -> void:
	_replay_timing_override = null
	if _desktop_inspector != null:
		if _video_export_saved_scope >= 0:
			_desktop_inspector.set_scope(_video_export_saved_scope)
			_video_export_saved_scope = -1
		var base_hud := _read_battle_hud_preferences()
		_desktop_inspector.set_inspector_marks_visible(base_hud.show_inspector_marks() if base_hud != null else true)
	_on_tool_preferences_changed()


func _round_transition_finished_for(round_number: int, presentation_serial: int) -> bool:
	if _flash_style:
		return _flash_ui == null or _flash_ui.round_transition_finished_for(round_number, presentation_serial)
	return _original_hud == null or _original_hud.round_transition_finished_for(round_number, presentation_serial)


func _apply_battle_hud_preferences() -> void:
	_skill_render_key = ""
	_apply_flash_battle_style(_read_flash_battle_style())
	if not _flash_style and _original_hud != null:
		_original_hud.apply_hud_preferences(_read_battle_hud_preferences())


func _prepare_h5_hud(node: Node) -> void:
	var h5 := node as Control
	if h5 == null:
		return
	var details := h5.get_node_or_null("OriginalHudDetails") as RocoEdgeCombatHudDetails
	if details != null:
		details.input_owner_path = NodePath("../../../../..")


func _ensure_h5_hud() -> bool:
	if _h5_hud != null and is_instance_valid(_h5_hud):
		return true
	if _h5_slot == null:
		return false
	var mounted := _h5_slot.ensure_mounted(_prepare_h5_hud) as Control
	if mounted == null:
		return false
	_h5_hud = mounted
	_original_hud = _h5_hud.get_node("OriginalHudDetails") as RocoEdgeCombatHudDetails
	_skill_details = _h5_hud.get_node("SkillDetails") as Control
	_bind_hud_controls()
	if _deferred_ui_owner != null:
		_deferred_ui_owner.attach_subtree(_h5_hud)
	if _original_hud != null:
		if not _original_hud.round_progress.is_connected(_on_replay_round_progress):
			_original_hud.round_progress.connect(_on_replay_round_progress)
		if _runtime_host != null:
			_original_hud.bind(_runtime_host)
		_original_hud.apply_hud_preferences(_read_battle_hud_preferences())
	if _skill_details != null and _runtime_host != null and _runtime_host.has_signal("asset_cached"):
		for slot in range(4):
			var property_icon := _skill_details.get_node("SkillCell%d/ButtonContent/PropertyIcon" % slot) as RocoEdgeOfficialRemoteImage
			property_icon.bind(_runtime_host)
	if _runtime_host != null:
		_role_previews.bind(_runtime_host, _client, _replay_client, _loading, _result_panel, _original_hud)
	if _replay_client != null:
		if _original_hud != null and not _original_hud._log_view.replay_seek_requested.is_connected(replay_seek_requested.emit):
			_original_hud._log_view.replay_seek_requested.connect(replay_seek_requested.emit)
		if _skill_details != null:
			_skill_details.process_mode = Node.PROCESS_MODE_ALWAYS
		for button: RocoEdgeOfficialTextureButton in _buttons.values():
			button.process_mode = Node.PROCESS_MODE_ALWAYS
	return true


func _unmount_h5_hud() -> void:
	if _h5_hud == null:
		return
	var departing := _h5_hud
	var departing_hud := _original_hud
	var departing_skills := _skill_details
	if is_instance_valid(departing_hud):
		if departing_hud.round_progress.is_connected(_on_replay_round_progress):
			departing_hud.round_progress.disconnect(_on_replay_round_progress)
		if departing_hud._log_view != null and departing_hud._log_view.replay_seek_requested.is_connected(replay_seek_requested.emit):
			departing_hud._log_view.replay_seek_requested.disconnect(replay_seek_requested.emit)
		departing_hud.bind(null)
	_h5_hud = null
	_original_hud = null
	_skill_details = null
	for button: RocoEdgeOfficialTextureButton in _buttons.values():
		if is_instance_valid(button):
			_control_tooltip.set_item(button, "", "")
	_buttons.clear()
	_skill_cards.clear()
	_labels.clear()
	_rival_labels.clear()
	_demo_icon = null
	_status = null
	if is_instance_valid(departing_skills):
		for slot in range(4):
			var icon := departing_skills.get_node_or_null("SkillCell%d/ButtonContent/PropertyIcon" % slot) as RocoEdgeOfficialRemoteImage
			if icon != null:
				icon.bind(null)
	if is_instance_valid(departing) and _deferred_ui_owner != null:
		_deferred_ui_owner.detach_subtree(departing)
	if _h5_slot != null:
		_h5_slot.unmount()
		_h5_slot.discard_prepared_scene()
	if _runtime_host != null:
		_role_previews.bind(_runtime_host, _client, _replay_client, _loading, _result_panel, null)


func _prepare_flash_ui(node: Node) -> void:
	var flash := node as RocoEdgeFlashBattleUi
	if flash == null:
		return
	flash.visible = false
	flash.input_owner_path = NodePath("../../../..")


func _ensure_flash_ui() -> RocoEdgeFlashBattleUi:
	if _flash_ui != null and is_instance_valid(_flash_ui):
		return _flash_ui
	if _flash_slot == null:
		return null
	var mounted := _flash_slot.ensure_mounted(_prepare_flash_ui) as RocoEdgeFlashBattleUi
	if mounted == null:
		return null
	_flash_ui = mounted
	_flash_ui.control_pressed.connect(_on_control)
	_flash_ui.skill_pressed.connect(_on_skill_card)
	_flash_ui.skill_hovered.connect(_skill_extra_hover)
	_flash_ui.skill_scrolled.connect(_scroll_skill_tooltip)
	_flash_ui.skill_pressed_state.connect(_skill_extra_pressed)
	_flash_ui.round_progress.connect(_on_replay_round_progress)
	if _deferred_ui_owner != null:
		_deferred_ui_owner.attach_subtree(_flash_ui)
		_flash_ui.set_deferred_images(_deferred_ui_owner)
	if _runtime_host != null:
		_flash_ui.bind(_runtime_host)
	if _replay_client != null:
		_flash_ui.log_seek_requested.connect(replay_seek_requested.emit)
		_flash_ui.process_mode = Node.PROCESS_MODE_ALWAYS
	return _flash_ui


func _unmount_flash_ui() -> void:
	if _flash_ui == null:
		return
	var departing := _flash_ui
	_flash_ui = null
	if is_instance_valid(departing):
		for binding: String in CONTROL_BINDINGS.values():
			_control_tooltip.set_item(departing.control_button(binding), "", "")
		if departing.round_progress.is_connected(_on_replay_round_progress):
			departing.round_progress.disconnect(_on_replay_round_progress)
		if departing.log_seek_requested.is_connected(replay_seek_requested.emit):
			departing.log_seek_requested.disconnect(replay_seek_requested.emit)
		if _deferred_ui_owner != null:
			_deferred_ui_owner.detach_subtree(departing)
		departing.set_deferred_images(null)
		departing.bind(null)
		departing.visible = false
	if _flash_slot != null:
		_flash_slot.unmount()
		_flash_slot.discard_prepared_scene()


## Atomic exclusive HUD replacement: mount the target HUD slot first, verify it
## succeeded, and only then unmount the outgoing HUD slot and commit the style.
## Only one HUD scene exists in memory and in the scene tree at any time.
func _apply_flash_battle_style(enabled: bool) -> void:
	if _flash_style_applied and _flash_style == enabled:
		if enabled and _flash_ui != null and is_instance_valid(_flash_ui):
			return
		if not enabled and _h5_hud != null and is_instance_valid(_h5_hud):
			return
	if enabled:
		if _ensure_flash_ui() == null:
			return
	else:
		if not _ensure_h5_hud():
			return
	if _skill_tooltip != null: _skill_tooltip.close()
	if _control_tooltip != null: _control_tooltip.hide_tip()
	_hovered_skill_slot = -1
	if enabled:
		_unmount_h5_hud()
		_role_previews.clear()
	else:
		_unmount_flash_ui()
	_flash_style = enabled
	_flash_style_applied = true
	_selected_control_panel = ControlPanel.NONE
	_control_visual_key = ""
	_skill_render_key = ""
	if enabled:
		_flash_ui.clear()
		_flash_ui.show_round(_flash_round)
		_flash_ui.visible = true
		for binding: String in CONTROL_BINDINGS.values():
			_control_tooltip.set_item(_flash_ui.control_button(binding), "", "")
	else:
		for binding: String in CONTROL_BINDINGS.values():
			var state := _control_states.get(binding) as RocoEdgeCombatControlState
			var button := _buttons.get(binding) as RocoEdgeCombatControlButton
			if state != null and button != null:
				button.apply_permission(state.enabled())
		_sync_h5_selection(true)


func open_hud_layout_editor() -> void:
	if _hud_layout_editor == null or _original_hud == null: return
	if not is_visible_in_tree() or _flash_style:
		if _desktop_inspector != null:
			_desktop_inspector._inline_feedback("当前为经典 Flash 战斗界面，HUD 拖拽仅适用于默认 H5 界面" if _flash_style and is_visible_in_tree() else "请先进入战斗或回放，再在画面中拖拽调整 HUD")
		return
	if not _hud_layout_editor.saved.is_connected(_on_hud_layout_editor_saved): _hud_layout_editor.saved.connect(_on_hud_layout_editor_saved)
	if not _hud_layout_editor.cancelled.is_connected(_on_hud_layout_editor_cancelled): _hud_layout_editor.cancelled.connect(_on_hud_layout_editor_cancelled)
	_hud_layout_editor.open(_original_hud, _read_battle_hud_preferences())


func _on_hud_layout_editor_saved(prefs: RocoEdgeBattleHudPreferences) -> void:
	if _runtime_host != null and _runtime_host.has_method("remember_tool_battle_hud"):
		_runtime_host.remember_tool_battle_hud(prefs)
	_apply_battle_hud_preferences()
	if _replay_client != null:
		_render_replay()
	elif _bound_read != null:
		_render()


func _on_hud_layout_editor_cancelled(_initial_prefs: RocoEdgeBattleHudPreferences) -> void:
	_apply_battle_hud_preferences()
	if _replay_client != null:
		_render_replay()
	elif _bound_read != null:
		_render()


func _on_tool_preferences_changed() -> void:
	_replay_skill_clicks = _read_replay_skill_clicks()
	_apply_battle_hud_preferences()
	if _replay_client != null:
		_render_replay()
	elif _bound_read != null:
		_render()
	if _replay_client == null:
		return
	if not _replay_skill_clicks:
		# Disabling the option must retire the skill click that may currently be
		# waiting between phases, not only the pet-switch sequence. Both share
		# the replay wait timer, so clearing one has to wake the pending step.
		_clear_replay_skill_click()
		_clear_replay_pet_click()
	if _replay_skill_clicks or _replay_skill_pp_overrides.is_empty():
		return
	_clear_replay_skill_pp_state()
	_refresh_all_replay_skill_pp()


## Disabling the option mid-round retires the visible simulated click instead of
## finishing its deduction after the user turned it off.
func _replay_skill_click_stopped() -> bool:
	if _replay_skill_clicks:
		return false
	_clear_replay_skill_click()
	_clear_replay_skill_pp_state()
	_refresh_all_replay_skill_pp()
	return true


func _clear_replay_skill_click() -> void:
	var timer_was_running := is_instance_valid(_replay_skill_click_timer) and not _replay_skill_click_timer.is_stopped()
	_replay_skill_click_token += 1
	if is_instance_valid(_replay_skill_click_timer):
		_replay_skill_click_timer.stop()
	var previous_slot := _replay_skill_click_slot
	var previous_phase := _replay_skill_click_phase
	_replay_skill_click_slot = -1
	_replay_skill_click_phase = ReplaySkillClickPhase.IDLE
	if previous_slot != -1 and _skill_cards.has(previous_slot):
		var card := _skill_cards[previous_slot] as RocoEdgeCombatSkillCard
		if card != null:
			card.reset_simulated_scale()
		_refresh_skill_slot_pp(previous_slot)
		_apply_skill_cell_visual(previous_slot)
	if previous_slot != -1 or previous_phase != ReplaySkillClickPhase.IDLE:
		replay_skill_click_changed.emit(-1, ReplaySkillClickPhase.IDLE)
	# A wait between phases (the multi-click GAP) has already reset the slot and
	# phase to idle while the timer still owns the handoff. Stopping that timer
	# without waking `replay_handoff_progress` strands the round's coroutine.
	if previous_slot != -1 or previous_phase != ReplaySkillClickPhase.IDLE or timer_was_running:
		replay_handoff_progress.emit()


func _set_replay_skill_click(slot: int, phase: int) -> void:
	var previous_slot := _replay_skill_click_slot
	_replay_skill_click_slot = slot
	_replay_skill_click_phase = phase
	if previous_slot != -1 and previous_slot != slot and _skill_cards.has(previous_slot):
		var previous_card := _skill_cards[previous_slot] as RocoEdgeCombatSkillCard
		if previous_card != null:
			previous_card.animate_simulated_scale(1.0, 0.06)
		_refresh_skill_slot_pp(previous_slot)
		_apply_skill_cell_visual(previous_slot)
	if slot != -1 and _skill_cards.has(slot):
		var card := _skill_cards[slot] as RocoEdgeCombatSkillCard
		if card != null:
			if phase == ReplaySkillClickPhase.PRESSED:
				card.show_pp_state(false)
				card.animate_simulated_scale(REPLAY_SKILL_CLICK_PRESS_SCALE, 0.06)
			elif phase == ReplaySkillClickPhase.HIGHLIGHT:
				card.show_pp_state(false)
				card.animate_simulated_scale(1.0, 0.06)
			else:
				card.animate_simulated_scale(1.0, 0.06)
				_refresh_skill_slot_pp(slot)
		_apply_skill_cell_visual(slot)
	replay_skill_click_changed.emit(slot, phase)


func _on_replay_skill_click_timeout() -> void:
	_replay_skill_click_done_token = _replay_skill_click_token
	replay_handoff_progress.emit()


func _wait_replay_skill_click_step(seconds: float, serial: int, admission_generation: int) -> bool:
	if seconds <= 0.0:
		return _replay_admission_current(serial, admission_generation)
	_replay_skill_click_token += 1
	var token := _replay_skill_click_token
	_replay_skill_click_timer.start(seconds)
	while _replay_skill_click_done_token != token:
		await replay_handoff_progress
		if not _replay_admission_current(serial, admission_generation) or _replay_skill_click_token != token:
			_replay_skill_click_timer.stop()
			return false
	return true


func _play_replay_skill_clicks(frame: RocoEdgeReplayStageView, serial: int, admission_generation: int) -> bool:
	var clicks := frame.round_skill_clicks()
	if clicks.is_empty():
		return true
	if _replay_skill_click_stopped():
		return true
	if not _hud.visible or _panel != CombatPanel.SKILLS or _result_panel.visible:
		_clear_replay_skill_pp_state()
		_refresh_all_replay_skill_pp()
		return true
	var playable: Array[RocoEdgeReplaySkillClick] = []
	for click: RocoEdgeReplaySkillClick in clicks:
		var slot_value := int(click.slot())
		if slot_value >= 0 and slot_value < 4 and _skill_slot(slot_value) != null:
			playable.append(click)
	if playable.is_empty():
		_clear_replay_skill_pp_state()
		_refresh_all_replay_skill_pp()
		return true
	for index in range(playable.size()):
		if _replay_skill_click_stopped():
			return true
		var click := playable[index]
		var slot_value := int(click.slot())
		while _replay_client != null and _replay_client.is_paused():
			await replay_handoff_progress
			if not _replay_admission_current(serial, admission_generation):
				_clear_replay_skill_click()
				return false
		if not _hud.visible or _panel != CombatPanel.SKILLS or _result_panel.visible:
			_clear_replay_skill_click()
			_clear_replay_skill_pp_state()
			_refresh_all_replay_skill_pp()
			return true
		_set_replay_skill_click(slot_value, ReplaySkillClickPhase.HIGHLIGHT)
		if not await _wait_replay_skill_click_step(REPLAY_SKILL_CLICK_HIGHLIGHT_SEC, serial, admission_generation):
			_clear_replay_skill_click()
			if _replay_admission_current(serial, admission_generation):
				_clear_replay_skill_pp_state()
				_refresh_all_replay_skill_pp()
				return true
			return false
		if not _hud.visible or _panel != CombatPanel.SKILLS or _result_panel.visible:
			_clear_replay_skill_click()
			_clear_replay_skill_pp_state()
			_refresh_all_replay_skill_pp()
			return true
		_set_replay_skill_click(slot_value, ReplaySkillClickPhase.PRESSED)
		if not await _wait_replay_skill_click_step(REPLAY_SKILL_CLICK_PRESS_SEC, serial, admission_generation):
			_clear_replay_skill_click()
			if _replay_admission_current(serial, admission_generation):
				_clear_replay_skill_pp_state()
				_refresh_all_replay_skill_pp()
				return true
			return false
		# Deduct PP on the exact frame the simulated click commits/releases,
		# and start the round immediately with zero post-release dead wait.
		if _replay_skill_click_stopped():
			return true
		_commit_replay_skill_click_pp(click)
		_set_replay_skill_click(-1, ReplaySkillClickPhase.IDLE)
		if index + 1 < playable.size():
			if not await _wait_replay_skill_click_step(REPLAY_SKILL_CLICK_GAP_SEC, serial, admission_generation):
				_clear_replay_skill_click()
				if _replay_admission_current(serial, admission_generation):
					_clear_replay_skill_pp_state()
					_refresh_all_replay_skill_pp()
					return true
				return false
	# The inspector adopts the committed values only after every simulated click
	# in this round has finished, so its info never changes mid-click.
	_publish_replay_skill_pp()
	var post_delay_sec := float(_read_replay_timing_preferences().sample_post_skill_ms()) / 1000.0
	if post_delay_sec > 0.0:
		if not await _wait_replay_skill_click_step(post_delay_sec, serial, admission_generation):
			return _replay_admission_current(serial, admission_generation)
	return true


func _replay_pet_click_stopped() -> bool:
	if _replay_skill_clicks:
		return false
	_clear_replay_pet_click()
	return true


func _set_replay_pet_click_phase(phase: int) -> void:
	_replay_pet_click_phase = phase
	replay_pet_click_changed.emit(_replay_pet_click_slot, phase)


func _end_replay_pet_click_phase() -> void:
	_replay_pet_click_slot = -1
	_replay_pet_click_phase = ReplayPetClickPhase.IDLE
	replay_pet_click_changed.emit(-1, ReplayPetClickPhase.IDLE)


func _replay_pet_wheel() -> RocoEdgeCombatControlButton:
	return _buttons.get("Pets") as RocoEdgeCombatControlButton


func _release_replay_pet_feedback() -> void:
	# Release only art this sequence pressed; a real pointer hover keeps its
	# authored frame.
	if _replay_pet_wheel_pressed:
		var wheel := _replay_pet_wheel()
		if is_instance_valid(wheel):
			wheel.simulate_release()
		_replay_pet_wheel_pressed = false
	if _replay_pet_click_slot > 0:
		_pet_panel.simulate_press(_replay_pet_click_slot - 1, false)


## Retire the simulated switch click. The previously viewed panel is restored
## only while this sequence still owns the pet view; a user or result-screen
## change keeps its own state. Reset passes `false` because its next frame
## repaints the panel owner.
func _clear_replay_pet_click(restore := true) -> void:
	var timer_was_running := is_instance_valid(_replay_skill_click_timer) and not _replay_skill_click_timer.is_stopped()
	_replay_skill_click_token += 1
	if is_instance_valid(_replay_skill_click_timer):
		_replay_skill_click_timer.stop()
	var was_active := _replay_pet_click_phase != ReplayPetClickPhase.IDLE or _replay_pet_click_slot != -1
	_release_replay_pet_feedback()
	var restore_panel := restore and _replay_pet_click_panel_consumed and _replay_pet_click_previous_panel != CombatPanel.NONE and _panel == CombatPanel.PETS
	_replay_pet_click_slot = -1
	_replay_pet_click_phase = ReplayPetClickPhase.IDLE
	_replay_pet_click_panel_consumed = false
	if restore_panel:
		_panel = _replay_pet_click_previous_panel
		if _replay_client != null:
			_render_replay()
	_replay_pet_click_previous_panel = CombatPanel.NONE
	if was_active:
		replay_pet_click_changed.emit(-1, ReplayPetClickPhase.IDLE)
	# The pet sequence shares the replay wait timer with skill clicks. A clear
	# issued while that timer is arming a skill GAP must wake its waiter even
	# when no pet phase is active.
	if was_active or timer_was_running:
		replay_handoff_progress.emit()


func _replay_pet_view_available() -> bool:
	return _replay_client != null and _hud.visible and not _result_panel.visible


func _wait_replay_click_unpaused(serial: int, admission_generation: int) -> bool:
	while _replay_client != null and _replay_client.is_paused():
		await replay_handoff_progress
		if not _replay_admission_current(serial, admission_generation):
			return false
	return _replay_admission_current(serial, admission_generation)


func _replay_pet_click_abort(serial: int, admission_generation: int) -> bool:
	_clear_replay_pet_click()
	return _replay_admission_current(serial, admission_generation)


func _play_replay_pet_wheel(serial: int, admission_generation: int, press_sec: float, gap_sec: float) -> bool:
	var wheel := _replay_pet_wheel()
	if wheel == null or not wheel.visible or wheel.disabled:
		return true
	wheel.simulate_press()
	_replay_pet_wheel_pressed = true
	_set_replay_pet_click_phase(ReplayPetClickPhase.WHEEL_PRESSED)
	if not await _wait_replay_skill_click_step(press_sec, serial, admission_generation):
		return false
	if not _replay_pet_view_available():
		return false
	wheel.simulate_release()
	_replay_pet_wheel_pressed = false
	_set_replay_pet_click_phase(ReplayPetClickPhase.WHEEL_RELEASED)
	return await _wait_replay_skill_click_step(gap_sec, serial, admission_generation)


## Simulate the recorded switch interaction at the configured pace: a voluntary
## switch presses the pet wheel first, then the target slot; a faint
## replacement was opened by the system and clicks only the slot. The pet view
## is shown temporarily and the viewer's previous panel is restored afterwards.
func _play_replay_pet_click(frame: RocoEdgeReplayStageView, serial: int, admission_generation: int) -> bool:
	var click: RocoEdgeReplayPetClick = frame.round_pet_click()
	if click == null:
		return true
	if _replay_pet_click_stopped():
		return true
	if not _replay_pet_view_available():
		return true
	var position := int(click.position())
	if position < 1 or position > 6:
		return true
	var total_sec := maxf(0.1, float(_read_replay_timing_preferences().sample_pet_switch_ms()) / 1000.0)
	var previous_panel := _panel
	var need_wheel := click.wheel_click() and previous_panel != CombatPanel.PETS
	var wheel_press_sec := total_sec * 0.22 if need_wheel else 0.0
	var wheel_gap_sec := total_sec * 0.13 if need_wheel else 0.0
	var panel_open_sec := total_sec * (0.25 if need_wheel else 0.35)
	var slot_press_sec := total_sec * (0.40 if need_wheel else 0.65)
	_replay_pet_click_previous_panel = previous_panel
	_replay_pet_click_slot = position
	_replay_pet_click_panel_consumed = false
	# An already open pet view owns the selected wheel frame, which the original
	# control ignores on press; the switch still clicks the target slot.
	if need_wheel and not await _play_replay_pet_wheel(serial, admission_generation, wheel_press_sec, wheel_gap_sec):
		return _replay_pet_click_abort(serial, admission_generation)
	if not await _wait_replay_click_unpaused(serial, admission_generation):
		return _replay_pet_click_abort(serial, admission_generation)
	if not _replay_pet_view_available():
		return _replay_pet_click_abort(serial, admission_generation)
	_panel = CombatPanel.PETS
	_replay_pet_click_panel_consumed = true
	_render_replay()
	if not _replay_pet_view_available() or _panel != CombatPanel.PETS:
		return _replay_pet_click_abort(serial, admission_generation)
	if not await _wait_replay_skill_click_step(panel_open_sec, serial, admission_generation):
		return _replay_pet_click_abort(serial, admission_generation)
	if not _replay_pet_view_available() or _panel != CombatPanel.PETS:
		return _replay_pet_click_abort(serial, admission_generation)
	_pet_panel.simulate_press(position - 1, true)
	_set_replay_pet_click_phase(ReplayPetClickPhase.PET_PRESSED)
	if not await _wait_replay_skill_click_step(slot_press_sec, serial, admission_generation):
		return _replay_pet_click_abort(serial, admission_generation)
	_release_replay_pet_feedback()
	_end_replay_pet_click_phase()
	_replay_pet_click_panel_consumed = false
	_panel = previous_panel
	_replay_pet_click_previous_panel = CombatPanel.NONE
	_render_replay()
	return true


func _replay_admission_current(serial: int, generation: int) -> bool:
	if generation != _ready_generation or _replay_client == null or _replay_admitting_serial != serial: return false
	var current := _replay_client.active_presentation()
	return current != null and current.serial() == serial


func _set_replay_paused(paused: bool) -> void:
	process_mode = Node.PROCESS_MODE_DISABLED if paused else Node.PROCESS_MODE_INHERIT
	replay_handoff_progress.emit()


func _on_replay_round_progress(_round_number: int, _presentation_serial: int, _phase: int) -> void:
	replay_handoff_progress.emit()


func _on_combat_music_visibility_changed() -> void:
	if is_visible_in_tree():
		_music.sync(_current_combat_music_directive())
	else:
		_music.retire_current()


func _current_combat_music_directive() -> RocoEdgeCombatMusicDirective:
	if _replay_client != null:
		var frame := _replay_client.snapshot()
		return frame.music_directive() if frame != null else null
	if _client != null:
		var read_snapshot := _client.snapshot()
		return read_snapshot.music_directive() if read_snapshot != null and not _client.has_projection_error() else null
	return null

func _on_result_dismissed() -> void:
	if _replay_client != null: _render()
	result_dismissed.emit()


func _on_replay_finished(serial: int) -> void:
	if _replay_client != null:
		if _replay_skill_pp_serial == serial and not _replay_skill_pp_overrides.is_empty():
			_clear_replay_skill_pp_state()
			_refresh_all_replay_skill_pp()
		_replay_client.finish_presentation(serial, _presenter.playback_snapshot())

func _current_presentation() -> RocoEdgeCombatPresentation:
	if _replay_client != null: return _replay_client.active_presentation()
	return _client.active_presentation() if _client != null else null


func attach_deferred_ui(owner: Variant) -> void:
	var next_owner := owner as RocoEdgeDeferredUiImages
	if _h5_hud != null and is_instance_valid(_h5_hud) and _deferred_ui_owner != null and _deferred_ui_owner != next_owner:
		_deferred_ui_owner.detach_subtree(_h5_hud)
	if _flash_ui != null and is_instance_valid(_flash_ui) and _deferred_ui_owner != null and _deferred_ui_owner != next_owner:
		_deferred_ui_owner.detach_subtree(_flash_ui)
	_deferred_ui_owner = next_owner
	_loading.set_deferred_ui(owner)
	if _h5_hud != null and is_instance_valid(_h5_hud) and _deferred_ui_owner != null:
		_deferred_ui_owner.attach_subtree(_h5_hud)
	if _flash_ui != null and is_instance_valid(_flash_ui):
		if _deferred_ui_owner != null:
			_deferred_ui_owner.attach_subtree(_flash_ui)
		_flash_ui.set_deferred_images(_deferred_ui_owner)


func can_warm_during_loading() -> bool:
	return _loading.is_visible_in_tree() and not _presenter.uploading_textures()


func prime_loading_screen() -> void:
	_loading.present_settled_entry()


func unbind(preserve_result := false) -> void:
	_battle_view_painted = false
	_music.retire_current()
	_results.unbind()
	if _client != null and _action_ticket != null:
		_client.clear_action_submission_ticket(_action_ticket)
	process_mode = Node.PROCESS_MODE_INHERIT
	_replay_client = null
	_ready_generation += 1
	_reset_ready_retry()
	_waiting_ready_capacity = false
	_live_admitting_serial = -1
	_replay_admitting_serial = -1
	_replay_presented_round = -1
	_replay_skill_pp_serial = -1
	_clear_replay_skill_pp_state()
	_replay_skill_clicks = true
	_publish_replay_skill_pp()
	_clear_replay_skill_click()
	_clear_replay_pet_click(false)
	replay_handoff_progress.emit()
	_binding.disconnect_all()
	_client = null
	_runtime_host = null
	_music.bind(null)
	_diagnostics.bind(null, "stage")
	if _custom_background != null: _custom_background.bind(null)
	_role_previews.release()
	# A retained perspective survives stage handoffs (including replay -> live)
	# until its new source projects different facts or the session ends.
	if _desktop_inspector != null:
		if _retain_perspective:
			_desktop_inspector.clear_interaction()
		else:
			_desktop_inspector.clear()
		_desktop_inspector.set_roster_details_enabled(true)
	if _loading != null: _loading.bind_role_previews(null)
	if _desktop_inspector != null and desktop_inspector_path.is_empty():
		_desktop_inspector.bind(null)
	if _presenter != null:
		_presenter.get_node("Resources").process_mode = Node.PROCESS_MODE_INHERIT
		_presenter.bind(null)
	if _pet_panel != null:
		_pet_panel.bind(null)
	if _item_panel != null:
		_item_panel.bind(null)
	if _result_panel != null:
		_result_panel.bind(null)
	_unmount_flash_ui()
	_unmount_h5_hud()
	_flash_style = false
	_flash_style_applied = false
	_show_skill_cards(false)
	_reset_visual_state(not preserve_result)
	for node: Node in [_pet_panel, _skill_tooltip, _control_tooltip, _result_panel]:
		if node != null: node.process_mode = Node.PROCESS_MODE_INHERIT
	if _desktop_inspector != null and desktop_inspector_path.is_empty():
		_desktop_inspector.process_mode = Node.PROCESS_MODE_INHERIT
	_fit_canvas()


func trim_memory_pressure() -> void:
	if not _flash_style and _flash_ui != null:
		_unmount_flash_ui()
	if _flash_style and _h5_hud != null:
		_unmount_h5_hud()
	if _presenter != null:
		_presenter.trim_memory_pressure()


func suspend() -> void:
	_ready_generation += 1
	_music.retire_current()
	_presenter.reset()
	# A retained replay perspective keeps its last typed snapshot, not a
	# simulated click that belonged to the suspended playback.
	_replay_skill_pp_serial = -1
	_clear_replay_skill_pp_state()
	_publish_replay_skill_pp()
	_clear_replay_skill_click()
	_clear_replay_pet_click(false)
	# A finished battle or an exited replay stays readable so it can be reviewed
	# or screenshotted; leaving an unfinished live view retires its perspective.
	if _desktop_inspector != null:
		if _retain_perspective:
			_desktop_inspector.clear_interaction()
		else:
			_desktop_inspector.clear()
	_item_panel.close()
	_pet_panel.visible = false
	if _original_hud != null:
		_original_hud.reset()
	_reset_visual_state(false)


func _reset_visual_state(clear_result := true) -> void:
	_ready_generation += 1
	_live_admitting_serial = -1
	_replay_admitting_serial = -1
	_replay_presented_round = -1
	replay_handoff_progress.emit()
	_clear_opening_preparation_error()
	_action_error_prompt.close()
	if _action_error_dialog != null: _action_error_dialog.close()
	if _hud_layout_editor != null: _hud_layout_editor.close_without_saving()
	_inspector_mode = _default_inspector_mode()
	_forced_switch_open = false
	_opening_assets_ready_serial = -1
	_playing_opening_wait_serial = -1
	_playing_opening_wait_started_msec = 0
	_loading_error_message = ""
	_pk_wait_overtimed = false
	_error_status = ""
	_projection_error_displayed = false
	_last_phase = -1
	_last_opening_scope_key = ""
	_bound_read = null
	_warmed_submitted_scope = ""
	_bound_view = null
	_bound_replay_frame = null
	_bound_replay_view = null
	_skill_slots.clear()
	_skills_visible = false
	_unavailable_presentation = null
	_display_state = null
	_role_previews.clear()
	_loading.clear_role_previews()
	_result_panel.clear_role_previews()
	_shown_actor_keys.clear()
	if _result_panel != null:
		if clear_result: _result_panel.clear()
		else: _result_panel.suspend()
	_skill_tooltip.visible = false
	_control_tooltip.hide_tip()
	_escape_confirmation.reset()
	_waiting_ready_capacity = false
	_reset_ready_retry()
	if _escape_dialog != null:
		_escape_dialog.visible = false
	_ready_submitted = false
	_frontend_preparation_started = false
	_replay_preparing_serial = -1
	_frontend_resources_ready = false
	_panel = CombatPanel.NONE
	_item_panel.reset_pages()
	_control_visual_key = ""
	_skill_render_key = ""
	_control_plan = null
	_selected_control_panel = ControlPanel.NONE
	_flash_round = 0
	_action_waiting_state.reset()
	_action_ticket = null
	_action_failure_signal_seen = false
	_escape_scope = null
	_escape_read = null
	_escape_scope_captured = false
	for binding: String in _control_states:
		_control_states[binding].reset()
		_control_enabled[binding] = false
	for slot in range(4):
		_skill_slot_ids[slot] = 0
		_skill_slot_disabled[slot] = true
	for button: RocoEdgeOfficialTextureButton in _buttons.values():
		if button is RocoEdgeCombatControlButton: button.reset_visual_state()
		_control_tooltip.set_item(button, "", "")
	_countdown.reset()
	_countdown_refresh.stop()
	if _original_hud != null:
		_original_hud.show_countdown(null)
	if _flash_ui != null:
		_flash_ui.clear()


func _exit_tree() -> void:
	# Retained perspective facts are a reading convenience, not ownership: the
	# final teardown still releases their cells and media bindings.
	_retain_perspective = false
	unbind()


func presenter() -> RocoEdgeCombatGafPresenter:
	return _presenter


func has_pending_result() -> bool:
	return _replay_client == null and _result_panel != null and _result_panel.visible


## Bind the one Rust-owned result prompt to the authored panel. This method does
## not grant authority: every button callback re-reads the live client prompt
## and matches its exact ticket before dispatch.
func present_result_prompt(
	prompt: RocoEdgeCombatResultPrompt,
	mode: RocoEdgeCombatResultPresentation,
	view: RocoEdgeCombatReadView
) -> bool:
	return _results.present(prompt, mode, view)


func clear_live_result_prompt() -> void:
	_results.clear_live()

func replay_result_visible() -> bool:
	return _replay_client != null and _result_panel != null and _result_panel.visible


func sprite_cache_counts() -> Vector2i:
	var atlases := {}
	var frames := {}
	var root_node: Node = _h5_hud if _h5_hud != null else _hud
	for node in root_node.get_children():
		if not node is Control or not node.has_meta("source_index"):
			continue
		var texture: Texture2D
		if node is TextureButton:
			texture = node.texture_normal
		elif node is TextureRect:
			texture = node.texture
		if texture is AtlasTexture:
			var atlas_path: String = texture.atlas.resource_path
			atlases[atlas_path] = true
			frames["%s:%s" % [atlas_path, texture.region]] = true
	return Vector2i(atlases.size(), frames.size())


func bind_mock_assets(runtime_host: Variant) -> void:
	_runtime_host = runtime_host
	_apply_flash_battle_style(_flash_style)
	_diagnostics.bind(runtime_host, "fixture_stage")
	if _desktop_inspector != null and desktop_inspector_path.is_empty(): _desktop_inspector.bind(runtime_host)
	_presenter.bind(runtime_host)
	_pet_panel.bind(runtime_host)
	_item_panel.bind(runtime_host)
	if _original_hud != null:
		_original_hud.bind(runtime_host)
	if _flash_ui != null:
		_flash_ui.bind(runtime_host)
	if _skill_details != null:
		for slot in range(4):
			(_skill_details.get_node("SkillCell%d/ButtonContent/PropertyIcon" % slot) as RocoEdgeOfficialRemoteImage).bind(runtime_host)


func show_mock(
	view: RocoEdgeCombatReadView,
	status: String,
	inspector: RocoEdgeCombatInspectorSnapshot = null,
	log_book: RocoEdgeCombatLogDisplayBook = null,
	capture_probability := false,
	own_inspector: RocoEdgeCombatInspectorSnapshot = null
) -> void:
	_apply_flash_battle_style(_flash_style)
	visible = true
	_loading.visible = false
	_hud.visible = true
	_item_panel.visible = false
	_escape_dialog.visible = false
	if view == null or view.status == null:
		push_error("Combat mock view has no status")
		return
	_show_round(view.status.round + 1)
	var actions := view.actions
	var can_use_skill := actions != null and actions.can_use_skill
	_control_plan = RocoEdgeCombatControlBarPlan.preview(
		can_use_skill,
		actions != null and actions.can_capture,
		actions != null and actions.can_recover,
		actions != null and actions.can_change_spirit,
		actions != null and actions.can_escape
	)
	for update: RocoEdgeCombatControlBarUpdate in _control_plan.updates():
		if update.kind() == RocoEdgeCombatControlBarUpdate.GRAY:
			var payload := update.gray_payload()
			_apply_h5_permission(payload.binding(), not payload.gray())
	_set_button_states(actions)
	if _flash_style and _flash_ui != null:
		_flash_ui.set_roster_details_enabled(true)
	_show_side(view.my_side, true, capture_probability)
	_show_side(view.rival_side, false, capture_probability)
	_show_weather(view.weather)
	var mock_my_active := _active_spirit(view.my_side)
	var mock_rival_active := _active_spirit(view.rival_side)
	var mock_my_display := _display_or_missing(view.my_side)
	var mock_rival_display := _display_or_missing(view.rival_side)
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.show_buffs(mock_my_active, mock_rival_active, mock_my_display, mock_rival_display)
	elif _original_hud != null:
		_original_hud.show_buffs(mock_my_active, mock_rival_active, mock_my_display, mock_rival_display)
	_show_combat_log(log_book)
	_set_status(status)
	if _desktop_inspector != null:
		_desktop_inspector.show_combat_state(own_inspector, inspector, log_book)
	_panel = CombatPanel.SKILLS if can_use_skill else CombatPanel.NONE
	if _panel == CombatPanel.SKILLS:
		_render_skills(view)
	else:
		_show_skill_cards(false)


func present_mock(presentation: RocoEdgeCombatPresentation) -> bool:
	return _presenter.present(presentation)


func show_mock_pet_choices(view: RocoEdgeCombatReadView, forced := false) -> void:
	_panel = CombatPanel.PETS
	_show_skill_cards(false)
	_pet_panel.show_choices(view.my_side, forced, true)


func hide_mock_pet_choices() -> void:
	_pet_panel.visible = false


func show_mock_skill_choices(view: RocoEdgeCombatReadView) -> void:
	_panel = CombatPanel.SKILLS
	_render_skills(view)


func _bind_hud_controls() -> void:
	_buttons.clear()
	_skill_cards.clear()
	_labels.clear()
	_rival_labels.clear()
	_demo_icon = null
	_status = null
	if _h5_hud == null or _skill_details == null:
		return
	for visual in _h5_hud.get_children() + _skill_details.get_children():
		if visual is RocoEdgeOfficialTextureButton and visual.has_meta("battle_control"):
			var button := visual as RocoEdgeOfficialTextureButton
			var binding := str(button.get_meta("battle_control"))
			button.pressed.connect(_on_control.bind(binding))
			_buttons[binding] = button
		elif visual is RocoEdgeOfficialTextureButton and visual.has_meta("battle_skill_slot"):
			var card := visual as RocoEdgeOfficialTextureButton
			var slot := int(card.get_meta("battle_skill_slot"))
			card.pressed.connect(_on_skill_card.bind(slot))
			card.mouse_entered.connect(_skill_extra_hover.bind(slot, true))
			card.mouse_exited.connect(_skill_extra_hover.bind(slot, false))
			card.gui_input.connect(_scroll_skill_tooltip.bind(slot))
			card.button_down.connect(_skill_extra_pressed.bind(slot, true))
			card.button_up.connect(_skill_extra_pressed.bind(slot, false))
			_skill_cards[slot] = card
			for suffix: String in ["Name", "PowerCaption", "Power", "Pp"]:
				var key := "Skill%d%s" % [slot, suffix]
				_labels[key] = card.get_node("ButtonContent/%s" % key) as Label
		elif visual is Label and visual.has_meta("hud_binding"):
			var binding := str(visual.get_meta("hud_binding"))
			_labels[binding] = visual
			if binding in ["DemoName", "DemoHp", "DemoLevel"]:
				_rival_labels[binding] = _h5_hud.get_node_or_null("Rival%s" % binding) as Label
	_demo_icon = _h5_hud.get_node_or_null("DemoPetIcon") as TextureRect
	_status = _h5_hud.get_node_or_null("BattleStatus") as Label
	_show_skill_cards(false)


## Whether the stage already paints its own loading or battle view. The entry
## cover retires on this signal instead of guessing when the stage is ready.
func battle_view_visible() -> bool:
	return is_visible_in_tree() and (_loading.visible or _hud.visible)


func _announce_battle_view_painted() -> void:
	if _battle_view_painted or not battle_view_visible():
		return
	_battle_view_painted = true
	battle_view_painted.emit()


func _sync_inspector_overlay() -> void:
	# Only a standalone embedded inspector lives in this stage's overlay; a
	# persistent workspace mounts its own and the stage hides this layer.
	$InspectorOverlay.visible = is_visible_in_tree() and desktop_inspector_path.is_empty()
	if not is_visible_in_tree():
		_action_error_prompt.close()
		_action_error_dialog.close()
		_clear_inspector_interaction()


func _sync_battle_background_layers(_has_custom: bool, opacity: float, mask_opacity: float) -> void:
	var backdrop := $VersusBackground as Control
	if backdrop != null:
		# Hide the default arena backdrop as soon as a custom preference exists,
		# not only after its texture loads: the bind runs before the deferred
		# owner attaches, so a configured custom surface never uploads or paints
		# the default versus snapshot first. A failed load clears the preference
		# and brings the default back.
		backdrop.visible = not _custom_background.wants_custom_surface()
		backdrop.modulate.a = clampf(opacity, 0.0, 1.0)
	var mask := $OfficialBattleCanvas/Background/OfficialMask as ColorRect
	if mask != null:
		# Keep OfficialMask visible and input-blocking so hit-testing and authored
		# battle mask layout remain intact even when brightness is 100% (alpha 0).
		var next_color := mask.color
		next_color.a = clampf(mask_opacity, 0.0, 1.0)
		mask.color = next_color


func fit_canvas() -> void:
	_fit_canvas()

func _fit_canvas() -> void:
	if _canvas == null:
		return
	if _video_export_fullscreen_stage:
		$DesktopSurface.visible = false
		if _desktop_inspector != null:
			_desktop_inspector.visible = false
		_canvas.clip_contents = true
		var fit_scale := minf(size.x / 1600.0, size.y / 900.0)
		var scaled_size := Vector2(1600.0 * fit_scale, 900.0 * fit_scale)
		_canvas.position = (size - scaled_size) * 0.5
		_canvas.size = Vector2(1600.0, 900.0)
		_canvas.scale = Vector2(fit_scale, fit_scale)
		return
	var embedded := desktop_inspector_path.is_empty()
	# The workspace paints the backdrop behind a root-owned inspector; the stage
	# paints its own only when it owns the authored inspector slot.
	$DesktopSurface.visible = embedded
	if _desktop_inspector != null and embedded:
		_desktop_inspector.visible = true
	_sync_inspector_overlay()
	_canvas.clip_contents = true
	if embedded and _desktop_inspector != null:
		var region := get_global_transform_with_canvas() * Rect2(Vector2.ZERO, size)
		_desktop_inspector.position = region.position
		_desktop_inspector.fit(region.size)
	_place_desktop_stage()


func replay_view_transform() -> Transform2D:
	return _replay_layout.get_global_transform_with_canvas()


func game_view_transform() -> Transform2D:
	return _canvas.get_global_transform_with_canvas()


func _uses_desktop_inspector() -> bool:
	return RocoEdgeInspectorPlatform.uses_desktop(inspector_presentation)


## An unmounted presentation overlay has no interaction state to clear; the
## active one may be the workspace's persistent inspector or this stage's slot.
func _clear_inspector_interaction() -> void:
	if _desktop_inspector != null: _desktop_inspector.clear_interaction()


func _default_inspector_mode() -> InspectorMode:
	if _desktop_inspector != null:
		match _desktop_inspector.scope():
			RocoEdgeDesktopCombatInspector.Scope.OFF: return InspectorMode.OFF
			RocoEdgeDesktopCombatInspector.Scope.OWN: return InspectorMode.OWN
			RocoEdgeDesktopCombatInspector.Scope.RIVAL: return InspectorMode.OPPONENT
	return InspectorMode.BOTH


func _place_desktop_stage() -> void:
	if _canvas == null or _desktop_inspector == null: return
	if _placement.place(_replay_client != null):
		view_layout_changed.emit()


func _on_desktop_scope_changed(scope: int) -> void:
	match scope:
		RocoEdgeDesktopCombatInspector.Scope.BOTH: _inspector_mode = InspectorMode.BOTH
		RocoEdgeDesktopCombatInspector.Scope.OWN: _inspector_mode = InspectorMode.OWN
		RocoEdgeDesktopCombatInspector.Scope.RIVAL: _inspector_mode = InspectorMode.OPPONENT
		RocoEdgeDesktopCombatInspector.Scope.OFF: _inspector_mode = InspectorMode.OFF


func _render() -> void:
	# Godot exits children before this stage. A presenter's reset can still
	# wake us after sibling UI has left the tree, before our unbind runs.
	if not is_inside_tree() or not _countdown_refresh.is_inside_tree():
		return
	_sync_action_error()
	_sync_inspector_input_ownership()
	if _replay_client != null:
		_render_replay()
		return
	if _client == null:
		return
	# One immutable read per render. During teardown the host may have no book;
	# a null read snapshot is the only evidence that no live battle remains.
	var read_snapshot := _client.snapshot()
	_music.sync(read_snapshot.music_directive() if read_snapshot != null and not _client.has_projection_error() else null)
	var view := _view_for_read(read_snapshot)
	if _client.has_projection_error():
		_escape_confirmation.reset()
		_escape_dialog.hide()
		_diagnostics.changed(RocoEdgeCombatDiagnostics.Slot.READ_PROJECTION, "failed", RocoEdgeRuntimeLogLevel.WARN, "read_projection_failed", "displaySerial=%d reason=%s" % [_presenter.display_serial(), _error_status])
		if _desktop_inspector != null: _desktop_inspector.clear()
		_show_combat_log(null)
		_projection_error_displayed = true
		_sync_countdown()
		_loading.visible = false
		_hud.visible = true
		_result_panel.suspend()
		_show_round(0)
		_clear_hud_sides()
		_set_status(_error_status)
		_announce_battle_view_painted()
		return
	if _projection_error_displayed:
		_diagnostics.changed(RocoEdgeCombatDiagnostics.Slot.READ_PROJECTION, "recovered", RocoEdgeRuntimeLogLevel.INFO, "read_projection_recovered", "displaySerial=%d" % _presenter.display_serial())
		_projection_error_displayed = false
		_error_status = ""
	if read_snapshot == null:
		_escape_confirmation.reset()
		_escape_dialog.hide()
		_unavailable_presentation = null
		_result_panel.clear()
		# The host dropping its live read is not a reason to erase a retained
		# battle the player may still be reading.
		if _desktop_inspector != null:
			if _retain_perspective:
				_desktop_inspector.clear_interaction()
			else:
				_desktop_inspector.clear()
		_show_combat_log(null)
		_sync_countdown()
		_loading.visible = false
		_show_round(0)
		_set_status("")
		_clear_hud_sides()
		_announce_battle_view_painted()
		return
	var cancellation := read_snapshot.presentation_cancellation()
	if _presenter.owns_cancellation(cancellation):
		_presenter.cancel_through(cancellation)
		if _display_state != null and _display_state.serial() <= cancellation.through_serial():
			_retain_cancelled_display = true
	var actions := view.actions
	var phase := _phase_kind()
	_retain_perspective = phase in [RocoEdgeCombatPhase.FINISHED, RocoEdgeCombatPhase.ABORTED]
	var terminal_view := read_snapshot.status().terminal_view().kind()
	if terminal_view == RocoEdgeCombatTerminalView.PLAYBACK:
		var serial := read_snapshot.status().presentation().serial()
		if serial != _terminal_media_serial: _terminal_close_requested = false
		_terminal_media_serial = serial
	elif _terminal_media_serial > 0 and phase != RocoEdgeCombatPhase.FINISHED:
		_terminal_media_serial = -1
		_presenter.reset()
	if phase != RocoEdgeCombatPhase.FINISHED: _terminal_close_requested = false
	if terminal_view == RocoEdgeCombatTerminalView.CLOSE:
		_result_panel.clear()
		_loading.hide()
		_hud.hide()
		_pet_panel.hide()
		_item_panel.hide()
		if not _terminal_close_requested:
			_terminal_close_requested = true
			call_deferred("_close_terminal_view")
		return
	_role_previews.sync_live(view, phase, _last_phase)
	_loading.set_pk_cancel_available(_replay_client == null and phase == RocoEdgeCombatPhase.WAITING_START_REPLY and read_snapshot.encounter_type().kind() == RocoEdgeCombatEncounterType.PVP)
	if terminal_view != RocoEdgeCombatTerminalView.RESULT:
		_result_panel.clear()
	var opening_scope := read_snapshot.action_scope()
	var opening_scope_key := str(opening_scope.key()) if opening_scope != null else ""
	var new_opening_scope := (
		phase == RocoEdgeCombatPhase.WAITING_FRONTEND_READY
		and not opening_scope_key.is_empty()
		and opening_scope_key != _last_opening_scope_key
	)
	if phase != _last_phase or new_opening_scope:
		if phase == RocoEdgeCombatPhase.WAITING_START_REPLY or (
			phase == RocoEdgeCombatPhase.WAITING_FRONTEND_READY
			and (_last_phase != RocoEdgeCombatPhase.WAITING_START_REPLY or new_opening_scope)
		):
			_begin_opening_generation()
		else:
			_error_status = ""
		_last_phase = phase
	if phase == RocoEdgeCombatPhase.WAITING_FRONTEND_READY and not opening_scope_key.is_empty():
		_last_opening_scope_key = opening_scope_key
	elif phase == RocoEdgeCombatPhase.WAITING_START_REPLY:
		_last_opening_scope_key = ""
	var unavailable := read_snapshot.presentation_failure()
	if unavailable != null:
		if _unavailable_presentation == null or not _unavailable_presentation.same_content(unavailable):
			_unavailable_presentation = unavailable
			_diagnostics.changed(RocoEdgeCombatDiagnostics.Slot.FAILURE, str(unavailable.message()), RocoEdgeRuntimeLogLevel.WARN, "presentation_unavailable", "phase=%d round=%d displaySerial=%d reason=%s" % [phase, read_snapshot.status().round(), _presenter.display_serial(), unavailable.message()])
			_presenter.clear_unavailable_presentation()
		_error_status = "战斗动画不可用：%s" % unavailable.message()
	elif _unavailable_presentation != null:
		_diagnostics.changed(RocoEdgeCombatDiagnostics.Slot.FAILURE, "available", RocoEdgeRuntimeLogLevel.INFO, "presentation_available", "phase=%d displaySerial=%d" % [phase, _presenter.display_serial()])
		_unavailable_presentation = null
		_error_status = ""
	if phase in [RocoEdgeCombatPhase.WAITING_START_REPLY, RocoEdgeCombatPhase.WAITING_FRONTEND_READY]:
		_opening_assets_ready_serial = -1
		_playing_opening_wait_serial = -1
		_playing_opening_wait_started_msec = 0
	var decision_open := _client.can_submit_action()
	var forced_mode := _forced_replacement_state(view)
	var forced_mode_known := forced_mode != RocoEdgeCombatReadView.ViewControls.ForcedReplacement.UNKNOWN
	var forced_switch := forced_mode == RocoEdgeCombatReadView.ViewControls.ForcedReplacement.REQUIRED if forced_mode_known else _forced_switch_open
	if forced_mode_known and forced_switch:
		_forced_switch_open = true
	if not decision_open:
		# Flash disables content cells while waiting/playing, but keeps the
		# selected view available. A media refresh is not a user dismissal.
		_escape_dialog.visible = false
	if forced_mode_known and _forced_switch_open and not forced_switch:
		_panel = CombatPanel.NONE
		_pet_panel.visible = false
		_forced_switch_open = false
	if decision_open and _live_admitting_serial < 0:
		# The official showRound callback owns both the round label and field
		# countdown. Older read fixtures only have the settled result counter.
		var shown_round := read_snapshot.weather_round()
		_show_round(shown_round.value() if shown_round != null else (view.status.round + 1 if view.status != null else 0))
	_sync_countdown()
	var opening_serial := view.status.presentation.serial if view.status != null and view.status.presentation != null else -1
	_sync_playing_opening_loading_ceiling(phase, opening_serial)
	var loading_visible: bool = phase in [RocoEdgeCombatPhase.WAITING_START_REPLY, RocoEdgeCombatPhase.WAITING_FRONTEND_READY, RocoEdgeCombatPhase.WAITING_SERVER_OPENING_RELEASE] or (phase == RocoEdgeCombatPhase.PLAYING_OPENING and (opening_serial <= 0 or opening_serial != _opening_assets_ready_serial))
	if _pk_wait_overtimed:
		# The server already closed this wait. Keep the loading screen retired until a
		# new wait starts, even if the abort reply has not changed the phase yet.
		loading_visible = false
	_loading.visible = loading_visible
	if _loading.visible or actions == null or not actions.can_escape:
		_escape_dialog.visible = false
	if forced_mode_known and not _loading.visible and not forced_switch and _panel == CombatPanel.NONE and not _escape_confirmation.pending() and phase in [RocoEdgeCombatPhase.PLAYING_OPENING, RocoEdgeCombatPhase.WAITING_PLAYER_ACTION, RocoEdgeCombatPhase.WAITING_ROUND_RESULT, RocoEdgeCombatPhase.PLAYING_ROUND_RESULT, RocoEdgeCombatPhase.WAITING_ROUND_RELEASE, RocoEdgeCombatPhase.WAITING_MY_EXTRA_SWITCH, RocoEdgeCombatPhase.WAITING_OPPONENT_EXTRA_SWITCH]:
		_panel = CombatPanel.SKILLS
	_hud.visible = not _loading.visible and not _opening_hud_pending(_current_presentation())
	$OfficialBattleCanvas/PetActors.visible = not _loading.visible
	$OfficialBattleCanvas/SkillEffects.visible = not _loading.visible
	if _loading.visible:
		_loading.show_snapshot(view, phase)
		if not _loading_error_message.is_empty():
			_loading.show_status_message(_loading_error_message)
	else:
		_loading_error_message = ""
	var visible_actions: RocoEdgeCombatReadView.ActionState = actions if _decision_window_open() else null
	_sync_capture_rate_sources(view, true)
	if _flash_style and _flash_ui != null:
		_flash_ui.set_roster_details_enabled(_flash_roster_details_enabled(read_snapshot))
	_show_side(view.my_side, true, _show_capture_probability(read_snapshot))
	_show_side(view.rival_side, false, _show_capture_probability(read_snapshot))
	_sync_h5_controls(view, decision_open, phase)
	_sync_escape_confirmation()
	_set_button_states(visible_actions, not forced_switch and forced_mode_known)
	var display := _projection_for_presentation(read_snapshot.status().presentation())
	# A selected playback's explicit empty field wins over the round's final
	# facts. Keep the icon, counter and tooltip on that same admitted timeline.
	_show_weather(RocoEdgeCombatReadView.weather_from_native(read_snapshot.weather_for_playback(display)))
	var live_my_active := _active_spirit(view.my_side, "my")
	var live_rival_active := _active_spirit(view.rival_side, "rival")
	var live_my_display := _display_or_missing(view.my_side)
	var live_rival_display := _display_or_missing(view.rival_side)
	var live_hud := display.hud() if display != null else null
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.show_buffs(live_my_active, live_rival_active, live_my_display, live_rival_display, live_hud)
	elif _original_hud != null:
		_original_hud.show_buffs(live_my_active, live_rival_active, live_my_display, live_rival_display, live_hud)
	# Logs are settled application facts. Display them when the backend publishes
	# them, independently of the stage's delayed animation projection.
	_show_combat_log(read_snapshot.log_display())
	_set_status(_error_status)
	if phase == RocoEdgeCombatPhase.WAITING_FRONTEND_READY and actions != null and actions.can_confirm_ready:
		if not _frontend_preparation_started and read_snapshot.frontend_preparation() != null:
			_frontend_preparation_started = true
			call_deferred("_prepare_frontend", read_snapshot.frontend_preparation(), _ready_generation, read_snapshot.action_scope())
		elif _frontend_resources_ready and not _ready_submitted and not _waiting_ready_capacity and not _ready_retry_pending and not _ready_retry_exhausted:
			_ready_submitted = true
			call_deferred("_confirm_ready", _ready_generation)
	else:
		if _ready_submitted:
			_ready_generation += 1
		_ready_submitted = false
		_waiting_ready_capacity = false
		_reset_ready_retry()
	if _panel == CombatPanel.SKILLS:
		_render_skills()
	else:
		_show_skill_cards(false)
	if _panel in [CombatPanel.RECOVERY, CombatPanel.CAPTURE] and _hud.visible:
		_render_items(actions)
	elif not _hud.visible:
		_item_panel.hide()
	if _panel == CombatPanel.PETS and _hud.visible:
		_pet_panel.show_choices(view.my_side, forced_switch, visible_actions != null and visible_actions.can_change_spirit and _content_selection_open() and not _client.has_pending_operation(RocoEdgeRequestOperation.COMBAT_ACTION))
	if not _hud.visible: _pet_panel.hide()
	if forced_mode_known and forced_switch and _decision_window_open() and not _pet_panel.visible and not _client.has_pending_operation(RocoEdgeRequestOperation.COMBAT_ACTION):
		_panel = CombatPanel.PETS
		_show_skill_cards(false)
		_forced_switch_open = true
		_pet_panel.show_choices(
			view.my_side,
			true,
			_content_selection_open()
		)
	if terminal_view == RocoEdgeCombatTerminalView.RESULT:
		var result_prompt := read_snapshot.result_prompt()
		if result_prompt != null:
			present_result_prompt(result_prompt, _client.result_mode(), view)
		else:
			clear_live_result_prompt()
	else:
		clear_live_result_prompt()
	_sync_desktop_inspector()
	_announce_battle_view_painted()


func _close_terminal_view() -> void:
	var current := _client.snapshot() if _client != null and _replay_client == null else null
	if current == null or current.status().terminal_view().kind() != RocoEdgeCombatTerminalView.CLOSE: return
	retire_battle_input()
	_terminal_media_serial = -1
	_presenter.reset()
	result_dismissed.emit()


func _render_replay() -> void:
	var frame := _replay_client.snapshot()
	# A result/hidden view or a user panel change retires an in-flight simulated
	# switch click. A media refresh that keeps the pet view does not.
	if _replay_pet_click_phase != ReplayPetClickPhase.IDLE and (_result_panel.visible or not _hud.visible or (_replay_pet_click_panel_consumed and _panel != CombatPanel.PETS)):
		_clear_replay_pet_click(false)
	if frame == null:
		_music.sync(null)
		if _desktop_inspector != null: _desktop_inspector.set_roster_details_enabled(true)
		return
	# Exiting a replay keeps its perspective exactly like a finished battle.
	_retain_perspective = true
	_music.sync(frame.music_directive())
	var view := _view_for_replay(frame)
	_sync_replay_skill_pp_for_frame(frame, view)
	_role_previews.sync_replay(frame)
	var presentation := _current_presentation()
	var serial := presentation.serial() if presentation != null else -1
	_diagnostics.changed(RocoEdgeCombatDiagnostics.Slot.READ, "%d/%d/%s/%d" % [frame.round(), frame.position(), frame.completed(), serial],
		RocoEdgeRuntimeLogLevel.INFO if frame.completed() else RocoEdgeRuntimeLogLevel.DEBUG,
		"replay_state", "round=%d position=%d count=%d complete=%s readSerial=%d displaySerial=%d" % [frame.round(), frame.position(), frame.count(), frame.completed(), serial, _presenter.display_serial()])
	var opening := presentation != null and presentation.trigger().kind() == RocoEdgeCombatPresentationTrigger.BATTLE_OPENING
	_loading.visible = opening and _opening_assets_ready_serial != presentation.serial()
	if _loading.visible:
		_loading.show_snapshot(view, RocoEdgeCombatPhase.PLAYING_OPENING)
		_loading.show_status_message("正在准备回放素材…")
	_hud.visible = not _loading.visible and not _opening_hud_pending(presentation)
	$OfficialBattleCanvas/PetActors.visible = not _loading.visible
	$OfficialBattleCanvas/SkillEffects.visible = not _loading.visible
	if frame.completed():
		_result_panel.show_replay_result(frame)
	else:
		_result_panel.suspend()
	if _result_panel.visible:
		_clear_replay_skill_click()
		_hovered_skill_slot = -1
		_skill_tooltip.close()
	_escape_dialog.hide()
	if _item_panel.visible: _item_panel.close()
	if _panel not in [CombatPanel.SKILLS, CombatPanel.PETS]: _panel = CombatPanel.SKILLS
	if not _hud.visible:
		_clear_replay_skill_click()
		_pet_panel.hide()
		_show_skill_cards(false)
	elif _panel == CombatPanel.PETS and not _result_panel.visible:
		_clear_replay_skill_click()
		_show_skill_cards(false)
		var displayed_my := _active_spirit(view.my_side, "my")
		var displayed_my_pos := displayed_my.position if displayed_my != null else 0
		_pet_panel.show_choices(view.my_side, false, false, displayed_my_pos)
	else:
		_pet_panel.hide()
		_render_skills(view, true)
	for name: String in CONTROL_BINDINGS.values():
		var can_view := name in ["Skills", "Pets"]
		var tip := "查看技能" if name == "Skills" else "查看宠物" if name == "Pets" else "回放中不可执行此操作"
		_control_enabled[name] = can_view
		if _control_visual_key != "replay":
			_apply_h5_permission(name, can_view)
		if _flash_style:
			if _flash_ui != null:
				_flash_ui.set_control_permission(name, can_view)
				_flash_ui.set_control_enabled(name, can_view and _hud.visible and not _result_panel.visible)
				_control_tooltip.set_item(_flash_ui.control_button(name), "", tip)
		else:
			var button := _buttons.get(name) as RocoEdgeOfficialTextureButton
			if button != null:
				button.visible = _hud.visible and not _result_panel.visible
				if _control_visual_key != "replay":
					RocoEdgeOfficialTextureButton.set_disabled_state(button, not can_view)
					button.tooltip_text = tip
	_control_visual_key = "replay"
	_sync_h5_selection()
	_sync_capture_rate_sources(view, false)
	if _flash_style and _flash_ui != null:
		_flash_ui.set_roster_details_enabled(frame.roster_details_enabled())
	_show_side(view.my_side, true, false)
	_show_side(view.rival_side, false, false)
	_flash_round = frame.round()
	if _flash_style and _flash_ui != null:
		_flash_ui.show_round(frame.round())
	var display := _projection_for_presentation(presentation)
	var replay_my_active := _active_spirit(view.my_side, "my")
	var replay_rival_active := _active_spirit(view.rival_side, "rival")
	var replay_my_display := _display_or_missing(view.my_side)
	var replay_rival_display := _display_or_missing(view.rival_side)
	var replay_hud := display.hud() if display != null else null
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.show_buffs(replay_my_active, replay_rival_active, replay_my_display, replay_rival_display, replay_hud)
			_flash_ui.set_replay_frame(frame)
	elif _original_hud != null:
		_original_hud.show_buffs(replay_my_active, replay_rival_active, replay_my_display, replay_rival_display, replay_hud)
		_original_hud._log_view.set_replay_frame(frame)
	_show_combat_log(frame.logs())
	_show_weather(RocoEdgeCombatReadView.weather_from_native(frame.weather_for_playback(display)))
	_sync_desktop_inspector()
	_set_status(_error_status)
	_announce_battle_view_painted()


## Publish one immutable perspective to the mounted inspector. The composition
## is shared by both presentations; only its chrome and toolbar differ.
func _sync_desktop_inspector() -> void:
	if _desktop_inspector == null: return
	var replay_frame := _replay_client.snapshot() if _replay_client != null else null
	# Official concise battle messages do not own this application's inspector.
	# The recorded information mode still governs the official layout's own
	# details, but the inspection composition keeps its details so a recorded
	# concise battle can still be inspected.
	_desktop_inspector.set_roster_details_enabled(true)
	var own: RocoEdgeCombatInspectorSnapshot
	var rival: RocoEdgeCombatInspectorSnapshot
	var log_book: RocoEdgeCombatLogDisplayBook = null
	if _replay_client != null:
		if replay_frame != null:
			own = replay_frame.inspector(InspectorSide.OWN)
			rival = replay_frame.inspector(InspectorSide.RIVAL)
			log_book = replay_frame.logs()
	elif _bound_read != null:
		# Both rosters project one immutable live read, independently of playback.
		# A completed battle keeps that last read instead of blanking the
		# perspective on the result screen.
		own = _bound_read.inspector(InspectorSide.OWN)
		rival = _bound_read.inspector(InspectorSide.RIVAL)
		log_book = _bound_read.log_display()
	_desktop_inspector.show_combat_state(own, rival, log_book)
	if _replay_client != null:
		_desktop_inspector.set_replay_frame(replay_frame)
	else:
		_desktop_inspector.set_replay_frame(null)
	var scope := RocoEdgeDesktopCombatInspector.Scope.BOTH
	match _inspector_mode:
		InspectorMode.OFF: scope = RocoEdgeDesktopCombatInspector.Scope.OFF
		InspectorMode.OWN: scope = RocoEdgeDesktopCombatInspector.Scope.OWN
		InspectorMode.OPPONENT: scope = RocoEdgeDesktopCombatInspector.Scope.RIVAL
	_desktop_inspector.set_scope(scope)


## The inspector's visibility shortcut toggles only the shared footer side; the
## authored scope is owned by the inspector's own settings entry.
func cycle_inspector() -> void:
	if _desktop_inspector != null and _desktop_inspector.scope() == RocoEdgeDesktopCombatInspector.Scope.RIVAL:
		_desktop_inspector.cycle_footer()


func set_window_focused(focused: bool) -> void:
	_window_focused = focused
	if not focused:
		retire_battle_input()
	if is_instance_valid(_result_panel):
		_result_panel.refresh_input_context()


func combat_input_context() -> RocoEdgeCombatInputContext:
	var mounted := is_inside_tree() and _countdown_refresh.is_inside_tree()
	var source_active := mounted and (_replay_client.is_active() if _replay_client != null else _client != null and (_client.is_active() or _client.has_pending_terminal_presentation()))
	var modal := RocoEdgeCombatInputContext.NONE
	if _loading.visible: modal = RocoEdgeCombatInputContext.LOADING
	elif _result_panel.visible: modal = RocoEdgeCombatInputContext.RESULT
	elif _action_error_dialog.visible: modal = RocoEdgeCombatInputContext.ACTION_ERROR
	elif _escape_dialog.visible: modal = RocoEdgeCombatInputContext.ESCAPE_CONFIRMATION
	var inspector_capturing := false
	if _desktop_inspector != null:
		var inspector_shortcuts := _desktop_inspector.shortcut_settings()
		inspector_capturing = inspector_shortcuts != null and inspector_shortcuts.is_capturing()
	return RocoEdgeCombatInputContext.capture(mounted and is_visible_in_tree(), source_active, _overlay_input_blocked, modal, inspector_capturing).with_window_focus(_window_focused)


func _inspector_controls_enabled() -> bool:
	return combat_input_context().inspection()

func _sync_inspector_input_ownership() -> void:
	if is_instance_valid(_result_panel): _result_panel.refresh_input_context()
	if not _inspector_controls_enabled(): retire_battle_input(false)
	_retire_obscured_battle_focus()


func _sync_capture_rate_preview_ownership() -> void:
	if _item_panel == null:
		return
	if not combat_input_context().battle_controls() or _loading.visible or _escape_dialog.visible or _result_panel.visible or _action_error_dialog.visible:
		_item_panel.clear_capture_preview()
		if _original_hud != null:
			_original_hud.retire_hover_tooltips()


func _retire_obscured_battle_focus() -> void:
	if _canvas == null or not is_inside_tree(): return
	var focus := get_viewport().gui_get_focus_owner()
	if focus == null or (focus != _canvas and not _canvas.is_ancestor_of(focus)): return
	var context := combat_input_context()
	var owned := context.battle_controls()
	if focus == _escape_dialog or _escape_dialog.is_ancestor_of(focus): owned = context.escape_confirmation()
	elif focus == _result_panel or _result_panel.is_ancestor_of(focus): owned = context.result_controls()
	elif focus == _action_error_dialog or _action_error_dialog.is_ancestor_of(focus): owned = context.error_confirmation()
	if not owned: focus.release_focus()


func retire_battle_input(release_focus := true) -> void:
	if not is_inside_tree(): return
	var focus := get_viewport().gui_get_focus_owner()
	if release_focus and focus != null and _canvas.is_ancestor_of(focus): focus.release_focus()
	_hovered_skill_slot = -1
	_skill_tooltip.close()
	_control_tooltip.hide_tip()
	if _original_hud != null:
		_original_hud.retire_hover()
	if _flash_ui != null:
		_flash_ui.retire_hover()
	_pet_panel._hide_skill_tooltip()
	_item_panel._hover.hide_tip()


func _on_role_preview_ready(request_id: int, own: bool, uin: int, detail: RocoEdgeRoleDetail) -> void:
	_role_previews.on_ready(request_id, own, uin, detail)


func _on_role_preview_failed(request_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	_role_previews.on_failed(request_id, operation, error)


func _on_source_contract_progress(progress: RocoEdgeCombatSourceProgress) -> void:
	if not _loading.visible: return
	if _replay_client == null and _phase_kind() != RocoEdgeCombatPhase.WAITING_FRONTEND_READY and _phase_kind() != RocoEdgeCombatPhase.PLAYING_OPENING:
		return
	if progress.phase() == RocoEdgeCombatSourceProgress.FAILED:
		_loading.show_status_message("战斗资源加载失败")
		return
	if progress.phase() == RocoEdgeCombatSourceProgress.CANCELLED:
		return
	if progress.phase() == RocoEdgeCombatSourceProgress.READY:
		_loading.clear_status_message()
		return
	_loading.show_status_message(
		"正在准备战斗资源 %d/%d" % [progress.required_ready_count(), progress.required_total()]
	)


func _on_player_rating_ready(request_id: int, own: bool, uin: int, rating: RocoEdgeObservedPlayerRating) -> void:
	_role_previews.on_rating_ready(request_id, own, uin, rating)

func _on_preload_started(serial: int, my_total: int, rival_total: int) -> void:
	if _replay_client != null:
		var current := _current_presentation()
		if current != null and current.trigger().kind() == RocoEdgeCombatPresentationTrigger.BATTLE_OPENING and (current.serial() == serial or serial == -1 and _replay_preparing_serial == current.serial()):
			_loading.show_local_resource_progress("my", 0, my_total)
			_loading.show_local_resource_progress("rival", 0, rival_total)
		return
	if serial == -1 and _phase_kind() == RocoEdgeCombatPhase.WAITING_FRONTEND_READY:
		_loading.show_local_resource_progress("my", 0, 2)
		return
	if _client == null or _phase_kind() != RocoEdgeCombatPhase.PLAYING_OPENING:
		return
	var presentation := _client.active_presentation()
	if presentation == null or presentation.serial() != serial:
		return
	_loading_error_message = ""
	_loading.clear_status_message()
	_loading.show_local_resource_progress("my", 0, my_total)
	_loading.show_local_resource_progress("rival", 0, rival_total)


func _on_preload_progress(serial: int, side: String, completed: int, total: int) -> void:
	if _replay_client != null:
		var current := _current_presentation()
		if current != null and current.serial() == serial:
			_loading.show_local_resource_progress(side, completed, total)
		elif current != null and serial == -1 and _replay_preparing_serial == current.serial():
			_loading.show_local_resource_progress("my", completed, total)
		return
	if serial == -1 and _phase_kind() == RocoEdgeCombatPhase.WAITING_FRONTEND_READY:
		_loading.show_local_resource_progress("my", completed, total)
		return
	if _client == null or _phase_kind() != RocoEdgeCombatPhase.PLAYING_OPENING:
		return
	if _client.presentation_serial() == serial:
		_loading.show_local_resource_progress(side, completed, total)


func _on_preload_finished(serial: int) -> void:
	if _replay_client != null:
		var current := _current_presentation()
		if current != null and current.serial() == serial:
			_opening_assets_ready_serial = serial
			_render()
		return
	if serial == -1: return
	if _client == null or _phase_kind() != RocoEdgeCombatPhase.PLAYING_OPENING:
		return
	if _client.presentation_serial() != serial:
		return
	_opening_assets_ready_serial = serial
	if _playing_opening_wait_serial == serial:
		_playing_opening_wait_serial = -1
		_playing_opening_wait_started_msec = 0
	_render()


func _forced_replacement_state(
	view: RocoEdgeCombatReadView
) -> RocoEdgeCombatReadView.ViewControls.ForcedReplacement:
	# Old/archived reads can genuinely lack this Rust projection. Preserve that
	# as unknown: the adapter must not reconstruct the mode from HP or actions.
	if view == null or view.view_controls == null:
		return RocoEdgeCombatReadView.ViewControls.ForcedReplacement.UNKNOWN
	return view.view_controls.forced_replacement


func _forced_replacement_known(view: RocoEdgeCombatReadView) -> bool:
	return _forced_replacement_state(view) != RocoEdgeCombatReadView.ViewControls.ForcedReplacement.UNKNOWN


func _sync_h5_selection(force := false) -> void:
	var current := _control_for_panel(_panel)
	if not force and current == _selected_control_panel: return
	_selected_control_panel = current
	for control: int in CONTROL_BINDINGS:
		var binding := CONTROL_BINDINGS[control]
		var selected := control == current
		if _flash_style:
			if _flash_ui != null:
				_flash_ui.set_control_selected(binding, selected)
		else:
			var button := _buttons.get(binding) as RocoEdgeCombatControlButton
			if button != null: button.select_panel(selected)


func _control_for_panel(panel: int) -> int:
	match panel:
		CombatPanel.NONE: return ControlPanel.NONE
		CombatPanel.SKILLS: return ControlPanel.SKILLS
		CombatPanel.PETS: return ControlPanel.PETS
		CombatPanel.RECOVERY: return ControlPanel.ITEMS
		CombatPanel.CAPTURE: return ControlPanel.CAPTURE
	push_error("Unknown combat panel: %d" % panel)
	return ControlPanel.NONE


static func control_panel_from_binding(binding: String) -> int:
	match binding:
		"Skills": return ControlPanel.SKILLS
		"Pets": return ControlPanel.PETS
		"Items": return ControlPanel.ITEMS
		"Capture": return ControlPanel.CAPTURE
		"Escape": return ControlPanel.ESCAPE
	push_error("Unknown combat control binding: %s" % binding)
	return ControlPanel.NONE


func _apply_h5_permission(binding: String, allowed: bool) -> void:
	var state := _control_states.get(binding) as RocoEdgeCombatControlState
	if state != null:
		state.set_gray(not allowed)
		if binding == "Capture" and _bound_read != null:
			state.stage_capture_hint(_bound_read.control_hints())
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.set_control_permission(binding, allowed)
		return
	var button := _buttons.get(binding) as RocoEdgeCombatControlButton
	if button != null:
		button.apply_permission(allowed)
		# Source lock applies gray before GrayDetail stages the next hint.
		if binding == "Capture" and _bound_read != null:
			button.stage_capture_hint(_bound_read.control_hints())


func _accept_action_submission(submitted_read: RocoEdgeCombatReadSnapshot) -> void:
	var admission := _action_waiting_state.action_accepted(submitted_read)
	var ticket := admission.ticket()
	if ticket == null:
		var code := str(admission.error_code())
		var message := str(admission.error_message())
		_error_status = "战斗动作已接受，但界面回执分配失败（%s）：%s" % [code, message]
		_set_status(_error_status)
		_diagnostics.changed(RocoEdgeCombatDiagnostics.Slot.FAILURE, code, RocoEdgeRuntimeLogLevel.ERROR,
			"action_receipt_unavailable", "message=%s" % message)
		return
	_action_ticket = ticket
	if _client != null:
		_client.track_action_submission_ticket(ticket)
	_apply_action_waiting_transition(admission.transition())


func _apply_action_waiting_transition(transition: int) -> void:
	match transition:
		RocoEdgeCombatActionWaitingState.ENTERED:
			# The accepted local action applies the source waiting entry once; later
			# reads for this action scope may update facts but cannot reselect it.
			_select_control_panel(ControlPanel.SKILLS, true)
			_apply_h5_permission("Escape", false)
		RocoEdgeCombatActionWaitingState.CLEARED:
			if _client != null and _action_ticket != null and not _client.has_pending_operation(RocoEdgeRequestOperation.COMBAT_ACTION):
				_client.clear_action_submission_ticket(_action_ticket)
			_action_ticket = null
			# Closing the action wait is not a Flash controllCombatBar callback.
			# Preserve header selection until the shared applied binding changes.


func _content_submission_open() -> bool:
	return _action_waiting_state.content_submission_open()


func _sync_h5_controls(view: RocoEdgeCombatReadView, decision_open: bool, _phase: int) -> void:
	_sync_h5_selection()
	var waiting := _bound_read != null and RocoEdgeCombatControlBarPlan.awaiting_action_result(_bound_read)
	var transition := _action_waiting_state.observe_read(_bound_read, waiting)
	var transition_cleared := transition == RocoEdgeCombatActionWaitingState.CLEARED
	if transition == RocoEdgeCombatActionWaitingState.ENTERED:
		_apply_action_waiting_transition(transition)
	elif transition_cleared:
		_apply_action_waiting_transition(transition)
	var controls := _bound_read.view_controls() if _bound_read != null else null
	var applied := controls != null and controls.header().source_application() != null
	if not decision_open and (not applied or not controls.update_headers()): return
	var no_side: RocoEdgeCombatReadView.ReadSide = null
	var active := _active_spirit(view.my_side if view != null else no_side)
	var hint := _bound_read.control_hints().capture_gray_hint() if _bound_read != null else null
	var source := _bound_read.source_controls() if _bound_read != null else null
	var plan := RocoEdgeCombatControlBarPlan.from_read(_bound_read)
	var content_submission_open := _content_submission_open()
	var round_number := view.status.round if view != null and view.status != null else 0
	var active_position := view.my_side.active_position if view != null and view.my_side != null else 0
	var active_spirit_id := active.spirit.spirit_id if active != null else 0
	var key := "%d:%d:%d:%d:%s" % [round_number, active_position, active_spirit_id, hint.kind() if hint != null else -1, source != null]
	if applied: key = controls.header().binding_key()
	var unchanged := key == _control_visual_key and _control_plan != null and _control_plan.same_content(plan)
	# A rival replacement can restore content without reselecting a header.
	_control_plan = plan
	if unchanged and (applied or not transition_cleared): return
	_control_visual_key = key
	# Rust owns source ordering/classification; this adapter only binds each update.
	for update: RocoEdgeCombatControlBarUpdate in plan.updates():
		match update.kind():
			RocoEdgeCombatControlBarUpdate.GRAY:
				var payload := update.gray_payload()
				_apply_h5_permission(payload.binding(), not payload.gray())
			RocoEdgeCombatControlBarUpdate.SELECT:
				if content_submission_open and not _action_error_prompt.visible():
					_select_control_panel(control_panel_from_binding(update.select_payload().binding()), true)
			RocoEdgeCombatControlBarUpdate.DISABLE_CONTENT:
				# The retained plan binds this gate when content is refreshed below.
				_show_skill_cards(_panel == CombatPanel.SKILLS)


func _set_button_states(actions: RocoEdgeCombatReadView.ActionState, can_view_skills := true) -> void:
	# Source gray removes the header's click listener. Window-masked legal
	# actions must not replace these retained header permissions.
	var can_view_panels: bool = _panel_navigation_open() if _client != null else actions != null
	_set_button("Skills", can_view_panels and can_view_skills and (_control_plan == null or _control_plan.skills_click_enabled()))
	# Individual roster cells still require canChangeSpirit, a living reserve
	# and the shared runtime's final validation.
	_set_button("Pets", can_view_panels and (_control_plan == null or _control_plan.pets_click_enabled()))
	_set_button("Items", can_view_panels and can_view_skills and _retained_panel_permission("Items"))
	_set_button("Capture", can_view_panels and can_view_skills and _retained_panel_permission("Capture"))
	var escape_source := _control_plan.escape_click_enabled() if _control_plan != null else _retained_panel_permission("Escape")
	escape_source = escape_source and _content_submission_open()
	var escape_media_open := _extra_switch_escape_open()
	if _client != null and _client.can_submit_action() and not _escape_confirmation.pending():
		_apply_h5_permission("Escape", escape_source and escape_media_open)
	_set_button("Escape", can_view_skills and escape_source and not _escape_confirmation.pending() and escape_media_open and actions != null and actions.can_escape)


func _set_button(binding: String, enabled: bool) -> void:
	var disabled := not enabled or (binding == "Escape" and _client != null and _client.has_pending_operation(RocoEdgeRequestOperation.COMBAT_ACTION))
	_control_enabled[binding] = not disabled
	var state := _control_states.get(binding) as RocoEdgeCombatControlState
	var hint_val := state.gray_hint_text() if state != null else null
	var hint_text := hint_val.value() if hint_val != null else ""
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.set_control_permission(binding, state.enabled() if state != null else false)
			_flash_ui.set_control_enabled(binding, not disabled)
			_control_tooltip.set_item(_flash_ui.control_button(binding), "", hint_text)
		return
	var button := _buttons.get(binding) as RocoEdgeCombatControlButton
	if button == null:
		return
	RocoEdgeOfficialTextureButton.set_disabled_state(button, disabled)
	button.tooltip_text = ""
	var button_hint: Variant = button.gray_hint_text()
	var button_hint_text := str(button_hint) if button_hint != null else ""
	_control_tooltip.set_item(button, "", button_hint_text)


func _show_side(side: RocoEdgeCombatReadView.ReadSide, my_side: bool, show_capture_probability := true) -> void:
	var active := _active_spirit(side, "my" if my_side else "rival")
	var side_key := "my" if my_side else "rival"
	var filled := active != null
	var actor_key := "%d:%d" % [active.position, active.spirit.spirit_id] if filled else ""
	if not filled:
		_shown_actor_keys.erase(side_key)
	if filled and _shown_actor_keys.get(side_key, "") != actor_key:
		_shown_actor_keys[side_key] = actor_key
		if _flash_style:
			if _flash_ui != null:
				_flash_ui.actor_entered(my_side)
		elif _original_hud != null:
			_original_hud.actor_entered(my_side)
		if my_side:
			_skill_tooltip.hide()
			_hovered_skill_slot = -1
			# Source changeSpiritHandler updates currentViewData. Refresh its
			# actor binding without dismissing the user's roster/item selection.
			if _panel == CombatPanel.NONE and not _loading.visible: _panel = CombatPanel.SKILLS
	var display_name := ""
	if active != null and active.spirit != null:
		display_name = (
			active.spirit.name
			if not active.spirit.name.is_empty()
			else _official_catalog.pet_name(active.spirit.spirit_id)
			if _official_catalog != null
			else "宠物资料未就绪"
		)
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.show_side(side, my_side, active, display_name, show_capture_probability)
		return
	if _original_hud == null:
		return
	_original_hud.show_side(side, my_side, active, show_capture_probability)
	var legacy_labels := _labels if my_side else _rival_labels
	for key: String in ["DemoName", "DemoHp", "DemoLevel"]:
		var label := legacy_labels.get(key) as Label
		if label != null:
			label.visible = false
	var source_ids := [117, 68, 73] if my_side else [115, 69, 71]
	for source_id: int in source_ids:
		var source := _original_hud.source_node(source_id) as Control
		if source != null:
			source.visible = filled
			source.mouse_filter = Control.MOUSE_FILTER_PASS
	if not filled:
		return
	var name_label := _original_hud.source_node(source_ids[0], "Text") as Label
	var hp_label := _original_hud.source_node(source_ids[1], "Text") as Label
	var level_label := _original_hud.source_node(source_ids[2], "Text") as Label
	if name_label == null or hp_label == null or level_label == null:
		return
	name_label.text = display_name
	hp_label.text = "%d/%d" % [active.current_hp, active.spirit.max_hp]
	level_label.text = str(active.spirit.level)
	(_original_hud.source_node(source_ids[1]) as Control).tooltip_text = _spirit_detail(active, side, my_side)
	(_original_hud.source_node(source_ids[0]) as Control).tooltip_text = _spirit_identity_detail(active.spirit)


static func _show_capture_probability(snapshot: RocoEdgeCombatReadSnapshot) -> bool:
	return snapshot != null and snapshot.known_non_player_opponent()


static func _flash_roster_details_enabled(snapshot: RocoEdgeCombatReadSnapshot) -> bool:
	if snapshot == null:
		return true
	var mode := snapshot.roster_details_mode()
	return mode == null or mode.kind() != RocoEdgeCombatHistoryRosterDetailsMode.HIDDEN


static func _display_or_missing(side: RocoEdgeCombatReadView.ReadSide) -> RocoEdgeCombatReadView.SideDisplay:
	return side.display if side != null else null


func _current_actions() -> RocoEdgeCombatReadView.ActionState:
	var view := _view_snapshot()
	var no_actions: RocoEdgeCombatReadView.ActionState = null
	return view.actions if view != null else no_actions


func _clear_hud_sides() -> void:
	_sync_capture_rate_sources(null, false)
	var no_side: RocoEdgeCombatReadView.ReadSide = null
	var no_active: RocoEdgeCombatReadView.ActiveSpirit = null
	var no_weather: RocoEdgeCombatReadView.Weather = null
	var no_actions: RocoEdgeCombatReadView.ActionState = null
	var no_display: RocoEdgeCombatReadView.SideDisplay = null
	_set_button_states(no_actions)
	_show_side(no_side, true)
	_show_side(no_side, false)
	_show_weather(no_weather)
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.show_buffs(no_active, no_active, no_display, no_display)
	elif _original_hud != null:
		_original_hud.show_buffs(no_active, no_active, no_display, no_display)


func _sync_capture_rate_sources(view: RocoEdgeCombatReadView, allow_capture_preview: bool) -> void:
	var own_source: RocoEdgeCombatCaptureRateSource = null
	var rival_source: RocoEdgeCombatCaptureRateSource = null
	if view != null:
		if view.my_side != null and view.my_side.display != null:
			own_source = view.my_side.display.capture_rate_source
		if view.rival_side != null and view.rival_side.display != null:
			rival_source = view.rival_side.display.capture_rate_source
	if _item_panel != null:
		_item_panel.set_capture_rate_source(rival_source, allow_capture_preview)
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.set_capture_rate_source(rival_source)
	elif _original_hud != null:
		_original_hud.set_capture_rate_sources(own_source, rival_source)


func _on_capture_rate_display_changed(display: RocoEdgeCombatCaptureRateDisplay) -> void:
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.set_capture_rate_display(display)
	elif _original_hud != null:
		_original_hud.set_rival_capture_rate_display(display)


func _on_actor_withdrawal_started(my_side: bool) -> void:
	var projection := _display_projection()
	if projection != null and projection.hud() != null: return
	# Only old snapshots use this legacy media-triggered hiding contract.
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.actor_withdrawn(my_side)
	elif _original_hud != null:
		_original_hud.actor_withdrawn(my_side)


func _active_spirit(side: RocoEdgeCombatReadView.ReadSide, display_side := "") -> RocoEdgeCombatReadView.ActiveSpirit:
	var no_active: RocoEdgeCombatReadView.ActiveSpirit = null
	if side == null:
		return no_active
	var position := side.active_position
	var projection := _display_projection()
	var display_actor: RocoEdgeCombatPresentationPetActor
	if projection != null and not display_side.is_empty():
		var hud := projection.hud()
		if hud != null:
			var binding := hud.my() if display_side == "my" else hud.rival()
			var bound := binding.bound_payload()
			if bound == null: return no_active
			display_actor = bound.actor()
		else:
			var display_stage := projection.stage()
			var slot := display_stage.my() if display_side == "my" else display_stage.rival()
			if slot.kind() == RocoEdgeCombatPlaybackStageSlot.VACANT: return no_active
			var occupied := slot.occupied_payload()
			if occupied != null: display_actor = occupied.actor()
			var departed := slot.departed_payload()
			if departed != null:
				if departed.reason().kind() != RocoEdgeCombatPlaybackDeparture.DEFEATED: return no_active
				display_actor = departed.actor()
		position = display_actor.position()
	elif _replay_client != null and not display_side.is_empty():
		var presentation := _current_presentation()
		if presentation != null and presentation.trigger().kind() != RocoEdgeCombatPresentationTrigger.BATTLE_OPENING:
			var initial_stage := presentation.initial_state().stage()
			var initial_slot := initial_stage.my() if display_side == "my" else initial_stage.rival()
			var initial_occupied := initial_slot.occupied_payload()
			if initial_occupied != null:
				var initial_actor := initial_occupied.actor()
				var initial_pos := initial_actor.position()
				if initial_pos >= 1 and initial_pos <= side.spirits.size():
					var candidate := side.spirits[initial_pos - 1]
					if candidate != null and candidate.spirit_id == initial_actor.spirit_id():
						display_actor = initial_actor
						position = initial_pos
	if position < 1 or position > side.spirits.size():
		return no_active
	var spirit := side.spirits[position - 1]
	if spirit == null:
		return no_active
	# A live activePosition may already name the replacement while the outgoing
	# actor is still playing. Bind both roster position and ID from shared playback;
	# never borrow the replacement's metadata for a stale or missing actor.
	if display_actor != null and spirit.spirit_id != display_actor.spirit_id():
		return no_active
	var current_hp := spirit.current_hp
	var states := spirit.abnormal_states
	if projection != null and not display_side.is_empty():
		var actor_side := RocoEdgeCombatPresentationSide.MY if display_side == "my" else RocoEdgeCombatPresentationSide.RIVAL
		var abnormalities := projection.abnormal_states()
		if abnormalities != null:
			var projected_states: Array[RocoEdgeCombatReadView.AbnormalState] = []
			for state in abnormalities.states():
				var actor := state.actor()
				if actor.side().kind() != actor_side or actor.position() != position or actor.spirit_id() != spirit.spirit_id: continue
				projected_states.append(RocoEdgeCombatReadView.AbnormalState.new(
					state.abnormal_state(), state.display_name()
				))
			states = projected_states
		for hp in projection.hp():
			var actor := hp.actor()
			if actor.side().kind() == actor_side and actor.position() == position and actor.spirit_id() == spirit.spirit_id:
				current_hp = hp.current_hp()
				break
	return RocoEdgeCombatReadView.ActiveSpirit.new(position, spirit, current_hp, states)


func _display_projection() -> RocoEdgeCombatPlaybackProjection:
	var presentation := _current_presentation()
	return _projection_for_presentation(presentation)

func _projection_for_presentation(presentation: RocoEdgeCombatPresentation) -> RocoEdgeCombatPlaybackProjection:
	if _retain_cancelled_display and _display_state != null: return _display_state.projection()
	if presentation == null: return null
	if _display_state != null and _display_state.serial() == presentation.serial(): return _display_state.projection()
	# Tauri's classic-hud-projection uses the same shared initial facts during
	# handoff. A pending open must not expose final HP or the preceding actor.
	return presentation.initial_projection()


func _sync_countdown() -> void:
	var restarted := _countdown.sync(_client.snapshot() if _client != null else null, _display_state)
	if _countdown.needs_tick() or _playing_opening_wait_serial > 0:
		if _countdown_refresh.is_stopped(): _countdown_refresh.start()
	else:
		_countdown_refresh.stop()
	_update_countdown(restarted)


func _update_countdown(restart := false) -> void:
	_check_playing_opening_loading_ceiling()
	_countdown.refresh()
	var frame := _countdown.countdown()
	var labels := _client.waiting_text() if _client != null else null
	var prompt := ""
	if labels != null:
		match _countdown.prompt_kind():
			RocoEdgeCombatCountdown.WAITING_ACTION: prompt = labels.action()
			RocoEdgeCombatCountdown.WAITING_PRESENTATION: prompt = labels.presentation()
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.show_countdown(
				int(frame.remaining()) if frame != null else 0,
				frame.elapsed_seconds() if frame != null else 0.0,
				restart
			)
			_flash_ui.show_phase_text(prompt)
	elif _original_hud != null:
		_original_hud.show_countdown(frame.remaining() if frame != null else null, frame.elapsed_seconds() if frame != null else 0.0, restart)
		_original_hud.show_phase_text(prompt)
	if not _countdown.needs_tick() and _playing_opening_wait_serial <= 0:
		_countdown_refresh.stop()


func _sync_playing_opening_loading_ceiling(phase: int, opening_serial: int) -> void:
	var waiting := (
		_replay_client == null
		and _client != null
		and not _pk_wait_overtimed
		and phase == RocoEdgeCombatPhase.PLAYING_OPENING
		and opening_serial > 0
		and opening_serial != _opening_assets_ready_serial
	)
	if not waiting:
		_playing_opening_wait_serial = -1
		_playing_opening_wait_started_msec = 0
		return
	if _playing_opening_wait_serial != opening_serial:
		_playing_opening_wait_serial = opening_serial
		_playing_opening_wait_started_msec = Time.get_ticks_msec()
	if _countdown_refresh != null and _countdown_refresh.is_stopped():
		_countdown_refresh.start()
	_check_playing_opening_loading_ceiling()


func _check_playing_opening_loading_ceiling() -> void:
	if _playing_opening_wait_serial <= 0 or _replay_client != null or _client == null:
		return
	if _phase_kind() != RocoEdgeCombatPhase.PLAYING_OPENING or _opening_assets_ready_serial == _playing_opening_wait_serial:
		_playing_opening_wait_serial = -1
		_playing_opening_wait_started_msec = 0
		return
	if Time.get_ticks_msec() - _playing_opening_wait_started_msec < PLAYING_OPENING_LOADING_DEADLINE_MSEC:
		return
	var serial := _playing_opening_wait_serial
	_playing_opening_wait_serial = -1
	_playing_opening_wait_started_msec = 0
	_opening_assets_ready_serial = serial
	_diagnostics.write(
		RocoEdgeRuntimeLogLevel.WARN,
		"playing_opening_loading_ceiling",
		"serial=%d deadlineMs=%d" % [serial, PLAYING_OPENING_LOADING_DEADLINE_MSEC],
	)
	if _client.presentation_serial() == serial:
		var terminal := _display_state != null and _display_state.serial() == serial and _display_state.status().kind() in [RocoEdgeCombatPlaybackStatus.COMPLETE, RocoEdgeCombatPlaybackStatus.FAILED]
		if not terminal: _display_state = null
		_client.fail_presentation(serial, "开场加载超过 8 秒上限，已跳过开场演出直接进入战斗。")
	call_deferred("_render")


func _opening_hud_pending(presentation: RocoEdgeCombatPresentation) -> bool:
	if presentation == null or presentation.trigger().kind() != RocoEdgeCombatPresentationTrigger.BATTLE_OPENING: return false
	# The shared opening joins both real APPEAR completions. Preparing resources
	# only leaves the loading screen; it cannot reveal combat UI by itself.
	return _display_state == null or _display_state.serial() != presentation.serial() or _display_state.status().kind() not in [RocoEdgeCombatPlaybackStatus.COMPLETE, RocoEdgeCombatPlaybackStatus.FAILED]


func _panel_navigation_open() -> bool:
	if _client == null or _client.has_projection_error() or _loading.visible or _result_panel.visible: return false
	return _bound_read != null and RocoEdgeCombatControlBarPlan.navigation_open(_bound_read, _client.has_pending_terminal_presentation())


func _retained_panel_permission(binding: String) -> bool:
	var state := _control_states.get(binding) as RocoEdgeCombatControlState
	return state != null and state.enabled()


func _decision_window_open() -> bool:
	return _client != null and _client.can_submit_action()


func _content_selection_open() -> bool:
	return _decision_window_open() and _content_submission_open() and _forced_replacement_known(_view_snapshot()) and (_control_plan == null or _control_plan.content_enabled())


func _spirit_detail(
	active: RocoEdgeCombatReadView.ActiveSpirit,
	side: RocoEdgeCombatReadView.ReadSide,
	my_side := false
) -> String:
	var spirit := active.spirit
	var lines := PackedStringArray()
	var projection := _pp_projection_for_side(side, active, my_side)
	var pp_parts := PackedStringArray()
	for slot in range(4):
		var entry := projection.slot(slot)
		pp_parts.append(str(entry.pp_left()) if entry != null and entry.present() else "-")
	lines.append("技能 PP：%s" % " / ".join(pp_parts))
	var display := _display_or_missing(side)
	if display != null and (display.shield_value != 0 or display.recovery_effect_percent != 0):
		lines.append("护盾：%d　回复效果：%d%%" % [display.shield_value, display.recovery_effect_percent])
	if display != null and not display.locked_enhances.is_empty():
		var locked_parts := PackedStringArray()
		for entry: RocoEdgeCombatReadView.LockedEnhance in display.locked_enhances:
			var entry_name := entry.name.strip_edges()
			if not entry.supported or entry_name.is_empty() or entry_name == RocoEdgeCombatReadView.LockedEnhance.UNSUPPORTED_NAME:
				entry_name = RocoEdgeCombatReadView.LockedEnhance.UNSUPPORTED_NAME
			locked_parts.append(entry_name)
		lines.append("锁定强化：%s" % "、".join(locked_parts))
	var field_parts := PackedStringArray()
	if display != null:
		for field: RocoEdgeCombatReadView.FieldStatus in display.field_statuses:
			field_parts.append(field.name if not field.name.is_empty() else "状态信息待更新")
	if not field_parts.is_empty():
		lines.append("、".join(field_parts))
	if spirit.property_stages != null:
		var stages := spirit.property_stages
		lines.append("强化：物攻 %s / 物防 %s / 魔攻 %s / 魔防 %s / 速度 %s / 命中 %s / 闪避 %s / 暴击 %s" % [
			stages.pa, stages.pd, stages.ma, stages.md,
			stages.ve, stages.sp, stages.dp, stages.crit,
		])
	# Playback may project a different abnormal set than the settled snapshot.
	if not active.abnormal_states.is_empty():
		var state_parts := PackedStringArray()
		for state: RocoEdgeCombatReadView.AbnormalState in active.abnormal_states:
			state_parts.append(state.name)
		lines.append("状态：%s" % "、".join(state_parts))
	return "\n".join(lines)


func _spirit_identity_detail(spirit: RocoEdgeCombatReadView.Spirit) -> String:
	var intimacy := spirit.intimacy_label.strip_edges()
	if intimacy.is_empty():
		intimacy = "未知"
	var bloodline_name := "无"
	if spirit.bloodline != null and not spirit.bloodline.name.is_empty():
		bloodline_name = spirit.bloodline.name
	return "亲密度：%s\n血脉：%s" % [intimacy, bloodline_name]


func _on_control(binding: String) -> void:
	if not combat_input_context().battle_controls(): return
	var control := control_panel_from_binding(binding)
	if control == ControlPanel.NONE: return
	if _replay_client != null:
		if not _loading.visible and not _result_panel.visible and control in [ControlPanel.SKILLS, ControlPanel.PETS]:
			_panel = CombatPanel.SKILLS if control == ControlPanel.SKILLS else CombatPanel.PETS
			_render_replay()
		return
	if not _panel_navigation_open():
		return
	if not _control_enabled.get(binding, false):
		return
	_select_control_panel(control)


func _select_control_panel(control: int, force_selection := false) -> void:
	if control == ControlPanel.NONE:
		push_error("Unknown combat control panel")
		return
	if control != ControlPanel.ESCAPE and _item_panel.visible:
		_item_panel.hide()
	match control:
		ControlPanel.SKILLS:
			_pet_panel.visible = false
			_panel = CombatPanel.SKILLS
			_render_skills()
		ControlPanel.ESCAPE:
			var captured_read := _bound_read
			var captured_scope := captured_read.action_scope() if captured_read != null else null
			var opened := _escape_confirmation.open(captured_read, _escape_header_open(), _client.has_pending_operation(RocoEdgeRequestOperation.COMBAT_ACTION))
			_escape_dialog.visible = opened and _escape_confirmation.visible()
			_escape_scope = captured_scope if _escape_dialog.visible else null
			_escape_read = captured_read if _escape_dialog.visible else null
			_escape_scope_captured = _escape_dialog.visible
		ControlPanel.PETS:
			_panel = CombatPanel.PETS
			var view := _view_snapshot()
			var forced_mode := _forced_replacement_state(view)
			var forced_known := forced_mode != RocoEdgeCombatReadView.ViewControls.ForcedReplacement.UNKNOWN
			var forced := forced_mode == RocoEdgeCombatReadView.ViewControls.ForcedReplacement.REQUIRED if forced_known else _forced_switch_open
			if forced_known:
				_forced_switch_open = forced
			_show_skill_cards(false)
			var no_side: RocoEdgeCombatReadView.ReadSide = null
			_pet_panel.show_choices(
				view.my_side if view != null else no_side,
				forced,
				forced_known and view != null and view.actions != null and view.actions.can_change_spirit and _content_selection_open() and not _client.has_pending_operation(RocoEdgeRequestOperation.COMBAT_ACTION)
			)
		ControlPanel.ITEMS:
			_panel = CombatPanel.RECOVERY
			_show_skill_cards(false)
			_pet_panel.visible = false
			if not _client.has_pending_operation(RocoEdgeRequestOperation.COMBAT_ITEMS):
				# A refused read dispatches nothing; the cells keep the last admitted list,
				# so say why they did not move instead of treating it as an empty success.
				if not _client.refresh_items():
					_set_status("战斗道具刷新未能提交，请稍后重试。")
			_render_items(_current_actions())
		ControlPanel.CAPTURE:
			_panel = CombatPanel.CAPTURE
			_show_skill_cards(false)
			_pet_panel.visible = false
			if not _client.has_pending_operation(RocoEdgeRequestOperation.COMBAT_ITEMS):
				# A refused read dispatches nothing; the cells keep the last admitted list,
				# so say why they did not move instead of treating it as an empty success.
				if not _client.refresh_items():
					_set_status("战斗道具刷新未能提交，请稍后重试。")
			_render_items(_current_actions())

	_sync_h5_selection(force_selection)


func _render_items(actions: RocoEdgeCombatReadView.ActionState) -> void:
	var enabled := actions != null and (actions.can_capture if _panel == CombatPanel.CAPTURE else actions.can_recover)
	var kind := RocoEdgeCombatItemPage.CAPTURE if _panel == CombatPanel.CAPTURE else RocoEdgeCombatItemPage.RECOVERY
	_item_panel.show_items(_client.items(), kind, enabled and _content_selection_open() and not _client.has_pending_operation(RocoEdgeRequestOperation.COMBAT_ACTION))


func _on_items_received(items: Array[RocoEdgeCombatItem]) -> void:
	_item_panel.inventory_received(items)


func _on_item_selected(item_id: int, kind: int) -> void:
	if not combat_input_context().battle_controls() or not _content_selection_open():
		return
	var submitted_read := _bound_read
	var scope := submitted_read.action_scope() if submitted_read != null else null
	if _client.submit_item(item_id, kind, scope):
		_accept_action_submission(submitted_read)
		_item_panel.close()


func _restore_default_panel() -> void:
	if not combat_input_context().battle_controls(): return
	_panel = CombatPanel.NONE
	_forced_switch_open = false
	if _replay_client != null:
		_render_replay()
	elif _panel_navigation_open() or _decision_window_open():
		_render()


## Everything the authored skill cells visibly bind: the four skill identities,
## their effective PP/limits/text, the legal-content gate, the pending action gate
## and the replay click animation. Hover is refreshed separately because it can
## change without a new read.
func _skill_render_input_key(
	skills: Array[RocoEdgeCombatReadView.Skill],
	can_use_skill: bool,
	readonly: bool,
	pending_action: bool,
	projection: RocoEdgeCombatPpProjection
) -> String:
	var parts := PackedStringArray()
	parts.append("%s:%s:%s:%s" % [can_use_skill, readonly, pending_action, _replay_client != null])
	parts.append("click=%d:%d" % [_replay_skill_click_slot, _replay_skill_click_phase])
	for slot in range(4):
		var skill := _skill_for_slot(skills, slot)
		if skill == null:
			parts.append("-")
			continue
		var entry := projection.slot(slot)
		var pp_left := entry.pp_left() if entry != null and entry.present() else 0
		var property_id := skill.property.id if skill.property != null else -1
		parts.append("%d:%d:%d:%s:%d:%d:%d:%s" % [
			skill.skill_id,
			pp_left,
			skill.pp_max,
			skill.power,
			skill.speed,
			skill.damage_type,
			property_id,
			_skill_display_name(skill),
		])
	return "|".join(parts)


func _render_skills(view_override: RocoEdgeCombatReadView = null, readonly := false) -> void:
	var current_view := view_override if view_override != null else _view_snapshot()
	var no_side: RocoEdgeCombatReadView.ReadSide = null
	var side := current_view.my_side if current_view != null else no_side
	# Decision controls bind the current legal actor, independently of the pet
	# that the scene is still drawing during a replacement movie.
	var active := _active_spirit(side, "my" if readonly else "")
	var no_skills: Array[RocoEdgeCombatReadView.Skill] = []
	var skills := active.spirit.skills if active != null else no_skills
	var can_use_skill := not readonly and _content_submission_open() and (_control_plan == null or _control_plan.content_enabled()) and current_view != null and current_view.actions != null and current_view.actions.can_use_skill and (_client == null or _decision_window_open())
	var pending_action := _client != null and _client.has_pending_operation(RocoEdgeRequestOperation.COMBAT_ACTION)
	var projection := _pp_projection_for_side(side, active, true)
	_show_skill_cards(true)
	_skill_slots.resize(4)
	var key := _skill_render_input_key(skills, can_use_skill, readonly, pending_action, projection)
	if key == _skill_render_key:
		# The authored cells already show these inputs. Keep their live skill
		# objects and hover/pressed visuals current without re-binding the nodes.
		for slot in range(4):
			_skill_slots[slot] = _skill_for_slot(skills, slot)
			var anchor := _skill_anchor(slot)
			if _hovered_skill_slot == slot or (anchor != null and _skill_tooltip.is_for(anchor)):
				_show_skill_tooltip(slot, true)
			_apply_skill_cell_visual(slot)
		return
	_skill_render_key = key
	for slot in range(4):
		var skill := _skill_for_slot(skills, slot)
		_skill_slots[slot] = skill
		var entry := projection.slot(slot)
		var depleted := skill != null and entry != null and entry.depleted()
		var simulating_click := _skill_simulating_click(slot)
		var disabled := skill == null or depleted or not can_use_skill or pending_action
		_skill_slot_ids[slot] = skill.skill_id if skill != null else 0
		_skill_slot_disabled[slot] = disabled
		var display_name := _skill_display_name(skill)
		var power := skill.power.strip_edges() if skill != null else ""
		var pp_text := entry.pp_pair() if skill != null and entry != null and entry.present() else ""
		if _flash_style:
			if _flash_ui != null:
				var property_id := skill.property.id if skill != null and skill.property != null else 0
				_flash_ui.show_skill(
					slot,
					skill != null,
					display_name,
					power,
					str(skill.speed) if skill != null else "",
					property_id,
					pp_text,
					not disabled,
					depleted,
					skill.damage_type if skill != null else 0,
					entry.ratio() if entry != null else 0.0
				)
		else:
			_render_skill_detail(slot, skill, projection)
			var card := _skill_cards.get(slot) as RocoEdgeOfficialTextureButton
			if card != null:
				card.set_meta("combat_skill_id", _skill_slot_ids[slot])
				RocoEdgeOfficialTextureButton.set_disabled_state(card, disabled)
				card.modulate = Color.WHITE
				(card as RocoEdgeCombatSkillCard).show_pp_state(depleted and not simulating_click)
				var show_control_tags := _original_hud == null or _original_hud._hud_show(&"skill_control_badges")
				if skill != null and show_control_tags:
					var control_summary := RocoEdgeCombatSkillHeuristics.classify_skill(
						skill.description,
						skill.description2
					)
					(card as RocoEdgeCombatSkillCard).show_control_tags(
						true,
						control_summary.has_immunity,
						control_summary.abnormals
					)
				else:
					(card as RocoEdgeCombatSkillCard).show_control_tags(false, false, PackedStringArray())
				card.tooltip_text = ""
			var name_label := _skill_label(slot, "Name")
			if name_label != null:
				name_label.text = display_name
			var power_label := _skill_label(slot, "Power")
			if power_label != null:
				power_label.text = "—" if power.is_empty() and skill != null else power
			var pp_label := _skill_label(slot, "Pp")
			if pp_label != null:
				pp_label.text = pp_text
			var power_caption := _skill_label(slot, "PowerCaption")
			if power_caption != null:
				power_caption.visible = skill != null
		_apply_skill_cell_visual(slot)
		var anchor := _skill_anchor(slot)
		if _hovered_skill_slot == slot or (anchor != null and _skill_tooltip.is_for(anchor)):
			_show_skill_tooltip(slot, true)


func _render_skill_detail(
	slot: int, skill: RocoEdgeCombatReadView.Skill, projection: RocoEdgeCombatPpProjection
) -> void:
	if _skill_details == null:
		return
	var cell := _skill_details.get_node("SkillCell%d/ButtonContent" % slot) as Control
	var filled := skill != null
	for source_id: int in [5, 14, 15, 16]:
		(cell.get_node("Source%d" % source_id) as Control).visible = filled
	(cell.get_node("Source11") as Control).visible = not filled
	var damage_type := skill.damage_type if filled else 0
	var damage := cell.get_node("Source7") as Control
	damage.visible = filled and damage_type in [1, 2]
	(damage.get_node("Artwork") as CanvasItem).visible = damage_type == 1
	var magic := damage.get_node_or_null("State1") as CanvasItem
	if magic != null:
		magic.visible = damage_type == 2
	(cell.get_node("Source16/Text") as Label).text = str(skill.speed) if filled else ""
	var pp_entry := projection.slot(slot)
	var pp_ratio := pp_entry.ratio() if pp_entry != null else 0.0
	var pp_fill := cell.get_node("Source14/FillClip") as Control
	pp_fill.size = Vector2(115.6 * pp_ratio, pp_fill.size.y)
	var property_icon := cell.get_node("PropertyIcon") as RocoEdgeOfficialRemoteImage
	var property: RocoEdgeCombatReadView.Property = null
	if filled:
		property = skill.property
	property_icon.visible = property != null and property.id > 0
	if property_icon.visible:
		property_icon.load_key(RocoEdgeResourceKey.property_icon(property.id))


func _apply_skill_cell_visual(slot: int, pressed := false) -> void:
	var filled := _skill_slot(slot) != null
	if _replay_client != null and _replay_skill_click_slot == slot and _replay_skill_click_phase != ReplaySkillClickPhase.IDLE and filled:
		var is_highlight := _replay_skill_click_phase == ReplaySkillClickPhase.HIGHLIGHT
		var is_pressed := _replay_skill_click_phase == ReplaySkillClickPhase.PRESSED
		if _flash_style:
			if _flash_ui != null:
				_flash_ui.set_skill_interaction(slot, is_highlight, is_pressed, true)
			return
		var replay_cell := _skill_details.get_node_or_null("SkillCell%d/ButtonContent" % slot) as Control if _skill_details != null else null
		if replay_cell != null:
			(replay_cell.get_node("Source12") as Control).visible = is_highlight
			(replay_cell.get_node("Source13") as Control).visible = is_pressed
			(replay_cell.get_node("Artwork") as Control).visible = false
		return
	var interactive := slot >= 0 and slot < _skill_slot_disabled.size() and not _skill_slot_disabled[slot]
	var down := pressed and interactive
	var highlighted := not down and _hovered_skill_slot == slot and interactive
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.set_skill_interaction(slot, highlighted, down, _skill_simulating_click(slot))
		return
	var cell := _skill_details.get_node_or_null("SkillCell%d/ButtonContent" % slot) as Control if _skill_details != null else null
	if cell == null:
		return
	(cell.get_node("Source12") as Control).visible = highlighted
	(cell.get_node("Source13") as Control).visible = down
	(cell.get_node("Artwork") as Control).visible = filled and not highlighted and not down


func _skill_anchor(slot: int) -> Control:
	if _flash_style and _flash_ui != null:
		return _flash_ui.skill_anchor(slot)
	return _skill_cards.get(slot) as Control


func _skill_cards_shown() -> bool:
	if _flash_style:
		return _skills_visible
	return _skill_details != null and _skill_details.visible


func _skill_extra_hover(slot: int, hovered: bool) -> void:
	if not combat_input_context().battle_controls(): return
	if _panel != CombatPanel.SKILLS or not _skill_cards_shown() or _result_panel.visible:
		return
	_hovered_skill_slot = slot if hovered else -1
	_apply_skill_cell_visual(slot)
	if hovered:
		_show_skill_tooltip(slot, true)
	else:
		_skill_tooltip.request_hide()


func _scroll_skill_tooltip(event: InputEvent, slot: int) -> void:
	if event is InputEventMouseMotion and (event as InputEventMouseMotion).button_mask == 0:
		if _hovered_skill_slot != slot:
			_skill_extra_hover(slot, true)
		return
	var card := _skill_anchor(slot)
	if card != null and _skill_tooltip.is_for(card) and _skill_tooltip.scroll_from(event):
		card.accept_event()


func _skill_extra_pressed(slot: int, pressed: bool) -> void:
	if _panel != CombatPanel.SKILLS or not _skill_cards_shown():
		return
	_apply_skill_cell_visual(slot, pressed)


func _escape_header_open() -> bool:
	return _client != null and not _client.has_projection_error() and _panel_navigation_open() and _content_submission_open() and _forced_replacement_known(_view_snapshot()) and _retained_panel_permission("Escape") and not _forced_switch_open and _extra_switch_escape_open()


func _extra_switch_escape_open() -> bool:
	return RocoEdgeCombatEscapeConfirmation.extra_switch_allows_escape(_client.snapshot() if _client != null else null, _display_state)


func _sync_escape_confirmation() -> void:
	_escape_confirmation.sync(_client.snapshot() if _client != null else null, _escape_header_open(), _client != null and _client.has_pending_operation(RocoEdgeRequestOperation.COMBAT_ACTION))
	if _escape_scope_captured and not _escape_scope_matches_current():
		_escape_confirmation.cancel()
		_escape_scope = null
		_escape_read = null
		_escape_scope_captured = false
	_escape_dialog.visible = _escape_confirmation.visible()


func _escape_scope_matches_current() -> bool:
	return _escape_read != null and _bound_read != null and _action_waiting_state.same_owner(_escape_read, _bound_read)


func _cancel_escape() -> void:
	if not combat_input_context().escape_confirmation(): return
	_escape_confirmation.cancel()
	_escape_dialog.visible = _escape_confirmation.visible()
	_escape_scope = null
	_escape_read = null
	_escape_scope_captured = false


func _confirm_escape() -> void:
	if not combat_input_context().escape_confirmation(): return
	if _escape_scope_captured and not _escape_scope_matches_current():
		_escape_confirmation.cancel()
		_escape_dialog.visible = false
		_escape_scope = null
		_escape_read = null
		_escape_scope_captured = false
		_render()
		return
	if _client == null or not _escape_confirmation.begin_submit(_client.snapshot(), _escape_header_open(), _client.has_pending_operation(RocoEdgeRequestOperation.COMBAT_ACTION)):
		_escape_dialog.visible = _escape_confirmation.visible()
		return
	# Source hides before dispatch. Reserve in Rust before any reentrant update.
	_escape_dialog.visible = false
	var submitted_read := _escape_read if _escape_scope_captured else _bound_read
	var scope := _escape_scope if _escape_scope_captured else (submitted_read.action_scope() if submitted_read != null else null)
	var accepted := _client.submit_escape(scope)
	_escape_confirmation.submitted(accepted)
	if accepted:
		_accept_action_submission(submitted_read)
	else:
		_error_status = "逃跑请求未提交，请检查当前战斗状态。"
		_set_status(_error_status)
	_escape_scope = null
	_escape_read = null
	_escape_scope_captured = false
	_render()


func _show_skill_cards(shown: bool) -> void:
	if not shown:
		_hovered_skill_slot = -1
		if _skill_tooltip != null:
			_skill_tooltip.visible = false
	_skills_visible = shown
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.set_skills_visible(shown)
		return
	if _skill_details != null:
		_skill_details.visible = shown
	for slot in range(4):
		if _skill_cards.has(slot):
			_skill_cards[slot].visible = shown
		for suffix: String in ["Name", "PowerCaption", "Power", "Pp"]:
			var key := "Skill%d%s" % [slot, suffix]
			var label := _labels.get(key) as Label
			if label != null:
				label.visible = shown


static func _skill_for_slot(
	skills: Array[RocoEdgeCombatReadView.Skill], slot: int
) -> RocoEdgeCombatReadView.Skill:
	for skill: RocoEdgeCombatReadView.Skill in skills:
		if skill != null and skill.slot == slot:
			return skill
	return null


func _skill_slot(slot: int) -> RocoEdgeCombatReadView.Skill:
	var no_skill: RocoEdgeCombatReadView.Skill = null
	if slot < 0 or slot >= _skill_slots.size():
		return no_skill
	return _skill_slots[slot]


func _skill_display_name(skill: RocoEdgeCombatReadView.Skill) -> String:
	if skill == null:
		return ""
	var name := skill.name.strip_edges()
	if not name.is_empty():
		return name
	return _official_catalog.skill_name(skill.skill_id) if _official_catalog != null and skill.skill_id > 0 else "技能资料未就绪"


func _skill_label(slot: int, suffix: String) -> Label:
	var binding := "Skill%d%s" % [slot, suffix]
	return _labels.get(binding) as Label


func _show_skill_tooltip(slot: int, shown: bool) -> void:
	if shown and not combat_input_context().battle_controls(): return
	if not shown or slot < 0 or slot >= 4 or _result_panel.visible:
		if _skill_tooltip != null:
			_skill_tooltip.visible = false
		return
	var card := _skill_anchor(slot)
	if card == null:
		if _skill_tooltip != null:
			_skill_tooltip.visible = false
		return
	var skill := _skill_slot(slot)
	if skill == null:
		if _skill_tooltip != null:
			_skill_tooltip.visible = false
		return
	# AttackSkillCell.getSkillTooltipText emits this line only for physical
	# and magical skills. Other values do not manufacture an "unknown" label.
	var attack_line: String = {1: "攻击类型：物理攻击\n", 2: "攻击类型：魔法攻击\n"}.get(skill.damage_type, "")
	var markup := "[color=#FF7A22]%s[/color]\n%s出招速度：%s\n%s" % [
		RocoEdgeTooltipBubble.escape(_skill_display_name(skill)), attack_line,
		str(skill.speed),
		RocoEdgeTooltipBubble.escape(RocoEdgeTooltipBubble.skill_description(skill)),
	]
	_skill_tooltip.show_tip(card, markup, 248.0, 780.0, 116.0)


func _set_status(value: String) -> void:
	if _status != null:
		_status.text = value
		_status.tooltip_text = value
		_status.visible = false
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.set_status(value)
	elif _original_hud != null:
		_original_hud.set_status(value)


func _show_round(round_number: int) -> void:
	_flash_round = round_number
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.show_round(round_number)
	elif _original_hud != null:
		_original_hud.show_round(round_number)


func _show_weather(weather: RocoEdgeCombatReadView.Weather) -> void:
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.show_weather(weather)
	elif _original_hud != null:
		_original_hud.show_weather(weather)


func _show_combat_log(book: RocoEdgeCombatLogDisplayBook) -> void:
	if _flash_style:
		if _flash_ui != null:
			_flash_ui.set_log_book(book)
	elif _original_hud != null:
		_original_hud.show_combat_log(book)


func _on_skill_card(slot: int) -> void:
	if not combat_input_context().battle_controls() or not _content_selection_open():
		return
	if slot < 0 or slot >= _skill_slot_ids.size():
		return
	var skill_id := _skill_slot_ids[slot]
	if _panel == CombatPanel.SKILLS and skill_id > 0 and not _skill_slot_disabled[slot]:
		var submitted_read := _bound_read
		var scope := submitted_read.action_scope() if submitted_read != null else null
		if _client.submit_skill(skill_id, scope):
			_accept_action_submission(submitted_read)
			_render_skills()


func _on_spirit_selected(position: int) -> void:
	if not combat_input_context().battle_controls() or not _content_selection_open() or position <= 0:
		return
	var submitted_read := _bound_read
	var scope := submitted_read.action_scope() if submitted_read != null else null
	if not _client.submit_change_spirit(position, scope):
		return
	_accept_action_submission(submitted_read)
	_pet_panel.visible = false
	_panel = CombatPanel.SKILLS
	_forced_switch_open = false
	_render()


func _confirm_ready(expected_generation: int) -> void:
	if expected_generation == _ready_generation and _ready_submitted and _client != null and _phase_kind() == RocoEdgeCombatPhase.WAITING_FRONTEND_READY:
		if not _frontend_resources_ready or not _presenter.opening_resources_ready():
			_ready_submitted = false
			_frontend_resources_ready = false
			_frontend_preparation_started = false
			_presenter.log_diagnostic("frontend_ready_blocked", {"readyGeneration": expected_generation})
			_render()
			return
		var status: int = _client.confirm_frontend_ready()
		var accepted := status == RocoEdgeRequestAdmission.STATUS_ACCEPTED
		_presenter.log_diagnostic("frontend_ready_submitted", {"readyGeneration": expected_generation, "accepted": accepted, "status": status})
		if accepted:
			_waiting_ready_capacity = false
			# Admission of the request is not confirmation of the handshake: a
			# later server failure must still consume the bounded retry budget.
			# The budget resets only when the phase leaves this ready phase.
		else:
			_ready_submitted = false
			# Only a capacity refusal is resolved by a capacity release. A
			# permission, pending or cold-host refusal must not wait for a
			# wake-up that can never arrive.
			_waiting_ready_capacity = status == RocoEdgeRequestAdmission.STATUS_CAPACITY

func _on_ready_capacity_available() -> void:
	if not _waiting_ready_capacity or _client == null or _replay_client != null: return
	if not _frontend_resources_ready or _ready_submitted or _phase_kind() != RocoEdgeCombatPhase.WAITING_FRONTEND_READY:
		_waiting_ready_capacity = false
		return
	_waiting_ready_capacity = false
	_render()


func _reset_ready_retry() -> void:
	_ready_retry_attempt = 0
	_ready_retry_exhausted = false
	if _ready_retry_timer != null: _ready_retry_timer.stop()


## A failed COMBAT_READY leaves `_ready_submitted` false; without a gate the
## client's `changed` emission would resubmit on the same frame and repeat
## forever on a persistent failure. Retry with bounded backoff and then keep
## the authored error until the phase changes or a new opening starts.
func _schedule_ready_retry() -> void:
	if _ready_retry_pending or not is_inside_tree():
		return
	if _client == null or _replay_client != null:
		return
	if _phase_kind() != RocoEdgeCombatPhase.WAITING_FRONTEND_READY or not _frontend_resources_ready:
		return
	if _ready_retry_attempt >= READY_RETRY_DELAYS_SEC.size():
		# The immediate changed/render after this failure must not re-enter the
		# handshake. Only a phase change or a fresh opening clears this latch.
		_ready_retry_exhausted = true
		return
	var delay: float = READY_RETRY_DELAYS_SEC[_ready_retry_attempt]
	_ready_retry_attempt += 1
	_ready_retry_generation = _ready_generation
	_ready_retry_timer.start(delay)


func _retry_ready() -> void:
	if not is_inside_tree() or _ready_retry_generation != _ready_generation:
		return
	if _phase_kind() != RocoEdgeCombatPhase.WAITING_FRONTEND_READY or not _frontend_resources_ready or _ready_submitted:
		return
	_render()

func _begin_opening_generation() -> void:
	_ready_generation += 1
	_frontend_preparation_started = false
	_frontend_resources_ready = false
	_ready_submitted = false
	_waiting_ready_capacity = false
	_reset_ready_retry()
	_opening_assets_ready_serial = -1
	_playing_opening_wait_serial = -1
	_playing_opening_wait_started_msec = 0
	_pk_wait_overtimed = false
	_clear_opening_preparation_error()


func _clear_opening_preparation_error() -> void:
	_loading_error_message = ""
	_error_status = ""


func _opening_preparation_is_current(expected_generation: int, expected_scope: RocoEdgeCombatActionScope) -> bool:
	if expected_generation != _ready_generation or _client == null or _phase_kind() != RocoEdgeCombatPhase.WAITING_FRONTEND_READY:
		return false
	var current := _client.snapshot()
	if current == null:
		return false
	var current_scope := current.action_scope()
	if expected_scope == null:
		return current_scope == null
	return current_scope != null and current_scope.same_content(expected_scope)


func _opening_preparation_failed(error: String, expected_generation: int, expected_scope: RocoEdgeCombatActionScope) -> void:
	if not _opening_preparation_is_current(expected_generation, expected_scope):
		return
	_frontend_resources_ready = false
	_ready_submitted = false
	_waiting_ready_capacity = false
	_reset_ready_retry()
	_presenter.log_diagnostic("frontend_opening_resources_failed", {"message": error}, RocoEdgeRuntimeLogLevel.WARN)
	_loading_error_message = "开场资源加载失败，暂时无法开始战斗。" if error.strip_edges().is_empty() else "开场资源加载失败：%s。暂时无法开始战斗。" % error.strip_edges()
	_error_status = _loading_error_message
	_set_status(_error_status)
	if _loading.visible:
		_loading.show_status_message(_loading_error_message)


func _prepare_frontend(
	preparation: RocoEdgeCombatOpeningPreparation,
	expected_generation: int,
	expected_scope: RocoEdgeCombatActionScope
) -> void:
	if not _opening_preparation_is_current(expected_generation, expected_scope): return
	var error := await _presenter.prepare_opening(preparation.actors(), preparation.shared_resources(), preparation.source_lookahead())
	if not _opening_preparation_is_current(expected_generation, expected_scope): return
	if not error.is_empty():
		_opening_preparation_failed(error, expected_generation, expected_scope)
		return
	if not _presenter.opening_resources_ready():
		_opening_preparation_failed("开场资源尚未就绪。", expected_generation, expected_scope)
		return
	_frontend_resources_ready = true
	_render()


func _on_request_failed(operation: int, _code: String, message: String, retryable: bool) -> void:
	var has_submission_receipt := operation == RocoEdgeRequestOperation.COMBAT_ACTION and _action_failure_signal_seen
	if operation == RocoEdgeRequestOperation.COMBAT_ACTION:
		_action_failure_signal_seen = false
	var current := _client.snapshot() if _client != null else null
	var status: RocoEdgeCombatStatusSnapshot = current.status() if current != null else null
	var phase := str(status.phase().name()) if status != null else "unavailable"
	var round_text := str(status.round()) if status != null else "unavailable"
	var serial := _presenter.display_serial()
	var operation_name := RocoEdgeRequestOperation.operation_name(operation)
	_diagnostics.changed(RocoEdgeCombatDiagnostics.Slot.REQUEST, "%s/%s/%s/%d/%s/%s" % [operation_name, _code, phase, serial, round_text, message], RocoEdgeRuntimeLogLevel.WARN,
		"request_failed", "operation=%s code=%s phase=%s round=%s displaySerial=%d reason=%s" % [operation_name, _code, phase, round_text, serial, message])
	if operation == RocoEdgeRequestOperation.COMBAT_ACTION:
		_escape_confirmation.submission_failed()
		if has_submission_receipt:
			return
	if operation == RocoEdgeRequestOperation.COMBAT_READY:
		_ready_submitted = false
		if _phase_kind() != RocoEdgeCombatPhase.WAITING_FRONTEND_READY:
			# The session already moved past WAITING_FRONTEND_READY (for example
			# via the Rust fallback confirmation while the UI thread was frozen);
			# ignore the stale reply instead of painting an error on an active battle.
			_reset_ready_retry()
			return
	_error_status = "%s：%s" % [RocoEdgeRequestOperation.operation_name(operation), message]
	_set_status(_error_status)
	if _loading.visible:
		_loading_error_message = message
		_loading.show_status_message(message)
	if operation == RocoEdgeRequestOperation.COMBAT_READY:
		if retryable:
			_schedule_ready_retry()
		else:
			# A permanent refusal keeps the authored error instead of spending
			# the bounded budget on a request that cannot succeed.
			_reset_ready_retry()
			_ready_retry_exhausted = true


func _on_action_submission_failed(ticket: RocoEdgeCombatActionSubmissionTicket, code: String, message: String) -> void:
	_action_failure_signal_seen = true
	_escape_confirmation.submission_failed()
	var transition := _action_waiting_state.submission_failed(ticket)
	if transition == RocoEdgeCombatActionWaitingState.CLEARED:
		_apply_action_waiting_transition(transition)
		_error_status = "combat_action：%s" % message
		_set_status(_error_status)
		_diagnostics.changed(RocoEdgeCombatDiagnostics.Slot.FAILURE, code, RocoEdgeRuntimeLogLevel.WARN,
			"action_submission_failed", "ticketEpoch=%s reason=%s" % [ticket.epoch(), message])


func _on_action_rejected(rejection: RocoEdgeCombatActionRejection) -> void:
	if _client == null or _replay_client != null: return
	if not _action_error_prompt.open(rejection, _client.snapshot(), is_visible_in_tree()): return
	_escape_confirmation.submission_failed()
	if _action_ticket != null:
		var transition := _action_waiting_state.action_rejected(_action_ticket, rejection)
		if transition == RocoEdgeCombatActionWaitingState.CLEARED:
			_apply_action_waiting_transition(transition)
	_render()


func _sync_action_error() -> void:
	_action_error_prompt.sync(_client.snapshot() if _client != null and _replay_client == null else null, is_visible_in_tree())
	if _action_error_prompt.visible():
		if not _action_error_dialog.visible: _action_error_dialog.open_message("", _action_error_prompt.message())
	else:
		_action_error_dialog.close()


func _close_action_error() -> void:
	_action_error_prompt.close()
	_render()


func _on_display_state_changed(state: RocoEdgeCombatPlaybackSnapshot) -> void:
	if state != null and (_client != null or _replay_client != null):
		var presentation := _current_presentation()
		var cancelled := state.status().kind() == RocoEdgeCombatPlaybackStatus.CANCELLED
		if not cancelled and (presentation == null or state.serial() != presentation.serial()): return
		_retain_cancelled_display = cancelled
		if _display_state != null and state.serial() == _display_state.serial() and state.session_id() == _display_state.session_id() and state.revision() < _display_state.revision(): return
	_display_state = state
	if state == null: _retain_cancelled_display = false
	if (_client != null or _replay_client != null) and is_inside_tree():
		_render()

func _on_presentation_failed(serial: int, message: String) -> void:
	if _replay_client != null:
		_replay_client.fail_presentation(serial, message)
		return
	if _client == null: return
	if _client.presentation_serial() != serial: return
	# Recovery already supplied the accepted endpoint. Dropping it here would
	# restore the plan's initial field while its failure receipt is in flight.
	var terminal := _display_state != null and _display_state.serial() == serial and _display_state.status().kind() in [RocoEdgeCombatPlaybackStatus.COMPLETE, RocoEdgeCombatPlaybackStatus.FAILED]
	if not terminal: _display_state = null
	_client.fail_presentation(serial, message)

func _on_presentation_recovered(serial: int, message: String) -> void:
	var snapshot := _presenter.playback_snapshot()
	if snapshot == null or snapshot.serial() != serial or snapshot.status().kind() != RocoEdgeCombatPlaybackStatus.RECOVERED: return
	if _replay_client != null:
		_replay_client.recover_presentation(serial, snapshot, message)
	elif _client != null and _client.presentation_serial() == serial:
		# The live coordinator records failure and releases its presentation gate;
		# only the recovered endpoint's real draw made that release eligible.
		_client.fail_presentation(serial, message)

func _on_visual_failed(message: String) -> void:
	_error_status = message
	_render()


func _view_snapshot() -> RocoEdgeCombatReadView:
	if _replay_client != null:
		return _view_for_replay(_replay_client.snapshot())
	var current := _client.snapshot() if _client != null else null
	return _view_for_read(current)

func _phase_kind() -> int:
	var current := _client.snapshot() if _client != null else null
	return current.status().phase().kind() if current != null else RocoEdgeCombatPhase.IDLE


func _view_for_read(snapshot: RocoEdgeCombatReadSnapshot) -> RocoEdgeCombatReadView:
	# Immutable DTO identity stays stable across media receipts. Only a new
	# authoritative read rebuilds this typed display projection.
	if snapshot != _bound_read:
		_bound_read = snapshot
		_diagnose_read(snapshot)
		_warm_submitted_action(snapshot)
		_bound_view = RocoEdgeCombatReadView.from_read(snapshot)
	return _bound_view


func _warm_submitted_action(snapshot: RocoEdgeCombatReadSnapshot) -> void:
	if snapshot == null: return
	var submitted := snapshot.submitted_action_resources()
	if submitted == null: return
	var scope_key := str(submitted.action_scope().key())
	if scope_key == _warmed_submitted_scope: return
	_warmed_submitted_scope = scope_key
	_presenter.warm_submitted_action(submitted)


func _view_for_replay(frame: RocoEdgeReplayStageView) -> RocoEdgeCombatReadView:
	if frame != _bound_replay_frame:
		_bound_replay_frame = frame
		_bound_replay_view = RocoEdgeCombatReadView.from_replay(frame)
	return _bound_replay_view


func _diagnose_read(snapshot: RocoEdgeCombatReadSnapshot) -> void:
	if snapshot == null:
		_diagnostics.changed(RocoEdgeCombatDiagnostics.Slot.READ, "cleared", RocoEdgeRuntimeLogLevel.INFO, "read_cleared", "displaySerial=%d" % _presenter.display_serial())
		return
	var status := snapshot.status()
	var presentation := status.presentation()
	var serial := presentation.serial() if presentation != null else -1
	var phase := status.phase().kind()
	var signature := "%d/%d/%s/%d" % [phase, status.round(), status.can_submit_action(), serial]
	_diagnostics.changed(RocoEdgeCombatDiagnostics.Slot.READ, signature,
		RocoEdgeRuntimeLogLevel.INFO if phase in [RocoEdgeCombatPhase.FINISHED, RocoEdgeCombatPhase.ABORTED] else RocoEdgeRuntimeLogLevel.DEBUG,
		"read_state", "phase=%s round=%d decisionOpen=%s readSerial=%d displaySerial=%d desktop=%s replay=%s" % [str(status.phase().name()), status.round(), status.can_submit_action(), serial, _presenter.display_serial(), _uses_desktop_inspector(), _replay_client != null])
