extends RefCounted
class_name RocoEdgeOfficialNodes

## The slot helpers the generated-scene windows write through.
##
## Every window in this directory is a static projection: the scene authors each slot once and the
## presenter only ever writes into it, so mounting, reparenting and drawing never happen at
## runtime and a node lookup is the whole of the window's vocabulary. What the windows had was one
## copy of that vocabulary each -- three `_set_visible`s that agreed with one another, and three
## text setters that did not even agree on a name.
##
## A slot the scene does not author is a disagreement between two files and not a state the window
## can handle, so the miss is reported rather than dropped. It is a warning and not a failure: the
## home entry has to reach a window whose scene is incomplete and the run has to continue -- but
## the line lands in the output, where a renamed slot used to be a label that quietly never
## changed.
##
## The helpers are static and take the root they look in, because the panels that are not windows
## -- and so do not inherit `RocoEdgeOfficialWindow` -- want the same two lines.

## The filter the 置灰 helper below builds. It converts the sampled RGB and leaves the vertex tint
## alone, which is the order H5's builtin `ui-sprite` uses for its own `IS_GRAY`, and the two agree
## on every sprite whose colour is baked into its texture. They part company on a `Label`, whose
## colour is the tint: see `set_gray`.
const GRAY_SHADER := preload("res://Assets/Shaders/h5_sprite_gray.gdshader")


static func set_visible(root: Node, path: String, shown: bool) -> void:
	var target := root.get_node_or_null(path)
	if target == null:
		_missing(root, path)
		return
	target.visible = shown


static func set_label(root: Node, path: String, text: String) -> void:
	var label := root.get_node_or_null(path) as Label
	if label == null:
		_missing(root, path)
		return
	label.text = text


## A field that is a `Label` in every window but one: the 邮件 window's body is a
## `RichTextLabel`, because what arrives in it is markup rather than text. What the caller has is
## a string either way, so the two are one helper.
static func set_text(root: Node, path: String, text: String) -> void:
	var target := root.get_node_or_null(path)
	if target is Label or target is RichTextLabel:
		target.text = text
		return
	_missing(root, path)


## The same two writes for a slot the caller already holds -- a card, a row, a pager -- where the
## path is one child name off that node rather than a path off the window.
static func set_label_in(slot: Node, name: String, text: String) -> void:
	var label := slot.get_node_or_null(name) as Label
	if label == null:
		_missing(slot, name)
		return
	label.text = text


## The drawings of one face, for `set_gray`. The scene is a static projection, so a face's ink does
## not change shape under the presenter and the walk happens once, where the face is collected.
##
## The walk is over the face and not the plate above it: a face here is a container over a sprite and
## whatever word or second sprite sits on it, and 置灰 is a filter over everything the clip paints.
## A face the scene does not author answers with no drawings rather than a miss: the caller already
## reported the lookup, and the empty list is what makes the repaint a no-op.
static func face_drawings(face: Control) -> Array[CanvasItem]:
	var drawings: Array[CanvasItem] = []
	if face == null:
		return drawings
	for node: Node in face.find_children("*", "CanvasItem", true, false):
		if node is CanvasItem:
			drawings.append(node)
	return drawings


## The 置灰 the activity framework puts on a face the player cannot act on --
## `ButtonHelper.setButtonGray`, a desaturating `ColorMatrixFilter` and `enabled = false` together.
## The material comes grey from here and `set_gray` is the whole of the answer afterwards.
##
## One material per face and never one shared instance: the parameter is what says grey, so faces
## carrying the same material would all take the last one's answer.
static func gray_material() -> ShaderMaterial:
	var grey := ShaderMaterial.new()
	grey.shader = GRAY_SHADER
	grey.set_shader_parameter("grayscale", false)
	return grey


## The half of 置灰 a reply can change. Dropping the material is the whole of "not grey" -- the
## shader's other branch is the identity -- so the parameter only has to be right on the way in.
##
## What this cannot reach is a `Label`: its colour arrives as a vertex tint and the shader converts
## the sampled RGB first, which is H5's own order for the flag it copies. So a face greys its plate
## and keeps the ink of the word on it, the way the 在线时长窗口's icons keep their `X1` numbers.
static func set_gray(material: ShaderMaterial, drawings: Array[CanvasItem], gray: bool) -> void:
	material.set_shader_parameter("grayscale", gray)
	var applied: Material = material if gray else null
	for node: CanvasItem in drawings:
		(node as CanvasItem).material = applied


## Publish one frame of a plate: `Frame1..N` under it, one of them drawn at a time. The projector
## gives a clip whose children came back in more than one frame a `Frame1..N` Control each, so the
## count is the walk -- it stops at the first slot the scene does not have -- and no number in a
## presenter has to agree with a number the generator wrote.
##
## A plate the caller could not find is its own miss to report -- it looked the node up itself -- so
## this returns in silence rather than warning a second time.
static func show_frame(root: Node, plate: Control, frame: int) -> void:
	if plate == null:
		return
	var path := String(root.get_path_to(plate))
	var count := 0
	while plate.get_node_or_null("Frame%d" % (count + 1)) != null:
		count += 1
	for number in range(1, count + 1):
		set_visible(root, "%s/Frame%d" % [path, number], number == frame)


## Join one button to its handler. The scene authors the button and this is the only write it needs,
## so a window reads `connect_button("Window/Close", _dismiss)` rather than casting by hand.
static func connect_button(root: Node, path: String, action: Callable) -> void:
	var button := root.get_node_or_null(path) as RocoEdgeOfficialTextureButton
	if button == null:
		_missing(root, path)
		return
	button.pressed.connect(action)


## Arm one hover plate and give it its first text. The scene authors the plate as a drawing -- it
## carries no button and no text -- so the hover the client hangs on it is re-armed here: a hotspot
## left on `MOUSE_FILTER_IGNORE` is a tooltip that never opens. An empty text is not a mistake, since
## only a reply says what a dynamic plate should read.
##
## Answers the hotspot so a later reply can re-text it through `set_tip` without looking it up again.
static func arm_tip(root: Node, path: String, text: String) -> Control:
	var hotspot := root.get_node_or_null(path) as Control
	if hotspot == null:
		_missing(root, path)
		return null
	hotspot.mouse_filter = Control.MOUSE_FILTER_PASS
	set_tip(root, hotspot, text)
	return hotspot


## The write `arm_tip` and every later reply share. The tooltip itself is one node per window and
## travels under the window, so the hotspot is what the caller keeps.
static func set_tip(root: Node, hotspot: Control, text: String) -> void:
	if hotspot == null:
		return
	var tooltip := root.get_node_or_null("Tooltip") as RocoEdgeOfficialItemTooltip
	if tooltip == null:
		_missing(root, "Tooltip")
		return
	tooltip.set_item(hotspot, "", text)


static func _missing(root: Node, path: String) -> void:
	push_warning("%s has no slot %s" % [root.get_path(), path])
