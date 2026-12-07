extends RefCounted
class_name RocoEdgeGiftCenterRules


## 礼包中心的登记表与列表算术。中心本身没有宿主回复：列表是移植版自己的，
## 所以这里的行就是 `official_gift_center.gd` 会打开的那几个窗口；
## 场景节点由 `GiftCenter/scene_bindings.gd` 投影。

## `ctlBg.gotoAndStop`: one is a row at rest, three is the row the list is open on. Two is a
## transition the client never stops at -- it is in the symbol because the author drew it, not
## because anything asks for it -- so the port drives one and three and the generator authors two
## hidden, as it does for every frame no script reaches.
const FRAME_IDLE := 1
const FRAME_TRANSITION := 2
const FRAME_SELECTED := 3

## `UIMain.updateUI` sizes the plate the rows sit on to the rows it has: one row's height plus a
## five-unit gap for each of them, and the footer rides the plate's bottom edge twenty units up.
## Both numbers are the client's own and neither is read off the art.
##
## They are the client's *stage* units, which are not the units a row reports any more: the
## projection multiplies the 1.5 the shell is drawn at into every box it authors, so a row that
## measures five stage units of gap apart is seven and a half apart in the tree. `ZOOM` is the same
## factor `gift_scene.WINDOW_SCALE` writes, and keeping it in the arithmetic is what keeps the two
## numbers above readable as the AS3 they were read off.
const ZOOM := 1.5
const ROW_GAP := 5.0 * ZOOM
const FOOTER_INSET := 20.0 * ZOOM


## One row of the hub: the title the client's 活动时间 line leads with, and the shell binding
## that opens the window the row stands for.
class Entry:
	var title: String
	var binding: String

	func _init(entry_title: String, entry_binding: String) -> void:
		title = entry_title
		binding = entry_binding


## The 礼包 windows this port hosts, in the order the hub lists them: the daily one first, which
## is the one a player comes back for.
##
## `binding` is the shell's -- the string its `_on_action` routes on -- and not this window's,
## because the hub is a router and nothing else. The titles are the names the client's own
## 活动时间 line leads with, drawn from the activity config rather than from the art.
## Each call answers fresh records: a list held in a `const` is not something GDScript allows, and
## the lifecycle audit forbids `static var`.
static func authored_entries() -> Array[Entry]:
	return [
		Entry.new("每日登录礼包", "GiftDailyLogin"),
		Entry.new("在线时长礼包", "GiftOnlineTime"),
		Entry.new("消费礼包", "GiftConsumption"),
	]
