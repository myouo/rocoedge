extends RefCounted
class_name RocoEdgeMarketRoutes


## The 洛克贝集市 route table and every node-free rule: the two first-level entries, the two
## sub-bars, the local page size, and the limit, countdown and icon decisions. The window
## holds the one state; nothing here reads or writes a node.
##
## The two first-level entries, top to bottom. A `const` cannot hold records and
## process-lifetime state would outlive every window, so each caller gets its own copy.
static func categories() -> Array[RocoEdgeCatalogCategory]:
	return [
		RocoEdgeCatalogCategory.new(0, 0),
		RocoEdgeCatalogCategory.new(1, 0),
	]


## The two sub-bars, each with the shelf its tabs open and the tags they select. Row `k` of a
## bar's plate is tab `k`.
static func bars() -> Array[RocoEdgeCatalogBar]:
	return [
		RocoEdgeCatalogBar.new("BarAvatar", 0, [0, 1]),
		RocoEdgeCatalogBar.new("BarBag", 1, [0, 1]),
	]

## The icon loaders, numbered as `RocoEdgeMarketItem.ICON_*`. Unlike the 钻石商城 there is no
## 炫装 fork on this leg: 6 and 7 also travel through the plain item loader.
const ICON_SPIRIT_IDOL := 0
const ICON_ITEM := 1
const ICON_EQUIPMENT := 2
const ICON_FURNITURE := 3


## The sub-bar a first-level entry shows.
static func bar_of(top: int) -> RocoEdgeCatalogBar:
	for bar: RocoEdgeCatalogBar in bars():
		if bar.top == top:
			return bar
	return null


static func bar_named(name: String) -> RocoEdgeCatalogBar:
	for bar: RocoEdgeCatalogBar in bars():
		if bar.name == name:
			return bar
	return null


## A shelf page's size, which is also the local paging stride: two 套装 bays on the 传统套装
## tab, six cards everywhere else.
static func stride(top: int, tag: int) -> int:
	return RocoEdgeOfficialCatalogWindow.BAY_SLOTS if top == 0 and tag == 0 \
		else RocoEdgeOfficialCatalogWindow.GRID_SLOTS


## `ceil(len / pageMax)`, deliberately not floored at one: the client prints `1/0` on an
## empty shelf.
static func page_count(count: int, stride: int) -> int:
	return int(ceil(float(count) / stride))


## One local page. The shelf arrives whole and the client only slices `Config.itemData`
## rather than asking for a second page.
static func slice(entries: Array[RocoEdgeCatalogMarketEntryCard], page: int, stride: int) \
		-> Array[RocoEdgeCatalogMarketEntryCard]:
	var begin := page * stride
	var out: Array[RocoEdgeCatalogMarketEntryCard] = []
	for index in range(begin, mini(begin + stride, entries.size())):
		out.append(entries[index])
	return out


## The 传统套装 tab: two 套装 bays, with the grid left empty.
static func shows_suit(top: int, tag: int) -> bool:
	return top == 0 and tag == 0


## The 限购 line: the week window first, then the month window, and nothing when both are 0.
static func limit_line(entry: RocoEdgeCatalogMarketEntryCard) -> String:
	if entry.week_limit() != 0:
		return "（周限购:%d/%d）" % [entry.sold_count(), entry.week_limit()]
	if entry.month_limit() != 0:
		return "（月限购:%d/%d）" % [entry.sold_count(), entry.month_limit()]
	return ""


## `CtlUISuit` reads the end time as a local `Date` and prints its day-of-month and hour,
## which is not a remaining span. The window copies the client rather than correcting it.
static func suit_time_line(entry: RocoEdgeCatalogMarketEntryCard) -> String:
	var shown := entry.presentation()
	if shown.hot != 2:
		return ""
	var parts := Time.get_datetime_dict_from_unix_time(
		shown.end + int(Time.get_time_zone_from_system().bias) * 60)
	return "距离结束：%d天%d小时" % [int(parts["day"]), int(parts["hour"])]


## The sum of the ticked parts, with the 洛克贝 price and the VIP price as two named totals;
## the 商城 shares the same arithmetic.
static func chosen_totals(parts: Array[RocoEdgeCatalogMarketComponentCard],
		chosen: Dictionary[int, bool]) -> RocoEdgeCatalogTotals.PartsTotals:
	return RocoEdgeCatalogTotals.chosen_components(parts, chosen)


## The market leg has no 炫装 fork: 6 and 7 are plain items.
static func icon_key(icon_kind: int, icon_id: int) -> RocoEdgeResourceKey:
	match icon_kind:
		ICON_SPIRIT_IDOL:
			return RocoEdgeResourceKey.spirit_icon(icon_id)
		ICON_ITEM:
			return RocoEdgeResourceKey.item_icon(icon_id)
		ICON_EQUIPMENT:
			return RocoEdgeResourceKey.equipment_icon(icon_id)
		ICON_FURNITURE:
			return RocoEdgeResourceKey.furniture_icon(icon_id)
	return null
