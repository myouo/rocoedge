extends RefCounted
class_name RocoEdgeOfficialShopSceneBindings


## The 钻石商城 scene, projected into records: twelve cards, four bays, both confirm sheets,
## the top bar, the category column, the sub-bars, the pager and the three dialogs. Every node
## comes from `Scenes/OfficialShop.tscn`; this module only collects references at the authored
## paths and never creates, moves or reorders a node. The root still wires the signals.
const RANDOM_SLOTS := 36


## A card's corner badge. Its seven frames are `mc_hotNew`'s seven drawings, numbered from one.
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


## One card of the grid. The wide and narrow cards share one field set; only the narrow card
## authors a `TimeNote`, which is why that label may be null.
class Card:
	var node: Control
	var icon: RocoEdgeOfficialRemoteImage
	var name: Label
	var time: Label
	var time_note: Label
	var limit: Label
	var price: Label
	var vip: Label
	var diamond: CanvasItem
	var diamond_vip: CanvasItem
	var flag: CanvasItem
	var ribbon: Ribbon
	var buy: RocoEdgeOfficialTextureButton
	var detail: RocoEdgeOfficialTextureButton
	var tips: Control
	var tip_name: Label
	var tip_time: Label
	var tip_desc: Label

	static func from_node(source: Control) -> Card:
		var card := Card.new()
		card.node = source
		card.icon = source.get_node("Icon") as RocoEdgeOfficialRemoteImage
		card.name = source.get_node("Name") as Label
		card.time = source.get_node("Time") as Label
		card.time_note = source.get_node_or_null("TimeNote") as Label
		card.limit = source.get_node("Limit") as Label
		card.price = source.get_node("Price") as Label
		card.vip = source.get_node("Vip") as Label
		card.diamond = source.get_node("Diamond") as CanvasItem
		card.diamond_vip = source.get_node("DiamondVip") as CanvasItem
		card.flag = source.get_node("Flag") as CanvasItem
		card.ribbon = Ribbon.from_node(source.get_node("Ribbon") as Control)
		card.buy = source.get_node("Buy") as RocoEdgeOfficialTextureButton
		card.detail = source.get_node_or_null("Detail") as RocoEdgeOfficialTextureButton
		card.tips = source.get_node("Tips") as Control
		card.tip_name = card.tips.get_node("Name") as Label
		card.tip_time = card.tips.get_node("Time") as Label
		card.tip_desc = card.tips.get_node("Desc") as Label
		return card

	func hide_card() -> void:
		node.visible = false
		icon.release_pending()

	func show_tip(shown: bool) -> void:
		tips.visible = shown


## A 套装 or 豪华 bay. The 套装 bay carries a name, prices, a quality badge, a detail button and
## a pet preview; the 豪华 bay carries only a countdown, a ribbon and a buy. The fields both
## cards share are named the same here.
class Bay:
	var node: Control
	var icon: RocoEdgeOfficialRemoteImage
	var preview: RocoEdgeOfficialPetPreview
	var name: Label
	var time: Label
	var price: Label
	var vip: Label
	var diamond: CanvasItem
	var diamond_vip: CanvasItem
	var quality: CanvasItem
	var detail: RocoEdgeOfficialTextureButton
	var ribbon: Ribbon
	var buy: RocoEdgeOfficialTextureButton

	static func from_node(source: Control, family: String) -> Bay:
		var bay := Bay.new()
		bay.node = source
		bay.icon = source.get_node("Icon") as RocoEdgeOfficialRemoteImage
		bay.time = source.get_node("Time") as Label
		bay.ribbon = Ribbon.from_node(source.get_node("Ribbon") as Control)
		bay.buy = source.get_node("Buy") as RocoEdgeOfficialTextureButton
		if family == "Luxury":
			return bay
		bay.preview = source.get_node("PetPreview") as RocoEdgeOfficialPetPreview
		bay.preview.configure_placement(RocoEdgeOfficialPetPreview.Placement.SUIT_BAY)
		bay.name = source.get_node("Name") as Label
		bay.price = source.get_node("Price") as Label
		bay.vip = source.get_node("Vip") as Label
		bay.diamond = source.get_node("Diamond") as CanvasItem
		bay.diamond_vip = source.get_node("DiamondVip") as CanvasItem
		bay.quality = source.get_node("Quality") as CanvasItem
		bay.detail = source.get_node("Detail") as RocoEdgeOfficialTextureButton
		return bay

	func hide_card() -> void:
		node.visible = false
		icon.release_pending()
		clear_preview()

	func clear_preview() -> void:
		if preview == null:
			return
		preview.clear_pose()
		preview.visible = false


## One cell of a confirm sheet. The whole cell takes the pointer through `Hit`; everything
## else only draws.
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


## The eight-cell sheet the 套装 and 背包 questions share. Each panel keeps its own cell
## array; the root picks one by `_panel` instead of keeping a merged, offset index.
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
	var fragment0: CanvasItem
	var fragment1: CanvasItem
	var note: CanvasItem

	static func from_node(source: Control, pages: bool, fragments: bool) -> PartsPanel:
		var panel := PartsPanel.new()
		panel.node = source
		panel.total = source.get_node("Total") as Label
		panel.total_vip = source.get_node("TotalVip") as Label
		panel.close = source.get_node("Close") as RocoEdgeOfficialTextureButton
		panel.sure = source.get_node("Sure") as RocoEdgeOfficialTextureButton
		panel.all = source.get_node("All") as RocoEdgeOfficialTextureButton
		for index in range(RocoEdgeOfficialCatalogWindow.CELL_SLOTS):
			panel.cells.append(Cell.from_node(source.get_node("Cell%d" % index) as Control))
		if pages:
			panel.previous = source.get_node("Prev") as RocoEdgeOfficialTextureButton
			panel.next = source.get_node("Next") as RocoEdgeOfficialTextureButton
		if fragments:
			panel.fragment0 = source.get_node("Fragment0") as CanvasItem
			panel.fragment1 = source.get_node("Fragment1") as CanvasItem
			panel.note = source.get_node("Note") as CanvasItem
		return panel


class RandomInfo:
	var node: Control
	var page: Label
	var names: Array[Label] = []
	var close: RocoEdgeOfficialTextureButton
	var previous: RocoEdgeOfficialTextureButton
	var next: RocoEdgeOfficialTextureButton

	static func from_node(source: Control) -> RandomInfo:
		var panel := RandomInfo.new()
		panel.node = source
		panel.page = source.get_node("Page") as Label
		panel.close = source.get_node("Close") as RocoEdgeOfficialTextureButton
		panel.previous = source.get_node("Prev") as RocoEdgeOfficialTextureButton
		panel.next = source.get_node("Next") as RocoEdgeOfficialTextureButton
		for index in range(RANDOM_SLOTS):
			panel.names.append(source.get_node("Spirit%d" % index) as Label)
		return panel


class TopBar:
	var vip_level: Label
	var diamond_count: Label
	var open_vip: RocoEdgeOfficialTextureButton
	var refresh_diamond: RocoEdgeOfficialTextureButton
	var recharge: RocoEdgeOfficialTextureButton


## One row of the category column. Its selected state is a wider drawing and a yellow word
## laid over the button; an unselected row shows the button's own blue caption. The three
## layers therefore switch on the same state.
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


## One sub-bar: `Row{k}` carries the plate's word for `Tab{k - 1}`, and both arrays keep the
## authored order. The 常驻随机 bar also has 刷新 and 说明 buttons; on every other bar they
## are null.
class Bar:
	var node: Control
	var rows: Array[Control] = []
	var tabs: Array[RocoEdgeOfficialTextureButton] = []
	var refresh: RocoEdgeOfficialTextureButton
	var info: RocoEdgeOfficialTextureButton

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
		bar.refresh = source.get_node_or_null("Refresh") as RocoEdgeOfficialTextureButton
		bar.info = source.get_node_or_null("SpiritInfo") as RocoEdgeOfficialTextureButton
		return bar

	func show_row(index: int) -> void:
		for row_index in range(rows.size()):
			rows[row_index].visible = row_index == index


class Pager:
	var previous: RocoEdgeOfficialTextureButton
	var next: RocoEdgeOfficialTextureButton
	var page: Label
	var empty: CanvasItem
	var suit_note: CanvasItem


var close: RocoEdgeOfficialTextureButton
var topbar: TopBar
var categories: Array[CategoryButton] = []
var bars: Dictionary[String, Bar] = {}
var grid: Array[Card] = []
var bays: Array[Bay] = []
var buy: BuyPanel
var suit_sheet: PartsPanel
var bag_sheet: PartsPanel
var random_info: RandomInfo
var pager: Pager


static func bind(root: Control, bars: Array[RocoEdgeCatalogBar], category_count: int) \
		-> RocoEdgeOfficialShopSceneBindings:
	var view := RocoEdgeOfficialShopSceneBindings.new()
	view.close = root.get_node("Window/Close") as RocoEdgeOfficialTextureButton
	view._bind_topbar(root)
	for index in range(category_count):
		view.categories.append(CategoryButton.from_node(
			root.get_node("Window/Categories/Category%d" % index) as Control))
	for route: RocoEdgeCatalogBar in bars:
		view.bars[route.name] = Bar.from_node(root.get_node("Window/%s" % route.name) as Control)
	for index in range(RocoEdgeOfficialCatalogWindow.GRID_SLOTS):
		view.grid.append(Card.from_node(root.get_node("Window/List/Big%d" % index) as Control))
	for index in range(RocoEdgeOfficialCatalogWindow.GRID_SLOTS):
		view.grid.append(Card.from_node(root.get_node("Window/List/Small%d" % index) as Control))
	for index in range(RocoEdgeOfficialCatalogWindow.BAY_SLOTS):
		view.bays.append(Bay.from_node(root.get_node("Window/List/Suit%d" % index) as Control, "Suit"))
	for index in range(RocoEdgeOfficialCatalogWindow.BAY_SLOTS):
		view.bays.append(Bay.from_node(root.get_node("Window/List/Luxury%d" % index) as Control, "Luxury"))
	view.buy = BuyPanel.from_node(root.get_node("Window/Dialogs/ConfirmBuy") as Control)
	view.suit_sheet = PartsPanel.from_node(
		root.get_node("Window/Dialogs/ConfirmSuit") as Control, true, true)
	view.bag_sheet = PartsPanel.from_node(
		root.get_node("Window/Dialogs/ConfirmBag") as Control, false, false)
	view.random_info = RandomInfo.from_node(root.get_node("Window/Dialogs/RandomInfo") as Control)
	view._bind_pager(root)
	return view


func _bind_topbar(root: Control) -> void:
	topbar = TopBar.new()
	topbar.vip_level = root.get_node("Window/TopBar/VipLevel") as Label
	topbar.diamond_count = root.get_node("Window/TopBar/DiamondCount") as Label
	topbar.open_vip = root.get_node("Window/TopBar/OpenVip") as RocoEdgeOfficialTextureButton
	topbar.refresh_diamond = root.get_node("Window/TopBar/RefreshDiamond") as RocoEdgeOfficialTextureButton
	topbar.recharge = root.get_node("Window/TopBar/Recharge") as RocoEdgeOfficialTextureButton


func _bind_pager(root: Control) -> void:
	pager = Pager.new()
	pager.previous = root.get_node("Window/List/Prev") as RocoEdgeOfficialTextureButton
	pager.next = root.get_node("Window/List/Next") as RocoEdgeOfficialTextureButton
	pager.page = root.get_node("Window/List/Page") as Label
	pager.empty = root.get_node("Window/List/Empty") as CanvasItem
	pager.suit_note = root.get_node("Window/List/SuitNote") as CanvasItem


func panel(name: String) -> PartsPanel:
	return suit_sheet if name == "ConfirmSuit" else bag_sheet


func sheets() -> Array[PartsPanel]:
	var result: Array[PartsPanel] = [suit_sheet, bag_sheet]
	return result
