extends RefCounted
class_name RocoEdgeWindowTitle

## The desktop window title: `roco-edge_v<version> <name>@<uin> · VIP<n> | <server> | <scene>`.
## Only enabled values the session actually reported are printed; an unknown or disabled
## name, uin, VIP level, server or scene keeps its segment out instead of leaving an empty
## placeholder.

const PREFIX := "roco-edge_v"


static func format(
	version: String,
	name: String,
	uin: int,
	is_vip: bool,
	vip_level: int,
	server: int,
	scene: int,
	show_nickname := true,
	show_uin := true,
	show_vip := true,
	show_server := true,
	show_scene := true
) -> String:
	var title := PREFIX + version
	var shown_name := name if show_nickname else ""
	var shown_uin := uin if show_uin else 0
	var identity := ""
	if not shown_name.is_empty() and shown_uin > 0:
		identity = "%s@%d" % [shown_name, shown_uin]
	elif not shown_name.is_empty():
		identity = shown_name
	elif shown_uin > 0:
		identity = "%d" % shown_uin
	if not identity.is_empty():
		title += " " + identity
	if show_vip and is_vip and vip_level > 0:
		title += " · VIP%d" % vip_level
	if show_server and server > 0:
		title += " | %d" % server
	if show_scene and scene > 0:
		title += " | %d" % scene
	return title
