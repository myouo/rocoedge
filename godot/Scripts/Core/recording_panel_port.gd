extends Control
class_name RocoEdgeRecordingPanelPort

## Login-safe view of the recording library. The game module opens it but only
## names this port, so loading the module never compiles the recording graph.

# dynamic: the runtime host is the shared duck-typed port seam.
func bind(_runtime_host: Variant, _replay_client: RocoEdgeReplayClient) -> void:
	pass


func bind_stage_view(_stage: RocoEdgeCombatStagePort) -> void:
	pass


func unbind() -> void:
	pass


func open(_direct := false) -> void:
	pass


func open_local() -> void:
	pass


func open_recording(_id: String) -> void:
	pass


func is_open() -> bool:
	return false


## True while the panel owns any visible surface. `is_open()` is the narrower
## modal-library test used by the input gate; idle reclamation must also count
## the direct-replay reader, which is visible while `is_open()` is false.
func is_engaged() -> bool:
	return is_open()


func close() -> void:
	pass


func back() -> bool:
	return false
