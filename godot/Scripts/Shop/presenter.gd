extends RefCounted
class_name RocoEdgeShopPresenter


## The 钻石商城 drawing layer: it writes shelf records into the nodes
## `RocoEdgeOfficialShopSceneBindings` collected. It reads no host, sends no request and keeps
## no window state; the window hands it the current page, the clock and the route.
var _view: RocoEdgeOfficialShopSceneBindings


func _init(view: RocoEdgeOfficialShopSceneBindings) -> void:
	_view = view


func render_topbar(diamonds: int, vip_level: int) -> void:
	# The diamond readout is the number and nothing else -- 「洛克钻:」 is drawn beside it in the
	# plate -- which is why the client writes `d.toString()` into that field.
	_view.topbar.diamond_count.text = str(diamonds)
	_view.topbar.vip_level.text = "当前VIP等级：%d" % vip_level


func render_bars(shown: String, tag: int) -> void:
	var row := RocoEdgeShopRoutes.tab_row_of(RocoEdgeShopRoutes.bar_named(shown), tag)
	for route: RocoEdgeCatalogBar in RocoEdgeShopRoutes.bars():
		var bar := _view.bars[route.name]
		bar.node.visible = route.name == shown
		bar.show_row(row - 1)


func render_categories(lit: int) -> void:
	for index in range(_view.categories.size()):
		_view.categories[index].set_selected(index == lit)


func render_cards(entries: Array[RocoEdgeCatalogCard], family: String,
		now: int, kind: int, tag: int) -> void:
	for index in range(RocoEdgeOfficialCatalogWindow.GRID_SLOTS):
		var view := _at(entries, index)
		_render_card(_view.grid[index], view if family == "Big" else null, now, kind, tag)
		_render_card(_view.grid[RocoEdgeOfficialCatalogWindow.GRID_SLOTS + index],
			view if family == "Small" else null, now, kind, tag)


func render_bays(entries: Array[RocoEdgeCatalogCard], family: String,
		now: int, kind: int, tag: int, skins_shelf: bool) -> void:
	for index in range(RocoEdgeOfficialCatalogWindow.BAY_SLOTS):
		var view := _at(entries, index)
		_render_bay_card(_view.bays[index], "Suit", view if family == "Suit" else null,
			now, kind, tag, skins_shelf)
		_render_bay_card(_view.bays[RocoEdgeOfficialCatalogWindow.BAY_SLOTS + index], "Luxury",
			view if family == "Luxury" else null, now, kind, tag, skins_shelf)


func render_pager(page: int, pages: int, grid_empty: bool, bay_empty: bool, kind: int) -> void:
	_view.pager.page.text = "%d/%d" % [page + 1, maxi(1, pages)]
	# The empty illustration is the client's own state swap: it is shown when the shelf answered
	# with nothing at all, and not when a page of a longer shelf happens to be short.
	_view.pager.empty.visible = grid_empty and bay_empty
	_view.pager.suit_note.visible = kind == 11


func render_buy(view: RocoEdgeCatalogCard, count: int) -> void:
	_view.buy.name.text = view.presentation().name
	_view.buy.count.text = str(count)
	# The three price rows are one field each, caption and all. `renderPrice` writes 「售价：」 into
	# the upper row and empties the one below it, so the strike-through is never drawn.
	var price := view.price()
	_view.buy.price.text = "" if price == null else "售价：%d" % (price.normal() * count)
	_view.buy.now_price.text = ""
	_view.buy.vip_price.text = "" if price == null else "VIP价：%d" % (price.vip() * count)
	_view.buy.vip_price.visible = price != null and price.has_vip()
	_load_icon(_view.buy.icon, view)


func render_parts(panel_name: String, parts: Array[RocoEdgeCatalogItemCard],
		chosen: Dictionary[int, bool], suit_page: int) -> void:
	var sheet := _view.panel(panel_name)
	var base := suit_page * RocoEdgeOfficialCatalogWindow.CELL_SLOTS
	for index in range(RocoEdgeOfficialCatalogWindow.CELL_SLOTS):
		var cell := sheet.cells[index]
		var view := _item_at(parts, base + index)
		if view == null:
			# Both sheets draw their empty cells the same way and both hold the same eight icons,
			# so the release is unconditional: a hidden cell that kept its slot would starve the
			# sheet it is hidden behind, whichever sheet that is.
			cell.hide_cell()
			continue
		cell.node.visible = true
		cell.name.text = view.presentation().name
		var price := view.price()
		cell.price.text = "" if price == null else "售价:%d" % price.normal()
		cell.vip.text = _cell_vip_line(price)
		cell.tick.visible = chosen.has(base + index)
		_load_icon(cell.icon, view)
	_render_parts_totals(sheet, parts, chosen)
	if panel_name != "ConfirmSuit":
		return
	var more := parts.size() > RocoEdgeOfficialCatalogWindow.CELL_SLOTS
	sheet.previous.visible = more
	sheet.next.visible = more
	# The two 碎片 notes are the `des` clip's two frames -- frame 1 explains the 炫装碎片 and frame 2
	# the 回忆水晶 -- and the panel stops the clip on frame 1 only for a suit of 炫装s.
	var fragmental := int(parts[0].pays_with()) == RocoEdgeCatalogPayment.FRAGMENTS
	sheet.fragment0.visible = not fragmental
	sheet.fragment1.visible = fragmental
	sheet.note.visible = fragmental


func render_random(names: PackedStringArray, page: int) -> void:
	var info := _view.random_info
	var pages := RocoEdgeShopRoutes.random_pages(names.size(), info.names.size())
	info.page.text = "%d/%d" % [page + 1, pages]
	var base := page * info.names.size()
	for index in range(info.names.size()):
		var at := base + index
		info.names[index].text = names[at] if at < names.size() else ""


func _render_card(card: RocoEdgeOfficialShopSceneBindings.Card,
		view: RocoEdgeCatalogCard, now: int, kind: int, tag: int) -> void:
	if view == null:
		card.hide_card()
		return
	card.node.visible = true
	card.tips.visible = false
	card.name.text = view.presentation().name
	card.time.text = RocoEdgeCatalogLines.countdown_line(view, now)
	card.limit.text = RocoEdgeShopRoutes.limit_line(kind, tag, view as RocoEdgeCatalogGiftCard)
	var price := RocoEdgeCatalogLines.price_line(view)
	var vip := RocoEdgeCatalogLines.vip_line(view)
	card.price.text = price
	card.vip.text = vip
	# The narrow card's second countdown is the clip's own frame 2, which the presenter never
	# stops on, so the word that frame carries is cleared rather than left standing. Only that
	# clip has the slot -- the wide card's 名牌 frame carries no such note.
	if card.time_note != null:
		card.time_note.text = ""
	_load_icon(card.icon, view)
	card.ribbon.paint(view.presentation().badge_frame)
	# Each glyph follows its own row: a diamond is the mark in front of a number, and a row with
	# no number has no cell to sit in.
	card.diamond.visible = not price.is_empty()
	card.diamond_vip.visible = not vip.is_empty()
	var sold_out := RocoEdgeShopRoutes.sold_out(kind, tag, view as RocoEdgeCatalogGiftCard)
	card.flag.visible = sold_out
	RocoEdgeOfficialTextureButton.set_disabled_state(card.buy, sold_out)
	card.buy.set_gray(sold_out)
	_set_tip(card, view)


## A bay slot. The 豪华 card is a countdown, a badge and a buy -- it has no name row and no price
## row to write -- while the 套装 card is the one with a name, a price and a VIP price.
func _render_bay_card(bay: RocoEdgeOfficialShopSceneBindings.Bay, family: String,
		view: RocoEdgeCatalogCard, now: int, kind: int, tag: int,
		skins_shelf: bool) -> void:
	if view == null:
		bay.hide_card()
		return
	bay.node.visible = true
	bay.ribbon.paint(view.presentation().badge_frame)
	_paint_bay_picture(bay, family, view, kind, tag, skins_shelf)
	bay.time.text = RocoEdgeShopRoutes.bay_time_line(view, family, now)
	if family == "Luxury":
		return
	# The badge's five grades come from a client table and its 详情 layer wants a running combat
	# animation, so the badge stays hidden and the 详情 is only offered where the client offers it
	# -- on a skin, whose layer is a pet's own 形象.
	bay.quality.visible = false
	bay.detail.visible = view is RocoEdgeCatalogSkinCard
	bay.name.text = view.presentation().name
	var price := RocoEdgeCatalogLines.price_line(view)
	var vip := RocoEdgeCatalogLines.vip_line(view)
	bay.price.text = price
	bay.vip.text = vip
	bay.diamond.visible = not price.is_empty()
	bay.diamond_vip.visible = not vip.is_empty()
	RocoEdgeOfficialTextureButton.set_disabled_state(bay.buy, false)


func _set_tip(card: RocoEdgeOfficialShopSceneBindings.Card,
		view: RocoEdgeCatalogCard) -> void:
	card.tip_name.text = view.presentation().name
	card.tip_time.text = RocoEdgeCatalogLines.tip_time_line(view)
	card.tip_desc.text = view.presentation().tips


## A bay's picture. The 宠物获得 and 皮肤 shelves mount a pet idle into the card's `res`
## container; a 套装 mounts its poster into the same container instead.
func _paint_bay_picture(bay: RocoEdgeOfficialShopSceneBindings.Bay, family: String,
		view: RocoEdgeCatalogCard, kind: int, tag: int, skins_shelf: bool) -> void:
	var icon := bay.icon
	var preview := bay.preview
	var spirit_id := RocoEdgeShopRoutes.preview_id(view, family, skins_shelf, kind, tag)
	icon.release_pending()
	icon.visible = false
	if preview != null and spirit_id > 0 and preview.has_method("show_pet"):
		preview.visible = true
		preview.show_pet(spirit_id)
		return
	bay.clear_preview()
	if family != "Suit" or view == null or not (view is RocoEdgeCatalogSuitCard):
		return
	var poster := RocoEdgeResourceKey.suit_poster(view.presentation().icon_id)
	if poster != null:
		icon.load_key(poster)
		icon.visible = true


func _render_parts_totals(sheet: RocoEdgeOfficialShopSceneBindings.PartsPanel,
		parts: Array[RocoEdgeCatalogItemCard], chosen: Dictionary[int, bool]) -> void:
	var totals := RocoEdgeShopRoutes.chosen_totals(parts, chosen)
	sheet.total.text = "售价:%d" % totals.price
	sheet.total_vip.text = "VIP:%d" % totals.vip_price


## A cell's VIP row, which the client fills unconditionally and which is therefore blank whenever
## the part has no VIP price of its own. The normalized price has already decided whether the
## leg's sentinel means an offer; the wire number is printed only when it does.
func _cell_vip_line(price: RocoEdgeCatalogPrice) -> String:
	if price == null or not price.has_vip():
		return ""
	return "VIP:%d" % price.wire_vip()


func _load_icon(icon: RocoEdgeOfficialRemoteImage, view: RocoEdgeCatalogCard) -> void:
	icon.visible = true
	var shown := view.presentation()
	var key := shown.icon_key
	if key == null:
		push_warning("Catalog card '%s' has no icon key (id %d)" % [shown.name, shown.icon_id])
		icon.show_placeholder()
		return
	icon.load_key(key)


static func _at(entries: Array[RocoEdgeCatalogCard],
		index: int) -> RocoEdgeCatalogCard:
	return null if index >= entries.size() else entries[index]


static func _item_at(parts: Array[RocoEdgeCatalogItemCard],
		index: int) -> RocoEdgeCatalogItemCard:
	return null if index >= parts.size() else parts[index]
