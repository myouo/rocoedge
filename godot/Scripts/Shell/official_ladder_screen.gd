extends RocoEdgeOfficialShellScreen
class_name RocoEdgeOfficialLadderScreen

## The ladder page: the season record, rank badge, team-cost meter and the six authored
## lineup slots. The team cards are this scene's own nodes, so their record type lives here.

const MIN_LADDER_LEVEL := 100
const LEVEL_INVALID_COLOR := Color(1.0, 0.0, 0.0, 1.0)
const WORDS_UNDER_LEVEL := "需要六只100级以上宠物方可参与！"
const WORDS_SPIRIT_BAN := "禁用的宠物不能上阵！"
const WORDS_SPIRIT_REPEAT := "相同的宠物不能一起上阵！"

class TeamCard:
	var node: Control
	var icon: RocoEdgeOfficialRemoteImage
	var invalid: TextureRect
	var cost: Label
	var cost_badge: Control
	var level: Label
	var level_normal_color: Color

	func _init(
		card_node: Control,
		card_icon: RocoEdgeOfficialRemoteImage,
		card_invalid: TextureRect,
		card_cost: Label,
		card_cost_badge: Control,
		card_level: Label,
		card_level_normal_color: Color
	) -> void:
		node = card_node
		icon = card_icon
		invalid = card_invalid
		cost = card_cost
		cost_badge = card_cost_badge
		level = card_level
		level_normal_color = card_level_normal_color

	static func from_root(root: Control) -> TeamCard:
		var card_level := root.get_node("TeamLevel") as Label
		return TeamCard.new(
			root,
			root.get_node("TeamPetIcon") as RocoEdgeOfficialRemoteImage,
			root.get_node("TeamInvalid") as TextureRect,
			root.get_node("TeamCost") as Label,
			root.get_node("TeamCostBadge"),
			card_level,
			card_level.get_theme_color("font_color")
		)

var _rank_icon: TextureRect
var _rank_frames: Array[Texture2D] = []
var _rank_title: Label
var _rank_playback: AnimationPlayer
var _cost_text: Label
var _blue_progress: TextureRect
var _red_progress: TextureRect
var _blue_fill: TextureRect
var _red_fill: TextureRect
var _team_cards: Array[TeamCard] = []


func _page_key() -> String:
	return "Ladder"


func _shows_status() -> bool:
	return true


func _bind_page() -> void:
	_rank_title = $LadderRankTitle
	_rank_playback = $RankPlayback
	_blue_fill = $LadderBlueFill
	_red_fill = $LadderRedFill
	for node in find_children("*", "Control", true, false):
		match int(node.get_meta("ladder_source_index", -1)):
			29:
				_rank_icon = node
				for frame: Texture2D in node.get_meta("rank_frames", []): _rank_frames.append(frame)
			7: _red_progress = node
			8: _blue_progress = node
			43: _cost_text = node
	for index in range(6):
		var root := get_node("LadderTeam%d" % index) as Control
		_team_cards.append(TeamCard.from_root(root))


func _bind_page_assets(runtime_host: Variant) -> void:
	for card: TeamCard in _team_cards:
		if card.icon != null:
			card.icon.bind(runtime_host)


func _apply_page(snapshot: RocoEdgeOfficialShellSnapshot) -> void:
	_render_ladder(snapshot)


func _render_ladder(snapshot: RocoEdgeOfficialShellSnapshot) -> void:
	var ladder := snapshot.ladder.status
	_set_label("CountCaption", "当前赛季：")
	_set_label("ScoreCaption", "赛季胜点：")
	_set_label("WinsCaption", "赛季胜场：")
	_set_label("RemainingCaption", "今日次数：")
	_set_label("Battles", str(ladder.season) if ladder != null else "—")
	_set_label("Score", str(ladder.score) if ladder != null else "—")
	_set_label("Wins", "%d/%d" % [ladder.wins, ladder.battles] if ladder != null else "—")
	_set_label("Remaining", "%d/%d" % [ladder.remaining, RocoEdgeLadderStatus.DAILY_PLAY_LIMIT] if ladder != null else "—")
	if ladder == null:
		return
	_status.position = Vector2(460, 860)
	_status.size = Vector2(700, 30)
	_status.visible = snapshot.ladder.phase != RocoEdgeLadderPhase.READY
	var rank := int(ladder.rank)
	if _rank_title != null:
		RocoEdgeOfficialLadderLabel.assign(_rank_title, str(RocoEdgeLadderStatus.rank_name(rank)) if rank > 0 else str(_rank_title.get_meta("unranked_text")))
	if _rank_icon != null and not _rank_frames.is_empty():
		_rank_icon.visible = true
		_rank_playback.play("Rank%d" % clampi((maxi(rank, 1) - 1) / 5, 0, _rank_frames.size() - 1))
		_rank_playback.seek(0, true)
		_rank_playback.pause()
	var team: Array[RocoEdgeLadderSpirit] = ladder.lineup
	var spirit_counts: Dictionary[int, int] = {}
	for index in range(mini(_team_cards.size(), team.size())):
		var entry: RocoEdgeLadderSpirit = team[index]
		if entry != null and int(entry.spirit_id) > 0:
			var entry_id := int(entry.spirit_id)
			spirit_counts[entry_id] = int(spirit_counts.get(entry_id, 0)) + 1
	# The slots the scene authors are what the total is counted over; which of the entries in
	# them cost anything is the host's rule.
	var total_cost := int(ladder.team_cost(_team_cards.size()))
	for index in range(_team_cards.size()):
		var card: TeamCard = _team_cards[index]
		var pet: RocoEdgeLadderSpirit = team[index] if index < team.size() else null
		var occupied := pet != null and int(pet.spirit_id) > 0
		card.node.visible = true
		card.icon.visible = occupied
		card.cost.visible = occupied
		card.cost_badge.visible = occupied
		card.level.visible = occupied
		if not occupied:
			card.icon.show_local(null)
			card.invalid.visible = false
			card.node.tooltip_text = ""
			card.cost.text = ""
			card.level.text = ""
			card.level.add_theme_color_override("font_color", card.level_normal_color)
			continue
		var spirit_id := int(pet.spirit_id)
		var level := int(pet.level)
		var cost := int(pet.cost)
		RocoEdgeOfficialLadderLabel.assign(card.cost, str(cost))
		RocoEdgeOfficialLadderLabel.assign(card.level, "lv.%d" % level)
		card.icon.load_key(RocoEdgeResourceKey.spirit_icon(RocoEdgeResourceKey.spirit_visual_id(spirit_id, int(pet.skin_id))))
		# Official SpiritItem.data + CtlList02.updateView priority:
		# under-level (< 100, red level text) -> weekly banned -> repeated in lineup.
		if level < MIN_LADDER_LEVEL:
			card.invalid.visible = true
			card.node.tooltip_text = WORDS_UNDER_LEVEL
			card.level.add_theme_color_override("font_color", LEVEL_INVALID_COLOR)
		elif ladder.banned_spirit_ids.has(spirit_id):
			card.invalid.visible = true
			card.node.tooltip_text = WORDS_SPIRIT_BAN
			card.level.add_theme_color_override("font_color", card.level_normal_color)
		elif int(spirit_counts.get(spirit_id, 0)) > 1:
			card.invalid.visible = true
			card.node.tooltip_text = WORDS_SPIRIT_REPEAT
			card.level.add_theme_color_override("font_color", card.level_normal_color)
		else:
			card.invalid.visible = false
			card.node.tooltip_text = ""
			card.level.add_theme_color_override("font_color", card.level_normal_color)
	var ceiling := float(RocoEdgeLadderStatus.MAX_TEAM_COST)
	if _cost_text != null:
		RocoEdgeOfficialLadderLabel.assign(_cost_text, "%d/%d" % [total_cost, RocoEdgeLadderStatus.MAX_TEAM_COST])
	var overflow := float(total_cost) > ceiling
	if _blue_progress != null:
		_blue_progress.visible = not overflow
	if _red_progress != null:
		_red_progress.visible = overflow
	if _blue_fill != null:
		_blue_fill.visible = not overflow
		_blue_fill.size.x = 813.0 * minf(float(total_cost), ceiling) / ceiling
	if _red_fill != null:
		_red_fill.visible = overflow
		_red_fill.size.x = 813
