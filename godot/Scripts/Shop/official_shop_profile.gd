extends RefCounted
class_name RocoEdgeOfficialShopProfile

## The VIP standing and token balances the shop prices a card with.
##
## The arithmetic -- what a token is worth, what a part-paid purchase still owes in diamonds --
## belongs to the record that owns it, so this object holds a typed provider instead of three
## independent callables. Every token question has an explicit answer: a provider that was never
## bound says "not quotable" rather than reporting zero tokens or a diamond price.

var _vip_level := 0
var _vip := false
var _tokens: RocoEdgeShopTokenPricing = null


func _init(vip_level: int, is_vip: bool, tokens: RocoEdgeShopTokenPricing) -> void:
	_vip_level = vip_level
	_vip = is_vip
	_tokens = tokens


static func create(vip_level: int, is_vip: bool,
		tokens: RocoEdgeShopTokenPricing) -> RocoEdgeOfficialShopProfile:
	return RocoEdgeOfficialShopProfile.new(vip_level, is_vip, tokens)


func vip_level() -> int:
	return _vip_level


func is_vip() -> bool:
	return _vip


func token_balance(pays_with: int) -> RocoEdgeCatalogQuote:
	if _tokens == null:
		return RocoEdgeCatalogQuote.not_quotable()
	return _tokens.balance(pays_with)


func token_cost(pays_with: int, price: int) -> RocoEdgeCatalogQuote:
	if _tokens == null:
		return RocoEdgeCatalogQuote.not_quotable()
	return _tokens.cost(pays_with, price)


func diamond_remainder(pays_with: int, price: int) -> RocoEdgeCatalogQuote:
	if _tokens == null:
		return RocoEdgeCatalogQuote.not_quotable()
	return _tokens.remainder(pays_with, price)
