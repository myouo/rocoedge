extends RefCounted
class_name RocoEdgeMobileLayoutSolver

## Pure two-dimensional mobile layout solver.
## Dimension 1 (safe-area aspect ratio R) picks the orthogonal Own-grid topology:
##   - ULTRA_WIDE   (R >= 1.95): Own 3x2 + wide vertical digest beside Stage + Rival 6x1
##   - STANDARD_WIDE (1.55 <= R < 1.95): Own 2x3 + vertical digest beside Stage + Rival 6x1
##   - COMPACT_TALL (R < 1.55): Own 1x6 vertical column beside Stage + Rival 6x1,
##                              with Battle Digest in a full-height vertical side drawer
## Dimension 2 (physical short-side dp) picks Chrome ergonomics:
##   - PHONE  (sw_dp < 600): hides QuickBar, shows compact 44dp floating capsule
##   - TABLET (sw_dp >= 600): shows full PC QuickBar, hides floating capsule
##
## Login-safe: references no game views or inspector scenes.

enum AspectTier { ULTRA_WIDE, STANDARD_WIDE, COMPACT_TALL, THREE_COLUMN }
enum SizeClass { PHONE, TABLET }
enum DigestMode { INLINE_SIDE, DRAWER }
enum LayoutMode { AUTO = 0, STANDARD_WIDE = 1, ULTRA_WIDE = 2, COMPACT_TALL = 3, THREE_COLUMN = 4 }

const ULTRA_WIDE_THRESHOLD := 1.95
const STANDARD_WIDE_THRESHOLD := 1.55

# Exact shared design units matching Tools/generate_desktop_inspector.py.
const CELL_W := 284.0
const CELL_H := 240.0
const GAP := 9.0
const MARGIN := 6.0
const OWN_V_GAP := 12.0
const LOG_GAP := 12.0
const SETTINGS_H := 48.0
const TOOLBAR_H := 60.0
const MOBILE_SIDE_SWITCH_H := 104.0
const MAIN_W := 1761.0
const STAGE_H := 990.5625
const FOOTER_H := 252.0

const OWN_2X3_W := 589.0
const OWN_2X3_H := 756.0
const OWN_3X2_W := 882.0
const OWN_3X2_H := 504.0
const OWN_1X6_W := 296.0
const OWN_1X6_H := 1497.0

const ULTRA_WIDE_MAX_DESIGN_W := 2960.0
const COMPANION_MIN_W := 340.0
const COMPANION_MAX_W := 440.0
const COMPANION_WIDTH_RATIO := 0.40
const THREE_COL_TOOLS_W := 384.0
const THREE_COL_COMPANION_H := 508.0
const DRAWER_WIDTH := 540.0
const DRAWER_HEADER_H := 44.0
const DRAWER_TOGGLE_SIZE := Vector2(88.0, 36.0)

const DESKTOP_DESIGN_SIZE := Vector2(2371.0, 1332.5625)
const DESKTOP_STAGE_RECT := Rect2(6.0, 6.0, 1761.0, 990.5625)


class Solution:
	var aspect_tier: AspectTier
	var size_class: SizeClass
	var digest_mode: DigestMode
	var show_toolbar: bool
	var show_floating_entry: bool
	var show_companion: bool
	var own_columns: int
	var own_native_size: Vector2
	var own_v_separation: int
	var rival_columns: int
	var rival_native_size: Vector2
	var rival_v_separation: int
	var design_size: Vector2
	var stage_rect: Rect2
	var toolbar_rect: Rect2
	var rival_rect: Rect2
	var settings_panel_rect: Rect2
	var own_rect: Rect2
	var log_rect: Rect2
	var companion_rect: Rect2
	var drawer_rect: Rect2
	var drawer_toggle_rect: Rect2
	var settings_button_rect: Rect2
	var safe_aspect: float
	var short_side_dp: float
	var density: float

	func _init(
		next_aspect_tier: AspectTier,
		next_size_class: SizeClass,
		next_digest_mode: DigestMode,
		next_show_toolbar: bool,
		next_show_floating_entry: bool,
		next_show_companion: bool,
		next_own_columns: int,
		next_own_native_size: Vector2,
		next_own_v_separation: int,
		next_rival_columns: int,
		next_rival_native_size: Vector2,
		next_rival_v_separation: int,
		next_design_size: Vector2,
		next_stage_rect: Rect2,
		next_toolbar_rect: Rect2,
		next_rival_rect: Rect2,
		next_settings_panel_rect: Rect2,
		next_own_rect: Rect2,
		next_log_rect: Rect2,
		next_companion_rect: Rect2,
		next_drawer_rect: Rect2,
		next_drawer_toggle_rect: Rect2,
		next_settings_button_rect: Rect2,
		next_safe_aspect: float,
		next_short_side_dp: float,
		next_density: float
	) -> void:
		aspect_tier = next_aspect_tier
		size_class = next_size_class
		digest_mode = next_digest_mode
		show_toolbar = next_show_toolbar
		show_floating_entry = next_show_floating_entry
		show_companion = next_show_companion
		own_columns = next_own_columns
		own_native_size = next_own_native_size
		own_v_separation = next_own_v_separation
		rival_columns = next_rival_columns
		rival_native_size = next_rival_native_size
		rival_v_separation = next_rival_v_separation
		design_size = next_design_size
		stage_rect = next_stage_rect
		toolbar_rect = next_toolbar_rect
		rival_rect = next_rival_rect
		settings_panel_rect = next_settings_panel_rect
		own_rect = next_own_rect
		log_rect = next_log_rect
		companion_rect = next_companion_rect
		drawer_rect = next_drawer_rect
		drawer_toggle_rect = next_drawer_toggle_rect
		settings_button_rect = next_settings_button_rect
		safe_aspect = next_safe_aspect
		short_side_dp = next_short_side_dp
		density = next_density


static func clamp_layout_mode(value: int) -> LayoutMode:
	match value:
		LayoutMode.STANDARD_WIDE:
			return LayoutMode.STANDARD_WIDE
		LayoutMode.ULTRA_WIDE:
			return LayoutMode.ULTRA_WIDE
		LayoutMode.COMPACT_TALL:
			return LayoutMode.COMPACT_TALL
		LayoutMode.THREE_COLUMN:
			return LayoutMode.THREE_COLUMN
		_:
			return LayoutMode.AUTO


static func classify_aspect(safe_aspect: float) -> AspectTier:
	if safe_aspect >= ULTRA_WIDE_THRESHOLD:
		return AspectTier.ULTRA_WIDE
	if safe_aspect >= STANDARD_WIDE_THRESHOLD:
		return AspectTier.STANDARD_WIDE
	return AspectTier.COMPACT_TALL


static func classify_size(short_side_dp: float) -> SizeClass:
	if short_side_dp >= RocoEdgeMobileLayoutProfile.TABLET_SW_DP_THRESHOLD:
		return SizeClass.TABLET
	return SizeClass.PHONE


static func solve(
	safe_rect_px: Rect2,
	density: float,
	short_side_dp: float,
	own_visible: bool = true,
	rival_visible: bool = true,
	right_placement: bool = true,
	log_first: bool = false,
	layout_mode: int = LayoutMode.AUTO,
	desktop_chrome: bool = false
) -> Solution:
	var safe_aspect := safe_rect_px.size.x / safe_rect_px.size.y if safe_rect_px.size.y > 0.0 else 16.0 / 9.0
	var resolved_mode := clamp_layout_mode(layout_mode)
	var aspect_tier: AspectTier
	match resolved_mode:
		LayoutMode.STANDARD_WIDE:
			aspect_tier = AspectTier.STANDARD_WIDE
		LayoutMode.ULTRA_WIDE:
			aspect_tier = AspectTier.ULTRA_WIDE
		LayoutMode.COMPACT_TALL:
			aspect_tier = AspectTier.COMPACT_TALL
		LayoutMode.THREE_COLUMN:
			aspect_tier = AspectTier.THREE_COLUMN
		_:
			aspect_tier = AspectTier.STANDARD_WIDE if desktop_chrome else classify_aspect(safe_aspect)
	var size_class := SizeClass.TABLET if desktop_chrome else classify_size(short_side_dp)

	if aspect_tier == AspectTier.THREE_COLUMN:
		return _solve_three_column(
			safe_aspect,
			size_class,
			density,
			short_side_dp,
			own_visible,
			rival_visible,
			right_placement,
			log_first,
			desktop_chrome
		)

	var show_toolbar := true if desktop_chrome else (size_class == SizeClass.TABLET)
	var digest_mode := DigestMode.DRAWER if aspect_tier == AspectTier.COMPACT_TALL else DigestMode.INLINE_SIDE
	var show_companion := aspect_tier == AspectTier.ULTRA_WIDE and own_visible
	# A tablet supports a toolbar but only mounts its row alongside a footer.
	# Keep a touch route back to settings even when both rosters are hidden.
	var has_toolbar_row := show_toolbar and rival_visible
	var show_floating := not desktop_chrome and not has_toolbar_row and not show_companion
	var side_switch := not desktop_chrome and not show_toolbar and not own_visible and rival_visible
	var toolbar_y := MARGIN + STAGE_H + GAP
	var row_h := MOBILE_SIDE_SWITCH_H if side_switch else TOOLBAR_H
	var footer_y := toolbar_y + row_h + GAP if has_toolbar_row or side_switch else toolbar_y
	var total_h := (footer_y + FOOTER_H + MARGIN) if rival_visible else (MARGIN + STAGE_H + MARGIN)
	var inner_h := total_h - MARGIN * 2.0
	var settings_reserve := (SETTINGS_H + LOG_GAP) if (desktop_chrome and own_visible and not rival_visible) else 0.0

	var own_columns := 2
	var own_native := Vector2(OWN_2X3_W, OWN_2X3_H)
	var own_v_sep := int(OWN_V_GAP)
	var side_w := 0.0
	var own_slot_h := 0.0
	var log_slot_h := 0.0

	if aspect_tier == AspectTier.ULTRA_WIDE:
		own_columns = 3
		own_native = Vector2(OWN_3X2_W, OWN_3X2_H)
		own_v_sep = int(OWN_V_GAP)
		if own_visible:
			var base_w := MARGIN * 2.0 + MAIN_W + GAP + OWN_3X2_W
			var target_w := clampf(total_h * safe_aspect, base_w, ULTRA_WIDE_MAX_DESIGN_W)
			side_w = target_w - MARGIN * 2.0 - MAIN_W - GAP
			var usable_h := maxf(1.0, inner_h - settings_reserve)
			var max_own_h := usable_h * (0.52 if rival_visible else 0.56)
			var own_scale := minf(side_w / OWN_3X2_W, max_own_h / OWN_3X2_H)
			own_slot_h = OWN_3X2_H * own_scale
			log_slot_h = maxf(0.0, usable_h - own_slot_h - LOG_GAP)
	elif aspect_tier == AspectTier.COMPACT_TALL:
		own_columns = 1
		own_native = Vector2(OWN_1X6_W, OWN_1X6_H)
		own_v_sep = int(GAP)
		if own_visible:
			var header_reserve := (DRAWER_HEADER_H + GAP) if not has_toolbar_row else 0.0
			var footer_settings_reserve := (SETTINGS_H + GAP) if (desktop_chrome and not rival_visible) else 0.0
			var own_avail_h := maxf(1.0, inner_h - header_reserve - footer_settings_reserve)
			var own_scale := own_avail_h / OWN_1X6_H
			side_w = OWN_1X6_W * own_scale
			own_slot_h = own_avail_h
			log_slot_h = 0.0
	else:
		own_columns = 2
		own_native = Vector2(OWN_2X3_W, OWN_2X3_H)
		own_v_sep = int(OWN_V_GAP)
		if own_visible:
			side_w = OWN_2X3_W
			own_slot_h = OWN_2X3_H
			log_slot_h = maxf(0.0, inner_h - settings_reserve - own_slot_h - LOG_GAP)

	var total_w := MARGIN * 2.0 + MAIN_W + ((side_w + GAP) if own_visible else 0.0)
	var stage_x := (MARGIN + side_w + GAP) if (own_visible and not right_placement) else MARGIN
	var own_x := MARGIN if not right_placement else (MARGIN + MAIN_W + GAP)

	var stage_rect := Rect2(stage_x, MARGIN, MAIN_W, STAGE_H)
	var toolbar_rect := Rect2(stage_x, toolbar_y, MAIN_W, row_h) if show_toolbar or side_switch else Rect2()
	var rival_rect := Rect2(stage_x, footer_y, MAIN_W, FOOTER_H)

	var own_rect := Rect2()
	var log_rect := Rect2()
	var companion_rect := Rect2()
	var toggle_rect := Rect2()
	if own_visible:
		if digest_mode == DigestMode.INLINE_SIDE:
			var log_y := MARGIN if log_first else (MARGIN + own_slot_h + LOG_GAP)
			var own_y := (MARGIN + log_slot_h + LOG_GAP) if log_first else MARGIN
			own_rect = Rect2(own_x, own_y, side_w, own_slot_h)
			if show_companion and log_slot_h > 0.0:
				var companion_w := clampf(side_w * COMPANION_WIDTH_RATIO, COMPANION_MIN_W, COMPANION_MAX_W)
				var digest_w := maxf(240.0, side_w - companion_w - GAP)
				companion_w = maxf(0.0, side_w - digest_w - GAP)
				if right_placement:
					# Outer right edge sits directly under the player's right thumb.
					log_rect = Rect2(own_x, log_y, digest_w, log_slot_h)
					companion_rect = Rect2(own_x + digest_w + GAP, log_y, companion_w, log_slot_h)
				else:
					# Outer left edge sits directly under the player's left thumb.
					companion_rect = Rect2(own_x, log_y, companion_w, log_slot_h)
					log_rect = Rect2(own_x + companion_w + GAP, log_y, digest_w, log_slot_h)
			else:
				log_rect = Rect2(own_x, log_y, side_w, log_slot_h)
		else:
			if has_toolbar_row:
				own_rect = Rect2(own_x, MARGIN, side_w, own_slot_h)
			else:
				toggle_rect = Rect2(own_x, MARGIN, side_w, DRAWER_HEADER_H)
				own_rect = Rect2(own_x, MARGIN + DRAWER_HEADER_H + GAP, side_w, own_slot_h)

	var drawer_w := minf(DRAWER_WIDTH, total_w - MARGIN * 4.0)
	var drawer_x := (total_w - MARGIN - drawer_w) if right_placement else MARGIN
	var drawer_rect := Rect2(drawer_x, MARGIN, drawer_w, inner_h)

	if not toggle_rect.has_area():
		var toggle_x := (total_w - MARGIN - DRAWER_TOGGLE_SIZE.x - 4.0) if right_placement else (MARGIN + 4.0)
		toggle_rect = Rect2(toggle_x, MARGIN + 4.0, DRAWER_TOGGLE_SIZE.x, DRAWER_TOGGLE_SIZE.y)

	var settings_btn_rect := Rect2()
	if desktop_chrome:
		if own_visible:
			settings_btn_rect = Rect2(
				own_x + MARGIN,
				total_h - MARGIN - SETTINGS_H,
				maxf(0.0, side_w - 2.0 * MARGIN),
				SETTINGS_H
			)
		else:
			settings_btn_rect = Rect2(
				total_w - MARGIN - 44.0,
				(MARGIN + STAGE_H + GAP + 1.0) if rival_visible else (MARGIN + 4.0),
				40.0,
				30.0 if rival_visible else 40.0
			)

	return Solution.new(
		aspect_tier,
		size_class,
		digest_mode,
		show_toolbar,
		show_floating,
		show_companion,
		own_columns,
		own_native,
		own_v_sep,
		6,
		Vector2(MAIN_W, FOOTER_H),
		0,
		Vector2(total_w, total_h),
		stage_rect,
		toolbar_rect,
		rival_rect,
		rival_rect,
		own_rect,
		log_rect,
		companion_rect,
		drawer_rect,
		toggle_rect,
		settings_btn_rect,
		safe_aspect,
		short_side_dp,
		density
	)


## Three-column split layout:
##   - Center: full-height 16:9 game stage (no bottom footer bar)
##   - Tools side (default Left): Battle Digest (top) + Quick Actions Companion (bottom)
##   - Roster side (default Right): Own 2x3 (top) + Rival 2x3 (bottom)
static func _solve_three_column(
	safe_aspect: float,
	size_class: SizeClass,
	density: float,
	short_side_dp: float,
	own_visible: bool,
	rival_visible: bool,
	right_placement: bool,
	log_first: bool,
	desktop_chrome: bool
) -> Solution:
	var any_roster := own_visible or rival_visible
	var total_h := MARGIN * 2.0 + STAGE_H
	var inner_h := STAGE_H
	var both_rosters := own_visible and rival_visible
	var tools_w := THREE_COL_TOOLS_W if any_roster else 0.0
	var roster_w := 0.0
	var own_slot_h := 0.0
	var rival_slot_h := 0.0
	if both_rosters:
		var half_h := (inner_h - GAP) * 0.5
		var scale := half_h / OWN_2X3_H
		roster_w = OWN_2X3_W * scale
		own_slot_h = half_h
		rival_slot_h = half_h
	elif any_roster:
		var scale := minf(1.0, inner_h / OWN_2X3_H)
		roster_w = OWN_2X3_W * scale
		own_slot_h = OWN_2X3_H * scale if own_visible else 0.0
		rival_slot_h = OWN_2X3_H * scale if rival_visible else 0.0

	var total_w := MARGIN * 2.0 + MAIN_W
	if any_roster:
		total_w += tools_w + GAP + roster_w + GAP

	var tools_x := MARGIN
	var stage_x := MARGIN
	var roster_x := MARGIN
	if any_roster:
		if right_placement:
			tools_x = MARGIN
			stage_x = MARGIN + tools_w + GAP
			roster_x = stage_x + MAIN_W + GAP
		else:
			roster_x = MARGIN
			stage_x = MARGIN + roster_w + GAP
			tools_x = stage_x + MAIN_W + GAP

	var stage_rect := Rect2(stage_x, MARGIN, MAIN_W, STAGE_H)
	var settings_panel_rect := Rect2(stage_x, MARGIN + STAGE_H - FOOTER_H, MAIN_W, FOOTER_H)
	var own_rect := Rect2()
	var rival_rect := Rect2()
	var log_rect := Rect2()
	var companion_rect := Rect2()

	if any_roster:
		var companion_h := minf(THREE_COL_COMPANION_H, inner_h * 0.54)
		var digest_h := maxf(120.0, inner_h - companion_h - GAP)
		if log_first:
			companion_rect = Rect2(tools_x, MARGIN, tools_w, companion_h)
			log_rect = Rect2(tools_x, MARGIN + companion_h + GAP, tools_w, digest_h)
		else:
			log_rect = Rect2(tools_x, MARGIN, tools_w, digest_h)
			companion_rect = Rect2(tools_x, MARGIN + digest_h + GAP, tools_w, companion_h)
		if both_rosters:
			own_rect = Rect2(roster_x, MARGIN, roster_w, own_slot_h)
			rival_rect = Rect2(roster_x, MARGIN + own_slot_h + GAP, roster_w, rival_slot_h)
		elif own_visible:
			var centered_y := MARGIN + maxf(0.0, (inner_h - own_slot_h) * 0.5)
			own_rect = Rect2(roster_x, centered_y, roster_w, own_slot_h)
		elif rival_visible:
			var centered_y := MARGIN + maxf(0.0, (inner_h - rival_slot_h) * 0.5)
			rival_rect = Rect2(roster_x, centered_y, roster_w, rival_slot_h)

	var settings_btn_rect := Rect2()
	if desktop_chrome and not any_roster:
		settings_btn_rect = Rect2(total_w - MARGIN - 44.0, MARGIN + 4.0, 40.0, 40.0)

	var show_companion := any_roster
	var show_floating := false if desktop_chrome else (not any_roster)

	return Solution.new(
		AspectTier.THREE_COLUMN,
		size_class,
		DigestMode.INLINE_SIDE,
		false,
		show_floating,
		show_companion,
		2,
		Vector2(OWN_2X3_W, OWN_2X3_H),
		int(OWN_V_GAP),
		2,
		Vector2(OWN_2X3_W, OWN_2X3_H),
		int(OWN_V_GAP),
		Vector2(total_w, total_h),
		stage_rect,
		Rect2(),
		rival_rect,
		settings_panel_rect,
		own_rect,
		log_rect,
		companion_rect,
		Rect2(),
		Rect2(),
		settings_btn_rect,
		safe_aspect,
		short_side_dp,
		density
	)


## Maps a design-space rectangle into the available canvas rectangle using the
## same uniform aspect-preserving fit the inspector uses.
static func fit_rect_in_available(available: Rect2, design_size: Vector2, design_rect: Rect2) -> Rect2:
	if not available.has_area() or design_size.x <= 0.0 or design_size.y <= 0.0:
		return Rect2()
	var factor := minf(available.size.x / design_size.x, available.size.y / design_size.y)
	var layout_origin := (available.size - design_size * factor) / 2.0
	return Rect2(
		available.position + layout_origin + design_rect.position * factor,
		design_rect.size * factor
	)
