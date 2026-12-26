extends RocoEdgeOfficialShellScreen
class_name RocoEdgeOfficialServersScreen

## The server directory page: paged navigation, the crowding stars on each authored room cell,
## the recommended-room cursor and the exact-number dialog. The row and cell controls carry
## `shell_action`, so they join the base's item table here, where the page can see them.

var _star_frames: Array[Texture2D] = []
var _server_pages: Array[Button] = []
var _server_refresh: TextureButton
var _server_id_dialog: Control
var _server_id_input: LineEdit
var _server_id_error: Label
var _server_id_blocked := false


func _page_key() -> String:
	return "Servers"


func _shows_status() -> bool:
	return true


func _bind_page() -> void:
	for index in range(9):
		_server_pages.append(get_node("ServerListUI_1600/btn_page%d" % (index + 1)))
	_server_refresh = $ServerListUI_1600/refreshBtn
	_server_id_dialog = get_node_or_null("ServerIdDialog") as Control
	if _server_id_dialog != null:
		_server_id_input = _server_id_dialog.get_node_or_null("Panel/ServerNumber") as LineEdit
		_server_id_error = _server_id_dialog.get_node_or_null("Panel/Error") as Label
		if _server_id_input != null:
			_server_id_input.text_changed.connect(_on_server_id_changed)
			_server_id_input.text_submitted.connect(_on_server_id_submitted)
			_server_id_input.gui_input.connect(_on_server_id_input)
	# Directory cells and paging buttons are authored as actions without a sprite index, so the
	# base traversal connected them but did not put them in the item table. This page needs them
	# there: overflow has to disable the same controls the idle pass would.
	for node in find_children("*", "Control", true, false):
		if node is BaseButton and node.has_meta("shell_action") and not node.has_meta("source_index"):
			_items.append(RocoEdgeOfficialShellScreen.Item.from_visual(node, str(node.get_meta("shell_action"))))
	for frame: Texture2D in get_meta("star_frames", []):
		_star_frames.append(frame)


func _apply_page(snapshot: RocoEdgeOfficialShellSnapshot) -> void:
	_render_server_navigation(snapshot)
	_server_id_blocked = snapshot.busy or snapshot.directory.pending
	_refresh_server_id_confirm()


func _paging_result(snapshot: RocoEdgeOfficialShellSnapshot) -> RocoEdgeServerDirectoryPagingResult:
	return RocoEdgeServerDirectoryPaging.compute(
		snapshot.directory.page_begin,
		snapshot.directory.total_rooms,
		_server_pages.size()
	)


func _paging(snapshot: RocoEdgeOfficialShellSnapshot) -> RocoEdgeServerDirectoryPaging:
	return _paging_result(snapshot).paging()


func _render_server_navigation(snapshot: RocoEdgeOfficialShellSnapshot) -> void:
	var result: RocoEdgeServerDirectoryPagingResult = _paging_result(snapshot)
	var paging: RocoEdgeServerDirectoryPaging = result.paging()
	if paging == null:
		var failure: RocoEdgeRuntimeError = result.failure()
		var detail := RocoEdgeRuntimeErrorText.detail(failure)
		var warning_detail := detail if not detail.is_empty() else "invalid paging input"
		push_warning("rocoedge: server directory paging rejected: %s" % warning_detail)
		_status.text = "服务器目录参数无效，请稍后重试。"
		if not detail.is_empty():
			_status.text = "服务器目录参数无效：%s，请稍后重试。" % detail
		_status.show()
		for binding: String in ["First", "Previous", "Next", "Last"]:
			var button: BaseButton = _find_binding(binding)
			button.visible = false
		for page_button: Button in _server_pages:
			page_button.visible = false
			page_button.disabled = true
		return
	var pages := int(paging.page_count())
	var current := int(paging.page_number())
	var page_window := int(paging.page_window_start())
	var rooms := snapshot.directory.rooms
	var capacity := int(get_meta("directory_capacity"))
	var overflow := rooms.size() > capacity
	if overflow:
		_status.text = "服务器列表超出界面容量，请稍后重试。"
		_status.show()
	for binding: String in ["First", "Previous", "Next", "Last"]:
		var button: BaseButton = _find_binding(binding)
		button.visible = bool(paging.has_previous_page()) if binding in ["First", "Previous"] else bool(paging.has_next_page())
	for index in range(_server_pages.size()):
		var button := _server_pages[index]
		var number := page_window + index
		button.visible = number <= pages
		button.disabled = overflow or snapshot.busy or snapshot.directory.pending
		button.set_meta("page_number", number)
		var label := _labels["Page%d" % index] as Label
		label.text = str(number)
		label.add_theme_font_size_override("font_size", 28 if number == current else 20)
		label.add_theme_color_override("font_color", Color(107.0/255, 222.0/255, 250.0/255) if number == current else Color.WHITE)
	var recommended_name := snapshot.directory.recommendation_name
	_set_label("RecommendedRoom", recommended_name if not recommended_name.is_empty() else "正在读取推荐…" if snapshot.directory.recommendations_pending else "暂无推荐")
	_server_refresh.position.x = 800.0 - 370.0 + 30.0 * maxi(0, recommended_name.length() - 7) - _server_refresh.size.x / 2
	RocoEdgeOfficialTextureButton.set_disabled_state(_server_refresh, overflow or snapshot.busy or snapshot.directory.pending or snapshot.directory.recommendations_pending)
	if overflow:
		for item: RocoEdgeOfficialShellScreen.Item in _items:
			var button := item.node as BaseButton
			if button != null:
				RocoEdgeOfficialTextureButton.set_disabled_state(button, true)


## The server flow reports a refused command on the page's own status line; the
## scene authors one per screen, and this is the only writer the shell exposes.
func show_notice(message: String) -> void:
	if _status == null:
		return
	_status.text = message
	_status.show()


## Paged navigation and the room-capacity guard are page state, so the server
## flow asks this screen instead of reaching into its private fields.
func server_page_buttons() -> Array[Button]:
	return _server_pages


func directory_capacity() -> int:
	return int(get_meta("directory_capacity"))


func open_server_id_dialog() -> void:
	if _server_id_dialog == null or _server_id_input == null: return
	_server_id_input.text = ""
	set_server_id_error("")
	_server_id_dialog.show()
	_refresh_server_id_confirm()
	_server_id_input.grab_focus()


func close_server_id_dialog() -> void:
	if _server_id_dialog == null: return
	_server_id_dialog.hide()
	if _server_id_input != null and _server_id_input.has_focus():
		_server_id_input.release_focus()


## The shell's back chain needs to know whether the number pad is the top layer
## before it treats the server page itself as the floor.
func server_id_dialog_open() -> bool:
	return _server_id_dialog != null and _server_id_dialog.is_visible_in_tree()


## The shared room command accepts a u16; keep the input inside that wire range
## and let the server reject unknown but well-formed room numbers.
func server_id_value() -> int:
	if _server_id_input == null: return 0
	var text := _server_id_input.text.strip_edges()
	if text.is_empty() or not text.is_valid_int(): return 0
	var value := text.to_int()
	return value if RocoEdgeServerDirectoryPaging.room_id_valid(value) else 0


func set_server_id_error(message: String) -> void:
	if _server_id_error == null: return
	_server_id_error.text = message
	_server_id_error.visible = not message.is_empty()


func _refresh_server_id_confirm() -> void:
	var confirm := _find_binding("ServerIdConfirm") as BaseButton
	if confirm != null:
		confirm.disabled = _server_id_blocked or server_id_value() <= 0


func _on_server_id_changed(_text: String) -> void:
	set_server_id_error("")
	_refresh_server_id_confirm()


func _on_server_id_submitted(_text: String) -> void:
	action_requested.emit("ServerIdConfirm")


func _on_server_id_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		close_server_id_dialog()
		_server_id_input.accept_event()


func _render_room_part(item: RocoEdgeOfficialShellScreen.Item, snapshot: RocoEdgeOfficialShellSnapshot) -> void:
	var rooms := snapshot.directory.rooms
	var slot := item.room
	var room: RocoEdgeOfficialServerRoom = rooms[slot] if slot >= 0 and slot < rooms.size() else null
	var node: Control = item.node
	if item.part == "Stars":
		var frame_index := _crowding_frame(room.crowding if room != null else RocoEdgeServerRoomCrowding.UNKNOWN)
		node.visible = frame_index >= 0
		if frame_index >= 0 and node is TextureRect and frame_index < _star_frames.size():
			node.texture = _star_frames[frame_index]
			node.size = node.texture.get_size()
		return
	var selected := snapshot.directory.selected_room
	var room_id := room.id if room != null else 0
	var selected_part := item.part == "Selected"
	var recommended_part := item.part == "Recommend"
	node.visible = room != null and ((room_id == selected) if selected_part else (snapshot.directory.recommendation_id > 0 and room_id == snapshot.directory.recommendation_id) if recommended_part else true)


func _crowding_frame(crowding: int) -> int:
	match crowding:
		RocoEdgeServerRoomCrowding.UNKNOWN: return -1
		RocoEdgeServerRoomCrowding.ONE_STAR: return 0
		RocoEdgeServerRoomCrowding.TWO_STARS: return 1
		RocoEdgeServerRoomCrowding.THREE_STARS: return 2
		RocoEdgeServerRoomCrowding.FOUR_STARS: return 3
		RocoEdgeServerRoomCrowding.FIVE_STARS: return 4
		RocoEdgeServerRoomCrowding.FULL: return 5
		_:
			push_warning("rocoedge: unknown server crowding value %d" % crowding)
			return -1


func _render_room_button(node: Control, binding: String, snapshot: RocoEdgeOfficialShellSnapshot) -> void:
	var rooms := snapshot.directory.rooms
	var slot := int(binding.trim_prefix("Room"))
	var room: RocoEdgeOfficialServerRoom = rooms[slot] if slot >= 0 and slot < rooms.size() else null
	node.visible = room != null
	if node is TextureButton:
		RocoEdgeOfficialTextureButton.set_disabled_state(node, snapshot.busy or snapshot.directory.pending or room == null)
	if room != null:
		_set_label(binding, "%d %s" % [room.id, room.name])
		node.tooltip_text = "人数 %d/%d" % [room.population, room.capacity]


func _binding_disabled(binding: String, snapshot: RocoEdgeOfficialShellSnapshot) -> bool:
	var busy := snapshot.busy or snapshot.directory.pending
	if binding.begins_with("ServerPage"):
		return busy
	match binding:
		"Enter": return busy or snapshot.directory.recommendation_id <= 0
		"ClassicServers", "H5Servers": return busy
		# The exact-number entry stays available while the directory loads; only
		# an in-flight login/entry blocks it.
		"ServerSearch": return snapshot.busy
		"ServerIdConfirm": return busy or server_id_value() <= 0
		"ServerIdCancel": return false
		"First", "Last":
			return busy or _paging(snapshot) == null
		"Recommend": return busy
		"Previous":
			var previous_paging: RocoEdgeServerDirectoryPaging = _paging(snapshot)
			return busy or previous_paging == null or not bool(previous_paging.previous_enabled())
		"Next":
			var next_paging: RocoEdgeServerDirectoryPaging = _paging(snapshot)
			return busy or next_paging == null or not bool(next_paging.next_enabled())
	return super._binding_disabled(binding, snapshot)


func _unhandled_input(event: InputEvent) -> void:
	if _server_id_dialog == null or not _server_id_dialog.visible: return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		close_server_id_dialog()
		get_viewport().set_input_as_handled()


func _on_page_visibility_changed() -> void:
	if not is_visible_in_tree(): close_server_id_dialog()
