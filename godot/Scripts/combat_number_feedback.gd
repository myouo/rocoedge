extends Node2D
class_name RocoEdgeCombatNumberFeedback
signal completed
signal readable
signal presented

## GetLifeNumber.ts + NewStyleSprite_1600. The scene owns this node;
## DEAD_END can hide the pet body without hiding its damage numbers.
const TICK_SECONDS := 0.042
const SourceFont = preload("res://Scripts/source_number_font_owner.gd")
const DAMAGE_COLOR := Color8(204, 51, 0)
const RECOVERY_COLOR := Color8(68, 136, 0)
const MISS_COLOR := Color8(2, 160, 227)
const FAILURE_COLOR := Color8(253, 103, 36)
var _active := false
var _draw_pending := false
var _delay_start_pending := false
var _delay_seconds := 0.0
@onready var _motion: AnimationPlayer = $Motion
@onready var _delay: Timer = $SourceDelay
var _animation: StringName = &"Miss"
@export var layout_gap := 8.0
@onready var _legacy_font: Font = $Text.get_theme_font("font")
@onready var _legacy_font_size: int = $Text.get_theme_font_size("font_size")
@onready var _legacy_outline_size: int = $Text.get_theme_constant("outline_size")
@onready var _legacy_outline_color: Color = $Text.get_theme_color("font_outline_color")
@onready var _source_label: Label = $SourceText


func _ready() -> void:
	_motion.animation_finished.connect(_on_motion_finished)
	_delay.timeout.connect(_start_number)


func _on_motion_finished(_name: StringName) -> void:
	# If an ancestor hid the stage for the entire duration of the number
	# animation, `_on_number_drawn` kept deferring `presented`. Emit it before
	# `completed` so the presenter always reports HpNumberPresented prior to
	# dismissing the feedback.
	if _active and _draw_pending:
		if RenderingServer.frame_post_draw.is_connected(_on_number_drawn):
			RenderingServer.frame_post_draw.disconnect(_on_number_drawn)
		_draw_pending = false
		presented.emit()
	cancel()
	completed.emit()

enum Tone { DAMAGE, CRITICAL, HEAL, MISS, STATUS, FAILURE }


func _source_font_for_flash(text := "") -> FontVariation:
	var presenter := get_node_or_null("../../..")
	if presenter != null:
		var owner := presenter.get_node_or_null("SourceNumberFontOwner")
		if owner != null:
			var shared_font: FontVariation = owner.call("source_font", text)
			if shared_font is FontVariation:
				return shared_font

	# Standalone fixtures use the same immutable authored font assets.
	return SourceFont.font_for_text(text)

func show_hp(value: RocoEdgeCombatPlaybackHpFeedback, original := false, delay_override := -1) -> void:
	var delay_frames := value.start_delay_frames() if delay_override < 0 else delay_override
	var feedback: RocoEdgeCombatPlaybackVisibleHpKind = value.feedback()
	if feedback.kind() == RocoEdgeCombatPlaybackVisibleHpKind.RECOVERY:
		_show_number("+%d" % value.delta(), Tone.HEAL, original, delay_frames)
		return
	var damage := feedback.damage_payload()
	var prefix := ""
	match damage.relation().kind():
		RocoEdgeCombatDamageRelation.RESISTED: prefix = "抵抗" if original else "抵抗 "
		RocoEdgeCombatDamageRelation.STRONGLY_RESISTED: prefix = "抵抗" if original else "强力抵抗 "
		RocoEdgeCombatDamageRelation.EFFECTIVE: prefix = "克制" if original else "克制 "
		RocoEdgeCombatDamageRelation.STRONGLY_EFFECTIVE: prefix = "克制" if original else "强力克制 "
	_show_number("%s%d" % [prefix, value.delta()], Tone.CRITICAL if damage.critical() else Tone.DAMAGE, original, delay_frames)

func show_miss(original := false) -> void:
	_show_number("miss" if original else "MISS", Tone.MISS, original)

func show_immunity(original := false) -> void:
	_show_number("免疫" if original else "IMMUNE", Tone.STATUS, original)

func show_notice(value: RocoEdgeCombatPlaybackNoticeFeedback, original := false) -> void:
	var tone := Tone.STATUS
	match value.style().kind():
		RocoEdgeCombatPlaybackNoticeStyle.SUCCESS: tone = Tone.HEAL
		RocoEdgeCombatPlaybackNoticeStyle.FAILURE: tone = Tone.FAILURE
	_show_number(value.text(), tone, original)

func _show_number(text: String, tone: Tone, original := false, delay_frames := 0) -> void:
	cancel()
	_active = true
	$Text.text = text
	$Text.visible = not original
	_source_label.visible = false
	var label: Label = _source_label if original else $Text
	if original:
		_source_label.text = SourceFont.source_text(text, _source_label.size.x)
		_source_label.visible = true
	var critical := tone == Tone.CRITICAL
	# The source pulse is already in the shader; it is not a second parent scale.
	scale = Vector2.ONE if original else Vector2.ONE * (1.2 if critical else 1.0)
	var seed := float(randi() % 1000000)
	label.add_theme_font_override("font", _source_font_for_flash(label.text) if original else _legacy_font)
	label.add_theme_font_size_override("font_size", 20 if original else _legacy_font_size)
	label.add_theme_constant_override("outline_size", (3 if critical else 2) if original else _legacy_outline_size)
	label.add_theme_color_override("font_outline_color", (Color8(75, 38, 1) if critical else Color.WHITE) if original else _legacy_outline_color)
	label.add_theme_color_override("font_color", Color.WHITE if critical else DAMAGE_COLOR if tone == Tone.DAMAGE else RECOVERY_COLOR if tone == Tone.HEAL else FAILURE_COLOR if tone == Tone.FAILURE else MISS_COLOR)
	var material: ShaderMaterial = label.material
	material.set_shader_parameter("original_flash", original)
	material.set_shader_parameter("source_tone", 4 if critical else 1 if tone == Tone.DAMAGE else 2 if tone == Tone.HEAL else 3)
	material.set_shader_parameter("visual_seed", seed)
	material.set_shader_parameter("source_tick", 0.0)
	# H5 changes internal scale counters while moving but never reapplies them.
	# Only its initial critical scale is visible.
	hide()
	_animation = &"Damage" if tone in [Tone.DAMAGE, Tone.CRITICAL] else &"Recovery" if tone == Tone.HEAL else &"Miss"
	if original:
		_animation = &"OriginalFlash"
		if delay_frames > 1:
			# Arm after the next physics step. Starting a timer during the
			# first GPU draw otherwise charges pre-creation shader/upload time.
			_delay_seconds = float(delay_frames - 1) / 24.0
			_delay_start_pending = true
			get_tree().process_frame.connect(_start_delay, CONNECT_ONE_SHOT)
			return
	# GetLifeNumber draws the number in the same HIT callback that creates it: the
	# authored motion is its own start, with no local delay in front of it.
	_start_number()


func _start_number() -> void:
	show()
	_motion.play(_animation)
	_draw_pending = true
	RenderingServer.frame_post_draw.connect(_on_number_drawn, CONNECT_ONE_SHOT)

func _on_number_drawn() -> void:
	_draw_pending = false
	if not _active:
		return
	if is_visible_in_tree():
		presented.emit()
	else:
		# A transient ancestor visibility blip must not permanently lose the
		# presented receipt while this number is still active.
		_draw_pending = true
		RenderingServer.frame_post_draw.connect(_on_number_drawn, CONNECT_ONE_SHOT)


func _start_delay() -> void:
	_delay_start_pending = false
	if _active: _delay.start(_delay_seconds)


func layout_progress() -> float:
	return _motion.current_animation_position if _motion.is_playing() else 0.0


func layout_duration() -> float:
	return _motion.get_animation(_animation).length - layout_progress()


func layout_key_times() -> PackedFloat64Array:
	var result := PackedFloat64Array([0.0])
	var animation := _motion.get_animation(_animation)
	var progress := layout_progress()
	for index in animation.track_get_key_count(0):
		var time := animation.track_get_key_time(0, index) - progress
		if time >= 0.0: result.append(time)
	return result


func layout_vertical_bounds(at: float) -> Vector2:
	# Read the scene's discrete position track and actual label extent. This
	# measures a layout envelope without playing/advancing a second timeline.
	var animation := _motion.get_animation(_animation)
	var time := clampf(layout_progress() + at, 0.0, animation.length)
	var selected := 0
	for index in animation.track_get_key_count(0):
		if animation.track_get_key_time(0, index) > time: break
		selected = index
	var offset: Vector2 = animation.track_get_key_value(0, selected)
	var active_label: Label = _source_label if _source_label.visible else $Text
	var outline: float = active_label.get_theme_constant("outline_size")
	return Vector2((offset.y - outline) * scale.y, (offset.y + active_label.size.y + outline) * scale.y)


func cancel() -> void:
	if _draw_pending:
		if RenderingServer.frame_post_draw.is_connected(_on_number_drawn): RenderingServer.frame_post_draw.disconnect(_on_number_drawn)
		_draw_pending = false
	if _delay_start_pending:
		var tree := get_tree()
		if tree != null and tree.process_frame.is_connected(_start_delay): tree.process_frame.disconnect(_start_delay)
		_delay_start_pending = false
	_motion.stop()
	_delay.stop()
	hide()
	_active = false


func on_pool_reset() -> void:
	cancel()


func is_active() -> bool:
	return _active


func _on_readable() -> void:
	if _active: readable.emit()


func _exit_tree() -> void:
	cancel()
