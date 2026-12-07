extends RefCounted
class_name RocoEdgeMemoryChallengeSceneBindings

## `Scenes/OfficialMemoryChallenge.tscn` 的节点投影：窗口、四个浮层、六个槽位与一个时钟。
##
## 这里只查节点，不连接信号、不改可见性；窗口脚本仍负责交互。路径来自生成器写下的树，
## 槽位名与官方 ActionScript 一致（`ctlItem_0..5`、`mcContainer`、`x_mc`、`txtLevel`）。

const ROOT := "Window/UIResMain"
const PANEL := ROOT + "/panel_0"
const LIST := PANEL + "/list"
const ITEM := LIST + "/ctlItem_%d"

## 一个槽位的四个节点。`Portrait` 是生成器补的 `RocoEdgeOfficialRemoteImage`，其余是归档自己的。
class SlotNodes:
	var cell: Control
	var portrait: RocoEdgeOfficialRemoteImage
	var level: Label
	var cross: Control

	func _init(
			p_cell: Control,
			p_portrait: RocoEdgeOfficialRemoteImage,
			p_level: Label,
			p_cross: Control) -> void:
		cell = p_cell
		portrait = p_portrait
		level = p_level
		cross = p_cross


## One row of the rule page's scroll list. `ConditionPanel.as` reuses
## `canSeeNum + 1` cells and moves them; the cell root and its three labels move
## together, so they are bound as one record.
class RuleCell:
	var cell: Control
	var name: Label
	var condition: Label
	var description: Label

	func _init(
			p_cell: Control,
			p_name: Label,
			p_condition: Label,
			p_description: Label) -> void:
		cell = p_cell
		name = p_name
		condition = p_condition
		description = p_description


var alert: RocoEdgeOfficialCommonAlert
var tooltip: RocoEdgeOfficialItemTooltip
var clock: Timer
## 窗口外的四边暗底：窗口区域由归档自己的 60% 黑承担，端口只铺这一圈。
var dim_rings: Array[ColorRect] = []

var close_button: RocoEdgeOfficialTextureButton
var bans_close_button: RocoEdgeOfficialTextureButton
var introduce_close_button: RocoEdgeOfficialTextureButton
var cancel_match_button: RocoEdgeOfficialTextureButton
var start_button: RocoEdgeOfficialTextureButton
var show_bans_button: RocoEdgeOfficialTextureButton
var show_introduce_button: RocoEdgeOfficialTextureButton
var storage_button: RocoEdgeOfficialTextureButton
var link_button: RocoEdgeOfficialTextureButton
var shop_button: RocoEdgeOfficialTextureButton
## 两帧的 `recoveryButton`：第 1 帧 VIP 带按钮，第 2 帧非 VIP 只有图。
var recovery: Control
var recovery_buttons: Array[RocoEdgeOfficialTextureButton] = []

var bans_rule: Control
var introduce: Control
var shop: Control
var matching: Control
## 官方 `MatchingPopUp.show()` 在 `setTimeout(toShow, 500)` 之后才让弹窗可见；计时从按下就开始。
var matching_delay: Timer

var fetters: Control
## `fetters.tips` 两帧各一个，`tipMc` 也是；悬停只读当前帧的这两个。
var fetters_tips: Array[Control] = []
var fetters_tooltips: Array[Control] = []
var fetters_texts: Array[Label] = []

## `ConditionPanel` 的三列标题、滚动条与行。活动配置是静态表，窗口打开时就能填满。
var rules_scroll: Control
var rules_headers: Array[Label] = []
## `ctlBar` 是滚动轨，`btnBar` 是官方拖动块；两者同属 `ctlScrollBar`。
var rules_bar: Control
var rules_thumb: RocoEdgeOfficialTextureButton
var rules_cells: Array[RuleCell] = []

var slots: Array[SlotNodes] = []

var win_count: Label
var score: Label
var ban_spirits: Label
var ban_skills: Label
var time_limit: Label
var time_elapsed: Label


static func bind(root: Control) -> RocoEdgeMemoryChallengeSceneBindings:
	var view := RocoEdgeMemoryChallengeSceneBindings.new()
	view.alert = root.get_node("Alert") as RocoEdgeOfficialCommonAlert
	view.tooltip = root.get_node("Tooltip") as RocoEdgeOfficialItemTooltip
	view.clock = root.get_node("MatchClock") as Timer
	view.matching_delay = root.get_node("MatchDelay") as Timer
	for name: String in ["DimTop", "DimBottom", "DimLeft", "DimRight"]:
		view.dim_rings.append(root.get_node(name) as ColorRect)

	view.close_button = _button(root, PANEL + "/btnClose")
	view.bans_close_button = _button(root, ROOT + "/bansRule/btnClose")
	view.introduce_close_button = _button(root, ROOT + "/ctlIntroduce/btnClose")
	view.cancel_match_button = _button(root, ROOT + "/matchingPopUp/btnQuitMatching")
	view.start_button = _button(root, PANEL + "/startBtn/btnStart")
	view.show_bans_button = _button(root, PANEL + "/btnShowCantSp")
	view.show_introduce_button = _button(root, PANEL + "/btnShowIntroduce")
	view.storage_button = _button(root, PANEL + "/btnSpiritStorage")
	view.link_button = _button(root, PANEL + "/btnLink")
	view.shop_button = _button(root, PANEL + "/btnShowShop")
	# 官方的 `recoveryButton` 只在第 1 帧（VIP）里放了按钮角色；第 2 帧（非 VIP）是纯图，
	# 帧本身承担 tooltip。窗口按 `account_vip()` 切换两帧，不给第 2 帧另造一个不存在的按钮。
	view.recovery = root.get_node(PANEL + "/recoveryButton") as Control
	view.recovery_buttons.append(
		_button(root, PANEL + "/recoveryButton/Frame1/spiritRecoveryButton"))

	view.bans_rule = root.get_node(ROOT + "/bansRule") as Control
	view.introduce = root.get_node(ROOT + "/ctlIntroduce") as Control
	view.shop = root.get_node(ROOT + "/ctlExchangeShop") as Control
	view.matching = root.get_node(ROOT + "/matchingPopUp") as Control

	view.fetters = root.get_node(PANEL + "/fetters") as Control
	for frame: int in [1, 2]:
		view.fetters_tips.append(
			root.get_node(PANEL + "/fetters/Frame%d/tips" % frame) as Control)
		view.fetters_tooltips.append(
			root.get_node(PANEL + "/fetters/Frame%d/tipMc" % frame) as Control)
		view.fetters_texts.append(
			root.get_node(PANEL + "/fetters/Frame%d/tipMc/txt" % frame) as Label)

	view.rules_scroll = root.get_node(ROOT + "/ctlIntroduce/ctlScrollBar") as Control
	for name: String in ["c113", "c114", "c115"]:
		view.rules_headers.append(root.get_node(ROOT + "/ctlIntroduce/" + name) as Label)
	view.rules_bar = root.get_node(ROOT + "/ctlIntroduce/ctlScrollBar/ctlBar") as Control
	view.rules_thumb = _button(root, ROOT + "/ctlIntroduce/ctlScrollBar/btnBar")
	for index in 6:
		var path := ROOT + "/ctlIntroduce/ctlScrollBar/ctlList/c121/ctlCell%d" % index
		view.rules_cells.append(RuleCell.new(
			root.get_node(path) as Control,
			root.get_node(path + "/txtName") as Label,
			root.get_node(path + "/txtCondition") as Label,
			root.get_node(path + "/txtDes") as Label))

	for index in RocoEdgeMemoryChallengeRules.SLOT_COUNT:
		var path := ITEM % index
		view.slots.append(SlotNodes.new(
			root.get_node(path) as Control,
			root.get_node(path + "/c17/mcContainer/Portrait") as RocoEdgeOfficialRemoteImage,
			root.get_node(path + "/txtLevel") as Label,
			root.get_node(path + "/x_mc") as Control))

	view.win_count = root.get_node(PANEL + "/txtWinCount") as Label
	view.score = root.get_node(PANEL + "/txtScore") as Label
	view.ban_spirits = root.get_node(ROOT + "/bansRule/txtBanSp") as Label
	view.ban_skills = root.get_node(ROOT + "/bansRule/txtBanSk") as Label
	view.time_limit = root.get_node(ROOT + "/matchingPopUp/txtTime_0") as Label
	view.time_elapsed = root.get_node(ROOT + "/matchingPopUp/txtTime_1") as Label
	return view


static func _button(root: Node, path: String) -> RocoEdgeOfficialTextureButton:
	return root.get_node(path) as RocoEdgeOfficialTextureButton
