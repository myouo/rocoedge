extends Node
class_name RocoEdgeCombatHover

# One view-owned controller for the official HUD tooltip surfaces.

## What one hover surface draws. The class is the discriminator: each surface carries only the
## fields its drawer reads, so a branch below never has to guess a shape.
class Entry:
	extends RefCounted


class EquipmentEntry:
	extends Entry
	var title: String
	var body: String
	var slot: int

	func _init(equipment_title: String, equipment_body: String, equipment_slot: int) -> void:
		title = equipment_title
		body = equipment_body
		slot = equipment_slot


class GuardianEntry:
	extends Entry
	var rows: Array[String]

	func _init(guardian_rows: Array[String]) -> void:
		rows = guardian_rows


class BloodlineEntry:
	extends Entry
	var title: String
	var body: String
	var equipped: bool
	var awake: bool

	func _init(
		bloodline_title: String, bloodline_body: String, is_equipped: bool, is_awake: bool
	) -> void:
		title = bloodline_title
		body = bloodline_body
		equipped = is_equipped
		awake = is_awake


class BubbleEntry:
	extends Entry
	var body: String

	func _init(bubble_body: String) -> void:
		body = bubble_body


## Desktop hover, nearby clicks, and mobile taps resolve to the nearest visible buff
## icon within this forgiving halo (canvas pixels), keeping the small authored icons easy to hit.
const BUFF_HIT_SLOP := 24.0
## Buff hover waits briefly so sweeping across the row does not flash tooltips.
const BUFF_HOVER_DELAY := 0.15

var _hud: RocoEdgeCombatHudDetails = null
var _entries: Dictionary[int, Entry] = {}
var _positions: Dictionary[int, Vector2] = {}
var _target: Control
var _pending: Control
var _buff_targets: Array[Control] = []
var _pinned := false
var _pointer_canvas := Vector2.ZERO
var _pointer_seen := false
var _sync_queued := false
@onready var _delay: Timer = $HoverDelay

func bind(hud: RocoEdgeCombatHudDetails) -> void:
	_hud = hud
	if not _delay.timeout.is_connected(_show_pending):
		_delay.timeout.connect(_show_pending)
	for source_id: int in [74, 75, 76, 77, 78, 80, 81, 82, 83, 84, 110, 111, 166, 168, 170]:
		var node := _hud.source_node(source_id) as Control
		if node == null:
			push_error("CombatHover scene is missing hover source node: %d" % source_id)
			continue
		node.set_meta("hover_source", source_id)
		connect_target(node, source_id in [166, 168, 170])
	for node: Control in _hud._nodes.values():
		_positions[int(node.get_meta("source_node"))] = node.position
	if not _hud.visibility_changed.is_connected(_on_hud_visibility_changed):
		_hud.visibility_changed.connect(_on_hud_visibility_changed)
	var bubble := _hud.get_node_or_null("HoverBubble") as Control
	if bubble != null:
		_connect_once(bubble.visibility_changed, _on_bubble_visibility_changed)


func _on_hud_visibility_changed() -> void:
	if _hud == null: return
	if not _hud.is_visible_in_tree():
		hide_all()
	else:
		_queue_pointer_sync()


func _on_bubble_visibility_changed() -> void:
	if _hud == null: return
	var bubble := _hud.get_node_or_null("HoverBubble") as Control
	if bubble == null or bubble.visible: return
	# The shared bubble can dismiss itself (for example after its own leave delay).
	# Drop the stale buff binding so a later pointer motion can reopen it.
	if _is_buff_target(_target):
		_delay.stop()
		_pending = null
		_target = null
		_pinned = false


func connect_target(node: Control, delayed: bool, mouse_hover := true) -> void:
	node.mouse_filter = Control.MOUSE_FILTER_STOP
	node.tooltip_text = ""
	if mouse_hover:
		_connect_once(node.mouse_entered, _enter.bind(node, 0.15 if delayed else 0.0))
		_connect_once(node.mouse_exited, _leave.bind(node))
	_connect_once(node.tree_exiting, _retire_target.bind(node))
	_connect_once(node.gui_input, _on_hover_input.bind(node, delayed))
	_connect_once(node.visibility_changed, _on_target_visibility.bind(node))


func _connect_once(event: Signal, callback: Callable) -> void:
	if not event.is_connected(callback): event.connect(callback)

func _on_target_visibility(node: Control) -> void:
	if not node.is_visible_in_tree(): _retire_target(node)

func _retire_target(node: Control) -> void:
	if node == _pending or node == _target: hide_all()

func bind_buff(node: Control, text: String) -> void:
	node.set_meta("official_tip", text)
	if not _buff_targets.has(node):
		_buff_targets.append(node)
	connect_target(node, true, false)
	_queue_pointer_sync()


func _is_buff_target(node: Control) -> bool:
	return node != null and is_instance_valid(node) and node.has_meta("official_tip")


func _queue_pointer_sync() -> void:
	if _sync_queued: return
	_sync_queued = true
	_sync_pointer_after_layout.call_deferred()


func _sync_pointer_after_layout() -> void:
	_sync_queued = false
	if _hud == null or not is_instance_valid(_hud) or not _hud.is_visible_in_tree():
		return
	if not _pointer_seen or _pinned: return
	if not _hud._input_context().battle_controls(): return
	_clear_stale_buff_target()
	var buff := _buff_target_at(_pointer_canvas)
	if buff != null: _hover_buff(buff)


func _clear_stale_buff_target() -> void:
	if not _is_buff_target(_target) or _bubble_is_for(_target): return
	_delay.stop()
	_pending = null
	_target = null
	_pinned = false


func _update_buff_hover(point: Vector2) -> void:
	if _pinned: return
	if not _is_buff_target(_target) and not _is_buff_target(_pending):
		var buff := _buff_target_at(point)
		if buff == null: return
		if not _hud._input_context().battle_controls(): return
		_hover_buff(buff)
		return
	if not _hud._input_context().battle_controls():
		hide_all()
		return
	_clear_stale_buff_target()
	var buff := _buff_target_at(point)
	if buff != null:
		_hover_buff(buff)
		return
	if _point_in_bubble(point): return
	hide_all()


func _hover_buff(node: Control) -> void:
	if _target == node and _bubble_is_for(node): return
	if _pending == node and not _delay.is_stopped(): return
	hide_all()
	_pending = node
	_delay.start(BUFF_HOVER_DELAY)


func _pin_buff(node: Control) -> void:
	if not _hud._input_context().battle_controls(): return
	if _pinned and _target == node and _bubble_is_for(node): return
	var bubble := _hud.get_node_or_null("HoverBubble") as RocoEdgeTooltipBubble
	if bubble == null or not bubble.is_for(node):
		show_target(node)
	else:
		_target = node
	if _target == node and _bubble_is_for(node): _pinned = true


func _point_in_bubble(point: Vector2) -> bool:
	var bubble := _hud.get_node_or_null("HoverBubble") as Control
	return bubble != null and bubble.visible and bubble.get_global_rect().has_point(point)


func _dismiss_buff_outside(point: Vector2) -> void:
	if _is_buff_target(_pending):
		hide_all()
		return
	if not _is_buff_target(_target): return
	if _point_in_bubble(point): return
	hide_all()


func _canvas_point(viewport_position: Vector2) -> Vector2:
	return _hud.get_canvas_transform().affine_inverse() * viewport_position


func _buff_target_at(point: Vector2) -> Control:
	var best: Control = null
	var best_distance := INF
	for node: Control in _buff_targets:
		if not is_instance_valid(node) or not node.is_visible_in_tree(): continue
		var rect := node.get_global_rect()
		if not rect.has_area() or not rect.grow(BUFF_HIT_SLOP).has_point(point): continue
		var clamped := Vector2(
			clampf(point.x, rect.position.x, rect.end.x),
			clampf(point.y, rect.position.y, rect.end.y)
		)
		var distance := point.distance_squared_to(clamped)
		if distance < best_distance:
			best_distance = distance
			best = node
	return best


func set_capture_rate(source_id: int, display: RocoEdgeCombatCaptureRateDisplay) -> void:
	if source_id not in [110, 111]:
		return
	var text := "捕获概率未知" if display == null else "捕获概率%d%%" % int(display.tooltip_value())
	_entries[source_id] = BubbleEntry.new(text)
	_refresh(source_id)

func set_equipment(
	source_id: int, equipment: RocoEdgeCombatReadView.Equipment, slot: int
) -> void:
	var title: String = ["武器", "防具", "饰品"][slot]
	var body := "无"
	if equipment != null:
		title = equipment.name
		if equipment.base_effect == null:
			push_warning("Combat equipment has no base effect: id=%d" % equipment.equipment_id)
			body = "装备效果不可用"
		else:
			body = "%s：+%d" % [equipment.base_effect.attr_name, equipment.base_effect.value]
		if equipment.special_effect != null and equipment.special_effect.value != 0:
			body += "\n%s：+%d" % [equipment.special_effect.attr_name, equipment.special_effect.value]
	_entries[source_id] = EquipmentEntry.new(title, body, slot)
	_refresh(source_id)

func set_guardian(
	source_id: int, guardian: RocoEdgeCombatReadView.GuardianStats
) -> void:
	var rows: Array[String] = []
	if guardian == null:
		for label: String in ["精力", "物攻", "物防", "魔攻", "魔防"]:
			rows.append("%s：—" % label)
	else:
		rows.append("精力：+%d" % guardian.energy)
		rows.append("物攻：+%d" % guardian.attack)
		rows.append("物防：+%d" % guardian.defend)
		rows.append("魔攻：+%d" % guardian.ma)
		rows.append("魔防：+%d" % guardian.md)
	_entries[source_id] = GuardianEntry.new(rows)
	_refresh(source_id)

func set_bloodline(
	source_id: int, bloodline: RocoEdgeCombatReadView.Bloodline
) -> void:
	var title := "血脉天赋："
	var body := "血脉效果资料暂不可用"
	var equipped := false
	var awake := false
	if bloodline != null:
		title += bloodline.name
		if bloodline.has_description: body = bloodline.description
		equipped = true
		awake = bloodline.raw_level > 0
	_entries[source_id] = BloodlineEntry.new(title, body, equipped, awake)
	_refresh(source_id)

func set_intimacy(
	source_id: int, intimacy: RocoEdgeCombatReadView.Intimacy
) -> void:
	var text := "亲密度"
	if intimacy != null and not intimacy.bonus_text.is_empty():
		text = intimacy.bonus_text
	_entries[source_id] = BubbleEntry.new(text)
	_refresh(source_id)

func set_weather(text: String) -> void:
	_entries[170] = BubbleEntry.new(text)
	_refresh(170)

func _refresh(source_id: int) -> void:
	if is_instance_valid(_target) and int(_target.get_meta("hover_source", -1)) == source_id:
		show_target(_target)

func _enter(node: Control, delay: float) -> void:
	# Mobile touch also emits emulated mouse motion/enter events. A pinned touch
	# tooltip must survive those synthetic hover events until the player taps outside.
	if _pinned: return
	hide_all()
	if not _hud._input_context().battle_controls(): return
	_pending = node
	if delay > 0:
		_delay.start(delay)
	else:
		_show_pending()

func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if _hud != null and is_instance_valid(_hud):
			_pointer_canvas = _canvas_point(motion.position)
			_pointer_seen = true
			if _hud.is_visible_in_tree():
				_update_buff_hover(_pointer_canvas)
		return
	if _hud == null or not is_instance_valid(_hud) or not _hud.is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if not touch.pressed: return
		if not _hud._input_context().battle_controls(): return
		var point := _canvas_point(touch.position)
		var buff := _buff_target_at(point)
		if buff != null:
			_pin_buff(buff)
			_hud.get_viewport().set_input_as_handled()
			return
		_dismiss_buff_outside(point)
	elif event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if not mouse.pressed or mouse.button_index != MOUSE_BUTTON_LEFT: return
		if not _hud._input_context().battle_controls(): return
		var point := _canvas_point(mouse.position)
		var buff := _buff_target_at(point)
		if buff != null:
			if not _bubble_is_for(buff): show_target(buff)
			_hud.get_viewport().set_input_as_handled()
			return
		_dismiss_buff_outside(point)


func _bubble_is_for(node: Control) -> bool:
	var bubble := _hud.get_node_or_null("HoverBubble") as RocoEdgeTooltipBubble
	return bubble != null and bubble.is_for(node)

func _leave(node: Control) -> void:
	if _pinned and node == _target:
		return
	if node == _pending or node == _target:
		hide_all()

func _on_hover_input(event: InputEvent, node: Control, delayed: bool) -> void:
	if not _hud._input_context().battle_controls(): return
	if _hud != null:
		var bubble := _hud.get_node("HoverBubble") as RocoEdgeTooltipBubble
		if bubble.is_for(node) and bubble.scroll_from(event):
			node.accept_event()
			return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if _is_buff_target(node):
			if touch.pressed: _pin_buff(node)
			node.accept_event()
			return
		if touch.pressed: _enter(node, 0.75 if delayed else 0.0)
		else: _leave(node)
	elif event is InputEventMouseButton and event.pressed and delayed:
		var mouse := event as InputEventMouseButton
		if _is_buff_target(node) and mouse.button_index == MOUSE_BUTTON_LEFT:
			if not _pinned and not _bubble_is_for(node): show_target(node)
			node.accept_event()
		else:
			_leave(node)
	elif event is InputEventMouseMotion and (event as InputEventMouseMotion).button_mask == 0:
		if not _pinned and not _is_buff_target(node) and node != _target and node != _pending:
			_enter(node, 0.15 if delayed else 0.0)

func _show_pending() -> void:
	var node := _pending
	_pending = null
	if is_instance_valid(node) and node.is_visible_in_tree(): show_target(node)

func hide_all() -> void:
	_delay.stop()
	_pending = null
	_target = null
	_pinned = false
	if _hud == null: return
	_hud.get_node("HoverBubble").visible = false
	_hud.get_node("BloodlineTooltip").visible = false
	for group: int in [5, 7, 26, 27]: _show_group(group, false)

func clear() -> void:
	hide_all()
	_entries.clear()
	_buff_targets.clear()
	_pointer_seen = false
	_pointer_canvas = Vector2.ZERO

func _exit_tree() -> void:
	_delay.stop()

func _show_group(group: int, shown: bool, shift := Vector2.ZERO) -> void:
	for id: int in _hud._nodes:
		var node: Control = _hud._nodes[id]
		if int(id) == group or int(node.get_meta("source_parent", -1)) == group:
			node.visible = shown
			node.z_index = 100
			if _positions.has(id): node.position = _positions[id] + shift

func _rect_in_hud(node: Control) -> Rect2:
	var transform: Transform2D = _hud.get_global_transform().affine_inverse() * node.get_global_transform()
	return Rect2(transform * Vector2.ZERO, transform * node.size - transform * Vector2.ZERO)

func show_target(node: Control) -> void:
	hide_all()
	if not _hud._input_context().battle_controls(): return
	_target = node
	var source := int(node.get_meta("hover_source", -1))
	if node.has_meta("official_tip"):
		_show_bubble(node, str(node.get_meta("official_tip")), true)
		return
	if not _entries.has(source): return
	var entry := _entries[source]
	var own := source < 80
	if entry is EquipmentEntry:
		var equipment := entry as EquipmentEntry
		var shift := Vector2(equipment.slot * (44 if own else -44), 0)
		_show_group(26 if own else 27, true, shift)
		(_hud.source_node(130 if own else 144, "Text") as Label).text = equipment.title
		(_hud.source_node(131 if own else 145, "Text") as Label).text = equipment.body
	elif entry is GuardianEntry:
		var guardian := entry as GuardianEntry
		_show_group(5 if own else 7, true)
		for index in range(5):
			(_hud.source_node((124 if own else 138) + index, "Text") as Label).text = guardian.rows[index]
	elif entry is BloodlineEntry:
		var bloodline := entry as BloodlineEntry
		var panel := _hud.get_node("BloodlineTooltip") as Control
		var awake: bool = bloodline.awake and bloodline.equipped
		panel.size.y = 300 if awake else 60
		(panel.get_node("Background") as Control).size.y = panel.size.y
		for child in panel.get_node("State").get_children(): child.visible = false
		var state := 4 if awake else 7 if bloodline.equipped else 6
		panel.get_node("State/State%d" % state).visible = true
		(panel.get_node("State") as Control).position.y = 10 if awake else -236
		for name: String in ["Title", "Caption", "Description"]: panel.get_node(name).visible = awake
		(panel.get_node("Title") as Label).text = bloodline.title
		var label := panel.get_node("Description") as Label
		label.text = bloodline.body.replace("<br>", "\n").replace("<br/>", "\n")
		var font_size := 14
		label.add_theme_font_size_override("font_size", font_size)
		while font_size > 1 and label.get_line_count() * label.get_theme_font("font").get_height(font_size) > label.size.y:
			font_size -= 1
			label.add_theme_font_size_override("font_size", font_size)
		var rect := _rect_in_hud(node)
		panel.position = Vector2(clampf(rect.get_center().x - 110.5, 0, 1379), rect.get_center().y + 23)
		panel.visible = true
	elif entry is BubbleEntry:
		_show_bubble(node, (entry as BubbleEntry).body)

func _show_bubble(node: Control, text: String, buff := false) -> void:
	var panel := _hud.get_node("HoverBubble") as RocoEdgeTooltipBubble
	var escaped := RocoEdgeTooltipBubble.escape(text)
	panel.show_tip(node, "[color=#FF7A22]%s[/color]" % escaped if buff else escaped, 340.0, 700.0, 0.0, RocoEdgeTooltipBubble.Placement.ABOVE_CENTERED, 80.0)
