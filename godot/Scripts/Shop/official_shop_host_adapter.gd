extends RocoEdgeShopPort
class_name RocoEdgeShopHostAdapter

## The production side of the shop port: the one place that reads `RocoEdgeRuntimeHost`'s typed
## signals and native records. Every reply is converted here, so the window and its fixtures work
## in GDScript records only.
##
## The connections go through `RocoEdgeHostBinding`, as every other window's do: the relay keeps
## the host epoch an emission was captured in, so a reply that lands after the account or view
## moved on is dropped instead of drawn. `detach` is what a rebind calls.

## The socket item's own `max_buy_count`, kept attached to the record that owns the rule. The
## native record stays alive inside the provider, so the ceiling cannot go invalid behind a
## separate callable.
class ItemCeiling extends RocoEdgeCatalogCeiling:
	var _record: RocoEdgeShopItem

	func _init(record: RocoEdgeShopItem) -> void:
		_record = record

	func count(is_vip: bool, balance: int) -> RocoEdgeCatalogBuyLimit:
		return RocoEdgeCatalogBuyLimit.available(int(_record.max_buy_count(is_vip, balance)))


## The profile's three token answers, read from the native VIP profile that owns them.
class TokenPricing extends RocoEdgeShopTokenPricing:
	var _record: RocoEdgeShopVipProfile

	func _init(record: RocoEdgeShopVipProfile) -> void:
		_record = record

	func balance(pays_with: int) -> RocoEdgeCatalogQuote:
		return RocoEdgeCatalogQuote.quoted(int(_record.token_balance(pays_with)))

	func cost(pays_with: int, price: int) -> RocoEdgeCatalogQuote:
		return RocoEdgeCatalogQuote.quoted(int(_record.token_cost(pays_with, price)))

	func remainder(pays_with: int, price: int) -> RocoEdgeCatalogQuote:
		return RocoEdgeCatalogQuote.quoted(int(_record.diamond_remainder(pays_with, price)))


var _host: RocoEdgeRuntimeHost = null
var _binding := RocoEdgeHostBinding.new()


func _init(host: RocoEdgeRuntimeHost) -> void:
	_host = host
	_binding.connect_to(host, &"shop_page_ready", _on_page_ready)
	_binding.connect_to(host, &"shop_vip_profile_ready", _on_profile_ready)
	_binding.connect_to(host, &"shop_gift_bag_ready", _on_gift_bag_ready)
	_binding.connect_to(host, &"shop_skins_ready", _on_skins_ready)
	_binding.connect_to(host, &"shop_spirit_catalog_ready", _on_spirit_catalog_ready)
	_binding.connect_to(host, &"shop_random_spirit_list_ready", _on_random_spirit_list_ready)
	_binding.connect_to(host, &"shop_purchased", _on_purchased)
	_binding.connect_to(host, &"shop_http_purchased", _on_http_purchased)
	_binding.connect_to(host, &"shop_diamond_ready", _on_diamond_ready)
	_binding.connect_to(host, &"shop_recharge_url_ready", _on_recharge_url_ready)
	_binding.connect_to(host, &"session_command_failed", _on_command_failed)


func detach() -> void:
	if _host == null:
		return
	_binding.disconnect_all()
	_host = null


func assets() -> RocoEdgeRuntimeHost:
	return _host


func shelf_of(kind: int, tag: int) -> int:
	return int(_host.shop_shelf_of(kind, tag))


func request_shelf(kind: int, tag: int, page: int) -> bool:
	return _host.shop_request_shelf(kind, tag, page)


func vip_pending() -> bool:
	return _host.shop_vip_pending()


func request_vip_profile() -> bool:
	return _host.shop_request_vip_profile()


func buy_gift_bag(index: int) -> bool:
	return _host.shop_buy_gift_bag(index)


func buy_skin(skin_id: int) -> bool:
	return _host.shop_buy_skin(skin_id)


func buy_special_gift(index: int) -> bool:
	return _host.shop_buy_special_gift(index)


func buy_lines(item_type: int, lines: Array[RocoEdgePurchaseLine]) -> RocoEdgeRequestAdmission:
	return _host.shop_buy_lines(item_type, lines)


func refresh_random_spirit_list() -> bool:
	return _host.shop_refresh_random_spirit_list()


func random_spirit_names() -> PackedStringArray:
	return _host.shop_random_spirit_names()


func diamond_pending() -> bool:
	return _host.shop_diamond_pending()


func refresh_diamond() -> bool:
	return _host.shop_refresh_diamond()


func recharge_pending() -> bool:
	return _host.shop_recharge_pending()


func recharge_url(quantity: int) -> bool:
	return _host.shop_recharge_url(quantity)


func vip_recharge_url() -> bool:
	return _host.shop_vip_recharge_url()


# --- replies -----------------------------------------------------------------


func _on_page_ready(page: RocoEdgeShopPage) -> void:
	var record := RocoEdgeOfficialShopPage.new()
	record.kind_index = int(page.kind_index())
	record.tag_index = int(page.tag_index())
	record.page_index = int(page.page_index())
	record.total_pages = int(page.total_pages())
	record.now = int(page.now())
	for item: RocoEdgeShopItem in page.items():
		record.items.append(_view_item(item))
	for suit: RocoEdgeShopSuit in page.suits():
		record.suits.append(_view_suit(suit))
	page_ready.emit(record)


func _on_profile_ready(profile: RocoEdgeShopVipProfile) -> void:
	profile_ready.emit(RocoEdgeOfficialShopProfile.create(
		int(profile.vip_level()), bool(profile.is_vip()), TokenPricing.new(profile)))


func _on_gift_bag_ready(bag: RocoEdgeShopGiftBag) -> void:
	var gifts: Array[RocoEdgeCatalogGiftCard] = []
	for gift: RocoEdgeShopGiftSuit in bag.suits():
		gifts.append(_view_gift(gift))
	gift_ready.emit(gifts)


func _on_skins_ready(skins: RocoEdgeShopSkins) -> void:
	var views: Array[RocoEdgeCatalogSkinCard] = []
	for skin: RocoEdgeShopSkin in skins.skins():
		views.append(_view_skin(skin))
	skins_ready.emit(views)


func _on_spirit_catalog_ready(catalog: RocoEdgeShopSpiritCatalog) -> void:
	var offers: Array[RocoEdgeCatalogSpiritOfferCard] = []
	for offer: RocoEdgeShopSpiritOffer in catalog.spirits():
		offers.append(_view_offer(offer))
	spirit_offers_ready.emit(offers, int(catalog.server_time()))


func _on_random_spirit_list_ready(list: RocoEdgeShopRandomSpiritList) -> void:
	var offers: Array[RocoEdgeCatalogSpiritOfferCard] = []
	for offer: RocoEdgeShopSpiritOffer in list.spirits():
		offers.append(_view_offer(offer))
	spirit_offers_ready.emit(offers, 0)


func _on_purchased(purchase: RocoEdgeShopPurchase) -> void:
	var record := RocoEdgeOfficialShopPurchase.new()
	record.left_diamond = int(purchase.left_diamond())
	purchased.emit(record)


func _on_http_purchased(purchase: RocoEdgeShopHttpPurchase) -> void:
	var record := RocoEdgeOfficialShopHttpPurchase.new()
	record.reward_count = purchase.rewards().size()
	record.diamond_left = int(purchase.diamond_left())
	record.has_diamond_left = bool(purchase.has_diamond_left())
	http_purchased.emit(record)


func _on_diamond_ready(balance: int) -> void:
	diamond_ready.emit(balance)


func _on_recharge_url_ready(url: String) -> void:
	recharge_url_ready.emit(url)


func _on_command_failed(id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	command_failed.emit(id, operation, error)


# --- the native records, read once -------------------------------------------


func _view_item(item: RocoEdgeShopItem) -> RocoEdgeCatalogItemCard:
	return RocoEdgeCatalogItemCard.create(
		_shown(String(item.name()), String(item.tips()), item.icon_key(), int(item.id()),
			int(item.begin_time()), int(item.end_time()),
			int(item.promotion_badge_frame()), bool(item.promotion_vip_exclusive()),
			bool(item.promotion_limited_time()), bool(item.promotion_show_price()),
			bool(item.promotion_supported()), int(item.promotion_unsupported_flag())),
		RocoEdgeCatalogPricing.create(
			RocoEdgeCatalogPrice.from_projection(item.catalog_price()),
			ItemCeiling.new(item)),
		int(item.item_type()), int(item.id()), int(item.pays_with()))


func _view_suit(suit: RocoEdgeShopSuit) -> RocoEdgeCatalogSuitCard:
	var parts: Array[RocoEdgeCatalogItemCard] = []
	for item: RocoEdgeShopItem in suit.items():
		parts.append(_view_item(item))
	return RocoEdgeCatalogSuitCard.create(
		_shown(String(suit.name()), String(suit.tips()), null, int(suit.suit_id()),
			int(suit.begin_time()), int(suit.end_time()),
			int(suit.promotion_badge_frame()), bool(suit.promotion_vip_exclusive()),
			bool(suit.promotion_limited_time()), bool(suit.promotion_show_price()),
			bool(suit.promotion_supported()), int(suit.promotion_unsupported_flag())),
		RocoEdgeCatalogPricing.create(
			RocoEdgeCatalogPrice.from_projection(suit.catalog_price()),
			RocoEdgeCatalogCeiling.one()),
		parts)


func _view_gift(gift: RocoEdgeShopGiftSuit) -> RocoEdgeCatalogGiftCard:
	var contents := gift.items()
	var index := int(gift.index())
	return RocoEdgeCatalogGiftCard.create(
		_shown(String(gift.name()), String(gift.tips()), gift.icon_key(),
			int(gift.suit_id()), int(gift.begin_time()), int(gift.end_time()),
			int(gift.promotion_badge_frame()), bool(gift.promotion_vip_exclusive()),
			bool(gift.promotion_limited_time()), bool(gift.promotion_show_price()),
			bool(gift.promotion_supported()), int(gift.promotion_unsupported_flag())),
		RocoEdgeCatalogPricing.create(
			RocoEdgeCatalogPrice.from_projection(gift.catalog_price()),
			RocoEdgeCatalogCeiling.one()),
		index, int(gift.category()), contents.size(), int(gift.current()),
		int(gift.limit()), index, bool(gift.sold_out()))


func _view_skin(skin: RocoEdgeShopSkin) -> RocoEdgeCatalogSkinCard:
	return RocoEdgeCatalogSkinCard.create(
		_shown(String(skin.name()), String(skin.tips()),
			skin.icon_key(), int(skin.suit_id()), 0,
			int(skin.end_time()), int(skin.promotion_badge_frame()),
			bool(skin.promotion_vip_exclusive()), bool(skin.promotion_limited_time()),
			bool(skin.promotion_show_price()), bool(skin.promotion_supported()),
			int(skin.promotion_unsupported_flag())),
		RocoEdgeCatalogPricing.create(
			RocoEdgeCatalogPrice.from_projection(skin.catalog_price()),
			RocoEdgeCatalogCeiling.one()),
		int(skin.suit_id()))


func _view_offer(offer: RocoEdgeShopSpiritOffer) -> RocoEdgeCatalogSpiritOfferCard:
	return RocoEdgeCatalogSpiritOfferCard.create(
		_shown(String(offer.name()), String(offer.tips()),
			offer.icon_key(), int(offer.id()),
			int(offer.begin_time()), int(offer.end_time()),
			int(offer.promotion_badge_frame()), bool(offer.promotion_vip_exclusive()),
			bool(offer.promotion_limited_time()), bool(offer.promotion_show_price()),
			bool(offer.promotion_supported()), int(offer.promotion_unsupported_flag())),
		RocoEdgeCatalogPricing.create(
			RocoEdgeCatalogPrice.from_projection(offer.catalog_price()),
			RocoEdgeCatalogCeiling.one()),
		int(offer.index()))


static func _shown(card_name: String, card_tips: String, key: RocoEdgeResourceKey, id: int,
		begin_time: int, end_time: int, badge_frame: int, vip_exclusive: bool,
		limited_time: bool, show_price: bool, promotion_supported: bool,
		unsupported_hot_flag: int) -> RocoEdgeCatalogPresentation:
	return RocoEdgeCatalogPresentation.new(card_name, card_tips, key, id, begin_time,
		end_time, badge_frame, vip_exclusive, limited_time, show_price,
		promotion_supported, unsupported_hot_flag)
