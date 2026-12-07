extends RefCounted
class_name RocoEdgeShellLadderOrchestration

## 天梯页的编排：刷新、查询弹层、匹配/取消、兑换与失败落点。
## 页面切换仍归 shell；这里只发信号表示「该回选服页重连」，不直接改 `_page`。
## 宿主和客户端都由 shell 持有，这里按需读取，换绑时不保存第二份引用。

signal reconnect_requested(authenticated: bool)

var _panels: RocoEdgeOfficialLadderPanels = null
var _failure: RocoEdgeLadderFailurePanel = null
var _notice: RocoEdgeOfficialStorageExchangePanel = null
var _client_provider := Callable()
var _host_provider := Callable()
var _render := Callable()
var _page_active := Callable()
var _notice_recovery := RocoEdgeLadderFailurePanel.Recovery.NONE
var _season_reward_prompted := false


func setup(
	panels: RocoEdgeOfficialLadderPanels,
	failure: RocoEdgeLadderFailurePanel,
	notice: RocoEdgeOfficialStorageExchangePanel,
	client_provider: Callable,
	host_provider: Callable,
	render: Callable,
	page_active: Callable
) -> void:
	_panels = panels
	_failure = failure
	_notice = notice
	_client_provider = client_provider
	_host_provider = host_provider
	_render = render
	_page_active = page_active


## 宿主换绑：提示条里的恢复项属于上一个宿主，下一次失败会重新填。
func reset_for_unbind() -> void:
	_notice_recovery = RocoEdgeLadderFailurePanel.Recovery.NONE
	_season_reward_prompted = false


## 身份切换：上一位玩家的失败恢复项不再属于当前页面。
func reset_for_identity_change() -> void:
	_notice_recovery = RocoEdgeLadderFailurePanel.Recovery.NONE
	_season_reward_prompted = false


## 进入天梯页的第一次读；拒绝不派发也不回报，所以拒绝原因由这里写在提示条上。
func enter_ladder() -> void:
	_season_reward_prompted = false
	var client := _client()
	if client == null:
		return
	if not bool(client.refresh()):
		show_notice("天梯数据请求未能提交，请稍后重试。", RocoEdgeLadderFailurePanel.Recovery.REFRESH)


## 天梯 0x0B0514 返回 seasonRewardFlag == 1 时主动拉取 0x0B0516 并提示玩家。
func maybe_prompt_season_reward(status: RocoEdgeLadderStatus) -> void:
	if _season_reward_prompted or status == null or not bool(status.season_reward_available):
		return
	if not _is_active():
		return
	_season_reward_prompted = true
	var client := _client()
	if client != null:
		client.query_rewards()
	show_notice("检测到未领取的天梯赛季奖励，已为你读取奖励信息。请打开赛季奖励页查看（如需领取请在官方端确认）。")


func retry_history() -> void:
	var client := _client()
	if client != null and not bool(client.refresh()):
		_panels.history_request_failed("读取请求未能提交，请稍后重试。")


func task_give_up(index: int) -> void:
	var client := _client()
	if client != null and not bool(client.give_up_task(index)):
		show_notice("任务刷新请求未能提交，请稍后重试。")


func exchange(category: RocoEdgeOfficialLadderPanels.ExchangeCategory, server_index: int) -> void:
	var client := _client()
	if client != null and not bool(client.exchange_item(category, server_index)):
		_panels.exchange_request_failed("兑换请求未能提交，请稍后重试。")


func score_exchange_query() -> void:
	var client := _client()
	if client != null and not bool(client.query_score_exchange()):
		_panels.exchange_request_failed("梦想徽章查询未能提交，请稍后重试。")


func score_exchange(badge_count: int, score: int) -> void:
	var client := _client()
	if client != null and not bool(client.convert_score(badge_count, score)):
		_panels.exchange_request_failed("积分兑换请求未能提交，请稍后重试。")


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
	_panels.open(modal)
	if not refusal.is_empty():
		show_notice(refusal)


func on_exchange_refresh_failed(message: String) -> void:
	if not _is_active():
		return
	if _panels.current_page() == RocoEdgeOfficialLadderPanels.Page.EXCHANGE:
		_panels.exchange_request_failed(message)
	else:
		show_notice(message)


func on_failure(failure: RocoEdgeLadderFailure) -> void:
	if not _is_active():
		return
	var host: Variant = _host()
	if host == null:
		return
	# An exchange refusal keeps its line inside the exchange page; the same
	# failure then flows into the normal notice/panel split below.
	if _panels.current_page() == RocoEdgeOfficialLadderPanels.Page.EXCHANGE \
			and not host.pending_operation(RocoEdgeRequestOperation.LADDER_CONVERT_SCORE) \
			and not host.pending_operation(RocoEdgeRequestOperation.LADDER_EXCHANGE_ITEM):
		_panels.exchange_request_failed(str(failure.message()))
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
	_panels.open(RocoEdgeOfficialLadderPanels.Page.MATCH_FAIL)


func show_notice(message: String, recovery := RocoEdgeLadderFailurePanel.Recovery.NONE) -> void:
	_failure.close()
	_notice_recovery = recovery
	_notice.open(message, false, RocoEdgeShellLadderFlow.confirmation_action(recovery))


func close_notice(confirmed: bool) -> void:
	_notice.close()
	var recovery := _notice_recovery
	_notice_recovery = RocoEdgeLadderFailurePanel.Recovery.NONE
	if not confirmed:
		return
	var host: Variant = _host()
	var client := _client()
	if host == null or client == null or _panels == null or not RocoEdgeHostBinding.require_host(host, _panels, "close_ladder_notice"):
		return
	if RocoEdgeShellLadderFlow.retries_read(recovery):
		# The user just asked for this retry: if the host refuses it too, the notice
		# closes and the page keeps showing whatever it showed before, so put the
		# notice back with the same retry on it.
		if not RocoEdgeShellLadderFlow.retry(client, recovery):
			show_notice("天梯数据请求未能提交，请稍后重试。", recovery)
	elif recovery == RocoEdgeLadderFailurePanel.Recovery.RECONNECT:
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
