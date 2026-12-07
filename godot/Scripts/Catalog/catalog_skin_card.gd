extends RocoEdgeCatalogCard
class_name RocoEdgeCatalogSkinCard


## A 宠物外观. It is bought by its skin id through the CGI leg, and it has no item type, parts or
## quantity rule of its own.

var _skin_id := 0


func _init(presentation: RocoEdgeCatalogPresentation, pricing: RocoEdgeCatalogPricing,
		skin_id: int) -> void:
	super(presentation, pricing)
	_skin_id = skin_id


static func create(presentation: RocoEdgeCatalogPresentation,
		pricing: RocoEdgeCatalogPricing, skin_id: int) -> RocoEdgeCatalogSkinCard:
	return RocoEdgeCatalogSkinCard.new(presentation, pricing, skin_id)


func skin_id() -> int:
	return _skin_id
