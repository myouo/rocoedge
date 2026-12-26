extends Control
class_name RocoEdgeDesktopDropdown

signal item_selected(index: int)

const MAX_ITEMS := 6
const CHEVRON_DOWN: Texture2D = preload("res://Assets/UI/CombatInspector/Desktop/chevron-down.svg")
const CHEVRON_UP: Texture2D = preload("res://Assets/UI/CombatInspector/Desktop/chevron-up.svg")

@export var items: PackedStringArray = PackedStringArray():
	set(value):
		items = value
		_sync_items()

@export var item_ids: PackedInt32Array = PackedInt32Array()

@export var disabled_items: PackedInt32Array = PackedInt32Array():
	set(value):
		disabled_items = value
		_sync_items()

@export var selected := 0:
	set(value):
		if items.is_empty():
			selected = value
			return
		var clamped := clampi(value, 0, items.size() - 1)
		selected = clamped
		_sync_selection()

@export var disabled := false:
	set(value):
		disabled = value
		if disabled and _open:
			close_menu()
		_sync_disabled()

var item_count: int:
	get:
		return items.size()

var _open := false
var _item_buttons: Array[Button] = []

@onready var _trigger: Button = $Trigger
@onready var _value_label: Label = $Trigger/Padding/Row/Value
@onready var _chevron: TextureRect = $Trigger/Padding/Row/Chevron
@onready var _menu: PanelContainer = $Menu
@onready var _list: VBoxContainer = $Menu/List


func _ready() -> void:
	_trigger.pressed.connect(toggle_menu)
	visibility_changed.connect(_on_visibility_changed)
	for idx: int in range(MAX_ITEMS):
		var button := _list.get_node("Item%d" % idx) as Button
		_item_buttons.append(button)
		button.pressed.connect(_choose.bind(idx))
	_menu.hide()
	_sync_items()
	_sync_selection()
	_sync_disabled()


func select(index: int) -> void:
	if index < 0 or index >= items.size() or is_item_disabled(index):
		return
	selected = index


func is_item_disabled(index: int) -> bool:
	return disabled_items.has(index)


func get_item_id(index: int) -> int:
	if index < 0 or index >= items.size():
		return -1
	if index < item_ids.size():
		return item_ids[index]
	return index


func get_item_index(id: int) -> int:
	for idx: int in range(items.size()):
		if get_item_id(idx) == id:
			return idx
	return -1


func get_selected_id() -> int:
	return get_item_id(selected)


func is_menu_open() -> bool:
	return _open


func menu_panel() -> PanelContainer:
	return _menu


func item_button(index: int) -> Button:
	if index < 0 or index >= _item_buttons.size():
		return null
	return _item_buttons[index]


func toggle_menu() -> void:
	if disabled or items.is_empty():
		return
	if _open:
		close_menu()
	else:
		open_menu()


func open_menu() -> void:
	if disabled or items.is_empty() or not is_inside_tree():
		return
	_open = true
	_sync_items()
	_sync_selection()
	_trigger.set_pressed_no_signal(true)
	_chevron.texture = CHEVRON_UP
	_menu.show()
	_place_menu()
	_place_menu.call_deferred()


func close_menu() -> void:
	if not _open:
		return
	_open = false
	if is_node_ready():
		_menu.hide()
		_trigger.set_pressed_no_signal(false)
		_chevron.texture = CHEVRON_DOWN


func _effective_z_index() -> int:
	var total := 0
	var current: Node = self
	while current != null:
		if current is CanvasItem:
			var item := current as CanvasItem
			total += item.z_index
			if not item.z_as_relative:
				break
		current = current.get_parent()
	return total


func _place_menu() -> void:
	if not _open or not is_inside_tree():
		return
	_menu.z_as_relative = false
	_menu.z_index = maxi(60, _effective_z_index() + 20)
	var xform := get_global_transform_with_canvas()
	var scale_vec := xform.get_scale()
	var origin := xform.origin
	var trigger_size := size * scale_vec
	var width_local := maxf(size.x, 160.0)
	_menu.custom_minimum_size = Vector2(width_local, 0.0)
	_menu.size = Vector2(width_local, 0.0)
	_menu.reset_size()
	if _menu.size.x < width_local:
		_menu.size.x = width_local
	_menu.scale = scale_vec
	var viewport_size := get_viewport_rect().size
	var menu_w := _menu.size.x * scale_vec.x
	var menu_h := _menu.size.y * scale_vec.y
	var gap := 6.0 * scale_vec.y
	var pos_x := clampf(origin.x, 8.0, maxf(8.0, viewport_size.x - menu_w - 8.0))
	var pos_y := origin.y + trigger_size.y + gap
	if pos_y + menu_h > viewport_size.y - 8.0:
		var above_y := origin.y - menu_h - gap
		if above_y >= 8.0:
			pos_y = above_y
		else:
			pos_y = maxf(8.0, viewport_size.y - menu_h - 8.0)
	var vp := get_viewport()
	if vp != null:
		var vp_xform := vp.get_final_transform()
		var snapped_phys := (vp_xform * Vector2(pos_x, pos_y)).round()
		_menu.position = vp_xform.affine_inverse() * snapped_phys
	else:
		_menu.position = Vector2(roundf(pos_x), roundf(pos_y))


func _choose(index: int) -> void:
	if disabled or index < 0 or index >= items.size() or is_item_disabled(index):
		return
	selected = index
	close_menu()
	item_selected.emit(index)


func _sync_items() -> void:
	if not is_node_ready():
		return
	for idx: int in range(_item_buttons.size()):
		var button := _item_buttons[idx]
		var shown := idx < items.size()
		button.visible = shown
		if shown:
			var item_disabled := is_item_disabled(idx)
			button.disabled = item_disabled
			button.mouse_default_cursor_shape = Control.CURSOR_ARROW if item_disabled else Control.CURSOR_POINTING_HAND
			var label := button.get_node("Padding/Row/Text") as Label
			label.text = items[idx]
			label.modulate = Color(1, 1, 1, 0.45 if item_disabled else 1.0)


func _sync_selection() -> void:
	if not is_node_ready():
		return
	_value_label.text = items[selected] if selected >= 0 and selected < items.size() else ""
	for idx: int in range(_item_buttons.size()):
		var button := _item_buttons[idx]
		var active := idx == selected and idx < items.size()
		button.set_pressed_no_signal(active)
		var check := button.get_node("Padding/Row/Check") as Label
		check.visible = active


func _sync_disabled() -> void:
	if not is_node_ready():
		return
	_trigger.disabled = disabled
	_value_label.modulate = Color(1, 1, 1, 0.52 if disabled else 1.0)
	_chevron.modulate = Color(1, 1, 1, 0.45 if disabled else 1.0)


func _on_visibility_changed() -> void:
	if not is_visible_in_tree() and _open:
		close_menu()


func _input(event: InputEvent) -> void:
	if not _open or not is_visible_in_tree():
		return
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.pressed:
			var point := mouse.position
			var menu_rect := Rect2(_menu.position, _menu.size * _menu.scale)
			var trigger_xform := get_global_transform_with_canvas()
			var trigger_rect := Rect2(trigger_xform.origin, size * trigger_xform.get_scale())
			if not menu_rect.has_point(point) and not trigger_rect.has_point(point):
				close_menu()
				get_viewport().set_input_as_handled()
	elif event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and event.is_action_pressed("ui_cancel"):
			close_menu()
			_trigger.grab_focus()
			get_viewport().set_input_as_handled()


func _exit_tree() -> void:
	close_menu()
