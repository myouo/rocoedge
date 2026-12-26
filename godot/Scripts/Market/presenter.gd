extends RefCounted
class_name RocoEdgeMarketPresenter


## The 洛克贝集市 drawing layer: it writes shelf records into the nodes
## `RocoEdgeOfficialMarketSceneBindings` collected. It reads no host, sends no request and keeps
## no window state; the window hands it the current page, the clock and the route.
var _view: RocoEdgeOfficialMarketSceneBindings


func _init(view: RocoEdgeOfficialMarketSceneBindings) -> void:
	_view = view


func render_topbar(vip_level: int, coin: int) -> void:
	_view.topbar.vip_level.text = "当前VIP等级:%d" % vip_level
	_view.topbar.coin_count.text = str(coin)


## One sub-bar at a time; the plate row is the tag's own index.
func render_bars(top: int, tag: int) -> void:
	var shown := RocoEdgeMarketRoutes.bar_of(top)
	var shown_name := shown.name if shown != null else ""
	for route: RocoEdgeCatalogBar in RocoEdgeMarketRoutes.bars():
		var bar := _view.bars[route.name]
		bar.node.visible = route.name == shown_name
		bar.show_row(tag)


func render_categories(top: int) -> void:
	for index in range(_view.categories.size()):
		_view.categories[index].set_selected(index == top)


func render_cards(entries: Array[RocoEdgeCatalogMarketEntryCard], showing: bool,
		now: int) -> void:
	for index in range(RocoEdgeOfficialCatalogWindow.GRID_SLOTS):
		var card := _view.cards[index]
		if not showing:
			card.hide_card()
			continue
		_render_card(card, _at(entries, index), now)


func render_suits(entries: Array[RocoEdgeCatalogMarketEntryCard], showing: bool) -> void:
	for index in range(RocoEdgeOfficialCatalogWindow.BAY_SLOTS):
		var suit := _view.suits[index]
		if not showing:
			suit.node.visible = false
			continue
		_render_suit(suit, _at(entries, index))


func render_pager(page: int, pages: int, empty: bool) -> void:
	_view.pager.page.text = "%d/%d" % [page + 1, pages]
	_view.pager.empty.visible = empty


func render_buy(view: RocoEdgeCatalogCard, count: int) -> void:
	_view.buy.name.text = view.presentation().name
	_view.buy.count.text = str(count)
	# `renderPrice` writes 「售价：」 into the upper field and empties the row below it in both
	# branches, so the strike-through is never drawn; the VIP row follows whether the leg offered
	# a VIP price at all.
	var price := view.price()
	_view.buy.price.text = "" if price == null else "售价：%d" % (price.normal() * count)
	_view.buy.now_price.text = ""
	_view.buy.vip_price.text = "" if price == null else "VIP价：%d" % (price.vip() * count)
	_view.buy.vip_price.visible = price != null and price.has_vip()
	_load_icon(_view.buy.icon, view)


func render_parts(parts: Array[RocoEdgeCatalogMarketComponentCard],
		chosen: Dictionary[int, bool], suit_page: int) -> void:
	var sheet := _view.suit_sheet
	var base := suit_page * RocoEdgeOfficialCatalogWindow.CELL_SLOTS
	for index in range(RocoEdgeOfficialCatalogWindow.CELL_SLOTS):
		var cell := sheet.cells[index]
		var view := _component_at(parts, base + index)
		if view == null:
			cell.hide_cell()
			continue
		cell.node.visible = true
		cell.name.text = view.presentation().name
		var price := view.price()
		cell.price.text = "" if price == null else "售价:%d" % price.normal()
		# `showSuit` fills the VIP row unconditionally, zero included.
		cell.vip.text = "" if price == null else "VIP:%d" % price.wire_vip()
		cell.tick.visible = chosen.has(base + index)
		_load_icon(cell.icon, view)
	var totals := RocoEdgeMarketRoutes.chosen_totals(parts, chosen)
	sheet.total.text = "售价:%d" % totals.price
	sheet.total_vip.text = "VIP:%d" % totals.vip_price
	var more := parts.size() > RocoEdgeOfficialCatalogWindow.CELL_SLOTS
	sheet.previous.visible = more
	sheet.next.visible = more


func _render_card(card: RocoEdgeOfficialMarketSceneBindings.Card,
		view: RocoEdgeCatalogMarketEntryCard, now: int) -> void:
	if view == null:
		card.hide_card()
		return
	card.node.visible = true
	card.tips.visible = false
	card.name.text = view.presentation().name
	card.time.text = RocoEdgeCatalogLines.countdown_line(view, now)
	card.limit.text = RocoEdgeMarketRoutes.limit_line(view)
	var price := RocoEdgeCatalogLines.price_line(view)
	var vip := RocoEdgeCatalogLines.vip_line(view)
	card.price.text = price
	card.vip.text = vip
	_load_icon(card.icon, view)
	card.ribbon.paint(view.presentation().badge_frame)
	card.diamond.visible = not price.is_empty()
	card.vip_diamond.visible = not vip.is_empty()
	var sold_out := view.is_sold_out()
	card.flag.visible = sold_out
	RocoEdgeOfficialTextureButton.set_disabled_state(card.buy, sold_out)
	card.buy.set_gray(sold_out)
	# The hover tip is authored hidden and shown by the icon's own pointer events, so its three
	# values are written when the card is drawn and the visibility is not.
	var shown := view.presentation()
	card.tip_name.text = shown.name
	card.tip_time.text = RocoEdgeCatalogLines.tip_time_line(view)
	card.tip_info.text = shown.tips if shown.tips != "" else shown.name


## A 套装 bay. `CtlUISuit` hides the quality badge, fills both price rows unconditionally,
## and paints the countdown only for the 限时 frame. The picture is the suit's own poster,
## loaded by id into the bay's `res` container.
func _render_suit(suit: RocoEdgeOfficialMarketSceneBindings.Suit,
		view: RocoEdgeCatalogMarketEntryCard) -> void:
	suit.poster.release_pending()
	suit.poster.visible = false
	if view == null:
		suit.node.visible = false
		return
	suit.node.visible = true
	suit.name.text = view.presentation().name
	suit.time.text = RocoEdgeMarketRoutes.suit_time_line(view)
	var price := RocoEdgeCatalogLines.price_line(view)
	suit.price.text = price
	var priced := view.price()
	suit.vip.text = "" if priced == null else "VIP:%d" % priced.wire_vip()
	suit.diamond.visible = not price.is_empty()
	suit.vip_diamond.visible = true
	suit.ribbon.paint(view.presentation().badge_frame)
	var key := RocoEdgeResourceKey.market_suit_poster(view.presentation().icon_id)
	if key != null:
		suit.poster.load_key(key)
		suit.poster.visible = true


func _load_icon(icon: RocoEdgeOfficialRemoteImage, view: RocoEdgeCatalogCard) -> void:
	icon.visible = true
	var shown := view.presentation()
	var key := shown.icon_key
	if key == null:
		push_warning("Catalog card '%s' has no icon key (id %d)" % [shown.name, shown.icon_id])
		icon.show_placeholder()
		return
	icon.load_key(key)


static func _at(entries: Array[RocoEdgeCatalogMarketEntryCard],
		index: int) -> RocoEdgeCatalogMarketEntryCard:
	return null if index >= entries.size() else entries[index]


static func _component_at(parts: Array[RocoEdgeCatalogMarketComponentCard],
		index: int) -> RocoEdgeCatalogMarketComponentCard:
	return null if index >= parts.size() else parts[index]
