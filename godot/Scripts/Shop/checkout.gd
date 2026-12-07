extends RefCounted
class_name RocoEdgeShopCheckout

## The shop's payment arithmetic and the questions it asks, kept out of the window.
##
## The shared modal state -- which card is being bought, how many, which parts are ticked --
## stays on `RocoEdgeOfficialCatalogWindow`, because the 集市 walks the same dialogs. What lives
## here is the part only this window has: which token pays which shelf, what that token covers,
## and which gate stands between the question and the order. Everything is a pure function of a
## card, the player's profile and the newest balance, so the window keeps only the send.
##
## Every price below comes from the card's typed provider. When a token card's profile has not
## arrived, or a part has no price, the answer is a blocked "not quotable" question -- never a
## token count of zero or a fallback to the diamond price.

## How a card is paid for, off `RocoEdgeShopItem`.
const PAYS_DIAMONDS := 0
const PAYS_FRAGMENTS := 1
const PAYS_CRYSTALS := 2

## What one token is called. The worth of one is the host's business -- the profile prices every
## purchase with it -- but the words are the client's own labels.
const TOKEN_NAMES: Dictionary[int, String] = {PAYS_FRAGMENTS: "新炫装碎片", PAYS_CRYSTALS: "回忆水晶"}

## The two questions the client answers by leaving the shop.
const RECHARGE_NOTE := "洛克钻不足，请先充值。"
const VIP_NOTE := "该商品为 VIP 专属，开通 VIP 后即可购买。"

## The item types whose parts are paid in a token rather than in diamonds, and the token each
## one names (`getItemCostStr`'s split).
const FRAGMENT_ITEM_TYPE := 6
const CRYSTAL_ITEM_TYPE := 7

## A priced question. `total` is the diamond price the balance is checked against after the
## tokens have paid their part, `cost` is how many tokens leave, `question` is the line the alert
## asks, and `blocked` is the gate that stops the order instead -- the window only sends when it
## is empty.
class Quote extends RefCounted:
	var total := 0
	var cost := 0
	var question := ""
	var blocked := ""

	func _init(price_total: int, token_cost: int, text: String, block_note: String) -> void:
		total = price_total
		cost = token_cost
		question = text
		blocked = block_note

	static func priced(price_total: int, token_cost: int, text: String,
			block_note: String) -> Quote:
		return Quote.new(price_total, token_cost, text, block_note)

	static func not_quotable(reason: String = RocoEdgeCatalogQuote.NOT_QUOTABLE) -> Quote:
		return Quote.new(0, 0, "", reason)


## A card's question. The balance gate and the VIP gate stand in that order, as
## `CtlUIItemList.confirmBuy` asks them; a token-paid card quotes the token line, a skin asks its
## own question, and every other card quotes the diamond remainder.
static func card_quote(view: RocoEdgeCatalogCard, count: int,
		profile: RocoEdgeOfficialShopProfile, diamonds: int, is_vip: bool) -> Quote:
	var unit := view.quote(is_vip, count)
	if not unit.is_quoted():
		return Quote.not_quotable(unit.reason())
	var total := unit.amount()
	# Only an item card names a token; every other variant is paid in diamonds, which is what the
	# adapter used to write into the union's `pays_with` for skins, offers, suits and gifts.
	var item := view as RocoEdgeCatalogItemCard
	var pays_with := item.pays_with() if item != null else PAYS_DIAMONDS
	var cost := 0
	var line := ""
	if pays_with != PAYS_DIAMONDS:
		var token := _token_quote(profile, pays_with, total)
		if not token.is_quoted():
			return Quote.not_quotable(token.reason())
		cost = token.amount()
		# The offset is against the whole purchase, not one unit: buying three 炫装 with a full
		# token balance spends it once for all three, which is `checkItemCost(price * num)`.
		line = cost_line(profile, pays_with, total, cost, diamonds)
		if line == "":
			return Quote.not_quotable()
		var rest := diamond_remainder(profile, pays_with, total)
		if not rest.is_quoted():
			return Quote.not_quotable(rest.reason())
		total = rest.amount()
	var question := ""
	if cost > 0:
		question = line
	elif view is RocoEdgeCatalogSkinCard:
		question = "需要拥有对应宠物才可以使用外观哦！是否确认购买？"
	else:
		question = "是否确认消耗%d钻购买？" % total
	return Quote.priced(total, cost, question,
		_gate(view.presentation().hot, total, diamonds, is_vip))


## A 礼包 is always one unit and never reaches ConfirmBuy, so its quote is only the two gates.
## The price is the one the question quoted, not a fresh read: the press that confirms the line
## must check the number the player was reading.
static func gift_quote(view: RocoEdgeCatalogGiftCard, price: int, diamonds: int,
		is_vip: bool) -> Quote:
	return Quote.priced(price, 0, "",
		_gate(view.presentation().hot, price, diamonds, is_vip))


## A sheet's question. `item_type` is the first part's own type, which is what the client reads
## (`m_items[0].itemType`); the VIP sum is used whenever the buyer is a VIP and every ticked part
## has a VIP price. There is no VIP nag on this sheet, only the balance gate.
static func parts_quote(parts: Array[RocoEdgeCatalogItemCard],
		chosen: Dictionary[int, bool], item_type: int, vip_level: int,
		profile: RocoEdgeOfficialShopProfile, diamonds: int) -> Quote:
	var totals := RocoEdgeShopRoutes.chosen_totals(parts, chosen)
	if not totals.available:
		return Quote.not_quotable(totals.reason)
	var total := totals.price
	if vip_level > 0 and parts_vip_offered(parts, chosen):
		total = totals.vip_price
	var pays_with := PAYS_DIAMONDS
	if item_type == FRAGMENT_ITEM_TYPE:
		pays_with = PAYS_FRAGMENTS
	elif item_type == CRYSTAL_ITEM_TYPE:
		pays_with = PAYS_CRYSTALS
	var cost := 0
	var line := ""
	if pays_with != PAYS_DIAMONDS:
		var token := _token_quote(profile, pays_with, total)
		if not token.is_quoted():
			return Quote.not_quotable(token.reason())
		cost = token.amount()
		line = cost_line(profile, pays_with, total, cost, diamonds)
		if line == "":
			return Quote.not_quotable()
		var rest := diamond_remainder(profile, pays_with, total)
		if not rest.is_quoted():
			return Quote.not_quotable(rest.reason())
		total = rest.amount()
	var question := line if cost > 0 else "是否确认消耗%d钻购买？" % total
	var blocked := RECHARGE_NOTE if diamonds < total else ""
	return Quote.priced(total, cost, question, blocked)


## The client's `vipPrice >= 0` test, which is "does this leg offer a VIP price at all" rather
## than "is the sum positive". The normalized price answers exactly that, including the socket's
## negative sentinel.
static func parts_vip_offered(parts: Array[RocoEdgeCatalogItemCard],
		chosen: Dictionary[int, bool]) -> bool:
	for index: int in chosen:
		if index < parts.size():
			var price := parts[index].price()
			if price == null or not price.has_vip():
				return false
	return true


## `checkItemCost`: how many tokens the price takes, capped by what the player holds. The rule is
## the host's, so this reads the profile rather than keeping a second copy of the arithmetic.
static func token_cost(profile: RocoEdgeOfficialShopProfile, pays_with: int,
		price: int) -> RocoEdgeCatalogQuote:
	if profile == null:
		return RocoEdgeCatalogQuote.not_quotable()
	return profile.token_cost(pays_with, price)


## `getItemCostStr`'s other half: the diamonds left once the tokens have covered their part.
static func diamond_remainder(profile: RocoEdgeOfficialShopProfile, pays_with: int,
		price: int) -> RocoEdgeCatalogQuote:
	if profile == null:
		return RocoEdgeCatalogQuote.not_quotable()
	return profile.diamond_remainder(pays_with, price)


## The token count the question quotes. A profile that has not arrived cannot price a token card,
## so the question is blocked instead of quoting nothing and charging diamonds.
static func _token_quote(profile: RocoEdgeOfficialShopProfile, pays_with: int,
		total: int) -> RocoEdgeCatalogQuote:
	return token_cost(profile, pays_with, total)


## `getItemCostStr`, the question a token purchase asks: what leaves the token balance, what
## leaves the diamond one, and what the player has of each. An empty string is the provider's
## "cannot show this line" answer; the caller turns that into a blocked question.
static func cost_line(profile: RocoEdgeOfficialShopProfile, pays_with: int, total: int,
		cost: int, diamonds: int) -> String:
	if profile == null:
		return ""
	var held := profile.token_balance(pays_with)
	if not held.is_quoted():
		return ""
	var rest := diamond_remainder(profile, pays_with, total)
	if not rest.is_quoted():
		return ""
	var token_name := TOKEN_NAMES[pays_with]
	var line := "是否消耗%d个%s" % [cost, token_name]
	if rest.amount() != 0:
		line += "和%d洛克钻" % rest.amount()
	line += "进行购买？"
	line += "\n当前拥有%s:%d，洛克钻:%d" % [token_name, held.amount(), diamonds]
	return line


## The two gates every card and gift shares, in the client's order: the balance first, then the
## VIP badge.
static func _gate(hot: int, total: int, diamonds: int, is_vip: bool) -> String:
	if diamonds < total:
		return RECHARGE_NOTE
	if hot >= 3 and not is_vip:
		return VIP_NOTE
	return ""
