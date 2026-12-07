extends RefCounted
class_name RocoEdgeCatalogPricing

## One card's pricing answer: its normalized price and, where the shelf sells in quantity, the rule
## that caps the stepper. The provider owns everything both answers need, so the price and the
## ceiling cannot come from different records or outlive the record they came from.
##
## A leg that has no price data constructs `unavailable`, and every question it is asked returns a
## reason. There is no fallback to a normal price, to one unit, or to zero.

var _price: RocoEdgeCatalogPrice = null
var _ceiling: RocoEdgeCatalogCeiling = null
var _reason := ""


func _init(price: RocoEdgeCatalogPrice, ceiling: RocoEdgeCatalogCeiling, reason: String) -> void:
	_price = price
	_ceiling = ceiling
	_reason = reason


static func create(price: RocoEdgeCatalogPrice,
		ceiling: RocoEdgeCatalogCeiling = null) -> RocoEdgeCatalogPricing:
	return RocoEdgeCatalogPricing.new(price, ceiling, "")


static func unavailable(reason: String = RocoEdgeCatalogQuote.NOT_QUOTABLE) \
		-> RocoEdgeCatalogPricing:
	return RocoEdgeCatalogPricing.new(null, null, reason)


## The display price. `null` only for an unavailable provider, whose rows are drawn blank.
func price() -> RocoEdgeCatalogPrice:
	return _price


func quote(is_vip: bool, count := 1) -> RocoEdgeCatalogQuote:
	if _price == null:
		return RocoEdgeCatalogQuote.not_quotable(_why())
	return _price.quote(is_vip, count)


func max_buy_count(is_vip: bool, balance: int) -> RocoEdgeCatalogBuyLimit:
	if _ceiling == null:
		return RocoEdgeCatalogBuyLimit.unavailable(_why())
	return _ceiling.count(is_vip, balance)


## A provider built with data but without a ceiling still has to say why it cannot answer; the
## generic line stands in rather than an empty reason.
func _why() -> String:
	return _reason if _reason != "" else RocoEdgeCatalogQuote.NOT_QUOTABLE
