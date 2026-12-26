extends Node2D
class_name RocoEdgeOfficialWeatherAnimation

## One archived H5 dynamic/weather/<id>/Normal-0 frame sequence.

@onready var _playback: AnimationPlayer = $Playback
var _looping := false


func _ready() -> void:
	if not visibility_changed.is_connected(_sync_playback):
		visibility_changed.connect(_sync_playback)
	_sync_playback()


func play_loop(action: String) -> bool:
	if action != "Normal":
		return false
	_looping = true
	_sync_playback()
	return true


func current_action() -> String:
	return "Normal" if _playback.is_playing() else ""


func stop() -> void:
	_looping = false
	_playback.stop()


func _sync_playback() -> void:
	if not is_node_ready():
		return
	if _looping and is_visible_in_tree():
		if not _playback.is_playing():
			_playback.play("Normal")
	else:
		_playback.stop()
