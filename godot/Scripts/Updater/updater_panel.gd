extends Control
class_name RocoEdgeUpdaterPanel

enum Action { CHECK, DOWNLOAD, INSTALL }

signal visibility_changed_for_input
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _pending := false
var _automatic_check_started := false
var _automatic_check_waiting := true
var _announce_available := false
var _message := ""

func _ready() -> void:
	$Entry.pressed.connect(open)
	$Dialog/Panel/Close.pressed.connect(close)
	$Dialog/Panel/Actions/Check.pressed.connect(_request.bind(Action.CHECK))
	$Dialog/Panel/Actions/Download.pressed.connect(_request.bind(Action.DOWNLOAD))
	$Dialog/Panel/Actions/Install.pressed.connect(_request.bind(Action.INSTALL))
	$Dialog/Panel/Actions/Cancel.pressed.connect(_cancel)
	$Poll.timeout.connect(_refresh)
	_refresh()

func bind(host: Variant) -> void:
	_binding.disconnect_all()
	_host = host
	_pending = false
	_automatic_check_started = false
	_automatic_check_waiting = true
	_announce_available = false
	_message = ""
	if _host == null and is_node_ready():
		$Poll.stop()
	if _host != null and _host.has_method("update_snapshot"):
		_binding.connect_to(_host, &"update_changed", _on_changed, CONNECT_DEFERRED)
		_binding.connect_to(_host, &"update_failed", _on_failed, CONNECT_DEFERRED)
		_binding.connect_to(_host, &"host_state_changed", _on_host_changed, CONNECT_DEFERRED)
		_binding.connect_to(_host, &"update_request_slot_available", _try_automatic_check, CONNECT_DEFERRED)
	_refresh()
	_try_automatic_check()

func dialog() -> Control:
	return $Dialog

func open() -> void:
	$Dialog.visible = true
	$Poll.start()
	_refresh()
	visibility_changed_for_input.emit()

func close() -> void:
	$Dialog.visible = false
	_refresh()
	visibility_changed_for_input.emit()

func show_failure(message: String) -> void:
	_message = message
	_pending = false
	open()

func _snapshot() -> RocoEdgeUpdateSnapshot:
	return _host.update_snapshot() if _host != null and _host.has_method("update_snapshot") else null

func _try_automatic_check() -> void:
	if _automatic_check_started or not _automatic_check_waiting: return
	var snapshot := _snapshot()
	if snapshot == null or not snapshot.installation_enabled() or not snapshot.can_check(): return
	if _host.update_check():
		_automatic_check_started = true
		_automatic_check_waiting = false
		_announce_available = true
		_pending = true
		$Poll.start()

func _on_host_changed(_phase: int, _detail: String) -> void:
	_refresh()
	_try_automatic_check()

func _request(action: Action) -> void:
	if _host == null or _pending: return
	_message = ""
	_automatic_check_waiting = false
	_automatic_check_started = true
	var accepted: bool = _host.update_check() if action == Action.CHECK else (_host.update_download() if action == Action.DOWNLOAD else _host.update_install())
	_pending = accepted
	if not accepted: _message = "更新服务暂时忙碌，请稍后重试。"
	if accepted: $Poll.start()
	_refresh()

func _cancel() -> void:
	if _host == null: return
	if not _host.update_cancel(): _message = "当前操作不能取消，请等待更新器交接完成。"
	_refresh()

func _on_changed() -> void:
	_pending = false
	_message = ""
	_refresh()
	if _announce_available:
		var snapshot := _snapshot()
		if snapshot != null and snapshot.phase() == RocoEdgeUpdatePhase.AVAILABLE:
			_announce_available = false
			open()
		elif snapshot != null and snapshot.phase() not in [RocoEdgeUpdatePhase.IDLE, RocoEdgeUpdatePhase.CHECKING]:
			_announce_available = false

func _on_failed(error: RocoEdgeRuntimeError) -> void:
	_pending = false
	_message = error.message()
	_announce_available = false
	_refresh()

func _refresh() -> void:
	if not is_node_ready(): return
	var snapshot := _snapshot()
	var entry := $Entry as RocoEdgeOfficialTextureButton
	# The entry is the login page's only way into this dialog. Disabling it while the host
	# rebinds or the service is unavailable turns a click into silence; keep it live and let
	# the dialog explain the current state instead.
	entry.disabled = false
	entry.tooltip_text = "检查更新"
	var check := $Dialog/Panel/Actions/Check as RocoEdgeOfficialTextureButton
	var download := $Dialog/Panel/Actions/Download as RocoEdgeOfficialTextureButton
	var install := $Dialog/Panel/Actions/Install as RocoEdgeOfficialTextureButton
	var cancel := $Dialog/Panel/Actions/Cancel as RocoEdgeOfficialTextureButton
	if snapshot == null:
		$Poll.stop()
		$Dialog/Panel/Body/Content/Status.text = "更新服务初始化中，请稍后重试。"
		$Dialog/Panel/Release.visible = false
		for button: RocoEdgeOfficialTextureButton in [check, download, install, cancel]:
			button.visible = false
			button.disabled = true
		return
	var phase: int = snapshot.phase()
	var release := snapshot.release()
	var android := _platform_is_android(release.platform()) if release != null else false
	entry.tooltip_text = "有可用更新，点击查看" if release != null else "检查更新"
	$Dialog/Panel/Versions.text = "当前版本 %s" % snapshot.current_version()
	$Dialog/Panel/Release.visible = release != null
	if release != null: $Dialog/Panel/Release.text = "新版本 %s · %.1f MiB" % [release.version(), float(release.size_bytes()) / 1048576.0]
	# One action at a time: the phase decides the next step, and a second gold button next to it
	# would only ask the user to pick between the same two arrows. Cancel is the only companion
	# while a check or download is running.
	var primary: RocoEdgeOfficialTextureButton = null
	if snapshot.can_install(): primary = install
	elif snapshot.can_download(): primary = download
	elif snapshot.can_check() and phase not in [RocoEdgeUpdatePhase.AVAILABLE, RocoEdgeUpdatePhase.READY]: primary = check
	for button: RocoEdgeOfficialTextureButton in [check, download, install, cancel]:
		button.visible = false
		button.disabled = true
	if primary != null:
		primary.visible = true
		primary.disabled = _pending
	if snapshot.can_cancel():
		cancel.visible = true
		# `_pending` guards the start action from a duplicate request. It lasts until the
		# backend publishes the next snapshot, which for a download is its completion -- so
		# folding it into Cancel disabled the only way to stop the check or download while it
		# was running. The phase already decides whether cancelling is legal.
		cancel.disabled = false
	install.set_caption_text("安装更新" if android else "安装并重启")
	cancel.set_caption_text("取消检查" if phase == RocoEdgeUpdatePhase.CHECKING else "取消下载")
	$Dialog/Panel/Body/Content/Progress.visible = phase in [RocoEdgeUpdatePhase.DOWNLOADING, RocoEdgeUpdatePhase.READY]
	$Dialog/Panel/Body/Content/Progress.value = snapshot.download_percent()
	var status := _phase_status(phase, snapshot)
	# A check admitted by the automatic start or by a press has no phase of its own until the
	# backend publishes the next snapshot. Say so instead of leaving a disabled button over the
	# idle hint, which reads as a click that was ignored.
	if _pending and phase not in [RocoEdgeUpdatePhase.CHECKING, RocoEdgeUpdatePhase.DOWNLOADING, RocoEdgeUpdatePhase.INSTALLING, RocoEdgeUpdatePhase.CANCELLING]:
		status = "正在处理，请稍候…"
	$Dialog/Panel/Body/Content/Status.text = _message if not _message.is_empty() else status
	var busy := _pending or phase in [RocoEdgeUpdatePhase.CHECKING, RocoEdgeUpdatePhase.DOWNLOADING, RocoEdgeUpdatePhase.INSTALLING, RocoEdgeUpdatePhase.CANCELLING, RocoEdgeUpdatePhase.PERMISSION_REQUIRED, RocoEdgeUpdatePhase.INSTALLER_OPENED]
	if not ($Dialog.visible and is_visible_in_tree()) and not busy: $Poll.stop()

func _platform_is_android(platform: int) -> bool:
	match platform:
		RocoEdgeUpdatePlatform.WINDOWS, RocoEdgeUpdatePlatform.LINUX, RocoEdgeUpdatePlatform.MACOS:
			return false
		RocoEdgeUpdatePlatform.ANDROID:
			return true
		_:
			push_warning("Unknown update platform %d" % platform)
			return false


func _phase_status(phase: int, snapshot: RocoEdgeUpdateSnapshot) -> String:
	match phase:
		RocoEdgeUpdatePhase.UNAVAILABLE, RocoEdgeUpdatePhase.FAILED:
			return snapshot.error_message()
		RocoEdgeUpdatePhase.IDLE:
			return "点击检查更新，查看是否有新版本。"
		RocoEdgeUpdatePhase.CURRENT:
			return "当前已是最新版本。"
		RocoEdgeUpdatePhase.CHECKING:
			return "正在检查新版本…"
		RocoEdgeUpdatePhase.AVAILABLE:
			return "发现新版本，可以下载更新。" if snapshot.installation_enabled() else "发现新版本；开发环境仅支持检查，请使用导出的客户端安装更新。"
		RocoEdgeUpdatePhase.DOWNLOADING:
			return "正在下载更新：%.1f%%" % snapshot.download_percent()
		RocoEdgeUpdatePhase.READY:
			return "更新包已下载并通过校验，可以安装。"
		RocoEdgeUpdatePhase.INSTALLING:
			return "正在校验并准备安装，请稍候…"
		RocoEdgeUpdatePhase.CANCELLING:
			return "正在取消，已校验的内容会保留。"
		RocoEdgeUpdatePhase.INSTALLER_OPENED:
			return "请在系统安装器中完成更新。"
		RocoEdgeUpdatePhase.PERMISSION_REQUIRED:
			return "请在系统设置中允许此客户端安装更新，然后返回。"
		RocoEdgeUpdatePhase.HANDED_OFF:
			return "正在退出客户端，独立更新器将完成安装并重启。"
		RocoEdgeUpdatePhase.STOPPED:
			return "更新服务已停止。"
		_:
			push_warning("Unknown update phase %d" % phase)
			return "未知更新状态 #%d" % phase


func _exit_tree() -> void:
	$Poll.stop()
	_binding.disconnect_all()
	_host = null
