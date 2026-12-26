extends RefCounted
class_name RocoEdgeOfficialShellSceneBindings

## 外壳场景 `Scenes/OfficialShell.tscn` 的节点投影：画布、登录对话框、天梯的两层浮层、
## 常驻窗口与提示条，以及按需挂载窗口的槽位。根脚本只持有这一份引用；这里不创建、
## 不挂载、不重排节点，也不连接信号，`official_shell.gd` 仍负责 connect/disconnect。
##
## 按需窗口（商店、集市、邮件、图鉴、礼包四页）在场景里是 `RocoEdgeViewSlot`。槽位只
## 声明路径与挂载名；页面字段在首次挂载前为 null，`attach_window`/`detach_window` 只做
## 类型化赋值，挂载决策仍属于外壳脚本。

const WindowKind = preload("res://Scripts/Shell/official_shell_window_kind.gd")

var canvas: Control
var auth_dialog: RocoEdgeOfficialAuthDialog
# Scenes/OfficialShell.tscn owns both ladder overlays and authors them last on the
# canvas, which is the pointer priority Godot reads out of child order. Mounting them
# from script instead left the canvas holding a nameless Control whose children the
# overlay's own `@onready` lookups could never find.
var ladder_failure: RocoEdgeLadderFailurePanel
var ladder_notice: RocoEdgeOfficialStorageExchangePanel
var ladder_panels_slot: RocoEdgeViewSlot
var ladder_panels: RocoEdgeOfficialLadderPanels = null
var series_panels_slot: RocoEdgeViewSlot
var series_panels: RocoEdgeOfficialSeriesPanels = null
var versus_menu: RocoEdgeOfficialVersusMenu
var free_pvp_arena: RocoEdgeOfficialFreePvpArena
var free_pvp_invite: RocoEdgeOfficialFreePvpInvite
var free_pvp_waiting: RocoEdgeOfficialFreePvpWaiting
var system_panel_slot: RocoEdgeViewSlot
var system_panel: RocoEdgeOfficialSystemPanel = null
var problem_feedback: RocoEdgeDiagnosticDialog
var updater: RocoEdgeUpdaterPanel
var server_loading: RocoEdgeOfficialServerLoading
var login_conflict: RocoEdgeLoginConflictDialog
var session_notice: RocoEdgeOfficialCommonAlert

## On-demand window slots. The scene authors their paths and mounted names; these
## fields are the only lookup path the shell uses.
var spirit_book_slot: RocoEdgeViewSlot
var mail_slot: RocoEdgeViewSlot
var shop_slot: RocoEdgeViewSlot
var market_slot: RocoEdgeViewSlot
var gift_center_slot: RocoEdgeViewSlot
var gift_daily_login_slot: RocoEdgeViewSlot
var gift_online_time_slot: RocoEdgeViewSlot
var gift_consumption_slot: RocoEdgeViewSlot
var memory_challenge_slot: RocoEdgeViewSlot

## Typed page projections. Null until the matching slot mounts and the shell
## attaches its instance; a slot's `mounted` signal is synchronous, so callers
## never observe a half-attached window.
var spirit_book: RocoEdgeOfficialSpiritBook = null
var mail: RocoEdgeOfficialMail = null
var shop_window: RocoEdgeOfficialShop = null
var market_window: RocoEdgeOfficialMarket = null
var gift_center: RocoEdgeOfficialGiftCenter = null
var gift_daily_login: RocoEdgeOfficialGiftDailyLogin = null
var gift_online_time: RocoEdgeOfficialGiftOnlineTime = null
var gift_consumption: RocoEdgeOfficialGiftConsumption = null
var memory_challenge: RocoEdgeOfficialMemoryChallenge = null

## The 礼包 family in its authored order: leaves first, then the hub. Built from
## whatever is mounted right now, so a close or teardown never walks a freed page.
var gift_leaves: Array[RocoEdgeOfficialWindow] = []
var gifts: Array[RocoEdgeOfficialWindow] = []


static func bind(root: Control) -> RocoEdgeOfficialShellSceneBindings:
	var view := RocoEdgeOfficialShellSceneBindings.new()
	view.canvas = root.get_node("OfficialShellCanvas") as Control
	view.auth_dialog = view.canvas.get_node("OfficialAuthDialog") as RocoEdgeOfficialAuthDialog
	view.ladder_failure = view.canvas.get_node("LadderFailure") as RocoEdgeLadderFailurePanel
	view.ladder_notice = view.canvas.get_node("LadderNotice") as RocoEdgeOfficialStorageExchangePanel
	view.ladder_panels_slot = view.canvas.get_node("LadderPanels") as RocoEdgeViewSlot
	view.series_panels_slot = view.canvas.get_node("SeriesPanels") as RocoEdgeViewSlot
	view.versus_menu = view.canvas.get_node("VersusMenu") as RocoEdgeOfficialVersusMenu
	view.free_pvp_arena = view.canvas.get_node("FreePvpArena") as RocoEdgeOfficialFreePvpArena
	# The invitation is authored on the shell root, above the canvas: the canvas
	# hides with the shell surface, while this modal must still reach bag/storage.
	view.free_pvp_invite = root.get_node("FreePvpInvite") as RocoEdgeOfficialFreePvpInvite
	view.free_pvp_waiting = view.canvas.get_node("FreePvpWaiting") as RocoEdgeOfficialFreePvpWaiting
	view.system_panel_slot = view.canvas.get_node("SystemPanel") as RocoEdgeViewSlot
	view.spirit_book_slot = view.canvas.get_node("SpiritBook") as RocoEdgeViewSlot
	view.mail_slot = view.canvas.get_node("Mail") as RocoEdgeViewSlot
	view.shop_slot = view.canvas.get_node("Shop") as RocoEdgeViewSlot
	view.market_slot = view.canvas.get_node("Market") as RocoEdgeViewSlot
	view.gift_center_slot = view.canvas.get_node("GiftCenter") as RocoEdgeViewSlot
	view.gift_daily_login_slot = view.canvas.get_node("GiftDailyLogin") as RocoEdgeViewSlot
	view.gift_online_time_slot = view.canvas.get_node("GiftOnlineTime") as RocoEdgeViewSlot
	view.gift_consumption_slot = view.canvas.get_node("GiftConsumption") as RocoEdgeViewSlot
	view.memory_challenge_slot = view.canvas.get_node("MemoryChallenge") as RocoEdgeViewSlot
	view.problem_feedback = view.canvas.get_node("ProblemFeedback") as RocoEdgeDiagnosticDialog
	view.updater = view.canvas.get_node("Updater") as RocoEdgeUpdaterPanel
	view.server_loading = view.canvas.get_node("ServerLoading") as RocoEdgeOfficialServerLoading
	view.login_conflict = root.get_node("LoginConflictLayer/LoginConflict") as RocoEdgeLoginConflictDialog
	view.session_notice = view.canvas.get_node("SessionNotice") as RocoEdgeOfficialCommonAlert
	return view


func window_slot(kind: int) -> RocoEdgeViewSlot:
	match kind:
		WindowKind.Kind.SHOP: return shop_slot
		WindowKind.Kind.MARKET: return market_slot
		WindowKind.Kind.MAIL: return mail_slot
		WindowKind.Kind.SPIRIT_BOOK: return spirit_book_slot
		WindowKind.Kind.GIFT_CENTER: return gift_center_slot
		WindowKind.Kind.GIFT_DAILY_LOGIN: return gift_daily_login_slot
		WindowKind.Kind.GIFT_ONLINE_TIME: return gift_online_time_slot
		WindowKind.Kind.GIFT_CONSUMPTION: return gift_consumption_slot
		WindowKind.Kind.MEMORY_CHALLENGE: return memory_challenge_slot
	push_error("Unknown shell window kind: %d" % kind)
	return null


func current_window(kind: int) -> RocoEdgeOfficialWindow:
	match kind:
		WindowKind.Kind.SHOP: return shop_window
		WindowKind.Kind.MARKET: return market_window
		WindowKind.Kind.MAIL: return mail
		WindowKind.Kind.SPIRIT_BOOK: return spirit_book
		WindowKind.Kind.GIFT_CENTER: return gift_center
		WindowKind.Kind.GIFT_DAILY_LOGIN: return gift_daily_login
		WindowKind.Kind.GIFT_ONLINE_TIME: return gift_online_time
		WindowKind.Kind.GIFT_CONSUMPTION: return gift_consumption
		WindowKind.Kind.MEMORY_CHALLENGE: return memory_challenge
	push_error("Unknown shell window kind: %d" % kind)
	return null


func attach_window(kind: int, view: Node) -> RocoEdgeOfficialWindow:
	var page := view as RocoEdgeOfficialWindow
	if page == null:
		push_error("Shell window kind %d mounted a non-window node" % kind)
		return null
	match kind:
		WindowKind.Kind.SHOP: shop_window = view as RocoEdgeOfficialShop
		WindowKind.Kind.MARKET: market_window = view as RocoEdgeOfficialMarket
		WindowKind.Kind.MAIL: mail = view as RocoEdgeOfficialMail
		WindowKind.Kind.SPIRIT_BOOK: spirit_book = view as RocoEdgeOfficialSpiritBook
		WindowKind.Kind.GIFT_CENTER: gift_center = view as RocoEdgeOfficialGiftCenter
		WindowKind.Kind.GIFT_DAILY_LOGIN: gift_daily_login = view as RocoEdgeOfficialGiftDailyLogin
		WindowKind.Kind.GIFT_ONLINE_TIME: gift_online_time = view as RocoEdgeOfficialGiftOnlineTime
		WindowKind.Kind.GIFT_CONSUMPTION: gift_consumption = view as RocoEdgeOfficialGiftConsumption
		WindowKind.Kind.MEMORY_CHALLENGE: memory_challenge = view as RocoEdgeOfficialMemoryChallenge
		_:
			push_error("Unknown shell window kind: %d" % kind)
			return null
	refresh_gift_pages()
	return page


func detach_window(kind: int) -> void:
	match kind:
		WindowKind.Kind.SHOP: shop_window = null
		WindowKind.Kind.MARKET: market_window = null
		WindowKind.Kind.MAIL: mail = null
		WindowKind.Kind.SPIRIT_BOOK: spirit_book = null
		WindowKind.Kind.GIFT_CENTER: gift_center = null
		WindowKind.Kind.GIFT_DAILY_LOGIN: gift_daily_login = null
		WindowKind.Kind.GIFT_ONLINE_TIME: gift_online_time = null
		WindowKind.Kind.GIFT_CONSUMPTION: gift_consumption = null
		WindowKind.Kind.MEMORY_CHALLENGE: memory_challenge = null
		_:
			push_error("Unknown shell window kind: %d" % kind)
			return
	refresh_gift_pages()


func refresh_gift_pages() -> void:
	var leaves: Array[RocoEdgeOfficialWindow] = []
	for kind: int in WindowKind.gift_leaves():
		var page := current_window(kind)
		if page != null and is_instance_valid(page):
			leaves.append(page)
	gift_leaves = leaves
	var family := leaves.duplicate()
	var center := current_window(WindowKind.Kind.GIFT_CENTER)
	if center != null and is_instance_valid(center):
		family.append(center)
	gifts = family
