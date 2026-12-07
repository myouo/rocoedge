extends RefCounted
class_name RocoEdgeGameRuntimeClients

## The typed protocol clients the game module binds. They travel as `Node` so the
## login entry never compiles the client scripts into its graph.

var combat: Node
var replay: Node


func _init(combat_client: Node, replay_client: Node) -> void:
	combat = combat_client
	replay = replay_client
