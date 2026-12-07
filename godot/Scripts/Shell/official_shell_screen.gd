extends Control
class_name RocoEdgeOfficialShellScreen

## One authored shell page. This base carries the traversal every page shares -- the label
## table, the action items, the status line and the asset binding -- and each scene attaches
## the script for its own page, so only that page's fields live in it. A Login scene has no
## server fields and a Servers scene has no ladder ones, because the type says so.

signal action_requested(binding: String)

class Item:
	var node: Control
	var binding: String
	var group: String
	var toggle: int
	var room: int
	var part: String

	func _init(
		source_node: Control,
		action_binding: String,
		shell_group: String,
		shell_toggle: int,
		shell_room: int,
		shell_part: String
	) -> void:
		node = source_node
		binding = action_binding
		group = shell_group
		toggle = shell_toggle
		room = shell_room
		part = shell_part

	static func from_visual(visual: Control, action_binding: String) -> Item:
		return Item.new(
			visual,
			action_binding,
			str(visual.get_meta("shell_group", "")),
			int(visual.get_meta("shell_toggle", 0)),
			int(visual.get_meta("shell_room", -1)),
			str(visual.get_meta("shell_part", ""))
		)

var key := ""
var _items: Array[Item] = []
var _labels: Dictionary[String, Label] = {}
var _status: Label
var _host: Variant = null
var _catalog: RocoEdgeOfficialCatalog


func set_catalog(catalog: RocoEdgeOfficialCatalog) -> void:
	_catalog = catalog


func bind_scene() -> void:
	key = _page_key()
	_status = $ShellStatus
	for node in find_children("*", "Control", true, false):
		if node.has_meta("source_index"):
			_bind_sprite(node)
		if node.has_meta("shell_label"):
			_labels[str(node.get_meta("shell_label"))] = node as Label
		if node.has_meta("shell_action") and node is BaseButton:
			node.pressed.connect(func() -> void: action_requested.emit(str(node.get_meta("shell_action"))))
		if node.has_meta("team_slot"):
			node.gui_input.connect(func(event: InputEvent) -> void:
				if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
					action_requested.emit("Pets")
			)
	_bind_page()
	visibility_changed.connect(_on_visibility_changed)
	set_process(false)


func bind_assets(runtime_host: Variant) -> void:
	_host = runtime_host
	_bind_page_assets(runtime_host)


## The scene's own page name. The scene attaches the script of its page, so the name is read
## from the type rather than passed in by the caller that navigated here.
func _page_key() -> String:
	return ""


## The page's own nodes, woken once when the scene is bound. The base has already traversed
## the tree and filled the label and action tables.
func _bind_page() -> void:
	pass


func _bind_page_assets(_runtime_host: Variant) -> void:
	pass


## The page's own state after the shared item pass. Everything the base writes is generic;
## anything keyed by page lives in the subclass that owns the nodes.
func _apply_page(_snapshot: RocoEdgeOfficialShellSnapshot) -> void:
	pass


## Whether this page draws the shared status line at all. Login, Servers and Ladder do.
func _shows_status() -> bool:
	return false


func _bind_sprite(visual: Control) -> void:
	var binding := str(visual.get_meta("shell_binding", ""))
	if not binding.is_empty():
		var button := visual as RocoEdgeOfficialTextureButton
		button.pressed.connect(func() -> void: action_requested.emit(binding))
		button.tooltip_text = {"Login":"扫码、本机 QQ 或免密登录","Ladder":"天梯赛","Pets":"宠物背包","Storage":"宠物仓库","SpiritBook":"宠物图鉴","Mail":"邮件","Shop":"钻石商城","Market":"集市","GiftCenter":"礼包中心","System":"系统设置","Unavailable":"此功能尚未接入"}.get(binding, "")
	_items.append(Item.from_visual(visual, binding))


func apply(snapshot: RocoEdgeOfficialShellSnapshot, books := false, shop := false) -> void:
	_status.visible = _shows_status()
	_status.text = snapshot.status
	_status.tooltip_text = _status.text
	for item: Item in _items:
		var node: Control = item.node
		var binding := item.binding
		var room_slot := item.room
		if room_slot >= 0:
			_render_room_part(item, snapshot)
			continue
		if binding.begins_with("Room"):
			_render_room_button(node, binding, snapshot)
			continue
		node.visible = {
			"Books": books,
			"Shop": shop,
			"Vip": snapshot.account.is_vip,
		}.get(item.group, true)
		if item.toggle != 0:
			node.visible = {39: not books, 40: books, 43: not shop, 44: shop}.get(item.toggle, true)
		if not node is BaseButton:
			continue
		if binding == "CancelOnline":
			node.visible = snapshot.page == RocoEdgeOfficialShellSnapshot.Page.ONLINE_CONFLICT
		if binding == "CancelMatch":
			node.visible = key == "Matching" and snapshot.ladder.cancel_visible
		if node is TextureButton:
			RocoEdgeOfficialTextureButton.set_disabled_state(node, _binding_disabled(binding, snapshot))
		else:
			node.disabled = _binding_disabled(binding, snapshot)
	_apply_page(snapshot)


## Room slots and room buttons only exist on the Servers page, which overrides both.
func _render_room_part(_item: Item, _snapshot: RocoEdgeOfficialShellSnapshot) -> void:
	pass


func _render_room_button(_node: Control, _binding: String, _snapshot: RocoEdgeOfficialShellSnapshot) -> void:
	pass


func _binding_disabled(binding: String, snapshot: RocoEdgeOfficialShellSnapshot) -> bool:
	var busy := snapshot.busy or snapshot.directory.pending
	match binding:
		"Login": return busy
		"Match": return not snapshot.ladder.can_match
		"CancelMatch": return not snapshot.ladder.can_cancel
		"Back": return busy and not snapshot.ladder.can_cancel
		# The inbox is a live query, so the button waits for a host to ask and for a session to
		# ask about. Both are the same two facts the home screen already renders its account
		# name from, so the button cannot disagree with the header above it.
		"Mail": return _host == null or snapshot.account.display_name.is_empty()
		# The shelves are live reads too -- every 礼包/皮肤/精灵 page and the 集市 are CGI round
		# trips -- so both entries wait on the same two facts the inbox does.
		"Shop", "Market": return _host == null or snapshot.account.display_name.is_empty()
		# The 礼包中心's own list is not a read -- it is the port's list of the windows it hosts --
		# but every row behind it opens a window that is one, and the hub is the only way in. So the
		# entry waits on the same two facts the inbox and the shelves do.
		"GiftCenter": return _host == null or snapshot.account.display_name.is_empty()
		"Unavailable": return true
	return false


func _set_label(binding: String, value: String) -> void:
	if _labels.has(binding):
		RocoEdgeOfficialLadderLabel.assign(_labels[binding], value)


func _find_binding(binding: String) -> BaseButton:
	for item: Item in _items:
		if item.binding == binding:
			return item.node as BaseButton
	return null


func _on_visibility_changed() -> void:
	_on_page_visibility_changed()


func _on_page_visibility_changed() -> void:
	pass
