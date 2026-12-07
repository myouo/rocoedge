extends RocoEdgeCatalogCard
class_name RocoEdgeCatalogMarketComponentCard


## A 洛克贝集市 component's cell. It is drawn and summed on its entry's sheet, and it deliberately
## has no purchase method: the entry is what a purchase goes out by, so a component can never fall
## through to an ordinary item order of its own.

static func create(presentation: RocoEdgeCatalogPresentation,
		pricing: RocoEdgeCatalogPricing) -> RocoEdgeCatalogMarketComponentCard:
	return RocoEdgeCatalogMarketComponentCard.new(presentation, pricing)
