extends RefCounted
class_name RocoEdgeCatalogUnitPrice

## The unit-price question for one card. Production binds it to the native price projection, which
## owns the normalized price and the choice between ordinary and VIP; a fixture supplies the same
## answer. The base class says "not quotable" rather than silently choosing the ordinary price.

## A unit price read from the native projection that produced this card's price.
class FromProjection extends RocoEdgeCatalogUnitPrice:
	var _projection: RocoEdgeCatalogPriceProjection

	func _init(projection: RocoEdgeCatalogPriceProjection) -> void:
		_projection = projection

	func quote(is_vip: bool, count: int) -> RocoEdgeCatalogQuote:
		return RocoEdgeCatalogQuote.quoted(int(_projection.unit_price(is_vip)) * count)


func quote(_is_vip: bool, _count: int) -> RocoEdgeCatalogQuote:
	return RocoEdgeCatalogQuote.not_quotable()
