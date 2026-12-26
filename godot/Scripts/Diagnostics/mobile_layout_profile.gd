extends RefCounted
class_name RocoEdgeMobileLayoutProfile

## Two-dimensional mobile layout simulation and platform metric resolver.
## Login-safe: references no game-side views or inspector scripts.

const PHONE_DEFAULT_SW_DP := 412.0
const TABLET_DEFAULT_SW_DP := 768.0
const TABLET_SW_DP_THRESHOLD := 600.0
const MIN_ASPECT := 0.25
const MAX_ASPECT := 4.0
const MIN_SW_DP := 240.0
const MAX_SW_DP := 2400.0

var aspect_override := 0.0
var short_side_dp_override := 0.0
var safe_area_dp_override := Vector4.ZERO
var has_safe_area_override := false


class ParseResult:
	var ok: bool
	var error_message: String
	var profile: RocoEdgeMobileLayoutProfile
	var presentation: RocoEdgeInspectorPlatform.Presentation
	var presentation_explicit: bool
	var emulate_touch: bool

	func _init(
		next_ok: bool,
		next_error: String,
		next_profile: RocoEdgeMobileLayoutProfile,
		next_presentation: RocoEdgeInspectorPlatform.Presentation,
		next_explicit: bool,
		next_emulate_touch: bool
	) -> void:
		ok = next_ok
		error_message = next_error
		profile = next_profile
		presentation = next_presentation
		presentation_explicit = next_explicit
		emulate_touch = next_emulate_touch


func _init(
	next_aspect: float = 0.0,
	next_short_side_dp: float = 0.0,
	next_safe_area_dp: Vector4 = Vector4.ZERO,
	next_has_safe_area: bool = false
) -> void:
	aspect_override = next_aspect
	short_side_dp_override = next_short_side_dp
	safe_area_dp_override = next_safe_area_dp
	has_safe_area_override = next_has_safe_area


static func default_profile() -> RocoEdgeMobileLayoutProfile:
	return RocoEdgeMobileLayoutProfile.new()


func has_simulation() -> bool:
	return aspect_override > 0.0 or short_side_dp_override > 0.0 or has_safe_area_override


func equals(other: RocoEdgeMobileLayoutProfile) -> bool:
	if other == null:
		return not has_simulation()
	return (
		is_equal_approx(aspect_override, other.aspect_override)
		and is_equal_approx(short_side_dp_override, other.short_side_dp_override)
		and has_safe_area_override == other.has_safe_area_override
		and safe_area_dp_override.is_equal_approx(other.safe_area_dp_override)
	)


static func parse_aspect(raw: String) -> float:
	var text := raw.strip_edges()
	if text.is_empty():
		return -1.0
	if text.contains(":"):
		var parts := text.split(":", false)
		if parts.size() != 2 or not parts[0].is_valid_float() or not parts[1].is_valid_float():
			return -1.0
		var w := parts[0].to_float()
		var h := parts[1].to_float()
		if w <= 0.0 or h <= 0.0:
			return -1.0
		var ratio := w / h
		return ratio if ratio >= MIN_ASPECT and ratio <= MAX_ASPECT else -1.0
	if not text.is_valid_float():
		return -1.0
	var value := text.to_float()
	return value if value >= MIN_ASPECT and value <= MAX_ASPECT else -1.0


static func parse_safe_area(raw: String) -> PackedFloat32Array:
	var parts := raw.strip_edges().split(",", false)
	if parts.size() != 4:
		return PackedFloat32Array()
	var values := PackedFloat32Array()
	for part: String in parts:
		var trimmed := part.strip_edges()
		if not trimmed.is_valid_float():
			return PackedFloat32Array()
		var v := trimmed.to_float()
		if v < 0.0 or v > 400.0:
			return PackedFloat32Array()
		values.append(v)
	return values


static func from_user_args(
	arguments: PackedStringArray,
	initial_presentation: RocoEdgeInspectorPlatform.Presentation = RocoEdgeInspectorPlatform.Presentation.AUTO
) -> ParseResult:
	var presentation := initial_presentation
	var presentation_explicit := false
	var emulate_touch := false
	var aspect := 0.0
	var size_dp := 0.0
	var explicit_dp := 0.0
	var safe_area := Vector4.ZERO
	var has_safe := false
	for argument: String in arguments:
		if argument == "--emulate-touch":
			emulate_touch = true
		elif argument == "--ui" or argument.begins_with("--ui="):
			match argument:
				"--ui=auto":
					presentation = RocoEdgeInspectorPlatform.Presentation.AUTO
					presentation_explicit = true
				"--ui=mobile":
					presentation = RocoEdgeInspectorPlatform.Presentation.MOBILE
					presentation_explicit = true
				"--ui=desktop":
					presentation = RocoEdgeInspectorPlatform.Presentation.DESKTOP
					presentation_explicit = true
				_:
					return ParseResult.new(
						false,
						"Invalid UI argument '%s'; use --ui=auto, --ui=mobile or --ui=desktop after --" % argument,
						default_profile(),
						presentation,
						presentation_explicit,
						emulate_touch
					)
		elif argument == "--mobile-aspect" or argument.begins_with("--mobile-aspect="):
			var raw_aspect := argument.substr("--mobile-aspect=".length()) if argument.begins_with("--mobile-aspect=") else ""
			var parsed_aspect := parse_aspect(raw_aspect)
			if parsed_aspect <= 0.0:
				return ParseResult.new(
					false,
					"Invalid --mobile-aspect argument '%s'; use W:H (e.g. 20:9, 4:3) or a ratio between 0.25 and 4.0" % argument,
					default_profile(),
					presentation,
					presentation_explicit,
					emulate_touch
				)
			aspect = parsed_aspect
		elif argument == "--mobile-size" or argument.begins_with("--mobile-size="):
			var raw_size := argument.substr("--mobile-size=".length()).strip_edges().to_lower() if argument.begins_with("--mobile-size=") else ""
			match raw_size:
				"phone":
					size_dp = PHONE_DEFAULT_SW_DP
				"tablet":
					size_dp = TABLET_DEFAULT_SW_DP
				_:
					return ParseResult.new(
						false,
						"Invalid --mobile-size argument '%s'; use --mobile-size=phone or --mobile-size=tablet" % argument,
						default_profile(),
						presentation,
						presentation_explicit,
						emulate_touch
					)
		elif argument == "--mobile-dp" or argument.begins_with("--mobile-dp="):
			var raw_dp := argument.substr("--mobile-dp=".length()).strip_edges() if argument.begins_with("--mobile-dp=") else ""
			if not raw_dp.is_valid_float():
				return ParseResult.new(
					false,
					"Invalid --mobile-dp argument '%s'; provide a short-side dp value between 240 and 2400" % argument,
					default_profile(),
					presentation,
					presentation_explicit,
					emulate_touch
				)
			var parsed_dp := raw_dp.to_float()
			if parsed_dp < MIN_SW_DP or parsed_dp > MAX_SW_DP:
				return ParseResult.new(
					false,
					"Invalid --mobile-dp argument '%s'; provide a short-side dp value between 240 and 2400" % argument,
					default_profile(),
					presentation,
					presentation_explicit,
					emulate_touch
				)
			explicit_dp = parsed_dp
		elif argument == "--mobile-safe-area" or argument.begins_with("--mobile-safe-area="):
			var raw_safe := argument.substr("--mobile-safe-area=".length()) if argument.begins_with("--mobile-safe-area=") else ""
			var parsed_safe := parse_safe_area(raw_safe)
			if parsed_safe.size() != 4:
				return ParseResult.new(
					false,
					"Invalid --mobile-safe-area argument '%s'; use left,top,right,bottom in dp (e.g. 44,0,12,18)" % argument,
					default_profile(),
					presentation,
					presentation_explicit,
					emulate_touch
				)
			safe_area = Vector4(parsed_safe[0], parsed_safe[1], parsed_safe[2], parsed_safe[3])
			has_safe = true
	var effective_dp := explicit_dp if explicit_dp > 0.0 else size_dp
	var profile := RocoEdgeMobileLayoutProfile.new(aspect, effective_dp, safe_area, has_safe)
	if profile.has_simulation() and not presentation_explicit:
		presentation = RocoEdgeInspectorPlatform.Presentation.MOBILE
	return ParseResult.new(true, "", profile, presentation, presentation_explicit, emulate_touch)


## Physical pixel density (physical pixels per dp). Fixes iOS density (screen_get_scale)
## alongside Android DPI and supports simulated desktop density when --mobile-size / --mobile-dp is set.
func resolve_density(viewport_px: Vector2, platform: String = OS.get_name()) -> float:
	if short_side_dp_override > 0.0 and viewport_px.x > 0.0 and viewport_px.y > 0.0:
		var inset_sum := (safe_area_dp_override.y + safe_area_dp_override.w) if viewport_px.x >= viewport_px.y else (safe_area_dp_override.x + safe_area_dp_override.z)
		var short_px := minf(viewport_px.x, viewport_px.y)
		var denom := maxf(1.0, short_side_dp_override + (inset_sum if has_safe_area_override else 0.0))
		return clampf(short_px / denom, 0.5, 4.0)
	if platform == "Android":
		var dpi := DisplayServer.screen_get_dpi()
		if dpi > 0:
			return clampf(float(dpi) / 160.0, 1.0, 3.0)
	elif platform == "iOS":
		var scale := DisplayServer.screen_get_scale()
		if scale > 0.0:
			return clampf(scale, 1.0, 3.0)
	return 1.0


## Effective physical short-side dp used to choose PHONE vs TABLET chrome.
## Desktop `--ui=mobile` without an explicit --mobile-size / --mobile-dp defaults
## to PHONE so desktop launches preview the compact phone chrome predictably.
func resolve_short_side_dp(safe_rect_px: Rect2, density: float, platform: String = OS.get_name()) -> float:
	if short_side_dp_override > 0.0:
		return short_side_dp_override
	if platform not in ["Android", "iOS"]:
		return PHONE_DEFAULT_SW_DP
	if safe_rect_px.size.x <= 0.0 or safe_rect_px.size.y <= 0.0:
		return PHONE_DEFAULT_SW_DP
	var safe_density := density if density > 0.05 else 1.0
	return minf(safe_rect_px.size.x, safe_rect_px.size.y) / safe_density


## Resolves the usable safe rectangle in physical window pixels.
func resolve_safe_area_px(
	window_pixels: Rect2,
	density: float,
	platform: String = OS.get_name(),
	display_name: String = DisplayServer.get_name()
) -> Rect2:
	if not window_pixels.has_area():
		return window_pixels
	if has_safe_area_override:
		var left := safe_area_dp_override.x * density
		var top := safe_area_dp_override.y * density
		var right := safe_area_dp_override.z * density
		var bottom := safe_area_dp_override.w * density
		var max_inset_x := maxf(0.0, window_pixels.size.x - 64.0)
		var max_inset_y := maxf(0.0, window_pixels.size.y - 64.0)
		if left + right > max_inset_x and left + right > 0.0:
			var sx := max_inset_x / (left + right)
			left *= sx
			right *= sx
		if top + bottom > max_inset_y and top + bottom > 0.0:
			var sy := max_inset_y / (top + bottom)
			top *= sy
			bottom *= sy
		return Rect2(
			window_pixels.position + Vector2(left, top),
			window_pixels.size - Vector2(left + right, top + bottom)
		)
	if platform in ["Android", "iOS"] and display_name != "headless":
		var raw := DisplayServer.get_display_safe_area()
		if raw.size.x > 0 and raw.size.y > 0:
			var safe := Rect2(Vector2(raw.position), Vector2(raw.size))
			var clipped := window_pixels.intersection(safe)
			if clipped.size.x >= 64.0 and clipped.size.y >= 64.0:
				return clipped
	return window_pixels


class Metrics:
	var density: float
	var safe_rect_px: Rect2
	var short_side_dp: float

	func _init(next_density: float, next_safe_rect_px: Rect2, next_short_side_dp: float) -> void:
		density = next_density
		safe_rect_px = next_safe_rect_px
		short_side_dp = next_short_side_dp


## Resolves physical pixel density, safe area in physical pixels, and short-side dp
## in one pass so workspace, inspector, tooltips, settings and quick actions agree.
func resolve_metrics(
	window_pixels: Rect2,
	platform: String = OS.get_name(),
	display_name: String = DisplayServer.get_name()
) -> Metrics:
	var density := resolve_density(window_pixels.size, platform)
	var safe_px := resolve_safe_area_px(window_pixels, density, platform, display_name)
	var sw_dp := resolve_short_side_dp(safe_px, density, platform)
	return Metrics.new(density, safe_px, sw_dp)


## Computes a comfortable desktop preview window matching `aspect_override` inside `usable`.
func simulated_window_size(usable: Rect2i) -> Vector2i:
	if aspect_override <= 0.0:
		return Vector2i.ZERO
	var avail_w := float(usable.size.x) if usable.size.x > 0 else 1920.0
	var avail_h := float(usable.size.y) if usable.size.y > 0 else 1080.0
	var max_w := clampf(avail_w * 0.86, 640.0, 1680.0)
	var max_h := clampf(avail_h * 0.84, 420.0, 960.0)
	var w := max_w
	var h := w / aspect_override
	if h > max_h:
		h = max_h
		w = h * aspect_override
	return Vector2i(maxi(320, roundi(w)), maxi(240, roundi(h)))
