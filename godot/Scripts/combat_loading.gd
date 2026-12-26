extends Control
class_name RocoEdgeCombatLoading

signal pk_cancel_requested
var _pk_cancel_pending := false

## H5 LoadingResUILogic_1600 artwork. Rust supplies the battle facts and phase.
## Our bar reports actual local preparation; the peer bar is the requested
## full-width waiting indicator, not a measured remote download percentage.

@onready var _own_name: Label = $OwnName
@onready var _rival_name: Label = $RivalName
@onready var _own_loading: Label = $OwnLoading
@onready var _rival_loading: Label = $RivalLoading
@onready var _status: Label = $OwnLoading/LoadingStatus
@onready var _pk_intro: Control = $OriginalDetails/H5_18_ani_pk
@onready var _pk_animation: AnimationPlayer = $OriginalDetails/OfficialPkAnimation
@onready var _pk_lighting_root: Control = $OriginalDetails/H5_19_ani_pk_lighting
@onready var _pk_background_animation: AnimationPlayer = $OriginalDetails/OfficialPkBackgroundAnimation
@onready var _pk_lighting_animation: AnimationPlayer = $OriginalDetails/OfficialPkLightingAnimation

## The authored VS intro starts only after this screen's deferred art has
## settled, and its two source atlases are created before the first visible swap:
## the 19-frame 60 Hz clip would otherwise compete with the first image uploads
## and stutter exactly where the versus artwork appears. The wait is bounded so a
## late upload cannot hold the authored clip forever.
const INTRO_WARM_DEADLINE_MSEC := 1500
const INTRO_WARM_HARD_DEADLINE_MSEC := 4500

var _intro_started := false
var _intro_pending := false
var _intro_epoch := 0
var _intro_deadline := 0
var _intro_hard_deadline := 0
var _intro_warm_observations := 0
var _intro_atlases_warmed := false
# dynamic: the root-owned deferred-image manager is not part of the login-safe
# battle stage port; a test may supply any object with is_subtree_ready().
var _deferred_ui: Variant = null
@onready var _slide: AnimationPlayer = $SlidePlayback
var _authored_positions: Dictionary[int, Vector2] = {}
var _local_progress: Dictionary[String, Vector2i] = {}
var _progress_targets: Dictionary[String, float] = {}
var _progress_display: Dictionary[String, float] = {}
var _own_base_name := "我方"
var _rival_base_name := "对方"
var _own_rating_text := ""
var _rival_rating_text := ""



func _ready() -> void:
	$CancelPvpWaiting.pressed.connect(_request_pk_cancel)
	for parent: Node in [self, $OriginalDetails]:
		for node: Node in parent.get_children():
			if node is Control and node.has_meta("source_node"):
				_authored_positions[int(node.get_meta("source_node"))] = node.position
	$MyProgress.value_changed.connect(_paint_progress.bind("my"))
	$RivalProgress.value_changed.connect(_paint_progress.bind("rival"))
	_slide.animation_finished.connect(_on_slide_animation_finished)
	visibility_changed.connect(_on_visibility_changed)
	_pk_animation.animation_finished.connect(_on_pk_animation_finished)

func set_pk_cancel_available(available: bool) -> void:
	$CancelPvpWaiting.visible = available
	if not available: _pk_cancel_pending = false
	RocoEdgeOfficialTextureButton.set_disabled_state($CancelPvpWaiting, _pk_cancel_pending)

func pk_cancel_failed(message: String) -> void:
	_pk_cancel_pending = false
	RocoEdgeOfficialTextureButton.set_disabled_state($CancelPvpWaiting, false)
	show_status_message(message)

func pk_cancel_completed() -> void:
	_pk_cancel_pending = false
	RocoEdgeOfficialTextureButton.set_disabled_state($CancelPvpWaiting, false)

func _request_pk_cancel() -> void:
	if _pk_cancel_pending: return
	_pk_cancel_pending = true
	RocoEdgeOfficialTextureButton.set_disabled_state($CancelPvpWaiting, true)
	show_status_message("正在取消战斗等待…")
	pk_cancel_requested.emit()


func bind_role_previews(host: Variant) -> void:
	$OriginalDetails/H5_44_iconMc_1/OwnRolePreview.bind(host)
	$OriginalDetails/H5_46_iconMc_2/RivalRolePreview.bind(host)


func show_role_preview(own: bool, detail: RocoEdgeRoleDetail) -> void:
	var preview: RocoEdgeOfficialRolePreview = $OriginalDetails/H5_44_iconMc_1/OwnRolePreview if own else $OriginalDetails/H5_46_iconMc_2/RivalRolePreview
	preview.show_detail(detail)
	preview.get_parent().show()

func show_recorded_role(own: bool, appearance: RocoEdgeRecordedRoleAppearance) -> void:
	var preview: RocoEdgeOfficialRolePreview = $OriginalDetails/H5_44_iconMc_1/OwnRolePreview if own else $OriginalDetails/H5_46_iconMc_2/RivalRolePreview
	preview.show_recorded(appearance)
	preview.get_parent().show()


func clear_role_previews() -> void:
	$OriginalDetails/H5_44_iconMc_1/OwnRolePreview.clear()
	$OriginalDetails/H5_46_iconMc_2/RivalRolePreview.clear()
	_own_rating_text = ""
	_rival_rating_text = ""
	_own_name.tooltip_text = ""
	_rival_name.tooltip_text = ""
	_apply_side_name(true)
	_apply_side_name(false)


func show_player_rating(own: bool, rating: RocoEdgeObservedPlayerRating, prefer_peak := false) -> void:
	var badge := rating.badge_text(prefer_peak) if rating != null else ""
	var tip := rating.tooltip_text() if rating != null else ""
	if own:
		_own_rating_text = badge
		_own_name.tooltip_text = tip
	else:
		_rival_rating_text = badge
		_rival_name.tooltip_text = tip
	_apply_side_name(own)


func _apply_side_name(own: bool) -> void:
	var name_label := _own_name if own else _rival_name
	var base := _own_base_name if own else _rival_base_name
	var badge := _own_rating_text if own else _rival_rating_text
	name_label.text = "%s · %s" % [base, badge] if not badge.is_empty() else base


func show_role_unavailable(own: bool, message: String) -> void:
	var preview: RocoEdgeOfficialRolePreview = $OriginalDetails/H5_44_iconMc_1/OwnRolePreview if own else $OriginalDetails/H5_46_iconMc_2/RivalRolePreview
	preview.show_unavailable(message)
	preview.get_parent().show()


func show_snapshot(view: RocoEdgeCombatReadView, phase: int) -> void:
	if not _intro_started:
		_request_intro()
	_show_side(view.my_side, true)
	_show_side(view.rival_side, false)
	_render_progress("my")
	_render_progress("rival")
	var own: Vector2i = _local_progress.get("my", Vector2i.ZERO)
	var ready := own.y > 0 and own.x >= own.y
	_status.text = "等待对方加载" if ready or phase == RocoEdgeCombatPhase.WAITING_SERVER_OPENING_RELEASE else "加载中"
	_status.tooltip_text = ""
	_status.visible = true


## Attach the root-owned deferred-image owner so the intro can wait for the
## screen's authored art instead of playing underneath its uploads.
func set_deferred_ui(owner: Variant) -> void:
	_deferred_ui = owner


## Load the intro's source atlases without starting the clip. The idle entry
## warm calls this before the first battle, so the first visible entry does not
## import them on the frame it wants to start; repeated calls are cheap once the
## atlas RIDs exist.
func warm_intro_artwork() -> void:
	_warm_intro_frames()


## Present the settled page without replaying the authored VS intro. The entry
## cover already showed this exact state before the synchronous stage mount, so
## restarting the intro would visibly reset the screen. An entry without that
## cover still gets the authored intro: hiding the page resets this state.
func present_settled_entry() -> void:
	if _intro_started: return
	_cancel_intro_warm()
	_intro_started = true
	_intro_epoch += 1
	_pk_intro.visible = false
	_pk_lighting_root.visible = true
	$ani_pk_bg_20.visible = false
	$ani_pk_lighting_21.visible = false
	_slide.play(&"RESET")
	_slide.advance(0)
	_slide.stop()
	_pk_background_animation.play("OfficialPkBackground")
	_pk_background_animation.seek(0.0, true)
	_pk_lighting_animation.play("OfficialPkLighting")
	_pk_lighting_animation.seek(0.0, true)


func _request_intro() -> void:
	if _intro_started or _intro_pending: return
	_intro_pending = true
	_intro_epoch += 1
	# A snapshot can arrive before the owning stage becomes visible. Keep
	# that intent without starting playback or spending the visible deadline.
	if is_visible_in_tree(): _begin_intro_warm()


func _begin_intro_warm() -> void:
	if _deferred_ui == null:
		_start_intro()
		return
	var started := Time.get_ticks_msec()
	_intro_deadline = started + INTRO_WARM_DEADLINE_MSEC
	_intro_hard_deadline = started + INTRO_WARM_HARD_DEADLINE_MSEC
	_intro_warm_observations = 0
	_advance_intro_warm()


func _advance_intro_warm() -> void:
	if not _intro_pending or not is_visible_in_tree(): return
	# Visibility can wake more deferred consumers after our initial check.
	# Recheck the gate even after the atlas warm-up frame, preserving the
	# original deadline so a changing roster cannot postpone the clip forever.
	_intro_warm_observations += 1
	var deadline_expired := RocoEdgeDisplayPacing.load_deadline_expired(
		_intro_deadline, _intro_warm_observations, Time.get_ticks_msec(), _intro_hard_deadline)
	if _intro_art_ready() or deadline_expired:
		if _intro_atlases_warmed:
			_start_intro()
			return
		_warm_intro_frames()
		_intro_atlases_warmed = true
	get_tree().process_frame.connect(_advance_intro_warm, CONNECT_ONE_SHOT)


func _cancel_intro_warm() -> void:
	if is_inside_tree() and get_tree().process_frame.is_connected(_advance_intro_warm):
		get_tree().process_frame.disconnect(_advance_intro_warm)
	_intro_pending = false
	_intro_warm_observations = 0
	_intro_atlases_warmed = false


func _exit_tree() -> void:
	_cancel_intro_warm()


## The 19 authored frames come from two large official atlases. Asking for each
## frame's atlas RID here decodes and creates them while this screen is static,
## instead of dropping a frame at the first visible swap.
func _warm_intro_frames() -> void:
	var intro := _pk_animation.get_animation(&"OfficialPkIntro")
	if intro == null:
		return
	for track in range(intro.get_track_count()):
		if intro.track_get_type(track) != Animation.TYPE_VALUE:
			continue
		if not str(intro.track_get_path(track)).ends_with("Artwork:texture"):
			continue
		for key in range(intro.track_get_key_count(track)):
			var value: Variant = intro.track_get_key_value(track, key)
			var frame := value as Texture2D
			if frame != null:
				frame.get_rid()


func _intro_art_ready() -> bool:
	if _deferred_ui == null or not is_instance_valid(_deferred_ui):
		return true
	return bool(_deferred_ui.is_subtree_ready(self))


func _start_intro() -> void:
	_intro_pending = false
	_intro_started = true
	$ani_pk_bg_20.visible = false
	$ani_pk_lighting_21.visible = false
	_pk_lighting_root.visible = false
	_reset_pk_lighting_animation()
	_pk_intro.visible = true
	_pk_animation.play("OfficialPkIntro")
	_slide.play(&"Slide")


func _on_slide_animation_finished(animation_name: StringName) -> void:
	if animation_name != &"Slide" or not is_visible_in_tree():
		return
	for side: String in ["my", "rival"]:
		_paint_progress(float(_progress_display.get(side, 0.0)), side)

func _on_pk_animation_finished(animation: StringName) -> void:
	if animation != &"OfficialPkIntro":
		return
	_pk_intro.visible = false
	_pk_lighting_root.visible = true
	_pk_background_animation.play("OfficialPkBackground")
	_pk_background_animation.seek(0.0, true)
	_pk_lighting_animation.play("OfficialPkLighting")
	_pk_lighting_animation.seek(0.0, true)


func _reset_pk_lighting_animation() -> void:
	_pk_background_animation.stop()
	_pk_background_animation.play("OfficialPkBackground")
	_pk_background_animation.seek(0.0, true)
	_pk_background_animation.stop()
	_pk_lighting_animation.stop()
	_pk_lighting_animation.play("OfficialPkLighting")
	_pk_lighting_animation.seek(0.0, true)
	_pk_lighting_animation.stop()


func _on_visibility_changed() -> void:
	if is_visible_in_tree():
		if _intro_pending: _begin_intro_warm()
		return
	_pk_cancel_pending = false
	RocoEdgeOfficialTextureButton.set_disabled_state($CancelPvpWaiting, false)
	_intro_epoch += 1
	_cancel_intro_warm()
	_intro_started = false
	_local_progress.clear()
	$MyProgress.reset(0.0)
	$RivalProgress.reset(0.0)
	_progress_targets.clear()
	_progress_display.clear()
	_slide.play(&"RESET")
	_slide.advance(0)
	_slide.stop()
	_pk_animation.stop()
	_reset_pk_lighting_animation()
	_pk_intro.visible = false
	_pk_lighting_root.visible = false
	$ani_pk_bg_20.visible = false
	$ani_pk_lighting_21.visible = false
	for parent: Node in [self, $OriginalDetails]:
		for child: Node in parent.get_children():
			if child is Control and child.has_meta("source_node"):
				var source_id := int(child.get_meta("source_node"))
				if _authored_positions.has(source_id):
					child.position = _authored_positions[source_id]
	for side: String in ["my", "rival"]:
		_paint_progress(0.0, side)
		var marker := _progress_marker(side)
		if marker != null:
			marker.visible = false


func _show_side(side: RocoEdgeCombatReadView.ReadSide, own: bool) -> void:
	var base := side.nickname if side != null else ("我方" if own else "对方")
	if own:
		_own_base_name = base
	else:
		_rival_base_name = base
	_apply_side_name(own)
	var spirits: Array[RocoEdgeCombatReadView.Spirit] = []
	if side != null:
		spirits = side.spirits
	for slot in range(6):
		var node_id := (23 if own else 32) + slot
		var marker := $OriginalDetails.get_node_or_null("H5_%d_spirit_%d_%d" % [node_id, 1 if own else 2, slot]) as Control
		if marker == null:
			continue
		var spirit: RocoEdgeCombatReadView.Spirit = spirits[slot] if slot < spirits.size() else null
		marker.visible = true
		var frame := 0
		if spirit != null:
			frame = 1 if spirit.current_hp <= 0 else 2
		(marker.get_node("Artwork") as CanvasItem).visible = frame == 0
		(marker.get_node("State1") as CanvasItem).visible = frame == 1
		(marker.get_node("State2") as CanvasItem).visible = frame == 2


func show_local_resource_progress(side: String, completed: int, total: int) -> void:
	_local_progress[side] = Vector2i(completed, total)
	_render_progress(side)


func show_status_message(message: String) -> void:
	_status.text = message
	_status.tooltip_text = message
	_status.show()


func clear_status_message() -> void:
	_status.tooltip_text = ""
	_status.hide()


func _render_progress(side: String) -> void:
	var label := _own_loading if side == "my" else _rival_loading
	var progress: Vector2i = _local_progress.get(side, Vector2i.ZERO)
	var percent := clampi(floori(100.0 * progress.x / progress.y), 0, 100) if progress.y > 0 else 0
	if side == "rival": percent = 100
	label.text = "%d%%" % percent
	label.tooltip_text = "等待对方加载" if side == "rival" else "本地战斗资源 %d/%d" % [progress.x, progress.y] if progress.y > 0 else ""
	var ratio := float(percent) / 100.0
	if side == "rival":
		_progress_targets[side] = 1.0
		$RivalProgress.reset(1.0)
		_paint_progress(1.0, side)
		return
	if is_equal_approx(float(_progress_targets.get(side, -1.0)), ratio):
		return
	_progress_targets[side] = ratio
	var previous := float(_progress_display.get(side, 0.0))
	var animation: RocoEdgeAnimatedValue = $MyProgress if side == "my" else $RivalProgress
	animation.animate(previous, ratio, 0.24)


func _progress_marker(side: String) -> Control:
	return $OriginalDetails.get_node_or_null("H5_11_sp_s" if side == "my" else "H5_16_sp_s") as Control


func _paint_progress(ratio: float, side: String) -> void:
	_progress_display[side] = ratio
	var bar := $OriginalDetails.get_node("H5_10_bar" if side == "my" else "H5_15_bar") as Control
	var clip := bar.get_node("Clip") as Control
	var artwork := clip.get_node("Artwork") as TextureRect
	var length := float(clip.get_meta("progress_length"))
	var width := length * ratio
	bar.visible = ratio > 0.0
	clip.size = Vector2(width, 4)
	clip.position.x = 0.0 if side == "my" else -width
	artwork.position.x = float(artwork.get_meta("base_x")) if side == "my" else float(artwork.get_meta("base_x")) - (length - width)
	var marker := _progress_marker(side)
	if marker != null:
		marker.visible = visible
		var original: Vector2 = _authored_positions.get(11 if side == "my" else 16, marker.position)
		marker.position = Vector2(original.x + width if side == "my" else original.x - width, original.y)
