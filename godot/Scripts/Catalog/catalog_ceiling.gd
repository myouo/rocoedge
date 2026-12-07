extends RefCounted
class_name RocoEdgeCatalogCeiling

## The quantity rule behind one card. A production leg binds the rule to its native record, whose
## own `max_buy_count` owns the arithmetic; a fixture supplies the same answer. The base class
## answers "no ceiling", never one.

## A shelf that sells one at a time, or a record with no quantity dialog, says so explicitly. This
## is a real answer of one, not the missing-dependency fallback the base class refuses to make.
class FixedOne extends RocoEdgeCatalogCeiling:
	func count(_is_vip: bool, _balance: int) -> RocoEdgeCatalogBuyLimit:
		return RocoEdgeCatalogBuyLimit.available(1)


static func one() -> RocoEdgeCatalogCeiling:
	return FixedOne.new()


func count(_is_vip: bool, _balance: int) -> RocoEdgeCatalogBuyLimit:
	return RocoEdgeCatalogBuyLimit.unavailable(RocoEdgeCatalogQuote.NOT_QUOTABLE)
