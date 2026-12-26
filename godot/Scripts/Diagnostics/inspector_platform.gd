extends RefCounted
class_name RocoEdgeInspectorPlatform

enum Presentation { AUTO, MOBILE, DESKTOP }

# Authored composition sizes. Desktop keeps the shortcut toolbar row; mobile
# removes it and preserves the full-size 16:9 stage with the digest tucked into
# the side column below our roster instead of beneath the game canvas.
const DESKTOP_DESIGN_SIZE := Vector2(2371, 1332.5625)
const MOBILE_DESIGN_SIZE := Vector2(2371, 1263.5625)
const STAGE_RECT := Rect2(6, 6, 1761, 990.5625)
const MOBILE_STAGE_RECT := STAGE_RECT

static func uses_desktop(presentation: Presentation = Presentation.AUTO, platform: String = OS.get_name()) -> bool:
	match presentation:
		Presentation.MOBILE: return false
		Presentation.DESKTOP: return true
	return platform not in ["Android", "iOS"]

static func design_size(presentation: Presentation = Presentation.AUTO, platform: String = OS.get_name()) -> Vector2:
	return DESKTOP_DESIGN_SIZE if uses_desktop(presentation, platform) else MOBILE_DESIGN_SIZE

static func stage_rect(presentation: Presentation = Presentation.AUTO, platform: String = OS.get_name()) -> Rect2:
	return STAGE_RECT if uses_desktop(presentation, platform) else MOBILE_STAGE_RECT

static func mobile_solution(
	window_pixels: Rect2,
	profile: RocoEdgeMobileLayoutProfile = null,
	platform: String = OS.get_name(),
	own_visible: bool = true,
	rival_visible: bool = true,
	right_placement: bool = true,
	log_first: bool = false,
	display_name: String = DisplayServer.get_name()
) -> RocoEdgeMobileLayoutSolver.Solution:
	var active := profile if profile != null else RocoEdgeMobileLayoutProfile.default_profile()
	var metrics := active.resolve_metrics(window_pixels, platform, display_name)
	return RocoEdgeMobileLayoutSolver.solve(
		metrics.safe_rect_px, metrics.density, metrics.short_side_dp,
		own_visible, rival_visible, right_placement, log_first)
