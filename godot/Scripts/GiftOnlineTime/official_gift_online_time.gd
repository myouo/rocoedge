extends RocoEdgeOfficialWindow
class_name RocoEdgeOfficialGiftOnlineTime

signal beat_wake
signal spin_wake

## The 在线时长礼包: `ui1798.swf`'s eight time-slot icons, the clock they unlock against, and the
## one claim button that spends what the clock has earned.
##
## Everything this window draws is one field of one reply. `online_present?cmd=1` answers with the
## seconds, the slot the server is currently offering, a state per icon and the two claim counters;
## `cmd=0` -- which is the *claim* here and the *read* on the 消费礼包, the two windows number their
## commands the other way round -- answers with the reward and the tier it paid it for, and nothing
## that would let the window paint its own counters, so a claim ends by reading the board again rather
## than by folding its own receipt into it.
##
## The clock is a counter and not a poll: the client counts seconds locally from the reply's `time`
## and only asks the server to correct it once every three hundred of them. `_tick` is the second and
## `_request(false)` the fifth minute, and both the beat they run on and the hold the claim animation
## runs on are `Timer` nodes the scene authors -- the second because a wall clock may not stretch
## with the frame, the hold because a beat is timing and timing is the scene's.
##
## Two things this port cannot carry over, and both are the same kind of gap -- a thing the client
## reaches that neither the archive nor the wire this port reads has.
##
## The first is how long the claim animation holds. The client's `playSubMovieClip` waits for a
## sub-clip to finish *playing*, and the nine it stops on are six to forty-one frames long, longer the
## higher the tier; the archive holds only the first frame of each, because none of the nine has an
## instance name and `--unroll` can only reach a clip the ActionScript names. So the port holds each
## frame it does have for a fixed beat instead of for a length it cannot read.
##
## The result plate's last stop gets the same treatment from the other side. The client jumps to the
## frame the receipt named -- nine static poses of one arrow -- and a jump from one pose to another
## reads as the arrow sliding across the wheel rather than turning with it. So the port spends a
## turn of its own on the way there, over a `Spin` timer the scene authors; see `_spin`.
##
## Which stop it is is *not* a gap: that is `index + 1` of `playMc`'s nine -- `xml.index`, the tier
## the claim just paid -- and the claim reply carries it as `<index>`. It is optional there, though,
## and a reply that names no tier at all is one the port shows without the middle stop rather than
## guessing: the status reply's `windex` is a tier too, but it indexes a seven-frame plate where
## `index` indexes a nine-frame one and the two tables are not each other.
##
## The second is the reward list. The client opens the shell's `showCgiXmlRewardList`; RocoEdge has no
## reward page, so the count of what arrived stands in for it and the claiming is where the two stop
## agreeing. There are no tooltips and no confirm box anywhere on this window -- the client has
## neither, and `startBtn`'s second frame draws no button at all, which is what makes an exhausted
## board unclaimable rather than merely quiet.

## What the alert says when a reply's board carries an unknown named state.
const INVALID_BOARD_NOTE := "在线时长礼包数据无效，请重新打开窗口。"

## 场景布局常量、`Face` 记录与按钮都在 `GiftOnlineTime/scene_bindings.gd`；时长格式、
## 时钟周期和动画档位在 `GiftOnlineTime/rules.gd`。
var _view: RocoEdgeGiftOnlineTimeSceneBindings
## The three nodes here the archive does not draw, all authored by the projection the way `Confirm`
## is mounted by it. `Clock` is the client's `new Timer(1000)`, a fixed one-second timer and not a
## frame count, so the second is a second however long the frame took to draw. `Beat` is the hold
## between the two stops of the claim animation -- a fixed one, because the sub-clips it stands in
## for are not in the archive -- and `Spin` is how long the port's own turn onto the result angle
## takes. Both are the scene's timing rather than the presenter's; see the header.
var _clock: Timer
var _beat_timer: Timer
var _spin_timer: Timer

## 本地时钟、棋盘与领取守卫的状态都在 `GiftOnlineTime/` 的角色里；这里只留场景节点和回复路由。
var _elapsed := RocoEdgeGiftOnlineTimeClock.new()
var _board := RocoEdgeGiftOnlineTimeBoard.new()
var _claim := RocoEdgeGiftOnlineTimeClaimGuard.new()

## The scene owns all pointer tracks and the reset pose. This generation only
## retires an awaited timer when the window closes or binds another port.
var _spin_animation: AnimationPlayer
var _spin_generation := 0
var _beat_waiting := false
var _spin_waiting := false
var _port: RocoEdgeGiftPort = null

## What the open alert will run when it goes away. The one line this window raises that has a second
## half is the claim's receipt, whose second half is the client's reward-panel callback.
var _alert_action := Callable()


func _ready() -> void:
	_collect()
	# Both of the alert's exits run it. This window asks no questions -- its one actionable line is a
	# receipt, whose only exit is the way out -- so an Escape is not a "no" the way it is on the
	# 消费礼包's confirm, and the client's panel callback runs however the panel was closed.
	_view.alert.confirmed.connect(_on_alert_dismissed)
	_view.alert.cancelled.connect(_on_alert_dismissed)
	_clock.timeout.connect(_tick)
	_beat_timer.timeout.connect(beat_wake.emit)
	_spin_timer.timeout.connect(spin_wake.emit)


## The scene authors every node, so the binding walks the tree once; no path is repeated here.
func _collect() -> void:
	_view = RocoEdgeGiftOnlineTimeSceneBindings.bind(self)
	_clock = _view.clock
	_beat_timer = _view.beat
	_spin_timer = _view.spin
	_spin_animation = _view.spin_animation
	if _view.close_button != null: _view.close_button.pressed.connect(_dismiss)
	if _view.show_introduce_button != null: _view.show_introduce_button.pressed.connect(_show_introduce)
	for button in _view.close_introduce_buttons:
		button.pressed.connect(_hide_introduce)
	for tab in _view.tabs:
		tab.button.pressed.connect(_press_tab.bind(tab.number))
	if _view.start_button != null: _view.start_button.pressed.connect(_press_start)


## The port carries the whole window: every number arrives on a reply, so there is nothing to read
## from a catalogue and nothing to keep between hosts.
func bind(port: RocoEdgeGiftPort) -> void:
	if _port == port:
		return
	if _port != null:
		_port.gift_online_time_ready.disconnect(_on_status)
		_port.gift_online_time_claimed.disconnect(_on_claimed)
		# Every gift command reports its failure here rather than through a signal of its own. This
		# window reads one of them: see `_on_command_failed`, which is the client's whole failure
		# handling and is not an alert.
		_port.session_command_failed.disconnect(_on_command_failed)
		_port.account_state_changed.disconnect(_on_account_state_changed)
		_port.detach()
	_port = port
	if _port != null:
		_port.gift_online_time_ready.connect(_on_status)
		_port.gift_online_time_claimed.connect(_on_claimed)
		_port.session_command_failed.connect(_on_command_failed)
		_port.account_state_changed.connect(_on_account_state_changed)
	_reset()


func _on_account_state_changed() -> void:
	if _port == null or not _port.account_session_online():
		_alert_action = Callable()
		_claim.cancel()
		_cancel_reward()
		if _view != null and _view.alert != null:
			_view.alert.close()
		_render()


func back() -> bool:
	if super.back():
		return true
	if _view != null and _view.introduce != null and _view.introduce.visible:
		_hide_introduce()
		return true
	return false


## The hidden 说明 panel. The shell reveals it off-screen during an idle warm
## so opening it from this window is a cache hit.
func warm_surfaces() -> Array[CanvasItem]:
	return [_view.introduce]


## Open on the state the art was drawn in and read the board. The client does the same pair on the
## way in -- its constructor stops every plate on frame 1 and then `updateInfo` asks -- so a reopen
## after a failed read shows the unanswered picture rather than the last one it managed to paint.
func open() -> void:
	visible = true
	_view.alert.close()
	_reset()
	_request()


## A claim's animation is a chain of awaited beats and a hidden window has no business finishing it:
## the playhead is left where the claim put it and the next open resets it anyway.
func close() -> void:
	_alert_action = Callable()
	_claim.cancel()
	_cancel_reward()
	super()
	_sync_clock()


## The client's own constructor, line for line. `ctlIntroduce` and `holidayTips` come up hidden,
## `stateShow` and `playMc` and `iconShow2` on frame 1, `startBtn` on its inert frame, and nothing
## else is touched -- so this is also what an unanswered window shows.
func _reset() -> void:
	_elapsed.reset()
	_board.reset(_view.faces.size())
	_claim.reset()
	_cancel_reward()
	_sync_clock()
	_alert_action = Callable()
	_view.introduce.visible = false
	_show_frame(_view.introduce, RocoEdgeGiftOnlineTimeSceneBindings.INTRO_MAIN)
	_show_frame(_view.play, RocoEdgeGiftOnlineTimeSceneBindings.PLAY_IDLE)
	_render()


## Read the board. `announce` is the difference between the three callers: the way in and the way
## back after a receipt both want a line if the host would not take the request, while the clock's
## own five-minute correction is a background read whose refusal is not news.
func _request(announce := true) -> void:
	if _port == null:
		return
	if _port.gift_online_time_pending():
		return
	if not _port.gift_request_online_time() and announce:
		_tell(NOT_SENT_NOTE)


# --- the clock ---------------------------------------------------------------


## The client's `Timer(1000)`, which is a wall clock and not a progress source: the reply seeds the
## number and every tick after that is this side's, with a read every five minutes to keep it honest.
##
## Two facts and one line each. The beat belongs to the scene, because a second is a second and not
## however many frames the last one took -- so what this side owns is *when* the clock runs, and this
## is the only place that decides. The three callers are the three things that can change its mind:
## the reply that starts it, the reset that clears the count, and the close that puts away both the
## window and the seconds it was counting.
func _sync_clock() -> void:
	if _elapsed.counting() and visible:
		_clock.start()
	else:
		_clock.stop()


func _tick() -> void:
	_elapsed.advance()
	_render_time()
	if _elapsed.recheck_due():
		_request(false)


func _render_time() -> void:
	if _view.time_label != null:
		_view.time_label.text = RocoEdgeGiftOnlineTimeRules.TIME_PREFIX + _format_duration(_elapsed.seconds())


## Kept as the window's own name because the checks read it; the rule lives in `GiftOnlineTime/rules.gd`.
static func _format_duration(seconds: int) -> String:
	return RocoEdgeGiftOnlineTimeRules.format_duration(seconds)


# --- the board ---------------------------------------------------------------


## The client's `updateBtnItem`, in its own order. The day kind, per-slot display and claimability
## all arrive as named states from the shared `daily_rewards` projection.
func _render() -> void:
	var holiday := _board.holiday()
	_view.holiday.visible = holiday
	_show_frame(_view.state, RocoEdgeGiftOnlineTimeSceneBindings.STATE_HOLIDAY if holiday else RocoEdgeGiftOnlineTimeSceneBindings.STATE_ORDINARY)
	_show_gray()
	# Flash's `gotoAndStop` clamps, so a tier outside the plate's seven frames lands on the nearest
	# end of it rather than off it.
	_show_frame(_view.tier, clampi(_board.slot(), 1, RocoEdgeGiftOnlineTimeSceneBindings.TIER_FRAMES))
	# "还有次数" is `times < alltimes` and the grey is the frame's own answer rather than a second
	# reading of the reply: an unanswered window is on the inert frame too, and a face the player
	# cannot press is one that should not be offering to be pressed -- the archive leaves both of
	# those frames in the same gold and only the missing button says which is which.
	var ready := _board.ready()
	_show_frame(_view.start, RocoEdgeGiftOnlineTimeSceneBindings.START_READY if ready else RocoEdgeGiftOnlineTimeSceneBindings.START_DONE)
	RocoEdgeOfficialNodes.set_gray(_view.start_face.material, _view.start_face.drawings, not ready)
	# `txtLimit` is written by both the constructor and the reply and the two agree on zero, so an
	# unanswered window writes the `"0"` the author wrote without this needing a branch.
	if _view.limit_label != null:
		_view.limit_label.text = str(_board.remaining())
	# `txtOnLineTime` is not. The constructor leaves it at the authored `0时0分0秒` and the formatter
	# above writes `0秒` for the same zero, so writing it here would put a string on an unanswered
	# window that neither the author nor the ActionScript ever writes.
	if _board.answered():
		_render_time()


## Each icon's named display state comes from the host, so the window no longer reads raw status
## values or assumes a short list means normal. A face with no drawings is one the grey has nothing
## to write to.
func _show_gray() -> void:
	for index in _view.faces.size():
		var face := _view.faces[index]
		RocoEdgeOfficialNodes.set_gray(face.material, face.drawings, _board.grayed(index))


# --- the replies -------------------------------------------------------------


## The host payload is duck-typed by the checks, which model it as RefCounted.
func _on_status(status: RefCounted) -> void:
	if status == null:
		return
	var holiday: bool
	var day_kind := int(status.day_kind())
	match day_kind:
		RocoEdgeGiftOnlineTime.DAY_ORDINARY:
			holiday = false
		RocoEdgeGiftOnlineTime.DAY_HOLIDAY:
			holiday = true
		_:
			_reject_status("unknown day kind %d" % day_kind)
			return
	var grayed: Array[bool] = []
	for index in _view.faces.size():
		var display := int(status.slot_display(index))
		match display:
			RocoEdgeGiftOnlineTime.SLOT_NORMAL:
				grayed.append(false)
			RocoEdgeGiftOnlineTime.SLOT_GRAYED:
				grayed.append(true)
			_:
				_reject_status("unknown slot display %d at index %d" % [display, index])
				return
	if not _board.apply(
			holiday,
			int(status.current_reward_index()),
			grayed,
			int(status.claimed_count()),
			int(status.total_count()),
			bool(status.is_claimable())):
		_reject_status("board shape mismatch")
		return
	_elapsed.seed_seconds(int(status.online_seconds()))
	# The clock starts on the first reply and not before: the number it counts from is the reply's,
	# and there is nothing to count from until one lands.
	_elapsed.start()
	_sync_clock()
	_render()


func _reject_status(detail: String) -> void:
	push_warning("Online time gift rejected status: " + detail)
	_tell(INVALID_BOARD_NOTE)


func _on_claimed(claim: RefCounted) -> void:
	var epoch := _claim.epoch()
	if not _claim.is_current(epoch): return
	await _play_reward(claim, epoch)
	# A window closed under the animation runs no callback and opens nothing: `close` has already
	# dropped the guard this reads.
	if not _claim.finish(epoch):
		return
	if claim != null and int(claim.reward_count()) > 0:
		_tell("领取成功！获得%d件道具。" % int(claim.reward_count()), _after_receipt)
	else:
		# A claim that handed over nothing still spent the slot, so the read happens either way and
		# the receipt is simply not opened for it.
		_after_receipt()


## What the client's reward panel runs when it closes, which is where its animation ends and its next
## read begins.
func _after_receipt() -> void:
	_show_frame(_view.play, RocoEdgeGiftOnlineTimeSceneBindings.PLAY_IDLE)
	_request()


## A gift command that failed. Two halves, and the client splits them the same way: the window's own
## branch clears `isPlaying` -- and only for the claim, because that is the only leg with a guard --
## while the sentence the player reads comes from the framework's shared error alert. That alert is on
## here because `ActivityCommonLogicUIBase.send` declares `useCommonErrorAert` as `true` and this
## window never overrides it; leaving the argument off is not the same as turning it off.
##
## So the board stays where it was, the button comes back, and the server's own words go up beside it.
func _on_command_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if not RocoEdgeRequestOperation.is_daily_online_time(operation):
		return
	if operation == RocoEdgeRequestOperation.DAILY_ONLINE_TIME_CLAIM:
		_claim.cancel()
		_cancel_reward()
		_show_frame(_view.play, RocoEdgeGiftOnlineTimeSceneBindings.PLAY_IDLE)
	_tell(message)


# --- the claim and its animation ---------------------------------------------


## `btnStart`. The client asks nothing before it sends -- there is no confirm box on this window --
## and the guard goes up before the request rather than after it, so the animation's own `_on_claimed`
## cannot race a second press into a second claim.
func _press_start() -> void:
	if _claim.playing():
		return
	if not RocoEdgeHostBinding.require_host(_port, self, "_press_start"):
		return
	if _port.gift_online_time_pending():
		return
	_claim.begin()
	_start_waiting_spin()
	var admission: RocoEdgeRequestAdmission = _port.gift_claim_online_time()
	if admission == null or not admission.is_accepted():
		_claim.cancel()
		_cancel_reward()
		_show_frame(_view.play, RocoEdgeGiftOnlineTimeSceneBindings.PLAY_IDLE)
		_tell(admission.refusal_text() if admission != null else NOT_SENT_NOTE)


## Begin spinning immediately when the player clicks draw while the claim
## request is in flight; `_play_reward` takes over once the server replies.
func _start_waiting_spin() -> void:
	_cancel_spin()
	_show_frame(_view.play, RocoEdgeGiftOnlineTimeSceneBindings.PLAY_RESULT)
	_show_frame(_view.result, 1)
	if _spin_animation != null and _spin_animation.has_animation(&"waiting"):
		_spin_animation.play(&"waiting")
		_spin_animation.advance(0.0)


## Land the spinning pointer on the tier the server receipt named. A receipt
## that named no tier falls back to frame 1 over one authored beat.
func _play_reward(claim: RefCounted, epoch: int) -> void:
	if not _claim.is_current(epoch):
		return
	var tier := _tier_stop(claim)
	_show_frame(_view.play, RocoEdgeGiftOnlineTimeSceneBindings.PLAY_RESULT)
	# `result`'s nine frames are one drawing at nine angles, and the angle is the tier's too. With no
	# tier the plate is left on its first rather than on a turn this side picked.
	_show_frame(_view.result, tier if tier > 0 else 1)
	if tier > 0:
		await _spin(tier)
	else:
		await _beat()


func _tier_stop(claim: RefCounted) -> int:
	return RocoEdgeGiftOnlineTimeRules.tier_stop(claim)


## One stop of the claim animation, held for as long as the scene's `Beat` says. The node is
## restarted rather than merely awaited: it is the window's one beat and `_playing` is what keeps a
## second claim from having a hold of it.
func _beat() -> void:
	_beat_waiting = true
	_beat_timer.start()
	await beat_wake
	_beat_waiting = false


## Wake the tier's authored circular track. The scene owns its pivot, curve,
## whole turns and duration; the existing finite hold owns coroutine completion.
func _spin(tier: int) -> void:
	_cancel_spin()
	var generation := _spin_generation
	var animation := StringName("tier_%d" % tier)
	if not _spin_animation.has_animation(animation):
		push_warning("Online reward has no authored spin for tier %d" % tier)
		await _beat()
		return
	_spin_animation.play(animation)
	_spin_animation.advance(0.0)
	_spin_waiting = true
	_spin_timer.start()
	await spin_wake
	_spin_waiting = false
	if generation != _spin_generation: return
	_cancel_spin()


func _cancel_spin() -> void:
	_spin_generation += 1
	var wake := _spin_waiting
	_spin_waiting = false
	if _spin_timer != null: _spin_timer.stop()
	if _spin_animation != null:
		_spin_animation.stop()
		_spin_animation.play(&"RESET")
		_spin_animation.advance(0.0)
		_spin_animation.stop()
	if wake: spin_wake.emit()


func _cancel_reward() -> void:
	var wake := _beat_waiting
	_beat_waiting = false
	if _beat_timer != null: _beat_timer.stop()
	if wake: beat_wake.emit()
	_cancel_spin()


# --- the 说明 panel -----------------------------------------------------------


func _show_introduce() -> void:
	_view.introduce.visible = true
	_show_frame(_view.introduce, RocoEdgeGiftOnlineTimeSceneBindings.INTRO_MAIN)


## The client only hides here -- it does not reset the frame -- so a panel reopened has its tabs
## where the last visit left them. `btnShowIntroduce` is what puts it back on its first page.
func _hide_introduce() -> void:
	_view.introduce.visible = false


## `btnTab_0` and `btnTab_1`: the client reads the digit off the instance name and stops on
## `param + 1`. Only `btnTab_1` has a second job -- the panel's reward plate is a seven-frame twin of
## `iconShow2`, so the client copies the current tier's frame across rather than re-deriving it. That
## is why the sync is a press's own side effect and not part of `_render`: a tier that changes while
## the panel is open leaves the plate where the last press put it, exactly as it does on the client.
func _press_tab(number: int) -> void:
	_show_frame(_view.introduce, number + 1)
	if number == 1:
		_show_frame(_view.reward, clampi(_board.slot(), 1, RocoEdgeGiftOnlineTimeSceneBindings.TIER_FRAMES))


# --- the alert ---------------------------------------------------------------


## Raise one line, with the client's reward-panel callback behind it when it has one. This window
## never draws a question: its only line with a second half is the claim's receipt, and the receipt
## is something to read -- the way out is the thing that runs the callback.
func _tell(message: String, action := Callable()) -> void:
	_alert_action = action
	_view.alert.open_message(RocoEdgeGiftOnlineTimeRules.TITLE, message, false)


func _on_alert_dismissed() -> void:
	var action := _alert_action
	_alert_action = Callable()
	if action.is_valid():
		action.call()


func _exit_tree() -> void:
	bind(null)
