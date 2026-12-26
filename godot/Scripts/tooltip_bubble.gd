extends Control
class_name RocoEdgeTooltipBubble

## The scene owns padding, scroll space and the bubble skin. Measure the actual
## wrapped RichTextLabel after container layout rather than estimating line counts.
enum Placement { ABOVE, ABOVE_CENTERED, SIDE, FOLLOW_MOUSE }

@onready var description: RichTextLabel = $Content/Scroll/Description
@onready var _content: MarginContainer = $Content
@onready var _scroll: ScrollContainer = $Content/Scroll
@onready var _arrow: TextureRect = $SkinNode/BubbleSkin/Arrow
@onready var _dismiss_delay: Timer = $DismissDelay
var _anchor: Control
var _placement := Placement.ABOVE
var _maximum_height := 700.0
var _minimum_height := 0.0
var _maximum_width := 248.0
var _minimum_width := 0.0
var _generation := 0
var _queued_generation := -1
var _anchor_binding := RocoEdgeHostBinding.new()


static func plain_text(value: String) -> String:
	value = value.replace("<br />", "\n").replace("<br/>", "\n").replace("<br>", "\n")
	if not value.contains("<"): return value
	var tags := RegEx.new()
	if tags.compile("<[^>]+>") == OK:
		value = tags.sub(value, "", true)
	return value


static func escape(value: String) -> String:
	return plain_text(value).replace("[", "[lb]")


static func skill_description(skill: RocoEdgeCombatReadView.Skill) -> String:
	var parts := PackedStringArray()
	for part: String in [skill.description, skill.description2]:
		var text := plain_text(part).strip_edges()
		if not text.is_empty(): parts.append(text)
	return "\n".join(parts)


## The archived skill only has the one description; the second prose field is a combat
## log shape, not a catalog shape, so the record gets its own entry point.
static func skill_record_description(skill: RocoEdgeCatalogSkill) -> String:
	return plain_text(skill.description).strip_edges()


func _ready() -> void:
	_scroll.resized.connect(_queue_fit)
	description.minimum_size_changed.connect(_queue_fit)
	_dismiss_delay.timeout.connect(_dismiss_if_outside)
	mouse_entered.connect(_dismiss_delay.stop)
	mouse_exited.connect(request_hide)
	_scroll.mouse_entered.connect(_dismiss_delay.stop)
	_scroll.mouse_exited.connect(request_hide)
	description.mouse_entered.connect(_dismiss_delay.stop)
	description.mouse_exited.connect(request_hide)
	_scroll.get_v_scroll_bar().mouse_entered.connect(_dismiss_delay.stop)
	_scroll.get_v_scroll_bar().mouse_exited.connect(request_hide)
	visibility_changed.connect(_on_visibility_changed)


func show_tip(anchor: Control, markup: String, maximum_width := 248.0, maximum_height := 700.0, minimum_height := 0.0, placement := Placement.ABOVE, minimum_width := 0.0) -> void:
	var same_anchor := is_for(anchor)
	if same_anchor and description.text == markup and _maximum_height == maximum_height and _minimum_height == minimum_height and _maximum_width == maximum_width and _minimum_width == minimum_width and _placement == placement:
		place()
		return
	if not same_anchor: _dismiss_delay.stop()
	_generation += 1
	if not same_anchor:
		_anchor_binding.disconnect_all()
		_anchor_binding.connect_to(anchor, &"visibility_changed", _on_anchor_visibility)
		_anchor_binding.connect_to(anchor, &"tree_exiting", close)
	_anchor = anchor
	_placement = placement
	_maximum_height = maximum_height
	_minimum_height = minimum_height
	_maximum_width = maximum_width
	_minimum_width = minimum_width
	description.text = markup
	var width := maximum_width
	if minimum_width > 0.0:
		description.autowrap_mode = TextServer.AUTOWRAP_OFF
		var padding := _content.get_theme_constant("margin_left") + _content.get_theme_constant("margin_right")
		width = clampf(description.get_content_width() + padding + _scroll.get_v_scroll_bar().get_combined_minimum_size().x, minimum_width, maximum_width)
		description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	size.x = minf(width, _safe_rect().size.x - 16.0)
	_scroll.scroll_vertical = 0
	oversampling_with_scale = CanvasItem.OVERSAMPLING_WITH_SCALE_ENABLED
	description.oversampling_with_scale = CanvasItem.OVERSAMPLING_WITH_SCALE_ENABLED
	visible = true
	_queue_fit()


func is_for(anchor: Control) -> bool:
	return visible and _anchor == anchor


func _queue_fit() -> void:
	if not visible or _queued_generation == _generation: return
	_queued_generation = _generation
	_fit.call_deferred(_generation)


func _fit(generation: int) -> void:
	if _queued_generation == generation: _queued_generation = -1
	if generation != _generation or not visible: return
	if not is_instance_valid(_anchor) or not _anchor.is_visible_in_tree():
		close()
		return
	var safe := _safe_rect()
	var arrow_space := -_content.offset_bottom
	var maximum := minf(_maximum_height + arrow_space, safe.size.y - 16.0)
	if _placement in [Placement.ABOVE, Placement.ABOVE_CENTERED]:
		var cell := _anchor_rect()
		maximum = minf(maximum, maxf(cell.position.y - safe.position.y - 11.0, safe.end.y - cell.end.y - 11.0))
	maximum = maxf(32.0, maximum)
	var padding := _content.get_theme_constant("margin_top") + _content.get_theme_constant("margin_bottom")
	var content_height := maxf(description.get_content_height(), description.get_combined_minimum_size().y)
	size.y = clampf(ceilf(content_height) + padding + arrow_space, minf(_minimum_height + arrow_space, maximum), maximum)
	place()


func _safe_rect() -> Rect2:
	var parent := get_parent() as Control
	var canvas: Node = parent
	while canvas != null:
		if canvas is Control and canvas.size.is_equal_approx(RocoEdgeDesignCanvas.SIZE):
			return (parent.get_global_transform().affine_inverse() * canvas.get_global_transform()) * Rect2(Vector2.ZERO, canvas.size)
		canvas = canvas.get_parent()
	return Rect2(Vector2.ZERO, RocoEdgeDesignCanvas.SIZE)


func _anchor_rect() -> Rect2:
	var parent := get_parent() as Control
	return (parent.get_global_transform().affine_inverse() * _anchor.get_global_transform()) * Rect2(Vector2.ZERO, _anchor.size)


func place() -> void:
	if not is_instance_valid(_anchor) or not visible: return
	var safe := _safe_rect()
	var cell := _anchor_rect()
	var point: Vector2
	var below := false
	var arrow_x := cell.get_center().x
	match _placement:
		Placement.SIDE:
			point = Vector2(cell.position.x - size.x - 12.0, cell.position.y)
			if point.x < safe.position.x + 8.0: point.x = cell.end.x + 12.0
		Placement.FOLLOW_MOUSE:
			var mouse := (get_parent() as Control).get_local_mouse_position()
			arrow_x = mouse.x
			point = mouse - Vector2(size.x / 2.0, size.y + 16.0)
			below = point.y < safe.position.y + 8.0
			if below: point.y = mouse.y + 18.0
		_:
			point = Vector2(cell.get_center().x - (size.x / 2.0 if _placement == Placement.ABOVE_CENTERED else 28.5), cell.position.y - size.y - 3.0)
			below = point.y < safe.position.y + 8.0
			if below: point.y = cell.end.y + 13.0
	position = Vector2(clampf(point.x, safe.position.x + 8.0, maxf(safe.position.x + 8.0, safe.end.x - size.x - 8.0)), clampf(point.y, safe.position.y + 8.0, maxf(safe.position.y + 8.0, safe.end.y - size.y - 8.0)))
	_arrow.visible = _placement != Placement.SIDE
	_arrow.flip_v = below
	_arrow.position = Vector2(clampf(arrow_x - position.x - _arrow.size.x / 2.0, 10.0, size.x - 23.0), -_arrow.size.y if below else size.y - _arrow.size.y)


func scroll_from(event: InputEvent) -> bool:
	if not visible or not event is InputEventMouseButton or not event.pressed or event.button_index not in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]: return false
	var bar := _scroll.get_v_scroll_bar()
	if bar.max_value <= bar.page: return false
	var direction := -1.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0
	_scroll.scroll_vertical += roundi(direction * event.factor * description.get_theme_font("normal_font").get_height(description.get_theme_font_size("normal_font_size")) * 3.0)
	return true


func request_hide() -> void:
	if visible and is_inside_tree() and _dismiss_delay.is_inside_tree():
		_dismiss_delay.start()


func _dismiss_if_outside() -> void:
	if not is_instance_valid(_anchor) or not _anchor.is_visible_in_tree():
		close()
	elif not Rect2(Vector2.ZERO, size).has_point(get_local_mouse_position()) and not Rect2(Vector2.ZERO, _anchor.size).has_point(_anchor.get_local_mouse_position()):
		close()


func close() -> void:
	visible = false
	_generation += 1
	_anchor_binding.disconnect_all()
	_anchor = null
	_dismiss_delay.stop()


func _on_anchor_visibility() -> void:
	if not is_instance_valid(_anchor) or not _anchor.is_visible_in_tree(): close()


func _on_visibility_changed() -> void:
	if not is_visible_in_tree():
		_generation += 1
		_anchor_binding.disconnect_all()
		_anchor = null
		_dismiss_delay.stop()


func _exit_tree() -> void:
	_generation += 1
	_anchor_binding.disconnect_all()
	_dismiss_delay.stop()
