extends Control
class_name RocoEdgeBagIntimacyAllocationPanel

## The official IntimacyUI allocation window, read-only.
##
## The H5 prefab edits and saves the five-stat plan; this client only exposes the
## allocation already stored on the selected pet. `Scenes/BagIntimacyAllocationPanel.tscn`
## owns the official frame, title, close button, stat icons and value columns;
## this script chooses the intimacy badge and fills the values.

signal closed

const STAT_COUNT := 5
const ALLOCATION_TOTAL := 50


class Row:
	var current: Label
	var bonus: Label
	var allocation: Label


class View:
	var close: TextureButton
	var intimacy_value: Label
	var badges: Dictionary[int, TextureRect] = {}
	var rows: Array[Row] = []
	var surplus: Label


var _view: View
var _pet: RocoEdgeSpirit = null


func _ready() -> void:
	_view = _bind_view()
	_view.close.pressed.connect(close)
	_clear()


func open(pet: RocoEdgeSpirit) -> void:
	if pet == null or _view == null:
		return
	_pet = pet
	visible = true
	_render()


func sync_pet(pet: RocoEdgeSpirit) -> void:
	if not visible:
		return
	if pet == null:
		close()
		return
	_pet = pet
	_render()


func close() -> void:
	if not visible:
		return
	visible = false
	_pet = null
	_clear()
	closed.emit()


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible:
		return
	var key := event as InputEventKey
	if key != null and key.pressed and key.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()


func _render() -> void:
	if _pet == null or _view == null:
		return
	var kind := int(_pet.intimacy_kind())
	var value := int(_pet.intimacy_value())
	var shown := kind if _view.badges.has(kind) else RocoEdgeSpirit.IN_PROGRESS
	for badge_kind: int in _view.badges:
		_view.badges[badge_kind].visible = badge_kind == shown
	_view.intimacy_value.text = (
		str(value) if kind == RocoEdgeSpirit.IN_PROGRESS
		else "?" if kind == RocoEdgeSpirit.UNKNOWN else "")

	var allocation: RocoEdgeSpiritIntimacyAllocation = _pet.intimacy_allocation()
	var values := PackedInt32Array([
		int(allocation.energy()),
		int(allocation.physical_attack()),
		int(allocation.physical_defense()),
		int(allocation.magical_attack()),
		int(allocation.magical_defense()),
	])
	var stats := PackedInt32Array([
		int(_pet.max_hp()), int(_pet.pa()), int(_pet.pd()), int(_pet.ma()), int(_pet.md()),
	])
	_apply_allocation(int(allocation.kind()), values, stats)


## The row order is the page's own: 精力 / 物攻 / 物防 / 魔攻 / 魔防. The decoded
## allocation uses the same order, so the five pairs never depend on a wire index.
func _apply_allocation(kind: int, values: PackedInt32Array, stats: PackedInt32Array) -> void:
	if _view == null or values.size() < STAT_COUNT or stats.size() < STAT_COUNT:
		return
	var unreadable := kind == RocoEdgeSpiritIntimacyAllocation.UNREADABLE
	var starter := kind == RocoEdgeSpiritIntimacyAllocation.STARTER_PET
	var allocated := kind == RocoEdgeSpiritIntimacyAllocation.ALLOCATED
	var total := 0
	for index in range(STAT_COUNT):
		var amount := int(values[index]) if allocated or kind == RocoEdgeSpiritIntimacyAllocation.UNALLOCATED else 0
		total += amount
		var row := _view.rows[index]
		# The H5 window shows the stat without its allocation, then the bonus and
		# the allocatable value. Keep those three columns distinct so the current
		# total is not counted twice next to a positive allocation.
		row.current.text = str(maxi(0, int(stats[index]) - amount))
		row.bonus.text = "+%d" % amount
		row.allocation.text = "—" if unreadable or starter else str(amount)
	if unreadable or starter:
		_view.surplus.text = "—"
	else:
		_view.surplus.text = str(maxi(0, ALLOCATION_TOTAL - total))


func _clear() -> void:
	if _view == null:
		return
	for badge: TextureRect in _view.badges.values():
		badge.visible = false
	_view.intimacy_value.text = ""
	for row: Row in _view.rows:
		row.current.text = ""
		row.bonus.text = ""
		row.allocation.text = ""
	_view.surplus.text = ""


func _bind_view() -> View:
	var view := View.new()
	view.close = $Close as TextureButton
	view.intimacy_value = $IntimacyBadge/IntimacyValue as Label
	view.badges[RocoEdgeSpirit.IN_PROGRESS] = $IntimacyBadge/IntimacyProgress as TextureRect
	view.badges[RocoEdgeSpirit.CLOSE] = $IntimacyBadge/IntimacyClose as TextureRect
	view.badges[RocoEdgeSpirit.NEVER_LEAVE] = $IntimacyBadge/IntimacyNeverLeave as TextureRect
	view.badges[RocoEdgeSpirit.INSEPARABLE] = $IntimacyBadge/IntimacyInseparable as TextureRect
	view.badges[RocoEdgeSpirit.SOULMATE] = $IntimacyBadge/IntimacySoulmate as TextureRect
	view.badges[RocoEdgeSpirit.FRIENDLY] = $IntimacyBadge/IntimacyFriendly as TextureRect
	view.surplus = $Surplus as Label
	for index in range(STAT_COUNT):
		var row := Row.new()
		row.current = get_node("Row%dCurrent" % index) as Label
		row.bonus = get_node("Row%dBonus" % index) as Label
		row.allocation = get_node("Row%dAllocation" % index) as Label
		view.rows.append(row)
	return view
