extends Node
class_name RocoEdgeLadderClient

## Thin presentation adapter for the runtime-owned ladder state.
## It submits RuntimeCommands and never stores ladder responses locally.

signal changed
signal exchange_refreshed
## A shop read the runtime asked for but the host refused at submission time. It has no
## `RocoEdgeLadderFailure` payload because no request ever reached the backend.
signal exchange_refresh_failed(message: String)
signal score_preview_ready(badge_count: int, score: int, convertible_count: int)
signal request_failed(failure: RocoEdgeLadderFailure)
## A successful `ladder_season_reward?cmd=0` reply. The array holds the typed
## `RocoEdgeLadderSeasonRewardClaimItem` values; empty is valid because the grant
## is also mailed.
signal season_reward_claimed(rewards: Array[RocoEdgeLadderSeasonRewardClaimItem])
## History copy replies travel through this client too: the panels no longer read the
## runtime host's lineup commands or `session_command_failed` directly.
signal lineup_copy_finished(success: bool, message: String)
signal copy_request_failed(id: int, operation: int, error: RocoEdgeRuntimeError)

var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()


func bind(runtime_host: Variant) -> void:
	if _host == runtime_host:
		return
	unbind()
	_host = runtime_host
	if _host != null:
		_binding.connect_to(_host, &"ladder_state_changed", _on_runtime_ladder_changed)
		_binding.connect_to(_host, &"ladder_request_failed", _on_request_failed, CONNECT_DEFERRED)
		_binding.connect_to(_host, &"ladder_score_exchange_ready", _on_score_preview)
		_binding.connect_to(_host, &"ladder_exchange_shop_ready", _on_exchange_refreshed)
		if _host.has_signal("ladder_season_reward_claimed"):
			_binding.connect_to(_host, &"ladder_season_reward_claimed", _on_season_reward_claimed)
		if _host.has_signal("recording_lineup_finished"):
			_binding.connect_to(_host, &"recording_lineup_finished", _on_lineup_finished, CONNECT_DEFERRED)
		if _host.has_signal("session_command_failed"):
			_binding.connect_to(_host, &"session_command_failed", _on_copy_request_failed, CONNECT_DEFERRED)


func unbind() -> void:
	_unbind_host()


func _unbind_host() -> void:
	_binding.disconnect_all()
	_host = null


func _exit_tree() -> void:
	unbind()


func snapshot() -> RocoEdgeLadderSnapshot:
	return _host.ladder_snapshot() if _host != null else null


func phase() -> int:
	var state := snapshot()
	return int(state.phase) if state != null else RocoEdgeLadderPhase.IDLE


func refresh() -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "refresh"): return false
	return _host.ladder_refresh()


func query_rank() -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "query_rank"): return false
	return _host.ladder_query_rank()


func query_rewards() -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "query_rewards"): return false
	return _host.ladder_query_rewards()


func claim_season_reward() -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "claim_season_reward"): return false
	return _host.ladder_claim_season_reward()


func start_match(fight_type := 0) -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "start_match"): return false
	return _host.ladder_start_match(fight_type)


func cancel_match() -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "cancel_match"): return false
	return _host.ladder_cancel_match()


func give_up_task(index: int) -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "give_up_task"): return false
	return _host.ladder_give_up_task(index)


func query_exchange_shop() -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "query_exchange_shop"): return false
	return _host.ladder_exchange_query_shop()


func exchange_item(category: int, server_index: int) -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "exchange_item"): return false
	return _host.ladder_exchange_item(int(category), server_index)


func query_score_exchange() -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "query_score_exchange"): return false
	return _host.ladder_query_score_exchange()


func convert_score(badge_count: int, score: int) -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "convert_score"): return false
	return _host.ladder_convert_score(badge_count, score)


## A local history read is still in flight. The retry button uses this to stay disabled
## until the runtime answers, without the panels reaching into `pending_operation`.
func history_pending() -> bool:
	return _host != null and _host.pending_operation(RocoEdgeRequestOperation.LADDER_QUERY_STATUS)


func apply_recording_lineup(id: String, side: int) -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "复制阵容"): return false
	return _host.recording_apply_lineup(id, side).is_accepted()


func apply_spirit_lineup(species: Array[int]) -> bool:
	if not RocoEdgeHostBinding.require_host(_host, self, "复制阵容"): return false
	return _host.spirit_apply_lineup(species).is_accepted()


func _on_runtime_ladder_changed() -> void:
	var state := snapshot()
	if state != null and state.exchange_refresh and not query_exchange_shop():
		# The runtime decided the shop needs a fresh read. Keep the existing list and
		# report the refusal; clearing it here would misrepresent an unread shop as empty.
		exchange_refresh_failed.emit("兑换商店请求未能提交，请稍后重试。")
	changed.emit()


func _on_score_preview(preview: RocoEdgeLadderScoreExchangePreview) -> void:
	score_preview_ready.emit(preview.badge_count(), preview.score(), preview.convertible_count())


func _on_exchange_refreshed() -> void:
	exchange_refreshed.emit()
	changed.emit()


func _on_season_reward_claimed(rewards: Array[RocoEdgeLadderSeasonRewardClaimItem]) -> void:
	if _host != null: season_reward_claimed.emit(rewards)


func _on_request_failed(failure: RocoEdgeLadderFailure) -> void:
	if _host != null: request_failed.emit(failure)


func _on_lineup_finished(success: bool, message: String) -> void:
	if _host != null: lineup_copy_finished.emit(success, message)


func _on_copy_request_failed(id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	if _host != null: copy_request_failed.emit(id, operation, error)
