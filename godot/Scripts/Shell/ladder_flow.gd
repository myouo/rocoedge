extends RefCounted
class_name RocoEdgeShellLadderFlow

## 天梯失败的落点与重发映射。失败本身是 `RocoEdgeLadderFailure`，这里只回答
## 「哪条失败走面板、哪条走提示条」「提示条上该是重试还是确认」「确认后重发哪条读取」。
## 宿主命令仍由 `official_shell.gd` 发出，订阅与延迟 flag 也留在那里。

## 一次读取重试的恢复项：它们共用同一个提示条，确认后重发对应的读取。
const READ_RETRIES: Array[int] = [
	RocoEdgeLadderFailurePanel.Recovery.REFRESH,
	RocoEdgeLadderFailurePanel.Recovery.RANK,
	RocoEdgeLadderFailurePanel.Recovery.REWARDS,
	RocoEdgeLadderFailurePanel.Recovery.EXCHANGE_SHOP,
	RocoEdgeLadderFailurePanel.Recovery.SCORE_PREVIEW,
]

## 取消或重开匹配要玩家自己决定，走失败面板；其余失败只有一行话，走提示条。
static func shows_panel(recovery: int) -> bool:
	return recovery in [
		RocoEdgeLadderFailurePanel.Recovery.MATCH,
		RocoEdgeLadderFailurePanel.Recovery.CANCEL,
	]


static func retries_read(recovery: int) -> bool:
	return recovery in READ_RETRIES


## 提示条的按钮：能重发读取的是 RETRY，其余只是一条确认。
static func confirmation_action(recovery: int) -> int:
	return (
		RocoEdgeOfficialStorageExchangePanel.ConfirmationAction.RETRY
		if retries_read(recovery)
		else RocoEdgeOfficialStorageExchangePanel.ConfirmationAction.CONFIRM
	)


## 面板里的一次查询。返回要在提示条上说的拒绝原因；空串表示请求已经提交，
## 或这个页面本来就没有自己的读取。页面类型由面板的边界统一解析。
static func query_modal(client: RocoEdgeLadderClient, modal: int) -> String:
	if client == null:
		return ""
	match modal:
		RocoEdgeOfficialLadderPanels.Page.RANK:
			return "" if client.query_rank() else "排行数据请求未能提交，请稍后重试。"
		RocoEdgeOfficialLadderPanels.Page.REWARD:
			return "" if client.query_rewards() else "奖励数据请求未能提交，请稍后重试。"
		RocoEdgeOfficialLadderPanels.Page.EXCHANGE:
			return "" if client.query_exchange_shop() else "兑换商店请求未能提交，请稍后重试。"
	return ""


## 重发一条读取；返回宿主是否接受。未知恢复项不发。
static func retry(client: RocoEdgeLadderClient, recovery: int) -> bool:
	if client == null:
		return false
	match recovery:
		RocoEdgeLadderFailurePanel.Recovery.REFRESH:
			return client.refresh()
		RocoEdgeLadderFailurePanel.Recovery.RANK:
			return client.query_rank()
		RocoEdgeLadderFailurePanel.Recovery.REWARDS:
			return client.query_rewards()
		RocoEdgeLadderFailurePanel.Recovery.EXCHANGE_SHOP:
			return client.query_exchange_shop()
		RocoEdgeLadderFailurePanel.Recovery.SCORE_PREVIEW:
			return client.query_score_exchange()
	return false
