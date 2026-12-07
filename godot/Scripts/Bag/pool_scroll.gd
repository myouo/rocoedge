extends RefCounted
class_name RocoEdgeBagPoolScroll


## 技能池的连续分页滚动：箭头、滚动条和手柄共用同一套“是否溢出”的判据。
## 节点仍归场景所有，面板只告诉它哪些卡当前可见、提示条该由谁收起。

const VISIBLE_PAGE := 4

var _panel: Control
var _scroll: ScrollContainer
var _handle: Control
var _controls: Array[Control]
var _hide_tooltip: Callable
var _visible_count: Callable
var _dragging := false


func _init(panel: Control, hide_tooltip: Callable, visible_count: Callable) -> void:
	_panel = panel
	_scroll = panel.get_node("Scroll") as ScrollContainer
	_handle = panel.get_node("PoolHandle") as Control
	_controls = [
		panel.get_node("PoolTrack") as Control,
		_handle,
		panel.get_node("PoolUp") as Control,
		panel.get_node("PoolDown") as Control,
	]
	_hide_tooltip = hide_tooltip
	_visible_count = visible_count


func scroll(fraction: float) -> void:
	var bar := _scroll.get_v_scroll_bar() as VScrollBar
	_scroll.scroll_vertical += roundi(maxf(0, bar.max_value - bar.page) * fraction)


func sync() -> void:
	_hide_tooltip.call()
	var bar := _scroll.get_v_scroll_bar() as VScrollBar
	var available := int(_visible_count.call()) > VISIBLE_PAGE
	for child in _controls:
		child.visible = available
	var progress := float(_scroll.scroll_vertical) / maxf(1, bar.max_value - bar.page)
	_handle.position.y = float(_handle.get_meta("min_y")) + progress * float(_handle.get_meta("travel"))


func handle_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
	if _dragging and event is InputEventMouseMotion:
		var bar := _scroll.get_v_scroll_bar() as VScrollBar
		var y: float = _panel.get_local_mouse_position().y
		var top: float = float(_handle.get_meta("min_y")) + _handle.size.y / 2
		_scroll.scroll_vertical = roundi(clampf((y - top) / float(_handle.get_meta("travel")), 0, 1) * maxf(0, bar.max_value - bar.page))


func release() -> void:
	_dragging = false
