extends RocoEdgeSeriesPort
class_name RocoEdgeSeriesHostAdapter

## The production side of the series port: the one place that connects the extension's
## type-ladder signals and maps the window's commands onto the host. The connections go
## through `RocoEdgeHostBinding`, as every direct host seam does, so a reply that lands after
## the account or view moved on is dropped instead of drawn. `detach` is what a rebind calls.

var _host: RocoEdgeRuntimeHost = null
var _binding := RocoEdgeHostBinding.new()


func _init(host: RocoEdgeRuntimeHost) -> void:
	_host = host
	_binding.connect_to(host, &"type_ladder_state_changed", _on_state_changed)
	_binding.connect_to(host, &"type_ladder_request_failed", _on_request_failed)
	_binding.connect_to(host, &"type_ladder_score_exchange_ready", _on_score_exchange_ready)
	_binding.connect_to(host, &"type_ladder_exchange_shop_ready", _on_exchange_shop_ready)
	_binding.connect_to(host, &"type_ladder_exchange_completed", _on_exchange_completed)
	_binding.connect_to(host, &"type_ladder_recovery_completed", _on_recovery_completed)
	_binding.connect_to(host, &"type_ladder_battle_result_received", _on_battle_result_received)
	_binding.connect_to(host, &"type_ladder_season_reward_received", _on_season_reward_received)
	_binding.connect_to(host, &"recording_lineup_finished", _on_lineup_finished, CONNECT_DEFERRED)
	_binding.connect_to(host, &"session_command_failed", _on_command_failed, CONNECT_DEFERRED)


func detach() -> void:
	if _host == null:
		return
	_binding.disconnect_all()
	_host = null


func assets() -> Object:
	return _host


func snapshot() -> RocoEdgeTypeLadderSnapshot:
	return _host.type_ladder_snapshot()


func account_vip() -> Variant:
	# The role detail answers first; the pet session records the same fact while that
	# query is still in flight. The shell's snapshot is the window's fallback, not this
	# port's, so a port that exists always answers.
	if _host.account_role_detail_available():
		var detail := _host.account_role_detail()
		if detail != null:
			return bool(detail.is_vip())
	return bool(_host.pet_storage_capacity_vip())


func take_battle_result() -> bool:
	return _host.type_ladder_take_battle_result()


func refresh() -> bool:
	return _host.type_ladder_refresh()


func query_rank() -> bool:
	return _host.type_ladder_query_rank()


func query_shop() -> bool:
	return _host.type_ladder_exchange_query_shop()


func start_match(dynamic: bool) -> bool:
	return _host.type_ladder_start_match(dynamic)


func cancel_match() -> bool:
	return _host.type_ladder_cancel_match()


func recover_spirits() -> bool:
	return _host.type_ladder_recover_spirits()


func query_score_exchange() -> bool:
	return _host.type_ladder_query_score_exchange()


func exchange_item(kind: int, category_index: int) -> bool:
	return _host.type_ladder_exchange_item(kind, category_index)


func exchange_score(expected_medal: int, expected_mark: int) -> bool:
	return _host.type_ladder_exchange_score(expected_medal, expected_mark)


func query_season_reward() -> bool:
	return _host.type_ladder_query_season_reward()


func claim_season_reward() -> bool:
	return _host.type_ladder_claim_season_reward()


func apply_recording_lineup(recording_id: String, rival: bool) -> bool:
	var side := RocoEdgeRuntimeHost.LINEUP_RIVAL if rival else RocoEdgeRuntimeHost.LINEUP_MY
	return _host.recording_apply_lineup(recording_id, side).is_accepted()


func apply_spirit_lineup(spirit_ids: Array[int]) -> bool:
	return _host.spirit_apply_lineup(spirit_ids).is_accepted()


func pet_definition(spirit_id: int) -> RocoEdgePetDefinition:
	return _host.pet_definition(spirit_id)


func item_definition(item_id: int) -> RocoEdgeItemDefinition:
	return _host.item_definition(item_id)


# --- replies -----------------------------------------------------------------


func _on_state_changed() -> void:
	state_changed.emit()


func _on_request_failed(failure: RocoEdgeTypeLadderFailure) -> void:
	request_failed.emit(failure)


func _on_score_exchange_ready(preview: RocoEdgeTypeLadderScorePreview) -> void:
	score_exchange_ready.emit(preview)


func _on_exchange_shop_ready() -> void:
	exchange_shop_ready.emit()


func _on_exchange_completed() -> void:
	exchange_completed.emit()


func _on_recovery_completed() -> void:
	recovery_completed.emit()


func _on_battle_result_received(result: RocoEdgeTypeLadderBattleResult) -> void:
	battle_result_received.emit(result)


func _on_season_reward_received() -> void:
	season_reward_received.emit()


func _on_lineup_finished(success: bool, message: String) -> void:
	lineup_finished.emit(success, message)


func _on_command_failed(
		_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	if operation in [RocoEdgeRequestOperation.COMBAT_RECORDING_APPLY_LINEUP,
			RocoEdgeRequestOperation.SPIRIT_APPLY_LINEUP]:
		lineup_failed.emit(str(error.message()))
