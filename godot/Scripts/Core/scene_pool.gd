# lifecycle-exempt: nodes — managed typed node pool infrastructure
extends RefCounted
class_name RocoEdgeScenePool

## Level-2 managed object pool for dynamic leaf views (combat feedback numbers,
## skill candidate cards, etc.). Business scripts acquire and release pooled
## nodes through this owner instead of calling `instantiate()`, `add_child()`,
## or `queue_free()` directly.

var _prototype: PackedScene
var _container: Node
var _max_capacity: int
var _on_create: Callable
var _on_reset: Callable
var _active: Array[Node] = []
var _idle: Array[Node] = []
var _disposed := false


func _init(
	prototype: PackedScene,
	container: Node,
	max_capacity: int = 256,
	on_create: Callable = Callable(),
	on_reset: Callable = Callable(),
) -> void:
	assert(prototype != null, "RocoEdgeScenePool requires a PackedScene prototype")
	assert(container != null, "RocoEdgeScenePool requires a container Node")
	assert(max_capacity > 0, "RocoEdgeScenePool requires a positive capacity bound")
	_prototype = prototype
	_container = container
	_max_capacity = max_capacity
	_on_create = on_create
	_on_reset = on_reset


func max_capacity() -> int:
	return _max_capacity


func active_count() -> int:
	return _active.size()


func idle_count() -> int:
	return _idle.size()


func total_count() -> int:
	return _active.size() + _idle.size()


func acquire(evict_oldest := false) -> Node:
	if _disposed or _prototype == null or not is_instance_valid(_container):
		return null
	var node: Node = null
	while not _idle.is_empty():
		var candidate: Node = _idle.pop_back()
		if is_instance_valid(candidate):
			node = candidate
			break
	if node == null:
		if total_count() < _max_capacity:
			node = _prototype.instantiate()
			if node == null:
				push_error("RocoEdgeScenePool failed to instantiate prototype: %s" % _prototype.resource_path)
				return null
			_container.add_child(node)
			if _on_create.is_valid():
				_on_create.call(node)
			_reset_node(node)
		elif evict_oldest and not _active.is_empty():
			node = _active.pop_front()
			if not is_instance_valid(node):
				return acquire(evict_oldest)
			_reset_node(node)
		else:
			return null
	_active.append(node)
	return node


## Acquire a node and place it at `position` among the container's children.
## Ordering stays with the pool owner so business scripts never move nodes.
func acquire_at(position: int, evict_oldest := false) -> Node:
	var node := acquire(evict_oldest)
	if node == null:
		return null
	if is_instance_valid(_container) and is_instance_valid(node):
		_container.move_child(node, position)
	return node


func release(node: Node) -> bool:
	if node == null:
		return false
	var index := _active.find(node)
	if index < 0:
		return false
	_active.remove_at(index)
	if is_instance_valid(node):
		_reset_node(node)
		if _disposed:
			_destroy_node(node)
		else:
			_idle.append(node)
	return true


func release_all() -> void:
	while not _active.is_empty():
		var node: Node = _active.pop_back()
		if not is_instance_valid(node):
			continue
		_reset_node(node)
		if _disposed:
			_destroy_node(node)
		else:
			_idle.append(node)


func trim_idle(keep_count: int = 0) -> void:
	var target := maxi(0, keep_count)
	while _idle.size() > target:
		var node: Node = _idle.pop_back()
		if is_instance_valid(node):
			_destroy_node(node)


func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	release_all()
	trim_idle(0)
	_active.clear()
	_idle.clear()
	_container = null
	_prototype = null
	_on_create = Callable()
	_on_reset = Callable()


func _reset_node(node: Node) -> void:
	if node.has_method(&"on_pool_reset"):
		node.call(&"on_pool_reset")
	if _on_reset.is_valid():
		_on_reset.call(node)
	var canvas := node as CanvasItem
	if canvas != null:
		canvas.visible = false


func _destroy_node(node: Node) -> void:
	var parent := node.get_parent()
	if parent != null:
		parent.remove_child(node)
	node.queue_free()
