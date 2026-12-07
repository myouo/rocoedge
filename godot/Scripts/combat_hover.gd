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


var _hud: RocoEdgeCombatHudDetails = null
var _entries: Dictionary[int, Entry] = {}
var _positions: Dictionary[int, Vector2] = {}
var _target: Control
var _pending: Control
@onready var _delay: Timer = $HoverDelay

func bind(hud: RocoEdgeCombatHudDetails) -> void:
	_hud = hud
	_delay.timeout.connect(_show_pending)
	for source_id: int in [74, 75, 76, 77, 78, 80, 81, 82, 83, 84, 110, 111, 166, 168, 170]:
		var node := _hud.source_node(source_id) as Control
		node.set_meta("hover_source", source_id)
		connect_target(node, source_id in [166, 168, 170])
	for node: Control in _hud._nodes.values():
		_positions[int(node.get_meta("source_node"))] = node.position
	_hud.visibility_changed.connect(func() -> void:
		if not _hud.is_visible_in_tree(): hide_all()
	)

func connect_target(node: Control, delayed: bool) -> void:
	node.mouse_filter = Control.MOUSE_FILTER_STOP
	node.tooltip_text = ""
	_connect_once(node.mouse_entered, _enter.bind(node, 0.15 if delayed else 0.0))
	_connect_once(node.mouse_exited, _leave.bind(node))
	_connect_once(node.tree_exiting, _leave.bind(node))
	_connect_once(node.gui_input, _on_hover_input.bind(node, delayed))
	_connect_once(node.visibility_changed, _on_target_visibility.bind(node))


func _connect_once(event: Signal, callback: Callable) -> void:
	if not event.is_connected(callback): event.connect(callback)

func _on_target_visibility(node: Control) -> void:
	if not node.is_visible_in_tree(): _leave(node)

func bind_buff(node: Control, text: String) -> void:
	node.set_meta("official_tip", text)
	connect_target(node, true)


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
	if intimacy != null:
		match intimacy.kind:
			RocoEdgeCombatHistoryIntimacy.FRIENDLY: text = "精力+10，物防+10"
			RocoEdgeCombatHistoryIntimacy.CLOSE: text = "精力+10，魔防+10"
			RocoEdgeCombatHistoryIntimacy.INSEPARABLE: text = "精力+10，物攻+10"
			RocoEdgeCombatHistoryIntimacy.SOULMATE: text = "精力+10，魔攻+10"
	_entries[source_id] = BubbleEntry.new(text)
	_refresh(source_id)

func set_weather(text: String) -> void:
	_entries[170] = BubbleEntry.new(text)
	_refresh(170)

func _refresh(source_id: int) -> void:
	if is_instance_valid(_target) and int(_target.get_meta("hover_source", -1)) == source_id:
		show_target(_target)

func _enter(node: Control, delay: float) -> void:
	hide_all()
	if not _hud._input_context().battle_controls(): return
	_pending = node
	if delay > 0:
		_delay.start(delay)
	else:
		_show_pending()

func _leave(node: Control) -> void:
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
		if event.pressed: _enter(node, 0.75 if delayed else 0.0)
		else: _leave(node)
	elif event is InputEventMouseButton and event.pressed and delayed:
		_leave(node)

func _show_pending() -> void:
	var node := _pending
	_pending = null
	if is_instance_valid(node) and node.is_visible_in_tree(): show_target(node)

func hide_all() -> void:
	_delay.stop()
	_pending = null
	_target = null
	if _hud == null: return
	_hud.get_node("HoverBubble").visible = false
	_hud.get_node("BloodlineTooltip").visible = false
	for group: int in [5, 7, 26, 27]: _show_group(group, false)

func clear() -> void:
	hide_all()
	_entries.clear()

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
