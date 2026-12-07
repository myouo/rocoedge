extends RefCounted
class_name RocoEdgeCombatDesktopStageLayout

## The desktop stage placement. The persistent inspector's StageBounds is the
## authority for where the authored battle canvas lives, so this object maps
## that region into the stage and caches the last applied geometry. The
## non-desktop canvas fit stays with the stage.

var _owner: Control
var _canvas: Control
var _replay_layout: Control
var _replay_bounds: Control
var _custom_background: RocoEdgeBackgroundSurface
var _backdrop: Control
var _desktop_inspector: RocoEdgeDesktopCombatInspector
var _applied := false
var _region := Rect2()
var _view := Transform2D()
var _replay := false


func _init(
	owner: Control,
	canvas: Control,
	replay_layout: Control,
	replay_bounds: Control,
	custom_background: RocoEdgeBackgroundSurface,
	backdrop: Control,
	desktop_inspector: RocoEdgeDesktopCombatInspector,
) -> void:
	_owner = owner
	_canvas = canvas
	_replay_layout = replay_layout
	_replay_bounds = replay_bounds
	_custom_background = custom_background
	_backdrop = backdrop
	_desktop_inspector = desktop_inspector


func reset() -> void:
	_applied = false


## Returns true when the stage should emit `view_layout_changed`.
func place(replay: bool) -> bool:
	var bounds: Control = _desktop_inspector.get_node("Layout/StageBounds")
	var view := _owner.get_global_transform_with_canvas()
	var transform := view.affine_inverse() * bounds.get_global_transform_with_canvas()
	var region := transform * Rect2(Vector2.ZERO, bounds.size)
	if _applied and region.is_equal_approx(_region) and view.is_equal_approx(_view) and replay == _replay:
		return false
	_applied = true
	_region = region
	_view = view
	_replay = replay
	if replay:
		RocoEdgeDesignCanvas.fit(_replay_layout, region.size)
		_replay_layout.position += region.position
		RocoEdgeDesignCanvas.fit(_canvas, _replay_bounds.size * _replay_layout.scale)
		_canvas.position += _replay_layout.position
	else:
		RocoEdgeDesignCanvas.fit(_canvas, region.size)
		_canvas.position += region.position
	var battle := Rect2(_canvas.position, RocoEdgeDesignCanvas.SIZE * _canvas.scale)
	_backdrop.scale = _canvas.scale
	_backdrop.position = battle.position
	_custom_background.position = battle.position
	_custom_background.size = battle.size
	if _owner.is_visible_in_tree():
		_desktop_inspector.diagnose_layout(_canvas.get_global_rect())
	return true
