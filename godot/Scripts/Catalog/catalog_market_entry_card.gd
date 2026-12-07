extends RocoEdgeCatalogCard
class_name RocoEdgeCatalogMarketEntryCard


## A 洛克贝集市 entry. It owns the server handle a purchase goes out by, its two sale windows and
## the components its sheet draws; none of those fields exist on the cards of another shelf.

var _entry_index := 0
var _week_limit := 0
var _month_limit := 0
var _sold_count := 0
var _sold_out := false
var _components: Array[RocoEdgeCatalogMarketComponentCard]


func _init(presentation: RocoEdgeCatalogPresentation, pricing: RocoEdgeCatalogPricing,
		entry_index: int, week_limit: int, month_limit: int, sold_count: int, sold_out: bool,
		components: Array[RocoEdgeCatalogMarketComponentCard]) -> void:
	super(presentation, pricing)
	_entry_index = entry_index
	_week_limit = week_limit
	_month_limit = month_limit
	_sold_count = sold_count
	_sold_out = sold_out
	_components = components


static func create(presentation: RocoEdgeCatalogPresentation,
		pricing: RocoEdgeCatalogPricing, entry_index: int, week_limit: int, month_limit: int,
		sold_count: int, sold_out: bool,
		components: Array[RocoEdgeCatalogMarketComponentCard]) -> RocoEdgeCatalogMarketEntryCard:
	return RocoEdgeCatalogMarketEntryCard.new(presentation, pricing, entry_index, week_limit,
		month_limit, sold_count, sold_out, components)


func entry_index() -> int:
	return _entry_index


func week_limit() -> int:
	return _week_limit


func month_limit() -> int:
	return _month_limit


func sold_count() -> int:
	return _sold_count


func is_sold_out() -> bool:
	return _sold_out


## The parts its 购买 sheet ticks. A component is drawn and summed, never bought on its own.
func components() -> Array[RocoEdgeCatalogMarketComponentCard]:
	return _components
