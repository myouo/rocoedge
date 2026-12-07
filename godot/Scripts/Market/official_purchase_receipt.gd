extends RefCounted
class_name RocoEdgeOfficialPurchaseReceipt

## What a purchase receipt tells the 集市 window: what the order delivered. The socket and
## CGI shop receipts have their own records because they also carry a balance.

## One delivered stack, exactly as the CGI receipt names it. The market has no item-name
## table of its own, so the row keeps the wire's identity fields instead of inventing a label.
class Reward:
	extends RefCounted

	var id: int
	var count: int
	var item_type: int

	func _init(reward_id: int, reward_count: int, reward_item_type: int) -> void:
		id = reward_id
		count = reward_count
		item_type = reward_item_type


var reward_count := 0
var rewards: Array[Reward] = []
