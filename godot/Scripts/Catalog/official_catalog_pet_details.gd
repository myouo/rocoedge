extends RefCounted
class_name RocoEdgeCatalogPetDetails

## The encyclopedia block that sits beside a species' stats. The shared definition leaves some
## fields genuinely blank, so an absent one stays an empty string and the view draws its own
## placeholder.

var group := ""
var height := ""
var weight := ""
var hobby := ""
var color := ""
var description := ""
var evolution := ""
var base_stats: RocoEdgeCatalogBaseStats


func _init(
	details_group: String,
	details_height: String,
	details_weight: String,
	details_hobby: String,
	details_color: String,
	details_description: String,
	details_evolution: String,
	details_base_stats: RocoEdgeCatalogBaseStats
) -> void:
	group = details_group
	height = details_height
	weight = details_weight
	hobby = details_hobby
	color = details_color
	description = details_description
	evolution = details_evolution
	base_stats = details_base_stats


static func empty() -> RocoEdgeCatalogPetDetails:
	return RocoEdgeCatalogPetDetails.new(
		"", "", "", "", "", "", "", RocoEdgeCatalogBaseStats.empty()
	)
