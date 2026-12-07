extends RefCounted
class_name RocoEdgeOfficialLoginRoute

## The route the auth dialog's dropdown selects: which client protocol the host should log in
## with and, for Flash, which distribution handshake to send. Two fixed slots, both always set.

var client: String
var distribution: String


func _init(route_client: String, route_distribution: String) -> void:
	client = route_client
	distribution = route_distribution
