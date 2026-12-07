extends RefCounted
class_name RocoEdgeCatalogPresentation


## The narrow set of values every catalog card draws, and nothing about buying.
##
## A card composes one of these, so the same name, icon and countdown can be painted for every
## shelf without any of the purchase data -- a gift's window, a market entry's sale counters or a
## suit's parts -- becoming a field the other variants have to leave at a meaningless zero.

var name := ""
var tips := ""
## The loader the icon resolves through, already dispatched by the host.
var icon_kind := 0
var icon_id := 0
var begin := 0
var end := 0
var hot := 0


func _init(card_name: String, card_tips: String, loader: int, id: int, begin_time: int,
		end_time: int, hot_flag: int) -> void:
	name = card_name
	tips = card_tips
	icon_kind = loader
	icon_id = id
	begin = begin_time
	end = end_time
	hot = hot_flag
