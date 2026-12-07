extends Control
class_name RocoEdgeOfficialStoragePort

## Login-safe view of the pet storage window. The game module owns the window
## but only names this port, so loading the module never compiles the storage
## graph.

signal closed


func bind(_port: RocoEdgeStoragePort, _catalog: RocoEdgeOfficialCatalog) -> void:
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
