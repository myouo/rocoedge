extends RefCounted
class_name RocoEdgeCatalogBar


## One sub-bar of a catalog window: the node it is authored under, the first-level shelf a press
## on one of its tabs opens, and the tags those tabs select in authored order. Row `k` of the
## bar's plate is tab `k - 1`.
var name: String
var top: int
var tags: Array[int]


func _init(bar_name: String, bar_top: int, bar_tags: Array[int]) -> void:
	name = bar_name
	top = bar_top
	tags = bar_tags
