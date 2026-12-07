extends Control
class_name RocoEdgeOfficialServerLoading

@onready var _animation: AnimationPlayer = $AnimationPlayer
@onready var _progress_animation: AnimationPlayer = $ProgressPlayback
@onready var _progress_bar: TextureRect = $simpleLoadingUI1/bar/Bar


func _ready() -> void:
	visibility_changed.connect(_sync_visibility)
	_sync_visibility()


func close() -> void:
	hide()


func _sync_visibility() -> void:
	if is_visible_in_tree():
		_animation.play("entry")
		_animation.advance(0.0)
		_progress_animation.play(&"progress_start")
		_progress_animation.queue(&"progress_loop")
		_progress_animation.advance(0.0)
	else:
		_animation.stop()
		_progress_animation.stop()
