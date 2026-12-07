extends RefCounted
class_name RocoEdgeOfficialShellWindowKind

## The shell windows that mount on demand. Scenes/OfficialShell.tscn authors each
## slot's scene path and mounted name; this type only names the closed set and
## the 礼包 family's authored order (leaves first, then the hub).
enum Kind {
	SHOP,
	MARKET,
	MAIL,
	SPIRIT_BOOK,
	GIFT_CENTER,
	GIFT_DAILY_LOGIN,
	GIFT_ONLINE_TIME,
	GIFT_CONSUMPTION,
	MEMORY_CHALLENGE,
}

const GIFT_LEAF_KINDS: Array[int] = [
	Kind.GIFT_DAILY_LOGIN, Kind.GIFT_ONLINE_TIME, Kind.GIFT_CONSUMPTION]
const GIFT_KINDS: Array[int] = [
	Kind.GIFT_DAILY_LOGIN, Kind.GIFT_ONLINE_TIME, Kind.GIFT_CONSUMPTION, Kind.GIFT_CENTER]


static func all() -> Array[int]:
	return [
		Kind.SHOP, Kind.MARKET, Kind.MAIL, Kind.SPIRIT_BOOK,
		Kind.GIFT_CENTER, Kind.GIFT_DAILY_LOGIN, Kind.GIFT_ONLINE_TIME,
		Kind.GIFT_CONSUMPTION, Kind.MEMORY_CHALLENGE,
	]


static func gift_leaves() -> Array[int]:
	return GIFT_LEAF_KINDS.duplicate()


static func gifts() -> Array[int]:
	return GIFT_KINDS.duplicate()


static func slot_name(kind: int) -> StringName:
	match kind:
		Kind.SHOP: return &"Shop"
		Kind.MARKET: return &"Market"
		Kind.MAIL: return &"Mail"
		Kind.SPIRIT_BOOK: return &"SpiritBook"
		Kind.GIFT_CENTER: return &"GiftCenter"
		Kind.GIFT_DAILY_LOGIN: return &"GiftDailyLogin"
		Kind.GIFT_ONLINE_TIME: return &"GiftOnlineTime"
		Kind.GIFT_CONSUMPTION: return &"GiftConsumption"
		Kind.MEMORY_CHALLENGE: return &"MemoryChallenge"
	push_error("Unknown shell window kind: %d" % kind)
	return &""
