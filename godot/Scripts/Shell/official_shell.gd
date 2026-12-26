extends Control
class_name RocoEdgeOfficialShell

const WindowKind = preload("res://Scripts/Shell/official_shell_window_kind.gd")
## The 回忆挑战赛 window is 25 deferred payloads (44 MB of textures); warming it
## costs about a second on the decode lane. The gift leaves are larger still
## (up to 91 payloads), so the deadline only bounds a stall rather than pacing
## the warm; a settled subtree ends it earlier.
const WINDOW_WARM_DEADLINE_MSEC := 8000
## Far enough that the invisible warm page cannot receive the menu's pointer.
const WINDOW_WARM_OFFSET := Vector2(-20000, 0)
## Idle warming polls the deferred owner rather than awaiting its internal
## deliveries: one timer owned by this shell drives every warm and every retry.
const WINDOW_WARM_POLL_SECONDS := 0.05
## Warm-retained artwork is soft-retained in the shared MediaCache. Once the
## cache is past three fifths of its limit, stop starting new warm targets so a
## background convenience cannot crowd out combat and interface art.
const WINDOW_WARM_CACHE_NUMERATOR := 3
const WINDOW_WARM_CACHE_DENOMINATOR := 5

## One on-demand page the shell prepares while the player idles on its page.
class WarmTarget:
	var kind: int
	var page: int

	func _init(target_kind: int, target_page: int) -> void:
		kind = target_kind
		page = target_page


## One hidden surface of a warming page (the 回忆挑战赛 overlays, a 礼包 说明
## page) whose authored visibility is restored when the warm ends.
class WarmSurface:
	var node: CanvasItem
	var authored_visible: bool

	func _init(item: CanvasItem, authored: bool) -> void:
		node = item
		authored_visible = authored

signal bag_requested
signal storage_requested
signal page_changed
## Fixed surfaces the scene authors once. `Page` is the shell's navigation vocabulary;
## this map is the true boundary between it and the node names.
enum Screen { LOGIN, SERVERS, HOME, LADDER, MATCHING }
const SCREEN_NODES: Dictionary[int, String] = {
	Screen.LOGIN: "LoginScreen",
	Screen.SERVERS: "ServersScreen",
	Screen.HOME: "HomeScreen",
	Screen.LADDER: "LadderScreen",
	Screen.MATCHING: "MatchingScreen",
}
signal login_conflict_visibility_changed
signal session_notice_visibility_changed
## A lazily mounted window entered or left the tree. The root owns the deferred
## image observers and the input gate, so it follows these instead of the shell
## holding a second reference to either.
signal lazy_view_mounted(view: Node)
signal lazy_view_unmounting(view: Node)
signal priority_context_changed
## Scenes/OfficialShell.tscn projected into one record; the shell never declares the node paths.
var _view: RocoEdgeOfficialShellSceneBindings
var _screens: Dictionary[int, RocoEdgeOfficialShellScreen] = {}
var _host: Variant = null
# Every connection the shell makes while bound goes through this, so `_unbind_host()` replays
# what was actually connected instead of a second hand-written copy of the list.
var _binding := RocoEdgeHostBinding.new()
# Ports stay on the shell so a window mounted after `bind()` still receives the
# current host adapters instead of the discarded locals the eager path used.
var _mail_port: RocoEdgeMailPort = null
var _shop_port: RocoEdgeShopPort = null
var _market_port: RocoEdgeMarketPort = null
var _series_port: RocoEdgeSeriesPort = null
var _spirit_book_port: RocoEdgeSpiritBookPort = null
var _gift_daily_login_port: RocoEdgeGiftPort = null
var _gift_online_time_port: RocoEdgeGiftPort = null
var _gift_consumption_port: RocoEdgeGiftPort = null
var _memory_challenge_port: RocoEdgeMemoryChallengePort = null
# One wiring record per mounted window instance; erased on unmount so a remount
# connects to its new instance exactly once.
var _page_wiring: Dictionary[int, bool] = {}
var _catalog: RocoEdgeOfficialCatalog
var _combat: RocoEdgeCombatClient
var _ladder_client: RocoEdgeLadderClient
var _page := RocoEdgeOfficialShellSnapshot.Page.LOGIN
var _rendered_page := RocoEdgeOfficialShellSnapshot.Page.LOGIN
var _rendered_matching := false
var _server := RocoEdgeShellServerFlow.new()
var _login := RocoEdgeShellLoginFlow.new()
var _ladder := RocoEdgeShellLadderOrchestration.new()
var _ladder_panels_binding := RocoEdgeHostBinding.new()
var _system_panel_binding := RocoEdgeHostBinding.new()
var _system_panel_opened := false
var _books := false
var _shop := false
# The host publishes STOPPING while the tree is still alive and its clients
# forward that phase. The shell must stop presenting a session that is being
# destroyed (see `begin_quit`).
var _quitting := false
# The HOME rail can open any on-demand window in one press, so the shell starts
# those scene loads on the loader's worker threads once the player is in-game.
var _windows_prefetched := false
var _warmup_suspended := false
var _collecting_prefetch := false
# The deferred-art owner is root-owned; the shell only asks it whether an
# on-demand window's art has settled while it pre-warms that page off-screen.
var _deferred_ui: RocoEdgeDeferredUiImages = null
# Warm state: one target at a time, queued per page, with one shell-owned timer
# doing readiness polling and retries. The timer also waits out a visible
# window's own pending art so background warm never delays what is on screen.
var _warm_queue: Array[WarmTarget] = []
var _warm_active: WarmTarget = null
var _warm_page: RocoEdgeOfficialWindow = null
var _warm_origin := Vector2.ZERO
var _warm_started_msec := 0
var _warm_observations := 0
var _warm_last_frame := -1
var _warm_timer: Timer = null
var _warm_surfaces: Array[WarmSurface] = []
## Kinds prepared once for this host. Static artwork is retained by MediaCache;
## the flag only stops the shell from re-warming the same page every render.
var _warmed_kinds: Dictionary[int, bool] = {}
var _free_pvp := RocoEdgeShellFreePvpFlow.new()
var _account_identity := ""
var _display_name_fallback_warned := false
# Android 的 QQ 一键登录由 v2 插件把一次性 code 交回来；插件缺失时整条路径保持关闭。
var _android_login := RocoEdgeShellAndroidQqLogin.new()
signal recordings_requested
signal recording_requested(id: String)

func _ready() -> void:
	_view = RocoEdgeOfficialShellSceneBindings.bind(self)
	_warm_timer = $WindowWarmTimer as Timer
	_warm_timer.wait_time = WINDOW_WARM_POLL_SECONDS
	_warm_timer.timeout.connect(_on_warm_tick)
	# On-demand windows are authored as slots. The slot's `mounted` signal fires
	# synchronously inside `ensure_mounted`, so projection, wiring and port
	# binding all finish before the caller can open the page.
	for kind: int in WindowKind.all():
		var slot := _view.window_slot(kind)
		if slot == null: continue
		slot.mounted.connect(_on_window_mounted)
		slot.unmounting.connect(_on_window_unmounting)
	_login.setup(_view.auth_dialog, Callable(self, "_active_host"), Callable(self, "_render"))
	_login.authenticated.connect(_on_login_authenticated)
	_view.login_conflict.visibility_changed.connect(func() -> void: login_conflict_visibility_changed.emit())
	_view.session_notice.visibility_changed.connect(func() -> void: session_notice_visibility_changed.emit())
	_view.auth_dialog.qr_cancel_requested.connect(_login.cancel_qr)
	_view.ladder_failure.retry_requested.connect(func() -> void: _on_action("Match"))
	_view.ladder_notice.confirmed.connect(_ladder.close_notice.bind(true))
	_view.ladder_notice.canceled.connect(_ladder.close_notice.bind(false))
	for screen_key: int in SCREEN_NODES:
		var screen: RocoEdgeOfficialShellScreen = _view.canvas.get_node(SCREEN_NODES[screen_key])
		screen.bind_scene()
		screen.visible = false
		screen.action_requested.connect(_on_action)
		_screens[screen_key] = screen
	_server.setup(
		_screen(Screen.SERVERS) as RocoEdgeOfficialServersScreen,
		Callable(self, "_active_host"),
		Callable(self, "_render"),
		Callable(self, "_active_catalog"),
		Callable(self, "_server_loading_visible")
	)
	_ladder.setup(
		Callable(self, "_current_ladder_panels"),
		Callable(self, "ensure_ladder_panels"),
		_view.ladder_failure,
		_view.ladder_notice,
		Callable(self, "_active_ladder_client"),
		Callable(self, "_active_host"),
		Callable(self, "_render"),
		Callable(self, "_ladder_page_active")
	)
	_ladder.reconnect_requested.connect(_on_ladder_reconnect_requested)
	_view.auth_dialog.qr_requested.connect(_login.begin_qr); _view.auth_dialog.passwordless_requested.connect(_login.import_key); _view.auth_dialog.local_qq_probe_requested.connect(_login.probe_local_qq); _view.auth_dialog.local_qq_login_requested.connect(_login.login_local_qq)
	_android_login.setup(_view.auth_dialog)
	_view.auth_dialog.android_quick_login_requested.connect(_android_login.start)
	_view.auth_dialog.android_quick_login_cancel_requested.connect(_android_login.cancel)
	_view.auth_dialog.android_quick_login_settings_requested.connect(_android_login.open_settings)
	_view.versus_menu.ladder_requested.connect(func() -> void: _on_action("Ladder"))
	_view.versus_menu.series_requested.connect(_open_series)
	_view.versus_menu.free_pvp_requested.connect(_open_free_pvp)
	_view.versus_menu.memory_challenge_requested.connect(func() -> void: _open_window(WindowKind.Kind.MEMORY_CHALLENGE))
	_view.versus_menu.back_requested.connect(func() -> void: _page = RocoEdgeOfficialShellSnapshot.Page.HOME; _render())
	_free_pvp.setup(
		_view.free_pvp_arena,
		_view.free_pvp_invite,
		_view.free_pvp_waiting,
		Callable(self, "_active_host"),
		Callable(self, "_free_pvp_page_open"),
		Callable(self, "_free_pvp_page_active")
	)
	_free_pvp.back_requested.connect(_on_free_pvp_back)
	_view.free_pvp_arena.challenge_requested.connect(_free_pvp.challenge)
	_view.free_pvp_arena.refresh_requested.connect(_free_pvp.request_players)
	_view.free_pvp_arena.snapshot_requested.connect(_free_pvp.read_players)
	_view.free_pvp_arena.back_requested.connect(_free_pvp.on_back)
	_view.free_pvp_invite.answer_requested.connect(_free_pvp.answer_invite)
	_view.free_pvp_waiting.cancel_requested.connect(_free_pvp.on_waiting_cancel)
	resized.connect(_fit_canvas); _fit_canvas()

func bind(runtime_host: Variant, combat: RocoEdgeCombatClient, ladder_client: RocoEdgeLadderClient, catalog: RocoEdgeOfficialCatalog) -> void:
	if _host == runtime_host and _combat == combat and _ladder_client == ladder_client and _catalog == catalog:
		return
	_unbind_host()
	_host = runtime_host; _combat = combat; _ladder_client = ladder_client
	if _view.series_panels != null:
		_view.series_panels.set_catalog(catalog)
	if _view.system_panel != null:
		_view.system_panel.bind(runtime_host)
	_view.updater.bind(runtime_host)
	# The record-shaped windows bind typed ports rather than the host itself -- mail, shop, market,
	# series, the three 礼包 leaves and the 图鉴. Their adapters are the only GDScript that reads the
	# extension's native records of those kinds; a check binds its own port to the same windows. A
	# non-native fixture host (the shell's ladder walks use one) has no replies of those kinds to
	# answer with, so the windows stay in their host-less mode.
	var native_host: RocoEdgeRuntimeHost = runtime_host as RocoEdgeRuntimeHost
	_mail_port = null
	_shop_port = null
	_market_port = null
	_series_port = null
	_spirit_book_port = null
	_gift_daily_login_port = null
	_gift_online_time_port = null
	_gift_consumption_port = null
	_memory_challenge_port = null
	if native_host != null:
		_mail_port = RocoEdgeMailHostAdapter.new(native_host)
		_shop_port = RocoEdgeShopHostAdapter.new(native_host)
		_market_port = RocoEdgeMarketHostAdapter.new(native_host)
		_series_port = RocoEdgeSeriesHostAdapter.new(native_host)
		_spirit_book_port = RocoEdgeSpiritBookHostAdapter.new(native_host)
		# One adapter per leaf: each window's own bind(null) must detach only its own host
		# observations, so no three-way ownership of a shared adapter.
		_gift_daily_login_port = RocoEdgeGiftHostAdapter.new(native_host)
		_gift_online_time_port = RocoEdgeGiftHostAdapter.new(native_host)
		_gift_consumption_port = RocoEdgeGiftHostAdapter.new(native_host)
		_memory_challenge_port = RocoEdgeMemoryChallengeHostAdapter.new(native_host)
	if _view.series_panels != null:
		_view.series_panels.bind(_series_port)
	_catalog = catalog
	# Mounted windows bind now; an unmounted one binds when its slot mounts.
	for kind: int in WindowKind.all():
		_bind_window(kind, _view.current_window(kind))
	_view.problem_feedback.bind(runtime_host)
	_view.login_conflict.bind(runtime_host)
	for screen: RocoEdgeOfficialShellScreen in _screens.values():
		screen.bind_assets(runtime_host)
	# The catalog is handed down from the composition root, never defaulted here: a
	# `null` default let a caller skip it, and every screen below then kept the empty
	# instance it was constructed with and re-parsed the archived JSON for itself.
	_catalog = catalog
	if _view.ladder_panels != null:
		_bind_ladder_panels(_view.ladder_panels)
	for screen: RocoEdgeOfficialShellScreen in _screens.values():
		screen.set_catalog(catalog)
	_binding.connect_to(_host, &"account_state_changed", _on_account_state_changed)
	# Preparation and other quick actions block a new match; re-render when their
	# admission changes so the authored Match button cannot stay stale.
	if _host.has_signal("quick_actions_changed"): _binding.connect_to(_host, &"quick_actions_changed", _render)
	_binding.connect_to(_host, &"auth_state_ready", _on_auth_state)
	_binding.connect_to(_host, &"qr_login_started", _login.on_qr_started)
	_binding.connect_to(_host, &"qr_login_status_changed", _login.on_qr_status)
	_binding.connect_to(_host, &"qr_login_authenticated", _login.on_qr_authenticated)
	_binding.connect_to(_host, &"local_qq_probe_ready", _login.on_local_qq_probe)
	_binding.connect_to(_host, &"server_directory_ready", _server.on_directory)
	_binding.connect_to(_host, &"server_recommendations_ready", _server.on_recommendations)
	_binding.connect_to(_host, &"role_detail_ready", _on_role_detail)
	_binding.connect_to(_host, &"mail_received", _on_mail_received)
	_binding.connect_to(_host, &"account_wallet_ready", _on_wallet)
	_binding.connect_to(_host, &"login_conflict_required", _on_conflict)
	_binding.connect_to(_host, &"session_snapshot_ready", _on_session_snapshot)
	_binding.connect_to(_host, &"session_command_failed", _on_command_failed)
	_binding.connect_to(_host, &"pet_roster_ready", _on_ladder_pet_roster_ready)
	_binding.connect_to(_host, &"free_pvp_arena_ready", _free_pvp.on_arena_ready)
	_binding.connect_to(_host, &"free_pvp_arena_outside", _free_pvp.on_arena_outside)
	_binding.connect_to(_host, &"free_pvp_scene_changed", _free_pvp.on_scene_changed)
	_binding.connect_to(_host, &"free_pvp_scene_entered", _free_pvp.on_scene_entered)
	_binding.connect_to(_host, &"free_pvp_invite_received", _free_pvp.on_invite_received, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"free_pvp_pending_invite", _free_pvp.on_invite)
	_binding.connect_to(_host, &"free_pvp_invite_closed", _free_pvp.on_invite_closed, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"free_pvp_invite_failed", _free_pvp.on_invite_failed, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"free_pvp_command_completed", _free_pvp.on_command_completed, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"free_pvp_command_failed", _free_pvp.on_command_failed, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"free_pvp_wait_overtime", _free_pvp.on_wait_overtime, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"free_pvp_wait_failed", _free_pvp.on_wait_failed, CONNECT_DEFERRED)
	_binding.connect_to(_ladder_client, &"exchange_refresh_failed", _ladder.on_exchange_refresh_failed)
	_binding.connect_to(_combat, &"changed", _render)
	_binding.connect_to(_ladder_client, &"changed", _on_ladder_changed)
	_binding.connect_to(_ladder_client, &"request_failed", _ladder.on_failure)
	_render()
	_android_login.bind(_host)

func _unbind_host() -> void:
	_stop_window_warm(true)
	_binding.disconnect_all()
	_android_login.unbind()
	_server.reset_for_unbind()
	_ladder.reset_for_unbind()
	_reclaim_system_panel()
	_view.updater.bind(null)
	for kind: int in WindowKind.all():
		_unbind_window(kind)
	_view.problem_feedback.close()
	_view.problem_feedback.bind(null)
	_view.login_conflict.bind(null)
	_view.server_loading.close()
	_view.session_notice.close()
	_reclaim_ladder_panels()
	_reclaim_series_panels()
	for screen: RocoEdgeOfficialShellScreen in _screens.values():
		screen.bind_assets(null)
	_host = null
	_combat = null
	_ladder_client = null
	_detach_ports()
	_free_pvp.unbind()


## `bind()` creates a port for every record-shaped window, including ones that never
## mount; those never called `bind(null)` to detach it. A window that did mount has
## already detached its adapter and dropped the shell's reference in `_unbind_window`,
## so this pass is what retires the rest.
func _detach_ports() -> void:
	if _mail_port != null: _mail_port.detach()
	if _shop_port != null: _shop_port.detach()
	if _market_port != null: _market_port.detach()
	if _series_port != null: _series_port.detach()
	if _spirit_book_port != null: _spirit_book_port.detach()
	if _gift_daily_login_port != null: _gift_daily_login_port.detach()
	if _gift_online_time_port != null: _gift_online_time_port.detach()
	if _gift_consumption_port != null: _gift_consumption_port.detach()
	if _memory_challenge_port != null: _memory_challenge_port.detach()
	_mail_port = null
	_shop_port = null
	_market_port = null
	_series_port = null
	_spirit_book_port = null
	_gift_daily_login_port = null
	_gift_online_time_port = null
	_gift_consumption_port = null
	_memory_challenge_port = null

func _exit_tree() -> void:
	_abandon_window_warm()
	# The quit path already granted the slots the host-stopped cleanup window
	# through `quit_cleanup_ready()`; opening a fresh blocking deadline here
	# only extends an already-overdue exit. Keep the synchronous drain for
	# non-quit teardown, where nothing else owns the in-flight loader requests.
	if not _quitting:
		_drain_window_prefetch()
	unbind()


## Prefetched window scenes are loader-thread requests with no cancel API. Let
## them finish under one bounded deadline before the engine tears the tree down,
## so a close/login switch while HOME prefetches does not abort a scene parse.
func _drain_window_prefetch() -> void:
	if _view == null:
		return
	var deadline := Time.get_ticks_msec() + 2000
	for kind: int in WindowKind.all():
		var slot := _view.window_slot(kind)
		if slot == null:
			continue
		var remaining := deadline - Time.get_ticks_msec()
		if remaining <= 0:
			break
		slot.drain_prefetch(remaining)

func unbind() -> void:
	_unbind_host()

func begin_manual_login() -> void:
	# Bootstrap may finish after the splash and a manual-open intent. Enable
	# that existing dialog without replacing the user's visibility choice.
	if RocoEdgeHostBinding.require_host(_host, self, "begin_manual_login"):
		_host.reset_account_presentation()
	_page = RocoEdgeOfficialShellSnapshot.Page.LOGIN
	_render()

func refresh() -> void:
	_render()
	_view.login_conflict.refresh()
	_free_pvp.refresh()


## A lost session keeps the authenticated account presentation, so HOME can
## still list and open the local battle records without a server. The caller
## returns the game module to its shell surface first; this just selects the
## page. A hidden shell paints it when that surface pass refreshes the shell.
func show_home_after_disconnect() -> void:
	_page = RocoEdgeOfficialShellSnapshot.Page.HOME
	_render()

func window_title() -> String:
	match _page:
		RocoEdgeOfficialShellSnapshot.Page.SERVERS: return "roco-edge · 选服"
		RocoEdgeOfficialShellSnapshot.Page.HOME: return "roco-edge · 主界面"
		RocoEdgeOfficialShellSnapshot.Page.VERSUS: return "roco-edge · 对战"
		RocoEdgeOfficialShellSnapshot.Page.FREE_PVP: return "roco-edge · 自由对战"
		RocoEdgeOfficialShellSnapshot.Page.LADDER: return "roco-edge · 天梯赛"
		RocoEdgeOfficialShellSnapshot.Page.SERIES: return "roco-edge · 系别排位赛"
	return "roco-edge · 登录"

## `keep_free_pvp_invite` is set when the bag/storage takes the stage: the
## invitation is the one shell modal that outlives the shell surface. Combat,
## replay, teardown and every other transition still close it.
func suspend(keep_free_pvp_invite := false) -> void:
	_free_pvp.suspend()
	_reclaim_system_panel()
	_view.updater.close()
	_close_window(WindowKind.Kind.SPIRIT_BOOK)
	_close_window(WindowKind.Kind.MAIL)
	_close_window(WindowKind.Kind.SHOP)
	_close_window(WindowKind.Kind.MARKET)
	_close_gifts()
	_stop_window_warm(false)
	_view.problem_feedback.close()
	_view.server_loading.close()
	_view.login_conflict.hide()
	_view.session_notice.close()
	_view.ladder_failure.close()
	_view.ladder_notice.close()
	_view.auth_dialog.hide()
	_reclaim_ladder_panels()
	_reclaim_series_panels()
	if not keep_free_pvp_invite:
		_view.free_pvp_invite.close()
	_view.free_pvp_arena.set_polling(false)

## The window is closing: the host publishes STOPPING while the tree is still
## alive, and its clients forward that phase. A stopping host cannot answer
## definitions, so repainting here would post misleading "official data not
## loaded" warnings for a screen that is already going away. Teardown still
## runs through `_exit_tree`.
func begin_quit() -> void:
	if _quitting:
		return
	_quitting = true
	_stop_window_warm(false)
	# No further window will be opened. Stop the idle warm and let the close
	# path settle the already-started prefetches while frames still run; once
	# quitting, `_exit_tree` no longer opens a fresh blocking drain.
	_abandon_window_warm()
	_view.free_pvp_arena.set_polling(false)


## Restore rendering if an update-restart shutdown failed and the window stays open.
func cancel_quit() -> void:
	if not _quitting:
		return
	_quitting = false
	_render()


## Advance the window prefetches the shell started under its idle warm. Called
## each frame by the root while the host is stopping; true when all slots have
## settled their loader request.
func quit_cleanup_ready() -> bool:
	if _view == null:
		return true
	var ready := true
	for kind: int in WindowKind.all():
		var slot := _view.window_slot(kind)
		if slot != null and not slot.settle_prefetch():
			ready = false
	return ready


func resume_after_pet_page() -> void:
	# Pet views suspend this shell; its current page remains the return destination.
	_refresh_lineup_surfaces()
	# The memory challenge window is the page that sends players to the pet entry, and its
	# lineup gate reads the last `0x0B066D` reply. Changing pets there leaves that reply stale,
	# so a match attempt would be judged against the previous lineup. Re-read on the way back.
	var memory := window(WindowKind.Kind.MEMORY_CHALLENGE) as RocoEdgeOfficialMemoryChallenge
	if memory != null and memory.visible and not memory.warming:
		memory.resume_after_pet_page()
	_render()


## The bag edits the carried lineup, but every matchup surface projects its own last status
## reply. Re-read only the surface the player is returning to, so its pets and match gate do
## not stay on the pre-edit team. The ladder window itself reports its copy completion; this
## covers the bag path, including the series page that has no other re-entry read.
func _refresh_lineup_surfaces() -> void:
	if _host == null or not _host.account_session_online():
		return
	if _page == RocoEdgeOfficialShellSnapshot.Page.SERIES:
		if _view.series_panels != null and _view.series_panels.visible:
			_view.series_panels.refresh_status()
		return
	if _page == RocoEdgeOfficialShellSnapshot.Page.LADDER:
		_ladder_client.refresh()
func _screen(key: int) -> RocoEdgeOfficialShellScreen:
	return _screens[key]

func _render() -> void:
	if _quitting or _host == null or _combat == null or not visible: return
	if _page == RocoEdgeOfficialShellSnapshot.Page.HOME:
		_prefetch_windows()
	var previous_page := _page
	var session_online: bool = _host.account_session_online()
	var authenticated: bool = _host.account_authenticated()
	if authenticated and session_online and _page in [RocoEdgeOfficialShellSnapshot.Page.LOGIN, RocoEdgeOfficialShellSnapshot.Page.SERVERS] and not _host.account_login_pending():
		_page = RocoEdgeOfficialShellSnapshot.Page.HOME
	elif authenticated and not session_online and not _host.account_session_disconnected():
		_page = RocoEdgeOfficialShellSnapshot.Page.SERVERS
	elif not authenticated and _page != RocoEdgeOfficialShellSnapshot.Page.LOGIN:
		_page = RocoEdgeOfficialShellSnapshot.Page.LOGIN
	_view.updater.get_node("Entry").visible = _page in [RocoEdgeOfficialShellSnapshot.Page.LOGIN, RocoEdgeOfficialShellSnapshot.Page.SERVERS]
	if _page != RocoEdgeOfficialShellSnapshot.Page.LADDER:
		_view.ladder_failure.close()
		_view.ladder_notice.close()
	_dismiss_page_windows(_page)
	if _page == RocoEdgeOfficialShellSnapshot.Page.HOME \
			or _page == RocoEdgeOfficialShellSnapshot.Page.VERSUS:
		_schedule_page_warm(_page)
	var key := Screen.LOGIN
	var on_ladder := false
	match _page:
		RocoEdgeOfficialShellSnapshot.Page.SERVERS: key = Screen.SERVERS
		RocoEdgeOfficialShellSnapshot.Page.HOME, RocoEdgeOfficialShellSnapshot.Page.VERSUS, RocoEdgeOfficialShellSnapshot.Page.FREE_PVP, RocoEdgeOfficialShellSnapshot.Page.SERIES:
			key = Screen.HOME
		RocoEdgeOfficialShellSnapshot.Page.LADDER:
			key = Screen.LADDER
			on_ladder = true
	var screen := _screen(key)
	var matching: RocoEdgeOfficialShellScreen = _screen(Screen.MATCHING) if on_ladder and _ladder_client.phase() in [RocoEdgeLadderPhase.MATCHING, RocoEdgeLadderPhase.CANCELLING] else null
	for surface: RocoEdgeOfficialShellScreen in _screens.values():
		var showing: bool = surface == screen or surface == matching
		if surface.visible != showing:
			surface.visible = showing
	# 系别赛每个页面自带官方背景板；继续叠一层 Versus 背景只会藏在 Home
	# 屏幕后面，还会把“背景来自哪里”变得不清楚。
	_view.canvas.get_node("VersusBackground").visible = _page == RocoEdgeOfficialShellSnapshot.Page.LADDER
	_view.versus_menu.visible = _page == RocoEdgeOfficialShellSnapshot.Page.VERSUS
	var on_series: bool = _page == RocoEdgeOfficialShellSnapshot.Page.SERIES
	if on_series:
		var series_panels := _ensure_series_panels()
		if series_panels != null and not series_panels.visible:
			series_panels.open()
	else:
		_reclaim_series_panels()
	_view.free_pvp_arena.visible = _page == RocoEdgeOfficialShellSnapshot.Page.FREE_PVP
	_view.free_pvp_arena.set_polling(_page == RocoEdgeOfficialShellSnapshot.Page.FREE_PVP and visible)
	if _page != RocoEdgeOfficialShellSnapshot.Page.FREE_PVP or (_combat != null and _combat.is_active()):
		_view.free_pvp_waiting.close()
	var snapshot := _snapshot()
	# 回忆挑战赛不在活动目录里也能查询，所以入口只按「在线且角色已就绪」判断；活动是否开放
	# 由窗口打开时的查询回答，不做静态目录判断，也不在这一页额外探测。
	var memory_available: bool = session_online and not snapshot.account.display_name.is_empty()
	_view.versus_menu.set_memory_available(
		memory_available,
		"" if memory_available else "登录并进入服务器后可用")
	if _view.series_panels != null:
		_view.series_panels.set_account_vip(snapshot.account.is_vip)
		_view.series_panels.set_account_display_name(snapshot.account.display_name)
	screen.apply(snapshot, _books, _shop)
	if _view.ladder_panels != null:
		_view.ladder_panels.update_snapshot()
	if on_ladder:
		_ladder.maybe_prompt_season_reward(snapshot.ladder.status if snapshot.ladder != null else null)
	else:
		_reclaim_ladder_panels()
	if matching != null:
		matching.apply(snapshot)
	_view.server_loading.visible = _page == RocoEdgeOfficialShellSnapshot.Page.SERVERS and snapshot.busy and _host.account_conflict_decision_id() == 0
	_view.auth_dialog.render(_host.account_auth_phase(), _host.account_local_accounts(), _host.account_last_error(), _host.pending_operation(RocoEdgeRequestOperation.AUTH_PROBE_LOCAL_QQ))
	if _page != RocoEdgeOfficialShellSnapshot.Page.LOGIN:
		_view.auth_dialog.close()
	elif previous_page != RocoEdgeOfficialShellSnapshot.Page.LOGIN and _host.account_auth_phase() != RocoEdgeAuthPhase.SIGNED_OUT:
		_view.auth_dialog.open()
	var is_matching := matching != null
	if _page != _rendered_page or is_matching != _rendered_matching:
		_rendered_page = _page
		_rendered_matching = is_matching
		page_changed.emit()


## A page owns the windows opened from it. Leaving that page is the end of their lifecycle:
## close and reclaim them instead of painting them over the next page. The memory challenge
## window belongs to 对战 — returning to the main view, 重登 or an offline fallback must not
## leave it on screen. A combat only suspends the shell and keeps the page at VERSUS, so the
## window survives until its battle result arrives.
func _dismiss_page_windows(page: int) -> void:
	_discard_warm_outside_page(page)
	if page != RocoEdgeOfficialShellSnapshot.Page.HOME:
		_reclaim_system_panel()
		_close_window(WindowKind.Kind.SPIRIT_BOOK)
		_close_window(WindowKind.Kind.MAIL)
		_close_window(WindowKind.Kind.SHOP)
		_close_window(WindowKind.Kind.MARKET)
		_close_gifts()
	if page != RocoEdgeOfficialShellSnapshot.Page.VERSUS:
		_close_window(WindowKind.Kind.MEMORY_CHALLENGE)


func shortcut_settings() -> RocoEdgeControlSettingsPanel:
	return _view.system_panel.shortcut_settings() if _view.system_panel != null else null


func open_diagnostics() -> void:
	_view.problem_feedback.open()


## The dialog the root mirrors for its own input gate; it stays scene-owned and the shell owns
## the projection the root may ask through.
func problem_feedback() -> RocoEdgeDiagnosticDialog:
	return _view.problem_feedback

func updater() -> RocoEdgeUpdaterPanel:
	return _view.updater


func diagnostics_blocks_input() -> bool:
	return _view.problem_feedback.is_visible_in_tree()


func login_conflict_blocks_input() -> bool:
	return _view.login_conflict.is_visible_in_tree()


## The free-PvP invitation is authored on the shell root, above the canvas, so the
## shell page subtree can stay hidden while the modal outlives the shell surface.
## The module keeps the root visible over the bag/storage pages while this is true.
## Its authored z_index (1000) clears the bag's nested 300-level panels, their 400-z
## tooltips and the storage page.
func free_pvp_invite_visible() -> bool:
	return _view != null and _view.free_pvp_invite != null and _view.free_pvp_invite.visible


## The shell's own pages hide while the root is retained only for the free-PvP
## invitation over the bag/storage. Keeping them out of the visible tree preserves
## the hidden-consumer release of their deferred art and pointer/input ownership.
func set_shell_pages_visible(pages_visible: bool) -> void:
	if _view != null:
		_view.canvas.visible = pages_visible


## Root back-chain owner. It runs before the game owner because the invitation draws
## above the bag/storage surfaces, so it must answer the press before the game closes
## the surface underneath. It stays inert unless the invitation itself is visible, so
## the rest of the shell's back order is unchanged. Layers the shell ranks above the
## invitation keep the press whenever both are visible.
func free_pvp_invite_back() -> bool:
	if _view == null or _view.free_pvp_invite == null or not _view.free_pvp_invite.is_visible_in_tree():
		return false
	if _back_above_free_pvp_invite():
		return true
	if _view.auth_dialog.back():
		return true
	return _view.free_pvp_invite.back()


func quick_actions_priority_controls() -> Array[Control]:
	var controls: Array[Control] = [_view.auth_dialog, _view.login_conflict, _view.session_notice, _view.free_pvp_invite, _view.ladder_notice, _view.ladder_failure]
	if _view.ladder_panels != null:
		controls.append(_view.ladder_panels)
	if _view.system_panel != null:
		controls.append_array(_view.system_panel.quick_actions_priority_controls())
	for kind: int in [
		WindowKind.Kind.SPIRIT_BOOK, WindowKind.Kind.MAIL,
		WindowKind.Kind.SHOP, WindowKind.Kind.MARKET,
		WindowKind.Kind.MEMORY_CHALLENGE,
	]:
		var page := _view.current_window(kind)
		if page != null and not page.warming: controls.append(page)
	for gift: RocoEdgeOfficialWindow in _view.gifts:
		if not gift.warming: controls.append(gift)
	controls.append(_view.problem_feedback)
	controls.append(_view.updater.dialog())
	return controls


## Android's back gesture walks the authored layers from the top down. `true` means one layer
## consumed the press; the root only arms its quit confirmation when every owner, this shell
## included, says false.
func back() -> bool:
	if _view == null or not is_visible_in_tree():
		return false
	if _back_above_free_pvp_invite():
		return true
	if _view.auth_dialog.back():
		return true
	if _view.free_pvp_invite.back():
		return true
	if _back_top_window():
		return true
	if _view.ladder_failure.is_visible_in_tree():
		_view.ladder_failure.close()
		return true
	if _view.ladder_panels != null and _view.ladder_panels.is_visible_in_tree():
		_view.ladder_panels.dismiss()
		return true
	if _view.series_panels != null and _view.series_panels.is_visible_in_tree():
		_view.series_panels.go_back()
		return true
	if _server.server_id_dialog_open():
		_server.close_server_id_dialog()
		return true
	return _back_page()


## The shell layers authored above the free-PvP invitation. `back()` walks them here,
## and the root's invitation owner reuses the same order because it runs before the
## rest of the shell chain. Only invoked while the invitation is visible.
func _back_above_free_pvp_invite() -> bool:
	if _view.server_loading.is_visible_in_tree() or _view.login_conflict.is_visible_in_tree():
		return true
	if _view.ladder_notice.is_visible_in_tree():
		_ladder.close_notice(false)
		return true
	if _view.updater.dialog().is_visible_in_tree():
		_view.updater.close()
		return true
	if _view.problem_feedback.is_visible_in_tree():
		_view.problem_feedback.close()
		return true
	return _back_visible_common_alert()


## Alerts are the one surface the shell cannot name: the system panel owns its own prompts,
## so the shared priority list is the only complete inventory.
func _back_visible_common_alert() -> bool:
	for control: Control in quick_actions_priority_controls():
		var alert := control as RocoEdgeOfficialCommonAlert
		if alert != null and alert.back():
			return true
	return false


## Authored sibling order is pointer order, so the last window in the scene closes first.
## The gift leaves are authored after the hub they were opened from.
func _back_top_window() -> bool:
	for index in range(_view.gift_leaves.size() - 1, -1, -1):
		var leaf := _view.gift_leaves[index]
		if leaf.is_visible_in_tree() and not leaf.warming:
			if leaf.back():
				return true
			leaf.close()
			_release_window(_kind_for_slot(leaf.get_parent()))
			return true
	for kind: int in [
		WindowKind.Kind.GIFT_CENTER, WindowKind.Kind.MARKET,
		WindowKind.Kind.SHOP, WindowKind.Kind.MAIL,
		WindowKind.Kind.SPIRIT_BOOK, WindowKind.Kind.MEMORY_CHALLENGE,
	]:
		var page := _view.current_window(kind)
		if page != null and page.is_visible_in_tree() and not page.warming:
			if page.back():
				return true
			if kind == WindowKind.Kind.GIFT_CENTER:
				_close_gifts()
			else:
				page.close()
				_release_window(kind)
			return true
	if _view.system_panel != null and _view.system_panel.is_visible_in_tree():
		_reclaim_system_panel()
		return true
	return false


## Pages below HOME are never a quit target: a false here would let the root's double-back
## escape reach a page that is not the shell's floor.
func _back_page() -> bool:
	match _page:
		RocoEdgeOfficialShellSnapshot.Page.HOME:
			if _shop:
				_shop = false
				_render()
				return true
			if _books:
				_books = false
				_render()
				return true
		RocoEdgeOfficialShellSnapshot.Page.VERSUS:
			_page = RocoEdgeOfficialShellSnapshot.Page.HOME
			_render()
			return true
		RocoEdgeOfficialShellSnapshot.Page.FREE_PVP:
			_free_pvp.on_back()
			return true
		RocoEdgeOfficialShellSnapshot.Page.LADDER:
			var phase := _ladder_client.phase()
			if phase == RocoEdgeLadderPhase.MATCHING:
				_ladder.on_cancel_match()
				return true
			if phase in [RocoEdgeLadderPhase.CANCELLING, RocoEdgeLadderPhase.ENTERING]:
				return true
			_page = RocoEdgeOfficialShellSnapshot.Page.HOME
			_render()
			return true
		RocoEdgeOfficialShellSnapshot.Page.SERIES, RocoEdgeOfficialShellSnapshot.Page.ONLINE_CONFLICT:
			return true
	return false


## The 图鉴 is opened from the home rail and answers its own pager: which book is open, which
## page of it, and what is on the page are all the host's answers, so the shell only asks for
## the window.
func _open_spirit_book() -> void:
	_open_window(WindowKind.Kind.SPIRIT_BOOK)


## Make one of the three 礼包 windows the window the list is over. The client closes the window it
## opened last as it takes the next one (`winLoad` closes `this.m_win` before it installs the new
## one), so a press on a second row is a swap under the same list and not a second window beside it.
func _show_gift_leaf(kind: int) -> void:
	_preempt_window_warm(kind)
	var leaf := ensure_window(kind)
	if leaf == null:
		return
	for other: RocoEdgeOfficialWindow in _view.gift_leaves:
		if other != leaf:
			other.close()
	leaf.open()
	# The other two rows are one press away from here, so start their artwork
	# while the player is reading the leaf that is already open.
	_schedule_gift_leaf_warm()


## The frame coming down: the hub's list and the window under it are one screen, so either one
## dismissing takes both. That is the client's `closeWin`, which the hub's own close button rides on.
func _close_gifts() -> void:
	for kind: int in WindowKind.gifts():
		_cancel_window_warm_for(kind)
	for gift: RocoEdgeOfficialWindow in _view.gifts:
		gift.close()
	for kind: int in WindowKind.gifts():
		_release_window(kind)


## The mounted window for `kind`, or null. Never mounts: every close/no-op path
## uses this so a render or back press cannot load a window it is only hiding.
func window(kind: int) -> RocoEdgeOfficialWindow:
	return _view.current_window(kind)


## Mount a window on first use. The slot's `mounted` signal is synchronous, so
## projection, wiring and port binding have already run when this returns.
func ensure_window(kind: int) -> RocoEdgeOfficialWindow:
	var slot := _view.window_slot(kind)
	if slot == null:
		return null
	slot.ensure_mounted(_prepare_page)
	return _view.current_window(kind)


func _log_shell_event(event_name: String, detail: String) -> void:
	if _host != null and _host.has_method("report_log"):
		_host.report_log(RocoEdgeRuntimeLogLevel.INFO, "shell: event=%s %s" % [event_name, detail])


func _open_window(kind: int) -> void:
	_preempt_window_warm(kind)
	var page := ensure_window(kind)
	if page != null:
		_log_shell_event("window_opened", "window=%s" % String(WindowKind.slot_name(kind)))
		page.open()
	if kind == WindowKind.Kind.GIFT_CENTER:
		# The hub opens its first leaf immediately; the other rows are the next
		# presses, so prepare them while the player is on the hub.
		_schedule_gift_leaf_warm()


func _close_window(kind: int) -> void:
	_cancel_window_warm_for(kind)
	var page := _view.current_window(kind)
	if page != null and is_instance_valid(page):
		page.close()
	_release_window(kind)


## A closed window is reclaimed, not kept hidden: the mounted page holds its
## subtree and its host observations, and every window re-reads its data on the
## way in. The slot's unmount path retires the binding and detaches the page from
## the shell's projections before the instance is freed.
func _release_window(kind: int) -> void:
	var slot := _view.window_slot(kind)
	if slot != null:
		if slot.is_mounted():
			_log_shell_event("window_closed", "window=%s" % String(WindowKind.slot_name(kind)))
		slot.unmount()


## Every window reports its own close button through `dismissed`; the 礼包 family
## goes as one screen (hub and leaves), the rest reclaim only themselves.
func _on_window_dismissed(kind: int) -> void:
	if kind in WindowKind.gifts():
		_close_gifts()
	else:
		_release_window(kind)


## While the player is idle on HOME every window is one press away, so their
## scenes start loading on the worker threads now and the first press only
## instantiates. Mounting itself stays on demand.
func _prefetch_windows() -> void:
	if _warmup_suspended or _windows_prefetched:
		return
	_windows_prefetched = true
	for kind: int in WindowKind.all():
		var slot := _view.window_slot(kind)
		if slot != null:
			slot.prefetch()


## A memory warning can arrive while an offscreen page is drawing or
## waiting for its loader. Retire the page before MediaCache trims unused
## entries, and collect already-started loader results without blocking.
func set_warmup_suspended(suspended: bool) -> void:
	if _view == null or _quitting: return
	_warmup_suspended = suspended
	if _view.series_panels != null:
		_view.series_panels.set_warmup_suspended(suspended)
	if suspended:
		_stop_window_warm(false)
		_collecting_prefetch = not quit_cleanup_ready()
		if _collecting_prefetch:
			_ensure_warm_timer()
		else:
			_stop_warm_timer_if_idle()


## The deferred-art owner lives on the root; the shell only needs its readiness
## predicate to end a warm as soon as a window's art has settled.
func set_deferred_images(deferred: RocoEdgeDeferredUiImages) -> void:
	_deferred_ui = deferred
	if _view != null and _view.series_panels != null:
		_view.series_panels.set_deferred_images(deferred)
	_pump_window_warm()


## While the player idles on a page, its on-demand windows are one press away.
## Mount each behind the page, show it off-screen long enough for its visible
## consumers to prepare and upload into MediaCache, then reclaim it. The
## prepared images stay cached, so the real open is a cache hit instead of a
## stream. The 回忆挑战赛 window is why this exists: a cold open paints its 25
## payloads one by one over about a second, while a warmed one opens in ~5 ms.
##
## The warm is bounded in three ways: one target at a time, one shell-owned
## timer polling readiness, and a cache ceiling that stops starting new targets
## once the shared MediaCache is past three fifths of its limit. A visible
## window whose own art is still pending always goes first.
func _schedule_page_warm(page: int) -> void:
	if _quitting or _host == null or RocoEdgeDeviceProfile.is_low_ram_mobile():
		return
	match page:
		RocoEdgeOfficialShellSnapshot.Page.HOME:
			_enqueue_window_warm(WindowKind.Kind.MAIL, page)
			_enqueue_window_warm(WindowKind.Kind.GIFT_CENTER, page)
			_enqueue_window_warm(WindowKind.Kind.GIFT_DAILY_LOGIN, page)
		RocoEdgeOfficialShellSnapshot.Page.VERSUS:
			_enqueue_window_warm(WindowKind.Kind.MEMORY_CHALLENGE, page)
	_pump_window_warm()


## The gift leaves other than the one the hub opens first. Reached while the hub
## is on screen, so the player can switch rows without a cold paint.
func _schedule_gift_leaf_warm() -> void:
	if RocoEdgeDeviceProfile.is_low_ram_mobile():
		return
	for kind: int in [
		WindowKind.Kind.GIFT_DAILY_LOGIN,
		WindowKind.Kind.GIFT_ONLINE_TIME,
		WindowKind.Kind.GIFT_CONSUMPTION,
	]:
		_enqueue_window_warm(kind, RocoEdgeOfficialShellSnapshot.Page.HOME)
	_pump_window_warm()


func _enqueue_window_warm(kind: int, page: int) -> void:
	if _warmup_suspended or _warmed_kinds.has(kind) or window(kind) != null:
		return
	if _warm_active != null and _warm_active.kind == kind:
		return
	for target: WarmTarget in _warm_queue:
		if target.kind == kind:
			return
	_warm_queue.append(WarmTarget.new(kind, page))
	_ensure_warm_timer()


## The original idempotent entry point: prepare the 回忆挑战赛 window while the
## player is on 对战. Kept as the named path the shell's checks drive.
func _warm_memory_art() -> void:
	_enqueue_window_warm(
		WindowKind.Kind.MEMORY_CHALLENGE, RocoEdgeOfficialShellSnapshot.Page.VERSUS)
	_pump_window_warm()


func _ensure_warm_timer() -> void:
	if _warm_timer != null and _warm_timer.is_stopped():
		_warm_timer.start()


func _stop_warm_timer_if_idle() -> void:
	if _warm_timer != null and not _collecting_prefetch and _warm_active == null and _warm_queue.is_empty():
		_warm_timer.stop()


func _pump_window_warm() -> void:
	if _warmup_suspended or _collecting_prefetch or _warm_active != null:
		return
	if _quitting or _deferred_ui == null or not is_inside_tree():
		if _warm_timer != null:
			_warm_timer.stop()
		return
	while not _warm_queue.is_empty():
		var target: WarmTarget = _warm_queue[0]
		if target.page != _page \
				or _warmed_kinds.has(target.kind) \
				or window(target.kind) != null:
			_warm_queue.pop_front()
			continue
		if _interactive_window_pending_art() != null:
			_ensure_warm_timer()
			return
		if not _warm_budget_allows():
			_warm_queue.clear()
			_stop_warm_timer_if_idle()
			return
		var slot := _view.window_slot(target.kind)
		if slot == null:
			_warm_queue.pop_front()
			continue
		slot.prefetch()
		if not slot.ready_to_mount():
			# The loader owns the parse; this timer is the retry, so the first
			# open never pays for a synchronous scene load behind a warm.
			_ensure_warm_timer()
			return
		_warm_queue.pop_front()
		if _begin_window_warm(target):
			return
	_stop_warm_timer_if_idle()


## A visible window that is not itself warming and whose artwork is still
## pending. Warming must not take decode slots from it.
func _interactive_window_pending_art() -> RocoEdgeOfficialWindow:
	if _deferred_ui == null:
		return null
	for kind: int in WindowKind.all():
		var page := _view.current_window(kind)
		if page == null or not is_instance_valid(page) or page.warming:
			continue
		if not page.is_visible_in_tree():
			continue
		if not _deferred_ui.is_subtree_ready(page):
			return page
	return null


## Read the shared cache before starting another target. The limit is a soft
## retention policy, not process RSS; this only keeps a background convenience
## from filling the cache combat and the visible UI also draw on.
func _warm_budget_allows() -> bool:
	if _host == null \
			or not _host.has_method("media_resource_bytes") \
			or not _host.has_method("media_cache_limit"):
		return true
	var used := int(_host.media_resource_bytes()) # dynamic: read-only host metric
	var limit := int(_host.media_cache_limit()) # dynamic: read-only host metric
	return limit <= 0 \
		or used * WINDOW_WARM_CACHE_DENOMINATOR <= limit * WINDOW_WARM_CACHE_NUMERATOR


func _begin_window_warm(target: WarmTarget) -> bool:
	var page := ensure_window(target.kind)
	if page == null:
		return false
	_warm_active = target
	_warm_page = page
	_warm_origin = page.position
	_warm_started_msec = Time.get_ticks_msec()
	_warm_observations = 0
	_warm_last_frame = -1
	page.warming = true
	# A warming page must not answer input or run its own timers: it is visible
	# only so Godot lays it out and uploads its art.
	page.process_mode = Node.PROCESS_MODE_DISABLED
	_collect_warm_surfaces(page)
	page.position = _warm_origin + WINDOW_WARM_OFFSET
	page.visible = true
	_ensure_warm_timer()
	return true


## Windows expose the hidden sub-panels whose art shares their warm (the
## 回忆挑战赛 规则/禁赛/兑换/匹配 layers, the 礼包 说明 pages). Showing them
## off-screen prepares their deferred consumers too, instead of leaving the
## first press inside the window to stream them.
func _collect_warm_surfaces(page: RocoEdgeOfficialWindow) -> void:
	_warm_surfaces.clear()
	for node: CanvasItem in page.warm_surfaces():
		if node == null or not is_instance_valid(node):
			continue
		_warm_surfaces.append(WarmSurface.new(node, node.visible))
		node.visible = true


func _restore_warm_surfaces() -> void:
	for surface: WarmSurface in _warm_surfaces:
		if is_instance_valid(surface.node):
			surface.node.visible = surface.authored_visible
	_warm_surfaces.clear()


func _on_warm_tick() -> void:
	if _quitting or not is_inside_tree():
		_abandon_window_warm()
		return
	if _collecting_prefetch:
		_collecting_prefetch = not quit_cleanup_ready()
		if _collecting_prefetch: return
	if _warmup_suspended:
		_warm_timer.stop()
		return
	if _warm_active == null:
		_pump_window_warm()
		return
	if not is_instance_valid(_warm_page) or not _warm_page.is_inside_tree():
		_cancel_window_warm(false)
		return
	var settled: bool = _deferred_ui == null or _deferred_ui.is_subtree_ready(_warm_page)
	var frame := Engine.get_process_frames()
	if frame != _warm_last_frame:
		_warm_last_frame = frame
		_warm_observations += 1
	var expired := RocoEdgeDisplayPacing.load_deadline_expired(
		_warm_started_msec + WINDOW_WARM_DEADLINE_MSEC,
		_warm_observations,
		Time.get_ticks_msec(),
		_warm_started_msec + WINDOW_WARM_DEADLINE_MSEC * 2)
	if settled or expired:
		_finish_window_warm()


## The target is ready (or the deadline bounded it): restore the authored state,
## retire the instance and let the next target start.
func _finish_window_warm() -> void:
	var target := _warm_active
	var page := _warm_page
	_warm_active = null
	_warm_page = null
	_restore_warm_surfaces()
	if is_instance_valid(page):
		page.position = _warm_origin
		page.visible = false
		page.warming = false
		page.process_mode = Node.PROCESS_MODE_INHERIT
	if target != null:
		# A deadline that fired before the owner settled still marks the kind:
		# retrying immediately would only re-stream the same payloads.
		_warmed_kinds[target.kind] = true
		if is_instance_valid(page) and page.is_inside_tree():
			_release_window(target.kind)
	_pump_window_warm()


## A real open takes the page the warm was preparing. Leave it mounted and
## visible so `open()` paints into it; only the off-screen position is undone.
func _take_over_warm_page(kind: int) -> void:
	var page := _warm_page
	_warm_active = null
	_warm_page = null
	_restore_warm_surfaces()
	if is_instance_valid(page):
		page.position = _warm_origin
		page.warming = false
		page.process_mode = Node.PROCESS_MODE_INHERIT
	_warmed_kinds[kind] = true
	_stop_warm_timer_if_idle()
	priority_context_changed.emit()


## Any other open pre-empts the warm: the visible page owns the decode lane.
## The pre-empted target is put back at the front so it resumes when that page
## has settled (or closes).
func _cancel_window_warm(requeue_active: bool) -> void:
	var active := _warm_active
	var page := _warm_page
	_warm_active = null
	_warm_page = null
	_restore_warm_surfaces()
	if is_instance_valid(page):
		page.position = _warm_origin
		page.visible = false
		page.warming = false
		page.process_mode = Node.PROCESS_MODE_INHERIT
	if active != null:
		if requeue_active \
				and active.page == _page \
				and not _warmed_kinds.has(active.kind):
			_warm_queue.push_front(active)
		_release_window(active.kind)
	_stop_warm_timer_if_idle()
	if not _warm_queue.is_empty():
		_ensure_warm_timer()


func _preempt_window_warm(kind: int) -> void:
	for index in range(_warm_queue.size() - 1, -1, -1):
		if _warm_queue[index].kind == kind:
			_warm_queue.remove_at(index)
	if _warm_active == null:
		_stop_warm_timer_if_idle()
		return
	if _warm_active.kind == kind:
		_take_over_warm_page(kind)
	else:
		_cancel_window_warm(true)


## Closing a window also retires any warm for that kind. The page is on its way
## out, so the target is dropped rather than requeued.
func _cancel_window_warm_for(kind: int) -> void:
	for index in range(_warm_queue.size() - 1, -1, -1):
		if _warm_queue[index].kind == kind:
			_warm_queue.remove_at(index)
	if _warm_active != null and _warm_active.kind == kind:
		_cancel_window_warm(false)
	_stop_warm_timer_if_idle()


## Leaving a page ends the warm targets that belonged to it. The active page is
## retired first, so its instance is not left visible under the next screen.
func _discard_warm_outside_page(page: int) -> void:
	for index in range(_warm_queue.size() - 1, -1, -1):
		if _warm_queue[index].page != page:
			_warm_queue.remove_at(index)
	if _warm_active != null and _warm_active.page != page:
		_cancel_window_warm(false)
	_stop_warm_timer_if_idle()


func _stop_window_warm(clear_warmed: bool) -> void:
	_warm_queue.clear()
	if _warm_active != null:
		_cancel_window_warm(false)
	_stop_warm_timer_if_idle()
	if clear_warmed:
		_warmed_kinds.clear()


## Teardown does not need to restore or reclaim the page: the tree is leaving.
func _abandon_window_warm() -> void:
	_warm_queue.clear()
	_warm_active = null
	_warm_page = null
	_warm_surfaces.clear()
	if _warm_timer != null:
		_warm_timer.stop()


func _prepare_page(view: Node) -> void:
	# The page roots author themselves hidden; hiding before add keeps the first
	# frame from painting a window that is about to be opened explicitly.
	var control := view as Control
	if control != null:
		control.visible = false


func _on_window_mounted(view: Node) -> void:
	var kind := _kind_for_slot(view.get_parent())
	if kind < 0:
		return
	var page := _view.attach_window(kind, view)
	if page == null:
		return
	_wire_window(kind, page)
	_bind_window(kind, page)
	lazy_view_mounted.emit(page)


func _on_window_unmounting(view: Node) -> void:
	var kind := _kind_for_slot(view.get_parent())
	if kind < 0:
		return
	# An explicit `unmount()` still has the page in the tree, so retire its host
	# observations first. Teardown has already run the page's own `_exit_tree`.
	var page := _view.current_window(kind)
	if page != null and page == view and page.is_inside_tree():
		_unbind_window(kind)
	_page_wiring.erase(kind)
	_view.detach_window(kind)
	lazy_view_unmounting.emit(view)


func _kind_for_slot(slot: Node) -> int:
	if slot == null:
		return -1
	for kind: int in WindowKind.all():
		if slot.name == WindowKind.slot_name(kind):
			return kind
	return -1


func _wire_window(kind: int, page: RocoEdgeOfficialWindow) -> void:
	if _page_wiring.has(kind):
		return
	_page_wiring[kind] = true
	match kind:
		WindowKind.Kind.MAIL:
			(_view.mail as RocoEdgeOfficialMail).notice_requested.connect(_on_mail_notice)
		WindowKind.Kind.SPIRIT_BOOK:
			var spirit_book := _view.spirit_book as RocoEdgeOfficialSpiritBook
			spirit_book.notice_requested.connect(_on_spirit_book_notice)
			spirit_book.storage_requested.connect(storage_requested.emit)
		WindowKind.Kind.GIFT_CENTER:
			(_view.gift_center as RocoEdgeOfficialGiftCenter).window_requested.connect(_on_action)
		WindowKind.Kind.MEMORY_CHALLENGE:
			(_view.memory_challenge as RocoEdgeOfficialMemoryChallenge).bag_requested.connect(bag_requested.emit)
			(_view.memory_challenge as RocoEdgeOfficialMemoryChallenge).feedback_requested.connect(_open_memory_survey)
	page.dismissed.connect(_on_window_dismissed.bind(kind))


func _on_mail_notice(message: String) -> void:
	_view.session_notice.open_message("邮件", message)


func _on_spirit_book_notice(message: String) -> void:
	_view.session_notice.open_message("图鉴", message)


## The shell's adapter for a record-shaped window, created on first use. A window's own
## `bind(null)` detaches the adapter it was given, so the unmount path below drops the
## shell's reference too: reusing the detached object on the next mount would call a
## null host. A window that was never mounted keeps the port `bind()` created.
func _live_port(kind: int) -> Object:
	var native_host := _host as RocoEdgeRuntimeHost
	if native_host == null:
		return null
	match kind:
		WindowKind.Kind.MAIL:
			if _mail_port == null: _mail_port = RocoEdgeMailHostAdapter.new(native_host)
			return _mail_port
		WindowKind.Kind.SHOP:
			if _shop_port == null: _shop_port = RocoEdgeShopHostAdapter.new(native_host)
			return _shop_port
		WindowKind.Kind.MARKET:
			if _market_port == null: _market_port = RocoEdgeMarketHostAdapter.new(native_host)
			return _market_port
		WindowKind.Kind.SPIRIT_BOOK:
			if _spirit_book_port == null: _spirit_book_port = RocoEdgeSpiritBookHostAdapter.new(native_host)
			return _spirit_book_port
		WindowKind.Kind.GIFT_DAILY_LOGIN:
			if _gift_daily_login_port == null: _gift_daily_login_port = RocoEdgeGiftHostAdapter.new(native_host)
			return _gift_daily_login_port
		WindowKind.Kind.GIFT_ONLINE_TIME:
			if _gift_online_time_port == null: _gift_online_time_port = RocoEdgeGiftHostAdapter.new(native_host)
			return _gift_online_time_port
		WindowKind.Kind.GIFT_CONSUMPTION:
			if _gift_consumption_port == null: _gift_consumption_port = RocoEdgeGiftHostAdapter.new(native_host)
			return _gift_consumption_port
		WindowKind.Kind.MEMORY_CHALLENGE:
			if _memory_challenge_port == null: _memory_challenge_port = RocoEdgeMemoryChallengeHostAdapter.new(native_host)
			return _memory_challenge_port
	return null


func _bind_window(kind: int, page: RocoEdgeOfficialWindow) -> void:
	if page == null:
		return
	match kind:
		WindowKind.Kind.MAIL:
			(_view.mail as RocoEdgeOfficialMail).bind(_live_port(kind) as RocoEdgeMailPort)
		WindowKind.Kind.SHOP:
			(_view.shop_window as RocoEdgeOfficialShop).bind(_live_port(kind) as RocoEdgeShopPort)
		WindowKind.Kind.MARKET:
			(_view.market_window as RocoEdgeOfficialMarket).bind(_live_port(kind) as RocoEdgeMarketPort)
		WindowKind.Kind.SPIRIT_BOOK:
			(_view.spirit_book as RocoEdgeOfficialSpiritBook).bind(_live_port(kind) as RocoEdgeSpiritBookPort, _catalog)
		WindowKind.Kind.GIFT_DAILY_LOGIN:
			(_view.gift_daily_login as RocoEdgeOfficialGiftDailyLogin).bind(_live_port(kind) as RocoEdgeGiftPort)
		WindowKind.Kind.GIFT_ONLINE_TIME:
			(_view.gift_online_time as RocoEdgeOfficialGiftOnlineTime).bind(_live_port(kind) as RocoEdgeGiftPort)
		WindowKind.Kind.GIFT_CONSUMPTION:
			(_view.gift_consumption as RocoEdgeOfficialGiftConsumption).bind(_live_port(kind) as RocoEdgeGiftPort)
		WindowKind.Kind.MEMORY_CHALLENGE:
			(_view.memory_challenge as RocoEdgeOfficialMemoryChallenge).bind(_live_port(kind) as RocoEdgeMemoryChallengePort)
		WindowKind.Kind.GIFT_CENTER:
			pass


func _unbind_window(kind: int) -> void:
	var page := _view.current_window(kind)
	if page == null or not is_instance_valid(page):
		return
	page.close()
	match kind:
		WindowKind.Kind.MAIL:
			(_view.mail as RocoEdgeOfficialMail).bind(null)
			if _mail_port != null: _mail_port.detach(); _mail_port = null
		WindowKind.Kind.SHOP:
			(_view.shop_window as RocoEdgeOfficialShop).bind(null)
			if _shop_port != null: _shop_port.detach(); _shop_port = null
		WindowKind.Kind.MARKET:
			(_view.market_window as RocoEdgeOfficialMarket).bind(null)
			if _market_port != null: _market_port.detach(); _market_port = null
		WindowKind.Kind.SPIRIT_BOOK:
			(_view.spirit_book as RocoEdgeOfficialSpiritBook).bind(null, _catalog)
			if _spirit_book_port != null: _spirit_book_port.detach(); _spirit_book_port = null
		WindowKind.Kind.GIFT_DAILY_LOGIN:
			(_view.gift_daily_login as RocoEdgeOfficialGiftDailyLogin).bind(null)
			if _gift_daily_login_port != null: _gift_daily_login_port.detach(); _gift_daily_login_port = null
		WindowKind.Kind.GIFT_ONLINE_TIME:
			(_view.gift_online_time as RocoEdgeOfficialGiftOnlineTime).bind(null)
			if _gift_online_time_port != null: _gift_online_time_port.detach(); _gift_online_time_port = null
		WindowKind.Kind.GIFT_CONSUMPTION:
			(_view.gift_consumption as RocoEdgeOfficialGiftConsumption).bind(null)
			if _gift_consumption_port != null: _gift_consumption_port.detach(); _gift_consumption_port = null
		WindowKind.Kind.MEMORY_CHALLENGE:
			(_view.memory_challenge as RocoEdgeOfficialMemoryChallenge).bind(null)
			if _memory_challenge_port != null: _memory_challenge_port.detach(); _memory_challenge_port = null
		WindowKind.Kind.GIFT_CENTER:
			pass


func _snapshot() -> RocoEdgeOfficialShellSnapshot:
	var role_detail: RocoEdgeRoleDetail = _host.account_role_detail() if _host.account_role_detail_available() else null
	var session_online: bool = _host.account_session_online()
	var display_name := _account_display_name(role_detail) if session_online else ""
	var ladder_state := _ladder_client.snapshot()
	var ladder_phase := _ladder_client.phase()
	var rooms := _server.room_records(_host.account_server_rooms())
	var recommended := _server.recommended_room()
	var directory := RocoEdgeOfficialShellSnapshot.ServerDirectory.new(
		rooms,
		int(_host.account_server_page_begin()),
		int(_host.account_server_total_rooms()),
		_server.selected_room(),
		recommended.id if recommended != null else 0,
		"%d %s" % [recommended.id, _catalog.server_name(recommended.id)] if recommended != null else "",
		_host.account_server_directory_pending(),
		_host.account_server_recommendations_pending_for_room(_server.requested_directory_first())
	)
	var wallet := RocoEdgeOfficialShellSnapshot.Wallet.new(
		RocoEdgeOfficialShellSnapshot.WalletBalance.from_host(_host.account_wallet_rock_bei_balance()),
		RocoEdgeOfficialShellSnapshot.WalletBalance.from_host(_host.account_wallet_diamond_balance())
	)
	var ladder := RocoEdgeOfficialShellSnapshot.LadderView.new(
		ladder_state.status if ladder_state != null else null,
		ladder_phase,
		int(ladder_state.match_wait_seconds) if ladder_state != null else 0,
		session_online and not _quick_action_blocks_match() and ladder_phase in [RocoEdgeLadderPhase.IDLE, RocoEdgeLadderPhase.READY, RocoEdgeLadderPhase.FAULTED],
		ladder_phase == RocoEdgeLadderPhase.MATCHING,
		ladder_phase in [RocoEdgeLadderPhase.MATCHING, RocoEdgeLadderPhase.CANCELLING]
	)
	var account := RocoEdgeOfficialShellSnapshot.AccountView.new(
		display_name,
		role_detail != null and role_detail.is_vip(),
		RocoEdgeOfficialRoleSnapshot.from_detail(role_detail) if role_detail != null else null
	)
	var status := ""
	if _page == RocoEdgeOfficialShellSnapshot.Page.SERVERS and _host.account_server_directory_pending():
		status = "正在读取服务器目录…"
	elif _page == RocoEdgeOfficialShellSnapshot.Page.LADDER and ladder_phase == RocoEdgeLadderPhase.QUERYING:
		status = "正在读取天梯信息…"
	elif _page != RocoEdgeOfficialShellSnapshot.Page.LADDER:
		status = _host.account_last_error()
	return RocoEdgeOfficialShellSnapshot.new(
		_page, status, _host.account_login_pending(), directory, wallet, ladder, account
	)


## A pending or running quick action owns the roster; a new match would race it.
func _quick_action_blocks_match() -> bool:
	if _host == null or not _host.has_method("quick_actions_running") or not _host.has_method("quick_actions_pending"):
		return false
	return _host.quick_actions_running() or _host.quick_actions_pending()


func _account_display_name(role_detail: RocoEdgeRoleDetail) -> String:
	# Online/combat notifications precede the role-detail response during login.
	# Absence is an availability state, not evidence of a role with an empty nickname.
	if role_detail == null:
		return "角色资料未就绪"
	var nickname := role_detail.nickname()
	if not nickname.is_empty():
		_display_name_fallback_warned = false
		return nickname
	# The official client still paints a name for a role with no nickname; keep that explicit
	# instead of letting the fallback hide an incomplete role projection.
	var uin := int(_host.account_uin())
	var fallback := "账号 %d" % uin if uin > 0 else "小洛克"
	if not _display_name_fallback_warned:
		_display_name_fallback_warned = true
		push_warning("Account nickname is unavailable; the shell shows the explicit fallback %s" % fallback)
	return fallback


func _panels_snapshot() -> RocoEdgeOfficialLadderPanelsSnapshot:
	if _host == null:
		return null
	var state := _ladder_client.snapshot()
	var role_detail: RocoEdgeRoleDetail = _host.account_role_detail() if _host.account_role_detail_available() else null
	var session_online: bool = _host.account_session_online()
	return RocoEdgeOfficialLadderPanelsSnapshot.new(
		_account_display_name(role_detail) if session_online else "",
		int(_host.account_uin()),
		state.task_pending if state != null else false,
		state.status if state != null else null,
		state.rank if state != null else null,
		state.rewards if state != null else null,
		state.exchange if state != null else null
	)

## The shell's own dispatch table. The server page and the ladder modal prefix are matched
## first, exactly as `_on_action` does; the action-contract check compares the authored
## scenes against this list so a metadata string cannot go dead unnoticed.
const HANDLED_ACTIONS := [
	"Login", "Versus", "Ladder", "Pets", "Storage", "Back", "System", "SpiritBook",
	"Mail", "Shop", "Market", "GiftCenter", "GiftDailyLogin", "GiftOnlineTime",
	"GiftConsumption", "ProblemFeedback", "ToggleBooks", "ToggleShop", "Match",
	"CancelMatch", "RecoverAll", "Replay",
]
## Authored controls that deliberately dispatch nothing. `Unavailable` is the home rail's
## disabled placeholder. `CancelOnline` exists only on the online-conflict page, which no
## reachable shell state selects; it is kept authored so the layout still matches the
## official prefab, and pressing it (unreachable today) is a no-op.
const INERT_ACTIONS := ["Unavailable", "CancelOnline"]


func handles_action(binding: String) -> bool:
	if binding.is_empty():
		return false
	if _server.handles_action(binding):
		return true
	if binding.begins_with("LadderModal:"):
		var page := RocoEdgeOfficialLadderPanels.page_from_action(
			binding.trim_prefix("LadderModal:"))
		return page != RocoEdgeOfficialLadderPanels.Page.NONE
	return binding in HANDLED_ACTIONS


func is_inert_action(binding: String) -> bool:
	return binding in INERT_ACTIONS


func _on_action(binding: String) -> void:
	if _view.server_loading.visible or _view.login_conflict.visible:
		return
	# Desktop shortcut and Android gesture share one layer order. The match arm below still
	# answers a Back that reached a hidden shell, which is the pre-gesture behaviour.
	if binding == "Back" and back():
		return
	# The server page owns pagination, its directory reads, the recommendation
	# cursor and both entry paths. The shell only decides when it is this page's
	# turn, so no other branch has to know the room range.
	if _server.handles_action(binding):
		_server.on_action(binding)
		return
	match binding:
		"Login": _view.auth_dialog.open()
		"Versus": _page = RocoEdgeOfficialShellSnapshot.Page.VERSUS; _render()
		"Ladder":
			_page = RocoEdgeOfficialShellSnapshot.Page.LADDER
			_ladder.enter_ladder()
			_render()
		"Pets": bag_requested.emit()
		"Storage": storage_requested.emit()
		"Back": _page = RocoEdgeOfficialShellSnapshot.Page.HOME; _render()
		"System":
			var system := ensure_system_panel()
			if system != null:
				_system_panel_opened = true
				system.open()
		"SpiritBook": _open_spirit_book()
		"Mail": _open_window(WindowKind.Kind.MAIL)
		"Shop": _open_window(WindowKind.Kind.SHOP)
		"Market": _open_window(WindowKind.Kind.MARKET)
		# The four 礼包 pages. The hub is the home rail's own entry; the three behind it are reached
		# from the hub's list and from nowhere else, which is why only the hub is on a screen. The
		# hub asks for one of the three the moment it opens, so the row that reaches here is
		# normally the hub's own and not a press.
		"GiftCenter": _open_window(WindowKind.Kind.GIFT_CENTER)
		"GiftDailyLogin": _show_gift_leaf(WindowKind.Kind.GIFT_DAILY_LOGIN)
		"GiftOnlineTime": _show_gift_leaf(WindowKind.Kind.GIFT_ONLINE_TIME)
		"GiftConsumption": _show_gift_leaf(WindowKind.Kind.GIFT_CONSUMPTION)
		"ProblemFeedback": open_diagnostics()
		"ToggleBooks": _books = not _books; _render()
		"ToggleShop": _shop = not _shop; _render()
		"Match": _ladder.on_match()
		"CancelMatch": _ladder.on_cancel_match()
		"RecoverAll":
			# The host refuses this one only when it has no ready session or too many requests
			# already in flight, and either way it comes with no reply and no failure signal.
			var admission: RocoEdgeRequestAdmission = _host.quick_actions_recover_all()
			if admission == null or not admission.is_accepted():
				var refusal := admission.refusal_text() if admission != null else ""
				_view.session_notice.open_message("恢复未提交",
					refusal if not refusal.is_empty() else "恢复请求未提交，请先结束当前战斗或任务后重试。")
		"Replay": recordings_requested.emit()
		_:
			if binding.begins_with("LadderModal:"):
				var modal := RocoEdgeOfficialLadderPanels.page_from_action(binding.trim_prefix("LadderModal:"))
				_ladder.open_modal(modal)
				return
			if not is_inert_action(binding):
				push_error("Shell action has no handler: %s" % binding)

## 回忆挑战赛的「意见反馈」在官方客户端里就是打开问卷页（`UIMain.as` 的 `btnLink`），
## 地址写死在活动客户端里。和系统信息链接一样，失败时把地址告诉玩家而不是静默。
func _open_memory_survey() -> void:
	var url := RocoEdgeMemoryChallengeRules.SURVEY_URL
	var result := OS.shell_open(url)
	if result != OK:
		push_error("Cannot open memory challenge survey %s: %s" % [url, error_string(result)])
		_view.session_notice.open_message("链接未打开", "无法打开意见反馈链接：%s" % url)


func _open_system_link(link: RocoEdgeOfficialSystemPanel.Link) -> void:
	var url := ""
	match link:
		RocoEdgeOfficialSystemPanel.Link.CONTRACT:
			url = "http://game.qq.com/contract.shtml"
		RocoEdgeOfficialSystemPanel.Link.PRIVACY:
			url = "http://game.qq.com/privacy_guide.shtml"
		RocoEdgeOfficialSystemPanel.Link.CHILD_PRIVACY:
			url = "https://game.qq.com/privacy_guide_children.shtml"
	if not url.is_empty():
		var result := OS.shell_open(url)
		if result != OK:
			push_error("Cannot open system information link %s: %s" % [url, error_string(result)])
			_view.session_notice.open_message("链接未打开", "无法打开系统信息链接：%s" % url)


func _on_auth_state(_id: int, operation: int, authenticated: bool, _uin: int) -> void:
	_android_login.on_auth_state(operation)
	if operation == RocoEdgeRequestOperation.AUTH_CLEAR_SESSION and not authenticated:
		_page = RocoEdgeOfficialShellSnapshot.Page.LOGIN
		_render()
		_view.auth_dialog.close()
	elif authenticated:
		_server.query_directory(maxi(1, _server.selected_room()))
		_render()


## A credential arrives through the QR path; the following read is the shell's,
## because it changes which page the player is on and which directory is next.
func _on_login_authenticated() -> void:
	_server.query_directory(maxi(1, _server.selected_room()))
	_render()


func _on_role_detail(_detail: RocoEdgeRoleDetail) -> void: _render()
func _on_mail_received(count: int) -> void:
	if count <= 0:
		return
	# The push carries only the count. Re-read the inbox so the window's own
	# `mail_inbox_ready` path repaints it, and put the count on the shell alert
	# because the home rail has no unread badge to move. A refused read rides the
	# same alert rather than replacing it, so neither half of the push goes missing.
	# The window may not be mounted; a push does not justify loading it.
	var page := _view.mail
	var refreshed := false
	if page != null and is_instance_valid(page):
		refreshed = page.refresh_inbox()
	var message := "收到 %d 封新邮件" % count
	if page != null and not refreshed:
		message = "收到 %d 封新邮件，但收件箱刷新未能提交，请稍后重试。" % count
	_view.session_notice.open_message("邮件", message)
func _on_wallet(_id: int, _rock_bei: RocoEdgeWalletBalance, _diamonds: RocoEdgeWalletBalance) -> void: _render()
func _on_conflict(_notice: RocoEdgeLoginConflict) -> void: _render()
func _on_session_snapshot(_id: int, _operation: int, online: bool, uin: int, room: int, _zid: int, _tick: int, _inbound: int) -> void:
	_server.on_session_room(room)
	if online:
		_host.query_role_detail()
		_host.query_wallet_balances()
		_free_pvp.recheck_invite()
	_render()
func _on_command_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var code := error.code()
	var message := error.message()
	_login.on_command_failed(operation)
	_android_login.on_command_failed(operation, message)
	_render()
	# 邮件窗 has no per-operation failure surface of its own: every one of the five mail commands
	# reports through the same `session_command_failed`, and the operation name is the one the
	# window's own binding issued. It becomes the single line the player can read.
	if RocoEdgeRequestOperation.is_mail(operation):
		_view.session_notice.open_message("邮件", message)
		return
	# The 图鉴 window reads its marks over one command and has no per-operation surface either, so
	# its failure takes the same route: the alert carries the line rather than the window, which
	# would otherwise keep painting the authored marks as if they were the player's.
	if RocoEdgeRequestOperation.is_spirit_book(operation):
		_view.session_notice.open_message("图鉴", message)
		return
	if operation in [RocoEdgeRequestOperation.SESSION_START_LOGIN, RocoEdgeRequestOperation.SESSION_RECONNECT] and code.begins_with("session.login.landing_") and _host != null and _host.account_session_online():
		_view.session_notice.open_message("进入场景未完成", message)


func session_notice_blocks_input() -> bool:
	return _view.session_notice.is_visible_in_tree()
func _on_ladder_changed() -> void: _render()
func _on_account_state_changed() -> void:
	if _host != null and not _host.account_session_online():
		_view.session_notice.close()
	var identity := "%d:%d:%d" % [_host.account_uin(), _host.account_session_room(), int(_host.account_session_online())] if _host != null else ""
	if identity != _account_identity:
		_account_identity = identity
		_server.reset_for_identity_change()
		_ladder.reset_for_identity_change()
		_free_pvp.reset_for_identity_change()
		if _view.ladder_panels != null:
			_view.ladder_panels.reset_presentation()
		if _view.series_panels != null:
			_view.series_panels.reset_presentation()
	_render()


func _current_ladder_panels() -> RocoEdgeOfficialLadderPanels:
	return _view.ladder_panels


func ensure_ladder_panels() -> RocoEdgeOfficialLadderPanels:
	if _view.ladder_panels != null:
		return _view.ladder_panels
	if _view.ladder_panels_slot == null:
		return null
	var mounted := _view.ladder_panels_slot.ensure_mounted(_prepare_page) as RocoEdgeOfficialLadderPanels
	if mounted == null:
		return null
	_view.ladder_panels = mounted
	mounted.match_retry_requested.connect(func() -> void: _on_action("Match"))
	mounted.recording_requested.connect(recording_requested.emit)
	mounted.history_retry_requested.connect(_ladder.retry_history)
	_bind_ladder_panels(mounted)
	lazy_view_mounted.emit(mounted)
	return mounted


func _bind_ladder_panels(panels: RocoEdgeOfficialLadderPanels) -> void:
	_ladder_panels_binding.disconnect_all()
	panels.bind_assets(_host)
	panels.bind_copy_client(_ladder_client)
	if _catalog != null:
		panels.set_catalog(_catalog)
	panels.bind_snapshot_provider(Callable(self, "_panels_snapshot"))
	_ladder_panels_binding.connect_to(panels, &"task_give_up_requested", _ladder.task_give_up)
	_ladder_panels_binding.connect_to(panels, &"exchange_requested", _ladder.exchange)
	_ladder_panels_binding.connect_to(panels, &"score_exchange_query_requested", _ladder.score_exchange_query)
	_ladder_panels_binding.connect_to(panels, &"score_exchange_requested", _ladder.score_exchange)
	_ladder_panels_binding.connect_to(panels, &"season_reward_claim_requested", _ladder.claim_season_reward)
	if _ladder_client != null:
		_ladder_panels_binding.connect_to(_ladder_client, &"exchange_refreshed", panels.exchange_refresh_completed)
		_ladder_panels_binding.connect_to(_ladder_client, &"score_preview_ready", panels.show_score_preview)
		_ladder_panels_binding.connect_to(_ladder_client, &"season_reward_claimed", _ladder.season_reward_claimed)


func _reclaim_ladder_panels() -> void:
	_ladder_panels_binding.disconnect_all()
	var mounted := _view.ladder_panels
	if mounted == null:
		return
	mounted.close()
	mounted.bind_assets(null)
	mounted.bind_copy_client(null)
	_view.ladder_panels = null
	lazy_view_unmounting.emit(mounted)
	if _view.ladder_panels_slot != null:
		_view.ladder_panels_slot.unmount()


func ensure_system_panel() -> RocoEdgeOfficialSystemPanel:
	if _view.system_panel != null:
		return _view.system_panel
	if _view.system_panel_slot == null:
		return null
	var mounted := _view.system_panel_slot.ensure_mounted(_prepare_page) as RocoEdgeOfficialSystemPanel
	if mounted == null:
		return null
	_view.system_panel = mounted
	if _host != null and _host.has_method("system_snapshot"):
		mounted.bind(_host)
	_system_panel_binding.disconnect_all()
	_system_panel_binding.connect_to(mounted, &"link_requested", _open_system_link)
	_system_panel_binding.connect_to(mounted, &"closed", _on_system_panel_closed)
	lazy_view_mounted.emit(mounted)
	return mounted


func _on_system_panel_closed() -> void:
	if not _system_panel_opened:
		return
	_system_panel_opened = false
	call_deferred("_reclaim_system_panel_if_hidden")


func _reclaim_system_panel_if_hidden() -> void:
	if _view.system_panel != null and not _view.system_panel.visible:
		_reclaim_system_panel()


func _reclaim_system_panel() -> void:
	_system_panel_opened = false
	_system_panel_binding.disconnect_all()
	var mounted := _view.system_panel
	if mounted == null:
		return
	mounted.bind(null)
	mounted.reset_presentation()
	_view.system_panel = null
	lazy_view_unmounting.emit(mounted)
	if _view.system_panel_slot != null:
		_view.system_panel_slot.unmount()


func _ensure_series_panels() -> RocoEdgeOfficialSeriesPanels:
	if _view.series_panels != null:
		return _view.series_panels
	if _view.series_panels_slot == null:
		return null
	var mounted := _view.series_panels_slot.ensure_mounted() as RocoEdgeOfficialSeriesPanels
	if mounted == null:
		return null
	_view.series_panels = mounted
	mounted.set_deferred_images(_deferred_ui)
	mounted.set_warmup_suspended(_warmup_suspended)
	mounted.visible = false
	mounted.back_requested.connect(func() -> void: _page = RocoEdgeOfficialShellSnapshot.Page.VERSUS; _render())
	mounted.bag_requested.connect(bag_requested.emit)
	mounted.recording_requested.connect(recording_requested.emit)
	mounted.alert_requested.connect(func(title: String, msg: String) -> void: _view.session_notice.open_message(title, msg))
	if _catalog != null:
		mounted.set_catalog(_catalog)
	var native_host := _host as RocoEdgeRuntimeHost
	if _series_port == null and native_host != null:
		_series_port = RocoEdgeSeriesHostAdapter.new(native_host)
	mounted.bind(_series_port)
	lazy_view_mounted.emit(mounted)
	return mounted


func _reclaim_series_panels() -> void:
	var mounted := _view.series_panels
	if mounted == null:
		return
	mounted.close(true)
	mounted.bind(null)
	mounted.set_deferred_images(null)
	_view.series_panels = null
	_series_port = null
	lazy_view_unmounting.emit(mounted)
	if _view.series_panels_slot != null:
		_view.series_panels_slot.unmount()

func _open_free_pvp() -> void:
	_page = RocoEdgeOfficialShellSnapshot.Page.FREE_PVP
	_free_pvp.enter_arena()
	_render()


## 战斗或开战等待期间不进入系别赛；面板内部的共享准入仍会兜底拒绝查询。
func _open_series() -> void:
	if _combat != null and _combat.is_active():
		_view.session_notice.open_message("提示",
			"当前正在对局中，系别赛暂不可用。请先完成或退出当前对局。")
		return
	_page = RocoEdgeOfficialShellSnapshot.Page.SERIES
	_render()


func _on_free_pvp_back() -> void:
	_page = RocoEdgeOfficialShellSnapshot.Page.VERSUS
	_render()


## 宿主由 shell 持有；自由对战与选服编排按需读取，不复制一份可失步的引用。
func _active_host() -> Variant: # dynamic: the shell's duck-typed host seam.
	return _host


## 目录同样由 shell 持有：选服流程按需读取，测试替换 shell 的 catalog 时也自然生效。
func _active_catalog() -> RocoEdgeOfficialCatalog:
	return _catalog


func _server_loading_visible() -> bool:
	return _view.server_loading.visible


## 自由对战页是否打开；异步回执按页面归属决定要不要落到玩家板上。
func _free_pvp_page_open() -> bool:
	return _page == RocoEdgeOfficialShellSnapshot.Page.FREE_PVP


## 读取类命令只在页面真正显示时才发；隐藏的擂台不继续同步列表。
func _free_pvp_page_active() -> bool:
	return _free_pvp_page_open() and visible


func _on_ladder_pet_roster_ready(_id: int, _operation: int, _spirits: Array[RocoEdgeSpirit]) -> void:
	if visible and _page == RocoEdgeOfficialShellSnapshot.Page.LADDER:
		_ladder_client.refresh()


## 天梯客户端由 shell 持有；编排按需读取，换绑后自然拿到新的客户端。
func _active_ladder_client() -> RocoEdgeLadderClient:
	return _ladder_client


## 失败落点只在页面真正显示且没有战斗接管时生效；战斗结束后同一回执重新可达。
func _ladder_page_active() -> bool:
	return visible and _page == RocoEdgeOfficialShellSnapshot.Page.LADDER and (_combat == null or not _combat.is_active())


## RECONNECT 是编排里唯一需要换页的决定：回选服页并重读目录，或退回登录页。
func _on_ladder_reconnect_requested(authenticated: bool) -> void:
	_page = RocoEdgeOfficialShellSnapshot.Page.SERVERS if authenticated else RocoEdgeOfficialShellSnapshot.Page.LOGIN
	if _page == RocoEdgeOfficialShellSnapshot.Page.SERVERS and _host != null:
		_host.query_server_directory(_server.selected_room())
	_render()


func _fit_canvas() -> void:
	RocoEdgeDesignCanvas.fit(_view.canvas, size)
