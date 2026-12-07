extends RefCounted
class_name RocoEdgeCatalogTrait

## One bloodline talent answered by the shared official static-data owner.

var found := false
var id := 0
var name := ""
var description := ""


func _init(trait_found: bool, trait_id: int, trait_name: String, trait_description: String) -> void:
	found = trait_found
	id = trait_id
	name = trait_name
	description = trait_description


static func empty() -> RocoEdgeCatalogTrait:
	return RocoEdgeCatalogTrait.new(false, 0, "", "")
