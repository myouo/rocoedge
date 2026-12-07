extends RocoEdgeCatalogCard
class_name RocoEdgeCatalogSuitCard


## A shop suit. Its own price is the bay's display line; its 购买 opens the parts sheet, so the
## card carries parts and no item type, token or handle of its own. The parts are item cards
## because the sheet sends items by type and id.

var _parts: Array[RocoEdgeCatalogItemCard]


func _init(presentation: RocoEdgeCatalogPresentation, pricing: RocoEdgeCatalogPricing,
		parts: Array[RocoEdgeCatalogItemCard]) -> void:
	super(presentation, pricing)
	_parts = parts


static func create(presentation: RocoEdgeCatalogPresentation,
		pricing: RocoEdgeCatalogPricing,
		parts: Array[RocoEdgeCatalogItemCard]) -> RocoEdgeCatalogSuitCard:
	return RocoEdgeCatalogSuitCard.new(presentation, pricing, parts)


func parts() -> Array[RocoEdgeCatalogItemCard]:
	return _parts
