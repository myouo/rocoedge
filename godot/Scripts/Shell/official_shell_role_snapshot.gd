extends RefCounted
class_name RocoEdgeOfficialRoleSnapshot

## The slice of the account role the home header paints: the avatar layers and the achievement
## title/medal. The shell reads the native role once; the screen never sees the role DTO.

var avatar: PackedInt32Array
var dazzle_avatar: bool
var dazzle_items: PackedInt32Array
var avatar_transform_id: int
var achieve_id: int
var title_level: int
var selected_medal: int


func _init(
	role_avatar: PackedInt32Array,
	role_dazzle_avatar: bool,
	role_dazzle_items: PackedInt32Array,
	role_avatar_transform_id: int,
	role_achieve_id: int,
	role_title_level: int,
	role_selected_medal: int
) -> void:
	avatar = role_avatar
	dazzle_avatar = role_dazzle_avatar
	dazzle_items = role_dazzle_items
	avatar_transform_id = role_avatar_transform_id
	achieve_id = role_achieve_id
	title_level = role_title_level
	selected_medal = role_selected_medal


static func from_detail(detail: RocoEdgeRoleDetail) -> RocoEdgeOfficialRoleSnapshot:
	return RocoEdgeOfficialRoleSnapshot.new(
		detail.avatar(),
		detail.dazzle_avatar(),
		detail.dazzle_items(),
		int(detail.avatar_transform_id()),
		int(detail.achieve_id()),
		int(detail.title_level()),
		int(detail.selected_medal())
	)
