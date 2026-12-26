extends Control
class_name RocoEdgeOfficialBagPort

## Login-safe view of the pet bag. The game module owns the bag but only names
## this port, so loading the module never compiles the bag's script graph.

signal close_requested
signal storage_requested
signal priority_context_changed


# dynamic: the runtime host is the shared duck-typed port seam.
func bind(
	_runtime_host: Variant,
	_catalog: RocoEdgeOfficialCatalog,
	_deferred: RocoEdgeDeferredUiImages = null
) -> void:
	pass


func unbind() -> void:
	pass


func open() -> void:
	pass


func suspend() -> void:
	pass


func resume() -> void:
	pass


func back() -> bool:
	return false


func quick_actions_priority_controls() -> Array[Control]:
	return []
