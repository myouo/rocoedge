extends RefCounted
class_name RocoEdgeOfficialLadderPanelsSnapshot

## The ladder slice the archived popups draw. The shell reads the host and ladder client once
## and hands the panels this record.

var display_name: String
var own_uin: int
var task_pending: bool
var ladder: RocoEdgeLadderStatus
var rank: RocoEdgeLadderRank
var rewards: RocoEdgeLadderRewards
var exchange: RocoEdgeLadderExchangeShop


func _init(
	snapshot_display_name: String,
	snapshot_own_uin: int,
	snapshot_task_pending: bool,
	snapshot_ladder: RocoEdgeLadderStatus,
	snapshot_rank: RocoEdgeLadderRank,
	snapshot_rewards: RocoEdgeLadderRewards,
	snapshot_exchange: RocoEdgeLadderExchangeShop
) -> void:
	display_name = snapshot_display_name
	own_uin = snapshot_own_uin
	task_pending = snapshot_task_pending
	ladder = snapshot_ladder
	rank = snapshot_rank
	rewards = snapshot_rewards
	exchange = snapshot_exchange
