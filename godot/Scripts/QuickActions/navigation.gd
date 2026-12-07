extends RefCounted
class_name RocoEdgeQuickActionsNavigation


## 地图跳转的场景目录、容量状态和用户是否改过目标。协调器负责读写宿主偏好和
## 控件；这里只保存上一次快照并判断目录是否真的变了。
var _scenes: Array[RocoEdgeQuickScene] = []
var _scene_overflow := false
var _scene_edited := false


func reset() -> void:
	_scenes.clear()
	_scene_overflow = false
	_scene_edited = false


func scenes() -> Array[RocoEdgeQuickScene]:
	return _scenes


## 目录按编号和显示名比较；两者都没变时保留旧数组，避免每次刷新重建选择器。
func synchronize(value: Array[RocoEdgeQuickScene]) -> bool:
	var unchanged := value.size() == _scenes.size()
	if unchanged:
		for index in range(value.size()):
			if value[index].id() != _scenes[index].id() or value[index].display_name() != _scenes[index].display_name():
				unchanged = false
				break
	if not unchanged:
		_scenes.assign(value)
	return not unchanged


func set_overflow(value: bool) -> void:
	_scene_overflow = value


func scene_overflow() -> bool:
	return _scene_overflow


func mark_edited() -> void:
	_scene_edited = true


func edited() -> bool:
	return _scene_edited


## 要记住的目标地图：输入框里是纯数字时以它为准，否则用当前编号；越界返回 0。
func remembered_map(search_text: String, scene_id: int) -> int:
	var value := int(search_text) if search_text.is_valid_int() else scene_id
	return value if value > 0 and value <= 65535 else 0
