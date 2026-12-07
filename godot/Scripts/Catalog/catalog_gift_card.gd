extends RocoEdgeCatalogCard
class_name RocoEdgeCatalogGiftCard


## A 礼包: the whole bag is one purchase, and its 限购 line is the variant's own payload.
##
## `window_kind` is the gift's own `index`, which the client uses as the selector between the
## 周限购 and 月限购 windows -- the field that used to be shared with the socket's `onlyOne` on
## the flat card and meant something different there.

var _gift_index := 0
var _category := 0
var _contents := 0
var _sold_count := 0
var _limit := 0
var _window_kind := 0
var _sold_out := false


func _init(presentation: RocoEdgeCatalogPresentation, pricing: RocoEdgeCatalogPricing,
		gift_index: int, category: int, contents: int, sold_count: int, limit: int,
		window_kind: int, sold_out: bool) -> void:
	super(presentation, pricing)
	_gift_index = gift_index
	_category = category
	_contents = contents
	_sold_count = sold_count
	_limit = limit
	_window_kind = window_kind
	_sold_out = sold_out


static func create(presentation: RocoEdgeCatalogPresentation,
		pricing: RocoEdgeCatalogPricing, gift_index: int, category: int, contents: int,
		sold_count: int, limit: int, window_kind: int,
		sold_out: bool) -> RocoEdgeCatalogGiftCard:
	return RocoEdgeCatalogGiftCard.new(presentation, pricing, gift_index, category, contents,
		sold_count, limit, window_kind, sold_out)


## The server handle `buy_gift_bag` goes out by.
func gift_index() -> int:
	return _gift_index


## Which of the two 礼包 shelves the gift came on: 0 限量, 1 特别精选.
func category() -> int:
	return _category


## How many kinds the bag holds, which is what the gift's own question counts.
func contents() -> int:
	return _contents


func sold_count() -> int:
	return _sold_count


func limit() -> int:
	return _limit


func window_kind() -> int:
	return _window_kind


func is_sold_out() -> bool:
	return _sold_out
