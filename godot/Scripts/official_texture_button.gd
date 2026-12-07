extends TextureButton
class_name RocoEdgeOfficialTextureButton

## The authored bounds anchor the button; pointer hits follow its visible artwork.

var content: Control
@export var selected_texture: Texture2D
var selected := false:
	set(value):
		selected = value
		_refresh()
@export var press_scale := 0.8
@export var duration := 0.1
@export var hover_scale := 1.0
@export var dim_when_disabled := true
# A selected button whose selected drawing is a plate narrower than its hover art (the shop's
# 一级分类 column, whose gold `choose{i}` clip sits inside a wider blue up-state) keeps the up
# drawing while the pointer is over it: swapping in the hover art draws a blue border around the
# plate, which the client's own clip does not have.
@export var suppress_hover_when_selected := false
# Use the authored bounds when the visible artwork lives in child layers and the
# button's own texture is intentionally transparent (for example skinned storage cells).
@export var hit_uses_full_rect := false:
	set(value):
		if value != hit_uses_full_rect: _release_hit_mask()
		hit_uses_full_rect = value
@export var hit_padding := 0.0
# And the third reading of those bounds, for a button whose own drawing is small and whose states are
# layers beside it. A `DefineButton2Tag` is measured as the union over every state it draws, so where
# one state reaches much further than the one the pointer arrives on the rect belongs to that state:
# 1475's `c107` is a 33.6 point 问号 inside a 260 point box, and the 说明 panel it opens is the rest of
# it. Such a button is hit on the drawing it is showing -- see `_displayed_plates`.
@export var hit_follows_drawing := false
@export var artwork_path: NodePath = NodePath("Artwork")
# A state art too complex for one texture -- a hover or pressed drawing the client made with
# several shapes, or with a clip -- is authored as a layer beside the button and shown with the
# state it belongs to. Both are optional: a state that is one picture is swapped in through
# `texture_hover`/`texture_pressed` and the button has neither node.
@export var hover_layer_path: NodePath = NodePath("Hover")
@export var pressed_layer_path: NodePath = NodePath("Pressed")
var _hover_layer: CanvasItem
var _pressed_layer: CanvasItem
## The drawings the scene authored directly under the button are its `up` state. A
## `DefineButton2` state list replaces the other states instead of layering on them, so while a
## `Hover`/`Pressed` layer is shown the resting drawings are hidden for the same reason the layer is
## shown at all: a state drawn into a texture swaps the picture, but these buttons draw each state
## with several shapes, and leaving the resting art underneath paints both states at once -- the
## 禁赛说明 label kept its white ink under the cyan hover ink, and the enlarged hover plate ghosted
## over the resting one. Stored with the visibility the scene authored so a layer swap restores it.
class StateDrawing:
	extends RefCounted
	var node: CanvasItem
	var authored_visible: bool

	func _init(target: CanvasItem) -> void:
		node = target
		authored_visible = target.visible


var _up_drawings: Array[StateDrawing] = []
var _image: TextureRect
## The caption the scene authored inside `ButtonContent`, and the ink it was authored with. A
## caption is part of the button's content, so the widget owns both the text write and the grey
## the activity framework puts on a sold-out button; a presenter that had to reach through
## `ButtonContent` for either was a second opinion about the widget's own layout.
var _caption: Label
var _caption_ink := Color.WHITE
# Named apart from the combat widgets' own `_gray_material`, which is the scene's preset shader on
# the button's `material`: this one is the lazily built filter over the artwork, and the two must
# not be the same field or a subclass cannot declare the other.
var _artwork_gray: ShaderMaterial
var _grayed := false
var _held := false
var _hovered := false
var _target_scale := 1.0
var _last_disabled := false
@onready var _feedback: RocoEdgeAnimatedValue = $Feedback
# What the pointer can land on when the hit follows the drawing. Read once: the scenes are static, so
# a drawing cannot move out from under the hit test. One list per state, because which of them answers
# is a question about which one is being displayed.
var _up_plates: Array[Control] = []
var _over_plates: Array[Control] = []
var _down_plates: Array[Control] = []
var _hit_texture: Texture2D
# The adapter's mask, not an `Image`: this widget only ever asks whether a point is
# opaque, so it takes the object that answers that and never the pixels themselves.
var _hit_mask: RocoEdgeOfficialAlphaMask


func _ready() -> void:
	# The scene that instances this button authors both children; the widget only binds
	# them by name. A runtime-built fallback would make the widget own the layering that
	# the authored bounds and the button's own layers have to agree on.
	_hover_layer = get_node_or_null(hover_layer_path) as CanvasItem
	_pressed_layer = get_node_or_null(pressed_layer_path) as CanvasItem
	_collect_plates()
	_collect_up_drawings()
	content = get_node_or_null("ButtonContent") as Control
	if content != null:
		_image = content.get_node_or_null(artwork_path) as TextureRect
	if content == null or _image == null:
		push_error("Authored ButtonContent/Artwork missing on %s" % [get_path()])
		return
	_caption = content.get_node_or_null("Caption") as Label
	if _caption != null:
		_caption_ink = _caption.get_theme_color("font_color")
	self_modulate = Color(1, 1, 1, 0)
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if not resized.is_connected(_layout): resized.connect(_layout)
	if not visibility_changed.is_connected(reset_feedback): visibility_changed.connect(reset_feedback)
	if not button_down.is_connected(_on_button_down): button_down.connect(_on_button_down)
	if not button_up.is_connected(_on_button_up): button_up.connect(_on_button_up)
	if not mouse_entered.is_connected(_on_mouse_entered): mouse_entered.connect(_on_mouse_entered)
	if not mouse_exited.is_connected(_on_mouse_exited): mouse_exited.connect(_on_mouse_exited)
	if not focus_exited.is_connected(_on_focus_exited): focus_exited.connect(_on_focus_exited)
	if not _feedback.value_changed.is_connected(_set_feedback_value):
		_feedback.value_changed.connect(_set_feedback_value)
	_last_disabled = disabled
	_layout()
	_refresh()


## Only the button's own drawings are direct children besides `ButtonContent` and the feedback
## player: a state layer's drawings live under the layer, so anything else at this depth is the
## resting state the scene authored.
func _collect_up_drawings() -> void:
	for child in get_children():
		var canvas := child as CanvasItem
		if canvas == null or canvas == _hover_layer or canvas == _pressed_layer:
			continue
		if child.name == "ButtonContent" or child.name == "Feedback":
			continue
		_up_drawings.append(StateDrawing.new(canvas))


func _collect_plates() -> void:
	if not hit_follows_drawing:
		return
	_up_plates = _plates_of(self)
	if _hover_layer != null:
		_over_plates = _plates_of(_hover_layer)
	if _pressed_layer != null:
		_down_plates = _plates_of(_pressed_layer)
	if _up_plates.is_empty():
		push_error("hit_follows_drawing on %s found no drawing to hit" % [get_path()])


## The drawings the pointer can land on inside `node`: a `TextureRect` answers with its ink -- the
## client's 问号 is a round badge whose PNG is cropped to the badge, and the node is the rect it is
## drawn in -- and a `Label` answers with the box the client cut for its string. The state layers are
## never a drawing, not even for their own state: what they hold is what gets drawn.
func _plates_of(node: Node) -> Array[Control]:
	var out: Array[Control] = []
	_gather_plates(node, out)
	return out


func _gather_plates(node: Node, out: Array[Control]) -> void:
	for child in node.get_children():
		var control := child as Control
		if control == null or control == _hover_layer or control == _pressed_layer:
			continue
		var rect := control as TextureRect
		var label := control as Label
		if (rect != null and rect.texture != null) or (label != null and not label.text.is_empty()):
			out.append(control)
		_gather_plates(control, out)


## The plates of the state the button is showing -- which is the state the file would answer the
## pointer with. A `DefineButton2Tag` with no `hit` state of its own hit-tests against whichever state
## it is displaying, so a button entered on its 问号 is left at the far edge of the 说明 panel that
## badge opened, and the pointer never has to guess where a state layer that is not drawn begins.
func _displayed_plates() -> Array[Control]:
	if disabled:
		return _up_plates
	if _held and not _down_plates.is_empty():
		return _down_plates
	if _hovered and not _over_plates.is_empty():
		return _over_plates
	return _up_plates

func _on_button_down() -> void:
	_held = true
	_refresh()

func _on_button_up() -> void:
	_held = false
	_refresh()

func _on_mouse_entered() -> void:
	_hovered = true
	_refresh()

func _on_mouse_exited() -> void:
	_hovered = false
	_held = false
	_refresh()

func _on_focus_exited() -> void:
	_held = false
	_refresh()


func set_artwork(artwork: Texture2D, disabled_artwork: Texture2D = null) -> void:
	# The delivery path for artwork the scene does not author, for example a storage
	# cell's frame once its skin is known. Assigning `texture_normal` on its own has no
	# setter to observe, so the caller says what changed and the widget repaints.
	texture_normal = artwork
	if disabled_artwork != null:
		texture_disabled = disabled_artwork
	_refresh()


func reset_feedback() -> void:
	if not is_visible_in_tree(): _release_hit_mask()
	if content == null:
		return
	_held = false
	_hovered = false
	_target_scale = 1.0
	_feedback.reset(1.0)
	_refresh()


## Write the caption the scene authored inside `ButtonContent`. The path is the widget's rather
## than the presenter's: a caption anywhere else would stay behind when the content scales on a
## press, which is the bug the content-child rule exists to rule out.
func set_caption_text(value: String) -> void:
	if _caption != null:
		_caption.text = value


## The ink a state wants -- the auth dialog's tabs switch between their selected and rest
## colours. While the button is greyed the luma override stays in force, so a later un-grey puts
## the newly authored ink back rather than the one the scene started with.
func set_caption_ink(color: Color) -> void:
	_caption_ink = color
	_paint_caption()


## `ButtonHelper.setButtonGray`: a desaturating matrix over the plate and `enabled = false`. The
## plate's material is the shader's; a Label's colour is a vertex tint the shader cannot convert,
## so the caption's ink is greyed to the shader's own weighting here. One material per button,
## because the parameter is what says grey and a shared instance would show the last answer.
func set_gray(value: bool) -> void:
	_grayed = value
	if _image != null:
		if _artwork_gray == null:
			_artwork_gray = RocoEdgeOfficialNodes.gray_material()
		RocoEdgeOfficialNodes.set_gray(_artwork_gray, [_image], value)
	_paint_caption()


func _paint_caption() -> void:
	if _caption == null:
		return
	var ink := _caption_ink
	if _grayed:
		var luma := 0.2126 * ink.r + 0.7152 * ink.g + 0.0722 * ink.b
		ink = Color(luma, luma, luma)
	_caption.add_theme_color_override("font_color", ink)


func _layout() -> void:
	if content == null or _image == null:
		return
	content.size = size
	content.pivot_offset = size / 2.0
	_image.size = size


func _has_point(point: Vector2) -> bool:
	if content == null or _image == null:
		return Rect2(Vector2.ZERO, size).has_point(point)
	if hit_follows_drawing:
		return _drawing_has_point(point, _displayed_plates())
	if _image.texture == null:
		return Rect2(Vector2.ZERO, size).has_point(point)
	var artwork_point := content.get_transform().affine_inverse() * point
	if hit_uses_full_rect:
		# The authored touch target stays fixed while its artwork animates.
		# Shrinking the target after button_down cancels a stationary edge tap.
		return Rect2(Vector2.ZERO, size).grow(hit_padding).has_point(point)
	if not Rect2(Vector2.ZERO, _image.size).has_point(artwork_point):
		return false
	var texture := _image.texture
	if texture != _hit_texture:
		if _hit_texture != null and _hit_texture.changed.is_connected(_invalidate_hit_mask):
			_hit_texture.changed.disconnect(_invalidate_hit_mask)
		_hit_texture = texture
		_hit_texture.changed.connect(_invalidate_hit_mask)
		_hit_mask = RocoEdgeOfficialRemoteImage.alpha_mask(texture)
	elif _hit_mask == null:
		_hit_mask = RocoEdgeOfficialRemoteImage.alpha_mask(texture)
	if _hit_mask == null or _hit_mask.is_empty():
		return true
	var mask_width := _hit_mask.width()
	var mask_height := _hit_mask.height()
	var pixel_x := clampi(int(artwork_point.x * mask_width / _image.size.x), 0, mask_width - 1)
	var pixel_y := clampi(int(artwork_point.y * mask_height / _image.size.y), 0, mask_height - 1)
	if _image.flip_h:
		pixel_x = mask_width - 1 - pixel_x
	if _image.flip_v:
		pixel_y = mask_height - 1 - pixel_y
	return _hit_mask.hit(Vector2i(pixel_x, pixel_y))

func _invalidate_hit_mask() -> void:
	_hit_mask = null

func _release_hit_mask() -> void:
	if _hit_texture != null and _hit_texture.changed.is_connected(_invalidate_hit_mask):
		_hit_texture.changed.disconnect(_invalidate_hit_mask)
	_hit_texture = null
	_hit_mask = null


## Whether `point`, in this button's own space, is on one of `plates`. A plate answers with its rect,
## because what the file hit-tests is the geometry a record draws and not the paint inside it -- which
## is why inkless shapes in this art are hit plates rather than omissions. 1799 draws one over every
## `ctlTip` and 1798 keeps its 概率 page's 时长-奖励 table behind a 2 point one, so a reading that
## asked for ink would leave a reachable control unreachable. Ink would be the sharper reading of a
## round badge and the blunter one of a shape with none, and a record's box is what it draws in.
##
## The plates are not children of the content, so a press does not move them: the mapping is the
## canvas transforms rather than the content's own.
func _drawing_has_point(point: Vector2, plates: Array[Control]) -> bool:
	var world := get_global_transform() * point
	for plate in plates:
		if not plate.is_visible_in_tree():
			continue
		var local := plate.get_global_transform().affine_inverse() * world
		if Rect2(Vector2.ZERO, plate.size).has_point(local):
			return true
	return false


func _refresh() -> void:
	if _image == null:
		return
	_last_disabled = disabled
	var normal := selected_texture if selected and selected_texture != null else texture_normal
	var hovered := _hovered and not (suppress_hover_when_selected and selected)
	# A disabled SimpleButton answers no mouse state, so its artwork does not change under the
	# pointer: without the guard a sold-out buy still lit up on hover, which is exactly the state
	# it is meant to say it no longer has.
	_image.texture = (
		texture_disabled if disabled and texture_disabled != null
		else texture_pressed if not disabled and _held and texture_pressed != null
		else texture_hover if not disabled and hovered and texture_hover != null
		else normal
	)
	if _hit_texture != _image.texture or hit_uses_full_rect: _release_hit_mask()
	if _hover_layer != null:
		_hover_layer.visible = hovered and not disabled
	if _pressed_layer != null:
		_pressed_layer.visible = _held and not disabled
	# A drawn state replaces the resting drawings instead of drawing over them. A texture state needs
	# nothing here (the picture was swapped), but a layer state must not leave the `up` shapes showing.
	var state_layer := (_hover_layer != null and _hover_layer.visible) \
			or (_pressed_layer != null and _pressed_layer.visible)
	for drawing in _up_drawings:
		drawing.node.visible = drawing.authored_visible and not state_layer
	_image.flip_h = flip_h
	_image.flip_v = flip_v
	content.modulate = Color(0.65, 0.65, 0.65) if disabled and dim_when_disabled else Color.WHITE
	var target := (press_scale if _held else hover_scale if _hovered else 1.0) if not disabled else 1.0
	if is_equal_approx(target, _target_scale):
		return
	_target_scale = target
	_feedback.animate(content.scale.x, target, duration)


func refresh_feedback() -> void:
	_refresh()


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAW:
		if disabled != _last_disabled:
			_last_disabled = disabled
			_refresh()
	elif what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		reset_feedback()
	elif what == NOTIFICATION_EXIT_TREE:
		_release_hit_mask()


static func set_disabled_state(button: BaseButton, value: bool) -> void:
	button.disabled = value
	if button is RocoEdgeOfficialTextureButton:
		button.refresh_feedback()


func _set_feedback_value(value: float) -> void:
	content.scale = Vector2.ONE * value
