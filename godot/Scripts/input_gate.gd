extends RefCounted
class_name RocoEdgeInputGate

## 根场景持有的输入阻塞门。每个阻塞项只有一个名字和一个读取器，浮层视角
## （战斗舞台）与桌面视角（工作区）分别从同一张表推导，不再各写一份 OR 链。
## 这里只读取视图状态，不拥有节点，也不连接信号；根仍在信号到来时重新求值。

enum Scope {
	OVERLAY = 1,
	DESKTOP = 2,
	BOTH = OVERLAY | DESKTOP,
}

class Entry:
	var name: String
	var scopes: int
	var active: Callable

	func _init(entry_name: String, entry_scopes: int, entry_active: Callable) -> void:
		name = entry_name
		scopes = entry_scopes
		active = entry_active


var _entries: Array[Entry] = []


## 注册顺序就是报告顺序；同一个名字重复注册由调用方避免，这里不静默去重。
func add(name: String, scopes: int, active: Callable) -> void:
	_entries.append(Entry.new(name, scopes, active))


func clear() -> void:
	_entries.clear()


func overlay_blocked() -> bool:
	return not overlay_blockers().is_empty()


func desktop_blocked() -> bool:
	return not desktop_blockers().is_empty()


## 谁在挡，按注册顺序返回。根只关心布尔值，检查脚本用它证明具体的阻塞项。
func overlay_blockers() -> Array[String]:
	return _blockers(Scope.OVERLAY)


func desktop_blockers() -> Array[String]:
	return _blockers(Scope.DESKTOP)


func _blockers(scope: int) -> Array[String]:
	var blockers: Array[String] = []
	for entry in _entries:
		if (entry.scopes & scope) == 0 or not entry.active.is_valid():
			continue
		if bool(entry.active.call()):
			blockers.append(entry.name)
	return blockers
