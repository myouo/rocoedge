extends RocoEdgeCombatInputSurface
class_name RocoEdgeCombatPetPanel

## Static H5 SpiritContentUI_1600 and six SpiritCellUI_1600 instances.
## Runtime supplies roster facts and action permission; this node binds those facts.

signal spirit_selected(position: int)
signal closed

const SLOT_COUNT := 6
const DEAD_ICON_MATERIAL = preload("res://Assets/Shaders/combat_spirit_gray.tres")
const ICON_MATERIAL = preload("res://Assets/Shaders/combat_spirit_icon.tres")

var _cells: Array[Button] = []
var _forced := false
var _can_change := false
var _side: RocoEdgeCombatReadView.ReadSide
var _tooltip_slot := -1
var _simulated_slot := -1
var _active_position_override := -1
var _painted := false

const SKILL_TOOLTIP_SOURCES := [2, 3, 4, 5, 6, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37]


func _ready() -> void:
	for slot in range(SLOT_COUNT):
		var cell := get_node("SpiritCell%d" % slot) as Button
		cell.pressed.connect(_select.bind(slot))
		cell.mouse_entered.connect(_highlight.bind(slot, true))
		cell.mouse_exited.connect(_highlight.bind(slot, false))
		cell.mouse_entered.connect(_show_skill_tooltip.bind(slot))
		cell.mouse_exited.connect(_hide_skill_tooltip.bind(slot))
		cell.gui_input.connect(_on_cell_input.bind(slot))
		_cells.append(cell)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree(): _hide_skill_tooltip()
	)
	visible = false


func bind(runtime_host: Variant) -> void:
	_painted = false
	for cell in _cells:
		var icon := cell.get_node("Source8/Icon") as RocoEdgeOfficialRemoteImage
		icon.bind(runtime_host if runtime_host != null and runtime_host.has_signal("asset_cached") else null)


func show_choices(
	side: RocoEdgeCombatReadView.ReadSide, forced: bool, can_change: bool, active_position_override := -1
) -> void:
	# Source SpiritCell.data refreshes the visible skill columns. A media/read
	# refresh is not mouse-out; empty data and hiding retire the hover separately.
	var unchanged := visible and _painted and _same_menu_content(_side, side) and _forced == forced and _can_change == can_change and _active_position_override == active_position_override
	_side = side
	_forced = forced
	_can_change = can_change
	_active_position_override = active_position_override
	visible = true
	if unchanged: return
	_painted = true
	_render()


func _same_menu_content(left: RocoEdgeCombatReadView.ReadSide, right: RocoEdgeCombatReadView.ReadSide) -> bool:
	if left == right: return true
	if left == null or right == null or left.active_position != right.active_position or left.spirits.size() != right.spirits.size(): return false
	for index in range(left.spirits.size()):
		var a := left.spirits[index]
		var b := right.spirits[index]
		if a == b: continue
		if a == null or b == null: return false
		if a.spirit_id != b.spirit_id or a.skin_id != b.skin_id or a.name != b.name or a.level != b.level or a.current_hp != b.current_hp or a.max_hp != b.max_hp or a.skills.size() != b.skills.size(): return false
		for slot in range(a.skills.size()):
			var x := a.skills[slot]
			var y := b.skills[slot]
			if x == y: continue
			if x == null or y == null: return false
			if x.slot != y.slot or x.name != y.name or x.pp_left != y.pp_left or x.pp_max != y.pp_max or x.power != y.power: return false
			if x.property != y.property:
				if x.property == null or y.property == null or x.property.name != y.property.name: return false
	return true


func hide_choices() -> void:
	if _forced or not _input_context().battle_controls():
		return
	_hide_skill_tooltip()
	visible = false
	closed.emit()


func _exit_tree() -> void:
	bind(null)


func _unhandled_input(event: InputEvent) -> void:
	if _input_context().battle_controls() and visible and not _forced and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		hide_choices()
		get_viewport().set_input_as_handled()


func _render() -> void:
	var spirits: Array[RocoEdgeCombatReadView.Spirit] = []
	var active_position := 0
	if _side != null:
		spirits = _side.spirits
		active_position = _active_position_override if _active_position_override >= 0 else _side.active_position
	for slot in range(SLOT_COUNT):
		var cell := _cells[slot]
		var spirit: RocoEdgeCombatReadView.Spirit = spirits[slot] if slot < spirits.size() else null
		var filled := spirit != null
		var alive := filled and spirit.current_hp > 0
		var selected := slot + 1 == active_position
		RocoEdgeOfficialTextureButton.set_disabled_state(cell, not _can_change or not alive or selected)
		cell.tooltip_text = ""
		_set_source(cell, 12, not filled)
		_set_source(cell, 13, filled)
		_set_source(cell, 11, false)
		_set_source(cell, 9, selected and filled)
		for source_id: int in [8, 10, 16, 17, 18, 19, 20]:
			_set_source(cell, source_id, filled)
		var icon := cell.get_node("Source8/Icon") as RocoEdgeOfficialRemoteImage
		if filled and spirit.spirit_id > 0:
			var icon_id := spirit.skin_id if spirit.skin_id > 0 else spirit.spirit_id
			icon.load_key(RocoEdgeResourceKey.spirit_icon(icon_id))
		icon.material = DEAD_ICON_MATERIAL if filled and not alive else ICON_MATERIAL
		(cell.get_node("Source17/Artwork") as TextureProgressBar).value = clampf(float(spirit.current_hp) / spirit.max_hp, 0.0, 1.0) if filled and spirit.max_hp > 0 else 0.0
		(cell.get_node("Source10/Text") as Label).text = "%d/%d" % [spirit.current_hp, spirit.max_hp] if filled else ""
		(cell.get_node("Source19/Text") as Label).text = str(spirit.level) if filled else ""
		(cell.get_node("Source20/Text") as Label).text = spirit.name if filled else ""
		cell.modulate = Color.WHITE
	# A content refresh must not erase the replay's simulated cell click.
	if _simulated_slot >= 0:
		_paint_simulated_source(_simulated_slot, true)
	if _tooltip_slot >= 0:
		_show_skill_tooltip(_tooltip_slot)


func _set_source(cell: Button, source_id: int, shown: bool) -> void:
	var node := cell.get_node_or_null("Source%d" % source_id) as Control
	if node != null:
		node.visible = shown


static func _skill_for_slot(
	skills: Array[RocoEdgeCombatReadView.Skill], slot: int
) -> RocoEdgeCombatReadView.Skill:
	for skill: RocoEdgeCombatReadView.Skill in skills:
		if skill != null and skill.slot == slot:
			return skill
	return null


func _show_skill_tooltip(slot: int) -> void:
	if not _input_context().battle_controls():
		_hide_skill_tooltip()
		return
	if not is_visible_in_tree() or slot < 0 or slot >= _cells.size():
		return
	var spirit: RocoEdgeCombatReadView.Spirit = null
	if _side != null and slot < _side.spirits.size():
		spirit = _side.spirits[slot]
	if spirit == null:
		_hide_skill_tooltip()
		return
	if _tooltip_slot != slot:
		_hide_skill_tooltip()
	_tooltip_slot = slot
	var cell := _cells[slot]
	cell.z_index = 30
	for source_id: int in SKILL_TOOLTIP_SOURCES:
		_set_source(cell, source_id, true)
	var skills := spirit.skills
	for index in range(4):
		var skill := _skill_for_slot(skills, index)
		var property_name := skill.property.name if skill != null and skill.property != null else ""
		var source_id := 22 + index * 4
		(cell.get_node("Source%d/Text" % source_id) as Label).text = skill.name if skill != null else ""
		(cell.get_node("Source%d/Text" % (source_id + 1)) as Label).text = property_name
		(cell.get_node("Source%d/Text" % (source_id + 2)) as Label).text = "PP:%d/%d" % [skill.pp_left, skill.pp_max] if skill != null else ""
		(cell.get_node("Source%d/Text" % (source_id + 3)) as Label).text = "威力值:%s" % skill.power if skill != null else ""


func _hide_skill_tooltip(slot := -1) -> void:
	if slot >= 0 and slot != _tooltip_slot:
		return
	if _tooltip_slot >= 0 and _tooltip_slot < _cells.size():
		var cell := _cells[_tooltip_slot]
		cell.z_index = 0
		for source_id: int in SKILL_TOOLTIP_SOURCES:
			_set_source(cell, source_id, false)
	_tooltip_slot = -1


func _on_cell_input(event: InputEvent, slot: int) -> void:
	if event is InputEventScreenTouch:
		if event.pressed:
			_show_skill_tooltip(slot)
		else:
			_hide_skill_tooltip(slot)
	elif event is InputEventMouseMotion and (event as InputEventMouseMotion).button_mask == 0:
		if _tooltip_slot != slot:
			_show_skill_tooltip(slot)


## Replay-only hover feedback for a recorded switch click. Recorded cells stay
## disabled for submission, so this paints the authored hover art directly
## instead of routing the cell's press handler.
func simulate_press(slot: int, pressed: bool) -> void:
	if slot < 0 or slot >= _cells.size(): return
	_simulated_slot = slot if pressed else -1
	_paint_simulated_source(slot, pressed)


func _paint_simulated_source(slot: int, pressed: bool) -> void:
	for index in range(_cells.size()):
		var other := _cells[index]
		if pressed:
			if index == slot:
				var filled := _side != null and index < _side.spirits.size() and _side.spirits[index] != null
				_set_source(other, 11, true)
				_set_source(other, 13, false)
				other.pivot_offset = other.size * 0.5
				other.scale = Vector2(1.06, 1.06) if filled else Vector2.ONE
				other.modulate = Color(1.22, 1.16, 0.94, 1.0)
				other.z_index = 20
			else:
				other.scale = Vector2.ONE
				other.modulate = Color(0.55, 0.58, 0.65, 1.0)
				if index != _tooltip_slot:
					other.z_index = 0
		else:
			var filled := _side != null and index < _side.spirits.size() and _side.spirits[index] != null
			_set_source(other, 11, false)
			_set_source(other, 13, filled)
			other.scale = Vector2.ONE
			other.modulate = Color.WHITE
			if index != _tooltip_slot:
				other.z_index = 0


func _highlight(slot: int, hovered: bool) -> void:
	# Pointer feedback must not retire the replay's simulated cell click.
	if slot == _simulated_slot: return
	var cell := _cells[slot]
	var highlighted := hovered and not cell.disabled
	_set_source(cell, 11, highlighted)
	var filled := _side != null and slot < _side.spirits.size() and _side.spirits[slot] != null
	_set_source(cell, 13, filled and not highlighted)


func _select(slot: int) -> void:
	if _input_context().battle_controls() and not _cells[slot].disabled:
		spirit_selected.emit(slot + 1)
