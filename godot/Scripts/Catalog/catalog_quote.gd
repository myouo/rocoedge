extends RefCounted
class_name RocoEdgeCatalogQuote

## An explicit price answer. A price that cannot be computed is a reason, never a zero that a
## confirmation line could draw as a free purchase.

## What a card says when its pricing data never arrived.
const NOT_QUOTABLE := "该商品暂不可报价。"

var _quoted := false
var _amount := 0
var _reason := ""


func _init(is_quoted: bool, amount: int, reason: String) -> void:
	_quoted = is_quoted
	_amount = amount
	_reason = reason


static func quoted(amount: int) -> RocoEdgeCatalogQuote:
	return RocoEdgeCatalogQuote.new(true, amount, "")


static func not_quotable(reason: String = NOT_QUOTABLE) -> RocoEdgeCatalogQuote:
	return RocoEdgeCatalogQuote.new(false, 0, reason)


func is_quoted() -> bool:
	return _quoted


func amount() -> int:
	return _amount


func reason() -> String:
	return _reason
