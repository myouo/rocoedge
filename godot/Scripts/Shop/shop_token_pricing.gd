extends RefCounted
class_name RocoEdgeShopTokenPricing

## The profile's token arithmetic, behind a typed answer. The production implementation binds the
## native VIP profile; a fixture supplies the same three answers. The base class holds no record
## and therefore says so rather than reporting a balance of zero.

func balance(_pays_with: int) -> RocoEdgeCatalogQuote:
	return RocoEdgeCatalogQuote.not_quotable()


func cost(_pays_with: int, _price: int) -> RocoEdgeCatalogQuote:
	return RocoEdgeCatalogQuote.not_quotable()


func remainder(_pays_with: int, _price: int) -> RocoEdgeCatalogQuote:
	return RocoEdgeCatalogQuote.not_quotable()
