extends RefCounted
class_name RocoEdgeGiftOnlineTimeSceneBindings


## 在线时长礼包的场景投影：八格奖励、阶梯、说明面板、计时器与确认框。
##
## Where the scene keeps the board. `UIResMain` declares these names itself, and the projection reads
## the symbol the author drew, so `m_res.X` and the node path end in the same name.
const ROOT := "Window/UIResMain"

## The eight time-slot icons. Seven of them are single-frame drawings; `iconShow2` is the odd one --
## a seven-frame plate the reply drives directly, one frame per tier the server can be offering.
const ICON := ROOT + "/iconShow%d"
const ICONS := 8
const TIER := ROOT + "/iconShow2"
const TIER_FRAMES := 7

## `stateShow`'s two frames: 平日 and 节假日. Which one is up is the reply's `type` and nothing else --
## the window compares it against 1 rather than reading a meaning out of it, because the client does.
const STATE := ROOT + "/stateShow"
const STATE_ORDINARY := 1
const STATE_HOLIDAY := 2

## The 节假日 badge, which is the artwork `stateShow`'s second frame goes with rather than a second
## reading of the same fact.
const HOLIDAY := ROOT + "/holidayTips"

## `startBtn`'s two frames. Frame 1 holds the button and frame 2 is a drawing with no button in it at
## all, so "还有次数" and "点得动" are one node's frame and not two facts that could disagree.
const START := ROOT + "/startBtn"
const START_READY := 1
const START_DONE := 2

## `playMc`'s eleven frames: 1-9 are the nine tier animations, 10 is `result`, 11 is the longest of
## the nine mounted again. The claim plays 11, then the tier, then 10 -- and skips the tier when the
## reply named none, which is the one way this port's animation can be shorter than the client's.
const PLAY := ROOT + "/playMc"
const PLAY_IDLE := 1
const PLAY_RESULT := 10
const PLAY_LONGEST := 11

## The plate frame 10 is made of: nine frames of the same drawing with an ornament walking a nine-way
## circle, so its frame is an angle and not a reward.
const RESULT := PLAY + "/Frame10/result"
const RESULT_FRAMES := 9

## `ctlIntroduce`, the 说明 panel. Its first frame is the page the window opens it on, and the tab
## that is *showing* is the one that leads away from it -- so `btnTab_1` lives on frame 1.
const INTRO := ROOT + "/ctlIntroduce"
const INTRO_MAIN := 1

## The panel's own tier plate, a seven-frame twin of `iconShow2` on the panel's second frame.
const REWARD := INTRO + "/Frame2/reward"

## The two labels the reply writes. `txtOnLineTime` is also written every second off the local clock.
const TIME := ROOT + "/txtOnLineTime"
const LIMIT := ROOT + "/txtLimit"


## One reward icon's 置灰 state: the material and the drawings under the icon it covers. The client
## hangs a filter on each `iconShow<i>` separately -- `status[i]` grays them one at a time -- so the
## parameter cannot be shared. `置灰` goes on every drawing rather than on the icon itself, and the
## scene never changes shape, so the walk belongs to the collection and not to the repaint -- the
## read behind it runs every five minutes.
class Face:
	var material: ShaderMaterial
	var drawings: Array[CanvasItem] = []

	func _init(gray_material: ShaderMaterial, gray_drawings: Array[CanvasItem]) -> void:
		material = gray_material
		drawings = gray_drawings

	static func from_node(source_node: Control) -> Face:
		return Face.new(
			RocoEdgeOfficialNodes.gray_material(),
			RocoEdgeOfficialNodes.face_drawings(source_node)
		)


## One 说明 page tab: the client reads the digit off the instance name and stops on `number + 1`.
class Tab:
	var button: RocoEdgeOfficialTextureButton
	var number: int

	func _init(tab_button: RocoEdgeOfficialTextureButton, tab_number: int) -> void:
		button = tab_button
		number = tab_number


var faces: Array[Face] = []
var tier: Control
var state: Control
var holiday: Control
var start: Control
var start_face: Face
var play: Control
var result: Control
var introduce: Control
var reward: Control
var time_label: Label
var limit_label: Label
var clock: Timer
var beat: Timer
var spin: Timer
var spin_animation: AnimationPlayer
var alert: RocoEdgeOfficialCommonAlert
var tabs: Array[Tab] = []
var close_button: RocoEdgeOfficialTextureButton
var show_introduce_button: RocoEdgeOfficialTextureButton
var close_introduce_buttons: Array[RocoEdgeOfficialTextureButton] = []
var start_button: RocoEdgeOfficialTextureButton


static func bind(root: Control) -> RocoEdgeGiftOnlineTimeSceneBindings:
	var view := RocoEdgeGiftOnlineTimeSceneBindings.new()
	view.faces.clear()
	for index in ICONS:
		view.faces.append(Face.from_node(root.get_node_or_null(ICON % index) as Control))
	view.tier = root.get_node_or_null(TIER) as Control
	view.state = root.get_node_or_null(STATE) as Control
	view.holiday = root.get_node_or_null(HOLIDAY) as Control
	view.start = root.get_node_or_null(START) as Control
	view.start_face = Face.from_node(root.get_node_or_null("%s/Frame%d" % [START, START_DONE]) as Control)
	view.play = root.get_node_or_null(PLAY) as Control
	view.result = root.get_node_or_null(RESULT) as Control
	view.introduce = root.get_node_or_null(INTRO) as Control
	view.reward = root.get_node_or_null(REWARD) as Control
	view.time_label = root.get_node_or_null(TIME) as Label
	view.limit_label = root.get_node_or_null(LIMIT) as Label
	view.clock = root.get_node("Clock") as Timer
	view.beat = root.get_node("Beat") as Timer
	view.spin = root.get_node("Spin") as Timer
	view.spin_animation = root.get_node("SpinAnimation") as AnimationPlayer
	view.alert = root.get_node("Confirm") as RocoEdgeOfficialCommonAlert
	view.close_button = root.get_node_or_null(ROOT + "/btnClose") as RocoEdgeOfficialTextureButton
	view.show_introduce_button = root.get_node_or_null(ROOT + "/btnShowIntroduce") as RocoEdgeOfficialTextureButton
	# The close button is on both of the panel's frames -- each frame draws the tab that leads away
	# and the way out -- so both copies are wired. Only the visible one can be hit either way.
	for frame: int in [INTRO_MAIN, 2]:
		var button := root.get_node_or_null("%s/Frame%d/btnCloseIntroduce" % [INTRO, frame]) as RocoEdgeOfficialTextureButton
		if button != null: view.close_introduce_buttons.append(button)
	var tab_main := root.get_node_or_null(INTRO + "/Frame1/btnTab_1") as RocoEdgeOfficialTextureButton
	if tab_main != null: view.tabs.append(Tab.new(tab_main, 1))
	var tab_tiers := root.get_node_or_null(INTRO + "/Frame2/btnTab_0") as RocoEdgeOfficialTextureButton
	if tab_tiers != null: view.tabs.append(Tab.new(tab_tiers, 0))
	view.start_button = root.get_node_or_null(START + "/Frame%d/btnStart" % START_READY) as RocoEdgeOfficialTextureButton
	return view
