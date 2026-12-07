extends RefCounted
class_name RocoEdgeWindowTitle

## The desktop window title: `roco-edge_v<version> <name>#<uin> · VIP<n> | <server> | <scene>`.
## Only values the session actually reported are printed; an unknown name, uin, VIP level,
## server or scene keeps its segment out instead of leaving an empty placeholder.

const PREFIX := "roco-edge_v"


static func format(
	version: String,
	name: String,
	uin: int,
	is_vip: bool,
	vip_level: int,
	server: int,
	scene: int
) -> String:
	var title := PREFIX + version
	var identity := name
	if uin > 0:
		identity += "#%d" % uin
	if not identity.is_empty():
		title += " " + identity
	if is_vip and vip_level > 0:
		title += " · VIP%d" % vip_level
	if server > 0:
		title += " | %d" % server
	if scene > 0:
		title += " | %d" % scene
	return title
