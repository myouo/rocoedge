extends RefCounted
class_name RocoEdgeCatalogBuyLimit

## How many units the stepper may offer. The absence of a limit is an answer of its own; it is
## not the number one, which is a real ceiling the client draws.

var _available := false
var _amount := 0
var _reason := ""


func _init(is_available: bool, amount: int, reason: String) -> void:
	_available = is_available
	_amount = amount
	_reason = reason


static func available(amount: int) -> RocoEdgeCatalogBuyLimit:
	return RocoEdgeCatalogBuyLimit.new(true, amount, "")


static func unavailable(reason: String = RocoEdgeCatalogQuote.NOT_QUOTABLE) \
		-> RocoEdgeCatalogBuyLimit:
	return RocoEdgeCatalogBuyLimit.new(false, 0, reason)


func is_available() -> bool:
	return _available


func amount() -> int:
	return _amount


func reason() -> String:
	return _reason
