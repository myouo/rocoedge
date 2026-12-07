extends RefCounted
class_name RocoEdgeOfficialMarketSceneBindings


## The 洛克贝集市 scene, projected into records: six cards, two suit bays, eight confirm
## cells, the top bar, the category column, the sub-bars, the pager and the two dialogs.
## Every node comes from `Scenes/OfficialMarket.tscn`; this module only collects references
## at the authored paths. The root still wires the signals.
class Ribbon:
	var node: Control
	var words: Array[Label] = []

	func _init(source: Control, frames: Array[Label]) -> void:
		node = source
		words = frames

	static func from_node(source: Control) -> Ribbon:
		var frames: Array[Label] = []
		var frame := 1
		while true:
			var word := source.get_node_or_null("Word%d" % frame) as Label
			if word == null:
				break
			frames.append(word)
			frame += 1
		return Ribbon.new(source, frames)

	func paint(hot: int) -> void:
		var shown := hot >= 1 and hot <= RocoEdgeOfficialCatalogWindow.RIBBON_FRAMES
		node.visible = shown
		if not shown:
			return
		for index in range(words.size()):
			words[index].visible = index + 1 == hot


class Card:
	var node: Control
	var icon: RocoEdgeOfficialRemoteImage
	var name: Label
	var time: Label
	var limit: Label
	var price: Label
	var vip: Label
	var diamond: CanvasItem
	var vip_diamond: CanvasItem
	var flag: CanvasItem
	var ribbon: Ribbon
	var buy: RocoEdgeOfficialTextureButton
	var tips: Control
	var tip_name: Label
	var tip_time: Label
	var tip_info: Label

	static func from_node(source: Control) -> Card:
		var card := Card.new()
		card.node = source
		card.icon = source.get_node("Icon") as RocoEdgeOfficialRemoteImage
		card.name = source.get_node("Name") as Label
		card.time = source.get_node("Time") as Label
		card.limit = source.get_node("Limit") as Label
		card.price = source.get_node("Price") as Label
		card.vip = source.get_node("Vip") as Label
		card.diamond = source.get_node("Diamond") as CanvasItem
		card.vip_diamond = source.get_node("VipDiamond") as CanvasItem
		card.flag = source.get_node("Flag") as CanvasItem
		card.ribbon = Ribbon.from_node(source.get_node("Ribbon") as Control)
		card.buy = source.get_node("Buy") as RocoEdgeOfficialTextureButton
		card.tips = source.get_node("Tips") as Control
		card.tip_name = card.tips.get_node("Name") as Label
		card.tip_time = card.tips.get_node("Time") as Label
		card.tip_info = card.tips.get_node("Info") as Label
		return card

	func hide_card() -> void:
		node.visible = false
		icon.release_pending()

	func show_tip(shown: bool) -> void:
		tips.visible = shown


## A 套装 bay. The market's picture is a static poster, so the bay has its own Poster loader
## instead of borrowing the card's icon slot.
class Suit:
	var node: Control
	var poster: RocoEdgeOfficialRemoteImage
	var name: Label
	var time: Label
	var price: Label
	var vip: Label
	var diamond: CanvasItem
	var vip_diamond: CanvasItem
	var ribbon: Ribbon
	var buy: RocoEdgeOfficialTextureButton

	static func from_node(source: Control) -> Suit:
		var suit := Suit.new()
		suit.node = source
		suit.poster = source.get_node("Poster") as RocoEdgeOfficialRemoteImage
		suit.name = source.get_node("Name") as Label
		suit.time = source.get_node("Time") as Label
		suit.price = source.get_node("Price") as Label
		suit.vip = source.get_node("Vip") as Label
		suit.diamond = source.get_node("Diamond") as CanvasItem
		suit.vip_diamond = source.get_node("VipDiamond") as CanvasItem
		suit.ribbon = Ribbon.from_node(source.get_node("Ribbon") as Control)
		suit.buy = source.get_node("Buy") as RocoEdgeOfficialTextureButton
		return suit

	func hide_card() -> void:
		node.visible = false
		poster.release_pending()
		poster.visible = false


class Cell:
	var node: Control
	var icon: RocoEdgeOfficialRemoteImage
	var name: Label
	var price: Label
	var vip: Label
	var tick: CanvasItem
	var hit: BaseButton

	static func from_node(source: Control) -> Cell:
		var cell := Cell.new()
		cell.node = source
		cell.icon = source.get_node("Icon") as RocoEdgeOfficialRemoteImage
		cell.name = source.get_node("Name") as Label
		cell.price = source.get_node("Price") as Label
		cell.vip = source.get_node("Vip") as Label
		cell.tick = source.get_node("Tick") as CanvasItem
		cell.hit = source.get_node("Hit") as BaseButton
		return cell

	func hide_cell() -> void:
		node.visible = false
		icon.release_pending()


class BuyPanel:
	var node: Control
	var name: Label
	var count: Label
	var price: Label
	var now_price: Label
	var vip_price: Label
	var icon: RocoEdgeOfficialRemoteImage
	var minus: RocoEdgeOfficialTextureButton
	var add: RocoEdgeOfficialTextureButton
	var cancel: RocoEdgeOfficialTextureButton
	var sure: RocoEdgeOfficialTextureButton

	static func from_node(source: Control) -> BuyPanel:
		var panel := BuyPanel.new()
		panel.node = source
		panel.name = source.get_node("Name") as Label
		panel.count = source.get_node("Count") as Label
		panel.price = source.get_node("Price") as Label
		panel.now_price = source.get_node("NowPrice") as Label
		panel.vip_price = source.get_node("VipPrice") as Label
		panel.icon = source.get_node("Icon") as RocoEdgeOfficialRemoteImage
		panel.minus = source.get_node("Minus") as RocoEdgeOfficialTextureButton
		panel.add = source.get_node("Add") as RocoEdgeOfficialTextureButton
		panel.cancel = source.get_node("Cancel") as RocoEdgeOfficialTextureButton
		panel.sure = source.get_node("Sure") as RocoEdgeOfficialTextureButton
		return panel


class PartsPanel:
	var node: Control
	var total: Label
	var total_vip: Label
	var cells: Array[Cell] = []
	var close: RocoEdgeOfficialTextureButton
	var previous: RocoEdgeOfficialTextureButton
	var next: RocoEdgeOfficialTextureButton
	var sure: RocoEdgeOfficialTextureButton
	var all: RocoEdgeOfficialTextureButton

	static func from_node(source: Control) -> PartsPanel:
		var panel := PartsPanel.new()
		panel.node = source
		panel.total = source.get_node("Total") as Label
		panel.total_vip = source.get_node("TotalVip") as Label
		panel.close = source.get_node("Close") as RocoEdgeOfficialTextureButton
		panel.previous = source.get_node("Prev") as RocoEdgeOfficialTextureButton
		panel.next = source.get_node("Next") as RocoEdgeOfficialTextureButton
		panel.sure = source.get_node("Sure") as RocoEdgeOfficialTextureButton
		panel.all = source.get_node("All") as RocoEdgeOfficialTextureButton
		for index in range(RocoEdgeOfficialCatalogWindow.CELL_SLOTS):
			panel.cells.append(Cell.from_node(source.get_node("Cell%d" % index) as Control))
		return panel


class TopBar:
	var vip_level: Label
	var coin_count: Label
	var open_vip: RocoEdgeOfficialTextureButton
	var close: RocoEdgeOfficialTextureButton


class CategoryButton:
	var button: RocoEdgeOfficialTextureButton
	var selected_art: CanvasItem
	var selected_caption: CanvasItem
	var caption: CanvasItem

	static func from_node(source: Control) -> CategoryButton:
		var category := CategoryButton.new()
		category.button = source as RocoEdgeOfficialTextureButton
		var content := source.get_node("ButtonContent")
		category.selected_art = content.get_node("Selected") as CanvasItem
		category.selected_caption = content.get_node("SelectedCaption") as CanvasItem
		category.caption = content.get_node("Caption") as CanvasItem
		return category

	func set_selected(selected: bool) -> void:
		button.selected = selected
		selected_art.visible = selected
		selected_caption.visible = selected
		caption.visible = not selected


class Bar:
	var node: Control
	var rows: Array[Control] = []
	var tabs: Array[RocoEdgeOfficialTextureButton] = []

	static func from_node(source: Control) -> Bar:
		var bar := Bar.new()
		bar.node = source
		var row := 1
		while true:
			var frame := source.get_node_or_null("Row%d" % row) as Control
			if frame == null:
				break
			bar.rows.append(frame)
			row += 1
		var tab := 0
		while true:
			var button := source.get_node_or_null("Tab%d" % tab) as RocoEdgeOfficialTextureButton
			if button == null:
				break
			bar.tabs.append(button)
			tab += 1
		return bar

	func show_row(index: int) -> void:
		for row_index in range(rows.size()):
			rows[row_index].visible = row_index == index


class Pager:
	var previous: RocoEdgeOfficialTextureButton
	var next: RocoEdgeOfficialTextureButton
	var page: Label
	var empty: CanvasItem


var topbar: TopBar
var categories: Array[CategoryButton] = []
var bars: Dictionary[String, Bar] = {}
var cards: Array[Card] = []
var suits: Array[Suit] = []
var buy: BuyPanel
var suit_sheet: PartsPanel
var pager: Pager


static func bind(root: Control, bars: Array[RocoEdgeCatalogBar], category_count: int) \
		-> RocoEdgeOfficialMarketSceneBindings:
	var view := RocoEdgeOfficialMarketSceneBindings.new()
	view._bind_topbar(root)
	for index in range(category_count):
		view.categories.append(CategoryButton.from_node(
			root.get_node("Window/Categories/Category%d" % index) as Control))
	for route: RocoEdgeCatalogBar in bars:
		view.bars[route.name] = Bar.from_node(root.get_node("Window/%s" % route.name) as Control)
	for index in range(RocoEdgeOfficialCatalogWindow.GRID_SLOTS):
		view.cards.append(Card.from_node(root.get_node("Window/List/Card%d" % index) as Control))
	for index in range(RocoEdgeOfficialCatalogWindow.BAY_SLOTS):
		view.suits.append(Suit.from_node(root.get_node("Window/List/Suit%d" % index) as Control))
	view.buy = BuyPanel.from_node(root.get_node("Window/Dialogs/ConfirmBuy") as Control)
	view.suit_sheet = PartsPanel.from_node(
		root.get_node("Window/Dialogs/ConfirmSuit") as Control)
	view._bind_pager(root)
	return view


func _bind_topbar(root: Control) -> void:
	topbar = TopBar.new()
	topbar.vip_level = root.get_node("Window/TopBar/VipLevel") as Label
	topbar.coin_count = root.get_node("Window/TopBar/CoinCount") as Label
	topbar.open_vip = root.get_node("Window/TopBar/OpenVip") as RocoEdgeOfficialTextureButton
	topbar.close = root.get_node("Window/TopBar/Close") as RocoEdgeOfficialTextureButton


func _bind_pager(root: Control) -> void:
	pager = Pager.new()
	pager.previous = root.get_node("Window/List/Prev") as RocoEdgeOfficialTextureButton
	pager.next = root.get_node("Window/List/Next") as RocoEdgeOfficialTextureButton
	pager.page = root.get_node("Window/List/Page") as Label
	pager.empty = root.get_node("Window/List/Empty") as CanvasItem
