extends RefCounted
class_name RocoEdgeQuickActionsOverlayLayout


## 物理安全区上的悬浮入口与菜单几何：只做像素与缩放换算，不读写节点。
## 协调器负责读取视口、保存高度，并把 `Placement` 写进场景。
## The floating entry is a compact 44dp capsule docked to the left or right
## safe-area edge so it stays touchable without crowding the battle canvas.
const ENTRY_SIZE := Vector2(44, 44)
const MENU_GAP := 8.0
const MENU_MARGIN := 8.0
const MENU_TARGET_WIDTH := 440.0
const MENU_MIN_WIDTH := 300.0
const MENU_MAX_HEIGHT := 420.0
const MENU_COMFORTABLE_MIN_HEIGHT := 300.0
const MIN_MENU_DENSITY := 0.5

var stretch := Vector2.ONE
var density := 1.0
var window_pixels := Rect2()
var height := 0.5
var dock_right := false
var centered := false
var _menu_density := 1.0


## 一次布局的结果；坐标是画布坐标，尺寸也是画布尺寸。
class Placement:
	var entry_scale := Vector2.ONE
	var entry_visible := true
	var entry_position := Vector2.ZERO
	var menu_scale := Vector2.ONE
	var menu_size := Vector2.ZERO
	var menu_x := 0.0


func configure(pixels: Rect2, pixel_density: float, stretch_value: Vector2) -> void:
	window_pixels = pixels
	density = pixel_density
	stretch = stretch_value


func travel() -> float:
	return maxf(0, window_pixels.size.y - ENTRY_SIZE.y * density)


func entry_pixel_x() -> float:
	if dock_right:
		return maxf(window_pixels.position.x, window_pixels.end.x - ENTRY_SIZE.x * density)
	return window_pixels.position.x


func entry_pixel_y() -> float:
	return window_pixels.position.y + travel() * height


## 拖动时把入口的像素纵坐标换算成保存的相对高度。
func drag_to(pixel_y: float) -> void:
	var span := travel()
	height = clampf((pixel_y - window_pixels.position.y) / span, 0.0, 1.0) if span > 0 else 0.5


## 横向拖动超过安全区中线时自动吸附到另一侧边缘。
func snap_side_for_pixel_x(pixel_x: float) -> void:
	if window_pixels.size.x > 0.0:
		dock_right = pixel_x >= window_pixels.get_center().x


func placement(expanded: bool, menu_min_size: Vector2) -> Placement:
	var result := Placement.new()
	var menu_bounds := window_pixels.grow(-MENU_MARGIN * density)
	result.entry_scale = Vector2.ONE * density / stretch
	result.entry_position = Vector2(entry_pixel_x(), entry_pixel_y()) / stretch
	# MobileQuickActions is authored in true mobile dp (14dp body, 34-40dp controls,
	# 3-col pet grid). Keep 1:1 physical dp whenever the safe area comfortably hosts
	# the panel, and smoothly scale down for both floating-entry and centered modes on
	# very short or tightly inset screens so chrome never crushes the scroll body.
	var target_min_w := maxf(MENU_MIN_WIDTH, menu_min_size.x)
	var target_min_h := maxf(MENU_COMFORTABLE_MIN_HEIGHT, menu_min_size.y)
	var fit_w := (menu_bounds.size.x * 0.96) / target_min_w if target_min_w > 0.0 else density
	var fit_h := (menu_bounds.size.y * 0.94) / target_min_h if target_min_h > 0.0 else density
	var fit_density := minf(fit_w, fit_h)
	var menu_density := clampf(minf(density, fit_density), minf(MIN_MENU_DENSITY, density), density)
	_menu_density = menu_density
	result.menu_scale = Vector2.ONE * menu_density / stretch
	var menu_x := 0.0
	var width := 0.0
	if centered:
		width = minf(MENU_TARGET_WIDTH * menu_density, menu_bounds.size.x)
		result.entry_visible = false
	elif dock_right:
		var available_right := entry_pixel_x() - MENU_GAP * density - menu_bounds.position.x
		width = minf(MENU_TARGET_WIDTH * menu_density, available_right)
		menu_x = entry_pixel_x() - MENU_GAP * density - width
		result.entry_visible = true
	else:
		menu_x = window_pixels.position.x + (ENTRY_SIZE.x + MENU_GAP) * density
		width = minf(MENU_TARGET_WIDTH * menu_density, menu_bounds.end.x - menu_x)
		result.entry_visible = true
	if not centered and width / menu_density < MENU_MIN_WIDTH:
		menu_x = menu_bounds.position.x
		width = minf(MENU_TARGET_WIDTH * menu_density, menu_bounds.size.x)
		result.entry_visible = not expanded
	var max_menu_h := minf(MENU_MAX_HEIGHT * menu_density, menu_bounds.size.y * 0.92)
	result.menu_size = (Vector2(maxf(0.0, width), max_menu_h) / menu_density).max(menu_min_size)
	# Hard guard: if a page's minimum size would still push pixels beyond safe bounds,
	# restrain scale to keep the whole sheet enclosed within menu_bounds.
	if menu_bounds.size.x > 0.0 and menu_bounds.size.y > 0.0:
		var overflow_guard := minf(
			menu_bounds.size.x / maxf(1.0, result.menu_size.x),
			menu_bounds.size.y / maxf(1.0, result.menu_size.y)
		)
		if overflow_guard < menu_density:
			menu_density = maxf(0.1, overflow_guard)
			_menu_density = menu_density
			result.menu_scale = Vector2.ONE * menu_density / stretch
	if centered:
		menu_x = menu_bounds.position.x + maxf(0.0, (menu_bounds.size.x - result.menu_size.x * menu_density) * 0.5)
	elif dock_right and result.entry_visible:
		menu_x = maxf(menu_bounds.position.x, entry_pixel_x() - MENU_GAP * density - result.menu_size.x * menu_density)
	elif not result.entry_visible:
		menu_x = menu_bounds.position.x + maxf(0.0, (menu_bounds.size.x - result.menu_size.x * menu_density) * 0.5)
	else:
		menu_x = clampf(menu_x, menu_bounds.position.x, maxf(menu_bounds.position.x, menu_bounds.end.x - result.menu_size.x * menu_density))
	result.menu_x = menu_x
	return result


## 菜单落下后的垂直位置。用控件实际高度，因为容器可能把它撑得比请求更高。
func menu_position(menu_x: float, menu_height: float) -> Vector2:
	var menu_bounds := window_pixels.grow(-MENU_MARGIN * density)
	var pixel_height := menu_height * _menu_density
	if centered:
		var cy := menu_bounds.position.y + maxf(0.0, (menu_bounds.size.y - pixel_height) * 0.5)
		return Vector2(menu_x, cy) / stretch
	var y := clampf(entry_pixel_y() + ENTRY_SIZE.y * density / 2 - pixel_height / 2, menu_bounds.position.y, maxf(menu_bounds.position.y, menu_bounds.end.y - pixel_height))
	return Vector2(menu_x, y) / stretch
