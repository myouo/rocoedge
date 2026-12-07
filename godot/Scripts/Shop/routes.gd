extends RefCounted
class_name RocoEdgeShopRoutes


## The 钻石商城 route table and every node-free rule: the category column, the four sub-bars,
## which card family a shelf draws in, and the limit, sold-out and icon decisions. The window
## holds the one state; nothing here reads or writes a node.
##
## The seven first-level entries, top to bottom: 特别精选、宠物外观、宠物获得、宠物培养、
## 服饰装扮、家园农场、其他. A `const` cannot hold records and process-lifetime state would
## outlive every window, so each caller gets its own copy.
static func categories() -> Array[RocoEdgeCatalogCategory]:
	return [
		RocoEdgeCatalogCategory.new(1, 0),
		RocoEdgeCatalogCategory.new(11, 0),
		RocoEdgeCatalogCategory.new(1, 2),
		RocoEdgeCatalogCategory.new(1, 3),
		RocoEdgeCatalogCategory.new(2, 9),
		RocoEdgeCatalogCategory.new(3, 3),
		RocoEdgeCatalogCategory.new(1, 7),
	]


## The four sub-bars, top to bottom, each with the shelf its tabs open and the tags they select.
## This module only routes, while paging and visibility stay in the window.
static func bars() -> Array[RocoEdgeCatalogBar]:
	return [
		RocoEdgeCatalogBar.new("BarBag", 1, [10, 0]),
		RocoEdgeCatalogBar.new("BarSpirit", 1, [2, 11]),
		RocoEdgeCatalogBar.new("BarAvatar", 2, [9, 3, 0, 1, 5, 6, 7]),
		RocoEdgeCatalogBar.new("BarLuxury", 3, [3, 0, 4, 1]),
	]

## The icon loaders, numbered as the host's `shop_icon_*`.
const ICON_SPIRIT_IDOL := 0
const ICON_ITEM := 1
const ICON_EQUIPMENT := 2
const ICON_FURNITURE := 3
const ICON_DAZZLE_DRESS := 4

## Which leg a press on 购买 takes. A 礼包 opens its own question; a skin and a spirit share
## the quantity dialog.
const BUY_ITEMS := 0
const BUY_GIFT := 1
const BUY_SKIN := 2
const BUY_SPIRIT := 3

## The two windows of the 限购 line: `ItemLogic.set data` draws it only on the 限量 shelf,
## as a week window up to 63 and a month window up to 127, and not at all above that.
const WEEK_LIMIT := 63
const MONTH_LIMIT := 127


static func bar_named(name: String) -> RocoEdgeCatalogBar:
	for bar: RocoEdgeCatalogBar in bars():
		if bar.name == name:
			return bar
	return null


## `Row{k}` is `Tab{k - 1}`'s plate, so a tag's row is its index plus one. `0` means no plate
## to light, which `show_row(-1)` turns into every row hidden.
static func tab_row_of(bar: RocoEdgeCatalogBar, tag: int) -> int:
	if bar == null:
		return 0
	for index in range(bar.tags.size()):
		if bar.tags[index] == tag:
			return index + 1
	return 0


## `setChooseBtn`'s table. `-1` is a kind-1 tag outside it: the client leaves the previous
## row lit there.
static func category_of(kind: int, tag: int) -> int:
	match kind:
		1:
			match tag:
				0, 10:
					return 0
				2, 11:
					return 2
				3:
					return 3
				7:
					return 6
		2:
			return 4
		3:
			return 5
		11:
			return 1
	return -1


## A shelf's own sub-bar; a shelf with none leaves the list's backdrop bare.
static func bar_of(kind: int, tag: int) -> String:
	if kind == 1:
		if tag == 0 or tag == 10:
			return "BarBag"
		if tag == 2 or tag == 11:
			return "BarSpirit"
	elif kind == 2:
		return "BarAvatar"
	elif kind == 3:
		return "BarLuxury"
	return ""


## Both grid families are in the scene at once and only the one `family` names is drawn. An
## empty string means this shelf has no grid -- the 常驻随机 page is the only one.
static func grid_family(kind: int, tag: int, grid_empty: bool) -> String:
	match kind:
		1:
			if tag == 2:
				return ""
			return "Small" if tag == 0 or tag == 10 or tag == 11 else "Big"
		2, 11:
			return "Small"
		3:
			return "Small" if not grid_empty else ""
	return "Big"


## The bay's own family. Two shelves are conditional: 豪华 draws its bays only when the same
## reply carried suits, and the two 服饰 tags only when the tag is the suit's. 常驻随机 always
## draws its bay -- that page is the bay -- even when the reply is empty.
static func bay_family(kind: int, tag: int, bay_empty: bool) -> String:
	match kind:
		3:
			return "Luxury" if not bay_empty else ""
		1:
			return "Suit" if tag == 2 else ""
		2:
			return "Suit" if tag == 0 or tag == 9 else ""
		11:
			return "Suit"
	return ""


## The 限购 line, which only the 限量 shelf has and only for its own `index`: `ItemLogic`
## asks for the pair only when the window is on `(1, 10)`. A card without the gift's limit
## payload -- every card off that shelf -- has no line, whatever its other fields say.
static func limit_line(kind: int, tag: int, gift: RocoEdgeCatalogGiftCard) -> String:
	if kind != 1 or tag != 10 or gift == null:
		return ""
	if gift.limit() == 0:
		return ""
	if gift.window_kind() <= WEEK_LIMIT:
		return "（周限购:%d/%d）" % [gift.sold_count(), gift.limit()]
	if gift.window_kind() <= MONTH_LIMIT:
		return "（月限购:%d/%d）" % [gift.sold_count(), gift.limit()]
	return ""


## The corner badge and the buy button's disabled state share this one answer, so the two
## cannot disagree.
static func sold_out(kind: int, tag: int, gift: RocoEdgeCatalogGiftCard) -> bool:
	if kind != 1 or tag != 10 or gift == null:
		return false
	return gift.is_sold_out()


## 套装 and 豪华 countdowns are drawn only for the 限时 badge; `CtlUILuxury` subtracts the
## clock, and this follows it.
static func bay_time_line(card: RocoEdgeCatalogCard, family: String, now: int) -> String:
	var shown := card.presentation()
	if shown.hot != 2:
		return ""
	return RocoEdgeCatalogLines.span_line(shown.end, now)


## The 皮肤 and 宠物获得 bays show a pet idle and 服饰装扮 shows a suit poster. The route
## decides which one is a pet page; the presentation only carries an id.
static func preview_id(card: RocoEdgeCatalogCard, family: String,
		skins_shelf: bool, kind: int, tag: int) -> int:
	if family != "Suit":
		return 0
	var spirit_id := card.presentation().icon_id
	if spirit_id <= 0:
		return 0
	if skins_shelf or (kind == 1 and tag == 2):
		return spirit_id
	return 0


## 常驻随机说明 holds 36 rows per page; the page count rounds up and is at least one, so an
## empty or short table still says `1/1`.
static func random_pages(names: int, per_page: int) -> int:
	return maxi(1, int(ceil(float(names) / per_page)))


## The sum of the ticked parts, with the diamond price and the VIP price as two named totals;
## the 集市 shares the same arithmetic.
static func chosen_totals(parts: Array[RocoEdgeCatalogItemCard],
		chosen: Dictionary[int, bool]) -> RocoEdgeCatalogTotals.PartsTotals:
	return RocoEdgeCatalogTotals.chosen_items(parts, chosen)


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
		ICON_DAZZLE_DRESS:
			# `DiamondShopItemIcon.as` sends itemType 6 through the same `ItemIcon` as 2 and 7.
			# That loader resolves a 炫装 id under `DAZZLE_DRESS_RES_ROOT`, and so does the item
			# image builder behind `item_icon` for an item-table entry of type 10.
			return RocoEdgeResourceKey.item_icon(icon_id)
	return null
