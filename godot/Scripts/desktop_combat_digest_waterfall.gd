extends RefCounted
class_name RocoEdgeDesktopCombatDigestWaterfall

## The digest's full-information mode: a vertical waterfall of authored round
## blocks. The digest view decides when this mode is presented; this role owns
## the scene-bound blocks, the height ledger and the scroll window. It never
## creates a node and never decides the panel's visibility.

const CombatLogDigest = preload("res://Scripts/combat_log_digest.gd")
## Authored full-info waterfall capacity: adjacent rounds and item slots per
## round. The scene owns this capacity; overflow is reported, never wrapped.
const DIGEST_ROUNDS := 8
const DIGEST_ITEMS := 8
## Rows are pooled on first use; authoring all of them per round kept thousands
## of nodes alive from startup even with no battle in the digest.
const DIGEST_ITEM_SCENE := preload("res://Scenes/DesktopDigestItem.tscn")


## One scene-authored transcript slot. It owns a rounded bubble instance and a
## centered banner; this binding only projects typed digest facts into their
## text, textures, colors and visibility. It never creates, mounts or reorders a
## frontend node.
class DigestItemBinding extends RefCounted:
	var slot: VBoxContainer
	var bubble: HBoxContainer
	var panel: PanelContainer
	var mine_header: HBoxContainer
	var rival_header: HBoxContainer
	var mine_avatar: TextureRect
	var mine_prefix: Label
	var mine_name: Label
	var mine_arrow: Label
	var mine_target_avatar: TextureRect
	var mine_target_name: Label
	var rival_avatar: TextureRect
	var rival_prefix: Label
	var rival_name: Label
	var rival_arrow: Label
	var rival_target_avatar: TextureRect
	var rival_target_name: Label
	var skill: Label
	var miss: Label
	var consequences: RichTextLabel
	var banner: PanelContainer
	var banner_icon: TextureRect
	var banner_label: Label

	func _init(value_slot: VBoxContainer) -> void:
		slot = value_slot
		bubble = slot.get_node("Bubble") as HBoxContainer
		panel = bubble.get_node("Panel") as PanelContainer
		mine_header = bubble.get_node("Panel/Content/MineHeader") as HBoxContainer
		mine_avatar = bubble.get_node("Panel/Content/MineHeader/AvatarFrame/Avatar") as TextureRect
		mine_prefix = bubble.get_node("Panel/Content/MineHeader/Prefix") as Label
		mine_name = bubble.get_node("Panel/Content/MineHeader/Name") as Label
		mine_arrow = bubble.get_node("Panel/Content/MineHeader/Arrow") as Label
		mine_target_avatar = bubble.get_node("Panel/Content/MineHeader/TargetAvatarFrame/TargetAvatar") as TextureRect
		mine_target_name = bubble.get_node("Panel/Content/MineHeader/TargetName") as Label
		rival_header = bubble.get_node("Panel/Content/RivalHeader") as HBoxContainer
		rival_avatar = bubble.get_node("Panel/Content/RivalHeader/AvatarFrame/Avatar") as TextureRect
		rival_prefix = bubble.get_node("Panel/Content/RivalHeader/Prefix") as Label
		rival_name = bubble.get_node("Panel/Content/RivalHeader/Name") as Label
		rival_arrow = bubble.get_node("Panel/Content/RivalHeader/Arrow") as Label
		rival_target_avatar = bubble.get_node("Panel/Content/RivalHeader/TargetAvatarFrame/TargetAvatar") as TextureRect
		rival_target_name = bubble.get_node("Panel/Content/RivalHeader/TargetName") as Label
		skill = bubble.get_node("Panel/Content/SkillRow/Skill") as Label
		miss = bubble.get_node("Panel/Content/SkillRow/Miss") as Label
		consequences = bubble.get_node("Panel/Content/Consequences") as RichTextLabel
		banner = slot.get_node("Banner") as PanelContainer
		banner_icon = banner.get_node("Content/Icon") as TextureRect
		banner_label = banner.get_node("Content/Label") as Label

	func clear() -> void:
		slot.visible = false
		bubble.visible = false
		banner.visible = false
		consequences.text = ""
		skill.text = ""
		banner_label.text = ""
		banner_icon.texture = null
		mine_avatar.texture = null
		mine_target_avatar.texture = null
		rival_avatar.texture = null
		rival_target_avatar.texture = null

	func show_card(
		card: RocoEdgeCombatLogDigest.FullActionCard,
		palette: RocoEdgeCombatLogDigest.Palette,
		pet_icons: Dictionary[String, String]
	) -> void:
		slot.visible = true
		bubble.visible = true
		banner.visible = false
		var mine := card.side_kind == RocoEdgeCombatReadSideKind.MY
		bubble.alignment = BoxContainer.ALIGNMENT_BEGIN if mine else BoxContainer.ALIGNMENT_END
		panel.theme_type_variation = &"DigestBubbleMine" if mine else &"DigestBubbleRival"
		var actor_color := Color(RocoEdgeCombatLogDigest.side_color(card.side_kind, palette))
		var target_color := Color(RocoEdgeCombatLogDigest.side_color(card.target_side, palette))
		mine_arrow.add_theme_color_override("font_color", Color(palette.line))
		rival_arrow.add_theme_color_override("font_color", Color(palette.line))
		if mine:
			mine_header.visible = true
			rival_header.visible = false
			_bind_header(mine_avatar, mine_prefix, mine_name, mine_arrow,
				mine_target_avatar, mine_target_name, card, actor_color, target_color, pet_icons)
		else:
			mine_header.visible = false
			rival_header.visible = true
			_bind_header(rival_avatar, rival_prefix, rival_name, rival_arrow,
				rival_target_avatar, rival_target_name, card, actor_color, target_color, pet_icons)
		skill.text = "释放技能「%s」" % card.skill_name
		skill.add_theme_color_override("font_color", actor_color)
		skill.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if mine else HORIZONTAL_ALIGNMENT_RIGHT
		miss.visible = card.missed
		miss.add_theme_color_override("font_color", Color(palette.settlement))
		var text := RocoEdgeCombatLogDigest.build_consequence_text(card, palette, mine)
		consequences.visible = not text.is_empty()
		consequences.text = text

	func show_banner(
		value: RocoEdgeCombatLogDigest.FullBanner,
		palette: RocoEdgeCombatLogDigest.Palette
	) -> void:
		slot.visible = true
		bubble.visible = false
		banner.visible = true
		banner_label.text = value.plain_text()
		banner_label.add_theme_color_override("font_color", Color(RocoEdgeCombatLogDigest.banner_color(value, palette)))
		banner.theme_type_variation = &"DigestBanner" if value.emphasis else &"DigestBannerMuted"
		banner_icon.visible = value.kind == RocoEdgeCombatLogDigest.FullBanner.Kind.DEATH
		if banner_icon.visible:
			var skull := "res://Assets/UI/CombatInspector/Desktop/skull_my.png" \
				if value.side == RocoEdgeCombatReadSideKind.MY else "res://Assets/UI/CombatInspector/Desktop/skull_rival.png"
			banner_icon.texture = load(skull) as Texture2D
		else:
			banner_icon.texture = null

	func _bind_header(
		avatar: TextureRect,
		prefix: Label,
		actor_name: Label,
		arrow: Label,
		target_avatar: TextureRect,
		target_name: Label,
		card: RocoEdgeCombatLogDigest.FullActionCard,
		actor_color: Color,
		target_color: Color,
		pet_icons: Dictionary[String, String]
	) -> void:
		avatar.texture = _texture(RocoEdgeCombatLogDigest.avatar_path(pet_icons, card.actor_name, card.side_kind))
		actor_name.text = card.actor_name
		actor_name.add_theme_color_override("font_color", actor_color)
		prefix.add_theme_color_override("font_color", actor_color)
		var has_target := not card.target_name.is_empty() and card.target_name != card.actor_name
		arrow.visible = has_target
		target_avatar.visible = has_target
		target_name.visible = has_target
		if not has_target:
			return
		target_avatar.texture = _texture(RocoEdgeCombatLogDigest.avatar_path(pet_icons, card.target_name, card.target_side))
		target_name.text = card.target_name
		target_name.add_theme_color_override("font_color", target_color)

	static func _texture(path: String) -> Texture2D:
		if path.is_empty():
			return null
		# A weak cache entry can outlive the file; `load(path)` would then log
		# "No loader found" instead of keeping the authored fallback.
		if not FileAccess.file_exists(path):
			return null
		return load(path) as Texture2D


## One authored round block inside the vertical waterfall: a rounded header,
## a fixed set of bubble/banner slots, and an explicit overflow notice.
class DigestRoundBlockBinding extends RefCounted:
	var block: VBoxContainer
	var title: Label
	var weather_icon: TextureRect
	var weather: Label
	var items: Array[DigestItemBinding] = []
	var overflow: Label
	var _capacity: int
	var _pool: RocoEdgeScenePool

	func _init(value_block: VBoxContainer, item_count: int, prototype: PackedScene) -> void:
		block = value_block
		title = block.get_node("RoundHeader/Content/Title") as Label
		weather_icon = block.get_node("RoundHeader/Content/WeatherIcon") as TextureRect
		weather = block.get_node("RoundHeader/Content/Weather") as Label
		var item_root := block.get_node("Items") as VBoxContainer
		_capacity = item_count
		_pool = RocoEdgeScenePool.new(prototype, item_root, item_count)
		overflow = block.get_node("Overflow") as Label

	func clear() -> void:
		block.visible = false
		title.text = ""
		weather.text = ""
		weather_icon.visible = false
		weather_icon.texture = null
		overflow.visible = false
		_pool.release_all()
		items.clear()

	func show_view(
		view: RocoEdgeCombatLogDigest.FullRoundView,
		palette: RocoEdgeCombatLogDigest.Palette,
		pet_icons: Dictionary[String, String]
	) -> void:
		block.visible = true
		title.text = view.label
		weather.text = RocoEdgeCombatLogDigest.weather_text(view.weather, view.round_number)
		var icon := RocoEdgeCombatLogDigest.weather_icon_path(view.weather)
		weather_icon.visible = not icon.is_empty()
		weather_icon.texture = DigestItemBinding._texture(icon)
		_pool.release_all()
		items.clear()
		var shown := mini(view.items.size(), _capacity)
		for index in range(shown):
			var row := _pool.acquire_at(index) as VBoxContainer
			if row == null:
				push_warning("Combat digest pool refused an item row for round %d" % view.round_number)
				break
			var binding := DigestItemBinding.new(row)
			items.append(binding)
			var item := view.items[index]
			if item is RocoEdgeCombatLogDigest.FullActionCard:
				binding.show_card(item as RocoEdgeCombatLogDigest.FullActionCard, palette, pet_icons)
			elif item is RocoEdgeCombatLogDigest.FullBanner:
				binding.show_banner(item as RocoEdgeCombatLogDigest.FullBanner, palette)
			else:
				binding.clear()
		var hidden := view.items.size() - _capacity
		overflow.visible = hidden > 0
		if hidden > 0:
			push_warning("Combat digest round %d has %d items; the authored block holds %d" % [
				view.round_number, view.items.size(), _capacity
			])
			overflow.text = "本回合还有 %d 条记录未显示（超出固定容量）" % hidden
			overflow.add_theme_color_override("font_color", Color(palette.settlement))

	func anchor() -> Control:
		return block.get_node("RoundHeader") as Control


var _root: Control = null
var _timeline: RichTextLabel = null
var _sync_timeline: Callable
var _digest_round_scroll: ScrollContainer = null
var _digest_round_view: VBoxContainer = null
var _digest_top_spacer: Control = null
var _digest_bottom_spacer: Control = null
var _digest_failure: Label = null
var _attached := false
var _visible := false
var _book: RocoEdgeCombatLogDisplayBook = null
var _pet_icons: Dictionary[String, String] = {}
var _digest_round_builder := CombatLogDigest.RoundViewBuilder.new()
var _digest_selected_round := -1
var _digest_follow_latest := true
var _digest_window_start := 0
var _digest_pending_focus_round := -1
var _digest_blocks: Array[DigestRoundBlockBinding] = []
var _digest_heights: Array[float] = []
var _digest_offsets: Array[float] = []
var _digest_waterfall_syncing := false
var _digest_measure_pending := false
var _digest_pending_scroll_target := 0
var _digest_focus_apply_round := -1
var _digest_height_theme: Theme
var _digest_height_icons: Dictionary[String, String] = {}


## Resolve the authored waterfall nodes. The digest view owns the panel and
## the timeline; `sync_timeline` is the view's shared timeline-scroll helper.
func attach(root: Control, timeline: RichTextLabel, sync_timeline: Callable) -> void:
	if _attached or root == null:
		return
	_attached = true
	_root = root
	_timeline = timeline
	_sync_timeline = sync_timeline
	_digest_round_scroll = root.get_node("Layout/DigestPanel/RoundScroll") as ScrollContainer
	_digest_round_view = root.get_node("Layout/DigestPanel/RoundScroll/RoundView") as VBoxContainer
	_digest_top_spacer = root.get_node("Layout/DigestPanel/RoundScroll/RoundView/TopSpacer") as Control
	_digest_bottom_spacer = root.get_node("Layout/DigestPanel/RoundScroll/RoundView/BottomSpacer") as Control
	_digest_failure = root.get_node("Layout/DigestPanel/RoundScroll/RoundView/Failure") as Label
	for index in range(DIGEST_ROUNDS):
		_digest_blocks.append(DigestRoundBlockBinding.new(
			_digest_round_view.get_node("Round%d" % index) as VBoxContainer,
			DIGEST_ITEMS,
			DIGEST_ITEM_SCENE,
		))
	var bar := _digest_round_scroll.get_v_scroll_bar()
	if bar != null:
		bar.value_changed.connect(_on_waterfall_scrolled)
	_clear_round_view()


func set_visible(value: bool) -> void:
	_visible = value
	if _digest_round_scroll != null:
		_digest_round_scroll.visible = value


func clear() -> void:
	_book = null
	_pet_icons = {}
	_digest_selected_round = -1
	_digest_follow_latest = true
	_digest_window_start = 0
	_digest_pending_focus_round = -1
	if not _node_ready():
		return
	_digest_round_builder.reset()
	_timeline.text = ""
	_clear_round_view()


## Full-info waterfall: a window of adjacent rounds as a vertical flow. Each
## authored round block owns a rounded header and fixed bubble/banner slots;
## pages and the timeline shift the window without creating nodes.
func render(book: RocoEdgeCombatLogDisplayBook, pet_icons: Dictionary[String, String]) -> void:
	_book = book
	_pet_icons = pet_icons
	if not _node_ready():
		return
	if _book == null:
		_digest_round_builder.reset()
		_timeline.text = ""
		_clear_round_view()
		return
	var changed := _digest_round_builder.update(_book, _root.theme)
	if changed:
		_timeline.text = _digest_round_builder.timeline()
	var facts := _digest_round_builder.facts()
	if facts.is_empty():
		_clear_round_view()
		return
	_sync_waterfall_heights(facts, changed)
	if _digest_follow_latest:
		_digest_selected_round = facts[facts.size() - 1].round_number
		_digest_window_start = maxi(0, facts.size() - _digest_blocks.size())
		_digest_waterfall_syncing = true
		_bind_waterfall_window(facts, true, false)
		_schedule_waterfall_bottom()
	elif _digest_pending_focus_round >= 0:
		var focus := _digest_pending_focus_round
		_digest_pending_focus_round = -1
		_focus_waterfall_round(facts, focus)
	else:
		_bind_waterfall_window(facts, true)
	var palette := CombatLogDigest.Palette.new(_root.theme)
	var failed := _book.projection_status().failed_payload() != null
	_digest_failure.visible = failed
	_digest_failure.text = "日志读取中断，仅显示已读取部分" if failed else ""
	_digest_failure.add_theme_color_override("font_color", Color(palette.settlement))


## Full-info navigation shifts the waterfall window so the selected round is
## visible; the scene-owned slots are rebound and the view scrolls to its header.
func select(book: RocoEdgeCombatLogDisplayBook, pet_icons: Dictionary[String, String], round_number: int) -> void:
	_book = book
	_pet_icons = pet_icons
	if _book == null:
		return
	var latest := _digest_round_builder.latest_round()
	if latest >= 0 and round_number > latest:
		round_number = latest
	_digest_follow_latest = latest >= 0 and round_number >= latest
	_digest_selected_round = round_number
	if not _digest_follow_latest:
		_digest_pending_focus_round = round_number
	render(_book, _pet_icons)
	_sync_timeline_to(round_number, latest)


func jump_to_latest(book: RocoEdgeCombatLogDisplayBook, pet_icons: Dictionary[String, String]) -> void:
	_book = book
	_pet_icons = pet_icons
	_digest_follow_latest = true
	_digest_selected_round = _digest_round_builder.latest_round()
	render(_book, _pet_icons)


func _sync_timeline_to(round_number: int, latest_round: int) -> void:
	if _sync_timeline.is_valid():
		_sync_timeline.call(round_number, latest_round)


func _clear_round_view() -> void:
	if _digest_blocks.is_empty():
		return
	for block in _digest_blocks:
		block.clear()
	_digest_top_spacer.custom_minimum_size.y = 0.0
	_digest_bottom_spacer.custom_minimum_size.y = 0.0
	_digest_failure.visible = false
	_digest_heights.clear()
	_digest_offsets.clear()
	_digest_window_start = 0
	_digest_height_theme = null
	_digest_height_icons.clear()


func _estimate_round_height(fact: CombatLogDigest.RoundFacts) -> float:
	var count := CombatLogDigest.collect_full_round(fact).size()
	var height := 44.0 + 12.0 + float(count) * 100.0 + float(maxi(0, count - 1)) * 10.0
	if count > DIGEST_ITEMS:
		height += 24.0
	return height


func _sync_waterfall_heights(facts: Array[CombatLogDigest.RoundFacts], changed: bool) -> void:
	var invalidate_all := _root.theme != _digest_height_theme or _pet_icons != _digest_height_icons
	if invalidate_all:
		_digest_height_theme = _root.theme
		_digest_height_icons = _pet_icons.duplicate()
		_digest_heights.clear()
	if _digest_heights.size() != facts.size():
		_digest_heights.resize(facts.size())
	for index in range(facts.size()):
		if invalidate_all or _digest_heights[index] <= 0.0:
			_digest_heights[index] = _estimate_round_height(facts[index])
	if changed and not invalidate_all and not facts.is_empty():
		# The tail may have gained consequences; measure it again when bound.
		_digest_heights[facts.size() - 1] = _estimate_round_height(facts[facts.size() - 1])
	_rebuild_waterfall_offsets()


func _rebuild_waterfall_offsets() -> void:
	_digest_offsets.resize(_digest_heights.size() + 1)
	_digest_offsets[0] = 0.0
	for index in range(_digest_heights.size()):
		_digest_offsets[index + 1] = _digest_offsets[index] + _digest_heights[index]


func _first_waterfall_index(scroll_top: float) -> int:
	if _digest_heights.is_empty():
		return 0
	var index := 0
	while index < _digest_heights.size() and _digest_offsets[index + 1] <= scroll_top:
		index += 1
	return mini(index, _digest_heights.size() - 1)


func _bind_waterfall_window(facts: Array[CombatLogDigest.RoundFacts], force: bool, from_scroll: bool = true) -> void:
	if facts.is_empty():
		_clear_round_view()
		return
	var pool := _digest_blocks.size()
	var max_start := maxi(0, facts.size() - pool)
	var start := clampi(_digest_window_start, 0, max_start)
	if from_scroll and not _digest_follow_latest:
		var first := _first_waterfall_index(float(_digest_round_scroll.scroll_vertical))
		start = clampi(first - 2, 0, max_start)
	if not force and start == _digest_window_start:
		return
	var old_start := _digest_window_start
	_digest_window_start = start
	var palette := CombatLogDigest.Palette.new(_root.theme)
	for index in range(pool):
		var fact_index := start + index
		if fact_index >= facts.size():
			_digest_blocks[index].clear()
			continue
		var view := _digest_round_builder.view(facts[fact_index].round_number)
		if view == null:
			_digest_blocks[index].clear()
		else:
			_digest_blocks[index].show_view(view, palette, _pet_icons)
	_update_waterfall_spacers(facts)
	if old_start != start and not _digest_follow_latest:
		var delta := _digest_offsets[start] - _digest_offsets[old_start]
		var target := int(maxf(0.0, float(_digest_round_scroll.scroll_vertical) + delta))
		_schedule_waterfall_scroll(target)
	_schedule_measure_waterfall()


func _update_waterfall_spacers(facts: Array[CombatLogDigest.RoundFacts]) -> void:
	var start := clampi(_digest_window_start, 0, maxi(0, facts.size() - _digest_blocks.size()))
	var end := mini(start + _digest_blocks.size(), facts.size())
	var total := _digest_offsets[_digest_offsets.size() - 1] if not _digest_offsets.is_empty() else 0.0
	var top := _digest_offsets[start] if start < _digest_offsets.size() else total
	var after := _digest_offsets[end] if end < _digest_offsets.size() else total
	_digest_top_spacer.custom_minimum_size.y = top
	_digest_bottom_spacer.custom_minimum_size.y = maxf(0.0, total - after)


func _focus_waterfall_round(facts: Array[CombatLogDigest.RoundFacts], round_number: int) -> void:
	var index := _digest_round_builder.round_index(round_number)
	if index < 0:
		return
	var max_start := maxi(0, facts.size() - _digest_blocks.size())
	_digest_waterfall_syncing = true
	_digest_window_start = clampi(index - 2, 0, max_start)
	_bind_waterfall_window(facts, true, false)
	_digest_focus_apply_round = round_number
	var tree := _tree()
	if tree == null:
		_digest_waterfall_syncing = false
		return
	var callback := Callable(self, "_apply_waterfall_focus")
	if not tree.process_frame.is_connected(callback):
		tree.process_frame.connect(callback, CONNECT_ONE_SHOT)


func _apply_waterfall_focus() -> void:
	if not _inside_tree() or not _node_ready() or _digest_round_scroll == null:
		_digest_waterfall_syncing = false
		return
	var round_number := _digest_focus_apply_round
	_digest_focus_apply_round = -1
	if round_number < 0:
		_digest_waterfall_syncing = false
		return
	var block_index := _digest_round_builder.round_index(round_number) - _digest_window_start
	if block_index < 0 or block_index >= _digest_blocks.size():
		_digest_waterfall_syncing = false
		return
	_digest_round_scroll.scroll_vertical = int(_digest_blocks[block_index].block.position.y)
	_digest_waterfall_syncing = false


func _on_waterfall_scrolled(_value: float) -> void:
	if _digest_waterfall_syncing or not _node_ready() or not _visible:
		return
	if _digest_follow_latest:
		var bar := _digest_round_scroll.get_v_scroll_bar()
		var max_scroll := int(bar.max_value - bar.page)
		if _digest_round_scroll.scroll_vertical >= max_scroll - 6:
			return
		_digest_follow_latest = false
	var facts := _digest_round_builder.facts()
	if facts.is_empty():
		return
	_bind_waterfall_window(facts, false)


func _schedule_waterfall_scroll(target: int) -> void:
	_digest_waterfall_syncing = true
	_digest_pending_scroll_target = target
	var tree := _tree()
	if tree == null:
		_digest_waterfall_syncing = false
		return
	var callback := Callable(self, "_apply_waterfall_scroll")
	if not tree.process_frame.is_connected(callback):
		tree.process_frame.connect(callback, CONNECT_ONE_SHOT)


func _apply_waterfall_scroll() -> void:
	if not _inside_tree() or not _node_ready() or _digest_round_scroll == null:
		_digest_waterfall_syncing = false
		return
	_digest_round_scroll.scroll_vertical = _digest_pending_scroll_target
	_digest_waterfall_syncing = false


func _schedule_waterfall_bottom() -> void:
	_digest_waterfall_syncing = true
	var tree := _tree()
	if tree == null:
		_digest_waterfall_syncing = false
		return
	var callback := Callable(self, "_apply_waterfall_bottom")
	if not tree.process_frame.is_connected(callback):
		tree.process_frame.connect(callback, CONNECT_ONE_SHOT)


func _apply_waterfall_bottom() -> void:
	if not _inside_tree() or not _node_ready() or _digest_round_scroll == null:
		_digest_waterfall_syncing = false
		return
	var bar := _digest_round_scroll.get_v_scroll_bar()
	_digest_round_scroll.scroll_vertical = int(bar.max_value - bar.page)
	_digest_waterfall_syncing = false


func _schedule_measure_waterfall() -> void:
	if _digest_measure_pending:
		return
	_digest_measure_pending = true
	var tree := _tree()
	if tree == null:
		_digest_measure_pending = false
		return
	var callback := Callable(self, "_measure_waterfall_heights")
	if not tree.process_frame.is_connected(callback):
		tree.process_frame.connect(callback, CONNECT_ONE_SHOT)


func _measure_waterfall_heights() -> void:
	_digest_measure_pending = false
	if not _inside_tree() or not _node_ready() or not _visible:
		return
	var facts := _digest_round_builder.facts()
	if facts.is_empty():
		return
	var changed := false
	for index in range(_digest_blocks.size()):
		var fact_index := _digest_window_start + index
		if fact_index >= facts.size() or not _digest_blocks[index].block.visible:
			continue
		var measured := _digest_blocks[index].block.size.y
		if measured > 0.0 and absf(measured - _digest_heights[fact_index]) > 1.0:
			_digest_heights[fact_index] = measured
			changed = true
	if not changed:
		return
	if _digest_follow_latest:
		_digest_waterfall_syncing = true
	_rebuild_waterfall_offsets()
	_update_waterfall_spacers(facts)
	if _digest_follow_latest:
		_schedule_waterfall_bottom()


func _node_ready() -> bool:
	return _root != null and is_instance_valid(_root) and _root.is_node_ready() and _digest_round_scroll != null and _digest_round_view != null


func _inside_tree() -> bool:
	return _root != null and is_instance_valid(_root) and _root.is_inside_tree()


func _tree() -> SceneTree:
	return _root.get_tree() if _root != null and is_instance_valid(_root) else null
