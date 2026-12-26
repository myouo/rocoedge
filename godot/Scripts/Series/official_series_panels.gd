extends Control
class_name RocoEdgeOfficialSeriesPanels

## Official Series 1600 (系别赛) panels.
##
## `Scenes/OfficialSeriesPanels.tscn` is the only node owner: this script binds
## the typed runtime snapshot, toggles authored nodes and swaps texture/text.
## It never creates, reparents or draws a node.

signal back_requested
signal bag_requested
signal recording_requested(id: String)
signal alert_requested(title: String, message: String)

enum Page {
	MAIN,
	MATCHING,
	INTRODUCE,
	BANS,
	MUTUAL_SP,
	REWARD_RULE,
	RANK,
	RECORD,
	EXCHANGE,
	SEASON_REWARD,
	RESULT,
}

const PET_TYPE_NAMES: Array[String] = [
	"普通系", "火系", "水系", "电系", "草系", "冰系", "武系", "毒系", "土系", "翼系",
	"萌系", "虫系", "石系", "幽灵系", "龙系", "恶魔系", "机械系", "光系", "神火系",
	"神草系", "神水系",
]

var _badges: Array[Texture2D] = []
var _star_dim: Texture2D = null
var _star_bright: Texture2D = null
var _all_types: Texture2D = null
var _elements: Array[Texture2D] = []
var _result_titles: Array[Texture2D] = []
var _result_faces: Array[Texture2D] = []

const RANK_ROWS := 7
const RECORD_ROWS := 5
const OFFER_SLOTS := 10
const PET_SLOTS := 6
const TYPE_SLOTS := 15
const TYPE_PAGES := 5
const TYPE_COUNT := 19
const REWARD_SLOTS := 6

## The hidden pages this screen prepares after it opens. Each is shown for one
## timer tick far off-screen, which lays out its text and uploads its direct
## textures; the panel's own authored tree is never rebuilt. A page the player
## has already opened is skipped, and a page change yields the one in flight.
const WARM_PAGES: Array[String] = [
	"MainPage", "MatchingPopup", "IntroducePage", "BansPage", "MutualSpPage",
	"RewardRulePage", "RankPage", "RecordPage", "ExchangePage",
	"SeasonRewardPage", "ResultPage",
]
## Far enough that a warming page cannot cover the page the player is reading.
const WARM_OFFSET := Vector2(-20000, 0)
## One page per tick; the interval leaves room for its first rendered frame.
const WARM_TICK_SECONDS := 0.05

class ExchangeEntry extends RefCounted:
	var kind: int
	var category_index: int
	var cost: int
	var exchanged: bool
	var spirit_id: int
	var equipment_id: int

	func _init(
		entry_kind: int,
		entry_index: int,
		entry_cost: int,
		entry_exchanged: bool,
		entry_spirit_id: int,
		entry_equipment_id: int
	) -> void:
		kind = entry_kind
		category_index = entry_index
		cost = entry_cost
		exchanged = entry_exchanged
		spirit_id = entry_spirit_id
		equipment_id = entry_equipment_id


class LineupConfirmation extends RefCounted:
	var rival: bool
	var replay_id: String
	var species: Array[int]

	func _init(is_rival: bool, recording_id: String, spirit_ids: Array[int]) -> void:
		rival = is_rival
		replay_id = recording_id
		species = spirit_ids


## The window's typed seam. Everything it asks or listens for goes through this port; the
## adapter behind it is the only GDScript that reads the extension's type-ladder signals.
var _port: RocoEdgeSeriesPort = null
var _catalog: RocoEdgeOfficialCatalog = null
var _base_page: int = Page.MAIN
var _overlay_page: int = -1
var _deferred_ui: RocoEdgeDeferredUiImages = null
var _matching_active := false
var _matching_dismissed := false
var _match_elapsed := 0
var _account_vip := true
var _account_display_name := ""
var _season_prompted := false
var _season_query_pending := false
var _season_preview_pending := false
var _season_claim_pending := false

var _snapshot: RocoEdgeTypeLadderSnapshot = null
var _exchange_shop: RocoEdgeTypeLadderShop = null
var _score_preview: RocoEdgeTypeLadderScorePreview = null
var _battle_result: RocoEdgeTypeLadderBattleResult = null

var _rank_page_idx := 0
var _record_page_idx := 0
var _exchange_tab := 0
var _exchange_page_idx := 0
var _exchange_type_page := 0
var _exchange_pet_type := 0
var _filtered_offers: Array[ExchangeEntry] = []
var _selected_offer: ExchangeEntry = null
var _pending_exchange: ExchangeEntry = null
var _pending_lineup: LineupConfirmation = null
var _rank_dragging := false
var _record_dragging := false
var _rank_drag_queued := false
var _record_drag_queued := false
var _lineup_pending := false
## The authored page currently shown far off-screen by the warm, its original
## position, and the page order index. One timer owns the whole cycle.
var _warm_timer: Timer = null
var _warm_page_node: Control = null
var _warm_page_name := ""
var _warm_page_origin := Vector2.ZERO
var _warm_index := 0
var _warming := false
var _warmup_suspended := false
## Pages the current warm actually showed. The layout counts ready pages from
## this, so a check can prove every hidden page was prepared.
var _warmed_pages: PackedStringArray = []
## The last base/overlay pair applied. A stack change yields the warming page so
## the new page owns the screen; a state refresh that leaves the stack alone does
## not end the tick.
var _view_state := Vector2i(-1, -1)


func _ready() -> void:
	_collect_frames()
	_connect_ui_events()
	_warm_timer = $PageWarmTimer as Timer
	_warm_timer.wait_time = WARM_TICK_SECONDS
	_warm_timer.timeout.connect(_on_warm_tick)
	_update_view_visibility()


func _collect_frames() -> void:
	_badges = _frame_column("Badge", 7)
	_star_dim = _frame_texture("FrameStar0")
	_star_bright = _frame_texture("FrameStar1")
	_all_types = _frame_texture("FrameAllTypes")
	_elements = _frame_column("Element", 21, 1)
	_result_titles = _frame_column("ResultTitle", 5)
	_result_faces = _frame_column("ResultFace", 2)


func set_deferred_images(deferred: RocoEdgeDeferredUiImages) -> void:
	_deferred_ui = deferred


func _set_frame_texture(target: TextureRect, tex: Texture2D) -> void:
	target.texture = tex
	if _deferred_ui != null:
		_deferred_ui.sync_node_texture(target, tex)


func _frame_texture(name: String) -> Texture2D:
	var node := get_node_or_null(str("Frames/", name)) as TextureRect
	if node == null:
		push_error("Series panel frame is missing: %s" % name)
		return null
	return node.texture


func _frame_column(prefix: String, count: int, first := 0) -> Array[Texture2D]:
	var result: Array[Texture2D] = []
	for index: int in range(first, first + count):
		result.append(_frame_texture(str("Frame", prefix, index)))
	return result


func _exit_tree() -> void:
	_cancel_page_warm()
	bind(null)
	_catalog = null


func _bind_remote_images(node: Node, runtime_host: Variant) -> void:
	for child: Node in node.get_children():
		var remote_img := child as RocoEdgeOfficialRemoteImage
		if remote_img != null:
			remote_img.bind(runtime_host)
		_bind_remote_images(child, runtime_host)


## Null is the host-less mode; the static scene still opens and paints its authored state.
func bind(port: RocoEdgeSeriesPort) -> void:
	if _port == port:
		return
	if _badges.is_empty():
		_collect_frames()
	if _port != null:
		_port.state_changed.disconnect(_on_state_changed)
		_port.request_failed.disconnect(_on_request_failed)
		_port.score_exchange_ready.disconnect(_on_score_exchange_ready)
		_port.exchange_shop_ready.disconnect(_on_exchange_shop_ready)
		_port.exchange_completed.disconnect(_on_exchange_completed)
		_port.recovery_completed.disconnect(_on_recovery_completed)
		_port.battle_result_received.disconnect(_on_battle_result_received)
		_port.season_reward_received.disconnect(_on_season_reward_received)
		_port.lineup_finished.disconnect(_on_lineup_finished)
		_port.lineup_failed.disconnect(_on_lineup_failed)
		_port.detach()
	_port = port
	# A lineup command admitted by the previous port can never report now: its reply was
	# bound to that host's epoch and the adapter detached. Do not leave the copy buttons
	# latched on an answer that will not come.
	_lineup_pending = false
	_pending_exchange = null
	_pending_lineup = null
	_season_prompted = false
	_season_query_pending = false
	_season_preview_pending = false
	_season_claim_pending = false
	_rank_dragging = false
	_record_dragging = false
	_matching_active = false
	_matching_dismissed = false
	_match_elapsed = 0
	var match_timer := get_node_or_null("MatchingPopup/MatchCountdownTimer") as Timer
	if match_timer != null:
		match_timer.stop()
	var exchange_alert := get_node_or_null("ExchangeConfirmation") as RocoEdgeOfficialCommonAlert
	if exchange_alert != null:
		exchange_alert.close()
	_bind_remote_images(self, _port.assets() if _port != null else null)
	if _port == null:
		return
	_port.state_changed.connect(_on_state_changed)
	_port.request_failed.connect(_on_request_failed)
	_port.score_exchange_ready.connect(_on_score_exchange_ready)
	_port.exchange_shop_ready.connect(_on_exchange_shop_ready)
	_port.exchange_completed.connect(_on_exchange_completed)
	_port.recovery_completed.connect(_on_recovery_completed)
	_port.battle_result_received.connect(_on_battle_result_received)
	_port.season_reward_received.connect(_on_season_reward_received)
	_port.lineup_finished.connect(_on_lineup_finished)
	_port.lineup_failed.connect(_on_lineup_failed)
	_sync_snapshot()


func set_catalog(catalog: RocoEdgeOfficialCatalog) -> void:
	_catalog = catalog


func set_account_vip(is_vip: bool) -> void:
	_account_vip = is_vip
	_render_recovery()


func set_account_display_name(display_name: String) -> void:
	_account_display_name = display_name.strip_edges()


func reset_presentation() -> void:
	close(true)
	_snapshot = null
	_exchange_shop = null
	_score_preview = null
	_battle_result = null
	_season_prompted = false
	_season_query_pending = false
	_season_preview_pending = false
	_season_claim_pending = false
	_matching_active = false
	_matching_dismissed = false
	_match_elapsed = 0
	_lineup_pending = false
	_pending_exchange = null
	_pending_lineup = null
	_rank_dragging = false
	_record_dragging = false
	_selected_offer = null
	_rank_page_idx = 0
	_record_page_idx = 0
	_exchange_page_idx = 0


## The shell re-reads the personal status when the player returns from the pet page;
## otherwise the six slots and the match gate keep the lineup read before the bag edit.
func refresh_status() -> bool:
	return _port != null and _port.refresh()


func open(page_id: int = Page.MAIN) -> void:
	visible = true
	_base_page = Page.MAIN if page_id not in [Page.RANK, Page.RECORD, Page.EXCHANGE, Page.REWARD_RULE] else page_id
	_overlay_page = -1
	_season_prompted = false
	_season_query_pending = false
	_season_preview_pending = false
	if _battle_result != null:
		_render_battle_result(_battle_result)
		_overlay_page = Page.RESULT
	elif _matching_active and not _matching_dismissed:
		_overlay_page = Page.MATCHING
		var match_timer := get_node_or_null("MatchingPopup/MatchCountdownTimer") as Timer
		if match_timer != null and match_timer.is_stopped():
			match_timer.start()
	_update_view_visibility()
	_sync_snapshot()
	if _port != null:
		# The server keeps the last series battle result until the client
		# drains it. Asking on activation matches the official client, which
		# shows its cached result after the personal-status query; the take is
		# local, so it costs no server round trip.
		_port.take_battle_result()
		_port.refresh()
	# The page stack is settled; prepare the pages behind it while the player is
	# reading the one in front. A press that changes the stack yields the page in
	# flight back to the authored position and visibility; the rest still warm.
	_start_page_warm()


func close(silent := false) -> void:
	_cancel_page_warm()
	visible = false
	_base_page = Page.MAIN
	_overlay_page = -1
	_pending_exchange = null
	_pending_lineup = null
	_rank_dragging = false
	_record_dragging = false
	var match_timer := get_node_or_null("MatchingPopup/MatchCountdownTimer") as Timer
	if match_timer != null:
		match_timer.stop()
	var exchange_alert := get_node_or_null("ExchangeConfirmation") as RocoEdgeOfficialCommonAlert
	if exchange_alert != null:
		exchange_alert.close()
	_update_view_visibility()
	if not silent:
		back_requested.emit()


func go_back() -> void:
	for name: String in ["ExchangeConfirmation", "ScoreExchangeConfirmation",
			"SeasonRewardConfirmation"]:
		var alert := get_node_or_null(name) as RocoEdgeOfficialCommonAlert
		if alert != null and alert.visible:
			if name == "ExchangeConfirmation":
				_pending_exchange = null
				_pending_lineup = null
			alert.close()
			return
	if _overlay_page == Page.RESULT:
		_finish_result()
		return
	if _overlay_page == Page.MATCHING:
		_matching_dismissed = true
		_overlay_page = -1
		_update_view_visibility()
		return
	if _overlay_page != -1:
		_overlay_page = -1
		_update_view_visibility()
		return
	if _base_page != Page.MAIN:
		_base_page = Page.MAIN
		_update_view_visibility()
		return
	close()


func _connect_ui_events() -> void:
	($MainPage/closeButton as TextureButton).pressed.connect(close)
	($MainPage/ruleButton as TextureButton).pressed.connect(_open_introduce)
	($MainPage/btnShowCantSp as TextureButton).pressed.connect(_open_bans)
	($MainPage/btnFind as TextureButton).pressed.connect(_on_start_match)
	($MainPage/btnStart as TextureButton).pressed.connect(_on_start_match)
	($MainPage/recoveryButton as TextureButton).pressed.connect(_on_recovery)
	($MainPage/btnSpiritStorage as TextureButton).pressed.connect(_on_spirit_storage)
	($MainPage/btnTab_1 as TextureButton).pressed.connect(_open_record_page)
	($MainPage/btnTab_2 as TextureButton).pressed.connect(_open_rank_page)
	($MainPage/btnTab_3 as TextureButton).pressed.connect(_open_reward_rule_page)
	($MainPage/btnTab_4 as TextureButton).pressed.connect(_open_exchange_page)
	($MainPage/btnTab_1 as TextureButton).tooltip_text = "对局记录"
	($MainPage/btnTab_2 as TextureButton).tooltip_text = "赛季排行"
	($MainPage/btnTab_3 as TextureButton).tooltip_text = "赛季奖励"
	($MainPage/btnTab_4 as TextureButton).tooltip_text = "奖励兑换"
	($MainPage/protectHave as TextureRect).mouse_entered.connect(_on_protect_entered)
	($MainPage/protectHave as TextureRect).mouse_exited.connect(_on_protect_exited)

	($MatchingPopup/btnClose as TextureButton).pressed.connect(_dismiss_matching)
	($MatchingPopup/btnQuitMatching as TextureButton).pressed.connect(_cancel_matching)
	($MatchingPopup/MatchCountdownTimer as Timer).timeout.connect(_on_match_timer)

	($IntroducePage/closeButton as TextureButton).pressed.connect(_close_overlay)
	($BansPage/closeButton as TextureButton).pressed.connect(_close_overlay)
	($BansPage/btnShowMutualSp as TextureButton).pressed.connect(_open_mutual)
	($MutualSpPage/closeButton as TextureButton).pressed.connect(_open_bans)
	($RewardRulePage/closeButton as TextureButton).pressed.connect(_back_to_main)
	($RewardRulePage/ruleButton as TextureButton).pressed.connect(_open_introduce)

	($RankPage/closeButton as TextureButton).pressed.connect(_back_to_main)
	($RankPage/ruleButton as TextureButton).pressed.connect(_open_introduce)
	($RankPage/RankPrev as TextureButton).pressed.connect(func() -> void: _change_rank_page(-1))
	($RankPage/RankNext as TextureButton).pressed.connect(func() -> void: _change_rank_page(1))
	($RankPage as Control).gui_input.connect(_on_rank_gui_input)
	($RankPage/RankTrack as TextureRect).gui_input.connect(_on_rank_pager_input)
	($RankPage/RankThumb as TextureRect).gui_input.connect(_on_rank_pager_input)

	($RecordPage/closeButton as TextureButton).pressed.connect(_back_to_main)
	($RecordPage/ruleButton as TextureButton).pressed.connect(_open_introduce)
	($RecordPage/RecordPrev as TextureButton).pressed.connect(func() -> void: _change_record_page(-1))
	($RecordPage/RecordNext as TextureButton).pressed.connect(func() -> void: _change_record_page(1))
	($RecordPage as Control).gui_input.connect(_on_record_gui_input)
	($RecordPage/RecordTrack as TextureRect).gui_input.connect(_on_record_pager_input)
	($RecordPage/RecordThumb as TextureRect).gui_input.connect(_on_record_pager_input)
	for row: int in range(RECORD_ROWS):
		var prefix := str("RecordPage/Record", row)
		(get_node(str(prefix, "/CopyOwn")) as Button).pressed.connect(
			_copy_record_team.bind(row, false))
		(get_node(str(prefix, "/CopyRival")) as Button).pressed.connect(
			_copy_record_team.bind(row, true))
		(get_node(str(prefix, "/Replay")) as Button).pressed.connect(
			_replay_record.bind(row))

	($ExchangePage/closeButton as TextureButton).pressed.connect(_back_to_main)
	($ExchangePage/ruleButton as TextureButton).pressed.connect(_open_introduce)
	($ExchangePage/Tab0 as TextureButton).pressed.connect(func() -> void: _switch_exchange_tab(0))
	($ExchangePage/Tab1 as TextureButton).pressed.connect(func() -> void: _switch_exchange_tab(1))
	($ExchangePage/btnTopLeft as TextureButton).pressed.connect(func() -> void: _change_type_page(-1))
	($ExchangePage/btnTopRight as TextureButton).pressed.connect(func() -> void: _change_type_page(1))
	($ExchangePage/exchangeBtn as TextureButton).pressed.connect(_on_exchange_pressed)
	($ExchangePage/btnExchangeScore as TextureButton).pressed.connect(_on_score_exchange_pressed)
	($ExchangePage/ExchangePrev as TextureButton).pressed.connect(func() -> void: _change_exchange_page(-1))
	($ExchangePage/ExchangeNext as TextureButton).pressed.connect(func() -> void: _change_exchange_page(1))
	for slot: int in range(TYPE_SLOTS):
		var type_button := get_node(str("ExchangePage/PetTypes/Type", slot)) as TextureButton
		type_button.pressed.connect(_on_type_pressed.bind(slot))
	for slot: int in range(OFFER_SLOTS):
		var offer := get_node(str("ExchangePage/Offer", slot)) as TextureButton
		offer.pressed.connect(_on_offer_pressed.bind(slot))

	($SeasonRewardPage/btnClose as TextureButton).pressed.connect(_close_overlay)
	($SeasonRewardPage/btnSureCanGetReward as TextureButton).pressed.connect(
		_on_claim_season_reward_pressed)

	($ResultPage/btnSure as TextureButton).pressed.connect(_finish_result)
	($ResultPage/btnClose as TextureButton).pressed.connect(_finish_result)

	var exchange_alert := $ExchangeConfirmation as RocoEdgeOfficialCommonAlert
	exchange_alert.confirmed.connect(_on_exchange_confirmed)
	exchange_alert.cancelled.connect(_on_exchange_cancelled)
	var score_alert := $ScoreExchangeConfirmation as RocoEdgeOfficialCommonAlert
	score_alert.confirmed.connect(_on_score_exchange_confirmed)
	var season_alert := $SeasonRewardConfirmation as RocoEdgeOfficialCommonAlert
	season_alert.confirmed.connect(_on_claim_season_reward_confirmed)


func _update_view_visibility() -> void:
	var state := Vector2i(_base_page, _overlay_page + 1)
	var state_changed := state != _view_state
	if state_changed:
		_view_state = state
		# The new stack owns the warming page's visibility; put it back at the
		# authored position so the assignment below paints it where it belongs.
		_yield_warm_page()
	var mask := $SeriesPopupMask as ColorRect
	mask.visible = _overlay_page != -1

	($MainPage as Control).visible = _base_page == Page.MAIN
	($RankPage as Control).visible = _base_page == Page.RANK
	($RecordPage as Control).visible = _base_page == Page.RECORD
	($ExchangePage as Control).visible = _base_page == Page.EXCHANGE
	($RewardRulePage as Control).visible = _base_page == Page.REWARD_RULE

	($MatchingPopup as Control).visible = _overlay_page == Page.MATCHING
	($IntroducePage as Control).visible = _overlay_page == Page.INTRODUCE
	($BansPage as Control).visible = _overlay_page in [Page.BANS, Page.MUTUAL_SP]
	($MutualSpPage as Control).visible = _overlay_page == Page.MUTUAL_SP
	($SeasonRewardPage as Control).visible = _overlay_page == Page.SEASON_REWARD
	($ResultPage as Control).visible = _overlay_page == Page.RESULT

	var pulse := $MatchingPopup/MatchingPulse as AnimationPlayer
	var matching_visible := _overlay_page == Page.MATCHING
	if matching_visible:
		if not pulse.is_playing():
			pulse.play(&"Matching")
	elif pulse.is_playing():
		pulse.stop()
	# A state refresh that leaves the page stack alone must not end the warm's
	# off-screen tick early; the page is still being prepared.
	if not state_changed and _warming and is_instance_valid(_warm_page_node):
		_warm_page_node.visible = true
	# A `cmd=1` reply that arrived behind another page waits here until the
	# stack returns to the main page, instead of being dropped or stealing the
	# page the player deliberately opened.
	if _season_preview_pending:
		_present_pending_season_reward()


## The guarded hand-off from a retained `cmd=1` preview to the authored popup.
func _present_pending_season_reward() -> void:
	if not visible or _overlay_page != -1 or _base_page != Page.MAIN:
		return
	var status := _status()
	if status == null or not status.season_reward_available:
		_season_preview_pending = false
		return
	if _snapshot == null or not _snapshot.season_rewards_ready:
		_season_preview_pending = false
		return
	_season_preview_pending = false
	_render_season_reward()
	_overlay_page = Page.SEASON_REWARD
	_update_view_visibility()


func set_warmup_suspended(suspended: bool) -> void:
	_warmup_suspended = suspended
	if suspended:
		_cancel_page_warm()


## Show each hidden page once, far off-screen, one timer tick at a time. The
## authored node graph stays exactly what the scene declares; only visibility
## and position move for the duration of one tick. A page the player already
## has on screen is skipped because its first draw has happened.
func _start_page_warm() -> void:
	if _warmup_suspended or _warming or not visible or _warm_timer == null:
		return
	_warming = true
	_warm_index = 0
	_warm_page_node = null
	_warm_page_name = ""
	_advance_page_warm()


func _advance_page_warm() -> void:
	_restore_warm_page()
	if not _warming or not visible:
		_finish_page_warm()
		return
	while _warm_index < WARM_PAGES.size():
		var name := WARM_PAGES[_warm_index]
		_warm_index += 1
		var page := get_node_or_null(name) as Control
		if page == null or page.visible or _warmed_pages.has(name):
			continue
		_warm_page_node = page
		_warm_page_name = name
		_warm_page_origin = page.position
		page.position = _warm_page_origin + WARM_OFFSET
		page.visible = true
		_warm_timer.start()
		return
	_finish_page_warm()


func _on_warm_tick() -> void:
	if not _warming:
		return
	_advance_page_warm()


## Put the prepared page back exactly where the scene authored it. Visibility
## belongs to the page stack: a stack change records that the player now wants
## this page (or not), so the restore follows the state rather than always
## hiding it.
func _restore_warm_page() -> void:
	var page := _warm_page_node
	var name := _warm_page_name
	_warm_page_node = null
	_warm_page_name = ""
	if page == null or not is_instance_valid(page):
		return
	page.position = _warm_page_origin
	page.visible = _visible_for_state(name)
	if not name.is_empty() and not _warmed_pages.has(name):
		_warmed_pages.append(name)


## The stack assignment is about to run. Only the position needs undoing; the
## assignment itself decides whether the page stays visible.
func _yield_warm_page() -> void:
	if _warm_page_node != null and is_instance_valid(_warm_page_node):
		_warm_page_node.position = _warm_page_origin


## The page's authored visibility for the current stack. This mirrors the
## assignments in `_update_view_visibility`; keeping it next to the warm is what
## lets a warming page survive a server refresh and still yield to a real press.
func _visible_for_state(name: String) -> bool:
	match name:
		"MainPage": return _base_page == Page.MAIN
		"RankPage": return _base_page == Page.RANK
		"RecordPage": return _base_page == Page.RECORD
		"ExchangePage": return _base_page == Page.EXCHANGE
		"RewardRulePage": return _base_page == Page.REWARD_RULE
		"MatchingPopup": return _overlay_page == Page.MATCHING
		"IntroducePage": return _overlay_page == Page.INTRODUCE
		"BansPage": return _overlay_page in [Page.BANS, Page.MUTUAL_SP]
		"MutualSpPage": return _overlay_page == Page.MUTUAL_SP
		"SeasonRewardPage": return _overlay_page == Page.SEASON_REWARD
		"ResultPage": return _overlay_page == Page.RESULT
	return false


func _finish_page_warm() -> void:
	_warming = false
	_warm_index = WARM_PAGES.size()
	if _warm_timer != null:
		_warm_timer.stop()


## Closing the window (or leaving the tree) makes the remaining pages moot:
## restore the one in flight and stop. A stack change yields the page instead and
## keeps preparing the others, because the player is still inside this panel.
func _cancel_page_warm() -> void:
	if not _warming and _warm_page_node == null:
		return
	_warming = false
	_warm_index = WARM_PAGES.size()
	if _warm_timer != null:
		_warm_timer.stop()
	_restore_warm_page()


func _close_overlay() -> void:
	_overlay_page = -1
	_update_view_visibility()


func _back_to_main() -> void:
	_base_page = Page.MAIN
	_overlay_page = -1
	_update_view_visibility()


func _open_introduce() -> void:
	_overlay_page = Page.INTRODUCE
	_update_view_visibility()


func _open_bans() -> void:
	_render_bans()
	_overlay_page = Page.BANS
	_update_view_visibility()


func _open_mutual() -> void:
	_overlay_page = Page.MUTUAL_SP
	_update_view_visibility()


func _open_rank_page() -> void:
	_base_page = Page.RANK
	_overlay_page = -1
	_update_view_visibility()
	if _port != null:
		_port.query_rank()


func _open_record_page() -> void:
	_base_page = Page.RECORD
	_overlay_page = -1
	_update_view_visibility()
	if _port != null:
		_port.refresh()


func _open_exchange_page() -> void:
	_base_page = Page.EXCHANGE
	_overlay_page = -1
	_update_view_visibility()
	if _port != null:
		_port.query_shop()


func _open_reward_rule_page() -> void:
	_base_page = Page.REWARD_RULE
	_overlay_page = -1
	_update_view_visibility()


func _is_matching() -> bool:
	return _snapshot != null and bool(_snapshot.matching_active())


func _on_start_match() -> void:
	if _port == null or _is_matching():
		return
	# Lineup eligibility and remaining attempts are validated by the shared
	# backend against the latest status snapshot. A validation refusal arrives
	# through request_failed with the authoritative message.
	if not _port.start_match(false):
		alert_requested.emit("提示", "暂时无法提交匹配请求，请稍后重试。")


func _on_spirit_storage() -> void:
	if _is_matching():
		alert_requested.emit("提示", "匹配中无法打开宠物背包")
		return
	bag_requested.emit()


func _on_recovery() -> void:
	if _port == null:
		return
	if not _port.recover_spirits():
		alert_requested.emit("提示", "一键恢复请求未能提交，请稍后重试。")


func _on_protect_entered() -> void:
	($MainPage/tips as Control).visible = true


func _on_protect_exited() -> void:
	($MainPage/tips as Control).visible = false


func _dismiss_matching() -> void:
	_matching_dismissed = true
	if _overlay_page == Page.MATCHING:
		_overlay_page = -1
		_update_view_visibility()


func _cancel_matching() -> void:
	if _port != null and not _port.cancel_match():
		alert_requested.emit("提示", "取消匹配请求未能提交，请稍后重试。")
		return
	_matching_dismissed = true
	($MatchingPopup/MatchCountdownTimer as Timer).stop()
	if _overlay_page == Page.MATCHING:
		_overlay_page = -1
		_update_view_visibility()


func _on_match_timer() -> void:
	_match_elapsed += 1
	_update_matching_display()


func _update_matching_display() -> void:
	if _snapshot != null:
		($MatchingPopup/txtTime_0 as Label).text = str(int(_snapshot.match_wait_seconds))
	($MatchingPopup/txtTime_1 as Label).text = str(_match_elapsed)


func _on_state_changed() -> void:
	_sync_snapshot()
	if _snapshot == null:
		return
	var active := bool(_snapshot.matching_active())
	if active and not _matching_active:
		_matching_dismissed = false
		_match_elapsed = 0
		($MatchingPopup/MatchCountdownTimer as Timer).start()
		if visible and _overlay_page == -1:
			_overlay_page = Page.MATCHING
	if not active and _matching_active:
		($MatchingPopup/MatchCountdownTimer as Timer).stop()
		if _overlay_page == Page.MATCHING:
			_overlay_page = -1
	_matching_active = active
	_update_matching_display()
	_update_view_visibility()


func _on_request_failed(failure: RocoEdgeTypeLadderFailure) -> void:
	_pending_exchange = null
	_season_query_pending = false
	_season_claim_pending = false
	if failure == null or not visible:
		return
	var message := str(failure.message())
	if message.is_empty():
		message = "操作失败，请重试。"
	alert_requested.emit("提示", message)


func _on_score_exchange_ready(preview: RocoEdgeTypeLadderScorePreview) -> void:
	_score_preview = preview
	if preview == null:
		return
	if int(preview.medal_count) <= 0:
		_score_preview = null
		alert_requested.emit("提示", "没有魔法师勋章可以兑换了~")
		return
	var convertible := int(preview.convertible_count)
	if convertible <= 0:
		_score_preview = null
		alert_requested.emit("提示", "魔法师印记已达上限（999），暂不可继续兑换~")
		return
	var alert := $ScoreExchangeConfirmation as RocoEdgeOfficialCommonAlert
	alert.open_message("提示", "确定消耗 %d 个魔法师勋章兑换 %d 个魔法师印记吗？" % [
		convertible, convertible], true)


func _on_exchange_shop_ready() -> void:
	_sync_snapshot()
	if _snapshot != null:
		_exchange_shop = _snapshot.shop
	if visible:
		_render_exchange_shop()


func _on_recovery_completed() -> void:
	if not visible:
		return
	alert_requested.emit("提示", "成功恢复所有宠物的HP和PP")
	# The official callback re-queries the personal status after recovery so the
	# roster's HP and eligibility marks reflect the server's new state.
	if _port != null:
		_port.refresh()


func _on_exchange_completed() -> void:
	_pending_exchange = null
	_selected_offer = null
	alert_requested.emit("提示", "兑换成功")
	if _port != null:
		_port.query_shop()


func _on_battle_result_received(result: RocoEdgeTypeLadderBattleResult) -> void:
	if result == null:
		return
	_battle_result = result
	if visible:
		_render_battle_result(result)
		_overlay_page = Page.RESULT
		_update_view_visibility()


func _on_season_reward_received() -> void:
	_sync_snapshot()
	# The host clears the preview list on a completed claim, so a season reply
	# without a ready list is the `cmd=0` claim result. A `cmd=1` preview reply
	# always carries a list, even an empty one.
	var rewards_ready := _snapshot != null and _snapshot.season_rewards_ready
	if not rewards_ready:
		_season_query_pending = false
		_season_claim_pending = false
		if _overlay_page == Page.SEASON_REWARD:
			_overlay_page = -1
			_update_view_visibility()
		alert_requested.emit("提示", "结算奖励已发放至邮箱，请前往邮箱查收。")
		if _port != null:
			_port.refresh()
		return
	_season_query_pending = false
	if not _season_prompted:
		return
	# The official `SeriesCGI.onDataSeasonReceived` opens the reward view only
	# after the `cmd=1` reply; opening on admission would paint the authored
	# empty cells before the server list exists.
	if not visible or _overlay_page != -1 or _base_page != Page.MAIN:
		_season_preview_pending = true
		return
	_render_season_reward()
	_overlay_page = Page.SEASON_REWARD
	_update_view_visibility()


func _sync_snapshot() -> void:
	if _port == null:
		return
	var snap := _port.snapshot()
	if snap == null:
		return
	_snapshot = snap
	if snap.shop != null:
		_exchange_shop = snap.shop
	if not visible:
		return
	_render_main_page()
	_render_rank_page()
	_render_record_page()
	if _base_page == Page.EXCHANGE:
		_render_exchange_shop()
	if _overlay_page == Page.BANS:
		_render_bans()
	_maybe_prompt_season_reward()


func _status() -> RocoEdgeTypeLadderStatus:
	return _snapshot.status if _snapshot != null else null


func _render_main_page() -> void:
	var status := _status()
	if status == null:
		return
	($MainPage/SeasonValue as Label).text = "第%d赛季" % status.season
	($MainPage/WinValue as Label).text = str(status.wins)
	($MainPage/RateValue as Label).text = "%d%%" % int(status.win_rate_percent())
	($MainPage/MatchTimes as Label).text = "%d/%d" % [status.left_play_times, status.daily_play_limit]
	($MainPage/IntegralValue as Label).text = "%d/3" % int(status.proxy_shields())
	var energy := $MainPage/EnergyRing as TextureProgressBar
	var fill_percent := int(round(status.proxy_current_fill() * 100.0))
	energy.value = float(fill_percent)
	energy.tooltip_text = "  %d  " % fill_percent

	var top := status.max_rank
	($MainPage/TopValue as Label).text = (
		top.display_name() if top != null and status.grade == 0 else "未定级")
	_render_rank_visual(status)
	_render_pet_slots(status)
	_render_join_types(status)
	_render_recovery()


func _render_rank_visual(status: RocoEdgeTypeLadderStatus) -> void:
	var current := status.current_rank
	var icon := $MainPage/achieveIcon as TextureRect
	var stars_box := $MainPage/achieveStar as Control
	var overflow := $MainPage/StarOverflow as Control

	if status.grade != 0:
		_set_achieve_name("证明你的实力")
		_set_frame_texture(icon, _badges[0])
		stars_box.visible = false
		overflow.visible = false
		($MainPage/btnFind as TextureButton).visible = false
		($MainPage/btnStart as TextureButton).visible = true
		($MainPage/TopValue as Label).text = "未定级"
		return

	($MainPage/btnFind as TextureButton).visible = true
	($MainPage/btnStart as TextureButton).visible = false
	if current == null:
		push_warning("Series panel received a ranked status without a current rank")
		_set_achieve_name("证明你的实力")
		_set_frame_texture(icon, _badges[0])
		stars_box.visible = false
		overflow.visible = false
		return

	_set_achieve_name(current.display_name())
	_set_frame_texture(icon, _badges[int(current.badge_index())])
	stars_box.visible = current.show_stars()
	if current.show_star_overflow():
		overflow.visible = true
		($MainPage/StarOverflow/Count as Label).text = str(current.overflow_text())
	else:
		overflow.visible = false
	var visible_stars := int(current.visible_stars())
	var bright_stars := int(current.bright_stars())
	for index: int in range(4):
		var star := get_node(str("MainPage/achieveStar/star", index)) as TextureRect
		star.visible = index < visible_stars
		if star.visible:
			_set_frame_texture(star, _star_bright if index < bright_stars else _star_dim)


func _set_achieve_name(value: String) -> void:
	($MainPage/AchieveName002 as Label).text = value
	($MainPage/AchieveName001 as Label).text = value
	($MainPage/AchieveName as Label).text = value


func _render_pet_slots(status: RocoEdgeTypeLadderStatus) -> void:
	var spirits := status.spirits
	for index: int in range(PET_SLOTS):
		var slot := get_node(str("MainPage/PetList/PetSlot", index)) as Control
		slot.mouse_filter = Control.MOUSE_FILTER_STOP
		var icon := get_node(str("MainPage/PetList/PetSlot", index, "/Portrait/Icon")) as RocoEdgeOfficialRemoteImage
		var invalid := get_node(str("MainPage/PetList/PetSlot", index, "/Invalid")) as TextureRect
		var level := get_node(str("MainPage/PetList/PetSlot", index, "/Level")) as Label
		if index >= spirits.size():
			icon.visible = false
			icon.show_local(null)
			invalid.visible = false
			level.text = ""
			slot.tooltip_text = ""
			continue
		var spirit := spirits[index]
		icon.visible = true
		icon.load_spirit_icon(int(RocoEdgeResourceKey.spirit_visual_id(
			spirit.spirit_id, spirit.skin)))
		level.text = "lv.%d" % spirit.level
		invalid.visible = not spirit.eligible
		slot.tooltip_text = str(spirit.eligibility_reason)


func _render_join_types(status: RocoEdgeTypeLadderStatus) -> void:
	var attributes := status.allowed_attributes
	for index: int in range(3):
		var attr := get_node(str("MainPage/attr", index)) as TextureRect
		if index >= attributes.size():
			attr.visible = false
			attr.tooltip_text = ""
			continue
		var value := int(attributes[index])
		attr.visible = true
		_set_frame_texture(attr, _elements[clampi(value - 1, 0, _elements.size() - 1)])
		attr.tooltip_text = (
			PET_TYPE_NAMES[value - 1] if value >= 1 and value <= PET_TYPE_NAMES.size() else "")


func _render_recovery() -> void:
	var button := $MainPage/recoveryButton as TextureButton
	var vip := _live_is_vip()
	RocoEdgeOfficialTextureButton.set_disabled_state(button, not vip)
	button.tooltip_text = (
		"恢复所有宠物的HP和PP" if vip
		else "非VIP玩家无法一键恢复所有宠物的HP和PP")


func _live_is_vip() -> bool:
	# The port answers from the role detail or the pet session, whichever is
	# live; only a port with no source lets the shell's snapshot decide.
	var live: Variant = _port.account_vip() if _port != null else null
	return _account_vip if live == null else bool(live)


func _render_rank_page() -> void:
	if _snapshot == null or _snapshot.rank == null:
		return
	var rank_list := _snapshot.rank
	var users := rank_list.users
	var total := users.size()
	var pages := maxi(1, int(ceil(float(total) / float(RANK_ROWS))))
	_rank_page_idx = clampi(_rank_page_idx, 0, pages - 1)
	var start := _rank_page_idx * RANK_ROWS
	for row: int in range(RANK_ROWS):
		var node := get_node(str("RankPage/Row", row)) as Control
		var index := start + row
		if index >= total:
			node.visible = false
			continue
		node.visible = true
		var user := users[index]
		(node.get_node("Rank") as Label).text = str(user.rank_num)
		(node.get_node("Name") as Label).text = str(user.name)
		var score := user.score
		(node.get_node("Grade") as Label).text = (
			score.display_name() if score != null else "未定级")
		(node.get_node("Stars") as Label).text = str(score.star) if score != null else "0"
		(node.get_node("Wins") as Label).text = str(user.win_count)

	var self_row := $RankPage/SelfRow as Control
	var me := rank_list.my_info
	self_row.visible = me != null
	if me != null:
		(self_row.get_node("Rank") as Label).text = (
			"未上榜" if me.rank_num <= 0 or me.rank_num > 100 else str(me.rank_num))
		var self_name := str(me.name).strip_edges()
		if self_name.is_empty():
			self_name = _account_display_name if not _account_display_name.is_empty() else "我"
		(self_row.get_node("Name") as Label).text = self_name
		var score := me.score
		(self_row.get_node("Grade") as Label).text = (
			score.display_name() if score != null else "未定级")
		(self_row.get_node("Stars") as Label).text = str(score.star) if score != null else "0"
		(self_row.get_node("Wins") as Label).text = str(me.win_count)

	($RankPage/RankLabel as Label).text = "第   %d/%d   页" % [_rank_page_idx + 1, pages]
	RocoEdgeOfficialTextureButton.set_disabled_state(
		$RankPage/RankPrev as TextureButton, _rank_page_idx <= 0)
	RocoEdgeOfficialTextureButton.set_disabled_state(
		$RankPage/RankNext as TextureButton, _rank_page_idx >= pages - 1)
	_update_thumb($RankPage/RankTrack as TextureRect, $RankPage/RankThumb as TextureRect,
		_rank_page_idx, pages)


func _change_rank_page(delta: int) -> void:
	if _snapshot == null or _snapshot.rank == null:
		return
	var total := _snapshot.rank.users.size()
	var pages := maxi(1, int(ceil(float(total) / float(RANK_ROWS))))
	_rank_page_idx = clampi(_rank_page_idx + delta, 0, pages - 1)
	_render_rank_page()


func _render_record_page() -> void:
	var status := _status()
	if status == null:
		return
	var records := status.records
	var total := records.size()
	($RecordPage/noRecordFlg as TextureRect).visible = total == 0
	var pages := maxi(1, int(ceil(float(total) / float(RECORD_ROWS))))
	_record_page_idx = clampi(_record_page_idx, 0, pages - 1)
	var start := _record_page_idx * RECORD_ROWS
	for row: int in range(RECORD_ROWS):
		var node := get_node(str("RecordPage/Record", row)) as Control
		var index := start + row
		if index >= total:
			node.visible = false
			continue
		node.visible = true
		var record := records[index]
		var outcome := node.get_node("Outcome") as Label
		outcome.text = "胜" if record.won else "负"
		outcome.add_theme_color_override("font_color",
			Color(1, 0, 0, 1) if record.won else Color(0, 0.4, 0, 1))
		(node.get_node("Rounds") as Label).text = "%d回合" % record.round
		var copy_own := node.get_node("CopyOwn") as Button
		var copy_rival := node.get_node("CopyRival") as Button
		var replay := node.get_node("Replay") as Button
		copy_own.visible = record.my_spirit_ids.any(func(id: int) -> bool: return id > 0)
		copy_rival.visible = record.opponent_spirit_ids.any(func(id: int) -> bool: return id > 0)
		copy_own.disabled = _lineup_pending
		copy_rival.disabled = _lineup_pending
		copy_own.tooltip_text = "复制我方阵容"
		copy_rival.tooltip_text = "复制对方阵容"
		replay.visible = record.replay != null
		replay.disabled = record.replay == null
		replay.tooltip_text = "回放"
		for slot: int in range(PET_SLOTS):
			var own := node.get_node(str("Own", slot)) as TextureRect
			var own_icon := node.get_node(str("OwnIcon", slot)) as RocoEdgeOfficialRemoteImage
			var rival := node.get_node(str("Rival", slot)) as TextureRect
			var rival_icon := node.get_node(str("RivalIcon", slot)) as RocoEdgeOfficialRemoteImage
			if slot < record.my_spirit_ids.size():
				own.visible = true
				own_icon.visible = true
				own_icon.load_spirit_icon(int(record.my_spirit_ids[slot]))
			else:
				own.visible = false
				own_icon.visible = false
				own_icon.show_local(null)
			if slot < record.opponent_spirit_ids.size():
				rival.visible = true
				rival_icon.visible = true
				rival_icon.load_spirit_icon(int(record.opponent_spirit_ids[slot]))
			else:
				rival.visible = false
				rival_icon.visible = false
				rival_icon.show_local(null)

	($RecordPage/RecordLabel as Label).text = "第   %d/%d   页" % [_record_page_idx + 1, pages]
	RocoEdgeOfficialTextureButton.set_disabled_state(
		$RecordPage/RecordPrev as TextureButton, _record_page_idx <= 0)
	RocoEdgeOfficialTextureButton.set_disabled_state(
		$RecordPage/RecordNext as TextureButton, _record_page_idx >= pages - 1)
	_update_thumb($RecordPage/RecordTrack as TextureRect,
		$RecordPage/RecordThumb as TextureRect, _record_page_idx, pages)


func _record_at(row: int) -> RocoEdgeTypeLadderRecord:
	var status := _status()
	if status == null:
		return null
	var index := _record_page_idx * RECORD_ROWS + row
	return status.records[index] if index >= 0 and index < status.records.size() else null


func _copy_record_team(row: int, rival: bool) -> void:
	var record := _record_at(row)
	if record == null or _lineup_pending or _port == null:
		return
	var species: Array[int] = []
	for spirit_id: int in (record.opponent_spirit_ids if rival else record.my_spirit_ids):
		if spirit_id > 0:
			species.append(spirit_id)
	if species.is_empty():
		return
	var replay_id := str(record.replay.id) if record.replay != null else ""
	_pending_exchange = null
	_pending_lineup = LineupConfirmation.new(rival, replay_id, species)
	var side_label := "对方" if rival else "我方"
	var detail := "当前背包阵容将被替换。"
	if not replay_id.is_empty():
		detail = "将替换当前阵容，宠物、技能与装备按录像同步。"
	var alert := $ExchangeConfirmation as RocoEdgeOfficialCommonAlert
	alert.open_message("确认复制阵容", "确认复制%s阵容到当前背包吗？\n%s" % [side_label, detail], true)
	(alert.get_node("Okay") as BaseButton).grab_focus()


func _submit_record_team_copy(pending: LineupConfirmation) -> void:
	if _lineup_pending or _port == null:
		return
	var admitted := false
	if not pending.replay_id.is_empty():
		admitted = _port.apply_recording_lineup(pending.replay_id, pending.rival)
	else:
		admitted = _port.apply_spirit_lineup(pending.species)
	if admitted:
		_lineup_pending = true
		_render_record_page()
	else:
		alert_requested.emit("提示", "配队请求未能提交，请结束当前任务后重试")


func _replay_record(row: int) -> void:
	var record := _record_at(row)
	if record == null or record.replay == null:
		return
	var id := str(record.replay.id)
	close(true)
	recording_requested.emit(id)


func _on_lineup_finished(success: bool, message: String) -> void:
	if not _lineup_pending:
		return
	_lineup_pending = false
	_render_record_page()
	if success and _port != null:
		# A confirmed copy replaces the carried lineup, while the six slots and the match
		# gate are projected from the last type-ladder status. Re-read it so the window
		# stops showing the team from before the copy.
		_port.refresh()
	if not success:
		alert_requested.emit("阵容未完成", message)
	elif not message.is_empty():
		alert_requested.emit("提示", message)


func _on_lineup_failed(message: String) -> void:
	if not _lineup_pending:
		return
	_on_lineup_finished(false, message)


func _change_record_page(delta: int) -> void:
	var status := _status()
	if status == null:
		return
	var pages := maxi(1, int(ceil(float(status.records.size()) / float(RECORD_ROWS))))
	_record_page_idx = clampi(_record_page_idx + delta, 0, pages - 1)
	if _pending_lineup != null:
		_pending_lineup = null
		($ExchangeConfirmation as RocoEdgeOfficialCommonAlert).close()
	_render_record_page()


func _rank_page_count() -> int:
	if _snapshot == null or _snapshot.rank == null:
		return 1
	return maxi(1, int(ceil(float(_snapshot.rank.users.size()) / float(RANK_ROWS))))


func _record_page_count() -> int:
	var status := _status()
	if status == null:
		return 1
	return maxi(1, int(ceil(float(status.records.size()) / float(RECORD_ROWS))))


func _on_rank_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_WHEEL_UP:
			_change_rank_page(-1)
			accept_event()
		elif button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_change_rank_page(1)
			accept_event()


func _on_record_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_WHEEL_UP:
			_change_record_page(-1)
			accept_event()
		elif button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_change_record_page(1)
			accept_event()


func _on_rank_pager_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT:
			_rank_dragging = button.pressed
			if button.pressed:
				_set_rank_page_from_pointer()
			accept_event()
	elif event is InputEventMouseMotion and _rank_dragging:
		if not _rank_drag_queued:
			_rank_drag_queued = true
			call_deferred("_flush_rank_drag")
		accept_event()


func _on_record_pager_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT:
			_record_dragging = button.pressed
			if button.pressed:
				_set_record_page_from_pointer()
			accept_event()
	elif event is InputEventMouseMotion and _record_dragging:
		if not _record_drag_queued:
			_record_drag_queued = true
			call_deferred("_flush_record_drag")
		accept_event()


func _flush_rank_drag() -> void:
	_rank_drag_queued = false
	if _rank_dragging and is_inside_tree() and visible:
		_set_rank_page_from_pointer()


func _flush_record_drag() -> void:
	_record_drag_queued = false
	if _record_dragging and is_inside_tree() and visible:
		_set_record_page_from_pointer()


func _set_rank_page_from_pointer() -> void:
	var pages := _rank_page_count()
	if pages <= 1:
		return
	var track := $RankPage/RankTrack as TextureRect
	var thumb := $RankPage/RankThumb as TextureRect
	var span := maxf(1.0, track.size.x - thumb.size.x)
	var ratio := clampf((track.get_local_mouse_position().x - thumb.size.x * 0.5) / span, 0.0, 1.0)
	var page := roundi(ratio * float(pages - 1))
	if page != _rank_page_idx:
		_rank_page_idx = page
		_render_rank_page()


func _set_record_page_from_pointer() -> void:
	var pages := _record_page_count()
	if pages <= 1:
		return
	var track := $RecordPage/RecordTrack as TextureRect
	var thumb := $RecordPage/RecordThumb as TextureRect
	var span := maxf(1.0, track.size.x - thumb.size.x)
	var ratio := clampf((track.get_local_mouse_position().x - thumb.size.x * 0.5) / span, 0.0, 1.0)
	var page := roundi(ratio * float(pages - 1))
	if page != _record_page_idx:
		_record_page_idx = page
		_render_record_page()


func _update_thumb(track: TextureRect, thumb: TextureRect, page: int, pages: int) -> void:
	var start := track.position.x - thumb.size.x / 2.0
	var end := track.position.x + track.size.x - thumb.size.x / 2.0
	var ratio := 0.0 if pages <= 1 else float(page) / float(pages - 1)
	thumb.position.x = lerp(start, end, ratio)


func _switch_exchange_tab(tab: int) -> void:
	_exchange_tab = tab
	_exchange_page_idx = 0
	_exchange_type_page = 0
	_exchange_pet_type = 0
	_selected_offer = null
	_render_exchange_shop()


func _on_type_pressed(slot: int) -> void:
	var index := _exchange_type_page + slot
	if index >= TYPE_COUNT:
		return
	_exchange_pet_type = index
	_exchange_page_idx = 0
	_selected_offer = null
	_render_exchange_shop()


func _change_type_page(delta: int) -> void:
	_exchange_type_page = clampi(_exchange_type_page + delta, 0, TYPE_PAGES - 1)
	_render_exchange_shop()


func _pet_attribute(spirit_id: int) -> int:
	if _port == null:
		return -1
	var definition: RocoEdgePetDefinition = _port.pet_definition(spirit_id)
	if definition == null:
		return -1
	if int(definition.status()) != RocoEdgePetDefinition.FOUND:
		push_warning("series exchange: pet %d definition unavailable for attribute filter" % spirit_id)
		return -1
	var raw_features: Variant = definition.features()
	if not (raw_features is PackedInt32Array):
		push_warning("series exchange: pet %d definition has no feature list" % spirit_id)
		return -1
	var features: PackedInt32Array = raw_features
	return features[0] if features.size() > 0 else -1


func _rebuild_offers() -> void:
	_filtered_offers.clear()
	if _exchange_shop == null:
		return
	if _exchange_tab == 0:
		var spirits := _exchange_shop.spirits
		for index: int in range(spirits.size()):
			var offer := spirits[index]
			if _exchange_pet_type != 0 and _pet_attribute(int(offer.id)) != _exchange_pet_type:
				continue
			_filtered_offers.append(ExchangeEntry.new(
				0, index, int(offer.cost), bool(offer.exchanged), int(offer.id), 0))
	else:
		var equipment := _exchange_shop.equipment
		for index: int in range(equipment.size()):
			var offer := equipment[index]
			if _exchange_pet_type != 0 and int(offer.attribute) != _exchange_pet_type:
				continue
			_filtered_offers.append(ExchangeEntry.new(
				1, index, int(offer.cost), bool(offer.exchanged), 0, int(offer.id)))


func _render_exchange_shop() -> void:
	if _exchange_shop == null:
		return
	($ExchangePage/MarkValue as Label).text = str(_exchange_shop.mark_balance)
	($ExchangePage/TabSelected0 as TextureRect).visible = _exchange_tab == 0
	($ExchangePage/TabSelected1 as TextureRect).visible = _exchange_tab == 1

	for slot: int in range(TYPE_SLOTS):
		var button := get_node(str("ExchangePage/PetTypes/Type", slot)) as TextureButton
		var index := _exchange_type_page + slot
		button.visible = index < TYPE_COUNT
		if not button.visible:
			continue
		var selected := button.get_node("ButtonContent/Selected") as TextureRect
		selected.visible = index == _exchange_pet_type
		var icon := button.get_node("ButtonContent/Icon") as TextureRect
		if index == 0:
			_set_frame_texture(icon, _all_types)
			button.tooltip_text = "全部"
		else:
			_set_frame_texture(icon, _elements[clampi(index - 1, 0, _elements.size() - 1)])
			button.tooltip_text = (
				PET_TYPE_NAMES[index - 1] if index <= PET_TYPE_NAMES.size() else "")
	RocoEdgeOfficialTextureButton.set_disabled_state(
		$ExchangePage/btnTopLeft as TextureButton, _exchange_type_page <= 0)
	RocoEdgeOfficialTextureButton.set_disabled_state(
		$ExchangePage/btnTopRight as TextureButton, _exchange_type_page >= TYPE_PAGES - 1)

	_rebuild_offers()
	var total := _filtered_offers.size()
	var pages := maxi(1, int(ceil(float(total) / float(OFFER_SLOTS))))
	_exchange_page_idx = clampi(_exchange_page_idx, 0, pages - 1)
	var start := _exchange_page_idx * OFFER_SLOTS
	for slot: int in range(OFFER_SLOTS):
		var button := get_node(str("ExchangePage/Offer", slot)) as TextureButton
		var index := start + slot
		if index >= total:
			button.visible = false
			continue
		button.visible = true
		var entry := _filtered_offers[index]
		var content := button.get_node("ButtonContent")
		var name_label := content.get_node("Name") as Label
		var price_label := content.get_node("Price") as Label
		var selected_frame := content.get_node("SelectedFrame") as TextureRect
		var sold_out := content.get_node("SoldOut") as TextureRect
		var icon := content.get_node("Portrait/Icon") as RocoEdgeOfficialRemoteImage
		name_label.text = (
			_pet_name(entry.spirit_id) if entry.kind == 0
			else _item_name(entry.equipment_id))
		price_label.text = "所需印记：%d" % entry.cost
		selected_frame.visible = (
			_selected_offer != null
			and _selected_offer.kind == entry.kind
			and _selected_offer.category_index == entry.category_index)
		sold_out.visible = entry.exchanged
		if entry.kind == 0:
			icon.load_spirit_icon(entry.spirit_id)
		else:
			icon.load_item_icon(entry.equipment_id)

	($ExchangePage/ExchangeLabel as Label).text = (
		"第   %d/%d   页" % [_exchange_page_idx + 1, pages])
	RocoEdgeOfficialTextureButton.set_disabled_state(
		$ExchangePage/ExchangePrev as TextureButton, _exchange_page_idx <= 0)
	RocoEdgeOfficialTextureButton.set_disabled_state(
		$ExchangePage/ExchangeNext as TextureButton, _exchange_page_idx >= pages - 1)
	_update_thumb($ExchangePage/ExchangeTrack as TextureRect,
		$ExchangePage/ExchangeThumb as TextureRect, _exchange_page_idx, pages)


func _on_offer_pressed(slot: int) -> void:
	var index := _exchange_page_idx * OFFER_SLOTS + slot
	if index >= _filtered_offers.size():
		return
	var entry := _filtered_offers[index]
	if entry.exchanged:
		return
	_selected_offer = entry
	var start := _exchange_page_idx * OFFER_SLOTS
	var total := _filtered_offers.size()
	for i: int in range(OFFER_SLOTS):
		var offer_index := start + i
		if offer_index >= total:
			continue
		var candidate := _filtered_offers[offer_index]
		var selected_frame := get_node(str("ExchangePage/Offer", i, "/ButtonContent/SelectedFrame")) as TextureRect
		selected_frame.visible = (
			candidate.kind == entry.kind
			and candidate.category_index == entry.category_index)


func _on_exchange_pressed() -> void:
	if _selected_offer == null:
		alert_requested.emit("提示", "请选择要兑换的宠物" if _exchange_tab == 0 else "请选择要兑换的装备")
		return
	if _port == null:
		return
	_pending_lineup = null
	_pending_exchange = _selected_offer
	var target_name := (
		_pet_name(_selected_offer.spirit_id) if _selected_offer.kind == 0
		else _item_name(_selected_offer.equipment_id)
	)
	var alert := $ExchangeConfirmation as RocoEdgeOfficialCommonAlert
	alert.open_message("提示", "确定消耗 %d 个魔法师印记兑换 %s 吗？" % [
		_selected_offer.cost, target_name], true)


func _on_exchange_confirmed() -> void:
	if _pending_lineup != null:
		var pending := _pending_lineup
		_pending_lineup = null
		_submit_record_team_copy(pending)
		return
	if _port == null or _pending_exchange == null:
		return
	var exchange := _pending_exchange
	_pending_exchange = null
	if not _port.exchange_item(exchange.kind, exchange.category_index):
		alert_requested.emit("提示", "兑换请求未能提交，请稍后重试。")


func _on_exchange_cancelled() -> void:
	_pending_exchange = null
	_pending_lineup = null


func _on_score_exchange_pressed() -> void:
	if _port != null and not _port.query_score_exchange():
		alert_requested.emit("提示", "积分兑换查询未能提交，请稍后重试。")


func _on_score_exchange_confirmed() -> void:
	var preview := _score_preview
	_score_preview = null
	if _port != null and preview != null:
		if not _port.exchange_score(preview.medal_count, preview.mark_balance):
			alert_requested.emit("提示", "积分兑换请求未能提交，请稍后重试。")


func _change_exchange_page(delta: int) -> void:
	var pages := maxi(1, int(ceil(float(_filtered_offers.size()) / float(OFFER_SLOTS))))
	_exchange_page_idx = clampi(_exchange_page_idx + delta, 0, pages - 1)
	_render_exchange_shop()


func _pet_name(spirit_id: int) -> String:
	if _catalog != null:
		return _catalog.pet_name(spirit_id)
	if _port != null:
		var definition: RocoEdgePetDefinition = _port.pet_definition(spirit_id)
		if definition != null and int(definition.status()) == RocoEdgePetDefinition.FOUND:
			var raw_name: Variant = definition.name()
			if raw_name is String and not str(raw_name).is_empty():
				return str(raw_name)
	push_warning("series exchange: missing pet name for %d" % spirit_id)
	return "未知宠物"


func _item_name(item_id: int) -> String:
	if _catalog != null:
		var item := _catalog.item(item_id)
		if item.found:
			return item.name
		return item.error_message if not item.error_message.is_empty() else "未知道具"
	if _port != null:
		var definition: RocoEdgeItemDefinition = _port.item_definition(item_id)
		if definition != null:
			var display := str(definition.name())
			if not display.is_empty():
				return display
	push_warning("series exchange: missing item name for %d" % item_id)
	return "未知道具"


func _render_bans() -> void:
	var status := _status()
	if status == null:
		return
	var by_attr: Dictionary[int, PackedStringArray] = {}
	for spirit_id: int in status.banned_spirit_ids:
		var attr := _pet_attribute(spirit_id)
		var bucket: PackedStringArray = by_attr.get(attr, PackedStringArray())
		bucket.append(_pet_name(spirit_id))
		by_attr[attr] = bucket
	var lines: Array[String] = []
	for attribute: int in status.allowed_attributes:
		var names: PackedStringArray = by_attr.get(attribute, PackedStringArray())
		var type_name := (
			PET_TYPE_NAMES[attribute - 1]
			if attribute >= 1 and attribute <= PET_TYPE_NAMES.size() else "其他系别")
		lines.append("%s：%s" % [type_name, "、".join(names) if not names.is_empty() else "无"])
	var text := "\n".join(lines) if not lines.is_empty() else "无"
	($BansPage/txtDes as RichTextLabel).text = text


func _maybe_prompt_season_reward() -> void:
	if _season_preview_pending:
		_present_pending_season_reward()
		return
	if _season_prompted or _season_query_pending or _port == null or not visible:
		return
	var status := _status()
	if status == null or not status.season_reward_available:
		return
	if _overlay_page != -1 or _base_page != Page.MAIN:
		return
	# Ask for the typed `cmd=1` preview first. The popup is opened from its
	# reply, so an unavailable or failed preview never shows empty reward cells.
	# The in-flight state is recorded before dispatch so even a synchronous
	# adapter reply is recognised as the answer to this request.
	_season_prompted = true
	_season_query_pending = true
	if not _port.query_season_reward():
		_season_prompted = false
		_season_query_pending = false


func _render_season_reward() -> void:
	var status := _status()
	if status == null or _snapshot == null or not _snapshot.season_rewards_ready:
		return
	var current := status.current_rank
	var top := status.max_rank
	($SeasonRewardPage/CurrentValue as Label).text = (
		current.display_name() if current != null else "未定级")
	($SeasonRewardPage/TopValue as Label).text = (
		top.display_name() if top != null else "未定级")
	var rewards: Array[RocoEdgeTypeLadderRewardItem] = _snapshot.season_rewards
	for index: int in range(REWARD_SLOTS):
		var slot := get_node(str("SeasonRewardPage/Reward", index)) as Control
		if index >= rewards.size():
			slot.visible = false
			(slot.get_node("Icon") as RocoEdgeOfficialRemoteImage).show_local(null)
			continue
		slot.visible = true
		var reward: RocoEdgeTypeLadderRewardItem = rewards[index]
		(slot.get_node("Count") as Label).text = "x%d" % reward.count
		_load_reward_icon(slot.get_node("Icon") as RocoEdgeOfficialRemoteImage, reward)


func _load_reward_icon(icon: RocoEdgeOfficialRemoteImage, reward: RocoEdgeTypeLadderRewardItem) -> void:
	match int(reward.kind):
		RocoEdgeTypeLadderRewardKind.SPIRIT:
			icon.load_spirit_icon(int(reward.reward_id))
		RocoEdgeTypeLadderRewardKind.FURNITURE:
			icon.load_furniture_icon(int(reward.reward_id))
		RocoEdgeTypeLadderRewardKind.SPIRIT_EQUIPMENT:
			icon.load_equipment_icon_from_server_id(int(reward.reward_id))
		RocoEdgeTypeLadderRewardKind.ITEM, RocoEdgeTypeLadderRewardKind.TIMED_DRESS:
			icon.load_item_icon(int(reward.reward_id))
		RocoEdgeTypeLadderRewardKind.MONEY, RocoEdgeTypeLadderRewardKind.ASSIGNABLE_EXP:
			icon.show_local(null)
		RocoEdgeTypeLadderRewardKind.UNMAPPED:
			push_warning(
				"Series reward kind is unmapped; hiding icon for reward %d"
				% int(reward.reward_id))
			icon.show_local(null)
		_:
			push_warning("Series reward kind is unknown: %d" % int(reward.kind))
			icon.show_local(null)


func _on_claim_season_reward_pressed() -> void:
	if _port == null:
		return
	var alert := $SeasonRewardConfirmation as RocoEdgeOfficialCommonAlert
	alert.open_message("提示", "结算奖励将下发邮箱，请注意预留邮箱空间，确认领取结算奖励吗？", true)


func _on_claim_season_reward_confirmed() -> void:
	if _port == null or _season_claim_pending:
		return
	_season_claim_pending = true
	if not _port.claim_season_reward():
		_season_claim_pending = false
		alert_requested.emit("提示", "领取结算奖励请求未能提交，请稍后重试。")


func _render_battle_result(result: RocoEdgeTypeLadderBattleResult) -> void:
	if result == null:
		return
	var settlement := result.settlement()
	if settlement == null:
		return
	_set_frame_texture($ResultPage/ResultTxt as TextureRect, _result_titles[int(settlement.title_frame_index)])
	($ResultPage/ResultFace as TextureRect).visible = settlement.face_visible
	if settlement.face_visible:
		_set_frame_texture($ResultPage/ResultFace as TextureRect, _result_faces[int(settlement.face_frame_index)])
	($ResultPage/ScoreValue as Label).text = str(settlement.score_text)
	if settlement.has_magic_mark:
		alert_requested.emit("提示", str(settlement.magic_mark_text))

	_clear_result_variants()
	var old_rank := result.old_rank
	var new_rank := result.new_rank
	match int(settlement.kind):
		RocoEdgeTypeLadderSettlementKind.GRADING:
			($ResultPage/GradingResult as Control).visible = true
			_render_result_card("Grading", new_rank)
		RocoEdgeTypeLadderSettlementKind.SHIELD:
			($ResultPage/ShieldResult as Control).visible = true
			_render_result_card("Shield", old_rank)
			($ResultPage/ShieldResult/ShieldDes as Label).text = str(settlement.shield_description)
		RocoEdgeTypeLadderSettlementKind.PROTECT:
			($ResultPage/ProtectResult as Control).visible = true
			_render_result_card("Protect", old_rank)
		RocoEdgeTypeLadderSettlementKind.VICTORY, RocoEdgeTypeLadderSettlementKind.DEFEAT:
			($ResultPage/NormalResult as Control).visible = true
			_render_result_card("NormalLeft", old_rank)
			_render_result_card("NormalRight", new_rank)
			($ResultPage/NormalResult/Message as Label).text = str(settlement.message)
		_:
			push_warning("Series settlement kind is unknown: %d" % int(settlement.kind))


func _clear_result_variants() -> void:
	($ResultPage/NormalResult as Control).visible = false
	($ResultPage/ProtectResult as Control).visible = false
	($ResultPage/ShieldResult as Control).visible = false
	($ResultPage/GradingResult as Control).visible = false


func _render_result_card(prefix: String, rank: RocoEdgeTypeLadderRank) -> void:
	if rank == null:
		return
	var parent := "ResultPage"
	var card := prefix
	if prefix == "NormalLeft" or prefix == "NormalRight":
		parent = "ResultPage/NormalResult"
	elif prefix == "Grading":
		parent = "ResultPage/GradingResult"
		card = "GradingLeft"
	elif prefix == "Shield":
		parent = "ResultPage/ShieldResult"
		card = "ShieldLeft"
	elif prefix == "Protect":
		parent = "ResultPage/ProtectResult"
		card = "ProtectLeft"
	var icon := get_node(str(parent, "/", card, "Icon")) as TextureRect
	_set_frame_texture(icon, _badges[int(rank.badge_index())])
	var name_label := get_node(str(parent, "/", card, "Name")) as Label
	name_label.text = rank.tier_name()
	var small := get_node_or_null(str(parent, "/", card, "Small")) as Label
	if small != null:
		small.text = rank.small_rank_text()
	var stars_parent := str(parent, "/", card, "Stars")
	var stars_box := get_node(stars_parent) as Control
	var overflow := get_node_or_null(str(parent, "/", card, "Overflow")) as Control
	stars_box.visible = rank.show_stars()
	if rank.show_star_overflow():
		if overflow != null:
			overflow.visible = true
			(overflow.get_node("Count") as Label).text = str(rank.overflow_text())
	else:
		if overflow != null:
			overflow.visible = false
	var visible_stars := int(rank.visible_stars())
	var bright_stars := int(rank.bright_stars())
	for index: int in range(4):
		var star := get_node(str(stars_parent, "/Star", index)) as TextureRect
		star.visible = index < visible_stars
		_set_frame_texture(star, _star_bright if index < bright_stars else _star_dim)


func _finish_result() -> void:
	if _port != null:
		# The result was already drained when it was presented. Closing the
		# page only re-reads the personal status so the main badge/name use
		# the rank carried by that result.
		_port.refresh()
	_battle_result = null
	_overlay_page = -1
	_base_page = Page.MAIN
	_update_view_visibility()
