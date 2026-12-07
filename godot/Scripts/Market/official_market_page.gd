extends RefCounted
class_name RocoEdgeOfficialMarketPage

## One 洛克贝集市 catalog reply, already normalised into card views.
##
## `RocoEdgeMarketPage` carries no `(tab, page)` of its own -- the window tells a stale reply apart
## by the route it recorded before the request -- so this record carries only what the shelf draws.

var vip_level := 0
var coin := 0
var server_time := 0
var entries: Array[RocoEdgeCatalogMarketEntryCard] = []
