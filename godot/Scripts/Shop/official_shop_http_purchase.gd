extends RefCounted
class_name RocoEdgeOfficialShopHttpPurchase

## A CGI purchase receipt. `-1` means the reply did not move the diamond balance -- not that the
## buyer is broke -- which is why the two answers are kept apart.

var reward_count := 0
var diamond_left := -1
var has_diamond_left := false
