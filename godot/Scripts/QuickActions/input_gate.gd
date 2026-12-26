extends RefCounted
class_name RocoEdgeQuickActionsInputGate


## 独占输入门：业务弹窗可见，或控制设置正在捕获按键时，快捷操作让出键盘和指针。
## 这里只保存观察对象并回答「现在是否独占」；信号连接仍由协调器持有。
var _controls: Array[Control] = []
var _capture_panel: RocoEdgeControlSettingsPanel
var _secondary_panel: RocoEdgeControlSettingsPanel


func reset(controls: Array[Control] = [], capture_panel: RocoEdgeControlSettingsPanel = null) -> void:
	_controls.assign(controls)
	_capture_panel = capture_panel
	_secondary_panel = null


func controls() -> Array[Control]:
	return _controls


func capture_panel() -> RocoEdgeControlSettingsPanel:
	return _capture_panel


func set_secondary_panel(panel: RocoEdgeControlSettingsPanel) -> void:
	_secondary_panel = panel


func secondary_panel() -> RocoEdgeControlSettingsPanel:
	return _secondary_panel


func is_capturing() -> bool:
	return (
		(_capture_panel != null and is_instance_valid(_capture_panel) and _capture_panel.is_capturing())
		or (_secondary_panel != null and is_instance_valid(_secondary_panel) and _secondary_panel.is_capturing())
	)


func exclusive_active() -> bool:
	if is_capturing():
		return true
	for control in _controls:
		if control.is_visible_in_tree():
			return true
	return false
