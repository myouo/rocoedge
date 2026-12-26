extends RefCounted
class_name RocoEdgeDeferredUiImages

## One root owns visibility subscriptions and request consumers. Retained images
## belong to the native MediaCache; these entries hold only visible image leases.
signal failed(message: String)
enum Phase { QUEUED, PREPARING, READY, FAILED }
const MAX_ACTIVE := 6
## During an OS pressure interval, allow only one visible image to occupy
## preparation or upload. Already admitted work drains without replay.
const PRESSURE_ACTIVE := 1

class Entry:
	var source: String
	var size: Vector2i
	var users: Dictionary[RocoEdgeDeferredUiTexture, int] = {}
	var phase := Phase.QUEUED
	var request_id := 0
	var prepared: RocoEdgePreparedImage
	var upload: RocoEdgeMediaUpload
	func _init(texture: RocoEdgeDeferredUiTexture) -> void:
		source = texture.source
		size = texture.source_size
	func has_users() -> bool:
		return not users.is_empty()

class Observer:
	var item: CanvasItem
	var textures: Array[RocoEdgeDeferredUiTexture]
	var manager: WeakRef
	var active := false
	func _init(owner: CanvasItem, resources: Array[RocoEdgeDeferredUiTexture], image_owner: WeakRef) -> void:
		item = owner
		textures = resources
		manager = image_owner
	func changed() -> void:
		var owner := manager.get_ref() as RocoEdgeDeferredUiImages
		if owner != null:
			owner._visibility(self)

	func disconnect_owner() -> void:
		if is_instance_valid(item) and item.visibility_changed.is_connected(changed):
			item.visibility_changed.disconnect(changed)

class AnimationObserver extends Observer:
	var player: AnimationPlayer
	func _init(owner: CanvasItem, driver: AnimationPlayer, image_owner: WeakRef) -> void:
		super(owner, [], image_owner)
		player = driver
	func animation_changed(_name: StringName) -> void:
		libraries_changed()
	func libraries_changed() -> void:
		var owner := manager.get_ref() as RocoEdgeDeferredUiImages
		if owner != null:
			owner._refresh_animation(self)

	func disconnect_owner() -> void:
		super.disconnect_owner()
		if not is_instance_valid(player): return
		player.current_animation_changed.disconnect(animation_changed)
		player.animation_libraries_updated.disconnect(libraries_changed)
		player.animation_list_changed.disconnect(libraries_changed)

class Branch:
	var item: CanvasItem
	var manager: WeakRef
	func _init(owner: CanvasItem, image_owner: WeakRef) -> void:
		item = owner
		manager = image_owner
	func changed() -> void:
		var owner := manager.get_ref() as RocoEdgeDeferredUiImages
		if owner != null:
			owner._wake_branch(self)

var _host: Variant
var _entries: Dictionary[String, Entry] = {}
var _queued: Dictionary[String, Entry] = {}
var _requests: Dictionary[int, Entry] = {}
var _observers: Array[Observer] = []
# Explicit attachment of a pooled or lazy child can precede the wake of
# its hidden parent. Use stable instance IDs so a child freed before its
# parent detaches never has to be assigned to a typed Node loop variable.
var _observed_nodes: Dictionary[int, bool] = {}
var _dynamic_observers: Dictionary[int, Observer] = {}
var _branches: Dictionary[int, Branch] = {}
var _uploads: Array[Entry] = []
var _binding := preload("res://Scripts/media_result_binding.gd").new()
var _stopped := true
var _active_limit := MAX_ACTIVE
var _suppress_pump := false
var _epoch := 0

func _init() -> void:
	_binding.discarded.connect(_image_result_discarded)


func _image_result_discarded(id: int) -> void:
	if _stopped or not _requests.has(id): return
	_retire(_requests[id])
	_pump()


func bind(root: Node, host: Variant) -> void:
	unbind()
	_host = host
	_epoch = int(host.presentation_epoch())
	_stopped = false
	_binding.connect_to(host, &"asset_image_ready", _ready_image, CONNECT_DEFERRED)
	_binding.connect_to(host, &"asset_image_failed", _failed_image, CONNECT_DEFERRED)
	_binding.connect_to(host, &"asset_request_slot_available", _pump)
	_binding.connect_to(host, &"host_state_changed", _host_changed)
	_binding.connect_to(host, &"account_state_changed", _account_changed)
	_bind_subtree(root)
	_pump()

## Observe a lazily mounted subtree after initial root binding.
func attach_subtree(subtree: Node) -> void:
	if _stopped or not is_instance_valid(subtree): return
	_bind_subtree(subtree)
	_pump()

## Track a dynamically swapped Texture2D on an authored CanvasItem (for example
## a badge or element icon copied from a hidden scene Frames library). Retains
## the new deferred texture while visible, releases any replaced one, and cleans
## up automatically when the subtree detaches.
func sync_node_texture(item: CanvasItem, texture: Texture2D) -> void:
	if _stopped or not is_instance_valid(item):
		return
	var textures: Array[RocoEdgeDeferredUiTexture] = []
	_collect_textures(texture, textures)
	var id := item.get_instance_id()
	var existing: Observer = _dynamic_observers.get(id)
	if existing == null and not textures.is_empty():
		# Reuse the authored single-texture observer instead of subscribing the
		# same CanvasItem twice when a runtime swap follows initial binding.
		for observer: Observer in _observers:
			if observer.item == item and observer.textures.size() == 1:
				existing = observer
				_dynamic_observers[id] = observer
				break
	if existing != null:
		if textures == existing.textures:
			return
		if existing.active:
			for next_tex: RocoEdgeDeferredUiTexture in textures:
				if not existing.textures.has(next_tex):
					_retain_texture(next_tex)
			for prev_tex: RocoEdgeDeferredUiTexture in existing.textures:
				if not textures.has(prev_tex):
					_release_texture(prev_tex)
		existing.textures = textures
		_pump()
		return
	if textures.is_empty():
		return
	var observer := Observer.new(item, textures, weakref(self))
	_observers.append(observer)
	_dynamic_observers[id] = observer
	item.visibility_changed.connect(observer.changed)
	_visibility(observer)

## Release all branch/observer subscriptions and texture leases owned by a
## lazily unmounted subtree so no dangling observers or pinned assets remain.
func detach_subtree(subtree: Node) -> void:
	if not is_instance_valid(subtree): return
	for id: int in _observed_nodes.keys():
		var node := instance_from_id(id) as Node
		if not is_instance_valid(node) or node == subtree or subtree.is_ancestor_of(node):
			_observed_nodes.erase(id)
	for id: int in _dynamic_observers.keys():
		var node := instance_from_id(id) as Node
		if not is_instance_valid(node) or node == subtree or subtree.is_ancestor_of(node):
			_dynamic_observers.erase(id)
	for id: int in _branches.keys():
		var branch := _branches[id]
		if not is_instance_valid(branch.item) or branch.item == subtree or subtree.is_ancestor_of(branch.item):
			_branches.erase(id)
			if is_instance_valid(branch.item) and branch.item.visibility_changed.is_connected(branch.changed):
				branch.item.visibility_changed.disconnect(branch.changed)
	var retained_observers: Array[Observer] = []
	for observer in _observers:
		var matches := not is_instance_valid(observer.item) or observer.item == subtree or subtree.is_ancestor_of(observer.item)
		if matches:
			if observer.active:
				observer.active = false
				for texture in observer.textures:
					_release_texture(texture)
			observer.disconnect_owner()
		else:
			retained_observers.append(observer)
	_observers = retained_observers
	_pump()

func _bind_subtree(root: Node) -> void:
	var prev_suppress := _suppress_pump
	_suppress_pump = true
	var nodes: Array[Node] = [root]
	while not nodes.is_empty():
		if not is_instance_valid(nodes.back()):
			nodes.pop_back()
			continue
		var node: Node = nodes.pop_back()
		if node.is_queued_for_deletion(): continue
		var id := node.get_instance_id()
		if node is CanvasItem and not node.is_visible_in_tree():
			if _branches.has(id): continue
			if node.get_child_count() > 0 or (node.has_meta(&"deferred_ui_properties") and not _observed_nodes.has(id)):
				var branch := Branch.new(node, weakref(self))
				_branches[id] = branch
				node.visibility_changed.connect(branch.changed)
			continue
		nodes.append_array(node.get_children())
		if not node.has_meta(&"deferred_ui_properties") or _observed_nodes.has(id):
			continue
		var item := node as CanvasItem
		var parent := node.get_parent()
		while item == null and parent != null:
			item = parent as CanvasItem
			parent = parent.get_parent()
		if item == null:
			continue
		_observed_nodes[id] = true
		var properties: PackedStringArray = node.get_meta(&"deferred_ui_properties")
		if _dynamic_observers.has(id) and properties.size() == 1 and properties[0] == "texture":
			continue
		var textures: Array[RocoEdgeDeferredUiTexture] = []
		for property in properties:
			if property == "libraries" and node is AnimationPlayer:
				# `libraries` is a serialized field, not a readable Godot property.
				# Bind the actual selected movie and follow later selections; loading
				# every library would prepare every medal for one visible badge.
				var animation := AnimationObserver.new(item, node, weakref(self))
				_observers.append(animation)
				node.current_animation_changed.connect(animation.animation_changed)
				node.animation_libraries_updated.connect(animation.libraries_changed)
				node.animation_list_changed.connect(animation.libraries_changed)
				item.visibility_changed.connect(animation.changed)
				_refresh_animation(animation)
				_visibility(animation)
			else:
				_collect_textures(node.get(property), textures)
		if textures.is_empty():
			continue
		var observer := Observer.new(item, textures, weakref(self))
		_observers.append(observer)
		item.visibility_changed.connect(observer.changed)
		_visibility(observer)
	_suppress_pump = prev_suppress

func _refresh_animation(observer: AnimationObserver) -> void:
	if _stopped: return
	var textures: Array[RocoEdgeDeferredUiTexture] = []
	# assigned_animation also covers a paused or stopped movie's retained pose.
	var selected := observer.player.assigned_animation
	if not selected.is_empty() and observer.player.has_animation(selected):
		_collect_textures(observer.player.get_animation(selected), textures)
	if textures == observer.textures:
		return
	if observer.active:
		# Acquire shared/new sources before releasing superseded ones so an
		# unchanged atlas never loses its last owner during the handoff.
		for texture: RocoEdgeDeferredUiTexture in textures:
			if not observer.textures.has(texture): _retain_texture(texture)
		for texture: RocoEdgeDeferredUiTexture in observer.textures:
			if not textures.has(texture): _release_texture(texture)
	observer.textures = textures
	_pump()

func _wake_branch(branch: Branch) -> void:
	if _stopped or not branch.item.is_visible_in_tree(): return
	branch.item.visibility_changed.disconnect(branch.changed)
	_branches.erase(branch.item.get_instance_id())
	_bind_subtree(branch.item)
	_pump()

func _collect_textures(value: Variant, textures: Array[RocoEdgeDeferredUiTexture]) -> void:
	# dynamic: authored Godot property reflection stops at the known texture adapters.
	if value is RocoEdgeDeferredUiTexture:
		if not textures.has(value):
			textures.append(value)
	elif value is AtlasTexture:
		_collect_textures(value.atlas, textures)
	elif value is StyleBoxTexture:
		_collect_textures(value.texture, textures)
	elif value is AnimationLibrary:
		for name: StringName in value.get_animation_list():
			_collect_textures(value.get_animation(name), textures)
	elif value is Animation:
		for track: int in range(value.get_track_count()):
			for key: int in range(value.track_get_key_count(track)):
				_collect_textures(value.track_get_key_value(track, key), textures)
	elif value is Array:
		for child: Variant in value:
			_collect_textures(child, textures)
	elif value is Dictionary:
		for child: Variant in value.values():
			_collect_textures(child, textures)

func _visibility(observer: Observer) -> void:
	if _stopped: return
	var active := observer.item.is_visible_in_tree()
	if observer.active == active:
		return
	observer.active = active
	for texture in observer.textures:
		if active:
			_retain_texture(texture)
		else:
			_release_texture(texture)
	_pump()

func _retain_texture(texture: RocoEdgeDeferredUiTexture) -> void:
	if not _entries.has(texture.source):
		_entries[texture.source] = Entry.new(texture)
	var entry := _entries[texture.source]
	entry.users[texture] = entry.users.get(texture, 0) + 1
	if entry.phase == Phase.READY:
		texture.show_prepared(entry.prepared)
	elif entry.phase == Phase.QUEUED:
		_queued[entry.source] = entry

func _release_texture(texture: RocoEdgeDeferredUiTexture) -> void:
	if not _entries.has(texture.source):
		push_error("Deferred artwork consumer has no source entry: " + texture.source)
		return
	var entry := _entries[texture.source]
	var count: int = entry.users.get(texture, 0)
	if count <= 0:
		push_error("Deferred artwork consumer was released without admission: " + texture.source)
		return
	if count > 1:
		entry.users[texture] = count - 1
	else:
		entry.users.erase(texture)
		texture.release_prepared()
	if not entry.has_users():
		_retire(entry)

func _host_changed(phase: int, _detail: String) -> void:
	if phase == RocoEdgeHostPhase.READY:
		_account_changed()
		_pump()
	elif phase in [
		RocoEdgeHostPhase.STOPPING, RocoEdgeHostPhase.STOPPED,
		RocoEdgeHostPhase.BOOTSTRAP_FAILED, RocoEdgeHostPhase.SHUTDOWN_FAILED,
	]:
		for entry: Entry in _entries.values():
			_retire(entry)

func _account_changed() -> void:
	var epoch := int(_host.presentation_epoch())
	if epoch == _epoch:
		return
	_epoch = epoch
	# Guarded host callbacks from the old epoch are intentionally discarded.
	# Retire only in-flight request claims whose replies were dropped; READY
	# bundled UI textures are immutable public art and survive account changes.
	for entry: Entry in _entries.values():
		if entry.phase == Phase.PREPARING:
			_retire(entry)
	_pump()

func set_memory_pressure(constrained: bool) -> void:
	_active_limit = PRESSURE_ACTIVE if constrained else MAX_ACTIVE
	if not constrained:
		_pump()


func _pump() -> void:
	if _stopped or _suppress_pump or _queued.is_empty() or _host == null or _host.phase() != RocoEdgeHostPhase.READY:
		return
	for entry: Entry in _queued.values():
		if _requests.size() + _uploads.size() >= _active_limit:
			return
		if entry.phase != Phase.QUEUED or not entry.has_users():
			_queued.erase(entry.source)
			continue
		if not _host.can_schedule_asset_image():
			return
		entry.request_id = int(_host.allocate_asset_request_id())
		entry.phase = Phase.PREPARING
		_queued.erase(entry.source)
		if entry.request_id <= 0:
			_fail(entry, "界面图片请求编号无效")
			continue
		_requests[entry.request_id] = entry
		if not _host.prepare_bundled_ui_image(entry.request_id, entry.source, entry.size.x, entry.size.y):
			_requests.erase(entry.request_id)
			entry.request_id = 0
			if not _host.can_schedule_asset_image():
				entry.phase = Phase.QUEUED
				_queued[entry.source] = entry
				return
			_fail(entry, "界面图片准备请求未能启动")

func _ready_image(request_id: int, prepared: RocoEdgePreparedImage) -> void:
	if not _requests.has(request_id):
		return
	var entry := _requests[request_id]
	_requests.erase(request_id)
	entry.request_id = 0
	entry.prepared = prepared
	entry.upload = _host.open_media_upload(RocoEdgeMediaUpload.INTERACTIVE)
	_uploads.append(entry)
	advance_uploads()

func advance_uploads() -> void:
	if _stopped or _uploads.is_empty():
		return
	for entry: Entry in _uploads.duplicate():
		if not entry.has_users():
			_retire(entry)
			continue
		if entry.prepared.texture() == null:
			if not entry.upload.admit(Engine.get_process_frames(), entry.prepared.byte_size()):
				continue
			if entry.prepared.upload() == null:
				_fail(entry, entry.prepared.error_message())
				continue
		for texture: RocoEdgeDeferredUiTexture in entry.users:
			texture.show_prepared(entry.prepared)
		entry.phase = Phase.READY
		entry.upload.release()
		entry.upload = null
		_uploads.erase(entry)
	_pump()

func _failed_image(request_id: int, error: RocoEdgeRuntimeError) -> void:
	if not _requests.has(request_id):
		return
	var entry := _requests[request_id]
	_requests.erase(request_id)
	entry.request_id = 0
	_fail(entry, error.message())
	_pump()

func _fail(entry: Entry, message: String) -> void:
	if entry.upload != null: entry.upload.release()
	entry.upload = null
	_uploads.erase(entry)
	entry.prepared = null
	entry.phase = Phase.FAILED
	var detail := "界面图片加载失败，关闭后重开此页面可重试：%s (%s)" % [message, entry.source]
	push_warning(detail)
	failed.emit("界面图片加载失败，请关闭后重新打开此页面重试。")

func _retire(entry: Entry) -> void:
	if entry.upload != null: entry.upload.release()
	entry.upload = null
	var terminal_failure := entry.phase == Phase.FAILED
	var request_id := entry.request_id
	entry.request_id = 0
	_requests.erase(request_id)
	if request_id > 0 and is_instance_valid(_host):
		_host.cancel_asset_request(request_id)
	_uploads.erase(entry)
	for texture: RocoEdgeDeferredUiTexture in entry.users:
		texture.release_prepared()
	entry.prepared = null
	entry.phase = Phase.FAILED if terminal_failure else Phase.QUEUED
	if entry.phase == Phase.QUEUED and entry.has_users():
		_queued[entry.source] = entry
	else:
		_queued.erase(entry.source)

## Whether every currently visible consumer has finished preparing and uploading,
## or terminally failed. Startup reveals a page on this instead of painting the
## bundled artwork in pieces; an unavailable host counts as settled so a failed
## bootstrap still reaches its retry UI.
func is_settled() -> bool:
	if _stopped or _host == null:
		return true
	var phase: int = _host.phase()
	if phase in [
		RocoEdgeHostPhase.STOPPING, RocoEdgeHostPhase.STOPPED,
		RocoEdgeHostPhase.BOOTSTRAP_FAILED, RocoEdgeHostPhase.SHUTDOWN_FAILED,
	]:
		return true
	if phase != RocoEdgeHostPhase.READY:
		return false
	for entry: Entry in _entries.values():
		if not entry.has_users():
			continue
		if entry.phase != Phase.READY and entry.phase != Phase.FAILED:
			return false
	return true


## Whether every deferred-art texture currently bound under `subtree` has
## settled. A failed entry counts as settled: its authored placeholder remains.
## An imminent screen uses this to warm its authored animation against real art
## instead of starting it underneath the first image uploads.
func is_subtree_ready(subtree: Node) -> bool:
	if _stopped or _host == null or subtree == null or not is_instance_valid(subtree):
		return true
	var phase: int = _host.phase()
	if phase in [
		RocoEdgeHostPhase.STOPPING, RocoEdgeHostPhase.STOPPED,
		RocoEdgeHostPhase.BOOTSTRAP_FAILED, RocoEdgeHostPhase.SHUTDOWN_FAILED,
	]:
		return true
	if phase != RocoEdgeHostPhase.READY:
		return false
	for observer in _observers:
		if not observer.active or not is_instance_valid(observer.item):
			continue
		if observer.item != subtree and not subtree.is_ancestor_of(observer.item):
			continue
		for texture in observer.textures:
			var entry: Entry = _entries.get(texture.source)
			if entry != null and entry.phase != Phase.READY and entry.phase != Phase.FAILED:
				return false
	return true


func retry_failed() -> void:
	# Page/popup reopening is an explicit prerequisite retry. Frame animation
	# visibility changes cannot repeatedly retry a terminal file/decode error.
	for entry: Entry in _entries.values():
		if entry.phase == Phase.FAILED:
			entry.phase = Phase.QUEUED
			if entry.has_users():
				_queued[entry.source] = entry
	_pump()

func unbind() -> void:
	_stopped = true
	_active_limit = MAX_ACTIVE
	_binding.disconnect_all()
	for branch: Branch in _branches.values():
		if is_instance_valid(branch.item) and branch.item.visibility_changed.is_connected(branch.changed):
			branch.item.visibility_changed.disconnect(branch.changed)
	for observer in _observers:
		observer.disconnect_owner()
	for entry: Entry in _entries.values():
		_retire(entry)
	_entries.clear()
	_queued.clear()
	_requests.clear()
	_uploads.clear()
	_observers.clear()
	_dynamic_observers.clear()
	_branches.clear()
	_observed_nodes.clear()
	_host = null
