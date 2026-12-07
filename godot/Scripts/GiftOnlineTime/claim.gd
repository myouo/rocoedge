extends RefCounted
class_name RocoEdgeGiftOnlineTimeClaimGuard


## 在线时长礼包领取的 `isPlaying` 守卫。
##
## 它盖住请求与整段动画：第二个按下在两者之间都必须什么都不做。动画的节拍仍是窗口的，
## 因为节拍是场景里的 `Beat`；这里只回答"现在还能不能领"。

var _playing := false
var _epoch := 0


func reset() -> void:
	_playing = false
	_epoch += 1


func playing() -> bool:
	return _playing

func epoch() -> int:
	return _epoch

func is_current(epoch: int) -> bool:
	return _playing and epoch == _epoch


## 抬手就置位，且在请求之前——这样动画的回调不能把第二次按下放进第二次领取。
func begin() -> bool:
	if _playing:
		return false
	_playing = true
	_epoch += 1
	return true


## 动画走完、回执打开之前落下守卫。窗口关闭时 `cancel()` 已经清掉它，此时返回 false。
func finish(epoch: int) -> bool:
	if not is_current(epoch):
		return false
	_playing = false
	return true


## 失败、关闭或中途取消：守卫回到可领取。
func cancel() -> void:
	_playing = false
	_epoch += 1
