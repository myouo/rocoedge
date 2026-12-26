extends RefCounted
class_name RocoEdgeOfficialLadderSceneBindings


## 天梯弹层的场景投影：八个归档页、遮罩、两个确认框、历史翻页与禁用横幅，
## 以及页内按 `source_index` 标记的重复槽位、排名列、兑换格与记录行。
## `Scenes/OfficialLadderPanels.tscn` 已经把它们全部摆好，这里只收集引用。
##
## 一个服务端列表可能比归档页长，所以每页只绑归档给出的固定槽位，翻页时复用；
## `exchange_cells` 的 `gui_input` 仍由根脚本连接，因为回调属于根脚本的交互状态机。
const RANK_ROWS := 9
const RECORDS_PER_PAGE := 5
const OFFERS_PER_PAGE := 10
const TEAM_SIZE := 6


## One archived page: the node the window shows, its `*Status` label, and the authored slots
## keyed by the archive index the generator recorded on them.
class PageRecord:
	var node: Control
	var status: Label
	var slots: Dictionary[int, Node] = {}

	func _init(page_node: Control, page_status: Label) -> void:
		node = page_node
		status = page_status

	func slot(slot_index: int) -> Node:
		return slots.get(slot_index)


## The seven archived windows plus the rule overlay, each a named field instead of a
## dictionary key: the archive fixes this set, so a missing page is a binding failure.
class Pages:
	var rank: PageRecord
	var reward: PageRecord
	var season_reward: PageRecord
	var banned: PageRecord
	var history: PageRecord
	var day_task: PageRecord
	var exchange: PageRecord
	var match_fail: PageRecord

	func all() -> Array[PageRecord]:
		var records: Array[PageRecord] = [rank, reward, season_reward, banned, history, day_task, exchange, match_fail]
		return records


## One authored RewardItem cell on the season popup: the remote item icon, the
## border art and the count the official `RewardIcon` writes.
class SeasonRewardSlot:
	var root: Control
	var icon: RocoEdgeOfficialRemoteImage
	var count: Label

	func _init(slot_root: Control, slot_icon: RocoEdgeOfficialRemoteImage, slot_count: Label) -> void:
		root = slot_root
		icon = slot_icon
		count = slot_count


## The season popup's dynamic content: the rich message, the five normal and two
## peak cells, the peak label and the five authored badge states.
class SeasonRewardView:
	var message: RichTextLabel
	var peak_label: Label
	var badges: Array[TextureRect] = []
	var normal: Array[SeasonRewardSlot] = []
	var peak: Array[SeasonRewardSlot] = []

	func slots() -> Array[SeasonRewardSlot]:
		var all_slots: Array[SeasonRewardSlot] = []
		all_slots.append_array(normal)
		all_slots.append_array(peak)
		return all_slots


## The five columns of one rank line: a leaderboard row or the player's own footer line.
class RankColumns:
	var rank: Label
	var name: Label
	var title: Label
	var points: Label
	var wins: Label

	func _init(
		rank_label: Label,
		name_label: Label,
		title_label: Label,
		points_label: Label,
		wins_label: Label
	) -> void:
		rank = rank_label
		name = name_label
		title = title_label
		points = points_label
		wins = wins_label


## One daily-task row: the archived name, give-up button and completion flag the two tasks
## share. `give_up_index` is the archive index the generic button router reports, and
## `task_index` is which task the row shows.
class TaskRow:
	var name: Label
	var give_up: RocoEdgeOfficialTextureButton
	var complete: CanvasItem
	var give_up_index: int
	var task_index: int

	func _init(
		name_label: Label,
		give_up_button: RocoEdgeOfficialTextureButton,
		complete_flag: CanvasItem,
		button_index: int,
		index: int
	) -> void:
		name = name_label
		give_up = give_up_button
		complete = complete_flag
		give_up_index = button_index
		task_index = index


class DailyMissionView extends RefCounted:
	var label: Label
	var completion: CanvasItem
	func _init(text: Label, flag: CanvasItem) -> void:
		label = text
		completion = flag


## The exchange page's chrome around the ten offer cells: the two category states, the buy and
## score buttons, and the page and score captions.
class ExchangeChrome:
	var pet_page: CanvasItem
	var pet_choose: CanvasItem
	var other_page: CanvasItem
	var other_choose: CanvasItem
	var buy: RocoEdgeOfficialTextureButton
	var score_button: RocoEdgeOfficialTextureButton
	var page: Label
	var score: Label

	## The archive's four category visuals: a category lights its own pair and hides the other's.
	func show_spirit(spirit: bool) -> void:
		pet_page.visible = not spirit
		pet_choose.visible = spirit
		other_page.visible = spirit
		other_choose.visible = not spirit


class ExchangeCell:
	var node: Control
	var background: TextureRect
	var selected: TextureRect
	var name: Label
	var price: Label
	var icon: RocoEdgeOfficialRemoteImage
	var offer: RocoEdgeLadderExchangeOffer

	func _init(
		cell_node: Control,
		cell_background: TextureRect,
		cell_selected: TextureRect,
		cell_name: Label,
		cell_price: Label,
		cell_icon: RocoEdgeOfficialRemoteImage
	) -> void:
		node = cell_node
		background = cell_background
		selected = cell_selected
		name = cell_name
		price = cell_price
		icon = cell_icon

	static func from_node(source_node: Control) -> ExchangeCell:
		return ExchangeCell.new(
			source_node,
			source_node.get_node("CellBackground") as TextureRect,
			source_node.get_node("CellBackgroundSelected") as TextureRect,
			source_node.get_node("CellName") as Label,
			source_node.get_node("CellPrice") as Label,
			source_node.get_node("ExchangeItemIcon") as RocoEdgeOfficialRemoteImage
		)


## One member of a record's team: the species icon and the backdrop it sits on.
class TeamMember:
	var icon: RocoEdgeOfficialRemoteImage
	var backdrop: TextureRect

	func _init(member_icon: RocoEdgeOfficialRemoteImage, member_backdrop: TextureRect) -> void:
		icon = member_icon
		backdrop = member_backdrop


class HistoryCell:
	var root: Control
	var own: Array[TeamMember] = []
	var opponent: Array[TeamMember] = []
	var loss: Label
	var win: Label
	var own_points: Label
	var rounds: Label
	var opponent_points: Label
	var unknown: Label
	var replay: RocoEdgeOfficialTextureButton
	var copy_own: Button
	var copy_rival: Button

	static func from_root(
		history_root: Control,
		own_members: Array[TeamMember],
		opponent_members: Array[TeamMember]
	) -> HistoryCell:
		var cell := HistoryCell.new()
		cell.root = history_root
		cell.own = own_members
		cell.opponent = opponent_members
		cell.loss = history_root.get_node("Loss") as Label
		cell.win = history_root.get_node("Win") as Label
		cell.own_points = history_root.get_node("OwnPoints") as Label
		cell.rounds = history_root.get_node("Rounds") as Label
		cell.opponent_points = history_root.get_node("OpponentPoints") as Label
		cell.unknown = history_root.get_node("Unknown") as Label
		cell.replay = history_root.get_node("Replay") as RocoEdgeOfficialTextureButton
		cell.copy_own = history_root.get_node("CopyOwn") as Button
		cell.copy_rival = history_root.get_node("CopyRival") as Button
		return cell


var pages: Pages
var rule: PageRecord
var season_reward: SeasonRewardView
var mask: ColorRect
var confirmation: RocoEdgeOfficialCommonAlert
var score_confirmation: RocoEdgeOfficialCommonAlert
var buy_gray_art: TextureRect
var empty_history_art: TextureRect
var history_page_text: Label
var history_previous: RocoEdgeOfficialTextureButton
var history_next: RocoEdgeOfficialTextureButton
var history_retry: Button
var banned_text: RichTextLabel
var banned_hit: Control
var banned_handle: TextureRect
var rank_rows: Array[RankColumns] = []
var rank_footer: RankColumns
var task_rows: Array[TaskRow] = []
var daily_missions: Array[DailyMissionView] = []
var exchange_chrome: ExchangeChrome
var exchange_cells: Array[ExchangeCell] = []
var history_cells: Array[HistoryCell] = []


static func bind(root: Control) -> RocoEdgeOfficialLadderSceneBindings:
	var view := RocoEdgeOfficialLadderSceneBindings.new()
	view._bind_pages(root)
	view.rule = _bind_page(root.get_node("RulePage") as Control)
	view.mask = root.get_node("LadderPopupMask") as ColorRect
	view.confirmation = root.get_node("ExchangeConfirmation") as RocoEdgeOfficialCommonAlert
	view.score_confirmation = root.get_node("ScoreExchangeConfirmation") as RocoEdgeOfficialCommonAlert
	view.buy_gray_art = root.get_node("ExchangePage/LadderPopup_buyDisabled") as TextureRect
	view.empty_history_art = root.get_node("HistoryPage/LadderRecordEmptyArt") as TextureRect
	view.history_page_text = root.get_node("HistoryPage/HistoryPageLabel") as Label
	view.history_previous = root.get_node("HistoryPage/LadderHistoryPrevious") as RocoEdgeOfficialTextureButton
	view.history_next = root.get_node("HistoryPage/LadderHistoryNext") as RocoEdgeOfficialTextureButton
	view.history_retry = root.get_node("HistoryPage/HistoryRetry") as Button
	view.banned_text = root.get_node("BannedPage/LadderBannedDescription") as RichTextLabel
	view.banned_hit = root.get_node("BannedPage/LadderBannedScrollHit") as Control
	view.banned_handle = root.get_node("BannedPage/LadderBannedHandle") as TextureRect
	view._bind_rank_rows()
	view._bind_task_rows()
	view._bind_exchange_chrome()
	view._bind_exchange_cells()
	view._bind_history_cells()
	view._bind_season_reward(root)
	return view


func _bind_pages(root: Control) -> void:
	pages = Pages.new()
	pages.rank = _bind_page(root.get_node("RankPage") as Control)
	pages.reward = _bind_page(root.get_node("RewardPage") as Control)
	pages.season_reward = _bind_page(root.get_node("SeasonRewardPage") as Control)
	pages.banned = _bind_page(root.get_node("BannedPage") as Control)
	pages.history = _bind_page(root.get_node("HistoryPage") as Control)
	pages.day_task = _bind_page(root.get_node("DayTaskPage") as Control)
	pages.exchange = _bind_page(root.get_node("ExchangePage") as Control)
	pages.match_fail = _bind_page(root.get_node("MatchFailPage") as Control)


static func _bind_page(group: Control) -> PageRecord:
	var record := PageRecord.new(group, group.find_child("*Status", false, false) as Label)
	for node in group.get_children():
		if node.has_meta("source_index"):
			record.slots[int(node.get_meta("source_index"))] = node
	return record


func _bind_rank_rows() -> void:
	var page := pages.rank
	var group := page.node
	for row in range(RANK_ROWS):
		rank_rows.append(RankColumns.new(
			group.get_node("LadderRankRow%d_0" % row) as Label,
			group.get_node("LadderRankRow%d_1" % row) as Label,
			group.get_node("LadderRankRow%d_2" % row) as Label,
			group.get_node("LadderRankRow%d_3" % row) as Label,
			group.get_node("LadderRankRow%d_4" % row) as Label
		))
	rank_footer = RankColumns.new(
		page.slot(13) as Label,
		page.slot(14) as Label,
		page.slot(15) as Label,
		page.slot(16) as Label,
		page.slot(17) as Label
	)


func _bind_task_rows() -> void:
	var page := pages.day_task
	daily_missions.assign([
		DailyMissionView.new(page.slot(12) as Label,page.slot(26) as CanvasItem),
		DailyMissionView.new(page.slot(13) as Label,page.slot(27) as CanvasItem),
	])
	task_rows.append(TaskRow.new(
		page.slot(16) as Label,
		page.slot(14) as RocoEdgeOfficialTextureButton,
		page.slot(28) as CanvasItem,
		14,
		0
	))
	task_rows.append(TaskRow.new(
		page.slot(19) as Label,
		page.slot(17) as RocoEdgeOfficialTextureButton,
		page.slot(29) as CanvasItem,
		17,
		1
	))


func _bind_exchange_chrome() -> void:
	var page := pages.exchange
	exchange_chrome = ExchangeChrome.new()
	exchange_chrome.pet_page = page.slot(2) as CanvasItem
	exchange_chrome.pet_choose = page.slot(3) as CanvasItem
	exchange_chrome.other_page = page.slot(29) as CanvasItem
	exchange_chrome.other_choose = page.slot(30) as CanvasItem
	exchange_chrome.buy = page.slot(6) as RocoEdgeOfficialTextureButton
	exchange_chrome.score_button = page.slot(7) as RocoEdgeOfficialTextureButton
	exchange_chrome.page = page.slot(11) as Label
	exchange_chrome.score = page.slot(13) as Label


func _bind_exchange_cells() -> void:
	for node in _cells(pages.exchange.node):
		exchange_cells.append(ExchangeCell.from_node(node))


func _bind_history_cells() -> void:
	for node in _cells(pages.history.node):
		var own: Array[TeamMember] = []
		var opponent: Array[TeamMember] = []
		for index in range(TEAM_SIZE):
			own.append(TeamMember.new(
				node.get_node("OwnIcon%d" % index) as RocoEdgeOfficialRemoteImage,
				node.get_node("OwnBackdrop%d" % index) as TextureRect
			))
			opponent.append(TeamMember.new(
				node.get_node("OpponentIcon%d" % index) as RocoEdgeOfficialRemoteImage,
				node.get_node("OpponentBackdrop%d" % index) as TextureRect
			))
		history_cells.append(HistoryCell.from_root(node, own, opponent))


func _bind_season_reward(root: Control) -> void:
	season_reward = SeasonRewardView.new()
	var page := pages.season_reward.node
	season_reward.message = page.get_node("SeasonRewardMessage") as RichTextLabel
	season_reward.peak_label = page.get_node("SeasonRewardPeakLabel") as Label
	for tier in range(1, 6):
		season_reward.badges.append(page.get_node("SeasonRewardBadge%d" % tier) as TextureRect)
	for index in range(5):
		season_reward.normal.append(_season_slot(page, "SeasonRewardNormal%d" % index))
	for index in range(2):
		season_reward.peak.append(_season_slot(page, "SeasonRewardPeak%d" % index))


func _season_slot(page: Node, name: String) -> SeasonRewardSlot:
	var root := page.get_node(name) as Control
	return SeasonRewardSlot.new(
		root,
		root.get_node("Icon") as RocoEdgeOfficialRemoteImage,
		root.get_node("Count") as Label
	)


func _cells(group: Control) -> Array[Control]:
	# The archive's repeated slots, in the order the generator recorded on them.
	var cells: Array[Control] = []
	for node in group.get_children():
		if node.has_meta("source_instance"):
			cells.append(node)
	cells.sort_custom(func(left: Control, right: Control) -> bool:
		return int(left.get_meta("source_instance")) < int(right.get_meta("source_instance"))
	)
	return cells
