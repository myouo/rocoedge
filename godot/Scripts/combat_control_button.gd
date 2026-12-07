extends RocoEdgeOfficialTextureButton
class_name RocoEdgeCombatControlButton

var _state := RocoEdgeCombatControlState.create()
@onready var _states: Array[TextureRect] = [$ButtonContent/Artwork, $ButtonContent/Hover, $ButtonContent/Press, $ButtonContent/Selected]
@onready var _gray_material: ShaderMaterial = material as ShaderMaterial
@onready var _selection: Node2D = get_node_or_null("ButtonContent/Selection") as Node2D
@onready var _selection_player: AnimationPlayer = get_node_or_null("ButtonContent/Selection/Playback") as AnimationPlayer

func _ready() -> void:
	super._ready()
	_refresh()

func _exit_tree() -> void:
	if is_instance_valid(_selection_player): _selection_player.stop()

func apply_permission(allowed: bool) -> void:
	_state.set_gray(not allowed)
	_refresh()

func stage_capture_hint(hints: RocoEdgeCombatReadControlHints) -> void:
	_state.stage_capture_hint(hints)

## Absence is a real answer here, so the text stays nullable.
func gray_hint_text() -> Variant:
	var hint := _state.gray_hint_text()
	return hint.value() if hint != null else null

func panel_permission() -> bool:
	# Retained header permission is distinct from content submission admission.
	return _state.enabled()

func select_panel(value: bool) -> void:
	_state.set_selected(value)
	_refresh()

func reset_visual_state() -> void:
	_state.reset()
	_refresh()

func _layout() -> void:
	if content != null:
		content.size = size
		content.pivot_offset = size / 2.0
	# Every frame's trim, dimensions and rotation belong to the authored scene.

func _has_point(point: Vector2) -> bool:
	if _states == null or _states.is_empty() or content == null: return false
	var artwork := _states[_state.frame() - 1]
	var local := artwork.get_transform().affine_inverse() * content.get_transform().affine_inverse() * point
	return Rect2(Vector2.ZERO, artwork.size).has_point(local)

func _on_mouse_entered() -> void:
	_state.mouse_enter()
	_refresh()

func _on_mouse_exited() -> void:
	_state.mouse_leave()
	_refresh()

func _on_button_down() -> void:
	_state.mouse_press()
	_refresh()

func _on_button_up() -> void:
	pass # Original ControlButton does not change its frame on mouse-up.

## Replay-only pointer feedback. It drives the shared authored frame state and
## never routes a control activation, so no gameplay command is emitted.
func simulate_press() -> void:
	_state.mouse_press()
	_refresh()

func simulate_release() -> void:
	_state.mouse_leave()
	_refresh()

func _refresh() -> void:
	if _states == null or _states.is_empty(): return
	for index in range(_states.size()): _states[index].visible = index + 1 == _state.frame()
	if _gray_material != null: _gray_material.set_shader_parameter("grayscale", _state.gray())
	if content != null: content.modulate = Color.WHITE
	if _selection_player == null: return # Normal Escape routing opens a dialog.
	# Source visibility/gray never stops the selected child movie. The scene
	# clock owns it; unbind/reset deselects, and teardown retires the player.
	var animate := _state.selected()
	_selection.visible = animate
	if animate:
		if not _selection_player.is_playing(): _selection_player.play("Normal")
	else:
		_selection_player.stop()
