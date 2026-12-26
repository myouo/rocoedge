extends RocoEdgeCombatInputSurface
class_name RocoEdgeCombatHudDetails
signal visual_progress
signal round_progress(round_number: int, presentation_serial: int, phase: int)

const BuffRows = preload("res://Scripts/combat_buff_rows.gd")

## Flash PlayerInfoUI draws buff icons at 20 px inside the 960×560 design
## stage; the 1600×900 H5 canvas uses the same uniform 900/560 screen size.
const H5_BUFF_ICON_SIZE := 20.0 * 900.0 / 560.0

enum RoundProgress { TRANSITION_FINISHED, RESET }

## Bind application combat facts to the authored current-H5 HUD nodes.
## This node owns only visual state, icon requests, HP motion and log expansion.

const REMOTE_SOURCES := [39, 51, 74, 75, 76, 78, 80, 81, 82, 84, 97, 98, 104, 105]
# Official H5 fallback icons for empty/unawakened combat HUD bloodline slots:
# talent-0.png matches res/talent/0_big.png (no bloodline), and 201 is the
# dormant/unawakened bloodline badge (matching SpiritInformationBar.setTalent).
const BLOODLINE_FALLBACK_ICON: Texture2D = preload("res://Assets/Official/Bag/talent-0.png")
const DORMANT_BLOODLINE_ICON_ID := 201
class HpBarMotion:
	var immediate: RocoEdgeAnimatedValue
	var lag: RocoEdgeAnimatedValue
	var fast: Callable
	var slow: Callable
	var finish: Callable

	func _init(
		immediate_bar: RocoEdgeAnimatedValue,
		lag_bar: RocoEdgeAnimatedValue,
		fast_changed: Callable,
		slow_changed: Callable,
		finished: Callable
	) -> void:
		immediate = immediate_bar
		lag = lag_bar
		fast = fast_changed
		slow = slow_changed
		finish = finished

class BuffSignature:
	var _rows: Array[RocoEdgeCombatReadView.BuffRow]

	func _init(rows: Array[RocoEdgeCombatReadView.BuffRow]) -> void:
		_rows = rows

	func same_content(rows: Array[RocoEdgeCombatReadView.BuffRow]) -> bool:
		if rows.size() != _rows.size(): return false
		for index in range(rows.size()):
			if not _rows[index].same_content(rows[index]): return false
		return true


@onready var _hover: RocoEdgeCombatHover = $HoverController
@onready var _own_role: RocoEdgeOfficialRolePreview = $H5_99_avatarMc/RoleClip/OwnRolePreview
@onready var _rival_role: RocoEdgeOfficialRolePreview = $H5_106_avatarMc/RoleClip/RivalRolePreview
@onready var _own_name: Label = $H5_99_avatarMc/PlayerName
@onready var _rival_name: Label = $H5_106_avatarMc/PlayerName
@onready var _own_rating: Label = $H5_99_avatarMc/RatingBadge
@onready var _rival_rating: Label = $H5_106_avatarMc/RatingBadge

@onready var _own_marks: RocoEdgeCombatMarkStrip = $OwnBattleMarks
@onready var _rival_marks: RocoEdgeCombatMarkStrip = $RivalBattleMarks

@onready var _property_tip_host: Control = $H5_92_propertTip
@onready var _property_tips_slot: RocoEdgeViewSlot = $H5_92_propertTip/PropertyTipsSlot
var _property_tips: Control = null

const HUD_GROUP_COUNT := 8

static func _hud_group_sources(group_id: int) -> PackedInt32Array:
	match group_id:
		0: return PackedInt32Array([99])
		1: return PackedInt32Array([106])
		2: return PackedInt32Array([157])
		3: return PackedInt32Array([161])
		4: return PackedInt32Array([20, 62, 63, 66, 107, 169, 170])
		5: return PackedInt32Array([8, 9, 12, 28, 29, 30, 31, 32, 86, 87, 146, 147, 148])
		_: return PackedInt32Array()

var _nodes: Dictionary[int, Control] = {}
var _authored_positions: Dictionary[int, Vector2] = {}
var _own_marks_authored_pos := Vector2.ZERO
var _rival_marks_authored_pos := Vector2.ZERO
var _hud_prefs: RocoEdgeBattleHudPreferences = null
var _hp_bar_targets: Dictionary[String, float] = {}
var _hp_bar_actors: Dictionary[String, String] = {}
var _hp_bar_motion: Dictionary[String, HpBarMotion] = {}
@onready var _log_view: RocoEdgeCombatLogPanel = $H5_149_img_bg_fightmsg/LogContent
var _log_expanded := false
var _status_text := ""
var _phase_text := ""
var _buff_signatures: Dictionary[int, BuffSignature] = {}
var _withdrawn_buff_sides: Dictionary[int, bool] = {}
var _own_marks_data: Array[RocoEdgeCombatReadMark] = []
var _rival_marks_data: Array[RocoEdgeCombatReadMark] = []
var _own_guard_tracker := RocoEdgeCombatSkillHeuristics.GuardSideTracker.new()
var _rival_guard_tracker := RocoEdgeCombatSkillHeuristics.GuardSideTracker.new()
var _shown_round := 0
var _shown_round_serial := -1
var _round_transition_complete := false
var _shown_weather_asset := 0
var _weather_player: RocoEdgeOfficialWeatherAnimation
var _property_ids: Dictionary[int, int] = {}
var _hovered_property_source := -1
var _own_capture_base: RocoEdgeCombatCaptureRateDisplay = null
var _rival_capture_base: RocoEdgeCombatCaptureRateDisplay = null
var _capture_rate_initialized := false


func _ready() -> void:
	for node in find_children("*", "Control", true, false):
		if node is Control and node.has_meta("source_node"):
			var sid := int(node.get_meta("source_node"))
			_nodes[sid] = node
			_authored_positions[sid] = node.position
	_own_marks_authored_pos = _own_marks.position
	_rival_marks_authored_pos = _rival_marks.position
	for strip: RocoEdgeCombatMarkStrip in [_own_marks, _rival_marks]:
		strip.add_theme_constant_override("h_separation", 0)
		strip.add_theme_constant_override("v_separation", 6)
		strip.apply_display_preferences(RocoEdgeCombatMarkStrip.DisplayMode.TEXT_ONLY, PackedStringArray())
	var round_transition := get_node_or_null("OfficialRoundTransition") as AnimationPlayer
	if round_transition != null:
		round_transition.animation_finished.connect(_on_round_transition_finished)
	else:
		push_error("CombatHud scene is missing OfficialRoundTransition AnimationPlayer")
	for side: String in ["MyHp", "RivalHp"]:
		for speed: String in ["Immediate", "Lag"]:
			var animated := get_node_or_null(side + speed) as RocoEdgeAnimatedValue
			if animated != null:
				animated.finished.connect(visual_progress.emit)
			else:
				push_error("CombatHud scene is missing animated value node: %s%s" % [side, speed])
	for log_hit_id: int in [32, 87]:
		var log_hit := source_node(log_hit_id, "Hit") as Button
		if log_hit != null:
			log_hit.pressed.connect(_toggle_combat_log)
		else:
			push_error("CombatHud scene is missing combat log hit node: %d" % log_hit_id)
	for source_id: int in [97, 98, 104, 105]:
		var icon := source_node(source_id) as Control
		if icon == null:
			push_error("CombatHud scene is missing property icon node: %d" % source_id)
			continue
		icon.mouse_filter = Control.MOUSE_FILTER_STOP
		icon.mouse_entered.connect(_show_property_tip.bind(source_id))
		icon.mouse_exited.connect(_hide_property_tip.bind(source_id))
		icon.gui_input.connect(_on_property_input.bind(source_id))
	_hover.bind(self)
	visibility_changed.connect(_retire_hidden_hover)


func bind(runtime_host: Variant) -> void:
	_own_role.bind(runtime_host)
	_rival_role.bind(runtime_host)
	for source_id: int in REMOTE_SOURCES:
		var child_name := "Portrait" if source_id in [39, 51] else "RemoteIcon"
		var image := source_node(source_id, child_name) as RocoEdgeOfficialRemoteImage
		if image != null:
			image.bind(runtime_host if runtime_host != null and runtime_host.has_signal("asset_cached") else null)
	if runtime_host == null:
		reset()


func reset() -> void:
	clear_role_previews()
	_hover.clear()
	_own_capture_base = null
	_rival_capture_base = null
	_capture_rate_initialized = false
	reset_presentation_motion()
	_log_view.clear()
	_log_preview_bbcode = ""
	_log_expanded = false
	_status_text = ""
	_phase_text = ""
	_property_ids.clear()
	_hide_property_tip()
	show_round(0)
	show_countdown(null)
	show_weather(null)
	_withdrawn_buff_sides.clear()
	_own_marks_data.clear()
	_rival_marks_data.clear()
	_own_guard_tracker.reset()
	_rival_guard_tracker.reset()
	for source_id: int in [74, 75, 76, 77, 78, 80, 81, 82, 83, 84, 118, 119, 120, 121, 132, 133, 134, 135]:
		var slot_node := source_node(source_id) as Control
		if slot_node != null:
			slot_node.visible = false
	for source_id: int in REMOTE_SOURCES:
		var child_name := "Portrait" if source_id in [39, 51] else "RemoteIcon"
		var icon := source_node(source_id, child_name) as RocoEdgeOfficialRemoteImage
		if icon != null:
			if source_id in [74, 75, 76, 78, 80, 81, 82, 84]:
				icon.visible = false
			icon.show_local(null)
	var no_active: RocoEdgeCombatReadView.ActiveSpirit = null
	var no_display: RocoEdgeCombatReadView.SideDisplay = null
	show_buffs(no_active, no_active, no_display, no_display)
	_apply_combat_log_visibility()


func set_capture_rate_sources(
	own_source: RocoEdgeCombatCaptureRateSource,
	rival_source: RocoEdgeCombatCaptureRateSource
) -> void:
	var next_own: RocoEdgeCombatCaptureRateDisplay = own_source.project_base() if own_source != null else null
	var next_rival: RocoEdgeCombatCaptureRateDisplay = rival_source.project_base() if rival_source != null else null
	if not _capture_rate_initialized or not _same_capture_display(_own_capture_base, next_own):
		_own_capture_base = next_own
		_hover.set_capture_rate(110, _own_capture_base)
	if not _capture_rate_initialized or not _same_capture_display(_rival_capture_base, next_rival):
		_rival_capture_base = next_rival
		_hover.set_capture_rate(111, _rival_capture_base)
	_capture_rate_initialized = true


func set_rival_capture_rate_display(display: RocoEdgeCombatCaptureRateDisplay) -> void:
	_hover.set_capture_rate(111, display)


func retire_hover_tooltips() -> void:
	_hover.hide_all()


static func _same_capture_display(
	left: RocoEdgeCombatCaptureRateDisplay,
	right: RocoEdgeCombatCaptureRateDisplay
) -> bool:
	if left == null or right == null:
		return left == right
	return left.tooltip_value() == right.tooltip_value() and left.visual_percent() == right.visual_percent()


func reset_presentation_motion() -> void:
	for side: String in ["my", "rival"]: _kill_hp_tween(side)
	_hp_bar_targets.clear()
	_hp_bar_actors.clear()
	show_round(0)
	visual_progress.emit()


func presentation_motion_idle() -> bool:
	if (get_node("OfficialRoundTransition") as AnimationPlayer).is_playing(): return false
	if (get_node("OfficialRoundAnimation") as AnimationPlayer).is_playing(): return false
	for side: String in ["MyHp", "RivalHp"]:
		for speed: String in ["Immediate", "Lag"]:
			if (get_node(side + speed) as RocoEdgeAnimatedValue).is_animating(): return false
	return true


func clear_role_previews() -> void:
	_own_role.clear()
	_rival_role.clear()
	_own_role.get_parent().tooltip_text = ""
	_rival_role.get_parent().tooltip_text = ""
	for badge: Label in [_own_name, _rival_name, _own_rating, _rival_rating]:
		badge.text = ""
		badge.tooltip_text = ""
		badge.visible = false


func _hud_show(flag: StringName) -> bool:
	if _hud_prefs == null:
		return true
	match flag:
		&"avatars": return _hud_prefs.show_player_avatars()
		&"names": return _hud_prefs.show_player_names()
		&"ratings": return _hud_prefs.show_player_ratings()
		&"capture_stars": return _hud_prefs.show_capture_stars()
		&"intimacy": return _hud_prefs.show_intimacy()
		&"equipment": return _hud_prefs.show_equipment()
		&"summary": return _hud_prefs.show_combat_summary()
		&"buffs": return _hud_prefs.show_buffs()
		&"weather": return _hud_prefs.show_weather()
		&"battle_marks": return _hud_prefs.show_battle_marks()
		&"skill_control_badges": return _hud_prefs.show_skill_control_badges()
		&"guard_countdown": return _hud_prefs.show_guard_countdown()
		&"stage_numeric_badges": return _hud_prefs.show_stage_numeric_badges()
		&"shield_bubble": return _hud_prefs.show_shield_bubble()
		_: return true


func mark_strip(own: bool) -> RocoEdgeCombatMarkStrip:
	return _own_marks if own else _rival_marks


func group_rect(group_id: int) -> Rect2:
	if group_id == 6:
		return Rect2(_own_marks.position, Vector2(maxf(_own_marks.size.x, 180.0), maxf(_own_marks.size.y, 120.0)))
	if group_id == 7:
		return Rect2(_rival_marks.position, Vector2(maxf(_rival_marks.size.x, 180.0), maxf(_rival_marks.size.y, 120.0)))
	var has_bounds := false
	var bounds := Rect2()
	for sid: int in _hud_group_sources(group_id):
		var node := _nodes.get(sid) as Control
		if node == null:
			continue
		var r := Rect2(node.position, Vector2(maxf(node.size.x, 48.0), maxf(node.size.y, 48.0)))
		if not has_bounds:
			bounds = r
			has_bounds = true
		else:
			bounds = bounds.merge(r)
	return bounds


func apply_hud_preferences(prefs: RocoEdgeBattleHudPreferences) -> void:
	_hud_prefs = prefs
	for group_id: int in range(HUD_GROUP_COUNT):
		var delta := Vector2(prefs.offset(group_id)) if prefs != null else Vector2.ZERO
		if group_id == 6:
			_own_marks.position = _own_marks_authored_pos + delta
			continue
		if group_id == 7:
			_rival_marks.position = _rival_marks_authored_pos + delta
			continue
		for sid: int in _hud_group_sources(group_id):
			var node := _nodes.get(sid) as Control
			if node != null and _authored_positions.has(sid):
				node.position = _authored_positions[sid] + delta
	_apply_avatar_chrome_visibility()
	_apply_combat_log_visibility()
	_buff_signatures.clear()
	_apply_battle_marks_visibility()
	for sid: int in [157, 161]:
		var loader := source_node(sid) as Control
		if loader != null:
			loader.visible = _hud_show(&"buffs") and _buff_signatures.has(sid) and not _buff_signatures[sid]._rows.is_empty()
	_apply_battle_marks_visibility()
	if not _hud_show(&"weather"):
		for sid: int in [63, 66, 169, 170]:
			var wnode := source_node(sid) as Control
			if wnode != null: wnode.visible = false


func _apply_avatar_chrome_visibility() -> void:
	var show_avatars := _hud_show(&"avatars")
	for parent_path: String in ["H5_99_avatarMc", "H5_106_avatarMc"]:
		var artwork := get_node_or_null(parent_path + "/Artwork") as CanvasItem
		if artwork != null: artwork.visible = show_avatars
		var clip := get_node_or_null(parent_path + "/RoleClip") as CanvasItem
		if clip != null: clip.visible = show_avatars
	if not _hud_show(&"names"):
		_own_name.visible = false
		_rival_name.visible = false
	if not _hud_show(&"ratings"):
		_own_rating.visible = false
		_rival_rating.visible = false


func show_player_rating(own: bool, rating: RocoEdgeObservedPlayerRating, prefer_peak := false) -> void:
	var badge := _own_rating if own else _rival_rating
	if rating == null:
		badge.text = ""
		badge.tooltip_text = ""
		badge.visible = false
		return
	var text := rating.badge_text(prefer_peak)
	if text.is_empty():
		badge.text = ""
		badge.tooltip_text = ""
		badge.visible = false
		return
	badge.text = text
	badge.tooltip_text = rating.tooltip_text()
	badge.visible = _hud_show(&"ratings")


func show_role_preview(own: bool, detail: RocoEdgeRoleDetail) -> void:
	var preview := _own_role if own else _rival_role
	preview.get_parent().tooltip_text = ""
	preview.show_detail(detail)

func show_recorded_role(own: bool, appearance: RocoEdgeRecordedRoleAppearance) -> void:
	var preview := _own_role if own else _rival_role
	preview.get_parent().tooltip_text = ""
	preview.show_recorded(appearance)


func show_role_unavailable(own: bool, message: String) -> void:
	var preview := _own_role if own else _rival_role
	preview.clear()
	preview.get_parent().tooltip_text = message


func set_status(value: String) -> void:
	_status_text = value
	_refresh_prompt()


func actor_entered(my_side: bool) -> void:
	retire_hover()
	# The new shared stage actor starts with its own HP. Disconnect the old
	# scene-player callbacks before show_side initializes the replacement bars.
	var side_key := "my" if my_side else "rival"
	_kill_hp_tween(side_key)
	_hp_bar_targets.erase(side_key)
	_hp_bar_actors.erase(side_key)
	var source_id := 157 if my_side else 161
	_withdrawn_buff_sides.erase(source_id)
	_buff_signatures.erase(source_id)
	# Clear the authored slots before binding the incoming pet, including when
	# its authoritative state list is empty. Cache absence is not a cleared UI.
	_clear_buff_flow(source_id)
	_clear_battle_marks(my_side)


func actor_withdrawn(my_side: bool) -> void:
	var source_id := 157 if my_side else 161
	_withdrawn_buff_sides[source_id] = true
	retire_hover()
	_clear_buff_flow(source_id)
	_clear_battle_marks(my_side)


func _clear_battle_marks(my_side: bool) -> void:
	var stored := _own_marks_data if my_side else _rival_marks_data
	stored.clear()
	var strip := _own_marks if my_side else _rival_marks
	var empty_marks: Array[RocoEdgeCombatReadMark] = []
	strip.show_marks(empty_marks)


func _clear_buff_flow(source_id: int) -> void:
	var no_rows: Array[RocoEdgeCombatReadView.BuffRow] = []
	_render_buff_flow(source_id, no_rows)


func show_phase_text(value: String) -> void:
	_phase_text = value
	_refresh_prompt()


func _refresh_prompt() -> void:
	var value := _status_text if not _status_text.is_empty() else _phase_text
	var prompt := source_node(89) as Control
	if prompt != null:
		prompt.visible = not value.is_empty() and not _log_expanded
		var label := prompt.get_node_or_null("Text") as Label
		if label != null:
			label.text = value
			label.tooltip_text = value


func round_transition_playing_for(round_number: int) -> bool:
	if round_number <= 0 or _shown_round != round_number: return false
	return round_transition_playing()


func round_transition_playing() -> bool:
	var transition := get_node_or_null("OfficialRoundTransition") as AnimationPlayer
	return transition != null and transition.is_playing()


func round_transition_finished_for(round_number: int, presentation_serial: int) -> bool:
	return _shown_round_serial == presentation_serial and round_transition_finished(round_number)


func round_transition_finished(round_number: int) -> bool:
	return _shown_round == round_number and _round_transition_complete


func show_round(round_number: int, presentation_serial: int = -1) -> void:
	var group := source_node(11) as Control
	if group == null:
		return
	if round_number <= 0 or round_number >= 1000:
		var previous_round := _shown_round
		var previous_serial := _shown_round_serial
		_shown_round = 0
		_shown_round_serial = -1
		_round_transition_complete = false
		(get_node("OfficialRoundTransition") as AnimationPlayer).stop()
		var stopped := get_node_or_null("OfficialRoundAnimation") as AnimationPlayer
		if stopped != null:
			stopped.stop()
		group.visible = false
		if previous_round > 0:
			round_progress.emit(previous_round, previous_serial, RoundProgress.RESET)
		return
	if _shown_round == round_number:
		return
	if _shown_round > 0 and not _round_transition_complete:
		# A faster next turn may supersede this UI-only caption. Retire its
		# owner explicitly; never report a fabricated animation completion.
		show_round(0)
	_shown_round = round_number
	_shown_round_serial = presentation_serial
	_round_transition_complete = false
	var number := source_node(153, "Digits") as RocoEdgeOfficialRoundDigits
	if number != null:
		number.set_number(round_number)
	group.visible = true
	var animation := get_node_or_null("OfficialRoundAnimation") as AnimationPlayer
	if animation != null:
		animation.stop()
		animation.play("OfficialRound")
	var transition := get_node("OfficialRoundTransition") as AnimationPlayer
	transition.stop()
	transition.play("OfficialRoundTransition")


func _on_round_transition_finished(animation_name: StringName) -> void:
	if animation_name == &"OfficialRoundTransition":
		# Hiding the group can synchronously wake the next round. Retain the
		# completed animation's owner before any such reentrant scene callbacks.
		var finished_round := _shown_round
		var finished_serial := _shown_round_serial
		_round_transition_complete = true
		var group := source_node(11) as Control
		if group != null:
			group.visible = false
		round_progress.emit(finished_round, finished_serial, RoundProgress.TRANSITION_FINISHED)
		visual_progress.emit()


func _exit_tree() -> void:
	bind(null)


func source_node(source_id: int, child := "") -> Node:
	var node: Control = _nodes.get(source_id)
	return node.get_node_or_null(child) if node != null and not child.is_empty() else node


func retire_hover() -> void:
	_hover.hide_all()
	_hide_property_tip()


func _retire_hidden_hover() -> void:
	if not is_visible_in_tree():
		retire_hover()


func _ensure_property_tips() -> Control:
	if _property_tips != null:
		return _property_tips
	if _property_tips_slot == null:
		return null
	_property_tips = _property_tips_slot.ensure_mounted() as Control
	return _property_tips


func _show_property_tip(source_id: int) -> void:
	if not _input_context().battle_controls():
		_hide_property_tip()
		return
	_hover.hide_all()
	var property_id: int = _property_ids.get(source_id, 0)
	if property_id < 1 or property_id > 21:
		_hide_property_tip()
		return
	var tips := _ensure_property_tips()
	if tips == null:
		_hide_property_tip()
		return
	var position_x := 111.5 if source_id == 97 else 155.5 if source_id == 98 else 943.5 if source_id == 104 else 899.5
	_property_tip_host.position = Vector2(position_x, 43.5)
	_property_tip_host.visible = tips.show_property(property_id)
	_hovered_property_source = source_id if _property_tip_host.visible else -1


func _hide_property_tip(source_id := -1) -> void:
	if source_id >= 0 and source_id != _hovered_property_source:
		return
	_hovered_property_source = -1
	if _property_tips != null:
		_property_tips.hide_property()
	_property_tip_host.visible = false


func _on_property_input(event: InputEvent, source_id: int) -> void:
	if event is InputEventScreenTouch:
		if event.pressed:
			_show_property_tip(source_id)
		else:
			_hide_property_tip(source_id)
	elif event is InputEventMouseMotion and (event as InputEventMouseMotion).button_mask == 0:
		if _hovered_property_source != source_id:
			_show_property_tip(source_id)


func show_side(
	side: RocoEdgeCombatReadView.ReadSide,
	my_side: bool,
	active: RocoEdgeCombatReadView.ActiveSpirit,
	show_capture_probability := true
) -> void:
	var has_side := side != null
	var display: RocoEdgeCombatReadView.SideDisplay = side.display if side != null else null
	# These active H5 decorations are outside playerInfo in the prefab. Keep
	# their authored art with the corresponding side instead of leaving them
	# hidden in the static projection.
	for source_id: int in ([99] if my_side else [106]):
		var decoration := source_node(source_id) as Control
		if decoration != null:
			decoration.visible = has_side
	var player_name := _own_name if my_side else _rival_name
	var nickname := side.nickname.strip_edges() if side != null else ""
	player_name.text = nickname
	player_name.tooltip_text = nickname
	player_name.visible = has_side and not nickname.is_empty() and _hud_show(&"names")
	_apply_avatar_chrome_visibility()
	var capture_stars := source_node(110 if my_side else 111) as Control
	if capture_stars != null:
		capture_stars.visible = has_side and show_capture_probability and _hud_show(&"capture_stars")
	var level_art := source_node(116 if my_side else 114) as Control
	if level_art != null:
		level_art.visible = active != null
	for source_id: int in ([38, 93] if my_side else [50, 100]):
		var backing := source_node(source_id) as Control
		if backing != null:
			backing.visible = has_side
	var spirits: Array[RocoEdgeCombatReadView.Spirit] = []
	if side != null:
		spirits = side.spirits
	for slot in range(6):
		var marker := source_node((40 if my_side else 52) + slot) as Control
		if marker == null:
			continue
		var spirit: RocoEdgeCombatReadView.Spirit = spirits[slot] if slot < spirits.size() else null
		marker.visible = has_side
		var state_index := 0
		if spirit != null:
			state_index = 3 if active != null and slot + 1 == active.position else (1 if spirit.current_hp <= 0 else 2)
		(marker.get_node("Artwork") as CanvasItem).visible = state_index == 0
		for frame_index in range(1, 4):
			var state_art := marker.get_node_or_null("State%d" % frame_index) as CanvasItem
			if state_art != null:
				state_art.visible = state_index == frame_index
	var show_intimacy := _hud_show(&"intimacy")
	var intimacy: RocoEdgeCombatReadView.Intimacy = active.spirit.intimacy if active != null else null
	var intimacy_icon := source_node(21 if my_side else 23) as Control
	var intimacy_value := source_node(64 if my_side else 65) as Control
	if intimacy_icon != null:
		intimacy_icon.visible = active != null and show_intimacy
		var frame := 0
		if intimacy != null:
			match intimacy.kind.kind():
				RocoEdgeCombatHistoryIntimacy.FRIENDLY: frame = 1
				RocoEdgeCombatHistoryIntimacy.CLOSE: frame = 2
				RocoEdgeCombatHistoryIntimacy.INSEPARABLE: frame = 3
				RocoEdgeCombatHistoryIntimacy.SOULMATE: frame = 4
				RocoEdgeCombatHistoryIntimacy.NEVER_LEAVE: frame = 5
		(intimacy_icon.get_node("Artwork") as CanvasItem).visible = frame == 0
		for frame_index in range(1, 6):
			var state_art := intimacy_icon.get_node_or_null("State%d" % frame_index) as CanvasItem
			if state_art != null:
				state_art.visible = frame == frame_index
	var show_intimacy_value := false
	var intimacy_value_text := ""
	if intimacy is RocoEdgeCombatReadView.IntimacyProgress:
		var progress := intimacy as RocoEdgeCombatReadView.IntimacyProgress
		var closeness := clampi(progress.closeness, 0, 100)
		if closeness > 0:
			show_intimacy_value = true
			intimacy_value_text = str(closeness)
	elif intimacy is RocoEdgeCombatReadView.IntimacyUnknown:
		var unknown := intimacy as RocoEdgeCombatReadView.IntimacyUnknown
		if unknown.affiliation == 0:
			var closeness := mini(unknown.closeness, 100)
			if closeness > 0:
				show_intimacy_value = true
				intimacy_value_text = str(closeness)
	if intimacy_value != null:
		var value_label := intimacy_value.get_node_or_null("Text") as Label
		if value_label != null:
			value_label.text = intimacy_value_text
	_hover.set_intimacy(166 if my_side else 168, intimacy)
	(source_node(166 if my_side else 168) as Control).visible = active != null and show_intimacy
	if intimacy_value != null:
		intimacy_value.visible = active != null and show_intimacy and show_intimacy_value
	var head := source_node(39 if my_side else 51) as Control
	if head != null:
		head.visible = active != null
		var portrait := head.get_node_or_null("Portrait") as RocoEdgeOfficialRemoteImage
		if portrait != null and active != null and active.spirit.spirit_id > 0:
			var icon_id := active.spirit.skin_id if active.spirit.skin_id > 0 else active.spirit.spirit_id
			portrait.load_key(RocoEdgeResourceKey.spirit_icon(icon_id))
	for slot in range(4):
		var pp_icon := source_node((46 if my_side else 58) + slot) as Control
		if pp_icon == null:
			continue
		pp_icon.visible = false
	var properties: Array[RocoEdgeCombatReadView.Property] = []
	if active != null:
		properties = active.spirit.properties
	for slot in range(2):
		var source_id := (97 if my_side else 104) + slot
		var property_node := source_node(source_id) as Control
		if property_node == null:
			continue
		var property: RocoEdgeCombatReadView.Property = properties[slot] if slot < properties.size() else null
		var property_id := property.id if property != null else 0
		property_node.visible = property_id > 0
		if property_node.visible:
			_property_ids[source_id] = property_id
			property_node.tooltip_text = (property.name if not property.name.is_empty() else "属性") if property_id > 21 else ""
			(property_node.get_node("RemoteIcon") as RocoEdgeOfficialRemoteImage).load_key(RocoEdgeResourceKey.property_icon(property_id))
			if _hovered_property_source == source_id:
				_show_property_tip(source_id)
		else:
			_property_ids.erase(source_id)
			_hide_property_tip(source_id)
	var show_equipment := _hud_show(&"equipment")
	var equipments: Array[RocoEdgeCombatReadView.Equipment] = []
	if active != null:
		equipments = active.spirit.equipments
	for slot in range(3):
		var equipment_node := source_node((74 if my_side else 80) + slot) as Control
		if equipment_node == null:
			continue
		var equipment: RocoEdgeCombatReadView.Equipment = equipments[slot] if slot < equipments.size() else null
		equipment_node.visible = active != null and show_equipment
		var equipment_icon := equipment_node.get_node("RemoteIcon") as RocoEdgeOfficialRemoteImage
		var has_equipment := active != null and equipment != null and equipment.equipment_id > 0
		equipment_icon.visible = has_equipment and show_equipment
		equipment_node.tooltip_text = ""
		if has_equipment:
			equipment_icon.load_key(RocoEdgeResourceKey.equipment_icon(equipment.equipment_type, equipment.equipment_id))
		else:
			equipment_icon.show_local(null)
		var equipment_bg := source_node((118 if my_side else 132) + slot) as Control
		if equipment_bg != null:
			equipment_bg.visible = active != null and show_equipment and not has_equipment
		_hover.set_equipment((74 if my_side else 80) + slot, equipment, slot)
	var guard := source_node(77 if my_side else 83) as Control
	var guardian: RocoEdgeCombatReadView.GuardianStats = (
		display.guardian_pet if display != null else null
	)
	if guard != null:
		guard.visible = active != null and show_equipment
		(source_node(121 if my_side else 135) as Control).visible = guard.visible
		guard.tooltip_text = ""
		_hover.set_guardian(77 if my_side else 83, guardian)
	var bloodline := source_node(78 if my_side else 84) as Control
	var bloodline_value: RocoEdgeCombatReadView.Bloodline = (
		active.spirit.bloodline if active != null else null
	)
	if bloodline != null:
		bloodline.visible = active != null and show_equipment
		var bloodline_icon := bloodline.get_node("RemoteIcon") as RocoEdgeOfficialRemoteImage
		var has_bloodline := active != null and bloodline_value != null and bloodline_value.id > 0
		bloodline_icon.visible = active != null
		bloodline.tooltip_text = ""
		if has_bloodline:
			var icon_id := DORMANT_BLOODLINE_ICON_ID if bloodline_value.raw_level <= 0 else bloodline_value.id
			bloodline_icon.load_key(RocoEdgeResourceKey.bloodline_icon(icon_id))
		elif active != null:
			bloodline_icon.show_local(BLOODLINE_FALLBACK_ICON)
		else:
			bloodline_icon.show_local(null)
	_hover.set_bloodline(78 if my_side else 84, bloodline_value)
	_show_original_hp(active, my_side)


func _show_original_hp(active: RocoEdgeCombatReadView.ActiveSpirit, my_side: bool) -> void:
	var side_key := "my" if my_side else "rival"
	var ids := [94, 95, 96] if my_side else [101, 102, 103]
	var bars: Array[Control] = []
	for source_id: int in ids:
		var bar := source_node(source_id) as Control
		if bar != null:
			bar.visible = active != null
			bars.append(bar.get_node_or_null("Clip") as Control)
	if active == null or bars.size() != 3 or bars.any(func(bar: Control) -> bool: return bar == null):
		_kill_hp_tween(side_key)
		_hp_bar_actors.erase(side_key)
		_hp_bar_targets.erase(side_key)
		return
	var max_hp := active.spirit.max_hp
	var ratio := clampf(float(active.current_hp) / float(max_hp), 0.0, 1.0) if max_hp > 0 else 0.0
	var actor := "%d:%d" % [active.position, active.spirit.spirit_id]
	var previous := float(_hp_bar_targets.get(side_key, ratio))
	if _hp_bar_actors.get(side_key) != actor:
		_kill_hp_tween(side_key)
		_hp_bar_actors[side_key] = actor
		_hp_bar_targets[side_key] = ratio
		for bar in bars:
			_set_hp_fill(bar, ratio, my_side)
		bars[0].visible = false
		bars[1].visible = false
		bars[2].visible = true
		return
	if is_equal_approx(previous, ratio):
		return
	_kill_hp_tween(side_key)
	# H5 checkHpBarTween starts every HP event from the last committed value.
	for bar in bars:
		_set_hp_fill(bar, previous, my_side)
	_hp_bar_targets[side_key] = ratio
	var prefix := "MyHp" if my_side else "RivalHp"
	var immediate: RocoEdgeAnimatedValue = get_node(prefix + "Immediate")
	var lag: RocoEdgeAnimatedValue = get_node(prefix + "Lag")
	var damaged := ratio < previous
	bars[0].visible = damaged
	bars[1].visible = not damaged
	var fast_bar: Control = bars[2] if damaged else bars[1]
	var slow_bar: Control = bars[0] if damaged else bars[2]
	var fast := func(value: float) -> void: _set_hp_fill(fast_bar, value, my_side)
	var slow := func(value: float) -> void: _set_hp_fill(slow_bar, value, my_side)
	var finish := func() -> void: bars[0].hide(); bars[1].hide()
	immediate.value_changed.connect(fast)
	lag.value_changed.connect(slow)
	lag.finished.connect(finish)
	_hp_bar_motion[side_key] = HpBarMotion.new(immediate, lag, fast, slow, finish)
	immediate.animate(previous, ratio, 0.2)
	lag.animate(previous, ratio, 0.4 + 0.8 * absf(ratio - previous))


func _kill_hp_tween(side_key: String) -> void:
	var motion: HpBarMotion = _hp_bar_motion.get(side_key)
	if motion == null: return
	motion.immediate.value_changed.disconnect(motion.fast)
	motion.lag.value_changed.disconnect(motion.slow)
	motion.lag.finished.disconnect(motion.finish)
	motion.immediate.reset(motion.immediate.value)
	motion.lag.reset(motion.lag.value)
	_hp_bar_motion.erase(side_key)


func _set_hp_fill(bar: Control, ratio: float, my_side: bool) -> void:
	var full := (bar.get_parent() as Control).size
	bar.size = Vector2(full.x * ratio, full.y)
	bar.position = Vector2(0 if my_side else full.x * (1.0 - ratio), 0)
	var artwork := bar.get_node("Artwork") as TextureRect
	# H5 ProgressBar resizes the SIMPLE sprite's whole quad. Cropping a fixed
	# full-width picture loses its rounded cap and applies trim offsets twice.
	artwork.scale = Vector2(1, ratio) if artwork.get_meta("hp_rotated") else Vector2(ratio, 1)


func show_weather(weather: RocoEdgeCombatReadView.Weather) -> void:
	if weather == null or weather.effect == null \
			or weather.effect.kind() == RocoEdgeCombatHistoryFieldEffect.NONE \
			or weather.remaining == null or weather.remaining.value <= 0:
		_render_weather(false, 0, 0, "", "")
		return
	_render_weather(
		true, weather.asset_id, weather.remaining.value, weather.name, weather.description
	)


func _render_weather(active: bool, asset_id: int, count: int, name: String, description: String) -> void:
	var weather_enabled := _hud_show(&"weather")
	var loader := source_node(169) as Control
	var display_asset: int = asset_id if (active and weather_enabled) else 0
	if loader != null:
		loader.visible = weather_enabled and not (display_asset in [0, 21, 100])
	var visible_asset := display_asset if loader != null and loader.visible else 0
	if _shown_weather_asset != visible_asset:
		if _weather_player != null:
			_weather_player.stop()
			_weather_player.hide()
		_weather_player = null
		_shown_weather_asset = 0
		if visible_asset > 0:
			var player := loader.get_node_or_null("WeatherSlots/Weather%d" % visible_asset) as RocoEdgeOfficialWeatherAnimation
			if player == null:
				push_error("官方天气场景缺少动画槽位：%d" % visible_asset)
				_shown_weather_asset = visible_asset
			elif not player.play_loop("Normal"):
				push_error("官方天气动画拒绝 Normal：%d" % visible_asset)
				_shown_weather_asset = visible_asset
			else:
				player.show()
				_weather_player = player
				_shown_weather_asset = visible_asset
	var tip := source_node(170) as Control
	if tip != null:
		tip.visible = active
		tip.tooltip_text = ""
		var hover_text := ""
		if active:
			hover_text = description if not description.is_empty() else name
			if count > 0:
				hover_text = "%s（剩余 %d 回合）" % [hover_text, count]
		_hover.set_weather(hover_text)
	var counter := source_node(66) as Control
	if counter == null:
		return
	counter.visible = count > 0
	var frame := clampi(count, 1, 8) - 1
	(counter.get_node("Artwork") as CanvasItem).visible = frame == 0
	for frame_index in range(1, 8):
		var art := counter.get_node_or_null("State%d" % frame_index) as CanvasItem
		if art != null:
			art.visible = frame == frame_index


func show_countdown(value: Variant, elapsed_seconds := 0.0, restart := false) -> void:
	var timer := source_node(20) as Control
	if timer == null:
		return
	var animation := get_node_or_null("OfficialCountdownAnimation") as AnimationPlayer
	var active := value is int and int(value) > 0
	if active and (not timer.visible or restart):
		timer.visible = true
		if animation != null:
			animation.play("OfficialCountdown")
			animation.seek(elapsed_seconds, true)
	elif not active and timer.visible:
		if animation != null:
			animation.stop()
			animation.seek(0.0, true)
		timer.visible = false


func show_buffs(
	my_active: RocoEdgeCombatReadView.ActiveSpirit,
	rival_active: RocoEdgeCombatReadView.ActiveSpirit,
	my_display: RocoEdgeCombatReadView.SideDisplay,
	rival_display: RocoEdgeCombatReadView.SideDisplay,
	hud: RocoEdgeCombatPlaybackHud = null
) -> void:
	# Field protections precede abnormal states; property stages remain last.
	var show_buffs := _hud_show(&"buffs")
	var show_numeric := _hud_show(&"stage_numeric_badges")
	var show_guard := _hud_show(&"guard_countdown")
	var my_present := _buffs_visible(hud.my()) if hud != null else not _withdrawn_buff_sides.has(157)
	var rival_present := _buffs_visible(hud.rival()) if hud != null else not _withdrawn_buff_sides.has(161)
	var my_guard_left := _own_guard_tracker.observe(_shown_round, my_active, my_display)
	var rival_guard_left := _rival_guard_tracker.observe(_shown_round, rival_active, rival_display)
	var my_rows := BuffRows.side_rows(
		my_active, my_display, hud.my() if hud != null else null,
		_withdrawn_buff_sides.has(157), show_buffs, show_numeric, my_guard_left, show_guard
	)
	var rival_rows := BuffRows.side_rows(
		rival_active, rival_display, hud.rival() if hud != null else null,
		_withdrawn_buff_sides.has(161), show_buffs, show_numeric, rival_guard_left, show_guard
	)
	_render_buff_flow(157, my_rows)
	_render_buff_flow(161, rival_rows)
	_show_marks(true, my_active if my_present else null)
	_show_marks(false, rival_active if rival_present else null)


func _apply_battle_marks_visibility() -> void:
	var hidden := _hud_prefs.hidden_mark_ids() if _hud_prefs != null else PackedStringArray()
	_own_marks.apply_display_preferences(RocoEdgeCombatMarkStrip.DisplayMode.TEXT_ONLY, hidden)
	_rival_marks.apply_display_preferences(RocoEdgeCombatMarkStrip.DisplayMode.TEXT_ONLY, hidden)
	if _hud_show(&"battle_marks"):
		_own_marks.show_marks(_own_marks_data)
		_rival_marks.show_marks(_rival_marks_data)
	else:
		var empty_marks: Array[RocoEdgeCombatReadMark] = []
		_own_marks.show_marks(empty_marks)
		_rival_marks.show_marks(empty_marks)


func _show_marks(own: bool, active: RocoEdgeCombatReadView.ActiveSpirit) -> void:
	var stored := _own_marks_data if own else _rival_marks_data
	stored.clear()
	if active != null:
		stored.assign(active.spirit.marks)
	var strip := _own_marks if own else _rival_marks
	if _hud_show(&"battle_marks"):
		strip.show_marks(stored)
	else:
		var empty_marks: Array[RocoEdgeCombatReadMark] = []
		strip.show_marks(empty_marks)


func _buffs_visible(slot: RocoEdgeCombatPlaybackHudSlot) -> bool:
	var bound := slot.bound_payload()
	return bound != null and bound.buffs().kind() == RocoEdgeCombatPlaybackHudBuffs.VISIBLE


func _field_effects(
	display: RocoEdgeCombatReadView.SideDisplay,
	guard_rounds_left: int = -1
) -> Array[RocoEdgeCombatReadView.BuffRow]:
	return BuffRows.field_effects(display, guard_rounds_left, _hud_show(&"guard_countdown"))


func _render_buff_flow(
	source_id: int, value: Array[RocoEdgeCombatReadView.BuffRow]
) -> void:
	var loader := source_node(source_id) as Control
	if loader == null:
		return
	var flow := loader.get_node_or_null("BuffRows/StatusFlow") as HFlowContainer
	if flow == null:
		return
	var rows: Array[RocoEdgeCombatReadView.BuffRow] = []
	rows.assign(value)
	if _buff_signatures.has(source_id) and _buff_signatures[source_id].same_content(rows):
		loader.visible = _hud_show(&"buffs") and not rows.is_empty()
		return
	_buff_signatures[source_id] = BuffSignature.new(rows)
	var slots := flow.get_children()
	for child in slots:
		child.hide()
	loader.visible = false
	var shown := 0
	for row: RocoEdgeCombatReadView.BuffRow in rows:
		var row_name := row.name.strip_edges()
		if row_name.is_empty():
			continue
		var icon_key := row.icon
		if not BuffRows.BUFF_ICONS.has(icon_key):
			push_error("Unknown combat buff icon: %s" % icon_key)
			continue
		if shown >= slots.size():
			push_error("Scene-authored combat buff capacity exceeded")
			return
		var badge := slots[shown] as TextureRect
		shown += 1
		badge.set_meta("buff_icon", icon_key)
		badge.show()
		var shield_bubble := badge.get_node_or_null("ShieldBubble") as PanelContainer
		var corner_badge := badge.get_node_or_null("CornerBadge") as PanelContainer
		var use_shield_bubble := (
			icon_key == "shield"
			and row.shield_value > 0
			and _hud_show(&"shield_bubble")
			and shield_bubble != null
		)
		badge.texture = BuffRows.BUFF_ICONS[icon_key]
		badge.custom_minimum_size = Vector2(H5_BUFF_ICON_SIZE, H5_BUFF_ICON_SIZE)
		if use_shield_bubble:
			var shield_text := str(row.shield_value)
			shield_bubble.show()
			var shield_label := shield_bubble.get_node_or_null("Value") as Label
			if shield_label != null:
				shield_label.text = shield_text
				var shield_font_px := 14 if shield_text.length() <= 2 else (12 if shield_text.length() == 3 else 10)
				shield_label.add_theme_font_size_override("font_size", shield_font_px)
		elif shield_bubble != null:
			shield_bubble.hide()
		badge.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		badge.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		badge.mouse_filter = Control.MOUSE_FILTER_PASS
		if corner_badge != null:
			if not use_shield_bubble and not row.badge_text.is_empty():
				_apply_corner_badge(corner_badge, row.badge_text, row.badge_tone)
				corner_badge.show()
			else:
				corner_badge.hide()
		_hover.bind_buff(badge, row.description if not row.description.is_empty() else row_name)
	loader.visible = _hud_show(&"buffs") and shown > 0


func _apply_corner_badge(corner_badge: PanelContainer, text: String, tone: int) -> void:
	var style_holder_name := (
		"BuffBadgeStyleNeg"
		if tone == RocoEdgeCombatReadView.BuffRow.BadgeTone.NEGATIVE
		else "BuffBadgeStylePos"
	)
	var holder := get_node_or_null(style_holder_name) as PanelContainer
	if holder != null:
		corner_badge.add_theme_stylebox_override("panel", holder.get_theme_stylebox("panel"))
	var label := corner_badge.get_node_or_null("Text") as Label
	if label != null:
		label.text = text
		label.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 1.0))


var _log_preview_bbcode := ""


func show_combat_log(value: RocoEdgeCombatLogDisplayBook) -> void:
	_log_view.set_log_book(value)
	if not _log_view.populated():
		_log_expanded = false
	var summary := source_node(86) as Control
	if summary != null:
		var text := summary.get_node_or_null("Text") as RichTextLabel
		if text != null:
			var next_bbcode := _log_view.preview_bbcode()
			if next_bbcode != _log_preview_bbcode or text.text != next_bbcode:
				_log_preview_bbcode = next_bbcode
				text.text = next_bbcode
	_apply_combat_log_visibility()


func _toggle_combat_log() -> void:
	if not _log_view.populated():
		return
	_log_expanded = not _log_expanded
	_apply_combat_log_visibility()


func _apply_combat_log_visibility() -> void:
	var populated := _log_view.populated()
	var show_summary := _hud_show(&"summary")
	_refresh_prompt()
	var expand_btn := source_node(32) as Control
	if expand_btn != null: expand_btn.visible = populated and show_summary and not _log_expanded
	for source_id: int in [86, 146]:
		var compact := source_node(source_id) as Control
		if compact != null: compact.visible = populated and show_summary
	for source_id: int in [87, 149]:
		var expanded := source_node(source_id) as Control
		if expanded != null: expanded.visible = populated and _log_expanded
