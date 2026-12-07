extends RefCounted
class_name RocoEdgeGiftDailyLoginPresenter


## The 每日登录礼包 drawing layer: the constructor's own picture, and the board a read paints
## over it. It reads no host, sends no request and keeps no state; the window hands it the board
## `RocoEdgeGiftDailyLoginRecords` built off the reply.

const NEXT_PREFIX := "距离下期重置还有"
const NEXT_SUFFIX := "天"
## `dayType == 1` is the only value that puts the 节假日 panel away; the comparison is the
## client's own polarity and not a holiday test.
const HOLIDAY_DAY_TYPE := 1

var _view: RocoEdgeGiftDailyLoginSceneBindings


func _init(view: RocoEdgeGiftDailyLoginSceneBindings) -> void:
	_view = view


## The client's own constructor, line for line, plus the three nodes the first reply would have
## hidden anyway. The window here is visible before that reply lands, so leaving those three to
## the reply would put two dead buttons and a dead tip on screen for as long as the read takes.
func reset() -> void:
	_view.reward.visible = false
	# The two flags are put away like the tips and nothing here raises them again -- what the
	# client shows them for is a state this port does not paint.
	_view.flag.visible = false
	_view.qq_flag.visible = false
	_view.holiday.visible = false
	# `txtLast` is cleared by the constructor; `txtNext` is not, so the author's own sentence
	# stands until a reply replaces it.
	_view.day.text = ""
	_view.show_frame(_view.sign, RocoEdgeGiftDailyLoginSceneBindings.SIGN_IDLE)
	_view.show_frame(_view.qq, RocoEdgeGiftDailyLoginSceneBindings.QQ_GOTO)
	for slot in _view.slots:
		slot.plate.visible = true
		_view.show_frame(slot.plate, RocoEdgeGiftDailyLoginSceneBindings.GET_CLAIMED)
		_view.retip(slot.tip, "")
	_view.retip(_view.today_tip, "")
	_view.tips.visible = false
	for link in _view.links:
		link.visible = false


## The client's `updatePage` and its two reply loops, in that order. Everything here is one
## field of the read: the sign frame and the holiday panel are the first, the two labels the
## next, and the three slots and their hovers the last.
func render(board: RocoEdgeGiftDailyLoginRecords.Board) -> void:
	if board.answered:
		_view.show_frame(_view.sign, RocoEdgeGiftDailyLoginSceneBindings.SIGN_DONE
			if board.today_claimed else RocoEdgeGiftDailyLoginSceneBindings.SIGN_READY)
		_view.holiday.visible = board.day_type != HOLIDAY_DAY_TYPE
		_view.day.text = "%d天" % board.days
		_view.next.text = NEXT_PREFIX + str(board.next_days) + NEXT_SUFFIX
		_view.retip(_view.today_tip, "共%d件道具" % board.today_count)
	# Every write here sits behind the client's `hasOwnProperty("ctlTip_" + k)`, so a reply that
	# carries more rows than the window has plates leaves the surplus alone -- and so does this,
	# which is why the walk is over the plates and not over the rows. A plate with no row behind
	# it keeps whatever the constructor left it on.
	for index in mini(board.rows.size(), _view.slots.size()):
		var row := board.rows[index]
		_show_slot(_view.slots[index], row)
		_view.retip(_view.slots[index].tip,
			"第%d天：\n共%d件道具" % [row.required_days, row.reward_count])


## One 累计登录 slot: claimed, claimable, or not reached. The middle one is the frame that
## draws `btnGet`, so whether the plate is pressable and whether it says so are one fact.
##
## The day the hover prints is the row's own `required_days` and not the client's `[7,14,21][k]`
## lookup -- that table is the three tiers this board happens to run on, and the reply already
## carries the number beside the row it belongs to.
func _show_slot(slot: RocoEdgeGiftDailyLoginSceneBindings.Slot,
		row: RocoEdgeGiftDailyLoginRecords.Row) -> void:
	slot.plate.visible = true
	if row.claimed:
		_view.show_frame(slot.plate, RocoEdgeGiftDailyLoginSceneBindings.GET_CLAIMED)
	elif row.claimable:
		_view.show_frame(slot.plate, RocoEdgeGiftDailyLoginSceneBindings.GET_CLAIMABLE)
	else:
		slot.plate.visible = false


func show_reward() -> void:
	_view.reward.visible = true


func hide_reward() -> void:
	_view.reward.visible = false
