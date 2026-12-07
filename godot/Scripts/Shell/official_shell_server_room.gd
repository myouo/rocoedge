extends RefCounted
class_name RocoEdgeOfficialServerRoom

## One row of the server directory the login screens page over. The shell reads the host's room
## once; the navigation labels and the room cells draw this record instead of indexing the
## host's object on every pass.

var id: int
var name: String
var population: int
var capacity: int
var crowding_stars: int


func _init(
	room_id: int,
	room_name: String,
	room_population: int,
	room_capacity: int,
	room_crowding_stars: int
) -> void:
	id = room_id
	name = room_name
	population = room_population
	capacity = room_capacity
	crowding_stars = room_crowding_stars


static func from_room(room: Variant, room_name: String) -> RocoEdgeOfficialServerRoom:
	# dynamic: the runtime's room DTO and the fixtures' stand-ins share this method surface.
	return RocoEdgeOfficialServerRoom.new(
		int(room.id()),
		room_name,
		int(room.population()),
		int(room.capacity()),
		int(room.crowding_stars())
	)
