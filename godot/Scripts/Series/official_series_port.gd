extends RefCounted
class_name RocoEdgeSeriesPort

## The series window's typed seam. Everything it asks or listens for goes through this port;
## the adapter behind it is the only GDScript that reads the extension's type-ladder surface.
##
## The records stay the extension's own: unlike mail's replies, the window walks the nested
## status, rank, shop and result records directly, so a parallel GDScript mirror would only
## add a translation layer without narrowing anything. Commands are bool as the host reports
## them -- accepted, not completed. The two lineup commands are the only ones whose admission
## the window inspects.
##
## Null is the host-less mode the static scene still runs in; every default below is that
## mode's answer.

signal state_changed
signal request_failed(failure: RocoEdgeTypeLadderFailure)
signal score_exchange_ready(preview: RocoEdgeTypeLadderScorePreview)
signal exchange_shop_ready
signal exchange_completed
signal recovery_completed
signal battle_result_received(result: RocoEdgeTypeLadderBattleResult)
signal season_reward_received
signal lineup_finished(success: bool, message: String)
## A lineup command refused before the deferred `lineup_finished` could report it. The adapter
## filters `session_command_failed` down to the two lineup operations the window starts.
signal lineup_failed(message: String)


func detach() -> void:
	pass


## The asset surface the window hands to `RocoEdgeOfficialRemoteImage`. Asset work stays on
## the host; the port only carries it, the way the mail port does.
func assets() -> Object:
	return null


func snapshot() -> RocoEdgeTypeLadderSnapshot:
	return null


## The live account VIP fact, or null when this port has no source for it. The shell's
## account snapshot is the caller's fallback, not the port's.
func account_vip() -> Variant:
	return null


func take_battle_result() -> bool:
	return false


func refresh() -> bool:
	return false


func query_rank() -> bool:
	return false


func query_shop() -> bool:
	return false


func start_match(_dynamic: bool) -> bool:
	return false


func cancel_match() -> bool:
	return false


func recover_spirits() -> bool:
	return false


func query_score_exchange() -> bool:
	return false


func exchange_item(_kind: int, _category_index: int) -> bool:
	return false


func exchange_score(_expected_medal: int, _expected_mark: int) -> bool:
	return false


func query_season_reward() -> bool:
	return false


func claim_season_reward() -> bool:
	return false


func apply_recording_lineup(_recording_id: String, _rival: bool) -> bool:
	return false


func apply_spirit_lineup(_spirit_ids: Array[int]) -> bool:
	return false


func pet_definition(_spirit_id: int) -> RocoEdgePetDefinition:
	return null


func item_definition(_item_id: int) -> RocoEdgeItemDefinition:
	return null
