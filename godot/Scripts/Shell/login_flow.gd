extends RefCounted
class_name RocoEdgeShellLoginFlow

## 登录对话框的编排：二维码、本机 QQ 探测/登录、免密码令和取消。
## 对话框、宿主和渲染仍归 shell 所有；这里只按需读取，不保存第二份引用。
## 认证完成要换页并读目录，所以只发信号，由 shell 决定登录之后去哪。

signal authenticated

var _dialog: RocoEdgeOfficialAuthDialog = null
var _host_provider := Callable()
var _render := Callable()


func setup(
	dialog: RocoEdgeOfficialAuthDialog,
	host_provider: Callable,
	render: Callable
) -> void:
	_dialog = dialog
	_host_provider = host_provider
	_render = render


func begin_qr() -> void:
	var host: Variant = _host()
	if host == null or _dialog == null:
		return
	var route := _dialog.route()
	if not bool(host.begin_qr_login(route.client, route.distribution)):
		_dialog.show_error("暂时无法获取二维码，请稍后重试。")


func import_key(key: String) -> void:
	var host: Variant = _host()
	if host == null or _dialog == null:
		return
	var route := _dialog.route()
	if not bool(host.login_with_passwordless_key(key, route.client, route.distribution)):
		_dialog.show_error("暂时无法导入口令，请稍后重试。")


func probe_local_qq() -> void:
	var host: Variant = _host()
	if host == null or _dialog == null:
		return
	if not bool(host.probe_local_qq()):
		_dialog.set_local_probe_status("error")
	_render_now()


func login_local_qq(uin: int) -> void:
	var host: Variant = _host()
	if host == null or _dialog == null:
		return
	var route := _dialog.route()
	if not bool(host.login_with_local_qq(uin, route.client, route.distribution)):
		_dialog.show_error("暂时无法使用本机 QQ 登录，请重新读取账号后重试。")


func cancel_qr() -> void:
	var host: Variant = _host()
	if host == null or _dialog == null or not RocoEdgeHostBinding.require_host(host, _dialog, "cancel_qr_login"):
		return
	host.cancel_qr_login()


func on_qr_started(_id: int, image_url: String, text: String, _expires: int) -> void:
	if _dialog == null:
		return
	_dialog.set_qr_message(text)
	_render_qr(image_url)


func on_qr_status(_id: int, _status: int, message: String) -> void:
	if _dialog == null:
		return
	_render_now()
	_dialog.set_qr_message(message)


func on_qr_authenticated(_id: int, _uin: int) -> void:
	authenticated.emit()


func on_local_qq_probe(status: String, _accounts: Array[RocoEdgeLocalQqAccount]) -> void:
	if _dialog == null:
		return
	_dialog.set_local_probe_status(status)
	_render_now()


## 本机探测失败没有专属窗口字段；对话框的探测状态就是它的失败面。
func on_command_failed(operation: int) -> void:
	if operation == RocoEdgeRequestOperation.AUTH_PROBE_LOCAL_QQ and _dialog != null:
		_dialog.set_local_probe_status("error")


func _render_qr(url: String) -> void:
	var comma := url.find(",")
	if comma < 0 or not url.begins_with("data:image/png;base64,") or _dialog == null:
		return
	_dialog.set_qr_bytes(Marshalls.base64_to_raw(url.substr(comma + 1)))


func _render_now() -> void:
	if _render.is_valid():
		_render.call()


## 宿主是 shell 拥有的动态端口；这里只按需读取，不复制一份可失步的引用。
func _host() -> Variant: # dynamic: the shell's duck-typed host seam.
	return _host_provider.call() if _host_provider.is_valid() else null
