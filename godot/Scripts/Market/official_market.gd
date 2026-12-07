extends RocoEdgeOfficialCatalogWindow
class_name RocoEdgeOfficialMarket

## The 洛克贝集市 window (activity 3678, `coin_shop_hot_sale`). It is the 钻石商城's trimmed
## sibling -- same plate, same two-level bar, same six-card grid, same confirm panels -- and the
## scene is generated from this activity's own SWF rather than reused, because the two disagree
## about which rows are drawn and about a handful of card lines.
##
## ## The route table
##
## Two first-level categories, two sub-tabs each, and `setBarIndex(top, tag)` sends
## `tab=top+1&page=tag+1`:
##
## * `(0, 0)` 服饰装扮 / 传统套装 -- two 套装 bays, paged two at a time;
## * `(0, 1)` 服饰装扮 / 套装部件 -- six cards, and the one grid whose 购买 buys one unit without
##   opening the quantity dialog (`btn_buy` short-circuits on this route);
## * `(1, 0)` and `(1, 1)` 战斗道具 -- six cards each.
##
## Every shelf arrives whole for its `(tab, page)`; the client slices `Config.itemData` locally and
## never asks for a second page, so this window pages locally too. A tab press re-reads the shelf
## even when it is already selected -- `CtlUISonBar.setCurIndex` always calls `setBarIndex`, and
## `setBarIndex` has no early return -- and it resets the local page to zero.
##
## ## What the client does that this port does not
##
## * A 套装 bay's picture is a per-suit poster. The H5 catalogue serves it as
##   `rocoShop/suit/<id>.png`, and the bay loads it into the same `res` container the Flash client
##   filled from `apps/rocoShop/suit/<id>.swf`.
## * `ConfirmSuitPanel`'s 套装预览 mounts the same poster into `ctlAvatar`; the scene keeps the
##   static 「套装预览」 caption and the presenter does not fill a preview.
## * A card's countdown is written when the shelf is drawn rather than re-ticked every second; the
##   span is in days and hours, which is the client's own unit.
## * `ctlCharge` is authored but never shown by this activity -- `btnLinkVip` and `btnTrueLinkVip`
##   both leave for the VIP page directly -- so pressing 开通VIP asks the host for the link and
##   hands it to the browser, exactly as the 商城 window does.
## * 宠物装备 quality badges (`mc_type`) are not on this activity's cards at all.
##
## ## Two readings the client gets wrong and this window copies on purpose
##
## * `CtlUISuit` prints `VIP:` even when the suit has no VIP price, and never hides either coin
##   glyph; the suit bay's rows follow that, while a grid card's VIP row and glyph follow
##   `vip_price > 0`.
## * `CtlUISuit` draws its countdown as `Date.date`/`Date.hours` -- the day of the month and the
##   hour of the day of the end time, not a remaining span -- and only on the 限时 badge. That is
##   what the suit bay prints.

## 路由表住在 `Scripts/Market/routes.gd`：两个一级入口、两条子栏、本地分页和卡片规则
## 都由那里给出。两条子栏都是固定两个标签，本活动没有更少的货架。

## The two questions the client answers with an alert and no order. The balance line is the
## client's own wording (`UIMain.confirmBuy`); the VIP line is the port's wording for
## `ActivityAPI.showVipConfirm`, which is a client page this port has no equivalent of.
const COIN_NOTE := "洛克贝数量不足~"
const VIP_NOTE := "该商品为 VIP 专属，开通 VIP 后即可购买。"
const PICK_NOTE := "请先选择要购买的物品~"

## The alert's title. The window's own plate carries no title line.
const WINDOW_TITLE := "洛克贝集市"

## Which loader a card's icon goes through, off `RocoEdgeMarketItem`. Unlike the diamond shop
## there is no 炫装 fork on this leg: 6 and 7 travel through the plain item loader.
const ICON_SPIRIT_IDOL := RocoEdgeMarketRoutes.ICON_SPIRIT_IDOL
const ICON_ITEM := RocoEdgeMarketRoutes.ICON_ITEM
const ICON_EQUIPMENT := RocoEdgeMarketRoutes.ICON_EQUIPMENT
const ICON_FURNITURE := RocoEdgeMarketRoutes.ICON_FURNITURE

## The scene's typed projection: six cards, two suit bays, the confirm sheet, the top bar, the
## category column, the sub-bars, the pager and the purchase dialog.
var _view: RocoEdgeOfficialMarketSceneBindings
## Draws the shelf and the dialogs into `_view`. It reads no host and keeps no state.
var _presenter: RocoEdgeMarketPresenter

## The route and its shelf. `_entries` is the whole tab the host answered with; `_page` indexes
## it by `_stride()`, which is two on the 套装 shelf and six everywhere else.
var _top := 0
var _tag := 0
var _entries: Array[RocoEdgeCatalogMarketEntryCard] = []
## The open sheet's parts, which are the entry's own components. The base only knows how many
## there are; the market sends by positions in this list.
var _parts: Array[RocoEdgeCatalogMarketComponentCard] = []
var _page := 0
## `Config.pageIndex + 1 + "/" + ceil(len / pageMax)` -- deliberately not floored at one, because
## the client prints `1/0` on an empty shelf.
var _pages := 0
## The player's numbers, all off the newest catalog reply: `m_vipLevel`, `Config.rocoShell` and
## `Config.currentServerTime` (the clock itself lives in the base).
var _vip := 0
var _coin := 0

## The catalog in flight, as the route it was sent for. `RocoEdgeMarketPage` carries no `(tab,
## page)` of its own, so this is the only way to tell a reply from a request the player has moved
## on from; `null` is nothing in flight.
var _inflight: RocoEdgeCatalogCategory = null

## The window's own typed seam. The adapter behind it is the only GDScript that reads the
## extension's native catalog and receipt.
var _market_port: RocoEdgeMarketPort = null


func _ready() -> void:
	_view = RocoEdgeOfficialMarketSceneBindings.bind(
		self, RocoEdgeMarketRoutes.bars(), RocoEdgeMarketRoutes.categories().size())
	_presenter = RocoEdgeMarketPresenter.new(_view)
	($Confirm as RocoEdgeOfficialCommonAlert).confirmed.connect(_on_alert_confirmed)
	($Confirm as RocoEdgeOfficialCommonAlert).cancelled.connect(_on_alert_cancelled)
	_view.topbar.close.pressed.connect(_dismiss)
	_view.topbar.open_vip.pressed.connect(_open_charge.bind(CHARGE_VIP))
	for index in range(_view.categories.size()):
		_view.categories[index].button.pressed.connect(_press_category.bind(index))
	for route: RocoEdgeCatalogBar in RocoEdgeMarketRoutes.bars():
		var bar := _view.bars[route.name]
		for index in range(bar.tabs.size()):
			bar.tabs[index].pressed.connect(_press_tab.bind(route, index))
	_view.pager.previous.pressed.connect(_turn.bind(-1))
	_view.pager.next.pressed.connect(_turn.bind(1))
	_view.buy.cancel.pressed.connect(_hide_dialogs)
	_view.buy.sure.pressed.connect(_buy_sure)
	_view.buy.minus.pressed.connect(_step_count.bind(-1))
	_view.buy.add.pressed.connect(_step_count.bind(1))
	_view.suit_sheet.close.pressed.connect(_hide_dialogs)
	_view.suit_sheet.sure.pressed.connect(_parts_sure)
	_view.suit_sheet.all.pressed.connect(_toggle_all)
	_view.suit_sheet.previous.pressed.connect(_turn_parts.bind(-1))
	_view.suit_sheet.next.pressed.connect(_turn_parts.bind(1))
	for index in range(CELL_SLOTS):
		_view.suit_sheet.cells[index].hit.pressed.connect(_press_cell.bind("ConfirmSuit", index))
	# `ItemLogic` hangs the hover tip on the icon, which is the one node of a card that takes the
	# pointer.
	for index in range(_view.cards.size()):
		var card := _view.cards[index]
		card.buy.pressed.connect(_press_buy.bind(index))
		card.icon.mouse_entered.connect(card.show_tip.bind(true))
		card.icon.mouse_exited.connect(card.show_tip.bind(false))
	for index in range(_view.suits.size()):
		_view.suits[index].buy.pressed.connect(_press_suit.bind(index))
	_reset()


## The port is the whole binding: every string and number the window draws arrives on the catalog
## reply, and every icon resolves through a resource key. The ready signals carry the success
## branch only, so failures arrive on `command_failed`.
func bind(port: RocoEdgeMarketPort) -> void:
	if _market_port == port:
		return
	if _market_port != null:
		_market_port.page_ready.disconnect(_on_page_ready)
		_market_port.purchased.disconnect(_on_purchased)
		_market_port.recharge_url_ready.disconnect(_on_charge_url_ready)
		_market_port.command_failed.disconnect(_on_command_failed)
		_market_port.detach()
	_market_port = port
	var assets: RocoEdgeRuntimeHost = port.assets() if port != null else null
	for card in _view.cards:
		card.icon.bind(assets)
	for suit in _view.suits:
		suit.poster.bind(assets)
	for cell in _view.suit_sheet.cells:
		cell.icon.bind(assets)
	_view.buy.icon.bind(assets)
	if port != null:
		port.page_ready.connect(_on_page_ready)
		port.purchased.connect(_on_purchased)
		port.recharge_url_ready.connect(_on_charge_url_ready)
		port.command_failed.connect(_on_command_failed)
	_reset()


func _catalog_port() -> RocoEdgeCatalogPort:
	return _market_port


func _unbind_port() -> void:
	bind(null)


## Open on the shelf `updateInfo` opens on -- 服饰装扮 / 传统套装 -- and re-read it, which is
## `setBarIndex(0, 0)`.
func open() -> void:
	visible = true
	_hide_dialogs()
	_select(0, 0)


func _reset() -> void:
	_top = 0
	_tag = 0
	_entries.clear()
	_page = 0
	_pages = 0
	_vip = 0
	_coin = 0
	_server_now = 0
	_inflight = null
	_shelf_queued = false
	_charge_url = ""
	_view.buy.icon.release_pending()
	_hide_dialogs()
	_render()


# --- the route --------------------------------------------------------------

## `setBarIndex`: reset the local page, move the route, then read the shelf. There is no early
## return for a repeat press -- the client re-reads and the page resets -- so neither has this.
func _select(top: int, tag: int) -> void:
	var same := top == _top and tag == _tag
	_top = top
	_tag = tag
	_page = 0
	if not same:
		_entries.clear()
		_pages = 0
	_hide_dialogs()
	_render()
	_request_shelf()


func _press_tab(bar: RocoEdgeCatalogBar, index: int) -> void:
	_select(bar.top, int(bar.tags[index]))


## The bool means what it means on the whole host seam: did the host take the request. A refused
## request is remembered by the base and re-issued when the reply in flight lands.
func _send_shelf() -> bool:
	if not _market_port.query(_top + 1, _tag + 1):
		return false
	_inflight = RocoEdgeCatalogCategory.new(_top, _tag)
	return true


# --- the reply --------------------------------------------------------------

## The catalog. `RocoEdgeMarketPage` carries no coordinates, so the route it answers for is the
## one `_send_shelf` recorded; a reply that lands after the player moved on is dropped rather
## than painted over the shelf they moved to, and the request they queued is sent.
func _on_page_ready(page: RocoEdgeOfficialMarketPage) -> void:
	var answered := _inflight
	_inflight = null
	if page != null and answered != null and answered.top == _top and answered.tag == _tag:
		_apply_page(page)
	_flush_shelf()


func _apply_page(page: RocoEdgeOfficialMarketPage) -> void:
	_vip = page.vip_level
	_coin = page.coin
	if page.server_time > 0:
		_server_now = page.server_time
	_entries.assign(page.entries)
	_pages = _page_count()
	# A purchase re-reads the shelf without resetting the page -- `CMD_SUBMIT` re-sends the
	# current coordinates and leaves `Config.pageIndex` alone -- so the page only moves when the
	# new shelf is shorter than the one it replaced.
	_page = clampi(_page, 0, maxi(0, _pages - 1))
	_render()


## `CMD_SUBMIT`'s success branch: both dialogs go away, the reward list is shown, and the shelf is
## read again for the route the player is on. The re-read is what refreshes 洛克贝: the receipt
## does not carry a balance.
func _on_purchased(purchase: RocoEdgeOfficialPurchaseReceipt) -> void:
	_hide_dialogs()
	if purchase != null:
		_tell_purchase(purchase)
	_request_shelf()


## The receipt's reward stacks, not just their count. The market has no name table for
## them, so the alert keeps the CGI's own id/type/count triple; an empty list (the checks
## model a count-only receipt) keeps the client's original sentence unchanged.
func _tell_purchase(purchase: RocoEdgeOfficialPurchaseReceipt) -> void:
	if purchase.rewards.is_empty():
		_tell_receipt(purchase.reward_count)
		return
	var lines := PackedStringArray()
	for reward: RocoEdgeOfficialPurchaseReceipt.Reward in purchase.rewards:
		lines.append("类型%d编号%d×%d" % [reward.item_type, reward.id, reward.count])
	_tell("购买成功！获得%d件道具。奖励：%s" % [purchase.reward_count, "、".join(lines)])


## A market command that failed. A refused catalog read also retires the request it names, so the
## queued one is flushed the same way a successful reply flushes it.
func _on_command_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if operation == RocoEdgeRequestOperation.MARKET_QUERY:
		_inflight = null
		_tell(message)
		_flush_shelf()
	elif operation == RocoEdgeRequestOperation.MARKET_BUY:
		_tell(message)
	elif operation in [RocoEdgeRequestOperation.SHOP_RECHARGE_URL, RocoEdgeRequestOperation.SHOP_VIP_RECHARGE_URL]:
		_tell(message)


# --- drawing ----------------------------------------------------------------

## The base walks every phase in the client's order; the drawing itself lives in
## `Scripts/Market/presenter.gd`. These hooks only hand it the current page and state.
func _categories() -> Array[RocoEdgeCatalogCategory]:
	return RocoEdgeMarketRoutes.categories()


func _render_topbar() -> void:
	_presenter.render_topbar(_vip, _coin)


func _render_bars() -> void:
	_presenter.render_bars(_top, _tag)


## The category column lights a `choose{i}` clip of its own, with its own yellow word, over the
## button; the blue up-state caption belongs under it. Both live in the button's scaled content.
func _render_categories() -> void:
	_presenter.render_categories(_top)


## The shelf's page size, which is also its paging stride: two 套装 bays or six cards.
func _stride() -> int:
	return RocoEdgeMarketRoutes.stride(_top, _tag)


func _page_count() -> int:
	return RocoEdgeMarketRoutes.page_count(_entries.size(), _stride())


func _visible_entries() -> Array[RocoEdgeCatalogMarketEntryCard]:
	return RocoEdgeMarketRoutes.slice(_entries, _page, _stride())


func _render_cards() -> void:
	_presenter.render_cards(_visible_entries(),
		not RocoEdgeMarketRoutes.shows_suit(_top, _tag), _now())


func _render_bays() -> void:
	_presenter.render_suits(_visible_entries(), RocoEdgeMarketRoutes.shows_suit(_top, _tag))


## The arrows are never dimmed: the client only clamps the page index. The page's own caption is
## `pageIndex + 1 + "/" + ceil(len / pageMax)`, which prints `1/0` on an empty shelf.
func _render_pager() -> void:
	_presenter.render_pager(_page, _pages, _entries.is_empty())


# --- the player's own numbers -------------------------------------------------

func _is_vip() -> bool:
	return _vip != 0


func _purchase_balance() -> int:
	return _coin


func _alert_title() -> String:
	return WINDOW_TITLE


# --- buying -----------------------------------------------------------------

func _press_buy(index: int) -> void:
	var view := _entry_at(_visible_entries(), index)
	if view == null:
		return
	# 服饰装扮 / 套装部件 is the one grid whose 购买 sends one unit at once (`btn_buy` calls
	# `confirmBuy(item, 1)` on that route); every other grid opens the quantity dialog.
	if _top == 0 and _tag == 1:
		_confirm_single(view, 1)
	else:
		_show_buy(view)


func _press_suit(index: int) -> void:
	var view := _entry_at(_visible_entries(), index)
	if view == null:
		return
	_show_parts(view)


static func _entry_at(entries: Array[RocoEdgeCatalogMarketEntryCard],
		index: int) -> RocoEdgeCatalogMarketEntryCard:
	return null if index >= entries.size() else entries[index]


## `UIMain.confirmBuy`: balance first, then the VIP badge, then the order.
func _confirm_single(view: RocoEdgeCatalogMarketEntryCard, count: int) -> void:
	var quote := view.quote(_is_vip(), count)
	if not quote.is_quoted():
		_tell(quote.reason())
		return
	var total := quote.amount()
	if _coin < total:
		_tell(COIN_NOTE)
		return
	if view.presentation().hot >= 3 and not _is_vip():
		_tell(VIP_NOTE)
		return
	_ask("是否确认消耗%d洛克贝购买？" % total, func() -> void: _send_items(view, count))


func _render_buy() -> void:
	if _buy == null:
		return
	_presenter.render_buy(_buy, _count)


func _buy_sure() -> void:
	var view := _buy as RocoEdgeCatalogMarketEntryCard
	if view == null:
		return
	var count := _count
	var quote := view.quote(_is_vip(), count)
	if not quote.is_quoted():
		_tell(quote.reason())
		return
	var total := quote.amount()
	if _coin < total:
		_tell(COIN_NOTE)
		return
	if view.presentation().hot >= 3 and not _is_vip():
		_tell(VIP_NOTE)
		return
	_ask("是否确认消耗%d洛克贝购买？" % total, func() -> void: _send_items(view, count))


func _send_items(view: RocoEdgeCatalogMarketEntryCard, count: int) -> void:
	if not RocoEdgeHostBinding.require_host(_market_port, self, "_send_items"):
		return
	var admission: RocoEdgeRequestAdmission = _market_port.buy_quantity(view.entry_index(), count)
	if admission == null or not admission.is_accepted():
		_tell_refusal(admission)


# --- the suit sheet ---------------------------------------------------------

func _show_parts(view: RocoEdgeCatalogMarketEntryCard) -> void:
	_panel = "ConfirmSuit"
	_buy = view
	_parts.assign(view.components())
	_chosen.clear()
	_suit_page = 0
	_show_dialog("ConfirmSuit")
	_render_parts()


func _render_parts() -> void:
	if _buy == null:
		return
	_presenter.render_parts(_parts, _chosen, _suit_page)


## Both totals are summed over every ticked global index, across pages, and redrawn on every tick.
func _chosen_totals() -> RocoEdgeCatalogTotals.PartsTotals:
	return RocoEdgeMarketRoutes.chosen_totals(_parts, _chosen)


## `ConfirmSuitPanel.btn_sure` then `UIMain.confirmSuit`: the price is the sum of the ticked
## parts, and the VIP sum is used whenever the buyer is a VIP -- the client's `vipPrice >= 0` test
## is always true on this leg, whose prices are unsigned.
func _parts_sure() -> void:
	var view := _buy as RocoEdgeCatalogMarketEntryCard
	if view == null:
		return
	if _chosen.is_empty():
		_tell(PICK_NOTE)
		return
	var totals := _chosen_totals()
	if not totals.available:
		_tell(totals.reason)
		return
	var total := totals.price
	if _is_vip():
		total = totals.vip_price
	if _coin < total:
		_tell(COIN_NOTE)
		return
	if view.presentation().hot >= 3 and not _is_vip():
		_tell(VIP_NOTE)
		return
	var components := _chosen_positions()
	_ask("是否确认消耗%d洛克贝购买？" % total,
		func() -> void: _send_components(view.entry_index(), components))


## `confirmSuit` names the ticked parts by their position in the suit. The host takes zero-based
## positions and owns the CGI's one-based, `|`-joined spelling.
func _chosen_positions() -> PackedInt32Array:
	var positions := PackedInt32Array()
	for index in range(_parts.size()):
		if _chosen.has(index):
			positions.append(index)
	return positions


func _send_components(index: int, components: PackedInt32Array) -> void:
	if not RocoEdgeHostBinding.require_host(_market_port, self, "_send_components"):
		return
	var admission: RocoEdgeRequestAdmission = _market_port.buy_components(index, components)
	if admission == null or not admission.is_accepted():
		_tell_refusal(admission)


func _turn(step: int) -> void:
	# `btnNextPage`: min(max(0, ceil(len / pageMax) - 1), page + 1); `btnPrePage`: max(0, page - 1).
	if step < 0:
		_page = maxi(0, _page - 1)
	else:
		_page = mini(maxi(0, _pages - 1), _page + 1)
	_render()


# --- nodes ------------------------------------------------------------------

## The base's image binding paints what the asset port returns through this hook; the table
## itself is a route, so the presenter and the bind-time pass resolve a card's icon the same way.
func _icon_key(icon_kind: int, icon_id: int) -> RocoEdgeResourceKey:
	return RocoEdgeMarketRoutes.icon_key(icon_kind, icon_id)


## The base pages the open sheet without knowing its element type; these two give it the count
## and the one way to drop the list.
func _part_count() -> int:
	return _parts.size()


func _clear_parts() -> void:
	_parts.clear()
