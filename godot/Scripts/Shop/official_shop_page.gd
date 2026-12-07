extends RefCounted
class_name RocoEdgeOfficialShopPage

## One socket shelf reply the shop window can draw without knowing the wire.
##
## The native page names its cards and suits, but neither is constructible from GDScript and both
## belong to the Rust side of the seam. The adapter for the shop port converts them once where the
## reply lands, so the window -- and every fixture that stands in for it -- speaks only this record.

var kind_index := 0
var tag_index := 0
var page_index := 0
var total_pages := 1
var now := 0
var items: Array[RocoEdgeCatalogItemCard] = []
var suits: Array[RocoEdgeCatalogSuitCard] = []
