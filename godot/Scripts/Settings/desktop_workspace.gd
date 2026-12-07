extends Control
class_name RocoEdgeDesktopWorkspace

signal layout_changed

## The dark workspace backdrop. It is deliberately darker than the inspector's
## roster/panel surfaces so the themed regions still read as elevated instead of
## floating on a light sheet left over from the light appearance.
const DARK_SURFACE_COLOR := Color(0.035, 0.055, 0.09, 1)

@export var inspector_presentation := RocoEdgeInspectorPlatform.Presentation.AUTO:
	set(value):
		inspector_presentation = value
		if is_node_ready(): _fit()

@export var desktop_surface_path: NodePath
@onready var _desktop_surface: ColorRect = get_node(desktop_surface_path)
var _stage_rect_source: RocoEdgeStageRectSource = null
var _layout_binding := RocoEdgeHostBinding.new()
var _fitting := false
var _light_surface_color := Color.WHITE

func _ready() -> void:
	_layout_binding.connect_to(get_parent(), &"resized", _fit)
	_light_surface_color = _desktop_surface.color
	_fit()


## The game module hands the mounted inspector here through its login-safe
## geometry port, so the workspace follows it without naming its script.
func set_stage_rect_source(source: RocoEdgeStageRectSource) -> void:
	if _stage_rect_source == source:
		return
	_layout_binding.disconnect_all()
	_layout_binding.connect_to(get_parent(), &"resized", _fit)
	_stage_rect_source = source
	if source != null:
		_layout_binding.connect_to(source, &"layout_changed", _fit)
		_layout_binding.connect_to(source, &"appearance_changed", set_dark_appearance)
	_fit()


func clear_stage_rect_source() -> void:
	set_stage_rect_source(null)


## The game module drives the backdrop from the inspector's current appearance.
func set_dark_appearance(dark: bool) -> void:
	_desktop_surface.color = DARK_SURFACE_COLOR if dark else _light_surface_color


func _fit() -> void:
	if _fitting: return
	_fitting = true
	# Every presentation is a persisted workspace now: the authored game pages
	# live inside the inspector's stage rect, and the roster sits around them.
	clip_contents = true
	_desktop_surface.visible = true
	var parent := get_parent() as Control
	var available := parent.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, parent.size)
	var stage_global: Rect2
	if _stage_rect_source != null:
		_stage_rect_source.position = available.position
		_stage_rect_source.fit(available.size)
		_stage_rect_source.visible = true
		stage_global = _stage_rect_source.stage_rect()
	else:
		stage_global = _predicted_stage_rect(available)
	var content := parent.get_global_transform_with_canvas().affine_inverse() * stage_global
	position = content.position
	# Every page owns the same authored game canvas. Change its presentation
	# transform without reflowing all hidden bag/storage/battle descendants.
	size = RocoEdgeDesignCanvas.SIZE
	scale = Vector2.ONE * minf(content.size.x / size.x, content.size.y / size.y)
	_fitting = false
	layout_changed.emit()


## The mounted inspector's own fit math with its authored stage bounds. This
## must stay exact: `check_desktop_workspace` compares it with the real
## `stage_rect()` before and after the inspector mounts.
func _predicted_stage_rect(available: Rect2) -> Rect2:
	var design_size := RocoEdgeInspectorPlatform.design_size(inspector_presentation)
	var stage := RocoEdgeInspectorPlatform.stage_rect(inspector_presentation)
	var factor := minf(
		available.size.x / design_size.x,
		available.size.y / design_size.y)
	var layout_position := (available.size - design_size * factor) / 2.0
	return Rect2(
		available.position + layout_position + stage.position * factor,
		stage.size * factor)


## Chrome selection, not persistence: mobile is the same workspace without the
## shortcut toolbar and with tap details.
func uses_desktop() -> bool:
	return RocoEdgeInspectorPlatform.uses_desktop(inspector_presentation)


func _exit_tree() -> void:
	_layout_binding.disconnect_all()
