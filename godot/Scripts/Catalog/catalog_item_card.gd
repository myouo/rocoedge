extends RocoEdgeCatalogCard
class_name RocoEdgeCatalogItemCard


## A shop item: the one card that carries the item type, the item id and the token its shelf pays
## with. A suit's parts are item cards because the parts sheet sends them as items; a market
## component is not one, because it has no purchase of its own.

var _item_type := 0
var _item_id := 0
var _pays_with := 0


func _init(presentation: RocoEdgeCatalogPresentation, pricing: RocoEdgeCatalogPricing,
		item_type: int, item_id: int, pays_with: int) -> void:
	super(presentation, pricing)
	_item_type = item_type
	_item_id = item_id
	_pays_with = pays_with


static func create(presentation: RocoEdgeCatalogPresentation,
		pricing: RocoEdgeCatalogPricing, item_type: int, item_id: int,
		pays_with: int) -> RocoEdgeCatalogItemCard:
	return RocoEdgeCatalogItemCard.new(presentation, pricing, item_type, item_id, pays_with)


## The wire item type: the batch's own type and the suit sheet's fragment fork read it.
func item_type() -> int:
	return _item_type


## The id a purchase goes out by, kept apart from the presentation's icon id even where the two
## host records happen to send the same number.
func item_id() -> int:
	return _item_id


## Which payment kind pays for this card, off the native shared projection.
func pays_with() -> int:
	return _pays_with
