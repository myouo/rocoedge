extends RefCounted
class_name RocoEdgeGiftPort

## The three 礼包 leaves' shared host contract. Each leaf reads one board and sends its own
## read/claims; the production adapter is the only GDScript that sees the extension's native
## gift records, and a check binds its own stand-in to the same port.
##
## One port class serves all three leaves, but each leaf owns its own adapter instance: a leaf's
## `bind(null)` detaches only its own host observations, the way every other typed window does.
##
## The replies stay `RefCounted` because the three windows read them duck-typed and their checks
## build their own records; a GDScript mirror here would not narrow anything the windows use.
## `session_command_failed` keeps the host's full triple because every leaf filters it by
## `RocoEdgeRequestOperation`; the request id is part of the shared signal, not this window's.

signal gift_daily_login_ready(status: RefCounted)
signal gift_daily_login_claimed(claim: RefCounted)
signal gift_cumulative_reward_claimed(claim: RefCounted)
signal gift_online_time_ready(status: RefCounted)
signal gift_online_time_claimed(claim: RefCounted)
signal gift_consumption_ready(status: RefCounted)
signal gift_consumption_claimed(claim: RefCounted)
signal session_command_failed(id: int, operation: int, error: RocoEdgeRuntimeError)
signal account_state_changed


func account_session_online() -> bool:
	return true


## Drop the adapter's own connections to the host. The leaf calls this before it lets go of the
## port, because the host would otherwise keep the adapter alive through its signals.
func detach() -> void:
	pass


func gift_daily_login_pending() -> bool:
	return false


func gift_request_daily_login(_channel: int) -> bool:
	return false


func gift_claim_daily_login() -> RocoEdgeRequestAdmission:
	return null


func gift_claim_cumulative_reward(_channel: int, _reward_index: int) -> RocoEdgeRequestAdmission:
	return null


func gift_online_time_pending() -> bool:
	return false


func gift_request_online_time() -> bool:
	return false


func gift_claim_online_time() -> RocoEdgeRequestAdmission:
	return null


func gift_request_consumption() -> bool:
	return false


func gift_claim_consumption(_tier_index: int) -> RocoEdgeRequestAdmission:
	return null
