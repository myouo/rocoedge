extends RocoEdgeCatalogPort
class_name RocoEdgeShopPort

## The 钻石商城's host contract. A reply arrives already normalised into the records the window
## draws; a purchase returns the host's typed admission, so the window can say why it was refused.

signal page_ready(page: RocoEdgeOfficialShopPage)
signal profile_ready(profile: RocoEdgeOfficialShopProfile)
signal gift_ready(gifts: Array[RocoEdgeCatalogGiftCard])
signal skins_ready(skins: Array[RocoEdgeCatalogSkinCard])
## Both the catalog and a re-rolled list arrive here. The list carries no server clock, which is
## the zero `server_time` -- not a second signal the window would have to treat the same way.
signal spirit_offers_ready(offers: Array[RocoEdgeCatalogSpiritOfferCard], server_time: int)
signal purchased(purchase: RocoEdgeOfficialShopPurchase)
signal http_purchased(purchase: RocoEdgeOfficialShopHttpPurchase)
signal diamond_ready(balance: int)


## Which leg a `(kind, tag)` names: the host's own table, off `shop_shelf_of`.
func shelf_of(_kind: int, _tag: int) -> int:
	return -1


func request_shelf(_kind: int, _tag: int, _page: int) -> bool:
	return false


func vip_pending() -> bool:
	return false


func request_vip_profile() -> bool:
	return false


func buy_gift_bag(_index: int) -> bool:
	return false


func buy_skin(_skin_id: int) -> bool:
	return false


func buy_special_gift(_index: int) -> bool:
	return false


func buy_lines(_item_type: int, _lines: Array[RocoEdgePurchaseLine]) -> RocoEdgeRequestAdmission:
	return null


func refresh_random_spirit_list() -> bool:
	return false


func random_spirit_names() -> PackedStringArray:
	return PackedStringArray()


func diamond_pending() -> bool:
	return false


func refresh_diamond() -> bool:
	return false
