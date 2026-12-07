extends RefCounted
class_name RocoEdgeCatalogPet

## One species answered by the shared official static-data owner: the identity a roster row
## carries, the icon path it resolves, the elements it belongs to and the encyclopedia block
## the species page draws.

var found := false
var id := 0
var name := ""
var resource_id := 0
var path := ""
var icon_path := ""
var elements: Array[int] = []
var experience_type := 0
var details: RocoEdgeCatalogPetDetails


func _init(
	pet_found: bool,
	pet_id: int,
	pet_name: String,
	pet_resource_id: int,
	pet_path: String,
	pet_icon_path: String,
	pet_elements: Array[int],
	pet_experience_type: int,
	pet_details: RocoEdgeCatalogPetDetails
) -> void:
	found = pet_found
	id = pet_id
	name = pet_name
	resource_id = pet_resource_id
	path = pet_path
	icon_path = pet_icon_path
	elements = pet_elements
	experience_type = pet_experience_type
	details = pet_details


static func empty() -> RocoEdgeCatalogPet:
	var no_elements: Array[int] = []
	return RocoEdgeCatalogPet.new(
		false, 0, "", 0, "", "", no_elements, 0, RocoEdgeCatalogPetDetails.empty()
	)
