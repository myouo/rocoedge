extends RefCounted
class_name RocoEdgeGiftCenterSceneBindings


## 礼包中心的场景投影：十行名单、它们脚下的底板和页脚。
##
## Where the scene keeps the list, and how a row is named under it. The client reaches the same
## two by the same names -- `ctlList` and `"ctlItem" + i` -- because both sides are reading the
## symbol the author drew.
const ROOT := "Window/UIResMain"
const LIST := ROOT + "/ctlList"
const ITEM := LIST + "/ctlItem%d"


var rows: Array[Control] = []
## The plate the rows sit on and the footer that rides its bottom edge, both authored by the scene
## and only ever measured and moved here.
var plate: Control
var footer: Control


## The scene authors ten rows (`Config.ITEM_TOTAL_NUM`) and the registry is shorter than that, so
## the walk stops at the scene's own last row and the extra ones are hidden rather than dropped --
## the authored tree is the whole tree at every moment, and a row the registry does not fill is a
## row the scene still draws.
##
## Every frame carries its own copy of the button, and the frames are exclusive, so the one that is
## showing is the only one that can be pressed. Connecting all of them is therefore one handler and
## not three; `press` receives the row's index, which is the slot the scene drew it in.
static func bind(root: Control, press: Callable) -> RocoEdgeGiftCenterSceneBindings:
	var view := RocoEdgeGiftCenterSceneBindings.new()
	while true:
		var row := root.get_node_or_null(ITEM % view.rows.size()) as Control
		if row == null:
			break
		view.rows.append(row)
		for frame: int in [
			RocoEdgeGiftCenterRules.FRAME_IDLE,
			RocoEdgeGiftCenterRules.FRAME_TRANSITION,
			RocoEdgeGiftCenterRules.FRAME_SELECTED,
		]:
			var hit := row.get_node_or_null("ctlBg/Frame%d/btnItem" % frame) as RocoEdgeOfficialTextureButton
			if hit != null:
				hit.pressed.connect(press.bind(view.rows.size() - 1))
	view.plate = root.get_node_or_null(LIST + "/mc_bg") as Control
	view.footer = root.get_node_or_null(LIST + "/mc_bottom") as Control
	return view
