extends RefCounted
class_name RocoEdgeCatalogCard


## What every catalog card shares: one narrow presentation value and one pricing provider.
##
## The variants -- item, suit, gift, skin, spirit offer, market entry, market component -- extend
## this class and add only the data their own purchase path needs. A card cannot be constructed
## without both parts, so what a card shows and what it costs always come from the same record,
## and a field whose meaning changes per variant has nowhere to live.
##
## The pricing provider is never null: a leg with no price data supplies
## `RocoEdgeCatalogPricing.unavailable`, and its rows draw blank rather than a made-up number.

var _presentation: RocoEdgeCatalogPresentation
var _pricing: RocoEdgeCatalogPricing


func _init(presentation: RocoEdgeCatalogPresentation,
		pricing: RocoEdgeCatalogPricing) -> void:
	_presentation = presentation
	_pricing = pricing


func presentation() -> RocoEdgeCatalogPresentation:
	return _presentation


## The display price, or `null` when the provider has none; rows drawn from it stay blank.
func price() -> RocoEdgeCatalogPrice:
	return _pricing.price()


func quote(is_vip: bool, count := 1) -> RocoEdgeCatalogQuote:
	return _pricing.quote(is_vip, count)


func max_buy_count(is_vip: bool, balance: int) -> RocoEdgeCatalogBuyLimit:
	return _pricing.max_buy_count(is_vip, balance)
