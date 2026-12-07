extends RocoEdgeGameRuntimeContract

## The game-side composition module: battle, bag, storage, recordings, the
## desktop inspector and the floating tools. The persistent root mounts it during
## startup through the authored `Runtime/GameRuntimeSlot` (inside the boot
## splash); the battle, bag, storage and recording views stay behind login-safe
## ports, so mounting the module does not compile their scripts either.
##
## Ownership: the persistent login root owns the runtime host, catalog, shell,
## dialogs, log/toast, deferred-image observer, input gate and window title. This
## module owns only the game views and the surface state that switches them.

const DESKTOP_INSPECTOR_PATH := NodePath("../../../DesktopInspectorOverlay/DesktopInspectorSlot/DesktopCombatInspector")
## Bounded idle window for preparing the entry cover's deferred art. A late
## upload must not hold the invisible cover over HOME; a real entry also ends it.
const BATTLE_ENTRY_COVER_WARM_DEADLINE_MSEC := 4000


var _bound := false
var _context: RocoEdgeGameRuntimeContext = null
var _host: RocoEdgeRuntimeHost = null
var _catalog: RocoEdgeOfficialCatalog = null
var _shell: RocoEdgeOfficialShell = null
var _workspace: RocoEdgeDesktopWorkspace = null
var _navigation: RocoEdgeSessionNavigationDialog = null
var _log: RocoEdgeRuntimeLogPanel = null
var _toast: RocoEdgeToolNotification = null
var _deferred: RocoEdgeDeferredUiImages = null
var _gate: RocoEdgeInputGate = null
var _slots: RocoEdgeGameViewSlots = null
var _combat: RocoEdgeCombatClient = null
var _replay: RocoEdgeReplayClient = null

var _combat_stage: RocoEdgeCombatStagePort = null
var _bag: RocoEdgeOfficialBagPort = null
var _storage: RocoEdgeOfficialStoragePort = null
var _recordings: RocoEdgeRecordingPanelPort = null
var _inspector: RocoEdgeDesktopCombatInspector = null
var _quick_actions: RocoEdgeQuickActions = null

var _stage_is_replay := false
var _surface_syncing := false
var _quitting := false
var _battle_warm_requested := false
var _battle_entry_cover_shown := false
var _battle_entry_cover_presented := false
var _battle_entry_pending := false
var _battle_entry_cover_warming := false
var _battle_entry_warm_epoch := 0
var _pet_routes: RocoEdgeGamePetRoutes = null
var _shown_surface := -1
## One-shot intent for `show_shell_home()`; consumed by the next surface pass.
var _leave_battle_for_shell := false
var _maintenance_combat_view := false
var _mobile_dark_appearance := false
var _inspector_load: RocoEdgeGameInspectorLoad = null
var _priority_context: Array[Control] = []
var _shortcut_settings: RocoEdgeControlSettingsPanel = null

var _combat_binding := RocoEdgeHostBinding.new()
var _battle_binding := RocoEdgeHostBinding.new()
var _bag_binding := RocoEdgeHostBinding.new()
var _storage_binding := RocoEdgeHostBinding.new()
var _recordings_binding := RocoEdgeHostBinding.new()
var _inspector_binding := RocoEdgeHostBinding.new()
var _tools_binding := RocoEdgeHostBinding.new()

@onready var _inspector_timer: Timer = $DesktopInspectorLoadTimer
@onready var _battle_warm_timer: Timer = $BattleWarmTimer
@onready var _battle_entry_cover: Control = $BattleEntryCover
@onready var _battle_entry_cover_slot: RocoEdgeViewSlot = $BattleEntryCover/View


func _ready() -> void:
	_battle_warm_timer.timeout.connect(_warm_battle_scene)


func _exit_tree() -> void:
	unbind()


func bind(context: RocoEdgeGameRuntimeContext) -> void:
	if _bound and _context == context:
		return
	if _bound:
		unbind()
	_battle_warm_requested = false
	if is_instance_valid(_battle_warm_timer):
		_battle_warm_timer.stop()
	_context = context
	_host = context.services.host
	_catalog = context.services.catalog
	_shell = context.services.shell
	_workspace = context.services.workspace
	_navigation = context.services.session_navigation
	_log = context.services.log_panel
	_toast = context.services.toast
	_deferred = context.services.deferred_images
	_gate = context.services.input_gate
	_slots = context.slots
	_combat = context.clients.combat as RocoEdgeCombatClient
	_replay = context.clients.replay as RocoEdgeReplayClient
	_bound = true
	_ensure_pet_routes()
	_combat.bind(_host)
	_replay.bind(_host)
	_combat_binding.connect_to(_combat, &"changed", _sync_surface)
	_combat_binding.connect_to(_replay, &"changed", _sync_surface)
	_combat_binding.connect_to(_host, &"quick_actions_changed", _sync_surface, CONNECT_DEFERRED)
	_inspector_binding.connect_to(_workspace, &"layout_changed", _sync_stage_canvas)
	_start_desktop_inspector_load()
	if _workspace != null and not _workspace.uses_desktop():
		ensure_quick_actions()
	_sync_surface()


func unbind() -> void:
	if not _bound:
		return
	_bound = false
	_combat_binding.disconnect_all()
	_battle_binding.disconnect_all()
	_bag_binding.disconnect_all()
	_storage_binding.disconnect_all()
	_recordings_binding.disconnect_all()
	_inspector_binding.disconnect_all()
	_tools_binding.disconnect_all()
	if _navigation != null:
		_navigation.bind_game_view(null)
	if _recordings != null and is_instance_valid(_recordings):
		_deferred.detach_subtree(_recordings)
		_recordings.unbind()
	if _storage != null and is_instance_valid(_storage):
		_deferred.detach_subtree(_storage)
		_storage.suspend()
		_storage.unbind()
	if _bag != null and is_instance_valid(_bag):
		_deferred.detach_subtree(_bag)
		_bag.suspend()
		_bag.unbind()
	if _inspector != null and is_instance_valid(_inspector):
		_inspector.clear()
		_inspector.bind(null)
		_deferred.detach_subtree(_inspector)
		_workspace.clear_stage_rect_source()
	if _combat_stage != null and is_instance_valid(_combat_stage):
		_deferred.detach_subtree(_combat_stage)
		_combat_stage.attach_deferred_ui(null)
		_combat_stage.unbind()
	_slots.recordings.unmount()
	_slots.bag.unmount()
	_slots.storage.unmount()
	_slots.battle.unmount()
	_slots.inspector.unmount()
	_finish_battle_entry_artwork_warm()
	_hide_battle_entry_cover()
	_battle_entry_cover_slot.unmount()
	if _combat != null:
		_combat.unbind()
	if _replay != null:
		_replay.bind(null)
	_combat_stage = null
	_bag = null
	_storage = null
	_recordings = null
	_inspector = null
	_quick_actions = null
	_priority_context = []
	_shown_surface = -1
	_leave_battle_for_shell = false
	if _pet_routes != null:
		_pet_routes.reset()
	_stage_is_replay = false
	_maintenance_combat_view = false
	if _inspector_load != null:
		_inspector_load.drain()
	_context = null
	_host = null
	_catalog = null
	_shell = null
	_workspace = null
	_navigation = null
	_log = null
	_toast = null
	_deferred = null
	_gate = null
	_slots = null
	_combat = null
	_replay = null


func sync_surface(already_open := false) -> void:
	_sync_surface(already_open)


func handoff_stage(replay_visible: bool) -> void:
	_handoff_stage(replay_visible)


func shown_surface() -> int:
	return _shown_surface


func set_shown_surface(surface: int) -> void:
	_shown_surface = surface


func stage_is_replay() -> bool:
	return _stage_is_replay


func set_stage_is_replay(replay: bool) -> void:
	_stage_is_replay = replay


func active_pet_page() -> int:
	return _pet_routes.active_page() if _pet_routes != null else PetPage.NONE


func set_active_pet_page(page: int) -> void:
	_ensure_pet_routes().set_active_page(page)


func _ensure_pet_routes() -> RocoEdgeGamePetRoutes:
	if _pet_routes == null:
		_pet_routes = RocoEdgeGamePetRoutes.new(
			Callable(self, "ensure_official_bag"),
			Callable(self, "ensure_official_storage"),
			Callable(self, "_resume_shell_after_pet_page"),
			Callable(self, "_sync_surface"),
			Callable(self, "_retry_deferred_images"),
			Callable(self, "_combat_active"),
			Callable(self, "_set_bag_slot_visible"),
			Callable(self, "_set_storage_slot_visible")
		)
	return _pet_routes


func is_bound() -> bool:
	return _bound


func ensure_desktop_inspector() -> Node:
	if _inspector != null and is_instance_valid(_inspector):
		return _inspector
	if _workspace == null:
		return null
	_slots.inspector.ensure_mounted(_prepare_inspector)
	_inspector = _slots.inspector.view() as RocoEdgeDesktopCombatInspector
	if _inspector == null:
		push_error("Desktop inspector failed to mount")
		return null
	_deferred.attach_subtree(_inspector)
	_inspector.bind(_host)
	_inspector.set_catalog(_catalog)
	_inspector.set_navigation_dialog(_navigation)
	_inspector_binding.connect_to(_inspector, &"settings_visibility_changed", _sync_overlay_input)
	_inspector_binding.connect_to(_inspector, &"feedback_changed", _toast.show_message)
	_inspector_binding.connect_to(_inspector, &"appearance_changed", _on_inspector_appearance_changed)
	_workspace.set_stage_rect_source(_inspector)
	_workspace.set_dark_appearance(_inspector.dark_appearance())
	# The floater may already own the shared dark state; seed the inspector from
	# it so the workspace and both tool surfaces agree.
	if _quick_actions != null and is_instance_valid(_quick_actions) and _quick_actions.uses_mobile_surface():
		_inspector.set_dark_appearance(_quick_actions.mobile_dark())
	# Desktop owns the inspector's inline tools; on mobile the floating window is
	# the single quick-actions owner and the inline toolbar stays hidden.
	if _workspace.uses_desktop():
		_quick_actions = _inspector.quick_actions()
		_wire_quick_actions_owner(_quick_actions)
		_quick_actions.set_secondary_capture_panel(_inspector.shortcut_settings())
	_refresh_input_context()
	_sync_overlay_input(false)
	_sync_desktop_input()
	return _inspector


func desktop_inspector() -> Node:
	return _inspector if _inspector != null and is_instance_valid(_inspector) else null


func ensure_combat_stage() -> Node:
	if _combat_stage != null and is_instance_valid(_combat_stage):
		return _combat_stage
	# The persistent inspector exists on both presentations, so the battle always
	# resolves its stage rect from the mounted workspace.
	ensure_desktop_inspector()
	_battle_warm_timer.stop()
	var mounted := _slots.battle.ensure_mounted(_prepare_combat_stage) as RocoEdgeCombatStagePort
	if mounted == null:
		return null
	_combat_stage = mounted
	# The cover painted this entry's settled loading page before the mount, so the
	# stage must not replay the authored intro from frame 0 behind it.
	if _battle_entry_cover_presented:
		_battle_entry_cover_presented = false
		_combat_stage.prime_loading_screen()
	if _stage_is_replay:
		_combat_stage.bind_replay(_host, _replay)
	elif not _maintenance_combat_view:
		_combat_stage.bind(_host, _combat, _catalog)
	_combat_stage.set_mobile_dark_appearance(_mobile_dark_appearance)
	if _navigation != null:
		_navigation.bind_game_view(_combat_stage)
	if _recordings != null and is_instance_valid(_recordings):
		_recordings.bind_stage_view(_combat_stage)
	_battle_binding.disconnect_all()
	_battle_binding.connect_to(_combat_stage, &"result_dismissed", _sync_surface)
	_battle_binding.connect_to(_combat_stage, &"battle_view_painted", _hide_battle_entry_cover)
	# The stage retires the waiting screen; the toast survives the return to the shell.
	_battle_binding.connect_to(_combat_stage, &"pk_wait_overtimed", _toast.show_message)
	_deferred.attach_subtree(_combat_stage)
	_combat_stage.attach_deferred_ui(_deferred)
	_refresh_input_context()
	_sync_overlay_input(false)
	return _combat_stage


func ensure_official_bag() -> Node:
	if _bag != null and is_instance_valid(_bag):
		return _bag
	var mounted := _slots.bag.ensure_mounted(_prepare_hidden_control) as RocoEdgeOfficialBagPort
	if mounted == null:
		return null
	_bag = mounted
	_bag.bind(_host, _catalog, _deferred)
	_bag_binding.disconnect_all()
	_bag_binding.connect_to(_bag, &"close_requested", _close_official_bag)
	_bag_binding.connect_to(_bag, &"storage_requested", _open_official_storage)
	_deferred.attach_subtree(_bag)
	_refresh_input_context()
	return _bag


func ensure_official_storage() -> Node:
	if _storage != null and is_instance_valid(_storage):
		return _storage
	var mounted := _slots.storage.ensure_mounted(_prepare_hidden_control) as RocoEdgeOfficialStoragePort
	if mounted == null:
		return null
	_storage = mounted
	_storage.bind(RocoEdgeStorageHostAdapter.new(_host), _catalog)
	_storage_binding.disconnect_all()
	_storage_binding.connect_to(_storage, &"closed", _on_official_storage_closed)
	_deferred.attach_subtree(_storage)
	_refresh_input_context()
	return _storage


func ensure_recordings() -> Node:
	if _recordings != null and is_instance_valid(_recordings):
		return _recordings
	var mounted := _slots.recordings.ensure_mounted() as RocoEdgeRecordingPanelPort
	if mounted == null:
		return null
	_recordings = mounted
	_slots.recordings.visible = true
	_recordings.bind(_host, _replay)
	if _combat_stage != null and is_instance_valid(_combat_stage):
		_recordings.bind_stage_view(_combat_stage)
	_recordings_binding.disconnect_all()
	_recordings_binding.connect_to(_recordings, &"visibility_changed", _sync_recordings_input)
	_recordings_binding.connect_to(_recordings.get_node("Window"), &"visibility_changed", _sync_recordings_input)
	_deferred.attach_subtree(_recordings)
	_refresh_input_context()
	return _recordings


func ensure_quick_actions() -> Node:
	if _quick_actions != null and is_instance_valid(_quick_actions):
		return _quick_actions
	if _slots.quick_actions == null:
		return null
	_slots.quick_actions.ensure_mounted(_prepare_quick_actions)
	_quick_actions = _slots.quick_actions.view() as RocoEdgeQuickActions
	if _quick_actions == null:
		push_error("Quick actions failed to mount")
		return null
	_quick_actions.bind(RocoEdgeQuickActionsPorts.of(_host))
	_quick_actions.set_catalog(_catalog)
	_quick_actions.set_navigation_dialog(_navigation)
	# The mobile floater has no inspector-owned secondary capture panel.
	_quick_actions.set_secondary_capture_panel(null)
	# The inspector may have mounted first and restored the shared dark state.
	if _inspector != null and is_instance_valid(_inspector):
		_quick_actions.set_mobile_appearance(_inspector.dark_appearance())
	_wire_quick_actions_owner(_quick_actions)
	_refresh_input_context()
	_sync_overlay_input(false)
	_sync_surface()
	return _quick_actions


func unmount_idle_views() -> void:
	if _bag != null and _shown_surface != Surface.BAG and active_pet_page() != PetPage.STORAGE_FROM_BAG:
		_unmount_official_bag()
	if _storage != null and _shown_surface != Surface.STORAGE:
		_unmount_official_storage()
	if _recordings != null and not _recordings.is_open() and not _replay.is_active():
		_unmount_recordings()
	if _combat_stage != null and _shown_surface not in [Surface.COMBAT, Surface.REPLAY] and not _combat.is_active() and not _combat.has_pending_terminal_presentation() and not _combat_stage.has_pending_result() and not _replay.is_active():
		_unmount_combat_stage()


func cancel_quick_interaction() -> void:
	if _quick_actions != null and is_instance_valid(_quick_actions):
		_quick_actions.cancel_interaction()


func on_shell_page_changed() -> void:
	if not _bound:
		return
	_deferred.retry_failed()
	cancel_quick_interaction()
	if not _workspace.uses_desktop():
		ensure_quick_actions()


func on_account_state_changed() -> void:
	if not _bound:
		return
	# The shell is one press away from a battle or replay once a session reaches
	# the server. Load the heavy battle scene after a short stay on HOME and keep
	# it for the first mount. The startup compile graph stays clean: the login
	# process never parses this view's scripts. The load is deliberately
	# synchronous rather than a threaded prefetch — a threaded parse of this
	# script graph leaks GDScript instances at exit in this engine build
	# (ISSUE-239), while a synchronous load is clean.
	if _host.account_session_online() and not _battle_warm_requested:
		_battle_warm_requested = true
		_battle_warm_timer.start()
	if active_pet_page() != PetPage.NONE and not _host.account_session_online() and not _host.account_session_disconnected():
		_ensure_pet_routes().reset()
	_sync_surface()
	if not _host.account_session_online() and not _host.account_session_disconnected():
		# The desktop perspective may retain a finished battle for review, but an
		# ended account session must not carry those facts into the next account.
		if _inspector != null and is_instance_valid(_inspector):
			_inspector.clear()
		unmount_idle_views()


func on_host_state_changed(phase: int) -> void:
	if not _bound:
		return
	if phase in [
		RocoEdgeHostPhase.STOPPING, RocoEdgeHostPhase.STOPPED,
		RocoEdgeHostPhase.BOOTSTRAP_FAILED, RocoEdgeHostPhase.SHUTDOWN_FAILED,
	]:
		_ensure_pet_routes().reset()
		_sync_surface()


func on_application_paused() -> void:
	if _bound:
		unmount_idle_views()


## The window is closing: the host publishes STOPPING while the tree is still
## alive, and its clients forward that phase change. Rebuilding the shell or the
## game surface then asks a stopping host for definitions and posts misleading
## "official data not loaded" failures for a screen that is about to die. Only
## teardown-owned cleanup (route resets, view retirement) still runs.
func begin_quit() -> void:
	_quitting = true
	_battle_warm_timer.stop()
	cancel_quick_interaction()
	if _inspector != null and is_instance_valid(_inspector):
		_inspector.clear_interaction()


func set_overlay_input_blocked(blocked: bool) -> void:
	if _combat_stage != null and is_instance_valid(_combat_stage):
		_combat_stage.set_overlay_input_blocked(blocked)


func set_desktop_input_blocked(blocked: bool) -> void:
	if _inspector != null and is_instance_valid(_inspector):
		_inspector.set_input_blocked(blocked)


func append_input_blockers(gate: RocoEdgeInputGate) -> void:
	if not _bound:
		return
	gate.add("recordings", RocoEdgeInputGate.Scope.BOTH, Callable(self, "_recordings_blocks_input"))
	if _inspector != null and is_instance_valid(_inspector):
		gate.add("settings", RocoEdgeInputGate.Scope.OVERLAY, Callable(_inspector, "settings_blocks_input"))
	if _quick_actions != null and is_instance_valid(_quick_actions):
		gate.add("quick_actions", RocoEdgeInputGate.Scope.OVERLAY, Callable(_quick_actions, "blocks_input"))
		gate.add("desktop_quick_actions", RocoEdgeInputGate.Scope.DESKTOP, Callable(self, "_desktop_quick_actions_blocked"))


func append_priority_controls(priorities: Array[Control]) -> void:
	if not _bound:
		return
	if _bag != null and is_instance_valid(_bag):
		priorities.append_array(_bag.quick_actions_priority_controls())
	if _storage != null and is_instance_valid(_storage):
		priorities.append_array(_storage.quick_actions_priority_controls())
	if _combat_stage != null and is_instance_valid(_combat_stage):
		priorities.append_array(_combat_stage.quick_actions_priority_controls())
	# The replay window outranks the floating tools like any other modal does.
	if _recordings != null and is_instance_valid(_recordings):
		priorities.append(_recordings.get_node("Window") as Control)


func set_priority_context(priorities: Array[Control], shortcut_settings: RocoEdgeControlSettingsPanel) -> void:
	_priority_context = priorities
	_shortcut_settings = shortcut_settings
	if _quick_actions != null and is_instance_valid(_quick_actions):
		_quick_actions.set_input_context(priorities, shortcut_settings)


func back() -> bool:
	if _quick_actions != null and is_instance_valid(_quick_actions) and _quick_actions.back():
		return true
	if _inspector != null and is_instance_valid(_inspector) and _inspector.tooltip_is_open():
		_inspector.clear_interaction()
		return true
	if _inspector != null and is_instance_valid(_inspector) and _inspector.settings_is_open():
		_inspector.close_settings()
		return true
	if _recordings != null and is_instance_valid(_recordings) and _recordings.back():
		return true
	if _storage != null and is_instance_valid(_storage) and _storage.back():
		return true
	if _bag != null and is_instance_valid(_bag) and _bag.back():
		return true
	if _combat_stage != null and is_instance_valid(_combat_stage) and _combat_stage.back():
		return true
	return false


func request_bag() -> void:
	if not _bound:
		return
	_ensure_pet_routes().request_bag()


func request_storage() -> void:
	if not _bound:
		return
	_ensure_pet_routes().request_storage()


func request_recordings() -> void:
	if not _bound or _combat.is_active():
		return
	var panel := ensure_recordings()
	if panel != null:
		_recordings.open()


func request_local_recordings() -> void:
	if not _bound or _combat.is_active():
		return
	var panel := ensure_recordings()
	if panel != null:
		_recordings.open_local()


## The session-loss notice returns a signed-in player to the main interface even
## though the server is gone. A retained disconnected battle is presentation
## state, not a reason to block HOME: reset the pet routes and let one surface
## pass leave the battle. An online battle is still protected by the plan.
func show_shell_home() -> void:
	if not _bound:
		return
	_ensure_pet_routes().reset()
	_leave_battle_for_shell = true
	_sync_surface()
	_leave_battle_for_shell = false


func request_recording(id: String) -> void:
	if not _bound or _combat.is_active():
		return
	var panel := ensure_recordings()
	if panel != null:
		_recordings.open_recording(id)


func is_shell_surface() -> bool:
	return _shown_surface in [-1, Surface.SHELL]


func combat_stage() -> Node:
	return _combat_stage if _combat_stage != null and is_instance_valid(_combat_stage) else null


func official_bag() -> Node:
	return _bag if _bag != null and is_instance_valid(_bag) else null


func official_storage() -> Node:
	return _storage if _storage != null and is_instance_valid(_storage) else null


func recordings() -> Node:
	return _recordings if _recordings != null and is_instance_valid(_recordings) else null


func quick_actions() -> Node:
	return _quick_actions if _quick_actions != null and is_instance_valid(_quick_actions) else null


func _prepare_inspector(node: Node) -> void:
	var inspector := node as RocoEdgeDesktopCombatInspector
	if inspector == null:
		return
	inspector.persistent_regions = true
	inspector.visible = false
	if _workspace != null:
		inspector.set_presentation(_workspace.inspector_presentation)


func _prepare_quick_actions(node: Node) -> void:
	var control := node as Control
	if control != null:
		control.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _prepare_combat_stage(node: Node) -> void:
	var stage := node as RocoEdgeCombatStagePort
	if stage == null: return
	stage.visible = false
	# The battle resolves this path during `_ready`, so the inspector must exist
	# before the mount; entering a battle is the explicit demand.
	ensure_desktop_inspector()
	stage.desktop_inspector_path = DESKTOP_INSPECTOR_PATH
	stage.inspector_presentation = _workspace.inspector_presentation


func _prepare_hidden_control(node: Node) -> void:
	var control := node as Control
	if control != null:
		control.visible = false


func _wire_quick_actions_owner(tools: RocoEdgeQuickActions) -> void:
	_tools_binding.disconnect_all()
	if tools == null:
		return
	_tools_binding.connect_to(tools, &"input_blocked_changed", _sync_overlay_input)
	_tools_binding.connect_to(tools, &"runtime_logs_requested", _log.open)
	_tools_binding.connect_to(tools, &"local_replay_requested", request_local_recordings)
	_tools_binding.connect_to(tools, &"appearance_changed", _on_mobile_appearance_changed)
	# The inspector is the desktop feedback source (its inline tools forward into
	# it). Only the floating mobile window owns its own feedback signal.
	if not tools.dashboard:
		_tools_binding.connect_to(tools, &"feedback_changed", _toast.show_message)
	if tools.uses_mobile_surface():
		_tools_binding.connect_to(tools, &"settings_requested", _open_inspector_settings)
		_tools_binding.connect_to(tools, &"open_requested", _close_inspector_settings_for_tools)


## The floating window's Settings entry opens the standalone SettingsModal window
## instead of swapping into the perspective region; the floating window closes
## first so the two surfaces never stack.
func _open_inspector_settings() -> void:
	if _quick_actions != null and is_instance_valid(_quick_actions):
		_quick_actions.close(false)
	var inspector := ensure_desktop_inspector() as RocoEdgeDesktopCombatInspector
	if inspector != null and is_instance_valid(inspector):
		inspector.open_settings_page(RocoEdgeDesktopCombatInspector.SettingsPage.PREFERENCES)


func _close_inspector_settings_for_tools() -> void:
	if _inspector != null and is_instance_valid(_inspector) and _inspector.settings_is_open():
		_inspector.close_settings()


func _on_mobile_appearance_changed(dark: bool) -> void:
	_mobile_dark_appearance = dark
	if _combat_stage != null and is_instance_valid(_combat_stage):
		_combat_stage.set_mobile_dark_appearance(dark)
	# Phone chrome shares one dark state with the inspector; desktop keeps its
	# inline presentation independent from any floating window.
	if _inspector != null and is_instance_valid(_inspector) and _workspace != null and not _workspace.uses_desktop():
		_inspector.set_dark_appearance(dark)


func _on_inspector_appearance_changed(dark: bool) -> void:
	_mobile_dark_appearance = dark
	if _combat_stage != null and is_instance_valid(_combat_stage):
		_combat_stage.set_mobile_dark_appearance(dark)
	if _quick_actions != null and is_instance_valid(_quick_actions) and _quick_actions.uses_mobile_surface():
		_quick_actions.set_mobile_appearance(dark)


func _sync_stage_canvas() -> void:
	if _combat_stage == null or not is_instance_valid(_combat_stage):
		return
	if _inspector != null and is_instance_valid(_inspector) and _workspace != null:
		_inspector.set_presentation(_workspace.inspector_presentation)
	if _combat_stage.inspector_presentation != _workspace.inspector_presentation:
		_combat_stage.inspector_presentation = _workspace.inspector_presentation
	_combat_stage.fit_canvas()


func _start_desktop_inspector_load() -> void:
	if _inspector_load == null:
		_inspector_load = RocoEdgeGameInspectorLoad.new(_inspector_timer)
	_inspector_load.start(ensure_desktop_inspector)


## Load the battle scene while the player is idle on HOME. It runs on this
## thread: a threaded parse of this scene's script graph leaks at exit.
func _warm_battle_scene() -> void:
	if not _bound or _quitting or _slots == null:
		return
	_slots.battle.warm_sync()
	# The entry cover is the first thing a battle click must paint; warming its
	# scene and its deferred art here keeps the click itself to a small mount
	# and lets the first loading page paint whole.
	if _battle_entry_cover_slot != null:
		_battle_entry_cover_slot.warm_sync()
	if _shown_surface == RocoEdgeGameRuntimeContract.Surface.SHELL and not _battle_entry_cover_shown and not _battle_entry_pending:
		_warm_battle_entry_artwork()


static func battle_background_kind_is_custom(kind: int) -> bool:
	return kind == RocoEdgeBackground.IMAGE or kind == RocoEdgeBackground.SCENE


## The cover owns a copy of the default versus snapshot. A configured custom
## battle background makes that copy unnecessary, so it must be hidden before
## the deferred owner binds the cover; otherwise the idle warm uploads it.
static func sync_entry_cover_backdrop(cover: Node, custom: bool) -> void:
	var backdrop := cover.get_node_or_null("Backdrop") as CanvasItem
	if backdrop != null:
		backdrop.visible = not custom


func _battle_background_is_custom() -> bool:
	if _host == null or not _host.has_method("battle_background"):
		return false
	return battle_background_kind_is_custom(_host.battle_background().kind())


## The entry cover's authored art is deferred, so a cold entry paints it piece
## by piece while the player watches, and a combat round can evict it from the
## shared cache. Show the mounted cover invisibly for a bounded idle window
## instead: its observers prepare and upload the page (and the versus backdrop)
## into MediaCache, and its intro's source atlases load. The cover stays
## mounted, so the click only has to make it visible.
func _warm_battle_entry_artwork() -> void:
	if _battle_entry_cover_warming or _battle_entry_cover_shown or _battle_entry_pending:
		return
	if _battle_entry_cover == null or _battle_entry_cover_slot == null:
		return
	var cover := _battle_entry_cover_slot.ensure_mounted()
	if cover == null:
		return
	var loading := cover.get_node_or_null("Loading") as RocoEdgeCombatLoading
	if loading == null:
		return
	loading.warm_intro_artwork()
	if _deferred == null:
		return
	sync_entry_cover_backdrop(cover, _battle_background_is_custom())
	_battle_entry_cover_warming = true
	_battle_entry_warm_epoch += 1
	_battle_entry_cover.visible = true
	_battle_entry_cover.modulate = Color(1, 1, 1, 0)
	_deferred.attach_subtree(_battle_entry_cover_slot)
	_wait_for_battle_entry_artwork(_battle_entry_warm_epoch)


func _wait_for_battle_entry_artwork(epoch: int) -> void:
	var deadline := Time.get_ticks_msec() + BATTLE_ENTRY_COVER_WARM_DEADLINE_MSEC
	while epoch == _battle_entry_warm_epoch and _battle_entry_cover_warming:
		if not _bound or _quitting:
			break
		if _deferred == null or _deferred.is_subtree_ready(_battle_entry_cover_slot):
			break
		if Time.get_ticks_msec() >= deadline:
			break
		await get_tree().process_frame
	if epoch == _battle_entry_warm_epoch:
		_finish_battle_entry_artwork_warm()


## Ends the invisible warm window whether it settled or is being pre-empted by a
## real entry. The cover stays mounted; only its visibility and modulate restore.
func _finish_battle_entry_artwork_warm() -> void:
	if not _battle_entry_cover_warming:
		return
	_battle_entry_cover_warming = false
	_battle_entry_warm_epoch += 1
	if _deferred != null and _battle_entry_cover_slot != null:
		_deferred.detach_subtree(_battle_entry_cover_slot)
	if is_instance_valid(_battle_entry_cover):
		_battle_entry_cover.visible = false
		_battle_entry_cover.modulate = Color(1, 1, 1, 1)


## Shows the official loading page before the synchronous battle-scene mount
## blocks the main thread. The one-frame wait lets that page paint first; the
## resumed surface pass then mounts the stage behind it.
func _show_battle_entry_cover(already_open: bool) -> bool:
	if _battle_entry_pending or _battle_entry_cover_shown:
		return false
	if _battle_entry_cover == null or _battle_entry_cover_slot == null:
		return false
	_finish_battle_entry_artwork_warm()
	var cover := _battle_entry_cover_slot.ensure_mounted()
	if cover == null or not (cover.get_node_or_null("Loading") is RocoEdgeCombatLoading):
		return false
	sync_entry_cover_backdrop(cover, _battle_background_is_custom())
	_battle_entry_cover.visible = true
	_battle_entry_cover_shown = true
	_battle_entry_cover_presented = true
	_battle_entry_pending = true
	if _deferred != null:
		_deferred.attach_subtree(_battle_entry_cover_slot)
	_resume_surface_after_battle_entry(already_open)
	return true


func _resume_surface_after_battle_entry(already_open: bool) -> void:
	await get_tree().process_frame
	_battle_entry_pending = false
	if not _bound or _quitting:
		_hide_battle_entry_cover()
		return
	_sync_surface(already_open)


## A reused stage gets the same settled handoff for the entry whose cover the
## player just saw; its loading page was reset when it was hidden.
func _prime_reused_stage_loading() -> void:
	if not _battle_entry_cover_presented or _combat_stage == null:
		return
	_battle_entry_cover_presented = false
	_combat_stage.prime_loading_screen()


func _hide_battle_entry_cover() -> void:
	_battle_entry_pending = false
	_battle_entry_cover_presented = false
	if not _battle_entry_cover_shown:
		return
	_battle_entry_cover_shown = false
	if is_instance_valid(_battle_entry_cover):
		_battle_entry_cover.visible = false
	if _deferred != null and _battle_entry_cover_slot != null:
		_deferred.detach_subtree(_battle_entry_cover_slot)


## Test seam: whether the inspector preload was requested for this module.
func inspector_load_started() -> bool:
	return _inspector_load != null and _inspector_load.started()


## Test seam: whether the battle scene is already loaded for the first mount.
func battle_scene_prepared() -> bool:
	return _slots != null and _slots.battle.has_prepared_scene()


func _unmount_combat_stage() -> void:
	if _combat_stage == null:
		return
	var departing := _combat_stage
	_combat_stage = null
	_stage_is_replay = false
	_battle_binding.disconnect_all()
	_deferred.detach_subtree(departing)
	departing.attach_deferred_ui(null)
	if _navigation != null:
		_navigation.bind_game_view(null)
	if _recordings != null and is_instance_valid(_recordings):
		_recordings.bind_stage_view(null)
	if is_instance_valid(departing):
		departing.unbind()
	_slots.battle.visible = false
	_slots.battle.unmount()
	_refresh_input_context()


func _unmount_official_bag() -> void:
	if _bag == null:
		return
	var departing := _bag
	_bag = null
	_bag_binding.disconnect_all()
	_deferred.detach_subtree(departing)
	if is_instance_valid(departing):
		departing.suspend()
		departing.unbind()
	_slots.bag.visible = false
	_slots.bag.unmount()
	_refresh_input_context()


func _unmount_official_storage() -> void:
	if _storage == null:
		return
	var departing := _storage
	_storage = null
	_storage_binding.disconnect_all()
	_deferred.detach_subtree(departing)
	if is_instance_valid(departing):
		departing.suspend()
		departing.unbind()
	_slots.storage.visible = false
	_slots.storage.unmount()
	_refresh_input_context()


func _unmount_recordings() -> void:
	if _recordings == null:
		return
	var departing := _recordings
	_recordings = null
	_recordings_binding.disconnect_all()
	_deferred.detach_subtree(departing)
	if is_instance_valid(departing):
		departing.unbind()
	_slots.recordings.visible = false
	_slots.recordings.unmount()
	_refresh_input_context()


func _recordings_blocks_input() -> bool:
	return _recordings != null and is_instance_valid(_recordings) and _recordings.is_open()


func _desktop_quick_actions_blocked() -> bool:
	return _quick_actions != null and is_instance_valid(_quick_actions) and _quick_actions.blocks_input() and not _quick_actions.embedded


func _sync_overlay_input(blocked: bool) -> void:
	if _context != null:
		_context.callbacks.sync_overlay_input.call(blocked)


func _sync_desktop_input() -> void:
	if _context != null:
		_context.callbacks.sync_desktop_input.call()


func _sync_recordings_input() -> void:
	if _recordings != null and is_instance_valid(_recordings) and _recordings.get_node("Window").is_visible_in_tree():
		_deferred.retry_failed()
	_sync_overlay_input(false)


func _refresh_input_context() -> void:
	if _context != null:
		_context.callbacks.rebuild_input_context.call()


func _clear_back_arm() -> void:
	if _context != null:
		_context.callbacks.clear_back_arm.call()


func _open_official_bag() -> void:
	request_bag()


func _open_official_storage() -> void:
	request_storage()


func _close_official_bag() -> void:
	_ensure_pet_routes().close_bag()


func _on_official_storage_closed() -> void:
	_ensure_pet_routes().storage_closed()


## Route adapters: the pet-page policy calls back into the module for effects
## that need the bound host, while the policy itself stays transport-free.
func _resume_shell_after_pet_page() -> void:
	if _shell != null:
		_shell.resume_after_pet_page()


func _retry_deferred_images() -> void:
	if _deferred != null:
		_deferred.retry_failed()


func _combat_active() -> bool:
	return _combat != null and _combat.is_active()


func _set_bag_slot_visible(visible: bool) -> void:
	if _slots != null:
		_slots.bag.visible = visible


func _set_storage_slot_visible(visible: bool) -> void:
	if _slots != null:
		_slots.storage.visible = visible


func _sync_surface(already_open := false) -> void:
	if not _bound or _quitting:
		return
	# The entry cover owns the one frame between showing itself and the
	# synchronous battle-scene mount; the resumed pass performs the mount.
	if _battle_entry_pending:
		return
	if _surface_syncing: return
	_surface_syncing = true
	_sync_surface_owned(already_open)
	_surface_syncing = false


func _sync_surface_owned(already_open: bool) -> void:
	if _battle_entry_cover_shown and _combat_stage != null and _combat_stage.battle_view_visible():
		_hide_battle_entry_cover()
	var maintenance := _host.quick_actions_running()
	if maintenance and not _maintenance_combat_view:
		_maintenance_combat_view = true
		if not _stage_is_replay and _combat_stage != null: _combat_stage.unbind()
	elif _maintenance_combat_view and not maintenance and (_combat.phase() in [RocoEdgeCombatPhase.WAITING_START_REPLY, RocoEdgeCombatPhase.WAITING_FRONTEND_READY, RocoEdgeCombatPhase.PLAYING_OPENING] or not _host.account_authenticated()):
		# A fresh manual battle reclaims its adapter. Keep the maintenance's
		# terminal snapshot hidden; its script consumer already owns completion.
		_maintenance_combat_view = false
		if not _stage_is_replay and _combat_stage != null: _combat_stage.bind(_host, _combat, _catalog)
	var pending_result := _combat_stage != null and _combat_stage.has_pending_result()
	var presenting := _combat.is_active() or _combat.has_pending_terminal_presentation() or pending_result or _combat.has_projection_error()
	var plan := RocoEdgeGameSurfacePlan.decide(
		RocoEdgeGameSurfacePlan.Session.new(
			_host.phase() == RocoEdgeHostPhase.READY,
			_host.account_session_online(),
			_host.account_session_disconnected(),
			_maintenance_combat_view),
		RocoEdgeGameSurfacePlan.Content.new(
			presenting,
			_replay.is_active(),
			_recordings != null,
			active_pet_page(),
			_shown_surface,
			_leave_battle_for_shell))
	if plan.close_recordings and _recordings != null:
		_recordings.close()
	if plan.unchanged:
		if plan.next_surface not in [RocoEdgeGameRuntimeContract.Surface.COMBAT, RocoEdgeGameRuntimeContract.Surface.REPLAY]:
			_hide_battle_entry_cover()
		if plan.next_surface == RocoEdgeGameRuntimeContract.Surface.COMBAT:
			if plan.keep_battle_surface and _combat_stage != null:
				_combat_stage.suspend()
			if _bag != null and _bag.visible:
				_bag.suspend()
			if _storage != null and _storage.visible:
				_storage.suspend()
			_slots.bag.visible = false
			_slots.storage.visible = false
		return
	if _quick_actions != null: _quick_actions.cancel_interaction()
	if _shown_surface == RocoEdgeGameRuntimeContract.Surface.SHELL:
		_shell.suspend()
	elif _shown_surface == RocoEdgeGameRuntimeContract.Surface.BAG and _bag != null:
		_bag.suspend()
	elif _shown_surface == RocoEdgeGameRuntimeContract.Surface.STORAGE and _storage != null:
		_storage.suspend()
	if plan.next_surface in [RocoEdgeGameRuntimeContract.Surface.COMBAT, RocoEdgeGameRuntimeContract.Surface.REPLAY]:
		if _combat_stage == null and _show_battle_entry_cover(already_open):
			return
		_prime_reused_stage_loading()
		ensure_combat_stage()
	elif plan.next_surface == RocoEdgeGameRuntimeContract.Surface.BAG:
		ensure_official_bag()
	elif plan.next_surface == RocoEdgeGameRuntimeContract.Surface.STORAGE:
		ensure_official_storage()
	if plan.next_surface not in [RocoEdgeGameRuntimeContract.Surface.COMBAT, RocoEdgeGameRuntimeContract.Surface.REPLAY]:
		_hide_battle_entry_cover()
	_handoff_stage(plan.replay_visible)
	_shell.visible = plan.next_surface == RocoEdgeGameRuntimeContract.Surface.SHELL
	_slots.battle.visible = plan.next_surface in [RocoEdgeGameRuntimeContract.Surface.COMBAT, RocoEdgeGameRuntimeContract.Surface.REPLAY]
	if _combat_stage != null:
		_combat_stage.visible = _slots.battle.visible
	_slots.bag.visible = plan.next_surface == RocoEdgeGameRuntimeContract.Surface.BAG
	_slots.storage.visible = plan.next_surface == RocoEdgeGameRuntimeContract.Surface.STORAGE
	var previous_surface := _shown_surface
	_shown_surface = plan.next_surface
	# A surface the player did not reach with the back press must not inherit
	# an escape armed on the previous one.
	_clear_back_arm()
	match plan.next_surface:
		RocoEdgeGameRuntimeContract.Surface.SHELL:
			_shell.refresh()
			# A finished combat round may have evicted the loading page's art; the
			# next entry must not paint it cold. Cache hits make this a one-frame
			# no-op. The startup transition waits for the idle timer instead.
			if previous_surface != -1 and previous_surface != RocoEdgeGameRuntimeContract.Surface.SHELL:
				_warm_battle_entry_artwork()
		RocoEdgeGameRuntimeContract.Surface.BAG:
			if not already_open and _bag != null:
				_bag.resume()
		RocoEdgeGameRuntimeContract.Surface.STORAGE:
			if not already_open and _storage != null:
				_storage.resume()


func _handoff_stage(replay_visible: bool) -> void:
	if _combat_stage == null:
		_stage_is_replay = replay_visible
		return
	# bind()/unbind() own teardown when the source changes. suspend() is
	# only needed when leaving the surface while retaining the same source.
	if _shown_surface in [Surface.COMBAT, Surface.REPLAY] and replay_visible == _stage_is_replay:
		_combat_stage.suspend()
	if replay_visible != _stage_is_replay:
		_stage_is_replay = replay_visible
		if _stage_is_replay:
			_combat_stage.bind_replay(_host, _replay)
		elif not _maintenance_combat_view:
			_combat_stage.bind(_host, _combat, _catalog)
		else:
			_combat_stage.unbind()
