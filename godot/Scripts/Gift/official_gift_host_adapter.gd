extends RocoEdgeGiftPort
class_name RocoEdgeGiftHostAdapter

## The production side of the gift port: the one place that connects the extension's 礼包
## signals and maps the three leaves' commands onto the host. The connections go through
## `RocoEdgeHostBinding`, as every direct host seam does, so a reply that lands after the account
## or view moved on is dropped instead of drawn. `detach` is what a leaf's rebind or unbind calls.

var _host: RocoEdgeRuntimeHost = null
var _binding := RocoEdgeHostBinding.new()


func _init(host: RocoEdgeRuntimeHost) -> void:
	_host = host
	_binding.connect_to(host, &"gift_daily_login_ready", _on_daily_login_ready)
	_binding.connect_to(host, &"gift_daily_login_claimed", _on_daily_login_claimed)
	_binding.connect_to(host, &"gift_cumulative_reward_claimed", _on_cumulative_reward_claimed)
	_binding.connect_to(host, &"gift_online_time_ready", _on_online_time_ready)
	_binding.connect_to(host, &"gift_online_time_claimed", _on_online_time_claimed)
	_binding.connect_to(host, &"gift_consumption_ready", _on_consumption_ready)
	_binding.connect_to(host, &"gift_consumption_claimed", _on_consumption_claimed)
	_binding.connect_to(host, &"session_command_failed", _on_command_failed)
	_binding.connect_to(host, &"account_state_changed", _on_account_state_changed)


func detach() -> void:
	if _host == null:
		return
	_binding.disconnect_all()
	_host = null


func gift_daily_login_pending() -> bool:
	return _host.gift_daily_login_pending()


func gift_request_daily_login(channel: int) -> bool:
	return _host.gift_request_daily_login(channel)


func gift_claim_daily_login() -> RocoEdgeRequestAdmission:
	return _host.gift_claim_daily_login()


func gift_claim_cumulative_reward(channel: int, reward_index: int) -> RocoEdgeRequestAdmission:
	return _host.gift_claim_cumulative_reward(channel, reward_index)


func gift_online_time_pending() -> bool:
	return _host.gift_online_time_pending()


func gift_request_online_time() -> bool:
	return _host.gift_request_online_time()


func gift_claim_online_time() -> RocoEdgeRequestAdmission:
	return _host.gift_claim_online_time()


func gift_request_consumption() -> bool:
	return _host.gift_request_consumption()


func gift_claim_consumption(tier_index: int) -> RocoEdgeRequestAdmission:
	return _host.gift_claim_consumption(tier_index)


# --- replies -----------------------------------------------------------------


func _on_daily_login_ready(status: RocoEdgeGiftDailyLogin) -> void:
	gift_daily_login_ready.emit(status)


func _on_daily_login_claimed(claim: RocoEdgeGiftClaim) -> void:
	gift_daily_login_claimed.emit(claim)


func _on_cumulative_reward_claimed(claim: RocoEdgeGiftCumulativeClaim) -> void:
	gift_cumulative_reward_claimed.emit(claim)


func _on_online_time_ready(status: RocoEdgeGiftOnlineTime) -> void:
	gift_online_time_ready.emit(status)


func _on_online_time_claimed(claim: RocoEdgeGiftOnlineTimeClaim) -> void:
	gift_online_time_claimed.emit(claim)


func _on_consumption_ready(status: RocoEdgeGiftConsumption) -> void:
	gift_consumption_ready.emit(status)


func _on_consumption_claimed(claim: RocoEdgeGiftConsumptionClaim) -> void:
	gift_consumption_claimed.emit(claim)


func _on_command_failed(
		id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	session_command_failed.emit(id, operation, error)


func account_session_online() -> bool:
	return _host != null and _host.account_session_online()


func _on_account_state_changed() -> void:
	account_state_changed.emit()
