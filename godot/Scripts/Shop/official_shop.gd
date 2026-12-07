extends RocoEdgeOfficialCatalogWindow
class_name RocoEdgeOfficialShop

## The 钻石商城 window. Like the mail window, the scene owns every node and this script only
## wakes the slots the scene authored -- which cards are showing, which category is lit, which
## dialog is open -- and every value it writes comes from the host.
##
## The window is a fixed shape because the client's is: three columns by two rows of wide cards,
## six narrow cards, two suit bays, two luxury bays, a seven-row category column and eight cell
## slots per confirm panel. Nothing here pages by scrolling or by building nodes, so the authored
## tree is the whole tree at every moment.
##
## ## Which leg a shelf comes from
##
## The shop is fed by two protocols and the window must not care which answered. Two things make
## that true: the host hands both legs back in the same vocabulary, and the host also says which
## shelf a `(kind, tag)` names (`shop_shelf_of`) and routes the request itself (`shop_request_shelf`)
## -- the window only draws the shelf it was told about. Three shelves come from the CGI module -- 限量/精选 礼包, and
## 宠物外观 skins and 随机精灵 -- and each of those is read whole and paged *here*, because that is
## what the client does with them (`DataProxy.getGiftBagDataByPage` and friends slice a cached
## array). Every other shelf is a socket page: the server pages it and the reply says how many
## pages there are.
##
## Two client slips are deliberately not copied:
##
## 1. `DataProxy.getSpiritDataByPage` strides by `SUIT_MAX_NUM_PERPAGE` (2) while filling
##    `SHOP_MAX_NUM_PERPAGE` (6) slots, so the client's own paging of the 随机精灵 shelf drops
##    cards. This window pages it six at a time.
## 2. The client's 随机精灵 shelf is read from CGI on the first fill and from the socket on every
##    page turn after it (`CtlUIItemList.as: `btnNextPage` -> `NetProxy.getData`). Two legs serving
##    one shelf is not a shape this port has, so the shelf stays on the leg the port names it by:
##    the CGI catalog, which is also the only one of the two that can be re-rolled (刷新券).
##
## ## What this port does not draw
##
## * A bay card's picture is, on the client, a pet animation for the 宠物获得 and 皮肤 shelves and a
##   per-suit poster for 套装. The animation is the 图鉴's own preview pipe and this window plays
##   it; the poster comes from the H5 catalogue (`gaf/suits/scale1-2/<id>/<id>.png`) and fills the
##   card's `res` container.
## * The quality badge on a skin card comes from `SpiritSkinDes`, another client table, so the
##   badge stays hidden. The 详情 button opens a layer the client fills with a pet's combat
##   animation; this port has no animation pipe into that layer, so the button says so instead.
## * 开通VIP and 充值 call `ActivityAPI.navigateTo*`, i.e. the host page: the client leaves the SWF
##   and the page it lands on is what opens the cashier. This window has no page to land on, so it
##   takes the host's own link and hands it to the system browser. 刷新钻石 does not leave at all --
##   it is the client's own `check_diamond` CGI, the balance the header shows.
## * Both of a card's diamond glyphs follow their own row. The client blanks a row whose number it
##   has none of and leaves the glyph standing; that is a diamond over no cell, which this port
##   does not copy.
## * A 套装 card's countdown is drawn as an interval. The client reads `Date.date`/`Date.hours`
##   off the end time (`CtlUISuit.as`), which is the day of the month and the hour of the day, not
##   a count of days and hours; `CtlUILuxury` does the subtraction right and this does what it does.
## * Nor is a card's countdown re-ticked once a second the way the client's `SERVERTIME_TICK`
##   does. It is written when the shelf is drawn, so it can stand for as long as the player stays
##   on one page -- and the span it prints is in days and hours, which is the client's own unit.
## * ConfirmBuy's quantity is read, not typed: the scene authors a `Label` where the client has an
##   input field, and ± is the whole stepper.
##
## ## Alerts
##
## The client asks this window's questions in three places: the 刷新券 question, and the two nags
## that would send the player to recharge or to the VIP page. All of them go through the alert
## surface the scene mounts last (`$Confirm`), which outranks every dialog in the window, so the
## presenter keeps the pending action as a `Callable` and the alert only has to report which
## button was pressed.

## 路由表住在 `Scripts/Shop/routes.gd`：分类列、四条子栏、两个卡族、限购行和图标键
## 都由那里给出。这里保留窗口自己的支付词汇，供测试和既有调用点使用。

## 图标加载器，与宿主的 `shop_icon_*` 同号。
const ICON_SPIRIT_IDOL := RocoEdgeShopRoutes.ICON_SPIRIT_IDOL
const ICON_ITEM := RocoEdgeShopRoutes.ICON_ITEM
const ICON_EQUIPMENT := RocoEdgeShopRoutes.ICON_EQUIPMENT
const ICON_FURNITURE := RocoEdgeShopRoutes.ICON_FURNITURE
const ICON_DAZZLE_DRESS := RocoEdgeShopRoutes.ICON_DAZZLE_DRESS

## 支付词汇与两道闸门住在 `Scripts/Shop/checkout.gd`；窗口保留同名别名，供测试和既有调用点使用。
const PAYS_DIAMONDS := RocoEdgeShopCheckout.PAYS_DIAMONDS
const PAYS_FRAGMENTS := RocoEdgeShopCheckout.PAYS_FRAGMENTS
const PAYS_CRYSTALS := RocoEdgeShopCheckout.PAYS_CRYSTALS
const RECHARGE_NOTE := RocoEdgeShopCheckout.RECHARGE_NOTE
const VIP_NOTE := RocoEdgeShopCheckout.VIP_NOTE

## How a card is paid for once it has been pressed. The send differs per leg even where the
## dialog does not: a skin and a spirit both open ConfirmBuy and both leave through the CGI
## module, while a 礼包 opens its own question and never opens ConfirmBuy at all.
const BUY_ITEMS := RocoEdgeShopRoutes.BUY_ITEMS
const BUY_GIFT := RocoEdgeShopRoutes.BUY_GIFT
const BUY_SKIN := RocoEdgeShopRoutes.BUY_SKIN
const BUY_SPIRIT := RocoEdgeShopRoutes.BUY_SPIRIT

## 商店的四条腿，与宿主的 `RocoEdgeRuntimeHost.SHELF_*` 同号。这个分类由宿主算
## （`shop_shelf_of`）：窗口拿它选画法（socket 那条是服务端分页，其余整架回来），
## 不拿它挑协议——哪条腿应答由 `shop_request_shelf` 在宿主内部定。
const SHELF_NONE := -1
const SHELF_SOCKET := 0
const SHELF_GIFT := 1
const SHELF_SKINS := 2
const SHELF_SPIRITS := 3

## The scene's typed projection. Every node this window draws into is collected once here:
## the grid cards, the four bays, both confirm sheets, the top bar, the category column, the
## sub-bars, the pager and the purchase dialog. Root state below is the shelf, not the scene.
var _view: RocoEdgeOfficialShopSceneBindings
## Draws the shelf and the dialogs into `_view`. It reads no host and keeps no state.
var _presenter: RocoEdgeShopPresenter

## Which shelf is selected and what has come back for it. `_grid` and `_bay` are the two shapes a
## shelf can draw in: the six-slot card grid and the two-slot bay. A shelf that pages locally
## keeps the whole thing and slices it; a socket shelf keeps the one page the server sent.
var _kind := 0
var _tag := 0
var _shelf := SHELF_NONE
var _grid: Array[RocoEdgeCatalogCard] = []
var _bay: Array[RocoEdgeCatalogCard] = []
var _grid_local := false
var _bay_local := false
var _page := 0
var _pages := 1

## The gift bag answers with both shelves at once, so both are kept and the tag picks one. The
## skins and the catalog are one shelf each. Each shelf keeps its own variant type, so a 礼包
## can never be drawn through the skin path and a skin can never be priced as a suit.
var _gift: Array[RocoEdgeCatalogGiftCard] = []
var _skins: Array[RocoEdgeCatalogSkinCard] = []
var _spirits: Array[RocoEdgeCatalogSpiritOfferCard] = []

## The open sheet's parts, which are items: a 商城 part has an item id and an item type, and the
## sheet sends by them. The base only knows how many there are.
var _parts: Array[RocoEdgeCatalogItemCard] = []
## 常驻随机说明's own page state: the whole table the host answers with and which 36-name page of
## it is showing.
var _random_names: PackedStringArray = PackedStringArray()
var _random_page := 0

## The player's own state: the VIP profile the host answers with, and the balance the newest
## balance-carrying reply stated -- a purchase receipt or a 刷新钻石. `-1` means "no balance has
## arrived", not "no diamonds". The VIP profile is not a balance source: the server leaves the
## diamond field it carries at zero (the official client's `getVipItemData` never reads it; the
## header is fed by `getServerData` and by the purchase receipts), so preferring it over the
## receipt turns a just-purchased balance back into 0.
var _profile: RocoEdgeOfficialShopProfile = null
var _receipt := -1

## The window's own typed seam. Everything it asks or listens for goes through this port; the
## adapter behind it is the only GDScript that reads the extension's native records.
var _shop_port: RocoEdgeShopPort = null

## Which CGI purchase a receipt belongs to ("gift" or "skin"). The two legs report through the same
## signal, so the latch is what tells the receipt which words it answers with.
## Which CGI purchase the next receipt answers. Socket receipts clear the latch without
## needing this; only the HTTP legs carry no echo of what they sold.
enum Purchase { NONE, GIFT, SKIN, SPIRIT }
var _asking := Purchase.NONE


func _ready() -> void:
	_view = RocoEdgeOfficialShopSceneBindings.bind(
		self, RocoEdgeShopRoutes.bars(), RocoEdgeShopRoutes.categories().size())
	_presenter = RocoEdgeShopPresenter.new(_view)
	($Confirm as RocoEdgeOfficialCommonAlert).confirmed.connect(_on_alert_confirmed)
	($Confirm as RocoEdgeOfficialCommonAlert).cancelled.connect(_on_alert_cancelled)
	_view.close.pressed.connect(_dismiss)
	_view.topbar.open_vip.pressed.connect(_press_top.bind("OpenVip"))
	_view.topbar.refresh_diamond.pressed.connect(_press_top.bind("RefreshDiamond"))
	_view.topbar.recharge.pressed.connect(_press_top.bind("Recharge"))
	for index in range(_view.categories.size()):
		_view.categories[index].button.pressed.connect(_press_category.bind(index))
	for route: RocoEdgeCatalogBar in RocoEdgeShopRoutes.bars():
		var bar := _view.bars[route.name]
		for index in range(bar.tabs.size()):
			bar.tabs[index].pressed.connect(_press_tab.bind(route, index))
	_view.bars["BarSpirit"].refresh.pressed.connect(_press_refresh)
	_view.bars["BarSpirit"].info.pressed.connect(_press_random_info)
	_view.pager.previous.pressed.connect(_turn.bind(-1))
	_view.pager.next.pressed.connect(_turn.bind(1))
	# The 说明 is informational: closing it puts the layer away and leaves the purchase a card may
	# be asking about alone.
	_view.random_info.close.pressed.connect(_close_layers)
	_view.random_info.previous.pressed.connect(_turn_random.bind(-1))
	_view.random_info.next.pressed.connect(_turn_random.bind(1))
	_view.buy.cancel.pressed.connect(_hide_dialogs)
	_view.buy.sure.pressed.connect(_buy_sure)
	_view.buy.minus.pressed.connect(_step_count.bind(-1))
	_view.buy.add.pressed.connect(_step_count.bind(1))
	_view.suit_sheet.close.pressed.connect(_hide_dialogs)
	_view.suit_sheet.sure.pressed.connect(_parts_sure)
	_view.suit_sheet.all.pressed.connect(_toggle_all)
	_view.suit_sheet.previous.pressed.connect(_turn_parts.bind(-1))
	_view.suit_sheet.next.pressed.connect(_turn_parts.bind(1))
	_view.bag_sheet.close.pressed.connect(_hide_dialogs)
	_view.bag_sheet.sure.pressed.connect(_parts_sure)
	_view.bag_sheet.all.pressed.connect(_toggle_all)
	for panel: String in ["ConfirmSuit", "ConfirmBag"]:
		var sheet := _view.panel(panel)
		for index in range(CELL_SLOTS):
			sheet.cells[index].hit.pressed.connect(_press_cell.bind(panel, index))
	_connect_cards()
	_reset()


## A grid card buys by its place in the twelve collected slots, a bay card by its place in the
## four. A grid card's tip is the icon's, which is the one node in a card that takes the mouse --
## `ItemLogic` hangs MOUSE_OVER and MOUSE_OUT there because the card's frame is not a control.
func _connect_cards() -> void:
	for index in range(_view.grid.size()):
		var card := _view.grid[index]
		card.buy.pressed.connect(_press_grid_buy.bind(index))
		if card.detail != null:
			card.detail.pressed.connect(_press_grid_detail.bind(index))
		card.icon.mouse_entered.connect(card.show_tip.bind(true))
		card.icon.mouse_exited.connect(card.show_tip.bind(false))
	for index in range(_view.bays.size()):
		var bay := _view.bays[index]
		bay.buy.pressed.connect(_press_bay_buy.bind(index))
		if bay.detail != null:
			bay.detail.pressed.connect(_press_bay_detail.bind(index))


## The port is the whole binding. The window reads no catalog: every string it paints arrives on
## the record itself, and every icon resolves through a resource key.
##
## Every `shop_*_ready` signal carries the success branch only, so a refused purchase, a shelf the
## server would not answer and a request the host never issued all arrive on `command_failed`
## instead; without that line they would all look the same to the player: nothing happens.
func bind(port: RocoEdgeShopPort) -> void:
	if _shop_port == port:
		return
	if _shop_port != null:
		_shop_port.page_ready.disconnect(_on_page_ready)
		_shop_port.profile_ready.disconnect(_on_profile_ready)
		_shop_port.gift_ready.disconnect(_on_gift_ready)
		_shop_port.skins_ready.disconnect(_on_skins_ready)
		_shop_port.spirit_offers_ready.disconnect(_on_spirit_offers_ready)
		_shop_port.purchased.disconnect(_on_purchased)
		_shop_port.http_purchased.disconnect(_on_http_purchased)
		_shop_port.diamond_ready.disconnect(_on_diamond_ready)
		_shop_port.recharge_url_ready.disconnect(_on_charge_url_ready)
		_shop_port.command_failed.disconnect(_on_command_failed)
		_shop_port.detach()
	_shop_port = port
	var assets: RocoEdgeRuntimeHost = port.assets() if port != null else null
	for card in _view.grid:
		card.icon.bind(assets)
	for bay in _view.bays:
		bay.icon.bind(assets)
	for sheet in _view.sheets():
		for cell in sheet.cells:
			cell.icon.bind(assets)
	_view.buy.icon.bind(assets)
	for bay in _view.bays:
		if bay.preview != null:
			# The shop has no catalog of its own: the host answers the bundle by species id, and
			# `null` here keeps a host-less run on the preview's own fixtures.
			bay.preview.bind(assets, null)
	if port != null:
		port.page_ready.connect(_on_page_ready)
		port.profile_ready.connect(_on_profile_ready)
		port.gift_ready.connect(_on_gift_ready)
		port.skins_ready.connect(_on_skins_ready)
		port.spirit_offers_ready.connect(_on_spirit_offers_ready)
		port.purchased.connect(_on_purchased)
		port.http_purchased.connect(_on_http_purchased)
		port.diamond_ready.connect(_on_diamond_ready)
		port.recharge_url_ready.connect(_on_charge_url_ready)
		port.command_failed.connect(_on_command_failed)
	_reset()


func _catalog_port() -> RocoEdgeCatalogPort:
	return _shop_port


func _unbind_port() -> void:
	bind(null)


## Open on the shelf the window opens on -- 特别精选, a CGI shelf -- and read it. The pair is
## requested even when it is already the selected one, because a reopen is a fresh read in the
## client too (`CtlUIItemList.show` always calls `confInit`) -- and `confInit` also puts the layers
## away, so a window closed with a dialog open does not reopen onto a stale question.
func open() -> void:
	visible = true
	_hide_dialogs()
	_request_profile()
	_request_shelf()
	# The header's balance is a read of its own (`check_diamond`), and the client makes it before
	# it draws anything: the profile behind 充值 answers with the same number but is asked for the
	# VIP standing, so a header seeded only from it can stand at 0 until the first purchase or a
	# press of 刷新钻石. This one is quiet -- opening the window is not a place to report a command
	# the host only refused because it was busy.
	_refresh_diamond(true)
	_render()


## Everything the window shows comes off one host, so binding another (or none) drops all of it:
## the shelves, the sheets, the profile and the pending question. A window with no host still
## opens -- the home entry has to reach it -- and simply stays on its empty state.
func _reset() -> void:
	var first := RocoEdgeShopRoutes.categories()[0]
	_kind = first.top
	_tag = first.tag
	_shelf = _current_shelf()
	_grid.clear()
	_bay.clear()
	_gift.clear()
	_skins.clear()
	_spirits.clear()
	_random_names = PackedStringArray()
	_random_page = 0
	_page = 0
	_pages = 1
	_server_now = 0
	_profile = null
	_receipt = -1
	# The link is built out of the session's payment credentials, so it belongs to the host that
	# built it and does not survive one.
	_charge_url = ""
	_asking = Purchase.NONE
	_shelf_queued = false
	for bay in _view.bays:
		bay.clear_preview()
	_hide_dialogs()
	_render()


# --- the shelves ------------------------------------------------------------

## 当前货架。分类是宿主算的（`shop_shelf_of`）——窗口不再自己认 `(kind, tag)` 走哪条腿。
## 鸭子类型的假宿主（只装壳子的那几条检查）没有这份表，按「没有货架」处理，与没宿主同一格；
## 真宿主缺这个方法由 `Tools/audit_host_interfaces.py` 在闸门里抓，不靠这里兜底。
func _current_shelf() -> int:
	if _shop_port == null:
		return SHELF_NONE
	return _shop_port.shelf_of(_kind, _tag)


## This shelf's own leg, picked by the host from the same `(kind, tag)` this window named. The bool
## means what it means everywhere else on the host seam: did it take the request -- `false` is the
## request that never went out, and the host has already warned about the ones that were refused.
func _send_shelf() -> bool:
	return _shop_port.request_shelf(_kind, _tag, _page)


## The VIP standing and the two token balances. It is asked on the way in and again after every
## purchase, because a purchase is what moves the token balances -- the diamond balance is a
## separate read and does not come from here. A request the host would not take has to say so, or
## every token-priced card's line reads as if the player had spent the tokens.
func _request_profile() -> void:
	if not RocoEdgeHostBinding.require_host(_shop_port, self, "_request_profile"):
		return
	if _shop_port.vip_pending():
		return
	if not _shop_port.request_vip_profile():
		_tell(NOT_SENT_NOTE)


## Move to another shelf. A press on the pair that is already showing does nothing at all, which
## is `setBarIndex`'s own early return: the client only re-reads a shelf when the shelf changes.
func _select(kind: int, tag: int) -> void:
	if kind == _kind and tag == _tag:
		return
	_kind = kind
	_tag = tag
	_shelf = _current_shelf()
	_grid.clear()
	_bay.clear()
	_page = 0
	_pages = 1
	_hide_dialogs()
	_render()
	_request_shelf()


func _press_tab(bar: RocoEdgeCatalogBar, index: int) -> void:
	_select(bar.top, int(bar.tags[index]))


## Which highlight the category column lights for a shelf, which is `setChooseBtn`'s table. `-1`
## is a kind-1 tag outside it: the client leaves the previous row lit there, and so does this.
func _category_of(kind: int, tag: int) -> int:
	return RocoEdgeShopRoutes.category_of(kind, tag)


## Which sub-bar the shelf shows, if any. A shelf with no bar of its own leaves the list's
## backdrop bare, which is `setBarVisible`'s default branch.
func _bar_of(kind: int, tag: int) -> String:
	return RocoEdgeShopRoutes.bar_of(kind, tag)


# --- the replies ------------------------------------------------------------

## A socket page. The reply says which shelf it is, so a page that arrives after the player has
## moved on is dropped rather than painted over the shelf they moved to.
func _on_page_ready(page: RocoEdgeOfficialShopPage) -> void:
	if page != null and _is_current_page(page):
		_apply_page(page)
	_flush_shelf()


## Whether a page is the one this window is showing. It is also the test that tells a page that
## arrived after the player moved on from one they are still waiting for.
##
## The page number is part of it. A reply that lands while a *page turn* is queued is a reply for
## the page the player just left, and painting it would also write its number back over the one
## they turned to -- so the re-issued request would ask for the wrong page and the turn would be
## undone on the way in.
func _is_current_page(page: RocoEdgeOfficialShopPage) -> bool:
	return (
		_shelf == SHELF_SOCKET
		and page.kind_index == _kind
		and page.tag_index == _tag
		and page.page_index == _page
	)


func _apply_page(page: RocoEdgeOfficialShopPage) -> void:
	if page.now > 0:
		_server_now = page.now
	_page = page.page_index
	_pages = maxi(1, page.total_pages)
	_grid_local = false
	_bay_local = false
	_grid.assign(page.items)
	_bay.assign(page.suits)

	_render()


func _on_profile_ready(profile: RocoEdgeOfficialShopProfile) -> void:
	if profile == null:
		return
	_profile = profile
	# The header's number is not redrawn from the profile -- its diamond field is not a balance
	# the server fills in -- but the VIP caption and the token-priced lines are.
	_render_topbar()
	# The token balances price the fragment- and crystal-paid cards, so a new profile can change
	# a line under an open stepper.
	_render_buy()


## The two 礼包 shelves arrive in one reply and are told apart by the category on each gift,
## which is the wire's own split rather than a second request.
func _on_gift_ready(gifts: Array[RocoEdgeCatalogGiftCard]) -> void:
	_gift.assign(gifts)
	if _shelf == SHELF_GIFT:
		_grid.assign(_gift_for_tag())
		_grid_local = true
		_page = 0
		_pages = maxi(1, int(ceil(float(_grid.size()) / GRID_SLOTS)))
		_render()
	_flush_shelf()


func _on_skins_ready(skins: Array[RocoEdgeCatalogSkinCard]) -> void:
	_skins.assign(skins)
	if _shelf == SHELF_SKINS:
		_bay.assign(_skins)
		_bay_local = true
		_page = 0
		_pages = maxi(1, int(ceil(float(_bay.size()) / BAY_SLOTS)))
		_render()
	_flush_shelf()


## The catalog is read when the shelf is opened and re-read after a 刷新券, and the client's own
## 刷新 handler does exactly this -- `UIMain.onDataReceived`'s case 6 calls the list's `show`, which
## re-reads the shelf -- so both replies are the same thing here: the shelf as it stands now.
func _on_spirit_offers_ready(offers: Array[RocoEdgeCatalogSpiritOfferCard],
		server_time: int) -> void:
	if server_time > 0:
		_server_now = server_time
	_spirits.assign(offers)
	if _shelf == SHELF_SPIRITS:
		_grid.assign(_spirits)
		_grid_local = true
		_page = 0
		_pages = maxi(1, int(ceil(float(_grid.size()) / GRID_SLOTS)))
		_render()
	_flush_shelf()


## A socket purchase receipt carries what was bought and the balance it left, which is the one
## number on this window that a purchase moves.
func _on_purchased(purchase: RocoEdgeOfficialShopPurchase) -> void:
	if purchase == null:
		return
	_asking = Purchase.NONE
	_receipt = purchase.left_diamond
	_hide_dialogs()
	_render_topbar()
	_request_profile()


## A CGI purchase receipt. The client re-reads the 礼包 shelf after buying one -- its `cmd 1` branch
## does exactly that -- and does not re-read the other two, and it takes the balance off the reply
## rather than asking again.
func _on_http_purchased(purchase: RocoEdgeOfficialShopHttpPurchase) -> void:
	var operation := _asking
	_asking = Purchase.NONE
	if purchase == null:
		return
	if purchase.has_diamond_left:
		_receipt = purchase.diamond_left
	_hide_dialogs()
	_render_topbar()
	_request_profile()
	match operation:
		Purchase.GIFT:
			_request_shelf()
			_tell_receipt(purchase.reward_count)
		Purchase.SKIN:
			# The client's own line for this one, and the only purchase it answers with words
			# rather than with a reward list.
			_tell("成功获取宠物外观！")
		Purchase.SPIRIT, Purchase.NONE:
			_tell_receipt(purchase.reward_count)


## A shop command that failed. The operation is the one this window's own call issued -- the host
## names the request after the command it dispatched -- and every other window's failures arrive on
## the same signal, so the prefix is what tells them apart.
##
## The layers stay where they are: the line the player was reading is still a question they can
## answer again, and the alert outranks every dialog in the scene, so it lands on top either way.
## What is dropped is the latch that names the CGI purchase a receipt belongs to -- there is no
## receipt coming for it.
func _on_command_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if not RocoEdgeRequestOperation.is_shop(operation):
		return
	_asking = Purchase.NONE
	_tell(message)


# --- the shelves -------------------------------------------------------------


## The 礼包 shelves the reply carried, in the order the tag asks for. `giftb` is the featured
## shelf and `gift` the limited one -- the client's own reading of the two lists.
func _gift_for_tag() -> Array[RocoEdgeCatalogGiftCard]:
	var wanted := 0 if _tag == 10 else 1
	var out: Array[RocoEdgeCatalogGiftCard] = []
	for view in _gift:
		if view.category() == wanted:
			out.append(view)
	return out


# --- drawing ----------------------------------------------------------------

## The base walks every phase in the client's order; the drawing itself lives in
## `Scripts/Shop/presenter.gd`. These hooks only hand it the current page and state.
func _categories() -> Array[RocoEdgeCatalogCategory]:
	return RocoEdgeShopRoutes.categories()


func _render_topbar() -> void:
	_presenter.render_topbar(_diamonds(), _vip_level())


func _render_bars() -> void:
	_presenter.render_bars(_bar_of(_kind, _tag), _tag)


func _render_categories() -> void:
	_presenter.render_categories(_category_of(_kind, _tag))


func _grid_family() -> String:
	return RocoEdgeShopRoutes.grid_family(_kind, _tag, _grid.is_empty())


func _bay_family() -> String:
	return RocoEdgeShopRoutes.bay_family(_kind, _tag, _bay.is_empty())


func _grid_visible() -> Array[RocoEdgeCatalogCard]:
	if _grid_local:
		return _slice(_grid, _page, GRID_SLOTS)
	return _grid


func _bay_visible() -> Array[RocoEdgeCatalogCard]:
	# 常驻随机's bay is filled from the page's `items`, not from `suitItems`: the client calls
	# `m_ctlSuit.setData(this.m_currentPageData.items)` on that tag, and the socket page is
	# already the two the bay can hold.
	if _kind == 1 and _tag == 2:
		return _grid
	if _bay_local:
		return _slice(_bay, _page, BAY_SLOTS)
	return _bay


func _slice(whole: Array[RocoEdgeCatalogCard], page: int, stride: int) \
		-> Array[RocoEdgeCatalogCard]:
	var begin := page * stride
	var out: Array[RocoEdgeCatalogCard] = []
	for index in range(begin, mini(begin + stride, whole.size())):
		out.append(whole[index])
	return out


func _render_cards() -> void:
	var family := _grid_family()
	var entries: Array[RocoEdgeCatalogCard] = []
	if family != "":
		entries = _grid_visible()
	_presenter.render_cards(entries, family, _now(), _kind, _tag)


func _render_bays() -> void:
	var family := _bay_family()
	var entries: Array[RocoEdgeCatalogCard] = []
	if family != "":
		entries = _bay_visible()
	_presenter.render_bays(entries, family, _now(), _kind, _tag, _shelf == SHELF_SKINS)


## The arrows are never dimmed. The client's `btnPrePage`/`btnNextPage` only guard the page index:
## a first-page Prev is a live gold arrow that does nothing, not a grey one. Dimming it was our
## own addition, and `set_disabled_state` paints it at 0.65 alpha, which is the off colour in the
## screenshot.
func _render_pager() -> void:
	_presenter.render_pager(_page, _pages, _grid.is_empty(), _bay.is_empty(), _kind)


# --- the player's own numbers -------------------------------------------------

func _is_vip() -> bool:
	return _profile != null and bool(_profile.is_vip())


func _vip_level() -> int:
	return _profile.vip_level() if _profile != null else 0


## The header's number and the ceiling every purchase prices against. It is whatever the newest
## balance-carrying reply said, and zero until one lands -- the same starting point the client's
## `DataProxy.diamondNun` has.
func _diamonds() -> int:
	return _receipt if _receipt >= 0 else 0


func _purchase_balance() -> int:
	return _diamonds()


func _alert_title() -> String:
	return "钻石商城"


# --- buying -----------------------------------------------------------------

func _press_grid_buy(index: int) -> void:
	_buy_entry(_at(_grid_visible(), index % GRID_SLOTS), false)


func _press_bay_buy(index: int) -> void:
	_buy_entry(_at(_bay_visible(), index % BAY_SLOTS), true)


func _buy_entry(view: RocoEdgeCatalogCard, bay: bool) -> void:
	if view == null:
		return
	if view is RocoEdgeCatalogGiftCard:
		_ask_gift(view as RocoEdgeCatalogGiftCard)
	elif bay and view is RocoEdgeCatalogSuitCard:
		# A 套装 bay's card sells a whole suit, so its own 购买 opens the parts sheet rather than
		# the single-item dialog: the client's `btn_buy_suit` and `btn_buy_luxury` both land in
		# `openConfirm` the same way. A bay that is not a suit -- the skin shelf's, or 常驻随机's
		# pet items -- keeps the single-item dialog, which `openConfirm` hands an `Entity` to.
		_show_parts_of(view as RocoEdgeCatalogSuitCard)
	else:
		_show_buy(view)


## The 详情 a skin card offers. The client's `ctlDetail` mounts a pet's combat animation and drives
## it from the layer's own six buttons; this port has no animation pipe into that layer, so the
## button says what it would open rather than opening a layer it cannot fill. Only a bay can carry
## one; a grid card's `Detail` stays unbound when the scene has none, which is every grid card.
func _press_grid_detail(index: int) -> void:
	_show_detail(_at(_grid_visible(), index % GRID_SLOTS))


func _press_bay_detail(index: int) -> void:
	_show_detail(_at(_bay_visible(), index % BAY_SLOTS))


func _show_detail(view: RocoEdgeCatalogCard) -> void:
	var shown_name := view.presentation().name if view != null else ""
	var name := shown_name if shown_name != "" else "该商品"
	_tell("%s的详情要挂一只宠物的战斗动画，本机没有这条资源管道。" % name)


## A 礼包 never reaches ConfirmBuy: its question is its own, because what it sells is the whole
## bag and the quantity is always one. The client lists the bag's contents in that question out of
## its item-name table; this window has no such table, so the count of kinds stands in for them.
func _ask_gift(view: RocoEdgeCatalogGiftCard) -> void:
	var quote := view.quote(_is_vip())
	if not quote.is_quoted():
		_tell(quote.reason())
		return
	var price := quote.amount()
	_ask("是否消耗%d洛克钻购买该礼包，包含%d种道具？" % [price, view.contents()],
		func() -> void: _send_gift(view, price))


func _send_gift(view: RocoEdgeCatalogGiftCard, price: int) -> void:
	var quote := RocoEdgeShopCheckout.gift_quote(view, price, _diamonds(), _is_vip())
	if not quote.blocked.is_empty():
		_tell(quote.blocked)
		return
	if not RocoEdgeHostBinding.require_host(_shop_port, self, "_send_gift"):
		return
	_asking = Purchase.GIFT
	if not _shop_port.buy_gift_bag(view.gift_index()):
		_asking = Purchase.NONE
		_tell(NOT_SENT_NOTE)


func _render_buy() -> void:
	if _buy == null:
		return
	_presenter.render_buy(_buy, _count)


## The buy question and the send. `CtlUIItemList.confirmBuy` asks the balance question first, then
## the VIP one, and only then the price question -- so this does the same, with one difference: the
## client's balance line does not stop the purchase, it only warns, because the two dialogs stack
## there. This window has one alert surface, so a warning that did not stop would be a dialog the
## player dismisses to send an order the server has already refused.
func _buy_sure() -> void:
	if _buy == null:
		return
	var view := _buy
	var count := _count
	var quote := RocoEdgeShopCheckout.card_quote(
		view, count, _profile, _diamonds(), _is_vip())
	if not quote.blocked.is_empty():
		_tell(quote.blocked)
		return
	var send := func() -> void: _send_buy(view, count, quote.cost)
	_ask(quote.question, send)


func _send_buy(view: RocoEdgeCatalogCard, count: int, _cost: int) -> void:
	if view is RocoEdgeCatalogSkinCard:
		if not RocoEdgeHostBinding.require_host(_shop_port, self, "_send_buy"):
			return
		_asking = Purchase.SKIN
		if not _shop_port.buy_skin((view as RocoEdgeCatalogSkinCard).skin_id()):
			_asking = Purchase.NONE
			_tell(NOT_SENT_NOTE)
	elif view is RocoEdgeCatalogSpiritOfferCard:
		if not RocoEdgeHostBinding.require_host(_shop_port, self, "_send_buy"):
			return
		_asking = Purchase.SPIRIT
		if not _shop_port.buy_special_gift((view as RocoEdgeCatalogSpiritOfferCard).offer_index()):
			_asking = Purchase.NONE
			_tell(NOT_SENT_NOTE)
	elif view is RocoEdgeCatalogItemCard:
		var item := view as RocoEdgeCatalogItemCard
		var lines: Array[RocoEdgePurchaseLine] = [
			RocoEdgePurchaseLine.create(item.item_id(), count)]
		_send_items(item.item_type(), lines)
	else:
		push_error("No purchase route for %s" % [view])


## One entry and its count travel together, so the order cannot be sent with the ids and the
## counts holding different numbers of entries.
func _send_items(item_type: int, lines: Array[RocoEdgePurchaseLine]) -> void:
	if not RocoEdgeHostBinding.require_host(_shop_port, self, "_send_items"):
		return
	var admission: RocoEdgeRequestAdmission = _shop_port.buy_lines(item_type, lines)
	if admission == null or not admission.is_accepted():
		_tell_refusal(admission)


# --- the suit and backpack sheets -------------------------------------------

## The second sheet. A suit is sold as its parts and the sheet is one page of eight of them; the
## backpack sheet is the same grid, drawn over the shop's own, and it is the one the 豪华 bay's
## buy lands in. Both collect the same three numbers per cell and both send through the same call.
func _show_parts(view: RocoEdgeCatalogSuitCard, panel: String) -> void:
	_panel = panel
	_buy = view
	_parts.assign(view.parts())
	_chosen.clear()
	_suit_page = 0
	_show_dialog(panel)
	_render_parts()


func _show_parts_of(view: RocoEdgeCatalogSuitCard) -> void:
	if view.parts().is_empty():
		_tell("请先选择商品！")
		return
	if view.parts().size() == 1:
		_show_buy(view.parts()[0])
		return
	_show_parts(view, "ConfirmSuit" if _kind == 2 else "ConfirmBag")


func _render_parts() -> void:
	if _buy == null:
		return
	_presenter.render_parts(_panel, _parts, _chosen, _suit_page)


## Sure. The item type is the first part's -- the client reads `m_items[0].itemType`, not the
## ticked ones' -- and every part is bought one at a time, which is what each line's count says.
func _parts_sure() -> void:
	if _buy == null:
		return
	if _chosen.is_empty():
		_tell("请先选择要购买的物品~")
		return
	var lines: Array[RocoEdgePurchaseLine] = []
	for index in _chosen:
		lines.append(RocoEdgePurchaseLine.create(_parts[index].item_id(), 1))
	_send_sheet(_parts[0].item_type(), lines)


## The sheet's own question, `CtlUIItemList.confirmSuit`: the price is the sum of the ticked parts,
## and unlike the single card's question there is no VIP nag here -- only the balance one, which
## stops the purchase.
func _send_sheet(item_type: int, lines: Array[RocoEdgePurchaseLine]) -> void:
	var quote := RocoEdgeShopCheckout.parts_quote(
		_parts, _chosen, item_type, _vip_level(), _profile, _diamonds())
	if not quote.blocked.is_empty():
		_tell(quote.blocked)
		return
	var send := func() -> void: _send_items(item_type, lines)
	_ask(quote.question, send)


func _turn(step: int) -> void:
	if step < 0 and _page <= 0:
		return
	if step > 0 and _page + 1 >= _pages:
		return
	_page += step
	if _grid_local or _bay_local:
		_render()
		return
	_request_shelf()


# --- the three layers below the list ----------------------------------------

func _press_refresh() -> void:
	_ask("请问是否消耗1张刷新券重新刷新常驻随机宠物列表？", _send_refresh)


func _send_refresh() -> void:
	if not RocoEdgeHostBinding.require_host(_shop_port, self, "_send_refresh"):
		return
	if not _shop_port.refresh_random_spirit_list():
		_tell(NOT_SENT_NOTE)


## 常驻随机说明 is a page of the shop's own with 36 name slots, and its names are the host's table
## (`ShopConfProxy.randomSpirits` in the client). The host keeps it warmed, so this is a read at
## open rather than a round trip: the rules above the names are the layer's own text and stay
## standing, and a table that has not been warmed opens the panel on its empty page.
func _press_random_info() -> void:
	_show_dialog("RandomInfo")
	_random_page = 0
	_random_names = PackedStringArray()
	if _shop_port != null:
		_random_names = _shop_port.random_spirit_names()
	_render_random()


func _turn_random(step: int) -> void:
	_random_page += step
	_render_random()


func _render_random() -> void:
	var pages := RocoEdgeShopRoutes.random_pages(_random_names.size(), _view.random_info.names.size())
	_random_page = clampi(_random_page, 0, pages - 1)
	_presenter.render_random(_random_names, _random_page)


func _press_top(name: String) -> void:
	match name:
		"OpenVip":
			_open_charge(CHARGE_VIP)
		"Recharge":
			_open_charge(CHARGE_DIAMOND)
		"RefreshDiamond":
			_refresh_diamond()


## 刷新钻石, the header's own button. It is the client's `check_diamond?cmd=0` -- a read of its own
## rather than a leg of the hot-sale module -- and it answers with the balance and nothing else, so
## the answer lands where a purchase receipt lands: `_receipt`, which is the newest number this
## window can hold, and the top bar redraws.
func _refresh_diamond(quiet := false) -> void:
	if not RocoEdgeHostBinding.require_host(_shop_port, self, "_refresh_diamond"):
		return
	if _shop_port.diamond_pending():
		return
	if not _shop_port.refresh_diamond() and not quiet:
		_tell(NOT_SENT_NOTE)


## The refreshed balance. Nothing about a shelf changes with it -- no price on this window is a
## function of the player's own diamonds -- so only the button's answer is redrawn.
func _on_diamond_ready(balance: int) -> void:
	_receipt = balance
	_render_topbar()


# --- nodes ------------------------------------------------------------------

## The base's image binding paints what the asset port returns through this hook; the table
## itself is a route, so the presenter and the bind-time pass resolve a card's icon the same way.
func _icon_key(icon_kind: int, icon_id: int) -> RocoEdgeResourceKey:
	return RocoEdgeShopRoutes.icon_key(icon_kind, icon_id)


## The base pages the open sheet without knowing its element type; these two give it the count
## and the one way to drop the list.
func _part_count() -> int:
	return _parts.size()


func _clear_parts() -> void:
	_parts.clear()
