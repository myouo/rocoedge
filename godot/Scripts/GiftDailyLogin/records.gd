extends RefCounted
class_name RocoEdgeGiftDailyLoginRecords


## The 每日登录礼包's two records: one 累计登录 row off the reply, and the board those rows come
## on. Both are pure data; neither reads a node or a host.


## One 累计登录 slot, copied off the reply at the seam. The runtime hands over
## `RocoEdgeGiftCumulativeReward`; the checks hand over a stand-in with the same accessors.
class Row:
	var reward_index: int
	var required_days: int
	var claimed: bool
	var claimable: bool
	var reward_count: int

	func _init(index: int, days: int, done: bool, open: bool, count: int) -> void:
		reward_index = index
		required_days = days
		claimed = done
		claimable = open
		reward_count = count

	## The reply is duck-typed: the native DTO and the checks' FakeRow share this method surface.
	static func from_reply(value: Variant) -> Row: # dynamic: duck-typed host reply row.
		return Row.new(
			int(value.reward_index()),
			int(value.required_days()),
			bool(value.claimed()),
			bool(value.claimable()),
			int(value.reward_count()),
		)


## Everything one read says, and the flag that says whether a read has landed at all. `next_days`
## is a number the reply carries, not a countdown this side runs -- there is no timer on this
## window. `holiday` is the resolved day-kind presentation from the host; the reply's `showFlag`
## and `hasDailyGift` are not kept, because the client only ever asks them about the auto-close rule
## this port drops.
class Board:
	var answered := false
	var today_claimed := false
	var days := 0
	var next_days := 0
	var holiday := false
	var today_count := 0
	var rows: Array[Row] = []

	## The host payload is duck-typed by the checks, which model it as RefCounted.
	static func from_reply(status: RefCounted, is_holiday: bool) -> Board:
		var board := Board.new()
		board.today_claimed = bool(status.today_claimed())
		board.days = int(status.cumulative_login_days())
		board.next_days = int(status.next_reset_days())
		board.holiday = is_holiday
		board.today_count = int(status.today_reward_count())
		# dynamic: the status payload is the duck-typed host seam (native DTO or check fixture).
		var rewards: Variant = status.cumulative_rewards()
		for reward: Variant in rewards:
			board.rows.append(Row.from_reply(reward))
		board.answered = true
		return board
