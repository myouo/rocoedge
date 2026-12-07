extends RefCounted
class_name RocoEdgeMailSceneBindings


## The 邮件 scene, projected into records: the authored rows, the attachment grid, the toolbar,
## the pager and the detail panel. Every node comes from `Scenes/OfficialMail.tscn`; this module
## only collects references at the authored paths and never creates, moves or reorders a node.
## The root still wires the signals.


## One row of the list. `Hit` takes the whole row's pointer; everything else only draws.
class Row:
	var node: Control
	var plate: TextureRect
	var subject: Label
	var mark: TextureRect
	var new_flag: TextureRect
	var check: TextureRect
	var hit: RocoEdgeOfficialTextureButton

	static func from_node(source: Control) -> Row:
		var row := Row.new()
		row.node = source
		row.plate = source.get_node("Plate") as TextureRect
		row.subject = source.get_node("Subject") as Label
		row.mark = source.get_node("Icon") as TextureRect
		row.new_flag = source.get_node("New") as TextureRect
		row.check = source.get_node("Check") as TextureRect
		row.hit = source.get_node_or_null("Hit") as RocoEdgeOfficialTextureButton
		return row


## One attachment cell. Its drawing lives inside the hit button's content so a press scales it;
## the button only ever moves what it owns.
class Slot:
	var node: Control
	var icon: RocoEdgeOfficialRemoteImage
	var num: Label
	var got: TextureRect
	var hit: RocoEdgeOfficialTextureButton

	static func from_node(source: Control) -> Slot:
		var slot := Slot.new()
		slot.node = source
		slot.icon = _part(source, "Icon") as RocoEdgeOfficialRemoteImage
		slot.num = _part(source, "Num") as Label
		slot.got = _part(source, "Got") as TextureRect
		slot.hit = source.get_node_or_null("Hit") as RocoEdgeOfficialTextureButton
		return slot

	static func _part(source: Control, name: String) -> Node:
		return source.get_node_or_null("Hit/ButtonContent/%s" % name)

	func hide_slot() -> void:
		node.visible = false
		icon.release_pending()


class Toolbar:
	var close: RocoEdgeOfficialTextureButton
	var multi_toggle: RocoEdgeOfficialTextureButton
	var confirm: RocoEdgeOfficialTextureButton
	var cancel: RocoEdgeOfficialTextureButton
	var choose_all_box: TextureRect
	var choose_all_label: Label
	var choose_all_hit: RocoEdgeOfficialTextureButton


class Pager:
	var count: Label
	var page: Label
	var empty: CanvasItem
	var previous: RocoEdgeOfficialTextureButton
	var next: RocoEdgeOfficialTextureButton

	func show_arrows(has_previous: bool, has_next: bool) -> void:
		RocoEdgeOfficialTextureButton.set_disabled_state(previous, not has_previous)
		RocoEdgeOfficialTextureButton.set_disabled_state(next, not has_next)


class Detail:
	var node: Control
	var subject: Label
	var time: Label
	var expired: Label
	var from: Label
	var area: RichTextLabel
	var claim_all: RocoEdgeOfficialTextureButton
	var delete: RocoEdgeOfficialTextureButton


var toolbar: Toolbar
var pager: Pager
var detail: Detail
var rows: Array[Row] = []
var slots: Array[Slot] = []


static func bind(root: Control) -> RocoEdgeMailSceneBindings:
	var view := RocoEdgeMailSceneBindings.new()
	view.toolbar = Toolbar.new()
	view.toolbar.close = root.get_node("Window/Close") as RocoEdgeOfficialTextureButton
	view.toolbar.multi_toggle = root.get_node("Window/MultiToggle") as RocoEdgeOfficialTextureButton
	view.toolbar.confirm = root.get_node("Window/Confirm") as RocoEdgeOfficialTextureButton
	view.toolbar.cancel = root.get_node("Window/Cancel") as RocoEdgeOfficialTextureButton
	view.toolbar.choose_all_box = root.get_node("Window/ChooseAllBox") as TextureRect
	view.toolbar.choose_all_label = root.get_node("Window/ChooseAllLabel") as Label
	view.toolbar.choose_all_hit = root.get_node("Window/ChooseAllHit") as RocoEdgeOfficialTextureButton
	view.pager = Pager.new()
	view.pager.count = root.get_node("Window/Count") as Label
	view.pager.page = root.get_node("Window/Page") as Label
	view.pager.empty = root.get_node("Window/Empty") as CanvasItem
	view.pager.previous = root.get_node("Window/Prev") as RocoEdgeOfficialTextureButton
	view.pager.next = root.get_node("Window/Next") as RocoEdgeOfficialTextureButton
	view.detail = Detail.new()
	view.detail.node = root.get_node("Window/Detail") as Control
	view.detail.subject = root.get_node("Window/Detail/Subject") as Label
	view.detail.time = root.get_node("Window/Detail/Time") as Label
	view.detail.expired = root.get_node("Window/Detail/Expired") as Label
	view.detail.from = root.get_node("Window/Detail/From") as Label
	view.detail.area = root.get_node("Window/Detail/Area") as RichTextLabel
	view.detail.claim_all = root.get_node("Window/Detail/ClaimAll") as RocoEdgeOfficialTextureButton
	view.detail.delete = root.get_node("Window/Detail/Delete") as RocoEdgeOfficialTextureButton
	# The authored count is the count: each walk stops at the first missing node, so the scene
	# decides how deep the list and the grid go and this script never has to agree with a number
	# written down twice.
	var row := 0
	while true:
		var source := root.get_node_or_null("Window/List/Row%d" % row) as Control
		if source == null:
			break
		view.rows.append(Row.from_node(source))
		row += 1
	# The slot and its icon are collected together, so the two stay one index space and a slot the
	# scene forgot to give an icon simply is not a slot.
	var index := 0
	while true:
		var source := root.get_node_or_null("Window/Detail/Attach%d" % index) as Control
		if source == null:
			break
		index += 1
		if not (_part(source, "Icon") is RocoEdgeOfficialRemoteImage):
			continue
		view.slots.append(Slot.from_node(source))
	return view


static func _part(source: Control, name: String) -> Node:
	return source.get_node_or_null("Hit/ButtonContent/%s" % name)
