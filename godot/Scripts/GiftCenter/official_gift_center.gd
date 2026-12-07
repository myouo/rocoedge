extends RocoEdgeOfficialWindow
class_name RocoEdgeOfficialGiftCenter

## The 礼包中心 -- the list `ui1797.swf` draws down the left of its own background, and the one
## window that reaches the other three.
##
## The client fills the list from the server. `UIMain` asks 0x0326AD, hears back
## `ZoneGiftCenter.QueryInfoRsp`, and every `ActInfo` in the reply becomes a row that opens
## `activityApp://<id>/ui<id>` -- a window it has never seen until the reply names it. None of the
## ids that reply can carry is one this port draws, and a row that opens nothing is a worse list
## than a short one, so the rows here come from the window's own list instead: the 礼包 windows RocoEdge
## hosts. That is the same list in the only sense that matters -- every row reaches a window --
## and it is the deviation this window carries, because the client's list is the server's answer
## and this one is the port's.
##
## The three windows are the shell's and not this window's. A press says which one it wants and
## stops there, and the shell opens it the way it opens any other page.
##
## The list and the window are one screen rather than two. `UIMain.updateUI` opens the row it is
## standing on as soon as it has rows at all -- the window behind the list is up before the player
## has asked for anything -- and `winLoad` hands `ctlList` to the window container, which is the
## list staying up and staying over the window it opened. So a press moves the window under the
## list and never puts the list away, and the window's own close is the frame's close: the client's
## `closeWin` calls `close`, so the shell takes this window down with the window that was open on
## it -- `dismissed` is where it hears about that -- and the player leaves from where the list was
## entered either way.
##
## This is also the one window in this directory whose art draws no close button -- `ui1797.swf`
## is a background and a list, and the frame around it in the client came from the activity window
## manager `openAsWin` puts around every activity -- so `ui_cancel` is the port's substitute for
## that frame.


## A row was taken. Carries the shell's own binding for the window it asks for, which is what
## every other button on the canvas says when it wants a page.
signal window_requested(binding: String)

## 场景行与底板在 `GiftCenter/scene_bindings.gd`；登记表和列表算术在 `GiftCenter/rules.gd`。
var _view: RocoEdgeGiftCenterSceneBindings
## The 礼包 windows this port hosts, in the order the hub lists them: the daily one first, which
## is the one a player comes back for.
##
## The list belongs to the window instance: process-lifetime state would outlive every hub the
## shell builds, and the lifecycle audit forbids `static var`.
var _entries: Array[RocoEdgeGiftCenterRules.Entry] = RocoEdgeGiftCenterRules.authored_entries()
## The row the list is open on, or -1 before it is ever opened. The client latches the same way
## (`m_curIndex` is only set when it is still -1), so reopening the hub comes back to the row the
## player left on rather than to the top of the list.
var _selected := -1


func _ready() -> void:
	_collect()


## The list comes up with a window already open on it. The client reaches the same state by opening
## row 0 out of `updateUI`, and this asks for the same window at the same moment: the row the list
## is standing on is the window the player is in, so a hub with no window under it is a frame with
## nothing in it. What the shell does with the ask is the shell's business; see the class note.
func open() -> void:
	visible = true
	_render()
	if _selected < 0:
		_select(0)
	_request(_selected)


## The window has no button of its own to close it with; see the class note.
func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		_dismiss()
		get_viewport().set_input_as_handled()


## The scene authors ten rows and the registry is shorter than that, so the extra ones are hidden
## rather than dropped -- the authored tree is the whole tree at every moment.
func _collect() -> void:
	_view = RocoEdgeGiftCenterSceneBindings.bind(self, _press)


func _render() -> void:
	var count := mini(_entries.size(), _view.rows.size())
	for index in _view.rows.size():
		var row := _view.rows[index]
		row.visible = index < count
		if index < count:
			RocoEdgeOfficialNodes.set_label_in(row, "txtName", _entries[index].title)
	_measure(count)


func _measure(count: int) -> void:
	if _view.plate == null or _view.rows.is_empty():
		return
	var height := (_view.rows[0].size.y + RocoEdgeGiftCenterRules.ROW_GAP) * count
	# The plate is one picture and not a nine-patch, and the client squashes it -- a `height`
	# assignment on a MovieClip is a `scaleY` in Flash -- so the port scales it the same way rather
	# than inventing a stretch the author did not draw. Its own authored height is the denominator
	# rather than a number written down twice: it is what the client's `mc_bg.height` reads back
	# before the assignment, and reading it here keeps the scale a ratio of the two sizes the scene
	# actually carries.
	_view.plate.scale.y = height / _view.plate.size.y
	if _view.footer != null:
		_view.footer.position.y = height + _view.plate.position.y - RocoEdgeGiftCenterRules.FOOTER_INSET


func _select(index: int) -> void:
	if index < 0 or index >= _view.rows.size() or index == _selected:
		return
	if _selected >= 0:
		_show_row(_selected, RocoEdgeGiftCenterRules.FRAME_IDLE)
	_selected = index
	_show_row(index, RocoEdgeGiftCenterRules.FRAME_SELECTED)


## The rows hold their plates as a child rather than a field -- `ctlBg`, the same clip under every
## row -- so this is the one lookup between the row and the shared frame walk.
func _show_row(index: int, frame: int) -> void:
	_show_frame(_view.rows[index].get_node_or_null("ctlBg") as Control, frame)


func _press(index: int) -> void:
	_select(index)
	_request(index)


## Ask the shell for the window the list is standing on. The two callers -- the click that took a
## row and the `open` that stands on one -- differ in nothing else: the client's `btnItem` and its
## `updateUI` are two ways into one `openWin`, so they are two ways into one ask here.
func _request(index: int) -> void:
	if index < 0 or index >= _entries.size():
		return
	window_requested.emit(_entries[index].binding)
