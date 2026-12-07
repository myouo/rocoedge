extends RefCounted
class_name RocoEdgeGiftOnlineTimeBoard


## 在线时长礼包的棋盘状态：一次状态回复落下来的那几列，以及由此得到的显示判断。
##
## 这里不碰节点。哪一帧、哪个置灰、按钮是否可点，都是窗口拿这些判断去投影的。

var _type := 0
var _slot := 0
var _claimed := 0
var _total := 0
var _answered := false
## `status[i] != 0`，与 `iconShow<i>` 一一对应。
var _grayed: Array[bool] = []


func reset(icon_count: int) -> void:
	_type = 0
	_slot = 0
	_claimed = 0
	_total = 0
	_answered = false
	_grayed.resize(icon_count)
	_grayed.fill(false)


func apply(status_type: int, slot: int, states: PackedInt32Array, claimed: int, total: int) -> void:
	_type = status_type
	_slot = slot
	_claimed = claimed
	_total = total
	for index in _grayed.size():
		_grayed[index] = index < states.size() and int(states[index]) != 0
	_answered = true


func answered() -> bool:
	return _answered


## `type != 1` 且已经有回复。
func holiday() -> bool:
	return _answered and _type != 1


func slot() -> int:
	return _slot


## "还有次数" 是 `times < alltimes`。
func ready() -> bool:
	return _answered and _claimed < _total


func remaining() -> int:
	return _total - _claimed


func grayed(index: int) -> bool:
	return index >= 0 and index < _grayed.size() and _grayed[index]
