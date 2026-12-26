extends RefCounted
class_name RocoEdgeCatalogItem

## One bag-item definition answered by the shared official static-data owner.
## `status` is the single discriminant; `found` is derived from it, so a caller can
## never construct an item that claims both "found" and "missing". The payload fields
## are only authoritative for FOUND records.

enum Status { FOUND, MISSING, UNAVAILABLE }

var status: Status:
	get:
		return _status
var _status: Status = Status.UNAVAILABLE
var found: bool:
	get:
		return _status == Status.FOUND
var id := 0
var name := ""
var description := ""
## Closed official type markers from the shared ItemInfo. Presentation routes on these;
## it never re-derives them from the instance id.
var item_type := 0
var subtype := 0
var error_message := ""
## Shared item-use flow projected from the official definition; null on non-FOUND records.
var use_route: Variant = null  # dynamic: closed route enum value supplied by the host, absent otherwise


func _init(
	item_status: Status,
	item_id: int,
	item_name: String = "",
	item_description: String = "",
	item_item_type: int = 0,
	item_subtype: int = 0,
	item_error_message: String = "",
	item_use_route: Variant = null  # dynamic: closed route enum value supplied by the host
) -> void:
	_status = item_status
	id = item_id
	name = item_name
	description = item_description
	item_type = item_item_type
	subtype = item_subtype
	error_message = item_error_message
	use_route = item_use_route


static func missing(item_id: int) -> RocoEdgeCatalogItem:
	return RocoEdgeCatalogItem.new(Status.MISSING, item_id)


static func unavailable(item_id: int, message: String) -> RocoEdgeCatalogItem:
	return RocoEdgeCatalogItem.new(Status.UNAVAILABLE, item_id, "", "", 0, 0, message)
