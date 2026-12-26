extends RocoEdgeOfficialWindow
class_name RocoEdgeOfficialGiftDailyLogin

## The 每日登录礼包: `ui1799.swf`'s sign-in plate, its three 累计登录 milestones, and the 八格 VIP 周礼
## page behind `btnGiftWeek`.
##
## One read and two claims. The read is the ADF leg `0x032696` (`206486`), whose `QueryInfoRsp` is
## where the two day counts, the three milestone states and the holiday flag all come from. The claims
## are the client's `signState` button and the three `getState_<n>` buttons, and those two send the ADF
## `CMD_GETGIFT` -- a command this tree does not model. The CGI `day_login` legs reach the same state
## and are what the H5 client uses, so the port takes those; what it keeps from the ADF path is the
## shape *around* the call, which is what the player sees. Both of the client's own claim branches end
## by reading the board again and this port keeps that read, but not the one thing it was told apart
## for: the client shuts its own window when the reply says there is nothing left to take and the 时报
## is not what opened it, and neither half of that test survives here. RocoEdge has no 时报 -- the
## 礼包中心 is the only way in and every way in is a deliberate press -- and a window that closes itself
## takes the hub down with it, because `dismissed` runs the shell's `_close_gifts` and that closes all
## four. An empty board paints its empty state and stays.
##
## The client threads its reply identity through one mutable `static var Config.CGI`, which it rewrites
## mid-flight and then branches on *the value it holds when a reply lands* rather than on the request
## that reply answers. It has to: `CMD_GETGIFT` is literally `0`, so an ADF claim reply and a CGI
## `cmd 0` reply arrive with the same number, and the string it last wrote is the only thing telling
## them apart. This port has no such variable -- every leg is named where it is asked for and the host
## reports a failure under the name of the command it dispatched -- so a reply's identity here is the
## signal it arrives on.
##
## What the client has no way around is the *platform*: `ActivityAPI.platformValue`
## (`ExternalInterface.call("get_platfrom_src")`, which is `-1` off a browser) picks the read's `type`,
## picks which of `qqGameBtn`'s two frames is up, and decides whether the QQ 游戏大厅 leg
## (`qq_game_hall_gift`) is the one to send. RocoEdge is not a browser and has no such value, so this
## window opens on `CHANNEL_OFFICIAL` and reads that one row. Four things follow, and all four are
## still drawn. `mcFlag` and `qqGiftFlg` are lit only by the `vip_tab_state` reply, a CGI `cmd 0` whose
## two fields are not modelled here and which is therefore never asked for. `qqGameBtn` stays on the
## frame whose button wants to launch the QQ 游戏大厅. And the weekly gift is unreachable from three
## sides at once: it is sent only under `m_vipRewardFlag == 0`, that flag is assigned only from
## `vip_tab_state`'s `stat[0]`, and the one branch that writes it otherwise writes 2.
##
## Two smaller things. The hovers the reply fills in list the item names the client looks up in its own
## four tables; this tree has no name for a gift item, so the count stands in for the list, exactly as
## it does on the 消费礼包's receipt. And `txtNext` is written with `htmlText` on the client, which
## paints the number orange inside a blue sentence -- a `Label` holds one colour, so the sentence is
## written plain and the emphasis is left out.
##
## Three nodes are dead here and are hidden rather than wired. `showTips` and its `btnChooseNoShow`
## are hidden by the client on every reply that arrives, in the same handler that first makes the
## window visible, so no player of the client ever sees them; `btnLinkOfficial` and `btnLinkUpdate` are
## the same, and the only method that would light them back up (`updataUI`) reads seven node names that
## are not in this file and has no caller. `cnt` is an empty clip the art declares and the ActionScript
## never touches. `btnNext`/`btnLast` and the `btnGoto_<n>`/`btnAct_<n>` pairs are in neither.
##
## The scene is projected by `RocoEdgeGiftDailyLoginSceneBindings`, the replies are modelled by
## `RocoEdgeGiftDailyLoginRecords`, and the drawing is `RocoEdgeGiftDailyLoginPresenter`. What stays
## here is the host seam: the read, the two claims and the alert.

## The alert's title. The client has none: what it opens here is the shell's reward list, whose box
## carries only the lines.
const TITLE := "每日登录礼包"
## What the alert says when a reply's day kind is unknown.
const INVALID_BOARD_NOTE := "每日登录礼包数据无效，请重新打开窗口。"

## The distribution this window reads. `RocoEdgeGiftDailyLogin::CHANNEL_OFFICIAL`, spelled as the
## number the host takes -- see the header for why it is not derived from a platform value.
const CHANNEL := 0

var _view: RocoEdgeGiftDailyLoginSceneBindings
var _presenter: RocoEdgeGiftDailyLoginPresenter
## Everything the last read said, and the flag that says whether one has landed at all.
var _board := RocoEdgeGiftDailyLoginRecords.Board.new()
var _port: RocoEdgeGiftPort = null


func _ready() -> void:
	_view = RocoEdgeGiftDailyLoginSceneBindings.bind(self)
	_presenter = RocoEdgeGiftDailyLoginPresenter.new(_view)
	if _view.close != null:
		_view.close.pressed.connect(_dismiss)
	if _view.week != null:
		_view.week.pressed.connect(_show_reward)
	if _view.week_close != null:
		_view.week_close.pressed.connect(_hide_reward)
	if _view.sign_claim != null:
		_view.sign_claim.pressed.connect(_press_sign)
	for index in range(_view.slots.size()):
		var claim := _view.slots[index].claim
		if claim != null:
			claim.pressed.connect(_press_get.bind(index))
	if _view.qq_client != null:
		_view.qq_client.pressed.connect(_press_qq_client)


## The port carries the whole window: every number arrives on a reply, so there is nothing to read
## from a catalogue and nothing to keep between hosts.
func bind(port: RocoEdgeGiftPort) -> void:
	if _port == port:
		return
	if _port != null:
		_port.gift_daily_login_ready.disconnect(_on_status)
		# Today's gift and a milestone are two claims with two receipts, and the second one names the
		# slot it paid. Both end the same way here, but they are not one signal on the port.
		_port.gift_daily_login_claimed.disconnect(_on_daily_claimed)
		_port.gift_cumulative_reward_claimed.disconnect(_on_cumulative_claimed)
		# Every gift command reports its failure here rather than through a signal of its own. See
		# `_on_command_failed`, which is the client's whole failure handling.
		_port.session_command_failed.disconnect(_on_command_failed)
		_port.detach()
	_port = port
	if _port != null:
		_port.gift_daily_login_ready.connect(_on_status)
		_port.gift_daily_login_claimed.connect(_on_daily_claimed)
		_port.gift_cumulative_reward_claimed.connect(_on_cumulative_claimed)
		_port.session_command_failed.connect(_on_command_failed)
	_reset()


## The hidden 说明、奖励、节日与平台角标 surfaces. The shell reveals them
## off-screen during an idle warm so the first press inside this window does
## not start a second artwork stream.
func warm_surfaces() -> Array[CanvasItem]:
	return [_view.tips, _view.reward, _view.holiday, _view.flag, _view.qq_flag]


## Open on the state the art was drawn in and read the board. The client does the same pair on the way
## in -- its constructor stops every plate and then `updateInfo` asks -- so a reopen after a failed
## read shows the unanswered picture rather than the last one it managed to paint.
func open() -> void:
	visible = true
	($Confirm as RocoEdgeOfficialCommonAlert).close()
	_reset()
	_request()


func back() -> bool:
	if super.back():
		return true
	if _view != null and _view.reward != null and _view.reward.visible:
		_hide_reward()
		return true
	return false


## The client's own constructor, line for line. The presenter owns the picture; this window only
## drops the board it was painting.
func _reset() -> void:
	_board = RocoEdgeGiftDailyLoginRecords.Board.new()
	_presenter.reset()


## Read the board. The client tells its two callers apart with `myParam` and spends the difference on
## the auto-close rule; with that rule gone the two are one read, so there is one caller here.
func _request() -> void:
	if RocoEdgeHostBinding.require_host(_port, self, "_request"):
		if _port.gift_daily_login_pending():
			return
		if not _port.gift_request_daily_login(CHANNEL):
			_tell(NOT_SENT_NOTE)


func _render() -> void:
	_presenter.render(_board)


## The host payload is duck-typed by the checks, which model it as RefCounted.
func _on_status(status: RefCounted) -> void:
	if status == null:
		return
	var holiday: bool
	var day_kind := int(status.day_kind())
	match day_kind:
		RocoEdgeGiftDailyLogin.DAY_ORDINARY:
			holiday = false
		RocoEdgeGiftDailyLogin.DAY_HOLIDAY:
			holiday = true
		_:
			push_warning("Daily login gift rejected unknown day kind %d" % day_kind)
			_tell(INVALID_BOARD_NOTE)
			return
	_board = RocoEdgeGiftDailyLoginRecords.Board.from_reply(status, holiday)
	_render()


## A claim's receipt. The client's reward list is a shell page hook (`showCgiXmlRewardList`) and
## RocoEdge has no reward page, so the count stands in for the lines -- and a claim that handed over
## nothing says nothing rather than announcing an empty haul.
##
## The read that follows is the one the ADF branch sends, and it goes out at once rather than behind
## the receipt: the client's own branch reads the board and *then* opens the list. A claim that handed
## over nothing still spent the slot, so the read happens either way.
func _on_daily_claimed(claim: RefCounted) -> void:
	_announce_claim(int(claim.reward_count()))


func _on_cumulative_claimed(claim: RefCounted) -> void:
	_announce_claim(int(claim.reward_count()))


func _announce_claim(count: int) -> void:
	if count > 0:
		_tell("领取成功！获得%d件道具。" % count)
	_request()


## A gift command that failed. The sentence the player reads comes from the framework's shared error
## alert, which is on here because `ActivityCommonLogicUIBase.send` declares `useCommonErrorAert` as
## `true` and this window never overrides it -- leaving the argument off is not the same as turning it
## off. What the client's own handler does with a failed *read* is `close()`, and this port does not
## follow it there: the client's alert belongs to the shell and outlives the window, while this one is
## the window's own child, so closing would take the explanation away with it. The window stays and
## says why there is no board on it.
func _on_command_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if not RocoEdgeRequestOperation.is_daily_login(operation):
		return
	_tell(message)


## `btnSign`, which lives on `signState`'s first frame -- the one the read only publishes when today's
## gift is still there. The client asks nothing before it sends, and the guard here is the host's own
## in-flight latch: four legs of this window share it, so a second press during a claim is dropped the
## same way the client's own single-flight request drops one.
func _press_sign() -> void:
	if not RocoEdgeHostBinding.require_host(_port, self, "_press_sign"):
		return
	if _port.gift_daily_login_pending():
		return
	var admission: RocoEdgeRequestAdmission = _port.gift_claim_daily_login()
	if admission == null or not admission.is_accepted():
		_tell(admission.refusal_text() if admission != null else NOT_SENT_NOTE)


## `btnGet`, one per slot. The client reads the slot off the button's *parent* name -- `obj.parent.name
## .split("_")[1]`, which is the `getState_<n>` the button sits in -- and this one was connected with
## the same number. What it sends is the row's own `reward_index` rather than the slot, because that
## is the number the receipt comes back naming and the two are the same only as long as the server
## numbers its rows from zero and without gaps.
func _press_get(index: int) -> void:
	if index >= _board.rows.size():
		return
	if not RocoEdgeHostBinding.require_host(_port, self, "_press_get"):
		return
	if _port.gift_daily_login_pending():
		return
	var admission: RocoEdgeRequestAdmission = _port.gift_claim_cumulative_reward(
		CHANNEL, _board.rows[index].reward_index)
	if admission == null or not admission.is_accepted():
		_tell(admission.refusal_text() if admission != null else NOT_SENT_NOTE)


func _show_reward() -> void:
	_presenter.show_reward()


func _hide_reward() -> void:
	_presenter.hide_reward()


## `btnGotoQQClient`. The client hands this to `ClientAppLauncher.openAppWithDetection("qqgame")`,
## which probes for the QQ 游戏大厅 through a browser protocol and falls back to its web page. Neither
## is reachable from an embedded engine, so the button says so instead of doing nothing.
func _press_qq_client() -> void:
	_tell(RocoEdgeGiftDailyLoginSceneBindings.QQ_NOTE)


## Raise one line. Every line this window has is something to read -- it asks no questions, and the
## one button that would have had a second half is the claim, whose follow-up read goes out with the
## receipt rather than behind it.
func _tell(message: String) -> void:
	($Confirm as RocoEdgeOfficialCommonAlert).open_message(TITLE, message, false)


func _exit_tree() -> void:
	bind(null)
