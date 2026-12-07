extends RefCounted
class_name RocoEdgeGameRuntimeContext

## The typed records the persistent login root hands to the game module. Every
## field is login-safe: the context must not pull a game view script into the
## entry's compile graph. Services, view slots, clients and callbacks are
## separate records so the constructor stays a short, named call.

var services: RocoEdgeGameRuntimeServices
var slots: RocoEdgeGameViewSlots
var clients: RocoEdgeGameRuntimeClients
var callbacks: RocoEdgeGameRuntimeCallbacks


func _init(
	runtime_services: RocoEdgeGameRuntimeServices,
	view_slots: RocoEdgeGameViewSlots,
	runtime_clients: RocoEdgeGameRuntimeClients,
	runtime_callbacks: RocoEdgeGameRuntimeCallbacks
) -> void:
	services = runtime_services
	slots = view_slots
	clients = runtime_clients
	callbacks = runtime_callbacks
