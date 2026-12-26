extends RefCounted
class_name RocoEdgeOfficialStorageSkinPresenter

## Storage skin picker and skin-layer projection. The picker's category, page and painted
## cell options live here with the active skin ID cache and the image layers that paint the
## window. The root keeps the port, the catalog request and the command gateway; this
## presenter reads options and issues mutations through callables.

const CELL_COUNT := 5
## Skin-picker tabs are three fixed categories with two authored states. Preload the six
## textures instead of loading them on every render; both lists share the tab order the
## scene authors.
const TAB_NORMAL: Array[Texture2D] = [
	preload("res://Assets/Official/PetStorage/SkinPicker/tab-background-normal.png"),
	preload("res://Assets/Official/PetStorage/SkinPicker/tab-shelf-normal.png"),
	preload("res://Assets/Official/PetStorage/SkinPicker/tab-decoration-normal.png"),
]
const TAB_SELECTED: Array[Texture2D] = [
	preload("res://Assets/Official/PetStorage/SkinPicker/tab-background-selected.png"),
	preload("res://Assets/Official/PetStorage/SkinPicker/tab-shelf-selected.png"),
	preload("res://Assets/Official/PetStorage/SkinPicker/tab-decoration-selected.png"),
]


## The two presentation facts a skin cell derives from its typed state. `null` from
## [`skin_visual`] means the state is outside the native closed set; the cell is not painted
## as a valid locked skin.
class SkinVisual extends RefCounted:
	var art: String
	var caption: String

	func _init(cell_art: String, cell_caption: String) -> void:
		art = cell_art
		caption = cell_caption


static func skin_visual(state: int) -> SkinVisual:
	match state:
		RocoEdgeStorageSkinOption.LOCKED:
			return SkinVisual.new("locked", "尚未解锁")
		RocoEdgeStorageSkinOption.AVAILABLE:
			return SkinVisual.new("use", "点击使用")
		RocoEdgeStorageSkinOption.ACTIVE:
			return SkinVisual.new("restore", "点击还原为默认外观")
	return null


var _view: RocoEdgeOfficialStorageSceneBindings
var _options: Callable
var _active_ids: Callable
var _catalog_name: Callable
var _mutation_blocked: Callable
var _apply_skin: Callable
var _reset_skin_category: Callable
var _reset_all_skins: Callable

var _ids := RocoEdgeStorageSkinIds.new()
var _category := RocoEdgeStorageSkinOption.BACKGROUND
var _page := 0
## The option each painted cell stands for. Clicks read this typed record; the
## scene's metadata is presentation, never the mutation's source of truth.
var _cell_options: Array[RocoEdgeStorageSkinOption] = []


func _init(
	view: RocoEdgeOfficialStorageSceneBindings,
	options: Callable,
	active_ids: Callable,
	catalog_name: Callable,
	mutation_blocked: Callable,
	apply_skin: Callable,
	reset_skin_category: Callable,
	reset_all_skins: Callable
) -> void:
	_view = view
	_options = options
	_active_ids = active_ids
	_catalog_name = catalog_name
	_mutation_blocked = mutation_blocked
	_apply_skin = apply_skin
	_reset_skin_category = reset_skin_category
	_reset_all_skins = reset_all_skins


func bind() -> void:
	bind_layers()
	bind_picker()


func bind_layers() -> void:
	var layers := _view.skin_layers
	layers.background.load_finished.connect(update_visibility)
	layers.shelf.load_finished.connect(update_visibility)
	layers.decoration.load_finished.connect(update_visibility)
	for layer: RocoEdgeOfficialRemoteImage in [layers.background, layers.shelf, layers.decoration]:
		layer.load_failed.connect(update_visibility.unbind(1))
	layers.cell_source.load_finished.connect(apply_cell_source)
	layers.cell_frame_source.load_finished.connect(_apply_cell_textures, CONNECT_DEFERRED)
	layers.cell_name_source.load_finished.connect(_apply_cell_textures, CONNECT_DEFERRED)
	for index in range(_view.grid.cells.size()):
		var cell: RocoEdgeOfficialStorageSceneBindings.Cell = _view.grid.cells[index]
		cell.skin_frame.load_finished.connect(update_cell_visual.bind(index))
		cell.skin_name.load_finished.connect(update_cell_visual.bind(index))


func bind_picker() -> void:
	var picker := _view.skin_picker
	for index in range(picker.tab_buttons.size()):
		picker.tab_buttons[index].pressed.connect(set_category.bind(index))
	var reset := picker.panel.get_node("StorageSkinResetAll") as RocoEdgeOfficialTextureButton
	reset.pressed.connect(func() -> void: _reset_all_skins.call())
	var close_button := picker.panel.get_node("StorageSkinClose") as RocoEdgeOfficialTextureButton
	close_button.pressed.connect(close)
	picker.previous.pressed.connect(func() -> void:
		_page = maxi(0, _page - 1)
		render_picker()
	)
	picker.next.pressed.connect(func() -> void:
		_page += 1
		render_picker()
	)
	for index in range(CELL_COUNT):
		var cell := picker.panel.get_node("StorageSkinCell%d" % index)
		cell.gui_input.connect(cell_input.bind(index))
	render_picker()


## Drops the cached active IDs without touching the authored textures; the next
## [`apply_visuals`] re-reads them from the host.
func reset() -> void:
	_ids = RocoEdgeStorageSkinIds.new()


func open() -> void:
	_category = RocoEdgeStorageSkinOption.BACKGROUND
	_page = 0
	_view.skin_picker.panel.visible = true
	render_picker()


func close() -> void:
	_view.skin_picker.panel.visible = false


func is_open() -> bool:
	return _view.skin_picker.panel.visible


func render_picker() -> void:
	var picker := _view.skin_picker
	if picker.panel == null:
		return
	for index in range(mini(picker.tab_buttons.size(), TAB_NORMAL.size())):
		picker.tab_buttons[index].texture_normal = TAB_SELECTED[index] if index == _category else TAB_NORMAL[index]
	var snapshot: Array[RocoEdgeStorageSkinOption] = _options.call()
	var options: Array[RocoEdgeStorageSkinOption] = []
	for candidate: RocoEdgeStorageSkinOption in snapshot:
		if candidate.category() == _category:
			options.append(candidate)
	var pages := maxi(1, int(ceil(float(options.size()) / 5.0)))
	_page = clampi(_page, 0, pages - 1)
	RocoEdgeOfficialTextureButton.set_disabled_state(picker.previous, _page == 0)
	RocoEdgeOfficialTextureButton.set_disabled_state(picker.next, _page + 1 >= pages)
	picker.page_text.text = "%d/%d" % [_page + 1, pages]
	picker.page_text.visible = pages > 1
	_cell_options.resize(CELL_COUNT)
	for index in range(CELL_COUNT):
		var option_index := _page * 5 + index
		var option: RocoEdgeStorageSkinOption = options[option_index] if option_index < options.size() else null
		_cell_options[index] = option
		if option != null:
			render_cell(index, option)
		else:
			var empty_cell := picker.panel.get_node("StorageSkinCell%d" % index)
			empty_cell.visible = false
			picker.icons[index].show_local(null)
			empty_cell.get_node("ButtonContent/CurrentOutfitMark").visible = false
			empty_cell.tooltip_text = ""


func render_cell(index: int, option: RocoEdgeStorageSkinOption) -> void:
	var picker := _view.skin_picker
	var cell := picker.panel.get_node("StorageSkinCell%d" % index)
	var visual := skin_visual(option.state())
	if visual == null:
		push_error("Unknown storage skin state: %d" % option.state())
		cell.visible = false
		picker.icons[index].show_local(null)
		cell.get_node("ButtonContent/CurrentOutfitMark").visible = false
		cell.tooltip_text = ""
		return
	cell.visible = true
	cell.get_node("ButtonContent/SkinName").text = skin_name(option.category(), option.id())
	cell.get_node("ButtonContent/SkinState").texture = load(
		"res://Assets/Official/PetStorage/SkinPicker/cell-%s.png" % visual.art)
	cell.get_node("ButtonContent/CurrentOutfitMark").visible = (
		option.state() == RocoEdgeStorageSkinOption.ACTIVE)
	cell.tooltip_text = visual.caption
	picker.icons[index].load_key(RocoEdgeResourceKey.storage_skin_image(
		str(option.category_token()), option.id(), true))


func skin_name(category: int, skin_id: int) -> String:
	var name := str(_catalog_name.call(category, skin_id))
	return name if not name.is_empty() else "皮肤 %d" % skin_id


func category() -> int:
	return _category


func set_category(category: int) -> bool:
	if category != RocoEdgeStorageSkinOption.BACKGROUND and category != RocoEdgeStorageSkinOption.SHELF and category != RocoEdgeStorageSkinOption.DECORATION:
		return false
	_category = category
	_page = 0
	render_picker()
	return true


func cell_options() -> Array[RocoEdgeStorageSkinOption]:
	return _cell_options


func cell_input(event: InputEvent, index: int) -> void:
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT or not event.pressed:
		return
	if bool(_mutation_blocked.call()):
		return
	if index < 0 or index >= _cell_options.size():
		return
	var option := _cell_options[index]
	if option == null:
		return
	var category := option.category()
	match option.state():
		RocoEdgeStorageSkinOption.LOCKED:
			return
		RocoEdgeStorageSkinOption.ACTIVE:
			_reset_skin_category.call(category)
		RocoEdgeStorageSkinOption.AVAILABLE:
			_apply_skin.call(category, option.id())
		_:
			push_error("Unknown storage skin state: %d" % option.state())


## Drops the composed cell artwork but keeps the decoded source; the next composition
## rebuilds it from the same image.
func clear_composed() -> void:
	for cell: RocoEdgeOfficialStorageSceneBindings.Cell in _view.grid.cells:
		cell.skin_frame.show_local(null)
		cell.skin_name.show_local(null)
	_view.skin_layers.cell_frame_source.show_local(null)
	_view.skin_layers.cell_name_source.show_local(null)


## Clears every storage skin surface after an account switch; the IDs would otherwise
## paint the previous account's shelf.
func clear_textures() -> void:
	for cell: RocoEdgeOfficialStorageSceneBindings.Cell in _view.grid.cells:
		cell.skin_frame.show_local(null)
		cell.skin_name.show_local(null)
	for layer: RocoEdgeOfficialRemoteImage in _view.skin_layers.assets():
		layer.show_local(null)
	_ids = RocoEdgeStorageSkinIds.new()


func retry_assets() -> void:
	_ids = RocoEdgeStorageSkinIds.new()
	var layers := _view.skin_layers
	for layer: RocoEdgeOfficialRemoteImage in [layers.background, layers.shelf, layers.decoration]:
		layer.retry_failed()
	layers.cell_source.retry_failed()
	for cell: RocoEdgeOfficialStorageSceneBindings.Cell in _view.grid.cells:
		cell.skin_frame.retry_failed()
		cell.skin_name.retry_failed()


func apply_visuals() -> void:
	var ids: RocoEdgeStorageSkinIds = _active_ids.call()
	if ids.equals(_ids):
		return
	_ids = ids
	var layers := _view.skin_layers
	if ids.background > 0:
		layers.background.load_key(RocoEdgeResourceKey.storage_skin_image("background", ids.background, false))
	else:
		layers.background.show_local(null)
	if ids.shelf > 0:
		layers.shelf.load_key(RocoEdgeResourceKey.storage_skin_image("shelf", ids.shelf, false))
	else:
		layers.shelf.show_local(null)
	for cell: RocoEdgeOfficialStorageSceneBindings.Cell in _view.grid.cells:
		cell.skin_frame.show_local(null)
		cell.skin_name.show_local(null)
	if ids.shelf > 0:
		layers.cell_source.load_key(RocoEdgeResourceKey.storage_skin_image("cell", ids.shelf, false))
		if layers.cell_source.has_loaded_artwork():
			apply_cell_source()
	else:
		layers.cell_source.show_local(null)
	for index in range(_view.grid.cells.size()):
		update_cell_visual(index)
	if ids.decoration > 0:
		layers.decoration.load_key(RocoEdgeResourceKey.storage_skin_image("decoration", ids.decoration, false))
	else:
		layers.decoration.show_local(null)
	update_visibility()


func apply_cell_source() -> void:
	var layers := _view.skin_layers
	if _ids.shelf <= 0 or not layers.cell_source.has_loaded_artwork():
		return
	# The two composers own the crop, the scale into the slot and the shared ImageTexture;
	# the view only hands the decoded download over and hands the result to the cells.
	layers.cell_frame_source.show_composed_from(layers.cell_source)
	layers.cell_name_source.show_composed_from(layers.cell_source)
	_apply_cell_textures()


func update_visibility() -> void:
	var layers := _view.skin_layers
	var detail := _view.detail
	var background_ready: bool = _ids.background > 0 and layers.background.has_loaded_artwork()
	layers.background.visible = background_ready
	layers.background_base.visible = not background_ready
	var shelf_ready: bool = _ids.shelf > 0 and layers.shelf.has_loaded_artwork()
	layers.shelf.visible = shelf_ready
	layers.shelf_base.visible = not shelf_ready
	layers.shelf_tabs.visible = shelf_ready
	var decoration_ready: bool = _ids.decoration > 0 and layers.decoration.has_loaded_artwork()
	layers.decoration.visible = decoration_ready
	for artwork in layers.decoration_base:
		artwork.visible = not decoration_ready
	detail.nature_artwork.position = detail.nature_base_position + (Vector2(-3, -3) if decoration_ready else Vector2.ZERO)
	for index in range(detail.properties.size()):
		var badge := detail.properties[index]
		badge.node.position = badge.base_position + (
			Vector2(-3, -5 if index == 1 else -3) if decoration_ready else Vector2.ZERO
		)
	detail.talent_artwork.position = detail.talent_base_position + (Vector2(-2, 0) if decoration_ready else Vector2.ZERO)


func update_cell_visual(index: int) -> void:
	if index < 0 or index >= _view.grid.cells.size():
		return
	var cell: RocoEdgeOfficialStorageSceneBindings.Cell = _view.grid.cells[index]
	var button: RocoEdgeOfficialTextureButton = cell.button
	var selection: TextureRect = cell.selection
	var ready: bool = _ids.shelf > 0 and cell.skin_frame.texture != null and cell.skin_name.texture != null
	var card_art: Texture2D = _view.grid.clear_texture if ready else _view.grid.normal_texture
	button.hit_uses_full_rect = ready
	button.set_artwork(card_art, card_art)
	var selected := button.selected
	selection.position = Vector2(11.5, -4) if selected else Vector2(15.5, 0)
	selection.size = Vector2(108, 108) if selected else Vector2(100, 100)
	selection.texture = _view.grid.selected_outline if ready or selected else _view.grid.normal_selection
	selection.visible = not ready or selected
	cell.skin_frame.visible = ready
	cell.skin_name.visible = ready
	cell.icon.position = Vector2(20.5, 8) if ready else Vector2(23.5, 11)


func active_ids() -> RocoEdgeStorageSkinIds:
	return _ids


func set_active_ids(value: RocoEdgeStorageSkinIds) -> void:
	_ids = value


func _apply_cell_textures() -> void:
	var layers := _view.skin_layers
	if _ids.shelf <= 0 or not layers.cell_source.has_loaded_artwork(): return
	if not layers.cell_frame_source.has_composed_source(layers.cell_source.texture) or not layers.cell_name_source.has_composed_source(layers.cell_source.texture): return
	var frame := layers.cell_frame_source.texture
	var name_background := layers.cell_name_source.texture
	for index in range(_view.grid.cells.size()):
		var cell: RocoEdgeOfficialStorageSceneBindings.Cell = _view.grid.cells[index]
		cell.skin_frame.show_local(frame)
		cell.skin_name.show_local(name_background)
		update_cell_visual(index)
