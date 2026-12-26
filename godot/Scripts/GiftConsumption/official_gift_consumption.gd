extends RocoEdgeOfficialWindow
class_name RocoEdgeOfficialGiftConsumption

## The 消费礼包: `ui1475.swf`'s four milestone columns, the ladder they stand on, and the diamonds
## that got them there.
##
## Every number this window draws is one field of one reply. `consumption_gift?cmd=0` answers with a
## state per column and with what has been spent; the claim -- `cmd=1&id=<column>` -- answers with
## the same board again, already refreshed, which is why a claim repaints from its own receipt rather
## than asking for the status a second time.
##
## The columns and the ladder are two readings of that one row. `button[i]` projects to a typed
## tier state, and `GiftConsumption/scene_bindings.gd` owns the one table from that state to a
## column's frame, greying and reached flag; the ladder's frame is one past the columns that have
## been *reached* -- claimed or merely claimable -- which is the client's own count and not a count
## of claims. See `_show_ladder`.
##
## There is no timer and no second leg: the window reads once on the way in and once per claim. The
## client does the same, and nothing in the picture moves except under the player's own hand.
##
## The one thing this port cannot carry over is the 累计VIP half. `ui1475.swf` draws a VIP row -- four
## nameless clips and a nameless button at the root's depth 441 and up -- but the client's own
## handler reaches it by an instance name (`btnVipGet`) that occurs nowhere in the file, and the
## arithmetic behind that branch would not have found the row anyway. So slots 4-6 of the claim
## command are unreachable from this window on the client and here, and the row is artwork in both.
## What the VIP flag *does* reach is this window's words: the tooltips and the confirm box both
## branch on it, and the reward list they show is not the same list.

## What the alert says when a reply's board is malformed.
const INVALID_BOARD_NOTE := "消费礼包数据无效，请重新打开窗口。"

## 场景布局与 `Column` 记录在 `GiftConsumption/scene_bindings.gd`，奖励文案在
## `GiftConsumption/rules.gd`。
var _view: RocoEdgeGiftConsumptionSceneBindings
## `VIP` off the last reply, which is what both the tooltips and the confirm box branch on.
var _vip := false
## Diamonds spent this period, which is the numerator the reply's `cost[0]` becomes.
var _spent := 0
## The column a question is open on, or -1 by default.
var _asking := -1
## What the open alert will do when it is confirmed. Only the claim question has one: every other
## line this window raises is something to read.
var _alert_action := Callable()
var _port: RocoEdgeGiftPort = null


func _ready() -> void:
	_collect()
	_view.alert.confirmed.connect(_on_alert_confirmed)
	_view.alert.cancelled.connect(_on_alert_cancelled)


## The scene authors every column and every frame of the ladder, so the binding walks until the
## first missing slot; no number written here has to agree with the generator.
func _collect() -> void:
	_view = RocoEdgeGiftConsumptionSceneBindings.bind(self)
	for index in _view.columns.size():
		var hit := _view.columns[index].button
		if hit != null: hit.pressed.connect(_press_get.bind(index))
	if _view.close_button != null: _view.close_button.pressed.connect(_dismiss)


## The port carries the whole window: every string and every number arrives on a reply, so there is
## nothing to read from a catalogue and nothing to keep between hosts.
func bind(port: RocoEdgeGiftPort) -> void:
	if _port == port:
		return
	if _port != null:
		_port.gift_consumption_ready.disconnect(_on_status)
		_port.gift_consumption_claimed.disconnect(_on_claimed)
		# Every gift command reports its failure here rather than through a signal of its own --
		# the two above carry the success branch only -- so without this line a refused claim and
		# a request the host never issued look the same to the player: nothing happens.
		_port.session_command_failed.disconnect(_on_command_failed)
		_port.account_state_changed.disconnect(_on_account_state_changed)
		_port.detach()
	_port = port
	if _port != null:
		_port.gift_consumption_ready.connect(_on_status)
		_port.gift_consumption_claimed.connect(_on_claimed)
		_port.session_command_failed.connect(_on_command_failed)
		_port.account_state_changed.connect(_on_account_state_changed)
	_reset()


func _on_account_state_changed() -> void:
	if _port == null or not _port.account_session_online():
		_asking = -1
		_alert_action = Callable()
		if _view != null and _view.alert != null:
			_view.alert.close()


## Open on the state the art was drawn in and read the board. The client does the same pair on the
## way in -- `setMainUI` stops every column on frame 1 and then `updateInfo` asks -- so a reopen
## after a failed read shows the unanswered picture rather than the last one it managed to paint.
func open() -> void:
	visible = true
	_view.alert.close()
	_reset()
	_request()


func _reset() -> void:
	var locked := RocoEdgeGiftConsumptionSceneBindings.tier_look(
		RocoEdgeGiftConsumption.TIER_LOCKED)
	for column in _view.columns:
		column.look = locked
	_spent = 0
	_vip = false
	_asking = -1
	_alert_action = Callable()
	_render()


func _request() -> void:
	if _port == null:
		return
	if not _port.gift_request_consumption():
		_tell(NOT_SENT_NOTE)


# --- the board ---------------------------------------------------------------


func _render() -> void:
	for column in _view.columns:
		var look := column.look
		_show_frame(column.node, look.frame)
		RocoEdgeOfficialNodes.set_gray(column.material, column.drawings, look.grayed)
	_show_ladder()
	if _view.total != null:
		_view.total.text = "%d/%d" % [_spent, RocoEdgeGiftConsumptionRules.LADDER_TOP]


## `progress.gotoAndStop(count + 1)`, where the client's `count` is every column whose `button[i]` is
## not zero -- reached, whether or not it has been taken. So the ladder reports how far up the board
## the player has climbed and not how much of it they have collected, and a board with a claimable
## column left standing still shows the rung it reached.
func _show_ladder() -> void:
	var reached := 0
	for column in _view.columns:
		if column.look.reached:
			reached += 1
	for index in _view.ladder_frames.size():
		_view.ladder_frames[index].visible = index + 1 == reached + 1


# --- the replies -------------------------------------------------------------


## The host payload is duck-typed by the checks, which model it as RefCounted.
func _on_status(status: RefCounted) -> void:
	if status == null:
		return
	if not _apply(status.tier_columns()):
		return
	_vip = bool(status.is_vip())
	_spent = int(status.consumed_diamonds())
	_render()


## A claim's receipt is the refreshed board as well as the reward, so the repaint comes off it and
## no second status read goes out. The client's own `cmd=1` branch reads `xml` exactly as its `cmd=0`
## branch does, for the same reason.
func _on_claimed(claim: RefCounted) -> void:
	_asking = -1
	if claim == null:
		return
	if not _apply(claim.tier_columns()):
		return
	_spent = int(claim.consumed_diamonds())
	_render()
	_tell_receipt(int(claim.reward_count()))


## Install one reply's typed columns. A wrong count or an unknown state fails explicitly instead of
## filling missing columns with Locked; the previous board stays untouched on failure.
func _apply(columns: Variant) -> bool: # dynamic: duck-typed host tier columns.
	if not (columns is Array):
		return _reject_board("tier columns are not an array")
	var count: int = int(columns.size())
	if count != _view.columns.size():
		return _reject_board("expected %d columns, got %d" % [_view.columns.size(), count])
	var looks: Array[RocoEdgeGiftConsumptionSceneBindings.TierLook] = []
	for column: Variant in columns: # dynamic: duck-typed host tier column.
		var look := RocoEdgeGiftConsumptionSceneBindings.tier_look(int(column.state()))
		if look == null:
			return _reject_board("unknown tier state")
		looks.append(look)
	for index in _view.columns.size():
		_view.columns[index].look = looks[index]
	return true


func _reject_board(reason: String) -> bool:
	push_warning("Consumption gift board rejected: " + reason)
	_tell(INVALID_BOARD_NOTE)
	return false


## What a claim handed over, in the port's own words. The client's list is a shell page hook
## (`showCgiXmlRewardList`) and RocoEdge has no reward page, so the count stands in for it -- and a
## claim that carried nothing says nothing rather than announcing an empty haul.
func _tell_receipt(gained: int) -> void:
	if gained > 0:
		_tell("领取成功！获得%d件道具。" % gained)


## A gift command that failed. The host names each request after the command it dispatched, and
## every window's failures arrive on the same signal, so the prefix is what tells this window's
## apart. The question stays open where it was: a claim that was refused is one the player can ask
## again, and the alert outranks the board either way.
func _on_command_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if not RocoEdgeRequestOperation.is_consumption_gift(operation):
		return
	_asking = -1
	_tell(message)


# --- the claim and its question ----------------------------------------------


## `btnGet`. The client asks before it sends -- `showConfirmAlert` with the column's own reward and
## the player's VIP standing read into the sentence -- and a refusal inside the box is the only thing
## that stops the claim. The column is `e.target.parent.name.charAt(7)` on the client, which is the
## slot this node was connected with.
func _press_get(index: int) -> void:
	if _asking >= 0:
		return
	_asking = index
	_ask("您当前是%s用户，可领取奖励：\n%s是否确认并领取？" % [
		"VIP" if _vip else "非VIP",
		RocoEdgeGiftConsumptionRules.REWARD_VIP[index] if _vip else RocoEdgeGiftConsumptionRules.REWARD_NORMAL[index],
	], _send_claim.bind(index))


func _send_claim(index: int) -> void:
	if _port == null:
		_asking = -1
		return
	var admission: RocoEdgeRequestAdmission = _port.gift_claim_consumption(index)
	if admission == null or not admission.is_accepted():
		_asking = -1
		_tell(admission.refusal_text() if admission != null else NOT_SENT_NOTE)


# --- the alert ---------------------------------------------------------------


## Raise one line, with a question behind it when there is one. The alert's own shape is the shop
## window's: it lays the buttons out for the two cases and nothing else here has to know which.
func _ask(message: String, action := Callable()) -> void:
	_alert_action = action
	_view.alert.open_message(RocoEdgeGiftConsumptionRules.TITLE, message, action.is_valid())


func _tell(message: String) -> void:
	_ask(message)


func _on_alert_confirmed() -> void:
	var action := _alert_action
	_alert_action = Callable()
	# The question is answered by the time this runs -- the alert closes itself before it emits --
	# so a refusal inside the action opens its own line rather than rewriting this one.
	if action.is_valid():
		action.call()


func _on_alert_cancelled() -> void:
	_alert_action = Callable()
	_asking = -1


func _exit_tree() -> void:
	bind(null)
