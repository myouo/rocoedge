extends RefCounted
class_name RocoEdgeQuickActionsOverlayLayout


## 物理屏幕上的悬浮入口与菜单几何：只做像素与缩放换算，不读写节点。
## 协调器负责读取视口、保存高度，并把 `Placement` 写进场景。
## The floating entry is pinned to the physical screen edge, so its size is the
## actual touch target on phones rather than a scaled game-canvas measurement.
const ENTRY_SIZE := Vector2(80, 64)
const MENU_GAP := 8.0
const MENU_MARGIN := 8.0

var stretch := Vector2.ONE
var density := 1.0
var window_pixels := Rect2()
var height := 0.5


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


func entry_pixel_y() -> float:
	return window_pixels.position.y + travel() * height


## 拖动时把入口的像素纵坐标换算成保存的相对高度。
func drag_to(pixel_y: float) -> void:
	var span := travel()
	height = clampf((pixel_y - window_pixels.position.y) / span, 0.0, 1.0) if span > 0 else 0.5


func placement(expanded: bool, menu_min_size: Vector2) -> Placement:
	var result := Placement.new()
	var menu_bounds := window_pixels.grow(-MENU_MARGIN * density)
	result.entry_scale = Vector2.ONE * density / stretch
	result.entry_position = Vector2(window_pixels.position.x, entry_pixel_y()) / stretch
	result.menu_scale = Vector2.ONE * density / stretch
	var menu_x := window_pixels.position.x + (ENTRY_SIZE.x + MENU_GAP) * density
	var width := minf(448 * density, menu_bounds.end.x - menu_x)
	if width / density < 320:
		menu_x = menu_bounds.position.x
		width = minf(448 * density, menu_bounds.size.x)
		result.entry_visible = not expanded
	else:
		result.entry_visible = true
	var menu_height := minf(580 * density, menu_bounds.size.y)
	result.menu_size = (Vector2(maxf(0, width), menu_height) / density).max(menu_min_size)
	result.menu_x = menu_x
	return result


## 菜单落下后的垂直位置。用控件实际高度，因为容器可能把它撑得比请求更高。
func menu_position(menu_x: float, menu_height: float) -> Vector2:
	var menu_bounds := window_pixels.grow(-MENU_MARGIN * density)
	var pixel_height := menu_height * density
	var y := clampf(entry_pixel_y() + ENTRY_SIZE.y * density / 2 - pixel_height / 2, menu_bounds.position.y, maxf(menu_bounds.position.y, menu_bounds.end.y - pixel_height))
	return Vector2(menu_x, y) / stretch
