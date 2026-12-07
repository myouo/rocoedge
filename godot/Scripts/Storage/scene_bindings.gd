extends RefCounted
class_name RocoEdgeOfficialStorageSceneBindings


## The scene owns every node this view reads. The records below group those references by
## authored panel, so the storage script keeps state in one place and node lookups in one
## place. Nothing here creates, moves, hides or measures a node.
const PAGE_SIZE := 16
const SKIN_CELL_COUNT := 5
const ELEMENT_COUNT := 22


class Cell:
	var button: RocoEdgeOfficialTextureButton
	var icon: RocoEdgeOfficialRemoteImage
	var name: Label
	var skin_frame: RocoEdgeOfficialRemoteImage
	var skin_name: RocoEdgeOfficialRemoteImage
	var selection: TextureRect

	func _init(
		cell_button: RocoEdgeOfficialTextureButton,
		cell_icon: RocoEdgeOfficialRemoteImage,
		cell_name: Label,
		cell_skin_frame: RocoEdgeOfficialRemoteImage,
		cell_skin_name: RocoEdgeOfficialRemoteImage,
		cell_selection: TextureRect
	) -> void:
		button = cell_button
		icon = cell_icon
		name = cell_name
		skin_frame = cell_skin_frame
		skin_name = cell_skin_name
		selection = cell_selection

	static func from_button(source_button: RocoEdgeOfficialTextureButton) -> Cell:
		var content := source_button.content
		return Cell.new(
			source_button,
			content.get_node("PetIcon") as RocoEdgeOfficialRemoteImage,
			content.get_node("PetName") as Label,
			content.get_node("StorageCellSkinFrame") as RocoEdgeOfficialRemoteImage,
			content.get_node("StorageCellSkinName") as RocoEdgeOfficialRemoteImage,
			content.get_node("StorageCellSelection") as TextureRect
		)


class SearchStatus:
	var search: LineEdit
	var title: Label
	var level: Label
	var status: Label
	var page_text: Label
	var capacity: Label
	var vip_caption: Label
	var sort_label: Label
	var preview: RocoEdgeOfficialPetPreview


class Grid:
	var cells: Array[Cell] = []
	var normal_texture: Texture2D
	var normal_selection: Texture2D
	var clear_texture: Texture2D
	var selected_outline: Texture2D


class Filters:
	var sort_popup: Control
	var property_popup: Control
	var group_popup: Control
	var equipment_popup: Control
	var sex_popup: Control
	var element_icons: Array[Texture2D] = []
	var all_icon: Texture2D
	var capacity_info: Control

	func popups() -> Array[Control]:
		return [sort_popup, property_popup, group_popup, equipment_popup, sex_popup]

	func popup(kind: String) -> Control:
		match kind:
			"sort": return sort_popup
			"property": return property_popup
			"group": return group_popup
			"equipment": return equipment_popup
			"sex": return sex_popup
		return null

	func any_visible() -> bool:
		for popup: Control in popups():
			if popup != null and popup.visible:
				return true
		return false

	func hide_popups() -> void:
		for popup: Control in popups():
			if popup != null:
				popup.visible = false

	func icon_texture(element: int) -> Texture2D:
		# The element grid the archive ships is authored next to each filter row, so picking
		# one is a lookup rather than a second decode.
		if element < 1 or element > element_icons.size():
			return all_icon
		return element_icons[element - 1]


class Actions:
	var tab_buttons: Array[RocoEdgeOfficialTextureButton] = []
	var take: RocoEdgeOfficialTextureButton
	var release: RocoEdgeOfficialTextureButton
	var expand: RocoEdgeOfficialTextureButton
	var capacity_tips: RocoEdgeOfficialTextureButton
	var property_filter_art: TextureRect


## The 更多 panel's value labels, one named field apiece: the archive numbers them 21-73 in
## reading order, but the numbers are the prefab's layout, not a schema. A missing node is a
## null field, so a caller writes the field it means rather than a row an array happens to hold.
class MoreFields:
	var id: Label
	var height: Label
	var weight: Label
	var color: Label
	var description: Label
	var hobby: Label

	var base_hp: Label
	var base_speed: Label
	var base_attack: Label
	var base_defense: Label
	var base_magic_attack: Label
	var base_magic_defense: Label

	var hp: Label
	var sp: Label
	var attack: Label
	var defense: Label
	var magic_attack: Label
	var magic_defense: Label

	var hit: Label
	var dodge: Label
	var critical: Label
	var critical_resist: Label

	var innate_hp: Label
	var innate_attack: Label
	var innate_defense: Label
	var innate_magic_attack: Label
	var innate_magic_defense: Label
	var innate_speed: Label

	## Every label the panel fills, so a new selection starts from blanks.
	func values() -> Array[Label]:
		return [
			id, height, weight, color, description, hobby,
			base_hp, base_speed, base_attack, base_defense, base_magic_attack, base_magic_defense,
			hp, sp, attack, defense, magic_attack, magic_defense,
			hit, dodge, critical, critical_resist,
			innate_hp, innate_attack, innate_defense, innate_magic_attack, innate_magic_defense,
			innate_speed,
		]

	func clear_values() -> void:
		for label: Label in values():
			if label != null:
				label.text = ""


class More:
	var panel: Control
	var fields := MoreFields.new()
	var status: Label
	var skill_cards: RocoEdgeBagSkillCards


## The expansion quote's five labels. The archive numbers them 9-13; each one is a distinct
## number in the quote, so each gets its own field rather than a row in a dictionary.
class ExpansionFields:
	var capacity: Label
	var normal_price: Label
	var vip_price: Label
	var actual_price: Label
	var count_suffix: Label


class Expansion:
	var panel: Control
	var intro: Control
	var count: LineEdit
	var fields := ExpansionFields.new()


## One element socket on the identity card: the socket node and the place the archive drew it,
## which the decorated skin shifts together.
class PropertyBadge:
	var node: TextureRect
	var base_position := Vector2.ZERO


class Detail:
	var sex_artwork: TextureRect
	var intimacy_artwork: TextureRect
	var nature_artwork: TextureRect
	var evolution_artwork: TextureRect
	var properties: Array[PropertyBadge] = []
	var equipment_artwork: Array[RocoEdgeOfficialRemoteImage] = []
	var intimacy_value: Label
	var talent_artwork: RocoEdgeOfficialRemoteImage
	var talent_tooltip: Control
	var talent_text: Label
	var talent_name: Label
	var talent_state: Label
	var talent_description: ScrollContainer
	var talent_exit: Timer
	var talent_hit: Button
	var nature_base_position := Vector2.ZERO
	var talent_base_position := Vector2.ZERO

	## Every variant the archive ships for a socket is an authored child; choosing one is
	## a visibility toggle, and a missing variant hides them all.
	static func show_state(slot: Control, index: int) -> bool:
		var wanted := "State%d" % index
		var found := false
		for child in slot.get_children():
			var shown := str(child.name) == wanted
			(child as CanvasItem).visible = shown
			found = found or shown
		return found


class SkinLayers:
	var background: RocoEdgeOfficialRemoteImage
	var shelf: RocoEdgeOfficialRemoteImage
	var cell_source: RocoEdgeOfficialRemoteImage
	var cell_frame_source: RocoEdgeOfficialRemoteImage
	var cell_name_source: RocoEdgeOfficialRemoteImage
	var decoration: RocoEdgeOfficialRemoteImage
	var background_base: TextureRect
	var shelf_base: TextureRect
	var shelf_tabs: TextureRect
	var decoration_base: Array[TextureRect] = []

	func assets() -> Array[RocoEdgeOfficialRemoteImage]:
		return [background, shelf, cell_source, decoration]


class SkinPicker:
	var panel: Control
	var icons: Array[RocoEdgeOfficialRemoteImage] = []
	var tab_buttons: Array[RocoEdgeOfficialTextureButton] = []
	var previous: RocoEdgeOfficialTextureButton
	var next: RocoEdgeOfficialTextureButton
	var page_text: Label


var search_status: SearchStatus
var grid: Grid
var filters: Filters
var actions: Actions
var more: More
var expansion: Expansion
var detail: Detail
var skin_layers: SkinLayers
var skin_picker: SkinPicker


static func bind(canvas: Control) -> RocoEdgeOfficialStorageSceneBindings:
	var view := RocoEdgeOfficialStorageSceneBindings.new()
	view.search_status = _bind_search_status(canvas)
	view.grid = _bind_grid(canvas)
	view.actions = _bind_actions(canvas)
	view.filters = _bind_filters(canvas)
	view.more = _bind_more(canvas)
	view.expansion = _bind_expansion(canvas)
	view.detail = _bind_detail(canvas)
	view.skin_layers = _bind_skin_layers(canvas)
	view.skin_picker = _bind_skin_picker(canvas)
	# Capture the all-elements icon before the view starts swapping the filter texture.
	view.filters.all_icon = view.actions.property_filter_art.texture
	return view


static func _bind_search_status(canvas: Control) -> SearchStatus:
	var record := SearchStatus.new()
	var band := canvas.get_node("SearchAndStatus")
	record.status = band.get_node("StorageStatus")
	record.search = band.get_node("StorageSearch")
	record.preview = band.get_node("StorageSelectedPreview")
	record.title = band.get_node("StorageSpiritName")
	record.level = band.get_node("StorageSpiritLevel")
	record.page_text = band.get_node("StoragePageText")
	record.capacity = band.get_node("StorageCapacity")
	record.vip_caption = band.get_node("StorageVipCaption")
	record.sort_label = canvas.get_node("HitLayer/StorageFilterOpen/ButtonContent/StorageSortLabel")
	return record


static func _bind_grid(canvas: Control) -> Grid:
	var record := Grid.new()
	var pet_grid := canvas.get_node("PetGrid")
	var first := pet_grid.get_node("StoragePet0") as RocoEdgeOfficialTextureButton
	record.normal_texture = first.texture_normal
	record.normal_selection = (first.content.get_node("StorageCellSelection") as TextureRect).texture
	var textures := canvas.get_node("SkinLayers/StorageCellTextures")
	record.clear_texture = (textures.get_node("Clear") as TextureRect).texture
	record.selected_outline = (textures.get_node("SelectionOutline") as TextureRect).texture
	for index in range(PAGE_SIZE):
		var button := pet_grid.get_node("StoragePet%d" % index) as RocoEdgeOfficialTextureButton
		record.cells.append(Cell.from_button(button))
	return record


static func _bind_actions(canvas: Control) -> Actions:
	var record := Actions.new()
	record.property_filter_art = canvas.get_node(
		"Actions/StoragePropertyOpen/ButtonContent/PropertyIcon") as TextureRect
	return record


static func _bind_filters(canvas: Control) -> Filters:
	var record := Filters.new()
	var filters := canvas.get_node("Filters")
	record.sort_popup = filters.get_node("StorageSortPopup")
	record.property_popup = filters.get_node("StoragePropertyPopup")
	record.group_popup = filters.get_node("StorageGroupPopup")
	record.equipment_popup = filters.get_node("StorageEquipmentPopup")
	record.sex_popup = filters.get_node("StorageSexPopup")
	record.capacity_info = canvas.get_node("StorageCapacityInfo")
	for element in range(1, ELEMENT_COUNT + 1):
		var icon := record.property_popup.get_node(
			"StorageElement%d/ButtonContent/StorageArtwork_search_%d" % [element, 69 + element]
		) as TextureRect
		record.element_icons.append(icon.texture)
	return record


static func _more_label(panel: Control, index: int) -> Label:
	return panel.get_node_or_null("StorageMoreText%d" % index) as Label


static func _bind_more(canvas: Control) -> More:
	var record := More.new()
	record.panel = canvas.get_node("StorageMorePanel")
	record.skill_cards = record.panel.get_node("StorageMoreSkills")
	var fields := record.fields
	fields.id = _more_label(record.panel, 68)
	fields.height = _more_label(record.panel, 69)
	fields.weight = _more_label(record.panel, 70)
	fields.color = _more_label(record.panel, 71)
	fields.description = _more_label(record.panel, 72)
	fields.hobby = _more_label(record.panel, 73)
	fields.base_hp = _more_label(record.panel, 41)
	fields.base_speed = _more_label(record.panel, 42)
	fields.base_attack = _more_label(record.panel, 43)
	fields.base_defense = _more_label(record.panel, 44)
	fields.base_magic_attack = _more_label(record.panel, 45)
	fields.base_magic_defense = _more_label(record.panel, 46)
	fields.hp = _more_label(record.panel, 21)
	fields.sp = _more_label(record.panel, 22)
	fields.attack = _more_label(record.panel, 23)
	fields.defense = _more_label(record.panel, 24)
	fields.magic_attack = _more_label(record.panel, 25)
	fields.magic_defense = _more_label(record.panel, 26)
	fields.hit = _more_label(record.panel, 27)
	fields.dodge = _more_label(record.panel, 28)
	fields.critical = _more_label(record.panel, 29)
	fields.critical_resist = _more_label(record.panel, 30)
	fields.innate_hp = _more_label(record.panel, 31)
	fields.innate_attack = _more_label(record.panel, 32)
	fields.innate_defense = _more_label(record.panel, 33)
	fields.innate_magic_attack = _more_label(record.panel, 34)
	fields.innate_magic_defense = _more_label(record.panel, 35)
	fields.innate_speed = _more_label(record.panel, 36)
	record.status = record.panel.get_node("StorageMoreStatus")
	return record


static func _bind_expansion(canvas: Control) -> Expansion:
	var record := Expansion.new()
	record.panel = canvas.get_node("StorageExpandPanel")
	record.intro = record.panel.get_node("StorageExpandInfoPanel")
	record.count = record.panel.get_node("StorageExpandCount") as LineEdit
	var fields := record.fields
	fields.capacity = record.panel.get_node_or_null("StorageExpandText9") as Label
	fields.normal_price = record.panel.get_node_or_null("StorageExpandText10") as Label
	fields.vip_price = record.panel.get_node_or_null("StorageExpandText11") as Label
	fields.actual_price = record.panel.get_node_or_null("StorageExpandText12") as Label
	fields.count_suffix = record.panel.get_node_or_null("StorageExpandText13") as Label
	return record


static func _bind_detail(canvas: Control) -> Detail:
	var record := Detail.new()
	var artwork := canvas.get_node("Artwork")
	var details := canvas.get_node("Details")
	record.intimacy_artwork = artwork.get_node("StorageArtwork_info_5")
	record.nature_artwork = artwork.get_node("StorageArtwork_info_18")
	record.nature_base_position = record.nature_artwork.position
	record.evolution_artwork = artwork.get_node("StorageArtwork_info_19")
	for index in range(20, 23):
		var badge := PropertyBadge.new()
		badge.node = artwork.get_node("StorageArtwork_info_%d" % index) as TextureRect
		badge.base_position = badge.node.position
		record.properties.append(badge)
	record.sex_artwork = artwork.get_node("StorageArtwork_info_26")
	record.intimacy_value = details.get_node("StorageIntimacyValue")
	for slot in range(3):
		record.equipment_artwork.append(
			details.get_node("StorageEquipment%d" % slot) as RocoEdgeOfficialRemoteImage)
	record.talent_artwork = details.get_node("StorageTalentSlot/StorageTalent")
	record.talent_base_position = record.talent_artwork.position
	record.talent_tooltip = details.get_node("StorageTalentTooltip")
	record.talent_text = details.get_node("StorageTalentTooltip/Content/Description/StorageTalentText")
	record.talent_name = details.get_node("StorageTalentTooltip/Content/Name")
	record.talent_state = details.get_node("StorageTalentTooltip/Content/State")
	record.talent_description = details.get_node("StorageTalentTooltip/Content/Description")
	record.talent_exit = details.get_node("StorageTalentTooltip/HoverExit")
	record.talent_hit = details.get_node("StorageTalentDetails") as Button
	return record


static func _bind_skin_layers(canvas: Control) -> SkinLayers:
	var record := SkinLayers.new()
	var layers := canvas.get_node("SkinLayers")
	var artwork := canvas.get_node("Artwork")
	record.background = layers.get_node("StorageSkinBackground")
	record.shelf = layers.get_node("StorageSkinShelf")
	record.decoration = layers.get_node("StorageSkinDecoration")
	record.cell_source = layers.get_node("StorageSkinCellSource")
	# The two composers are slots with no texture of their own: the view hands them the
	# decoded download and reads back the crop the scene declared for them.
	record.cell_frame_source = layers.get_node("StorageSkinCellFrameSource")
	record.cell_name_source = layers.get_node("StorageSkinCellNameSource")
	record.shelf_tabs = layers.get_node("StorageSkinTabs")
	record.background_base = artwork.get_node("StorageArtwork_container_2")
	record.shelf_base = artwork.get_node("StorageArtwork_container_4")
	for index in range(41, 47):
		record.decoration_base.append(artwork.get_node("StorageArtwork_info_%d" % index))
	return record


static func _bind_skin_picker(canvas: Control) -> SkinPicker:
	var record := SkinPicker.new()
	record.panel = canvas.get_node("StorageSkinPicker")
	for index in range(3):
		record.tab_buttons.append(
			record.panel.get_node("StorageSkinTab%d" % index) as RocoEdgeOfficialTextureButton)
	record.previous = record.panel.get_node("StorageSkinPrevious")
	record.next = record.panel.get_node("StorageSkinNext")
	for index in range(SKIN_CELL_COUNT):
		var cell := record.panel.get_node("StorageSkinCell%d" % index)
		record.icons.append(cell.get_node("ButtonContent/SkinPreview") as RocoEdgeOfficialRemoteImage)
	record.page_text = record.panel.get_node("StorageSkinPageText")
	return record
