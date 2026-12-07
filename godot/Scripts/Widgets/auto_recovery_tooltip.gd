extends "res://Scripts/Widgets/official_item_tooltip.gd"

## H5 uses COMBAT_ITEMS above the target. The inherited 150/750 ms delays
## include its 50 ms admission, 100 ms bubble timer, and 600 ms touch hold.
func _placement_mode() -> RocoEdgeTooltipBubble.Placement:
	return RocoEdgeTooltipBubble.Placement.ABOVE_CENTERED
