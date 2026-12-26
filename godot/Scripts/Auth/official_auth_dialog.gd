extends Control
class_name RocoEdgeOfficialAuthDialog

signal qr_requested
signal passwordless_requested(key: String)
signal local_qq_probe_requested
signal local_qq_login_requested(uin: int)
signal qr_cancel_requested
signal android_quick_login_requested
signal android_quick_login_cancel_requested
signal android_quick_login_settings_requested

enum Method { QR, LOCAL_QQ, PASSWORDLESS }

@onready var _route: OptionButton = $Route
@onready var _passwordless: LineEdit = $Pages/PasswordlessPage/Passwordless
@onready var _qr: RocoEdgeOfficialRemoteImage = $Pages/QrPage/QrFrame/QrImage
@onready var _qr_placeholder: Label = $Pages/QrPage/QrFrame/QrPlaceholder
@onready var _qr_status: Label = $Pages/QrPage/QrStatus
@onready var _qr_button: RocoEdgeOfficialTextureButton = $Pages/QrPage/QrButton
@onready var _local_heading: Label = $Pages/LocalPage/Heading
@onready var _local_accounts: OptionButton = $Pages/LocalPage/LocalAccounts
@onready var _local_login: RocoEdgeOfficialTextureButton = $Pages/LocalPage/LocalLoginButton
@onready var _local_status: Label = $Pages/LocalPage/LocalStatus
@onready var _probe_button: RocoEdgeOfficialTextureButton = $Pages/LocalPage/ProbeButton
@onready var _import_button: RocoEdgeOfficialTextureButton = $Pages/PasswordlessPage/ImportKeyButton
@onready var _passwordless_status: Label = $Pages/PasswordlessPage/PasswordlessStatus
@onready var _tabs: Array[RocoEdgeOfficialTextureButton] = [$Tabs/QrTab, $Tabs/LocalTab, $Tabs/PasswordlessTab]
@onready var _pages: Array[Control] = [$Pages/QrPage, $Pages/LocalPage, $Pages/PasswordlessPage]
var _method := Method.QR
var _auth_phase := RocoEdgeAuthPhase.SIGNED_OUT
var _local_probe_pending := false
var _android_quick_login := false
var _android_quick_login_pending := false


func _ready() -> void:
	for index in range(_tabs.size()):
		_tabs[index].selected_texture = _tabs[index].texture_pressed
		_tabs[index].pressed.connect(_select_method.bind(index))
	$Close.pressed.connect(close)
	_qr_button.pressed.connect(_request_qr)
	_import_button.pressed.connect(_submit_passwordless)
	_probe_button.pressed.connect(_request_probe)
	_local_login.pressed.connect(_submit_local_qq)
	_route.item_selected.connect(_on_route_selected)
	_passwordless.text_changed.connect(func(_text: String) -> void: _update_controls())
	_passwordless.text_submitted.connect(func(_text: String) -> void: _submit_passwordless())
	visibility_changed.connect(_on_visibility_changed)
	_select_method(Method.QR)
	_update_controls()


func open() -> void:
	show()
	_tabs[_method].grab_focus()


func close() -> void:
	_cancel_qr()
	_cancel_android_quick_login()
	hide()


func back() -> bool:
	if not is_visible_in_tree():
		return false
	close()
	return true


func _on_visibility_changed() -> void:
	if not visible:
		_passwordless.clear()
		_update_controls()


func _unhandled_key_input(event: InputEvent) -> void:
	if is_visible_in_tree() and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


func _select_method(method: int) -> void:
	if method != _method:
		_cancel_qr()
	_method = method as Method
	for index in range(_pages.size()):
		_pages[index].visible = index == method
		_tabs[index].selected = index == method
		_tabs[index].set_caption_ink(
			Color(0.12, 0.27, 0.48) if index == method else Color(0.87, 0.96, 1))
	if method == Method.PASSWORDLESS and is_visible_in_tree():
		_passwordless.grab_focus()


func route() -> int:
	match _route.selected:
		1: return RocoEdgeAuthRoute.FLASH_QQ_GAME_HALL
		2: return RocoEdgeAuthRoute.FLASH_OFFICIAL
		3: return RocoEdgeAuthRoute.H5
	return RocoEdgeAuthRoute.AUTO


func render(auth_phase: int, local_accounts: Array[RocoEdgeLocalQqAccount], error_message := "", local_probe_pending := false) -> void:
	if _auth_phase != auth_phase:
		_auth_phase = auth_phase
		_qr_status.text = _auth_phase_text(auth_phase)
		if auth_phase in [RocoEdgeAuthPhase.SIGNED_OUT, RocoEdgeAuthPhase.QR_EXPIRED, RocoEdgeAuthPhase.QR_REFUSED]:
			_qr.show_local(null)
			_qr_placeholder.text = "二维码已过期\n\n请重新获取" if auth_phase == RocoEdgeAuthPhase.QR_EXPIRED else "登录二维码\n\n点击右侧按钮获取"
	_passwordless_status.text = _auth_phase_text(auth_phase) if _method == Method.PASSWORDLESS else ""
	if not error_message.is_empty(): show_error(error_message)
	_local_probe_pending = local_probe_pending
	_update_local_accounts(local_accounts)
	_update_controls()


func _update_local_accounts(accounts: Array[RocoEdgeLocalQqAccount]) -> void:
	# Compare values, not DTO identity: repeated polls may project fresh objects.
	var unchanged := accounts.size() == _local_accounts.item_count
	if unchanged:
		for index in range(accounts.size()):
			var account := accounts[index]
			if _local_accounts.get_item_metadata(index) != account.uin() or _local_accounts.get_item_text(index) != "%s (%s)" % [account.nickname(), account.uin()]:
				unchanged = false
				break
	if unchanged:
		return
	var selected_uin := int(_local_accounts.get_item_metadata(_local_accounts.selected)) if _local_accounts.selected >= 0 else 0
	_local_accounts.clear()
	for account in accounts:
		_local_accounts.add_item("%s (%s)" % [account.nickname(), account.uin()])
		_local_accounts.set_item_metadata(_local_accounts.item_count - 1, account.uin())
		if account.uin() == selected_uin:
			_local_accounts.select(_local_accounts.item_count - 1)
	if accounts.is_empty():
		_local_accounts.text = "请先读取本机 QQ"


func set_local_probe_status(status: int) -> void:
	match status:
		RocoEdgeLocalQqProbeStatus.AVAILABLE:
			_local_status.text = "选择一个 QQ 账号，再点击下方按钮登录。"
		RocoEdgeLocalQqProbeStatus.UNSUPPORTED:
			_local_status.text = "当前系统不支持本机 QQ 登录，请使用扫码或免密登录。"
		RocoEdgeLocalQqProbeStatus.NOT_FOUND:
			_local_status.text = "未找到本机 QQ，请先打开 QQ 再重试。"
		RocoEdgeLocalQqProbeStatus.NO_ACCOUNTS:
			_local_status.text = "本机 QQ 尚未登录账号，请登录 QQ 后重新读取。"
		RocoEdgeLocalQqProbeStatus.ERROR:
			_local_status.text = "读取本机 QQ 失败，可重新读取或选择其他登录方式。"
		_:
			push_warning("Unknown local QQ probe status: %d" % status)
			_local_status.text = "读取本机 QQ 返回了未知状态（%d），请重新读取。" % status


## Android 用手机 QQ 一键登录替换本机 QQ 探测：同一页、同一组按钮，只有行为和文案不同。
func set_android_quick_login(enabled: bool) -> void:
	_android_quick_login = enabled
	if not enabled:
		_android_quick_login_pending = false
	_tabs[Method.LOCAL_QQ].set_caption_text("手机 QQ" if enabled else "本机 QQ")
	_tabs[Method.LOCAL_QQ].tooltip_text = "手机 QQ 一键登录" if enabled else "本机 QQ"
	_local_heading.text = "使用手机 QQ 一键登录" if enabled else "使用已登录的本机 QQ"
	_local_accounts.visible = not enabled
	_local_status.text = (
		"点击下方按钮拉起手机 QQ，授权后会自动返回游戏。"
		if enabled else "请先打开并登录本机 QQ，再读取账号。")
	_local_status.tooltip_text = ""
	_update_controls()


func set_android_quick_login_pending(pending: bool) -> void:
	_android_quick_login_pending = pending
	if pending:
		_local_status.text = "正在等待手机 QQ 授权…"
	_update_controls()


func set_android_quick_login_status(message: String) -> void:
	_local_status.text = message
	_local_status.tooltip_text = message
	_update_controls()


func show_error(message: String) -> void:
	var status := [_qr_status, _local_status, _passwordless_status][_method] as Label
	status.text = message
	status.tooltip_text = message


func set_qr_message(message: String) -> void:
	_qr_status.text = message


func set_qr_bytes(bytes: PackedByteArray) -> void:
	# The QR panel owns no decode: the remote-image port turns the payload's PNG bytes
	# into the texture this authored node shows.
	if not _qr.show_png_bytes(bytes):
		_qr_status.text = "登录二维码图片无法显示，请刷新二维码重试"
	_update_controls()


func _update_controls() -> void:
	var busy := _auth_phase in [RocoEdgeAuthPhase.INITIALIZING, RocoEdgeAuthPhase.QR_LOADING, RocoEdgeAuthPhase.IMPORTING_KEY, RocoEdgeAuthPhase.LOCAL_QQ_LOGIN, RocoEdgeAuthPhase.RESTORING, RocoEdgeAuthPhase.AUTHENTICATED, RocoEdgeAuthPhase.QUICK_QQ_LOGIN]
	var android_waiting := _android_quick_login and _android_quick_login_pending
	var navigation_busy := (busy and _auth_phase != RocoEdgeAuthPhase.QR_LOADING) or android_waiting
	for tab in _tabs:
		RocoEdgeOfficialTextureButton.set_disabled_state(tab, navigation_busy)
	_route.disabled = navigation_busy
	_passwordless.editable = not busy
	RocoEdgeOfficialTextureButton.set_disabled_state(_qr_button, busy or _auth_phase == RocoEdgeAuthPhase.QR_SCANNED)
	RocoEdgeOfficialTextureButton.set_disabled_state(_import_button, busy or _passwordless.text.strip_edges().is_empty())
	RocoEdgeOfficialTextureButton.set_disabled_state(_probe_button, busy or (not _android_quick_login and _local_probe_pending))
	_local_accounts.disabled = busy or _local_probe_pending or _local_accounts.item_count == 0
	RocoEdgeOfficialTextureButton.set_disabled_state(_local_login, busy or (
		not _android_quick_login and (_local_probe_pending or _local_accounts.item_count == 0)))
	_qr_placeholder.visible = _qr.texture == null
	_qr_button.set_caption_text("刷新二维码" if _qr.texture != null else "获取二维码")
	if _android_quick_login:
		_probe_button.set_caption_text("打开链接设置")
		_probe_button.tooltip_text = "打开此应用的默认打开/支持的链接设置"
		_local_login.set_caption_text("取消并返回" if _android_quick_login_pending else "拉起手机 QQ")
		_local_login.tooltip_text = "取消手机 QQ 登录" if _android_quick_login_pending else "使用手机 QQ 一键登录"
	else:
		_probe_button.set_caption_text("正在读取…" if _local_probe_pending else "读取本机 QQ")
		_probe_button.tooltip_text = "读取本机 QQ"
		_local_login.set_caption_text("使用所选 QQ 登录")
		_local_login.tooltip_text = "使用所选 QQ 登录"


func _on_route_selected(_index: int) -> void:
	_cancel_qr()


func _cancel_qr() -> void:
	if _auth_phase in [RocoEdgeAuthPhase.QR_LOADING, RocoEdgeAuthPhase.QR_WAITING, RocoEdgeAuthPhase.QR_SCANNED]:
		qr_cancel_requested.emit()
		_qr.show_local(null)
		_qr_placeholder.text = "登录二维码\n\n点击右侧按钮获取"
		_update_controls()


func _cancel_android_quick_login() -> void:
	if _android_quick_login and _android_quick_login_pending:
		_android_quick_login_pending = false
		android_quick_login_cancel_requested.emit()
		_update_controls()


func _request_probe() -> void:
	if _android_quick_login:
		android_quick_login_settings_requested.emit()
	else:
		local_qq_probe_requested.emit()


func _request_qr() -> void:
	if _qr_button.disabled:
		return
	_qr.show_local(null)
	_qr_placeholder.text = "正在获取二维码…"
	_update_controls()
	qr_requested.emit()


func _submit_passwordless() -> void:
	if not _import_button.disabled:
		passwordless_requested.emit(_passwordless.text.strip_edges())


func _submit_local_qq() -> void:
	if _local_login.disabled:
		return
	if _android_quick_login:
		if _android_quick_login_pending:
			android_quick_login_cancel_requested.emit()
		else:
			android_quick_login_requested.emit()
		return
	if _local_accounts.selected >= 0:
		local_qq_login_requested.emit(int(_local_accounts.get_item_metadata(_local_accounts.selected)))


func _auth_phase_text(phase: int) -> String:
	return {
		RocoEdgeAuthPhase.INITIALIZING: "正在准备登录…", RocoEdgeAuthPhase.SIGNED_OUT: "请选择一种登录方式", RocoEdgeAuthPhase.QR_LOADING: "正在获取二维码…", RocoEdgeAuthPhase.QR_WAITING: "请使用手机 QQ 扫码",
		RocoEdgeAuthPhase.QR_SCANNED: "二维码已扫描，请在手机确认", RocoEdgeAuthPhase.QR_EXPIRED: "二维码已过期", RocoEdgeAuthPhase.QR_REFUSED: "登录已取消",
		RocoEdgeAuthPhase.VERIFICATION_REQUIRED: "QQ 要求额外验证", RocoEdgeAuthPhase.IMPORTING_KEY: "正在导入口令",
		RocoEdgeAuthPhase.LOCAL_QQ_LOGIN: "正在使用本机 QQ 登录…", RocoEdgeAuthPhase.AUTHENTICATED: "认证完成，正在进入服务器选择…",
		RocoEdgeAuthPhase.RESTORING: "正在恢复账号会话", RocoEdgeAuthPhase.ERROR: "认证失败",
		RocoEdgeAuthPhase.QUICK_QQ_LOGIN: "正在使用手机 QQ 登录…",
	}.get(phase, "认证状态不可用")
