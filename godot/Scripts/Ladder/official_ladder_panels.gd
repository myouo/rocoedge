extends Control
class_name RocoEdgeOfficialLadderPanels

## The authored ladder popups. Scenes/OfficialLadderPanels.tscn owns the mask, the nine
## archived pages, the ranking grid, the offer cells, the record rows and the banned
## reader, all present from load. Rules own a separate modal above the selected page.
## This only decides which page is showing, writes the
## snapshot into slots that already exist and reports the user's intent to the shell.

signal task_give_up_requested(index: int)
signal match_retry_requested
signal exchange_requested(category: int, server_index: int)
signal score_exchange_query_requested
signal score_exchange_requested(badge_count: int, score: int)
signal recording_requested(id: String)
signal history_retry_requested
signal season_reward_claim_requested
enum ConfirmationKind { NONE, ITEM, SCORE, LINEUP }
## The archive's closed modal set. `NONE` is "no page selected", not another window.
## `SEASON_REWARD` is the separate `UIResSeasonReward_1600` popup; `REWARD` is the
## ordinary daily/weekly/season package page.
enum Page { NONE, RULE, RANK, REWARD, BANNED, HISTORY, DAY_TASK, EXCHANGE, MATCH_FAIL, SEASON_REWARD }


## The scene boundary: authored `LadderModal:<name>` actions become a page once here.
## An unknown name is an authoring error, never another window.
static func page_from_action(action: String) -> int:
	match action:
		"rule": return Page.RULE
		"rank": return Page.RANK
		"reward": return Page.REWARD
		"season_reward": return Page.SEASON_REWARD
		"banned": return Page.BANNED
		"history": return Page.HISTORY
		"day_task": return Page.DAY_TASK
		"exchange": return Page.EXCHANGE
		"match_fail": return Page.MATCH_FAIL
	push_error("Unknown ladder modal action: %s" % action)
	return Page.NONE

class ScoreConfirmation:
	var badge_count: int
	var score: int
	func _init(badges: int, current_score: int) -> void:
		badge_count = badges
		score = current_score


class LineupConfirmation:
	var rival: bool
	var replay_id: String
	var species: Array[int]
	func _init(is_rival: bool, recording_id: String, spirit_ids: Array[int]) -> void:
		rival = is_rival
		replay_id = recording_id
		species = spirit_ids


# One authored window per server-sized list: nine ranked users by five columns, five
# record rows and ten offers are the archive's own page sizes, so the scene states the
# same caps. A longer list pages through these slots instead of growing the tree.
const RANK_ROWS := RocoEdgeOfficialLadderSceneBindings.RANK_ROWS
const RECORDS_PER_PAGE := RocoEdgeOfficialLadderSceneBindings.RECORDS_PER_PAGE
const OFFERS_PER_PAGE := RocoEdgeOfficialLadderSceneBindings.OFFERS_PER_PAGE

var _page := Page.NONE
var _snapshot_provider: Callable
var _exchange_category := 0
var _exchange_page := 0
var _exchange_selected: RocoEdgeLadderExchangeOffer
var _confirmation_kind := ConfirmationKind.NONE
var _score_preview: ScoreConfirmation
var _pending_lineup: LineupConfirmation
var _score_query_pending := false
var _mutation_pending := false
var _refresh_pending := false
var _history_offset := 0
var _rank_offset := 0
## Wheel auto-repeat can deliver several page steps in one frame. Re-rendering the
## whole page for each step multiplies icon requests and their shared signal fan-out,
## so paging keeps only the latest offset and paints once per frame.
var _live_render_queued := false
var _host: Variant = null
var _ladder_client: RocoEdgeLadderClient
var _copy_binding := RocoEdgeHostBinding.new()
var _copy_pending := false
## The last copy result, kept across the lineup re-read that follows a successful copy so
## that re-render does not erase the line the player just read.
var _history_notice := ""
var _catalog: RocoEdgeOfficialCatalog
var _view: RocoEdgeOfficialLadderSceneBindings

func set_catalog(catalog: RocoEdgeOfficialCatalog) -> void:
	_catalog = catalog


func _ready() -> void:
	_view = RocoEdgeOfficialLadderSceneBindings.bind(self)
	_view.mask.gui_input.connect(_on_mask_input)
	_view.confirmation.confirmed.connect(_confirm_exchange)
	_view.score_confirmation.confirmed.connect(_confirm_score_exchange)
	_view.confirmation.cancelled.connect(_cancel_confirmation)
	_view.score_confirmation.cancelled.connect(_cancel_confirmation)
	_view.history_previous.pressed.connect(_change_history_page.bind(-1))
	_view.history_next.pressed.connect(_change_history_page.bind(1))
	_view.history_retry.pressed.connect(history_retry_requested.emit)
	for row in range(_view.history_cells.size()):
		var cell: RocoEdgeOfficialLadderSceneBindings.HistoryCell = _view.history_cells[row]
		cell.replay.pressed.connect(_replay_history.bind(row))
		cell.copy_own.pressed.connect(_copy_history_team.bind(row, false))
		cell.copy_rival.pressed.connect(_copy_history_team.bind(row, true))
	_view.banned_hit.gui_input.connect(_banned_scroll_input)
	# The reader's own scrollbar is the engine's, not the archive's: the scene draws the
	# handle and the drag strip over it and this keeps the engine's out of sight.
	var scroll_bar := _view.banned_text.get_v_scroll_bar()
	if scroll_bar != null:
		scroll_bar.visible = false
		scroll_bar.modulate = Color(1, 1, 1, 0)
		scroll_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		scroll_bar.value_changed.connect(func(_value: float) -> void: _update_banned_handle())
		scroll_bar.changed.connect(_update_banned_handle)
	for record: RocoEdgeOfficialLadderSceneBindings.PageRecord in _view.pages.all():
		for node in record.node.get_children():
			if node is RocoEdgeOfficialTextureButton and node.has_meta("source_index"):
				node.pressed.connect(_pressed.bind(
					str(node.get_meta("source_name")), int(node.get_meta("source_index"))
				))
	for index in range(_view.exchange_cells.size()):
		_view.exchange_cells[index].node.gui_input.connect(_exchange_cell_input.bind(index))
	for node in _view.rule.node.get_children():
		if node is RocoEdgeOfficialTextureButton:
			node.pressed.connect(_on_rule_close)
	_apply_host()


func bind_assets(runtime_host: Variant) -> void:
	if _host == runtime_host:
		return
	if _host != runtime_host: reset_presentation()
	_host = runtime_host
	_apply_host()


## Copy commands and their terminal replies belong to the ladder client, not the asset
## host: one client owns the history buttons' lifecycle across host rebinds.
func bind_copy_client(client: RocoEdgeLadderClient) -> void:
	if _ladder_client == client: return
	_copy_binding.disconnect_all()
	_ladder_client = client
	_copy_pending = false
	_history_notice = ""
	_pending_lineup = null
	if _confirmation_kind == ConfirmationKind.LINEUP:
		_confirmation_kind = ConfirmationKind.NONE
		if _view != null and _view.confirmation != null:
			_view.confirmation.close()
	if _ladder_client != null:
		_copy_binding.connect_to(_ladder_client, &"lineup_copy_finished", _on_lineup_finished)
		_copy_binding.connect_to(_ladder_client, &"copy_request_failed", _on_copy_request_failed)
		_copy_binding.connect_to(_ladder_client, &"season_reward_claimed", _on_season_reward_claimed)


func _exit_tree() -> void:
	_copy_binding.disconnect_all()
	_ladder_client = null
	_host = null
	_copy_pending = false
	_history_notice = ""


func bind_snapshot_provider(provider: Callable) -> void:
	_snapshot_provider = provider


func _runtime_snapshot() -> RocoEdgeOfficialLadderPanelsSnapshot:
	if not _snapshot_provider.is_valid():
		return null
	return _snapshot_provider.call() as RocoEdgeOfficialLadderPanelsSnapshot


func update_snapshot() -> void:
	if visible:
		if _refresh_pending:
			_refresh_pending = false
			_mutation_pending = false
		_update_live_data()


func open(page: int) -> bool:
	if page == Page.RULE:
		visible = true
		_view.rule.node.show()
		_view.rule.node.grab_focus()
		return true
	var selected := _page_record(page)
	if selected == null:
		push_error("Unknown ladder page: %d" % page)
		return false
	_view.rule.node.hide()
	if _page == Page.SEASON_REWARD and page != _page:
		_clear_season_slots()
	_page = page
	_view.confirmation.close()
	_view.score_confirmation.close()
	for record: RocoEdgeOfficialLadderSceneBindings.PageRecord in _view.pages.all():
		record.node.visible = record == selected
	_rank_offset = 0
	_history_offset = 0
	_exchange_category = 0
	_exchange_page = 0
	_exchange_selected = null
	_confirmation_kind = ConfirmationKind.NONE
	_pending_lineup = null
	_score_query_pending = false
	_history_notice = ""
	for cell in _view.exchange_cells:
		cell.offer = null
	visible = true
	update_snapshot()
	return true


func close() -> void:
	if _page == Page.SEASON_REWARD:
		_clear_season_slots()
	visible = false
	_page = Page.NONE
	_view.rule.node.hide()
	for record: RocoEdgeOfficialLadderSceneBindings.PageRecord in _view.pages.all():
		record.node.hide()
	_view.confirmation.close()
	_view.score_confirmation.close()
	_score_query_pending = false
	_confirmation_kind = ConfirmationKind.NONE
	_pending_lineup = null
	_history_notice = ""


## Back and the rule's X dismiss only the top layer; close/reset retire the owner.
func dismiss() -> void:
	if _view.rule.node.visible:
		_dismiss_rule()
	else:
		close()


func _dismiss_rule() -> void:
	if not _view.rule.node.visible: return
	_view.rule.node.hide()
	_view.rule.node.release_focus()
	if _page == Page.NONE: close()


func _on_rule_close() -> void:
	get_viewport().set_input_as_handled()
	call_deferred("_dismiss_rule")


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not _view.rule.node.visible or not event is InputEventKey:
		return
	# Static help has no form inputs. Keep keyboard navigation/submission off its
	# retained parent too, while allowing a higher confirmation to own its input.
	if _view.confirmation.visible or _view.score_confirmation.visible:
		return
	if event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		dismiss()
	get_viewport().set_input_as_handled()


func reset_presentation() -> void:
	close()
	_copy_pending = false
	_mutation_pending = false
	_refresh_pending = false
	_score_preview = null
	_exchange_selected = null
	for cell in _view.exchange_cells: cell.offer = null


func _apply_host() -> void:
	for cell in _view.exchange_cells:
		cell.icon.bind(_host)
	for cell: RocoEdgeOfficialLadderSceneBindings.HistoryCell in _view.history_cells:
		for member: RocoEdgeOfficialLadderSceneBindings.TeamMember in cell.own:
			member.icon.bind(_host)
		for member: RocoEdgeOfficialLadderSceneBindings.TeamMember in cell.opponent:
			member.icon.bind(_host)
	for slot: RocoEdgeOfficialLadderSceneBindings.SeasonRewardSlot in _view.season_reward.slots():
		slot.icon.bind(_host)


## The official `SeasonRewardWin.processFunc`: five normal cells follow
## `getBigLevel(rankLevel)`, two peak cells follow `getBigLevelDF(winPointDf)`,
## and the message is assembled from the same 0x0B0514 values. The runtime has
## already selected the tiers; this only renders their typed result.
func _render_season_reward(ladder: RocoEdgeLadderStatus) -> void:
	if ladder == null or not ladder.season_reward_available:
		close()
		return
	var normal: Array[RocoEdgeLadderSeasonRewardItem] = ladder.season_reward_normal_items
	var peak: Array[RocoEdgeLadderSeasonRewardItem] = ladder.season_reward_peak_items
	var normal_tier := int(ladder.season_reward_normal_tier)
	var peak_tier := int(ladder.season_reward_peak_tier)
	var message := "恭喜您在上届天梯赛中获得[color=#ffff00]%s[/color]，共出战[color=#ffff00]%d[/color]场，取得[color=#ffff00]%d[/color]胜场；在上届巅峰赛中获得[color=#ffff00]%d[/color]巅峰星数。\n*赛季奖励领取后通过邮件发送，请预留充足的邮箱空位。" % [
		RocoEdgeLadderStatus.rank_name(int(ladder.rank)),
		int(ladder.battles),
		int(ladder.wins),
		int(ladder.peak_stars),
	]
	_view.season_reward.message.text = message
	_view.season_reward.peak_label.visible = peak_tier > 0
	_apply_season_slots(_view.season_reward.normal, normal)
	_apply_season_slots(_view.season_reward.peak, peak)
	for index in range(_view.season_reward.badges.size()):
		_view.season_reward.badges[index].visible = normal_tier == index + 1


# Showing a hidden remote image resumes its last key before the next snapshot.
# Retire that intent when leaving the page, including direct page switches.
func _clear_season_slots() -> void:
	_apply_season_slots(_view.season_reward.normal, [])
	_apply_season_slots(_view.season_reward.peak, [])


func _apply_season_slots(
	slots: Array[RocoEdgeOfficialLadderSceneBindings.SeasonRewardSlot],
	items: Array[RocoEdgeLadderSeasonRewardItem]
) -> void:
	for index in range(slots.size()):
		var slot: RocoEdgeOfficialLadderSceneBindings.SeasonRewardSlot = slots[index]
		var item: RocoEdgeLadderSeasonRewardItem = items[index] if index < items.size() else null
		slot.root.visible = item != null
		if item == null:
			slot.icon.show_local(null)
			slot.count.text = ""
			slot.root.tooltip_text = ""
			continue
		slot.count.text = "x%d" % int(item.count)
		slot.root.tooltip_text = ""
		# Official RewardIcon resolves the configured id as an item, then a spirit.
		# Normal-ladder tiers contain both, so the shared projection supplies the kind.
		match int(item.kind):
			RocoEdgeLadderSeasonRewardKind.SPIRIT:
				slot.icon.load_spirit_icon(int(item.reward_id))
				if _catalog != null:
					slot.root.tooltip_text = _catalog.pet_name(int(item.reward_id))
			RocoEdgeLadderSeasonRewardKind.ITEM:
				slot.icon.load_item_icon(int(item.reward_id))
				if _catalog != null:
					var definition := _catalog.item(int(item.reward_id))
					if definition != null and definition.status == RocoEdgeCatalogItem.Status.FOUND:
						slot.root.tooltip_text = definition.name
			_:
				# No official data table names this id; show no invented icon.
				slot.icon.show_local(null)


func _page_record(page: int) -> RocoEdgeOfficialLadderSceneBindings.PageRecord:
	match page:
		Page.RANK: return _view.pages.rank
		Page.REWARD: return _view.pages.reward
		Page.SEASON_REWARD: return _view.pages.season_reward
		Page.BANNED: return _view.pages.banned
		Page.HISTORY: return _view.pages.history
		Page.DAY_TASK: return _view.pages.day_task
		Page.EXCHANGE: return _view.pages.exchange
		Page.MATCH_FAIL: return _view.pages.match_fail
	return null


func _slot(page: int, index: int) -> Node:
	var record: RocoEdgeOfficialLadderSceneBindings.PageRecord = _view.rule if page == Page.RULE else _page_record(page)
	if record == null:
		return null
	return record.slot(index)


func _update_live_data() -> void:
	var page_record := _page_record(_page)
	var status := page_record.status if page_record != null else null
	if status == null and _page != Page.SEASON_REWARD:
		return
	var snapshot := _runtime_snapshot()
	var ladder: RocoEdgeLadderStatus = snapshot.ladder if snapshot != null else null
	match _page:
		Page.RANK:
			var rank_data: RocoEdgeLadderRank = snapshot.rank if snapshot != null else null
			var users: Array[RocoEdgeLadderRankUser] = []
			if rank_data != null:
				users.assign(rank_data.users)
			users.sort_custom(func(left: RocoEdgeLadderRankUser, right: RocoEdgeLadderRankUser) -> bool: return left.rank < right.rank)
			_rank_offset = clampi(_rank_offset, 0, maxi(0, users.size() - RANK_ROWS))
			for row in range(_view.rank_rows.size()):
				var user: RocoEdgeLadderRankUser = users[_rank_offset + row] if _rank_offset + row < users.size() else null
				var columns: RocoEdgeOfficialLadderSceneBindings.RankColumns = _view.rank_rows[row]
				RocoEdgeOfficialLadderLabel.assign(columns.rank, str(user.rank) if user != null else "")
				RocoEdgeOfficialLadderLabel.assign(columns.name, user.name if user != null else "")
				RocoEdgeOfficialLadderLabel.assign(columns.title, str(RocoEdgeLadderStatus.rank_name(int(user.rank_level))) if user != null else "")
				RocoEdgeOfficialLadderLabel.assign(columns.points, str(user.score) if user != null else "")
				RocoEdgeOfficialLadderLabel.assign(columns.wins, str(user.wins) if user != null else "")
			var own_rank := int(ladder.rank) if ladder != null else 0
			if own_rank <= 0 and rank_data != null:
				own_rank = int(rank_data.own_rank_level)
			var display_name := snapshot.display_name if snapshot != null else ""
			var my_position := 0
			var own_uin := snapshot.own_uin if snapshot != null else 0
			for user: RocoEdgeLadderRankUser in users:
				if own_uin > 0 and user != null and int(user.uin) == own_uin:
					my_position = int(user.rank)
					break
			var footer: RocoEdgeOfficialLadderSceneBindings.RankColumns = _view.rank_footer
			RocoEdgeOfficialLadderLabel.assign(footer.rank, str(my_position) if my_position > 0 else "未上榜")
			RocoEdgeOfficialLadderLabel.assign(footer.name, display_name)
			RocoEdgeOfficialLadderLabel.assign(footer.title, str(RocoEdgeLadderStatus.rank_name(own_rank)))
			RocoEdgeOfficialLadderLabel.assign(footer.points, str(int(ladder.score)) if ladder != null else "0")
			RocoEdgeOfficialLadderLabel.assign(footer.wins, str(int(ladder.wins)) if ladder != null else "0")
			status.text = "" if rank_data != null else "正在读取排行…"
		Page.REWARD:
			var rewards: RocoEdgeLadderRewards = snapshot.rewards if snapshot != null else null
			if rewards == null:
				status.text = "正在读取奖励…"
			elif ladder != null and bool(ladder.season_reward_available):
				status.text = "检测到可领取的赛季奖励（今日对局 %d 场，本周胜场 %d 场）" % [
					int(rewards.daily_fight_times), int(rewards.weekly_wins)
				]
			else:
				status.text = ""
		Page.SEASON_REWARD:
			_render_season_reward(ladder)
		Page.BANNED:
			_view.banned_text.text = (
				(str(ladder.banned_description) + "\n") if ladder != null else ""
			)
			_update_banned_handle()
			status.text = "" if ladder != null else "正在读取禁赛与魔力…"
		Page.DAY_TASK:
			var missions: Array[RocoEdgeLadderDailyMission] = []
			if ladder != null: missions.assign(ladder.daily_missions())
			for index: int in range(_view.daily_missions.size()):
				var mission: RocoEdgeLadderDailyMission = missions[index] if index < missions.size() else null
				var row: RocoEdgeOfficialLadderSceneBindings.DailyMissionView = _view.daily_missions[index]
				RocoEdgeOfficialLadderLabel.assign(row.label,mission.description() if mission != null else "正在读取今日次数…")
				row.completion.visible = mission != null and mission.completed()
			var tasks: Array[RocoEdgeLadderTask] = []
			if ladder != null:
				tasks = ladder.tasks
			for row: RocoEdgeOfficialLadderSceneBindings.TaskRow in _view.task_rows:
				var task: RocoEdgeLadderTask = tasks[row.task_index] if row.task_index < tasks.size() else null
				if row.name != null:
					RocoEdgeOfficialLadderLabel.assign(row.name, (str(task.description) if not str(task.description).is_empty() else "任务 #%d" % int(task.id)) if task != null else "")
				if row.give_up != null:
					row.give_up.visible = task != null and int(task.status) == RocoEdgeLadderTaskStatus.IN_PROGRESS
					RocoEdgeOfficialTextureButton.set_disabled_state(row.give_up, (snapshot != null and snapshot.task_pending) or task == null or not bool(task.can_give_up))
				if row.complete != null:
					row.complete.visible = task != null and int(task.status) == RocoEdgeLadderTaskStatus.COMPLETED
			status.text = "正在读取今日任务…" if ladder == null else "当前没有每日任务" if tasks.is_empty() else ""
		Page.HISTORY:
			var records: Array[RocoEdgeLadderHistoryRecord] = []
			if ladder != null:
				records = ladder.history
			var pages := maxi(1, ceili(float(records.size()) / float(RECORDS_PER_PAGE)))
			_history_offset = clampi(_history_offset, 0, (pages - 1) * RECORDS_PER_PAGE)
			_view.empty_history_art.visible = records.is_empty()
			for row in range(_view.history_cells.size()):
				var cell: RocoEdgeOfficialLadderSceneBindings.HistoryCell = _view.history_cells[row]
				var record: RocoEdgeLadderHistoryRecord = records[_history_offset + row] if _history_offset + row < records.size() else null
				cell.root.visible = record != null
				if record == null: continue
				cell.loss.visible = record.result == RocoEdgeLadderHistoryRecord.LOSS
				cell.win.visible = record.result == RocoEdgeLadderHistoryRecord.WIN
				cell.unknown.visible = record.result == RocoEdgeLadderHistoryRecord.UNREPORTED
				cell.loss.text = record.score_text
				cell.win.text = record.score_text
				cell.own_points.text = record.own_points_text
				cell.opponent_points.text = record.rival_points_text
				cell.replay.visible = record.replay != null
				cell.copy_own.visible = record.own_spirit_ids.any(func(id: int) -> bool: return id > 0)
				cell.copy_rival.visible = record.rival_spirit_ids.any(func(id: int) -> bool: return id > 0)
				cell.copy_own.disabled = _copy_pending
				cell.copy_rival.disabled = _copy_pending
				cell.replay.tooltip_text = "回放 · " + Time.get_datetime_string_from_unix_time(record.replay.started_at_seconds + int(Time.get_time_zone_from_system().bias) * 60).replace("T", " ") if record.replay != null else "回放"
				cell.rounds.text = "%d回合" % int(record.round)
				_render_record_team(cell.own, record.own_spirit_ids)
				_render_record_team(cell.opponent, record.rival_spirit_ids)
			_view.history_page_text.text = "%d/%d" % [_history_offset / RECORDS_PER_PAGE + 1, pages]
			RocoEdgeOfficialTextureButton.set_disabled_state(_view.history_previous, _history_offset == 0)
			RocoEdgeOfficialTextureButton.set_disabled_state(_view.history_next, _history_offset + RECORDS_PER_PAGE >= records.size())
			status.text = "" if not records.is_empty() else "暂无对局记录"
			_view.history_retry.visible = ladder != null and not ladder.history_error.is_empty()
			_view.history_retry.disabled = _ladder_client != null and _ladder_client.history_pending()
			if _view.history_retry.visible: status.text = "本地历史读取失败，请重试"
			if _copy_pending: status.text = "正在按回放配置宠物、装备和背包…"
			_show_history_status(status.text if not status.text.is_empty() else _history_notice)
		Page.EXCHANGE: status.text = "正在读取梦想徽章和积分…" if _score_query_pending else "兑换处理中…" if _mutation_pending else ""
		Page.MATCH_FAIL: status.text = ""
	if _page == Page.EXCHANGE:
		_view.exchange_chrome.show_spirit(_exchange_category == RocoEdgeLadderExchangeCategory.SPIRIT)
		var shop: RocoEdgeLadderExchangeShop = snapshot.exchange if snapshot != null else null
		var offers: Array[RocoEdgeLadderExchangeOffer] = []
		if shop != null:
			for offer: RocoEdgeLadderExchangeOffer in shop.offers:
				if offer != null and ((offer.category == RocoEdgeLadderExchangeCategory.SPIRIT) == (_exchange_category == 0)):
					offers.append(offer)
		# DTO instances are fresh projections. Preserve a selection by its offer identity,
		# then use the current price and availability for both the button and confirmation.
		var selected: RocoEdgeLadderExchangeOffer
		for offer: RocoEdgeLadderExchangeOffer in offers:
			if _same_offer(offer, _exchange_selected): selected = offer
		_exchange_selected = selected
		_exchange_page = clampi(_exchange_page, 0, maxi(0, (offers.size() - 1) / OFFERS_PER_PAGE))
		var can_buy := not _mutation_pending and _exchange_selected != null and shop != null and bool(shop.can_afford(int(_exchange_selected.required_score)))
		_view.buy_gray_art.visible = not can_buy
		RocoEdgeOfficialTextureButton.set_disabled_state(_view.exchange_chrome.buy, not can_buy)
		RocoEdgeOfficialTextureButton.set_disabled_state(_view.exchange_chrome.score_button, _mutation_pending or _score_query_pending)
		for index in range(_view.exchange_cells.size()):
			var cell: RocoEdgeOfficialLadderSceneBindings.ExchangeCell = _view.exchange_cells[index]
			var absolute := _exchange_page * OFFERS_PER_PAGE + index
			var offer: RocoEdgeLadderExchangeOffer = offers[absolute] if absolute < offers.size() else null
			cell.node.visible = offer is RocoEdgeLadderExchangeOffer
			cell.offer = offer
			if offer is RocoEdgeLadderExchangeOffer:
				var item_id := int(offer.item_id)
				RocoEdgeOfficialLadderLabel.assign(cell.name, _exchange_offer_name(offer))
				RocoEdgeOfficialLadderLabel.assign(cell.price, str(int(offer.required_score)))
				var chosen: bool = _same_offer(offer, _exchange_selected)
				cell.background.visible = not chosen
				cell.selected.visible = chosen
				cell.node.tooltip_text = "%s · 需要 %d 梦想积分" % [cell.name.text, int(offer.required_score)]
				if _host != null:
					cell.icon.load_key(
						RocoEdgeResourceKey.spirit_icon(item_id)
						if offer.category == RocoEdgeLadderExchangeCategory.SPIRIT
						else RocoEdgeResourceKey.item_icon(item_id)
					)
				elif offer.category == RocoEdgeLadderExchangeCategory.SPIRIT:
					cell.icon.show_placeholder()
				else:
					cell.icon.show_local(null)
			else:
				cell.icon.show_local(null)
		_view.exchange_chrome.page.text = "%d/%d" % [_exchange_page + 1, maxi(1, int(ceil(float(offers.size()) / float(OFFERS_PER_PAGE))))]
		_view.exchange_chrome.score.text = str(int(shop.score)) if shop is RocoEdgeLadderExchangeShop else "—"


func _render_record_team(members: Array[RocoEdgeOfficialLadderSceneBindings.TeamMember],
		spirit_ids: Array[int]) -> void:
	for index in range(members.size()):
		var member: RocoEdgeOfficialLadderSceneBindings.TeamMember = members[index]
		var spirit_id := int(spirit_ids[index]) if spirit_ids is Array and index < spirit_ids.size() else 0
		member.icon.visible = spirit_id > 0
		member.backdrop.visible = spirit_id > 0
		if spirit_id > 0:
			member.icon.load_key(RocoEdgeResourceKey.spirit_icon(spirit_id))
			if _host == null and spirit_id == RocoEdgeOfficialRemoteImage.FIXTURE_PREVIEW_SPIRIT:
				member.icon.show_placeholder()
		else:
			member.icon.show_local(null)


func _pressed(node_name: String, index: int) -> void:
	if _view.rule.node.visible: return
	if _page == Page.MATCH_FAIL and node_name == "btnAlertMatch":
		close()
		match_retry_requested.emit()
	elif _page == Page.MATCH_FAIL and node_name == "btnAlertClose":
		close()
	elif node_name.contains("Close") or node_name in ["btn_close", "closeBtn"]:
		get_viewport().set_input_as_handled()
		call_deferred("close")
	elif node_name in ["btn_rule", "btnShowIntroduce"]: open(Page.RULE)
	elif _page == Page.SEASON_REWARD and node_name == "btnGet":
		# The runtime owns the mutation guard: a second click while the first
		# claim is in flight is rejected there instead of being replayed here.
		season_reward_claim_requested.emit()
	elif _page == Page.DAY_TASK and node_name == "btnGiveup":
		var snapshot := _runtime_snapshot()
		var task_row := _task_row(index)
		var ladder: RocoEdgeLadderStatus = snapshot.ladder if snapshot != null else null
		var tasks: Array[RocoEdgeLadderTask] = ladder.tasks if ladder != null else []
		var task: RocoEdgeLadderTask = tasks[task_row.task_index] if task_row != null and task_row.task_index < tasks.size() else null
		if (
			(snapshot == null or not snapshot.task_pending)
			and task != null
			and int(task.status) == RocoEdgeLadderTaskStatus.IN_PROGRESS
			and bool(task.can_give_up)
		):
			task_give_up_requested.emit(task_row.task_index)
	elif _page == Page.EXCHANGE:
		if node_name in ["btnPetPage", "btnPetChoose"]:
			_exchange_category = 0
			_exchange_page = 0
			_exchange_selected = null
			_update_live_data()
		elif node_name in ["btnOtherPage", "btnOtherChoose"]:
			_exchange_category = 1
			_exchange_page = 0
			_exchange_selected = null
			_update_live_data()
		elif node_name == "btnBack":
			_exchange_page = maxi(0, _exchange_page - 1)
			_exchange_selected = null
			_update_live_data()
		elif node_name == "btnForward":
			var offers: Array[RocoEdgeLadderExchangeOffer] = _exchange_offers()
			var count := 0
			for offer: RocoEdgeLadderExchangeOffer in offers:
				if offer is RocoEdgeLadderExchangeOffer and ((offer.category == RocoEdgeLadderExchangeCategory.SPIRIT) == (_exchange_category == 0)): count += 1
			_exchange_page = mini(maxi(0, (count - 1) / OFFERS_PER_PAGE), _exchange_page + 1)
			_exchange_selected = null
			_update_live_data()
		elif node_name == "btnBuy" and _exchange_selected is RocoEdgeLadderExchangeOffer:
			var snapshot := _runtime_snapshot()
			var shop: RocoEdgeLadderExchangeShop = snapshot.exchange if snapshot != null else null
			if not _mutation_pending and shop != null and bool(shop.can_afford(int(_exchange_selected.required_score))):
				_confirmation_kind = ConfirmationKind.ITEM
				_view.confirmation.open_message("确认兑换", "消耗 %d 梦想积分兑换 %s？" % [int(_exchange_selected.required_score), _exchange_offer_name(_exchange_selected)], true)
		elif node_name == "btnExchangeScore" and not _score_query_pending and not _mutation_pending:
			_score_query_pending = true
			_view.pages.exchange.status.text = "正在读取梦想徽章和积分…"
			score_exchange_query_requested.emit()
			_update_live_data()


## The task row whose give-up button sits at `give_up_index`, as the generic slot router
## reports it.
func _task_row(give_up_index: int) -> RocoEdgeOfficialLadderSceneBindings.TaskRow:
	for row: RocoEdgeOfficialLadderSceneBindings.TaskRow in _view.task_rows:
		if row.give_up_index == give_up_index:
			return row
	return null


func _change_history_page(direction: int) -> void:
	var records: Array[RocoEdgeLadderHistoryRecord] = _records()
	var last_offset := maxi(0, ((records.size() - 1) / RECORDS_PER_PAGE) * RECORDS_PER_PAGE) if records is Array and not records.is_empty() else 0
	_history_offset = clampi(_history_offset + direction * RECORDS_PER_PAGE, 0, last_offset)
	if _confirmation_kind == ConfirmationKind.LINEUP:
		_confirmation_kind = ConfirmationKind.NONE
		_pending_lineup = null
		_view.confirmation.close()
	_update_live_data()


func _exchange_cell_input(event: InputEvent, index: int) -> void:
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT or not event.pressed:
		return
	var offer: RocoEdgeLadderExchangeOffer = _view.exchange_cells[index].offer
	if offer is RocoEdgeLadderExchangeOffer:
		_exchange_selected = offer
		_update_live_data()
		get_viewport().set_input_as_handled()


func _confirm_exchange() -> void:
	if _confirmation_kind == ConfirmationKind.ITEM and not _mutation_pending and _exchange_selected is RocoEdgeLadderExchangeOffer:
		_confirmation_kind = ConfirmationKind.NONE
		_mutation_pending = true
		var category: int = int(_exchange_selected.category)
		if category == RocoEdgeLadderExchangeCategory.SPIRIT:
			exchange_requested.emit(RocoEdgeLadderExchangeCategory.SPIRIT, int(_exchange_selected.server_index))
		elif category == RocoEdgeLadderExchangeCategory.OTHER:
			exchange_requested.emit(RocoEdgeLadderExchangeCategory.OTHER, int(_exchange_selected.server_index))
		_update_live_data()
	elif _confirmation_kind == ConfirmationKind.LINEUP and _pending_lineup != null:
		var pending := _pending_lineup
		_confirmation_kind = ConfirmationKind.NONE
		_pending_lineup = null
		_submit_history_team_copy(pending)


func _cancel_confirmation() -> void:
	_confirmation_kind = ConfirmationKind.NONE
	_score_preview = null
	_pending_lineup = null


func show_score_preview(badge_count: int, score: int, count: int) -> void:
	if not visible or _page != Page.EXCHANGE or not _score_query_pending:
		return
	_score_query_pending = false
	_score_preview = ScoreConfirmation.new(badge_count, score)
	_update_live_data()
	if count <= 0:
		_view.pages.exchange.status.text = "没有可兑换的梦想徽章，或梦想积分已达到 999。"
		return
	_confirmation_kind = ConfirmationKind.SCORE
	_view.score_confirmation.open_message("梦想徽章兑换梦想积分", "消耗 %d 个梦想徽章，兑换 %d 点梦想积分？" % [count, count], true)


func _confirm_score_exchange() -> void:
	if _confirmation_kind != ConfirmationKind.SCORE or _mutation_pending or _score_preview == null:
		return
	_confirmation_kind = ConfirmationKind.NONE
	_mutation_pending = true
	score_exchange_requested.emit(_score_preview.badge_count, _score_preview.score)
	_update_live_data()


func clear_exchange_pending() -> void:
	_score_query_pending = false
	_mutation_pending = false
	_refresh_pending = false


func exchange_request_failed(message: String) -> void:
	clear_exchange_pending()
	_update_live_data()
	_view.pages.exchange.status.text = message


func exchange_refresh_completed() -> void:
	_refresh_pending = true


# The archived drag strip spans the scroll bar's track and the handle is its thumb, so
# the travel distance and the grab offset are read off the authored scene.
func _banned_travel() -> float:
	return maxf(0.0, _view.banned_hit.size.y - _view.banned_handle.size.y)


func _update_banned_handle() -> void:
	if _view.banned_handle == null or _view.banned_text == null:
		return
	var bar := _view.banned_text.get_v_scroll_bar()
	var maximum := maxf(0, bar.max_value - bar.page)
	var fraction := 0.0 if maximum <= 0 else bar.value / maximum
	_view.banned_handle.position = Vector2(
		_view.banned_handle.position.x, _view.banned_hit.position.y + _banned_travel() * fraction
	)


func _banned_scroll_input(event: InputEvent) -> void:
	var local_y := -1.0
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		local_y = event.position.y
	elif event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
		local_y = event.position.y
	if local_y < 0:
		return
	var travel := _banned_travel()
	var grab := _view.banned_handle.size.y * 0.5
	var fraction := 0.0 if travel <= 0 else clampf((local_y - grab) / travel, 0, 1)
	var native_scroll := _view.banned_text.get_v_scroll_bar()
	native_scroll.value = fraction * maxf(0, native_scroll.max_value - native_scroll.page)
	get_viewport().set_input_as_handled()


func _queue_live_render() -> void:
	if _live_render_queued:
		return
	_live_render_queued = true
	_render_live_deferred.call_deferred()


func _render_live_deferred() -> void:
	_live_render_queued = false
	if not is_inside_tree() or not visible:
		return
	_update_live_data()


func _on_mask_input(event: InputEvent) -> void:
	_popup_mask_input(event, _page)


func _popup_mask_input(event: InputEvent, page: int = Page.NONE) -> void:
	if _view.rule.node.visible:
		get_viewport().set_input_as_handled()
		return
	if not event is InputEventMouseButton or not event.pressed:
		return
	if page == Page.MATCH_FAIL:
		get_viewport().set_input_as_handled()
		return
	var direction := 1 if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1
	if event.button_index in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_UP]:
		if page == Page.HISTORY:
			var records: Array[RocoEdgeLadderHistoryRecord] = _records()
			var last_offset := maxi(0, ((records.size() - 1) / RECORDS_PER_PAGE) * RECORDS_PER_PAGE) if records is Array and not records.is_empty() else 0
			_history_offset = clampi(_history_offset + direction * RECORDS_PER_PAGE, 0, last_offset)
		elif page == Page.RANK:
			var users: Array[RocoEdgeLadderRankUser] = _rank_users()
			_rank_offset = clampi(_rank_offset + direction, 0, maxi(0, users.size() - RANK_ROWS)) if users is Array else 0
		elif page == Page.BANNED:
			_view.banned_text.get_v_scroll_bar().value += direction * 60
		_queue_live_render()
		get_viewport().set_input_as_handled()
		return
	if event.button_index != MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()
		return
	var inside := Rect2(Vector2.ZERO, size) if page in [Page.RANK, Page.HISTORY, Page.REWARD, Page.EXCHANGE] else Rect2(186, 69.5, 1228, 761)
	if not inside.has_point(event.position):
		close()
	get_viewport().set_input_as_handled()


func _exchange_offer_name(offer: RocoEdgeLadderExchangeOffer) -> String:
	var supplied_name: String = offer.name
	if supplied_name is String and not supplied_name.strip_edges().is_empty():
		return supplied_name
	var item_id := int(offer.item_id)
	if offer.category == RocoEdgeLadderExchangeCategory.SPIRIT:
		return _catalog.pet_name(item_id)
	var definition := _catalog.item(item_id)
	if definition.found and not definition.name.is_empty():
		return definition.name
	if definition.status == RocoEdgeCatalogItem.Status.MISSING:
		return "官方未收录的奖励 #%d" % item_id
	return "奖励资料未就绪 #%d" % item_id


func _exchange_offers() -> Array[RocoEdgeLadderExchangeOffer]:
	var snapshot := _runtime_snapshot()
	var shop: RocoEdgeLadderExchangeShop = snapshot.exchange if snapshot != null else null
	return shop.offers if shop != null else []

func _records() -> Array[RocoEdgeLadderHistoryRecord]:
	var snapshot := _runtime_snapshot()
	var state: RocoEdgeLadderStatus = snapshot.ladder if snapshot != null else null
	return state.history if state != null else []


func _history_record(row: int) -> RocoEdgeLadderHistoryRecord:
	var records := _records()
	var index := _history_offset + row
	return records[index] if _page == Page.HISTORY and row >= 0 and row < RECORDS_PER_PAGE and index < records.size() else null


func _replay_history(row: int) -> void:
	var record := _history_record(row)
	if record == null or record.replay == null: return
	var id := record.replay.id
	close()
	recording_requested.emit(id)


func _copy_history_team(row: int, rival: bool) -> void:
	var record := _history_record(row)
	if record == null or _copy_pending: return
	if _ladder_client == null:
		RocoEdgeHostBinding.require_host(null, self, "复制阵容")
		return
	_history_notice = ""
	var replay_id := record.replay.id if record.replay != null else ""
	var species: Array[int] = (record.rival_spirit_ids if rival else record.own_spirit_ids).filter(func(id: int) -> bool: return id > 0)
	if replay_id.is_empty() and species.is_empty(): return
	_pending_lineup = LineupConfirmation.new(rival, replay_id, species)
	_confirmation_kind = ConfirmationKind.LINEUP
	var side_label := "对方" if rival else "我方"
	var detail := "当前背包阵容将被替换。"
	if not replay_id.is_empty():
		detail = "将替换当前阵容，宠物、技能与装备按录像同步。"
	_view.confirmation.open_message("确认复制阵容", "确认复制%s阵容到当前背包吗？\n%s" % [side_label, detail], true)
	(_view.confirmation.get_node("Okay") as BaseButton).grab_focus()


func _submit_history_team_copy(pending: LineupConfirmation) -> void:
	if _copy_pending: return
	if _ladder_client == null:
		RocoEdgeHostBinding.require_host(null, self, "复制阵容")
		return
	var side := RocoEdgeRuntimeHost.LINEUP_RIVAL if pending.rival else RocoEdgeRuntimeHost.LINEUP_MY
	var admitted: bool = _ladder_client.apply_recording_lineup(pending.replay_id, side) if not pending.replay_id.is_empty() else _ladder_client.apply_spirit_lineup(pending.species)
	if admitted:
		_copy_pending = true
		_update_live_data()
	else:
		_show_history_status("配队请求未能提交，请结束当前任务后重试")

func _on_lineup_finished(success: bool, message: String) -> void:
	_copy_pending = false
	if not visible or _page != Page.HISTORY: return
	_history_notice = message
	_update_live_data()
	if success:
		# The copy replaced the carried lineup, but this window's team cards and the match
		# gate read the last status reply. Re-read it instead of leaving the pre-copy team
		# on screen until the page is entered again. `_history_notice` keeps this result
		# line across the re-render that the refresh itself triggers.
		if _ladder_client != null: _ladder_client.refresh()
	else:
		_view.confirmation.open_message("阵容未完成", message.replace("；", "\n"), false)

func _on_copy_request_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if _copy_pending and operation in [RocoEdgeRequestOperation.COMBAT_RECORDING_APPLY_LINEUP, RocoEdgeRequestOperation.SPIRIT_APPLY_LINEUP]:
		_on_lineup_finished(false, message)


## The official `SeasonRewardWin.onRecieveData` success branch closes the popup
## before showing the claimed reward list. RocoEdge has no shell reward page, so
## the runtime already mailed/granted the items and the popup closes; the shell
## notice reports the item count from the typed reply.
func _on_season_reward_claimed(_rewards: Array[RocoEdgeLadderSeasonRewardClaimItem]) -> void:
	if visible and _page == Page.SEASON_REWARD:
		close()


## The shell's ladder orchestration reports a refused history re-read here; the
## heading and status line are one authored shape and move together.
func history_request_failed(message: String) -> void:
	_history_notice = ""
	_show_history_status(message)


func current_page() -> int:
	return _page


func _show_history_status(message: String) -> void:
	_view.pages.history.status.text = message
	var heading := _slot(Page.HISTORY, 6) as Control
	if heading != null: heading.visible = message.is_empty()

func _rank_users() -> Array[RocoEdgeLadderRankUser]:
	var snapshot := _runtime_snapshot()
	var ranks: RocoEdgeLadderRank = snapshot.rank if snapshot != null else null
	return ranks.users if ranks != null else []


func _same_offer(left: RocoEdgeLadderExchangeOffer, right: RocoEdgeLadderExchangeOffer) -> bool:
	return left != null and right != null and left.category == right.category and left.server_index == right.server_index and left.item_id == right.item_id
