extends Control
class_name RocoEdgeBagAppearancePanel
signal preview_requested(asset_id: int)

## One authored card and the appearance it currently shows.
class Cell extends RefCounted:
	var button: RocoEdgeOfficialTextureButton
	var icon: RocoEdgeOfficialRemoteImage
	var selected: TextureRect
	var state: Label

	func _init(
		cell_button: RocoEdgeOfficialTextureButton,
		cell_icon: RocoEdgeOfficialRemoteImage,
		cell_selected: TextureRect,
		cell_state: Label
	) -> void:
		button = cell_button
		icon = cell_icon
		selected = cell_selected
		state = cell_state

	static func from_button(source_button: RocoEdgeOfficialTextureButton) -> Cell:
		return Cell.new(
			source_button,
			source_button.get_node("ButtonContent/Icon") as RocoEdgeOfficialRemoteImage,
			source_button.get_node("ButtonContent/Selected") as TextureRect,
			source_button.get_node("ButtonContent/State") as Label
		)

var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _pet: RocoEdgeSpirit
var _selected := -1
var _page := 0
var _key := ""
var _query_failed := false
var _query_scheduled := false
var _cells: Array[Cell] = []
var _catalog: RocoEdgeOfficialCatalog

func _ready() -> void:
	for index in range(6):
		var button := get_node("Cell%d" % index) as RocoEdgeOfficialTextureButton
		button.pressed.connect(_select.bind(index))
		button.gui_input.connect(_scroll_appearances)
		_cells.append(Cell.from_button(button))
	$Use.pressed.connect(_apply)
	visibility_changed.connect(_on_visibility)
	$Name.add_theme_font_override("font", RocoEdgeOfficialUiLabel.font())
	$Name.add_theme_color_override("font_color", Color.WHITE)
	$Name.add_theme_color_override("font_outline_color", Color("004fb2"))
	$Name.add_theme_constant_override("outline_size", 3)

func bind(host: Variant, catalog: RocoEdgeOfficialCatalog) -> void:
	_binding.disconnect_all()
	_host = host
	_catalog = catalog
	_pet = null
	_selected = -1
	_page = 0
	_key = ""
	_query_failed = false
	for cell in _cells: cell.icon.bind(host)
	if _host != null:
		_binding.connect_to(_host, &"pet_skin_ready", _on_options, CONNECT_DEFERRED)
		_binding.connect_to(_host, &"pet_command_failed", _on_error, CONNECT_DEFERRED)

func _exit_tree() -> void: bind(null, _catalog)

func show_pet(pet: RocoEdgeSpirit) -> void:
	var key := "%d:%d:%d" % [pet.bag_index(), pet.id(), pet.caught_time()] if pet != null else ""
	if key != _key or (_pet != null and pet != null and pet.skin_id() != _pet.skin_id()):
		_query_failed = false
		_selected = -1
		_page = 0
		$Status.text = ""
	_key = key
	_pet = pet
	_render()
	if is_visible_in_tree(): _schedule_query()

func _options() -> Array[RocoEdgeSpiritSkinOption]:
	if _host == null or _pet == null or not _host.pet_skin_selection_matches(_pet.id(), _pet.bag_index()): return []
	return _host.pet_skin_options_snapshot()

func _schedule_query() -> void:
	if _query_scheduled: return
	_query_scheduled = true
	_ensure_options.call_deferred()

func _ensure_options() -> void:
	_query_scheduled = false
	if not RocoEdgeHostBinding.require_host(_host, self, "_ensure_options"): return
	if _pet == null or not is_visible_in_tree() or _query_failed: return
	if not _host.pet_skin_selection_matches(_pet.id(), _pet.bag_index()) and not _host.pending_operation(RocoEdgeRequestOperation.SKIN) and not _host.pending_operation(RocoEdgeRequestOperation.EQUIP_SKIN):
		$Status.text = "正在读取外观…"
		if not _host.pet_query_skin(_pet.bag_index()): $Status.text = "外观读取失败，请重新打开外观页"

func _on_visibility() -> void:
	if is_visible_in_tree():
		_query_failed = false
		_schedule_query()

func reset_selection() -> void:
	_selected = -1
	_page = 0
	_render()

func preview_asset_id() -> int:
	var options := _options()
	if _selected >= 0 and _selected < options.size(): return options[_selected].asset_id()
	return 0

func _render() -> void:
	var options := _options()
	if _selected < 0 or _selected >= options.size():
		_selected = 0 if not options.is_empty() else -1
		for index in range(options.size()):
			if options[index].equipped(): _selected = index
		_page = maxi(0, _selected / 6)
	var busy: bool = _host != null and _host.pending_operation(RocoEdgeRequestOperation.EQUIP_SKIN)
	for index in range(6):
		var absolute := _page * 6 + index
		var cell: Cell = _cells[index]
		var option: RocoEdgeSpiritSkinOption = options[absolute] if absolute < options.size() else null
		cell.button.visible = option != null
		RocoEdgeOfficialTextureButton.set_disabled_state(cell.button, busy)
		cell.selected.visible = option != null and absolute == _selected
		cell.state.text = "使用中" if option != null and option.equipped() else "未获得" if option != null and not option.owned() else ""
		if option != null:
			cell.icon.load_key(RocoEdgeResourceKey.spirit_icon(option.asset_id()))
			cell.icon.self_modulate = Color.WHITE if option.owned() else Color(0.5, 0.5, 0.5)
		else: cell.icon.show_local(null)
	var chosen: RocoEdgeSpiritSkinOption = options[_selected] if _selected >= 0 and _selected < options.size() else null
	$Name.text = chosen.name() if chosen != null else ""
	$Description.text = chosen.description() if chosen != null else ""
	$Use.visible = chosen != null and chosen.owned()
	RocoEdgeOfficialTextureButton.set_disabled_state($Use, busy or chosen == null or chosen.equipped())

func _select(index: int) -> void:
	var absolute := _page * 6 + index
	if absolute >= _options().size(): return
	_selected = absolute
	_render()
	preview_requested.emit(preview_asset_id())

func _turn_page(delta: int) -> void:
	_page = clampi(_page + delta, 0, maxi(0, (_options().size() - 1) / 6))
	_render()

func _apply() -> void:
	if $Use.disabled or _pet == null: return
	var options := _options()
	if _selected < 0 or _selected >= options.size(): return
	var option := options[_selected]
	if not option.owned() or option.equipped(): return
	if _host.pet_equip_skin(_pet.bag_index(), option.skin_index()):
		$Status.text = "正在使用外观…"
		_render()
	else: $Status.text = "外观操作未能提交，请稍后重试"

func _on_options(_id: int, bag_index: int, _values: Array[RocoEdgeSpiritSkinOption]) -> void:
	if _pet == null or not is_visible_in_tree(): return
	if bag_index != _pet.bag_index():
		_schedule_query()
		return
	$Status.text = ""
	_render()
	preview_requested.emit(preview_asset_id())

func _on_error(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if operation not in [RocoEdgeRequestOperation.SKIN, RocoEdgeRequestOperation.EQUIP_SKIN]: return
	_query_failed = operation == RocoEdgeRequestOperation.SKIN
	$Status.text = message
	_render()


func _scroll_appearances(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		if _host != null and _host.pending_operation(RocoEdgeRequestOperation.EQUIP_SKIN): return
		_turn_page(1 if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1)
		get_viewport().set_input_as_handled()
