extends RefCounted
class_name RocoEdgeCatalogEquipment

## One equipment definition answered by the shared official static-data owner.
## `status` is the single discriminant and `found` is derived from it. `required_level`
## is `null` unless the definition is FOUND, so a missing record can never be mistaken
## for an item that is equippable at level 0.

enum Status { FOUND, MISSING, UNAVAILABLE }

var status: Status:
	get:
		return _status
var _status: Status = Status.UNAVAILABLE
var found: bool:
	get:
		return _status == Status.FOUND
var id := 0
var slot := 0
var name := ""
var required_level: Variant = null
var error_message := ""


func _init(
	equipment_status: Status,
	equipment_id: int,
	equipment_slot: int,
	equipment_name: String = "",
	equipment_required_level: Variant = null,
	equipment_error_message: String = ""
) -> void:
	_status = equipment_status
	id = equipment_id
	slot = equipment_slot
	name = equipment_name
	required_level = equipment_required_level
	error_message = equipment_error_message


static func missing(equipment_slot: int, equipment_id: int) -> RocoEdgeCatalogEquipment:
	return RocoEdgeCatalogEquipment.new(Status.MISSING, equipment_id, equipment_slot)


static func unavailable(
	equipment_slot: int,
	equipment_id: int,
	message: String
) -> RocoEdgeCatalogEquipment:
	return RocoEdgeCatalogEquipment.new(Status.UNAVAILABLE, equipment_id, equipment_slot, "", null, message)
