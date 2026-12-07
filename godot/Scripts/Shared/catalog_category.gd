extends RefCounted
class_name RocoEdgeCatalogCategory


## One first-level entry of a catalog window's category column: the shelf it opens and the tag it
## selects inside that shelf. The column and the route table hand out the same records, so the two
## coordinates of an entry can no longer drift apart.
var top: int
var tag: int


func _init(shelf: int, shelf_tag: int) -> void:
	top = shelf
	tag = shelf_tag
