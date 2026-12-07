extends RocoEdgeOfficialWindow
class_name RocoEdgeOfficialCatalogWindow

## The common layer of the two catalog windows, 钻石商城 and 洛克贝集市.
##
## The two windows draw the same machine: a two-level route, a locally paged shelf, a quantity
## dialog, a parts sheet, a charge link, the same time and price lines, and the same modal rules.
## Copying the shared half into both children let those copies drift (the market's stamp lost the
## mail window's zero guard, the two greys differed only by a meta-key prefix), so the split is
## explicit:
##
## * this file owns the flow and every rule that does not read a record;
## * both windows hand it typed `RocoEdgeCatalogCard`s, so every rule below reads the card's own
##   variant rather than asking the window what shape it happens to hold;
## * each window keeps its renderers and its own typed part array, because a 商城 part is an item
##   and a 集市 part is a component, and neither list may be passed where the other is expected.
##
## A new shared rule goes here, against the view. A new card field goes on the view -- never into a
## second shape of record, and never through a fork of the function.

## The slots both scenes author: the client's own page sizes and the window's paging stride.
const GRID_SLOTS := 6
const BAY_SLOTS := 2
const CELL_SLOTS := 8

## `mc_hotNew`'s seven drawn frames. Frame 8 is the empty one the client stops on for flag 0.
const RIBBON_FRAMES := 7

## Which page the charge layer's one entry button sends the player to, and the cashier's own
## default quantity (`ActivityAPI.navigateToRocoDiamond`).
const CHARGE_VIP := 0
const CHARGE_DIAMOND := 1
const RECHARGE_QUANTITY := 100

## What a link the system would not open leaves behind.
const CHARGE_LINK_NOTE := "无法打开充值页面，请检查系统浏览器设置。"

## The server clock the countdowns count against. Zero until a reply carries one, which is what a
## shelf opened straight onto a CGI leg counts down against -- the client has no fallback at all.
var _server_now := 0

## The open dialogs and the purchase flow they share. The parts themselves stay in the window:
## their element type differs, so the base only asks how many there are and how to drop them.
var _buy: RocoEdgeCatalogCard = null
var _count := 1
var _chosen: Dictionary[int, bool] = {}
var _suit_page := 0
## Which sheet is open -- the shop's two sheets share one grid, the market has only ConfirmSuit.
var _panel := ""
var _alert_action := Callable()

## The charge side, shared by both windows: the kind a press latched and the link the host built
## for it. Neither window draws a charge layer; the link leaves for the system browser directly.
var _charge_type := CHARGE_VIP
var _charge_url := ""

## A shelf request refused because another was in flight. Re-issued when the reply lands, or the
## window sits on an empty shelf until the player presses something again.
var _shelf_queued := false


# --- the template -------------------------------------------------------------
#
# These are the hooks each window fills. They are declared here so the shared rules can call them
# without a second opinion; none of them has a useful default. `bind` is not declared here: each
# window names its own port class, so the seam's types are checked where the window is wired.

## The port the shared requests go out through -- the shelf read and the charge link. Both catalog
## windows hold one; the base needs the recharge corner and the bound-ness, not the window's own
## port class.
func _catalog_port() -> RocoEdgeCatalogPort:
	return null


func _categories() -> Array[RocoEdgeCatalogCategory]:
	return []


func _select(kind: int, tag: int) -> void:
	pass


func _send_shelf() -> bool:
	return false


## The countdown counts against the server's clock wherever a reply carried one, because a machine
## whose clock is off would otherwise expire different cards than the server does.
func _now() -> int:
	if _server_now > 0:
		return _server_now
	return int(Time.get_unix_time_from_system())


func _is_vip() -> bool:
	return false


func _alert_title() -> String:
	return ""


func _icon_key(icon_kind: int, icon_id: int) -> RocoEdgeResourceKey:
	return null


func _purchase_balance() -> int:
	return 0


## The window's own parts list, as a count: the base pages and toggles it without knowing whether
## a part is an item card or a market component card.
func _part_count() -> int:
	return 0


## Drop the window's parts when the flow resets. The base cannot clear them itself for the same
## typed-array reason it cannot hold them.
func _clear_parts() -> void:
	pass


# The render phases. The shared `_render` walks them in the client's draw order; each window
# writes only the phases it draws differently.
func _render_topbar() -> void:
	pass


func _render_bars() -> void:
	pass


func _render_categories() -> void:
	pass


func _render_cards() -> void:
	pass


func _render_bays() -> void:
	pass


func _render_pager() -> void:
	pass


func _render_buy() -> void:
	pass


func _render_parts() -> void:
	pass


func _render() -> void:
	_render_topbar()
	_render_bars()
	_render_categories()
	_render_cards()
	_render_bays()
	_render_pager()


## The hook each window fills to drop its own port, because `bind` is declared on the window and
## typed to its port class, not here.
func _unbind_port() -> void:
	pass


func _exit_tree() -> void:
	_unbind_port()


# --- slots --------------------------------------------------------------------

func _at(entries: Array[RocoEdgeCatalogCard],
		index: int) -> RocoEdgeCatalogCard:
	return null if index >= entries.size() else entries[index]


func _label(path: String, text: String) -> void:
	RocoEdgeOfficialNodes.set_label(self, path, text)


## The arcade's modal ownership: a layer that covers the window has to answer the pointer across
## it, or hovering the dialog also lights the card underneath. The roster is the scene's own
## children rather than a list here -- adding a layer used to mean editing the presenter, the test
## and the generator, and the three copies disagreed.
func _close_layers() -> void:
	var dialogs := get_node_or_null("Window/Dialogs")
	if dialogs == null:
		push_warning("%s has no Window/Dialogs" % [get_path()])
		return
	for layer in dialogs.get_children():
		if layer is CanvasItem:
			layer.visible = false


## The purchase state the dialogs were carrying. Kept apart from `_close_layers`: closing the
## informational 常驻随机说明 must not clear the card a purchase was asking about.
func _reset_flow() -> void:
	_alert_action = Callable()
	_buy = null
	_clear_parts()
	_chosen.clear()
	_panel = ""


func _hide_dialogs() -> void:
	_close_layers()
	var alert := $Confirm as RocoEdgeOfficialCommonAlert
	if alert != null:
		alert.close()
	_reset_flow()


func _show_dialog(name: String) -> void:
	_set_visible("Window/Dialogs/%s" % name, true)


# --- the shelves --------------------------------------------------------------

func _request_shelf() -> void:
	if not RocoEdgeHostBinding.require_host(_catalog_port(), self, "_request_shelf"):
		return
	_shelf_queued = not _send_shelf()


func _flush_shelf() -> void:
	if not _shelf_queued:
		return
	_shelf_queued = false
	_request_shelf()


func _press_category(index: int) -> void:
	var entry := _categories()[index]
	_select(entry.top, entry.tag)


# --- price -------------------------------------------------------------------

## The ceiling the stepper may reach, or the reason it has none. A card without a pricing rule is
## not silently one: the stepper says what is missing instead of moving.
func _count_ceiling() -> RocoEdgeCatalogBuyLimit:
	if _buy == null:
		return RocoEdgeCatalogBuyLimit.unavailable()
	return _buy.max_buy_count(_is_vip(), _purchase_balance())


# --- icons --------------------------------------------------------------------

func _load_icon(slot_index: int, icons: Array[RocoEdgeOfficialRemoteImage],
		view: RocoEdgeCatalogCard) -> void:
	_load_icon_into(icons[slot_index], view)


func _load_icon_into(icon: RocoEdgeOfficialRemoteImage, view: RocoEdgeCatalogCard) -> void:
	icon.visible = true
	var shown := view.presentation()
	var key := _icon_key(shown.icon_kind, shown.icon_id)
	if key == null:
		icon.show_placeholder()
		return
	icon.load_key(key)


# --- the quantity dialog and the parts sheet ----------------------------------

func _show_buy(view: RocoEdgeCatalogCard) -> void:
	var quote := view.quote(_is_vip())
	if not quote.is_quoted():
		_tell(quote.reason())
		return
	_buy = view
	_count = 1
	_show_dialog("ConfirmBuy")
	_render_buy()


func _step_count(step: int) -> void:
	if _buy == null:
		return
	var ceiling := _count_ceiling()
	if not ceiling.is_available():
		_tell(ceiling.reason())
		return
	_count = clampi(mini(ceiling.amount(), _count + step), 1, 999)
	_render_buy()


func _press_cell(panel: String, index: int) -> void:
	if _panel != panel or _buy == null:
		return
	var absolute := _suit_page * CELL_SLOTS + index
	if absolute >= _part_count():
		return
	if _chosen.has(absolute):
		_chosen.erase(absolute)
	else:
		_chosen[absolute] = true
	_render_parts()


func _toggle_all() -> void:
	if _buy == null:
		return
	for index in range(_part_count()):
		_chosen[index] = true
	_render_parts()


func _turn_parts(step: int) -> void:
	if _buy == null or _part_count() <= CELL_SLOTS:
		return
	var pages := int(ceil(float(_part_count()) / CELL_SLOTS))
	_suit_page = clampi(_suit_page + step, 0, pages - 1)
	_render_parts()


# --- alerts -------------------------------------------------------------------

func _ask(message: String, action := Callable()) -> void:
	_alert_action = action
	var alert := $Confirm as RocoEdgeOfficialCommonAlert
	if alert != null:
		alert.open_message(_alert_title(), message, action.is_valid())


func _tell(message: String) -> void:
	_ask(message)


## A purchase the host did not take. `null` is the host-less base port; a typed
## decision carries the host's own wording, so the player learns which gate closed.
func _tell_refusal(admission: RocoEdgeRequestAdmission) -> void:
	_tell(admission.refusal_text() if admission != null else NOT_SENT_NOTE)


func _on_alert_confirmed() -> void:
	var action := _alert_action
	_alert_action = Callable()
	# The question is answered by the time this runs -- the alert closes itself before it emits --
	# so a refusal inside the action opens its own line rather than rewriting this one.
	if action.is_valid():
		action.call()


func _on_alert_cancelled() -> void:
	_alert_action = Callable()


func _tell_receipt(reward_count: int) -> void:
	if reward_count > 0:
		_tell("购买成功！获得%d件道具。" % reward_count)


# --- the charge link ----------------------------------------------------------

func _open_charge(kind: int) -> void:
	_charge_type = kind
	_request_charge_url()


func _request_charge_url() -> void:
	var port := _catalog_port()
	if not RocoEdgeHostBinding.require_host(port, self, "_request_charge_url"):
		return
	if port.recharge_pending():
		return
	var submitted := false
	if _charge_type == CHARGE_DIAMOND:
		submitted = port.recharge_url(RECHARGE_QUANTITY)
	else:
		submitted = port.vip_recharge_url()
	if not submitted:
		_tell(NOT_SENT_NOTE)


func _on_charge_url_ready(url: String) -> void:
	_charge_url = url
	if not visible:
		return
	_open_charge_url()


func _open_charge_url() -> void:
	var failure := OS.shell_open(_charge_url)
	if failure != OK:
		push_error("Cannot open charge page %s: %s" % [_charge_url, error_string(failure)])
		_tell(CHARGE_LINK_NOTE)
