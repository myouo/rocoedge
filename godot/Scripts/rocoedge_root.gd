extends Control

const DATA_DIR_SETTING := "rocoedge/runtime/data_dir"
const WindowTitle := preload("res://Scripts/window_title.gd")
## The host closes its session and log stream on a supervised task. The player's
## exit waits for its terminal phase, but a stuck shutdown still honours the
## press instead of keeping the window up forever.
const EXIT_SHUTDOWN_DEADLINE_MSEC := 5000
@onready var runtime_host: RocoEdgeRuntimeHost = %RuntimeHost
@onready var combat_client: RocoEdgeCombatClient = %CombatClient
@onready var replay_client: RocoEdgeReplayClient = %ReplayClient
@onready var _battle_slot: RocoEdgeViewSlot = %OfficialBattleSlot
@onready var _bag_slot: RocoEdgeViewSlot = %OfficialBagSlot
@onready var _storage_slot: RocoEdgeViewSlot = %OfficialStorageSlot
@onready var _recordings_slot: RocoEdgeViewSlot = %RecordingsSlot
@onready var _inspector_slot: RocoEdgeViewSlot = $DesktopInspectorOverlay/DesktopInspectorSlot
@onready var _quick_actions_slot: RocoEdgeViewSlot = $Overlays/QuickActionsOverlay/QuickActionsSlot
## The game views (battle, bag, storage, recordings, inspector, quick actions)
## live behind this module. The login entry must not name their scripts, or the
## entry load compiles their whole graph; the module mounts through its slot.
@onready var _game_slot: RocoEdgeViewSlot = %GameRuntimeSlot
var _game: RocoEdgeGameRuntimeContract = null
@onready var official_shell: RocoEdgeOfficialShell = %OfficialShellView
@onready var ladder_client: RocoEdgeLadderClient = %LadderClient
@onready var log_panel: RocoEdgeRuntimeLogPanel = %RuntimeLogPanel
@onready var disconnect_dialog: RocoEdgeSessionDisconnectDialog = $Overlays/SessionDisconnectOverlay/SessionDisconnectDialog
@onready var session_navigation: RocoEdgeSessionNavigationDialog = $Overlays/SessionNavigationOverlay/SessionNavigationDialog
@onready var _window_title_timer: Timer = $Runtime/WindowTitleTimer
var _update_exit_requested := false
var _current_scene_id := 0
var _exit_after_shutdown := false
var _exit_deadline_msec := 0
var _touch_emulation_owned := false
var _desktop_priorities: Array[Control] = []
var _back_chain: RocoEdgeRootBackChain = null
var _back_exit_started := false
var _window_close_requested := false
var _input_gate := RocoEdgeInputGate.new()
var _official_catalog := RocoEdgeOfficialCatalog.new()
# Recorded rather than re-listed: `_exit_tree()` used to spell out five of the eight
# connections below as source/callback pairs, so a sixth added here would have gone
# undisconnected. See `RocoEdgeHostBinding`.
var _binding := RocoEdgeHostBinding.new()
var _priority_binding := RocoEdgeHostBinding.new()
var _diagnostic_engine_log := RocoEdgeDiagnosticEngineLog.new()
var _deferred_ui_images := RocoEdgeDeferredUiImages.new()
# The process logger outlives every host node; this scene keeps its route alive instead.
var _runtime_log_route := RocoEdgeRuntimeLogRoute.new()

## Read-only compatibility handles. The views belong to the game module; these
## getters keep callers (and the authored tests) on the same names without
## holding a second reference.
var combat_stage: Node:
	get:
		return _game.combat_stage() if _game != null and _game.is_bound() else null
var official_bag: Node:
	get:
		return _game.official_bag() if _game != null and _game.is_bound() else null
var official_storage: Node:
	get:
		return _game.official_storage() if _game != null and _game.is_bound() else null
var recordings: Node:
	get:
		return _game.recordings() if _game != null and _game.is_bound() else null
var quick_actions: Node:
	get:
		return _game.quick_actions() if _game != null and _game.is_bound() else null
var _shown_surface: int:
	get:
		return _game.shown_surface() if _game != null and _game.is_bound() else -1
	set(value):
		if _game != null and _game.is_bound():
			_game.set_shown_surface(value)
var _stage_is_replay: bool:
	get:
		return _game.stage_is_replay() if _game != null and _game.is_bound() else false
	set(value):
		if _game != null and _game.is_bound():
			_game.set_stage_is_replay(value)
var _active_pet_page: int:
	get:
		return _game.active_pet_page() if _game != null and _game.is_bound() else RocoEdgeGameRuntimeContract.PetPage.NONE
	set(value):
		if _game != null and _game.is_bound():
			_game.set_active_pet_page(value)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_request_window_close()
		return
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_handle_back_request()
		return
	if what != NOTIFICATION_APPLICATION_PAUSED or not is_inside_tree(): return
	if _game != null and _game.is_bound():
		_game.on_application_paused()
	var host := get_node_or_null("Runtime/RuntimeHost") as RocoEdgeRuntimeHost
	if host != null: host.release_unused_media()


## Android 的系统返回是应用级导航，不是退出指令。各层先回答是否消费；
## 只有 shell 根页面（或启动失败无法恢复的断线页）才允许双击退出。
func _handle_back_request() -> void:
	if _back_exit_started or not is_inside_tree() or not is_node_ready() or _back_chain == null:
		return
	# A failed bootstrap is not dismissible and sits above every other overlay.
	# Route it straight to the terminal policy; lower owners must not eat the
	# back press while their UI is hidden behind this notice.
	_back_chain.handle(
		_startup_declaration_visible(),
		disconnect_dialog.visible and not disconnect_dialog.can_dismiss())


func _back_clock_msec() -> int:
	return Time.get_ticks_msec()


## An armed confirmation is only meaningful for the floor that armed it.
func _clear_back_arm() -> void:
	if _back_chain != null:
		_back_chain.clear_arm()


## The window close runs the owned shutdown the terminal back press uses: the
## host closes first (showing “正在退出…”), and `_exit_tree` finishes an in-flight
## inspector load instead of letting engine cleanup abort it.
func _request_window_close() -> void:
	if _window_close_requested:
		return
	_window_close_requested = true
	_quit_from_terminal_back()


func _quit_from_terminal_back() -> void:
	_back_exit_started = true
	# The host publishes STOPPING while the tree is still alive. Stop the shell
	# and the game module from rebuilding for a session that is being destroyed;
	# a stopping host cannot answer definitions, and those surrogate failures are
	# not missing official data.
	if _game != null and _game.is_bound():
		_game.begin_quit()
	official_shell.begin_quit()
	if not runtime_host.is_running():
		get_tree().quit()
		return
	# Quitting the tree now would abort the host's supervised shutdown task
	# (session close and log-stream close) instead of waiting for it.
	_exit_after_shutdown = true
	_exit_deadline_msec = _back_clock_msec() + EXIT_SHUTDOWN_DEADLINE_MSEC
	_show_server_message(0, "正在退出…")
	runtime_host.shutdown()


func _shutdown_exit_ready(phase: int) -> bool:
	return _exit_after_shutdown and phase in [RocoEdgeHostPhase.STOPPED, RocoEdgeHostPhase.SHUTDOWN_FAILED]


func _shutdown_exit_overdue(now: int) -> bool:
	return _exit_after_shutdown and _exit_deadline_msec > 0 and now >= _exit_deadline_msec


func _startup_declaration_visible() -> bool:
	var declaration := get_node_or_null("Overlays/StartupDeclarationOverlay/StartupDeclaration") as Control
	return declaration != null and declaration.is_visible_in_tree()


func _terminal_back_available() -> bool:
	if disconnect_dialog.visible and not disconnect_dialog.can_dismiss(): return true
	if _game != null and _game.is_bound():
		return _game.is_shell_surface() and official_shell.is_visible_in_tree()
	return official_shell.is_visible_in_tree()


func _build_back_owners() -> void:
	if _back_chain == null:
		return
	_back_chain.set_owners([
		Callable(disconnect_dialog, "back"),
		Callable(session_navigation, "back"),
		Callable(log_panel, "back"),
		Callable(self, "_back_game"),
		Callable(official_shell, "back"),
	])


## One composite game owner: the module consumes the floater, settings, bag,
## storage, recordings and battle in the order the old workspace chain did.
func _back_game() -> bool:
	return _game != null and _game.is_bound() and _game.back()


func _enter_tree() -> void:
	if not _configure_ui(OS.get_cmdline_user_args()):
		get_tree().quit(2)
		return
	_start_runtime()


func _configure_ui(arguments: PackedStringArray) -> bool:
	var workspace := $Screens as RocoEdgeDesktopWorkspace
	var presentation := workspace.inspector_presentation
	var emulate_touch := false
	for argument: String in arguments:
		if argument == "--emulate-touch":
			emulate_touch = true
		elif argument == "--ui" or argument.begins_with("--ui="):
			match argument:
				"--ui=auto": presentation = RocoEdgeInspectorPlatform.Presentation.AUTO
				"--ui=mobile": presentation = RocoEdgeInspectorPlatform.Presentation.MOBILE
				"--ui=desktop": presentation = RocoEdgeInspectorPlatform.Presentation.DESKTOP
				_:
					push_error("Invalid UI argument '%s'; use --ui=auto, --ui=mobile or --ui=desktop after --" % argument)
					return false
	# Select the workspace presentation before children enter the tree.
	# The game module receives this same selection when it mounts later.
	workspace.inspector_presentation = presentation
	if emulate_touch and not Input.emulate_touch_from_mouse:
		Input.emulate_touch_from_mouse = true
		_touch_emulation_owned = true
	return true


func _start_runtime() -> void:
	# Bootstrap owns no UI nodes. Start it while authored children enter the
	# tree; native deliveries are drained after _ready has bound their consumers.
	var host := get_node("Runtime/RuntimeHost") as RocoEdgeRuntimeHost
	var data_dir := _resolve_data_dir()
	if data_dir.is_empty():
		push_error("RocoEdge runtime data directory must be absolute")
		return
	var created := DirAccess.make_dir_recursive_absolute(data_dir)
	if created != OK:
		push_error("Cannot create RocoEdge runtime directory: %s" % error_string(created))
		return
	if not host.start(data_dir, _runtime_log_route):
		push_error("RocoEdge RuntimeHost rejected startup")


func _ready() -> void:
	# Game audio starts muted. The official system sound setting is the only
	# switch that unmutes the master bus, so a launch without a loaded voice
	# preference stays silent instead of playing at the first battle.
	AudioServer.set_bus_mute(0, true)
	# Closing the window is handled here so the host and any in-flight preload
	# settle under their own bounds instead of engine teardown aborting them.
	get_tree().auto_accept_quit = false
	OS.add_logger(_diagnostic_engine_log)
	_official_catalog.bind_runtime(runtime_host)
	log_panel.bind(runtime_host)
	ladder_client.bind(runtime_host)
	official_shell.bind(runtime_host, combat_client, ladder_client, _official_catalog)
	disconnect_dialog.bind(runtime_host)
	session_navigation.bind(runtime_host)
	_binding.connect_to(session_navigation, &"visibility_changed", _sync_navigation_input)
	_binding.connect_to(session_navigation, &"failed", $Overlays/ToolNotificationOverlay/ToolNotification.show_message)
	_binding.connect_to(disconnect_dialog, &"visibility_changed", _sync_disconnect_input)
	_binding.connect_to(disconnect_dialog, &"home_requested", _on_disconnect_home_requested)
	_binding.connect_to(log_panel, &"input_blocked_changed", _sync_overlay_input)
	_binding.connect_to(log_panel, &"diagnostics_requested", official_shell.open_diagnostics)
	_binding.connect_to(official_shell.problem_feedback(), &"input_blocked_changed", _sync_overlay_input)
	_binding.connect_to(official_shell, &"page_changed", _on_shell_page_changed)
	_binding.connect_to(official_shell, &"login_conflict_visibility_changed", _sync_login_conflict_input)
	_binding.connect_to(official_shell, &"session_notice_visibility_changed", _sync_login_conflict_input)
	_back_chain = RocoEdgeRootBackChain.new(
		Callable(self, "_back_clock_msec"),
		Callable(self, "_terminal_back_available"),
		Callable(self, "_quit_from_terminal_back"),
		Callable(self, "_show_server_message"))
	_build_back_owners()
	_refresh_input_context()
	_binding.connect_to(runtime_host, &"host_state_changed", _on_host_state_changed)
	# 服务端主动推来的一句话（世界消息、异地登录提示、被拒回执的原话）走同一块通知板。
	# 它不属于任何一面 shell，所以不跟着上面那条 desktop 判据走。
	_binding.connect_to(runtime_host, &"server_message", _show_server_message)
	_binding.connect_to(runtime_host, &"combat_start_failed", _show_combat_start_failure)
	_binding.connect_to(runtime_host, &"ladder_reward_received", $Overlays/ToolNotificationOverlay/ToolNotification.show_message)
	_bind_pet_navigation()
	_binding.connect_to(official_shell, &"recordings_requested", _open_recordings)
	_binding.connect_to(official_shell, &"recording_requested", _open_ladder_recording)
	_binding.connect_to(runtime_host, &"account_state_changed", _on_account_state_changed)
	_binding.connect_to(runtime_host, &"account_times_changed", _refresh_window_title)
	_binding.connect_to(runtime_host, &"free_pvp_scene_entered", _on_window_scene_entered)
	_binding.connect_to(runtime_host, &"update_restart_requested", _on_update_restart_requested, CONNECT_DEFERRED)
	_binding.connect_to(official_shell.updater(), &"visibility_changed_for_input", _sync_login_conflict_input)
	_binding.connect_to(runtime_host, &"system_state_changed", _sync_system_audio)
	_binding.connect_to(runtime_host, &"license_snapshot_ready", _on_license_snapshot_ready)
	_binding.connect_to(_window_title_timer, &"timeout", _on_window_title_tick)
	_sync_desktop_input()
	# View bindings may replace authored texture slots. Observe their final
	# properties after that projection, so cleared slots do not prepare old art.
	_deferred_ui_images.bind(self, runtime_host)
	_deferred_ui_images.failed.connect($Overlays/ToolNotificationOverlay/ToolNotification.show_message)
	# The shell owns the 对战 window's lifecycle and warms its deferred art while
	# that page is idle; the owner itself stays root-owned and single.
	official_shell.set_deferred_images(_deferred_ui_images)
	# A lazily mounted shell window is not part of the startup tree scan. Attach
	# it before its `open()` prepares images and rebuild the input snapshot so the
	# gate follows the page that actually exists.
	_binding.connect_to(official_shell, &"lazy_view_mounted", _on_shell_view_mounted)
	_binding.connect_to(official_shell, &"lazy_view_unmounting", _on_shell_view_unmounting)
	# The game module is not part of the login entry's compile graph, but the
	# login screen shows its desktop inspector. Mount it now, inside the boot
	# splash's cover, instead of pausing the login transition later. A threaded
	# load is not an option here: the worker-compiled game graph leaks its
	# scripts at exit (4.8-rc1), while this synchronous load is adopted cleanly.
	_ensure_game_runtime()
	_start_android_keepalive()
	_sync_system_audio()


## Mount the game module. The entry load never compiles its view graph; the root
## mounts it during startup so the login screen already shows the desktop
## inspector, and a session that reaches the server reuses that module.
func _ensure_game_runtime() -> RocoEdgeGameRuntimeContract:
	if _game != null and is_instance_valid(_game) and _game.is_bound():
		return _game
	_game_slot.ensure_mounted()
	var mounted := _game_slot.view() as RocoEdgeGameRuntimeContract
	if mounted == null:
		push_error("RocoEdge game runtime failed to mount")
		return null
	_game = mounted
	_game.bind(RocoEdgeGameRuntimeContext.new(
		RocoEdgeGameRuntimeServices.new(
			runtime_host,
			_official_catalog,
			official_shell,
			$Screens as RocoEdgeDesktopWorkspace,
			session_navigation,
			log_panel,
			$Overlays/ToolNotificationOverlay/ToolNotification as RocoEdgeToolNotification,
			_deferred_ui_images,
			_input_gate),
		_game_view_slots(),
		RocoEdgeGameRuntimeClients.new(combat_client, replay_client),
		_game_callbacks()))
	_build_back_owners()
	_refresh_input_context()
	return _game


func _game_view_slots() -> RocoEdgeGameViewSlots:
	return RocoEdgeGameViewSlots.new(
		_battle_slot, _bag_slot, _storage_slot, _recordings_slot, _inspector_slot, _quick_actions_slot)


func _game_callbacks() -> RocoEdgeGameRuntimeCallbacks:
	return RocoEdgeGameRuntimeCallbacks.new(
		Callable(self, "_refresh_input_context"),
		Callable(self, "_sync_overlay_input"),
		Callable(self, "_sync_desktop_input"),
		Callable(self, "_clear_back_arm"))


func _on_shell_view_mounted(view: Node) -> void:
	if not is_inside_tree(): return
	_deferred_ui_images.attach_subtree(view)
	_refresh_input_context.call_deferred()


func _on_shell_view_unmounting(view: Node) -> void:
	if not is_inside_tree(): return
	_deferred_ui_images.detach_subtree(view)
	_refresh_input_context.call_deferred()


func desktop_inspector() -> Node:
	return _game.desktop_inspector() if _game != null and _game.is_bound() else null


func ensure_desktop_inspector() -> Node:
	if _ensure_game_runtime() == null:
		return null
	return _game.ensure_desktop_inspector()


func ensure_combat_stage() -> Node:
	if _ensure_game_runtime() == null:
		return null
	return _game.ensure_combat_stage()


func ensure_official_bag() -> Node:
	if _ensure_game_runtime() == null:
		return null
	return _game.ensure_official_bag()


func ensure_official_storage() -> Node:
	if _ensure_game_runtime() == null:
		return null
	return _game.ensure_official_storage()


func ensure_recordings() -> Node:
	if _ensure_game_runtime() == null:
		return null
	return _game.ensure_recordings()


func ensure_quick_actions() -> Node:
	if _ensure_game_runtime() == null:
		return null
	return _game.ensure_quick_actions()


func unmount_idle_views() -> void:
	if _game != null and _game.is_bound():
		_game.unmount_idle_views()


## The first visible page's bundled artwork has arrived, and the persistent
## inspector panel is mounted on both presentations. The boot screen keeps its
## brand cover until this is true instead of revealing an empty or partially
## painted login screen.
func startup_images_ready() -> bool:
	if _game == null or not _game.is_bound():
		return false
	if desktop_inspector() == null:
		return false
	return _deferred_ui_images.is_settled()


func _sync_surface(already_open := false) -> void:
	if _game != null and _game.is_bound():
		_game.sync_surface(already_open)


func _handoff_stage(replay_visible: bool) -> void:
	if _game != null and _game.is_bound():
		_game.handoff_stage(replay_visible)


func _refresh_input_context() -> void:
	_priority_binding.disconnect_all()
	var priorities: Array[Control] = []
	priorities.append($Overlays/StartupDeclarationOverlay/StartupDeclaration)
	priorities.append(disconnect_dialog)
	priorities.append(session_navigation)
	priorities.append_array(log_panel.priority_controls())
	priorities.append_array(official_shell.quick_actions_priority_controls())
	if _game != null and _game.is_bound():
		_game.append_priority_controls(priorities)
	_desktop_priorities = priorities
	_register_input_blockers()
	for control in priorities:
		# Dedicated modal observers already synchronize both input owners.
		if control != disconnect_dialog and control != session_navigation:
			_priority_binding.connect_to(control, &"visibility_changed", _on_priority_visibility_changed.bind(control))
	if _game != null and _game.is_bound():
		_game.set_priority_context(priorities, official_shell.shortcut_settings())


## 与 RocoAI 一致：只有 release 包在 Android 上开前台保活，debug 包不弹常驻通知。
func _start_android_keepalive() -> void:
	if not OS.has_feature("android") or OS.is_debug_build():
		return
	var plugin: Object = Engine.get_singleton("RocoEdgeAndroid")
	if plugin == null:
		push_warning("RocoEdge Android plugin is unavailable; background keepalive is disabled")
		return
	plugin.call(&"start_keepalive")

## 两个视角的阻塞项一次注册、各自按作用域推导。浮层视角由战斗舞台消费，
## 桌面视角由工作区消费；新增一个浮层只改这张表，不再同时改两条 OR 链。
func _register_input_blockers() -> void:
	_input_gate.clear()
	_input_gate.add("runtime_log", RocoEdgeInputGate.Scope.BOTH, Callable(log_panel, "is_open"))
	_input_gate.add("diagnostics", RocoEdgeInputGate.Scope.BOTH, Callable(official_shell, "diagnostics_blocks_input"))
	_input_gate.add("login_conflict", RocoEdgeInputGate.Scope.BOTH, Callable(official_shell, "login_conflict_blocks_input"))
	_input_gate.add("session_notice", RocoEdgeInputGate.Scope.BOTH, Callable(official_shell, "session_notice_blocks_input"))
	_input_gate.add("updater", RocoEdgeInputGate.Scope.OVERLAY, Callable(self, "_updater_blocks_input"))
	_input_gate.add("disconnect", RocoEdgeInputGate.Scope.BOTH, Callable(self, "_disconnect_blocks_input"))
	_input_gate.add("navigation", RocoEdgeInputGate.Scope.OVERLAY, Callable(self, "_navigation_blocks_input"))
	for control in _desktop_priorities:
		_input_gate.add("priority:%s" % control.name, RocoEdgeInputGate.Scope.DESKTOP, Callable(self, "_priority_blocks_input").bind(control))
	if _game != null and _game.is_bound():
		_game.append_input_blockers(_input_gate)


func _updater_blocks_input() -> bool:
	return official_shell.updater().dialog().is_visible_in_tree()


func _disconnect_blocks_input() -> bool:
	return disconnect_dialog.visible


func _navigation_blocks_input() -> bool:
	return session_navigation.visible


func _priority_blocks_input(control: Control) -> bool:
	return is_instance_valid(control) and control.is_visible_in_tree()


func _sync_overlay_input(_blocked: bool) -> void:
	if _game != null and _game.is_bound():
		_game.set_overlay_input_blocked(_input_gate.overlay_blocked())
	_sync_desktop_input()

func _sync_desktop_input() -> void:
	if _game != null and _game.is_bound():
		_game.set_desktop_input_blocked(_input_gate.desktop_blocked())

func _on_priority_visibility_changed(control: Control) -> void:
	if control.is_visible_in_tree():
		_deferred_ui_images.retry_failed()
	_sync_desktop_input()

func _sync_login_conflict_input() -> void:
	_sync_overlay_input(false)

func _sync_disconnect_input() -> void:
	if disconnect_dialog.visible and _game != null and _game.is_bound():
		_game.cancel_quick_interaction()
	_sync_overlay_input(false)

func _sync_navigation_input() -> void:
	if session_navigation.visible and _game != null and _game.is_bound():
		_game.cancel_quick_interaction()
	_sync_overlay_input(false)

func _on_host_state_changed(phase: int, detail: String) -> void:
	# The terminal back press asked the host to shut down; leave only after its
	# terminal phase (or a failure it reported) rather than aborting the task.
	if _shutdown_exit_ready(phase):
		_exit_after_shutdown = false
		_exit_deadline_msec = 0
		get_tree().quit()
		return
	if _update_exit_requested and phase == RocoEdgeHostPhase.STOPPED:
		get_tree().quit()
		return
	if _update_exit_requested and phase == RocoEdgeHostPhase.SHUTDOWN_FAILED:
		_update_exit_requested = false
		official_shell.updater().show_failure("客户端退出失败，当前安装尚未替换：%s" % detail)
		return
	if phase == RocoEdgeHostPhase.READY:
		_configure_diagnostic_environment()
		official_shell.begin_manual_login()
		# A refused check answers nothing at all -- neither `license_snapshot_ready` nor
		# `license_access_denied` follows it -- so the gate would be skipped in silence and the
		# session would open without a verdict on it.
		if not runtime_host.check_license():
			push_warning("RocoEdge license check was not submitted")
	elif phase == RocoEdgeHostPhase.BOOTSTRAP_FAILED:
		# The shared session dialog owns this failure's readable message and its
		# authored retry, so a recoverable dependency failure is a warning rather
		# than a script error. Only the terminal shutdown failure stays an error.
		push_warning(detail)
	elif phase == RocoEdgeHostPhase.SHUTDOWN_FAILED:
		push_error(detail)
	if phase in [
		RocoEdgeHostPhase.STOPPING, RocoEdgeHostPhase.STOPPED,
		RocoEdgeHostPhase.BOOTSTRAP_FAILED, RocoEdgeHostPhase.SHUTDOWN_FAILED,
	]:
		_window_title_timer.stop()
	if _game != null and _game.is_bound():
		_game.on_host_state_changed(phase)
	_refresh_window_title()

func _on_update_restart_requested() -> void:
	if _update_exit_requested: return
	_update_exit_requested = true
	# An update restart exits like a window close: the host goes to STOPPING and
	# must not be asked to rebuild a session it is tearing down.
	if _game != null and _game.is_bound():
		_game.begin_quit()
	official_shell.begin_quit()
	runtime_host.shutdown()


func _configure_diagnostic_environment() -> void:
	var extension := ""
	for resource in GDExtensionManager.get_loaded_extensions():
		if resource.get_file() == "rocoedge.gdextension":
			extension = resource
			break
	var size := DisplayServer.window_get_size()
	runtime_host.diagnostic_environment(Engine.get_version_info().string, RenderingServer.get_current_rendering_method(), RenderingServer.get_video_adapter_name(), size.x, size.y, DisplayServer.screen_get_scale(), ProjectSettings.globalize_path(ProjectSettings.get_setting("debug/file_logging/log_path", "user://logs/godot.log")), extension)

func _process(_delta: float) -> void:
	if _shutdown_exit_overdue(_back_clock_msec()):
		# The host's shutdown did not report a terminal phase in time; the
		# player's exit still wins over a hung cleanup task.
		_exit_after_shutdown = false
		_exit_deadline_msec = 0
		get_tree().quit()
		return
	_diagnostic_engine_log.drain(runtime_host)
	_deferred_ui_images.advance_uploads()

func _show_server_message(_code: int, message: String) -> void:
	# 桌面端按 `code != 0` 分成错误与提示两条路；这块通知板只有一种样式，所以码先不用，
	# 原话照上。要分色时改这里一处。
	$Overlays/ToolNotificationOverlay/ToolNotification.show_message(message)

func _show_combat_start_failure(error: RocoEdgeRuntimeError) -> void:
	$Overlays/ToolNotificationOverlay/ToolNotification.show_message(error.message())

func _on_account_state_changed() -> void:
	if not runtime_host.account_session_online():
		_current_scene_id = 0
	# A session that reaches the server is the first moment a game view can exist;
	# mount here so the login entry never compiles the game module's script graph.
	if runtime_host.account_session_online():
		_ensure_game_runtime()
	if runtime_host.pending_operation(RocoEdgeRequestOperation.SESSION_DESTROY) or runtime_host.pending_operation(RocoEdgeRequestOperation.AUTH_CLEAR_SESSION):
		disconnect_dialog.close()
	if runtime_host.account_session_online() and runtime_host.system_needs_initial_query():
		runtime_host.system_query_settings()
	if _game != null and _game.is_bound():
		_game.on_account_state_changed()
	if runtime_host.account_session_online() and runtime_host.phase() == RocoEdgeHostPhase.READY:
		if _window_title_timer.is_stopped(): _window_title_timer.start()
		_on_window_title_tick()
	else:
		_window_title_timer.stop()
		_refresh_window_title()

## The title prints minutes, so a half-minute cadence keeps the boundary responsive
## without rebuilding it every second. Server time reads have their own 300 s gate.
func _on_window_title_tick() -> void:
	runtime_host.refresh_account_times()
	_refresh_window_title()

func _on_shell_page_changed() -> void:
	# The confirmation belongs to the floor the first press landed on. A page
	# the player did not reach by pressing back must not inherit its escape.
	_clear_back_arm()
	if _game != null and _game.is_bound():
		_game.on_shell_page_changed()
	else:
		_deferred_ui_images.retry_failed()

func _on_window_scene_entered(scene_id: int) -> void:
	if scene_id <= 0 or scene_id == _current_scene_id: return
	_current_scene_id = scene_id
	_refresh_window_title()


func _refresh_window_title() -> void:
	var role: RocoEdgeRoleDetail = runtime_host.account_role_detail() if runtime_host.account_role_detail_available() else null
	var title := WindowTitle.format(
		str(ProjectSettings.get_setting("application/config/version", "0.0.0")),
		role.nickname() if role != null else "",
		int(runtime_host.account_uin()),
		role.is_vip() if role != null else false,
		int(role.vip_level()) if role != null else 0,
		int(role.ser_num()) if role != null else 0,
		_current_scene_id
	)
	# Online/owl time remains the existing live suffix after the requested fields.
	title += str(runtime_host.account_times_title())
	if get_window().title != title:
		get_window().title = title

func _sync_system_audio() -> void:
	var snapshot := runtime_host.system_snapshot()
	# Signed-out or still-loading settings keep the muted default rather than
	# leaving whichever bus state the previous account produced.
	AudioServer.set_bus_mute(0, snapshot == null or snapshot.selection(RocoEdgeOfficialSystemPanel.Setting.VOICE) == 0)

func _on_license_snapshot_ready(status: String, _expires_at: String, _access_mode: String, message: String) -> void:
	if status in ["allowed", "disabled"]:
		# A late license receipt must preserve a manually opened auth dialog and
		# any authentication already in progress.
		official_shell.refresh()
	else:
		push_error(message if not message.is_empty() else "RocoEdge license check failed")

func _bind_pet_navigation() -> void:
	_binding.connect_to(official_shell, &"bag_requested", _open_official_bag)
	_binding.connect_to(official_shell, &"storage_requested", _open_official_storage)

func _open_official_bag() -> void:
	var game := _ensure_game_runtime()
	if game != null and game.is_bound():
		game.request_bag()

func _open_official_storage() -> void:
	var game := _ensure_game_runtime()
	if game != null and game.is_bound():
		game.request_storage()

func _open_recordings() -> void:
	var game := _ensure_game_runtime()
	if game != null and game.is_bound():
		game.request_recordings()


## The session-loss notice's HOME exit. The account still holds its identity, so
## the shell can show its main page and the local battle records without a live
## server; leave the game's retained battle or pet surface first so that page is
## actually on screen.
func _on_disconnect_home_requested() -> void:
	if _game != null and _game.is_bound():
		_game.show_shell_home()
	official_shell.show_home_after_disconnect()

func _open_ladder_recording(id: String) -> void:
	var game := _ensure_game_runtime()
	if game != null and game.is_bound():
		game.request_recording(id)

func _exit_tree() -> void:
	if _game != null and is_instance_valid(_game):
		_game.unbind()
	_game = null
	if _touch_emulation_owned:
		Input.emulate_touch_from_mouse = false
		_touch_emulation_owned = false
	_deferred_ui_images.unbind()
	_window_title_timer.stop()
	OS.remove_logger(_diagnostic_engine_log)
	_diagnostic_engine_log.drain(runtime_host)
	_official_catalog.bind_runtime(null)
	disconnect_dialog.bind(null)
	session_navigation.bind(null)
	_priority_binding.disconnect_all()
	_binding.disconnect_all()
	log_panel.bind(null)
	official_shell.suspend()
	official_shell.unbind()
	ladder_client.unbind()
	if runtime_host != null and runtime_host.is_running():
		runtime_host.shutdown()

func _resolve_data_dir() -> String:
	var configured := OS.get_environment("ROCOAI_DATA_DIR").strip_edges()
	if configured.is_empty():
		configured = str(ProjectSettings.get_setting(DATA_DIR_SETTING, "")).strip_edges()
	if configured.is_empty():
		return ProjectSettings.globalize_path("user://runtime")
	return configured.simplify_path() if configured.is_absolute_path() else ""
