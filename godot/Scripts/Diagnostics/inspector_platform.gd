extends RefCounted
class_name RocoEdgeInspectorPlatform

enum Presentation { AUTO, MOBILE, DESKTOP }

# Authored composition sizes. Desktop keeps the shortcut toolbar row; mobile
# removes it and shrinks the stage & digest moderately to enlarge perspective cells.
const DESKTOP_DESIGN_SIZE := Vector2(2371, 1332.5625)
const MOBILE_DESIGN_SIZE := Vector2(1984.24, 1180.19)
const STAGE_RECT := Rect2(6, 6, 1761, 990.5625)
const MOBILE_STAGE_RECT := Rect2(6, 6, 1280, 720)

static func uses_desktop(presentation: Presentation = Presentation.AUTO, platform: String = OS.get_name()) -> bool:
	match presentation:
		Presentation.MOBILE: return false
		Presentation.DESKTOP: return true
	return platform not in ["Android", "iOS"]

static func design_size(presentation: Presentation = Presentation.AUTO, platform: String = OS.get_name()) -> Vector2:
	return DESKTOP_DESIGN_SIZE if uses_desktop(presentation, platform) else MOBILE_DESIGN_SIZE

static func stage_rect(presentation: Presentation = Presentation.AUTO, platform: String = OS.get_name()) -> Rect2:
	return STAGE_RECT if uses_desktop(presentation, platform) else MOBILE_STAGE_RECT
