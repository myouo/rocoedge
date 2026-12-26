extends RefCounted
class_name RocoEdgeOfficialRoleSnapshot

## The slice of the account role the home header paints: the avatar layers and the achievement
## title/medal. The shell reads the native role once; the screen never sees the role DTO.

var preview_layers: Array[RocoEdgeResourceKey]
var achieve_id: int
var title_level: int
var selected_medal: int


func _init(
	role_preview_layers: Array[RocoEdgeResourceKey],
	role_achieve_id: int,
	role_title_level: int,
	role_selected_medal: int
) -> void:
	preview_layers = role_preview_layers
	achieve_id = role_achieve_id
	title_level = role_title_level
	selected_medal = role_selected_medal


static func from_detail(detail: RocoEdgeRoleDetail) -> RocoEdgeOfficialRoleSnapshot:
	return RocoEdgeOfficialRoleSnapshot.new(
		detail.preview_layers(),
		int(detail.achieve_id()),
		int(detail.title_level()),
		int(detail.selected_medal())
	)
