extends RefCounted
class_name RocoEdgeShellLadderOrchestration

## 天梯页的编排：刷新、查询弹层、匹配/取消、兑换与失败落点。
## 页面切换仍归 shell；这里只发信号表示「该回选服页重连」，不直接改 `_page`。
## 宿主和客户端都由 shell 持有，这里按需读取，换绑时不保存第二份引用。

signal reconnect_requested(authenticated: bool)

var _panels_provider := Callable()
var _ensure_panels := Callable()
var _failure: RocoEdgeLadderFailurePanel = null
var _notice: RocoEdgeOfficialStorageExchangePanel = null
var _client_provider := Callable()
var _host_provider := Callable()
var _render := Callable()
var _page_active := Callable()
var _notice_recovery := RocoEdgeLadderRecovery.NONE
var _notice_action: int = RocoEdgeShellLadderFlow.NoticeAction.NONE
var _season_reward_prompted := false


func setup(
	panels_provider: Callable,
	ensure_panels: Callable,
	failure: RocoEdgeLadderFailurePanel,
	notice: RocoEdgeOfficialStorageExchangePanel,
	client_provider: Callable,
	host_provider: Callable,
	render: Callable,
	page_active: Callable
) -> void:
	_panels_provider = panels_provider
	_ensure_panels = ensure_panels
	_failure = failure
	_notice = notice
	_client_provider = client_provider
	_host_provider = host_provider
	_render = render
	_page_active = page_active


func _current_panels() -> RocoEdgeOfficialLadderPanels:
	if not _panels_provider.is_valid():
		return null
	return _panels_provider.call() as RocoEdgeOfficialLadderPanels


func _mounted_panels() -> RocoEdgeOfficialLadderPanels:
	var existing := _current_panels()
	if existing != null:
		return existing
	if not _ensure_panels.is_valid():
		return null
	return _ensure_panels.call() as RocoEdgeOfficialLadderPanels


## 宿主换绑：提示条里的恢复项属于上一个宿主，下一次失败会重新填。
func reset_for_unbind() -> void:
	_notice_recovery = RocoEdgeLadderRecovery.NONE
	_notice_action = RocoEdgeShellLadderFlow.NoticeAction.NONE
	_season_reward_prompted = false


## 身份切换：上一位玩家的失败恢复项不再属于当前页面。
func reset_for_identity_change() -> void:
	_notice_recovery = RocoEdgeLadderRecovery.NONE
	_notice_action = RocoEdgeShellLadderFlow.NoticeAction.NONE
	_season_reward_prompted = false


## 进入天梯页的第一次读；拒绝不派发也不回报，所以拒绝原因由这里写在提示条上。
func enter_ladder() -> void:
	_season_reward_prompted = false
	var client := _client()
	if client == null:
		return
	if not bool(client.refresh()):
		show_notice("天梯数据请求未能提交，请稍后重试。", RocoEdgeLadderRecovery.REFRESH)


## 天梯 0x0B0514 返回 seasonRewardFlag == 1 时，官方客户端直接打开
## `UIResSeasonReward_1600` 并由它再次查询 0x0B0514。这里的状态快照已经带着
## 同一组 rankLevel/winPoint/allNums/winNums/winPointDf 和静态档位，所以只开页，
## 不再多发一条与弹层无关的奖励列表请求。
func maybe_prompt_season_reward(status: RocoEdgeLadderStatus) -> void:
	if _season_reward_prompted or status == null or not bool(status.season_reward_available):
		return
	if not _is_active():
		return
	_season_reward_prompted = true
	var panels := _mounted_panels()
	if panels == null or not panels.open(RocoEdgeOfficialLadderPanels.Page.SEASON_REWARD):
		_show_notice(
			"赛季奖励窗口暂时无法打开，请稍后重试。",
			RocoEdgeLadderRecovery.NONE,
			RocoEdgeShellLadderFlow.NoticeAction.OPEN_SEASON_REWARD)


func claim_season_reward() -> void:
	var client := _client()
	if client == null or not bool(client.claim_season_reward()):
		show_notice("赛季奖励领取请求未能提交，请稍后重试。", RocoEdgeLadderRecovery.REFRESH)


func season_reward_claimed(rewards: Array[RocoEdgeLadderSeasonRewardClaimItem]) -> void:
	if not _is_active():
		return
	var count := rewards.size()
	var message := "赛季奖励已领取，奖励将通过邮件发送，请预留充足的邮箱空位。"
	if count > 0:
		message = "赛季奖励已领取，获得 %d 件道具；奖励同时通过邮件发送，请预留充足的邮箱空位。" % count
	show_notice(message)


func retry_history() -> void:
	var client := _client()
	if client != null and not bool(client.refresh()):
		var panels := _current_panels()
		if panels != null:
			panels.history_request_failed("读取请求未能提交，请稍后重试。")


func task_give_up(index: int) -> void:
	var client := _client()
	if client != null and not bool(client.give_up_task(index)):
		show_notice("任务刷新请求未能提交，请稍后重试。")


func exchange(category: int, server_index: int) -> void:
	var client := _client()
	if client == null or not bool(client.exchange_item(category, server_index)):
		var panels := _current_panels()
		if panels != null:
			panels.exchange_request_failed("兑换请求未能提交，请稍后重试。")


func score_exchange_query() -> void:
	var client := _client()
	if client == null or not bool(client.query_score_exchange()):
		var panels := _current_panels()
		if panels != null:
			panels.exchange_request_failed("梦想徽章查询未能提交，请稍后重试。")


func score_exchange(badge_count: int, score: int) -> void:
	var client := _client()
	if client == null or not bool(client.convert_score(badge_count, score)):
		var panels := _current_panels()
		if panels != null:
			panels.exchange_request_failed("积分兑换请求未能提交，请稍后重试。")


func on_match() -> void:
	var client := _client()
	if client != null and not bool(client.start_match()):
		show_notice("暂时无法提交匹配请求，请稍后重试。")


func on_cancel_match() -> void:
	var client := _client()
	if client != null and not bool(client.cancel_match()):
		show_notice("取消请求尚未提交，请稍后重试。")


## 页面里的一次查询：先开弹层，再把拒绝原因写到同一个提示条上。
func open_modal(modal: int) -> void:
	if modal == RocoEdgeOfficialLadderPanels.Page.NONE:
		return
	var refusal := RocoEdgeShellLadderFlow.query_modal(_client(), modal)
	var panels := _mounted_panels()
	if panels != null:
		panels.open(modal)
	if not refusal.is_empty():
		show_notice(refusal)


func on_exchange_refresh_failed(message: String) -> void:
	var panels := _current_panels()
	if not _is_active():
		if panels != null:
			panels.clear_exchange_pending()
		return
	if panels != null and panels.current_page() == RocoEdgeOfficialLadderPanels.Page.EXCHANGE:
		panels.exchange_request_failed(message)
	else:
		if panels != null:
			panels.clear_exchange_pending()
		show_notice(message)


func on_failure(failure: RocoEdgeLadderFailure) -> void:
	var host: Variant = _host()
	var panels := _current_panels()
	var exchange_idle: bool = host != null \
		and not bool(host.pending_operation(RocoEdgeRequestOperation.LADDER_CONVERT_SCORE)) \
		and not bool(host.pending_operation(RocoEdgeRequestOperation.LADDER_EXCHANGE_ITEM))
	if not _is_active():
		if exchange_idle and panels != null:
			panels.clear_exchange_pending()
		return
	if host == null:
		return
	# An exchange refusal keeps its line inside the exchange page; the same
	# failure then flows into the normal notice/panel split below.
	if exchange_idle and panels != null:
		if panels.current_page() == RocoEdgeOfficialLadderPanels.Page.EXCHANGE:
			panels.exchange_request_failed(str(failure.message()))
		else:
			panels.clear_exchange_pending()
	_render_now()
	if not _is_active():
		return
	if failure.kind() == RocoEdgeLadderFailure.NO_OPPONENT:
		show_no_opponent()
	elif RocoEdgeShellLadderFlow.shows_panel(int(failure.recovery())):
		_notice.close()
		_failure.show_failure(failure)
	else:
		show_notice(str(failure.message()), int(failure.recovery()))


## 没有对手不是错误提示：两层浮层收起，比赛失败页接管。
func show_no_opponent() -> void:
	_notice.close()
	_failure.close()
	var panels := _mounted_panels()
	if panels != null:
		panels.open(RocoEdgeOfficialLadderPanels.Page.MATCH_FAIL)


func show_notice(message: String, recovery := RocoEdgeLadderRecovery.NONE) -> void:
	var action := (
		RocoEdgeShellLadderFlow.NoticeAction.RECOVERY
		if recovery != RocoEdgeLadderRecovery.NONE
		else RocoEdgeShellLadderFlow.NoticeAction.NONE
	)
	_show_notice(message, recovery, action)


func _show_notice(message: String, recovery: int, action: int) -> void:
	_failure.close()
	_notice_recovery = recovery
	_notice_action = action
	_notice.open(message, false, RocoEdgeShellLadderFlow.confirmation_action(action, recovery))


func close_notice(confirmed: bool) -> void:
	_notice.close()
	var recovery := _notice_recovery
	var action := _notice_action
	_notice_recovery = RocoEdgeLadderRecovery.NONE
	_notice_action = RocoEdgeShellLadderFlow.NoticeAction.NONE
	if not confirmed:
		return
	if action == RocoEdgeShellLadderFlow.NoticeAction.OPEN_SEASON_REWARD:
		# Retry only the local mount, using current eligibility. Never submit a claim.
		if not _is_active(): return
		var current := _client()
		var state := current.snapshot() if current != null else null
		_season_reward_prompted = false
		maybe_prompt_season_reward(state.status if state != null else null)
		return
	var host: Variant = _host()
	var client := _client()
	if host == null or client == null or _notice == null or not RocoEdgeHostBinding.require_host(host, _notice, "close_ladder_notice"):
		return
	if RocoEdgeShellLadderFlow.retries_read(recovery):
		# The user just asked for this retry: if the host refuses it too, the notice
		# closes and the page keeps showing whatever it showed before, so put the
		# notice back with the same retry on it.
		if not RocoEdgeShellLadderFlow.retry(client, recovery):
			show_notice("天梯数据请求未能提交，请稍后重试。", recovery)
	elif recovery == RocoEdgeLadderRecovery.RECONNECT:
		reconnect_requested.emit(bool(host.account_authenticated()))


func _is_active() -> bool:
	return _page_active.is_valid() and bool(_page_active.call())


func _render_now() -> void:
	if _render.is_valid():
		_render.call()


## 客户端与宿主都由 shell 持有；这里只按需读取，不复制一份可失步的引用。
func _client() -> RocoEdgeLadderClient:
	return _client_provider.call() as RocoEdgeLadderClient if _client_provider.is_valid() else null


func _host() -> Variant: # dynamic: the shell's duck-typed host seam.
	return _host_provider.call() if _host_provider.is_valid() else null
