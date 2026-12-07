extends RefCounted
class_name RocoEdgeGiftOnlineTimeClock


## 在线时长礼包的本地时钟状态：已经数过的秒数与是否在走。
##
## `Clock` 这个 `Timer` 节点仍由窗口拥有；这里只决定数字本身，以及什么时候该向服务器校准。
## 窗口负责把 `counting()` 投影成计时器的启停，因为只有它知道窗口是否可见。

var _seconds := 0
var _counting := false


func reset() -> void:
	_seconds = 0
	_counting = false


func seconds() -> int:
	return _seconds


func counting() -> bool:
	return _counting


## 回复落地后才开始走；第一个数字来自回复，不是从零数起。
func start() -> void:
	_counting = true


func stop() -> void:
	_counting = false


func seed_seconds(value: int) -> void:
	_seconds = value


## 本地走一秒。返回累计秒数，供窗口刷新标签。
func advance() -> int:
	_seconds += 1
	return _seconds


## 客户端的 `time % 300 == 0`。
func recheck_due() -> bool:
	return _seconds % RocoEdgeGiftOnlineTimeRules.RECHECK_SECONDS == 0
