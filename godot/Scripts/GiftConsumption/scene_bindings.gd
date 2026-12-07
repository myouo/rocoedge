extends RefCounted
class_name RocoEdgeGiftConsumptionSceneBindings


## 消费礼包的场景投影：四列里程碑、它们脚下的阶梯、领取按钮和提示热区。
##
## Where the scene keeps the board. The names are the client's own -- `UIResMain` declares
## `ctlGift0..3`, `progress`, `txtNum` and `btnClose` -- because the projection reads the symbol the
## author drew, so `m_res.X` and the node path end in the same name.
const ROOT := "Window/UIResMain"
const COLUMN := ROOT + "/ctlGift%d"
const LADDER := ROOT + "/progress"

## `xml.button[i]`, which is also the frame a column is stopped on once one is added: 未达成,
## 可领取, 已领取. Only the middle one draws a button, so the state and the affordance are one fact
## and the press cannot arrive from a column the server has not opened.
const FRAME_STATE := 1
const FRAME_CLAIMABLE := 2

## The five frames of `progress`, one per "columns reached" count plus the empty one, so the ladder
## is `reached + 1` and never reaches frame 6.
const LADDER_FRAMES := 5


## One ladder column with the greyscale material and the drawings of its 未达成 face. Per column
## and not one shared instance, for the reason the 在线时长 window's icons are: the parameter is
## what says grey, so four plates reading one material would all take the last state's answer.
## The drawings are collected once -- the scene never changes shape -- and the walk is over the
## frame and not the column, so the 可领取 button and the 已领取 stamp are never in it.
##
## The grey itself is the framework's 置灰, which the archive does not use here: 未达成 draws the
## same gold plate as 可领取 and only its missing button says which is which. So this is the port's
## own line -- `ButtonHelper.setButtonGray`, described in `docs/research/gift/behaviour.md` -- and
## the press half is still the frame's, because a frame that draws no button cannot be pressed.
class Column:
	var node: Control
	var material: ShaderMaterial
	var drawings: Array[CanvasItem] = []
	## `button[i]` off the last reply, carried on the column it describes. Zero is 未达成, which is
	## also the state an unanswered window shows.
	var state := 0
	## `btnGet` lives on the claimable frame only -- the other two frames draw no button.
	var button: RocoEdgeOfficialTextureButton

	func _init(column_node: Control, gray_material: ShaderMaterial,
			frame_drawings: Array[CanvasItem], claim_button: RocoEdgeOfficialTextureButton) -> void:
		node = column_node
		material = gray_material
		drawings = frame_drawings
		button = claim_button

	static func from_node(column_node: Control, state_frame: Control,
			claim_button: RocoEdgeOfficialTextureButton) -> Column:
		return Column.new(
			column_node,
			RocoEdgeOfficialNodes.gray_material(),
			RocoEdgeOfficialNodes.face_drawings(state_frame),
			claim_button
		)


var columns: Array[Column] = []
var ladder_frames: Array[Control] = []
var total: Label
var close_button: RocoEdgeOfficialTextureButton
var alert: RocoEdgeOfficialCommonAlert
var normal_tips: Array[Control] = []
var vip_tips: Array[Control] = []


static func bind(root: Control) -> RocoEdgeGiftConsumptionSceneBindings:
	var view := RocoEdgeGiftConsumptionSceneBindings.new()
	while true:
		var node := root.get_node_or_null(COLUMN % view.columns.size()) as Control
		if node == null:
			break
		var hit := node.get_node_or_null("Frame%d/btnGet" % FRAME_CLAIMABLE) as RocoEdgeOfficialTextureButton
		view.columns.append(Column.from_node(
			node,
			node.get_node_or_null("Frame%d" % FRAME_STATE) as Control,
			hit
		))
	var ladder := root.get_node_or_null(LADDER) as Control
	if ladder != null:
		for frame in range(1, LADDER_FRAMES + 1):
			view.ladder_frames.append(ladder.get_node_or_null("Frame%d" % frame) as Control)
	view.total = root.get_node_or_null(ROOT + "/txtNum") as Label
	view.close_button = root.get_node_or_null(ROOT + "/btnClose") as RocoEdgeOfficialTextureButton
	view.alert = root.get_node("Confirm") as RocoEdgeOfficialCommonAlert
	for index in view.columns.size():
		view.normal_tips.append(RocoEdgeOfficialNodes.arm_tip(
			root, ROOT + "/ctlTip_%d" % index,
			RocoEdgeGiftConsumptionRules.NORMAL_PREFIX + RocoEdgeGiftConsumptionRules.REWARD_NORMAL[index]
		))
	for index in RocoEdgeGiftConsumptionRules.VIP_TIPS:
		view.vip_tips.append(RocoEdgeOfficialNodes.arm_tip(
			root, ROOT + "/ctlVipTip_%d" % index,
			RocoEdgeGiftConsumptionRules.VIP_PREFIX + RocoEdgeGiftConsumptionRules.REWARD_VIP[index + 1]
		))
	return view
