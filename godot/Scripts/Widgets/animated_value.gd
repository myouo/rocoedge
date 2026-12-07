extends Node
class_name RocoEdgeAnimatedValue

## The scene owns the timeline. This adapter binds its normalized progress to data.
signal value_changed(value: float)
signal finished

var _from := 0.0
var _target := 0.0
var value := 0.0
@export var progress := 0.0:
	set(next):
		progress = next
		value = lerpf(_from, _target, progress)
		value_changed.emit(value)
@onready var _playback: AnimationPlayer = $Playback

func _ready() -> void:
	_playback.animation_finished.connect(func(_name: StringName) -> void: finished.emit())

func animate(from: float, target: float, seconds: float) -> void:
	_playback.stop()
	_from = from
	_target = target
	progress = 0.0
	_playback.speed_scale = 1.0 / maxf(seconds, 0.001)
	_playback.play(&"Change")
	_playback.advance(0)

func reset(next: float) -> void:
	_playback.stop()
	_from = next
	_target = next
	progress = 1.0


func is_animating() -> bool:
	return _playback.is_playing()
