extends RefCounted
class_name RocoEdgeShellServerFlow

## 选服的编排：目录分页、经典/H5 两段、推荐游标、精确编号与入服命令。
## 宿主、目录视图和页面状态仍归 shell 所有；这里只按需读取，不复制一份可失步的引用。
## 异步回执和命令提交都落在本流程，shell 只负责把页面切换和渲染交给它。

const PAGE_SIZE := 8
const H5_FIRST_ROOM := 251

var _servers: RocoEdgeOfficialServersScreen = null
var _host_provider := Callable()
var _render := Callable()
var _catalog_provider := Callable()
var _loading_visible := Callable()
var _selected_room := 1
var _recommended_room: RocoEdgeOfficialServerRoom = null
var _recommend_first: Variant = null
var _requested_directory_first := 1


func setup(
	servers: RocoEdgeOfficialServersScreen,
	host_provider: Callable,
	render: Callable,
	catalog_provider: Callable,
	loading_visible: Callable
) -> void:
	_servers = servers
	_host_provider = host_provider
	_render = render
	_catalog_provider = catalog_provider
	_loading_visible = loading_visible


## 宿主换绑：下一页的目录读取、推荐游标和在途目录身份一起退役。
func reset_for_unbind() -> void:
	_recommended_room = null
	_recommend_first = null
	_requested_directory_first = 1


## 身份切换：上一个账号的推荐游标不再属于当前页面，手动选中的房间保留。
func reset_for_identity_change() -> void:
	_recommended_room = null
	_recommend_first = null


func selected_room() -> int:
	return _selected_room


## Back belongs to the navigation chain; the flow stays the only caller of the
## page's number pad so the shell never reaches into the screen's private nodes.
func server_id_dialog_open() -> bool:
	return _servers != null and _servers.server_id_dialog_open()


func close_server_id_dialog() -> void:
	if _servers != null:
		_servers.close_server_id_dialog()


func recommended_room() -> RocoEdgeOfficialServerRoom:
	return _recommended_room


func requested_directory_first() -> int:
	return _requested_directory_first


## 会话快照里的房间是服务端确认过的落点；它只覆盖正向编号。
func on_session_room(room: int) -> void:
	if room > 0:
		_selected_room = room


## 这些绑定名只属于选服页；shell 在分页前把它们交给本流程，避免一个巨大的
## `_on_action` 同时知道所有页面的动作。
func handles_action(binding: String) -> bool:
	return (
		binding in [
			"Previous", "Next", "ClassicServers", "H5Servers", "First", "Last",
			"Recommend", "Enter", "ServerId", "ServerIdCancel", "ServerIdConfirm",
		]
		or binding.begins_with("ServerPage")
		or binding.begins_with("Room")
	)


func on_action(binding: String) -> void:
	var host: Variant = _host()
	if host == null:
		return
	match binding:
		"Previous":
			var begin := int(host.account_server_page_begin())
			query_directory(249 if begin == H5_FIRST_ROOM else maxi(1, begin - PAGE_SIZE))
		"Next":
			var begin := int(host.account_server_page_begin())
			query_directory(H5_FIRST_ROOM if begin == 249 else begin + PAGE_SIZE)
		"ClassicServers":
			query_directory(1)
		"H5Servers":
			query_directory(H5_FIRST_ROOM)
		"First":
			query_directory(1 if int(host.account_server_page_begin()) < H5_FIRST_ROOM else H5_FIRST_ROOM)
		"Last":
			var first := 1 if int(host.account_server_page_begin()) < H5_FIRST_ROOM else H5_FIRST_ROOM
			var total := int(host.account_server_total_rooms())
			query_directory(first + PAGE_SIZE * maxi(0, (total - 1) / PAGE_SIZE))
		"Recommend":
			if _recommend_first == null:
				var submitted := bool(host.query_server_recommendations(_requested_directory_first))
				_render_now()
				# A refused read dispatches nothing and reports nothing. Keep the
				# authored page and put the refusal on the screen's own status line.
				if not submitted:
					_servers.show_notice("暂时无法读取推荐服务器，请稍后重试。")
			else:
				advance_recommendation()
		"Enter":
			if _recommended_room != null:
				enter_server(_recommended_room.id)
		"ServerId":
			_servers.open_server_id_dialog()
		"ServerIdCancel":
			_servers.close_server_id_dialog()
		"ServerIdConfirm":
			_confirm_server_id()
		_:
			if binding.begins_with("ServerPage"):
				_open_page(binding)
			elif binding.begins_with("Room"):
				_open_room(host, binding)


func enter_server(room_id: int) -> void:
	var host: Variant = _host()
	if host == null or _servers == null or not RocoEdgeHostBinding.require_host(host, _servers, "enter_server"):
		return
	if _loading_visible.call() or host.account_server_directory_pending() or room_id <= 0:
		return
	if host.account_server_rooms().size() > _servers.directory_capacity():
		return
	var submitted: bool = host.start_login_by_room(room_id)
	_render_now()
	if not submitted:
		_servers.show_notice("暂时无法提交入服请求，请稍后重试。")


func query_directory(room_id: int) -> void:
	var host: Variant = _host()
	if host == null or _servers == null or not RocoEdgeHostBinding.require_host(host, _servers, "query_directory"):
		return
	if host.account_server_directory_pending():
		return
	var submitted: bool = host.query_server_directory(room_id)
	if submitted:
		var first := 1 if room_id < H5_FIRST_ROOM else H5_FIRST_ROOM
		if first != _requested_directory_first:
			_recommended_room = null
			_recommend_first = null
		_requested_directory_first = first
	_render_now()
	if not submitted:
		_servers.show_notice("暂时无法读取服务器目录，请稍后重试。")


## 目录回执只更新游标和推荐；页面渲染仍由 shell 统一发起。
func on_directory(page_begin: int, _total_rooms: int, rooms: Array[RocoEdgeServerRoom]) -> void:
	var host: Variant = _host()
	if host == null:
		return
	var selected_visible := false
	for room in rooms:
		if room.id() == _selected_room:
			selected_visible = true
	if not selected_visible:
		_selected_room = rooms[0].id() if not rooms.is_empty() else 0
	var first := 1 if page_begin < H5_FIRST_ROOM else H5_FIRST_ROOM
	if _recommend_first != first and not host.account_server_recommendations_pending_for_room(_requested_directory_first):
		host.query_server_recommendations(first)
	_render_now()


func on_recommendations(first: int, _rooms: Array[RocoEdgeServerRoom]) -> void:
	if first != _requested_directory_first:
		return
	_recommend_first = first
	advance_recommendation()


func advance_recommendation() -> void:
	var host: Variant = _host()
	if host == null:
		return
	var rooms := room_records(host.account_server_recommendations_for_room(_requested_directory_first))
	if rooms.is_empty():
		_recommended_room = null
		_render_now()
		return
	var index := 0
	if _recommended_room != null:
		for i in range(rooms.size()):
			if rooms[i].id == _recommended_room.id:
				index = i
				break
	# Official getRec increments its cursor before selecting from the server list.
	_recommended_room = rooms[(index + 1) % rooms.size()]
	_render_now()


## The host's room objects and the checks' stand-ins share their accessors, not
## their type; the display record is the one shape the rest of the shell indexes.
func room_records(host_rooms: Variant) -> Array[RocoEdgeOfficialServerRoom]: # dynamic: duck-typed host room list.
	var rooms: Array[RocoEdgeOfficialServerRoom] = []
	var catalog: RocoEdgeOfficialCatalog = _catalog()
	for room: Variant in host_rooms:
		if room == null:
			continue
		var room_id := int(room.id())
		rooms.append(RocoEdgeOfficialServerRoom.from_room(
			room,
			catalog.server_name(room_id) if catalog != null else ""
		))
	return rooms


func _confirm_server_id() -> void:
	var host: Variant = _host()
	if host == null:
		return
	var room_id := _servers.server_id_value()
	if room_id <= 0:
		_servers.set_server_id_error("请输入 1-300 的服务器编号。")
		return
	if host.account_login_pending() or host.account_server_directory_pending() or _loading_visible.call():
		_servers.set_server_id_error("服务器目录正在读取或正在进入，请稍后重试。")
		return
	_servers.close_server_id_dialog()
	_selected_room = room_id
	enter_server(room_id)


func _open_page(binding: String) -> void:
	var host: Variant = _host()
	if host == null:
		return
	var slot := int(binding.trim_prefix("ServerPage"))
	var pages := _servers.server_page_buttons()
	if slot < 0 or slot >= pages.size():
		return
	var page := pages[slot]
	if not page.disabled and page.visible:
		var first := 1 if int(host.account_server_page_begin()) < H5_FIRST_ROOM else H5_FIRST_ROOM
		query_directory(first + PAGE_SIZE * (int(page.get_meta("page_number")) - 1))


func _open_room(host: Variant, binding: String) -> void:
	var slot := int(binding.trim_prefix("Room"))
	var rooms := room_records(host.account_server_rooms())
	if slot >= 0 and slot < rooms.size():
		_selected_room = rooms[slot].id
		enter_server(_selected_room)


func _render_now() -> void:
	if _render.is_valid():
		_render.call()


## 宿主是 shell 拥有的动态端口；这里只按需读取，不复制一份可失步的引用。
func _host() -> Variant: # dynamic: the shell's duck-typed host seam.
	return _host_provider.call() if _host_provider.is_valid() else null


## 目录同样不在这里留第二份：测试会直接替换 shell 的 catalog。
func _catalog() -> RocoEdgeOfficialCatalog:
	return _catalog_provider.call() as RocoEdgeOfficialCatalog if _catalog_provider.is_valid() else null
