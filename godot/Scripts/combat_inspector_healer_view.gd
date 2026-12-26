extends RefCounted
class_name RocoEdgeCombatInspectorHealerView

## Static-node presenter for bench PP-healer target indicators on one
## `RocoEdgeCombatInspectorCell`:
## - Bench target: theme-native dashed border + top-right overlapping circular
##   healer avatar badges (at most 3 static slots, reusing official icon cache).
## - Active pet as target: keeps the card's outer solid active border untouched
##   and insets the theme-native dashed border by 3px ("外实内虚双框") + avatars.
## - Never creates nodes dynamically and never uses `_draw()`.

const MAX_AVATARS := 3
const ACTIVE_INSET_PX := 3.0
const AVATAR_SIZE := 36.0
const AVATAR_STEP := 28.0
const BENCH_BADGE_MARGIN := 3.0
const ACTIVE_BADGE_MARGIN := 6.0

var _border: ColorRect = null
var _border_material: ShaderMaterial = null
var _badges_root: Control = null
var _avatars: Array[RocoEdgeOfficialRemoteImage] = []
var _avatar_materials: Array[ShaderMaterial] = []
var _badges: Array[RocoEdgeCombatInspectorHealerBadge] = []
var _outgoing_targets: PackedInt64Array = PackedInt64Array()
var _badge_sig := ""
var _active := false
var _own_side := true
var _emphasized := false
var _cell_hovered := false
var _visible_avatar_count := 0


func attach(cell: Control) -> void:
	_border = cell.get_node_or_null("HealerBorder") as ColorRect
	if _border != null:
		_border_material = _border.material as ShaderMaterial
		if not _border.resized.is_connected(_sync_border_size):
			_border.resized.connect(_sync_border_size)
		_sync_border_size()
	_badges_root = cell.get_node_or_null("HealerBadges") as Control
	_avatars.clear()
	_avatar_materials.clear()
	if _badges_root != null:
		for index: int in range(MAX_AVATARS):
			var avatar := _badges_root.get_node_or_null("Avatar%d" % index) as RocoEdgeOfficialRemoteImage
			if avatar == null:
				continue
			_avatars.append(avatar)
			_avatar_materials.append(avatar.material as ShaderMaterial)


func bind(runtime_host: Variant) -> void:
	for avatar: RocoEdgeOfficialRemoteImage in _avatars:
		avatar.bind(runtime_host)


func badges_control() -> Control:
	return _badges_root


func has_incoming_healers() -> bool:
	return not _badges.is_empty()


func incoming_healer_positions() -> PackedInt64Array:
	var positions := PackedInt64Array()
	for badge: RocoEdgeCombatInspectorHealerBadge in _badges:
		var pos := badge.healer_position()
		if not positions.has(pos):
			positions.append(pos)
	return positions


func outgoing_healer_targets() -> PackedInt64Array:
	return _outgoing_targets


func name_right_reserve(content_scale: float) -> float:
	if _visible_avatar_count <= 0 or content_scale <= 0.0:
		return 0.0
	var margin := ACTIVE_BADGE_MARGIN if _active else BENCH_BADGE_MARGIN
	var width := AVATAR_SIZE + float(_visible_avatar_count - 1) * AVATAR_STEP
	return maxf(0.0, (margin + width + 4.0) / content_scale - 14.0)


func apply_slot(
	slot: RocoEdgeCombatInspectorSlot,
	active: bool,
	fainted: bool,
	own_side: bool,
	theme_owner: Control,
) -> bool:
	var side_changed := _own_side != own_side
	_own_side = own_side
	var next_badges: Array[RocoEdgeCombatInspectorHealerBadge] = []
	var next_outgoing := PackedInt64Array()
	if slot != null and not fainted:
		next_badges.assign(slot.incoming_healers())
		next_outgoing = slot.outgoing_healer_targets()
	_outgoing_targets = next_outgoing
	var next_sig := _compute_signature(next_badges, active)
	if next_sig == _badge_sig and _active == active:
		if side_changed:
			apply_theme(own_side, theme_owner)
		return false
	_badge_sig = next_sig
	_active = active
	_badges = next_badges
	var avatar_portraits: Array[int] = []
	var seen_positions := PackedInt64Array()
	for badge: RocoEdgeCombatInspectorHealerBadge in _badges:
		var pos := badge.healer_position()
		if not seen_positions.has(pos):
			seen_positions.append(pos)
			avatar_portraits.append(badge.portrait_id())
	var shown := not avatar_portraits.is_empty()
	_visible_avatar_count = mini(avatar_portraits.size(), MAX_AVATARS) if shown else 0
	if _border != null:
		_border.visible = shown
	if _badges_root != null:
		_badges_root.visible = shown
		var margin := ACTIVE_BADGE_MARGIN if active else BENCH_BADGE_MARGIN
		var visible_count := maxi(_visible_avatar_count, 1)
		var width := AVATAR_SIZE + float(visible_count - 1) * AVATAR_STEP
		_badges_root.offset_left = -(margin + width)
		_badges_root.offset_right = -margin
		_badges_root.offset_top = margin
		_badges_root.offset_bottom = margin + AVATAR_SIZE
	for index: int in range(_avatars.size()):
		var avatar := _avatars[index]
		if index < avatar_portraits.size():
			avatar.visible = true
			avatar.load_spirit_icon(avatar_portraits[index])
		else:
			avatar.visible = false
			avatar.show_local(null)
	apply_theme(own_side, theme_owner)
	return true


func apply_theme(own_side: bool, theme_owner: Control) -> void:
	_own_side = own_side
	var border_color := _resolve_theme_border_color(own_side, theme_owner)
	var backdrop_color := _resolve_theme_backdrop_color(theme_owner)
	if _border_material != null:
		_sync_border_size()
		_border_material.set_shader_parameter("inset_px", ACTIVE_INSET_PX if _active else 0.0)
		_border_material.set_shader_parameter("border_color", border_color)
		_border_material.set_shader_parameter("emphasized", _emphasized)
	for mat: ShaderMaterial in _avatar_materials:
		if mat == null:
			continue
		mat.set_shader_parameter("ring_color", border_color)
		mat.set_shader_parameter("backdrop_color", backdrop_color)


func _sync_border_size() -> void:
	if _border_material != null and _border != null and _border.size.x > 0.0 and _border.size.y > 0.0:
		_border_material.set_shader_parameter("rect_size", _border.size)


func set_emphasized(emphasized: bool) -> void:
	if _emphasized == emphasized:
		return
	_emphasized = emphasized
	if _border_material != null:
		_border_material.set_shader_parameter("emphasized", _emphasized)


func clear() -> void:
	_badges.clear()
	_outgoing_targets = PackedInt64Array()
	_badge_sig = ""
	_active = false
	_emphasized = false
	_cell_hovered = false
	_visible_avatar_count = 0
	if _border != null:
		_border.visible = false
	if _border_material != null:
		_border_material.set_shader_parameter("emphasized", false)
	if _badges_root != null:
		_badges_root.visible = false
	for avatar: RocoEdgeOfficialRemoteImage in _avatars:
		avatar.visible = false
		avatar.show_local(null)


func tooltip_payload() -> PackedStringArray:
	if _badges.is_empty():
		return PackedStringArray()
	var healer_count := incoming_healer_positions().size()
	var title := "奶位预估" if healer_count <= 1 else "奶位预估（%d 位奶妈）" % healer_count
	var lines := PackedStringArray()
	for badge: RocoEdgeCombatInspectorHealerBadge in _badges:
		lines.append("· %d号位 %s" % [badge.healer_position(), badge.summary_line()])
	lines.append("")
	lines.append("基于当前快照预估；对手先手波及或挂双损可能改变最终落点。")
	return PackedStringArray([title, "\n".join(lines)])


static func set_cell_hovered(
	views: Array[RocoEdgeCombatInspectorHealerView],
	index: int,
	hovered: bool,
) -> void:
	for i: int in range(views.size()):
		if views[i] != null:
			views[i]._cell_hovered = hovered and i == index
	sync_roster_emphasis(views)


static func sync_roster_emphasis(views: Array[RocoEdgeCombatInspectorHealerView]) -> void:
	var hovered_index := -1
	for i: int in range(views.size()):
		if views[i] != null and views[i]._cell_hovered:
			hovered_index = i
			break
	update_roster_emphasis(views, hovered_index)


static func update_roster_emphasis(
	views: Array[RocoEdgeCombatInspectorHealerView],
	hovered_index: int,
) -> void:
	var emphasized_positions := PackedInt64Array()
	if hovered_index >= 0 and hovered_index < views.size():
		var hovered := views[hovered_index]
		if hovered != null:
			var hovered_pos := hovered_index + 1
			var outgoing := hovered.outgoing_healer_targets()
			if not outgoing.is_empty():
				emphasized_positions.append(hovered_pos)
				for pos: int in outgoing:
					if not emphasized_positions.has(pos):
						emphasized_positions.append(pos)
			var incoming := hovered.incoming_healer_positions()
			if not incoming.is_empty():
				if not emphasized_positions.has(hovered_pos):
					emphasized_positions.append(hovered_pos)
				for pos: int in incoming:
					if not emphasized_positions.has(pos):
						emphasized_positions.append(pos)
	for index: int in range(views.size()):
		if views[index] != null:
			views[index].set_emphasized(emphasized_positions.has(index + 1))


static func _compute_signature(
	badges: Array[RocoEdgeCombatInspectorHealerBadge],
	active: bool,
) -> String:
	if badges.is_empty():
		return "empty:%d" % (1 if active else 0)
	var parts := PackedStringArray(["a=%d" % (1 if active else 0)])
	for badge: RocoEdgeCombatInspectorHealerBadge in badges:
		parts.append("%d:%d:%d:%s" % [
			badge.healer_position(),
			badge.portrait_id(),
			badge.skill_id(),
			badge.summary_line(),
		])
	return "|".join(parts)


static func _resolve_theme_border_color(own_side: bool, theme_owner: Control) -> Color:
	if theme_owner != null:
		var style_name := &"active" if own_side else &"active_rival"
		var style := theme_owner.get_theme_stylebox(style_name, "InspectorCell") as StyleBoxFlat
		if style != null:
			return style.border_color
	return Color(0.145, 0.388, 0.922, 1.0) if own_side else Color(0.851, 0.467, 0.024, 1.0)


static func _resolve_theme_backdrop_color(theme_owner: Control) -> Color:
	if theme_owner != null:
		var style := theme_owner.get_theme_stylebox(&"normal", "InspectorCell") as StyleBoxFlat
		if style != null:
			return Color(style.bg_color.r, style.bg_color.g, style.bg_color.b, 0.96)
	return Color(1.0, 1.0, 1.0, 0.96)
