extends RefCounted
class_name RocoEdgeCatalogTotals


## The two sums a ticked sheet charges: the price in the player's currency and the VIP price.
## They used to be the components of a `Vector2i`, which said neither what it held nor which
## currency it was in. A part with no normalized price makes the whole sum unavailable rather than
## contributing a zero the confirmation line would draw as a total.
class PartsTotals:
	var price: int
	var vip_price: int
	var available: bool
	var reason: String

	func _init(total_price: int, total_vip_price: int, is_available: bool, why: String) -> void:
		price = total_price
		vip_price = total_vip_price
		available = is_available
		reason = why

	static func total(total_price: int, total_vip_price: int) -> PartsTotals:
		return PartsTotals.new(total_price, total_vip_price, true, "")

	static func unavailable(why: String) -> PartsTotals:
		return PartsTotals.new(0, 0, false, why)


## The 商城's parts are item cards and the 集市's are component cards; the two concrete entry
## points keep each sheet's element type and meet in one sum.
static func chosen_items(parts: Array[RocoEdgeCatalogItemCard],
		chosen: Dictionary[int, bool]) -> PartsTotals:
	var cards: Array[RocoEdgeCatalogCard] = []
	cards.assign(parts)
	return _sum(cards, chosen)


static func chosen_components(parts: Array[RocoEdgeCatalogMarketComponentCard],
		chosen: Dictionary[int, bool]) -> PartsTotals:
	var cards: Array[RocoEdgeCatalogCard] = []
	cards.assign(parts)
	return _sum(cards, chosen)


## A tick is an index into the whole shelf rather than into the current page, so the total spans
## pages; the drawn total and the charge both read it, so one cannot disagree with the other.
static func _sum(cards: Array[RocoEdgeCatalogCard],
		chosen: Dictionary[int, bool]) -> PartsTotals:
	var price := 0
	var vip_price := 0
	for index in chosen:
		if index < cards.size():
			var priced := cards[index].price()
			if priced == null:
				return PartsTotals.unavailable(RocoEdgeCatalogQuote.NOT_QUOTABLE)
			price += priced.normal()
			vip_price += priced.wire_vip()
	return PartsTotals.total(price, vip_price)
