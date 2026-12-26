extends Control
class_name RocoEdgeControlSettingsPanel

signal capture_changed
signal feedback_changed(message: String)
@export var compact := false
var _input_blocked := false

enum Capture { NONE, INSPECTOR, QUICK_ACTIONS, TOGGLE }
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _layout_binding := RocoEdgeHostBinding.new()
var _capture := Capture.NONE
var _capturing: bool:
	get: return _capture != Capture.NONE
var _keycode := KEY_TAB
var _quick_keycode := KEY_F2
var _toggle_keycode := KEY_F3
var _available := false


func _ready() -> void:
	$Panel/Change.pressed.connect(_begin_capture.bind(Capture.INSPECTOR))
	$Panel/Default.pressed.connect(_restore_default.bind(Capture.INSPECTOR))
	$Panel/QuickChange.pressed.connect(_begin_capture.bind(Capture.QUICK_ACTIONS))
	$Panel/ToggleChange.pressed.connect(_begin_capture.bind(Capture.TOGGLE))
	$Panel/ToggleDefault.pressed.connect(_restore_default.bind(Capture.TOGGLE))
	$Panel/QuickDefault.pressed.connect(_restore_default.bind(Capture.QUICK_ACTIONS))
	_layout_binding.connect_to(get_viewport(), &"size_changed", _queue_fit_fonts)
	_layout_binding.connect_to(get_window(), &"focus_exited", _cancel_capture)
	visibility_changed.connect(_visibility_changed)
	_refresh()


func bind(host: Variant) -> void:
	_set_capture(Capture.NONE)
	_binding.disconnect_all()
	_host = host
	_available = false
	if host != null and host.has_method("control_settings"):
		_binding.connect_to(host, &"control_settings_changed", _on_settings)
		_binding.connect_to(host, &"control_settings_failed", _on_failure)
		_on_settings(host.control_settings())
	_refresh()


func open() -> void:
	_set_capture(Capture.NONE)
	$Panel/Status.text = ""
	visible = true
	_refresh()


func close() -> void:
	_set_capture(Capture.NONE)
	visible = false
	_refresh()


func is_capturing() -> bool:
	return is_visible_in_tree() and _capturing


func _set_capture(value: Capture) -> void:
	if _capture == value: return
	_capture = value
	capture_changed.emit()


func _cancel_capture() -> void:
	if not _capturing: return
	_set_capture(Capture.NONE)
	$Panel/Status.text = "修改已取消。"
	_refresh()


func _on_settings(settings: RocoEdgeControlSettings) -> void:
	var shortcut := settings.inspector_shortcut()
	var quick := settings.quick_actions()
	var toggle := settings.inspector_toggle_shortcut()
	_available = shortcut != null and quick != null and toggle != null
	if _available:
		_keycode = shortcut.physical_keycode()
		_toggle_keycode = toggle.physical_keycode()
		_quick_keycode = quick.physical_keycode()
		if compact and is_capturing(): feedback_changed.emit("快捷键已保存")
		$Panel/Status.text = "已保存" if is_capturing() and not compact else ""
	else:
		$Panel/Status.text = settings.error_message()
	_refresh()


func _on_failure(error: RocoEdgeRuntimeError) -> void:
	var message := String(error.message())
	if error.retryability() == RocoEdgeRuntimeError.RETRYABILITY_RETRYABLE: message += "（可重试）"
	if compact: feedback_changed.emit(message)
	$Panel/Status.text = "" if compact else message
	_refresh()


func _refresh() -> void:
	$Panel/Key.text = "底栏切换：%s" % (OS.get_keycode_string(_keycode) if _available else "—")
	$Panel/ToggleKey.text = "透视开关：%s" % (OS.get_keycode_string(_toggle_keycode) if _available else "—")
	$Panel/ToggleChange.text = "按键…" if _capture == Capture.TOGGLE else ("修改" if compact else "修改按键")
	$Panel/QuickKey.text = "快捷菜单：%s" % (OS.get_keycode_string(_quick_keycode) if _available else "—")
	$Panel/Change.text = "按键…" if _capture == Capture.INSPECTOR else ("修改" if compact else "修改按键")
	$Panel/QuickChange.text = "按键…" if _capture == Capture.QUICK_ACTIONS else ("修改" if compact else "修改按键")
	for button: Button in [$Panel/Change, $Panel/Default, $Panel/QuickChange, $Panel/QuickDefault, $Panel/ToggleChange, $Panel/ToggleDefault]:
		button.disabled = _input_blocked or _host == null or not _available
	_queue_fit_fonts()


func _queue_fit_fonts() -> void:
	call_deferred("_fit_fonts")


func _fit_fonts() -> void:
	if not is_inside_tree(): return
	var factor := (get_viewport().get_stretch_transform() * get_global_transform_with_canvas()).get_scale().y
	if factor <= 0: return
	if compact:
		for node: Label in [$Panel/Key, $Panel/QuickKey, $Panel/ToggleKey]: node.add_theme_font_size_override(&"font_size", 17)
		for node: Button in [$Panel/Change, $Panel/Default, $Panel/QuickChange, $Panel/QuickDefault, $Panel/ToggleChange, $Panel/ToggleDefault]: node.add_theme_font_size_override(&"font_size", 16)
		$Panel/Title.add_theme_font_size_override(&"font_size", 20)
		$Panel/Status.add_theme_font_size_override(&"font_size", 14)
		return
	for node: Control in [$Panel/Key, $Panel/QuickKey, $Panel/ToggleKey, $Panel/Change, $Panel/QuickChange, $Panel/Default, $Panel/QuickDefault, $Panel/ToggleChange, $Panel/ToggleDefault]:
		node.add_theme_font_size_override(&"font_size", maxi(24 if node is Button else 26 if node in [$Panel/Key, $Panel/QuickKey, $Panel/ToggleKey] else 22, ceili(14 / factor)))
	$Panel/Title.add_theme_font_size_override(&"font_size", maxi(30, ceili(18 / factor)))
	$Panel/Status.add_theme_font_size_override(&"font_size", maxi(20, ceili(12 / factor)))


func _begin_capture(target := Capture.INSPECTOR) -> void:
	if _input_blocked or not _available: return
	_set_capture(target)
	$Panel/Status.text = "按下一个普通按键。Esc 取消修改。"
	_refresh()


func _restore_default(target := Capture.INSPECTOR) -> void:
	if _input_blocked or not _available: return
	_set_capture(Capture.NONE)
	if RocoEdgeHostBinding.require_host(_host, self, "_restore_default"):
		var saved: bool = _host.set_inspector_shortcut(KEY_TAB) if target == Capture.INSPECTOR else (_host.set_inspector_toggle_shortcut(KEY_F3) if target == Capture.TOGGLE else _host.set_quick_actions_shortcut(KEY_F2))
		if saved and compact: feedback_changed.emit("快捷键已恢复默认")
	_refresh()


func _input(event: InputEvent) -> void:
	if not is_capturing() or not event is InputEventKey:
		return
	get_viewport().set_input_as_handled()
	if not event.pressed or event.echo: return
	if event.keycode == KEY_ESCAPE:
		_set_capture(Capture.NONE)
		$Panel/Status.text = "修改已取消。"
		_refresh()
		return
	if event.ctrl_pressed or event.alt_pressed or event.shift_pressed or event.meta_pressed:
		$Panel/Status.text = "请选择一个普通按键，不需要组合键。"
		return
	var key: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
	if RocoEdgeHostBinding.require_host(_host, self, "capture_shortcut"):
		var saved: bool = _host.set_inspector_shortcut(key) if _capture == Capture.INSPECTOR else (_host.set_inspector_toggle_shortcut(key) if _capture == Capture.TOGGLE else _host.set_quick_actions_shortcut(key))
		if saved: _set_capture(Capture.NONE)
	_refresh()


func _exit_tree() -> void:
	_set_capture(Capture.NONE)
	_binding.disconnect_all()
	_layout_binding.disconnect_all()


func set_input_blocked(blocked: bool) -> void:
	_input_blocked = blocked
	if blocked: _cancel_capture()
	_refresh()


func _visibility_changed() -> void:
	if not is_visible_in_tree(): _cancel_capture()
