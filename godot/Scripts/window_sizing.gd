extends RefCounted
class_name RocoEdgeWindowSizing

## Desktop startup window policy. Keeps the logical 1600x900 viewport contract
## intact while sizing the OS window up to 1920x1080 when the monitor can fit
## it comfortably, or maximizing on 1080p / DPI-scaled laptops so the bottom
## rival inspector never clips under the taskbar.

enum StartupMode { AUTO = 0, WINDOW_1600 = 1, WINDOW_1280 = 2, MAXIMIZED = 3 }

const TARGET_SIZE := Vector2i(1920, 1080)
const WINDOW_1600_SIZE := Vector2i(1600, 900)
const WINDOW_1280_SIZE := Vector2i(1280, 720)
const CHROME_MARGIN := Vector2i(16, 44)


class Plan:
	var maximize: bool
	var size: Vector2i
	var position: Vector2i

	func _init(value_maximize: bool, value_size: Vector2i, value_position: Vector2i) -> void:
		maximize = value_maximize
		size = value_size
		position = value_position


static func _plan_windowed_or_maximize(usable: Rect2i, target: Vector2i) -> Plan:
	if usable.size.x <= 0 or usable.size.y <= 0:
		return Plan.new(false, target, Vector2i.ZERO)
	if usable.size.x >= target.x + CHROME_MARGIN.x and usable.size.y >= target.y + CHROME_MARGIN.y:
		var origin := usable.position + (usable.size - target) / 2
		return Plan.new(false, target, origin)
	return Plan.new(true, usable.size, usable.position)


static func plan_for_usable_rect(usable: Rect2i) -> Plan:
	return _plan_windowed_or_maximize(usable, TARGET_SIZE)


static func plan_for_mode(usable: Rect2i, mode: int) -> Plan:
	match mode:
		StartupMode.WINDOW_1600:
			return _plan_windowed_or_maximize(usable, WINDOW_1600_SIZE)
		StartupMode.WINDOW_1280:
			return _plan_windowed_or_maximize(usable, WINDOW_1280_SIZE)
		StartupMode.MAXIMIZED:
			return Plan.new(true, usable.size, usable.position)
		_:
			return plan_for_usable_rect(usable)


static func _presentation_from_args(arguments: PackedStringArray) -> RocoEdgeInspectorPlatform.Presentation:
	var parsed := RocoEdgeMobileLayoutProfile.from_user_args(arguments)
	return parsed.presentation


static func _is_interactive_window(display_name: String, cmdline_args: PackedStringArray) -> bool:
	if display_name == "headless":
		return false
	for argument: String in cmdline_args:
		if argument == "--script" or argument == "-s" or argument == "--headless":
			return false
	return true


static func should_apply_desktop_startup(
		display_name: String = DisplayServer.get_name(),
		cmdline_args: PackedStringArray = OS.get_cmdline_args(),
		user_args: PackedStringArray = OS.get_cmdline_user_args(),
		platform: String = OS.get_name()) -> bool:
	if not _is_interactive_window(display_name, cmdline_args):
		return false
	return RocoEdgeInspectorPlatform.uses_desktop(_presentation_from_args(user_args), platform)


static func plan_for_mobile_simulation(usable: Rect2i, profile: RocoEdgeMobileLayoutProfile) -> Plan:
	if profile == null or profile.aspect_override <= 0.0:
		return Plan.new(false, Vector2i.ZERO, Vector2i.ZERO)
	var target := profile.simulated_window_size(usable)
	if usable.size.x <= 0 or usable.size.y <= 0:
		return Plan.new(false, target, Vector2i.ZERO)
	var origin := usable.position + (usable.size - target) / 2
	return Plan.new(false, target, origin)


static func apply_mobile_simulation_startup(
		window: Window,
		cmdline_args: PackedStringArray = OS.get_cmdline_args(),
		user_args: PackedStringArray = OS.get_cmdline_user_args(),
		platform: String = OS.get_name()) -> void:
	if window == null or platform in ["Android", "iOS"]:
		return
	if not _is_interactive_window(DisplayServer.get_name(), cmdline_args):
		return
	var parsed := RocoEdgeMobileLayoutProfile.from_user_args(user_args)
	if not parsed.ok or parsed.profile.aspect_override <= 0.0:
		return
	var usable := DisplayServer.screen_get_usable_rect(window.current_screen)
	var plan := plan_for_mobile_simulation(usable, parsed.profile)
	if plan.size.x <= 0 or plan.size.y <= 0:
		return
	window.mode = Window.MODE_WINDOWED
	window.size = plan.size
	window.position = plan.position


static func apply_desktop_preference(
		window: Window,
		mode: int,
		cmdline_args: PackedStringArray = OS.get_cmdline_args(),
		user_args: PackedStringArray = OS.get_cmdline_user_args(),
		platform: String = OS.get_name()) -> void:
	if window == null or not should_apply_desktop_startup(DisplayServer.get_name(), cmdline_args, user_args, platform):
		return
	var usable := DisplayServer.screen_get_usable_rect(window.current_screen)
	var plan := plan_for_mode(usable, mode)
	if plan.maximize:
		window.mode = Window.MODE_MAXIMIZED
		return
	window.mode = Window.MODE_WINDOWED
	window.size = plan.size
	window.position = plan.position


static func apply_desktop_startup(
		window: Window,
		cmdline_args: PackedStringArray = OS.get_cmdline_args(),
		user_args: PackedStringArray = OS.get_cmdline_user_args(),
		platform: String = OS.get_name()) -> void:
	apply_desktop_preference(window, StartupMode.AUTO, cmdline_args, user_args, platform)
