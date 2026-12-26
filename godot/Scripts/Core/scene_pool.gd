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
var _transitioning := false


func _init(
	prototype: PackedScene,
	container: Node,
	max_capacity: int = 256,
	on_create: Callable = Callable(),
	on_reset: Callable = Callable(),
) -> void:
	if prototype == null:
		push_error("RocoEdgeScenePool requires a PackedScene prototype")
		_disposed = true
	if container == null:
		push_error("RocoEdgeScenePool requires a container Node")
		_disposed = true
	if max_capacity <= 0:
		push_error("RocoEdgeScenePool requires a positive capacity bound")
		_disposed = true
	_prototype = prototype
	_container = container
	_max_capacity = max(1, max_capacity)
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


func _can_admit() -> bool:
	return not _disposed and _prototype != null and is_instance_valid(_container) and not _container.is_queued_for_deletion()


func acquire(evict_oldest := false) -> Node:
	if _transitioning or not _can_admit():
		return null
	# Adding a child, resetting its visibility and invoking the owner all run
	# synchronous callbacks. The node being prepared already owns its slot.
	_transitioning = true
	var node := _acquire(evict_oldest)
	_transitioning = false
	return node


func _acquire(evict_oldest: bool) -> Node:
	if _active.size() >= _max_capacity: _prune_retired(_active)
	var node := _pop_live(_idle)
	if node == null:
		# Removing a queued node can synchronously retire the owner.
		if not _can_admit(): return null
		if total_count() < _max_capacity:
			node = _prototype.instantiate()
			if node == null:
				push_error("RocoEdgeScenePool failed to instantiate prototype: %s" % _prototype.resource_path)
				return null
			_container.add_child(node)
			if is_instance_valid(node) and not node.is_queued_for_deletion() and _on_create.is_valid():
				_on_create.call(node)
		elif evict_oldest and not _active.is_empty():
			node = _active.pop_front()
		else:
			return null
		if not is_instance_valid(node): return null
		_reset_node(node)
	if not is_instance_valid(node): return null
	if not _can_admit() or node.is_queued_for_deletion():
		_destroy_node(node)
		return null
	_active.append(node)
	return node


## A freed entry cannot even be assigned to a typed Node local. Check it
## inside its array first, including during teardown after the parent left.
func _pop_live(nodes: Array[Node], keep := 0) -> Node:
	while nodes.size() > keep:
		if not is_instance_valid(nodes.back()):
			nodes.pop_back()
			continue
		var node: Node = nodes.pop_back()
		if not node.is_queued_for_deletion(): return node
		_destroy_node(node)
	return null


func _prune_retired(nodes: Array[Node]) -> void:
	var retiring: Array[Node] = []
	for index in range(nodes.size() - 1, -1, -1):
		if not is_instance_valid(nodes[index]):
			nodes.remove_at(index)
		elif nodes[index].is_queued_for_deletion():
			retiring.append(nodes[index])
			nodes.remove_at(index)
	# Finish editing the list before tree_exited can release or dispose it.
	for index in range(retiring.size()):
		if is_instance_valid(retiring[index]): _destroy_node(retiring[index])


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
	if not is_instance_valid(node):
		return false
	var index := _active.find(node)
	if index < 0:
		return false
	_active.remove_at(index)
	_recycle(node)
	return true


func _recycle(node: Node) -> void:
	var previous := _transitioning
	_transitioning = true
	_reset_node(node)
	if is_instance_valid(node):
		if _disposed or node.is_queued_for_deletion():
			_destroy_node(node)
		else:
			_idle.append(node)
	_transitioning = previous


func release_all() -> void:
	while not _active.is_empty():
		var node := _pop_live(_active)
		if node != null: _recycle(node)


func trim_idle(keep_count: int = 0) -> void:
	var target := maxi(0, keep_count)
	if target > 0: _prune_retired(_idle)
	while _idle.size() > target:
		var node := _pop_live(_idle, target)
		if node != null: _destroy_node(node)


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
	if node.is_queued_for_deletion(): return
	if node.has_method(&"on_pool_reset"):
		node.call(&"on_pool_reset")
	if not is_instance_valid(node) or node.is_queued_for_deletion(): return
	if _on_reset.is_valid():
		_on_reset.call(node)
	if not is_instance_valid(node) or node.is_queued_for_deletion(): return
	var canvas := node as CanvasItem
	if canvas != null:
		canvas.visible = false


func _destroy_node(node: Node) -> void:
	var previous := _transitioning
	_transitioning = true
	var parent := node.get_parent()
	if parent != null:
		parent.remove_child(node)
	if is_instance_valid(node) and not node.is_queued_for_deletion():
		node.queue_free()
	_transitioning = previous
