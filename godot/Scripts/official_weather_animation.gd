extends Node2D
class_name RocoEdgeOfficialWeatherAnimation

## One archived H5 dynamic/weather/<id>/Normal-0 frame sequence.

@onready var _playback: AnimationPlayer = $Playback


func play_loop(action: String) -> bool:
	if action != "Normal":
		return false
	_playback.play("Normal")
	return true


func current_action() -> String:
	return "Normal" if _playback.is_playing() else ""


func stop() -> void:
	_playback.stop()
