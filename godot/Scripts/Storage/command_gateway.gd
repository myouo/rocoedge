extends RefCounted
class_name RocoEdgeStorageCommandGateway


## 存储窗口的唯一写入口：空动作（没有宿主可用来构造请求）、忙碌判定和启动失败
## 都在这里短路。宿主、状态栏和渲染都由协调器通过 Callable 接进来，这里只做判断。

var _busy: Callable
var _missing_host: Callable
var _start_failed: Callable
var _started: Callable


func _init(busy: Callable, missing_host: Callable, start_failed: Callable, started: Callable) -> void:
	_busy = busy
	_missing_host = missing_host
	_start_failed = start_failed
	_started = started


func request(operation: int, action: Callable) -> bool:
	if not action.is_valid():
		# 空动作只会来自“没有宿主可用来构造请求”的调用点：它们都写成
		# `_host.x if _host != null else Callable()`。下面的 `call()` 分支会告诉
		# 用户请求没有启动，这里以前什么都不说，于是整个加载悄无声息地消失。
		_missing_host.call(operation)
		return false
	if bool(_busy.call(operation)):
		return false
	if not bool(action.call()):
		_start_failed.call()
		return false
	_started.call()
	return true
