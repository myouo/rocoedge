extends RefCounted
class_name RocoEdgeCatalogPresentation


## The narrow set of values every catalog card draws, and nothing about buying.
##
## A card composes one of these, so the same name, icon and countdown can be painted for every
## shelf without any of the purchase data -- a gift's window, a market entry's sale counters or a
## suit's parts -- becoming a field the other variants have to leave at a meaningless zero.
##
## The promotion fields are the shared host projection: no card compares a raw protocol flag to
## decide its badge, price row, countdown or VIP gate.

var name := ""
var tips := ""
## The host's typed icon resource; null means the host could not project an icon key.
var icon_key: RocoEdgeResourceKey = null
## The id the bay's suit poster or pet preview resolves; icons come from `icon_key`.
var icon_id := 0
var begin := 0
var end := 0
var badge_frame := 0
var vip_exclusive := false
var limited_time := false
var show_price := true
var promotion_supported := true
var unsupported_hot_flag := 0


func _init(card_name: String, card_tips: String, card_icon_key: RocoEdgeResourceKey, id: int,
		begin_time: int, end_time: int, card_badge_frame: int, card_vip_exclusive: bool,
		card_limited_time: bool, card_show_price: bool,
		card_promotion_supported: bool, card_unsupported_hot_flag: int) -> void:
	name = card_name
	tips = card_tips
	icon_key = card_icon_key
	icon_id = id
	begin = begin_time
	end = end_time
	badge_frame = card_badge_frame
	vip_exclusive = card_vip_exclusive
	limited_time = card_limited_time
	show_price = card_show_price
	promotion_supported = card_promotion_supported
	unsupported_hot_flag = card_unsupported_hot_flag
