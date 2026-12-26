extends RefCounted
class_name RocoEdgeShellFreePvpFlow

## 自由对战（绿野擂台）的编排：宿主命令、玩家列表的串行读取、邀请复查与等待窗回执。
## 宿主、页面状态和三个视图仍归 `official_shell.gd`；这里通过 `setup()` 拿到的回调读取
## 当前宿主与页面，不另存一份，所以换绑和退出时不存在两份生命周期要同步。唯一不能在此
## 完成的是切页——离开擂台要回对战页，发 `back_requested` 交给 shell。

signal back_requested

var state := RocoEdgeShellFreePvpState.new()

var _host_provider := Callable()
var _page_open := Callable()
var _page_active := Callable()
var _arena: RocoEdgeOfficialFreePvpArena = null
var _invite: RocoEdgeOfficialFreePvpInvite = null
var _waiting: RocoEdgeOfficialFreePvpWaiting = null


func setup(
	arena: RocoEdgeOfficialFreePvpArena,
	invite: RocoEdgeOfficialFreePvpInvite,
	waiting: RocoEdgeOfficialFreePvpWaiting,
	host_provider: Callable,
	page_open: Callable,
	page_active: Callable
) -> void:
	_arena = arena
	_invite = invite
	_waiting = waiting
	_host_provider = host_provider
	_page_open = page_open
	_page_active = page_active


## 宿主换绑或断开：读取锁、邀请闩和两扇窗口一起退役。宿主本身由 shell 持有，
## `_host_provider` 在下一次绑定后自然读到新的宿主，这里不用再同步一份引用。
func unbind() -> void:
	state.reset()
	_invite.close()
	_waiting.close()


func enter_arena() -> void:
	state.sync_error = ""
	_arena.show_waiting()
	var host: Variant = _host()
	if not bool(host.free_pvp_enter_arena()):
		_arena.show_error("暂时无法进入绿野擂台")


## shell 刷新页面时调用；不在自由对战页就没有要重读的列表。
func refresh() -> void:
	if _is_active():
		if not state.sync_in_flight and not _waiting.visible:
			_arena.set_busy(false)
		request_players()


## 身份切换后，上一个账号的玩家列表、邀请和在途锁都不再属于当前视图。
func reset_for_identity_change() -> void:
	state.reset()
	_invite.close()
	# The waiting window owns a countdown that would otherwise fire
	# `free_pvp_cancel_waiting()` against the next account.
	_waiting.close()
	_arena.set_busy(false)


## shell 挂起时落下邀请复查的闩；唤醒后由宿主快照重新发起。
func suspend() -> void:
	state.invite_recheck = false
	# A suspended shell no longer owns the challenge wait; leaving the timer
	# running would send its cancel to whatever session resumes next.
	_waiting.close()


## 会话上线快照到达时，可见的邀请要重读一次昵称。
func recheck_invite() -> void:
	var host: Variant = _host()
	if host != null and _invite.visible:
		host.free_pvp_read_pending_invite(_invite.current_identity())


func request_players() -> void:
	var host: Variant = _host()
	if host == null or not _is_active():
		return
	# Both reads publish to the same player view. Serialize them so an older
	# cache read cannot land after an authoritative manual refresh.
	if state.busy():
		state.sync_queued = true
		return
	state.sync_in_flight = host.free_pvp_request_arena_players()
	if state.sync_in_flight:
		state.sync_error = ""
		_arena.set_busy(true)
	else:
		# The host refuses without a reply when it has no ready session, and it is the
		# delivery -- success or failure -- that clears the busy state, so a refusal would
		# leave the board waiting on a list that is never coming.
		_arena.show_error("同步玩家请求未能提交，请稍后重试。")


func read_players() -> void:
	var host: Variant = _host()
	if host == null or not _is_active():
		return
	if state.snapshot_in_flight or state.sync_in_flight or state.sync_queued:
		state.snapshot_queued = true
		return
	state.snapshot_in_flight = host.free_pvp_read_arena_snapshot()
	# Same refusal and the same silence as the sync above.
	if not state.snapshot_in_flight:
		_arena.show_error("读取玩家请求未能提交，请稍后重试。")


func challenge(uin: int, nickname: String = "") -> void:
	_arena.set_busy(true)
	var host: Variant = _host()
	if not bool(host.free_pvp_challenge(uin)):
		_arena.set_busy(false)
		_arena.show_error("发送挑战失败")
		return
	_waiting.show_waiting(uin, nickname)


func on_waiting_cancel() -> void:
	var host: Variant = _host()
	if host != null:
		host.free_pvp_cancel_waiting()
	_waiting.close()
	_arena.set_busy(false)
	_arena.show_error("已取消挑战申请")


func on_wait_overtime(_value: int) -> void:
	_waiting.close()
	_arena.set_busy(false)
	_arena.show_error("对方未应战")


func on_wait_failed(error: RocoEdgeRuntimeError) -> void:
	_waiting.close()
	_arena.set_busy(false)
	_arena.show_error(error.message())


func on_back() -> void:
	if _waiting.visible:
		var host: Variant = _host()
		if host != null:
			host.free_pvp_cancel_waiting()
		_waiting.close()
	_arena.set_busy(false)
	back_requested.emit()


func answer_invite(invite: RocoEdgeFreePvpInvite, accept: bool) -> void:
	var host: Variant = _host()
	var admission: RocoEdgeRequestAdmission = host.free_pvp_respond_invite(invite, accept)
	var ticket := admission.ticket()
	if ticket == null:
		var reason := "发送邀请答复失败"
		match admission.status():
			RocoEdgeRequestAdmission.STATUS_ALREADY_PENDING:
				reason = "上一份邀请答复还在处理中，请稍候。"
			RocoEdgeRequestAdmission.STATUS_TEMPORARILY_UNAVAILABLE:
				reason = "需要连接服务器后才能答复邀请。"
			RocoEdgeRequestAdmission.STATUS_CAPACITY:
				reason = "当前请求过多（%d/%d），请稍后重试。" % [admission.capacity().in_flight(), admission.capacity().limit()]
			RocoEdgeRequestAdmission.STATUS_REJECTED:
				reason = "邀请答复失败：%s" % admission.error().message()
		_invite.show_error(reason)
	else:
		_invite.retain_answer(ticket)


func on_arena_ready(room_id: int, _own_uin: int, players: Array[RocoEdgeFreePvpPlayer]) -> void:
	if _is_open():
		_arena.show_players(room_id, players)
		if not state.sync_error.is_empty():
			_arena.show_error(state.sync_error)


func on_arena_outside(scene_id: int) -> void:
	if _is_open() and scene_id > 0 and not _is_arena_scene(scene_id):
		_arena.show_error("当前不在绿野擂台（场景 %d），请返回后重新进入" % scene_id)


func on_scene_changed() -> void:
	read_players()


func on_scene_entered(scene_id: int) -> void:
	if _is_arena_scene(scene_id):
		read_players()
	else:
		_invite.close()
		_waiting.close()


## 场景是否属于绿野擂台由宿主按共享 Rust 规则判断，前端不再比较场景编号常量。
func _is_arena_scene(scene_id: int) -> bool:
	var host: Variant = _host()
	return host != null and bool(host.free_pvp_is_arena_scene(scene_id))


func on_invite_received(invite: RocoEdgeFreePvpInvite) -> void:
	var host: Variant = _host()
	if host == null:
		return
	_invite.show_invite(invite)
	state.invite_recheck = host.free_pvp_read_pending_invite(invite.invitation_id())
	if not state.invite_recheck:
		_invite.show_name_unavailable()


func on_invite(invite: RocoEdgeFreePvpInvite) -> void:
	if not _invite.matches_invitation(invite.invitation_id()):
		return
	if not _invite.visible and not state.invite_recheck:
		return
	state.invite_recheck = false
	_invite.show_invite(invite)
	if not invite.has_inviter_nickname():
		_invite.show_name_unavailable()


func on_invite_closed(invitation_id: String) -> void:
	if _invite.matches_invitation(invitation_id):
		_invite.close()
		state.invite_recheck = false


func on_invite_failed(request_id: int, error: RocoEdgeRuntimeError) -> void:
	if _invite.matches_answer(request_id):
		_invite.show_error(error.message())


func on_command_completed(operation: int) -> void:
	# The serialized reads own which queue slot a receipt releases; the challenge's line is the
	# only completion the board itself hears about.
	match state.completed(operation):
		RocoEdgeShellFreePvpState.Effect.SYNC_FINISHED: _finish_sync()
		RocoEdgeShellFreePvpState.Effect.SNAPSHOT_FINISHED: _finish_snapshot()
	if operation == RocoEdgeFreePvpOperation.CHALLENGE:
		if _waiting.visible and _wait_remaining_msec() > 0:
			_waiting.begin_countdown(Callable(self, "_wait_remaining_msec"))
	elif operation == RocoEdgeFreePvpOperation.ENTER_ARENA:
		# A confirmed entry, including the server's already-in-scene no-op,
		# still owns the current roster read.
		request_players()
	elif operation == RocoEdgeFreePvpOperation.CANCEL_WAITING:
		_waiting.close()
		if not state.sync_in_flight:
			_arena.set_busy(false)


func on_command_failed(operation: int, error: RocoEdgeRuntimeError) -> void:
	if _host() == null:
		return
	var code := error.code()
	var message := error.message()
	var effect := state.failed(operation)
	if operation == RocoEdgeFreePvpOperation.READ_INVITE:
		if _invite.visible:
			_invite.show_name_unavailable()
			_invite.tooltip_text = message
		return
	if operation == RocoEdgeFreePvpOperation.REQUEST_ARENA_PLAYERS:
		if _is_open():
			state.sync_error = "同步玩家失败 [%s] %s" % [code, message]
			_arena.show_error(state.sync_error)
	elif operation == RocoEdgeFreePvpOperation.REFRESH_ARENA:
		if _is_open():
			_arena.show_error("读取玩家失败 [%s] %s" % [code, message])
	elif operation == RocoEdgeFreePvpOperation.ACCEPT_INVITE or operation == RocoEdgeFreePvpOperation.REJECT_INVITE:
		return # Scoped invitation failures arrive through on_invite_failed.
	elif operation == RocoEdgeFreePvpOperation.CHALLENGE or operation == RocoEdgeFreePvpOperation.CANCEL_WAITING:
		_waiting.close()
		_arena.set_busy(false)
		_arena.show_error(message)
	elif _is_open():
		_arena.set_busy(false)
		_arena.show_error(message)
	match effect:
		RocoEdgeShellFreePvpState.Effect.SYNC_FINISHED: _finish_sync()
		RocoEdgeShellFreePvpState.Effect.SNAPSHOT_FINISHED: _finish_snapshot()


func _finish_sync() -> void:
	state.sync_in_flight = false
	_arena.set_busy(false)
	_continue_reads()


func _finish_snapshot() -> void:
	state.snapshot_in_flight = false
	_continue_reads()


func _continue_reads() -> void:
	if _host() == null or not _is_active():
		state.drop_queue()
		return
	match state.take_next():
		RocoEdgeShellFreePvpState.Next.SYNC: request_players()
		RocoEdgeShellFreePvpState.Next.SNAPSHOT: read_players()


func _is_open() -> bool:
	return _page_open.is_valid() and bool(_page_open.call())


func _is_active() -> bool:
	return _page_active.is_valid() and bool(_page_active.call())


## 宿主是 shell 拥有的动态端口；这里只按需读取，不复制一份可失步的引用。
func _host() -> Variant: # dynamic: the shell's duck-typed host seam.
	return _host_provider.call() if _host_provider.is_valid() else null


func _wait_remaining_msec() -> int:
	var host: Variant = _host()
	if host == null:
		return 0
	return int(host.free_pvp_wait_remaining_msec())
