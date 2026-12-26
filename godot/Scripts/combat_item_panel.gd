extends RocoEdgeCombatInputSurface
class_name RocoEdgeCombatItemPanel

## The official six-cell H5 item/capture surface. Item categories and action gates
## come from the runtime; this node only binds the static cells and emits selection.

signal item_selected(item_id: int, kind: int)
signal closed
signal capture_rate_display_changed(display: RocoEdgeCombatCaptureRateDisplay)

var _state := RocoEdgeCombatItemPage.create()
var _capture_rate_source: RocoEdgeCombatCaptureRateSource = null
var _capture_preview_item_id := 0
var _capture_preview_text := ""
var _hovered_capture_slot := -1
var _capture_preview_enabled := false
var _capture_preview_active := false

@onready var _previous: Button = $PagePrev
@onready var _next: Button = $PageNext
@onready var _page_text: Label = $PageText
@onready var _empty_message: Label = $EmptyMessage
@onready var _hover: RocoEdgeOfficialItemTooltip = $ItemTooltip

var _host: Variant = null
var _cells: Array[Button] = []


func _ready() -> void:
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			if _hover != null: _hover.hide_tip()
			_reset_capture_preview(true)
	)
	for slot in range(RocoEdgeCombatItemPage.page_size()):
		var cell := get_node("ItemCell%d" % slot) as Button
		cell.pressed.connect(_select.bind(slot))
		cell.mouse_entered.connect(_highlight.bind(slot, true))
		cell.mouse_exited.connect(_highlight.bind(slot, false))
		_cells.append(cell)
	_previous.pressed.connect(_previous_page)
	_next.pressed.connect(_next_page)
	_render()


func bind(runtime_host: Variant) -> void:
	_host = runtime_host
	if runtime_host == null:
		_reset_capture_preview(true)
		_capture_rate_source = null
		_capture_preview_enabled = false
		_state.reset()
	for cell in _cells:
		var icon := cell.get_node("Icon") as RocoEdgeOfficialRemoteImage
		icon.bind(runtime_host if runtime_host != null and runtime_host.has_signal("asset_cached") else null)


func show_items(items: Array[RocoEdgeCombatItem], kind: int, enabled: bool) -> void:
	if _state.kind() != kind:
		_reset_capture_preview(true)
	if not _state.show_items(items, kind, enabled):
		push_error(_state.error_message())
	visible = true
	_render()


func inventory_received(items: Array[RocoEdgeCombatItem]) -> void:
	_reset_capture_preview(true)
	if not _state.inventory_received(items):
		push_error(_state.error_message())
	_render()


func reset_pages() -> void:
	_reset_capture_preview(true)
	_state.reset()
	if _hover != null: _hover.hide_tip()
	_render()


func clear_capture_preview() -> void:
	_reset_capture_preview(true)
	if _hover != null:
		_hover.hide_tip()


func close() -> void:
	_reset_capture_preview(true)
	visible = false
	if _hover != null: _hover.hide_tip()
	closed.emit()


func _exit_tree() -> void:
	bind(null)


func _unhandled_input(event: InputEvent) -> void:
	if _input_context().battle_controls() and visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()


func _previous_page() -> void:
	if not _input_context().battle_controls(): return
	_reset_capture_preview(true)
	if _hover != null: _hover.hide_tip()
	_state.previous()
	_render()


func _next_page() -> void:
	if not _input_context().battle_controls(): return
	_reset_capture_preview(true)
	if _hover != null: _hover.hide_tip()
	_state.next()
	_render()


func _select(slot: int) -> void:
	if not _input_context().battle_controls() or not _state.selectable(slot): return
	var item := _state.item(slot)
	_reset_capture_preview(true)
	if item != null: item_selected.emit(item.item_id(), _state.kind())


func _highlight(slot: int, hovered: bool) -> void:
	var highlight := _cells[slot].get_node("HighlightArt") as TextureRect
	highlight.visible = hovered and _state.selectable(slot)
	if int(_state.kind()) != RocoEdgeCombatItemPage.CAPTURE:
		return
	if not _capture_preview_enabled:
		return
	if not _input_context().battle_controls():
		_reset_capture_preview(true)
		return
	if hovered:
		_hovered_capture_slot = slot
		_apply_capture_preview(slot)
	elif _hovered_capture_slot == slot:
		_reset_capture_preview(true)


## The Stage supplies a source projection from the current rival read display.
## A rebind refreshes the currently hovered item without rereading inventory.
func set_capture_rate_source(
	source: RocoEdgeCombatCaptureRateSource,
	allow_preview := true
) -> void:
	if not allow_preview:
		_reset_capture_preview(true)
		_capture_rate_source = null
		_capture_preview_enabled = false
		return
	if _capture_preview_active and _capture_rate_source != null and _capture_rate_source != source:
		_emit_capture_rate_display(_capture_rate_source.reset())
	_capture_rate_source = source
	_capture_preview_enabled = true
	if _hovered_capture_slot >= 0 and int(_state.kind()) == RocoEdgeCombatItemPage.CAPTURE:
		_apply_capture_preview(_hovered_capture_slot)


func _apply_capture_preview(slot: int) -> void:
	if not _input_context().battle_controls():
		_reset_capture_preview(true)
		return
	if int(_state.kind()) != RocoEdgeCombatItemPage.CAPTURE:
		_reset_capture_preview(true)
		return
	var item := _state.item(slot)
	if item == null:
		_reset_capture_preview(true)
		return
	_capture_preview_active = true
	_capture_preview_item_id = int(item.item_id())
	var display: RocoEdgeCombatCaptureRateDisplay = _capture_rate_source.preview(item) if _capture_rate_source != null else null
	_emit_capture_rate_display(display)
	_capture_preview_text = "捕获概率未知" if display == null else "捕获概率%d%%" % int(display.tooltip_value())
	_set_item_tooltip(slot, item)


func _reset_capture_preview(clear_hovered_slot: bool) -> void:
	if _capture_preview_active:
		var reset_display: RocoEdgeCombatCaptureRateDisplay = null
		if _capture_rate_source != null:
			reset_display = _capture_rate_source.reset()
		_emit_capture_rate_display(reset_display)
	_capture_preview_active = false
	var slot := _hovered_capture_slot
	_capture_preview_item_id = 0
	_capture_preview_text = ""
	if clear_hovered_slot:
		_hovered_capture_slot = -1
	if slot >= 0:
		var item := _state.item(slot)
		if item != null:
			_set_item_tooltip(slot, item)


func _emit_capture_rate_display(display: RocoEdgeCombatCaptureRateDisplay) -> void:
	capture_rate_display_changed.emit(display)


func _set_item_tooltip(slot: int, item: RocoEdgeCombatItem) -> void:
	if _hover == null:
		return
	var body := str(item.description())
	if int(_state.kind()) == RocoEdgeCombatItemPage.CAPTURE and int(item.item_id()) == _capture_preview_item_id:
		if not body.is_empty():
			body += "\n"
		body += _capture_preview_text
	_hover.set_item(_cells[slot], item.label(), body)


func _render() -> void:
	if _cells.size() != RocoEdgeCombatItemPage.page_size():
		return
	_page_text.text = _state.page_text()
	_previous.visible = _state.previous_visible()
	RocoEdgeOfficialTextureButton.set_disabled_state(_previous, false)
	_next.visible = _state.next_visible()
	RocoEdgeOfficialTextureButton.set_disabled_state(_next, false)
	_empty_message.visible = _state.empty()
	_empty_message.text = _state.empty_text()
	for slot in range(RocoEdgeCombatItemPage.page_size()):
		var cell := _cells[slot]
		var item := _state.item(slot)
		var filled := item != null
		RocoEdgeOfficialTextureButton.set_disabled_state(cell, not _state.selectable(slot))
		if _hover != null:
			if filled:
				_set_item_tooltip(slot, item)
			else:
				_hover.set_item(cell, "", "")
		(cell.get_node("EmptyArt") as TextureRect).visible = not filled
		(cell.get_node("NormalArt") as TextureRect).visible = filled
		(cell.get_node("HighlightArt") as TextureRect).visible = false
		(cell.get_node("CountArt") as TextureRect).visible = filled
		var count := cell.get_node("Count") as Label
		count.visible = filled
		count.text = str(int(item.count())) if filled else ""
		var icon := cell.get_node("Icon") as RocoEdgeOfficialRemoteImage
		icon.visible = filled
		if filled:
			icon.load_key(RocoEdgeResourceKey.item_icon(int(item.item_id())))
		else:
			icon.show_local(null)
