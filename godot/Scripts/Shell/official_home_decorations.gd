extends Control
class_name RocoEdgeOfficialHomeDecorations

## One official Home decoration: the selected medal badge or the Luna idle.
##
## The archived frames, their geometry and the archive's 12 fps are an authored scene
## (Scenes/OfficialHomeBadge.tscn, Scenes/OfficialHomeLuna.tscn, projected by
## Tools/generate_official_home_decorations.py), so the script only picks an animation
## by the asset it was asked for, scales its own bounds onto the canvas those frames
## were authored on, and shows or hides the node.

var badge_id := 0

var _asset_key := ""
var _animation := ""

@onready var _playback: AnimationPlayer = $Playback


func _ready() -> void:
	if not resized.is_connected(_layout):
		resized.connect(_layout)
	_layout()


func set_badge(value: int) -> void:
	badge_id = maxi(value, 0)
	# Badge 0 is the archive's "no medal" frame and has no animation: the slot hides
	# rather than showing it.
	_select("badge:%d" % badge_id, "badge_%d" % badge_id if badge_id > 0 else "", "徽章 %d" % badge_id)


func set_luna(vip: bool) -> void:
	_select("lunahs" if vip else "lunals", "lunahs" if vip else "lunals", "露娜")


func current_animation() -> String:
	return _animation if visible else ""


func _select(asset_key: String, animation: String, tooltip: String) -> void:
	if asset_key == _asset_key:
		return
	_asset_key = asset_key
	_animation = animation
	visible = _playback.has_animation(animation)
	tooltip_text = tooltip if visible else ""
	if visible:
		_playback.play(animation)
	else:
		_playback.stop()


func _layout() -> void:
	# The canvas is the pixel space the archive's frames were trimmed against; the
	# authored bounds scale all of it, which is how a frame's drawn size followed the
	# node's bounds when the script still scaled each frame itself.
	var canvas: Vector2 = get_meta("canvas", Vector2.ZERO)
	if canvas.x > 0.0 and canvas.y > 0.0:
		scale = size / canvas
