extends RocoEdgeCatalogCard
class_name RocoEdgeCatalogSpiritOfferCard


## A 特殊宠物 offer. It is bought by its own server handle, which is not the icon id on the card.

var _offer_index := 0


func _init(presentation: RocoEdgeCatalogPresentation, pricing: RocoEdgeCatalogPricing,
		offer_index: int) -> void:
	super(presentation, pricing)
	_offer_index = offer_index


static func create(presentation: RocoEdgeCatalogPresentation,
		pricing: RocoEdgeCatalogPricing, offer_index: int) -> RocoEdgeCatalogSpiritOfferCard:
	return RocoEdgeCatalogSpiritOfferCard.new(presentation, pricing, offer_index)


func offer_index() -> int:
	return _offer_index
