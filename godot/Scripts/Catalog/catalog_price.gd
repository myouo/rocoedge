extends RefCounted
class_name RocoEdgeCatalogPrice

## One card's two prices, already normalized by the native adapter that read its leg.
##
## Neither wire spelling of "no VIP price" reaches this class: the socket's negative number and the
## unsigned zero were interpreted beside their wire records. `has_vip()` is the only answer to "is
## there a VIP price", while `wire_vip()` keeps the leg's own number for the few rows the client
## draws unconditionally. `quote()` asks the bound unit-price provider, so ordinary-versus-VIP is
## not decided a second time here.

var _normal := 0
## The VIP price when there is one; zero otherwise, so no arithmetic can see a sentinel.
var _vip := 0
## What the leg sent, kept only for rows the official client fills verbatim.
var _wire_vip := 0
var _has_vip := false
var _unit: RocoEdgeCatalogUnitPrice


func _init(
	normal_price: int,
	vip_price: int,
	wire_vip: int,
	has_vip: bool,
	unit: RocoEdgeCatalogUnitPrice
) -> void:
	_normal = normal_price
	_vip = vip_price
	_wire_vip = wire_vip
	_has_vip = has_vip
	_unit = unit


## The host's price record, whose adapter already interpreted its leg's wire spelling.
static func from_projection(
	projection: RocoEdgeCatalogPriceProjection
) -> RocoEdgeCatalogPrice:
	return RocoEdgeCatalogPrice.new(
		int(projection.normal()), int(projection.vip()), int(projection.wire_vip()),
		bool(projection.has_vip()), RocoEdgeCatalogUnitPrice.FromProjection.new(projection))


## A price whose leg already normalized it, paired with the provider that answers its unit price.
## Hosts read `from_projection`; fixtures use this to supply both halves explicitly.
static func normalized(
	normal_price: int,
	vip_price: int,
	wire_vip: int,
	has_vip: bool,
	unit: RocoEdgeCatalogUnitPrice
) -> RocoEdgeCatalogPrice:
	return RocoEdgeCatalogPrice.new(normal_price, vip_price, wire_vip, has_vip, unit)


func normal() -> int:
	return _normal


func has_vip() -> bool:
	return _has_vip


## The VIP price for arithmetic. Only meaningful when `has_vip()` is true; zero otherwise.
func vip() -> int:
	return _vip


## The leg's own VIP number, for the rows the client fills without asking whether there is one.
func wire_vip() -> int:
	return _wire_vip


func quote(is_vip: bool, count: int) -> RocoEdgeCatalogQuote:
	if _unit == null:
		return RocoEdgeCatalogQuote.not_quotable()
	return _unit.quote(is_vip, count)
