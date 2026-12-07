extends RefCounted
class_name RocoEdgeGiftDailyLoginSceneBindings


## The 每日登录礼包 scene, projected into one record. Every node comes from
## `OfficialGiftDailyLogin.tscn`; this module collects references at the authored paths, joins
## nothing and creates nothing. The four hovers the scene draws as plain ink are armed here
## because a plate left on `MOUSE_FILTER_IGNORE` is a tooltip that never opens.
##
## Where the scene keeps the board. Two resource classes deep, and the projection reads the
## symbol the author drew: `UIResMain` declares one child, `ctlFull`, and `UIResFull` is what
## hangs under it.
const ROOT := "Window/UIResMain/ctlFull"

## `signState`'s three frames. The constructor stops it on the middle one -- the plate before
## anything is known -- and only a reply moves it to the frame that draws the button or the
## frame that draws the 已签到 stamp.
const SIGN := ROOT + "/signState"
const SIGN_READY := 1
const SIGN_IDLE := 2
const SIGN_DONE := 3

## The three 累计登录 slots, one plate each. Frame 1 holds the claim button and frame 2 the
## 已获得 stamp; a slot the player has not reached yet is hidden outright -- the client's own
## `visible = false`, which is the one branch of the three that is not a frame.
const GET := ROOT + "/getState_%d"
const SLOTS := 3
const GET_CLAIMABLE := 1
const GET_CLAIMED := 2

## The two labels the read writes. `txtNext` is not touched by the constructor, so an unanswered
## window still shows the sentence the author drew.
const DAY := ROOT + "/txtLast"
const NEXT := ROOT + "/txtNext"

## The 节假日 panel. It is hidden at construction and the read shows it for everything except
## `dayType == 1`.
const HOLIDAY := ROOT + "/holidayTips"

## `ctlReward`, the 八格 VIP 周礼 page `btnGiftWeek` opens. Every plate in it is a hotspot and
## its text is one of `VIP_REWARD`, fixed at construction -- nothing on this page comes off a
## reply.
const REWARD := ROOT + "/ctlReward"
const REWARD_TIP := REWARD + "/ctlTip_%d"
## The client's own `VIP_REWARD`, verbatim. `20W经验果x4` really is spelled with a capital W.
const VIP_REWARD := [
	"15000洛克贝",
	"20W经验果x4",
	"游戏币x4",
	"精力之果x5",
	"礼遇契约x1",
	"国王球x3",
	"魔力果x2",
	"速度之果x5",
]

## The two hovers the read fills in. `ctlTip` sits over the sign-in plate and `ctlTip_<n>` over
## each slot -- the same names, one level up from the clips they describe.
const TODAY_TIP := ROOT + "/ctlTip"
const SLOT_TIP := ROOT + "/ctlTip_%d"

## The QQ 游戏大厅 hover, whose text is fixed at construction like the VIP page's.
const RW_TIP := ROOT + "/rwTip"
const RW_TEXT := "远古精灵秘药*1\n礼遇契约*1"

## The two plates the client hides on every reply, and the two buttons it hides with them.
const TIPS := ROOT + "/showTips"
const LINKS := [ROOT + "/btnLinkOfficial", ROOT + "/btnLinkUpdate"]

## `qqGameBtn`. Frame 1 wants to launch the QQ 游戏大厅 and frame 2 claims its gift; the port
## can do neither, and only frame 1 is ever up here. `QQ_NOTE` is what the drawn button says
## instead of silently doing nothing.
const QQ := ROOT + "/qqGameBtn"
const QQ_GOTO := 1
const QQ_NOTE := "这一步要在 QQ 游戏大厅里完成，RocoEdge 里没有这个入口。"

## The two flags only the platform branch lights. Kept as slots so a reset can put them back.
const FLAG := ROOT + "/mcFlag"
const QQ_FLAG := ROOT + "/qqGiftFlg"

## One 累计登录 milestone: its plate, the claim button on the plate's claimable frame, and the
## hover over both. They are one slot rather than three arrays aligned by index -- a missing
## node then reads as a missing node on that slot, not as a shorter array every caller has to
## remember to index in step.
class Slot:
	var plate: Control
	var claim: BaseButton
	var tip: Control


var close: BaseButton
var week: BaseButton
var week_close: BaseButton
var sign_claim: BaseButton
var qq_client: BaseButton

var sign: Control
var holiday: CanvasItem
var reward: CanvasItem
var qq: Control
var slots: Array[Slot] = []
var today_tip: Control
var day: Label
var next: Label
var flag: CanvasItem
var qq_flag: CanvasItem
var tips: CanvasItem
var links: Array[CanvasItem] = []

var _root: Control


static func bind(root: Control) -> RocoEdgeGiftDailyLoginSceneBindings:
	var view := RocoEdgeGiftDailyLoginSceneBindings.new()
	view._root = root
	view.close = root.get_node_or_null(ROOT + "/btnClose") as BaseButton
	view.week = root.get_node_or_null(ROOT + "/btnGiftWeek") as BaseButton
	view.week_close = root.get_node_or_null(REWARD + "/btnCloseReward") as BaseButton
	view.sign_claim = root.get_node_or_null(
		"%s/Frame%d/btnSign" % [SIGN, SIGN_READY]) as BaseButton
	view.qq_client = root.get_node_or_null(
		"%s/Frame%d/btnGotoQQClient" % [QQ, QQ_GOTO]) as BaseButton
	view.sign = root.get_node_or_null(SIGN) as Control
	view.holiday = root.get_node_or_null(HOLIDAY) as CanvasItem
	view.reward = root.get_node_or_null(REWARD) as CanvasItem
	view.qq = root.get_node_or_null(QQ) as Control
	view.day = root.get_node_or_null(DAY) as Label
	view.next = root.get_node_or_null(NEXT) as Label
	view.flag = root.get_node_or_null(FLAG) as CanvasItem
	view.qq_flag = root.get_node_or_null(QQ_FLAG) as CanvasItem
	view.tips = root.get_node_or_null(TIPS) as CanvasItem
	for index in range(SLOTS):
		var slot := Slot.new()
		slot.plate = root.get_node_or_null(GET % index) as Control
		slot.claim = root.get_node_or_null(
			"%s/Frame%d/btnGet" % [GET % index, GET_CLAIMABLE]) as BaseButton
		slot.tip = RocoEdgeOfficialNodes.arm_tip(root, SLOT_TIP % index, "")
		view.slots.append(slot)
	for path: String in LINKS:
		var link := root.get_node_or_null(path) as CanvasItem
		if link != null:
			view.links.append(link)
	view.today_tip = RocoEdgeOfficialNodes.arm_tip(root, TODAY_TIP, "")
	RocoEdgeOfficialNodes.arm_tip(root, RW_TIP, RW_TEXT)
	for index in range(VIP_REWARD.size()):
		RocoEdgeOfficialNodes.arm_tip(root, REWARD_TIP % index, str(VIP_REWARD[index]))
	return view


func show_frame(plate: Control, frame: int) -> void:
	RocoEdgeOfficialNodes.show_frame(_root, plate, frame)


func retip(hotspot: Control, text: String) -> void:
	RocoEdgeOfficialNodes.set_tip(_root, hotspot, text)
