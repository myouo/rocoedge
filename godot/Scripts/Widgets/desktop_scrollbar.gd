extends Control
class_name RocoEdgeDesktopScrollbar

const TRACK_PADDING := 1.0
const MIN_THUMB_HEIGHT := 36.0
const WHEEL_STEP := 48.0

var _scroll: ScrollContainer = null
var _bar: VScrollBar = null
var _input_blocked := false
var _hovered := false
var _dragging := false
var _drag_grab_offset := 0.0

@onready var _track: Panel = $Track
@onready var _thumb: Panel = $Track/Thumb


func _ready() -> void:
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	_track.resized.connect(sync)
	visibility_changed.connect(_on_visibility_changed)
	_sync_paint()
	sync()


func attach(scroll: ScrollContainer) -> void:
	if _scroll == scroll:
		sync.call_deferred()
		return
	_unbind()
	_scroll = scroll
	_reset_drag()
	if _scroll == null:
		visible = false
		_sync_paint()
		return
	_bar = _scroll.get_v_scroll_bar()
	if _bar != null:
		if not _bar.value_changed.is_connected(_on_bar_value_changed):
			_bar.value_changed.connect(_on_bar_value_changed)
		if not _bar.changed.is_connected(_on_bar_changed):
			_bar.changed.connect(_on_bar_changed)
	if not _scroll.resized.is_connected(sync):
		_scroll.resized.connect(sync)
	if not _scroll.sort_children.is_connected(sync):
		_scroll.sort_children.connect(sync)
	if not _scroll.visibility_changed.is_connected(sync):
		_scroll.visibility_changed.connect(sync)
	sync()
	sync.call_deferred()


func set_input_blocked(blocked: bool) -> void:
	_input_blocked = blocked
	if blocked:
		_reset_drag()
	mouse_default_cursor_shape = Control.CURSOR_ARROW if blocked else Control.CURSOR_POINTING_HAND


func thumb_panel() -> Panel:
	return _thumb


func track_panel() -> Panel:
	return _track


func sync() -> void:
	if not is_node_ready():
		return
	if _scroll == null or _bar == null or not _scroll.is_visible_in_tree():
		visible = false
		_reset_drag()
		return
	var max_scroll := maxf(0.0, _bar.max_value - _bar.page)
	if max_scroll <= 0.5:
		visible = false
		_reset_drag()
		return
	visible = true
	var track_h := maxf(0.0, _track.size.y - TRACK_PADDING * 2.0)
	if track_h <= 0.0:
		return
	var total := maxf(1.0, _bar.max_value - _bar.min_value)
	var visible_ratio := clampf(_bar.page / total, 0.0, 1.0)
	var thumb_h := clampf(track_h * visible_ratio, minf(MIN_THUMB_HEIGHT, track_h), track_h)
	var travel := maxf(0.0, track_h - thumb_h)
	var progress := clampf((_bar.value - _bar.min_value) / max_scroll, 0.0, 1.0)
	var thumb_w := maxf(4.0, _track.size.x - 2.0)
	_thumb.position = Vector2(1.0, roundf(TRACK_PADDING + travel * progress))
	_thumb.size = Vector2(thumb_w, roundf(thumb_h))


func _gui_input(event: InputEvent) -> void:
	if _input_blocked or _scroll == null or _bar == null:
		return
	var max_scroll := maxf(0.0, _bar.max_value - _bar.page)
	if max_scroll <= 0.5:
		return
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index == MOUSE_BUTTON_WHEEL_UP or mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if mouse.pressed:
				var direction := 1.0 if mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1.0
				var factor := mouse.factor if mouse.factor > 0.0 else 1.0
				_bar.value = clampf(_bar.value + direction * WHEEL_STEP * factor, _bar.min_value, _bar.min_value + max_scroll)
				accept_event()
			return
		if mouse.button_index == MOUSE_BUTTON_LEFT:
			if mouse.pressed:
				var local_y := mouse.position.y - _track.position.y
				var thumb_top := _thumb.position.y
				var thumb_bottom := thumb_top + _thumb.size.y
				if local_y >= thumb_top and local_y <= thumb_bottom:
					_drag_grab_offset = local_y - thumb_top
				else:
					_drag_grab_offset = _thumb.size.y * 0.5
					_scroll_to_track_y(local_y)
				_dragging = true
				_sync_paint()
				accept_event()
			elif _dragging:
				_dragging = false
				_sync_paint()
				accept_event()
	elif event is InputEventMouseMotion and _dragging:
		var motion := event as InputEventMouseMotion
		if (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			_dragging = false
			_sync_paint()
			return
		var local_y := motion.position.y - _track.position.y
		_scroll_to_track_y(local_y)
		accept_event()


func _scroll_to_track_y(local_y: float) -> void:
	if _bar == null:
		return
	var track_h := maxf(0.0, _track.size.y - TRACK_PADDING * 2.0)
	var travel := maxf(0.0, track_h - _thumb.size.y)
	var max_scroll := maxf(0.0, _bar.max_value - _bar.page)
	if travel <= 0.0 or max_scroll <= 0.0:
		return
	var thumb_top := clampf(local_y - TRACK_PADDING - _drag_grab_offset, 0.0, travel)
	var fraction := thumb_top / travel
	_bar.value = _bar.min_value + fraction * max_scroll


func _on_bar_value_changed(_value: float) -> void:
	sync()


func _on_bar_changed() -> void:
	sync()


func _on_mouse_entered() -> void:
	_hovered = true
	_sync_paint()


func _on_mouse_exited() -> void:
	_hovered = false
	_sync_paint()


func _on_visibility_changed() -> void:
	if not is_visible_in_tree():
		_reset_drag()


func _reset_drag() -> void:
	_dragging = false
	_sync_paint()


func _sync_paint() -> void:
	if not is_node_ready():
		return
	if _dragging:
		_thumb.theme_type_variation = &"InspectorScrollbarThumbPressed"
	elif _hovered:
		_thumb.theme_type_variation = &"InspectorScrollbarThumbHover"
	else:
		_thumb.theme_type_variation = &"InspectorScrollbarThumb"


func _unbind() -> void:
	if is_instance_valid(_bar):
		if _bar.value_changed.is_connected(_on_bar_value_changed):
			_bar.value_changed.disconnect(_on_bar_value_changed)
		if _bar.changed.is_connected(_on_bar_changed):
			_bar.changed.disconnect(_on_bar_changed)
	if is_instance_valid(_scroll):
		if _scroll.resized.is_connected(sync):
			_scroll.resized.disconnect(sync)
		if _scroll.sort_children.is_connected(sync):
			_scroll.sort_children.disconnect(sync)
		if _scroll.visibility_changed.is_connected(sync):
			_scroll.visibility_changed.disconnect(sync)
	_bar = null
	_scroll = null


func _exit_tree() -> void:
	_reset_drag()
	_unbind()
