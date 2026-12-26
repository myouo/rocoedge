extends RocoEdgeMarketPort
class_name RocoEdgeMarketHostAdapter

## The production side of the market port. It reads the native catalog and receipt and republishes
## them as the records the window and its fixtures draw; the native classes do not cross it.

## The entry's own `max_buy_count`, kept attached to the record that owns the rule.
class EntryCeiling extends RocoEdgeCatalogCeiling:
	var _record: RocoEdgeMarketItem

	func _init(record: RocoEdgeMarketItem) -> void:
		_record = record

	func count(is_vip: bool, balance: int) -> RocoEdgeCatalogBuyLimit:
		return RocoEdgeCatalogBuyLimit.available(int(_record.max_buy_count(is_vip, balance)))


var _host: RocoEdgeRuntimeHost = null
var _binding := RocoEdgeHostBinding.new()


func _init(host: RocoEdgeRuntimeHost) -> void:
	_host = host
	_binding.connect_to(host, &"market_page_ready", _on_page_ready)
	_binding.connect_to(host, &"market_purchased", _on_purchased)
	_binding.connect_to(host, &"shop_recharge_url_ready", _on_recharge_url_ready)
	_binding.connect_to(host, &"session_command_failed", _on_command_failed)


func detach() -> void:
	if _host == null:
		return
	_binding.disconnect_all()
	_host = null


func assets() -> RocoEdgeRuntimeHost:
	return _host


func query(tab: int, tag: int) -> bool:
	return _host.market_query(tab, tag)


func buy_quantity(index: int, count: int) -> RocoEdgeRequestAdmission:
	return _host.market_buy_quantity(index, count)


func buy_components(index: int, components: PackedInt32Array) -> RocoEdgeRequestAdmission:
	return _host.market_buy_components(index, components)


func buy(index: int, count: int, sub_index: String) -> bool:
	return _host.market_buy(index, count, sub_index)


func recharge_pending() -> bool:
	return _host.shop_recharge_pending()


func recharge_url(quantity: int) -> bool:
	return _host.shop_recharge_url(quantity)


func vip_recharge_url() -> bool:
	return _host.shop_vip_recharge_url()


# --- replies -----------------------------------------------------------------


func _on_page_ready(page: RocoEdgeMarketPage) -> void:
	var record := RocoEdgeOfficialMarketPage.new()
	record.vip_level = int(page.vip_level())
	record.coin = int(page.coin())
	record.server_time = int(page.server_time())
	for entry: RocoEdgeMarketItem in page.entries():
		record.entries.append(_view_entry(entry))
	page_ready.emit(record)


func _on_purchased(purchase: RocoEdgeMarketPurchase) -> void:
	var record := RocoEdgeOfficialPurchaseReceipt.new()
	var rewards: Array[RocoEdgeMarketReward] = []
	rewards.assign(purchase.rewards())
	record.reward_count = rewards.size()
	for reward: RocoEdgeMarketReward in rewards:
		record.rewards.append(RocoEdgeOfficialPurchaseReceipt.Reward.new(
			int(reward.id()), int(reward.count()), int(reward.item_type())))
	purchased.emit(record)


func _on_recharge_url_ready(url: String) -> void:
	recharge_url_ready.emit(url)


func _on_command_failed(id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	command_failed.emit(id, operation, error)


# --- the native records, read once -------------------------------------------


func _view_entry(entry: RocoEdgeMarketItem) -> RocoEdgeCatalogMarketEntryCard:
	var components: Array[RocoEdgeCatalogMarketComponentCard] = []
	for component: RocoEdgeMarketComponent in entry.components():
		components.append(_view_component(component))
	return RocoEdgeCatalogMarketEntryCard.create(
		_shown(String(entry.name()), String(entry.tips()), entry.icon_key(),
			int(entry.id()), int(entry.begin_time()), int(entry.end_time()),
			int(entry.promotion_badge_frame()), bool(entry.promotion_vip_exclusive()),
			bool(entry.promotion_limited_time()), bool(entry.promotion_show_price()),
			bool(entry.promotion_supported()), int(entry.promotion_unsupported_flag())),
		RocoEdgeCatalogPricing.create(
			RocoEdgeCatalogPrice.from_projection(entry.catalog_price()),
			EntryCeiling.new(entry)),
		int(entry.index()), int(entry.week_limit()), int(entry.month_limit()),
		int(entry.sold()), bool(entry.is_sold_out()), components)


func _view_component(component: RocoEdgeMarketComponent) -> RocoEdgeCatalogMarketComponentCard:
	return RocoEdgeCatalogMarketComponentCard.create(
		_shown(String(component.name()), "", component.icon_key(),
			int(component.id()), 0, 0, 0, false, false, true, true, 0),
		RocoEdgeCatalogPricing.create(
			RocoEdgeCatalogPrice.from_projection(component.catalog_price()),
			RocoEdgeCatalogCeiling.one()))


static func _shown(card_name: String, card_tips: String, key: RocoEdgeResourceKey, id: int,
		begin_time: int, end_time: int, badge_frame: int, vip_exclusive: bool,
		limited_time: bool, show_price: bool, promotion_supported: bool,
		unsupported_hot_flag: int) -> RocoEdgeCatalogPresentation:
	return RocoEdgeCatalogPresentation.new(card_name, card_tips, key, id, begin_time,
		end_time, badge_frame, vip_exclusive, limited_time, show_price,
		promotion_supported, unsupported_hot_flag)
