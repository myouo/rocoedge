extends RefCounted
class_name RocoEdgeSpiritBookSceneBindings


## The 图鉴 scene, projected into records: the nine cards, the rail's four tabs, the detail
## page, the radar and the evolution chain's authored slots. Every node comes from
## `Scenes/OfficialSpiritBook.tscn`; this module only collects references at the authored paths
## and never creates, moves or reorders a node. The root still wires the signals.
const CARD_COLUMNS := 3
const CARD_ROWS := 3
## The detail page's three elemental badges, in the order the frame places them.
const PROPERTY_SLOTS: Array[String] = ["PropertyIcon0", "PropertyIcon1", "PropertyIcon2"]


## One card of the 图鉴 grid. The card is what carries the layers over the icon -- the NEW mark
## and the "?" face are siblings of the icon rather than something it can hide.
class Card:
	var node: Control
	var icon: RocoEdgeOfficialRemoteImage
	var name: Label
	var unseen: CanvasItem
	var new_mark: CanvasItem
	var hit: RocoEdgeOfficialTextureButton

	static func from_node(source: Control) -> Card:
		var card := Card.new()
		card.node = source
		card.icon = source.get_node("Icon") as RocoEdgeOfficialRemoteImage
		card.name = source.get_node_or_null("Name") as Label
		card.unseen = source.get_node_or_null("Unseen") as CanvasItem
		card.new_mark = source.get_node_or_null("New") as CanvasItem
		card.hit = source.get_node_or_null("Hit") as RocoEdgeOfficialTextureButton
		return card


## One chain slot. A met species draws its plate and icon; an unseen one draws the "?" sticker;
## the ball marks a species the player owns.
class Step:
	var node: Control
	var plate: CanvasItem
	var unknown: CanvasItem
	var ball: CanvasItem
	var icon: RocoEdgeOfficialRemoteImage

	static func from_node(source: Control) -> Step:
		var step := Step.new()
		step.node = source
		step.plate = source.get_node_or_null("Plate") as CanvasItem
		step.unknown = source.get_node_or_null("Unknown") as CanvasItem
		step.ball = source.get_node_or_null("Ball") as CanvasItem
		step.icon = source.get_node_or_null("Icon") as RocoEdgeOfficialRemoteImage
		return step


class ChainRow:
	var cells: Array[Step] = []


## One book's rail entry: the title, the selected-tab banner, the tab label and the hit that
## opens the book.
class Tab:
	var title: CanvasItem
	var selected: CanvasItem
	var label: CanvasItem
	var hit: RocoEdgeOfficialTextureButton


class Pager:
	var previous: RocoEdgeOfficialTextureButton
	var next: RocoEdgeOfficialTextureButton
	var page: Label

	func show_arrows(has_previous: bool, has_next: bool) -> void:
		RocoEdgeOfficialTextureButton.set_disabled_state(previous, not has_previous)
		RocoEdgeOfficialTextureButton.set_disabled_state(next, not has_next)


## Every field the detail page writes, plus the three state plates that swap with a species the
## player has not met or not found.
class Detail:
	var owner: Label
	var owned: Label
	var name: Label
	var height: Label
	var weight: Label
	var form: Label
	var description: Label
	var all_unknown: CanvasItem
	var unseen_portrait: CanvasItem
	var unfind: CanvasItem


var close: RocoEdgeOfficialTextureButton
var tabs: Array[Tab] = []
var cards: Array[Card] = []
var properties: Array[RocoEdgeOfficialRemoteImage] = []
var portrait: RocoEdgeOfficialPetPreview
var radar_polygon: Polygon2D
var radar_outline: Line2D
var main_steps: Array[Step] = []
var branch_rows: Array[ChainRow] = []
var connector: Line2D
var selected_ring: TextureRect
var pager: Pager
var detail: Detail
var detail_storage: RocoEdgeOfficialTextureButton


static func bind(root: Control, suffixes: PackedStringArray) -> RocoEdgeSpiritBookSceneBindings:
	var view := RocoEdgeSpiritBookSceneBindings.new()
	view.close = root.get_node("Book/Close") as RocoEdgeOfficialTextureButton
	for suffix in suffixes:
		var tab := Tab.new()
		tab.title = root.get_node("Book/Title%s" % suffix) as CanvasItem
		tab.selected = root.get_node("Book/TabSelected%s" % suffix) as CanvasItem
		tab.label = root.get_node("Book/TabLabel%s" % suffix) as CanvasItem
		tab.hit = root.get_node_or_null("Book/TabHit%s" % suffix) as RocoEdgeOfficialTextureButton
		view.tabs.append(tab)
	# The card node and its icon are both kept: the icon is what the host fills and what the
	# greyscale material sits on, and the card is what carries the layers over it.
	for row in range(CARD_ROWS):
		for column in range(CARD_COLUMNS):
			var source := root.get_node_or_null("Book/Card%d%d" % [row, column]) as Control
			if source == null:
				continue
			if source.get_node_or_null("Icon") is RocoEdgeOfficialRemoteImage:
				view.cards.append(Card.from_node(source))
	for slot in PROPERTY_SLOTS:
		var badge := root.get_node_or_null("Book/%s" % slot)
		if badge is RocoEdgeOfficialRemoteImage:
			view.properties.append(badge)
	view.portrait = root.get_node_or_null("Book/DetailPortrait") as RocoEdgeOfficialPetPreview
	# The plot hangs off the plate it is drawn on, the way `RadarPic` hangs off `mc_radar`.
	view.radar_polygon = root.get_node_or_null(
		"Book/DetailRadar/DetailRadarPolygon") as Polygon2D
	view.radar_outline = root.get_node_or_null(
		"Book/DetailRadar/DetailRadarOutline") as Line2D
	view.pager = Pager.new()
	view.pager.previous = root.get_node("Book/Pager/Prev") as RocoEdgeOfficialTextureButton
	view.pager.next = root.get_node("Book/Pager/Next") as RocoEdgeOfficialTextureButton
	view.pager.page = root.get_node("Book/Value2") as Label
	view.detail = Detail.new()
	view.detail.owner = root.get_node("Book/Value0") as Label
	view.detail.owned = root.get_node("Book/Value1") as Label
	view.detail.name = root.get_node("Book/Value3") as Label
	view.detail.height = root.get_node("Book/Value10") as Label
	view.detail.weight = root.get_node("Book/Value11") as Label
	view.detail.form = root.get_node("Book/Value12") as Label
	view.detail.description = root.get_node("Book/Value13") as Label
	view.detail.all_unknown = root.get_node("Book/DetailAllUnknown") as CanvasItem
	view.detail.unseen_portrait = root.get_node("Book/UnseenPortrait") as CanvasItem
	view.detail.unfind = root.get_node("Book/DetailUnfind") as CanvasItem
	view.detail_storage = root.get_node_or_null("Book/DetailStorage") as RocoEdgeOfficialTextureButton
	view._bind_chain(root)
	return view


func _bind_chain(root: Control) -> void:
	# The field's shape is the scene's, not this script's: the steps are read until one is
	# missing, so the authored count is what decides how far a family may reach. The branch
	# rows are the same walk one level down.
	while true:
		var main := root.get_node_or_null(
			"Book/LinkField/LinkMain%d" % main_steps.size()) as Control
		if main == null:
			break
		main_steps.append(Step.from_node(main))
	while true:
		var row := ChainRow.new()
		while true:
			var cell := root.get_node_or_null(
				"Book/LinkField/LinkBranch%d%d" % [branch_rows.size(), row.cells.size()]
			) as Control
			if cell == null:
				break
			row.cells.append(Step.from_node(cell))
		if row.cells.is_empty():
			break
		branch_rows.append(row)
	connector = root.get_node_or_null("Book/LinkField/LinkConnector") as Line2D
	selected_ring = root.get_node_or_null("Book/LinkField/LinkSelected") as TextureRect
