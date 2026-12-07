extends RefCounted
class_name RocoEdgeStorageSkinIds


## The three skins the storage is wearing: the plate behind the room, the art the sixteen cells
## are cut from, and the decoration over the shelf. The client keeps them in one list because
## the config hands them back together; this record keeps the same three numbers under the names
## the rest of the window uses, so nothing reads a position out of a list.
var background := -1
var shelf := -1
var decoration := -1


func _init(background_id := -1, shelf_id := -1, decoration_id := -1) -> void:
	background = background_id
	shelf = shelf_id
	decoration = decoration_id


func equals(other: RocoEdgeStorageSkinIds) -> bool:
	return other != null \
		and background == other.background \
		and shelf == other.shelf \
		and decoration == other.decoration
