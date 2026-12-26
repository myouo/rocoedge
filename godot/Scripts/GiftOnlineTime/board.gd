extends RefCounted
class_name RocoEdgeGiftOnlineTimeBoard


## 在线时长礼包的棋盘状态：一次状态回复落下来的那几列，以及由此得到的显示判断。
##
## 这里不碰节点。哪一帧、哪个置灰、按钮是否可点，都是窗口拿这些判断去投影的。

var _holiday := false
var _slot := 0
var _claimed := 0
var _total := 0
var _claimable := false
var _answered := false
## One named display state per icon, already resolved from the shared `daily_rewards` semantics.
var _grayed: Array[bool] = []


func reset(icon_count: int) -> void:
	_holiday = false
	_slot = 0
	_claimed = 0
	_total = 0
	_claimable = false
	_answered = false
	_grayed.resize(icon_count)
	_grayed.fill(false)


func apply(holiday: bool, slot: int, grayed: Array[bool], claimed: int, total: int,
		claimable: bool) -> bool:
	if grayed.size() != _grayed.size():
		return false
	_holiday = holiday
	_slot = slot
	_claimed = claimed
	_total = total
	_claimable = claimable
	for index in _grayed.size():
		_grayed[index] = grayed[index]
	_answered = true
	return true


func answered() -> bool:
	return _answered


func holiday() -> bool:
	return _answered and _holiday


func slot() -> int:
	return _slot


## Whether the reply's shared claimability predicate says a claim is still available.
func ready() -> bool:
	return _answered and _claimable


func remaining() -> int:
	return _total - _claimed


func grayed(index: int) -> bool:
	return index >= 0 and index < _grayed.size() and _grayed[index]
