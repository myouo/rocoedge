extends Control
class_name RocoEdgeBattleHudLayoutEditor

## Interactive drag-and-toggle overlay for customizing main battle HUD group
## offsets and visibility directly on the 1600x900 battle canvas.

signal saved(prefs: RocoEdgeBattleHudPreferences)
signal cancelled(initial_prefs: RocoEdgeBattleHudPreferences)

const GROUP_NAMES: PackedStringArray = [
	"我方角色",
	"对手角色",
	"我方强化/异常",
	"对手强化/异常",
	"顶部天气/倒计时",
	"左下角回合摘要",
	"我方战斗标记",
	"对手战斗标记",
]

var _hud_details: RocoEdgeCombatHudDetails = null
var _initial_prefs: RocoEdgeBattleHudPreferences = null
var _draft_prefs: RocoEdgeBattleHudPreferences = null
var _handles: Array[Panel] = []
var _labels: Array[Label] = []
var _toggles: Array[Button] = []
var _dragging_group := -1
var _drag_start_mouse := Vector2.ZERO
var _drag_start_offset := Vector2i.ZERO


func _ready() -> void:
	for index in range(GROUP_NAMES.size()):
		var panel := get_node("Group%d" % index) as Panel
		var lbl := panel.get_node("Label") as Label
		var toggle := panel.get_node("Toggle") as Button
		panel.gui_input.connect(_on_handle_gui_input.bind(index))
		toggle.pressed.connect(_on_toggle_pressed.bind(index))
		_handles.append(panel)
		_labels.append(lbl)
		_toggles.append(toggle)
	($Toolbar/Row/ResetBtn as Button).pressed.connect(_on_reset_pressed)
	($Toolbar/Row/CancelBtn as Button).pressed.connect(_on_cancel_pressed)
	($Toolbar/Row/DoneBtn as Button).pressed.connect(_on_done_pressed)
	visible = false


func open(hud_details: RocoEdgeCombatHudDetails, prefs: RocoEdgeBattleHudPreferences) -> void:
	_hud_details = hud_details
	_initial_prefs = prefs if prefs != null else RocoEdgeBattleHudPreferences.defaults()
	_draft_prefs = _initial_prefs
	_dragging_group = -1
	visible = true
	_refresh_handles()


func close_without_saving() -> void:
	if not visible:
		return
	_dragging_group = -1
	visible = false
	if _hud_details != null and _initial_prefs != null:
		_hud_details.apply_hud_preferences(_initial_prefs)


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_on_cancel_pressed()
		get_viewport().set_input_as_handled()


func _refresh_handles() -> void:
	if _draft_prefs == null:
		return
	for index in range(_handles.size()):
		var handle := _handles[index]
		var delta := _draft_prefs.offset(index)
		if _hud_details != null:
			var rect := _hud_details.group_rect(index)
			if rect.size.x >= 24.0 and rect.size.y >= 24.0:
				handle.position = rect.position
				handle.size = Vector2(maxf(rect.size.x, 140.0), maxf(rect.size.y, 64.0))
		var shown := _group_shown(index)
		_labels[index].text = "%s (%d, %d)" % [GROUP_NAMES[index], delta.x, delta.y]
		_toggles[index].text = "显示" if shown else "已隐藏"
		handle.modulate = Color.WHITE if shown else Color(0.85, 0.55, 0.55, 0.72)


func _group_shown(group_id: int) -> bool:
	if _draft_prefs == null:
		return true
	match group_id:
		0, 1: return _draft_prefs.show_player_avatars()
		2, 3: return _draft_prefs.show_buffs()
		4: return _draft_prefs.show_weather()
		5: return _draft_prefs.show_combat_summary()
		6, 7: return _draft_prefs.show_battle_marks()
		_: return true


func _pointer_in_editor(event: InputEventMouse) -> Vector2:
	return get_global_transform_with_canvas().affine_inverse() * event.global_position


func _on_handle_gui_input(event: InputEvent, group_id: int) -> void:
	if _draft_prefs == null:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_dragging_group = group_id
			_drag_start_mouse = _pointer_in_editor(event)
			_drag_start_offset = _draft_prefs.offset(group_id)
		elif _dragging_group == group_id:
			_dragging_group = -1
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _dragging_group == group_id:
		var moved := _pointer_in_editor(event) - _drag_start_mouse
		var nx := clampi(_drag_start_offset.x + int(roundf(moved.x)), -400, 400)
		var ny := clampi(_drag_start_offset.y + int(roundf(moved.y)), -300, 300)
		_draft_prefs = _draft_prefs.with_offset(group_id, nx, ny)
		if _hud_details != null:
			_hud_details.apply_hud_preferences(_draft_prefs)
		_refresh_handles()
		get_viewport().set_input_as_handled()


func _on_toggle_pressed(group_id: int) -> void:
	if _draft_prefs == null:
		return
	if group_id == 6 or group_id == 7:
		_draft_prefs = _draft_prefs.with_marks(
			not _draft_prefs.show_battle_marks(),
			_draft_prefs.show_inspector_marks(),
		)
	else:
		var avatars := _draft_prefs.show_player_avatars()
		var buffs := _draft_prefs.show_buffs()
		var weather := _draft_prefs.show_weather()
		var summary := _draft_prefs.show_combat_summary()
		match group_id:
			0, 1: avatars = not avatars
			2, 3: buffs = not buffs
			4: weather = not weather
			5: summary = not summary
		_draft_prefs = _draft_prefs.with_visibility(
			avatars,
			_draft_prefs.show_player_names(),
			_draft_prefs.show_player_ratings(),
			_draft_prefs.show_capture_stars(),
			_draft_prefs.show_intimacy(),
			_draft_prefs.show_equipment(),
			summary,
			buffs,
			weather,
		)
	if _hud_details != null:
		_hud_details.apply_hud_preferences(_draft_prefs)
	_refresh_handles()


func _on_reset_pressed() -> void:
	_draft_prefs = RocoEdgeBattleHudPreferences.defaults()
	if _hud_details != null:
		_hud_details.apply_hud_preferences(_draft_prefs)
	_refresh_handles()


func _on_cancel_pressed() -> void:
	close_without_saving()
	if _initial_prefs != null:
		cancelled.emit(_initial_prefs)


func _on_done_pressed() -> void:
	var committed := _draft_prefs
	_dragging_group = -1
	visible = false
	if committed != null:
		saved.emit(committed)
