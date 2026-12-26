extends RefCounted
class_name RocoEdgeShellAndroidQqLogin

## 手机 QQ 一键登录的传输适配：把 Android v2 插件的一次性回调翻译成共享认证命令，
## 并把等待/取消状态投影回登录对话框。插件是外部引擎单例，回调只是唤醒，结果必须从
## 一次性存储里取，避免同一个 code 被提交两次。宿主与对话框由 shell 显式交给这里。

const AndroidQqCallback = preload("res://Scripts/Auth/android_qq_callback.gd")

var _plugin: Object = null
var _dialog: RocoEdgeOfficialAuthDialog = null
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()


## Godot 在 Android 上把 v2 插件注册成 Engine 单例；桌面和编辑器里它不存在，
## 登录页保持原来的本机 QQ 流程。
func setup(dialog: RocoEdgeOfficialAuthDialog) -> void:
	_dialog = dialog
	if not OS.has_feature("android"):
		return
	_plugin = Engine.get_singleton("RocoEdgeAndroid")
	if _plugin == null:
		push_warning("RocoEdge Android plugin is unavailable; mobile QQ quick login is disabled")
		return
	dialog.set_android_quick_login(true)


func bind(host: Variant) -> void:
	_host = host
	if _plugin == null:
		return
	_binding.connect_to(_plugin, &"qq_quick_login_completed", on_completed)
	_binding.connect_to(_plugin, &"qq_quick_login_failed", on_failed)
	_binding.connect_to(_plugin, &"qq_quick_login_cancelled", on_cancelled)
	call_deferred(&"consume_callback")


func unbind() -> void:
	var observed := _binding.size() > 0
	_binding.disconnect_all()
	_host = null
	if observed and _plugin != null:
		_plugin.call(&"retire_qq_quick_login")
		reset("")


func start() -> void:
	if _plugin == null:
		_dialog.set_android_quick_login_status("当前版本不支持手机 QQ 一键登录。")
		return
	if _host == null:
		_dialog.set_android_quick_login_status("登录服务尚未就绪，请稍后重试。")
		return
	var route := _dialog.route()
	if not bool(_plugin.call(&"start_qq_quick_login", RocoEdgeAuthRoute.client_wire(route), RocoEdgeAuthRoute.distribution_wire(route))):
		_dialog.set_android_quick_login_status("无法启动手机 QQ 登录，请稍后重试。")
		return
	_dialog.set_android_quick_login_pending(true)


func cancel() -> void:
	_dialog.set_android_quick_login_pending(false)
	if _plugin != null:
		_plugin.call(&"cancel_qq_quick_login")
	_dialog.set_android_quick_login_status("已取消手机 QQ 登录，可重新尝试。")


func open_settings() -> void:
	if _plugin != null:
		_plugin.call(&"open_qq_login_settings")


func on_completed() -> void:
	# A wake-up may be duplicated after its one-shot result was consumed.
	# Absence is not a new failure and must not overwrite an active code exchange.
	consume_callback()


func on_failed(message: String) -> void:
	if not consume_callback():
		var failure := message if not message.is_empty() else "手机 QQ 登录失败，请重试。"
		push_warning("Mobile QQ failure wake-up without a stored result: %s" % failure)


func on_cancelled() -> void:
	consume_callback()


## 一次 code 交换已经收尾（成功或失败）后解除等待态；空消息表示只解锁不改状态行。
func reset(message: String = "") -> void:
	_dialog.set_android_quick_login_pending(false)
	if not message.is_empty():
		_dialog.set_android_quick_login_status(message)


## 共享认证命令的两种回执只关心是否收尾了本适配器发起的那次交换。
func on_auth_state(operation: int) -> void:
	if operation == RocoEdgeRequestOperation.AUTH_LOGIN_WITH_QQ_OAUTH_CODE:
		reset("")


func on_command_failed(operation: int, message: String) -> void:
	if operation == RocoEdgeRequestOperation.AUTH_LOGIN_WITH_QQ_OAUTH_CODE:
		reset(message)


## 插件信号只是唤醒；结果必须从一次性存储里取。冷启动时宿主可能还没 bind，
## 此时留到 bind 之后延迟再取。
func consume_callback() -> bool:
	if _plugin == null or _host == null:
		return false
	var callback := AndroidQqCallback.decode(_plugin.call(&"take_qq_quick_login_callback"))
	if callback is AndroidQqCallback.Empty:
		return false
	_dialog.set_android_quick_login_pending(false)
	if callback is AndroidQqCallback.Completed:
		var completed := callback as AndroidQqCallback.Completed
		_dialog.set_android_quick_login_status("已收到手机 QQ 授权，正在登录…")
		if not bool(_host.login_with_qq_oauth_code(completed.code, completed.route)):
			_dialog.set_android_quick_login_status("手机 QQ 授权成功，但暂时无法完成登录，请重试。")
	elif callback is AndroidQqCallback.Failure:
		var failure := callback as AndroidQqCallback.Failure
		push_warning("Mobile QQ quick login failed (%s, %s): %s" % [failure.code, failure.field, failure.message])
		_dialog.set_android_quick_login_status(failure.message)
	elif callback is AndroidQqCallback.Cancelled:
		_dialog.set_android_quick_login_status("已取消手机 QQ 登录，可重新尝试。")
	return true
