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


func _render_server_navigation(snapshot: RocoEdgeOfficialShellSnapshot) -> void:
	var begin := snapshot.directory.page_begin
	var first := 1 if begin < 251 else 251
	var total := snapshot.directory.total_rooms
	var pages := maxi(1, ceili(float(total) / 8.0))
	var current := 1 + (begin - first) / 8
	var page_slots := _server_pages.size()
	var page_window := clampi(current - page_slots / 2, 1, maxi(1, pages - page_slots + 1))
	var rooms := snapshot.directory.rooms
	var capacity := int(get_meta("directory_capacity"))
	var overflow := rooms.size() > capacity
	if overflow:
		_status.text = "服务器列表超出界面容量，请稍后重试。"
		_status.show()
	for binding: String in ["First", "Previous", "Next", "Last"]:
		var button: BaseButton = _find_binding(binding)
		button.visible = current > 1 if binding in ["First", "Previous"] else current < pages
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
	return value if value >= 1 and value <= 300 else 0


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
		var stars := room.crowding_stars if room != null else 0
		node.visible = stars > 0
		if stars > 0 and node is TextureRect and not _star_frames.is_empty():
			var population := room.population
			var capacity := room.capacity
			var frame_index := 5 if capacity > 0 and population >= capacity else clampi(stars - 1, 0, _star_frames.size() - 1)
			node.texture = _star_frames[frame_index]
			node.size = node.texture.get_size()
		return
	var selected := snapshot.directory.selected_room
	var room_id := room.id if room != null else 0
	var selected_part := item.part == "Selected"
	var recommended_part := item.part == "Recommend"
	node.visible = room != null and ((room_id == selected) if selected_part else (snapshot.directory.recommendation_id > 0 and room_id == snapshot.directory.recommendation_id) if recommended_part else true)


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
		"First", "Last", "Recommend": return busy
		"Previous": return busy or snapshot.directory.page_begin <= 1
		"Next":
			var begin := snapshot.directory.page_begin
			if begin < 251:
				return busy or snapshot.directory.total_rooms <= 0
			var total := snapshot.directory.total_rooms
			return busy or total <= 0 or begin + 8 >= 251 + total
	return super._binding_disabled(binding, snapshot)


func _unhandled_input(event: InputEvent) -> void:
	if _server_id_dialog == null or not _server_id_dialog.visible: return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		close_server_id_dialog()
		get_viewport().set_input_as_handled()


func _on_page_visibility_changed() -> void:
	if not is_visible_in_tree(): close_server_id_dialog()
